/*{
    "SHADER_TYPE": "audio",
    "DESCRIPTION": "A melt freezing into a polycrystal. Crystals nucleate one after another, grow as facets of N-fold symmetry, and stop where they meet, leaving grain boundaries. The lattice inside each grain is built the Fourier way, as a sum of N plane waves, so 8-fold and 12-fold give true quasi-crystals that never repeat, and each grain takes its colour from its orientation as it would between crossed polarisers. Bass pushes the growth front and lights it, mid frequencies strain the lattice spacing, and the spectrum lights the growth rings. Drive stands in for the music when there is none.",
    "INPUTS": [
        {"NAME": "bassLevel",       "LABEL": "Bass",           "TYPE": "audio",  "BAND": "bass"},
        {"NAME": "midLevel",        "LABEL": "Mid",            "TYPE": "audio",  "BAND": "mid"},
        {"NAME": "symmetryOrder",   "LABEL": "Symmetry",       "TYPE": "long",
         "VALUES": [2,3,4,6,8,12], "LABELS": ["2-fold","3-fold","4-fold","6-fold (hex)","8-fold","12-fold"], "DEFAULT": 6},
        {"NAME": "nucleationRate",  "LABEL": "Nucleation Rate","TYPE": "float",  "MIN": 0.1, "MAX": 4.0,  "STEP": 0.05, "DEFAULT": 2.0},
        {"NAME": "growthSpeed",     "LABEL": "Growth Speed",   "TYPE": "float",  "MIN": 0.1, "MAX": 3.0,  "STEP": 0.01, "DEFAULT": 1.0},
        {"NAME": "maxRadius",       "LABEL": "Max Radius",     "TYPE": "float",  "MIN": 0.1, "MAX": 1.5,  "STEP": 0.01, "DEFAULT": 0.6},
        {"NAME": "latticeSaturation","LABEL": "Saturation",    "TYPE": "float",  "MIN": 0.0, "MAX": 1.0,  "STEP": 0.01, "DEFAULT": 0.85},
        {"NAME": "displaciveNoise", "LABEL": "Displace Noise", "TYPE": "float",  "MIN": 0.0, "MAX": 0.5,  "STEP": 0.01, "DEFAULT": 0.08},
        {"NAME": "CrystalTint",     "LABEL": "Crystal Tint",   "TYPE": "color",  "DEFAULT": [1.0, 1.0, 1.0, 1.0]},
        {"NAME": "PaletteShift",    "LABEL": "Palette Shift",  "TYPE": "float",  "MIN": 0.0, "MAX": 1.0,  "STEP": 0.01, "DEFAULT": 0.0},
        {"NAME": "GlowAmount",      "LABEL": "Front Glow",     "TYPE": "float",  "MIN": 0.0, "MAX": 3.0,  "STEP": 0.01, "DEFAULT": 0.8},
        {"NAME": "Exposure",        "LABEL": "Exposure",       "TYPE": "float",  "MIN": 0.1, "MAX": 4.0,  "STEP": 0.01, "DEFAULT": 1.0},
        {"NAME": "VignetteAmt",     "LABEL": "Vignette",       "TYPE": "float",  "MIN": 0.0, "MAX": 1.0,  "STEP": 0.01, "DEFAULT": 0.35},
        {"NAME": "LatticeSize",     "LABEL": "Lattice Spacing","TYPE": "float",  "MIN": 0.01,"MAX": 0.15, "STEP": 0.001,"DEFAULT": 0.034},
        {"NAME": "LightAngle",      "LABEL": "Light Angle (deg)","TYPE": "float","MIN": 0.0, "MAX": 360.0,"STEP": 1.0,  "DEFAULT": 125.0},
        {"NAME": "Relief",          "LABEL": "Relief",         "TYPE": "float",  "MIN": 0.0, "MAX": 1.0,  "STEP": 0.01, "DEFAULT": 0.7},
        {"NAME": "Drive",           "LABEL": "Drive (no audio)","TYPE": "float", "MIN": 0.0, "MAX": 1.0,  "STEP": 0.01, "DEFAULT": 0.0},
        {"NAME": "HeatColour",      "LABEL": "Front Colour",   "TYPE": "color",  "DEFAULT": [1.0, 0.52, 0.16, 1.0]},
        {"NAME": "MeltColour",      "LABEL": "Melt Colour",    "TYPE": "color",  "DEFAULT": [0.05, 0.07, 0.13, 1.0]},
        {"NAME": "ZoningAmount",    "LABEL": "Growth Rings",   "TYPE": "float",  "MIN": 0.0, "MAX": 1.0,  "STEP": 0.01, "DEFAULT": 0.45}
    ]
}*/

// Every crystal measures the plane with its own faceted distance: the largest distance
// along any of its N growth directions. Subtracting how far the crystal has grown gives
// the time at which its front arrives, and the earliest arrival owns the pixel. Where two
// arrive together is the grain boundary, so facets, boundaries and the growth front are
// all read from the same two numbers.
//
// The lattice is a sum of cosines with a known gradient, which gives an exact surface
// normal and, with the wavelength known, an exact fade where it drops below the pixel.
//
// The bands are used as they arrive. Smoothing them needs a value that outlives the
// frame, and nothing here does.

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

float3 grainPalette(float t) {
    return max(spPalette(t + PaletteShift,
                         float3(0.48, 0.42, 0.50),
                         float3(0.46, 0.40, 0.44),
                         float3(1.0,  1.0,  1.0),
                         float3(0.56, 0.36, 0.14)), 0.0);
}

// Distance from the seed measured along the nearest of the N growth directions.
float facetDistance(float2 p, int n) {
    if (n == 2) return max(abs(p.x), abs(p.y) * 0.45);    // two-fold habit: a lath
    float sector = SP_TAU / float(n);
    float a = atan2(p.y, p.x);
    a -= sector * round(a / sector);
    return length(p) * cos(a);
}

float4 main(PS_INPUT input) : SV_TARGET {
    float2 p  = spAspectUV(input.uv, videoResolution) * float2(0.5, -0.5);   // y spans one unit
    float  ar = videoResolution.x / max(videoResolution.y, 1.0);
    float  px = 1.0 / max(videoResolution.y, 1.0);

    // Drive supplies a two-bar pulse at 120 bpm at the levels music reaches.
    float beatT = frac(time * 2.0);
    float bass  = bassLevel + Drive * 0.28 * exp(-beatT * 5.0);
    float mid   = midLevel  + Drive * (0.10 + 0.06 * sin(time * 1.7) + 0.05 * exp(-frac(time * 4.0) * 6.0));

    // One freezing: grow, hold, melt back, and start again from new seeds. The first is
    // joined part-way through.
    float cycle = time * growthSpeed / 36.0 + 0.24;
    float batch = floor(cycle);
    float ph    = cycle - batch;
    float melt  = smoothstep(0.88, 1.0, ph);
    int   count = clamp((int)round(nucleationRate * 5.0), 1, 20);

    float  best = 1e9, second = 1e9;      // earliest and next arrival
    float  id = 0.0, grown = 0.0;
    float2 local = 0.0;

    [loop] for (int i = 0; i < count; ++i) {
        // A low-discrepancy sequence spaces the seeds out; the hash roughens it.
        float2 h    = spHash22(float2(float(i) * 3.7 + 11.0, batch * 17.0 + 5.0));
        float2 seat = frac(float2(0.5, 0.5) + float(i) * float2(0.7548777, 0.5698403) + batch * 0.317);
        seat = (seat - 0.5 + (h - 0.5) * 0.14) * float2(ar, 1.0) * 1.05;

        float turn = h.x * SP_TAU / float(symmetryOrder);
        float cs = cos(turn), sn = sin(turn);
        float2 rp = p - seat;
        rp = float2(rp.x * cs - rp.y * sn, rp.x * sn + rp.y * cs);

        float birth = 0.05 + float(i) * 0.36 / float(count);
        float alive = smoothstep(birth - 0.05, birth, ph) * (1.0 - melt);
        float size  = maxRadius * saturate((ph - birth) / 0.55);
        // An unborn or melted seed sits far below the surface, so its glow is gone before
        // the seeds change places at the end of a freezing.
        size = size * (1.0 - melt) - 0.6 * (1.0 - alive);
        size += bass * 0.10 * alive;

        float d = facetDistance(rp, symmetryOrder) - size;
        if (d < best) { second = best; best = d; id = float(i) + h.y; local = rp; grown = size; }
        else          { second = min(second, d); }
    }

    // --- Lattice of the owning grain ---
    float spacing = LatticeSize * (1.0 + mid * 0.9);
    int   waves   = symmetryOrder == 3 ? 3 : max(symmetryOrder >> 1, 2);
    float stepA   = symmetryOrder == 2 ? SP_PI * 0.5 : SP_TAU / float(symmetryOrder);
    float field = 0.0, amp = 0.0;
    float2 grad = 0.0;
    [loop] for (int j = 0; j < waves; ++j) {
        float  a   = stepA * float(j);
        float2 dir = float2(cos(a), sin(a));
        float  k   = SP_TAU / spacing * (symmetryOrder == 2 && j == 1 ? 0.5 : 1.0);
        // Displacement is a slow drift in the phase of each wave: atoms leave their sites
        // while the diffraction order survives.
        float  slip = (noiseTexture.SampleLevel(noiseSampler, p * 0.55 + float2(j, j * 3) * 0.23 + time * 0.004, 0).r - 0.5)
                    * displaciveNoise * 22.0;
        // Three waves with no phase between them would make the 6-fold pattern.
        float  phase = dot(local, dir) * k + slip + (symmetryOrder == 3 ? SP_PI / 6.0 : 0.0);
        field += spBandLimitedCos(phase, k * px * 1.2);
        grad  -= dir * sin(phase);
        amp   += 1.0;
    }
    field /= amp;
    grad  /= amp;
    float fine = smoothstep(2.0, 5.0, spacing / px);       // relief needs pixels to live in

    float atom = smoothstep(0.05, 0.85, field);
    // Bring the gradient back out of the grain's own frame before lighting it.
    float turn0 = (spHash22(float2(floor(id) * 3.7 + 11.0, batch * 17.0 + 5.0)).x) * SP_TAU / float(symmetryOrder);
    float c0 = cos(turn0), s0 = sin(turn0);
    float2 g = float2(grad.x * c0 + grad.y * s0, -grad.x * s0 + grad.y * c0);

    float  la  = radians(LightAngle);
    float3 L   = normalize(float3(cos(la), sin(la), 0.85));
    float3 nrm = normalize(float3(-g * 1.6 * Relief * fine, 1.0));
    float  diff = saturate(dot(nrm, L)) / 0.65;
    float  spec = pow(saturate(dot(nrm, normalize(L + float3(0.0, 0.0, 1.0)))), 40.0);

    // --- Grain colour ---
    // Each grain tilts its own way, so each catches the light at its own strength.
    float  tilt   = frac(id * 7.77);
    float  hue    = frac(floor(id) * 0.381966 + batch * 0.21) * 0.8;
    float  depth  = saturate((best + grown) / max(grown, 1e-3));           // 0 at the seed, 1 at the front
    float3 tintLin = spSrgbToLinear(CrystalTint.rgb);
    float3 grain  = grainPalette(hue + field * 0.07 + depth * 0.10 + time * 0.006);
    grain = lerp(spLuma(grain).xxx, grain, latticeSaturation) * tintLin;

    // Growth rings: composition bands laid down as the front moved out, parallel to the
    // facets that made them.
    float ringP = (best + grown) / max(LatticeSize * 1.9, 1e-4) * SP_TAU;
    float ring  = 0.5 + 0.5 * spBandLimitedCos(ringP, SP_TAU * px / max(LatticeSize * 1.9, 1e-4));

    float bin   = saturate(depth * 0.35 + 0.004);
    float specV = spectrumTexture.SampleLevel(videoSampler, float2(bin, 0.5), 0).r
                + Drive * 0.35 * exp(-depth * 4.0) * exp(-beatT * 3.0);

    float3 solid = grain * (0.10 + 0.90 * atom) * lerp(1.0, diff, Relief)
                 * lerp(0.55, 1.35, tilt)
                 * lerp(1.0, 0.35 + 0.95 * ring, ZoningAmount);
    solid += (0.35 + 0.65 * grain) * spec * Relief * fine * (0.25 + 0.5 * tilt);
    solid += grain * atom * min(specV, 1.5) * 1.4;

    // --- Boundaries, front and melt ---
    float edge   = (second - best) * 0.5;
    float groove = smoothstep(0.0, max(px * 2.2, LatticeSize * 0.16), edge);
    solid *= 0.12 + 0.88 * groove;
    float lip = exp(-abs(edge - LatticeSize * 0.22) / max(LatticeSize * 0.06, px));
    solid += grain * lip * 0.35;

    float swirl = noiseTexture.SampleLevel(noiseSampler, p * 0.45 + float2(time * 0.006, -time * 0.004), 0).r;
    float curl  = noiseTexture.SampleLevel(noiseSampler, p * 0.9 + swirl * 0.35, 0).r;
    float3 heatLin = spSrgbToLinear(HeatColour.rgb);
    float3 liquid  = spSrgbToLinear(MeltColour.rgb) * (0.45 + 1.4 * curl);

    // Freezing gives off heat, so the melt beside a front is the brightest part of it.
    float ahead = max(best, 0.0);
    float hot   = 0.55 + bass * 5.0;
    liquid += heatLin * GlowAmount * hot * (0.55 * exp(-ahead * 26.0) + 0.14 * exp(-ahead * 6.0)) * (0.7 + 0.6 * curl);

    float solidity = saturate(0.5 - best / px * 0.7);
    float3 col = lerp(liquid, solid, solidity);
    float seam = 0.0035 / (abs(best) + 0.0035);
    col += heatLin * seam * seam * GlowAmount * hot * 1.6;
    col += heatLin * exp(-max(-best, 0.0) * 30.0) * solidity * GlowAmount * hot * 0.18;

    col *= Exposure;
    col *= spVignette(input.uv, VignetteAmt, 0.85);

    col = spLinearToSrgb(spTonemapTanh(col));
    col = spDither(col, input.pos.xy, 1.0 / 255.0);
    return float4(saturate(col), 1.0);
}
