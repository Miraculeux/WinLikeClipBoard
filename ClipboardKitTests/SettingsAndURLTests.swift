import Carbon.HIToolbox
import XCTest
@testable import ClipboardKit

@MainActor
final class SettingsAndURLTests: XCTestCase {
    private func withSettings(_ body: (SettingsManager, UserDefaults) throws -> Void) throws {
        try withTemporaryDirectory { directory in
            let suite = "ClipboardKitTests.\(UUID().uuidString)"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            defaults.set(directory.path, forKey: "largeFileStoragePath")
            defaults.set(directory.path, forKey: "screenshotsFolderPath")
            let settings = SettingsManager(
                defaults: defaults, synchronizeLoginItem: false, initializeStorageDirectories: false
            )
            try body(settings, defaults)
        }
    }

    func testSettingsInitializeDefaultsWithoutOverwritingExistingValues() throws {
        try withSettings { settings, defaults in
            XCTAssertEqual(settings.maxHistoryCount, 999)
            XCTAssertEqual(settings.largeFileThresholdMB, 1)
            XCTAssertEqual(settings.largeFileThresholdBytes, 1_000_000)
            XCTAssertTrue(settings.deduplicateEntries)
            XCTAssertTrue(settings.recordHandoffPersistent)
            XCTAssertFalse(settings.recordHandoffEphemeral)
            XCTAssertFalse(settings.saveScreenshotsToDisk)
            defaults.set(17, forKey: "maxHistoryCount")
            defaults.set(false, forKey: "deduplicateEntries")
            let reloaded = SettingsManager(
                defaults: defaults, synchronizeLoginItem: false, initializeStorageDirectories: false
            )
            XCTAssertEqual(reloaded.maxHistoryCount, 17)
            XCTAssertFalse(reloaded.deduplicateEntries)
        }
    }

    func testSettingsChangesPersistInIsolatedDefaults() throws {
        try withSettings { settings, defaults in
            settings.maxHistoryCount = 42
            settings.largeFileThresholdMB = 3
            settings.saveScreenshotsToDisk = true
            settings.captureDelaySeconds = 5
            settings.alwaysPastePlainText = true
            settings.restoreClipboardAfterPaste = true
            settings.recordHandoffPersistent = false
            settings.recordHandoffEphemeral = true
            let reloaded = SettingsManager(
                defaults: defaults, synchronizeLoginItem: false, initializeStorageDirectories: false
            )
            XCTAssertEqual(reloaded.maxHistoryCount, 42)
            XCTAssertEqual(reloaded.largeFileThresholdBytes, 3_000_000)
            XCTAssertTrue(reloaded.saveScreenshotsToDisk)
            XCTAssertEqual(reloaded.captureDelaySeconds, 5)
            XCTAssertTrue(reloaded.alwaysPastePlainText)
            XCTAssertTrue(reloaded.restoreClipboardAfterPaste)
            XCTAssertFalse(reloaded.recordHandoffPersistent)
            XCTAssertTrue(reloaded.recordHandoffEphemeral)
        }
    }

    func testHotkeysUseDefaultsThenReadPersistedOverrideAndDisabledBinding() throws {
        try withSettings { settings, defaults in
            for action in HotkeyAction.allCases {
                XCTAssertEqual(settings.hotkey(for: action), action.defaultBinding)
            }
            let action = HotkeyAction.toggleHistory
            defaults.set(Int(kVK_ANSI_A), forKey: "hotkey.\(action.rawValue).keyCode")
            defaults.set(Int(cmdKey), forKey: "hotkey.\(action.rawValue).modifiers")
            XCTAssertEqual(settings.hotkey(for: action), HotkeyBinding(keyCode: UInt32(kVK_ANSI_A), modifiers: UInt32(cmdKey)))
            defaults.set(Int(UInt32.max), forKey: "hotkey.\(action.rawValue).keyCode")
            defaults.set(0, forKey: "hotkey.\(action.rawValue).modifiers")
            XCTAssertTrue(settings.hotkey(for: action).isDisabled)
        }
    }

    func testHotkeyDisplayAndCodableRoundTrip() throws {
        let binding = HotkeyBinding(
            keyCode: UInt32(kVK_ANSI_V),
            modifiers: UInt32(controlKey | optionKey | shiftKey | cmdKey)
        )
        XCTAssertEqual(binding.displayString, "⌃⌥⇧⌘V")
        XCTAssertEqual(HotkeyBinding.disabled.displayString, "—")
        XCTAssertEqual(try JSONDecoder().decode(HotkeyBinding.self, from: JSONEncoder().encode(binding)), binding)
    }

    func testMetadataDetectionAcceptsOnlyStandaloneHTTPLinks() {
        XCTAssertEqual(LinkMetadataService.detectURL(in: " \nhttps://example.com/path?q=1\n ")?.host, "example.com")
        XCTAssertNotNil(LinkMetadataService.detectURL(in: "HTTP://example.com"))
        for text in ["", "example.com", "see https://example.com", "https://example.com/a b", "mailto:a@example.com", "file:///tmp/a"] {
            XCTAssertNil(LinkMetadataService.detectURL(in: text), text)
        }
    }

    func testURLActionsDetectSchemesAndExistingFilesWithoutExecutingActions() throws {
        let cases: [(String, [String])] = [
            ("https://example.com", ["open", "copy-url"]),
            ("mailto:person@example.com", ["mail", "copy-url"]),
            ("tel:12345", ["tel", "copy-url"]),
            ("example.com/path", ["open", "copy-url"]),
            ("custom://resource", ["open"])
        ]
        for (text, ids) in cases {
            XCTAssertEqual(UrlActions.detect(in: text)?.map(\.id), ids)
        }
        XCTAssertNil(UrlActions.detect(in: "normal sentence"))
        XCTAssertNil(UrlActions.detect(in: " \n "))
        try withTemporaryDirectory { directory in
            let file = directory.appendingPathComponent("existing.txt")
            try Data("fixture".utf8).write(to: file)
            XCTAssertEqual(UrlActions.detect(in: file.path)?.map(\.id), ["open-file", "reveal-file", "copy-path"])
            XCTAssertEqual(UrlActions.detect(in: file.absoluteString)?.map(\.id), ["open-file", "reveal-file", "copy-path"])
        }
    }
}
