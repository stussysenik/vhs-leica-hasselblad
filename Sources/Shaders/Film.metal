#include "ShaderCommon.h"

// ---------------------------------------------------------------------------
// Photochemical pipeline, density domain:
//   linear scene E
//     -> per-layer exposure via spectral coupling matrix (tungsten bias here)
//     -> halation: base-reflected highlights re-expose red (+ some green)
//     -> logE -> H&D characteristic curve -> density D per dye layer
//     -> DIR couplers (inter-image matrix on D): saturation + separation
//     -> grain in density; variance parabolic in D (Selwyn-like statistics)
//     -> print/scan: out = 0.18 * 10^(printGamma * (D - Dmid)), paper shoulder
// Slide stocks: negative gamma (reversal) + direct transmittance out.
// B&W: single panchromatic layer.
// ---------------------------------------------------------------------------

struct FilmParams {
    float4 sens0;     // spectral coupling rows (scene RGB -> layer exposure)
    float4 sens1;
    float4 sens2;
    float4 dir0;      // DIR coupler matrix rows (applied to density)
    float4 dir1;
    float4 dir2;
    float4 curveR;    // x: Dmin  y: Dmax  z: gamma  w: logE speed offset
    float4 curveG;
    float4 curveB;
    float4 shape;     // x: toe softness  y: shoulder softness  z: isBW  w: isSlide
    float4 grain;     // x: pitch px  y: strength  z: channel decorrelation  w: seed
    float4 halation;  // x: strength  y: green leak  z,w: unused
    float4 printer;   // x: print gamma  y: print EV  z: paper shoulder  w: saturation
    float4 motion;    // x: weave amp px  y: weave rate  z: flicker amp  w: time
};

inline float hd_density(float logE, float4 curve, float toe, float shoulder) {
    float Dmin = curve.x, range = curve.y - curve.x, gamma = curve.z;
    float d = gamma * logE + range * 0.5;            // straight line, mid at logE 0
    d = softplus_k(d, toe);                          // soft toe at D = Dmin
    d = range - softplus_k(range - d, shoulder);     // soft shoulder at Dmax
    return Dmin + clamp(d, 0.0, range);
}

kernel void k_film(texture2d<float, access::sample> src [[texture(0)]],
                   texture2d<float, access::sample> blurTex [[texture(1)]],
                   texture2d<float, access::write> dst [[texture(2)]],
                   constant FilmParams &p [[buffer(0)]],
                   uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) return;
    float2 outSize = float2(dst.get_width(), dst.get_height());
    float2 srcSize = float2(src.get_width(), src.get_height());

    // gate weave: the frame drifts in the gate (motion mode; amp 0 for stills)
    float t = p.motion.w;
    float2 weave = float2(sin(t * p.motion.y * 6.2831) + 0.6 * sin(t * p.motion.y * 17.3),
                          0.7 * sin(t * p.motion.y * 4.71 + 1.3)) * p.motion.x;

    float2 uv = crop_uv(float2(gid) + 0.5 + weave, outSize, srcSize);
    float3 scene = max(src.sample(kBilinear, uv).rgb, 0.0);

    // exposure flicker (unsteady shutter/telecine lamp)
    scene *= 1.0 + p.motion.z * (hash13(float3(floor(t * 24.0), 3.7, 9.1)) - 0.5);

    // halation energy from the shared blurred-highlights texture
    float haloL = dot(blurTex.sample(kBilinear, uv).rgb, float3(0.333));

    bool isBW = p.shape.z > 0.5;
    bool isSlide = p.shape.w > 0.5;

    float3 D, Dmin3, Dmid3;
    if (isBW) {
        float e = dot(scene, float3(0.28, 0.52, 0.20)) + haloL * p.halation.x * 0.5;
        float logE = log10(max(e, 1e-6) / 0.18) + p.curveG.w;
        D = float3(hd_density(logE, p.curveG, p.shape.x, p.shape.y));
        Dmin3 = float3(p.curveG.x);
        Dmid3 = float3(0.5 * (p.curveG.x + p.curveG.y));
    } else {
        float3 E;
        E.x = dot(scene, p.sens0.xyz) + haloL * p.halation.x;
        E.y = dot(scene, p.sens1.xyz) + haloL * p.halation.x * p.halation.y;
        E.z = dot(scene, p.sens2.xyz);
        float3 logE = log10(max(E, 1e-6) / 0.18) + float3(p.curveR.w, p.curveG.w, p.curveB.w);
        D.x = hd_density(logE.x, p.curveR, p.shape.x, p.shape.y);
        D.y = hd_density(logE.y, p.curveG, p.shape.x, p.shape.y);
        D.z = hd_density(logE.z, p.curveB, p.shape.x, p.shape.y);
        // DIR couplers: development inhibitors migrate between layers
        D = float3(dot(D, p.dir0.xyz), dot(D, p.dir1.xyz), dot(D, p.dir2.xyz));
        Dmin3 = float3(p.curveR.x, p.curveG.x, p.curveB.x);
        Dmid3 = 0.5 * float3(p.curveR.x + p.curveR.y,
                             p.curveG.x + p.curveG.y,
                             p.curveB.x + p.curveB.y);
    }

    // grain: developed-crystal noise, strongest at mid densities
    float2 pix = float2(gid);
    float seed = p.grain.w;
    float3 range3 = (isBW ? float3(p.curveG.y - p.curveG.x)
                          : float3(p.curveR.y - p.curveR.x,
                                   p.curveG.y - p.curveG.x,
                                   p.curveB.y - p.curveB.x));
    float3 Dmax3 = Dmin3 + range3;
    float3 sigma = p.grain.y * sqrt(max((D - Dmin3) * (Dmax3 - D), 0.0)) / max(range3 * 0.5, 1e-4);
    float gShared = grain_field(pix, p.grain.x, seed);
    if (isBW) {
        D += sigma * gShared;
    } else {
        float3 gc = float3(grain_field(pix, p.grain.x, seed + 31.0),
                           grain_field(pix, p.grain.x * 1.12, seed + 57.0),
                           grain_field(pix, p.grain.x * 1.35, seed + 83.0));
        D += sigma * mix(float3(gShared), gc, p.grain.z);
    }

    // print / scan to positive linear light; mid-gray anchored at 0.18
    float3 out;
    if (isSlide) {
        out = 0.18 * pow(10.0, -(D - Dmid3));
    } else {
        out = 0.18 * pow(10.0, p.printer.x * (D - Dmid3)) * exp2(p.printer.y);
    }
    // paper/projection shoulder: saturating rational curve pinned at mid-gray
    float z = p.printer.z;
    out = out * (1.0 + z * 0.18) / (1.0 + z * out);
    // dye/paper saturation trim
    float l = dot(out, float3(0.2126, 0.7152, 0.0722));
    out = mix(float3(l), out, p.printer.w);

    dst.write(float4(saturate(linear_to_srgb(out)), 1.0), gid);
}
