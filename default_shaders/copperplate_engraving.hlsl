/*{
  "DESCRIPTION": "Redraws footage as an intaglio plate printed on warm paper. One set of engraved lines runs across the picture and bends with the modelling of the subject, swelling in the shadows, tapering through the mid-tones, and breaking into dashes and then bare paper in the lights. A second set crosses it in the darks, with a dot cut into each lozenge between them. Source Wash lays the footage's own colour over the print in thin watercolour, as hand-coloured natural history plates were finished.",
  "INPUTS": [
    { "NAME": "LineCount",   "TYPE": "float", "DEFAULT": 150.0, "MIN": 50.0, "MAX": 320.0, "STEP": 1.0, "LABEL": "Lines per Frame Height" },
    { "NAME": "BaseAngle",   "TYPE": "float", "DEFAULT": 24.0, "MIN": -90.0, "MAX": 90.0, "STEP": 1.0, "LABEL": "Base Angle (deg)" },
    { "NAME": "HatchAngle",  "TYPE": "float", "DEFAULT": 62.0, "MIN": 20.0, "MAX": 90.0, "STEP": 1.0, "LABEL": "Cross-Hatch Angle (deg)" },
    { "NAME": "FormFollow",  "TYPE": "float", "DEFAULT": 1.0, "MIN": 0.0, "MAX": 2.5, "STEP": 0.01, "LABEL": "Follow Form" },
    { "NAME": "FormScale",   "TYPE": "float", "DEFAULT": 0.022, "MIN": 0.008, "MAX": 0.05, "STEP": 0.001, "LABEL": "Form Scale" },
    { "NAME": "InkDepth",    "TYPE": "float", "DEFAULT": 0.94, "MIN": 0.4, "MAX": 1.8, "STEP": 0.01, "LABEL": "Ink Depth" },
    { "NAME": "ToneCurve",   "TYPE": "float", "DEFAULT": 1.35, "MIN": 0.6, "MAX": 2.5, "STEP": 0.01, "LABEL": "Mid-Tone Curve" },
    { "NAME": "CrossHatch",  "TYPE": "float", "DEFAULT": 0.54, "MIN": 0.0, "MAX": 1.0, "STEP": 0.01, "LABEL": "Cross-Hatch Threshold" },
    { "NAME": "LozengeDot",  "TYPE": "float", "DEFAULT": 1.0, "MIN": 0.0, "MAX": 1.6, "STEP": 0.01, "LABEL": "Lozenge Dot Size" },
    { "NAME": "PaperBreak",  "TYPE": "float", "DEFAULT": 0.2, "MIN": 0.0, "MAX": 0.6, "STEP": 0.01, "LABEL": "Break to Paper" },
    { "NAME": "Contour",     "TYPE": "float", "DEFAULT": 0.8, "MIN": 0.0, "MAX": 2.0, "STEP": 0.01, "LABEL": "Contour Strength" },
    { "NAME": "HandWobble",  "TYPE": "float", "DEFAULT": 0.5, "MIN": 0.0, "MAX": 3.0, "STEP": 0.01, "LABEL": "Hand Wobble" },
    { "NAME": "SourceWash",  "TYPE": "float", "DEFAULT": 0.7, "MIN": 0.0, "MAX": 1.0, "STEP": 0.01, "LABEL": "Source Wash" },
    { "NAME": "PaperGrain",  "TYPE": "float", "DEFAULT": 0.5, "MIN": 0.0, "MAX": 2.0, "STEP": 0.01, "LABEL": "Paper Grain" },
    { "NAME": "PlateMargin", "TYPE": "float", "DEFAULT": 0.045, "MIN": 0.0, "MAX": 0.15, "STEP": 0.001, "LABEL": "Plate Margin" },
    { "NAME": "InkColour",   "TYPE": "color", "DEFAULT": [0.13, 0.09, 0.075, 1.0], "LABEL": "Ink" },
    { "NAME": "PaperColour", "TYPE": "color", "DEFAULT": [0.945, 0.905, 0.815, 1.0], "LABEL": "Paper" },
    { "NAME": "EffectMix",   "TYPE": "float", "DEFAULT": 1.0, "MIN": 0.0, "MAX": 1.0, "STEP": 0.01, "LABEL": "Mix with Footage" }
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

float3 fetchLinear(float2 uv) {
    return spSrgbToLinear(videoTexture.SampleLevel(videoSampler, saturate(uv), 0).rgb);
}

// Modelling is judged on a perceptual scale, so tone and height use root luminance.
float toneOf(float3 lin) {
    return sqrt(max(spLuma(lin), 0.0));
}

// Ink of a line whose ridge sits at integer phase. `cover` is the inked fraction of the
// period, `w` the pixel footprint in periods; under about two pixels per period the line
// dissolves into its own average.
float lineInk(float phase, float cover, float w) {
    float d  = abs(frac(phase + 0.5) - 0.5);
    float hw = 0.5 * cover;
    float aa = max(w * 0.5, 1e-4);
    float crisp = smoothstep(-aa, aa, hw - d) * smoothstep(0.0, aa * 0.8, hw);
    return lerp(crisp, cover, smoothstep(0.38, 0.75, w));
}

// One engraved set: level curves of `phase`. Its gradient changes length wherever the
// form tilts, so the set is re-ruled by octaves: as lines spread, new ones start between
// them from zero width and take over their share of the ink.
float engravedSet(float phase, float freq, float along, float baseFreq,
                  float cover, float px, float breakAt) {
    freq = max(freq, baseFreq * 0.08);
    float lod  = clamp(log2(baseFreq / freq) + 0.35, -1.0, 3.0);
    float oct  = floor(lod);
    float grow = smoothstep(0.45, 1.0, lod - oct);
    float s = exp2(oct);
    float p = phase * s;
    float w = freq * s * px;

    // Highlights: the burin lifts out of the copper, leaving dashes that shorten to dots.
    float duty = breakAt > 1e-3 ? saturate(cover / max(breakAt, 1e-3)) : 1.0;
    float row  = floor(p + 0.5);
    float dashEnd = abs(frac(along + 0.5 * row + 0.37 * spHash12(float2(row, 3.7))) - 0.5);
    float aaDash = max(baseFreq * px * 0.3, 0.02);
    float dash = lerp(smoothstep(-aaDash, aaDash, 0.5 * duty - dashEnd), 1.0,
                      smoothstep(0.7, 1.0, duty));

    float lineCover = max(cover, breakAt * 0.55 * saturate(cover * 30.0));
    float evenInk = lineInk(p, lineCover * lerp(1.0, 0.5, grow), w);
    float oddInk  = lineInk(p + 0.5, lineCover * 0.5 * grow, w);
    return max(evenInk, oddInk) * dash;
}

float4 main(PS_INPUT input) : SV_TARGET {
    float2 res    = max(videoResolution, 1.0);
    float  aspect = res.x / res.y;
    float  px     = 1.0 / res.y;
    float2 toUv   = float2(1.0 / aspect, 1.0);

    // Plate layout, in units of frame height, centred.
    bool   hasPlate  = PlateMargin > 0.002;
    float2 q         = (input.uv - 0.5) / toUv;
    float2 plateHalf = 0.5 / toUv - PlateMargin;
    float2 imgHalf   = plateHalf - PlateMargin * 0.55;
    float  zoom      = max(imgHalf.x * 2.0 / aspect, imgHalf.y * 2.0);
    float2 suv       = q * toUv / zoom + 0.5;

    // Form: Gaussian tone and its gradient from one hexagonal tap set. The gradient is
    // exact for this kernel, so line direction stays smooth between pixels.
    float h = 0.0, wSum = 0.0;
    float2 dh = 0.0;
    float3 wash = 0.0;
    // Each tap is a pair of fetches: lines are placed by height, so noise left in it would
    // make them tremble.
    float2 pair = float2(0.26, 0.11) * FormScale * toUv;
    [unroll] for (int j = -3; j <= 3; ++j) {
        [unroll] for (int i = -3; i <= 3; ++i) {
            if (abs(i + j) <= 3) {
                float2 o = float2(i + 0.5 * j, 0.8660254 * j) * 0.72;
                float g = exp(-0.5 * dot(o, o));
                float2 at = suv + o * FormScale * toUv;
                float3 c = 0.5 * (fetchLinear(at + pair) + fetchLinear(at - pair));
                float t = toneOf(c) * g;
                h += t;
                dh += t * o;
                wash += c * g;
                wSum += g;
            }
        }
    }
    h /= wSum;
    wash /= wSum;
    dh /= wSum * FormScale * zoom;

    // Tone: five taps over two pixels keep sensor noise out of the line widths.
    float2 e0 = 1.1 * px * toUv / zoom * float2(1.0, 0.4);
    float2 e1 = 1.1 * px * toUv / zoom * float2(-0.4, 1.0);
    float tone = toneOf(0.36 * fetchLinear(suv)
               + 0.16 * (fetchLinear(suv + e0) + fetchLinear(suv - e0)
                       + fetchLinear(suv + e1) + fetchLinear(suv - e1)));

    // The dark side of an edge is cut deeper and the light side lifted, which is how an
    // engraver holds a contour without an outline.
    // Differences within sensor noise are dropped, or the line widths would shimmer.
    float edge = tone - h;
    float core = edge * edge / (0.014 * 0.014);
    edge *= core / (core + 1.0);
    tone = h + edge;
    float lit  = saturate(tone + Contour * edge * (edge < 0.0 ? 1.0 : 0.7));
    float dark = 1.0 - smoothstep(0.0, 0.93, lit);
    dark = saturate(pow(max(dark, 1e-5), ToneCurve) * InkDepth);

    // Adding height to a straight ruling makes each line ride over the form as a section
    // across it would; the second set leans the other way and keeps the crossing open.
    float a0 = radians(BaseAngle);
    float a1 = a0 + radians(HatchAngle);
    float2 n0 = float2(-sin(a0), cos(a0));
    float2 n1 = float2(-sin(a1), cos(a1));
    float f1 = LineCount * 0.94;
    float lean = FormFollow * LineCount * FormScale * 3.2;
    float freq0 = length(n0 * LineCount + dh * lean);
    float freq1 = length(n1 * f1 - dh * lean * 0.7);
    float hand = HandWobble * (noiseTexture.SampleLevel(noiseSampler, q * 1.7, 0).r - 0.5);
    float p0 = dot(q, n0) * LineCount + h * lean + hand;
    float p1 = dot(q, n1) * f1 - h * lean * 0.7 + hand * 0.8;

    // Ink is shared out so the paper left bare by both sets equals the tone asked for.
    float crossGate = smoothstep(CrossHatch - 0.12, CrossHatch + 0.12, dark);
    float c0 = min(dark, 0.62);
    float c1 = clamp(1.0 - (1.0 - dark) / (1.0 - c0), crossGate * 0.3, 0.8);
    c0 = max(lerp(c0, min(c0, 1.0 - (1.0 - dark) / (1.0 - c1)), 0.5 * crossGate), 0.0);

    float ink0 = engravedSet(p0, freq0, dot(q, float2(n0.y, -n0.x)) * LineCount * 0.42,
                             LineCount, c0, px, PaperBreak);
    float ink1 = engravedSet(p1, freq1, 0.0, f1, c1 * crossGate, px, 0.0);

    // The dot in each lozenge, present only where both sets are.
    float wDot = max(freq0, freq1) * px;
    float rDot = 0.17 * LozengeDot * crossGate * smoothstep(0.55, 0.85, dark);
    float dots = smoothstep(-wDot, wDot, rDot - length(frac(float2(p0, p1)) - 0.5))
               * saturate(rDot * 12.0) * (1.0 - smoothstep(0.25, 0.5, wDot));
    float ink = 1.0 - (1.0 - ink0) * (1.0 - ink1) * (1.0 - dots);

    // Plate edges: a ruled border, the bevel pressed into the sheet, and the faint film
    // of ink that wiping leaves on the copper.
    float2 dImg2  = imgHalf - abs(q);
    float  dImg   = min(dImg2.x, dImg2.y);
    float  inImg  = hasPlate ? smoothstep(-px, px, dImg) : 1.0;
    float2 dPl    = abs(q) - plateHalf;
    float  dPlate = max(dPl.x, dPl.y);
    float  bevelT = dPlate / max(0.0022, 1.5 * px);
    float2 side   = dPl.x > dPl.y ? float2(sign(q.x), 0.0) : float2(0.0, sign(q.y));
    float  bevel  = hasPlate ? exp(-min(bevelT * bevelT, 40.0)) * dot(side, float2(-0.6, -0.8)) : 0.0;
    float  border = hasPlate ? 1.0 - smoothstep(0.0009, 0.0009 + px, abs(dImg + 0.004)) : 0.0;

    // Paper: slow laid fibre under a tooth several pixels wide. The two tooth readings are
    // turned against each other so the noise tile never lines up with itself.
    float fibre = noiseTexture.SampleLevel(noiseSampler, q * float2(0.9, 1.3) + 0.3, 0).r - 0.5;
    float2 qr = float2(0.80 * q.x - 0.60 * q.y, 0.60 * q.x + 0.80 * q.y);
    float tooth = noiseTexture.SampleLevel(noiseSampler, qr * 11.3, 0).r
                + noiseTexture.SampleLevel(noiseSampler, q.yx * 17.9 + 0.2, 0).r - 1.0;
    tooth *= 1.0 - smoothstep(0.0015, 0.005, px);
    float3 sheet = spSrgbToLinear(PaperColour.rgb) * (1.0 + 0.12 * PaperGrain * (fibre + tooth));
    sheet *= (hasPlate ? lerp(1.0, 0.95, 1.0 - smoothstep(-px, px, dPlate)) : 1.0) * (1.0 + 0.22 * bevel);

    // Watercolour carries hue and leaves value to the ink. Pigment settles in the tooth.
    float peak = max(max(wash.r, wash.g), max(wash.b, 0.02));
    float load = SourceWash * smoothstep(0.0, 0.25, peak) * (1.0 + 0.6 * PaperGrain * tooth);
    float3 pigment = lerp(1.0.xxx, wash / peak, saturate(load * 1.15));
    sheet *= lerp(1.0.xxx, pigment * lerp(1.0, saturate(0.45 + 0.82 * h), SourceWash), inImg);

    float body = max(inImg * ink * lerp(0.9, 1.0, saturate(dark * 1.5)), border * 0.8);
    float3 col = lerp(sheet, spSrgbToLinear(InkColour.rgb), saturate(body));

    col = lerp(fetchLinear(input.uv), col, EffectMix);
    return float4(saturate(spDither(spLinearToSrgb(col), input.pos.xy, 1.0 / 255.0)), 1.0);
}
