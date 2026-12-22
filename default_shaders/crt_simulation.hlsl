/*{
  "SHADER_TYPE": "video",
  "DESCRIPTION": "Cathode ray tube emulation: barrel curvature, a shadow, slot or Trinitron phosphor mask, scanlines tied to a fixed line count with a beam that swells in the highlights, phosphor bloom, defocus, and two kinds of colour misregistration (horizontal gun misconvergence and radial lens dispersion). Everything between the video fetch and the output runs in linear light, so bloom adds like emitted light. Mask and scanlines fade to an even dim where they are finer than the output can show.",
  "INPUTS": [
    { "NAME": "Curvature",           "TYPE": "point2d", "MIN": 0.0, "MAX": 1.0, "DEFAULT": [0.5, 0.5], "LABEL": "Curvature H/V" },
    { "NAME": "Vignette",            "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "STEP": 0.01, "DEFAULT": 0.5,   "LABEL": "Vignette" },
    { "NAME": "MaskType",            "TYPE": "long",  "VALUES": [0,1,2], "LABELS": ["Shadow","Slot","Trinitron"], "DEFAULT": 0, "LABEL": "Mask Type" },
    { "NAME": "MaskScale",           "TYPE": "float", "MIN": 0.5,  "MAX": 6.0,  "STEP": 0.05, "DEFAULT": 1.5,   "LABEL": "Mask Scale" },
    { "NAME": "ScanlineStr",         "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "STEP": 0.01, "DEFAULT": 0.5,   "LABEL": "Scanline Strength" },
    { "NAME": "ScanlineCount",       "TYPE": "long",  "VALUES": [240,480,576,720], "LABELS": ["240 (arcade)","480 (NTSC)","576 (PAL)","720"], "DEFAULT": 240, "LABEL": "Scanlines" },
    { "NAME": "ScanlineTint",        "TYPE": "color", "DEFAULT": [1.0, 1.0, 1.0, 1.0], "LABEL": "Scanline Tint" },
    { "NAME": "BloomAmount",         "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "STEP": 0.01, "DEFAULT": 0.35,  "LABEL": "Bloom" },
    { "NAME": "BloomThreshold",      "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "STEP": 0.01, "DEFAULT": 0.6,   "LABEL": "Bloom Threshold" },
    { "NAME": "BloomRadius",         "TYPE": "float", "MIN": 0.0,  "MAX": 40.0, "STEP": 0.5,  "DEFAULT": 12.0,  "LABEL": "Bloom Radius (px)" },
    { "NAME": "BleedStrength",       "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "STEP": 0.01, "DEFAULT": 0.3,   "LABEL": "Colour Bleed" },
    { "NAME": "ChromaticAberration", "TYPE": "float", "MIN": 0.0,  "MAX": 8.0,  "STEP": 0.1,  "DEFAULT": 0.0,   "LABEL": "Chromatic Aberration (px)" },
    { "NAME": "BlurAmount",          "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "STEP": 0.01, "DEFAULT": 0.0,   "LABEL": "Defocus" },
    { "NAME": "BlurRadius",          "TYPE": "float", "MIN": 0.0,  "MAX": 8.0,  "STEP": 0.1,  "DEFAULT": 2.0,   "LABEL": "Defocus Radius (px)" },
    { "NAME": "Exposure",            "TYPE": "float", "MIN": 0.5,  "MAX": 4.0,  "STEP": 0.05, "DEFAULT": 1.6,   "LABEL": "Exposure" },
    { "NAME": "MaskStr",             "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "STEP": 0.01, "DEFAULT": 0.75,  "LABEL": "Mask Strength" },
    { "NAME": "TintAmt",             "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "STEP": 0.01, "DEFAULT": 1.0,   "LABEL": "Scanline Tint Amount" },
    { "NAME": "BeamSwell",           "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "STEP": 0.01, "DEFAULT": 0.5,   "LABEL": "Highlight Beam Swell" },
    { "NAME": "MixAmt",              "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "STEP": 0.01, "DEFAULT": 1.0,   "LABEL": "Mix" }
  ]
}*/

// Everything between the video fetch and the output runs in linear light, because
// each stage is either emitted light multiplied by a transmission factor or light
// adding to light.
//
// Scanlines follow a line count, not the output resolution: a tube has a fixed
// number of lines however large it is. They and the mask are sums of cosines, each
// attenuated by its own average over the pixel, so a pattern near the pixel pitch
// settles to an even dim instead of beating against the grid.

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

// Tube curvature. Edge-weighted rather than radial: the horizontal displacement is
// driven by |y| and the vertical by |x|, so the picture stays flat along both centre
// lines and bows toward the corners, as a tube does. A k*r^2 lens term bulges the
// middle of every edge as hard as the corners. kCurveDiv sets the bow at full slider.
static const float kCurveDiv = 1.6;

float2 crtCurve(float2 uv, float2 amount) {
    float2 p = uv * 2.0 - 1.0;
    float2 warp = abs(p.yx) * (amount / kCurveDiv);
    p += p * warp * warp;
    return p * 0.5 + 0.5;
}

// Linear-light fetch, masked to the source image: a tap landing off the picture
// contributes nothing, where clamp addressing would smear the edge texel outward.
// w is the footprint of the tube edge, measured once in main.
float3 fetchLin(float2 uv, float w) {
    float3 c = videoTexture.SampleLevel(videoSampler, uv, 0).rgb;
    float2 d = abs(uv - 0.5) * 2.0;
    float  inside = 1.0 - smoothstep(1.0 - w, 1.0 + w, max(d.x, d.y));
    return spSrgbToLinear(c) * inside;
}

// One beam sample: the three guns do not land in the same place, so each channel
// comes from its own offset. Both misregistration terms are folded into rOff and
// bOff by the caller, which keeps a sample at three fetches however many of them
// are switched on.
float3 fetchBeam(float2 uv, float2 rOff, float2 bOff, float w) {
    return float3(fetchLin(uv + rOff, w).r,
                  fetchLin(uv,        w).g,
                  fetchLin(uv + bOff, w).b);
}

// A cosine and its second harmonic, each attenuated over the footprint w (radians).
// The harmonic squares the wave up into a stripe with a flat top.
float3 stripeWave(float3 x, float w) {
    float a1 = spBandLimitedCos(0.0, w);
    float a2 = spBandLimitedCos(0.0, 2.0 * w);
    return 0.5 + 0.58 * cos(x) * a1 + 0.12 * cos(2.0 * x) * a2;
}

// Phosphor mask at m, in phosphor widths (one R/G/B triad per 3 units). w is one
// output pixel in the same units. The mean of every pattern is 0.5 whatever w is,
// so the picture keeps its brightness as the mask dissolves.
float3 phosphorMask(float2 m, float2 w, int mtype) {
    const float3 kPhase = float3(0.0, 1.0, 2.0) * SP_TAU / 3.0;
    float  kx = SP_TAU / 3.0;

    if (mtype == 0) {
        // Shadow mask: each colour is a triangular lattice of dots, the sum of three
        // plane waves 60 degrees apart, and the three lattices interleave.
        float  ky = kx * 0.57735;
        float3 a  = kx * m.x - kPhase;
        float  b  = ky * m.y;
        float3 waves = cos(a + b) * spBandLimitedCos(0.0, kx * w.x + ky * w.y)
                     + cos(a - b) * spBandLimitedCos(0.0, kx * w.x + ky * w.y);
        // The third wave runs along y only, so it carries no colour phase.
        waves += cos(2.0 * b) * spBandLimitedCos(0.0, 2.0 * ky * w.y);
        return max(0.5 + waves * 0.36, 0.0);
    }

    float3 xs = kx * m.x - kPhase;
    if (mtype == 1) {
        // Slot mask: stripes broken by a bridge every six units, and alternate
        // triads carry their bridges half a period apart. The offset is written as a
        // product of waves so no column edge has a jump to alias.
        float  bridge = cos(SP_TAU * m.y / 6.0) * spBandLimitedCos(0.0, SP_TAU * w.y / 6.0)
                      * sin(SP_PI * m.x / 3.0) * spBandLimitedCos(0.0, SP_PI * w.x / 3.0);
        return max(stripeWave(xs, kx * w.x) * (1.0 + 0.55 * bridge), 0.0);
    }

    // Trinitron aperture grille: unbroken vertical stripes.
    return max(stripeWave(xs, kx * w.x), 0.0);
}

float4 main(PS_INPUT input) : SV_TARGET {
    float2 uv = input.uv;

    float2 warpUV = crtCurve(uv, Curvature);

    float2 texel = 1.0 / max(videoResolution, 1.0);

    // Tube edge, filtered over its own footprint, which every fetch below reuses.
    float2 edgeDist = abs(warpUV - 0.5) * 2.0;
    float  edgeMax  = max(edgeDist.x, edgeDist.y);
    float  ew       = max(fwidth(edgeMax), 1e-5);
    float  border   = 1.0 - smoothstep(1.0 - ew, 1.0 + ew, edgeMax);

    // BleedStrength is horizontal beam misconvergence, a property of the guns and so
    // the same everywhere on the tube. ChromaticAberration splits the channels along
    // the radius from the screen centre.
    float  bleedAmt = BleedStrength * 0.003;
    float2 fromMid  = (uv - 0.5) * videoResolution;
    float2 caDir    = fromMid * rsqrt(max(dot(fromMid, fromMid), 1e-6));
    float2 caOff    = caDir * ChromaticAberration * texel;
    float2 rOff     = float2(-bleedAmt, 0.0) + caOff;
    float2 bOff     = float2( bleedAmt, 0.0) - caOff;

    float3 col = fetchBeam(warpUV, rOff, bOff, ew);

    // Defocus: a beam that is not sharply converged on the phosphor, as a 4-tap
    // cross in linear light. It runs before the bloom so a defocused tube blooms
    // from the softened image, which is the order the two happen in physically.
    if (BlurAmount > 1e-3) {
        float2 blurStep = BlurRadius * texel;
        float3 blurSum = fetchBeam(warpUV + float2(blurStep.x, 0.0), rOff, bOff, ew)
                       + fetchBeam(warpUV - float2(blurStep.x, 0.0), rOff, bOff, ew)
                       + fetchBeam(warpUV + float2(0.0, blurStep.y), rOff, bOff, ew)
                       + fetchBeam(warpUV - float2(0.0, blurStep.y), rOff, bOff, ew);
        col = lerp(col, blurSum * 0.25, BlurAmount);
    }

    // Phosphor bloom: light above the threshold leaves one phosphor and lands on its
    // neighbours. A golden-angle disc rotated per pixel, so sixteen taps cover a wide
    // radius as fine grain with no ring or box in it.
    if (BloomAmount > 1e-3) {
        float  spin = spIGN(input.pos.xy) * SP_TAU;
        float3 bloomCol = 0.0;
        float  bloomW   = 0.0;
        float  knee     = spSrgbToLinear(BloomThreshold.xxx).x;
        [unroll]
        for (int i = 0; i < 16; ++i) {
            float  r = sqrt((float(i) + 0.5) / 16.0);
            float  a = float(i) * 2.399963 + spin;
            float  g = exp(-2.0 * r * r);
            float3 c = fetchLin(warpUV + float2(cos(a), sin(a)) * r * BloomRadius * texel, ew);
            float  l = spLuma(c);
            bloomCol += c * (max(l - knee, 0.0) / max(l, 1e-4)) * g;
            bloomW   += g;
        }
        col += bloomCol / bloomW * BloomAmount * 2.0;
    }

    // Scanlines: one dark gap per line. A brighter beam is a wider one, so the gap
    // closes in the highlights.
    float scanPhase = warpUV.y * float(ScanlineCount) * SP_TAU;
    float scanW     = max(fwidth(scanPhase), 1e-5);
    float scan      = 0.5 - 0.5 * spBandLimitedCos(scanPhase, scanW);
    float gap       = ScanlineStr * scan
                    * (1.0 - BeamSwell * smoothstep(0.1, 0.9, sqrt(saturate(spLuma(col)))));
    col *= 1.0 - gap;
    // The tint colours the gaps between the lines, as a single-phosphor tube does.
    col *= lerp(1.0.xxx, spSrgbToLinear(ScanlineTint.rgb), gap * ScanlineTint.a * TintAmt);

    float2 maskUV = warpUV * videoResolution / max(MaskScale, 0.01);
    float2 maskW  = max(fwidth(maskUV), 1e-4);
    col *= lerp(1.0.xxx, phosphorMask(maskUV, maskW, MaskType), MaskStr);

    // Corner falloff: a fifth power of the larger axis distance is flat to within a
    // percent across the middle of the tube and drops in the last tenth, which is
    // what separates a tube's corner shadowing from a lens vignette.
    float2 vDist = abs(uv * 2.0 - 1.0) * 0.25;
    float  vOff  = max(vDist.x, vDist.y);
    float  vOff2 = vOff * vOff;
    float  vig   = max(0.0, 1.0 - Vignette * 300.0 * vOff2 * vOff2 * vOff);

    col *= border * vig * Exposure;

    // The mask and scanlines take a large bite out of the average level and Exposure
    // puts it back, which drives the highlights past white for the tonemap to roll.
    col = spTonemapACES(col);

    float3 orig = spSrgbToLinear(videoTexture.SampleLevel(videoSampler, uv, 0).rgb);
    col = spLinearToSrgb(lerp(orig, col, MixAmt));

    col = spDither(col, input.pos.xy, 1.0 / 255.0);

    return float4(saturate(col), 1.0);
}
