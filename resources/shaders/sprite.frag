#version 460 core
#include <flutter/runtime_effect.glsl>

// Tightly packed floats, matching _SpritePainter in sprite_surface.dart:
// size (2), cell (1), pointer (2), glow (1), frame (1), twinkle (1), dark (1),
// ground (3), lift (3), shade (3), spark (3), ground alpha (1).
//
// Everything is evaluated once per sprite cell, so the field is drawn in
// chunky pixels: a checkerboard ground, Bayer-dithered light and shade along
// the rim, a dithered pool under the pointer, and a few stars that twinkle in
// the rim at sprite frame rate. Output is premultiplied.
uniform vec2 uSize;
uniform float uCell;
uniform vec2 uPointer;
uniform float uGlow;
uniform float uFrame;
uniform float uTwinkle;
uniform float uDark;
uniform vec3 uGround;
uniform vec3 uLift;
uniform vec3 uShade;
uniform vec3 uSpark;
uniform float uGroundAlpha;

out vec4 fragColor;

// 2x2 Bayer matrix [[0, 2], [3, 1]] without arrays.
float bayer2(vec2 p) {
    p = mod(p, 2.0);
    return mod(2.0 * p.x + 3.0 * p.y, 4.0);
}

// 4x4 ordered-dither threshold in (0, 1).
float bayer4(vec2 p) {
    return (4.0 * bayer2(p) + bayer2(floor(p * 0.5)) + 0.5) / 16.0;
}

float hash(vec2 p) {
    return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

vec4 over(vec4 dst, vec3 rgb, float a) {
    return vec4(rgb * a + dst.rgb * (1.0 - a), a + dst.a * (1.0 - a));
}

void main() {
    vec2 frag = FlutterFragCoord().xy;
    vec2 size = max(uSize, vec2(1.0));
    float cell = max(uCell, 1.0);
    vec2 id = floor(frag / cell);
    vec2 c = (id + 0.5) * cell;
    float threshold = bayer4(id);

    vec4 acc = vec4(uGround * uGroundAlpha, uGroundAlpha);

    // Checkerboard ground, six cells per tile.
    vec2 tile = floor(id / 6.0);
    float checker = mod(tile.x + tile.y, 2.0);
    acc = over(acc, uLift, checker * mix(0.22, 0.34, uDark));

    // Rim light from the top-left, rim shade toward the bottom-right. The
    // band is narrow so titles in the middle sit on the plain checkerboard.
    vec2 fromEdge = min(c, size - c);
    float edgeDist = min(fromEdge.x, fromEdge.y);
    float rim = 1.0 - smoothstep(0.0, cell * 7.0, edgeDist);
    float diag = clamp((c.x / size.x + c.y / size.y) * 0.5, 0.0, 1.0);
    float litLevel = rim * clamp(1.0 - diag * 1.8, 0.0, 1.0) * 0.85;
    float shadeLevel = rim * smoothstep(0.30, 0.90, diag);
    acc = over(acc, uLift, step(threshold, litLevel) * mix(0.55, 0.75, uDark));
    acc = over(acc, uShade, step(threshold, shadeLevel) * 0.6);

    // Pointer pool: ordered dither makes the falloff a stepped pixel disc.
    if (uGlow > 0.001) {
        float d = length(c - uPointer) / (cell * 20.0);
        float pool = (1.0 - smoothstep(0.12, 1.0, d)) * uGlow;
        acc = over(acc, uLift, step(threshold, pool * 0.8) * mix(0.45, 0.65, uDark));
    }

    // Stars: at most one per 9x9-cell slot, only where the slot's star lands
    // in the rim. Each one grows from a dot to a plus and back.
    vec2 slot = floor(id / 9.0);
    float h = hash(slot);
    if (h > 0.58) {
        vec2 starCell = slot * 9.0 + floor(vec2(hash(slot + 3.1), hash(slot + 7.7)) * 5.0) + 2.0;
        vec2 starCenter = (starCell + 0.5) * cell;
        vec2 starEdge = min(starCenter, size - starCenter);
        float starDist = min(starEdge.x, starEdge.y);
        float zone = step(cell * 3.0, starDist) * (1.0 - step(cell * 8.0, starDist));
        vec2 q = abs(id - starCell);

        float phase = mod(uFrame + floor(h * 97.0), 18.0);
        float stage = phase < 0.5 ? 1.0 : phase < 1.5 ? 2.0 : phase < 2.5 ? 3.0 : phase < 3.5 ? 2.0 : phase < 4.5 ? 1.0 : 0.0;
        // Without motion a few stars stay lit as single dots.
        stage = mix(h > 0.82 ? 1.0 : 0.0, stage, uTwinkle);

        float star = 0.0;
        if (stage > 0.5 && q.x + q.y < 0.5) star = 1.0;
        if (stage > 1.5 && q.x + q.y < 1.5 && min(q.x, q.y) < 0.5) star = 1.0;
        if (stage > 2.5 && q.x + q.y < 2.5 && min(q.x, q.y) < 0.5 && max(q.x, q.y) > 1.5) star = 0.6;
        acc = over(acc, uSpark, star * zone * 0.9);
    }

    fragColor = vec4(clamp(acc.rgb, 0.0, 1.0), clamp(acc.a, 0.0, 1.0));
}
