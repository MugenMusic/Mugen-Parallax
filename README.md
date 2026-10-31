# Mugen Visualizer

**Plugin VST3 de visuais audio-reativos — Made by Mugen**

Versão atual: **0.0.4** · esquema de versões: 0.0.2 → 0.0.3 → 0.0.4 …

Coloca-se em qualquer pista (Ableton, Bitwig…) e transforma todo o som que passa por ele em visuais em tempo real, desenhados pela GPU (Metal). O som **não é alterado**: o plugin só o "ouve".

Inspirado no fluxo de nós com feedback do TouchDesigner e na ideia de visuais dentro da DAW do Photism, mas com cenas, motor e interface próprios.

---

## O que analisa no áudio

| Medida | Para que serve nos visuais |
|---|---|
| Espetro em 64 bandas (30 Hz – 18 kHz) | formas, raios, barras, grelha |
| Graves / médios / agudos | zoom, distorção, faíscas |
| Volume (RMS) e pico | tamanho e espessura |
| Brilho do som (centro espetral) | deriva de cor |
| Transientes + beats do kick | pulsos, flashes, glitch, ondulações |
| Acentos fortes (o "drop", ou um beat depois de uma pausa) | mudam a estrutura de cada cena |
| Tempo e compasso da DAW | pulsos na grelha, rotação presa ao compasso, cena automática |
| BPM estimado | mostrado no canto |
| Largura estéreo | rotação extra |
| Forma de onda estabilizada | cena *Onda* |

## Cenas

1. **Túnel** — contorno espetral circular que o feedback transforma em túnel infinito
2. **Nébula** — nuvens de ruído fractal que respiram com o volume
3. **Grelha** — matriz de pontos instanciados, cada célula reage a uma banda
4. **Órbita** — anel de barras espetrais com partículas em órbita
5. **Onda** — osciloscópio com rastos
6. **Maré** — superfície de água vista de cima; cada beat é uma pedra que lança ondas
7. **Vitral** — vidro colorido em células; cada célula acende com a sua frequência

Em cada **acento forte** a cena muda de estrutura: o Túnel muda o número de pétalas e lança uma onda de choque, a Nébula salta para outra zona, a Grelha muda de densidade, a Órbita muda o número de barras, a Onda ganha cópias e o Vitral corta o vidro de outra forma.

## Controlos

| Controlo | O que faz |
|---|---|
| Cena | escolhe a cena |
| Paleta | Espectro, Mono, Neon, Térmico |
| Simetria | caleidoscópio com 2–12 espelhos |
| Sensibilidade | ganho da análise (−24 a +24 dB), não mexe no som |
| Suavidade | reação rápida/nervosa ↔ lenta/fluida |
| Feedback | quanto rasto fica do frame anterior |
| Zoom | túnel para dentro (+) ou para fora (−) |
| Rotação | rotação contínua do feedback |
| Distorção | deforma o espaço como um líquido |
| Glitch | separação RGB e cortes nos beats |
| Beat | força da reação aos beats |
| Matiz | roda todas as cores |
| Brilho | exposição geral |
| Sinc. DAW | pulsos no tempo da DAW (mais forte no 1.º tempo) e rotação presa ao compasso |
| Auto cena | muda de cena sozinho a cada 4, 8 ou 16 compassos |
| Modo seguro | no máximo ~3 pulsos por segundo, sem flash nem glitch, subidas suaves |
| Lente | lente fotográfica (ver abaixo) |
| Lente int. | intensidade da lente escolhida |
| Grão | grão de película; soma-se a qualquer lente |

### Lentes fotográficas

| Lente | O que faz |
|---|---|
| Película | brilho avermelhado à volta das luzes (halation), tremor de projetor, pretos levantados e cor de filme |
| Fuga de luz | manchas de luz quente a entrar pelos cantos; acendem com os beats e, nos acentos, uma "queima" atravessa o ecrã |
| Bokeh | desfoque com discos nas luzes fortes; a focagem respira devagar e com os beats |
| Dupla exposição | um instante anterior, maior e rodado, sobreposto à imagem; muda a cada 8 beats e em cada acento |
| Reflexo | o fundo do ecrã vira água que espelha a imagem; a intensidade sobe o nível da água e os graves agitam-na |

### Editor de paleta

No topo do painel há **4 quadrados de cor**. Clica num para abrir o seletor de cores do macOS. Ao escolher uma cor, a paleta muda sozinha para **Personalizada**, um gradiente entre as tuas 4 cores. O controlo **Matiz** continua a rodar as cores. As cores ficam guardadas no projeto da DAW.

Todos os controlos são automatizáveis na DAW. **Duplo-clique** ou **Alt + clique** num slider repõe o valor original. A janela pode ser redimensionada.

### Memórias, presets e transição

- **Memórias A–H** (linha por baixo do título): cada uma guarda um look completo (cena, paleta, lente, cores, todos os controlos visuais) **dentro do projeto**.
  - Clique numa memória **vazia** → guarda o look atual.
  - Clique numa memória **cheia** → muda para ela com transição.
  - **Botão direito** → "Guardar look atual em…" (por cima) ou "Limpar".
  - **Guardar** → guarda na memória selecionada (ou na primeira vazia).
  - Letras brancas = memória com look; cinzentas = vazia; botão aceso = memória atual.
- **Transição** (controlo no painel): Corte, 1 tempo, 2 tempos, 1, 2, 4 ou 8 compassos. Segue o tempo da DAW (ou o BPM estimado, ou 120). Durante a transição as **cenas e paletas fundem-se** e as lentes trocam suavemente; o canto mostra "Transição → …  %".
- **Automação**: na DAW aparece o parâmetro **Memória** (Manual, A…H). Desenha-o no arranjo para mudar de look nas secções da música. "Manual" não muda nada.
- **Biblioteca** (menu): 8 presets **Mugen** de fábrica + **os teus presets**, partilhados por todos os projetos. "Guardar look atual como preset…" pede um nome. Os ficheiros ficam em
  `~/Library/Application Support/Mugen/Mugen Visualizer/Presets/` (formato `.mvpreset`, texto simples — podes copiá-los para outro Mac). "Abrir pasta dos presets" abre-a no Finder.
- Presets Mugen: Túnel Âmbar, Nébula Lenta, Vitral Sagrado, Maré de Néon, Órbita Glitch, Osciloscópio Verde, Grelha no Lago, Jardim Mugen.

> Ficam fora dos looks (são definições, não aparência): Bypass, Sensibilidade, Sinc. DAW, Auto cena e Modo seguro.

### Janela Palco

O botão **Abrir Palco** abre uma janela só com os visuais. Arrasta-a para o segundo ecrã ou projetor e carrega em **F** (ou duplo-clique) para ecrã inteiro; **Esc** sai. O cursor esconde-se sozinho. Enquanto o Palco está aberto, a pré-visualização no plugin baixa para 30 fps para poupar a GPU. Fechar o plugin fecha também o Palco.

> O Modo seguro reduz flashes mas não é uma garantia médica. Em público, avisa que há luzes intermitentes.

---

## Compilar (no GitHub, sem Xcode no teu Mac)

O ficheiro `.github/workflows/build-macos.yml` faz tudo: descarrega o VST3 SDK, verifica os shaders, compila para Intel + Apple Silicon, corre o teste oficial da Steinberg, assina e empacota.

Resultado: separador **Actions** → última execução → **Artifacts** → `MugenVisualizer-macOS`.

## Instalar no Mac

1. Descompacta o `MugenVisualizer-macOS.zip` (às vezes dentro de outro zip — descompacta os dois).
2. Copia `MugenVisualizer.vst3` para:
   `/Library/Audio/Plug-Ins/VST3/` (todos os utilizadores)
   ou `~/Library/Audio/Plug-Ins/VST3/` (só o teu utilizador)
3. Retira a quarentena no Terminal:
   ```bash
   sudo xattr -dr com.apple.quarantine /Library/Audio/Plug-Ins/VST3/MugenVisualizer.vst3
   ```
4. Se o Mac continuar a bloquear, assina localmente:
   ```bash
   sudo codesign --force --deep --sign - /Library/Audio/Plug-Ins/VST3/MugenVisualizer.vst3
   ```
5. Reabre a DAW e faz um novo scan de plugins.

---

## Estrutura do projeto

```
CMakeLists.txt                  receita de compilação
.github/workflows/build-macos.yml   compilação automática no GitHub
resource/visuals.metal          shaders da GPU (cenas, feedback, pós-processamento)
resource/Info.plist             identidade do bundle macOS
source/params.*                 tabela de todos os parâmetros
source/presets.*                looks: memórias, presets (texto) e presets Mugen
source/plugin.*                 plugin VST3 (áudio passa intacto + análise)
source/factory.cpp              nome, fabricante e categoria
source/dsp/audioanalyzer.*      FFT, bandas, beats, BPM, forma de onda
source/dsp/fft.h                FFT própria (sem dependências)
source/shared/triplebuffer.h    ponte sem bloqueios áudio → interface
source/ui/visualview_mac.mm     interface macOS (Cocoa + Metal)
```

## Histórico

- **0.0.4** — memórias A–H no projeto, parâmetro Memória automatizável, Transição em tempos/compassos com fusão de cenas e paletas, Biblioteca com 8 presets Mugen e presets do utilizador em disco.
- **0.0.3** — 5 lentes fotográficas (Película, Fuga de luz, Bokeh, Dupla exposição, Reflexo), Grão, editor de paleta com 4 cores (paleta Personalizada). Projetos da 0.0.2 abrem com a mesma paleta.
- **0.0.2** — sincronização com a DAW, acentos fortes, Modo seguro, janela Palco, cena automática, duplo-clique para repor, cenas Maré e Vitral. Projetos feitos com a 0.0.1 abrem com a mesma cena.
- **0.0.1** (mostrava "v1.0") — primeira versão: 5 cenas, feedback, simetria, glitch, 13 controlos.

## Próximas fases

- 0.0.5 — cenas Raiz, Pólen e Tinta (com desenho), notas MIDI para mudar de cena
- Depois — sidechain, Syphon, gravação de vídeo, versão Windows

---

VST é marca registada da Steinberg Media Technologies GmbH. O VST3 SDK é usado sob licença MIT.
