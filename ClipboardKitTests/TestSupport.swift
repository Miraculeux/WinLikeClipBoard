import AppKit
import XCTest
@testable import ClipboardKit

func withTemporaryDirectory(_ body: (URL) throws -> Void) throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("ClipboardKitTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer {
        do {
            try FileManager.default.removeItem(at: directory)
        } catch {
            XCTFail("Failed to remove test directory: \(error)")
        }
    }
    try body(directory)
}

@MainActor
struct ManagerFixture {
    let manager: ClipboardManager
    let settings: SettingsManager
    let historyStore: HistoryStore
    let snippetStore: SnippetStore
    let directory: URL
}

extension XCTestCase {
    @MainActor
    func withManager(_ body: (ManagerFixture) throws -> Void) throws {
        try withTemporaryDirectory { directory in
            let suiteName = "ClipboardKitTests.\(UUID().uuidString)"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
            defer { defaults.removePersistentDomain(forName: suiteName) }
            defaults.set(directory.path, forKey: "largeFileStoragePath")
            defaults.set(directory.path, forKey: "screenshotsFolderPath")
            let settings = SettingsManager(
                defaults: defaults, synchronizeLoginItem: false, initializeStorageDirectories: false
            )
            let historyStore = HistoryStore(directory: directory)
            let snippetStore = SnippetStore(directory: directory)
            let pasteboard = NSPasteboard.withUniqueName()
            let manager = ClipboardManager(
                settings: settings,
                pasteboard: pasteboard,
                store: historyStore,
                snippetStore: snippetStore,
                loadPersistedData: false
            )
            defer {
                manager.stopMonitoring()
                snippetStore.flush()
                _ = historyStore.loadAll()
                pasteboard.releaseGlobally()
            }
            try body(ManagerFixture(
                manager: manager,
                settings: settings,
                historyStore: historyStore,
                snippetStore: snippetStore,
                directory: directory
            ))
        }
    }

    @MainActor
    func waitUntil(
        _ description: String,
        timeout: TimeInterval = 3,
        file: StaticString = #filePath,
        line: UInt = #line,
        condition: () -> Bool
    ) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertTrue(condition(), description, file: file, line: line)
    }
}
