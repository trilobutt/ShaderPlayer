/*{
  "SHADER_TYPE": "generative",
  "DESCRIPTION": "Turing patterns of the kind the Gray-Scott reaction produces, synthesised directly from the spacing and phase of the pattern rather than integrated step by step. Feed and Kill choose the form by their distance from the reaction's extinction curve, so the values quoted for the real system hold: near 0.055 / 0.062 worms and labyrinth, near 0.037 / 0.065 spots, near 0.039 / 0.058 holes. Feed also sets the spacing. The surface is lit as a raised relief, and Drift Across Frame lets one form pass into another across the picture.",
  "INPUTS": [
    { "NAME": "FeedRate",    "TYPE": "float", "MIN": 0.01, "MAX": 0.1,  "DEFAULT": 0.055, "STEP": 0.001,  "LABEL": "Feed Rate (F)" },
    { "NAME": "KillRate",    "TYPE": "float", "MIN": 0.04, "MAX": 0.07, "DEFAULT": 0.062, "STEP": 0.0005, "LABEL": "Kill Rate (k)" },
    { "NAME": "AnimSpeed",   "TYPE": "float", "MIN": 0.0,  "MAX": 2.0,  "DEFAULT": 0.5,   "STEP": 0.01, "LABEL": "Anim Speed" },
    { "NAME": "ColourMap",   "TYPE": "long",  "VALUES": [0,1,2,3,4], "LABELS": ["Blue","Fire","Mint","Grey","Custom"], "DEFAULT": 4, "LABEL": "Colour Map" },
    { "NAME": "Detail",      "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "DEFAULT": 0.35,  "STEP": 0.01, "LABEL": "Detail" },
    { "NAME": "RidgeGlow",   "TYPE": "float", "MIN": 0.0,  "MAX": 2.0,  "DEFAULT": 0.35,  "STEP": 0.01, "LABEL": "Ridge Glow" },
    { "NAME": "Exposure",    "TYPE": "float", "MIN": 0.1,  "MAX": 4.0,  "DEFAULT": 1.0,   "STEP": 0.05, "LABEL": "Exposure" },
    { "NAME": "VignetteAmt", "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "DEFAULT": 0.35,  "STEP": 0.01, "LABEL": "Vignette" },
    { "NAME": "PatternScale","TYPE": "float", "MIN": 0.3,  "MAX": 3.0,  "DEFAULT": 1.0,   "STEP": 0.05, "LABEL": "Pattern Scale" },
    { "NAME": "FrameDrift",  "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "DEFAULT": 0.6,  "STEP": 0.01, "LABEL": "Drift Across Frame" },
    { "NAME": "ReliefAmt",   "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "DEFAULT": 0.7,   "STEP": 0.01, "LABEL": "Relief" },
    { "NAME": "LightAngle",  "TYPE": "float", "MIN": 0.0,  "MAX": 360.0,"DEFAULT": 125.0, "STEP": 1.0,  "LABEL": "Light Angle" },
    { "NAME": "LowColour",   "TYPE": "color",             "DEFAULT": [0.05, 0.07, 0.16, 1.0], "LABEL": "Custom Low Colour" },
    { "NAME": "MidColour",   "TYPE": "color",             "DEFAULT": [0.72, 0.10, 0.16, 1.0], "LABEL": "Custom Mid Colour" },
    { "NAME": "HighColour",  "TYPE": "color",             "DEFAULT": [1.0, 0.80, 0.52, 1.0],  "LABEL": "Custom High Colour" }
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

// The pattern is phasor noise: scattered wave packets of one wavelength are summed as a
// complex number, and only the phase of the sum is kept. That gives stripes of constant
// width and height with the forks and dead ends a reacting system leaves behind. A second
// wave set at sixty degrees to the first locks with it into hexagonally packed spots.

// Five-stop ramp with smooth joins, in linear light.
float3 ramp5(float t, float3 k0, float3 k1, float3 k2, float3 k3, float3 k4) {
    float  s = saturate(t) * 4.0;
    float3 c = lerp(k0, k1, smoothstep(0.0, 1.0, s));
    c = lerp(c, k2, smoothstep(1.0, 2.0, s));
    c = lerp(c, k3, smoothstep(2.0, 3.0, s));
    return lerp(c, k4, smoothstep(3.0, 4.0, s));
}

float3 colourMap(float u) {
    float3 c;
    if (ColourMap == 0) {
        c = ramp5(u, float3(0.000, 0.000, 0.007), float3(0.000, 0.010, 0.100),
                     float3(0.000, 0.033, 0.790), float3(0.200, 0.450, 0.950),
                     float3(0.600, 0.890, 1.000));
    } else if (ColourMap == 1) {
        c = ramp5(u, float3(0.000, 0.000, 0.000), float3(0.100, 0.000, 0.000),
                     float3(0.450, 0.010, 0.000), float3(1.000, 0.210, 0.000),
                     float3(1.000, 1.000, 0.600));
    } else if (ColourMap == 2) {
        c = ramp5(u, float3(0.000, 0.004, 0.019), float3(0.000, 0.080, 0.140),
                     float3(0.000, 0.376, 0.448), float3(0.250, 0.700, 0.680),
                     float3(0.690, 1.000, 0.890));
    } else if (ColourMap == 3) {
        // An even ramp to the eye, so it is even in the encoding.
        c = spSrgbToLinear(saturate(u).xxx);
    } else {
        float3 lo = spSrgbToLinear(LowColour.rgb);
        float3 mi = spSrgbToLinear(MidColour.rgb);
        float3 hi = spSrgbToLinear(HighColour.rgb);
        c = ramp5(u, lo * 0.4, lo, mi, lerp(mi, hi, 0.6), hi);
    }
    return c;
}

// Turns a complex sum and its gradient into a unit-amplitude cosine and sine with the
// gradient of the phase. eps rounds off the singular points, where the phase is undefined.
void phasorResolve(float2 z, float4 dz, out float2 cs, out float2 gradPhase) {
    float m2 = dot(z, z) + 0.02;
    cs = z * rsqrt(m2);
    gradPhase = (z.x * dz.zw - z.y * dz.xy) / m2;
}

float4 main(PS_INPUT input) : SV_TARGET {
    float2 res = max(videoResolution, 1.0);
    float  t   = time * AnimSpeed;

    // --- Regime ---
    // Distance of k from the curve on which the pattern-forming state appears,
    // 4 (F + k)^2 = F. Above it the reaction starves and only isolated spots survive,
    // below it the active state fills in and leaves holes.
    float  kCrit = 0.5 * sqrt(FeedRate) - FeedRate;
    float2 c     = (input.uv - 0.5) * float2(res.x / res.y, 1.0);
    float  drift = sin(c.x * 2.1 + t * 0.05) * 0.6 + sin(c.y * 2.7 - c.x * 1.3 - t * 0.037 + 1.0) * 0.5;
    float  delta = (KillRate - kCrit) * 1000.0 + FrameDrift * drift * 5.5;

    float spots = smoothstep(1.0, 4.5, delta) + smoothstep(-0.3, -1.6, delta);
    float level = clamp(delta * ((delta < 0.0) ? 0.17 : 0.13), -0.75, 0.80);         // threshold of the pattern
    float sgn0  = (delta < 0.0) ? -1.0 : 1.0;

    // --- Phasor sum ---
    // p is in wavelengths. The spacing shortens as Feed rises, as it does in the reaction.
    float  waves = (9.0 + 130.0 * FeedRate) / PatternScale;
    float2 p     = c * waves + 40.0;
    const float cellS = 1.90;                               // packet spacing, wavelengths
    const float decay = 0.36;                               // packet falloff
    float2 base = floor(p / cellS);

    float2 zA = 0.0, zB = 0.0;
    float4 dA = 0.0, dB = 0.0;
    [loop]
    for (int y = -2; y <= 2; y++) {
        [loop]
        for (int x = -2; x <= 2; x++) {
            float2 id  = base + float2(x, y);
            float3 h   = spHash33(float3(id, 3.0));
            float  ph  = h.z * SP_TAU;
            float2 ctr = (id + 0.5 + 0.42 * float2(cos(ph + t * 0.35), sin(ph * 1.7 + t * 0.29))) * cellS;
            float2 d   = p - ctr;
            float  d2  = dot(d, d);
            if (d2 > 15.0) continue;
            float  g   = exp(-decay * d2) - 0.0045;

            // Wave direction from a slow, smooth field, so neighbouring packets nearly
            // agree and the stripes run and turn instead of breaking up.
            float2 s   = ctr * (1.3 / 9.0);
            float  th  = 2.2 * sin(s.x + 1.7 * sin(s.y * 0.8 + t * 0.06))
                       + 2.0 * sin(s.y * 1.1 - 1.3 * sin(s.x * 0.7 - t * 0.05) + 2.0)
                       + (h.x - 0.5) * 0.7;
            float2 kA  = float2(cos(th), sin(th)) * SP_TAU;
            float2 kB  = float2(cos(th + SP_PI / 3.0), sin(th + SP_PI / 3.0)) * SP_TAU;
            float  aA  = dot(d, kA) + h.y * SP_TAU;
            float  aB  = dot(d, kB) + frac(h.y * 7.0 + h.x) * SP_TAU;

            float2 csA = float2(cos(aA), sin(aA)), csB = float2(cos(aB), sin(aB));
            zA += g * csA;
            zB += g * csB;
            float2 e = -2.0 * decay * d;
            dA += g * float4(e * csA.x - kA * csA.y, e * csA.y + kA * csA.x);
            dB += g * float4(e * csB.x - kB * csB.y, e * csB.y + kB * csB.x);
        }
    }

    float2 a, b, ga, gb;
    phasorResolve(zA, dA, a, ga);
    phasorResolve(zB, dB, b, gb);

    // Third wave: the difference of the first two, which is what a hexagonal lattice is.
    float2 cD = float2(a.x * b.x + a.y * b.y, b.y * a.x - b.x * a.y);

    // The second and third waves fade in from nothing, so stripes break into spots or close
    // up into holes without a seam. The sign on the third decides which.
    float  norm  = 1.0 / (1.0 + spots);
    float  field = (a.x + spots * (b.x + sgn0 * cD.x)) * norm + sgn0 * spots * 0.2;
    float2 gF    = -(a.y * ga + spots * (b.y * gb + sgn0 * cD.y * (gb - ga))) * norm;

    // --- Surface ---
    float px    = waves / res.y;
    float foot  = length(gF) * px;
    float over  = field - level;
    // Rounded shoulders: height saturates, so ridges and spots have flat-topped, steep-sided
    // profiles like the concentration they stand for.
    float width = 0.75;
    float hgt   = smoothstep(-width - foot, width + foot, over);
    float slope = 6.0 * hgt * (1.0 - hgt) / (2.0 * (width + foot));

    // Fine secondary ripple inside the ridges and troughs.
    float fine = spBandLimitedCos(over * 15.0, foot * 15.0) * Detail;
    float u    = saturate(hgt * (0.92 + 0.08 * fine) + fine * 0.05);

    float3 col = colourMap(0.08 + 0.84 * u);

    float  la = radians(LightAngle);
    float3 l  = normalize(float3(cos(la), -sin(la), 0.85));
    float3 n  = normalize(float3(-gF * slope * 0.40 * ReliefAmt, 1.0));
    float3 hv = normalize(l + float3(0.0, 0.0, 1.0));
    float  diff = saturate(dot(n, l)) / l.z;
    float  spec = pow(saturate(dot(n, hv)), 50.0) - pow(hv.z, 50.0);
    // Troughs sit in the shade of the ridges beside them.
    float  occl = lerp(1.0, 0.45 + 0.55 * hgt, ReliefAmt);
    col *= lerp(1.0, 0.15 + 0.85 * diff, ReliefAmt) * occl;
    col += max(spec, 0.0) * ReliefAmt * 0.45 * (0.4 + colourMap(0.95));

    // Light along the front itself, where the reaction is running.
    float front = exp(-min(over * over * 28.0, 40.0));
    col += colourMap(0.8) * front * RidgeGlow * 0.6;

    col *= Exposure * 1.25;
    col *= spVignette(input.uv, VignetteAmt, 0.85);
    col = spLinearToSrgb(spTonemapTanh(col));
    col = spDither(col, input.pos.xy, 1.0 / 255.0);
    return float4(saturate(col), 1.0);
}
