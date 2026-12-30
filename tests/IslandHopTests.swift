import AppKit
import SwiftUI

/// Renders the island going from one display to another, and checks that what
/// stands there afterwards is that display's island and nothing else.
///
/// With a bar on one display and a tab docked to the side of the other, going
/// back and forth between them left, now and then, a full-width bar against
/// the side, with the tab's handle and buttons where a tab would have had
/// them. Two things did it, and each has its half here:
///
/// - The display's measurements and the island's place on it were published one
///   after the other, under two transactions. SwiftUI could draw a view again
///   between being told and the value being stored, and never tell it twice.
/// - A card still folding went on folding on the other display. Turning
///   animations off for a change does not stop a spring already running: what
///   is left of it is added to the new size, which came out wider than the
///   card and less than nothing high.
///
/// A real view tree in a real (off-screen) window, because the behaviour is
/// SwiftUI's and only shows when SwiftUI renders. The tree is the island's
/// own, cut down: a root that places it, the tab's handle, and the container
/// that keeps the size it was last given.
@MainActor
@main
enum IslandHopTests {

    static var failures = 0

    static func check(_ label: String, _ ok: Bool, _ got: @autoclosure () -> String = "") {
        if ok {
            print("  ✓ \(label)")
        } else {
            print("  ✗ \(label)")
            print("    got: \(got())")
            failures += 1
        }
    }

    enum Form { case bar, tab }

    struct Spot: Equatable {
        /// A bar's width and height on this display.
        var bar: CGSize
        var form: Form
        var arrivals = 0
        var size: CGSize { form == .tab ? CGSize(width: 56, height: 260) : bar }

        static let plain = Spot(bar: CGSize(width: 240, height: 24), form: .bar)
        static let side = Spot(bar: CGSize(width: 380, height: 42), form: .tab)
    }

    final class Model: ObservableObject {
        @Published var spot = Spot.plain
        // The same two, published apart: how it was.
        @Published var bar = Spot.plain.bar
        @Published var form = Form.bar
        /// Nil for the island at rest, the card's size while one is open.
        @Published var card: CGSize?
        @Published var other = 0
        /// `spot` is what the views read, not `bar` and `form`.
        let together: Bool
        init(together: Bool) { self.together = together }

        var here: Spot { together ? spot : Spot(bar: bar, form: form) }
        var size: CGSize { card ?? here.size }
    }

    /// What each view last read, and every size drawn, written from `body`.
    /// Not the model: writing to an `ObservableObject` while SwiftUI is
    /// evaluating would be the very thing under test.
    final class Seen {
        var root: Form?, handle: Form?, container: Form?
        var drawn: [CGSize] = []
    }

    struct Root: View {
        @EnvironmentObject var model: Model
        let seen: Seen
        @State private var bounds = Spot.plain.size
        var body: some View {
            let _ = seen.root = model.here.form
            ZStack {
                Color.clear
                Handle(model: model, seen: seen, size: bounds)
                Container(model: model, seen: seen, bounds: $bounds)
                // As many others listening as an island has, more or less.
                ForEach(0..<model.other, id: \.self) { _ in Listener(model: model) }
            }
        }
    }

    struct Listener: View {
        @ObservedObject var model: Model
        var body: some View { Text(verbatim: "\(model.other)") }
    }

    struct Handle: View {
        @ObservedObject var model: Model
        let seen: Seen
        let size: CGSize
        var body: some View {
            let _ = seen.handle = model.here.form
            Color.red.frame(width: size.width, height: 4)
                .opacity(model.here.form == .tab ? 1 : 0)
        }
    }

    struct Container: View {
        @ObservedObject var model: Model
        let seen: Seen
        @Binding var bounds: CGSize
        var body: some View {
            let _ = seen.container = model.here.form
            Shape(seen: seen, width: bounds.width, height: bounds.height)
                .onChange(of: model.card) { _, _ in
                    withAnimation(IslandMotion.tabClose) { bounds = model.size }
                }
                .onChange(of: model.spot) { _, _ in
                    withTransaction(IslandMotion.still) {
                        bounds = CGSize(width: model.size.width + 0.001, height: model.size.height + 0.001)
                    }
                }
                .onChange(of: model.bar) { _, _ in stand() }
                .onChange(of: model.form) { _, _ in stand() }
        }

        /// How it was put down before `IslandMotion.still`.
        private func stand() {
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) { bounds = model.size }
        }
    }

    struct Shape: View, Animatable {
        let seen: Seen
        var width: CGFloat
        var height: CGFloat
        nonisolated var animatableData: AnimatablePair<CGFloat, CGFloat> {
            get { .init(width, height) }
            set { width = newValue.first; height = newValue.second }
        }
        var body: some View {
            let _ = seen.drawn.append(CGSize(width: width, height: height))
            Color.black.frame(width: max(0, width), height: max(0, height))
        }
    }

    // MARK: - The hop, as it was and as it is

    static func hop(_ model: Model, to spot: Spot, in host: NSView) {
        if model.together {
            IslandMotion.commit(IslandMotion.still, to: model) {
                var next = spot
                next.arrivals = model.spot.arrivals + 1
                model.card = nil
                model.spot = next
            }
        } else {
            model.card = nil
            model.bar = spot.bar
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) { model.form = spot.form }
        }
        host.layoutSubtreeIfNeeded()
    }

    static func island(together: Bool, listeners: Int) -> (Model, Seen, NSPanel, NSView) {
        let model = Model(together: together), seen = Seen()
        model.other = listeners
        let panel = NSPanel(contentRect: NSRect(x: -20000, y: -20000, width: 900, height: 400),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: Root(seen: seen).environmentObject(model))
        panel.contentView = host
        panel.orderFrontRegardless()
        return (model, seen, panel, host)
    }

    static func after(_ seconds: Double, _ body: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { MainActor.assumeIsolated(body) }
    }

    /// Back and forth, on several islands at once: which views are told first
    /// is different on every one of them. Hands back the hops after which some
    /// view still showed the other display's island.
    static func backAndForth(together: Bool, then done: @escaping @MainActor (Int, [String]) -> Void) {
        let islands = (0..<13).map { island(together: together, listeners: $0) }
        var stale: [String] = [], hops = 0
        func step(_ i: Int) {
            guard i < 24 else {
                islands.forEach { $0.2.orderOut(nil) }
                done(hops, stale)
                return
            }
            for (model, _, _, host) in islands {
                // Something else on the island changed just before, now and then.
                if i % 4 == 0 { model.other = (model.other + 5) % 13 }
                hop(model, to: i % 2 == 0 ? .side : .plain, in: host)
            }
            after(0.04) {
                for (model, seen, _, _) in islands {
                    hops += 1
                    let want = model.here, drawn = seen.drawn.last ?? .zero
                    if seen.root != want.form || seen.handle != want.form || seen.container != want.form
                        || abs(drawn.width - want.size.width) > 1 || abs(drawn.height - want.size.height) > 1 {
                        stale.append("a \(want.form) with root \(seen.root!), handle \(seen.handle!), "
                                     + "container \(seen.container!), drawn \(drawn)")
                    }
                }
                step(i + 1)
            }
        }
        after(0.1) { step(0) }
    }

    /// A card folds into the tab, and the hop comes `delay` into the fold.
    /// Hands back every size drawn from there on.
    static func midFold(together: Bool, from: Spot, to: Spot, delay: Double,
                        then done: @escaping @MainActor ([CGSize]) -> Void) {
        let (model, seen, panel, host) = island(together: together, listeners: 3)
        after(0.05) {
            hop(model, to: from, in: host)
            model.card = CGSize(width: 640, height: 160)
            after(0.7) {
                model.card = nil
                after(delay) {
                    seen.drawn = []
                    hop(model, to: to, in: host)
                    after(0.6) {
                        panel.orderOut(nil)
                        done(seen.drawn)
                    }
                }
            }
        }
    }

    static func run() {
        print("The display and the place published apart, for the record")
        backAndForth(together: false) { hops, stale in
            // SwiftUI's behaviour, not ours: reported, never failed on.
            print("  · \(stale.count) of \(hops) hops left some view on the other display's island")
            if let first = stale.first { print("    \(first)") }

            print("One spot, committed at once")
            backAndForth(together: true) { hops, stale in
                check("every view is on the new display's island after all of \(hops) hops",
                      stale.isEmpty, "\(stale.count): \(stale.prefix(3))")
                foldThenHop()
            }
        }
    }

    static func foldThenHop() {
        print("A hop in the middle of a fold, only turning animations off, for the record")
        midFold(together: false, from: .side, to: .plain, delay: 0.08) { drawn in
            let low = drawn.map(\.height).min() ?? 0, wide = drawn.map(\.width).max() ?? 0
            print("  · drawn down to \(Int(low)) pt high and up to \(Int(wide)) pt wide")

            print("The same with the fold stopped")
            let hops: [(String, Spot, Spot, Double)] = [
                ("tab to bar, early", .side, .plain, 0.05),
                ("tab to bar, late", .side, .plain, 0.2),
                ("bar to tab", .plain, .side, 0.08),
                // Nothing about the island changes but the display.
                ("tab to the same tab", .side, .side, 0.08),
            ]
            var left = hops.count
            for (name, from, to, delay) in hops {
                midFold(together: true, from: from, to: to, delay: delay) { drawn in
                    let size = to.size, last = drawn.last ?? .zero
                    check("\(name): never below zero, never wider than the card",
                          drawn.allSatisfy { $0.height > 0 && $0.width > 0 && $0.width <= 640.5 },
                          "\(drawn.prefix(4))")
                    // The spring may be seen once more as it was when it was
                    // stopped; the controller draws past that in the same turn.
                    let passing = drawn.filter { abs($0.width - size.width) > 1 || abs($0.height - size.height) > 1 }
                    check("\(name): straight to the new display's size",
                          passing.count <= 2 && abs(last.width - size.width) < 1 && abs(last.height - size.height) < 1,
                          "\(passing.count) in between, last \(last)")
                    left -= 1
                    if left == 0 { finish() }
                }
            }
        }
    }

    static func finish() {
        print("")
        if failures == 0 {
            print("All island hop tests passed.")
            exit(0)
        } else {
            print("\(failures) failure(s).")
            exit(1)
        }
    }

    static func main() {
        // A window needs a window server. Without a login session (ssh, some
        // CI images) there is nothing to render in, so there is nothing to check.
        guard CGSessionCopyCurrentDictionary() != nil else {
            print("No window server here; island hop tests skipped.")
            exit(0)
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        DispatchQueue.main.async { run() }
        // Never more than this, whatever SwiftUI does.
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) {
            print("✗ timed out"); exit(1)
        }
        app.run()
    }
}
