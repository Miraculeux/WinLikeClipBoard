import AppKit
import XCTest
@testable import ClipboardKit

@MainActor
final class ClipboardManagerTests: XCTestCase {
    private func text(_ value: String, pinned: Bool = false, timestamp: Date = Date()) -> ClipboardItem {
        ClipboardItem(timestamp: timestamp, contentType: .text, textContent: value, originalSize: value.utf8.count, isPinned: pinned)
    }

    func testVisibleGroupDeletionPreservesPinsHiddenItemsAndOtherDates() throws {
        try withManager { fixture in
            let manager = fixture.manager
            let now = Date(timeIntervalSince1970: 1_759_406_400)
            let pin = text("match pin", pinned: true, timestamp: now)
            let visible = text("match visible", timestamp: now)
            let hidden = text("hidden", timestamp: now)
            let yesterday = ClipboardItem(
                timestamp: now.addingTimeInterval(-2 * 86_400),
                contentType: .text, textContent: "match older", originalSize: 11
            )
            let screenshot = ClipboardItem(contentType: .image, originalSize: 1, isScreenshot: true)
            manager.history = [pin, visible, hidden, yesterday, screenshot]
            manager.searchText = "MATCH"
            waitUntil("search results ready") { manager.filteredHistory.map(\.id) == [pin.id, visible.id, yesterday.id] }
            let sections = HistorySectionBucket.bucketize(Array(manager.filteredHistory.enumerated()), now: now)
            let today = try XCTUnwrap(sections.first { $0.id == "today" })
            manager.keyboardSelectedID = visible.id

            manager.deleteItems(today.entries.map(\.item))

            XCTAssertEqual(manager.history.map(\.id), [pin.id, hidden.id, yesterday.id, screenshot.id])
            XCTAssertNil(manager.keyboardSelectedID)
            waitUntil("deleted row disappears from filtered history") {
                manager.filteredHistory.map(\.id) == [pin.id, yesterday.id]
            }
            manager.stopMonitoring()
            XCTAssertEqual(fixture.historyStore.loadAll().map(\.id), manager.history.map(\.id))
        }
    }

    func testBatchDeletionCleansOwnedSidecarsButNotReferencedFiles() throws {
        try withManager { fixture in
            let owned = fixture.directory.appendingPathComponent("sidecar.txt")
            let referenced = fixture.directory.appendingPathComponent("original.txt")
            try Data("owned".utf8).write(to: owned)
            try Data("original".utf8).write(to: referenced)
            let sidecar = ClipboardItem(contentType: .text, fileName: owned.path, originalSize: 5)
            let file = ClipboardItem(contentType: .fileURL, filePaths: [referenced.path], originalSize: 8)
            let survivor = text("survivor")
            fixture.manager.history = [sidecar, file, survivor]
            fixture.manager.keyboardSelectedID = survivor.id

            fixture.manager.deleteItems([sidecar, file, sidecar])

            XCTAssertEqual(fixture.manager.history.map(\.id), [survivor.id])
            XCTAssertEqual(fixture.manager.keyboardSelectedID, survivor.id)
            waitUntil("sidecar removed") { !FileManager.default.fileExists(atPath: owned.path) }
            XCTAssertEqual(try Data(contentsOf: referenced), Data("original".utf8))
        }
    }

    func testGroupDeletionSnapshotDoesNotIncludeNewArrivals() throws {
        try withManager { fixture in
            let now = Date(timeIntervalSince1970: 1_759_406_400)
            let original = text("original", timestamp: now)
            fixture.manager.history = [original]
            let section = try XCTUnwrap(HistorySectionBucket.bucketize(
                Array(fixture.manager.history.enumerated()), now: now
            ).first)
            let newArrival = text("new arrival", timestamp: now)
            fixture.manager.history.insert(newArrival, at: 0)

            fixture.manager.deleteItems(section.entries.map(\.item))

            XCTAssertEqual(fixture.manager.history.map(\.id), [newArrival.id])
        }
    }

    func testDeletingMissingOrEmptyItemsDoesNotChangeHistory() throws {
        try withManager { fixture in
            let kept = text("kept")
            let missingPath = fixture.directory.appendingPathComponent("not-owned-by-history.txt")
            try Data("keep".utf8).write(to: missingPath)
            let missing = ClipboardItem(contentType: .text, fileName: missingPath.path, originalSize: 4)
            fixture.manager.history = [kept]
            fixture.manager.deleteItems([])
            fixture.manager.deleteItem(missing)
            XCTAssertEqual(fixture.manager.history.map(\.id), [kept.id])
            XCTAssertTrue(FileManager.default.fileExists(atPath: missingPath.path))
        }
    }

    func testSingleRowDeletionCanExplicitlyDeletePinnedItem() throws {
        try withManager { fixture in
            let pin = text("pin", pinned: true)
            let kept = text("kept")
            fixture.manager.history = [pin, kept]
            fixture.manager.deleteItem(pin)
            XCTAssertEqual(fixture.manager.history.map(\.id), [kept.id])
        }
    }

    func testPinAndUnpinMoveItemWithoutLosingItsIdentity() throws {
        try withManager { fixture in
            let first = text("first")
            let second = text("second")
            fixture.manager.history = [first, second]
            fixture.manager.togglePin(second)
            XCTAssertEqual(fixture.manager.history.map(\.id), [second.id, first.id])
            XCTAssertTrue(fixture.manager.history[0].isPinned)
            fixture.manager.togglePin(first)
            XCTAssertEqual(fixture.manager.history.map(\.id), [first.id, second.id])
            fixture.manager.togglePin(first)
            XCTAssertEqual(fixture.manager.history.map(\.id), [second.id, first.id])
            XCTAssertFalse(fixture.manager.history[1].isPinned)
        }
    }

    func testDroppedTextDeduplicatesAcrossHistoryAndPreservesPinnedDuplicate() throws {
        try withManager { fixture in
            let older = text("duplicate")
            let recent = text("recent")
            fixture.manager.history = [recent, older]
            fixture.manager.importDroppedText("duplicate")
            waitUntil("duplicate promoted") {
                fixture.manager.history.count == 2 && fixture.manager.history[0].textContent == "duplicate"
            }
            XCTAssertNotEqual(fixture.manager.history[0].id, older.id)
            XCTAssertEqual(fixture.manager.history[1].id, recent.id)
            let pin = text("pinned duplicate", pinned: true)
            fixture.manager.history = [pin]
            fixture.manager.importDroppedText("pinned duplicate")
            fixture.manager.importDroppedText("sentinel")
            waitUntil("queued imports completed") { fixture.manager.history.count == 2 }
            XCTAssertEqual(fixture.manager.history[0].id, pin.id)
            XCTAssertTrue(fixture.manager.history[0].isPinned)
            XCTAssertEqual(fixture.manager.history[1].textContent, "sentinel")
        }
    }

    func testDeduplicationCanBeDisabled() throws {
        try withManager { fixture in
            fixture.settings.deduplicateEntries = false
            fixture.manager.importDroppedText("same")
            fixture.manager.importDroppedText("same")
            waitUntil("both copies inserted") { fixture.manager.history.count == 2 }
            XCTAssertNotEqual(fixture.manager.history[0].id, fixture.manager.history[1].id)
            XCTAssertEqual(fixture.manager.history.map(\.textContent), ["same", "same"])
        }
    }

    func testHistoryLimitEvictsOldestUnpinnedRecordAndItsSidecar() throws {
        try withManager { fixture in
            fixture.settings.maxHistoryCount = 1
            let owned = fixture.directory.appendingPathComponent("old.txt")
            try Data("old".utf8).write(to: owned)
            let pin = text("pin", pinned: true)
            let oldest = ClipboardItem(contentType: .text, textContent: "old", fileName: owned.path, originalSize: 3)
            fixture.manager.history = [pin, oldest]
            fixture.manager.importDroppedText("fresh")
            waitUntil("history trimmed") {
                fixture.manager.history.count == 2 && fixture.manager.history[1].textContent == "fresh"
            }
            XCTAssertEqual(fixture.manager.history[0].id, pin.id)
            waitUntil("evicted sidecar deleted") { !FileManager.default.fileExists(atPath: owned.path) }
        }
    }

    func testWhitespaceDropsAreIgnoredAndLargeTextUsesSidecar() throws {
        try withManager { fixture in
            fixture.manager.importDroppedText(" \n\t ")
            let largeText = String(repeating: "body ", count: 60_000)
            fixture.manager.importDroppedText(largeText)
            waitUntil("large text inserted") { fixture.manager.history.count == 1 }
            let item = try XCTUnwrap(fixture.manager.history.first)
            XCTAssertEqual(item.originalSize, largeText.utf8.count)
            XCTAssertLessThan(try XCTUnwrap(item.textContent).count, largeText.count)
            let path = try XCTUnwrap(item.fileName)
            XCTAssertEqual(try String(contentsOfFile: path, encoding: .utf8), largeText)
            fixture.manager.deleteItem(item)
            waitUntil("large text cleaned") { !FileManager.default.fileExists(atPath: path) }
        }
    }

    func testFileDropsIgnoreMissingPathsAndPreserveMultiFileOrder() throws {
        try withManager { fixture in
            let first = fixture.directory.appendingPathComponent("first.txt")
            let second = fixture.directory.appendingPathComponent("second.txt")
            try Data("abc".utf8).write(to: first)
            try Data("de".utf8).write(to: second)
            fixture.manager.importDroppedFiles(paths: [first.path, "/missing/\(UUID())", second.path])
            waitUntil("files imported") { fixture.manager.history.count == 1 }
            let item = try XCTUnwrap(fixture.manager.history.first)
            XCTAssertEqual(item.contentType, .fileURL)
            XCTAssertEqual(item.filePaths, [first.path, second.path])
            XCTAssertEqual(item.originalSize, 5)
        }
    }

    func testImageDropsPersistPNGAndDeduplicateByContentHash() throws {
        try withManager { fixture in
            let bitmap = try XCTUnwrap(NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 1, pixelsHigh: 1,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 4, bitsPerPixel: 32
            ))
            bitmap.setColor(.red, atX: 0, y: 0)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            fixture.manager.importDroppedImage(data: data, isPNG: true)
            waitUntil("image imported") { fixture.manager.history.count == 1 }
            let first = try XCTUnwrap(fixture.manager.history.first)
            let firstPath = try XCTUnwrap(first.fileName)
            XCTAssertEqual(first.contentType, .image)
            XCTAssertEqual(first.originalSize, data.count)
            XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: firstPath)), data)
            XCTAssertEqual(try XCTUnwrap(first.contentHash).count, 64)
            XCTAssertFalse(first.isScreenshot)

            fixture.manager.importDroppedImage(data: data, isPNG: true)
            waitUntil("same image replaces prior capture") {
                fixture.manager.history.count == 1 && fixture.manager.history[0].id != first.id
            }
            let second = try XCTUnwrap(fixture.manager.history.first)
            XCTAssertEqual(second.contentHash, first.contentHash)
            XCTAssertFalse(FileManager.default.fileExists(atPath: firstPath))
            let secondPath = try XCTUnwrap(second.fileName)
            fixture.manager.deleteItem(second)
            waitUntil("image sidecar removed") { !FileManager.default.fileExists(atPath: secondPath) }
        }
    }

    func testCategoryAndTypeFiltersAreIndependent() throws {
        try withManager { fixture in
            let plain = text("plain")
            let link = text("https://example.com")
            let color = text("#aabbcc")
            let file = ClipboardItem(contentType: .fileURL, filePaths: ["/fixture.txt"], originalSize: 1)
            let screenshot = ClipboardItem(contentType: .image, originalSize: 1, isScreenshot: true)
            let recording = ClipboardItem(contentType: .fileURL, filePaths: ["/clip.mp4"], originalSize: 1, isScreenshot: true)
            let image = ClipboardItem(contentType: .image, originalSize: 1)
            let manager = fixture.manager
            manager.history = [plain, link, color, file, screenshot, recording, image]
            waitUntil("clipboard category") { manager.filteredHistory.map(\.id) == [plain.id, link.id, color.id, file.id] }
            for (filter, expected) in [(TypeFilter.text, plain), (.link, link), (.color, color), (.file, file)] {
                manager.selectedTypeFilter = filter
                waitUntil("type \(filter)") { manager.filteredHistory.map(\.id) == [expected.id] }
            }
            manager.selectedCategory = .screenshots
            waitUntil("screenshots ignore type chips") { manager.filteredHistory.map(\.id) == [screenshot.id, recording.id] }
            manager.selectedCategory = .sleep
            waitUntil("sleep has no clipboard rows") { manager.filteredHistory.isEmpty }
            manager.selectedCategory = .clipboard
            waitUntil("clipboard restores type filter") { manager.filteredHistory.map(\.id) == [file.id] }
            manager.selectedCategory = .snippets
            waitUntil("snippets use separate store") { manager.filteredHistory.isEmpty }
        }
    }

    func testSearchIsCaseInsensitiveAndIncludesScreenshotOCR() throws {
        try withManager { fixture in
            let screenshot = ClipboardItem(
                contentType: .image, originalSize: 1, isScreenshot: true, ocrText: "Invoice TOTAL"
            )
            let nonmatching = ClipboardItem(contentType: .image, originalSize: 1, isScreenshot: true, ocrText: "")
            fixture.manager.history = [screenshot, nonmatching]
            fixture.manager.selectedCategory = .screenshots
            fixture.manager.searchText = "total"
            waitUntil("OCR search") { fixture.manager.filteredHistory.map(\.id) == [screenshot.id] }
            fixture.manager.searchText = "absent"
            waitUntil("nonmatching query") { fixture.manager.filteredHistory.isEmpty }
        }
    }

    func testClearHistoryRemovesAllRecordsAndOwnedFiles() throws {
        try withManager { fixture in
            let file = fixture.directory.appendingPathComponent("owned.png")
            try Data([1, 2, 3]).write(to: file)
            fixture.manager.history = [
                text("pin", pinned: true),
                ClipboardItem(contentType: .image, fileName: file.path, originalSize: 3)
            ]
            fixture.manager.clearHistory()
            XCTAssertTrue(fixture.manager.history.isEmpty)
            waitUntil("clear cleans owned file") { !FileManager.default.fileExists(atPath: file.path) }
            fixture.manager.stopMonitoring()
            XCTAssertTrue(fixture.historyStore.loadAll().isEmpty)
        }
    }

    func testSnippetCRUDSearchAndHistoryPromotion() throws {
        try withManager { fixture in
            let snippet = Snippet(title: "Greeting", content: "Hello World", abbreviation: ";hello")
            let manager = fixture.manager
            manager.addSnippet(snippet)
            XCTAssertEqual(manager.snippets.map(\.id), [snippet.id])
            var edited = snippet
            edited.content = "Updated World"
            manager.updateSnippet(edited)
            XCTAssertEqual(manager.snippets[0].content, edited.content)
            manager.searchText = "WORLD"
            waitUntil("snippet content search") { manager.filteredSnippets.map(\.id) == [snippet.id] }
            manager.searchText = "GREETING"
            waitUntil("snippet title search") { manager.filteredSnippets.map(\.id) == [snippet.id] }
            manager.deleteSnippet(edited)
            XCTAssertTrue(manager.snippets.isEmpty)
            manager.saveItemAsSnippet(text("promoted"))
            manager.saveItemAsSnippet(text(" \n "))
            manager.saveItemAsSnippet(ClipboardItem(contentType: .image, originalSize: 1))
            XCTAssertEqual(manager.snippets.count, 1)
            XCTAssertEqual(manager.snippets[0].content, "promoted")
            fixture.snippetStore.flush()
            XCTAssertEqual(fixture.snippetStore.loadAll().map(\.id), manager.snippets.map(\.id))
        }
    }
}
