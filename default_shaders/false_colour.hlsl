/*{
    "SHADER_TYPE": "video",
    "DESCRIPTION": "Exposure instrument. Encoded luma is sorted into named bands and painted in reference colours (purple clipped blacks, blue underexposed, cyan shadows, yellow highlights, orange overexposed, red clipped whites), while midtones stay a plain monochrome picture so the subject can still be recognised. The key along the bottom is a 0 to 100 scale in the same colours, marked at each band edge. Exposure offsets the signal by up to three stops before analysis; Blend fades back to the untouched frame.",
    "INPUTS": [
        {"NAME": "Blend",    "LABEL": "Blend",    "TYPE": "float",
         "MIN": 0.0, "MAX": 1.0, "STEP": 0.01, "DEFAULT": 1.0},
        {"NAME": "Exposure", "LABEL": "Exposure (stops)", "TYPE": "float",
         "MIN": -3.0, "MAX": 3.0, "STEP": 0.1, "DEFAULT": 0.0},
        {"NAME": "ShowKey",  "LABEL": "Show Key", "TYPE": "bool", "DEFAULT": true}
    ]
}*/

// Band edges, in encoded luma (IRE / 100):
//   Purple  - clipped blacks  (< 0.01)
//   Blue    - underexposed    (< 0.15)
//   Cyan    - shadows         (< 0.25)
//   Mono    - midtones        (< 0.65)
//   Yellow  - highlights      (< 0.75)
//   Orange  - overexposed     (< 0.95)
//   Red     - clipped whites  (>= 0.95)
//
// This is an instrument, so most of the usual finish is deliberately absent:
//   - The band edges stay hard. "Which side of the line is this pixel on" has to
//     have one answer, and a filtered edge replaces it with a gradient.
//   - No tonemap and no dither. Both move code values, and the code value is the
//     measurement.
//   - The band test runs on the encoded signal, because the edges are levels on the
//     signal as recorded and not scene radiance.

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

static const float kEdges[6] = { 0.01, 0.15, 0.25, 0.65, 0.75, 0.95 };

float3 falseColour(float luma) {
    if (luma < kEdges[0]) return float3(0.5, 0.0, 0.5);
    if (luma < kEdges[1]) return float3(0.0, 0.0, 1.0);
    if (luma < kEdges[2]) return float3(0.0, 0.5, 0.5);
    if (luma < kEdges[3]) return luma.xxx;   // the one neutral band, so it cannot be misread
    if (luma < kEdges[4]) return float3(1.0, 1.0, 0.0);
    if (luma < kEdges[5]) return float3(1.0, 0.5, 0.0);
    return float3(1.0, 0.0, 0.0);
}

// 3x5 digits, one bit per dot, top left in bit 14.
static const uint kDigits[10] = { 0x7B6F, 0x2C97, 0x73E7, 0x73CF, 0x5BC9,
                                  0x79CF, 0x79EF, 0x7249, 0x7BEF, 0x7BCF };

bool digitDot(uint value, int2 dotPos) {
    if (dotPos.x < 0 || dotPos.x > 2 || dotPos.y < 0 || dotPos.y > 4) return false;
    return ((kDigits[value] >> (uint)(14 - (dotPos.y * 3 + dotPos.x))) & 1u) != 0u;
}

float4 main(PS_INPUT input) : SV_TARGET {
    float4 col = videoTexture.Sample(videoSampler, input.uv);

    // A stop is a doubling of light, so the offset is applied in linear light and the
    // result re-encoded.
    float3 exposed = col.rgb;
    if (abs(Exposure) > 1e-4) {
        exposed = spLinearToSrgb(spSrgbToLinear(col.rgb) * exp2(Exposure));
    }

    float3 fc = falseColour(spLuma(saturate(exposed)));

    if (ShowKey) {
        // Whole pixels throughout, so the digits stay crisp at any output size.
        float  dotPx  = max(floor(videoResolution.y / 270.0), 1.0);
        float2 pix    = floor(input.uv * videoResolution);
        float  barW   = floor(videoResolution.x * 0.6);
        float2 origin = float2(floor((videoResolution.x - barW) * 0.5),
                               videoResolution.y - 16.0 * dotPx);
        float2 k      = pix - origin;          // k.y runs down from the top of the bar
        float  pad    = 3.0 * dotPx;

        if (k.x >= -pad && k.x < barW + pad && k.y >= -8.0 * dotPx - pad && k.y < 7.0 * dotPx + pad) {
            fc = float3(0.0, 0.0, 0.0);
            if (k.x >= 0.0 && k.x < barW && k.y >= 0.0 && k.y < 7.0 * dotPx) {
                fc = falseColour((k.x + 0.5) / barW);
            }
            [unroll] for (int i = 0; i < 6; i++) {
                uint  ire  = (uint)round(kEdges[i] * 100.0);
                float at   = floor(kEdges[i] * barW);
                int2  d    = int2(floor(float2(k.x - at, k.y + 7.0 * dotPx) / dotPx));
                bool  lit;
                if (ire > 9u) {
                    d.x += 3;                  // two digits and a gap are seven dots wide
                    lit = digitDot(ire / 10u, d) || digitDot(ire % 10u, d - int2(4, 0));
                } else {
                    d.x += 1;
                    lit = digitDot(ire, d);
                }
                if (lit) fc = float3(1.0, 1.0, 1.0);
            }
        }
    }

    return float4(lerp(col.rgb, fc, Blend), 1.0);
}
