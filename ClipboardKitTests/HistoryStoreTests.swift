import XCTest
@testable import ClipboardKit

final class HistoryStoreTests: XCTestCase {
    private func item(_ text: String, pinned: Bool = false) -> ClipboardItem {
        ClipboardItem(
            timestamp: Date(timeIntervalSince1970: 1_700_000_000),
            contentType: .text,
            textContent: text,
            originalSize: text.utf8.count,
            isPinned: pinned
        )
    }

    func testRoundTripPreservesOrderAndMetadataAcrossReopen() throws {
        try withTemporaryDirectory { directory in
            var first = item("pinned", pinned: true)
            first.linkPreview = LinkPreview(
                url: "https://example.com", title: "Example", domain: "example.com",
                imagePath: "/fixture/preview.png", iconPath: "/fixture/icon.png",
                fetchedAt: Date(timeIntervalSince1970: 1_700_000_000)
            )
            first.sourceBundleID = "com.example.source"
            first.contentHash = "abc123"
            first.isFromHandoff = true
            let image = ClipboardItem(
                timestamp: first.timestamp, contentType: .image,
                fileName: "/fixture/image.png", originalSize: 100,
                isScreenshot: true, ocrText: "indexed words"
            )
            let items = [first, image, item("last")]
            do {
                let store = HistoryStore(directory: directory)
                XCTAssertTrue(store.loadAll().isEmpty)
                store.replaceAll(items)
                XCTAssertEqual(store.loadAll().map(\.id), items.map(\.id))
            }
            let loaded = HistoryStore(directory: directory).loadAll()
            XCTAssertEqual(loaded.map(\.id), items.map(\.id))
            XCTAssertEqual(loaded[0].textContent, first.textContent)
            XCTAssertEqual(loaded[0].timestamp, first.timestamp)
            XCTAssertTrue(loaded[0].isPinned)
            XCTAssertEqual(loaded[0].linkPreview, first.linkPreview)
            XCTAssertEqual(loaded[0].sourceBundleID, first.sourceBundleID)
            XCTAssertEqual(loaded[0].contentHash, first.contentHash)
            XCTAssertTrue(loaded[0].isFromHandoff)
            XCTAssertEqual(loaded[1].fileName, image.fileName)
            XCTAssertTrue(loaded[1].isScreenshot)
            XCTAssertEqual(loaded[1].ocrText, "indexed words")
        }
    }

    func testReplacementRemovesStaleRowsAndSupportsEmptyHistory() throws {
        try withTemporaryDirectory { directory in
            let store = HistoryStore(directory: directory)
            let first = item("first")
            let second = item("second")
            store.replaceAll([first, second])
            store.replaceAll([second])
            XCTAssertEqual(store.loadAll().map(\.id), [second.id])
            store.replaceAll([])
            XCTAssertTrue(store.loadAll().isEmpty)
        }
    }

    func testLegacyMigrationImportsOnceAndArchivesJSON() throws {
        try withTemporaryDirectory { directory in
            let items = [item("legacy"), item("pin", pinned: true)]
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let legacyURL = directory.appendingPathComponent("history.json")
            try encoder.encode(items).write(to: legacyURL)
            let store = HistoryStore(directory: directory)

            XCTAssertEqual(store.migrateLegacyJSONIfNeeded()?.map(\.id), items.map(\.id))
            XCTAssertEqual(store.loadAll().map(\.id), items.map(\.id))
            XCTAssertFalse(FileManager.default.fileExists(atPath: legacyURL.path))
            XCTAssertTrue(FileManager.default.fileExists(atPath: legacyURL.appendingPathExtension("migrated").path))
            XCTAssertNil(store.migrateLegacyJSONIfNeeded())
        }
    }

    func testMigrationNeverOverwritesExistingDatabase() throws {
        try withTemporaryDirectory { directory in
            let store = HistoryStore(directory: directory)
            let current = item("current")
            store.replaceAll([current])
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode([item("stale")]).write(to: directory.appendingPathComponent("history.json"))
            XCTAssertNil(store.migrateLegacyJSONIfNeeded())
            XCTAssertEqual(store.loadAll().map(\.id), [current.id])
        }
    }

    func testMalformedLegacyJSONIsArchivedWithoutCreatingRecords() throws {
        try withTemporaryDirectory { directory in
            let legacyURL = directory.appendingPathComponent("history.json")
            try Data("not JSON".utf8).write(to: legacyURL)
            let store = HistoryStore(directory: directory)
            XCTAssertNil(store.migrateLegacyJSONIfNeeded())
            XCTAssertTrue(store.loadAll().isEmpty)
            XCTAssertTrue(FileManager.default.fileExists(atPath: legacyURL.appendingPathExtension("migrated").path))
        }
    }
}
