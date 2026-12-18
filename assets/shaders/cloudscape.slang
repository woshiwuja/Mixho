// cloudscape.slang
// Volumetric cloudscapes after Schneider, "The Real-time Volumetric Cloudscapes of
// Horizon: Zero Dawn" (Advances in Real-Time Rendering, SIGGRAPH 2015).
//
// Entry points:
//   csBaseNoise    128^3 RGBA: R = Perlin-Worley, GBA = Worley fBm at 3 increasing freqs
//   csDetailNoise   32^3 RGB : Worley fBm at 3 increasing freqs (erodes the edges)
//   csCurlNoise    128^2 RG  : curl of 2D Perlin, distorts detail lookups (wispy turbulence)
//   csWeather      512^2 RGB : R coverage, G precipitation, B cloud type (0 stratus .. 1 cumulus)
//   vsFullscreen / psClouds  : ray march of the cloud layer
//
// Lazy: no temporal reprojection (the paper updates 1/16 pixels per frame and reprojects).
// Render at reduced resolution with per-frame jitter instead; ceiling is noise at low step
// counts. Upgrade path: 4x4 Bayer slot per frame + reprojection with the previous view-proj.

static const float PI = 3.14159265;

// ---------------------------------------------------------------------------------------
// Parameters
// ---------------------------------------------------------------------------------------
struct CloudParams
{
    float4x4 invViewProj;
    float3   cameraPos;     float time;        // metres, planet centre at (0, -earthRadius, 0)
    float3   sunDir;        float coverage;    // global coverage multiplier [0,1]
    float3   sunColor;      float absorption;  // Beer extinction scale
    float3   windDir;       float windSpeed;   // m/s
    float    cloudType;     float precipitation; float hgForward; float hgBackward;
    float    earthRadius;   float layerBottom; float layerTop;   uint  frame;
    float2   resolution;    float2 _pad;
};

ConstantBuffer<CloudParams> gP;

Texture3D<float4> gBaseNoise;
Texture3D<float4> gDetailNoise;
Texture2D<float4> gCurl;
Texture2D<float4> gWeather;
SamplerState      gRepeat;      // trilinear, wrap

RWTexture3D<float4> gOutVol;
RWTexture2D<float4> gOut2D;

// ---------------------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------------------
// The paper's workhorse: map v from [lo,hi] into [newLo,newHi] without clamping.
float remap(float v, float lo, float hi, float newLo, float newHi)
{
    return newLo + (v - lo) / (hi - lo) * (newHi - newLo);
}

float3 hash33(float3 p)
{
    uint3 q = uint3(int3(p)) * uint3(1597334673u, 3812015801u, 2798796415u);
    q = (q.x ^ q.y ^ q.z) * uint3(1597334673u, 3812015801u, 2798796415u);
    return float3(q) * (1.0 / 4294967295.0);
}

// Tileable Worley: cell coordinates wrap at `period` so the 3D texture repeats seamlessly.
float worley(float3 p, float period)
{
    float3 id = floor(p), f = frac(p);
    float d = 1.0;
    for (int z = -1; z <= 1; z++)
    for (int y = -1; y <= 1; y++)
    for (int x = -1; x <= 1; x++)
    {
        float3 o = float3(x, y, z);
        float3 c = fmod(id + o + period, period);
        float3 r = o + hash33(c) - f;
        d = min(d, dot(r, r));
    }
    return 1.0 - sqrt(d);               // inverted: billowy cells
}

float worleyFbm(float3 p, float freq)
{
    return worley(p * freq,       freq)       * 0.625
         + worley(p * freq * 2.0, freq * 2.0) * 0.25
         + worley(p * freq * 4.0, freq * 4.0) * 0.125;
}

// Tileable gradient (Perlin) noise.
float perlin(float3 p, float period)
{
    float3 i = floor(p), f = frac(p);
    float3 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
    float n[8];
    for (int k = 0; k < 8; k++)
    {
        float3 o = float3(k & 1, (k >> 1) & 1, k >> 2);
        float3 g = normalize(hash33(fmod(i + o, period)) * 2.0 - 1.0);
        n[k] = dot(g, f - o);
    }
    return lerp(lerp(lerp(n[0], n[1], u.x), lerp(n[2], n[3], u.x), u.y),
                lerp(lerp(n[4], n[5], u.x), lerp(n[6], n[7], u.x), u.y), u.z) * 0.5 + 0.5;
}

float perlinFbm(float3 p, float freq, int octaves)
{
    float s = 0.0, a = 0.5, w = 0.0;
    for (int o = 0; o < octaves; o++) { s += perlin(p * freq, freq) * a; w += a; a *= 0.5; freq *= 2.0; }
    return s / w;
}

// ---------------------------------------------------------------------------------------
// Noise generation (run once at load)
// ---------------------------------------------------------------------------------------
[shader("compute")] [numthreads(4, 4, 4)]
void csBaseNoise(uint3 id : SV_DispatchThreadID)
{
    float3 p = (float3(id) + 0.5) / 128.0;
    float pfbm = perlinFbm(p, 4.0, 7);
    float wfbm = worleyFbm(p, 4.0);
    // Perlin-Worley: Perlin dilated by Worley, gives connected billows with wispy gaps.
    float pw = remap(pfbm, wfbm - 1.0, 1.0, 0.0, 1.0);
    gOutVol[id] = float4(saturate(pw), worleyFbm(p, 4.0), worleyFbm(p, 8.0), worleyFbm(p, 16.0));
}

[shader("compute")] [numthreads(4, 4, 4)]
void csDetailNoise(uint3 id : SV_DispatchThreadID)
{
    float3 p = (float3(id) + 0.5) / 32.0;
    gOutVol[id] = float4(worleyFbm(p, 2.0), worleyFbm(p, 4.0), worleyFbm(p, 8.0), 1.0);
}

[shader("compute")] [numthreads(8, 8, 1)]
void csCurlNoise(uint2 id : SV_DispatchThreadID)
{
    float2 uv = (float2(id) + 0.5) / 128.0;
    const float e = 1.0 / 128.0;
    float n  = perlinFbm(float3(uv.x, uv.y + e, 0.0), 4.0, 3);
    float s  = perlinFbm(float3(uv.x, uv.y - e, 0.0), 4.0, 3);
    float ea = perlinFbm(float3(uv.x + e, uv.y, 0.0), 4.0, 3);
    float w  = perlinFbm(float3(uv.x - e, uv.y, 0.0), 4.0, 3);
    float2 curl = float2(n - s, -(ea - w)) / (2.0 * e);
    gOut2D[id] = float4(curl * 0.1 * 0.5 + 0.5, 0.0, 1.0);
}

// Procedural stand-in for an artist-painted weather map.
[shader("compute")] [numthreads(8, 8, 1)]
void csWeather(uint2 id : SV_DispatchThreadID)
{
    float3 p = float3((float2(id) + 0.5) / 512.0, 0.37);
    float cov  = saturate(remap(perlinFbm(p, 4.0, 5), 0.42, 0.72, 0.0, 1.0));
    float rain = saturate(remap(perlinFbm(p + 7.3, 2.0, 3), 0.55, 0.75, 0.0, 1.0));
    float type = perlinFbm(p + 3.1, 2.0, 2);
    gOut2D[id] = float4(cov, rain, type, 1.0);
}

// ---------------------------------------------------------------------------------------
// Cloud density model
// ---------------------------------------------------------------------------------------
float heightFraction(float3 pos)
{
    float r = length(pos - float3(0, -gP.earthRadius, 0)) - gP.earthRadius;
    return saturate((r - gP.layerBottom) / (gP.layerTop - gP.layerBottom));
}

// Density-height gradients per cloud type (stratus, stratocumulus, cumulus), blended
// by the weather map's type channel. Each is a trapezoid: rise in [a,b], fall in [c,d].
float heightGradient(float h, float type)
{
    float4 stratus  = float4(0.00, 0.07, 0.08, 0.15);
    float4 strcum   = float4(0.00, 0.20, 0.42, 0.60);
    float4 cumulus  = float4(0.00, 0.08, 0.75, 1.00);
    float4 g = type < 0.5 ? lerp(stratus, strcum, type * 2.0) : lerp(strcum, cumulus, type * 2.0 - 1.0);
    return saturate(remap(h, g.x, g.y, 0, 1)) * saturate(remap(h, g.w, g.z, 0, 1));
}

float4 sampleWeather(float3 pos)
{
    float4 w = gWeather.SampleLevel(gRepeat, pos.xz / 60000.0 + 0.5, 0);
    w.r = saturate(w.r * gP.coverage * 1.6 + (gP.coverage - 0.5) * 0.6);
    w.g = max(w.g, gP.precipitation);
    w.b = saturate(lerp(w.b, gP.cloudType, 0.75));
    return w;
}

// cheap = base shape only (low-frequency); used while searching and for distant light samples.
float cloudDensity(float3 pos, float4 weather, bool cheap)
{
    float h = heightFraction(pos);

    // Wind: clouds drift and their tops are pushed further downwind (shear).
    float3 wind = gP.windDir * gP.windSpeed * gP.time;
    pos += wind + gP.windDir * h * h * 500.0;

    float4 low = gBaseNoise.SampleLevel(gRepeat, pos / 12000.0, 0);
    float lowFbm = low.g * 0.625 + low.b * 0.25 + low.a * 0.125;
    float base = remap(low.r, -(1.0 - lowFbm), 1.0, 0.0, 1.0);

    base *= heightGradient(h, weather.b);

    // Coverage: remap so low coverage only keeps the densest cores, then multiply
    // so sparse clouds stay thin and fluffy.
    float cov = weather.r;
    base = saturate(remap(base, 1.0 - cov, 1.0, 0.0, 1.0)) * cov;

    if (cheap || base <= 0.0) return base;

    // Detail erosion. Curl noise distorts the lookup for turbulent, wispy edges near the base.
    float2 curl = gCurl.SampleLevel(gRepeat, pos.xz / 8000.0, 0).rg * 2.0 - 1.0;
    float3 dp = pos + float3(curl.x, 0.0, curl.y) * (1.0 - h) * 300.0;
    float3 hi = gDetailNoise.SampleLevel(gRepeat, dp / 1600.0, 0).rgb;
    float hiFbm = hi.r * 0.625 + hi.g * 0.25 + hi.b * 0.125;
    // Wispy at the bottom, billowy at the top.
    float mod = lerp(hiFbm, 1.0 - hiFbm, saturate(h * 10.0));
    return saturate(remap(base, mod * 0.2, 1.0, 0.0, 1.0));
}

// ---------------------------------------------------------------------------------------
// Lighting model: Beer's law + Henyey-Greenstein + "powdered sugar" + rain absorption
// ---------------------------------------------------------------------------------------
float henyeyGreenstein(float cosT, float g)
{
    float g2 = g * g;
    return (1.0 - g2) / (4.0 * PI * pow(1.0 + g2 - 2.0 * g * cosT, 1.5));
}

float phase(float cosT)
{
    // Strong forward lobe for the silver lining, weak back lobe; scaled so phase ~1 at side angles.
    return lerp(henyeyGreenstein(cosT, gP.hgForward), henyeyGreenstein(cosT, -gP.hgBackward), 0.3) * 4.0 * PI;
}

// Beer-Powder: Beer's law alone makes thick clouds glow at their edges and darken toward the
// light; the powder term darkens edges facing the light, because in-scattering needs depth.
// It is view dependent, so it fades out when looking toward the sun.
float lightEnergy(float d, float precip, float cosT)
{
    float absorb = gP.absorption * (1.0 + precip * 4.0);   // rain clouds absorb more
    float beer   = exp(-d * absorb);
    float powder = 1.0 - exp(-d * 2.0);
    powder = lerp(1.0, powder, saturate(-cosT * 0.5 + 0.5));
    return 2.0 * beer * powder;
}

static const float3 kCone[6] = {
    float3( 0.38,  0.92, -0.10), float3(-0.85,  0.31,  0.43), float3( 0.12, -0.67,  0.73),
    float3(-0.44, -0.58, -0.68), float3( 0.79, -0.21,  0.57), float3(-0.08,  0.15, -0.98)
};

// 6 samples in a cone toward the sun with growing step, plus one far sample for shadows
// cast by distant clouds. Full samples near the march point, cheap ones once dense.
float sampleLightDensity(float3 pos, float stepLen)
{
    float d = 0.0;
    float3 p = pos;
    for (int i = 0; i < 6; i++)
    {
        p += (gP.sunDir + kCone[i] * float(i) * 0.15) * stepLen;
        float4 w = sampleWeather(p);
        d += cloudDensity(p, w, d > 0.3) * stepLen;
    }
    float3 far = pos + gP.sunDir * stepLen * 18.0;
    d += cloudDensity(far, sampleWeather(far), true) * stepLen * 3.0;
    return d / 100.0;  // density units per 100 m
}

// ---------------------------------------------------------------------------------------
// Ray march
// ---------------------------------------------------------------------------------------
bool sphereSpan(float3 ro, float3 rd, float r, out float tNear, out float tFar)
{
    float3 oc = ro - float3(0, -gP.earthRadius, 0);
    float b = dot(oc, rd), c = dot(oc, oc) - r * r, disc = b * b - c;
    if (disc < 0.0) { tNear = tFar = -1.0; return false; }
    float s = sqrt(disc);
    tNear = -b - s; tFar = -b + s;
    return true;
}

float3 skyColor(float3 rd)
{
    float y = max(rd.y, 0.0);
    float3 sky = lerp(float3(0.62, 0.74, 0.88), float3(0.18, 0.38, 0.72), pow(y, 0.5));
    float sun = max(dot(rd, gP.sunDir), 0.0);
    return sky + gP.sunColor * (pow(sun, 3000.0) * 30.0 + pow(sun, 24.0) * 0.35);
}

float ign(float2 px) { return frac(52.9829189 * frac(dot(px, float2(0.06711056, 0.00583715)))); }

struct VSOut { float4 pos : SV_Position; float2 uv : TEXCOORD0; };

[shader("vertex")]
VSOut vsFullscreen(uint vid : SV_VertexID)
{
    VSOut o;
    o.uv  = float2((vid << 1) & 2, vid & 2);
    o.pos = float4(o.uv * 2.0 - 1.0, 0.0, 1.0);
    return o;
}

[shader("fragment")]
float4 psClouds(VSOut i) : SV_Target
{
    float4 world = mul(gP.invViewProj, float4(i.uv * 2.0 - 1.0, 1.0, 1.0));
    float3 rd = normalize(world.xyz / world.w - gP.cameraPos);
    float3 ro = gP.cameraPos;
    float3 bg = skyColor(rd);
    if (rd.y < 0.0) return float4(bg, 1.0);

    // Camera is below the layer: march from the inner shell to the outer shell.
    float n0, f0, n1, f1;
    sphereSpan(ro, rd, gP.earthRadius + gP.layerBottom, n0, f0);
    sphereSpan(ro, rd, gP.earthRadius + gP.layerTop,    n1, f1);
    float tStart = f0, tEnd = min(f1, 60000.0);
    if (tEnd <= tStart) return float4(bg, 1.0);

    // 64..128 samples: more at the horizon where the path through the layer is longer.
    int   steps   = int(lerp(128.0, 64.0, saturate(rd.y)));
    float stepLen = (tEnd - tStart) / float(steps);
    float t = tStart + stepLen * ign(i.pos.xy + float(gP.frame % 64u) * 5.588238);

    float  cosT = dot(rd, gP.sunDir);
    float  ph   = phase(cosT);
    float  T    = 1.0;
    float3 L    = 0.0;
    int    zeroRun = 0;
    bool   inCloud = false;

    for (int s = 0; s < steps && T > 0.01; s++)
    {
        float3 p = ro + rd * t;
        float4 w = sampleWeather(p);

        if (!inCloud)
        {
            // Cheap search with doubled step; on a hit step back and switch to full samples.
            if (cloudDensity(p, w, true) > 0.0) { inCloud = true; t -= stepLen; zeroRun = 0; continue; }
            t += stepLen * 2.0;
            continue;
        }

        float d = cloudDensity(p, w, false);
        if (d > 0.0)
        {
            zeroRun = 0;
            float h  = heightFraction(p);
            float ld = sampleLightDensity(p, 110.0);
            float3 sun = gP.sunColor * lightEnergy(ld, w.g, cosT) * ph;
            float3 amb = lerp(float3(0.16, 0.20, 0.27), float3(0.45, 0.52, 0.62), h);  // brighter tops
            float  ext = d * stepLen * 0.02;
            float  Ts  = exp(-ext);
            // Energy-conserving in-scatter over the step.
            L += T * (sun + amb) * (1.0 - Ts);
            T *= Ts;
        }
        else if (++zeroRun > 6) inCloud = false;   // left the cloud: back to cheap search
        t += stepLen;
        if (t > tEnd) break;
    }

    // Aerial perspective: distant clouds fade into the horizon haze.
    float fog = 1.0 - exp(-tStart * 0.00004);
    float3 col = bg * T + lerp(L, bg * (1.0 - T), fog);
    return float4(1.0 - exp(-col * 1.1), 1.0);   // simple exposure tonemap
}
