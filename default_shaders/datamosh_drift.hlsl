/*{
    "SHADER_TYPE": "video",
    "DESCRIPTION": "Datamoshing: the look of a compressed stream that has lost its keyframes, so motion vectors keep dragging old pixels around. Each macroblock is predicted from a displaced block of the frame before, and the chain is followed back through several frames, which tears the picture into nested, sliding blocks. Damage builds over time in patches and clears when a patch refreshes; there is no real motion analysis, the vectors come from a synthetic flow field.",
    "INPUTS": [
        {"NAME": "blockSz",       "LABEL": "Block Size",    "TYPE": "float", "MIN": 4.0,  "MAX": 64.0, "STEP": 1.0,  "DEFAULT": 16.0},
        {"NAME": "vectorScale",   "LABEL": "Vector Scale",  "TYPE": "float", "MIN": 0.0,  "MAX": 2.0,  "STEP": 0.01, "DEFAULT": 0.7},
        {"NAME": "refreshRate",   "LABEL": "Refresh Rate",  "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "STEP": 0.01, "DEFAULT": 0.08},
        {"NAME": "blendWeight",   "LABEL": "Blend",         "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "STEP": 0.01, "DEFAULT": 1.0},
        {"NAME": "errorDiffusion","LABEL": "Error Diffusion","TYPE": "float","MIN": 0.0,  "MAX": 1.0,  "STEP": 0.01, "DEFAULT": 0.35},
        {"NAME": "smearAmt",      "LABEL": "Smear",         "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "STEP": 0.01, "DEFAULT": 0.5},
        {"NAME": "glitchAmt",     "LABEL": "Glitch Amount", "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "STEP": 0.01, "DEFAULT": 0.15},
        {"NAME": "flowSize",      "LABEL": "Flow Size",     "TYPE": "float", "MIN": 0.5,  "MAX": 8.0,  "STEP": 0.1,  "DEFAULT": 2.2},
        {"NAME": "flowSpeed",     "LABEL": "Flow Speed",    "TYPE": "float", "MIN": 0.0,  "MAX": 2.0,  "STEP": 0.01, "DEFAULT": 0.25},
        {"NAME": "dragAngle",     "LABEL": "Drag Direction","TYPE": "float", "MIN": 0.0,  "MAX": 360.0,"STEP": 1.0,  "DEFAULT": 270.0},
        {"NAME": "dragAmt",       "LABEL": "Drag Amount",   "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "STEP": 0.01, "DEFAULT": 0.35},
        {"NAME": "coverage",      "LABEL": "Damage Coverage","TYPE": "float","MIN": 0.0,  "MAX": 1.0,  "STEP": 0.01, "DEFAULT": 0.65}
    ]
}*/

// Prediction chain. A P-frame block is a copy of the previous frame at an offset, and
// that copy was itself predicted from the frame before it. With no previous frame to
// read, the chain is followed analytically: look up the vector of the block a point
// sits in, step along it, look up the vector of the block it lands in, and repeat.
//
// Block edges stay hard on purpose: a compression block boundary is the artefact.
// The displaced coordinate jumps at each one, so every fetch is SampleLevel.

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

float2 vecNoise(float2 p) {
    float2 i = floor(p);
    float2 f = p - i;
    f = f * f * (3.0 - 2.0 * f);
    float2 a = lerp(spHash22(i),                   spHash22(i + float2(1.0, 0.0)), f.x);
    float2 b = lerp(spHash22(i + float2(0.0, 1.0)), spHash22(i + float2(1.0, 1.0)), f.x);
    return lerp(a, b, f.y) * 2.0 - 1.0;
}

static const int kChain = 10;

float4 main(PS_INPUT input) : SV_TARGET {
    float2 uv  = input.uv;
    float2 res = max(videoResolution, 1.0);
    float  blk = max(blockSz, 1.0);

    // Large partitions sit where the motion is dull and small ones where it is not, as
    // an encoder's rate control leaves them: a quarter of the 2x2 groups are merged.
    float2 pix   = uv * res;
    float2 group = floor(pix / (blk * 2.0));
    float  cellB = (spHash12(group + 3.7) < 0.25) ? blk * 2.0 : blk;
    float2 homeBlock = floor(pix / cellB);

    // Damage per patch: it ramps up from a refresh and holds until the next one. The
    // patches are staggered, so some of the frame is always broken.
    float2 region = vecNoise((homeBlock + 0.5) * cellB / res.y * 3.0 + 11.0);
    float  age    = frac(region.x * 1.7 + region.y * 0.9 + spHash12(homeBlock) * 0.12
                         + time * refreshRate);
    float  damage = smoothstep(1.0 - coverage, 1.0 - coverage + 0.25, age * 0.8 + 0.2 * coverage)
                  * step(1e-4, coverage);

    float  dragA = radians(dragAngle);
    float2 drag  = float2(cos(dragA), -sin(dragA)) * dragAmt;
    float  t     = time * flowSpeed;

    // One link moves a point by up to about a block.
    float2 q     = pix;
    [loop]
    for (int k = 0; k < kChain; ++k) {
        float2 b  = floor(q / cellB);
        float2 bc = (b + 0.5) * cellB / res.y;
        float2 mv = vecNoise(bc * flowSize + float2(t, -t * 0.7) - float(k) * 0.05) * 1.3 + drag;
        // Error diffusion: the vectors of single blocks go wrong, more as the chain
        // gets older.
        float2 err = spHash22(b + float(k) * 17.0 + floor(t * 6.0) * 5.0) * 2.0 - 1.0;
        mv = lerp(mv, err * 1.6, errorDiffusion * step(0.72, spHash12(b + 9.1 + float(k))));
        q -= mv * vectorScale * damage * blk * 1.1;
    }

    float2 driftUV = 1.0 - abs(1.0 - abs(q / res));
    float2 trail   = (pix - q) / res;

    float3 clean = spSrgbToLinear(videoTexture.SampleLevel(videoSampler, uv, 0).rgb);
    float3 col   = spSrgbToLinear(videoTexture.SampleLevel(videoSampler, driftUV, 0).rgb);

    // Smear: a stale reference predicted over and over reads as a streak along the
    // path it was dragged.
    if (smearAmt > 1e-3) {
        float3 sum  = col;
        float  wsum = 1.0;
        [unroll]
        for (int s = 1; s <= 7; ++s) {
            float  f  = (float(s) - 0.5) / 7.0;
            float  w  = 1.0 - f * 0.7;
            float2 tq = driftUV + trail * f * smearAmt * 0.6;
            sum  += spSrgbToLinear(videoTexture.SampleLevel(videoSampler, 1.0 - abs(1.0 - abs(tq)), 0).rgb) * w;
            wsum += w;
        }
        col = lerp(col, sum / wsum, saturate(smearAmt * 1.5));
    }

    // Glitch: a block decodes with its chroma planes read from the wrong place, held
    // for a few frames at a time.
    float  beat  = floor(time * 5.0);
    float2 rnd   = spHash22(homeBlock + beat * 3.1);
    float  runs  = step(1.0 - glitchAmt * 0.45, spHash12(float2(floor(homeBlock.x / 5.0) + beat, homeBlock.y)));
    float  trig  = runs * step(0.25, rnd.y) * step(0.001, glitchAmt) * step(0.02, damage);
    float2 gOff  = float2(rnd.x - 0.5, 0.0) * blk * 5.0 / res;
    float  rCh   = spSrgbToLinear(videoTexture.SampleLevel(videoSampler, saturate(driftUV + gOff), 0).rgb).r;
    float  bCh   = spSrgbToLinear(videoTexture.SampleLevel(videoSampler, saturate(driftUV - gOff), 0).rgb).b;
    col = lerp(col, float3(rCh, col.g, bCh), trig);

    col = spLinearToSrgb(lerp(clean, col, blendWeight));
    col = spDither(col, input.pos.xy, 1.0 / 255.0);
    return float4(saturate(col), 1.0);
}
