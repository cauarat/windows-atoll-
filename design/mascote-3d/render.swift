// The mascot in 3D, one photograph per material.
//
//   swiftc -O render.swift -o /tmp/mascote3d
//   /tmp/mascote3d --style fur --w 1920 --h 1080 --spp 256 --out fur.png
//
// The silhouette is the one the app draws (BotEngine.mochiPath): a superellipse
// of exponent 2.7, 1.14 R wide and 0.88 R tall, eyes at MochiConst.eyeSp/eyeP,
// hands where drawHandsBehind rests them. Only the depth and the material are new.

import Foundation
import Metal
import simd
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

typealias V3 = SIMD3<Float>
typealias V4 = SIMD4<Float>

// MARK: - Arguments

var args: [String: String] = [:]
do { var i = 1; let a = CommandLine.arguments
    while i < a.count { let k = String(a[i].dropFirst(2)); if i + 1 < a.count, !a[i + 1].hasPrefix("--") { args[k] = a[i + 1]; i += 2 } else { args[k] = "1"; i += 1 } } }
func num(_ k: String, _ d: Float) -> Float { args[k].flatMap(Float.init) ?? d }
let styleNames = ["fur", "velvet", "felt", "skin", "mochi", "clay"]
let styleName = args["style"] ?? "fur"
guard let style = styleNames.firstIndex(of: styleName) else { print("style?", styleNames); exit(1) }
let W = Int(num("w", 960)), H = Int(num("h", 540)), spp = Int(num("spp", 64))
let cut = args["cutout"] != nil, macro = args["macro"] != nil
let out = args["out"] ?? "out.png"
let density = num("density", 1)
let started = Date()
func log(_ s: String) { FileHandle.standardError.write(String(format: "[%5.1fs] %@\n", Date().timeIntervalSince(started), s).data(using: .utf8)!) }

// MARK: - Small maths

func hash(_ x: Int32, _ y: Int32, _ z: Int32) -> Float {
    var v = UInt32(bitPattern: x) &* 73856093 ^ UInt32(bitPattern: y) &* 19349663 ^ UInt32(bitPattern: z) &* 83492791
    v = v &* 747796405 &+ 2891336453; let w = ((v >> ((v >> 28) + 4)) ^ v) &* 277803737; return Float(((w >> 22) ^ w) >> 8) * 5.9604645e-8
}
func noise(_ p: V3) -> Float {
    let f0 = p.rounded(.down); let i = SIMD3<Int32>(f0); var f = p - f0; f = f * f * f * (f * (f * 6 - 15) + 10)
    func l(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }
    func c(_ a: Int32, _ b: Int32, _ d: Int32) -> Float { hash(i.x &+ a, i.y &+ b, i.z &+ d) }
    return l(l(l(c(0,0,0), c(1,0,0), f.x), l(c(0,1,0), c(1,1,0), f.x), f.y), l(l(c(0,0,1), c(1,0,1), f.x), l(c(0,1,1), c(1,1,1), f.x), f.y), f.z) * 2 - 1
}
func fbm(_ p: V3, _ o: Int) -> Float { var q = p, a: Float = 0.5, s: Float = 0; for _ in 0..<o { s += a * noise(q); q = q * 2.03 + 17.1; a *= 0.5 }; return s }
func noise3(_ p: V3) -> V3 { V3(noise(p), noise(p + V3(31.7, 5.1, 9.2)), noise(p + V3(7.9, 47.3, 21.4))) }
func ss(_ a: Float, _ b: Float, _ x: Float) -> Float { let t = min(max((x - a) / (b - a), 0), 1); return t * t * (3 - 2 * t) }
func lin(_ h: UInt32) -> V3 { func c(_ v: UInt32) -> Float { let x = Float(v & 255) / 255; return x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }; return V3(c(h >> 16), c(h >> 8), c(h)) }
struct Rng { var s: UInt32; init(_ i: Int, _ k: UInt32) { s = UInt32(truncatingIfNeeded: i) &* 0x9E3779B9 ^ k &* 0x85EBCA6B; _ = next(); _ = next() }
    mutating func next() -> Float { s = s &* 747796405 &+ 2891336453; let w = ((s >> ((s >> 28) + 4)) ^ s) &* 277803737; return Float(((w >> 22) ^ w) >> 8) * 5.9604645e-8 }
    mutating func sym() -> Float { next() * 2 - 1 }
    mutating func gauss() -> Float { sqrt(-2 * Foundation.log(max(next(), 1e-6))) * cos(2 * .pi * next()) }
    mutating func ball() -> V3 { while true { let v = V3(sym(), sym(), sym()); if simd_length_squared(v) < 1 { return v } } } }
func parallel(_ n: Int, _ chunk: Int, _ f: @escaping (Range<Int>) -> Void) { let k = (n + chunk - 1) / chunk; DispatchQueue.concurrentPerform(iterations: k) { i in f(i * chunk ..< min(n, (i + 1) * chunk)) } }

// MARK: - The creature

struct Style { var fur: Float; var gap: Float; var eyeOut: Float; var sag: Float; var lump: Float }
//                         fibre length   lift off table  eye set    slump    unevenness
let looks: [Style] = [Style(fur: 0.300, gap: 0.040, eyeOut: 0.66, sag: 0.05, lump: 0.006),
                      Style(fur: 0.092, gap: 0.014, eyeOut: 0.50, sag: 0.05, lump: 0.006),
                      Style(fur: 0.050, gap: 0.010, eyeOut: 0.46, sag: 0.05, lump: 0.020),
                      Style(fur: 0.040, gap: 0.000, eyeOut: 0.40, sag: 0.06, lump: 0.010),
                      Style(fur: 0,     gap: 0.000, eyeOut: 0.38, sag: 0.10, lump: 0.020),
                      Style(fur: 0,     gap: 0.000, eyeOut: 0.44, sag: 0.05, lump: 0.016)]
let look = looks[style]
let shrink: Float = style == 0 ? look.fur * 0.52 : (style <= 2 ? look.fur * 0.75 : 0)
let radii = V3(1.14, 0.88, 0.94) - shrink
let expo: Float = 2.7
let eyeR: Float = 0.182

func superPoint(_ d: V3) -> V3 { let q = abs(d / radii); return d * pow(pow(q.x, expo) + pow(q.y, expo) + pow(q.z, expo), -1 / expo) }
func eyeSpot(_ s: Float) -> V3 { // where MochiConst puts an eye, on this body's surface
    let x = s * sin(0.37 as Float) * 1.14 * 1.03, y: Float = -0.105
    let k = 1 - pow(abs(x) / radii.x, expo) - pow(abs(y) / radii.y, expo); return V3(x, y, radii.z * pow(max(k, 0), 1 / expo))
}
let spotL = eyeSpot(-1), spotR = eyeSpot(1)
let cheekL = V3(-0.665, -0.27, 0.78), cheekR = V3(0.665, -0.27, 0.78)

struct Dent { var c: V4; var n: V4; var u: V4 }
var dents: [Dent] = []

func bodyPoint(_ d: V3) -> V3 {
    var p = superPoint(d); let n0 = normalize(p / (radii * radii))
    p += n0 * look.lump * fbm(p * 2.1 + 3, 3) * 2
    let s = ss(0.15, -0.85, p.y); p.x *= 1 + look.sag * s; p.z *= 1 + look.sag * s
    for (spot, side) in [(spotL, Float(-1)), (spotR, Float(1))] {
        let q = p - spot; let r = length(V3(q.x, q.y * 0.94, q.z)) / eyeR
        if style >= 3 && r < 3 {
            let lid = exp(-pow((r - 0.98) / (r > 0.98 ? (style == 3 ? 0.62 : 0.34) : 0.22), 2)); let up = 0.62 + 0.38 * ss(-0.6, 0.8, q.y / eyeR)
            let k: Float = style == 3 ? 0.044 : (style == 5 ? 0.026 : 0.018)
            p += n0 * (k * lid * up - (style == 3 ? 0.05 : 0.035) * exp(-pow(r / 0.72, 4)))
            if style == 3 { let crease = exp(-pow((r - 1.34) / 0.075, 2)) * ss(0.1, 0.7, q.y / eyeR); p -= n0 * 0.013 * crease; let bag = exp(-pow((r - 1.40) / 0.09, 2)) * ss(-0.2, -0.8, q.y / eyeR); p -= n0 * 0.007 * bag }
        }
        _ = side
    }
    if style == 3 || style == 4 { for c in [cheekL, cheekR] { let q = p - c; p += n0 * 0.035 * exp(-length_squared(q) / 0.05) } }
    if style == 5 { for k in dents { let q = p - V3(k.c.x, k.c.y, k.c.z); let r = length(q) / k.c.w; if r < 1.5 { p -= n0 * (0.012 * exp(-r * r * 2.2) - 0.003 * exp(-pow((r - 1.05) / 0.25, 2))) * k.n.w } } }
    return p
}
let handR = V3(0.262, 0.222, 0.25) - shrink * 0.85
func handCentre(_ s: Float) -> V3 { V3(s * 1.115, -radii.y - look.gap + handR.y + look.gap + 0.004, 0.36) }
func handPoint(_ s: Float, _ d: V3) -> V3 {
    let q = abs(d / handR); var p = d * pow(pow(q.x, 2.25) + pow(q.y, 2.25) + pow(q.z, 2.25), -1 / 2.25); let n0 = normalize(p / (handR * handR))
    p += n0 * look.lump * 0.7 * noise(p * 5 + s * 9)
    if style == 5 { p -= n0 * 0.008 * exp(-length_squared(p - V3(0.03 * s, 0.17, 0.13)) / 0.010) }
    return p + handCentre(s)
}
let part: [(V3) -> V3] = [bodyPoint, { handPoint(-1, $0) }, { handPoint(1, $0) }]
func frame(_ n: V3) -> (V3, V3) { let s: Float = n.z >= 0 ? 1 : -1; let a = -1 / (s + n.z), c = n.x * n.y * a; return (V3(1 + s * n.x * n.x * a, s * c, -s * n.x), V3(c, s + n.y * n.y * a, -n.y)) }
func surface(_ k: Int, _ d: V3) -> (V3, V3) {
    let (t, b) = frame(d); let e: Float = 0.0025; let f = part[k]
    let n = normalize(cross(f(normalize(d + t * e)) - f(normalize(d - t * e)), f(normalize(d + b * e)) - f(normalize(d - b * e)))); return (f(d), dot(n, d) < 0 ? -n : n)
}

struct Mesh { var v: [V3] = [], n: [V3] = [], i: [UInt32] = [] }
func cubeDir(_ face: Int, _ a: Float, _ b: Float) -> V3 {
    let x = tan(a * .pi / 4), y = tan(b * .pi / 4)
    switch face { case 0: return normalize(V3(1, y, -x)); case 1: return normalize(V3(-1, y, x)); case 2: return normalize(V3(x, 1, -y)); case 3: return normalize(V3(x, -1, y)); case 4: return normalize(V3(x, y, 1)); default: return normalize(V3(-x, y, -1)) }
}
func append(_ m: inout Mesh, _ res: Int, _ f: @escaping (V3) -> (V3, V3)) {
    let base = UInt32(m.v.count), R = res + 1, cnt = 6 * R * R
    var v = [V3](repeating: .zero, count: cnt), n = v
    v.withUnsafeMutableBufferPointer { vp in n.withUnsafeMutableBufferPointer { np in
        nonisolated(unsafe) let vq = vp.baseAddress!, nq = np.baseAddress!
        parallel(cnt, 4096) { r in for k in r { let face = k / (R * R), q = k % (R * R); let d = cubeDir(face, Float(q % R) / Float(res) * 2 - 1, Float(q / R) / Float(res) * 2 - 1); let (p, nn) = f(d); vq[k] = p; nq[k] = nn } }
    } }
    m.v += v; m.n += n; m.i.reserveCapacity(m.i.count + 6 * res * res * 6)
    for face in 0..<6 { for y in 0..<res { for x in 0..<res { let a = base + UInt32(face * R * R + y * R + x), b = a + 1, c = a + UInt32(R), d = c + 1; m.i += [a, b, d, a, d, c] } } }
}

// Fingerprints: where a hand would have held the clay, away from the face.
if style == 5 {
    var r = Rng(7, 99); let dirs: [V3] = [V3(0.75, 0.55, 0.62), V3(-0.62, 0.62, 0.6), V3(-0.95, 0.12, 0.42), V3(0.98, -0.02, 0.40), V3(0.12, 0.80, 0.62), V3(0.30, 0.42, 0.95), V3(-0.62, -0.66, 0.60),
                                          V3(0.40, 0.66, 0.70), V3(-0.25, 0.95, 0.30), V3(0.55, 0.95, 0.10), V3(0.93, 0.32, 0.15), V3(-0.90, 0.40, -0.05), V3(0.58, -0.62, 0.80), V3(-0.02, 0.42, 0.98)]
    for (i, d) in dirs.enumerated() { let p = superPoint(normalize(d)); let n = normalize(p / (radii * radii)); let (t, b) = frame(n); let a = r.next() * 6.28; let u = t * cos(a) + b * sin(a); let R = 0.15 + 0.045 * r.next()
        dents.append(Dent(c: V4(p, R), n: V4(n, 0.65 + 0.5 * r.next()), u: V4(u, i % 3 == 0 ? 0 : 1))) }
}

let res = cut || W < 1400 ? 300 : 460
var body = Mesh(); append(&body, res) { surface(0, $0) }; append(&body, res / 3) { surface(1, $0) }; append(&body, res / 3) { surface(2, $0) }
let eyeTall: Float = 1.07
func eyeCentre(_ s: V3) -> V3 { let n = normalize(s / (radii * radii) + V3(0, 0, 0.55)); return s + n * eyeR * (look.eyeOut - 1) }
let eyeLc = eyeCentre(spotL), eyeRc = eyeCentre(spotR)
var eyes = Mesh(); for c in [eyeLc, eyeRc] { append(&eyes, 90) { d in (c + d * V3(eyeR, eyeR * eyeTall, eyeR), normalize(d / V3(1, eyeTall, 1))) } }
let groundY = (body.v.map(\.y).min() ?? -0.88) - look.gap + 0.004
log("mesh \(body.i.count / 3) triangles, table at \(groundY)")

// MARK: - Fibres

let blushC = lin(0xE9788C)
var baseC = lin([0xFFEFD8, 0xFCE9CF, 0xF3E4D0, 0xEFDCC8, 0xF1EAE0, 0xEFE0CC][style])                                    // the captures' warm cream
if let t = args["tint"], let v = UInt32(t, radix: 16) { baseC = lin(v) }
let blushK: Float = [0.66, 0.60, 0.66, 0.60, 0.60, 0.62][style] * num("blush", 1)
func blushAt(_ p: V3) -> Float { let ax = abs(p.x) - 0.665, dy = p.y + 0.235; return exp(-(ax * ax / 0.036 + dy * dy / 0.0145)) * ss(0.1, 0.45, p.z) }

// Which way the coat lies: up and out from between the eyes, then over the back
// and down. Combed the other way the brows fall inwards and he looks cross.
func coat(_ p: V3, _ hand: Bool) -> V3 {
    if hand { return V3(p.x < 0 ? -0.55 : 0.55, -0.35, 0.75) + noise3(p * 3) * 0.3 }
    let q = p - V3(0, -0.24, 1.0); let far = ss(0.55, 1.25, length(q))
    return normalize(q) * (1.35 - 0.75 * far) + V3(0, -1, 0) * (0.10 + 0.75 * far) + noise3(p * 1.5 + 4) * 0.42 + noise3(p * 4.3) * (style == 0 ? num("ripple", 0) : 0.14)
}
var strandPts = 0                                            // control points per strand, phantoms included
var cps: [V4] = [], cols: [Float] = []

func grow() {
    // Roots, evenly by area.
    var cdf: [Float] = []; var acc: Float = 0; cdf.reserveCapacity(body.i.count / 3)
    for t in stride(from: 0, to: body.i.count, by: 3) { let a = body.v[Int(body.i[t])], b = body.v[Int(body.i[t + 1])], c = body.v[Int(body.i[t + 2])]; acc += length(cross(b - a, c - a)) * 0.5; cdf.append(acc) }
    let perArea: Float = [135_000, 300_000, 74_000, 11_000, 0, 0][style] * density
    let n = Int(acc * perArea); let real = [7, 4, 12, 4, 2, 2][style]; strandPts = real + 2
    let P = strandPts
    log("\(n) fibres over \(acc) units², \(real) points each")
    cps = [V4](repeating: V4(0, 0, 0, 0), count: n * P); cols = [Float](repeating: 0, count: n * 3)
    let bodyTris = 6 * res * res * 2
    func eyeDist(_ p: V3) -> Float { min(length((p - eyeLc) / V3(1, eyeTall, 1)), length((p - eyeRc) / V3(1, eyeTall, 1))) / eyeR }
    cps.withUnsafeMutableBufferPointer { cb in cols.withUnsafeMutableBufferPointer { kb in
        nonisolated(unsafe) let cp = cb.baseAddress!, kp = kb.baseAddress!
        let B = body
        parallel(n, 2048) { range in for s in range {
            var r = Rng(s, 1234); let u = (Float(s) + r.next()) / Float(n) * acc
            var lo = 0, hi = cdf.count - 1; while lo < hi { let m = (lo + hi) / 2; if cdf[m] < u { lo = m + 1 } else { hi = m } }
            var a = r.next(), b = r.next(); if a + b > 1 { a = 1 - a; b = 1 - b }
            let i0 = Int(B.i[lo * 3]), i1 = Int(B.i[lo * 3 + 1]), i2 = Int(B.i[lo * 3 + 2])
            let root = B.v[i0] * (1 - a - b) + B.v[i1] * a + B.v[i2] * b, nrm = normalize(B.n[i0] * (1 - a - b) + B.n[i1] * a + B.n[i2] * b)
            let hand = lo >= bodyTris; let hc = root.x < 0 ? handCentre(-1) : handCentre(1); let ed = hand ? 9 : eyeDist(root)
            func tangent(_ v: V3) -> V3 { v - nrm * dot(v, nrm) }
            var pts = [V3](repeating: root, count: real); var rad: Float = 0.0014, taper: Float = 0.25; var hide = false
            switch styleName {
            case "fur":
                var g = tangent(coat(root, hand))
                for c in [eyeLc, eyeRc] where !hand { let q = root - c; g += tangent(q) / max(length(q), 0.05) * 1.7 * exp(-pow(length(q) / (eyeR * 1.6), 2)) }
                g = normalize(g + tangent(r.ball()) * num("messy", 0.45))
                let guardHair = r.next() < 0.10
                var len = look.fur * (0.72 + 0.50 * r.next()) * (guardHair ? 1.28 : 1) * (hand ? 0.60 : 1); len *= 0.24 + 0.76 * ss(0.95, 2.6, ed); if !hand { len *= 1 - 0.50 * ss(1.0, 0.25, length(V3(root.x / 1.5, root.y + 0.16, 0))) * ss(0.2, 0.6, root.z) }
                if ed < 0.99 { hide = true }
                var p = root - nrm * 0.004; let curl = 0.010 + 0.012 * r.next(), ph = r.next() * 6.28, turns = 1.2 + 1.5 * r.next(); let (tx, ty) = frame(nrm)
                for k in 0..<real { let f = Float(k) / Float(real - 1); let lay = num("lay0", 0.12) + num("lay1", 0.62) * pow(f, 0.75); let droop = V3(0, -0.28 * f, 0)
                    pts[k] = p + (tx * cos(ph + turns * f * 6.28) + ty * sin(ph + turns * f * 6.28)) * curl * f; p += normalize(nrm * (1 - lay) + g * lay + droop) * len / Float(real - 1) }
                rad = guardHair ? 0.00150 : 0.00118; taper = 0.15
            case "velvet":
                // Stroked downwards all over: a pile that points at the lens shows its shadows, and he turns grey.
                var g = tangent(V3(0, -1, -0.10) + noise3(root * 1.7 + 2) * 0.22) + tangent(noise3(root * 9)) * 0.10; for c in [eyeLc, eyeRc] where !hand { let q = root - c; g += tangent(q) / max(length(q), 0.05) * 1.6 * exp(-pow(length(q) / (eyeR * 1.5), 2)) }
                let len = look.fur * (0.78 + 0.40 * r.next()) * (0.45 + 0.55 * ss(1.0, 1.8, ed)) * (hand ? 0.85 : 1); if ed < 1.02 { hide = true }
                let nap = num("nap", 1); g = normalize(g + 1e-4); let d0 = normalize(nrm + g * 0.62 * nap + r.ball() * 0.34), d1 = normalize(nrm * (1 - 0.66 * nap) + g * nap + r.ball() * 0.40)
                for k in 0..<real { let f = Float(k) / Float(real - 1); pts[k] = root - nrm * 0.003 + (d0 * (f - f * f * 0.5) + d1 * (f * f * 0.5)) * len }
                rad = 0.00128; taper = 0.30
            case "felt":
                // Needle felt: long wool lying on the surface in every direction, some of it escaping.
                let fly = r.next() < 0.075; let len: Float = (0.20 + 0.26 * r.next()) * (fly ? 0.62 : 1) * (hand ? 0.7 : 1)
                var d = normalize(tangent(r.ball()) + 1e-4); var p = root; var height: Float = 0.003 + 0.020 * r.next() * r.next(); let wob = r.next() * 50; let bend = r.sym() * 5.5
                if ed < 1.12 { hide = true }
                for k in 0..<real { let f = Float(k) / Float(real - 1)
                    pts[k] = p; let turn = bend + 9 * noise(V3(wob, f * 3.5, 1)); d = normalize(d + cross(nrm, d) * turn * len / Float(real - 1) * 1.6)
                    // Follow the surface by re-projecting; flyaways leave it instead.
                    var q = p + d * len / Float(real - 1)
                    if fly { q += nrm * (0.075 * f / Float(real)) * (0.4 + 1.6 * abs(noise(V3(wob, 7, 3)))); if !hand && eyeDist(q) < 1.12 { q = p } } else {
                        height = 0.004 + 0.018 * abs(noise(V3(wob + f * 6, 3, 9)))
                        let kk = hand ? (root.x < 0 ? 1 : 2) : 0; let c0 = hand ? hc : V3.zero; let dir = normalize(q - c0); let s0 = part[kk](dir); let nn = normalize(s0 - c0); q = s0 + nn * height; d = normalize(d - nn * dot(d, nn)); if !hand && eyeDist(q) < 1.05 { q = p } }
                    p = q }
                rad = 0.00175; taper = 0.7
            default: // skin: peach fuzz
                let g = normalize(tangent(V3(0, -1, 0)) + tangent(noise3(root * 3)) * 0.7 + 1e-4); let len = look.fur * (0.45 + 0.75 * r.next()) * (0.4 + 0.6 * ss(1.1, 2.2, ed)); if ed < 1.18 { hide = true }
                let d0 = normalize(nrm + g * 0.5 + r.ball() * 0.3), d1 = normalize(nrm * 0.45 + g + r.ball() * 0.3)
                for k in 0..<real { let f = Float(k) / Float(real - 1); pts[k] = root - nrm * 0.002 + (d0 * (f - f * f * 0.5) + d1 * (f * f * 0.5)) * len }
                rad = 0.00062; taper = 0.2
            }
            for k in 0..<real { if pts[k].y < groundY + 0.004 { pts[k].y = groundY + 0.004 + 0.010 * hash(Int32(truncatingIfNeeded: s), 3, Int32(k)) } }
            if hide { for k in 0..<real { pts[k] = V3(0, 0, 0) + V3(Float(k) * 1e-4, 0, 0) }; rad = 1e-6 }
            let bs = s * P
            for k in 0..<real { let f = Float(k) / Float(real - 1); cp[bs + k + 1] = V4(pts[k], rad * (1 - (1 - taper) * f * f)) }
            let v = 1 + 0.10 * r.gauss() * 0.6 + 0.10 * fbm(root * 3 + 11, 2); var c = baseC * min(max(v, 0.6), 1.15); let warm = r.next(); c *= mix(V3(1, 1, 1), V3(1.0, 0.93, 0.83), t: V3(repeating: warm * (style == 0 ? 0.9 : 0.5)))
            if style == 2 && r.next() < 0.035 { c *= V3(0.70, 0.56, 0.44) }
            let bk = blushAt(root) * blushK * (0.75 + 0.5 * r.next()); c = mix(c, blushC, t: V3(repeating: min(bk, 1)))
            kp[s * 3] = min(c.x, 0.96); kp[s * 3 + 1] = min(c.y, 0.96); kp[s * 3 + 2] = min(c.z, 0.96)
        } }

        // Locks: every strand leans towards the nearest guide as it grows.
        if style == 0 {
            let cell: Float = 0.085; var grid: [SIMD3<Int32>: [Int]] = [:]; let guides = max(1, Int(acc * 230)); let step = max(1, n / guides)
            for g in stride(from: 0, to: n, by: step) { let q = cp[g * P + 1]; if q.w < 1e-5 { continue }; grid[SIMD3<Int32>((V3(q.x, q.y, q.z) / cell).rounded(.down)), default: []].append(g) }
            let source = UnsafeMutablePointer<V4>.allocate(capacity: n * P); source.update(from: cp, count: n * P); nonisolated(unsafe) let src = source; let G = grid
            parallel(n, 2048) { range in for s in range { let q = src[s * P + 1]; if q.w < 1e-5 { continue }; let rp = V3(q.x, q.y, q.z); let c = SIMD3<Int32>((rp / cell).rounded(.down)); var best = -1; var bd: Float = 9; let j = noise3(rp * 18) * 0.020
                for x in Int32(-1)...1 { for y in Int32(-1)...1 { for z in Int32(-1)...1 { for g in G[c &+ SIMD3(x, y, z)] ?? [] { let t = src[g * P + 1]; let d = length_squared(V3(t.x, t.y, t.z) - rp - j); if d < bd { bd = d; best = g } } } } }
                if best < 0 || best == s { continue }
                var r = Rng(s, 77); let amt = (0.34 + 0.42 * r.next()) * (r.next() < 0.13 ? 0.15 : 1)
                for k in 1..<real { let f = Float(k) / Float(real - 1); let w = amt * pow(f, 0.95); let g = src[best * P + k + 1]; var p = cp[s * P + k + 1]; let R = p.w; p = p + (g - p) * w; p.w = R; p.y = max(p.y, groundY + 0.003); cp[s * P + k + 1] = p } } }
            source.deallocate()
        }
        for s in 0..<n { let b = s * P; cp[b] = cp[b + 1] * 2 - cp[b + 2]; cp[b].w = cp[b + 1].w; cp[b + P - 1] = cp[b + P - 2] * 2 - cp[b + P - 3]; cp[b + P - 1].w = cp[b + P - 2].w }
    } }
}
if style <= 3 { grow() }
if cps.isEmpty { strandPts = 4; cps = [V4(0, 0, 0, 1e-6), V4(1e-4, 0, 0, 1e-6), V4(2e-4, 0, 0, 1e-6), V4(3e-4, 0, 0, 1e-6)]; cols = [1, 1, 1] }
var segs: [UInt32] = []; do { let n = cps.count / strandPts; segs.reserveCapacity(n * (strandPts - 3)); for s in 0..<n { for k in 0..<(strandPts - 3) { segs.append(UInt32(s * strandPts + k)) } } }
log("\(segs.count) curve segments")

// MARK: - Metal

let dev = MTLCreateSystemDefaultDevice()!, queue = dev.makeCommandQueue()!
func buffer<T>(_ a: [T]) -> MTLBuffer { a.withUnsafeBytes { dev.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared)! } }
func packed(_ a: [V3]) -> MTLBuffer { var f = [Float](); f.reserveCapacity(a.count * 3); for v in a { f.append(v.x); f.append(v.y); f.append(v.z) }; return buffer(f) }
let bodyV = packed(body.v), bodyN = packed(body.n), bodyI = buffer(body.i), eyeV = packed(eyes.v), eyeN = packed(eyes.n), eyeI = buffer(eyes.i)
let G: Float = 40; let groundV = packed([V3(-G, groundY, -5.2), V3(G, groundY, -5.2), V3(G, groundY, G), V3(-G, groundY, G)]), groundI = buffer([0, 1, 2, 0, 2, 3] as [UInt32])
let cpB = buffer(cps), segB = buffer(segs), colB = buffer(cols), dentB = buffer(dents.isEmpty ? [Dent(c: .zero, n: .zero, u: .zero)] : dents); var dentN = UInt32(dents.count)

func build(_ d: MTLAccelerationStructureDescriptor) -> MTLAccelerationStructure {
    let s = dev.accelerationStructureSizes(descriptor: d); let a = dev.makeAccelerationStructure(size: s.accelerationStructureSize)!, scratch = dev.makeBuffer(length: max(s.buildScratchBufferSize, 16), options: .storageModePrivate)!
    let cb = queue.makeCommandBuffer()!, e = cb.makeAccelerationStructureCommandEncoder()!; e.build(accelerationStructure: a, descriptor: d, scratchBuffer: scratch, scratchBufferOffset: 0); e.endEncoding(); cb.commit(); cb.waitUntilCompleted()
    if let x = cb.error { log("build: \(x)"); exit(1) }; log("structure \(s.accelerationStructureSize >> 20) MB"); return a
}
func tri(_ v: MTLBuffer, _ i: MTLBuffer) -> MTLAccelerationStructure { let g = MTLAccelerationStructureTriangleGeometryDescriptor(); g.vertexBuffer = v; g.vertexStride = 12; g.vertexFormat = .float3; g.indexBuffer = i; g.indexType = .uint32; g.triangleCount = i.length / 12; g.opaque = true; let d = MTLPrimitiveAccelerationStructureDescriptor(); d.geometryDescriptors = [g]; return build(d) }
let curveAS: MTLAccelerationStructure = { let g = MTLAccelerationStructureCurveGeometryDescriptor(); g.controlPointBuffer = cpB; g.controlPointStride = 16; g.controlPointFormat = .float3; g.controlPointCount = cps.count; g.radiusBuffer = cpB; g.radiusBufferOffset = 12; g.radiusStride = 16; g.radiusFormat = .float
    g.indexBuffer = segB; g.indexType = .uint32; g.segmentCount = segs.count; g.segmentControlPointCount = 4; g.curveType = .round; g.curveBasis = .catmullRom; g.curveEndCaps = .none; g.opaque = true; let d = MTLPrimitiveAccelerationStructureDescriptor(); d.geometryDescriptors = [g]; return build(d) }()
let prims = [tri(bodyV, bodyI), tri(eyeV, eyeI), tri(groundV, groundI), curveAS]
let instB = dev.makeBuffer(length: 4 * MemoryLayout<MTLAccelerationStructureInstanceDescriptor>.stride, options: .storageModeShared)!
do { let p = instB.contents().bindMemory(to: MTLAccelerationStructureInstanceDescriptor.self, capacity: 4); let I = MTLPackedFloat4x3(columns: (MTLPackedFloat3Make(1, 0, 0), MTLPackedFloat3Make(0, 1, 0), MTLPackedFloat3Make(0, 0, 1), MTLPackedFloat3Make(0, 0, 0)))
    for (i, m) in [UInt32(1), 2, 4, 8].enumerated() { var d = MTLAccelerationStructureInstanceDescriptor(); d.transformationMatrix = I; d.mask = m; d.options = .opaque; d.accelerationStructureIndex = UInt32(i); d.intersectionFunctionTableOffset = 0; p[i] = d } }
let sceneAS: MTLAccelerationStructure = { let d = MTLInstanceAccelerationStructureDescriptor(); d.instancedAccelerationStructures = prims; d.instanceCount = 4; d.instanceDescriptorBuffer = instB; return build(d) }()

// MARK: - Camera and light

struct Light { var pos: V4, u: V4, v: V4, n: V4, emit: V4 }
struct Uniforms { var camPos, camRight, camUp, camFwd, frame, base, blush, eyeL, eyeR, eyeDir: V4; var dim: SIMD4<UInt32>; var opt: SIMD4<Int32>; var hair, misc: V4; var l0, l1, l2: Light }
let yaw = num("yaw", 15) * .pi / 180, pitch = num("pitch", 7) * .pi / 180
var target = V3(0.0, -0.015, 0), dist: Float = 10.5, half: Float = 1.30, lens: Float = 0.13
if cut { target = V3(0, -0.02, 0); half = 1.42; lens = 0 }
if macro { target = V3(0.56, -0.10, 0.80); half = 0.40; lens = 0.055 }
half = num("half", half); lens = num("lens", lens)
let toCam = V3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch)); let pos = target + toCam * dist, fwd = -toCam, right = normalize(cross(fwd, V3(0, 1, 0))), up = cross(right, fwd)
let focusAt = macro ? eyeRc + normalize(pos - eyeRc) * eyeR * 0.7 : (eyeLc + eyeRc) * 0.5 + V3(0, 0, eyeR * 0.6)
func light(_ p: V3, _ w: Float, _ h: Float, _ e: V3, _ pick: Float) -> Light { let o = right * p.x + V3(0, 1, 0) * p.y + normalize(V3(toCam.x, 0, toCam.z)) * p.z; let n = normalize(V3(0, -0.1, 0) - o); let u = normalize(cross(V3(0, 1, 0), n)), v = cross(n, u); return Light(pos: V4(o, 0), u: V4(u * w / 2, 0), v: V4(v * h / 2, 0), n: V4(n, 0), emit: V4(e, pick)) }
let key = num("key", 1), rim = num("rim", 1)
var U = Uniforms(camPos: V4(pos, lens), camRight: V4(right, 0), camUp: V4(up, 0), camFwd: V4(fwd, dot(focusAt - pos, fwd)), frame: V4(half / dist, Float(W) / Float(H), 0, 0),
                 base: V4(baseC, 0), blush: V4(blushC, blushK), eyeL: V4(eyeLc, eyeR), eyeR: V4(eyeRc, eyeR), eyeDir: V4(normalize(toCam + V3(0, 0.02, 0) + right * -0.06), 0),
                 dim: SIMD4(UInt32(W), UInt32(H), 0, 3), opt: SIMD4(Int32(style), cut ? 1 : 0, style <= 2 ? 30 : 12, Int32(strandPts)), hair: V4([0.30, 0.34, 0.42, 0.30, 0.3, 0.3][style], [0.34, 0.38, 0.46, 0.34, 0.3, 0.3][style], 0, 0), misc: V4(groundY, num("env", 0.42), 0, 0),
                 l0: light(V3(-3.5, 3.1, 3.4), 4.4, 5.0, V3(1.0, 0.955, 0.895) * 9.4 * key, 0.62), l1: light(V3(3.5, 2.3, -3.3), 1.9, 2.6, V3(1.0, 0.68, 0.40) * 27 * rim, 0.26), l2: light(V3(4.6, 1.2, 3.8), 2.6, 2.6, V3(1.0, 0.87, 0.76) * 1.5, 0.12))
let lib: MTLLibrary
do { let o = MTLCompileOptions(); o.languageVersion = .version3_2; o.mathMode = .safe
    let here = URL(fileURLWithPath: args["shader"] ?? (URL(fileURLWithPath: #filePath).deletingLastPathComponent().path + "/shader.metal")); lib = try dev.makeLibrary(source: String(contentsOf: here, encoding: .utf8), options: o) } catch { print(error); exit(1) }
let pipe = try! dev.makeComputePipelineState(function: lib.makeFunction(name: "trace")!)
let halves = (0..<2).map { _ in let b = dev.makeBuffer(length: W * H * 16, options: .storageModeShared)!; memset(b.contents(), 0, b.length); return b }
log("tracing \(W)×\(H), \(spp) samples")
let tile = 256; let gate = DispatchSemaphore(value: 3); var last = Date()
for s in 0..<spp {
    U.dim.z = UInt32(s)
    for ty in stride(from: 0, to: H, by: tile) { for tx in stride(from: 0, to: W, by: tile * 2) {
        gate.wait(); let cb = queue.makeCommandBuffer()!, e = cb.makeComputeCommandEncoder()!; e.setComputePipelineState(pipe); e.setAccelerationStructure(sceneAS, bufferIndex: 0); e.setBytes(&U, length: MemoryLayout<Uniforms>.stride, index: 1)
        for (i, b) in [halves[s & 1], bodyN, bodyI, eyeN, eyeI, cpB, segB, colB, dentB].enumerated() { e.setBuffer(b, offset: 0, index: i + 2) }
        e.setBytes(&dentN, length: 4, index: 11); var o = SIMD2<UInt32>(UInt32(tx), UInt32(ty)); e.setBytes(&o, length: 8, index: 12); e.useResources(prims, usage: .read)
        e.dispatchThreads(MTLSize(width: min(tile * 2, W - tx), height: min(tile, H - ty), depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1)); e.endEncoding()
        cb.addCompletedHandler { c in if let x = c.error { log("gpu: \(x.localizedDescription)") }; gate.signal() }; cb.commit()
    } }
    if Date().timeIntervalSince(last) > 30 { last = Date(); log("sample \(s + 1)/\(spp)") }
}
for _ in 0..<3 { gate.wait() }; for _ in 0..<3 { gate.signal() }
log("traced")

// MARK: - Developing the picture

let px = UnsafeMutablePointer<V4>.allocate(capacity: W * H); let inv: Float = 1
do {
    let clean = dev.makeBuffer(length: W * H * 16, options: .storageModeShared)!, filter = try! dev.makeComputePipelineState(function: lib.makeFunction(name: "denoise")!)
    var info = V4(Float(W), Float(H), 1 / Float((spp + 1) / 2), 1 / Float(max(spp / 2, 1))); var keep = num("denoise", 0.8)
    for y in stride(from: 0, to: H, by: 160) { let cb = queue.makeCommandBuffer()!, e = cb.makeComputeCommandEncoder()!; e.setComputePipelineState(filter); e.setBuffer(halves[0], offset: 0, index: 0); e.setBuffer(halves[1], offset: 0, index: 1); e.setBuffer(clean, offset: 0, index: 2); e.setBytes(&info, length: 16, index: 3); e.setBytes(&keep, length: 4, index: 4); var o = UInt32(y); e.setBytes(&o, length: 4, index: 5)
        e.dispatchThreads(MTLSize(width: W, height: min(160, H - y), depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 8, depth: 1)); e.endEncoding(); cb.commit(); cb.waitUntilCompleted(); if let x = cb.error { log("denoise: \(x)") } }
    px.update(from: clean.contents().bindMemory(to: V4.self, capacity: W * H), count: W * H); log("denoised")
}
// A little light spills around the brightest parts, as it does in a lens.
let bw = max(1, W / 8), bh = max(1, H / 8); var glow = [V3](repeating: .zero, count: bw * bh)
for y in 0..<bh { for x in 0..<bw { var c = V3.zero; for j in 0..<8 { for i in 0..<8 { let p = px[min(H - 1, y * 8 + j) * W + min(W - 1, x * 8 + i)] * inv; c += max(V3(p.x, p.y, p.z) - 0.9, V3(repeating: 0)) } }; glow[y * bw + x] = min(c / 64, V3(repeating: 4)) } }
func blur(_ a: [V3], _ r: Int) -> [V3] { var o = a, t = a; let w = (0...r).map { exp(-Float($0 * $0) * 4.5 / Float(r * r)) }; let sum = w[0] + 2 * w.dropFirst().reduce(0, +)
    for y in 0..<bh { for x in 0..<bw { var c = V3.zero; for k in -r...r { c += a[y * bw + min(max(x + k, 0), bw - 1)] * w[abs(k)] }; t[y * bw + x] = c / sum } }
    for y in 0..<bh { for x in 0..<bw { var c = V3.zero; for k in -r...r { c += t[min(max(y + k, 0), bh - 1) * bw + x] * w[abs(k)] }; o[y * bw + x] = c / sum } }; return o }
let g1 = blur(glow, max(1, bw / 90)), g2 = blur(glow, max(1, bw / 22))
let expose = num("exposure", 1.16)
func agx(_ c: V3) -> V3 {
    var v = V3(dot(c, V3(0.842479, 0.0784336, 0.0792237)), dot(c, V3(0.0423282, 0.8784686, 0.0791661)), dot(c, V3(0.0423757, 0.0784336, 0.8791430)))
    v = (simd_clamp(simd.log2(max(v, V3(repeating: 1e-10))), V3(repeating: -12.47393), V3(repeating: 4.026069)) + 12.47393) / 16.5
    let x2 = v * v, x4 = x2 * x2; var a = 15.5 * x4 * x2; a -= 40.14 * x4 * v; a += 31.96 * x4; a -= 6.868 * x2 * v; a += 0.4298 * x2; a += 0.1191 * v; v = a - 0.00232
    let l = dot(v, V3(0.2126, 0.7152, 0.0722)); v = simd.pow(max(v, V3(repeating: 0)), V3(repeating: 1.22)); let l2 = pow(l, 1.22); v = V3(repeating: l2) + (v - l2) * 1.26             // contrast and colour back in
    v = V3(dot(v, V3(1.196879, -0.0980209, -0.0990297)), dot(v, V3(-0.0528969, 1.1519031, -0.0989612)), dot(v, V3(-0.0529716, -0.0980435, 1.1510737)))
    return simd_clamp(v, V3(repeating: 0), V3(repeating: 1))
}
var rgba = [UInt8](repeating: 255, count: W * H * 4)
rgba.withUnsafeMutableBufferPointer { b in nonisolated(unsafe) let o = b.baseAddress!, P = px; parallel(H, 16) { rows in for y in rows { for x in 0..<W {
    let s = P[y * W + x] * inv; var c = V3(s.x, s.y, s.z); let a = cut ? min(s.w, 1) : 1
    let fx = min(max((Float(x) + 0.5) / 8 - 0.5, 0), Float(bw - 1)), fy = min(max((Float(y) + 0.5) / 8 - 0.5, 0), Float(bh - 1)); let ix = Int(fx), iy = Int(fy), jx = min(ix + 1, bw - 1), jy = min(iy + 1, bh - 1), tx = fx - Float(ix), ty = fy - Float(iy)
    func bil(_ g: [V3]) -> V3 { (g[iy * bw + ix] * (1 - tx) + g[iy * bw + jx] * tx) * (1 - ty) + (g[jy * bw + ix] * (1 - tx) + g[jy * bw + jx] * tx) * ty }
    if !cut { c += bil(g1) * 0.10 + bil(g2) * 0.14; let u = (Float(x) / Float(W) - 0.5) * 2, v = (Float(y) / Float(H) - 0.5) * 2; c *= 1 - 0.26 * ss(0.45, 1.9, u * u + v * v * 0.8) } else if a > 0 { c /= a }
    var d = agx(c * expose * 1.18); if !cut { d += (hash(Int32(x), Int32(y), 5) + hash(Int32(x), Int32(y), 6) - 1) * 0.010 }
    let i = (y * W + x) * 4; let k = a * 255; o[i] = UInt8(min(max(d.x * k + 0.5, 0), 255)); o[i + 1] = UInt8(min(max(d.y * k + 0.5, 0), 255)); o[i + 2] = UInt8(min(max(d.z * k + 0.5, 0), 255)); o[i + 3] = UInt8(k + 0.5)
} } } }
let image = CGImage(width: W, height: H, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: W * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: cut ? CGImageAlphaInfo.premultipliedLast.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue), provider: CGDataProvider(data: Data(rgba) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
let dst = CGImageDestinationCreateWithURL(URL(fileURLWithPath: out) as CFURL, UTType.png.identifier as CFString, 1, nil)!; CGImageDestinationAddImage(dst, image, nil); CGImageDestinationFinalize(dst)
log("wrote \(out)")
