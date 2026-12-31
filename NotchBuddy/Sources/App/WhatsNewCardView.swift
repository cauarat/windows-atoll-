import SwiftUI

/// Whether this version brought something to show, and whether it has been
/// offered.
///
/// Offered once, by Notchy himself, on the first launch of a version that has
/// it. Somebody meeting Notchy for the first time is not told what changed: to
/// them all of it is new. Whatever the answer, Settings and the menu bar can
/// show it again for as long as this version is the one installed.
@MainActor
final class WhatsNew: ObservableObject {
    static let shared = WhatsNew()

    private static let key = "whatsNewSettled"
    private let version: String
    private let table: [String: [String]]

    /// The card is waiting for an answer: opening the island finds it.
    @Published private(set) var awaiting = false

    private init() {
        // `NOTCHY_NEWS_VERSION` pretends to be another version: the way to
        // look at one with nothing to show.
        version = ProcessInfo.processInfo.environment["NOTCHY_NEWS_VERSION"]
            ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        table = WhatsNewRules.table(
            Bundle.main.url(forResource: "whats-new", withExtension: "json").flatMap { try? Data(contentsOf: $0) })
    }

    /// There is something to show: the ways in are there.
    var has: Bool { !WhatsNewRules.stories(of: version, in: table).isEmpty }

    /// On launch. True when the card should be put up.
    func offer() -> Bool {
        let settled = UserDefaults.standard.string(forKey: Self.key)
        guard WhatsNewRules.offers(version, settled: settled, in: table) else { return false }
        awaiting = true
        return true
    }

    /// Answered, either way, or never needed. It takes nothing away from the
    /// menu bar or Settings.
    func settle() {
        UserDefaults.standard.set(
            WhatsNewRules.settled(version, WhatsNewRules.stories(of: version, in: table)), forKey: Self.key)
        awaiting = false
        NewYear.shared.newsAnswered()
    }
}

/// "I'm back! I learned a trick": the way into the walkthrough.
///
/// Built like the updater's card, which is the one that brought the new
/// version: the 108 pt gutter for Mochi, a who line, one title, one grey line
/// and the two buttons.
struct WhatsNewCardView: View {
    @ObservedObject var state: AppState

    var body: some View {
        ZStack {
            CardBackground(wash: .indigo)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 7) {
                    Circle().fill(Color(hex: "#818CF8")).frame(width: 7, height: 7)
                    Text(verbatim: "Notchy").font(.system(size: 12, weight: .semibold)).foregroundColor(Color(hex: "#F5F6F8"))
                    Text("what's new").font(.system(size: 12)).foregroundColor(Color(hex: "#9398A1"))
                }
                Text("I'm back! I learned a trick")
                    .font(.system(size: 15, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8).padding(.top, 4)
                Text("Now you can take me anywhere. Want to see?")
                    .font(.system(size: 13)).foregroundColor(Color(hex: "#9398A1"))
                    .lineLimit(1).minimumScaleFactor(0.85).padding(.top, 1)
                HStack(spacing: 7) {
                    PrimaryButton(L("Show me")) { AppDelegate.shared?.startDragTour() }
                    SecondaryButton(L("Not now")) {
                        WhatsNew.shared.settle()
                        NotificationCenter.default.post(name: .islandCollapse, object: nil)
                    }
                }
                .padding(.top, 8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, IslandConst.lead(108, flush: 18, hidden: state.hideCharacters))
            .padding(.trailing, 18)
        }
    }
}
