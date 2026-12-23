import Combine
import Foundation

/// What Jarvis looks like: a Mochi's own parts plus a few drawn only for him
/// (the headset, the face screen, the monocle, what is on his chest) and one
/// colour for everything on him that lights up.
///
/// Ids, not enums, and `""` is nothing: the form the preview he was approved in
/// stores, and one a later build can add a part to without an older one losing
/// the rest. An id this build does not know becomes his default for that part.
struct JarvisLook: Codable, Equatable, Sendable {
    var body = ""
    var tone = "#6E747E"
    var eyes = "glossy"
    var head = "headset"
    var chest = ""
    var light = "#2fd8a5"
    var festiveHead = ""
    var festiveEyes = ""
    var festiveTexture = ""
    var festiveExtra = ""

    static let everyday = JarvisLook()
    /// Sleepy behind the tree glasses.
    static let christmas = JarvisLook(eyes: "sleepy", festiveEyes: "treeGlasses")

    init(body: String = "", tone: String = "#6E747E", eyes: String = "glossy", head: String = "headset",
         chest: String = "", light: String = "#2fd8a5", festiveHead: String = "", festiveEyes: String = "",
         festiveTexture: String = "", festiveExtra: String = "") {
        self.body = body; self.tone = tone; self.eyes = eyes; self.head = head
        self.chest = chest; self.light = light
        self.festiveHead = festiveHead; self.festiveEyes = festiveEyes
        self.festiveTexture = festiveTexture; self.festiveExtra = festiveExtra
    }

    /// Tolerant part by part: a missing or unknown one never costs the others.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        for part in Part.allCases {
            guard let key = CodingKeys(stringValue: part.rawValue),
                  let id = try? c.decode(String.self, forKey: key),
                  part.options.contains(where: { $0.id == id }) else { continue }
            self[part] = id
        }
    }

    // MARK: - Parts

    /// The raw values are the stored keys.
    enum Part: String, CaseIterable, Sendable {
        case eyes, head, chest, body, tone, light
        case festiveEyes, festiveHead, festiveTexture, festiveExtra

        var isFestive: Bool {
            switch self {
            case .festiveEyes, .festiveHead, .festiveTexture, .festiveExtra: return true
            default: return false
            }
        }

        static let everyday = allCases.filter { !$0.isFestive }
        static let festive = allCases.filter(\.isFestive)

        /// A catalogue key, like every name here: translated where it is drawn.
        var title: String {
            switch self {
            case .eyes:           return "Eyes"
            case .head:           return "On the head"
            case .chest:          return "On the chest"
            case .body:           return "Body"
            case .tone:           return "Shade of gray"
            case .light:          return "Light color"
            case .festiveEyes:    return "Christmas glasses and eyes"
            case .festiveHead:    return "Hats and ornaments"
            case .festiveTexture: return "Christmas pattern"
            case .festiveExtra:   return "Christmas extras"
            }
        }

        /// In picker order.
        var options: [Option] {
            switch self {
            case .eyes:
                return [.init("", "Standard"), .init("dot", "Dotted"), .init("glossy", "Big"),
                        .init("pixel", "Pixels"), .init("sleepy", "Sleepy"), .init("visor", "Visor band"),
                        .init("shades", "Sunglasses"), .init("screen", "Face screen"), .init("monocle", "Monocle")]
            case .head:
                return [.init("", "Nothing"), .init("antenna", "Antenna"), .init("headset", "Operator headset"),
                        .init("headsetXmas", "Christmas headset"), .init("catEars", "Ears"), .init("horns", "Horns"),
                        .init("sprout", "Sprout"), .init("sparkles", "Sparkles"), .init("bow", "Bow"),
                        .init("crown", "Crown"), .init("beret", "Beret")]
            case .chest:
                return [.init("", "Nothing"), .init("tie", "Bow tie"), .init("core", "Chest light"),
                        .init("badge", "J badge")]
            case .body:
                return [.init("", "Classic"), .init("round", "Round"), .init("boxy", "Square"),
                        .init("fluffy", "Fuzzy"), .init("pointy", "Pointy"), .init("heart", "Heart"),
                        .init("frog", "Frog")]
            case .tone:
                return [.init("#6E747E", "Dark gray"), .init("#5C626C", "Darker"), .init("#4C525C", "Graphite"),
                        .init("#5F6B7D", "Bluish dark"), .init("#77716B", "Warm dark")]
            case .light:
                return [.init("#2fd8a5", "Green"), .init("#5ACBE2", "Cyan"), .init("#7CC7FF", "Blue"),
                        .init("#F7B32B", "Amber"), .init("#EAF2FF", "White"), .init("#9D8CFF", "Violet"),
                        .init("#FF4D6D", "Coral")]
            case .festiveEyes:
                return [.init("", "Nothing"), .init("starEye", "Stars"), .init("snowflake", "Flakes"),
                        .init("coal", "Coal"), .init("bauble", "Baubles"), .init("peppermint", "Mint"),
                        .init("bulb", "Bulbs"), .init("jolly", "Jolly"),
                        .init("treeGlasses", "Little tree glasses", tile: "Tree specs"),
                        .init("wreathGlasses", "Wreath glasses", tile: "Wreath specs")]
            case .festiveHead:
                return [.init("", "Nothing"), .init("topHat", "Top hat"), .init("santaHat", "Christmas hat"),
                        .init("elfHat", "Elf hat"), .init("elfEars", "Elf ears"), .init("antlers", "Antlers"),
                        .init("beanie", "Beanie"), .init("treeStar", "Star"), .init("holly", "Holly"),
                        .init("halo", "Halo"), .init("earmuffs", "Earmuffs (no headset)"), .init("giftBow", "Gift bow")]
            case .festiveTexture:
                return [.init("", "Nothing"), .init("sweater", "Sweater"), .init("candyCane", "Candy cane"),
                        .init("snowCap", "Snow"), .init("gingerbread", "Cookie"), .init("giftWrap", "Gift"),
                        .init("frost", "Ice"), .init("snowyPines", "Pines")]
            case .festiveExtra:
                return [.init("", "Nothing"), .init("scarf", "Scarf"), .init("beard", "Beard"),
                        .init("lights", "String lights"), .init("snowfall", "Falling snow"),
                        .init("redNose", "Red nose"), .init("wreath", "Wreath"), .init("bell", "Jingle bell"),
                        .init("carrot", "Carrot nose")]
            }
        }
    }

    struct Option: Equatable, Sendable {
        let id, name: String
        /// What fits under a tile, where the whole name does not.
        let tile: String

        init(_ id: String, _ name: String, tile: String? = nil) {
            self.id = id; self.name = name; self.tile = tile ?? name
        }
    }

    subscript(part: Part) -> String {
        get {
            switch part {
            case .eyes: return eyes
            case .head: return head
            case .chest: return chest
            case .body: return body
            case .tone: return tone
            case .light: return light
            case .festiveEyes: return festiveEyes
            case .festiveHead: return festiveHead
            case .festiveTexture: return festiveTexture
            case .festiveExtra: return festiveExtra
            }
        }
        set {
            switch part {
            case .eyes: eyes = newValue
            case .head: head = newValue
            case .chest: chest = newValue
            case .body: body = newValue
            case .tone: tone = newValue
            case .light: light = newValue
            case .festiveEyes: festiveEyes = newValue
            case .festiveHead: festiveHead = newValue
            case .festiveTexture: festiveTexture = newValue
            case .festiveExtra: festiveExtra = newValue
            }
        }
    }

    // MARK: - The rules

    private static func isHeadset(_ id: String) -> Bool { id.hasPrefix("headset") }
    /// Glasses go over the eyes; the other Christmas eyes take their place.
    private static func goesOverEyes(_ id: String) -> Bool {
        id.isEmpty || id == "treeGlasses" || id == "wreathGlasses"
    }

    /// A hat goes over the headset; only the earmuffs take its place.
    var wearsHeadset: Bool { Self.isHeadset(head) && festiveHead != "earmuffs" }

    /// The light only shows on parts that shine.
    var usesLight: Bool {
        (["visor", "shades", "screen"].contains(eyes) && festiveEyes.isEmpty)
            || (head == "antenna" && festiveHead.isEmpty)
            || wearsHeadset
            || (!chest.isEmpty && chest != "tie")
    }

    /// One part changed, and off comes whatever it cannot be worn with.
    func wearing(_ part: Part, _ id: String) -> JarvisLook {
        var look = self
        look[part] = id
        func alone(_ id: String) -> Bool { !id.isEmpty && !Self.isHeadset(id) }
        if part == .head, alone(id) { look.festiveHead = "" }
        if part == .festiveHead, !id.isEmpty, alone(look.head) { look.head = "" }
        if part == .eyes, !Self.goesOverEyes(look.festiveEyes) { look.festiveEyes = "" }
        return look
    }

    func isWearing(_ part: Part, _ id: String) -> Bool {
        self[part] == id && !(part == .eyes && !Self.goesOverEyes(festiveEyes))
    }

    /// The Mochi underneath: his own parts are drawn over this one.
    var character: MochiCharacter {
        let eye = eyes == "screen" ? "visor" : eyes == "monocle" ? "dot" : eyes
        func some(_ id: String) -> String? { id.isEmpty ? nil : id }
        return MochiCharacter(accessory: MochiAccessory(rawValue: head), eye: MochiEye(rawValue: eye),
                              shape: MochiShape(rawValue: body),
                              festive: MochiFestive(head: some(festiveHead), eyes: some(festiveEyes),
                                                    texture: some(festiveTexture), extra: some(festiveExtra)).orNil)
    }

    /// "Classic body, dark gray, eyes: big, operator headset, green light."
    ///
    /// `translate` turns a catalogue key into the chosen language, so this file
    /// needs nothing of the app and its test can read every language.
    func summary(_ translate: (String) -> String) -> String {
        let christmas = translate("Christmas")
        func name(_ part: Part) -> String {
            let text = translate(part.options.first { $0.id == self[part] }?.name ?? "")
            // "J badge" keeps its J, and Christmas its C.
            guard text.dropFirst().first?.isLowercase == true, !text.hasPrefix(christmas) else { return text }
            return text.prefix(1).lowercased() + text.dropFirst()
        }
        func put(_ key: String, _ value: String) -> String {
            translate(key).replacingOccurrences(of: "%@", with: value)
        }
        var parts = [put("%@ body", name(.body)), name(.tone)]
        parts.append(["visor", "shades", "screen", "monocle"].contains(eyes) ? name(.eyes) : put("eyes: %@", name(.eyes)))
        if !head.isEmpty, !Self.isHeadset(head) || wearsHeadset { parts.append(name(.head)) }
        if !chest.isEmpty { parts.append(name(.chest)) }
        for part in [Part.festiveHead, .festiveEyes, .festiveTexture, .festiveExtra] where !self[part].isEmpty {
            let text = name(part)
            parts.append(text.localizedCaseInsensitiveContains(christmas) ? text : put("%@ (Christmas)", text))
        }
        if usesLight { parts.append(put("%@ light", name(.light))) }
        let line = parts.joined(separator: ", ") + "."
        return line.prefix(1).uppercased() + line.dropFirst()
    }
}

// MARK: - The radar

/// How far the radar on his headset has swept, and its breath.
///
/// No clock of its own: whoever draws the frame moves it by that frame's time,
/// so a mascot that is not being drawn has a radar that is not turning.
struct JarvisRadar: Equatable, Sendable {
    private(set) var spin = Double.pi
    private(set) var beat = 0.99
    private var clock = 0.0

    enum Pace: Sendable { case resting, working, sleeping }

    /// Calm at rest, quicker at work.
    mutating func advance(_ dt: Double, _ pace: Pace) {
        clock += dt
        let speed = pace == .working ? 3.5 : pace == .sleeping ? 0.5 : 1.6
        spin = (spin + dt * speed).truncatingRemainder(dividingBy: .pi * 2)
        beat = pace == .working ? 0.88 + sin(clock * 6) * 0.12 : 0.94 + sin(clock * 1.4) * 0.05
    }
}

// MARK: - The store

/// His two looks: the everyday one, and Christmas's, which comes off by itself
/// after January 6.
@MainActor
final class JarvisLookStore: ObservableObject {
    static let shared = JarvisLookStore()

    static let everydayKey = "jarvisLookEveryday"
    static let christmasKey = "jarvisLookChristmas"
    static let usesChristmasKey = "jarvisUsesChristmasLook"

    @Published var everyday: JarvisLook { didSet { save(everyday, Self.everydayKey) } }
    @Published var christmas: JarvisLook { didSet { save(christmas, Self.christmasKey) } }
    /// Whether the Christmas look is worn while it is the season.
    @Published var usesChristmas: Bool { didSet { defaults.set(usesChristmas, forKey: Self.usesChristmasKey) } }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        func load(_ key: String) -> JarvisLook? {
            defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(JarvisLook.self, from: $0) }
        }
        everyday = load(Self.everydayKey) ?? .everyday
        christmas = load(Self.christmasKey) ?? .christmas
        usesChristmas = defaults.object(forKey: Self.usesChristmasKey) as? Bool ?? true
    }

    /// What he has on now.
    var worn: JarvisLook { worn(on: Date()) }

    func worn(on date: Date, calendar: Calendar = .current) -> JarvisLook {
        wearsChristmas(on: date, calendar: calendar) ? christmas : everyday
    }

    func wearsChristmas(on date: Date, calendar: Calendar = .current) -> Bool {
        usesChristmas && MochiFestive.isInSeason(date, calendar: calendar)
    }

    /// Everything as it came.
    func reset() {
        everyday = .everyday
        christmas = .christmas
        usesChristmas = true
    }

    private func save(_ look: JarvisLook, _ key: String) {
        guard let data = try? JSONEncoder().encode(look) else { return }
        defaults.set(data, forKey: key)
    }
}
