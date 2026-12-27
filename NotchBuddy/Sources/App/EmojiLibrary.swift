import CoreText
import Foundation

/// The catalogue the tray shows, in the language the app is in.
///
/// Read the first time a message is on screen and kept from then on, away from
/// the main thread: it is a hundred-odd kilobytes, and only one language of it
/// is ever in memory.
@MainActor
final class EmojiLibrary: ObservableObject {
    static let shared = EmojiLibrary()

    @Published private(set) var catalog: EmojiCatalog?
    /// The whole catalogue laid out in lines, once, for the open tray.
    private(set) var rows: [EmojiCatalog.Row] = []

    private var language: String?

    private init() {}

    func load() {
        let wanted = AppLanguage.current.resolved.rawValue
        guard language != wanted else { return }
        language = wanted
        Task.detached(priority: .userInitiated) {
            let read = Self.read(wanted)
            await self.take(read, for: wanted)
        }
    }

    private func take(_ read: EmojiCatalog?, for wanted: String) {
        // The language was changed again while this one was being read.
        guard language == wanted else { return }
        if read == nil { appendAppLog("island.log", "emoji: no catalogue for \(wanted)") }
        rows = read?.rows ?? []
        catalog = read
    }

    nonisolated private static func read(_ language: String) -> EmojiCatalog? {
        guard let url = Bundle.main.url(forResource: language, withExtension: "json", subdirectory: "emojis"),
              let data = try? Data(contentsOf: url) else { return nil }
        let font = CTFontCreateWithName("AppleColorEmoji" as CFString, 20, nil)
        return EmojiCatalog(json: data) { canDraw($0, in: font) }
    }

    /// Whether this Mac has a picture for it: one glyph, from the emoji font.
    /// One it does not know comes back as a box, or as its parts side by side.
    nonisolated private static func canDraw(_ character: String, in font: CTFont) -> Bool {
        let text = NSAttributedString(string: character,
                                      attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
        let line = CTLineCreateWithAttributedString(text)
        guard CTLineGetGlyphCount(line) == 1, let runs = CTLineGetGlyphRuns(line) as? [CTRun], let run = runs.first,
              let used = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] else { return false }
        return (CTFontCopyPostScriptName(used as! CTFont) as String).contains("Emoji")
    }
}
