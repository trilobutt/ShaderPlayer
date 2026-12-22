/*{
  "SHADER_TYPE": "audio",
  "DESCRIPTION": "Spectrum analyser bars driven by the 256-bin FFT texture, on a logarithmic frequency axis and optionally mirrored about the centre. Each bar shades from the bar colour at its foot to the peak colour at full height, carries a cap at the loudest level in its neighbourhood, and lights the space around it, with a reflection below the baseline. In silence a low swell keeps the bars moving. The background and bar opacities let video through underneath when a Video Blend mode is active.",
  "INPUTS": [
    { "NAME": "BarBass",     "TYPE": "audio", "BAND": "bass",  "LABEL": "Bass" },
    { "NAME": "BarBeat",     "TYPE": "audio", "BAND": "beat",  "LABEL": "Beat" },
    { "NAME": "BgColor",     "TYPE": "color", "DEFAULT": [0.02, 0.03, 0.07, 1.0], "LABEL": "Background" },
    { "NAME": "BarColor",    "TYPE": "color", "DEFAULT": [0.08, 0.52, 1.0,  1.0], "LABEL": "Bar Colour" },
    { "NAME": "Mirror",      "TYPE": "bool",  "DEFAULT": 1.0,  "LABEL": "Mirror" },
    { "NAME": "BarScale",    "TYPE": "float", "DEFAULT": 1.0,  "MIN": 0.1, "MAX": 3.0,   "STEP": 0.01, "LABEL": "Bar Scale" },
    { "NAME": "PosY",        "TYPE": "float", "DEFAULT": 0.24, "MIN": 0.0, "MAX": 1.0,   "STEP": 0.01, "LABEL": "Vertical Position" },
    { "NAME": "BarCount",    "TYPE": "float", "DEFAULT": 64.0, "MIN": 8.0, "MAX": 512.0, "STEP": 1.0,  "LABEL": "Segments" },
    { "NAME": "BarGap",      "TYPE": "float", "DEFAULT": 0.3,  "MIN": 0.0, "MAX": 0.9,   "STEP": 0.01, "LABEL": "Segment Gap" },
    { "NAME": "BgOpacity",   "TYPE": "float", "DEFAULT": 1.0,  "MIN": 0.0, "MAX": 1.0,   "STEP": 0.01, "LABEL": "Background Opacity" },
    { "NAME": "BarOpacity",  "TYPE": "float", "DEFAULT": 1.0,  "MIN": 0.0, "MAX": 1.0,   "STEP": 0.01, "LABEL": "Spectrum Opacity" },
    { "NAME": "LogScale",    "TYPE": "bool",  "DEFAULT": 1.0,  "LABEL": "Log Frequency" },
    { "NAME": "Exposure",    "TYPE": "float", "DEFAULT": 1.0,  "MIN": 0.1, "MAX": 4.0,   "STEP": 0.05, "LABEL": "Exposure" },
    { "NAME": "GlowAmt",     "TYPE": "float", "DEFAULT": 0.6,  "MIN": 0.0, "MAX": 2.0,   "STEP": 0.01, "LABEL": "Glow" },
    { "NAME": "CapWidth",    "TYPE": "float", "DEFAULT": 2.5,  "MIN": 0.0, "MAX": 8.0,   "STEP": 0.1,  "LABEL": "Peak Cap (px)" },
    { "NAME": "Drive",       "TYPE": "float", "DEFAULT": 0.0,  "MIN": 0.0, "MAX": 1.0,   "STEP": 0.01, "LABEL": "Drive" },
    { "NAME": "PeakColour",  "TYPE": "color", "DEFAULT": [1.0, 0.24, 0.52, 1.0], "LABEL": "Peak Colour" },
    { "NAME": "Tilt",        "TYPE": "float", "DEFAULT": 0.4,  "MIN": 0.0, "MAX": 1.0,   "STEP": 0.01, "LABEL": "Treble Tilt" },
    { "NAME": "Reflection",  "TYPE": "float", "DEFAULT": 0.4,  "MIN": 0.0, "MAX": 1.0,   "STEP": 0.01, "LABEL": "Reflection" },
    { "NAME": "IdleLevel",   "TYPE": "float", "DEFAULT": 0.5,  "MIN": 0.0, "MAX": 1.0,   "STEP": 0.01, "LABEL": "Idle Swell" },
    { "NAME": "CellRows",    "TYPE": "float", "DEFAULT": 0.0,  "MIN": 0.0, "MAX": 80.0,  "STEP": 1.0,  "LABEL": "Ladder Rows" },
    { "NAME": "Rounding",    "TYPE": "float", "DEFAULT": 1.0,  "MIN": 0.0, "MAX": 1.0,   "STEP": 0.01, "LABEL": "Rounded Tops" },
    { "NAME": "BeatFlash",   "TYPE": "float", "DEFAULT": 0.4,  "MIN": 0.0, "MAX": 1.0,   "STEP": 0.01, "LABEL": "Beat Flash" }
  ]
}*/

// Opacity below 1 shows something behind only in a Video Blend mode other than Off: the
// compositor multiplies the blend by this shader's alpha.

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

// The analyser's bins are linear in frequency up to Nyquist. A linear axis crushes every
// musical octave into the left edge, so the log axis runs from the second bin, below
// which there is only DC, to about 16 kHz, above which music holds little.
static const float kLogLo = 1.5 / 256.0;
static const float kLogHi = 0.70;

float freqCoord(float t) {
    t = saturate(t);
    return LogScale ? kLogLo * pow(kLogHi / kLogLo, t) : lerp(kLogLo, 1.0, t);
}

// Level of the axis span t0..t1, before scaling: the loudest of several taps, so a narrow
// peak never falls between two bars.
float spanLevel(float t0, float t1, int taps, float kick) {
    float mag = 0.0;
    float tc  = saturate(0.5 * (t0 + t1));
    [loop] for (int i = 0; i < taps; ++i) {
        float t = lerp(t0, t1, (float(i) + 0.5) / float(taps));
        mag = max(mag, spectrumTexture.SampleLevel(videoSampler, float2(freqCoord(t), 0.5), 0).r);
    }
    // Treble carries less energy per bin than bass. The tilt lifts it toward the top.
    mag *= exp2(Tilt * (tc - 0.25) * 4.0);

    // Synthetic programme: a kick at the bottom, two moving voices, and hats at the top.
    float v1  = tc - (0.36 + 0.10 * sin(time * 0.9)), v2 = tc - (0.60 + 0.08 * sin(time * 1.37 + 1.0));
    float hat = exp(-9.0 * frac(time * 4.0)) * smoothstep(0.62, 0.92, tc);
    float syn = 0.62 * kick * exp(-tc * 8.0) + 0.10
              + (0.30 + 0.12 * sin(time * 3.0)) * exp(-v1 * v1 * 90.0)
              + (0.22 + 0.10 * sin(time * 4.7)) * exp(-v2 * v2 * 140.0) + 0.24 * hat;
    syn *= 0.72 + 0.28 * sin(tc * 61.0 + time * 6.0) * sin(tc * 23.0 - time * 2.3);
    mag += Drive * syn;

    // At rest the bars keep a slow swell. Any real level stands above it.
    float idle = 0.17 + 0.11 * sin(tc * 5.5 - time * 0.8) + 0.055 * sin(tc * 13.0 + time * 1.1)
               + 0.030 * sin(tc * 31.0 - time * 1.9);
    return max(mag, IdleLevel * idle * (1.15 - 0.6 * tc));
}

// Height of a bar over the baseline. Straight for ordinary levels, and bending over
// before it would leave the frame.
float barHeight(float level, float room) {
    return room * tanh(level * BarScale / room);
}

float4 main(PS_INPUT input) : SV_TARGET {
    float2 uv   = input.uv;
    float2 res  = max(videoResolution, 1.0);
    float  kick = exp(-5.0 * frac(time * 2.0)) * smoothstep(0.0, 0.05, frac(time * 2.0));
    float  bass = saturate(BarBass + Drive * kick * 0.3);
    float  beat = saturate(BarBeat + Drive * kick * 0.8) * BeatFlash;

    float xCoord = Mirror ? abs(uv.x * 2.0 - 1.0) : uv.x;
    float bars   = clamp(floor(BarCount), 4.0, 512.0);
    float barPx  = res.x / bars * (Mirror ? 0.5 : 1.0);       // pitch in pixels
    float barPos = xCoord * bars;
    float barIdx = min(floor(barPos), bars - 1.0);
    float anchor = 1.0 - PosY;
    float room   = max(anchor * 0.94, 0.05);

    // Height above the baseline, in pixels. Below it the picture is the reflection.
    float yUp  = (anchor - uv.y) * res.y;
    float side = yUp >= 0.0 ? 1.0 : 0.0;
    float y    = abs(yUp);
    float refl = lerp(Reflection * exp(-y / (res.y * 0.075)), 1.0, side);

    // This bar: a box with its top corners rounded off.
    float level  = spanLevel(barIdx / bars, (barIdx + 1.0) / bars, 6, kick);
    float hPx    = barHeight(level, room) * res.y;
    float halfW  = max(barPx * (1.0 - BarGap) * 0.5, 0.35);
    float dx     = abs(barPos - barIdx - 0.5) * barPx;
    float rad    = min(halfW, hPx) * Rounding;
    float2 c     = float2(dx - halfW + rad, y - hPx + rad);
    float sd     = length(max(c, 0.0)) + min(max(c.x, c.y), 0.0) - rad;
    float inBar  = saturate(0.5 - sd) * saturate(halfW * 2.0);

    // Ladder: the bar cut into rows, each row lit whole.
    float rowPx = res.y * room / max(floor(CellRows), 1.0);
    if (CellRows >= 1.0) {
        float row  = floor(y / rowPx);
        float ry   = y - row * rowPx;
        float gapY = max(rowPx * min(BarGap, 0.5), 1.0);
        float lit  = step((row + 0.5) * rowPx, hPx);
        inBar = saturate(halfW - dx + 0.5) * saturate(rowPx - gapY - ry + 0.5) * saturate(ry + 0.5) * lit;
    }

    // Cap. With no earlier frame to hold a peak from, it rides the loudest level within
    // a bar and a half, which is never below the bar and moves less than the bar does.
    float capLv  = spanLevel((barIdx - 1.5) / bars, (barIdx + 2.5) / bars, 8, kick);
    float capY   = barHeight(capLv, room) * res.y + CapWidth * 0.5 + 3.0;
    if (CellRows >= 1.0) capY = (floor(capY / rowPx) + 0.5) * rowPx;
    float capM   = saturate(CapWidth * 0.5 - abs(y - capY) + 0.5) * saturate(halfW - dx + 0.5)
                 * saturate(CapWidth);

    float3 lowC = spSrgbToLinear(BarColor.rgb);
    float3 topC = spSrgbToLinear(PeakColour.rgb);
    float3 bgC  = spSrgbToLinear(BgColor.rgb);

    // Colour follows height on the scale, so a loud bar reaches a colour a quiet one
    // never shows, and each bar brightens toward its tip.
    float  hN    = y / (room * res.y);
    float3 barC  = lerp(lowC, topC, smoothstep(0.08, 0.80, hN));
    barC        *= 0.45 + 0.85 * saturate(y / max(hPx, 1.0));
    // A soft highlight down the middle rounds the bar.
    barC        *= 1.0 + 0.30 * saturate(1.0 - dx / halfW);
    barC         = lerp(barC, barC * 1.7 + 0.12, beat);

    // Light thrown by the nearby bars, falling with the distance from each.
    float3 glow  = 0.0;
    float  reach = res.y * 0.016;
    [loop] for (int j = -8; j <= 8; ++j) {
        float  bi  = barIdx + float(j);
        // Past the centre of a mirrored display the neighbours are this side's own.
        float  bm  = (Mirror && bi < 0.0) ? -bi - 1.0 : bi;
        if (bm < 0.0 || bm >= bars) continue;
        float  h   = barHeight(spanLevel(bm / bars, (bm + 1.0) / bars, 3, kick), room) * res.y;
        float2 dv  = float2(max(abs(barPos - bi - 0.5) * barPx - halfW, 0.0), max(y - h, 0.0));
        float  d   = length(dv) / reach;
        float3 cc  = lerp(lowC, topC, smoothstep(0.08, 0.80, min(y, h) / (room * res.y)));
        glow += cc * (h / (room * res.y)) / (1.0 + d * d * 1.6);
    }
    // Wide pitches put fewer bars within reach, so the sum is taken per unit of width.
    glow *= GlowAmt * min(barPx / reach, 1.0) * 0.55 * (1.0 + beat);
    // Between the bars it is held down, or it would fill the gaps and join them up.
    glow *= lerp(1.0, 0.22, smoothstep(0.0, reach * 1.5, hPx - y));

    // The stage: dark, with a band of light along the baseline that swells with bass.
    float  band  = exp(-abs(uv.y - anchor) * 5.5);
    float  mid   = exp(-pow((uv.x - 0.5) * 1.7, 2.0));
    float3 bgRgb = bgC * (0.45 + 0.9 * band * mid) + lerp(lowC, topC, 0.25) * band * mid * (0.012 + bass * 0.22);

    float3 col = bgRgb + glow * refl;
    col = lerp(col, barC, inBar * refl);
    col = lerp(col, lerp(lerp(lowC, topC, smoothstep(0.08, 0.80, capY / (room * res.y))), 1.0.xxx, 0.55) * 1.3, capM * refl);
    col *= Exposure;

    // tanh, since the summed glow has no ceiling and has to keep its hue as it climbs.
    col = spLinearToSrgb(spTonemapTanh(col));
    col = spDither(col, input.pos.xy, 1.0 / 255.0);

    // Glow and cap keep their own share of alpha, so they survive over a transparent
    // background.
    float bgA   = BgColor.a  * BgOpacity;
    float barA  = BarColor.a * BarOpacity;
    float light = saturate(spLuma(glow) * refl * 2.0);
    float alpha = lerp(max(bgA, light * barA), max(barA, bgA * (1.0 - refl)), max(inBar, capM) * refl);

    return float4(saturate(col), saturate(alpha));
}
