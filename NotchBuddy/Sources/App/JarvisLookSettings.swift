import SwiftUI

/// Settings › Jarvis › the mascot's look: his two looks, one part at a time.
struct JarvisLookSettingsBox: View {
    @ObservedObject private var store = JarvisLookStore.shared

    private enum Which: Hashable { case christmas, everyday }

    @State private var which: Which
    /// Each look remembers the part it was left on.
    @State private var christmasPart = JarvisLook.Part.festiveEyes
    @State private var everydayPart = JarvisLook.Part.eyes

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 6)

    init() {
        // Opens on the look he has on.
        _which = State(initialValue: JarvisLookStore.shared.wearsChristmas(on: Date()) ? .christmas : .everyday)
    }

    private var look: JarvisLook { which == .christmas ? store.christmas : store.everyday }
    private var standard: JarvisLook { which == .christmas ? .christmas : .everyday }
    private var part: Binding<JarvisLook.Part> { which == .christmas ? $christmasPart : $everydayPart }
    private var parts: [JarvisLook.Part] {
        which == .christmas ? JarvisLook.Part.festive + JarvisLook.Part.everyday : JarvisLook.Part.everyday
    }

    private func write(_ look: JarvisLook) {
        if which == .christmas { store.christmas = look } else { store.everyday = look }
    }

    var body: some View {
        GroupBox("Mascot look") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 14) {
                    JarvisStillView(look: look, size: 122)
                        .frame(width: 116, height: 104)
                        .background(Color.black)
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                    VStack(alignment: .leading, spacing: 8) {
                        Picker("Which look to change", selection: $which) {
                            Text("Christmas").tag(Which.christmas)
                            Text("Everyday").tag(Which.everyday)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()

                        note(Text(verbatim: look.summary { L(key: $0) }))

                        if which == .christmas {
                            HStack {
                                Text("Use until January 6")
                                Spacer()
                                Toggle("Use the Christmas look until January 6", isOn: $store.usesChristmas)
                                    .labelsHidden()
                                    .toggleStyle(.switch)
                                    .controlSize(.small)
                            }
                        } else if store.wearsChristmas(on: Date()) {
                            note(Text("Comes back by itself when Christmas is over."))
                        } else {
                            note(Text("This is the one showing now."))
                        }
                    }
                }

                Divider()

                HStack {
                    Text("Piece")
                    Picker("Mascot piece", selection: part) {
                        ForEach(parts, id: \.self) { Text(loc: $0.title).tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 214, alignment: .leading)

                    Spacer()

                    if look != standard {
                        Button("Back to the default") { write(standard) }
                    }
                }

                tiles
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(6)
        }
    }

    private var tiles: some View {
        let part = part.wrappedValue, look = look
        return LazyVGrid(columns: columns, spacing: 6) {
            ForEach(part.options, id: \.id) { option in
                CharacterTile(name: option.tile, chosen: look.isWearing(part, option.id), shrinksName: true,
                              action: { write(look.wearing(part, option.id)) }) {
                    JarvisStillView(look: look.wearing(part, option.id), size: 74)
                }
                .help(L(key: option.name))
            }
        }
    }

    private func note(_ text: Text) -> some View {
        text.font(.system(size: 11))
            .foregroundColor(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
