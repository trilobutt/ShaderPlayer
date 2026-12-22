/*{
  "SHADER_TYPE": "generative",
  "DESCRIPTION": "A chaotic trajectory drawn as a wire of light in space. At each frame the chosen system (Lorenz, Rossler, Thomas or Halvorsen) is integrated from a point already on its attractor and every stretch of the path is exposed as a glowing line, brighter where the motion lingers. The symmetry of the equations supplies matching copies of the path at no extra integration. The camera turns about the attractor while pulses of light run along the wire.",
  "INPUTS": [
    { "NAME": "AttractorType", "TYPE": "long",
      "VALUES": [0,1,2,3], "LABELS": ["Lorenz","Rossler","Thomas","Halvorsen"], "DEFAULT": 0, "LABEL": "Attractor" },
    { "NAME": "IterCount",     "TYPE": "long",
      "VALUES": [60,120,180,240,300,400], "LABELS": ["60","120","180","240","300","400"], "DEFAULT": 240, "LABEL": "Iterations" },
    { "NAME": "ViewScale",     "TYPE": "float", "MIN": 0.005,"MAX": 0.08,"DEFAULT": 0.02, "STEP": 0.001, "LABEL": "View Scale" },
    { "NAME": "PointBright",   "TYPE": "float", "MIN": 0.2,  "MAX": 6.0, "DEFAULT": 2.8, "STEP": 0.05, "LABEL": "Line Brightness" },
    { "NAME": "PointRadius",   "TYPE": "float", "MIN": 0.5,  "MAX": 24.0,"DEFAULT": 1.4, "STEP": 0.1,  "LABEL": "Line Radius (px)" },
    { "NAME": "RotationSpeed", "TYPE": "float", "MIN": 0.0,  "MAX": 5.0, "DEFAULT": 0.15, "STEP": 0.01, "LABEL": "Rotation Speed" },
    { "NAME": "ColourMode",    "TYPE": "long",
      "VALUES": [0,1,2], "LABELS": ["Velocity","Time","Depth"], "DEFAULT": 0, "LABEL": "Colour Mode" },
    { "NAME": "PaletteShift",  "TYPE": "float", "MIN": 0.0,  "MAX": 1.0, "DEFAULT": 0.0, "STEP": 0.01, "LABEL": "Palette Shift" },
    { "NAME": "Exposure",      "TYPE": "float", "MIN": 0.1,  "MAX": 4.0, "DEFAULT": 1.0, "STEP": 0.05, "LABEL": "Exposure" },
    { "NAME": "VignetteAmt",   "TYPE": "float", "MIN": 0.0,  "MAX": 1.0, "DEFAULT": 0.3, "STEP": 0.01, "LABEL": "Vignette" },
    { "NAME": "AudioAmount",   "TYPE": "float", "MIN": 0.0,  "MAX": 1.0, "DEFAULT": 0.6, "STEP": 0.01, "LABEL": "Audio Amount" },
    { "NAME": "BassIn",        "TYPE": "audio", "BAND": "bass", "LABEL": "Bass" },
    { "NAME": "MidIn",         "TYPE": "audio", "BAND": "mid",  "LABEL": "Mid" },
    { "NAME": "BeatIn",        "TYPE": "audio", "BAND": "beat", "LABEL": "Beat" },
    { "NAME": "TiltAngle",     "TYPE": "float", "MIN": -90.0,"MAX": 90.0,"DEFAULT": 12.0, "STEP": 1.0, "LABEL": "Camera Tilt" },
    { "NAME": "PulseAmt",      "TYPE": "float", "MIN": 0.0,  "MAX": 4.0, "DEFAULT": 1.6, "STEP": 0.05, "LABEL": "Pulses" },
    { "NAME": "PulseSpeed",    "TYPE": "float", "MIN": 0.0,  "MAX": 2.0, "DEFAULT": 0.35, "STEP": 0.01, "LABEL": "Pulse Speed" },
    { "NAME": "HaloAmt",       "TYPE": "float", "MIN": 0.0,  "MAX": 3.0, "DEFAULT": 1.0, "STEP": 0.05, "LABEL": "Halo" },
    { "NAME": "DepthFade",     "TYPE": "float", "MIN": 0.0,  "MAX": 1.0, "DEFAULT": 0.6, "STEP": 0.01, "LABEL": "Depth Fade" },
    { "NAME": "ColourA",       "TYPE": "color",             "DEFAULT": [0.06, 0.32, 0.90, 1.0], "LABEL": "Colour A" },
    { "NAME": "ColourB",       "TYPE": "color",             "DEFAULT": [0.95, 0.18, 0.36, 1.0], "LABEL": "Colour B" },
    { "NAME": "ColourC",       "TYPE": "color",             "DEFAULT": [1.0, 0.78, 0.36, 1.0],  "LABEL": "Colour C" }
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

// Every pixel integrates the same path and collects the light of each stretch of it, so
// the curve is exact at any size and nothing has to be stored between frames.

float3 derivative(float3 p) {
    float3 d;
    if (AttractorType == 0) {
        d = float3(10.0 * (p.y - p.x), p.x * (28.0 - p.z) - p.y, p.x * p.y - (8.0 / 3.0) * p.z);
    } else if (AttractorType == 1) {
        d = float3(-p.y - p.z, p.x + 0.2 * p.y, 0.2 + p.z * (p.x - 5.7));
    } else if (AttractorType == 2) {
        d = sin(p.yzx) - 0.208186 * p;
    } else {
        d = -1.4 * p - 4.0 * p.yzx - 4.0 * p.zxy - p.yzx * p.yzx;
    }
    return d;
}

float3 rampCyclic(float s, float3 a, float3 b, float3 c) {
    float  seg = frac(s) * 3.0;
    float  f   = frac(seg);
    float3 c0  = (seg < 1.0) ? a : (seg < 2.0) ? b : c;
    float3 c1  = (seg < 1.0) ? b : (seg < 2.0) ? c : a;
    return lerp(c0, c1, f);
}

// Light received from a gently bowed line of light running from a to b, at the origin.
// Emission per unit length falls off as 1/distance^3, whose integral along a segment is
// closed-form; over a long straight line it sums to r^2 / (d^2 + r^2). Integrating, rather
// than taking the nearest point, is what keeps the joints between segments invisible.
// bow is the offset of the curve's midpoint from the chord.
float segmentLight(float2 a, float2 b, float2 bow, float r2) {
    float2 ab  = b - a;
    float  len2 = max(dot(ab, ab), 1e-8);
    float  inv = rsqrt(len2);
    float2 dir = ab * inv;
    float  t1  = dot(a, dir);
    float  t2  = t1 + len2 * inv;
    float  s   = saturate(-t1 * inv);
    float  off = dot(a + bow * 4.0 * s * (1.0 - s), float2(-dir.y, dir.x));
    float  A2  = off * off + r2;
    return 0.5 * r2 / A2 * (t2 * rsqrt(t2 * t2 + A2) - t1 * rsqrt(t1 * t1 + A2));
}

float4 main(PS_INPUT input) : SV_TARGET {
    // Mid turns the camera, bass moves it in, beats fire the pulses.
    float aBass = BassIn * AudioAmount;
    float aMid  = MidIn  * AudioAmount;
    float aBeat = BeatIn * AudioAmount;

    // Per system: centre, a point on the attractor whose next few hundred steps cover it
    // well, the longest time step, the arc length that caps it, display size, and the
    // speed at the middle of the colour range.
    float3 mid, p;
    float  dtMax, arc, size, vMid;
    int    copies;
    if (AttractorType == 0) {
        mid = float3(0.0, 0.0, 25.0);   p = float3(-1.5758, -2.9040, 9.8140);
        dtMax = 0.020; arc = 4.5;  size = 1.0;  vMid = 90.0;  copies = 2;
    } else if (AttractorType == 1) {
        mid = float3(0.5, -1.2, 9.0);   p = float3(-6.8388, 1.3371, 0.0162);
        dtMax = 0.100; arc = 2.07; size = 1.65;  vMid = 10.0;  copies = 1;
    } else if (AttractorType == 2) {
        mid = 1.9.xxx;                  p = float3(0.1185, 3.3329, 2.0342);
        dtMax = 0.220; arc = 0.45; size = 6.4;  vMid = 0.8;   copies = 3;
    } else {
        mid = -3.1.xxx;                 p = float3(5.0146, -7.9248, -6.7806);
        dtMax = 0.018; arc = 1.8;  size = 1.7;  vMid = 42.0;  copies = 3;
    }

    float2 res   = max(videoResolution, 1.0);
    float2 pix   = (input.uv - 0.5) * res * float2(1.0, -1.0);
    float  scale = ViewScale * size * (1.0 + aBass * 0.5);

    float yaw = time * RotationSpeed + aMid * 0.8 + 0.5;
    float pit = radians(TiltAngle);

    // Turntable axes. Thomas and Halvorsen repeat about the diagonal (1,1,1), so the camera
    // turns about that and looks down on it, where their threefold symmetry shows.
    float3 e1 = float3(1.0, 0.0, 0.0), e2 = float3(0.0, 1.0, 0.0), e3 = float3(0.0, 0.0, 1.0);
    if (AttractorType >= 2) {
        e1 = float3(0.70711, -0.70711, 0.0);
        e2 = float3(0.40825, 0.40825, -0.81650);
        e3 = 0.57735.xxx;
        pit += 0.9;
    }
    float  cy = cos(yaw), sy = sin(yaw), cp = cos(pit), sp = sin(pit);
    float3 side = -sy * e1 + cy * e2;
    float3 axX  = (cy * e1 + sy * e2) * scale;
    float3 axY  = (side * sp + e3 * cp) * scale;            // screen up
    float3 axZ  = (side * cp - e3 * sp) * scale;            // away from the viewer

    float3 colA = spSrgbToLinear(ColourA.rgb);
    float3 colB = spSrgbToLinear(ColourB.rgb);
    float3 colC = spSrgbToLinear(ColourC.rgb);

    float unit = res.y / 1080.0;
    float r    = PointRadius * unit;
    float haloR = 26.0 * unit;

    float3 acc = 0.0;
    float3 v0  = derivative(p);
    // Camera distance in frame heights. The projection's near plane is well in front of it.
    const float camD = 2.4;

    [loop]
    for (int i = 0; i < IterCount; ++i) {
        float  spd = length(v0);
        float  h   = min(dtMax, arc / max(spd, 1e-4));
        float3 k2  = derivative(p + 0.5 * h * v0);
        float3 k3  = derivative(p + 0.5 * h * k2);
        float3 k4  = derivative(p + h * k3);
        float3 q   = p + h / 6.0 * (v0 + 2.0 * k2 + 2.0 * k3 + k4);
        float3 v1  = derivative(q);
        // Midpoint of the Hermite curve through both ends, relative to the chord.
        float3 bow = (v0 - v1) * h * 0.125;

        float along = float(i) / float(IterCount);
        // Dwell: a slow stretch exposes for longer.
        float dwell = clamp(vMid / max(spd, 1e-3), 0.35, 2.5);

        float3 pa = p - mid, pb = q - mid, bo = bow;
        [loop]
        for (int c = 0; c < copies; ++c) {
            float  za = camD / max(camD + dot(pa, axZ), 0.3);
            float  zb = camD / max(camD + dot(pb, axZ), 0.3);
            float2 sa = float2(dot(pa, axX), dot(pa, axY)) * za * res.y - pix;
            float2 sb = float2(dot(pb, axX), dot(pb, axY)) * zb * res.y - pix;
            float2 sm = float2(dot(bo, axX), dot(bo, axY)) * za * res.y;

            float  rr    = max(r * za, 0.6);
            float  light = segmentLight(sa, sb, sm, rr * rr);
            float  halo  = segmentLight(sa, sb, sm, haloR * haloR * za * za);

            float cPar = (ColourMode == 0) ? saturate(spd / (vMid * 2.2))
                       : (ColourMode == 1) ? along
                       :                     saturate(0.5 - dot(pa, axZ) * 1.1);
            float3 tone = rampCyclic(cPar * 0.66 + PaletteShift, colA, colB, colC);

            // Pulses: a hot head with a tail behind it, several to a path.
            float ph    = frac(along * 3.0 - time * PulseSpeed + float(c) * 0.37);
            float pulse = exp(-(1.0 - ph) * 16.0) * PulseAmt * (1.0 + aBeat * 2.5);

            float fade = lerp(1.0, saturate((za - 0.72) * 2.0), DepthFade);
            // The path is a window on an endless curve, so its two ends fade away.
            fade *= smoothstep(0.0, 0.04, along) * smoothstep(1.0, 0.94, along);
            acc += tone * (light * (0.55 * dwell + pulse * 2.2) + halo * HaloAmt * (0.030 + pulse * 0.10)) * fade;

            // The next copy: a half turn about z for Lorenz, a cyclic swap of the axes
            // for the other two. Both leave the equations unchanged.
            if (AttractorType == 0) {
                pa = float3(-pa.xy, pa.z); pb = float3(-pb.xy, pb.z); bo = float3(-bo.xy, bo.z);
            } else {
                pa = pa.yzx; pb = pb.yzx; bo = bo.yzx;
            }
        }
        p  = q;
        v0 = v1;
    }

    float3 col = acc * PointBright * (1.0 + aBeat * 0.6);
    col += colA * 0.012 * spVignette(input.uv, 1.0, 1.0);
    col *= Exposure * spVignette(input.uv, VignetteAmt, 0.85);

    col = spLinearToSrgb(spTonemapTanh(col));
    col = spDither(col, input.pos.xy, 1.0 / 255.0);
    return float4(saturate(col), 1.0);
}
