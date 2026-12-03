import Charts
import SwiftUI

/// Files and bytes of one day (`2026-12-02`), site or category (stats.rs).
struct StatTotal: Decodable, Sendable {
    let key: String
    let files: Int64
    let bytes: Int64
}

/// Days oldest first, the top sites and every category most first.
struct Statistics: Decodable, Sendable {
    let days: [StatTotal]
    let hosts: [StatTotal]
    let categories: [StatTotal]
    let total: StatTotal
}

/// "Statistics": how much Facet downloaded, on which days, from which sites and of what kind.
/// Totals the core keeps on this Mac: a download counts once it finishes, and removing it from
/// the list later keeps it counted.
struct StatisticsView: View {
    private var store = Store.shared
    @State private var stats: Statistics?
    @State private var asking = false
    /// The day of the chart under the pointer.
    @State private var hovered: Date?

    /// A day as the core writes it, on this Mac's clock.
    private static let dayFormat = Date.ISO8601FormatStyle(timeZone: .current).year().month().day()

    private struct Day: Identifiable {
        let date: Date
        var files: Int64 = 0
        var size: Int64 = 0
        var id: Date { date }
    }

    /// The last `n` days, oldest first and today last.
    private func lastDays(_ n: Int) -> [Day] {
        let today = Calendar.current.startOfDay(for: .now)
        let known = Dictionary(uniqueKeysWithValues: (stats?.days ?? []).map { ($0.key, $0) })
        return (0..<n).reversed().map { back in
            let date = Calendar.current.date(byAdding: .day, value: -back, to: today)!
            let day = known[date.formatted(Self.dayFormat)]
            return Day(date: date, files: day?.files ?? 0, size: day?.bytes ?? 0)
        }
    }

    private func amount(_ size: Int64, _ files: Int64) -> String {
        "\(bytes(size)) · \(files) \(files == 1 ? "file" : "files")"
    }

    private func sum(_ n: Int) -> String {
        let days = lastDays(n)
        return amount(days.reduce(0) { $0 + $1.size }, days.reduce(0) { $0 + $1.files })
    }

    var body: some View {
        let empty = (stats?.total.files ?? 0) == 0
        Form {
            Section {
                LabeledContent("Today", value: sum(1))
                LabeledContent("Last 7 days", value: sum(7))
                LabeledContent("Last 30 days", value: sum(30))
                LabeledContent("All time", value: amount(stats?.total.bytes ?? 0, stats?.total.files ?? 0))
            }
            Section("Last 30 days") {
                if empty {
                    ContentUnavailableView(
                        "Nothing finished yet", systemImage: "chart.bar",
                        description: Text("Downloads count here once they finish."))
                } else {
                    chart
                }
            }
            if let stats, !empty {
                Section("Top sites") {
                    ForEach(stats.hosts, id: \.key) { host in
                        LabeledContent {
                            Text(amount(host.bytes, host.files))
                        } label: {
                            Label(host.key.isEmpty ? "Other" : host.key, systemImage: host.key == "BitTorrent" ? "link" : "globe")
                        }
                    }
                }
                Section("By category") {
                    ForEach(stats.categories, id: \.key) { category in
                        LabeledContent {
                            Text(amount(category.bytes, category.files))
                        } label: {
                            Label(store.categories.first { $0.id == category.key }?.name ?? "Other", systemImage: "folder")
                        }
                    }
                }
            }
            Section {
                LabeledContent {
                    Button("Clear Statistics…") { asking = true }.disabled(empty)
                } label: {
                    Text("Counted on this Mac")
                    if let first = stats?.days.first, let since = try? Date(first.key, strategy: Self.dayFormat) {
                        Text("Since \(since.formatted(date: .long, time: .omitted)). Downloads removed from the list stay counted.")
                    } else {
                        Text("Downloads removed from the list stay counted.")
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 460, minHeight: 420)
        // A download that finishes while the window is open counts at once.
        .task(id: store.items.values.filter { $0.status == .completed }.count) {
            if let read = try? await Core.invoke("statistics", returning: Statistics.self) { stats = read }
        }
        .confirmationDialog("Clear the statistics?", isPresented: $asking) {
            Button("Clear", role: .destructive) {
                store.run {
                    try await Core.invoke("clear_statistics")
                    stats = try await Core.invoke("statistics", returning: Statistics.self)
                }
            }
        } message: {
            Text("They start again from zero. This can't be undone.")
        }
    }

    /// Bytes per day over the last 30 days: one bar a day, today last.
    private var chart: some View {
        let days = lastDays(30)
        return Chart {
            ForEach(days) { day in
                BarMark(x: .value("Day", day.date, unit: .day), y: .value("Downloaded", day.size))
            }
            if let hovered, let day = days.first(where: { Calendar.current.isDate($0.date, inSameDayAs: hovered) }) {
                RuleMark(x: .value("Day", day.date, unit: .day))
                    .foregroundStyle(.secondary.opacity(0.3))
                    .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                        Text("\(day.date.formatted(.dateTime.day().month(.abbreviated))) · \(amount(day.size, day.files))")
                            .font(.caption)
                    }
            }
        }
        .chartXSelection(value: $hovered)
        .chartYAxis {
            AxisMarks { value in
                AxisGridLine()
                AxisValueLabel {
                    if let size = value.as(Int64.self) { Text(bytes(size)) }
                }
            }
        }
        .frame(height: 180)
        .padding(.top, 14)
    }
}
