#include "ShaderCommon.h"

// ---------------------------------------------------------------------------
// Helical-scan tape signal model. The image is treated as a scanned signal:
//   RGB -> YIQ (composite domain)
//   luma: horizontal lowpass at the deck's TVL (VHS SP ~240), then FM
//         pre-emphasis overshoot (the classic edge halo/ringing)
//   chroma: "color-under" 629 kHz -> ~40 TVL lowpass, 2-line vertical
//         averaging, subcarrier delay, per-line phase (hue) noise
//   transport: per-line time-base error, slow tracking wave, head-switch band
//         at frame bottom, dropouts, line-correlated tape noise
//   levels: black lift, soft white knee, saturation loss
// Everything is computed in gamma space intentionally: the tape records the
// already-gamma-encoded video signal, so artifacts live in signal space.
// ---------------------------------------------------------------------------

struct VHSParams {
    float4 res;        // x: luma TVL  y: chroma TVL  z: ringing amt  w: ring radius px
    float4 timing;     // x: time  y: frame seed  z: interlace amt  w: unused
    float4 jitter;     // x: TBE amp px  y: line noise scale  z: wave amp px  w: wave speed
    float4 headswitch; // x: band height px  y: shift px  z: band noise  w: unused
    float4 noise;      // x: luma noise  y: chroma noise  z: dropout rate  w: dropout len px
    float4 color;      // x: saturation  y: hue error rad  z: chroma delay px  w: line avg
    float4 levels;     // x: black lift  y: white knee  z: unused  w: unused
};

inline float3 vhs_fetch(texture2d<float, access::sample> src, float2 uv) {
    float3 lin = src.sample(kBilinear, uv).rgb;
    return rgb_to_yiq(linear_to_srgb(max(lin, 0.0)));   // into signal space
}

kernel void k_vhs(texture2d<float, access::sample> src [[texture(0)]],
                  texture2d<float, access::write> dst [[texture(1)]],
                  constant VHSParams &p [[buffer(0)]],
                  uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) return;
    float2 outSize = float2(dst.get_width(), dst.get_height());
    float2 srcSize = float2(src.get_width(), src.get_height());
    float t = p.timing.x;
    float seed = p.timing.y;
    float line = float(gid.y);

    // --- transport errors shift where this scanline reads from ------------
    float tbe = (hash13(float3(line, floor(seed), 4.2)) - 0.5) * 2.0 * p.jitter.x;
    float wave = sin(line * 0.011 + t * p.jitter.w) * p.jitter.z;
    // head-switch band: the bottom lines come from the other head's timing
    float hsBand = smoothstep(outSize.y - p.headswitch.x, outSize.y - p.headswitch.x * 0.2, line);
    float hsShift = hsBand * (p.headswitch.y + (hash13(float3(floor(t * 30.0), 7.7, 1.0)) - 0.5) * 6.0);

    float xShift = tbe + wave + hsShift;
    float2 pix = float2(gid) + float2(xShift, 0.0) + 0.5;
    float2 uv = crop_uv(pix, outSize, srcSize);

    // one source pixel along the scanline, in uv
    float du = 1.0 / srcSize.x;

    // --- luma path: lowpass to deck bandwidth ------------------------------
    // TVL = resolvable lines per picture height; across the active width the
    // finest cycle spans (outSize.y / TVL * (4/3)) ... operationally:
    float lumaSigma = max(outSize.x / (p.res.x * 2.4), 0.4);
    float y = 0.0, wsum = 0.0;
    for (int i = -7; i <= 7; i++) {
        float x = float(i) * lumaSigma / 2.5;
        float w = exp(-0.5 * x * x / (lumaSigma * lumaSigma));
        y += vhs_fetch(src, uv + float2(x * du, 0)).x * w;
        wsum += w;
    }
    y /= wsum;

    // FM pre-emphasis ringing: overshoot against a wider average
    float yWide = 0.0; wsum = 0.0;
    for (int i = -4; i <= 4; i++) {
        float x = float(i) * p.res.w;
        float w = exp(-0.5 * float(i * i) / 4.0);
        yWide += vhs_fetch(src, uv + float2(x * du, 0)).x * w;
        wsum += w;
    }
    yWide /= wsum;
    y += (y - yWide) * p.res.z;

    // --- chroma path: color-under ------------------------------------------
    float chromaSigma = max(outSize.x / (p.res.y * 2.0), 2.0);
    float2 iq = 0.0; wsum = 0.0;
    float2 cuv = uv - float2(p.color.z * du, 0.0);       // subcarrier delay
    for (int i = -6; i <= 6; i++) {
        float x = float(i) * chromaSigma / 2.0;
        float w = exp(-0.5 * x * x / (chromaSigma * chromaSigma));
        float2 s = float2(x * du, 0.0);
        float3 a = vhs_fetch(src, cuv + s);
        // 2-line vertical averaging (chroma comb in the deck)
        float3 b = vhs_fetch(src, cuv + s + float2(0.0, p.color.w / srcSize.y));
        iq += mix(a.yz, (a.yz + b.yz) * 0.5, saturate(p.color.w)) * w;
        wsum += w;
    }
    iq /= wsum;

    // per-line chroma phase error -> hue wobble
    float ph = (vnoise(float2(line * 0.35, t * 3.0), seed) - 0.5) * 2.0 * p.color.y;
    float cs = cos(ph), sn = sin(ph);
    iq = float2(iq.x * cs - iq.y * sn, iq.x * sn + iq.y * cs) * p.color.x;

    // --- noise, dropouts, head-switch garbage -------------------------------
    // line-correlated tape noise: coarse along x, per-line
    float ln = vnoise(float2(float(gid.x) * 0.11, line), seed + 9.0) - 0.5;
    y += ln * p.noise.x * 2.0;
    y += (hash13(float3(float2(gid), seed)) - 0.5) * p.noise.x;      // fine snow
    iq += (float2(hash13(float3(float2(gid), seed + 3.0)),
                  hash13(float3(float2(gid), seed + 5.0))) - 0.5) * p.noise.y;

    // dropouts: rare bright horizontal streaks
    float dropGate = hash13(float3(line, floor(t * 30.0), seed + 13.0));
    if (dropGate < p.noise.z) {
        float startX = hash13(float3(line, seed, 2.0)) * outSize.x;
        float inDrop = smoothstep(0.0, 6.0, float(gid.x) - startX)
                     * smoothstep(p.noise.w, p.noise.w - 8.0, float(gid.x) - startX);
        y = mix(y, 0.95, saturate(inDrop * 1.5));
        iq *= 1.0 - inDrop;
    }

    // head-switch band tearing/noise
    if (hsBand > 0.0) {
        y += (hash13(float3(float2(gid), seed + 21.0)) - 0.5) * p.headswitch.z * hsBand;
        iq *= 1.0 - 0.6 * hsBand;
    }

    // --- levels --------------------------------------------------------------
    y = p.levels.x + y * (1.0 - p.levels.x);            // black lift
    float knee = p.levels.y;                             // soft white clip
    y = (y < knee) ? y : knee + (y - knee) / (1.0 + (y - knee) * 3.0);

    float3 rgb = saturate(yiq_to_rgb(float3(y, iq)));
    dst.write(float4(rgb, 1.0), gid);
}
