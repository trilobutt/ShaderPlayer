/*{
    "SHADER_TYPE": "generative",
    "DESCRIPTION": "Geometric strapwork built by the polygons-in-contact method: two straps cross at the middle of every edge of a tiling, at a chosen contact angle, and run on until they meet their neighbours. The straps are truly interlaced, each passing over and then under in turn. The contact angle drifts in a slow wave that spreads from the centre, so the stars open and close while every strap stays unbroken.",
    "INPUTS": [
        {"NAME": "Tiling",       "LABEL": "Tiling",                 "TYPE": "long",  "VALUES": [0, 1, 2], "LABELS": ["Dodecagon, hexagon, square", "Octagon, square", "Dodecagon, triangle"], "DEFAULT": 0},
        {"NAME": "ContactAngle", "LABEL": "Contact Angle (deg)",    "TYPE": "float", "MIN": 25.0, "MAX": 80.0,  "DEFAULT": 65.0, "STEP": 0.1},
        {"NAME": "AngleDrift",   "LABEL": "Angle Drift (deg)",      "TYPE": "float", "MIN": 0.0,  "MAX": 30.0,  "DEFAULT": 13.0, "STEP": 0.1},
        {"NAME": "DriftSpeed",   "LABEL": "Drift Speed",            "TYPE": "float", "MIN": 0.0,  "MAX": 4.0,   "DEFAULT": 1.0,  "STEP": 0.01},
        {"NAME": "StarColour",   "LABEL": "Star Colour",            "TYPE": "color", "DEFAULT": [0.74, 0.06, 0.05, 1.0]},
        {"NAME": "SecondColour", "LABEL": "Second Colour",          "TYPE": "color", "DEFAULT": [0.02, 0.52, 0.60, 1.0]},
        {"NAME": "GroundColour", "LABEL": "Ground Colour",          "TYPE": "color", "DEFAULT": [0.03, 0.08, 0.42, 1.0]},
        {"NAME": "StrapColour",  "LABEL": "Strap Colour",           "TYPE": "color", "DEFAULT": [0.94, 0.80, 0.50, 1.0]},
        {"NAME": "WaveSpread",   "LABEL": "Wave Spread",            "TYPE": "float", "MIN": 0.0,  "MAX": 2.0,   "DEFAULT": 0.35, "STEP": 0.01},
        {"NAME": "Zoom",         "LABEL": "Magnification",          "TYPE": "float", "MIN": 0.1,  "MAX": 5.0,   "DEFAULT": 1.0,  "STEP": 0.01},
        {"NAME": "TurnAngle",    "LABEL": "Rotation (deg)",         "TYPE": "float", "MIN": -180.0,"MAX": 180.0,"DEFAULT": 0.0,  "STEP": 0.1},
        {"NAME": "TurnSpeed",    "LABEL": "Rotation Speed (deg/s)", "TYPE": "float", "MIN": -10.0,"MAX": 10.0,  "DEFAULT": 0.35, "STEP": 0.01},
        {"NAME": "StrapWidth",   "LABEL": "Strap Width",            "TYPE": "float", "MIN": 0.02, "MAX": 0.22,  "DEFAULT": 0.095,"STEP": 0.001},
        {"NAME": "LightAngle",   "LABEL": "Lamp Direction (deg)",   "TYPE": "float", "MIN": -180.0,"MAX": 180.0,"DEFAULT": 128.0,"STEP": 0.1},
        {"NAME": "ReliefAmount", "LABEL": "Relief and Shadow",      "TYPE": "float", "MIN": 0.0,  "MAX": 2.0,   "DEFAULT": 1.0,  "STEP": 0.01},
        {"NAME": "SpotFalloff",  "LABEL": "Lamp Falloff",           "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,   "DEFAULT": 0.6,  "STEP": 0.01},
        {"NAME": "Exposure",     "LABEL": "Exposure",               "TYPE": "float", "MIN": 0.1,  "MAX": 5.0,   "DEFAULT": 1.0,  "STEP": 0.01}
    ]
}*/

// Every length is in tile edges. A pixel finds its polygon in closed form, then only the
// two straps that start at the nearest edge can reach it.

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

struct Polygon {
    float2 centre;
    float  sides;
    float  apothem;
    float  facing;     // direction of one edge midpoint
};

struct Strap {
    float  dist;       // to the centre line, unsigned
    float2 across;     // unit vector pointing away from the centre line
    float  inner;      // 1 on the polygon centre's side of the strap, 0 beyond it
};

struct Weave {
    Polygon poly;
    Strap   over;      // starts at the nearest edge midpoint, on top there
    Strap   under;     // ends at it, beneath
};

float2 polar(float a) { return float2(cos(a), sin(a)); }
float  cross2(float2 a, float2 b) { return a.x * b.y - a.y * b.x; }

static const float AP12 = 1.8660254;    // apothem of a dodecagon of unit side
static const float AP8  = 1.2071068;

float2 nearestHexLattice(float2 p, float pitch) {
    float2 cell = float2(pitch, pitch * 1.7320508);
    float2 a = cell * round(p / cell);
    float2 b = cell * (round(p / cell - 0.5) + 0.5);
    float2 da = p - a, db = p - b;
    return dot(da, da) < dot(db, db) ? a : b;
}

float polygonEdge(float2 q, float sides, float apothem, float facing) {
    float w = SP_TAU / sides;
    float a = atan2(q.y, q.x) - facing;
    a -= w * round(a / w);
    return length(q) * cos(a) - apothem;
}

Polygon locate(float2 p) {
    Polygon g;
    if (Tiling == 1) {
        float pitch = 2.0 * AP8;
        g.centre = pitch * round(p / pitch);
        g.sides = 8.0; g.apothem = AP8; g.facing = 0.0;
        float2 q = p - g.centre;
        if (polygonEdge(q, 8.0, AP8, 0.0) > 0.0) {
            g.centre += AP8 * float2(q.x < 0.0 ? -1.0 : 1.0, q.y < 0.0 ? -1.0 : 1.0);
            g.sides = 4.0; g.apothem = 0.5; g.facing = SP_PI * 0.25;
        }
        return g;
    }
    float pitch = Tiling == 0 ? 2.0 * AP12 + 1.0 : 2.0 * AP12;
    g.centre = nearestHexLattice(p, pitch);
    g.sides = 12.0; g.apothem = AP12; g.facing = 0.0;
    float2 q = p - g.centre;
    if (polygonEdge(q, 12.0, AP12, 0.0) > 0.0) {
        float a  = atan2(q.y, q.x);
        float a6 = SP_PI / 3.0 * round(a / (SP_PI / 3.0));
        float2 e = polar(a6);
        if (Tiling == 0 && abs(cross2(e, q)) < 0.5) {
            g.centre += e * pitch * 0.5;
            g.sides = 4.0; g.apothem = 0.5; g.facing = a6;
        } else {
            a6 = SP_PI / 3.0 * (round(a / (SP_PI / 3.0) - 0.5) + 0.5);
            g.centre += polar(a6) * pitch * 0.57735027;
            g.facing = a6 + SP_PI;
            g.sides   = Tiling == 0 ? 6.0 : 3.0;
            g.apothem = Tiling == 0 ? 0.8660254 : 0.28867513;
        }
    }
    return g;
}

// The angle belongs to the edge, so both polygons sharing it agree and the strap runs
// straight through. The wave is therefore a function of the edge midpoint alone.
float contactAt(float2 mid) {
    float phase = time * DriftSpeed * 0.16 - length(mid) * WaveSpread;
    return radians(clamp(ContactAngle + AngleDrift * sin(phase), 12.0, 86.0));
}

// The strap from edge midpoint a to the next one anticlockwise, b.
Strap strapBetween(float2 q, float2 centre, float a, float b, float apothem) {
    float2 ma = polar(a), mb = polar(b);
    float  ta = contactAt(centre + ma * apothem), tb = contactAt(centre + mb * apothem);
    float2 da =  cos(ta) * float2(-ma.y, ma.x) - sin(ta) * ma;
    float2 db = -cos(tb) * float2(-mb.y, mb.x) - sin(tb) * mb;
    float2 pa = ma * apothem, pb = mb * apothem;
    float  den = cross2(da, db);
    float  s   = cross2(pb - pa, db) / (abs(den) < 1e-4 ? 1e-4 : den);
    float2 bend = pa + da * s;

    // Each side of the bisector belongs to one arm, which mitres the bend
    float2 v   = q - bend;
    float2 bis = -(da + db);
    float2 arm = cross2(bis, v) * cross2(bis, -da) > 0.0 ? da : db;
    float  c   = cross2(arm, v);
    float  home = cross2(arm, -bend);

    Strap o;
    o.dist   = abs(c);
    o.across = float2(-arm.y, arm.x) * (c < 0.0 ? -1.0 : 1.0);
    o.inner  = c * home > 0.0 ? 1.0 : 0.0;
    return o;
}

Weave weaveAt(float2 p) {
    Weave w;
    w.poly = locate(p);
    float2 q = p - w.poly.centre;
    float  step_ = SP_TAU / w.poly.sides;
    float  i = round((atan2(q.y, q.x) - w.poly.facing) / step_);
    float  a = w.poly.facing + i * step_;
    w.over  = strapBetween(q, w.poly.centre, a, a + step_, w.poly.apothem);
    w.under = strapBetween(q, w.poly.centre, a - step_, a, w.poly.apothem);
    return w;
}

// Share of a pixel of width px covered by a band of half-width w, exactly.
float band(float d, float w, float px) {
    return saturate((clamp(d + 0.5 * px, -w, w) - clamp(d - 0.5 * px, -w, w)) / px);
}

// A lit strap: flat top, bevelled edges, a groove down the middle, dark outline.
float3 strapShade(Strap s, float px, float3 base, float3 L, float gloss) {
    float w = StrapWidth;
    float x = s.dist / w;
    float bevel = smoothstep(0.62, 0.80, x);
    float groove = band(s.dist, w * 0.13, px);
    float3 n = normalize(float3(s.across * (0.95 * bevel - 0.55 * groove * smoothstep(0.0, 0.1, x)) * ReliefAmount, 1.0));
    float dif = saturate(dot(n, L)) / max(L.z, 0.2);
    float3 h = normalize(L + float3(0.0, 0.0, 1.0));
    float spec = pow(saturate(dot(n, h)), 60.0) * gloss;
    float3 c = base * dif * (1.0 - 0.55 * groove) + spec;
    float rim = band(s.dist - w * 0.93, w * 0.09, px);
    return c * (1.0 - 0.88 * rim);
}

float4 main(PS_INPUT input) : SV_TARGET {
    float2 res = max(videoResolution, 1.0);
    float2 scr = spAspectUV(input.uv, res);
    scr.y = -scr.y;

    float zoom = 3.45 / Zoom;
    float px   = zoom * 2.0 / res.y;
    float rot  = radians(TurnAngle + fmod(time * TurnSpeed, 360.0));
    float2 rc  = polar(rot);
    float2 p   = zoom * float2(rc.x * scr.x - rc.y * scr.y, rc.y * scr.x + rc.x * scr.y);

    // The lamp stays put while the panel turns beneath it
    float2 l2s = polar(radians(LightAngle));
    float2 l2  = float2(rc.x * l2s.x - rc.y * l2s.y, rc.y * l2s.x + rc.x * l2s.y);
    float3 L   = normalize(float3(l2 * 0.95, 0.80));

    float3 starLin   = spSrgbToLinear(StarColour.rgb);
    float3 secondLin = spSrgbToLinear(SecondColour.rgb);
    float3 groundLin = spSrgbToLinear(GroundColour.rgb);
    float3 strapLin  = spSrgbToLinear(StrapColour.rgb);

    Weave w = weaveAt(p);
    float inStar = w.over.inner * w.under.inner;
    float d = min(w.over.dist, w.under.dist);

    // Tile fields. Every star is cut into nested stars by stepping inward from its straps,
    // with a gilded line at each step; the straps' own geometry shapes all of them.
    float big = w.poly.sides > 7.0 ? 1.0 : 0.0;
    // The panel has one centre, and its star is gilded
    float heart = length(w.poly.centre) < 0.1 ? 1.0 : 0.0;
    float inset = StrapWidth * 2.3;
    float3 tile;
    if (inStar > 0.5) {
        // The straps lean unevenly where the wave crosses a star, so the nested stars take
        // one angle for the whole polygon and stay regular
        float2 q  = p - w.poly.centre;
        float  st = SP_TAU / w.poly.sides;
        float  a  = atan2(q.y, q.x) - w.poly.facing;
        a = abs(a - st * round(a / st));
        float  tc = contactAt(w.poly.centre);
        float2 qr = length(q) * float2(cos(a), sin(a)) - float2(w.poly.apothem, 0.0);
        float  dr = max(-sin(tc) * qr.y - cos(tc) * qr.x, 0.0);
        float  ring = floor(dr / inset);
        float3 deepStar = lerp(starLin * 0.30, groundLin, 0.45);
        if (big > 0.5) {
            tile = ring < 0.5 ? starLin
                 : ring < 1.5 ? lerp(deepStar, strapLin * float3(1.05, 0.72, 0.30), heart)
                 : ring < 2.5 ? secondLin
                 : ring < 3.5 ? groundLin
                 : ring < 4.5 ? starLin : strapLin * float3(1.05, 0.72, 0.30);
        } else if (w.poly.sides > 5.0) {
            tile = ring < 0.5 ? secondLin : (ring < 1.5 ? secondLin * 0.35 : starLin);
        } else {
            tile = ring < 0.5 ? starLin * 0.8 : strapLin * float3(1.05, 0.72, 0.30);
        }
        float toStep = dr - inset * max(round(dr / inset), 1.0);
        tile = lerp(tile, strapLin * 0.95, band(toStep, StrapWidth * 0.17, px));
    } else {
        float fillet = band(d - inset * 0.86, StrapWidth * 0.16, px);
        float deep   = smoothstep(-0.5 * px, 0.5 * px, d - inset * 0.86);
        tile = lerp(groundLin, lerp(groundLin, secondLin, 0.72), deep);
        tile = lerp(tile, strapLin * 0.8, fillet);
    }

    // Glaze pools toward the middle of each tile and is never quite flat
    float2 across = w.over.dist < w.under.dist ? w.over.across : w.under.across;
    float  edge = exp(-max(d - StrapWidth, 0.0) * 22.0);
    float  ripA = noiseTexture.SampleLevel(noiseSampler, p * 0.09, 0).r;
    float  ripX = noiseTexture.SampleLevel(noiseSampler, p * 0.09 + float2(0.006, 0.0), 0).r - ripA;
    float  ripY = noiseTexture.SampleLevel(noiseSampler, p * 0.09 + float2(0.0, 0.006), 0).r - ripA;
    float3 nT = normalize(float3(-across * 0.38 * edge * ReliefAmount - float2(ripX, ripY) * 1.3, 1.0));
    float3 H  = normalize(L + float3(0.0, 0.0, 1.0));
    float  difT = saturate(dot(nT, L)) / L.z;
    float3 col = tile * difT * (0.80 + 0.40 * ripA) * (1.0 - 0.45 * edge)
               + 0.10 * pow(saturate(dot(nT, H)), 34.0);

    // The straps stand proud and the lamp is low, so each throws a hard shadow
    float  lift = StrapWidth * 0.95 * ReliefAmount;
    Weave  ws = weaveAt(p + l2 * lift);
    float  soft = max(px, StrapWidth * 0.10);
    float  sh = 1.0 - smoothstep(-soft, soft, min(ws.over.dist, ws.under.dist) - StrapWidth);
    float  shadeK = 0.80 * saturate(ReliefAmount);
    col *= 1.0 - shadeK * sh;

    // Beneath, then above. Near a crossing the upper strap also shades the lower.
    float covU = band(w.under.dist, StrapWidth, px);
    float covO = band(w.over.dist,  StrapWidth, px);
    float3 under = strapShade(w.under, px, strapLin, L, 0.35);
    float  shO   = 1.0 - smoothstep(-soft, soft * 2.0, ws.over.dist - StrapWidth * 1.02);
    float  gap   = 1.0 - smoothstep(StrapWidth, StrapWidth * 1.35, w.over.dist);
    under *= (1.0 - shadeK * shO * step(ws.over.dist, ws.under.dist + StrapWidth)) * (1.0 - 0.75 * gap);
    col = lerp(col, under, covU);
    col = lerp(col, strapShade(w.over, px, strapLin, L, 0.35), covO);

    // One lamp, aimed at the centre from its own side
    float2 fromLamp = scr - l2s * 0.35;
    float  r2 = dot(fromLamp, fromLamp);
    col *= lerp(1.0, 1.35 * exp(-0.85 * r2) + 0.04, SpotFalloff);

    col = spLinearToSrgb(spTonemapACES(col * Exposure * 1.25));
    col = spDither(col, input.pos.xy, 1.0 / 255.0);
    return float4(saturate(col), 1.0);
}
