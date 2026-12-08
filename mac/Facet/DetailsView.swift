import Charts
import SwiftUI

/// "Download details": live progress of one download, its connections (a torrent: its peers),
/// the speed of the last minute and its own speed limit.
struct DetailsView: View {
    let id: String
    private var store = Store.shared
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var details: ItemDetails?
    @State private var pinned = false
    /// The limit as just set here, in bytes per second, until the core's item has it.
    @State private var limitDraft: Int64?

    init(id: String) {
        self.id = id
    }

    var body: some View {
        window
            .onAppear { store.openDetails.insert(id) }
            .onDisappear { store.openDetails.remove(id) }
    }

    @ViewBuilder private var window: some View {
        if let item = store.items[id] {
            content(item, Row(item: item, progress: store.progress[id]))
                // The Downloads menu acts on this download; it reads it from what has the keyboard.
                .focusedSceneValue(\.downloads, DownloadsTarget(ids: [id]))
                .focusable()
                .focusEffectDisabled()
                .task(id: id) {
                    while !Task.isCancelled {
                        // A failed read keeps the last one.
                        if let read = try? await Core.invoke("item_details", ["id": id], returning: ItemDetails.self) {
                            details = read
                        }
                        try? await Task.sleep(for: .milliseconds(500))
                    }
                }
        } else {
            ContentUnavailableView("This download no longer exists.", systemImage: "info.circle")
                .frame(width: 420, height: 200)
        }
    }

    private func content(_ item: DownloadItem, _ row: Row) -> some View {
        let status = row.status
        let known = status == .completed || row.size > 0 || row.progress?.fraction != nil
        let percent = known ? "\(Int(row.fraction * 100))%" : nil
        return VStack(spacing: 0) {
            hero(item, status)
            meter(item, row, percent: percent)
            Divider()
            HStack(alignment: .top, spacing: 20) {
                // More connections than fit scroll; the rest of the window stays put.
                ScrollView { lanes(item, status) }
                speedPanel(row.speed)
            }
            .padding(20)
            .frame(maxHeight: .infinity, alignment: .top)
            Divider()
            footer(item, status).glassButtons()
        }
        .frame(minWidth: 620, minHeight: 500)
        .navigationTitle([status.label, status == .completed ? nil : percent, item.fileName].compactMap { $0 }.joined(separator: " · "))
        .toolbar {
            Toggle(isOn: $pinned) { Label("Keep on Top", systemImage: pinned ? "pin.fill" : "pin") }
                .help(pinned ? "Unpin from top" : "Keep on top")
                .onChange(of: pinned) { NSApp.keyWindow?.level = pinned ? .floating : .normal }
        }
    }

    private func hero(_ item: DownloadItem, _ status: Status) -> some View {
        HStack(spacing: 12) {
            Image(nsImage: NSWorkspace.shared.icon(for: .init(filenameExtension: (item.fileName as NSString).pathExtension) ?? .data))
                .resizable().frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.fileName).font(.headline).lineLimit(1).truncationMode(.middle).help(item.fileName)
                HStack(spacing: 4) {
                    Text(item.finalUrl ?? item.url).font(.callout).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                    Button("Copy Address", systemImage: "doc.on.doc") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(item.url, forType: .string)
                    }
                    .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            badge(status.label, status == .failed ? .red : status == .completed ? .green : status.isActive ? .accentColor : .secondary)
                .help(store.progress[id]?.detail ?? "")
            if item.resumable != false, status != .completed {
                badge("Resumable", .green)
            }
        }
        .padding(20)
    }

    private func badge(_ text: String, _ color: Color) -> some View {
        Text(text).font(.caption.weight(.medium)).foregroundStyle(color)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(color.opacity(0.14), in: Capsule())
            .fixedSize()
    }

    private func meter(_ item: DownloadItem, _ row: Row, percent: String?) -> some View {
        let done = row.status == .completed ? max(row.size, item.downloaded) : row.progress?.downloaded ?? item.downloaded
        let active = details?.segments.filter(\.isActive).count ?? 0
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(percent ?? "—").font(.system(size: 34, weight: .semibold)).monospacedDigit()
                Text("\(bytes(done)) of \(row.size > 0 ? bytes(row.size) : "unknown")")
                    .foregroundStyle(.secondary).monospacedDigit()
                Spacer()
                kpi("Speed", speed(row.speed))
                kpi("Time left", row.status == .downloading && row.eta != .max
                    ? Duration.seconds(row.eta).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow)) : "—")
                if item.kind == "torrent" {
                    kpi("Peers", "\(details?.torrent?.peers.count ?? row.progress?.connections ?? 0)")
                } else {
                    kpi("Connections", "\(active) / \(item.connections)")
                }
            }
            ProgressView(value: min(max(row.fraction, 0), 1))
            HStack(spacing: 10) {
                Text("File map").font(.caption).foregroundStyle(.secondary)
                FileMap(item: item, details: details, complete: row.status == .completed).frame(height: 10)
                Text(row.status == .completed ? "" : mapNote(item)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            if row.status == .failed, let error = item.error {
                Label(error, systemImage: "exclamationmark.octagon.fill").foregroundStyle(.red)
                    .textSelection(.enabled)
            }
        }
        .padding([.horizontal, .bottom], 20)
    }

    private func mapNote(_ item: DownloadItem) -> String {
        if item.kind != "torrent" {
            let count = details?.segments.count ?? 0
            return count == 1 ? "1 segment" : "\(count) segments"
        }
        return details?.torrent?.pieces.map { "Pieces \($0.done) / \($0.total)" } ?? "—"
    }

    private func kpi(_ name: String, _ value: String) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(name).font(.caption).foregroundStyle(.secondary)
            Text(value).monospacedDigit()
        }
        .frame(minWidth: 70, alignment: .trailing)
    }

    /// One lane per connection being used right now, or per peer of a torrent.
    private func lanes(_ item: DownloadItem, _ status: Status) -> some View {
        let torrent = item.kind == "torrent"
        // HLS and DASH count media segments, not bytes.
        let counted = item.kind == "hls" || item.kind == "dash"
        // Numbered among all segments, so a lane has its segment's colour in the file map.
        let active = Array((details?.segments ?? []).enumerated()).filter { $0.element.state == "active" }
        let peers = details?.torrent?.peers ?? []
        let top = Double(max(1, peers.map(\.speed).max() ?? 1))
        return VStack(alignment: .leading, spacing: 8) {
            Text(torrent ? "Peers" : "Connections").font(.subheadline.weight(.semibold))
            if status == .completed {
                Text("Download complete.").foregroundStyle(.secondary)
            } else if torrent {
                if peers.isEmpty { Text("No peers connected yet.").foregroundStyle(.secondary) }
                ForEach(Array(peers.prefix(12).enumerated()), id: \.offset) { index, peer in
                    lane(index, colour: index, Double(peer.speed) / top, peer.client ?? peer.address, speed(peer.speed))
                        .help(peer.address)
                }
            } else {
                if active.isEmpty { Text("No active connections.").foregroundStyle(.secondary) }
                ForEach(Array(active.prefix(12).enumerated()), id: \.offset) { index, found in
                    let segment = found.element
                    lane(index, colour: found.offset, segment.fraction,
                         counted ? "Segment \(segment.start + 1)" : "\(bytes(segment.start))–\(bytes(segment.end))",
                         counted ? "" : speed(segment.speed))
                }
                if active.count > 12 {
                    Text("+ \(active.count - 12) more connections").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func lane(_ index: Int, colour: Int, _ fraction: Double, _ what: String, _ rate: String) -> some View {
        HStack(spacing: 8) {
            Text(String(format: "%02d", index + 1)).foregroundStyle(.secondary)
            ProgressView(value: min(max(fraction, 0), 1)).tint(laneColor(colour)).frame(width: 90)
            Text(what).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 4)
            Text(rate).foregroundStyle(.secondary)
        }
        .font(.caption).monospacedDigit()
    }

    private func speedPanel(_ now: Int64) -> some View {
        let history = Array((details?.speedHistory ?? []).suffix(60))
        // The newest sample is the live speed.
        let samples = history.isEmpty ? [] : history.dropLast() + [now > 0 ? now : history[history.count - 1]]
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Speed").font(.subheadline.weight(.semibold))
                Text("last 60 s").font(.caption).foregroundStyle(.secondary)
            }
            Chart(Array(samples.enumerated()), id: \.offset) { second, rate in
                AreaMark(x: .value("Second", second), y: .value("Speed", rate)).foregroundStyle(.tint.opacity(0.2))
                LineMark(x: .value("Second", second), y: .value("Speed", rate))
            }
            .chartXAxis(.hidden)
            .chartXScale(domain: 0...59)
            .chartYAxis {
                AxisMarks { value in
                    AxisGridLine()
                    AxisValueLabel { Text(speed(value.as(Int64.self) ?? 0)) }
                }
            }
            .frame(height: 150)
            HStack {
                kpi("Now", speed(now))
                kpi("Average", speed(history.isEmpty ? 0 : history.reduce(0, +) / Int64(history.count)))
                kpi("Peak", speed(history.max() ?? 0))
            }
        }
        .frame(width: 280)
    }

    private func footer(_ item: DownloadItem, _ status: Status) -> some View {
        let limit = limitDraft ?? item.speedLimit
        let global = store.settings["downloads"]
        return HStack {
            if status != .completed {
                Toggle("Limit", isOn: Binding(
                    get: { limit > 0 },
                    set: { setLimit($0 ? (limit > 0 ? limit : 2 * 1024 * 1024) : 0) }))
                    .toggleStyle(.switch).controlSize(.small)
                if limit > 0 {
                    TextField("Speed limit", value: Binding(get: { limit / 1024 }, set: { setLimit(max(1, $0) * 1024) }), format: .number)
                        .frame(width: 70).multilineTextAlignment(.trailing)
                        // Return sets the limit; without this it also presses Pause.
                        .onSubmit {}
                    Text("KB/s").foregroundStyle(.secondary)
                } else if global["speedLimiterEnabled"].bool == true, let rate = global["speedLimit"].number {
                    Text("(global \(speed(Int64(rate))) applies)").foregroundStyle(.secondary)
                }
            }
            Spacer()
            // Cancel stops the download and closes the window; it stays in the list.
            if status != .completed {
                Button("Cancel") {
                    if status.canPause { store.invoke("pause_items", ["ids": [id]]) }
                    dismissWindow(id: "details", value: id)
                }
                .help("Stops the download and closes this window. It stays in the list, to resume or delete it there.")
            }
            Button("Folder", systemImage: "folder") {
                if FileManager.default.fileExists(atPath: item.fileURL.path) {
                    NSWorkspace.shared.activateFileViewerSelecting([item.fileURL])
                } else {
                    NSWorkspace.shared.open(URL(fileURLWithPath: item.saveDir))
                }
            }
            if status == .completed {
                Button("Open") { NSWorkspace.shared.open(item.fileURL) }.keyboardShortcut(.defaultAction).prominentGlassButton()
            } else if status.canPause {
                Button("Pause") { store.invoke("pause_items", ["ids": [id]]) }.keyboardShortcut(.defaultAction).prominentGlassButton()
            } else {
                Button("Resume") { store.invoke("start_items", ["ids": [id]]) }.keyboardShortcut(.defaultAction).prominentGlassButton()
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
    }

    private func setLimit(_ rate: Int64) {
        limitDraft = rate
        store.invoke("update_item", ["id": id, "patch": ["speedLimit": rate]])
    }
}

private func speed(_ rate: Int64) -> String {
    rate > 0 ? bytes(rate) + "/s" : "—"
}

private func laneColor(_ index: Int) -> Color {
    Color(hue: Double(index * 5 % 12) / 12, saturation: 0.65, brightness: 0.85)
}

/// Where in the file each connection is: a coloured stretch per segment, filled as far as it
/// has come. A torrent: its pieces, each run as opaque as the share of it already in.
private struct FileMap: View {
    let item: DownloadItem
    let details: ItemDetails?
    let complete: Bool

    var body: some View {
        Canvas { context, size in
            func bar(_ from: Double, _ to: Double, _ color: Color) {
                let rect = CGRect(x: from * size.width, y: 0, width: max(1, (to - from) * size.width), height: size.height)
                context.fill(Path(rect), with: .color(color))
            }
            if complete {
                bar(0, 1, .accentColor)
            } else if let pieces = details?.torrent?.pieces, !pieces.map.isEmpty {
                let count = Double(pieces.map.count)
                for (index, share) in pieces.map.enumerated() where share > 0 {
                    bar(Double(index) / count, Double(index + 1) / count, Color.accentColor.opacity(0.3 + 0.7 * min(1, share)))
                }
            } else if let segments = details?.segments, !segments.isEmpty {
                let counted = item.kind == "hls" || item.kind == "dash"
                let total = Double(counted ? Int64(segments.count) : item.size ?? 0)
                guard total > 0 else { return }
                for (index, segment) in segments.enumerated() {
                    let (from, to) = (Double(segment.start) / total, Double(segment.end) / total)
                    bar(from, from + (to - from) * segment.fraction, laneColor(index))
                }
            }
        }
        .background(.quaternary)
        .clipShape(Capsule())
    }
}
