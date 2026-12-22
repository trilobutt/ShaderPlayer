/*{
  "SHADER_TYPE": "audio",
  "DESCRIPTION": "A treatment that punches footage on the low end. Bass pushes the frame outward from its centre, fans the colours apart along the same radial lines, and streaks highlight energy away from the middle, so a hard hit reads as light spilling off the picture; beat transients flash toward the chosen colour. With no footage open it plays the same treatment on a loudspeaker of its own, whose cone moves with the bass. Drive supplies a synthetic kick at the chosen tempo for use without audio.",
  "INPUTS": [
    { "NAME": "PulseBass",     "TYPE": "audio", "BAND": "bass",  "LABEL": "Bass" },
    { "NAME": "PulseBeat",     "TYPE": "audio", "BAND": "beat",  "LABEL": "Beat" },
    { "NAME": "PulseStrength", "TYPE": "float", "DEFAULT": 0.06, "MIN": 0.0, "MAX": 0.3,  "STEP": 0.005, "LABEL": "Pulse Strength" },
    { "NAME": "ChromaAmt",     "TYPE": "float", "DEFAULT": 0.018,"MIN": 0.0, "MAX": 0.12, "STEP": 0.001, "LABEL": "Chroma Shift" },
    { "NAME": "BeatFlash",     "TYPE": "float", "DEFAULT": 0.35, "MIN": 0.0, "MAX": 1.0,  "STEP": 0.01, "LABEL": "Beat Flash" },
    { "NAME": "Exposure",      "TYPE": "float", "DEFAULT": 1.0,  "MIN": 0.1, "MAX": 4.0,  "STEP": 0.05, "LABEL": "Exposure" },
    { "NAME": "FlashColor",    "TYPE": "color", "DEFAULT": [1.0, 0.86, 0.68, 1.0],        "LABEL": "Flash Colour" },
    { "NAME": "BloomAmt",      "TYPE": "float", "DEFAULT": 0.8,  "MIN": 0.0, "MAX": 3.0,  "STEP": 0.01, "LABEL": "Bass Bloom" },
    { "NAME": "VignetteAmt",   "TYPE": "float", "DEFAULT": 0.25, "MIN": 0.0, "MAX": 1.0,  "STEP": 0.01, "LABEL": "Vignette" },
    { "NAME": "PulseCentre",   "TYPE": "point2d", "DEFAULT": [0.5, 0.5], "MIN": 0.0, "MAX": 1.0, "LABEL": "Pulse Centre" },
    { "NAME": "BloomKnee",     "TYPE": "float", "DEFAULT": 0.35, "MIN": 0.0, "MAX": 1.0,  "STEP": 0.01, "LABEL": "Bloom Threshold" },
    { "NAME": "Drive",         "TYPE": "float", "DEFAULT": 0.0,  "MIN": 0.0, "MAX": 1.0,  "STEP": 0.01, "LABEL": "Drive" },
    { "NAME": "DriveTempo",    "TYPE": "float", "DEFAULT": 120.0,"MIN": 30.0,"MAX": 240.0,"STEP": 1.0,  "LABEL": "Drive Tempo (BPM)" },
    { "NAME": "ConeTint",      "TYPE": "color", "DEFAULT": [0.93, 0.42, 0.16, 1.0],       "LABEL": "Speaker Colour" },
    { "NAME": "MixAmt",        "TYPE": "float", "DEFAULT": 1.0,  "MIN": 0.0, "MAX": 1.0,  "STEP": 0.01, "LABEL": "Mix" }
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

// The loudspeaker drawn when there is no footage. d is the offset from the centre in
// half-heights, px one pixel in the same units, push the cone's excursion.
// Everything is a function of radius, so its slope gives the lighting directly.
float3 speaker(float2 d, float px, float push) {
    float  rad = length(d);
    float2 dir = d / max(rad, 1e-4);
    const float2 kLight = float2(-0.62, -0.78);

    // The moving parts swell as they come toward the viewer; the frame stays put.
    float inner = rad / (1.0 + push * 0.30 * (1.0 - smoothstep(0.55, 0.80, rad)));

    // Slope of the surface along the radius: dome, cone, half-roll surround, frame.
    float dome     = 1.0 - smoothstep(0.215 - px, 0.215 + px, inner);
    float cone     = (1.0 - smoothstep(0.60 - px, 0.60 + px, inner)) - dome;
    float roll     = (1.0 - smoothstep(0.74 - px, 0.74 + px, rad)) - dome - cone;
    float ringMask = (1.0 - smoothstep(0.86 - px, 0.86 + px, rad)) - dome - cone - roll;
    float baffle   = saturate(1.0 - dome - cone - roll - ringMask);

    float grooveW = SP_TAU * 60.0 * px;
    float groove  = spBandLimitedCos(SP_TAU * 60.0 * inner, grooveW);
    float slope   = dome * (-inner * 3.4)
                  + cone * (0.72 + 0.10 * groove)
                  + roll * cos((rad - 0.60) / 0.14 * SP_PI) * 1.5 * -1.0
                  + ringMask * (smoothstep(0.835, 0.86, rad) * -1.2 + (1.0 - smoothstep(0.74, 0.76, rad)) * 1.2);
    float3 n = normalize(float3(-dir * slope, 1.0));
    float3 l = normalize(float3(kLight, 0.75));
    float3 h = normalize(l + float3(0.0, 0.0, 1.0));
    float  ndl = saturate(dot(n, l));

    // Spun metal: the machining runs round the cone, so the highlight spreads across
    // the grooves into two opposed fans.
    float  tangentH = dot(float3(-dir.y, dir.x, 0.0), h);
    float  fan      = pow(max(1.0 - tangentH * tangentH, 0.0), 26.0);

    float3 metal = spSrgbToLinear(ConeTint.rgb);
    float3 col   = 0.0;
    col += cone * metal * (0.05 + 0.32 * ndl + fan * (0.85 + 0.25 * groove)
                           * lerp(0.35, 1.0, smoothstep(0.2, 0.6, inner)));
    // The cone sinks into shadow at the dome.
    col *= 1.0 - 0.75 * cone * (1.0 - smoothstep(0.215, 0.34, inner));
    col += dome * (metal * (0.06 + 0.45 * ndl) + pow(saturate(dot(n, h)), 90.0) * 2.2
                   + metal * pow(1.0 - n.z, 2.0) * 1.2);
    col += roll * (0.006 + 0.035 * ndl + 0.16 * pow(saturate(dot(n, h)), 24.0));
    col += ringMask * (float3(0.10, 0.105, 0.115) * (0.35 + ndl)
                       + 0.55 * pow(saturate(dot(n, h)), 18.0) * fan);

    // Eight bolts, folded into one sector. The fold is far from any bolt edge.
    float  a   = atan2(d.y, d.x) + SP_PI / 8.0;
    float  sec = SP_TAU / 8.0;
    a = (frac(a / sec) - 0.5) * sec;
    float2 b = float2(cos(a), sin(a)) * rad - float2(0.80, 0.0);
    float  bd = length(b);
    float  bolt = 1.0 - smoothstep(0.021 - px, 0.021 + px, bd);
    col = lerp(col, 0.02 + 0.30 * saturate(0.6 - dot(dir, kLight) * 0.3) * (bd / 0.021), bolt);

    // Pressure rings crossing the cabinet front, on top of the light's falloff.
    float ripW = SP_TAU * 5.0 * px;
    float rip  = spBandLimitedCos(SP_TAU * (rad * 5.0 - time * 0.9), ripW);
    float lit  = exp(-1.3 * length(d - kLight * 0.9));
    float occl = smoothstep(0.86, 1.0, rad) * 0.7 + 0.3;
    col += baffle * float3(0.007, 0.0085, 0.012) * (1.0 + 6.0 * lit) * occl
         * (1.0 + rip * (0.10 + push * 1.6) * exp(-1.6 * max(rad - 0.86, 0.0)));
    return col;
}

float3 sourceAt(float2 uv, bool hasVideo, float2 centre, float px, float push) {
    float3 col;
    if (hasVideo) {
        col = spSrgbToLinear(videoTexture.SampleLevel(videoSampler, saturate(uv), 0).rgb);
    } else {
        float ar = videoResolution.x / max(videoResolution.y, 1.0);
        col = speaker((uv - centre) * 2.0 * float2(ar, 1.0), px * 2.0, push);
    }
    return col;
}

// Identity up to the knee, then a tanh shoulder: footage at rest passes through as it
// was graded, and only what the bloom and flash push up is rolled off.
float3 shoulder(float3 x) {
    const float k = 0.8;
    return min(x, k) + (1.0 - k) * spTonemapTanh(max(x - k, 0.0) / (1.0 - k));
}

float4 main(PS_INPUT input) : SV_TARGET {
    float2 uv = input.uv;

    // With no footage open t0 is unbound and reports a size of 0, or 1 under a runtime
    // that substitutes a dummy texel.
    uint texW, texH;
    videoTexture.GetDimensions(texW, texH);
    bool hasVideo = texW > 1u;

    // Synthetic kick: a fast attack, an exponential tail, and an accent on every
    // fourth hit.
    float beats  = time * DriveTempo / 60.0;
    float phase  = frac(beats);
    float accent = (fmod(floor(beats), 4.0) < 0.5) ? 1.0 : 0.72;
    float kick   = exp(-5.0 * phase) * smoothstep(0.0, 0.04, phase) * accent;
    float bass   = saturate(PulseBass + Drive * kick * 0.38);
    float beat   = saturate(PulseBeat + Drive * kick * 0.9);

    float idle = 0.5 + 0.5 * sin(time * 1.3);
    float push = bass * 2.4 + (hasVideo ? 0.0 : idle * 0.10);

    float2 dir = uv - PulseCentre;
    float  px  = 1.0 / max(videoResolution.y, 1.0);

    // The frame grows on a hit, so the lookup moves toward the centre. Bass sits near
    // 0.25 on music; the gain puts a default hit at about 40 px on a 1080p corner.
    float2 uvWarp = uv - dir * min(bass * PulseStrength * 3.0, 0.9);

    // Colours fan out along the radius, integrated across seven wavelengths.
    float  shift = ChromaAmt * (0.2 + bass * 7.0 + (hasVideo ? 0.0 : idle * 0.2));
    float  jit   = spIGN(input.pos.xy);
    float3 col   = 0.0;
    float3 wsum  = 0.0;
    [loop] for (int c = 0; c < 7; ++c) {
        float  t = (float(c) + jit) / 7.0;
        float3 e = (t - float3(0.85, 0.5, 0.15)) / 0.3;
        float3 w = exp(-e * e);
        col  += sourceAt(uvWarp - dir * shift * (t * 2.0 - 1.0), hasVideo, PulseCentre, px, push) * w;
        wsum += w;
    }
    col /= wsum;

    // Radial light streaks. Highlight energy is gathered along the line back to the
    // centre, so it appears thrown outward. The per-pixel start turns the gaps between
    // taps into grain.
    if (BloomAmt > 0.001) {
        float3 bloom = 0.0;
        float  reach = 0.12 + bass * 0.9;
        float  bw    = 0.0;
        [loop] for (int i = 0; i < 14; ++i) {
            float  s = (float(i) + jit) / 14.0;
            float3 c = sourceAt(uvWarp - dir * s * reach, hasVideo, PulseCentre, px, push);
            float  w = exp(-2.5 * s);
            bloom += max(c - BloomKnee, 0.0) * w;
            bw    += w;
        }
        col += bloom / bw * BloomAmt * (0.25 + bass * 4.0);
    }

    // The flash lights the picture: it lifts what is already bright hardest and leaves
    // a thin veil in the blacks.
    float3 flashLin = spSrgbToLinear(FlashColor.rgb);
    col += flashLin * beat * BeatFlash * (0.04 + 0.9 * saturate(spLuma(col)));

    // The vignette opens on bass, so the frame breathes with the track.
    col *= spVignette(uv, VignetteAmt * saturate(1.0 - bass * 2.0), 0.7);
    col *= Exposure;

    float3 orig = sourceAt(uv, hasVideo, PulseCentre, px, push);
    col = spLinearToSrgb(shoulder(lerp(orig, col, MixAmt)));
    col = spDither(col, input.pos.xy, 1.0 / 255.0);

    return float4(saturate(col), 1.0);
}
