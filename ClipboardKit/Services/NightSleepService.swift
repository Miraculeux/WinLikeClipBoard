import Foundation

enum NightSleepService {
    static let label = "com.clipboard.ClipboardKit.night-sleep"
    static let helper = "/Library/PrivilegedHelperTools/\(label)"
    static let plist = "/Library/LaunchDaemons/\(label).plist"
    static let configurationPath = "\(helper).json"
    static let logPath = "/var/log/\(label).log"

    static func helperScript(for configuration: SleepConfiguration) throws -> String {
        try configuration.validate()
        let rows = configuration.periods.flatMap { period in
            period.weekdays.sorted().map { "\($0 - 1) \(period.startMinute) \(period.endMinute)" }
        }.joined(separator: "\n")
        return """
        #!/bin/sh
        set -eu
        umask 077
        export LC_ALL=C
        owner='\(label)'
        ledger='\(helper).wakes'
        rows='\(rows)'
        fail() { printf '%s ERROR: %s\\n' "$(/bin/date)" "$*" >&2; exit 1; }

        remove_wakes() {
            [ -f "$ledger" ] || return 0
            now=$(/bin/date +%s)
            while IFS='|' read -r epoch stamp; do
                if [ "$epoch" -gt "$now" ]; then
                    /usr/bin/pmset schedule cancel wakeorpoweron "$stamp" "$owner" ||
                        fail "Cannot cancel wake event: $stamp. Check pmset -g sched."
                fi
            done < "$ledger"
            /bin/rm -f "$ledger"
        }

        prepare_wakes() {
            now=$(/bin/date +%s)
            today=$(/bin/date +%Y-%m-%d)
            /usr/bin/touch "$ledger"
            /usr/bin/awk -F '|' -v now="$now" '$1 > now' "$ledger" > "$ledger.tmp"
            /bin/mv "$ledger.tmp" "$ledger"
            # Include yesterday for overnight periods ending today.
            for offset in -1 +0 +1 +2 +3 +4 +5 +6 +7; do
                day=$(/bin/date -j -v"${offset}d" -f '%Y-%m-%d %H:%M:%S' "$today 12:00:00" '+%Y-%m-%d')
                weekday=$(/bin/date -j -f '%Y-%m-%d %H:%M:%S' "$day 12:00:00" '+%w')
                ends=$(printf '%s\\n' "$rows" | /usr/bin/awk -v day="$weekday" '$1 == day { print $2, $3 }')
                while read -r start end; do
                    [ -n "$start" ] || continue
                    end_day="$day"
                    if [ "$end" -lt "$start" ]; then
                        end_day=$(/bin/date -j -v+1d -f '%Y-%m-%d %H:%M:%S' "$day 12:00:00" '+%Y-%m-%d')
                    fi
                    clock=$(printf '%02d:%02d:00' "$((end / 60))" "$((end % 60))")
                    epoch=$(/bin/date -j -f '%Y-%m-%d %H:%M:%S' "$end_day $clock" '+%s')
                    [ "$epoch" -gt "$now" ] || continue
                    /usr/bin/grep -q "^$epoch|" "$ledger" && continue
                    stamp=$(/bin/date -r "$epoch" '+%m/%d/%y %H:%M:%S')
                    /usr/bin/pmset schedule wakeorpoweron "$stamp" "$owner" ||
                        fail "Cannot schedule wake event: $stamp."
                    printf '%s|%s\\n' "$epoch" "$stamp" >> "$ledger"
                done <<EOF
        $ends
        EOF
            done
        }

        case "${1:-}" in
            --remove-wakes) remove_wakes; exit 0 ;;
            --prepare) prepare_wakes; exit 0 ;;
            '') ;;
            *) fail "Unknown argument." ;;
        esac

        last_day=''
        last_zone=$(/bin/date +%z)
        while :; do
            day=$(/bin/date '+%Y-%m-%d %z')
            zone=$(/bin/date +%z)
            if [ "$zone" != "$last_zone" ]; then
                remove_wakes
                last_zone="$zone"
            fi
            if [ "$day" != "$last_day" ]; then
                prepare_wakes
                last_day="$day"
            fi
            weekday=$(/bin/date +%w)
            hour=$(/bin/date +%H)
            minute=$(/bin/date +%M)
            # awk interprets date's leading-zero fields as decimal.
            active=$(printf '%s\\n' "$rows" | /usr/bin/awk -v day="$weekday" -v hour="$hour" -v minute="$minute" '
                BEGIN { now = hour * 60 + minute; previous = (day + 6) % 7; active = 0 }
                $2 < $3 && $1 == day && now >= $2 && now < $3 { active = 1 }
                $2 > $3 && (($1 == day && now >= $2) || ($1 == previous && now < $3)) { active = 1 }
                END { print active }
            ')
            if [ "$active" -eq 1 ]; then
                idle=$(/usr/sbin/ioreg -c IOHIDSystem -d 1 |
                    /usr/bin/awk '/"HIDIdleTime"/ { print $NF; exit }')
                case "$idle" in
                    ''|*[!0-9]*) fail "Cannot read keyboard/mouse idle time." ;;
                esac
                if [ "$idle" -ge 300000000000 ]; then
                    printf '%s Idle for 5 minutes; sleeping.\\n' "$(/bin/date)"
                    /usr/bin/pmset sleepnow || fail "Sleep request failed."
                fi
            fi
            /bin/sleep 60
        done
        """
    }

    static func installationScript(for configuration: SleepConfiguration) throws -> String {
        let helperText = configuration.enabled ? try helperScript(for: configuration) : ""
        let configData = try JSONEncoder().encode(configuration)
        let plistData = try PropertyListSerialization.data(fromPropertyList: [
            "Label": label,
            "ProgramArguments": [helper],
            "RunAtLoad": true,
            "KeepAlive": true,
            "ThrottleInterval": 60,
            "ProcessType": "Background",
            "StandardOutPath": logPath,
            "StandardErrorPath": logPath
        ], format: .xml, options: 0)
        return """
        set -eu
        umask 077
        target='system/\(label)'
        helper='\(helper)'
        plist='\(plist)'
        fail() { printf 'ERROR: %s\\n' "$*" >&2; exit 1; }
        for path in /Library/PrivilegedHelperTools /Library/LaunchDaemons; do
            [ ! -L "$path" ] || fail "Refusing symlink: $path"
            /bin/mkdir -p -m 755 "$path"
            [ "$(/usr/bin/stat -f %u "$path")" -eq 0 ] || fail "Directory must be owned by root: $path"
            [ "$(/usr/bin/stat -f %Lp "$path")" = 755 ] || fail "Directory must have mode 755: $path"
        done
        for path in "$helper" "$helper.json" "$helper.wakes" "$helper.wakes.tmp" "$plist" '\(logPath)'; do
            [ ! -L "$path" ] || fail "Refusing symlink: $path"
            if [ -e "$path" ]; then
                [ "$(/usr/bin/stat -f %u "$path")" -eq 0 ] || fail "File must be owned by root: $path"
                case "$(/usr/bin/stat -f %Lp "$path")" in
                    600|644|700|755) ;;
                    *) fail "Unsafe file permissions: $path" ;;
                esac
            fi
        done
        \(configuration.enabled ? """
        if [ -e /Library/LaunchDaemons/local.night-sleep.plist ] ||
            /bin/launchctl print system/local.night-sleep >/dev/null 2>&1; then
            fail "The original local.night-sleep service is installed. Disable it first; see ClipboardKit README."
        fi
        """ : "")
        if /bin/launchctl print "$target" >/dev/null 2>&1; then
            /bin/launchctl bootout "$target"
        fi
        if [ -f "$helper" ]; then
            /bin/sh "$helper" --remove-wakes
        fi
        /bin/rm -f "$helper" "$helper.json" "$plist"
        \(configuration.enabled ? """
        cleanup() {
            result=$?
            if [ "$result" -ne 0 ]; then
                printf 'Installation failed; service is disabled. Reapply settings after correcting the error.\\n' >&2
                if /bin/launchctl print "$target" >/dev/null 2>&1; then
                    /bin/launchctl bootout "$target" || printf 'ERROR: Cannot stop service.\\n' >&2
                fi
                /bin/sh "$helper" --remove-wakes || printf 'ERROR: Some wake events remain; check pmset -g sched.\\n' >&2
                /bin/rm -f "$helper.json"
            fi
        }
        trap cleanup EXIT
        printf '%s' '\(Data(helperText.utf8).base64EncodedString())' | /usr/bin/base64 -D > "$helper"
        /bin/chmod 700 "$helper"
        printf '%s' '\(plistData.base64EncodedString())' | /usr/bin/base64 -D > "$plist"
        /bin/chmod 644 "$plist"
        /usr/bin/plutil -lint "$plist"
        /bin/sh "$helper" --prepare
        /bin/launchctl bootstrap system "$plist"
        /bin/launchctl print "$target" >/dev/null
        printf '%s' '\(configData.base64EncodedString())' | /usr/bin/base64 -D > "$helper.json"
        /bin/chmod 644 "$helper.json"
        """ : "")
        """
    }

    static func apply(_ configuration: SleepConfiguration) async throws {
        let command = try installationScript(for: configuration)
        try await Task.detached {
            let escaped = command.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
                .replacingOccurrences(of: "\n", with: "\\n")
            guard let script = NSAppleScript(source: "do shell script \"\(escaped)\" with administrator privileges") else {
                throw SleepScheduleError("Cannot create administrator authorization script.")
            }
            var error: NSDictionary?
            script.executeAndReturnError(&error)
            if let error {
                throw SleepScheduleError(error[NSAppleScript.errorMessage] as? String ?? error.description)
            }
        }.value
    }

    static func status() async throws -> String {
        try await Task.detached {
            let process = Process()
            let output = Pipe()
            process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
            process.arguments = ["print", "system/\(label)"]
            process.standardOutput = output
            process.standardError = output
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let text = String(decoding: data, as: UTF8.self)
            guard process.terminationStatus == 0 else {
                throw SleepScheduleError("Service is not registered.\n\(text)")
            }
            let details = text.components(separatedBy: .newlines).filter {
                $0.contains("state =") || $0.contains("last exit code =")
            }.map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "; ")
            return "System service registered. \(details)"
        }.value
    }
}
