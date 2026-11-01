# Mugen Visualizer

**Plugin VST3 de visuais audio-reativos — Made by Mugen**

Versão atual: **0.0.12** · esquema de versões: 0.0.2 → 0.0.3 → 0.0.4 …

Coloca-se em qualquer pista (Ableton, Bitwig…) e transforma todo o som que passa por ele em visuais em tempo real, desenhados pela GPU (Metal). O som **não é alterado**: o plugin só o "ouve".

Inspirado no fluxo de nós com feedback do TouchDesigner e na ideia de visuais dentro da DAW do Photism, mas com cenas, motor e interface próprios.

---

## O que analisa no áudio

| Medida | Para que serve nos visuais |
|---|---|
| Espetro em 64 bandas (30 Hz – 18 kHz) | formas, raios, barras, vitral |
| Graves / médios / agudos | zoom, distorção, faíscas |
| Volume (RMS) e pico | tamanho e espessura |
| Brilho do som (centro espetral) | deriva de cor |
| Transientes + beats do kick | pulsos, flashes, glitch, ondulações |
| Acentos fortes (o "drop", ou um beat depois de uma pausa) | mudam a estrutura de cada cena |
| Tempo e compasso da DAW | pulsos na grelha, rotação presa ao compasso, cena automática |
| BPM estimado | mostrado no canto |
| Largura estéreo | rotação extra |

## Cenas

São **15**. Carrega em **Tab** (ou clica no nome da cena, no canto inferior esquerdo dos visuais) para abrir a **galeria de cenas**.

- **1 · Túnel** — contorno espetral circular que o feedback transforma em túnel infinito
- **2 · Nébula** — nuvens de ruído fractal que respiram com o volume
- **3 · Órbita** — anel de barras espetrais com partículas em órbita
- **4 · Maré** — superfície de água vista de cima; cada beat é uma pedra que lança ondas
- **5 · Vitral** — vidro colorido em células; cada célula acende com a sua frequência
- **6 · Pólen** — milhares de grãos levados pelo vento; os médios juntam-nos em nuvens, os agudos fazem-nos cintilar, os beats sopram-nos para fora

**Geometria sagrada**

- **7 · Sólidos** — cinco sólidos encaixados: dodecaedro, icosaedro, cubo, estrela-tetraedro e uma estrela pequena em contra-rotação (96 arestas). Pulsos de luz correm pelas arestas em cada beat; halos, vértices que acendem com os agudos, esferas envolventes; os acentos "explodem" os sólidos.
- **8 · Yantra** — 9 triângulos entrelaçados que formam o mosaico de pequenos triângulos (cores alternadas), dois anéis de pétalas com nervuras, três círculos, três quadrados com portas em T, e raios do ponto central em cada beat.
- **9 · Áurea** — retângulo de ouro dividido em 12 quadrados de Fibonacci com a espiral áurea verdadeira, sementes de girassol (ângulo de ouro) e um pentagrama em contra-rotação.
- **11 · Metatron** — o Cubo de Metatron em três níveis encaixados (cada um 30° rodado e 1/√3 menor). Em cada acento as 78 linhas voltam a ser traçadas uma a uma.
- **12 · Toro** — círculos que passam todos pelo centro, em perspetiva e em duas camadas contrárias. Cada acento muda o número de círculos (12 a 30); os beats soltam anéis para fora.
- **13 · Templo** — geometria sagrada em **3D a sério**: um fractal de dobras com simetria octaédrica, visto num túnel caleidoscópico em que se mergulha sem fim. Luz nas arestas, nevoeiro e brilho. Os graves aceleram a viagem, os beats acendem a luz, os acentos reconstroem a arquitetura. É a cena mais pesada para a GPU.

**3D (estúdio)** — cenas com objetos 3D a sério: luz de estúdio, reflexos, sombras suaves, oclusão, profundidade de campo. **Rotação** gira a câmara à volta do objeto, **Inclinação** sobe/desce a câmara, **Zoom** aproxima. Nestas cenas o feedback fica curto para o objeto ficar nítido.

- **14 · Mercúrio** — metal líquido: sete gotas de mercúrio cromado que orbitam e se fundem; os graves colam-nas, cada banda incha uma gota, os médios ondulam a superfície, os acentos afastam-nas. Reflexos de estúdio, película iridescente, chão escuro e brilhante com sombras suaves.
- **15 · Giroscópio** — esfera armilar de ouro: quatro anéis gravados a girar em eixos diferentes à volta de um núcleo de plasma que é a única luz (sombras suaves dos anéis uns nos outros). Fios de luz embutidos nos anéis correm com o espetro; três planetas viajam nos anéis. Os graves aceleram o giro e incham o núcleo.

**Bloom** (controlo novo, todas as cenas): as luzes fortes espalham um brilho suave à volta, como numa câmara de cinema. 0% = desligado.

**Desempenho** (controlo novo, fica no projeto mas não nos looks): **Eco** (30 imagens/s, resolução interna até 0,7 MP, menos passos nas cenas 3D, bloom leve) · **Equilibrado** (por defeito: 60 imagens/s, até 1,6 MP) · **Máximo** (60 imagens/s, resolução do ecrã inteiro sempre que a GPU aguenta).

**Motor de imagem (0.0.11)**: tonemap de cinema (ACES), bloom, pontilhado anti-"degraus" e **resolução dinâmica** — o plugin mede quanto tempo a GPU demora em cada imagem e baixa/sobe a resolução interna sozinho (entre 50% e 100%, no máximo ~1,6 megapíxeis) para manter a fluidez. As pré-visualizações da galeria fazem o mesmo.

**Traço e Inclinação** (para a geometria sagrada: Yantra, Áurea, Metatron, Toro)

- **Traço**: Clássico (linha fina), **Néon** (núcleo + brilho largo, por defeito), **Giz** (grão de pó), **Ouro** (metal dourado com halo) e **Tinta** (traço cheio e firme).
- **Inclinação**: põe o desenho num plano inclinado, visto em perspetiva 3D, com uma oscilação lenta.
- Por trás de todas aparecem anéis concêntricos e raios muito ténues que dão profundidade ao fundo.

**Imagem**

- **10 · Imagem** — a tua imagem, com 8 tratamentos (controlo **Imagem**): Respirar, Mosaico (hexágonos), Relevo (luz a passar), Pontilhismo (pontos que rodam a cada beat), Líquido, **Droste** (a imagem dentro de si mesma, em espiral para dentro), **Estilhaços** (parte-se em vidro e os kicks afastam os cacos) e **Caleidoscópio** (espelhos com a imagem a deslizar por dentro). **Os controlos mexem na imagem**: Zoom (afastar mostra-a em espelho, tipo caleidoscópio), Rotação (faz rodar), Distorção (ondula), Matiz (roda as cores), **Tingir** (pinta-a com a Paleta), Reação ao beat, Feedback (rastos quando se mexe), além de Simetria, Glitch, Lentes, Grão e Brilho. Com o Brilho por defeito e Tingir a 0, as cores ficam iguais às do ficheiro.

### Janela: só visuais, painel com a tecla C

- O plugin abre numa **janela quadrada só com os visuais**, sem controlos.
- **C** (ou o botão **⚙ Controlos** no canto inferior direito dos visuais) mostra o painel de controlos: a janela **cresce para baixo** e os visuais ficam do mesmo tamanho. **C** outra vez (ou **⌄ Esconder**) volta à janela quadrada.
- Se a DAW não deixar o plugin mudar o tamanho da janela, o painel aparece **por cima** da parte de baixo dos visuais, meio transparente.
- O plugin lembra-se do tamanho da janela e se o painel estava aberto enquanto o projeto estiver aberto.

### Galeria de cenas (Tab)

- **Tab** (ou clique no nome da cena no canto inferior esquerdo dos visuais) abre a galeria: um cartão escuro por cima do plugin com as 13 cenas em quadrados, **cada uma a mexer ao vivo com o teu som e o teu look** (paleta, simetria, feedback, lente…).
- A cena atual tem a moldura **dourada**. **Clica** numa cena para mudar para ela (com a Transição escolhida) — a galeria fecha-se.
- **🎲 Cena aleatória** escolhe outra cena qualquer (nunca a mesma; a Imagem só se houver imagem). **Fechar**, **Tab**, **Esc** ou um clique fora do cartão fecham a galeria.
- Enquanto a galeria está aberta os visuais principais baixam para 30 fps para poupar a GPU. As pré-visualizações correm a 15 fps e em resolução reduzida.
- **Faixa da cena** (canto inferior esquerdo, sempre visível): **‹ 3 · Órbita ›** — as setas mudam para a cena anterior/seguinte, o nome abre a galeria.

**Teclas** (clica primeiro nos visuais para eles receberem as teclas; na DAW algumas teclas podem estar reservadas):

| Tecla | Faz |
|---|---|
| Tab / ⇧Tab | abre/fecha a galeria |
| ← / → | cena anterior / seguinte (salta a Imagem se não houver imagem) |
| D | 🎲 aleatório (tudo) |
| ⇧D | 🎲 só a imagem |
| C | mostra/esconde o painel de controlos |
| Esc / Enter | fecha a galeria |

No **Palco** funcionam também ← → e D (F continua a ser ecrã inteiro).

### 🎲 Aleatório

O botão **🎲** (ao lado de "Abrir Palco") cria um look novo, **nunca repetido** (o plugin lembra-se dos últimos 1024 e rejeita os parecidos), com a **Transição** escolhida.

- **Clique**: muda tudo. **Alt + clique**: muda tudo menos a cena.
- **Botão direito**: escolher só *Cena e cores*, só *Movimento* (feedback, zoom, rotação, distorção) ou só *Efeitos* (glitch, lente, grão, simetria, tratamento da imagem) — e **Desfazer aleatório** para voltar ao look anterior.
- Os valores não são ruído puro: o glitch sai quase sempre baixo, às vezes médio e raramente forte; o brilho nunca fica escuro demais; as paletas Personalizadas geradas são harmoniosas (análogas, complementares, tríades…). Com uma imagem carregada, a cena Imagem também pode sair.
- **🎲 Imagem**: quando há uma imagem importada aparece um botão **🎲 Imagem** no canto inferior direito dos visuais (também no menu Imagem e no botão direito do 🎲). Muda **só o que diz respeito à imagem** — tratamento, Tingir, zoom, rotação, distorção, matiz, paleta, lente, grão, glitch, simetria e feedback — e fica sempre na cena Imagem. Também nunca repete.
- **Na DAW**: o parâmetro **Aleatório (gatilho)** gera um look novo cada vez que passa de Off para On — desenha "piscadelas" na automação para mudar de look ao ritmo da música.

### Imagens (arrastar e colar)

- **Arrasta** uma imagem do Finder, do navegador ou do Photos para cima do plugin (ou do Palco), ou **copia** uma imagem e carrega **⌘V** com o plugin à frente.
- Também: menu **Imagem** → "Colar imagem", "Escolher ficheiro…", "Mostrar cena Imagem", "Tirar cores da imagem", "Remover imagem".
- A imagem é reduzida a no máximo **3840 px** (4K) e guardada **dentro do projeto** (JPEG de alta qualidade). As 4 cores principais vão para a paleta **Personalizada**, e o plugin muda para a cena **Imagem** com a transição escolhida.
- Funciona com JPEG, PNG, HEIC, TIFF, GIF, WebP, PDF… (tudo o que o macOS abre).
- As memórias e presets não guardam a imagem: a imagem fica no projeto.

### Pincel (desenhar)

Em **qualquer cena**, clica e arrasta sobre os visuais (no plugin ou no Palco) para desenhar. Funciona com rato, trackpad e caneta/tablet — a **pressão** da caneta (ou do trackpad Force Touch) muda a espessura, e os graves fazem o traço respirar. Os traços ficam no feedback: com **Feedback** alto duram muito, com baixo desaparecem depressa. A Simetria espelha o que desenhas.

### Notas MIDI

O plugin tem uma entrada MIDI. O controlo **Notas MIDI** escolhe o que as notas fazem:

| Modo | O que fazem as notas (em qualquer oitava) |
|---|---|
| Off | nada |
| Cenas | Dó=Túnel · Dó#=Nébula · Ré=Órbita · Ré#=Maré · Mi=Vitral · Fá=Pólen · Fá#=Sólidos · Sol=Yantra · Sol#=Áurea · Lá=Imagem · **Lá#=cena anterior** · **Si=cena seguinte**. Na oitava alta (MIDI 84 e acima = **Dó5** no Ableton): Dó=Metatron · Dó#=Toro · Ré=Templo · Ré#=Mercúrio · Mi=Giroscópio (as outras notas dessa oitava funcionam como nas outras oitavas) |
| Memórias | Dó, Dó#, Ré, Ré#, Mi, Fá, Fá#, Sol = memórias A…H (memórias vazias são ignoradas) |
| Só pulsos | as notas só dão pulsos |

Em todos os modos (menos Off) cada nota dá também um **pulso** com a força da velocity. As mudanças de cena usam a **Transição** escolhida.

**Ableton:** cria uma pista MIDI; em "MIDI To" escolhe a pista onde está o Mugen Visualizer e, por baixo, "Mugen Visualizer". **Bitwig:** numa pista de instrumento/nota, envia as notas para a pista do plugin (Note Receiver) ou põe o plugin depois de um clip de notas.

Em cada **acento forte** a cena muda de estrutura: o Túnel muda o número de pétalas e lança uma onda de choque, a Nébula salta para outra zona, a Órbita muda o número de barras e o Vitral corta o vidro de outra forma.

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
- **Biblioteca** (menu): 17 presets **Mugen** de fábrica + **os teus presets**, partilhados por todos os projetos. "Guardar look atual como preset…" pede um nome. Os ficheiros ficam em
  `~/Library/Application Support/Mugen/Mugen Visualizer/Presets/` (formato `.mvpreset`, texto simples — podes copiá-los para outro Mac). "Abrir pasta dos presets" abre-a no Finder.
- Presets Mugen: Túnel Âmbar, Nébula Lenta, Vitral Sagrado, Maré de Néon, Órbita Glitch, Jardim Mugen, Pólen Dourado, Sólidos em Órbita, Yantra Dourado, Girassol Áureo, Metatron Vivo, Toro de Luz, Templo Infinito, Medalha de Ouro, Quadro de Giz, **Mercúrio Líquido**, **Giroscópio de Ouro**.
- Presets e memórias guardados com versões antigas continuam a abrir; se usavam uma cena que saiu, passam para a mais parecida (ver Histórico).

> Ficam fora dos looks (são definições, não aparência): Bypass, Sensibilidade, Sinc. DAW, Auto cena, Modo seguro, Notas MIDI e Aleatório (gatilho).

### Janela Palco

O botão **Abrir Palco** (no painel de controlos — carrega em **C** para o ver) abre uma janela só com os visuais. Arrasta-a para o segundo ecrã ou projetor e carrega em **F** (ou duplo-clique) para ecrã inteiro; **Esc** sai. O cursor esconde-se sozinho. Enquanto o Palco está aberto, a pré-visualização no plugin baixa para 30 fps para poupar a GPU. Fechar o plugin fecha também o Palco.

> O Modo seguro reduz flashes mas não é uma garantia médica. Em público, avisa que há luzes intermitentes.

---

## Desempenho: o Ableton trata do som, o plugin trata da imagem

Desde a 0.0.12 o trabalho está separado:

- **Thread de áudio do Ableton** (a que não pode falhar): o plugin só passa o som tal e qual e, **apenas enquanto há visuais abertos**, copia as amostras para uma memória partilhada sem bloqueios. Nada de FFT, nada de cálculos. Com o editor fechado o custo é praticamente zero.
- **Thread da interface**: quando uma imagem vai ser desenhada, o plugin analisa o som que chegou desde a imagem anterior (FFT, 64 bandas, beats, BPM) — uma vez, partilhado pelo editor, Palco e galeria.
- **GPU**: desenha tudo. Resolução interna dinâmica, menos imagens por segundo quando não há som há 4 s (modo repouso: 20/s), quando o Palco ou a galeria estão abertos (a vista do plugin passa para metade) e **pára completamente** quando a janela não se vê (minimizada, tapada, noutro ecrã/Space). As pré-visualizações da galeria correm a 12/s e só as que estão à vista.
- Com o painel escondido, o plugin deixa de atualizar os controlos.

Medido num teste (60 s de áudio estéreo a 48 kHz): na 0.0.11 a thread de áudio gastava ~0,49 % de um núcleo; na 0.0.12 gasta **0,001 %** com os visuais fechados e **0,06 %** com eles abertos.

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
source/imagepalette.*           tirar as 4 cores principais de uma imagem (k-means)
source/randomizer.*             botão 🎲: looks aleatórios sem repetições
source/geometry.*               vértices 3D dos Sólidos (calculados no CPU)
source/plugin.*                 plugin VST3 (áudio passa intacto + análise)
source/factory.cpp              nome, fabricante e categoria
source/dsp/audioanalyzer.*      FFT, bandas, beats, BPM, forma de onda
source/dsp/fft.h                FFT própria (sem dependências)
source/shared/triplebuffer.h    ponte sem bloqueios áudio → interface
source/ui/visualview_mac.mm     interface macOS (Cocoa + Metal)
```

## Histórico

- **0.0.12** — **otimização**: a análise do som saiu da thread de áudio (o Ableton só passa o som; o plugin analisa do lado gráfico e só quando há visuais abertos), pausa quando a janela não se vê, modo repouso sem som, galeria só anima o que está à vista, painel escondido não gasta nada; controlo **Desempenho** (Eco · Equilibrado · Máximo). Saíram as cenas **Réptil** e **Medusa** (ficam 15; projetos e presets antigos abrem na Templo e na Nébula).
- **0.0.11** — visual "premium": motor com bloom, tonemap de cinema e resolução dinâmica; kit 3D partilhado (luz de estúdio, reflexos, sombras suaves, oclusão, pó com profundidade); cenas 3D novas **Mercúrio**, **Giroscópio** e **Medusa**; **Réptil refeito de raiz** (coroa de chifres, escamas iridescentes, abertura em 4 pétalas, ser de vidro com núcleo, halo e raios); controlo **Bloom**; 3 presets Mugen novos. Projetos da 0.0.10 abrem com a mesma cena.
- **0.0.10** — cena **Réptil**: cabeça de alienígena reptiliano em 3D que se abre ao meio e revela outra cabeça lá dentro, olhos que seguem o rato, colar de espinhos e anéis em órbita; controlo **Abertura**; 2 presets Mugen novos; o plugin abre numa **janela quadrada só com visuais** e o painel aparece/esconde com **C** ou com o botão ⚙ Controlos. Projetos da 0.0.9 abrem com a mesma cena.
- **0.0.9** — **galeria de cenas** (Tab) com pré-visualizações ao vivo de todas as cenas, faixa "‹ cena ›" por cima dos visuais e teclas (← → D ⇧D Tab Esc), também no Palco; saíram as cenas **Grelha, Onda, Raiz, Tinta e Flor da Vida** (ficam 13); os shaders passam a ser compilados uma só vez e partilhados por todas as vistas. **O pincel continua**: desenhar com o rato/caneta funciona em todas as cenas. Projetos, memórias e presets antigos abrem na mesma: Grelha → Vitral, Onda → Maré, Raiz → Pólen, Tinta → Nébula, Flor da Vida → Metatron. Presets Mugen dessas cenas saíram (ficam 15); Quadro de Giz passou para a Áurea.
- **0.0.8** — cena 3D Templo (raymarching); Traço (Clássico, Néon, Giz, Ouro, Tinta) e Inclinação 3D para a geometria sagrada, com rede de fundo; 3 tratamentos de imagem novos (Droste, Estilhaços, Caleidoscópio); botão 🎲 Imagem (aleatório só da imagem); 3 presets Mugen novos. Projetos da 0.0.7 abrem com a mesma cena e o mesmo tratamento de imagem.
- **0.0.7** — a imagem passa a obedecer aos controlos (Zoom, Rotação, Distorção, Matiz e o novo Tingir); geometria sagrada muito mais complexa (Flor da Vida, Sólidos, Yantra, Áurea); cenas Metatron e Toro; botão 🎲 Aleatório sem repetições, com modos e Desfazer; parâmetro Aleatório (gatilho) para a DAW; 2 presets Mugen novos.
- **0.0.6** — geometria sagrada: Flor da Vida, Sólidos, Yantra, Áurea; cena Imagem com 5 tratamentos; arrastar/colar imagens até 4K guardadas no projeto, com cores tiradas para a paleta; 4 presets Mugen novos. Projetos da 0.0.5 abrem com a mesma cena.
- **0.0.5** — cenas Raiz, Pólen e Tinta; pincel com rato/caneta (com pressão) em todas as cenas; entrada MIDI com modos Cenas, Memórias e Só pulsos; 4 presets Mugen novos. Projetos da 0.0.4 abrem com a mesma cena.
- **0.0.4** — memórias A–H no projeto, parâmetro Memória automatizável, Transição em tempos/compassos com fusão de cenas e paletas, Biblioteca com 8 presets Mugen e presets do utilizador em disco.
- **0.0.3** — 5 lentes fotográficas (Película, Fuga de luz, Bokeh, Dupla exposição, Reflexo), Grão, editor de paleta com 4 cores (paleta Personalizada). Projetos da 0.0.2 abrem com a mesma paleta.
- **0.0.2** — sincronização com a DAW, acentos fortes, Modo seguro, janela Palco, cena automática, duplo-clique para repor, cenas Maré e Vitral. Projetos feitos com a 0.0.1 abrem com a mesma cena.
- **0.0.1** (mostrava "v1.0") — primeira versão: 5 cenas, feedback, simetria, glitch, 13 controlos.

## Próximas fases

- Depois — sidechain, Syphon, gravação de vídeo, versão Windows

---

VST é marca registada da Steinberg Media Technologies GmbH. O VST3 SDK é usado sob licença MIT.
