import SwiftUI

// MARK: - Settings on the phone
//
// Few, because the computer owns the real ones: which computer this is, where Mochi sits (the top or
// the bottom of the screen, and the Lock Screen), whether he talks, which notifications come, and
// unpairing.

struct SettingsSheet: View {
    @EnvironmentObject private var store: PhoneStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage("phoneSounds") private var sounds = true
    @AppStorage("notifyFinished") private var notifyFinished = true
    @AppStorage(LiveActivityController.enabledKey) private var lockScreen = true
    @AppStorage(PhoneIslandPlace.key) private var place: PhoneIslandPlace = .top
    @State private var confirmUnpair = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        MiniMochi(state: store.isConnected ? .idle : .sleeping, color: nil, character: MochiCharacter(), size: 40)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: store.computerName.isEmpty ? "—" : store.computerName)
                                .font(.system(size: 15, weight: .semibold))
                            Text(store.isConnected ? "Connected" : "Not connected")
                                .font(.system(size: 12))
                                .foregroundColor(store.isConnected ? IslandPalette.added : IslandPalette.secondary)
                        }
                    }
                    if let c = store.computer {
                        LabeledContent("Address") { Text(verbatim: "\(c.host):\(c.port)").monospaced().font(.system(size: 12)) }
                    }
                    if store.isConnected {
                        LabeledContent("Shared by your computer") {
                            Text(verbatim: sharedSummary).font(.system(size: 12)).multilineTextAlignment(.trailing)
                        }
                    }
                } header: {
                    Text("Your computer")
                }

                // Every place can be reached without dragging, as from the desktop's menu per display:
                // VoiceOver cannot carry the island.
                Section {
                    Picker("Where Notchy sits", selection: $place) {
                        ForEach(PhoneIslandPlace.allCases, id: \.self) { p in
                            Text(p.label).tag(p)
                        }
                    }
                    .pickerStyle(.segmented)
                    Toggle("Mochi on the Lock Screen", isOn: $lockScreen)
                        .onChange(of: lockScreen) { _, on in if !on { LiveActivityController.shared.end() } }
                } header: {
                    Text("Where Notchy sits")
                } footer: {
                    Text("Or press and hold the middle of the island's top edge, then drag it up or down. Let go on a lit spot to snap there.")
                }

                Section {
                    Toggle("Sounds", isOn: $sounds)
                    Toggle("Notify me when an agent finishes", isOn: $notifyFinished)
                } footer: {
                    Text("Permission requests and questions always notify you. With no push server in between, notifications come while Notchy is open or was just put away.")
                }

                Section {
                    Button("Unpair this phone", role: .destructive) { confirmUnpair = true }
                } footer: {
                    Text("Notchy talks only to your computer, over your local network. No account, no server, no analytics.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color(hex: "#0E0F11"))
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .confirmationDialog("Unpair this phone?", isPresented: $confirmUnpair, titleVisibility: .visible) {
                Button("Unpair", role: .destructive) {
                    store.unpair()
                    dismiss()
                }
            } message: {
                Text("To pair again, show the pairing code in Notchy's Settings on your computer and scan it.")
            }
        }
        .preferredColorScheme(.dark)
    }

    private var sharedSummary: String {
        var parts: [String] = [String(localized: "Agents")]
        if store.caps.contains("details") { parts.append(String(localized: "Steps")) }
        if store.caps.contains("diffs") { parts.append(String(localized: "Diffs")) }
        if store.caps.contains("answers") { parts.append(String(localized: "Questions")) }
        if store.caps.contains("chat") { parts.append(String(localized: "Chat")) }
        if store.caps.contains(PhoneLinkServices.capInbox) { parts.append(String(localized: "Messages")) }
        if store.caps.contains(PhoneLinkServices.capReplies) { parts.append(String(localized: "Replies")) }
        if store.caps.contains(PhoneLinkServices.capNowPlaying) { parts.append(String(localized: "Now Playing")) }
        if store.caps.contains(PhoneLinkServices.capAgenda) { parts.append(String(localized: "Agenda")) }
        return parts.joined(separator: ", ")
    }
}
