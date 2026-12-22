/*{
  "SHADER_TYPE": "generative",
  "DESCRIPTION": "The hyperbolic plane in the conformal Poincare disc model, tiled by regular p-gons meeting q to a vertex, so tiles shrink without limit toward the rim while every angle stays true. Two geodesics leave the middle of every side at the Star Angle and lock into interlaced stars, the construction used for Islamic geometric ornament. The view drifts across the plane by Mobius translation. A pair that cannot close up in hyperbolic space, such as {4,4}, is raised to the smallest q that can.",
  "INPUTS": [
    { "NAME": "SchlaefliP",  "TYPE": "long",  "VALUES": [3,4,5,6,7,8], "LABELS": ["3","4","5","6","7","8"], "DEFAULT": 6, "LABEL": "p (polygon sides)" },
    { "NAME": "SchlaefliQ",  "TYPE": "long",  "VALUES": [3,4,5,6,7,8], "LABELS": ["3","4","5","6","7","8"], "DEFAULT": 4, "LABEL": "q (polygons/vertex)" },
    { "NAME": "MobiusSpeed", "TYPE": "float", "MIN": 0.0,  "MAX": 3.0, "STEP": 0.01, "DEFAULT": 0.12,  "LABEL": "Mobius Drift Speed" },
    { "NAME": "EdgeWidth",   "TYPE": "float", "MIN": 0.001,"MAX": 0.1, "STEP": 0.001,"DEFAULT": 0.022, "LABEL": "Edge Width" },
    { "NAME": "TileColourA", "TYPE": "color",                           "DEFAULT": [0.04,0.22,0.52,1], "LABEL": "Tile Colour A" },
    { "NAME": "TileColourB", "TYPE": "color",                           "DEFAULT": [0.62,0.07,0.10,1], "LABEL": "Tile Colour B" },
    { "NAME": "FillFrame",   "TYPE": "bool",  "DEFAULT": true, "LABEL": "Fill Frame" },
    { "NAME": "DiscScale",   "TYPE": "float", "MIN": 0.25, "MAX": 3.0, "STEP": 0.01, "DEFAULT": 0.94, "LABEL": "Disc Scale" },
    { "NAME": "EdgeGlow",    "TYPE": "float", "MIN": 0.0,  "MAX": 3.0, "STEP": 0.01, "DEFAULT": 0.35, "LABEL": "Edge Glow" },
    { "NAME": "Exposure",    "TYPE": "float", "MIN": 0.1,  "MAX": 4.0, "STEP": 0.01, "DEFAULT": 1.0,  "LABEL": "Exposure" },
    { "NAME": "VignetteAmt", "TYPE": "float", "MIN": 0.0,  "MAX": 1.0, "STEP": 0.01, "DEFAULT": 0.35, "LABEL": "Vignette" },
    { "NAME": "AudioAmount", "TYPE": "float", "MIN": 0.0,  "MAX": 1.0, "STEP": 0.01, "DEFAULT": 1.0,  "LABEL": "Audio Amount" },
    { "NAME": "BassIn",      "TYPE": "audio", "BAND": "bass", "LABEL": "Bass" },
    { "NAME": "HighIn",      "TYPE": "audio", "BAND": "high", "LABEL": "Treble" },
    { "NAME": "BeatIn",      "TYPE": "audio", "BAND": "beat", "LABEL": "Beat" },
    { "NAME": "StarAngle",   "TYPE": "float", "MIN": 0.0,  "MAX": 85.0,"STEP": 0.5,  "DEFAULT": 58.0, "LABEL": "Star Angle (deg)" },
    { "NAME": "DomeLight",   "TYPE": "float", "MIN": 0.0,  "MAX": 1.0, "STEP": 0.01, "DEFAULT": 0.7,  "LABEL": "Dome Lighting" },
    { "NAME": "EdgeColour",  "TYPE": "color",                           "DEFAULT": [1.0,0.78,0.42,1],  "LABEL": "Edge Colour" },
    { "NAME": "GroundColour","TYPE": "color",                           "DEFAULT": [0.93,0.86,0.70,1], "LABEL": "Ground Colour" },
    { "NAME": "LightAngle",  "TYPE": "float", "MIN": 0.0,  "MAX": 360.0,"STEP": 1.0, "DEFAULT": 135.0,"LABEL": "Light Angle (deg)" },
    { "NAME": "DriftRadius", "TYPE": "float", "MIN": 0.0,  "MAX": 0.9, "STEP": 0.01, "DEFAULT": 0.3,  "LABEL": "Drift Radius" }
  ]
}*/

// Every point is folded by reflections into one right triangle with angles pi/p, pi/q
// and pi/2: the centre of a polygon, a vertex, and the middle of a side. Everything drawn
// is drawn once, in that triangle, and the reflections repeat it over the plane.
//
// Filtering. Toward the rim there is always a radius past which a pixel covers many
// tiles, and at a fold the screen-space derivative of anything derived from z is a jump
// and not a footprint. The footprint is therefore carried analytically: a pixel's size
// in the hyperbolic metric (ds = 2|dz| / (1 - |z|^2)) is untouched by every reflection
// and translation that follows, because they are all isometries of the plane. Distances
// to the lines are measured in the same metric, so the two compare directly.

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
    float2 uv : TEXCOORD0;
};

float2 cmul(float2 a, float2 b) {
    return float2(a.x * b.x - a.y * b.y, a.x * b.y + a.y * b.x);
}

// Translation of the disc that carries w to the origin.
float2 mobius(float2 z, float2 w) {
    float2 den = float2(1.0, 0.0) - cmul(float2(w.x, -w.y), z);
    return cmul(z - w, float2(den.x, -den.y)) / max(dot(den, den), 1e-9);
}

float asinhPos(float s) { return log(s + sqrt(s * s + 1.0)); }

// Coverage of a line of half-width w at distance d, over a footprint f. Energy is kept
// when the line is thinner than the pixel, so lines dim into the crowd instead of
// thickening it.
float lineCover(float d, float w, float f) {
    float h = max(f, 1e-6);
    return saturate((w - d) / h + 0.5) * saturate(2.0 * w / h);
}

float4 main(PS_INPUT input) : SV_TARGET {
    float aBass = BassIn * AudioAmount;
    float aHigh = HighIn * AudioAmount;
    float aBeat = BeatIn * AudioAmount;

    // Bass swells the disc; treble thickens the lines; beats flare them.
    float  discZoom = max(DiscScale, 0.01) * (1.0 + aBass * 0.5);
    float2 z0   = spAspectUV(input.uv, videoResolution) / discZoom;
    z0.y = -z0.y;
    float  pix  = 2.0 / (max(videoResolution.y, 1.0) * discZoom);
    float  r0   = length(z0);

    // Inversion in the unit circle carries the outside of the disc onto the inside, so
    // the tiling can go on past the rim as a reflection.
    float2 z = z0;
    bool outside = r0 > 1.0;
    if (outside) {
        z   /= r0 * r0;
        pix /= r0 * r0;
    }
    z *= min(1.0, 0.99995 / max(length(z), 1e-6));

    // Footprint in the hyperbolic metric, with the rim held a pixel away.
    float foot = 2.0 * pix / max(1.0 - dot(z, z), pix);

    float driftA = time * MobiusSpeed;
    float driftR = min(DriftRadius * (0.75 + 0.25 * sin(driftA * 0.37)) * (1.0 + aBeat * 0.25), 0.92);
    z = mobius(z, float2(cos(driftA), sin(driftA)) * driftR);

    // The mirror carrying the polygon's side is a circle that meets the rim at right
    // angles, centred on the x axis at c with radius rho.
    int   p    = SchlaefliP;
    int   q    = max(SchlaefliQ, (int)((2u * (uint)p) / (uint)(p - 2)) + 1);
    float sp   = sin(SP_PI / float(p));
    float cq   = cos(SP_PI / float(q));
    float k    = 1.0 / sqrt(max(cq * cq - sp * sp, 1e-6));
    float c    = cq * k;
    float rho  = sp * k;
    float wedge = SP_TAU / float(p);

    int sides = 0;   // polygon sides crossed
    int flips = 0;   // all reflections
    [loop] for (int i = 0; i < 48; ++i) {
        float a = atan2(z.y, z.x);
        a -= wedge * round(a / wedge);
        if (a < 0.0) { a = -a; flips++; }
        z = length(z) * float2(cos(a), sin(a));

        float2 v  = z - float2(c, 0.0);
        float  v2 = dot(v, v);
        if (v2 >= rho * rho) break;
        z = float2(c, 0.0) + v * (rho * rho / max(v2, 1e-9));
        sides++;
        flips++;
    }

    float  inner = max(1.0 - dot(z, z), 1e-6);
    float2 vc    = z - float2(c, 0.0);
    float  dSide = asinhPos(max(dot(vc, vc) - rho * rho, 0.0) / (rho * inner));

    // The star line: a geodesic through the middle of the side. Moving that point to the
    // origin turns it into a straight line, and its distance into a cross product.
    float2 zm = mobius(z, float2(c - rho, 0.0));
    float  ca = radians(StarAngle);
    float  sd = 2.0 * (zm.x * cos(ca) + zm.y * sin(ca)) / max(1.0 - dot(zm, zm), 1e-6);
    float  dStar = asinhPos(abs(sd));

    // Polygons take two alternating colours only where an even number meet at each
    // vertex. With q odd no such colouring exists, and the mirror triangles alternate.
    float3 colA = spSrgbToLinear(TileColourA.rgb);
    float3 colB = spSrgbToLinear(TileColourB.rgb);
    float3 colG = spSrgbToLinear(GroundColour.rgb);
    float3 colE = spSrgbToLinear(EdgeColour.rgb);
    int    odd  = ((q & 1) == 0 ? sides : flips) & 1;
    float3 tile = odd == 0 ? colA : colB;

    // Enamel: the glaze pools dark against the metal and thins toward the middle.
    float  inStar = StarAngle > 0.0 ? saturate(0.5 - sd / max(foot, 1e-6)) : 1.0;
    float  dNear  = StarAngle > 0.0 ? min(dSide, dStar) : dSide;
    float  pool   = 0.45 + 0.75 * (1.0 - exp(-dNear * 5.0));
    float3 col    = lerp(colG, tile, inStar) * pool;

    // Once a pixel spans a tile, the only honest colour is the mean of the lot.
    float  size  = asinhPos(1.0 / rho);
    float  crowd = smoothstep(0.35, 1.4, foot / size);
    float3 mean  = lerp((colA + colB) * 0.5, colG, StarAngle > 0.0 ? 0.35 : 0.0) * 0.6;
    col = lerp(col, mean, crowd);

    float w     = EdgeWidth * 2.0 * (1.0 + aHigh * 4.0);
    float sideW = StarAngle > 0.0 ? w * 0.45 : w;
    float cover = max(lineCover(dSide, sideW, foot),
                      StarAngle > 0.0 ? lineCover(dStar, w, foot) : 0.0);
    // Rounded metal: bright along the crown, falling away to the shoulders.
    float  crown = StarAngle > 0.0 ? min(dSide / sideW, dStar / w) : dSide / sideW;
    float3 metal = colE * (0.35 + 1.1 * exp(-crown * crown * 2.5));
    col = lerp(col, metal, cover * (1.0 - crowd * 0.7));

    float glowW = w * 0.8;
    float glow  = glowW * glowW / (dNear * dNear + glowW * glowW + foot * foot);
    col += colE * glow * EdgeGlow * (0.35 + aBeat * 1.2) * (1.0 - crowd);

    // The disc is lit as a dome of glazed tile. Outside it the same light falls on the
    // reflection in the rim, so it is dimmed to keep the dome in front.
    float2 lightXY = float2(cos(radians(LightAngle)), sin(radians(LightAngle)));
    float3 L = normalize(float3(lightXY, 0.9));
    float2 zd = outside ? z0 / (r0 * r0) : z0;
    float  rd = min(dot(zd, zd), 1.0);
    float3 n  = float3(zd, sqrt(1.0 - rd) + 0.15);
    n = normalize(n);
    float diff = saturate(dot(n, L));
    float3 h   = normalize(L + float3(0.0, 0.0, 1.0));
    float spec = pow(saturate(dot(n, h)), 60.0);
    float lit  = 0.18 + 1.25 * diff;
    if (outside) { lit = 0.28; spec = 0.0; }
    col  = lerp(col, col * lit, DomeLight);
    col += spec * 0.55 * DomeLight;
    // Contact shadow where the dome meets the ground.
    if (outside) col *= lerp(1.0, saturate(0.25 + (r0 - 1.0) * 3.0), DomeLight);

    if (outside && !FillFrame) {
        // Nothing lies outside the hyperbolic plane; leave a plain dark ground.
        col = float3(0.006, 0.007, 0.010);
    }
    if (!FillFrame) {
        float rim = saturate((r0 - 1.0) * discZoom * videoResolution.y * 0.5 + 0.5);
        col = lerp(col, float3(0.006, 0.007, 0.010), rim);
    }

    col *= Exposure * (1.0 + aBeat * 0.5);
    col *= spVignette(input.uv, VignetteAmt, 0.85);

    col = spLinearToSrgb(spTonemapTanh(col));
    col = spDither(col, input.pos.xy, 1.0 / 255.0);
    return float4(saturate(col), 1.0);
}
