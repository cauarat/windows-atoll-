#if !APPSTORE

import SwiftUI

/// Settings › Jarvis: what is told, until when, about whom, and how the card
/// behaves. The mascot's look has a box of its own (`JarvisLookSettingsBox`).
struct JarvisSettingsView: View {
    @ObservedObject var state: AppState
    @ObservedObject private var store = JarvisStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            box(nil, 10) {
                HStack {
                    Toggle("Receive notices from Jarvis", isOn: Binding(get: { store.enabled }, set: { store.setEnabled($0) }))
                    Spacer()
                    note(status)
                }
                Divider()
                HStack {
                    Text("Pause everything")
                    Spacer()
                    pausePicker
                }
                .disabled(!store.enabled)
                note("Notices come back on their own when the pause ends.")
            }
            Group {
                JarvisLookSettingsBox()
                kinds
                clients
                hours
                summaries
                cards
                search
            }
            .disabled(!store.enabled)
            .opacity(store.enabled ? 1 : 0.5)
        }
        .task { if store.enabled { await store.askSettings() } }
        .onChange(of: store.enabled) { _, on in if on { Task { await store.askSettings() } } }
    }

    // MARK: - Boxes

    private var kinds: some View {
        box("What to tell and until when", 7) {
            ForEach(JarvisKind.allCases, id: \.self) { kind in
                let rule = store.settings.rule(kind)
                HStack {
                    Toggle(isOn: Binding(get: { rule.isActive(at: Date()) }, set: { on in
                        // Ticking one whose term ran out starts it again.
                        if on { store.setTerm(kind, .always) } else { store.update { $0.rules[kind.rawValue] = .init(on: false, term: rule.term, until: rule.until) } }
                    })) { Text(loc: kind.title) }
                    Spacer()
                    if rule.term == .date, rule.isActive(at: Date()) {
                        DatePicker("", selection: Binding(get: { lastDay(rule.until) }, set: { day in
                            let end = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: day))
                            store.update { $0.rules[kind.rawValue] = .init(on: true, term: .date, until: end) }
                        }), in: Calendar.current.startOfDay(for: Date())..., displayedComponents: .date)
                        .labelsHidden().fixedSize()
                    }
                    Picker("", selection: Binding(get: { rule.term }, set: { store.setTerm(kind, $0) })) {
                        Text("Always").tag(JarvisSettings.Term.always)
                        Text("Only today").tag(JarvisSettings.Term.today)
                        Text("For 7 days").tag(JarvisSettings.Term.week)
                        Text("Until a date").tag(JarvisSettings.Term.date)
                    }
                    .labelsHidden().fixedSize().frame(width: 118, alignment: .trailing)
                    .disabled(!rule.isActive(at: Date()))
                }
            }
        }
    }

    private var clients: some View {
        box("Clients and stages", 10) {
            Picker("", selection: bind(\.clients)) {
                Text("Only mine").tag(JarvisSettings.Clients.mine)
                Text("Mine and unassigned").tag(JarvisSettings.Clients.mineOrNobody)
                Text("Everyone").tag(JarvisSettings.Clients.everyone)
            }
            .pickerStyle(.segmented).labelsHidden()
            LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)],
                      alignment: .leading, spacing: 8) {
                ForEach(JarvisStage.all, id: \.name) { stage in
                    HStack(spacing: 6) {
                        Toggle(isOn: Binding(get: { !store.settings.stagesOff.contains(stage.name) }, set: { on in
                            store.update { if on { $0.stagesOff.remove(stage.name) } else { $0.stagesOff.insert(stage.name) } }
                        })) { Text(verbatim: stage.name) }
                        Circle().fill(Color(hex: stage.hex)).frame(width: 8, height: 8)
                    }
                }
            }
        }
    }

    private var hours: some View {
        box("Days and hours", 10) {
            HStack(spacing: 14) {
                ForEach(1...7, id: \.self) { day in
                    Toggle(isOn: Binding(get: { store.settings.weekdays.contains(day) }, set: { on in
                        store.update { if on { $0.weekdays.insert(day) } else { $0.weekdays.remove(day) } }
                    })) { Text(verbatim: Self.weekday(day)) }
                }
            }
            HStack {
                Text("Tell me from")
                JarvisTimeField(minutes: bind(\.from))
                Text("to")
                JarvisTimeField(minutes: bind(\.to))
            }
            note("Outside these hours, the notice goes into the next summary.")
        }
    }

    private var summaries: some View {
        box("Summary of the day") {
            HStack {
                Text("Morning"); Spacer()
                JarvisTimeField(minutes: bind(\.morningAt)); small(bind(\.morningOn))
            }
            HStack {
                Text("End of day"); Spacer()
                JarvisTimeField(minutes: bind(\.eveningAt)); small(bind(\.eveningOn))
            }
        }
    }

    private var cards: some View {
        box("How the notice appears") {
            HStack {
                Text("Stays open for"); Spacer()
                Picker("", selection: bind(\.hold)) {
                    Text("5 seconds").tag(JarvisSettings.Hold.five)
                    Text("15 seconds").tag(JarvisSettings.Hold.fifteen)
                    Text("1 minute").tag(JarvisSettings.Hold.minute)
                    Text("Until I close it").tag(JarvisSettings.Hold.untilClosed)
                }
                .labelsHidden().fixedSize()
            }
            HStack {
                Text("Remind me again if I do nothing"); Spacer()
                Picker("", selection: bind(\.remind)) {
                    Text("No").tag(JarvisSettings.Remind.never)
                    Text("In 30 minutes").tag(JarvisSettings.Remind.halfHour)
                    Text("In 2 hours").tag(JarvisSettings.Remind.twoHours)
                }
                .labelsHidden().fixedSize()
            }
            Toggle("Stay open when I open a profile or an invoice", isOn: bind(\.staysOpenAfterProfile))
            Toggle("Play a sound", isOn: bind(\.playsSound))
        }
    }

    private var search: some View {
        box("Automatic search") {
            HStack {
                Text("Let Jarvis look for news on its own"); Spacer()
                small(Binding(get: { store.searchesAlone ?? false }, set: { store.setSearchesAlone($0) }))
                    .disabled(store.searchesAlone == nil)
            }
            note("Every 15 minutes, from 8h to 20h. When it is off, a new client is only noticed when you open Jarvis. This switch changes Jarvis itself.")
        }
    }

    // MARK: - Pause

    private enum Pause: Hashable { case none, hour, tomorrow, monday, running }

    private var pausePicker: some View {
        let running = store.settings.isPaused(at: Date())
        return Picker("", selection: Binding(get: { running ? Pause.running : .none }, set: { pick in
            let c = Calendar.current, today = c.startOfDay(for: Date())
            switch pick {
            case .none: store.pause(until: nil)
            case .hour: store.pause(until: Date().addingTimeInterval(3600))
            case .tomorrow: store.pause(until: c.date(byAdding: .day, value: 1, to: today))
            case .monday: store.pause(until: c.nextDate(after: Date(), matching: DateComponents(hour: 0, weekday: 2), matchingPolicy: .nextTime))
            case .running: break
            }
        })) {
            if running, let until = store.settings.pausedUntil {
                Text("Paused until \(until.formatted(.dateTime.day(.twoDigits).month(.twoDigits).hour().minute().locale(AppLanguage.current.locale)))").tag(Pause.running)
            }
            Text("Do not pause").tag(Pause.none)
            Text("For 1 hour").tag(Pause.hour)
            Text("Until tomorrow").tag(Pause.tomorrow)
            Text("Until Monday").tag(Pause.monday)
        }
        .labelsHidden().fixedSize()
    }

    private var status: LocalizedStringKey {
        switch store.link {
        case .off:    return "Off"
        case .trying: return "Connecting…"
        case .up:     return "Connected"
        case .down:   return "Jarvis is not answering"
        }
    }

    // MARK: - Pieces

    private func bind<T>(_ path: WritableKeyPath<JarvisSettings, T> & Sendable) -> Binding<T> {
        Binding(get: { store.settings[keyPath: path] }, set: { v in store.update { $0[keyPath: path] = v } })
    }

    private func lastDay(_ until: Date?) -> Date {
        (until ?? Date()).addingTimeInterval(-1)
    }

    private static func weekday(_ iso: Int) -> String {
        [L("Mon"), L("Tue"), L("Wed"), L("Thu"), L("Fri"), L("Sat"), L("Sun")][iso - 1]
    }

    private func note(_ text: LocalizedStringKey) -> some View {
        Text(text).font(.system(size: 11)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func small(_ on: Binding<Bool>) -> some View {
        Toggle("", isOn: on).labelsHidden().toggleStyle(.switch).controlSize(.small)
    }

    private func box<C: View>(_ title: LocalizedStringKey?, _ spacing: CGFloat = 8, @ViewBuilder _ content: () -> C) -> some View {
        let inner = VStack(alignment: .leading, spacing: spacing) { content() }
            .frame(maxWidth: .infinity, alignment: .leading).padding(6)
        return Group { if let title { GroupBox(title) { inner } } else { GroupBox { inner } } }
    }
}

/// "08:30", put back to what it was when what is typed is no time.
private struct JarvisTimeField: View {
    @Binding var minutes: Int
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("", text: $text)
            .textFieldStyle(.roundedBorder).labelsHidden().frame(width: 58)
            .focused($focused)
            .onAppear { text = JarvisTime.clock(minutes) }
            .onChange(of: minutes) { _, now in text = JarvisTime.clock(now) }
            .onChange(of: focused) { _, on in if !on { commit() } }
            .onSubmit(commit)
            .onDisappear(perform: commit)
    }

    private func commit() {
        guard !text.isEmpty else { return }
        if let typed = JarvisTime.minutes(text) { minutes = typed }
        text = JarvisTime.clock(minutes)
    }
}

#endif
