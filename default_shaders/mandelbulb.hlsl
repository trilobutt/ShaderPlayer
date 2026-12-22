/*{
    "DESCRIPTION": "Ray-marched 3D Mandelbulb under one hard key light, with soft shadows, ambient occlusion, and a coloured rim light from behind. The surface is tinted by the orbit trap, so its colour follows the folding of the fractal. The air around it glows with an intensity that falls off from the surface and is integrated along each ray. Bulb Power sets how many lobes the surface folds into.",
    "SHADER_TYPE": "generative",
    "INPUTS": [
        { "NAME": "BulbPower",   "LABEL": "Bulb Power",    "TYPE": "float", "DEFAULT": 8.0, "MIN": 2.0,  "MAX": 16.0, "STEP": 0.1 },
        { "NAME": "DEIter",      "LABEL": "DE Iterations", "TYPE": "long",
          "VALUES": [4,6,8,10,12,16], "LABELS": ["4","6","8","10","12","16"], "DEFAULT": 8  },
        { "NAME": "OrbitSpeed",  "LABEL": "Orbit Speed",   "TYPE": "float", "DEFAULT": 0.12,"MIN": 0.0,  "MAX": 1.0,  "STEP": 0.01 },
        { "NAME": "AudioAmount", "LABEL": "Audio Amount",  "TYPE": "float", "DEFAULT": 0.5, "MIN": 0.0,  "MAX": 1.0,  "STEP": 0.01 },
        { "NAME": "GlowColour",  "LABEL": "Glow and Rim Colour", "TYPE": "color", "DEFAULT": [0.12, 0.55, 0.85, 1.0]              },
        { "NAME": "PaletteShift","LABEL": "Palette Shift", "TYPE": "float", "DEFAULT": 0.0, "MIN": 0.0,  "MAX": 1.0,  "STEP": 0.01 },
        { "NAME": "GlowAmount",  "LABEL": "Volumetric Glow","TYPE": "float","DEFAULT": 0.3, "MIN": 0.0,  "MAX": 3.0,  "STEP": 0.01 },
        { "NAME": "Exposure",    "LABEL": "Exposure",      "TYPE": "float", "DEFAULT": 1.0, "MIN": 0.1,  "MAX": 4.0,  "STEP": 0.01 },
        { "NAME": "VignetteAmt", "LABEL": "Vignette",      "TYPE": "float", "DEFAULT": 0.3, "MIN": 0.0,  "MAX": 1.0,  "STEP": 0.01 },
        { "NAME": "BassIn",      "LABEL": "Bass",          "TYPE": "audio", "BAND": "bass" },
        { "NAME": "MidIn",       "LABEL": "Mid",           "TYPE": "audio", "BAND": "mid"  },
        { "NAME": "BeatIn",      "LABEL": "Beat",          "TYPE": "audio", "BAND": "beat" },
        { "NAME": "CameraDist",  "LABEL": "Camera Distance","TYPE": "float","DEFAULT": 2.35,"MIN": 1.4,  "MAX": 5.0,  "STEP": 0.01 },
        { "NAME": "CameraTilt",  "LABEL": "Camera Height (deg)","TYPE": "float","DEFAULT": 28.0,"MIN": -80.0,"MAX": 80.0,"STEP": 1.0 },
        { "NAME": "LightAngle",  "LABEL": "Light Angle (deg)","TYPE": "float","DEFAULT": -65.0,"MIN": -180.0,"MAX": 180.0,"STEP": 1.0 },
        { "NAME": "LightHeight", "LABEL": "Light Height (deg)","TYPE": "float","DEFAULT": 35.0,"MIN": -80.0,"MAX": 80.0,"STEP": 1.0 },
        { "NAME": "SurfaceColour","LABEL": "Surface Colour","TYPE": "color", "DEFAULT": [1.0, 0.80, 0.62, 1.0]                    },
        { "NAME": "LightColour", "LABEL": "Light Colour",  "TYPE": "color", "DEFAULT": [1.0, 0.90, 0.76, 1.0]                    },
        { "NAME": "PaletteAmount","LABEL": "Palette Amount","TYPE": "float","DEFAULT": 0.75,"MIN": 0.0,  "MAX": 1.0,  "STEP": 0.01 }
    ]
}*/

// The key light rides with the camera, so its angle is a lighting decision that holds
// through the orbit: from the side it rakes across the lobes and leaves half of the bulb
// in shadow, and the rim light behind draws that half's outline.
//
// The glow is an integral over distance, energy per unit length times the length of each
// step. It therefore does not depend on how many steps the march took, which leaves the
// hit threshold free to follow the pixel footprint.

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

// Distance estimate. trap receives the closest approach of the orbit to the origin (x),
// to the polar axis (y), and to the equator (z).
float deMandelbulb(float3 pos, float pw, int maxIter, out float3 trap) {
    float3 zv  = pos;
    float  dr  = 1.0;
    float  r   = length(zv);
    trap = float3(r, length(zv.xy), abs(zv.z));

    [loop] for (int i = 0; i < maxIter; ++i) {
        if (r > 2.0) break;
        float theta = acos(clamp(zv.z / max(r, 1e-6), -1.0, 1.0)) * pw;
        float phi   = atan2(zv.y, zv.x + (abs(zv.x) < 1e-12 ? 1e-12 : 0.0)) * pw;
        float rp    = pow(max(r, 1e-6), pw - 1.0);
        dr = rp * pw * dr + 1.0;

        float st = sin(theta);
        zv = rp * r * float3(st * cos(phi), st * sin(phi), cos(theta)) + pos;
        r  = length(zv);
        trap = min(trap, float3(r, length(zv.xy), abs(zv.z)));
    }
    return 0.5 * log(max(r, 1e-6)) * r / dr;
}

float mapDE(float3 pos, float pw, int maxIter) {
    float3 unused;
    return deMandelbulb(pos, pw, maxIter, unused);
}

float3 calcNormal(float3 pos, float pw, int maxIter, float h) {
    float2 e = float2(1.0, -1.0);
    float3 n = e.xyy * mapDE(pos + e.xyy * h, pw, maxIter) +
               e.yyx * mapDE(pos + e.yyx * h, pw, maxIter) +
               e.yxy * mapDE(pos + e.yxy * h, pw, maxIter) +
               e.xxx * mapDE(pos + e.xxx * h, pw, maxIter);
    return n * rsqrt(max(dot(n, n), 1e-20));
}

// The smallest ratio of clearance to distance travelled is the penumbra.
float softShadow(float3 origin, float3 dir, float pw, int maxIter) {
    float res = 1.0;
    float t   = 0.01;
    [loop] for (int i = 0; i < 28; ++i) {
        float3 q = origin + dir * t;
        float  h = mapDE(q, pw, maxIter);
        res = min(res, 14.0 * h / t);
        if (res < 0.005 || dot(q, q) > 2.6) break;
        t += clamp(h * 0.8, 0.008, 0.2);
    }
    return saturate(res);
}

// How much closer the surface is than a clear half-space would put it.
float calcAO(float3 pos, float3 n, float pw, int maxIter) {
    float occ = 0.0;
    float sca = 1.0;
    [unroll] for (int i = 1; i <= 4; ++i) {
        float h = 0.045 * float(i);
        occ += (h - mapDE(pos + n * h, pw, maxIter)) * sca;
        sca *= 0.7;
    }
    return saturate(1.0 - 3.2 * occ);
}

float3 bulbPalette(float t) {
    return max(spPalette(t + PaletteShift,
                         float3(0.52, 0.40, 0.36),
                         float3(0.45, 0.36, 0.34),
                         float3(1.0,  1.0,  1.0),
                         float3(0.02, 0.12, 0.30)), 0.0);
}

float4 main(PS_INPUT input) : SV_TARGET {
    // Bass folds the lobes, mid swings the camera, beats pull it in and flare the glow.
    float aBass = BassIn * AudioAmount;
    float aMid  = MidIn  * AudioAmount;
    float aBeat = BeatIn * AudioAmount;

    float pw      = clamp(BulbPower + aBass * 5.0, 2.0, 20.0);
    int   maxIter = DEIter;

    float az   = time * OrbitSpeed + aMid * 0.8;
    float el   = clamp(radians(CameraTilt) + sin(time * OrbitSpeed * 0.7) * 0.15, -1.45, 1.45);
    float dist = max(CameraDist - aBeat * 0.35, 1.3);
    float3 camDir = float3(cos(el) * sin(az), cos(el) * cos(az), sin(el));
    float3 camPos = camDir * dist;

    // The bulb's own axis is z, so z is up.
    float3 fw = -camDir;
    float3 rt = normalize(cross(fw, float3(0.0, 0.0, 1.0)));
    float3 up = cross(rt, fw);

    const float focal = 1.75;
    float2 scr = spAspectUV(input.uv, videoResolution) * float2(1.0, -1.0);
    float3 rd  = normalize(scr.x * rt + scr.y * up + fw * focal);
    float  pixelAngle = 2.0 / (focal * max(videoResolution.y, 1.0));

    float la = radians(LightAngle), lh = radians(LightHeight);
    float3 keyDir = normalize((rt * sin(la) - fw * cos(la)) * cos(lh) + up * sin(lh));
    float3 rimDir = normalize(-keyDir * 0.6 + fw * 0.9 + up * 0.35);

    float3 glowLin  = spSrgbToLinear(GlowColour.rgb);
    float3 lightLin = spSrgbToLinear(LightColour.rgb);
    float3 surfLin  = spSrgbToLinear(SurfaceColour.rgb);

    // The set for power n lies within radius 2^(1/(n-1)); the margin leaves room for glow.
    float bound = exp2(1.0 / max(pw - 1.0, 1.0)) + 0.8;
    float b     = dot(camPos, rd);
    float disc  = b * b - (dot(camPos, camPos) - bound * bound);

    float  glow = 0.0;
    bool   hit  = false;
    float3 trap = 1.0;
    float  t    = 0.0;

    if (disc > 0.0) {
        float root = sqrt(disc);
        float tEnd = -b + root;
        t = max(-b - root, 0.0);
        [loop] for (int s = 0; s < 110; ++s) {
            float d = deMandelbulb(camPos + rd * t, pw, maxIter, trap);
            if (d < max(pixelAngle * t * 0.6, 0.0002)) { hit = true; break; }
            float adv = d * 0.7;
            glow += adv * exp(-d * 11.0);
            t += adv;
            if (t > tEnd) break;
        }
    }

    float3 col = glowLin * 0.012 * (1.0 + 0.8 * scr.y);

    if (hit) {
        float3 pos = camPos + rd * t;
        float3 n   = calcNormal(pos, pw, maxIter, max(pixelAngle * t, 0.0004));
        if (dot(n, rd) > 0.0) n = normalize(n - rd * dot(n, rd) * 1.01);

        float  ao   = calcAO(pos, n, pw, maxIter);
        float  diff = saturate(dot(n, keyDir));
        float  sh   = diff > 0.0 ? softShadow(pos + n * max(pixelAngle * t * 2.0, 0.002), keyDir, pw, maxIter) : 0.0;
        float  rim  = saturate(dot(n, rimDir)) * ao;
        float  fres = pow(saturate(1.0 + dot(n, rd)), 4.0);
        float  spec = pow(saturate(dot(n, normalize(keyDir - rd))), 50.0);

        float3 tint   = bulbPalette(trap.x * 0.9 + trap.y * 0.35);
        float3 albedo = surfLin * lerp(float3(0.55, 0.55, 0.55), tint, PaletteAmount);
        albedo *= 0.55 + 0.45 * saturate(trap.z * 6.0);      // creases that fold onto the equator

        col  = albedo * lightLin * diff * sh * 3.0;
        col += albedo * glowLin * (0.05 + 0.10 * saturate(0.5 + 0.5 * dot(n, up))) * ao;
        col += glowLin * (rim * 0.9 + fres * 0.5 * ao) * (0.4 + albedo);
        col += lightLin * spec * sh * 0.8;
    }

    col += glowLin * glow * GlowAmount * (1.0 + aBeat * 1.2) * (hit ? 0.35 : 1.0);

    col *= Exposure;
    col *= spVignette(input.uv, VignetteAmt, 0.85);

    col = spLinearToSrgb(spTonemapACES(col));
    col = spDither(col, input.pos.xy, 1.0 / 255.0);
    return float4(saturate(col), 1.0);
}
