/*{
    "SHADER_TYPE": "video",
    "DESCRIPTION": "Turns footage into oil paint with an anisotropic Kuwahara filter. The direction the picture runs in is measured around every pixel and the brush is laid along it; each stroke takes its colour from whichever side of an edge is flattest, so edges stay sharp while everything between them collapses into flat dabs. Bristle combs ridges into the paint along the same direction and lights them from one side. Edge Selectivity runs from a soft blur to hard, blocky patches, and Detail Scales lays finer strokes over the broad ones.",
    "INPUTS": [
        {"NAME": "smoothRadius",  "LABEL": "Brush Radius",    "TYPE": "float", "MIN": 1.0, "MAX": 16.0, "STEP": 0.1,  "DEFAULT": 8.0},
        {"NAME": "orientSigma",   "LABEL": "Edge Selectivity","TYPE": "float", "MIN": 0.1, "MAX": 4.0,  "STEP": 0.01, "DEFAULT": 2.0},
        {"NAME": "sectorCount",   "LABEL": "Sectors",         "TYPE": "long",
         "VALUES": [4, 8], "LABELS": ["4 (fast)", "8 (quality)"], "DEFAULT": 8},
        {"NAME": "sharpStrength", "LABEL": "Sharpness",       "TYPE": "float", "MIN": 0.0, "MAX": 2.0,  "STEP": 0.01, "DEFAULT": 0.5},
        {"NAME": "satBoost",      "LABEL": "Saturation",      "TYPE": "float", "MIN": 0.0, "MAX": 2.5,  "STEP": 0.01, "DEFAULT": 1.15},
        {"NAME": "iterCount",     "LABEL": "Detail Scales",   "TYPE": "long",
         "VALUES": [1, 2, 3], "LABELS": ["1 (broad)", "2", "3 (fine)"], "DEFAULT": 1},
        {"NAME": "bristleAmt",    "LABEL": "Bristle",         "TYPE": "float", "MIN": 0.0, "MAX": 1.0,  "STEP": 0.01, "DEFAULT": 0.5},
        {"NAME": "strokeLength",  "LABEL": "Stroke Length",   "TYPE": "float", "MIN": 1.0, "MAX": 4.0,  "STEP": 0.01, "DEFAULT": 2.2},
        {"NAME": "bristleWidth",  "LABEL": "Bristle Width",   "TYPE": "float", "MIN": 0.5, "MAX": 4.0,  "STEP": 0.01, "DEFAULT": 1.0},
        {"NAME": "lightAngle",    "LABEL": "Light Angle (deg)","TYPE": "float","MIN": 0.0, "MAX": 360.0,"STEP": 1.0,  "DEFAULT": 125.0},
        {"NAME": "mixAmount",     "LABEL": "Mix",             "TYPE": "float", "MIN": 0.0, "MAX": 1.0,  "STEP": 0.01, "DEFAULT": 1.0}
    ]
}*/

// 1. A structure tensor over the brush footprint gives the direction along which the
//    picture changes least, and how strongly it has one.
// 2. The neighbourhood, stretched along that direction, is cut into sectors. The pixel
//    takes their means weighted against their own spread, so a sector that straddles an
//    edge loses to one that does not.
// 3. Noise smeared along the direction makes the bristle ridges, and the slope across
//    them is lit.
//
// Means are taken in linear light, since the mean of encoded values across an edge is
// darker than the light it stands for. The spread is measured on encoded values, where
// equal differences look equal.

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

// One brush: the variance-weighted colour, and the plain mean of the same footprint.
void brush(float2 uv, float2 px, float2 along, float2 across, float radius, int sectors, float q,
           out float3 tone, out float3 plain) {
    float3 acc = 0.0, all = 0.0;
    float  wsum = 0.0;
    float  arc  = SP_TAU / float(sectors);

    [loop] for (int s = 0; s < sectors; ++s) {
        float3 sumL = 0.0, sumE = 0.0, sumE2 = 0.0;
        float  sw = 0.0;
        [unroll] for (int k = 0; k < 9; ++k) {
            // Three rings of three, each ring turned a little so the taps do not line up.
            int   ring = (uint)k / 3u;
            float ang  = arc * (float(s) + (float((uint)k % 3u) - 1.0) * 0.36 + float(ring) * 0.11);
            float rad  = (float(ring) + 0.55) / 3.0;
            float2 o   = (along * cos(ang) + across * sin(ang)) * rad * radius;
            float3 e   = videoTexture.SampleLevel(videoSampler, uv + o * px, 0).rgb;
            float  w   = exp(-1.6 * rad * rad) * rad;
            sumL  += spSrgbToLinear(e) * w;
            sumE  += e * w;
            sumE2 += e * e * w;
            sw    += w;
        }
        sumE /= sw;
        float3 var = max(sumE2 / sw - sumE * sumE, 0.0);
        float  dev = sqrt(var.r + var.g + var.b);
        // Floored at about one code value, below which a difference is only noise.
        float  w   = pow(0.02 / (dev + 0.004), q);
        acc  += sumL / sw * w;
        wsum += w;
        all  += sumL / sw;
    }
    tone  = acc / max(wsum, 1e-12);
    plain = all / float(sectors);
}

float valueNoise(float2 p) {
    float2 i = floor(p), f = p - i;
    f = f * f * (3.0 - 2.0 * f);
    return lerp(lerp(spHash12(i),                    spHash12(i + float2(1.0, 0.0)), f.x),
                lerp(spHash12(i + float2(0.0, 1.0)), spHash12(i + float2(1.0, 1.0)), f.x), f.y);
}

// Paint height: noise averaged along the stroke, which leaves only the variation across it.
float ridge(float2 pix, float2 along, float width, float halfLen) {
    float h = 0.0;
    [unroll] for (int i = -4; i <= 4; ++i) {
        h += valueNoise((pix + along * halfLen * float(i) * 0.25) / width);
    }
    return h / 9.0;
}

float4 main(PS_INPUT input) : SV_TARGET {
    float2 px  = 1.0 / videoResolution;
    float2 pix = input.uv * videoResolution;
    // Brush sizes are in pixels of a 1080-line frame, so the painting looks the same at
    // any output size.
    float  scale  = max(videoResolution.y / 1080.0, 0.25);
    float  radius = max(smoothRadius, 1.0) * scale;

    // --- Direction of the picture ---
    float grid[16];
    float cellPx = max(radius * 0.55, 1.0);
    [unroll] for (int t = 0; t < 16; ++t) {
        float2 o = (float2((uint)t % 4u, (uint)t / 4u) - 1.5) * cellPx;
        grid[t] = spLuma(videoTexture.SampleLevel(videoSampler, input.uv + o * px, 0).rgb);
    }
    float3 J = 0.0;      // xx, yy, xy
    [unroll] for (int gy = 0; gy < 3; ++gy) {
        [unroll] for (int gx = 0; gx < 3; ++gx) {
            int   b  = gy * 4 + gx;
            float dx = (grid[b + 1] + grid[b + 5]) - (grid[b] + grid[b + 4]);
            float dy = (grid[b + 4] + grid[b + 5]) - (grid[b] + grid[b + 1]);
            J += float3(dx * dx, dy * dy, dx * dy) * (gx == 1 && gy == 1 ? 2.0 : 1.0);
        }
    }
    // Where the picture is flat it has no direction, and a slowly wandering one stands in
    // for the painter's hand.
    float  hand = noiseTexture.SampleLevel(noiseSampler, input.uv * float2(videoResolution.x / videoResolution.y, 1.0) * 0.45, 0).r;
    float  ha   = hand * SP_TAU * 1.5;
    float2 hn   = float2(-sin(ha), cos(ha));
    J += float3(hn.x * hn.x, hn.y * hn.y, hn.x * hn.y) * 0.004;

    float  diffJ = J.x - J.y;
    float  root  = sqrt(diffJ * diffJ + 4.0 * J.z * J.z);
    float  aniso = saturate(root / max(J.x + J.y, 1e-6));
    float  theta = 0.5 * atan2(2.0 * J.z, diffJ) + SP_PI * 0.5;     // along the edge, not across it
    float2 dir   = float2(cos(theta), sin(theta));
    float2 nrm   = float2(-dir.y, dir.x);

    float  stretch = lerp(1.0, sqrt(max(strokeLength, 1.0)), aniso);
    float2 along   = dir * stretch;
    float2 across  = nrm / stretch;

    // A real stroke edge wanders by a bristle or two.
    float2 uv = input.uv;
    float  bw = max(bristleWidth * 2.2 * scale, 1.1);
    if (bristleAmt > 0.0) {
        uv += nrm * (valueNoise(pix / (bw * 1.7)) - 0.5) * bristleAmt * bw * 1.6 * px;
    }

    // --- Paint ---
    float q = orientSigma * 2.0;
    float3 tone, plain;
    brush(uv, px, along, across, radius, sectorCount, q, tone, plain);
    if (iterCount >= 2) {
        float3 t2, p2;
        brush(uv, px, along, across, radius * 0.5, sectorCount, q, t2, p2);
        tone = lerp(tone, t2, 0.5);
        plain = lerp(plain, p2, 0.5);
    }
    if (iterCount >= 3) {
        float3 t3, p3;
        brush(uv, px, along, across, radius * 0.25, sectorCount, q, t3, p3);
        tone = lerp(tone, t3, 0.4);
        plain = lerp(plain, p3, 0.4);
    }

    // Local contrast against the plain mean of the same footprint.
    float3 lin = max(tone + (tone - plain) * sharpStrength, 0.0);
    lin = max(lerp(spLuma(lin).xxx, lin, satBoost), 0.0);

    // --- Ridges ---
    if (bristleAmt > 0.0) {
        float len = bw * 7.0;
        float hA = ridge(pix + nrm * bw * 0.45, dir, bw, len);
        float hB = ridge(pix - nrm * bw * 0.45, dir, bw, len);
        float la = radians(lightAngle);
        float facing = dot(nrm, float2(cos(la), -sin(la)));
        float slope  = (hB - hA) * 5.0;
        // The ridges that run toward the light have no shaded side, so half of the relief
        // stays with the height itself.
        float relief = slope * facing * 1.1 + ((hA + hB) * 0.5 - 0.5) * 1.1;
        lin *= max(1.0 + relief * bristleAmt, 0.1);
        float shine = pow(saturate(0.45 + slope * facing), 6.0);
        lin += shine * bristleAmt * 0.18 * (0.15 + spLuma(lin));
    }

    float3 src = spSrgbToLinear(videoTexture.SampleLevel(videoSampler, input.uv, 0).rgb);
    float3 col = spLinearToSrgb(lerp(src, lin, mixAmount));
    col = spDither(col, input.pos.xy, 1.0 / 255.0);
    return float4(saturate(col), 1.0);
}
