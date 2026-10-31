# Mugen Visualizer

**Plugin VST3 de visuais audio-reativos — Made by Mugen**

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
| Transientes + beats do kick | pulsos, flashes, glitch |
| BPM estimado | mostrado no canto |
| Largura estéreo | rotação extra |
| Forma de onda estabilizada | cena *Onda* |

## Cenas

1. **Túnel** — contorno espetral circular que o feedback transforma em túnel infinito
2. **Nébula** — nuvens de ruído fractal que respiram com o volume
3. **Grelha** — matriz de pontos instanciados, cada célula reage a uma banda
4. **Órbita** — anel de barras espetrais com partículas em órbita
5. **Onda** — osciloscópio com rastos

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

Todos os controlos são automatizáveis na DAW. **Alt + clique** num slider repõe o valor original. A janela pode ser redimensionada.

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
source/plugin.*                 plugin VST3 (áudio passa intacto + análise)
source/factory.cpp              nome, fabricante e categoria
source/dsp/audioanalyzer.*      FFT, bandas, beats, BPM, forma de onda
source/dsp/fft.h                FFT própria (sem dependências)
source/shared/triplebuffer.h    ponte sem bloqueios áudio → interface
source/ui/visualview_mac.mm     interface macOS (Cocoa + Metal)
```

## Próximas fases

- Janela separada / ecrã inteiro para projetar (VJ)
- Versão Windows (Direct3D 11)
- Mais cenas e presets
- Entrada MIDI para mudar de cena

---

VST é marca registada da Steinberg Media Technologies GmbH. O VST3 SDK é usado sob licença MIT.
