/*{
  "DESCRIPTION": "Reads the brightness of the footage as the height of a surface in low relief and lights it with a single hard lamp held almost flat against the slab. Shadows are cast across the height field, so every raised edge throws one towards the far side and hollows fill with dark, as when a fossil is examined under a raking lamp. The lamp swings slowly from side to side. The slab can be plaster, slate, or bronze.",
  "INPUTS": [
    { "NAME": "Material",     "TYPE": "long", "DEFAULT": 1, "VALUES": [0, 1, 2], "LABELS": ["Plaster", "Slate", "Bronze"], "LABEL": "Material" },
    { "NAME": "ReliefDepth",  "TYPE": "float", "DEFAULT": 0.06, "MIN": 0.0, "MAX": 0.2, "STEP": 0.001, "LABEL": "Relief Depth" },
    { "NAME": "FormBalance",  "TYPE": "float", "DEFAULT": 0.55, "MIN": 0.0, "MAX": 1.0, "STEP": 0.01, "LABEL": "Broad Form or Fine Detail" },
    { "NAME": "Smoothing",    "TYPE": "float", "DEFAULT": 2.0, "MIN": 0.5, "MAX": 8.0, "STEP": 0.1, "LABEL": "Surface Smoothing (px)" },
    { "NAME": "InvertHeight", "TYPE": "bool", "DEFAULT": false, "LABEL": "Dark Is High (Mould)" },
    { "NAME": "LightAngle",   "TYPE": "float", "DEFAULT": 145.0, "MIN": 0.0, "MAX": 360.0, "STEP": 1.0, "LABEL": "Lamp Direction (deg)" },
    { "NAME": "LightHeight",  "TYPE": "float", "DEFAULT": 17.0, "MIN": 4.0, "MAX": 70.0, "STEP": 0.5, "LABEL": "Lamp Elevation (deg)" },
    { "NAME": "SwingAmount",  "TYPE": "float", "DEFAULT": 28.0, "MIN": 0.0, "MAX": 180.0, "STEP": 1.0, "LABEL": "Swing (deg)" },
    { "NAME": "SwingSpeed",   "TYPE": "float", "DEFAULT": 0.12, "MIN": 0.0, "MAX": 0.6, "STEP": 0.005, "LABEL": "Swing Speed (Hz)" },
    { "NAME": "LampFalloff",  "TYPE": "float", "DEFAULT": 0.85, "MIN": 0.0, "MAX": 2.0, "STEP": 0.01, "LABEL": "Lamp Falloff" },
    { "NAME": "ShadowDepth",  "TYPE": "float", "DEFAULT": 1.0, "MIN": 0.0, "MAX": 1.0, "STEP": 0.01, "LABEL": "Cast Shadow Strength" },
    { "NAME": "ShadowSoft",   "TYPE": "float", "DEFAULT": 0.12, "MIN": 0.02, "MAX": 1.0, "STEP": 0.01, "LABEL": "Shadow Softness" },
    { "NAME": "FillLevel",    "TYPE": "float", "DEFAULT": 0.12, "MIN": 0.0, "MAX": 0.6, "STEP": 0.005, "LABEL": "Fill Light" },
    { "NAME": "SurfaceGrain", "TYPE": "float", "DEFAULT": 0.5, "MIN": 0.0, "MAX": 2.0, "STEP": 0.01, "LABEL": "Surface Grain" },
    { "NAME": "SourceColour", "TYPE": "float", "DEFAULT": 0.06, "MIN": 0.0, "MAX": 1.0, "STEP": 0.01, "LABEL": "Source Colour" },
    { "NAME": "Exposure",     "TYPE": "float", "DEFAULT": 1.0, "MIN": 0.2, "MAX": 4.0, "STEP": 0.01, "LABEL": "Exposure" },
    { "NAME": "LampColour",   "TYPE": "color", "DEFAULT": [1.0, 0.91, 0.78, 1.0], "LABEL": "Lamp Colour" },
    { "NAME": "FillColour",   "TYPE": "color", "DEFAULT": [0.42, 0.56, 1.0, 1.0], "LABEL": "Fill Colour" },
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

static const int SHADOW_STEPS = 30;

// Sensor noise expected on the root-luminance scale, per pixel. A raking lamp multiplies
// slope by the cotangent of its elevation, so slopes this small must never reach it.
static const float NOISE_SIGMA = 0.012;

// Coring: passes a detail well above `floorLevel` whole and removes one below it. The
// ramp is smooth, so nothing snaps on and off as the footage moves.
float coreGain(float size2, float floorLevel) {
    float f2 = floorLevel * floorLevel;
    return size2 * size2 / (size2 * size2 + f2 * f2 + 1e-12);
}

float3 fetchLinear(float2 uv) {
    return spSrgbToLinear(videoTexture.SampleLevel(videoSampler, saturate(uv), 0).rgb);
}

float luma(float2 uv) {
    float y = sqrt(max(spLuma(fetchLinear(uv)), 0.0));
    return InvertHeight ? 1.0 - y : y;
}

// Four bilinear taps on a rotated square average a disc of about `r`.
float lumaDisc(float2 uv, float2 r) {
    return 0.25 * (luma(uv + r * float2(0.38, 0.92)) + luma(uv + r * float2(-0.92, 0.38))
                 + luma(uv + r * float2(-0.38, -0.92)) + luma(uv + r * float2(0.92, -0.38)));
}

// Bedding: the noise texture read at three scales that do not divide one another, each
// faded out before its features fall under two pixels.
float grainHeight(float2 q, float px) {
    float n = noiseTexture.SampleLevel(noiseSampler, q * 1.3, 0).r - 0.5;
    n += 0.5 * (noiseTexture.SampleLevel(noiseSampler, float2(0.6 * q.x - 0.8 * q.y, 0.8 * q.x + 0.6 * q.y) * 4.7 + 0.31, 0).r - 0.5);
    n += 0.30 * (noiseTexture.SampleLevel(noiseSampler, q * 13.1 + 0.77, 0).r - 0.5)
       * (1.0 - smoothstep(0.0015, 0.006, px));
    return n;
}

float4 main(PS_INPUT input) : SV_TARGET {
    float2 res    = max(videoResolution, 1.0);
    float  aspect = res.x / res.y;
    float  px     = 1.0 / res.y;
    float2 toUv   = float2(1.0 / aspect, 1.0);
    float2 uv     = input.uv;
    float2 q      = (uv - 0.5) / toUv;

    // Lamp direction in the plane of the slab. Angles run anticlockwise from the right,
    // and y points down the frame.
    float swing = SwingAmount * (sin(SP_TAU * SwingSpeed * time) + 0.25 * sin(SP_TAU * SwingSpeed * 2.31 * time + 1.0));
    float az = radians(LightAngle + swing);
    float el = radians(LightHeight);
    float2 dir = float2(cos(az), -sin(az));
    float3 L = float3(dir * cos(el), sin(el));

    // Height and slope at two scales. Low relief flattens broad planes and keeps edges,
    // so the broad form is compressed against the detail by FormBalance.
    float rFine = Smoothing * px;
    float rWide = max(0.014, rFine * 2.5);
    float2 gWide = 0.0;
    float hWide = 0.0;
    [unroll] for (int i = 0; i < 8; ++i) {
        float a = (i + 0.5) * SP_TAU / 8.0;
        float2 o = float2(cos(a), sin(a));
        float b = lumaDisc(uv + o * rWide * toUv, rWide * 0.6 * toUv);
        hWide += b;  gWide += b * o;
    }
    hWide /= 8.0;
    gWide /= 8.0 * 0.5 * rWide;

    // One 7 by 7 block of taps gives height and least-squares slope at two sharpnesses.
    float tap = 0.5 * rFine;
    float3 sharp = 0.0, mid = 0.0;      // xy = slope, z = height
    float2 nSharp = 0.0, nMid = 0.0;    // x = weight, y = second moment
    [loop] for (int v = -3; v <= 3; ++v) {
        [loop] for (int u = -3; u <= 3; ++u) {
            float2 o = float2(u, v);
            float r2 = dot(o, o);
            float2 at = uv + o * tap * toUv;
            // Taps more than about a pixel apart would skip detail and leave ribs.
            float y;
            [branch] if (tap > 1.2 * px) y = lumaDisc(at, 0.45 * tap * toUv);
            else                         y = luma(at);
            float wa = exp(-0.5 * r2);
            float wb = exp(-0.5 * r2 / 4.0);
            sharp += wa * y * float3(o, 1.0);  nSharp += wa * float2(1.0, 0.5 * r2);
            mid   += wb * y * float3(o, 1.0);  nMid   += wb * float2(1.0, 0.5 * r2);
        }
    }
    sharp = float3(sharp.xy / (nSharp.y * tap), sharp.z / nSharp.x);
    mid   = float3(mid.xy / (nMid.y * tap), mid.z / nMid.x);

    // From broad to sharp, each finer reading is admitted only by what it adds beyond the
    // noise it carries. Flat ground keeps the broad slope and an edge keeps its full bite.
    float tapPx = max(tap / px, 0.5);
    float slopeNoise = NOISE_SIGMA / (tapPx * tapPx * px);
    float2 dMid = mid.xy - gWide;
    float2 gMid = gWide + dMid * coreGain(dot(dMid, dMid), 0.27 * slopeNoise);
    float2 dSharp = sharp.xy - mid.xy;
    float2 gFine = gMid + dSharp * coreGain(dot(dSharp, dSharp), 0.72 * slopeNoise);
    float dH = sharp.z - mid.z;
    float hFine = mid.z + dH * coreGain(dH * dH, 0.9 * NOISE_SIGMA);

    float kFine = lerp(0.35, 1.0, FormBalance);
    float kWide = 1.0 - kFine;
    float h0 = lerp(hWide, hFine, kFine);
    float2 grad = (gWide * kWide + gFine * kFine) * ReliefDepth;

    // Grain is added to the slope alone: it is far too shallow to cast a shadow.
    float e = max(px * 1.2, 0.0012);
    float gC = grainHeight(q, px);
    float2 gGrain = float2(grainHeight(q + float2(e, 0.0), px), grainHeight(q + float2(0.0, e), px)) - gC;
    float grainGain = SurfaceGrain * (Material == 1 ? 0.0024 : (Material == 0 ? 0.0014 : 0.0008));
    grad += gGrain / e * grainGain;

    float3 N = normalize(float3(-grad, 1.0));

    // Cast shadow. The ray climbs away from the surface towards the lamp, so it can stop
    // where it clears the tallest possible point. Steps lengthen with distance and each
    // reads a disc as wide as its own stride, which keeps thin detail from flickering in
    // and out of the shadow as the footage moves.
    float climb = tan(el);
    float reach = min(ReliefDepth * (1.0 - 0.8 * h0) / max(climb, 0.02), 0.9);
    float jitter = spIGN(input.pos.xy) - 0.5;
    float block = 0.0;
    [loop] for (int s = 0; s < SHADOW_STEPS; ++s) {
        float t  = (s + 1.0 + 0.7 * jitter) / float(SHADOW_STEPS);
        float d  = reach * t * t + 1.5 * px;
        float stride = max(2.0 * reach * t / float(SHADOW_STEPS), rFine);
        float2 suv = uv + dir * d * toUv;
        if (any(suv != saturate(suv))) break;
        float hs = lumaDisc(suv, 0.6 * stride * toUv);
        [branch] if (stride > 3.0 * px)
            hs = 0.5 * hs + 0.25 * (lumaDisc(suv, 0.25 * stride * toUv) + lumaDisc(suv, 0.9 * stride * toUv));
        // A rise within the noise casts nothing.
        float over = (hs - h0 - NOISE_SIGMA) * ReliefDepth - d * climb;
        block = max(block, over / (ShadowSoft * (d + 6.0 * px) * 0.6 + 1e-5));
        if (block >= 1.0) break;
    }
    float shadow = 1.0 - ShadowDepth * smoothstep(0.0, 1.0, block);

    // The lamp stands just outside the frame on its own side, so light falls off across
    // the slab and names where it comes from.
    float lampDist = 0.5 * length(float2(aspect * dir.x, dir.y)) + 0.35;
    float2 toLamp = dir * lampDist - q;
    float d2 = dot(toLamp, toLamp) / (lampDist * lampDist);
    float pool = pow(max(1.0 / (0.12 + d2 * 0.88), 0.0), LampFalloff);

    float NdL = max(dot(N, L), 0.0) / max(L.z, 0.05);
    float lamp = NdL * shadow * pool;
    float3 V = float3(0.0, 0.0, 1.0);
    float3 H = normalize(L + V);
    float NdH = saturate(dot(N, H));

    // Hollows see less of the room than raised ground does.
    float cavity = saturate(0.55 + (h0 - hWide) * 2.2 + 0.35 * h0);

    float3 lampLin = spSrgbToLinear(LampColour.rgb);
    float3 fillLin = spSrgbToLinear(FillColour.rgb) * FillLevel;
    float3 src = fetchLinear(uv);
    float3 hue = src / max(max(src.r, src.g), max(src.b, 0.04));
    // Two slow readings, turned against each other: the noise tile must not show.
    float2 qr = float2(0.80 * q.x - 0.60 * q.y, 0.60 * q.x + 0.80 * q.y);
    float stain = noiseTexture.SampleLevel(noiseSampler, q * 0.37 + 0.12, 0).r
                + noiseTexture.SampleLevel(noiseSampler, qr * 0.83 + 0.57, 0).r - 1.0;
    float mottle = saturate(0.5 + 1.1 * stain + 0.25 * gC);

    float3 albedo, spec;
    if (Material == 0) {
        albedo = float3(0.80, 0.775, 0.735) * lerp(0.88, 1.03, mottle);
        spec = 0.0;
    } else if (Material == 1) {
        // Iron staining follows the bedding and stays faint: slate is a blue-grey stone.
        albedo = lerp(float3(0.100, 0.124, 0.158), float3(0.172, 0.196, 0.222), mottle);
        albedo = lerp(albedo, albedo * float3(1.38, 1.02, 0.74), 0.45 * smoothstep(0.66, 0.95, mottle));
        spec = float3(0.85, 0.95, 1.1) * (0.05 * pow(NdH, 12.0) + 0.09 * pow(NdH, 70.0));
    } else {
        // Patina survives in the hollows; handling rubs the high ground back to metal.
        float hollow = smoothstep(0.02, -0.10, hFine - hWide) + 0.55 * smoothstep(0.42, 0.12, h0);
        float green  = saturate(hollow * lerp(0.5, 1.3, mottle));
        albedo = lerp(float3(0.150, 0.068, 0.024), float3(0.045, 0.150, 0.118), green);
        spec = lerp(float3(1.0, 0.56, 0.22), float3(0.06, 0.10, 0.09), green)
             * (0.16 * pow(NdH, 8.0) + 0.9 * pow(NdH, 48.0));
    }
    albedo = lerp(albedo, albedo * hue * 1.9, SourceColour);

    float3 col = albedo * (lampLin * lamp * 0.62 + fillLin * cavity * 1.2);
    col += spec * lampLin * shadow * pool * saturate(NdL * 0.8);
    col *= Material == 0 ? 0.62 : (Material == 1 ? 1.05 : 1.15);
    col = spLinearToSrgb(spTonemapACES(col * Exposure));
    float3 dry = videoTexture.SampleLevel(videoSampler, uv, 0).rgb;
    col = spLinearToSrgb(lerp(spSrgbToLinear(dry), spSrgbToLinear(col), EffectMix));
    return float4(saturate(spDither(col, input.pos.xy, 1.0 / 255.0)), 1.0);
}
