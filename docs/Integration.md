# Integration notes

[Overview](../README.md) · [C++ example](../examples/demo.cpp) · [Shader](../shaders/OurLiquidGlass.hlsl)

## Render contract

Use an SDR scene in physical pixels. Supply a background that excludes the lens and foreground controls. Keep the scene stable while updating lens coordinates. A system backdrop does not automatically supply a shader resource.

| Binding | Data |
| --- | --- |
| t0 | Opaque sRGB-encoded BGRA8 image with an SRGB shader resource view. Hardware decodes the colour. |
| t1 | Optional Gaussian of the same image, stored in display-encoded UNORM. Use a non-SRGB SRV. For the optional Changed predicate only, this slot holds history. |
| s0 | Linear sampling with clamp addressing. |
| b0 | 208-byte Material constant buffer. Initialize every row, including reserved fields. |
| RTV | BGRA8_UNORM, distinct from t0 and t1. The shader encodes sRGB and premultiplies once. |

Compile VSMain as vs_5_0 and PSMain as ps_5_0. Set a zero-origin viewport, triangle-list topology, no vertex buffers and a null input layout. Draw three vertices. The optional Changed pass is unnecessary for normal rendering.

Clear a transparent intermediate target to zero. Use replacement writes there, then composite with ONE / INV_SRC_ALPHA in display space. If drawing directly onto an existing target, enable the same premultiplied blend factors. Avoid an SRGB target or a second alpha multiplication. Render sharp foreground content last.

## Material buffer

Each row holds four 32-bit floats. Names below match the C++ Lens structure. The byte offsets follow HLSL constant-buffer packing.

| Byte | C++ fields in order | Meaning |
| ---: | --- | --- |
| 0 | x, y, halfW, halfH | Centre and half-extents in viewport pixels |
| 16 | radius, bevel, ior, dispersion | Corner radius, rim width, index of refraction and channel separation in pixels |
| 32 | mouseX, mouseY, hover, opacity | Local pointer position and two strengths from 0 to 1 |
| 48 | red, green, blue, tint | Linear tint RGB and mix strength |
| 64 | frost, captureWidth, captureHeight, border | Softness, valid source extent and edge light. Zero extent uses the texture size. |
| 80 | bend, depth, adapt, panel | Refraction, depth, luminance response and panel weight |
| 96 | saturation, sheen, stroke, material | Colour and edge controls. Material 0 uses t0, 1 uses t0 and t1, 2 uses opaque tint. |
| 112 | sampleDX, sampleDY, rimSoftness, rimMix | Source offset in pixels and rim controls |
| 128 | prism, iris, reserved0, reserved1 | Prism weight, iridescence, optical role and clear-coat mode. Keep both reserved fields at zero for legacy Prism; pureLens sets them to 1 and 5. |
| 144 | wing, wingHeight, wingRadius, baseHeight | Right extension width, total extension height, radius and base bar height |
| 160 | overlap, phase, artX, artY | Overlap, host progress metadata and artwork centre relative to the combined bottom-right corner |
| 176 | artR, artG, artB, artSize | Display-space RGB from 0 to 1 and artwork size in pixels. Set size to zero to disable reflection. |
| 192 | response, unit, freeGlass, padding151 | Enhanced optics weight, DPI scale, adaptive output opacity switch, family and paper haze. For the unjoined Pure Lens use 1 + haze (0–1); Prism keeps zero. |

Use positive dimensions. For the main Dock use `ourglass::pureLens(cx, cy, width, height, radius, dpiScale, light, haze)`. The last three arguments default to 1, false and 0.04. It packs the 1.53.11 unjoined Dock recipe under the Clean Lens preset, with an explicit caller-supplied radius rather than computing a radius from a Dock setting. The two profiles share the same 208-byte layout as version 1.0; the header `OurLiquidGlass.h` includes the new portable `OurLiquidGlassLens.h`. Rebuild clients with both files and update the shader alongside them. For the original look use `ourglass::prism(cx, cy, width, height, radius, dpiScale, light)`. Geometry is already in pixels. A DPI scale of 1.5 corresponds to 150%. The scale adjusts frost and fine optical details. The preset uses the dark tint unless light is true.

## Geometry and interaction

For a single rounded rectangle set wing to zero. For a joined shape, the base spans the whole bounding box width along the bottom. The upper right section extends left by wing + overlap. Set wingHeight to the bounding box height. Keep baseHeight positive and no larger than wingHeight. Update bounds, radii and hit testing together. The shader uses geometry directly. Updating phase alone will not animate anything.

Set mouseX and mouseY in the same coordinate system as the lens. Smooth hover toward 1 on entry and 0 on exit. The host can interpolate artR, artG and artB from an artwork palette. Enable response for the local reflection, adaptive tint, subtle dispersion and stronger pointer glint. With response enabled there is a small minimum channel separation even when dispersion is zero. Set bend to zero for a reference frame.

Set sampleDX and sampleDY to zero when source and viewport share an origin. For a padded source tile use viewport origin minus source origin in the same pixel coordinate system. Leave scene pixels outside the lens so the shoulder can sample beyond the silhouette.

## Adapter lifetime

The sample adapter creates its own D3D11 device and uses its immediate context. Create all views on that device and keep rendering on one thread. Use a fresh Pipeline for a retry. The adapter changes pipeline bindings and does not restore prior state. If your engine already owns the device, bind the standalone HLSL through the engine.

Reuse SoftBackdrop across frames. Set `blur.dirty = true` whenever the input image changes. The example uses a fixed background and calculates its sRGB-byte Gaussian explicitly for repeatable input across rendering backends. In an application using the optional Direct2D filter, the corresponding main-Dock sigma is 1.85 × lens.frost. The optional D2D filter accepts up to 4,194,304 pixels. To skip it or recover from a filter error, pass a null soft view and set material to 0. Only the offline example reads the result back to the CPU.

## Reference

The shader is the complete, unchanged `shader80` material from Min Dock 1.53.11 (LF ending, no BOM). Min Dock 1.53.12's Spotlight-specific CPU transfer is not part of this shared shader. SHA-256:

```text
2fcff27daff4bc6e9933a5a1376e2471ca62be19973193f53c3d7c68bf62f3b4
```

The example values at the beginning of that historical shader comment list only nine rows. Use the complete thirteen-row layout above. This library accepts application-provided scene textures; it never obtains a desktop frame itself. The lighting role codes for other Min Dock surfaces are internal to the shader, not presets promised by this API.
