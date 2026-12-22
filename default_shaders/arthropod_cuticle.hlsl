/*{
    "SHADER_TYPE": "generative",
    "DESCRIPTION": "Arthropod exoskeleton as a lit specimen, in four body plans: an articulated limb with its arthrodial membranes, a crab carapace with its grooves, regions, and marginal teeth, a veined insect wing coloured by thin-film interference, and an abdomen of overlapping tergites. The markings are a reaction-diffusion pattern: a random field of the single wavelength that an activator and a faster-spreading inhibitor select, cut at a level set by their rates, so it runs from pigment spots through labyrinths to pale spots. The plans are generalised and depict no particular species.",
    "INPUTS": [
        {"NAME": "pigmentColour",  "LABEL": "Pigment Colour",  "TYPE": "color",  "DEFAULT": [0.62, 0.13, 0.05, 1.0]},
        {"NAME": "activatorDiff",  "LABEL": "Activator Diff",  "TYPE": "float",  "MIN": 0.01, "MAX": 1.0, "STEP": 0.01, "DEFAULT": 0.12},
        {"NAME": "inhibitorDiff",  "LABEL": "Inhibitor Diff",  "TYPE": "float",  "MIN": 0.01, "MAX": 1.0, "STEP": 0.01, "DEFAULT": 0.6},
        {"NAME": "activationRate", "LABEL": "Activation Rate", "TYPE": "float",  "MIN": 0.1,  "MAX": 4.0, "STEP": 0.05, "DEFAULT": 1.8},
        {"NAME": "inhibitionRate", "LABEL": "Inhibition Rate", "TYPE": "float",  "MIN": 0.1,  "MAX": 4.0, "STEP": 0.05, "DEFAULT": 1.4},
        {"NAME": "bodyGeometry",   "LABEL": "Body Geometry",   "TYPE": "long",
         "VALUES": [0,1,2,3], "LABELS": ["Limb (cylinder)","Carapace","Wing","Abdomen"], "DEFAULT": 1},
        {"NAME": "segmentCount",   "LABEL": "Segments, Teeth, or Veins", "TYPE": "long",
         "VALUES": [2,3,4,5,6,8,10,12], "LABELS": ["2","3","4","5","6","8","10","12"], "DEFAULT": 6},
        {"NAME": "microTexture",   "LABEL": "Micro Sculpture", "TYPE": "float",  "MIN": 0.0, "MAX": 1.0, "STEP": 0.01, "DEFAULT": 0.45},
        {"NAME": "iridescence",    "LABEL": "Iridescence",     "TYPE": "float",  "MIN": 0.0, "MAX": 1.0, "STEP": 0.01, "DEFAULT": 0.3},
        {"NAME": "bgColour",       "LABEL": "Unpigmented Cuticle", "TYPE": "color", "DEFAULT": [0.90, 0.72, 0.48, 1.0]},
        {"NAME": "wingCentre",     "LABEL": "Specimen Centre", "TYPE": "point2d","MIN": 0.0, "MAX": 1.0, "DEFAULT": [0.5, 0.5]},
        {"NAME": "wingAngle",      "LABEL": "Specimen Direction", "TYPE": "float", "MIN": 0.0, "MAX": 360.0, "STEP": 1.0, "DEFAULT": 0.0},
        {"NAME": "exposure",       "LABEL": "Exposure",        "TYPE": "float",  "MIN": 0.1, "MAX": 4.0, "STEP": 0.05, "DEFAULT": 1.0},
        {"NAME": "vignetteAmt",    "LABEL": "Vignette",        "TYPE": "float",  "MIN": 0.0, "MAX": 1.0, "STEP": 0.01, "DEFAULT": 0.2},
        {"NAME": "bassIn",         "LABEL": "Bass",            "TYPE": "audio",  "BAND": "bass"},
        {"NAME": "highIn",         "LABEL": "Treble",          "TYPE": "audio",  "BAND": "high"},
        {"NAME": "beatIn",         "LABEL": "Beat",            "TYPE": "audio",  "BAND": "beat"},
        {"NAME": "audioAmount",    "LABEL": "Audio Amount",    "TYPE": "float",  "MIN": 0.0, "MAX": 1.0, "STEP": 0.01, "DEFAULT": 0.6},
        {"NAME": "ZoomAmt",        "LABEL": "Zoom",            "TYPE": "float",  "MIN": 0.3, "MAX": 6.0, "STEP": 0.01, "DEFAULT": 1.0},
        {"NAME": "LightAngle",     "LABEL": "Light Direction", "TYPE": "float",  "MIN": 0.0, "MAX": 360.0, "STEP": 1.0, "DEFAULT": 125.0},
        {"NAME": "GroundColour",   "LABEL": "Ground Colour",   "TYPE": "color",  "DEFAULT": [0.13, 0.16, 0.19, 1.0]},
        {"NAME": "MorphSpeed",     "LABEL": "Pattern Speed",   "TYPE": "float",  "MIN": 0.0, "MAX": 2.0, "STEP": 0.01, "DEFAULT": 0.3},
        {"NAME": "Gloss",          "LABEL": "Gloss",           "TYPE": "float",  "MIN": 0.0, "MAX": 2.0, "STEP": 0.01, "DEFAULT": 0.8},
        {"NAME": "Relief",         "LABEL": "Relief",          "TYPE": "float",  "MIN": 0.0, "MAX": 2.0, "STEP": 0.01, "DEFAULT": 1.0},
        {"NAME": "Drive",          "LABEL": "Drive",           "TYPE": "float",  "MIN": 0.0, "MAX": 1.0, "STEP": 0.01, "DEFAULT": 0.0}
    ]
}*/

// Coordinates: p is centred, square, y down, +-1 over the frame height. The carapace
// lies anterior up; limb, wing, and abdomen run from left (proximal or anterior) to
// right. The three opaque plans are height fields lit from their slope; the wing is a
// transparent sheet and takes its own path.
//
// Pattern: near onset a Turing system amplifies one wavenumber in every direction at
// once, k = sqrt(sqrt(det / (Da Di))), so its pattern is a sum of plane waves of
// that wavelength with random headings and phases, saturated. That sum is evaluated
// directly here. Without a faster inhibitor (Di > Da) there is no instability, and the
// markings blur away.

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

struct Body {
    float sd;       // signed distance to the silhouette, negative inside
    float h;        // height of the surface
    float cav;      // depth in grooves and under overlaps, 0..1
    float tan01;    // sclerotised edge: darker, harder cuticle
    float memb;     // flexible arthrodial membrane
    float along;    // continuous coordinate along the body, for setae
    float hairLen;  // setae length at this point, 0 for none
};

float smaxK(float a, float b, float k) {
    float t = max(k - abs(a - b), 0.0) / k;
    return max(a, b) + t * t * k * 0.25;
}

float segDist(float2 p, float2 a, float2 b) {
    float2 ab = b - a, ap = p - a;
    return length(ap - ab * saturate(dot(ap, ab) / dot(ab, ab)));
}

float blob(float2 p, float2 c, float2 r) {
    float2 d = (p - c) / r;
    return exp(-dot(d, d));
}

float valueNoise(float2 p) {
    float2 i = floor(p), f = p - i;
    f = f * f * (3.0 - 2.0 * f);
    return lerp(lerp(spHash12(i),                   spHash12(i + float2(1.0, 0.0)), f.x),
                lerp(spHash12(i + float2(0.0, 1.0)), spHash12(i + float2(1.0, 1.0)), f.x), f.y);
}

// Granules: low domes of varied size scattered one to a cell.
float granules(float2 p, float density) {
    float2 i = floor(p);
    float  h = 0.0;
    [loop] for (int n = 0; n < 9; ++n) {
        float2 c  = i + float2(float(uint(n) % 3u), float(uint(n) / 3u)) - 1.0;
        float2 r  = spHash22(c);
        float  sz = 0.18 + 0.26 * spHash12(c + 5.5);
        float2 d  = (p - c - 0.2 - 0.6 * r) / sz;
        float  k  = saturate(1.0 - dot(d, d));
        h = max(h, k * k * sz * saturate((density - r.x * r.y) * 8.0));
    }
    return h * 2.0;
}

float turingField(float2 p, float waveK, float t) {
    // A slight bend in the plane keeps the waves from showing as straight fringes.
    p += 0.35 / waveK * float2(sin(p.y * waveK * 0.31 + 1.7), sin(p.x * waveK * 0.27 + 0.4));
    float sum = 0.0;
    [unroll] for (int i = 0; i < 11; ++i) {
        float  a  = (float(i) + 0.35 * spHash12(float2(i, 3.0))) * SP_PI / 11.0;
        float  ph = spHash12(float2(i, 9.0)) * SP_TAU;
        float  w  = (frac(float(i) * 0.618) - 0.5) * 2.0;
        sum += cos(dot(p, float2(cos(a), sin(a))) * waveK * (1.0 + 0.06 * w) + ph + t * w);
    }
    return sum * 0.426;     // sqrt(2 / 11): unit variance
}

// Crab carapace, dorsal, anterior up. The outline is a broad front, a pair of orbits,
// a toothed anterolateral margin, then straight posterolateral and posterior margins.
Body carapace(float2 p, float teeth, float px) {
    Body  b = (Body)0;
    float x = abs(p.x);
    float2 q = float2(x, p.y);

    float2 er = float2(1.20, 0.80);
    float2 e  = q - float2(0.0, 0.05);
    float  k0 = length(e / er);
    float  k1 = length(e / (er * er));
    float  sd = k0 * (k0 - 1.0) / max(k1, 1e-4);
    sd = smaxK(sd, dot(q - float2(1.21, 0.02), float2(0.743, 0.669)) + 0.05 * sin(saturate((p.y - 0.02) / 0.72) * SP_PI), 0.16);
    sd = smaxK(sd, p.y - 0.75 + 0.05 * cos(x * 3.2), 0.10);
    sd = smaxK(sd, -(p.y + 0.665 + 0.022 * cos(x * 23.0) * (1.0 - smoothstep(0.24, 0.32, x))), 0.03);
    sd = smaxK(sd, 0.135 - length((q - float2(0.41, -0.700)) * float2(0.80, 1.0)), 0.03);

    // Marginal teeth lean forward: a short concave anterior edge, a long posterior one.
    float phi  = atan2(e.x / er.x, -e.y / er.y);
    float u    = (phi - 0.52) / 1.06 * teeth;
    float tt   = frac(u);
    float inTe = smoothstep(0.0, 0.05, u) * (1.0 - smoothstep(teeth - 0.05, teeth, u));
    float prof = smoothstep(0.0, 0.16, tt) * pow(max(1.0 - tt, 0.0), 1.2) * inTe;
    float size = 0.13 * min(1.0, 4.5 / teeth) * (0.7 + 0.5 * u / teeth);
    float deep0 = max(0.6 * size - sd, 0.0);
    sd -= size * prof * exp(-max(-sd, 0.0) * 28.0);
    b.sd = sd;

    // The dome follows the outline without its teeth, so they read as thin extensions
    // of the shell and cut no lines into it.
    float deep = max(-sd, 0.0);
    float h = 0.40 * (1.0 - exp(-deep0 * 4.2)) + 0.10 * (1.0 - dot(q * float2(0.75, 1.0), q));

    // Regions of the dorsal surface, each a low swelling over the organ it is named for.
    h += 0.050 * blob(q, float2(0.26, -0.30), float2(0.20, 0.20));   // protogastric
    h += 0.035 * blob(q, float2(0.00, -0.06), float2(0.11, 0.20));   // mesogastric
    h += 0.052 * blob(q, float2(0.00,  0.30), float2(0.16, 0.13));   // cardiac
    h += 0.026 * blob(q, float2(0.00,  0.56), float2(0.17, 0.09));   // intestinal
    h += 0.065 * blob(q, float2(0.68,  0.16), float2(0.32, 0.26));   // branchial
    h += 0.035 * blob(q, float2(0.70, -0.32), float2(0.20, 0.12));   // hepatic

    // Cervical groove, branchiocardiac grooves, and the frontal furrow.
    float g1 = min(segDist(q, float2(1.02, -0.30), float2(0.66, -0.14)),
               min(segDist(q, float2(0.66, -0.14), float2(0.40, 0.06)),
                   segDist(q, float2(0.40, 0.06),  float2(0.17, 0.13))));
    float g2 = min(segDist(q, float2(0.17, 0.13), float2(0.21, 0.33)),
                   segDist(q, float2(0.21, 0.33), float2(0.30, 0.56)));
    float g3 = segDist(q, float2(0.0, -0.66), float2(0.0, -0.42));
    float g4 = segDist(q, float2(0.17, 0.13), float2(0.0, 0.17));
    float gr = exp(-g1 * g1 * 700.0) * 0.8 + exp(-g2 * g2 * 900.0)
             + exp(-g3 * g3 * 1500.0) * 0.6 + exp(-g4 * g4 * 1200.0) * 0.7;
    gr = min(gr, 1.1);
    h -= 0.045 * gr;
    b.cav = gr * 0.75;

    // Beaded rim.
    h += 0.020 * exp(-pow((deep - 0.022) / 0.012, 2.0));
    b.tan01 = exp(-deep * 26.0) * (0.55 + 0.9 * prof);

    float fade = saturate(1.6 - px * 60.0);
    float crest = saturate(0.25 + blob(q, float2(0.62, 0.1), float2(0.5, 0.45))
                           - smoothstep(0.1, 0.7, p.y) * 0.5) * (1.0 - saturate(gr));
    h += microTexture * fade * (0.020 * granules(p * 21.0, 0.10 + 0.5 * crest) * smoothstep(0.02, 0.12, deep)
                              + 0.0060 * granules(p * 62.0 + 9.0, 1.0));
    b.h = h;
    b.along = p.x;
    return b;
}

// A limb: tapering podomeres, each flared at its distal end and socketed on the next
// through a band of pleated membrane. The last is a pointed dactyl.
Body limb(float2 p, float count, float px) {
    Body  b = (Body)0;
    float t  = (p.x + 1.95) / 3.60;
    float yc = p.y - 0.10 * sin(p.x * 1.15 + 0.5) + 0.02;
    // Podomeres shorten toward the tip.
    float tw = pow(saturate(t), 0.88) * count;
    float id = min(floor(tw), count - 1.0);
    float f  = (t < 0.0) ? 0.5 : tw - id;
    float w  = lerp(0.46, 0.17, saturate(t));
    float last = step(count - 1.5, id);

    float joint = 1.0 - smoothstep(0.070, 0.085, f);
    w *= 0.84 + 0.13 * smoothstep(0.06, 0.30, f) + 0.11 * smoothstep(0.72, 0.97, f) * (1.0 - last);
    w *= 1.0 - 0.13 * joint;
    w *= lerp(1.0, sqrt(max(1.0 - f * f * 0.998, 0.0)) * (1.0 - 0.35 * f), last);
    if (t > 1.0) w = 0.0;

    float v = yc / max(w, 1e-3);
    b.sd = max(abs(yc) - w, (t - 1.0) * 3.60);
    float cs = sqrt(max(1.0 - v * v, 0.0));
    float h  = cs * w * 0.95;

    // Carinae: keels running the length of the podomere, each with a row of tubercles.
    float body = 1.0 - joint;
    float keel = exp(-pow((v + 0.38) / 0.05, 2.0)) + exp(-pow((v - 0.30) / 0.05, 2.0));
    float rowW = 0.5 + 0.5 * cos(SP_TAU * f * 11.0);
    h += body * keel * (0.010 + 0.018 * rowW * rowW * microTexture) * smoothstep(0.08, 0.2, f) * (1.0 - smoothstep(0.8, 0.95, f));
    // The distal lip overhangs the joint.
    h += 0.018 * exp(-pow((f - 0.965) / 0.022, 2.0)) * (1.0 - last) * cs;
    // Membrane pleats.
    h += joint * 0.008 * cos(SP_TAU * f / 0.014) * cs * saturate(1.5 - px * 90.0);

    float fade = saturate(1.6 - px * 60.0);
    h += body * microTexture * fade * (0.013 * granules(p * 24.0, 0.45) + 0.0045 * granules(p * 70.0 + 3.0, 1.0));

    b.h     = h;
    b.memb  = joint * step(0.0, t);
    b.cav   = 0.75 * exp(-pow((f - 0.045) / 0.045, 2.0)) * step(0.5, tw)
            + 0.4 * exp(-pow((f - 0.90) / 0.035, 2.0)) * (1.0 - last);
    b.tan01 = body * (0.7 * smoothstep(0.90, 0.99, f) * (1.0 - last) + 0.35 * smoothstep(0.85, 1.0, abs(v)))
            + last * smoothstep(0.35, 0.95, f);
    b.along = p.x;
    b.hairLen = 0.10 * smoothstep(0.55, 0.92, f) * (1.0 - last * smoothstep(0.7, 0.9, f)) * (1.0 - joint);
    return b;
}

// Abdomen, dorsal: tergites that each slide under the one in front. The hind margin of
// a tergite is a free edge that shades the next, and carries a fringe of setae.
Body abdomen(float2 p, float count, float px) {
    Body  b = (Body)0;
    float t = (p.x + 1.90) / 3.45;
    float w = 0.86 * sqrt(max(1.0 - pow(saturate(t), 2.6), 0.0)) * lerp(0.90, 1.0, smoothstep(0.0, 0.35, t));
    float v = p.y / max(w, 1e-3);

    // Hind margins bow backward at the sides.
    float s  = (t - 0.055 * v * v * (1.0 - 0.6 * saturate(t))) * count;
    float id = clamp(floor(s), 0.0, count - 1.0);
    float f  = s - id;
    float last = step(count - 1.5, id);

    // Each tergite steps out at its hind corner, which serrates the outline.
    float wSeg = w * (0.965 + 0.045 * smoothstep(0.2, 1.0, f) * (1.0 - last));
    b.sd = abs(p.y) - wSeg;
    if (t > 1.0) b.sd = max(b.sd, (t - 1.0) * 3.45);
    v = p.y / max(wSeg, 1e-3);

    float cs = sqrt(max(1.0 - v * v, 0.0));
    float h  = cs * wSeg * 0.62;
    h += 0.062 * smoothstep(0.0, 0.9, f) * (1.0 - last * 0.5);                  // imbricate rise
    h -= 0.012 * exp(-pow((f - 0.24) / 0.022, 2.0)) * (1.0 - smoothstep(0.7, 0.8, abs(v)));  // antecosta
    float fold = abs(v) - 0.74;
    h -= 0.020 * exp(-pow(fold / 0.020, 2.0));                                   // lateral carina
    h += 0.014 * exp(-pow((abs(v) - 0.02) / 0.09, 2.0)) * smoothstep(0.1, 0.6, f);

    // Spiracles: one pair a segment, a rimmed slit in the flank.
    float cellW = 3.45 / count;
    float2 sp = float2((f - 0.52) * cellW, abs(p.y) - wSeg * 0.86);
    float  sr = length(sp * float2(1.0, 1.7));
    float spir = (1.0 - last) * step(0.0, t);
    h += spir * 0.012 * exp(-pow((sr - 0.030) / 0.008, 2.0));
    h -= spir * 0.020 * exp(-pow(sr / 0.016, 2.0));

    float fade = saturate(1.6 - px * 60.0);
    // Punctures: pits, one seta to each.
    h -= microTexture * fade * 0.010 * granules(p * 30.0, 0.55) * smoothstep(0.12, 0.3, f);
    h += microTexture * fade * 0.0035 * granules(p * float2(50.0, 90.0) + 3.0, 1.0);

    b.h     = h;
    float under = exp(-max(f, 0.0) * cellW * 26.0) * step(0.5, s);
    b.cav   = saturate(under * 0.95 + 0.35 * exp(-pow(fold / 0.022, 2.0)) + spir * exp(-pow(sr / 0.018, 2.0)));
    b.memb  = step(0.5, s) * (1.0 - smoothstep(0.05, 0.09, f));
    b.tan01 = 0.85 * smoothstep(0.86, 0.985, f) + last * 0.4 * f
            + spir * 0.8 * exp(-pow((sr - 0.030) / 0.012, 2.0));
    b.along = p.y;
    b.hairLen = 0.0;
    return b;
}

Body bodyAt(float2 p, float px) {
    Body b;
    if (bodyGeometry == 0)      b = limb(p, float(segmentCount), px);
    else if (bodyGeometry == 1) b = carapace(p, float(segmentCount), px);
    else                        b = abdomen(p, float(segmentCount), px);
    return b;
}

// Silhouette for the ground shadow. The limb leaves out its joints, whose stepped
// width would print as hard bars in a soft shadow.
float shadowDist(float2 p, float px) {
    float d;
    if (bodyGeometry == 0) {
        float t = saturate((p.x + 1.95) / 3.60);
        d = max(abs(p.y - 0.10 * sin(p.x * 1.15 + 0.5) + 0.02)
                - lerp(0.44, 0.16, t) * sqrt(1.0 - pow(t, 12.0)), p.x - 1.65);
    } else {
        d = bodyAt(p, px).sd;
    }
    return d;
}

// Reflectance of a thin film of chitin (n = 1.56) in air: the two surfaces interfere,
// with a half-wave phase change at the first. thickness in nanometres.
float3 thinFilm(float thickness, float cosI) {
    float  cosT = sqrt(max(1.0 - (1.0 - cosI * cosI) / (1.56 * 1.56), 0.0));
    float3 ph   = SP_TAU * 2.0 * 1.56 * thickness * cosT / float3(640.0, 540.0, 455.0);
    return 0.5 - 0.5 * cos(ph);
}

// Insect wing: base at the left, leading edge up. Veins fan from the base and stand
// alternately on ridges and in valleys, cross-veins tie them into cells, and the
// membrane between is a film thin enough to interfere.
float3 wingColour(float2 p, float px, float bias, float amp, float waveK, float morph,
                  float3 l, float shimmer, float3 ground) {
    float x  = (p.x + 1.55) / 3.10;
    float sx = saturate(x);

    // A nearly straight costa, a full trailing edge, and a rounded apex.
    float root  = smoothstep(-0.02, 0.36, sx);
    float s1    = saturate((sx - 0.70) / 0.30);
    float s3    = sx * sx * sx;
    float lead  = -0.03 - 0.42 * root + 0.30 * (1.0 - sqrt(max(1.0 - s1 * s1, 0.0)))
                - 0.05 * sin(sx * SP_PI);
    float trail = lerp(0.03, -0.15, sx) + 0.66 * smoothstep(0.0, 0.40, sx) * sqrt(max(1.0 - s3, 0.0));
    float y     = p.y;
    // The fan opens from the base and then runs parallel, so the rear veins end on the
    // trailing edge as it curves up to the apex.
    float chord = 0.05 + 0.90 * smoothstep(-0.04, 0.44, sx);
    float v     = (y - lead) / chord;
    // Slope-corrected, since both margins steepen toward the apex.
    float nodus = 0.014 * exp(-pow((sx - 0.52) / 0.015, 2.0));
    float edge  = max(lead + nodus - y, y - trail);
    float sd    = max(edge / max(length(float2(ddx(edge), ddy(edge))) / px, 1.0), (abs(x - 0.5) - 0.5) * 3.10);
    float inside = 1.0 - smoothstep(-px, px, sd);

    // Longitudinal veins crowd toward the leading edge, where the wing carries load.
    float n   = float(segmentCount) + 3.0;
    float vv  = pow(max(v, 0.0), 0.72) * n;
    float k   = floor(vv);
    float fv  = vv - k;
    // Height of one unit of vv at this point, to measure vein widths in p.
    float unitV = chord / (n * 0.72 * pow(max(v, 0.004), -0.28));
    float dv    = min(fv, 1.0 - fv) * unitV;
    float vw    = lerp(0.0105, 0.0035, sx) * lerp(1.5, 0.75, saturate(v * 2.0));
    float vein  = 1.0 - smoothstep(vw - px * 0.7, vw + px * 0.7, dv);
    float ridge = (fmod(k, 2.0) < 0.5) ? 1.0 : -1.0;

    // Intercalary veins fork in where the fan has spread the main ones apart.
    float forkX = 0.42 + 0.2 * spHash12(float2(k, 2.0));
    float dm    = abs(fv - 0.5) * unitV + max(forkX - sx, 0.0) * 1.5;
    float vm    = vw * 0.6;
    float mid   = (1.0 - smoothstep(vm - px * 0.7, vm + px * 0.7, dm)) * step(1.5, k);
    vein = max(vein, mid * 0.9);

    // Cross-veins: each strip between veins is cut at its own jittered spacing.
    float hasFork = step(forkX, sx) * step(1.5, k);
    float strip   = k * 2.0 + hasFork * step(0.5, fv);
    float per     = lerp(0.070, 0.030, saturate(k / n * 1.3)) * (1.0 + 0.5 * spHash12(float2(strip, 7.0)));
    float cx      = x / per + spHash12(float2(strip, 1.0)) * 9.0 + (fv - 0.5) * 0.10 * ridge;
    float ci      = floor(cx);
    float cj      = cx - ci - 0.28 - 0.44 * spHash12(float2(ci, strip));
    float dcx     = abs(cj) * per * 3.10;
    float cw      = vw * 0.55;
    float cross1  = (1.0 - smoothstep(cw - px * 0.7, cw + px * 0.7, dcx)) * smoothstep(0.06, 0.14, sx);
    vein = max(vein, cross1 * 0.9);
    float cell = spHash12(float2(ci + step(0.0, cj), strip + 40.0));

    // The margin is a vein too.
    vein = max(vein, 1.0 - smoothstep(0.008 - px, 0.008 + px, abs(sd + 0.006)));

    // Membrane relief: corrugation between ridge and valley, and a slight pillow in
    // every cell.
    float slopeY = ridge * 0.55 + (fv - 0.5) * 0.5;
    float slopeX = cj * 0.35 + (cell - 0.5) * 0.12;
    float3 nrm   = normalize(float3(-slopeX * Relief, -slopeY * Relief * 0.6, 1.0));
    float3 hv    = normalize(l + float3(0.0, 0.0, 1.0));
    float  ndh   = saturate(dot(nrm, hv));

    // Film thickness falls from the base to the tip and varies a little by cell, so
    // the colours run in broad bands broken along the veins.
    float thick = lerp(620.0, 230.0, smoothstep(0.0, 1.0, sx))
                + 110.0 * (valueNoise(p * 2.3 + 4.0) - 0.5) + 60.0 * (cell - 0.5)
                + 60.0 * (v - 0.5) + 25.0 * sin(time * 0.35 + sx * 5.0);
    float3 film  = thinFilm(thick, saturate(nrm.z * 0.94));
    float  sheen = 0.10 + 1.25 * pow(ndh, 10.0) * (0.75 + shimmer * 2.0);
    float3 refl  = lerp(spLuma(film).xxx * 0.6, film, 0.25 + 0.75 * iridescence) * sheen;

    // Pigment bars and the pterostigma are laid down in the membrane itself.
    float  fld  = turingField(p * float2(1.0, 0.8), waveK, morph);
    float  pig  = smoothstep(-0.22, 0.22, fld * amp + bias - 1.75);
    float  stig = step(0.0, v) * (1.0 - smoothstep(1.0 - px * 20.0, 1.0 + px * 20.0, vv))
                * smoothstep(0.785, 0.79, sx) * (1.0 - smoothstep(0.865, 0.87, sx));
    pig = max(pig * 0.85, stig);

    float3 pigLin = spSrgbToLinear(pigmentColour.rgb);
    float3 cutLin = spSrgbToLinear(bgColour.rgb);
    float3 memb   = ground * 0.75 + refl * 0.62 + cutLin * 0.020;
    memb = lerp(memb, pigLin * (0.10 + 0.30 * ndh) + refl * 0.22, pig * 0.92);

    // Veins are tubes of thick cuticle.
    float3 veinCol = lerp(cutLin * 0.10, pigLin * 0.20, 0.5) * (0.6 + 0.8 * saturate(l.z))
                   + 0.10 * pow(ndh, 24.0) * Gloss;
    float3 col = lerp(memb, veinCol, vein);
    return lerp(ground, col, inside);
}

float4 main(PS_INPUT input) : SV_TARGET {
    float2 uv = input.uv;
    float  ar = videoResolution.x / max(videoResolution.y, 1.0);

    float phase = frac(time * 2.0);
    float kick  = exp(-5.0 * phase) * smoothstep(0.0, 0.05, phase);
    float aBass = saturate(bassIn * audioAmount + Drive * kick * 0.3);
    float aHigh = saturate(highIn * audioAmount + Drive * (0.10 + 0.08 * sin(time * 9.0)));
    float aBeat = saturate(beatIn * audioAmount + Drive * kick * 0.8);

    float2 p = (uv - wingCentre) * 2.0 * float2(ar, 1.0);
    // Framed for 16:9; narrower frames pull back to keep the whole specimen in view.
    p *= max(1.0, 1.62 / ar) / ZoomAmt;
    float ca = cos(radians(wingAngle)), sa = sin(radians(wingAngle));
    p = float2(ca * p.x + sa * p.y, -sa * p.x + ca * p.y);
    float px = max(length(float2(length(ddx(p)), length(ddy(p)))) * 0.7071, 1e-6);

    // The key light swings a few degrees, which is what makes gloss and structural
    // colour read as surface. It is fixed in the frame, so the specimen turns under it.
    float la = radians(LightAngle) + 0.30 * sin(time * 0.4) - radians(wingAngle);
    float3 l = normalize(float3(cos(la), -sin(la), 0.62));

    // Pattern wavelength and level. The rates set how much of the surface the
    // activator wins; bass and beats let the pigment spread, as chromatophores do.
    float waveK = SP_TAU / (0.42 * pow(max(activatorDiff * inhibitorDiff, 1e-6), 0.25));
    float bias  = clamp(1.35 * log2(max(activationRate, 1e-3) / max(inhibitionRate, 1e-3)), -2.2, 2.2)
                + aBass * 1.6 + aBeat * 0.35;
    float ratio = inhibitorDiff / max(activatorDiff, 1e-3);
    float amp   = lerp(0.12, 1.0, smoothstep(0.8, 2.6, ratio));
    float morph = time * MorphSpeed * 0.8;

    // Ground: a sheet falling off from the light.
    float3 gLin   = spSrgbToLinear(GroundColour.rgb);
    float3 ground = gLin * (0.30 + 1.25 * exp(-0.55 * dot(p - l.xy * 0.9, p - l.xy * 0.9)));
    float3 col;

    if (bodyGeometry == 2) {
        // The wing stands clear of the ground, so its shadow is faint and displaced.
        col = wingColour(p, px, bias, amp, waveK, morph, l, aHigh, ground);
    } else {
        Body  b  = bodyAt(p, px);
        float e  = max(px * 1.2, 0.0022);
        float hx = bodyAt(p + float2(e, 0.0), px).h;
        float hy = bodyAt(p + float2(0.0, e), px).h;
        float2 slope = clamp(float2(hx - b.h, hy - b.h) / e, -4.0, 4.0);
        float3 n = normalize(float3(-slope * Relief, 1.0));

        // Contact shadow on the ground, thrown away from the light.
        float sdS = shadowDist(p + l.xy * 0.16, px);
        ground *= 1.0 - 0.80 * (1.0 - smoothstep(-0.12, 0.12, sdS));

        // Markings are laid down symmetrically about the midline, as they are in life;
        // a limb has no midline of its own.
        float2 pp = p;
        if (bodyGeometry == 1) pp = float2(abs(p.x) + 2.0, p.y);
        if (bodyGeometry == 3) pp = float2(p.x * 1.15, abs(p.y) + 2.0);
        float grain = valueNoise(p * 55.0) - 0.5;
        float fld = turingField(pp, waveK, morph) * amp + grain * 0.35 * microTexture;
        float pig = smoothstep(-0.16, 0.16, fld + bias);
        // Pigment thins toward the middle of a large patch, leaving a denser border.
        float dense = 0.62 + 0.38 * exp(-abs(fld + bias) * 1.4);

        float3 pale = spSrgbToLinear(bgColour.rgb);
        float3 pigm = spSrgbToLinear(pigmentColour.rgb);
        float mottle = 0.82 + 0.36 * valueNoise(p * 9.0 + 3.0);
        float3 alb = lerp(pale * mottle, pigm * (0.75 + 0.6 * dense) * mottle, pig * lerp(1.0, 0.75, saturate(b.cav)));
        alb = lerp(alb, alb * float3(0.30, 0.18, 0.12), saturate(b.tan01) * 0.85);
        alb = lerp(alb, lerp(pale, 1.0.xxx, 0.25) * float3(0.95, 0.80, 0.66), b.memb * 0.85);

        float occ = 1.0 - 0.80 * saturate(b.cav);
        float ndl = dot(n, l);
        // Cuticle is translucent: light bleeds past the terminator, reddened.
        float3 diff = saturate(ndl) + float3(0.16, 0.07, 0.04) * saturate(1.0 - abs(ndl) * 1.6);
        float3 rimL = normalize(float3(-l.xy, 0.35));
        float3 lit  = diff * float3(1.0, 0.95, 0.87) * 1.55
                    + saturate(dot(n, rimL)) * float3(0.10, 0.13, 0.17)
                    + (0.5 + 0.5 * n.z) * float3(0.050, 0.060, 0.075);
        col = alb * lit * occ;

        // Waxy epicuticle: a broad sheen and a tight highlight.
        float3 h   = normalize(l + float3(0.0, 0.0, 1.0));
        float  ndh = saturate(dot(n, h));
        float  dry = 1.0 - b.memb * 0.7;
        col += Gloss * dry * occ * (0.07 * pow(ndh, 9.0) + 0.75 * pow(ndh, 90.0)) * float3(1.0, 0.97, 0.92);

        // Structural colour from a stack of films near the surface. It shifts toward
        // the blue as the surface turns away, and shows only where light glances back.
        float  cosI  = saturate(dot(n, h));
        float3 film  = thinFilm(255.0 + 60.0 * (valueNoise(p * 1.7 + 8.0) - 0.5), saturate(n.z));
        float  sheen = pow(cosI, 4.0) * 0.30 + pow(1.0 - n.z, 2.0) * 0.45;
        col += film * film * sheen * iridescence * dry * occ * (0.8 + aHigh * 5.0);

        float cover = 1.0 - smoothstep(-px, px, b.sd);

        // Eyes sit in the orbits on short stalks, in front of the carapace.
        if (bodyGeometry == 1) {
            float2 eq = float2(abs(p.x), p.y) - float2(0.41, -0.705);
            float  sk = segDist(eq, float2(-0.05, 0.13), float2(0.0, 0.02)) - 0.040;
            ground = lerp(ground, pigm * (0.10 + 0.25 * saturate(-sk * 25.0)), 1.0 - smoothstep(-px, px, sk));
            float2 ed = eq / float2(0.082, 0.070);
            float  er = length(ed);
            float3 en = normalize(float3(ed * float2(p.x < 0.0 ? -1.0 : 1.0, 1.0), sqrt(max(1.0 - er * er, 0.02))));
            float  eh = saturate(dot(en, h));
            // Facets, below the resolution of most frames, survive as a soft grain.
            float  fc = granules(eq * 130.0, 1.0) * saturate(1.4 - px * 130.0);
            float3 eye = float3(0.010, 0.011, 0.014) * (1.0 + fc * 2.0)
                       + pow(eh, 60.0) * 0.9 + pow(1.0 - en.z, 3.0) * float3(0.05, 0.07, 0.10);
            float eyeCov = 1.0 - smoothstep(1.0 - px * 14.0, 1.0 + px * 14.0, er);
            ground = lerp(ground, eye, eyeCov);
        }

        // Setae on the distal margins, each a tapering hair leaning along the limb.
        if (b.hairLen > 0.0 && b.sd > 0.0) {
            float hc  = b.along * 62.0 - b.sd * 38.0;
            float hi  = floor(hc);
            float len = b.hairLen * (0.45 + 0.55 * spHash12(float2(hi, p.y > 0.0 ? 1.0 : 2.0)));
            float hw  = 0.16 * saturate(1.0 - b.sd / len);
            float aw  = px * 72.0;
            float hair = (1.0 - smoothstep(hw, hw + aw, abs(hc - hi - 0.5))) * step(b.sd, len) * saturate(hw * 6.0);
            ground = lerp(ground, pale * 0.35 * (0.5 + saturate(ndl)), hair * 0.8);
        }
        col = lerp(ground, col, cover);
    }

    col *= exposure;
    col *= spVignette(uv, vignetteAmt, 0.9);

    col = spLinearToSrgb(spTonemapACES(col));
    col = spDither(col, input.pos.xy, 1.0 / 255.0);

    return float4(saturate(col), 1.0);
}
