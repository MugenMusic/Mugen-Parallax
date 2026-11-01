# Mugen Visualizer

**Plugin VST3 de visuais audio-reativos — Made by Mugen**

Versão atual: **0.0.19** · esquema de versões: 0.0.2 → 0.0.3 → 0.0.4 …

Coloca-se em qualquer pista (Ableton, Bitwig…) e transforma todo o som que passa por ele em visuais em tempo real, desenhados pela GPU (Metal). O som **não é alterado**: o plugin só o "ouve".

Inspirado no fluxo de nós com feedback do TouchDesigner e na ideia de visuais dentro da DAW do Photism, mas com cenas, motor e interface próprios.

---

## O que analisa no áudio

| Medida | Para que serve nos visuais |
|---|---|
| Espetro em 64 bandas (30 Hz – 18 kHz) | lanternas, vértebras, luzes de vida, colunas da imagem |
| Graves / médios / agudos | velocidade da câmara, florestas, auroras, pétalas |
| Volume (RMS) e pico | tamanho e espessura |
| Brilho do som (centro espetral) | deriva de cor |
| Transientes + beats do kick | pulsos, flashes, glitch, ondulações |
| **Percussão** (caixa, palmas, toms) — 0.0.15 | lanternas, vértebras, relâmpagos, estrelas que explodem |
| **Hi-hats / shakers** — 0.0.15 | cintilar, pétalas, auroras, anéis holográficos, faíscas na imagem |
| **Melodia** (voz, synths, pads) — 0.0.15 | cordão do Draco, ouro dos torii, cidades da Gaia, cor das nebulosas, fluxo da imagem |
| **Efeitos / "ar"** (ruído, risers, reverbs) — 0.0.15 | névoa, grelha do Draco, dispersão cromática, deriva de cor |
| Acentos fortes (o "drop", ou um beat depois de uma pausa) | mudam a estrutura de cada cena |
| Tempo e compasso da DAW | pulsos na grelha, cena automática, transições em tempos/compassos |
| BPM estimado | mostrado no canto |
| Largura estéreo | rotação extra |

### Cada elemento do som faz uma coisa diferente (0.0.15)

Até à 0.0.14 quase tudo reagia só ao kick. Agora o plugin separa a música em **5 elementos** e cada cena dá a cada um o seu papel:

| | Kick | Percussão | Hi-hats | Melodia | Efeitos ("ar") |
|---|---|---|---|---|---|
| **Nagasaki** | ondas na água | algumas lanternas dão um clarão | rajadas de pétalas | os torii ficam dourados | a névoa sobe |
| **Gaia** | relâmpagos | mais relâmpagos, noutros sítios | auroras | acendem-se as luzes de vida | auroras mais fortes |
| **Draco** | pulso de luz pela espinha | vértebras soltas acendem | os anéis holográficos piscam | o cordão de energia aquece | a grelha acende |
| **Astra** | acelera o voo | estrelas explodem | as estrelas cintilam | cor das nebulosas | mais dispersão cromática |
| **Imagem** | pequeno brilho | "soco" de contraste | faíscas nas zonas claras | a imagem flui mais | a cor deriva devagar |

### Movimento mais estável (0.0.15)

O pequeno zoom-in/zoom-out que fazia tremer as cenas foi eliminado: o feedback já não faz zoom nas cenas 3D, os graves/médios/agudos são suavizados (sobem em ~60 ms e descem em ~300 ms), os pulsos sobem em ~25 ms em vez de saltar, o flash do beat é muito mais discreto e o raio da Esfera e a profundidade da imagem já não saltam no beat.

## Cenas (0.0.13: tudo novo, tudo em 3D · 0.0.15: + Astra)

Cinco cenas desenhadas na GPU em 3D a sério (raymarching): luz, reflexos, sombras suaves, nevoeiro, profundidade. Carrega em **Tab** (ou clica no nome da cena, em baixo à esquerda) para a **galeria**. Em todas: **Rotação** gira a câmara, **Inclinação** sobe/desce a câmara, **Zoom** aproxima, **Matiz** roda as cores, a **Paleta** pinta as luzes e os acentos de cada cena.

- **1 · Nagasaki** — um lago ao anoitecer. A câmara desliza sobre a água por uma fila infinita de **torii** lacados de vermelho (topo preto, como os verdadeiros). **Lanternas de papel** flutuam no lago (tōrō nagashi) e acendem cada uma com a sua banda do espetro; cada **beat atira uma pedra** à água e abre ondas; o lago é um **espelho** que reflete os torii, as lanternas e o céu. Ao fundo: **lua** grande, **Fuji** com neve, um **pagode** no monte, bruma em camadas. **Pétalas de sakura** caem em 3 profundidades (mais com os agudos, uma rajada em cada acento). Os graves empurram a câmara para a frente; os acentos acendem os torii à frente.
- **2 · Gaia** — a **Mãe Terra** vista do espaço: continentes com florestas, desertos, cordilheiras com sombra, gelo nos polos, oceanos com o **brilho do sol**, **nuvens** que rodam mais depressa e fazem sombra, atmosfera azul com o **poente** na linha dia/noite. A Terra **respira** com a música: o verde das florestas cresce com os graves e médios; no lado da noite acendem-se **luzes de vida bioluminescentes** ao ritmo do espetro; **auroras** dançam nos polos com os agudos; **relâmpagos** nas nuvens nos beats. Uma **lua** orbita; estrelas e via láctea atrás.
- **3 · Draco** — um **dragão sintético**: uma coluna vertebral biomecânica feita de anéis hexagonais de metal escuro com espinho dorsal e costelas, unidos por um **cordão de energia**, num vazio de néon com uma **grelha holográfica** em baixo e a **constelação do Dragão** no céu. **0.0.15: 4 formas** e uma **metamorfose** de 2,5 s entre elas (o corpo encolhe até ficar só o cordão, muda de forma e volta a crescer):
  - **Serpente** — serpenteia em S e a câmara voa ao lado.
  - **Espiral** — enrola-se à volta da câmara: voas por dentro da espiral.
  - **Trança** — três espinhas entrançadas a rodar umas à volta das outras.
  - **Anel** — o dragão morde a cauda (ouroboros) e a câmara orbita-o por cima.

  Controlo **Forma** (secção DRACO do painel): **Auto** (por defeito — muda de forma em cada drop e, sem drops, a cada ~28 s) ou uma forma fixa.
- **5 · Astra** (nova na 0.0.15) — **voo através de um campo de estrelas** denso. As estrelas nascem minúsculas no ponto de fuga e vêm na tua direção, cada vez maiores e mais rápidas, e esticam-se em **riscos radiais com dispersão cromática** (o vermelho à frente, o azul atrás, como numa lente real). De vez em quando passa ao lado uma **estrela grande e desfocada** (bokeh) com aro cromático e clarão em cruz; atrás, **nebulosas** finas a escorrer e o brilho do núcleo galáctico. Nos drops há um **salto ao hiperespaço** (riscos longos e um anel de luz). **Rotação** faz rolar a nave, **Inclinação** move o ponto de fuga.

  **Secção ASTRA do painel**: **Densidade** (quantas estrelas) · **Dispersão** (separação RGB dos riscos) · **Velocidade** (velocidade de cruzeiro; os graves e os drops aceleram).
- **4 · Imagem** — cola (**⌘V**) ou arrasta qualquer imagem — um screenshot, uma capa, uma foto — e ela ganha vida com a música. 9 efeitos (controlo **Imagem**):
  - **Líquidos** (a imagem derrete, flui e volta a formar-se ao ritmo — com uma "respiração" lenta, os graves derretem mais, os beats dão um empurrão):
    - **Mármore** — a imagem vira tinta marmoreada que se enrola sobre si mesma.
    - **Arrasto** — pinceladas: a imagem é arrastada ao longo de um campo de fluxo.
    - **Derreter** — a imagem escorre para baixo em gotas.
    - **Redemoinho** — três vórtices viajam e torcem a imagem.
    - **Cromado** — mármore em metal líquido: relevo, reflexos de estúdio e brilho.
  - **3D**: **Relevo 3D** (baixo-relevo com luz rasante e sombras), **Janela** (fotografia viva com parallax), **Túnel** (a imagem forra um túnel infinito), **Esfera** (um planeta com a tua imagem). As cores também derretem com a Fluidez.

  **Secção IMAGEM do painel** (aparece só nesta cena — na 0.0.15 o Draco e a Astra também têm a sua secção, com os botões **Colar ⌘V**, **Limpar imagem** e **🎲 Imagem**):

  | Controlo | O que faz |
  |---|---|
  | Imagem | o efeito (Mármore … Esfera) |
  | Velocidade | rapidez do fluxo (os graves aceleram-no) |
  | Escala | tamanho das formas: grandes manchas ↔ remoinhos finos |
  | Detalhe | camadas do fluxo: liso ↔ muito detalhado |
  | Fluidez | quanto a imagem derrete (0 = parada) |
  | Contraste | contraste e intensidade das cores |
  | Mistura | 0 = imagem original · 100% = só efeito |
  | Espelho | Nenhum · Horizontal · Vertical · **Quádruplo** (manchas tipo Rorschach) |
  | Tingir | pinta a imagem com a Paleta |

  Nos efeitos 3D: **Distorção** = profundidade do relevo; Rotação/Inclinação/Zoom mexem a câmara.

**Bloom** (todas as cenas): as luzes fortes espalham um brilho suave à volta. 0% = desligado.

**Desempenho** (fica no projeto mas não nos looks): **Eco** (30 imagens/s, resolução interna até 0,7 MP, menos passos no 3D, bloom leve) · **Equilibrado** (por defeito: 60/s, até 1,6 MP) · **Máximo** (60/s, resolução total sempre que a GPU aguenta).

**Motor de imagem**: tonemap de cinema (ACES), bloom, pontilhado anti-"degraus" e **resolução dinâmica** (o plugin mede quanto tempo a GPU demora e ajusta sozinho a resolução interna).

### Janela: só visuais, painel com a tecla C

- O plugin abre numa **janela quadrada só com os visuais**, sem controlos.
- **C** (ou o botão **⚙ Controlos** no canto inferior direito dos visuais) mostra o painel de controlos: a janela **cresce para baixo** e os visuais ficam do mesmo tamanho. **C** outra vez (ou **⌄ Esconder**) volta à janela quadrada.
- Se a DAW não deixar o plugin mudar o tamanho da janela, o painel aparece **por cima** da parte de baixo dos visuais, meio transparente.
- O plugin lembra-se do tamanho da janela e se o painel estava aberto enquanto o projeto estiver aberto.

### Galeria de cenas (Tab)

- **Tab** (ou clique no nome da cena no canto inferior esquerdo dos visuais) abre a galeria: um cartão escuro por cima do plugin com as 5 cenas em quadrados, **cada uma a mexer ao vivo com o teu som e o teu look** (paleta, simetria, feedback, lente…).
- A cena atual tem a moldura **dourada**. **Clica** numa cena para mudar para ela (com a Transição escolhida) — a galeria fecha-se.
- **🎲 Cena aleatória** escolhe outra cena qualquer (nunca a mesma; a Imagem só se houver imagem). **Fechar**, **Tab**, **Esc** ou um clique fora do cartão fecham a galeria.
- Enquanto a galeria está aberta os visuais principais baixam para 30 fps para poupar a GPU. As pré-visualizações correm a 15 fps e em resolução reduzida.
- **Faixa da cena** (canto inferior esquerdo, sempre visível): **‹ 5 · Astra ›** — as setas mudam para a cena anterior/seguinte, o nome abre a galeria.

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
- **Botão direito**: escolher só *Cena e cores*, só *Movimento* (rasto, zoom, rotação, distorção, formas) ou só *Efeitos* (glitch, lente, grão, simetria, inclinação) — e **Desfazer** (volta ao look anterior, também depois de um Repor), **↺ Repor tudo** e **🔓 Tirar todos os cadeados**.
- **🔒 Cadeados** (0.0.17): cada controlo tem um cadeado pequeno ao lado do nome. Com o cadeado fechado, **nem o aleatório nem o Repor mexem nesse controlo** — por exemplo, fecha a Paleta e o Zoom e carrega no 🎲 as vezes que quiseres: muda tudo o resto. Os cadeados ficam guardados no projeto (também valem para o gatilho Aleatório da DAW).
- **🎲 por separador** (0.0.17): em cada separador do painel (Cor e luz, Câmara, Som, Efeitos e o da cena) há um **🎲** que só mexe nesse separador — "quero outra câmara mas as mesmas cores".
- **↺ Repor** (0.0.17): o botão **↺** ao lado do 🎲 põe todos os controlos nos valores originais (menos a cena e os que têm cadeado); o **↺ Repor** de cada separador só repõe esse separador. Desfaz-se com o botão direito do 🎲 → Desfazer.
- O aleatório só mexe no que se vê: os controlos de outras cenas (ex.: a Forma do Draco quando estás na Astra) ficam como estão, e um look só conta como "novo" se for diferente à vista.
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

Em **qualquer cena**, clica e arrasta sobre os visuais (no plugin ou no Palco) para desenhar. Funciona com rato, trackpad e caneta/tablet — a **pressão** da caneta (ou do trackpad Force Touch) muda a espessura, e os graves fazem o traço respirar. Com **Rasto** alto os traços deixam um eco. A Simetria espelha o que desenhas.

### Notas MIDI

O plugin tem uma entrada MIDI. O controlo **Notas MIDI** escolhe o que as notas fazem:

| Modo | O que fazem as notas (em qualquer oitava) |
|---|---|
| Off | nada |
| Cenas | Dó=Nagasaki · Dó#=Gaia · Ré=Draco · Ré#=Imagem · Mi=Astra · **Lá#=cena anterior** · **Si=cena seguinte** |
| Memórias | Dó, Dó#, Ré, Ré#, Mi, Fá, Fá#, Sol = memórias A…H (memórias vazias são ignoradas) |
| Só pulsos | as notas só dão pulsos |

Em todos os modos (menos Off) cada nota dá também um **pulso** com a força da velocity. As mudanças de cena usam a **Transição** escolhida.

**Ableton:** cria uma pista MIDI; em "MIDI To" escolhe a pista onde está o Mugen Visualizer e, por baixo, "Mugen Visualizer". **Bitwig:** numa pista de instrumento/nota, envia as notas para a pista do plugin (Note Receiver) ou põe o plugin depois de um clip de notas.

Em cada **acento forte** (o "drop"): em Nagasaki acendem-se os torii à frente e cai uma rajada de pétalas; em Gaia as nuvens agitam-se; em Draco o pulso de luz atravessa a espinha e (em Auto) muda de forma; em Astra há um salto ao hiperespaço.

## Controlos (0.0.16: painel por separadores)

O painel mostra **um separador de cada vez**. Cada controlo tem por baixo uma frase que diz o que faz (e o mesmo ao passar o rato). Ao mexer num controlo, aparece no canto dos visuais o nome, o valor e o que faz. Os controlos que não fazem nada na situação atual ficam **apagados**, com o motivo a laranja (por exemplo "escolhe primeiro uma Lente" ou "cola uma imagem primeiro"). Na 0.0.16 **todos os controlos funcionam em todas as cenas**.

| Separador | Controlos |
|---|---|
| **Cena** | Cena · Transição · Cena automática · **Modo automático** · Aleatório (gatilho) e os botões **🎲 Só a cena** e **🎲 Cena + look**. A linha de cima descreve a cena e a que elemento do som reage cada coisa. |
| **✦ Imagem / Draco / Astra** | os controlos próprios da cena atual (Nagasaki e Gaia não têm: o separador fica "—") |
| **Cor e luz** | Paleta · Matiz · Brilho · Bloom |
| **Câmara** | Zoom · Rotação · Inclinação · **Distorção** (o espaço ondula como ar quente; os graves aumentam) · **Rasto** (eco do movimento: 0 = nítido, 100% = rastos longos — era o "Feedback") |
| **Som** | Sensibilidade (ganho da análise, não mexe no som) · Suavidade · Beat (força dos pulsos) · Sinc. DAW · Notas MIDI |
| **Efeitos** | Simetria · Glitch · Lente · Lente int. · Grão |
| **Sistema** | Modo seguro (no máximo ~3 pulsos por segundo, sem flash nem glitch) · Desempenho (Eco · Equilibrado · Máximo) |

Na **Astra** a Rotação faz a nave **rolar** (a velocidade do rolar), o Zoom é a abertura da lente e a Distorção enrola o espaço num remoinho. Na **Imagem** (efeitos líquidos) o Zoom aproxima, a Rotação roda e a Inclinação dá perspetiva à imagem; nos efeitos 3D o Contraste, a Mistura e o Espelho também passaram a funcionar.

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
- **Transição** (controlo no painel): Corte, 1 tempo, 2 tempos, 1, 2, 4 ou 8 compassos. Segue o tempo da DAW (ou o BPM estimado, ou 120). O canto mostra "Transição → …  %". **0.0.18 — transições fluidas**: a cena antiga avança na tua direção e passa por ti enquanto a nova chega de longe e nasce do centro por uma fronteira orgânica (com um fio de luz da paleta e um pouco de rasto de movimento); a **Simetria** abre os espelhos antigos e fecha os novos em vez de saltar; os **efeitos da imagem** (ex.: Mármore → Esfera) passam de um para o outro da mesma forma; as paletas fundem-se e as lentes trocam suavemente; na Cena automática em Sequência a cena nova entra durante o 1.º compasso em vez de um corte seco.

### Cena automática e cenas aleatórias (0.0.18)

| Controlo | O que faz |
|---|---|
| **Cena automática** | Off · 4 · 8 · 16 compassos — de quanto em quanto tempo muda |
| **Modo automático** | **Sequência** (as cenas por ordem, como antes) · **Cena aleatória** (outra cena ao calhas, mantém os efeitos) · **Cena + look** (outra cena ao calhas **e todos os efeitos sorteados para ela**) |

- Os modos aleatórios funcionam também com a DAW parada (contam o tempo a 120 BPM) e usam a **Transição** escolhida.
- Respeitam os **🔒 cadeados**: com cadeado na **Cena**, o modo Cena + look muda só os efeitos e a cena fica; com cadeado na Paleta, as cores ficam…
- **Para usar só uma cena, sem nada a mudar**: Cena automática em **Off**. Para a ver "limpa", carrega em **↺** (Repor): fica no ponto de partida dessa cena.
- No separador **Cena** há os botões **🎲 Só a cena** e **🎲 Cena + look** para fazer o mesmo à mão (também no botão direito do 🎲).

### Ponto de partida de cada cena (0.0.18)

O **↺ Repor** e o **duplo-clique** num controlo já não usam um valor igual para todas as cenas: cada cena tem o seu ponto de partida, escolhido a ver as cenas com vários valores. O aleatório também escolhe a câmara à volta desse ponto.

| | Zoom | Distorção | Rasto | Bloom | Glitch |
|---|---|---|---|---|---|
| Nagasaki | 62% | 15% | 15% | 60% | 0 |
| Gaia | 50% (o planeta inteiro no ecrã) | 6% (sem ondular) | 10% | 55% | 0 |
| Draco | 62% | 20% | 30% (rasto de néon) | 70% | 5% |
| Imagem | 62% | 30% | 10% | 40% | 0 |
| Astra | 45% (lente mais aberta) | 12% | 35% | 75% | 0 |
- **Automação**: na DAW aparece o parâmetro **Memória** (Manual, A…H). Desenha-o no arranjo para mudar de look nas secções da música. "Manual" não muda nada.
- **Biblioteca** (menu): 15 presets **Mugen** de fábrica + **os teus presets**, partilhados por todos os projetos. "Guardar look atual como preset…" pede um nome. Os ficheiros ficam em
  `~/Library/Application Support/Mugen/Mugen Visualizer/Presets/` (formato `.mvpreset`, texto simples — podes copiá-los para outro Mac). "Abrir pasta dos presets" abre-a no Finder.
- Presets Mugen: Nagasaki ao Anoitecer, Nagasaki Néon, Gaia Viva, Gaia Aurora, Draco Síntese, Draco Rubro, **Draco Espiral**, **Draco Ouroboros**, **Astra Hiperespaço**, **Astra Poeira de Estrelas**, Mármore Vivo, Rorschach, Metal Líquido, Imagem em Relevo, Imagem Planeta.
- Presets, memórias e projetos de versões antigas continuam a abrir: as cenas antigas passam para a nova mais parecida (água, vidro e geometria sagrada → Nagasaki; natureza → Gaia; túneis, metal e máquinas → Draco; Imagem → Imagem com Relevo 3D).

> Ficam fora dos looks (são definições, não aparência): Bypass, Sensibilidade, Sinc. DAW, Auto cena, Modo automático, Modo seguro, Notas MIDI e Aleatório (gatilho).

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

- **0.0.19** — **acabou o "tilt"**: com o Sinc. DAW ligado, a imagem inteira rodava durante 4 compassos e depois voltava a zero de repente, o que fazia saltar a perspetiva em todas as cenas e na imagem. Essa rotação saiu (a Rotação mexe só na câmara de cada cena). As fugas de luz (lente Fuga de luz) deslizam para a posição nova em cada drop em vez de saltar.
- **0.0.18** — **transições fluidas** (a cena antiga passa por nós e a nova nasce do centro por uma fronteira orgânica, com rasto de movimento; Simetria, efeitos da imagem e a Sequência automática deixaram de saltar); **Modo automático** com **Cena aleatória** e **Cena + look** (a cada N compassos, também com a DAW parada; respeita os cadeados); botões **🎲 Só a cena** e **🎲 Cena + look**; **ponto de partida de cada cena** usado pelo ↺ Repor, pelo duplo-clique e pelo aleatório.
- **0.0.17** — **aleatório como ferramenta**: 🔒 cadeados em cada controlo (guardados no projeto; o aleatório e o Repor não lhes mexem), 🎲 e ↺ Repor em cada separador, botão ↺ Repor tudo, Desfazer também depois de um Repor; o aleatório só mexe nos controlos que se veem na cena e só conta como "novo" um look diferente à vista.
- **0.0.16** — **revisão dos controlos**: todos passam a fazer efeito em todas as cenas (a Distorção ondula o espaço em todas as cenas; o Feedback passa a **Rasto**, um eco limpo do movimento; o Zoom e a Rotação funcionam na Astra e na imagem líquida; o Contraste, a Mistura e o Espelho funcionam nos efeitos 3D da imagem); **painel por separadores** (Cena · ✦ cena · Cor e luz · Câmara · Som · Efeitos · Sistema) com uma frase de ajuda por controlo, controlos sem efeito apagados com o motivo, e aviso nos visuais ao mexer num controlo.
- **0.0.15** — cena nova **Astra** (voo por um campo de estrelas 3D com riscos de dispersão cromática, estrelas desfocadas, nebulosas e saltos ao hiperespaço; controlos Densidade, Dispersão e Velocidade); **Draco refeito** com 4 formas (Serpente, Espiral, Trança, Anel) e metamorfose entre elas, sozinho nos drops ou fixo no controlo Forma; o som é separado em **kick, percussão, hi-hats, melodia e efeitos** e cada cena (e a imagem) reage a cada um de forma diferente; **acabou o tremer** (sem zoom de feedback nas cenas 3D, graves/médios/agudos suavizados, pulsos com subida suave, flash mais discreto); secções DRACO e ASTRA no painel; 4 presets novos (Draco Espiral, Draco Ouroboros, Astra Hiperespaço, Astra Poeira de Estrelas). Projetos da 0.0.14 abrem iguais.
- **0.0.14** — **imagem líquida**: 5 efeitos novos (Mármore, Arrasto, Derreter, Redemoinho, Cromado) + os 3D (Relevo 3D, Janela, Túnel, Esfera); 7 controlos próprios (Velocidade, Escala, Detalhe, Fluidez, Contraste, Mistura, Espelho) numa secção **IMAGEM** do painel que só aparece nesta cena, com Colar/Limpar/🎲; 3 presets novos. Projetos da 0.0.13 abrem com o mesmo efeito (Blocos → Relevo 3D, Tecido → Mármore).
- **0.0.13** — **tudo novo**: saíram todas as cenas antigas; entram três cenas 3D originais — **Nagasaki**, **Gaia** e **Draco** — e a **Imagem** com 6 efeitos 3D reais (Relevo 3D, Janela, Blocos, Tecido, Túnel, Esfera); 8 presets Mugen novos. Projetos antigos abrem na cena nova mais parecida.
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
