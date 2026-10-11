import SwiftUI

struct NightSleepView: View {
    @State private var configuration = SleepConfiguration()
    @State private var busy = false
    @State private var status = "Not installed."
    @State private var errorMessage: String?
    private let draftKey = "nightSleepConfiguration"
    private let weekdays = [
        (2, "Mon"), (3, "Tue"), (4, "Wed"), (5, "Thu"),
        (6, "Fri"), (7, "Sat"), (1, "Sun")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            GroupBox("Automatic sleep") {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle("Enable scheduled idle sleep", isOn: $configuration.enabled)
                    Text("During selected periods, check keyboard and mouse activity every 60 seconds. Sleep after 5 continuous idle minutes; automatically wake at each period's end.")
                    Text("Weekdays refer to the start day. For example, Monday 23:30–07:30 ends on Tuesday. Periods must not overlap; equal start and end times are not allowed.")
                    Text("Applying changes requires administrator authorization. The system service continues running after ClipboardKit quits. Wake reliability depends on your Mac's hardware, power connection and macOS settings.")
                }
                .font(.callout)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            ForEach($configuration.periods) { $period in
                GroupBox("Sleep period") {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            DatePicker("Start", selection: timeBinding($period.startMinute), displayedComponents: .hourAndMinute)
                            DatePicker("End", selection: timeBinding($period.endMinute), displayedComponents: .hourAndMinute)
                            Button(role: .destructive) {
                                configuration.periods.removeAll { $0.id == period.id }
                            } label: {
                                Image(systemName: "trash")
                            }
                            .help("Remove period")
                        }
                        HStack(spacing: 6) {
                            ForEach(weekdays, id: \.0) { weekday, title in
                                Toggle(title, isOn: Binding(
                                    get: { period.weekdays.contains(weekday) },
                                    set: { selected in
                                        if selected {
                                            period.weekdays.insert(weekday)
                                        } else {
                                            period.weekdays.remove(weekday)
                                        }
                                    }
                                ))
                                .toggleStyle(.button)
                                .controlSize(.small)
                            }
                        }
                    }
                    .padding(10)
                }
            }

            HStack {
                Button("Add period", systemImage: "plus") {
                    configuration.periods.append(SleepPeriod(weekdays: []))
                }
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                Button(configuration.enabled ? "Apply schedule…" : "Disable service…") {
                    Task { await apply() }
                }
                .buttonStyle(.borderedProminent)
            }

            GroupBox("System service") {
                VStack(alignment: .leading, spacing: 10) {
                    Text(status).textSelection(.enabled)
                    HStack {
                        Button("Refresh status") {
                            Task { await refreshStatus() }
                        }
                        Button("Open service log") {
                            let url = URL(fileURLWithPath: NightSleepService.logPath)
                            if !NSWorkspace.shared.open(url) {
                                errorMessage = "Cannot open the service log at \(url.path). It may not exist until the service starts."
                            }
                        }
                    }
                    if let errorMessage {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                            .textSelection(.enabled)
                    }
                    Text("Changes take effect only after Apply. Disabling removes only ClipboardKit's service and wake events, not other power schedules. If installation fails, refresh status and reapply or disable to clean up.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .disabled(busy)
        .task { await load() }
    }

    private func timeBinding(_ minutes: Binding<Int>) -> Binding<Date> {
        let calendar = Calendar.current
        let day = calendar.date(from: DateComponents(year: 2001, month: 1, day: 15))!
        return Binding(
            get: {
                calendar.date(bySettingHour: minutes.wrappedValue / 60,
                              minute: minutes.wrappedValue % 60, second: 0, of: day)!
            },
            set: {
                let components = calendar.dateComponents([.hour, .minute], from: $0)
                if let hour = components.hour, let minute = components.minute {
                    minutes.wrappedValue = hour * 60 + minute
                }
            }
        )
    }

    private func load() async {
        do {
            if FileManager.default.fileExists(atPath: NightSleepService.configurationPath) {
                let installed = try JSONDecoder().decode(
                    SleepConfiguration.self,
                    from: Data(contentsOf: URL(fileURLWithPath: NightSleepService.configurationPath))
                )
                try installed.validate()
                configuration = installed
            } else if let data = UserDefaults.standard.data(forKey: draftKey) {
                var draft = try JSONDecoder().decode(SleepConfiguration.self, from: data)
                guard Set(draft.periods.map(\.id)).count == draft.periods.count,
                      draft.periods.allSatisfy({
                          (0..<1440).contains($0.startMinute) && (0..<1440).contains($0.endMinute)
                              && $0.weekdays.isSubset(of: Set(1...7))
                      }) else {
                    throw SleepScheduleError("Saved sleep periods contain invalid times, weekdays or identifiers.")
                }
                draft.enabled = false
                configuration = draft
            }
            await refreshStatus()
        } catch {
            errorMessage = "Cannot load sleep settings: \(error.localizedDescription)"
        }
    }

    private func refreshStatus() async {
        do {
            status = try await NightSleepService.status()
        } catch {
            status = error.localizedDescription
        }
    }

    private func apply() async {
        busy = true
        errorMessage = nil
        defer { busy = false }
        do {
            if configuration.enabled { try configuration.validate() }
            let data = try JSONEncoder().encode(configuration)
            try await NightSleepService.apply(configuration)
            UserDefaults.standard.set(data, forKey: draftKey)
            await refreshStatus()
        } catch {
            errorMessage = error.localizedDescription
            await refreshStatus()
        }
    }
}
