/*{
    "SHADER_TYPE": "generative",
    "DESCRIPTION": "The classic demoscene plasma: plane and radial sinusoids summed into a scalar field that indexes a cyclic three-colour ramp. The coordinates are folded through a few rounds of sine warp first, which pulls the usual soft blobs into liquid marbled bands, and the field is then lit as a relief surface so the bands have edges and a sheen. Mid frequencies drive the speed, bass swells the scale and beats lift the brightness.",
    "INPUTS": [
        { "NAME": "ColourA",     "LABEL": "Colour A",     "TYPE": "color", "DEFAULT": [1.0, 0.16, 0.24, 1.0] },
        { "NAME": "ColourB",     "LABEL": "Colour B",     "TYPE": "color", "DEFAULT": [0.05, 0.16, 0.62,  1.0] },
        { "NAME": "ColourC",     "LABEL": "Colour C",     "TYPE": "color", "DEFAULT": [1.0, 0.68,  0.16,  1.0] },
        { "NAME": "Tint",        "LABEL": "Tint",         "TYPE": "color", "DEFAULT": [1.0, 1.0, 1.0, 1.0] },
        { "NAME": "Speed",       "LABEL": "Speed",        "TYPE": "float", "DEFAULT": 0.6,  "MIN": 0.0, "MAX": 4.0,  "STEP": 0.05 },
        { "NAME": "Scale",       "LABEL": "Scale",        "TYPE": "float", "DEFAULT": 3.0,  "MIN": 0.5, "MAX": 10.0, "STEP": 0.1  },
        { "NAME": "Contrast",    "LABEL": "Contrast",     "TYPE": "float", "DEFAULT": 1.4,  "MIN": 0.5, "MAX": 3.0,  "STEP": 0.05 },
        { "NAME": "Detail",      "LABEL": "Detail",       "TYPE": "float", "DEFAULT": 0.3,  "MIN": 0.0, "MAX": 1.0,  "STEP": 0.01 },
        { "NAME": "Exposure",    "LABEL": "Exposure",     "TYPE": "float", "DEFAULT": 1.0,  "MIN": 0.1, "MAX": 4.0,  "STEP": 0.05 },
        { "NAME": "VignetteAmt", "LABEL": "Vignette",     "TYPE": "float", "DEFAULT": 0.35, "MIN": 0.0, "MAX": 1.0,  "STEP": 0.01 },
        { "NAME": "AudioAmount", "LABEL": "Audio Amount", "TYPE": "float", "DEFAULT": 0.6,  "MIN": 0.0, "MAX": 1.0,  "STEP": 0.01 },
        { "NAME": "BassIn",      "LABEL": "Bass",         "TYPE": "audio", "BAND": "bass" },
        { "NAME": "MidIn",       "LABEL": "Mid",          "TYPE": "audio", "BAND": "mid"  },
        { "NAME": "BeatIn",      "LABEL": "Beat",         "TYPE": "audio", "BAND": "beat" },
        { "NAME": "WarpAmt",     "LABEL": "Liquid Warp",  "TYPE": "float", "DEFAULT": 0.65, "MIN": 0.0, "MAX": 1.0,  "STEP": 0.01 },
        { "NAME": "BandShade",   "LABEL": "Band Shading", "TYPE": "float", "DEFAULT": 0.85,  "MIN": 0.0, "MAX": 1.0,  "STEP": 0.01 },
        { "NAME": "ReliefAmt",   "LABEL": "Relief",       "TYPE": "float", "DEFAULT": 0.6,  "MIN": 0.0, "MAX": 1.0,  "STEP": 0.01 },
        { "NAME": "LightAngle",  "LABEL": "Light Angle",  "TYPE": "float", "DEFAULT": 125.0,"MIN": 0.0, "MAX": 360.0,"STEP": 1.0 },
        { "NAME": "CycleSpeed",  "LABEL": "Colour Cycle", "TYPE": "float", "DEFAULT": 0.04, "MIN": 0.0, "MAX": 1.0,  "STEP": 0.01 }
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

// Cyclic three-stop ramp in linear light, eased so the stops join without a kink.
float3 rampCyclic(float s, float3 a, float3 b, float3 c) {
    float  seg = frac(s) * 3.0;
    float  f   = smoothstep(0.0, 1.0, frac(seg));
    float3 c0  = (seg < 1.0) ? a : (seg < 2.0) ? b : c;
    float3 c1  = (seg < 1.0) ? b : (seg < 2.0) ? c : a;
    return lerp(c0, c1, f);
}

// The plasma field, in units of colour-ramp cycles.
float plasmaField(float2 p, float t) {
    // Sine warp, each round a little finer and weaker than the last. Its Jacobian stays
    // close to 1, so the bands fold without tearing.
    float2 q = p;
    float  f = 1.0;
    [unroll]
    for (int i = 0; i < 4; i++) {
        float fi = float(i);
        q += WarpAmt * 0.95 / f * sin(q.yx * f * 1.15 + float2(t * 0.5 + fi * 1.7, t * 0.37 - fi * 2.3));
        f *= 1.45;
    }

    float v = sin(q.x + t) + sin(q.y + t * 0.7) + sin((q.x + q.y) * 0.7 + t * 0.5);
    v += sin(length(q) * 2.0 - t * 0.9);
    v += Detail * (sin(q.x * 2.9 - t * 1.3) + sin(q.y * 3.3 + t * 1.1) + sin((q.x - q.y) * 2.6 + t * 0.8)) * 0.6;
    return v * 0.25 * Contrast;
}

float4 main(PS_INPUT input) : SV_TARGET {
    float aBass = BassIn * AudioAmount;
    float aMid  = MidIn  * AudioAmount;
    float aBeat = BeatIn * AudioAmount;

    // Audio enters as a phase offset and a zoom. Scaling the clock itself would make the
    // whole field jump by an amount that grows with elapsed time.
    float  t     = time * Speed + aMid * 2.0;
    float  scale = Scale * (1.0 - aBass * 0.35);
    float2 p     = spAspectUV(input.uv, videoResolution) * 0.5 * scale;

    // Central difference two pixels wide, for the relief normal.
    float  px = scale / max(videoResolution.y, 1.0);
    float  v  = plasmaField(p, t);
    float2 g  = float2(plasmaField(p + float2(px, 0.0), t) - plasmaField(p - float2(px, 0.0), t),
                       plasmaField(p + float2(0.0, px), t) - plasmaField(p - float2(0.0, px), t)) / (2.0 * px);

    float  s    = v + time * CycleSpeed;
    float3 col  = rampCyclic(s, spSrgbToLinear(ColourA.rgb),
                                spSrgbToLinear(ColourB.rgb),
                                spSrgbToLinear(ColourC.rgb));

    // Three shades per cycle, one per colour stop, falling to a dark seam between them.
    // Band-limited, so a tight fold settles to its average instead of shimmering.
    float foot  = length(g) * px * SP_TAU * 3.0;
    float ridge = 0.5 + 0.5 * spBandLimitedCos(s * SP_TAU * 3.0, foot);
    col *= lerp(1.0, 0.10 + 1.15 * ridge * ridge, BandShade);

    // Relief: the ridges stand up from the seams and catch a raking light.
    float  slope = -sin(s * SP_TAU * 3.0) * exp(-foot * foot * 0.1);
    float3 n     = normalize(float3(-g * slope * ReliefAmt * 0.9, 1.0));
    float  la    = radians(LightAngle);
    float3 l     = normalize(float3(cos(la), -sin(la), 0.75));
    float3 h     = normalize(l + float3(0.0, 0.0, 1.0));
    float  diff  = saturate(dot(n, l)) / l.z;
    float  spec  = pow(saturate(dot(n, h)), 60.0);
    float  flat0 = pow(h.z, 60.0);
    col *= lerp(1.0, 0.25 + 0.75 * diff, ReliefAmt);
    col += max(spec - flat0, 0.0) * ReliefAmt * 0.55 * lerp(1.0.xxx, col * 2.0, 0.4);

    col *= spSrgbToLinear(Tint.rgb) * (1.0 + aBeat * 0.6) * Exposure * 1.25;
    col *= spVignette(input.uv, VignetteAmt, 0.8);

    col = spLinearToSrgb(spTonemapACES(col));
    col = spDither(col, input.pos.xy, 1.0 / 255.0);
    return float4(saturate(col), 1.0);
}
