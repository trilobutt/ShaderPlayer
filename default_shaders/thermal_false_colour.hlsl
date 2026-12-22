/*{
  "SHADER_TYPE": "video",
  "DESCRIPTION": "Maps video luminance to a thermographic palette over an adjustable level window, with optional isothermal contour lines and a scale bar. Inferno is the default because its lightness rises evenly from end to end, so equal steps of signal look equally far apart. Ironbow is the traditional thermal-camera ramp, Turbo a high-contrast rainbow that is brightest in the middle, and Greyscale the monochrome medical look.",
  "INPUTS": [
    { "NAME": "PalettePreset",   "TYPE": "long",  "VALUES": [0,1,2,3], "LABELS": ["Inferno","Ironbow","Turbo","Greyscale"], "DEFAULT": 0, "LABEL": "Palette" },
    { "NAME": "LevelLow",        "TYPE": "float", "MIN": 0.0, "MAX": 0.9, "DEFAULT": 0.0, "STEP": 0.01, "LABEL": "Level Low" },
    { "NAME": "LevelHigh",       "TYPE": "float", "MIN": 0.1, "MAX": 1.0, "DEFAULT": 1.0, "STEP": 0.01, "LABEL": "Level High" },
    { "NAME": "ContrastBoost",   "TYPE": "float", "MIN": 0.5, "MAX": 3.0, "DEFAULT": 1.0, "STEP": 0.05, "LABEL": "Midtone Lift" },
    { "NAME": "ShowContours",    "TYPE": "bool",              "DEFAULT": false,           "LABEL": "Isothermal Contours" },
    { "NAME": "ContourInterval", "TYPE": "float", "MIN": 0.02,"MAX": 0.5, "DEFAULT": 0.1, "STEP": 0.01, "LABEL": "Contour Interval" },
    { "NAME": "ContourWidth",    "TYPE": "float", "MIN": 0.5, "MAX": 6.0, "DEFAULT": 1.5, "STEP": 0.1,  "LABEL": "Contour Width (px)" },
    { "NAME": "ContourOpacity",  "TYPE": "float", "MIN": 0.0, "MAX": 1.0, "DEFAULT": 0.7, "STEP": 0.01, "LABEL": "Contour Opacity" },
    { "NAME": "ContourColour",   "TYPE": "color",             "DEFAULT": [1.0, 1.0, 1.0, 1.0],          "LABEL": "Contour Colour" },
    { "NAME": "Smoothing",       "TYPE": "float", "MIN": 0.0, "MAX": 12.0,"DEFAULT": 0.0, "STEP": 0.1,  "LABEL": "Smoothing (px)" },
    { "NAME": "InvertScale",     "TYPE": "bool",              "DEFAULT": false,           "LABEL": "Invert" },
    { "NAME": "ShowScale",       "TYPE": "bool",              "DEFAULT": false,           "LABEL": "Scale Bar" },
    { "NAME": "MixAmt",          "TYPE": "float", "MIN": 0.0, "MAX": 1.0, "DEFAULT": 1.0, "STEP": 0.01, "LABEL": "Mix" }
  ]
}*/

// Luminance to false-colour temperature. Windowing runs on encoded Rec.709 luma, so the
// Level sliders line up with what a waveform of the same footage shows.
//
// Stops are interpolated in the sRGB encoding: Inferno and Turbo are defined as evenly
// spaced sRGB samples, and re-interpolating them in linear light would undo the spacing
// that makes them even.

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

float3 paletteInferno(float t) {
    float3 c[6] = {
        float3(0.0015, 0.0005, 0.0139),
        float3(0.2582, 0.0386, 0.4065),
        float3(0.5783, 0.1480, 0.4044),
        float3(0.8654, 0.3168, 0.2261),
        float3(0.9877, 0.6453, 0.0399),
        float3(0.9884, 0.9982, 0.6449)
    };
    float s = saturate(t) * 5.0;
    int   i = min((int)s, 4);
    return lerp(c[i], c[i + 1], s - float(i));
}

float3 paletteIronbow(float t) {
    float3 c[6] = {
        float3(0.0,   0.0,   0.0),
        float3(0.07,  0.0,   0.25),
        float3(0.55,  0.0,   0.45),
        float3(0.9,   0.2,   0.0),
        float3(1.0,   0.85,  0.0),
        float3(1.0,   1.0,   1.0)
    };
    float s = saturate(t) * 5.0;
    int   i = min((int)s, 4);
    return lerp(c[i], c[i + 1], s - float(i));
}

// Turbo: a rainbow without the false bands plain HSV puts at yellow and cyan.
float3 paletteTurbo(float t) {
    float3 c[9] = {
        float3(0.190, 0.072, 0.232),
        float3(0.274, 0.401, 0.925),
        float3(0.108, 0.721, 0.832),
        float3(0.130, 0.910, 0.452),
        float3(0.548, 0.983, 0.144),
        float3(0.864, 0.863, 0.127),
        float3(0.995, 0.607, 0.120),
        float3(0.920, 0.290, 0.044),
        float3(0.480, 0.016, 0.011)
    };
    float s = saturate(t) * 8.0;
    int   i = min((int)s, 7);
    return lerp(c[i], c[i + 1], s - float(i));
}

float3 thermalPalette(float t) {
    float3 c = saturate(t).xxx;
    if      (PalettePreset == 0) c = paletteInferno(t);
    else if (PalettePreset == 1) c = paletteIronbow(t);
    else if (PalettePreset == 2) c = paletteTurbo(t);
    return c;
}

float fetchLuma(float2 uv) {
    return spLuma(videoTexture.SampleLevel(videoSampler, uv, 0).rgb);
}

float4 main(PS_INPUT input) : SV_TARGET {
    float2 uv  = input.uv;
    float2 res = max(videoResolution, 1.0);
    float4 vid = videoTexture.SampleLevel(videoSampler, uv, 0);

    // Averaging the signal ahead of the palette is what a thermal sensor's coarse pixels
    // do, and it keeps film grain from shredding the contours.
    float luma = spLuma(vid.rgb);
    [branch]
    if (Smoothing > 0.05) {
        float sum = luma, wSum = 1.0;
        [loop]
        for (int i = 0; i < 16; i++) {
            float  rr  = sqrt((float(i) + 0.5) / 16.0);
            float  a   = float(i) * 2.39996323;
            float  wt  = exp(-2.0 * rr * rr);
            sum  += fetchLuma(uv + float2(cos(a), sin(a)) * rr * Smoothing * 2.0 / res) * wt;
            wSum += wt;
        }
        luma = sum / wSum;
    }

    float lvl = saturate((luma - LevelLow) / max(LevelHigh - LevelLow, 0.001));
    lvl = pow(max(lvl, 0.0), 1.0 / ContrastBoost);

    // The footprint is measured on the phase before it is folded: past the fold it reports
    // an infinitely steep edge and draws a grey smear along every contour.
    float phase = lvl / ContourInterval;
    float w     = max(fwidth(phase), 1e-5);

    float3 col = thermalPalette(InvertScale ? 1.0 - lvl : lvl);

    if (ShowContours) {
        // Distance to the nearest contour in pixels. Flat regions report a near-zero
        // footprint, so a level resting exactly on a contour would flood; the floor on the
        // footprint bounds the line's width there.
        float fp    = abs(frac(phase + 0.5) - 0.5);
        float dPx   = fp / max(w, 0.004);
        float cover = 1.0 - smoothstep(ContourWidth * 0.5, ContourWidth * 0.5 + 1.0, dPx);
        // Where contours crowd closer than a few pixels they fade to their average.
        cover *= 1.0 - smoothstep(0.15, 0.5, w);
        col = lerp(col, ContourColour.rgb, cover * ContourOpacity);
    }

    col = lerp(vid.rgb, col, MixAmt);

    if (ShowScale) {
        // Palette strip down the right-hand side, hot at the top, over the windowed range.
        float2 px   = input.pos.xy;
        float  unit = res.y / 1080.0;
        float2 half2 = float2(12.0 * unit, res.y * 0.3);
        float2 d    = abs(px - float2(res.x - 48.0 * unit, res.y * 0.5)) - half2;
        float  edge = max(d.x, d.y);
        if (edge < 2.0 * unit) {
            float t = saturate(0.5 - (px.y - res.y * 0.5) / (2.0 * half2.y));
            col = (edge < 0.0) ? thermalPalette(InvertScale ? 1.0 - t : t) : 0.0.xxx;
        }
    }

    col = spDither(col, input.pos.xy, 1.0 / 255.0);
    return float4(max(col, 0.0), vid.a);
}
