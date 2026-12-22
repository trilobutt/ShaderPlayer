/*{
    "SHADER_TYPE": "video",
    "DESCRIPTION": "Lays live video on a curved space and shows what an observer inside it would see. Spherical compresses the picture toward a ring half way round the sphere, past which it reappears turned inside out; Hyperbolic packs the endless plane into a disc whose rim is infinitely far away, and fills the frame outside with the reflection of the disc; Toroidal repeats the frame with a twist at every crossing. Curvature sets how tightly the space closes up, a negative Spherical curvature is hyperbolic, and Drift slides the viewpoint through the space along a geodesic.",
    "INPUTS": [
        {"NAME": "curvatureAmt",    "LABEL": "Curvature",     "TYPE": "float",  "MIN": -2.0, "MAX": 2.0,   "STEP": 0.01, "DEFAULT": 1.2},
        {"NAME": "driftSpeed",      "LABEL": "Drift Speed",   "TYPE": "float",  "MIN": 0.0,  "MAX": 2.0,   "STEP": 0.01, "DEFAULT": 0.4},
        {"NAME": "opticalCentre",   "LABEL": "Optical Centre","TYPE": "point2d","MIN": 0.0, "MAX": 1.0, "DEFAULT": [0.5,0.5]},
        {"NAME": "driftAngle",      "LABEL": "Drift Angle (deg)", "TYPE": "float",  "MIN": 0.0,  "MAX": 360.0, "STEP": 1.0, "DEFAULT": 25.0},
        {"NAME": "metricType",      "LABEL": "Metric",        "TYPE": "long",
         "VALUES": [0,1,2], "LABELS": ["Spherical","Hyperbolic","Toroidal"], "DEFAULT": 1},
        {"NAME": "samplingMode",    "LABEL": "Edge Mode",     "TYPE": "long",
         "VALUES": [0,1,2], "LABELS": ["Clamp","Mirror","Wrap"], "DEFAULT": 1},
        {"NAME": "animateCurvature","LABEL": "Animate K",     "TYPE": "bool",   "DEFAULT": false},
        {"NAME": "driftRange",      "LABEL": "Drift Range",   "TYPE": "float",  "MIN": 0.0,  "MAX": 1.0,   "STEP": 0.01, "DEFAULT": 0.45},
        {"NAME": "sourceScale",     "LABEL": "Picture Scale", "TYPE": "float",  "MIN": 0.25, "MAX": 3.0,   "STEP": 0.01, "DEFAULT": 1.0},
        {"NAME": "mixAmount",       "LABEL": "Mix",           "TYPE": "float",  "MIN": 0.0,  "MAX": 1.0,   "STEP": 0.01, "DEFAULT": 1.0}
    ]
}*/

// Both curved metrics follow one recipe: screen point -> point of the space, slide it by
// an isometry of that space (the drift), then read off where the footage was laid.
//
//   Spherical.  The screen shows geodesic distance from the viewpoint. The footage is
//     laid on stereographically, so its radius is tan() of that distance: it runs to
//     infinity at the ring and comes back from the far side with its sign flipped.
//   Hyperbolic. The screen is the conformal disc. The footage is laid on by geodesic
//     distance, which is atanh() of the disc radius and unbounded at the rim.
//
// Both compress without limit, so the footprint is measured on the unwrapped source
// coordinate and sets the number of taps. Past what those taps can carry the pixel
// covers many copies of the frame, and it fades to the frame's mean colour.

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

float2 applyEdgeMode(float2 uv, int mode) {
    if (mode == 1) return 1.0 - abs(frac(uv * 0.5) * 2.0 - 1.0);   // mirror
    if (mode == 2) return frac(uv);                                // wrap
    return saturate(uv);                                           // clamp
}

float2 cmul(float2 a, float2 b) { return float2(a.x * b.x - a.y * b.y, a.x * b.y + a.y * b.x); }

// (z + w) / (1 + s * conj(w) * z): a translation of the hyperbolic disc for s = +1 and a
// rotation of the stereographic sphere for s = -1.
float2 slide(float2 z, float2 w, float s) {
    float2 den = float2(1.0, 0.0) + s * cmul(float2(w.x, -w.y), z);
    return cmul(z + w, float2(den.x, -den.y)) / max(dot(den, den), 1e-6);
}

// Screen offset from the optical centre (y spans about -1 to 1) to footage offset in the
// same units, before any edge wrap.
float2 warpPoint(float2 p, float k, float2 dir) {
    float  ex  = sin(time * driftSpeed * 0.3) * min(driftRange, 0.95);
    float  ak  = max(abs(k), 1e-3);
    float  r   = max(length(p), 1e-6);
    float  inv = 1.0 / max(sourceScale, 0.01);

    if (metricType == 2) {
        float a = k * 0.6 * r;
        float c = cos(a), s = sin(a);
        float2 q = float2(p.x * c - p.y * s, p.x * s + p.y * c) * (1.0 + 0.8 * abs(k)) * inv;
        // A geodesic of a flat torus never has to turn back, so this drift runs one way.
        return q + dir * time * driftSpeed * driftRange * 0.35;
    }

    if (metricType == 0 && k > 0.0) {
        float  rk = sqrt(ak) * 1.2;
        float  a  = rk * r;
        // tan(a), with cos(a) held off zero so the ring itself stays finite.
        float  ca = cos(a);
        ca = abs(ca) < 1e-4 ? 1e-4 : ca;
        float2 z = p / r * (sin(a) / ca);
        return slide(z, dir * ex, -1.0) / rk * inv;
    }

    float  discR = 1.0 / sqrt(ak);
    float2 d = p / discR;
    float  d2 = dot(d, d);
    if (d2 > 1.0) d /= d2;                    // the outside is the inside, reflected in the rim
    d = slide(d, dir * ex, 1.0);
    float m  = clamp(length(d), 1e-6, 0.99999);
    return d / m * (0.5 * log((1.0 + m) / (1.0 - m))) * discR * inv;
}

float4 main(PS_INPUT input) : SV_TARGET {
    float k = curvatureAmt;
    if (animateCurvature) k *= sin(time * 0.4) * 0.5 + 0.5;

    float  ar   = videoResolution.x / max(videoResolution.y, 1.0);
    float2 toUv = float2(0.5 / ar, 0.5);
    float2 p    = (input.uv - opticalCentre) / toUv;
    float  px   = 2.0 / max(videoResolution.y, 1.0);
    float  da   = radians(driftAngle);
    float2 dir  = float2(cos(da), sin(da));

    // Footage pixels per screen pixel, on the unwrapped coordinate.
    float2 w0   = warpPoint(p, k, dir);
    float  foot = max(length(ddx(w0)), length(ddy(w0))) / px;

    int   taps  = clamp((int)ceil(foot), 1, 6);
    float twist = metricType == 2 ? k * 0.25 : 0.0;
    int   mode  = (metricType == 2 && samplingMode == 0) ? 2 : samplingMode;  // a torus has no edge to clamp to

    float3 acc = 0.0;
    [loop] for (int iy = 0; iy < taps; iy++) {
        [loop] for (int ix = 0; ix < taps; ix++) {
            float2 q  = p + ((float2(ix, iy) + 0.5) / float(taps) - 0.5) * px;
            float2 uv = warpPoint(q, k, dir) * toUv + opticalCentre;
            uv.y += floor(uv.x) * twist;
            acc  += spSrgbToLinear(videoTexture.SampleLevel(videoSampler, applyEdgeMode(uv, mode), 0).rgb);
        }
    }
    float3 lin = acc / float(taps * taps);

    // Past here the taps are scattered over whole copies of the frame.
    float crowded = smoothstep(videoResolution.y * 0.10, videoResolution.y * 0.60, foot);
    if (crowded > 0.0) {
        float3 mean = 0.0;
        [unroll] for (uint m = 0; m < 16; m++) {
            float2 g = (float2(m % 4u, m / 4u) + 0.5) * 0.25;
            mean += spSrgbToLinear(videoTexture.SampleLevel(videoSampler, g, 0).rgb);
        }
        lin = lerp(lin, mean / 16.0, crowded);
    }

    float3 src = spSrgbToLinear(videoTexture.SampleLevel(videoSampler, input.uv, 0).rgb);
    float3 col = spDither(spLinearToSrgb(lerp(src, lin, mixAmount)), input.pos.xy, 1.0 / 255.0);
    return float4(saturate(col), 1.0);
}
