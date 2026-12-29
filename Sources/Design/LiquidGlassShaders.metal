#include <metal_stdlib>
using namespace metal;

// MARK: - InkNote Liquid Glass 3.0 Studio Optical Shaders
// Strict Metal 3 / iOS 17+ SwiftUI [[ stitchable ]] color effects (premultiplied alpha safe).

static inline float inkHash12(float2 p) {
    float3 p3 = fract(float3(p.xyx) * 0.1031f);
    p3 += dot(p3, p3.yzx + 33.33f);
    return fract((p3.x + p3.y) * p3.z);
}

static inline float inkSdRoundedBox(float2 p, float2 b, float r) {
    float2 q = abs(p) - b + float2(r);
    return min(max(q.x, q.y), 0.0f) + length(max(q, float2(0.0f))) - r;
}

static inline float2 inkSdRoundedBoxNormal(float2 p, float2 b, float r) {
    float eps = 0.75f;
    float dx = inkSdRoundedBox(p + float2(eps, 0.0f), b, r) - inkSdRoundedBox(p - float2(eps, 0.0f), b, r);
    float dy = inkSdRoundedBox(p + float2(0.0f, eps), b, r) - inkSdRoundedBox(p - float2(0.0f, eps), b, r);
    float2 g = float2(dx, dy);
    float len = length(g);
    if (len < 0.0001f) {
        float plen = max(length(p), 0.001f);
        return p / plen;
    }
    return g / len;
}

/// Physical Fresnel bevel specular, directional meniscus sheen, opposing caustic bounce,
/// chromatic prism rim dispersion, and micro-crystal glass grain.
[[ stitchable ]] half4 inkLiquidGlassOptics(
    float2 position,
    half4 color,
    float2 size,
    float cornerRadius,
    float baseAlpha,
    float lightAngle,
    float intensity,
    float chromaticStrength,
    float isDark
) {
    // Preserve transparent pixels outside the clipped shape strictly.
    if (color.a <= 0.001h) {
        return color;
    }

    float2 safeSize = max(size, float2(1.0f, 1.0f));
    float2 uv = clamp(position / safeSize, float2(0.0f), float2(1.0f));
    float2 centered = (uv - 0.5f) * 2.0f;

    // True rounded-box SDF distance & analytical perimeter normal using actual cornerRadius
    // (< 0 means full Capsule/Circle radius == minHalf; >= 0 uses the exact rounded-rect radius).
    float2 halfExt = safeSize * 0.5f;
    float2 localP = position - halfExt;
    float minHalf = min(halfExt.x, halfExt.y);
    float approxRadius = (cornerRadius < 0.0f) ? minHalf : clamp(cornerRadius, 0.0f, minHalf);
    float sd = inkSdRoundedBox(localP, halfExt, approxRadius);
    float minEdgePt = max(-sd, 0.0f);

    // Match SwiftUI `specularStartPoint = (0.5 - cos(a)*0.48, 0.5 + sin(a)*0.48)`:
    // defaultAngleRadians = -0.663 -> key light comes from top-leading (-0.79, -0.62).
    float2 lightDir = float2(-cos(lightAngle), sin(lightAngle));

    // Smooth outward perimeter normal from SDF gradient.
    float2 radialDir = inkSdRoundedBoxNormal(localP, halfExt, approxRadius);

    // 1. Directional Fresnel rim weight (concentrated within 1.5pt..9pt optical bevel).
    float rimMask = 1.0f - smoothstep(0.0f, 8.0f, minEdgePt);
    float fineRim = 1.0f - smoothstep(0.0f, 2.4f, minEdgePt);

    float lightAlign = dot(radialDir, lightDir);
    float keyCatchlight = pow(clamp(lightAlign * 0.5f + 0.5f, 0.0f, 1.0f), 2.3f);
    float causticAlign = pow(clamp((-lightAlign) * 0.5f + 0.5f, 0.0f, 1.0f), 2.6f);

    // 2. Curved glass meniscus sheen across the upper-leading dome.
    float domeProj = dot(centered, lightDir);
    float meniscus = smoothstep(-0.12f, 0.92f, domeProj);
    meniscus = pow(meniscus, 1.85f) * (1.0f - smoothstep(0.0f, 0.88f, length(centered - lightDir * 0.42f)) * 0.35f);

    // 3. Opposing internal caustic bounce near the far bevel.
    float causticBand = rimMask * causticAlign * 0.62f;

    // 4. Prismatic RGB dispersion shifted by perimeter angle around the bevel.
    float prismPhase = atan2(radialDir.y, radialDir.x) - lightAngle;
    float3 prismRGB = float3(
        0.52f + 0.48f * cos(prismPhase + 0.35f),
        0.52f + 0.48f * cos(prismPhase + 2.15f),
        0.54f + 0.46f * cos(prismPhase + 4.10f)
    );
    // Keep dispersion tasteful: crystalline cyan-violet-warm-gold tint on beveled edges.
    float3 prismTint = mix(float3(0.45f, 0.84f, 1.0f), prismRGB, 0.76f);

    float darkFactor = clamp(isDark, 0.0f, 1.0f);
    float k = clamp(intensity, 0.0f, 2.0f);

    // Unpremultiply safely before optical blending.
    float alpha = float(color.a);
    float3 baseRGB = float3(color.rgb) / max(alpha, 0.001f);

    // Optical energies (drive BOTH chromatic mix & dynamic alpha so untinted white glass never clips flat!)
    float meniscusEnergy = meniscus * mix(0.16f, 0.11f, darkFactor) * k;
    float rimSpecEnergy = fineRim * keyCatchlight * mix(0.38f, 0.28f, darkFactor) * k;
    float causticEnergy = causticBand * mix(0.18f, 0.14f, darkFactor) * k;
    float dispEnergy = rimMask * (0.42f + 0.58f * keyCatchlight) * clamp(chromaticStrength, 0.0f, 1.5f) * mix(0.28f, 0.24f, darkFactor) * k;

    // Blend prismatic & caustic hues into base RGB (prevents saturation clamp on pure-white inputs)
    float3 tintedRGB = mix(baseRGB, prismTint, clamp(dispEnergy * 2.1f, 0.0f, 0.72f));
    tintedRGB = mix(tintedRGB, float3(0.76f, 0.93f, 1.0f), clamp(causticEnergy * 1.4f, 0.0f, 0.48f));
    tintedRGB = mix(tintedRGB, float3(1.0f), clamp(rimSpecEnergy * 1.35f + meniscusEnergy * 0.8f, 0.0f, 0.85f));

    // 5. Subtle micro-crystal dither to eliminate gradient banding & add refined quartz texture.
    float grain = (inkHash12(floor(position)) - 0.5f) * mix(0.010f, 0.013f, darkFactor) * min(k, 1.0f);

    // Preserve anti-aliased edge coverage so curved silhouettes stay silky smooth without jagged bright rims.
    float coverage = clamp(alpha / max(baseAlpha, 0.01f), 0.0f, 1.0f);
    float3 outRGB = clamp(tintedRGB + grain, 0.0f, 1.0f);
    float opticalAlphaBoost = (meniscusEnergy * 0.48f + rimSpecEnergy * 0.78f + causticEnergy * 0.52f + dispEnergy * 0.58f) * coverage;
    float outAlpha = clamp(alpha + opticalAlphaBoost, 0.0f, 1.0f) * coverage;

    return half4(half3(outRGB * outAlpha), half(outAlpha));
}

/// Silk-smooth diagonal optical caustic sweep across glass tracks, badges, and interactive lenses.
[[ stitchable ]] half4 inkLiquidGlassShimmer(
    float2 position,
    half4 color,
    float2 size,
    float phase,
    float strength
) {
    if (color.a <= 0.001h) {
        return color;
    }

    float2 safeSize = max(size, float2(1.0f, 1.0f));
    float2 uv = position / safeSize;

    // Diagonal sweep coordinate (-0.4 .. 1.4)
    float diag = uv.x * 0.82f + uv.y * 0.34f;
    float center = mix(-0.35f, 1.45f, fract(phase));
    float signedDist = diag - center;
    float dist = abs(signedDist);

    float coreBand = exp(-pow(dist / 0.085f, 2.0f));
    float haloBand = exp(-pow(dist / 0.21f, 2.0f));

    // Prismatic shoulder shift: subtle cool cyan leading edge, warm champagne trailing edge, crisp white core.
    float shoulder = clamp(signedDist * 5.5f, -1.0f, 1.0f);
    float3 shoulderTint = mix(float3(0.68f, 0.92f, 1.0f), float3(1.0f, 0.92f, 0.78f), shoulder * 0.5f + 0.5f);
    float3 shimmerRGB = mix(shoulderTint, float3(1.0f), clamp(coreBand * 1.15f, 0.0f, 1.0f));

    float edgeCoverage = clamp(float(color.a) / 0.04f, 0.0f, 1.0f);
    float s = clamp(strength, 0.0f, 1.0f);
    float bandAlpha = (coreBand * 0.62f + haloBand * 0.20f) * s * edgeCoverage;
    float outAlpha = clamp(bandAlpha, 0.0f, 1.0f);

    return half4(half3(shimmerRGB * outAlpha), half(outAlpha));
}
