import XCTest
@testable import ClipboardKit

final class HistorySectionTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private let now = Date(timeIntervalSince1970: 1_759_406_400)

    func testExactTimeBoundariesAndPinnedPriority() throws {
        let today = calendar.startOfDay(for: now)
        let yesterday = try XCTUnwrap(calendar.date(byAdding: .day, value: -1, to: today))
        let weekAgo = try XCTUnwrap(calendar.date(byAdding: .day, value: -7, to: today))
        let timestamps = [
            weekAgo.addingTimeInterval(-1),
            today,
            today.addingTimeInterval(-1),
            yesterday,
            yesterday.addingTimeInterval(-1),
            weekAgo,
            weekAgo.addingTimeInterval(-1),
            today.addingTimeInterval(86_400)
        ]
        let items = timestamps.enumerated().map { index, timestamp in
            ClipboardItem(timestamp: timestamp, contentType: .text, originalSize: 1, isPinned: index == 0)
        }
        let sections = HistorySectionBucket.bucketize(Array(items.enumerated()), now: now, calendar: calendar)

        XCTAssertEqual(sections.map(\.id), ["pinned", "today", "yesterday", "week", "older"])
        XCTAssertEqual(sections.map { $0.entries.map(\.index) }, [[0], [1, 7], [2, 3], [4, 5], [6]])
        XCTAssertEqual(sections[0].entries[0].item.id, items[0].id)
    }

    func testEmptySectionsAreOmittedAndIndicesPreserved() {
        XCTAssertTrue(HistorySectionBucket.bucketize([], now: now, calendar: calendar).isEmpty)
        let item = ClipboardItem(timestamp: now, contentType: .text, originalSize: 1)
        let sections = HistorySectionBucket.bucketize([(offset: 8, element: item)], now: now, calendar: calendar)
        XCTAssertEqual(sections.map(\.id), ["today"])
        XCTAssertEqual(sections[0].entries.map(\.index), [8])
    }

    func testDaylightSavingUsesCalendarDaysRatherThan24HourOffsets() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 9, hour: 12)))
        let yesterday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 8)))
        let items = [
            ClipboardItem(timestamp: yesterday, contentType: .text, originalSize: 1),
            ClipboardItem(timestamp: yesterday.addingTimeInterval(-1), contentType: .text, originalSize: 1)
        ]
        let sections = HistorySectionBucket.bucketize(Array(items.enumerated()), now: now, calendar: calendar)
        XCTAssertEqual(sections.map(\.id), ["yesterday", "week"])
        XCTAssertEqual(sections.map { $0.entries.map(\.index) }, [[0], [1]])
    }
}
