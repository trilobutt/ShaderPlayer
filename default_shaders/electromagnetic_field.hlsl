/*{
    "SHADER_TYPE": "generative",
    "DESCRIPTION": "Point charges on a slowly turning ring, with the electric field and the potential solved at every pixel. Display chooses the picture: field lines, traced from each pixel back to the charge that emits them so that every line leaves its charge at an even angle; force vectors; a heat map of field strength; or equipotential contours. Light runs along the field lines from positive to negative.",
    "INPUTS": [
        {"NAME": "chargeCount",   "LABEL": "Charges",       "TYPE": "long",
         "VALUES": [2,3,4,5,6,8], "LABELS": ["2","3","4","5","6","8"], "DEFAULT": 4},
        {"NAME": "chargeSignMode","LABEL": "Signs",         "TYPE": "long",
         "VALUES": [0,1,2,3], "LABELS": ["Alternating","+All","-All","Random"], "DEFAULT": 0},
        {"NAME": "lineCount",     "LABEL": "Field Density", "TYPE": "long",
         "VALUES": [4,8,16,32], "LABELS": ["Low","Medium","High","Very High"], "DEFAULT": 16},
        {"NAME": "integrationStep","LABEL": "Step Size",    "TYPE": "float", "MIN": 0.001,"MAX": 0.02, "STEP": 0.001, "DEFAULT": 0.006},
        {"NAME": "displayMode",   "LABEL": "Display",       "TYPE": "long",
         "VALUES": [0,1,2,3], "LABELS": ["Field Lines","Force Vectors","E Heatmap","Equipotential"], "DEFAULT": 0},
        {"NAME": "colourByMag",   "LABEL": "Colour by Strength", "TYPE": "bool",  "DEFAULT": false},
        {"NAME": "fieldFalloff",  "LABEL": "Falloff Exp",   "TYPE": "float", "MIN": 0.5,  "MAX": 3.0,  "STEP": 0.05, "DEFAULT": 1.0},
        {"NAME": "glowAmount",    "LABEL": "Glow",          "TYPE": "float", "MIN": 0.0,  "MAX": 3.0,  "STEP": 0.01, "DEFAULT": 1.0},
        {"NAME": "FieldColour",   "LABEL": "Field Colour",  "TYPE": "color", "DEFAULT": [0.80,0.90,1.0,1.0]},
        {"NAME": "paletteShift",  "LABEL": "Palette Shift", "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "STEP": 0.01, "DEFAULT": 0.0},
        {"NAME": "exposure",      "LABEL": "Exposure",      "TYPE": "float", "MIN": 0.1,  "MAX": 4.0,  "STEP": 0.05, "DEFAULT": 1.0},
        {"NAME": "vignetteAmt",   "LABEL": "Vignette",      "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "STEP": 0.01, "DEFAULT": 0.3},
        {"NAME": "bassIn",        "LABEL": "Bass",          "TYPE": "audio", "BAND": "bass"},
        {"NAME": "midIn",         "LABEL": "Mid",           "TYPE": "audio", "BAND": "mid"},
        {"NAME": "highIn",        "LABEL": "Treble",        "TYPE": "audio", "BAND": "high"},
        {"NAME": "beatIn",        "LABEL": "Beat",          "TYPE": "audio", "BAND": "beat"},
        {"NAME": "audioAmount",   "LABEL": "Audio Amount",  "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "STEP": 0.01, "DEFAULT": 0.6},
        {"NAME": "SpinSpeed",     "LABEL": "Spin Speed",    "TYPE": "float", "MIN": -1.0, "MAX": 1.0,  "STEP": 0.01, "DEFAULT": 0.12},
        {"NAME": "RingRadius",    "LABEL": "Ring Radius",   "TYPE": "float", "MIN": 0.05, "MAX": 1.0,  "STEP": 0.01, "DEFAULT": 0.52},
        {"NAME": "FlowSpeed",     "LABEL": "Flow Speed",    "TYPE": "float", "MIN": 0.0,  "MAX": 3.0,  "STEP": 0.01, "DEFAULT": 0.6},
        {"NAME": "LineWidth",     "LABEL": "Line Width",    "TYPE": "float", "MIN": 0.3,  "MAX": 6.0,  "STEP": 0.1,  "DEFAULT": 1.5},
        {"NAME": "PositiveColour","LABEL": "Positive Charge","TYPE": "color","DEFAULT": [1.0, 0.36, 0.16, 1.0]},
        {"NAME": "NegativeColour","LABEL": "Negative Charge","TYPE": "color","DEFAULT": [0.22, 0.46, 1.0, 1.0]},
        {"NAME": "Drive",         "LABEL": "Drive",         "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "STEP": 0.01, "DEFAULT": 0.0}
    ]
}*/

// Field lines. A line is labelled by the angle at which it leaves its charge, and that
// label is constant along it, so a pixel finds its own by following the field to the
// charge: upstream to a positive one, or downstream to a negative one where no positive
// charge feeds it. Lines are then even divisions of the label. The trace also
// measures how the lines spread along the way, which gives their spacing at the pixel.
//
// Positions are square and centred, +-1 over the frame height.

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

static const int   kMaxCharges = 8;
static const float kCore       = 0.008;     // radius at which a trace has arrived

// Inferno-like ramp in linear light, rising steadily in luminance.
float3 heatmap(float t) {
    const float3 k0 = float3(0.002, 0.000, 0.008);
    const float3 k1 = float3(0.090, 0.006, 0.190);
    const float3 k2 = float3(0.450, 0.030, 0.170);
    const float3 k3 = float3(0.900, 0.170, 0.020);
    const float3 k4 = float3(1.000, 0.720, 0.200);
    float  s = saturate(t) * 4.0;
    int    i = min(int(s), 3);
    float  f = smoothstep(0.0, 1.0, saturate(s - float(i)));
    float3 a = (i == 0) ? k0 : (i == 1) ? k1 : (i == 2) ? k2 : k3;
    float3 b = (i == 0) ? k1 : (i == 1) ? k2 : (i == 2) ? k3 : k4;
    return lerp(a, b, f);
}

float3 anglePalette(float t) {
    return max(spPalette(t + paletteShift,
                         float3(0.5,  0.45, 0.45),
                         float3(0.5,  0.45, 0.5),
                         float3(1.0,  1.0,  1.0),
                         float3(0.0,  0.2,  0.45)), 0.0);
}

// xy = E, z = V. charge.xy is the position and charge.z the signed strength.
float3 fieldAt(float2 p, float3 charge[kMaxCharges], int count) {
    float3 ev = 0.0;
    [loop] for (int i = 0; i < count; ++i) {
        float2 r  = p - charge[i].xy;
        float  d2 = max(dot(r, r), 1e-5);
        float  v  = charge[i].z * pow(d2, -0.5 * fieldFalloff);
        ev += float3(r * (v / d2), v);
    }
    return ev;
}

struct Line {
    float label;    // launch angle as a turn in 0..1, or -1 for a line with no charge
    float grad;     // turns of label per unit of distance across the line at p
    int   owner;    // the charge it belongs to
    float clear;    // nearest pass to a null, against the distance to the charges
    float divide;   // distance from p to the divide between two bundles
};

// Follows the field from p in the direction given by sgn (-1 upstream, +1 downstream)
// until it reaches a charge of the matching sign.
//
// The step is a smooth function of position, so neighbouring pixels make the same error
// and the lines stay unbroken: a fraction of a soft minimum of the distances, shortened
// beside a null, where the field turns sharply. |E| over its own gradient is about the
// distance to a null, and stays large far out, where the field is weak but smooth.
//
// Two neighbouring lines part at the rate of the divergence of the unit field. Its sum
// along the path gives the spacing at p from the spacing at the charge, so a pixel knows
// its own line width without comparing labels with a neighbour that may belong to
// another charge.
Line traceLine(float2 p, float sgn, float3 charge[kMaxCharges], int count) {
    Line  o;
    o.label = -1.0; o.grad = 0.0; o.owner = -1; o.clear = 1.0; o.divide = 1e3;
    float reach = clamp(integrationStep * 45.0, 0.08, 0.5);
    float n     = fieldFalloff + 2.0;
    float nJac  = sqrt(1.0 + (n - 1.0) * (n - 1.0));
    float part  = 0.0;                       // log of the spread since p
    [loop] for (int s = 0; s < 110; ++s) {
        float2 e1   = 0.0;
        float3 jac  = 0.0;                   // xx, yy, xy
        float  soft = 0.0;
        float  best = 1e9;
        int    who  = 0;
        [loop] for (int i = 0; i < count; ++i) {
            float2 r  = p - charge[i].xy;
            float  d2 = max(dot(r, r), 1e-6);
            float  k  = charge[i].z * pow(d2, -0.5 * n);
            e1   += r * k;
            jac  += k * (float3(1.0, 1.0, 0.0) - n / d2 * float3(r * r, r.x * r.y));
            soft += 1.0 / (d2 * d2);
            if (d2 < best) { best = d2; who = i; }
        }
        if (best < kCore * kCore) {
            if (charge[who].z * sgn < 0.0) {
                float2 r = p - charge[who].xy;
                o.label = atan2(r.y, r.x) / SP_TAU + 0.5;
                o.grad  = exp(part) / (SP_TAU * sqrt(best));
                o.owner = who;
            }
            break;
        }
        // Far enough out that a line which has not turned back never will.
        if (dot(p, p) > 1e7) break;

        float mag   = length(e1);
        float size  = rsqrt(sqrt(soft));
        float dNull = mag * rsqrt(max(dot(jac, jac) + jac.z * jac.z, 1e-34));
        float ratio = dNull / size;
        o.clear = min(o.clear, ratio);
        // Near a null the lines are hyperbolas: one that passes it at dNull started half
        // that, less the spread since p, from the divide. A line may pass several, and
        // the closest divide counts. Beside a charge the ratio is 1 / nJac, and well
        // below that only a null can be near.
        float isNull = 1.0 - smoothstep(0.45, 0.80, ratio * nJac);
        if (isNull > 0.0) o.divide = min(o.divide, 0.5 * dNull * exp(-part) / isNull);
        // Infinity divides bundles too: a line that turns back at a great distance ran
        // beside one that never does.
        float r2 = dot(p, p);
        if (r2 > 6.0) o.divide = min(o.divide, 0.3 * sqrt(r2) * exp(-part));
        float h = size * reach * clamp(ratio * 3.0, 0.012, 1.0);

        // Field and its spread at the middle of the step.
        float2 m  = p + e1 / max(mag, 1e-30) * sgn * h * 0.5;
        float2 e2 = 0.0;
        [loop] for (int a = 0; a < count; ++a) {
            float2 r = m - charge[a].xy;
            e2 += r * (charge[a].z * pow(max(dot(r, r), 1e-6), -0.5 * n));
        }
        float  im = rsqrt(max(dot(e2, e2), 1e-34));
        float2 t  = e2 * im;
        float  dv = 0.0;
        [loop] for (int b = 0; b < count; ++b) {
            float2 r  = m - charge[b].xy;
            float  d2 = max(dot(r, r), 1e-6);
            float  c  = r.x * t.y - r.y * t.x;
            dv += charge[b].z * pow(d2, -0.5 * n) * (1.0 - n * c * c / d2);
        }
        part += sgn * dv * im * h;
        p    += t * sgn * h;
    }
    return o;
}

float4 main(PS_INPUT input) : SV_TARGET {
    float2 uv = input.uv;
    float  ar = videoResolution.x / max(videoResolution.y, 1.0);
    float2 p  = (uv - 0.5) * 2.0 * float2(ar, 1.0);
    float  px = 2.0 / max(videoResolution.y, 1.0);

    float phase = frac(time * 2.0);
    float kick  = exp(-5.0 * phase) * smoothstep(0.0, 0.05, phase);
    float aBass = saturate(bassIn * audioAmount + Drive * kick * 0.3);
    float aMid  = saturate(midIn  * audioAmount + Drive * (0.08 + 0.05 * sin(time * 3.1)));
    float aHigh = saturate(highIn * audioAmount + Drive * (0.08 + 0.06 * sin(time * 9.0)));
    float aBeat = saturate(beatIn * audioAmount + Drive * kick * 0.8);

    // The ring, wider than it is tall so that it fills the frame. Mid sways it rather
    // than speeding it up: a level that scaled elapsed time would throw the whole ring
    // round on every change.
    float  spin   = time * SpinSpeed + aMid * 1.2;
    float  reach  = RingRadius * (1.0 + aBass * 0.5);
    float2 squash = float2(clamp(sqrt(ar), 0.7, 1.6), 1.0);
    int    count  = chargeCount;
    float3 charge[kMaxCharges];
    [unroll] for (int i = 0; i < kMaxCharges; ++i) {
        float2 rnd = spHash22(float2(i, 4.0));
        float  th  = (float(i) + 0.45 * (rnd.x - 0.5)) / float(count) * SP_TAU + spin;
        float  r   = reach * (0.82 + 0.36 * rnd.y);
        float  sgn;
        if      (chargeSignMode == 0) sgn = (i % 2u == 0u) ? 1.0 : -1.0;
        else if (chargeSignMode == 1) sgn = 1.0;
        else if (chargeSignMode == 2) sgn = -1.0;
        else                          sgn = (spHash12(float2(i, 21.0)) > 0.5) ? 1.0 : -1.0;
        charge[i] = float3(float2(cos(th), sin(th)) * r * squash, sgn * (1.0 + aBass * 2.0));
    }

    float3 ev   = fieldAt(p, charge, count);
    float  emag = length(ev.xy);
    float  eang = atan2(ev.y, ev.x) / SP_TAU + 0.5;
    float  v    = ev.z;
    float  vw   = fwidth(v);

    float3 tint = spSrgbToLinear(FieldColour.rgb);
    float3 posC = spSrgbToLinear(PositiveColour.rgb);
    float3 negC = spSrgbToLinear(NegativeColour.rgb);

    // Polarity as a smooth -1..1, for colouring the space between charges.
    float  pol   = clamp(v * 0.45, -3.0, 3.0);
    pol          = pol * rsqrt(1.0 + pol * pol);
    float3 polC  = lerp(negC, posC, 0.5 + 0.5 * pol);
    float  level = log2(1.0 + emag);
    float3 col   = 0.0;

    if (displayMode == 0) {
        // Everything reachable from a positive charge takes its label there; the rest
        // is looked up at the negative charge it runs into.
        Line  ln    = traceLine(p, -1.0, charge, count);
        if (ln.owner < 0) {
            float2 seen = float2(ln.clear, ln.divide);
            ln = traceLine(p, 1.0, charge, count);
            ln.owner += (ln.owner >= 0) ? kMaxCharges : 0;
            // The upstream trace may have been the one to graze the null.
            ln.clear  = min(ln.clear, seen.x);
            ln.divide = min(ln.divide, seen.y);
        }

        float  lines = float(lineCount) * 1.5;
        float  u     = ln.label * lines;
        float  uw    = ln.grad * px * lines;
        // No line crosses a divide, so each bundle dies away before it gets there.
        float  same  = (ln.owner >= 0) ? smoothstep(0.05, 0.22, ln.clear) * smoothstep(2.0, 7.0, ln.divide / px) : 0.0;
        // The glow is wider than the line, so it needs more room.
        float  wide  = smoothstep(2.0, 16.0, ln.divide / px);

        float  dist  = abs(frac(u) - 0.5) / max(uw, 1e-6);        // in pixels
        float  half1 = LineWidth * 0.5 * videoResolution.y / 1080.0;
        float  core  = 1.0 - smoothstep(half1 - 0.5, half1 + 0.8, dist);
        float  halo  = glowAmount * 0.30 / (1.0 + dist * dist * 0.10)
                     * (1.0 - smoothstep(0.2, 0.5, abs(frac(u) - 0.5)));
        // Lines closer than a few pixels merge to their average coverage.
        float  mergeT = smoothstep(0.18, 0.42, uw);
        float  nearQ  = 1e9;
        [loop] for (int m = 0; m < count; ++m) nearQ = min(nearQ, length(p - charge[m].xy));
        same *= 1.0 - mergeT * smoothstep(0.10, 0.16, nearQ);
        core = lerp(core, saturate(2.0 * half1 * uw), mergeT) * same;
        halo = lerp(halo, 0.25 * glowAmount, mergeT) * same * wide;

        // Pulses travel down the potential, evenly spaced on its logarithm, each line
        // with a phase of its own.
        float lineId = floor(u) + float(ln.owner) * 37.0;
        float run    = sign(v) * log2(1.0 + abs(v) * 1.5) * 0.9 + time * FlowSpeed + spHash12(float2(lineId, 2.0));
        float pulse  = pow(0.5 + 0.5 * cos(SP_TAU * run), 10.0);
        pulse *= step(0.001, FlowSpeed);

        float3 lineC = colourByMag ? heatmap(level * 0.30 + 0.25 + paletteShift * 0.5)
                                   : lerp(polC, anglePalette(eang), step(0.001, paletteShift));
        float  fall  = 0.30 + 0.55 * saturate(level * 0.35);
        col += tint * lineC * (core * (1.25 + aHigh * 4.0) + halo * 0.45) * fall * 1.7;
        col += lerp(lineC, 1.0.xxx, 0.55) * tint * pulse * (core * 2.2 + halo * 1.2) * (0.7 + aBeat * 3.0);
        col += polC * 0.085 * level / (3.0 + level);

    } else if (displayMode == 1) {
        // Arrows on a square grid. One pixel in cell units is known from the grid.
        float  cellS = 2.0 / (6.0 + float(lineCount) * 0.75);
        float2 cell  = floor(p / cellS);
        float2 rel   = (p / cellS - cell - 0.5) * 2.0;
        float  rw    = px / cellS * 2.0 * 0.75;
        float3 eg    = fieldAt((cell + 0.5) * cellS, charge, count);
        float  gl    = length(eg.xy);
        float2 dirE  = eg.xy / max(gl, 1e-6);
        float  lvl   = log2(1.0 + gl);
        float  len   = lerp(0.22, 0.88, saturate(lvl * 0.42));
        float2 q     = float2(dot(rel, dirE), dot(rel, float2(-dirE.y, dirE.x)));
        // Tapered shaft and a swept triangular head.
        float  shaftW = lerp(0.02, 0.075, saturate((q.x + len) / (2.0 * len)));
        float  shaft  = max(abs(q.y) - shaftW, max(-q.x - len, q.x - len + 0.30));
        float  head   = max((q.x - len) * 0.42 + abs(q.y) * 0.91, len - 0.44 - q.x + abs(q.y) * -0.25);
        float  sdA    = min(shaft, head);
        float  arrow  = 1.0 - smoothstep(-rw, rw, sdA);
        float  pg     = clamp(eg.z * 0.45, -3.0, 3.0);
        pg            = pg * rsqrt(1.0 + pg * pg);
        float3 arrC   = colourByMag ? heatmap(lvl * 0.30 + 0.25)
                                    : lerp(lerp(negC, posC, 0.5 + 0.5 * pg),
                                           anglePalette(atan2(eg.y, eg.x) / SP_TAU + 0.5), step(0.001, paletteShift));
        // A wave of light crosses the grid down the potential.
        float  sweep  = pow(0.5 + 0.5 * cos(SP_TAU * (sign(eg.z) * log2(1.0 + abs(eg.z)) * 0.7 + time * FlowSpeed)), 4.0);
        col = tint * arrC * arrow * (0.55 + 0.55 * saturate(lvl * 0.4) + sweep * (0.8 + aBeat * 2.0)) * 1.5;
        col += tint * arrC * glowAmount * 0.10 * exp(-max(sdA, 0.0) * 5.0);
        col += polC * 0.030 * level;

    } else if (displayMode == 2) {
        // Field strength on a log scale, with an isoline at every doubling.
        float x    = level * 0.36 * (1.0 + aBass * 0.8);
        float3 hot = colourByMag ? heatmap(x) : lerp(polC * x * 1.2, anglePalette(eang) * x, step(0.001, paletteShift));
        float iso  = log2(max(emag, 1e-4)) * float(lineCount) / 16.0 - time * FlowSpeed * 0.25;
        float isoW = max(fwidth(log2(max(emag, 1e-4))) * float(lineCount) / 16.0, 1e-5);
        float dL   = abs(frac(iso + 0.5) - 0.5) / isoW;
        float ln   = (1.0 - smoothstep(LineWidth * 0.5 - 0.5, LineWidth * 0.5 + 0.8, dL)) * (1.0 - smoothstep(0.12, 0.35, isoW));
        col = tint * (hot + hot * ln * 1.6 + 0.02 * ln);

    } else {
        // Contours at even steps of the compressed potential, which keeps them apart
        // near a charge where the potential itself climbs without limit.
        float  dens = float(lineCount) * 0.25 * (1.0 + aHigh * 0.6);
        float  sv   = v / (1.0 + abs(v) * 0.22);
        float  g    = 1.0 + abs(v) * 0.22;
        float  cw   = max(vw / (g * g) * dens, 1e-5);
        float  cph  = sv * dens + time * FlowSpeed * 0.35;
        float  dC   = abs(frac(cph) - 0.5) / cw;
        float  hw   = LineWidth * 0.5 * videoResolution.y / 1080.0;
        float  thin = 1.0 - smoothstep(0.12, 0.35, cw);
        float  ln   = (1.0 - smoothstep(hw - 0.5, hw + 0.8, dC)) * thin;
        float  hal  = glowAmount * 0.16 / (1.0 + dC * dC * 0.06) * thin;
        // The earthed line, V = 0, is drawn in the field colour alone.
        float  zero = 1.0 - smoothstep(hw, hw + 1.3, abs(v) / max(vw, 1e-6));
        float3 cC   = colourByMag ? heatmap(level * 0.30 + 0.25)
                                  : lerp(polC, anglePalette(sv * 0.12 + 0.5), step(0.001, paletteShift));
        // Terraces: each step of potential is a shade brighter up to its contour.
        float  stepT = lerp(0.5, frac(cph + 0.5), thin);
        col = tint * cC * (ln * 1.6 + hal + (0.05 + 0.10 * stepT) * saturate(0.25 + level * 0.3))
            + tint * zero * 0.5;
    }

    // The charges: a hot bead with an inverse-square halo.
    [loop] for (int c = 0; c < count; ++c) {
        float  d    = length(p - charge[c].xy);
        float3 cc   = charge[c].z > 0.0 ? posC : negC;
        float  bead = 1.0 - smoothstep(0.028 - px, 0.028 + px, d);
        float  sgnA = min(abs(p.y - charge[c].y), charge[c].z > 0.0 ? abs(p.x - charge[c].x) : 1.0);
        float2 dq   = abs(p - charge[c].xy);
        float  mark = (1.0 - smoothstep(0.0028 - px * 0.5, 0.0028 + px * 0.8, sgnA))
                    * (1.0 - smoothstep(0.014 - px, 0.014 + px, max(dq.x, dq.y)));
        float  glow = glowAmount * (0.0032 + aBeat * 0.012) / (d * d + 0.0022);
        col += cc * glow * (1.0 - bead);
        col  = lerp(col, lerp(cc * 1.4, 1.0.xxx, 0.25) * (1.0 + aBeat), bead);
        col  = lerp(col, 0.0.xxx, mark);
    }

    col *= exposure;
    col *= spVignette(uv, vignetteAmt, 0.85);

    // tanh, since ACES would bleach the cores and lose the sign of the charge.
    col = spLinearToSrgb(spTonemapTanh(col));
    col = spDither(col, input.pos.xy, 1.0 / 255.0);

    return float4(saturate(col), 1.0);
}
