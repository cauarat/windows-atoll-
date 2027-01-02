import SwiftUI

/// The numbers, the year at the end of the same reel, then what the person did
/// with Notchy, and their own mascot beside them. It has the whole of the
/// card: the row of tabs steps out of it.
struct NewYearCardView: View {
    @ObservedObject var state: AppState
    @ObservedObject private var year = NewYear.shared
    /// The island it is on, when that is not the live one.
    var copy: Copy?
    /// One instant, for looking at it offscreen.
    var at: Double?

    struct Copy: Equatable {
        var isTab: Bool
        var isOpen: Bool
    }

    /// What `IslandContentView` keeps around it, the row of tabs included.
    static let above: CGFloat = 42
    static let below: CGFloat = 10
    static let beside: CGFloat = 10

    init(state: AppState, copy: Copy? = nil, at: Double? = nil) {
        self.state = state
        self.copy = copy
        self.at = at
    }

    var body: some View {
        let words = Words(since: year.recap.since)
        GeometryReader { geo in
            let card = CGSize(width: geo.size.width + 2 * Self.beside, height: geo.size.height + Self.above + Self.below)
            Group {
                if let at {
                    drawn(at, card, words)
                } else {
                    TimelineView(.animation(minimumInterval: nil, paused: !year.isMoving)) {
                        drawn($0.date.timeIntervalSinceReferenceDate, card, words)
                    }
                }
            }
            .frame(width: card.width, height: card.height)
            .offset(x: -Self.beside, y: -Self.above)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: spoken(words)))
    }

    /// Laid out at the card's full size, whatever size the island is on its way
    /// to it, and drawn down to that as one picture: nothing in it moves about
    /// while the island opens or folds.
    private func drawn(_ now: Double, _ card: CGSize, _ words: Words) -> some View {
        // Once it is over the card is only its last word, however long somebody
        // stays on it.
        let show = year.show ?? .init(opened: 0, turn: 0), still = NewYear.still
        let isUp = at != nil || copy?.isOpen ?? (state.mode == .expanded && state.view == .newYear)
        // Growing, by the time and not by the layout, which already has the
        // size the island is on its way to.
        let height = !isUp ? NewYearRules.closed + state.newYearGrowth
            : at == nil && year.isMoving ? NewYearRules.height(show, now, still: still)
            : max(NewYearRules.closed, card.height)
        // The tab is made small by the island itself (`IslandCardFit`).
        let fit = copy?.isTab ?? (state.islandPlacement.form == .tab) ? 1
            : min(1, card.width / NewYearRules.width, card.height / height)
        let page = NewYearRules.Page(height: height, left: state.hideCharacters ? NewYearRules.Page.right : 150,
                                     word: words.happyWidth, year: words.yearWidth)
        return ZStack(alignment: .topLeading) {
            ForEach(NewYearRules.reel(show, now, page, still: still), id: \.number) { item in
                Text(verbatim: item.number == 0 ? NewYearRules.title : String(item.number))
                    .modifier(Big()).modifier(Placed(item.spot))
            }
            if let spot = NewYearRules.word(show, now, page, still: still) {
                Text(verbatim: words.happy).modifier(Big()).modifier(Placed(spot))
            }
            ForEach(NewYearRules.Sub.allCases, id: \.self) { which in
                if let spot = NewYearRules.sub(which, show, now, page, still: still) {
                    Text(verbatim: words.sub(which)).font(.system(size: 14)).foregroundColor(Self.grey)
                        .lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: page.room)
                        .modifier(Placed(spot))
                }
            }
            // Over the word, which comes from behind him.
            if !state.hideCharacters {
                let spot = NewYearRules.mochi(show, now, page, still: still)
                NewYearMascot(state: state, pill: year.mascot, spot: spot, glad: NewYearRules.happy(show, now),
                              live: copy == nil, awake: isUp || year.isMoving, at: at)
                    .modifier(Placed(spot))
            }
            if show.recap, now > show.grow {
                ForEach(year.recap.tiles.indices, id: \.self) { n in
                    tile(n, show, now, page, still)
                }
            }
        }
        .frame(width: NewYearRules.width, height: height, alignment: .topLeading)
        .clipped()
        .scaleEffect(fit)
        // From the top of the card, while there is more of it than of this.
        .offset(y: isUp ? min(0, (height - card.height) / 2) : 0)
        .opacity(NewYearRules.arrival(show, now))
        // It has the time of its own movements, and none of the island's.
        .transaction { $0.animation = nil }
    }

    private func tile(_ n: Int, _ show: NewYearRules.Show, _ now: Double, _ page: NewYearRules.Page,
                      _ still: Bool) -> some View {
        let tile = year.recap.tiles[n], box = NewYearRules.tile(n, of: year.recap.tiles.count, page)
        let seen = NewYearRules.tileIn(n, show, now, still: still)
        let count = NewYearRules.counted(n, to: tile.value, show, now, still: still)
        return VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: Words.number(count, of: tile))
                .font(.system(size: 36, weight: .light)).monospacedDigit().tracking(-0.72)
                .foregroundColor(.white).lineLimit(1).minimumScaleFactor(0.6)
            Text(verbatim: Words.label(tile))
                .font(.system(size: 13)).foregroundColor(Self.grey).lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 16)
        .frame(width: box.width, height: box.height, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.07)))
        .opacity(seen.opacity)
        .position(x: box.midX, y: box.midY + seen.below)
    }

    private func spoken(_ words: Words) -> String {
        let told = year.recap.tiles.map { Words.number($0.value, of: $0) + " " + Words.label($0) }
        return ([L("Happy \(NewYearRules.title)"), words.sub(.wish)]
            + (told.isEmpty ? [] : [words.sub(.since)] + told)).joined(separator: ". ")
    }

    private static let grey = Color(hex: "#A5A9B3")

    /// The timer's numbers.
    private struct Big: ViewModifier {
        static let size: CGFloat = 66
        static let tracking: CGFloat = -1.32
        func body(content: Content) -> some View {
            content.font(.system(size: Self.size, weight: .light)).monospacedDigit().tracking(Self.tracking)
                .foregroundColor(.white).lineLimit(1).fixedSize()
        }
        static func width(_ text: String) -> Double {
            let font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: .light)
            return Double((text as NSString).size(withAttributes: [.font: font, .kern: tracking]).width)
        }
    }

    private struct Placed: ViewModifier {
        let spot: NewYearRules.Spot
        init(_ spot: NewYearRules.Spot) { self.spot = spot }
        func body(content: Content) -> some View {
            content.scaleEffect(spot.scale).blur(radius: spot.blur).opacity(spot.opacity)
                .position(x: spot.x, y: spot.y)
        }
    }

    /// Everything written on it, in the app's language: worked out when the
    /// card is, and not again at every frame.
    @MainActor
    private struct Words {
        let happy: String, happyWidth: Double, yearWidth: Double
        private let subs: [NewYearRules.Sub: String]

        init(since: Date) {
            let title = NewYearRules.title
            // The year is on the reel, so the wish is what is left of it.
            happy = L("Happy \(title)").replacingOccurrences(of: title, with: "").trimmingCharacters(in: .whitespaces)
            happyWidth = Big.width(happy)
            yearWidth = Big.width(title)
            let day = since.formatted(.dateTime.day().month(.abbreviated).locale(AppLanguage.current.locale))
            subs = [.until: L("until \(title)"), .wish: L("Have a wonderful new year"),
                    .since: L("Your recap with Notchy since \(day)")]
        }

        func sub(_ which: NewYearRules.Sub) -> String { subs[which] ?? "" }

        static func number(_ n: Int, of tile: RecapRules.Tile) -> String {
            let text = n.formatted(.number.locale(AppLanguage.current.locale))
            if case .hours = tile { return text + " h" }
            return text
        }
        static func label(_ tile: RecapRules.Tile) -> String {
            switch tile {
            case .replies(let n): n == 1 ? L("message answered") : L("messages answered")
            case .hours: L("with Notchy open")
            }
        }
    }
}
