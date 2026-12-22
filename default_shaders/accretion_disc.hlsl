/*{
    "SHADER_TYPE": "generative",
    "DESCRIPTION": "A non-rotating black hole with a thin accretion disc, drawn by integrating light paths in the Schwarzschild metric. The far side of the disc is lensed into an arch above and below the shadow, and the thin photon ring at the shadow's edge is light that went round the hole before escaping. Each point of the disc takes the colour of a black body at its own temperature, shifted by its orbital speed and by gravity, so the side turning toward the camera is brighter and hotter. Brightness follows the third power of that temperature instead of the true fourth, which keeps the outer disc legible. Distances are in Schwarzschild radii, and the disc starts at 3, the innermost stable orbit.",
    "INPUTS": [
        {"NAME": "Centre",        "LABEL": "Centre",                  "TYPE": "point2d", "MIN": 0.0, "MAX": 1.0, "DEFAULT": [0.5, 0.5]},
        {"NAME": "Inclination",   "LABEL": "Height Above Disc (deg)", "TYPE": "float", "MIN": 1.0,   "MAX": 89.0,    "DEFAULT": 9.0,    "STEP": 0.1},
        {"NAME": "RollAngle",     "LABEL": "Roll (deg)",              "TYPE": "float", "MIN": -180.0,"MAX": 180.0,   "DEFAULT": -14.0,  "STEP": 0.1},
        {"NAME": "DiscTint",      "LABEL": "Disc Filter Colour",      "TYPE": "color", "DEFAULT": [1.0, 0.92, 0.86, 1.0]},
        {"NAME": "SkyColour",     "LABEL": "Sky Colour",              "TYPE": "color", "DEFAULT": [0.10, 0.22, 0.78, 1.0]},
        {"NAME": "CameraDist",    "LABEL": "Camera Distance (Rs)",    "TYPE": "float", "MIN": 12.0,  "MAX": 80.0,    "DEFAULT": 26.0,   "STEP": 0.1},
        {"NAME": "FieldOfView",   "LABEL": "Field of View (deg)",     "TYPE": "float", "MIN": 10.0,  "MAX": 90.0,    "DEFAULT": 34.0,   "STEP": 0.1},
        {"NAME": "CameraDrift",   "LABEL": "Camera Drift",            "TYPE": "float", "MIN": 0.0,   "MAX": 4.0,     "DEFAULT": 1.0,    "STEP": 0.01},
        {"NAME": "DiscOuter",     "LABEL": "Disc Outer Radius (Rs)",  "TYPE": "float", "MIN": 5.0,   "MAX": 24.0,    "DEFAULT": 13.0,   "STEP": 0.1},
        {"NAME": "DiscOpacity",   "LABEL": "Disc Opacity",            "TYPE": "float", "MIN": 0.0,   "MAX": 1.0,     "DEFAULT": 0.95,   "STEP": 0.01},
        {"NAME": "PeakTemp",      "LABEL": "Peak Temperature (K)",    "TYPE": "float", "MIN": 1500.0,"MAX": 15000.0, "DEFAULT": 2900.0, "STEP": 10.0},
        {"NAME": "Beaming",       "LABEL": "Doppler and Redshift",    "TYPE": "float", "MIN": 0.0,   "MAX": 1.0,     "DEFAULT": 1.0,    "STEP": 0.01},
        {"NAME": "Turbulence",    "LABEL": "Turbulence",              "TYPE": "float", "MIN": 0.0,   "MAX": 1.0,     "DEFAULT": 0.75,   "STEP": 0.01},
        {"NAME": "StreakScale",   "LABEL": "Streak Fineness",         "TYPE": "float", "MIN": 0.3,   "MAX": 3.0,     "DEFAULT": 1.0,    "STEP": 0.01},
        {"NAME": "OrbitSpeed",    "LABEL": "Orbit Speed",             "TYPE": "float", "MIN": 0.0,   "MAX": 3.0,     "DEFAULT": 0.6,    "STEP": 0.01},
        {"NAME": "GalaxyAmount",  "LABEL": "Galaxy Brightness",       "TYPE": "float", "MIN": 0.0,   "MAX": 3.0,     "DEFAULT": 1.0,    "STEP": 0.01},
        {"NAME": "StarAmount",    "LABEL": "Star Brightness",         "TYPE": "float", "MIN": 0.0,   "MAX": 3.0,     "DEFAULT": 0.8,    "STEP": 0.01},
        {"NAME": "Exposure",      "LABEL": "Exposure",                "TYPE": "float", "MIN": 0.1,   "MAX": 6.0,     "DEFAULT": 1.15,    "STEP": 0.01}
    ]
}*/

// Every orbit in the Schwarzschild metric is planar, so each ray is a scalar problem:
// u = 1/r obeys u'' = -u + 1.5 u^2 in the angle phi swept round the hole (Rs = 1). The
// disc plane cuts that orbital plane at known angles exactly half a turn apart, so the
// integrator lands on each crossing instead of searching for it, and the first, second
// and third images of the disc come out of one short RK4 loop.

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

static const float DISC_INNER = 3.0;     // innermost stable circular orbit, 6GM/c^2
static const float B_CRITICAL = 2.59808; // impact parameter of the photon sphere
static const int   MAX_IMAGES = 3;

// Value noise whose y axis wraps after `per` cells, so the disc closes on itself.
float ringNoise(float2 x, float per, float seed) {
    float2 i = floor(x);
    float2 f = x - i;
    f = f * f * (3.0 - 2.0 * f);
    float y0 = i.y - per * floor(i.y / per);
    float y1 = (y0 + 1.0 >= per) ? 0.0 : y0 + 1.0;
    float a = spHash12(float2(i.x,       y0) + seed);
    float b = spHash12(float2(i.x + 1.0, y0) + seed);
    float c = spHash12(float2(i.x,       y1) + seed);
    float d = spHash12(float2(i.x + 1.0, y1) + seed);
    return lerp(lerp(a, b, f.x), lerp(c, d, f.x), f.y);
}

// Gas streaked along its orbits. turn is the azimuth in turns, foot the pixel's radial
// footprint: octaves finer than it settle to their mean.
float discGas(float r, float turn, float foot, float seed) {
    float sum = 0.0, amp = 0.5;
    float fr = 1.25 * StreakScale, ft = max(round(9.0 * StreakScale), 2.0);
    [unroll]
    for (int i = 0; i < 5; ++i) {
        float keep = 1.0 - smoothstep(0.35, 1.0, fr * foot);
        // A slight trailing pitch: shear winds every eddy into a spiral
        float n = ringNoise(float2(r * fr, (turn + 0.05 * r) * ft), ft, seed + 17.0 * i);
        sum += amp * lerp(0.5, n, keep);
        amp *= 0.62;
        fr  *= 2.1;
        ft  *= 2.0;
    }
    return sum / 1.19;
}

// Planck's law at three primaries, scaled so that its brightest channel is 1.
float3 blackBody(float kelvin) {
    float3 lam = float3(0.612, 0.549, 0.465);
    float3 x   = 14388.0 / (lam * max(kelvin, 600.0));
    float3 b   = 1.0 / (lam * lam * lam * lam * lam * (exp(min(x, 60.0)) - 1.0));
    b /= max(max(b.r, max(b.g, b.b)), 1e-24);
    return b;
}

float3 skyLight(float3 d, float px, float3 skyLin) {
    // Stars live in the cells of a cube map, and are one pixel wide in the undeflected
    // sky, so lensing stretches them into arcs near the ring as it should
    float3 a = abs(d);
    float2 q; float face;
    if (a.x > a.y && a.x > a.z)  { q = d.yz / a.x; face = d.x > 0.0 ? 1.0 : 2.0; }
    else if (a.y > a.z)          { q = d.xz / a.y; face = d.y > 0.0 ? 3.0 : 4.0; }
    else                         { q = d.xy / a.z; face = d.z > 0.0 ? 5.0 : 6.0; }

    float3 col = 0.0;
    float cells = 22.0;
    [unroll]
    for (int k = 0; k < 3; ++k) {
        float2 g  = q * cells + face * 61.0;
        float2 id = floor(g);
        float2 h  = spHash22(id + 11.0 * k);
        float2 off = (g - id) - (0.2 + 0.6 * h);
        float  mag = spHash12(id * 1.37 + 5.0 + k);
        float  dist = length(off) / (cells * px * 1.1);
        // Few stars carry the sky: brightness follows the steep count of real magnitudes
        float  lum = 0.0025 / (1.004 - mag) * (1.0 - 0.27 * k) * smoothstep(0.55, 0.9, mag);
        float3 tint = blackBody(3000.0 + 9000.0 * h.x);
        col += tint * lum * exp(-min(dist * dist, 40.0));
        cells *= 1.9;
    }
    col *= StarAmount * 2.2;

    // The galaxy: a band with dark lanes, whose bending makes the lens visible
    float3 pole = normalize(float3(0.35, 0.80, 0.48));
    float  lat  = dot(d, pole);
    float2 w    = float2(atan2(dot(d, float3(0.81, -0.05, -0.58)), dot(d, float3(-0.47, 0.60, -0.65))), lat);
    float  n1   = noiseTexture.SampleLevel(noiseSampler, w * float2(0.15915, 0.45), 0).r;
    float  n2   = noiseTexture.SampleLevel(noiseSampler, w * float2(0.63662, 1.70) + 0.37, 0).r;
    float  band = exp(-lat * lat * 9.0) * saturate(0.35 + 1.3 * n1 * (0.4 + n2));
    float  lo   = lat + 0.10 * (n1 - 0.5);
    float  lane = 1.0 - 0.75 * exp(-lo * lo * 260.0);
    col += skyLin * GalaxyAmount * (0.012 + 0.20 * band * lane);
    return col;
}

// One camera ray. px is the angular size of a pixel.
float3 traceRay(float3 dir, float3 e1, float r0, float px, float3 skyLin, float3 tintLin) {
    float  cosA = dot(dir, e1);
    float3 tang = dir - cosA * e1;
    float  sinA = max(length(tang), 1e-5);
    float3 e2   = tang / sinA;

    // Static observer: local angles stretch by sqrt(1 - Rs/r) in the radial direction
    float lapse = sqrt(1.0 - 1.0 / r0);
    float u  = 1.0 / r0;
    float du = -u * cosA / sinA * lapse;
    float b  = r0 * sinA / lapse;

    // The photon runs opposite to the traced ray, hence the sign
    float Lz = -b * (e1.z * e2.x - e1.x * e2.z);

    float phi0 = atan2(-e1.y, e2.y);
    if (phi0 <= 0.0) phi0 += SP_PI;

    float  phiHit = phi0;
    float  phi = 0.0;
    float3 hit = 0.0;        // 1/r at each crossing
    float3 slope = 0.0;      // du/dphi there
    int    images = 0;
    bool   fell = false;

    [loop]
    for (int i = 0; i < 128; ++i) {
        float h  = 0.11;
        bool  onPlane = phi + h >= phiHit;
        if (onPlane) h = phiHit - phi;

        float k1v = -u + 1.5 * u * u;
        float ua  = u + 0.5 * h * du;
        float va  = du + 0.5 * h * k1v;
        float k2v = -ua + 1.5 * ua * ua;
        float ub  = u + 0.5 * h * va;
        float vb  = du + 0.5 * h * k2v;
        float k3v = -ub + 1.5 * ub * ub;
        float uc  = u + h * vb;
        float vc  = du + h * k3v;
        float k4v = -uc + 1.5 * uc * uc;
        float un  = u + h / 6.0 * (du + 2.0 * va + 2.0 * vb + vc);
        float vn  = du + h / 6.0 * (k1v + 2.0 * k2v + 2.0 * k3v + k4v);

        if (un >= 1.0) { fell = true; break; }
        if (un <= 0.0) { phi += h * u / max(u - un, 1e-6); break; }
        u = un; du = vn; phi += h;

        if (onPlane) {
            if (images == 0)      { hit.x = u; slope.x = du; }
            else if (images == 1) { hit.y = u; slope.y = du; }
            else                  { hit.z = u; slope.z = du; }
            images++;
            phiHit += SP_PI;
            if (images >= MAX_IMAGES) { fell = true; break; }
        }
    }

    float3 col = 0.0;
    float  through = 1.0;

    [loop]
    for (int j = 0; j < images; ++j) {
        float uh = (j == 0) ? hit.x : ((j == 1) ? hit.y : hit.z);
        float sh = (j == 0) ? slope.x : ((j == 1) ? slope.y : slope.z);
        float r  = 1.0 / max(uh, 1e-4);
        float ph = phi0 + SP_PI * j;
        float edge = smoothstep(DISC_INNER, DISC_INNER + 0.12, r)
                   * (1.0 - smoothstep(DiscOuter * 0.62, DiscOuter, r));
        if (edge > 0.0) {
            float cp = cos(ph), sp = sin(ph);
            float3 rad  = cp * e1 + sp * e2;
            float3 path = -sh * r * rad + (cp * e2 - sp * e1);
            float  graze = abs(path.y) / max(length(path), 1e-5);
            float  foot  = r0 * px / max(graze, 0.03);

            float omega = sqrt(0.5 / (r * r * r));
            float turn  = atan2(rad.x, rad.z) / SP_TAU;

            // Differential rotation would wind any fixed pattern up without limit, so two
            // copies are sheared for a while each and cross-faded while the other restarts
            float clock = time * OrbitSpeed / 26.0;
            float gas = 0.0;
            [unroll]
            for (int c = 0; c < 2; ++c) {
                float cyc = clock + 0.5 * c;
                float age = frac(cyc);
                float w   = 1.0 - abs(2.0 * age - 1.0);
                float wound = turn - omega * (age - 0.5) * 20.7;
                gas += w * discGas(r, wound, foot, 40.0 * c + 7.0 * fmod(floor(cyc), 64.0));
            }
            // Averaging two copies halves the contrast at the midpoint; put it back
            gas = saturate(0.5 + (gas - 0.5) * 2.6);
            float lump = lerp(0.6, gas * gas * gas * 2.6, Turbulence);

            // Emitted temperature of a disc with no torque at its inner edge, peak at 1
            float ir = DISC_INNER / r;
            float shape = pow(ir, 0.75) * pow(max(1.0 - sqrt(ir), 0.0), 0.25) / 0.488;
            float g = sqrt(max(1.0 - 1.5 / r, 1e-4)) / max(1.0 - omega * Lz, 0.05) / lapse;
            g = lerp(1.0, g, Beaming);

            // Colour is the shifted black body. Its brightness would go as the fourth power
            // of the shifted temperature; the third keeps the outer disc legible.
            float  tObs = max(shape * g, 0.0);
            float  lum  = tObs * tObs * tObs * (0.06 + 1.7 * lump);
            float3 emit = tintLin * blackBody(PeakTemp * tObs * (0.86 + 0.26 * lump)) * lum;

            float cover = DiscOpacity * saturate(edge * lerp(1.0, 0.45 + 1.1 * gas, Turbulence * smoothstep(3.0, DiscOuter, r)));
            col += through * cover * emit * 1.6;
            through *= 1.0 - cover;
        }
    }

    if (!fell && through > 0.003)
        col += through * skyLight(cos(phi) * e1 + sin(phi) * e2, px, skyLin);
    return col;
}

float4 main(PS_INPUT input) : SV_TARGET {
    float2 res = max(videoResolution, 1.0);
    float  focal = 1.0 / tan(radians(FieldOfView) * 0.5);
    float  px = 2.0 / (res.y * focal);
    float  r0 = CameraDist;

    float inc = radians(clamp(Inclination + 2.0 * CameraDrift * sin(time * 0.05), 0.5, 89.5));
    float az  = time * 0.006 * CameraDrift;
    float3 e1 = float3(cos(inc) * sin(az), sin(inc), cos(inc) * cos(az));
    float3 right = float3(cos(az), 0.0, -sin(az));
    float3 up    = cross(e1, right);
    float cr = cos(radians(RollAngle)), sr = sin(radians(RollAngle));
    float3 rr = cr * right + sr * up;
    float3 uu = cr * up - sr * right;

    float2 p = spAspectUV(input.uv - Centre + 0.5, res);
    p.y = -p.y;
    float3 skyLin  = spSrgbToLinear(SkyColour.rgb);
    float3 tintLin = spSrgbToLinear(DiscTint.rgb);

    // The images of the disc pile up exponentially toward the critical impact parameter,
    // so rays near it are supersampled and the rest are not
    float3 mid = normalize(p.x * rr + p.y * uu - focal * e1);
    float  bMid = r0 * length(cross(mid, e1)) / sqrt(1.0 - 1.0 / r0);
    float  ratio = bMid / B_CRITICAL;
    int    taps = (ratio > 0.99 && ratio < 1.03) ? 12 : (ratio > 0.93 && ratio < 1.22) ? 4 : 1;

    float3 col = 0.0;
    [loop]
    for (int s = 0; s < taps; ++s) {
        // Additive recurrence on the plastic number: even coverage at any tap count
        float2 jit = frac(0.5 + (s + 1.0) * float2(0.7548777, 0.5698403)) - 0.5;
        float2 ps = p + (taps == 1 ? 0.0 : 2.0 / res.y) * jit;
        float3 dir = normalize(ps.x * rr + ps.y * uu - focal * e1);
        // Averaged under a soft shoulder, or one hot tap decides the whole pixel
        float3 c = traceRay(dir, e1, r0, px, skyLin, tintLin) * Exposure;
        col += c / (1.0 + spLuma(c));
    }
    col /= float(taps);
    col /= max(1.0 - spLuma(col), 0.02);

    col = spLinearToSrgb(spTonemapACES(col));
    col = spDither(col, input.pos.xy, 1.0 / 255.0);
    return float4(saturate(col), 1.0);
}
