struct CompositeParams
{
    float3 shadowTint;
    float  levels;
    float3 darkColor;
    float  depthEdge;
    float  normalEdge;
    uint   ditherMode;
    float  near;
    float  far;
    float  yaw;
    float  pitch;
    float  tanHalfFov;
    float  _pad;
};
[[vk::push_constant]] ConstantBuffer<CompositeParams> comp;

[[vk::binding(0, 0)]] Sampler2D<float4> gAlbedo;
[[vk::binding(1, 0)]] Sampler2D<float>  gLight;
[[vk::binding(2, 0)]] Sampler2D<float4> gNormal;
[[vk::binding(3, 0)]] Sampler2D<float>  gDepth;

[[vk::binding(4, 0)]] [[vk::image_format("rgba16f")]] RWTexture2D<float4> output;

float bayer(int2 p)
{
    int a = p.x ^ p.y;
    int v = ((a & 1) << 3) | ((p.y & 1) << 2) | (a & 2) | ((p.y & 2) >> 1);
    return (v + 0.5) / 16.0;
}

float lineThreshold(int2 p, float3 n)
{
    float2 dir = float2(n.x, -n.y);
    if (dot(dir, dir) < 0.01)
    {
        return bayer(p);
    }
    int o = int(round(atan2(dir.y, dir.x) * (4.0 / 3.14159265))) & 3;
    int t = o == 0 ? p.x
          : o == 2 ? p.y
          : o == 1 ? p.x + p.y
          :          p.x - p.y;
    int v = ((t & 1) << 3) | ((t & 2) << 1);
    return (v + 2.0) / 16.0;
}

float threshold(int2 p, float3 n)
{
    if (comp.ditherMode == 0)
    {
        return bayer(p);
    }
    return lineThreshold(p, n);
}

// Coordinate del pattern fissate alle direzioni del mondo, non ai pixel: ruotando la camera
// il dither resta fermo (trucco di Obra Dinn). Raggio del pixel -> yaw/pitch -> angoli sferici.
// Il roll è ignorato: con roll != 0 il pattern torna a muoversi.
int2 ditherCoord(int2 p, uint w, uint h)
{
    float2 ndc = (float2(p) + 0.5) / float2(w, h) * 2.0 - 1.0;
    float3 v = float3(ndc.x * comp.tanHalfFov * float(w) / float(h), -ndc.y * comp.tanHalfFov, -1.0);
    float sp = sin(comp.pitch), cp = cos(comp.pitch);
    v = float3(v.x, v.y * cp - v.z * sp, v.y * sp + v.z * cp);
    float sy = sin(comp.yaw), cy = cos(comp.yaw);
    float3 d = normalize(float3(v.x * cy + v.z * sy, v.y, -v.x * sy + v.z * cy));

    float el = asin(d.y);
    float az = atan2(d.x, -d.z);
    // Pixel per radiante al centro dello schermo: lì il pattern resta 1:1 coi pixel.
    // cos(el) evita che il pattern si stiri in orizzontale guardando in alto o in basso.
    float k = float(h) * 0.5 / comp.tanHalfFov;
    return int2(floor(float2(az * cos(el), -el) * k));
}

float3 loadNormal(int2 p) { return gNormal.Load(int3(p, 0)).xyz * 2.0 - 1.0; }

float loadDepth(int2 p)
{
    float d = gDepth.Load(int3(p, 0));
    return comp.near * comp.far / (comp.far - d * (comp.far - comp.near));
}

bool isEdgeWith(int2 q, float d, float3 n, bool crease_side)
{
    float dq = loadDepth(q);
    if (dq - d > comp.depthEdge * d)
    {
        return true;
    }
    return crease_side && abs(dq - d) <= comp.depthEdge * d && 1.0 - dot(n, loadNormal(q)) > comp.normalEdge;
}

bool isEdge(int2 p, int2 last, float d, float3 n)
{
    return isEdgeWith(min(p + int2(1, 0), last), d, n, true)
        || isEdgeWith(max(p - int2(1, 0), 0), d, n, false)
        || isEdgeWith(min(p + int2(0, 1), last), d, n, true)
        || isEdgeWith(max(p - int2(0, 1), 0), d, n, false);
}

[shader("compute")]
[numthreads(8, 8, 1)]
void compMain(uint3 id : SV_DispatchThreadID)
{
    uint w, h;
    gDepth.GetDimensions(w, h);
    if (id.x >= w || id.y >= h)
    {
        return;
    }
    int2   last = int2(w, h) - 1;
    int2   p = int2(id.xy);
    float3 A = gAlbedo.Load(int3(p, 0)).rgb;
    float  L = gLight.Load(int3(p, 0));
    float3 N = loadNormal(p);
    float  D = loadDepth(p);

    float n  = comp.levels - 1.0;
    float lv = floor(L * n + threshold(ditherCoord(p, w, h), N)) / n;

    float3 col = lv < 0.25 ? comp.darkColor
               : lv < 0.75 ? A * comp.shadowTint
               :             A;

    if (isEdge(p, last, D, N))
    {
        // Luce senza dither (col dither il bordo era tratteggiato). Contrasto con la media
        // percepita della faccia: chiara -> bordo scuro, scura -> bordo albedo.
        col = L > 0.5 ? comp.darkColor : A;
    }

    output[p] = float4(col, 1.0);
}
