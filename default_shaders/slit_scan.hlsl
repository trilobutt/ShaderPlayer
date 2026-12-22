/*{
    "SHADER_TYPE": "video",
    "DESCRIPTION": "Slit-scan photography approximated on a single frame. A slit records the picture at one position, and the frame is rebuilt from thin slices of it, each slice standing for a later moment the farther it sits from the slit. Slices therefore stretch the picture away from the slit and swing sideways as if the subject had turned while the scan ran. With no frame history the motion is synthetic: Twist and Speed supply it.",
    "INPUTS": [
        {"NAME": "sliceWidth",         "LABEL": "Slice Width",    "TYPE": "float", "MIN": 0.001, "MAX": 0.1,  "DEFAULT": 0.006, "STEP": 0.001},
        {"NAME": "slicePos",           "LABEL": "Slice Position", "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "DEFAULT": 0.5, "STEP": 0.01},
        {"NAME": "scrollAxis",         "LABEL": "Scroll Axis",    "TYPE": "long",
         "VALUES": [0, 1], "LABELS": ["Vertical", "Horizontal"], "DEFAULT": 0},
        {"NAME": "temporalSpread",     "LABEL": "Temporal Spread","TYPE": "float", "MIN": 0.0,  "MAX": 2.0,  "DEFAULT": 0.8, "STEP": 0.01},
        {"NAME": "blendWeight",        "LABEL": "Blend",          "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "DEFAULT": 1.0, "STEP": 0.01},
        {"NAME": "colourPalette",      "LABEL": "Colour Map",     "TYPE": "long",
         "VALUES": [0, 1, 2], "LABELS": ["Original", "Heat", "Monochrome"], "DEFAULT": 0},
        {"NAME": "PaletteShift",       "LABEL": "Palette Shift",  "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "DEFAULT": 0.0, "STEP": 0.01},
        {"NAME": "Twist",              "LABEL": "Twist",          "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "DEFAULT": 0.4, "STEP": 0.01},
        {"NAME": "Stretch",            "LABEL": "Stretch",        "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "DEFAULT": 0.35, "STEP": 0.01},
        {"NAME": "Speed",              "LABEL": "Speed",          "TYPE": "float", "MIN": 0.0,  "MAX": 2.0,  "DEFAULT": 0.25, "STEP": 0.01}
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

// Reflect into [0,1], so a slice that swings past the frame edge picks the picture up again
// and never smears one column of edge pixels.
float mirror01(float x) {
    return 1.0 - abs(1.0 - 2.0 * frac(x * 0.5));
}

float4 main(PS_INPUT input) : SV_TARGET {
    float2 uv  = input.uv;
    float2 res = max(videoResolution, 1.0);
    float4 src = videoTexture.SampleLevel(videoSampler, uv, 0);

    float perp   = (scrollAxis == 0) ? uv.y : uv.x;     // the axis that stands for time
    float along  = (scrollAxis == 0) ? uv.x : uv.y;     // the axis the slit lies on
    float perpPx = (scrollAxis == 0) ? res.y : res.x;

    float slice = max(sliceWidth, 1.0 / perpPx);
    float index = round((perp - slicePos) / slice);
    float local = perp - slicePos - index * slice;      // position inside the slice
    float delay = abs(index) * slice;                   // how long after the slit moment

    // The picture feeds through the slit more slowly the longer the scan has run, so
    // later slices read closer to the slit than they are drawn.
    float feed    = delay / (1.0 + Stretch * 5.0 * delay);
    float srcPerp = slicePos + sign(index) * feed + local;

    // The subject's sideways motion, replayed outward from the slit. Two incommensurate
    // swings stop it reading as a plain sine wave. It starts from rest at the slit.
    float phase = SP_TAU * (delay * temporalSpread * 1.6 - time * Speed);
    float swing = (sin(phase) + 0.45 * sin(phase * 2.3 + 1.1)) * smoothstep(0.0, 0.3, delay);
    float srcAlong = along + swing * Twist * 0.14;

    float2 at = float2(mirror01(srcAlong), mirror01(srcPerp));
    if (scrollAxis != 0) at = at.yx;
    float3 lin = spSrgbToLinear(videoTexture.SampleLevel(videoSampler, at, 0).rgb);

    if (colourPalette == 1) {
        // Black through deep red and amber to white: lightness only ever rises, so the
        // picture survives the recolouring. The shift moves the hue and leaves that alone.
        float  t   = saturate(spLinearToSrgb(spLuma(lin).xxx).x);
        float3 hot = saturate(float3(t * 2.2, t * 2.2 - 0.75, t * 2.6 - 1.6));
        float3 hsv = spRgb2hsv(hot);
        lin = spSrgbToLinear(spHsv2rgb(float3(hsv.x + PaletteShift, hsv.yz)));
    } else if (colourPalette == 2) {
        lin = spLuma(lin).xxx;
    }

    lin = lerp(spSrgbToLinear(src.rgb), lin, blendWeight);
    float3 col = spDither(spLinearToSrgb(lin), input.pos.xy, 1.0 / 255.0);
    return float4(max(col, 0.0), src.a);
}
