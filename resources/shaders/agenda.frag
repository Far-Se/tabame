#version 460 core
#include <flutter/runtime_effect.glsl>

// Tightly packed floats, matching _AgendaPainter in agenda_surface.dart:
// size (2), mode (1), dark (1), top (3), bottom (3), accent (3), warm (3),
// ground alpha (1).
//
// Two static passes share this program:
// - mode 0, frosted glass: a top-to-bottom wash from a green-teal to a slate,
//   a soft accent bloom from the upper left, and fine acrylic grain;
// - mode 1, the header picture when there is no wallpaper: warm, sunlit
//   autumn colour with out-of-focus light.
// Nothing here animates. Output is premultiplied.
uniform vec2 uSize;
uniform float uMode;
uniform float uDark;
uniform vec3 uTop;
uniform vec3 uBottom;
uniform vec3 uAccent;
uniform vec3 uWarm;
uniform float uGroundAlpha;

out vec4 fragColor;

// Sin-free hash: stable at large coordinates on every GPU precision.
float hash(vec2 p) {
    vec3 p3 = fract(vec3(p.xyx) * 0.1031);
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
}

vec4 glass(vec2 frag, vec2 size) {
    vec2 uv = frag / size;
    // Mostly vertical, leaning a little so the upper left stays greener.
    float t = clamp(uv.y * 0.85 + uv.x * 0.15, 0.0, 1.0);
    vec3 color = mix(uTop, uBottom, smoothstep(0.0, 1.0, t));
    float bloom = 1.0 - smoothstep(0.0, 0.75, length((uv - vec2(0.05, 0.0)) * vec2(1.0, 1.6)));
    color = mix(color, uAccent, bloom * mix(0.06, 0.10, uDark));
    // Acrylic grain: per-pixel, monochrome, about two percent.
    float grain = hash(floor(frag)) - 0.5;
    color += grain * mix(0.022, 0.03, uDark);
    return vec4(clamp(color, 0.0, 1.0) * uGroundAlpha, uGroundAlpha);
}

vec4 autumn(vec2 frag, vec2 size) {
    vec2 uv = frag / size;
    vec3 light = mix(uWarm, vec3(1.0, 0.86, 0.55), 0.35);
    vec3 deep = uWarm * vec3(0.55, 0.34, 0.22);
    vec3 color = mix(light, deep, smoothstep(0.0, 1.1, uv.x * 0.55 + uv.y * 0.75));

    // Out-of-focus light through leaves: soft discs on a jittered grid.
    float span = max(size.x, size.y);
    vec2 cellSize = vec2(span * 0.16);
    vec2 cell = floor(frag / cellSize);
    for (int y = -1; y <= 1; y++) {
        for (int x = -1; x <= 1; x++) {
            vec2 id = cell + vec2(float(x), float(y));
            float seed = hash(id + 7.0);
            vec2 center = (id + 0.2 + 0.6 * vec2(hash(id + 1.0), hash(id + 2.0))) * cellSize;
            float radius = cellSize.x * mix(0.25, 0.6, hash(id + 3.0));
            float disc = 1.0 - smoothstep(radius * 0.55, radius, length(frag - center));
            vec3 tone = seed > 0.5 ? vec3(1.0, 0.92, 0.7) : deep;
            color = mix(color, tone, disc * mix(0.10, 0.28, hash(id + 4.0)));
        }
    }

    // Light falls from the upper right.
    float ray = 1.0 - smoothstep(0.0, 1.0, length((uv - vec2(1.05, -0.15)) * vec2(0.8, 1.2)));
    color = mix(color, vec3(1.0, 0.93, 0.75), ray * 0.25);
    color += (hash(floor(frag)) - 0.5) * 0.025;
    return vec4(clamp(color, 0.0, 1.0), 1.0);
}

void main() {
    vec2 frag = FlutterFragCoord().xy;
    vec2 size = max(uSize, vec2(1.0));
    fragColor = uMode < 0.5 ? glass(frag, size) : autumn(frag, size);
}
