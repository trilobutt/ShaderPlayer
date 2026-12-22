/*{
    "SHADER_TYPE": "generative",
    "DESCRIPTION": "The opal silica skeleton of a spumellarian radiolarian under darkfield illumination. Three concentric shells, each a lattice of round pores in hexagonal frames, are tied together by radial beams that run out through the outer shell as three-bladed spines. The lattice is laid out on an icosahedron, so it carries the twelve five-sided frames that any closed net of hexagons must have, and a main spine stands on each. A split-colour stop lights the glass from two sides, and only edges that bend light into the lens are bright.",
    "INPUTS": [
        {"NAME": "LightColourA", "LABEL": "Left Light Colour",      "TYPE": "color", "DEFAULT": [1.0, 0.50, 0.08, 1.0]},
        {"NAME": "LightColourB", "LABEL": "Right Light Colour",     "TYPE": "color", "DEFAULT": [0.05, 0.62, 1.0, 1.0]},
        {"NAME": "FieldColour",  "LABEL": "Field Colour",           "TYPE": "color", "DEFAULT": [0.02, 0.03, 0.10, 1.0]},
        {"NAME": "LightAngle",   "LABEL": "Light Split Angle (deg)","TYPE": "float", "MIN": -180.0,"MAX": 180.0,"DEFAULT": 28.0, "STEP": 0.1},
        {"NAME": "Zoom",         "LABEL": "Magnification",          "TYPE": "float", "MIN": 0.4,  "MAX": 4.0,  "DEFAULT": 1.0,  "STEP": 0.01},
        {"NAME": "SpinSpeed",    "LABEL": "Rotation Speed",         "TYPE": "float", "MIN": -4.0, "MAX": 4.0,  "DEFAULT": 1.0,  "STEP": 0.01},
        {"NAME": "TiltAngle",    "LABEL": "Tilt (deg)",             "TYPE": "float", "MIN": -90.0,"MAX": 90.0, "DEFAULT": 18.0, "STEP": 0.1},
        {"NAME": "PoreRows",     "LABEL": "Pore Rows per Facet",    "TYPE": "long",  "VALUES": [2, 3, 4, 5, 6, 8], "LABELS": ["2", "3", "4", "5", "6", "8"], "DEFAULT": 5},
        {"NAME": "PoreSize",     "LABEL": "Pore Size",              "TYPE": "float", "MIN": 0.3,  "MAX": 0.95, "DEFAULT": 0.72, "STEP": 0.01},
        {"NAME": "FrameRelief",  "LABEL": "Frame Relief",           "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "DEFAULT": 0.6,  "STEP": 0.01},
        {"NAME": "SpineLength",  "LABEL": "Spine Length",           "TYPE": "float", "MIN": 0.0,  "MAX": 2.0,  "DEFAULT": 1.15, "STEP": 0.01},
        {"NAME": "Breakage",     "LABEL": "Broken Opening",         "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "DEFAULT": 0.55, "STEP": 0.01},
        {"NAME": "GlassClarity", "LABEL": "Glass Clarity",          "TYPE": "float", "MIN": 0.0,  "MAX": 1.0,  "DEFAULT": 0.42, "STEP": 0.01},
        {"NAME": "Exposure",     "LABEL": "Exposure",               "TYPE": "float", "MIN": 0.1,  "MAX": 5.0,  "DEFAULT": 1.0,  "STEP": 0.01},
        {"NAME": "EdgeSamples",  "LABEL": "Edge Samples",           "TYPE": "long",  "VALUES": [1, 2, 4, 8], "LABELS": ["1 (fastest)", "2", "4", "8 (final render)"], "DEFAULT": 2}
    ]
}*/

// Five mirror folds take any direction into one of the 120 identical wedges of an
// icosahedron. The pore lattice, the beams, and the spines are described once in that
// wedge, and its mirrors make every seam continuous.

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

static const float3 MIRROR = float3(-0.5, -0.809017, 0.309017);
static const float3 AXIS5  = float3(0.525731, 0.0, 0.850651);   // through a vertex
static const float3 AXIS3  = float3(0.0, 0.356822, 0.934172);   // through a facet
static const float3 AXIS2  = float3(0.0, 0.0, 1.0);             // through an edge
static const float R_OUTER = 1.0;
static const float R_MIDDLE = 0.56;
static const float R_INNER = 0.27;
static const int   MAX_LAYERS = 9;

// Where the shell is broken open, turned to the viewer at the start of the clip
static const float3 BREAK_DIR = float3(0.2447, 0.1636, 0.9557);

float smin(float a, float b, float k) {
    float h = max(k - abs(a - b), 0.0) / k;
    return min(a, b) - h * h * k * 0.25;
}
float smax(float a, float b, float k) { return -smin(-a, -b, k); }

float3 foldIcosa(float3 p) {
    [unroll]
    for (int i = 0; i < 5; ++i) {
        p.xy = abs(p.xy);
        p -= 2.0 * min(0.0, dot(p, MIRROR)) * MIRROR;
    }
    return p;
}

// Lattice coordinates on the flat facet: distance from the nearest pore centre (x) and
// from the nearest hexagon edge (y), both in units of the pore spacing.
float2 poreLattice(float3 dir, float rows) {
    float3 q = dir / max(dot(dir, AXIS3), 0.2);
    float3 vtx = AXIS5 / dot(AXIS5, AXIS3);
    float3 mid = AXIS2 / dot(AXIS2, AXIS3);
    float3 ex  = normalize(mid - vtx);
    float3 ey  = cross(AXIS3, ex);
    float3 rel = q - vtx;
    float  pitch = 2.0 * length(mid - vtx) / rows;
    float2 h = float2(dot(rel, ex), dot(rel, ey)) / pitch;

    const float2 cell = float2(1.0, 1.7320508);
    float2 a = h - cell * round(h / cell);
    float2 b = h - cell * (round(h / cell - 0.5) + 0.5);
    float2 c = dot(a, a) < dot(b, b) ? a : b;
    c = abs(c);
    return float2(length(c), 0.5 - max(c.x, dot(c, float2(0.5, 0.8660254))));
}

// Three blades on every main spine, -1 in the grooves and 1 on the crests. The mirrors at
// a five-fold axis would force five, so this is measured on the unfolded position.
float spineRidge(float3 p) {
    float3 a = abs(p);
    float3 sg = float3(p.x < 0.0 ? -1.0 : 1.0, p.y < 0.0 ? -1.0 : 1.0, p.z < 0.0 ? -1.0 : 1.0);
    float d1 = dot(a.xz, float2(0.525731, 0.850651));
    float d2 = dot(a.yx, float2(0.525731, 0.850651));
    float d3 = dot(a.zy, float2(0.525731, 0.850651));
    float3 ax, side;
    if (d1 > d2 && d1 > d3) { ax = float3(0.525731, 0.0, 0.850651) * sg; side = float3(0.0, 1.0, 0.0); }
    else if (d2 > d3)       { ax = float3(0.850651, 0.525731, 0.0) * sg; side = float3(0.0, 0.0, 1.0); }
    else                    { ax = float3(0.0, 0.850651, 0.525731) * sg; side = float3(1.0, 0.0, 0.0); }
    float2 q = float2(dot(p, side), dot(p, cross(ax, side)));
    // cos(3a) from cos(a) without the trigonometry
    float c = q.x * rsqrt(max(dot(q, q), 1e-10));
    return c * (4.0 * c * c - 3.0);
}

// A perforated shell. scale turns lattice units into lengths at this radius.
// boss is the clearance from any beam that needs solid silica to stand on.
float shellField(float r, float2 lat, float radius, float scale, float thick, float boss) {
    float crest = saturate(1.0 - lat.y / 0.16);
    float wall  = abs(r - radius) - thick * (1.0 - 0.45 * FrameRelief + 1.1 * FrameRelief * crest * crest);
    float hole  = max((lat.x - PoreSize * 0.5) * scale, boss);
    return smax(wall, -hole, thick * 0.9);
}

float map(float3 p) {
    float r = length(p);
    float reach = R_OUTER + SpineLength + 0.05;
    float3 f = foldIcosa(p);
    float3 dir = f / max(r, 1e-4);

    float rows = float(PoreRows);
    float pitch = 0.7639320 * 2.0 * 0.5 / rows * 1.27;       // mean angular pore spacing
    float2 lat = poreLattice(dir, rows);

    // Main beams on the five-fold axes, grown out of the innermost shell
    float  along = dot(f, AXIS5);
    float3 perp  = f - along * AXIS5;
    float  rad   = length(perp);
    float  outer = saturate((along - R_OUTER) / max(SpineLength, 1e-3));
    float  girth = along < R_OUTER ? 0.016 + 0.010 * smoothstep(R_MIDDLE, R_OUTER, along)
                                   : 0.075 * (1.0 - outer) * (1.0 - 0.55 * outer) + 0.0015;
    float  blade = 1.0 + 0.42 * spineRidge(p) * smoothstep(R_OUTER, R_OUTER + 0.12, along);
    float  beam = max((rad - girth * blade) * 0.70, max(R_INNER - along, along - R_OUTER - SpineLength));

    // By-spines on the facet centres, short and round
    float  along3 = dot(f, AXIS3);
    float  rad3   = length(f - along3 * AXIS3);
    float  o3     = saturate((along3 - R_OUTER) / max(SpineLength * 0.34, 1e-3));
    beam = min(beam, max((rad3 - 0.026 * (1.0 - o3) - 0.001) * 0.9, max(R_MIDDLE - along3, along3 - R_OUTER - SpineLength * 0.34)));

    // A beam that arrives at a pore closes it. The vertices always hold a pore; a facet
    // centre holds one only when the row count divides by three.
    float k = 0.55 * pitch;
    bool  third = PoreRows == 3 || PoreRows == 6;
    float boss = max(k * r - rad, third ? k * r - rad3 : -1.0);
    float res = shellField(r, lat, R_OUTER, pitch * R_OUTER, 0.017, boss);
    // Something broke this specimen open: the outer shells stop at a rough edge
    float2 lat2 = poreLattice(dir, max(rows - 2.0, 1.0));
    float  mid  = shellField(r, lat2, R_MIDDLE, pitch * rows / max(rows - 2.0, 1.0) * R_MIDDLE, 0.013, 0.9 * k * r - rad);
    if (Breakage > 0.0) {
        float cut = dot(p, BREAK_DIR) - lerp(1.12, 0.12, Breakage);
        cut += 0.07 * (sin(p.x * 9.0 + 1.0) * sin(p.y * 11.0) + 0.7 * sin(p.z * 17.0 + p.x * 5.0));
        res = smax(res, cut, 0.012);
        mid = smax(mid, cut - 0.30, 0.012);
        beam = max(beam, min(cut - 0.05, along - R_OUTER * 0.7));
    }
    res = min(res, mid);
    float2 lat1 = poreLattice(dir, 2.0);
    res = min(res, shellField(r, lat1, R_INNER, 0.485 * R_INNER, 0.012, -1.0));
    res = smin(res, beam, 0.022);
    return max(res, r - reach);
}

float3 normalAt(float3 p, float h) {
    const float2 k = float2(1.0, -1.0);
    float3 n = k.xyy * map(p + k.xyy * h) + k.yyx * map(p + k.yyx * h)
             + k.yxy * map(p + k.yxy * h) + k.xxx * map(p + k.xxx * h);
    return n * rsqrt(max(dot(n, n), 1e-12));
}

float3 render(float2 scr, float2 res, float3x3 rot) {
    float focal = 4.9 * Zoom;
    float px    = 2.0 / (res.y * focal);
    float dist  = 7.0;
    float3 ro = float3(0.0, 0.0, dist);
    float3 rd = normalize(float3(scr, -focal));

    float3 linA = spSrgbToLinear(LightColourA.rgb);
    float3 linB = spSrgbToLinear(LightColourB.rgb);
    float3 field = spSrgbToLinear(FieldColour.rgb);
    float2 split = float2(cos(radians(LightAngle)), sin(radians(LightAngle)));

    // Darkfield: the stop blocks the direct beam, so the empty field is the stop's colour
    float3 col = field * (1.0 - 0.55 * saturate(dot(scr, scr) * 0.35));

    float R = R_OUTER + SpineLength + 0.06;
    float b = dot(ro, rd);
    float disc = b * b - dot(ro, ro) + R * R;
    if (disc > 0.0) {
        float root = sqrt(disc);
        float t = -b - root, tEnd = -b + root;
        float3 lo = mul(rot, ro), ld = mul(rot, rd);
        float3 glow = 0.0;
        float  through = 1.0;
        int    layers = 0;
        bool   inside = false;

        // March straight on through the glass, collecting light at every surface crossed
        [loop]
        for (int i = 0; i < 170; ++i) {
            float3 p = lo + ld * t;
            float  h = map(p);
            float  eps = px * dist * 0.35;
            if (!inside && h < eps) {
                float3 n  = normalAt(p, px * dist * 0.8);
                float3 nv = mul(n, rot);                          // back to the view frame
                float  ndv = saturate(dot(nv, -rd));
                // Oblique light only reaches the lens where the surface is steep to the view
                float  steep = 1.0 - ndv;
                float  edge  = steep * steep * (0.35 + 1.9 * steep * steep);
                float  side  = dot(nv.xy, -split);
                float  wA = smoothstep(-0.15, 0.85, side), wB = smoothstep(-0.15, 0.85, -side);
                float3 lit = linA * wA * 4.6 + linB * wB * 4.6 + (linA + linB) * 0.10;
                // A tight glint where a rounded strut faces its lamp
                float3 hA = normalize(float3(-split, 0.55)), hB = normalize(float3(split, 0.55));
                float  gA = pow(saturate(dot(nv, hA)), 60.0), gB = pow(saturate(dot(nv, hB)), 60.0);
                // Depth: the far side of the skeleton is dimmer and sinks into the field
                float  depth = saturate((dist + R_OUTER - t) / (2.0 * R_OUTER));
                float  fade  = lerp(0.07, 1.0, depth * depth);
                glow += through * fade * (lit * edge + linA * gA * 3.0 + linB * gB * 3.0);
                glow += through * fade * 0.022 * (linA + linB);
                through *= lerp(0.12, 0.80, GlassClarity) * lerp(1.0, 0.6, steep);
                inside = true;
                layers++;
                if (layers >= MAX_LAYERS || through < 0.02) break;
            }
            if (inside && h > eps * 1.5) inside = false;
            t += max(abs(h) * 0.72, eps * (inside ? 1.6 : 0.8));
            if (t > tEnd) break;
        }
        col = col * through + glow * 1.25;
    }
    return spTonemapACES(col * Exposure);
}

float4 main(PS_INPUT input) : SV_TARGET {
    float2 res = max(videoResolution, 1.0);
    float2 scr = spAspectUV(input.uv, res);
    scr.y = -scr.y;

    float yaw = time * SpinSpeed * 0.055 + 0.4;
    float tilt = radians(TiltAngle);
    float cy = cos(yaw), sy = sin(yaw), ct = cos(tilt), st = sin(tilt);
    // Rows are the specimen's axes seen from the view frame
    float3x3 rotY = float3x3(cy, 0.0, -sy,  0.0, 1.0, 0.0,  sy, 0.0, cy);
    float3x3 rotX = float3x3(1.0, 0.0, 0.0,  0.0, ct, -st,  0.0, st, ct);
    float3x3 rot  = mul(rotY, rotX);
    float3 col = 0.0;
    int taps = EdgeSamples;
    [loop]
    for (int s = 0; s < taps; ++s) {
        float2 jit = frac(0.5 + s * float2(0.7548777, 0.5698403)) - 0.5;
        col += render(scr + jit * 2.0 / res.y, res, rot);
    }
    col = spLinearToSrgb(col / max(float(taps), 1.0));
    col = spDither(col, input.pos.xy, 1.0 / 255.0);
    return float4(saturate(col), 1.0);
}
