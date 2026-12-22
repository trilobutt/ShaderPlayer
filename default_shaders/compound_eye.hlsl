/*{
  "DESCRIPTION": "Shows the footage as an apposition compound eye samples it. Each hexagonal facet points along its own axis and reports one averaged value from a Gaussian cone of the scene. Facet Angle sets the spacing between neighbouring axes and Acceptance Angle sets the width of each cone: wide cones blur the mosaic, narrow ones leave gaps and make fine detail twinkle. The dark pseudopupil marks the facets aimed at the observer, whose light is absorbed instead of returned, so it slides over the eye as the observer moves.",
  "INPUTS": [
    { "NAME": "FacetAngle",      "TYPE": "float", "DEFAULT": 1.1, "MIN": 0.4, "MAX": 6.0, "STEP": 0.05, "LABEL": "Facet Angle (deg)" },
    { "NAME": "AcceptanceAngle", "TYPE": "float", "DEFAULT": 1.1, "MIN": 0.2, "MAX": 10.0, "STEP": 0.05, "LABEL": "Acceptance Angle (deg)" },
    { "NAME": "SceneAngle",      "TYPE": "float", "DEFAULT": 110.0, "MIN": 30.0, "MAX": 170.0, "STEP": 1.0, "LABEL": "Scene Width (deg)" },
    { "NAME": "Curvature",       "TYPE": "float", "DEFAULT": 0.93, "MIN": 0.0, "MAX": 1.0, "STEP": 0.01, "LABEL": "Eye Curvature" },
    { "NAME": "LatticeTurn",     "TYPE": "float", "DEFAULT": 8.0, "MIN": -30.0, "MAX": 30.0, "STEP": 0.5, "LABEL": "Facet Row Angle (deg)" },
    { "NAME": "PigmentWidth",    "TYPE": "float", "DEFAULT": 0.16, "MIN": 0.0, "MAX": 0.6, "STEP": 0.01, "LABEL": "Pigment Width" },
    { "NAME": "PigmentColour",   "TYPE": "color", "DEFAULT": [0.13, 0.03, 0.025, 1.0], "LABEL": "Screening Pigment" },
    { "NAME": "PupilDepth",      "TYPE": "float", "DEFAULT": 0.95, "MIN": 0.0, "MAX": 1.0, "STEP": 0.01, "LABEL": "Pseudopupil Darkness" },
    { "NAME": "PupilAperture",   "TYPE": "float", "DEFAULT": 9.0, "MIN": 0.0, "MAX": 30.0, "STEP": 0.5, "LABEL": "Observer Aperture (deg)" },
    { "NAME": "PupilPosition",   "TYPE": "point2d", "DEFAULT": [0.5, 0.72], "MIN": 0.0, "MAX": 1.0, "STEP": 0.01, "LABEL": "Pseudopupil Position" },
    { "NAME": "PupilDrift",      "TYPE": "float", "DEFAULT": 0.12, "MIN": 0.0, "MAX": 0.5, "STEP": 0.01, "LABEL": "Observer Drift" },
    { "NAME": "DriftSpeed",      "TYPE": "float", "DEFAULT": 0.06, "MIN": 0.0, "MAX": 0.5, "STEP": 0.005, "LABEL": "Drift Speed (Hz)" },
    { "NAME": "AccessoryPupils", "TYPE": "float", "DEFAULT": 0.5, "MIN": 0.0, "MAX": 1.0, "STEP": 0.01, "LABEL": "Accessory Pseudopupils" },
    { "NAME": "LensGloss",       "TYPE": "float", "DEFAULT": 0.6, "MIN": 0.0, "MAX": 2.0, "STEP": 0.01, "LABEL": "Lens Gloss" },
    { "NAME": "LampAngle",       "TYPE": "float", "DEFAULT": 125.0, "MIN": 0.0, "MAX": 360.0, "STEP": 1.0, "LABEL": "Lamp Direction (deg)" },
    { "NAME": "CorneaColour",    "TYPE": "float", "DEFAULT": 0.4, "MIN": 0.0, "MAX": 1.0, "STEP": 0.01, "LABEL": "Corneal Interference" },
    { "NAME": "ColourGain",      "TYPE": "float", "DEFAULT": 1.2, "MIN": 0.0, "MAX": 2.0, "STEP": 0.01, "LABEL": "Colour" },
    { "NAME": "Exposure",        "TYPE": "float", "DEFAULT": 1.4, "MIN": 0.2, "MAX": 4.0, "STEP": 0.01, "LABEL": "Exposure" },
    { "NAME": "EffectMix",       "TYPE": "float", "DEFAULT": 1.0, "MIN": 0.0, "MAX": 1.0, "STEP": 0.01, "LABEL": "Mix with Footage" }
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

float2 rotate2(float2 p, float a) {
    float s = sin(a), c = cos(a);
    return float2(c * p.x - s * p.y, s * p.x + c * p.y);
}

// Centre of the unit-pitch hexagonal cell holding p. Two staggered rectangular lattices
// cover the plane, and the nearer candidate is the right one.
float2 hexCentre(float2 p) {
    const float2 r = float2(1.0, 1.7320508);
    float2 a = (floor(p / r) + 0.5) * r;
    float2 b = floor(p / r + 0.5) * r;
    float2 da = p - a, db = p - b;
    return dot(da, da) < dot(db, db) ? a : b;
}

// 0 at the centre of a unit-pitch hexagon, 0.5 on its edge.
float hexRadius(float2 l) {
    l = abs(l);
    return max(l.x, dot(l, float2(0.5, 0.8660254)));
}

// Thin transparent layers in the cornea reflect the wavelengths whose path difference is
// a whole number of waves; the path shortens with the angle of view. Path in micrometres.
float3 interference(float path) {
    return 0.5 + 0.5 * cos(SP_TAU * path / float3(0.65, 0.54, 0.45));
}

float4 main(PS_INPUT input) : SV_TARGET {
    float2 res    = max(videoResolution, 1.0);
    float  aspect = res.x / res.y;
    float  px     = 1.0 / res.y;
    float2 toUv   = float2(1.0 / aspect, 1.0);
    float2 q      = (input.uv - 0.5) / toUv;

    // The eye is a sphere whose limb touches the sides of the frame at full curvature.
    // Axes fan out with the surface normal, so equal steps of angle crowd together on
    // screen towards the limb.
    float  R     = 0.5 * aspect * lerp(4.0, 0.975, sqrt(Curvature));
    float  r     = length(q);
    float  sinT  = min(r / R, 0.9995);
    float  cosT  = sqrt(1.0 - sinT * sinT);
    float  edgeA = asin(min(0.5 * aspect / R, 0.999));
    float  fit   = 0.5 * aspect / edgeA;
    float2 qDir  = q / max(r, 1e-5);
    float2 s     = qDir * asin(sinT) * fit;       // footage position, frame heights
    float  degPerUnit = SceneAngle / aspect;
    float  pitch = FacetAngle / degPerUnit;

    // Footprint in facets. The mapping stretches without limit at the limb, so it is
    // taken from the derivative of the arcsine and never from screen differences.
    float w = px * fit / (R * cosT) / pitch;

    float  turn = radians(LatticeTurn);
    float2 g    = rotate2(s, turn) / pitch;
    float2 cen  = hexCentre(g);
    float2 l    = g - cen;
    float2 axis = rotate2(cen, -turn) * pitch;     // where this facet looks

    // One value per facet: a Gaussian cone of half-width AcceptanceAngle at half height.
    float sigma = max(AcceptanceAngle / degPerUnit / 2.355, 0.6 * px);
    float3 acc = 0.0;
    float wSum = 0.0;
    [unroll] for (int j = -3; j <= 3; ++j) {
        [unroll] for (int i = -3; i <= 3; ++i) {
            if (abs(i + j) <= 3) {
                float2 o = float2(i + 0.5 * j, 0.8660254 * j) * 0.68;
                float k = exp(-0.5 * dot(o, o));
                acc += k * fetchLinear((axis + o * sigma) * toUv + 0.5);
                wSum += k;
            }
        }
    }
    float3 seen = acc / wSum;
    seen = max(lerp(spLuma(seen).xxx, seen, ColourGain), 0.0);

    // Pseudopupil. A facet returns light to the observer except where its own receptor
    // lies on that line of sight, so the loss follows the acceptance function, widened by
    // the angle the observing lens subtends. The six accessory pupils are the receptors
    // of neighbouring rows seen off-axis through the same lens; their offset is the
    // facet pitch over the focal length, about 22 degrees here.
    float2 sway = PupilDrift * float2(sin(SP_TAU * DriftSpeed * time), 0.6 * sin(SP_TAU * DriftSpeed * 0.73 * time + 0.9));
    float2 look = (PupilPosition - 0.5) / toUv + sway;
    float2 dv   = rotate2(axis - look, turn) * degPerUnit;
    float  fwhm2 = AcceptanceAngle * AcceptanceAngle + PupilAperture * PupilAperture + 0.01;
    float  absorbed = exp(-min(2.77 * dot(dv, dv) / fwhm2, 40.0));
    float  ring = 0.0;
    [unroll] for (int n = 0; n < 6; ++n) {
        float a = n * SP_TAU / 6.0;
        float2 d6 = dv - 22.0 * float2(cos(a), sin(a));
        ring += exp(-min(2.77 * dot(d6, d6) / fwhm2, 40.0));
    }
    absorbed = saturate(PupilDepth * (absorbed + AccessoryPupils * 0.6 * ring));

    // Lens surface: each cornea is a shallow dome riding on the curve of the eye.
    float3 eyeN = float3(qDir * sinT, cosT);
    float2 lScreen = rotate2(l, -turn);
    float3 nrm = normalize(eyeN + float3(lScreen * 1.05, 0.0));
    float  lampA = radians(LampAngle);
    float3 L = normalize(float3(cos(lampA) * 0.62, -sin(lampA) * 0.62, 0.62));
    float3 H = normalize(L + float3(0.0, 0.0, 1.0));
    float  hot = smoothstep(0.988, 0.996, dot(nrm, H));
    float  sheen = pow(saturate(dot(normalize(eyeN + float3(lScreen * 0.35, 0.0)), H)), 14.0);
    float  fres = 0.03 + 0.6 * pow(1.0 - saturate(nrm.z), 5.0);

    float  jitter = spHash12(cen + 40.0) - 0.5;
    float  path = 1.62 * sqrt(1.0 - 0.41 * (1.0 - nrm.z * nrm.z)) + 0.05 * jitter;
    float3 film = interference(path) * 1.6;

    // Reflected colour is what the layers add, so the light they let through is only
    // lightly tinted by the complement.
    float3 through = lerp(1.0.xxx, 1.18 - 0.36 * film / 1.6, CorneaColour);
    film = lerp(1.0.xxx, film, CorneaColour);

    // A little more light leaves the middle of a lens than its rim, where the pigment
    // cup around the crystalline cone already cuts in.
    float  hr = hexRadius(l);
    float  dish = 1.0 - 0.42 * smoothstep(0.1, 0.5, hr);
    float3 pigment = spSrgbToLinear(PigmentColour.rgb);
    float3 caught = seen * through * (1.0 - 0.96 * absorbed);
    float3 body = pigment * 0.10 * (1.0 - absorbed);

    // The key models the globe. Facets on the lamp side also scatter a little of it back,
    // which is what carries the interference colour.
    float  key  = saturate(dot(eyeN, L));
    float  globe = lerp(0.30, 1.25, smoothstep(0.0, 0.95, key));
    float3 scatter = film * LensGloss * (0.055 * key * key + 0.10 * fres);
    float3 facet = (caught * dish + body + scatter * (1.0 - 0.8 * absorbed)) * globe;
    facet += LensGloss * film * hot * 0.8;

    float  wall = smoothstep(-max(w, 0.02), max(w, 0.02), hr - 0.5 * (1.0 - PigmentWidth));
    float3 wallCol = pigment * globe * (0.55 + LensGloss * sheen * 0.8);
    float  wallMean = 1.0 - (1.0 - PigmentWidth) * (1.0 - PigmentWidth);
    float3 fine = lerp(facet, wallCol, PigmentWidth > 0.001 ? wall : 0.0);

    // Facets under three pixels resolve to their mean before they can beat with the grid.
    float3 farCol = lerp((caught * 0.8 + body + scatter) * globe, wallCol, wallMean);
    float3 eye = lerp(fine, farCol, smoothstep(0.28, 0.6, w));

    // Limb: grazing facets are seen through more pigment, then the eye ends in cuticle.
    eye *= lerp(0.12, 1.0, smoothstep(0.0, 0.5, cosT));
    float  limb = R - r;
    float3 head = pigment * (0.05 + 0.5 * exp(-max(-limb, 0.0) * 60.0) * saturate(dot(qDir, L.xy) + 0.2));
    float3 col = lerp(head, eye, smoothstep(-px, px, limb));

    col = spLinearToSrgb(spTonemapACES(col * Exposure * 0.8));
    float3 dry = videoTexture.SampleLevel(videoSampler, input.uv, 0).rgb;
    col = spLinearToSrgb(lerp(spSrgbToLinear(dry), spSrgbToLinear(col), EffectMix));
    return float4(saturate(spDither(col, input.pos.xy, 1.0 / 255.0)), 1.0);
}
