/*{
    "SHADER_TYPE": "audio",
    "DESCRIPTION": "The spectrum as a mountain, drawn like a relief map in raking light. Bass stands at the summit and higher frequencies step down through the ridges to the foothills, so a loud low end raises the peak and treble lifts the slopes around it. Contour lines mark equal height, haze fades the far ranges, and ground past the eruption threshold glows and vents a plume. With no sound the mountain swells slowly by itself, and Drive adds a steady beat.",
    "INPUTS": [
        {"NAME": "bassLevel",        "LABEL": "Bass",            "TYPE": "audio",  "BAND": "bass"},
        {"NAME": "highLevel",        "LABEL": "Treble",          "TYPE": "audio",  "BAND": "high"},
        {"NAME": "TerrainTint",      "LABEL": "Terrain Tint",    "TYPE": "color",  "DEFAULT": [0.35,0.42,0.55,1.0]},
        {"NAME": "EruptionColor",    "LABEL": "Eruption Colour", "TYPE": "color",  "DEFAULT": [1.0,0.6,0.2,1.0]},
        {"NAME": "meshResolution",   "LABEL": "Ray Steps",       "TYPE": "long",
         "VALUES": [16,32,48,64], "LABELS": ["16 (fast)","32","48","64 (quality)"], "DEFAULT": 32},
        {"NAME": "heightScale",      "LABEL": "Height Scale",    "TYPE": "float",  "MIN": 0.1, "MAX": 20.0, "DEFAULT": 2.5, "STEP": 0.1},
        {"NAME": "erosionRate",      "LABEL": "Depth Fade",      "TYPE": "float",  "MIN": 0.0, "MAX": 1.0,  "DEFAULT": 0.6, "STEP": 0.01},
        {"NAME": "orbitSpeed",       "LABEL": "Orbit Speed",     "TYPE": "float",  "MIN": 0.0, "MAX": 2.0,  "DEFAULT": 0.3, "STEP": 0.01},
        {"NAME": "lightAzimuth",     "LABEL": "Light Azimuth",   "TYPE": "float",  "MIN": 0.0, "MAX": 360.0,"DEFAULT": 80.0, "STEP": 1.0},
        {"NAME": "eruptionThreshold","LABEL": "Eruption Thresh", "TYPE": "float",  "MIN": 0.3, "MAX": 1.0,  "DEFAULT": 0.75, "STEP": 0.01},
        {"NAME": "showWireframe",    "LABEL": "Wireframe",       "TYPE": "bool",   "DEFAULT": false},
        {"NAME": "BgOpacity",        "LABEL": "Sky Opacity",     "TYPE": "float",  "MIN": 0.0, "MAX": 1.0,  "DEFAULT": 1.0, "STEP": 0.01},
        {"NAME": "GlowAmt",          "LABEL": "Eruption Glow",   "TYPE": "float",  "MIN": 0.0, "MAX": 3.0,  "DEFAULT": 0.8, "STEP": 0.05},
        {"NAME": "Relief",           "LABEL": "Fine Relief",     "TYPE": "float",  "MIN": 0.0, "MAX": 1.0,  "DEFAULT": 0.35, "STEP": 0.01},
        {"NAME": "Exposure",         "LABEL": "Exposure",        "TYPE": "float",  "MIN": 0.1, "MAX": 4.0,  "DEFAULT": 1.0, "STEP": 0.05},
        {"NAME": "VignetteAmt",      "LABEL": "Vignette",        "TYPE": "float",  "MIN": 0.0, "MAX": 1.0,  "DEFAULT": 0.3, "STEP": 0.01},
        {"NAME": "TerrainOpacity",   "LABEL": "Terrain Opacity", "TYPE": "float",  "MIN": 0.0, "MAX": 1.0,  "DEFAULT": 1.0, "STEP": 0.01},
        {"NAME": "LightHeight",      "LABEL": "Light Height",    "TYPE": "float",  "MIN": 2.0, "MAX": 80.0, "DEFAULT": 20.0, "STEP": 1.0},
        {"NAME": "ViewHeight",       "LABEL": "View Height",     "TYPE": "float",  "MIN": 0.0, "MAX": 1.0,  "DEFAULT": 0.22, "STEP": 0.01},
        {"NAME": "ContourAmt",       "LABEL": "Contours",        "TYPE": "float",  "MIN": 0.0, "MAX": 2.0,  "DEFAULT": 1.0, "STEP": 0.05},
        {"NAME": "ContourCount",     "LABEL": "Contour Count",   "TYPE": "float",  "MIN": 4.0, "MAX": 60.0, "DEFAULT": 24.0, "STEP": 1.0},
        {"NAME": "Drive",            "LABEL": "Drive",           "TYPE": "float",  "MIN": 0.0, "MAX": 1.0,  "DEFAULT": 0.0, "STEP": 0.01},
        {"NAME": "SkyColour",        "LABEL": "Sky Colour",      "TYPE": "color",  "DEFAULT": [0.22,0.27,0.38,1.0]}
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

// The compositor multiplies the video blend by the alpha written here. The alphas of the
// terrain and eruption colours scale those elements' opacity, on top of their own controls.

static const int   kBands  = 12;
static const float kRadius = 2.3;       // where the massif has fallen to the plain

static float gBand[12];                 // spectrum level, bass first, 0..1
static float gAmp;                      // summit height before the spectrum moves it

// Gradient noise with its analytic derivative: value in x, slope in yz.
float3 noiseD(float2 p) {
    float2 i = floor(p), f = p - i;
    float2 u  = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
    float2 du = 30.0 * f * f * (f * (f - 2.0) + 1.0);
    float2 ga = spHash22(i) * 2.0 - 1.0;
    float2 gb = spHash22(i + float2(1.0, 0.0)) * 2.0 - 1.0;
    float2 gc = spHash22(i + float2(0.0, 1.0)) * 2.0 - 1.0;
    float2 gd = spHash22(i + 1.0) * 2.0 - 1.0;
    float va = dot(ga, f), vb = dot(gb, f - float2(1.0, 0.0));
    float vc = dot(gc, f - float2(0.0, 1.0)), vd = dot(gd, f - 1.0);
    return float3(va + u.x * (vb - va) + u.y * (vc - va) + u.x * u.y * (va - vb - vc + vd),
                  ga + u.x * (gb - ga) + u.y * (gc - ga) + u.x * u.y * (ga - gb - gc + gd)
                  + du * (u.yx * (va - vb - vc + vd) + float2(vb, vc) - va));
}

// Quadratic B-spline through the band levels: smooth, so the bands leave no terraces.
float bandAt(float u) {
    float x = saturate(u) * float(kBands - 1);
    int   i = int(floor(x + 0.5));
    float f = x - float(i);
    float a = gBand[max(i - 1, 0)], b = gBand[i], c = gBand[min(i + 1, kBands - 1)];
    return 0.5 * a * (0.5 - f) * (0.5 - f) + b * (0.75 - f * f) + 0.5 * c * (0.5 + f) * (0.5 + f);
}

// Ground height, and in y the spectrum level that raised it.
float2 terrain(float2 p, int octaves) {
    float r = length(p);
    // Ridged noise whose finer octaves fade on steep ground, which leaves sharp spurs above
    // smooth valley floors, as running water does.
    float2 q = p * 1.05 + 3.7;
    float2 slope = 0.0;
    float  sum = 0.0, a = 0.5;
    [loop]
    for (int i = 0; i < octaves; i++) {
        float3 n = noiseD(q);
        slope += n.yz * a * 0.95;
        // The crest is rounded slightly: a true crease would alias and throw hairline shadows.
        sum += a * (1.0 - 2.3 * sqrt(n.x * n.x + 0.0012)) / (1.0 + dot(slope, slope));
        q = float2(1.6 * q.x + 1.2 * q.y, -1.2 * q.x + 1.6 * q.y) + 1.9;
        a *= (i < 2) ? 0.48 : lerp(0.22, 0.62, Relief);
    }
    // Frequency steps outward from the summit, pushed about by the ridges.
    float lvl = bandAt(r / kRadius * 0.95 + (0.42 - sum) * 0.30);
    float env = exp(-1.75 * (sqrt(r * r + 0.03) - 0.17)) + 0.16 * exp(-r * r * 0.30);
    float h   = gAmp * (env * (0.30 + 1.05 * lvl) * (0.20 + 1.45 * sum)
              + 0.17 * sum * smoothstep(1.0, 5.0, r));
    return float2(h, lvl);
}

float4 main(PS_INPUT input) : SV_TARGET {
    // --- Spectrum ---
    float kick = exp(-frac(time * 2.0) * 5.0);
    float hat  = exp(-frac(time * 4.0 + 0.5) * 7.0);
    [loop]
    for (int b = 0; b < kBands; b++) {
        float f = (float(b) + 0.5) / float(kBands);
        // 70 Hz to 12 kHz, each octave the same distance downhill.
        float x = 0.003 * exp2(f * 7.4);
        float s = 0.0;
        [loop] for (int k = 0; k < 4; k++)
            s += spectrumTexture.SampleLevel(videoSampler, float2(x * (0.76 + 0.16 * float(k)), 0.5), 0).r * 0.25;
        float lvl  = 1.0 - exp(-s * (4.0 + 20.0 * f));
        float idle = 0.70 - 0.30 * f + 0.10 * sin(time * 0.43 - f * 5.0) + 0.06 * sin(time * 0.71 + f * 11.0);
        idle += Drive * (kick * 0.42 * exp(-f * 3.5) + hat * 0.30 * f - 0.10);
        gBand[b] = max(lvl, idle * saturate(1.0 - lvl * 1.1));
    }
    float bass = saturate(bassLevel * 3.0);
    gAmp = 5.2 * heightScale / (heightScale + 8.0) * (1.0 + 0.12 * bass);

    float ceilH = gAmp * 1.75;

    // --- Camera ---
    float2 res = max(videoResolution, 1.0);
    float2 ndc = (input.uv - 0.5) * float2(res.x / res.y, -1.0);
    float  yaw = 0.6 + time * orbitSpeed * 0.12;
    float  elev = lerp(0.12, 1.05, ViewHeight);
    // A tall massif pushes the camera back, so the summit stays in frame.
    float  back = 4.6 + max(gAmp - 1.3, 0.0) * 1.7;
    float3 ro  = float3(cos(yaw) * cos(elev), 0.0, sin(yaw) * cos(elev)) * back;
    ro.y = max(sin(elev) * back, terrain(ro.xz, 3).x + 0.25);
    float3 ta  = float3(0.0, gAmp * lerp(0.42, 0.22, ViewHeight), 0.0);
    float3 fw  = normalize(ta - ro);
    float3 rt  = normalize(cross(float3(0.0, 1.0, 0.0), fw));
    float3 up  = cross(fw, rt);
    const float focal = 1.55;
    float3 rd  = normalize(fw * focal + rt * ndc.x + up * ndc.y);
    float  pxA = 1.0 / (res.y * focal);         // one pixel's angle

    // The light turns with the camera, so the relief stays raked all the way round.
    float  az = yaw - radians(lightAzimuth), el = radians(LightHeight);
    float3 L  = float3(cos(az) * cos(el), sin(el), sin(az) * cos(el));
    float3 tint  = spSrgbToLinear(TerrainTint.rgb);
    float3 fire  = spSrgbToLinear(EruptionColor.rgb);
    float3 skyC  = spSrgbToLinear(SkyColour.rgb);
    float3 sun   = float3(1.0, 0.90, 0.76);

    // --- Sky: darkest overhead, lifting to a bright band of haze at the horizon ---
    float  sunward = pow(saturate(dot(rd, normalize(float3(L.x, 0.08, L.z))) * 0.5 + 0.5), 5.0);
    float3 haze = skyC * 1.5 + sun * 0.22 * sunward;
    float3 sky  = lerp(haze, skyC * 0.22, smoothstep(-0.04, 0.55, rd.y));

    // --- March ---
    float tFar = 11.4 + back;
    float t = 0.6, tPrev = 0.6;
    if (ro.y > ceilH && rd.y < 0.0) t = max(t, (ro.y - ceilH) / -rd.y);
    tPrev = t;
    int   steps = meshResolution * 3 + 32;
    float relax = 48.0 / float(steps);
    bool  hit = false;
    // Light gathered from the plume on the way.
    float plume = 0.0;
    [loop]
    for (int i = 0; i < steps; i++) {
        float3 p = ro + rd * t;
        if (t > tFar || (p.y > ceilH && rd.y > 0.0)) break;
        float gap = p.y - terrain(p.xz, 5).x;
        if (gap < 0.0006 * t) { hit = true; break; }
        tPrev = t;
        t += max(gap * (0.26 + 0.20 * relax), 0.006 * t * relax);
    }
    if (hit) {
        float lo = tPrev, hi = t;
        [loop] for (int j = 0; j < 6; j++) {
            float  m  = 0.5 * (lo + hi);
            float3 pm = ro + rd * m;
            if (pm.y < terrain(pm.xz, 5).x) hi = m; else lo = m;
        }
        t = 0.5 * (lo + hi);
    }

    // --- Vent and plume over the summit ---
    // How far the bass end stands past the threshold decides how hard it vents.
    float summit = max(bandAt(0.02), bandAt(0.12));
    float vent   = smoothstep(eruptionThreshold - 0.05, eruptionThreshold + 0.22, summit);
    float2 rxz   = rd.xz / max(length(rd.xz), 1e-4);
    float  tV    = dot(-ro.xz, rxz) / max(length(rd.xz), 1e-4);     // closest pass to the axis
    float3 pV    = ro + rd * tV;
    float  topH  = terrain(float2(0.0, 0.0), 3).x;
    float  rise  = pV.y - topH * 0.92;
    if (vent > 0.0 && rise > 0.0 && (!hit || tV < t)) {
        // The column widens and leans downwind as it climbs, and its billows ride up it.
        float side = dot(pV.xz, float2(-rxz.y, rxz.x)) - rise * rise * 0.10;
        float wide = 0.045 + rise * 0.24;
        float2 q   = float2(side / wide * 1.1, rise * 3.2 - time * 0.55);
        float n1   = noiseD(q + 5.0).x + 0.5 * noiseD(q * 2.1 + float2(1.7, -time * 0.3)).x + 0.25 * noiseD(q * 4.3).x;
        float x    = side / wide + n1 * 0.8;
        plume = exp(-x * x * 1.6) * saturate(0.75 + n1 * 1.1) * exp(-rise * 1.5) * smoothstep(0.0, 0.05, rise) * vent;
    }

    float3 col   = sky;
    float  alpha = BgOpacity;

    if (hit) {
        float3 p = ro + rd * t;
        // Normal at the pixel's own footprint, so relief finer than a pixel stays quiet.
        float  e  = max(t * pxA * 1.2, 0.0025);
        float2 h0 = terrain(p.xz, 7);
        float  hx = terrain(p.xz + float2(e, 0.0), 7).x - terrain(p.xz - float2(e, 0.0), 7).x;
        float  hz = terrain(p.xz + float2(0.0, e), 7).x - terrain(p.xz - float2(0.0, e), 7).x;
        float3 n  = normalize(float3(-hx, 2.0 * e, -hz));

        // Shadow: the narrowest clearance on the way to the sun sets the penumbra.
        float sh = 1.0, st = 0.03;
        [loop] for (int k = 0; k < 18; k++) {
            float3 q = p + L * st;
            if (q.y > ceilH) break;
            float  g = q.y - terrain(q.xz, 4).x + 0.004;
            sh = min(sh, saturate(0.5 + 14.0 * g / st));
            if (sh < 0.01) break;
            st += max(g * 0.6, 0.035 + st * 0.10);
        }

        float rel   = saturate(p.y / max(gAmp, 1e-3));
        float diff  = saturate(dot(n, L));
        float sheen = pow(saturate(dot(n, normalize(L - rd))), 24.0);
        float open  = 0.45 + 0.55 * saturate(n.y);

        // Rock, darker and bluer in the valleys, pale where flat ground lies high.
        float3 rock = tint * lerp(0.16, 0.80, smoothstep(0.02, 0.85, rel));
        float  cap  = smoothstep(0.50, 0.80, rel + 0.10 * n.y) * smoothstep(0.35, 0.70, n.y) * saturate(gAmp);
        rock = lerp(rock, 0.62.xxx, cap * 0.55);

        float3 lit = rock * (sun * 3.4 * diff * sh + haze * 0.9 * open + skyC * 0.35)
                   + sun * sheen * sh * (0.05 + 0.25 * cap);

        // Rate at which height changes from pixel to pixel, found by sliding the hit point
        // over the tangent plane, so the lines keep one width at any slope or distance.
        // It uses the ground that was marched, without the finer octaves the shading adds.
        float  hc  = terrain(p.xz, 5).x;
        float3 ng  = normalize(float3(hc - terrain(p.xz + float2(e, 0.0), 5).x, e,
                                      hc - terrain(p.xz + float2(0.0, e), 5).x));
        float  dn  = min(dot(rd, ng), -0.04);
        float3 dpx = rt - rd * (dot(rt, ng) / dn);
        float3 dpy = up - rd * (dot(up, ng) / dn);
        float  foot = t * pxA;

        // --- Contours: every fifth heavier, as on a survey map ---
        float  step_ = 1.0 / max(ContourCount, 1.0);
        float  ch   = hc / max(gAmp, 1e-3) / step_;
        float  chW  = max(length(float2(dpx.y, dpy.y)) * foot / max(gAmp, 1e-3) / step_, 1e-5);
        float  major = abs(frac(ch / 5.0 + 0.5) - 0.5) * 5.0 < 0.5 ? 1.0 : 0.0;
        float  cd   = abs(frac(ch + 0.5) - 0.5) / chW * (1080.0 / res.y);
        float  cw   = lerp(0.65, 1.15, major);
        float  cont = (1.0 - smoothstep(cw - 0.5, cw + 0.9, cd)) * saturate(1.5 - chW * 2.5);
        float3 contC = lerp(tint * 2.2 + haze * 0.9, fire * 1.8, smoothstep(0.35, 1.0, rel) * vent);
        // On pale high ground the lines turn to dark ink, or they would vanish.
        contC = lerp(contC, tint * 0.12, cap * 0.85 * (showWireframe ? 0.0 : 1.0));
        lit = lerp(lit, contC * (0.6 + 0.9 * rel), saturate(cont * ContourAmt * lerp(0.45, 0.90, major)));

        if (showWireframe) {
            float2 gc = p.xz * 8.0;
            float2 gw = max(float2(length(float2(dpx.x, dpy.x)), length(float2(dpx.z, dpy.z))) * foot * 8.0, 1e-5);
            float2 gd = abs(frac(gc + 0.5) - 0.5) / gw * (1080.0 / res.y);
            float2 gl = (1.0 - smoothstep(0.2, 1.4, gd)) * saturate(1.5 - gw * 2.5);
            lit = lerp(lit * 0.25, contC * 1.1 + haze * 0.3, max(gl.x, gl.y));
        }

        // --- Eruption: molten ground, brightest in the gullies it runs down ---
        float hot  = saturate((h0.y - eruptionThreshold) * 3.0) * smoothstep(0.30, 0.85, rel);
        float r0   = length(p.xz);
        float3 cr  = noiseD(p.xz * 9.0 + float2(0.0, 7.0));
        float vein = exp(-abs(cr.x + 0.4 * noiseD(p.xz * 23.0).x) * 9.0);
        float pulse = 0.75 + 0.25 * sin(time * 2.1 - r0 * 9.0);
        lit += fire * GlowAmt * vent * exp(-r0 * r0 * 5.0) * (0.35 + 0.65 * saturate(n.y)) * 0.7;
        lit += lerp(fire, 1.0, 0.25) * hot * vein * pulse * GlowAmt * 4.0;

        // --- Haze ---
        float far = 1.0 - exp(-erosionRate * pow(max(t - back + 2.4, 0.0) * 0.23, 1.6) * 1.5);
        far *= exp(-p.y * 0.35);
        float fogged = lerp(far, 1.0, smoothstep(tFar * 0.72, tFar, t));
        col = lerp(lit, haze, fogged);

        float ta_ = TerrainTint.a * TerrainOpacity;
        ta_ = lerp(ta_, max(ta_, EruptionColor.a), saturate(hot * vein));
        alpha = lerp(ta_, BgOpacity, smoothstep(tFar * 0.72, tFar, t));
    }

    // Smoke first, lit from below by the vent, then the glare round the summit.
    float smoke = saturate(plume * 1.1);
    float3 smokeC = haze * 0.55 + fire * GlowAmt * 3.2 * exp(-max(rise, 0.0) * 3.5);
    col   = lerp(col, smokeC, smoke);
    alpha = lerp(alpha, max(alpha, EruptionColor.a), smoke);
    float3 crown = normalize(float3(0.0, topH, 0.0) - ro);
    float  ang   = length(cross(rd, crown));
    float  glare = 0.0035 / (0.0035 + ang * ang) * vent * GlowAmt;
    col  += fire * glare * 0.55;
    alpha = max(alpha, saturate(glare * 0.5) * EruptionColor.a);

    col *= Exposure * (1.0 + 0.8 * saturate(highLevel) ) * spVignette(input.uv, VignetteAmt, 0.85);
    col = spLinearToSrgb(spTonemapACES(col * 0.9));
    col = spDither(col, input.pos.xy, 1.0 / 255.0);
    return float4(saturate(col), saturate(alpha));
}
