/*{
    "DESCRIPTION": "Newton's method for f(z) = z^n - 1, iterated per pixel and coloured by which of the n roots it converges to. The convergence rate is read as a height and lit from one side, so each basin is carved into shells that crowd together at its boundary. Those boundaries are the Julia set of the Newton map: every point of one touches all n basins, which is what strings the petals into chains.",
    "SHADER_TYPE": "generative",
    "INPUTS": [
        { "NAME": "RootColour1", "LABEL": "Root 1 Colour",     "TYPE": "color", "DEFAULT": [0.80,0.09,0.13,1.0] },
        { "NAME": "RootColour2", "LABEL": "Root 2 Colour",     "TYPE": "color", "DEFAULT": [0.96,0.62,0.10,1.0] },
        { "NAME": "RootColour3", "LABEL": "Root 3 Colour",     "TYPE": "color", "DEFAULT": [0.04,0.46,0.52,1.0] },
        { "NAME": "RootColour4", "LABEL": "Root 4 Colour",     "TYPE": "color", "DEFAULT": [0.94,0.88,0.74,1.0] },
        { "NAME": "RootColour5", "LABEL": "Root 5 Colour",     "TYPE": "color", "DEFAULT": [0.13,0.20,0.55,1.0] },
        { "NAME": "RootColour6", "LABEL": "Root 6 Colour",     "TYPE": "color", "DEFAULT": [0.52,0.12,0.38,1.0] },
        { "NAME": "Degree",      "LABEL": "Polynomial Degree", "TYPE": "long",
          "VALUES": [2,3,4,5,6], "LABELS": ["2","3","4","5","6"], "DEFAULT": 5 },
        { "NAME": "ZoomN",       "LABEL": "View Size",         "TYPE": "float", "DEFAULT": 0.8, "MIN": 0.1,"MAX": 5.0, "STEP": 0.05 },
        { "NAME": "Damping",     "LABEL": "Relaxation",        "TYPE": "float", "DEFAULT": 1.0, "MIN": 0.1,"MAX": 2.0, "STEP": 0.01 },
        { "NAME": "MaxIterN",    "LABEL": "Max Iterations",    "TYPE": "long",
          "VALUES": [8,16,32,48,64,128], "LABELS": ["8","16","32","48","64","128"], "DEFAULT": 48 },
        { "NAME": "AnimSpeedN",  "LABEL": "Animate Speed",     "TYPE": "float", "DEFAULT": 0.04,"MIN": 0.0,"MAX": 0.5, "STEP": 0.01 },
        { "NAME": "AudioAmount", "LABEL": "Audio Amount",      "TYPE": "float", "DEFAULT": 0.5, "MIN": 0.0,"MAX": 1.0, "STEP": 0.01 },
        { "NAME": "Exposure",    "LABEL": "Exposure",          "TYPE": "float", "DEFAULT": 1.0, "MIN": 0.1,"MAX": 4.0, "STEP": 0.01 },
        { "NAME": "VignetteAmt", "LABEL": "Vignette",          "TYPE": "float", "DEFAULT": 0.35,"MIN": 0.0,"MAX": 1.0, "STEP": 0.01 },
        { "NAME": "BassIn",      "LABEL": "Bass",              "TYPE": "audio", "BAND": "bass" },
        { "NAME": "MidIn",       "LABEL": "Mid",               "TYPE": "audio", "BAND": "mid"  },
        { "NAME": "BeatIn",      "LABEL": "Beat",              "TYPE": "audio", "BAND": "beat" }
    ]
}*/

// Six explicit root colours plus the numeric controls fill the 32-float uniform block
// exactly, so the degree tops out at 6 and the lighting has no controls of its own.
//
// The relief comes from the derivative of the whole orbit, carried alongside z. With e
// the remaining error, log|e| is a potential over the plane whose gradient is
// conj((dz/dz0) / e): its direction is continuous across iteration counts and gives a
// surface normal without any screen-space derivative.
//
// The basin boundary holds detail at every scale, so each pixel averages four samples
// in linear light.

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

float2 cmul(float2 a, float2 b) {
    return float2(a.x * b.x - a.y * b.y, a.x * b.y + a.y * b.x);
}

float2 cdiv(float2 a, float2 b) {
    return float2(dot(a, b), a.y * b.x - a.x * b.y) / max(dot(b, b), 1e-20);
}

static const float kStop = 1e-3;   // error at which the orbit counts as arrived

float3 shadePoint(float2 z, int degree, float relax, int maxIter) {
    float2 dz   = float2(1.0, 0.0);
    float2 e    = float2(1.0, 0.0);
    float  trap = 1e9;                 // closest approach to the pole at the origin
    float  n    = float(degree);
    int    ni   = 0;

    [loop] for (ni = 0; ni < maxIter; ++ni) {
        // z^(n-2), z^(n-1), z^n: enough for f, f' and f''.
        float2 zm2 = float2(1.0, 0.0);
        [loop] for (int i = 2; i < degree; ++i) zm2 = cmul(zm2, z);
        float2 zm1 = cmul(zm2, z);
        float2 f   = cmul(zm1, z) - float2(1.0, 0.0);
        float2 fp  = n * zm1;

        e = cdiv(f, fp);
        // Stopping before the step leaves e large enough to hold a direction in fp32.
        if (dot(e, e) < kStop * kStop) break;

        // N'(z) = 1 - relax + relax * f f'' / f'^2
        float2 fpp = n * (n - 1.0) * zm2;
        float2 nd  = float2(1.0 - relax, 0.0) + relax * cdiv(cmul(e, fpp), fp);
        dz = cmul(dz, nd);
        // Only the direction is used, so the scale is free to be reset.
        dz /= max(length(dz), 1e-20);

        z -= relax * e;
        trap = min(trap, length(z));
    }

    float  a    = atan2(z.y, z.x) * n / SP_TAU;
    int    root = (int)(round(a) + n) % (uint)degree;
    float4 rootCols[6] = { RootColour1, RootColour2, RootColour3,
                           RootColour4, RootColour5, RootColour6 };
    float3 basin = spSrgbToLinear(rootCols[root].rgb);

    // Fractional iteration count. At relaxation 1 the error squares each step, away from
    // it the error shrinks by a constant factor, and the fraction follows suit.
    float le   = log(max(length(e), 1e-12));
    float ls   = log(kStop);
    float rate = abs(1.0 - relax);
    float nu   = rate > 0.05 ? float(ni) - (le - ls) / log(min(rate, 0.98))
                             : float(ni) - log2(max(le / ls, 1e-3));
    nu = max(nu, 0.0);

    float2 g = cdiv(dz, e);
    g = float2(g.x, -g.y);
    g /= max(length(g), 1e-20);
    float3 nrm = normalize(float3(g, 0.9));
    float3 L   = normalize(float3(-0.55, 0.62, 0.62));
    float3 H   = normalize(L + float3(0.0, 0.0, 1.0));
    float diff = saturate(dot(nrm, L));
    float spec = pow(saturate(dot(nrm, H)), 40.0);

    // Shells: one ridge per halving of the remaining work, darker the further down the
    // boundary the pixel lies.
    float shell = 0.5 + 0.5 * cos(SP_TAU * nu);
    float depth = exp(-max(nu - 2.0, 0.0) * 0.16);

    float3 col = basin * (0.17 + 1.1 * diff) * (0.72 + 0.28 * shell) * (0.25 + 0.75 * depth);
    col += spec * 0.35 * depth * (0.4 + 0.6 * basin);
    // The orbits that pass closest to the pole are the ones on the boundary chains.
    col += basin * 0.030 / max(trap, 0.05);
    return ni >= maxIter ? basin * 0.05 : col;
}

float4 main(PS_INPUT input) : SV_TARGET {
    // Bass moves the relaxation, which makes the boundaries churn and fold; mid swings the
    // plane; beats lift the exposure.
    float aBass = BassIn * AudioAmount;
    float aMid  = MidIn  * AudioAmount;
    float aBeat = BeatIn * AudioAmount;

    int   degree = clamp(Degree, 2, 6);
    float relax  = clamp(Damping + aBass * 0.7, 0.1, 1.9);   // 2 never converges

    float2 p  = spAspectUV(input.uv, videoResolution) * float2(1.0, -1.0) * ZoomN * 1.5;
    float  px = 3.0 * ZoomN / max(videoResolution.y, 1.0);

    float ang = time * AnimSpeedN + aMid * 0.8;
    float ca = cos(ang), sa = sin(ang);

    static const float2 kTaps[4] = { float2( 0.125,  0.375), float2(-0.375,  0.125),
                                     float2( 0.375, -0.125), float2(-0.125, -0.375) };
    float3 col = 0.0;
    [loop] for (int i = 0; i < 4; ++i) {
        float2 z = p + kTaps[i] * px;
        col += shadePoint(float2(z.x * ca - z.y * sa, z.x * sa + z.y * ca), degree, relax, MaxIterN);
    }
    col *= 0.25;

    col *= Exposure * (1.0 + aBeat * 0.8);
    col *= spVignette(input.uv, VignetteAmt, 0.8);

    // tanh keeps each basin's hue through its highlights.
    col = spLinearToSrgb(spTonemapTanh(col));
    col = spDither(col, input.pos.xy, 1.0 / 255.0);
    return float4(saturate(col), 1.0);
}
