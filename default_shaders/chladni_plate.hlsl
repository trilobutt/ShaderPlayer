/*{
  "SHADER_TYPE": "audio",
  "DESCRIPTION": "Sand on a vibrating square metal plate, held at its centre. The sand is thrown off the moving parts and gathers along the nodal lines, where the plate stands still. Sixteen modes of a free plate are used, in the usual cosine approximation; each is assigned the part of the spectrum at its own pitch, and the strongest ones combine into the figure. In silence the plate runs through its modes one after another, as if swept by a signal generator. Drive stands in for the music when it is keyframed.",
  "INPUTS": [
    { "NAME": "LevelRms",    "TYPE": "audio", "BAND": "rms",  "LABEL": "Level" },
    { "NAME": "LevelBass",   "TYPE": "audio", "BAND": "bass", "LABEL": "Bass" },
    { "NAME": "LevelBeat",   "TYPE": "audio", "BAND": "beat", "LABEL": "Beat" },
    { "NAME": "Drive",       "TYPE": "float", "DEFAULT": 0.0, "MIN": 0.0, "MAX": 1.0, "STEP": 0.01, "LABEL": "Drive" },
    { "NAME": "AudioAmount", "TYPE": "float", "DEFAULT": 1.0, "MIN": 0.0, "MAX": 3.0, "STEP": 0.01, "LABEL": "Audio Amount" },
    { "NAME": "PlatePitch",  "TYPE": "float", "DEFAULT": 45.0, "MIN": 15.0, "MAX": 120.0, "STEP": 1.0, "LABEL": "Plate Pitch (Hz)" },
    { "NAME": "ModeFocus",   "TYPE": "float", "DEFAULT": 3.0, "MIN": 1.0, "MAX": 8.0, "STEP": 0.1, "LABEL": "Mode Selectivity" },
    { "NAME": "SweepSpeed",  "TYPE": "float", "DEFAULT": 0.12, "MIN": 0.0, "MAX": 1.0, "STEP": 0.01, "LABEL": "Idle Sweep Speed" },
    { "NAME": "SweepStart",  "TYPE": "float", "DEFAULT": 7.0, "MIN": 0.0, "MAX": 15.0, "STEP": 0.1, "LABEL": "Idle Start Mode" },
    { "NAME": "LineWidth",   "TYPE": "float", "DEFAULT": 0.026, "MIN": 0.008, "MAX": 0.1, "STEP": 0.001, "LABEL": "Sand Line Width" },
    { "NAME": "GrainSize",   "TYPE": "float", "DEFAULT": 0.0085, "MIN": 0.004, "MAX": 0.03, "STEP": 0.0005, "LABEL": "Grain Size" },
    { "NAME": "StraySand",   "TYPE": "float", "DEFAULT": 0.03, "MIN": 0.0, "MAX": 0.3, "STEP": 0.005, "LABEL": "Stray Sand" },
    { "NAME": "SandColour",  "TYPE": "color", "DEFAULT": [1.0, 0.95, 0.86, 1.0], "LABEL": "Sand" },
    { "NAME": "MetalColour", "TYPE": "color", "DEFAULT": [0.06, 0.26, 0.62, 1.0], "LABEL": "Metal" },
    { "NAME": "LampColour",  "TYPE": "color", "DEFAULT": [1.0, 0.94, 0.86, 1.0], "LABEL": "Lamp" },
    { "NAME": "LampAngle",   "TYPE": "float", "DEFAULT": 128.0, "MIN": 0.0, "MAX": 360.0, "STEP": 1.0, "LABEL": "Lamp Direction (deg)" },
    { "NAME": "LampHeight",  "TYPE": "float", "DEFAULT": 0.75, "MIN": 0.15, "MAX": 3.0, "STEP": 0.01, "LABEL": "Lamp Height" },
    { "NAME": "BrushDepth",  "TYPE": "float", "DEFAULT": 0.6, "MIN": 0.0, "MAX": 1.0, "STEP": 0.01, "LABEL": "Brushed Finish" },
    { "NAME": "ViewTilt",    "TYPE": "float", "DEFAULT": 42.0, "MIN": 0.0, "MAX": 70.0, "STEP": 0.5, "LABEL": "View Tilt (deg)" },
    { "NAME": "PlateTurn",   "TYPE": "float", "DEFAULT": 33.0, "MIN": -180.0, "MAX": 180.0, "STEP": 1.0, "LABEL": "Plate Turn (deg)" },
    { "NAME": "TurnSpeed",   "TYPE": "float", "DEFAULT": 0.6, "MIN": -10.0, "MAX": 10.0, "STEP": 0.1, "LABEL": "Turn Speed (deg/s)" },
    { "NAME": "Zoom",        "TYPE": "float", "DEFAULT": 1.0, "MIN": 0.5, "MAX": 4.0, "STEP": 0.01, "LABEL": "Zoom" },
    { "NAME": "Exposure",    "TYPE": "float", "DEFAULT": 1.0, "MIN": 0.2, "MAX": 4.0, "STEP": 0.01, "LABEL": "Exposure" }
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

// Mode numbers and the sign that joins the degenerate pair. Every one of these has a node
// at the centre of the plate, which is where the stud holds it.
static const int MODES = 16;
static const float3 MODE[MODES] = {
    float3(1, 2,  1), float3(1, 3,  1), float3(2, 3, -1), float3(1, 4,  1),
    float3(2, 4, -1), float3(3, 4,  1), float3(2, 5, -1), float3(3, 5,  1),
    float3(1, 6, -1), float3(4, 5,  1), float3(3, 6, -1), float3(2, 7,  1),
    float3(5, 6,  1), float3(4, 7, -1), float3(3, 8,  1), float3(5, 8, -1)
};
static const float THICK = 0.035;

// A four-on-the-floor stand-in for the music, scaled like real spectrum bins.
float synthBeat() {
    float p = frac(time * 2.0);
    return exp(-6.0 * p);
}

float synthSpectrum(float hz) {
    float kick = 0.30 * synthBeat() * exp(-hz / 160.0);
    float lead = 220.0 * exp2(floor(frac(time * 0.25) * 8.0) * 0.42);
    float r = log2(max(hz, 20.0) / lead);
    float tune = 0.20 * exp(-14.0 * r * r) + 0.10 * exp(-14.0 * (r - 1.58) * (r - 1.58));
    return kick + tune * (0.7 + 0.3 * synthBeat()) + 0.012 * exp(-hz / 4000.0);
}

float spectrumAt(float hz) {
    // Bins are about 94 Hz wide and start at zero.
    float s = spectrumTexture.SampleLevel(videoSampler, float2((hz / 93.75 + 0.5) / 256.0, 0.5), 0).r;
    return s * AudioAmount + Drive * synthSpectrum(hz);
}

float2 rotate2(float2 p, float a) {
    float s = sin(a), c = cos(a);
    return float2(c * p.x - s * p.y, s * p.x + c * p.y);
}

// Displacement (x) and its gradient (yz) of the combined modes.
float3 plate(float2 p, float weight[MODES]) {
    float2 x = (p + 1.0) * 0.5 * SP_PI;
    float3 sum = 0.0;
    [unroll] for (int i = 0; i < MODES; ++i) {
        float m = MODE[i].x, n = MODE[i].y, sg = MODE[i].z;
        float2 sm, cm, sn, cn;
        sincos(x * m, sm, cm);
        sincos(x * n, sn, cn);
        sum += weight[i] * float3(cm.x * cn.y + sg * cn.x * cm.y,
                                  -0.5 * SP_PI * (m * sm.x * cn.y + sg * n * sn.x * cm.y),
                                  -0.5 * SP_PI * (n * cm.x * sn.y + sg * m * cn.x * sm.y));
    }
    return sum;
}

// Displacement alone. Every cosine up to the eighth harmonic follows from the first by
// recurrence, which makes this cheap enough to ask about each grain in the air.
float plateHeight(float2 p, float weight[MODES]) {
    float2 c1 = cos((p + 1.0) * 0.5 * SP_PI);
    float2 c[9];
    c[0] = 1.0;
    c[1] = c1;
    int i;
    [unroll] for (i = 2; i < 9; ++i) c[i] = 2.0 * c1 * c[i - 1] - c[i - 2];
    float sum = 0.0;
    [unroll] for (i = 0; i < MODES; ++i) {
        int m = int(MODE[i].x), n = int(MODE[i].y);
        sum += weight[i] * (c[m].x * c[n].y + MODE[i].z * c[n].x * c[m].y);
    }
    return sum;
}

// Grains in flight. They are sorted into layers, each a sheet of grains thrown together
// that rises and falls as a parabola; `axis` is the view ray or the lamp ray, so the same
// function gives the grain and its shadow. Returns the normal in the axis frame and cover.
static const int AIR_LAYERS = 8;
float4 airborne(float2 p, float3 axis, int layer, float height, float energy, float beat,
                float weight[MODES], float size, float footprint) {
    float2 at = p + axis.xy / max(axis.z, 0.12) * height;
    if (max(abs(at.x), abs(at.y)) > 1.0) return 0.0;
    // A grain stays inside its own cell, so one cell answers for each layer.
    float cell = size * 3.0;
    float turn = 0.7 + 0.9 * layer;
    float2 g = rotate2(at, turn) / cell;
    float2 id = floor(g);
    float3 h = spHash33(float3(id, 20.0 + layer));
    float2 c = rotate2((id + 0.5 + (h.xy - 0.5) * 0.6) * cell, -turn);
    float w = abs(plateHeight(c, weight));
    // The higher sheets draw only on the strongest movement. A beat jolts the whole plate.
    float reach = smoothstep(0.16 + 0.30 * layer / AIR_LAYERS, 0.85, w);
    float share = saturate(reach * pow(energy, 1.7) + 0.14 * beat);
    if (h.z > share) return 0.0;
    float rad = size * (0.42 + 0.18 * frac(h.z * 71.3 + h.x));
    float shown = max(rad, 0.75 * footprint);
    float3 off = float3(at - c, 0.0);
    off -= axis * dot(off, axis);
    float r = length(off) / shown;
    float a = (1.0 - smoothstep(1.0 - 0.5 * footprint / shown, 1.0 + 0.5 * footprint / shown, r))
            * (rad * rad) / (shown * shown);
    return float4(normalize(off / shown + axis * sqrt(max(1.0 - r * r, 0.05))), a);
}

// Sand lying at a spot where the plate moves by w, on a slope `steep`: distance to the
// nodal line in plate units, turned into cover.
float sandCover(float w, float steep, float width) {
    float d = w / (steep * width);
    return exp(-min(d * d, 40.0));
}

// One scatter of grains. xyz = normal, w = coverage of the topmost grain at p. Density at
// a grain's own centre comes from the first-order expansion of w, so no grain is cut.
float4 grains(float2 p, float3 field, float steep, float width, float size, float seed,
              float stray, float hop, float footprint) {
    float2 g = p / size;
    float2 id0 = floor(g);
    float4 best = float4(0.0, 0.0, 1.0, 0.0);
    float top = -1.0;
    [unroll] for (int j = -1; j <= 1; ++j) {
        [unroll] for (int i = -1; i <= 1; ++i) {
            float2 id = id0 + float2(i, j);
            float3 h = spHash33(float3(id, seed));
            float2 c = (id + 0.5 + (h.xy - 0.5) * 0.9) * size;
            float w = field.x + dot(field.yz, c - p);
            // Grains on a moving part dance; those on a node lie still.
            c += hop * size * saturate(abs(w) * 1.5) * sin(time * (23.0 + 17.0 * h.xy) + h.yx * 40.0);
            float cover = sandCover(w, steep, width);
            if (h.z < cover * 1.05 + stray) {
                float rad = size * (0.40 + 0.22 * frac(h.z * 71.3 + h.x));
                float2 l = (p - c) / rad;
                float r2 = dot(l, l);
                float a = 1.0 - smoothstep(1.0 - footprint / rad, 1.0 + footprint / rad, sqrt(r2));
                float rank = frac(h.x * 13.7 + h.y * 5.1);
                if (a > 0.02 && rank > top) {
                    top = rank;
                    best = float4(normalize(float3(l, sqrt(max(1.0 - r2, 0.05)))), a);
                }
            }
        }
    }
    return best;
}

float slabHit(float3 ro, float3 rd, float3 centre, float3 halfSize) {
    float3 inv = 1.0 / (abs(rd) < 1e-5 ? 1e-5 : rd);
    float3 a = (centre - ro) * inv, b = abs(inv) * halfSize;
    float3 n = a - b, f = a + b;
    return min(min(f.x, f.y), f.z) > max(max(max(n.x, n.y), n.z), 0.0) ? 1.0 : 0.0;
}

float4 main(PS_INPUT input) : SV_TARGET {
    float2 res = max(videoResolution, 1.0);
    float2 ndc = float2((input.uv.x * 2.0 - 1.0) * res.x / res.y, 1.0 - input.uv.y * 2.0);

    // Mode weights. Music falls off with frequency, so each mode's bin is lifted by the
    // square root of its pitch before the modes compete.
    float weight[MODES];
    float amp[MODES];
    float strongest = 1e-4, loud = 0.0;
    int k;
    [unroll] for (k = 0; k < MODES; ++k) {
        float order = dot(MODE[k].xy, MODE[k].xy);
        float hz = PlatePitch * order;
        amp[k] = spectrumAt(hz) * sqrt(order / 5.0);
        strongest = max(strongest, amp[k]);
        loud += amp[k];
    }
    float heard = smoothstep(0.05, 0.5, loud);
    float sweep = SweepStart + SweepSpeed * time;
    float tri = abs(frac((sweep) / 30.0) * 2.0 - 1.0);
    sweep = (1.0 - tri) * 15.0;
    // The generator dwells on each resonance and moves quickly between them.
    float dwell = floor(sweep) + smoothstep(0.62, 1.0, frac(sweep));
    float total = 1e-4;
    [unroll] for (k = 0; k < MODES; ++k) {
        float idle = saturate(1.0 - abs(k - dwell));
        float live = pow(max(amp[k] / strongest, 1e-4), ModeFocus);
        weight[k] = lerp(idle, live, heard);
        total += weight[k];
    }
    [unroll] for (k = 0; k < MODES; ++k) weight[k] /= total;

    float beat = saturate(LevelBeat * AudioAmount + Drive * synthBeat());
    float bass = LevelBass * AudioAmount + 0.25 * Drive * synthBeat();
    float level = LevelRms * AudioAmount + 0.18 * Drive;

    // How hard the plate is driven. The idle generator runs it gently.
    float energy = max(saturate((level + 0.2 * bass) / 0.42), 0.12 * (1.0 - heard));
    float throwHeight = 0.015 + 0.36 * energy * energy + 0.12 * beat;

    // Camera over the bench. World z is up and the plate's top face is z = 0.
    float tilt = radians(ViewTilt);
    float3 ro = float3(0.0, -sin(tilt), cos(tilt)) * 4.6;
    float3 fw = normalize(float3(0.0, -0.31 * sin(tilt), 0.0) - ro);
    float3 rt = float3(1.0, 0.0, 0.0);
    float3 up = cross(rt, fw);
    float focal = 3.9 * Zoom;
    float3 rd = normalize(fw * focal + rt * ndc.x + up * ndc.y);

    float spin = radians(PlateTurn + TurnSpeed * time);
    float3 ro2 = float3(rotate2(ro.xy, -spin), ro.z);
    float3 rd2 = float3(rotate2(rd.xy, -spin), rd.z);
    float la = radians(LampAngle);
    float3 lampPos = float3(1.9 * cos(la), 1.9 * sin(la), LampHeight);
    lampPos.xy = rotate2(lampPos.xy, -spin);

    // Plate as a slab: entry distance on each axis.
    float3 inv = 1.0 / (abs(rd2) < 1e-5 ? 1e-5 : rd2);
    float3 boxC = float3(0.0, 0.0, -0.5 * THICK), boxH = float3(1.0, 1.0, 0.5 * THICK);
    float3 t1 = (boxC - ro2) * inv, t2 = abs(inv) * boxH;
    float3 tn = t1 - t2, tf = t1 + t2;
    float tNear = max(max(tn.x, tn.y), tn.z), tFar = min(min(tf.x, tf.y), tf.z);
    float tBench = (-0.42 - ro2.z) / min(rd2.z, -1e-3);

    float3 lampLin = spSrgbToLinear(LampColour.rgb);
    float3 metalLin = spSrgbToLinear(MetalColour.rgb);
    float  pxAt = 2.0 / (res.y * focal);

    // Bench, with the plate's shadow: the shadow of a square from a point lamp, softened
    // by its distance above the bench.
    float3 b = ro2 + rd2 * tBench;
    float3 bl = lampPos - b;
    float  up01 = (-0.0 - b.z) / max(bl.z, 0.05);
    float2 sh = abs(b.xy + bl.xy * up01) - 1.0;
    float  shade = smoothstep(-0.05, 0.09, max(sh.x, sh.y));
    float  bd2 = dot(bl, bl);
    float3 bench = lerp(metalLin, spLuma(metalLin).xxx, 0.2) * lampLin
                 * (shade * 1.1 * bl.z / sqrt(bd2) / (0.35 + 0.42 * bd2) + 0.012);

    // Silhouette: eight cheap slab tests over the pixel. Where the centre ray slips past
    // but others land, the nearest point of the top face stands in for the surface.
    float cover8 = 0.0;
    [unroll] for (k = 0; k < 8; ++k) {
        float2 j = float2((k + 0.5) / 8.0, frac((k + 0.5) * 0.625)) - 0.5;
        float3 d8 = fw * focal + rt * (ndc.x + 2.0 * j.x / res.y) + up * (ndc.y + 2.0 * j.y / res.y);
        cover8 += slabHit(ro2, float3(rotate2(d8.xy, -spin), d8.z), boxC, boxH) / 8.0;
    }
    bool   hit = tFar > max(tNear, 0.0);
    float  tTop = -ro2.z / min(rd2.z, -1e-3);
    float  t  = hit ? tNear : tTop;
    float3 pt = ro2 + rd2 * t;
    float2 over = abs(pt.xy) - 1.0;
    bool   topFace = hit ? tn.z >= max(tn.x, tn.y) : max(over.x, over.y) < 3.0 * pxAt * t;
    if (!hit) pt = float3(clamp(pt.xy, -1.0, 1.0), 0.0);
    float2 p  = pt.xy;
    float  fp = pxAt * t;
    float  fpView = fp / max(-rd2.z, 0.15);       // long axis of the footprint on the plate

    float3 field = plate(p, weight);
    float  steep = sqrt(dot(field.yz, field.yz) + 1.6);
    // Sand rests wherever the movement is too weak to lift it, and that strip narrows as
    // the drive grows.
    float  width = LineWidth * lerp(1.15, 0.5, energy);

    float3 toLamp = lampPos - pt;
    float  ld2 = dot(toLamp, toLamp);
    float3 L = toLamp / sqrt(ld2);
    float  pool = 2.6 / (0.45 + ld2 * 0.75);
    float3 V = -rd2;

    // Brushed metal. Grooves run along x, so light spreads across them and stays tight
    // along them. The vibrating plate tips the reflection by its own slope.
    float2 brushUv = p * float2(0.22, 7.0);
    float  keep = 1.0 - smoothstep(0.004, 0.014, fpView);
    float  br = noiseTexture.SampleLevel(noiseSampler, brushUv, 0).r - 0.5;
    br += 0.8 * keep * (noiseTexture.SampleLevel(noiseSampler, p * float2(0.55, 23.0) + 0.37, 0).r - 0.5);
    // The plate moves far faster than a frame, so the eye sees its highlight averaged over
    // the swing: smeared where the plate moves and sharp along the nodal lines.
    float  swing = energy * energy * 0.9 + 0.25 * beat * energy;
    float  moved = saturate(swing * (abs(field.x) * 1.6 + 0.10 * length(field.yz)));
    br *= 1.0 - 0.85 * moved;
    float3 n = normalize(float3(0.0, br * 0.16 * BrushDepth, 1.0));
    float3 H = normalize(L + V);
    float  hz2 = max(dot(H, n), 0.05);
    float2 aniso = float2(lerp(0.20, 0.24, BrushDepth), lerp(0.20, 0.95, BrushDepth));
    float2 smear = sqrt(aniso * aniso + moved * float2(0.55, 0.30));
    float2 hp = float2(H.x - n.x * hz2, H.y - n.y * hz2) / (smear * hz2);
    float  spec = exp(-min(dot(hp, hp), 40.0)) * sqrt(aniso.x * aniso.y / (smear.x * smear.y));
    float  diff = max(dot(n, L), 0.0);
    float3 metal = metalLin * (0.62 * diff + 0.02) * (1.0 + br * 0.8 * BrushDepth);
    metal += lerp(metalLin * 1.6, 1.0.xxx, 0.20) * spec * 0.95 * (0.8 + br * 1.1 * BrushDepth);

    // Sand: two sizes of grain over one another. Past the point where a grain is smaller
    // than a pixel, the scatter gives way to its mean cover.
    float  stray = StraySand * lerp(1.0, 0.5, energy);
    float  hop = min(0.05 + 0.5 * energy + 0.3 * beat, 0.6);
    float2 toL2 = L.xy / max(L.z, 0.12);
    float4 gA = grains(p, field, steep, width, GrainSize, 1.0, stray, hop, fpView * 0.6);
    float4 gB = grains(p, field, steep, width * 0.72, GrainSize * 0.72, 2.0, stray * 0.5, hop, fpView * 0.6);
    float  resolved = 1.0 - smoothstep(0.45, 1.0, fpView / GrainSize);

    // Shadows on the metal: of single grains, and of the ridge as a whole.
    float2 so = toL2 * GrainSize * 0.55;
    float3 fieldS = float3(field.x + dot(field.yz, so), field.yz);
    float4 gS = grains(p + so, fieldS, steep, width, GrainSize, 1.0, stray, hop, fpView * 0.6);
    float2 ro3 = toL2 * width * 0.35;
    float  ridge = sandCover(field.x + dot(field.yz, ro3), steep, width);
    metal *= 1.0 - 0.85 * max(gS.w * resolved, ridge * lerp(0.9, 0.55, resolved));

    float  cover = sandCover(field.x, steep, width);
    float2 slope = -2.0 * field.x / (steep * steep * width * width) * cover * field.yz * width * 0.55;
    float3 nPile = normalize(float3(-slope, 1.0));
    float3 sandLin = spSrgbToLinear(SandColour.rgb);
    float4 gr = gA.w > 0.5 ? gA : gB;
    float  sandA = max(gA.w, gB.w);
    float3 nGr = normalize(gr.xyz * float3(0.9, 0.9, 1.0) + nPile * 0.9);
    float  tone = 0.72 + 0.5 * spHash12(floor(p / (GrainSize * 0.8)) + 9.0);
    float3 lit = sandLin * (pow(saturate(dot(nGr, L)), 0.9) * tone * 1.35 + 0.02);
    lit += 0.5 * pow(saturate(dot(nGr, H)), 40.0);
    float3 mean = sandLin * (saturate(dot(nPile, L)) * 1.05 + 0.02);
    float3 top = lerp(lerp(metal, mean, saturate(cover * 0.95 + 0.6 * stray)), lerp(metal, lit, sandA), resolved);

    // Grains in the air throw their shadows well clear of themselves, which is what gives
    // away how high they are.
    float airShade = 0.0;
    float4 fly = 0.0;
    float2 pView = ro2.xy + rd2.xy * tTop;
    [unroll] for (k = 0; k < AIR_LAYERS; ++k) {
        float beatTime = frac(time * (3.1 + 0.37 * k) + 0.618 * k);
        float z = throwHeight * (k + 1.0) / AIR_LAYERS * 4.0 * beatTime * (1.0 - beatTime);
        float4 g = airborne(pView, V, k, z, energy, beat, weight, GrainSize, fp);
        if (g.w > fly.w) fly = g;
        // The lamp has width, so a shadow pales as its grain climbs.
        airShade = max(airShade, airborne(p, L, k, z, energy, beat, weight, GrainSize, fpView).w / (1.0 + 4.0 * z));
    }
    top *= 1.0 - 0.85 * airShade;

    // The stud and its washer.
    float  rad = length(p);
    float3 nStud = normalize(float3(p / max(rad, 1e-4) * smoothstep(0.018, 0.034, rad) * 1.2, 1.0));
    float3 stud = (metalLin * 0.4 + 0.12) * (0.3 * saturate(dot(nStud, L)) + 1.6 * pow(saturate(dot(nStud, H)), 24.0));
    top = lerp(top, top * 0.25, (1.0 - smoothstep(0.03, 0.06, length(p + toL2 * 0.018))));
    top = lerp(stud, top, smoothstep(0.034 - fpView, 0.034 + fpView, rad));

    // Chamfer: a bright line where the edge of the plate turns to the lamp.
    float2 e2 = 1.0 - abs(p);
    float  ed = min(e2.x, e2.y);
    float2 en = e2.x < e2.y ? float2(sign(p.x), 0.0) : float2(0.0, sign(p.y));
    float  cham = 1.0 - smoothstep(0.006, 0.006 + fpView, ed);
    float  chamLit = saturate(dot(normalize(float3(en, 1.0)), L));
    top = lerp(top, (metalLin * 0.5 + 0.25) * chamLit * chamLit * 1.6, cham);

    float3 sideN = tn.x > tn.y ? float3(-sign(rd2.x), 0.0, 0.0) : float3(0.0, -sign(rd2.y), 0.0);
    float3 side = metalLin * (0.7 * saturate(dot(sideN, L)) + 0.03);
    float3 col = topFace ? top : side;
    col *= lampLin * pool;

    col = lerp(bench, col, cover8);
    float3 flyLit = sandLin * (pow(saturate(dot(fly.xyz, L)), 0.8) * 1.5 + 0.03) * lampLin * pool;
    col = lerp(col, flyLit, fly.w);

    col *= Exposure * (1.0 + 0.12 * beat);
    col = spLinearToSrgb(spTonemapACES(col));
    return float4(saturate(spDither(col, input.pos.xy, 1.0 / 255.0)), 1.0);
}
