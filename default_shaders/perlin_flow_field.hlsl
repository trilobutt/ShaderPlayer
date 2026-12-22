/*{
    "SHADER_TYPE": "generative",
    "DESCRIPTION": "A divergence-free flow made visible as combed fibre. The curl of a fractal Perlin stream function gives a direction at every pixel, and grain is smeared along that direction by line integral convolution, which draws the fine strands. The strands are lit as silk is, brightest where they lie across the light, so the large swirls of the field show as moving bands of sheen. Colour by Angle picks the colour from the local flow direction.",
    "INPUTS": [
        {"NAME": "noiseFreq",      "LABEL": "Noise Scale",   "TYPE": "float", "MIN": 0.5,  "MAX": 12.0, "DEFAULT": 2.2, "STEP": 0.1},
        {"NAME": "octaveCount",    "LABEL": "Octaves",       "TYPE": "long",
         "VALUES": [1,2,3,4,5,6], "LABELS": ["1","2","3","4","5","6"], "DEFAULT": 3},
        {"NAME": "persistence",    "LABEL": "Persistence",   "TYPE": "float", "MIN": 0.1,  "MAX": 0.9,  "DEFAULT": 0.45, "STEP": 0.01},
        {"NAME": "lacunarity",     "LABEL": "Lacunarity",    "TYPE": "float", "MIN": 1.2,  "MAX": 4.0,  "DEFAULT": 2.0, "STEP": 0.05},
        {"NAME": "trailFade",      "LABEL": "Trail Length",  "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "DEFAULT": 0.8, "STEP": 0.01},
        {"NAME": "stepSz",         "LABEL": "Step Size",     "TYPE": "float", "MIN": 0.5,  "MAX": 8.0,  "DEFAULT": 3.0, "STEP": 0.1},
        {"NAME": "colourByAngle",  "LABEL": "Colour By Angle","TYPE": "bool", "DEFAULT": true},
        {"NAME": "fibreDetail",    "LABEL": "Fibre Detail",  "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "DEFAULT": 0.5, "STEP": 0.01},
        {"NAME": "FlowTint",       "LABEL": "Flow Tint",      "TYPE": "color","DEFAULT": [1.0,1.0,1.0,1.0]},
        {"NAME": "paletteShift",   "LABEL": "Palette Shift",  "TYPE": "float","MIN": 0.0,  "MAX": 1.0,  "DEFAULT": 0.0, "STEP": 0.01},
        {"NAME": "glowAmount",     "LABEL": "Glow",           "TYPE": "float","MIN": 0.0,  "MAX": 4.0,  "DEFAULT": 1.0, "STEP": 0.05},
        {"NAME": "exposure",       "LABEL": "Exposure",       "TYPE": "float","MIN": 0.1,  "MAX": 4.0,  "DEFAULT": 1.0, "STEP": 0.05},
        {"NAME": "vignetteAmt",    "LABEL": "Vignette",       "TYPE": "float","MIN": 0.0,  "MAX": 1.0,  "DEFAULT": 0.35, "STEP": 0.01},
        {"NAME": "audioAmount",    "LABEL": "Audio Amount",  "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "DEFAULT": 0.6, "STEP": 0.01},
        {"NAME": "bassIn",         "LABEL": "Bass",          "TYPE": "audio", "BAND": "bass"},
        {"NAME": "midIn",          "LABEL": "Mid",           "TYPE": "audio", "BAND": "mid"},
        {"NAME": "beatIn",         "LABEL": "Beat",          "TYPE": "audio", "BAND": "beat"},
        {"NAME": "sheenAmt",       "LABEL": "Sheen",         "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "DEFAULT": 0.75, "STEP": 0.01},
        {"NAME": "lightAngle",     "LABEL": "Light Angle",   "TYPE": "float", "MIN": 0.0,  "MAX": 360.0,"DEFAULT": 60.0, "STEP": 1.0},
        {"NAME": "flowSpeed",      "LABEL": "Flow Speed",    "TYPE": "float", "MIN": 0.0,  "MAX": 3.0,  "DEFAULT": 0.6, "STEP": 0.05},
        {"NAME": "ColourA",        "LABEL": "Colour A",      "TYPE": "color", "DEFAULT": [0.95,0.30,0.12,1.0]},
        {"NAME": "ColourB",        "LABEL": "Colour B",      "TYPE": "color", "DEFAULT": [0.98,0.78,0.36,1.0]},
        {"NAME": "ColourC",        "LABEL": "Colour C",      "TYPE": "color", "DEFAULT": [0.05,0.35,0.50,1.0]}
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

#define LIC_STEPS 24

// Gradient noise with its analytic derivative: x = value, yz = gradient. The lattice
// gradients all turn by the same angle, given as (cos, sin), which makes the field churn in
// place instead of sliding across the frame. Hashed rather than read from the noise
// texture, whose tile is visible at these scales and whose 8 bits are too coarse to
// differentiate.
float3 gradNoise(float2 p, float2 turn) {
    float2 i = floor(p), f = p - i;
    float2 u  = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
    float2 du = 30.0 * f * f * (f * (f - 2.0) + 1.0);

    float2 ga = spHash22(i) * 2.0 - 1.0;
    float2 gb = spHash22(i + float2(1.0, 0.0)) * 2.0 - 1.0;
    float2 gc = spHash22(i + float2(0.0, 1.0)) * 2.0 - 1.0;
    float2 gd = spHash22(i + float2(1.0, 1.0)) * 2.0 - 1.0;
    ga = float2(ga.x * turn.x - ga.y * turn.y, ga.x * turn.y + ga.y * turn.x);
    gb = float2(gb.x * turn.x - gb.y * turn.y, gb.x * turn.y + gb.y * turn.x);
    gc = float2(gc.x * turn.x - gc.y * turn.y, gc.x * turn.y + gc.y * turn.x);
    gd = float2(gd.x * turn.x - gd.y * turn.y, gd.x * turn.y + gd.y * turn.x);

    float va = dot(ga, f);
    float vb = dot(gb, f - float2(1.0, 0.0));
    float vc = dot(gc, f - float2(0.0, 1.0));
    float vd = dot(gd, f - float2(1.0, 1.0));

    float  k  = va - vb - vc + vd;
    float  v  = va + u.x * (vb - va) + u.y * (vc - va) + u.x * u.y * k;
    float2 dv = ga + u.x * (gb - ga) + u.y * (gc - ga) + u.x * u.y * (ga - gb - gc + gd)
              + du * (u.yx * k + float2(vb, vc) - va);
    return float3(v, dv);
}

// Stream function and its gradient. Persistence weights each octave's contribution to the
// velocity, so amplitudes in the stream function itself fall by a further 1/lacunarity.
float3 streamField(float2 p, float4 turns[3]) {
    float3 sum = 0.0;
    float  amp = 1.0, freq = 1.0;
    [loop]
    for (int i = 0; i < octaveCount; i++) {
        float4 t = turns[(uint)i >> 1];
        float3 n = gradNoise(p * freq + float2(17.3, 5.9) * float(i), (i & 1) ? t.zw : t.xy);
        sum  += float3(n.x / freq, n.yz) * amp;
        freq *= lacunarity;
        amp  *= persistence;
    }
    // A steady cross-flow under the turbulence. It strings the eddies along sweeping bands
    // where noise alone would tile the frame with equal swirls.
    const float2 wind = float2(-0.16, 0.34);
    return sum + float3(dot(p, wind) * 0.25, wind);
}

// Bilinear value noise: the grain that gets combed.
float grain(float2 q) {
    float2 i = floor(q), f = q - i;
    f = f * f * (3.0 - 2.0 * f);
    return lerp(lerp(spHash12(i), spHash12(i + float2(1.0, 0.0)), f.x),
                lerp(spHash12(i + float2(0.0, 1.0)), spHash12(i + 1.0), f.x), f.y);
}

float2 unitDir(float2 v) { return v * rsqrt(max(dot(v, v), 1e-12)); }

float3 rampCyclic(float s) {
    float3 a = spSrgbToLinear(ColourA.rgb);
    float3 b = spSrgbToLinear(ColourB.rgb);
    float3 c = spSrgbToLinear(ColourC.rgb);
    float  seg = frac(s) * 3.0;
    float  f   = smoothstep(0.0, 1.0, frac(seg));
    float3 c0  = (seg < 1.0) ? a : (seg < 2.0) ? b : c;
    float3 c1  = (seg < 1.0) ? b : (seg < 2.0) ? c : a;
    return lerp(c0, c1, f);
}

float4 main(PS_INPUT input) : SV_TARGET {
    float2 res = max(videoResolution, 1.0);

    // Bass lengthens the strands, mid pushes the flow along, beats flare the sheen.
    float aBass = bassIn * audioAmount;
    float aMid  = midIn  * audioAmount;
    float aBeat = beatIn * audioAmount;

    // Field coordinates: y spans noiseFreq cells. unit is one pixel of a 1080-line frame.
    float2 p    = (input.uv - 0.5) * float2(res.x / res.y, 1.0) * noiseFreq;
    float  unit = noiseFreq / 1080.0;

    // Finer octaves turn faster, as small eddies do.
    float4 turns[3];
    [unroll]
    for (int o = 0; o < 3; o++) {
        float a = time * 0.10 * pow(1.5, float(o) * 2.0) + float(o) * 1.3;
        float b = time * 0.10 * pow(1.5, float(o) * 2.0 + 1.0) + float(o) * 2.1 + 0.7;
        turns[o] = float4(cos(a), sin(a), cos(b), sin(b));
    }

    float3 here = streamField(p, turns);
    float2 dir0 = unitDir(float2(here.z, -here.y));
    float  speed = length(here.yz);

    // --- Line integral convolution, half the steps each way ---
    int   half0   = clamp(int(2.0 + (trailFade + aBass * 0.6) * float(LIC_STEPS / 2 - 2)), 2, LIC_STEPS / 2);
    float stepLen = stepSz * unit;
    float cellF   = 1.0 / (2.6 * unit);             // coarse grain, 2.6 px at 1080 lines
    float fineF   = 1.0 / (1.3 * unit);

    // The kernel is a fixed taper times a travelling wave, so the strands appear to run
    // along the flow while the grain underneath stays put.
    float run  = time * flowSpeed + aMid * 1.5;
    float sum  = 0.0, wSum = 0.0;
    float g0   = lerp(grain(p * cellF + 71.0), grain(p * fineF + 13.0), fibreDetail * 0.6);
    float w0   = 1.0 + 0.7 * cos(SP_TAU * run);
    sum  += g0 * w0;
    wSum += w0;

    [loop]
    for (int side = 0; side < 2; side++) {
        float  sgn = (side == 0) ? 1.0 : -1.0;
        float2 q   = p;
        float2 d   = dir0;
        [loop]
        for (int s = 1; s <= half0; s++) {
            q += d * sgn * stepLen;
            float g = lerp(grain(q * cellF + 71.0), grain(q * fineF + 13.0), fibreDetail * 0.6);
            float x = float(s) / float(half0 + 1);
            float w = (0.5 + 0.5 * cos(SP_PI * x)) * (1.0 + 0.7 * cos(SP_TAU * (sgn * x * 0.75 - run)));
            sum  += g * w;
            wSum += w;
            float3 f = streamField(q, turns);
            d = unitDir(float2(f.z, -f.y));
        }
    }

    // Averaging n independent grains narrows the spread by sqrt(n); undo it so strand
    // contrast does not depend on Trail Length.
    float strand = (sum / max(wSum, 1e-4) - 0.5) * sqrt(float(half0) + 1.0) * 1.7;
    strand = clamp(strand, -1.0, 1.0);

    // --- Silk shading ---
    // A thread reflects a cone about its own direction, so brightness depends on the angle
    // between thread and light. The strand value tilts each thread a little, which breaks
    // the highlight into individual fibres.
    float  la    = radians(lightAngle);
    float  tl    = dot(dir0, float2(cos(la), -sin(la)));
    tl = clamp(tl + strand * 0.22, -1.0, 1.0);
    float  sinTL = sqrt(max(1.0 - tl * tl, 0.0));
    float  sheen = pow(sinTL, 14.0);

    // Crests of the stream function stand toward the viewer and troughs fall away.
    float depth = smoothstep(-0.55, 0.45, here.x);

    float turnPos = atan2(dir0.y, dir0.x) / SP_TAU;
    float3 tone   = colourByAngle ? rampCyclic(turnPos + 0.08 * here.x + paletteShift)
                                  : rampCyclic(here.x * 0.9 + 0.1 + paletteShift);

    float  comb = 0.5 + 0.5 * strand;
    float3 col  = tone * (0.05 + 0.80 * comb * comb) * lerp(0.4, 1.1, depth);
    col *= lerp(1.0, 0.45 + 0.75 * sinTL, sheenAmt);
    col += lerp(tone, 1.0.xxx, 0.10) * sheen * sheenAmt * (0.15 + 0.95 * comb)
         * lerp(0.3, 1.0, depth) * (0.65 + aBeat * 1.4);

    // Fast parts of the flow carry light in their brightest strands.
    float hot = saturate(strand * 1.3) * smoothstep(0.5, 1.5, speed);
    col += tone * hot * hot * glowAmount * 0.9;

    col *= spSrgbToLinear(FlowTint.rgb) * exposure * 1.35;
    col *= spVignette(input.uv, vignetteAmt, 0.8);

    col = spLinearToSrgb(spTonemapTanh(col));
    col = spDither(col, input.pos.xy, 1.0 / 255.0);
    return float4(saturate(col), 1.0);
}
