/*{
    "SHADER_TYPE": "video",
    "DESCRIPTION": "Luma waveform monitor: horizontal position across the frame on the X axis against Rec.709 luma from 0 to 100 IRE up, reconstructed by sampling many rows per output column, with a labelled graticule every 10 IRE. Read exposure, contrast and black level straight off the trace. A red flag above the 100 line and a blue one below the 0 line mark every column that holds clipped or crushed samples. Show RGB overlays the three channel waveforms in place of the luma trace.",
    "INPUTS": [
        {"NAME": "NumSamples", "LABEL": "Sample Rows",  "TYPE": "float",
         "MIN": 32.0, "MAX": 256.0, "DEFAULT": 160.0, "STEP": 1.0},
        {"NAME": "Brightness", "LABEL": "Brightness",   "TYPE": "float",
         "MIN": 1.0, "MAX": 20.0, "DEFAULT": 6.0, "STEP": 0.1},
        {"NAME": "BlendVideo", "LABEL": "Video Blend",  "TYPE": "float",
         "MIN": 0.0, "MAX": 1.0, "DEFAULT": 0.0, "STEP": 0.01},
        {"NAME": "ShowRGB",    "LABEL": "Show RGB",     "TYPE": "bool",
         "DEFAULT": false},
        {"NAME": "Spread",     "LABEL": "Trace Width (IRE)", "TYPE": "float",
         "MIN": 0.1, "MAX": 3.0, "DEFAULT": 0.4, "STEP": 0.05},
        {"NAME": "ShowLabels", "LABEL": "Scale Figures", "TYPE": "bool", "DEFAULT": true},
        {"NAME": "ShowClip",   "LABEL": "Clip Flags",    "TYPE": "bool", "DEFAULT": true},
        {"NAME": "GridOpacity","LABEL": "Graticule Opacity", "TYPE": "float",
         "MIN": 0.0, "MAX": 1.0, "DEFAULT": 0.6, "STEP": 0.01},
        {"NAME": "GridColour", "LABEL": "Graticule Colour",  "TYPE": "color",
         "DEFAULT": [1.0, 0.82, 0.38, 1.0]},
        {"NAME": "TraceColour","LABEL": "Luma Trace Colour", "TYPE": "color",
         "DEFAULT": [0.86, 1.0, 0.9, 1.0]}
    ]
}*/

// Luma waveform monitor. The signal is read as encoded, because IRE levels are levels of
// the recorded signal. No tonemap and no dither: the output is a measurement.

Texture2D    videoTexture : register(t0);
SamplerState videoSampler : register(s0);
Texture2D    noiseTexture : register(t1);
SamplerState noiseSampler : register(s1);

cbuffer Constants : register(b0) {
    float  time;
    float  padding1;
    float2 resolution;
    float2 videoResolution;
    float2 padding2;
    float4 custom[8];
};

struct PS_INPUT {
    float4 pos : SV_POSITION;
    float2 uv  : TEXCOORD0;
};

// The plot runs a little past both rails, so a trace sitting on 0 or 100 is seen whole
// and the clip flags have somewhere to go.
static const float kMargin = 0.04;

// Half an 8-bit code value inside the rail counts as clipped.
static const float kClipHi = 254.5 / 255.0;
static const float kClipLo = 0.5 / 255.0;

// 3x5 pixel glyphs, one bit per pixel, top-left first.
static const int kDigits[10] = {
    0x7B6F, 0x2C97, 0x73E7, 0x73CF, 0x5BC9, 0x79CF, 0x79EF, 0x7249, 0x7BEF, 0x7BCF
};

float glyphBit(int bits, int2 c) {
    if (c.x < 0 || c.x > 2 || c.y < 0 || c.y > 4) return 0.0;
    return ((bits >> (14 - (c.y * 3 + c.x))) & 1) ? 1.0 : 0.0;
}

// The scale figure for `value` (0..100), left-aligned. px is measured from the label's
// top-left corner and cell is the size of one glyph pixel.
float scaleLabel(float2 px, int value, float cell) {
    int2 c = int2(floor(px / cell));
    if (c.x < 0 || c.x > 10) return 0.0;
    uint slot  = uint(c.x) / 4u;
    uint count = (value >= 100) ? 3u : (value >= 10) ? 2u : 1u;
    if (slot >= count) return 0.0;
    uint v     = uint(value);
    uint place = count - 1u - slot;
    uint digit = (place == 2u) ? v / 100u : (place == 1u) ? (v / 10u) % 10u : v % 10u;
    return glyphBit(kDigits[digit], int2(c.x - int(slot) * 4, c.y));
}

float4 main(PS_INPUT input) : SV_TARGET {
    float2 res   = max(videoResolution, 1.0);
    float  level = 1.0 + kMargin - input.uv.y * (1.0 + 2.0 * kMargin);
    int    rows  = int(NumSamples);
    float  sigma = Spread * 0.01;
    float  invS2 = 1.0 / (2.0 * sigma * sigma);

    // Luma in all three channels, or one channel each in RGB mode.
    float3 trace  = 0.0;
    float3 hiClip = 0.0;
    float3 loClip = 0.0;

    [loop]
    for (int i = 0; i < rows; i++) {
        float  v   = (float(i) + 0.5) / float(rows);
        float3 rgb = videoTexture.SampleLevel(videoSampler, float2(input.uv.x, v), 0).rgb;
        float3 sig = ShowRGB ? rgb : spLuma(rgb).xxx;
        float3 d   = sig - level;
        trace  += exp(-min(d * d * invS2, 40.0));
        hiClip  = max(hiClip, step(kClipHi, sig));
        loClip  = max(loClip, 1.0 - step(kClipLo, sig));
    }

    // Exponential shoulder: dense parts of the trace keep their gradation where a
    // straight clip would flatten them.
    trace = 1.0 - exp(-trace * Brightness * 0.012 / (sigma * float(rows)));

    float3 col;
    if (ShowRGB) {
        // Each trace leans toward white so blue stays legible on black. Where all three
        // agree the sum is neutral.
        col = trace.r * float3(1.00, 0.16, 0.12)
            + trace.g * float3(0.10, 0.90, 0.18)
            + trace.b * float3(0.16, 0.38, 1.00);
    } else {
        col = trace.x * TraceColour.rgb;
    }

    // --- Graticule ---
    float unit    = max(res.y / 1080.0, 0.5);              // one line width in pixels
    float levelPx = res.y / (1.0 + 2.0 * kMargin);         // pixels per unit of signal
    float nearest = clamp(round(level * 10.0), 0.0, 10.0);
    float lineD   = abs(level - nearest * 0.1) * levelPx;
    bool  rail    = nearest < 0.5 || nearest > 9.5;
    float rule    = 1.0 - smoothstep(unit * 0.5, unit * 0.5 + 1.0, lineD);
    col = max(col, GridColour.rgb * GridOpacity * rule * (rail ? 0.9 : 0.38));

    // Clip flags, just outside the rails.
    if (ShowClip) {
        float3 hiMask = ShowRGB ? hiClip : float3(1.0, 0.18, 0.10) * hiClip.x;
        float3 loMask = ShowRGB ? loClip : float3(0.20, 0.45, 1.00) * loClip.x;
        float over  = (level - 1.0) * levelPx / unit;
        float under = -level * levelPx / unit;
        if (over  > 4.0 && over  < 14.0) col = hiMask;
        if (under > 4.0 && under < 14.0) col = loMask;
    }

    // Scale figures sit on their line, on a dark plate so the trace cannot hide them.
    if (ShowLabels) {
        float  cell    = max(floor(res.y / 400.0), 1.0);
        float  labelY  = (1.0 + kMargin - nearest * 0.1) * levelPx;
        float2 labelPx = input.pos.xy - float2(cell * 3.0, floor(labelY - cell * 2.5));
        if (labelPx.x > -cell && labelPx.x < cell * 12.0 && labelPx.y > -cell && labelPx.y < cell * 6.0) {
            col = lerp(col * 0.25, GridColour.rgb, scaleLabel(labelPx, int(nearest) * 10, cell));
        }
    }

    float3 video = videoTexture.SampleLevel(videoSampler, input.uv, 0).rgb;
    return float4(lerp(saturate(col), video, BlendVideo), 1.0);
}
