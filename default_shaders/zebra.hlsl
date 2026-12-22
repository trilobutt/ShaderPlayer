/*{
    "SHADER_TYPE": "video",
    "DESCRIPTION": "Exposure warning stripes. Diagonal stripes cover everything whose Rec.709 luma is at or above the upper threshold, marking what is about to clip, and stripes leaning the other way optionally mark everything at or below the lower threshold. The picture stays visible between the stripes. Stripe width is relative to frame height, so the pattern reads the same at any output resolution.",
    "INPUTS": [
        {"NAME": "UpperThreshold", "LABEL": "Highlights Threshold", "TYPE": "float",
         "MIN": 0.0, "MAX": 1.0, "DEFAULT": 0.9, "STEP": 0.01},
        {"NAME": "LowerThreshold", "LABEL": "Shadows Threshold",    "TYPE": "float",
         "MIN": 0.0, "MAX": 1.0, "DEFAULT": 0.05, "STEP": 0.01},
        {"NAME": "StripeWidth",    "LABEL": "Stripe Width",         "TYPE": "float",
         "MIN": 0.005, "MAX": 0.1, "DEFAULT": 0.018, "STEP": 0.001},
        {"NAME": "ShowShadows",    "LABEL": "Show Shadow Zebra",    "TYPE": "bool",
         "DEFAULT": false},
        {"NAME": "HighColour",     "LABEL": "Highlight Stripe",     "TYPE": "color",
         "DEFAULT": [1.0, 0.92, 0.0, 1.0]},
        {"NAME": "ShadowColour",   "LABEL": "Shadow Stripe",        "TYPE": "color",
         "DEFAULT": [0.2, 0.5, 1.0, 1.0]},
        {"NAME": "CrawlSpeed",     "LABEL": "Crawl Speed",          "TYPE": "float",
         "MIN": 0.0, "MAX": 4.0, "DEFAULT": 0.0, "STEP": 0.05},
        {"NAME": "Opacity",        "LABEL": "Stripe Opacity",       "TYPE": "float",
         "MIN": 0.0, "MAX": 1.0, "DEFAULT": 1.0, "STEP": 0.01}
    ]
}*/

// Zebra exposure checker. The thresholds are levels of the encoded signal, and the
// threshold test stays hard: a monitoring tool answers which side of the line a pixel is
// on, and a feathered edge would blur that answer. Only the stripes are antialiased.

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

// Coloured stripe with a dark keyline on both sides, over the picture. The keyline keeps a
// yellow stripe legible on a white sky. x is the stripe coordinate in periods and w its
// footprint, taken analytically because x is used folded.
float3 stripes(float3 pic, float3 ink, float x, float w) {
    float d     = abs(frac(x) - 0.5);           // 0 at the stripe's centre line
    float core  = 1.0 - smoothstep(0.20 - w, 0.20 + w, d);
    float keyed = 1.0 - smoothstep(0.29 - w, 0.29 + w, d);
    return lerp(pic, lerp(pic * (1.0 - keyed), ink, core), Opacity);
}

float4 main(PS_INPUT input) : SV_TARGET {
    float4 col  = videoTexture.SampleLevel(videoSampler, input.uv, 0);
    float  luma = spLuma(col.rgb);

    float2 px     = input.uv * videoResolution;
    float  period = max(videoResolution.y * StripeWidth, 2.0);
    float  foot   = 0.7071 / period;
    float  crawl  = time * CrawlSpeed;

    if (luma >= UpperThreshold) {
        col.rgb = stripes(col.rgb, HighColour.rgb, (px.x + px.y) / period - crawl, foot);
    } else if (ShowShadows && luma <= LowerThreshold) {
        col.rgb = stripes(col.rgb, ShadowColour.rgb, (px.x - px.y) / period - crawl, foot);
    }

    return col;
}
