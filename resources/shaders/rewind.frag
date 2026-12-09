#version 460 core
#include <flutter/runtime_effect.glsl>

// Tightly packed floats, matching _RewindPainter in rewind_surface.dart:
// size (2), time (1), mode (1), dark (1), scan (1), radius (1),
// ground (3), glow (3), tint (3), ground alpha (1).
//
// A late-night CRT playing a tape. Two passes share this program:
// - mode 0, the screen, under the content: a dusk gradient, a warm glow on
//   the horizon, two slow out-of-focus lights, and a VHS tracking line that
//   drifts up now and then;
// - mode 1, the glass, over the content: soft scanlines, a slow hum bar, the
//   tube's rounded vignette, a glare, and faint grain.
// uTime only advances while motion is allowed. Output is premultiplied.
uniform vec2 uSize;
uniform float uTime;
uniform float uMode;
uniform float uDark;
uniform float uScan;
uniform float uRadius;
uniform vec3 uGround;
uniform vec3 uGlow;
uniform vec3 uTint;
uniform float uGroundAlpha;

out vec4 fragColor;

// Sin-free hash: stable at large coordinates on every GPU precision.
float hash(vec2 p) {
    vec3 p3 = fract(vec3(p.xyx) * 0.1031);
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
}

vec4 over(vec4 dst, vec3 rgb, float a) {
    a = clamp(a, 0.0, 1.0);
    return vec4(rgb * a + dst.rgb * (1.0 - a), a + dst.a * (1.0 - a));
}

// Signed distance to a rounded rectangle filling the panel.
float tube(vec2 p, vec2 size, float radius) {
    vec2 halfSize = size * 0.5;
    vec2 q = abs(p - halfSize) - (halfSize - vec2(radius));
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius;
}

vec4 screen(vec2 frag, vec2 size) {
    vec2 uv = frag / size;
    vec4 acc = vec4(uGround * uGroundAlpha, uGroundAlpha);

    // Dusk: the sky deepens upward and the tint gathers toward the horizon.
    vec3 deep = mix(uGround * 0.55, uGround, 1.0 - uDark);
    acc = over(acc, deep, (1.0 - uv.y) * mix(0.10, 0.35, uDark));
    acc = over(acc, uTint, smoothstep(0.30, 1.0, uv.y) * mix(0.10, 0.16, uDark));
    vec2 horizon = (uv - vec2(0.5, 1.1)) / vec2(0.85, 0.42);
    acc = over(acc, uGlow, (1.0 - smoothstep(0.0, 1.0, length(horizon))) * mix(0.16, 0.24, uDark));

    // Two out-of-focus lights drift in slow circles.
    float t = uTime;
    // Distances are measured in pixels over the longer side, so the lights
    // stay round on any panel shape.
    float span = max(size.x, size.y);
    vec2 a = vec2(0.22 + 0.04 * sin(t * 0.050), 0.30 + 0.03 * cos(t * 0.043)) * size;
    vec2 b = vec2(0.78 + 0.05 * cos(t * 0.037), 0.62 + 0.04 * sin(t * 0.031)) * size;
    acc = over(acc, uGlow, (1.0 - smoothstep(0.0, 0.20, length(frag - a) / span)) * 0.05);
    acc = over(acc, uTint, (1.0 - smoothstep(0.0, 0.24, length(frag - b) / span)) * 0.06);

    // VHS tracking line: once every 14 s a thin grainy band drifts up.
    float y = 1.15 - fract(t / 14.0) * 1.4;
    float band = exp(-pow((uv.y - y) * size.y / 2.5, 2.0));
    float streak = step(0.55, hash(vec2(floor(frag.x / 3.0), floor(t * 24.0))));
    vec3 light = mix(uGround * 0.3, vec3(1.0), 0.5 + 0.5 * uDark);
    acc = over(acc, light, band * streak * 0.10);
    return acc;
}

vec4 glass(vec2 frag, vec2 size) {
    vec2 uv = frag / size;
    vec4 acc = vec4(0.0);

    // Scanlines: a soft dark line in each period, snapped to device pixels.
    float s = fract(frag.y / max(uScan, 1.0));
    float line = 0.5 - 0.5 * cos(6.2831853 * s);
    acc = over(acc, vec3(0.0), line * mix(0.05, 0.11, uDark));

    // Hum bar: a broad, faint band rolling down every 11 s.
    float y = fract(uTime / 11.0) * 1.5 - 0.25;
    float hum = 1.0 - smoothstep(0.0, 0.16, abs(uv.y - y));
    acc = over(acc, vec3(1.0), hum * mix(0.022, 0.035, uDark));

    // Glare across the upper-left of the glass.
    float sweep = exp(-pow((uv.x * 0.8 + uv.y - 0.28) / 0.16, 2.0)) * (1.0 - smoothstep(0.1, 0.8, uv.y));
    acc = over(acc, vec3(1.0), sweep * mix(0.05, 0.045, uDark));

    // The tube darkens toward its rounded edge.
    float edge = -tube(frag, size, max(uRadius, 1.0));
    acc = over(acc, vec3(0.0), (1.0 - smoothstep(0.0, 34.0, edge)) * mix(0.12, 0.30, uDark));

    // Faint grain, refreshed with the clock.
    float grain = hash(floor(frag) + floor(uTime * 30.0) * 17.0) - 0.5;
    acc = over(acc, grain > 0.0 ? vec3(1.0) : vec3(0.0), abs(grain) * 0.05);
    return acc;
}

void main() {
    vec2 frag = FlutterFragCoord().xy;
    vec2 size = max(uSize, vec2(1.0));
    vec4 color = uMode < 0.5 ? screen(frag, size) : glass(frag, size);
    fragColor = vec4(clamp(color.rgb, 0.0, 1.0), clamp(color.a, 0.0, 1.0));
}
