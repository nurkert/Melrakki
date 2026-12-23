// SPDX-License-Identifier: AGPL-3.0-or-later
// Liquid glass: the rim refracts the background like a lens. Same optics as
// the draft (docs/design/graph.js): displacement grows with the square of the
// closeness to the rim. All lengths are physical pixels of the window.
#version 460 core
#include <flutter/runtime_effect.glsl>

precision highp float;

uniform vec2 uTexture;   // Set by the engine: size of the backdrop texture.
uniform vec4 uRect;      // Left, top, width, height of the surface.
uniform float uRadius;
uniform float uBand;     // Width of the refracting rim.
uniform float uStrength; // Largest displacement.
uniform float uSoftness; // Radius of the light blur.
uniform vec4 uTint;      // Straight alpha.

uniform sampler2D uBackdrop;

out vec4 fragColor;

const vec3 kLuma = vec3(0.2126, 0.7152, 0.0722);
const float kSaturation = 1.5;
const int kTaps = 16;
const float kGoldenAngle = 2.39996323;

vec3 backdrop(vec2 at) {
  vec2 uv = clamp(at / uTexture, 0.0, 1.0);
#ifdef IMPELLER_TARGET_OPENGLES
  uv.y = 1.0 - uv.y;
#endif
  return texture(uBackdrop, uv).rgb;
}

// Samples on a spiral, denser and heavier in the middle. An ImageFilter.blur
// composed below this shader would blur the whole window for each surface.
vec3 softBackdrop(vec2 at) {
  vec3 sum = backdrop(at);
  float weights = 1.0;
  for (int i = 1; i <= kTaps; i++) {
    float share = float(i) / float(kTaps);
    float angle = float(i) * kGoldenAngle;
    float weight = exp(-2.0 * share);
    sum += backdrop(at + vec2(cos(angle), sin(angle)) * sqrt(share) * uSoftness) * weight;
    weights += weight;
  }
  return sum / weights;
}

void main() {
  vec2 position = FlutterFragCoord().xy;
  vec2 halfSize = uRect.zw * 0.5;
  vec2 p = position - uRect.xy - halfSize;
  vec2 q = abs(p) - (halfSize - uRadius);

  // Outward normal and distance to the rim of a rounded rectangle.
  vec2 corner = max(q, vec2(0.0));
  float cornerLength = length(corner);
  vec2 normal = cornerLength > 0.0
      ? corner / cornerLength
      : (q.x > q.y ? vec2(1.0, 0.0) : vec2(0.0, 1.0));
  float inside = uRadius - (cornerLength + min(max(q.x, q.y), 0.0));

  float rim = clamp(1.0 - inside / uBand, 0.0, 1.0);
  vec2 source = position - sign(p) * normal * rim * rim * uStrength;

  vec3 color = softBackdrop(source);
  color = clamp(mix(vec3(dot(color, kLuma)), color, kSaturation), 0.0, 1.0);
  fragColor = vec4(mix(color, uTint.rgb, uTint.a), 1.0);
}
