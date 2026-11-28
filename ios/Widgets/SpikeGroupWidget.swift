import SwiftUI
import WidgetKit

// MARK: - PiP spike: the widget's side of the App Group test (throwaway branch, never merged)
//
// Step 6's widgets read a snapshot the app writes into the App Group. This one does exactly that, and
// writes back, so one look at the Home Screen says whether the folder is shared in this build: a free
// Apple ID from Xcode, or SideStore's re-signing (which renames the group with the team id).

struct SpikeGroupWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "spike.appgroup", provider: SpikeGroupProvider()) { entry in
            SpikeGroupView(entry: entry)
                .containerBackground(Color.black, for: .widget)
        }
        .configurationDisplayName(Text(verbatim: "Notchy spike: App Group"))
        .description(Text(verbatim: "Shows whether the app and this widget share a folder."))
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct SpikeGroupEntry: TimelineEntry {
    let date: Date
    let ok: Bool
    let lines: [String]
}

struct SpikeGroupProvider: TimelineProvider {
    func placeholder(in context: Context) -> SpikeGroupEntry {
        SpikeGroupEntry(date: Date(), ok: false, lines: ["…"])
    }

    func getSnapshot(in context: Context, completion: @escaping (SpikeGroupEntry) -> Void) {
        completion(Self.entry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SpikeGroupEntry>) -> Void) {
        completion(Timeline(entries: [Self.entry()], policy: .after(Date().addingTimeInterval(15 * 60))))
    }

    static func entry() -> SpikeGroupEntry {
        let time = Date().formatted(date: .omitted, time: .standard)
        guard let found = AppGroupProbe.resolve() else {
            return SpikeGroupEntry(date: Date(), ok: false,
                                   lines: ["NO container at \(time)"] + AppGroupProbe.candidates().map { $0.id })
        }
        var lines = [found.id, "via \(found.source)"]
        if let app = AppGroupProbe.read("probe-app"), let at = app["at"].flatMap({ ISO8601DateFormatter().date(from: $0) }) {
            lines.append("app wrote \(at.formatted(date: .omitted, time: .standard))")
        } else {
            lines.append("nothing from the app yet")
        }
        _ = AppGroupProbe.write("probe-widget")
        lines.append("widget wrote \(time)")
        return SpikeGroupEntry(date: Date(), ok: true, lines: lines)
    }
}

struct SpikeGroupView: View {
    let entry: SpikeGroupEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: entry.ok ? "checkmark.circle.fill" : "xmark.octagon.fill")
                    .foregroundColor(entry.ok ? Color(hex: "#34D399") : Color(hex: "#F4505E"))
                Text(verbatim: "App Group")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Color(hex: "#F5F6F8"))
            }
            ForEach(Array(entry.lines.enumerated()), id: \.offset) { _, line in
                Text(verbatim: line)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(Color(hex: "#9398A1"))
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
