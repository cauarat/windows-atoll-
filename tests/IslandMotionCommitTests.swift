import AppKit
import SwiftUI

/// Renders the shape that opened the "New message" list on Home's card, and
/// checks that `IslandMotion.animate(_:committing:_:)` keeps it from happening.
///
/// The island opens with an animated change to `AppState.mode`; whatever is
/// changed after it in the same turn — `openByRequest` setting the view it was
/// asked for — used to make SwiftUI commit the animated transaction from inside
/// that change's `willSet`, before the new value was stored. The card the
/// opening inserted was built from the old value and never read it again.
///
/// A real view tree in a real (off-screen) window, because the behaviour is
/// SwiftUI's and only shows when SwiftUI renders. The tree is the island's
/// own, cut down: a card inserted when the island opens, holding a header and
/// one child per view, beside a view that was already on screen.
@MainActor
@main
enum IslandMotionCommitTests {

    static var failures = 0

    static func check(_ label: String, _ got: Any?, _ expected: Any?) {
        let g = String(describing: got), e = String(describing: expected)
        if g == e {
            print("  ✓ \(label)")
        } else {
            print("  ✗ \(label)")
            print("    got:      \(g)")
            print("    expected: \(e)")
            failures += 1
        }
    }

    enum Mode { case resting, open }
    enum Card: CaseIterable { case home, list }

    final class Model: ObservableObject {
        @Published var mode = Mode.resting
        @Published var card = Card.home
        @Published var name = "a"
    }

    /// What each view last read, written from `body`. Not the model: writing
    /// to an `ObservableObject` while SwiftUI is evaluating would be the very
    /// thing under test.
    final class Seen {
        var header: Card?
        var content: Card?
        var name: String?
    }

    struct Island: View {
        @ObservedObject var model: Model
        let seen: Seen
        var body: some View {
            ZStack {
                Color.black
                if model.mode == .open {
                    Content(model: model, seen: seen).transition(.opacity)
                }
            }
            .frame(width: 200, height: 100)
        }
    }

    struct Content: View {
        @ObservedObject var model: Model
        let seen: Seen
        var body: some View {
            VStack {
                Header(model: model, seen: seen)
                ZStack {
                    ForEach(Card.allCases, id: \.self) { card in
                        Child(card: card, model: model, seen: seen)
                            .opacity(model.card == card ? 1 : 0)
                    }
                }
            }
            .onAppear { seen.content = model.card }
            .onChange(of: model.card) { _, card in seen.content = card }
        }
    }

    struct Header: View {
        @ObservedObject var model: Model
        let seen: Seen
        var body: some View {
            let _ = seen.header = model.card
            Text(model.card == .home ? "Home" : "List")
        }
    }

    struct Child: View {
        let card: Card
        @ObservedObject var model: Model
        let seen: Seen
        var body: some View {
            let _ = model.card == card ? (seen.name = model.name) : ()
            Text(verbatim: "\(card) \(model.name)")
        }
    }

    /// Puts a fresh island in an off-screen panel, runs `open` in one turn,
    /// lets SwiftUI settle, and hands back what the views read.
    static func render(_ open: @escaping @MainActor (Model) -> Void,
                       then done: @escaping @MainActor (Model, Seen) -> Void) {
        let model = Model()
        let seen = Seen()
        let panel = NSPanel(contentRect: NSRect(x: -20000, y: -20000, width: 200, height: 100),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = NSHostingView(rootView: Island(model: model, seen: seen))
        panel.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            open(model)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                panel.orderOut(nil)
                done(model, seen)
            }
        }
    }

    static let spring = Animation.spring(response: 0.34, dampingFraction: 0.78)

    static func run() {
        print("A plain withAnimation, for the record")
        render({ m in
            m.card = .home
            withAnimation(spring) { m.mode = .open }
            m.card = .list
        }, then: { _, seen in
            // SwiftUI's behaviour, not ours: reported, never failed on.
            print(seen.header == .home
                  ? "  · SwiftUI still builds the inserted card on the value before (the shape guarded against)"
                  : "  · SwiftUI no longer builds the inserted card early")

            print("IslandMotion.animate commits the opening at once")
            render({ m in
                m.card = .home
                IslandMotion.animate(spring, committing: m) { m.mode = .open }
                m.card = .list
            }, then: { _, seen in
                check("the header reads the view set after the opening", seen.header, Card.list)
                check("and so does the card", seen.content, Card.list)

                print("A different change after the opening")
                render({ m in
                    m.card = .list
                    IslandMotion.animate(spring, committing: m) { m.mode = .open }
                    m.name = "b"
                }, then: { _, seen in
                    check("arrives too", seen.name, "b")
                    finish()
                })
            })
        })
    }

    static func finish() {
        print("")
        if failures == 0 {
            print("All island motion commit tests passed.")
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
            print("No window server here; island motion commit tests skipped.")
            exit(0)
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        DispatchQueue.main.async { run() }
        // Never more than this, whatever SwiftUI does.
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) {
            print("✗ timed out"); exit(1)
        }
        app.run()
    }
}
