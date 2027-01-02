#version 300 es
precision highp float;

#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;
uniform vec2 uPointer;
uniform vec2 uLagA;
uniform vec2 uLagB;
uniform vec2 uVelocity;
uniform float uPhase;
uniform vec4 uBase;
uniform vec4 uDeep;
uniform vec4 uEspresso;
uniform vec4 uChocolate;
uniform vec4 uWarm;
uniform vec4 uHighlight;

out vec4 fragColor;

float hash21(vec2 p) {
  vec3 p3 = fract(vec3(p.xyx) * 0.1031);
  p3 += dot(p3, p3.yzx + 33.33);
  return fract((p3.x + p3.y) * p3.z);
}

// Soft fluid pool: 1 at the centre, fading smoothly to 0.
float pool(vec2 d, float radius, float sharpness) {
  float r = dot(d, d) / (radius * radius);
  return 1.0 / (1.0 + r * r * sharpness);
}

void main() {
  vec2 frag = FlutterFragCoord().xy;
  vec2 uv = frag / uSize;
  float aspect = uSize.x / max(uSize.y, 1.0);
  vec2 p = (uv - 0.5) * vec2(aspect, 1.0);

  vec2 c0 = (uPointer - 0.5) * vec2(aspect, 1.0);
  vec2 c1 = (uLagA - 0.5) * vec2(aspect, 1.0);
  vec2 c2 = (uLagB - 0.5) * vec2(aspect, 1.0);

  float dark = 1.0 - smoothstep(
    0.08,
    0.45,
    dot(uBase.rgb, vec3(0.299, 0.587, 0.114))
  );

  // Domain warp: a swirled flow field that stirs the coffee like cream poured
  // into it. Anchored to uPhase, so the frame is perfectly still at rest.
  vec2 warp1 = vec2(
    sin(p.y * 2.7 + uPhase * 1.1 + 1.3 * sin(p.x * 1.6 + 0.7)),
    cos(p.x * 2.3 - uPhase * 0.9 + 1.3 * cos(p.y * 1.5 - uPhase * 0.5))
  ) * 0.17;
  vec2 wp = p + warp1;
  vec2 warp2 = vec2(
    sin(wp.y * 5.4 - uPhase * 1.5 + 0.8),
    cos(wp.x * 4.8 + uPhase * 1.3 + 1.1)
  ) * 0.055;
  vec2 q = wp + warp2;

  vec2 d0v = q - c0;
  vec2 pd = p - c0;
  // Gentle vortex around the cursor lets the fluid swirl as it is stirred.
  vec2 swirl = vec2(-d0v.y, d0v.x) * (0.22 * exp(-dot(d0v, d0v) * 3.5));
  q += swirl;

  // Pointer velocity stretches the leading pool into a poured, liquid shape.
  float speedRaw = length(uVelocity);
  vec2 dir = speedRaw > 0.0001 ? uVelocity / speedRaw : vec2(1.0, 0.0);
  vec2 perp = vec2(-dir.y, dir.x);
  float stretch = 1.0 + clamp(speedRaw * 1.2, 0.0, 1.1);
  vec2 d0 = q - c0;
  float a0 = dot(d0, dir) / stretch;
  float b0 = dot(d0, perp);
  float lead = 1.0 / (1.0 + pow((a0 * a0 + b0 * b0) / (0.32 * 0.32), 2.0) * 1.5);

  // Trailing pools follow at different rates, giving the wake a poured feel.
  float trailA = pool(q - c1, 0.40, 1.3);
  float trailB = pool(q - c2, 0.50, 1.1);

  // Ambient pools keep the resting composition layered and atmospheric. They
  // drift a touch with the motion phase so the whole surface stirs together.
  vec2 restA = vec2(-0.44 * aspect, -0.30) +
      0.05 * vec2(sin(uPhase * 0.7), cos(uPhase * 0.5));
  vec2 restB = vec2(0.42 * aspect, 0.34) +
      0.05 * vec2(cos(uPhase * 0.6), sin(uPhase * 0.8));
  vec2 restC = vec2(-0.30 * aspect, 0.44) +
      0.04 * vec2(sin(uPhase * 0.9 + 1.0), cos(uPhase * 0.7));
  float ambientA = pool(q - restA, 0.66, 1.0);
  float ambientB = pool(q - restB, 0.72, 0.9);
  float ambientC = pool(q - restC, 0.56, 1.1);

  float field = 0.80 * lead +
      0.68 * trailA +
      0.54 * trailB +
      0.66 * ambientA +
      0.58 * ambientB +
      0.46 * ambientC;

  // Flowing ribbons bend the field's iso-lines into liquid strands, the way
  // milk marbles through coffee.
  float flowA = sin(q.x * 4.6 + q.y * 3.3 + warp1.x * 8.5 - uPhase * 1.5);
  float flowB = sin(q.x * 7.4 - q.y * 5.6 + warp2.y * 12.0 + uPhase * 1.2 + 1.7);
  float ribbon = pow(1.0 - abs(flowA), 4.0);

  float t = clamp(field / 2.3, 0.0, 1.0);
  float marbled = clamp(t + 0.15 * flowA + 0.05 * flowB, 0.0, 1.0);

  vec3 col = mix(uBase.rgb, uDeep.rgb, smoothstep(0.02, 0.30, marbled));
  col = mix(col, uEspresso.rgb, smoothstep(0.18, 0.52, marbled));
  col = mix(col, uChocolate.rgb, smoothstep(0.40, 0.74, marbled));
  col = mix(col, uWarm.rgb, smoothstep(0.66, 0.98, marbled));

  // Silky strands slide along the fluid crests: warm light strands on the dark
  // coffee surfaces, latte-brown veins on the cream surfaces.
  float speed = clamp(speedRaw * 2.0, 0.0, 1.0);
  float halo = exp(-dot(pd, pd) * 3.0);
  float crest = smoothstep(0.45, 0.95, marbled);
  float strands = ribbon * (0.35 + 0.65 * crest);
  float light = 1.0 - dark;
  vec3 ribbonTint = mix(uHighlight.rgb, uChocolate.rgb, light);
  col = mix(col, ribbonTint, strands * mix(0.11, 0.20, light));

  // Broad, soft warm halo around the cursor. Kept low so the glow reads as
  // lighting moving through the liquid, never as a hard hotspot.
  float haloMix = clamp(halo * (0.15 + 0.10 * speed), 0.0, 0.30);
  col = mix(col, uHighlight.rgb, haloMix);

  // Gentle vignette: deeper at the edges, calmer where content sits.
  float edge = smoothstep(0.35, 1.25, length(p * vec2(0.78, 0.9)));
  col *= 1.0 - edge * mix(0.05, 0.28, dark);

  // Dither to avoid banding across the smooth gradient.
  col += (hash21(frag) - 0.5) / 255.0;

  fragColor = vec4(clamp(col, 0.0, 1.0), 1.0);
}
