/*{
    "SHADER_TYPE": "audio",
    "DESCRIPTION": "A network of firing neurons as fluorescence microscopy shows it: cell bodies with tapering, forking dendrites, and beaded axons that end in paired synaptic boutons on the next cell. Cells are wired to their neighbours in order with an occasional long-range link, as in a Watts-Strogatz small-world network. A cell whose input clears the threshold flashes, sends a spike down its axons to light the boutons, and then stays dark for its refractory period. Loud passages push more cells over the threshold.",
    "INPUTS": [
        {"NAME": "ampLevel",         "LABEL": "Amplitude",      "TYPE": "audio",  "BAND": "rms"},
        {"NAME": "AxonColour",       "LABEL": "Axon Colour",    "TYPE": "color",  "DEFAULT": [0.10,0.78,0.62,1.0]},
        {"NAME": "NodeColour",       "LABEL": "Cell Colour",    "TYPE": "color",  "DEFAULT": [0.95,0.22,0.50,1.0]},
        {"NAME": "nodeCount",        "LABEL": "Node Count",     "TYPE": "long",
         "VALUES": [8,16,24,32], "LABELS": ["8","16","24","32"], "DEFAULT": 16},
        {"NAME": "kNeighbours",      "LABEL": "k Neighbours",   "TYPE": "long",
         "VALUES": [2,4,6,8], "LABELS": ["2","4","6","8"], "DEFAULT": 4},
        {"NAME": "firingThreshold",  "LABEL": "Fire Threshold", "TYPE": "float",  "MIN": 0.1,  "MAX": 0.95, "DEFAULT": 0.45, "STEP": 0.01},
        {"NAME": "refractoryPeriod", "LABEL": "Refractory (s)", "TYPE": "float",  "MIN": 0.05, "MAX": 1.0,  "DEFAULT": 0.4, "STEP": 0.01},
        {"NAME": "propagationDelay", "LABEL": "Propagation (s)","TYPE": "float",  "MIN": 0.05, "MAX": 1.0,  "DEFAULT": 0.6, "STEP": 0.01},
        {"NAME": "spontaneousRate",  "LABEL": "Spontaneous Hz", "TYPE": "float",  "MIN": 0.1,  "MAX": 4.0,  "DEFAULT": 0.8, "STEP": 0.05},
        {"NAME": "networkScale",     "LABEL": "Network Scale",  "TYPE": "float",  "MIN": 0.2,  "MAX": 3.0,  "DEFAULT": 1.0, "STEP": 0.05},
        {"NAME": "nodeSize",         "LABEL": "Cell Size (px)", "TYPE": "float",  "MIN": 1.0,  "MAX": 40.0, "DEFAULT": 13.0, "STEP": 0.5},
        {"NAME": "GlowAmt",          "LABEL": "Glow",           "TYPE": "float",  "MIN": 0.0,  "MAX": 3.0,  "DEFAULT": 0.8, "STEP": 0.05},
        {"NAME": "Exposure",         "LABEL": "Exposure",       "TYPE": "float",  "MIN": 0.1,  "MAX": 4.0,  "DEFAULT": 1.0, "STEP": 0.05},
        {"NAME": "VignetteAmt",      "LABEL": "Vignette",       "TYPE": "float",  "MIN": 0.0,  "MAX": 1.0,  "DEFAULT": 0.4, "STEP": 0.01},
        {"NAME": "dendriteReach",    "LABEL": "Dendrite Reach", "TYPE": "float",  "MIN": 0.0,  "MAX": 2.0,  "DEFAULT": 1.0, "STEP": 0.05},
        {"NAME": "depthAmt",         "LABEL": "Depth of Field", "TYPE": "float",  "MIN": 0.0,  "MAX": 1.0,  "DEFAULT": 0.6, "STEP": 0.01},
        {"NAME": "tissueHaze",       "LABEL": "Tissue Haze",    "TYPE": "float",  "MIN": 0.0,  "MAX": 2.0,  "DEFAULT": 0.6, "STEP": 0.05},
        {"NAME": "driftAmt",         "LABEL": "Drift",          "TYPE": "float",  "MIN": 0.0,  "MAX": 1.0,  "DEFAULT": 0.4, "STEP": 0.01},
        {"NAME": "Drive",            "LABEL": "Drive",          "TYPE": "float",  "MIN": 0.0,  "MAX": 1.0,  "DEFAULT": 0.0, "STEP": 0.01},
        {"NAME": "SpikeColour",      "LABEL": "Spike Colour",   "TYPE": "color",  "DEFAULT": [1.0,0.90,0.62,1.0]}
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

struct Cell {
    float2 pos;
    float  z;           // 0 deep and soft, 1 in the focal plane
    float  size;        // soma radius
    float  age;         // seconds since the cell last had a chance to fire
    float  fired;       // 1 if it did
    float  seed;
};

float h11(float n) { return spHash12(float2(n, n * 0.731 + 3.1)); }

// Core and halo of a glowing filament: a filtered core of half-width w, blurred by b, in a
// halo that dies as the inverse square.
float filament(float d, float w, float b, float px) {
    float soft = b + px;
    float core = 1.0 - smoothstep(w - soft, w + soft, d);
    core *= w / (w + b * 0.8);
    float hw   = w * 2.0 + b;
    return core + GlowAmt * 0.16 * hw * hw / (d * d + hw * hw);
}

float4 main(PS_INPUT input) : SV_TARGET {
    float2 res = max(videoResolution, 1.0);
    float  asp = res.x / res.y;
    float  px  = 1.0 / res.y;
    float  unit = 1.0 / 1080.0;
    // Everything is laid out in frame heights, then zoomed about the centre.
    float2 p   = (input.uv - 0.5) * float2(asp, 1.0) / networkScale;
    px /= networkScale;

    // Drive stands in for the music when there is none: a two-beat pulse, twice a second.
    float beatT = frac(time * 2.0);
    float amp   = ampLevel + Drive * (0.05 + 0.25 * (exp(-beatT * 6.0) + 0.5 * exp(-abs(beatT - 0.35) * 14.0)));
    float loud  = saturate(amp * 3.2);

    // --- Cells ---
    // Homes follow a grid walked back and forth, jittered hard, so consecutive cells are
    // neighbours in space and the ring wiring below makes short axons.
    int   count = nodeCount;
    float cols  = max(round(sqrt(float(count) * asp)), 1.0);
    float rows  = ceil(float(count) / cols);
    float pitch = min(asp / cols, 1.0 / rows);
    Cell  cells[32];
    [loop]
    for (int i = 0; i < count; i++) {
        float  fi  = float(i);
        float  row = floor(fi / cols);
        float  inRow = fi - row * cols;
        // The last row may be short: spread what it has over the full width.
        float  rowN = min(cols, float(count) - row * cols);
        if (frac(row * 0.5) > 0.25) inRow = rowN - 1.0 - inRow;
        float2 jit = spHash22(float2(fi, 19.0)) - 0.5;
        float  s   = h11(fi + 40.0);

        Cell c;
        c.seed = s;
        c.z    = lerp(1.0, saturate(h11(fi + 77.0) * 1.25), depthAmt);
        c.pos  = float2(((inRow + 0.5 + jit.x * 0.75) / rowN - 0.5) * asp * 1.04,
                        ((row + 0.5 + jit.y * 0.75) / rows - 0.5) * 1.04);
        // Zoomed out, the cells spread to keep the frame full instead of shrinking to a knot.
        c.pos *= max(1.0, 1.0 / networkScale);
        // Nearer cells drift farther, which reads as parallax.
        c.pos += driftAmt * 0.05 * (0.3 + c.z)
               * float2(sin(time * 0.11 + s * 2.0), cos(time * 0.083 + s * 2.0));
        c.size = nodeSize * unit * (0.65 + 0.8 * s * s) * (0.6 + 0.6 * c.z) * (1.0 + 0.25 * loud);

        float period = (0.75 + 0.5 * h11(fi + 5.0)) / spontaneousRate;
        float cyc    = time / period + s;
        c.age   = frac(cyc) * period;
        // Input this cycle: a fresh random level plus whatever the music adds.
        float drive = h11(fi * 3.7 + frac(floor(cyc) * 0.1317) * 97.0) + loud * 0.6;
        c.fired = step(firingThreshold, drive);
        cells[i] = c;
    }

    float3 axonLin  = spSrgbToLinear(AxonColour.rgb);
    float3 cellLin  = spSrgbToLinear(NodeColour.rgb);
    float3 spikeLin = spSrgbToLinear(SpikeColour.rgb);

    // --- Tissue: uneven background fluorescence with out-of-focus cells in it ---
    float2 q   = p * 0.21;
    float  mot = noiseTexture.SampleLevel(noiseSampler, q + 0.17 + time * 0.0006, 0).r * 0.65
               + noiseTexture.SampleLevel(noiseSampler, q * 2.3 + 0.61, 0).r * 0.35;
    float3 col = (cellLin * 0.018 + axonLin * 0.010) * tissueHaze * smoothstep(0.30, 0.75, mot);
    col += spSrgbToLinear(float3(0.012, 0.012, 0.030));

    // --- Axons ---
    int links = max(int(uint(kNeighbours) >> 1u), 1);
    [loop]
    for (int a = 0; a < count; a++) {
        [loop]
        for (int k = 1; k <= links; k++) {
            int   edge = a * 4 + k;
            float eh   = h11(float(edge) + 200.0);
            int   b    = a + k;
            // One link in eight is rewired to a random far cell.
            if (eh < 0.125) b = a + 2 + int(eh * 8.0 * float(count - 3));
            b = (b >= count) ? b - count : b;
            if (b == a) continue;

            float2 A   = cells[a].pos;
            float2 dir = cells[b].pos - A;
            float  len = max(length(dir), 1e-3);
            dir /= len;
            // Stop at the edge of the target's cell body.
            float  run = max(len - cells[b].size * 1.9, len * 0.3);

            float2 d  = p - A;
            float  x  = dot(d, dir);
            float  y  = dot(d, float2(-dir.y, dir.x));
            float  t  = saturate(x / run);

            // Early out on the band the curve can occupy.
            float  bow = (eh - 0.5) * 0.55 * run;
            if (abs(y) > abs(bow) + 0.10 || x < -0.10 || x > run + 0.10) continue;

            // Course: one broad bow and a wander that is pinned at both ends.
            float pin  = 4.0 * t * (1.0 - t);
            float wan  = sin(t * 9.0 + eh * 40.0) * 0.6 + sin(t * 21.0 + eh * 90.0) * 0.25;
            float ctr  = bow * pin + wan * pin * 0.035 * run;
            float slope = bow / run * 4.0 * (1.0 - 2.0 * t)
                        + 0.035 * pin * (5.4 * cos(t * 9.0 + eh * 40.0) + 5.25 * cos(t * 21.0 + eh * 90.0));
            // The terminal forks in two over the last stretch.
            float fork = smoothstep(0.80, 1.0, t) * cells[b].size * 1.3;
            float lat  = abs(abs(y - ctr) - fork) * rsqrt(1.0 + slope * slope);
            float over = max(max(-x, x - run), 0.0);
            float dist = length(float2(lat, over));

            float z    = min(cells[a].z, cells[b].z);
            float blur = (1.0 - z) * 5.0 * unit;
            float w    = (1.7 * unit) * (0.6 + 0.7 * z);
            // Myelin: sheathed stretches with bare gaps between them.
            float seg  = t * run / 0.034;
            float bare = abs(frac(seg) - 0.5) * 0.034;
            float gap  = 1.0 - smoothstep(px, px * 2.0 + 1.5 * unit, 0.017 - bare);
            w *= lerp(1.0, 0.55, gap);

            float lineC = filament(dist, w, blur, px);

            // Spike: sharp front, exponential wake.
            float head  = cells[a].age / propagationDelay;
            float lag   = head - t;
            float spike = cells[a].fired * ((lag > 0.0) ? exp(-min(lag * 16.0, 40.0)) : exp(-min(-lag * 90.0, 40.0)));

            // Boutons: swellings at the tips of the fork, lit when the spike lands.
            float2 tip   = float2(x - run, abs(y - ctr) - fork);
            float  since = cells[a].age - propagationDelay;
            float  landed = cells[a].fired * ((since > 0.0) ? exp(-min(since * 5.0, 40.0)) : 0.0);
            float  bout  = filament(length(tip), 4.2 * unit * (0.6 + 0.7 * z), blur, px);

            float dim = 0.25 + 0.75 * z * z;
            col += axonLin * dim * (lineC * 0.42 + bout * 0.8);
            col += spikeLin * dim * (lineC * spike * 2.6 + bout * landed * 3.0);
        }
    }

    // --- Dendrites and cell bodies ---
    float reach = pitch * 0.62 * dendriteReach;
    [loop]
    for (int c2 = 0; c2 < count; c2++) {
        Cell   c = cells[c2];
        float2 d = p - c.pos;
        float  r = length(d);
        float  R = reach * (0.75 + 0.5 * c.seed) * (0.7 + 0.45 * c.z) + c.size;

        float flash = c.fired * exp(-min(c.age * 9.0, 40.0));
        float rest  = c.fired * smoothstep(refractoryPeriod, refractoryPeriod * 0.7, c.age);
        float awake = lerp(1.0, 0.45, rest * (1.0 - flash));
        float dim   = 0.22 + 0.78 * c.z * c.z;
        float blur  = (1.0 - c.z) * 6.0 * unit;

        // Body halo reaches past the dendrites, so it is added before the cull.
        float s2 = c.size * c.size;
        col += lerp(cellLin, spikeLin, saturate(flash)) * dim * GlowAmt
             * (0.10 + flash * 0.9) * s2 / (r * r + s2);

        if (r > R * 1.15 + blur) continue;

        float th   = atan2(d.y, d.x) + c.seed * 17.0;
        float arms = 5.0 + floor(h11(float(c2) + 9.0) * 3.0);
        float sect = SP_TAU / arms;
        float home = floor(th / sect);
        float tree = 0.0;
        float bump = 0.0;
        [unroll]
        for (int n = -1; n <= 1; n++) {
            float id  = home + float(n);
            float hid = h11(id - arms * floor(id / arms) + float(c2) * 11.0 + 300.0);
            float Rn  = R * (0.6 + 0.4 * hid);
            float s   = saturate(r / Rn);
            // Lateral offset from this arm's axis, which wanders more the farther out it is.
            float ax  = (id + 0.5 + (hid - 0.5) * 0.5) * sect;
            float wig = 0.30 * sin(s * 5.0 + hid * 30.0) + 0.14 * sin(s * 13.0 + hid * 70.0);
            float lat = r * (th - ax - wig * s);
            // Two forks. Each folds the offset about the parent branch, off-centre so the
            // two daughters differ.
            float f1 = max(s - 0.30 - 0.12 * hid, 0.0);
            float f2 = max(s - 0.62, 0.0);
            lat = abs(lat - (hid - 0.5) * f1 * Rn * 0.35) - f1 * Rn * 0.42;
            lat = abs(lat + f2 * Rn * 0.05) - f2 * Rn * 0.40;

            float w   = c.size * (0.34 * exp(-s * 5.0) + 0.11 * (1.0 - s) + 0.015);
            // Spines: a fine beading along the thin branches.
            float spine = pow(saturate(0.5 + 0.5 * sin(r / (3.2 * unit) + hid * 50.0)), 3.0);
            w += spine * 1.1 * unit * smoothstep(0.15, 0.4, s) * c.z;
            float seen = 1.0 - smoothstep(0.88, 1.0, s);
            float arm  = filament(abs(lat) * 0.85, w, blur * 0.7, px) * seen;
            tree = max(tree, arm);
            // Bodies flow out into the roots of their arms.
            bump += exp(-min(lat * lat / (s2 * 0.12), 40.0)) * exp(-min(r / c.size * 0.9, 40.0));
        }

        // The spike washes back out along the dendrites and fades.
        float wash = c.fired * exp(-min(abs(r - c.age * 0.55) * 22.0, 40.0)) * exp(-min(c.age * 3.5, 40.0));
        col += cellLin * dim * awake * tree * (0.30 + 0.45 * exp(-r / (c.size * 3.0)));
        col += spikeLin * dim * tree * wash * 1.8;

        // Soma: a lumpy disc, shaded as a rounded body with its nucleus darker inside.
        float rs   = r - c.size * 0.9 * saturate(bump) * 0.8;
        float edge = 1.0 - smoothstep(c.size - blur - px, c.size + blur + px, rs);
        float2 nuc = d - c.size * 0.22 * float2(cos(c.seed * 40.0), sin(c.seed * 40.0));
        float core = smoothstep(c.size * 0.34, c.size * 0.52, length(nuc));
        float body = lerp(0.42, 1.0, core) * (0.55 + 0.45 * saturate(r / c.size));
        col += (cellLin * awake * body * 1.1 + spikeLin * flash * 3.0) * edge * dim;
    }

    col *= Exposure * 1.2 * spVignette(input.uv, VignetteAmt, 0.8);
    col = spLinearToSrgb(spTonemapTanh(col));
    col = spDither(col, input.pos.xy, 1.0 / 255.0);
    return float4(saturate(col), 1.0);
}
