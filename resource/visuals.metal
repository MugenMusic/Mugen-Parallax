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
//   28 pulso do acento 29 ângulo de rotação sincronizado 30 modo seguro 31 lente
//   32 intensidade da lente 33 grão 34 contador de frames
//   35 cena de destino 36 fusão de cenas 37 paleta de destino 38 fusão de paletas
//   39 número de pontos do pincel (0 = ninguém a desenhar)
//   40 proporção da imagem (largura/altura) 41 modo de imagem 42 há imagem (0/1)
//   43 peso da cena Imagem (0..1, conta com a fusão de cenas) 44..47 reservados
//  textura 1 (feedback): a imagem arrastada/colada
//  buffer 1: 64 bandas   buffer 2: 256 pontos de onda   buffer 3: 64 picos
//  buffer 4: 8 ondulações (x, y, nascimento, força) para a cena Maré
//  buffer 5 (feedback) / buffer 1 (post): 4 cores da paleta Personalizada (float4)
//  textura 1 (post): "fantasma" da Dupla exposição
//  buffer 6 (feedback): até 64 pontos do pincel (x, y, idade s, pressão; pressão<0 = início de traço)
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

// quadrado (pow(x, 2.0) com x negativo é indefinido na GPU)
float sq (float x)
{
    return x * x;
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

float3 paletteRaw (constant float4* C, float x, int mode, float hue)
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
    if (mode == 3) // Térmico: preto → vermelho → amarelo → branco
    {
        float3 t = float3 (smoothstep (0.0, 0.4, x), smoothstep (0.3, 0.75, x), smoothstep (0.65, 1.0, x));
        return hueRotate (t, hue * 6.2831853);
    }
    // Personalizada: gradiente circular entre as 4 cores escolhidas no editor
    float k = x * 4.0;
    int i0 = int (floor (k)) % 4;
    int i1 = (i0 + 1) % 4;
    float f = smoothstep (0.0, 1.0, fract (k));
    float3 c = mix (C[i0].rgb, C[i1].rgb, float3 (f));
    return max (hueRotate (c, hue * 6.2831853), float3 (0.0)) * 1.25;
}

// Paleta com fusão: durante uma transição de look mistura a paleta antiga
// (U[13]) com a nova (U[37]) segundo U[38].
float3 palette (constant float4* C, constant float* U, float x, int mode, float hue)
{
    float3 a = paletteRaw (C, x, mode, hue);
    float m = U[38];
    if (m <= 0.001)
        return a;
    float3 b = paletteRaw (C, x, int (U[37] + 0.5), hue);
    return mix (a, b, float3 (m));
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
float3 sceneTunnel (float2 p, constant float* U, constant float* S, int pal, float hue, constant float4* C)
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
    float3 col = palette (C, U, ta * 0.8 + t * 0.03 + U[9] * 0.5, pal, hue) * line * (0.5 + 1.4 * s);

    // onda de choque que sai do centro em cada acento forte
    float acc = U[28];
    col += palette (C, U, seed * 0.13, pal, hue) * glowLine (r - (0.08 + (1.0 - acc) * 0.7), 0.012) * acc * 1.5;

    // núcleo que pisca com os beats
    float core = exp (-r * r / (0.0015 + 0.02 * beat));
    col += palette (C, U, t * 0.1 + 0.5, pal, hue) * core * beat * 1.6;
    return col;
}

// 1 — Nébula: nuvens de ruído fractal que respiram com o volume
float3 sceneNebula (float2 p, constant float* U, int pal, float hue, constant float4* C)
{
    float t = U[0];
    float beat = U[11] * U[20];
    float2 q = p * 2.2 + U[27] * float2 (1.37, -0.91); // acento: salta para outra zona da nuvem
    float tt = t * 0.08 + U[25] * 0.15;
    float2 warpv = float2 (fbm (q * 1.7 + tt), fbm (q * 1.7 - tt + 3.1));
    float n = fbm (q + float2 (tt, -tt * 0.7) + 0.6 * warpv);
    float thr = 0.60 - U[4] * 0.32 - beat * 0.08;
    float m = smoothstep (thr, thr + 0.12, n);
    float3 col = palette (C, U, n * 1.3 + U[9] * 0.6 + t * 0.02, pal, hue) * m * (0.15 + 0.8 * U[7] + 0.6 * U[6]);

    // faíscas nos agudos
    float sp = step (0.986 - U[8] * 0.02, hash21 (floor (q * 90.0) + floor (t * 24.0)));
    col += float3 (sp * U[8] * 1.4);
    return col;
}

// 2 — Grelha: matriz de pontos instanciados (cada célula reage a uma banda)
float3 sceneLattice (float2 p, float aspect, constant float* U, constant float* S, int pal, float hue, constant float4* C)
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
    float3 col = palette (C, U, d * 0.7 + h * 0.2 + t * 0.02, pal, hue) * dotv * (0.3 + s);
    col += palette (C, U, 0.5 + t * 0.05, pal, hue) * edge * U[8] * 0.35;
    return col;
}

// 3 — Órbita: barras espetrais em anel + partículas em órbita
float3 sceneOrbit (float2 p, constant float* U, constant float* S, constant float* P, int pal, float hue, constant float4* C)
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
    float3 col = palette (C, U, bi / bars + t * 0.02, pal, hue) * bar * (0.3 + s);

    // marca do pico
    float pr = inner + 0.03 + 0.30 * pk;
    col += palette (C, U, bi / bars + 0.5, pal, hue) * glowLine (r - pr, 0.003) * shape * 0.8;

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
        col += palette (C, U, fi / 10.0 + 0.3, pal, hue) * (0.0006 + 0.002 * bs) / (dd + 0.0004) * 0.1;
    }
    return col;
}

// 4 — Onda: osciloscópio com rastos (o feedback desenha "fitas")
float3 sceneWave (float2 uv, float2 p, constant float* U, constant float* W, int pal, float hue, constant float4* C)
{
    float t = U[0];
    float x01 = clamp (uv.x, 0.0, 1.0);
    float w = waveAt (W, x01);
    float amp = 0.32 * (0.6 + U[5]);
    float thick = 0.003 + 0.01 * U[4];

    float y = w * amp;
    float3 col = palette (C, U, x01 * 0.5 + t * 0.05 + U[9], pal, hue) * glowLine (p.y - y, thick) * 1.2;

    float y2 = -w * amp * 0.6;
    col += palette (C, U, x01 * 0.5 + 0.5, pal, hue) * glowLine (p.y - y2, thick * 0.7) * U[8] * 0.8;

    // acento: cópias paralelas da onda (1 a 3)
    float copies = fmod (U[27], 3.0);
    for (int i = 1; i <= 2; ++i)
    {
        if (float (i) > copies)
            break;
        float off = 0.18 * float (i);
        float k = 0.5 / float (i);
        col += palette (C, U, x01 * 0.5 + 0.2 * float (i), pal, hue) *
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

float3 sceneTide (float2 p, constant float* U, constant float4* R, int pal, float hue, constant float4* C)
{
    const float e = 0.002;
    float h = tideHeight (p, U, R);
    float hx = tideHeight (p + float2 (e, 0.0), U, R);
    float hy = tideHeight (p + float2 (0.0, e), U, R);
    float3 n = normalize (float3 (-(hx - h) / e, -(hy - h) / e, 1.0));

    float3 L = normalize (float3 (0.4, 0.5, 0.8));
    float spec = pow (max (dot (reflect (-L, n), float3 (0.0, 0.0, 1.0)), 0.0), 60.0);
    float slope = 1.0 - n.z;

    float3 deep = palette (C, U, 0.55 + h * 4.0 + U[9] * 0.3, pal, hue) * (0.04 + 0.2 * U[4]);
    float3 crest = palette (C, U, 0.9 + slope * 2.0, pal, hue) * spec * (0.6 + 1.5 * U[8]);
    float caustic = pow (abs (sin ((p.x + h * 8.0) * 40.0) * sin ((p.y - h * 8.0) * 40.0)), 8.0);
    float3 col = deep + crest + palette (C, U, 0.3, pal, hue) * caustic * U[7] * 0.25 + slope * 0.6 * palette (C, U, 0.7, pal, hue);
    return col * 0.8;
}

// 6 — Vitral: vidro colorido em células; cada célula acende com a sua frequência
float3 sceneGlass (float2 p, constant float* U, constant float* S, int pal, float hue, constant float4* C)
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
    float3 col = palette (C, U, h * 0.85 + U[9] * 0.2, pal, hue) * glass * lead;
    col *= 0.85 + 0.3 * vnoise (g * 6.0 + h * 10.0); // textura do vidro
    col *= 1.0 - 0.5 * sqrt (d1);                    // mais luz no centro de cada peça
    return col * 0.8;
}

// Distância de um ponto a um segmento (pincel)
float segDist (float2 p, float2 a, float2 b)
{
    float2 pa = p - a;
    float2 ba = b - a;
    float h = clamp (dot (pa, ba) / max (dot (ba, ba), 1.0e-6), 0.0, 1.0);
    return length (pa - ba * h);
}

// Diferença de ângulos em -pi..pi
float angleDiff (float a, float b)
{
    float d = a - b;
    return d - 6.2831853 * floor ((d + M_PI_F) / 6.2831853);
}

// 7 — Raiz: raízes que crescem do centro; cada raiz ouve uma zona do espetro,
//     os graves engrossam-nas, cada beat manda "seiva" de luz para as pontas
//     e cada acento faz crescer um sistema de raízes novo.
float3 sceneRoots (float2 p, constant float* U, constant float* S, int pal, float hue, constant float4* C)
{
    float t = U[0];
    float seed = U[27];
    float bass = U[6];
    float beat = U[11] * U[20];
    float r = length (p);
    float a = atan2 (p.y, p.x);
    float3 col = float3 (0.0);
    const int N = 7;

    for (int i = 0; i < N; ++i)
    {
        float fi = float (i);
        float base = fi / float (N) * 6.2831853 + seed * 1.7 + hash21 (float2 (fi, seed)) * 0.6;
        float e = specAt (S, (fi + 0.5) / float (N));
        float len = 0.12 + 0.55 * clamp (e * 1.2 + bass * 0.3, 0.0, 1.0);
        // a raiz serpenteia: o ângulo muda com a distância ao centro
        float ang = base + (vnoise (float2 (r * 4.0 + fi * 7.1, seed + fi)) - 0.5) * 2.4 * r
                         + sin (r * 9.0 + fi + t * 0.2) * 0.06;
        float d = abs (angleDiff (a, ang)) * r;
        float w = mix (0.012, 0.002, clamp (r / len, 0.0, 1.0)) * (1.0 + bass * 0.6);
        float fade = 1.0 - smoothstep (len * 0.8, len, r);
        float line = exp (-(d / w) * (d / w)) * fade;
        float pr = (1.0 - beat) * len;                       // seiva a correr para fora
        float sap = exp (-(r - pr) * (r - pr) * 900.0) * beat;
        col += palette (C, U, r * 1.5 + fi * 0.07 + t * 0.01, pal, hue) * line * (0.35 + e + sap * 2.5);

        // 3 ramos por raiz, a abrir para os lados
        for (int j = 0; j < 3; ++j)
        {
            float fj = float (j);
            float r0 = len * (0.25 + 0.22 * fj);
            if (r < r0)
                continue;
            float hj = hash21 (float2 (fi * 3.0 + fj, seed + 2.0));
            float side = (fmod (fj + fi, 2.0) < 1.0) ? 1.0 : -1.0;
            float off = side * (r - r0) * (1.5 + hj) / (r + 0.05);
            float blen = r0 + len * 0.35 * (e + 0.3);
            float d2 = abs (angleDiff (a, ang + off)) * r;
            float w2 = w * 0.6;
            float l2 = exp (-(d2 / w2) * (d2 / w2)) * (1.0 - smoothstep (blen * 0.8, blen, r));
            col += palette (C, U, r * 1.5 + fi * 0.07 + 0.2, pal, hue) * l2 * (0.25 + e);
        }
    }
    // semente no centro
    col += palette (C, U, 0.1 + t * 0.02, pal, hue) * exp (-r * r * 900.0) * (0.6 + beat);
    return col * 0.9;
}

// 8 — Pólen: milhares de grãos levados por um vento invisível; os médios
//     juntam-nos em nuvens, os agudos fazem-nos cintilar, os beats sopram-nos.
float3 scenePollen (float2 p, constant float* U, constant float* S, int pal, float hue, constant float4* C)
{
    float t = U[0];
    float mid = U[7];
    float high = U[8];
    float beat = U[11] * U[20];
    float3 col = float3 (0.0);

    // 3 nuvens que derivam devagar
    float2 att[3];
    for (int k = 0; k < 3; ++k)
    {
        float fk = float (k);
        att[k] = float2 (sin (t * 0.11 + fk * 2.1 + U[27]), cos (t * 0.09 + fk * 1.7)) * float2 (0.55, 0.32);
    }

    for (int layer = 0; layer < 2; ++layer)
    {
        float fl = float (layer);
        float scale = 9.0 + fl * 7.0;
        float2 wind = float2 (t * (0.04 + 0.03 * fl) + U[25] * 0.05, sin (t * 0.1 + fl) * 0.05);
        float2 q = (p + wind) * scale;
        float2 cell = floor (q);
        for (int j = -1; j <= 1; ++j)
        {
            for (int i = -1; i <= 1; ++i)
            {
                float2 id = cell + float2 (float (i), float (j));
                float h = hash21 (id + fl * 17.0);
                float h2 = hash21 (id * 1.3 + 5.0 + fl);
                float2 pos = id + 0.5 + 0.35 * float2 (sin (t * (0.3 + h) + h * 6.28), cos (t * (0.27 + h2) + h2 * 6.28));
                // puxar para a nuvem mais próxima (limitado a meia célula)
                float2 world = pos / scale - wind;
                float2 best = att[0];
                for (int k = 1; k < 3; ++k)
                    if (length (att[k] - world) < length (best - world))
                        best = att[k];
                float2 toward = best - world;
                pos += normalize (toward + 1.0e-5) * min (length (toward) * scale, 0.45) * mid;
                // sopro radial nos beats
                pos += normalize (world + 1.0e-5) * beat * 0.35;

                float d = length (q - pos);
                float e = specAt (S, h);
                float size = 0.05 + 0.08 * h + 0.12 * e;
                float sparkle = 1.0 + high * 3.0 * step (0.85, hash21 (id + floor (t * 12.0)));
                col += palette (C, U, h * 0.6 + fl * 0.3 + t * 0.01, pal, hue) *
                       exp (-d * d / (size * size)) * (0.25 + e) * sparkle;
            }
        }
    }
    return col * 0.7;
}

// 9 — Tinta: um pincel invisível pinta traços ao ritmo; os graves alargam o
//     traço, os beats salpicam tinta. Com Feedback alto a tinta fica no papel.
float2 inkBrush (float tau, float seed, float aspect)
{
    return float2 (sin (tau * 0.37 + seed) * cos (tau * 0.13 + seed * 0.5) * 0.42 * aspect,
                   sin (tau * 0.29 + seed * 2.0) * 0.36);
}

float3 sceneInk (float2 p, float aspect, constant float* U, int pal, float hue, constant float4* C)
{
    float t = U[0];
    float dt = max (U[1], 0.001);
    float seed = U[27] * 1.3;
    float beat = U[11] * U[20];
    float tau = t * 0.6 + U[25] * 0.8;               // anda mais depressa com graves
    float dtau = dt * (0.6 + U[6] * 1.6);
    float2 a = inkBrush (tau - dtau * 1.5, seed, aspect);
    float2 b = inkBrush (tau, seed, aspect);
    float d = segDist (p, a, b);
    float w = (0.004 + 0.02 * U[6] + 0.01 * beat) * (0.7 + 0.6 * vnoise (p * 40.0 + t));
    float ink = smoothstep (w, w * 0.4, d);
    float3 col = palette (C, U, tau * 0.05 + U[9] * 0.3, pal, hue) * ink * 1.2;

    // salpicos nos beats
    if (beat > 0.35)
    {
        for (int k = 0; k < 6; ++k)
        {
            float fk = float (k);
            float2 o = float2 (hash21 (float2 (fk, U[24])), hash21 (float2 (fk + 9.0, U[24]))) - 0.5;
            float2 c = b + o * 0.28;
            float rr = 0.003 + 0.012 * hash21 (float2 (fk, U[24] + 3.0));
            col += palette (C, U, tau * 0.05 + 0.3, pal, hue) * smoothstep (rr, rr * 0.5, length (p - c)) * beat;
        }
    }
    return col;
}

// Traços desenhados com o rato / caneta (em qualquer cena)
float3 userInk (float2 p, float aspect, constant float* U, constant float4* K, constant float4* C, int pal, float hue)
{
    int n = int (U[39] + 0.5);
    float3 col = float3 (0.0);
    for (int i = 0; i < 64; ++i)
    {
        if (i >= n)
            break;
        float4 k1 = K[i];
        if (k1.z > 0.35)
            continue; // ponto antigo: já está pintado no feedback
        float pr = abs (k1.w);
        float2 b = (k1.xy - 0.5) * float2 (aspect, 1.0);
        float2 a = b;
        if (i > 0 && k1.w > 0.0) // continuação do traço: ligar ao ponto anterior
            a = (K[i - 1].xy - 0.5) * float2 (aspect, 1.0);
        float w = (0.003 + 0.014 * pr) * (1.0 + U[6] * 0.8 + U[11] * 0.3);
        w *= 0.75 + 0.5 * vnoise (p * 60.0 + float (i));
        float m = smoothstep (w, w * 0.3, segDist (p, a, b));
        col = max (col, palette (C, U, k1.x * 0.5 + U[0] * 0.02, pal, hue) * m * 1.4);
    }
    return col;
}


// ===========================================================================
//  GEOMETRIA SAGRADA (0.0.6)
// ===========================================================================

// 10 — Flor da Vida: círculos de raio R com centros à distância R numa rede
//      hexagonal. Cresce por gerações (semente 7 → flor 19 → fruto 37) a cada
//      acento; cada círculo ouve uma banda; os beats mandam uma onda de luz do
//      centro para fora, círculo a círculo.
float3 sceneFlower (float2 p, constant float* U, constant float* S, int pal, float hue, constant float4* C)
{
    float t = U[0];
    float seed = U[27];
    float bass = U[6];
    float beat = U[11] * U[20];
    int G = 1 + int (fmod (seed, 3.0));               // 1, 2 ou 3 anéis de gerações
    float R = (0.34 / (float (G) + 1.2)) * (1.0 + 0.06 * bass);
    float rot = t * 0.02 + seed * 0.5235988;            // cada acento roda 30°
    float2 q = rot2 (rot) * p;
    float w = 0.0022 + 0.003 * U[4];
    float3 col = float3 (0.0);
    float waveR = (1.0 - beat) * (float (G) + 1.0) * R * 1.1;

    for (int a = -3; a <= 3; ++a)
    {
        for (int b = -3; b <= 3; ++b)
        {
            int c3 = -a - b;
            int k = max (abs (a), max (abs (b), abs (c3)));  // distância hexagonal ao centro
            if (k > G)
                continue;
            float2 c = R * (float2 (1.0, 0.0) * float (a) + float2 (0.5, 0.8660254) * float (b));
            float d = abs (length (q - c) - R);
            float h = hash21 (float2 (float (a), float (b)) + 3.7);
            float e = specAt (S, h * 0.85 + 0.05);
            float ring = exp (-(d / w) * (d / w));
            float wave = exp (-sq (length (c) - waveR) / (R * R * 0.08)) * beat;
            col += palette (C, U, float (k) * 0.18 + h * 0.15 + t * 0.01, pal, hue) * ring * (0.35 + 1.2 * e + 1.5 * wave);
        }
    }
    // anel duplo que envolve a flor
    float outer = (float (G) + 1.0) * R;
    float rq = length (q);
    col += palette (C, U, 0.8, pal, hue) * (exp (-sq ((rq - outer) / w)) + exp (-sq ((rq - outer * 1.05) / w))) * (0.5 + U[4]);
    // centro (bindu)
    col += palette (C, U, 0.1, pal, hue) * exp (-rq * rq / (0.0004 + 0.002 * beat)) * (0.5 + beat);
    return col * 0.85;
}

// 11 — Sólidos platónicos encaixados (icosaedro ⊃ cubo ⊃ estrela-tetraedro),
//      em 3D com perspetiva. Os graves aumentam-nos, os médios aceleram a
//      rotação, os agudos acendem os vértices, os acentos separam-nos.
constant float3 kIcoV[12] = { float3 (0.000000, -0.525731, -0.850651), float3 (-0.525731, -0.850651, 0.000000), float3 (-0.850651, 0.000000, -0.525731), float3 (0.000000, -0.525731, 0.850651), float3 (-0.525731, 0.850651, 0.000000), float3 (0.850651, 0.000000, -0.525731), float3 (0.000000, 0.525731, -0.850651), float3 (0.525731, -0.850651, 0.000000), float3 (-0.850651, 0.000000, 0.525731), float3 (0.000000, 0.525731, 0.850651), float3 (0.525731, 0.850651, 0.000000), float3 (0.850651, 0.000000, 0.525731) };
constant int2 kIcoE[30] = { int2 (0, 1), int2 (0, 2), int2 (0, 5), int2 (0, 6), int2 (0, 7), int2 (1, 2), int2 (1, 3), int2 (1, 7), int2 (1, 8), int2 (2, 4), int2 (2, 6), int2 (2, 8), int2 (3, 7), int2 (3, 8), int2 (3, 9), int2 (3, 11), int2 (4, 6), int2 (4, 8), int2 (4, 9), int2 (4, 10), int2 (5, 6), int2 (5, 7), int2 (5, 10), int2 (5, 11), int2 (6, 10), int2 (7, 11), int2 (8, 9), int2 (9, 10), int2 (9, 11), int2 (10, 11) };
constant float3 kCubeV[8] = { float3 (-0.577350, -0.577350, -0.577350), float3 (-0.577350, -0.577350, 0.577350), float3 (-0.577350, 0.577350, -0.577350), float3 (-0.577350, 0.577350, 0.577350), float3 (0.577350, -0.577350, -0.577350), float3 (0.577350, -0.577350, 0.577350), float3 (0.577350, 0.577350, -0.577350), float3 (0.577350, 0.577350, 0.577350) };
constant int2 kCubeE[12] = { int2 (0, 1), int2 (0, 2), int2 (0, 4), int2 (1, 3), int2 (1, 5), int2 (2, 3), int2 (2, 6), int2 (3, 7), int2 (4, 5), int2 (4, 6), int2 (5, 7), int2 (6, 7) };
constant float3 kStarV[8] = { float3 (0.577350, 0.577350, 0.577350), float3 (0.577350, -0.577350, -0.577350), float3 (-0.577350, 0.577350, -0.577350), float3 (-0.577350, -0.577350, 0.577350), float3 (-0.577350, -0.577350, -0.577350), float3 (-0.577350, 0.577350, 0.577350), float3 (0.577350, -0.577350, 0.577350), float3 (0.577350, 0.577350, -0.577350) };
constant int2 kStarE[12] = { int2 (0, 1), int2 (0, 2), int2 (0, 3), int2 (1, 2), int2 (1, 3), int2 (2, 3), int2 (4, 5), int2 (4, 6), int2 (4, 7), int2 (5, 6), int2 (5, 7), int2 (6, 7) };

float3 rotate3 (float3 v, float yaw, float pitch, float roll)
{
    float cy = cos (yaw), sy = sin (yaw);
    float cp = cos (pitch), sp = sin (pitch);
    float cr = cos (roll), sr = sin (roll);
    v = float3 (cy * v.x + sy * v.z, v.y, -sy * v.x + cy * v.z);
    v = float3 (v.x, cp * v.y - sp * v.z, sp * v.y + cp * v.z);
    v = float3 (cr * v.x - sr * v.y, sr * v.x + cr * v.y, v.z);
    return v;
}

float2 project3 (float3 v, thread float& depth)
{
    float z = v.z + 3.2;
    depth = z;
    return v.xy * (2.4 / z);
}

float3 scenePlatonic (float2 p, constant float* U, constant float* S, int pal, float hue, constant float4* C)
{
    float t = U[0];
    float seed = U[27];
    float bass = U[6];
    float acc = U[28];
    float spin = t * (0.15 + 0.1 * U[7]) + U[25] * 0.15 + seed * 0.7;
    float3 col = float3 (0.0);
    float w = 0.0025 + 0.002 * U[4];

    for (int s = 0; s < 3; ++s)
    {
        float fs = float (s);
        float size = (s == 0 ? 0.62 : (s == 1 ? 0.42 : 0.30)) * (1.0 + 0.12 * bass) * (1.0 + acc * 0.35 * (1.0 + fs));
        float dir = (s == 1) ? -1.0 : 1.0;
        float yaw = spin * dir * (1.0 + 0.3 * fs);
        float pitch = spin * 0.7 + fs * 0.6;
        float roll = spin * 0.2 * dir;
        float e = specAt (S, 0.15 + 0.3 * fs);
        float3 tint = palette (C, U, 0.2 + fs * 0.3 + t * 0.01, pal, hue);
        int ne = (s == 0) ? 30 : 12;
        for (int i = 0; i < 30; ++i)
        {
            if (i >= ne)
                break;
            int2 ed = (s == 0) ? kIcoE[i] : ((s == 1) ? kCubeE[min (i, 11)] : kStarE[min (i, 11)]);
            float3 va = (s == 0) ? kIcoV[ed.x] : ((s == 1) ? kCubeV[ed.x] : kStarV[ed.x]);
            float3 vb = (s == 0) ? kIcoV[ed.y] : ((s == 1) ? kCubeV[ed.y] : kStarV[ed.y]);
            float za, zb;
            float2 a = project3 (rotate3 (va * size, yaw, pitch, roll), za);
            float2 b = project3 (rotate3 (vb * size, yaw, pitch, roll), zb);
            float d = segDist (p, a, b);
            float depthFade = clamp (1.6 - 0.25 * (za + zb), 0.25, 1.0);
            col += tint * exp (-(d / w) * (d / w)) * (0.4 + 1.2 * e) * depthFade;
            // vértices acendem com os agudos
            col += float3 (1.0) * exp (-dot (p - a, p - a) / (0.00004 + 0.0002 * U[8])) * U[8] * 0.6;
        }
    }
    return col * 0.8;
}

// 12 — Yantra: 9 triângulos entrelaçados (4 para cima, 5 para baixo), dois
//      anéis de pétalas de lótus e quadrados exteriores. Cada triângulo ouve
//      uma banda; o ponto central (bindu) acende com o kick; os acentos mudam
//      o número de pétalas.
float triOutline (float2 p, float2 c, float hw, float h, float up)
{
    float2 apex = c + float2 (0.0, up * h * 0.6667);
    float2 b1 = c + float2 (-hw, -up * h * 0.3333);
    float2 b2 = c + float2 (hw, -up * h * 0.3333);
    return min (segDist (p, apex, b1), min (segDist (p, b1, b2), segDist (p, b2, apex)));
}

float3 sceneYantra (float2 p, constant float* U, constant float* S, int pal, float hue, constant float4* C)
{
    float t = U[0];
    float seed = U[27];
    float beat = U[11] * U[20];
    float w = 0.0022 + 0.0025 * U[4];
    float3 col = float3 (0.0);
    float2 q = float2 (p.x, -p.y); // y para cima

    // triângulos
    for (int i = 0; i < 9; ++i)
    {
        float fi = float (i);
        float up = (i < 4) ? 1.0 : -1.0;
        float j = (i < 4) ? fi : fi - 4.0;
        float e = specAt (S, (fi + 0.5) / 9.0);
        float size = (0.10 + 0.045 * j + 0.02 * hash21 (float2 (fi, seed))) * (1.0 + 0.15 * e);
        float oy = up * (0.012 * j - 0.02) + (hash21 (float2 (fi + 5.0, seed)) - 0.5) * 0.02;
        float d = triOutline (q, float2 (0.0, oy), size * 1.0, size * 1.7320508, up);
        col += palette (C, U, 0.15 + fi * 0.08, pal, hue) * exp (-(d / w) * (d / w)) * (0.4 + 1.3 * e);
    }

    // anéis de pétalas (a rodar devagar em sentidos opostos)
    float r = length (q);
    float a = atan2 (q.y, q.x);
    float n1 = 8.0 + 4.0 * fmod (seed, 2.0);
    float n2 = n1 * 2.0;
    float open = 0.6 + 0.4 * U[7];
    float r1 = 0.30 + 0.035 * open * pow (abs (cos ((a + t * 0.05) * n1 * 0.5)), 0.6);
    float r2 = 0.37 + 0.03 * open * pow (abs (cos ((a - t * 0.04) * n2 * 0.5)), 0.6);
    col += palette (C, U, 0.55, pal, hue) * exp (-sq ((r - r1) / w)) * (0.5 + U[7]);
    col += palette (C, U, 0.65, pal, hue) * exp (-sq ((r - r2) / w)) * (0.4 + U[7]);
    col += palette (C, U, 0.75, pal, hue) * (exp (-sq ((r - 0.295) / w)) + exp (-sq ((r - 0.41) / w))) * 0.5;

    // quadrados exteriores (portas)
    float sqd = max (abs (q.x), abs (q.y));
    float gate = step (0.045, min (abs (q.x), abs (q.y)));          // abertura no meio de cada lado
    col += palette (C, U, 0.9, pal, hue) * (exp (-sq ((sqd - 0.45) / w)) + exp (-sq ((sqd - 0.47) / w)) * gate) * (0.35 + U[6] * 0.6);

    // bindu
    col += palette (C, U, 0.05, pal, hue) * exp (-r * r / (0.00008 + 0.0015 * beat)) * (0.8 + 1.5 * beat);
    return col * 0.85;
}

// 13 — Áurea: filotaxia (como as sementes de um girassol, ângulo de ouro
//      137,5°) com uma espiral áurea por cima. Cada semente ouve uma banda
//      conforme a distância ao centro; os beats empurram uma onda para fora.
float3 sceneGolden (float2 p, constant float* U, constant float* S, int pal, float hue, constant float4* C)
{
    float t = U[0];
    float beat = U[11] * U[20];
    const float golden = 2.39996323;                    // 137,5° em radianos
    float c = 0.018 * (1.0 + 0.05 * U[6]);
    float rot = t * 0.03 + U[27] * 0.618;
    float2 q = rot2 (rot) * p;
    float r = length (q);
    float th = atan2 (q.y, q.x);
    float u = (r / c) * (r / c);                        // índice contínuo da semente
    int n0 = int (u);
    int K = min (int (2.0 * sqrt (u)) + 3, 40);
    float best = 1.0e9;
    float bestN = 0.0;
    for (int k = -40; k <= 40; ++k)
    {
        if (k < -K || k > K)
            continue;
        int n = n0 + k;
        if (n < 1 || n > 900)
            continue;
        float fn = float (n);
        float rn = c * sqrt (fn);
        float an = fn * golden;
        float2 sp = rn * float2 (cos (an), sin (an));
        float d = length (q - sp);
        if (d < best)
        {
            best = d;
            bestN = fn;
        }
    }
    float rn = c * sqrt (max (bestN, 1.0));
    float e = specAt (S, clamp (rn / 0.55, 0.0, 1.0));
    float wave = exp (-sq (rn - (1.0 - beat) * 0.55) * 300.0) * beat;
    float rad = c * (0.28 + 0.25 * e + 0.2 * wave) * (rn < 0.55 ? 1.0 : 0.0);
    float3 col = palette (C, U, bestN / 900.0 * 2.0 + t * 0.01, pal, hue) * smoothstep (rad, rad * 0.6, best) * (0.5 + e + wave);

    // espiral áurea: r = a·e^(bθ), b = ln(φ)/(π/2)
    const float b = 0.30634896;
    float lr = log (max (r, 1.0e-4));
    float phase = (lr / b - th) / 6.2831853;
    float sd = abs (fract (phase + t * 0.02) - 0.5) * 6.2831853 * b * r; // distância aproximada
    col += palette (C, U, 0.9, pal, hue) * exp (-sq (sd / (0.003 + 0.002 * U[4]))) * smoothstep (0.6, 0.2, r) * (0.3 + U[7]);
    return col * 0.85;
}

// 14 — Imagem: a imagem arrastada/colada, com 5 tratamentos ao som.
//      As cores aparecem fiéis ao ficheiro com o Brilho por defeito.
float2 coverUV (float2 uv, float screenAspect, float imgAspect)
{
    float2 s = (screenAspect > imgAspect) ? float2 (1.0, imgAspect / screenAspect) : float2 (screenAspect / imgAspect, 1.0);
    return 0.5 + (uv - 0.5) * s;
}

float3 imgAt (texture2d<float> img, sampler smp, float2 uv)
{
    return img.sample (smp, clamp (uv, float2 (0.0), float2 (1.0))).rgb;
}

float3 sceneImage (float2 uv, float2 p, float aspect, constant float* U, constant float* S,
                   texture2d<float> img, sampler smp, int pal, float hue, constant float4* C)
{
    float t = U[0];
    float bass = U[6];
    float mid = U[7];
    float high = U[8];
    float beat = U[11] * U[20];

    if (U[42] < 0.5)
    {
        // sem imagem: um brilho suave à espera
        float r = length (p);
        return palette (C, U, 0.5 + t * 0.02, pal, hue) * 0.04 * (1.0 + sin (r * 20.0 - t * 2.0) * 0.5);
    }

    int mode = int (U[41] + 0.5);
    float2 ui = coverUV (uv, aspect, max (U[40], 0.01));
    float3 c;

    if (mode == 0) // Respirar
    {
        float2 d = (float2 (vnoise (ui * 3.0 + t * 0.2), vnoise (ui * 3.0 + 7.1 - t * 0.2)) - 0.5) * (0.006 + 0.03 * bass);
        float2 uz = 0.5 + (ui - 0.5) * (1.0 - 0.035 * beat) + d;
        float ca = 0.004 * beat + 0.002 * high;
        c = float3 (imgAt (img, smp, uz + float2 (ca, 0.0)).r, imgAt (img, smp, uz).g, imgAt (img, smp, uz - float2 (ca, 0.0)).b);
    }
    else if (mode == 1) // Mosaico hexagonal
    {
        float cell = mix (0.07, 0.02, clamp (mid * 1.2, 0.0, 1.0));
        float2 hp = p / cell;
        const float2 rr = float2 (1.0, 1.7320508);
        float2 h = rr * 0.5;
        float2 ga = hp - rr * floor (hp / rr) - h;
        float2 hb = hp - h;
        float2 gb = hb - rr * floor (hb / rr) - h;
        float2 gv = (dot (ga, ga) < dot (gb, gb)) ? ga : gb;
        float2 cid = hp - gv;
        float e = specAt (S, hash21 (cid));
        float hexd = max (abs (gv.x) * 0.8660254 + abs (gv.y) * 0.5, abs (gv.y));
        float inner = 0.43 * (0.82 + 0.18 * e + 0.12 * beat);
        float2 cuv = coverUV (cid * cell / float2 (aspect, 1.0) + 0.5, aspect, max (U[40], 0.01));
        float3 ic = imgAt (img, smp, cuv);
        float m = smoothstep (inner, inner - 0.03, hexd);
        c = ic * m + palette (C, U, hash21 (cid) * 0.5, pal, hue) * (1.0 - m) * 0.12 * (0.5 + e);
    }
    else if (mode == 2) // Relevo
    {
        const float3 L3 = float3 (0.2126, 0.7152, 0.0722);
        float e = 0.0015;
        float l0 = dot (imgAt (img, smp, ui), L3);
        float lx = dot (imgAt (img, smp, ui + float2 (e, 0.0)), L3);
        float ly = dot (imgAt (img, smp, ui + float2 (0.0, e)), L3);
        float k = 4.0 + 18.0 * bass;
        float3 n = normalize (float3 (-(lx - l0) * k / e * 0.01, -(ly - l0) * k / e * 0.01, 1.0));
        float3 L = normalize (float3 (cos (t * 0.5), sin (t * 0.5), 0.8));
        float diff = max (dot (n, L), 0.0);
        float spec = pow (max (dot (reflect (-L, n), float3 (0.0, 0.0, 1.0)), 0.0), 30.0) * (0.4 + high * 2.0);
        c = imgAt (img, smp, ui) * (0.35 + 0.85 * diff) + palette (C, U, 0.8, pal, hue) * spec * 0.6;
    }
    else if (mode == 3) // Pontilhismo
    {
        float ang = 0.4 + U[24] * 0.2618;   // cada beat roda a grelha 15°
        float cell = 0.010 + 0.012 * (1.0 - mid);
        float2 q = rot2 (ang) * p / cell;
        float2 id = floor (q);
        float2 f = fract (q) - 0.5;
        float2 cp = rot2 (-ang) * ((id + 0.5) * cell);
        float2 cuv = coverUV (cp / float2 (aspect, 1.0) + 0.5, aspect, max (U[40], 0.01));
        float3 ic = imgAt (img, smp, cuv);
        float lum = dot (ic, float3 (0.2126, 0.7152, 0.0722));
        float e = specAt (S, hash21 (id));
        float rad = 0.55 * sqrt (lum) * (0.85 + 0.3 * e);
        c = ic * smoothstep (rad, rad - 0.08, length (f)) * 1.25;
    }
    else // Líquido
    {
        float2 u = ui;
        for (int i = 0; i < 3; ++i)
            u += (float2 (vnoise (u * 4.0 + t * 0.3), vnoise (u * 4.0 + 5.2 - t * 0.3)) - 0.5) * 0.03 * (0.3 + mid * 1.5);
        float row = floor (ui.y * 24.0);
        u.x += (hash21 (float2 (row, U[27])) - 0.5) * 0.08 * U[28];
        c = imgAt (img, smp, u);
    }

    // inverso do tonemap do passo 2 (exposição de referência = Brilho por defeito)
    float3 lin = -log (float3 (1.0) - clamp (c, float3 (0.0), float3 (0.98))) / 1.72;

    // compensar o feedback para a imagem estabilizar nas cores originais
    float frameScale = max (clamp (U[1], 0.0, 0.1) * 60.0, 0.01);
    float keep = pow (max (0.985 * clamp (U[15], 0.0, 1.0), 0.0001), frameScale);
    float inject = 0.25 + 0.75 * (1.0 - keep);
    return lin * (1.0 - keep) / inject;
}

// Escolhe a cena pelo número
float3 sceneColor (int scene, float2 uv, float2 p, float aspect,
                   constant float* U, constant float* S, constant float* W, constant float* P,
                   constant float4* R, constant float4* C, int pal, float hue,
                   texture2d<float> img, sampler smp)
{
    if (scene == 0) return sceneTunnel (p, U, S, pal, hue, C);
    if (scene == 1) return sceneNebula (p, U, pal, hue, C);
    if (scene == 2) return sceneLattice (p, aspect, U, S, pal, hue, C);
    if (scene == 3) return sceneOrbit (p, U, S, P, pal, hue, C);
    if (scene == 4) return sceneWave (uv, p, U, W, pal, hue, C);
    if (scene == 5) return sceneTide (p, U, R, pal, hue, C);
    if (scene == 6) return sceneGlass (p, U, S, pal, hue, C);
    if (scene == 7) return sceneRoots (p, U, S, pal, hue, C);
    if (scene == 8) return scenePollen (p, U, S, pal, hue, C);
    if (scene == 9) return sceneInk (p, aspect, U, pal, hue, C);
    if (scene == 10) return sceneFlower (p, U, S, pal, hue, C);
    if (scene == 11) return scenePlatonic (p, U, S, pal, hue, C);
    if (scene == 12) return sceneYantra (p, U, S, pal, hue, C);
    if (scene == 13) return sceneGolden (p, U, S, pal, hue, C);
    return sceneImage (uv, p, aspect, U, S, img, smp, pal, hue, C);
}

// ---------------------------------------------------------------------------
//  PASSO 1 — Feedback + cena
// ---------------------------------------------------------------------------
fragment float4 mv_feedback (VSOut in [[stage_in]],
                             texture2d<float> prevTex [[texture (0)]],
                             texture2d<float> imgTex [[texture (1)]],
                             sampler smp [[sampler (0)]],
                             constant float* U [[buffer (0)]],
                             constant float* S [[buffer (1)]],
                             constant float* W [[buffer (2)]],
                             constant float* P [[buffer (3)]],
                             constant float4* R [[buffer (4)]],
                             constant float4* C [[buffer (5)]],
                             constant float4* K [[buffer (6)]])
{
    float t = U[0];
    float dt = clamp (U[1], 0.0, 0.1);
    float aspect = U[2] / max (U[3], 1.0);
    float frameScale = max (dt * 60.0, 0.01); // movimento igual a 30, 60 ou 120 fps

    float2 uv = in.uv;
    float2 p = (uv - 0.5) * float2 (aspect, 1.0);

    // --- transformação do frame anterior -----------------------------------
    // Na cena Imagem o movimento do feedback é muito mais suave, para a
    // fotografia não "escorrer" (U[43] = quanto da cena Imagem está visível)
    float calm = 1.0 - 0.9 * clamp (U[43], 0.0, 1.0);
    float zoom = U[16] * calm;
    float beat = U[11] * U[20];
    float acc = U[28] * U[20] * calm;
    float z = 1.0 - (zoom * 0.012 + (beat * 0.025 * calm + acc * 0.03) * sign (zoom + 0.0001) + U[6] * 0.004 * zoom) * frameScale;
    float ang = (U[17] * 0.014 + U[23] * 0.004 * U[17]) * frameScale * calm;
    float2 q = rot2 (ang) * (p * z);

    float warp = U[18] * calm;
    float n1 = vnoise (q * 3.0 + t * 0.15);
    float n2 = vnoise (q * 3.0 + 17.3 - t * 0.13);
    q += (float2 (n1, n2) - 0.5) * warp * (0.004 + U[7] * 0.014) * frameScale;

    float2 prevUV = q / float2 (aspect, 1.0) + 0.5;
    float3 prev = prevTex.sample (smp, prevUV).rgb;

    float keep = pow (max (0.985 * clamp (U[15], 0.0, 1.0), 0.0001), frameScale);
    prev *= keep;
    prev = max (hueRotate (prev, 0.0025 * frameScale * (0.4 + U[9]) * calm), float3 (0.0));

    // --- tinta nova da cena -------------------------------------------------
    int scene = int (U[12] + 0.5);
    int pal = int (U[13] + 0.5);
    float hue = U[21];
    float3 add = sceneColor (scene, uv, p, aspect, U, S, W, P, R, C, pal, hue, imgTex, smp);
    // transição de look: as duas cenas desenham ao mesmo tempo e misturam-se
    float sceneMix = U[36];
    if (sceneMix > 0.001)
    {
        float3 addB = sceneColor (int (U[35] + 0.5), uv, p, aspect, U, S, W, P, R, C, pal, hue, imgTex, smp);
        add = mix (add, addB, float3 (sceneMix));
    }

    float inject = 0.25 + 0.75 * (1.0 - keep);
    float3 result = prev + add * inject;

    // pincel: os traços desenhados ficam por cima, com força total
    if (U[39] > 0.5)
        result = max (result, userInk (p, aspect, U, K, C, pal, hue));
    // nunca deixar entrar NaN/infinito no ciclo de feedback
    if (any (isnan (result)) || any (isinf (result)))
        result = float3 (0.0);
    return float4 (min (result, float3 (6.0)), 1.0);
}

// ---------------------------------------------------------------------------
//  LENTES FOTOGRÁFICAS (passo 2)
//    1 Película      halation (brilho avermelhado à volta das luzes), tremor do
//                    projetor, pretos levantados e cor de filme
//    2 Fuga de luz   manchas de luz quente a entrar pelos cantos; os beats
//                    acendem-nas e os acentos fazem uma "queima" que atravessa
//    3 Bokeh         desfoque com discos nas luzes fortes; a focagem "respira"
//    4 Dupla exp.    um instante anterior sobreposto, maior e rodado
//    5 Reflexo       o fundo do ecrã vira água que espelha a imagem
//  Grão (U[33]) soma-se a qualquer lente.
// ---------------------------------------------------------------------------
float luma (float3 c)
{
    return dot (c, float3 (0.2126, 0.7152, 0.0722));
}

// Bokeh: 24 amostras em espiral (ângulo de ouro); as luzes fortes pesam mais
float3 bokehSample (texture2d<float> src, sampler smp, float2 uv, float aspect, float radius)
{
    const float golden = 2.39996323;
    float3 acc = float3 (0.0);
    float wsum = 0.0;
    for (int i = 0; i < 24; ++i)
    {
        float fi = float (i) + 0.5;
        float r = sqrt (fi / 24.0) * radius;
        float a = fi * golden;
        float2 o = float2 (cos (a), sin (a)) * r * float2 (1.0 / aspect, 1.0);
        float3 c = src.sample (smp, uv + o).rgb;
        float l = luma (c);
        float w = 1.0 + 6.0 * l * l;
        acc += c * w;
        wsum += w;
    }
    return acc / max (wsum, 0.0001);
}

// Halation: luz à volta dos pontos fortes, puxada para o vermelho
float3 halation (texture2d<float> src, sampler smp, float2 uv, float aspect)
{
    float3 acc = float3 (0.0);
    for (int i = 0; i < 8; ++i)
    {
        float a = float (i) * 0.785398;
        float2 o = float2 (cos (a), sin (a)) * 0.007 * float2 (1.0 / aspect, 1.0);
        float3 c = src.sample (smp, uv + o).rgb;
        acc += max (c - 0.8, float3 (0.0));
    }
    return acc / 8.0 * float3 (1.0, 0.35, 0.15);
}

// Fugas de luz: 3 manchas quentes que entram pelos cantos e derivam devagar
float3 lightLeaks (float2 uv, float aspect, constant float* U, constant float4* C, int pal, float hue)
{
    float t = U[0];
    float beat = U[11];
    float acc = U[28];
    float2 p = (uv - 0.5) * float2 (aspect, 1.0);
    float3 col = float3 (0.0);
    for (int i = 0; i < 3; ++i)
    {
        float fi = float (i);
        float a = t * (0.05 + 0.02 * fi) + fi * 2.1 + U[27] * 1.7;
        float2 c = float2 (cos (a) * aspect * 0.62, sin (a * 1.3) * 0.6);
        float d = length (p - c);
        float blob = exp (-d * d * (3.0 + fi));
        float3 warm = mix (float3 (1.0, 0.45, 0.12), palette (C, U, 0.15 + fi * 0.3, pal, hue), float3 (0.35));
        col += warm * blob;
    }
    // "queima" diagonal que atravessa o ecrã nos acentos
    float sx = (p.x + p.y * 0.6) - (1.0 - acc) * 2.4 + 1.2;
    float sweep = exp (-sx * sx * 6.0) * acc;
    col += float3 (1.0, 0.6, 0.3) * sweep;
    return col * (0.25 + 0.75 * beat);
}

// Reflexo: abaixo do horizonte, a imagem espelhada com ondulação
float2 reflectUV (float2 uv, float amount, constant float* U, thread float& waterMask)
{
    float horizon = mix (0.92, 0.55, amount);
    waterMask = 0.0;
    if (uv.y <= horizon)
        return uv;
    float depth = (uv.y - horizon) / max (1.0 - horizon, 0.001);
    waterMask = 1.0;
    float t = U[0];
    float wave = sin (uv.y * 140.0 - t * 3.0) * 0.5 + sin (uv.y * 67.0 + uv.x * 9.0 - t * 2.1) * 0.5;
    float strength = (0.002 + 0.006 * depth) * (1.0 + 2.5 * U[11] + 2.0 * U[6]);
    float2 r = float2 (uv.x + wave * strength + (vnoise (uv * float2 (8.0, 60.0) + t) - 0.5) * strength,
                       horizon - (uv.y - horizon) * 1.15);
    return r;
}

// ---------------------------------------------------------------------------
//  PASSO 2 — Pós-processamento para o ecrã
// ---------------------------------------------------------------------------
fragment float4 mv_post (VSOut in [[stage_in]],
                         texture2d<float> src [[texture (0)]],
                         texture2d<float> ghost [[texture (1)]],
                         sampler smp [[sampler (0)]],
                         constant float* U [[buffer (0)]],
                         constant float4* C [[buffer (1)]])
{
    int lens = int (U[31] + 0.5);
    float amount = clamp (U[32], 0.0, 1.0);
    int pal = int (U[13] + 0.5);
    float hue = U[21];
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

    // Película: tremor do projetor (a imagem inteira treme um pouco)
    if (lens == 1)
    {
        float fr = U[34];
        uv += (float2 (hash21 (float2 (fr, 1.0)), hash21 (float2 (fr, 2.0))) - 0.5) * 0.0025 * amount;
    }

    // Reflexo: o fundo do ecrã passa a água
    float waterMask = 0.0;
    if (lens == 5 && amount > 0.001)
        uv = reflectUV (uv, amount, U, waterMask);

    // separação RGB (aberração cromática)
    float ca = g * (0.004 + 0.02 * beat);
    float2 dir = uv - 0.5;
    float3 c;
    c.r = src.sample (smp, uv + dir * ca).r;
    c.g = src.sample (smp, uv).g;
    c.b = src.sample (smp, uv - dir * ca).b;

    // Bokeh: desfoque com discos; a focagem respira com os beats
    if (lens == 3 && amount > 0.001)
    {
        float radius = amount * (0.012 + 0.02 * (0.5 + 0.5 * sin (U[0] * 0.4))) + beat * 0.012 * amount;
        float3 b = bokehSample (src, smp, uv, aspect, radius);
        c = mix (c, b, float3 (smoothstep (0.0, 0.3, amount)));
    }

    // Película: halation
    if (lens == 1)
        c += halation (src, smp, uv, aspect) * amount * 2.5;

    // tonemap (evita estourar), vinheta e flash
    float exposure = 0.4 + U[22] * 2.2;
    c = 1.0 - exp (-c * exposure);

    // Dupla exposição: um instante anterior, maior e rodado, em "screen"
    if (lens == 4 && amount > 0.001)
    {
        float2 gp = (in.uv - 0.5) * float2 (aspect, 1.0);
        gp = rot2 (0.35 * sin (U[0] * 0.07) + 0.2) * gp / (1.15 + 0.1 * sin (U[0] * 0.05));
        float2 guv = gp / float2 (aspect, 1.0) + 0.5;
        float3 gc = 1.0 - exp (-ghost.sample (smp, guv).rgb * exposure);
        gc *= amount * 0.85;
        c = 1.0 - (1.0 - c) * (1.0 - gc);
    }

    // Reflexo: a água fica mais escura e tingida, com brilho na linha do horizonte
    if (lens == 5 && waterMask > 0.5)
    {
        float3 tint = palette (C, U, 0.55, pal, hue);
        c = mix (c * 0.55, c * tint, float3 (0.25));
        float lw = max (luma (c), 0.0);
        c += float3 (lw * lw * lw * 0.4);
    }

    // Película: cor de filme (pretos levantados, sombras frias, luzes quentes)
    if (lens == 1)
    {
        float l = luma (c);
        float3 film = c * float3 (1.04, 1.0, 0.92) + mix (float3 (0.02, 0.03, 0.05), float3 (0.05, 0.03, 0.0), float3 (l));
        c = mix (c, film * 0.96 + 0.025, float3 (amount));
    }

    // Fugas de luz
    if (lens == 2 && amount > 0.001)
    {
        float3 leak = lightLeaks (in.uv, aspect, U, C, pal, hue) * amount * (1.0 - 0.5 * U[30]);
        c = 1.0 - (1.0 - c) * (1.0 - clamp (leak, float3 (0.0), float3 (1.0)));
    }

    float vigAmount = (lens == 1) ? mix (0.65, 0.45, amount) : 0.65;
    float vig = 1.0 - smoothstep (0.35, 1.1, length (in.uv - 0.5) * 1.4);
    c *= mix (vigAmount, 1.0, vig);
    c += float3 (beat * U[20] * 0.05 * (1.0 - U[30])); // sem flash no Modo seguro

    // Grão de película (mais visível nos meios-tons; muda a cada frame)
    float grain = U[33];
    if (grain > 0.001)
    {
        float2 gpx = in.uv * float2 (U[2], U[3]) * 0.5;
        float n = hash21 (floor (gpx) + float2 (U[34] * 13.1, U[34] * 7.7)) +
                  hash21 (floor (gpx * 0.5) + float2 (U[34] * 3.3, 1.0));
        n = n - 1.0;
        float l = luma (c);
        float mid = 1.0 - abs (l * 2.0 - 1.0);
        c += n * grain * (0.05 + 0.12 * mid);
    }

    return float4 (clamp (c, float3 (0.0), float3 (1.0)), 1.0);
}
