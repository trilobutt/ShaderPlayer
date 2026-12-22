/*{
    "SHADER_TYPE": "generative",
    "DESCRIPTION": "A corridor that is one organism: ribs, spine, tendon, and corrugated conduit grown into a single vault over a wet floor. It breathes in a slow wave that travels toward the viewer. One hard coloured lamp burns at the far end behind a pod slung on cables, so everything nearer is drawn by its rim light, its reflections, and the light that leaks through membrane. Walking forward never brings the pod any closer.",
    "INPUTS": [
        {"NAME": "LightColour",   "LABEL": "Lamp Colour",         "TYPE": "color", "DEFAULT": [0.62, 1.0, 0.16, 1.0]},
        {"NAME": "ShadowColour",  "LABEL": "Shadow Colour",       "TYPE": "color", "DEFAULT": [0.16, 0.10, 0.42, 1.0]},
        {"NAME": "TissueColour",  "LABEL": "Bone Colour",         "TYPE": "color", "DEFAULT": [0.66, 0.60, 0.50, 1.0]},
        {"NAME": "TravelSpeed",   "LABEL": "Walking Speed",       "TYPE": "float", "MIN": -2.0, "MAX": 2.0, "DEFAULT": 0.14, "STEP": 0.01},
        {"NAME": "BreathRate",    "LABEL": "Breaths per Minute",  "TYPE": "float", "MIN": 0.0,  "MAX": 30.0,"DEFAULT": 5.0,  "STEP": 0.1},
        {"NAME": "BreathDepth",   "LABEL": "Breath Depth",        "TYPE": "float", "MIN": 0.0,  "MAX": 1.0, "DEFAULT": 0.5,  "STEP": 0.01},
        {"NAME": "LampPower",     "LABEL": "Lamp Brightness",     "TYPE": "float", "MIN": 0.0,  "MAX": 4.0, "DEFAULT": 1.0,  "STEP": 0.01},
        {"NAME": "LampSide",      "LABEL": "Lamp Sideways",       "TYPE": "float", "MIN": -1.0, "MAX": 1.0, "DEFAULT": 0.35, "STEP": 0.01},
        {"NAME": "HazeAmount",    "LABEL": "Haze",                "TYPE": "float", "MIN": 0.0,  "MAX": 3.0, "DEFAULT": 1.0,  "STEP": 0.01},
        {"NAME": "FillAmount",    "LABEL": "Shadow Fill",         "TYPE": "float", "MIN": 0.0,  "MAX": 3.0, "DEFAULT": 1.0,  "STEP": 0.01},
        {"NAME": "Wetness",       "LABEL": "Wetness",             "TYPE": "float", "MIN": 0.0,  "MAX": 1.0, "DEFAULT": 0.8,  "STEP": 0.01},
        {"NAME": "RibSpacing",    "LABEL": "Rib Spacing",         "TYPE": "float", "MIN": 0.8,  "MAX": 3.0, "DEFAULT": 1.45, "STEP": 0.01},
        {"NAME": "ConduitShare",  "LABEL": "Machine to Tendon",   "TYPE": "float", "MIN": 0.0,  "MAX": 1.0, "DEFAULT": 0.5,  "STEP": 0.01},
        {"NAME": "PodSize",       "LABEL": "Pod Size",            "TYPE": "float", "MIN": 0.0,  "MAX": 1.5, "DEFAULT": 1.0,  "STEP": 0.01},
        {"NAME": "FieldOfView",   "LABEL": "Field of View (deg)", "TYPE": "float", "MIN": 25.0, "MAX": 100.0,"DEFAULT": 58.0,"STEP": 0.1},
        {"NAME": "Exposure",      "LABEL": "Exposure",            "TYPE": "float", "MIN": 0.1,  "MAX": 5.0, "DEFAULT": 1.0,  "STEP": 0.01},
        {"NAME": "EdgeSamples",   "LABEL": "Edge Samples",        "TYPE": "long",  "VALUES": [1, 2, 4, 8], "LABELS": ["1 (fastest)", "2", "4", "8 (final render)"], "DEFAULT": 2}
    ]
}*/

// Everything is described in the vault's own polar frame: angle round the section from the
// crown, depth in from the wall, and distance along the passage. Bone, tendon, and conduit
// are separate fields joined by one smooth union, which is what grows them together.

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

static const float FLOOR_Y = -1.18;
static const float POD_Z   = 6.6;
static const int SHELL = 0;
static const int WATER = 1;
static const int POD   = 2;

static float g_walk;      // distance walked, wrapped to a whole number of ribs
static float g_breath;    // phase of the breath

float smin(float a, float b, float k) {
    float h = max(k - abs(a - b), 0.0) / k;
    return min(a, b) - h * h * k * 0.25;
}
float noiseR(float2 q) { return noiseTexture.SampleLevel(noiseSampler, q, 0).r - 0.5; }

// The passage bends gently, always straight at the eye.
float2 bendAt(float z) { return float2(0.020 * z * z * 0.45, 0.10 * sin(z * 0.42)) * smoothstep(0.0, 6.0, z); }

float swell(float z) { return BreathDepth * 0.16 * sin(g_breath + z * 0.55); }

// Porous, striated relief of old bone under slime, dropped as it nears the pixel size w.
float relief(float2 q, float w) {
    float g = 0.0, amp = 0.5, f = 0.55;
    [unroll]
    for (int i = 0; i < 4; ++i) {
        float keep = 1.0 - smoothstep(0.015, 0.06, w * f);
        g   += amp * keep * noiseR(q * f + 0.31 * i);
        amp *= 0.60;
        f   *= 2.31;
    }
    return g;
}

float3 podSpace(float3 p) { return p - float3(bendAt(POD_Z) + float2(-0.12, 0.08), POD_Z); }
float  podScale() { return max(PodSize, 0.01) * 1.18 * (1.0 + 0.09 * BreathDepth * sin(g_breath + 2.2)); }

float podField(float3 p) {
    float3 q = podSpace(p);
    // Nothing of it lies outside a thin column, so most of the vault never evaluates it
    float column = length(q.xz) - 0.95 * max(PodSize, 0.3);
    if (PodSize < 0.02) return 1e3;
    if (column > 0.25) return column;
    float s = podScale();
    // Slings from its shoulders to the spine, and one root to the floor
    float2 side = float2(abs(q.x) - 0.20 * s * (1.0 - 0.85 * saturate((q.y - 0.6 * s) / 0.75)), q.z);
    float cable = max(length(side) - 0.030 - 0.009 * cos(q.y * 92.0), 0.45 * s - q.y);
    float root  = max(length(q.xz + 0.05 * sin(q.y * float2(5.0, 4.0))) - 0.05 - 0.08 * smoothstep(-0.9, -1.35, q.y), q.y + 0.5 * s);
    float3 e = q / (float3(0.46, 0.74, 0.46) * s);
    e.xz *= 1.0 + 0.30 * e.y;                       // heavier below
    float a = atan2(q.x, q.z);
    float crease = abs(sin(a * 4.5 + 1.1 * sin(q.y * 3.0 + 0.6)));
    float fold = 0.050 * s * sqrt(crease) * saturate(1.25 - abs(e.y));
    float body = (length(e) - 1.0) * 0.34 * s - fold + 0.030 * s;
    float collar = length(float2(length(q.xz) - 0.23 * s, q.y - 0.60 * s)) - 0.070 * s;
    collar = min(collar, length(float2(length(q.xz) - 0.17 * s, q.y - 0.74 * s)) - 0.050 * s);
    float res = smin(body, collar, 0.05);
    res = smin(res, cable, 0.07);
    return smin(res, root, 0.14);
}

// What the pod holds: a segmented body curled head to tail.
float occupant(float3 p) {
    float  s = podScale();
    float3 q = podSpace(p) / s - float3(0.0, -0.10, 0.0);
    float  r = length(q.xy * float2(1.0, 0.72));
    float  a = atan2(q.x, q.y);
    float  taper = saturate((a + 2.5) / 5.0);
    float  tube = length(float2(r - 0.165, q.z)) - (0.050 + 0.055 * taper) - 0.012 * abs(cos(a * 7.0));
    tube = max(tube, 0.16 * (abs(a) - 2.55));
    float  head = length(q - float3(0.075, -0.205, 0.0)) - 0.105;
    return min(tube, head) * s * 0.7;
}

// tissue says how far the surface has turned from bone into metal (x) and flesh (y).
float map(float3 p, out int mat, out float2 tissue) {
    float  z = p.z + g_walk;
    float2 q = p.xy - bendAt(p.z);
    float  sw = swell(p.z);

    // Pointed section, narrower than it is tall
    float2 e  = q * float2(1.10, q.y > 0.0 ? 0.86 : 1.0);
    float  rr = length(e);
    float  ang = atan2(e.x, e.y);                   // 0 at the crown
    float  aa  = abs(ang);
    float  depth = 1.92 - sw - rr;                  // inward from the wall

    // Main ribs lean back as they come down, thicken at two joints, and taper at the spine
    float P  = RibSpacing;
    float zl = z + 0.55 * (1.0 - cos(aa)) * step(aa, 3.2);
    float i  = round(zl / P);
    float zc = zl - P * i;
    float j1 = (aa - 0.95) / 0.13, j2 = (aa - 1.75) / 0.16;
    float knuckle = exp(-j1 * j1) + exp(-j2 * j2);
    float thick = 0.125 + 0.035 * aa * 0.5 + 0.050 * knuckle;
    float rib = length(float2(zc, (depth - 0.20 - 0.05 * knuckle) * 0.72)) - thick;
    // A groove along the inner face, where a vessel runs in life
    rib += 0.035 * exp(-zc * zc * 900.0) * smoothstep(0.15, 0.32, depth) * (1.0 - 0.8 * saturate(knuckle));
    // Slender false ribs between
    float zh = abs(zc) - P * 0.5;
    float rib2 = length(float2(zh, depth - 0.06)) - 0.055;

    // Longitudinal members, one to each slot round the section and mirrored about the
    // midline, as a body is
    float slots = 26.0;
    float slotW = SP_TAU / slots;
    float k   = floor(aa / slotW);
    float ac  = (aa - (k + 0.5) * slotW) * rr;
    float h   = spHash12(float2(k * 3.0 + 41.0, 7.0));
    bool  hose = h < ConduitShare;
    float sag = cos(SP_TAU * zc / P);               // pulled in at each rib, slack between
    float cord;
    if (hose) {
        float ridges = 0.0085 * cos(z * SP_TAU / 0.058);
        float cuff   = 0.022 * smoothstep(0.10, 0.07, abs(zh));
        cord = length(float2(ac, depth - 0.13)) - 0.066 - 0.030 * h - ridges - cuff;
    } else {
        float wander = 0.045 * sin(z * 2.1 + h * 30.0);
        cord = length(float2(ac - wander, depth - 0.12 - 0.11 * sag)) - 0.030 - 0.030 * (0.5 + 0.5 * sag);
    }

    // Membrane stretched between, wrinkled along the passage
    float wall = depth - 0.03 * sin(ang * 26.0 + 2.0 * sin(z * 1.7)) * (0.5 - 0.5 * sag);

    // Spine down the crown: a body to every half rib, a process hanging from each
    float zs = z - 0.5 * P * round(z / (0.5 * P));
    float2 sp = float2(e.x, 1.92 - sw - 0.24 - e.y);
    float vert = length(float2(sp.x, sp.y) * float2(1.0, 0.9)) - 0.17 - 0.055 * cos(zs * SP_TAU / (0.5 * P));
    float proc = length(float2(sp.x * 1.5, zs + 0.45 * (sp.y - 0.1))) - 0.055 + 0.05 * max(sp.y - 0.10, 0.0);
    proc = max(proc, abs(sp.y - 0.22) - 0.26);
    float wing = length(float2(zs, sp.y + 0.02 - 0.25 * abs(sp.x))) - 0.050;
    wing = max(wing, abs(sp.x) - 0.42);

    float bone = smin(rib, rib2, 0.10);
    bone = smin(bone, smin(vert, smin(proc, wing, 0.06), 0.08), 0.12);
    float res = smin(bone, cord, 0.075);
    float shell = smin(res, wall, 0.13);

    // Floor: transverse plates like the underside of a tail, awash down the middle
    float zf  = z - (P / 5.0) * round(z / (P / 5.0));
    float plate = q.y - FLOOR_Y - 0.05 * cos(zf * SP_TAU / (P / 5.0) * 0.5) - 0.20 * q.x * q.x + 0.075;
    float water = q.y - FLOOR_Y;
    shell = smin(shell, plate * 0.9, 0.14);

    float pod = podField(p);
    float cordK = smoothstep(-0.02, 0.04, bone - cord);
    float wallK = smoothstep(-0.03, 0.05, min(bone, cord) - wall);
    tissue = float2(hose ? cordK * (1.0 - wallK) : 0.0, saturate((hose ? 0.0 : cordK) + wallK));
    mat = SHELL;
    if (water < shell) mat = WATER;
    float all = min(shell, water);
    if (pod < all) mat = POD;
    return min(all, pod);
}

float mapD(float3 p) { int m; float2 k; return map(p, m, k); }

float3 normalAt(float3 p, float h) {
    const float2 k = float2(1.0, -1.0);
    float3 n = k.xyy * mapD(p + k.xyy * h) + k.yyx * mapD(p + k.yyx * h)
             + k.yxy * mapD(p + k.yxy * h) + k.xxx * mapD(p + k.xxx * h);
    return n * rsqrt(max(dot(n, n), 1e-12));
}

float shadowAt(float3 p, float3 dir, float far_) {
    float t = 0.03, res = 1.0;
    [loop]
    for (int i = 0; i < 40; ++i) {
        float h = mapD(p + dir * t);
        res = min(res, 26.0 * h / t);
        if (res < 0.01 || t > far_) break;
        t += clamp(h * 0.9, 0.025, 0.5);
    }
    return saturate(res);
}

// Light scattered toward the eye by even haze round a point lamp: the inverse square
// integrates along the ray in closed form.
float airlight(float3 ro, float3 rd, float3 lamp, float tMax) {
    float3 q = ro - lamp;
    float  b = dot(rd, q);
    float  s = rsqrt(max(dot(q, q) - b * b, 0.010));
    return s * (atan((tMax + b) * s) - atan(b * s));
}

float3 render(float2 scr, float2 res) {
    float focal = 1.0 / tan(radians(FieldOfView) * 0.5);
    float px = 2.0 / (res.y * focal);
    float3 ro = float3(0.10 * sin(time * 0.21) - 0.12, -0.12 + 0.035 * sin(time * 0.34), 0.0);
    float3 aim = float3(bendAt(POD_Z) * float2(0.75, 0.5) + float2(0.0, 0.02), POD_Z);
    float3 fwd = normalize(aim - ro);
    float  roll = 0.035 * sin(time * 0.13);
    float3 right = normalize(cross(float3(sin(roll), cos(roll), 0.0), fwd));
    float3 up = cross(fwd, right);
    float3 rd = normalize(scr.x * right + scr.y * up + focal * fwd);

    float3 lampLin = spSrgbToLinear(LightColour.rgb) * LampPower;
    float3 fillLin = spSrgbToLinear(ShadowColour.rgb) * FillAmount * 4.5;
    float3 boneLin = spSrgbToLinear(TissueColour.rgb);
    float3 lamp = float3(bendAt(9.4) + float2(LampSide * 1.1 + 0.10 * sin(time * 0.17), 0.42 + 0.08 * sin(time * 0.11)), 9.4);

    float t = 0.05;
    int   mat = SHELL;
    float2 tissue = 0.0;
    bool  found = false;
    [loop]
    for (int i = 0; i < 120; ++i) {
        float h = map(ro + rd * t, mat, tissue);
        if (h < px * t * 0.6) { found = true; break; }
        t += h * 0.72;
        if (t > 20.0) break;
    }

    float3 col = 0.0;
    float haze = 0.060 * HazeAmount;
    if (found) {
        float3 p = ro + rd * t;
        float3 n = normalAt(p, max(px * t * 0.8, 0.0015));
        float  z = p.z + g_walk;
        float2 q = p.xy - bendAt(p.z);

        // Slime: fine ripples in the normal, coarser swirls in the colour
        float2 suv = float2(atan2(q.x, q.y) * 1.3, z);
        float3 inPod = podSpace(p);
        if (mat == POD) suv = float2(atan2(inPod.x, -inPod.z) * 0.42, inPod.y * 0.45);
        float  keep = 1.0 - smoothstep(0.004, 0.022, px * t);
        float  h0 = relief(suv, px * t);
        float2 bump = float2(relief(suv + float2(0.014, 0.0), px * t), relief(suv + float2(0.0, 0.014), px * t)) - h0;
        float  mott = noiseR(suv * 0.21) + 1.1 * h0;
        float  metal = mat == SHELL ? tissue.x : 0.0;
        float3 alb = lerp(boneLin, boneLin * float3(0.62, 0.36, 0.32), tissue.y);
        alb = lerp(alb, float3(0.055, 0.060, 0.070), metal);
        bump *= 1.0 - 0.75 * metal;
        if (mat == POD) alb = boneLin * float3(0.75, 0.50, 0.44);
        if (mat == WATER) {
            alb = 0.004; bump = 0.0;
            float2 wv = p.xz * 0.55 + float2(0.0, g_walk * 0.55);
            float2 g = float2(noiseR(wv + float2(0.012, 0.0) + time * 0.006), noiseR(wv + float2(0.0, 0.012) + time * 0.006)) - noiseR(wv + time * 0.006);
            n = normalize(float3(-g.x * 1.5, 1.0, -g.y * 1.5) * float3(keep, 1.0, keep));
        }
        alb *= 0.75 + 0.9 * mott;
        n = normalize(n - 6.0 * (bump.x * right + bump.y * up));

        float3 toL = lamp - p;
        float  dl  = length(toL);
        float3 L   = toL / max(dl, 1e-3);
        float  att = 34.0 / (1.0 + dl * dl);
        float  sh  = shadowAt(p + n * 0.012, L, dl - 0.1);
        float  ndl = dot(n, L);
        float3 V   = -rd;
        float  ndv = saturate(dot(n, V));

        float occ = 1.0;
        float o1 = mapD(p + n * 0.07), o2 = mapD(p + n * 0.24);
        occ = saturate(0.25 + 5.0 * o1) * saturate(0.35 + 2.6 * o2);

        // Diffuse, plus light bleeding round the terminator of anything soft
        float soft = 0.22 * (1.0 - metal);
        float dif  = saturate((ndl + soft) / (1.0 + soft));
        col = alb * lampLin * att * dif * lerp(sh, max(sh, 0.12), soft * 2.0);

        // Membrane is thin: what stands between it and the lamp decides how much comes through
        float thinness = mat == POD ? 1.5 : (mat == SHELL ? 0.06 * tissue.y : 0.0);
        if (thinness > 0.0) {
            float thin = 0.0;
            [unroll]
            for (int s = 1; s <= 4; ++s) thin += max(-mapD(p + L * 0.085 * s), 0.0);
            float leak = exp(-thin * (mat == POD ? 2.6 : 16.0));
            if (mat == POD) {
                // The occupant is opaque: follow the sight line in and see how near it passes
                float near = 1.0;
                [loop]
                for (int j = 1; j <= 18; ++j) near = min(near, occupant(p + rd * 0.055 * j * podScale()));
                leak *= 0.04 + 0.96 * smoothstep(-0.005, 0.030, near);
            }
            col += lampLin * boneLin * float3(1.0, 0.62, 0.45) * att * leak * thinness * max(0.62 + 1.9 * mott, 0.1) * (0.35 + 0.65 * ndv);
        }

        // Water film: a tight highlight and a mirror of the glowing haze
        float3 H = normalize(L + V);
        float  ndh = saturate(dot(n, H));
        float  gloss = lerp(0.25, 1.0, Wetness);
        float  spec = (pow(ndh, 220.0) * 5.0 + pow(ndh, 36.0) * 0.45) * gloss * smoothstep(-0.05, 0.15, ndl);
        float  f0 = lerp(0.04, 0.27, metal);
        float  fres = f0 + (1.0 - f0) * pow(1.0 - ndv, 5.0);
        col += lampLin * att * spec * sh * lerp(0.35, 1.0, fres);
        float3 refl = reflect(rd, n);
        float  open_ = 1.0;
        if (mat == WATER) open_ = smoothstep(0.0, 0.35, mapD(p + refl * 0.6) + 0.10);
        col += lampLin * fres * gloss * open_ * occ * airlight(p, refl, lamp, 12.0) * 0.55;

        // Fill: dim, coloured, from above and behind the viewer
        float up01 = saturate(0.30 + 0.62 * n.y - 0.42 * n.z);
        up01 = up01 * up01 * 1.5 + 0.10;
        col += alb * fillLin * occ * up01 * 0.85;
        float  sheen = pow(saturate(dot(refl, float3(-0.36, 0.72, -0.59))), 14.0);
        col += fillLin * gloss * occ * (0.10 * fres * saturate(0.4 + refl.y) + 0.10 * sheen);
        col *= exp(-haze * t * 0.9);
    } else {
        t = 20.0;
    }

    col += lampLin * haze * 3.6 * airlight(ro, rd, lamp, t);
    col += fillLin * haze * 0.10 * (1.0 - exp(-0.2 * t));
    return spTonemapACES(col * Exposure);
}

float4 main(PS_INPUT input) : SV_TARGET {
    float2 res = max(videoResolution, 1.0);
    float2 scr = spAspectUV(input.uv, res);
    scr.y = -scr.y;

    // Conduit ridges and rib pitch share no period, so the wrap is long enough to be rare
    // and lands on a rib
    g_walk = fmod(time * TravelSpeed, RibSpacing * 512.0);
    g_breath = SP_TAU * fmod(time * BreathRate / 60.0, 1.0);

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
