/*{
    "DESCRIPTION": "Mirror kaleidoscope: folds the video frame into N rotationally symmetric segments about a movable centre, mirroring at every seam so the image stays continuous across it. Rotation Speed turns the whole pattern; Tumble turns the footage behind the mirrors, so new parts of the frame keep passing through the wedge and the pattern rebuilds itself.",
    "SHADER_TYPE": "video",
    "INPUTS": [
        { "NAME": "Segments",   "LABEL": "Segments",       "TYPE": "long",    "VALUES": [2,3,4,5,6,7,8,9,10,12,16,20,24], "LABELS": ["2","3","4","5","6","7","8","9","10","12","16","20","24"], "DEFAULT": 6 },
        { "NAME": "RotSpeed",   "LABEL": "Rotation Speed", "TYPE": "float",   "DEFAULT": 0.1,     "MIN": -2.0, "MAX": 2.0, "STEP": 0.01 },
        { "NAME": "ZoomKaleid", "LABEL": "Zoom",           "TYPE": "float",   "DEFAULT": 1.0,     "MIN": 0.1,  "MAX": 4.0, "STEP": 0.05 },
        { "NAME": "EdgeMode",   "LABEL": "Edge Mode",      "TYPE": "long",    "VALUES": [0,1,2], "LABELS": ["Clamp","Mirror","Wrap"], "DEFAULT": 1 },
        { "NAME": "Centre",     "LABEL": "Centre Point",   "TYPE": "point2d", "DEFAULT": [0.5, 0.5], "MIN": 0.0, "MAX": 1.0 },
        { "NAME": "Tumble",     "LABEL": "Tumble",         "TYPE": "float",   "DEFAULT": 0.5,     "MIN": -4.0, "MAX": 4.0, "STEP": 0.01 },
        { "NAME": "WedgeAngle", "LABEL": "Wedge Angle (deg)", "TYPE": "float", "DEFAULT": 0.0,    "MIN": -180.0, "MAX": 180.0, "STEP": 1.0 },
        { "NAME": "MixAmount",  "LABEL": "Mix",            "TYPE": "float",   "DEFAULT": 1.0,     "MIN": 0.0,  "MAX": 1.0, "STEP": 0.01 }
    ]
}*/

// The mirror seams need no filtering of their own: the fold is a reflection, so the
// image is continuous across every seam and only its slope flips. Two things do alias.
//
//   - Zoom below 1 shrinks the source. The fold is an isometry, so one output pixel
//     covers exactly 1/Zoom source pixels everywhere in the frame, and that number
//     sets how many taps the pixel takes.
//   - At the centre the angular size of a pixel goes to infinity and the segment count
//     exceeds anything the sampling rate can carry. That is resolved analytically.
//
// Fetches are SampleLevel: the folded coordinate is discontinuous at the edge wrap, so
// it has no usable screen-space derivative.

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

float2 applyEdgeMode(float2 uv, int mode) {
    if (mode == 1) return 1.0 - abs(frac(uv * 0.5) * 2.0 - 1.0);   // mirror
    if (mode == 2) return frac(uv);                                // wrap
    return saturate(uv);                                           // clamp
}

float3 fetchLinear(float2 uv) {
    return spSrgbToLinear(videoTexture.SampleLevel(videoSampler, applyEdgeMode(uv, EdgeMode), 0).rgb);
}

float4 main(PS_INPUT input) : SV_TARGET {
    float  zoomVal  = max(ZoomKaleid, 0.01);
    float  ar       = videoResolution.x / max(videoResolution.y, 1.0);
    float  px       = 1.0 / (max(videoResolution.y, 1.0) * zoomVal);
    float  segAngle = SP_TAU / float(max(Segments, 2));

    float2 p = (input.uv - Centre) * float2(ar, 1.0) / zoomVal;

    float turn = fmod(time * RotSpeed * 0.1, SP_TAU);
    float tum  = fmod(time * Tumble * 0.1, SP_TAU) + radians(WedgeAngle);

    int taps = clamp((int)ceil(1.0 / zoomVal - 0.05), 1, 6);

    float3 acc = 0.0;
    [loop] for (int iy = 0; iy < taps; iy++) {
        [loop] for (int ix = 0; ix < taps; ix++) {
            float2 q = p + ((float2(ix, iy) + 0.5) / float(taps) - 0.5) * px;

            float theta = atan2(q.y, q.x) + turn;
            theta -= segAngle * floor(theta / segAngle);
            theta  = min(theta, segAngle - theta) + tum;

            float2 src = length(q) * float2(cos(theta), sin(theta));
            acc += fetchLinear(src / float2(ar, 1.0) + Centre);
        }
    }
    float3 lin = acc / float(taps * taps);

    // One pixel subtends px/r radians, and once that exceeds half a segment the fold is
    // packing more copies of the source into it than it can hold. The colour at the
    // centre point is the limit of that average as the radius goes to zero.
    float hub = saturate(px / max(length(p), 1e-6) / (segAngle * 0.5));
    lin = lerp(lin, fetchLinear(Centre), hub);

    float4 src0 = videoTexture.SampleLevel(videoSampler, input.uv, 0);
    lin = lerp(spSrgbToLinear(src0.rgb), lin, MixAmount);

    float3 col = spDither(spLinearToSrgb(lin), input.pos.xy, 1.0 / 255.0);
    return float4(saturate(col), 1.0);
}
