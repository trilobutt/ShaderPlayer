/*{
  "SHADER_TYPE": "audio",
  "DESCRIPTION": "A cliff of sedimentary rock scrolling slowly upward. The beds vary in thickness and in kind: cross-bedded sandstone, jointed limestone with shells, laminated shale, mudstone, pebble conglomerate, and thin coal, each weathered to its own depth under a raking light. Bass tightens the folds, mid frequencies pick out the laminae, treble glints on mica, and a beat past the fault threshold slips the blocks along their faults.",
  "INPUTS": [
    { "NAME": "ScrollSpeed",  "TYPE": "float", "MIN": 0.0, "MAX": 1.0, "STEP": 0.01, "DEFAULT": 0.05, "LABEL": "Scroll Speed" },
    { "NAME": "FoldStrength", "TYPE": "float", "MIN": 0.0, "MAX": 0.3, "STEP": 0.005, "DEFAULT": 0.08, "LABEL": "Fold Strength" },
    { "NAME": "FaultThresh",  "TYPE": "float", "MIN": 0.0, "MAX": 1.0, "STEP": 0.01, "DEFAULT": 0.55, "LABEL": "Fault Threshold" },
    { "NAME": "ColourSat",    "TYPE": "float", "MIN": 0.0, "MAX": 2.0, "STEP": 0.01, "DEFAULT": 1.0,  "LABEL": "Colour Saturation" },
    { "NAME": "BedSoftness",  "TYPE": "float", "MIN": 0.0, "MAX": 1.0, "STEP": 0.01, "DEFAULT": 0.5,  "LABEL": "Bed Softness" },
    { "NAME": "SeamWidth",    "TYPE": "float", "MIN": 0.0, "MAX": 1.0, "STEP": 0.01, "DEFAULT": 0.35, "LABEL": "Seam Width" },
    { "NAME": "MicaAmt",      "TYPE": "float", "MIN": 0.0, "MAX": 2.0, "STEP": 0.01, "DEFAULT": 0.6,  "LABEL": "Mica Glint" },
    { "NAME": "Exposure",     "TYPE": "float", "MIN": 0.1, "MAX": 4.0, "STEP": 0.05, "DEFAULT": 1.0,  "LABEL": "Exposure" },
    { "NAME": "BaseTint",     "TYPE": "color", "DEFAULT": [1.0, 0.97, 0.92, 1.0], "LABEL": "Base Tint" },
    { "NAME": "VignetteAmt",  "TYPE": "float", "MIN": 0.0, "MAX": 1.0, "STEP": 0.01, "DEFAULT": 0.3,  "LABEL": "Vignette" },
    { "NAME": "BassBand",     "TYPE": "audio", "BAND": "bass",  "LABEL": "Bass" },
    { "NAME": "MidBand",      "TYPE": "audio", "BAND": "mid",   "LABEL": "Mid" },
    { "NAME": "HighBand",     "TYPE": "audio", "BAND": "high",  "LABEL": "Treble" },
    { "NAME": "BeatIn",       "TYPE": "audio", "BAND": "beat",  "LABEL": "Beat" },
    { "NAME": "Drive",        "TYPE": "float", "MIN": 0.0, "MAX": 1.0, "STEP": 0.01, "DEFAULT": 0.0,  "LABEL": "Drive" },
    { "NAME": "ViewScale",    "TYPE": "float", "MIN": 0.3, "MAX": 4.0, "STEP": 0.01, "DEFAULT": 1.0,  "LABEL": "Scale" },
    { "NAME": "FaultThrow",   "TYPE": "float", "MIN": 0.0, "MAX": 0.5, "STEP": 0.01, "DEFAULT": 0.12, "LABEL": "Fault Throw" },
    { "NAME": "SandColour",   "TYPE": "color", "DEFAULT": [0.74, 0.50, 0.36, 1.0], "LABEL": "Sandstone" },
    { "NAME": "LimeColour",   "TYPE": "color", "DEFAULT": [0.78, 0.72, 0.60, 1.0], "LABEL": "Limestone" },
    { "NAME": "ShaleColour",  "TYPE": "color", "DEFAULT": [0.40, 0.42, 0.42, 1.0], "LABEL": "Shale" },
    { "NAME": "DipAngle",     "TYPE": "float", "MIN": -60.0, "MAX": 60.0, "STEP": 1.0, "DEFAULT": 6.0, "LABEL": "Dip Angle" },
    { "NAME": "LightAngle",   "TYPE": "float", "MIN": 0.0, "MAX": 360.0, "STEP": 1.0, "DEFAULT": 125.0, "LABEL": "Light Angle" },
    { "NAME": "Relief",       "TYPE": "float", "MIN": 0.0, "MAX": 2.0, "STEP": 0.01, "DEFAULT": 1.0,  "LABEL": "Relief" },
    { "NAME": "JointAmt",     "TYPE": "float", "MIN": 0.0, "MAX": 1.0, "STEP": 0.01, "DEFAULT": 0.6,  "LABEL": "Jointing" }
  ]
}*/

// Every bed, block, and grain is keyed to rock coordinates, so the whole face moves
// rigidly as it scrolls. Audio changes fold amplitude, fault throw, and light, never the
// scrolling coordinate: a level multiplied into a depth that grows with time would throw
// the beds further on every change the longer the shader ran.
//
// Depth jumps at each fault, so footprints come from the projection and the fold slope
// and never from fwidth.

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

static const float kBedsPerHeight = 6.0;

// Audio levels, set once in main and read by rockAt.
static float gBass, gMid, gThrow;

float gradNoise(float2 p) {
    float2 i = floor(p), f = p - i;
    float2 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
    float2 a = spHash22(i) * 2.0 - 1.0;
    float2 b = spHash22(i + float2(1.0, 0.0)) * 2.0 - 1.0;
    float2 c = spHash22(i + float2(0.0, 1.0)) * 2.0 - 1.0;
    float2 d = spHash22(i + float2(1.0, 1.0)) * 2.0 - 1.0;
    return lerp(lerp(dot(a, f), dot(b, f - float2(1.0, 0.0)), u.x),
                lerp(dot(c, f - float2(0.0, 1.0)), dot(d, f - float2(1.0, 1.0)), u.x), u.y);
}

// Noise that fades to its mean as its cells approach the pixel size w.
float bandNoise(float2 p, float w) {
    return gradNoise(p) * saturate(1.6 - w * 2.0);
}

struct Rock {
    float  h;        // height of the weathered face
    float3 alb;      // linear albedo
    float  shade;    // shadow under an overhanging bed
    float  mica;     // how micaceous the bed is
    float  vein;     // calcite filling the fault plane
    float2 rc;       // position within the unfaulted strata
};

float bedJitter(float k) { return 0.78 * (spHash12(float2(k, 3.7)) - 0.5); }

// Boundary k between beds, in bed units, displaced so that thickness varies widely.
float bedEdge(float k, float x) {
    return k + bedJitter(k) + gradNoise(float2(x * 1.6, k * 7.31)) * 0.22
         + gradNoise(float2(x * 9.0, k * 5.17)) * 0.055 + gradNoise(float2(x * 41.0, k * 3.77)) * 0.022;
}

// Rock kinds: 0 sandstone, 1 limestone, 2 shale, 3 mudstone, 4 conglomerate, 5 coal.
// Decided from the nominal thickness, which is the same all along a bed.
int kindOf(float k) {
    float r = spHash12(float2(k, 11.3));
    int   kind = (r < 0.34) ? 0 : (r < 0.58) ? 1 : (r < 0.76) ? 2 : (r < 0.92) ? 3 : 4;
    // Coal is a thin seam, and conglomerate needs room for its pebbles.
    if (1.0 + bedJitter(k + 1.0) - bedJitter(k) < 0.70) kind = (r < 0.22) ? 5 : (r < 0.75) ? 2 : 3;
    return kind;
}

// How proud of the face each kind stands after weathering.
float resistance(int kind) {
    return (kind == 0) ? 0.86 : (kind == 1) ? 1.0 : (kind == 2) ? 0.42
         : (kind == 3) ? 0.22 : (kind == 4) ? 0.92 : 0.30;
}

float faultEdge(float k) { return k + 0.5 * (spHash12(float2(k, 41.0)) - 0.5); }

Rock rockAt(float2 P, float px) {
    Rock o;

    // Faults: steep parallel planes cutting the section into blocks, each block carried
    // up or down by its own share of the throw.
    float fc = (P.x + P.y * 0.42) * 0.95;
    float fk = floor(fc);
    fk -= (fc < faultEdge(fk)) ? 1.0 : 0.0;
    fk += (fc >= faultEdge(fk + 1.0)) ? 1.0 : 0.0;
    float dLo = (fc - faultEdge(fk)) / 1.03, dHi = (faultEdge(fk + 1.0) - fc) / 1.03;
    float own = spHash12(float2(fk, 57.0)) - 0.5;
    float nbr = spHash12(float2(fk + (dLo < dHi ? -1.0 : 1.0), 57.0)) - 0.5;
    float dF  = min(dLo, dHi);
    // Drag: beds bend toward the block they slid against.
    float slip = lerp(own, 0.5 * (own + nbr), 0.55 * exp(-dF * 16.0)) * 2.0 * gThrow;

    float amp   = FoldStrength * (0.55 + gBass * 3.0);
    float a1    = P.x * 2.3 + P.y * 0.5, a2 = P.x * 5.1 - P.y * 0.8 + 1.3;
    float dep   = P.y + slip + amp * (0.72 * sin(a1) + 0.28 * sin(a2));
    float slope = amp * (0.72 * 2.3 * cos(a1) + 0.28 * 5.1 * cos(a2));
    float w     = px * sqrt(1.0 + slope * slope);
    float x     = P.x;
    o.rc = float2(x, dep);

    float b = dep * kBedsPerHeight;
    float k = floor(b);
    k -= (b < bedEdge(k, x)) ? 1.0 : 0.0;
    k += (b >= bedEdge(k + 1.0, x)) ? 1.0 : 0.0;
    float top = bedEdge(k, x), base = bedEdge(k + 1.0, x);
    float thT = max(base - top, 0.02);
    int   kind = kindOf(k), above = kindOf(k - 1.0), below = kindOf(k + 1.0);
    float dTop = (b - top) / kBedsPerHeight, dBase = (base - b) / kBedsPerHeight;
    float up   = saturate((base - b) / thT);          // 0 at the base, 1 at the top
    float thk  = thT / kBedsPerHeight;
    float rnd  = spHash12(float2(k, 23.9));

    float n1 = bandNoise(o.rc * float2(5.0, 9.0),     w * 9.0);
    float n2 = bandNoise(o.rc * float2(19.0, 31.0),   w * 31.0);
    float n3 = bandNoise(o.rc * float2(83.0, 97.0),   w * 97.0);
    float n4 = bandNoise(o.rc * float2(260.0, 280.0), w * 280.0);

    float3 sand  = spSrgbToLinear(SandColour.rgb);
    float3 lime  = spSrgbToLinear(LimeColour.rgb);
    float3 shale = spSrgbToLinear(ShaleColour.rgb);

    // Fracturing: the face has broken along a network of small irregular facets.
    float2 fp = o.rc * float2(13.0, 17.0) + float2(n2, n3) * 0.35;
    float  f1 = bandNoise(fp, w * 17.0), f2 = bandNoise(fp * 2.3 + 11.0, w * 39.0);
    float  crack = saturate(1.0 - abs(f1) * 9.0) * saturate(0.6 + 2.0 * n1) + 0.6 * saturate(1.0 - abs(f2) * 8.0) * saturate(0.4 - 2.0 * n1);
    float  rough = n1 * 0.55 + f1 * 0.55 + n2 * 0.42 + f2 * 0.28 + n3 * 0.22 + n4 * 0.12 - crack * 0.13;
    float  grain = 1.0 + 0.55 * n3 + 0.45 * n4 - 0.22 * crack;
    float3 alb     = 0.0;
    float  h       = 0.0, jointed = 0.0;
    float  lamGain = 0.6 + gMid * 4.2;
    o.mica = 0.0;

    [branch] if (kind == 0) {
        // Cross-bedding: foresets that steepen upward and flatten into the base, nearly
        // all leaning down-current.
        float dir  = (rnd < 0.8) ? 1.0 : -1.0;
        float u    = x * dir + thk * 3.6 * sqrt(max(up, 0.0004)) + n1 * 0.02;
        float dudw = 1.0 + 1.8 / sqrt(max(up, 0.02));
        float lam  = spBandLimitedCos(u * 210.0, w * dudw * 210.0)
                   + 0.6 * spBandLimitedCos(u * 97.0 + n1 * 2.0, w * dudw * 97.0);
        float set  = gradNoise(float2(u * 9.0, k * 3.1));
        alb  = sand * lerp(float3(0.84, 0.70, 0.62), float3(1.10, 1.10, 1.08), rnd);
        alb *= 1.0 + 0.17 * lam * lamGain + 0.55 * set + 0.22 * n1;
        alb  = lerp(alb, sand * float3(1.5, 1.35, 1.15), saturate(gMid * lam * 0.9));
        h    = 0.085 * lam + rough * 0.7 + 0.35 * set;
        jointed = 0.55; o.mica = 0.8;
    } else if (kind == 1) {
        // Limestone: pale, massive, faintly nodular, with shells lying convex side up,
        // the way a current leaves them.
        float nod = bandNoise(o.rc * float2(14.0, 26.0) + k, w * 26.0);
        alb = lime * (0.92 + 0.22 * rnd + 0.22 * n1 + 0.20 * nod + 0.10 * n3);
        // Thin partings split the mass into courses.
        float cnt = floor(2.0 + 2.6 * rnd);
        float cou = up * cnt + n1 * 0.25 + rnd;
        float cd  = abs(frac(cou) - 0.5) / cnt * thk;
        float par = (1.0 - smoothstep(0.0012 - w * 0.5, 0.0030 + w, cd)) * saturate(0.45 + 2.5 * n1 + 1.5 * n2);
        alb *= 1.0 - 0.5 * par;
        h   = rough * 0.9 + 0.22 * nod - 0.30 * par;
        float2 sc  = float2(x * 11.0, dep * 17.0) + k * 5.7;
        float2 si  = floor(sc);
        float2 sr  = spHash22(si + 71.0);
        float  sz  = 0.09 + 0.22 * sr.y * sr.y;
        float2 sp  = (sc - si - 0.5 - (sr - 0.5) * 0.3) * float2(17.0 / 11.0, 1.0);
        float  sw  = w * 17.0;
        // A valve in section: thickest at the crown, thinning to its margins.
        float  arc = abs(length(sp * float2(0.85, 1.0)) - sz) - 0.050 * saturate(0.25 - sp.y / sz);
        float  sh  = (1.0 - smoothstep(-sw * 0.7, sw * 0.7, max(arc, sp.y - sz * 0.15)))
                   * step(0.93 - 0.30 * frac(rnd * 7.0), spHash12(si + 19.0)) * saturate(1.4 - sw * 6.0)
                   * step(0.06, up) * step(up, 0.94);
        alb = lerp(alb, lerp(lime * 1.35, shale * 0.8, step(0.5, sr.x)), sh * 0.75);
        h  += sh * 0.16;
        jointed = 1.0; o.mica = 0.1;
    } else if (kind == 2) {
        // Shale: splits into paper-thin laminae.
        float lam = bandNoise(float2(x * 2.2, dep * 190.0), w * 190.0)
                  + 0.8 * bandNoise(float2(x * 1.3 + 9.0, dep * 74.0), w * 74.0);
        alb  = shale * lerp(float3(0.72, 0.76, 0.84), float3(1.05, 0.98, 0.86), rnd);
        alb *= 1.0 + 0.55 * lam * lamGain + 0.2 * n1;
        alb  = lerp(alb, float3(0.62, 0.58, 0.50), saturate(gMid * 4.0 * lam));
        h    = 0.26 * lam + rough * 0.4;
        o.mica = 1.0;
    } else if (kind == 3) {
        // Mudstone: soft, dark, crumbling into hackly fragments.
        float hk = abs(bandNoise(o.rc * float2(24.0, 44.0), w * 44.0))
                 + 0.6 * abs(bandNoise(o.rc * float2(61.0, 88.0) + 3.0, w * 88.0));
        alb  = shale * lerp(float3(0.88, 0.50, 0.38), float3(0.46, 0.44, 0.46), rnd);
        alb *= 1.0 + 0.5 * n1 - 0.4 * hk;
        h    = -0.30 * hk + rough;
        o.mica = 0.25;
    } else if (kind == 4) {
        // Conglomerate: rounded pebbles in a sandy matrix.
        float2 gp = float2(x * 17.0, dep * 25.0) + n1 * 0.3;
        float2 gi = floor(gp);
        float  bd = 9.0;
        float2 bid = 0.0;
        [unroll] for (int yy = -1; yy <= 1; ++yy) {
            [unroll] for (int xx = -1; xx <= 1; ++xx) {
                float2 c = gi + float2(xx, yy);
                float2 r = c + 0.5 + (spHash22(c + 5.0) - 0.5) * 0.62 - gp;
                float  l = length(r) / (0.36 + 0.24 * spHash12(c + 31.0));
                if (l < bd) { bd = l; bid = c; }
            }
        }
        float  gw   = w * 50.0;
        float  peb  = 1.0 - smoothstep(0.90 - gw, 1.0 + gw, bd);
        float  gh   = spHash12(bid + 90.0);
        float3 pebC = lerp(sand * 0.75, lerp(lime, shale, step(0.62, gh)), step(0.35, gh))
                    * (0.7 + 0.6 * spHash12(bid + 13.0));
        alb = lerp(sand * (0.62 + 0.25 * n2 + 0.2 * n3), pebC * (1.0 + 0.2 * n3), peb);
        h   = rough + peb * 0.42 * sqrt(saturate(1.0 - bd * bd * 0.85));
        o.mica = 0.15;
    } else {
        // Coal: black, blocky, and glossy on its cleats.
        float cl = bandNoise(float2(x * 60.0, dep * 40.0), w * 60.0);
        alb = float3(0.018, 0.018, 0.022) * (1.0 + 1.4 * cl);
        h   = 0.22 * cl + rough * 0.5;
        o.mica = 0.5;
    }

    // Joints: near-vertical cracks that stop at the bed, each block between them
    // weathered a little differently.
    if (jointed * JointAmt > 0.001) {
        float ja  = jointed * JointAmt;
        float spc = 2.6 + 3.0 * rnd;
        float jc  = (x + gradNoise(float2(dep * 14.0, k * 5.0)) * 0.012 + (up - 0.5) * thk * 0.12) * spc + rnd * 9.0;
        float ji  = floor(jc);
        float jo  = 0.5 + 0.7 * (spHash12(float2(ji, k)) - 0.5);
        float jd  = abs(jc - ji - jo) / spc;
        float blk = spHash12(float2(ji + (jc - ji > jo ? 1.0 : 0.0), k + 0.5));
        float jw  = 0.0016 + 0.0022 * spHash12(float2(ji, k + 8.0));
        float cr  = (1.0 - smoothstep(jw - w * 0.6, jw + w * 1.2, jd)) * saturate(0.35 + jw / max(w, 1e-5)) * ja;
        h   += (blk - 0.5) * 0.20 * ja - 0.35 * exp(-jd * 90.0) * ja;
        alb *= (1.0 + (blk - 0.5) * 0.20 * ja) * (1.0 - 0.80 * cr);
    }

    // Weathered profile: each bed stands at its own height and rounds off at its edges.
    float rnE = lerp(0.004, 0.026, BedSoftness);
    float me  = resistance(kind), ua = resistance(above), da = resistance(below);
    float eT  = exp(-dTop / rnE), eB = exp(-dBase / rnE);
    o.h = me + 0.5 * ((ua - me) * eT + (da - me) * eB) + h * 0.34;
    alb *= grain;

    // Parting between beds, a dark line that never falls below a pixel.
    float sw2  = SeamWidth * 0.010 + 1e-5;
    float dE   = min(dTop, dBase);
    float seam = (1.0 - smoothstep(sw2 * 0.4 - w * 0.5, sw2 + w, dE)) * saturate(sw2 / w);
    alb *= 1.0 - 0.72 * seam;

    // A resistant bed above a weak one overhangs it and shades its top.
    float over = max(ua - me, 0.0);
    o.shade = 1.0 - saturate(over * 1.15 * Relief) * exp(-dTop / (0.012 + 0.030 * over));

    // The fault plane: crushed rock with a thin calcite vein in it.
    float open = saturate(gThrow * 14.0);
    float gou  = (1.0 - smoothstep(0.004, 0.011 + px, dF + n2 * 0.004)) * open;
    float vw   = 0.0016;
    o.vein = (1.0 - smoothstep(vw - px * 0.6, vw + px, dF + n2 * 0.006 + n1 * 0.003)) * open * saturate(vw * 2.0 / px + 0.25);
    alb  = lerp(alb, alb * 0.45 + sand * 0.10, gou * 0.8);
    o.vein *= saturate(0.55 + 3.0 * n1);
    alb  = lerp(alb, float3(0.62, 0.58, 0.51), o.vein * 0.8);
    o.h -= gou * 0.10;

    o.alb = max(alb, 0.004);
    return o;
}

float4 main(PS_INPUT input) : SV_TARGET {
    float2 uv = input.uv;
    float  ar = videoResolution.x / max(videoResolution.y, 1.0);
    float  px = 1.0 / (max(videoResolution.y, 1.0) * ViewScale);

    float phase = frac(time * 2.0);
    float kick  = exp(-5.0 * phase) * smoothstep(0.0, 0.05, phase);
    float aBass = saturate(BassBand + Drive * kick * 0.3);
    float aMid  = saturate(MidBand  + Drive * (0.08 + 0.05 * sin(time * 3.1)));
    float aHigh = saturate(HighBand + Drive * (0.08 + 0.06 * sin(time * 9.0)));
    float aBeat = saturate(BeatIn   + Drive * kick * 0.9);

    // The section, tilted by its regional dip and scrolled down through depth.
    float2 v = float2((uv.x - 0.5) * ar, uv.y - 0.5) / ViewScale;
    float  sn, cs;
    sincos(radians(DipAngle), sn, cs);
    float2 q = v + float2(0.0, time * ScrollSpeed);
    float2 P = float2(q.x * cs + q.y * sn, q.y * cs - q.x * sn);

    gBass = aBass;
    gMid  = aMid;
    float slipBeat = smoothstep(FaultThresh, FaultThresh + 0.2, aBeat) * aBeat;
    gThrow = FaultThrow * (0.6 + 0.7 * slipBeat);

    // Slope of the face, by differences a pixel and a half apart.
    float  e  = max(px * 1.5, 0.0009);
    Rock   r  = (Rock)0;
    float  hx = 0.0, hy = 0.0;
    // A loop, so the rock is compiled once.
    [loop] for (int i = 0; i < 3; ++i) {
        Rock s = rockAt(P + float2(i == 1 ? e : 0.0, i == 2 ? e : 0.0), px);
        if (i == 0)      r  = s;
        else if (i == 1) hx = s.h - r.h;
        else             hy = s.h - r.h;
    }
    float2 g  = float2(hx, hy) / e * 0.020 * Relief;
    // A bed edge is a cliff in the height field, and is held to a steep slope.
    g *= rsqrt(1.0 + dot(g, g) * 0.20);
    float3 n  = normalize(float3(-g, 1.0));
    n.xy = float2(n.x * cs - n.y * sn, n.y * cs + n.x * sn);    // back to the screen

    // Low sun from Light Angle, anticlockwise from the right, and a cool sky above.
    float  la  = radians(LightAngle);
    float3 L   = normalize(float3(cos(la), -sin(la), 0.62));
    float  dif = saturate(dot(n, L));
    float  sky = 0.5 - 0.5 * n.y;

    // Rain streaks and patina, long in the direction the water runs.
    float  stain  = gradNoise(float2(q.x * 26.0, q.y * 1.9)) * 0.6 + gradNoise(float2(q.x * 7.0 + 3.0, q.y * 0.8)) * 0.8;
    float  patina = gradNoise(q * float2(1.1, 0.9) + 4.7);
    float3 alb    = r.alb * (1.0 + 0.24 * stain + 0.35 * patina);

    float3 col = alb * (dif * r.shade * float3(1.42, 1.26, 1.04)
                      + (0.16 + 0.34 * sky) * lerp(r.shade, 1.0, 0.35) * float3(0.36, 0.44, 0.58));

    // A broad pool of sun travels slowly over the face.
    float2 sc  = v * ViewScale - float2(0.42 * sin(time * 0.11), 0.10 * cos(time * 0.13));
    col *= 0.62 + 0.62 * exp(-dot(sc, sc) * 1.7);

    // Mica: flakes a pixel or two across, each lit only while its own facet faces the
    // sun, so they come and go as time passes and multiply with treble.
    if (MicaAmt > 0.001) {
        float2 dens  = float2(230.0, 260.0);
        float2 mc    = r.rc * dens;
        float2 mi    = floor(mc);
        float2 mr    = spHash22(mi + 3.0);
        float2 md    = (mc - mi - 0.5 - (mr - 0.5) * 0.6) / dens;
        float  rad   = max(0.0009, px * 0.8);
        float  flake = exp(-dot(md, md) / (rad * rad));
        float  facet = pow(0.5 + 0.5 * cos(SP_TAU * (mr.x * 7.0 + time * (0.10 + 0.25 * mr.y))), 24.0);
        col += float3(1.0, 0.93, 0.80) * flake * facet * step(0.62, spHash12(mi + 47.0)) * r.mica
             * MicaAmt * (0.22 + aHigh * 6.0) * (0.25 + dif) * r.shade * saturate(0.0014 / px);
    }

    // Fresh calcite catches the light as the fault slips.
    col += float3(1.0, 0.86, 0.62) * r.vein * slipBeat * 1.4;

    col  = max(lerp(spLuma(col).xxx, col, ColourSat), 0.0);
    col *= spSrgbToLinear(BaseTint.rgb);
    col *= 1.0 + aBass * 0.5;
    col *= spVignette(uv, VignetteAmt, 0.75);
    col *= Exposure;

    col = spLinearToSrgb(spTonemapACES(col));
    col = spDither(col, input.pos.xy, 1.0 / 255.0);

    return float4(saturate(col), 1.0);
}
