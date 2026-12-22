/*{
    "SHADER_TYPE": "video",
    "DESCRIPTION": "Framing guides for delivery. Draws centred action-safe and title-safe rectangles plus an aspect crop box showing what survives a re-crop to another ratio, with title safe then measured inside that crop rather than inside the full frame, and the lost area dimmed. Presets cover EBU R95, the legacy SMPTE 4:3 guide, generous live and IMAG margins, and square, portrait and vertical social crops. Use it to check nothing load-bearing sits where a broadcaster, a projector edge mask or a vertical re-frame will take it.",
    "INPUTS": [
        {"NAME": "LineColor",   "LABEL": "Line Colour",    "TYPE": "color",
         "DEFAULT": [1.0, 1.0, 1.0, 1.0]},
        {"NAME": "CropColor",   "LABEL": "Crop Colour",    "TYPE": "color",
         "DEFAULT": [1.0, 0.85, 0.2, 1.0]},
        {"NAME": "Preset",      "LABEL": "Preset",         "TYPE": "long",
         "VALUES": [0,1,2,3,4,5,6,7],
         "LABELS": ["Custom",
                    "EBU R95 (broadcast)",
                    "SMPTE 4:3 legacy",
                    "Live / IMAG",
                    "Social 1:1",
                    "Social 4:5",
                    "Social 9:16",
                    "Social 9:16 + UI"],
         "DEFAULT": 0},
        {"NAME": "ActionArea",  "LABEL": "Action Safe",    "TYPE": "float",
         "MIN": 0.5, "MAX": 1.0, "DEFAULT": 0.9, "STEP": 0.005},
        {"NAME": "TitleArea",   "LABEL": "Title Safe",     "TYPE": "float",
         "MIN": 0.5, "MAX": 1.0, "DEFAULT": 0.8, "STEP": 0.005},
        {"NAME": "Opacity",     "LABEL": "Opacity",        "TYPE": "float",
         "MIN": 0.0, "MAX": 1.0, "DEFAULT": 0.85, "STEP": 0.01},
        {"NAME": "LineWidth",   "LABEL": "Line Width (px)","TYPE": "float",
         "MIN": 1.0, "MAX": 8.0, "DEFAULT": 2.0, "STEP": 0.5},
        {"NAME": "ShowCenter",  "LABEL": "Show Centre Mark", "TYPE": "bool",
         "DEFAULT": true},
        {"NAME": "OutsideDim",  "LABEL": "Dim Lost Area",  "TYPE": "float",
         "MIN": 0.0, "MAX": 1.0, "DEFAULT": 0.6, "STEP": 0.01},
        {"NAME": "Keyline",     "LABEL": "Dark Keyline",   "TYPE": "float",
         "MIN": 0.0, "MAX": 1.0, "DEFAULT": 0.6, "STEP": 0.01}
    ]
}*/

// Broadcast, live and social safe area guides.
//
//   Custom              action and title come straight from the sliders, no crop box.
//   EBU R95             93% action / 90% title (current European broadcast practice).
//   SMPTE 4:3 legacy    90% / 80% (the traditional guide, safe for 4:3 downconversion).
//   Live / IMAG         85% / 75% (generous margins for screen edge masking and
//                       keystone correction on projection rigs).
//   Social 1:1          square crop, title safe 90% of the crop.
//   Social 4:5          portrait feed crop, title safe 90% of the crop.
//   Social 9:16         full vertical crop.
//   Social 9:16 + UI    as above, plus the top 12% and bottom 20% that platform chrome
//                       (captions, action buttons, handle) covers.
//
// The guides are composited on encoded values: they are an overlay for reading, and the
// picture under them is left at its recorded levels.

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

// Pixel distance to the outline of a centred rectangle covering rectFrac of the frame.
float rectOutline(float2 uv, float2 rectFrac, float2 res) {
    float2 d = (abs(uv - 0.5) - rectFrac * 0.5) * res;
    return abs(max(d.x, d.y));
}

// Lays one guide over the picture: a dark keyline first, so a white line still reads on a
// white sky, then the line itself. d is the pixel distance to the line's centre.
float3 drawGuide(float3 pic, float d, float halfW, float3 ink, float amount) {
    float edge = 1.0 - smoothstep(halfW + 0.5, halfW + 2.0, d);
    float core = 1.0 - smoothstep(halfW - 0.5, halfW + 0.5, d);
    pic = lerp(pic, 0.0.xxx, edge * amount * Keyline);
    return lerp(pic, ink, core * amount);
}

float4 main(PS_INPUT input) : SV_TARGET {
    float2 uv  = input.uv;
    float2 res = max(videoResolution, 1.0);
    float4 src = videoTexture.SampleLevel(videoSampler, uv, 0);
    float3 col = src.rgb;

    float halfW   = LineWidth * 0.5;
    float frameAR = res.x / res.y;

    float actionF = ActionArea;
    float titleF  = TitleArea;
    float cropAR  = 0.0;                        // 0 = this preset has no crop box
    bool  showUI  = Preset == 7;

    if      (Preset == 1) { actionF = 0.93; titleF = 0.90; }
    else if (Preset == 2) { actionF = 0.90; titleF = 0.80; }
    else if (Preset == 3) { actionF = 0.85; titleF = 0.75; }
    else if (Preset == 4) { cropAR = 1.0;    titleF = 0.90; }
    else if (Preset == 5) { cropAR = 0.8;    titleF = 0.90; }
    else if (Preset >= 6) { cropAR = 0.5625; titleF = 0.90; }

    // Crop box: the largest rectangle of the target aspect that fits the frame.
    float2 cropFrac = 1.0;
    bool   hasCrop  = cropAR > 0.0;
    if (hasCrop) {
        cropFrac = (cropAR < frameAR) ? float2(cropAR / frameAR, 1.0)
                                      : float2(1.0, frameAR / cropAR);

        float2 off = (abs(uv - 0.5) - cropFrac * 0.5) * res;
        col *= 1.0 - OutsideDim * Opacity * smoothstep(-0.5, 0.5, max(off.x, off.y));

        if (showUI) {
            // Position down the crop, 0 at its top.
            float  y    = (uv.y - 0.5) / cropFrac.y + 0.5;
            float  hPx  = cropFrac.y * res.y;
            bool   inX  = off.x <= 0.0;
            if (inX && (y < 0.12 || y > 0.80)) col *= 1.0 - 0.5 * OutsideDim * Opacity;
            if (inX) {
                float band = min(abs(y - 0.12), abs(y - 0.80)) * hPx;
                col = drawGuide(col, band, halfW, CropColor.rgb * 0.8, Opacity * 0.8);
            }
        }
    }

    // Title safe is a dashed line, so the two rectangles are told apart by form as well as
    // by position. The dash runs along whichever edge is nearer.
    float2 titleFrac = cropFrac * titleF;
    float2 dT    = (abs(uv - 0.5) - titleFrac * 0.5) * res;
    float  along = (dT.x > dT.y) ? abs(uv.y - 0.5) * res.y : abs(uv.x - 0.5) * res.x;
    float  dashL = max(res.y / 45.0, 8.0);
    float  dash  = abs(frac(along / dashL) - 0.5) * dashL;      // 0 mid-gap
    float  dashC = smoothstep(dashL * 0.18 - 0.5, dashL * 0.18 + 0.5, dash);
    col = drawGuide(col, rectOutline(uv, titleFrac, res), halfW, LineColor.rgb, Opacity * 0.85 * dashC);

    if (hasCrop) {
        col = drawGuide(col, rectOutline(uv, cropFrac, res), halfW, CropColor.rgb, Opacity);
    } else {
        col = drawGuide(col, rectOutline(uv, actionF.xx, res), halfW, LineColor.rgb, Opacity);
    }

    // Centre mark: four arms with an open middle, so it never hides what it points at.
    if (ShowCenter) {
        float  arm = res.y / 45.0;
        float2 c   = abs(uv - 0.5) * res;
        float2 e   = (c.x > c.y) ? c : c.yx;                    // e.x along the arm
        float  d   = max(e.y, max(arm * 0.35 - e.x, e.x - arm) + halfW);
        col = drawGuide(col, d, halfW, LineColor.rgb, Opacity);
    }

    return float4(col, src.a);
}
