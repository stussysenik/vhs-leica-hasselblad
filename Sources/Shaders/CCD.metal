#include "ShaderCommon.h"

// ---------------------------------------------------------------------------
// Early-2000s CCD compact pipeline:
//   linear sensor charge -> hard full-well clip with bloom into neighbors
//   vertical smear (interline CCD shift-register leakage from clipped columns,
//     fed by the shared blurred-highlights texture blurred vertically)
//   white balance bias -> punchy tone curve -> aggressive small-radius
//   unsharp mask (halos) -> chroma noise + blotchy chroma denoise ->
//   quantization/banding hint of the in-camera JPEG.
// ---------------------------------------------------------------------------

struct CCDParams {
    float4 sensor;  // x: clip level  y: bloom  z: smear strength  w: seed
    float4 proc;    // x: sharpen amt  y: sharpen radius px  z: saturation  w: contrast
    float4 noise;   // x: luma  y: chroma  z: chroma blur px  w: time
    float4 comp;    // x: banding levels  y: banding amt  z: unused  w: unused
    float4 wb;      // xyz: channel gains  w: unused
};

inline float3 ccd_tone(float3 c, float contrast) {
    // punchy consumer curve around mid-gray, then s-shaped shoulder
    c = 0.18 * pow(max(c / 0.18, 0.0), float3(contrast));
    return c / (1.0 + 0.35 * c);
}

kernel void k_ccd(texture2d<float, access::sample> src [[texture(0)]],
                  texture2d<float, access::sample> smearTex [[texture(1)]],
                  texture2d<float, access::write> dst [[texture(2)]],
                  constant CCDParams &p [[buffer(0)]],
                  uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) return;
    float2 outSize = float2(dst.get_width(), dst.get_height());
    float2 srcSize = float2(src.get_width(), src.get_height());
    float2 uv = crop_uv(float2(gid) + 0.5, outSize, srcSize);
    float seed = p.sensor.w;

    float3 c = max(src.sample(kBilinear, uv).rgb, 0.0);

    // full-well clip + bloom: clipped charge spills, tinting edges magenta-ish
    float clipLvl = p.sensor.x;
    float3 over = max(c - clipLvl, 0.0);
    float spill = dot(over, float3(1.0)) * p.sensor.y;
    c = min(c, clipLvl) + spill * float3(1.0, 0.75, 1.05);

    // vertical smear from clipped columns (shift-register leakage)
    float3 smear = smearTex.sample(kBilinear, uv).rgb;
    c += dot(smear, float3(0.333)) * p.sensor.z * float3(0.9, 0.95, 1.1);

    // white balance bias and tone
    c *= p.wb.xyz;
    c = ccd_tone(c, p.proc.w);

    // into display space for the "in-camera DSP" stages
    float3 s = linear_to_srgb(c);

    // aggressive unsharp mask, small radius -> halos
    float2 px = p.proc.y / srcSize;
    float3 blur = 0.0;
    blur += linear_to_srgb(max(src.sample(kBilinear, uv + float2(px.x, 0)).rgb, 0.0));
    blur += linear_to_srgb(max(src.sample(kBilinear, uv - float2(px.x, 0)).rgb, 0.0));
    blur += linear_to_srgb(max(src.sample(kBilinear, uv + float2(0, px.y)).rgb, 0.0));
    blur += linear_to_srgb(max(src.sample(kBilinear, uv - float2(0, px.y)).rgb, 0.0));
    blur *= 0.25;
    blur = ccd_tone(srgb_to_linear(blur) * p.wb.xyz, p.proc.w);
    blur = linear_to_srgb(blur);
    s += (s - blur) * p.proc.x;

    // sensor noise: fine luma + coarse blotchy chroma (post-denoise residue)
    float3 yiq = rgb_to_yiq(s);
    yiq.x += (hash13(float3(float2(gid), seed)) - 0.5) * p.noise.x;
    float2 cn = float2(vnoise(float2(gid) / p.noise.z, seed + 5.0),
                       vnoise(float2(gid) / p.noise.z, seed + 11.0)) - 0.5;
    yiq.yz += cn * p.noise.y;
    yiq.yz *= p.proc.z;

    // JPEG-ish banding: quantize luma in flat gradients, dither-free
    float levels = max(p.comp.x, 8.0);
    float qy = round(yiq.x * levels) / levels;
    yiq.x = mix(yiq.x, qy, p.comp.y);

    dst.write(float4(saturate(yiq_to_rgb(yiq)), 1.0), gid);
}

// Long vertical streak pass for CCD smear: runs on the quarter-res highlight
// texture, integrating clipped energy along the column (both directions,
// biased up like real smear readout).
kernel void k_smear(texture2d<float, access::sample> src [[texture(0)]],
                    texture2d<float, access::write> dst [[texture(1)]],
                    constant float4 &u0 [[buffer(0)]],   // x: reach (0..1 of height)
                    uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) return;
    float2 size = float2(dst.get_width(), dst.get_height());
    float2 uv = (float2(gid) + 0.5) / size;
    float3 acc = 0.0;
    const int N = 24;
    for (int i = -N; i <= N; i++) {
        float dy = float(i) / float(N) * u0.x;
        float w = 1.0 - abs(float(i)) / float(N + 1);
        acc += src.sample(kBilinear, uv + float2(0.0, dy)).rgb * w * w;
    }
    dst.write(float4(acc / float(N), 1.0), gid);
}
