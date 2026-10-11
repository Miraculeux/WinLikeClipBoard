import XCTest
@testable import ClipboardKit

final class SleepScheduleTests: XCTestCase {
    func testDefaultConfigurationHasNoPeriodsAndCannotBeEnabledUntilAdded() {
        var configuration = SleepConfiguration()
        XCTAssertFalse(configuration.enabled)
        XCTAssertTrue(configuration.periods.isEmpty)
        configuration.enabled = true
        XCTAssertThrowsError(try configuration.validate())
        configuration.periods.append(SleepPeriod())
        XCTAssertNoThrow(try configuration.validate())
    }

    func testOvernightUsesStartWeekdayAndExclusiveEnd() {
        let period = SleepPeriod(weekdays: [2])
        XCTAssertFalse(period.contains(weekday: 2, minute: 7 * 60))
        XCTAssertFalse(period.contains(weekday: 2, minute: 23 * 60 + 29))
        XCTAssertTrue(period.contains(weekday: 2, minute: 23 * 60 + 30))
        XCTAssertTrue(period.contains(weekday: 3, minute: 7 * 60 + 29))
        XCTAssertFalse(period.contains(weekday: 3, minute: 7 * 60 + 30))
        XCTAssertFalse(period.contains(weekday: 3, minute: 23 * 60 + 30))
        let saturday = SleepPeriod(weekdays: [7])
        XCTAssertTrue(saturday.contains(weekday: 1, minute: 0))
    }

    func testSameDayAndMultiplePeriods() throws {
        let morning = SleepPeriod(startMinute: 60, endMinute: 120, weekdays: [2, 4])
        let evening = SleepPeriod(startMinute: 120, endMinute: 180, weekdays: [2])
        XCTAssertTrue(morning.contains(weekday: 4, minute: 60))
        XCTAssertFalse(morning.contains(weekday: 3, minute: 60))
        XCTAssertFalse(morning.contains(weekday: 4, minute: 120))
        try SleepConfiguration(enabled: true, periods: [morning, evening]).validate()
        let configuration = SleepConfiguration(enabled: true, periods: [morning, evening])
        XCTAssertEqual(try JSONDecoder().decode(SleepConfiguration.self,
                                               from: JSONEncoder().encode(configuration)), configuration)
    }

    func testValidationRejectsInvalidAndOverlappingPeriods() {
        let invalid = [
            SleepConfiguration(periods: []),
            SleepConfiguration(periods: [SleepPeriod(startMinute: -1)]),
            SleepConfiguration(periods: [SleepPeriod(endMinute: 1440)]),
            SleepConfiguration(periods: [SleepPeriod(startMinute: 30, endMinute: 30)]),
            SleepConfiguration(periods: [SleepPeriod(weekdays: [])]),
            SleepConfiguration(periods: [SleepPeriod(weekdays: [0, 8])]),
            SleepConfiguration(periods: [
                SleepPeriod(weekdays: [7]),
                SleepPeriod(startMinute: 60, endMinute: 120, weekdays: [1])
            ])
        ]
        for configuration in invalid {
            XCTAssertThrowsError(try configuration.validate())
        }
        let period = SleepPeriod()
        XCTAssertThrowsError(try SleepConfiguration(periods: [period, period]).validate())
    }

    private func runShell(_ script: URL, arguments: [String] = []) throws -> String {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [script.path] + arguments
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertEqual(process.terminationStatus, 0, text)
        return text
    }

    func testGeneratedScriptsHaveValidShellSyntaxAndNeverReplaceRepeatingEvents() throws {
        try withTemporaryDirectory { directory in
            for enabled in [false, true] {
                let configuration = SleepConfiguration(enabled: enabled, periods: [SleepPeriod()])
                let installation = try NightSleepService.installationScript(for: configuration)
                let helper = try NightSleepService.helperScript(for: configuration)
                for (name, text) in [("install.sh", installation), ("helper.sh", helper)] {
                    let file = directory.appendingPathComponent(name)
                    try text.write(to: file, atomically: true, encoding: .utf8)
                    let process = Process()
                    process.executableURL = URL(fileURLWithPath: "/bin/sh")
                    process.arguments = ["-n", file.path]
                    try process.run()
                    process.waitUntilExit()
                    XCTAssertEqual(process.terminationStatus, 0)
                    XCTAssertFalse(text.contains("pmset repeat"))
                    XCTAssertFalse(text.contains("cancelall"))
                }
                if enabled {
                    XCTAssertTrue(installation.contains("local.night-sleep"))
                    XCTAssertTrue(installation.contains("--prepare"))
                }
            }
        }
    }

    func testWakePreparationIsIdempotentAndCancellationIsOwned() throws {
        try withTemporaryDirectory { directory in
            let ledger = directory.appendingPathComponent("helper.wakes")
            let calls = directory.appendingPathComponent("calls")
            let mock = directory.appendingPathComponent("pmset.sh")
            try """
            #!/bin/sh
            printf '%s\\n' "$*" >> '\(calls.path)'
            """.write(to: mock, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: mock.path)
            let helper = try NightSleepService.helperScript(for: SleepConfiguration(enabled: true, periods: [SleepPeriod()]))
                .replacingOccurrences(of: "\(NightSleepService.helper).wakes", with: ledger.path)
                .replacingOccurrences(of: "/usr/bin/pmset", with: "'\(mock.path)'")
            let file = directory.appendingPathComponent("helper.sh")
            try helper.write(to: file, atomically: true, encoding: .utf8)
            _ = try runShell(file, arguments: ["--prepare"])
            let events = try String(contentsOf: ledger, encoding: .utf8)
                .split(separator: "\n")
            XCTAssertGreaterThanOrEqual(events.count, 7)
            XCTAssertLessThanOrEqual(events.count, 9)
            XCTAssertEqual(Set(events).count, events.count)
            for event in events {
                let epoch = try XCTUnwrap(TimeInterval(event.split(separator: "|")[0]))
                let time = Calendar.current.dateComponents([.hour, .minute], from: Date(timeIntervalSince1970: epoch))
                XCTAssertEqual(time.hour, 7)
                XCTAssertEqual(time.minute, 30)
                XCTAssertGreaterThan(epoch, Date().timeIntervalSince1970)
            }
            _ = try runShell(file, arguments: ["--prepare"])
            let scheduled = try String(contentsOf: calls, encoding: .utf8).split(separator: "\n")
            XCTAssertEqual(scheduled.count, events.count)
            XCTAssertTrue(scheduled.allSatisfy {
                $0.hasPrefix("schedule wakeorpoweron ") && $0.hasSuffix(NightSleepService.label)
            })
            _ = try runShell(file, arguments: ["--remove-wakes"])
            XCTAssertFalse(FileManager.default.fileExists(atPath: ledger.path))
            let allCalls = try String(contentsOf: calls, encoding: .utf8).split(separator: "\n")
            XCTAssertEqual(allCalls.count, events.count * 2)
            XCTAssertTrue(allCalls.dropFirst(events.count).allSatisfy {
                $0.hasPrefix("schedule cancel wakeorpoweron ") && $0.hasSuffix(NightSleepService.label)
            })
        }
    }

    func testGeneratedMonitorRespectsWeekdaysBoundariesAndIdleThreshold() throws {
        try withTemporaryDirectory { directory in
            let calls = directory.appendingPathComponent("calls")
            let mockPower = directory.appendingPathComponent("pmset.sh")
            let mockDate = directory.appendingPathComponent("date.sh")
            let mockIdle = directory.appendingPathComponent("ioreg.sh")
            let helperFile = directory.appendingPathComponent("helper.sh")
            try "#!/bin/sh\nprintf '%s\\n' \"$*\" >> '\(calls.path)'\n"
                .write(to: mockPower, atomically: true, encoding: .utf8)
            for mock in [mockPower, mockDate, mockIdle] {
                if mock != mockPower { try Data().write(to: mock) }
                try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: mock.path)
            }
            let configuration = SleepConfiguration(enabled: true, periods: [
                SleepPeriod(weekdays: [2]),
                SleepPeriod(startMinute: 12 * 60, endMinute: 13 * 60, weekdays: [4])
            ])
            let helper = try NightSleepService.helperScript(for: configuration)
                .replacingOccurrences(of: "/usr/bin/pmset", with: "'\(mockPower.path)'")
                .replacingOccurrences(of: "/bin/date", with: "'\(mockDate.path)'")
                .replacingOccurrences(of: "/usr/sbin/ioreg", with: "'\(mockIdle.path)'")
                .replacingOccurrences(of: "last_day=''", with: "last_day='fixed'")
                .replacingOccurrences(of: "/bin/sleep 60", with: "exit 0")
            try helper.write(to: helperFile, atomically: true, encoding: .utf8)
            let cases: [(Int, Int, Int, Int64, Bool)] = [
                (1, 23, 29, 300_000_000_000, false),
                (1, 23, 30, 299_999_999_999, false),
                (1, 23, 30, 300_000_000_000, true),
                (2, 7, 29, 300_000_000_000, true),
                (2, 7, 30, 300_000_000_000, false),
                (2, 23, 30, 300_000_000_000, false),
                (3, 12, 0, 300_000_000_000, true),
                (3, 13, 0, 300_000_000_000, false)
            ]
            for (weekday, hour, minute, idle, shouldSleep) in cases {
                try """
                #!/bin/sh
                case "$1" in
                    +%w) echo \(weekday) ;;
                    +%H) echo \(String(format: "%02d", hour)) ;;
                    +%M) echo \(String(format: "%02d", minute)) ;;
                    *) echo fixed ;;
                esac
                """.write(to: mockDate, atomically: false, encoding: .utf8)
                try "#!/bin/sh\necho '\"HIDIdleTime\" = \(idle)'\n"
                    .write(to: mockIdle, atomically: false, encoding: .utf8)
                try Data().write(to: calls)
                _ = try runShell(helperFile)
                XCTAssertEqual(try String(contentsOf: calls, encoding: .utf8),
                               shouldSleep ? "sleepnow\n" : "",
                               "weekday=\(weekday), time=\(hour):\(minute), idle=\(idle)")
            }
        }
    }
}
