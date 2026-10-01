import XCTest
@testable import ClipboardKit

final class SnippetStoreTests: XCTestCase {
    func testDebouncedSaveFlushesLatestSnapshotAndSurvivesReopen() throws {
        try withTemporaryDirectory { directory in
            let store = SnippetStore(directory: directory)
            XCTAssertTrue(store.loadAll().isEmpty)
            let date = Date(timeIntervalSince1970: 1_700_000_000)
            let first = Snippet(title: "first", content: "first body", createdAt: date, updatedAt: date)
            let second = Snippet(title: "second", content: "{date}", abbreviation: ";date", createdAt: date, updatedAt: date)
            store.saveAll([first])
            store.saveAll([second, first])
            store.flush()
            let loaded = SnippetStore(directory: directory).loadAll()
            XCTAssertEqual(loaded, [second, first])
            store.saveAll([])
            store.flush()
            XCTAssertTrue(store.loadAll().isEmpty)
        }
    }

    func testMalformedSnippetJSONLoadsNoRecords() throws {
        try withTemporaryDirectory { directory in
            try Data("malformed".utf8).write(to: directory.appendingPathComponent("snippets.json"))
            XCTAssertTrue(SnippetStore(directory: directory).loadAll().isEmpty)
        }
    }
}
