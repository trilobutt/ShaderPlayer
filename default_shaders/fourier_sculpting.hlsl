/*{
    "SHADER_TYPE": "video",
    "DESCRIPTION": "Frequency-domain sculpting of the picture. Each filter is a mask in the Fourier plane, applied through its equivalent kernel: low-pass and high-pass keep one side of the cutoff, band-pass the detail around it, directional a wedge of orientations, annular a thin ring that leaves only ripples of one wavelength, and notch cuts that ring or a single direction of it out. Cutoff is a fraction of the finest detail the frame can hold. The three filters that isolate detail are multiplied back over the picture by Over Picture, or shown alone on grey. Show Spectrum swaps the output for a heat map of the energy the current band holds.",
    "INPUTS": [
        {"NAME": "filterMode",     "LABEL": "Filter Type",   "TYPE": "long",
         "VALUES": [0,1,2,3,4,5], "LABELS": ["Low-pass","High-pass","Band-pass","Directional","Annular","Notch"], "DEFAULT": 2},
        {"NAME": "cutoffFreq",     "LABEL": "Cutoff",        "TYPE": "float", "MIN": 0.02, "MAX": 1.0,   "STEP": 0.001, "DEFAULT": 0.11},
        {"NAME": "bandWidth",      "LABEL": "Bandwidth",     "TYPE": "float", "MIN": 0.01, "MAX": 0.5,   "STEP": 0.001, "DEFAULT": 0.35},
        {"NAME": "filterAngle",    "LABEL": "Angle (deg)",   "TYPE": "float", "MIN": 0.0,   "MAX": 360.0, "STEP": 1.0, "DEFAULT": 0.0},
        {"NAME": "angleWidth",     "LABEL": "Angle Width (deg)", "TYPE": "float", "MIN": 1.0, "MAX": 180.0, "STEP": 1.0, "DEFAULT": 30.0},
        {"NAME": "magnitudeGamma", "LABEL": "Magnitude Gamma", "TYPE": "float", "MIN": 0.1, "MAX": 3.0,   "STEP": 0.01, "DEFAULT": 1.0},
        {"NAME": "showSpectrum",   "LABEL": "Show Spectrum", "TYPE": "bool",  "DEFAULT": false},
        {"NAME": "Exposure",       "LABEL": "Exposure",      "TYPE": "float", "MIN": 0.1,   "MAX": 4.0,   "STEP": 0.01, "DEFAULT": 1.0},
        {"NAME": "BandGain",       "LABEL": "Band Gain",     "TYPE": "float", "MIN": 0.0,   "MAX": 6.0,   "STEP": 0.01, "DEFAULT": 2.2},
        {"NAME": "OverPicture",    "LABEL": "Over Picture",  "TYPE": "float", "MIN": 0.0,   "MAX": 1.0,   "STEP": 0.01, "DEFAULT": 1.0},
        {"NAME": "MixAmount",      "LABEL": "Mix",           "TYPE": "float", "MIN": 0.0,   "MAX": 1.0,   "STEP": 0.01, "DEFAULT": 1.0}
    ]
}*/

// A single pass cannot take the transform of the whole frame, and does not need to: a mask
// in the Fourier plane and a convolution with the mask's own transform are the same
// operation. A disc transforms to a Gaussian-like blur, a ring to the Bessel function J0,
// and a pair of opposite points to a cosine. One set of taps serves every kernel.
//
// Detail is carried as a ratio to its surroundings in linear light. A ratio is what the
// eye reads as contrast, it cannot go negative, and multiplying it back over the picture
// sharpens shadows and highlights by the same amount.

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

#define TAPS 96

// Bessel J0: the power series near the origin, the asymptotic form beyond it.
float besselJ0(float x) {
    float x2 = x * x;
    float nearOrigin = 1.0 + x2 * (-0.25 + x2 * (0.015625 - x2 * 0.000434));
    float farAway    = cos(x - SP_PI * 0.25) * sqrt(2.0 / (SP_PI * max(x, 0.5)));
    return x < 2.35 ? nearOrigin : farAway;
}

float3 fetchLinear(float2 uv) {
    return spSrgbToLinear(videoTexture.SampleLevel(videoSampler, uv, 0).rgb);
}

// The identity below the knee and asymptotic to 1 above it. The input is graded footage,
// and a scene-referred tonemap would regrade the parts of it the filter left alone.
float3 rollHighlights(float3 c, float knee) {
    float3 over = max(c - knee, 0.0);
    return min(c, knee) + (1.0 - knee) * over / (over + (1.0 - knee));
}

float4 main(PS_INPUT input) : SV_TARGET {
    float2 px   = 1.0 / videoResolution;
    float3 orig = fetchLinear(input.uv);

    // Cutoff 1 is the pixel grid's own limit, a wavelength of two pixels at 1080 lines;
    // the kernel scales with the frame so the look survives a change of resolution.
    float lines = videoResolution.y / 1080.0;
    float wave  = 2.0 / max(cutoffFreq, 0.02) * lines;      // wavelength in pixels
    float sigma = max(wave * 0.32, 0.35);
    float ratio = 1.0 + bandWidth * 6.0;                    // outer Gaussian over inner
    float ringK = SP_TAU / wave;
    float ringS = wave * lerp(1.1, 0.40, saturate(bandWidth * 2.0));   // a wider ring needs a shorter kernel

    float reach = 2.4 * sigma;
    if (filterMode == 2) reach = 2.2 * sigma * ratio;
    if (filterMode >= 4) reach = 2.3 * ringS;
    reach = min(reach, 90.0 * lines);

    float  fa   = radians(filterAngle);
    float2 axis = float2(cos(fa), sin(fa));
    float  halfW = radians(angleWidth) * 0.5;
    // One direction of the ring at a narrow angle, the whole of it at 180 degrees.
    float  allRound = smoothstep(40.0, 180.0, angleWidth);

    float3 accA = 0.0, accB = 0.0, accR = 0.0, accW = 0.0;
    float  wA = 0.0, wB = 0.0, wR = 0.0, wRabs = 0.0, wW = 0.0;

    // A golden-angle spiral, denser toward the middle, with each tap weighted by the area
    // it stands for.
    [loop] for (int i = 0; i < TAPS; ++i) {
        float  u = (float(i) + 0.5) / float(TAPS);
        float  r = reach * pow(u, 0.75);
        float  area = sqrt(u);
        float  a = float(i) * 2.39996323;
        float2 o = float2(cos(a), sin(a)) * r;
        float3 s = fetchLinear(input.uv + o * px);

        float gA = exp(-0.5 * r * r / (sigma * sigma)) * area;
        float gB = exp(-0.5 * r * r / (sigma * sigma * ratio * ratio)) * area;
        accA += s * gA;  wA += gA;
        accB += s * gB;  wB += gB;

        float gR  = exp(-0.5 * r * r / (ringS * ringS)) * area;
        float bas = filterMode == 5 ? lerp(cos(dot(o, axis) * ringK), besselJ0(r * ringK), allRound)
                                    : besselJ0(r * ringK);
        accR  += s * gR * bas;
        wR    += gR * bas;
        wRabs += gR * bas * bas;

        // Blurring along a wedge of directions keeps the detail that runs along it.
        float off = acos(clamp(abs(dot(o, axis)) / max(r, 1e-4), 0.0, 1.0));
        float gW  = exp(-0.5 * r * r / (sigma * sigma * 2.2)) * smoothstep(halfW + 0.12, max(halfW - 0.12, 0.0), off);
        accW += s * gW;  wW += gW;
    }

    float3 low  = accA / max(wA, 1e-5);
    float3 wide = accB / max(wB, 1e-5);
    // Zero response to a flat field, and unit response at the ring itself.
    float3 ring = (accR - low * wR) / max(wRabs, 1e-5);

    const float floorV = 0.004;       // keeps noise in the blacks from becoming contrast
    float3 band = 1.0;                // local contrast ratio held by the current band
    if (filterMode == 1)      band = (orig + floorV) / (low + floorV);
    else if (filterMode == 2) band = (low + floorV) / (wide + floorV);
    else if (filterMode >= 4) band = max(1.0 + ring / (low + floorV), 0.05);

    float3 result;
    if (filterMode == 0) {
        result = low;
    } else if (filterMode == 3) {
        // The narrowest wedges can miss every tap but the centre.
        result = (accW + orig * 0.5) / (wW + 0.5);
    } else if (filterMode == 5) {
        result = max(orig - ring, 0.0);
    } else {
        // Shared between the channels over the picture, so hues hold; per channel on grey,
        // where the colour of the detail is the thing to see.
        float  lumaBand = spLuma(band);
        float3 shown = pow(max(band, 0.05), BandGain) * 0.2140;       // linear value of display 0.5
        float3 over  = orig * pow(max(lumaBand, 0.05), BandGain);
        result = lerp(shown, over, OverPicture);
    }

    result = pow(max(result, 0.0), 1.0 / max(magnitudeGamma, 0.05));

    if (showSpectrum) {
        float3 held   = filterMode == 0 ? (orig + floorV) / (low + floorV)
                      : filterMode == 3 ? (orig + floorV) / (result + floorV) : band;
        float  energy = saturate(abs(log2(max(spLuma(held), 1e-3))) * 1.6);
        // Luminance rises all the way up the ramp, so brighter always means more.
        result = float3(0.004, 0.003, 0.02)
               + float3(0.10, 0.01, 0.22) * smoothstep(0.00, 0.35, energy)
               + float3(0.75, 0.05, 0.00) * smoothstep(0.20, 0.65, energy)
               + float3(0.15, 0.80, 0.55) * smoothstep(0.55, 1.00, energy);
    }

    result = rollHighlights(result * Exposure, 0.8);
    float3 col = spLinearToSrgb(lerp(orig, result, MixAmount));
    col = spDither(col, input.pos.xy, 1.0 / 255.0);
    return float4(saturate(col), 1.0);
}
