/*{
    "SHADER_TYPE": "video",
    "DESCRIPTION": "Darkens or tints the frame toward its edges. Intensity is how far the corners are pushed toward the vignette colour, Softness the width of the falloff from a hard ring just inside the corners to a gradient starting at the centre, and Roundness runs from a shape that follows the frame to a circle in screen space, which is what a real lens gives and which leaves the left and right edges darker than the top and bottom. Centre moves the bright spot, and Highlight Hold lets bright sources burn through the falloff.",
    "INPUTS": [
        {"NAME": "Intensity",      "LABEL": "Intensity",   "TYPE": "float",
         "MIN": 0.0, "MAX": 1.0, "DEFAULT": 0.6, "STEP": 0.01},
        {"NAME": "Softness",       "LABEL": "Softness",    "TYPE": "float",
         "MIN": 0.0, "MAX": 1.0, "DEFAULT": 0.65, "STEP": 0.01},
        {"NAME": "Roundness",      "LABEL": "Roundness",   "TYPE": "float",
         "MIN": 0.0, "MAX": 1.0, "DEFAULT": 0.35, "STEP": 0.01},
        {"NAME": "VignetteColor",  "LABEL": "Colour",      "TYPE": "color",
         "DEFAULT": [0.0, 0.0, 0.0, 1.0]},
        {"NAME": "Centre",         "LABEL": "Centre",      "TYPE": "point2d",
         "MIN": 0.0, "MAX": 1.0, "DEFAULT": [0.5, 0.5]},
        {"NAME": "HighlightHold",  "LABEL": "Highlight Hold", "TYPE": "float",
         "MIN": 0.0, "MAX": 1.0, "DEFAULT": 0.25, "STEP": 0.01}
    ]
}*/

// Vignette, applied in linear light: a lerp toward black on encoded values darkens the
// midtones far faster than the highlights, which reads as muddy.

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

float4 main(PS_INPUT input) : SV_TARGET {
    float4 src = videoTexture.SampleLevel(videoSampler, input.uv, 0);

    float  ar    = videoResolution.x / max(videoResolution.y, 1.0);
    float2 shape = float2(lerp(1.0, ar, Roundness), 1.0);

    // Normalised so r is 1 at the farthest corner for any roundness, aspect or centre, so
    // Intensity always means the darkness of that corner.
    float2 reach = max(Centre, 1.0 - Centre) * shape;
    float  r     = length((input.uv - Centre) * shape) / max(length(reach), 1e-4);

    // The falloff starts somewhere definite: a power curve is already darkening the middle
    // of the frame by the time it is strong enough to read at the corners.
    float inner = lerp(0.78, 0.0, Softness);
    float outer = lerp(0.80, 1.0, Softness);
    float v = smoothstep(inner, outer, r) * Intensity * VignetteColor.a;

    float3 lin = spSrgbToLinear(src.rgb);

    // Optical falloff scales light, so a source far above white stays white. The clipped
    // signal has lost that headroom, and this puts some of it back.
    float hot = smoothstep(0.5, 1.0, spLuma(lin));
    v *= 1.0 - HighlightHold * hot;

    float3 col = spLinearToSrgb(lerp(lin, spSrgbToLinear(VignetteColor.rgb), v));
    col = spDither(col, input.pos.xy, 1.0 / 255.0);

    return float4(max(col, 0.0), src.a);
}
