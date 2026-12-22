/*{
    "SHADER_TYPE": "generative",
    "DESCRIPTION": "Saffman-Taylor viscous fingering in a Hele-Shaw cell: a thin fluid is pushed into a thick one between two plates, the front goes unstable, and it breaks into fingers. A finger holds the width that surface tension allows, so as the front spreads each tip flattens and splits in two, and the fingers that fall behind are starved of pressure and stop. Surface Tension sets the finger width, Viscosity Ratio how much of the thick fluid is left between the fingers, and Geometry chooses radial injection, a straight front, or a thin branching form. The fluid is injected, drawn back, and injected again.",
    "INPUTS": [
        {"NAME": "viscosityRatio",  "LABEL": "Viscosity Ratio",  "TYPE": "float", "MIN": 0.01, "MAX": 1.0,  "STEP": 0.01, "DEFAULT": 0.35},
        {"NAME": "surfaceTension",  "LABEL": "Surface Tension",  "TYPE": "float", "MIN": 0.01, "MAX": 1.0,  "STEP": 0.01, "DEFAULT": 0.25},
        {"NAME": "injectionRate",   "LABEL": "Injected Volume",  "TYPE": "float", "MIN": 0.05, "MAX": 1.0,  "STEP": 0.01, "DEFAULT": 0.4},
        {"NAME": "noiseAmplitude",  "LABEL": "Noise Amplitude",  "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "STEP": 0.01, "DEFAULT": 0.65},
        {"NAME": "colourByPressure","LABEL": "Colour by Pressure","TYPE": "bool", "DEFAULT": true},
        {"NAME": "formulation",     "LABEL": "Geometry",         "TYPE": "long",
         "VALUES": [0,1,2], "LABELS": ["Radial","Linear","Branching"], "DEFAULT": 0},
        {"NAME": "animSpeed",       "LABEL": "Anim Speed",       "TYPE": "float", "MIN": 0.0, "MAX": 5.0, "STEP": 0.01, "DEFAULT": 1.0},
        {"NAME": "FluidColour",     "LABEL": "Fluid Colour",     "TYPE": "color", "DEFAULT": [0.86,0.10,0.16,1.0]},
        {"NAME": "audioAmount",     "LABEL": "Audio Amount",     "TYPE": "float", "MIN": 0.0, "MAX": 1.0, "STEP": 0.01, "DEFAULT": 0.6},
        {"NAME": "GlowAmount",      "LABEL": "Interface Glow",   "TYPE": "float", "MIN": 0.0, "MAX": 3.0, "STEP": 0.01, "DEFAULT": 0.6},
        {"NAME": "Exposure",        "LABEL": "Exposure",         "TYPE": "float", "MIN": 0.1, "MAX": 4.0, "STEP": 0.01, "DEFAULT": 1.0},
        {"NAME": "VignetteAmt",     "LABEL": "Vignette",         "TYPE": "float", "MIN": 0.0, "MAX": 1.0, "STEP": 0.01, "DEFAULT": 0.35},
        {"NAME": "bassIn",          "LABEL": "Bass",             "TYPE": "audio", "BAND": "bass"},
        {"NAME": "highIn",          "LABEL": "Treble",           "TYPE": "audio", "BAND": "high"},
        {"NAME": "beatIn",          "LABEL": "Beat",             "TYPE": "audio", "BAND": "beat"},
        {"NAME": "SourceColour",    "LABEL": "Pressure Colour",  "TYPE": "color", "DEFAULT": [1.0,0.74,0.28,1.0]},
        {"NAME": "MediumColour",    "LABEL": "Viscous Fluid Colour", "TYPE": "color", "DEFAULT": [0.05,0.16,0.24,1.0]},
        {"NAME": "Relief",          "LABEL": "Relief",           "TYPE": "float", "MIN": 0.0, "MAX": 1.0, "STEP": 0.01, "DEFAULT": 0.7},
        {"NAME": "LightAngle",      "LABEL": "Light Angle (deg)","TYPE": "float", "MIN": 0.0, "MAX": 360.0,"STEP": 1.0, "DEFAULT": 120.0},
        {"NAME": "IsobarAmount",    "LABEL": "Isobars",          "TYPE": "float", "MIN": 0.0, "MAX": 1.0, "STEP": 0.01, "DEFAULT": 0.4}
    ]
}*/

// The interface is the outline of a tree of fingers. In the radial forms a finger splits
// every time the radius doubles, which is exactly what keeps its width constant on a
// front that keeps getting longer; on the straight front the length is fixed, so the
// tree runs the other way and neighbours are shielded off until few are left.
//
// Each level of the tree divides the front into equal sectors, so the only fingers near a
// pixel are the ones in its own sector and the two beside it. Their parents lie in the
// same three sectors one level down, which lets the whole tree be walked outward with
// three branches in hand and no search.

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
    float2 uv : TEXCOORD0;
};

#define LEVELS 7

struct Shape {
    float  d;     // signed distance to the interface, negative inside a finger
    float2 g;     // unit direction of increasing distance
};

// Union with a fillet of size k; the gradient is blended by the same weight.
void addFinger(inout Shape s, float2 p, float2 a, float2 b, float wa, float wb, float k) {
    float2 ab = b - a;
    float  t  = saturate(dot(p - a, ab) / max(dot(ab, ab), 1e-9));
    float2 v  = p - (a + ab * t);
    float  l  = max(length(v), 1e-6);
    float  d  = l - lerp(wa, wb, t);
    float  h  = saturate(0.5 + 0.5 * (s.d - d) / k);
    s.d = lerp(s.d, d, h) - k * h * (1.0 - h);
    s.g = lerp(s.g, v / l, h);
}

// Two channels of value noise in 0..1. The bends are many pixels deep, and the shared noise
// texture holds only 256 levels, which would show as steps along the interface.
float2 warpNoise(float2 p) {
    float2 i = floor(p), f = p - i;
    float2 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
    return lerp(lerp(spHash22(i),                    spHash22(i + float2(1.0, 0.0)), u.x),
                lerp(spHash22(i + float2(0.0, 1.0)), spHash22(i + float2(1.0, 1.0)), u.x), u.y);
}

float2 polar(float r, float turn) {
    return r * float2(cos(SP_TAU * turn), sin(SP_TAU * turn));
}

float4 main(PS_INPUT input) : SV_TARGET {
    float aBass = bassIn * audioAmount;
    float aHigh = highIn * audioAmount;
    float aBeat = beatIn * audioAmount;

    float  ar = videoResolution.x / max(videoResolution.y, 1.0);
    float  px = 1.0 / max(videoResolution.y, 1.0);
    float2 p  = spAspectUV(input.uv, videoResolution) * float2(0.5, -0.5);   // y spans one unit

    // Inject, hold, draw back. The run starts part-way through, and each one is seeded
    // afresh while the cell is empty. Injection at a constant rate grows an area, so the
    // radius follows the square root of time.
    float cycle = time * animSpeed / 40.0 + 0.22;
    float seed  = floor(cycle);
    float ph    = cycle - seed;
    float fill  = sqrt(saturate(ph / 0.82)) * (1.0 - smoothstep(0.90, 1.0, ph));
    float swell = 1.0 + aBass * 0.35 + aBeat * 0.08;

    // Finger spacing just after a split. Treble narrows it.
    float lam   = lerp(0.016, 0.115, surfaceTension) * (1.0 - aHigh * 0.5);
    float noisy = noiseAmplitude;
    float thin  = formulation == 2 ? 0.55 : 1.0;
    float body  = lerp(0.76, 1.08, viscosityRatio) * thin;
    float shield = (formulation == 2 ? 0.55 : 0.42) * noisy * lerp(1.2, 0.7, viscosityRatio);

    // Bend the plane so no finger is straight: a long bend several fingers wide, and a
    // short one that puts lobes and necks along their sides.
    float2 q = p + (warpNoise(p * 0.12 / lam + seed * 13.7 + 50.0) - 0.5) * lam * 3.6 * noisy;
    q += (warpNoise(p * 0.37 / lam + seed * 7.3 + 90.0) - 0.5) * lam * 1.25 * noisy;

    Shape s;
    s.d = 1e3;
    s.g = float2(0.0, 1.0);
    float k = lam * 0.45 * thin;
    float along;                 // distance from the source, for the pressure
    float reach;

    if (formulation == 1) {
        float x = q.x + ar * 0.5;
        reach = injectionRate * 2.3 * ar * fill * swell;
        along = x;

        // Fluid already past the whole front.
        float base = min(reach, lam * 1.5);
        s.d = x - base;
        s.g = float2(1.0, 0.0);

        float count = max(round(1.0 / (lam * 0.95)), 4.0);
        float x0    = 0.0;
        float len   = lam * 2.6;
        [loop] for (int g = 0; g < LEVELS; ++g) {
            bool  merging = g < 2;
            float i0 = floor((q.y + 0.5) * count);
            [unroll] for (int j = -1; j <= 1; ++j) {
                float  id  = i0 + float(j);
                float2 h0  = spHash22(float2(id + 71.0, float(g) * 17.0 + seed * 31.0));
                float  up  = floor(id * 0.5);
                float2 h1  = spHash22(float2(up + 71.0, float(g + 1) * 17.0 + seed * 31.0));
                // One of each pair wins and carries on as the finger of the next level.
                // Once they are far enough apart to ignore each other, all of them do.
                bool   wins = !merging || (h1.x > 0.5) == (id - up * 2.0 > 0.5);
                float  nextId = merging ? up : id;
                h1 = merging ? h1 : spHash22(float2(id + 71.0, float(g + 1) * 17.0 + seed * 31.0));
                float  y0   = (id + 0.5 + (h0.y - 0.5) * 0.6) / count - 0.5;
                float  y1   = wins ? (nextId + 0.5 + (h1.y - 0.5) * 0.6) / (merging ? count * 0.5 : count) - 0.5
                                   : y0 + (h0.x - 0.5) * 0.3 / count;
                float  x1   = x0 + len * (wins ? 1.0 : 0.35 + 0.45 * h0.x);
                float  tip  = min(reach * (1.0 - shield * 0.35 * h0.y), x1);
                if (tip > x0) {
                    float t  = (tip - x0) / (x1 - x0);
                    float w0 = min(0.32 / count, lam * 1.1) * body;
                    float w1 = min((wins ? 0.46 : 0.36) / count, lam * 1.35) * body;
                    addFinger(s, q, float2(x0 - ar * 0.5, y0),
                              float2(tip - ar * 0.5, lerp(y0, y1, smoothstep(0.0, 1.0, t))),
                              w0, lerp(w0, w1, t), k);
                }
            }
            x0    += len;
            len    = merging ? len * 1.5 : ar * 0.2;
            count *= merging ? 0.5 : 1.0;
        }
    } else {
        float r     = length(q);
        float turns = atan2(q.y, q.x) / SP_TAU;
        turns -= floor(turns);
        reach = injectionRate * 1.75 * fill * swell;
        along = r;

        float count = formulation == 2 ? 4.0 : 5.0;
        float r1    = count * 2.0 * lam / SP_TAU;       // where the first fingers split

        s.d = r - min(reach, r1 * 0.55);
        s.g = q / max(r, 1e-6);

        // The three branches in hand, for the sector to the left, this one, and the right.
        float2 pos[3] = { float2(0.0, 0.0), float2(0.0, 0.0), float2(0.0, 0.0) };
        float  rad[3] = { 0.0, 0.0, 0.0 };
        float  lim[3] = { reach, reach, reach };
        float  iPrev  = 0.0;

        [loop] for (int g = 0; g < LEVELS; ++g) {
            float i0 = floor(turns * count);
            float2 nPos[3];
            float  nRad[3], nLim[3];
            [unroll] for (int j = 0; j < 3; ++j) {
                float raw = i0 + float(j) - 1.0;
                float id  = raw - count * floor(raw / count);
                float2 h  = spHash22(float2(id + 13.0, float(g) * 17.0 + seed * 31.0));

                int    m   = g == 0 ? 1 : clamp((int)(floor(raw * 0.5) - iPrev) + 1, 0, 2);
                float2 a   = m == 0 ? pos[0] : (m == 1 ? pos[1] : pos[2]);
                float  ra  = m == 0 ? rad[0] : (m == 1 ? rad[1] : rad[2]);
                float  la  = m == 0 ? lim[0] : (m == 1 ? lim[1] : lim[2]);

                float  rb  = r1 * (1.0 + (h.x - 0.5) * 0.7 * noisy);
                float2 b   = polar(rb, (raw + 0.5 + (h.y - 0.5) * 0.8 * noisy) / count);
                // A finger that falls behind is starved: its tip, and every branch it
                // might have grown, stops short of the front.
                float  starve = frac(h.x * 7.31 + h.y * 3.17);
                float  lb  = min(la, reach * (1.0 - shield * starve * starve * 1.6));

                if (lb > ra) {
                    float t  = saturate((lb - ra) / (rb - ra));
                    float w0 = 0.37 * lam * body;
                    float w1 = 0.86 * lam * body;
                    addFinger(s, q, a, lerp(a, b, t), w0, lerp(w0 * 1.15, w1, t), k);
                }
                nPos[j] = b;
                nRad[j] = rb;
                nLim[j] = lb > rb ? lb : 0.0;
            }
            pos = nPos; rad = nRad; lim = nLim;
            iPrev  = i0;
            count *= 2.0;
            r1    *= 2.0;
        }
    }

    // Necks and bulges: the width of a finger is only ever roughly what tension allows.
    s.d -= (warpNoise(p * 0.27 / lam + seed * 5.1 + 20.0).x - 0.5) * lam * 0.42 * noisy * thin;

    // 1 at the source, 0 at the furthest tip, falling with the logarithm of the distance
    // as it does around a point source.
    float pressure = saturate(log((reach + lam) / max(along + lam * 0.5, 1e-4)) / log((reach + lam) / (lam * 0.5)));

    float  w      = px * 0.75;
    float  inside = smoothstep(w, -w, s.d);
    float3 fluidLin  = spSrgbToLinear(FluidColour.rgb);
    float3 sourceLin = spSrgbToLinear(SourceColour.rgb);
    float3 mediumLin = spSrgbToLinear(MediumColour.rgb);

    // Between the plates the fluid is a flat film that curves only at its rim, within
    // about a gap's width of the interface.
    float  depth = max(-s.d, 0.0);
    float  rimW  = lam * 0.30 * thin;
    float  slope = exp(-depth / rimW) * 1.5;
    float2 dir   = s.g * rsqrt(max(dot(s.g, s.g), 1e-8));
    float3 nrm   = normalize(float3(dir * slope, 1.0));
    float  la    = radians(LightAngle);
    float3 L     = normalize(float3(cos(la), sin(la), 0.75));
    float  diff  = saturate(dot(nrm, L)) / 0.6;
    float  spec  = pow(saturate(dot(nrm, normalize(L + float3(0.0, 0.0, 1.0)))), 70.0) - 0.02;

    float mottle = noiseTexture.SampleLevel(noiseSampler, p * 1.7 + seed * 0.19, 0).r;
    float3 fluid = colourByPressure ? lerp(fluidLin, sourceLin, pressure * pressure * 0.9 + pressure * 0.1)
                                    : fluidLin;
    fluid *= lerp(0.8, 1.2, mottle) * (0.55 + 0.75 * pressure);
    fluid *= lerp(1.0, 0.25 + 0.75 * diff, Relief);
    fluid += (0.5 + 0.5 * fluidLin) * max(spec, 0.0) * 0.8 * Relief;

    // In the thick fluid the pressure falls off away from the interface, and lines of
    // equal pressure crowd against the tips.
    float  outD  = max(s.d, 0.0);
    float  level = log2(outD / lam + 0.35) * 2.0;
    float  isoW  = max(px / (lam * (outD / lam + 0.35)) * 2.9, 1e-4);    // footprint of level
    float  phase = abs(frac(level) - 0.5);
    float  iso   = saturate((0.035 + isoW * 0.5 - (0.5 - phase)) / isoW) * saturate(0.6 / (isoW + 0.6));
    float  near  = exp(-max(along - reach, 0.0) / (lam * 6.0));
    float  close = exp(-outD / (lam * 1.1));
    float3 medium = mediumLin * (0.35 + 0.9 * near) * lerp(0.85, 1.15, mottle);
    medium += mediumLin * iso * close * IsobarAmount * 6.0;
    // The film stands proud of the plate and shades the fluid beside it.
    float shade = exp(-outD / (lam * 0.35));
    medium *= 1.0 - 0.6 * Relief * shade * saturate(0.5 - 0.5 * dot(dir, L.xy) / 0.8);

    float3 col = lerp(medium, fluid, inside);

    float gw = lam * 0.10 * (1.0 + aBeat * 0.6);
    col += lerp(sourceLin, fluidLin, 0.3) * GlowAmount * 0.55 * gw * gw / (s.d * s.d + gw * gw)
         * (1.0 + aBeat * 0.8);

    col *= Exposure;
    col *= spVignette(input.uv, VignetteAmt, 0.85);

    col = spLinearToSrgb(spTonemapTanh(col));
    col = spDither(col, input.pos.xy, 1.0 / 255.0);
    return float4(saturate(col), 1.0);
}
