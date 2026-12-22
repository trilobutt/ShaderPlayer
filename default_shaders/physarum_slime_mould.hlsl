/*{
    "SHADER_TYPE": "generative",
    "DESCRIPTION": "The feeding network of the slime mould Physarum polycephalum on agar. Veins of several calibres form a mesh between food sources, thick trunks first and capillaries in the gaps, and the whole body stops at a ragged growth front around the food it has found. Each vein is lit as a wet, translucent tube, and waves of streaming cytoplasm run outward from the food, swelling and brightening the veins as they pass. The mesh is constructed directly, so it shows the organism's form without simulating its growth.",
    "INPUTS": [
        {"NAME": "sensorAngleDeg", "LABEL": "Sensor Angle",  "TYPE": "float", "MIN": 5.0,  "MAX": 90.0, "DEFAULT": 30.0, "STEP": 1.0},
        {"NAME": "sensorDist",     "LABEL": "Sensor Dist",   "TYPE": "float", "MIN": 0.01, "MAX": 0.2,  "DEFAULT": 0.06, "STEP": 0.005},
        {"NAME": "rotAngle",       "LABEL": "Turn Angle",    "TYPE": "float", "MIN": 5.0,  "MAX": 90.0, "DEFAULT": 25.0, "STEP": 1.0},
        {"NAME": "decayRate",      "LABEL": "Decay Rate",    "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "DEFAULT": 0.4, "STEP": 0.01},
        {"NAME": "diffRadius",     "LABEL": "Diffuse Radius","TYPE": "float", "MIN": 0.001,"MAX": 0.05, "DEFAULT": 0.012, "STEP": 0.001},
        {"NAME": "attractorCount", "LABEL": "Attractors",    "TYPE": "long",
         "VALUES": [4,8,12,16,24,32], "LABELS": ["4","8","12","16","24","32"], "DEFAULT": 8},
        {"NAME": "TrailColour",    "LABEL": "Trail Colour",  "TYPE": "color", "DEFAULT": [1.0,0.78,0.10,1.0]},
        {"NAME": "audioAmount",    "LABEL": "Audio Amount",  "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "DEFAULT": 0.6, "STEP": 0.01},
        {"NAME": "GlowAmount",     "LABEL": "Glow",          "TYPE": "float", "MIN": 0.0,  "MAX": 3.0,  "DEFAULT": 0.7, "STEP": 0.05},
        {"NAME": "Granularity",    "LABEL": "Granularity",   "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "DEFAULT": 0.45, "STEP": 0.01},
        {"NAME": "Exposure",       "LABEL": "Exposure",      "TYPE": "float", "MIN": 0.1,  "MAX": 4.0,  "DEFAULT": 1.0, "STEP": 0.05},
        {"NAME": "VignetteAmt",    "LABEL": "Vignette",      "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "DEFAULT": 0.4, "STEP": 0.01},
        {"NAME": "bassIn",         "LABEL": "Bass",          "TYPE": "audio", "BAND": "bass"},
        {"NAME": "highIn",         "LABEL": "Treble",        "TYPE": "audio", "BAND": "high"},
        {"NAME": "beatIn",         "LABEL": "Beat",          "TYPE": "audio", "BAND": "beat"},
        {"NAME": "lightAngle",     "LABEL": "Light Angle",   "TYPE": "float", "MIN": 0.0,  "MAX": 360.0,"DEFAULT": 125.0, "STEP": 1.0},
        {"NAME": "coverage",       "LABEL": "Growth",        "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "DEFAULT": 0.5, "STEP": 0.01},
        {"NAME": "pulseSpeed",     "LABEL": "Pulse Speed",   "TYPE": "float", "MIN": 0.0,  "MAX": 2.0,  "DEFAULT": 0.3, "STEP": 0.01},
        {"NAME": "AgarColour",     "LABEL": "Agar Colour",   "TYPE": "color", "DEFAULT": [0.10,0.11,0.15,1.0]},
        {"NAME": "FoodColour",     "LABEL": "Food Colour",   "TYPE": "color", "DEFAULT": [0.95,0.86,0.70,1.0]}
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

float noiseR(float2 uv) { return noiseTexture.SampleLevel(noiseSampler, uv, 0).r; }

// Gradient noise, about -0.7..0.7. The warps below are read as positions, and the noise
// texture's 8-bit steps would show as staircases along the veins.
float gradNoise(float2 p) {
    float2 i = floor(p), f = p - i;
    float2 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
    float a = dot(spHash22(i) * 2.0 - 1.0, f);
    float b = dot(spHash22(i + float2(1.0, 0.0)) * 2.0 - 1.0, f - float2(1.0, 0.0));
    float c = dot(spHash22(i + float2(0.0, 1.0)) * 2.0 - 1.0, f - float2(0.0, 1.0));
    float d = dot(spHash22(i + 1.0) * 2.0 - 1.0, f - 1.0);
    return lerp(lerp(a, b, u.x), lerp(c, d, u.x), u.y);
}

// Food source i, in frame heights from the centre. A low-discrepancy sequence keeps the
// sources apart at every count.
float2 foodPos(int i, float asp) {
    float2 h = frac(float2(0.7548777, 0.5698403) * float(i + 1) + float2(0.21, 0.07));
    return (h - 0.5) * float2(asp, 1.0) * 0.92;
}

struct Veins {
    float  height;      // tube thickness above the agar, frame heights
    float2 lean;        // surface normal's sideways part, -1..1
    float  halo;        // light leaking into the agar beside the tube
};

// One generation of veins: the walls between Voronoi cells at `freq` cells per frame
// height, each a round tube. `gauge` is the half-width here, already varied over the frame,
// so calibre changes smoothly along a vein and through its junctions; `prune` thins some
// walls at random.
Veins veinLayer(float2 p, float freq, float gauge, float prune, float salt, float px) {
    float2 q    = p * freq + salt * 13.7;
    float2 cell = floor(q);
    float2 f    = q - cell;

    float2 bestR = 0.0, bestG = 0.0;
    float  best  = 1e9;
    [loop] for (int n9 = 0; n9 < 9; n9++) {
        float2 g = float2((uint)n9 % 3u, (uint)n9 / 3u) - 1.0;
        float2 r = g + 0.1 + 0.8 * spHash22(cell + g) - f;
        float  d = dot(r, r);
        if (d < best) { best = d; bestR = r; bestG = g; }
    }

    // Tubes are joined by a fourth-power sum, which fillets the crotch of each junction
    // the way flowing cytoplasm does.
    float  h4   = 0.0;
    float  halo = 0.0;
    float2 lean = 0.0;
    [loop] for (int n25 = 0; n25 < 25; n25++) {
        float2 g  = bestG + float2((uint)n25 % 5u, (uint)n25 / 5u) - 2.0;
        float2 r  = g + 0.1 + 0.8 * spHash22(cell + g) - f;
        float2 dr = r - bestR;
        float  l2 = dot(dr, dr);
        if (l2 < 1e-5) continue;
        float2 n  = dr * rsqrt(l2);
        float  d  = dot(0.5 * (r + bestR), n) / freq;           // to this wall

        // The hash is symmetric in the two cells, so both sides agree on the calibre.
        float  h  = spHash12((cell + bestG) + (cell + g) + salt);
        float  w  = gauge * lerp(1.0, smoothstep(0.0, 0.8, h), prune);
        // Never thinner than a pixel: a sub-pixel tube would break into dashes, so it
        // widens and dims instead.
        float  wp = max(w, px);
        float  sp = d / wp;
        float  t2 = saturate(1.0 - sp * sp) * w * w;
        h4   += t2 * t2;
        lean -= n * sp * t2 * t2;
        halo += w * w / (d * d + w * w * 2.0 + 1e-9);
    }
    Veins v;
    v.height = sqrt(sqrt(h4));
    v.lean   = lean / max(h4, 1e-20);
    v.halo   = halo;
    return v;
}

float4 main(PS_INPUT input) : SV_TARGET {
    float2 res = max(videoResolution, 1.0);
    float  asp = res.x / res.y;
    float  px  = 1.0 / res.y;
    float2 p   = (input.uv - 0.5) * float2(asp, 1.0);

    // Bass swells the veins, treble loosens the mesh, beats brighten the streaming.
    float aBass = bassIn * audioAmount;
    float aHigh = highIn * audioAmount;
    float aBeat = beatIn * audioAmount;

    // Two scales of warp: a wide sensor makes trails veer over long distances, a wide turn
    // makes each one wriggle.
    float  slow = time * 0.012;
    float2 w1 = float2(gradNoise(p * 1.6 + float2(3.1, slow)), gradNoise(p * 1.6 + float2(9.7, 5.3 - slow)));
    float2 w2 = float2(gradNoise(p * 6.5 + 17.1), gradNoise(p * 6.5 + float2(4.9, 23.3)))
              + 0.45 * float2(gradNoise(p * 15.0 + 41.0), gradNoise(p * 15.0 + float2(63.0, 12.0)));
    float2 q  = p + w1 * (0.04 + 0.22 * sensorAngleDeg / 90.0) * (1.0 + aHigh)
                  + w2 * 0.075 * rotAngle / 90.0;

    // --- Food and extent ---
    float foodD = 1e9, reach = 0.0;
    float2 foodV = 0.0;
    float spacing = sqrt(asp / float(attractorCount));
    [loop]
    for (int i = 0; i < attractorCount; i++) {
        float2 dv = p - foodPos(i, asp);
        float  d  = length(dv);
        reach += exp(-min(d / (spacing * 0.22), 60.0));
        if (d < foodD) { foodD = d; foodV = dv; }
    }
    // Smooth distance to all the food at once, so the bodies around neighbours have joined.
    float extent = -log(max(reach, 1e-20)) * spacing * 0.22;
    float ragged = gradNoise(q * 4.5 + 31.0) * 0.42 + gradNoise(q * 15.0 + 57.0) * 0.16 + gradNoise(q * 42.0 + 11.0) * 0.07;
    float front  = spacing * lerp(0.12, 1.15, coverage) + ragged * spacing;
    float inside = smoothstep(front, front - 0.16 * spacing, extent);      // 1 in the body
    float fringe = exp(-min(pow((extent - front + 0.10 * spacing) / (0.09 * spacing), 2.0), 40.0));

    // --- Streaming ---
    // Sensor Dist is how far ahead the organism probes, which sets the wavelength here.
    float phase = extent / (sensorDist * 5.0) - time * pulseSpeed + (noiseR(p * 0.6) - 0.5) * 1.2;
    float wave  = 0.5 + 0.5 * cos(SP_TAU * phase);
    wave *= wave;
    float swell = 0.85 + 0.35 * wave + aBass * 1.6;

    // Veins thin out with distance from food, faster at a high decay rate.
    float fed = lerp(1.0, exp(-extent / (spacing * 0.42)), decayRate);

    // --- Three calibres ---
    float base  = sqrt(float(attractorCount)) * 0.9 + 1.2;
    // The small constant keeps the finest setting visible.
    float gauge = (0.0022 + diffRadius * 0.85) * swell;
    float trunk = saturate(0.5 + 1.1 * gradNoise(p * base * 0.42 + 71.0));
    trunk = 0.16 + 1.25 * trunk * trunk;
    float twig  = 0.45 + 0.9 * saturate(0.5 + gradNoise(p * base * 1.6 + 29.0));
    Veins a = veinLayer(q, base * 1.25, gauge * trunk * (0.55 + 0.75 * fed), 0.45, 1.0, px);
    Veins b = veinLayer(q + w2 * 0.012, base * 3.3, gauge * twig * 0.34 * (0.4 + 0.8 * fed), 0.85, 2.0, px);
    Veins c = veinLayer(q + w2 * 0.018, base * 8.5, gauge * 0.13, 0.80, 3.0, px);

    // Trunks reach the front; the finer the vein, the closer to it they crowd, as the
    // mesh there has not yet been pruned.
    float young = saturate(0.25 + 0.75 * smoothstep(-0.55 * spacing, 0.0, extent - front) + 0.35 * exp(-foodD / 0.05));
    float hA = a.height * inside;
    float hB = b.height * inside * lerp(0.55, 1.0, young);
    float hC = c.height * inside * young;

    float  height = hA;
    float2 lean   = a.lean;
    if (hB > height) { height = hB; lean = b.lean; }
    if (hC > height) { height = hC; lean = c.lean; }
    float vein = smoothstep(0.0, px * 1.2, height);
    float halo = (a.halo * 0.55 + b.halo * 0.22 + c.halo * 0.08) * inside;

    // --- Agar ---
    float  la = radians(lightAngle);
    float3 l  = normalize(float3(cos(la), -sin(la), 0.9));
    float3 trail = spSrgbToLinear(TrailColour.rgb);
    float3 agar  = spSrgbToLinear(AgarColour.rgb);
    float  mott  = noiseR(p * 0.8 + 0.4);
    float3 col   = agar * (0.65 + 0.7 * mott) * (1.0 + 0.5 * dot(p, float2(l.x, l.y)));

    // The film of slime the body leaves under itself, thickest at the advancing front.
    float grit = noiseTexture.SampleLevel(noiseSampler, q * 6.0 + time * float2(0.006, -0.004), 0).g;
    grit = lerp(1.0, 0.45 + 1.1 * grit, Granularity);
    col  = lerp(col, trail * float3(0.55, 0.42, 0.30) * 0.30, inside * 0.35 * grit);
    col += trail * fringe * (0.10 + 0.22 * wave) * grit;

    // Light scattered out of the veins into the agar around them.
    col += trail * float3(1.0, 0.72, 0.45) * halo * GlowAmount * 0.085 * (0.6 + 0.8 * wave) * (0.4 + 0.6 * fed);

    // --- Veins ---
    float3 n    = normalize(float3(lean, sqrt(saturate(1.0 - dot(lean, lean))) + 0.15));
    float3 hv   = normalize(l + float3(0.0, 0.0, 1.0));
    float  diff = saturate(dot(n, l) * 0.7 + 0.3);              // wrapped: light passes through
    float  spec = pow(saturate(dot(n, hv)), 70.0);
    // Thick cytoplasm absorbs blue and some green, so trunks run toward orange.
    float  thick = saturate(height / (diffRadius * 1.1));
    float3 body  = trail * lerp(1.0.xxx, float3(1.0, 0.80, 0.45), thick);
    float3 lit   = body * (0.16 + 0.95 * diff) * lerp(1.0, grit, 0.7);
    lit += body * wave * (0.30 + aBeat * 0.8) * lerp(1.0, grit, 0.5);
    lit *= 0.45 + 0.55 * fed;
    lit += spec * 0.55 * smoothstep(0.08, 0.5, thick);
    col = lerp(col, lit, vein);

    // --- Food: an irregular flake with the mould heaped over it ---
    float  lump  = gradNoise(p * 38.0 + 7.0);
    float  flakeR = 0.016 + 0.006 * gradNoise(foodV * 60.0 + foodD * 9.0) + lump * 0.004;
    float  moundR = (0.026 + diffRadius * 0.8) * (1.0 + 0.5 * gradNoise(p * 22.0)) * (0.92 + 0.12 * wave);
    float2 out2   = foodV / max(foodD, 1e-5);

    float  mr    = saturate(foodD / moundR);
    float3 mN    = normalize(float3(out2 * mr * 0.8 + float2(lump, gradNoise(p * 38.0 + 90.0)) * 0.7, 1.0));
    float3 mound = body * (0.20 + 0.95 * saturate(dot(mN, l) * 0.7 + 0.3)) * grit
                 + body * wave * 0.35 + pow(saturate(dot(mN, hv)), 60.0) * 0.45;
    float  mCov  = 1.0 - smoothstep(moundR - 0.006, moundR, foodD);
    col = lerp(col, mound * (1.0 + aBeat * 0.8), mCov);

    float  fCov  = 1.0 - smoothstep(flakeR - 0.004, flakeR, foodD);
    float3 flake = spSrgbToLinear(FoodColour.rgb) * (0.45 + 0.55 * saturate(dot(mN, l))) * (0.8 + 0.5 * lump);
    col = lerp(col, flake, fCov * saturate(0.62 - lump * 1.4));
    float  fr    = foodD / moundR;
    col += trail * GlowAmount * 0.12 / (1.0 + fr * fr * 1.5) * (0.6 + 0.6 * wave + aBeat * 2.0);

    col *= Exposure * 1.3 * spVignette(input.uv, VignetteAmt, 0.85);
    col = spLinearToSrgb(spTonemapACES(col * 0.8));
    col = spDither(col, input.pos.xy, 1.0 / 255.0);
    return float4(saturate(col), 1.0);
}
