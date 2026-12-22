import AppKit
import SwiftUI

/// What is drawn around an island in the hand on a Mac with more than one
/// display: the two halves joining and parting, a ring on every display that
/// can take a copy, and the line under the hand that says what ⌥ does.
///
/// One click-through panel per display, over the drop zones and under the
/// island, for the length of a carry and no longer.
@MainActor
final class IslandCarryOverlay {
    let model = IslandCarryOverlayModel()
    private var panels: [NSPanel] = []

    /// Puts a panel over each display, all of them clear until there is
    /// something to draw. Done at the lift, so ⌥ answers in the same frame.
    func open(over displays: [(screen: NSScreen, key: String)]) {
        close()
        panels = displays.map { display in
            let p = NSPanel(contentRect: display.screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = false
            p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 2)
            p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            p.ignoresMouseEvents = true
            p.isReleasedWhenClosed = false
            p.contentView = NSHostingView(rootView: Localizing {
                IslandCarryOverlayView(model: self.model, key: display.key, frame: display.screen.frame)
            })
            p.setFrame(display.screen.frame, display: false)
            p.orderFrontRegardless()
            return p
        }
    }

    /// Back over the drop zones, which come to the front of the same level
    /// each time they are shown again.
    func raise() { for p in panels { p.orderFrontRegardless() } }

    func close() {
        for p in panels { p.orderOut(nil) }
        panels = []
        model.clear()
    }
}

@MainActor
final class IslandCarryOverlayModel: ObservableObject {
    enum Hint: Equatable {
        case hold, everywhere, here, elsewhere
    }

    /// One of the three motions in `IslandMitosisMotion`, under way.
    struct Flight {
        enum Kind { case split, intoHand, homeward }
        var kind: Kind
        var start: Date
        var duration: Double
        /// Where the carried island is, asked for every frame: the hand goes on
        /// moving. AppKit screen coordinates, as is `home`.
        var hand: @MainActor () -> CGRect
        var home: CGRect
        /// The bezel the island at home is pressed to, whose corners are square.
        var square: IslandAnchor.Bezel?
        /// Whether an island stands at home for the other to join: not when a
        /// carry that never split is given up on.
        var joins: Bool
        /// The resting island as it is in the hand, and as it is at home.
        var carried: IslandReplicaModel
        var resting: IslandReplicaModel
        var isTab: Bool

        @MainActor func frame(at now: Date) -> (hand: CGRect, step: IslandMitosisMotion.Frame) {
            let t = CGFloat(min(1, max(0, now.timeIntervalSince(start) / duration)))
            let hand = self.hand()
            switch kind {
            case .split:    return (hand, IslandMitosisMotion.split(t, hand: hand, home: home))
            case .intoHand: return (hand, IslandMitosisMotion.intoHand(t, hand: hand, home: home))
            case .homeward: return (hand, IslandMitosisMotion.homeward(t, from: hand, home: home))
            }
        }
    }

    @Published var flight: Flight?
    /// The displays that can take the copy, and the one it is over.
    @Published private(set) var open: Set<String> = []
    @Published private(set) var hot: String?
    @Published private(set) var hint: Hint?
    /// The carried island, AppKit screen coordinates: the hint rides under it.
    @Published private(set) var hand: CGRect = .zero

    func update(open: Set<String>, hot: String?, hint: Hint?, hand: CGRect) {
        if self.open != open { self.open = open }
        if self.hot != hot { self.hot = hot }
        if self.hint != hint { self.hint = hint }
        if hint != nil, self.hand != hand { self.hand = hand }
    }

    func clear() {
        flight = nil
        update(open: [], hot: nil, hint: nil, hand: .zero)
    }
}

struct IslandCarryOverlayView: View {
    @ObservedObject var model: IslandCarryOverlayModel
    let key: String
    let frame: CGRect

    private static let green = Color(hex: "#30D158")

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ring
            if let flight = model.flight {
                TimelineView(.animation) { context in
                    flying(flight, at: context.date)
                }
            }
            if let hint = model.hint, frame.contains(CGPoint(x: model.hand.midX, y: model.hand.midY)) {
                pill(hint).transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: model.hint)
        .frame(width: frame.width, height: frame.height, alignment: .topLeading)
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    // MARK: – Where a copy can go

    private var ring: some View {
        let can = model.open.contains(key), hot = model.hot == key
        return RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(Self.green.opacity(hot ? 1 : 0.45), lineWidth: hot ? 4 : 2.5)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Self.green.opacity(hot ? 0.35 : 0), lineWidth: 26)
                    .blur(radius: 22))
            .opacity(can ? 1 : 0)
            .animation(.easeOut(duration: 0.15), value: can)
            .animation(.easeOut(duration: 0.15), value: hot)
    }

    // MARK: – The line under the hand

    private func pill(_ hint: IslandCarryOverlayModel.Hint) -> some View {
        let hand = local(model.hand)
        // Under the island, or over it where there is nothing under it.
        let below = hand.maxY + 12 + 24 < frame.height
        return Group {
            switch hint {
            case .hold:       Text("Hold ⌥ to duplicate")
            case .everywhere: Text("Already on every display")
            case .here:       Text("Let go to duplicate here")
            case .elsewhere:  Text("Take it to another display")
            }
        }
        .font(.system(size: 11.5, weight: .medium))
        .foregroundStyle(hint == .here ? Color(hex: "#E8FFF0") : Color(hex: "#CFD6E4"))
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(Capsule().fill(Color(hex: "#12141B").opacity(0.92)))
        .overlay(Capsule().strokeBorder(hint == .here ? Self.green : Color.white.opacity(0.14), lineWidth: 1))
        .fixedSize()
        .position(x: min(max(hand.midX, 110), frame.width - 110),
                  y: below ? hand.maxY + 12 + 12 : hand.minY - 12 - 12)
    }

    // MARK: – The halves

    private func flying(_ flight: IslandCarryOverlayModel.Flight, at now: Date) -> some View {
        let (handOnScreen, step) = flight.frame(at: now)
        let hand = local(handOnScreen), home = local(flight.home), half = local(step.half)
        // What the flying half joins on to, or comes out of.
        let other: CGRect? = flight.kind == .homeward ? (flight.joins ? home : nil) : hand
        return ZStack(alignment: .topLeading) {
            Color.clear
            if let other, step.neck > 0.5 {
                goo(flight, step: step, half: half, other: other, home: home)
            } else {
                Self.shape(half, square: flight.square, squared: Self.late(step.home))
                    .fill(Color.black)
            }

            // Mochi goes with the half. A tab's column only appears once the
            // half is nearly the tab it is becoming.
            let settled = flight.isTab ? Self.late(step.home) : 0
            IslandReplicaView(model: flight.carried, state: AppState.shared, bare: true)
                .frame(width: flight.carried.layout?.footprint.width, height: flight.carried.layout?.footprint.height)
                .opacity(flight.isTab ? max(0, 1 - Double(step.home) * 1.6) : 1)
                .position(x: half.midX, y: half.midY)
            if flight.isTab {
                IslandReplicaView(model: flight.resting, state: AppState.shared, bare: true)
                    .frame(width: flight.resting.layout?.footprint.width, height: flight.resting.layout?.footprint.height)
                    .opacity(Double(settled))
                    .position(x: half.midX, y: half.midY)
            }
        }
    }

    /// Two black shapes through a blur and a hard threshold: near enough to
    /// each other they share an outline, which is the neck.
    ///
    /// Only while there is a neck. A canvas is drawn a frame after it is moved,
    /// so its box keeps to what does not move under it: the hand while a half
    /// comes out of it, the display otherwise.
    private func goo(_ flight: IslandCarryOverlayModel.Flight, step: IslandMitosisMotion.Frame,
                     half: CGRect, other: CGRect, home: CGRect) -> some View {
        let box: CGRect
        if flight.kind == .split {
            let reach = other.height * 3 + 30
            let width = max(other.width, home.width) + reach * 2, height = max(other.height, home.height) + reach * 2
            box = CGRect(x: other.midX - width / 2, y: other.midY - height / 2, width: width, height: height)
        } else {
            box = CGRect(origin: .zero, size: frame.size)
        }
        return Canvas { context, _ in
            context.addFilter(.alphaThreshold(min: 0.5, color: .black))
            context.addFilter(.blur(radius: 6))
            context.drawLayer { layer in
                layer.translateBy(x: -box.minX, y: -box.minY)
                layer.fill(Self.shape(half, square: flight.square, squared: Self.late(step.home)), with: .color(.black))
                let square = flight.kind == .homeward ? flight.square : nil
                layer.fill(Self.shape(other, square: square, squared: 1), with: .color(.black))
                var neck = Path()
                neck.move(to: CGPoint(x: other.midX, y: other.midY))
                neck.addLine(to: CGPoint(x: half.midX, y: half.midY))
                layer.stroke(neck, with: .color(.black), style: StrokeStyle(lineWidth: step.neck, lineCap: .round))
            }
        }
        .frame(width: box.width, height: box.height)
        .position(x: box.midX, y: box.midY)
    }

    /// 0 until the half is most of the way home, then up to 1.
    private static func late(_ k: CGFloat) -> CGFloat { min(1, max(0, (k - 0.75) / 0.25)) }

    /// The island's silhouette, its corners on `square` going square with
    /// `squared`.
    private static func shape(_ r: CGRect, square: IslandAnchor.Bezel?, squared: CGFloat) -> Path {
        let full = min(IslandConst.roundedCorner, r.width / 2, r.height / 2)
        let flat = full * (1 - squared)
        let top = square == .top, bottom = square == .bottom, left = square == .left, right = square == .right
        return UnevenRoundedRectangle(
            topLeadingRadius: top || left ? flat : full,
            bottomLeadingRadius: bottom || left ? flat : full,
            bottomTrailingRadius: bottom || right ? flat : full,
            topTrailingRadius: top || right ? flat : full,
            style: .continuous).path(in: r)
    }

    /// AppKit screen coordinates into this panel's, y-down.
    private func local(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX - frame.minX, y: frame.maxY - r.maxY, width: r.width, height: r.height)
    }
}
