import AppKit
import SwiftUI

/// The size of a notch, for the files that ask for it.
enum IslandConst {
    static let notchWidth: CGFloat = 200
    static let notchHeight: CGFloat = 32
}

/// Renders the island's black in its seat, in a real (off-screen) window, and
/// looks at every frame of a spring at where it really is.
@MainActor
@main
enum IslandSeatTests {

    static var failures = 0

    static func check(_ label: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
        print("  \(ok ? "✓" : "✗") \(label)\(ok ? "" : "\n    \(detail())")")
        if !ok { failures += 1 }
    }

    final class Model: ObservableObject {
        @Published var size = CGSize(width: 73, height: 22)
        @Published var placement = IslandPlacement.notch
        @Published var busy = 0
    }

    /// What the seat last told what it draws. Not the model: writing to one
    /// while SwiftUI is evaluating would be another bug.
    final class Told { var width: CGFloat = 0; var origin = CGPoint.zero }

    /// Something heavy going in with the card, as a real one's contents do.
    struct Heavy: View {
        let n: Int
        var body: some View { let _ = Thread.sleep(forTimeInterval: 0.045); return Color.clear }
    }

    struct Island: View {
        @ObservedObject var model: Model
        let told: Told
        var body: some View {
            let shape = IslandShape(width: model.size.width, height: model.size.height,
                                    cornerRadius: 14, topRadius: 0)
            ZStack(alignment: .topLeading) {
                IslandSeat(shape: shape, placement: model.placement) { shape, origin in
                    let _ = (told.width = shape.width, told.origin = origin)
                    Color.black.frame(width: shape.width, height: shape.height)
                }
                if model.busy > 0 { Heavy(n: model.busy).id(model.busy) }
                // Something lying on it: its corner is the island's.
                Color.white.frame(width: 6, height: 6)
                    .frame(width: model.size.width, height: model.size.height, alignment: .topLeading)
                    .islandRide(model.size, model.placement)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .ignoresSafeArea()
        }
    }

    // MARK: A card out of a tab, with something in it

    nonisolated static let cardSize = CGSize(width: 640, height: 240), tabSize = CGSize(width: 52, height: 190)

    final class CardModel: ObservableObject {
        @Published var size = IslandSeatTests.tabSize
        @Published var open = false
        @Published var held = false
        @Published var shoulder: CGFloat = 1
    }

    /// A card whose contents come with it and go once it is folded, as the
    /// island's do, with a mark in two of their corners; and a mark at the foot.
    struct Card: View {
        @ObservedObject var model: CardModel
        var body: some View {
            let shape = IslandShape(width: model.size.width, height: model.size.height,
                                    cornerRadius: 14, topRadius: 0, shoulder: model.shoulder)
            let full = IslandSeatTests.cardSize
            ZStack(alignment: .topLeading) {
                IslandSeat(shape: shape, placement: IslandSeatTests.docked) { shape, _ in
                    Color.black.frame(width: shape.width, height: shape.height)
                }
                ZStack(alignment: .topLeading) {
                    Color(.sRGB, red: 0, green: 1, blue: 0).frame(width: 13, height: 13)
                        .modifier(IslandFootFit(shape: shape, mirrored: true))
                    ZStack(alignment: .topLeading) {
                        if model.open || model.held {
                            ZStack {
                                Color(.sRGB, red: 1, green: 0, blue: 0).frame(width: 40, height: 40)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                                Color(.sRGB, red: 0, green: 0, blue: 1).frame(width: 40, height: 40)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                            }
                            .frame(width: full.width, height: full.height)
                            .transition(.opacity)
                        }
                    }
                    .modifier(IslandCardFit(shape: shape, top: 0, lead: 0, full: full, tab: IslandSeatTests.tabSize))
                }
                .frame(width: model.size.width, height: model.size.height, alignment: .topLeading)
                .islandRide(model.size, IslandSeatTests.docked)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .ignoresSafeArea()
        }
    }

    /// Where the layer of this colour is, clear of what cuts it.
    static func mark(_ rgb: [CGFloat], in root: CALayer) -> CGRect? {
        func find(_ l: CALayer) -> CALayer? {
            if let c = l.backgroundColor?.components, c.count == 4, c[3] > 0.9,
               zip(c, rgb).allSatisfy({ abs($0 - $1) < 0.02 }) { return l }
            for s in l.sublayers ?? [] { if let hit = find(s) { return hit } }
            return nil
        }
        return find(root).map { root.convert($0.bounds, from: $0) }
    }

    /// The card's contents and the foot, against the black, at every frame.
    static func cardChecks() {
        let model = CardModel()
        let panel = NSPanel(contentRect: NSRect(x: -20000, y: -20000, width: 1200, height: 820),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = NSHostingView(rootView: Card(model: model))
        panel.orderFrontRegardless()
        struct Seen { var black, first, last, foot: CGRect }
        func film(_ seconds: Double, _ change: () -> Void) -> [Seen] {
            change()
            var seen: [Seen] = []
            let end = CACurrentMediaTime() + seconds
            while CACurrentMediaTime() < end {
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.006))
                guard let root = panel.contentView?.layer,
                      let black = leaves(root).first(where: { $0.width > 45 && $0.width < 1000 && $0.height > 60 }),
                      let first = mark([1, 0, 0, 1], in: root), let last = mark([0, 0, 1, 1], in: root),
                      let foot = mark([0, 1, 0, 1], in: root) else { continue }
                seen.append(Seen(black: black, first: first, last: last, foot: foot))
            }
            return seen
        }
        func move(_ open: Bool) {
            if !open { model.held = true }
            withAnimation(open ? IslandMotion.tabOpen : IslandMotion.modeChange(shrinking: true, travel: 0, onTab: true)) {
                model.open = open
                model.size = open ? cardSize : tabSize
                model.shoulder = open ? 0 : 1
            }
        }
        func fits(_ label: String, _ seen: [Seen]) {
            let moving = seen.filter { $0.black.width > 60 && $0.black.width < 630 }
            check("\(label): seen on the way", moving.count >= 4, "\(seen.count) \(moving.count)")
            let off = seen.map { max(abs($0.first.minX - $0.black.minX), abs($0.last.maxX - $0.black.maxX)) }.max() ?? .infinity
            check("\(label): what is in the card is as wide as it at every frame", off < 1, "\(off) pt out")
            let above = seen.map { s -> CGFloat in
                let k = s.black.width / cardSize.width
                return abs(s.first.minY - s.black.minY - IslandCardFit.drop(k, of: cardSize, tab: tabSize))
            }.max() ?? .infinity
            check("\(label): and as far down it as it should be", above < 1, "\(above) pt out")
            let foot = seen.map { s in max(abs(s.foot.maxX - s.black.maxX), max(0, s.black.maxY - s.foot.maxY)) }.max() ?? .infinity
            check("\(label): the foot stays on the bezel", foot < 1, "\(foot) pt out")
        }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
        fits("opened for the first time", film(0.8) { move(true) })
        fits("folded", film(0.8) { move(false) })
        model.held = false
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        fits("opened again", film(0.8) { move(true) })
        fits("opened as it folds", film(0.12) { move(false) } + film(0.8) { move(true) })
        panel.orderOut(nil)
    }

    static func leaves(_ l: CALayer, _ o: CGPoint = .zero) -> [CGRect] {
        let at = l.frame.offsetBy(dx: o.x, dy: o.y)
        guard let subs = l.sublayers, !subs.isEmpty else { return [at] }
        return subs.flatMap { leaves($0, CGPoint(x: at.minX - l.bounds.minX, y: at.minY - l.bounds.minY)) }
    }

    static let model = Model()
    static let told = Told()
    static var panel: NSPanel!

    /// Where the black is now.
    static func black() -> CGRect? {
        guard let layer = panel.contentView?.layer else { return nil }
        return leaves(layer).first { $0.width > 10 && $0.width < 1000 }
    }

    /// Where what lies on it is.
    static func rider() -> CGRect? {
        guard let layer = panel.contentView?.layer else { return nil }
        return leaves(layer).first { abs($0.width - 6) < 0.01 && abs($0.height - 6) < 0.01 }
    }

    /// The farthest the two corners were from each other since last asked.
    static var apart: CGFloat = 0
    static func together(_ label: String) {
        check(label, apart < 0.6, "\(apart) pt apart")
        apart = 0
    }

    /// Every place the black was at in the `seconds` after `change`, with
    /// `each` told every few milliseconds.
    static func watch(_ seconds: Double, _ change: () -> Void, each: () -> Void = {}) -> [CGRect] {
        change()
        var seen: [CGRect] = []
        let end = CACurrentMediaTime() + seconds
        while CACurrentMediaTime() < end {
            each()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.006))
            if let now = black(), now != seen.last { seen.append(now) }
            if let a = black(), let b = rider() { apart = max(apart, abs(a.minX - b.minX), abs(a.minY - b.minY)) }
            else { apart = .infinity }
        }
        return seen
    }

    static func grow(_ w: CGFloat, _ h: CGFloat) {
        withAnimation(IslandMotion.open) { model.size = CGSize(width: w, height: h) }
    }

    static func between(_ frames: [CGRect], _ a: CGFloat, _ b: CGFloat) -> Int {
        frames.filter { $0.width > a + 5 && $0.width < b - 5 }.count
    }

    static func place(_ position: String) -> IslandPlacement {
        var p = IslandPlacement.notch
        p.anchor = IslandAnchor.resolve(position, areaW: 1512, areaH: 945, metrics: p.metrics)
        return p
    }

    static let docked = place("right:0.4")

    static var places: [(String, IslandPlacement)] {
        var names = IslandAnchor.presets.map { ($0.0, place($0.0)) }
        for p in ["left:0.4", "right:0.6", "free:0.5,0.5", "free:0.3,0.9"] { names.append((p, place(p))) }
        var hand = IslandPlacement.notch
        hand.carriedCentre = CGPoint(x: 300, y: 500)
        return names + [("in the hand", hand)]
    }

    static func main() {
        NSApplication.shared.setActivationPolicy(.prohibited)
        panel = NSPanel(contentRect: NSRect(x: -20000, y: -20000, width: 1200, height: 820),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = NSHostingView(rootView: Island(model: model, told: told))
        panel.orderFrontRegardless()
        _ = watch(0.3) {}
        apart = 0

        print("Island seat: the black where its own size puts it")

        // The point that stays put gives back the corner, whatever the size.
        for (name, p) in places {
            for size in [CGSize(width: 73, height: 22), CGSize(width: 52, height: 190), CGSize(width: 640, height: 240)] {
                let at = p.held(w: size.width, h: size.height), k = p.hold, o = p.origin(w: size.width, h: size.height)
                check("\(name), \(Int(size.width))×\(Int(size.height)): its corner",
                      abs(at.x - k.x * size.width - o.x) < 0.01 && abs(at.y - k.y * size.height - o.y) < 0.01,
                      "\(at) \(k) \(o)")
            }
        }

        // Opening at the top, with the main thread held up as it starts.
        let opening = watch(0.9) { grow(640, 200); model.busy += 1 }
        check("a card opens on its spring", between(opening, 73, 640) >= 4, "\(opening)")
        check("on its middle at every frame", opening.allSatisfy { abs($0.midX - 600) < 0.6 && abs($0.minY) < 0.6 },
              "\(opening.filter { abs($0.midX - 600) >= 0.6 || abs($0.minY) >= 0.6 })")
        check("what it draws is told where it is",
              abs(told.origin.x - (black()?.minX ?? -1)) < 0.6 && abs(told.width - 640) < 0.6, "\(told.origin) \(told.width)")

        together("what lies on it opens with it")

        // Folded and opened again before it is done.
        let again = watch(0.12) { grow(73, 22) } + watch(0.9) { grow(640, 224); model.busy += 1 }
        check("on its middle, opened again as it folds", again.allSatisfy { abs($0.midX - 600) < 0.6 }, "\(again)")

        together("and stays on it, opened again as it folds")

        // Out of a tab on the right: its edge and its middle stay.
        withTransaction(IslandMotion.still) { model.placement = docked; model.size = CGSize(width: 52, height: 190) }
        _ = watch(0.5) {}
        let edge = docked.held(w: 52, h: 190), right = edge.x, mid = edge.y
        let out = watch(0.9) { grow(640, 240); model.busy += 1 }
        check("a card opens out of a tab", between(out, 52, 640) >= 4, "\(out)")
        check("against its edge, and level with it",
              out.allSatisfy { abs($0.maxX - right) < 0.6 && abs($0.midY - mid) < 0.6 }, "\(out)")

        together("what lies on it comes out with it")
        _ = watch(0.9) { grow(52, 190) }
        together("and goes back in with it")

        // In the hand: it goes where the pointer does, and its shape goes on.
        withTransaction(IslandMotion.still) { model.size = CGSize(width: 52, height: 190) }
        _ = watch(0.5) {}
        var centre = CGPoint(x: 900, y: 400)
        model.placement.carriedCentre = centre
        _ = watch(0.3) {}
        let carried = watch(0.6, { withAnimation(IslandMotion.carryMorph) { model.size = CGSize(width: 360, height: 32) } },
                            each: { centre.x -= 2; model.placement.carriedCentre = centre })
        check("carried, its shape keeps its spring", between(carried, 52, 360) >= 4, "\(carried.map(\.width))")
        check("and it is under the pointer", abs((carried.last?.midX ?? 0) - centre.x) < 3, "\(String(describing: carried.last)) \(centre)")

        together("what lies on it is carried with it")

        // Put down on another display mid-spring: there, at once.
        withTransaction(IslandMotion.still) { model.placement = .notch; model.size = CGSize(width: 73, height: 22) }
        _ = watch(0.4) {}
        _ = watch(0.08) { grow(640, 200) }
        let stopped = watch(0.4) {
            withTransaction(IslandMotion.still) { model.placement = docked; model.size = CGSize(width: 52.001, height: 190.001) }
        }
        check("put down on another display it is simply there",
              stopped.dropFirst().allSatisfy { abs($0.width - 52) < 0.6 && abs($0.maxX - right) < 0.6 }
              && abs((stopped.last?.width ?? 0) - 52) < 0.6, "\(stopped)")
        together("with what lies on it")

        print("A card out of a tab: what is in it goes with it")
        cardChecks()

        print("A long tab's column: on the black while a card opens, whole at rest")
        let long = IslandTabLayout.size(slots: 7), low = CGSize(width: 420, height: 170)
        let card = IslandShape(width: low.width, height: low.height, cornerRadius: 24, topRadius: 0, square: .right)
        let last = IslandTabLayout.slotCenter(6)
        let cut = IslandColumnClip(outline: card, loose: false).path(in: CGRect(origin: .zero, size: low))
        let rest = IslandColumnClip(outline: card, loose: true).path(in: CGRect(origin: .zero, size: low))
        check("the last button is past the end of the card", last.y > low.height && last.y < long.height, "\(last)")
        check("not drawn there", !cut.contains(last) && cut.contains(CGPoint(x: 200, y: 80)))
        check("at rest nothing is cut", rest.contains(last) && rest.contains(CGPoint(x: -20, y: last.y)))

        print(failures == 0 ? "island-seat: all passed" : "island-seat: \(failures) failed")
        exit(failures == 0 ? 0 : 1)
    }
}
