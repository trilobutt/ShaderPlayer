/*{
  "SHADER_TYPE": "audio",
  "DESCRIPTION": "A mandala with the spectrum set into it. Frequency runs outward on a logarithmic scale from the axis of each sector and is mirrored about it, so every sector carries the whole range as a comb of bars standing on the main ring, repeated round the circle by the symmetry order. Interlaced rosettes frame a glowing core that bass swells, and treble lengthens the fine spokes beyond the rim. With no sound the bars breathe in slow waves, and Drive adds a steady pulse.",
  "INPUTS": [
    { "NAME": "SymmetryOrder", "TYPE": "long",
      "VALUES": [1,2,3,4,5,6,8,12], "LABELS": ["1","2","3","4","5","6","8","12"],
      "DEFAULT": 4, "LABEL": "Symmetry" },
    { "NAME": "InnerRadius",   "TYPE": "float", "MIN": 0.0, "MAX": 1.0,  "DEFAULT": 0.08, "STEP": 0.01, "LABEL": "Inner Radius" },
    { "NAME": "RotSpeed",      "TYPE": "float", "MIN": -2.0,"MAX": 2.0,  "DEFAULT": 0.2, "STEP": 0.01, "LABEL": "Rotation Speed" },
    { "NAME": "GlowWidth",     "TYPE": "float", "MIN": 0.5, "MAX": 8.0,  "DEFAULT": 3.0, "STEP": 0.1, "LABEL": "Glow Width" },
    { "NAME": "CoreColour",    "TYPE": "color",             "DEFAULT": [0.2, 0.5, 1.0, 1.0], "LABEL": "Core Colour" },
    { "NAME": "OuterColour",   "TYPE": "color",             "DEFAULT": [1.0, 0.25, 0.05, 1.0], "LABEL": "Outer Colour" },
    { "NAME": "CoreSize",      "TYPE": "float", "MIN": 0.0, "MAX": 2.0,  "DEFAULT": 0.35, "STEP": 0.01, "LABEL": "Core Size" },
    { "NAME": "RingRadius",    "TYPE": "float", "MIN": 0.1, "MAX": 1.5,  "DEFAULT": 0.42, "STEP": 0.01, "LABEL": "Ring Radius" },
    { "NAME": "SpokeAmt",      "TYPE": "float", "MIN": 0.0, "MAX": 2.0,  "DEFAULT": 0.7, "STEP": 0.01, "LABEL": "Spokes" },
    { "NAME": "SpokeCount",    "TYPE": "float", "MIN": 2.0, "MAX": 48.0, "DEFAULT": 14.0, "STEP": 1.0, "LABEL": "Spoke Count" },
    { "NAME": "PaletteShift",  "TYPE": "float", "MIN": 0.0, "MAX": 1.0,  "DEFAULT": 0.0, "STEP": 0.01, "LABEL": "Palette Shift" },
    { "NAME": "Exposure",      "TYPE": "float", "MIN": 0.1, "MAX": 4.0,  "DEFAULT": 1.0, "STEP": 0.05, "LABEL": "Exposure" },
    { "NAME": "VignetteAmt",   "TYPE": "float", "MIN": 0.0, "MAX": 1.0,  "DEFAULT": 0.25, "STEP": 0.01, "LABEL": "Vignette" },
    { "NAME": "AudioBassIn",   "TYPE": "audio", "BAND": "bass", "LABEL": "Bass" },
    { "NAME": "AudioHighIn",   "TYPE": "audio", "BAND": "high", "LABEL": "Treble" },
    { "NAME": "AccentColour",  "TYPE": "color",             "DEFAULT": [0.85, 0.12, 0.55, 1.0], "LABEL": "Accent Colour" },
    { "NAME": "BarCount",      "TYPE": "float", "MIN": 24.0,"MAX": 240.0,"DEFAULT": 120.0, "STEP": 4.0, "LABEL": "Bar Count" },
    { "NAME": "BarLength",     "TYPE": "float", "MIN": 0.0, "MAX": 1.0,  "DEFAULT": 0.42, "STEP": 0.01, "LABEL": "Bar Length" },
    { "NAME": "LaceAmt",       "TYPE": "float", "MIN": 0.0, "MAX": 2.0,  "DEFAULT": 1.0, "STEP": 0.05, "LABEL": "Rosettes" },
    { "NAME": "LineWidth",     "TYPE": "float", "MIN": 0.5, "MAX": 6.0,  "DEFAULT": 1.6, "STEP": 0.1, "LABEL": "Line Width (px)" },
    { "NAME": "Drive",         "TYPE": "float", "MIN": 0.0, "MAX": 1.0,  "DEFAULT": 0.0, "STEP": 0.01, "LABEL": "Drive" }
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

// Radii are in half frame heights: 1 touches the top and bottom edges.

float3 rampCyclic(float s, float3 a, float3 b, float3 c) {
    float  seg = frac(s) * 3.0;
    float  f   = frac(seg);
    float3 c0  = (seg < 1.0) ? a : (seg < 2.0) ? b : c;
    float3 c1  = (seg < 1.0) ? b : (seg < 2.0) ? c : a;
    return lerp(c0, c1, f);
}

// A lit line: filtered core of half-width w in an inverse-square halo of width g.
float neon(float d, float w, float g, float px) {
    float core = 1.0 - smoothstep(w - px, w + px, d);
    float h    = max(d - w, 0.0) / g;
    return core + 0.22 / (1.0 + h * h);
}

// Two sinusoidal strands woven over and under each other round the circle of radius R.
// Returns the lit edges of the strands.
float rosette(float r, float th, float R, float amp, float waves, float w, float g, float px) {
    float s, c;
    sincos(th * waves, s, c);
    float stretch = rsqrt(1.0 + pow(amp * waves * s / max(r, 0.02), 2.0));
    float d1 = abs(r - R - amp * c) * stretch;
    float d2 = abs(r - R + amp * c) * stretch;
    float half_ = w * 2.6;                              // ribbon half-width
    float e1 = neon(abs(d1 - half_), w * 0.5, g, px);
    float e2 = neon(abs(d2 - half_), w * 0.5, g, px);
    // The strands cross where cos is 0, and sin changes sign from one crossing to the
    // next, so it alternates which one is on top. The lower one is hidden under the upper.
    float over = s > 0.0 ? 1.0 : 0.0;
    float gap  = half_ + w * 1.2;
    float hide1 = smoothstep(gap - px, gap + px, d2);
    float hide2 = smoothstep(gap - px, gap + px, d1);
    return max(e1 * lerp(hide1, 1.0, over), e2 * lerp(1.0, hide2, over));
}

float4 main(PS_INPUT input) : SV_TARGET {
    float2 res = max(videoResolution, 1.0);
    float  px  = 2.0 / res.y;
    float  unit = 2.0 / 1080.0;
    float2 p   = (input.uv - 0.5) * float2(res.x / res.y, 1.0) * 2.0;
    float  r   = length(p);
    float  th  = atan2(p.y, p.x);

    float3 cCore = spSrgbToLinear(CoreColour.rgb);
    float3 cMid  = spSrgbToLinear(AccentColour.rgb);
    float3 cOut  = spSrgbToLinear(OuterColour.rgb);

    // Drive stands in for the music: a pulse twice a second that decays before the next.
    float kick  = exp(-frac(time * 2.0) * 5.0) * Drive;
    float bass  = saturate(AudioBassIn * 3.0 + kick * 0.7);
    float high  = saturate(AudioHighIn * 6.0 + Drive * 0.4 * exp(-frac(time * 4.0) * 6.0));

    float w = max(LineWidth * unit * 0.5, px * 0.5);
    float g = GlowWidth * unit * 2.2;
    float n = float(SymmetryOrder);
    float3 col = 0.0;

    // --- Core ---
    float coreR = CoreSize * 0.30 * (1.0 + 0.35 * bass);
    float petals = n * ceil(12.0 / n);
    float rot   = time * RotSpeed;
    float scal  = coreR * (0.90 + 0.10 * abs(cos((th - rot * 0.5) * petals * 0.5)));
    float inCore = coreR > 1e-3 ? r / max(scal, 1e-3) : 1e3;
    float disc  = 1.0 - smoothstep(1.0 - 2.0 * px / max(coreR, 0.01), 1.0, inCore);
    // Hot centre, shaded petals, bright rim.
    float petal = 0.55 + 0.45 * abs(cos((th - rot * 0.5) * petals * 0.5));
    float heart = exp(-inCore * inCore * 5.0);
    float rim   = smoothstep(0.80, 1.0, inCore);
    col += disc * (cCore * (0.35 * petal * inCore + rim * 0.9) + lerp(cCore, 1.0, 0.65) * heart * (1.6 + bass * 1.5));
    float halo  = max(r - coreR, 0.0) / (0.05 + coreR * 0.8);
    col += rampCyclic(PaletteShift, cCore, cMid, cOut) * (0.30 + 0.5 * bass) * GlowWidth / 3.0
         / (1.0 + halo * halo * 3.0) * step(1e-3, CoreSize) * (1.0 - disc);

    // --- Inner rosettes ---
    float r1 = coreR + 0.055 + InnerRadius;
    float k1 = n * max(round(24.0 / n), 1.0);
    float k2 = n * max(round(12.0 / n), 1.0);
    float lace1 = rosette(r, th - rot * 0.6, r1, 0.030 + 0.012 * bass, k1, w * 0.8, g * 0.6, px);
    float r2 = lerp(r1, RingRadius, 0.55);
    float lace2 = rosette(r, th + rot * 0.4, r2, max(abs(RingRadius - r1), 0.05) * 0.26, k2, w, g, px);
    col += rampCyclic(0.05 + PaletteShift, cCore, cMid, cOut) * lace1 * 0.75 * LaceAmt;
    col += rampCyclic(0.24 + PaletteShift, cCore, cMid, cOut) * lace2 * 0.85 * LaceAmt;

    // --- Spectrum comb on the main ring ---
    float  sector = SP_TAU / n;
    float  perHalf = max(round(BarCount / (2.0 * n)), 1.0);
    float  cell   = 0.5 * sector / perHalf;
    float  bth    = th - rot;
    float  turn   = bth / sector;
    float  fold   = abs(frac(turn) - 0.5) * sector;         // 0 on the sector's axis
    float  j0     = floor(fold / cell);
    float  base   = RingRadius + 0.030;
    float3 combC  = 0.0;
    [unroll]
    for (int o = -1; o <= 1; o++) {
        float j = j0 + float(o);
        // Off either end of the half-sector lies the mirror image, so reflect the index.
        float jr = (j < 0.0) ? -1.0 - j : (j > perHalf - 1.0) ? 2.0 * perHalf - 1.0 - j : j;
        float f  = (jr + 0.5) / perHalf;
        // 70 Hz to 14 kHz, each octave the same width.
        float x  = 0.003 * exp2(f * 7.6);
        float s  = 0.0;
        [unroll] for (int k = 0; k < 3; k++)
            s += spectrumTexture.SampleLevel(videoSampler, float2(x * (0.85 + 0.15 * float(k)), 0.5), 0).r / 3.0;
        // Music falls off with frequency: tilt it level again.
        float level = 1.0 - exp(-s * (3.0 + 22.0 * f));
        float idle  = 0.46 + 0.22 * sin(f * 9.0 - time * 1.1) + 0.11 * sin(f * 23.0 + time * 0.7)
                    + kick * 0.55 * exp(-f * 1.6);
        level = max(level, saturate(idle) * (1.0 - saturate(level * 0.8)));

        float ax   = fold - (j + 0.5) * cell;
        float len  = max(level * BarLength * 1.15, 0.004);
        float rad  = r * cos(ax);
        float lat  = abs(r * sin(ax));
        // Bars widen with radius so the gaps between them stay in proportion.
        float bw   = max(min(cell * 0.24 * clamp(rad, base, base + len), 0.012), px * 0.5);
        float over = max(max(base - rad, rad - base - len), 0.0);
        float d    = length(float2(lat, over));
        float v    = saturate((rad - base) / len);
        float lit  = neon(d, bw, g * 0.7, px);
        float3 c   = rampCyclic(0.33 + 0.33 * saturate((rad - base) / max(BarLength, 0.05)) + PaletteShift, cCore, cMid, cOut);
        combC += c * lit * (0.35 + 0.95 * v * v);

        // A bead rides above each bar, and a short echo of the bar points inward.
        float bead = neon(length(float2(lat, rad - base - len - 0.026)), bw * 1.1, g * 0.6, px);
        combC += c * bead * 0.9;
        float inn  = max(max(rad - RingRadius + 0.030, RingRadius - 0.030 - len * 0.16 - rad), 0.0);
        combC += rampCyclic(0.28 + PaletteShift, cCore, cMid, cOut) * neon(length(float2(lat, inn)), bw * 0.7, g * 0.4, px) * 0.45;
    }
    col += combC;

    // --- Rings ---
    float3 ringC = rampCyclic(0.38 + PaletteShift, cCore, cMid, cOut);
    col += ringC * (neon(abs(r - RingRadius - 0.012), w * 0.6, g * 0.6, px) + neon(abs(r - RingRadius + 0.012), w * 0.6, g * 0.6, px)) * 0.8;

    // --- Rim and spokes ---
    float rimR = base + BarLength * 1.02 + 0.05;
    float k3   = n * max(round(48.0 / n), 1.0);
    float rth  = frac((th + rot * 0.25) * k3 / SP_TAU) - 0.5;
    float3 rimC = rampCyclic(0.66 + PaletteShift, cCore, cMid, cOut);
    col += rimC * neon(abs(r - rimR), w * 0.6, g * 0.6, px) * 0.6;
    float2 rb = float2(r - rimR - 0.024, rth * SP_TAU / k3 * r);
    col += rimC * neon(length(rb), w * 1.7, g * 0.5, px) * 0.8;

    float spokes = round(SpokeCount) * n;
    float sp    = (th - rot * 0.15) * spokes / SP_TAU;
    float sid   = floor(sp);
    float scell = SP_TAU / spokes * r;                      // width of one spoke's share
    float sd    = abs(frac(sp) - 0.5) * scell;
    // Every other spoke is long, and treble throws them all further out.
    float longer = frac(sid * 0.5) > 0.25 ? 1.0 : 0.45;
    float from  = rimR + 0.05;
    float slen  = (0.30 + 0.55 * high) * longer + 0.12;
    float su    = saturate((r - from) / slen);
    float sw    = w * lerp(0.9, 0.25, su);
    // Where the spokes crowd closer than their own width, settle to their average.
    float dense = saturate((scell / px - 2.0) * 0.5);
    float sl    = lerp(saturate(2.0 * w / max(scell, 1e-4)), neon(sd, sw, g * 0.5, px), dense);
    float sm    = smoothstep(from - 0.04, from + 0.02, r) * exp(-3.2 * su) * (1.0 - smoothstep(0.85, 1.0, su));
    col += rimC * sl * sm * SpokeAmt * 1.4;

    // Broad shafts of light behind everything, one pair to a sector.
    float shaft = pow(0.5 + 0.5 * cos((th - rot) * n * 2.0), 6.0) * exp(-r * 1.5);
    float3 bg   = lerp(cCore, cMid, saturate(r)) * (0.020 + 0.06 * bass) * exp(-r * 0.9)
                + rampCyclic(0.2 + PaletteShift, cCore, cMid, cOut) * shaft * (0.05 + 0.15 * bass);
    col += bg;

    col *= Exposure * 1.25 * spVignette(input.uv, VignetteAmt, 0.85);
    col = spLinearToSrgb(spTonemapTanh(col));
    col = spDither(col, input.pos.xy, 1.0 / 255.0);
    return float4(saturate(col), 1.0);
}
