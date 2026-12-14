struct Params
{
    float4x4 viewProj;
    float4x4 model;
};

[[vk::push_constant]] ConstantBuffer<Params> params;

[[vk::binding(0, 0)]] Sampler2D albedo;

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

[shader("vertex")]
VSOut vertMain(VSIn i)
{
    float4 world = mul(params.model, float4(i.position, 1.0));

    VSOut o;
    o.pos    = mul(params.viewProj, world);
    o.normal = mul((float3x3)params.model, i.normal);
    o.uv     = i.uv;
    return o;
}

[shader("fragment")]
float4 fragMain(VSOut i, bool front : SV_IsFrontFace) : SV_Target
{
    float3 n     = normalize(front ? i.normal : -i.normal);
    float  light = max(dot(n, normalize(float3(0.4, 0.8, 0.5))), 0.0) * 0.8 + 0.2;
    float4 base  = albedo.Sample(i.uv);
    return float4(base.rgb * light, base.a);
}
