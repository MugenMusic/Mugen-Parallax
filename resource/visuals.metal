// =============================================================================
//  Mugen Visualizer — shaders Metal (GPU)
//  Made by Mugen
//
//  Arquitetura inspirada em redes de nós tipo TouchDesigner, mas própria:
//
//    [cena gerada pelo áudio] ──┐
//                               ├─► FEEDBACK (zoom/rotação/distorção do frame
//    [frame anterior] ──────────┘    anterior + rasto + deriva de cor)
//                                         │
//                                         ▼
//                         POST (simetria/caleidoscópio, glitch RGB,
//                               tonemap, vinheta) ──► ecrã
//
//  Uniforms (buffer 0) — array de floats, índices partilhados com o .mm:
//    0 tempo(s)        1 dt(s)          2 largura(px)    3 altura(px)
//    4 rms             5 pico           6 graves         7 médios
//    8 agudos          9 centro espetral 10 transientes  11 pulso do beat
//   12 cena           13 paleta        14 segmentos simetria 15 feedback
//   16 zoom(-1..1)    17 rotação(-1..1) 18 distorção    19 glitch
//   20 reação beat    21 matiz(0..1)   22 brilho        23 largura estéreo
//   24 contador beats 25 fase dos graves 26 sinal presente 27 semente do acento
//   28 pulso do acento 29 ângulo de rotação sincronizado 30 modo seguro 31 reservado
//  buffer 1: 64 bandas   buffer 2: 256 pontos de onda   buffer 3: 64 picos
//  buffer 4: 8 ondulações (x, y, nascimento, força) para a cena Maré
// =============================================================================
#include <metal_stdlib>
using namespace metal;

struct VSOut
{
    float4 position [[position]];
    float2 uv;
};

// Triângulo que cobre o ecrã todo (sem vertex buffer)
vertex VSOut mv_vertex (uint vid [[vertex_id]])
{
    float2 pos = float2 (float ((vid << 1) & 2u), float (vid & 2u));
    VSOut o;
    o.position = float4 (pos * 2.0 - 1.0, 0.0, 1.0);
    o.uv = float2 (pos.x, 1.0 - pos.y);
    return o;
}

// ---------------------------------------------------------------------------
//  Utilitários
// ---------------------------------------------------------------------------
float hash21 (float2 p)
{
    p = fract (p * float2 (123.34, 456.21));
    p += dot (p, p + 45.32);
    return fract (p.x * p.y);
}

float vnoise (float2 p)
{
    float2 i = floor (p);
    float2 f = fract (p);
    float a = hash21 (i);
    float b = hash21 (i + float2 (1.0, 0.0));
    float c = hash21 (i + float2 (0.0, 1.0));
    float d = hash21 (i + float2 (1.0, 1.0));
    float2 u = f * f * (3.0 - 2.0 * f);
    return mix (mix (a, b, u.x), mix (c, d, u.x), u.y);
}

float fbm (float2 p)
{
    float v = 0.0;
    float a = 0.5;
    for (int i = 0; i < 5; ++i)
    {
        v += a * vnoise (p);
        p = p * 2.03 + float2 (1.7, 9.2);
        a *= 0.5;
    }
    return v;
}

float2x2 rot2 (float a)
{
    float c = cos (a);
    float s = sin (a);
    return float2x2 (float2 (c, s), float2 (-s, c));
}

float3 hsv2rgb (float3 c)
{
    float3 p = abs (fract (c.xxx + float3 (1.0, 2.0 / 3.0, 1.0 / 3.0)) * 6.0 - 3.0);
    return c.z * mix (float3 (1.0), clamp (p - 1.0, float3 (0.0), float3 (1.0)), float3 (c.y));
}

// Roda a cor à volta do eixo cinzento (muda o matiz, mantém a luminância aprox.)
float3 hueRotate (float3 c, float angle)
{
    const float3 k = float3 (0.57735026919);
    float ca = cos (angle);
    float sa = sin (angle);
    return c * ca + cross (k, c) * sa + k * dot (k, c) * (1.0 - ca);
}

float3 palette (float x, int mode, float hue)
{
    x = fract (x);
    if (mode == 0) // Espectro: arco-íris completo
    {
        return hsv2rgb (float3 (fract (x + hue), 0.85, 1.0));
    }
    if (mode == 1) // Mono: uma cor, várias intensidades
    {
        float3 base = hsv2rgb (float3 (hue, 0.6, 1.0));
        return base * (0.3 + 0.7 * x) + float3 (0.08) * x;
    }
    if (mode == 2) // Neon: magentas/cianos saturados
    {
        float3 c = 0.5 + 0.5 * cos (6.2831853 * (x * float3 (1.0, 0.7, 0.4) + float3 (0.0, 0.15, 0.2) + hue));
        return c * c * 1.6;
    }
    // Térmico: preto → vermelho → amarelo → branco
    float3 t = float3 (smoothstep (0.0, 0.4, x), smoothstep (0.3, 0.75, x), smoothstep (0.65, 1.0, x));
    return hueRotate (t, hue * 6.2831853);
}

float specAt (constant float* s, float t)
{
    t = clamp (t, 0.0, 1.0) * 63.0;
    int i0 = int (floor (t));
    int i1 = min (i0 + 1, 63);
    return mix (s[i0], s[i1], t - float (i0));
}

float waveAt (constant float* w, float t)
{
    t = clamp (t, 0.0, 1.0) * 255.0;
    int i0 = int (floor (t));
    int i1 = min (i0 + 1, 255);
    return mix (w[i0], w[i1], t - float (i0));
}

// Linha suave (gaussiana) a uma distância d, com espessura w
float glowLine (float d, float w)
{
    float x = d / max (w, 0.0001);
    return exp (-x * x);
}

// ---------------------------------------------------------------------------
//  Cenas (geram a "tinta nova" que entra no feedback em cada frame)
// ---------------------------------------------------------------------------

// 0 — Túnel: contorno espetral circular que o zoom transforma em túnel infinito
float3 sceneTunnel (float2 p, constant float* U, constant float* S, int pal, float hue)
{
    float t = U[0];
    float beat = U[11] * U[20];
    float r = length (p);
    float a = atan2 (p.y, p.x);
    float ta = abs (a) / M_PI_F;
    float s = specAt (S, ta);
    float seed = U[27];
    float lobes = 3.0 + fmod (seed, 5.0); // cada acento muda o número de "pétalas"
    float rr = 0.10 + 0.05 * U[4] + 0.30 * s + 0.025 * sin (a * lobes + seed * 1.3) * (0.5 + s);
    float line = glowLine (r - rr, 0.004 + 0.012 * U[5]);
    float3 col = palette (ta * 0.8 + t * 0.03 + U[9] * 0.5, pal, hue) * line * (0.5 + 1.4 * s);

    // onda de choque que sai do centro em cada acento forte
    float acc = U[28];
    col += palette (seed * 0.13, pal, hue) * glowLine (r - (0.08 + (1.0 - acc) * 0.7), 0.012) * acc * 1.5;

    // núcleo que pisca com os beats
    float core = exp (-r * r / (0.0015 + 0.02 * beat));
    col += palette (t * 0.1 + 0.5, pal, hue) * core * beat * 1.6;
    return col;
}

// 1 — Nébula: nuvens de ruído fractal que respiram com o volume
float3 sceneNebula (float2 p, constant float* U, int pal, float hue)
{
    float t = U[0];
    float beat = U[11] * U[20];
    float2 q = p * 2.2 + U[27] * float2 (1.37, -0.91); // acento: salta para outra zona da nuvem
    float tt = t * 0.08 + U[25] * 0.15;
    float2 warpv = float2 (fbm (q * 1.7 + tt), fbm (q * 1.7 - tt + 3.1));
    float n = fbm (q + float2 (tt, -tt * 0.7) + 0.6 * warpv);
    float thr = 0.60 - U[4] * 0.32 - beat * 0.08;
    float m = smoothstep (thr, thr + 0.12, n);
    float3 col = palette (n * 1.3 + U[9] * 0.6 + t * 0.02, pal, hue) * m * (0.15 + 0.8 * U[7] + 0.6 * U[6]);

    // faíscas nos agudos
    float sp = step (0.986 - U[8] * 0.02, hash21 (floor (q * 90.0) + floor (t * 24.0)));
    col += float3 (sp * U[8] * 1.4);
    return col;
}

// 2 — Grelha: matriz de pontos instanciados (cada célula reage a uma banda)
float3 sceneLattice (float2 p, float aspect, constant float* U, constant float* S, int pal, float hue)
{
    float t = U[0];
    float beat = U[11] * U[20];
    p.y += sin (p.x * 8.0 + t * 2.0) * 0.03 * U[6];
    p.x += cos (p.y * 6.0 - t * 1.5) * 0.02 * U[7];

    float N = 10.0 + fmod (U[27] * 3.0, 9.0); // acento: muda a densidade da grelha
    float2 g = p * N;
    float2 id = floor (g);
    float2 f = fract (g) - 0.5;
    float d = clamp (length (id + 0.5) / (N * 0.55 * max (aspect, 1.0)), 0.0, 1.0);
    float s = specAt (S, d);
    float h = hash21 (id);

    float2 jitter = 0.15 * float2 (sin (t + h * 6.2831853), cos (t * 1.3 + h * 6.2831853)) * U[7];
    float rad = 0.06 + 0.30 * s + beat * 0.12 * h;
    float dotv = 1.0 - smoothstep (rad - 0.06, rad, length (f + jitter));

    float edge = max (smoothstep (0.47, 0.5, abs (f.x)), smoothstep (0.47, 0.5, abs (f.y)));
    float3 col = palette (d * 0.7 + h * 0.2 + t * 0.02, pal, hue) * dotv * (0.3 + s);
    col += palette (0.5 + t * 0.05, pal, hue) * edge * U[8] * 0.35;
    return col;
}

// 3 — Órbita: barras espetrais em anel + partículas em órbita
float3 sceneOrbit (float2 p, constant float* U, constant float* S, constant float* P, int pal, float hue)
{
    float t = U[0];
    float r = length (p);
    float a = atan2 (p.y, p.x);
    float a01 = (a + M_PI_F) / (2.0 * M_PI_F);
    float bars = 32.0 + 8.0 * fmod (U[27], 4.0); // acento: muda o número de barras
    float bi = floor (a01 * bars);
    float bf = fract (a01 * bars);
    float band = abs (bi / bars * 2.0 - 1.0);
    float s = specAt (S, band);
    float pk = specAt (P, band);

    float inner = 0.17 + 0.04 * U[4];
    float outer = inner + 0.03 + 0.30 * s;
    float shape = smoothstep (0.0, 0.12, bf) * (1.0 - smoothstep (0.88, 1.0, bf));
    float bar = step (inner, r) * step (r, outer) * shape;
    float3 col = palette (bi / bars + t * 0.02, pal, hue) * bar * (0.3 + s);

    // marca do pico
    float pr = inner + 0.03 + 0.30 * pk;
    col += palette (bi / bars + 0.5, pal, hue) * glowLine (r - pr, 0.003) * shape * 0.8;

    // partículas
    for (int i = 0; i < 10; ++i)
    {
        float fi = float (i);
        float bs = specAt (S, fi / 10.0);
        float dir = (fmod (fi, 2.0) < 1.0) ? 1.0 : -1.0;
        float ang = t * (0.25 + 0.07 * fi) * dir + fi * 2.4 + U[25] * 0.3;
        float rad = 0.32 + 0.12 * bs + 0.05 * sin (t * 0.7 + fi);
        float2 c = rad * float2 (cos (ang), sin (ang));
        float2 dv = p - c;
        float dd = dot (dv, dv);
        col += palette (fi / 10.0 + 0.3, pal, hue) * (0.0006 + 0.002 * bs) / (dd + 0.0004) * 0.1;
    }
    return col;
}

// 4 — Onda: osciloscópio com rastos (o feedback desenha "fitas")
float3 sceneWave (float2 uv, float2 p, constant float* U, constant float* W, int pal, float hue)
{
    float t = U[0];
    float x01 = clamp (uv.x, 0.0, 1.0);
    float w = waveAt (W, x01);
    float amp = 0.32 * (0.6 + U[5]);
    float thick = 0.003 + 0.01 * U[4];

    float y = w * amp;
    float3 col = palette (x01 * 0.5 + t * 0.05 + U[9], pal, hue) * glowLine (p.y - y, thick) * 1.2;

    float y2 = -w * amp * 0.6;
    col += palette (x01 * 0.5 + 0.5, pal, hue) * glowLine (p.y - y2, thick * 0.7) * U[8] * 0.8;

    // acento: cópias paralelas da onda (1 a 3)
    float copies = fmod (U[27], 3.0);
    for (int i = 1; i <= 2; ++i)
    {
        if (float (i) > copies)
            break;
        float off = 0.18 * float (i);
        float k = 0.5 / float (i);
        col += palette (x01 * 0.5 + 0.2 * float (i), pal, hue) *
               (glowLine (p.y - y * k - off, thick) + glowLine (p.y - y * k + off, thick)) * 0.5;
    }
    return col;
}

// 5 — Maré: superfície de água vista de cima; cada beat é uma pedra
float tideHeight (float2 p, constant float* U, constant float4* R)
{
    float t = U[0];
    float sw = 0.015 + 0.05 * U[6];
    float h = sw * sin (dot (p, float2 (3.1, 1.7)) * 2.0 + t * 0.9);
    h += sw * 0.7 * sin (dot (p, float2 (-2.3, 2.9)) * 2.0 - t * 1.1);
    h += U[8] * 0.004 * vnoise (p * 40.0 + t * 3.0); // brilho fino nos agudos

    for (int i = 0; i < 8; ++i)
    {
        float4 rp = R[i];
        float age = t - rp.z;
        if (rp.w <= 0.0 || age < 0.0 || age > 6.0)
            continue;
        float r = length (p - rp.xy);
        float x = r - age * 0.35;                    // a frente da onda afasta-se
        float env = exp (-x * x * 40.0) * exp (-age * 0.7) * rp.w;
        h += sin (x * 60.0) * env * 0.05;
    }
    return h;
}

float3 sceneTide (float2 p, constant float* U, constant float4* R, int pal, float hue)
{
    const float e = 0.002;
    float h = tideHeight (p, U, R);
    float hx = tideHeight (p + float2 (e, 0.0), U, R);
    float hy = tideHeight (p + float2 (0.0, e), U, R);
    float3 n = normalize (float3 (-(hx - h) / e, -(hy - h) / e, 1.0));

    float3 L = normalize (float3 (0.4, 0.5, 0.8));
    float spec = pow (max (dot (reflect (-L, n), float3 (0.0, 0.0, 1.0)), 0.0), 60.0);
    float slope = 1.0 - n.z;

    float3 deep = palette (0.55 + h * 4.0 + U[9] * 0.3, pal, hue) * (0.04 + 0.2 * U[4]);
    float3 crest = palette (0.9 + slope * 2.0, pal, hue) * spec * (0.6 + 1.5 * U[8]);
    float caustic = pow (abs (sin ((p.x + h * 8.0) * 40.0) * sin ((p.y - h * 8.0) * 40.0)), 8.0);
    float3 col = deep + crest + palette (0.3, pal, hue) * caustic * U[7] * 0.25 + slope * 0.6 * palette (0.7, pal, hue);
    return col * 0.8;
}

// 6 — Vitral: vidro colorido em células; cada célula acende com a sua frequência
float3 sceneGlass (float2 p, constant float* U, constant float* S, int pal, float hue)
{
    float t = U[0];
    float seed = U[27];
    float scale = 4.0 + fmod (seed, 3.0) * 1.5; // acento: corta o vidro de outra maneira
    float2 g = p * scale;
    float2 ip = floor (g);
    float2 fp = fract (g);

    float d1 = 8.0;
    float d2 = 8.0;
    float2 bestId = float2 (0.0);
    for (int j = -1; j <= 1; ++j)
    {
        for (int i = -1; i <= 1; ++i)
        {
            float2 o = float2 (float (i), float (j));
            float2 id = ip + o;
            float h1 = hash21 (id + seed * 7.13);
            float h2 = hash21 (id * 1.7 + 3.1 + seed);
            float2 pt = o + 0.5 + 0.38 * float2 (sin (t * 0.3 + h1 * 6.2831853), cos (t * 0.27 + h2 * 6.2831853)) - fp;
            float d = dot (pt, pt);
            if (d < d1)
            {
                d2 = d1;
                d1 = d;
                bestId = id;
            }
            else if (d < d2)
            {
                d2 = d;
            }
        }
    }

    float edge = sqrt (d2) - sqrt (d1);           // distância aproximada ao chumbo
    float h = hash21 (bestId + seed * 7.13);
    float s = specAt (S, h);                       // cada célula ouve uma banda
    float lead = smoothstep (0.02, 0.07, edge);   // 0 = chumbo escuro
    float glass = 0.15 + 1.1 * s + U[11] * U[20] * 0.4 * h;
    float3 col = palette (h * 0.85 + U[9] * 0.2, pal, hue) * glass * lead;
    col *= 0.85 + 0.3 * vnoise (g * 6.0 + h * 10.0); // textura do vidro
    col *= 1.0 - 0.5 * sqrt (d1);                    // mais luz no centro de cada peça
    return col * 0.8;
}

// ---------------------------------------------------------------------------
//  PASSO 1 — Feedback + cena
// ---------------------------------------------------------------------------
fragment float4 mv_feedback (VSOut in [[stage_in]],
                             texture2d<float> prevTex [[texture (0)]],
                             sampler smp [[sampler (0)]],
                             constant float* U [[buffer (0)]],
                             constant float* S [[buffer (1)]],
                             constant float* W [[buffer (2)]],
                             constant float* P [[buffer (3)]],
                             constant float4* R [[buffer (4)]])
{
    float t = U[0];
    float dt = clamp (U[1], 0.0, 0.1);
    float aspect = U[2] / max (U[3], 1.0);
    float frameScale = max (dt * 60.0, 0.01); // movimento igual a 30, 60 ou 120 fps

    float2 uv = in.uv;
    float2 p = (uv - 0.5) * float2 (aspect, 1.0);

    // --- transformação do frame anterior -----------------------------------
    float zoom = U[16];
    float beat = U[11] * U[20];
    float acc = U[28] * U[20];
    float z = 1.0 - (zoom * 0.012 + (beat * 0.025 + acc * 0.03) * sign (zoom + 0.0001) + U[6] * 0.004 * zoom) * frameScale;
    float ang = (U[17] * 0.014 + U[23] * 0.004 * U[17]) * frameScale;
    float2 q = rot2 (ang) * (p * z);

    float warp = U[18];
    float n1 = vnoise (q * 3.0 + t * 0.15);
    float n2 = vnoise (q * 3.0 + 17.3 - t * 0.13);
    q += (float2 (n1, n2) - 0.5) * warp * (0.004 + U[7] * 0.014) * frameScale;

    float2 prevUV = q / float2 (aspect, 1.0) + 0.5;
    float3 prev = prevTex.sample (smp, prevUV).rgb;

    float keep = pow (max (0.985 * clamp (U[15], 0.0, 1.0), 0.0001), frameScale);
    prev *= keep;
    prev = max (hueRotate (prev, 0.0025 * frameScale * (0.4 + U[9])), float3 (0.0));

    // --- tinta nova da cena -------------------------------------------------
    int scene = int (U[12] + 0.5);
    int pal = int (U[13] + 0.5);
    float hue = U[21];
    float3 add;
    if (scene == 0)      add = sceneTunnel (p, U, S, pal, hue);
    else if (scene == 1) add = sceneNebula (p, U, pal, hue);
    else if (scene == 2) add = sceneLattice (p, aspect, U, S, pal, hue);
    else if (scene == 3) add = sceneOrbit (p, U, S, P, pal, hue);
    else if (scene == 4) add = sceneWave (uv, p, U, W, pal, hue);
    else if (scene == 5) add = sceneTide (p, U, R, pal, hue);
    else                 add = sceneGlass (p, U, S, pal, hue);

    float inject = 0.25 + 0.75 * (1.0 - keep);
    float3 result = prev + add * inject;
    // nunca deixar entrar NaN/infinito no ciclo de feedback
    if (any (isnan (result)) || any (isinf (result)))
        result = float3 (0.0);
    return float4 (min (result, float3 (6.0)), 1.0);
}

// ---------------------------------------------------------------------------
//  PASSO 2 — Pós-processamento para o ecrã
// ---------------------------------------------------------------------------
fragment float4 mv_post (VSOut in [[stage_in]],
                         texture2d<float> src [[texture (0)]],
                         sampler smp [[sampler (0)]],
                         constant float* U [[buffer (0)]])
{
    float aspect = U[2] / max (U[3], 1.0);
    float beat = U[11];
    float2 p = (in.uv - 0.5) * float2 (aspect, 1.0);

    // rotação presa ao compasso da DAW (0 quando a sincronização está desligada)
    p = rot2 (U[29]) * p;

    // simetria / caleidoscópio
    float segs = U[14];
    if (segs > 1.5)
    {
        float r = length (p);
        float a = atan2 (p.y, p.x);
        float seg = 2.0 * M_PI_F / segs;
        a = a - seg * floor (a / seg);
        a = abs (a - seg * 0.5);
        p = r * float2 (cos (a), sin (a));
    }
    float2 uv = p / float2 (aspect, 1.0) + 0.5;

    // glitch: fatias horizontais deslocadas nos beats
    float g = U[19];
    if (g > 0.001)
    {
        float row = floor (uv.y * 36.0);
        float h = hash21 (float2 (row, U[24]));
        float active = step (1.0 - g * 0.6 * (0.3 + beat), h);
        uv.x += (hash21 (float2 (row, U[24] + 7.0)) - 0.5) * 0.12 * g * active * (0.2 + beat);
    }

    // separação RGB (aberração cromática)
    float ca = g * (0.004 + 0.02 * beat);
    float2 dir = uv - 0.5;
    float3 c;
    c.r = src.sample (smp, uv + dir * ca).r;
    c.g = src.sample (smp, uv).g;
    c.b = src.sample (smp, uv - dir * ca).b;

    // tonemap (evita estourar), vinheta e flash
    float exposure = 0.4 + U[22] * 2.2;
    c = 1.0 - exp (-c * exposure);
    float vig = 1.0 - smoothstep (0.35, 1.1, length (in.uv - 0.5) * 1.4);
    c *= mix (0.65, 1.0, vig);
    c += float3 (beat * U[20] * 0.05 * (1.0 - U[30])); // sem flash no Modo seguro

    return float4 (clamp (c, float3 (0.0), float3 (1.0)), 1.0);
}
