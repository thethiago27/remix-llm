# Relatório Técnico: Arquitetura de Geração de Instrumentos no Logic Pro (Session Players) e Blueprint Clean-Room para o RemixStudio

> **Base de evidências:** análise estática dos binários arm64 de `/Applications/Logic Pro Creator Studio.app` usando **Kuna** (`kuna decompile`, `kuna read`, `kuna strings`), `nm`, `otool` e inspeção read-only dos pacotes `MAZP` em `Contents/Resources/GI/SessionPlayer.glibb/` (`MAGenerativeInstruments.framework`, `MAGenerativeInstrumentsCore.framework`, `MADSP.framework`). Nenhuma implementação proprietária da Apple é copiada neste relatório; o foco é documentar arquitetura, estruturas de dados, algoritmos e invariantes para reimplementação *clean-room*.

---

## 1. Resumo Executivo e Filosofia de Projeto

Uma descoberta central da engenharia reversa: **a geração musical simbólica dos Session Players (Acoustic/Electronic Drummer, Percussion, Electric/Upright Bass, Acoustic Piano e Supporting Pad) não usa LLMs nem redes neurais** (`MAGenerativeInstruments.framework` não linka `CoreML` nem `MAMachineLearning`).

A Apple separou o problema em **dois motores ortogonais**:

1. **Composição simbólica determinística (`MAGenerativeInstruments.framework`):** um pipeline de **grafos probabilísticos de padrões (Boost Graph) + notas abstratas relativas ao acorde/escala + grafo de nós de estilo (`MAGFFoundation`) + 13 módulos de teoria musical em Lua (`CGenLua`) + concretizador harmônico em 3 passadas**.
2. **Interpretação física pós-MIDI (`MADSP.framework` — `CMidiProcessor*`):** processadores em tempo real que convertem notas MIDI limpas em escolhas físicas de instrumento (corda/casa no braço do baixo, slides, hammer-ons, pedais de sustain/sostenuto, ruídos mecânicos e roubo inteligente de vozes).

**Por que essa arquitetura funciona tão bem (e por que faz sentido replicá-la):**
- **Latência de milissegundos e 100% offline/determinística:** cada camada guarda sua própria semente (*Memento*), permitindo regenerar só viradas (*Fills*) sem alterar o groove principal.
- **Alinhamento harmônico e rítmico estrito:** nada “alucina” notas fora do tom nem sai da grade do *Follow Track*.
- **Separação entre motor C++/Swift e conhecimento musical declarativo:** os estilos (46 `.style`) e regras de harmonia/voicing/transições ficam em dados e scripts modulares, não em `if/else` monolíticos.

---

## 2. Arquitetura Geral em 6 Camadas

```text
┌──────────────────────────────────────────────────────────────────────────────┐
│ ENTRADAS MUSICAIS                                                            │
│ • Chord Track (acordes + baixos/slash + centro tonal + escala)               │
│ • Timeline (andamento BPM, fórmulas de compasso, bordas de região/frase)     │
│ • Follow Track / Clave (eventos rítmicos de referência para travar o groove) │
│ • Parâmetros de controle (XY Complexity/Intensity, Fill, Swing, Região)      │
│ • Memento (dicionário de sementes determinísticas por camada)                │
└────────────────────────────────────┬─────────────────────────────────────────┘
                                     ▼
┌──────────────────────────────────────────────────────────────────────────────┐
│ 1. PRÉ-PROCESSAMENTO (CGenGenerator::_Generate_Pre*, 0x43604 / 0x451ec)      │
│ • Quantiza acordes e converte slash chords em equivalentes                   │
│ • Converte coordenadas XY externas [0..100] -> espaço interno do estilo      │
│ • Extrai a Clave média (CGenAvrgClave) da faixa seguida                      │
│ • Restaura ou gera sementes (TRandomSeedMode) por grafo no Memento           │
└────────────────────────────────────┬─────────────────────────────────────────┘
                                     ▼
┌──────────────────────────────────────────────────────────────────────────────┐
│ 2. CAMINHADA EM 5 GRAFOS DE PADRÕES (_Generate_AllPatternGraphs, 0x436cc)    │
│ • Ordem: [3] Base/Clave -> [0] System -> [1] AccentAddon -> [2] Fill -> [4]  │
│   Percussion (CGenPatternGraphBoost + TSimilarityMatrix + LinkToClave)       │
│ • Cada padrão contém eventos com UID hierárquico + CAbstractNote             │
└────────────────────────────────────┬─────────────────────────────────────────┘
                                     ▼
┌──────────────────────────────────────────────────────────────────────────────┐
│ 3. ADAPTAÇÃO MÉTRICA E VIRADAS (_Generate_Post, 0x438a8)                     │
│ • Adapta fórmulas de compasso e compassos incompletos (ApplySignTimeTrafo)   │
│ • Sobrepõe viradas (_Generate_OverlayFillsFromPatternGraphFill / _InsertFill)│
└────────────────────────────────────┬─────────────────────────────────────────┘
                                     ▼
┌──────────────────────────────────────────────────────────────────────────────┐
│ 4. STYLEGRAPH GLOBAL + MÓDULOS DE TEORIA MUSICAL (CGenLua + MAGFFoundation)  │
│ • Executa o grafo de nós do estilo (.style) sobre o padrão mesclado          │
│ • Aplica: Harmonic Interpreter, Accents, Voicings, Lines, Figures,           │
│   Bass/Polyphonic Transitions, Fills, Envelopes (CCs) e Finalizer            │
└────────────────────────────────────┬─────────────────────────────────────────┘
                                     ▼
┌──────────────────────────────────────────────────────────────────────────────┐
│ 5. CONCRETIZAÇÃO HARMÔNICA EM 3 PASSADAS (CAbstractNotesConcretizer,0x27a290)│
│ • Passada 1: resolve raízes temporárias e voice leading livre (sem clamp)    │
│ • Passada 2: dobra oitavas para obedecer a extensão física (ObeyingRange)    │
│ • Passada 3: alinha referências de oitava entre vozes (ObeyingOctaveRef)     │
│ • Remove notas fisicamente intocáveis (_Generate_EraseUnplayableNotes)       │
└────────────────────────────────────┬─────────────────────────────────────────┘
                                     ▼
┌──────────────────────────────────────────────────────────────────────────────┐
│ 6. INTERPRETAÇÃO FÍSICA PÓS-MIDI (MADSP: CMidiProcessorPepper / Piano / etc.)│
│ • Converte notas MIDI em posição no braço (custo X+Y), slides, legato,       │
│   ghost notes, sustain/sostenuto, ruídos mecânicos e voice stealing          │
└──────────────────────────────────────────────────────────────────────────────┘
```

---

## 3. Modelo de Dados Fundamental

### 3.1. Taxonomia de Articulações por Bitfield Hierárquico (`InstTree` em `library.glib`)
Em vez de amarrar padrões a números de nota GM fixos (ex.: `36 = Kick`), o Logic define uma árvore hierárquica de instrumentos onde cada nível ocupa um grupo de bits de um inteiro de 64 bits (observado literalmente em `library.glib`):

```text
0x1000_0000  Drums
  ├─ 0x0100_0000  Ki (Kick)
  │    └─ 0x0010_0000  s1
  └─ 0x0200_0000  Sn (Snare)
       ├─ 0x0010_0000  nrm (Normal)
       │    ├─ eccentricity: 0x0001_0000 center | 0x0002_0000 offcenter
       │    └─ stroke:       0x0000_1000 s1 | 0x0000_2000 s3l | 0x0000_3000 s3r
       ├─ 0x0020_0000  rimClick
       └─ 0x0030_0000  rimShot
```

**Vantagem para replicar:** um único teste bitwise filtra “todos os eventos de caixa” ou “só golpes *offcenter* de mão esquerda” sem depender de mapeamento de kit. O `CGenDrumMap` converte esse UID para a nota MIDI final apenas na saída (`_Generate_ConvertEvsNamedFromUid`, `0x46fd4`).

### 3.2. Nota Abstrata (`CAbstractNote`, `AbstractNoteFrom` em `0x20b7dc`)
Nos padrões melódicos/harmônicos (`PatternPool` e `StyleGraphs`), notas não são pitches absolutos — elas guardam:
- **Referência harmônica (`TWhichHarmony` / `TWhichScale`):** nota do acorde (`Chord`), tríade (`ChordTriad`), extensão/tensão (`ChordOption` com fallback para `Chord`) ou escala (`AbstractScaleSet`).
- **Grau e deslocamento (`TAbstractDegree`, `CAbstractOffset`, `TStepsType`):** grau relativo + passos diatônicos/cromáticos acima ou abaixo.
- **Vínculo a nota de referência (`CReferencedNotes`):** permite que uma nota de passagem ou aproximação se defina como “1 semitom abaixo da próxima nota-alvo” ou “1 grau acima da nota anterior”.
- **Faixa de registro (`TConcretizeRange`):** limites `[minNote, maxNote]` do instrumento e da mão (ex.: mão esquerda vs. direita no piano).

### 3.3. Clave e Alinhamento Rítmico (`CGenClavePattern`, `CGenAvrgClave`)
Para fazer baixo, bateria e teclado “travarem” juntos (*Follow Track*):
- O motor extrai uma **clave rítmica** (vetor de acentos/ataques por subdivisão no compasso) da faixa seguida (`_Generate_CreateEvsClaveIxPatternHist`, `0x4633c`).
- Cada padrão no grafo tem ligações pré-computadas com famílias de clave (`CGenPatternGraphBoost::LinkToClave`, `0x16f6f8`), permitindo pontuar rapidamente quais padrões casam com a síncope da faixa seguida.

### 3.4. Memento de Sementes por Camada (`CGenGeneratorMementoAccessFactory`)
O gerador recebe e devolve um `Memento` (dicionário de seeds por `TPatternGraphType` + seed global + offset de borda esquerda da região + `FillLock`).
Em `_Generate_AllPatternGraphs` (`0x436cc`), o parâmetro `TGenerateWhat` (`0..6`) decide quais grafos recebem nova semente e quais rodam em modo congelado (`TRandomSeedMode = 2`, *keep seed*):
- `0`/`1`: regenera todos os 5 grafos (`3, 0, 1, 2, 4`).
- `2`: mantém `3`, regenera `0` e `1`, congela `2` e `4`.
- `3`: congela `3, 0, 1, 4` e regenera **somente `2` (Fills)**.
- `4`: regenera **somente `3`** e congela os demais.
- `5`: congela `3, 0, 1, 2` e regenera **somente `4` (Percussion)**.

---

## 4. Pipeline de Geração Detalhado

### 4.1. Mapeamento do Pad XY (`_Generate_ConvertPatternCoordExtToInt`, `0x45b84`)
Cada estilo calibra seus próprios limites `[xMin, xMax]` e `[yMin, yMax]` (`UpdatePatternCoordConvToMinAndMax`, `0x17a6f4`). O controle externo do usuário (`0..100` em Complexidade e Intensidade) é remapeado linearmente para o espaço interno daquele gênero:

```text
x_int = x_min + (x_max - x_min) * (complexity_ext / 100.0)
y_int = y_min + (y_max - y_min) * (intensity_ext  / 100.0)
```

Isso garante que “50% de complexidade” em *Punk Rock* e em *Neo Soul* corresponda ao ponto médio real da nuvem de padrões de cada estilo.

### 4.2. Caminhada Probabilística no Grafo de Padrões (`CGenPatternGraphBoost`)
Os padrões de um estilo formam um grafo direcionado em **Boost Graph** (`CGenPatternGraphBoost`):
- **Vértices:** padrões (`CGenPattern`) com coordenadas `(x, y)` no espaço Complexidade × Intensidade e links para claves.
- **Arestas (`CGenPatternEdge`):** probabilidades de transição entre padrões próximos, populadas com matriz de similaridade (`TSimilarityMatrix`) e pesos de histórico (`AddEdgesBetweenAllPatterns(TCreateHistProb...)`, `0x1700ac`).
- **Decisão compasso a compasso (`_FindFirstPattern` `0x1778ac` e `_DecideNextPattern` `0x174c64`):**
  1. Coleta informações de clave mais próxima na posição atual (`CGenNearestClavePatternInfos::GatherInfosAtPos`).
  2. Seleciona o subgrafo do estilo correspondente ao tipo (`kStyleGraphKey_System`, `kStyleGraphKey_AccentAddon`, `kStyleGraphKey_Fill`, `kStyleGraphKey_Percussion`).
  3. Combina: proximidade ao ponto `(x_int, y_int)`, peso da aresta saindo do padrão anterior, penalidade por repetição/histórico, afinidade à clave e filtros de nome/regras do StyleGraph — sorteando o próximo padrão com a PRNG semeada do Memento.

### 4.3. Adaptação Métrica e Inserção de Viradas (`_InsertFill`, `0x12f444`)
- Antes de rodar o grafo global, cada padrão passa por `CGenPatternModAndProbs::ApplySignTimeTrafo` (que adapta padrões 4/4 para compassos ímpares ou compassos cortados no início/fim da região).
- Viradas são sobrepostas em uma janela retroativa `[fillEnd - fillLength, fillEnd]` usando `CGenEvsNameds::CreateOverlayEvs(endPos - fillLen, fillLen, ...)` — substituindo/mascarando apenas as peças afetadas (ex.: mantendo o bumbo ou limpando o chimbal durante um fill de tons).

---

## 5. O Motor de Regras Musicais: StyleGraph + 13 Módulos Lua

Os 46 arquivos `.style` e 40 `.glsz` em `SessionPlayer.glibb` mostram exatamente como o conhecimento musical é particionado (arquitetura fácil de portar para Swift/JSON ou DSL própria sem precisar de Lua):

### 5.1. Nós do StyleGraph (`.style`)
Cada estilo conecta um pequeno conjunto de nós tipados:
- `PatternProbProvider` / `PatternProbConsumer`: injeta e recolhe pesos de probabilidade dos padrões.
- `FilterPatternName` (`CGenGFRegex`): restringe padrões por tags no nome (ex.: half-time, double-time, ride vs. hi-hat).
- `RandomPatternPicker`: amostragem ponderada determinística.
- `CreateFill`: decide onde e qual duração de virada inserir.
- `LuaModule` (15–20 nós por estilo): aplica regras específicas do gênero chamando os 13 módulos globais abaixo.

### 5.2. Os 13 Módulos de Composição Musical (extraídos dos `GlobalScripts`)

| Módulo | Responsabilidade Arquitetural |
|---|---|
| **1. `Inits` + `Player Inits`** | Declara extensão do instrumento, tabela de articulações, grupos mutuamente exclusivos e opções de ação do jogador. |
| **2. `Patterns`** | Manipulação de buffers de padrão por compasso, slicing e consulta de metadados (`getPatternInfo`). |
| **3. `Iterator`** | Motor de varredura temporal (compasso → tempo → acorde → evento) com cache de contexto harmônico e rítmico. |
| **4. `Harmonic Interpreter`** | Mapeia cada acorde + centro tonal para uma função harmônica (`HF`), pesos de estilo (`evaluateStyleWeights`) e tensões válidas (`getPossibleChordOptions`). |
| **5. `Accents`** | Constrói trilhas de acento (síncope, antecipação/*push*, travamento com bumbo/caixa, acentos de cabeça de frase). |
| **6. `Voicings`** | Monta aberturas polifônicas (`stackVoicing`, `createInvertedVoicing`, `reduceVoicing`, `voicingTopProbFilter`) controlando número de vozes, inversão e probabilidade da nota mais aguda. |
| **7. `Lines`** | Conduz linhas melódicas e polifônicas (`handleLine`, `handlePolyphonicLine`) — arpejos, acordes quebrados e condução de vozes internas. |
| **8. `Figures`** | Insere motivos/frases idiomáticas curtas (`determineFigureStart`, `getChooserResult`). |
| **9. `Bass Transitions` + `Globals`** | **O maior subsistema (428 KB de regras!):** gera notas de passagem entre acorde A → acorde B (aproximação cromática, escala diatônica, 5ª/8ª, notas mortas/ghost, slides) conforme o intervalo entre fundamentais e o tempo disponível até o próximo acorde. |
| **10. `Polyphonic Transitions`** | Equivalente polifônico para teclado/piano (`handlePolyphonicTransitions`, cache do último voicing para transições suaves). |
| **11. `Fills`** | Definições de fills estáticos e dinâmicos (construídos proceduralmente a partir da subdivisão e densidade). |
| **12. `Envelopes`** | Gera trilhas contínuas de CC (pedal sustain, expressão, dinâmica de frase, swells). |
| **13. `Generic RunOns`** | Hooks de ciclo de vida (`runOnCharacterLoad`, `runOnGenerateBegin`). |

### 5.3. API de Host exposta ao motor de regras (`CGenLua::LuaContext`)
A fronteira entre o motor C++ e a camada de regras é surpreendentemente limpa e pequena — baseada em consultas read-only à timeline e utilitários musicais:
- **Timeline/Contexto:** `ChordAtBeatPos`, `HarmCenterAtBeatPos`, `ScaleAtBeatPosAbs`, `TempoBpmAtBeatPos`, `SignTimeNomAtGeneratePos`, `GenerateBarRel`, `GenerateBarsTilEnd`, `IsFirstRegionOfTrack`, `IsLastRegionOfTrack`, `DistanceToPrevRegion`, `DistanceToNextRegion`.
- **Clave/Follow:** `ClaveFindAvrgClave`, `ClaveFamilyName`, `ClaveEvsAsPattern`, `ClaveGetSimilarBarsTable`.
- **Harmonia/Pitch:** `AbstractNoteToNoteNr`, `ConvertDegreeNrToKeyNr`, `ConvertKeyNrToDegreeNr`, `ScaleHasInterval`, `AbsKeyIntvlFromTo`, `ToOctaveRange`, `Concretize`.
- **Determinismo e Estado:** `RandomGetSeed`, `RandomSetSeed`, `GetMementoParameter`, `SetMementoParameter`, `RegionParameterFloat`, `RegionParameterString`, `UidFromPath`.

---

## 6. Concretização Harmônica e Voice Leading em 3 Passadas

Em **`CAbstractNotesConcretizer::_Concretize` (`0x27a290`)**, a conversão de notas abstratas em pitches MIDI nunca é feita nota-a-nota ingenuamente. Ela usa **3 passadas sobre grupos de eventos alinhados (`CAlignEvPtrGroups`)**:

1. **Passada 1 — Raízes temporárias e Voice Leading livre (`_ConcretizePass1WithTempRootsAndExceededNoteRange`, `0x27b344`):**
   - Resolve primeiro as notas-âncora e depois as notas que referenciam outra nota (`_ConcretizePass1ReferencingNoteEv`, `0x27f1b0`), **permitindo temporariamente sair da faixa do instrumento** para não distorcer o contorno melódico da frase.
   - Para condução de vozes em torno de uma nota central (`_ConcretizeVoiceLead_AroundCenterNote...`, `0x2a8fd0`), o algoritmo testa **duas buscas de deslocamento simétricas** via `_ConcretizeVoiceLeadAsTwoOffsets`:
     - Candidato A: direção `(-1, +1)` (tenta descer, depois subir)
     - Candidato B: direção `(+1, -1)` (tenta subir, depois descer)
     - Escolhe o candidato com menor distância absoluta `|cand - centerNote|`!
2. **Passada 2 — Enquadramento de extensão (`_ConcretizePass2ObeyingRange`, `0x27bae4`):**
   - Dobra grupos inteiros por oitavas (`±12`) quando necessário para caber em `[minNote, maxNote]` do instrumento, preservando os intervalos internos e o contorno calculado na Passada 1.
3. **Passada 3 — Coerência de oitava referenciada (`_ConcretizePass3ObeyingOctaveRef`, `0x27c0c4`):**
   - Garante que notas ligadas por referência de oitava (ex.: dobramento de oitava no baixo ou mão esquerda do piano) mantenham a relação exata após o enquadramento.

---

## 7. Modelagem Física Pós-MIDI (por que o resultado soa humano)

Decompilando `CMidiProcessorPepper` (Studio Bass — afinação `BEADG`) e `CMidiProcessorPiano` em `MADSP.framework`:

### 7.1. Algoritmo de Posição no Braço do Baixo (`CMidiProcessorPepper`, `0xa5b814` / `0xa5bbd4`)
Quando chega uma nota MIDI `note`, o baixo calcula todas as combinações válidas `(corda s, casa f)` e escolhe a que minimiza **`cost(s, f) = getXPenalty + getYPenalty`**:

- **Penalidade horizontal (`getXPenalty`, `0xa5b814`):**
  - Mantém uma **janela de mão esquerda** `[handBaseFret, handBaseFret + handSpan]`.
  - Se a casa `f` cai **dentro da janela da mão**, o deslocamento de braço tem custo zero; se sai da janela, soma a largura do salto (`±handSpan`) mais uma tabela de custos específicos por corda/posição.
  - Exceção física realista: no modo *open string* (`flag == 2`), tocar corda solta (`f == 0`) com tempo negativo/livre zera a penalidade X.
- **Penalidade vertical (`getYPenalty`, `0xa5bbd4`):**
  - Calcula o tempo disponível desde a nota anterior `dt` (normalizado pelo BPM atual: `60000 / (bpm_milli * 0.001) / (subdiv * 0.25)`).
  - Se a nota chega muito rápido (`dt < threshold`) ou há *legato* ativo, adiciona uma **penalidade extra de `+11` (`+0xb`)** ao salto entre cordas (`|deltaString|`), forçando o baixista virtual a manter a frase na mesma corda (disparando *hammer-on/pull-off* via `pnPostLegato` ou *slide* via `TurnOffSlide`) em vez de saltar desajeitadamente entre cordas!
  - Soma por fim um viés estático por corda/estilo (`table[playStyle][string]`).
- **Micro-ruídos físicos:** dispara automaticamente `dWRnoiseOn`/`Off` (ruído de dedo arrastando na corda enrolada) e `playPickupHits` (batida no captador).

### 7.2. Modelagem de Piano (`CMidiProcessorPiano`, `0xa0c914..0xa14f50`)
- Controla **Sustain** e **Sostenuto** independentemente (`SustainNote`, `SostenutoOn`/`Off`).
- Calcula a **velocidade de soltura da tecla** (`CalcKeyOffVelocity`) usando histórico decaído de velocidades (`VelocityHistory::DecayedAverage`) para modular o som de abafamento (*damper/key-off*).
- Adiciona ruído de martelo/tecla proporcional (`PlayKeyNoise`, `GetKeyNoiseDecay`).
- Ao atingir o limite de polifonia, rouba a voz **mais silenciosa** (`GetQuietestId` → `KillVoicesAndPush`), nunca a mais antiga cegamente.

---

## 8. Blueprint Clean-Room: Como Replicar no RemixStudio

Considerando a arquitetura e as regras do **RemixStudio** (Swift 6 em `RemixCore`, motor determinístico C++20 em `RemixMotor` com `PCG64`, **sem síntese de áudio** — operando sobre stems, Apple Loops do Catálogo de Sons, batidas avulsas `secoes[].batidas` e exportação MIDI):

### O que replicar diretamente (alto impacto imediato no RemixStudio)

1. **Taxonomia Hierárquica por Bitmask (`UIDDePeca` / `ArvoreDePecas`):**
   - Criar um `OptionSet` / `UInt64` hierárquico para peças de bateria e eventos (`bumbo`, `caixa.normal.centro`, `caixa.rimshot`, `chimbal.fechado`, `chimbal.aberto`, `crash`, `riser`, `impacto`).
   - Simplifica drasticamente o planejamento de viradas (`secoes[].batidas`), preenchimento de transições e exportação MIDI.
2. **Sementes por Camada (*Memento* Determinístico sobre `PCG64`):**
   - Em vez de uma única semente global por remix, guardar um dicionário de sementes por camada no plano/projeto (`groove`, `viradas`, `acentos`, `baixo_midi`, `harmonia_midi`).
   - Quando o usuário (ou o chat do editor) pede “troque só as viradas do drop”, o gerador regenera apenas a camada `viradas` mantendo todo o resto idêntico bit-a-bit.
3. **Extrator de Clave + Grafo de Padrões (para Loops, Viradas e MIDI):**
   - Extrair uma **clave rítmica** (vetor de energia/onsets em 16 avos por compasso) diretamente da análise da voz e dos stems originais em `RemixMotor`.
   - Usar um grafo de padrões leve (em Swift, sem Boost nem Lua — regras declarativas em JSON + funções puras Swift 6) com coordenadas `(complexidade, intensidade)` calibradas por estilo (`House`, `Tech House`, `Afro House`, `Funk`, `Trap`, `Pop`) + afinidade à clave da voz para escolher:
     - Quais Apple Loops do Catálogo de Sons encaixam melhor em cada seção sem brigar com a síncope vocal;
     - Quais viradas/impactos inserir em `secoes[].batidas` respeitando os limites do validador (só viradas, impactos e reforços!).
4. **Representação em Notas Abstratas + Concretizador em 3 Passadas (para Exportação MIDI e Baixo/Acordes):**
   - Adotar `NotaAbstrata` (grau + referência ao acorde/escala + âncora relativa) alimentada pela detecção de acordes que o `RemixMotor` já faz (`analise/`).
   - Implementar o **Concretizador de 3 Passadas** em `RemixCore`:
     1. *Passada 1:* resolver notas-âncora e voice leading bidirecional `(-1/+1 vs +1/-1)` escolhendo o menor salto absoluto até o centro tonal/voicing anterior;
     2. *Passada 2:* enquadramento por oitava na extensão `[minMIDI, maxMIDI]` da faixa;
     3. *Passada 3:* consistência de oitava entre vozes ligadas.
   - Isso eleva imediatamente a qualidade do **MIDI exportado pelo RemixStudio** (para produtores abrirem na DAW com linhas de baixo com transições entre acordes e voicings de teclado com voice leading real, não blocos chapados!).
5. **Módulo de Transições Harmônicas de Baixo e Voicings Polifônicos (inspirado em `GI Bass Transitions` e `GI Voicings`):**
   - Uma tabela declarativa pequena em `RemixCore` mapeando `(intervalo entre fundamentais, batidas até o próximo acorde, energia)` → padrões de aproximação (cromática de 1 semitom, diatônica de 2 notas, salto de 5ª/8ª, antecipação de 1 colcheia), aplicados sobre a progressão detectada antes da Passada 1 do concretizador.
6. **Pós-processador de Articulação / Humanização MIDI (para Exportação MIDI / Patches de Kit):**
   - Sem sintetizar som no motor: aplicar *micro-timing* (swing/push/pull por estilo), curvas de *velocity* por acento métrico + decaimento em viradas, e se o usuário exportar MIDI para baixo/piano, gerar CCs de sustain/legato/articulação e remover notas impossíveis fisicamente (ex.: acordes com abertura maior que uma 10ª na mesma mão ou saltos inviáveis em semicolcheias).

### Mapa de módulos sugerido para o `RemixCore` (caso decida implementar)

```text
Sources/RemixCore/GeracaoMusical/
  TaxonomiaDePecas.swift         # Bitfield hierárquico 64-bit (UID por peça/técnica)
  MementoDeSementes.swift        # Seeds isoladas por camada (PCG64 determinístico)
  ClaveRitmica.swift             # Extração de clave (16 passos/compasso) da voz/stems + afinidade
  GrafoDePadroes.swift           # Seleção probabilística por (complexidade, intensidade, histórico, clave)
  NotaAbstrata.swift             # Grau relativo ao acorde/escala + referências + extensões
  ConcretizadorHarmonico.swift   # Concretização em 3 passadas + voice leading bidirecional
  TransicoesDeBaixo.swift        # Aproximações cromáticas/diatônicas/5ª/8ª entre acordes
  ConstrutorDeVoicings.swift     # Inversões, distribuição mão esq/dir e redução de vozes
  GeradorDeViradas.swift         # Overlay retroativo de viradas (compatível com secoes[].batidas)
  HumanizadorMIDI.swift          # Swing, acentos, CCs de expressão/sustain e checagem física
```

---

## 9. Amostras de Código Clean-Room (Swift 6 para `RemixCore`)

> [!NOTE]
> Os trechos abaixo são **implementações *clean-room* de referência arquitetural** em Swift 6 (4 espaços, `Sendable`, identificadores em pt-BR, compatíveis com `Acorde`, `QualidadeDoAcorde`, `Tonalidade` e `Modo` de `Sources/RemixCore/Models/Analise.swift`). Nenhum código foi extraído ou copiado dos binários ou scripts do Logic Pro.

### 9.1. `UIDDePeca` — Taxonomia Hierárquica em Bitfield 64-bit

Permite filtrar peças por qualquer nível de especificidade (ex.: “qualquer caixa”, só “rimshot”, ou só “golpe de mão esquerda”) usando apenas máscaras bitwise, adiando o mapeamento para nota MIDI até a exportação.

```swift
import Foundation

/// Identificador hierárquico de 64 bits para peças de bateria e técnicas.
/// Layout: [familia: 8][peca: 8][tecnica: 8][excentricidade: 8][mao: 8][reservado: 24]
public struct UIDDePeca: RawRepresentable, Sendable, Hashable {
    public let rawValue: UInt64

    public init(rawValue: UInt64) {
        self.rawValue = rawValue
    }

    // Deslocamentos dos campos hierárquicos
    private static let shiftFamilia: UInt64 = 56
    private static let shiftPeca: UInt64 = 48
    private static let shiftTecnica: UInt64 = 40
    private static let shiftExcentricidade: UInt64 = 32
    private static let shiftMao: UInt64 = 24

    public static let mascaraFamilia: UInt64 = 0xFF << shiftFamilia
    public static let mascaraPeca: UInt64 = mascaraFamilia | (0xFF << shiftPeca)
    public static let mascaraTecnica: UInt64 = mascaraPeca | (0xFF << shiftTecnica)
    public static let mascaraExcentricidade: UInt64 = mascaraTecnica | (0xFF << shiftExcentricidade)
    public static let mascaraMao: UInt64 = mascaraExcentricidade | (0xFF << shiftMao)

    public init(
        familia: UInt8,
        peca: UInt8 = 0,
        tecnica: UInt8 = 0,
        excentricidade: UInt8 = 0,
        mao: UInt8 = 0
    ) {
        self.rawValue =
            (UInt64(familia) << Self.shiftFamilia) |
            (UInt64(peca) << Self.shiftPeca) |
            (UInt64(tecnica) << Self.shiftTecnica) |
            (UInt64(excentricidade) << Self.shiftExcentricidade) |
            (UInt64(mao) << Self.shiftMao)
    }

    /// Verdadeiro se `self` pertence à subárvore definida por `ancestral`
    /// (qualquer campo zerado no ancestral funciona como curinga).
    public func contem(_ ancestral: UIDDePeca) -> Bool {
        let campos: [UInt64] = [0xFF << 56, 0xFF << 48, 0xFF << 40, 0xFF << 32, 0xFF << 24]
        let mascara = campos.reduce(UInt64(0)) { acc, campo in
            (ancestral.rawValue & campo) != 0 ? (acc | campo) : acc
        }
        return (rawValue & mascara) == (ancestral.rawValue & mascara)
    }

    /// Verdadeiro se ambos os eventos representam a mesma família e peça física.
    public func mesmaPeca(que outro: UIDDePeca) -> Bool {
        (rawValue & Self.mascaraPeca) == (outro.rawValue & Self.mascaraPeca)
    }
}

public extension UIDDePeca {
    // Famílias
    static let bateria = UIDDePeca(familia: 0x01)
    static let transicao = UIDDePeca(familia: 0x02)

    // Peças de bateria
    static let bumbo = UIDDePeca(familia: 0x01, peca: 0x01)
    static let caixa = UIDDePeca(familia: 0x01, peca: 0x02)
    static let chimbal = UIDDePeca(familia: 0x01, peca: 0x03)
    static let prato = UIDDePeca(familia: 0x01, peca: 0x04)

    // Técnicas e articulações
    static let caixaCentro = UIDDePeca(familia: 0x01, peca: 0x02, tecnica: 0x01, excentricidade: 0x01)
    static let caixaRimClick = UIDDePeca(familia: 0x01, peca: 0x02, tecnica: 0x02)
    static let caixaRimShot = UIDDePeca(familia: 0x01, peca: 0x02, tecnica: 0x03)
    static let caixaGhostEsq = UIDDePeca(familia: 0x01, peca: 0x02, tecnica: 0x01, excentricidade: 0x02, mao: 0x01)
    static let chimbalFechado = UIDDePeca(familia: 0x01, peca: 0x03, tecnica: 0x01)
    static let chimbalAberto = UIDDePeca(familia: 0x01, peca: 0x03, tecnica: 0x02)
    static let impacto = UIDDePeca(familia: 0x02, peca: 0x01)
    static let riser = UIDDePeca(familia: 0x02, peca: 0x02)
}
```

---

### 9.2. `MementoDeSementes` — Regeneração Cirúrgica por Camada

Isola uma semente determinística por camada para que pedir “troque só as viradas” nunca altere o groove principal, os acentos ou a percussão. Na integração real, o sorteador deve ser alimentado pelo mesmo PRNG `PCG64` determinístico adotado pelo projeto.

```swift
import Foundation

/// Camadas independentes de geração, na ordem de avaliação do pipeline.
public enum CamadaDeGeracao: String, Sendable, Hashable, CaseIterable, Codable {
    case base
    case groove
    case acentos
    case viradas
    case percussao

    /// Ordem topológica usada na caminhada dos grafos.
    public static let ordemDeAvaliacao: [CamadaDeGeracao] = [
        .base, .groove, .acentos, .viradas, .percussao
    ]
}

/// Modo de atualização das sementes durante uma regeneração.
public enum ModoDeRegeneracao: Sendable, Hashable {
    /// Gera novas sementes para todas as camadas.
    case tudo
    /// Mantém a base/clave fixa e renova groove e acentos.
    case grooveEAcentos
    /// Congela tudo e sorteia novamente apenas uma camada (ex.: `.viradas`).
    case apenas(CamadaDeGeracao)
    /// Reproduz exatamente o estado salvo sem alterar nenhuma semente.
    case congelado
}

/// Estado determinístico das sementes de geração de uma seção ou projeto.
public struct MementoDeSementes: Sendable, Hashable, Codable {
    public private(set) var sementesPorCamada: [CamadaDeGeracao: UInt64]
    public var deslocamentoBordaEsquerda: Int
    public var travarVirada: Bool

    public init(sementeInicial: UInt64, deslocamentoBordaEsquerda: Int = 0, travarVirada: Bool = false) {
        var mapa: [CamadaDeGeracao: UInt64] = [:]
        for (indice, camada) in CamadaDeGeracao.ordemDeAvaliacao.enumerated() {
            // Deriva uma semente distinta e estável por camada (SplitMix64).
            mapa[camada] = Self.misturar(sementeInicial &+ UInt64(indice &+ 1) &* 0x9E37_79B9_7F4A_7C15)
        }
        self.sementesPorCamada = mapa
        self.deslocamentoBordaEsquerda = deslocamentoBordaEsquerda
        self.travarVirada = travarVirada
    }

    public func semente(para camada: CamadaDeGeracao) -> UInt64 {
        sementesPorCamada[camada] ?? 0
    }

    /// Retorna um novo memento renovando somente as camadas pedidas pelo modo.
    public func regenerando(modo: ModoDeRegeneracao, proximaSemente: () -> UInt64) -> MementoDeSementes {
        var copia = self
        for camada in CamadaDeGeracao.ordemDeAvaliacao {
            let deveRenovar: Bool = switch modo {
            case .tudo:
                !(camada == .viradas && travarVirada)
            case .grooveEAcentos:
                camada == .groove || camada == .acentos
            case .apenas(let alvo):
                camada == alvo && !(camada == .viradas && travarVirada)
            case .congelado:
                false
            }
            if deveRenovar {
                copia.sementesPorCamada[camada] = proximaSemente()
            }
        }
        return copia
    }

    private static func misturar(_ valor: UInt64) -> UInt64 {
        var z = valor
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
```

---

### 9.3. `ClaveRitmica` e `GrafoDePadroes` — XY Calibrado, Afinidade à Clave e Caminhada Ponderada

Mapeia o pad externo `[0...100]` para os limites reais de cada estilo e pontua o próximo padrão combinando proximidade XY, peso da transição a partir do padrão anterior, penalidade por repetição recente e afinidade rítmica com a clave da voz/stem seguido.

```swift
import Foundation

/// Vetor de energia normalizada (0...1) em 16 semicolcheias por compasso.
public struct ClaveRitmica: Sendable, Hashable {
    public let passos: [Double]

    public init(passos: [Double]) {
        precondition(passos.count == 16, "A clave 4/4 precisa ter 16 semicolcheias.")
        self.passos = passos.map { min(max($0, 0), 1) }
    }

    /// Similaridade por cosseno entre 0 (sem encaixe) e 1 (encaixe idêntico).
    public func afinidade(com outra: ClaveRitmica) -> Double {
        var produto = 0.0
        var normaA = 0.0
        var normaB = 0.0
        for i in 0..<16 {
            produto += passos[i] * outra.passos[i]
            normaA += passos[i] * passos[i]
            normaB += outra.passos[i] * outra.passos[i]
        }
        let denom = (normaA * normaB).squareRoot()
        guard denom > 1e-9 else { return 0.5 }
        return produto / denom
    }
}

public struct LimitesDeEstilo: Sendable, Hashable {
    public var xMin: Double
    public var xMax: Double
    public var yMin: Double
    public var yMax: Double

    public init(xMin: Double, xMax: Double, yMin: Double, yMax: Double) {
        self.xMin = xMin
        self.xMax = xMax
        self.yMin = yMin
        self.yMax = yMax
    }

    /// Converte coordenadas externas [0...100] (complexidade, intensidade)
    /// para o espaço interno calibrado deste estilo.
    public func paraInterno(complexidade: Double, intensidade: Double) -> (x: Double, y: Double) {
        let cx = min(max(complexidade, 0), 100) / 100.0
        let iy = min(max(intensidade, 0), 100) / 100.0
        return (
            x: xMin + (xMax - xMin) * cx,
            y: yMin + (yMax - yMin) * iy
        )
    }
}

public struct NoDePadrao: Sendable, Hashable, Identifiable {
    public let id: String
    public let x: Double
    public let y: Double
    public let clave: ClaveRitmica
    public let tags: Set<String>
    public let transicoes: [String: Double] // idDestino -> peso de aresta (0...1)

    public init(
        id: String,
        x: Double,
        y: Double,
        clave: ClaveRitmica,
        tags: Set<String> = [],
        transicoes: [String: Double] = [:]
    ) {
        self.id = id
        self.x = x
        self.y = y
        self.clave = clave
        self.tags = tags
        self.transicoes = transicoes
    }
}

public struct GrafoDePadroes: Sendable {
    public let limites: LimitesDeEstilo
    public let nos: [NoDePadrao]

    public init(limites: LimitesDeEstilo, nos: [NoDePadrao]) {
        self.limites = limites
        self.nos = nos
    }

    /// Escolhe o próximo padrão por roleta ponderada determinística.
    /// `sortearUnitario` deve retornar um valor em `[0, 1)` vindo de um PRNG semeado (ex.: PCG64).
    public func escolherProximo(
        anterior: NoDePadrao?,
        complexidade: Double,
        intensidade: Double,
        claveAlvo: ClaveRitmica,
        historicoRecente: [String],
        tagObrigatoria: String? = nil,
        sortearUnitario: () -> Double
    ) -> NoDePadrao? {
        let alvo = limites.paraInterno(complexidade: complexidade, intensidade: intensidade)
        let candidatos = nos.filter { tagObrigatoria == nil || $0.tags.contains(tagObrigatoria!) }
        guard !candidatos.isEmpty else { return nil }

        let pesos: [Double] = candidatos.map { no in
            let dx = no.x - alvo.x
            let dy = no.y - alvo.y
            let distancia2 = dx * dx + dy * dy
            let pesoXY = exp(-distancia2 * 2.5)

            let pesoAresta = anterior?.transicoes[no.id] ?? 0.35
            let pesoClave = 0.25 + 0.75 * no.clave.afinidade(com: claveAlvo)

            // Penaliza padrões que apareceram nos últimos compassos.
            let repeticoes = historicoRecente.suffix(4).filter { $0 == no.id }.count
            let penalidadeHistorico = pow(0.45, Double(repeticoes))

            return max(0.0001, pesoXY * pesoAresta * pesoClave * penalidadeHistorico)
        }

        let soma = pesos.reduce(0, +)
        var cursor = sortearUnitario() * soma
        for (no, peso) in zip(candidatos, pesos) {
            cursor -= peso
            if cursor <= 0 { return no }
        }
        return candidatos.last
    }
}
```

---

### 9.4. `NotaAbstrata` e `ConcretizadorHarmonico` — 3 Passadas + Voice Leading Bidirecional

Integra-se diretamente com `Acorde`, `QualidadeDoAcorde` e `Tonalidade` de `Sources/RemixCore/Models/Analise.swift`. Resolve primeiro as notas-âncora com voice leading simétrico (testando `(-1/+1)` vs. `(+1/-1)` em torno da nota central) sem clamp, depois dobra grupos por oitava para caber no instrumento e por fim garante a coerência de oitava entre vozes ligadas.

```swift
import Foundation

public enum ReferenciaHarmonica: Sendable, Hashable {
    /// Grau 0 = fundamental, 1 = terça, 2 = quinta, etc. (mod tamanho do acorde).
    case acorde
    /// Grau diatônico da tonalidade (0 = tônica ... 6 = sétima).
    case escala
}

public struct NotaAbstrata: Sendable, Hashable {
    public let id: Int
    public let grupoID: Int
    public let referencia: ReferenciaHarmonica
    public let grau: Int
    public let deslocamentoCromatico: Int
    /// Se definido, calcula este pitch relativo ao pitch resolvido de `ancoraID` (ex.: +12 para dobrar oitava).
    public let ancoraID: Int?
    public let intervaloDaAncora: Int

    public init(
        id: Int,
        grupoID: Int = 0,
        referencia: ReferenciaHarmonica = .acorde,
        grau: Int,
        deslocamentoCromatico: Int = 0,
        ancoraID: Int? = nil,
        intervaloDaAncora: Int = 0
    ) {
        self.id = id
        self.grupoID = grupoID
        self.referencia = referencia
        self.grau = grau
        self.deslocamentoCromatico = deslocamentoCromatico
        self.ancoraID = ancoraID
        self.intervaloDaAncora = intervaloDaAncora
    }
}

public struct ConcretizadorHarmonico: Sendable {
    public let faixaMIDI: ClosedRange<Int>

    public init(faixaMIDI: ClosedRange<Int>) {
        self.faixaMIDI = faixaMIDI
    }

    /// Concretiza um grupo de notas abstratas em pitches MIDI em 3 passadas.
    public func concretizar(
        notas: [NotaAbstrata],
        acorde: Acorde,
        tonalidade: Tonalidade,
        notaCentralAnterior: Int
    ) -> [Int: Int] {
        guard acorde.tonica >= 0 else { return [:] }
        let classesDeAltura = Self.classesDeAltura(acorde: acorde, tonalidade: tonalidade, referencia: .acorde)
        let escala = Self.classesDeAltura(acorde: acorde, tonalidade: tonalidade, referencia: .escala)

        // Passada 1: raízes e voice leading livre (pode ultrapassar faixaMIDI temporariamente).
        var resolvido: [Int: Int] = [:]
        var centroAtual = notaCentralAnterior
        for nota in notas where nota.ancoraID == nil {
            let paleta = nota.referencia == .acorde ? classesDeAltura : escala
            let base = paleta[((nota.grau % paleta.count) + paleta.count) % paleta.count]
            let alvo = (base + nota.deslocamentoCromatico + 120) % 12
            let pitch = Self.voiceLeadBidirecional(classeAlvo: alvo, centro: centroAtual)
            resolvido[nota.id] = pitch
            centroAtual = pitch
        }
        // Notas dependentes de âncora dentro da mesma passada 1.
        for nota in notas {
            guard let ancoraID = nota.ancoraID, let pitchAncora = resolvido[ancoraID] else { continue }
            resolvido[nota.id] = pitchAncora + nota.intervaloDaAncora
        }

        // Passada 2: dobra grupos inteiros em oitavas (±12) para obedecer faixaMIDI preservando o contorno.
        let grupos = Dictionary(grouping: notas, by: \.grupoID)
        for (_, membros) in grupos {
            let pitches = membros.compactMap { resolvido[$0.id] }
            guard let minimo = pitches.min(), let maximo = pitches.max() else { continue }
            var ajusteOitava = 0
            if minimo < faixaMIDI.lowerBound {
                let falta = faixaMIDI.lowerBound - minimo
                ajusteOitava = ((falta + 11) / 12) * 12
            } else if maximo > faixaMIDI.upperBound {
                let excesso = maximo - faixaMIDI.upperBound
                ajusteOitava = -(((excesso + 11) / 12) * 12)
            }
            if ajusteOitava != 0 {
                for membro in membros {
                    if let p = resolvido[membro.id] {
                        resolvido[membro.id] = p + ajusteOitava
                    }
                }
            }
        }

        // Passada 3: garante coerência de oitava das notas referenciadas e remove o que ainda for intocável.
        for nota in notas {
            guard let ancoraID = nota.ancoraID, let pitchAncora = resolvido[ancoraID] else { continue }
            let desejado = pitchAncora + nota.intervaloDaAncora
            if faixaMIDI.contains(desejado) {
                resolvido[nota.id] = desejado
            } else if faixaMIDI.contains(desejado + 12) {
                resolvido[nota.id] = desejado + 12
            } else if faixaMIDI.contains(desejado - 12) {
                resolvido[nota.id] = desejado - 12
            } else {
                resolvido.removeValue(forKey: nota.id)
            }
        }
        return resolvido.filter { faixaMIDI.contains($0.value) }
    }

    /// Testa dois candidatos simétricos (descer-depois-subir vs. subir-depois-descer)
    /// e escolhe o mais próximo de `centro`.
    private static func voiceLeadBidirecional(classeAlvo: Int, centro: Int) -> Int {
        let baseAbaixo = centro - (((centro - classeAlvo) % 12 + 12) % 12)
        let baseAcima = baseAbaixo + 12
        let distAbaixo = abs(baseAbaixo - centro)
        let distAcima = abs(baseAcima - centro)
        return distAbaixo <= distAcima ? baseAbaixo : baseAcima
    }

    private static func classesDeAltura(
        acorde: Acorde,
        tonalidade: Tonalidade,
        referencia: ReferenciaHarmonica
    ) -> [Int] {
        switch referencia {
        case .acorde:
            let intervalos: [Int] = switch acorde.qualidade {
            case .maior: [0, 4, 7]
            case .menor: [0, 3, 7]
            case .cinco: [0, 7]
            case .indefinida: [0, 7]
            }
            return intervalos.map { (acorde.tonica + $0) % 12 }
        case .escala:
            let intervalos = tonalidade.modo == .maior
                ? [0, 2, 4, 5, 7, 9, 11]
                : [0, 2, 3, 5, 7, 8, 10]
            return intervalos.map { (tonalidade.tonica + $0) % 12 }
        }
    }
}
```

---

### 9.5. `SeletorDePosicaoNoBraco` — Modelagem Física Pós-MIDI de Baixo (`BEADG`)

Traduz a função de custo `custoX + custoY` observada na interpretação física do baixo elétrico: janela de mão esquerda, bônus para corda solta quando há folga e penalidade `+11` no salto entre cordas em passagens rápidas ou *legato* (priorizando *hammer-on/pull-off* ou *slide* na mesma corda).

```swift
import Foundation

public enum ArticulacaoDeBaixo: String, Sendable, Hashable {
    case normal
    case cordaSolta
    case legato
    case slide
}

public struct PosicaoNoBraco: Sendable, Hashable {
    public let corda: Int  // 0 = Si grave (B0), 4 = Sol (G2)
    public let casa: Int   // 0 = corda solta
    public let articulacao: ArticulacaoDeBaixo

    public init(corda: Int, casa: Int, articulacao: ArticulacaoDeBaixo) {
        self.corda = corda
        self.casa = casa
        self.articulacao = articulacao
    }
}

public struct SeletorDePosicaoNoBraco: Sendable {
    /// Afinação padrão de baixo 5 cordas em notas MIDI: B0, E1, A1, D2, G2.
    public let afinacao: [Int]
    public let totalCasas: Int
    public let alcanceMao: Int
    /// Viés estático por corda (evita depender demais da corda B quando E/A soam mais definidas).
    public let viesPorCorda: [Int]

    public private(set) var casaBaseMao: Int = 1
    public private(set) var ultimaCorda: Int = 1
    public private(set) var ultimaCasa: Int = 1
    public private(set) var ultimoInstanteSegundos: Double = -1

    public init(
        afinacao: [Int] = [23, 28, 33, 38, 43],
        totalCasas: Int = 20,
        alcanceMao: Int = 4,
        viesPorCorda: [Int] = [4, 0, 0, 1, 2]
    ) {
        self.afinacao = afinacao
        self.totalCasas = totalCasas
        self.alcanceMao = alcanceMao
        self.viesPorCorda = viesPorCorda
    }

    /// Seleciona `(corda, casa, articulacao)` minimizando o esforço físico de deslocamento.
    public mutating func escolher(
        notaMIDI: Int,
        instanteSegundos: Double,
        bpm: Double,
        legatoAtivo: Bool
    ) -> PosicaoNoBraco? {
        let tempoSeminima = 60.0 / max(bpm, 20.0)
        let deltaTempo = ultimoInstanteSegundos < 0 ? Double.infinity : (instanteSegundos - ultimoInstanteSegundos)
        let passagemRapida = deltaTempo < (tempoSeminima * 0.30)

        var melhor: (posicao: PosicaoNoBraco, custo: Int)?
        for (corda, notaSolta) in afinacao.enumerated() {
            let casa = notaMIDI - notaSolta
            guard (0...totalCasas).contains(casa) else { continue }

            let custoX = Self.penalidadeHorizontal(
                casa: casa,
                casaBaseMao: casaBaseMao,
                alcanceMao: alcanceMao,
                folgaTempo: !passagemRapida
            )
            let deltaCorda = abs(corda - ultimaCorda)
            let penalidadeTrocaCorda = (passagemRapida || legatoAtivo) && deltaCorda > 0 ? 11 : 0
            let custoY = deltaCorda + penalidadeTrocaCorda + viesPorCorda[corda]
            let custoTotal = custoX + custoY

            let articulacao: ArticulacaoDeBaixo
            if casa == 0 {
                articulacao = .cordaSolta
            } else if corda == ultimaCorda && legatoAtivo && abs(casa - ultimaCasa) <= 2 {
                articulacao = .legato
            } else if corda == ultimaCorda && passagemRapida && abs(casa - ultimaCasa) > 2 {
                articulacao = .slide
            } else {
                articulacao = .normal
            }

            let candidato = PosicaoNoBraco(corda: corda, casa: casa, articulacao: articulacao)
            if melhor == nil || custoTotal < melhor!.custo {
                melhor = (candidato, custoTotal)
            }
        }

        guard let escolhido = melhor?.posicao else { return nil }
        if escolhido.casa > 0 {
            if escolhido.casa < casaBaseMao {
                casaBaseMao = escolhido.casa
            } else if escolhido.casa > casaBaseMao + alcanceMao {
                casaBaseMao = escolhido.casa - alcanceMao
            }
        }
        ultimaCorda = escolhido.corda
        ultimaCasa = escolhido.casa
        ultimoInstanteSegundos = instanteSegundos
        return escolhido
    }

    private static func penalidadeHorizontal(
        casa: Int,
        casaBaseMao: Int,
        alcanceMao: Int,
        folgaTempo: Bool
    ) -> Int {
        if casa == 0 && folgaTempo { return 0 }
        let fimJanela = casaBaseMao + alcanceMao
        if casa < casaBaseMao {
            return (casaBaseMao - casa) + alcanceMao
        } else if casa > fimJanela {
            return (casa - fimJanela) + alcanceMao
        }
        return 0
    }
}
```

---

## 10. Como o Som Nasce: Osciladores, Filtros ZDF, Cordas Físicas, Bateria/Percussão e Sampler

> [!IMPORTANT]
> **Alinhamento com o RemixStudio (`AGENTS.md`):** o motor `RemixMotor` segue o princípio **“Nada é sintetizado”** — ele toca apenas a voz, os stems originais, Apple Loops do Catálogo de Sons e batidas avulsas (`secoes[].batidas`). Esta seção documenta como o **Logic Pro** gera a forma de onda em `MADSP.framework` e `MAAudioEngine.framework` exclusivamente como referência técnica completa. **Ela não deve ser usada para reintroduzir instrumentos sintetizados no `RemixMotor`.**

> **Base de evidências desta seção:** análise estática com **Kuna** (`kuna decompile`), `nm` e `otool` sobre o slice `arm64` de `MADSP.framework` e `MAAudioEngine.framework`. Comportamento dinâmico em runtime não foi capturado.

---

### 10.1. Osciladores (`MADSP.framework`)

Os sintetizadores nativos do Logic combinam diversas famílias de osciladores, todas otimizadas em bloco com SIMD (NEON) ou `Accelerate` (`vDSP`):

- **Virtual Analog *antialiased* por BLIT (`CBlitOsc`, `0x6b3ca8` e `0x6b47f4`):**
  - Gera **Saw**, **Pulse**, **Triangle**, **Dirac**, **SawSync** e **PulseSync** a partir de uma tabela pré-calculada **BLIT** (*Band-Limited Impulse Train*, `m_pBlit`, `0x1000` = 4096 amostras) e janela de 8 pontos por voz para evitar *aliasing* acima de Nyquist.
  - Em `CBlitOsc::Process` (`0x6b3ca8`), o motor agrupa **até 4 vozes simultâneas (`a1[0..3]`)** em layout *Structure-of-Arrays* (SoA) e despacha rotinas vetorizadas como `ProcessOptSaw`, `ProcessOptPulse`, `ProcessOptTriangle`, `Process_SawSync_GSIMD` e `Process_PulseSync_GSIMD`.
- **RetroSynth (`CRetroSynthOscAnalog` `0xbef6c4`, `OscSync` `0xbf0664`, `OscDigi` `0xbf155c`, `OscFM` `0xbf2230`):**
  - No `CRetroSynthOscFM::Process` (`0xbf2230`), a síntese **FM de 2 operadores** processa o bloco inteiro via `vDSP` (`vDSP_vmul`, `vDSP_vma`, `vDSP_vsma`, `vDSP_vadd`), usando mixagem quadrática $1 - x^2$ entre moduladores e `vDSP_vclip` com teto de índice em `1000.0f` (`0x447a0000`).
- **Outros motores clássicos em `MADSP`:**
  - `COscillator` (ES2, com `ProcessSyncOut`), `CDigiOsc` / `CDigiOsc2` (wavetables/digiwaves), `CPDOsc` (*Phase Distortion*), `CMiniFMVoice` (EFM1), `CDS1Voice` (Drum Synth / Ultrabeat) e `COrganBackplane` + `CLeslie` (tonewheels + caixa rotativa Doppler).
- **Alchemy (`AlchemyAudioLib2`):** reúne 5 arquiteturas de voz combináveis:
  - `VAVoice`: osciladores em tabela (`OscillatorTables`).
  - `AdditiveVoice`: soma de parciais senoidais com `SineLutTemplate<2048u>` e efeitos diretamente sobre parciais (`AdditiveEffectEffComb`, `EffStrum`, `DissHarm`).
  - `SpectralVoice`: ressíntese espectral STFT em tempo real (`SpectralEffectBlur`, `BinShift`, `PShift`, `Shimmer`, `Stretch`).
  - `GranularVoice`: nuvens granulares com janelamento e dispersão.
  - `FormantVoice`: modelagem de formantes vocais.

---

### 10.2. Filtros Virtuais Analógicos ZDF / TPT e Biquads SIMD

Decompilando **`AlchemyAudioLib2::SVFTFilter::process` (`0x9416bc`)** e **`MoogTFilter::process` (`0xcc05fc`)** (mesma família de `CMoogTFilter`, `OTATFilter` e `MS20TFilter` em `MADSP`):

1. **Frequência normalizada e pré-distorção bilinear exata (TPT / *Zero-Delay Feedback*):**
   - Converte o cutoff em pitch para frequência normalizada $f_c = 2^{p - 5{,}75} \cdot 440 / f_s$, limitada a `0.48f` no SVF e `0.45f` no Moog Ladder.
   - Calcula o ganho do integrador trapezoidal:
     $$g = \tan(\pi f_c)$$
   - No `MoogTFilter`, a ressonância é escalada até `4.4444447f` para permitir auto-oscilação estável.
   - Para eliminar *zipper noise*, `(g, ressonância, drive)` são interpolados linearmente amostra a amostra ao longo do bloco (`(alvo - atual) / numFrames`).
2. **Saturação não-linear por aproximação racional de Padé `[4/6]` de $\tanh(x)/x$:**
   - Em vez de chamar `tanhf` caro dentro do loop ZDF, os filtros calculam o ganho de corda exato com uma aproximação racional de Padé em `float`:
     $$\frac{\tanh(x)}{x} \approx \frac{21x^4 + 1260x^2 + 10395}{x^6 + 210x^4 + 4725x^2 + 10395} \quad (|x| \le 4{,}373126)$$
   - Para $|x| > 4{,}373126$, satura suavemente com $\frac{0{,}9992816}{|x|}$.
3. **Filtros lineares e EQs (`CBiquadChain`, `0x168284..0x170364`):**
   - Implementados em *Transposed Direct Form II*, com caminhos vetorizados especializados para 1, 2, 4 e 8 biquads em cascata tanto em `float` quanto em `double` (`ProcessTransposedMono4_GSIMD`, `ProcessOptDouble`).

---

### 10.3. Modelagem Física de Cordas (FDTD e Waveguide)

O `MADSP.framework` traz **dois modelos físicos completos de corda vibrante**:

- **Diferenças Finitas no Domínio do Tempo — FDTD 1D/2D (`CFDString` `0x3a1e7c` e `CFDString2D` `0xb6238c`, Sculpture):**
  - Discretiza a corda em $N$ massas (`SetNumElements`) vibrando em **2 planos ortogonais** (horizontal e vertical em `CFDString2D`).
  - Resolve a EDP da corda rígida amortecida com:
    - **Rigidez / inarmonicidade (`SetStiffness`):** termo de 4ª derivada espacial (stencil de 5 pontos com pesos `-v7` nos extremos e `+4*v7` no centro em `CalculateCoefficients`).
    - **Perdas internas dependentes da frequência (`SetInnerLoss`)** e **amortecimento do meio (`SetMediaLoss`)**.
    - **Guarda de estabilidade CFL em tempo real (`0x3a1e7c`):** verifica o discriminante numérico e reduz iterativamente rigidez/amortecimento (até 10 iterações com fator `-0.9f / v11`) caso os parâmetros do usuário ameacem violar o critério de Courant-Friedrichs-Lewy, evitando divergência para `NaN`/`Inf`.
  - **Excitadores (`CFDExcite2D`):** arco, palheta, martelo ou ruído injetando força em `SetExcitePos` / `SetExciteWidth`.
  - **Captadores (`CFDPickup2D`):** leem o deslocamento da corda em dois pontos independentes (`SetPickupPos`, `SetPickupPan`).
- **Guia de Onda Digital — Digital Waveguide (`CWGString` `0x2abf28` + `CIntWriteWaveGuide` + `CClavinetExcite`):**
  - Usado em cordas dedilhadas e percutidas (ex.: Clavinet): mantém duas linhas de atraso bidirecionais (ondas viajando para a esquerda e para a direita) com interpolação fracionária para afinação precisa e filtro passa-baixas de perda nas extremidades.
  - Complementado por **`SympatheticStrings`** (ressonância simpática entre cordas abertas) e **`CModelledBassVoice`**.

---

### 10.4. Multi-Sampler e Disk Streaming RT (`MAAudioEngine.framework`)

Para os Session Players acústicos (**Studio Bass**, **Studio Piano** e **Drum Kit Designer**), a forma de onda vem de multi-samples em **`MDSampler::CSamplerVoice::Render` (`0x1315a4`)**:

- **Cabeçalho em RAM + streaming em páginas de 1 MiB (`CFileCacheManager::GetData`, `0xed8f0`):**
  - O início de cada amostra permanece residente em RAM para disparo imediato.
  - O restante é indexado por páginas de **1 MiB** (`a2 >> 0x14`).
  - A thread de áudio consulta o cache com **`os_unfair_lock_trylock`** — se o lock estiver ocupado pela FIFO assíncrona de leitura de disco (`DoFiFo`), ela não bloqueia.
- **Processamento por voz:**
  - Interpolação de pitch (`SetPitchBend` / `CalculateTimeModFactor`) ou time-stretch integrado (`ChangeElasticAudioObject` usando os motores `CElasticAudio`).
  - Loops de sustain com crossfade de potência constante (`SetSustainXFadeEQPower`), filtro individual por voz (`SetFilterType`) e envelope de amplitude (`CalcVolume`).

---

### 10.5. Bateria e Percussão: Drum Synth (`CMicrobeat`), Ultrabeat (`CDS1Voice`), `CPercNoise`, `MDAnimalSampler` e Vassourinhas

Enquanto a seção 10.3 cobre cordas, a bateria e a percussão no Logic Pro nascem de **quatro motores complementares** distribuídos entre `MADSP.framework` e `MAAudioEngine.framework`:

#### 10.5.1. Drum Synth (`CMicrobeat`) como fachada macro sobre o Ultrabeat (`CDS1Voice`)
A inspeção das referências à string `"Drum Synth"` (`0xf212a4` → `CMicrobeatShell::CMicrobeatShell` em `0xc36a74`) mostra que o **Drum Synth moderno não é um motor de áudio separado**: `CMicrobeatShell` e `CMicrobeatMacro` (`0x6dc468`, `0x6dddc0`, `0x6de97c`) atuam como uma **camada de macros** que configura uma voz **`CDS1Voice`** (o motor do Ultrabeat) com **24 módulos organizados em 4 categorias**:

| Categoria | Módulos (24 no total) |
|---|---|
| **Kicks (5)** | *Heavy Kick*, *Hard Kick*, *Punch Kick*, *Air Kick*, *Tight Kick* |
| **Snares and Claps (8)** | *Snappy Snare*, *Air Snare*, *Electronic Snare*, *Gritty Snare*, *Mechanical Clap*, *Human Clap*, *Synthetic Side Stick*, *Silicon Side Stick* |
| **Percussion (6)** | *Deep Tom*, *Tight Tom*, *Metal Machine*, *80s Cowbell*, *Membrane*, *Shaker* |
| **Hats and Cymbals (5)** | *Crash Cymbal*, *Ride Cymbal*, *Bell Cymbal*, *Smooth Hi-Hat*, *Sharp Hi-Hat* |

Os controles musicais expostos ao usuário (`Punch`, `Tension`, `Attack`, `Snap`, `Weight`, `Brightness`, `Low End`, `Color`, `Tone`, `Body`, `Shape`, `Size`, `Decay`, `Speed`, `Sweep`, `Harmonic`, `Saturation`, `Grind`, `Overdrive`, `Crush`, `Dirt`, `Material`, `Position`, `Noise`, `Bell`, `Character`, `Rattle`, `Cycles`, `Grain`, `Side`, `Edge`, `Tuning`, `Wooden`) são traduzidos por `CMicrobeatMacro` para parâmetros brutos da voz `CDS1Voice` e para referências de ROM metálica (`RegisterNewSampleRomFromSettingData`, `0xc38248`).

#### 10.5.2. Anatomia de uma voz de bateria/percussão (`CDS1Voice::CDS1Voice` `0x50a2d4` e `CDS1Voice::Process` `0x50f69c`)
Cada voz `CDS1Voice` é um sintetizador percussivo híbrido completo:
- **3 × `COscillator`:** osciladores de áudio/PM/FM e *pitch drop* para corpo tonal de bumbos, tons e timbres sintéticos.
- **1 × `CSampleOsc`:** reprodutor de amostras com até **16 camadas** (`0x10`, `CFileRef` para transientes e ROM embutida como `Complex/Metallic 01..10.raw` para pratos e chimbais).
- **1 × `CFDString` + `CFDOsc` (128 massas FDTD):** a mesma física de diferenças finitas do Sculpture (`0x80` elementos) reaproveitada dentro da voz de bateria para simular **pele, membrana e ressonância metálica** (*Membrane*, *Tom*, *Side Stick*).
- **1 × `CPercNoise` (`0x143d64`) — gerador de ruído percussivo granulado:**
  - Gera ruído via LCG (`state = state * 0x19660d + 0x3c6ef35f`), escalado por `4.656613e-10f` ($2^{-31}$).
  - Em vez de ruído branco contínuo, aplica ***sample-and-hold* com período aleatório (jitter)**: a contagem de amostras mantidas escala com $\text{dirt}^2 \cdot 0{,}005 \cdot f_s$, produzindo textura granulada de esteira de caixa, *shaker* e chiado metálico antes do filtro ressonante multimodo (`SetFilterMode`, `SetCutoff`, `SetResonance`).
- **Ring Modulator (`vDSP_vmul`):** multiplica Osc 1 e Osc 2 em bloco para criar **parciais inarmônicos metálicos** (cowbells, sinos, chimbais).
- **4 × `CBezierEnv`:** envelopes com curvatura Bézier por segmento — essenciais para o *pitch drop* exponencial de bumbos e para rajadas (*multi-burst*) de *claps* — combinados com suavização exponencial $1 - e^{-2300 / (t \cdot f_s)}$ nos transientes.
- **2 × `CPolyLfo`**, **1 × `CWaveShaper`** (saturação/overdrive) e **2 × `CBiquadChain`** (filtragem/EQ da peça).

#### 10.5.3. Bateria Acústica (`MDAnimalSampler` = Drum Kit Designer, `MAAudioEngine.framework`)
Para os kits acústicos dos Session Players, `MDAnimalSampler` (`0x22874c..0x2311f4`) orquestra múltiplos `CSamplerInst` modulares sobre o `MDSampler`/`CFileCacheManager`:
- Montagem dinâmica por peça (**`AddKitpiece`** / **`RemoveKitpiece`** / **`KitpieceName`**), permitindo trocar bumbo, caixa ou pratos sem recarregar o kit inteiro.
- Suporte a kits estéreo e *multi-mic* (**`UsesStereoKit`**), ajuste de envelopes por peça (**`EnvelopeScale`**), compilação de tabelas de mapeamento MIDI (**`CompileTables`**) e despacho em **`InputMidiEvent`**.

#### 10.5.4. Bateria com Vassourinhas (`CMidiProcessorBrushDrums`, `0x97d218..0x986f1c` em `MADSP.framework`)
Como tocar com vassourinhas (*brushes*) não se comporta como baquetas simples, o Logic aplica um processador MIDI dedicado:
- **`HandPicker`:** rastreia estado independente de mão esquerda e direita (`SetByChannel`).
- **`LinearSweep`:** calcula articulação, pitch e velocity de varreduras lineares contínuas conforme velocidade/duração.
- **`BrushLoop`:** gerencia loops de vassourinha sincronizados ao andamento e ao compasso (`LayDownBrush`, `TempoWatchCallback`, `LoopBarCallbackStatic`, `GetTempoBoundariesForPitch`).
- **Abafamento e *ducking* dinâmicos:** escolhe o estado de abafamento por velocidade e tempo (`DetermineMuteStateForTap`, `DetermineMuteStateForFlex`) e atenua caudas anteriores quando uma nova batida entra (`DuckAccordingToProperty`).

---

### 10.6. Amostras de Código Clean-Room (C++20 de Referência DSP)

> [!NOTE]
> Trechos didáticos *clean-room* em C++20 que ilustram os seis blocos DSP fundamentais acima (sem código proprietário da Apple). São apenas referência de estudo — não fazem parte do `RemixMotor`.

#### 10.6.1. Oscilador dente-de-serra *antialiased* (PolyBLEP)

```cpp
#include <cmath>

struct OsciladorSerraPolyBLEP {
    float fase = 0.0f;       // [0, 1)
    float incremento = 0.0f; // frequencia / taxaAmostragem

    void definirFrequencia(float freqHz, float taxaAmostragem) {
        incremento = freqHz / taxaAmostragem;
    }

    static float polyBLEP(float t, float dt) {
        if (t < dt) {
            t /= dt;
            return t + t - t * t - 1.0f;
        }
        if (t > 1.0f - dt) {
            t = (t - 1.0f) / dt;
            return t * t + t + t + 1.0f;
        }
        return 0.0f;
    }

    float proximo() {
        float valor = 2.0f * fase - 1.0f; // serra ingênua
        valor -= polyBLEP(fase, incremento); // suaviza a descontinuidade
        fase += incremento;
        if (fase >= 1.0f) fase -= 1.0f;
        return valor;
    }
};
```

#### 10.6.2. Filtro SVF Zero-Delay Feedback (TPT) com Padé `[4/6]` de $\tanh(x)/x$

```cpp
#include <cmath>
#include <numbers>

struct FiltroSVFZDF {
    float s1 = 0.0f;
    float s2 = 0.0f;
    float gAtual = 0.1f;
    float kAtual = 1.0f; // amortecimento: 2 * (1 - ressonancia)

    static float padeTanhSobreX(float x) {
        const float ax = std::abs(x);
        if (ax > 4.373126f) return 0.9992816f / ax;
        const float x2 = x * x;
        const float num = x2 * (x2 * 21.0f + 1260.0f) + 10395.0f;
        const float den = x2 * (x2 * (x2 + 210.0f) + 4725.0f) + 10395.0f;
        return num / den;
    }

    void processarBloco(
        float* amostras,
        int n,
        float freqHz,
        float ressonancia, // [0, 1]
        float drive,
        float taxaAmostragem
    ) {
        if (n <= 0) return;
        const float fcNorm = std::min(freqHz / taxaAmostragem, 0.48f);
        const float gAlvo = std::tan(fcNorm * std::numbers::pi_v<float>);
        const float kAlvo = 2.0f * (1.0f - ressonancia);
        const float passoG = (gAlvo - gAtual) / static_cast<float>(n);
        const float passoK = (kAlvo - kAtual) / static_cast<float>(n);

        for (int i = 0; i < n; ++i) {
            const float x = amostras[i] * drive;
            const float ganhoNL = padeTanhSobreX(x);
            const float g = gAtual * ganhoNL;

            // Resolução analítica do loop TPT/ZDF sem atraso de 1 amostra
            const float a1 = 1.0f / (1.0f + g * (g + kAtual));
            const float a2 = g * a1;
            const float a3 = g * a2;

            const float v3 = x - s2;
            const float v1 = a1 * s1 + a2 * v3;
            const float v2 = s2 + a2 * s1 + a3 * v3;

            s1 = 2.0f * v1 - s1;
            s2 = 2.0f * v2 - s2;
            amostras[i] = v2; // saída passa-baixas (passa-banda = v1)

            gAtual += passoG;
            kAtual += passoK;
        }
    }
};
```

#### 10.6.3. Corda rígida amortecida por Diferenças Finitas (FDTD 1D com guarda CFL)

```cpp
#include <algorithm>
#include <cmath>
#include <vector>

struct CordaFDTD1D {
    std::vector<float> uAnt, uAtual, uProx;
    float c2 = 0.25f;     // número de Courant ao quadrado
    float rigidez = 0.0f; // termo de 4ª derivada espacial (inarmonicidade)
    float perda = 0.0005f;

    explicit CordaFDTD1D(int numElementos)
        : uAnt(numElementos, 0.0f), uAtual(numElementos, 0.0f), uProx(numElementos, 0.0f) {}

    void configurar(float courant, float rigidezDesejada, float perdaMedia) {
        c2 = std::clamp(courant * courant, 0.01f, 0.85f);
        perda = std::max(0.0f, perdaMedia);
        rigidez = std::max(0.0f, rigidezDesejada);

        // Guarda de estabilidade CFL: reduz rigidez até satisfazer c2 + 16*rigidez <= 0.95
        for (int iter = 0; iter < 10 && (c2 + 16.0f * rigidez) > 0.95f; ++iter) {
            rigidez *= 0.5f;
        }
    }

    void excitar(int idx, float forca) {
        if (idx >= 2 && idx + 2 < static_cast<int>(uAtual.size())) {
            uAtual[idx] += forca;
        }
    }

    float proximo(int idxCaptador) {
        const int n = static_cast<int>(uAtual.size());
        const float invAmort = 1.0f / (1.0f + perda);

        for (int i = 2; i < n - 2; ++i) {
            const float laplaciano2 = uAtual[i + 1] - 2.0f * uAtual[i] + uAtual[i - 1];
            const float laplaciano4 =
                uAtual[i + 2] - 4.0f * uAtual[i + 1] + 6.0f * uAtual[i] -
                4.0f * uAtual[i - 1] + uAtual[i - 2];

            uProx[i] = (2.0f * uAtual[i] - (1.0f - perda) * uAnt[i] +
                        c2 * laplaciano2 - rigidez * laplaciano4) * invAmort;
        }

        uAnt.swap(uAtual);
        uAtual.swap(uProx);
        return uAtual[std::clamp(idxCaptador, 2, n - 3)];
    }
};
```

#### 10.6.4. Corda por Guia de Onda Digital bidirecional (Waveguide)

```cpp
#include <algorithm>
#include <cmath>
#include <vector>

struct CordaWaveguide {
    std::vector<float> atraso;
    int escrita = 0;
    float atrasoFracionario = 100.0f;
    float estadoLPF = 0.0f;
    float amortecimento = 0.996f;
    float brilho = 0.5f; // coeficiente do filtro passa-baixas da ponte

    explicit CordaWaveguide(int capacidadeMax) : atraso(capacidadeMax, 0.0f) {}

    void definirFrequencia(float freqHz, float taxaAmostragem) {
        // -0.5 compensa o atraso de fase do filtro passa-baixas de 1º ordem
        const float periodo = taxaAmostragem / std::max(freqHz, 20.0f) - 0.5f;
        atrasoFracionario = std::clamp(periodo, 2.0f, static_cast<float>(atraso.size() - 2));
    }

    float proximo(float excitacao) {
        const int n = static_cast<int>(atraso.size());
        float leituraPos = static_cast<float>(escrita) - atrasoFracionario;
        while (leituraPos < 0.0f) leituraPos += static_cast<float>(n);

        const int i0 = static_cast<int>(leituraPos);
        const int i1 = (i0 + 1) % n;
        const float frac = leituraPos - static_cast<float>(i0);
        const float amostra = atraso[i0] + frac * (atraso[i1] - atraso[i0]);

        // Perda dependente de frequência na terminação (ponte/pestana)
        estadoLPF = brilho * amostra + (1.0f - brilho) * estadoLPF;
        const float saida = excitacao + amortecimento * estadoLPF;

        atraso[escrita] = saida;
        escrita = (escrita + 1) % n;
        return saida;
    }
};
```

#### 10.6.5. Voz de Bumbo / Tom Sintético (Pitch-Drop Exponencial + Saturação)

Ilustra o núcleo tonal de uma voz percussiva sintética (bumbo/tom): envelope de frequência exponencial independente do envelope de amplitude, clique inicial opcional e saturação suave (`tanh`).

```cpp
#include <algorithm>
#include <cmath>
#include <numbers>

struct VozBumboSintetico {
    float fase = 0.0f;
    float envAmp = 0.0f;
    float envPitch = 0.0f;
    float envClique = 0.0f;

    float freqBaseHz = 52.0f;
    float saltoPitchHz = 140.0f;
    float coefAmp = 0.9995f;
    float coefPitch = 0.9965f;
    float coefClique = 0.985f;
    float drive = 1.6f;
    float taxaAmostragem = 48000.0f;

    static float coefDecaimentoMs(float tempoMs, float fs) {
        const float amostras = std::max(1.0f, tempoMs * 0.001f * fs);
        // -6.907755f ≈ ln(0.001) → decai ~60 dB no intervalo tempoMs
        return std::exp(-6.907755f / amostras);
    }

    void disparar(float velocidade, float freqHz, float sweepHz, float decayMs, float pitchDecayMs, float fs) {
        taxaAmostragem = fs;
        freqBaseHz = freqHz;
        saltoPitchHz = sweepHz;
        coefAmp = coefDecaimentoMs(decayMs, fs);
        coefPitch = coefDecaimentoMs(pitchDecayMs, fs);
        coefClique = coefDecaimentoMs(4.0f, fs);
        fase = 0.0f; // fase inicial fixa garante ataque consistente
        envAmp = std::clamp(velocidade, 0.0f, 1.0f);
        envPitch = 1.0f;
        envClique = envAmp;
    }

    float proximo() {
        if (envAmp < 1e-5f) return 0.0f;

        const float freqAtual = freqBaseHz + saltoPitchHz * envPitch;
        const float corpo = std::sin(fase * 2.0f * std::numbers::pi_v<float>) * envAmp;
        const float clique = (envClique * 0.25f) * std::sin(fase * 6.0f * std::numbers::pi_v<float>);

        fase += freqAtual / taxaAmostragem;
        if (fase >= 1.0f) fase -= 1.0f;

        envAmp *= coefAmp;
        envPitch *= coefPitch;
        envClique *= coefClique;

        return std::tanh((corpo + clique) * drive);
    }
};
```

#### 10.6.6. Gerador de Ruído Percussivo Granulado + Ring Mod Metálico (Caixa / Clap / Chimbal)

Demonstra o princípio de *sample-and-hold* com jitter (para dar aspereza variável à esteira/shaker) somado a modulação em anel de dois osciladores inarmônicos filtrados por passa-banda/passa-alta de 1ª/2ª ordem (SVF simples).

```cpp
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <numbers>

struct RuidoPercussivoEMetalico {
    uint32_t estadoLCG = 0x12345678u;
    int contagemHold = 0;
    float ultimoRuido = 0.0f;

    float faseA = 0.0f;
    float faseB = 0.0f;
    float s1 = 0.0f;
    float s2 = 0.0f;

    float gerarLCG() {
        // Mesma família de congruência linear 32-bit usada em DSPs leves
        estadoLCG = estadoLCG * 1664525u + 1013904223u;
        return static_cast<float>(static_cast<int32_t>(estadoLCG)) * (1.0f / 2147483648.0f);
    }

    float proximo(
        float dirt,          // [0, 1] controla o tamanho médio do grão (sample-and-hold)
        float mixMetal,      // [0, 1] mistura entre ruído granulado e ring mod inarmônico
        float freqBaseHz,    // frequência do oscilador metálico A
        float razaoInarm,    // ex.: 1.471f (cowbell/chimbal metálico)
        float cutoffHz,
        float ressonancia,   // [0, 0.98]
        float taxaAmostragem
    ) {
        if (contagemHold > 0) {
            --contagemHold;
        } else {
            const float d = std::clamp(dirt, 0.0f, 1.0f);
            const float baseHold = d * d * (0.005f * taxaAmostragem);
            const float jitter = 0.5f * (gerarLCG() + 1.0f); // [0, 1]
            contagemHold = static_cast<int>(baseHold + baseHold * jitter);
            ultimoRuido = gerarLCG();
        }

        // Ring mod de duas ondas quadradas em razão inarmônica
        const float sqA = (faseA < 0.5f) ? 1.0f : -1.0f;
        const float sqB = (faseB < 0.5f) ? 1.0f : -1.0f;
        const float metal = sqA * sqB;

        faseA += freqBaseHz / taxaAmostragem;
        faseB += (freqBaseHz * razaoInarm) / taxaAmostragem;
        if (faseA >= 1.0f) faseA -= 1.0f;
        if (faseB >= 1.0f) faseB -= 1.0f;

        const float entrada = ultimoRuido * (1.0f - mixMetal) + metal * mixMetal;

        // Filtro SVF TPT linear; saída passa-banda (v1) destaca esteira/metal
        const float fc = std::min(cutoffHz / taxaAmostragem, 0.48f);
        const float g = std::tan(fc * std::numbers::pi_v<float>);
        const float k = 2.0f * (1.0f - std::clamp(ressonancia, 0.0f, 0.98f));
        const float a1 = 1.0f / (1.0f + g * (g + k));
        const float a2 = g * a1;
        const float a3 = g * a2;
        const float v3 = entrada - s2;
        const float v1 = a1 * s1 + a2 * v3;
        const float v2 = s2 + a2 * s1 + a3 * v3;
        s1 = 2.0f * v1 - s1;
        s2 = 2.0f * v2 - s2;

        return v1;
    }
};
```
