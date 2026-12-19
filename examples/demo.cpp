#include "OurLiquidGlass.h"
#include "scene.h"
#include <array>
#include <fstream>
#include <iostream>
#include <iterator>
#include <sstream>
#include <stdexcept>
#include <wincodec.h>
using Microsoft::WRL::ComPtr;
using namespace sample;
namespace {
void require(bool ok, const char *why) {
  if (!ok)
    throw std::runtime_error(why);
}
void check(HRESULT hr, const char *why) {
  if (FAILED(hr)) {
    std::ostringstream s;
    s << why << " (HRESULT 0x" << std::hex << (unsigned)hr << ")";
    throw std::runtime_error(s.str());
  }
}
void png(const wchar_t *path, const Image &img) {
  ComPtr<IWICImagingFactory> f;
  check(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER,
                         IID_PPV_ARGS(&f)),
        "WIC factory");
  ComPtr<IWICStream> stream;
  check(f->CreateStream(&stream), "WIC stream");
  check(stream->InitializeFromFilename(path, GENERIC_WRITE), "open PNG");
  ComPtr<IWICBitmapEncoder> enc;
  check(f->CreateEncoder(GUID_ContainerFormatPng, nullptr, &enc),
        "PNG encoder");
  check(enc->Initialize(stream.Get(), WICBitmapEncoderNoCache), "init encoder");
  ComPtr<IWICBitmapFrameEncode> frame;
  check(enc->CreateNewFrame(&frame, nullptr), "create frame");
  check(frame->Initialize(nullptr), "init frame");
  check(frame->SetSize(W, H), "PNG size");
  WICPixelFormatGUID fmt = GUID_WICPixelFormat24bppBGR;
  check(frame->SetPixelFormat(&fmt), "PNG format");
  require(IsEqualGUID(fmt, GUID_WICPixelFormat24bppBGR),
          "WIC changed pixel format");
  std::vector<BYTE> b(W * H * 3);
  for (size_t i = 0; i < img.size(); ++i) {
    b[i * 3] = img[i].b;
    b[i * 3 + 1] = img[i].g;
    b[i * 3 + 2] = img[i].r;
  }
  check(frame->WritePixels(H, W * 3, UINT(b.size()), b.data()), "write PNG");
  check(frame->Commit(), "commit frame");
  check(enc->Commit(), "commit PNG");
}
struct Target {
  ourglass::Pipeline pipe;
  ComPtr<ID3D11Texture2D> out, read;
  ComPtr<ID3D11RenderTargetView> rtv;
  void init(const std::string &code, bool warp) {
    require(pipe.init(code.c_str(),
                      warp ? D3D_DRIVER_TYPE_WARP : D3D_DRIVER_TYPE_HARDWARE),
            "Could not initialize D3D11 and compile VSMain/PSMain");
    D3D11_TEXTURE2D_DESC t{};
    t.Width = W;
    t.Height = H;
    t.ArraySize = t.MipLevels = t.SampleDesc.Count = 1;
    t.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
    t.BindFlags = D3D11_BIND_RENDER_TARGET;
    check(pipe.device->CreateTexture2D(&t, nullptr, &out), "render texture");
    check(pipe.device->CreateRenderTargetView(out.Get(), nullptr, &rtv),
          "render view");
    t.BindFlags = 0;
    t.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
    t.Usage = D3D11_USAGE_STAGING;
    check(pipe.device->CreateTexture2D(&t, nullptr, &read), "readback texture");
  }
  ComPtr<ID3D11ShaderResourceView> source(const Image &pixels, bool srgb) {
    D3D11_TEXTURE2D_DESC t{};
    t.Width = W;
    t.Height = H;
    t.ArraySize = t.MipLevels = t.SampleDesc.Count = 1;
    t.Usage = D3D11_USAGE_IMMUTABLE;
    t.BindFlags = D3D11_BIND_SHADER_RESOURCE;
    t.Format =
        srgb ? DXGI_FORMAT_R8G8B8A8_UNORM_SRGB : DXGI_FORMAT_R8G8B8A8_UNORM;
    D3D11_SUBRESOURCE_DATA data{pixels.data(), UINT(W * sizeof(Pixel)), 0};
    ComPtr<ID3D11Texture2D> tex;
    ComPtr<ID3D11ShaderResourceView> srv;
    check(pipe.device->CreateTexture2D(&t, &data, &tex), "source texture");
    check(pipe.device->CreateShaderResourceView(tex.Get(), nullptr, &srv),
          "source view");
    return srv;
  }
  Image draw(ID3D11ShaderResourceView *bg, ID3D11ShaderResourceView *soft,
             ourglass::Lens l) {
    float clear[4]{};
    pipe.context->ClearRenderTargetView(rtv.Get(), clear);
    pipe.draw(bg, rtv.Get(), W, H, l, soft);
    pipe.context->CopyResource(read.Get(), out.Get());
    D3D11_MAPPED_SUBRESOURCE map{};
    Image img(W * H);
    check(pipe.context->Map(read.Get(), 0, D3D11_MAP_READ, 0, &map),
          "read pixels");
    for (int y = 0; y < H; ++y) {
      std::memcpy(&img[y * W],
                  static_cast<const BYTE *>(map.pData) +
                      size_t(y) * map.RowPitch,
                  W * sizeof(Pixel));
    }
    pipe.context->Unmap(read.Get(), 0);
    return img;
  }
};
void run(bool warp) {
  std::ifstream in("OurLiquidGlass.hlsl", std::ios::binary);
  require(bool(in),
          "Run from the build directory (OurLiquidGlass.hlsl is missing)");
  std::string code{std::istreambuf_iterator<char>(in), {}};
  Target renderer;
  renderer.init(code, warp);
  const Image bg = scene();
  png(L"backdrop.png", bg);
  const auto raw = renderer.source(bg, true);
  const wchar_t *names[] = {L"pure-lens.png", L"prism.png", L"zero-bend.png",
                            L"joined.png", L"pure-zero-bend.png"};
  std::array<Image, 5> passes;
  for (int k = 0; k < 5; ++k) {
    auto l = lens(k);
    const auto blurred =
        renderer.source(softBackdrop(bg, l.frost * 1.85f), false);
    passes[k] = renderer.draw(raw.Get(), blurred.Get(), l);
    auto &im = passes[k];
    require(im.front().a == 0 && im.back().a == 0,
            "outside shape must be transparent");
    require(im[int(l.y + (k == 3 ? 40.f : 0.f)) * W + int(l.x)].a > 240,
            "empty interior");
    for (auto p : im)
      require(p.r <= p.a + 1 && p.g <= p.a + 1 && p.b <= p.a + 1,
              "not premultiplied");
    png(names[k], composite(im, bg));
  }
  for (int a : {0, 1}) {
    int delta = 0;
    const Image &off = passes[a == 0 ? 4 : 2];
    for (int i = 0; i < W * H; ++i) {
      auto p = passes[a][i], q = off[i];
      require(p.a == q.a, "bend changed coverage");
      if (std::abs(int(p.g) - q.g) > 2)
        ++delta;
    }
    require(delta > 80, "bend A/B produced no edge response");
  }
  const auto joined = lens(3);
  require(passes[3][int(joined.y + 40) * W + 450].a > 240 &&
              passes[3][int(joined.y - 39) * W + 718].a > 240 &&
              passes[3][int(joined.y - 39) * W + 160].a == 0,
          "joined geometry has incorrect coverage");
  // The original Dock reflection uses local chroma, not a rainbow overlay.
  // Both controls retain the main-Dock bend path (>0.5); only the newer
  // reflection gate (>0.75) changes. Its contribution stops inside the lip.
  for (Pixel swatch : {Pixel{170, 80, 40, 255}, Pixel{120, 120, 120, 255}}) {
    const Image flat(W * H, swatch);
    auto t0 = renderer.source(flat, true), t1 = renderer.source(flat, false);
    auto l = lens(0);
    auto active = renderer.draw(t0.Get(), t1.Get(), l);
    l.reserved0 = .74f;
    auto control = renderer.draw(t0.Get(), t1.Get(), l);
    int peak = 0;
    for (int y = 0; y < H; ++y)
      for (int x = 0; x < W; ++x) {
        auto p = active[y * W + x], q = control[y * W + x];
        require(p.a == q.a, "rim altered coverage");
        int d = std::max({std::abs(int(p.r) - q.r), std::abs(int(p.g) - q.g),
                          std::abs(int(p.b) - q.b)});
        peak = std::max(peak, d);
        if (y >= 225 && y < 241 && x >= 260 && x < 640)
          require(d <= 1, "rim tinted the centre");
      }
    require(swatch.r == swatch.g ? peak <= 1 : peak >= 2,
            "missing scene colour or false spectrum on gray");
  }
  std::cout << "Rendered backdrop, Pure Lens, Prism, both zero-bend controls "
               "and joined lens. Checks passed.\n";
}
} // namespace
int main(int argc, char **argv) {
  bool warp = argc == 2 && std::string(argv[1]) == "--warp";
  if (argc > 1 && !warp) {
    std::cerr << "Usage: glass-demo [--warp]\n";
    return 2;
  }
  auto hr = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  if (FAILED(hr))
    return 1;
  int rc = 0;
  try {
    run(warp);
  } catch (const std::exception &e) {
    std::cerr << e.what() << "\n";
    rc = 1;
  }
  CoUninitialize();
  return rc;
}
