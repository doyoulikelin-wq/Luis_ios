#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

static float inkHash(float2 p) {
    float3 v = fract(float3(p.x, p.y, p.x) * 0.1031);
    v += dot(v, v.yzx + 33.33);
    return fract((v.x + v.y) * v.z);
}

// A continuous field keeps the paper texture anchored as the pigment moves.
static float paperNoise(float2 p) {
    float2 cell = floor(p);
    float2 w = fract(p);
    w = w * w * (3.0 - 2.0 * w);
    return mix(mix(inkHash(cell), inkHash(cell + float2(1, 0)), w.x),
               mix(inkHash(cell + float2(0, 1)), inkHash(cell + 1.0), w.x), w.y);
}

// Trace each drifting fleck back to a stationary point on a real glyph.
static half4 inkFleck(SwiftUI::Layer layer, float2 position, float t,
                      float spacing, float2 drift, float seed) {
    float2 source = position - t * drift;
    float2 cell = floor(source / spacing);
    float2 jitter = float2(inkHash(cell + seed), inkHash(cell + seed + 19.7));
    float2 origin = (cell + 0.2 + 0.6 * jitter) * spacing;
    float radius = mix(0.38, 1.05, jitter.x) * (1.0 - 0.36 * t);
    float coverage = 1.0 - smoothstep(0.2 * radius, radius + 0.22, distance(source, origin));
    return layer.sample(origin) * half(coverage);
}

[[ stitchable ]] half4 guiguiInkDispersion(float2 position, SwiftUI::Layer layer, float progress) {
    float t = saturate(progress);
    if (t <= 0.0) return layer.sample(position);
    if (t >= 1.0) return half4(0);

    float weave = paperNoise(position * 0.085);
    float2 current = float2(
        6.0 * (paperNoise(position * 0.039 + 13.8) - 0.5),
        -1.8 - 3.6 * weave);
    float2 center = position - current * t;
    half4 ink = layer.sample(center);

    // Thin edges break up first; the interiors of broader strokes linger.
    float2 edgeProbe = float2(0.55 + t * 1.35, 0);
    half neighbor = min(min(layer.sample(center + edgeProbe).a, layer.sample(center - edgeProbe).a),
                        min(layer.sample(center + edgeProbe.yx).a, layer.sample(center - edgeProbe.yx).a));
    float fiber = 0.64 * weave + 0.36 * paperNoise(center * 0.55);
    float release = 0.27 + 0.4 * fiber + 0.18 * float(neighbor);
    float hold = 1.0 - smoothstep(release - 0.18, release + 0.12, t);
    half4 body = ink * half(hold);

    // Sample the contour in several directions. The changing radius carries a
    // faint, ragged wash past the original stroke rather than blurring the page.
    float spread = 0.35 + 6.8 * t * (0.55 + weave);
    float2 washCenter = center - current * (0.65 * t);
    half4 wash = half4(0);
    // Sample across the bloom rather than producing a ring of ghost strokes.
    float grain = inkHash(floor(position * 1.5));
    for (int i = 0; i < 12; ++i) {
        float angle = float(i) * 2.39996 + 3.2 * weave + grain;
        float radius = spread * sqrt((float(i) + grain) / 12.0);
        float2 offset = float2(cos(angle), sin(angle) * 0.74) * radius;
        wash += layer.sample(washCenter + offset);
    }
    float wet = smoothstep(0.02, 0.31, t) * (1.0 - smoothstep(0.48, 0.96, t));
    wash *= half(wet * (0.45 + 0.38 * fiber) / 12.0);

    float crosswind = (paperNoise(position * 0.035 + 27.0) - 0.5) * 6.0;
    half4 flecks = inkFleck(layer, position, t, 3.8, float2(12.0 + crosswind, -17.0), 3.7);
    flecks += inkFleck(layer, position, t, 5.4, float2(-10.0 + crosswind, -21.0), 17.1) * 0.7h;
    float airborne = smoothstep(0.13, 0.49, t) * (1.0 - smoothstep(0.56, 1.0, t));
    flecks *= half(airborne * 0.62);

    // layer.sample returns premultiplied color, so the source ink tint is preserved.
    half4 mist = wash + flecks * (1.0h - wash.a);
    return body + mist * (1.0h - body.a);
}
