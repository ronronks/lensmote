#version 460 core
#include <flutter/runtime_effect.glsl>

// Monitoring aids, computed per pixel on the GPU so they cost no delay.

uniform vec2 uSize;       // Viewfinder size in logical pixels.
uniform vec2 uPicture;    // Live view size in its own pixels.
uniform float uPeaking;   // 1 marks sharp edges.
uniform float uZebra;     // Brightness from 0 to 1 where stripes start, 0 for none.
uniform float uFalse;     // 1 replaces color with an exposure map.
uniform float uLog;       // 1 converts S-Log3 to normal contrast.
uniform float uMirror;    // 1 flips left and right.
uniform sampler2D uFrame;

out vec4 fragColor;

const vec3 kLuma = vec3(0.2126, 0.7152, 0.0722);

float luma(vec2 uv) {
  return dot(texture(uFrame, uv).rgb, kLuma);
}

vec3 fromLog(vec3 code) {
  // Sony's S-Log3 curve back to light, then the usual gamma for screens.
  vec3 value = code * 1023.0;
  vec3 high = pow(vec3(10.0), (value - 420.0) / 261.5) * 0.19 - 0.01;
  vec3 low = (value - 95.0) * 0.01125 / 76.2102946929;
  vec3 light = max(mix(low, high, step(vec3(171.2102946929), value)), 0.0);
  return pow(clamp(light, 0.0, 1.0), vec3(1.0 / 2.2));
}

vec3 exposureMap(float y) {
  if (y < 0.03) return vec3(0.36, 0.13, 0.55);  // Crushed blacks.
  if (y < 0.10) return vec3(0.13, 0.33, 0.78);  // Nearly black.
  if (y >= 0.38 && y < 0.45) return vec3(0.25, 0.68, 0.29);  // Middle gray.
  if (y >= 0.52 && y < 0.60) return vec3(0.93, 0.56, 0.62);  // Light skin.
  if (y >= 0.97) return vec3(0.90, 0.16, 0.12);  // Clipped.
  if (y >= 0.90) return vec3(0.97, 0.80, 0.20);  // Nearly clipped.
  return vec3(y);
}

void main() {
  vec2 position = FlutterFragCoord().xy;
  vec2 uv = position / uSize;
  if (uMirror > 0.5) uv.x = 1.0 - uv.x;

  vec3 color = texture(uFrame, uv).rgb;
  float y = dot(color, kLuma);
  vec3 result = uLog > 0.5 ? fromLog(color) : color;

  if (uFalse > 0.5) {
    result = exposureMap(y);
  } else if (uZebra > 0.0 && y >= uZebra) {
    float stripe = step(0.5, fract((position.x + position.y) / 10.0));
    result = mix(result, vec3(0.08), stripe * 0.75);
  }

  if (uPeaking > 0.5) {
    vec2 texel = 1.0 / uPicture;
    float a = luma(uv + texel * vec2(-1.0, -1.0));
    float b = luma(uv + texel * vec2(0.0, -1.0));
    float c = luma(uv + texel * vec2(1.0, -1.0));
    float d = luma(uv + texel * vec2(-1.0, 0.0));
    float e = luma(uv + texel * vec2(1.0, 0.0));
    float f = luma(uv + texel * vec2(-1.0, 1.0));
    float g = luma(uv + texel * vec2(0.0, 1.0));
    float h = luma(uv + texel * vec2(1.0, 1.0));
    vec2 slope = vec2(c + 2.0 * e + h - a - 2.0 * d - f, f + 2.0 * g + h - a - 2.0 * b - c);
    result = mix(result, vec3(1.0, 0.18, 0.14), smoothstep(0.32, 0.55, length(slope)));
  }

  fragColor = vec4(result, 1.0);
}
