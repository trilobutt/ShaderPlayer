/*{
  "DESCRIPTION": "Relights footage with two hard coloured lamps and a moving gobo. The key comes from one side through window blinds, turning fan blades, or a window grid, and its shadow bends over the subject as it would over a real face; the counter lamp fills those shadows from the other side in its own colour. Form is estimated from the luminance of the picture, so soft, evenly lit footage takes the new light best. Relight Amount sets how far the original lighting is removed first.",
  "INPUTS": [
    { "NAME": "GoboShape",    "TYPE": "long", "DEFAULT": 0, "VALUES": [0, 1, 2, 3], "LABELS": ["Window Blinds", "Fan Blades", "Window Grid", "None"], "LABEL": "Gobo" },
    { "NAME": "GoboScale",    "TYPE": "float", "DEFAULT": 0.15, "MIN": 0.03, "MAX": 0.6, "STEP": 0.005, "LABEL": "Gobo Scale" },
    { "NAME": "GoboAngle",    "TYPE": "float", "DEFAULT": -9.0, "MIN": -90.0, "MAX": 90.0, "STEP": 1.0, "LABEL": "Gobo Angle (deg)" },
    { "NAME": "GoboOpen",     "TYPE": "float", "DEFAULT": 0.56, "MIN": 0.05, "MAX": 0.95, "STEP": 0.01, "LABEL": "Gobo Opening" },
    { "NAME": "GoboSpeed",    "TYPE": "float", "DEFAULT": 0.25, "MIN": 0.0, "MAX": 2.0, "STEP": 0.01, "LABEL": "Gobo Speed" },
    { "NAME": "GoboSoftness", "TYPE": "float", "DEFAULT": 0.05, "MIN": 0.0, "MAX": 0.5, "STEP": 0.01, "LABEL": "Gobo Softness" },
    { "NAME": "GoboDepth",    "TYPE": "float", "DEFAULT": 0.94, "MIN": 0.0, "MAX": 1.0, "STEP": 0.01, "LABEL": "Gobo Shadow Depth" },
    { "NAME": "GoboWrap",     "TYPE": "float", "DEFAULT": 0.16, "MIN": 0.0, "MAX": 0.5, "STEP": 0.01, "LABEL": "Wrap Over Form" },
    { "NAME": "KeyColour",    "TYPE": "color", "DEFAULT": [1.0, 0.13, 0.05, 1.0], "LABEL": "Key Colour" },
    { "NAME": "KeyLevel",     "TYPE": "float", "DEFAULT": 1.0, "MIN": 0.0, "MAX": 3.0, "STEP": 0.01, "LABEL": "Key Level" },
    { "NAME": "KeyAngle",     "TYPE": "float", "DEFAULT": 150.0, "MIN": 0.0, "MAX": 360.0, "STEP": 1.0, "LABEL": "Key Direction (deg)" },
    { "NAME": "CounterColour","TYPE": "color", "DEFAULT": [0.08, 0.20, 1.0, 1.0], "LABEL": "Counter Colour" },
    { "NAME": "CounterLevel", "TYPE": "float", "DEFAULT": 0.6, "MIN": 0.0, "MAX": 3.0, "STEP": 0.01, "LABEL": "Counter Level" },
    { "NAME": "CounterAngle", "TYPE": "float", "DEFAULT": 335.0, "MIN": 0.0, "MAX": 360.0, "STEP": 1.0, "LABEL": "Counter Direction (deg)" },
    { "NAME": "FormStrength", "TYPE": "float", "DEFAULT": 1.0, "MIN": 0.0, "MAX": 3.0, "STEP": 0.01, "LABEL": "Form Strength" },
    { "NAME": "Relight",      "TYPE": "float", "DEFAULT": 0.55, "MIN": 0.0, "MAX": 1.0, "STEP": 0.01, "LABEL": "Relight Amount" },
    { "NAME": "SkinShine",    "TYPE": "float", "DEFAULT": 0.5, "MIN": 0.0, "MAX": 2.0, "STEP": 0.01, "LABEL": "Specular" },
    { "NAME": "SourceColour", "TYPE": "float", "DEFAULT": 0.25, "MIN": 0.0, "MAX": 1.0, "STEP": 0.01, "LABEL": "Source Colour" },
    { "NAME": "Exposure",     "TYPE": "float", "DEFAULT": 1.0, "MIN": 0.2, "MAX": 4.0, "STEP": 0.01, "LABEL": "Exposure" },
    { "NAME": "EffectMix",    "TYPE": "float", "DEFAULT": 1.0, "MIN": 0.0, "MAX": 1.0, "STEP": 0.01, "LABEL": "Mix with Footage" }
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

float toneOf(float3 lin) {
    return sqrt(max(spLuma(lin), 0.0));
}

float2 rotate2(float2 p, float a) {
    float s = sin(a), c = cos(a);
    return float2(c * p.x - s * p.y, s * p.x + c * p.y);
}

// Transmission of the gobo at p (frame heights). `blur` is the half-width of the
// penumbra and never falls below a pixel.
float gobo(float2 p, float blur) {
    float cycle = SP_TAU * time * GoboSpeed;
    if (GoboShape == 0) {
        // Slats rock on their cords: the gap breathes while the pitch stays fixed. The
        // two cords and the sash cross them and give the pattern its scale.
        float tilt = 0.10 * sin(cycle) + 0.04 * sin(cycle * 2.7 + 1.0);
        float open = clamp(GoboOpen + tilt, 0.03, 0.97);
        float d = abs(frac(p.y / GoboScale) - 0.5) * GoboScale;
        float slats = smoothstep(-blur, blur, 0.5 * open * GoboScale - d);
        float cord = abs(frac(p.x / (GoboScale * 5.2) + 0.31) - 0.5) * GoboScale * 5.2;
        return slats * smoothstep(-blur, blur, cord - GoboScale * 0.035);
    }
    if (GoboShape == 1) {
        // Five swept blades behind a wire guard. Width across a blade grows with radius,
        // so the penumbra is measured along the arc.
        float2 f = p - float2(-0.42, -0.24);
        float rad = length(f);
        float size = GoboScale * 6.6;
        float ang = atan2(f.y, f.x) - cycle * 0.35 + 0.9 * rad / size;
        float d = abs(frac(ang * 5.0 / SP_TAU) - 0.5) * SP_TAU / 5.0 * rad;
        float gap = 0.5 * GoboOpen * SP_TAU / 5.0 * rad;
        float blades = smoothstep(-blur, blur, gap - d);
        blades = max(blades, smoothstep(-blur, blur, rad - size * 0.92));
        float hub = smoothstep(-blur, blur, rad - size * 0.13);
        float housing = smoothstep(-blur, blur, size - rad);
        float wire = abs(frac(rad / size * 5.0) - 0.5) * size / 5.0;
        return blades * hub * housing * lerp(1.0, smoothstep(-blur, blur, wire - size * 0.006), 0.8);
    }
    if (GoboShape == 2) {
        // Panes slide across as if headlights were passing outside.
        float2 cell = float2(GoboScale * 1.6, GoboScale * 2.1);
        float2 c = p + float2(cycle * 0.04, 0.0);
        float2 d = (0.5 - abs(frac(c / cell) - 0.5)) * cell;
        float bar = 0.5 * (1.0 - sqrt(GoboOpen)) * GoboScale * 1.6;
        return smoothstep(-blur, blur, d.x - bar) * smoothstep(-blur, blur, d.y - bar);
    }
    return 1.0;
}

float4 main(PS_INPUT input) : SV_TARGET {
    float2 res    = max(videoResolution, 1.0);
    float  aspect = res.x / res.y;
    float  px     = 1.0 / res.y;
    float2 toUv   = float2(1.0 / aspect, 1.0);
    float2 uv     = input.uv;
    float2 q      = (uv - 0.5) / toUv;

    // Form at two scales from Gaussian kernels: the broad one carries heads and
    // shoulders, the finer one carries noses and eye sockets.
    const float WIDE = 0.034, NARROW = 0.010;
    float hWide = 0.0, hFine = 0.0, wSum = 0.0;
    float2 gWide = 0.0, gFine = 0.0;
    [unroll] for (int j = -2; j <= 2; ++j) {
        [unroll] for (int i = -2; i <= 2; ++i) {
            if (abs(i + j) <= 2) {
                float2 o = float2(i + 0.5 * j, 0.8660254 * j) * 0.95;
                float k = exp(-0.5 * dot(o, o));
                float a = k * toneOf(fetchLinear(uv + o * WIDE * toUv));
                float b = k * toneOf(fetchLinear(uv + o * NARROW * toUv));
                hWide += a;  gWide += a * o;
                hFine += b;  gFine += b * o;
                wSum += k;
            }
        }
    }
    hWide /= wSum; hFine /= wSum;
    gWide /= wSum * WIDE; gFine /= wSum * NARROW;

    // Slopes are compressed so an outline cannot outshine the modelling inside it.
    float2 slope = (gWide * 0.13 + gFine * 0.05) * FormStrength;
    slope /= sqrt(1.0 + 0.35 * dot(slope, slope));
    float3 N = normalize(float3(-slope, 1.0));

    float ka = radians(KeyAngle), ca = radians(CounterAngle);
    float2 kd = float2(cos(ka), -sin(ka)), cd = float2(cos(ca), -sin(ca));
    float3 Lk = normalize(float3(kd, 0.62));
    float3 Lc = normalize(float3(cd, 0.30));

    // The gobo stands between the key and the subject. Raised form meets the beam sooner,
    // so its shadow slides towards the lamp, and the pattern spreads with distance.
    float throwDist = 1.0 + 0.22 * dot(q, -kd);
    float2 g = rotate2(q / max(throwDist, 0.3), radians(GoboAngle));
    g += rotate2(float2(0.35 * kd.x, kd.y - 0.6) * GoboWrap, radians(GoboAngle)) * (hWide * 1.2 + hFine * 0.5);
    float blur = max(GoboSoftness * GoboScale * (0.6 + 0.6 * throwDist), 0.8 * px);
    float beam = lerp(1.0, gobo(g, blur), GoboDepth);

    // Both lamps have a place: each pool is brightest on its own side of the frame.
    float2 kp = q - kd * float2(0.5 * aspect, 0.5) * 0.45;
    float2 cp = q - cd * float2(0.5 * aspect, 0.5) * 0.95;
    float poolK = 1.15 / (1.0 + 1.9 * dot(kp, kp));
    float poolC = 1.0 / (1.0 + 1.5 * dot(cp, cp));

    // Reflectance: dividing by the local mean removes part of the light the footage was
    // shot under and leaves features where they were.
    float3 src  = fetchLinear(uv);
    float  tone = toneOf(src);
    float  flat = tone / (hWide + 0.18) * 0.56;
    float  refl = lerp(tone, flat, Relight * 0.8);
    refl = saturate(refl);
    refl *= refl;
    float  peak = max(max(src.r, src.g), max(src.b, 0.02));
    float3 hue  = lerp(1.0.xxx, src / peak, SourceColour);

    float dk = saturate(dot(N, Lk) * 1.45 - 0.10);
    float dc = saturate(dot(N, Lc) * 1.75 - 0.28);
    float3 V = float3(0.0, 0.0, 1.0);
    float sk = pow(saturate(dot(N, normalize(Lk + V))), 38.0);
    float sc = pow(saturate(dot(N, normalize(Lc + V))), 26.0);
    float wet = SkinShine * smoothstep(0.25, 0.9, tone);

    float3 keyLin = spSrgbToLinear(KeyColour.rgb) * KeyLevel * poolK * beam;
    float3 cntLin = spSrgbToLinear(CounterColour.rgb) * CounterLevel * poolC;
    float3 col = refl * hue * (keyLin * dk * 5.2 + cntLin * (dc * 5.0 + 0.42));
    col += wet * (keyLin * sk * 1.2 + cntLin * sc * 0.8);

    // Over-driven saturated light bleaches towards white as film does, which keeps the
    // hottest skin readable.
    float over = max(max(col.r, col.g), col.b);
    col += 0.10 * max(over - 0.55, 0.0);

    col = spLinearToSrgb(spTonemapACES(col * Exposure));
    float3 dry = videoTexture.SampleLevel(videoSampler, uv, 0).rgb;
    col = spLinearToSrgb(lerp(spSrgbToLinear(dry), spSrgbToLinear(col), EffectMix));
    return float4(saturate(spDither(col, input.pos.xy, 1.0 / 255.0)), 1.0);
}
