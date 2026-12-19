#pragma once
// OurLiquidGlass | Copyright (c) 2026 Kitaezshee | MIT
#include <algorithm>
#include <cmath>
#include <cstddef>
namespace ourglass {
struct Lens {
  float x, y, halfW, halfH;
  float radius, bevel, ior, dispersion;
  float mouseX, mouseY, hover, opacity;
  float red, green, blue, tint;
  float frost = 1.6f, captureWidth = 0.f, captureHeight = 0.f, border = 1.f;
  float bend = 1.f, depth = 1.f, adapt = .85f, panel = 0.f;
  float saturation = 1.f, sheen = 1.f, stroke = 1.f, material = 0.f;
  float sampleDX = 0.f, sampleDY = 0.f, rimSoftness = .52f, rimMix = .86f;
  // Names retained for binary/source compatibility. reserved0 selects the
  // main-Dock optical role (1); reserved1 is the clear-coat profile (5).
  float prism = 0.f, iris = 0.f, reserved0 = 0.f, reserved1 = 0.f;
  // Surface extension, relative to the bottom right of the combined lens.
  float wing = 0, wingHeight = 0, wingRadius = 0, baseHeight = 0;
  float overlap = 0, phase = 0, artX = 0, artY = 0;
  float artR = 0, artG = 0, artB = 0, artSize = 0;
  // padding151: 0 = legacy, 1 + haze = the unjoined main Dock family.
  float response = 0, unit = 1, freeGlass = 0, padding151 = 0;
};
static_assert(sizeof(Lens) == 13 * 16 && offsetof(Lens, saturation) == 6 * 16 &&
              offsetof(Lens, sampleDX) == 7 * 16 &&
              offsetof(Lens, prism) == 8 * 16);
static_assert(offsetof(Lens, wing) == 144 && offsetof(Lens, artR) == 176 &&
                  offsetof(Lens, response) == 192,
              "Material b0 layout mismatch");

// Pixel-space geometry. Preset values mirror the 1.51 / 1.4 Prism setup.
inline Lens prism(float centerX, float centerY, float width, float height,
                  float radius, float dpiScale = 1.f, bool light = false) {
  Lens l{};
  l.x = centerX;
  l.y = centerY;
  l.halfW = width * .5f;
  l.halfH = height * .5f;
  l.radius = (std::min)(radius, (std::min)(l.halfW, l.halfH));
  l.bevel = (std::min)(l.radius, .20f * height);
  l.ior = 1.48f;
  l.opacity = 1.f;
  auto linear = [](int c) { return std::pow(c / 255.f, 2.2f); };
  l.red = linear(light ? 215 : 28);
  l.green = linear(light ? 217 : 28);
  l.blue = linear(light ? 222 : 30);
  l.tint = 65 * .0038f * .92f * .78f;
  l.frost = 17 * .15f * dpiScale * .285f;
  l.border = .53f * .80f;
  l.bend = .97f * 1.22f;
  l.depth = 1.f;
  l.adapt = .88f;
  l.saturation = 1.06f;
  l.sheen = .60f * .72f;
  l.stroke = .60f;
  l.rimSoftness = .32f * .32f;
  l.rimMix = std::sqrt(.86f);
  l.prism = 1.f;
  l.response = 1.f;
  l.unit = dpiScale;
  return l;
}

// Main, unjoined Dock. "Clean Lens" tuning + the 1.53.11 sampled rim response.
// width/height/radius are physical pixels; unit scales only the fine optics.
inline Lens pureLens(float cx, float cy, float width, float height,
                     float radius, float dpiScale = 1.f, bool light = false,
                     float haze = .04f) {
  auto l = prism(cx, cy, width, height, radius, dpiScale, light);
  l.bevel = height * (.038f + .28f * .16f);
  l.tint = 52.f * .0038f * .66f * .78f;
  l.frost = 20.f * .73f * .15f * dpiScale * .82f;
  l.border = .77f * .74f;
  l.bend = 1.10f * .88f;
  l.depth = 1.f;
  l.adapt = .88f;
  l.saturation = 1.03f;
  l.sheen = .58f * .70f;
  l.stroke = .65f;
  l.rimSoftness = .62f;
  l.rimMix = .82f * .90f;
  l.prism = .36f;
  l.iris = 0.f;
  l.reserved0 = 1.f;
  l.reserved1 = 5.f;
  l.response = 1.f;
  l.unit = dpiScale;
  l.padding151 = 1.f + std::clamp(haze, 0.f, 1.f);
  return l;
}
} // namespace ourglass
