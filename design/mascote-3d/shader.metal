// Path tracer for the mascot's material study. Compiled at run time by
// render.swift, so it needs no Metal toolchain.
//
// Four things live in the scene, one instance each: the body (triangles), the
// eyes (triangles), the table (triangles) and the fibres (round curves).

#include <metal_stdlib>
#include <metal_raytracing>
using namespace metal;
using namespace raytracing;

constant uint MASK_BODY = 1, MASK_EYES = 2, MASK_GROUND = 4, MASK_HAIR = 8;
constant int STYLE_FUR = 0, STYLE_VELVET = 1, STYLE_FELT = 2, STYLE_SKIN = 3, STYLE_MOCHI = 4, STYLE_CLAY = 5;

struct Light { float4 pos, u, v, n, emit; };          // u, v: half-extents; emit.w: pick probability

struct Uniforms {
    float4 camPos, camRight, camUp, camFwd;           // camPos.w lens radius, camFwd.w focus distance
    float4 frame;                                     // tan half fov (y), aspect, shiftX, shiftY
    float4 base;                                      // body colour, linear
    float4 blush;                                     // blush colour, w strength
    float4 eyeL, eyeR;                                // centre, w radius
    float4 eyeDir;                                    // where the eyes look
    uint4  dim;                                       // width, height, sample, seed
    int4   opt;                                       // style, cutout, max depth, control points per strand
    float4 hair;                                      // beta m, beta n, tilt, -
    float4 misc;                                      // ground y, env gain, -, -
    Light  lights[3];
};

struct Dent { float4 c; float4 n; float4 u; };        // fingerprints: centre+radius, normal+depth, up+kind

// MARK: - Random numbers

struct Rng { uint s; };
inline uint pcg(uint v) { uint st = v * 747796405u + 2891336453u; uint w = ((st >> ((st >> 28) + 4)) ^ st) * 277803737u; return (w >> 22) ^ w; }
inline float rnd(thread Rng& r) { r.s = r.s * 747796405u + 2891336453u; uint w = ((r.s >> ((r.s >> 28) + 4)) ^ r.s) * 277803737u; w = (w >> 22) ^ w; return min(float(w >> 8) * 5.9604645e-8f, 0.99999994f); }
inline float2 rnd2(thread Rng& r) { float a = rnd(r); return float2(a, rnd(r)); }

// MARK: - Noise

inline float h3(int3 p) { uint h = uint(p.x) * 73856093u ^ uint(p.y) * 19349663u ^ uint(p.z) * 83492791u; return float(pcg(h) >> 8) * 5.9604645e-8f; }
float vnoise(float3 p) {
    float3 f0 = floor(p); int3 i = int3(f0); float3 f = p - f0; f = f * f * f * (f * (f * 6 - 15) + 10);
    float a = mix(mix(mix(h3(i), h3(i + int3(1,0,0)), f.x), mix(h3(i + int3(0,1,0)), h3(i + int3(1,1,0)), f.x), f.y),
                  mix(mix(h3(i + int3(0,0,1)), h3(i + int3(1,0,1)), f.x), mix(h3(i + int3(0,1,1)), h3(i + int3(1,1,1)), f.x), f.y), f.z);
    return a * 2 - 1;
}
float fbm(float3 p, int oct) { float a = 0.5, s = 0; for (int i = 0; i < oct; i++) { s += a * vnoise(p); p = p * 2.03 + 17.1; a *= 0.5; } return s; }
// Distance to the nearest feature point and to the border between the two nearest.
float2 cells(float3 p) {
    float3 f0 = floor(p); int3 i = int3(f0); float3 f = p - f0; float a = 9, b = 9;
    for (int x = -1; x <= 1; x++) for (int y = -1; y <= 1; y++) for (int z = -1; z <= 1; z++) {
        int3 o = int3(x, y, z); int3 q = i + o;
        float3 c = float3(o) + float3(h3(q), h3(q + 57), h3(q + 113)) - f;
        float d = dot(c, c); if (d < a) { b = a; a = d; } else if (d < b) b = d;
    }
    return float2(sqrt(a), sqrt(b) - sqrt(a));
}

// MARK: - Sampling helpers

inline void basis(float3 n, thread float3& t, thread float3& b) {
    float s = n.z >= 0 ? 1.0 : -1.0; float a = -1.0 / (s + n.z); float c = n.x * n.y * a;
    t = float3(1 + s * n.x * n.x * a, s * c, -s * n.x); b = float3(c, s + n.y * n.y * a, -n.y);
}
inline float3 cosine(float3 n, float2 u) {
    float r = sqrt(u.x), p = 2 * M_PI_F * u.y; float3 t, b; basis(n, t, b);
    return normalize(t * (r * cos(p)) + b * (r * sin(p)) + n * sqrt(max(0.0, 1 - u.x)));
}
inline float lum(float3 c) { return dot(c, float3(0.2126, 0.7152, 0.0722)); }
inline float mis(float a, float b) { float a2 = a * a; return a2 / max(a2 + b * b, 1e-20); }

// GGX, visible normals (Heitz 2018).
inline float ggxD(float nh, float a) { float a2 = a * a; float d = nh * nh * (a2 - 1) + 1; return a2 / (M_PI_F * d * d); }
inline float ggxG1(float nv, float a) { float a2 = a * a; return 2 * nv / (nv + sqrt(a2 + (1 - a2) * nv * nv)); }
inline float3 ggxH(float3 n, float3 v, float a, float2 u) {
    float3 t, b; basis(n, t, b);
    float3 V = float3(dot(v, t), dot(v, b), dot(v, n));
    float3 Vh = normalize(float3(a * V.x, a * V.y, V.z));
    float l = Vh.x * Vh.x + Vh.y * Vh.y;
    float3 T1 = l > 0 ? float3(-Vh.y, Vh.x, 0) / sqrt(l) : float3(1, 0, 0); float3 T2 = cross(Vh, T1);
    float r = sqrt(u.x), p = 2 * M_PI_F * u.y; float t1 = r * cos(p), t2 = r * sin(p);
    float s = 0.5 * (1 + Vh.z); t2 = (1 - s) * sqrt(max(0.0, 1 - t1 * t1)) + s * t2;
    float3 Nh = t1 * T1 + t2 * T2 + sqrt(max(0.0, 1 - t1 * t1 - t2 * t2)) * Vh;
    float3 H = normalize(float3(a * Nh.x, a * Nh.y, max(1e-6, Nh.z)));
    return normalize(t * H.x + b * H.y + n * H.z);
}
inline float schlick(float c, float f0) { float m = clamp(1 - c, 0.0f, 1.0f); float m2 = m * m; return f0 + (1 - f0) * m2 * m2 * m; }

// MARK: - The room

// What the camera sees behind the table: a room at dusk, already out of focus.
// Painted rather than sampled, so the bokeh is smooth instead of noisy.
float3 room(float3 d, constant Uniforms& U) {
    float x = dot(d, U.camRight.xyz) / dot(d, U.camFwd.xyz), y = dot(d, U.camUp.xyz) / dot(d, U.camFwd.xyz);
    x /= U.frame.x * U.frame.y; y /= U.frame.x;                     // -1…1 across the frame
    float3 c = mix(float3(0.030, 0.026, 0.026), float3(0.075, 0.058, 0.046), smoothstep(-1.2, 1.2, y));
    c += float3(0.30, 0.36, 0.42) * 0.55 * exp(-pow((x + 1.05) / 0.42, 2.0)) * smoothstep(-0.35, 0.55, y);
    c += float3(0.55, 0.27, 0.10) * 0.42 * exp(-(pow((x - 0.72) / 0.34, 2.0) + pow((y - 0.42) / 0.55, 2.0)));
    c += float3(0.05, 0.10, 0.05) * 0.55 * exp(-(pow((x + 0.50) / 0.20, 2.0) + pow((y - 0.10) / 0.60, 2.0)));
    for (int i = 0; i < 34; i++) {
        float a = h3(int3(i, 3, 1)), b = h3(int3(i, 7, 2)), e = h3(int3(i, 11, 5)), g = h3(int3(i, 13, 9));
        float2 p = float2(mix(-1.05, 1.05, a), mix(-0.05, 0.95, b)); float R = mix(0.045, 0.105, e);
        float2 q = float2((x - p.x) * U.frame.y, y - p.y); float r = length(q) / R;
        float disc = 1 - smoothstep(0.90, 1.04, r); disc *= 0.72 + 0.42 * smoothstep(0.55, 0.98, r);
        float3 k = mix(float3(1.0, 0.52, 0.18), float3(1.0, 0.80, 0.52), g); if (g > 0.86) k = float3(0.45, 0.70, 1.0);
        c += k * disc * mix(0.06, 0.60, e * b);
    }
    return c;
}
// What everything else sees: the same room as soft, wide light.
float3 ambient(float3 d, constant Uniforms& U) {
    float3 up = mix(float3(0.10, 0.075, 0.060), float3(0.40, 0.40, 0.42), smoothstep(-0.5, 0.9, d.y));
    float side = dot(d, U.camRight.xyz);
    up += float3(0.34, 0.38, 0.42) * 0.5 * smoothstep(0.1, 1.0, -side) + float3(0.42, 0.24, 0.12) * 0.5 * smoothstep(0.2, 1.0, side);
    return up * U.misc.y;
}
// The key light is a window, so what the wet eyes reflect is a window.
inline float3 lightEmit(int i, float2 st, constant Uniforms& U) {
    float3 e = U.lights[i].emit.xyz;
    if (i == 0) { float2 a = abs(st); if (min(a.x, a.y) < 0.045 || max(a.x, a.y) > 0.97) return e * 0.02; }
    return e;
}

// MARK: - Hair (Chiang et al. 2016, after pbrt)

struct Fibre { float sinO, cosO, phiO, gammaO, gammaT, s; float v[4]; float3 ap[4]; float3 t, y, z; };

inline float logI0(float x) { return x > 12 ? x + 0.5 * (-log(2 * M_PI_F) + log(1 / x) + 1 / (8 * x)) : 0; }
inline float I0(float x) { float v = 0, x2 = 1, f = 1, f4 = 1; for (int i = 0; i < 10; i++) { if (i > 1) f *= i; v += x2 / (f4 * f * f); x2 *= x * x; f4 *= 4; } return v; }
inline float Mp(float ci, float co, float si, float so, float v) {
    float a = ci * co / v, b = si * so / v;
    if (v <= 0.1) { float l = a > 12 ? logI0(a) : log(max(I0(a), 1e-20)); return exp(l - b - 1 / v + 0.6931f + log(1 / (2 * v))); }
    return exp(-b) * I0(a) / (sinh(1 / v) * 2 * v);
}
inline float logisticCdf(float x, float s) { return 1 / (1 + exp(-x / s)); }
inline float Np(float phi, int p, float s, float gO, float gT) {
    float d = phi - (2 * p * gT - 2 * gO + p * M_PI_F);
    d = d - 2 * M_PI_F * floor((d + M_PI_F) / (2 * M_PI_F));
    float x = abs(d); float e = exp(-x / s); float l = e / (s * (1 + e) * (1 + e));
    return l / (logisticCdf(M_PI_F, s) - logisticCdf(-M_PI_F, s));
}
inline float frD(float c, float eta) {
    c = clamp(c, 0.0f, 1.0f); float s2 = (1 - c * c) / (eta * eta); if (s2 >= 1) return 1; float ct = sqrt(1 - s2);
    float a = (eta * c - ct) / (eta * c + ct), b = (c - eta * ct) / (c + eta * ct); return 0.5 * (a * a + b * b);
}
Fibre makeFibre(float3 wo, float3 t, float3 n, float3 color, float bm, float bn) {
    Fibre F; const float eta = 1.55; F.t = t; F.sinO = clamp(dot(wo, t), -1.0f, 1.0f); F.cosO = sqrt(max(0.0, 1 - F.sinO * F.sinO));
    float3 y = wo - t * F.sinO; float ly = length(y); if (ly < 1e-5) { float3 b; basis(t, y, b); ly = 1; } F.y = y / ly; F.z = cross(t, F.y);
    F.phiO = 0; float3 np = normalize(n - t * dot(n, t));
    float h = clamp(dot(np, F.z), -0.999f, 0.999f); F.gammaO = asin(h);
    float etap = sqrt(eta * eta - F.sinO * F.sinO) / max(F.cosO, 1e-4); float sgT = clamp(h / etap, -1.0f, 1.0f); float cgT = sqrt(1 - sgT * sgT); F.gammaT = asin(sgT);
    float sT = F.sinO / eta, cT = sqrt(1 - sT * sT);
    float bn2 = bn * bn; float k = 5.969 - 0.215 * bn + 2.532 * bn2 - 10.73 * bn2 * bn + 5.574 * bn2 * bn2 + 0.245 * bn2 * bn2 * bn;
    float3 sa = log(clamp(color, 0.002, 0.995)) / k; sa *= sa;
    float3 T = exp(-sa * (2 * cgT / cT));
    float f = frD(F.cosO * sqrt(1 - h * h), eta);
    F.ap[0] = f; F.ap[1] = (1 - f) * (1 - f) * T; F.ap[2] = F.ap[1] * T * f; F.ap[3] = F.ap[2] * f * T / (1 - T * f);
    float v = 0.726 * bm + 0.812 * bm * bm + 3.7 * pow(bm, 20.0f); v *= v; F.v[0] = v; F.v[1] = 0.25 * v; F.v[2] = 4 * v; F.v[3] = 4 * v;
    F.s = 0.626657069f * (0.265 * bn + 1.194 * bn2 + 5.372 * pow(bn, 22.0f));
    return F;
}
// Returns f·|cos| and the pdf.
float3 fibreEval(thread const Fibre& F, float3 wi, thread float& pdf) {
    float si = clamp(dot(wi, F.t), -1.0f, 1.0f), ci = sqrt(max(0.0, 1 - si * si));
    float phi = atan2(dot(wi, F.z), dot(wi, F.y));
    float3 f = 0; pdf = 0; float sum = 0; for (int p = 0; p < 4; p++) sum += lum(F.ap[p]);
    for (int p = 0; p < 4; p++) {
        float m = Mp(ci, F.cosO, si, F.sinO, F.v[p]);
        float n = p < 3 ? Np(phi, p, F.s, F.gammaO, F.gammaT) : 0.5 * M_1_PI_F;
        f += m * n * F.ap[p]; pdf += m * n * lum(F.ap[p]) / sum;
    }
    return f;
}
float3 fibreSample(thread const Fibre& F, thread Rng& r) {
    float sum = 0; for (int p = 0; p < 4; p++) sum += lum(F.ap[p]);
    float u = rnd(r) * sum; int p = 0; for (; p < 3; p++) { u -= lum(F.ap[p]); if (u < 0) break; }
    float2 a = rnd2(r); float v = F.v[p]; float ct = 1 + v * log(max(a.x, 1e-5) + (1 - a.x) * exp(-2 / v));
    float st = sqrt(max(0.0, 1 - ct * ct)); float si = clamp(-ct * F.sinO + st * cos(2 * M_PI_F * a.y) * F.cosO, -1.0f, 1.0f); float ci = sqrt(1 - si * si);
    float dphi; float uu = rnd(r);
    if (p < 3) {
        float k = logisticCdf(M_PI_F, F.s) - logisticCdf(-M_PI_F, F.s);
        float x = -F.s * log(max(1 / (uu * k + logisticCdf(-M_PI_F, F.s)) - 1, 1e-12)); x = clamp(x, -M_PI_F, M_PI_F);
        dphi = 2 * p * F.gammaT - 2 * F.gammaO + p * M_PI_F + x;
    } else dphi = 2 * M_PI_F * uu;
    return normalize(F.t * si + F.y * (ci * cos(dphi)) + F.z * (ci * sin(dphi)));
}

// MARK: - Surfaces

struct Surf { float3 albedo; float rough, f0; float3 radius; bool sss; float3 n; float fuzz; };

float blushAt(float3 p) {
    float ax = abs(p.x) - 0.665; float dy = p.y + 0.235; float d = (ax * ax) / 0.036 + (dy * dy) / 0.0145;
    return exp(-d) * smoothstep(0.1, 0.45, p.z);
}
float3 bodyColor(float3 p, constant Uniforms& U) { return mix(U.base.xyz, U.blush.xyz, clamp(blushAt(p) * U.blush.w, 0.0f, 1.0f)); }

// Fine relief, in scene units, for the smooth materials.
float relief(float3 p, int style, device const Dent* dents, uint nd) {
    if (style == STYLE_CLAY) {
        float h = 0.0040 * fbm(p * 9, 3) + 0.0011 * fbm(p * 60, 3) + 0.0006 * vnoise(p * float3(140, 190, 140));
        for (uint i = 0; i < nd; i++) {
            float3 q = p - dents[i].c.xyz; float R = dents[i].c.w; float d2 = dot(q, q); if (d2 > R * R) continue;
            float3 n = dents[i].n.xyz, u = dents[i].u.xyz, v = cross(n, u);
            float x = dot(q, v) / R, y = dot(q, u) / R; float w = vnoise(p * 7 + float(i));
            float r = dents[i].u.w > 0.5 ? length(float2(x * 1.25, y * 0.9 + 0.22)) + 0.10 * w : length(float2(x, (y + 0.55) * 0.62)) + 0.13 * w;
            float edge = 1 - smoothstep(0.55, 0.98, sqrt(d2) / R);
            float broken = smoothstep(-0.55, 0.25, vnoise(p * 26 + float(i) * 3.1));
            h += 0.00105 * edge * broken * sin(r * R / 0.0175 * 2 * M_PI_F) * dents[i].n.w;
        }
        return h;
    }
    if (style == STYLE_SKIN) {
        float2 c = cells(p * 46 + 0.6 * fbm(p * 22, 2)); float2 c2 = cells(p * 118);
        float pores = smoothstep(0.0, 0.26, c.y) * 0.0034 + smoothstep(0.0, 0.25, c2.y) * 0.0009;
        return pores + 0.0040 * fbm(p * 6, 3);
    }
    if (style == STYLE_MOCHI) return 0.0075 * fbm(p * 5.5, 3) + 0.0016 * fbm(p * 38, 3) + 0.0007 * vnoise(p * 210);
    return 0;
}
float3 bump(float3 p, float3 n, int style, device const Dent* dents, uint nd) {
    const float e = 0.0011; float h = relief(p, style, dents, nd); float3 t, b; basis(n, t, b);
    float dx = (relief(p + t * e, style, dents, nd) - h) / e, dy = (relief(p + b * e, style, dents, nd) - h) / e;
    return normalize(n - t * dx - b * dy);
}

Surf bodySurface(float3 p, float3 n, constant Uniforms& U, device const Dent* dents, uint nd) {
    Surf s; int style = U.opt.x; s.albedo = bodyColor(p, U); s.rough = 0.5; s.f0 = 0.04; s.sss = false; s.radius = 0.05; s.n = n; s.fuzz = 0;
    if (style <= STYLE_FELT) { s.albedo *= style == STYLE_FELT ? 0.92 : 0.80; s.rough = 0.9; s.f0 = 0.0; return s; }
    s.n = bump(p, n, style, dents, nd);
    if (style == STYLE_CLAY) {
        float m = fbm(p * 3.1, 3); s.albedo *= 1 + 0.07 * m; s.albedo = mix(s.albedo, s.albedo * float3(0.93, 0.90, 0.86), smoothstep(0.1, 0.5, fbm(p * 13 + 5, 3)));
        s.rough = 0.42 + 0.10 * vnoise(p * 17); s.f0 = 0.035; s.sss = true; s.radius = float3(0.026, 0.017, 0.011);
    } else if (style == STYLE_SKIN) {
        float m = fbm(p * 4.2, 4); s.albedo *= mix(float3(1), float3(0.96, 0.84, 0.80), smoothstep(-0.25, 0.45, m));
        float spots = smoothstep(0.17, 0.10, cells(p * 7.5 + 3).x) * smoothstep(0.1, 0.8, p.y + 0.3); s.albedo *= mix(float3(1), float3(0.80, 0.66, 0.55), spots * 0.55);
        s.rough = 0.33 + 0.08 * vnoise(p * 30); s.f0 = 0.036; s.sss = true; s.radius = float3(0.105, 0.058, 0.038);
    } else {
        s.rough = 0.36 + 0.12 * vnoise(p * 9); s.f0 = 0.036; s.sss = true; s.radius = float3(0.62, 0.46, 0.33);
        // Rice flour: thick in patches, thin where a finger would have rubbed it off.
        float f = fbm(p * 2.7 + 4, 4) + 0.35 * fbm(p * 24, 3) + 0.22 * vnoise(p * 150) + 0.20 * n.y;
        s.fuzz = smoothstep(0.06, 0.70, f) * 0.62;
    }
    return s;
}

Surf eyeSurface(float3 p, thread float3& n, constant Uniforms& U) {
    Surf s; s.sss = false; s.radius = 0; s.f0 = 0.045; s.rough = 0.035; s.n = n; s.fuzz = 0;
    float3 c = p.x < 0 ? U.eyeL.xyz : U.eyeR.xyz; float r = p.x < 0 ? U.eyeL.w : U.eyeR.w;
    float3 q = (p - c) / r; float3 d = normalize(U.eyeDir.xyz); float3 t, b; basis(d, t, b);
    float2 e = float2(dot(q, t), dot(q, b)); float a = length(e); float th = atan2(e.y, e.x);
    float streak = 0.55 + 0.45 * vnoise(float3(th * 9, a * 3, 2)) + 0.25 * vnoise(float3(th * 31, a * 5, 9));
    float3 iris = mix(float3(0.026, 0.012, 0.006), float3(0.008, 0.005, 0.004), smoothstep(0.55, 0.92, a)) * streak;
    iris *= 0.55 + 1.5 * smoothstep(0.2, -0.9, e.y * 0.8 + e.x * -0.5 + q.y);       // light gathered opposite the window
    float3 col = mix(float3(0.0025), iris, smoothstep(0.60, 0.70, a)); col = mix(col, float3(0.006, 0.004, 0.004), smoothstep(0.86, 0.96, a));
    s.albedo = col; return s;
}

Surf groundSurface(float3 p, constant Uniforms& U) {
    Surf s; s.sss = false; s.radius = 0; s.fuzz = 0; s.f0 = 0.04;
    float w = 1.55; float zz = p.z * 0.98 + p.x * 0.17, xx = p.x * 0.98 - p.z * 0.17; float id = floor(zz / w + 0.36); float f = zz / w + 0.36 - id;
    float3 q = float3(xx * 0.55 + id * 7.3, zz * 5.5, id * 3.7);
    float ring = fbm(q * float3(1, 1.1, 1) + 0.9 * fbm(q * float3(0.7, 0.5, 1), 2), 4);
    float fine = fbm(float3(xx * 3.2, zz * 62, id), 3); float pore = smoothstep(0.32, 0.62, vnoise(float3(xx * 9, zz * 120, id * 5)));
    float3 c = mix(float3(0.205, 0.100, 0.046), float3(0.400, 0.225, 0.115), clamp(0.5 + 0.95 * ring + 0.35 * fine, 0.0f, 1.0f));
    c *= 0.86 + 0.24 * h3(int3(int(id), 5, 2)); c *= 1 - 0.38 * pore; float gap = smoothstep(0.012, 0.004, min(f, 1 - f)); c *= 1 - 0.85 * gap;
    s.albedo = c; s.rough = clamp(0.38 + 0.12 * fine + 0.2 * pore, 0.16f, 0.9f);
    float bx = 0.05 * fine + 0.03 * pore; s.n = normalize(float3(0.02 * ring, 1, bx));
    if (U.opt.x == STYLE_MOCHI) {                                                   // spilt flour
        float d = length(p.xz * float2(0.86, 1.05)); float m = fbm(p * 5.2 + 2, 4) + 0.5 * vnoise(p * 95) + 0.35 * vnoise(p * 230);
        float k = smoothstep(0.0, 0.5, m + mix(0.62, -0.75, smoothstep(0.95, 2.35, d))); s.albedo = mix(s.albedo, float3(0.86, 0.84, 0.80), k * 0.92); s.rough = mix(s.rough, 0.95, k);
    }
    return s;
}

// MARK: - The kernel

typedef intersector<triangle_data, curve_data, instancing> Isect;
typedef intersection_result<triangle_data, curve_data, instancing> Hit;

inline void setup(thread Isect& I) {
    I.assume_geometry_type(geometry_type::triangle | geometry_type::curve); I.assume_curve_type(curve_type::round);
    I.assume_curve_basis(curve_basis::catmull_rom); I.assume_curve_control_point_count(4); I.force_opacity(forced_opacity::opaque);
}
inline float3 interp(device const packed_float3* N, device const uint* I, uint prim, float2 bc) {
    return normalize(float3(N[I[prim * 3]]) * (1 - bc.x - bc.y) + float3(N[I[prim * 3 + 1]]) * bc.x + float3(N[I[prim * 3 + 2]]) * bc.y);
}

kernel void trace(instance_acceleration_structure scene [[buffer(0)]],
                  constant Uniforms& U [[buffer(1)]],
                  device float4* accum [[buffer(2)]],
                  device const packed_float3* bodyN [[buffer(3)]], device const uint* bodyI [[buffer(4)]],
                  device const packed_float3* eyeN [[buffer(5)]], device const uint* eyeI [[buffer(6)]],
                  device const float4* cps [[buffer(7)]], device const uint* segs [[buffer(8)]],
                  device const packed_float3* strandCol [[buffer(9)]],
                  device const Dent* dents [[buffer(10)]], constant uint& nd [[buffer(11)]],
                  constant uint2& origin [[buffer(12)]],
                  uint2 gid [[thread_position_in_grid]])
{
    uint2 px = gid + origin; if (px.x >= U.dim.x || px.y >= U.dim.y) return;
    Rng rng; rng.s = pcg(px.x + pcg(px.y + pcg(U.dim.z + U.dim.w * 7919u)));
    Isect I; setup(I);

    // Camera: a thin lens, gaussian-ish pixel filter.
    float2 j = rnd2(rng); float fr = 0.62 * sqrt(-2 * log(max(1 - j.x, 1e-4))) * 0.55; float2 jit = fr * float2(cos(2 * M_PI_F * j.y), sin(2 * M_PI_F * j.y));
    float2 ndc = float2((px.x + 0.5 + jit.x) / U.dim.x * 2 - 1, 1 - (px.y + 0.5 + jit.y) / U.dim.y * 2) + U.frame.zw;
    float3 dir = normalize(U.camFwd.xyz + U.camRight.xyz * (ndc.x * U.frame.x * U.frame.y) + U.camUp.xyz * (ndc.y * U.frame.x));
    float3 focus = U.camPos.xyz + dir * (U.camFwd.w / dot(dir, U.camFwd.xyz));
    float2 lu = rnd2(rng); float lr = U.camPos.w * sqrt(lu.x), lp = 2 * M_PI_F * lu.y;
    float3 org = U.camPos.xyz + U.camRight.xyz * (lr * cos(lp)) + U.camUp.xyz * (lr * sin(lp)); dir = normalize(focus - org);

    float3 L = 0, T = 1; float pdfB = 0; bool camera = true; float alpha = 1; int style = U.opt.x; bool cut = U.opt.y != 0;
    const uint all = MASK_BODY | MASK_EYES | MASK_HAIR | (cut ? 0u : MASK_GROUND);
    ray r; r.origin = org; r.direction = dir; r.min_distance = 0; r.max_distance = INFINITY;
    float clampV = 12;

    for (int depth = 0; depth < U.opt.z; depth++) {
        Hit h = I.intersect(r, scene, all);
        float tHit = h.type == intersection_type::none ? INFINITY : h.distance;

        // Lights are not geometry: they are only ever met by a bounced ray.
        if (!camera) {
            int li = -1; float2 st = 0;
            for (int i = 0; i < 3; i++) {
                float dn = dot(r.direction, U.lights[i].n.xyz); if (dn >= -1e-5) continue;
                float t = dot(U.lights[i].pos.xyz - r.origin, U.lights[i].n.xyz) / dn; if (t <= 0 || t >= tHit) continue;
                float3 q = r.origin + r.direction * t - U.lights[i].pos.xyz;
                float a = dot(q, U.lights[i].u.xyz) / dot(U.lights[i].u.xyz, U.lights[i].u.xyz), b = dot(q, U.lights[i].v.xyz) / dot(U.lights[i].v.xyz, U.lights[i].v.xyz);
                if (abs(a) > 1 || abs(b) > 1) continue;
                tHit = t; li = i; st = float2(a, b);
            }
            if (li >= 0) {
                float area = 4 * length(U.lights[li].u.xyz) * length(U.lights[li].v.xyz);
                float pl = U.lights[li].emit.w * tHit * tHit / (area * max(1e-4, -dot(r.direction, U.lights[li].n.xyz)));
                L += min(T * lightEmit(li, st, U) * mis(pdfB, pl), clampV); break;
            }
        }
        if (h.type == intersection_type::none) {
            if (camera) { if (cut) { alpha = 0; } else L += room(r.direction, U); }
            else L += min(T * ambient(r.direction, U), clampV);
            break;
        }

        float3 p = r.origin + r.direction * h.distance; float3 wo = -r.direction;
        bool isHair = h.type == intersection_type::curve;

        // One light, picked by power.
        int li = 0; { float u = rnd(rng); for (; li < 2; li++) { u -= U.lights[li].emit.w; if (u < 0) break; } }
        float2 st = rnd2(rng) * 2 - 1;

        if (isHair) {
            uint i0 = segs[h.primitive_id]; float u = h.curve_parameter;
            float4 a = cps[i0], b = cps[i0 + 1], c = cps[i0 + 2], d = cps[i0 + 3];
            float4 c1 = 0.5 * (c - a), c2 = a - 2.5 * b + 2 * c - 0.5 * d, c3 = 0.5 * (d - a) + 1.5 * (b - c);
            float4 C = b + u * (c1 + u * (c2 + u * c3)); float3 t = normalize((c1 + u * (2 * c2 + u * 3 * c3)).xyz);
            float3 q = p - C.xyz; q -= t * dot(q, t); float3 n = normalize(q); float rad = max(C.w, 1e-5);
            uint M = uint(U.opt.w); uint sid = i0 / M; float along = (float(i0 % M) + u) / float(M - 3);
            float3 col = float3(strandCol[sid]);
            col = pow(col, mix(1.35f, 0.92f, smoothstep(0.0f, 0.9f, along)));               // darker at the root
            Fibre F = makeFibre(wo, t, n, col, U.hair.x, U.hair.y);

            // Light arriving through the fibre leaves from its far side.
            auto leave = [&](float3 w) -> float3 {
                float3 wp = w - t * dot(w, t); float l2 = dot(wp, wp); float go = l2 > 1e-8 ? max(0.0f, -2 * dot(q, wp) / l2) : 0.0f; return C.xyz + (q + w * min(go, rad * 8)) + normalize(q + wp * go + 1e-9) * rad * 0.15f;
            };
            float3 lpnt = U.lights[li].pos.xyz + U.lights[li].u.xyz * st.x + U.lights[li].v.xyz * st.y; float3 w = lpnt - p; float d2 = dot(w, w); float dl = sqrt(d2); w /= dl;
            float cl = -dot(w, U.lights[li].n.xyz);
            if (cl > 0) {
                float pdf; float3 f = fibreEval(F, w, pdf); float area = 4 * length(U.lights[li].u.xyz) * length(U.lights[li].v.xyz); float pl = U.lights[li].emit.w * d2 / (area * cl);
                float3 k = T * f * lightEmit(li, st, U) * (mis(pl, pdf) / pl);
                if (max3(k.x, k.y, k.z) > 1e-5) {
                    ray s; s.origin = leave(w); s.direction = w; s.min_distance = 1e-5; s.max_distance = dl * 0.999; Isect S; setup(S); S.accept_any_intersection(true);
                    if (S.intersect(s, scene, all).type == intersection_type::none) L += min(k, clampV);
                }
            }
            float3 wi = fibreSample(F, rng); float pdf; float3 f = fibreEval(F, wi, pdf); if (!(pdf > 1e-7)) break;
            T *= f / pdf; pdfB = pdf; r.origin = leave(wi); r.direction = wi; r.min_distance = 1e-5;
        } else {
            float2 bc = h.triangle_barycentric_coord; float3 n, ng; Surf s; bool body = h.instance_id == 0;
            if (body) { ng = interp(bodyN, bodyI, h.primitive_id, bc); s = bodySurface(p, ng, U, dents, nd); }
            else if (h.instance_id == 1) { ng = interp(eyeN, eyeI, h.primitive_id, bc); s = eyeSurface(p, ng, U); }
            else { ng = float3(0, 1, 0); s = groundSurface(p, U); }
            n = s.n; if (dot(n, wo) < 0.02) n = normalize(n + wo * (0.03 - dot(n, wo)));
            if (s.fuzz > 0 && rnd(rng) < s.fuzz) { s.sss = false; s.albedo = mix(s.albedo, float3(0.90, 0.885, 0.86), 0.75); s.rough = 0.95; s.f0 = 0.01; }
            float a = max(s.rough * s.rough, 0.0008); float nv = max(dot(n, wo), 1e-4);
            float Fv = s.f0 > 0 ? schlick(nv, s.f0) : 0; float ps = s.f0 > 0 ? clamp(Fv / (Fv + (1 - Fv) * max(lum(s.albedo), 0.05)), 0.08f, 0.92f) : 0;
            float3 po = p + ng * 3e-4; bool spec = rnd(rng) < ps;

            // A walk under the surface, for everything light sinks into.
            float3 through = 1; float3 pe = po, ne = n; bool walked = false, lost = false;
            if (s.sss && !spec) {
                float3 A = clamp(s.albedo, 0.01, 0.985); float3 al = 1 - exp(-5.09406 * A + 2.61188 * A * A - 4.31805 * A * A * A);
                float3 sc = 1.9 - A + 3.5 * (A - 0.8) * (A - 0.8); float3 sig = 1 / (s.radius * sc);
                float3 x = p - ng * 3e-4, w = cosine(-ng, rnd2(rng)); float3 tw = 1; lost = true;
                Isect W; setup(W);
                for (int k = 0; k < 200; k++) {
                    float3 cp = tw * al; cp /= max(cp.x + cp.y + cp.z, 1e-9); float uc = rnd(rng); int ch = uc < cp.x ? 0 : (uc < cp.x + cp.y ? 1 : 2);
                    float t = -log(max(1 - rnd(rng), 1e-7)) / sig[ch]; ray q; q.origin = x; q.direction = w; q.min_distance = 0; q.max_distance = t;
                    Hit g = W.intersect(q, scene, MASK_BODY);
                    if (g.type != intersection_type::none) {
                        float3 tr = exp(-sig * g.distance); tw *= tr / max(dot(cp, tr), 1e-9);
                        float3 gn = interp(bodyN, bodyI, g.primitive_id, g.triangle_barycentric_coord);
                        pe = x + w * g.distance; ne = style == STYLE_MOCHI ? gn : bump(pe, gn, style, dents, nd); pe += gn * 3e-4; through = tw; walked = true; lost = false; break;
                    }
                    float3 tr = exp(-sig * t); tw *= tr * sig * al / max(dot(cp, sig * tr), 1e-9); x += w * t;
                    float z = 1 - 2 * rnd(rng), rr = sqrt(max(0.0, 1 - z * z)), ph = 2 * M_PI_F * rnd(rng); w = float3(rr * cos(ph), rr * sin(ph), z);
                    if (k > 12) { float q2 = clamp(max3(tw.x, tw.y, tw.z), 0.05f, 1.0f); if (rnd(rng) > q2) break; tw /= q2; }
                }
            }
            if (lost) break;

            float3 from = walked ? pe : po; float3 nn = walked ? ne : n;
            float3 lpnt = U.lights[li].pos.xyz + U.lights[li].u.xyz * st.x + U.lights[li].v.xyz * st.y; float3 w = lpnt - from; float d2 = dot(w, w); float dl = sqrt(d2); w /= dl;
            float cl = -dot(w, U.lights[li].n.xyz), nl = dot(nn, w);
            float area = 4 * length(U.lights[li].u.xyz) * length(U.lights[li].v.xyz);
            if (cl > 0 && nl > 0) {
                float pl = U.lights[li].emit.w * d2 / (area * cl); float3 k;
                if (walked) k = through * (1 - Fv) / (1 - ps) * M_1_PI_F * nl * mis(pl, nl * M_1_PI_F);
                else {
                    float3 H = normalize(wo + w); float nh = dot(n, H); float D = ggxD(nh, a), G = ggxG1(nv, a); float sp = s.f0 > 0 ? schlick(dot(wo, H), s.f0) * D * G * ggxG1(nl, a) / (4 * nv) : 0;
                    float pS = D * G / (4 * nv);
                    if (s.sss) k = spec ? float3(sp / ps) * mis(pl, pS) : float3(0);
                    else k = (sp + s.albedo * (1 - Fv) * M_1_PI_F * nl) * mis(pl, ps * pS + (1 - ps) * nl * M_1_PI_F);
                }
                k *= T * lightEmit(li, st, U) / pl;
                if (max3(k.x, k.y, k.z) > 1e-5) {
                    ray q; q.origin = from; q.direction = w; q.min_distance = 0; q.max_distance = dl * 0.999; Isect S; setup(S); S.accept_any_intersection(true);
                    if (S.intersect(q, scene, all).type == intersection_type::none) L += min(k, clampV);
                }
            }
            float3 wi;
            if (walked) { wi = cosine(ne, rnd2(rng)); T *= through * (1 - Fv) / (1 - ps); pdfB = max(dot(ne, wi), 1e-4) * M_1_PI_F; }
            else {
                if (spec) { float3 H = ggxH(n, wo, a, rnd2(rng)); wi = reflect(-wo, H); } else wi = cosine(n, rnd2(rng));
                float nl2 = dot(n, wi); if (nl2 <= 0 || dot(ng, wi) <= 0) break;
                float3 H = normalize(wo + wi); float D = ggxD(dot(n, H), a), G = ggxG1(nv, a); float pS = D * G / (4 * nv); float sp = s.f0 > 0 ? schlick(dot(wo, H), s.f0) * pS * ggxG1(nl2, a) : 0;
                if (s.sss) { T *= pS > 0 ? sp / (pS * ps) : 0; pdfB = pS; }
                else { float pdf = ps * pS + (1 - ps) * nl2 * M_1_PI_F; T *= (sp + s.albedo * (1 - Fv) * M_1_PI_F * nl2) / max(pdf, 1e-9); pdfB = pdf; }
            }
            r.origin = from; r.direction = wi; r.min_distance = 0;
        }
        r.max_distance = INFINITY; camera = false; clampV = 5;
        float m = max3(T.x, T.y, T.z); if (!(m > 1e-4)) break;
        if (depth > 4) { float q = min(0.95f, m); if (rnd(rng) > q) break; T /= q; }
    }
    if (any(isnan(L)) || any(isinf(L))) L = 0;
    accum[px.y * U.dim.x + px.x] += float4(L, alpha);
}

// MARK: - Taking the noise out

// Non-local means over two half pictures (Rousselle et al. 2012): how much the
// halves disagree says what is noise, and each half is averaged with weights
// taken from the other, so a hair both halves saw is kept.
inline float3 squash(float3 c) { return log(1 + 6 * max(c, 0)); }
kernel void denoise(device const float4* A [[buffer(0)]], device const float4* B [[buffer(1)]], device float4* out [[buffer(2)]],
                    constant float4& info [[buffer(3)]], constant float& keep [[buffer(4)]], constant uint& oy [[buffer(5)]], uint2 g [[thread_position_in_grid]]) {
    int W = int(info.x), H = int(info.y); int2 p = int2(g) + int2(0, int(oy));
    auto at = [&](int2 q) -> int { q = clamp(q, int2(0), int2(W - 1, H - 1)); return q.y * W + q.x; };
    float3 vp = 0; for (int y = -2; y <= 2; y++) for (int x = -2; x <= 2; x++) { int i = at(p + int2(x, y)); float3 d = squash(A[i].xyz * info.z) - squash(B[i].xyz * info.w); vp += d * d; } vp = vp / 50 + 1e-6;
    float4 sa = 0, sb = 0; float wa = 0, wb = 0;
    for (int y = -5; y <= 5; y++) for (int x = -5; x <= 5; x++) {
        float da = 0, db = 0;
        for (int v = -1; v <= 1; v++) for (int u = -1; u <= 1; u++) {
            int i = at(p + int2(u, v)), j = at(p + int2(x + u, y + v));
            float3 a = squash(A[i].xyz * info.z) - squash(A[j].xyz * info.z), b = squash(B[i].xyz * info.w) - squash(B[j].xyz * info.w);
            da += dot((a * a - 2 * vp) / (0.36 * 2 * vp), float3(1)); db += dot((b * b - 2 * vp) / (0.36 * 2 * vp), float3(1));
        }
        float w1 = exp(-max(0.0f, da / 27)), w2 = exp(-max(0.0f, db / 27)); int j = at(p + int2(x, y));
        sb += w1 * B[j] * info.w; wb += w1; sa += w2 * A[j] * info.z; wa += w2;
    }
    float4 raw = 0.5 * (A[at(p)] * info.z + B[at(p)] * info.w), c = 0.5 * (sa / wa + sb / wb);
    out[p.y * W + p.x] = float4(mix(raw.xyz, c.xyz, keep), raw.w);
}
