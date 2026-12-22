/*{
    "SHADER_TYPE": "audio",
    "DESCRIPTION": "Ink in an incompressible fluid, stirred by sound. The velocity is the curl of a stream function, so the flow neither piles up nor thins out, and each pixel is traced back through it to find the dye that has arrived there, drawn out into filaments and wound into vortices. Bass drives the large vortices and the slow swell between them, treble the fine shear, and the spectrum lights each strand of dye by its own frequency.",
    "INPUTS": [
        {"NAME": "bassLevel",          "LABEL": "Bass",            "TYPE": "audio", "BAND": "bass"},
        {"NAME": "trebleLevel",        "LABEL": "Treble",          "TYPE": "audio", "BAND": "high"},
        {"NAME": "viscosity",          "LABEL": "Viscosity",       "TYPE": "float", "MIN": 0.1,  "MAX": 2.0, "STEP": 0.01, "DEFAULT": 0.6},
        {"NAME": "dyeDiffusion",       "LABEL": "Dye Diffusion",   "TYPE": "float", "MIN": 0.0,  "MAX": 1.0, "STEP": 0.01, "DEFAULT": 0.25},
        {"NAME": "bassInfluenceScale", "LABEL": "Bass Scale",      "TYPE": "float", "MIN": 0.0,  "MAX": 5.0, "STEP": 0.01, "DEFAULT": 2.0},
        {"NAME": "trebleScale",        "LABEL": "Treble Scale",    "TYPE": "float", "MIN": 0.0,  "MAX": 5.0, "STEP": 0.01, "DEFAULT": 1.5},
        {"NAME": "injectionPoints",    "LABEL": "Vortex Points",   "TYPE": "long",
         "VALUES": [1,2,3,4], "LABELS": ["1","2","3","4"], "DEFAULT": 3},
        {"NAME": "colourByVorticity",  "LABEL": "Colour Vorticity","TYPE": "bool",  "DEFAULT": true},
        {"NAME": "spectrumSpread",     "LABEL": "Spectrum Spread", "TYPE": "float", "MIN": 1.0,  "MAX": 6.0, "STEP": 0.1,  "DEFAULT": 3.0},
        {"NAME": "dyeFill",            "LABEL": "Dye Fill",        "TYPE": "float", "MIN": 0.0,  "MAX": 1.0, "STEP": 0.01, "DEFAULT": 0.55},
        {"NAME": "brightness",         "LABEL": "Dye Density",     "TYPE": "float", "MIN": 0.1,  "MAX": 3.0, "STEP": 0.01, "DEFAULT": 1.2},
        {"NAME": "TrailAmt",           "LABEL": "Flow Trails",     "TYPE": "float", "MIN": 0.0,  "MAX": 2.0, "STEP": 0.01, "DEFAULT": 0.8},
        {"NAME": "PaletteShift",       "LABEL": "Palette Shift",   "TYPE": "float", "MIN": 0.0,  "MAX": 1.0, "STEP": 0.01, "DEFAULT": 0.0},
        {"NAME": "Exposure",           "LABEL": "Exposure",        "TYPE": "float", "MIN": 0.1,  "MAX": 4.0, "STEP": 0.05, "DEFAULT": 1.0},
        {"NAME": "VignetteAmt",        "LABEL": "Vignette",        "TYPE": "float", "MIN": 0.0,  "MAX": 1.0, "STEP": 0.01, "DEFAULT": 0.3},
        {"NAME": "FluidTint",          "LABEL": "Fluid Tint",      "TYPE": "color", "DEFAULT": [1.0,1.0,1.0,1.0]},
        {"NAME": "FlowSpeed",          "LABEL": "Flow Speed",      "TYPE": "float", "MIN": 0.0,  "MAX": 3.0, "STEP": 0.01, "DEFAULT": 1.0},
        {"NAME": "FlowScale",          "LABEL": "Flow Scale",      "TYPE": "float", "MIN": 0.3,  "MAX": 3.0, "STEP": 0.01, "DEFAULT": 1.0},
        {"NAME": "StirAmt",            "LABEL": "Idle Stir",       "TYPE": "float", "MIN": 0.0,  "MAX": 2.0, "STEP": 0.01, "DEFAULT": 0.8},
        {"NAME": "Drive",              "LABEL": "Drive",           "TYPE": "float", "MIN": 0.0,  "MAX": 1.0, "STEP": 0.01, "DEFAULT": 0.0}
    ]
}*/

// With no previous frame to advect, the dye is traced back over a fixed span of time
// through the present flow. One span would freeze the pattern into the flow or jump
// when it restarted, so two traces run half a cycle apart and cross-fade, each resetting
// while its weight is zero.
//
// The trace carries its own derivative, the 2x2 matrix J that maps one pixel onto the
// origin it came from. Where the flow has folded the dye, that pixel covers a long thin
// sliver of it, and the dye is averaged along the sliver. J is exact at every pixel; a
// screen derivative is shared by a block of four and steps along each fold.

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

float gradNoise(float2 p) {
    float2 i = floor(p), f = p - i;
    float2 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
    float2 a = spHash22(i) * 2.0 - 1.0;
    float2 b = spHash22(i + float2(1.0, 0.0)) * 2.0 - 1.0;
    float2 c = spHash22(i + float2(0.0, 1.0)) * 2.0 - 1.0;
    float2 d = spHash22(i + float2(1.0, 1.0)) * 2.0 - 1.0;
    return lerp(lerp(dot(a, f), dot(b, f - float2(1.0, 0.0)), u.x),
                lerp(dot(c, f - float2(0.0, 1.0)), dot(d, f - float2(1.0, 1.0)), u.x), u.y);
}

// Centre (xy) and spin (z) of each driven vortex. They orbit slowly, and neighbours
// turn against each other so the fluid between them is drawn into jets.
float3 vortexAt(int i, float ar) {
    float  fi = float(i);
    float2 c  = float2(-0.52, -0.12);
    if (i == 1) c = float2(0.50, 0.22);
    if (i == 2) c = float2(0.02, -0.62);
    if (i == 3) c = float2(-0.05, 0.66);
    float t = time * 0.13 * FlowSpeed;
    c += 0.13 * float2(sin(t * (1.0 + 0.3 * fi) + fi * 2.1), cos(t * (1.2 - 0.2 * fi) + fi * 1.3));
    c.x *= ar;
    return float3(c, (i == 0 || i == 3) ? 1.0 : -0.9);
}

// Velocity (xy) and vorticity (z), with the velocity gradient (rows du and dv) in G. All
// are exact derivatives of one stream function: a sum of slowly turning waves plus a
// Gaussian-cored vortex at each point.
float3 flowAt(float2 p, float3 vort[4], int count, float coarse, float swirl, float fine,
              out float2x2 G) {
    float3 f = 0.0;
    G = 0.0;
    [unroll] for (int i = 0; i < 5; ++i) {
        float  a  = float(i) * 2.399 + 0.6;
        float2 k  = float2(cos(a), sin(a)) * (1.5 + 0.55 * float(i)) * FlowScale;
        float  ph = dot(k, p) + float(i) * 1.9 + time * FlowSpeed * (0.10 + 0.05 * float(i));
        float  s, c;
        sincos(ph, s, c);
        float  amp = coarse / (1.0 + float(i));
        // u = (dpsi/dy, -dpsi/dx), and curl u = k^2 psi for a wave.
        f.xy += float2(k.y, -k.x) * c * amp;
        G    -= float2x2(k.y * k, -k.x * k) * (s * amp);
        f.z  += dot(k, k) * s * amp;
    }
    [unroll] for (int j = 0; j < 4; ++j) {
        float  a  = float(j) * 2.399 + 0.2;
        float2 k  = float2(cos(a), sin(a)) * (7.0 + 2.6 * float(j)) * FlowScale;
        float  ph = dot(k, p) + float(j) * 4.1 - time * FlowSpeed * (0.5 + 0.23 * float(j));
        float  s, c;
        sincos(ph, s, c);
        float  amp = fine / (7.0 + 2.6 * float(j));
        f.xy += float2(k.y, -k.x) * c * amp;
        G    -= float2x2(k.y * k, -k.x * k) * (s * amp);
        f.z  += dot(k, k) * s * amp * 0.3;
    }
    [loop] for (int v = 0; v < count; ++v) {
        float2 r   = p - vort[v].xy;
        float  r2  = max(dot(r, r), 1e-5);
        const float kCore2 = 0.055;
        float  e   = exp(-r2 / kCore2);
        // Lamb-Oseen: solid rotation inside the core, 1/r outside.
        float  s0  = vort[v].z * swirl * 0.30;
        float  w   = s0 * (1.0 - e) / r2;
        float  dw  = 2.0 * (s0 * e / kCore2 - w) / r2;
        f.xy += float2(-r.y, r.x) * w;
        G    += float2x2(-r.y * r * dw, r.x * r * dw) + float2x2(0.0, -w, w, 0.0);
        f.z  += vort[v].z * swirl * e * 9.0;
    }
    return f;
}

// Dye at an origin q. w is the size of one pixel after the stretch, in q's units.
// Returns density in x and the strand coordinate, which sets its frequency, in y.
float2 dyeAt(float2 q, float w) {
    float d  = 0.0;
    float f  = 1.7, a = 0.60;
    float2 s = q + float2(3.1, 7.7);
    [unroll] for (int i = 0; i < 4; ++i) {
        d += a * gradNoise(s * f) * saturate(1.3 - w * f * 1.6);
        s  = mul(float2x2(0.8, 0.6, -0.6, 0.8), s) + 5.3;
        f *= 2.07; a *= 0.60;
    }
    // Sheets of ink: folds of one noise field, sharp on the crest and soft between.
    float sheet  = d * 5.5 + q.y * 1.1 + 0.4 * q.x;
    float sheetW = w * 9.0;
    float crest  = 0.5 + 0.5 * spBandLimitedCos(sheet * SP_TAU * 0.5, sheetW * SP_TAU * 0.5);
    float body   = smoothstep(-0.28, 0.42, d);
    return float2(body * (0.28 + 0.72 * crest * crest), 0.5 + 0.5 * sin(sheet * 0.9) * saturate(1.4 - w * 3.0));
}

float3 inkPalette(float t) {
    return max(spPalette(t + PaletteShift,
                         float3(0.52, 0.34, 0.44),
                         float3(0.50, 0.34, 0.44),
                         float3(1.00, 1.00, 1.00),
                         float3(0.02, 0.18, 0.52)), 0.0);
}

float4 main(PS_INPUT input) : SV_TARGET {
    float2 uv = input.uv;
    float  ar = videoResolution.x / max(videoResolution.y, 1.0);
    float2 p  = (uv - 0.5) * 2.0 * float2(ar, 1.0);

    float phase = frac(time * 2.0);
    float kick  = exp(-5.0 * phase) * smoothstep(0.0, 0.05, phase);
    float bass  = saturate(bassLevel   + Drive * (0.05 + kick * 0.30));
    float high  = saturate(trebleLevel + Drive * (0.06 + 0.04 * sin(time * 7.0)));

    // Viscosity damps the fine motion first and the large motion last.
    float damp   = 1.0 / (0.55 + 0.75 * viscosity);
    float coarse = damp * (0.16 * StirAmt + bass * bassInfluenceScale * 0.22);
    float swirl  = damp * (0.34 * StirAmt + bass * bassInfluenceScale * 0.42);
    float fine   = damp * damp * (0.05 * StirAmt + high * trebleScale * 0.75);

    float3 vort[4];
    [unroll] for (int n = 0; n < 4; ++n) vort[n] = vortexAt(n, ar);

    const float kSpan = 3.4;        // time covered by one trace, at Flow Speed 1
    float2x2 G0, G1;
    float3 here = flowAt(p, vort, injectionPoints, coarse, swirl, fine, G0);
    float2 dir  = here.xy * rsqrt(max(dot(here.xy, here.xy), 1e-6));
    float  px   = 2.0 / max(videoResolution.y, 1.0);

    float  cyc  = time * FlowSpeed / 9.0;
    float3 acc  = 0.0;
    float  den  = 0.0;
    [loop] for (int layer = 0; layer < 2; ++layer) {
        float  ph  = frac(cyc + 0.5 * float(layer));
        float  wgt = 1.0 - abs(ph * 2.0 - 1.0);
        wgt = wgt * wgt * (3.0 - 2.0 * wgt);
        // Never starts from zero, or the fresh layer would show unstirred dye.
        float  span = kSpan * (0.55 + 0.9 * ph);
        float  h    = span / 26.0;
        const float2x2 I = float2x2(1.0, 0.0, 0.0, 1.0);

        float3 inkSum = 0.0;
        float  subs   = 1.0;
        // One trace serves most pixels. Where it finds a sharp fold the pixel is traced
        // again at four points inside it.
        [loop] for (int n1 = 0; n1 < int(subs); ++n1) {
            float2 off = (n1 == 0) ? 0.0 : (n1 == 1) ? float2(0.125, 0.375) : (n1 == 2) ? float2(-0.375, 0.125)
                       : (n1 == 3) ? float2(0.375, -0.125) : float2(-0.125, -0.375);
            float2 q    = p + off * px;
            float  foot = (n1 == 0) ? px : px * 0.5;
            float2x2 J  = float2x2(foot, 0.0, 0.0, foot);
            // Midpoint steps, two evaluations each, in one loop so the flow is compiled once.
            float2   v1 = 0.0;
            [loop] for (uint s = 0u; s < 52u; ++s) {
                bool   mid = (s & 1u) == 1u;
                float2 vel = flowAt(mid ? q - v1 * h * 0.5 : q, vort, injectionPoints, coarse, swirl, fine, G1).xy;
                if (mid) {
                    q -= vel * h;
                    J  = mul(I - h * mul(G1, I - 0.5 * h * G0), J);
                } else {
                    v1 = vel;
                    G0 = G1;
                }
            }
            q += float2(float(layer) * 7.3 + floor(cyc + 0.5 * float(layer)) * 3.7, 0.0);

            // Long axis of the sliver, from the eigenvector of J J^T.
            float  sxx = dot(J[0], J[0]), syy = dot(J[1], J[1]), sxy = dot(J[0], J[1]);
            float  dif = 0.5 * (sxx - syy);
            float  len = sqrt(0.5 * (sxx + syy) + sqrt(dif * dif + sxy * sxy));
            float  th  = 0.5 * atan2(2.0 * sxy, sxx - syy);
            if (n1 == 0 && len > 0.045) subs = 5.0;
            float2 axis = float2(cos(th), sin(th)) * len * 1.5;
            int    taps = int(clamp(ceil(len * 1.5 / 0.018), 1.0, 16.0));
            float  gap  = len * 1.5 / float(taps);
            // A sliver this long bends inside the pixel and J no longer describes it, so the
            // dye settles to its mean.
            float  w    = gap * 0.5 + dyeDiffusion * 0.10 + 1.1 * max(len - 0.17, 0.0);

            float3 sum = 0.0;
            float  wt  = 0.0;
            [loop] for (int m = 0; m < taps; ++m) {
                float  t   = (float(m) + 0.5) / float(taps) - 0.5;
                float2 qt  = q + axis * t;
                float2 dye = dyeAt(qt, w);

                // Trails: the dye a little further along the same streamline, laid under it.
                float trail = 0.0;
                if (TrailAmt > 0.001) {
                    [loop] for (int k = 1; k <= 3; ++k) {
                        trail += dyeAt(qt - dir * float(k) * 0.035, w * 1.5).x / (1.0 + float(k));
                    }
                    trail *= 0.92;
                }

                // Each strand answers to one frequency.
                float specX = pow(saturate(dye.y), spectrumSpread);
                float specE = spectrumTexture.SampleLevel(videoSampler, float2(specX, 0.5), 0).r
                            + Drive * 0.45 * exp(-specX * 5.0) * (0.35 + kick) * (0.6 + 0.4 * sin(dye.y * 30.0 + time * 5.0));

                float density = dye.x * (0.30 + 1.3 * dyeFill + specE * 2.6) + TrailAmt * trail * 0.38;
                density *= density * 0.9;

                float  pt  = colourByVorticity ? 0.36 + clamp(here.z * 0.085, -0.42, 0.42) + dye.y * 0.16
                                               : dye.y * 0.85 + density * 0.10;
                float3 ink = inkPalette(pt);
                // Where the ink is thickest it lights up toward its own pale tone.
                ink = lerp(ink, 1.0.xxx, 0.22 * saturate(density * 0.8 - 0.4));

                float tw = 1.0 - 1.6 * abs(t);          // tent over a pixel and a half
                sum += ink * density * tw;
                wt  += tw;
            }
            inkSum += sum / wt;
        }
        acc += inkSum / subs * wgt;
        den += wgt;
    }
    float3 col = acc / max(den, 1e-4) * brightness;

    // Bass lights the dye that is turning in each vortex, and little besides.
    float  glow = 0.0;
    float3 tone = 0.0;
    [loop] for (int c = 0; c < injectionPoints; ++c) {
        float2 r = p - vort[c].xy;
        float  g = exp(-dot(r, r) * 7.0);
        glow += g;
        tone += inkPalette(0.36 + 0.36 * vort[c].z) * g;
    }
    float bassGlow = bass * bassInfluenceScale;
    col = col * (1.0 + glow * bassGlow * 1.6) + tone * bassGlow * (0.04 + 0.5 * spLuma(col));

    col += float3(0.0035, 0.0045, 0.011);
    col *= spSrgbToLinear(FluidTint.rgb);
    col *= spVignette(uv, VignetteAmt, 0.8);
    col *= Exposure;

    // tanh: dye and trails add without bound.
    col = spLinearToSrgb(spTonemapTanh(col));
    col = spDither(col, input.pos.xy, 1.0 / 255.0);

    return float4(saturate(col), 1.0);
}
