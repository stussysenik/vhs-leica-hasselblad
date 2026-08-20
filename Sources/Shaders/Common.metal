#include "ShaderCommon.h"

// ---------------------------------------------------------------------------
// Boundary + utility kernels: linearize, highlight extract, blur chain, present
// ---------------------------------------------------------------------------

// u0: x = exposure gain (2^EV), y = useTestCard flag, z = time, w = frame seed
kernel void k_linearize(texture2d<float, access::sample> src [[texture(0)]],
                        texture2d<float, access::write> dst [[texture(1)]],
                        constant float4 &u0 [[buffer(0)]],
                        uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) return;
    float2 size = float2(dst.get_width(), dst.get_height());
    float2 uv = (float2(gid) + 0.5) / size;

    float3 rgb;
    if (u0.y > 0.5) {
        // Procedural test card (simulator has no camera): ramp, bars, skin
        // patches, zone plate, and a hot highlight for halation/bloom/smear.
        float2 p = uv;
        if (p.y < 0.18) {
            rgb = srgb_to_linear(float3(p.x));
        } else if (p.y < 0.36) {
            int i = clamp(int(p.x * 8.0), 0, 7);
            const float3 bars[8] = {
                float3(1,1,1), float3(1,1,0), float3(0,1,1), float3(0,1,0),
                float3(1,0,1), float3(1,0,0), float3(0,0,1), float3(0.03,0.03,0.03)
            };
            rgb = srgb_to_linear(bars[i]);
        } else if (p.y < 0.5) {
            int i = clamp(int(p.x * 6.0), 0, 5);
            const float3 sk[6] = {
                float3(0.94,0.78,0.67), float3(0.78,0.57,0.44), float3(0.55,0.36,0.26),
                float3(0.18,0.18,0.18), float3(0.45,0.45,0.45), float3(0.90,0.90,0.90)
            };
            rgb = srgb_to_linear(sk[i]);
        } else {
            float2 q = (p - float2(0.5, 0.75)) * size / 3.0;
            rgb = srgb_to_linear(float3(0.5 + 0.5 * sin(dot(q, q) * 0.05)));
            float d = length((p - float2(0.82, 0.72)) * size);
            rgb += smoothstep(26.0, 4.0, d) * 8.0;
        }
    } else {
        rgb = srgb_to_linear(src.sample(kBilinear, uv).rgb);
    }
    dst.write(float4(rgb * u0.x, 1.0), gid);
}

// u0: x = threshold (linear), y = knee softness
kernel void k_highlights(texture2d<float, access::sample> src [[texture(0)]],
                         texture2d<float, access::write> dst [[texture(1)]],
                         constant float4 &u0 [[buffer(0)]],
                         uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) return;
    float2 uv = (float2(gid) + 0.5) / float2(dst.get_width(), dst.get_height());
    float3 c = src.sample(kBilinear, uv).rgb;
    float l = dot(c, float3(0.2126, 0.7152, 0.0722));
    float g = smoothstep(u0.x, u0.x + max(u0.y, 1e-3), l);
    dst.write(float4(c * g, 1.0), gid);
}

// Separable gaussian, quarter-res chain. u0.x = sigma in px.
kernel void k_blur_h(texture2d<float, access::sample> src [[texture(0)]],
                     texture2d<float, access::write> dst [[texture(1)]],
                     constant float4 &u0 [[buffer(0)]],
                     uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) return;
    float2 size = float2(dst.get_width(), dst.get_height());
    float sigma = max(u0.x, 0.5);
    float3 acc = 0.0; float wsum = 0.0;
    for (int i = -12; i <= 12; i++) {
        float x = float(i) * sigma / 4.0;
        float w = exp(-0.5 * (x * x) / (sigma * sigma));
        acc += src.sample(kBilinear, (float2(gid) + 0.5 + float2(x, 0)) / size).rgb * w;
        wsum += w;
    }
    dst.write(float4(acc / wsum, 1.0), gid);
}

kernel void k_blur_v(texture2d<float, access::sample> src [[texture(0)]],
                     texture2d<float, access::write> dst [[texture(1)]],
                     constant float4 &u0 [[buffer(0)]],
                     uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) return;
    float2 size = float2(dst.get_width(), dst.get_height());
    float sigma = max(u0.x, 0.5);
    float3 acc = 0.0; float wsum = 0.0;
    for (int i = -12; i <= 12; i++) {
        float y = float(i) * sigma / 4.0;
        float w = exp(-0.5 * (y * y) / (sigma * sigma));
        acc += src.sample(kBilinear, (float2(gid) + 0.5 + float2(0, y)) / size).rgb * w;
        wsum += w;
    }
    dst.write(float4(acc / wsum, 1.0), gid);
}

// Aspect-fit the finished frame into the drawable.
kernel void k_present(texture2d<float, access::sample> src [[texture(0)]],
                      texture2d<float, access::write> dst [[texture(1)]],
                      uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) return;
    float2 outSize = float2(dst.get_width(), dst.get_height());
    float2 srcSize = float2(src.get_width(), src.get_height());
    float outAspect = outSize.x / outSize.y;
    float srcAspect = srcSize.x / srcSize.y;
    float2 uv = (float2(gid) + 0.5) / outSize;
    if (outAspect > srcAspect) uv.x = (uv.x - 0.5) * (outAspect / srcAspect) + 0.5;
    else                       uv.y = (uv.y - 0.5) * (srcAspect / outAspect) + 0.5;
    float3 c = 0.0;
    if (all(uv >= 0.0) && all(uv <= 1.0)) c = src.sample(kBilinear, uv).rgb;
    dst.write(float4(c, 1.0), gid);
}
