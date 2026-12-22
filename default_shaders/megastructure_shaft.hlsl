/*{
    "SHADER_TYPE": "generative",
    "DESCRIPTION": "A concrete shaft built from one repeated module, seen from beside a small open lift that descends it for ever. Hard light falls in slanted beams from openings far above, crosses the haze, and breaks on the ribs, ledges, galleries, and pipework of the walls. The person standing on the lift is 1.8 metres tall, and each storey is 7.5.",
    "INPUTS": [
        {"NAME": "LightColour",  "LABEL": "Beam Colour",            "TYPE": "color", "DEFAULT": [1.0, 0.80, 0.50, 1.0]},
        {"NAME": "HazeColour",   "LABEL": "Haze Colour",            "TYPE": "color", "DEFAULT": [0.12, 0.42, 0.55, 1.0]},
        {"NAME": "LampColour",   "LABEL": "Lamp Colour",            "TYPE": "color", "DEFAULT": [1.0, 0.16, 0.05, 1.0]},
        {"NAME": "TravelSpeed",  "LABEL": "Descent Speed (m/s)",    "TYPE": "float", "MIN": -6.0, "MAX": 6.0,  "DEFAULT": 0.9,  "STEP": 0.01},
        {"NAME": "CameraSway",   "LABEL": "Camera Sway",            "TYPE": "float", "MIN": 0.0,  "MAX": 3.0,  "DEFAULT": 1.0,  "STEP": 0.01},
        {"NAME": "CameraPitch",  "LABEL": "Camera Pitch (deg)",     "TYPE": "float", "MIN": -60.0,"MAX": 60.0, "DEFAULT": -10.0,"STEP": 0.1},
        {"NAME": "CameraYaw",    "LABEL": "Camera Yaw (deg)",       "TYPE": "float", "MIN": -60.0,"MAX": 60.0, "DEFAULT": 5.0,  "STEP": 0.1},
        {"NAME": "FieldOfView",  "LABEL": "Field of View (deg)",    "TYPE": "float", "MIN": 20.0, "MAX": 100.0,"DEFAULT": 62.0, "STEP": 0.1},
        {"NAME": "LightAngle",   "LABEL": "Beam Slant (deg)",       "TYPE": "float", "MIN": 0.0,  "MAX": 60.0, "DEFAULT": 36.0, "STEP": 0.1},
        {"NAME": "BeamWidth",    "LABEL": "Beam Width (m)",         "TYPE": "float", "MIN": 1.0,  "MAX": 24.0, "DEFAULT": 9.0,  "STEP": 0.1},
        {"NAME": "LightPower",   "LABEL": "Beam Brightness",        "TYPE": "float", "MIN": 0.0,  "MAX": 4.0,  "DEFAULT": 1.0,  "STEP": 0.01},
        {"NAME": "HazeDensity",  "LABEL": "Haze Density",           "TYPE": "float", "MIN": 0.0,  "MAX": 3.0,  "DEFAULT": 1.0,  "STEP": 0.01},
        {"NAME": "FillLight",    "LABEL": "Fill Light",             "TYPE": "float", "MIN": 0.0,  "MAX": 3.0,  "DEFAULT": 1.0,  "STEP": 0.01},
        {"NAME": "LampAmount",   "LABEL": "Lamps and Windows",      "TYPE": "float", "MIN": 0.0,  "MAX": 3.0,  "DEFAULT": 1.0,  "STEP": 0.01},
        {"NAME": "BuiltDensity", "LABEL": "Infrastructure Density", "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "DEFAULT": 0.45, "STEP": 0.01},
        {"NAME": "Exposure",     "LABEL": "Exposure",               "TYPE": "float", "MIN": 0.1,  "MAX": 5.0,  "DEFAULT": 1.0,  "STEP": 0.01},
        {"NAME": "EdgeSamples",  "LABEL": "Edge Samples",           "TYPE": "long",  "VALUES": [1, 2, 4, 8], "LABELS": ["1 (fastest)", "2", "4", "8 (final render)"], "DEFAULT": 2}
    ]
}*/

// Units are metres. The camera and the lift stay near the origin and the shaft slides
// past them, wrapped every 32 storeys, so a long run never loses precision.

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

static const float HALF_X = 32.0;    // side walls
static const float FAR_Z  = 86.0;    // end wall
static const float BAY    = 10.0;    // rib to rib
static const float STOREY = 7.5;
static const float WRAP   = 32.0;    // storeys before the shaft repeats
static const float3 LIFT  = float3(4.0, 0.0, 13.0);
static const float3 LAMP  = LIFT + float3(-1.9, 2.9, 1.7);

float box2(float2 q) { return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0); }
float box3(float3 p, float3 b) {
    float3 q = abs(p) - b;
    return length(max(q, 0.0)) + min(max(q.x, max(q.y, q.z)), 0.0);
}
float capsule(float3 p, float3 a, float3 b, float r) {
    float3 pa = p - a, ba = b - a;
    return length(pa - ba * saturate(dot(pa, ba) / dot(ba, ba))) - r;
}

float3 bayHash(float bay, float storey, float wall) {
    storey -= WRAP * floor(storey / WRAP);
    return spHash33(float3(bay * 3.1 + wall * 37.0 + 5.0, storey * 1.7 + 2.0, wall + 9.0));
}

// Depth of a bay's back wall behind the wall plane. Ribs and floors stand proud of it,
// so the jump between neighbouring bays is always hidden inside solid concrete.
float bayDepth(float3 h) {
    return h.x < 0.38 ? 0.7 : (h.x < 0.62 ? 2.4 : 6.0);
}

// One wall: s along it, y up it, d out of it into the void.
float wallField(float s, float y, float d, float wall) {
    float bay    = floor(s / BAY);
    float c      = s - (bay + 0.5) * BAY;
    float storey = floor(y / STOREY + 0.5);
    float v      = y - storey * STOREY;                      // 0 at a floor slab
    float level  = floor(y / STOREY);
    float3 h     = bayHash(bay, level, wall);

    float res = d + bayDepth(h);
    // Ribs, two steps deep
    float edge = BAY * 0.5 - abs(c);
    res = min(res, box2(float2(edge - 1.15, d - 0.9)));
    res = min(res, box2(float2(edge - 0.55, d - 1.7)));
    // Floors, and every fourth one a gallery with a parapet
    float big = abs(storey - 4.0 * round(storey * 0.25)) < 0.5 ? 1.0 : 0.0;
    res = min(res, box2(float2(abs(v) - 0.38 - 0.35 * big, d - 0.35 - 3.0 * big)));
    if (big > 0.5) {
        res = min(res, box2(float2(abs(v - 1.2) - 0.65, abs(d - 3.22) - 0.13)));
        // Duct slung beneath the gallery
        res = min(res, length(float2(v + 1.75, d - 1.9)) - 0.62);
    }
    // Mullion splitting the shallow bays
    if (h.x < 0.62) res = min(res, box2(float2(abs(abs(c) - 1.3) - 0.16, d + 0.25)));

    // Risers: whole columns of pipe, clamped at each floor
    float hc = spHash12(float2(bay * 1.7 + 3.0, wall * 11.0 + 7.0));
    if (hc < BuiltDensity) {
        float collar = 0.10 * step(abs(abs(v) - 1.1), 0.16);
        float2 q = float2(c - 1.9, d - 1.35);
        res = min(res, (length(q) - 0.62 - collar) * 0.9);
        q = float2(abs(c + 0.55) - 0.55, d - 1.0);
        res = min(res, (length(q) - 0.27 - collar) * 0.9);
    } else if (h.y < BuiltDensity * 0.8) {
        // Plant on the wall
        res = min(res, box3(float3(c - (h.z - 0.5) * 3.0, y - (level + 0.42) * STOREY, d - 0.1), float3(1.5, 1.5 + h.x, 0.85)));
    }
    return res;
}

// Footbridge: deck, edge beams, handrail, posts. u runs along it, w across.
float bridgeField(float u, float v, float w) {
    float a = abs(w);
    float res = box2(float2(a - 1.7, abs(v) - 0.22));
    res = min(res, box2(float2(abs(a - 1.6) - 0.18, abs(v + 0.45) - 0.6)));
    res = min(res, length(float2(a - 1.65, v - 1.25)) - 0.07);
    float post = u - 2.5 * round(u / 2.5);
    res = min(res, max(length(float2(post, a - 1.65)) - 0.06, abs(v - 0.6) - 0.65));
    return res;
}

float liftField(float3 p) {
    float3 q = p - LIFT;
    float bound = box3(q - float3(0.0, 0.6, 0.0), float3(2.7, 3.6, 2.5));
    float cab = length(float2(abs(q.x) - 2.3, q.z)) - 0.07;     // hoist ropes, unbounded
    if (bound > 1.5) return min(bound, cab);
    float res = box3(q + float3(0.0, 0.16, 0.0), float3(2.4, 0.16, 2.1));
    res = min(res, box3(q + float3(0.0, 0.75, 0.0), float3(1.3, 0.5, 0.8)));
    float2 rail = abs(q.xz) - float2(2.3, 2.0);
    float  ring = abs(max(rail.x, rail.y));
    res = min(res, length(float2(ring, q.y - 1.1)) - 0.055);
    res = min(res, length(float2(ring, q.y - 0.55)) - 0.035);
    float2 corner = abs(abs(q.xz) - float2(1.15, 1.0)) - float2(1.15, 1.0);
    res = min(res, max(length(corner) - 0.055, abs(q.y - 0.55) - 0.55));
    // Yoke carrying the ropes, and the lamp's arm
    res = min(res, max(length(float2(abs(q.x) - 2.3, q.z)) - 0.13, abs(q.y - 1.8) - 1.8));
    res = min(res, box3(q - float3(0.0, 3.6, 0.0), float3(2.5, 0.16, 0.16)));
    res = min(res, capsule(q, float3(-2.3, 3.5, 0.0), LAMP - LIFT + float3(0.0, 0.25, 0.0), 0.06));
    return min(res, cab);
}

// A standing person, weight on one leg, looking over the rail.
float figureField(float3 p) {
    float3 q = p - LIFT - float3(0.55, 0.0, -1.35);
    float b = length(q - float3(0.0, 0.9, 0.0)) - 1.05;
    if (b > 0.6) return b;
    float res = capsule(q, float3(-0.13, 0.05, 0.02), float3(-0.08, 0.88, 0.0), 0.085);
    res = min(res, capsule(q, float3(0.17, 0.05, 0.10), float3(0.08, 0.88, 0.0), 0.085));
    // Long coat: a cone from shoulder to knee
    float k = saturate((q.y - 0.5) / 0.95);
    float coat = (length(q.xz * float2(1.0, 1.35)) - lerp(0.27, 0.20, k)) * 0.7;
    res = min(res, max(coat, abs(q.y - 0.98) - 0.48));
    res = min(res, capsule(q, float3(0.24, 1.38, 0.0), float3(0.30, 1.02, -0.36), 0.06));
    res = min(res, capsule(q, float3(-0.24, 1.38, 0.0), float3(-0.27, 1.02, -0.36), 0.06));
    res = min(res, length(q - float3(0.0, 1.66, -0.03)) - 0.125);
    return res;
}

static float g_scroll;

float map(float3 p) {
    float y = p.y - g_scroll;
    float side = wallField(p.z, y, HALF_X - abs(p.x), p.x > 0.0 ? 1.0 : 2.0);
    float res  = min(side, wallField(p.x + 0.5 * BAY, y, FAR_Z - p.z, 3.0));

    // Bridges join galleries: one across the shaft, one along it half a period away
    float yb = y - 60.0 * round(y / 60.0);
    res = min(res, bridgeField(p.x, yb, p.z - 55.0));
    float yc = y - 30.0 - 60.0 * round((y - 30.0) / 60.0);
    res = min(res, bridgeField(p.z, yc, p.x + 17.0));

    res = min(res, liftField(p));
    return min(res, figureField(p));
}

float3 normalAt(float3 p, float h) {
    const float2 k = float2(1.0, -1.0);
    return normalize(k.xyy * map(p + k.xyy * h) + k.yyx * map(p + k.yyx * h)
                   + k.yxy * map(p + k.yxy * h) + k.xxx * map(p + k.xxx * h));
}

// Beams are upright shafts sheared along the light: in the sheared frame each is a
// rectangle, so what is lit and how far a ray runs through light are both exact.
static float3 g_light;
float2 shear(float3 p) { return p.xz - p.y * g_light.xz / g_light.y; }

static const float3 BEAMS[3] = {
    float3(  4.2, 13.5, 1.0),       // sheared centre x, z, and length factor in z
    float3(-13.0, 79.0, 1.5),
    float3( 27.0, 42.0, 1.4)
};

float beamMask(float2 q, float soft) {
    float m = 0.0;
    [unroll]
    for (int i = 0; i < 3; ++i) {
        float2 e = abs(q - BEAMS[i].xy) - BeamWidth * 0.5 * float2(1.0, BEAMS[i].z);
        m = max(m, 1.0 - smoothstep(-soft, soft, max(e.x, e.y)));
    }
    return m;
}

// Entry and exit of a ray through a slab |a + b t| < w
float2 slab(float a, float b, float w) {
    b = abs(b) < 1e-5 ? 1e-5 : b;
    float t0 = (-w - a) / b, t1 = (w - a) / b;
    return float2(min(t0, t1), max(t0, t1));
}

// Attenuated length of lit haze along a ray, with the lift's own shadow cut out of it.
float beamGlow(float3 ro, float3 rd, float tMax, float sigma) {
    float2 a = shear(ro), b = shear(rd);
    float sum = 0.0;
    [unroll]
    for (int i = 0; i < 3; ++i) {
        float2 half_ = BeamWidth * 0.5 * float2(1.0, BEAMS[i].z);
        float2 sx = slab(a.x - BEAMS[i].x, b.x, half_.x);
        float2 sz = slab(a.y - BEAMS[i].y, b.y, half_.y);
        float t0 = max(max(sx.x, sz.x), 0.0), t1 = min(min(sx.y, sz.y), tMax);
        if (t1 > t0) sum += exp(-sigma * t0) - exp(-sigma * t1);
        if (i == 0) {
            float2 c = shear(LIFT);
            sx = slab(a.x - c.x, b.x, 2.4);
            sz = slab(a.y - c.y, b.y, 2.1);
            float2 sy = slab(ro.y - LIFT.y + 60.0, rd.y, 60.0);
            float s0 = max(max(max(sx.x, sz.x), sy.x), t0), s1 = min(min(min(sx.y, sz.y), sy.y), t1);
            if (s1 > s0) sum -= exp(-sigma * s0) - exp(-sigma * s1);
        }
    }
    return max(sum, 0.0);
}

float shadowAt(float3 p) {
    float t = 0.05, res = 1.0;
    [loop]
    for (int i = 0; i < 40; ++i) {
        float h = map(p + g_light * t);
        res = min(res, 60.0 * h / t);
        if (res < 0.01 || t > 50.0) break;
        t += clamp(h, 0.04, 4.0);
    }
    return saturate(res);
}

float openness(float3 p, float3 n) {
    float occ = 0.0, sca = 1.0;
    [unroll]
    for (int i = 0; i < 4; ++i) {
        float h = 0.25 + 0.75 * i * i * 0.6;
        occ += sca * saturate((h - map(p + n * h)) / h);
        sca *= 0.65;
    }
    return saturate(1.0 - 0.50 * occ);
}

float3 render(float2 scr, float2 res) {
    float focal = 1.0 / tan(radians(FieldOfView) * 0.5);
    float yaw   = radians(CameraYaw + 1.6 * CameraSway * sin(time * 0.047));
    float pitch = radians(CameraPitch + 1.2 * CameraSway * sin(time * 0.036 + 1.7));
    float3 fwd  = float3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch));
    float3 right = float3(cos(yaw), 0.0, -sin(yaw));
    float3 up   = cross(fwd, right);
    float3 ro   = float3(-4.0 + 1.3 * CameraSway * sin(time * 0.031), 2.6 + 0.5 * CameraSway * sin(time * 0.053), -9.0);
    float3 rd   = normalize(scr.x * right + scr.y * up + focal * fwd);
    float  px   = 2.0 / (res.y * focal);

    float3 beamLin = spSrgbToLinear(LightColour.rgb) * 8.0 * LightPower;
    float3 hazeLin = spSrgbToLinear(HazeColour.rgb);
    float3 lampLin = spSrgbToLinear(LampColour.rgb) * LampAmount;

    float t = 0.5;
    bool  found = false;
    [loop]
    for (int i = 0; i < 140; ++i) {
        float h = map(ro + rd * t);
        if (h < px * t * 0.5) { found = true; break; }
        t += h * 0.96;
        if (t > 170.0) break;
    }

    // Haze is lit from above, so it is bright overhead and sinks to its own dark below
    float  sigma = 0.0085 * HazeDensity;
    float  lift01 = saturate(0.5 + 0.9 * rd.y);
    float3 hazeHere = hazeLin * (0.07 + 1.7 * lift01 * lift01 * lift01);
    float3 col = hazeHere;

    if (found) {
        float3 p = ro + rd * t;
        float3 n = normalAt(p, max(px * t * 0.7, 0.002));
        float  occ = openness(p, n);
        bool   man = figureField(p) < 0.02;
        bool   onLift = !man && liftField(p) < 0.02;
        float  yw = p.y - g_scroll;

        // Board-marked concrete: pour joints, rain streaks, and mottling
        float2 q = abs(n.x) > 0.6 ? float2(p.z, yw) : (abs(n.y) > 0.6 ? p.xz : float2(p.x, yw));
        float fade = 1.0 - smoothstep(0.03, 0.16, px * t);
        float streak = noiseTexture.SampleLevel(noiseSampler, q * float2(0.17, 0.012), 0).r;
        float blot   = noiseTexture.SampleLevel(noiseSampler, q * 0.043 + 0.2, 0).r;
        float fine   = noiseTexture.SampleLevel(noiseSampler, q * float2(0.23, 0.31), 0).r;
        float alb = 0.42 * (0.62 + 0.36 * blot + 0.34 * streak) * lerp(1.0, 0.78 + 0.44 * fine, fade);
        float joint = abs(q.y - 1.25 * round(q.y / 1.25));
        alb *= 1.0 - 0.35 * fade * (1.0 - smoothstep(0.0, 0.05 + px * t, joint)) * step(abs(n.y), 0.6);
        float3 albedo = alb * float3(1.0, 0.97, 0.92);
        if (onLift) albedo = float3(0.16, 0.15, 0.14);
        if (man)    albedo = float3(0.05, 0.05, 0.06);

        float sun = saturate(dot(n, g_light)) * beamMask(shear(p), 0.10 + 0.5 * px * t);
        if (sun > 0.001) sun *= shadowAt(p + n * 0.03);
        float skyward = 0.5 + 0.5 * n.y;
        float3 fill = hazeLin * (0.16 + 1.05 * skyward * skyward) * exp(clamp(p.y, -60.0, 40.0) * 0.012);
        // Light returned by whatever the beams strike, strongest low on the right
        float3 bounce = beamLin * 0.012 * saturate(0.6 - 0.5 * n.x - 0.3 * n.y);
        col = albedo * (beamLin * sun + (fill + bounce) * occ * FillLight);

        // The lift's lamp
        float3 toLamp = LAMP - p;
        float  d2 = dot(toLamp, toLamp);
        col += albedo * lampLin * 26.0 * saturate(dot(n, toLamp) * rsqrt(max(d2, 1e-4)) + 0.1) / (1.0 + d2) * saturate(1.2 - d2 / 160.0);

        // Occupied storeys: a slit of light at the back of some bays
        if (!onLift && !man) {
            bool  end = FAR_Z - p.z < HALF_X - abs(p.x);
            float s   = end ? p.x + 0.5 * BAY : p.z;
            float d   = end ? FAR_Z - p.z : HALF_X - abs(p.x);
            float w   = end ? 3.0 : (p.x > 0.0 ? 1.0 : 2.0);
            float bay = floor(s / BAY), lv = floor(yw / STOREY);
            float3 h  = bayHash(bay, lv, w);
            float c = abs(s - (bay + 0.5) * BAY), v = yw - (lv + 0.62) * STOREY;
            float e = max(c - 1.05, abs(v) - 0.32);
            float lit = (1.0 - smoothstep(0.0, 0.03 + px * t, e)) * step(d, -0.55) * step(h.z, 0.16) * step(h.x, 0.62);
            col = lerp(col, lampLin * 3.0, lit);
        }
    }

    // The march ends at 170 m; with the haze turned right down, distance still has to close
    float seen = exp(-sigma * min(t, 400.0)) * (1.0 - smoothstep(100.0, 165.0, t));
    col = lerp(hazeHere, col, seen);

    // Forward scattering makes the beams brighter when looked at against the light
    float cosT = dot(rd, g_light);
    float phase = 0.10 + 0.20 * saturate(0.5 + 0.5 * cosT) * saturate(0.5 + 0.5 * cosT);
    col += beamLin * phase * beamGlow(ro, rd, t, max(sigma, 1e-5)) * 0.9;

    // The bulb itself, with the small halo that haze gives it
    float3 lv3 = LAMP - ro;
    float  tl  = dot(lv3, rd);
    float  miss = length(lv3 - rd * tl);
    if (tl < t + 0.3) {
        col += lampLin * (12.0 * (1.0 - smoothstep(0.13, 0.13 + px * tl, miss)) + 0.030 * HazeDensity / (0.04 + miss * miss));
    }
    return spTonemapACES(col * Exposure);
}

float4 main(PS_INPUT input) : SV_TARGET {
    float2 res = max(videoResolution, 1.0);
    float2 scr = spAspectUV(input.uv, res);
    scr.y = -scr.y;

    g_scroll = fmod(time * TravelSpeed, WRAP * STOREY);
    float slant = radians(LightAngle);
    g_light = normalize(float3(-sin(slant), cos(slant), -0.42 * sin(slant)));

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
