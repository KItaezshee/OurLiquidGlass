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
    float prism, iris, reserved0, clearCoat;
    float wing,wingHeight,wingRadius,baseHeight;
    float overlap,phase; float2 artOffset;
    float3 artColour; float artSize;
    float response,uiUnit,freeGlass,lensFamily1534;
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
float2 supportedPair1535(float2 sampleAt,float2 delta,float2 lastPx)
{
    const float2 space=max(0,min(sampleAt-.5,lastPx-sampleAt));
    const float2 allowance=lerp(1,space/max(abs(delta),.0001),step(.0001,abs(delta)));
    return delta*saturate(min(allowance.x,allowance.y));
}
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
        if(clearCoat>4.5 && lensFamily1534>=1 && wing<=0)offset=supportedPair1535(green,offset,lastPx);
        c.r = grab(green - offset, lastPx, texel).r;
        c.b = grab(green + offset, lastPx, texel).b;
    }
    [branch] if (softness > 0.001)
    {
        const float reach = clamp(frostPx * 0.58, 0.45, 2.25);
        float2 tangent = float2(-n.y,n.x)*reach;
        float2 along = n*reach*0.68;
        if(clearCoat>4.5 && lensFamily1534>=1 && wing<=0){
            tangent=supportedPair1535(green,tangent,lastPx); along=supportedPair1535(green,along,lastPx);
        }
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
    const bool startPlate=freeGlass<-.5;
    if(startPlate)px=clamp(px,.5,lastPx);
    [branch] if (material > 0.5)
        return historyOrBlur.SampleLevel(linearClamp, px / (lastPx + 0.5), 0).rgb;
    float3 c = grab(px, lastPx, texel);
    [branch] if (frostPx > 0.01)
    {
        float2 a = float2(0.82, 0.31) * frostPx;
        float2 b = float2(-a.y, a.x);
        if(startPlate){
            // A broad source step should fade, not duplicate as a hard
            // line. Symmetric diagonal pairs stay inside the captured box.
            a=supportedPair1535(px,a*1.72,lastPx);
            b=supportedPair1535(px,b*1.72,lastPx);
        }else if(clearCoat>4.5 && lensFamily1534>=1 && wing<=0){
            a=supportedPair1535(px,a,lastPx); b=supportedPair1535(px,b,lastPx);
        }
        const float3 outer=grab(px+a,lastPx,texel)+grab(px-a,lastPx,texel)
                         +grab(px+b,lastPx,texel)+grab(px-b,lastPx,texel);
        [branch] if(freeGlass < -.5){
            // Spotlight only: temper letters even if D2D Gaussian is off or
            // unavailable. All taps stay inside the SAME pre-show colour box.
            const float2 d=supportedPair1535(px,float2(.86,0)*frostPx,lastPx);
            const float2 e=supportedPair1535(px,float2(0,.86)*frostPx,lastPx);
            const float3 inner=grab(px+d,lastPx,texel)+grab(px-d,lastPx,texel)
                             +grab(px+e,lastPx,texel)+grab(px-e,lastPx,texel);
            c=.12*c+.091*inner+.129*outer;
        }else c=.36*c+.16*outer;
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
// Read inward in the captured background, so a detail deeper in the
// unwarped image appears stretched back toward the rim. A low slope of
// the inverse map is magnification, not a resampled strip at the clip.
float edgeStretch1528Offset(float d,float limit,float strength)
{
    if(limit<=.001 || d>=limit || d<=0 || strength<=0)return 0;
    const float t=d/limit;
    const float u=1-t;
    // d(source)/d(output) >= 1-2*strength > 0. Both endpoints
    // and their first derivatives join identity. No foldover or repeats.
    return limit*strength*smoothstep(0,.24,t)*u*u;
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
    float brightPaper1514 = 0;
    const bool clearLens1527 = clearCoat > 1.5 && material < 1.5;
    const bool stretchLens = clearCoat > 2.5 && material < 1.5;
    const bool vividLens = clearCoat > 3.5 && material < 1.5;
    const bool lightLens = clearCoat > 4.5 && material < 1.5;
    const bool family=lightLens && lensFamily1534>=1 && wing<=0;
    const bool otherLens=family && lensFamily1534>=3;
    // The main, unjoined Dock sets reserved0=1 and this family range.
    const bool reflectedDock15311=family && !otherLens && reserved0>.75 && reserved0<1.25 &&
                                  abs(freeGlass)<.01 && border>0;
    float3 lipChroma15311=0;
    const bool singlePlayerLip=family && reserved0>1.5; // exact-ROI native player only
    const bool fixedInk=otherLens && lensFamily1534>=5;
    const bool darkInk1534=fixedInk && lensFamily1534>=7;
    const float haze=family?saturate(lensFamily1534-(darkInk1534?7:(fixedInk?5:(otherLens?3:1)))):1;
    const float luminousFamily=otherLens ? 1-.64*panel : 1;
    float lightResponse=0,relief=0;
    float3 transmission1535=0;
    float transmissionWeight1535=0,sceneColour1535=0;
    float cachedCompactY1535=-1;
    float rimScene1527 = 0;
    float rimColour1527 = 0;
    [branch] if (material < 1.5)
    {
        uint imageWidth, imageHeight;
        backdrop.GetDimensions(imageWidth, imageHeight);
        float2 texel = 1.0 / float2(imageWidth, imageHeight);
        float2 extent = captureExtentPx.x > 0 ? captureExtentPx : float2(imageWidth, imageHeight);
        float2 lastPx = extent - 0.5;
        float2 samplePx = px + sampleOffsetPx;
        float stretch = 0;
        [branch] if(stretchLens && rimMix>.001 && bend>.001)
        {
            // The broadening is only INSIDE the silhouette and never raises
            // the CPU-side capture margin. Keep the visual hairline narrow.
            if(!family){
                float band = min(3.12*width,min(.86*radius,.64*focusLimit));
                // Measure room from the physical contour toward its interior,
                // not from the point being warped. Shorten the band before
                // sampling, instead of duplicating a texel at the monitor edge.
                const float2 edgePx=samplePx+n*interior;
                const float2 roomIn=max(0,lerp(lastPx-edgePx,edgePx-0.5,step(0,n)));
                const float2 fromEdge=lerp(band,roomIn/max(abs(n),.0001),step(.0001,abs(n)));
                band=min(band,min(fromEdge.x,fromEdge.y));
                const float magnitude=.44*saturate(bend*1.35)*saturate(depth*.95)*saturate(rimMix*1.43);
                stretch=edgeStretch1528Offset(interior,band,magnitude);
            }else{
                // Fitted from movement of background features at BOTH edges of the
                // two supplied references. One inward sample, not a second ghost
                // or a mirrored capture. The outer shoulder really turns the scene
                // over; the core and its first derivative tend smoothly to identity.
                const float taper1535=otherLens?lerp(1.,.79,panel):1.;
                const float depthBand=min(min(3.60*width,20.0*uiUnit),.66*radius)*taper1535;
                const float z=saturate(1-interior/max(depthBand,.001));
                const float gain=saturate(bend*1.35)*saturate(depth*.95)*saturate(rimMix*1.43);
                const float amplitude=min(min(4.75*width,26.8*uiUnit),.84*radius)*gain*taper1535;
                const float2 room=max(0,lerp(lastPx-samplePx,samplePx-.5,step(0,n)));
                const float2 support=lerp(amplitude,room/max(abs(n),.0001),step(.0001,abs(n)));
                stretch=min(amplitude,min(support.x,support.y))*z*z*z;
            }
            samplePx-=n*stretch;
        }
        color = softCenter(samplePx, lastPx, texel);
        float surround=dot(color,luminance);
        float3 ambient1535=color;
        // Only where the wide shoulder actually refracts details. At both
        // ends of the inverse map this smoothly goes back to the old face.
        relief=lightLens?smoothstep(.15,.88,stretch/max(.5,uiUnit)):0;
        float3 reliefDetail=0;
        [branch] if(lightLens && material>.5 && frostPx>.01)
        {
            // The same cached Gaussian backdrop, at two nearby physical
            // points, provides an illumination cue; no new capture region.
            // Ignore an isolated bright pixel and at the physical boundary
            // shorten the window symmetrically rather than repeat a texel.
            const float span=min(18*uiUnit,.57*focusLimit);
            const float room=min(samplePx.y-.5,lastPx.y-samplePx.y);
            const float2 stepPx=float2(0,max(0,min(span,room)));
            const float3 a0=historyOrBlur.SampleLevel(linearClamp,(samplePx-stepPx)/extent,0).rgb;
            const float3 a1=historyOrBlur.SampleLevel(linearClamp,(samplePx+stepPx)/extent,0).rgb;
            const float y0=dot(a0,luminance),y1=dot(a1,luminance);
            ambient1535=max(color,max(a0,a1));
            surround=max(surround,.62*max(y0,y1)+.38*min(y0,y1));
        }
        float colourDetail1533=0;
        [branch] if(family && material>.5 && frostPx>.01)
        {
            // The broad Gaussian is useful on black-and-white letterforms,
            // but made daylight foliage and clouds look like a frosted pane.
            // Use a compact footprint from the SAME refracted scene here.
            // Four symmetric taps temper fine grass/aliasing. No new readback.
            const float broad=dot(color,luminance);
            const float chroma=max(color.r,max(color.g,color.b))-min(color.r,min(color.g,color.b));
            colourDetail1533=.58*smoothstep(.069,.215,chroma)*smoothstep(.27,.58,max(broad,.94*surround))*luminousFamily;
            const float nearInk=(1-smoothstep(.07,.22,chroma))*smoothstep(.61,.86,surround);
            // Taper over the physical shoulder, not the switched relief-strength
            // sub-band: otherwise neutral sky develops a straight inner seam.
            const float edgeGate=lerp(1,1-smoothstep(.23*min(radius,24*uiUnit),.88*min(radius,24*uiUnit),interior),nearInk);
            const float lit1535=smoothstep(.35,.76,surround)*(1-haze)*luminousFamily*edgeGate;
            [branch] if(colourDetail1533>.001 || lit1535>.001)
            {
                // The same four source taps serve both coloured transmission and
                // pale paper. The radius reaches the paper fallback continuously
                // at the branch threshold; do not jump to a different footprint.
                const float reach=lerp(min(.65*uiUnit,.37*frostPx),min(1.46*uiUnit,.57*frostPx),
                    smoothstep(.001,.22,max(colourDetail1533,lit1535)));
                const float2 da=float2(.78,.48)*reach;
                const float2 a=supportedPair1535(samplePx,da,lastPx),b=supportedPair1535(samplePx,float2(-da.y,da.x),lastPx);
                const float3 pair0=grab(samplePx+a,lastPx,texel)+grab(samplePx-a,lastPx,texel);
                const float3 pair1=grab(samplePx+b,lastPx,texel)+grab(samplePx-b,lastPx,texel);
                const float3 compact=encodeSRGB(.25*(pair0+pair1));
                color=lerp(color,compact,colourDetail1533*(1-.89*relief));
                // Separate the transmitted stroke from light carried by its
                // surroundings. Both are sampled from the same material; no
                // extra screen read and no global tint chosen for a photo.
                const float neutral=1-smoothstep(.07,.22,chroma);
                const float paper=neutral*smoothstep(.61,.86,surround);
                const float3 lightPaper=ambient1535+min(.034,.65*(1-max(ambient1535.r,max(ambient1535.g,ambient1535.b))));
                const float3 ink=min(1,lightPaper+.32*(compact-ambient1535)+.011);
                const float Y=dot(compact,luminance);
                const float dayY=lerp(Y,1,.48);
                const float3 day=saturate(dayY+.74*saturationLevel*(compact-Y));
                transmission1535=lerp(day,ink,paper);
                sceneColour1535=1-paper;
                cachedCompactY1535=Y;
                transmissionWeight1535=lit1535*lerp(.78,.93,paper);
            }
        }
        // Restore soft paper strokes at the SAME optical coordinate; on dense
        // panels retain more haze. No unwarped duplicate and no second face.
        [branch] if(family && haze<1 && frostPx>.01)
        {
            const float broad=dot(color,luminance);
            const float chroma=max(color.r,max(color.g,color.b))-min(color.r,min(color.g,color.b));
            const float neutral=1-smoothstep(.04,.115,chroma);
            [branch] if(neutral>.001 && broad>.42)
            {
                if(material<.5){
                    // Raw-D3D fallback: a bounded pair substitutes for the
                    // two Gaussian illumination samples above. No new ROI.
                    const float span=min(18*uiUnit,.57*focusLimit);
                    const float room=max(0,min(samplePx.y-.5,lastPx.y-samplePx.y));
                    const float2 off=float2(0,min(span,room));
                    const float y0=dot(encodeSRGB(grab(samplePx-off,lastPx,texel)),luminance);
                    const float y1=dot(encodeSRGB(grab(samplePx+off,lastPx,texel)),luminance);
                    surround=max(surround,.62*max(y0,y1)+.38*min(y0,y1));
                }
                const float weight=(1-haze)*neutral*smoothstep(.53,.85,surround);
                [branch] if(weight>.001){
                    // Symmetric, narrow physical footprint. Do not copy raw
                    // one-pixel strokes at full contrast onto a reading surface.
                    const float reach=min(.65*uiUnit,.37*frostPx);
                    const float2 delta=float2(.78,.48)*reach;
                    const float2 d=supportedPair1535(samplePx,delta,lastPx),e=supportedPair1535(samplePx,float2(-delta.y,delta.x),lastPx);
                    float fine=cachedCompactY1535;
                    if(fine<0){
                        const float3 a=grab(samplePx+d,lastPx,texel)+grab(samplePx-d,lastPx,texel);
                        const float3 b=grab(samplePx+e,lastPx,texel)+grab(samplePx-e,lastPx,texel);
                        fine=dot(encodeSRGB(.25*(a+b)),luminance);
                    }
                    const float paper=max(fine,max(broad,surround));
                    const float target=lerp(paper,fine,.395);
                    // Preserve the separately calibrated displacement cue in
                    // the outer shoulder, feathering continuously to the body.
                    color=saturate(color+(target-broad)*weight*(1-.82*relief));
                }
            }
        }
        [branch] if(vividLens && frostPx>.01 && (material>.5 || relief>.001))
        {
            // Recover some mid-frequency detail from the SAME refracted
            // coordinate, only for colour-bearing regions. Text-like
            // high-luma transitions and neutral surfaces stay softly blurred.
            const float high = max(color.r,max(color.g,color.b));
            const float chroma = high-min(color.r,min(color.g,color.b));
            const float detail = smoothstep(.045,.28,chroma);
            [branch] if((material>.5 && detail>.001) || relief>.001)
            {
                const float3 sharp = encodeSRGB(grab(samplePx,lastPx,texel));
                const float contrast = abs(dot(sharp-color,luminance));
                if(material>.5)
                    color = lerp(color,sharp,.17*detail*(1-.82*smoothstep(.085,.29,contrast)));
                if(relief>.001){
                    // Store a signed, bounded contrast cue from the SAME
                    // warped point. Do not mix in a second flat image or
                    // sharpen the separately rendered foreground. Limit the
                    // highest frequencies on text and alternating pixels.
                    const float3 delta=sharp-color;
                    const float l=dot(delta,luminance);
                    const float3 c=delta-l;
                    const float m=max(abs(l),max(abs(c.r),max(abs(c.g),abs(c.b))));
                    const float strength=.45*relief*(1-.62*smoothstep(.23,.66,m));
                    reliefDetail=clamp(l*strength,-.126,.126)
                                + clamp(c*strength*.72,-.090,.090);
                }
            }
        }
        // reserved0 is enabled only on the main, unjoined Dock. Keep the
        // existing user tint and the sampled/reflected colours. Suppress only
        // the additional center dye over bright neutral paper: its (1-edge)
        // mask otherwise paints a long dark shelf under a row of icons.
        [branch] if (reserved0 > 0.5 && wing <= 0)
        {
            const float chroma = max(color.r, max(color.g,color.b)) - min(color.r, min(color.g,color.b));
            brightPaper1514 = smoothstep(.62,.95,dot(color,luminance))
                            * (1-smoothstep(.04,.16,chroma))
                            * (1-smoothstep(.34,.58,dot(tint,luminance)));
        }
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
            [branch] if (stretchLens) travel=stretch;
            else if (clearLens1527)
            {
                // A convex shallow shoulder pulls a short sliver of the scene
                // inside the rim. Keep both branches continuous at the same
                // signed distance and never enlarge the base capture footprint.
                const float fold = 1-smoothstep(.22,.91,t);
                const float gain = saturate(bend*1.6);
                const float rise = interior * gain * (.72 + .93*fold);
                const float lift = max(0,rise-interior);
                const float budget = max(0,rate-1)*width;
                const float2 normalRoom = lerp(budget+width,room/max(abs(n),.0001),step(.0001,abs(n)));
                const float available = min(budget,min(normalRoom.x,normalRoom.y));
                // Smoothly approach the bound instead of abruptly sampling a
                // last texel as a dock moves against a physical monitor edge.
                const float outside = lift * available / max(lift+available,.0001);
                travel = min(interior,rise)+outside;
            }
            // Sample the softened and sharp images at the SAME refracted
            // coordinate. No doubled straight text under the curved stroke.
            // Both the raw and Gaussian texture use the same stretched
            // coordinate. Do not mix it with an unwarped duplicate image.
            float2 warped = stretchLens ? samplePx : samplePx + n * travel;
            float softness = smoothstep(0.0,0.7,frostPx) * rimSoftness;
            const float shoulder = smoothstep(.05,.30,t)*(1-smoothstep(.72,1.0,t));
            float3 sceneLight;
            // Only clear glass respects a true zero split on reactive surfaces.
            // No added texture read. Keep the legacy expression literally intact.
            const float chromatic = clearCoat > .5 ? dispersionPx : max(dispersionPx,.64*uiUnit*response);
            float3 lens = bendRim(warped,n,travel,chromatic,lastPx,texel,softness,shoulder,sceneLight);
            // Colour only the existing specular lip. No new texture read, light
            // halo or tint through the body. Gray and dim sources remain neutral.
            const float peak = max(sceneLight.r,max(sceneLight.g,sceneLight.b));
            const float chroma = peak - min(sceneLight.r,min(sceneLight.g,sceneLight.b));
            const float glancing = 1-smoothstep(.15,.80,t);
            const float reflect = .24 * prism * saturate(rim) * glancing
                                * smoothstep(.055,.48,peak) * smoothstep(.025,.25,chroma);
            rimLightFilter = 1-reflect*(1-sceneLight/max(peak,.001));
            [branch] if (clearLens1527)
            {
                const float3 scene = encodeSRGB(sceneLight);
                rimScene1527 = dot(scene,luminance);
                rimColour1527 = max(scene.r,max(scene.g,scene.b))-min(scene.r,min(scene.g,scene.b));
                const float logical=interior/max(uiUnit,.5);
                [branch] if(reflectedDock15311 && logical<4.8 &&
                            all(warped>=.5) && all(warped<=lastPx)){
                    // Give the existing lip some colour FROM the already used
                    // undispersed ray. Never tint a grey source or the face.
                    const float y=dot(sceneLight,luminance);
                    const float profile=smoothstep(.22,.74,logical)*(1-smoothstep(1.45,4.8,logical));
                    const float strength=.68*profile*saturate(border)*saturate(rim)*
                                         smoothstep(.025,.26,chroma)*smoothstep(.021,.155,y);
                    lipChroma15311=(sceneLight-y)*strength;
                }
            }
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
            if(clearLens1527){
                // Blend the one warped image back into its softly frosted
                // centre. Preserve rays FROM the background, not a dye on it.
                rim=saturate(rim*(1.12+.22*shoulder));
            }else{
                rim *= lerp(smoothstep(0.0,0.50,safety),1.0,prism);
            }
            color = lerp(color,lens,rim);
        }
        float luma = dot(color,luminance);
        color = saturate(luma + (color-luma) * saturationLevel);
        float bright = smoothstep(0.14,0.9,luma);
        float lightTint = smoothstep(0.25,0.78,dot(tint,luminance));
        float contrast = lerp(bright, 1-bright, lightTint);
        float amount = tintStrength * lerp(1,lerp(0.67,1.22,contrast),adapt*(1-panel));
        float coat = saturate(amount*(1-(0.50+0.29*prism)*rim));
        if(clearLens1527)
        {
            // Light pigment over the body. See the real colour of the scene
            // ahead of the tint; retain more pigment only for text panels.
            const float chroma = max(color.r,max(color.g,color.b))-min(color.r,min(color.g,color.b));
            coat *= lerp(.20,.64,panel)*(1-.30*smoothstep(.12,.72,chroma));
            if(vividLens)coat*=lerp(.42,.69,panel);
        }
        color = lerp(color,tint,coat);
        if(vividLens)
        {
            // Lift by the local hue already in the scene. The common gain
            // and neutral offset preserve channel order; no painted chroma,
            // extra alpha veil, or lifted black level on dark neutral scenes.
            const float high = max(color.r,max(color.g,color.b));
            const float chroma = high-min(color.r,min(color.g,color.b));
            const float vivid = smoothstep(.035,.36,chroma);
            const float lightness = dot(color,luminance);
            // Rolloff at the top leaves bright clouds from clipping or
            // becoming an untinted white slot.
            color += (1-high)*vivid*(.170*color+.104+.040*(1-smoothstep(.33,.74,lightness)));
            const float peak = max(color.r,max(color.g,color.b));
            const float valley = min(color.r,min(color.g,color.b));
            const float mid = dot(color,luminance);
            // A restrained chroma gain at the same luma, with gamut
            // headroom on both ends. Preserve bright cyan/green rather
            // than clipping a cloud or shifting its hue.
            const float headroom=min((1-peak)/max(.001,peak-mid),valley/max(.001,mid-valley));
            color += min(.20*vivid*smoothstep(.32,.68,lightness),max(0,headroom))*(color-mid);
            const float paper = (1-vivid)*smoothstep(.31,.82,lightness);
            color += (1-color)*(.085*paper);
            if(lightLens)
            {
                const float foreground=dot(color,luminance);
                const float roof=max(color.r,max(color.g,color.b));
                const float spread=roof-min(color.r,min(color.g,color.b));
                const float chromatic=smoothstep(.04,.22,spread);
                lightResponse=smoothstep(.47,.86,surround);
                // Diffuse, hue-preserving lift from scene light. Empty
                // black stays dark, including isolated dim colour in a
                // dark scene. A highlight rolls off below channel clipping.
                const float awake=smoothstep(.13,.43,foreground);
                const float lit=chromatic*awake*(.21+.30*lightResponse);
                color+=max(0,.993-roof)*lit;
                // Lift dark glyphs WITH light paper behind them. Keep
                // a visible residue and do not brighten dark wallpaper.
                const float brightPaper=(1-chromatic)*lightResponse*
                    (.245+.070*smoothstep(.54,.91,foreground));
                color+=(1-color)*brightPaper;
                [branch] if(family)
                {
                    // A translucent material responds to illumination already
                    // present in the scene. The brightest channel controls
                    // headroom; any luma increase is shared across RGB, so
                    // clouds, blue sky and leaves retain their own hue.
                    const float daylight=smoothstep(.18,.50,.40*foreground+.60*surround)*smoothstep(.32,.68,surround);
                    const float freshPeak=max(color.r,max(color.g,color.b));
                    const float freshY=dot(color,luminance);
                    const float gain=chromatic*daylight*(.045+.085*freshY);
                    const float lift=chromatic*daylight*(.036+.018*(1-freshY));
                    const float boost=min(1.,max(0.,.995-freshPeak)/max(.001,freshPeak*gain+lift));
                    color+=boost*(gain*color+lift)*luminousFamily;
                    // Bright paper needs only a small common gain. Let
                    // the sampled text retain its relative density.
                    const float softPaper=(1-chromatic)*lightResponse*smoothstep(.68,.88,foreground);
                    color+=(1-color)*(.19*softPaper)*luminousFamily;
                }
            }
        }
        if(relief>.001)
        {
            // Return the shoulder signal after diffuse transmission, which
            // otherwise flattens it. Scale to fit RGB headroom so the light
            // cap and local hue stay intact; the dark/light reading face
            // away from the broad bevel remains byte-for-byte unchanged.
            const float3 headroom=lerp(color,1-color,step(0,reliefDetail)) /
                                  max(abs(reliefDetail),.0001);
            color+=reliefDetail*saturate(min(headroom.r,min(headroom.g,headroom.b)));
        }
        if(transmissionWeight1535>.001){
            // The broad face carries the scene's hue. Preserve that chroma
            // when adjusting high-frequency daylight contrast and saturation;
            // otherwise the transmission mix paints a pale grey sky.
            const float lightY=dot(transmission1535,luminance),localY=dot(color,luminance);
            const float3 hue=lerp(transmission1535-lightY,color-localY,.70*sceneColour1535);
            const float3 room=lerp(lightY,1-lightY,step(0,hue))/max(.0001,abs(hue));
            const float3 daylight=saturate(lightY+hue*saturate(min(room.x,min(room.y,room.z))));
            color=lerp(color,daylight,transmissionWeight1535);
        }
        float v = saturate(0.5 + p.y / max(2 * halfExtentPx.y,1));
        float veil = 0.069 * (1-smoothstep(0.0,0.38,v)) + 0.032 * smoothstep(0.67,1.0,v);
        if(clearLens1527)veil*=vividLens?.16:.27; // do not wash the entire clear face with the edge light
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
        const float legacyPointer=(lensFamily1534>=1 && wing<=0)?0:pointerStrength;
        float glint = legacyPointer*exp2(-dot(mouse,mouse)*2);
        float lx = clamp((pointerPx.x-centerPx.x)/max(halfExtentPx.x,1),-1,1);
        float2 light = normalize(float2(-0.49+0.38*lx*legacyPointer,-0.87));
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
        const float localLight=max(.58*lightResponse,smoothstep(.32,.68,max(rimScene1527,.82*brightness)));
        if(family)dim*=1-.88*localLight; // replace the broad grey groove only where the scene already lights the edge
        const bool spotlight=freeGlass<-.5;
        if(spotlight)dim*=.27; // keep the refracted lip, not a wide soot-black rim
        // Unlike the padded Dock, the native player has no pixels beyond
        // its exact ROI. Do not draw a second manufactured dark band there.
        if(!singlePlayerLip)color *= 1-saturate(dim * border);
        float3 spec = float3(1,0.97,0.94)*(0.19*key*lip)
                    + float3(0.89,0.95,1)*(0.10*fill*lip);
        spec += hair * (0.08+0.43*key+0.18*fill+0.13*glint)*(1-.22*brightRim);
        // Keep the pointer reflection on the same antialiased optical edge,
        // rather than clipping a second highlight on the GDI foreground.
        spec += (0.13*key+response*.24) * glint * edge;
        if(clearLens1527)
        {
            // Thin neutral specular light, mostly on the upper edge. Its
            // strength follows the nearby blurred scene; no synthetic hue.
            const float diffuse = smoothstep(.10,.90,max(rimScene1527,.80*brightness));
            const float rich = smoothstep(.12,.65,rimColour1527);
            const float glancing = 1-smoothstep(0,.52,t);
            const float signal = (.07+.53*diffuse)*(.62+.52*key+.12*fill);
            const float rimLight = (hair*.61+lip*glancing*.39)*signal;
            // Preserve a faint rim from the real scene, but avoid putting
            // its brightest white along the same column as the relief.
            const float white = saturate(border*(.20*dot(spec,luminance)+rimLight)*
                                         (lightLens?1+.24*lightResponse*(1-.32*relief):1));
            color = lerp(color,1,white*(1-.36*rich)*(singlePlayerLip?.84:1));
            [branch] if(family && !singlePlayerLip && localLight>.001)
            {
                // Reflected film hugs the inner glass contour; the rim
                // luminance here comes from the same refracted scene tap.
                // Two lobe widths in physical pixels instead of stretching
                // an artificial outline across the whole bevel.
                const float logical=interior/max(uiUnit,.5);
                const float ridge=(logical-1.22)/.96;
                const float gloss=exp2(-ridge*ridge*.99);
                const float tail=exp2(-logical*logical*.053);
                const float eye=saturate(.68+.19*key+.18*fill);
                const float on=saturate(border*localLight*eye*luminousFamily);
                const float3 film=lerp(1,saturate(normalize(max(.18,color))*.95+.37),.24*rich);
                const float micro= (logical-.16)/.28;
                const float silhouette=exp2(-micro*micro*1.16);
                color*=1-(spotlight?.045:.195)*on*(1-.60*rich)*silhouette;
                color=lerp(color,film,saturate(on*(1.02*gloss+.27*tail)));
                // Narrow contact edge, outside the glint. Never an extra
                // outline around the whole body or drawn outside the mask.
                const float sideLight=.62+.38*saturate(n.x*.72+n.y*.38);
                color*=1-(spotlight?.085:.34)*on*sideLight*silhouette;
                // Don't keep two specular bands in the middle of the rail
                // or let the lit face bloom onto the desktop outside it.
            }
            [branch] if(family && !otherLens && pointerStrength>.001)
            {
                // Reflected light, not another optical layer. Tangent and
                // normal distances select the curved lip nearest the cursor.
                // Light all the way around corners without toggling sides.
                const float2 delta=px-pointerPx,tangent=float2(-n.y,n.x);
                const float along=dot(delta,tangent)/max(1,min(1.35*focusLimit,62*uiUnit));
                const float across=dot(delta,n)/max(1,.96*focusLimit);
                const float active=exp2(-2.2*along*along-1.6*across*across);
                const float z=max(0,interior-.53*uiUnit)/max(.7,1.35*uiUnit);
                const float rimTrace=exp2(-z*z*1.35);
                color=lerp(color,1,saturate(.64*border*pointerStrength*active*rimTrace));
            }
        }
        else
            color = lerp(color,1,saturate(spec*border*(1-0.25*brightness))*rimLightFilter);
    }
    if(response>0 && material<1.5){
        float brightness=dot(color,luminance);
        float contrastRisk=lerp(brightness,1-brightness,step(.5,dot(tint,luminance)));
        // A little extra dye over hostile backgrounds. Keep the clear lip.
        if(clearLens1527)
        {
            // Player/clock chroma stays alive. Do not mix in a second
            // high-opacity gray bar when the backdrop happens to be white.
            const float guard=lerp(.032,.13,panel)*(vividLens?.56:1);
            color=lerp(color,tint,response*guard*smoothstep(.57,.97,contrastRisk)*(1-edge));
        }
        else
            color=lerp(color,tint,response*.23*(1-.91*brightPaper1514)
                               *smoothstep(.42,.91,contrastRisk)*(1-edge));
        if(artSize>0){
            float2 offset=(br-artOffset)/max(artSize,1);
            float proximity=exp2(-dot(offset,offset)*1.48);
            float reflection=proximity*edge*(.16+.26*edge)*response;
            color=lerp(color,artColour,saturate(reflection));
        }
    }
    [branch] if(fixedInk && reserved0 > -1.25 && reserved0 < -.75)
    {
        // Preserve the actual warped shadows/midtones. Only the end hostile
        // to the fixed text polarity rolls into a soft shoulder; the same
        // monotonic response goes all the way through the bevel. There is no
        // white/black bypass strip on a simultaneous light/dark desktop.
        const float y=dot(color,luminance);
        const float source=darkInk1534?1-y:y;
        const float level=darkInk1534
            ? .083+.63*source/(1+1.85*source)
            : .062+.83*source/(1+2.10*source);
        const float face=darkInk1534?1-level:level;
        const float3 hue=color-y;
        const float3 headroom=lerp(face,1-face,step(0,hue))/max(abs(hue),.0001);
        color=face + hue*min(.84,min(headroom.x,min(headroom.y,headroom.z)));
        // A fine relief cue over a quiet field, not a second heavy white
        // outline on the illuminated side. Reuse this pixel's incident light.
        const float quiet=1-.70*smoothstep(.35,.76,source);
        const float cue=saturate(border)*saturate(strokeLevel)*quiet*exp2(-2.2*interior/max(.5,uiUnit));
        color=lerp(color,darkInk1534?0.:1.,cue*(darkInk1534?.064:.098));
    }
    else if(fixedInk)
    {
        // Critical to fixed system-theme labels: compress hostile values in
        // the transmission itself, not with a dark patch behind every glyph.
        // Leave the actual rim clear. Same hue shift for every RGB channel:
        // scale towards black or mix towards white, once and without a sample.
        const float y=dot(color,luminance);
        const float lightFace=darkInk1534?1:0;
        const float darkLimit=.225+.145*y;
        const float lightLimit=.676+.13*y;
        const float target=lerp(min(y,darkLimit),max(y,lightLimit),lightFace);
        const float w=smoothstep(.5,max(1.5,min(9*uiUnit,.39*focusLimit)),interior);
        const float gain=abs(target-y)/max(.001,lerp(y,1-y,lightFace));
        color=lerp(color,lightFace,w*gain);
    }
    // Add only a zero-luminance RGB vector in linear light. One gain
    // limits all channels together, so gamut clipping cannot shift its hue.
    [branch] if(max(abs(lipChroma15311.r),max(abs(lipChroma15311.g),abs(lipChroma15311.b)))>.0001){
        const float3 srgb=saturate(color);
        const float3 base=lerp(srgb/12.92,pow((srgb+.055)/1.055,2.4),step(.04045,srgb));
        const float3 m=abs(lipChroma15311);
        // Cap perceptual travel on very bright or saturated artwork, as
        // well as gamut. Limit the vector once, never the RGB channels.
        const float3 cap=saturate(srgb+.13*(2*step(0,lipChroma15311)-1));
        const float3 end=lerp(cap/12.92,pow((cap+.055)/1.055,2.4),step(.04045,cap));
        const float3 ratio=abs(end-base)/max(m,.0001);
        const float3 room=lerp(1,ratio,step(.0001,m));
        const float gain=saturate(min(room.x,min(room.y,room.z)));
        if(gain>.0001)color=encodeSRGB(base+lipChroma15311*gain);
    }
    float transmission=1;
    if(freeGlass>0){
        float luma=dot(color,luminance);
        transmission=lerp(.96,1.17,smoothstep(.12,.75,abs(luma-dot(tint,luminance))));
    }
    float alpha = coverage * saturate(opacity*transmission);
    return float4(saturate(color) * alpha, alpha);
}
