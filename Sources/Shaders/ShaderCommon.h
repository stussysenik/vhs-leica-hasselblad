#ifndef SHADER_COMMON_H
#define SHADER_COMMON_H

#include <metal_stdlib>
using namespace metal;

// Shared inline helpers for all emulation kernels. Everything works in linear
// light; sRGB EOTF is applied only at the pipeline boundaries.

constexpr sampler kBilinear(coord::normalized, address::clamp_to_edge, filter::linear);

inline float3 srgb_to_linear(float3 c) {
    return select(pow((c + 0.055) / 1.055, 2.4), c / 12.92, c <= 0.04045);
}

inline float3 linear_to_srgb(float3 c) {
    c = max(c, 0.0);
    return select(1.055 * pow(c, 1.0 / 2.4) - 0.055, c * 12.92, c <= 0.0031308);
}

inline float3 rgb_to_yiq(float3 c) {
    return float3(dot(c, float3(0.299, 0.587, 0.114)),
                  dot(c, float3(0.5959, -0.2746, -0.3213)),
                  dot(c, float3(0.2115, -0.5227, 0.3112)));
}

inline float3 yiq_to_rgb(float3 y) {
    return float3(y.x + 0.956 * y.y + 0.619 * y.z,
                  y.x - 0.272 * y.y - 0.647 * y.z,
                  y.x - 1.106 * y.y + 1.703 * y.z);
}

inline float hash13(float3 p3) {
    p3 = fract(p3 * 0.1031);
    p3 += dot(p3, p3.zyx + 31.32);
    return fract((p3.x + p3.y) * p3.z);
}

inline float vnoise(float2 p, float seed) {
    float2 i = floor(p), f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    float a = hash13(float3(i, seed));
    float b = hash13(float3(i + float2(1, 0), seed));
    float c = hash13(float3(i + float2(0, 1), seed));
    float d = hash13(float3(i + float2(1, 1), seed));
    return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

// Zero-mean grain field, two octaves. `pitch` = clump size in pixels.
inline float grain_field(float2 pix, float pitch, float seed) {
    float n = vnoise(pix / pitch, seed) * 0.75
            + vnoise(pix / (pitch * 0.5), seed + 17.0) * 0.25;
    return (n - 0.5) * 2.0;
}

// Unit-variance-ish gaussian sample from hashes.
inline float gauss_noise(float3 p) {
    float u1 = max(hash13(p), 1e-4);
    float u2 = hash13(p + 101.7);
    return sqrt(-2.0 * log(u1)) * cos(6.2831853 * u2);
}

// Smooth max(0, x) with knee width k, numerically safe.
inline float softplus_k(float x, float k) {
    float t = x / k;
    return (t > 20.0) ? x : k * log(1.0 + exp(t));
}

// Map output pixel to the centered crop of the source matching out aspect.
inline float2 crop_uv(float2 pix, float2 outSize, float2 srcSize) {
    float outAspect = outSize.x / outSize.y;
    float srcAspect = srcSize.x / srcSize.y;
    float2 uv = pix / outSize;
    if (srcAspect > outAspect) uv.x = (uv.x - 0.5) * (outAspect / srcAspect) + 0.5;
    else                       uv.y = (uv.y - 0.5) * (srcAspect / outAspect) + 0.5;
    return uv;
}

#endif
