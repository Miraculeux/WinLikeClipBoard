import AppKit
import XCTest
@testable import ClipboardKit

final class TextAndModelTests: XCTestCase {
    func testEveryPasteTransformAndFormattingFlag() {
        let text = "  hELLo wORLD \n"
        let expected: [(PasteTransform, String)] = [
            (.none, text), (.plainText, text), (.trimmed, "hELLo wORLD"),
            (.lowercase, "  hello world \n"), (.uppercase, "  HELLO WORLD \n"),
            (.titleCase, "  Hello World \n")
        ]
        XCTAssertEqual(expected.count, PasteTransform.allCases.count)
        for (transform, output) in expected {
            XCTAssertEqual(transform.apply(text), output)
            XCTAssertEqual(transform.forcesPlainText, transform != .none)
            XCTAssertEqual(transform.apply(""), "")
        }
    }

    func testPasteModifiersIgnoreCommandAndHandleUnsupportedCombinations() {
        let cases: [(NSEvent.ModifierFlags, PasteTransform)] = [
            ([], .none), (.option, .plainText), (.shift, .trimmed),
            (.control, .lowercase), ([.control, .shift], .uppercase),
            ([.control, .option], .titleCase), ([.shift, .option], .none),
            (.capsLock, .none)
        ]
        for (modifiers, transform) in cases {
            XCTAssertEqual(PasteTransform.from(modifiers: modifiers), transform)
            XCTAssertEqual(PasteTransform.from(modifiers: modifiers.union(.command)), transform)
        }
    }

    func testTypeFiltersHandleTextLinksColorsFilesAndImages() {
        let cases: [(String, TypeFilter)] = [
            ("normal text", .text), ("https://example.com/path", .link), ("example.com", .link),
            (" \nmailto:person@example.com ", .link), ("#AbC", .color), ("#abcd", .color),
            ("#112233", .color), ("#11223344", .color), ("rgb(1, 2, 3)", .color),
            ("hsla(1, 2%, 3%, 1)", .color), ("#12", .text), ("#ggg", .text),
            ("a color #abc in prose", .text)
        ]
        for (body, expected) in cases {
            for contentType in [ClipboardItem.ContentType.text, .richText] {
                let item = ClipboardItem(contentType: contentType, textContent: body, originalSize: body.utf8.count)
                XCTAssertTrue(TypeFilter.all.matches(item))
                for filter in [TypeFilter.text, .link, .color, .file] {
                    XCTAssertEqual(filter.matches(item), filter == expected, "\(body): \(filter)")
                }
            }
        }
        let file = ClipboardItem(contentType: .fileURL, originalSize: 1)
        let image = ClipboardItem(contentType: .image, originalSize: 1)
        XCTAssertTrue(TypeFilter.file.matches(file))
        XCTAssertFalse(TypeFilter.text.matches(file))
        for filter in [TypeFilter.text, .link, .color, .file] {
            XCTAssertFalse(filter.matches(image))
        }
    }

    func testClipboardModelLegacyDecodingDefaultsNewFields() throws {
        let original = ClipboardItem(
            timestamp: Date(timeIntervalSince1970: 1_700_000_000),
            contentType: .text, textContent: "legacy", originalSize: 6
        )
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as? [String: Any])
        for key in ["isPinned", "linkPreview", "sourceBundleID", "contentHash", "isScreenshot", "ocrText", "isFromHandoff"] {
            json.removeValue(forKey: key)
        }
        let decoded = try JSONDecoder().decode(ClipboardItem.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(decoded.id, original.id)
        XCTAssertEqual(decoded.timestamp, original.timestamp)
        XCTAssertEqual(decoded.textContent, "legacy")
        XCTAssertFalse(decoded.isPinned)
        XCTAssertFalse(decoded.isScreenshot)
        XCTAssertFalse(decoded.isFromHandoff)
        XCTAssertNil(decoded.linkPreview)
        XCTAssertNil(decoded.sourceBundleID)
        XCTAssertNil(decoded.contentHash)
        XCTAssertNil(decoded.ocrText)
    }

    func testClipboardPreviewHandlesFilesAndUnicodeWithoutSplittingCharacters() {
        let text = String(repeating: "👨‍👩‍👧‍👦", count: 201)
        let item = ClipboardItem(contentType: .text, textContent: text, originalSize: text.utf8.count)
        XCTAssertEqual(item.previewText, String(text.prefix(200)) + "...")
        let files = ClipboardItem(contentType: .fileURL, filePaths: ["/tmp/first.txt", "/tmp/second.txt"], originalSize: 1)
        XCTAssertEqual(files.displayText, "📁 first.txt + 1 more")
        XCTAssertFalse(ClipboardItem(contentType: .text, originalSize: 1_000_000).isLargeFile)
        XCTAssertTrue(ClipboardItem(contentType: .text, originalSize: 1_000_001).isLargeFile)
    }

    func testSnippetTitlesPreviewsAndLegacyAbbreviation() throws {
        XCTAssertEqual(Snippet(title: "  Title \n", content: "body").displayTitle, "Title")
        XCTAssertEqual(Snippet(title: "", content: "\n  First line\nsecond").displayTitle, "First line")
        XCTAssertEqual(Snippet(title: "", content: " \n ").displayTitle, "Untitled snippet")
        XCTAssertEqual(Snippet(title: "", content: String(repeating: "a", count: 61)).displayTitle.count, 60)
        XCTAssertEqual(Snippet(title: "", content: String(repeating: "a", count: 201)).previewBody,
                       String(repeating: "a", count: 200) + "…")
        let original = Snippet(title: "legacy", content: "body")
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as? [String: Any])
        json.removeValue(forKey: "abbreviation")
        let decoded = try JSONDecoder().decode(Snippet.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(decoded.id, original.id)
        XCTAssertEqual(decoded.abbreviation, "")
    }

    func testSnippetExpansionPreservesUnknownTokensAndUsesInjectedClipboard() throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        let result = SnippetExpander.expand(
            "前缀 {date:yyyy-MM-dd} {CLIPBOARD}{cursor} {unknown:arg} 后缀",
            now: now,
            clipboard: { "fixture" }
        )
        XCTAssertEqual(result, "前缀 \(formatter.string(from: now)) fixture {unknown:arg} 后缀")
        XCTAssertEqual(SnippetExpander.expand("literal {unclosed", now: now), "literal {unclosed")
        XCTAssertEqual(SnippetExpander.expand("{clipboard}", clipboard: { "" }), "")
        let uuid = SnippetExpander.expand("{uuid}")
        XCTAssertNotNil(UUID(uuidString: uuid))
        XCTAssertEqual(uuid, uuid.lowercased())
        XCTAssertNotEqual(uuid, SnippetExpander.expand("{uuid}"))
    }

    func testDefaultDateTimePlaceholdersUseSameDate() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        for (token, dateStyle, timeStyle) in [
            ("date", DateFormatter.Style.medium, DateFormatter.Style.none),
            ("time", .none, .medium),
            ("datetime", .medium, .medium)
        ] {
            let formatter = DateFormatter()
            formatter.dateStyle = dateStyle
            formatter.timeStyle = timeStyle
            XCTAssertEqual(SnippetExpander.expand("{\(token)}", now: now), formatter.string(from: now))
        }
    }
}
