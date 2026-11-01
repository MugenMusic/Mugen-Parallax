// =============================================================================
//  Mugen Visualizer — shaders Metal (GPU)                    Made by Mugen
//
//  0.0.13: um motor só de cenas 3D (raymarching, luz de estúdio, reflexos,
//  sombras suaves, nevoeiro, profundidade):
//     0 Nagasaki   lago japonês ao anoitecer, torii, lanternas, sakura
//     1 Gaia       a Mãe Terra viva vista do espaço
//     2 Draco      dragão biomecânico sintético num vazio de néon
//     3 Imagem     a tua imagem: 5 efeitos líquidos (Mármore, Arrasto, Derreter,
//                  Redemoinho, Cromado) e 4 em 3D (Relevo, Janela, Túnel, Esfera)
//     4 Astra      (0.0.15) voo por um campo de estrelas com dispersão cromática
//  0.0.15: o Draco tem 4 formas; todas as cenas ouvem kick, percussão, hi-hats,
//  melodia e efeitos; o feedback deixou de fazer zoom nas cenas 3D (tremia).
//
//  Passo 1 (mv_feedback): desenha a cena numa textura HDR, com um pouco de
//  rasto do frame anterior. Passo 2 (mv_post): simetria, glitch, lentes,
//  bloom, tonemap de cinema (ACES), vinheta e grão.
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
//   39 número de pontos do pincel 40 proporção da imagem 41 efeito de imagem
//   42 há imagem 43 peso da cena Imagem 44 ângulo da imagem 45 zoom da imagem
//   46 Tingir 47 (livre) 48 inclinação 49 calma do feedback
//   50 percussão 51 hi-hats 52 melodia 53 efeitos ("ar")   (0.0.15)
//   54 bloom 55 desempenho (0 Eco · 1 Equilibrado · 2 Máximo)
//   56..63 imagem líquida: velocidade, escala, detalhe, fluidez, contraste,
//          mistura, espelho, tempo do fluxo
//   64 Draco forma A 65 Draco forma B 66 metamorfose (0..1) 67 semente da percussão
//   68 Astra densidade 69 Astra dispersão 70 Astra velocidade 71 Astra distância voada
//   72 ângulo de rolar (0.0.16; integrado pelo renderer) 73 simetria de destino
//   74 progresso da mudança de simetria (0.0.18) 75 efeito de imagem de destino (0.0.18)
//  buffers: 1 64 bandas · 2 forma de onda · 3 picos · 4 ondulações · 5 cores
//           da paleta Personalizada · 6 pincel · 7 (livre)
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

// Distância de um ponto a um segmento (pincel)
float segDist (float2 p, float2 a, float2 b)
{
    float2 pa = p - a;
    float2 ba = b - a;
    float h = clamp (dot (pa, ba) / max (dot (ba, ba), 1.0e-8), 0.0, 1.0);
    return length (pa - ba * h);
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
        float m = 1.0 - smoothstep (w * 0.3, w, segDist (p, a, b));
        col = max (col, palette (C, U, k1.x * 0.5 + U[0] * 0.02, pal, hue) * m * 1.4);
    }
    return col;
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
//  partilhado pelas cenas 3D (Mercúrio, Giroscópio, e as que vierem)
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
//  0 — NAGASAKI
//  Um lago ao anoitecer. A câmara desliza devagar sobre a água por uma fila
//  infinita de torii lacados de vermelho, com o topo preto. Lanternas de papel
//  flutuam no lago (tōrō nagashi) e acendem com o espetro; cada beat abre
//  ondas na água; o espelho de água reflete tudo. Ao fundo: lua grande,
//  montanhas em camadas de bruma, um pagode no monte, e pétalas de sakura a
//  cair em 3 profundidades (mais pétalas com os agudos, uma rajada em cada
//  acento). Os graves empurram a câmara; os médios acendem o ouro dos torii.
// ===========================================================================
float rpBox (float3 p, float3 b)
{
    float3 q = abs (p) - b;
    return length (max (q, float3 (0.0))) + min (max (q.x, max (q.y, q.z)), 0.0);
}

constant float kToriiGap = 3.2;     // distância entre torii

// Um torii em coordenadas locais (base na água, y para cima). mat: 0 laca · 1 preto
float toriiSDF (float3 p, thread int& mat)
{
    float ax = abs (p.x);
    // pilares ligeiramente cónicos e inclinados para dentro
    float r = 0.078 - 0.014 * clamp (p.y / 1.6, 0.0, 1.0);
    float px = ax - (0.64 - 0.035 * p.y);
    float pillar = max (length (float2 (px, p.z)) - r, abs (p.y - 0.70) - 0.92);
    // anel preto na base dos pilares
    float foot = max (length (float2 (px, p.z)) - (r + 0.012), abs (p.y - 0.02) - 0.16);
    // nuki (barra de baixo, atravessa os pilares)
    float nuki = rpBox (p - float3 (0.0, 1.24, 0.0), float3 (0.80, 0.042, 0.038));
    // shimaki + kasagi (topo curvo, pontas a subir)
    float bend = sq (p.x / 1.0);
    float shimaki = rpBox (p - float3 (0.0, 1.47 + 0.05 * bend, 0.0), float3 (0.90, 0.036, 0.055));
    float kasagi = rpBox (p - float3 (0.0, 1.565 + 0.085 * bend, 0.0), float3 (1.02, 0.042, 0.075)) - 0.006;
    // gakuzuka (peça central entre as barras)
    float gaku = rpBox (p - float3 (0.0, 1.355, 0.0), float3 (0.055, 0.075, 0.03));
    float red = min (min (pillar, nuki), min (shimaki, gaku));
    float black = min (kasagi, foot);
    mat = black < red ? 1 : 0;
    return min (red, black);
}

// Lanterna de papel a flutuar (numa grelha; algumas células não têm)
float lanternSDF (float3 p, float t, thread float& id)
{
    const float cell = 1.7;
    float2 c = floor (p.xz / cell);
    id = hash21 (c + 11.3);
    float2 o = (float2 (hash21 (c + 3.1), hash21 (c + 5.7)) - 0.5) * 0.9;
    float2 l = p.xz - (c + 0.5) * cell - o;
    float bob = 0.02 * sin (t * 1.3 + id * 20.0);
    float3 q = float3 (l.x, p.y - 0.09 - bob, l.y);
    float d = rpBox (q, float3 (0.08, 0.095, 0.08)) - 0.015;
    // não há lanternas no caminho dos torii, e só em metade das células
    float lane = abs ((c.x + 0.5) * cell + o.x);
    if (id < 0.62 || lane < 1.3)
        d = max (d, 0.4);
    return min (d, cell * 0.45);   // nunca saltar a célula vizinha
}

// Cena (sem a água): torii + lanternas. mat: 0 laca · 1 preto · 2 lanterna
float nagaMap (float3 p, float t, thread int& mat, thread float& gateId, thread float& lanternId)
{
    float zc = p.z - kToriiGap * floor (p.z / kToriiGap + 0.5);
    gateId = floor (p.z / kToriiGap + 0.5);
    int tm;
    float dt = toriiSDF (float3 (p.x, p.y, zc), tm);
    float dl = lanternSDF (p, t, lanternId);
    mat = dl < dt ? 2 : tm;
    return min (dt, dl);
}

float nagaFBM1 (float x)
{
    float v = 0.0, a = 0.5;
    for (int i = 0; i < 4; ++i)
    {
        v += a * vnoise (float2 (x, 3.7 * float (i)));
        x *= 2.03;
        a *= 0.5;
    }
    return v;
}

// Céu, lua, nuvens e montanhas em camadas (só depende da direção do raio)
float3 nagaSky (float3 d, float t, constant float* U, constant float4* C, int pal, float hue)
{
    float y = d.y;
    float3 zen = float3 (0.035, 0.035, 0.11);
    float3 mid = float3 (0.32, 0.14, 0.26);
    float3 hor = float3 (1.0, 0.55, 0.38);
    float3 col = mix (hor, mid, float3 (smoothstep (0.0, 0.18, y)));
    col = mix (col, zen, float3 (smoothstep (0.15, 0.7, y)));
    col = mix (col, col * palette (C, U, 0.62, pal, hue) * 1.6, float3 (0.25));   // a paleta tinge o céu
    // nuvens finas e compridas
    float2 cu = float2 (d.x / max (d.y + 0.25, 0.05), d.z) * 1.5;
    float cl = fbm (cu * float2 (0.6, 3.0) + float2 (t * 0.01, 0.0));
    col += hor * 0.35 * smoothstep (0.55, 0.8, cl) * smoothstep (0.02, 0.15, y) * (1.0 - smoothstep (0.25, 0.5, y));
    // lua grande com halo
    float3 md = normalize (float3 (0.32, 0.20, 1.0));
    float mdot = dot (d, md);
    float moon = smoothstep (0.99935, 0.99955, mdot);
    float crater = 0.85 + 0.15 * vnoise ((d.xy - md.xy) * 900.0);
    col = mix (col, float3 (1.0, 0.95, 0.85) * 1.8 * crater, float3 (moon));
    col += float3 (1.0, 0.85, 0.7) * (pow (max (mdot, 0.0), 900.0) * 0.6 + pow (max (mdot, 0.0), 60.0) * 0.12) * (0.8 + 0.4 * U[4]);
    // montanhas: 3 camadas, cada vez mais perto e mais escuras; Fuji na de trás
    float a = atan2 (d.x, d.z);
    for (int l = 0; l < 3; ++l)
    {
        float fl = float (l);
        float h = 0.02 + 0.055 * nagaFBM1 (a * (3.0 + fl * 2.5) + fl * 7.0) + 0.012 * fl;
        if (l == 0)
        {
            float fuji = max (0.0, 0.17 - abs (a - 0.22) * 0.5);           // cone do Fuji
            h = max (h, fuji + 0.02);
        }
        float m = 1.0 - smoothstep (h - 0.002, h + 0.002, y);
        float3 haze = mix (hor * 0.55, mid * 0.5, float3 (0.3 + 0.25 * fl));
        float3 mc = haze * (0.75 - 0.22 * fl);
        if (l == 0)
        {
            float snow = smoothstep (0.12, 0.145, y) * step (abs (a - 0.22), 0.3) * (0.6 + 0.4 * vnoise (float2 (a * 80.0, y * 60.0)));
            mc = mix (mc, float3 (0.95, 0.85, 0.9) * 0.9, float3 (snow));
        }
        // pagode no monte do meio
        if (l == 1)
        {
            float pa = a + 0.30;
            float tiers = 0.0;
            for (int k = 0; k < 4; ++k)
            {
                float fk = float (k);
                float base = h - 0.004 + fk * 0.016;
                float w = 0.022 - fk * 0.004 + 0.004 * (1.0 - fract ((y - base) / 0.016));
                tiers = max (tiers, step (abs (pa), w) * step (base, y) * step (y, base + 0.016));
            }
            float spire = step (abs (pa), 0.0015) * step (h + 0.06, y) * step (y, h + 0.085);
            m = max (m, max (tiers, spire));
        }
        col = mix (col, mc, float3 (m));
    }
    return col;
}

// Pétalas de sakura em 3 profundidades (2D, por cima de tudo)
float3 nagaPetals (float2 sp, float t, constant float* U, constant float* S, float burst)
{
    float3 col = float3 (0.0);
    for (int l = 0; l < 3; ++l)
    {
        float fl = float (l);
        float scale = 4.0 + fl * 5.0;
        float2 g = sp * scale + float2 (-t * (0.25 + 0.1 * fl), t * (0.35 + 0.12 * fl));
        g.x += sin (g.y * 0.7 + t * 0.6) * 0.6;
        float2 cell = floor (g);
        float h = hash21 (cell + fl * 13.0);
        float density = 0.80 - 0.18 * U[8] - 0.15 * burst;
        if (h < density)
            continue;
        float2 f = fract (g) - 0.5 - (float2 (hash21 (cell + 1.7), hash21 (cell + 4.1)) - 0.5) * 0.5;
        float ang = t * (1.0 + h * 2.0) + h * 30.0;
        f = rot2 (ang) * f;
        f.y *= 1.0 + 0.6 * sin (t * 2.0 + h * 9.0);          // a pétala vira no ar
        float sz = 0.065 + 0.035 * h;
        float petal = 1.0 - smoothstep (sz * 0.7, sz, length (f * float2 (1.0, 1.8)) + 0.02 * abs (f.x) / sz);
        float notch = 1.0 - smoothstep (0.0, 0.02, length (f - float2 (sz * 0.9, 0.0)));   // entalhe
        float blur = 1.0 - fl * 0.35;
        float3 pink = mix (float3 (1.0, 0.55, 0.70), float3 (1.0, 0.80, 0.88), float3 (h));
        col += pink * max (petal - notch, 0.0) * (0.25 + 0.2 * blur) * (0.7 + 0.6 * specAt (S, fract (h * 5.0)));
    }
    return col;
}

float3 sceneNagasaki (float2 p, constant float* U, constant float* S, int pal, float hue, constant float4* C)
{
    float t = U[0];
    float beat = U[11] * U[20];
    float2 sp = float2 (p.x, -p.y);
    int perf = int (U[55] + 0.5);

    // câmara: desliza para a frente (os graves empurram), Rotação vira, Inclinação sobe
    float travel = t * 0.32 + U[25] * 0.35;
    float yaw = 0.10 * sin (t * 0.07) + U[17] * 0.6;
    float pitch = 0.02 + (U[48] - 0.25) * 0.5;
    float3 ro = float3 (0.18 * sin (t * 0.05), 0.62 + 0.04 * sin (t * 0.3) + U[16] * 0.2, travel);
    float3 fw = normalize (float3 (sin (yaw), pitch, cos (yaw)));
    float3 rt = normalize (cross (fw, float3 (0.0, 1.0, 0.0)));
    float3 up = cross (rt, fw);
    float3 rd = normalize (fw * 1.55 + rt * sp.x + up * sp.y);

    float3 lantC = mix (float3 (1.0, 0.48, 0.16), palette (C, U, 0.75, pal, hue), float3 (0.18));
    const int maxSteps = perf == 0 ? 56 : 90;

    // --- 1) raio principal até à água --------------------------------------
    float tWater = rd.y < -0.0001 ? (-ro.y / rd.y) : 1.0e9;
    float tMax = min (tWater, 40.0);
    float tt = 0.0;
    int mat = 0;
    float gateId = 0.0, lanternId = 0.0;
    bool hit = false;
    float glow = 0.0;
    for (int i = 0; i < 90; ++i)
    {
        if (i >= maxSteps)
            break;
        float3 pos = ro + rd * tt;
        float d = nagaMap (pos, t, mat, gateId, lanternId);
        if (mat == 2)
            glow += exp (-d * 18.0) * 0.012;          // halo das lanternas no ar
        if (d < 0.0008 * (1.0 + tt))
        {
            hit = true;
            break;
        }
        tt += d * 0.9;
        if (tt > tMax)
            break;
    }

    float3 sunDir = normalize (float3 (0.32, 0.20, 1.0));   // a luz vem da lua / poente
    float3 col;
    float3 sky = nagaSky (rd, t, U, C, pal, hue);

    // shading de uma superfície atingida (usado pelo raio direto e pelo refletido)
    float3 surf = float3 (0.0);
    float surfT = tt;
    if (hit)
    {
        float3 pos = ro + rd * tt;
        const float2 k2 = float2 (1.0, -1.0);
        const float ne = 0.001;
        int m2;
        float g2, l2;
        float3 n = normalize (k2.xyy * nagaMap (pos + k2.xyy * ne, t, m2, g2, l2) +
                              k2.yyx * nagaMap (pos + k2.yyx * ne, t, m2, g2, l2) +
                              k2.yxy * nagaMap (pos + k2.yxy * ne, t, m2, g2, l2) +
                              k2.xxx * nagaMap (pos + k2.xxx * ne, t, m2, g2, l2));
        float diff = max (dot (n, sunDir), 0.0);
        float back = max (dot (n, -sunDir), 0.0);
        float fres = pow (1.0 - max (dot (n, -rd), 0.0), 4.0);
        float3 env = nagaSky (reflect (rd, n), t, U, C, pal, hue);
        if (mat == 2)
        {
            float e = specAt (S, fract (lanternId * 7.0));
            float paper = 0.6 + 0.4 * vnoise (pos.xy * 60.0);
            // 0.0.15: na percussão algumas lanternas (ao acaso) dão um clarão
            float percFlash = step (0.62, hash21 (float2 (lanternId * 3.1, floor (U[67])))) * U[50];
            surf = lantC * paper * (0.6 + 2.0 * e + 0.8 * beat + 3.0 * percFlash) * (0.6 + 0.4 * smoothstep (0.0, 0.15, pos.y));
        }
        else
        {
            float3 lacquer = (mat == 0) ? float3 (0.62, 0.07, 0.03) : float3 (0.018, 0.016, 0.02);
            // brilho de ouro nas pontas do kasagi com os médios; os acentos acendem os torii da frente
            float gateE = specAt (S, fract (gateId * 0.137));
            float wave = U[28] * exp (-sq ((gateId - (travel / kToriiGap + 2.0)) / 1.5));
            surf = lacquer * (0.08 + 0.9 * diff + 0.25 * back);
            surf += env * (0.04 + 0.5 * fres) * (mat == 1 ? 1.4 : 0.8);
            surf += float3 (1.0, 0.75, 0.35) * pow (max (dot (reflect (-sunDir, n), -rd), 0.0), 30.0) * 0.6;
            surf += lantC * (0.04 + 0.5 * wave + 0.25 * gateE * U[7] + 0.35 * U[52]) * (mat == 0 ? 1.0 : 0.3);   // a melodia doura os torii
        }
        // nevoeiro de distância
        float fog = 1.0 - exp (-tt * 0.045);
        surf = mix (surf, sky * 0.9 + float3 (0.06, 0.03, 0.05), float3 (fog));
    }

    if (hit)
        col = surf;
    else if (tWater < 1.0e8 && tWater <= tMax + 0.001)
    {
        // --- 2) água: ondas + ondas dos beats, reflexo e cor de lago escuro ---
        float3 wp = ro + rd * tWater;
        float2 w = wp.xz;
        float2 g = float2 (0.0);
        g += float2 (cos (w.x * 3.1 + t * 0.9), cos (w.y * 2.3 - t * 0.7)) * 0.012;
        g += float2 (cos (w.x * 7.3 - w.y * 3.1 + t * 1.6), cos (w.y * 6.1 + w.x * 2.2 + t * 1.3)) * 0.006;
        // anéis: cada beat lança uma pedra num ponto à frente
        float bc = floor (U[24]);
        for (int k = 0; k < 3; ++k)
        {
            float fk = float (k);
            float2 c0 = float2 ((hash21 (float2 (bc - fk, 1.0)) - 0.5) * 3.0, ro.z + 3.0 + hash21 (float2 (bc - fk, 2.0)) * 6.0);
            float age = fract (U[24]) + fk;            // anéis mais antigos são maiores
            float r = length (w - c0);
            float ring = sin ((r - age * 1.2) * 18.0) * exp (-sq ((r - age * 1.2) / 0.35)) * exp (-age * 0.9);
            g += (w - c0) / max (r, 0.001) * ring * 0.05 * U[20];
        }
        float3 n = normalize (float3 (-g.x, 1.0, -g.y));
        float3 rr = reflect (rd, n);
        // reflexo: segundo raio (mais curto) para apanhar torii e lanternas
        float3 refl = nagaSky (rr, t, U, C, pal, hue);
        float rt2 = 0.02;
        int rm = 0;
        float rg = 0.0, rl = 0.0;
        const int reflSteps = perf == 0 ? 28 : 48;
        for (int i = 0; i < 48; ++i)
        {
            if (i >= reflSteps)
                break;
            float d = nagaMap (wp + rr * rt2, t, rm, rg, rl);
            if (d < 0.002 * (1.0 + rt2))
            {
                float3 lacquer = rm == 0 ? float3 (0.5, 0.05, 0.02) : (rm == 1 ? float3 (0.02) : lantC * (1.5 + 3.0 * specAt (S, fract (rl * 7.0))));
                refl = mix (lacquer * (rm == 2 ? 1.0 : 0.6), refl, float3 (1.0 - exp (-rt2 * 0.06)));
                break;
            }
            rt2 += d;
            if (rt2 > 25.0)
                break;
        }
        float fres = 0.02 + 0.98 * pow (1.0 - max (dot (n, -rd), 0.0), 5.0);
        float3 waterC = float3 (0.01, 0.025, 0.04);
        col = mix (waterC, refl, float3 (clamp (fres * 1.2, 0.0, 1.0)));
        // nevoeiro rasante sobre a água
        float fogW = 1.0 - exp (-tWater * 0.05);
        col = mix (col, sky * 0.85, float3 (fogW));
    }
    else
        col = sky;

    // bruma baixa a correr por cima da água
    float mist = (1.0 - smoothstep (-0.02, 0.08, sp.y)) * vnoise (float2 (sp.x * 3.0 + t * 0.05, sp.y * 8.0 - t * 0.02));
    col += float3 (0.35, 0.22, 0.30) * mist * (0.18 + 0.35 * U[53]);       // os efeitos levantam a névoa
    col += lantC * glow * (1.0 + 1.5 * U[50]);
    col += nagaPetals (sp, t, U, S, clamp (U[28] * 0.6 + U[51] * 0.9, 0.0, 1.0));   // os hi-hats soltam pétalas
    return max (hueRotate (col, U[21] * 6.2831853), float3 (0.0));
}
// ===========================================================================
//  1 — GAIA
//  A Mãe Terra vista do espaço. Continentes com florestas, desertos, montanhas
//  e gelo nos polos; oceanos com brilho do sol; nuvens que rodam mais depressa
//  do que o planeta e fazem sombra; atmosfera azul com o poente na linha do
//  dia/noite. A Terra "respira" com a música: o verde das florestas cresce com
//  os graves e médios; no lado da noite acendem-se luzes de vida
//  bioluminescentes ao ritmo do espetro; auroras dançam nos polos com os
//  agudos; relâmpagos piscam nas nuvens nos beats. Uma lua orbita à volta.
// ===========================================================================
float hash31 (float3 p)
{
    p = fract (p * 0.3183099 + float3 (0.11, 0.17, 0.13));
    p *= 17.0;
    return fract (p.x * p.y * p.z * (p.x + p.y + p.z));
}

float noise3 (float3 x)
{
    float3 i = floor (x);
    float3 f = fract (x);
    f = f * f * (3.0 - 2.0 * f);
    float a = hash31 (i);
    float b = hash31 (i + float3 (1.0, 0.0, 0.0));
    float c = hash31 (i + float3 (0.0, 1.0, 0.0));
    float d = hash31 (i + float3 (1.0, 1.0, 0.0));
    float e = hash31 (i + float3 (0.0, 0.0, 1.0));
    float f1 = hash31 (i + float3 (1.0, 0.0, 1.0));
    float g = hash31 (i + float3 (0.0, 1.0, 1.0));
    float h = hash31 (i + float3 (1.0, 1.0, 1.0));
    return mix (mix (mix (a, b, f.x), mix (c, d, f.x), f.y), mix (mix (e, f1, f.x), mix (g, h, f.x), f.y), f.z);
}

float fbm3 (float3 p, int oct)
{
    float v = 0.0, a = 0.5;
    for (int i = 0; i < 6; ++i)
    {
        if (i >= oct)
            break;
        v += a * noise3 (p);
        p = p * 2.02 + float3 (1.7, 9.2, 3.1);
        a *= 0.5;
    }
    return v;
}

// Interseção raio-esfera: devolve (entrada, saída); entrada < 0 e saída < 0 = falhou
float2 gaiaSphere (float3 ro, float3 rd, float3 c, float r)
{
    float3 oc = ro - c;
    float b = dot (oc, rd);
    float h = b * b - (dot (oc, oc) - r * r);
    if (h < 0.0)
        return float2 (-1.0);
    h = sqrt (h);
    return float2 (-b - h, -b + h);
}

float3 gaiaRotY (float3 p, float a)
{
    float c = cos (a), s = sin (a);
    return float3 (c * p.x - s * p.z, p.y, s * p.x + c * p.z);
}

// Altura do terreno (0..1) num ponto da esfera unitária
float gaiaHeight (float3 q, int oct)
{
    float h = fbm3 (q * 2.1 + float3 (3.0), oct);
    h += 0.25 * (fbm3 (q * 5.0, max (oct - 2, 1)) - 0.5) * smoothstep (0.45, 0.6, h);   // cordilheiras
    return h;
}

float3 sceneGaia (float2 p, constant float* U, constant float* S, int pal, float hue, constant float4* C)
{
    float t = U[0];
    float beat = U[11] * U[20];
    float2 sp = float2 (p.x, -p.y);
    int perf = int (U[55] + 0.5);
    float energy = clamp (U[6] * 0.6 + U[7] * 0.6, 0.0, 1.0);

    // câmara a orbitar devagar; Rotação gira, Inclinação sobe, Zoom aproxima
    float camA = t * 0.03 + U[17] * 1.5;
    float camP = 0.25 + (U[48] - 0.25) * 1.2;
    float dist = 5.0 - U[16] * 1.4;
    float3 ro = float3 (sin (camA) * cos (camP), sin (camP), cos (camA) * cos (camP)) * dist;
    float3 rt, up;
    float3 rd = kitRay (ro, float3 (0.0), sp, 1.9, rt, up);
    float3 L = normalize (float3 (cos (t * 0.01 + 1.2), 0.25, sin (t * 0.01 + 1.2)));   // sol

    // --- espaço: estrelas, via láctea, nebulosa --------------------------------
    float3 col = float3 (0.0);
    {
        float3 d = rd;
        float st = hash31 (floor (d * 220.0));
        col += float3 (0.9, 0.95, 1.0) * step (0.9975, st) * (0.4 + 0.6 * hash31 (floor (d * 220.0) + 3.0)) * (0.6 + 0.4 * sin (t * 2.0 + st * 50.0));
        float band = exp (-sq (dot (d, normalize (float3 (0.3, 1.0, 0.2))) / 0.22));
        float neb = fbm3 (d * 3.0, 4);
        col += palette (C, U, 0.62 + neb * 0.2, pal, hue) * band * neb * 0.12;
        col += float3 (0.6, 0.65, 0.8) * band * smoothstep (0.55, 0.8, fbm3 (d * 14.0, 3)) * 0.08;
        // brilho do sol fora do disco
        col += float3 (1.0, 0.9, 0.75) * pow (max (dot (d, L), 0.0), 400.0) * 3.0 + float3 (1.0, 0.8, 0.6) * pow (max (dot (d, L), 0.0), 12.0) * 0.06;
    }

    // --- lua ------------------------------------------------------------------
    float moonA = t * 0.06 + 2.0;
    float3 moonC = float3 (cos (moonA) * 2.0, 0.35 * sin (moonA * 0.7), sin (moonA) * 2.0);
    float2 mh = gaiaSphere (ro, rd, moonC, 0.17);
    float2 ph = gaiaSphere (ro, rd, float3 (0.0), 1.0);
    float2 ah = gaiaSphere (ro, rd, float3 (0.0), 1.065);
    float planetT = ph.x > 0.0 ? ph.x : 1.0e9;
    if (mh.x > 0.0 && mh.x < planetT)
    {
        float3 mp = ro + rd * mh.x;
        float3 mn = normalize (mp - moonC);
        float cr = fbm3 (mn * 6.0, 4);
        float3 mc = float3 (0.55, 0.53, 0.5) * (0.6 + 0.5 * cr) * (1.0 - 0.4 * smoothstep (0.55, 0.62, fbm3 (mn * 3.0 + 7.0, 3)));
        col = mc * (0.02 + max (dot (mn, L), 0.0));
        return max (hueRotate (col, U[21] * 6.2831853), float3 (0.0));
    }

    // --- planeta --------------------------------------------------------------
    float spin = t * 0.025 + U[25] * 0.03;
    if (ph.x > 0.0)
    {
        float3 pos = ro + rd * ph.x;
        float3 n0 = normalize (pos);
        float3 q = gaiaRotY (n0, spin);                  // coordenadas presas ao planeta
        int oct = perf == 0 ? 4 : 6;
        float h = gaiaHeight (q, oct);
        const float sea = 0.50;
        // relevo: gradiente da altura (para as montanhas terem luz e sombra)
        const float e = 0.01;
        float3 tA = normalize (cross (q, float3 (0.0, 1.0, 0.0)) + float3 (1.0e-4));
        float3 tB = cross (q, tA);
        float hA = gaiaHeight (normalize (q + tA * e), oct - 2);
        float hB = gaiaHeight (normalize (q + tB * e), oct - 2);
        float land = smoothstep (sea, sea + 0.01, h);
        float3 bumpQ = normalize (q - (tA * (hA - h) + tB * (hB - h)) * 6.0 * land);
        float3 n = gaiaRotY (bumpQ, -spin);
        float lat = abs (q.y);

        // cores do terreno: praia, floresta (cresce com a música), deserto, rocha, neve
        float3 green = mix (float3 (0.05, 0.16, 0.04), float3 (0.10, 0.32, 0.07), float3 (energy));
        float3 desert = float3 (0.42, 0.32, 0.18);
        float3 rock = float3 (0.25, 0.20, 0.17);
        float arid = smoothstep (0.45, 0.65, fbm3 (q * 2.3 + 11.0, 3)) * (1.0 - smoothstep (0.5, 0.75, lat));
        float hl = (h - sea) / (1.0 - sea);
        float3 landC = mix (green, desert, float3 (arid * (1.0 - 0.6 * energy)));
        landC = mix (landC, rock, float3 (smoothstep (0.18, 0.3, hl)));
        landC = mix (float3 (0.55, 0.5, 0.35), landC, float3 (smoothstep (0.0, 0.02, hl)));          // praia
        float ice = smoothstep (0.78, 0.86, lat + 0.1 * (h - 0.5)) + smoothstep (0.34, 0.42, hl);
        landC = mix (landC, float3 (0.9, 0.93, 0.97), float3 (clamp (ice, 0.0, 1.0)));
        float depth = clamp ((sea - h) / 0.2, 0.0, 1.0);
        float3 ocean = mix (float3 (0.02, 0.16, 0.22), float3 (0.005, 0.02, 0.07), float3 (depth));
        ocean = mix (ocean, float3 (0.85, 0.9, 0.95), float3 (smoothstep (0.82, 0.9, lat)));     // gelo do mar
        float3 albedo = mix (ocean, landC, float3 (land));

        float ndl = dot (n, L);
        float day = smoothstep (-0.12, 0.25, dot (n0, L));
        float3 c3 = albedo * max (ndl, 0.0) * 1.3;
        // brilho do sol no oceano (com a paleta a tingir um pouco)
        float3 hv = normalize (L - rd);
        float glint = pow (max (dot (n0, hv), 0.0), 120.0) * (1.0 - land) * 2.5 + pow (max (dot (n0, hv), 0.0), 18.0) * (1.0 - land) * 0.15;
        c3 += mix (float3 (1.0, 0.9, 0.75), palette (C, U, 0.62, pal, hue), float3 (0.25)) * glint * day;

        // nuvens (rodam mais depressa) + sombra das nuvens no chão
        float3 qc = gaiaRotY (n0, spin * 1.6 + t * 0.006);
        float cl = fbm3 (qc * 4.0 + float3 (0.0, t * 0.01, 0.0), perf == 0 ? 3 : 5) * 0.7 + 0.3 * fbm3 (qc * 11.0, 2);
        float cloud = smoothstep (0.52 - 0.06 * U[7], 0.75, cl);
        float shadowC = smoothstep (0.52, 0.75, fbm3 (gaiaRotY (normalize (n0 + L * 0.03), spin * 1.6 + t * 0.006) * 4.0 + float3 (0.0, t * 0.01, 0.0), 3));
        c3 *= 1.0 - 0.45 * shadowC * day;
        float3 cloudC = float3 (1.0) * (0.03 + 1.1 * max (dot (n0, L), 0.0));
        c3 = mix (c3, cloudC, float3 (cloud * 0.9));

        // noite: luzes de vida bioluminescentes que pulsam com o espetro
        float night = 1.0 - day;
        if (night > 0.01)
        {
            float3 g = q * 90.0;
            float cellH = hash31 (floor (g));
            float3 f = fract (g) - 0.5;
            float dot0 = exp (-dot (f, f) * 18.0) * step (0.55, cellH);
            float clusters = smoothstep (0.42, 0.62, fbm3 (q * 4.0 + 20.0, 3));
            float e2 = specAt (S, fract (cellH * 13.0));
            float3 lifeC = palette (C, U, 0.75 + cellH * 0.1, pal, hue);
            c3 += lifeC * dot0 * clusters * land * night * (0.3 + 2.5 * e2 + 1.2 * U[52]) * (1.0 - cloud);   // a melodia acende as cidades/vida
            // relâmpagos nas nuvens nos beats
            float3 bg = qc * 9.0;
            float3 bc = floor (bg);
            float bh = hash31 (bc + floor (U[24]) + floor (U[67]) * 7.0);
            float3 bo = float3 (hash31 (bc + 1.3), hash31 (bc + 2.9), hash31 (bc + 5.1)) - 0.5;
            float3 bf = fract (bg) - 0.5 - bo * 0.6;
            float bolt = step (0.82, bh) * exp (-dot (bf, bf) * 40.0) * cloud;
            c3 += float3 (0.75, 0.8, 1.0) * bolt * (beat * 2.0 + U[50] * 2.5) * (0.3 + night);   // relâmpagos: kick e percussão
        }

        // atmosfera vista contra a superfície (mais espessa nas bordas)
        float mu = max (dot (n0, -rd), 0.0);
        float3 skyC = mix (float3 (0.25, 0.5, 1.0), palette (C, U, 0.62, pal, hue), float3 (0.3));
        float rim = pow (1.0 - mu, 3.0);
        float sunset = exp (-sq (dot (n0, L) / 0.12));
        c3 = mix (c3, skyC * (0.15 + 0.9 * day), float3 (rim * 0.65));
        c3 += float3 (1.0, 0.45, 0.2) * sunset * rim * 0.4;
        col = c3;
    }

    // --- atmosfera (halo à volta do planeta) e auroras ------------------------
    if (ah.x > 0.0 || ah.y > 0.0)
    {
        float tIn = max (ah.x, 0.0);
        float tOut = (ph.x > 0.0) ? ph.x : ah.y;
        float len = max (tOut - tIn, 0.0);
        float3 mp = ro + rd * (tIn + len * 0.5);
        float3 mn = normalize (mp);
        float lit = smoothstep (-0.3, 0.4, dot (mn, L));
        float3 skyC = mix (float3 (0.25, 0.5, 1.0), palette (C, U, 0.62, pal, hue), float3 (0.3));
        float halo = (ph.x > 0.0) ? 0.0 : clamp (len * 3.0, 0.0, 1.0);
        col += skyC * halo * (0.1 + 1.1 * lit) * 0.8;
        col += float3 (1.0, 0.5, 0.25) * halo * exp (-sq (dot (mn, L) / 0.15)) * 0.5;
        // auroras: cortinas perto dos polos, no lado da noite; dançam com os agudos
        float3 qa = gaiaRotY (mn, spin);
        float latA = abs (qa.y);
        float curtain = smoothstep (0.70, 0.78, latA) * (1.0 - smoothstep (0.86, 0.95, latA));
        float lon = atan2 (qa.z, qa.x);
        float waves = 0.5 + 0.5 * sin (lon * 9.0 + t * 0.8 + 3.0 * vnoise (float2 (lon * 3.0, t * 0.2)));
        float rays = 0.35 + 0.65 * pow (0.5 + 0.5 * sin (lon * 70.0 + 4.0 * vnoise (float2 (lon * 8.0, t * 0.3))), 3.0);
        float aur = curtain * waves * rays * (1.0 - lit) * clamp (len * 6.0, 0.0, 1.0);
        float3 aurC = mix (float3 (0.2, 1.0, 0.5), palette (C, U, 0.75, pal, hue), float3 (0.45));
        col += aurC * aur * (0.25 + 1.2 * U[8] + 1.2 * U[51] + 1.0 * U[53] + 0.3 * beat);   // auroras: hi-hats e efeitos
    }
    return max (hueRotate (col, U[21] * 6.2831853), float3 (0.0));
}
// ===========================================================================
//  2 — DRACO (refeito na 0.0.15)
//  Um dragão sintético: uma coluna vertebral biomecânica feita de anéis
//  hexagonais de metal escuro, com espinhos e costelas, unidos por um cordão
//  de energia, num vazio de néon. Agora tem 4 FORMAS e passa de uma para a
//  outra com uma metamorfose suave (sozinho nos drops, ou fixo no controlo
//  Forma):
//    0 Serpente  serpenteia em S e a câmara voa ao lado
//    1 Espiral   enrola-se à volta da câmara: voamos por dentro da espiral
//    2 Trança    três espinhas entrançadas a rodar umas à volta das outras
//    3 Anel      o dragão morde a cauda (ouroboros); a câmara orbita-o
//  Som: o kick manda um pulso de luz pela espinha · a percussão acende
//  vértebras soltas · os hi-hats fazem piscar os anéis holográficos · a
//  melodia aquece o cordão de energia · os efeitos ("ar") acendem a grelha.
// ===========================================================================
constant float kDracoSeg = 0.46;   // comprimento de cada vértebra

float2 dracoPath (float z, float t)
{
    return float2 (sin (z * 0.26 + t * 0.21) * 1.5 + sin (z * 0.11 + 1.0) * 0.6,
                   cos (z * 0.19 + t * 0.17) * 0.8);
}

float dracoHex (float2 p, float r)
{
    p = abs (p);
    return max (dot (p, float2 (0.8660254, 0.5)), p.y) - r;
}

// Transforma o ponto para as coordenadas da espinha: 'xy' = corte transversal
// (centro da espinha em 0,0), devolve a coordenada ao longo da espinha.
float dracoDomain (float3 p, float t, int form, thread float2& xy, thread float& strand)
{
    strand = 0.0;
    if (form == 1)
    {
        // espiral à volta do eixo z (a câmara vai lá dentro)
        float a = p.z * 0.55 + t * 0.35;
        xy = p.xy - 1.25 * float2 (cos (a), sin (a));
        return p.z;
    }
    if (form == 2)
    {
        // trança: torcer e repetir 3 vezes à volta do eixo (3 espinhas pelo preço de 1)
        float2 q = rot2 (-(p.z * 0.45 + t * 0.25)) * (p.xy - dracoPath (p.z, t) * 0.5);
        float ang = atan2 (q.y, q.x);
        const float sector = 2.0943951;
        strand = floor ((ang + sector * 0.5) / sector);
        ang = ang - sector * strand;
        float r = length (q);
        xy = float2 (r * cos (ang) - 0.62, r * sin (ang));
        return p.z + strand * 0.15;
    }
    if (form == 3)
    {
        // anel (ouroboros) deitado no plano xz, com o corpo a ondular
        const float R = 3.0;
        float ang = atan2 (p.z, p.x);
        float rr = length (p.xz);
        xy = float2 (rr - R - 0.25 * sin (ang * 5.0 + t * 0.8), p.y - 0.2 * sin (ang * 3.0 - t * 0.6));
        return ang * R + t * 0.6;   // a criatura desliza ao longo do anel
    }
    xy = p.xy - dracoPath (p.z, t);
    return p.z;
}

// Uma vértebra (no corte transversal xy e posição 'along'). mat: 0 metal · 1 cordão · 2 anel holográfico
float dracoVertebra (float2 xy, float along, float t, thread int& mat, thread float& segId)
{
    segId = floor (along / kDracoSeg);
    float zz = along - (segId + 0.5) * kDracoSeg;
    float cord = length (xy) - 0.075;
    float centrum = max (length (xy) - 0.17, abs (zz) - 0.13) - 0.02;
    float hx = dracoHex (xy, 0.30);
    float ring = max (max (hx, -(dracoHex (xy, 0.20))), abs (zz) - 0.035) - 0.008;
    float h = clamp ((xy.y - 0.25) / 0.38, 0.0, 1.0);
    float blade = max (max (abs (xy.x) - 0.018 * (1.0 - h), abs (zz + h * 0.16) - 0.06 * (1.0 - h * 0.85)), max (0.25 - xy.y, xy.y - 0.63));
    float3 rq = float3 (abs (xy.x), xy.y, zz);
    float ribs = rpCapsule (rq, float3 (0.22, -0.02, 0.0), float3 (0.46, -0.22, -0.05), 0.022);
    ribs = min (ribs, rpCapsule (rq, float3 (0.46, -0.22, -0.05), float3 (0.50, -0.46, -0.10), 0.014));
    float metal = min (min (centrum, ring), min (blade, ribs));
    float holo = 1.0e9;
    if (fmod (abs (segId), 9.0) < 0.5)
    {
        float2 hq = rot2 (t * 0.6 + segId) * xy;
        holo = length (float2 (length (hq) - 0.72, zz)) - 0.006;
    }
    float d = min (min (metal, cord), holo);
    mat = (d == cord) ? 1 : ((d == holo) ? 2 : 0);
    return d;
}

// Distância à criatura. Metamorfose entre formas (formA → formB): o corpo
// encolhe até ficar só o cordão de energia, troca de forma e volta a crescer.
// (é estável: nunca há duas geometrias misturadas a confundir o raymarching)
float dracoMap (float3 p, float t, int formA, int formB, float mixAB, thread int& mat, thread float& segId,
                thread float& cordDist, thread float& strand)
{
    int form = mixAB < 0.5 ? formA : formB;
    float s = (formA == formB) ? 1.0 : 1.0 - 0.85 * sin (clamp (mixAB, 0.0, 1.0) * 3.14159265);
    float2 xy;
    float along = dracoDomain (p, t, form, xy, strand);
    float d = dracoVertebra (xy / s, along, t, mat, segId) * s;
    cordDist = length (xy);
    return d * 0.6;    // o espaço curva: passos mais curtos
}

float3 dracoEnv (float3 d, constant float* U, constant float4* C, int pal, float hue)
{
    float3 a = palette (C, U, 0.70, pal, hue);
    float3 b = palette (C, U, 0.35, pal, hue);
    float3 c = mix (float3 (0.005, 0.006, 0.015), b * 0.12, float3 (smoothstep (-0.4, 0.6, d.y)));
    c += a * pow (max (dot (d, normalize (float3 (-0.6, 0.5, 0.3))), 0.0), 8.0) * 1.2;
    c += float3 (0.8, 0.9, 1.0) * pow (max (dot (d, normalize (float3 (0.7, 0.4, -0.4))), 0.0), 20.0) * 1.5;
    c += b * exp (-abs (d.y + 0.15) * 14.0) * 0.4;
    return c;
}

// Câmara de cada forma
void dracoCamera (int form, float t, float travel, constant float* U, thread float3& ro, thread float3& target)
{
    float tilt = (U[48] - 0.25) * 1.5;
    if (form == 1)
    {
        // dentro da espiral, a olhar para a frente, com um rolar lento
        ro = float3 (0.12 * sin (t * 0.2), 0.12 * cos (t * 0.17) + tilt * 0.3, travel);
        target = ro + float3 (0.3 * sin (t * 0.07 + U[17] * 2.0), 0.2 * cos (t * 0.05), 3.0);
        return;
    }
    if (form == 3)
    {
        // a orbitar o anel por fora, por cima
        float orb = t * 0.07 + U[17] * 2.0;
        float dist = 7.0 - U[16] * 2.0;
        ro = float3 (cos (orb) * dist, 2.2 + tilt * 2.0, sin (orb) * dist);
        target = float3 (0.0, -0.3, 0.0);
        return;
    }
    float side = (form == 2 ? 2.8 : 2.3) - U[16] * 0.9;
    float orbit = 0.25 * t * (form == 2 ? 0.4 : 0.2) + 0.6 * sin (t * 0.05) + U[17] * 1.4;
    float2 c0 = form == 2 ? dracoPath (travel, t) * 0.5 : dracoPath (travel, t);
    float2 c1 = form == 2 ? dracoPath (travel + 3.5, t) * 0.5 : dracoPath (travel + 3.5, t);
    ro = float3 (c0.x + cos (orbit) * side, c0.y + 0.55 + tilt + sin (orbit) * 0.4, travel - 1.2);
    target = float3 (c1, travel + 3.5);
}

float3 sceneDraco (float2 p, constant float* U, constant float* S, int pal, float hue, constant float4* C)
{
    float t = U[0];
    float beat = U[11] * U[20];
    float perc = U[50];                 // percussão (caixa, palmas, toms)
    float hats = U[51];                 // hi-hats / shakers
    float melody = U[52];               // energia tonal (voz, synths)
    float air = U[53];                  // efeitos / ruído / risers
    float2 sp = float2 (p.x, -p.y);
    int perf = int (U[55] + 0.5);
    int formA = int (U[64] + 0.5);
    int formB = int (U[65] + 0.5);
    float mixAB = clamp (U[66], 0.0, 1.0);
    float3 neonA = palette (C, U, 0.70 + melody * 0.08, pal, hue);
    float3 neonB = palette (C, U, 0.40, pal, hue);

    float travel = t * 0.55 + U[25] * 0.6;
    float3 roA, tgA, roB, tgB;
    dracoCamera (formA, t, travel, U, roA, tgA);
    dracoCamera (formB, t, travel, U, roB, tgB);
    float camMix = smoothstep (0.0, 1.0, mixAB);
    float3 ro = mix (roA, roB, float3 (camMix));
    float3 target = mix (tgA, tgB, float3 (camMix));
    float3 rt, up;
    float3 rd = kitRay (ro, target, sp, 1.6, rt, up);

    // --- fundo ---------------------------------------------------------------
    float3 col = dracoEnv (rd, U, C, pal, hue) * 0.5;
    {
        float2 sd = float2 (atan2 (rd.x, rd.z), rd.y) * 90.0;
        float2 scell = floor (sd);
        float sh = hash21 (scell);
        float2 sf = fract (sd) - 0.5;
        float tw = 0.7 + 0.3 * sin (t * 3.0 + sh * 40.0) * hats;
        col += float3 (0.8, 0.9, 1.0) * step (0.97, sh) * exp (-dot (sf, sf) * 60.0) * 0.9 * tw;
        float2 cs = float2 (atan2 (rd.x, rd.z), rd.y) * 3.0;
        float lines = 0.0, stars = 0.0;
        float2 prev = float2 (0.0);
        for (int i = 0; i < 9; ++i)
        {
            float fi = float (i);
            float2 s0 = float2 (-1.6 + fi * 0.42 + 0.25 * sin (fi * 2.3), 1.3 + 0.35 * sin (fi * 1.7) + 0.2 * cos (fi * 3.1));
            stars += exp (-dot (cs - s0, cs - s0) * 900.0) * (0.6 + 0.4 * specAt (S, fi / 9.0));
            if (i > 0)
            {
                float2 pa = cs - prev, ba = s0 - prev;
                float hh = clamp (dot (pa, ba) / dot (ba, ba), 0.0, 1.0);
                lines += exp (-sq (length (pa - ba * hh) / 0.006));
            }
            prev = s0;
        }
        col += neonA * (lines * (0.2 + 0.4 * melody) + stars * 1.6);
        float planeY = -2.2;
        if (rd.y < -0.01)
        {
            float tp = (planeY - ro.y) / rd.y;
            float3 gp = ro + rd * tp;
            float2 gl = abs (fract (gp.xz * 0.5) - 0.5);
            float grid = exp (-min (gl.x, gl.y) * 60.0 / (1.0 + tp * 0.05));
            float scan = exp (-sq (fract (gp.z * 0.05 - t * 0.2) - 0.5) * 80.0);
            float fade = exp (-tp * 0.06);
            col += neonB * grid * fade * (0.3 + 0.5 * U[6] + 0.6 * air) + neonA * scan * fade * (0.2 + 0.8 * air) * grid;
        }
    }

    // --- raymarching ---------------------------------------------------------
    const int maxSteps = perf == 0 ? 60 : 110;
    float tt = 0.05;
    int mat = 0;
    float segId = 0.0, strand = 0.0, cordDist = 1.0;
    bool hit = false;
    float glowCord = 0.0, glowHolo = 0.0;
    for (int i = 0; i < 110; ++i)
    {
        if (i >= maxSteps)
            break;
        float3 pos = ro + rd * tt;
        float d = dracoMap (pos, t, formA, formB, mixAB, mat, segId, cordDist, strand);
        glowCord += exp (-cordDist * 18.0) * 0.012;
        if (mat == 2)
            glowHolo += exp (-d * 120.0) * 0.05;
        if (d < 0.0006 * (1.0 + tt))
        {
            hit = true;
            break;
        }
        tt += d;
        if (tt > 26.0)
            break;
    }
    float pulsePos = fract (U[24]);      // o pulso do kick corre pela espinha
    float3 cordC = mix (neonA, float3 (1.0), float3 (0.25));
    col += cordC * glowCord * (0.4 + 0.8 * U[4] + 1.2 * melody + 1.2 * beat);
    col += neonB * glowHolo * (0.5 + 2.5 * hats);

    if (hit)
    {
        float3 pos = ro + rd * tt;
        const float2 k2 = float2 (1.0, -1.0);
        const float ne = 0.0012;
        int m2;
        float s2, c2, st2;
        float3 n = normalize (k2.xyy * dracoMap (pos + k2.xyy * ne, t, formA, formB, mixAB, m2, s2, c2, st2) +
                              k2.yyx * dracoMap (pos + k2.yyx * ne, t, formA, formB, mixAB, m2, s2, c2, st2) +
                              k2.yxy * dracoMap (pos + k2.yxy * ne, t, formA, formB, mixAB, m2, s2, c2, st2) +
                              k2.xxx * dracoMap (pos + k2.xxx * ne, t, formA, formB, mixAB, m2, s2, c2, st2));
        float3 v = -rd;
        float ndv = max (dot (n, v), 0.0);
        float sid = segId + strand * 37.0;
        float e = specAt (S, fract (sid * 0.071 + 0.5));
        // pulso do kick: uma onda que percorre as vértebras
        float pulse = exp (-sq ((fract (sid * 0.04) - pulsePos) / 0.06)) * beat;
        // percussão: vértebras soltas acendem por inteiro
        float percLit = step (0.82, hash21 (float2 (sid, floor (U[67])))) * perc;
        float3 c3;
        if (mat == 1)
            c3 = cordC * (1.5 + 2.5 * e + 3.0 * pulse + 2.0 * melody);
        else if (mat == 2)
            c3 = neonB * (1.5 + 3.0 * hats);
        else
        {
            float ao = 0.0;
            for (int i = 1; i <= 4; ++i)
            {
                float hgt = 0.03 * float (i);
                int m3;
                float s3, c3d, st3;
                ao += (hgt - dracoMap (pos + n * hgt, t, formA, formB, mixAB, m3, s3, c3d, st3) / 0.6) / exp2 (float (i));
            }
            ao = clamp (1.0 - 3.0 * ao, 0.0, 1.0);
            float3 env = dracoEnv (reflect (rd, n), U, C, pal, hue);
            float fres = 0.08 + 0.92 * pow (1.0 - ndv, 5.0);
            float3 base = float3 (0.035, 0.038, 0.045);
            float3 L = normalize (float3 (-0.6, 0.5, 0.3));
            c3 = base * (0.2 + 1.2 * max (dot (n, L), 0.0)) + env * fres * 0.7;
            c3 *= 0.35 + 0.65 * ao;
            // arestas de néon (no corte transversal da forma atual)
            float2 xy;
            float stx;
            int fNow = mixAB > 0.5 ? formB : formA;
            float along = dracoDomain (pos, t, fNow, xy, stx);
            float zz = along - (floor (along / kDracoSeg) + 0.5) * kDracoSeg;
            float edge = exp (-sq (dracoHex (xy, 0.30) / 0.012)) * exp (-sq ((abs (zz) - 0.035) / 0.01));
            float tip = smoothstep (0.5, 0.62, xy.y);
            float seam = exp (-sq (abs (zz) - 0.13) / 0.0002) * step (length (xy), 0.2);
            c3 += neonA * (edge * (0.3 + 2.2 * e) + tip * (0.4 + 1.2 * e) + seam * 0.8) * (1.0 + 3.0 * pulse + 4.0 * percLit);
            c3 += cordC * (pulse * 0.6 + percLit * 0.5);
        }
        float fog = 1.0 - exp (-tt * 0.06);
        col = mix (c3, col, float3 (fog));
    }
    // flash suave na metamorfose (esconde a costura entre formas)
    col += neonA * exp (-sq ((mixAB - 0.5) / 0.15)) * 0.06 * step (0.001, mixAB) * step (mixAB, 0.999);
    col += kitDust (sp, t * 1.4, U[25] * 0.5, U, S, C, pal, hue) * (0.4 + 0.6 * hats);
    return max (hueRotate (col, U[21] * 6.2831853), float3 (0.0));
}
// ===========================================================================
//  3 — IMAGEM (líquida e 3D)
//  (0.0.14: antes dos efeitos 3D há 5 efeitos líquidos — ver "IMAGEM LÍQUIDA";
//   a numeração do controlo Imagem é 0..4 líquidos, 5 Relevo, 6 Janela,
//   7 Túnel, 8 Esfera; abaixo, os números são os internos dos efeitos 3D)
//  A imagem colada/arrastada é transformada numa superfície 3D com luz,
//  sombras e profundidade. Tratamentos 3D:
//    0 Relevo 3D  a imagem vira um baixo-relevo: o que é claro sobe, com luz
//                 rasante que passeia, sombras suaves e oclusão
//    1 Janela     fotografia viva: a câmara balança e as camadas da imagem
//                 mexem-se com parallax verdadeiro (ganha profundidade)
//    2 Blocos     a imagem feita de colunas/pixels 3D; cada coluna sobe com a
//                 sua banda do espetro
//    3 Tecido     a imagem impressa num pano que ondula com os graves
//    4 Túnel      a imagem forra as paredes de um túnel infinito
//    5 Esfera     a imagem embrulhada num planeta que roda, com luz e halo
//  Controlos: Distorção = profundidade · Rotação = câmara · Inclinação = ângulo
//  · Zoom = distância · Tingir = paleta · Matiz · Reação ao beat
// ===========================================================================
float imgLuma (float3 c)
{
    return dot (c, float3 (0.2126, 0.7152, 0.0722));
}

float2 liqMirror (float2 uv, int mirror, float T);

// Cor da imagem num ponto do plano (x em [-A/2, A/2], y em [-0.5, 0.5]; A = proporção)
// 0.0.16: com o Espelho também nos efeitos 3D
float3 imgPlane (texture2d<float> img, sampler smp, float2 xy, float A, int mir = 0, float T = 0.0)
{
    return img.sample (smp, liqMirror (float2 (xy.x / A + 0.5, 0.5 - xy.y), mir, T)).rgb;
}

// Altura do relevo (0..1) — média de 5 amostras para não ficar "granulado"
float imgHeight (texture2d<float> img, sampler smp, float2 xy, float A, int mode, float t,
                 constant float* U, constant float* S)
{
    int mir = int (U[62] + 0.5);
    if (mode == 2)
    {
        // blocos: grelha de células; cada coluna = luminância + banda do espetro
        const float N = 42.0;
        float2 cell = (floor (xy * N) + 0.5) / N;
        float l = imgLuma (imgPlane (img, smp, cell, A, mir, U[63]));
        float band = specAt (S, fract (hash21 (floor (xy * N)) * 0.7 + (cell.x / A + 0.5) * 0.3));
        return l * 0.6 + band * 0.55 * U[20] + 0.02;
    }
    float o = 0.004;
    float l = imgLuma (imgPlane (img, smp, xy, A, mir, U[63])) * 0.4;
    l += imgLuma (imgPlane (img, smp, xy + float2 (o, 0.0), A, mir, U[63])) * 0.15;
    l += imgLuma (imgPlane (img, smp, xy - float2 (o, 0.0), A, mir, U[63])) * 0.15;
    l += imgLuma (imgPlane (img, smp, xy + float2 (0.0, o), A, mir, U[63])) * 0.15;
    l += imgLuma (imgPlane (img, smp, xy - float2 (0.0, o), A, mir, U[63])) * 0.15;
    if (mode == 3)
    {
        // tecido: ondas que atravessam o pano (graves) + um pouco de relevo
        float w = sin (xy.x * 5.0 + t * 1.3) * 0.35 + sin (xy.y * 6.0 - t * 1.1 + xy.x * 2.0) * 0.3 +
                  sin ((xy.x + xy.y) * 11.0 + t * 2.0) * 0.12 * U[7];
        return 0.5 + w * (0.4 + 0.9 * U[6]) + (l - 0.5) * 0.15;
    }
    return l;
}

// Inverso do tonemap ACES do passo 2 (à exposição por defeito) e compensação
// do feedback: a imagem fica com as cores originais do ficheiro.
float3 imgCompensate (float3 c, constant float* U)
{
    float3 y = clamp (c, float3 (0.0), float3 (0.97));
    float3 a = 2.43 * y - 2.51;
    float3 b = 0.59 * y - 0.03;
    float3 cc = 0.14 * y;
    float3 x = (-b - sqrt (max (b * b - 4.0 * a * cc, float3 (0.0)))) / (2.0 * a);
    float3 lin = x / (1.72 * 0.62);
    float frameScale = max (clamp (U[1], 0.0, 0.1) * 60.0, 0.01);
    // (as mesmas contas do Rasto em mv_feedback)
    float fb = clamp (U[15], 0.0, 1.0);
    float calmAmt = clamp (U[49], 0.0, 1.0);
    float keep = pow (max (mix (0.985 * fb, 0.9 * pow (fb, 1.6), calmAmt), 0.0001), frameScale);
    float inject = mix (0.25 + 0.75 * (1.0 - keep), 1.0 - keep, calmAmt);
    return lin * (1.0 - keep) / max (inject, 0.0001);
}


// ---------------------------------------------------------------------------
//  IMAGEM LÍQUIDA (0.0.14)
//  A imagem derrete e volta a formar-se com a música. Controlos próprios:
//    U[56] Velocidade  U[57] Escala (tamanho das formas)  U[58] Detalhe
//    U[59] Fluidez (quanto derrete)  U[60] Contraste  U[61] Mistura
//    (0 = imagem original · 1 = só efeito)  U[62] Espelho (0 nenhum ·
//    1 horizontal · 2 vertical · 3 quádruplo)  U[63] tempo do fluxo
// ---------------------------------------------------------------------------
float liqFbm (float2 p, int oct)
{
    float v = 0.0, a = 0.5;
    for (int i = 0; i < 6; ++i)
    {
        if (i >= oct)
            break;
        v += a * vnoise (p);
        p = rot2 (0.5) * p * 2.03 + float2 (3.1, 1.7);
        a *= 0.5;
    }
    return v;
}

// Coordenadas do ecrã (0..1) → coordenadas da imagem, a cobrir o ecrã todo
float2 liqCover (float2 uv, float screenAspect, float imgAspect)
{
    float2 q = uv - 0.5;
    if (screenAspect > imgAspect)
        q.y *= imgAspect / screenAspect;
    else
        q.x *= screenAspect / imgAspect;
    return q + 0.5;
}

// Espelho à volta do centro (com o centro a deriva devagar para variar)
float2 liqMirror (float2 uv, int mirror, float T)
{
    if (mirror == 0)
        return uv;
    float2 q = uv - 0.5;
    float2 drift = float2 (0.08 * sin (T * 0.07), 0.06 * cos (T * 0.05));
    if (mirror == 1 || mirror == 3)
        q.x = abs (q.x);
    if (mirror == 2 || mirror == 3)
        q.y = abs (q.y);
    return q + 0.5 + drift;
}

// Força do derretimento: Fluidez + graves + beat, com uma "respiração" lenta
// (a imagem derrete e volta a ficar reconhecível)
float liqFlow (constant float* U, float T)
{
    float breathe = 0.55 + 0.45 * sin (T * 0.21);
    return U[59] * (0.35 + 0.65 * breathe) * (0.7 + 0.6 * U[6] + 0.5 * U[52]) + 0.06 * U[53] + 0.45 * U[18] * U[18];   // 0.0.16: a Distorção também derrete   // 0.0.15: sem saltos no beat; a melodia e os efeitos fazem fluir
}

// Deformação de mármore (dois níveis de "domain warping"); devolve as novas
// coordenadas e, em 'swirl', quanto o líquido está a rodar ali
float2 liqMarble (float2 uv, float T, float flow, constant float* U, thread float& swirl)
{
    float scale = mix (0.8, 6.0, U[57]);
    int oct = 1 + int (U[58] * 5.0 + 0.5);
    float2 p = uv * scale;
    float2 q = float2 (liqFbm (p + float2 (0.0, T * 0.15), oct), liqFbm (p + float2 (5.2, 1.3) - T * 0.12, oct));
    float2 r = float2 (liqFbm (p + 4.5 * q + float2 (1.7, 9.2) + T * 0.10, oct),
                       liqFbm (p + 4.5 * q + float2 (8.3, 2.8) - T * 0.08, oct));
    swirl = length (q - 0.5) + length (r - 0.5);
    return uv + (r - 0.5) * flow * 0.95 + (q - 0.5) * flow * 0.25;
}

// Amostra a imagem com a deformação líquida (usada também pelos efeitos 3D)
float3 liqSampleUV (texture2d<float> img, sampler smp, float2 iuv, float T, constant float* U)
{
    float sw;
    iuv = liqMirror (iuv, int (U[62] + 0.5), T);   // 0.0.16: Espelho também no 3D
    float2 w = liqMarble (iuv, T, liqFlow (U, T), U, sw);
    return img.sample (smp, w).rgb;
}

float3 liqContrast (float3 c, float k)
{
    float g = mix (0.6, 1.9, k);
    c = (c - 0.5) * g + 0.5;
    float l = dot (c, float3 (0.2126, 0.7152, 0.0722));
    c = mix (float3 (l), c, float3 (0.85 + 0.4 * k));   // mais contraste = cores mais vivas
    return max (c, float3 (0.0));
}

// Os 5 modos líquidos: 0 Mármore · 1 Arrasto · 2 Derreter · 3 Redemoinho · 4 Cromado
float3 liquidImage (int mode, float2 uv, float aspect, constant float* U, constant float* S,
                    texture2d<float> img, sampler smp, int pal, float hue, constant float4* C)
{
    float T = U[63];
    float A = max (U[40], 0.1);
    int mirror = int (U[62] + 0.5);
    float flow = liqFlow (U, T);
    // 0.0.16: Zoom aproxima, Rotação roda e Inclinação dá perspetiva à imagem
    {
        float2 q = (uv - 0.5) * float2 (aspect, 1.0);
        q /= 1.0 + (U[48] - 0.275) * 1.1 * q.y;                // perspetiva (como inclinar uma folha)
        q = rot2 (U[17] * 0.9) * q;
        q *= exp (-(U[16] - 0.24) * 0.7);
        uv = q / float2 (aspect, 1.0) + 0.5;
    }
    float2 suv = liqMirror (uv, mirror, T);
    float2 iuv = liqCover (suv, aspect, A);
    float3 orig = img.sample (smp, liqCover (uv, aspect, A)).rgb;
    float3 c;
    float sw = 0.0;

    if (mode == 1)
    {
        // Arrasto: pinceladas — a imagem é arrastada ao longo de um campo de fluxo
        float scale = mix (0.8, 6.0, U[57]);
        int oct = 1 + int (U[58] * 4.0 + 0.5);
        float2 p = iuv * scale;
        float2 v = float2 (liqFbm (p + T * 0.1, oct), liqFbm (p + float2 (4.1, 7.3) - T * 0.1, oct)) - 0.5;
        v = float2 (-v.y, v.x) * 2.0;                       // rodar 90°: o fluxo enrola-se
        float2 w = liqMarble (iuv, T, flow * 0.4, U, sw);
        float3 acc = float3 (0.0);
        float wsum = 0.0;
        for (int i = 0; i < 10; ++i)
        {
            float fi = float (i);
            float wt = exp (-fi * 0.28);
            acc += img.sample (smp, w - v * flow * 0.025 * fi).rgb * wt;
            wsum += wt;
        }
        c = acc / wsum;
    }
    else if (mode == 2)
    {
        // Derreter: a imagem escorre para baixo em gotas, ao ritmo
        float scale = mix (4.0, 22.0, U[57]);
        float h = vnoise (float2 (iuv.x * scale * 0.37, 3.0));   // contínuo: sem costuras entre gotas
        float drip = pow (vnoise (float2 (iuv.x * scale * 0.5, T * 0.2 + h)), 1.5) * flow * 1.8;
        drip *= 0.5 + 0.5 * sin (T * (0.3 + h) + h * 6.28);
        float2 w = liqMarble (iuv, T, flow * 0.35, U, sw);
        w.y -= abs (drip) * (0.6 + 0.4 * U[11]) * smoothstep (0.0, 0.6, iuv.y + 0.2);
        c = img.sample (smp, w).rgb;
        // brilho húmido no fim de cada gota
        c += float3 (1.0) * smoothstep (0.15, 0.3, drip) * 0.08;
    }
    else if (mode == 3)
    {
        // Redemoinho: três vórtices que viajam e torcem a imagem
        float2 w = iuv;
        for (int k = 0; k < 3; ++k)
        {
            float fk = float (k);
            float2 ctr = float2 (0.5 + 0.3 * sin (T * (0.11 + 0.03 * fk) + fk * 2.1), 0.5 + 0.3 * cos (T * (0.09 + 0.04 * fk) + fk * 1.3));
            float2 d = w - ctr;
            float r2 = dot (d, d);
            float rad = mix (0.03, 0.18, U[57]);
            float ang = flow * 6.0 * exp (-r2 / rad) * (k == 1 ? -1.0 : 1.0);
            w = ctr + rot2 (ang) * d;
        }
        w = liqMarble (w, T, flow * 0.25, U, sw);
        c = img.sample (smp, w).rgb;
    }
    else
    {
        // Mármore (0) e Cromado (4)
        float2 w = liqMarble (iuv, T, flow, U, sw);
        c = img.sample (smp, w).rgb;
        if (mode == 4)
        {
            // metal líquido: relevo pela luminância da imagem deformada + reflexos
            float e = 0.003;
            float sw2;
            float lx = imgLuma (img.sample (smp, liqMarble (iuv + float2 (e, 0.0), T, flow, U, sw2)).rgb) - imgLuma (c);
            float ly = imgLuma (img.sample (smp, liqMarble (iuv + float2 (0.0, e), T, flow, U, sw2)).rgb) - imgLuma (c);
            float3 n = normalize (float3 (-lx * 5.0, -ly * 5.0, 1.0));
            float3 rd = normalize (float3 ((uv - 0.5) * float2 (aspect, 1.0), -1.4));
            float3 env = kitEnv (reflect (rd, n), U, C, pal, hue);
            float fres = pow (1.0 - max (dot (n, -rd), 0.0), 3.0);
            float3 metal = mix (c, float3 (imgLuma (c)), float3 (0.45)) * 0.55 + env * (0.55 + 0.9 * fres);
            float3 L = normalize (float3 (-0.5, 0.6, 0.6));
            metal += float3 (1.0) * pow (max (dot (reflect (-L, n), -rd), 0.0), 50.0) * 1.2;
            c = mix (c, metal, float3 (0.85));
        }
    }

    // percussão: um "soco" de contraste (sem mexer na forma)
    c = liqContrast (c, clamp (U[60] + 0.18 * U[50], 0.0, 1.0));
    // brilho que corre pelas zonas onde o líquido mais roda (agudos + hi-hats)
    c += palette (C, U, 0.75 + sw * 0.2, pal, hue) * smoothstep (1.0, 1.4, sw) * (U[8] * 0.2 + U[51] * 0.45);
    // hi-hats: pequenos brilhos que faíscam nas zonas claras
    {
        float2 gc = floor (uv * float2 (aspect, 1.0) * 70.0);
        float g = step (0.985, hash21 (gc + floor (U[0] * 12.0)));
        c += float3 (1.0) * g * smoothstep (0.55, 0.9, imgLuma (c)) * U[51] * 0.8;
    }
    // efeitos ("ar"): a cor deriva devagar
    c = hueRotate (c, U[53] * 0.35 * sin (U[0] * 0.3));
    c += c * U[11] * U[20] * 0.08;
    return mix (orig, c, float3 (clamp (U[61], 0.0, 1.0)));
}

float3 sceneImage3D (float2 uv, float2 p, float aspect, constant float* U, constant float* S,
                     texture2d<float> img, sampler smp, int pal, float hue, constant float4* C, int selOverride = -1)
{
    float t = U[0];
    float beat = U[11] * U[20];
    float A = max (U[40], 0.1);                 // proporção da imagem
    // 0..4 líquidos · 5 Relevo 3D · 6 Janela · 7 Túnel · 8 Esfera
    int sel = selOverride >= 0 ? selOverride : int (U[41] + 0.5);   // 0.0.18: na transição a imagem B usa o efeito de destino
    int mode = sel == 5 ? 0 : (sel == 6 ? 1 : (sel == 7 ? 4 : 5));   // (numeração interna dos efeitos 3D)
    float T = U[63];
    bool hasImg = U[42] > 0.5;
    float2 sp = float2 (p.x, -p.y);
    int perf = int (U[55] + 0.5);
    float depth = 0.05 + 0.25 * U[18] + 0.03 * U[6];      // Distorção = profundidade
    float3 c = float3 (0.0);

    // fundo: estúdio escuro com pó
    float3 bg = kitEnv (normalize (float3 (sp, -1.0)), U, C, pal, hue) * 0.15 + kitDust (sp, t, 0.0, U, S, C, pal, hue) * 0.5;

    if (!hasImg)
        return bg;

    if (sel <= 4)
    {
        // ---- imagem líquida (ecrã inteiro) ------------------------------------
        c = liquidImage (sel, uv, aspect, U, S, img, smp, pal, hue, C);
    }
    else if (mode <= 3)
    {
        // ---- superfície de alturas (relevo, janela, blocos, tecido) ---------
        // a imagem é um plano em z = 0 (de frente para a câmara); as alturas sobem para +z
        float fit = max (A / max (aspect, 0.1), 1.0);       // a imagem cabe no ecrã
        float camR = (mode == 1 ? 2.0 : 2.15) * fit - U[16] * 0.7;
        float yaw = (mode == 1 ? 0.10 * sin (t * 0.37) : 0.35 * sin (t * 0.11)) + U[17] * 0.8;
        float pitch = (mode == 1 ? 0.06 * sin (t * 0.29) : -0.25) + (U[48] - 0.25) * 1.2;
        if (mode == 3)
            pitch -= 0.2;
        float3 ro = float3 (sin (yaw) * cos (pitch), sin (pitch), cos (yaw) * cos (pitch)) * camR;
        float3 rt, up;
        float3 rd = kitRay (ro, float3 (0.0), sp, 1.8, rt, up);
        float dep = (mode == 1) ? depth * 1.6 : (mode == 3 ? 0.12 + 0.1 * U[18] : depth);
        if (mode == 1)
            dep = -dep;     // janela: o claro fica mais perto

        // caixa: [-A/2, A/2] x [-0.5, 0.5] x [min(0,dep), max(0,dep)]
        float zLo = min (0.0, dep), zHi = max (0.0, dep);
        float3 bmin = float3 (-A * 0.5, -0.5, zLo - 0.001);
        float3 bmax = float3 (A * 0.5, 0.5, zHi + 0.001);
        float3 inv = 1.0 / rd;
        float3 t0 = (bmin - ro) * inv, t1 = (bmax - ro) * inv;
        float3 tmin = min (t0, t1), tmax = max (t0, t1);
        float tn = max (max (tmin.x, tmin.y), tmin.z);
        float tf = min (min (tmax.x, tmax.y), tmax.z);
        if (tf <= max (tn, 0.0))
            return bg;
        tn = max (tn, 0.0);

        // marcha linear + refinamento binário
        const int steps = perf == 0 ? 48 : (mode == 2 ? 140 : 96);
        float dt = (tf - tn) / float (steps);
        float tt = tn;
        bool hit = false;
        float prevT = tn;
        for (int i = 0; i < 140; ++i)
        {
            if (i >= steps)
                break;
            float3 pos = ro + rd * tt;
            float h = imgHeight (img, smp, pos.xy, A, mode, t, U, S) * dep;
            if ((dep >= 0.0 && pos.z <= h) || (dep < 0.0 && pos.z <= h))
            {
                hit = true;
                break;
            }
            prevT = tt;
            tt += dt;
        }
        if (!hit)
            return bg;
        float a0 = prevT, a1 = tt;
        for (int i = 0; i < 6; ++i)
        {
            float m = 0.5 * (a0 + a1);
            float3 pos = ro + rd * m;
            float h = imgHeight (img, smp, pos.xy, A, mode, t, U, S) * dep;
            if (pos.z <= h)
                a1 = m;
            else
                a0 = m;
        }
        float3 pos = ro + rd * a1;
        float2 xy = pos.xy;
        // normal pelo gradiente das alturas
        float e = mode == 2 ? 0.0035 : 0.003;
        float hx = (imgHeight (img, smp, xy + float2 (e, 0.0), A, mode, t, U, S) - imgHeight (img, smp, xy - float2 (e, 0.0), A, mode, t, U, S)) * dep / (2.0 * e);
        float hy = (imgHeight (img, smp, xy + float2 (0.0, e), A, mode, t, U, S) - imgHeight (img, smp, xy - float2 (0.0, e), A, mode, t, U, S)) * dep / (2.0 * e);
        float3 n = normalize (float3 (-hx, -hy, 1.0));
        float3 albedo = liqSampleUV (img, smp, float2 (xy.x / A + 0.5, 0.5 - xy.y), T, U);   // a cor também derrete

        // luz rasante que passeia; nos beats um flash
        float la = t * 0.25;
        float3 L = normalize (float3 (cos (la) * 0.8, sin (la) * 0.6 + 0.3, 0.55));
        float diff = max (dot (n, L), 0.0);
        // sombra suave pela superfície de alturas
        float sh = 1.0;
        if (perf != 0 && mode != 1)
        {
            float st = 0.01;
            for (int i = 0; i < 16; ++i)
            {
                float3 q = pos + L * st;
                if (q.z > zHi)
                    break;
                float h = imgHeight (img, smp, q.xy, A, mode, t, U, S) * dep;
                sh = min (sh, clamp ((q.z - h) * 20.0 / st, 0.0, 1.0));
                st += 0.015;
            }
        }
        float3 env = kitEnv (reflect (rd, n), U, C, pal, hue);
        float fres = pow (1.0 - max (dot (n, -rd), 0.0), 5.0);
        float spec = pow (max (dot (reflect (-L, n), -rd), 0.0), 40.0);
        float lightK = (mode == 1) ? 0.35 : 1.0;              // janela: quase a foto original
        c = albedo * mix (float3 (1.0), float3 (0.25 + 1.05 * diff * sh), float3 (lightK));
        c += (env * fres * 0.6 + float3 (1.0) * spec * sh * 0.25) * lightK;
        c += albedo * beat * 0.25;
        if (mode == 2)
        {
            // topo das colunas acende com a banda
            float top = smoothstep (0.6, 0.95, n.z);
            c += palette (C, U, 0.75, pal, hue) * (1.0 - top) * 0.08;
        }
        // bordas da imagem a desvanecer
        float2 edge = float2 (A * 0.5, 0.5) - abs (xy);
        c *= smoothstep (0.0, 0.01, min (edge.x, edge.y));
    }
    else if (mode == 4)
    {
        // ---- túnel forrado com a imagem ---------------------------------------
        float travel = t * 0.25 + U[25] * 0.4;
        float2 q = rot2 (t * 0.05 + U[17] * 2.0) * sp;
        float3 rd = normalize (float3 (q, 0.9 - U[16] * 0.4));
        float r = length (rd.xy);
        float tw = 1.0 / max (r, 0.001);                      // parede do cilindro de raio 1
        float3 hp = rd * tw;
        float ang = atan2 (hp.y, hp.x);
        float2 tuv = float2 (ang / 6.2831853 * 3.0, hp.z * 0.35 / A + travel);
        // cada "anel" do túnel é uma moldura (sampler em espelho = sem costuras)
        float3 albedo = liqSampleUV (img, smp, tuv, T, U);
        float ring = fract (hp.z * 0.35 + travel);
        float rib = exp (-sq ((ring - 0.5) / 0.015)) * 0.6;
        float fog = exp (-hp.z * 0.12);
        float light = 0.35 + 0.65 * exp (-hp.z * 0.08);
        c = albedo * light * fog + palette (C, U, 0.7, pal, hue) * rib * fog * (0.3 + 1.2 * specAt (S, fract (ang / 6.2831853 + 0.5)));
        c += albedo * beat * 0.2 * fog;
        c += bg * (1.0 - fog);
    }
    else
    {
        // ---- esfera: a imagem embrulhada num planeta --------------------------
        float spin = t * 0.08 + U[25] * 0.15 + U[17] * 2.0;
        float dist = 3.9 - U[16] * 1.1;
        float camP = (U[48] - 0.25) * 1.2;
        float3 ro = float3 (0.0, sin (camP), cos (camP)) * dist;
        float3 rt, up;
        float3 rd = kitRay (ro, float3 (0.0), sp, 1.8, rt, up);
        float R = 0.85;   // 0.0.15: o raio já não salta no beat
        float2 hh = float2 (-1.0);
        {
            float b = dot (ro, rd);
            float hd = b * b - (dot (ro, ro) - R * R);
            if (hd > 0.0)
                hh = float2 (-b - sqrt (hd), -b + sqrt (hd));
        }
        float3 L = normalize (float3 (-0.6, 0.4, 0.7));
        c = bg;
        // halo à volta
        float closest = length (cross (rd, -ro));
        c += palette (C, U, 0.62, pal, hue) * exp (-max (closest - R, 0.0) * 14.0) * 0.35 * (0.6 + U[4]);
        if (hh.x > 0.0)
        {
            float3 pos = ro + rd * hh.x;
            float3 n = normalize (pos);
            float3 q = float3 (cos (spin) * n.x - sin (spin) * n.z, n.y, sin (spin) * n.x + cos (spin) * n.z);
            float u = atan2 (q.x, q.z) / 6.2831853 + 0.5;
            float v = acos (clamp (q.y, -1.0, 1.0)) / 3.14159265;
            float2 suv = float2 (u * 2.0, v);                     // 2 voltas: a imagem não estica tanto
            float3 albedo = liqSampleUV (img, smp, suv, T, U);
            // relevo pela luminância
            float e = 0.004;
            float lx = imgLuma (img.sample (smp, suv + float2 (e, 0.0)).rgb) - imgLuma (img.sample (smp, suv - float2 (e, 0.0)).rgb);
            float ly = imgLuma (img.sample (smp, suv + float2 (0.0, e)).rgb) - imgLuma (img.sample (smp, suv - float2 (0.0, e)).rgb);
            float3 tA = normalize (cross (float3 (0.0, 1.0, 0.0), n) + float3 (1.0e-4));
            float3 tB = cross (n, tA);
            float3 nb = normalize (n - (tA * lx + tB * ly) * (2.0 + 8.0 * U[18]));
            float diff = max (dot (nb, L), 0.0);
            float fres = pow (1.0 - max (dot (n, -rd), 0.0), 3.0);
            c = albedo * (0.12 + 1.0 * diff) + kitEnv (reflect (rd, nb), U, C, pal, hue) * fres * 0.4;
            c += palette (C, U, 0.62, pal, hue) * fres * 0.4;
            c += albedo * beat * 0.2;
        }
    }

    // 0.0.16: Contraste e Mistura também nos efeitos 3D (50% = neutro)
    if (sel > 4)
    {
        float g = 0.55 + 0.9 * U[60];
        c = (c - 0.25) * g + 0.25;
        float l3 = imgLuma (c);
        c = max (mix (float3 (l3), c, float3 (0.7 + 0.6 * U[60])), float3 (0.0));
        float3 flat = img.sample (smp, liqCover (uv, aspect, A)).rgb;
        c = mix (flat, c, float3 (clamp (U[61], 0.0, 1.0)));
    }

    // Matiz e Tingir
    c = max (hueRotate (c, U[21] * 6.2831853), float3 (0.0));
    float lum = imgLuma (c);
    float3 tinted = paletteRaw (C, lum * 0.85 + 0.05, pal, 0.0) * (0.3 + 0.9 * lum);
    c = mix (c, tinted, float3 (clamp (U[46], 0.0, 1.0)));
    return imgCompensate (c, U);
}
// Escolhe a cena pelo número
// ===========================================================================
//  4 — ASTRA (nova na 0.0.15)
//  Voo através de um campo de estrelas denso. As estrelas nascem minúsculas
//  no ponto de fuga e vêm na nossa direção, cada vez maiores e mais rápidas,
//  esticando-se em riscos radiais com dispersão cromática (o vermelho vai à
//  frente, o azul fica para trás, como numa lente real). De vez em quando
//  passa mesmo ao nosso lado uma estrela grande e desfocada (bokeh), com
//  aro cromático e um clarão em cruz. Atrás, nebulosas finas a escorrer.
//
//  Como funciona (para quem quiser perceber o código): em coordenadas
//  log-polares (ângulo, log do raio) uma viagem em frente é só deslizar o
//  log do raio. Cada camada é uma grelha nesse espaço; cada célula pode ter
//  uma estrela. Camadas com densidades e velocidades diferentes dão paralaxe
//  e profundidade. O rasto de cada estrela é um segmento na direção radial.
//
//  Som: o kick acelera o voo · os acentos fazem um salto ao hiperespaço
//  (riscos longos) · a percussão faz explodir estrelas soltas · os hi-hats
//  fazem cintilar · a melodia dá cor às nebulosas · os efeitos ("ar")
//  aumentam a dispersão cromática e o brilho do gás.
// ===========================================================================

// Uma camada de estrelas. Devolve luz RGB (cada canal com o seu desvio cromático).
float3 astraLayer (float ang, float lr, float r, float px, int layer, float travel, float streak,
                   float chroma, float density, float perc, float hats, float percSeed, float t,
                   constant float* U, constant float4* C, int pal, float hue)
{
    float fl = float (layer);
    float na = floor (70.0 + fl * 38.0);               // células à volta (mais = estrelas mais finas)
    float nr = na * 0.16;                               // células ao longo do raio (em log)
    float speedK = 0.75 + fl * 0.09;                    // paralaxe: camadas a velocidades diferentes
    float rad = 0.0042 - fl * 0.0003;                   // raio da estrela (relativo à distância ao centro)
    float a = ang * na;
    float ia = floor (a);
    float fa = a - ia;
    float wrapA = fmod (ia + na, na);                    // a célula do ângulo dá a volta completa
    float l = (lr - travel * speedK) * nr;
    float il = floor (l);
    float streakCells = streak * speedK * nr;
    int reach = min (int (streakCells) + 1, 10);
    float3 acc = float3 (0.0);
    for (int k = -1; k <= 10; ++k)
    {
        if (k > reach)
            break;
        float cl = il + float (k);                        // a estrela está mais para fora; o rasto vem para dentro
        float2 cid = float2 (wrapA + fl * 913.0, cl);
        float h = hash21 (cid);
        if (h > density)
            continue;
        float h2 = hash21 (cid + 17.3);
        float h3 = hash21 (cid + 41.9);
        float sa = 0.2 + 0.6 * h2;                         // posição dentro da célula
        float sl = cl + 0.15 + 0.7 * h3;
        float da = (fa - sa) / na * 6.2831853;            // distância angular (relativa a r)
        float bright = 0.35 + 0.65 * fract (h * 97.31);
        bright *= 1.0 + hats * 0.9 * sin (t * 23.0 + h2 * 60.0);              // cintilar
        float burst = step (0.86, hash21 (cid + percSeed * 3.7)) * perc;    // percussão
        bright *= 1.0 + 5.0 * burst;
        float rr = rad * (0.5 + 0.8 * h2 + 1.6 * step (0.93, h3)) * (1.0 + 0.8 * burst);   // algumas estrelas maiores
        // a cor da estrela: entre branco-azulado e a paleta
        float3 tint = mix (float3 (0.85, 0.92, 1.0), palette (C, U, fract (h3 * 3.1), pal, hue), float3 (0.15 + 0.55 * fract (h * 13.7)));   // 0.0.16: mais cor (a Matiz e a Paleta notam-se)
        // três canais: o vermelho mais para fora, o azul mais para dentro
        for (int c = 0; c < 3; ++c)
        {
            float shift = (float (c) - 1.0) * chroma * (0.4 + 2.5 * streak) * nr * 0.012;
            float centre = sl - shift;
            // segmento radial: da estrela (centre) até centre - streakCells
            float dl = l - centre;
            float seg = clamp (dl, -streakCells, 0.0);
            float dr = (dl - seg) / nr;                    // em log ≈ relativo a r
            float d = length (float2 (da, dr)) * r;        // distância real no ecrã
            float w = max (rr * r, px);                    // nunca mais fino do que 1 pixel
            float energy = sq (rr * r / w);                // conserva a energia das estrelas minúsculas
            float tail = 1.0 + 0.6 * seg / max (streakCells, 0.001);   // o rasto desvanece para trás
            float v = exp (-sq (d / w)) * energy * tail * bright;
            v += exp (-d / (w * 2.5)) * 0.03 * energy * bright;        // halo
            acc[c] += v * tint[c];
        }
    }
    return acc;
}

float3 sceneAstra (float2 p, constant float* U, constant float* S, int pal, float hue, constant float4* C)
{
    float t = U[0];
    float perc = U[50];
    float hats = U[51];
    float melody = U[52];
    float air = U[53];
    float percSeed = U[67];
    float density = 0.025 + 0.13 * clamp (U[68], 0.0, 1.0);   // probabilidade de uma célula ter estrela
    float chroma = clamp (U[69], 0.0, 1.0) * (1.0 + air);
    float speed = clamp (U[70], 0.0, 1.0);
    float travel = U[71];
    int perf = int (U[55] + 0.5);
    float px = 1.2 / max (U[3], 1.0);

    // velocidade instantânea (a mesma fórmula do renderer que integra U[71])
    float vel = (0.4 + 2.2 * speed * speed) * (1.0 + 1.2 * U[6] + 2.5 * U[28] * U[20]);
    float streak = 0.004 + vel * 0.022;

    // ponto de fuga: deriva devagar e segue a Inclinação; Rotação faz rolar
    float2 sp = float2 (p.x, -p.y);
    float2 vp = float2 (0.10 * sin (t * 0.061), 0.07 * cos (t * 0.047) + (U[48] - 0.275) * 0.55);
    // 0.0.16: Rotação = a nave rola (velocidade), Zoom = abertura da lente, Distorção = o espaço enrola
    float2 q = rot2 (U[72] + t * 0.02 + U[17] * 0.3) * (sp - vp) * exp (-(U[16] - 0.24) * 0.8);
    {
        float rr0 = length (q);
        q = rot2 (U[18] * U[18] * 1.6 / (rr0 + 0.25) * (1.0 + 0.5 * U[6])) * q;
    }
    float r = max (length (q), 1.0e-4);
    float ang = atan2 (q.y, q.x) / 6.2831853 + 0.5;
    float lr = log (r);

    float3 col = float3 (0.0);
    // --- gás e nebulosas a escorrer para fora -----------------------------------
    {
        float3 nebA = palette (C, U, 0.25 + 0.3 * melody, pal, hue);
        float3 nebB = palette (C, U, 0.75, pal, hue);
        float2 dir = q / r;
        float flowL = lr - travel * 0.35;
        float n1 = fbm (dir * 1.6 + float2 (flowL * 0.9, -flowL * 0.4));
        float n2 = fbm (dir * 3.1 - float2 (flowL * 1.7, flowL * 0.6) + 7.3);
        float gas = smoothstep (0.45, 0.95, n1) * smoothstep (0.0, 0.5, r);
        float wisp = smoothstep (0.55, 0.9, n2) * 0.6;
        col += nebA * gas * (0.10 + 0.25 * air + 0.15 * melody);
        col += nebB * wisp * gas * (0.08 + 0.2 * melody);
        // brilho do núcleo galáctico no ponto de fuga
        col += mix (nebB, float3 (1.0), float3 (0.5)) * exp (-r * 9.0) * (0.12 + 0.5 * U[28] * U[20] + 0.15 * U[6]);
    }

    // --- camadas de estrelas --------------------------------------------------
    int layers = perf == 0 ? 4 : (perf == 1 ? 6 : 8);
    for (int i = 0; i < 8; ++i)
    {
        if (i >= layers)
            break;
        float3 s = astraLayer (ang, lr, r, px, i, travel, streak, chroma, density, perc, hats, percSeed, t, U, C, pal, hue);
        col += s * (1.0 - 0.07 * float (i));
    }

    // --- estrelas grandes que passam perto (desfocadas, bokeh) ------------------
    {
        const float na = 11.0;
        float nr = 1.6;
        float a = ang * na;
        float ia = floor (a);
        float l = (lr - travel * 1.15) * nr;
        float il = floor (l);
        for (int j = 0; j < 9; ++j)
        {
            float ka = float (j % 3 - 1);
            float cl = il + float (j / 3 - 1);
            float ian = ia + ka;
            float2 cid = float2 (fmod (ian + na, na) + 500.0, cl);
            float h = hash21 (cid);
            if (h > 0.10 + 0.6 * density)
                continue;
            float sa = 0.25 + 0.5 * hash21 (cid + 3.1);
            float sl = cl + 0.2 + 0.6 * hash21 (cid + 8.7);
            // posição real da estrela no ecrã (para um disco redondo)
            float sr = exp (sl / nr);
            float sAng = ((ian + sa) / na - 0.5) * 6.2831853;
            float2 spos = float2 (cos (sAng), sin (sAng)) * sr;
            float2 dv = q - spos;
            float size = 0.018 + 0.05 * sr;                 // quanto mais perto, maior e mais desfocada
            float3 tint = mix (float3 (1.0, 0.95, 0.9), palette (C, U, fract (h * 7.7), pal, hue), float3 (0.4));
            float fade = smoothstep (0.02, 0.15, sr) * (1.0 - smoothstep (1.1, 1.6, sr));
            float3 bok = float3 (0.0);
            for (int c = 0; c < 3; ++c)
            {
                float sc = 1.0 + (float (c) - 1.0) * (0.04 + 0.1 * chroma);
                float d = length (dv) / (size * sc);
                float disc = smoothstep (1.0, 0.9, d) * (0.35 + 0.65 * smoothstep (0.55, 0.98, d));  // aro mais claro
                float core = exp (-d * d * 30.0) * 2.5;
                bok[c] = disc * 0.55 + core;
            }
            // clarão em cruz
            float2 rdv = rot2 (0.4) * dv;
            float flare = exp (-abs (rdv.x) * 220.0) * exp (-abs (rdv.y) * 9.0 / (size * 20.0)) +
                          exp (-abs (rdv.y) * 220.0) * exp (-abs (rdv.x) * 9.0 / (size * 20.0));
            col += (bok + float3 (flare * 0.35)) * tint * fade * (0.6 + 0.8 * perc);
        }
    }

    // --- salto ao hiperespaço: anel de luz no acento --------------------------
    float acc = U[28] * U[20];
    col += palette (C, U, 0.6, pal, hue) * exp (-sq ((r - (1.0 - acc) * 0.9) / 0.05)) * acc * 0.35;

    col += kitDust (sp, t * 2.0, travel * 0.4, U, S, C, pal, hue) * 0.25;
    return max (hueRotate (col, U[21] * 6.2831853), float3 (0.0));
}

float3 sceneColor (int scene, float2 uv, float2 p, float aspect,
                   constant float* U, constant float* S, constant float* W, constant float* P,
                   constant float4* R, constant float4* C, int pal, float hue,
                   texture2d<float> img, sampler smp, constant float4* V, int imgSel = -1)
{
    // 0.0.16: Distorção — o espaço ondula como ar quente/água (os graves aumentam)
    if (scene != 3)
    {
        float wk = U[18] * U[18];
        if (wk > 0.0005)
        {
            float tw = U[0] * 0.35;
            float2 n = float2 (vnoise (p * 2.2 + tw), vnoise (p * 2.2 + float2 (5.2, 1.3) - tw)) - 0.5;
            n += 0.5 * (float2 (vnoise (p * 5.1 - tw * 1.7), vnoise (p * 5.1 + float2 (2.7, 9.1) + tw * 1.3)) - 0.5);
            p += n * wk * 0.20 * (1.0 + 0.6 * U[6]);
        }
    }
    if (scene == 0) return sceneNagasaki (p, U, S, pal, hue, C);
    if (scene == 1) return sceneGaia (p, U, S, pal, hue, C);
    if (scene == 2) return sceneDraco (p, U, S, pal, hue, C);
    if (scene == 4) return sceneAstra (p, U, S, pal, hue, C);
    return sceneImage3D (uv, p, aspect, U, S, img, smp, pal, hue, C, imgSel);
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
    float calm = 1.0 - clamp (U[49], 0.0, 1.0);   // 0.0.15: cenas 3D sem zoom no feedback (acabou o "tremer")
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

    // 0.0.16: Rasto. Nas cenas 3D (todas) é um eco limpo do movimento, sem zoom
    // nem deriva: 0% = nítido, 25% = leve, 100% = rastos longos.
    float fb = clamp (U[15], 0.0, 1.0);
    float calmAmt = clamp (U[49], 0.0, 1.0);
    float keep = pow (max (mix (0.985 * fb, 0.9 * pow (fb, 1.6), calmAmt), 0.0001), frameScale);
    // 0.0.18: durante uma mudança de cena o rasto sobe um pouco (desfoque de
    // movimento): a passagem fica líquida em vez de um fundido seco
    float sceneMix = U[36];
    if (sceneMix > 0.001)
        keep = max (keep, pow (0.62 * sin (3.14159265 * clamp (sceneMix, 0.0, 1.0)), frameScale));
    prev *= keep;
    prev = max (hueRotate (prev, 0.0025 * frameScale * (0.4 + U[9]) * calm), float3 (0.0));

    // --- tinta nova da cena -------------------------------------------------
    int scene = int (U[12] + 0.5);
    int pal = int (U[13] + 0.5);
    float hue = U[21];
    float3 add;
    if (sceneMix <= 0.001)
        add = sceneColor (scene, uv, p, aspect, U, S, W, P, R, C, pal, hue, imgTex, smp, V);
    else
    {
        // 0.0.18: mudança de cena "através": a cena antiga aproxima-se e passa
        // por nós enquanto a nova chega de longe; a nova nasce do centro por uma
        // fronteira orgânica (ruído) com um fio de luz da paleta na costura.
        float e = clamp (sceneMix, 0.0, 1.0);
        float2 pA = p * (1.0 - 0.22 * e);
        float2 pB = p * (1.0 + 0.30 * (1.0 - e));
        float2 uvA = pA / float2 (aspect, 1.0) + 0.5;
        float2 uvB = pB / float2 (aspect, 1.0) + 0.5;
        float3 addA = sceneColor (scene, uvA, pA, aspect, U, S, W, P, R, C, pal, hue, imgTex, smp, V);
        float3 addB = sceneColor (int (U[35] + 0.5), uvB, pB, aspect, U, S, W, P, R, C, pal, hue, imgTex, smp, V, int (U[75] + 0.5));
        float rn = length (p) / (0.5 * length (float2 (aspect, 1.0)));      // 0 no centro, 1 nos cantos
        float nz = vnoise (p * 3.0 + t * 0.4) * 0.65 + vnoise (p * 7.0 - t * 0.3) * 0.35;
        float key = 0.6 * rn + 0.4 * nz;
        const float soft = 0.13;
        float w = mix (0.20 - soft, 0.92 + soft, e);                        // a fronteira percorre o ecrã do início ao fim
        float m = smoothstep (key - soft, key + soft, w);
        add = mix (addA, addB, float3 (m));
        float seam = pow (m * (1.0 - m) * 4.0, 4.0);                         // só um fio fino na fronteira
        add += palette (C, U, 0.7, pal, hue) * seam * 0.12 * sin (3.14159265 * e);
    }

    float inject = mix (0.25 + 0.75 * (1.0 - keep), 1.0 - keep, calmAmt);   // nas cenas 3D o brilho não sobe com o rasto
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
// caleidoscópio com 'segs' espelhos (1 = nada)
float2 kaleido (float2 p, float segs)
{
    if (segs < 1.5)
        return p;
    float r = length (p);
    float a = atan2 (p.y, p.x);
    float seg = 2.0 * M_PI_F / segs;
    a = a - seg * floor (a / seg);
    a = abs (a - seg * 0.5);
    return r * float2 (cos (a), sin (a));
}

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

    // simetria / caleidoscópio. 0.0.18: ao mudar, desdobra a antiga e dobra a
    // nova (os espelhos "abrem-se" e "fecham-se" em vez de saltar)
    float segs = U[14];
    float segsB = U[73];
    float symMix = clamp (U[74], 0.0, 1.0);
    if (symMix > 0.001 && abs (segs - segsB) > 0.5)
    {
        float2 pa = kaleido (p, segs);
        float2 pb = kaleido (p, segsB);
        p = symMix < 0.5 ? mix (pa, p, smoothstep (0.0, 1.0, symMix * 2.0))
                         : mix (p, pb, smoothstep (0.0, 1.0, symMix * 2.0 - 1.0));
    }
    else
        p = kaleido (p, segs);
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
        const int taps = U[55] < 0.5 ? 8 : 20;   // modo Eco: bloom mais leve
        for (int i = 0; i < 20; ++i)
        {
            if (i >= taps)
                break;
            float fi = float (i);
            float rr = sqrt ((fi + 0.5) / float (taps));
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
    c += float3 (beat * U[20] * 0.02 * (1.0 - U[30])); // 0.0.15: flash muito mais discreto (sem flash no Modo seguro)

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
