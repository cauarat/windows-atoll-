// The mascot in 3D, live: one fragment shader that ray-marches the same
// superellipse the app draws, with a real coat of fibres on it.
//
// It replaces the *drawing* and nothing else. BotEngine goes on deciding where
// he looks, when he blinks, how far he squashes and what state he is in; this
// reads those numbers each frame. The badge and the particles stay the engine's.

import type { BotEngine, EyeShape } from "../../../windows/src/mochi/engine";

export type Material = "fur" | "velvet" | "felt" | "skin" | "mochi" | "clay";
export const MATERIALS: Material[] = ["fur", "velvet", "felt", "skin", "mochi", "clay"];
/** Which material everyone wears now; null is the app as it is today. */
export const look: { material: Material | null; frames: number } = { material: "fur", frames: 0 };

const SHAPES: EyeShape[] = ["pill", "wide", "dot", "line", "flat", "happy", "closed", "spiral", "heart", "star", "tired", "wink", "cup"];
const BASE: Record<Material, number> = { fur: 0xf6e3c6, velvet: 0xf1dcbf, felt: 0xefdfca, skin: 0xefd6c0, mochi: 0xf4ece1, clay: 0xeedcc4 };

const FRAG = `#version 300 es
precision highp float; precision highp int;
uniform vec4 uBox; uniform mat3 uM; uniform vec4 uSq; uniform vec4 uEye; uniform ivec2 uShape;
uniform vec3 uBase; uniform vec4 uTint; uniform vec4 uMisc; uniform int uMat; uniform sampler2D uTex;
out vec4 o;
// uBox: centre px, R px, height px · uSq: sx, sy, tilt, kind (0 body, 1 hand) · uEye: w, h, open, size
// uMisc: blush, time, mini, -

vec3 core; float expo, L; bool hand;
const vec3 KEY = vec3(-0.575, 0.605, 0.550), RIM = vec3(0.700, 0.330, -0.633);
const vec3 KEYC = vec3(1.0, 0.955, 0.895) * 2.55, RIMC = vec3(1.0, 0.70, 0.43) * 3.1;

float gauge(vec3 q) { vec3 a = pow(abs(q) / core, vec3(expo)); return pow(a.x + a.y + a.z, 1.0 / expo); }
float height(vec3 q) { float l = length(q); return l - l / max(gauge(q), 1e-3); }
vec3 normalAt(vec3 q) { return normalize(sign(q) * pow(abs(q) / core, vec3(expo - 1.0)) / core); }

// Which way the coat lies — up and out from between the eyes, then over and down.
vec3 coat(vec3 p) {
  if (hand) return vec3(p.x, -0.4, 0.9);
  vec3 q = p - vec3(0.0, -0.24, 1.0); float far = smoothstep(0.55, 1.25, length(q));
  vec3 w = vec3(sin(p.y * 3.1 + 1.0 + p.z * 2.0), sin(p.x * 2.7 + 2.0), sin(p.x * 2.3 - p.y * 2.9));
  return normalize(q) * (1.35 - 0.75 * far) + vec3(0, -1, 0) * (0.10 + 0.75 * far) + w * 0.24;
}
// The sphere of directions unfolded on a cube, so the grain has no poles.
vec2 unfold(vec3 d) { vec3 a = abs(d); vec2 u = a.x > a.y && a.x > a.z ? d.zy / a.x + 3.7 : (a.y > a.z ? d.xz / a.y + 7.1 : d.xy / a.z); return u * 0.5; }
float lod(float f) { return max(0.0, log2(512.0 * f / (1.6 * uBox.z))); }
vec4 grain(vec2 u, float f) { return textureLod(uTex, u * f, lod(f)); }

vec4 around(vec3 q, vec3 n, float f) { vec3 w = pow(abs(n), vec3(4.0)); w /= w.x + w.y + w.z; return grain(q.zy * 0.5 + 3.7, f) * w.x + grain(q.xz * 0.5 + 7.1, f) * w.y + grain(q.xy * 0.5, f) * w.z; }
float blushAt(vec3 p) { if (hand) return 0.0; float ax = abs(p.x) - 0.655, dy = p.y + 0.245; return exp(-(ax * ax / 0.034 + dy * dy / 0.0135)) * smoothstep(0.1, 0.5, p.z); }
vec3 colourAt(vec3 p) {
  vec3 c = uBase; c = mix(c, vec3(0.80, 0.17, 0.24), blushAt(p) * uMisc.x);
  float low = smoothstep(0.75, -0.95, (uM * p).y); return mix(c, uTint.rgb * 0.9 + 0.02, uTint.a * low * 0.50);
}
// The room: warm light from the window, a lamp behind, and the state's own colour from below.
vec3 ambientOf(vec3 n) { return mix(vec3(0.16, 0.125, 0.105), vec3(0.50, 0.50, 0.52), smoothstep(-0.7, 0.9, n.y)) + uTint.rgb * uTint.a * 1.25 * smoothstep(0.35, -0.9, n.y - n.z * 0.12); }
float window_(vec3 r, float soft) {
  vec3 W = normalize(vec3(-0.50, 0.60, 0.625)), U = normalize(cross(vec3(0, 1, 0), W)), V = cross(W, U); float d = dot(r, W); if (d < 0.2) return 0.0;
  vec2 s = abs(vec2(dot(r, U), dot(r, V)) / d) / vec2(0.36, 0.42); vec2 e = smoothstep(1.0 + soft, 1.0 - soft, s); float bar = smoothstep(0.05 - soft, 0.05 + soft, min(s.x, s.y)); return e.x * e.y * mix(1.0, bar, smoothstep(0.5, 0.12, soft));
}
float ggx(vec3 n, vec3 v, vec3 l, float a) { vec3 h = normalize(l + v); float nh = max(dot(n, h), 0.0), a2 = a * a, d = nh * nh * (a2 - 1.0) + 1.0; float f = 0.04 + 0.96 * pow(1.0 - max(dot(v, h), 0.0), 5.0); return a2 / (3.1416 * d * d) * f * max(dot(n, l), 0.0) * 0.25; }

// MARK: eyes
vec3 spot(float s) { float x = s * 0.4122, y = -0.105; float k = 1.0 - pow(abs(x) / core.x, expo) - pow(abs(y) / core.y, expo); return vec3(x, y, core.z * pow(max(k, 0.0), 1.0 / expo)); }
float seg(vec2 p, vec2 a, vec2 b) { vec2 q = p - a, d = b - a; return length(q - d * clamp(dot(q, d) / dot(d, d), 0.0, 1.0)); }
float arc(vec2 p, float r, float a0, float a1) { float a = atan(p.y, p.x); float m = (a0 + a1) * 0.5, h = (a1 - a0) * 0.5; float d = mod(a - m + 3.14159, 6.28318) - 3.14159; if (abs(d) < h) return abs(length(p) - r); float e = m + sign(d) * h; return length(p - r * vec2(cos(e), sin(e))); }
// Drawn expressions, y up, in units of the eye's width. Negative is ink.
float drawn(vec2 p, int s, float sd, float hw) {
  float t = uMisc.y;
  if (s == 11) s = sd < 0.0 ? 0 : 5;
  if (s == 5) return arc(p + vec2(0, 0.18 * hw), 0.82, 0.377, 2.765) - 0.235;
  if (s == 6) return arc(p - vec2(0, 0.08 * hw), 0.78, -2.67, -0.471) - 0.175;
  if (s == 4) return seg(p, vec2(-0.52, 0), vec2(0.52, 0)) - 0.2;
  if (s == 3) { float a = sd * 0.2; vec2 d = vec2(cos(a), sin(a)) * 0.57; return seg(p, -d, d) - 0.21; }
  if (s == 7) { float r = length(p), a = atan(-p.y, p.x) - t * 9.0 * sd; float k = (r - 0.06) / 0.058; float n = round((k - a) / 6.28318); float d = abs(k - a - n * 6.28318) * 0.058; return max(d - 0.115, r - 0.90); }
  if (s == 8) { p.y += 0.08; p /= 1.15; p.x = abs(p.x); float a = p.x + p.y > 1.0 ? length(p - vec2(0.25, 0.75)) - 0.3536 : 0.0; vec2 q = p + vec2(0, 0.45); q.x = abs(q.x);
    float d = q.y + q.x > 1.0 ? length(q - vec2(0.25, 0.75)) - 0.35355 : min(length(q - vec2(0, 1)), length(q - 0.5 * max(q.x + q.y, 0.0))) * sign(q.x - q.y); return d * 1.15; }
  if (s == 9) { float a = atan(p.x, p.y) + t * 1.5 * sd; float k = 6.28318 / 5.0; a = mod(a + k * 0.5, k) - k * 0.5; vec2 q = length(p) * vec2(abs(sin(a)), cos(a)); vec2 A = vec2(0.0, 1.05), B = 0.46 * vec2(sin(k * 0.5), cos(k * 0.5)); vec2 e = B - A; return -((q.x - A.x) * e.y - (q.y - A.y) * e.x) / length(e) * -1.0; }
  if (s == 10) return min(seg(p - vec2(0, -0.17 * hw), vec2(-0.30, 0), vec2(0.30, 0)) - 0.20, seg(p, vec2(-0.5, 0.02), vec2(0.5, 0.02)) - 0.11);
  return 1.0;
}
bool beadShape(int s, float sd) { return s <= 2 || s == 12 || (s == 11 && sd < 0.0); }
vec3 eyeColour(vec3 n, vec3 v, float gloss, vec3 ink) {
  vec3 r = reflect(-v, n); float nv = max(dot(n, v), 0.0); float F = 0.045 + 0.955 * pow(1.0 - nv, 5.0);
  float soft = clamp(2.2 / (uBox.z * uEye.w), 0.02, 0.9) + (1.0 - gloss) * 0.35;
  vec3 env = vec3(9.0, 8.7, 8.2) * window_(r, soft) + mix(vec3(0.10, 0.07, 0.05), vec3(0.20, 0.21, 0.24), smoothstep(-0.5, 0.8, r.y)) + RIMC * 1.5 * gloss * smoothstep(0.955 - soft * 0.05, 0.972 + soft * 0.02, dot(r, normalize(vec3(0.74, -0.30, 0.60)))) + uTint.rgb * uTint.a * 1.6 * smoothstep(0.1, -0.8, r.y);
  return ink * (0.4 + 0.9 * max(dot(n, KEY), 0.0) + 0.6 * smoothstep(0.2, -0.8, n.y)) + env * F * mix(0.6, 2.6, gloss * step(0.0, 1.0));
}

// MARK: smooth skins
vec3 bumped(vec3 q, vec3 n, float f, float amp, int ch) {
  vec3 t = normalize(cross(n, abs(n.y) > 0.9 ? vec3(1, 0, 0) : vec3(0, 1, 0))), b = cross(n, t); float e = max(0.006 / f, 1.2 / uBox.z);
  float h0 = around(q, n, f)[ch], h1 = around(q + t * e, n, f)[ch], h2 = around(q + b * e, n, f)[ch];
  vec2 g = vec2(h1 - h0, h2 - h0) / e * amp; g *= step(max(abs(g.x), abs(g.y)), 1.5); return normalize(n - t * g.x - b * g.y);
}
vec3 smoothSkin(vec3 q, vec3 v) {
  vec3 n = normalAt(q), nb = n; vec3 c = colourAt(q); vec4 a7 = around(q, n, 0.75), a24 = around(q, n, 2.4); vec3 wrap = vec3(0.35); float a = 0.3, gloss = 1.0, trans = 0.0, fuzz = 0.0;
  if (uMat == 3) { nb = bumped(q, n, 2.6, 0.0050, 3); nb = normalize(mix(nb, bumped(q, n, 0.8, 0.020, 2), 0.4)); wrap = vec3(0.62, 0.40, 0.30); a = 0.17; gloss = 1.15; trans = 0.10; fuzz = 0.34; c *= mix(vec3(1.0), vec3(0.97, 0.84, 0.79), smoothstep(0.35, 0.75, a7.b)); }
  else if (uMat == 4) { nb = bumped(q, n, 0.7, hand ? 0.018 : 0.042, 2); wrap = vec3(0.85, 0.74, 0.62); a = 0.20; trans = 0.42; float f = a7.b * 0.75 + a24.r * 0.38 + 0.10 * n.y; float p = smoothstep(0.44, 0.72, f); c = mix(c * vec3(1.0, 0.985, 0.955), vec3(0.93, 0.915, 0.89), p * mix(0.7, 0.16, uMisc.z)); gloss = 1.0 - 0.9 * p; trans *= 1.0 - 0.45 * p; }
  else { nb = bumped(q, n, 0.55, hand ? 0.030 : 0.062, 2); wrap = vec3(0.34, 0.27, 0.22); a = 0.24; gloss = 0.85; c *= 0.93 + 0.14 * a7.b;
    if (!hand) for (int i = 0; i < 5; i++) { vec3 k = i == 0 ? vec3(0.55, 0.62, 0.62) : i == 1 ? vec3(-0.80, 0.45, 0.52) : i == 2 ? vec3(0.05, 0.75, 0.62) : i == 3 ? vec3(0.98, 0.02, 0.45) : vec3(-0.42, -0.62, 0.70);
      vec3 e = q - k * (length(q) / length(k)); float r = length(e * vec3(1.15, 0.9, 1.0)); if (r < 0.17) { float w = 1.0 - smoothstep(0.09, 0.17, r); float per = 0.021; float vis = smoothstep(6.0, 9.0, per * uBox.z); vec3 g = normalize(e + 1e-4); g -= n * dot(g, n); nb = normalize(nb - g * (0.30 * cos((r + 0.05 * sin(e.x * 30.0)) / per * 6.2832) * w * vis - 0.75 * r * w)); } } }
  vec3 N = uM * nb, N0 = uM * n; float nv = max(dot(N0, v), 0.0);
  vec3 kl = clamp((vec3(dot(N, KEY)) + wrap) / (1.0 + wrap), 0.0, 1.0); kl = pow(kl, vec3(1.25)); vec3 rl = clamp((vec3(dot(N, RIM)) + wrap * 0.7) / (1.0 + wrap * 0.7), 0.0, 1.0);
  float occ = hand ? 0.9 : 0.72 + 0.28 * smoothstep(-1.0, 0.1, N0.y);
  vec3 col = c * (KEYC * kl * 0.62 + RIMC * rl * 0.62 + ambientOf(N) * 0.80 * occ);
  col += c * vec3(1.0, 0.80, 0.60) * trans * (pow(1.0 - nv, 1.6) * 0.9 + 0.12) * (0.5 + smoothstep(-0.4, 0.9, dot(N0, RIM)) * 1.6);
  col += (KEYC * ggx(N, v, KEY, a) * 1.5 + RIMC * ggx(N, v, normalize(RIM + v * 0.35), a) * 1.2) * gloss + gloss * 0.05 * window_(reflect(-v, N), 0.7) * KEYC;
  col += fuzz * c * pow(1.0 - nv, 2.6) * (KEYC * max(dot(N0, KEY) + 0.4, 0.0) + RIMC * max(dot(N0, RIM) + 0.6, 0.0)) * 0.55;
  if (!hand) for (int i = 0; i < 2; i++) { float sd = i == 0 ? -1.0 : 1.0; if (!beadShape(i == 0 ? uShape.x : uShape.y, sd)) continue; float r = length((q - spot(sd)) / vec3(1.0, mix(0.35, 1.0, uEye.z), 1.0)) / (uEye.w * 1.02); col *= 1.0 - 0.55 * exp(-pow(max(r - 0.92, 0.0) / 0.16, 2.0)); col *= 1.0 + 0.14 * exp(-pow((r - 1.42) / 0.20, 2.0)); }
  return col;
}

void main() {
  hand = uSq.w > 0.5; vec2 f = vec2(gl_FragCoord.x - uBox.x, uBox.w - gl_FragCoord.y - uBox.y) / uBox.z; f.y = -f.y;
  // World is y up. Undo the tilt, then the squash, as the canvas applied them.
  float c = cos(uSq.z), s = sin(uSq.z); vec2 p = vec2(c * f.x - s * f.y, s * f.x + c * f.y) / uSq.xy;
  vec3 r0 = hand ? vec3(uEye.x, uEye.y, uEye.x * 0.95) : vec3(1.14, 0.88, 0.98); expo = hand ? 2.2 : 2.7;
  L = uMat == 0 ? 0.185 : uMat == 1 ? 0.105 : uMat == 2 ? 0.090 : 0.0; if (hand) L *= uMat == 0 ? 0.55 : 0.8; core = r0 - L * (uMat == 0 ? 0.62 : 0.72);
  vec3 ro = vec3(0, 0, 11), rd = normalize(vec3(p, 0) - ro); vec3 v = -rd; mat3 T = transpose(uM); vec3 a = T * ro, b = T * rd;
  float B = max(max(r0.x, r0.y), r0.z) * 1.09 + L; float k = dot(a, b), q2 = k * k - dot(a, a) + B * B; if (q2 < 0.0) { o = vec4(0); return; }
  float t0 = -k - sqrt(q2), t1 = -k + sqrt(q2);

  // The solid things first: beads, drawn eyes, and the body under the coat.
  float tSolid = 1e9; int what = 0; vec3 nS = vec3(0), ink = vec3(0.010, 0.008, 0.007); float gloss = 1.0;
  if (!hand) for (int i = 0; i < 2; i++) {
    float sd = i == 0 ? -1.0 : 1.0; int sh = i == 0 ? uShape.x : uShape.y; vec3 S = spot(sd), n = normalAt(S), tx = normalize(cross(vec3(0, 1, 0), n)), ty = cross(n, tx);
    if (beadShape(sh, sd)) {
      float re = uEye.w * (sh == 1 ? 1.15 : sh == 2 ? 0.92 : 1.0); vec3 C = S + n * (L * 0.62 - re * 0.40), R3 = vec3(re, re * 1.07 * max(uEye.z, 0.13), re * mix(0.80, 1.0, uEye.z)); mat3 E = mat3(tx, ty, n);
      vec3 A = (a - C) * E / R3, D = b * E / R3; float dd = dot(D, D), ad = dot(A, D), h = ad * ad - dd * (dot(A, A) - 1.0); if (h > 0.0) { float t = (-ad - sqrt(h)) / dd; if (t < tSolid) { tSolid = t; what = 1; nS = normalize(E * ((A + D * t) / R3)); } }
    } else {
      float t = t0, lift = L * 0.70 + 0.004; for (int j = 0; j < 26; j++) { float d = height(a + b * t) - lift; if (d < 0.0015) break; t += d * 0.82; if (t > t1) break; }
      if (t < t1) { vec3 q = a + b * t - S; vec2 w = vec2(dot(q, tx), dot(q, ty)) / uEye.x; float hw = uEye.y / uEye.x; float d = drawn(w, sh, sd, hw);
        if (d < 0.0 && dot(q, n) > -0.3) { float e = 0.03; vec2 g = vec2(drawn(w + vec2(e, 0), sh, sd, hw) - d, drawn(w + vec2(0, e), sh, sd, hw) - d) / e; float edge = smoothstep(-0.20, 0.0, d); vec3 m = normalize(n + (tx * g.x + ty * g.y) * edge * 1.3); if (t < tSolid) { tSolid = t; what = 2; nS = m; gloss = 0.22; if (sh == 8) ink = vec3(0.86, 0.045, 0.12); if (sh == 9) ink = vec3(0.90, 0.40, 0.03); } } }
    }
  }
  float t = t0; bool in_ = false; for (int j = 0; j < 34; j++) { float d = height(a + b * t) - L; if (d < 0.0012) { in_ = true; break; } t += d * 0.80; if (t > t1) break; }
  if (!in_ && what == 0) { o = vec4(0); return; }

  vec3 col = vec3(0); float alpha = 0.0;
  if (L <= 0.0) { if (in_ && t < tSolid) { tSolid = t; what = 3; } }
  else if (in_) {
    // Through the coat, front to back.
    float jit = fract(52.9829189 * fract(dot(gl_FragCoord.xy, vec2(0.06711056, 0.00583715)))); float ds = L * 0.075; t += ds * jit;
    float fs = uMat == 0 ? 1.7 : uMat == 1 ? 2.3 : 2.1, fc = uMat == 0 ? 0.95 : uMat == 1 ? 1.25 : 0.55, lay = uMat == 0 ? 0.98 : uMat == 1 ? 1.15 : 0.0, small = smoothstep(46.0, 24.0, uMisc.w), amt = uMat == 0 ? mix(0.62, 0.22, small) : uMat == 1 ? 0.24 : 0.05;
    float seen = smoothstep(5.5, 1.5, lod(fs));                       // can this size show single hairs?
    for (int j = 0; j < 46; j++) {
      vec3 q = a + b * t; float H = height(q); if (t > tSolid) break; if (H < 0.0) { if (t < tSolid) { tSolid = t; what = 3; } break; } if (t > t1 || (H > L && j > 3)) break;
      float ln = 1.0; if (!hand) { float e = min(length(q - spot(-1.0)), length(q - spot(1.0))) / uEye.w; ln = mix(0.42, 1.0, smoothstep(0.9, 2.3, e)); if (uMat == 0) ln *= 1.0 - 0.30 * smoothstep(0.9, 0.2, length(vec2(q.x / 1.5, q.y + 0.16))) * step(0.0, q.z); }
      float h = H / (L * ln);
      if (h < 1.0) {
        vec3 n = normalAt(q); vec3 g = coat(q); g -= n * dot(g, n); g = normalize(g + 1e-4); vec3 root = q - n * H - g * (L * ln * lay * pow(h, 1.3)); vec2 u = unfold(normalize(root / core));
        vec4 g1 = grain(u, fc); float strand = grain(u, fs).r; if (uMat == 2) { vec2 a1 = vec2(u.x * 0.8 + u.y * 0.6, u.y * 0.8 - u.x * 0.6) + g1.b * 0.02, a2 = vec2(u.x * 0.3 - u.y * 0.95, u.y * 0.3 + u.x * 0.95) - g1.b * 0.02; strand = max(textureLod(uTex, a1 * vec2(0.55, 2.6), lod(1.9)).r, textureLod(uTex, a2 * vec2(0.55, 2.6), lod(1.9)).r); } float lock = g1.g; float tip = 1.0 - amt * (1.0 - lock) - (uMat == 2 ? 0.30 : 0.20) * (1.0 - g1.b);
        float d = smoothstep(0.0, 0.30, tip - h + (strand - 0.5) * (uMat == 2 ? 0.16 : 0.55)); d *= mix(1.0, smoothstep(0.30, 0.62, strand + 0.25 * (1.0 - h)), seen * 0.85);
        if (d > 0.004) {
          vec3 tng = uMat == 2 ? normalize(cross(n, vec3(strand - 0.5, g1.b - 0.5, lock - 0.5) + 0.02)) : normalize(n * (1.0 - 0.85 * h * min(lay, 1.0)) + g * (0.25 + 0.75 * h));
          vec3 N = uM * n, TT = uM * tng; float tl = dot(TT, KEY), tr = dot(TT, RIM); float dk = sqrt(max(0.0, 1.0 - tl * tl)), dr = sqrt(max(0.0, 1.0 - tr * tr));
          float occ = mix(0.20, 1.0, smoothstep(-0.05, 0.95, h / max(tip, 0.2))) * (uMat == 0 ? mix(mix(0.62, 1.06, lock), 0.96, small * 0.8) : uMat == 1 ? mix(0.80, 1.06, lock) : mix(0.84, 1.10, g1.b));
          float nk = clamp((dot(N, KEY) + 0.42) / 1.42, 0.0, 1.0), nr = clamp((dot(N, RIM) + 0.62) / 1.62, 0.0, 1.0);
          vec3 cc = colourAt(q); cc = pow(cc, vec3(1.55 - 0.70 * h)) * (uMat == 2 ? 0.97 + 0.07 * strand : mix(0.90 + 0.22 * strand, 1.02, small * 0.8)); vec3 hv = normalize(KEY + v), hr = normalize(RIM + v);
          float sk = pow(max(0.0, 1.0 - pow(dot(TT, hv), 2.0)), 22.0), sr = pow(max(0.0, 1.0 - pow(dot(TT, hr), 2.0)), 14.0);
          vec3 lit = cc * (KEYC * nk * mix(0.55, 1.0, dk) * 0.70 + RIMC * nr * nr * mix(0.6, 1.0, dr) * 0.95 + ambientOf(N) * 0.90) * occ + (KEYC * sk * nk * 0.10 + RIMC * sr * nr * 0.16) * occ * (uMat == 2 ? 0.3 : 1.0);
          float al = 1.0 - exp(-d * ds / L * 24.0); col += (1.0 - alpha) * al * lit; alpha += (1.0 - alpha) * al; if (alpha > 0.985) { alpha = 1.0; break; }
        }
      }
      t += ds; ds *= 1.018;
    }
  }
  if (what > 0 && alpha < 1.0) {
    vec3 q = a + b * tSolid, S;
    if (what == 3) S = L > 0.0 ? pow(colourAt(q), vec3(1.5)) * 0.30 * (KEYC * 0.4 + ambientOf(uM * normalAt(q))) : smoothSkin(q, v); else S = eyeColour(uM * nS, v, gloss, ink);
    col += (1.0 - alpha) * S; alpha = 1.0;
  }
  col = alpha > 0.0 ? col / alpha : col; col = 1.0 - exp(-col * 1.32); col = mix(vec3(dot(col, vec3(0.2126, 0.7152, 0.0722))), col, 1.14); col = pow(clamp(col, 0.0, 1.0), vec3(1.0 / 2.2));
  o = vec4(col * alpha, alpha);
}`;

// MARK: – The grain, one tile for everybody

/** r single hairs · g locks · b soft unevenness · a pores. Tiles, and has mipmaps. */
function tile(): Uint8Array {
  const n = 512, out = new Uint8Array(n * n * 4);
  const h = (x: number, y: number, k: number) => { let v = (Math.imul(x, 73856093) ^ Math.imul(y, 19349663) ^ Math.imul(k, 83492791)) >>> 0; v = Math.imul(v ^ (v >>> 15), 0x85ebca6b) >>> 0; v = Math.imul(v ^ (v >>> 13), 0xc2b2ae35) >>> 0; return ((v ^ (v >>> 16)) >>> 0) / 4294967296; };
  const value = (x: number, y: number, c: number, k: number) => { const fx = (x / n) * c, fy = (y / n) * c, i = Math.floor(fx), j = Math.floor(fy); let u = fx - i, w = fy - j; u = u * u * (3 - 2 * u); w = w * w * (3 - 2 * w); const g = (a: number, b: number) => h((a + c) % c, (b + c) % c, k); return (g(i, j) * (1 - u) + g(i + 1, j) * u) * (1 - w) + (g(i, j + 1) * (1 - u) + g(i + 1, j + 1) * u) * w; };
  const cell = (x: number, y: number, c: number, k: number) => { const fx = (x / n) * c, fy = (y / n) * c, i = Math.floor(fx), j = Math.floor(fy); let a = 9, b = 9; for (let q = -1; q <= 1; q++) for (let p = -1; p <= 1; p++) { const ci = (i + p + c) % c, cj = (j + q + c) % c; const dx = i + p + h(ci, cj, k) - fx, dy = j + q + h(ci, cj, k + 1) - fy; const d = Math.hypot(dx, dy); if (d < a) { b = a; a = d; } else if (d < b) b = d; } return [a, b]; };
  for (let y = 0; y < n; y++) for (let x = 0; x < n; x++) {
    const o = (y * n + x) * 4; const [a] = cell(x, y, 88, 3), [c] = cell(x, y, 15, 11), [p, p2] = cell(x, y, 34, 23);
    out[o] = 255 * Math.min(1, Math.max(0, 1.08 - a * 1.25)); out[o + 1] = 255 * Math.min(1, Math.max(0, 1.05 - c * 1.05));
    out[o + 2] = 255 * (value(x, y, 5, 31) * 0.5 + value(x, y, 11, 37) * 0.3 + value(x, y, 23, 41) * 0.2); out[o + 3] = 255 * Math.min(1, (p2 - p) * 2.6);
  }
  return out;
}

const lin = (c: number) => (c <= 0.04045 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4));
const hexLin = (h: number): [number, number, number] => [lin(((h >> 16) & 255) / 255), lin(((h >> 8) & 255) / 255), lin((h & 255) / 255)];

class Painter {
  readonly canvas = document.createElement("canvas");
  private gl: WebGL2RenderingContext | null = null; private u: Record<string, WebGLUniformLocation | null> = {}; private ok = false;
  constructor() {
    this.canvas.width = 640; this.canvas.height = 640;
    const gl = this.canvas.getContext("webgl2", { alpha: true, premultipliedAlpha: true, antialias: false, depth: false, powerPreference: "high-performance" }); if (!gl) return;
    const sh = (t: number, s: string) => { const x = gl.createShader(t)!; gl.shaderSource(x, s); gl.compileShader(x); if (!gl.getShaderParameter(x, gl.COMPILE_STATUS)) console.error("mochi3d", gl.getShaderInfoLog(x)); return x; };
    const pr = gl.createProgram()!; gl.attachShader(pr, sh(gl.VERTEX_SHADER, "#version 300 es\nvoid main(){vec2 p=vec2(gl_VertexID==1?3.:-1.,gl_VertexID==2?3.:-1.);gl_Position=vec4(p,0,1);}")); gl.attachShader(pr, sh(gl.FRAGMENT_SHADER, FRAG)); gl.linkProgram(pr);
    if (!gl.getProgramParameter(pr, gl.LINK_STATUS)) { console.error("mochi3d", gl.getProgramInfoLog(pr)); return; }
    gl.useProgram(pr); for (const k of ["uBox", "uM", "uSq", "uEye", "uShape", "uBase", "uTint", "uMisc", "uMat", "uTex"]) this.u[k] = gl.getUniformLocation(pr, k);
    gl.bindVertexArray(gl.createVertexArray()); gl.bindTexture(gl.TEXTURE_2D, gl.createTexture()); gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA8, 512, 512, 0, gl.RGBA, gl.UNSIGNED_BYTE, tile()); gl.generateMipmap(gl.TEXTURE_2D);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR_MIPMAP_LINEAR); gl.enable(gl.BLEND); gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA); gl.enable(gl.SCISSOR_TEST); this.gl = gl; this.ok = true;
  }
  paint(e: BotEngine, x: CanvasRenderingContext2D, W: number, H: number, material: Material): boolean {
    const gl = this.gl; if (!gl || !this.ok) return false;
    const m = x.getTransform(), scale = Math.hypot(m.a, m.b) || 1; const want = W * scale, ss = want < 90 ? 4 : want < 520 ? 2 : want < 900 ? 1.35 : 1, k = scale * ss;
    const w = Math.ceil(W * k), h = Math.ceil(H * k); if (w > this.canvas.width || h > this.canvas.height) { this.canvas.width = Math.max(w, this.canvas.width); this.canvas.height = Math.max(h, this.canvas.height); }
    const CH = this.canvas.height; gl.viewport(0, CH - h, w, h); gl.scissor(0, CH - h, w, h); gl.clearColor(0, 0, 0, 0); gl.clear(gl.COLOR_BUFFER_BIT);
    const R = W * 0.3, rx = R * 1.14, ry = R * 0.88, cx = W / 2 + e.ox * R, cy = H / 2 + e.particleOverhang / 2 + e.oy * R + R * 0.06, now = performance.now() / 1000;
    const base = e.bodyColor ? (e.bodyColor.map((c) => Math.min(0.92, lin(c) * 0.92 + 0.02)) as [number, number, number]) : hexLin(BASE[material]);
    gl.uniform1i(this.u.uMat, MATERIALS.indexOf(material)); gl.uniform3fv(this.u.uBase, base); const col = e.col.map(lin); gl.uniform4f(this.u.uTint, col[0], col[1], col[2], e.bodyColor ? e.tint * 0.35 : e.tint);
    const dress = e.bodyColor ? 0.28 : 0.60; gl.uniform4f(this.u.uMisc, Math.min(1, dress + Math.max(e.blush, e.tint * 0.5) * 0.45), now % 1000, e.isMini ? 1 : 0, W * scale * 0.3);

    // Hands, behind him: where drawHandsBehind puts them, wave included.
    if (e.hands > 0.01 && !e.isMini && R > 14) {
      const hw = 0.3 * ry * e.hands, hh = 0.26 * ry * e.hands, bw = rx * e.sx, bh = ry * e.sy, wav = now >= e.waveStart && e.waveStart > 0 && now < e.waveUntil, wt = now - e.waveStart;
      for (const sd of [-1, 1]) {
        let lx = sd * bw * 1.08, ly = bh * 0.7, rot = 0;
        if (sd > 0 && wav) { const r = 1 - Math.pow(1 - Math.min(1, wt / 0.18), 3), tx = bw * 1.1 + Math.cos(13 * wt) * 0.12 * ry, ty = -bh * 0.15 - Math.sin(13 * wt) * 0.28 * ry; lx += (tx - lx) * r; ly += (ty - ly) * r; rot = (-0.5 + Math.sin(13 * wt) * 0.35) * r; }
        else if (sd < 0 && wav) ly += Math.sin(6 * wt) * 0.08 * ry;
        const c = Math.cos(e.tilt), s = Math.sin(e.tilt);
        gl.uniform4f(this.u.uBox, (cx + c * lx - s * ly) * k, (cy + s * lx + c * ly) * k, R * k, CH); gl.uniform4f(this.u.uSq, 1, 1, rot, 1); gl.uniform4f(this.u.uEye, (hw / R) * 1.06, (hh / R) * 1.06, 1, 1); gl.uniformMatrix3fv(this.u.uM, false, [1, 0, 0, 0, 1, 0, 0, 0, 1]); gl.drawArrays(gl.TRIANGLES, 0, 3);
      }
    }
    // The body turns for real: yaw about y, pitch about x, the dizzy roll all the way over.
    const cy_ = Math.cos(e.yaw), sy_ = Math.sin(e.yaw), pt = e.pitch + e.roll, cp = Math.cos(pt), sp = Math.sin(pt);
    let shape: EyeShape = e.eyeOverride ?? e.cfg.eye; if (e.isDancing && e.dancingLevel > 0.15 && !e.isMini && (e.state === "idle" || e.state === "finished")) shape = "happy";
    const id = SHAPES.indexOf(shape), mult = (e.isMini ? 1.7 : 1) * e.eyeTrim * e.es, ew = 0.25 * mult, eh = 0.27 * mult;
    gl.uniform4f(this.u.uBox, cx * k, cy * k, R * k, CH); // At rest he still breathes, a little; asleep the engine already does it.
    const br = e.cfg.breathes ? 0 : Math.sin(now * 1.75) * 0.011; gl.uniform4f(this.u.uSq, e.sx * (1 - br * 0.45), e.sy * (1 + br), e.tilt, 0); gl.uniform4f(this.u.uEye, ew, eh, e.open, ew * 0.66); gl.uniform2i(this.u.uShape, id, id);
    gl.uniformMatrix3fv(this.u.uM, false, [cy_, 0, -sy_, -sy_ * sp, cp, -cy_ * sp, sy_ * cp, sp, cy_ * cp]); gl.drawArrays(gl.TRIANGLES, 0, 3);
    const q = x.imageSmoothingQuality; x.imageSmoothingQuality = ss > 2 ? "high" : q; x.drawImage(this.canvas, 0, 0, w, h, 0, 0, w / k, h / k); x.imageSmoothingQuality = q; look.frames++; return true;
  }
}

let painter: Painter | null = null;
/** Draws hands, body and face in 3D. False means "not mine": glass, the mailbox, or no material chosen. */
export function draw3D(e: BotEngine, x: CanvasRenderingContext2D, W: number, H: number): boolean {
  if (!look.material || e.morph > 0.02 || e.waterLevel !== null || e.jarvis) return false;
  painter ??= new Painter(); return painter.paint(e, x, W, H, look.material);
}
