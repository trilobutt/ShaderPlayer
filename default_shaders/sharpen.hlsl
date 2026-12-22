/*{
    "SHADER_TYPE": "video",
    "DESCRIPTION": "Unsharp mask: a Gaussian blur is subtracted from the image and the high-pass residual added back, with the difference taken in linear light. Radius picks what size of structure is sharpened, and Threshold leaves local contrast below it alone so film grain and sensor noise are not amplified along with the detail. Overshoot is eased into the room left before black and white, so an edge gains contrast without a clipped halo, and Halo Limit sets how hard that is held.",
    "INPUTS": [
        {"NAME": "Strength", "LABEL": "Strength", "TYPE": "float",
         "MIN": 0.0, "MAX": 3.0, "DEFAULT": 1.0, "STEP": 0.01},
        {"NAME": "Radius",   "LABEL": "Radius",   "TYPE": "float",
         "MIN": 0.5, "MAX": 4.0, "DEFAULT": 1.0, "STEP": 0.05},
        {"NAME": "Threshold","LABEL": "Threshold","TYPE": "float",
         "MIN": 0.0, "MAX": 0.2, "DEFAULT": 0.01, "STEP": 0.001},
        {"NAME": "HaloLimit","LABEL": "Halo Limit","TYPE": "float",
         "MIN": 0.0, "MAX": 1.0, "DEFAULT": 0.6, "STEP": 0.01},
        {"NAME": "LumaOnly", "LABEL": "Luma Only", "TYPE": "bool", "DEFAULT": true},
        {"NAME": "ShowMask", "LABEL": "Show Detail Mask", "TYPE": "bool", "DEFAULT": false},
        {"NAME": "MixAmt",   "LABEL": "Mix",      "TYPE": "float",
         "MIN": 0.0, "MAX": 1.0, "DEFAULT": 1.0, "STEP": 0.01}
    ]
}*/

// Unsharp mask in linear light. Differencing encoded values weights a shadow edge far more
// heavily than an identical highlight edge, which eats the shadows and leaves the sky soft.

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

float3 fetchLin(float2 uv) {
    return spSrgbToLinear(videoTexture.SampleLevel(videoSampler, uv, 0).rgb);
}

float4 main(PS_INPUT input) : SV_TARGET {
    float2 uv  = input.uv;
    float4 src = videoTexture.SampleLevel(videoSampler, uv, 0);
    float3 c   = spSrgbToLinear(src.rgb);

    // Gaussian over two rings of eight. Two rings hold up at the widest radius, where a
    // single 3x3 kernel leaves gaps between its taps and rings on fine texture.
    float2 texel = Radius / max(videoResolution, 1.0);
    float3 ringA = 0.0;
    float3 ringB = 0.0;
    [unroll]
    for (int i = 0; i < 8; i++) {
        float a = SP_TAU * float(i) / 8.0;
        ringA += fetchLin(uv + float2(cos(a), sin(a)) * texel);
        a += SP_PI / 8.0;
        ringB += fetchLin(uv + float2(cos(a), sin(a)) * texel * 2.0);
    }
    // Ring weights are exp(-r^2 / 2) at r = 0, 1, 2 with each ring's share of the area.
    float3 blur = (c + ringA * 0.6065 + ringB * 0.2100) / (1.0 + 8.0 * (0.6065 + 0.2100));

    float3 high = c - blur;

    // Luma Only keeps saturated edges from gaining coloured fringes.
    if (LumaOnly) high = spLuma(high).xxx;

    // The gate is a ramp from Threshold to twice Threshold. A hard cut breaks the
    // sharpening into islands wherever contrast crosses it.
    float mag  = abs(spLuma(high));
    float gate = smoothstep(Threshold, Threshold * 2.0 + 1e-4, mag);

    float3 delta = high * Strength * 2.0 * gate;

    // Each side of the overshoot is eased against the room left before white or black.
    // With nothing added this is the identity, so flat areas and Strength 0 are untouched.
    float3 room  = max((delta > 0.0) ? 1.0 - c : c, 0.0);
    float3 eased = delta * room / (room + abs(delta) + 1e-5);
    delta = lerp(delta, eased, HaloLimit);

    float3 col = spLinearToSrgb(max(c + delta * MixAmt, 0.0));
    if (ShowMask) col = saturate(0.5 + spLinearToSrgb(abs(delta)) * sign(delta) * 0.5);
    col = spDither(col, input.pos.xy, 1.0 / 255.0);

    return float4(max(col, 0.0), src.a);
}
