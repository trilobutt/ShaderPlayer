/*{
    "DESCRIPTION": "Escape-time Julia set for z squared plus c. The outside is coloured by the smooth escape count and carved into relief by the direction of the escape potential, both read from the orbit's own derivative; the same derivative gives the distance to the set, which drives the filament glow at any zoom. The inside is shaded by how close each orbit comes to the origin. Animate C walks c round the edge of the Mandelbrot set; with it off, C Real and C Imaginary pick which set is drawn. Zoom Centre picks what a deep zoom converges on.",
    "SHADER_TYPE": "generative",
    "INPUTS": [
        { "NAME": "CX",          "LABEL": "C Real",            "TYPE": "float", "DEFAULT": -0.7269, "MIN": -1.0, "MAX": 0.5,   "STEP": 0.0001 },
        { "NAME": "CY",          "LABEL": "C Imaginary",       "TYPE": "float", "DEFAULT":  0.1889, "MIN": -0.9, "MAX": 0.9,   "STEP": 0.0001 },
        { "NAME": "Zoom",        "LABEL": "Zoom",              "TYPE": "float", "DEFAULT": 1.5,     "MIN": 1.0,  "MAX": 400.0, "STEP": 0.05  },
        { "NAME": "MaxIter",     "LABEL": "Max Iterations",    "TYPE": "long",
          "VALUES": [16,32,64,128,256,512], "LABELS": ["16","32","64","128","256","512"], "DEFAULT": 256 },
        { "NAME": "ColourCycle", "LABEL": "Colour Cycle Speed","TYPE": "float", "DEFAULT": 0.3,     "MIN": 0.0,  "MAX": 2.0,   "STEP": 0.01  },
        { "NAME": "AnimateC",    "LABEL": "Animate C",         "TYPE": "bool",  "DEFAULT": true                                             },
        { "NAME": "AudioAmount", "LABEL": "Audio Amount",      "TYPE": "float", "DEFAULT": 0.5,     "MIN": 0.0,  "MAX": 1.0,   "STEP": 0.01  },
        { "NAME": "InnerColour", "LABEL": "Inner Colour",      "TYPE": "color", "DEFAULT": [0.02, 0.10, 0.42, 1.0]                           },
        { "NAME": "OuterColour", "LABEL": "Outer Colour",      "TYPE": "color", "DEFAULT": [1.0,  0.62, 0.12, 1.0]                           },
        { "NAME": "Centre",      "LABEL": "Zoom Centre",       "TYPE": "point2d","DEFAULT": [0.0, 0.0], "MIN": -1.5, "MAX": 1.5             },
        { "NAME": "GlowAmount",  "LABEL": "Filament Glow",     "TYPE": "float", "DEFAULT": 0.6,     "MIN": 0.0,  "MAX": 3.0,   "STEP": 0.01  },
        { "NAME": "Exposure",    "LABEL": "Exposure",          "TYPE": "float", "DEFAULT": 1.0,     "MIN": 0.1,  "MAX": 4.0,   "STEP": 0.01  },
        { "NAME": "VignetteAmt", "LABEL": "Vignette",          "TYPE": "float", "DEFAULT": 0.35,    "MIN": 0.0,  "MAX": 1.0,   "STEP": 0.01  },
        { "NAME": "BassIn",      "LABEL": "Bass",              "TYPE": "audio", "BAND": "bass" },
        { "NAME": "HighIn",      "LABEL": "Treble",            "TYPE": "audio", "BAND": "high" },
        { "NAME": "BeatIn",      "LABEL": "Beat",              "TYPE": "audio", "BAND": "beat" },
        { "NAME": "Relief",      "LABEL": "Relief",            "TYPE": "float", "DEFAULT": 0.8,     "MIN": 0.0,  "MAX": 1.0,   "STEP": 0.01  },
        { "NAME": "LightAngle",  "LABEL": "Light Angle (deg)", "TYPE": "float", "DEFAULT": 120.0,   "MIN": 0.0,  "MAX": 360.0, "STEP": 1.0   },
        { "NAME": "BandScale",   "LABEL": "Colour Bands",      "TYPE": "float", "DEFAULT": 1.0,     "MIN": 0.1,  "MAX": 4.0,   "STEP": 0.01  },
        { "NAME": "CSpeed",      "LABEL": "Animate C Speed",   "TYPE": "float", "DEFAULT": 0.12,    "MIN": 0.0,  "MAX": 2.0,   "STEP": 0.01  },
        { "NAME": "ViewAngle",   "LABEL": "View Rotation (deg)","TYPE": "float","DEFAULT": 0.0,     "MIN": -180.0,"MAX": 180.0,"STEP": 1.0   }
    ]
}*/

// Parameter ranges keep the fractal in the frame. C is held to the neighbourhood of the
// Mandelbrot set, since beyond it the Julia set breaks up into dust, and Zoom starts at
// the magnification that frames the whole set, since wider views only add empty bands.
//
// The loop carries the orbit derivative dz alongside z, which gives two things the escape
// count cannot: a Koebe distance estimate to the set, and the gradient of the escape
// potential (the direction of z / dz), which is a surface normal with no screen-space
// derivative in it. Both survive any zoom.
//
// The boundary holds detail at every scale, so each pixel averages four samples in
// linear light.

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

float3 shadePoint(float2 z, float2 c, int budget, float halfHeight, float phase0, float3 innerLin, float3 outerLin) {
    float2 dz    = float2(1.0, 0.0);
    float  trap  = 1e9;     // closest approach to the origin, squared
    int    iterN = 0;
    int    fate  = 0;       // 0 inside, 1 escaped, 2 on the boundary itself

    [loop] for (iterN = 0; iterN < budget; ++iterN) {
        float2 zz = z * z;
        float  m2 = zz.x + zz.y;
        if (m2 > 65536.0) { fate = 1; break; }
        trap = min(trap, m2);

        // A derivative this large puts the point far inside one pixel of the set at any
        // zoom fp32 can address, and letting it run on overflows to inf.
        if (dot(dz, dz) > 1e24) { fate = 2; break; }

        dz = 2.0 * float2(z.x * dz.x - z.y * dz.y, z.x * dz.y + z.y * dz.x);
        z  = float2(zz.x - zz.y, 2.0 * z.x * z.y) + c;
    }

    if (fate == 2) return outerLin * (0.5 + GlowAmount * 0.8);

    if (fate == 0) {
        float t = saturate(1.0 - sqrt(trap));
        return innerLin * (0.03 + 0.5 * t * t * t);
    }

    // Fractional escape count, continuous across the integer steps.
    float zLen = length(z);
    float smoothN = max(float(iterN) + 1.0 - log2(log2(zLen)), 0.0);
    float dist = zLen * log(zLen) / max(length(dz), 1e-20);

    // The count grows without limit toward the set, so the bands follow its logarithm:
    // evenly spaced to the eye from the open field down into the filaments.
    float lg   = log2(smoothN + 1.0);
    float tVal = 0.5 - 0.5 * cos(SP_TAU * (lg * 0.55 * BandScale + phase0));
    float near = saturate((lg - 1.2) / 4.5);
    float3 col = lerp(innerLin, outerLin, tVal * tVal) * (0.08 + 1.3 * near * near);

    // z / dz is the gradient direction of the potential, up to a rotation that cancels.
    float2 u = float2(dot(z, dz), z.y * dz.x - z.x * dz.y);
    u /= max(length(u), 1e-20);
    float  la   = radians(LightAngle);
    float3 L    = normalize(float3(cos(la), sin(la), 0.8));
    float3 nrm  = normalize(float3(u, 0.8));
    float  diff = saturate(dot(nrm, L));
    float  spec = pow(saturate(dot(nrm, normalize(L + float3(0.0, 0.0, 1.0)))), 30.0);
    col *= lerp(1.0, 0.12 + 1.5 * diff, Relief);
    col += (outerLin * 0.6 + 0.2) * spec * Relief * 0.5 * near;

    // Sized against the view and not the pixel, so the bloom looks the same at any
    // resolution.
    float g = 0.0035 * halfHeight;
    col += outerLin * GlowAmount * 0.7 * g / (dist + g);
    return col;
}

float4 main(PS_INPUT input) : SV_TARGET {
    // Bass moves c across the boundary (the set morphs), treble shifts the colour bands,
    // beats lift the exposure.
    float aBass = BassIn * AudioAmount;
    float aHigh = HighIn * AudioAmount;
    float aBeat = BeatIn * AudioAmount;

    float2 c = float2(CX, CY);
    if (AnimateC) {
        // Just outside the main cardioid of the Mandelbrot set, where every point gives a
        // connected, filamented set or one on the edge of breaking up.
        float th = time * CSpeed * 0.3 + 2.4;
        c = 1.03 * (0.5 * float2(cos(th), sin(th)) - 0.25 * float2(cos(2.0 * th), sin(2.0 * th)));
    }
    c += float2(-c.y, c.x) / max(length(c), 1e-4) * aBass * 0.12;

    float  zoomVal    = max(Zoom, 1.0);
    float  halfHeight = 1.35 / zoomVal;
    float  px = 2.0 * halfHeight / max(videoResolution.y, 1.0);
    float  va = radians(ViewAngle);
    float2 p  = spAspectUV(input.uv, videoResolution) * float2(1.0, -1.0) * halfHeight;
    p = float2(p.x * cos(va) - p.y * sin(va), p.x * sin(va) + p.y * cos(va)) + Centre;

    // Deeper zooms need more iterations to resolve the boundary they expose.
    int budget = min(int(MaxIter * (1.0 + log2(zoomVal) * 0.35)), 1024);

    float3 innerLin = spSrgbToLinear(InnerColour.rgb);
    float3 outerLin = spSrgbToLinear(OuterColour.rgb);
    float  phase0   = time * ColourCycle * 0.05 + aHigh * 0.5;

    static const float2 kTaps[4] = { float2( 0.125,  0.375), float2(-0.375,  0.125),
                                     float2( 0.375, -0.125), float2(-0.125, -0.375) };
    float3 col = 0.0;
    [loop] for (int i = 0; i < 4; ++i) {
        col += shadePoint(p + kTaps[i] * px, c, budget, halfHeight, phase0, innerLin, outerLin);
    }
    col *= 0.25;

    col *= Exposure * (1.0 + aBeat * 0.7);
    col *= spVignette(input.uv, VignetteAmt, 0.8);

    // tanh holds the colour of the outer ramp through the hot filaments.
    col = spLinearToSrgb(spTonemapTanh(col));
    col = spDither(col, input.pos.xy, 1.0 / 255.0);
    return float4(saturate(col), 1.0);
}
