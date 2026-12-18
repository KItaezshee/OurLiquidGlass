// Shared D3D11 material. Compile VSMain / PSMain as vs_5_0 / ps_5_0.
// Draw(3,0), triangle list, no input layout, viewport matching the background.
// t0: opaque SDR background, sRGB SRV. s0: linear clamp.
// Output: premultiplied sRGB for BGRA8_UNORM, blend ONE / INV_SRC_ALPHA.
// Composite sharp icons afterwards. This shader does not capture the desktop.
// Defaults for a 1280x320 test image, b0 (nine float4 rows):
// 640 160 473 43.5
// 26 14 1.48 0
// 640 140 0.65 1
// 0.035 0.043 0.055 0.18
// 1.6 0 0 1
// 1 1 0.85 0
// 1.32 1 1 0  (0 = raw, 1 = D2D Gaussian at t1, 2 = opaque)
// 0 0 0.52 0.86  (screen-sample offset in pixels, rim softness, rim mix)
// 1 0.32 0 0  (prism profile, optional reflected colour, reserved)
Texture2D<float4> backdrop : register(t0);
Texture2D<float4> historyOrBlur : register(t1);
SamplerState linearClamp : register(s0);
// No color output. The worker only consumes a boolean occlusion predicate.
void Changed(float4 pos : SV_Position)
{
    int3 at = int3(pos.xy,0);
    if(all(backdrop.Load(at).rgb == historyOrBlur.Load(at).rgb)) discard;
}
cbuffer Material : register(b0)
{
    float2 centerPx;
    float2 halfExtentPx;
    float radiusPx;
    float bevelPx;
    float ior;
    float dispersionPx;
    float2 pointerPx;
    float pointerStrength;
    float opacity;
    float3 tintLinear;
    float tintStrength;
    float frostPx;
    float2 captureExtentPx;
    float border;
    float bend, depth, adapt, panel;
    float saturationLevel, sheenLevel, strokeLevel, material;
    float2 sampleOffsetPx;
    float rimSoftness, rimMix;
    float prism, iris, reserved0, reserved1;
    float wing,wingHeight,wingRadius,baseHeight;
    float overlap,phase; float2 artOffset;
    float3 artColour; float artSize;
    float response,uiUnit,freeGlass,padding151;
};

float4 VSMain(uint id : SV_VertexID) : SV_Position
{
    return float4(id == 2 ? 3 : -1, id == 1 ? 3 : -1, 0, 1);
}

float3 encodeSRGB(float3 c)
{
    c = saturate(c);
    return lerp(12.92 * c, 1.055 * pow(c, 1.0 / 2.4) - 0.055, step(0.0031308, c));
}

// Glassification's rimLayer -> bend -> grab, operating on real capture pixels.
// linearClamp reads an sRGB SRV. Decode only once (in hardware), then convert to
// display space for the UI tint and the D2D pass, which is already in that space.
float3 grab(float2 px, float2 lastPx, float2 texel)
{
    return backdrop.SampleLevel(linearClamp, clamp(px, 0.5, lastPx) * texel, 0).rgb;
}

// Keep the lens on the real scene even with D2D enabled. A small tangential
// kernel suppresses high-frequency shimmer without blurring the bevel itself.
// Dispersion stays opt-in. Work in linear light until the D2D/display-space mix.
float3 bendRim(float2 green, float2 n, float travel, float split,
               float2 lastPx, float2 texel, float softness, float depthMix, out float3 sceneLight)
{
    float3 c = grab(green, lastPx, texel);
    // Undispersed linear-light tap already needed for refraction. Text,
    // tint, pointer state and the iridescent film are not light sources.
    sceneLight = c;
    [branch] if (split > 0.001)
    {
        float2 offset = n * min(split, travel * 0.10);
        c.r = grab(green - offset, lastPx, texel).r;
        c.b = grab(green + offset, lastPx, texel).b;
    }
    [branch] if (softness > 0.001)
    {
        const float reach = clamp(frostPx * 0.58, 0.45, 2.25);
        float2 tangent = float2(-n.y,n.x)*reach;
        float2 along = n*reach*0.68;
        const float3 across = 0.50 * (grab(green+tangent,lastPx,texel) + grab(green-tangent,lastPx,texel));
        const float3 alongDepth = 0.50 * (grab(green+along,lastPx,texel) + grab(green-along,lastPx,texel));
        const float3 local = lerp(across,alongDepth,0.5);
        // Keep the tap count and the exact same refracted coordinate. Only a
        // narrow shoulder of strong, luma-rich detail needs extra damping.
        // A flat or saturated plate keeps its hue and a deliberate frost=0
        // still disables all the extra filtering.
        const float detail = abs(dot(c-local,float3(0.2126,0.7152,0.0722)));
        const float stabilise = smoothstep(0.065,0.31,detail)*depthMix*prism;
        const float3 shoulder = lerp(local,alongDepth,0.18*stabilise);
        c = lerp(c,shoulder,saturate(softness*(0.68+1.42*stabilise)));
    }
    return encodeSRGB(c);
}

float3 softCenter(float2 px, float2 lastPx, float2 texel)
{
    // D2D texture is exactly the capture size; raw SRV may have capacity padding.
    [branch] if (material > 0.5)
        return historyOrBlur.SampleLevel(linearClamp, px / (lastPx + 0.5), 0).rgb;
    float3 c = grab(px, lastPx, texel);
    [branch] if (frostPx > 0.01)
    {
        float2 a = float2(0.82, 0.31) * frostPx;
        float2 b = float2(-a.y, a.x);
        c = c * 0.36 + 0.16 * (grab(px+a,lastPx,texel) + grab(px-a,lastPx,texel)
                              + grab(px+b,lastPx,texel) + grab(px-b,lastPx,texel));
    }
    return encodeSRGB(c);
}

// Distance and outward normal of a rounded rectangle. The horizontal body
// continues below the player, so there is no vertical edge at the join.
float3 islandBox(float2 p,float2 halfBox,float r){
    r=min(r,min(halfBox.x,halfBox.y));
    float2 q=abs(p)-halfBox+r;
    float2 a=max(q,0);
    float d=length(a);
    float2 n=sign(p)*(d>0.0001?a/max(d,.0001):(q.x>q.y?float2(1,0):float2(0,1)));
    return float3(n,d+min(max(q.x,q.y),0)-r);
}
float4 PSMain(float4 position : SV_Position) : SV_Target
{
    float2 px = position.xy;
    float2 p = px - centerPx;
    float limit = min(halfExtentPx.x, halfExtentPx.y);
    float radius = clamp(radiusPx, 0, limit);
    float2 q = abs(p) - halfExtentPx + radius;
    float2 corner = max(q, 0);
    float arc = length(corner);
    float sd = arc + min(max(q.x, q.y), 0) - radius;
    float2 side = q.x > q.y ? float2(1, 0) : float2(0, 1);
    float2 n = sign(p) * (arc > 0.0001 ? corner / max(arc, 0.0001) : side);
    float2 br=p-halfExtentPx;
    float focusLimit=limit;
    if(wing>0){
        float2 bh=float2(halfExtentPx.x,baseHeight*.5);
        float3 bar=islandBox(br+bh,bh,br.x < -halfExtentPx.x?radius:min(wingRadius,radius));
        float2 mh=float2((wing+overlap)*.5,wingHeight*.5);
        float3 card=islandBox(br+mh,mh,wingRadius);
        float blendZone=min(11*uiUnit,max(0,wingHeight-baseHeight)*.28);
        // Smooth only the inner shoulder. Keep the outside bottom edge exact.
        blendZone*=smoothstep(wing*.6,wing,-br.x)*smoothstep(baseHeight*.55,baseHeight,-br.y);
        float weight=saturate(.5+.5*(bar.z-card.z)/max(blendZone,.001));
        sd=lerp(bar.z,card.z,weight)-blendZone*weight*(1-weight);
        float2 normal=lerp(bar.xy,card.xy,weight);
        n=normal/max(length(normal),.0001);
        // Analytic inside corner: the nearest boundary is the elbow, not
        // either hidden straight edge. This avoids a diagonal specular crease.
        float2 elbow=br+float2(wing+overlap,baseHeight);
        float fillet=min(15*uiUnit,.27*max(0,wingHeight-baseHeight));
        float2 radial=elbow+fillet;
        if(fillet>.01 && min(radial.x,radial.y)>0 && elbow.x<baseHeight*.45 && elbow.y<baseHeight*.45){
            float d=length(radial);
            float fade=smoothstep(.03,.20,fillet/max(uiUnit,1))*saturate((wingHeight-baseHeight)/max(wingRadius*1.6,1));
            sd=lerp(sd,fillet-d,fade);
            n=lerp(n,-radial/max(d,.0001),fade);
        }
        focusLimit=baseHeight*.5;
    }
    // Analytic pixel footprint of this SDF. Unlike quad derivatives, it
    // doesn't change phase when a capsule is moved by one physical pixel.
    float aa = max(abs(n.x) + abs(n.y), 1.0);
    float coverage = saturate(0.5 - sd / aa);
    if (coverage <= 0) return 0;
    float width = max(0.01, min(bevelPx, radius));
    float interior = max(0, -sd);
    float t = saturate(interior / width);
    float edge = 1 - t;
    float3 tint = encodeSRGB(tintLinear);
    float3 color = tint;
    float3 rimLightFilter = float3(1,1,1);
    const float3 luminance = float3(0.2126,0.7152,0.0722);
    [branch] if (material < 1.5)
    {
        uint imageWidth, imageHeight;
        backdrop.GetDimensions(imageWidth, imageHeight);
        float2 texel = 1.0 / float2(imageWidth, imageHeight);
        float2 extent = captureExtentPx.x > 0 ? captureExtentPx : float2(imageWidth, imageHeight);
        float2 lastPx = extent - 0.5;
        float2 samplePx = px + sampleOffsetPx;
        color = softCenter(samplePx, lastPx, texel);
        // Flat centre. At t=0 the outside image meets the edge continuously.
        // Through the shoulder we stretch a short exterior strip back into the
        // panel. Fade the refracted sample, NOT its UV, to avoid a second fold.
        // For Prism, keep the initial shoulder optically dominant. Radius and
        // sample travel do not depend on blur, tint, gloss or chromatic splitting.
        float rim = (1 - smoothstep(0.04 + 0.24 * prism, 1.0, t)) * rimMix *
                    saturate(bend*1.6) * (1 - (0.36 - 0.22 * prism) * panel);
        [branch] if (rim > 0.0001)
        {
            float rate = min(2.25, 1.54 * (ior - 1) / 0.48 * bend * depth);
            float2 boundary = samplePx + n * interior;
            float2 room = max(0, lerp(boundary-0.5, lastPx-boundary, step(0, n)));
            float need = max(rate - 1, 0) * width + dispersionPx + 0.5;
            float2 safe = room / max(abs(n) * need, 0.001);
            safe = lerp(1, safe, step(0.0001, abs(n)));
            float safety = saturate(min(safe.x, safe.y));
            // A capture ending at a monitor edge must not smear its final texel.
            // At the physical screen edge, retain a continuous magnifying
            // shoulder instead of sampling one repeated edge texel. When there
            // is room, unfold a strip OUTSIDE the hull into the bevel. Ease
            // the stretch across depth, so fine text really changes scale.
            // Taper the return to the flat centre. The outside portion of
            // the shoulder is unchanged near its contact line; less travel
            // deeper in avoids a detached, secondary image outline.
            const float taper = smoothstep(0.20,0.96,t);
            float scale = (1 + prism * 0.14 * (1 - t)) * (1 - .16 * prism * taper);
            float travel = width * t * lerp(rate * safety,0.68,prism*(1-safety)) * scale;
            // Sample the softened and sharp images at the SAME refracted
            // coordinate. No doubled straight text under the curved stroke.
            float2 warped = samplePx + n * travel;
            float softness = smoothstep(0.0,0.7,frostPx) * rimSoftness;
            const float shoulder = smoothstep(.05,.30,t)*(1-smoothstep(.72,1.0,t));
            float3 sceneLight;
            float3 lens = bendRim(warped,n,travel,max(dispersionPx,.64*uiUnit*response),lastPx,texel,softness,shoulder,sceneLight);
            // Colour only the existing specular lip. No new texture read, light
            // halo or tint through the body. Gray and dim sources remain neutral.
            const float peak = max(sceneLight.r,max(sceneLight.g,sceneLight.b));
            const float chroma = peak - min(sceneLight.r,min(sceneLight.g,sceneLight.b));
            const float glancing = 1-smoothstep(.15,.80,t);
            const float reflect = .24 * prism * saturate(rim) * glancing
                                * smoothstep(.055,.48,peak) * smoothstep(.025,.25,chroma);
            rimLightFilter = 1-reflect*(1-sceneLight/max(peak,.001));
            [branch] if (softness > 0.001 && material > 0.5)
            {
                float3 haze = historyOrBlur.SampleLevel(linearClamp,warped/extent,0).rgb;
                float busy = smoothstep(0.045,0.30,abs(dot(lens-haze,luminance)));
                // Keep the exact screen coordinate through raw → D2D. A
                // contrast-weighted toe suppresses transient strokes without
                // mixing in a second, unwarped copy or veiling the centre.
                const float veil = 0.30+0.29*t+0.26*adapt*busy;
                lens = lerp(lens,haze,saturate(softness*(veil+0.34*prism*busy*shoulder)));
            }
            rim *= lerp(smoothstep(0.0,0.50,safety),1.0,prism);
            color = lerp(color,lens,rim);
        }
        float luma = dot(color,luminance);
        color = saturate(luma + (color-luma) * saturationLevel);
        float bright = smoothstep(0.14,0.9,luma);
        float lightTint = smoothstep(0.25,0.78,dot(tint,luminance));
        float contrast = lerp(bright, 1-bright, lightTint);
        float amount = tintStrength * lerp(1,lerp(0.67,1.22,contrast),adapt*(1-panel));
        color = lerp(color,tint,saturate(amount*(1-(0.50+0.29*prism)*rim)));
        float v = saturate(0.5 + p.y / max(2 * halfExtentPx.y,1));
        float veil = 0.069 * (1-smoothstep(0.0,0.38,v)) + 0.032 * smoothstep(0.67,1.0,v);
        color = lerp(color,1,veil * sheenLevel * (0.66 + 0.34 * lightTint));
        // A separate reflected film, never the source of refraction. Its
        // grazing hue follows the continuous surface normal and light on
        // dark neutral wallpaper; saturated desktop pixels remain dominant.
        [branch] if (iris > 0.001 && rim > 0.001 && border > 0)
        {
            float2 uv = p / max(halfExtentPx,1);
            float lightX = clamp((pointerPx.x-centerPx.x)/max(halfExtentPx.x,1),-1,1);
            float phase = dot(n,float2(0.17,0.23)) + 0.24*t + 0.18*uv.x
                        + 0.09*lightX*pointerStrength;
            float3 shine = 0.50+0.50*cos(6.2831853*(phase+float3(0,0.3333,0.6667)));
            float chroma = max(color.r,max(color.g,color.b))-min(color.r,min(color.g,color.b));
            float film = iris * rim * saturate(border) * (0.48 - 0.35*saturate(chroma*1.6));
            color = lerp(color,shine,film);
        }
    }

    // Directional glint, hairline and a softly absorbed inner edge. Optical
    // displacement is independent of these highlights and of RGB dispersion.
    [branch] if (edge > 0 && border > 0)
    {
        float2 mouse = (px-pointerPx)/max(response>0?min(2*focusLimit,98*uiUnit):2*focusLimit,1);
        float glint = pointerStrength*exp2(-dot(mouse,mouse)*2);
        float lx = clamp((pointerPx.x-centerPx.x)/max(halfExtentPx.x,1),-1,1);
        float2 light = normalize(float2(-0.49+0.38*lx*pointerStrength,-0.87));
        float facing = dot(n,light);
        float key = saturate(facing);
        float fill = saturate(-facing);
        float hair = saturate((sd + 1.02 * strokeLevel) / aa + 0.5);
        if (strokeLevel <= 0.001) hair = 0;
        float lip = edge * edge * edge;
        float groove = (t-0.71)*5.1;
        float inner = exp2(-groove*groove) * smoothstep(0,0.25,edge);
        float brightness = dot(color,luminance);
        // A bright scene already draws its own edge. Reduce only the
        // synthetic groove and grazing light there, not the sampled chroma.
        const float brightRim = (material<1.5?prism:0)*smoothstep(.36,.86,brightness);
        float dim = (0.023+0.031*brightness)*inner*depth*(1-.38*brightRim);
        dim += hair*(0.05+0.23*brightness)*(1-0.65*key)*(1-.18*brightRim);
        color *= 1-saturate(dim * border);
        float3 spec = float3(1,0.97,0.94)*(0.19*key*lip)
                    + float3(0.89,0.95,1)*(0.10*fill*lip);
        spec += hair * (0.08+0.43*key+0.18*fill+0.13*glint)*(1-.22*brightRim);
        // Keep the pointer reflection on the same antialiased optical edge,
        // rather than clipping a second highlight on the GDI foreground.
        spec += (0.13*key+response*.24) * glint * edge;
        color = lerp(color,1,saturate(spec*border*(1-0.25*brightness))*rimLightFilter);
    }
    if(response>0 && material<1.5){
        float brightness=dot(color,luminance);
        float contrastRisk=lerp(brightness,1-brightness,step(.5,dot(tint,luminance)));
        // A little extra dye over hostile backgrounds. Keep the clear lip.
        color=lerp(color,tint,response*.23*smoothstep(.42,.91,contrastRisk)*(1-edge));
        if(artSize>0){
            float2 offset=(br-artOffset)/max(artSize,1);
            float proximity=exp2(-dot(offset,offset)*1.48);
            float reflection=proximity*edge*(.16+.26*edge)*response;
            color=lerp(color,artColour,saturate(reflection));
        }
    }
    float transmission=1;
    if(freeGlass>0){
        float luma=dot(color,luminance);
        transmission=lerp(.96,1.17,smoothstep(.12,.75,abs(luma-dot(tint,luminance))));
    }
    float alpha = coverage * saturate(opacity*transmission);
    return float4(saturate(color) * alpha, alpha);
}
