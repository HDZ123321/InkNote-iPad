#include <metal_stdlib>
using namespace metal;

// MARK: - InkNote Liquid Glass 3.0 Studio Optical Shaders
// Strict Metal 3 / iOS 17+ SwiftUI [[ stitchable ]] color effects (premultiplied alpha safe).

static inline float inkHash12(float2 p) {
    float3 p3 = fract(float3(p.xyx) * 0.1031f);
    p3 += dot(p3, p3.yzx + 33.33f);
    return fract((p3.x + p3.y) * p3.z);
}

/// Physical Fresnel bevel specular, directional meniscus sheen, opposing caustic bounce,
/// chromatic prism rim dispersion, and micro-crystal glass grain.
[[ stitchable ]] half4 inkLiquidGlassOptics(
    float2 position,
    half4 color,
    float2 size,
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

    // Approximate smooth inner edge distance in points so bevel thickness stays physically consistent
    // across small pills (32pt) and large sheets (420pt).
    float edgeLeft = position.x;
    float edgeRight = safeSize.x - position.x;
    float edgeTop = position.y;
    float edgeBottom = safeSize.y - position.y;
    float minEdgePt = min(min(edgeLeft, edgeRight), min(edgeTop, edgeBottom));

    // Normalized directional light vector controlled by iPad tilt (or default studio key angle).
    float2 lightDir = float2(cos(lightAngle), sin(lightAngle));

    // Smooth outward pseudo-normal around the perimeter.
    float2 aspectCentered = centered * float2(safeSize.x / max(safeSize.y, 1.0f), 1.0f);
    float normLen = max(length(aspectCentered), 0.001f);
    float2 radialDir = aspectCentered / normLen;

    // 1. Directional Fresnel rim weight (concentrated within 1.5pt..9pt optical bevel).
    float rimMask = 1.0f - smoothstep(0.0f, 7.5f, minEdgePt);
    float fineRim = 1.0f - smoothstep(0.0f, 2.2f, minEdgePt);

    float lightAlign = dot(radialDir, lightDir);
    float keyCatchlight = pow(clamp(lightAlign * 0.5f + 0.5f, 0.0f, 1.0f), 2.4f);
    float causticAlign = pow(clamp((-lightAlign) * 0.5f + 0.5f, 0.0f, 1.0f), 2.8f);

    // 2. Curved glass meniscus sheen across the upper-leading dome.
    float domeProj = dot(centered, lightDir);
    float meniscus = smoothstep(-0.15f, 0.92f, domeProj);
    meniscus = pow(meniscus, 1.85f) * (1.0f - smoothstep(0.0f, 0.85f, length(centered - lightDir * 0.42f)) * 0.35f);

    // 3. Opposing internal caustic bounce near the far bevel.
    float causticBand = rimMask * causticAlign * 0.55f;

    // 4. Prismatic RGB dispersion shifted by perimeter angle around the bevel.
    float prismPhase = atan2(radialDir.y, radialDir.x) - lightAngle;
    float3 prismRGB = float3(
        0.5f + 0.5f * cos(prismPhase + 0.35f),
        0.5f + 0.5f * cos(prismPhase + 2.15f),
        0.5f + 0.5f * cos(prismPhase + 4.10f)
    );
    // Keep dispersion tasteful: crystalline cyan-violet-warm-gold tint only on beveled edges.
    float3 prismTint = mix(float3(0.55f, 0.86f, 1.0f), prismRGB, 0.68f);

    float darkFactor = clamp(isDark, 0.0f, 1.0f);
    float k = clamp(intensity, 0.0f, 2.0f);

    // Unpremultiply safely before optical blending.
    float alpha = float(color.a);
    float3 baseRGB = float3(color.rgb) / max(alpha, 0.001f);

    // Subtle studio top meniscus glaze + crisp bevel specular.
    float meniscusStrength = mix(0.15f, 0.09f, darkFactor) * k;
    float rimSpecStrength = mix(0.32f, 0.24f, darkFactor) * k;
    float causticStrength = mix(0.14f, 0.11f, darkFactor) * k;
    float dispStrength = clamp(chromaticStrength, 0.0f, 1.5f) * mix(0.24f, 0.20f, darkFactor) * k;

    float3 opticalAdd = float3(1.0f) * (meniscus * meniscusStrength + fineRim * keyCatchlight * rimSpecStrength);
    opticalAdd += float3(0.86f, 0.95f, 1.0f) * (causticBand * causticStrength);
    opticalAdd += prismTint * (rimMask * (0.45f + 0.55f * keyCatchlight) * dispStrength);

    // 5. Subtle micro-crystal dither to eliminate gradient banding & add refined quartz texture.
    float grain = (inkHash12(floor(position)) - 0.5f) * mix(0.008f, 0.011f, darkFactor) * min(k, 1.0f);

    float3 outRGB = clamp(baseRGB + opticalAdd + grain, 0.0f, 1.0f);
    // Slightly boost edge opacity for crystalline thickness feel while preserving interior translucency.
    float outAlpha = clamp(alpha + fineRim * keyCatchlight * 0.08f * k, 0.0f, 1.0f);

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
    float dist = abs(diag - center);

    float coreBand = exp(-pow(dist / 0.095f, 2.0f));
    float haloBand = exp(-pow(dist / 0.22f, 2.0f));

    // Whisper-subtle cyan/warm prismatic split on the shimmer shoulders.
    float3 shimmerColor = float3(
        coreBand * 0.98f + haloBand * 0.14f,
        coreBand * 1.00f + haloBand * 0.18f,
        coreBand * 1.04f + haloBand * 0.24f
    );

    float alpha = float(color.a);
    float3 baseRGB = float3(color.rgb) / max(alpha, 0.001f);
    float3 outRGB = clamp(baseRGB + shimmerColor * clamp(strength, 0.0f, 1.0f), 0.0f, 1.0f);

    return half4(half3(outRGB * alpha), half(alpha));
}
