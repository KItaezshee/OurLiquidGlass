# OurLiquidGlass

[Русский](README.ru.md) · [Shader](shaders/OurLiquidGlass.hlsl) · [Integration guide](docs/Integration.md) · [MIT](LICENSE)

A Direct3D 11 glass shader for rounded panels and connected controls. It bends an application-supplied background at the rim, keeps the centre readable and lets you draw crisp labels in a separate pass.

![Pure Lens over a generated mountain scene](docs/pure-lens.png)

## Try it on Windows

Use Visual Studio 2022 with Desktop development with C++, a Windows SDK and CMake 3.20 or newer. From the repository root in PowerShell, run

```powershell
cmake -S . -B build -A x64
cmake --build build --config Release
ctest --test-dir build -C Release --output-on-failure
Set-Location build
.\Release\glass-demo.exe
```

Run from the build directory (CMake copies the shader there). The demo writes a backdrop, Pure Lens, Prism, a zero-bend control for each preset and a joined-shape example. Pass `--warp` for the software D3D11 driver. CTest invokes the same executable and checks the actual render target for premultiplied output, drawn coverage and different pixels with refraction enabled.

## Compare the same scene

| No lens | Pure Lens | Prism |
| --- | --- | --- |
| [![Source scene](docs/backdrop.png)](docs/backdrop.png) | [![Pure Lens](docs/pure-lens.png)](docs/pure-lens.png) | [![Prism](docs/prism.png)](docs/prism.png) |

Follow the two amber paths into the capsule: the physical edge bends their paths, while the middle remains more transparent. Compare [Pure Lens with bend set to zero](docs/pure-zero-bend.png) or [Prism with bend set to zero](docs/zero-bend.png). A zero-bend control is **not** an unprocessed background: tint and edge lighting remain. The checked-in PNGs are renders of the shipped HLSL using shaderc, SPIRV-Cross and Mesa llvmpipe, not captures from Windows. The Windows demo uses the same scene, preset values and Gaussian input; small backend differences are expected. No external images, desktop capture or accounts are used.

```cpp
#include "OurLiquidGlass.h"
auto lens = ourglass::pureLens(450, 231, 700, 106, 47, 1.5f);
pipe.draw(backgroundSRV, outputRTV, 900, 420, lens, softSRV);
```

Pure Lens is the unjoined main Dock material: the rim picks up local background colour and bends real features; it does not paint a rainbow onto a gray surface. The host supplies the background and draws text **after** the glass pass. The original Prism preset and joined geometry remain available.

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
- [OurLiquidGlass.h](include/OurLiquidGlass.h) provides a C++17 D3D11 adapter, Pure Lens and Prism presets and an optional Direct2D filter.
- **Bind all 208 bytes at b0.** The historical example at the top of the original shader lists the first nine rows. The current material has thirteen. See the [complete layout and colour contract](docs/Integration.md).

## Origin and license

The current shader matches the LF-normalized material embedded in Min Dock 1.53.11. The original Prism integration came from Min Dock 1.51 / Min Island 1.4. The standalone library contains no Windhawk, desktop capture, Spotlight or player host code. See [shader provenance and layout](docs/Integration.md#reference).

Copyright © 2026 Kitaezshee. Released under the [MIT License](LICENSE).
