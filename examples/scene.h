#pragma once
// Original procedural scene for the sample; no photos, fonts or external
// assets.
#include "OurLiquidGlassLens.h"
#include <cmath>
#include <cstdint>
#include <vector>
namespace sample {
inline constexpr int W = 900, H = 420;
struct Pixel {
  std::uint8_t r, g, b, a;
};
static_assert(sizeof(Pixel) == 4);
using Image = std::vector<Pixel>;
struct Color {
  float r, g, b;
};
inline float sat(float x) { return std::clamp(x, 0.f, 1.f); }
inline Color mix(Color a, Color b, float t) {
  t = sat(t);
  return {a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t};
}
inline std::uint8_t byte(float v) {
  return (std::uint8_t)std::lround(255 * sat(v));
}
inline Image scene() {
  Image out(W * H);
  for (int j = 0; j < H; ++j)
    for (int i = 0; i < W; ++i) {
      const float x = (i + .5f) / W, y = (j + .5f) / H;
      Color c = mix({.10f, .18f, .31f}, {.48f, .72f, .72f}, y * 1.35f);
      float sx = (x - .69f) * W / H, sy = y - .26f, rad = std::hypot(sx, sy);
      c = mix(c, {.93f, .59f, .38f}, .47f * std::exp(-rad * rad * 13.f));
      c = mix(c, {1.f, .82f, .57f}, sat((.088f - rad) * H + .5f));
      const float ridge = .48f + .097f * std::sin(x * 7.f + .4f) +
                          .037f * std::sin(x * 17.f + .7f) +
                          .013f * std::sin(x * 38.f);
      c = mix(c, {.28f, .47f, .51f}, sat((y - ridge) * H + .5f));
      const float middle = .57f + .13f * std::sin(x * 6.2f + .1f) +
                           .043f * std::sin(x * 14.f + 2.f);
      c = mix(c, {.16f, .34f, .38f}, sat((y - middle) * H + .5f));
      const float lower = .78f - .16f * std::sin(x * 5.2f - .9f) -
                          .048f * std::sin(x * 13.f + 1.6f);
      c = mix(c, mix({.10f, .27f, .32f}, {.07f, .17f, .25f}, (y - lower) * 3.f),
              sat((y - lower) * H + .5f));
      // Map contours make displacement readable even on the deep green slope.
      if (y > lower) {
        float q = (y - lower) * 19.f + .5f;
        float d = std::abs(q - std::round(q)) * H / 19;
        c = mix(c, {.45f, .68f, .65f}, .38f * sat(1.f - d));
      }
      // Twin cartographic flight lines. They pass through both shoulders.
      for (int n = 0; n < 2; ++n) {
        const float k =
            .32f + .38f * x + .055f * std::sin(x * 12.f - .8f) + .023f * n;
        float d = std::abs(y - k) * H;
        c = mix(c, n ? Color{.99f, .63f, .28f} : Color{.97f, .88f, .72f},
                (n ? .9f : .82f) * sat(2.1f - d));
      }
      out[j * W + i] = {byte(c.r), byte(c.g), byte(c.b), 255};
    }
  return out;
}
inline ourglass::Lens lens(int mode) {
  constexpr float cx = W * .5f, cy = H * .55f, w = 700, h = 106, r = 47;
  auto l = mode == 0 ? ourglass::pureLens(cx, cy, w, h, r, 1.5f)
                     : ourglass::prism(cx, cy, w, h, r, 1.5f);
  if (mode == 2)
    l.bend = 0;
  if (mode == 3) {
    l.y += 6.f;
    l.halfH = 75;
    l.wing = 174;
    l.wingHeight = 150;
    l.baseHeight = 73;
    l.overlap = 22;
    l.wingRadius = 45;
  }
  if (mode == 4) {
    l = ourglass::pureLens(cx, cy, w, h, r, 1.5f);
    l.bend = 0;
  }
  return l;
}
// Separable Gaussian on byte-encoded sRGB values, clamped to the fixture.
// The Windows and software render examples use exactly this t1; clients can
// instead use the adapter's cached Direct2D effect or leave t1 unbound.
inline Image softBackdrop(const Image &src, float sigma) {
  const int r = (int)std::ceil(3 * sigma);
  std::vector<float> weights(2 * r + 1);
  float total = 0;
  for (int k = -r; k <= r; ++k) {
    float t = std::exp(-.5f * k * k / (sigma * sigma));
    weights[k + r] = t;
    total += t;
  }
  for (auto &t : weights)
    t /= total;
  std::vector<Color> tmp(W * H);
  Image dst(W * H);
  for (int y = 0; y < H; ++y)
    for (int x = 0; x < W; ++x) {
      Color c{};
      for (int k = -r; k <= r; ++k) {
        auto p = src[y * W + std::clamp(x + k, 0, W - 1)];
        float f = weights[k + r];
        c.r += p.r * f;
        c.g += p.g * f;
        c.b += p.b * f;
      }
      tmp[y * W + x] = c;
    }
  for (int y = 0; y < H; ++y)
    for (int x = 0; x < W; ++x) {
      Color c{};
      for (int k = -r; k <= r; ++k) {
        auto p = tmp[std::clamp(y + k, 0, H - 1) * W + x];
        float f = weights[k + r];
        c.r += p.r * f;
        c.g += p.g * f;
        c.b += p.b * f;
      }
      dst[y * W + x] = {byte(c.r / 255), byte(c.g / 255), byte(c.b / 255), 255};
    }
  return dst;
}
inline Image composite(const Image &glass, const Image &bg) {
  Image result(bg.size());
  for (size_t i = 0; i < bg.size(); ++i) {
    Pixel a = glass[i], b = bg[i];
    float f = (255 - a.a) / 255.f;
    result[i] = {byte((a.r + b.r * f) / 255), byte((a.g + b.g * f) / 255),
                 byte((a.b + b.b * f) / 255), 255};
  }
  return result;
}
} // namespace sample
