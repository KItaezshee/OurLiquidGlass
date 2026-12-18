# OurLiquidGlass

[Русский](README.ru.md) · [Shader](shaders/OurLiquidGlass.hlsl) · [Integration guide](docs/Integration.md) · [MIT](LICENSE)

A Direct3D 11 glass shader for rounded panels and connected controls. It bends an application-supplied background at the rim, keeps the centre readable and lets you draw crisp labels in a separate pass.

![Prism capsule with cyan and amber lines refracted at its edge](docs/prism.png)

## Try it on Windows

Use Visual Studio 2022 with Desktop development with C++, a Windows SDK and CMake 3.20 or newer. From the repository root in PowerShell, run

```powershell
cmake -S . -B build -A x64
cmake --build build --config Release
ctest --test-dir build -C Release --output-on-failure
Set-Location build
.\Release\glass-demo.exe
```

The example writes **prism.png**, **zero-bend.png** and **joined.png** to the working directory. Run it from the build directory so it can find the HLSL copied by CMake. Pass `--warp` to use software rendering. CTest uses WARP and verifies coverage, refraction, premultiplied alpha and the joint.

The example generates its own background and uses GDI+ to add the title and bars after the glass pass. It never captures the screen. No Windhawk, media player, account or third-party assets are required.

## Compare the same scene

| Bend disabled | Prism |
| --- | --- |
| ![Reference](docs/zero-bend.png) | ![Refraction enabled](docs/prism.png) |

Follow the two amber lines through the top edge. The lettering stays in place. The optional Direct2D Gaussian supplies a softer sample of the same background.

## Draw two connected surfaces

![A horizontal bar and a taller right section with one continuous outline](docs/joined.png)

```cpp
#include "OurLiquidGlass.h"

auto lens = ourglass::prism(576, 230, 960, 330, 78, 2.f);
lens.wing = 322;
lens.wingHeight = 330;
lens.wingRadius = 78;
lens.baseHeight = 180;
lens.overlap = 52;
lens.bevel = 36;
pipe.draw(backgroundSRV, outputRTV, 1152, 460, lens);
```

Here `pipe` is an initialized `ourglass::Pipeline`. See [the complete example](examples/demo.cpp) for texture creation and rendering. The shape is evaluated in a single shader pass. The host supplies the geometry on each frame and handles animation, input and window placement.

## Use it in your renderer

- [OurLiquidGlass.hlsl](shaders/OurLiquidGlass.hlsl) contains the full shader. Compile `VSMain` and `PSMain` for Shader Model 5.0.
- [OurLiquidGlass.h](include/OurLiquidGlass.h) provides a C++17 D3D11 adapter, a Prism preset and an optional Direct2D filter.
- **Bind all 208 bytes at b0.** The historical example at the top of the original shader lists the first nine rows. The current material has thirteen. See the [complete layout and colour contract](docs/Integration.md).

## Origin and license

Extracted from the shared shader in Min Dock 1.51 and Min Island 1.4. The HLSL is byte-identical to their embedded source after LF normalization. Its original comments are retained.

Copyright © 2026 Kitaezshee. Released under the [MIT License](LICENSE).
