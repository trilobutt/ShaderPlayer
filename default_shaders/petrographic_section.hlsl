/*{
    "SHADER_TYPE": "generative",
    "DESCRIPTION": "A rock ground to thirty microns and seen between crossed polarising filters. Every interference colour is computed, by summing sixteen wavelengths of light over the grain's birefringence times its thickness, so changing the thickness walks each mineral through the Michel-Levy sequence. As the stage turns, each grain goes dark every ninety degrees at its own angle. Plagioclase shows lamellar twinning, augite its two cleavages, olivine its curved fractures, microcline its tartan twinning, and quartz its wavy extinction.",
    "INPUTS": [
        {"NAME": "Rock",          "LABEL": "Rock",                    "TYPE": "long",  "VALUES": [0, 1, 2], "LABELS": ["Olivine gabbro", "Granite", "Peridotite"], "DEFAULT": 0},
        {"NAME": "Rotating",      "LABEL": "What Turns",              "TYPE": "long",  "VALUES": [0, 1], "LABELS": ["The stage", "The polarisers"], "DEFAULT": 0},
        {"NAME": "TurnSpeed",     "LABEL": "Turn Speed (deg/s)",      "TYPE": "float", "MIN": -30.0,"MAX": 30.0, "DEFAULT": 1.6,  "STEP": 0.1},
        {"NAME": "StageAngle",    "LABEL": "Stage Angle (deg)",       "TYPE": "float", "MIN": -180.0,"MAX": 180.0,"DEFAULT": 0.0, "STEP": 0.1},
        {"NAME": "AnalyserAngle", "LABEL": "Analyser Angle (deg)",    "TYPE": "float", "MIN": 0.0,  "MAX": 90.0, "DEFAULT": 90.0, "STEP": 0.1},
        {"NAME": "Thickness",     "LABEL": "Thickness (microns)",     "TYPE": "float", "MIN": 3.0,  "MAX": 120.0,"DEFAULT": 30.0, "STEP": 0.1},
        {"NAME": "WedgeAmount",   "LABEL": "Uneven Grinding",         "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "DEFAULT": 0.12, "STEP": 0.01},
        {"NAME": "Magnification", "LABEL": "Magnification",           "TYPE": "float", "MIN": 0.3,  "MAX": 5.0,  "DEFAULT": 1.0,  "STEP": 0.01},
        {"NAME": "SpecimenSeed",  "LABEL": "Specimen",                "TYPE": "float", "MIN": 0.0,  "MAX": 100.0,"DEFAULT": 0.0,  "STEP": 1.0},
        {"NAME": "LathDensity",   "LABEL": "Feldspar Laths",          "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "DEFAULT": 0.62, "STEP": 0.01},
        {"NAME": "TwinSpacing",   "LABEL": "Twin Lamella Width",      "TYPE": "float", "MIN": 0.3,  "MAX": 3.0,  "DEFAULT": 1.0,  "STEP": 0.01},
        {"NAME": "ReliefAmount",  "LABEL": "Cracks and Cleavage",     "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "DEFAULT": 0.7,  "STEP": 0.01},
        {"NAME": "Vividness",     "LABEL": "Colour Vividness",        "TYPE": "float", "MIN": 0.0,  "MAX": 2.0,  "DEFAULT": 1.15, "STEP": 0.01},
        {"NAME": "LampColour",    "LABEL": "Microscope Lamp Colour",  "TYPE": "color", "DEFAULT": [1.0, 0.98, 0.94, 1.0]},
        {"NAME": "Exposure",      "LABEL": "Exposure",                "TYPE": "float", "MIN": 0.1,  "MAX": 5.0,  "DEFAULT": 1.1,  "STEP": 0.01},
        {"NAME": "EdgeSamples",   "LABEL": "Edge Samples",            "TYPE": "long",  "VALUES": [1, 2, 4, 8], "LABELS": ["1 (fastest)", "2", "4", "8 (final render)"], "DEFAULT": 4}
    ]
}*/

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

// Sixteen wavelengths from 400 to 695 nm as 1/micron, and what each adds to linear sRGB:
// the CIE 1931 matching functions, binned, with an equal-energy lamp balanced to white.
static const float4 INV_LAMBDA[4] = {
    float4(2.487562, 2.361275, 2.262443, 2.169197), float4(2.085506, 2.008032, 1.934236, 1.867414),
    float4(1.805054, 1.745201, 1.690617, 1.639344), float4(1.589825, 1.544402, 1.501502, 1.443001) };
static const float4 TO_R[4] = {
    float4( 0.0042,  0.0198,  0.0339, -0.0029), float4(-0.0406, -0.0881, -0.1274, -0.0957),
    float4( 0.0147,  0.1810,  0.3042,  0.3590), float4( 0.2613,  0.1222,  0.0437,  0.0108) };
static const float4 TO_G[4] = {
    float4(-0.0039, -0.0232, -0.0417, -0.0152), float4( 0.0340,  0.1087,  0.2163,  0.2653),
    float4( 0.2572,  0.1768,  0.0713, -0.0028), float4(-0.0253, -0.0142, -0.0038,  0.0005) };
static const float4 TO_B[4] = {
    float4( 0.0306,  0.1820,  0.3611,  0.3326), float4( 0.1631,  0.0532, -0.0027, -0.0263),
    float4(-0.0328, -0.0279, -0.0175, -0.0093), float4(-0.0037, -0.0014, -0.0007, -0.0004) };

static const int OLIVINE = 0;
static const int AUGITE  = 1;
static const int PLAGIOCLASE = 2;
static const int QUARTZ  = 3;
static const int MICROCLINE = 4;
static const int BIOTITE = 5;
static const int OPAQUE  = 6;

// Maximum birefringence of each mineral, in the order above.
static const float BIREF[7] = { 0.037, 0.025, 0.0092, 0.0092, 0.0070, 0.045, 0.0 };

float2x2 turn(float a) { float c = cos(a), s = sin(a); return float2x2(c, s, -s, c); }

float noiseR(float2 q) { return noiseTexture.SampleLevel(noiseSampler, q, 0).r - 0.5; }

struct Grain {
    int    kind;
    float2 q;        // position in the grain's own frame
    float  axis;     // orientation of that frame in the section
    float4 rnd;
    float  rim;      // distance to the grain boundary
};

int pickMineral(float h) {
    if (Rock == 1) return h < 0.44 ? QUARTZ : (h < 0.80 ? MICROCLINE : (h < 0.92 ? BIOTITE : PLAGIOCLASE));
    if (Rock == 2) return h < 0.70 ? OLIVINE : (h < 0.96 ? AUGITE : OPAQUE);
    return h < 0.40 ? OLIVINE : (h < 0.88 ? AUGITE : (h < 0.95 ? PLAGIOCLASE : OPAQUE));
}

// Interlocking mosaic. The cell at the origin grew first and largest: it is the one the
// eye settles on, and its neighbours fit round it.
void mosaic(float2 p, float seed, inout Grain g) {
    float2 w = p + 0.22 * float2(noiseR(p * 0.26 + seed), noiseR(p * 0.26 + 0.47 - seed))
                 + 0.070 * float2(noiseR(p * 0.8), noiseR(p * 0.8 + 0.3))
                 + 0.018 * float2(noiseR(p * 2.6), noiseR(p * 2.6 + 0.6));
    w *= 1.35;
    float2 c = floor(w);
    float d1 = 1e3, d2 = 1e3;
    float2 best = 0.0, bestOff = 0.0;
    [unroll] for (int j = -1; j <= 1; ++j)
    [unroll] for (int i = -1; i <= 1; ++i) {
        float2 id = c + float2(i, j);
        float2 off = w - (id + 0.12 + 0.76 * spHash22(id + seed + 9.0));
        float d = length(off);
        d -= 0.26 * spHash12(id * 1.3 + seed) + (dot(id, id) < 0.5 ? 0.24 : 0.0);
        if (d < d1) { d2 = d1; d1 = d; best = id; bestOff = off; }
        else if (d < d2) d2 = d;
    }
    float2 h = spHash22(best * 1.7 + seed + 31.0);
    float2 k = spHash22(best * 2.3 + seed + 71.0);
    g.rnd  = float4(h, k);
    g.kind = pickMineral(h.x);
    g.axis = k.x * SP_PI;
    if (dot(best, best) < 0.5) {
        g.kind = Rock == 1 ? MICROCLINE : OLIVINE;
        g.rnd  = float4(h.x, 0.88, k);
        g.axis = 0.80;
    }
    g.q    = mul(turn(g.axis), bestOff / 1.35);
    g.rim  = (d2 - d1) * 0.5 / 1.35;
}

// Feldspar laths crystallised before the pyroxene that encloses them, so they lie across
// its grains in every direction. The highest-ranked lath covering a point owns it.
void laths(float2 p, float scale, float share, float seed, inout Grain g, inout float rank) {
    float2 w = p / scale;
    float2 c = floor(w);
    float2 fray = 0.045 * float2(noiseR(p * 1.3 + seed), noiseR(p * 1.3 + 0.5))
                + 0.016 * float2(noiseR(p * 4.1), noiseR(p * 4.1 + 0.3));
    [unroll] for (int j = -1; j <= 1; ++j)
    [unroll] for (int i = -1; i <= 1; ++i) {
        float2 id = c + float2(i, j);
        float2 h  = spHash22(id + seed);
        float2 k  = spHash22(id * 1.9 + seed + 50.0);
        float  a  = k.x * SP_PI;
        float2 q  = mul(turn(a), (w - id - 0.15 - 0.7 * h) * scale);
        float2 hs = scale * float2(0.40 + 0.46 * k.y, 0.060 + 0.15 * h.y * h.y);
        float2 e  = abs(q + fray) - hs;
        // Ends are ragged and slightly pointed
        float  d  = max(e.x + 0.35 * abs(q.y), e.y);
        float  r  = spHash12(id * 3.1 + seed + 5.0);
        if (d < 0.0 && r < share && r + 1.0 > rank) {
            rank = r + 1.0;
            g.kind = PLAGIOCLASE;
            g.q    = q;
            g.axis = a;
            g.rnd  = float4(h, k);
            g.rim  = -d;
        } else if (d >= 0.0 && r < share && r + 1.0 > rank) {
            g.rim = min(g.rim, d);
        }
    }
}

// Albite twins: slabs of irregular width whose optics alternate, some of them pinching
// out along their length. Returns -1 or 1.
float lamellae(float2 q, float width, float seed) {
    float x = q.y / width + 40.0;
    float i = floor(x);
    float cut = 0.10 + 0.80 * spHash12(float2(i, seed));
    cut -= 0.75 * step(0.55, spHash12(float2(i, seed + 4.0))) * smoothstep(0.0, 0.10, q.x * (spHash12(float2(i, seed + 8.0)) - 0.5));
    return (x - i) < cut ? 1.0 : -1.0;
}

// Cleavage: thin dark lines at a spacing, broken along their length, and faded out
// before they alias.
float ruling(float2 q, float spacing, float width, float px) {
    float f = q.y / spacing;
    float i = round(f);
    float keep = smoothstep(-0.06, 0.06, noiseR(float2(q.x * 0.9 + i * 0.37, i * 0.113)));
    float d = abs(f - i) * spacing;
    return keep * (1.0 - smoothstep(width, width + px, d)) * (1.0 - smoothstep(0.15, 0.5, px / spacing));
}

// Olivine has no cleavage. It breaks along rough, curving, roughly parallel fractures.
float fracture(float2 q, float spacing, float px, float seed) {
    float y = q.y + 0.13 * noiseR(q * 0.33 + seed) + 0.030 * noiseR(q * 1.3 + seed) + 0.008 * noiseR(q * 5.0);
    float f = y / spacing;
    float i = round(f);
    float n = noiseR(float2(q.x * 0.45 + i * 0.29 + seed, i * 0.171));
    float width = 0.0060 * smoothstep(-0.03, 0.22, n);
    float d = abs(f - i) * spacing;
    return step(0.0002, width) * (1.0 - smoothstep(width * 0.4, width + px, d));
}

float3 section(float2 p, float stage, float px, float seed) {
    Grain g;
    g.kind = 0; g.q = 0.0; g.axis = 0.0; g.rnd = 0.0; g.rim = 0.0;
    mosaic(p, seed, g);
    float rank = 0.0;
    if (Rock == 0) {
        laths(p, 0.62, LathDensity * 0.80, seed + 13.0, g, rank);
        laths(p, 0.30, LathDensity * 0.62, seed + 27.0, g, rank);
    }

    float2 q = g.q;
    float  ang = g.axis + stage;       // slow vibration direction from the polariser
    float  biref = BIREF[g.kind];
    float  dark = 0.0;                 // lines that scatter light out of the image
    float3 absorb = 0.0;

    if (g.kind == OLIVINE) {
        biref *= 0.42 + 0.58 * g.rnd.y;
        float crack = max(fracture(q, 0.085, px, g.rnd.z), fracture(mul(turn(1.25), q), 0.125, px, g.rnd.w));
        dark = 0.95 * crack;
        absorb = float3(0.03, 0.01, 0.05);
    } else if (g.kind == AUGITE) {
        biref *= 0.30 + 0.70 * g.rnd.y;
        // Simple twin: half the crystal is turned about the composition plane
        if (g.rnd.w > 0.5 && q.x + 0.05 > 0.0) ang += 0.9;
        ang += 0.70;
        dark = ruling(q + 0.004 * noiseR(q * 2.0), 0.021, 0.0011, px);
        if (g.rnd.z > 0.45) dark = max(dark, 0.9 * ruling(mul(turn(1.52), q), 0.029, 0.0011, px));
        absorb = float3(0.10, 0.14, 0.24);
    } else if (g.kind == PLAGIOCLASE) {
        biref *= 0.55 + 0.45 * g.rnd.y;
        float twin = lamellae(q, 0.024 * TwinSpacing * (0.6 + 0.9 * g.rnd.z), g.rnd.x * 90.0);
        // A Carlsbad twin splits some laths down the middle as well
        float carl = (g.rnd.w > 0.6 && q.y > 0.0) ? 0.35 : 0.0;
        // Composition changes from core to rim, and the extinction angle follows it
        float zone = 0.30 * smoothstep(0.05, 0.0, g.rim);
        ang += twin * (0.24 + 0.30 * g.rnd.x) + carl + zone;
    } else if (g.kind == QUARTZ) {
        biref *= 0.35 + 0.65 * g.rnd.y;
        ang += 0.55 * noiseR(q * 0.35 + g.rnd.xy) + 0.10 * sin(q.x * 14.0);
    } else if (g.kind == MICROCLINE) {
        biref *= 0.75 + 0.25 * g.rnd.y;
        float2 u = q + 0.012 * float2(noiseR(q * 1.3), noiseR(q * 1.3 + 0.5));
        float s1 = sin(u.x * 260.0 / TwinSpacing) + 3.0 * noiseR(q * float2(1.6, 0.35) + g.rnd.xy);
        float s2 = sin(u.y * 230.0 / TwinSpacing) + 3.0 * noiseR(q * float2(0.35, 1.6) + g.rnd.zw);
        ang += 0.30 * (smoothstep(-0.6, 0.6, s1) + smoothstep(-0.6, 0.6, s2) - 1.0);
    } else if (g.kind == BIOTITE) {
        biref *= 0.55 + 0.45 * g.rnd.y;
        ang += 0.30 * noiseR(q * 3.0);
        dark = 0.8 * ruling(q, 0.013, 0.0009, px);
        // Pleochroic: it absorbs most when the cleavage lies along the polariser
        float along = cos(ang) * cos(ang);
        absorb = float3(0.35, 0.95, 2.3) * (0.35 + 1.3 * along);
    }

    // Grinding leaves the slide thinner toward one side, and grains meet on slanting
    // contacts, so colour runs down the sequence at every boundary
    float thick = Thickness * (1.0 + WedgeAmount * (0.8 * dot(p, float2(0.6, -0.5)) + 1.2 * noiseR(p * 0.05)));
    thick *= lerp(0.45, 1.0, smoothstep(0.0, g.kind == PLAGIOCLASE ? 0.006 : 0.015, g.rim));
    float gamma = max(biref * thick, 0.0);           // path difference in microns

    // General polariser-analyser equation; at 90 degrees it is sin^2(2a) sin^2(d/2)
    float chi = radians(AnalyserAngle);
    float cc  = cos(chi);
    float amp = sin(2.0 * ang) * sin(2.0 * (ang - chi));
    float3 inter = 0.0;
    [unroll] for (int k = 0; k < 4; ++k) {
        float4 s = sin(SP_PI * gamma * INV_LAMBDA[k]);
        s *= s;
        inter += float3(dot(s, TO_R[k]), dot(s, TO_G[k]), dot(s, TO_B[k]));
    }
    float3 light = max(cc * cc - amp * inter, 0.0);

    float luma = spLuma(light);
    light = max(lerp(luma.xxx, light, Vividness), 0.0);

    light *= exp(-absorb * thick / 30.0);
    if (g.kind == OPAQUE) light = 0.0;
    // Boundaries: a thin dark seam where the contact refracts light away
    float relief = (g.kind == OLIVINE || g.kind == AUGITE) ? 0.75 : 0.25;
    float seam = relief * (1.0 - smoothstep(0.0012, 0.0030 + px, g.rim));
    light *= 1.0 - ReliefAmount * max(dark * 0.85, seam);
    // Polishing pits
    float pit = smoothstep(0.30, 0.42, noiseR(p * 2.7 + 0.13)) * 0.35;
    return light * (1.0 - ReliefAmount * pit * relief);
}

float4 main(PS_INPUT input) : SV_TARGET {
    float2 res = max(videoResolution, 1.0);
    float2 scr = spAspectUV(input.uv, res);
    scr.y = -scr.y;

    float turned = radians(StageAngle + fmod(time * TurnSpeed, 360.0));
    float seed   = floor(SpecimenSeed) * 7.0;
    float zoom   = 0.80 / Magnification;
    float px     = zoom * 2.0 / res.y;
    // Frame the large crystal off-centre, on the axis the stage turns about
    float2 centre = (0.12 + 0.76 * spHash22(float2(0.0, 0.0) + seed + 9.0)) / 1.35;
    float2x2 view = Rotating == 0 ? turn(-turned) : float2x2(1.0, 0.0, 0.0, 1.0);

    float3 col = 0.0;
    int taps = EdgeSamples;
    [loop]
    for (int s = 0; s < taps; ++s) {
        float2 jit = frac(0.5 + s * float2(0.7548777, 0.5698403)) - 0.5;
        float2 p = mul(view, (scr + jit * 2.0 / res.y) * zoom) + centre;
        col += saturate(section(p, -turned, px, seed) * Exposure);
    }
    col /= max(float(taps), 1.0);
    col *= spSrgbToLinear(LampColour.rgb);
    // Substage condenser fall-off
    col *= 1.0 - 0.10 * dot(scr, scr);

    col = spLinearToSrgb(max(col, 0.0));
    col = spDither(col, input.pos.xy, 1.0 / 255.0);
    return float4(saturate(col), 1.0);
}
