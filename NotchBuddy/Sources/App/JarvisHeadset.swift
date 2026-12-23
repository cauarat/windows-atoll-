import SwiftUI

/// The headset as one solid object.
///
/// Every point of it lives in the head's own space and is turned by the same
/// yaw and pitch as the eyes, then projected, so the band, the cups and the
/// microphone can never drift apart. What ends up round the back is drawn
/// before the body, and the body covers it.
///
/// On the main actor whole, as the engine that draws it is: with only some of
/// its methods there, Xcode 26 will not let `drawLayer`'s closure hold `self`.
@MainActor
struct JarvisHeadset {
    let yaw, pitch: CGFloat
    let R, rx, ry: CGFloat
    /// How far out the body reaches in a direction, in points.
    let outline: (CGFloat) -> CGFloat
    let light: Color
    let small: Bool
    let christmas: Bool
    let spin, beat: CGFloat

    private struct P3 { var x, y, z: CGFloat }

    // MARK: - Colours

    private struct Palette {
        let edge, band, pad, hi: Color
        let shell, cushion: [Color]
        let cap: Color
    }

    private static let gray = Palette(
        edge: Color(hex: "#565C67"), band: Color(hex: "#C6CBD4"), pad: Color(hex: "#828995"), hi: .white.opacity(0.75),
        shell: ["#F1F3F7", "#C3C8D1", "#8B919D"].map { Color(hex: $0) },
        cushion: ["#4A505B", "#23272E"].map { Color(hex: $0) }, cap: Color(hex: "#1B1E24"))
    private static let red = Palette(
        edge: Color(hex: "#7E1526"), band: Color(hex: "#FFFFFF"), pad: Color(hex: "#D9DEE6"), hi: .white.opacity(0.8),
        shell: ["#F0586B", "#D22F45", "#8F1B2D"].map { Color(hex: $0) },
        cushion: ["#FFFFFF", "#CBD5E2"].map { Color(hex: $0) }, cap: Color(hex: "#4F0D19"))
    private static let stripe = Color(hex: "#D22F45")

    private var palette: Palette { christmas ? Self.red : Self.gray }

    // MARK: - Space

    /// Head space (x right, y up, z towards you) to the screen, y down.
    private func turn(_ x: CGFloat, _ y: CGFloat, _ z: CGFloat) -> P3 {
        let cp = cos(pitch), sp = sin(pitch), cy = cos(yaw), sy = sin(yaw)
        let y1 = y * cp + z * sp, z1 = z * cp - y * sp
        return P3(x: x * cy + z1 * sy, y: -y1, z: z1 * cy - x * sy)
    }

    private static func smooth(_ t: CGFloat) -> CGFloat {
        let u = min(max(t, 0), 1)
        return u * u * (3 - 2 * u)
    }

    /// The body turns its face and not its outline. A part that goes just behind
    /// the edge is held against it, or the head would swallow half the headset.
    private func hug(_ p: P3, _ out: CGFloat) -> P3 {
        if p.z >= 0 { return p }
        let r = hypot(p.x, p.y), want = outline(atan2(p.y, p.x)) + out
        if r >= want || r < 1e-4 { return p }
        // Eased in with depth too: a part that only just turns away must not jump.
        let k = 1 + (want / r - 1) * Self.smooth((r / want - 0.5) / 0.4) * Self.smooth(-p.z / (R * 0.22))
        return P3(x: p.x * k, y: p.y * k, z: p.z)
    }

    private static func hull(_ all: [CGPoint]) -> [CGPoint] {
        let pts = all.sorted { $0.x != $1.x ? $0.x < $1.x : $0.y < $1.y }
        func half(_ list: [CGPoint]) -> [CGPoint] {
            var h: [CGPoint] = []
            for p in list {
                while h.count > 1 {
                    let a = h[h.count - 2], b = h[h.count - 1]
                    if (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x) > 0 { break }
                    h.removeLast()
                }
                h.append(p)
            }
            h.removeLast()
            return h
        }
        return half(pts) + half(pts.reversed())
    }

    private static func polygon(_ pts: [CGPoint]) -> Path {
        var p = Path()
        p.addLines(pts)
        p.closeSubpath()
        return p
    }

    private static func disc(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
    }

    // MARK: - Long parts: the band and the microphone's arm

    /// Takes the corners out of a run of points; its two ends stay put.
    private static func relax(_ pts: inout [P3], _ times: Int) {
        for _ in 0..<times {
            let was = pts
            for i in 1..<(pts.count - 1) {
                let a = was[i - 1], b = was[i], c = was[i + 1]
                pts[i] = P3(x: (a.x + 2 * b.x + c.x) / 4, y: (a.y + 2 * b.y + c.y) / 4, z: b.z)
            }
        }
    }

    /// The stretch of a part that faces you, as a shape to clip to.
    ///
    /// A long part is drawn whole behind the head and then whole again through
    /// this, so the place where it goes round has no end, no cap and no outline:
    /// there is no seam.
    private static func nearSide(_ pts: [P3], _ half: CGFloat) -> Path {
        var clip = Path()
        let last = pts.count - 1
        func cut(_ i: Int, _ j: Int) -> P3 {
            let a = pts[i], b = pts[j], t = a.z / (a.z - b.z)
            return P3(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t, z: 0)
        }
        func near(_ i: Int) -> Bool { pts[i].z >= -1e-6 }
        var run: [P3] = []
        // A real end keeps its round tip; a cut is square.
        var opens = false
        func flush(_ closes: Bool) {
            defer { run = [] }
            guard run.count > 1 else { return }
            var left: [CGPoint] = [], right: [CGPoint] = []
            for (i, p) in run.enumerated() {
                let a = run[max(0, i - 1)], b = run[min(run.count - 1, i + 1)]
                let length = hypot(b.x - a.x, b.y - a.y), d = length == 0 ? 1 : length
                let tx = (b.x - a.x) / d, ty = (b.y - a.y) / d
                let e = i == 0 && opens ? -half : i == run.count - 1 && closes ? half : 0
                left.append(CGPoint(x: p.x + tx * e - ty * half, y: p.y + ty * e + tx * half))
                right.append(CGPoint(x: p.x + tx * e + ty * half, y: p.y + ty * e - tx * half))
            }
            clip.addPath(polygon(left + right.reversed()))
        }
        for i in 0...last {
            let was = i > 0 && near(i - 1)
            if near(i) {
                if run.isEmpty { opens = i == 0 }
                if i > 0 && !was { run.append(cut(i - 1, i)) }
                run.append(pts[i])
            } else if was {
                run.append(cut(i - 1, i))
                flush(false)
            }
        }
        flush(true)
        return clip
    }

    private static func trace(_ pts: [P3], _ from: Int, _ to: Int, _ dy: CGFloat = 0) -> Path {
        var p = Path()
        p.addLines(pts[from...to].map { CGPoint(x: $0.x, y: $0.y + dy) })
        return p
    }

    private static func round(_ width: CGFloat) -> StrokeStyle {
        StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
    }

    // MARK: - The band

    func drawBand(_ context: GraphicsContext, front: Bool) {
        let n = 72, w = R * 0.1 * (small ? 1.5 : 1), off = w * 0.5
        var pts = (0...n).map { i -> P3 in
            let a = CGFloat.pi * CGFloat(i) / CGFloat(n), ca = cos(a), sa = sin(a)
            let r = outline(-a) + off + R * 0.035 * sa
            return hug(turn(ca * r, sa * r, 0), off)
        }
        Self.relax(&pts, 6)
        guard front else { return strokeBand(context, pts, w) }
        // In one layer: stroke by stroke, the soft edge of the clip would let the
        // outline show through as a hairline across the band.
        var near = context
        near.clip(to: Self.nearSide(pts, w * 2))
        near.drawLayer { strokeBand($0, pts, w) }
    }

    private func strokeBand(_ ctx: GraphicsContext, _ pts: [P3], _ w: CGFloat) {
        let n = pts.count - 1, c = palette
        func stroke(_ from: Int, _ to: Int, _ dy: CGFloat, _ color: Color, _ width: CGFloat) {
            ctx.stroke(Self.trace(pts, from, to, dy), with: .color(color), style: Self.round(width))
        }
        /// Candy cane, the same on both sides of the middle.
        func stripes(_ from: Int, _ to: Int, _ dy: CGFloat, _ width: CGFloat) {
            for i in stride(from: 2, to: n, by: 8) {
                let a = max(i, from), b = min(i + 4, to)
                guard b > a else { continue }
                ctx.stroke(Self.trace(pts, a, b, dy), with: .color(Self.stripe),
                           style: StrokeStyle(lineWidth: width, lineCap: .butt, lineJoin: .round))
            }
        }

        if small {
            stroke(0, n, 0, c.band, max(w, 1.1))
            if christmas { stripes(0, n, 0, max(w, 1.1)) }
            return
        }
        let a0 = Int((CGFloat(n) * 0.2).rounded()), a1 = n - a0
        stroke(0, n, 0, c.edge, w)
        stroke(0, n, 0, c.band, w * 0.72)
        if christmas { stripes(0, a0, 0, w * 0.74); stripes(a1, n, 0, w * 0.74) }
        // The padded crown: a thicker shell with its cushion underneath.
        stroke(a0, a1, 0, c.edge, w * 1.62)
        stroke(a0, a1, w * 0.16, c.pad, w * 1.2)
        stroke(a0, a1, -w * 0.14, c.band, w * 1.02)
        if christmas { stripes(a0, a1, -w * 0.14, w * 1.04) }
        stroke(a0 + 3, a1 - 3, -w * 0.38, c.hi, w * 0.2)
    }

    // MARK: - The cups

    /// Outward distance and radius along the cup's axis, in R: it is a lathe.
    private static let cushion: [(CGFloat, CGFloat)] = [(-0.02, 0.27), (0.03, 0.315), (0.09, 0.32), (0.125, 0.285)]
    private static let shell: [(CGFloat, CGFloat)] = [(0.12, 0.285), (0.15, 0.3), (0.21, 0.297), (0.245, 0.282), (0.258, 0.262)]
    /// The radar's glass: where it sits on the axis and how wide it is.
    private static let glass: CGFloat = 0.26, wide: CGFloat = 0.25
    /// Both cups lean a little to the front, so the radar shows even face to face.
    private static let toe: CGFloat = 0.34
    private static let rim = 32, tall: CGFloat = 1.12

    private var big: CGFloat { small ? 1.18 : 1 }

    /// Where a cup sits, and its rings on the screen.
    @MainActor private struct Cup {
        let near: Bool
        let cy: CGFloat
        /// How much of the outer face shows: 1 is square on.
        let facing: CGFloat
        /// A point at distance d along the axis, r from it, t round it from the
        /// top towards the face.
        let at: (_ d: CGFloat, _ r: CGFloat, _ t: CGFloat) -> CGPoint

        func ring(_ d: CGFloat, _ r: CGFloat) -> [CGPoint] {
            (0..<JarvisHeadset.rim).map { at(d, r, CGFloat($0) / CGFloat(JarvisHeadset.rim) * .pi * 2) }
        }
    }

    private func cup(_ side: CGFloat) -> Cup {
        let edge = outline(side > 0 ? 0 : .pi)
        let mid = turn(side * edge, 0, 0)
        let free = turn(side * (edge + R * 0.13), 0, 0), held = hug(free, R * 0.13)
        let dx = held.x - free.x, dy = held.y - free.y
        let ct = cos(Self.toe), st = sin(Self.toe), R = R, big = big
        return Cup(near: mid.z >= -1e-6, cy: mid.y + dy,
                   facing: st * cos(yaw) - side * ct * sin(yaw)) { d, r, t in
            let z = sin(t) * r * R * big
            let p = turn(side * (edge + d * R * ct - z * st), cos(t) * r * R * Self.tall * big, z * ct + d * R * st)
            return CGPoint(x: p.x + dx, y: p.y + dy)
        }
    }

    func drawCup(_ ctx: GraphicsContext, side: CGFloat, front: Bool) {
        let cup = cup(side), c = palette
        guard cup.near == front else { return }

        /// One lathe part, seen from outside: every slice joined to the next.
        func part(_ profile: [(CGFloat, CGFloat)]) -> Path {
            var p = Path()
            for i in 1..<profile.count {
                p.addPath(Self.polygon(Self.hull(cup.ring(profile[i - 1].0, profile[i - 1].1)
                                                 + cup.ring(profile[i].0, profile[i].1))))
            }
            return p
        }
        let h = R * 0.32 * Self.tall * big
        func down(_ colors: [Color]) -> GraphicsContext.Shading {
            .linearGradient(Gradient(colors: colors), startPoint: CGPoint(x: 0, y: cup.cy - h),
                            endPoint: CGPoint(x: 0, y: cup.cy + h))
        }
        func drawCushion() {
            if christmas && !small {
                // Fleece: a ring of tufts round the cushion.
                for (i, p) in cup.ring(0.055, 0.285).enumerated() where i % 2 == 0 {
                    ctx.fill(Self.disc(p.x, p.y, R * 0.075), with: down(c.cushion))
                }
            }
            ctx.fill(part(Self.cushion), with: down(c.cushion))
        }
        func drawShell() {
            let body = part(Self.shell)
            ctx.stroke(body, with: .color(c.edge), style: StrokeStyle(lineWidth: max(R * 0.022, 0.4), lineJoin: .round))
            ctx.fill(body, with: down(c.shell))
        }
        if cup.facing >= 0 { drawCushion(); drawShell() } else { drawShell(); drawCushion() }

        // A soft light on the shell's edge, under the glass.
        if front && !small {
            let a = cup.ring(0.2, 0.292)
            var p = Path()
            p.addLines((Array(a.suffix(4)) + a.prefix(5)).map { CGPoint(x: $0.x, y: $0.y + R * 0.035) })
            ctx.stroke(p, with: .color(.white.opacity(0.55)), style: Self.round(R * 0.026))
        }
        if cup.facing > 0.02 { drawRadar(ctx, side: side, cup: cup, cap: c.cap) }
    }

    /// Jarvis's own reactor, from his site, on the glass of the cup.
    ///
    /// The disc is flat, so one transform puts it in perspective and what
    /// follows is the site's drawing: 1 is the radius, x to the right, y down.
    private func drawRadar(_ context: GraphicsContext, side: CGFloat, cup: Cup, cap: Color) {
        let o = cup.at(Self.glass, 0, 0), up = cup.at(Self.glass, Self.wide, 0)
        let fw = cup.at(Self.glass, Self.wide, .pi / 2)
        // Seen from outside, the face is to the right of the left cup and to the
        // left of the right one.
        let k = -side, px = 1 / (R * Self.wide)
        var ctx = context
        ctx.concatenate(CGAffineTransform(a: (fw.x - o.x) * k, b: (fw.y - o.y) * k,
                                          c: o.x - up.x, d: o.y - up.y, tx: o.x, ty: o.y))
        func disc(_ r: CGFloat, _ shading: GraphicsContext.Shading) { ctx.fill(Self.disc(0, 0, r), with: shading) }
        func circle(_ r: CGFloat, _ color: Color, _ w: CGFloat) {
            ctx.stroke(Self.disc(0, 0, r), with: .color(color), lineWidth: w)
        }
        disc(1, .color(cap))
        disc(0.95, .color(Color(hex: "#07090D")))

        if !small {
            let n = R > 45 ? 48 : 24
            var ticks = Path()
            for i in 0..<n {
                let a = CGFloat(i) / CGFloat(n) * .pi * 2, r: CGFloat = i % (n / 8) == 0 ? 0.76 : 0.82
                ticks.move(to: CGPoint(x: cos(a) * r, y: sin(a) * r))
                ticks.addLine(to: CGPoint(x: cos(a) * 0.91, y: sin(a) * 0.91))
            }
            ctx.stroke(ticks, with: .color(.white.opacity(0.34)), lineWidth: max(0.022, px * 0.45))
            circle(0.68, .white.opacity(0.15), max(0.02, px * 0.4))
            circle(0.54, .white.opacity(0.12), max(0.02, px * 0.4))
        }

        // The sweep: bright at its head, gone at its tail.
        let from: CGFloat = -0.62, to: CGFloat = 0.72
        let steps = small ? 5 : 14, w: CGFloat = small ? 0.4 : 0.13, r: CGFloat = small ? 0.66 : 0.87
        for i in 0..<steps {
            let a = spin + from + (to - from) * CGFloat(i) / CGFloat(steps)
            let b = spin + from + (to - from) * CGFloat(i + 1) / CGFloat(steps) + (i < steps - 1 ? 0.015 : 0)
            var arc = Path()
            arc.addArc(center: .zero, radius: r, startAngle: .radians(a), endAngle: .radians(b), clockwise: false)
            ctx.stroke(arc, with: .color(light.opacity(pow(Double(i + 1) / Double(steps), 0.8))), lineWidth: w)
        }
        let head = spin + to
        ctx.fill(Self.disc(cos(head) * r, sin(head) * r, w / 2), with: .color(light))

        if small {
            disc(0.26, .color(light.opacity(0.9)))
        } else {
            let g = 0.6 * beat
            disc(g, .radialGradient(Gradient(stops: [.init(color: light.opacity(0.5), location: 0),
                                                     .init(color: light.opacity(0.22), location: 0.55),
                                                     .init(color: light.opacity(0), location: 1)]),
                                    center: .zero, startRadius: 0, endRadius: g))
            circle(0.37 * beat, light.opacity(0.95), 0.085)
            disc(0.11, .color(light))
        }
    }

    // MARK: - The microphone

    func drawMic(_ ctx: GraphicsContext, front: Bool) {
        let m = 22, k: CGFloat = small ? 1.5 : 1
        var pts = (0...m).map { i -> P3 in
            let t = CGFloat(i) / CGFloat(m)
            let az = (-90 + 58 * pow(t, 1.15)) * .pi / 180
            let el = (-12 - 27 * Self.smooth(t * 1.05)) * .pi / 180, r = 1.13 - 0.06 * t
            return hug(turn(sin(az) * cos(el) * rx * r, sin(el) * ry * r, cos(az) * cos(el) * rx * r), R * 0.05)
        }
        Self.relax(&pts, 4)
        let boom = Self.trace(pts, 0, m)

        func arm(_ base: GraphicsContext) {
            func strokes(_ c: GraphicsContext) {
                c.stroke(boom, with: .color(christmas ? Self.red.edge : Color(hex: "#4A505B")), style: Self.round(R * 0.075 * k))
                c.stroke(boom, with: .color(Color(hex: "#D5D9E0")), style: Self.round(R * 0.047 * k))
            }
            guard front else { return strokes(base) }
            var near = base
            near.clip(to: Self.nearSide(pts, R * 0.12 * k))
            near.drawLayer { strokes($0) }
        }

        if front {
            // On the face, with its shadow; past the face, only where the cup is not.
            let face = Self.polygon((0..<72).map {
                let a = CGFloat($0) / 72 * .pi * 2, r = outline(a)
                return CGPoint(x: cos(a) * r, y: sin(a) * r)
            })
            let cup = cup(-1)
            var onFace = ctx
            if !cup.near {
                var hole = Path(CGRect(x: -R * 4, y: -R * 4, width: R * 8, height: R * 8))
                hole.addPath(Self.polygon(Self.hull(cup.ring(0.03, 0.32) + cup.ring(0.12, 0.3) + cup.ring(0.258, 0.262))))
                var past = ctx
                past.clip(to: hole, style: FillStyle(eoFill: true))
                arm(past)
                onFace.clip(to: face)
            }
            if !small {
                var shade = onFace
                shade.clip(to: face)
                // Turned right away, the arm behind him casts nothing on his face.
                shade.clip(to: Self.nearSide(pts, R * 0.12))
                shade.stroke(Self.trace(pts, 0, m, R * 0.045), with: .color(.black.opacity(0.2)), style: Self.round(R * 0.075))
            }
            arm(onFace)
        } else {
            arm(ctx)
        }

        let tip = pts[m], prev = pts[m - 3]
        guard (tip.z >= -1e-6) == front else { return }
        var c = ctx
        c.translateBy(x: tip.x, y: tip.y)
        c.rotate(by: .radians(atan2(tip.y - prev.y, tip.x - prev.x)))
        let reach = hypot(tip.x - prev.x, tip.y - prev.y) / (R * 0.12)
        let length = R * 0.2 * k * max(0.55, min(1, reach)), h = R * 0.145 * k
        let foam = Path(roundedRect: CGRect(x: -length * 0.35, y: -h / 2, width: length, height: h),
                        cornerRadius: min(h, length) / 2, style: .circular)
        c.fill(foam, with: .color(christmas ? Self.stripe : Color(hex: "#1B1E24")))
        if !small { c.stroke(foam, with: .color(.white.opacity(0.35)), lineWidth: max(R * 0.018, 0.4)) }
        c.fill(Self.disc(length * 0.3, 0, h * 0.24), with: .color(light))
    }
}

// MARK: - Jarvis on the engine

/// Everything of his the engine does not already know how to draw, called from
/// its `draw` at the three depths it has: behind the body, under a hat, and in
/// front of all of it.
extension BotEngine {
    /// Dress as Jarvis. Cheap enough to be pushed every frame.
    func wear(_ look: JarvisLook) {
        guard jarvis != look else { return }
        jarvis = look
        // In sRGB, unlike `cgColorFromHex`, whose generic RGB shows his gray
        // lighter than the one that was approved.
        bodyColor = NSColor(Color(hex: look.tone)).usingColorSpace(.sRGB)?.cgColor
        character = look.character
    }

    /// Move his radar by one frame.
    func turnRadar(_ dt: Double) {
        switch state {
        case .working, .thinking, .searching: jarvisRadar.advance(dt, .working)
        case .sleeping:                       jarvisRadar.advance(dt, .sleeping)
        default:                              jarvisRadar.advance(dt, .resting)
        }
    }

    /// A mailbox wears nothing.
    private var jarvisFade: CGFloat { min(max(1 - morph * 1.6, 0), 1) }

    private func withHeadset(_ look: JarvisLook, _ ctx: GraphicsContext, R: CGFloat, rx: CGFloat, ry: CGFloat,
                             _ draw: (JarvisHeadset, GraphicsContext) -> Void) {
        let fade = jarvisFade
        guard look.wearsHeadset, fade > 0.02 else { return }
        let g = shapeGeometry, n: CGFloat = 2.7
        let headset = JarvisHeadset(
            yaw: yaw, pitch: pitch + roll, R: R, rx: rx, ry: ry,
            outline: { a in
                if let g { return BotEngine.anchorRadius(a, g) * (rx / g.rxK) }
                return pow(pow(abs(cos(a)) / rx, n) + pow(abs(sin(a)) / ry, n), -1 / n)
            },
            light: Color(hex: look.light), small: accessoryDetail(R) == .silhouette,
            christmas: look.head == "headsetXmas",
            spin: CGFloat(jarvisRadar.spin), beat: CGFloat(jarvisRadar.beat))
        var c = ctx
        c.opacity *= Double(fade)
        draw(headset, c)
    }

    func drawJarvisBehind(_ look: JarvisLook, ctx: GraphicsContext, R: CGFloat, rx: CGFloat, ry: CGFloat) {
        withHeadset(look, ctx, R: R, rx: rx, ry: ry) { headset, c in
            headset.drawBand(c, front: false)
            headset.drawMic(c, front: false)
            headset.drawCup(c, side: -1, front: false)
            headset.drawCup(c, side: 1, front: false)
        }
    }

    /// Under a hat goes the band alone; the cups and the microphone stay out.
    func drawJarvisUnderHat(_ look: JarvisLook, ctx: GraphicsContext, R: CGFloat, rx: CGFloat, ry: CGFloat) {
        withHeadset(look, ctx, R: R, rx: rx, ry: ry) { headset, c in headset.drawBand(c, front: true) }
    }

    func drawJarvisFront(_ look: JarvisLook, ctx: GraphicsContext, R: CGFloat, rx: CGFloat, ry: CGFloat) {
        guard jarvisFade > 0.02 else { return }
        if !look.chest.isEmpty { drawJarvisChest(look, ctx: ctx, R: R, rx: rx, ry: ry) }
        if look.eyes == "monocle" && look.festiveEyes.isEmpty { drawJarvisMonocle(ctx: ctx, R: R, rx: rx, ry: ry) }
        withHeadset(look, ctx, R: R, rx: rx, ry: ry) { headset, c in
            headset.drawMic(c, front: true)
            headset.drawCup(c, side: -1, front: true)
            headset.drawCup(c, side: 1, front: true)
        }
    }

    /// The screen is the visor grown to a whole face plate. Returns it, for the
    /// eyes to be clipped to, like any other lens.
    func drawJarvisScreen(ctx: GraphicsContext, from a: EyeSlot, to b: EyeSlot, R: CGFloat, rx: CGFloat) -> Path {
        let span = hypot(b.x - a.x, b.y - a.y), k: CGFloat = isMini ? 1.15 : 1
        let w = min(span + R * 0.78 * k, rx * 1.7), h = R * 0.74 * k * a.fy
        let plate = Path(roundedRect: CGRect(x: -w / 2, y: -h / 2, width: w, height: h),
                         cornerRadius: h * 0.42, style: .circular)
            .applying(CGAffineTransform(translationX: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
                .rotated(by: atan2(b.y - a.y, b.x - a.x)))
        ctx.fill(plate, with: .color(Color(hex: "#0E1116")))
        ctx.stroke(plate, with: .color(.white.opacity(0.2)), lineWidth: max(R * 0.025, 0.6))
        return plate
    }

    private func drawJarvisMonocle(ctx: GraphicsContext, R: CGFloat, rx: CGFloat, ry: CGFloat) {
        guard let s = eyeSlot(sd: 1, rx: rx, ry: ry, R: R) else { return }
        let r = R * (isMini ? 0.34 : 0.27), gold = Color(hex: "#E3B85A")
        var c = ctx
        c.translateBy(x: s.x, y: s.y)
        c.scaleBy(x: s.fx, y: s.fy)
        c.opacity = Double(jarvisFade)
        if accessoryDetail(R) != .silhouette {
            var cord = Path()
            cord.move(to: CGPoint(x: r * 0.75, y: r * 0.66))
            cord.addQuadCurve(to: CGPoint(x: r * 0.95, y: r * 2.35), control: CGPoint(x: r * 1.35, y: r * 1.5))
            c.stroke(cord, with: .color(gold), style: StrokeStyle(lineWidth: max(R * 0.03, 0.7), lineCap: .round))
        }
        let rim = Path(ellipseIn: CGRect(x: -r, y: -r, width: r * 2, height: r * 2))
        c.fill(rim, with: .color(.white.opacity(0.13)))
        c.stroke(rim, with: .color(gold), lineWidth: max(R * 0.065, 1))
        var shine = Path()
        shine.addArc(center: .zero, radius: r * 0.7, startAngle: .radians(.pi * 1.1), endAngle: .radians(.pi * 1.4), clockwise: false)
        c.stroke(shine, with: .color(.white.opacity(0.6)), style: StrokeStyle(lineWidth: max(R * 0.03, 0.6), lineCap: .round))
    }

    private func drawJarvisChest(_ look: JarvisLook, ctx: GraphicsContext, R: CGFloat, rx: CGFloat, ry: CGFloat) {
        guard let (placed, alpha) = anchored(ctx, a0: 0, e0: look.chest == "tie" ? -1.0 : -0.78, rx: rx, ry: ry,
                                             cullAt: -0.05, fade: jarvisFade, lift: 0) else { return }
        var c = placed
        c.opacity = Double(alpha)
        let light = Color(hex: look.light), tiny = accessoryDetail(R) == .silhouette
        let k: CGFloat = tiny ? 1.25 : 1
        func disc(_ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: -r, y: -r, width: r * 2, height: r * 2)) }
        func box(_ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> Path {
            Path(roundedRect: CGRect(x: -w / 2, y: -h / 2, width: w, height: h), cornerRadius: r, style: .circular)
        }

        switch look.chest {
        case "tie":
            let edge = GraphicsContext.Shading.color(.white.opacity(0.28)), line = max(R * 0.02, 0.5)
            for sd in [CGFloat(-1), 1] {
                var wing = Path()
                wing.move(to: CGPoint(x: 0, y: -R * 0.05 * k))
                wing.addQuadCurve(to: CGPoint(x: sd * R * 0.37 * k, y: -R * 0.17 * k), control: CGPoint(x: sd * R * 0.2, y: -R * 0.2 * k))
                wing.addQuadCurve(to: CGPoint(x: sd * R * 0.37 * k, y: R * 0.17 * k), control: CGPoint(x: sd * R * 0.43 * k, y: 0))
                wing.addQuadCurve(to: CGPoint(x: 0, y: R * 0.05 * k), control: CGPoint(x: sd * R * 0.2, y: R * 0.2 * k))
                wing.closeSubpath()
                c.fill(wing, with: .color(Color(hex: "#1B1E24")))
                c.stroke(wing, with: edge, lineWidth: line)
            }
            let knot = box(R * 0.15, R * 0.19, R * 0.05)
            c.fill(knot, with: .color(Color(hex: "#3B404A")))
            c.stroke(knot, with: edge, lineWidth: line)

        case "core":
            let r = R * 0.15 * k
            let beat = festiveStill ? 1 : 0.75 + 0.25 * sin(CACurrentMediaTime() / 0.7)
            var glow = c
            glow.opacity = Double(alpha) * beat
            glow.fill(disc(r * 2.4), with: .radialGradient(Gradient(colors: [light.opacity(0.6), light.opacity(0)]),
                                                           center: .zero, startRadius: r * 0.4, endRadius: r * 2.4))
            c.fill(disc(r * 1.18), with: .color(Color(hex: "#14171C")))
            c.stroke(disc(r * 0.86), with: .color(light), lineWidth: max(r * 0.28, 0.8))
            glow.fill(disc(r * 0.42), with: .color(light))

        case "badge":
            let card = box(R * 0.34 * k, R * 0.3 * k, R * 0.08)
            c.fill(card, with: .color(Color(hex: "#14171C")))
            c.stroke(card, with: .color(light), lineWidth: max(R * 0.028, 0.6))
            guard !tiny else { return }
            var j = Path()
            j.move(to: CGPoint(x: -R * 0.03, y: -R * 0.075))
            j.addLine(to: CGPoint(x: R * 0.045, y: -R * 0.075))
            j.addLine(to: CGPoint(x: R * 0.045, y: R * 0.025))
            j.addQuadCurve(to: CGPoint(x: -R * 0.01, y: R * 0.08), control: CGPoint(x: R * 0.045, y: R * 0.08))
            j.addQuadCurve(to: CGPoint(x: -R * 0.055, y: R * 0.035), control: CGPoint(x: -R * 0.05, y: R * 0.08))
            c.stroke(j, with: .color(light), style: StrokeStyle(lineWidth: max(R * 0.05, 0.9), lineCap: .round, lineJoin: .round))

        default:
            break
        }
    }
}
