import Foundation

struct SleepPeriod: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var startMinute = 23 * 60 + 30
    var endMinute = 7 * 60 + 30
    // Calendar weekday numbering: Sunday = 1.
    var weekdays: Set<Int> = Set(1...7)

    var duration: Int {
        endMinute > startMinute ? endMinute - startMinute : 1440 - startMinute + endMinute
    }

    func contains(weekday: Int, minute: Int) -> Bool {
        if startMinute < endMinute {
            return weekdays.contains(weekday) && minute >= startMinute && minute < endMinute
        }
        let previousDay = weekday == 1 ? 7 : weekday - 1
        return (weekdays.contains(weekday) && minute >= startMinute)
            || (weekdays.contains(previousDay) && minute < endMinute)
    }
}

struct SleepConfiguration: Codable, Equatable, Sendable {
    var enabled = false
    var periods: [SleepPeriod] = []

    func validate() throws {
        guard !periods.isEmpty else {
            throw SleepScheduleError("Add at least one sleep period.")
        }
        guard Set(periods.map(\.id)).count == periods.count else {
            throw SleepScheduleError("Sleep periods must have unique identifiers.")
        }
        var occupied = Set<Int>()
        for (index, period) in periods.enumerated() {
            guard (0..<1440).contains(period.startMinute),
                  (0..<1440).contains(period.endMinute),
                  period.startMinute != period.endMinute else {
                throw SleepScheduleError("Period \(index + 1): choose different start and end times.")
            }
            guard !period.weekdays.isEmpty, period.weekdays.isSubset(of: Set(1...7)) else {
                throw SleepScheduleError("Period \(index + 1): select at least one valid weekday.")
            }
            for weekday in period.weekdays {
                let start = (weekday - 1) * 1440 + period.startMinute
                for offset in 0..<period.duration {
                    guard occupied.insert((start + offset) % (7 * 1440)).inserted else {
                        throw SleepScheduleError("Period \(index + 1) overlaps another period. Adjust the times or weekdays.")
                    }
                }
            }
        }
    }
}

struct SleepScheduleError: LocalizedError, Sendable {
    let message: String

    init(_ message: String) { self.message = message }

    var errorDescription: String? { message }
}
