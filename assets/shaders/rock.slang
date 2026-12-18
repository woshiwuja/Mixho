// Stesso layout di push constant di stylized_scene: model, poi SceneParams.
struct SceneParams
{
    float4x4 model;
    float4x4 viewProj;
    float4x4 view;
    float3   lightDir;
    float    ambient;
};
[[vk::push_constant]] ConstantBuffer<SceneParams> scene;

static const float3 rock_color = float3(0.42, 0.40, 0.38);
static const float  frequency  = 1.7;  // per metro
static const float  amplitude  = 0.09; // metri

float3 gradient(float3 p)
{
    p = float3(dot(p, float3(127.1, 311.7, 74.7)),
               dot(p, float3(269.5, 183.3, 246.1)),
               dot(p, float3(113.5, 271.9, 124.6)));
    return -1.0 + 2.0 * frac(sin(p) * 43758.5453123);
}

// Perlin (gradient noise) 3D, circa in [-1, 1].
float perlin(float3 p)
{
    float3 i = floor(p);
    float3 f = frac(p);
    float3 u = f * f * (3.0 - 2.0 * f);
    float n000 = dot(gradient(i + float3(0, 0, 0)), f - float3(0, 0, 0));
    float n100 = dot(gradient(i + float3(1, 0, 0)), f - float3(1, 0, 0));
    float n010 = dot(gradient(i + float3(0, 1, 0)), f - float3(0, 1, 0));
    float n110 = dot(gradient(i + float3(1, 1, 0)), f - float3(1, 1, 0));
    float n001 = dot(gradient(i + float3(0, 0, 1)), f - float3(0, 0, 1));
    float n101 = dot(gradient(i + float3(1, 0, 1)), f - float3(1, 0, 1));
    float n011 = dot(gradient(i + float3(0, 1, 1)), f - float3(0, 1, 1));
    float n111 = dot(gradient(i + float3(1, 1, 1)), f - float3(1, 1, 1));
    float x00 = lerp(n000, n100, u.x);
    float x10 = lerp(n010, n110, u.x);
    float x01 = lerp(n001, n101, u.x);
    float x11 = lerp(n011, n111, u.x);
    return 2.0 * lerp(lerp(x00, x10, u.y), lerp(x01, x11, u.y), u.z);
}

float fbm(float3 p)
{
    return perlin(p) + 0.5 * perlin(p * 2.03 + 11.3);
}

struct VSIn
{
    [[vk::location(0)]] float3 position : POSITION;
    [[vk::location(1)]] float3 normal   : NORMAL;
    [[vk::location(2)]] float2 uv       : TEXCOORD0;
};

struct VSOut
{
    float4 pos    : SV_Position;
    float3 world  : POSITION;
    float3 normal : NORMAL;
};

struct GBuffer
{
    float4 albedo : SV_Target0;
    float  light  : SV_Target1;
    float4 normal : SV_Target2;
};

[shader("vertex")]
VSOut vertMain(VSIn i)
{
    float3 w = mul(scene.model, float4(i.position, 1.0)).xyz;
    // Spostamento vettoriale funzione della sola posizione world, non della normale:
    // vertici coincidenti (spigoli, blocchi vicini) si spostano uguali e la roccia resta chiusa.
    float3 p = w * frequency;
    w += amplitude * float3(fbm(p), fbm(p + 17.1), fbm(p + 43.7));
    VSOut o;
    o.pos    = mul(scene.viewProj, float4(w, 1.0));
    o.world  = w;
    o.normal = mul((float3x3)scene.model, i.normal);
    return o;
}

[shader("fragment")]
GBuffer fragMain(VSOut i)
{
    // Normale flat dalla geometria spostata, orientata come quella originale della faccia.
    float3 n = normalize(cross(ddx(i.world), ddy(i.world)));
    if (dot(n, i.normal) < 0.0) {
        n = -n;
    }
    float diffuse = max(dot(n, -normalize(scene.lightDir)), 0.0);
    float shade = 0.85 + 0.15 * perlin(i.world * 4.0);

    GBuffer g;
    g.albedo = float4(rock_color * shade, 1.0);
    g.light  = saturate(diffuse + scene.ambient);
    float3 nv = normalize(mul((float3x3)scene.view, n));
    g.normal = float4(nv * 0.5 + 0.5, 1.0);
    return g;
}
