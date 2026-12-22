/*{
  "SHADER_TYPE": "video",
  "DESCRIPTION": "Threshold-based pixel sorting. Along each row or column, every unbroken run of pixels whose key falls inside the threshold band is found, and its pixels are laid back down in order from dark to light, so in-band material pours into smooth streaks while everything outside the band stays sharp. Run length varies from row to row, which frays the ends of the streaks. Order is rebuilt from a fixed number of samples per run, so very long runs lose their finest detail.",
  "INPUTS": [
    { "NAME": "SortAxis",     "TYPE": "long",  "VALUES": [0,1], "LABELS": ["Horizontal","Vertical"], "DEFAULT": 0, "LABEL": "Axis" },
    { "NAME": "ThresholdLow", "TYPE": "float", "MIN": 0.0, "MAX": 1.0, "DEFAULT": 0.25, "STEP": 0.01, "LABEL": "Threshold Low" },
    { "NAME": "ThresholdHigh","TYPE": "float", "MIN": 0.0, "MAX": 1.0, "DEFAULT": 0.85, "STEP": 0.01, "LABEL": "Threshold High" },
    { "NAME": "Softness",     "TYPE": "float", "MIN": 0.0, "MAX": 0.3, "DEFAULT": 0.02, "STEP": 0.005, "LABEL": "Edge Softness" },
    { "NAME": "MaxRunLen",    "TYPE": "float", "MIN": 0.01,"MAX": 0.8, "DEFAULT": 0.3,  "STEP": 0.01, "LABEL": "Max Run Length" },
    { "NAME": "SortDirection","TYPE": "long",  "VALUES": [0,1], "LABELS": ["Forward","Backward"], "DEFAULT": 0, "LABEL": "Direction" },
    { "NAME": "SortKey",      "TYPE": "long",  "VALUES": [0,1,2], "LABELS": ["Brightness","Saturation","Hue"], "DEFAULT": 0, "LABEL": "Sort Key" },
    { "NAME": "Fray",         "TYPE": "float", "MIN": 0.0, "MAX": 1.0, "DEFAULT": 0.55, "STEP": 0.01, "LABEL": "Fray" },
    { "NAME": "StrandPx",     "TYPE": "float", "MIN": 1.0, "MAX": 32.0,"DEFAULT": 2.0,  "STEP": 1.0,  "LABEL": "Strand Width (px)" },
    { "NAME": "DriftSpeed",   "TYPE": "float", "MIN": 0.0, "MAX": 2.0, "DEFAULT": 0.15, "STEP": 0.01, "LABEL": "Drift Speed" },
    { "NAME": "MixAmt",       "TYPE": "float", "MIN": 0.0, "MAX": 1.0, "DEFAULT": 1.0,  "STEP": 0.01, "LABEL": "Mix" }
  ]
}*/

// Each strand of the sort axis is divided into segments, which cap the run length. Inside
// its segment a pixel finds the ends of its own in-band run, samples that run at fixed
// positions, and takes the colour whose rank matches the pixel's position in the run.
// Everything a run's pixels compute before that last step is identical, which is what
// makes them agree on one ordering without any shared state.
//
// The threshold test runs on Rec.601 luma of the encoded signal, so the sliders read like
// levels on a histogram.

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

#define WALK_CELLS 32
#define RUN_TAPS 24

float bandKey(float3 c) { return dot(c, float3(0.299, 0.587, 0.114)); }

// Smooth band membership: 1 well inside the band, 0 well outside.
float bandWeight(float v) {
    float s = max(Softness, 1e-3);
    return smoothstep(ThresholdLow - s, ThresholdLow + s, v)
         * (1.0 - smoothstep(ThresholdHigh - s, ThresholdHigh + s, v));
}

float sortKey(float3 c) {
    if (SortKey == 0) return bandKey(c);
    float3 hsv = spRgb2hsv(c);
    return (SortKey == 1) ? hsv.y : hsv.x;
}

float3 fetchAt(float along, float across) {
    float2 p = (SortAxis == 0) ? float2(along, across) : float2(across, along);
    return videoTexture.SampleLevel(videoSampler, p, 0).rgb;
}

bool inBand(float along, float across) {
    return bandWeight(bandKey(fetchAt(along, across))) > 0.5;
}

float4 main(PS_INPUT input) : SV_TARGET {
    float2 uv  = input.uv;
    float2 res = max(videoResolution, 1.0);
    float4 src = videoTexture.SampleLevel(videoSampler, uv, 0);

    float w = bandWeight(bandKey(src.rgb)) * MixAmt;
    if (w <= 0.001) return src;

    float along    = (SortAxis == 0) ? uv.x : uv.y;
    float acrossPx = (SortAxis == 0) ? input.pos.y : input.pos.x;
    float acrossN  = (SortAxis == 0) ? res.y : res.x;

    // A strand is StrandPx pixels wide and samples the picture along one line, so its
    // pixels move together.
    float strand = floor(acrossPx / StrandPx);
    float across = (strand + 0.5) * StrandPx / acrossN;

    // Segment length per strand: a slow wander shared by neighbours plus a per-strand
    // hash, which is what frays the ends.
    float wander = noiseTexture.SampleLevel(noiseSampler,
                       float2(across * 2.7, time * DriftSpeed * 0.2), 0).r;
    float ragged = spHash12(float2(strand, 7.0));
    float segLen = MaxRunLen * (1.0 - Fray * (0.55 * (1.0 - wander) + 0.40 * ragged));
    float origin = (spHash12(float2(3.0, floor(across * 9.0))) + ragged * Fray * 0.25) * segLen;
    float segA   = floor((along + origin) / segLen) * segLen - origin;
    float segB   = min(segA + segLen, 1.0);
    segA         = max(segA, 0.0);

    // Walk outward to the ends of the run on a grid fixed to the segment, so every pixel
    // of the run stops at the same cells, then bisect to the pixel.
    float cellW = (segB - segA) / float(WALK_CELLS);
    float home  = clamp(floor((along - segA) / max(cellW, 1e-6)), 0.0, float(WALK_CELLS - 1));
    float runA  = segA;
    float runB  = segB;

    [loop]
    for (float i = home - 1.0; i >= 0.0; i -= 1.0) {
        float at = segA + (i + 0.5) * cellW;
        if (!inBand(at, across)) { runA = at; break; }
    }
    [loop]
    for (float k = home + 1.0; k < float(WALK_CELLS); k += 1.0) {
        float at = segA + (k + 0.5) * cellW;
        if (!inBand(at, across)) { runB = at; break; }
    }
    if (runA > segA) {
        float lo = runA, hi = min(runA + cellW, along);
        [loop] for (int a = 0; a < 4; a++) {
            float m = 0.5 * (lo + hi);
            if (inBand(m, across)) hi = m; else lo = m;
        }
        runA = hi;
    }
    if (runB < segB) {
        float hi = runB, lo = max(runB - cellW, along);
        [loop] for (int b = 0; b < 4; b++) {
            float m = 0.5 * (lo + hi);
            if (inBand(m, across)) lo = m; else hi = m;
        }
        runB = lo;
    }

    float  runLen = max(runB - runA, 1e-5);
    float3 tapCol[RUN_TAPS];
    float  tapKey[RUN_TAPS];
    float  keyLo = 1e9, keyHi = -1e9;
    [loop]
    for (int s = 0; s < RUN_TAPS; s++) {
        float3 c = fetchAt(runA + runLen * (float(s) + 0.5) / float(RUN_TAPS), across);
        float  q = sortKey(c);
        tapCol[s] = c;
        tapKey[s] = q;
        keyLo = min(keyLo, q);
        keyHi = max(keyHi, q);
    }

    // The key whose rank equals this pixel's place in the run, by bisection. The count is
    // softened by about one tap's spacing, so the ramp is continuous instead of a
    // staircase of RUN_TAPS steps.
    float rank = saturate((along - runA) / runLen);
    if (SortDirection == 1) rank = 1.0 - rank;
    float soft = max((keyHi - keyLo) * 1.5 / float(RUN_TAPS), 1e-4);
    float kA = keyLo - soft, kB = keyHi + soft;
    [loop]
    for (int step7 = 0; step7 < 8; step7++) {
        float mid   = 0.5 * (kA + kB);
        float below = 0.0;
        [loop]
        for (int n = 0; n < RUN_TAPS; n++) below += saturate((mid - tapKey[n]) / soft * 0.5 + 0.5);
        if (below < rank * float(RUN_TAPS)) kA = mid; else kB = mid;
    }
    float target = 0.5 * (kA + kB);

    // Average the taps near that key, in linear light.
    float3 sum  = 0.0;
    float  wSum = 0.0;
    [loop]
    for (int m = 0; m < RUN_TAPS; m++) {
        float d  = (tapKey[m] - target) / soft;
        float wt = exp(-min(d * d, 40.0)) + 1e-6;
        sum  += spSrgbToLinear(tapCol[m]) * wt;
        wSum += wt;
    }

    float3 lin = lerp(spSrgbToLinear(src.rgb), sum / wSum, w);
    float3 col = spDither(spLinearToSrgb(lin), input.pos.xy, 1.0 / 255.0);
    return float4(max(col, 0.0), src.a);
}
