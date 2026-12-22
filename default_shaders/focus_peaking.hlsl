/*{
    "SHADER_TYPE": "video",
    "DESCRIPTION": "Focus assist. An edge is painted in the peak colour when it is both strong enough to pass the threshold and as steep as the pixel grid allows, so a high-contrast edge that is out of focus stays unmarked. Lower the threshold to catch faint detail, raise it to show only the hardest edges. Mute Picture drains and dims the footage underneath, which keeps the overlay legible on a subject of the same colour.",
    "INPUTS": [
        {"NAME": "Threshold",  "LABEL": "Edge Threshold", "TYPE": "float",
         "MIN": 0.0, "MAX": 1.0, "STEP": 0.01, "DEFAULT": 0.2},
        {"NAME": "Opacity",    "LABEL": "Overlay Opacity", "TYPE": "float",
         "MIN": 0.0, "MAX": 1.0, "STEP": 0.01, "DEFAULT": 1.0},
        {"NAME": "PeakColor",  "LABEL": "Peak Colour",    "TYPE": "color",
         "DEFAULT": [1.0, 0.0, 0.0, 1.0]},
        {"NAME": "MutePicture","LABEL": "Mute Picture",   "TYPE": "float",
         "MIN": 0.0, "MAX": 1.0, "STEP": 0.01, "DEFAULT": 0.6},
        {"NAME": "FocusGate",  "LABEL": "Reject Soft Edges", "TYPE": "float",
         "MIN": 0.0, "MAX": 1.0, "STEP": 0.01, "DEFAULT": 0.5}
    ]
}*/

// Everything here runs on the encoded signal: focus is judged on the picture as the
// operator sees it, and equal steps of the encoded signal are roughly equal steps to
// the eye.
//
// Gradient strength alone measures contrast. What separates focus from contrast is how
// the slope changes with scale: across an in-focus edge the slope over one pixel is up
// to three times the slope over three, and across a defocused one the two are equal.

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

float lumaAt(float2 uv) {
    return spLuma(videoTexture.SampleLevel(videoSampler, uv, 0).rgb);
}

// Sobel gradient with its taps spaced `tx` apart, unnormalised.
float2 sobel(float2 uv, float2 tx) {
    float tl = lumaAt(uv + float2(-tx.x,  tx.y));
    float tm = lumaAt(uv + float2( 0.0,   tx.y));
    float tr = lumaAt(uv + float2( tx.x,  tx.y));
    float ml = lumaAt(uv + float2(-tx.x,  0.0 ));
    float mr = lumaAt(uv + float2( tx.x,  0.0 ));
    float bl = lumaAt(uv + float2(-tx.x, -tx.y));
    float bm = lumaAt(uv + float2( 0.0,  -tx.y));
    float br = lumaAt(uv + float2( tx.x, -tx.y));
    return float2((tr - tl) + 2.0 * (mr - ml) + (br - bl),
                  (tl - bl) + 2.0 * (tm - bm) + (tr - br));
}

float4 main(PS_INPUT input) : SV_TARGET {
    float4 col = videoTexture.Sample(videoSampler, input.uv);
    float2 tx  = 1.0 / videoResolution;

    float fine   = length(sobel(input.uv, tx));
    float coarse = length(sobel(input.uv, tx * 3.0)) / 3.0;

    // FocusGate 0 passes every edge, 1 only those close to the limit of 3.
    float steepness = fine / max(coarse, 0.01);
    float need      = 2.6 * FocusGate;
    float inFocus   = FocusGate > 0.0 ? smoothstep(need - 0.25, need + 0.25, steepness) : 1.0;

    // A short ramp above the threshold keeps the marks from flickering on noise that
    // sits right at it.
    float peak = saturate((fine - Threshold) * 5.0) * inFocus * Opacity;

    float3 muted = lerp(col.rgb, spLuma(col.rgb).xxx * 0.75, MutePicture);
    return float4(lerp(muted, PeakColor.rgb, peak), col.a);
}
