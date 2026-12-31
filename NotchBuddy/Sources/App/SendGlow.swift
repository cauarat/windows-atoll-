import AppKit
import Combine
import SwiftUI

/// Whether the message just sent went, for everything that shows it: the
/// island's black, the arrow that was pressed, the field, and Mochi.
///
/// One of it, because there is one island: the resting copies on the other
/// displays light up with it. Nothing ticks unless there is something to say —
/// `notice` is nil the moment the light is out, and every view that draws a
/// frame at a time is inside an `if let` on it.
@MainActor
final class SendGlow: ObservableObject {
    static let shared = SendGlow()

    struct Notice: Equatable {
        /// What was being answered: a message's id, or a person's.
        var key: String
        var name: String
        var sent: Bool
        /// The card closes once this has been read.
        var closes: Bool
        var times: SendGlowMotion.Times
        /// Where the pressed arrow was, from the island's bottom right corner.
        var arrow: CGSize
    }

    @Published private(set) var notice: Notice?
    /// The light is going out over a card that stays: what it covered is
    /// coming back.
    @Published private(set) var fading = false

    /// The clock every frame is drawn from.
    static var now: Double { Date().timeIntervalSinceReferenceDate }

    /// A message is on its way, and from which kind of card.
    private var sending: (closes: Bool, key: String)?
    /// Somebody closed the card by hand: nothing here holds it any more.
    private var letGo = false
    private var arrows: [String: CGSize] = [:]
    private var plan: Task<Void, Never>?
    private var modeWatch: AnyCancellable?

    private init() {
        modeWatch = AppState.shared.$mode
            .removeDuplicates()
            .sink { [weak self] mode in
                guard mode != .expanded else { return }
                self?.cardClosed()
            }
    }

    // MARK: What the cards say

    /// The arrow was pressed. A light still on goes out first.
    func begin(_ key: String, closes: Bool) {
        cut()
        letGo = false
        sending = (closes, key)
    }

    /// It went.
    func sent(_ key: String, to name: String, closes: Bool) {
        show(key, to: name, sent: true, closes: closes)
    }

    /// It did not. The card stays, whatever it would have done.
    func failed(_ key: String, to name: String) {
        show(key, to: name, sent: false, closes: false)
    }

    /// Waits until a sent message has been seen to go. False when the card was
    /// closed in the meantime, or shows something else: it is not ours to close.
    func held(_ key: String) async -> Bool {
        try? await Task.sleep(for: .seconds(SendGlowMotion.hold))
        guard let notice, notice.key == key, notice.closes else { return false }
        return !letGo && notice.times.fadeFrom == nil && AppState.shared.mode == .expanded
    }

    /// The card has something else to show instead of closing.
    func handOn() {
        letGo = true
        guard var next = notice, next.times.fadeFrom == nil else { return }
        next.times.fadeFrom = Self.now
        notice = next
        schedule()
    }

    /// The card is closing, by itself or by hand.
    func release() { letGo = true }

    /// Something was typed. It is worth more than the light is.
    func typed(_ key: String, _ words: String) {
        guard let notice, notice.key == key, !words.isEmpty || !notice.sent else { return }
        cut()
    }

    // MARK: What the island asks

    /// A card that closes itself, not done yet: neither a timer nor another
    /// message takes it away.
    var holdsCard: Bool {
        guard !letGo, AppState.shared.mode == .expanded else { return false }
        if let sending { return sending.closes }
        guard let notice else { return false }
        // Home stays by `holdsHome`, which its leave timer keeps asking.
        guard notice.sent else { return AppState.shared.view != .overview }
        return notice.closes && notice.times.fadeFrom == nil
    }

    /// Home, while a message is on its way from it or is being said not to have
    /// gone. The leave timer asks again later instead of giving up
    /// (`IslandStateMachine.holdsHomeOpen`).
    var holdsHome: Bool {
        guard !letGo, AppState.shared.mode == .expanded else { return false }
        return sending != nil || notice?.sent == false
    }

    // MARK: What the views ask

    /// The notice standing in for this field's words.
    func covering(_ key: String) -> Notice? {
        guard let notice, notice.key == key, !fading else { return nil }
        return notice
    }

    /// A message from this field is gone and its card is about to close.
    func isClosing(_ key: String) -> Bool {
        guard let notice, notice.key == key else { return false }
        return notice.sent && notice.closes
    }

    func noteArrow(_ key: String, at corner: CGSize) { arrows[key] = corner }

    // MARK: Phases

    private func show(_ key: String, to name: String, sent: Bool, closes: Bool) {
        sending = nil
        let now = Self.now
        let open = AppState.shared.mode == .expanded
        let waits = sent && closes && open && !letGo
        notice = Notice(key: key, name: name, sent: sent, closes: closes,
                        times: .init(at: now, fadeFrom: waits ? nil : now + SendGlowMotion.hold, cutAt: nil),
                        arrow: arrows[key] ?? CGSize(width: 40, height: 40))
        arrows = arrows.filter { $0.key == key }
        fading = false
        schedule()
        NotificationCenter.default.post(name: .botSent, object: sent)
    }

    private func cardClosed() {
        sending = nil
        guard var next = notice, next.closes, next.times.fadeFrom == nil else { return }
        next.times.fadeFrom = Self.now + SendGlowMotion.afterClosing
        notice = next
        schedule()
    }

    private func cut() {
        guard var next = notice, next.times.cutAt == nil else { return }
        next.times.cutAt = Self.now
        notice = next
        fading = true
        schedule()
    }

    private func schedule() {
        plan?.cancel()
        guard let notice, let gone = notice.times.goneAt else { return }
        let turn: Double? = notice.closes ? nil : notice.times.fadeFrom
        plan = Task { [weak self] in
            if let turn, turn > Self.now {
                try? await Task.sleep(for: .seconds(turn - Self.now))
                guard !Task.isCancelled else { return }
                self?.fading = true
            }
            // A frame past the end, so the last one drawn is dark.
            try? await Task.sleep(for: .seconds(max(0, gone - Self.now) + 0.03))
            guard !Task.isCancelled else { return }
            self?.end()
        }
    }

    private func end() {
        notice = nil
        fading = false
        if sending == nil { MessageInbox.shared.letCardGo() }
    }
}

extension Notification.Name {
    /// A message went, or did not (`object` is a Bool): Mochi hops.
    static let botSent = Notification.Name("notchBuddy.botSent")
}

private extension Color {
    init(_ c: SendGlowMotion.RGB) { self.init(.sRGB, red: c.r / 255, green: c.g / 255, blue: c.b / 255) }
}

private func mix(_ a: SendGlowMotion.RGB, _ b: SendGlowMotion.RGB, _ t: Double) -> SendGlowMotion.RGB {
    let k = SendGlowMotion.clamp(t)
    return .init(r: a.r + (b.r - a.r) * k, g: a.g + (b.g - a.g) * k, b: a.b + (b.b - a.b) * k)
}

// MARK: - The island

/// The colour over the island's black. Straight after it and before everything
/// else, clipped by whoever draws it to the shape it is drawing.
struct SendGlowWash: View {
    let width: CGFloat
    let height: CGFloat
    /// How wide the card is when open: what the arrow's place is measured on.
    var full: CGFloat = IslandConst.expandedWidth
    @ObservedObject private var glow = SendGlow.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The ears are the island's black too, and they grow outside its frame:
    /// left dark, they cut the colour off just short of the edge of the screen.
    private let ear = IslandTabLayout.bezelEar

    var body: some View {
        if let notice = glow.notice {
            TimelineView(.animation) { timeline in
                // Handed to the canvas, not read inside it: a canvas that
                // captures nothing new is not drawn again.
                let now: Double = timeline.date.timeIntervalSinceReferenceDate
                Canvas { context, size in
                    context.translateBy(x: ear, y: ear)
                    paint(&context, CGSize(width: size.width - 2 * ear, height: size.height - 2 * ear), notice, now)
                }
            }
            .frame(width: width + 2 * ear, height: height + 2 * ear)
            .padding(-ear)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private func paint(_ context: inout GraphicsContext, _ size: CGSize, _ notice: SendGlow.Notice,
                       _ now: Double) {
        guard size.width > 0, size.height > 0 else { return }
        // The arrow's place, drawn in with the card as it folds.
        let k: CGFloat = min(1, size.width / max(1, full))
        let centre = CGPoint(x: size.width - notice.arrow.width * k,
                             y: size.height - min(notice.arrow.height * k, size.height / 2))
        SendGlowMotion.palette(sent: notice.sent).flood(
            &context, size, from: centre, t: now - notice.times.at,
            light: SendGlowMotion.light(now, notice.times), still: reduceMotion, past: ear)
    }
}

extension SendGlowMotion.Palette {
    /// The light on the black, `t` seconds after it left `centre`. It is timed
    /// on `size`, and painted `past` it on every side.
    func flood(_ context: inout GraphicsContext, _ size: CGSize, from centre: CGPoint, t: Double, light: Double,
               still: Bool, past: CGFloat = 0) {
        var alpha: Double = light * SendGlowMotion.strength
        guard alpha > 0.001, size.width > 0, size.height > 0 else { return }
        let span: Double = SendGlowMotion.span(width: Double(size.width))
        var reach: Double = SendGlowMotion.reach(t, width: Double(size.width), height: Double(size.height))
        var arrived: Bool = SendGlowMotion.grow(t) >= 1
        if still {
            // Nothing travels: the light comes up where it is.
            alpha *= SendGlowMotion.disc(t)
            arrived = true
        }
        if arrived { reach = span }
        guard reach > 0.5 else { return }

        let edge: Double = arrived ? reach : max(0, reach - SendGlowMotion.feather)
        var stops: [Gradient.Stop] = []
        func stop(_ distance: Double, _ opacity: Double) {
            let colour: Color = Color(mix(near, far, distance / span)).opacity(opacity)
            stops.append(Gradient.Stop(color: colour, location: CGFloat(distance / reach)))
        }
        stop(0, edge > 0 ? 1 : reach / SendGlowMotion.feather)
        if span < edge { stop(span, 1) }
        if edge > 0 { stop(edge, 1) }
        if !arrived { stop(reach, 0) }

        context.opacity = alpha
        let rect = CGRect(origin: .zero, size: size).insetBy(dx: -past, dy: -past)
        context.fill(Path(rect), with: .radialGradient(Gradient(stops: stops), center: centre,
                                                       startRadius: 0, endRadius: CGFloat(reach)))
    }
}

/// The light spilling out around the island. Under the black, so only what
/// falls outside it is seen.
struct SendGlowHalo: View {
    let shape: IslandShape
    /// Wider around a card than around the resting bar.
    let radius: CGFloat
    @ObservedObject private var glow = SendGlow.shared

    var body: some View {
        if let notice = glow.notice {
            TimelineView(.animation) { _ in
                shape.fill(Color.black)
                    .shadow(color: colour(notice), radius: radius)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private func colour(_ notice: SendGlow.Notice) -> Color {
        let now: Double = SendGlow.now
        let lit: Double = SendGlowMotion.light(now, notice.times) * SendGlowMotion.grow(now - notice.times.at)
        let base = Color(SendGlowMotion.palette(sent: notice.sent).near)
        return base.opacity(lit * SendGlowMotion.halo * SendGlowMotion.strength)
    }
}

// MARK: - The row it was sent from

/// The arrow every message is sent with, which turns into a tick or a cross.
struct SendArrowButton: View {
    /// The message being answered, or the person being written to.
    let key: String
    let sending: Bool
    let canSend: Bool
    var look: SendButtonLook = .arrow
    let action: () -> Void
    @ObservedObject private var glow = SendGlow.shared
    @State private var hovering = false

    var body: some View {
        let closing: Bool = glow.isClosing(key)
        Button(action: action) {
            SendButtonIcon(look: look)
        }
        .buttonStyle(SendButtonStyle(look: look, ready: canSend, lit: hovering))
        .onHover { hovering = $0 }
        .accessibilityLabel(Text(verbatim: L("Send")))
        .help(look == .plane ? L("Send") : "")
        .disabled(!canSend || sending || closing)
        .opacity(sending && !closing ? 0.4 : 1)
        .overlay {
            if let notice = glow.notice, notice.key == key {
                TimelineView(.animation) { _ in SendArrowMark(notice: notice, now: SendGlow.now, look: look) }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .onGeometryChange(for: CGSize.self, of: { proxy in Self.corner(proxy) },
                          action: { place in glow.noteArrow(key, at: place) })
    }

    /// How far this is from the island's bottom right corner.
    nonisolated private static func corner(_ proxy: GeometryProxy) -> CGSize {
        let space: NamedCoordinateSpace = .named(SendGlowSpace.island)
        // `bounds(of:)` answers in this view's own space, so that is where the
        // arrow is measured too. Measured on the island instead, the light
        // started a whole card's width outside it.
        guard let island = proxy.bounds(of: space) else { return CGSize(width: 40, height: 40) }
        let mine: CGRect = proxy.frame(in: .local)
        return CGSize(width: island.maxX - mine.midX, height: island.maxY - mine.midY)
    }
}

/// The two ways the button that sends is drawn.
enum SendButtonLook {
    /// A small white disc inside the field, on the cards that write to
    /// somebody new.
    case arrow
    /// A paper plane beside the reply bar, as tall as it is, blue once there
    /// is something to send.
    case plane

    var side: CGFloat { self == .arrow ? 28 : 36 }
    /// The disc the tick or the cross takes over from.
    var disc: SendGlowMotion.RGB {
        self == .arrow ? .init(r: 245, g: 246, b: 248) : .init(r: 27, g: 141, b: 248)
    }
}

private struct SendButtonIcon: View {
    let look: SendButtonLook
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        switch look {
        case .arrow:
            Image(systemName: "arrow.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(Color(hex: "#0B0C0E"))
        case .plane:
            // Nudged by eye: the glyph's weight sits up and to the right.
            Image(systemName: "paperplane.fill")
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(.white.opacity(enabled ? 1 : 0.42))
                .offset(x: 0.3, y: 0.3)
        }
    }
}

/// The island's own space, for finding where on it an arrow is.
enum SendGlowSpace {
    static let island = "notchy.island"
}

private struct SendArrowMark: View {
    let notice: SendGlow.Notice
    let now: Double
    let look: SendButtonLook

    var body: some View {
        let t: Double = now - notice.times.at
        // On a card that closes, the tick goes with it.
        let light: Double = notice.closes && notice.times.cutAt == nil ? 1 : SendGlowMotion.light(now, notice.times)
        let ok: Double = SendGlowMotion.disc(t) * light
        let disc = mix(look.disc, SendGlowMotion.palette(sent: notice.sent).disc, ok)
        ZStack {
            Circle().fill(Color(disc))
            // Off the way it points: the plane is climbing.
            SendButtonIcon(look: look)
                .environment(\.isEnabled, true)
                .offset(x: CGFloat(SendGlowMotion.flight * ok),
                        y: look == .plane ? -CGFloat(SendGlowMotion.flight * ok) : 0)
                .opacity(1 - ok)
            SendMarkShape(sent: notice.sent)
                .trim(from: 0, to: CGFloat(SendGlowMotion.stroke(t)))
                .stroke(Color.white, style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
                .opacity(ok)
            Circle()
                .stroke(Color.white.opacity(0.9), lineWidth: CGFloat(1.5 * ok))
        }
        .frame(width: look.side, height: look.side)
        .scaleEffect(CGFloat(SendGlowMotion.swell(t)))
    }
}

/// A tick, or a cross, in a 24-point box.
private struct SendMarkShape: Shape {
    let sent: Bool

    func path(in rect: CGRect) -> Path {
        let k: CGFloat = rect.width / 24
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * k, y: rect.minY + y * k) }
        var path = Path()
        if sent {
            path.move(to: at(7.6, 12.4))
            path.addLine(to: at(10.6, 15.4))
            path.addLine(to: at(16.4, 9.2))
        } else {
            path.move(to: at(8.3, 8.3))
            path.addLine(to: at(15.7, 15.7))
            path.move(to: at(15.7, 8.3))
            path.addLine(to: at(8.3, 15.7))
        }
        return path
    }
}

/// "Sent to Ana", where the words were.
private struct SendGlowLabel: View {
    let notice: SendGlow.Notice
    let size: CGFloat

    var body: some View {
        Text(verbatim: notice.sent ? L("Sent to \(notice.name)") : L("Not sent to \(notice.name)"))
            .font(.system(size: size, weight: .semibold))
            .foregroundColor(.white)
            .lineLimit(1)
            .truncationMode(.tail)
            .allowsHitTesting(false)
    }
}

/// The field, while the notice stands in for it. What was typed waits
/// underneath, cursor and all, and comes back with the dark.
struct SendGlowField: ViewModifier {
    let key: String
    var alignment: Alignment = .leading
    /// How large the words are, and how far in from where the field starts.
    var size: CGFloat = 12
    var inset: CGFloat = 0
    @ObservedObject private var glow = SendGlow.shared

    func body(content: Content) -> some View {
        let notice = glow.covering(key)
        content
            .opacity(notice == nil ? 1 : 0)
            // A sent message is gone at once; one that was not sent only
            // steps aside.
            .animation(notice == nil ? .easeInOut(duration: SendGlowMotion.fade)
                                     : notice?.sent == true ? nil : .easeInOut(duration: 0.2),
                       value: notice == nil)
            .overlay(alignment: alignment) {
                ZStack(alignment: .leading) {
                    if let notice {
                        SendGlowLabel(notice: notice, size: size)
                            .padding(.leading, inset)
                            .transition(.asymmetric(
                                insertion: .opacity.animation(.easeInOut(duration: 0.2).delay(0.06)),
                                removal: .opacity.animation(.easeInOut(duration: SendGlowMotion.fade * 0.6))))
                    }
                }
            }
    }
}

/// The rows around the field, readable on the colour: the greys were chosen
/// for black.
struct SendGlowInk: ViewModifier {
    @ObservedObject private var glow = SendGlow.shared

    func body(content: Content) -> some View {
        let lit: Bool = glow.notice != nil && !glow.fading
        content
            .brightness(lit ? 0.3 : 0)
            .animation(.easeInOut(duration: lit ? 0.3 : SendGlowMotion.fade), value: lit)
    }
}

/// A line that says why it did not go: after the red, not over it.
struct SendGlowReason: ViewModifier {
    let key: String
    @ObservedObject private var glow = SendGlow.shared

    func body(content: Content) -> some View {
        let shown: Bool = glow.covering(key) == nil
        content
            .opacity(shown ? 1 : 0)
            .animation(.easeInOut(duration: SendGlowMotion.fade), value: shown)
    }
}

#if DEBUG
/// `NOTCHY_SEED_SEND`: somebody to write to who is not there, for looking at
/// the light without a message reaching anybody. The answer takes the half
/// second a server would.
@MainActor
enum SendGlowRehearsal {
    private static let mark = "seed-send"

    static func start(_ scene: String, on island: IslandWindowController?) {
        let fails = scene.hasSuffix("-fail")
        let id = "\(mark)-\(fails ? "fail" : "ok")-\(Int(Date().timeIntervalSince1970))"
        DispatchQueue.main.asyncAfter(deadline: .now() + 9) {
            switch scene.replacingOccurrences(of: "-fail", with: "") {
            case "direct", "compose":
                let whatsapp = scene.hasPrefix("compose")
                let person = ComposeRecipient(source: whatsapp ? .whatsapp : .mattermost, id: id,
                                              name: "Ana", detail: whatsapp ? "" : "@ana", conversationID: "seed")
                MessageComposer.shared.begin(person.source, recipient: person)
                island?.openByRequest(whatsapp ? .compose : .direct)
            default:
                MessageInbox.shared.ingest(InboxMessage(
                    id: id, source: .mattermost, kind: .directMessage, sender: "Ana",
                    channel: nil, conversationID: "seed", body: "Você consegue me mandar o arquivo hoje?",
                    timestamp: Date(), link: nil))
                if !scene.hasPrefix("home") { NotificationCenter.default.post(name: .showMessageCard, object: nil) }
            }
        }
    }

    /// An id `answers` knows for one of its own.
    static func id(fails: Bool = false) -> String {
        "\(mark)-\(fails ? "fail" : "ok")-\(Int(Date().timeIntervalSince1970 * 1000))"
    }

    /// True when this one was a rehearsal, and went; it throws when it was one
    /// that does not.
    static func answers(_ id: String) async throws -> Bool {
        guard id.hasPrefix(mark) else { return false }
        try await Task.sleep(for: .seconds(0.5))
        if id.hasPrefix("\(mark)-fail") { throw URLError(.notConnectedToInternet) }
        return true
    }
}
#endif
