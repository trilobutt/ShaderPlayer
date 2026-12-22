/*{
  "SHADER_TYPE": "generative",
  "DESCRIPTION": "Animated Voronoi diagram whose seeds each orbit their own place in the frame, so cells swap neighbours and their shared walls slide. Every cell is lit as a domed tile with a bevel at its exact distance from the wall, faint growth rings that follow the outline, and a glowing seed. Fill hides the walls, Border shows them alone as lines of light, and Both sets the tiles in dark leading.",
  "INPUTS": [
    { "NAME": "CellCount",   "TYPE": "long",  "VALUES": [2,3,4,5,6,8,10,12,16,20,32,48,64], "LABELS": ["2","3","4","5","6","8","10","12","16","20","32","48","64"], "DEFAULT": 32, "LABEL": "Cell Count" },
    { "NAME": "BorderWidth", "TYPE": "float", "MIN": 0.0,  "MAX": 0.04, "DEFAULT": 0.006, "STEP": 0.001, "LABEL": "Border Width" },
    { "NAME": "MotionSpeed", "TYPE": "float", "MIN": 0.0,  "MAX": 2.0,  "DEFAULT": 0.4,  "STEP": 0.01, "LABEL": "Motion Speed" },
    { "NAME": "RenderMode",  "TYPE": "long",  "VALUES": [0,1,2], "LABELS": ["Fill","Border","Both"], "DEFAULT": 2, "LABEL": "Render Mode" },
    { "NAME": "BorderColour","TYPE": "color",                            "DEFAULT": [0,0,0,1],         "LABEL": "Border Colour" },
    { "NAME": "CellSoftness","TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "DEFAULT": 0.35, "STEP": 0.01, "LABEL": "Cell Softness" },
    { "NAME": "PaletteShift","TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "DEFAULT": 0.0,  "STEP": 0.01, "LABEL": "Palette Shift" },
    { "NAME": "SeedGlow",    "TYPE": "float", "MIN": 0.0,  "MAX": 3.0,  "DEFAULT": 0.6,  "STEP": 0.05, "LABEL": "Seed Glow" },
    { "NAME": "Exposure",    "TYPE": "float", "MIN": 0.1,  "MAX": 4.0,  "DEFAULT": 1.0,  "STEP": 0.05, "LABEL": "Exposure" },
    { "NAME": "VignetteAmt", "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "DEFAULT": 0.3,  "STEP": 0.01, "LABEL": "Vignette" },
    { "NAME": "AudioAmount", "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "DEFAULT": 0.6,  "STEP": 0.01, "LABEL": "Audio Amount" },
    { "NAME": "BassIn",      "TYPE": "audio", "BAND": "bass", "LABEL": "Bass" },
    { "NAME": "HighIn",      "TYPE": "audio", "BAND": "high", "LABEL": "Treble" },
    { "NAME": "BeatIn",      "TYPE": "audio", "BAND": "beat", "LABEL": "Beat" },
    { "NAME": "LightAngle",  "TYPE": "float", "MIN": 0.0,  "MAX": 360.0,"DEFAULT": 125.0,"STEP": 1.0,  "LABEL": "Light Angle" },
    { "NAME": "ReliefAmt",   "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "DEFAULT": 0.7,  "STEP": 0.01, "LABEL": "Relief" },
    { "NAME": "RingAmt",     "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "DEFAULT": 0.35, "STEP": 0.01, "LABEL": "Growth Rings" },
    { "NAME": "CellColourA", "TYPE": "color",             "DEFAULT": [0.90, 0.16, 0.14, 1.0], "LABEL": "Cell Colour A" },
    { "NAME": "CellColourB", "TYPE": "color",             "DEFAULT": [0.98, 0.70, 0.16, 1.0], "LABEL": "Cell Colour B" },
    { "NAME": "CellColourC", "TYPE": "color",             "DEFAULT": [0.04, 0.28, 0.52, 1.0], "LABEL": "Cell Colour C" }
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

float hashf(uint n) {
    n = (n ^ (n >> 16u)) * 0x45d9f3bu;
    n = (n ^ (n >> 16u)) * 0x45d9f3bu;
    n = n ^ (n >> 16u);
    return float(n & 0xffffffu) / 16777215.0;
}

// Seed i's position in the plane whose y runs 0..1. Homes follow a low-discrepancy
// sequence over a slightly oversized frame, so any count fills the picture evenly.
float2 seedPos(int i, float aspect, float reach) {
    float  fi    = float(i);
    float2 home  = frac(float2(0.7548777, 0.5698403) * (fi + 1.0) + float2(0.13, 0.42));
    home = (home * 1.16 - 0.08) * float2(aspect, 1.0);
    uint   u     = uint(i);
    float  orbit = reach * (0.45 + 0.75 * hashf(u * 7u + 1u));
    float  phase = hashf(u * 3u + 2u) * SP_TAU;
    float  rate  = MotionSpeed * (0.4 + hashf(u * 5u + 3u) * 0.8);
    return home + orbit * float2(cos(time * rate + phase), sin(time * rate * 0.73 + phase * 1.3));
}

// Cyclic three-stop ramp in linear light, eased so the stops join without a kink.
float3 cellRamp(float s) {
    float3 a = spSrgbToLinear(CellColourA.rgb);
    float3 b = spSrgbToLinear(CellColourB.rgb);
    float3 c = spSrgbToLinear(CellColourC.rgb);
    float  seg = frac(s) * 3.0;
    float  f   = smoothstep(0.0, 1.0, frac(seg));
    float3 c0  = (seg < 1.0) ? a : (seg < 2.0) ? b : c;
    float3 c1  = (seg < 1.0) ? b : (seg < 2.0) ? c : a;
    return lerp(c0, c1, f);
}

float4 main(PS_INPUT input) : SV_TARGET {
    float  aspect = videoResolution.x / max(videoResolution.y, 1.0);
    float  px     = 1.0 / max(videoResolution.y, 1.0);
    float2 p      = float2(input.uv.x * aspect, input.uv.y);

    // Bass swings the seeds out along wider orbits, treble thickens the walls, beats light
    // the seeds.
    float aBass = BassIn * AudioAmount;
    float aHigh = HighIn * AudioAmount;
    float aBeat = BeatIn * AudioAmount;

    // Mean cell spacing: every other length in the picture is stated against it.
    float spacing = sqrt(aspect / float(CellCount));
    float reach   = spacing * 0.42 * (1.0 + aBass * 1.6);

    float2 seeds[64];
    float  best = 1e9;
    int    near = 0;
    [loop]
    for (int i = 0; i < CellCount; ++i) {
        seeds[i] = seedPos(i, aspect, reach);
        float2 dv = p - seeds[i];
        float  d2 = dot(dv, dv);
        if (d2 < best) { best = d2; near = i; }
    }
    float2 home = seeds[near];

    // Distance to the cell wall. The hard minimum over the bisectors is exact and draws
    // the wall; an exponential soft minimum over the same bisectors rounds the corners of
    // the dome and hands over its gradient for free.
    float  k      = 1.0 / (spacing * lerp(0.035, 0.12, CellSoftness));
    float  wall   = 1e9;
    float  sumW   = 0.0;
    float2 sumN   = 0.0;
    [loop]
    for (int j = 0; j < CellCount; ++j) {
        if (j == near) continue;
        float2 ab = seeds[j] - home;
        float2 n2 = ab * rsqrt(max(dot(ab, ab), 1e-8));
        float  d  = dot(0.5 * (seeds[j] + home) - p, n2);
        float  w  = exp(-min(d * k, 60.0));
        wall  = min(wall, d);
        sumW += w;
        sumN += n2 * w;
    }
    float  dome  = -log(max(sumW, 1e-26)) / k;
    float2 toWall = sumN / max(sumW, 1e-26);

    float  halfW = BorderWidth * 0.5 * (1.0 + aHigh * 3.0);
    float  inner = max(dome - halfW, 0.0);

    // Neighbouring cells take related colours: the ramp position follows the seed's place
    // in the frame, and a hash moves it enough to keep neighbours apart.
    uint   id   = uint(near);
    float  tone = home.x / aspect * 0.55 + home.y * 0.35 + (hashf(id * 13u + 5u) - 0.5) * 0.6 + PaletteShift;
    float3 base = cellRamp(tone);
    float  val  = 0.55 + 0.75 * hashf(id * 11u + 9u);

    float3 col;
    if (RenderMode == 1) {
        // Walls as light in the cells' own colours, with Border Colour added on top.
        float  a2   = (halfW + px) * (halfW + px);
        float  lit  = a2 / (wall * wall + a2);
        float  core = 1.0 - smoothstep(halfW, halfW + px, wall);
        col = base * 0.02 + (base + spSrgbToLinear(BorderColour.rgb)) * (core * 1.4 + lit * 0.9);
    } else {
        // Bevel: steep at the wall, flattening over a distance set by Cell Softness.
        float bevel  = spacing * lerp(0.05, 0.30, CellSoftness);
        float rise   = exp(-inner / bevel);
        float3 n     = normalize(float3(toWall * rise * ReliefAmt * 1.5, 1.0));

        float  la   = radians(LightAngle);
        float3 l    = normalize(float3(cos(la), -sin(la), 0.8));
        float3 h    = normalize(l + float3(0.0, 0.0, 1.0));
        float  diff = saturate(dot(n, l));
        float  spec = pow(saturate(dot(n, h)), 80.0);

        // Growth rings follow the outline, as in an agate or a fish's ear stone.
        float ringF = SP_TAU / (spacing * 0.055);
        float ring  = spBandLimitedCos(inner * ringF, px * ringF);
        ring *= smoothstep(0.0, spacing * 0.03, inner);

        float3 body = base * val * (0.18 + 0.95 * diff);
        body *= 1.0 - RingAmt * 0.35 * (0.5 + 0.5 * ring);
        // Colour gathers toward the middle, as light does in a thick piece of glass.
        body *= 0.55 + 0.75 * (1.0 - rise);
        body += spec * ReliefAmt * 0.6;
        col = body;

        if (RenderMode == 2) {
            float lead = 1.0 - smoothstep(halfW - px * 0.5, halfW + px * 0.5, wall);
            col = lerp(col, spSrgbToLinear(BorderColour.rgb), lead);
        } else {
            // With no wall drawn, one pixel of shade antialiases the change of cell.
            col *= lerp(0.6, 1.0, smoothstep(0.0, px * 1.5, wall));
        }
    }

    // The seed: a small hot core with an inverse-square falloff that dies before the wall.
    float r2   = best / (spacing * spacing);
    float glow = SeedGlow * (0.0016 / (r2 + 0.0009)) * saturate(1.0 - r2 * 5.0) * (1.0 + aBeat * 2.5);
    col += lerp(base, 1.0.xxx, 0.35) * glow;

    col *= Exposure * 1.3 * spVignette(input.uv, VignetteAmt, 0.8);
    col = spLinearToSrgb(spTonemapTanh(col));
    col = spDither(col, input.pos.xy, 1.0 / 255.0);
    return float4(saturate(col), 1.0);
}
