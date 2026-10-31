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
//   43 peso da cena Imagem (0..1, conta com a fusão de cenas) 44 ângulo da imagem
//   45 zoom da imagem 46 Tingir 47 estilo do traço 48 inclinação (rad)
//   49 calma do feedback (peso das cenas Imagem + Réptil) 50 abertura da cabeça (0..1)
//   51,52 posição do rato (mesmo espaço que p) 53 rato recente (0..1) 54 bloom 55 reservado
//  buffer 7 (feedback): 56 vértices dos Sólidos já projetados (x, y, profundidade, sólido)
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

// 2 — Órbita: barras espetrais em anel + partículas em órbita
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

// 3 — Maré: superfície de água vista de cima; cada beat é uma pedra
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

// 4 — Vitral: vidro colorido em células; cada célula acende com a sua frequência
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

// 5 — Pólen: milhares de grãos levados por um vento invisível; os médios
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
//  ESTILO DO TRAÇO E PERSPETIVA (0.0.8) — usados por toda a geometria sagrada
// ===========================================================================
// Intensidade de uma linha a uma distância d, com espessura w, conforme o
// controlo Traço (U[47]): 0 Clássico · 1 Néon · 2 Giz · 3 Ouro · 4 Tinta
float lineI (float d, float w, constant float* U)
{
    int style = int (U[47] + 0.5);
    float x = d / max (w, 1.0e-5);
    float x2 = x * x;
    if (style == 0) return exp (-x2);                                        // linha fina
    if (style == 1) return exp (-x2) * 1.1 + 0.35 * exp (-x2 * 0.04) + 0.08 * exp (-x2 * 0.004); // núcleo + brilho
    if (style == 2) return smoothstep (1.7, 0.5, x) * 0.95;                  // giz (grão no fim)
    if (style == 3) return exp (-x2 * 0.5) * 1.1 + 0.3 * exp (-x2 * 0.02);   // ouro com halo
    return smoothstep (2.3, 1.5, x) * 1.15;                                  // tinta: traço cheio
}

// Acabamento do estilo sobre a cor final da cena
float3 styleFinish (float3 col, float2 p, constant float* U)
{
    int style = int (U[47] + 0.5);
    if (style == 2) // Giz: grão de pó, ligeiramente sem cor
    {
        float g = hash21 (floor (p * 700.0) + floor (U[0] * 10.0) * 0.37);
        float l = dot (col, float3 (0.2126, 0.7152, 0.0722));
        col = mix (col, float3 (l), float3 (0.45)) * (0.35 + 0.95 * g);
    }
    else if (style == 3) // Ouro: tudo passa a metal dourado, com reflexos
    {
        float l = clamp (dot (col, float3 (0.2126, 0.7152, 0.0722)) * 1.4, 0.0, 2.0);
        float3 gold = mix (float3 (0.30, 0.16, 0.03), float3 (1.0, 0.80, 0.40), float3 (clamp (l, 0.0, 1.0)));
        gold += float3 (1.0, 0.95, 0.85) * max (l - 1.0, 0.0) * 0.8;
        col = mix (col, gold * l, float3 (0.85));
    }
    return col;
}

// Inclinação 3D: o desenho passa a estar num plano inclinado para trás
// (o topo afasta-se), visto em perspetiva. a = ângulo em radianos.
float2 tiltPlane (float2 p, float a)
{
    if (a < 0.001)
        return p;
    const float f = 1.6;
    float ca = cos (a);
    float sa = sin (a);
    float den = max (f * ca + p.y * sa, 0.05);
    float Y = p.y * f / den;
    float X = p.x * (f - Y * sa) / f;
    return float2 (X, Y);
}

// ===========================================================================
//  GEOMETRIA SAGRADA (0.0.6)
// ===========================================================================

// 6 — Sólidos (aprofundada na 0.0.7): dodecaedro ⊃ icosaedro ⊃ cubo ⊃
//      estrela-tetraedro ⊃ estrela pequena em contra-rotação. Os vértices
//      vêm já rodados e projetados do CPU (buffer 7); aqui só se desenham as
//      96 arestas, um halo suave, os vértices e as esferas envolventes.
// GERADO por script — 96 arestas (índices no buffer de vértices) e o sólido de cada uma
constant int2 kSolidEdges[96] = {
    int2 (0, 8), int2 (0, 9), int2 (0, 10), int2 (1, 9), int2 (1, 11), int2 (1, 13), int2 (2, 10), int2 (2, 12), int2 (2, 14), int2 (3, 12), int2 (3, 13), int2 (3, 17), int2 (4, 8), int2 (4, 15), int2 (4, 16), int2 (5, 11), int2 (5, 15), int2 (5, 19), int2 (6, 14), int2 (6, 16), int2 (6, 18), int2 (7, 17), int2 (7, 18), int2 (7, 19), int2 (8, 14), int2 (9, 15), int2 (10, 13), int2 (11, 17), int2 (12, 18), int2 (16, 19), int2 (20, 21), int2 (20, 22), int2 (20, 25), int2 (20, 26), int2 (20, 27), int2 (21, 22), int2 (21, 23), int2 (21, 27), int2 (21, 28), int2 (22, 24), int2 (22, 26), int2 (22, 28), int2 (23, 27), int2 (23, 28), int2 (23, 29), int2 (23, 31), int2 (24, 26), int2 (24, 28), int2 (24, 29), int2 (24, 30), int2 (25, 26), int2 (25, 27), int2 (25, 30), int2 (25, 31), int2 (26, 30), int2 (27, 31), int2 (28, 29), int2 (29, 30), int2 (29, 31), int2 (30, 31), int2 (32, 33), int2 (32, 34), int2 (32, 36), int2 (33, 35), int2 (33, 37), int2 (34, 35), int2 (34, 38), int2 (35, 39), int2 (36, 37), int2 (36, 38), int2 (37, 39), int2 (38, 39), int2 (40, 41), int2 (40, 42), int2 (40, 43), int2 (41, 42), int2 (41, 43), int2 (42, 43), int2 (44, 45), int2 (44, 46), int2 (44, 47), int2 (45, 46), int2 (45, 47), int2 (46, 47), int2 (48, 49), int2 (48, 50), int2 (48, 51), int2 (49, 50), int2 (49, 51), int2 (50, 51), int2 (52, 53), int2 (52, 54), int2 (52, 55), int2 (53, 54), int2 (53, 55), int2 (54, 55)
};
constant int kEdgeSolid[96] = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4 };

float3 scenePlatonic (float2 p, constant float* U, constant float* S, int pal, float hue, constant float4* C, constant float4* V)
{
    float t = U[0];
    float w = 0.0020 + 0.0016 * U[4];
    float3 col = float3 (0.0);
    float beat = U[11] * U[20];

    for (int i = 0; i < 96; ++i)
    {
        int2 e = kSolidEdges[i];
        float4 a = V[e.x];
        float4 b = V[e.y];
        float2 ab = b.xy - a.xy;
        float2 pa = p - a.xy;
        float h = clamp (dot (pa, ab) / max (dot (ab, ab), 1.0e-6), 0.0, 1.0);
        float d = length (pa - ab * h);
        float depth = mix (a.z, b.z, h);
        float fade = clamp (1.0 - (depth - 2.6) * 0.55, 0.3, 1.0);
        float sid = float (kEdgeSolid[i]);
        float es = specAt (S, 0.06 + 0.2 * sid);
        // pulso de luz que corre ao longo da aresta em cada beat
        float run = exp (-sq ((h - fract (t * 0.5 + float (i) * 0.137)) * 8.0)) * beat;
        float3 tint = palette (C, U, 0.1 + sid * 0.2 + t * 0.01, pal, hue);
        col += tint * lineI (d, w, U) * (0.3 + 1.1 * es + 1.2 * run) * fade;
        col += tint * exp (-d * d / (w * w * 40.0)) * 0.025 * fade;   // halo
    }
    for (int i = 0; i < 56; ++i)
    {
        float2 dv = p - V[i].xy;
        float fade = clamp (1.0 - (V[i].z - 2.6) * 0.55, 0.3, 1.0);
        col += float3 (1.0) * exp (-dot (dv, dv) / (0.00002 + 0.00022 * U[8])) * (0.15 + U[8]) * fade;
    }
    // esferas envolventes (contornos)
    float r = length (p);
    col += palette (C, U, 0.9, pal, hue) * (lineI ((r - 0.47), w, U) * 0.4 + lineI ((r - 0.37), w, U) * 0.2) * (0.3 + U[4]);
    return col * 0.75;
}

// 7 — Yantra (aprofundada na 0.0.7)
//      9 triângulos entrelaçados que formam o mosaico de pequenos triângulos
//      (cor alternada pela paridade), dois anéis de pétalas com nervuras,
//      três círculos, quadrados exteriores com portas em T (bhupura) e raios
//      que saem do ponto central em cada beat.
float triOutline (float2 p, float2 c, float hw, float h, float up)
{
    float2 apex = c + float2 (0.0, up * h * 0.6667);
    float2 b1 = c + float2 (-hw, -up * h * 0.3333);
    float2 b2 = c + float2 (hw, -up * h * 0.3333);
    return min (segDist (p, apex, b1), min (segDist (p, b1, b2), segDist (p, b2, apex)));
}

float triInside (float2 p, float2 c, float hw, float h, float up)
{
    float2 q = p - c;
    float y = q.y * up;                     // triângulo sempre "para cima" neste espaço
    float top = h * 0.6667;
    float bot = -h * 0.3333;
    if (y < bot || y > top)
        return 0.0;
    float halfW = hw * (top - y) / (top - bot);
    return step (abs (q.x), halfW);
}

float boxSDF (float2 p, float2 b)
{
    float2 d = abs (p) - b;
    return length (max (d, float2 (0.0))) + min (max (d.x, d.y), 0.0);
}

float bhupura (float2 q, float L, float g, float e)
{
    float d = boxSDF (q, float2 (L));
    d = min (d, boxSDF (q - float2 (0.0, L), float2 (g, e)));
    d = min (d, boxSDF (q + float2 (0.0, L), float2 (g, e)));
    d = min (d, boxSDF (q - float2 (L, 0.0), float2 (e, g)));
    d = min (d, boxSDF (q + float2 (L, 0.0), float2 (e, g)));
    return abs (d);
}

float3 sceneYantra (float2 p, constant float* U, constant float* S, int pal, float hue, constant float4* C)
{
    float t = U[0];
    float seed = U[27];
    float beat = U[11] * U[20];
    float w = 0.0018 + 0.0022 * U[4];
    float3 col = float3 (0.0);
    float2 q = float2 (p.x, -p.y);
    float r = length (q);
    float a = atan2 (q.y, q.x);

    // triângulos + mosaico
    float count = 0.0;
    for (int i = 0; i < 9; ++i)
    {
        float fi = float (i);
        float up = (i < 4) ? 1.0 : -1.0;
        float j = (i < 4) ? fi : fi - 4.0;
        float e = specAt (S, (fi + 0.5) / 9.0);
        float size = (0.085 + 0.04 * j + 0.015 * hash21 (float2 (fi, seed))) * (1.0 + 0.12 * e);
        float oy = up * (0.012 * j - 0.02) + (hash21 (float2 (fi + 5.0, seed)) - 0.5) * 0.02;
        float2 c = float2 (0.0, oy);
        float hh = size * 1.7320508;
        count += triInside (q, c, size, hh, up);
        float d = triOutline (q, c, size, hh, up);
        col += palette (C, U, 0.15 + fi * 0.08, pal, hue) * lineI (d, w, U) * (0.45 + 1.3 * e);
    }
    float parity = fmod (count, 2.0);
    col += palette (C, U, 0.25 + count * 0.07 + U[9] * 0.2, pal, hue) * (count > 0.0 ? (0.03 + 0.1 * parity) : 0.0) * (0.6 + U[4]);

    // anéis de pétalas com nervuras
    float n1 = 8.0 + 4.0 * fmod (seed, 2.0);
    float n2 = n1 * 2.0;
    float open = 0.6 + 0.4 * U[7];
    float a1 = a + t * 0.05;
    float a2 = a - t * 0.04;
    float r1 = 0.30 + 0.04 * open * pow (abs (cos (a1 * n1 * 0.5)), 0.6);
    float r2 = 0.37 + 0.035 * open * pow (abs (cos (a2 * n2 * 0.5)), 0.6);
    col += palette (C, U, 0.55, pal, hue) * lineI ((r - r1), w, U) * (0.5 + U[7]);
    col += palette (C, U, 0.65, pal, hue) * lineI ((r - r2), w, U) * (0.4 + U[7]);
    float vein1 = abs (sin (a1 * n1 * 0.5)) * r;
    float vein2 = abs (sin (a2 * n2 * 0.5)) * r;
    col += palette (C, U, 0.58, pal, hue) * lineI (vein1, (w * 0.6), U) * step (0.295, r) * step (r, r1) * 0.35;
    col += palette (C, U, 0.68, pal, hue) * lineI (vein2, (w * 0.6), U) * step (0.41, r) * step (r, r2) * 0.3;
    col += palette (C, U, 0.75, pal, hue) * (lineI ((r - 0.295), w, U) + lineI ((r - 0.41), w, U) + lineI ((r - 0.425), w, U)) * 0.5;

    // bhupura: três quadrados com portas em T
    for (int k = 0; k < 3; ++k)
    {
        float L = 0.445 + 0.016 * float (k);
        float d = bhupura (q, L, 0.05 + 0.008 * float (k), 0.025);
        col += palette (C, U, 0.88 + 0.03 * float (k), pal, hue) * lineI (d, w, U) * (0.3 + U[6] * 0.6);
    }

    // raios do bindu (só nos beats) e o bindu
    float rays = pow (abs (cos (a * 8.0)), 40.0) * smoothstep (0.29, 0.02, r);
    col += palette (C, U, 0.05, pal, hue) * rays * beat * 0.5;
    col += palette (C, U, 0.05, pal, hue) * exp (-r * r / (0.00008 + 0.0015 * beat)) * (0.8 + 1.5 * beat);
    return col * 0.8;
}

// 8 — Áurea (aprofundada na 0.0.7)
//      * retângulo de ouro dividido em 12 quadrados de Fibonacci com os arcos
//        que formam a espiral áurea verdadeira, a "respirar" devagar
//      * sementes de girassol (ângulo de ouro 137,5°) por baixo
//      * pentagrama (todas as proporções são φ) em contra-rotação
float3 sceneGolden (float2 p, constant float* U, constant float* S, int pal, float hue, constant float4* C)
{
    float t = U[0];
    float beat = U[11] * U[20];
    float w = 0.0018 + 0.0018 * U[4];
    float3 col = float3 (0.0);
    const float PHI = 1.6180340;

    // --- sementes (filotaxia)
    {
        const float golden = 2.39996323;
        float c = 0.017 * (1.0 + 0.05 * U[6]);
        float2 q = rot2 (t * 0.03 + U[27] * 0.618) * p;
        float r = length (q);
        float u = (r / c) * (r / c);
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
            float d = length (q - rn * float2 (cos (an), sin (an)));
            if (d < best)
            {
                best = d;
                bestN = fn;
            }
        }
        float rn = c * sqrt (max (bestN, 1.0));
        float e = specAt (S, clamp (rn / 0.5, 0.0, 1.0));
        float wave = exp (-sq (rn - (1.0 - beat) * 0.5) * 300.0) * beat;
        float rad = c * (0.25 + 0.22 * e + 0.2 * wave) * (rn < 0.5 ? 1.0 : 0.0);
        col += palette (C, U, bestN / 900.0 * 2.0 + t * 0.01, pal, hue) * smoothstep (rad, rad * 0.6, best) * (0.4 + e + wave) * 0.8;
    }

    // --- retângulo de ouro e espiral (12 quadrados de Fibonacci)
    {
        float breathe = 0.82 + 0.06 * sin (t * 0.15) + 0.04 * U[6];
        // coordenadas do retângulo φ×1, com o "olho" da espiral no centro do ecrã
        // (o olho fica em (1.17082, 0.27639) para esta ordem de quadrados)
        float2 q = rot2 (-t * 0.02) * p / (breathe * 0.85) + float2 (1.1708204, 0.2763932);
        float x = 0.0, y = 0.0, rw = PHI, rh = 1.0;
        for (int i = 0; i < 12; ++i)
        {
            float m = min (rw, rh);
            float2 sq0;    // canto inferior-esquerdo do quadrado
            float2 cen;    // centro do arco
            int dir = i % 4;
            if (dir == 0)      { sq0 = float2 (x, y);            cen = float2 (x + m, y);          x += m; rw -= m; }
            else if (dir == 1) { sq0 = float2 (x, y + rh - m);   cen = float2 (x, y + rh - m);     rh -= m; }
            else if (dir == 2) { sq0 = float2 (x + rw - m, y);   cen = float2 (x + rw - m, y + m); rw -= m; }
            else               { sq0 = float2 (x, y);            cen = float2 (x + m, y + m);      y += m; rh -= m; }
            float2 sc = sq0 + m * 0.5;
            float box = abs (boxSDF (q - sc, float2 (m * 0.5)));
            float inSq = step (boxSDF (q - sc, float2 (m * 0.5)), 0.0);
            float arc = abs (length (q - cen) - m) * inSq;
            float e = specAt (S, float (i) / 12.0);
            float ww = w * 2.0;
            col += palette (C, U, 0.7 + float (i) * 0.02, pal, hue) * lineI (box, ww, U) * (0.12 + 0.3 * e);
            col += palette (C, U, 0.9, pal, hue) * lineI (arc, ww, U) * inSq * (0.4 + 1.0 * e) ;
        }
    }

    // --- pentagrama (contra-rotação), acende com os médios
    {
        float2 q = rot2 (t * 0.04) * p;
        float pr = 0.44;
        float2 v[5];
        for (int i = 0; i < 5; ++i)
        {
            float an = float (i) * 1.2566371 + 1.5707963;
            v[i] = pr * float2 (cos (an), sin (an));
        }
        float d = 1.0e9;
        for (int i = 0; i < 5; ++i)
            d = min (d, segDist (q, v[i], v[(i + 2) % 5]));
        float rr = length (q);
        col += palette (C, U, 0.3, pal, hue) * lineI (d, w, U) * (0.1 + 0.6 * U[7]);
        col += palette (C, U, 0.3, pal, hue) * lineI ((rr - pr), w, U) * (0.1 + 0.4 * U[7]);
    }
    return col * 0.8;
}

// 10 — Metatron: o Cubo de Metatron em três níveis encaixados (cada um
//      rodado 30° e menor 1/√3). Em cada acento as 78 linhas voltam a ser
//      traçadas uma a uma; cada círculo e cada linha ouvem uma banda.
float3 sceneMetatron (float2 p, constant float* U, constant float* S, int pal, float hue, constant float4* C)
{
    float t = U[0];
    float seed = U[27];
    float acc = U[28];
    float beat = U[11] * U[20];
    float w = 0.0017 + 0.002 * U[4];
    float3 col = float3 (0.0);
    float draw = 1.0 - acc;                  // 0 logo após o acento → 1

    for (int L = 0; L < 3; ++L)
    {
        float fl = float (L);
        float sL = 0.44 * pow (0.57735, fl) * (1.0 + 0.05 * U[6]);
        float dir = (L % 2 == 0) ? 1.0 : -1.0;
        float2 q = rot2 (dir * t * 0.03 + seed * 0.5235988 + fl * 0.5235988) * p;
        float2 M[13];
        M[0] = float2 (0.0);
        for (int i = 0; i < 6; ++i)
        {
            float an = float (i) * 1.0471976;
            M[1 + i] = sL * 0.5 * float2 (cos (an), sin (an));
            M[7 + i] = sL * float2 (cos (an), sin (an));
        }
        float cr = sL * 0.25;
        for (int i = 0; i < 13; ++i)
        {
            float e = specAt (S, float (i) / 13.0);
            col += palette (C, U, 0.1 + float (i) * 0.05 + fl * 0.2, pal, hue) * lineI ((length (q - M[i]) - cr), w, U) * (0.3 + 1.1 * e) * (1.0 - 0.25 * fl);
        }
        if (L < 2)
        {
            int li = 0;
            for (int i = 0; i < 13; ++i)
            {
                for (int j = i + 1; j < 13; ++j)
                {
                    float order = fract (float (li) * 0.6180340 + fl * 0.3);
                    float vis = smoothstep (order, order + 0.05, draw * 1.05);
                    float e = specAt (S, float (li) / 78.0);
                    col += palette (C, U, 0.55 + fl * 0.15, pal, hue) * lineI (segDist (q, M[i], M[j]), (w * 0.75), U) * vis * (0.15 + 0.7 * e + 0.5 * beat);
                    ++li;
                }
            }
        }
        // hexágono exterior de cada nível
        float hd = 1.0e9;
        for (int i = 0; i < 6; ++i)
            hd = min (hd, segDist (q, M[7 + i], M[7 + (i + 1) % 6]));
        col += palette (C, U, 0.85, pal, hue) * lineI (hd, w, U) * (0.3 + U[4]);
    }
    float r = length (p);
    col += palette (C, U, 0.95, pal, hue) * lineI ((r - 0.47), w, U) * (0.3 + U[4]);
    col += palette (C, U, 0.05, pal, hue) * exp (-r * r / (0.0002 + 0.002 * beat)) * (0.5 + beat);
    return col * 0.8;
}

// 11 — Toro: círculos que passam todos pelo centro, vistos em perspetiva,
//      em duas camadas que rodam em sentidos opostos. Cada acento muda o
//      número de círculos; os beats soltam anéis que viajam para fora.
float3 sceneTorus (float2 p, constant float* U, constant float* S, int pal, float hue, constant float4* C)
{
    float t = U[0];
    float seed = U[27];
    float beat = U[11] * U[20];
    float w = 0.0018 + 0.0022 * U[4];
    float3 col = float3 (0.0);
    float tilt = mix (1.0, 0.42, 0.5 + 0.5 * sin (t * 0.08));
    float2 q = float2 (p.x, p.y / tilt);
    int N = 12 + 6 * int (fmod (seed, 4.0));

    for (int layer = 0; layer < 2; ++layer)
    {
        float fl = float (layer);
        float r0 = (layer == 0 ? 0.21 : 0.13) * (1.0 + 0.1 * U[6]);
        int n = (layer == 0) ? N : N / 2;
        float spin = (layer == 0 ? 1.0 : -1.4) * t * 0.08 + U[25] * 0.1;
        for (int k = 0; k < 36; ++k)
        {
            if (k >= n)
                break;
            float th = float (k) / float (n) * 6.2831853 + spin;
            float2 c = r0 * float2 (cos (th), sin (th));
            float d = abs (length (q - c) - r0);
            float depthShade = 0.55 + 0.45 * (0.5 - 0.5 * sin (th)); // atrás = mais escuro
            float e = specAt (S, float (k) / float (n));
            col += palette (C, U, float (k) / float (n) + fl * 0.3 + t * 0.01, pal, hue) * lineI (d, w, U) * (0.25 + 1.1 * e) * depthShade;
        }
    }
    // anéis que saem com o beat e o centro do vórtice
    float r = length (q);
    col += palette (C, U, 0.8, pal, hue) * lineI ((r - (1.0 - beat) * 0.45), (w * 2.0), U) * beat;
    col += palette (C, U, 0.05, pal, hue) * exp (-r * r / (0.0003 + 0.003 * beat)) * (0.6 + beat);
    return col * 0.8;
}

// 9 — Imagem: a imagem arrastada/colada, com 5 tratamentos ao som.
//      Na 0.0.7 os controlos do painel passam a mexer na imagem:
//        Zoom → aproxima/afasta (afastar mostra a imagem em espelho, tipo
//               caleidoscópio)   Rotação → faz rodar   Distorção → ondula
//        Matiz → roda as cores   Tingir → pinta com a Paleta   Reação ao beat
//        → força dos pulsos   Feedback → rastos quando a imagem se mexe
//        (Simetria, Glitch, Lentes, Grão e Brilho já atuavam no passo 2)
//      Com o Brilho por defeito e Tingir a 0, as cores ficam iguais às do ficheiro.
float2 coverUV (float2 uv, float screenAspect, float imgAspect)
{
    float2 s = (screenAspect > imgAspect) ? float2 (1.0, imgAspect / screenAspect) : float2 (screenAspect / imgAspect, 1.0);
    return 0.5 + (uv - 0.5) * s;
}

// sem limite: o sampler repete em espelho fora da imagem
float3 imgAt (texture2d<float> img, sampler smp, float2 uv)
{
    return img.sample (smp, uv).rgb;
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

    // --- controlos do painel: rotação, zoom e distorção da própria imagem
    float imgAspect = max (U[40], 0.01);
    float2 pi = rot2 (U[44]) * p / max (U[45], 0.05);
    pi += (float2 (vnoise (pi * 3.0 + t * 0.2), vnoise (pi * 3.0 + 9.1 - t * 0.2)) - 0.5) * U[18] * (0.03 + 0.06 * mid);
    float2 ui = coverUV (pi / float2 (aspect, 1.0) + 0.5, aspect, imgAspect);

    int mode = int (U[41] + 0.5);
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
        float2 hp = pi / cell;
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
        float2 cuv = coverUV (cid * cell / float2 (aspect, 1.0) + 0.5, aspect, imgAspect);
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
        float2 q = rot2 (ang) * pi / cell;
        float2 id = floor (q);
        float2 f = fract (q) - 0.5;
        float2 cp = rot2 (-ang) * ((id + 0.5) * cell);
        float2 cuv = coverUV (cp / float2 (aspect, 1.0) + 0.5, aspect, imgAspect);
        float3 ic = imgAt (img, smp, cuv);
        float lum = dot (ic, float3 (0.2126, 0.7152, 0.0722));
        float e = specAt (S, hash21 (id));
        float rad = 0.55 * sqrt (lum) * (0.85 + 0.3 * e);
        c = ic * smoothstep (rad, rad - 0.08, length (f)) * 1.25;
    }
    else if (mode == 5) // Droste: a imagem dentro de si mesma, em espiral para dentro
    {
        float r = max (length (pi), 1.0e-4);
        float an = atan2 (pi.y, pi.x);
        const float k = 1.0986123;                       // ln(3): cada cópia é 3× menor
        float flow = t * 0.12 + U[25] * 0.06;            // os graves aceleram a descida
        float lr = log (r / 0.5) / k + flow;
        float level = floor (lr);
        float rr = 0.5 * exp ((lr - level) * k);         // raio dentro do anel [0.5, 1.5]
        float twist = level * (0.35 + 0.4 * beat);       // cada nível roda um pouco
        float2 z = rr * float2 (cos (an + twist), sin (an + twist));
        // o anel exterior (raio 1.5) corresponde à imagem inteira (altura do ecrã)
        float2 duv = coverUV ((z / 3.0) / float2 (aspect, 1.0) + 0.5, aspect, imgAspect);
        c = imgAt (img, smp, duv);
        // moldura de luz entre níveis
        float edge = smoothstep (0.04, 0.0, abs (rr - 0.5)) + smoothstep (0.04, 0.0, abs (rr - 1.5));
        c += palette (C, U, level * 0.13 + t * 0.02, pal, hue) * edge * (0.25 + 0.8 * beat);
    }
    else if (mode == 6) // Estilhaços: a imagem parte-se em vidro; os kicks afastam os cacos
    {
        float2 g = pi * 7.0;
        float2 ip = floor (g);
        float2 fp = fract (g);
        float d1 = 8.0, d2 = 8.0;
        float2 bid = float2 (0.0);
        for (int j = -1; j <= 1; ++j)
            for (int i = -1; i <= 1; ++i)
            {
                float2 o = float2 (float (i), float (j));
                float2 id = ip + o;
                float2 pt = o + 0.5 + 0.4 * (float2 (hash21 (id + U[27]), hash21 (id * 1.7 + U[27])) - 0.5) - fp;
                float d = dot (pt, pt);
                if (d < d1) { d2 = d1; d1 = d; bid = id; }
                else if (d < d2) d2 = d;
            }
        float h = hash21 (bid + 3.1);
        float2 cen = (bid + 0.5) / 7.0;
        float push = beat * 0.06 + U[28] * 0.12;
        float2 off = normalize (cen + 1.0e-4) * push * (0.5 + h);
        float2 local = rot2 ((h - 0.5) * push * 6.0) * (pi - cen) + cen - off;
        c = imgAt (img, smp, coverUV (local / float2 (aspect, 1.0) + 0.5, aspect, imgAspect));
        float crack = smoothstep (0.0, 0.05, sqrt (d2) - sqrt (d1));
        c = c * (0.55 + 0.45 * crack) + palette (C, U, h, pal, hue) * (1.0 - crack) * (0.2 + 0.8 * beat);
    }
    else if (mode == 7) // Caleidoscópio: espelhos à volta do centro com a imagem a fluir
    {
        float segs = 6.0 + 2.0 * floor (mid * 3.0);
        float r = length (pi);
        float an = atan2 (pi.y, pi.x) + t * 0.05;
        float seg = 6.2831853 / segs;
        an = an - seg * floor (an / seg);
        an = abs (an - seg * 0.5);
        float2 z = r * float2 (cos (an), sin (an));
        z = z * (1.0 - 0.05 * beat) + float2 (t * 0.03, 0.0);   // a imagem desliza por dentro dos espelhos
        c = imgAt (img, smp, coverUV (z / float2 (aspect, 1.0) + 0.5, aspect, imgAspect));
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

    // --- Matiz e Tingir
    c = max (hueRotate (c, U[21] * 6.2831853), float3 (0.0));
    float lum = dot (c, float3 (0.2126, 0.7152, 0.0722));
    float3 tinted = paletteRaw (C, lum * 0.85 + 0.05, pal, 0.0) * (0.3 + 0.9 * lum);
    c = mix (c, tinted, float3 (clamp (U[46], 0.0, 1.0)));

    // inverso do tonemap do passo 2 (exposição de referência = Brilho por defeito)
    float3 lin = -log (float3 (1.0) - clamp (c, float3 (0.0), float3 (0.98))) / 1.72;

    // compensar o feedback para a imagem estabilizar nas cores originais
    // (tem de ser igual ao "keep" do mv_feedback, com a calma das cenas-objeto)
    float frameScale = max (clamp (U[1], 0.0, 0.1) * 60.0, 0.01);
    float keep = pow (max (0.985 * clamp (U[15], 0.0, 1.0) * (1.0 - 0.75 * clamp (U[49], 0.0, 1.0)), 0.0001), frameScale);
    float inject = 0.25 + 0.75 * (1.0 - keep);
    return lin * (1.0 - keep) / inject;
}

// 12 — Templo: geometria sagrada em 3D a sério. Um fractal de dobras
//      (simetria octaédrica, como os sólidos platónicos) visto num túnel
//      caleidoscópico em que se mergulha sem fim. Luz nas arestas, nevoeiro,
//      brilho onde os raios passam perto da estrutura. Os graves aceleram a
//      viagem, cada beat acende a luz, cada acento reconstrói a arquitetura.
//      (É a cena mais pesada: 60 passos de raymarching por píxel.)
float templeDE (float3 p, float seed, float twist, thread float& trap)
{
    // túnel infinito: repetir em profundidade
    p.z = p.z - 4.0 * floor (p.z / 4.0) - 2.0;
    // caleidoscópio à volta do eixo da viagem (6 setores)
    float an = atan2 (p.y, p.x);
    float r = length (p.xy);
    const float seg = 1.0471976;
    an = an - seg * floor (an / seg);
    an = abs (an - seg * 0.5);
    p.xy = r * float2 (cos (an), sin (an));
    p.x -= 1.6;                                        // afastar do eixo: deixa um corredor

    float scale = 2.0 + 0.12 * sin (seed * 1.7);
    float3 off = float3 (1.0, 0.9 + 0.15 * sin (seed * 2.3), 0.8 + 0.2 * cos (seed * 1.1));
    float2x2 R1 = rot2 (0.25 + twist);
    float2x2 R2 = rot2 (0.15 + 0.3 * sin (seed));
    trap = 1.0e9;
    for (int i = 0; i < 6; ++i)
    {
        p = abs (p);
        if (p.x < p.y) p.xy = p.yx;
        if (p.x < p.z) p.xz = p.zx;
        if (p.y < p.z) p.yz = p.zy;
        p.xy = R1 * p.xy;
        p.yz = R2 * p.yz;
        p.x = scale * p.x - off.x * (scale - 1.0);
        p.y = scale * p.y - off.y * (scale - 1.0);
        p.z = scale * p.z;
        if (p.z > 0.5 * off.z * (scale - 1.0))
            p.z -= off.z * (scale - 1.0);
        trap = min (trap, dot (p, p));
    }
    float3 q = abs (p) - float3 (1.0);
    float box = length (max (q, float3 (0.0))) + min (max (q.x, max (q.y, q.z)), 0.0);
    return box * pow (scale, -6.0);
}

float3 sceneTemple (float2 p, constant float* U, constant float* S, int pal, float hue, constant float4* C)
{
    float t = U[0];
    float seed = U[27];
    float beat = U[11] * U[20];
    float twist = 0.15 * sin (t * 0.07) + 0.08 * U[11];
    float travel = t * 0.35 + U[25] * 0.6;               // os graves empurram a viagem
    float3 ro = float3 (0.0, 0.0, travel);
    float3 rd = normalize (float3 (rot2 (t * 0.03) * p, 1.1));

    float tt = 0.0;
    float glow = 0.0;
    float trap = 0.0;
    bool hit = false;
    for (int i = 0; i < 60; ++i)
    {
        float tr;
        float d = templeDE (ro + rd * tt, seed, twist, tr);
        glow += exp (-d * 40.0) * 0.02;
        if (d < 0.0008 * (1.0 + tt))
        {
            hit = true;
            trap = tr;
            break;
        }
        tt += d * 0.9;
        if (tt > 9.0)
            break;
    }

    float3 col = float3 (0.0);
    if (hit)
    {
        float3 pos = ro + rd * tt;
        const float e = 0.0015;
        float tr;
        float3 n = normalize (float3 (
            templeDE (pos + float3 (e, 0.0, 0.0), seed, twist, tr) - templeDE (pos - float3 (e, 0.0, 0.0), seed, twist, tr),
            templeDE (pos + float3 (0.0, e, 0.0), seed, twist, tr) - templeDE (pos - float3 (0.0, e, 0.0), seed, twist, tr),
            templeDE (pos + float3 (0.0, 0.0, e), seed, twist, tr) - templeDE (pos - float3 (0.0, 0.0, e), seed, twist, tr)));
        float3 L = normalize (float3 (0.4, 0.6, -0.5));
        float diff = max (dot (n, L), 0.0);
        float rim = pow (1.0 - max (dot (n, -rd), 0.0), 3.0);      // luz nas arestas
        float e2 = specAt (S, clamp (sqrt (trap) * 0.15, 0.0, 1.0));
        float3 base = palette (C, U, sqrt (trap) * 0.08 + t * 0.01, pal, hue);
        col = base * (0.08 + 0.6 * diff) + palette (C, U, 0.85, pal, hue) * rim * (0.6 + 1.5 * e2 + 1.2 * beat);
        col *= exp (-tt * 0.28);                                   // nevoeiro
    }
    col += palette (C, U, 0.7 + t * 0.01, pal, hue) * glow * (0.5 + U[4] + beat);
    return col * 0.9;
}

// ===========================================================================
//  Funções 3D comuns (SDF): elipsoide, uniões suaves, cápsula, toro, rotações
// ===========================================================================
float rpEllipsoid (float3 p, float3 r)
{
    float k0 = length (p / r);
    float k1 = length (p / (r * r));
    return k0 * (k0 - 1.0) / max (k1, 1.0e-5);
}

float rpSmin (float a, float b, float k)
{
    float h = clamp (0.5 + 0.5 * (b - a) / k, 0.0, 1.0);
    return mix (b, a, h) - k * h * (1.0 - h);
}

float rpSmax (float a, float b, float k)
{
    return -rpSmin (-a, -b, k);
}

float rpCapsule (float3 p, float3 a, float3 b, float r)
{
    float3 pa = p - a;
    float3 ba = b - a;
    float h = clamp (dot (pa, ba) / dot (ba, ba), 0.0, 1.0);
    return length (pa - ba * h) - r;
}

float rpTorus (float3 p, float R, float r)
{
    return length (float2 (length (p.xz) - R, p.y)) - r;
}

// Rotação em torno de Y (virar) e de X (inclinar)
float3 rpRotY (float3 p, float a)
{
    float c = cos (a);
    float s = sin (a);
    return float3 (c * p.x + s * p.z, p.y, -s * p.x + c * p.z);
}

float3 rpRotX (float3 p, float a)
{
    float c = cos (a);
    float s = sin (a);
    return float3 (p.x, c * p.y - s * p.z, s * p.y + c * p.z);
}

// ===========================================================================
//  KIT 3D (0.0.11) — luz de estúdio, materiais e pó com profundidade,
//  partilhado pelas cenas 3D (Réptil, Mercúrio, Giroscópio, Medusa)
// ===========================================================================

// Ambiente de estúdio (o que as superfícies refletem): gradiente escuro,
// uma softbox grande em cima à esquerda, uma tira de luz de recorte atrás à
// direita e uma linha de horizonte. As cores vêm da Paleta.
float3 kitEnv (float3 d, constant float* U, constant float4* C, int pal, float hue)
{
    float y = d.y;
    float3 top = palette (C, U, 0.62, pal, hue) * 0.16;
    float3 bottom = palette (C, U, 0.02, pal, hue) * 0.025;
    float3 c = mix (bottom, top, float3 (smoothstep (-0.25, 0.9, y)));
    float k1 = pow (max (dot (d, normalize (float3 (-0.55, 0.75, 0.45))), 0.0), 16.0);
    float k2 = pow (max (dot (d, normalize (float3 (0.85, 0.25, -0.45))), 0.0), 9.0);
    float strip = exp (-sq ((d.x - 0.62) / 0.07)) * smoothstep (-0.2, 0.4, d.y) * (1.0 - smoothstep (0.0, 0.4, d.z));
    c += float3 (1.0, 0.97, 0.92) * k1 * 2.4;
    c += palette (C, U, 0.80, pal, hue) * (k2 * 1.5 + strip * 0.9);
    c += palette (C, U, 0.50, pal, hue) * exp (-abs (y) * 22.0) * 0.22;
    return c;
}

// Película fina (cores de bolha de sabão / escaravelho) que mudam com o ângulo
float3 kitThinFilm (float cosT, float shift, constant float* U, constant float4* C, int pal, float hue)
{
    return palette (C, U, fract (shift + cosT * 0.85), pal, hue);
}

// Pó / esporos a flutuar em 3 camadas: os de perto grandes e desfocados
// (bokeh), os de longe pequenos e nítidos. Cintilam com o espetro.
float3 kitDust (float2 sp, float t, float drift, constant float* U, constant float* S, constant float4* C, int pal, float hue)
{
    float3 col = float3 (0.0);
    for (int l = 0; l < 3; ++l)
    {
        float fl = float (l);
        float scale = 5.0 + fl * 6.0;
        float blur = 0.75 - fl * 0.3;
        float2 g = sp * scale + float2 (t * (0.015 + fl * 0.01), t * (0.03 + 0.02 * fl) + drift * (0.4 + fl * 0.3));
        float2 cell = floor (g);
        float h = hash21 (cell + fl * 17.0);
        if (h < 0.82)
            continue;
        float2 o = float2 (hash21 (cell + 3.3 + fl), hash21 (cell + 9.1 + fl)) - 0.5;
        float r = length (fract (g) - 0.5 - o * 0.6);
        float size = 0.05 + 0.10 * blur;
        float disc = 1.0 - smoothstep (size * (1.0 - 0.8 * blur), size, r);
        float rim = exp (-sq ((r - size * 0.9) / (0.01 + 0.01 * blur))) * blur * 0.6;   // aro de bokeh
        float tw = 0.6 + 0.4 * sin (t * (0.5 + h * 2.0) + h * 30.0);
        float e = specAt (S, fract (h * 7.0));
        col += palette (C, U, 0.55 + h * 0.3, pal, hue) * (disc * (0.5 - 0.3 * blur) + rim) * tw * (0.10 + 0.35 * e);
    }
    return col;
}

// Câmara a olhar para o centro: devolve a direção do raio para o píxel sp
float3 kitRay (float3 ro, float3 target, float2 sp, float focal, thread float3& rt, thread float3& up)
{
    float3 fw = normalize (target - ro);
    rt = normalize (cross (fw, float3 (0.0, 1.0, 0.0)));
    up = cross (rt, fw);
    return normalize (fw * focal + rt * sp.x + up * sp.y);
}

// ===========================================================================
// 14 — Mercúrio: metal líquido. Sete gotas de mercúrio cromado orbitam e
//      fundem-se numa só peça; os graves fazem-nas colar mais, cada banda do
//      espetro incha uma gota, os médios ondulam a superfície, os acentos
//      afastam-nas. Reflexos de estúdio, película iridescente, sombra suave
//      num chão escuro e brilhante.
// ===========================================================================
float mercMap (float3 p, thread const float4* B, float k, float t, float ripple)
{
    float d = 1.0e9;
    for (int i = 0; i < 7; ++i)
        d = rpSmin (d, length (p - B[i].xyz) - B[i].w, k);
    d += ripple * sin (p.x * 9.0 + t * 2.1) * sin (p.y * 8.0 - t * 1.7) * sin (p.z * 7.0 + t * 1.3);
    return d;
}

float3 sceneMercury (float2 p, constant float* U, constant float* S, int pal, float hue, constant float4* C)
{
    float t = U[0];
    float beat = U[11] * U[20];
    float bass = U[6];
    float acc = U[28];
    float2 sp = float2 (p.x, -p.y);

    float camA = t * 0.06 + U[17] * 1.2;
    float camP = 0.22 + (U[48] - 0.25) * 0.9;
    float dist = 4.6 - U[16] * 1.0;
    float3 ro = float3 (sin (camA) * cos (camP), sin (camP), cos (camA) * cos (camP)) * dist;
    float3 rt, up;
    float3 rd = kitRay (ro, float3 (0.0, -0.05, 0.0), sp, 1.9, rt, up);

    float4 B[7];
    for (int i = 0; i < 7; ++i)
    {
        float fi = float (i);
        float e = specAt (S, (fi + 0.5) / 7.0);
        float ph = fi * 2.1 + U[27] * 0.7;
        float R = 0.55 + 0.22 * sin (fi * 1.7) + 0.35 * acc;
        B[i] = float4 (sin (t * (0.31 + 0.07 * fi) + ph) * R,
                       cos (t * (0.23 + 0.05 * fi) + ph * 1.3) * R * 0.55,
                       sin (t * (0.29 + 0.04 * fi) + ph * 0.7) * R * 0.8,
                       0.14 + 0.17 * e + 0.05 * beat);
    }
    B[0] = float4 (0.0, 0.0, 0.0, 0.36 + 0.08 * bass + 0.05 * beat);
    float k = 0.17 + 0.17 * bass;
    float ripple = 0.004 + 0.02 * U[7];

    // fundo: estúdio escuro + chão brilhante
    float3 col = kitEnv (rd, U, C, pal, hue) * 0.22;
    const float floorY = -1.05;
    if (rd.y < 0.0)
    {
        float tf = (floorY - ro.y) / rd.y;
        float3 fp = ro + rd * tf;
        float shadow = 1.0;
        for (int i = 0; i < 7; ++i)
        {
            float2 dxz = fp.xz - B[i].xz;
            float hgt = B[i].y - floorY;
            shadow *= 1.0 - 0.75 * exp (-dot (dxz, dxz) / (B[i].w * B[i].w * (1.5 + hgt * 1.2))) * (1.0 - smoothstep (0.0, 2.2, hgt));
        }
        float pool = exp (-dot (fp.xz, fp.xz) * 0.35);
        float3 refl = kitEnv (reflect (rd, float3 (0.0, 1.0, 0.0)), U, C, pal, hue);
        float fres = 0.04 + 0.96 * pow (1.0 - abs (rd.y), 5.0);
        float3 floorC = palette (C, U, 0.02, pal, hue) * 0.05 + palette (C, U, 0.6, pal, hue) * pool * 0.10;
        floorC += refl * fres * 0.35;
        floorC *= shadow;
        col = mix (col, floorC, float3 (exp (-tf * 0.04) * (1.0 - smoothstep (9.0, 16.0, tf))));
    }
    col += kitDust (sp, t, U[25] * 0.2, U, S, C, pal, hue) * 0.7;

    // raymarching dentro de uma esfera envolvente
    float3 oc = ro;
    float bb = dot (oc, rd);
    float disc = bb * bb - (dot (oc, oc) - 2.1 * 2.1);
    if (disc <= 0.0)
        return col;
    float tt = max (0.0, -bb - sqrt (disc));
    float tEnd = -bb + sqrt (disc);
    bool hit = false;
    for (int i = 0; i < 72; ++i)
    {
        float d = mercMap (ro + rd * tt, B, k, t, ripple);
        if (d < 0.0006 * (1.0 + tt))
        {
            hit = true;
            break;
        }
        tt += d * 0.8;
        if (tt > tEnd)
            break;
    }
    if (!hit)
        return col;

    float3 pos = ro + rd * tt;
    const float2 k2 = float2 (1.0, -1.0);
    const float ne = 0.0012;
    float3 n = normalize (k2.xyy * mercMap (pos + k2.xyy * ne, B, k, t, ripple) +
                          k2.yyx * mercMap (pos + k2.yyx * ne, B, k, t, ripple) +
                          k2.yxy * mercMap (pos + k2.yxy * ne, B, k, t, ripple) +
                          k2.xxx * mercMap (pos + k2.xxx * ne, B, k, t, ripple));
    // oclusão ambiente (vales escuros onde as gotas se fundem)
    float ao = 0.0;
    for (int i = 1; i <= 5; ++i)
    {
        float h = 0.03 * float (i);
        ao += (h - mercMap (pos + n * h, B, k, t, ripple)) / exp2 (float (i));
    }
    ao = clamp (1.0 - 3.0 * ao, 0.0, 1.0);

    float3 v = -rd;
    float ndv = max (dot (n, v), 0.0);
    float3 r = reflect (rd, n);
    float3 env = kitEnv (r, U, C, pal, hue);
    // o chão também aparece refletido nas gotas
    if (r.y < 0.0)
        env = mix (env, palette (C, U, 0.02, pal, hue) * 0.05 + palette (C, U, 0.6, pal, hue) * 0.06, float3 (1.0 - smoothstep (-0.3, 0.0, r.y)));
    float3 F0 = mix (float3 (0.9), palette (C, U, 0.5, pal, hue), float3 (0.3));
    float3 F = F0 + (1.0 - F0) * pow (1.0 - ndv, 5.0);
    float3 film = kitThinFilm (ndv, t * 0.03 + U[9] * 0.4, U, C, pal, hue);
    float3 c3 = env * F * mix (float3 (1.0), film, float3 (0.35 + 0.3 * pow (1.0 - ndv, 2.0)));
    c3 *= 0.35 + 0.65 * ao;
    // brilho a pulsar dentro dos vales com cada beat
    c3 += palette (C, U, 0.75, pal, hue) * (1.0 - ao) * beat * 0.8;
    return c3;
}
// 13 — Réptil (refeita na 0.0.11): retrato de um ser reptiliano em 3D.
//      * cabeça de lagarto: focinho comprido, arcadas pesadas, coroa de
//        chifres curvos de marfim, pescoço com placas de armadura e ombros
//      * pele de escamas iridescentes (mudam de cor com o ângulo), luz que
//        atravessa a pele nas bordas, reflexo molhado, sombras suaves e oclusão
//      * olhos de fenda que seguem o rato (ou passeiam e piscam nos beats)
//      * a cabeça abre-se em 4 PÉTALAS (controlo Abertura: 0 fechada · 50%
//        com a música · 100% aberta) e revela um ser de VIDRO com um núcleo
//        de energia a pulsar lá dentro
//      * cenário: halo dourado gravado que roda, raios de luz por trás, aura,
//        nevoeiro em baixo e esporos a flutuar com profundidade
float3 rpEyeSpace (float3 q)
{
    float3 e = q - float3 (0.150, 0.0, 0.325);
    e.xy = rot2 (0.36) * e.xy;
    return e;
}

// mat: 0 pele · 1 olho · 6 chifre
float reptileHead (float3 p, float bass, thread float& eye, thread int& part, bool withBody)
{
    float3 q = float3 (abs (p.x), p.y, p.z);
    part = 0;

    // crânio alongado para trás
    float3 c = p - float3 (0.0, 0.14, -0.20);
    c.yz = rot2 (-0.50) * c.yz;
    float d = rpEllipsoid (c, float3 (0.33, 0.37, 0.60));
    // rosto e focinho comprido de lagarto
    d = rpSmin (d, rpEllipsoid (p - float3 (0.0, -0.10, 0.14), float3 (0.25, 0.27, 0.28)), 0.16);
    d = rpSmin (d, rpEllipsoid (p - float3 (0.0, -0.17, 0.34), float3 (0.15, 0.115, 0.24)), 0.12);
    // mandíbula inferior, um pouco separada
    float jaw = rpEllipsoid (p - float3 (0.0, -0.30, 0.22), float3 (0.17, 0.08, 0.26));
    d = rpSmin (d, jaw, 0.06);
    d = rpSmax (d, -rpEllipsoid (p - float3 (0.0, -0.245, 0.40), float3 (0.14, 0.006, 0.16)), 0.008);   // boca
    // maçãs do rosto e arcadas pesadas
    d = rpSmin (d, rpEllipsoid (q - float3 (0.18, -0.10, 0.16), float3 (0.09, 0.06, 0.13)), 0.07);
    d = rpSmin (d, rpCapsule (q, float3 (0.03, 0.085, 0.40), float3 (0.25, 0.075, 0.22), 0.038), 0.05);
    // quilha central e cristas laterais
    d = rpSmin (d, rpCapsule (q, float3 (0.0, 0.20, 0.25), float3 (0.0, 0.60, -0.32), 0.026), 0.05);
    d = rpSmin (d, rpCapsule (q, float3 (0.09, 0.15, 0.28), float3 (0.17, 0.48, -0.50), 0.024), 0.05);
    // órbitas e narinas
    float3 e = rpEyeSpace (q);
    d = rpSmax (d, -rpEllipsoid (e, float3 (0.15, 0.078, 0.10)), 0.022);
    d = rpSmax (d, -rpEllipsoid (q - float3 (0.045, -0.13, 0.565), float3 (0.012, 0.022, 0.04)), 0.01);

    // pescoço com placas, e ombros
    if (withBody && p.y < -0.10)
    {
        float neck = rpCapsule (p, float3 (0.0, -0.38, -0.10), float3 (0.0, -1.0, -0.14), 0.16);
        neck -= 0.012 * smoothstep (0.3, 1.0, sin (p.y * 34.0)) * smoothstep (-0.05, 0.1, p.z + 0.05);
        d = rpSmin (d, neck, 0.10);
        d = rpSmin (d, rpEllipsoid (p - float3 (0.0, -1.12, -0.14), float3 (0.66, 0.21, 0.32)), 0.24);
    }

    // coroa de chifres curvos (três pares, a varrer para trás)
    if (p.y > 0.0 && p.z < 0.15)
    {
        for (int i = 0; i < 3; ++i)
        {
            float fi = float (i);
            float3 a = float3 (0.11 + 0.06 * fi, 0.42 - 0.13 * fi, -0.28 - 0.12 * fi);
            float3 b = a + float3 (0.07 + 0.06 * fi, 0.24 - 0.07 * fi, -0.26);
            float3 cc = b + float3 (0.01 + 0.05 * fi, 0.10 - 0.08 * fi, -0.26);
            float3 pa = q - a;
            float3 ba = b - a;
            float h = clamp (dot (pa, ba) / dot (ba, ba), 0.0, 1.0);
            float h1 = length (pa - ba * h) - mix (0.05, 0.03, h);
            float3 pb = q - b;
            float3 cb = cc - b;
            float h2 = clamp (dot (pb, cb) / dot (cb, cb), 0.0, 1.0);
            float h2d = length (pb - cb * h2) - mix (0.03, 0.003, h2);
            float horn = min (h1, h2d);
            if (horn < d)
                part = 6;
            d = rpSmin (d, horn, 0.025);
        }
    }

    eye = rpEllipsoid (e + float3 (0.0, 0.0, 0.02), float3 (0.134, 0.068, 0.08));
    if (eye < d)
        part = 1;
    return min (d, eye);
}

// mat: 0 pele · 1 olho · 2 corte · 3 vidro · 4 núcleo · 5 gola · 6 chifre
struct RpHit
{
    float d;
    int mat;
    float3 local;
};

constant float kRpSplitY = 0.20;   // acima dos olhos: a cara abre ao meio, o crânio abre para cima

RpHit reptileMap (float3 p, float open, float bass)
{
    RpHit h;
    h.mat = 0;
    h.local = p;
    const float shell = 0.03;
    float eye;
    int part;

    if (open < 0.002)
    {
        h.d = reptileHead (p, bass, eye, part, true);
        h.mat = part;
        return h;
    }

    // pescoço e ombros ficam no lugar (só a cabeça abre)
    float bodyD = 1.0e9;
    if (p.y < -0.10)
    {
        bodyD = rpCapsule (p, float3 (0.0, -0.42, -0.10), float3 (0.0, -1.0, -0.14), 0.16);
        bodyD -= 0.012 * smoothstep (0.3, 1.0, sin (p.y * 34.0)) * smoothstep (-0.05, 0.1, p.z + 0.05);
        bodyD = rpSmin (bodyD, rpEllipsoid (p - float3 (0.0, -1.12, -0.14), float3 (0.66, 0.21, 0.32)), 0.24);
    }

    // aberta: só se calcula a pétala do quadrante onde o ponto está
    float sx = p.x < 0.0 ? -1.0 : 1.0;
    float sy = p.y < kRpSplitY ? -1.0 : 1.0;
    float3 hp = p - float3 (sx * open * 0.20, sy * open * 0.14, 0.0);
    float3 hinge = float3 (0.0, kRpSplitY, -0.65);
    float3 rel = hp - hinge;
    rel.xz = rot2 (sx * open * 0.55) * rel.xz;
    rel.yz = rot2 (-sy * open * 0.42) * rel.yz;
    hp = rel + hinge;
    float body = reptileHead (hp, bass, eye, part, false);
    float innerWall = -(body + shell);
    float hollow = max (body, innerWall);
    float cut = max (-sx * hp.x, -sy * (hp.y - kRpSplitY));
    float d = max (hollow, cut);
    // nunca saltar para o quadrante vizinho (lá manda outra pétala)
    float guard = min (abs (p.x), abs (p.y - kRpSplitY)) + 0.004;
    h.d = min (d, guard);
    h.mat = (cut > hollow - 0.001 || innerWall > body) ? 2 : part;   // corte e parede de dentro: obsidiana
    h.local = hp;
    if (bodyD < h.d)
    {
        h.d = bodyD;
        h.mat = 0;
        h.local = p;
    }

    // o ser de vidro lá dentro (só se calcula perto dele)
    const float s = 0.72;
    float3 ic = float3 (0.0, -0.02, 0.06 + open * 0.10);
    float3 ip = (p - ic) / s;
    if (length (ip - float3 (0.0, -0.2, -0.1)) < 1.25)
    {
        float ieye;
        int ipart;
        float di = reptileHead (ip, 0.0, ieye, ipart, false) * s;
        if (di < h.d)
        {
            h.d = di;
            h.mat = 3;
            h.local = ip;
        }
    }
    return h;
}

// Escamas hexagonais: distância à junta e id da escama
float rpHexEdge (float2 uv, thread float2& id)
{
    const float2 s = float2 (1.0, 1.7320508);
    float2 a = uv - s * floor (uv / s) - 0.5 * s;
    float2 b = (uv - 0.5 * s) - s * floor ((uv - 0.5 * s) / s) - 0.5 * s;
    float2 gv = dot (a, a) < dot (b, b) ? a : b;
    id = uv - gv;
    float2 g = abs (gv);
    float hexd = max (dot (g, normalize (float2 (1.0, 1.7320508))), g.x);
    return 0.5 - hexd;
}

float3 sceneReptile (float2 p, constant float* U, constant float* S, int pal, float hue, constant float4* C)
{
    float t = U[0];
    float beat = U[11] * U[20];
    float open = clamp (U[50], 0.0, 1.0);
    float bass = U[6];
    float2 sp = float2 (p.x, -p.y);
    float recent = clamp (U[53], 0.0, 1.0);
    float2 mouse = float2 (U[51], -U[52]);

    // --- cenário ----------------------------------------------------------
    float3 col = mix (palette (C, U, 0.02, pal, hue) * 0.05, palette (C, U, 0.25, pal, hue) * 0.10,
                      float3 (smoothstep (-0.6, 0.6, sp.y)));
    float2 hc = sp - float2 (0.0, 0.10);
    float hr = length (hc);
    float ha = atan2 (hc.y, hc.x);
    // aura por trás da cabeça
    col += palette (C, U, 0.62, pal, hue) * exp (-hr * 3.5) * (0.06 + 0.12 * open + 0.10 * bass);
    // raios de luz a sair de trás
    float rays = pow (vnoise (float2 (ha * 7.0, t * 0.12)), 3.0) * 1.6 + pow (vnoise (float2 (ha * 15.0 + 3.0, -t * 0.09)), 4.0);
    col += palette (C, U, 0.70, pal, hue) * rays * smoothstep (0.08, 0.3, hr) * exp (-hr * 2.2) * (0.05 + 0.12 * open + 0.10 * U[4]);
    // halo dourado gravado (anel duplo com runas e marcas que rodam)
    {
        float R = 0.40;
        float ring = exp (-sq ((hr - R) / 0.0035)) + exp (-sq ((hr - R - 0.032) / 0.0025)) * 0.7;
        float ra = ha + t * 0.04;
        float ticks = smoothstep (0.6, 1.0, abs (cos (ra * 36.0))) * step (abs (hr - R - 0.016), 0.012);
        float runes = step (0.55, hash21 (float2 (floor (ra * 24.0 / 6.2831853 * 3.0), 3.0))) *
                      step (abs (hr - R - 0.016), 0.007) * step (0.3, fract (ra * 72.0 / 6.2831853));
        float e = specAt (S, fract (ra / 6.2831853));
        float3 gold = palette (C, U, 0.50, pal, hue);
        col += gold * (ring * (0.35 + 0.6 * e) + ticks * 0.2 + runes * (0.12 + 0.8 * e)) * (0.6 + 0.4 * beat);
    }
    col += kitDust (sp, t, U[25] * 0.1, U, S, C, pal, hue);

    // --- câmara -----------------------------------------------------------
    float yaw = 0.30 * sin (t * 0.12) + U[17] * 0.8 + mouse.x * 0.35 * recent;
    float pitch = (U[48] - 0.25) * 0.9 + 0.05 * sin (t * 0.1) - mouse.y * 0.2 * recent;
    float dist = 3.8 - U[16] * 0.8 - beat * 0.04;
    float3 ro = float3 (0.0, -0.08, dist);
    float3 rd = normalize (float3 (sp, -1.85));
    float3 hro = rpRotX (rpRotY (ro, -yaw), -pitch);
    float3 hrd = rpRotX (rpRotY (rd, -yaw), -pitch);
    hro.y -= sin (t * 0.8) * 0.015 + bass * 0.02;

    const float3 bc = float3 (0.0, -0.25, -0.15);
    float br = 1.45 + 0.45 * open;
    float3 oc = hro - bc;
    float bb = dot (oc, hrd);
    float disc = bb * bb - (dot (oc, oc) - br * br);
    bool hit = false;
    RpHit hh;
    hh.mat = 0;
    hh.local = float3 (0.0);
    float tt = 0.0;
    if (disc > 0.0)
    {
        tt = max (0.0, -bb - sqrt (disc));
        float tEnd = -bb + sqrt (disc);
        for (int i = 0; i < 90; ++i)
        {
            hh = reptileMap (hro + hrd * tt, open, bass);
            if (hh.d < 0.0006 * (1.0 + tt))
            {
                hit = true;
                break;
            }
            tt += hh.d * 0.85;
            if (tt > tEnd)
                break;
        }
    }

    // núcleo de energia (dentro do ser de vidro): brilho visto através do vidro
    const float s = 0.72;
    float3 coreP = float3 (0.0, -0.02, 0.06 + open * 0.10) + float3 (0.0, 0.16, -0.12) * s;
    float3 toCore = coreP - hro;
    float along = dot (toCore, hrd);
    float cd = length (toCore - hrd * along);
    float wake = smoothstep (0.1, 0.6, open);
    float3 coreC = palette (C, U, 0.80, pal, hue);
    float coreGlow = (exp (-sq (cd / 0.04)) * 1.4 + exp (-cd * 22.0) * 0.25) * wake * (0.6 + 1.4 * beat + 0.8 * bass);
    bool coreVisible = !hit || hh.mat == 3 || tt > along;

    // nevoeiro em baixo (à frente de tudo)
    float fog = (1.0 - smoothstep (-0.5, -0.15, sp.y)) * (0.5 + 0.5 * vnoise (float2 (sp.x * 3.0 + t * 0.1, t * 0.05)));
    float3 fogC = palette (C, U, 0.30, pal, hue) * 0.12;

    if (!hit)
    {
        col += coreC * coreGlow * 0.3;
        return mix (col, fogC, float3 (fog * 0.6));
    }

    float3 pos = hro + hrd * tt;
    const float2 k2 = float2 (1.0, -1.0);
    const float ne = 0.0014;
    float3 n = normalize (k2.xyy * reptileMap (pos + k2.xyy * ne, open, bass).d +
                          k2.yyx * reptileMap (pos + k2.yyx * ne, open, bass).d +
                          k2.yxy * reptileMap (pos + k2.yxy * ne, open, bass).d +
                          k2.xxx * reptileMap (pos + k2.xxx * ne, open, bass).d);
    float3 v = -hrd;
    float ndv = max (dot (n, v), 0.0);
    float3 Lk = normalize (float3 (-0.55, 0.70, 0.55));
    float3 lp = hh.local;
    float3 q = float3 (abs (lp.x), lp.y, lp.z);

    // oclusão ambiente
    float ao = 0.0;
    for (int i = 1; i <= 4; ++i)
    {
        float hgt = 0.035 * float (i);
        ao += (hgt - reptileMap (pos + n * hgt, open, bass).d) / exp2 (float (i));
    }
    ao = clamp (1.0 - 2.5 * ao, 0.0, 1.0);
    // sombra suave da luz principal
    float sh = 1.0;
    {
        float st = 0.02;
        for (int i = 0; i < 14; ++i)
        {
            float hgt = reptileMap (pos + Lk * st, open, bass).d;
            sh = min (sh, 8.0 * hgt / st);
            st += clamp (hgt, 0.02, 0.12);
            if (sh < 0.02 || st > 1.2)
                break;
        }
        sh = clamp (sh, 0.0, 1.0);
    }
    float diff = max (dot (n, Lk), 0.0) * sh;
    float fres = pow (1.0 - ndv, 4.0);
    float3 env = kitEnv (reflect (hrd, n), U, C, pal, hue);
    float3 gold = palette (C, U, 0.50, pal, hue);
    float3 rim = palette (C, U, 0.70, pal, hue);

    // olhar
    float sacc = floor (U[24] * 0.5);
    float2 wander = float2 (sin (t * 0.37 + U[27]) * 0.5 + (hash21 (float2 (sacc, 1.3)) - 0.5) * 0.6,
                            cos (t * 0.29) * 0.3 + (hash21 (float2 (sacc, 7.1)) - 0.5) * 0.4);
    float2 look = mix (wander, clamp (mouse * 2.2, float2 (-1.0), float2 (1.0)), float2 (recent));
    float blink = (hash21 (float2 (floor (U[24]), 4.2)) < 0.18) ? smoothstep (0.35, 0.9, U[11]) : 0.0;

    float3 c3;
    if (hh.mat == 0)
    {
        // pele de escamas: maiores no crânio, finas no pescoço
        float2 suv = float2 (atan2 (lp.x, lp.z) * 6.0, lp.y * 19.0) * (lp.y > 0.1 ? 0.85 : 1.2);
        float2 sid;
        float edgeD = rpHexEdge (suv, sid);
        float sh2 = hash21 (sid);
        float seam = 1.0 - smoothstep (0.0, 0.07, edgeD);
        float dome = smoothstep (0.0, 0.35, edgeD);                         // cada escama é abaulada
        float band = specAt (S, fract (sh2 + sid.y * 0.03));
        float3 albedo = palette (C, U, 0.25 + sh2 * 0.05 + q.y * 0.06, pal, hue) * (0.55 + 0.45 * dome);
        float3 film = kitThinFilm (ndv, sh2 * 0.15 + t * 0.02 + U[9] * 0.3, U, C, pal, hue);
        float wrapD = max (dot (n, Lk) * 0.5 + 0.5, 0.0);
        float3 sss = palette (C, U, 0.90, pal, hue) * pow (1.0 - ndv, 2.0) * (0.3 + 0.7 * wrapD) * 0.35;   // luz a atravessar a pele
        c3 = albedo * (0.03 + 0.80 * diff + 0.22 * kitEnv (n, U, C, pal, hue));
        c3 += float3 (1.0) * pow (max (dot (reflect (-Lk, n), v), 0.0), 30.0) * sh * dome * 0.35;   // brilho de cada escama
        c3 += sss;
        c3 += env * (0.04 + 0.6 * fres) * (0.6 + 0.4 * dome);              // pele molhada
        c3 += film * fres * 0.35;                                            // iridescência
        c3 *= 0.35 + 0.65 * ao;
        c3 *= 1.0 - 0.5 * seam;
        c3 += gold * seam * band * band * (1.0 + 1.2 * beat) * 0.9;         // juntas que acendem
        c3 += rim * pow (1.0 - ndv, 3.0) * (0.25 + 0.8 * U[8]);            // luz de recorte
    }
    else if (hh.mat == 6)
    {
        // chifres: marfim polido com anéis e pontas de ouro
        float tip = smoothstep (0.75, 1.05, lp.y - lp.z * 0.45);
        float rings = 0.85 + 0.15 * sin ((lp.y - lp.z) * 60.0);
        float3 ivory = mix (float3 (0.85, 0.80, 0.70), palette (C, U, 0.50, pal, hue), float3 (0.35));
        c3 = ivory * rings * (0.06 + 0.75 * diff + 0.2 * kitEnv (n, U, C, pal, hue));
        c3 += env * (0.05 + 0.6 * pow (1.0 - ndv, 4.0));
        c3 += gold * tip * (0.4 + 0.8 * diff + 0.8 * beat);
        c3 *= 0.45 + 0.55 * ao;
    }
    else if (hh.mat == 2)
    {
        // corte das pétalas: obsidiana com circuitos de luz
        // veias de luz orgânicas (ruído) em vez de uma grelha
        float vn = vnoise (lp.yz * 7.0 + float2 (t * 0.15, 0.0)) + 0.5 * vnoise (lp.xy * 15.0 - t * 0.1);
        float vein = exp (-sq ((vn - 0.75) / 0.035));
        c3 = palette (C, U, 0.02, pal, hue) * 0.12 * (0.3 + diff) + env * 0.08 * (0.2 + fres);
        c3 += rim * vein * (0.15 + 1.2 * U[7] + 0.6 * beat) * open;
    }
    else if (hh.mat == 3)
    {
        // ser de vidro: refração do estúdio, reflexo nas bordas, núcleo por trás
        float3 rf = refract (hrd, n, 0.75);
        float3 inside = kitEnv (rf, U, C, pal, hue) * palette (C, U, 0.62, pal, hue);
        float caust = vnoise (lp.xy * 9.0 + float2 (0.0, t * 0.6)) * vnoise (lp.zy * 7.0 - t * 0.4);
        c3 = inside * 0.08 + env * pow (1.0 - ndv, 3.0) * 1.0;
        c3 += float3 (1.0) * pow (max (dot (reflect (-Lk, n), v), 0.0), 60.0) * 1.5;   // brilho do vidro
        c3 += rim * pow (1.0 - ndv, 5.0) * (0.5 + 1.4 * wake);                    // contorno de vidro
        c3 += rim * caust * caust * (0.2 + 1.2 * U[7]) * wake * 0.6;              // luz a correr por dentro
        // olhos de luz
        float3 ie = rpEyeSpace (q);
        float eyeG = exp (-dot (ie.xy / float2 (0.12, 0.06), ie.xy / float2 (0.12, 0.06)) * 1.5) * step (abs (ie.z), 0.12);
        c3 += coreC * eyeG * (0.25 + 1.3 * wake * (0.6 + beat));
    }
    else
    {
        // olhos: íris luminosa com aro de ouro; pupila em fenda que fecha com o volume
        float3 e = rpEyeSpace (q);
        float2 ep = e.xy / float2 (0.134, 0.068);
        float2 lk = look * float2 (0.32, 0.25);
        if (lp.x < 0.0)
            lk.x = -lk.x;
        float2 d2 = ep - lk;
        float rr = length (d2 * float2 (1.0, 0.75));
        float slitW = mix (0.32, 0.05, clamp (U[4] * 1.6 + beat * 0.5, 0.0, 1.0));
        float pupil = (1.0 - smoothstep (slitW * 0.6, slitW, abs (d2.x))) * (1.0 - smoothstep (0.75, 0.95, abs (d2.y)));
        float rays2 = 0.85 + 0.15 * sin (atan2 (d2.y, d2.x) * 26.0);
        float3 iris = palette (C, U, 0.75 + rr * 0.06, pal, hue) * (1.1 - 0.75 * rr) * rays2;
        iris += gold * exp (-sq ((rr - 0.95) / 0.12)) * 0.7;
        c3 = iris * (0.7 + 0.6 * U[4] + 0.5 * beat) * (1.0 - pupil * 0.97) * (1.0 - 0.6 * smoothstep (0.7, 1.0, rr));
        c3 += env * (0.1 + 0.9 * pow (1.0 - ndv, 2.0)) * 0.6;            // córnea molhada
        if (abs (ep.y) > 1.0 - blink * 1.05)
            c3 = palette (C, U, 0.25, pal, hue) * (0.1 + 0.6 * diff);
    }

    if (coreVisible)
        c3 += coreC * coreGlow * (hh.mat == 3 ? 0.7 : 0.2);
    float fade = smoothstep (-1.32, -0.95, lp.y);
    col = mix (col, c3, float3 (fade));
    return mix (col, fogC, float3 (fog * 0.6));
}

// ===========================================================================
// 15 — Giroscópio: uma esfera armilar de ouro. Quatro anéis com marcas
//      gravadas giram em eixos diferentes à volta de um núcleo de plasma que
//      é a única luz da cena (as faces de dentro dos anéis acendem-se, com
//      sombras suaves). Cada anel tem um fio de luz embutido que corre com o
//      espetro; três pequenos planetas viajam nos anéis. Os graves aceleram o
//      giro e incham o núcleo, os beats acendem-no, os acentos baralham os eixos.
// ===========================================================================
struct GyroHit
{
    float d;
    int mat;       // 0..3 anel · 4 núcleo · 5 planeta
    float3 local;  // ponto nas coordenadas do anel atingido
};

float3 gyroLocal (float3 p, int i, float t, float spin, float seed)
{
    float fi = float (i);
    float a = t * (0.23 + 0.11 * fi) * (i % 2 == 0 ? 1.0 : -1.0) + spin * (1.0 + 0.4 * fi) + seed * (0.7 + fi);
    float b = t * (0.17 - 0.03 * fi) + fi * 0.9 + seed * 0.5;
    float3 q = rpRotX (p, a);
    q = rpRotY (q, b);
    q = float3 (q.x, q.y * cos (fi * 0.8) - q.z * sin (fi * 0.8), q.y * sin (fi * 0.8) + q.z * cos (fi * 0.8));
    return q;
}

float gyroRing (float3 q, float R, float h)
{
    float2 d2 = float2 (length (q.xz) - R, q.y);
    float2 w = abs (d2) - float2 (0.03, h);
    float d = length (max (w, float2 (0.0))) + min (max (w.x, w.y), 0.0) - 0.004;
    // marcas gravadas (relevo) de 10 em 10 graus
    float a = atan2 (q.z, q.x);
    float tick = smoothstep (0.92, 1.0, abs (cos (a * 18.0)));
    return d - tick * 0.0025;
}

GyroHit gyroMap (float3 p, float t, float spin, float seed, float coreR)
{
    GyroHit h;
    h.d = 1.0e9;
    h.mat = 0;
    h.local = p;
    for (int i = 0; i < 4; ++i)
    {
        float fi = float (i);
        float R = 1.05 - 0.17 * fi;
        float3 q = gyroLocal (p, i, t, spin, seed);
        float d = gyroRing (q, R, 0.085 - 0.012 * fi);
        if (d < h.d)
        {
            h.d = d;
            h.mat = i;
            h.local = q;
        }
        // planetas nos anéis 0, 1 e 2
        if (i < 3)
        {
            float ph = t * (0.4 + 0.15 * fi) + fi * 2.0;
            float3 pc = float3 (cos (ph) * R, 0.0, sin (ph) * R);
            float dp = length (q - pc) - (0.06 - 0.01 * fi);
            if (dp < h.d)
            {
                h.d = dp;
                h.mat = 5;
                h.local = q - pc;
            }
        }
    }
    // núcleo de plasma (com a superfície a ferver)
    float n = vnoise (p.xy * 6.0 + t * 0.7) + vnoise (p.yz * 6.0 - t * 0.5);
    float dc = length (p) - coreR - (n - 1.0) * 0.025;
    if (dc < h.d)
    {
        h.d = dc;
        h.mat = 4;
        h.local = p;
    }
    return h;
}

float3 sceneGyro (float2 p, constant float* U, constant float* S, int pal, float hue, constant float4* C)
{
    float t = U[0];
    float beat = U[11] * U[20];
    float bass = U[6];
    float2 sp = float2 (p.x, -p.y);
    float spin = U[25] * 0.6;                      // fase dos graves: os graves aceleram o giro
    float seed = U[27];
    float coreR = 0.22 + 0.06 * bass + 0.04 * beat;

    float camA = t * 0.05 + U[17] * 1.2;
    float camP = 0.15 + (U[48] - 0.25) * 0.9;
    float dist = 4.9 - U[16] * 1.0;
    float3 ro = float3 (sin (camA) * cos (camP), sin (camP), cos (camA) * cos (camP)) * dist;
    float3 rt, up;
    float3 rd = kitRay (ro, float3 (0.0), sp, 1.9, rt, up);

    float3 coreCol = palette (C, U, 0.78 + 0.05 * sin (t * 0.3), pal, hue);
    float3 col = kitEnv (rd, U, C, pal, hue) * 0.12;
    col += kitDust (sp, t, U[25] * 0.1, U, S, C, pal, hue) * 0.6;

    float bb = dot (ro, rd);
    float disc = bb * bb - (dot (ro, ro) - 1.25 * 1.25);
    float glow = 0.0;
    bool hit = false;
    GyroHit hh;
    hh.mat = 0;
    hh.local = float3 (0.0);
    float tt = 0.0;
    if (disc > 0.0)
    {
        tt = max (0.0, -bb - sqrt (disc));
        float tEnd = -bb + sqrt (disc);
        for (int i = 0; i < 80; ++i)
        {
            float3 pos = ro + rd * tt;
            hh = gyroMap (pos, t, spin, seed, coreR);
            glow += exp (-max (length (pos) - coreR, 0.0) * 7.0) * 0.022;
            if (hh.d < 0.0005 * (1.0 + tt))
            {
                hit = true;
                break;
            }
            tt += hh.d * 0.85;
            if (tt > tEnd)
                break;
        }
    }
    // halo do núcleo (luz no ar)
    float closest = length (cross (rd, -ro));     // distância do raio ao centro
    float halo = exp (-closest * 3.5) * 0.18 + exp (-closest * 12.0) * 0.35;
    if (hit)
        halo *= step (dot (-ro, rd), tt);          // o halo só aparece se o centro estiver à frente do ponto atingido
    col += coreCol * (glow * (0.6 + U[4]) + halo * (0.5 + 0.8 * beat + 0.6 * bass));

    if (!hit)
        return col;

    float3 pos = ro + rd * tt;
    const float2 k2 = float2 (1.0, -1.0);
    const float ne = 0.001;
    float3 n = normalize (k2.xyy * gyroMap (pos + k2.xyy * ne, t, spin, seed, coreR).d +
                          k2.yyx * gyroMap (pos + k2.yyx * ne, t, spin, seed, coreR).d +
                          k2.yxy * gyroMap (pos + k2.yxy * ne, t, spin, seed, coreR).d +
                          k2.xxx * gyroMap (pos + k2.xxx * ne, t, spin, seed, coreR).d);
    float3 v = -rd;
    float ndv = max (dot (n, v), 0.0);

    if (hh.mat == 4)
    {
        // núcleo: plasma a ferver, branco no centro
        float n1 = vnoise (pos.xy * 9.0 + t * 1.3) * vnoise (pos.zy * 7.0 - t);
        float3 c3 = mix (coreCol, float3 (1.0), float3 (0.15 + 0.45 * n1 * n1));
        c3 *= 0.55 + 1.2 * beat + 0.7 * n1 + 1.0 * pow (1.0 - ndv, 2.0);
        return col + c3;
    }

    // luz do núcleo: vem do centro, com sombra suave (os outros anéis tapam-na)
    float3 L = normalize (-pos);
    float distL = length (pos);
    float sh = 1.0;
    {
        float st = 0.03;
        for (int i = 0; i < 14; ++i)
        {
            float3 sp3 = pos + L * st;
            float h = gyroMap (sp3, t, spin, seed, coreR).d;
            if (st > distL - coreR - 0.02)
                break;
            sh = min (sh, 10.0 * h / st);
            st += clamp (h, 0.02, 0.15);
            if (sh < 0.01)
                break;
        }
        sh = clamp (sh, 0.0, 1.0);
    }
    float diff = max (dot (n, L), 0.0);
    float atten = (1.4 + 2.0 * beat + bass) / (1.0 + distL * distL * 2.5);
    float specC = pow (max (dot (reflect (-L, n), v), 0.0), 40.0);

    float3 gold = palette (C, U, 0.50, pal, hue);
    float3 F0 = (hh.mat == 5) ? palette (C, U, 0.25, pal, hue) : gold;
    float3 F = F0 + (1.0 - F0) * pow (1.0 - ndv, 5.0);
    float3 env = kitEnv (reflect (rd, n), U, C, pal, hue);
    // luz de estúdio fraca (para o metal não ficar preto onde não reflete nada)
    float3 Lk = normalize (float3 (-0.55, 0.75, 0.45));
    float keyD = max (dot (n, Lk), 0.0);
    float3 c3 = env * F * 0.6;
    c3 += F0 * (kitEnv (n, U, C, pal, hue) * 0.8 + 0.06 + 0.25 * keyD);   // metal escovado: luz difusa
    c3 += coreCol * F0 * (diff * 1.1 + specC * 2.0) * atten * sh;

    if (hh.mat < 4)
    {
        // fio de luz embutido a meio da face de fora do anel
        float3 q = hh.local;
        float fi = float (hh.mat);
        float h = 0.085 - 0.012 * fi;
        float a = atan2 (q.z, q.x);
        float outer = smoothstep (0.0, 0.01, length (q.xz) - (1.05 - 0.17 * fi));
        float inlay = exp (-sq (q.y / (h * 0.12))) * outer;
        float e = specAt (S, fract (a / 6.2831853 + t * 0.05 + fi * 0.13));
        float run = 0.5 + 0.5 * sin (a * 6.0 - t * (2.0 + fi) + fi);
        c3 += palette (C, U, 0.75 + fi * 0.05, pal, hue) * inlay * (0.7 + 2.4 * e * e + 0.8 * run * U[7]);
    }
    return c3;
}
// ===========================================================================
// 16 — Medusa: uma alforreca bioluminescente no fundo do mar. O sino é
//      translúcido (brilha nas bordas, com nervuras e pontos de luz no rebordo
//      ondulado) e deixa ver os quatro órgãos luminosos lá dentro. Cada beat é
//      uma contração: o sino aperta-se, empurra-se para cima e os tentáculos
//      ondulam atrás. Por baixo, braços orais em fita e tentáculos finíssimos
//      que acendem com os agudos. À volta: raios de luz que descem da
//      superfície, neve marinha a cair com profundidade e duas medusas ao longe.
// ===========================================================================
float jellyMap (float3 p, float pulse, float t)
{
    float r = length (p.xz);
    float ang = atan2 (p.z, p.x);
    float sq1 = 1.0 - 0.16 * pulse;
    float3 rad = float3 (0.62 * sq1, 0.40 * (1.0 + 0.14 * pulse), 0.62 * sq1);
    float outer = rpEllipsoid (p, rad);
    float inner = rpEllipsoid (p - float3 (0.0, -0.10, 0.0), rad * float3 (0.90, 0.80, 0.90));
    float d = max (outer, -inner);
    // rebordo ondulado (franja)
    float rimY = -0.05 + 0.035 * sin (ang * 8.0 + t * 1.5) * smoothstep (0.2, 0.6, r);
    d = max (d, rimY - p.y);
    // nervuras radiais
    d -= 0.006 * cos (ang * 16.0) * smoothstep (-0.05, 0.25, p.y);
    return d;
}

// Projeta um ponto 3D no ecrã (mesmo espaço que sp); w = profundidade
float2 jellyProject (float3 P, float3 ro, float3 rt, float3 up, float3 fw, float focal, thread float& w)
{
    float3 d = P - ro;
    w = dot (d, fw);
    return float2 (dot (d, rt), dot (d, up)) * focal / max (w, 0.01);
}

// Uma medusa pequena, ao longe, desenhada só em 2D (glow)
float3 jellyFar (float2 sp, float2 c, float s, float t, float ph, float3 tint)
{
    float2 q = (sp - c) / s;
    float bell = exp (-sq ((length (q * float2 (1.0, 1.5) - float2 (0.0, 0.05)) - 0.5) / 0.08)) * smoothstep (-0.12, 0.0, q.y);
    float body = exp (-dot (q, q) * 9.0) * 0.25 * smoothstep (-0.2, 0.0, q.y);
    float tent = 0.0;
    for (int i = 0; i < 5; ++i)
    {
        float fi = float (i);
        float x0 = (fi - 2.0) * 0.18;
        float y = -q.y;
        float x = x0 + 0.08 * sin (y * 6.0 - t * 2.0 + fi + ph) * y;
        tent += exp (-sq ((q.x - x) / 0.025)) * smoothstep (-0.02, 0.05, y) * (1.0 - smoothstep (0.0, 2.2, y));
    }
    return tint * (bell * 0.8 + body + tent * 0.35);
}

float3 sceneJelly (float2 p, constant float* U, constant float* S, int pal, float hue, constant float4* C)
{
    float t = U[0];
    float beat = U[11] * U[20];
    float bass = U[6];
    float high = U[8];
    float2 sp = float2 (p.x, -p.y);
    // contração: o pulso do beat com uma "respiração" lenta por baixo
    float pulse = clamp (beat * 1.2 + 0.25 * (0.5 + 0.5 * sin (t * 1.3)), 0.0, 1.0);
    float rise = 0.10 * sin (t * 0.21) + 0.10 * beat + 0.05 * U[25] * 0.0;

    // água: azul profundo que clareia para a superfície
    float3 deep = palette (C, U, 0.02, pal, hue) * 0.06;
    float3 shallow = palette (C, U, 0.30, pal, hue) * 0.16;
    float3 col = mix (deep, shallow, float3 (smoothstep (-0.6, 0.9, sp.y)));
    // raios de luz a descer da superfície
    float rays = vnoise (float2 (sp.x * 4.0 + sp.y * 1.2, t * 0.15)) * vnoise (float2 (sp.x * 9.0 - sp.y * 0.8, t * 0.11 + 4.0));
    col += shallow * rays * smoothstep (-0.5, 0.6, sp.y) * 1.6;
    // cáusticas na superfície (em cima)
    float caus = vnoise (sp * 14.0 + float2 (t * 0.4, t * 0.25)) * vnoise (sp * 11.0 - float2 (t * 0.3, 0.0));
    col += shallow * caus * smoothstep (0.25, 0.55, sp.y) * 1.2;
    // medusas ao longe
    float3 tintFar = palette (C, U, 0.75, pal, hue) * 0.25;
    col += jellyFar (sp, float2 (-0.36 + 0.03 * sin (t * 0.1), 0.18 + 0.05 * sin (t * 0.17)), 0.10, t, 1.0, tintFar);
    col += jellyFar (sp, float2 (0.40, -0.05 + 0.04 * sin (t * 0.13 + 2.0)), 0.07, t, 3.0, tintFar * 0.8);
    // neve marinha
    col += kitDust (sp, t * 0.6, -t * 0.08, U, S, C, pal, hue) * 0.8;

    // câmara
    float camA = 0.25 * sin (t * 0.05) + U[17] * 1.0;
    float camP = 0.30 + (U[48] - 0.25) * 0.8;
    float dist = 4.6 - U[16] * 0.9;
    float3 ro = float3 (sin (camA) * cos (camP), sin (camP), cos (camA) * cos (camP)) * dist;
    float3 rt, up;
    const float focal = 1.8;
    float3 rd = kitRay (ro, float3 (0.0, -0.62, 0.0), sp, focal, rt, up);
    float3 fw = normalize (float3 (0.0, -0.62, 0.0) - ro);
    float3 jc = float3 (0.0, -0.02 + rise, 0.0);    // centro do sino
    float3 glowC = palette (C, U, 0.75, pal, hue);
    float3 bodyC = palette (C, U, 0.55, pal, hue);

    // tentáculos e braços orais (2D, a partir de pontos 3D projetados)
    float3 tentCol = float3 (0.0);
    {
        float w0;
        float2 cTop = jellyProject (jc + float3 (0.0, -0.08, 0.0), ro, rt, up, fw, focal, w0);
        float unit = focal / max (w0, 0.01);       // tamanho de 1 unidade no ecrã
        // braços orais: 4 fitas largas e onduladas debaixo do centro
        for (int i = 0; i < 4; ++i)
        {
            float fi = float (i);
            float y = (cTop.y - sp.y) / unit;       // 0 = debaixo do sino, cresce para baixo
            if (y < 0.0 || y > 1.4)
                continue;
            float x = (fi - 1.5) * 0.06 + 0.07 * sin (y * 5.0 - t * 1.6 + fi * 1.7) * (0.3 + y) + 0.05 * pulse * y;
            float wdt = (0.045 + 0.03 * sin (y * 13.0 + fi + t)) * (1.0 - y / 1.6);
            float dx = (sp.x - cTop.x) / unit - x;
            float rib = exp (-sq (dx / max (wdt, 0.005)));
            float frill = 0.6 + 0.4 * sin (y * 40.0 + dx * 60.0 + t * 3.0);
            tentCol += bodyC * rib * frill * (1.0 - smoothstep (0.6, 1.4, y)) * 0.35;
        }
        // tentáculos: 14 fios finos a partir do rebordo
        float sqz = 1.0 - 0.16 * pulse;
        for (int i = 0; i < 14; ++i)
        {
            float fi = float (i);
            float a = fi / 14.0 * 6.2831853 + t * 0.05;
            float3 base = jc + float3 (cos (a) * 0.58 * sqz, -0.06, sin (a) * 0.58 * sqz);
            float wb;
            float2 b2 = jellyProject (base, ro, rt, up, fw, focal, wb);
            float u2 = focal / max (wb, 0.01);
            float y = (b2.y - sp.y) / u2;
            if (y < 0.0 || y > 2.2)
                continue;
            float lag = y * 1.6;                     // a onda chega mais tarde às pontas
            float x = 0.09 * sin (y * 3.5 - t * 1.8 + fi * 0.9) * y + 0.12 * pulse * sin (a) * y * (1.0 - 0.3 * lag);
            float dx = (sp.x - b2.x) / u2 - x;
            float e = specAt (S, fract (fi / 14.0 + 0.1));
            float line = exp (-sq (dx / 0.008)) * (1.0 - smoothstep (0.8, 2.2, y));
            float beads = 0.6 + 0.4 * sin (y * 50.0 - t * 4.0 + fi);
            // os de trás ficam mais escuros
            float back = (sin (a) * sin (camA) + cos (a) * cos (camA)) < 0.0 ? 0.5 : 1.0;
            tentCol += glowC * line * beads * (0.25 + 1.4 * e * high + 0.4 * beat) * back;
        }
    }
    col += tentCol;

    // sino (raymarching)
    float3 oc = ro - jc;
    float bb = dot (oc, rd);
    float disc = bb * bb - (dot (oc, oc) - 0.8 * 0.8);
    if (disc <= 0.0)
        return col;
    float tt = max (0.0, -bb - sqrt (disc));
    float tEnd = -bb + sqrt (disc);
    bool hit = false;
    for (int i = 0; i < 64; ++i)
    {
        float d = jellyMap (ro + rd * tt - jc, pulse, t);
        if (d < 0.0006 * (1.0 + tt))
        {
            hit = true;
            break;
        }
        tt += d * 0.8;
        if (tt > tEnd)
            break;
    }
    // órgãos: quatro lóbulos luminosos dentro do sino (vistos através dele)
    float organs = 0.0;
    for (int j = 0; j < 4; ++j)
    {
        float a = float (j) * 1.5707963 + 0.4 + t * 0.05;
        float3 oc2 = jc + float3 (cos (a) * 0.20, 0.10, sin (a) * 0.20) - ro;
        float along = dot (oc2, rd);
        float dl = length (oc2 - rd * along);
        organs += exp (-sq (dl / 0.045)) * step (0.0, along);
    }
    float3 organC = palette (C, U, 0.85, pal, hue) * organs * (0.18 + 0.5 * beat + 0.4 * bass);

    if (!hit)
        return col + organC * 0.35;

    float3 pos = ro + rd * tt - jc;
    const float2 k2 = float2 (1.0, -1.0);
    const float ne = 0.0015;
    float3 n = normalize (k2.xyy * jellyMap (pos + k2.xyy * ne, pulse, t) +
                          k2.yyx * jellyMap (pos + k2.yyx * ne, pulse, t) +
                          k2.yxy * jellyMap (pos + k2.yxy * ne, pulse, t) +
                          k2.xxx * jellyMap (pos + k2.xxx * ne, pulse, t));
    float3 v = -rd;
    float ndv = abs (dot (n, v));
    float fres = pow (1.0 - ndv, 2.5);
    float ang = atan2 (pos.z, pos.x);
    float r = length (pos.xz);
    float ribs = 0.5 + 0.5 * cos (ang * 16.0);
    // pontos de luz no rebordo, a correr à volta com os agudos
    float spots = exp (-sq ((pos.y - (-0.03)) / 0.03)) * smoothstep (0.85, 1.0, 0.5 + 0.5 * cos (ang * 24.0 - t * 2.0)) * (0.5 + 2.0 * high);
    float3 c3 = glowC * fres * (1.0 + 0.8 * beat);                              // bordas a brilhar
    c3 += bodyC * (0.08 + 0.10 * ribs * smoothstep (0.0, 0.3, pos.y));          // corpo translúcido
    c3 += glowC * ribs * exp (-sq ((r - 0.5) / 0.12)) * 0.12;
    c3 += float3 (1.0) * spots;
    c3 += kitEnv (reflect (rd, n), U, C, pal, hue) * 0.12 * fres;              // reflexo molhado
    // translúcido: o que está atrás (tentáculos, água, órgãos) vê-se através
    return mix (col, c3, float3 (0.55 + 0.35 * fres)) + organC;
}
// Escolhe a cena pelo número
float3 sceneColor (int scene, float2 uv, float2 p, float aspect,
                   constant float* U, constant float* S, constant float* W, constant float* P,
                   constant float4* R, constant float4* C, int pal, float hue,
                   texture2d<float> img, sampler smp, constant float4* V)
{
    // 0.0.9: 13 cenas (saíram Grelha, Onda, Raiz, Tinta e Flor da Vida)
    if (scene == 0) return sceneTunnel (p, U, S, pal, hue, C);
    if (scene == 1) return sceneNebula (p, U, pal, hue, C);
    if (scene == 2) return sceneOrbit (p, U, S, P, pal, hue, C);
    if (scene == 3) return sceneTide (p, U, R, pal, hue, C);
    if (scene == 4) return sceneGlass (p, U, S, pal, hue, C);
    if (scene == 5) return scenePollen (p, U, S, pal, hue, C);
    if (scene == 9) return sceneImage (uv, p, aspect, U, S, img, smp, pal, hue, C);
    if (scene == 12) return sceneTemple (p, U, S, pal, hue, C);
    if (scene == 13) return sceneReptile (p, U, S, pal, hue, C);
    if (scene == 14) return sceneMercury (p, U, S, pal, hue, C);
    if (scene == 15) return sceneGyro (p, U, S, pal, hue, C);
    if (scene >= 16) return sceneJelly (p, U, S, pal, hue, C);

    // geometria sagrada: inclinação 3D (U[48]) e estilo do traço (U[47])
    float2 tp = tiltPlane (p, U[48]);
    float3 g;
    if (scene == 6)      g = scenePlatonic (p, U, S, pal, hue, C, V);   // já é 3D
    else if (scene == 7) g = sceneYantra (tp, U, S, pal, hue, C);
    else if (scene == 8) g = sceneGolden (tp, U, S, pal, hue, C);
    else if (scene == 10) g = sceneMetatron (tp, U, S, pal, hue, C);
    else                 g = sceneTorus (tp, U, S, pal, hue, C);
    // fundo: anéis concêntricos ténues e raios finos (como as linhas de um
    // mostrador) dão profundidade ao vazio sem competir com a figura
    float br = length (tp);
    float rings = exp (-sq ((fract (br * 9.0 - U[0] * 0.05) - 0.5) / 0.04)) * 0.018;
    float spokes = exp (-sq (sin (atan2 (tp.y, tp.x) * 12.0) / 0.03)) * 0.012 * smoothstep (0.05, 0.3, br);
    g += palette (C, U, 0.6, pal, hue) * (rings + spokes) * (0.4 + U[4]) * smoothstep (0.9, 0.2, length (p));
    return styleFinish (g, tp, U);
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
                             constant float4* K [[buffer (6)]],
                             constant float4* V [[buffer (7)]])
{
    float t = U[0];
    float dt = clamp (U[1], 0.0, 0.1);
    float aspect = U[2] / max (U[3], 1.0);
    float frameScale = max (dt * 60.0, 0.01); // movimento igual a 30, 60 ou 120 fps

    float2 uv = in.uv;
    float2 p = (uv - 0.5) * float2 (aspect, 1.0);

    // --- transformação do frame anterior -----------------------------------
    // Nas cenas Imagem e Réptil o movimento do feedback é muito mais suave,
    // para a imagem/cabeça não "escorrer" (U[49] = quanto dessas cenas está visível)
    float calm = 1.0 - 0.9 * clamp (U[49], 0.0, 1.0);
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

    // nas cenas com um objeto 3D (e na Imagem) o rasto é curto: o objeto fica nítido
    float keep = pow (max (0.985 * clamp (U[15], 0.0, 1.0) * (1.0 - 0.75 * clamp (U[49], 0.0, 1.0)), 0.0001), frameScale);
    prev *= keep;
    prev = max (hueRotate (prev, 0.0025 * frameScale * (0.4 + U[9]) * calm), float3 (0.0));

    // --- tinta nova da cena -------------------------------------------------
    int scene = int (U[12] + 0.5);
    int pal = int (U[13] + 0.5);
    float hue = U[21];
    float3 add = sceneColor (scene, uv, p, aspect, U, S, W, P, R, C, pal, hue, imgTex, smp, V);
    // transição de look: as duas cenas desenham ao mesmo tempo e misturam-se
    float sceneMix = U[36];
    if (sceneMix > 0.001)
    {
        float3 addB = sceneColor (int (U[35] + 0.5), uv, p, aspect, U, S, W, P, R, C, pal, hue, imgTex, smp, V);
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

    // Bloom: as luzes fortes espalham um brilho suave à volta (U[54] = quantidade)
    float bloomAmt = clamp (U[54], 0.0, 1.0);
    if (bloomAmt > 0.001)
    {
        float3 bl = float3 (0.0);
        float wsum = 0.0;
        for (int i = 0; i < 20; ++i)
        {
            float fi = float (i);
            float rr = sqrt ((fi + 0.5) / 20.0);
            float a = fi * 2.39996323;
            float2 o = float2 (cos (a), sin (a)) * rr;
            float3 s1 = src.sample (smp, uv + o * float2 (0.022 / aspect, 0.022)).rgb;
            float3 s2 = src.sample (smp, uv + o * float2 (0.075 / aspect, 0.075)).rgb;
            float wgt = 1.0 - rr * 0.6;
            bl += (max (s1 - 0.55, float3 (0.0)) + max (s2 - 0.45, float3 (0.0)) * 0.7) * wgt;
            wsum += wgt;
        }
        c += bl / wsum * bloomAmt * 1.6;
    }

    // tonemap de cinema (ACES), vinheta e flash
    float exposure = 0.4 + U[22] * 2.2;
    {
        float3 x = c * exposure * 0.62;
        c = clamp ((x * (2.51 * x + 0.03)) / (x * (2.43 * x + 0.59) + 0.14), float3 (0.0), float3 (1.0));
    }

    // Dupla exposição: um instante anterior, maior e rodado, em "screen"
    if (lens == 4 && amount > 0.001)
    {
        float2 gp = (in.uv - 0.5) * float2 (aspect, 1.0);
        gp = rot2 (0.35 * sin (U[0] * 0.07) + 0.2) * gp / (1.15 + 0.1 * sin (U[0] * 0.05));
        float2 guv = gp / float2 (aspect, 1.0) + 0.5;
        float3 gx = ghost.sample (smp, guv).rgb * exposure * 0.62;
        float3 gc = clamp ((gx * (2.51 * gx + 0.03)) / (gx * (2.43 * gx + 0.59) + 0.14), float3 (0.0), float3 (1.0));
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

    // pontilhado finíssimo: evita "degraus" nos gradientes escuros
    c += (hash21 (in.uv * float2 (U[2], U[3]) + U[34]) - 0.5) / 255.0;
    return float4 (clamp (c, float3 (0.0), float3 (1.0)), 1.0);
}
