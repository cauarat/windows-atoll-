import CoreGraphics
import Foundation

/// The walkthrough of "take me anywhere", over made-up desks: every place the
/// pointer goes to has to be one that teaches what the words beside it say.
@main
enum DragTourTests {

    static var failures = 0

    static func check(_ label: String, _ got: Any, _ expected: Any) {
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

    typealias A = IslandAnchor
    typealias S = DragTourScript

    /// A display as AppKit has it: y up, all of them in one space.
    struct Display {
        let name: String
        let frame: CGRect
        let work: CGRect
        let rest: CGSize

        var metrics: A.Metrics { A.Metrics(rest: rest, panel: CGSize(width: 1200, height: 820)) }
        var stage: S.Stage.Display { S.Stage.Display(frame: frame, work: work) }

        /// `p` and `r` the way `IslandAnchor` has them: y down, from the
        /// display's own corner.
        func local(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x - frame.minX, y: frame.maxY - p.y) }
        var localWork: CGRect {
            CGRect(x: work.minX - frame.minX, y: frame.maxY - work.maxY, width: work.width, height: work.height)
        }
        var zones: [A.DropZone] {
            A.zones(screen: frame.size, work: localWork, metrics: metrics, rules: .mac)
        }
        func zone(at p: CGPoint) -> String {
            switch A.zone(at: local(p), in: zones)?.kind {
            case .preset(let name)?: name
            case .dock(let side)?: side.rawValue
            case nil: "none"
            }
        }
        /// The island at rest, in AppKit's space.
        func island(_ position: String) -> CGRect {
            let r = A.restingRect(position, screen: frame.size, work: localWork, metrics: metrics, rules: .mac)
            return CGRect(x: frame.minX + r.minX, y: frame.maxY - r.maxY, width: r.width, height: r.height)
        }
        var captionTop: CGFloat { work.minY + rest.height + A.magnet + 14 + 102 }
    }

    static let macbook = Display(name: "macbook", frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                                 work: CGRect(x: 0, y: 0, width: 1512, height: 945),
                                 rest: CGSize(width: 345, height: 32))
    static let macbook16 = Display(name: "macbook 16", frame: CGRect(x: 0, y: 0, width: 1800, height: 1169),
                                   work: CGRect(x: 0, y: 0, width: 1800, height: 1130),
                                   rest: CGSize(width: 380, height: 42))
    /// The Dock along the bottom, at its largest.
    static let small = Display(name: "small, big Dock", frame: CGRect(x: 0, y: 0, width: 1280, height: 800),
                               work: CGRect(x: 0, y: 110, width: 1280, height: 665),
                               rest: CGSize(width: 240, height: 24))
    static let sideDock = Display(name: "Dock on the left", frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                                  work: CGRect(x: 90, y: 0, width: 1422, height: 945),
                                  rest: CGSize(width: 345, height: 32))
    static func plain(_ name: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> Display {
        Display(name: name, frame: CGRect(x: x, y: y, width: w, height: h),
                work: CGRect(x: x, y: y, width: w, height: h - 25), rest: CGSize(width: 240, height: 24))
    }

    /// The home, then the rest of the desk.
    static let desks: [(String, [Display])] = [
        ("one display", [macbook]),
        ("one small display", [small]),
        ("Dock on the left", [sideDock]),
        ("ultrawide on the left", [macbook16, plain("ultrawide", -3440, 311, 3440, 1440)]),
        ("from the ultrawide", [plain("ultrawide", -3440, 311, 3440, 1440), macbook16]),
        ("1080p on the right", [macbook, plain("1080p", 1512, -98, 1920, 1080)]),
        ("4K above", [macbook, plain("4K", -200, 982, 1920, 1080)]),
        ("upright on the right", [macbook, plain("upright", 1512, -500, 1080, 1920)]),
        ("three in a row", [macbook16, plain("left", -1920, 0, 1920, 1080), plain("right", 1800, 0, 1920, 1080)]),
    ]

    static func main() {
        for (name, desk) in desks {
            print("\(name)")
            let home = desk[0]
            let stage = S.Stage(home: home.stage, others: desk.dropFirst().map(\.stage), captionTop: home.captionTop)
            let top = home.island("top-centre"), tab = home.island("right:0.4")
            func at(_ spot: S.Spot, _ island: CGRect? = nil, tab isTab: Bool = false) -> CGPoint {
                S.point(spot, island: island ?? top, isTab: isTab, stage: stage)
            }

            check("the grip is on the bar", top.contains(at(.grip)), true)
            let handle = at(.grip, tab, tab: true)
            check("and on the handle under a tab", handle.y < tab.minY && handle.y > tab.minY - 24, true)
            check("the right side docks", home.zone(at: at(.right)), "right")
            check("and deeper in", home.zone(at: at(.rightEnd)), "right")
            check("the left side docks", home.zone(at: at(.left)), "left")
            check("the top takes it back", home.zone(at: at(.topIn)), "top-centre")
            check("the open is the open", [S.Spot.open, .low, .change].map { home.zone(at: at($0)) },
                  ["none", "none", "none"])
            let caption = CGRect(x: home.frame.midX - 280, y: home.captionTop - 102, width: 560, height: 102)
            let shown: [S.Spot] = [.open, .low, .change, .right, .rightEnd, .left, .topIn, .rest]
            check("nothing goes behind the words", shown.filter { caption.insetBy(dx: -8, dy: -8).contains(at($0)) }.count, 0)
            // Docked, the tab stands clear of the words' own height as well.
            check("nothing leaves the display", shown.filter { !home.frame.contains(at($0)) }.count, 0)

            let steps = S.steps(displays: desk.count)
            check("the display step is for two or more", steps.contains(.display), desk.count > 1)
            check("and so is the one that makes two", steps.contains(.twin), desk.count > 1)
            guard desk.count > 1, let other = stage.other,
                  let there = desk.dropFirst().first(where: { $0.stage == other }) else { continue }
            let far = at(.far)
            check("it docks on the other display", ["left", "right"].contains(there.zone(at: far)), true)
            check("it never leaves the desk on the way",
                  S.staysOnDesk(from: at(.low), to: far, arc: 16, stage: stage), true)
            check("and rests there", there.frame.contains(at(.farRest)), true)
        }

        print("the script")
        for step in DragTourStep.allCases where step != .yours {
            let beats = S.beats(of: step)
            check("\(step) ends with the hand open", beats.last?.press ?? true, false)
            check("\(step) begins with the hand open", beats.first?.press ?? true, false)
            check("\(step) is neither a blink nor a film", (5...16).contains(S.length(of: step)), true)
            check("\(step) says its second line if it has one",
                  beats.contains { $0.says }, S.words(of: step).later != nil)
            check("\(step) picks up only at the grip", zip(beats, beats.dropFirst()).enumerated().filter { i, pair in
                !pair.0.press && pair.1.press && beats[...i].last { $0.to != nil }?.to != .grip
            }.count, 0)
        }
        check("only escape cancels", DragTourStep.allCases.filter { S.beats(of: $0).contains { $0.cancels } }, [DragTourStep.escape])
        check("escape is pressed with the island in the hand", {
            let b = S.beats(of: .escape)
            guard let i = b.firstIndex(where: \.cancels) else { return false }
            return b[i - 1].press
        }(), true)
        check("only the twin step holds ⌥",
              DragTourStep.allCases.filter { S.beats(of: $0).contains { $0.option } }, [DragTourStep.twin])
        check("it parts in the hand, comes to rest, and lands still in two", {
            let b = S.beats(of: .twin)
            guard let i = b.firstIndex(where: \.option), let up = b[i...].firstIndex(where: { !$0.press }) else { return "no" }
            let whole = b[i...up].allSatisfy(\.option)
            return "\(b[i - 1].press && b[i].press) \(b[i].to == nil && b[i].seconds > 0.76) \(whole) \(b[up - 1].to ?? b[up - 2].to ?? .grip)"
        }(), "true true true far")
        check("⌥ is shown before it is pressed, and let go of after", {
            let k = S.beats(of: .twin).compactMap(\.key)
            return k == [.show, .down, .up, .hide]
        }(), true)
        check("and pressed on the picture when it is held", S.beats(of: .twin).first(where: \.option)?.key == .down, true)

        print("your turn")
        typealias P = DragTourPulse
        check("a wave is across, lit and out before the next",
              SendGlowMotion.wave + P.hold + P.fade < P.every, true)
        check("the first wave starts at once", P.wave(0).number, 0)
        check("and they are numbered", [P.every * 0.99, P.every * 1.01, P.every * 5.5].map { P.wave($0).number }, [0, 1, 5])
        check("the black is dark when a wave comes", P.flood(P.every) < 0.001, true)
        let halo = stride(from: 0, through: P.every, by: 1.0 / 60).map(P.halo)
        check("the light around it never goes out", halo.allSatisfy { $0 >= P.low - 0.001 && $0 <= 1.001 }, true)
        check("and comes to its most", (halo.max() ?? 0) > 0.99, true)
        check("with no jump from one frame to the next",
              zip(halo, halo.dropFirst()).allSatisfy { abs($0 - $1) < 0.08 } && abs(P.halo(P.every) - P.halo(0)) < 0.001, true)
        check("it comes on softly", [P.level(0, gone: nil), P.level(1, gone: nil)], [0.0, 1.0])
        check("and goes the same way", [P.level(1, gone: 0), P.level(1, gone: P.off)], [1.0, 0.0])

        print("two by the user's own hand")
        typealias D = IslandDisplays
        func left(_ mode: D.Mode, _ chosen: Set<String>, _ shown: Set<String>, _ keys: [String]) -> String {
            let c = D.with(shown, mode: mode, selection: chosen, keys: keys)
            return "\(c.mode) \(c.selection.sorted())"
        }
        check("every display stays every display", left(.all, [], ["a", "b"], ["a", "b"]), "all []")
        check("the main one alone becomes both", left(.main, [], ["a", "b"], ["a", "b"]), "all [\"a\", \"b\"]")
        check("two of three are two of three", left(.cursor, [], ["a", "b"], ["a", "b", "c"]), "custom [\"a\", \"b\"]")
        check("one that is unplugged is kept", left(.custom, ["a", "z"], ["a", "b"], ["a", "b", "c"]), "custom [\"a\", \"b\", \"z\"]")

        check("a long way takes longer", S.seconds(S.Beat(1, .far), distance: 5100), 3.0)
        check("a short one does not hurry", S.seconds(S.Beat(1, .far), distance: 100), 1.0)
        let a = CGPoint(x: 10, y: 20), b = CGPoint(x: 400, y: -90)
        check("the path starts where it is", S.path(from: a, to: b, arc: 20, at: 0), a)
        let end = S.path(from: a, to: b, arc: 20, at: 1)
        check("and ends where it goes", hypot(end.x - b.x, end.y - b.y) < 0.001, true)

        print(failures == 0 ? "\nAll drag tour checks passed." : "\n\(failures) failed.")
        exit(failures == 0 ? 0 : 1)
    }
}
