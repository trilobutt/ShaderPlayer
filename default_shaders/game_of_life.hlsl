/*{
    "SHADER_TYPE": "generative",
    "DESCRIPTION": "Conway's Life, B3/S23, played for real from a random soup. There is no buffer to hold the board, so every pixel replays the generations inside its own light cone, 32 cells to an integer. A run lasts thirteen generations and then dissolves into a new soup. With Symmetry on, the soup is mirrored about the centre, and the rule, which has no preferred direction, keeps the board symmetrical for as long as it runs. Cells are coloured by how many generations they have survived, and cells that have died leave a fading trail.",
    "INPUTS": [
        {"NAME": "cellSz",         "LABEL": "Cell Size (px)", "TYPE": "float", "MIN": 2.0,  "MAX": 64.0, "STEP": 0.5,  "DEFAULT": 11.0},
        {"NAME": "updateHz",       "LABEL": "Generations per Second", "TYPE": "float", "MIN": 0.1,  "MAX": 12.0, "STEP": 0.1, "DEFAULT": 2.5},
        {"NAME": "initialDensity", "LABEL": "Density",        "TYPE": "float", "MIN": 0.1,  "MAX": 0.9,  "STEP": 0.01, "DEFAULT": 0.44},
        {"NAME": "ageSaturation",  "LABEL": "Age Colour",     "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "STEP": 0.01, "DEFAULT": 1.0},
        {"NAME": "wrapEdges",      "LABEL": "Wrap Edges",     "TYPE": "bool",  "DEFAULT": true},
        {"NAME": "cellGap",        "LABEL": "Cell Gap",       "TYPE": "float", "MIN": 0.0,  "MAX": 0.6,  "STEP": 0.01, "DEFAULT": 0.16},
        {"NAME": "cellGlow",       "LABEL": "Cell Glow",      "TYPE": "float", "MIN": 0.0,  "MAX": 3.0,  "STEP": 0.01, "DEFAULT": 0.7},
        {"NAME": "paletteShift",   "LABEL": "Palette Shift",  "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "STEP": 0.01, "DEFAULT": 0.0},
        {"NAME": "CellTint",       "LABEL": "Cell Tint",      "TYPE": "color", "DEFAULT": [1.0,1.0,1.0,1.0]},
        {"NAME": "exposure",       "LABEL": "Exposure",       "TYPE": "float", "MIN": 0.1,  "MAX": 4.0,  "STEP": 0.01, "DEFAULT": 1.0},
        {"NAME": "vignetteAmt",    "LABEL": "Vignette",       "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "STEP": 0.01, "DEFAULT": 0.5},
        {"NAME": "rmsIn",          "LABEL": "Level",          "TYPE": "audio", "BAND": "rms"},
        {"NAME": "bassIn",         "LABEL": "Bass",           "TYPE": "audio", "BAND": "bass"},
        {"NAME": "beatIn",         "LABEL": "Beat",           "TYPE": "audio", "BAND": "beat"},
        {"NAME": "audioAmount",    "LABEL": "Audio Amount",   "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "STEP": 0.01, "DEFAULT": 0.6},
        {"NAME": "symmetry",       "LABEL": "Symmetry",       "TYPE": "long",
         "VALUES": [0, 1, 2], "LABELS": ["None", "Mirror", "Four-way"], "DEFAULT": 2},
        {"NAME": "trailAmt",       "LABEL": "Death Trail",    "TYPE": "float", "MIN": 0.0,  "MAX": 2.0,  "STEP": 0.01, "DEFAULT": 0.8},
        {"NAME": "cornerRound",    "LABEL": "Corner Rounding","TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "STEP": 0.01, "DEFAULT": 0.45},
        {"NAME": "seedOffset",     "LABEL": "Soup Seed",      "TYPE": "float", "MIN": 0.0,  "MAX": 999.0,"STEP": 1.0,  "DEFAULT": 0.0},
        {"NAME": "BoardColour",    "LABEL": "Board Colour",   "TYPE": "color", "DEFAULT": [0.045,0.05,0.085,1.0]}
    ]
}*/

// A cell's state after g generations depends on the cells within g of it at the start
// and on nothing else. The window here is 29 x 29, held as 29 integers of 29 bits, which
// is exact for the centre and its eight neighbours up to generation 13. One generation
// of a whole row is about 25 bitwise operations.
//
// The audio bands drive only how the cells are drawn. Letting them reach the clock or the
// soup would change the board's past, and it would jump on every beat.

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

#define REACH 14
#define SPAN  29
#define LAST_GEN 13

uint mixBits(uint v) {
    v = v * 747796405u + 2891336453u;
    v = ((v >> ((v >> 28) + 4u)) ^ v) * 277803737u;
    return (v >> 22) ^ v;
}

// 32 soup cells, each alive with probability dens16 / 16. Folding random words together
// with OR and AND along the binary digits of the probability gives every bit that
// density independently.
uint soupWord(int wx, int y, uint seed, uint dens16) {
    uint h = mixBits((uint)wx ^ mixBits((uint)y ^ mixBits(seed)));
    uint r = 0u;
    [unroll] for (uint b = 0u; b < 4u; b++) {
        h = mixBits(h + b);
        r = ((dens16 >> b) & 1u) != 0u ? (r | h) : (r & h);
    }
    return r;
}

float sdRoundBox(float2 p, float b, float r) {
    float2 d = abs(p) - b + r;
    return min(max(d.x, d.y), 0.0) + length(max(d, 0.0)) - r;
}

float3 agePalette(float t) {
    return max(spPalette(t + paletteShift, float3(0.52, 0.42, 0.46),
                                           float3(0.48, 0.42, 0.44),
                                           float3(1.0, 1.0, 1.0),
                                           float3(0.02, 0.20, 0.42)), 0.0);
}

float4 main(PS_INPUT input) : SV_TARGET {
    float aRms  = rmsIn  * audioAmount;
    float aBass = bassIn * audioAmount;
    float aBeat = beatIn * audioAmount;

    float  cellPix = max(cellSz, 2.0);
    float2 g    = (input.uv - 0.5) * videoResolution / cellPix;
    int2   cell = int2(floor(g));
    float2 q    = frac(g) - 0.5;
    // frac() jumps at every cell edge, so the pixel's size in cells is taken from the
    // scale and not from a derivative.
    float  pxCell = 1.0 / cellPix;

    float clock = time * updateHz + 3.5;    // the first frame is a board already under way
    float run   = floor(clock / float(LAST_GEN));
    float tick  = clock - run * float(LAST_GEN);
    int   gens  = min((int)tick, LAST_GEN - 1) + 1;
    float f     = frac(tick);

    uint seed   = (uint)(int)run * 7919u + (uint)seedOffset * 104729u;
    uint dens16 = (uint)clamp((int)round(initialDensity * 16.0), 1, 15);

    // Even dimensions, so the board has a centre line for the mirror.
    int2 halfB = max(int2(ceil(videoResolution / cellPix * 0.5)), 1);

    // Each row is gathered in runs that end where the soup word, the board, or the mirror
    // does. Column -1-x repeats column x, so a mirrored run reads its word backwards.
    uint rows[SPAN];
    [loop] for (int i = 0; i < SPAN; i++) {
        int y = cell.y - REACH + i;
        if (wrapEdges) {
            if (y >= halfB.y) y -= 2 * halfB.y;
            if (y < -halfB.y) y += 2 * halfB.y;
        }
        if (symmetry == 2 && y < 0) y = -1 - y;

        uint bits = 0u;
        int  at   = 0;
        [loop] for (int seg = 0; seg < 8 && at < SPAN; seg++) {
            int x = cell.x - REACH + at;
            int n = SPAN - at;
            if (wrapEdges) {
                if (x >= halfB.x) x -= 2 * halfB.x;
                if (x < -halfB.x) x += 2 * halfB.x;
                n = min(n, halfB.x - x);
            }
            bool flip = symmetry > 0 && x < 0;
            int  c    = flip ? -1 - x : x;
            uint word = soupWord(c >> 5, y, seed, dens16);
            int  bit  = flip ? 31 - (c & 31) : (c & 31);
            if (flip) word = reversebits(word);
            n = min(n, 32 - bit);
            bits |= ((word >> (uint)bit) & ((1u << (uint)n) - 1u)) << (uint)at;
            at += n;
        }
        rows[i] = bits;
    }

    uint3 before = 0u;       // the three middle rows, one generation back
    int   age  = 0;          // generations alive without a break
    int   gone = 99;         // generations since the last death

    [loop] for (int s = 0; s < gens; s++) {
        before = uint3(rows[REACH - 1], rows[REACH], rows[REACH + 1]);
        // Only rows that can still reach the drawn neighbourhood are worth stepping.
        int need = gens - s;
        uint above = rows[REACH - need - 1];
        [loop] for (int r = REACH - need; r <= REACH + need; r++) {
            uint cur = rows[r], below = rows[r + 1];
            uint al = above << 1, ar = above >> 1;
            uint cl = cur << 1,   cr = cur >> 1;
            uint bl = below << 1, br = below >> 1;

            // Bit-sliced count of the eight neighbours: ones, and four carries worth two.
            uint s0 = al ^ above ^ ar, c0 = (al & above) | (ar & (al ^ above));
            uint s1 = cl ^ cr,         c1 = cl & cr;
            uint s2 = bl ^ below ^ br, c2 = (bl & below) | (br & (bl ^ below));
            uint ones = s0 ^ s1 ^ s2,  c3 = (s0 & s1) | (s2 & (s0 ^ s1));
            // Exactly one carry means two or three neighbours. Three always live, and two
            // keep a living cell alive.
            uint single = (c0 ^ c1 ^ c2 ^ c3) & ~((c0 & c1) | (c2 & c3));
            rows[r] = single & (ones | cur);
            above = cur;
        }
        bool alive = ((rows[REACH] >> REACH) & 1u) != 0u;
        bool was   = ((before.y >> REACH) & 1u) != 0u;
        gone = alive ? 99 : (was ? 1 : gone + 1);
        age  = alive ? age + 1 : 0;
    }

    uint3 now = uint3(rows[REACH - 1], rows[REACH], rows[REACH + 1]);
    if (gens == 1) before = 0u;                                  // a new run grows from an empty board
    float grow = smoothstep(0.0, 0.45, f);
    float fade = gens == LAST_GEN ? 1.0 - smoothstep(0.45, 1.0, f) : 1.0;

    float3 tint = spSrgbToLinear(CellTint.rgb);
    float3 col  = spSrgbToLinear(BoardColour.rgb);
    float  bodyMax = 0.5 - cellGap * 0.5;

    // Faint empty sockets, so the grid is there before anything lives on it.
    float socket = sdRoundBox(q, bodyMax, bodyMax * cornerRound);
    col *= 0.45 + 0.75 * (1.0 - smoothstep(-pxCell, pxCell, socket));

    float glow = 0.0;
    [unroll] for (int gy = 0; gy < 3; gy++) {
        [unroll] for (int gx = 0; gx < 3; gx++) {
            uint  sh  = (uint)(REACH - 1 + gx);
            float lvl = lerp(float((before[gy] >> sh) & 1u), float((now[gy] >> sh) & 1u), grow);
            float2 dv = q - float2(gx - 1, gy - 1);
            // Windowed to zero at the far side of the neighbourhood, where the next cell
            // stops counting this one.
            float d2  = dot(dv, dv);
            glow += lvl * max(1.0 - d2 / 2.25, 0.0) * 0.12 / (d2 + 0.12);
        }
    }

    bool  aliveNow = ((now.y >> REACH) & 1u) != 0u;
    bool  aliveWas = ((before.y >> REACH) & 1u) != 0u;
    float size = lerp(aliveWas ? 1.0 : 0.0, aliveNow ? 1.0 : 0.0, grow) * fade;

    // Newborn cells are hot; survivors cool through the palette with the logarithm of
    // their age, since most die young.
    float  shownAge = aliveNow ? float(age) - 1.0 + grow : float(gens);
    float  t        = saturate(log2(max(shownAge, 0.0) + 1.0) / 3.8);
    float3 pal      = agePalette(t * 0.62);
    float3 cellCol  = lerp(spLuma(pal).xxx, pal, ageSaturation) * tint;

    col += cellCol * glow * fade * cellGlow * (0.16 + aRms * 0.8 + aBeat * 0.12);

    if (!aliveNow && gone < 90) {
        float k    = float(gone) - 1.0 + grow;
        float ember = exp(-k * 0.55) * fade;
        float3 em  = agePalette(0.33);
        em = lerp(spLuma(em).xxx, em, ageSaturation) * tint;
        col += em * ember * trailAmt * 0.22 * (1.0 - smoothstep(-pxCell, pxCell, socket));
    }

    if (size > 0.01) {
        float b    = min(bodyMax * size * (1.0 + aBass * 0.5), 0.5);
        float d    = sdRoundBox(q, b, b * cornerRound);
        float body = 1.0 - smoothstep(-pxCell, pxCell, d);
        float lift = 1.0 + 0.35 * saturate(-d / max(b, 1e-3));    // brighter toward the middle
        float hot  = 1.0 + 1.2 * exp(-shownAge * 0.9);
        col = lerp(col, cellCol * lift * hot * (1.15 + aBeat * 1.0), body);
    }

    col *= exposure;
    col *= spVignette(input.uv, vignetteAmt, 0.95);

    col = spLinearToSrgb(spTonemapTanh(col));
    col = spDither(col, input.pos.xy, 1.0 / 255.0);
    return float4(saturate(col), 1.0);
}
