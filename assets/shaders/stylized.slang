// BOZZA: serve a capire la struttura, non è testata.
// Tre pass nello stesso file:
//   1. scene*     -> bassa res, MRT (albedo, luce, normale) + depth
//   2. composite* -> bassa res, fullscreen: quantizza luce, dither, bordi
//   3. upscale*   -> piena res, fullscreen: nearest a scala intera + scanline

// ============================================================================
// 1. SCENA (forward, scrive in più attachment)
// ============================================================================

struct SceneParams
{
    float4x4 viewProj;
    float4x4 model;
    float3   lightDir;   // luce direzionale, per iniziare
    float    ambient;
};
[[vk::push_constant]] ConstantBuffer<SceneParams> scene;

[[vk::binding(0, 0)]] Sampler2D albedoMap;

struct VSIn
{
    [[vk::location(0)]] float3 position : POSITION;
    [[vk::location(1)]] float3 normal   : NORMAL;
    [[vk::location(2)]] float2 uv       : TEXCOORD0;
};

struct VSOut
{
    float4 pos    : SV_Position;
    float3 normal : NORMAL;
    float2 uv     : TEXCOORD0;
};

struct GBuffer
{
    float4 albedo : SV_Target0; // rgb: colore base, senza luce
    float  light  : SV_Target1; // scalare 0..1, niente colore
    float4 normal : SV_Target2; // normale world, in 0..1
};

[shader("vertex")]
VSOut sceneVert(VSIn i)
{
    float4 world = mul(scene.model, float4(i.position, 1.0));
    VSOut o;
    o.pos    = mul(scene.viewProj, world);
    o.normal = mul((float3x3)scene.model, i.normal);
    o.uv     = i.uv;
    return o;
}

[shader("fragment")]
GBuffer sceneFrag(VSOut i, bool front : SV_IsFrontFace)
{
    float3 n = normalize(front ? i.normal : -i.normal);

    // Qui andranno: shadow map (netta, senza PCF), spot con attenuazione, ecc.
    // L'importante è che esca UN numero, non un colore.
    float shadow = 1.0;
    float diffuse = max(dot(n, -normalize(scene.lightDir)), 0.0);

    GBuffer g;
    g.albedo = float4(albedoMap.Sample(i.uv).rgb, 1.0);
    g.light  = saturate(diffuse * shadow + scene.ambient);
    g.normal = float4(n * 0.5 + 0.5, 1.0);
    return g;
}

// ============================================================================
// Triangolo fullscreen, condiviso da composite e upscale
// ============================================================================

struct FSOut
{
    float4 pos : SV_Position;
    float2 uv  : TEXCOORD0;
};

[shader("vertex")]
FSOut fullscreenVert(uint vid : SV_VertexID)
{
    // 3 vertici che coprono lo schermo, senza vertex buffer
    float2 uv = float2((vid << 1) & 2, vid & 2);
    FSOut o;
    o.pos = float4(uv * 2.0 - 1.0, 0.0, 1.0);
    o.uv  = uv;
    return o;
}

// ============================================================================
// 2. COMPOSITE (bassa res)
// ============================================================================

struct CompositeParams
{
    float3 shadowTint;     // per scena: blu (ref1/2), oliva (ref5)...
    float  levels;         // livelli di luce, es. 3
    float3 darkColor;      // il "nero" della scena, non per forza 0
    float  depthEdge;      // soglia relativa sulla depth, es. 0.02
    float  normalEdge;     // soglia su 1 - dot(n, nn), es. 0.3
    uint   ditherMode;     // 0 = bayer, 1 = righe
};
[[vk::push_constant]] ConstantBuffer<CompositeParams> comp;

// Load con coordinate intere: niente sampler, niente filtraggio.
[[vk::binding(0, 0)]] Texture2D<float4> gAlbedo;
[[vk::binding(1, 0)]] Texture2D<float>  gLight;
[[vk::binding(2, 0)]] Texture2D<float4> gNormal;
[[vk::binding(3, 0)]] Texture2D<float>  gDepth;

static const float bayer4[16] = {
     0,  8,  2, 10,
    12,  4, 14,  6,
     3, 11,  1,  9,
    15,  7, 13,  5,
};

// Righe orizzontali: la soglia dipende quasi solo dalla riga.
// Alla stessa luce si accendono righe intere -> effetto ref3.
static const float lines4[16] = {
     0,  1,  0,  1,
     8,  9,  8,  9,
     4,  5,  4,  5,
    12, 13, 12, 13,
};

float threshold(int2 p)
{
    int i = (p.y & 3) * 4 + (p.x & 3);
    float v = comp.ditherMode == 0 ? bayer4[i] : lines4[i];
    return (v + 0.5) / 16.0; // 0..1
}

float3 loadNormal(int2 p) { return gNormal.Load(int3(p, 0)).xyz * 2.0 - 1.0; }
float  loadDepth(int2 p)  { return gDepth.Load(int3(p, 0)); }

bool isEdge(int2 p)
{
    // Depth: va linearizzata per avere soglie sensate; qui è grezza.
    float  d = loadDepth(p);
    float3 n = loadNormal(p);

    // Solo destra e sotto: bordo di 1 pixel, non 2.
    int2 offs[2] = { int2(1, 0), int2(0, 1) };
    for (int k = 0; k < 2; k++)
    {
        int2 q = p + offs[k];
        if (abs(d - loadDepth(q)) / max(d, 1e-4) > comp.depthEdge) return true;
        if (1.0 - dot(n, loadNormal(q)) > comp.normalEdge) return true;
    }
    return false;
}

[shader("fragment")]
float4 compositeFrag(FSOut i) : SV_Target
{
    int2   p = int2(i.pos.xy);           // pixel della bassa res
    float3 A = gAlbedo.Load(int3(p, 0)).rgb;
    float  L = gLight.Load(int3(p, 0));

    // Quantizza la luce. La soglia sposta il floor: il dither appare
    // solo vicino al passaggio tra un livello e l'altro.
    float n  = comp.levels - 1.0;
    float lv = floor(L * n + threshold(p)) / n; // con levels=3: 0, 0.5, 1

    // Rampa: scuro -> albedo tinto -> albedo pieno
    float3 col = lv < 0.25 ? comp.darkColor
               : lv < 0.75 ? A * comp.shadowTint
               :             A;

    // Bordi: invertono lo stato di luce.
    // Superficie illuminata -> linea scura; in ombra -> linea col colore base.
    if (isEdge(p))
        col = lv > 0.5 ? comp.darkColor : A;

    return float4(col, 1.0);
}

// ============================================================================
// 3. UPSCALE + CRT (piena res)
// ============================================================================

struct UpscaleParams
{
    int2  lowSize;     // es. 320x180
    int2  offset;      // angolo del rettangolo centrato (bande nere)
    int   scale;       // intero: min(win.w / low.w, win.h / low.h)
    float scanline;    // 0 = spento, 0.15 = leggero
};
[[vk::push_constant]] ConstantBuffer<UpscaleParams> up;

[[vk::binding(0, 0)]] Texture2D<float4> lowRes;

[shader("fragment")]
float4 upscaleFrag(FSOut i) : SV_Target
{
    int2 win = int2(i.pos.xy) - up.offset;
    int2 p   = win / up.scale;           // nearest, senza sampler

    if (any(win < 0) || any(p >= up.lowSize))
        return float4(0, 0, 0, 1);       // bande

    float3 col = lowRes.Load(int3(p, 0)).rgb;

    // Scanline: scurisce l'ultima riga di ogni pixel grosso.
    // Il bloom (alone di ref6) richiede un blur separato: lo rimando.
    if (up.scale > 2 && (win.y % up.scale) == up.scale - 1)
        col *= 1.0 - up.scanline;

    return float4(col, 1.0);
}
