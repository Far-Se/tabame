#version 460 core
#include <flutter/runtime_effect.glsl>

// Tightly packed floats, matching _FrontierMapPainter in frontier_surface.dart:
// size (2), camera (2), dark (1), ground (3), ink (3), water (3), ground alpha (1).
//
// A hand-inked frontier map on worn parchment, printed in one sepia ink:
// - paper: blotchy aging, fibres, grain, coffee rings, and fold creases that
//   split the sheet into panels that aged a little differently;
// - mountains: hachures, short strokes running downhill, heavier on slopes
//   that face away from a north-west light;
// - lowlands: woodland stipple and thin wandering rivers;
// - water: a grey wash, an inked shore, waterlining that follows the coast,
//   and broken engraved lines across open water;
// - a worn, darkened border that stays with the window.
// The map moves with uCamera; the worn border does not. Output is premultiplied.
uniform vec2 uSize;
uniform vec2 uCamera;
uniform float uDark;
uniform vec3 uGround;
uniform vec3 uInk;
uniform vec3 uWater;
uniform float uGroundAlpha;

out vec4 fragColor;

// Strength of everything printed on the paper. Lower it to quiet the map.
const float kDetail = 0.6;
// Terrain height of the shoreline, and where the hachured hills begin.
const float kSea = 0.37;
const float kHills = 0.56;
// Hachure grid, px.
const float kHatch = 7.0;
// Fold panel size, px.
const vec2 kPanel = vec2(230.0, 170.0);

// Sin-free hash: stable at large coordinates on every GPU precision.
float hash(vec2 p) {
    vec3 p3 = fract(vec3(p.xyx) * 0.1031);
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
}

float noise(vec2 p) {
    vec2 i = floor(p);
    vec2 f = fract(p);
    vec2 u = f * f * (3.0 - 2.0 * f);
    float a = hash(i);
    float b = hash(i + vec2(1.0, 0.0));
    float c = hash(i + vec2(0.0, 1.0));
    float d = hash(i + vec2(1.0, 1.0));
    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

// Height in roughly [0, 1].
float terrain(vec2 p) {
    vec2 q = p / 260.0;
    float v = 0.0;
    float amp = 0.5;
    for (int i = 0; i < 4; i++) {
        v += amp * noise(q);
        q = q * 2.07 + vec2(13.1, 7.7);
        amp *= 0.5;
    }
    return v / 0.9375;
}

// A warped field whose 0.5 isoline is drawn as rivers.
float riverField(vec2 p) {
    vec2 warp = vec2(noise(p / 60.0 + 4.0), noise(p / 60.0 + 9.0)) * 40.0;
    return noise((p + warp) / 210.0 + 23.0);
}

// Coverage of a pen line of the given width at a distance from its centre.
float stroke(float dist, float width) {
    return 1.0 - smoothstep(width * 0.5, width * 0.5 + 0.8, dist);
}

// Distance from p to a segment through c along unit d, half length r.
float segment(vec2 p, vec2 c, vec2 d, float r) {
    vec2 q = p - c;
    float t = clamp(dot(q, d), -r, r);
    return length(q - d * t);
}

// Composites one printed mark over the sheet, scaled by kDetail.
vec4 over(vec4 dst, vec3 rgb, float a) {
    a = clamp(a * kDetail, 0.0, 1.0);
    return vec4(rgb * a + dst.rgb * (1.0 - a), a + dst.a * (1.0 - a));
}

void main() {
    vec2 frag = FlutterFragCoord().xy;
    vec2 size = max(uSize, vec2(1.0));
    vec2 world = frag + uCamera;

    // Stains darken a light sheet and a dark one alike; bleach lifts both.
    vec3 stain = mix(uInk, vec3(0.0), uDark);
    vec3 bleach = mix(vec3(1.0), uInk, uDark);

    vec4 acc = vec4(uGround * uGroundAlpha, uGroundAlpha);

    // ---- Paper ------------------------------------------------------------
    // The sheet was folded into panels; each aged a little differently and
    // tilts toward or away from the light.
    vec2 fold = world / kPanel;
    vec2 panel = floor(fold);
    vec2 inPanel = fract(fold) * kPanel;
    vec2 toNext = kPanel - inPanel;
    float age = hash(panel + 11.0) - 0.5;
    acc = over(acc, age > 0.0 ? stain : bleach, abs(age) * 0.10);
    float tilt = (inPanel.x / kPanel.x - 0.5) * (mod(panel.x, 2.0) < 0.5 ? 1.0 : -1.0);
    acc = over(acc, tilt > 0.0 ? stain : bleach, abs(tilt) * 0.07);
    // Creases: a shadow on one side, a worn highlight on the other.
    float crease = max(1.0 - smoothstep(0.0, 1.5, inPanel.x), 1.0 - smoothstep(0.0, 1.5, inPanel.y));
    float ridge = max(1.0 - smoothstep(0.0, 1.5, toNext.x), 1.0 - smoothstep(0.0, 1.5, toNext.y));
    acc = over(acc, stain, crease * 0.24);
    acc = over(acc, bleach, ridge * 0.20);

    // Blotches, fibres, and grain.
    float blotch = noise(world / 85.0 + 31.0) * 0.65 + noise(world / 23.0 + 7.0) * 0.35 - 0.5;
    acc = over(acc, blotch > 0.0 ? stain : bleach, abs(blotch) * 0.18);
    float fibre = noise(world * vec2(0.035, 0.6) + 3.0) - 0.5;
    acc = over(acc, fibre > 0.0 ? bleach : stain, abs(fibre) * 0.06);
    float grain = hash(floor(world)) - 0.5;
    acc = over(acc, grain > 0.0 ? bleach : stain, abs(grain) * 0.07);

    // A coffee ring in some 300 px cells: darker at the rim, a faint pool inside.
    vec2 ringCell = floor(world / 300.0);
    if (hash(ringCell + 5.0) > 0.62) {
        vec2 ringCenter = (ringCell + 0.25 + 0.5 * vec2(hash(ringCell + 1.3), hash(ringCell + 2.9))) * 300.0;
        float ringRadius = 26.0 + 30.0 * hash(ringCell + 4.4);
        float r = length(world - ringCenter) + (noise(world / 9.0) - 0.5) * 3.0;
        float rim = 1.0 - smoothstep(0.0, 2.2, abs(r - ringRadius));
        float pool = (1.0 - smoothstep(ringRadius * 0.2, ringRadius, r)) * 0.3;
        acc = over(acc, stain, (rim * 0.5 + pool) * 0.16);
    }

    // ---- Terrain ----------------------------------------------------------
    float h = terrain(world);
    float hx = terrain(world + vec2(1.0, 0.0)) - h;
    float hy = terrain(world + vec2(0.0, 1.0)) - h;
    float slope = max(length(vec2(hx, hy)), 0.00001);

    if (h < kSea) {
        float depth = (kSea - h) / slope;
        acc = over(acc, uWater, 0.70);
        // Waterlining: lines every 4.5 px out from the shore, fading offshore.
        float lining = abs(fract(depth / 4.5 + 0.5) - 0.5) * 4.5;
        float fade = 1.0 - smoothstep(4.0, 19.0, depth);
        acc = over(acc, stain, stroke(lining, 0.8) * fade * step(2.0, depth) * 0.55);
        // Open water: broken horizontal strokes, as an engraver would cut them.
        float row = abs(fract(world.y / 4.0 + 0.5) - 0.5) * 4.0;
        float broken = step(0.4, noise(vec2(world.x / 14.0, floor(world.y / 4.0 + 0.5) * 3.1)));
        acc = over(acc, stain, stroke(row, 0.7) * smoothstep(14.0, 30.0, depth) * broken * 0.28);
    } else {
        // Hills: one hachure per jittered cell, running downhill. Strokes on
        // slopes that face away from a north-west light are longer and darker.
        vec2 cellId = floor(world / kHatch);
        vec2 jitter = vec2(hash(cellId + 1.7), hash(cellId + 8.3)) - 0.5;
        vec2 c = (cellId + 0.5 + jitter * 0.35) * kHatch;
        float hc = terrain(c);
        if (hc > kHills - 0.04) {
            vec2 g = vec2(terrain(c + vec2(1.0, 0.0)) - hc, terrain(c + vec2(0.0, 1.0)) - hc);
            float steep = length(g);
            vec2 downhill = steep > 0.000001 ? -g / steep : vec2(0.0, 1.0);
            float facing = 0.5 - 0.5 * dot(downhill, vec2(-0.7071, -0.7071));
            float strength = smoothstep(kHills - 0.04, kHills + 0.10, hc) * smoothstep(0.0015, 0.006, steep);
            float d = segment(world, c, downhill, kHatch * mix(0.22, 0.46, strength));
            acc = over(acc, stain, stroke(d, mix(0.7, 1.2, facing)) * strength * mix(0.25, 0.60, facing));
        }

        // Woodland stipple in some lowland patches.
        float woods = noise(world / 120.0 + 17.0);
        if (woods > 0.6 && h < kHills) {
            vec2 dotCell = floor(world / 5.0);
            vec2 dotCenter = (dotCell + 0.5 + (vec2(hash(dotCell), hash(dotCell + 9.1)) - 0.5) * 0.6) * 5.0;
            float present = step(0.45, hash(dotCell + 3.3));
            acc = over(acc, stain, stroke(length(world - dotCenter), 1.5) * present * smoothstep(0.6, 0.72, woods) * 0.45);
        }

        // Rivers wander through the lowlands and stop at the shore.
        float rv = riverField(world);
        vec2 rd = vec2(riverField(world + vec2(1.0, 0.0)) - rv, riverField(world + vec2(0.0, 1.0)) - rv);
        float riverDist = abs(rv - 0.5) / max(length(rd), 0.00001);
        float lowland = 1.0 - smoothstep(kHills - 0.06, kHills, h);
        acc = over(acc, stain, stroke(riverDist, 1.1) * lowland * 0.55);
    }

    // Inked shoreline, straddling the water edge.
    float shore = abs(h - kSea) / slope;
    acc = over(acc, stain, stroke(shore, 1.2) * 0.70);

    // ---- Worn border ------------------------------------------------------
    // Irregular darkening toward the window edge; it does not pan.
    vec2 fromEdge = min(frag, size - frag);
    float edge = min(fromEdge.x, fromEdge.y) + (noise(frag / 14.0) - 0.5) * 14.0;
    float wear = (1.0 - smoothstep(0.0, 48.0, edge)) * 0.22 + (1.0 - smoothstep(0.0, 8.0, edge)) * 0.16;
    acc = over(acc, stain, wear);

    fragColor = vec4(clamp(acc.rgb, 0.0, 1.0), clamp(acc.a, 0.0, 1.0));
}
