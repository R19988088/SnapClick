#include <metal_stdlib>
using namespace metal;

struct AnnotationStrokeVertex {
    float2 position;
    float2 segmentStart;
    float2 segmentEnd;
    float2 widths;
    float4 color;
};

struct AnnotationStrokeRaster {
    float4 position [[position]];
    float2 pixel;
    float2 segmentStart;
    float2 segmentEnd;
    float2 widths;
    float4 color;
};

vertex AnnotationStrokeRaster annotationStrokeVertex(
    const device AnnotationStrokeVertex *vertices [[buffer(0)]],
    constant float2 &viewport [[buffer(1)]],
    uint vertexID [[vertex_id]]
) {
    AnnotationStrokeVertex input = vertices[vertexID];
    AnnotationStrokeRaster output;
    output.position = float4(
        input.position.x * 2.0 / viewport.x - 1.0,
        1.0 - input.position.y * 2.0 / viewport.y,
        0.0,
        1.0
    );
    output.pixel = input.position;
    output.segmentStart = input.segmentStart;
    output.segmentEnd = input.segmentEnd;
    output.widths = input.widths;
    output.color = input.color;
    return output;
}

fragment float4 annotationStrokeFragment(AnnotationStrokeRaster input [[stage_in]]) {
    float2 delta = input.segmentEnd - input.segmentStart;
    float lengthSquared = dot(delta, delta);
    float t = lengthSquared > 0.0001
        ? clamp(dot(input.pixel - input.segmentStart, delta) / lengthSquared, 0.0, 1.0)
        : 0.0;
    float2 nearest = input.segmentStart + delta * t;
    float radius = max(mix(input.widths.x, input.widths.y, t) * 0.5, 0.05);
    float coverage = 1.0 - smoothstep(radius - 0.75, radius + 0.75, distance(input.pixel, nearest));
    float alpha = input.color.a * coverage;
    return float4(input.color.rgb * alpha, alpha);
}

struct AnnotationCompositeRaster {
    float4 position [[position]];
    float2 uv;
};

vertex AnnotationCompositeRaster annotationCompositeVertex(uint vertexID [[vertex_id]]) {
    const float2 positions[6] = {
        float2(-1.0, 1.0), float2(1.0, 1.0), float2(-1.0, -1.0),
        float2(1.0, 1.0), float2(1.0, -1.0), float2(-1.0, -1.0)
    };
    const float2 coordinates[6] = {
        float2(0.0, 0.0), float2(1.0, 0.0), float2(0.0, 1.0),
        float2(1.0, 0.0), float2(1.0, 1.0), float2(0.0, 1.0)
    };
    AnnotationCompositeRaster output;
    output.position = float4(positions[vertexID], 0.0, 1.0);
    output.uv = coordinates[vertexID];
    return output;
}

fragment float4 annotationCompositeFragment(
    AnnotationCompositeRaster input [[stage_in]],
    texture2d<float> strokeTexture [[texture(0)]]
) {
    constexpr sampler textureSampler(coord::normalized, address::clamp_to_edge, filter::linear);
    return strokeTexture.sample(textureSampler, input.uv);
}
