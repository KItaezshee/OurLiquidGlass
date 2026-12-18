#pragma once
// OurLiquidGlass | Copyright (c) 2026 Kitaezshee | MIT
#include <algorithm>
#include <cmath>
#include <cstddef>
#include <cstdio>
#include <cstring>
#include <d3d11.h>
#include <d3dcompiler.h>
#include <wrl/client.h>
#include <d2d1_1.h>
#include <d2d1effects.h>
namespace ourglass {
using Microsoft::WRL::ComPtr;
using std::size_t;
using std::strlen;

struct SoftBackdrop {
    ComPtr<ID3D11Texture2D> input,output;
    ComPtr<ID3D11ShaderResourceView> view;
    ComPtr<ID2D1Bitmap1> bitmap,target;
    int w=0,h=0;
    float sigma=-1.f;
    bool dirty=true;

    HRESULT allocate(ID3D11Device* device,ID2D1DeviceContext* dc,int width,int height) {
        if(w==width && h==height && target && bitmap && view) return S_OK;
        *this={};
        if(width<2 || height<2 || size_t(width)*height>4194304u) return E_INVALIDARG;
        D3D11_TEXTURE2D_DESC t{};
        t.Width=width;t.Height=height;t.ArraySize=t.MipLevels=t.SampleDesc.Count=1;
        t.Format=DXGI_FORMAT_B8G8R8A8_UNORM;t.BindFlags=D3D11_BIND_SHADER_RESOURCE;
        HRESULT hr=device->CreateTexture2D(&t,nullptr,&input);
        if(FAILED(hr))return hr;
        t.BindFlags|=D3D11_BIND_RENDER_TARGET;
        if(FAILED(hr=device->CreateTexture2D(&t,nullptr,&output)) ||
           FAILED(hr=device->CreateShaderResourceView(output.Get(),nullptr,&view))) return hr;
        ComPtr<IDXGISurface> inSurface,outSurface;
        if(FAILED(hr=input.As(&inSurface)) || FAILED(hr=output.As(&outSurface)))return hr;
        D2D1_BITMAP_PROPERTIES1 p{};
        p.pixelFormat={DXGI_FORMAT_B8G8R8A8_UNORM,D2D1_ALPHA_MODE_IGNORE};
        p.dpiX=p.dpiY=96;
        if(FAILED(hr=dc->CreateBitmapFromDxgiSurface(inSurface.Get(),&p,&bitmap)))return hr;
        p.bitmapOptions=D2D1_BITMAP_OPTIONS_TARGET|D2D1_BITMAP_OPTIONS_CANNOT_DRAW;
        p.pixelFormat.alphaMode=D2D1_ALPHA_MODE_PREMULTIPLIED;
        if(FAILED(hr=dc->CreateBitmapFromDxgiSurface(outSurface.Get(),&p,&target))) return hr;
        w=width;h=height;
        return S_OK;
    }
};
struct Lens {
    float x,y,halfW,halfH;
    float radius,bevel,ior,dispersion;
    float mouseX,mouseY,hover,opacity;
    float red,green,blue,tint;
    float frost = 1.6f, captureWidth = 0.f, captureHeight = 0.f, border = 1.f;
    float bend=1.f,depth=1.f,adapt=.85f,panel=0.f;
    float saturation=1.f,sheen=1.f,stroke=1.f,material=0.f;
    float sampleDX=0.f,sampleDY=0.f,rimSoftness=.52f,rimMix=.86f;
    float prism=0.f,iris=0.f,reserved0=0.f,reserved1=0.f;
    // Surface extension, relative to the bottom right of the combined lens.
    float wing=0,wingHeight=0,wingRadius=0,baseHeight=0;
    float overlap=0,phase=0,artX=0,artY=0;
    float artR=0,artG=0,artB=0,artSize=0;
    float response=0,unit=1,freeGlass=0,padding151=0;
};
static_assert(sizeof(Lens)==13*16 && offsetof(Lens,saturation)==6*16 &&
              offsetof(Lens,sampleDX)==7*16 && offsetof(Lens,prism)==8*16);
struct Pipeline {
    ComPtr<ID3D11Device> device;
    ComPtr<ID3D11DeviceContext> context;
    ComPtr<ID3D11VertexShader> vs;
    ComPtr<ID3D11PixelShader> ps,compare;
    ComPtr<ID3D11Buffer> constants;
    ComPtr<ID3D11SamplerState> sampler;
    // All calls are on the same renderer thread. One D2D context services every
    // surface; per-surface textures own their last, geometry-independent blur.
    ComPtr<ID2D1DeviceContext> filterDC;
    ComPtr<ID2D1Effect> gaussian;


    HRESULT ensureFilter(){
        if(gaussian)return S_OK;
        ComPtr<ID2D1Factory1> factory;
        ComPtr<ID2D1Device> d2dDevice;
        ComPtr<IDXGIDevice> dxgi;
        HRESULT hr=D2D1CreateFactory(D2D1_FACTORY_TYPE_SINGLE_THREADED,__uuidof(ID2D1Factory1),nullptr,
                                    reinterpret_cast<void**>(factory.GetAddressOf()));
        if(FAILED(hr) || FAILED(hr=device.As(&dxgi)) ||
           FAILED(hr=factory->CreateDevice(dxgi.Get(),&d2dDevice)) ||
           FAILED(hr=d2dDevice->CreateDeviceContext(D2D1_DEVICE_CONTEXT_OPTIONS_NONE,&filterDC)))return hr;
        filterDC->SetDpi(96.f,96.f);
        static constexpr GUID id{0x1feb6d69,0x2fe6,0x4ac9,{0x8c,0x58,0x1d,0x7f,0x93,0xe7,0xa6,0xa5}};
        if(FAILED(hr=filterDC->CreateEffect(id,&gaussian)))return hr;
        return gaussian->SetValue(D2D1_GAUSSIANBLUR_PROP_BORDER_MODE,D2D1_BORDER_MODE_HARD);
    }
    HRESULT filter(SoftBackdrop& soft,ID3D11Texture2D* image,int w,int h,float sigma){
        HRESULT hr=ensureFilter();
        if(FAILED(hr))return hr;
        auto dc=filterDC.Get();
        if(FAILED(hr=soft.allocate(device.Get(),dc,w,h)))return hr;
        if(!soft.dirty && sigma==soft.sigma)return S_OK;
        if(FAILED(hr=gaussian->SetValue(D2D1_GAUSSIANBLUR_PROP_STANDARD_DEVIATION,sigma)))return hr;
        D3D11_BOX src{0,0,0,UINT(w),UINT(h),1};
        context->CopySubresourceRegion(soft.input.Get(),0,0,0,0,image,0,&src);
        gaussian->SetInput(0,soft.bitmap.Get());
        dc->SetTarget(soft.target.Get());
        dc->BeginDraw();
        dc->Clear(D2D1::ColorF(0,0.f));
        const D2D1_RECT_F area{0,0,float(w),float(h)};
        const D2D1_POINT_2F origin{0,0};
        dc->DrawImage(gaussian.Get(),&origin,&area);
        hr=dc->EndDraw();
        dc->SetTarget(nullptr);
        gaussian->SetInput(0,nullptr);
        if(SUCCEEDED(hr)){soft.sigma=sigma;soft.dirty=false;}
        return hr;
    }
    bool init(const char* shader,D3D_DRIVER_TYPE driver, bool track=false) {
        if(!shader || !*shader || device)return false;
        D3D_FEATURE_LEVEL level=D3D_FEATURE_LEVEL_11_0;
        if(FAILED(D3D11CreateDevice(nullptr,driver,nullptr,
            D3D11_CREATE_DEVICE_BGRA_SUPPORT,&level,1,D3D11_SDK_VERSION,
            &device,nullptr,&context))) return false;
        ComPtr<ID3DBlob> vertex,pixel;
        auto compile=[&](const char* entry,const char* profile,ID3DBlob** code){
            ComPtr<ID3DBlob> diagnostics;
            const HRESULT result=D3DCompile(shader,strlen(shader),nullptr,nullptr,nullptr,entry,
                profile,D3DCOMPILE_OPTIMIZATION_LEVEL3,0,code,&diagnostics);
            if(FAILED(result)){
                const char* message=diagnostics ? static_cast<const char*>(diagnostics->GetBufferPointer()) : "";
                OutputDebugStringA(message);
                std::fprintf(stderr,"%s\n",message);
            }
            return result;
        };
        if(FAILED(compile("VSMain","vs_5_0",&vertex)) ||
           FAILED(compile("PSMain","ps_5_0",&pixel))) return false;
        if(track){
            ComPtr<ID3DBlob> code;
            if(SUCCEEDED(compile("Changed","ps_5_0",&code)))
                device->CreatePixelShader(code->GetBufferPointer(),code->GetBufferSize(),nullptr,&compare);
        }
        D3D11_BUFFER_DESC b{};
        b.ByteWidth=sizeof(Lens);
        b.BindFlags=D3D11_BIND_CONSTANT_BUFFER;
        D3D11_SAMPLER_DESC s{};
        s.Filter=D3D11_FILTER_MIN_MAG_MIP_LINEAR;
        s.AddressU=s.AddressV=s.AddressW=D3D11_TEXTURE_ADDRESS_CLAMP;
        s.ComparisonFunc=D3D11_COMPARISON_NEVER;
        s.MaxLOD=D3D11_FLOAT32_MAX;
        return SUCCEEDED(device->CreateVertexShader(vertex->GetBufferPointer(),vertex->GetBufferSize(),nullptr,&vs)) &&
               SUCCEEDED(device->CreatePixelShader(pixel->GetBufferPointer(),pixel->GetBufferSize(),nullptr,&ps)) &&
               SUCCEEDED(device->CreateBuffer(&b,nullptr,&constants)) &&
               SUCCEEDED(device->CreateSamplerState(&s,&sampler));
    }
    void draw(ID3D11ShaderResourceView* source,ID3D11RenderTargetView* target,
              int width,int height,Lens lens,ID3D11ShaderResourceView* soft=nullptr) {
        if(soft)lens.material=1.f;
        auto c=context.Get();
        D3D11_VIEWPORT viewport{0,0,float(width),float(height),0,1};
        c->RSSetViewports(1,&viewport);
        c->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
        c->VSSetShader(vs.Get(),nullptr,0);
        c->PSSetShader(ps.Get(),nullptr,0);
        c->UpdateSubresource(constants.Get(),0,nullptr,&lens,0,0);
        c->PSSetConstantBuffers(0,1,constants.GetAddressOf());
        c->PSSetSamplers(0,1,sampler.GetAddressOf());
        ID3D11ShaderResourceView* inputs[]={source,soft};
        c->PSSetShaderResources(0,2,inputs);
        c->OMSetRenderTargets(1,&target,nullptr);
        c->Draw(3,0);
        ID3D11ShaderResourceView* empty[2]{};
        c->PSSetShaderResources(0,2,empty);
        c->OMSetRenderTargets(0,nullptr,nullptr);
    }
};

static_assert(offsetof(Lens,wing)==144 && offsetof(Lens,artR)==176 &&
              offsetof(Lens,response)==192, "Material b0 layout mismatch");

// Pixel-space geometry. Preset values mirror the 1.51 / 1.4 Prism setup.
inline Lens prism(float centerX, float centerY, float width, float height,
                  float radius, float dpiScale=1.f, bool light=false) {
    Lens l{};
    l.x=centerX; l.y=centerY; l.halfW=width*.5f; l.halfH=height*.5f;
    l.radius=(std::min)(radius,(std::min)(l.halfW,l.halfH));
    l.bevel=(std::min)(l.radius,.20f*height);
    l.ior=1.48f; l.opacity=1.f;
    auto linear=[](int c){return std::pow(c/255.f,2.2f);};
    l.red=linear(light?215:28); l.green=linear(light?217:28); l.blue=linear(light?222:30);
    l.tint=65*.0038f*.92f*.78f; l.frost=17*.15f*dpiScale*.285f;
    l.border=.53f*.80f; l.bend=.97f*1.22f; l.depth=1.f; l.adapt=.88f;
    l.saturation=1.06f; l.sheen=.60f*.72f; l.stroke=.60f;
    l.rimSoftness=.32f*.32f; l.rimMix=std::sqrt(.86f);
    l.prism=1.f; l.response=1.f; l.unit=dpiScale;
    return l;
}
} // namespace ourglass
