/*{
    "SHADER_TYPE": "video",
    "DESCRIPTION": "Chrominance scope. The frame is sampled on a grid and plotted as Rec.709 CbCr, blue to the right and red up, with neutral grey at the centre and a circular graticule ticked every 10 degrees and boxes at the 75% colour-bar targets. Each point of the trace takes the average colour of the video samples that landed there. Judge white balance by how far the cloud sits off centre, saturation by its extent, and skin tone by whether faces fall along the marked line at 123 degrees.",
    "INPUTS": [
        {"NAME": "GridSize",   "LABEL": "Sample Grid",  "TYPE": "float",
         "MIN": 8.0, "MAX": 48.0, "DEFAULT": 28.0, "STEP": 1.0},
        {"NAME": "Brightness", "LABEL": "Brightness",   "TYPE": "float",
         "MIN": 1.0, "MAX": 30.0, "DEFAULT": 12.0, "STEP": 0.1},
        {"NAME": "BlendVideo", "LABEL": "Video Blend",  "TYPE": "float",
         "MIN": 0.0, "MAX": 1.0, "DEFAULT": 0.0, "STEP": 0.01},
        {"NAME": "Sigma",      "LABEL": "Spread",       "TYPE": "float",
         "MIN": 0.003, "MAX": 0.1, "DEFAULT": 0.01, "STEP": 0.001},
        {"NAME": "Zoom",       "LABEL": "Zoom",         "TYPE": "float",
         "MIN": 1.0, "MAX": 5.0, "DEFAULT": 1.0, "STEP": 0.1},
        {"NAME": "ShowSkin",   "LABEL": "Skin Line",    "TYPE": "bool", "DEFAULT": true},
        {"NAME": "ShowTargets","LABEL": "75% Targets",  "TYPE": "bool", "DEFAULT": true},
        {"NAME": "GridOpacity","LABEL": "Graticule Opacity", "TYPE": "float",
         "MIN": 0.0, "MAX": 1.0, "DEFAULT": 0.6, "STEP": 0.01},
        {"NAME": "GridColour", "LABEL": "Graticule Colour",  "TYPE": "color",
         "DEFAULT": [0.85, 0.88, 0.92, 1.0]}
    ]
}*/

// Vectorscope: CbCr distribution of the encoded signal, both axes normalised to
// -0.5..+0.5. No tonemap and no dither: the output is a measurement.
//
// Cost is GridSize squared fetches for each pixel inside the scope circle.

Texture2D    videoTexture : register(t0);
SamplerState videoSampler : register(s0);
Texture2D    noiseTexture : register(t1);
SamplerState noiseSampler : register(s1);

cbuffer Constants : register(b0) {
    float  time;
    float  padding1;
    float2 resolution;
    float2 videoResolution;
    float2 padding2;
    float4 custom[8];
};

struct PS_INPUT {
    float4 pos : SV_POSITION;
    float2 uv  : TEXCOORD0;
};

// The scope circle's diameter as a fraction of the shorter side.
static const float kFill = 0.94;

float2 toCbCr(float3 rgb) {
    return float2(dot(rgb, float3(-0.1146, -0.3854,  0.5000)),
                  dot(rgb, float3( 0.5000, -0.4542, -0.0458)));
}

// 3x5 pixel glyphs, one bit per pixel, top-left first: R, G, B, Y, C, M.
static const int kLetters[6] = { 0x6BAD, 0x796F, 0x6BAE, 0x5A92, 0x7927, 0x5FED };

float glyphBit(int bits, int2 c) {
    if (c.x < 0 || c.x > 2 || c.y < 0 || c.y > 4) return 0.0;
    return ((bits >> (14 - (c.y * 3 + c.x))) & 1) ? 1.0 : 0.0;
}

// Coverage of a line of half-width w pixels at distance d pixels.
float stroke(float d, float w) {
    return 1.0 - smoothstep(w - 0.5, w + 0.5, abs(d));
}

float4 main(PS_INPUT input) : SV_TARGET {
    float2 res = max(videoResolution, 1.0);

    // Square plot centred in the frame: CbCr angles are the reading, so the circle has to
    // be a circle whatever the frame's aspect. s spans the scope, c is chrominance.
    float  sidePx = min(res.x, res.y) * kFill;
    float2 s      = (input.uv - 0.5) * res * float2(1.0, -1.0) / sidePx;
    float  rim    = length(s);
    float2 c      = s / Zoom;
    float  toPx   = sidePx * Zoom;          // pixels per unit of CbCr

    float3 col = 0.0;

    if (rim < 0.505) {
        int    n       = int(GridSize);
        float  sigma   = Sigma / Zoom;
        float  invSig2 = 1.0 / (2.0 * sigma * sigma);
        float  total   = 0.0;
        float3 accum   = 0.0;

        [loop]
        for (int row = 0; row < n; row++) {
            [loop]
            for (int k = 0; k < n; k++) {
                // Jittered within its cell: a regular lattice beats against any repeating
                // texture in the picture and reports a hue that is not representative.
                float2 cellId = float2(k, row);
                float2 at     = (cellId + spHash22(cellId + 0.5)) / float(n);
                float3 rgb    = videoTexture.SampleLevel(videoSampler, at, 0).rgb;
                float2 d      = toCbCr(rgb) - c;
                float  w      = exp(-min(dot(d, d) * invSig2, 40.0));
                total += w;
                accum += rgb * w;
            }
        }

        // Square root before the shoulder: a sparse saturated accent and the dense neutral
        // core differ by a factor of hundreds, and both have to be readable.
        float density = total / float(n * n);
        density = 1.0 - exp(-sqrt(density * 0.02 / Sigma) * Brightness * 0.35);

        // The trace carries the sampled hue at full value, so dark but saturated picture
        // areas still plot legibly.
        float3 hue = accum / max(total, 1e-6);
        hue /= max(max(hue.r, max(hue.g, hue.b)), 1e-3);
        col = lerp(hue, 1.0.xxx, 0.12) * density;
    }

    // --- Graticule ---
    float  unit = max(min(res.x, res.y) / 1080.0, 0.5);
    float2 cPx  = c * toPx;
    float  rPx  = rim * sidePx;
    float3 ink  = GridColour.rgb * GridOpacity;
    float3 grat = 0.0;

    grat = max(grat, ink * 0.75 * stroke(rPx - 0.5 * sidePx, unit));
    if (rim < 0.5) {
        grat = max(grat, ink * 0.28 * stroke(rPx - 0.25 * toPx, unit * 0.5));
        grat = max(grat, ink * 0.34 * max(stroke(cPx.x, unit * 0.5), stroke(cPx.y, unit * 0.5)));

        // Degree ticks on the rim. The angular distance is scaled to pixels after the
        // fold, so the ticks keep one width all the way round.
        float ang  = atan2(s.y, s.x) * (180.0 / SP_PI);
        float tick = abs(frac(ang / 10.0 + 0.5) - 0.5) * 10.0 * (SP_PI / 180.0) * rPx;
        if (rim > 0.485) grat = max(grat, ink * 0.75 * stroke(tick, unit * 0.5));

        // Skin line: 123 degrees from +Cb, where skin of every shade falls.
        if (ShowSkin) {
            const float2 skinDir = float2(-0.54464, 0.83867);
            float perp = (s.x * skinDir.y - s.y * skinDir.x) * sidePx;
            if (dot(s, skinDir) > 0.0) {
                grat = max(grat, float3(1.0, 0.62, 0.30) * GridOpacity * stroke(perp, unit));
            }
        }
    }

    // 75% colour-bar targets, as boxes so the trace shows through them.
    if (ShowTargets) {
        const float3 primaries[6] = {
            float3(1, 0, 0), float3(0, 1, 0), float3(0, 0, 1),
            float3(1, 1, 0), float3(0, 1, 1), float3(1, 0, 1)
        };
        float cell = max(floor(min(res.x, res.y) / 270.0), 1.0);
        [unroll]
        for (int i = 0; i < 6; i++) {
            float2 target = toCbCr(primaries[i]) * 0.75;
            if (length(target) * Zoom > 0.47) continue;
            float2 d    = (c - target) * toPx;
            float3 mark = lerp(primaries[i], 1.0.xxx, 0.35) * min(GridOpacity * 1.6, 1.0);
            float  box  = max(abs(d.x), abs(d.y)) - 13.0 * unit;
            grat = max(grat, mark * stroke(box, unit));

            // Letter beside the box, on its outer side.
            float2 at = target * toPx + normalize(target) * 36.0 * unit;
            float2 g  = float2(cPx.x - at.x, at.y - cPx.y) + cell * float2(1.5, 2.5);
            grat = max(grat, mark * glyphBit(kLetters[i], int2(floor(g / cell))));
        }
    }

    col = saturate(max(col, grat));

    float3 video = videoTexture.SampleLevel(videoSampler, input.uv, 0).rgb;
    return float4(lerp(col, video, BlendVideo), 1.0);
}
