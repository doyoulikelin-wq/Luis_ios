#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// Coordinates follow the bundled 672 × 384 poster, cropped to its central 336 pt.
// Face, fringe, sleeves and the loose curls have different anchors and travel.
[[ stitchable ]] half4 guiguiDemoRig(float2 pos, SwiftUI::Layer layer, float4 pose,
                                     float4 gaze, float4 expression, float4 cloth) {
    float2 p = pos - float2(168, 0);
    float head = 1 - smoothstep(217., 271., p.y);
    float side = smoothstep(48., 90., abs(p.x));
    float curl = side * smoothstep(187., 310., p.y);
    float chest = 1 - smoothstep(242., 362., p.y);
    float sleeve = smoothstep(22., 42., abs(p.x)) * (1 - smoothstep(52., 74., abs(p.x)))
                 * smoothstep(234., 289., p.y) * (1 - smoothstep(297., 336., p.y));
    p.y -= pose.w * chest + pose.y * head;
    p.x -= pose.x * (0.36 * chest + 0.64 * head) * (1 - curl);
    float2 r = p - float2(0, 226);
    p += float2(r.y, -r.x) * pose.z * head;
    p.x -= cloth.x * (curl + 0.4 * sleeve);
    float pull = p.x < 0 ? cloth.y : cloth.z;
    p.x -= pull * (curl + 0.7 * sleeve);
    p.y += abs(pull) * (0.54 * curl + 0.34 * sleeve);
    p.x -= cloth.w * (1 - smoothstep(71., 114., p.y)); // hair tuft
    float face = (1 - smoothstep(27., 73., abs(p.x))) * smoothstep(116., 187., p.y) * head;
    p -= float2(7.2, 4.2) * gaze.xy * face;
    float2 q = float2(abs(p.x), p.y);
    half4 color = layer.sample(p + float2(168, 0));
    if (q.y < 181 || q.y > 235 || q.x > 49) return color;

    const half4 skin = half4(1.0h, 0.892h, 0.82h, 1);
    const half4 lash = half4(0.108h, 0.07h, 0.15h, 1);
    float2 e = q - float2(25.8, 206.3);
    float width = e.x / 15.2;
    float top = -11.6 + 5.1 * width * width;
    float bottom = 11.6 - 4.1 * width * width;
    float shut = gaze.z;
    float smile = expression.y;
    float lid = mix(top, 2.2 + 4.5 * width * width, shut);
    bottom = mix(bottom - 2.0 * smile, lid, shut);
    float band = smoothstep(-15.6, -13.4, e.x) * (1 - smoothstep(13.5, 15.6, e.x));
    float mask = band * smoothstep(top - 3.7, top - 1.5, e.y) * (1 - smoothstep(11.6, 13.8, e.y));
    if (mask > 0) {
        float2 iris = e - float2(sign(p.x) * gaze.x * 3.6, gaze.y * 2.7);
        half4 eye = half4(1, 0.98h, 0.964h, 1);
        float rim = length(iris / float2(10.8, 13.1));
        half4 blue = mix(half4(0.086h, 0.127h, 0.31h, 1), half4(0.35h, 0.73h, 0.97h, 1),
                         half(smoothstep(-6., 12., iris.y)));
        blue = mix(blue, half4(0.1h, 0.13h, 0.31h, 1), half(smoothstep(0.78, 0.99, rim)));
        blue = mix(blue, half4(0.10h, 0.16h, 0.38h, 1), half(1 - smoothstep(0.8, 1., length(iris / float2(5., 7.)))));
        blue += half4(0.22h, 0.18h, 0.07h, 0) * half(1 - smoothstep(2., 6., length(iris - float2(0, 8.))));
        float gleam = 1 - smoothstep(2.1, 2.85, length(iris - float2(-sign(p.x)*3.6, -4.8)));
        gleam += 1 - smoothstep(0.85, 1.45, length(iris - float2(sign(p.x)*4.6, 3.1)));
        float2 d = abs(iris);
        gleam += gaze.w * (1 - smoothstep(4., 6., max(d.x, d.y) + 2.6 * min(d.x, d.y)));
        blue = mix(blue, half4(1), half(saturate(gleam)));
        eye = mix(eye, blue, half(1 - smoothstep(0.9, 1., rim)));
        float visible = smoothstep(lid - 0.8, lid + 0.25, e.y) * (1 - smoothstep(bottom - 0.5, bottom + 0.5, e.y));
        color = mix(color, mix(skin, eye, half(visible)), half(mask));
    }
    float stroke = (1 - smoothstep(1.0, 2.05, abs(e.y - lid))) * (1 - smoothstep(0.85, 1.15, abs(width)));
    color = mix(color, lash, half(stroke));
    float blush = 1 - smoothstep(0.12, 1., length((q - float2(32, 220)) / float2(11., 5.5)));
    color.rgb = mix(color.rgb, half3(1, 0.32h, 0.38h), half(expression.z * 0.74 * blush));
    if (q.x < 11 && abs(q.y - 226) < 8) {
        float open = expression.x, pout = expression.w;
        color = mix(color, skin, half(1 - smoothstep(2.1, 4.3, length(q - float2(0, 226)))));
        float u = q.x / (3.5 + 2.6 * smile + 0.9 * open);
        float v = q.y - 225.3 + (1.1 + 1.8 * smile - 3.3 * pout) * (u*u - 0.6);
        float h = 0.8 + 4.4 * open;
        float mouth = 1 - smoothstep(h - 0.5, h + 0.4, abs(v) + u*u*h);
        half4 lip = mix(half4(0.32h, 0.11h, 0.16h, 1), half4(1, 0.5h, 0.51h, 1), half(smoothstep(0.4, 2., v)));
        color = mix(color, lip, half(mouth));
    }
    return color;
}
