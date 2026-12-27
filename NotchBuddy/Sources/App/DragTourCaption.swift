import AppKit
import SwiftUI

/// The words of the walkthrough, low on the display it takes place on, with
/// the buttons to go through it.
@MainActor
final class DragTourCaption {
    static let size = CGSize(width: 560, height: 102)
    private var panel: NSPanel?

    /// `top` is where its upper edge goes, AppKit's own y-up.
    func open(tour: DragTour, on screen: NSScreen, top: CGFloat) {
        close()
        let width = min(Self.size.width, screen.frame.width - 40)
        let frame = NSRect(x: (screen.frame.midX - width / 2).rounded(), y: (top - Self.size.height).rounded(),
                           width: width, height: Self.size.height)
        let p = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = true
        p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 4)
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        p.isReleasedWhenClosed = false
        p.animationBehavior = .none
        p.contentView = DragTourHost(rootView: AnyView(Localizing { DragTourCaptionView(tour: tour) }))
        p.alphaValue = 0
        p.setFrame(frame.offsetBy(dx: 0, dy: -14), display: true)
        p.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.45
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1)
            p.animator().alphaValue = 1
            p.animator().setFrame(frame, display: true)
        }
        panel = p
    }

    func close() {
        guard let p = panel else { return }
        panel = nil
        p.ignoresMouseEvents = true
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            p.animator().alphaValue = 0
            p.animator().setFrame(p.frame.offsetBy(dx: 0, dy: -14), display: true)
        } completionHandler: {
            MainActor.assumeIsolated { p.orderOut(nil) }
        }
    }
}

/// Answers the first click in an app that is not the active one.
private final class DragTourHost: NSHostingView<AnyView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct DragTourCaptionView: View {
    @ObservedObject var tour: DragTour

    private var words: (title: String, text: String) {
        let w = DragTourScript.words(of: tour.step)
        switch tour.phase {
        case .done: return (DragTourScript.done.title, DragTourScript.done.text)
        default:    return (w.title, tour.says ? w.later ?? w.text : w.text)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            DragTourSegments(tour: tour, progress: tour.progress)
                .padding(.top, 2)
                .padding(.trailing, 78)
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(loc: words.title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Color(hex: "#F5F6F8"))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Text(loc: words.text)
                        .font(.system(size: 13))
                        .foregroundColor(Color(hex: "#B2B7C0"))
                        .lineSpacing(2)
                        .lineLimit(3)
                        .minimumScaleFactor(0.85)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .accessibilityElement(children: .combine)
                buttons
            }
        }
        .padding(EdgeInsets(top: 12, leading: 18, bottom: 12, trailing: 14))
        .overlay(alignment: .topTrailing) {
            if !tour.isLast {
                Button { tour.end() } label: {
                    Text("Skip all")
                        .font(.system(size: 12))
                        .foregroundColor(Color(hex: "#A2A7B0"))
                        .frame(height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.trailing, 16)
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .fill(Color(red: 6 / 255, green: 7 / 255, blue: 9 / 255).opacity(0.95)))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .strokeBorder(Color.white.opacity(0.1), lineWidth: 1))
        .overlay(DragTourEdge(radius: 22))
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder private var buttons: some View {
        HStack(spacing: 4) {
            DragTourIconButton(icon: "chevron.left", label: L("Back")) { tour.back() }
                .disabled(tour.isFirst)
            // The last step has nothing playing to pause.
            if !tour.isLast || tour.phase == .done {
                let again = tour.phase == .shown || tour.phase == .done
                DragTourIconButton(
                    icon: again ? "arrow.counterclockwise" : tour.isPaused ? "play.fill" : "pause.fill",
                    label: again ? L("Watch again") : tour.isPaused ? L("Continue") : L("Pause")) { tour.hold() }
            }
            Button { tour.next() } label: {
                Text(loc: tour.isLast ? "Finish" : "Next")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Color(hex: "#0B0C0E"))
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 16)
                    .frame(height: 34)
                    .background(Capsule().fill(Color(hex: "#F5F6F8")))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .modifier(DragTourCall(since: tour.calledSince))
            .padding(.leading, 4)
        }
    }
}

/// The button to go on, once a step has been shown and it is the user's to go
/// on from: it swells a little and lights up around itself, over and over.
/// Nothing around it moves. With motion reduced, a ring that stays.
private struct DragTourCall: ViewModifier {
    let since: Date?
    @Environment(\.accessibilityReduceMotion) private var still

    func body(content: Content) -> some View {
        TimelineView(.animation(paused: since == nil || still)) { context in
            let up = still ? 0 : since.map { DragTourPulse.call(at: context.date.timeIntervalSince($0)) } ?? 0
            content
                .background(Capsule().inset(by: -5 * up).fill(Color.white.opacity(up == 0 ? 0 : 0.55 - 0.39 * up)))
                .background {
                    if since != nil, still {
                        Capsule().inset(by: -4).strokeBorder(Color.white.opacity(0.85), lineWidth: 2)
                    }
                }
                .shadow(color: .white.opacity(0.6 * up), radius: 9 * up)
                .scaleEffect(1 + 0.06 * up)
        }
    }
}

/// One bar per step: the ones behind are full, the one being shown fills.
private struct DragTourSegments: View {
    @ObservedObject var tour: DragTour
    @ObservedObject var progress: DragTourProgress

    var body: some View {
        HStack(spacing: 4) {
            ForEach(tour.steps, id: \.self) { step in
                let full = step.rawValue < tour.step.rawValue ? 1 : step == tour.step ? progress.fraction : 0
                Capsule().fill(Color.white.opacity(0.2))
                    .overlay(alignment: .leading) {
                        GeometryReader { g in
                            Rectangle().fill(Color.white).frame(width: g.size.width * full)
                        }
                    }
                    .clipShape(Capsule())
                    .frame(height: 3)
            }
        }
        .accessibilityHidden(true)
    }
}

private struct DragTourIconButton: View {
    let icon: String
    let label: String
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(Color(hex: "#D5D8DE"))
                .frame(width: 34, height: 34)
                .background(Circle().fill(Color.white.opacity(hovering && isEnabled ? 0.12 : 0)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.3)
        .onHover { hovering = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

// MARK: - The made-up pointer

/// What the walkthrough draws over the displays: its pointer, the key it
/// presses, and the paper at the end. One still, click-through window per display, each drawing the same
/// thing at the same place on the desk, as `IslandCarryTwin` does the island.
@MainActor
final class DragTourGhost {
    @MainActor
    private final class Pane {
        let panel: NSPanel
        let frame: CGRect
        let pointer = CALayer()
        let ring = CAShapeLayer()
        let key = CALayer()
        let cap = CALayer()
        let word = CATextLayer()
        var paper: [CALayer] = []

        init(screen: NSScreen) {
            frame = screen.frame
            panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.hasShadow = false
            panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 5)
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            panel.ignoresMouseEvents = true
            panel.isReleasedWhenClosed = false
            panel.animationBehavior = .none
            let view = NSView(frame: CGRect(origin: .zero, size: frame.size))
            view.wantsLayer = true
            panel.contentView = view
            panel.setFrame(frame, display: false)
            guard let root = view.layer else { return }
            build(in: root, scale: screen.backingScaleFactor)
            panel.orderFrontRegardless()
        }

        private func build(in root: CALayer, scale: CGFloat) {
            ring.path = CGPath(ellipseIn: CGRect(x: -14, y: -14, width: 28, height: 28), transform: nil)
            ring.fillColor = CGColor(gray: 1, alpha: 0.3)
            ring.opacity = 0

            // The system arrow's own outline, tip at the origin.
            let arrow = CGMutablePath()
            let points: [(CGFloat, CGFloat)] = [(0, 0), (0, 15), (4, 11), (7, 18), (9, 17), (6, 10), (12, 10)]
            arrow.addLines(between: points.map { CGPoint(x: $0.0 * 1.15, y: -$0.1 * 1.15) })
            arrow.closeSubpath()
            let shape = CAShapeLayer()
            shape.path = arrow
            shape.fillColor = .white
            shape.strokeColor = .black
            shape.lineWidth = 1
            shape.lineJoin = .round
            shape.shadowColor = .black
            shape.shadowOpacity = 0.35
            shape.shadowRadius = 2
            shape.shadowOffset = CGSize(width: 0, height: -1)
            pointer.addSublayer(shape)
            pointer.opacity = 0

            key.bounds = CGRect(x: 0, y: 0, width: 56, height: 40)
            key.cornerRadius = 9
            key.backgroundColor = CGColor(red: 201 / 255, green: 206 / 255, blue: 216 / 255, alpha: 1)
            key.shadowColor = .black
            key.shadowOpacity = 0.4
            key.shadowRadius = 9
            key.shadowOffset = CGSize(width: 0, height: -6)
            key.opacity = 0
            cap.frame = CGRect(x: 0, y: 4, width: 56, height: 36)
            cap.cornerRadius = 9
            cap.backgroundColor = .white
            word.string = "esc"
            word.font = NSFont.systemFont(ofSize: 14, weight: .semibold)
            word.fontSize = 14
            word.alignmentMode = .center
            word.foregroundColor = CGColor(red: 21 / 255, green: 23 / 255, blue: 27 / 255, alpha: 1)
            word.frame = CGRect(x: 0, y: 9, width: 56, height: 18)
            cap.addSublayer(word)
            key.addSublayer(cap)

            for l in [ring, pointer, shape, key, cap, word] { l.contentsScale = scale }
            for l in [ring, pointer, key] { root.addSublayer(l) }
        }

        func local(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x - frame.minX, y: p.y - frame.minY) }

        func name(_ cap: Cap) {
            guard word.string as? String != cap.word else { return }
            word.string = cap.word
            word.frame = CGRect(x: 0, y: 9, width: cap.width, height: 18)
            key.bounds = CGRect(x: 0, y: 0, width: cap.width, height: 40)
        }
    }

    /// What is written on the key, as it is on a Mac's own.
    enum Cap {
        case escape, option
        var word: String { self == .escape ? "esc" : "⌥ option" }
        var width: CGFloat { self == .escape ? 56 : 92 }
    }

    private var panes: [Pane] = []
    /// Nearly nothing to see and enough to click: the island in the air is
    /// drawn by windows that let the mouse through.
    private(set) var hand: NSPanel?

    private var at = CGPoint.zero
    private var showsPointer = false
    private var isPressed = false
    private var keyShown = false
    private var keyDown = false
    private var cap = Cap.escape
    /// How far the key is from the pointer: beside it, or clear of the tab it
    /// is carrying. AppKit coordinates.
    private var keyAway: CGFloat = 26
    private var carried: (rect: CGRect, isTab: Bool)?
    /// Eased towards the ones above, a little every frame.
    private var pointerAlpha = 0.0, pressAlpha = 0.0, keyAlpha = 0.0, keyPress = 0.0
    private var clock = 0.0
    private var paper: (from: CGPoint, age: Double)?

    func open(over screens: [NSScreen]) {
        close()
        panes = screens.map(Pane.init)
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.backgroundColor = NSColor(white: 0, alpha: 0.01)
        p.isOpaque = false
        p.hasShadow = false
        p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 5)
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        p.isReleasedWhenClosed = false
        p.animationBehavior = .none
        hand = p
    }

    func close() {
        for p in panes { p.panel.orderOut(nil) }
        panes = []
        hand?.orderOut(nil)
        hand = nil
        paper = nil
    }

    /// Everything out, for the way home.
    func fade() {
        pointer(visible: false)
        key(nil)
    }

    func pointer(visible: Bool) { showsPointer = visible }

    func key(_ k: DragTourScript.Key?, on cap: Cap = .escape) {
        if k == .show {
            self.cap = cap
            keyAway = 26
        }
        switch k {
        case .show?:       keyShown = true; keyDown = false
        case .down?:       keyShown = true; keyDown = true
        case .up?:         keyDown = false
        case .hide?, nil:  keyShown = false; keyDown = false
        }
    }

    func move(to p: CGPoint, pressed: Bool) {
        at = p
        isPressed = pressed
    }

    /// Over the island while the demonstration has it, and gone otherwise,
    /// except under a hand that has just taken it: the drag it began there
    /// ends there.
    func follow(hand rect: CGRect?, isTab: Bool) {
        carried = rect.map { ($0, isTab) }
        guard let hand else { return }
        guard let rect else {
            if hand.isVisible, NSEvent.pressedMouseButtons & 1 == 0 { hand.orderOut(nil) }
            return
        }
        hand.setFrame(rect, display: false)
        if !hand.isVisible { hand.orderFrontRegardless() }
    }

    func confetti(from p: CGPoint) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        dropPaper()
        paper = (p, 0)
        let colours: [CGColor] = ["#818CF8", "#F0475F", "#FEBC2E", "#4CC38A", "#3B9EFF", "#F5F6F8"]
            .map { NSColor(Color(hex: $0)).cgColor }
        for pane in panes {
            pane.paper = (0..<30).map { i in
                let l = CALayer()
                l.bounds = CGRect(x: 0, y: 0, width: 7, height: 4)
                l.backgroundColor = colours[i % colours.count]
                l.opacity = 0
                pane.panel.contentView?.layer?.addSublayer(l)
                return l
            }
        }
    }

    private func dropPaper() {
        paper = nil
        for pane in panes {
            for l in pane.paper { l.removeFromSuperlayer() }
            pane.paper = []
        }
    }

    func step(by dt: Double) {
        guard !panes.isEmpty else { return }
        clock += dt
        func ease(_ v: inout Double, to: Double, over: Double) { v += (to - v) * (1 - exp(-dt / over)) }
        ease(&pointerAlpha, to: showsPointer ? 1 : 0, over: 0.09)
        ease(&pressAlpha, to: showsPointer && isPressed ? 1 : 0, over: 0.07)
        ease(&keyAlpha, to: keyShown ? 1 : 0, over: 0.07)
        ease(&keyPress, to: keyDown ? 1 : 0, over: 0.035)
        // The keys go with the hand, which on a side is behind the tab. Let go,
        // they stay where they are: the island is under where they would be.
        var away = keyAway
        if cap == .option, let carried {
            let tab = carried.rect
            away = 26
            if carried.isTab {
                away = tab.maxX - at.x + 12
                if let f = panes.first(where: { $0.frame.contains(at) })?.frame, at.x + away + cap.width > f.maxX - 8 {
                    away = tab.minX - at.x - 12 - cap.width
                }
            }
        }
        keyAway += (away - keyAway) * (1 - exp(-dt / 0.09))

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for pane in panes {
            let p = pane.local(at)
            pane.pointer.position = p
            pane.pointer.opacity = Float(pointerAlpha)
            pane.ring.position = p
            pane.ring.opacity = Float(pressAlpha)
            pane.name(cap)
            if cap == .escape {
                // Beside the pointer, on the display that has it.
                let x = min(max(p.x + 26, 8), pane.frame.width - 64)
                pane.key.position = CGPoint(x: x + 28, y: p.y - 50 - 3 * keyPress)
                pane.key.opacity = pane.frame.contains(at) ? Float(keyAlpha) : 0
            } else {
                // Held all the way across, it crosses as the island does.
                pane.key.position = CGPoint(x: p.x + keyAway + cap.width / 2, y: p.y - 50 - 3 * keyPress)
                pane.key.opacity = Float(keyAlpha)
            }
            pane.key.transform = CATransform3DMakeScale(1 - 0.05 * keyPress, 1 - 0.05 * keyPress, 1)
            pane.cap.frame = CGRect(x: 0, y: 4 - 3 * keyPress, width: cap.width, height: 36)
            pane.cap.backgroundColor = CGColor(red: 1 - 32 / 255 * keyPress, green: 1 - 28 / 255 * keyPress, blue: 1, alpha: 1)
        }
        if var burst = paper {
            burst.age += dt
            paper = burst
            scatter(burst)
            if burst.age > 2.6 { dropPaper() }
        }
        CATransaction.commit()
    }

    /// Out, then down, turning over as they fall. Each piece's place comes from
    /// its number and the time alone.
    private func scatter(_ burst: (from: CGPoint, age: Double)) {
        let t = burst.age
        func frac(_ x: Double) -> Double { x - x.rounded(.down) }
        let u = min(max((t - 1.7) / 0.8, 0), 1), fading = 1 - u * u * (3 - 2 * u)
        for i in 0..<30 {
            let n = Double(i)
            let a = -Double.pi / 2 + (frac(0.61803 * n) - 0.5) * 2.7
            let v = 190 + 300 * frac(0.41421 * n), s = 5 + 9 * frac(0.73205 * n)
            let r = v * (1 - exp(-2.6 * t)) / 2.6
            let p = CGPoint(x: burst.from.x + cos(a) * r * 1.5, y: burst.from.y - (sin(a) * r + 95 * t * t))
            let turn = CATransform3DScale(CATransform3DMakeRotation(-(a + t * s * 0.5), 0, 0, 1), 1, cos(t * s), 1)
            for pane in panes where pane.paper.indices.contains(i) {
                pane.paper[i].position = pane.local(p)
                pane.paper[i].transform = turn
                pane.paper[i].opacity = Float(fading)
            }
        }
    }
}
