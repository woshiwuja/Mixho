// model: dal Transform dell'entità (offset 0), il resto è condiviso.
struct SceneParams
{
    float4x4 model;
    float4x4 viewProj;
    float4x4 view;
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
    float4 normal : SV_Target2; // normale view space, in 0..1
};

[shader("vertex")]
VSOut vertMain(VSIn i)
{
    float4 world = mul(scene.model, float4(i.position, 1.0));
    VSOut o;
    o.pos    = mul(scene.viewProj, world);
    o.normal = mul((float3x3)scene.model, i.normal);
    o.uv     = i.uv;
    return o;
}

[shader("fragment")]
GBuffer fragMain(VSOut i, bool front : SV_IsFrontFace)
{
    float3 n = normalize(front ? i.normal : -i.normal);

    // Qui andranno: shadow map (netta, senza PCF), spot con attenuazione, ecc.
    // L'importante è che esca UN numero, non un colore.
    float shadow = 1.0;
    float diffuse = max(dot(n, -normalize(scene.lightDir)), 0.0);

    GBuffer g;
    g.albedo = float4(albedoMap.Sample(i.uv).rgb, 1.0);
    g.light  = saturate(diffuse * shadow + scene.ambient);
    float3 nv = normalize(mul((float3x3)scene.view, n));
    g.normal = float4(nv * 0.5 + 0.5, 1.0);
    return g;
}
