#include "ShaderCommon.h"

// ---------------------------------------------------------------------------
// Lens character pass on the full-res linear texture. Models the rendering
// signature of the glass — illumination falloff, lateral CA, field curvature
// softness, spherical-aberration glow, veiling flare, era micro-contrast —
// not fake depth of field.
//   vignette  x: strength   y: falloff power  z: mech clip radius  w: feather
//   glow      x: veiling flare  y: unused  z: highlight glow  w: micro-contrast
//   ca        x: lateral CA px at corner    y: distortion k1
//   field     x: corner softness px
// ---------------------------------------------------------------------------

struct LensParams {
    float4 vignette;
    float4 glow;
    float4 ca;
    float4 field;
};

kernel void k_lens(texture2d<float, access::sample> src [[texture(0)]],
                   texture2d<float, access::sample> blurTex [[texture(1)]],
                   texture2d<float, access::write> dst [[texture(2)]],
                   constant LensParams &p [[buffer(0)]],
                   uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) return;
    float2 size = float2(dst.get_width(), dst.get_height());
    float2 uv = (float2(gid) + 0.5) / size;
    float2 centered = uv - 0.5;
    // normalize so radius 1.0 lands on the frame corner
    float2 half2 = float2(size.x / size.y, 1.0) * 0.5;
    float2 nc = centered * float2(size.x / size.y, 1.0) / length(half2);
    float r = length(nc);

    // slight barrel/pincushion
    float2 duv = 0.5 + centered * (1.0 + p.ca.y * r * r);

    // lateral chromatic aberration: R/B sampled at scaled radii
    float2 dir = (r > 1e-5) ? normalize(centered) : float2(0.0);
    float2 off = dir * (p.ca.x / size.x) * r * r;
    float3 c;
    c.r = src.sample(kBilinear, duv + off).r;
    c.g = src.sample(kBilinear, duv).g;
    c.b = src.sample(kBilinear, duv - off).b;

    // field curvature: cheap cross blur growing with r^2
    float soft = p.field.x * r * r;
    if (soft > 0.15) {
        float2 px = soft / size;
        float3 s = c
            + src.sample(kBilinear, duv + float2(px.x, 0)).rgb
            + src.sample(kBilinear, duv - float2(px.x, 0)).rgb
            + src.sample(kBilinear, duv + float2(0, px.y)).rgb
            + src.sample(kBilinear, duv - float2(0, px.y)).rgb;
        c = mix(c, s / 5.0, saturate(soft));
    }

    // spherical-aberration glow + veiling flare from blurred highlights
    float3 halo = blurTex.sample(kBilinear, duv).rgb;
    c += halo * p.glow.z;
    c += dot(halo, float3(0.333)) * p.glow.x;

    // era micro-contrast around mid-gray (pre-ASPH glass renders gentler)
    if (p.glow.w != 1.0) {
        c = 0.18 * pow(max(c / 0.18, 1e-5), float3(p.glow.w));
    }

    // cos^4-style falloff plus mechanical clip near the image circle edge
    float cos4 = pow(1.0 / (1.0 + r * r * p.vignette.y), 2.0);
    float mech = 1.0 - smoothstep(p.vignette.z, p.vignette.z + p.vignette.w, r) * p.vignette.x;
    c *= mix(1.0, cos4, saturate(p.vignette.x * 1.4)) * saturate(mech);

    dst.write(float4(max(c, 0.0), 1.0), gid);
}
