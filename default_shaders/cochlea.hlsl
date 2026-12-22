/*{
  "SHADER_TYPE": "audio",
  "DESCRIPTION": "The inner ear drawn as a dissection plate, unroofed and seen from above, with the music playing on it. The spectrum is laid along the coiled basilar membrane by the Greenwood map for the human ear: 20 kHz at the broad outer base, 20 Hz at the apex in the middle. Each sound peaks at its own place, dies away sharply towards the apex, and spreads towards the base. Excited places lift the membrane, light the single inner and triple outer rows of hair cells, and fire the nerve fibres beside them. In silence a click travels the coil from base to apex. Drive stands in for the music when it is keyframed.",
  "INPUTS": [
    { "NAME": "LevelBeat",   "TYPE": "audio", "BAND": "beat", "LABEL": "Beat" },
    { "NAME": "LevelRms",    "TYPE": "audio", "BAND": "rms",  "LABEL": "Level" },
    { "NAME": "Drive",       "TYPE": "float", "DEFAULT": 0.0, "MIN": 0.0, "MAX": 1.0, "STEP": 0.01, "LABEL": "Drive" },
    { "NAME": "AudioAmount", "TYPE": "float", "DEFAULT": 1.0, "MIN": 0.0, "MAX": 4.0, "STEP": 0.01, "LABEL": "Audio Amount" },
    { "NAME": "TrebleLift",  "TYPE": "float", "DEFAULT": 3.0, "MIN": 0.0, "MAX": 9.0, "STEP": 0.1, "LABEL": "Treble Lift (dB/octave)" },
    { "NAME": "Compression", "TYPE": "float", "DEFAULT": 0.6, "MIN": 0.2, "MAX": 1.0, "STEP": 0.01, "LABEL": "Loudness Exponent" },
    { "NAME": "Turns",       "TYPE": "float", "DEFAULT": 2.6, "MIN": 1.5, "MAX": 4.0, "STEP": 0.05, "LABEL": "Turns" },
    { "NAME": "CellCount",   "TYPE": "float", "DEFAULT": 300.0, "MIN": 80.0, "MAX": 700.0, "STEP": 1.0, "LABEL": "Hair Cells per Row" },
    { "NAME": "WaveHeight",  "TYPE": "float", "DEFAULT": 1.0, "MIN": 0.0, "MAX": 3.0, "STEP": 0.01, "LABEL": "Travelling Wave" },
    { "NAME": "WaveSpeed",   "TYPE": "float", "DEFAULT": 1.0, "MIN": 0.0, "MAX": 4.0, "STEP": 0.01, "LABEL": "Wave Speed" },
    { "NAME": "NerveColour", "TYPE": "color", "DEFAULT": [1.0, 0.22, 0.06, 1.0], "LABEL": "Nerve Fibres" },
    { "NAME": "CellColour",  "TYPE": "color", "DEFAULT": [0.10, 0.95, 0.62, 1.0], "LABEL": "Hair Cells" },
    { "NAME": "BoneColour",  "TYPE": "color", "DEFAULT": [0.33, 0.36, 0.55, 1.0], "LABEL": "Bone" },
    { "NAME": "Glow",        "TYPE": "float", "DEFAULT": 0.7, "MIN": 0.0, "MAX": 2.0, "STEP": 0.01, "LABEL": "Excitation Glow" },
    { "NAME": "ScaleMarks",  "TYPE": "float", "DEFAULT": 0.6, "MIN": 0.0, "MAX": 1.0, "STEP": 0.01, "LABEL": "Frequency Marks" },
    { "NAME": "LampAngle",   "TYPE": "float", "DEFAULT": 130.0, "MIN": 0.0, "MAX": 360.0, "STEP": 1.0, "LABEL": "Lamp Direction (deg)" },
    { "NAME": "CoilTurn",    "TYPE": "float", "DEFAULT": 20.0, "MIN": -180.0, "MAX": 180.0, "STEP": 1.0, "LABEL": "Coil Rotation (deg)" },
    { "NAME": "Zoom",        "TYPE": "float", "DEFAULT": 1.0, "MIN": 0.5, "MAX": 5.0, "STEP": 0.01, "LABEL": "Zoom" },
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

static const float R_APEX = 0.15;
static const float R_BASE = 0.86;
static const float COIL_EXP = 1.12;

float synthBeat() {
    return exp(-6.0 * frac(time * 2.0));
}

// A four-on-the-floor stand-in for the music, scaled like real spectrum bins.
float synthSpectrum(float hz) {
    float kick = 0.55 * synthBeat() * exp(-hz / 130.0);
    float lead = 262.0 * exp2(floor(frac(time * 0.25) * 8.0) * 0.42);
    float tune = 0.0;
    [unroll] for (int h = 1; h <= 4; ++h) {
        float r = log2(max(hz, 20.0) / (lead * h));
        tune += 0.34 / h * exp(-min(60.0 * r * r, 40.0)) * (0.6 + 0.4 * exp(-4.0 * frac(time * 2.0)));
    }
    float hat = 0.07 * exp(-9.0 * frac(time * 4.0 + 0.5)) * smoothstep(5000.0, 9000.0, hz);
    return kick + tune + hat;
}

// Greenwood (1990), human: x is the fraction of the membrane from the apex.
float placeToHz(float x) {
    return 165.4 * (pow(10.0, 2.1 * x) - 0.88);
}

float hzToPlace(float hz) {
    return log10(hz / 165.4 + 0.88) / 2.1;
}

// Response of one place. A tone travels in from the base and stops just past its own
// place, so a place hears components up to its own frequency with a skirt below it. The
// taps are 2.6% apart: finer than two bins at 10 kHz, so no narrow line falls between.
float excitation(float x) {
    float fc = placeToHz(x);
    float peak = 0.0;
    [loop] for (int i = 0; i < 26; ++i) {
        float oct = 0.06 - 0.038 * i;
        float hz = fc * exp2(oct);
        float skirt = oct > 0.0 ? 1.0 - oct / 0.09 : exp(oct * 11.0);
        float s = spectrumTexture.SampleLevel(videoSampler, float2((hz / 93.75 + 0.5) / 256.0, 0.5), 0).r;
        peak = max(peak, skirt * (s * AudioAmount + Drive * synthSpectrum(hz)));
    }
    float lift = exp2(TrebleLift / 6.02 * clamp(log2(max(fc, 20.0) / 250.0), -1.0, 5.5));
    return pow(max(peak * lift * 1.75, 0.0), Compression * 1.6);
}

float coilRadius(float th, float span) {
    return R_APEX + (R_BASE - R_APEX) * pow(max(th / span, 0.0), COIL_EXP);
}

float discMask(float d, float r, float px) {
    return 1.0 - smoothstep(r - px, r + px, d);
}

float4 main(PS_INPUT input) : SV_TARGET {
    float2 res = max(videoResolution, 1.0);
    float  px  = 2.0 / (res.y * Zoom);
    float2 q   = float2((input.uv.x * 2.0 - 1.0) * res.x / res.y, 1.0 - input.uv.y * 2.0) / Zoom;
    q.y -= 0.02;

    // The coil is seen a little from the side, so it is wider than it is tall.
    float2 p = float2(q.x * 0.84, q.y);
    float  r = max(length(p), 1e-4);
    float  span = Turns * SP_TAU;
    float  phi = atan2(p.y, p.x) - radians(CoilTurn);
    phi -= SP_TAU * floor(phi / SP_TAU);

    // Nearest turn of the spiral.
    float th = 0.0, off = 10.0;
    [unroll] for (int k = 0; k < 5; ++k) {
        float c = phi + SP_TAU * k;
        if (c <= span) {
            float o = r - coilRadius(c, span);
            if (abs(o) < abs(off)) { off = o; th = c; }
        }
    }
    // Past either end the ribbon closes in a round cap about its last point.
    float endTh  = span;
    float endA   = endTh + radians(CoilTurn);
    float2 endP  = coilRadius(endTh, span) * float2(cos(endA), sin(endA));
    float  capD  = length(p - endP);
    bool   inCap = dot(p - endP, float2(-sin(endA), cos(endA))) > 0.0 && capD < abs(off);
    if (inCap) th = endTh;

    float rad   = coilRadius(th, span);
    float gap   = (R_BASE - R_APEX) / Turns * COIL_EXP * pow(max(th / span, 0.02), COIL_EXP - 1.0);
    float halfW = 0.5 * gap;
    float t     = (inCap ? capD * (dot(p - endP, endP) > 0.0 ? 1.0 : -1.0) : off) / halfW;
    float ptx   = px / halfW;

    // Arc length from the apex gives the place, and the place gives the frequency.
    float sTh  = R_APEX * th + (R_BASE - R_APEX) * span / (COIL_EXP + 1.0) * pow(max(th / span, 0.0), COIL_EXP + 1.0);
    float sEnd = R_APEX * span + (R_BASE - R_APEX) * span / (COIL_EXP + 1.0);
    float x    = sTh / sEnd;
    float wx   = px / sEnd * rad / max(r, 0.05) ;

    // Silence: a click enters at the base and slows as it nears the apex, while the
    // nerve keeps up its spontaneous firing.
    float heard = saturate((LevelRms * AudioAmount + Drive * 0.2) * 8.0);
    float ck = frac(time * 0.16 + 0.12);
    float cx = 1.05 - 1.1 * pow(max(ck, 0.0), 0.62);
    float dx = (x - cx) / (x > cx ? 0.085 : 0.030);
    float click = 0.85 * exp(-min(dx * dx, 40.0)) * smoothstep(0.0, 0.05, ck) * (1.0 - heard);
    float ex = saturate(max(excitation(x), click));
    float lit = ex * ex * (3.0 - 2.0 * ex);

    // Relief. Bony walls stand between the turns, the shelf of the spiral lamina slopes in
    // from the axis, and the membrane lies in the trough.
    float la = radians(LampAngle);
    float3 L = normalize(float3(cos(la), sin(la), 0.55));
    float2 er = p / r;
    float2 et = float2(-er.y, er.x);
    // Innermost turn: nothing lies inside it but the axis, so its fibres run on to the
    // nerve and no wall stands in their way.
    float  open = t < 0.0 && th < SP_TAU ? 1.0 : 0.0;
    float  a = abs(t);
    float  wallH = smoothstep(0.62, 0.98, a) * (1.0 - open);
    // The ribbon runs out to a point at both ends of the canal.
    float  taper = smoothstep(0.0, 0.035, x) * (1.0 - smoothstep(0.955, 0.998, x));
    float  tr = -0.12 + (t + 0.12) / max(taper, 0.04);
    float  ptr = ptx / max(taper, 0.04);
    float  slopeT = -sign(t) * 1.0 * wallH * (1.0 - wallH) * 5.0;
    slopeT += (t < -0.25 ? 0.55 : 0.0) * (1.0 - wallH);

    // Travelling wave: wavelength shortens as the wave slows towards its place. The
    // motion is slowed to a rate the eye can follow.
    float phase = SP_TAU * (46.0 * pow(max(1.0 - x, 0.0), 1.25) - 1.4 * WaveSpeed * time);
    float wPh = wx * SP_TAU * 46.0 * 1.25;
    float bm = smoothstep(-0.44, -0.16, tr) * (1.0 - smoothstep(0.42, 0.66, tr));
    float wave = WaveHeight * lit * bm;
    float slopeS = 1.5 * wave * spBandLimitedCos(phase, wPh);
    float crest  = 0.5 + 0.5 * spBandLimitedCos(phase + 1.5708, wPh);
    float3 n = normalize(float3(er * slopeT + et * slopeS, 1.0));
    float  dif = saturate(dot(n, L));
    float3 H = normalize(L + float3(0.0, 0.0, 1.0));
    float  spec = pow(saturate(dot(n, H)), 40.0);

    float3 boneLin  = spSrgbToLinear(BoneColour.rgb);
    float3 nerveLin = spSrgbToLinear(NerveColour.rgb);
    float3 cellLin  = spSrgbToLinear(CellColour.rgb);

    // Bone, stippled with the openings of its fine canals.
    float tex = noiseTexture.SampleLevel(noiseSampler, p * 1.1, 0).r - 0.5;
    float pore = noiseTexture.SampleLevel(noiseSampler, p * 3.1 + 0.4, 0).g;
    float3 col = boneLin * (0.05 + 1.15 * dif * dif) * (0.9 + 0.7 * tex);
    col *= 1.0 - 0.55 * smoothstep(0.80, 0.93, pore) * wallH;
    col += boneLin * spec * 0.8 * wallH;
    col *= lerp(0.20, 1.0, max(wallH, 0.0));

    // Nerve fibres: fine radial threads running in from the inner hair cells to the axis,
    // gathering into bundles as they go.
    float along = x * CellCount;
    float wA = wx * CellCount;
    float shelf = max(smoothstep(-0.98, -0.84, t), open) * (1.0 - smoothstep(-0.42 - ptr, -0.40 + ptr, tr));
    shelf *= open > 0.0 ? 1.0 : smoothstep(0.0, 0.1, taper);
    float inwards = saturate((-0.4 - t) / 0.55);
    float bundle = along + 0.42 * sin(SP_TAU * along / 6.0) * inwards;
    float thread = 0.5 + 0.5 * spBandLimitedCos(SP_TAU * bundle, SP_TAU * wA);
    thread = lerp(thread * thread, 0.375, smoothstep(0.35, 0.6, wA));
    float unit = floor(bundle + 0.5);
    float rnd = spHash12(float2(unit, 11.0));
    float idleFire = pow(max(0.5 + 0.5 * sin(time * (1.0 + 2.0 * rnd) + 40.0 * rnd), 0.0), 12.0) * 0.35;
    // Spikes run from the cell to the axis, faster where the place is driven harder.
    float spike = frac(inwards * 0.8 - time * (0.7 + 1.6 * rnd) + rnd * 7.0);
    float pulse = pow(max(1.0 - spike, 0.0), 5.0) * smoothstep(0.0, 0.12, spike) * 1.4;
    float fire = lit * (0.55 + 1.6 * pulse) + idleFire * (0.25 + pulse);
    float dress = 0.05 + 0.12 * dif;
    col = lerp(col, nerveLin * (dress + 3.2 * fire) * (0.12 + thread), shelf);

    // Basilar membrane: transverse fibres, a glassy skin over them. It widens from base
    // to apex although the canal around it narrows.
    float wide = lerp(0.62, 1.0, 1.0 - x);
    float outer = -0.08 + 0.62 * wide;
    float skin = smoothstep(-0.42 - ptr, -0.42 + ptr, tr) * (1.0 - smoothstep(outer - ptr, outer + ptr, tr)) * saturate(taper * 20.0);
    float fibre = 0.5 + 0.5 * spBandLimitedCos(SP_TAU * along * 2.0, SP_TAU * wA * 2.0);
    float3 skinCol = lerp(boneLin, cellLin, 0.35) * (0.025 + 0.17 * dif) * (0.7 + 0.5 * fibre);
    skinCol += cellLin * wave * crest * 0.55 + lerp(cellLin, 1.0.xxx, 0.5) * spec * (0.10 + 0.6 * wave);
    col = lerp(col, skinCol, skin);

    // Hair cells: one inner row and three outer rows set in quincunx. Each is a round
    // cell with its bundle drawn across it, a bar on the inner cells and a V on the outer.
    float cellPitch = sEnd / CellCount;
    float cellA = 0.0, bundleA = 0.0, cellGlow = 0.0;
    [unroll] for (int m = 0; m < 4; ++m) {
        float tc = m == 0 ? -0.31 : -0.31 + wide * (0.20 + 0.155 * m);
        float sh = m == 2 ? 0.5 : 0.0;
        float id = floor(along + sh) + 0.5 - sh;
        float2 d = float2((along - id) * cellPitch, (t - tc) * halfW);
        float rowW = m == 0 ? 0.075 * halfW : 0.068 * wide * halfW;
        float rc = min(cellPitch * 0.46, rowW);
        float body = discMask(length(d), rc, px) * smoothstep(0.0, 2.0 * px, rc);
        float v = m == 0 ? abs(d.y) : abs(d.y + 0.35 * rc - abs(d.x) * 0.8) * 0.78;
        float bund = (1.0 - smoothstep(rc * 0.14, rc * 0.14 + px, v)) * step(abs(d.x), rc * 0.72) * body;
        float each = excitation(saturate(id / CellCount));
        each = saturate(max(each, click));
        cellA = max(cellA, body);
        bundleA = max(bundleA, bund * smoothstep(1.5, 4.0, rc / px));
        cellGlow = max(cellGlow, body * each);
    }
    float live = inCap ? 0.0 : smoothstep(0.55, 0.8, taper);
    float gl = cellGlow * cellGlow * (3.0 - 2.0 * cellGlow);
    float3 cellCol = cellLin * (0.035 + 0.15 * dif + 2.8 * gl) + 1.3 * gl * gl;
    cellCol = lerp(cellCol, 0.02 + cellLin * 0.05 + 2.2 * gl, bundleA * 0.8);
    col = lerp(col, cellCol, cellA * live);

    // Light spilling from an excited place across the canal.
    float spill = exp(-abs(t + 0.12) * 2.4);
    col += Glow * (cellLin * 0.22 + nerveLin * 0.16 * smoothstep(0.2, -0.6, t)) * lit * spill * live;

    // Octave and decade marks on the outer wall, placed by the inverse map.
    static const float MARK[10] = { 20.0, 50.0, 100.0, 200.0, 500.0, 1000.0, 2000.0, 5000.0, 10000.0, 20000.0 };
    float mark = 0.0;
    [unroll] for (int g = 0; g < 10; ++g) {
        float d = abs(x - hzToPlace(MARK[g])) * sEnd;
        bool decade = g == 2 || g == 5 || g == 8;
        float lo = decade ? 0.60 : 0.72;
        float w = decade ? 0.0045 : 0.0022;
        mark = max(mark, (1.0 - smoothstep(w, w + px, d)) * smoothstep(lo - ptx, lo + ptx, t) * (1.0 - smoothstep(0.92 - ptx, 0.92 + ptx, t)));
    }
    col = lerp(col, float3(1.0, 0.92, 0.72) * (0.55 + 0.9 * lit), mark * ScaleMarks * live);

    // Axis: the cut end of the nerve at the centre of the coil, where the threads gather.
    float coreR = R_APEX - 0.42 * halfW;
    float inCore = 1.0 - smoothstep(coreR - px, coreR + px, r);
    float2 nb = p / 0.015;
    nb.x += 0.5 * frac(floor(nb.y) * 0.5) * 2.0;
    float2 cellId = floor(nb);
    float2 jit = spHash22(cellId);
    float axon = discMask(length(frac(nb) - 0.5 - 0.4 * (jit - 0.5)) * 0.015, 0.0036 + 0.0022 * jit.x, px);
    float coreFire = 0.10 + 1.1 * pow(max(0.5 + 0.5 * sin(time * (1.5 + 3.0 * jit.x) + jit.y * 40.0), 0.0), 6.0) * (0.35 + 1.5 * heard);
    col = lerp(col, nerveLin * (0.03 + axon * coreFire * 1.6), inCore);

    // Outside the coil the temporal bone falls away into the dark, with the canal's outer
    // wall catching the lamp.
    float outT = inCap ? a : t;
    float outMask = smoothstep(0.98, 1.06, outT);
    float edgeD = max(outT - 1.0, 0.0) * halfW;
    float cell = noiseTexture.SampleLevel(noiseSampler, p * 1.9 + 0.2, 0).g;
    float marrow = smoothstep(0.55, 0.80, cell);
    float2 nm = float2(noiseTexture.SampleLevel(noiseSampler, p * 1.9 + 0.2 + float2(0.012, 0.0), 0).g,
                       noiseTexture.SampleLevel(noiseSampler, p * 1.9 + 0.2 + float2(0.0, 0.012), 0).g) - cell;
    float spong = saturate(dot(normalize(float3(nm * 3.0, 1.0)), L));
    float3 outside = boneLin * (0.04 + 0.9 * spong * spong) * (1.0 - 0.5 * marrow) * exp(-edgeD * 7.0) * 0.6;
    col = lerp(col, outside, outMask);

    // One lamp: the plate is lit from its own side.
    float2 lq = q - float2(cos(la), sin(la)) * 0.55;
    col *= 1.25 / (0.72 + 0.65 * dot(lq, lq)) * (1.0 + 0.10 * saturate(LevelBeat * AudioAmount));

    col = spLinearToSrgb(spTonemapACES(col * Exposure * 1.5));
    return float4(saturate(spDither(col, input.pos.xy, 1.0 / 255.0)), 1.0);
}
