/*{
    "SHADER_TYPE": "generative",
    "DESCRIPTION": "The schizochroal compound eye of a phacopid trilobite, lit as a prepared fossil on a dark ground. Large biconvex calcite lenses stand in dorsoventral files, each file offset by half a lens from its neighbours, on a steep curved visual surface. Every lens has its own cornea and is walled off from the next by raised sclera; the palpebral lobe roofs the eye and the tuberculate cheek spreads below it. One hard lamp glows through the calcite, with a painted focus in each lens along the refracted direction of the light.",
    "INPUTS": [
        {"NAME": "LensColour",    "LABEL": "Calcite Colour",        "TYPE": "color", "DEFAULT": [1.0, 0.46, 0.07, 1.0]},
        {"NAME": "ScleraColour",  "LABEL": "Sclera Colour",         "TYPE": "color", "DEFAULT": [0.30, 0.29, 0.33, 1.0]},
        {"NAME": "LightColour",   "LABEL": "Lamp Colour",           "TYPE": "color", "DEFAULT": [1.0, 0.93, 0.82, 1.0]},
        {"NAME": "GroundColour",  "LABEL": "Ground Colour",         "TYPE": "color", "DEFAULT": [0.04, 0.10, 0.13, 1.0]},
        {"NAME": "LightAzimuth",  "LABEL": "Lamp Azimuth (deg)",    "TYPE": "float", "MIN": -120.0,"MAX": 120.0, "DEFAULT": -52.0, "STEP": 0.1},
        {"NAME": "LightHeight",   "LABEL": "Lamp Elevation (deg)",  "TYPE": "float", "MIN": 0.0,   "MAX": 85.0,  "DEFAULT": 38.0,  "STEP": 0.1},
        {"NAME": "ViewAzimuth",   "LABEL": "View Azimuth (deg)",    "TYPE": "float", "MIN": -80.0, "MAX": 80.0,  "DEFAULT": 12.0,  "STEP": 0.1},
        {"NAME": "ViewHeight",    "LABEL": "View Elevation (deg)",  "TYPE": "float", "MIN": -5.0,  "MAX": 60.0,  "DEFAULT": 17.0,  "STEP": 0.1},
        {"NAME": "Magnification", "LABEL": "Magnification",         "TYPE": "float", "MIN": 0.5,   "MAX": 5.0,   "DEFAULT": 1.0,   "STEP": 0.01},
        {"NAME": "Drift",         "LABEL": "Turntable Drift",       "TYPE": "float", "MIN": 0.0,   "MAX": 4.0,   "DEFAULT": 1.0,   "STEP": 0.01},
        {"NAME": "LensSpacing",   "LABEL": "Lens Spacing",          "TYPE": "float", "MIN": 0.10,  "MAX": 0.32,  "DEFAULT": 0.19,  "STEP": 0.001},
        {"NAME": "LensBulge",     "LABEL": "Lens Convexity (deg)",  "TYPE": "float", "MIN": 20.0,  "MAX": 85.0,  "DEFAULT": 62.0,  "STEP": 0.1},
        {"NAME": "ScleraRelief",  "LABEL": "Sclera Height",         "TYPE": "float", "MIN": 0.0,   "MAX": 1.0,   "DEFAULT": 0.45,  "STEP": 0.01},
        {"NAME": "LensGlow",      "LABEL": "Light Through Lenses",  "TYPE": "float", "MIN": 0.0,   "MAX": 3.0,   "DEFAULT": 1.0,   "STEP": 0.01},
        {"NAME": "Weathering",    "LABEL": "Weathering",            "TYPE": "float", "MIN": 0.0,   "MAX": 1.0,   "DEFAULT": 0.10,  "STEP": 0.01},
        {"NAME": "Exposure",      "LABEL": "Exposure",              "TYPE": "float", "MIN": 0.1,   "MAX": 5.0,   "DEFAULT": 1.0,   "STEP": 0.01},
        {"NAME": "EdgeSamples",   "LABEL": "Edge Samples",          "TYPE": "long",  "VALUES": [1, 2, 4, 8], "LABELS": ["1 (fastest)", "2", "4", "8 (final render)"], "DEFAULT": 2}
    ]
}*/

// The visual surface is a strip of a torus standing on edge: a steep band, convex both
// along the eye and up it. Everything on it is built in the strip's own coordinates:
// `a` runs along the eye, `v` up a file of lenses, and `d` out of the surface.

Texture2D videoTexture : register(t0);
SamplerState videoSampler : register(s0);
Texture2D noiseTexture : register(t1);
SamplerState noiseSampler : register(s1);

cbuffer Constants : register(b0) {
    float time;
    float padding1;
    float2 resolution;
    float2 videoResolution;
    float2 padding2;
    float4 custom[8];
};

struct PS_INPUT {
    float4 pos : SV_POSITION;
    float2 uv  : TEXCOORD0;
};

static const float R_MID   = 1.25;   // distance of the band from the eye's axis
static const float R_CURVE = 1.55;   // radius of its dorsoventral curve
static const float R_RING  = R_MID - R_CURVE;

static const int MAT_SCLERA = 0;
static const int MAT_LENS   = 1;
static const int MAT_SHELL  = 2;

float smin(float a, float b, float k) {
    float h = max(k - abs(a - b), 0.0) / k;
    return min(a, b) - h * h * k * 0.25;
}
float smax(float a, float b, float k) { return -smin(-a, -b, k); }

float3 toStrip(float3 p, out float r) {
    r = length(p.xz);
    float2 q = float2(r - R_RING, p.y);
    return float3(atan2(p.x, p.z) * R_MID, atan2(q.y, q.x) * R_CURVE, length(q) - R_CURVE);
}

// Margins of the visual surface: it narrows to a point at each end of the crescent.
float topEdge(float a)    { float k = min(abs(a) / 2.05, 1.0); return  0.70 - 0.32 * k * k * (1.6 - 0.6 * k * k * k); }
float bottomEdge(float a) { float k = min(abs(a) / 2.05, 1.0); return -0.40 + 0.44 * k * k * k * k; }

struct Lens {
    float2 off;     // surface offset from the lens centre
    float  radius;
    float2 id;
    float  corner;  // distance to the nearest three-lens junction
    bool   present;
};

Lens nearestLens(float a, float v) {
    float  s = LensSpacing;
    float2 cell = float2(1.7320508 * s, s);
    float2 p  = float2(a, v);
    float2 i0 = round(p / cell);
    float2 i1 = round(p / cell - 0.5) + 0.5;
    float2 d0 = p - i0 * cell;
    float2 d1 = p - i1 * cell;
    bool   nearA = dot(d0, d0) < dot(d1, d1);

    Lens l;
    l.off = nearA ? d0 : d1;
    l.id  = (nearA ? i0 : i1) * 2.0;
    float2 c = (nearA ? i0 : i1) * cell;

    // New lenses are added at the base of each file, so the lowest are the smallest
    float lo = bottomEdge(c.x), hi = topEdge(c.x);
    float grown = lerp(0.70, 1.0, smoothstep(lo, lo + 0.34, c.y));
    l.radius  = s * 0.415 * grown * (0.96 + 0.06 * spHash12(l.id + 3.0));
    l.present = c.y > lo + 0.55 * l.radius && c.y < hi - 1.05 * l.radius && hi - lo > 1.6 * s;

    float2 q = abs(l.off);
    float2 c0 = float2(s * 0.57735, 0.0);
    float2 c1 = float2(s * 0.288675, s * 0.5);
    l.corner = min(length(q - c0), length(q - c1));
    return l;
}

// 0 sound calcite, 1 chalky, 2 lost, leaving an empty capsule.
int lensState(float2 id) {
    float h = spHash12(id * 1.31 + 20.0);
    return h < Weathering * 0.35 ? 2 : (h < Weathering ? 1 : 0);
}

// Centre depth and radius of curvature of the outer lens surface.
float2 lensSphere(float radius) {
    float th = radians(LensBulge);
    float rk = radius / sin(th);
    return float2(-rk * cos(th) + 0.10 * radius, rk);
}

float tubercles(float2 q, float size, float seed) {
    float2 g = floor(q / size);
    float2 h = spHash22(g + seed);
    float  rad = size * (0.17 + 0.20 * h.x);
    float2 c = (g + 0.5) * size + (h.yx - 0.5) * (size - 2.0 * rad) * 0.9;
    float  e = saturate(1.0 - dot(q - c, q - c) / (rad * rad));
    return sqrt(e + 0.0001) * e * rad * 0.62;
}

float map(float3 p, out int mat) {
    float  r;
    float3 st = toStrip(p, r);
    float  a = st.x, v = st.y, d = st.z;
    float  hi = topEdge(a), lo = bottomEdge(a);

    // Sclera, standing between the lenses and highest where three of them meet
    Lens   l   = nearestLens(a, v);
    float2 off = float2(l.off.x * r / R_MID, l.off.y);
    float  rho = length(off);
    float  up  = ScleraRelief * LensSpacing * 0.30;
    float  crest = up * smoothstep(1.35, 0.6, l.corner / (LensSpacing * 0.29));
    float  knob  = saturate(1.0 - l.corner * l.corner / (LensSpacing * LensSpacing * 0.0100));
    crest += up * 0.55 * knob * knob;
    // The margins of the visual surface carry plain cuticle
    crest *= smoothstep(0.02, 0.12, min(hi - v, v - lo));
    float  sclera = d - 0.35 * up - crest;
    // Relief steepens the field near the surface, so steps there shorten to match
    sclera *= lerp(rsqrt(1.0 + 6.0 * ScleraRelief * ScleraRelief), 1.0, smoothstep(0.08, 0.35, d));
    float  lens = 1e3;
    if (l.present) {
        float hole = length(float2(rho, min(d, 0.0) * 1.25)) - l.radius * 1.04;
        sclera = smax(sclera, -hole, 0.018);
        if (lensState(l.id) != 2) {
            float2 sp = lensSphere(l.radius);
            lens = length(float3(off, d - sp.x)) - sp.y;
        }
    }

    // Palpebral rim and lobe above, socle and cheek below. The rim overhangs a furrow.
    float shellBody = d - 0.012;
    float rim  = length(float2(d - 0.012, v - hi - 0.085)) - 0.062;
    float body = smin(shellBody, rim, 0.05);
    // The palpebral lobe closes the top, sloping inward from the rim to the axial furrow
    float rimY = R_CURVE * sin((hi + 0.10) / R_CURVE);
    float roof = (p.y - lerp(0.30, rimY, saturate(r / R_MID)) - tubercles(p.xz, 0.19, 17.0) * 0.9) * 0.88;
    body = smax(body, roof, 0.07);
    float field = smoothstep(-0.03, 0.03, min(hi - v, v - lo));
    float surf  = lerp(body, smax(sclera, roof, 0.05), field);
    float furrow = 0.030 * exp(-pow((v - lo + 0.045) / 0.035, 2.0));
    surf += furrow * (1.0 - field);

    // The cheek falls away from the socle as a wide cone
    float2 pl  = p.xz;
    float  lump = tubercles(pl, 0.23, 4.0);
    float  cheek = (p.y + 0.50 + 0.42 * (r - R_MID) - lump) * 0.90;
    float  shell = cheek;

    // Glabella: the swollen, tuberculate middle of the head, behind the eye
    float3 gp = p - float3(-0.55, 0.10, -2.05);
    float3 gs = gp / float3(1.75, 1.10, 1.25);
    float  gl = length(gs);
    float  gLump = tubercles(float2(atan2(gp.x, gp.z), gs.y) * float2(1.5, 1.0), 0.20, 9.0);
    shell = min(shell, (gl - 1.0) * 1.10 - gLump * 0.8);

    float whole = smin(surf, shell, 0.12);
    mat = (surf < shell && field > 0.5) ? MAT_SCLERA : MAT_SHELL;
    if (lens < whole && field > 0.3) { mat = MAT_LENS; whole = lens; }
    return whole;
}

float mapD(float3 p) { int m; return map(p, m); }

float3 normalAt(float3 p, float h) {
    const float2 k = float2(1.0, -1.0);
    return normalize(k.xyy * mapD(p + k.xyy * h) + k.yyx * mapD(p + k.yyx * h)
                   + k.yxy * mapD(p + k.yxy * h) + k.xxx * mapD(p + k.xxx * h));
}

float shadowAt(float3 p, float3 dir) {
    float t = 0.012, res = 1.0;
    [loop]
    for (int i = 0; i < 36; ++i) {
        float h = mapD(p + dir * t);
        res = min(res, 34.0 * h / t);
        if (res < 0.01 || t > 2.6) break;
        t += clamp(h * 0.9, 0.008, 0.25);
    }
    res = saturate(res);
    return res * res * (3.0 - 2.0 * res);
}

float openness(float3 p, float3 n) {
    float occ = 0.0, sca = 1.0;
    [unroll]
    for (int i = 1; i <= 4; ++i) {
        float h = 0.022 * i * i * 0.7;
        occ += sca * (h - mapD(p + n * h)) / h;
        sca *= 0.6;
    }
    return saturate(1.0 - 0.55 * occ);
}

// Granular texture of fossil cuticle: three octaves, each dropped once it is finer than
// the footprint w of a pixel on the surface.
float grit(float2 q, float w) {
    float g = 0.0, amp = 0.5, f = 1.7;
    [unroll]
    for (int i = 0; i < 3; ++i) {
        float keep = 1.0 - smoothstep(0.015, 0.06, w * f);
        g   += amp * keep * (noiseTexture.SampleLevel(noiseSampler, q * f + 0.31 * i, 0).r - 0.5);
        amp *= 0.62;
        f   *= 2.63;
    }
    return g;
}

// What a polished surface sees: a dark room holding one round lamp head.
float lampGlint(float3 refl, float3 L) {
    return smoothstep(cos(radians(10.5)), cos(radians(8.0)), dot(refl, L));
}

// Display-linear colour along one camera ray. scr spans [-1, 1] vertically, y up.
float3 render(float2 scr, float2 res) {
    float va = radians(ViewAzimuth + 9.0 * Drift * sin(time * 0.061));
    float ve = radians(clamp(ViewHeight + 3.0 * Drift * sin(time * 0.043 + 1.0), -8.0, 80.0));
    float3 fwd = -float3(cos(ve) * sin(va), sin(ve), cos(ve) * cos(va));
    float3 right = float3(cos(va), 0.0, -sin(va));
    float3 up = cross(right, fwd);
    float  camDist = 8.0;
    float  focal = 8.3 * Magnification;
    float3 target = float3(0.0, 0.02, 0.0) - fwd * 0.55;
    float3 ro = target - fwd * camDist;
    float3 rd = normalize(scr.x * right + scr.y * up + focal * fwd);
    float  px = 2.0 / (res.y * focal);

    float la = radians(LightAzimuth + 7.0 * Drift * sin(time * 0.083 + 2.0));
    float le = radians(LightHeight);
    float3 L = float3(cos(le) * sin(la), sin(le), cos(le) * cos(la));

    float3 lampLin   = spSrgbToLinear(LightColour.rgb) * 3.4;
    float3 lensLin   = spSrgbToLinear(LensColour.rgb);
    float3 scleraLin = spSrgbToLinear(ScleraColour.rgb);
    float3 groundLin = spSrgbToLinear(GroundColour.rgb);

    float t = camDist - 2.6, tEnd = camDist + 4.0;
    int   mat = MAT_SHELL;
    bool  found = false;
    [loop]
    for (int i = 0; i < 110; ++i) {
        float h = map(ro + rd * t, mat);
        if (h < px * t * 0.6) { found = true; break; }
        t += h * 0.85;
        if (t > tEnd) break;
    }

    // The ground is lit by spill from the lamp, strongest on the lamp's own side
    float  spill = 0.12 + 0.75 * exp(-1.1 * dot(scr - float2(-1.0, 0.9), scr - float2(-1.0, 0.9)));
    float3 bg  = groundLin * spill;
    float3 col = bg;
    if (found) {
        float3 p = ro + rd * t;
        float  r;
        float3 st = toStrip(p, r);
        float3 n  = normalAt(p, max(px * t * 0.8, 0.0012));

        // The lamp is a spot aimed at the eye: the rest of the head falls into the dark
        float3 toAxis = p - float3(0.0, 0.1, 0.9);
        float  reach  = length(toAxis - L * dot(toAxis, L));
        float  pool   = exp(-pow(reach / 1.55, 4.0)) + 0.05;
        float  sh  = shadowAt(p + n * 0.004, L) * pool;
        float  occ = openness(p, n);
        float3 V   = -rd;
        float  ndv = saturate(dot(n, V));
        float  fres = 0.05 + 0.95 * pow(1.0 - ndv, 5.0);

        // Fossil shell: granular, with a coarser mottling from the matrix that filled it
        float2 nuv = (abs(n.y) > 0.75 && mat == MAT_SHELL) ? p.xz : st.xy;
        float  grain = grit(nuv, px * t);
        float  blot  = noiseTexture.SampleLevel(noiseSampler, nuv * 0.31 + 0.4, 0).r;

        Lens l = nearestLens(st.x, st.y);
        int  state = lensState(l.id);

        if (mat == MAT_LENS && state == 0) {
            // Work in the lens's own frame, z out of the eye
            float phi = st.x / R_MID, beta = st.y / R_CURVE;
            float3 er = float3(sin(phi), 0.0, cos(phi));
            float3 ez = er * cos(beta) + float3(0.0, sin(beta), 0.0);
            float3 ey = float3(0.0, cos(beta), 0.0) - er * sin(beta);
            float3 ex = float3(cos(phi), 0.0, -sin(phi));
            float3x3 fr = float3x3(ex, ey, ez);
            float3 vl = mul(fr, rd), ll = mul(fr, L);
            float2 sp = lensSphere(l.radius);
            float3 pl = float3(l.off.x * r / R_MID, l.off.y, st.z);
            float3 nl = normalize(pl - float3(0.0, 0.0, sp.x));

            // Refract into calcite and run to the back wall of the capsule
            float3 q  = refract(vl, nl, 1.0 / 1.60);
            float3 cb = float3(0.0, 0.0, -0.12 * l.radius);
            float  rb = l.radius * 1.12;
            float3 oc = pl - cb;
            float  bq = dot(oc, q);
            float  run = -bq + sqrt(max(bq * bq - dot(oc, oc) + rb * rb, 0.0));
            float3 back = (oc + q * run) / rb;

            // The front surface focuses the lamp onto one spot of that wall
            float3 into = refract(-ll, normalize(float3(0.35 * ll.xy, 1.0)), 1.0 / 1.60);
            float  aim  = saturate(dot(normalize(back), into));
            float  a2 = aim * aim, a4 = a2 * a2, a16 = a4 * a4 * a4 * a4;
            float  hot   = a16 * a16;
            float  focus = 9.0 * hot + 0.75 * a16 * a2 + 0.16 * a4 + 0.035;
            float  lit   = smoothstep(-0.15, 0.35, ll.z) * lerp(0.25, 1.0, sh / max(pool, 1e-3)) * pool;

            float hue  = spHash12(l.id + 8.0);
            float3 body = pow(max(lensLin, 0.004), lerp(0.55 + 0.50 * run / l.radius * lerp(0.75, 1.25, hue), 0.45, hot));
            // Faint cleavage planes catch inside some lenses
            float flaw = noiseTexture.SampleLevel(noiseSampler, back.xy * 0.22 + hue * 7.0, 0).r;
            body *= 0.72 + 0.56 * flaw;
            col  = body * lampLin * focus * lit * 0.62 * LensGlow;
            col += lensLin * lampLin * 0.012 * occ;
            float3 refl = reflect(rd, n);
            col += lampLin * lampGlint(refl, L) * sh * 2.6;
            col += lampLin * fres * (0.030 + 0.20 * pow(saturate(dot(refl, L)), 6.0)) * occ;
        } else {
            float3 alb = scleraLin;
            float  gloss = 0.5;
            if (mat == MAT_SHELL) { alb = scleraLin * 0.85; gloss = 0.35; }
            if (mat == MAT_LENS)  { alb = lerp(float3(0.11, 0.10, 0.085), lensLin, 0.06); gloss = 0.12; }
            alb *= (0.60 + 0.70 * blot) * max(1.0 + 1.1 * grain, 0.2);
            // The grain also tilts the normal, which breaks the highlight up
            float2 e = float2(0.006, 0.0);
            float  gx = grit(nuv + e.xy, px * t) - grain;
            float  gy = grit(nuv + e.yx, px * t) - grain;
            float3 nb = normalize(n - 1.5 * (gx * right + gy * up));
            float  dif = saturate(dot(nb, L));
            float3 hv = normalize(L + V);
            float  spec = pow(saturate(dot(nb, hv)), 48.0) * gloss;
            col  = alb * lampLin * dif * sh;
            col += lampLin * spec * sh * (0.35 + fres);
            // Calcite light spilling out of the capsule onto its own wall
            if (l.present && state == 0 && mat == MAT_SCLERA) {
                float near = saturate(1.6 - length(l.off) / l.radius);
                col += alb * lensLin * lampLin * near * near * 0.9 * LensGlow * pool * saturate(dot(L, n) * 0.5 + 0.6);
            }
            col += alb * (groundLin * 5.0 + lampLin * 0.008) * occ;
            col += groundLin * fres * 1.2 * occ;
        }
        // Distance settles the far side of the head into the ground
        col = lerp(bg, col, exp(-max(t - camDist - 0.2, 0.0) * 0.75));
    }

    return spTonemapACES(col * Exposure);
}

float4 main(PS_INPUT input) : SV_TARGET {
    float2 res = max(videoResolution, 1.0);
    float2 scr = spAspectUV(input.uv, res);
    scr.y = -scr.y;

    // Tonemapped before averaging, so one glint cannot outvote the rest of its pixel
    float3 col = 0.0;
    int taps = EdgeSamples;
    [loop]
    for (int s = 0; s < taps; ++s) {
        float2 jit = frac(0.5 + s * float2(0.7548777, 0.5698403)) - 0.5;
        col += render(scr + jit * 2.0 / res.y, res);
    }
    col = spLinearToSrgb(col / max(float(taps), 1.0));
    col = spDither(col, input.pos.xy, 1.0 / 255.0);
    return float4(saturate(col), 1.0);
}
