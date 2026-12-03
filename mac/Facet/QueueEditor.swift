import SwiftUI

/// A queue's limits and its schedule.
struct QueueEditor: View {
    @State var queue: Queue
    @FocusState private var nameFocused: Bool
    private var store = Store.shared

    init(queue: Queue) {
        _queue = State(initialValue: queue)
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("Name", text: $queue.name)
                        .focused($nameFocused)
                        .onAppear { nameFocused = queue.id.isEmpty }
                    Stepper("Downloads at once: \(queue.maxConcurrent)", value: $queue.maxConcurrent, in: 1...32)
                    TextField("Speed limit (KB/s, 0 is none)", value: Binding { queue.speedLimit / 1024 } set: { queue.speedLimit = max(0, $0) * 1024 }, format: .number)
                }
                Section("Schedule") {
                    Toggle("Start on a schedule", isOn: $queue.schedule.enabled)
                    if queue.schedule.enabled {
                        DatePicker("Start at", selection: time(\.startTime, or: "22:00"), displayedComponents: .hourAndMinute)
                        Toggle("Stop at a set time", isOn: Binding { queue.schedule.stopTime != nil } set: { queue.schedule.stopTime = $0 ? "06:00" : nil })
                        if queue.schedule.stopTime != nil {
                            DatePicker("Stop at", selection: time(\.stopTime, or: "06:00"), displayedComponents: .hourAndMinute)
                        }
                        LabeledContent("Days") {
                            HStack(spacing: 4) {
                                ForEach(1...7, id: \.self) { day in
                                    Toggle(Calendar.current.veryShortWeekdaySymbols[day % 7], isOn: Binding {
                                        queue.schedule.days.contains(day)
                                    } set: { on in
                                        queue.schedule.days.removeAll { $0 == day }
                                        if on { queue.schedule.days.append(day) }
                                    })
                                    .toggleStyle(.button)
                                }
                            }
                        }
                        Text(queue.schedule.days.isEmpty ? "Every day." : "On the chosen days.")
                            .font(.callout).foregroundStyle(.secondary)
                        Toggle("Try failed downloads again", isOn: $queue.schedule.retryFailed)
                        Toggle("Wake the Mac to start", isOn: $queue.schedule.wake)
                    }
                }
                Section {
                    Picker("When the queue finishes", selection: $queue.schedule.onComplete.type) {
                        Text("Do nothing").tag("none")
                        Text("Play a sound").tag("sound")
                        Text("Quit Facet").tag("exit")
                        Text("Lock the screen").tag("lock")
                        Text("Put the Mac to sleep").tag("sleep")
                        Text("Shut down the Mac").tag("shutdown")
                        // Set in another version of the app: kept as they are.
                        if queue.schedule.onComplete.type == "hibernate" { Text("Hibernate").tag("hibernate") }
                        if queue.schedule.onComplete.type == "command" { Text("Run a command").tag("command") }
                    }
                }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { store.editingQueue = nil }
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    store.run {
                        store.queues = try await Core.invoke("upsert_queue", ["queue": jsonObject(queue)], returning: [Queue].self)
                        store.editingQueue = nil
                    }
                }
                .keyboardShortcut(.defaultAction).prominentGlassButton()
                .disabled(queue.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding([.horizontal, .bottom], 20)
        }
        .frame(width: 480)
    }

    /// One of the schedule's "HH:MM" times as today's date at that time.
    private func time(_ field: WritableKeyPath<Schedule, String?>, or fallback: String) -> Binding<Date> {
        Binding {
            let parts = (queue.schedule[keyPath: field] ?? fallback).split(separator: ":").compactMap { Int($0) }
            return Calendar.current.date(bySettingHour: parts.first ?? 0, minute: parts.last ?? 0, second: 0, of: .now) ?? .now
        } set: { date in
            let c = Calendar.current.dateComponents([.hour, .minute], from: date)
            queue.schedule[keyPath: field] = String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
        }
    }
}
