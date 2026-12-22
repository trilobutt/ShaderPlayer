/*{
  "SHADER_TYPE": "audio",
  "DESCRIPTION": "A slow advance down an endless hall of vertical ram presses, each taller than a house, with one human figure for scale. Every bay listens to its own band of the spectrum and lifts its ram by that much, and the beat drives all the rams down together. The machines are lit from behind by strip lamps set in the walls, so they read as dark mass with hard coloured edges. In silence the rams run on in a slow travelling wave. Drive stands in for the music when it is keyframed.",
  "INPUTS": [
    { "NAME": "LevelBeat",    "TYPE": "audio", "BAND": "beat", "LABEL": "Beat" },
    { "NAME": "LevelBass",    "TYPE": "audio", "BAND": "bass", "LABEL": "Bass" },
    { "NAME": "LevelRms",     "TYPE": "audio", "BAND": "rms",  "LABEL": "Level" },
    { "NAME": "Drive",        "TYPE": "float", "DEFAULT": 0.0, "MIN": 0.0, "MAX": 1.0, "STEP": 0.01, "LABEL": "Drive" },
    { "NAME": "AudioAmount",  "TYPE": "float", "DEFAULT": 1.0, "MIN": 0.0, "MAX": 4.0, "STEP": 0.01, "LABEL": "Audio Amount" },
    { "NAME": "BeatForce",    "TYPE": "float", "DEFAULT": 0.85, "MIN": 0.0, "MAX": 1.0, "STEP": 0.01, "LABEL": "Beat Force" },
    { "NAME": "IdleSpeed",    "TYPE": "float", "DEFAULT": 0.35, "MIN": 0.0, "MAX": 2.0, "STEP": 0.01, "LABEL": "Idle Ram Speed" },
    { "NAME": "TravelSpeed",  "TYPE": "float", "DEFAULT": 1.4, "MIN": -10.0, "MAX": 10.0, "STEP": 0.1, "LABEL": "Travel Speed (m/s)" },
    { "NAME": "CameraHeight", "TYPE": "float", "DEFAULT": 1.5, "MIN": 0.4, "MAX": 11.0, "STEP": 0.1, "LABEL": "Camera Height (m)" },
    { "NAME": "CameraSide",   "TYPE": "float", "DEFAULT": -0.6, "MIN": -3.5, "MAX": 3.5, "STEP": 0.1, "LABEL": "Camera Offset (m)" },
    { "NAME": "LookUp",       "TYPE": "float", "DEFAULT": 11.0, "MIN": -20.0, "MAX": 50.0, "STEP": 0.5, "LABEL": "Look Up (deg)" },
    { "NAME": "LensAngle",    "TYPE": "float", "DEFAULT": 62.0, "MIN": 25.0, "MAX": 100.0, "STEP": 1.0, "LABEL": "Lens Angle (deg)" },
    { "NAME": "FigureAhead",  "TYPE": "float", "DEFAULT": 21.0, "MIN": 5.0, "MAX": 80.0, "STEP": 0.5, "LABEL": "Figure Distance (m)" },
    { "NAME": "ShowFigure",   "TYPE": "bool", "DEFAULT": true, "LABEL": "Show Figure" },
    { "NAME": "RimColour",    "TYPE": "color", "DEFAULT": [0.04, 0.42, 1.0, 1.0], "LABEL": "Strip Lamp Colour" },
    { "NAME": "BeatColour",   "TYPE": "color", "DEFAULT": [1.0, 0.07, 0.03, 1.0], "LABEL": "Beat Colour" },
    { "NAME": "RimLevel",     "TYPE": "float", "DEFAULT": 1.0, "MIN": 0.0, "MAX": 3.0, "STEP": 0.01, "LABEL": "Strip Lamp Level" },
    { "NAME": "TopLight",     "TYPE": "float", "DEFAULT": 0.5, "MIN": 0.0, "MAX": 2.0, "STEP": 0.01, "LABEL": "Overhead Light" },
    { "NAME": "Haze",         "TYPE": "float", "DEFAULT": 1.0, "MIN": 0.0, "MAX": 3.0, "STEP": 0.01, "LABEL": "Haze" },
    { "NAME": "FloorShine",   "TYPE": "float", "DEFAULT": 0.6, "MIN": 0.0, "MAX": 1.0, "STEP": 0.01, "LABEL": "Floor Reflection" },
    { "NAME": "Samples",      "TYPE": "long", "DEFAULT": 2, "VALUES": [1, 2, 4], "LABELS": ["1 (Fast)", "2", "4 (Smooth)"], "LABEL": "Samples per Pixel" },
    { "NAME": "Exposure",     "TYPE": "float", "DEFAULT": 1.0, "MIN": 0.2, "MAX": 4.0, "STEP": 0.01, "LABEL": "Exposure" }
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

// The hall, in metres. Presses stand in two ranks centred on RANK, one to a bay.
static const float BAY    = 6.4;
static const float RANK   = 6.6;
static const float SLAB0  = 4.7;    // aisle edge of a rank
static const float WALL   = 9.4;
static const float ROOF   = 19.0;
static const float BEAM_Y = 15.6;
static const float FAR    = 170.0;
static const int   STEPS  = 56;
static const float FIGURE_X = 0.1;

static float gBeat;
static float gHeard;
static float gBase;     // bay number of the camera, so bay-local z stays small
static float3 gRim;     // strip lamps at rest
static float3 gHot;     // strip lamps that answer the beat
static float gFlip;

float synthBeat() {
    return exp(-5.0 * frac(time * 2.0));
}

float synthSpectrum(float hz) {
    float kick = 0.30 * synthBeat() * exp(-hz / 150.0);
    float bar = floor(time * 4.0);
    float lead = 180.0 * exp2(4.5 * spHash12(float2(fmod(bar, 16.0), 5.0)));
    float r = log2(max(hz, 20.0) / lead);
    return kick + 0.16 * exp(-min(2.5 * r * r, 40.0)) * exp(-3.0 * frac(time * 4.0));
}

// Height of the crosshead in a bay. Bays run up and down the audible range, so the hall
// reads as a spectrum in perspective; the beat overrides them all.
float ramHeight(float bay, float side) {
    float n = bay + gBase;
    float m = frac(n / 14.0 + (side > 0.0 ? 0.0 : 0.5)) * 2.0;
    float band = m < 1.0 ? m : 2.0 - m;
    float hz = 55.0 * exp2(band * 7.0);
    float s = 0.0;
    [unroll] for (int i = 0; i < 4; ++i) {
        float f = hz * exp2(0.22 * (i - 1.5));
        s = max(s, spectrumTexture.SampleLevel(videoSampler, float2((f / 93.75 + 0.5) / 256.0, 0.5), 0).r * AudioAmount
                 + Drive * synthSpectrum(f));
    }
    float lift = saturate(1.0 - exp(-s * 4.5 * exp2(band * 3.2)));
    float idle = 0.5 + 0.5 * sin(SP_TAU * IdleSpeed * time - n * 0.75 + (side > 0.0 ? 0.0 : 2.1));
    float h = lerp(idle, lift, gHeard);
    return lerp(6.3 + 4.6 * h, 6.0, gBeat * BeatForce);
}

// Colour of the strip lamp on boundary `n` (between bays n and n + 1). Every second one
// turns to the beat colour with the blow, so each press is edged in two colours.
float3 stripColour(float n) {
    float even = step(0.5, abs(frac((n + gBase) * 0.5) * 2.0 - 1.0));
    // Squared shares: the change passes through dark, since a straight mix would go purple.
    float f = even * gFlip;
    return gRim * (1.0 - f) * (1.0 - f) + gHot * f * f;
}

float cyl(float3 p, float r, float y0, float y1, float bevel) {
    float2 d = float2(length(p.xz) - r, abs(p.y - 0.5 * (y0 + y1)) - 0.5 * (y1 - y0)) + bevel;
    return min(max(d.x, d.y), 0.0) + length(max(d, 0.0)) - bevel;
}

float boxD(float3 p, float3 h, float bevel) {
    float3 d = abs(p) - h + bevel;
    return min(max(d.x, max(d.y, d.z)), 0.0) + length(max(d, 0.0)) - bevel;
}

// One press, bay-local, x measured from the middle of its rank. y: distance, x: material
// (0 painted casting, 1 polished ram, 2 crosshead). Every part is an exact or underestimated
// distance, so the march takes full steps.
float2 press(float3 p, float head) {
    float rad = length(p.xz);
    float body = cyl(p, 1.5, 0.0, 4.4, 0.05);
    body = min(body, cyl(p, 1.76, 0.0, 0.7, 0.05));
    body = min(body, cyl(p, 1.60, 2.2, 2.45, 0.04));
    body = min(body, cyl(p, 1.76, 4.35, 4.72, 0.05));
    body = min(body, cyl(p, 1.22, 12.3, 19.5, 0.05));
    body = min(body, cyl(p, 1.46, 12.1, 12.45, 0.05));
    // Fourteen bolts round the top flange.
    float seg = SP_TAU / 14.0;
    float an = atan2(p.z, p.x + 1e-5);
    an -= seg * floor(an / seg + 0.5);
    float3 q = float3(rad * cos(an) - 1.6, p.y, rad * sin(an));
    body = min(body, cyl(q, 0.085, 4.7, 4.9, 0.02));
    // Guide columns and the ribs that tie them to the casting.
    float3 g = float3(p.x, p.y - 9.0, abs(p.z) - 2.12);
    body = min(body, boxD(g, float3(0.24, 11.0, 0.15), 0.03));
    body = min(body, boxD(float3(p.x, p.y - 3.4, abs(p.z) - 1.75), float3(0.14, 0.22, 0.4), 0.02));

    float ram = cyl(p, 0.56, 4.0, head, 0.02);
    ram = min(ram, cyl(p, 0.40, head, 12.6, 0.02));

    float3 c = float3(p.x, p.y - head, p.z);
    float cross0 = boxD(c, float3(1.28, 0.62, 1.95), 0.09);
    cross0 = min(cross0, boxD(float3(c.x, c.y, abs(c.z) - 2.0), float3(0.46, 0.95, 0.30), 0.05));
    cross0 = min(cross0, cyl(c, 0.92, -0.95, -0.55, 0.04));
    cross0 = min(cross0, cyl(c, 0.80, 0.55, 0.92, 0.04));
    // A panel let into the face towards the aisle.
    float cut = boxD(float3(abs(c.x) - 1.28, c.y, c.z), float3(0.07, 0.36, 1.35), 0.02);
    cross0 = max(cross0, -cut);

    float2 res = float2(0.0, body);
    if (ram < res.y) res = float2(1.0, ram);
    if (cross0 < res.y) res = float2(2.0, cross0);
    return res;
}

struct Hit { float t; float mat; float3 local; float head; float bay; };

// Marches the one rank this ray can reach. The rank is a slab, so the ray starts at its
// near face; bays differ only in ram height and leave a clear metre at each boundary, so a
// step may cross a boundary by that much and no more.
Hit march(float3 ro, float3 rd, float px, int maxSteps, float tMax) {
    Hit h;
    h.t = -1.0; h.mat = 0.0; h.local = 0.0; h.head = 8.0; h.bay = 0.0;
    float side = rd.x < 0.0 ? -1.0 : 1.0;
    float ax = max(abs(rd.x), 1e-4);
    float t = max((SLAB0 - side * ro.x) / ax, 0.0);
    float tEnd = min((RANK + 1.85 - side * ro.x) / ax, tMax);
    if (rd.y < 0.0) tEnd = min(tEnd, -ro.y / rd.y);
    if (rd.y > 0.0) tEnd = min(tEnd, (ROOF - ro.y) / rd.y);
    float cur = -1e6, head = 8.0;
    [loop] for (int i = 0; i < maxSteps; ++i) {
        if (t > tEnd) break;
        float3 p = ro + rd * t;
        float bay = floor(p.z / BAY + 0.5);
        if (bay != cur) { cur = bay; head = ramHeight(bay, side); }
        float zl = p.z - bay * BAY;
        float3 l = float3(side * p.x - RANK, p.y, zl);
        float2 d = press(l, head);
        if (d.y < px * t * 0.7 + 0.0008) {
            h.t = t; h.mat = d.x; h.local = l; h.head = head; h.bay = bay;
            break;
        }
        t += min(d.y, 0.5 * BAY - abs(zl) + 0.95);
    }
    return h;
}

float3 pressNormal(float3 p, float head, float e) {
    const float2 k = float2(1.0, -1.0);
    return normalize(k.xyy * press(p + k.xyy * e, head).y + k.yyx * press(p + k.yyx * e, head).y
                   + k.yxy * press(p + k.yxy * e, head).y + k.xxx * press(p + k.xxx * e, head).y);
}

// Light from one wall strip, an upright line lamp at (dx, dz) from the surface in plan.
// Returns diffuse and the long highlight a line lamp leaves on a curved face.
float2 stripLight(float3 n, float3 refl, float2 toStrip, float gloss) {
    float d = max(length(toStrip), 0.2);
    float2 l = toStrip / d;
    float dif = saturate(dot(n.xz, l));
    float rl = length(refl.xz);
    float al = saturate(dot(refl.xz, l) / max(rl, 1e-3));
    return float2(dif, pow(al, gloss) * smoothstep(0.1, 0.6, rl)) * 3.2 / (d + 0.6);
}

float3 shadePress(Hit h, float3 rd, float side, float px, float3 topCol) {
    float3 n = pressNormal(h.local, h.head, max(px * h.t, 0.002));
    float3 rdl = float3(side * rd.x, rd.y, rd.z);
    float3 r = reflect(rdl, n);
    float nv = saturate(-dot(n, rdl));
    float fres = pow(1.0 - nv, 5.0);
    bool polished = h.mat > 0.5 && h.mat < 1.5;
    float gloss = polished ? 90.0 : 22.0;
    float2 a = stripLight(n, r, float2(WALL - 0.1 - RANK - h.local.x,  0.5 * BAY - h.local.z), gloss);
    float2 b = stripLight(n, r, float2(WALL - 0.1 - RANK - h.local.x, -0.5 * BAY - h.local.z), gloss);

    float wear = noiseTexture.SampleLevel(noiseSampler, float2(atan2(h.local.z, h.local.x) * 0.35 + h.bay * 0.37, h.local.y * 0.11), 0).r;
    float alb = polished ? 0.04 : (h.mat > 1.5 ? 0.16 : 0.10) * (0.55 + 0.9 * wear);
    float spc = polished ? 1.5 : (0.30 + 1.1 * fres) * (0.55 + 0.9 * wear);
    // Edges under a pixel wide would flash as they pass, so their highlight fades out.
    float foot = px * h.t / 0.06;
    spc /= 1.0 + foot * foot;

    float3 col = stripColour(h.bay) * (alb * a.x * 2.2 + spc * a.y * 1.5)
               + stripColour(h.bay - 1.0) * (alb * b.x * 2.2 + spc * b.y * 1.5);

    // Overhead lamps hang on the centre line; only faces turned up or to the aisle see them.
    float3 tl = float3(-RANK - h.local.x, BEAM_Y - h.local.y, -h.local.z * 0.4);
    float td = length(tl);
    tl /= td;
    float up = saturate(dot(n, tl));
    float hs = pow(saturate(dot(r, tl)), polished ? 60.0 : 18.0);
    float under = saturate(1.0 - 0.75 * smoothstep(0.0, 1.6, h.head - 0.6 - h.local.y) * smoothstep(2.6, 0.2, h.head - 0.6 - h.local.y) * (h.mat > 1.5 ? 0.0 : 1.0));
    col += topCol * (alb * up * 1.6 + spc * hs * 0.8) * 26.0 / (td * td + 8.0) * under;

    // Warning lamp in the crosshead panel, lit by the blow.
    if (h.mat > 1.5 && n.x < -0.8 && abs(h.local.y - h.head) < 0.07 && abs(h.local.z) < 1.1)
        col += spSrgbToLinear(BeatColour.rgb) * (0.35 + 5.0 * gBeat);
    return col;
}

// Fog closes the hall and carries the far lamps: brightest where the ranks converge.
float3 hazeColour(float3 rd) {
    float c = saturate(rd.z);
    float a2 = max(1.0 - c * c, 0.0);
    return gRim * (0.010 + 0.075 * exp(-a2 * 7.0) + 0.30 * exp(-a2 * 60.0) + 1.5 * exp(-a2 * 420.0));
}

// Walls, floor, and roof, as planes. `kind`: 0 far haze, 1 floor.
float3 shell(float3 ro, float3 rd, float px, float3 topCol, out float tHit, out float kind) {
    float side = rd.x < 0.0 ? -1.0 : 1.0;
    float tw = (WALL - side * ro.x) / max(abs(rd.x), 1e-4);
    float tf = rd.y < -1e-4 ? -ro.y / rd.y : 1e6;
    // Roof beams cross the hall at every bay boundary, each with a lamp on its underside.
    float tb = rd.y > 1e-4 ? (BEAM_Y - ro.y) / rd.y : 1e6;
    float tr = rd.y > 1e-4 ? (ROOF - ro.y) / rd.y : 1e6;
    float tNear = min(min(tw, tf), min(tr, FAR));
    float3 col = 0.0;
    tHit = tNear;
    kind = tf <= tNear ? 1.0 : 0.0;

    float zb = ro.z + rd.z * tb;
    float zbc = zb - BAY * floor(zb / BAY) - 0.5 * BAY;       // 0 on a beam
    float dz = zbc < 0.0 ? -0.45 - zbc : BAY - 0.45 - zbc;    // to the next beam's face
    float tFace = tb + dz / max(rd.z, 1e-3);

    if (tb < tNear && abs(zbc) < 0.45) {
        float w = px * tb;
        float lamp = (1.0 - smoothstep(0.10 - w, 0.10 + w * 3.0, abs(zbc)))
                   * (1.0 - smoothstep(1.7, 1.7 + w * 2.0, abs(ro.x + rd.x * tb)));
        col = topCol * lamp * 7.0 + gRim * 0.008;
        tHit = tb;
    } else if (tb < tNear && tFace < tNear && rd.z > 0.0) {
        float y = ro.y + rd.y * tFace - BEAM_Y;
        col = gRim * (0.006 + 0.06 * (1.0 - smoothstep(0.06, 0.06 + px * tFace * 2.0, y)));
        tHit = tFace;
    } else if (tNear >= FAR || kind > 0.5) {
        col = 0.0;
    } else if (tNear == tw) {
        float3 p = ro + rd * tw;
        float w = px * tw / max(abs(rd.x), 0.02);
        float n = floor(p.z / BAY);
        float d = abs(p.z - BAY * n - 0.5 * BAY);
        // A strip narrower than its footprint keeps its total light.
        const float HALF_W = 0.13;
        float wide = max(HALF_W, 0.5 * w);
        float strip = (1.0 - smoothstep(wide - 0.5 * w, wide + 0.5 * w, d)) * HALF_W / wide;
        strip *= smoothstep(0.9, 0.95, p.y) * (1.0 - smoothstep(14.6, 14.7, p.y));
        // Collars break the tube every three metres.
        strip *= smoothstep(0.05, 0.05 + px * tw * 1.5, abs(frac(p.y / 3.0) - 0.5) * 3.0);
        float grime = noiseTexture.SampleLevel(noiseSampler, float2(p.z + fmod(gBase, 64.0) * BAY, p.y) * 0.07, 0).r;
        float3 lampCol = stripColour(n);
        col = lerp(lampCol, max(lampCol.r, max(lampCol.g, lampCol.b)).xxx, 0.45) * strip * 6.0;
        col += lampCol * 0.20 * (0.5 + grime) / (0.25 + d * d * 2.2)
             * smoothstep(-0.5, 2.0, p.y) * (1.0 - smoothstep(13.0, 18.0, p.y));
    } else {
        col = gRim * 0.004;
    }
    return col;
}

// The figure: a walker seen from behind, on a card facing the camera. Returns cover.
float limb(float2 p, float2 a, float2 b, float ra, float rb) {
    float2 pa = p - a, ba = b - a;
    float k = saturate(dot(pa, ba) / dot(ba, ba));
    return length(pa - ba * k) - lerp(ra, rb, k);
}

float figure(float2 p, float w) {
    float stride = sin(time * 4.2);
    float d = length((p - float2(0.0, 1.64)) * float2(1.12, 1.0)) - 0.112;
    d = min(d, limb(p, float2(0.0, 1.55), float2(0.0, 1.40), 0.05, 0.07));
    float2 q = float2(abs(p.x), p.y);
    d = min(d, limb(q, float2(0.13, 1.38), float2(0.07, 1.00), 0.085, 0.09));    // back
    d = min(d, limb(q, float2(0.06, 1.35), float2(0.09, 0.72), 0.12, 0.115));    // coat
    [unroll] for (int i = 0; i < 2; ++i) {
        float s = i == 0 ? 1.0 : -1.0;
        float lift = saturate(s * stride);
        d = min(d, limb(p, float2(s * 0.09, 0.75), float2(s * 0.085, 0.07 + 0.12 * lift), 0.085, 0.052));
        d = min(d, limb(p, float2(s * 0.205, 1.36), float2(s * 0.245, 0.80 + 0.05 * lift), 0.058, 0.042));
    }
    return 1.0 - smoothstep(-0.5 * w, 0.5 * w, d);
}

float3 traceHall(float3 ro, float3 rd, float px, float3 topCol) {
    float side = rd.x < 0.0 ? -1.0 : 1.0;
    float tS, kind;
    float3 col = shell(ro, rd, px, topCol, tS, kind);
    float fog = 0.013 * Haze;
    Hit h = march(ro, rd, px, STEPS, min(tS, FAR));
    float t = tS;
    if (h.t > 0.0) {
        col = shadePress(h, rd, side, px, topCol);
        t = h.t;
    } else if (kind > 0.5) {
        // Wet steel floor: plate seams, pools under the lamps, and one mirrored ray.
        float3 p = ro + rd * tS;
        float2 g = float2(p.x, p.z + fmod(gBase, 64.0) * BAY);
        float w = px * tS;
        float wz = w / max(-rd.y, 0.02);
        float2 cell = abs(frac(g / float2(2.4, 3.2)) - 0.5) * float2(2.4, 3.2);
        float seam = max((1.0 - smoothstep(0.015, 0.015 + w * 1.5, cell.x)) * saturate(0.03 / w),
                         (1.0 - smoothstep(0.015, 0.015 + wz * 1.5, cell.y)) * saturate(0.03 / wz));
        float keep = 1.0 - smoothstep(0.08, 0.5, wz);
        float n1 = noiseTexture.SampleLevel(noiseSampler, g * 0.055, 0).r - 0.5;
        float n2 = noiseTexture.SampleLevel(noiseSampler, g * 0.31 + 0.4, 0).r - 0.5;
        float wet = saturate(0.55 + 2.2 * n1);
        float3 nf = normalize(float3(n2 * 0.05 * keep * (1.3 - wet), 1.0, n1 * 0.03 * keep));
        float3 rr = reflect(rd, nf);
        rr.y = max(rr.y, 0.002);
        float zc = p.z - BAY * floor(p.z / BAY) - 0.5 * BAY;
        float pool = 1.0 / (1.0 + 0.10 * p.x * p.x + 0.12 * zc * zc);
        float3 base = topCol * 0.10 * pool * (0.7 + n1 + 0.6 * n2);
        base += gRim * 0.05 * smoothstep(2.0, 6.0, abs(p.x));
        base *= 1.0 - 0.7 * seam;
        float3 mirror = 0.0;
        float fr = FloorShine * lerp(0.35, 1.0, pow(saturate(1.0 - rr.y), 3.0)) * lerp(0.45, 1.0, wet) * (1.0 - 0.6 * seam);
        if (fr > 0.01) {
            float t2, k2;
            float side2 = rr.x < 0.0 ? -1.0 : 1.0;
            mirror = shell(p, rr, px * 5.0, topCol, t2, k2);
            Hit h2 = march(p, rr, px * 3.0, STEPS / 2, min(t2, FAR));
            if (h2.t > 0.0) { mirror = shadePress(h2, rr, side2, px * 3.0, topCol); t2 = h2.t; }
            mirror = lerp(hazeColour(rr), mirror, exp(-fog * (t2 + tS)) / max(exp(-fog * tS), 1e-3));
        }
        col = base + mirror * fr;
    }
    col = lerp(hazeColour(rd) * saturate(Haze), col, exp(-fog * max(t, 0.0)));

    if (ShowFigure && rd.z > 0.1) {
        float tz = FigureAhead / rd.z;
        if (tz < t + 0.6 || kind > 0.5) {
            float3 p = ro + rd * tz;
            float w = px * tz;
            float cover = figure(p.xy - float2(FIGURE_X, 0.0), w);
            // Its reflection hangs from the same feet.
            float wetCover = figure(float2(p.x - FIGURE_X, -p.y), w * 2.0) * 0.65 * FloorShine * step(p.y, 0.0);
            float3 dark = hazeColour(rd) * (1.0 - exp(-fog * tz)) * 0.25;
            col = lerp(col, dark, max(cover * step(-0.02, p.y), wetCover));
        }
    }
    return col;
}

float4 main(PS_INPUT input) : SV_TARGET {
    float2 res = max(videoResolution, 1.0);
    float aspect = res.x / res.y;

    gHeard = saturate((LevelRms * AudioAmount + Drive * 0.25) * 8.0);
    gBeat = saturate(max(LevelBeat * min(AudioAmount, 1.0), Drive * synthBeat()));
    float bass = LevelBass * AudioAmount + 0.25 * Drive * synthBeat();

    float travel = TravelSpeed * time / BAY;
    gBase = floor(travel);
    // The blow comes up through the floor.
    float jolt = 0.05 * gBeat * BeatForce * sin(time * 71.0);
    float3 ro = float3(CameraSide, CameraHeight + jolt * 0.6, (travel - gBase) * BAY);

    // Horizontal lens angle at 16:9; other shapes keep the vertical framing. Vertical
    // lines stay upright: the view shifts up as a shift lens does, and never tilts.
    float focal = 1.7778 / tan(0.5 * radians(LensAngle));
    float shift = tan(radians(LookUp)) * focal;
    float px = 2.0 / (res.y * focal);

    gFlip = smoothstep(0.12, 0.55, gBeat);
    gRim = spSrgbToLinear(RimColour.rgb) * RimLevel * (1.0 + 1.2 * saturate(bass));
    gHot = spSrgbToLinear(BeatColour.rgb) * RimLevel * (1.0 + 1.5 * gBeat);
    float3 topCol = float3(0.72, 0.88, 1.0) * TopLight;

    float3 col = 0.0;
    int count = clamp(Samples, 1, 4);
    [loop] for (int i = 0; i < count; ++i) {
        // Rotated grid: every sample has a row and a column of its own.
        float2 o = float2((i + 0.5) / count, 0.5);
        if (count == 2) o.y = 1.0 - o.x;
        if (count == 4) o.y = frac(0.375 + 0.5 * i - (i > 1 ? 0.25 : 0.0));
        o -= 0.5;
        float2 uv = input.uv + o / res;
        float2 ndc = float2((uv.x * 2.0 - 1.0) * aspect, 1.0 - uv.y * 2.0);
        float3 rd = normalize(float3(ndc.x, ndc.y + shift, focal));
        float3 c = traceHall(ro, rd, px, topCol);
        // Averaging after a soft shoulder keeps a lamp's edge smooth.
        col += c / (1.0 + spLuma(c));
    }
    col /= count;
    col = col / max(1.0 - spLuma(col), 0.02);

    col = spLinearToSrgb(spTonemapACES(col * Exposure * 1.3));
    return float4(saturate(spDither(col, input.pos.xy, 1.0 / 255.0)), 1.0);
}
