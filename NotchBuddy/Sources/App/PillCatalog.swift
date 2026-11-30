import Foundation

// MARK: - Pill category

enum PillCategory: String, CaseIterable {
    case workspace
    case service

    var title: String {
        switch self {
        case .workspace: return "Where you code"
        case .service:   return "Services"
        }
    }
}

// MARK: - Pill definition

struct PillDefinition {
    let id:         String
    let name:       String
    let color:      String
    let category:   PillCategory
    /// Label shown next to the task name in the idle card header.
    let subtitle:   String
    /// An SF Symbol for the button on the island's edge.
    ///
    /// There is no brand artwork in this repository and adding twenty logos
    /// would be a licensing question of its own, so each pill borrows a symbol
    /// that says what it is for. A name macOS does not know draws nothing, so
    /// the button falls back to the pill's initial on its own colour — which is
    /// how it already tells itself apart everywhere else.
    ///
    /// Ignored when `logo` is set.
    var icon:       String = "circle.fill"
    /// A mark drawn in code, for a pill that has one. Takes over from `icon`.
    ///
    /// The rule above still holds: no bitmaps, and no helping yourself to
    /// twenty trademarks. Ato is the single exception, added on request.
    /// Drawing it keeps the promise the rest of the app already keeps — the
    /// character and the site mark are paths too, so `Assets.xcassets` goes on
    /// holding nothing but the app's own icons. A second one is a licensing
    /// question to settle before it is a drawing problem.
    ///
    /// A path cannot fail to resolve the way a symbol name can, so a pill with
    /// a logo needs no initial underneath it.
    var logo:       PillLogo? = nil
    let source:     AgentSource
    var comingSoon: Bool = false
    var githubOnly: Bool = false

    /// A face this pill ships with, for one that is not standing in for an
    /// outside brand and so has nobody else's look to borrow. Only a default:
    /// a character chosen for the pill in Settings still wins.
    var character:  MochiCharacter? = nil

    /// Label shown in the active-session card header (workspace/agent pills only).
    var sessionSubtitle: String {
        switch id {
        case "integration_claude": return "Claude Code"
        case "agent_cursor":       return "Cursor"
        case "agent_codex":        return "Codex"
        default:                   return "Agent"
        }
    }
}

// MARK: - Catalog

enum PillCatalog {
    // All declared pills in display order.
    static let all: [PillDefinition] = [
        // ── Where you code ───────────────────────────────────────────────────
        // `HookServer` routes every Claude Code session to this id, and the
        // session card reads its name and colour from here — without an entry
        // a live session draws as an unconfigured stranger. On the App Store
        // build it is always loaded; everywhere else it is not a pill at all,
        // only where a session lands while it lasts (`available`, below).
        //
        // Named for what it is. "VS Code" was the editor it was first wired
        // to, and it has not meant that for a long time.
        .init(id: "integration_claude",  name: "Claude Code", color: "#F5F6F8",
              category: .workspace, subtitle: "Integration",  icon: "chevron.left.forwardslash.chevron.right", source: .claudeCode),
        // ── Services ─────────────────────────────────────────────────────────
        .init(id: "integration_music",   name: "Now Playing", color: "#FA2D48",
              category: .service,   subtitle: "Integration",  icon: "music.note", source: .n8n, githubOnly: true),
        .init(id: "integration_mattermost", name: "Mattermost", color: "#1B6FF3",
              category: .service,   subtitle: "Messages",     logo: .mattermost, source: .n8n, githubOnly: true),
        // Actuar's support inbox, inside novo.actuar.com. It took over from
        // ClickMassa, whose `integration_clickmassa` id is retired, not reused.
        .init(id: "integration_ato", name: "Ato", color: MessageSource.ato.accentHex,
              category: .service,   subtitle: "Messages",     logo: .ato, source: .n8n, githubOnly: true),
        // The user's own WhatsApp, through WhatsApp Web. A symbol and not the
        // logo: drawing a second trademark is the licensing question PillLogo
        // asks to settle first.
        .init(id: "integration_whatsapp", name: "WhatsApp", color: MessageSource.whatsapp.accentHex,
              category: .service,   subtitle: "Messages",     icon: "phone.bubble.fill", source: .n8n, githubOnly: true),
        // One pill over both message services. White because it stands for no
        // brand: every other pill wears the colour of the thing behind it, and
        // this one is the island's own. Its Mochi takes that white, the way
        // every pill's Mochi takes its pill's colour.
        .init(id: "integration_notifications", name: "Notifications", color: "#FFFFFF",
              category: .service,   subtitle: "Messages",     icon: "bell.fill", source: .n8n, githubOnly: true,
              // An antenna and pixel eyes: this one listens for things arriving.
              // White comes from the pill, as it does for every Mochi.
              character: MochiCharacter(accessory: .antenna, eye: .pixel)),
    ]

    /// The pill that stands for both message services. A contract value like
    /// every other pill id: never rename it.
    static let notificationsID = "integration_notifications"

    /// Where `HookServer` puts a Claude Code session. A contract value.
    static let claudeCodeID = "integration_claude"

    /// Pills available in the current build target: the ones Settings offers,
    /// the tab and the edge ring can hold, and a character can be chosen for.
    ///
    /// Outside the App Store, Claude Code is not one of them (the owner's
    /// call, 2026-11-30). It used to sit in the island for good — the default
    /// Mochi, a row in Settings marked "Always on", a face in the tab — for
    /// somebody whose Notchy is their messages and their music and who never
    /// ran a session through it. Its definition stays in `all`: a session the
    /// hooks announce still appears while it lasts, named and coloured from
    /// it, the way Cursor's and Codex's do, and leaves when it ends.
    static var available: [PillDefinition] {
        #if APPSTORE
        all.filter { !$0.githubOnly }
        #else
        all.filter { $0.id != claudeCodeID }
        #endif
    }

    /// The pill that loads whether or not it was switched on — on the App
    /// Store build, where Claude Code is the only pill there is and an island
    /// without it would be empty. Nil everywhere else: nothing is loaded that
    /// the user did not switch on.
    static var alwaysLoadedID: String? {
        #if APPSTORE
        return claudeCodeID
        #else
        return nil
        #endif
    }

    /// Looks up a definition by task ID (nil if not in catalog).
    static func definition(for id: String) -> PillDefinition? {
        all.first { $0.id == id }
    }
}
