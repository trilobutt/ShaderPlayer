/*{
    "SHADER_TYPE": "video",
    "DESCRIPTION": "Fractal domain warping of the video: the sampling coordinate is displaced by a slowly evolving fbm vector field, which can itself be warped once or twice, so the picture flows and curdles while keeping its own colours. Chroma Split fans red and blue apart along the direction of the warp. Where the warp squeezes the picture it is averaged along the squeeze, so folds stay smooth.",
    "INPUTS": [
        { "NAME": "WarpStrength", "LABEL": "Warp Strength",  "TYPE": "float", "DEFAULT": 0.12, "MIN": 0.0, "MAX": 0.5,  "STEP": 0.005 },
        { "NAME": "WarpLayers",   "LABEL": "Warp Layers",    "TYPE": "long",  "VALUES": [1,2,3], "LABELS": ["1","2","3"], "DEFAULT": 2 },
        { "NAME": "NoiseFreq",    "LABEL": "Noise Frequency","TYPE": "float", "DEFAULT": 2.5, "MIN": 0.5, "MAX": 10.0, "STEP": 0.1  },
        { "NAME": "WarpSpeed",    "LABEL": "Warp Speed",     "TYPE": "float", "DEFAULT": 0.06,"MIN": 0.0, "MAX": 0.5,  "STEP": 0.01 },
        { "NAME": "Detail",       "LABEL": "Fine Detail",    "TYPE": "float", "DEFAULT": 0.3, "MIN": 0.0, "MAX": 1.0,  "STEP": 0.01 },
        { "NAME": "ChromaSplit",  "LABEL": "Chroma Split",   "TYPE": "float", "DEFAULT": 0.006, "MIN": 0.0, "MAX": 0.04, "STEP": 0.001},
        { "NAME": "LayerFeed",    "LABEL": "Layer Feedback", "TYPE": "float", "DEFAULT": 1.0, "MIN": 0.0, "MAX": 2.0,  "STEP": 0.01 },
        { "NAME": "FlowAngle",    "LABEL": "Flow Direction", "TYPE": "float", "DEFAULT": 35.0,"MIN": 0.0, "MAX": 360.0,"STEP": 1.0  },
        { "NAME": "WarpCentre",   "LABEL": "Warp Centre",    "TYPE": "point2d","DEFAULT": [0.5, 0.5], "MIN": 0.0, "MAX": 1.0 },
        { "NAME": "WarpRadius",   "LABEL": "Warp Radius",    "TYPE": "float", "DEFAULT": 2.0, "MIN": 0.05,"MAX": 2.0,  "STEP": 0.01 },
        { "NAME": "MixAmt",       "LABEL": "Mix",            "TYPE": "float", "DEFAULT": 1.0, "MIN": 0.0, "MAX": 1.0,  "STEP": 0.01 }
    ]
}*/

// Every output value is a resample of the source frame, already display-referred, so
// there is no tonemap here: it would only crush footage that was graded correctly.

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

// Smooth vector noise in [-1,1]: one hash per lattice corner gives both components.
// The shared noise texture is 8-bit and repeats every four cells, which a warp this
// large turns into facets and a visible tile.
float2 vecNoise(float2 p) {
    float2 i = floor(p);
    float2 f = p - i;
    f = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
    float2 a = lerp(spHash22(i),                   spHash22(i + float2(1.0, 0.0)), f.x);
    float2 b = lerp(spHash22(i + float2(0.0, 1.0)), spHash22(i + float2(1.0, 1.0)), f.x);
    return lerp(a, b, f.y) * 2.0 - 1.0;
}

// Amplitude falls faster than frequency rises, so each octave adds shape without
// adding slope: slope past 1 / WarpStrength folds the picture over itself.
float2 warpField(float2 p, float2 drift, int octaves) {
    float2 sum = 0.0;
    float  amp = 0.62;
    [loop]
    for (int i = 0; i < octaves; ++i) {
        // Octaves past the third are the fine detail that Detail fades in.
        float g = (i < 3) ? 1.0 : Detail;
        sum += vecNoise(p + drift) * amp * g;
        p    = mul(float2x2(0.8, 0.6, -0.6, 0.8), p) * 2.03 + 17.3;
        // Each octave drifts on its own heading, so the field evolves in place
        // instead of sliding past as one sheet.
        drift = float2(-drift.y, drift.x) * 1.31;
        amp *= (i < 2) ? 0.38 : 0.45;
    }
    return sum;
}

float4 main(PS_INPUT input) : SV_TARGET {
    float2 uv     = input.uv;
    float2 aspect = float2(videoResolution.x / max(videoResolution.y, 1.0), 1.0);

    // Square coordinates, so the swirls are round whatever the frame's shape.
    float2 p     = (uv - 0.5) * aspect * NoiseFreq + 40.0;
    float  ang   = radians(FlowAngle);
    float2 drift = float2(cos(ang), -sin(ang)) * time * WarpSpeed * 2.0;
    int    octaves = (Detail > 0.001) ? 5 : 3;

    float2 field = warpField(p, drift, octaves);
    if (WarpLayers >= 2) {
        float2 second = warpField(p + field * LayerFeed * 0.7 + float2(1.7, 9.2), drift, octaves);
        if (WarpLayers >= 3) {
            float2 third = warpField(p + second * LayerFeed * 0.7 + float2(5.2, 1.3), drift, octaves);
            field = field * 0.4 + third * 0.8;
        } else {
            field = second;
        }
    }

    float2 fromC = (uv - WarpCentre) * aspect;
    float  mask  = 1.0 - smoothstep(0.45, 1.0, length(fromC) / WarpRadius);
    float2 disp  = field * WarpStrength * mask / aspect;
    float2 warped = uv + disp;

    float2 fringe = field * rsqrt(dot(field, field) + 0.04) * ChromaSplit * mask / aspect;

    // Footprint of one output pixel in the source, measured before the mirror fold.
    // Where the warp squeezes the picture the taps spread along the longer axis.
    float2 dx = ddx(warped) * videoResolution;
    float2 dy = ddy(warped) * videoResolution;
    float2 major = (dot(dx, dx) > dot(dy, dy)) ? dx : dy;
    float  len   = length(major);
    float2 span  = major * (min(len, 24.0) / max(len, 1e-4)) / max(videoResolution, 1.0);
    int    taps  = clamp(int(ceil(len)), 1, 8);

    float3 acc = 0.0;
    [loop]
    for (int k = 0; k < taps; ++k) {
        float2 q = warped + span * ((float(k) + 0.5) / float(taps) - 0.5);
        // Mirrored at the frame edge: clamping smears the border texel into streaks.
        float2 qr = 1.0 - abs(1.0 - abs(q + fringe));
        float2 qg = 1.0 - abs(1.0 - abs(q));
        float2 qb = 1.0 - abs(1.0 - abs(q - fringe));
        acc += spSrgbToLinear(float3(videoTexture.SampleLevel(videoSampler, qr, 0).r,
                                     videoTexture.SampleLevel(videoSampler, qg, 0).g,
                                     videoTexture.SampleLevel(videoSampler, qb, 0).b));
    }

    float3 orig = spSrgbToLinear(videoTexture.SampleLevel(videoSampler, uv, 0).rgb);
    float3 col  = spLinearToSrgb(lerp(orig, acc / float(taps), MixAmt));

    col = spDither(col, input.pos.xy, 1.0 / 255.0);
    return float4(saturate(col), 1.0);
}
