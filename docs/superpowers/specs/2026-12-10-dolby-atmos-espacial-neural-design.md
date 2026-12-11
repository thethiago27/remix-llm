# Master Dolby Atmos (ADM BWF) com Diretor Espacial Neural (`espacial-atmos-v1`)

Data: 10/12/2026. Estado: **aprovado pelo usuário em 10/12/2026**, com as correções da revisão técnica do mesmo dia (resumidas na Seção 8) já aplicadas no texto.
Referências anteriores:
- `docs/superpowers/specs/2026-12-09-evolucoes-arquiteturais-design.md` (`modelos-v1`, F-SAT-NEURAL BNNS)
- `docs/superpowers/specs/2026-12-10-audio-ml-studio-v2-design.md` (`modelos-v2`, F-MASTER-ESTUDIO v2, F-BATERIA-PECAS / DrumSep, ABI 7)

---

## 1. Intenção e contexto

O `RemixStudio` já entrega remixes estéreo com separação neural em dois estágios (`HTDemucs` + `Mel-Band RoFormer` + `DrumSep`), análise rítmico-harmônica neural (`Beat This!`, `SwiftF0`, Viterbi), cadeia vocal de estúdio (`F-VOZ-ESTUDIO`) e masterização por gênero (`F-MASTER-ESTUDIO` v2).

O próximo salto é permitir que o `RemixStudio` **exporte um master Dolby Atmos real em ADM BWF (48 kHz / 24-bit)**, pronto para abrir diretamente no Logic Pro, no Dolby Atmos Renderer ou em fluxos de entrega Apple Music Spatial Audio — resolvendo o problema central da mixagem espacial automatizada: **decidir, de forma musical e adaptativa ao áudio de cada música, onde cada elemento deve ficar e como ele se move no espaço 3D**.

Em vez de depender de posições estáticas ou apenas de regras fixas, o posicionamento será conduzido por uma **rede neural leve treinada especificamente para o projeto (`CrossStemSpatialTransformer`)** em PyTorch/MPS e exportada para **CoreML (`.mlmodelc`, ~350 KB)** no mesmo padrão de `tools/treino-bnns/` e `ModelosOpcionais`:
- A rede analisa todos os buses e sub-buses **simultaneamente** (via atenção cruzada entre stems) batida a batida, enxergando tanto os objetos móveis quanto as âncoras fixas do bed (`bateria_chao`, `baixo`, `vocal_seco`).
- O treinamento usa **Perda Psicoacústica Diferenciável (*physics-informed*)** combinada a *priors* de engenharia Atmos: a rede aprende a **desmascarar espectralmente** stems que competem nas mesmas bandas críticas (especialmente ao redor da voz), equilibrar o centro de gravidade L/R, respeitar gravidade acústica nos graves (`Z = 0`), expandir o espaço nos drops/build-ups e manter trajetórias suaves — com suporte nativo a *fine-tuning* futuro a partir de ADM BWFs editados pelo usuário no Logic Pro.

**Princípio de propriedade intelectual e licenciamento:** 100% construído com código próprio (MIT), frameworks nativos do macOS (`CoreML`, `Accelerate`, `AVFoundation`) e especificações abertas (**ITU-R BS.2076 ADM** e **EBU Tech 3306 RF64 / BW64**). Nenhum binário, asset, HRTF ou codec proprietário da Dolby é copiado ou reutilizado. Os pesos do modelo neural serão publicados sob controle de tamanho e SHA-256 em GitHub Releases (`modelos-v3`) e baixados somente mediante confirmação explícita do usuário.

---

## 2. Objetivos, não objetivos e antiobjetivos

### Objetivos
1. **Sub-buses espaciais sob demanda no `RemixMotor` (C++20, mantendo ABI 7 intacta):**
   - Expor **8 nomes de sub-buses espaciais dedicados** via o mecanismo existente `OpcoesDeRender.buses` (alocados e devolvidos **somente** quando explicitamente pedidos, mantendo custo zero no render estéreo padrão e preservando intactos `stems/*.wav` e `metricas-v2.json` mesmo quando `exportarStems` e `exportarAtmos` estiverem ambos ligados):
     - `bateria_aereos` (**acompanhado**): `hat` + `perc` programados, peças `toms`/`cymbals` do `F-BATERIA-PECAS` ou, sem DrumSep, a banda acima de 250 Hz de `bateria_original` (passa-alta Butterworth de fase zero), terminado por um passa-alta de 120 Hz.
     - `bateria_chao` (**resíduo**): `bateria_final − bateria_aereos` — `kick`, `clap`/`snare`, `roloDeCaixa`, o grave da bateria original e todo resíduo não linear (pegada do funk, `F-GRAVE-SAT-MULTIBANDA`, `F-SAT-NEURAL`) ficam no chão, por construção.
     - `baixo_espacial`, `harmonia_espacial`, `sintes_espacial`, `chops_espacial`: cópias espaciais dos respectivos buses instrumentais que recebem integralmente as varreduras `LadderFilter` (`filtroAbrindo`/`filtroFechando`), as pausas de seção e os cortes de `F-BREQUE-COM-CAUDA` (`!breque->daPausa`), sem alterar os buses `baixo`/`harmonia`/`sintes`/`chops` usados em `stems/*.wav` e `metricasV2`. *(O bus `fx` já recebe os efeitos de seção diretamente e é reutilizado como está.)*
     - `vocal_ambiencia` (**acompanhado**): cauda molhada da voz (`reverb` leve/distante + `eco_no_vocal`), com os mesmos ganhos de seção, swing e a cadeia `F-VOZ-ESTUDIO` ligada à da voz (os controles calculados sobre a voz inteira).
     - `vocal_seco` (**resíduo**): `vocal_final − vocal_ambiencia`, de forma que `vocal_seco + vocal_ambiencia` reconstrua o bus `vocal` por construção; o que sobrar da cadeia (o limiter de proteção) fica no seco, que vai ao bed.
2. **Modelo neural `espacial-atmos-v1` (`tools/treino-espacial/` → CoreML `.mlmodelc`):**
   - Arquitetura `CrossStemSpatialTransformer` (~85K parâmetros com `d_model = 64`, FP32, < 500 KB compilado) treinável no Mac (MPS) em minutos com gerador multi-stem realista + features opcionais de stems reais (`--musica`) + *fine-tuning* supervisionado opcional a partir de pastas pareadas de render + ADM BWF editado no Logic Pro (`--adm-ref`).
   - Função de perda diferenciável com 6 termos: desmascaramento espectral-espacial, equilíbrio L/R, gravidade acústica por frequência, arco dramático por seção + condicionamento do plano, suavidade cinética e *prior* suave de engenharia Atmos.
   - Verificação automatizada PyTorch vs CoreML com erro máximo `< 1e-4` (seguindo `tools/treino-bnns/exportar.py`).
3. **Condicionamento opcional nativo no `Plano` (`plano.espacial` / `secoes[].espacial`):**
   - Campo opcional nativo `espacial` (`{ abertura, movimento, altura }` em `[0.0, 1.0]`) na raiz do `Plano` e sobrescrita opcional por seção em `SecaoDoPlano`, validado no `EditorDoPlano`/`Validacao` e consumido exclusivamente pelo pipeline de exportação Atmos (sem criar pseudo-flag no catálogo de A/B estéreo).
   - Se `espacial` for omitido, o condicionamento deriva automaticamente do `kit` e da energia/rótulo das seções.
4. **Exportador ADM BWF 48 kHz / 24-bit em conformidade com o Dolby Atmos Master ADM Profile (`ExportadorADMBWF`) + Integração no `RemixStudio`:**
   - Upsampling de alta qualidade `44.1 kHz → 48 kHz` (`AVAudioConverter` qualidade `.max`).
   - Normalização de headroom Atmos preservando o balanço exato entre todos os buses: alvo `-18.0 LUFS` integrado (ITU-R BS.1770-4 sobre fold-down 5.1 exato dos 22 canais excluindo LFE) com teto estrito de True Peak `-1.0 dBTP` (4× oversampling por canal e no fold-down estéreo `LoRo`), sem compressão de master bus. Feita em **duas passadas em streaming** (medir em blocos; depois aplicar o ganho e gravar), sem nunca manter os 22 canais da música inteira em RAM.
   - Gravação de arquivo WAV **RF64** 24-bit PCM linear, 48 kHz, **22 canais fixos**: **Bed `7.1.2` (canais 1–10)** + **12 objetos dinâmicos mono (6 pares L/R, canais 11–22)**, contendo chunks `ds64`, `bext` (BWF v1), `fmt ` (PCM linear 24-bit `wFormatTag = 1`), `data`, **`axml`** (Dolby Atmos Master ADM Profile / ITU-R BS.2076 com IDs customizados `>= 0x1000` em hexadecimal, `audioChannelFormatName` `RoomCentric*` e `speakerLabel` `RC_*`, coordenadas cartesianas `X, Y ∈ [-1, 1]`, `Z ∈ [0, 1]`, `width == depth == height == size`, `diffuse ∈ {0, 1}`) e **`chna`** (40 bytes por entrada, mapeamento 1:1 sem lacunas).
   - Fallback determinístico completo quando o `.mlmodelc` ainda não estiver baixado (nunca bloqueia a exportação nem baixa pesos sem permissão; registra aviso em `atmos.json` e no resultado do pipeline).
   - Integração limpa no `Pipeline`, `OpcoesDoProjeto` (`exportarAtmos: Bool = false`), `DirecaoView`, `Comandos` e `EstudioStore` (gerando `atmos_adm.wav`, `atmos.json` e sidecar leve `atmos_features.bin` na pasta do render, exportável via `NSSavePanel`), além de atualização do `ServicoRAGLocal` / skills.

### Não objetivos
- **Não** gerar arquivos codificados `.mp4` em Dolby Digital Plus JOC (`E-AC-3`) ou `AC-4`, nem gerar o chunk binário proprietário `dbmd` (que pertencem ao SDK fechado da Dolby; o usuário finaliza ou converte no Logic Pro / Dolby Atmos Renderer a partir do nosso ADM BWF padrão ITU-R BS.2076).
- **Não** incluir preview binaural ao vivo via `AUSpatialMixer` / Head Tracking no player do `RemixStudio` nesta entrega *(decisão arquitetural desta spec: focar 100% na exportação ADM BWF + rede neural; a estrutura intermediária `CenaEspacialAtmos` já nasce desacoplada para viabilizar preview binaural em uma fase futura sem retrabalho)*.
- **Não** alterar o render estéreo (`remix.wav`), o `arranjo.mid`, a `Analise` v1, as `metricas-v2.json` nem a suíte de A/B cego.
- **Não** quebrar a ABI C `rm_versao_abi() == 7`.

### Antiobjetivos (falha mesmo que tecnicamente funcione)
- `exportarAtmos == false` (ou `F-ESPACIAL-ATMOS` desligada) alterar **1 único bit** de `remix.wav`, dos stems existentes ou das métricas.
- O arquivo `atmos_adm.wav` ser recusado pelo **Logic Pro** (`File > Import > Dolby Atmos ADM BWF` / `MAFiles` `ADMDocument`) ou violar qualquer uma das regras estruturais/semânticas de ADM BWF observadas no validador da Dolby (sample rate diferente de 48 kHz, coordenadas polares, gaps temporais entre `<audioBlockFormat>`, duração de `audioObject` diferente da duração do `audioProgramme`, início diferente de `00:00:00.00000`, valores fora de `[-1, 1]` ou `[0, 1]`, inconsistência entre `fmt`, `chna` e `axml`).
- Graves (`kick`, `baixo/808`, sub `< 120 Hz`) flutuarem para o teto (`Z > 0`) ou puxarem para um lado só, destruindo o punch ou gerando cancelamento de fase em fold-down estéreo.
- Trajetórias 3D com saltos bruscos ("tontura") no meio de frases musicais, ou palco permanentemente desequilibrado para um lado.
- O app travar, baixar pesos sem consentimento ou falhar a exportação quando `espacial-atmos-v1.mlmodelc` não estiver instalado.

---

## 3. Restrições e invariantes do projeto

1. **Integridade da ABI 7 (`include/remix_motor.h`):**
   - `rm_versao_abi()` permanece **`7`**. Os 8 novos sub-buses espaciais (`bateria_chao`, `bateria_aereos`, `baixo_espacial`, `harmonia_espacial`, `sintes_espacial`, `chops_espacial`, `vocal_seco`, `vocal_ambiencia`) passam pelo vetor `opcoes.buses` já existente na ABI 7 e são recuperados por `rm_render_bus` / `ResultadoDoRender.buses`.
   - Quando **nenhum** sub-bus espacial é solicitado em `opcoes.buses`, o `Renderizador` não aloca nenhum buffer extra e `resultado_.nomesDosBuses` continua contendo exatamente os buses atuais. Quando solicitados, `conferirMemoria` contabiliza explicitamente as camadas extras em RAM.
   - Os 8 sub-buses espaciais são devolvidos em `resultado_.buses` somente quando solicitados e **não** entram na soma de `metricas` v1 nem `metricasV2`, nem em `nomesDosBuses` (o `render.json` não muda), nem alteram os 7 buses padrão (`stems/*.wav`), mesmo quando `exportarStems` e `exportarAtmos` estão ambos ligados. No `Pipeline`, a gravação de `stems/` filtra pelos 7 nomes padrão (`Pipeline.buses`), para os sub-buses espaciais nunca caírem em `stems/`.
2. **Invariantes do Catálogo de Flags (`catalogo.cpp`) e do `Plano` (escolha do design):**
   - `plano.espacial` e `secoes[].espacial` são **campos opcionais nativos** de `Plano` e `SecaoDoPlano` (serializados apenas quando não-`nil`, validados em `Validacao.swift` com chaves fechadas `{ abertura, movimento, altura }`, ignorados silenciosamente pelo render estéreo C++ e consumidos somente quando `exportarAtmos == true`).
   - **Por que NÃO registrar `F-ESPACIAL-ATMOS` em `catalogo.cpp`:** o catálogo de flags do motor existe exclusivamente para alterações auditáveis em A/B estéreo (testado por `FlagsDoMotorTests`, `FlagsDoJobTests` e `CombinacaoDeFlagsTests`, que exigem `buses` contendo `"master"`, `sintomas ∈ 1...6` e delta audível em `remix.wav`), e `CampoDoFormato2` impõe unicidade global de `nome` em `Formato2Tests`. Tratar `espacial` como campo opcional nativo do plano preserva 100% dessas invariantes sem relaxar nenhum teste existente.
3. **Conformidade Dolby Atmos Master ADM Profile (ITU-R BS.2076 + regras observadas no Logic Pro):**
   - Taxa de amostragem: **`48000 Hz`**, **24-bit PCM** (little-endian signed 24-bit, `wFormatTag = 1`, 3 bytes/amostra, TPDF dither 1 LSB).
   - Container: **RF64** (`RF64` + `ds64` + `WAVE` + `bext` + `fmt ` + `data` + `axml` + `chna`) com padding de 1 byte zero sempre que um chunk tiver tamanho ímpar.
   - Um único `<audioProgramme>` cobrindo exatamente `[00:00:00.00000, duracaoTotal]` (onde `duracaoTotal` = `totalAmostras / 48000.0` formatado com precisão de 5 casas decimais `HH:MM:SS.fffff`), contendo 1 `<audioContent>` que referencia todos os `<audioObject>`s (1 objeto de bed `7.1.2` + 12 objetos dinâmicos mono), todos com `start="00:00:00.00000"` e `duration == duracaoTotal`.
   - **Todos os IDs em hexadecimal maiúsculo**, formatados por uma única função (`AO_%04X`, `AP_%08X`, `AC_%08X`, `AT_%08X_%02X`, `AS_%08X`, `ATU_%08X`). IDs customizados `>= 0x1000` para o Bed `7.1.2` (`AP_00011001`, `AC_00011001..AC_0001100A`) e `0x1001..0x100C` para os 12 objetos dinâmicos (`AP_00031001..AP_0003100C`, `AC_00031001..AC_0003100C`); `audioObject`s `AO_1001` (bed) e `AO_1002..AO_100D` (objetos); `ATU_00000001..ATU_00000016` (22 trilhas).
   - **Rótulos do bed conforme os binários do Logic Pro** (conferido com `strings` no `Logic.framework` e no `MAFiles.framework` em 10/12/2026): `audioChannelFormatName` `RoomCentricLeft`, `RoomCentricRight`, `RoomCentricCenter`, `RoomCentricLFE`, `RoomCentricLeftSideSurround`, `RoomCentricRightSideSurround`, `RoomCentricLeftRearSurround`, `RoomCentricRightRearSurround`, `RoomCentricLeftTopSurround`, `RoomCentricRightTopSurround`, e `speakerLabel` `RC_L`, `RC_R`, `RC_C`, `RC_LFE`, `RC_Lss`, `RC_Rss`, `RC_Lrs`, `RC_Rrs`, `RC_Lts`, `RC_Rts`.
   - Coordenadas **estritamente cartesianas** (`<cartesian>1</cartesian>`), com `X ∈ [-1.0, 1.0]`, `Y ∈ [-1.0, 1.0]`, `Z ∈ [0.0, 1.0]`, `width == depth == height == size ∈ [0.0, 1.0]`, `diffuse ∈ {0, 1}` (binário conforme perfil Dolby Atmos Master ADM, emitido como `0`). **Sem `importance`**: o `MAFiles` lê o campo (é opcional no BS.2076), mas um objeto mudo com importância baixa pode ser descartado por renderizadores que cortam objetos, e o padrão (10) já é o certo para objetos que tocam.
   - **`jumpPosition` conforme ITU-R BS.2076 / Dolby Profile:** bloco 0 estático com `<jumpPosition interpolationLength="0.00000">1</jumpPosition>` (salto instantâneo na posição inicial) e blocos subsequentes interpolados com `<jumpPosition interpolationLength="<duracaoDoBloco em segundos>">1</jumpPosition>`.
   - **Zero lacunas temporais (gaps) e duração não-nula** em todos os `<audioBlockFormat>` de cada `<audioChannelFormat>`: `rtime[k+1] == rtime[k] + duration[k]`, com o último bloco terminando exatamente em `duracaoTotal`. **As fronteiras são calculadas em amostras inteiras de 48 kHz e convertidas para texto uma vez cada** (`rtime[k] = texto(fronteira[k])`, `duration[k] = texto(fronteira[k+1]) − texto(fronteira[k])` em unidades de 10 µs): com 5 casas decimais (10 µs) não dá para representar cada amostra (20,8 µs), então arredondar `rtime` e `duration` de forma independente abriria lacunas de 10 µs.
   - Tabela `chna`: `numTracks == 22`, `numUIDs == 22`, cada registro de 40 bytes mapeando `trackIndex` (1-based) → `ATU_00000001..ATU_00000016` + `AT_...` + `AP_...` sem referências duplicadas nem órfãs.
4. **Offline-first, determinismo e memória:**
   - Toda extração de features (`vDSP`) e inferência CoreML (`MLComputeUnits.cpuAndNeuralEngine` ou `.cpuOnly` em testes determinísticos) operam 100% offline.
   - Pico de memória controlado: o `ExportadorADMBWF` trabalha **em duas passadas por blocos** (ex.: 65.536 frames por vez). A primeira converte para 48 kHz, monta os 22 canais, mede o LUFS e o True Peak e guarda os 22 canais em float num temporário em disco; a segunda lê o temporário, aplica o ganho e escreve o chunk `data` em int24 num arquivo temporário com renomeação atômica. Nunca há um buffer 22 canais × 48 kHz da música inteira em RAM (seriam ~1 GB para 4 minutos). Os 9 sub-buses a 44,1 kHz que o motor devolve (~85 MB cada para 4 minutos) entram em `conferirMemoria`.
   - Fixtures sintéticas minúsculas (< 10 KB) em `Tests/Referencias/espacial-atmos/` permitem rodar toda a suíte `swift test` 100% offline sem baixar os pesos treinados.

---

## 4. Abordagens consideradas (decidida pelo usuário em 10/12/2026)

| Abordagem | Descrição | Trade-offs | Decisão |
|---|---|---|---|
| **1 — Rede Neural + Sub-buses Atmos + Condicionamento leve do Plano** | Separa sub-buses espaciais (`bateria_chao` vs `bateria_aereos`, `vocal_seco` vs `vocal_ambiencia`) no motor sem quebrar a ABI 7; treina um `CrossStemSpatialTransformer` em PyTorch/MPS com perda psicoacústica diferenciável + priors Atmos; condiciona opcionalmente por `plano.espacial`; exporta ADM BWF 48 kHz / 24-bit. | Mais componentes (treino Python, sub-buses C++, CoreML Swift e escritor RF64/ADM), mas entrega separação real de altura/profundidade (pratos e ambiência no teto, graves ancorados no chão) e espacialização adaptativa ao espectro real de cada faixa. | **Escolhida pelo usuário (10/12/2026)** |
| **2 — Rede Neural sobre os 7 buses atuais (sem sub-buses nem plano)** | Usa apenas os 7 buses já devolvidos hoje, sem separar bateria ou vocal seco/molhado e sem condicionamento do plano. | Mais rápida de entregar, mas prende hi-hats/pratos no mesmo plano do kick/snare e mistura reverb vocal no centro seco, reduzindo bastante o ganho espacial real em Atmos. | Descartada |
| **3 — Regras estáticas puras sem rede neural** | Posicionamento determinístico fixo por tabela de gênero/seção. | Simples e previsível, mas ignora conflitos espectrais reais entre stems na música (não desmascara dinamicamente) e não evolui com *fine-tuning* futuro. Mantida apenas como **fallback de segurança** quando os pesos CoreML não estiverem instalados. | Mantida apenas como fallback |

---

## 5. Design técnico detalhado

```mermaid
flowchart TD
    subgraph Motor["RemixMotor C++20 (ABI 7 intacta)"]
        Prog["programarBateria / bateria_pecas"] --> BChao["sub-bus: bateria_chao (kick+snare)"]
        Prog --> BAereo["sub-bus: bateria_aereos (hats+pratos+toms+perc)"]
        Voc["tratarVocal + F-VOZ-ESTUDIO"] --> VSeco["sub-bus: vocal_seco"]
        Voc --> VAmb["sub-bus: vocal_ambiencia (reverb+eco)"]
        Outros["baixo, harmonia, sintes, chops, fx"]
    end

    subgraph Features["ExtratorDeFeaturesEspaciais (Swift + Accelerate/vDSP)"]
        BChao & VSeco & Outros --> BedCtx["3 slots de contexto do Bed (bateria_chao, baixo_espacial, vocal_seco; somente-leitura)"]
        BAereo & VAmb & Outros --> DynSlots["6 pares dinâmicos (12 objetos mono)"]
        BedCtx & DynSlots --> Tensor["Tensor [1, 9, T, 24] + Máscara [1, 9, T] + Cond [1, T, 4]"]
    end

    subgraph Neural["DiretorEspacialCoreML (CoreML .mlmodelc / Fallback)"]
        Tensor --> Model{"espacial-atmos-v1.mlmodelc instalado?"}
        Model -- "Sim" --> CoreML["CrossStemSpatialTransformer (~85K params, ~10 ms)"]
        Model -- "Não" --> Rules["DiretorEspacialFallback (regras acústicas + aviso)"]
        CoreML & Rules --> Guard["GuardaFisicaEspacial (clamp ADM, suavização cinética, anti-colisão vocal)"]
        Guard --> Cena["CenaEspacialAtmos (Bed 7.1.2 + trajetórias X,Y,Z,Size por objeto)"]
    end

    subgraph Export["ExportadorADMBWF (Swift + AVAudioConverter)"]
        Cena --> SRC["Upsampling 44.1 kHz -> 48 kHz (AVAudioConverter .max)"]
        SRC --> Norm["Normalização global Atmos (-18 LUFS / <= -1 dBTP)"]
        Norm --> RF64["Escritor RF64 em duas passadas (24-bit PCM, 22 ch) + axml + chna"]
        RF64 --> Out["atmos_adm.wav + atmos.json"]
    end
```

---

### 5.1 Sub-buses Espaciais no `RemixMotor` (C++20, ABI 7 intacta)

Para não onerar nem alterar em nada o render estéreo padrão nem os `stems/*.wav` existentes, o `Renderizador` verifica no início de `executar()` se `opcoes_.buses` solicita qualquer um dos **8 nomes espaciais dedicados** (`capturarSubBusesEspaciais`): `bateria_chao`, `bateria_aereos`, `baixo_espacial`, `harmonia_espacial`, `sintes_espacial`, `chops_espacial`, `vocal_seco`, `vocal_ambiencia`. Quando `capturarSubBusesEspaciais` estiver ligado, `conferirMemoria` contabiliza explicitamente as camadas extras em RAM.

**Regra única das duas divisões (decisão da revisão técnica):** acompanha-se a parte em que um vazamento quebraria um antiobjetivo e a parte segura é o resíduo. A reconstrução fica exata por construção (`a + b == bus_final` a menos do arredondamento do float); só a qualidade da separação depende de quão bem se acompanha. O motor instrumenta os pontos de chamada que já existem com parâmetros de saída opcionais (`nullptr` por padrão), sem copiar a ramificação das flags.

1. **`bateria_aereos` (acompanhado) e `bateria_chao` (resíduo):**
   - **Bateria programada (`programarBateria` / `programarBateriaComGroove`):** com o acompanhamento ligado, `hat` (índice `2`) e `perc` (índice `3`) também acumulam num bus `aereosProgramados`, com o mesmo ganho e a mesma posição. O `bus` normal não muda.
   - **Bateria original (`colocarBateriaPecas` / `colocarBateriaOriginal`)**, na passada cuja saída vai ao master (a com as flags quando `F-ESTICAR-*` ou `F-BATERIA-PECAS` montam outra bateria original; senão, a de sempre):
     - Com `F-BATERIA-PECAS` e peças na seção: `toms` (índice `2`) e `cymbals` (índice `3`) também acumulam em `aereosOriginais`.
     - Sem peças na seção: o trecho da seção passa por um passa-alta Butterworth de 4ª ordem **de fase zero** (`filtroPassaAltaDeQuartaOrdem`, 250 Hz) e acumula em `aereosOriginais`. Como o filtro é de fase zero, o complemento por subtração é o passa-baixa de fase zero correspondente, sem calombo nem giro de fase na região do corte.
   - **Montagem:** `aereos = pegada(aereosProgramados) + 0,9 · aereosOriginais`, onde `pegada` é a mesma cadeia de bateria do funk (compressor, distorção e ganho) e a identidade fora do funk. Depois, um passa-alta de fase zero em **120 Hz**: assim nenhum sub chega ao teto, faça o que fizerem a pegada, a `F-GRAVE-SAT-MULTIBANDA` ou a `F-SAT-NEURAL` com a soma.
   - **Resíduo:** `bateria_chao = bateria_final − aereos`, onde `bateria_final` é a bateria que sai no bus (`bateriaQueSai`, depois da `F-SAT-NEURAL`). Kick, clap, caixa, rolo, o grave da bateria original e todo resíduo não linear ficam no chão.
2. **`vocal_ambiencia` (acompanhado) e `vocal_seco` (resíduo):**
   - Em `mix.cpp`, `tratarVocal` ganha o parâmetro opcional `Audio *cauda = nullptr`. Quando não nulo, recebe a parte molhada: `saida − seco · (gL · (1 − m) + gD · m)` (com `m` a máscara suavizada do `reverb_no_vocal`, e `gL`/`gD` os `ganho_seco()` dos dois reverbs, que valem `dry_level × 2`, constantes desde a amostra 0) mais o eco pontuado da `F-PALETA-2`.
   - A cauda recebe exatamente os mesmos valores já calculados para a voz (o `ganhoDaVoz` escalar ou os `ganhosPorSecao` da `F-VOZ-POR-SECAO`, calculados uma vez sobre a voz inteira e aplicados aos dois), o `aplicarSwingNaVoz` e, na passada do `F-ESTICAR-*`, o `tratarVocal` da voz esticada com a flag.
   - **`F-VOZ-ESTUDIO` ligada:** `processarVozEstudio` ganha um sinal acompanhante opcional. Os controles (o passa-alta, os `ganhoLama`/`ganhoSib` por amostra, presença/ar e o ganho `g` da compensação de RMS) são calculados sobre a voz inteira e aplicados também ao acompanhante. O limiter de proteção não entra no acompanhante: o que ele tirar fica no resíduo, isto é, no seco.
   - **Resíduo:** `vocal_seco = vocal_final − vocal_ambiencia`.
3. **Cópias espaciais dos demais buses instrumentais (`baixo_espacial`, `harmonia_espacial`, `sintes_espacial`, `chops_espacial`) + efeitos de seção e breques:**
   - Antes de `aplicarEfeitosDeSecao`, com o acompanhamento ligado, copiam-se os buses `baixo`, `harmonia`, `sintes` e `chops` que saem (já com ganhos relativos, sidechain, `F-FX-SEM-SUB` e `F-VOZ-POR-SECAO` aplicados), e a bateria é dividida como acima.
   - Os 6 sub-buses instrumentais espaciais (`bateria_chao`, `bateria_aereos`, `baixo_espacial`, `harmonia_espacial`, `sintes_espacial`, `chops_espacial`) entram em `aplicarEfeitosDeSecao` por um **parâmetro novo e separado** (`copiasEspaciais`), tratados como a música: as varreduras `LadderFilter` (`filtroAbrindo`/`filtroFechando`, cada cópia com um filtro novo), a `parada_de_fita`, a pausa antes do drop e o silêncio em **todo** breque da `F-BREQUE-COM-CAUDA`. Não podem entrar em `outrasMusicas`: a cauda do breque é calculada de `musicas.back()`, e mudar o último da lista mudaria os bits do `fx`.
   - Os sub-buses espaciais não entram em `todos` (as métricas v1 e v2): vão para `resultado_.buses` depois das métricas, só os pedidos.
   - Os 7 buses padrão (`stems/*.wav`), o master e as `metricas-v2.json` ficam bit a bit iguais com e sem sub-buses espaciais pedidos.

---

### 5.2 Topologia do Palco Dolby Atmos (22 Canais = Bed 7.1.2 + 6 Pares Dinâmicos)

O mapeamento de canais segue as diretrizes oficiais de **Dolby Atmos Music** (preservando 100% do sub-grave em fones/AirPods e equilíbrio exato `0.00 dB` no fold-down estéreo `LoRo`, escolha do design):

| Canais PCM (1-based) | Papel ADM | `audioChannelFormatName` / `speakerLabel` / Coordenada | Fonte(s) no `RemixStudio` | Comportamento Espacial |
|---:|---|---|---|---|
| **1–2** (`L, R`) | Bed `7.1.2` (`DirectSpeakers`) | `RoomCentricLeft` / `RC_L` `(-1, 1, 0)`, `RoomCentricRight` / `RC_R` `(1, 1, 0)` | `bateria_chao` (**0 dB em L/R, sem duplicar em C**) + `baixo_espacial` (**full-range 0 dB sem HPF**, preservando sub em AirPods/binaural) + o lado da voz: `L = S`, `R = −S` (com `S = (vL − vR)/2` de `vocal_seco`) | Âncora rítmica e sub-grave intactos tanto em 7.1.4 quanto em fones |
| **3** (`C`) | Bed `7.1.2` (`DirectSpeakers`) | `RoomCentricCenter` / `RC_C` `(0, 1, 0)` | O meio da voz **só no centro**: `C = √2 · M` (com `M = (vL + vR)/2` de `vocal_seco`) | Voz ancorada no centro físico, sem centro fantasma somado ao real |
| **4** (`LFE`) | Bed `7.1.2` (`DirectSpeakers`) | `RoomCentricLFE` / `RC_LFE` `(-1, 1, 0)` *(a posição do LFE não foi conferida em fonte primária; o Logic o identifica pelo `speakerLabel`; conferir na parada da importação real)* | Auxiliar sutil de `baixo_espacial` mono, **passa-baixa de 4ª ordem em 100 Hz**, em **`-12 dB`** (excluído da medição BS.1770-4 e do fold-down `LoRo`; reforço controlado em sistemas 7.1.4 sem acúmulo de sub) | Sub-grave de apoio em salas multicanal sem comprometer fones |
| **5–10** (`Lss, Rss, Lrs, Rrs, Lts, Rts`) | Bed `7.1.2` (`DirectSpeakers`) | `RoomCentricLeftSideSurround` / `RC_Lss` `(-1,0,0)`, `RoomCentricRightSideSurround` / `RC_Rss` `(1,0,0)`, `RoomCentricLeftRearSurround` / `RC_Lrs` `(-1,-1,0)`, `RoomCentricRightRearSurround` / `RC_Rrs` `(1,-1,0)`, `RoomCentricLeftTopSurround` / `RC_Lts` `(-1,0,1)`, `RoomCentricRightTopSurround` / `RC_Rts` `(1,0,1)` | Silêncio limpo (toda espacialização surround e de altura fica sob controle exato dos 12 objetos dinâmicos) | Evita conflito entre bed difuso e objetos 3D |
| **11–12** | Objetos 1–2 (`Objects`) | `AC_00031001..AC_00031002` (`"Drums Air L/R"`) | **`bateria_aereos` (L, R)** | Hi-hats, pratos, percussão e toms posicionados/elevados dinamicamente |
| **13–14** | Objetos 3–4 (`Objects`) | `AC_00031003..AC_00031004` (`"Harmony L/R"`) | **`harmonia_espacial` (L, R)** | Stem `other` abrindo ao redor da voz com desmascaramento espectral |
| **15–16** | Objetos 5–6 (`Objects`) | `AC_00031005..AC_00031006` (`"Synths L/R"`) | **`sintes_espacial` (L, R)** | Camadas sintetizadas variando largura, profundidade e altura por seção |
| **17–18** | Objetos 7–8 (`Objects`) | `AC_00031007..AC_00031008` (`"Vocal Chops L/R"`) | **`chops_espacial` (L, R)** | Gancho vocal fatiado com movimento/alternância elevada no drop |
| **19–20** | Objetos 9–10 (`Objects`) | `AC_00031009..AC_0003100A` (`"Vocal Ambience L/R"`) | **`vocal_ambiencia` (L, R)** | Cauda de reverb e eco pontuado envolvendo laterais/traseira/teto |
| **21–22** | Objetos 11–12 (`Objects`) | `AC_0003100B..AC_0003100C` (`"FX L/R"`) | **`fx` (L, R)** | Risers subindo em `Z`, sirenes e impactos abrindo o espaço 3D |

**Por que a voz vai assim (decisão da revisão técnica):** o desenho anterior (`C = 0,7071·M` e `L/R = 0,5·M ± S`) só preservava a voz no fold-down `LoRo`. No binaural (o caminho principal do Apple Music, em AirPods) e no 7.1.4, o centro real somado ao centro fantasma coerente vindo de L/R cria filtro pente (as diferenças de HRTF entre 0° e ±30° dão notches na região de 2 kHz) e muda o nível. Com `C = √2·M` e o lado em L/R, a potência da voz é a mesma do estéreo (`2·M²`), o `LoRo` devolve exatamente o estéreo (`L_st = S + 0,7071·√2·M = M + S`) e não há meio coerente em dois lugares. O pico do canal C sobe até 3 dB, e isso é coberto pelo teto de True Peak da normalização.

*(Escolha do design: manter os **22 canais fixos** mesmo quando algum objeto opcional como `chops` ou `harmonia` estiver silencioso naquela música — nesse caso os 2 canais correspondentes ficam zerados e com 1 único bloco estático. Isso simplifica drasticamente o contrato da rede neural, os testes unitários e a importação consistente em templates do Logic Pro.)*

---

### 5.3 Arquitetura da Rede Neural (`CrossStemSpatialTransformer`)

#### Granularidade temporal e contrato de tensores (`contrato_espacial.py` ↔ `DiretorEspacialCoreML.swift`)
- **Unidade temporal:** **1 batida (semínima)** da `Grade` do remix (`T = totalCompassos * 4`, tipicamente `128` a `512` batidas para faixas de 1 a 4 minutos; suportado de `T = 1` até `T_MAX = 1024` batidas via padding + máscara, ou janelas sobrepostas caso passe de 1024 batidas).
- **Slots (`N = 9`):**
  - Índices `0..2` (**Contexto fixo do Bed — somente leitura**): `[0] bateria_chao`, `[1] baixo_espacial`, `[2] vocal_seco`.
  - Índices `3..8` (**Objetos dinâmicos preditos — 6 pares**): `[3] bateria_aereos`, `[4] harmonia_espacial`, `[5] sintes_espacial`, `[6] chops_espacial`, `[7] vocal_ambiencia`, `[8] fx`.
  - As features saem sempre dos sub-buses espaciais (os `_espacial`, já com as varreduras, pausas e breques), porque é isso que é posicionado e ouvido no Atmos; os buses padrão (`baixo`, `harmonia`, …) não entram.
- **Features de entrada (`entrada_slots: float32[1, 9, T, 24]`):** para cada slot `s` e batida `t` (calculadas deterministicamente via FFT de Hann 2048 sobre a janela da batida em `44.1 kHz` usando `vDSP` no Swift e `torch.fft` equivalente no Python, verificadas em teste cruzado com tolerância `< 1e-4`):
  1. **8 bandas espectrais críticas log-energia** (normalizadas em `[0, 1]` relativo a `-60..0 dBFS`):
     `[0] <80 Hz`, `[1] 80–160 Hz`, `[2] 160–350 Hz`, `[3] 350–800 Hz`, `[4] 800–2000 Hz`, `[5] 2000–4500 Hz`, `[6] 4500–9000 Hz`, `[7] >9000 Hz`.
  2. **Energia e atividade (`3` dims):** RMS normalizado `[0, 1]`, atividade suave `sigmoid((dBFS + 48) / 6)`, pico relativo da batida (crest factor normalizado).
  3. **Caráter acústico (`5` dims):** fluxo espectral (percussividade/transientes), centroide espectral log-normalizado, *spectral flatness* (ruído vs tonal), largura estéreo natural `E_side / (E_mid + E_side + eps)`, correlação L/R mapeada para `[0, 1]`.
  4. **Contexto da seção na batida `t` (`8` dims):** progresso normalizado dentro da seção `[0, 1]`, indicador de mudança de seção na batida `{0, 1}`, e one-hot de 6 papéis musicais (`intro`, `verso`, `build`, `drop`, `breque`, `outro` — mapeados a partir do nome/energia/efeitos da seção no `Plano`).
- **Condicionamento por batida (`condicao: float32[1, T, 4]`):**
  - `[0] abertura ∈ [0, 1]`, `[1] movimento ∈ [0, 1]`, `[2] altura ∈ [0, 1]`, `[3] kit_denso ∈ {0.0 (house/eletrônico), 1.0 (funk/percussivo)}`.
- **Máscara temporal (`mascara: float32[1, T]`):** `1.0` nas batidas válidas, `0.0` no padding.
- **Saída (`saida: float32[1, 6, T, 5]`):** para cada um dos 6 pares dinâmicos (`3..8`) e cada batida `t` *(escolha do design: apenas 5 saídas com gradiente real — o diagnóstico `Near / Mid / Far` em `atmos.json` é derivado deterministicamente da distância euclidiana ao ouvinte + `size`, evitando qualquer canal morto sem supervisão)*:
  - `x_centro ∈ [-0.85, +0.85]` (`0.85 * tanh(...)`) — centro lateral do par
  - `spread_x ∈ [0.05, 1.0]` (`0.05 + 0.95 * sigmoid(...)`) — metade da abertura entre L e R (`x_L = clamp(x_centro - spread_x, -1, 1)`, `x_R = clamp(x_centro + spread_x, -1, 1)`)
  - `y ∈ [-1.0, +1.0]` (`tanh(...)`) — frente (`+1`) ↔ trás (`-1`)
  - `z ∈ [0.0, +1.0]` (`sigmoid(...)`) — chão (`0`) ↔ teto (`+1`)
  - `size ∈ [0.0, +0.65]` (`0.65 * sigmoid(...)`) — tamanho cúbico do objeto ADM (`width == depth == height == size`)

#### Topologia interna do modelo (~85K parâmetros)
- **Projeção inicial:** `Linear(24, 64)` + `Embedding(9, 64)` (identidade do slot) + `FiLM(condicao: 4 → 128)` (escala + deslocamento condicionados por batida).
- **2 Blocos Espácio-Temporais Fatorados (`d_model = 64`):**
  1. **Cross-Stem Attention (sobre os 9 slots em cada batida `t`):** `MultiheadAttention(embed_dim=64, num_heads=4)` + `LayerNorm` + FFN (`64 → 128 → 64`, GELU) residual. Permite que `sintes`, `harmonia` e `chops` observem diretamente a atividade espectral de `vocal_seco` e dos demais objetos naquela batida.
  2. **Convolução Temporal Bidirecional Multiescala (sobre o eixo `T` para cada slot):** `DepthwiseConv1d(k=3, d=1)` → `DepthwiseConv1d(k=3, d=2)` → `DepthwiseConv1d(k=3, d=4)` **em sequência** + projeção pontual `Conv1d(64, 64, 1)` + `LayerNorm` + gating FiLM pela `condicao`, residual. Campo receptivo de **±7 batidas por bloco e ±14 batidas com os 2 blocos (~3,5 compassos antes e depois)**, ideal para antecipar subidas de build-up e expansões no drop, com complexidade linear `O(T)` e compatibilidade total com CoreML / ANE (evitando atenção `O(T²)` longa no eixo temporal). Contagem: cada bloco tem ~39K parâmetros (atenção 16,6K, FFN 16,6K, convoluções e projeção 4,9K, FiLM e normas 1K); com a entrada, o embedding e a cabeça, ~85K no total.
- **Cabeça de saída:** recorta apenas os 6 slots dinâmicos (`[:, 3:9, :, :]`) → `LayerNorm` → `Linear(64, 32)` → `GELU` → `Linear(32, 5)` + ativações limitadas descritas acima.
- **Formato CoreML:** `mlprogram` FP32 com eixo `T` flexível (`ct.RangeDim(1, 1024)`), ou tamanho fixo em blocos com sobreposição de 8 batidas caso necessário para máxima velocidade no ANE *(verificado na fumaça do `exportar.py`)*. Tamanho estimado: **~350 KB** de pesos FP32 (zip ~320 KB).

#### Função de perda diferenciável (Treino em `tools/treino-espacial/`)
Treinada em PyTorch/MPS com AdamW (`lr = 1e-3`, cosine decay, ~10–15 minutos em Apple Silicon) otimizando a soma ponderada de **6 perdas físicas/psicoacústicas** (todas diferenciáveis e calculadas em lote sobre `B` músicas sintéticas/reais):

1. **`L_unmask` (Desmascaramento Espectral-Espacial, peso `2.0`):**
   - Para cada par de fontes `(i, j)` ativas na batida `t` (incluindo os 3 slots do bed com posições fixas conhecidas: `vocal_seco` em `(0, +1.0, 0.0)` (o canal C), `bateria_chao` em `(0, +1.0, 0.0)` e `baixo_espacial` em `(0, +1.0, 0.0)` (o centro fantasma de L/R)):
   - Calcula a sobreposição espectral nas bandas críticas `O_ij(t) = <E_bandas_i(t), E_bandas_j(t)>` (com peso `2.0×` nas bandas vocais `800 Hz – 4.5 kHz` quando um dos pares é `vocal_seco`!).
   - Calcula proximidade espacial gaussiana `K_ij(t) = exp(-||p_i(t) - p_j(t)||² / (2 * σ²))` com `σ = 0.45` (avaliada sobre ambos os lados L/R do par).
   - Penaliza `∑ O_ij(t) · K_ij(t)` — forçando separação real em azimute/elevação **proporcional ao conflito espectral naquele instante**.
2. **`L_balance` (Equilíbrio Lateral do Palco, peso `1.2`):**
   - Penaliza o desvio do centro de massa energético lateral em cada batida: `(∑_s E_s(t) · x_centro_s(t))² / (∑_s E_s(t) + eps)²`, garantindo que se um objeto abre assimetricamente à esquerda, o restante do palco equilibra à direita.
3. **`L_gravity` (Gravidade Acústica por Frequência, peso `1.5`):**
   - Calcula a fração de energia grave `g_low(s, t) = (E_<80 + E_80_160 + 0.5·E_160_350) / (E_total + eps)` e a fração de ar/brilho `g_high(s, t)`.
   - Penaliza `g_low · (z² + 0.5 · (1 - y)²)` (puxando qualquer elemento grave para o chão frontal) e incentiva `g_high` a aproveitar a dimensão vertical proporcional a `condicao.altura`.
4. **`L_arc` (Arco Dramático de Seção & Resposta ao Condicionamento, peso `1.5`):**
   - Define metas suaves de dispersão espacial (`spread_x`, profundidade `1 - y`, altura `z`) moduladas pelo papel da seção (`drop` mais envolvente e amplo; `build` com gradiente positivo `dz/dt > 0` em `fx`/`sintes`; `verso` mais contido abrindo foco para o vocal; `intro`/`breque`/`outro` mais profundos e etéreos) e multiplicadas pelos controles `abertura`, `movimento` e `altura` da `condicao`. Isso garante que mover os sliders/campos `espacial` do plano cause resposta previsível e monotônica na rede!
5. **`L_smooth` (Suavidade Cinética, peso `1.0`):**
   - Penaliza velocidade `||p(t) - p(t-1)||²` e aceleração (*jerk*) `||p(t+1) - 2p(t) + p(t-1)||²` dentro da mesma seção (mascarada para `0` nas fronteiras exatas de mudança de seção, permitindo transições nítidas na entrada do drop), modulada inversamente por `condicao.movimento`.
6. **`L_prior` (Âncora Suave de Engenharia Atmos, peso `0.6`):**
   - Perda Huber suave mantendo cada papel dentro de uma região musicalmente saudável de referência:
     - `bateria_aereos`: arco médio-alto lateral (`spread_x ≈ 0.55..0.85`, `y ≈ 0.2..0.6`, `z ≈ 0.25..0.55`)
     - `harmonia`: envolvente médio (`spread_x ≈ 0.65..0.95`, `y ≈ -0.1..0.4`, `z ≈ 0.2..0.5`)
     - `sintes`: amplo/dinâmico (`spread_x ≈ 0.55..0.95`, `y ≈ -0.3..0.5`, `z ≈ 0.25..0.7`)
     - `chops`: objetos expressivos destacados (`z ≈ 0.35..0.75`, movimento liberado em drops)
     - `vocal_ambiencia`: envelope traseiro/teto (`y ≈ -0.6..0.1`, `z ≈ 0.45..0.85`, `size ≈ 0.4..0.6`)
     - `fx`: teto e transições (`z ≈ 0.5..0.95`, subida forte no build)
   - **Suporte a *fine-tuning* real (`--adm-ref <pasta>`, escolha do design):** `--adm-ref` recebe pastas de render do próprio `RemixStudio` contendo o sidecar `atmos_features.bin` (gravado automaticamente na exportação com o tensor `[9, T, 24]`, `condicao[T, 4]` e grade de timestamps das batidas) pareado com um ADM BWF editado/reexportado pelo usuário no Logic Pro (`*_editado.wav` ou `atmos_adm.wav`). O carregador casa os 12 objetos pelos seus nomes fixos (`"Drums Air L/R"`, `"Harmony L/R"`, etc.), amostra suas trajetórias do `<axml>` nas batidas exatas do sidecar e soma `L_sup = Huber(pred, target_adm)` com peso `3.0` — sem precisar "desmixar" o bed!

#### Guarda Física Pós-Inferência (`GuardaFisicaEspacial.swift`)
Aplicada tanto sobre a saída da rede neural quanto sobre o fallback determinístico antes de gravar o ADM BWF:
- **Clamp estrito ADM:** `X, Y ∈ [-1.0, 1.0]`, `Z ∈ [0.0, 1.0]`, `Size ∈ [0.0, 0.65]`, garantindo conformidade absoluta mesmo contra entradas atípicas.
- **Filtro de suavização cinética:** limita o deslocamento máximo por batida a `Δpos_max = 0.20 + 0.35 * movimento` (exceto em bordas de seção), eliminando qualquer possibilidade de tontura no fone.
- **Zona de proteção vocal:** quando `vocal_seco` estiver ativo na batida (`> -36 dBFS`), garante que nenhum objeto dinâmico ocupe o cone estreito frontal central (`|x| < 0.25 && y > 0.7 && z < 0.25`), empurrando suavemente para fora se necessário.

---

### 5.4 Campo Opcional `espacial` no `Plano` e Fallback Determinístico

#### Schema opcional `espacial` (campo nativo de `Plano` e `SecaoDoPlano`)
- **Na raiz do plano (`plano.espacial`):**
  ```json
  "espacial": {
    "abertura": 0.70,
    "movimento": 0.55,
    "altura": 0.65
  }
  ```
- **Por seção (`secoes[i].espacial` — opcional, sobrescreve apenas as chaves presentes naquela seção):**
  ```json
  "espacial": {
    "abertura": 0.90,
    "movimento": 0.80,
    "altura": 0.85
  }
  ```
- Apenas essas 3 chaves fechadas (`additionalProperties: false`), todas `Double` em `[0.0, 1.0]` (nenhum campo `estilo` extra).
- **Padrões automáticos quando omitidos:**
  - `kit == .funk`: `abertura = 0.55`, `movimento = 0.40`, `altura = 0.50` (mais direto e firme).
  - Demais kits (`house`, `rave`, etc.): `abertura = 0.72`, `movimento = 0.55`, `altura = 0.65` (mais envolvente).
- **Fallback sem `.mlmodelc` (`DiretorEspacialFallback.swift`):** se `espacial-atmos-v1.mlmodelc` não estiver instalado no `GerenciadorDePesos`, o `DiretorEspacial` usa um gerador determinístico baseado nos mesmos *priors* + modulação por energia/seção + `GuardaFisicaEspacial`, emitindo aviso claro (`"Diretor espacial neural não instalado: usando palco Atmos determinístico."`).

---

### 5.5 Exportador ADM BWF (`ExportadorADMBWF.swift`)

1. **Upsampling `44.1 kHz → 48 kHz`:**
   - Cada bus/sub-bus estéreo `44.1 kHz` float32 é convertido para `48.0 kHz` float32 via `AVAudioConverter` (`sampleRateConverterQuality = AVAudioQuality.max.rawValue`, `sampleRateConverterAlgorithm = AVAudioConverterSampleRateConverterAlgorithm_Mastering`), mantendo exatamente o mesmo número de amostras alvo `N_48k = Int(round(Double(N_44k) * 48000.0 / 44100.0))` em todos os 22 canais (alinhamento temporal zero-drift!).
2. **Montagem dos 22 canais e normalização de headroom Atmos (lei exata de fold-down, escolha do design):**
   - Monta o Bed `7.1.2` (canais `1..10`) e os 12 canais de objetos (canais `11..22`) em float32 48 kHz conforme a Seção 5.2.
   - **Medição de Loudness (ITU-R BS.1770-4 em 5.1, LFE excluído):** projeta os 22 canais em um bus de referência **5.1** (`L, R, C, Ls, Rs`, excluindo o canal `4 / LFE`):
     - Bed `L, R, C` entram diretamente em `L, R, C`;
     - Cada um dos 12 objetos dinâmicos é projetado por pan de potência constante variante no tempo a partir da sua trajetória `(x(t), y(t), z(t))`: peso frontal `w_f = sqrt((1 + y)/2)`, traseiro `w_b = sqrt((1 - y)/2)`, esquerdo `w_l = sqrt((1 - x)/2)`, direito `w_r = sqrt((1 + x)/2)`, somando `w_l*w_f` em `L`, `w_r*w_f` em `R`, `w_l*w_b` em `Ls` e `w_r*w_b` em `Rs` (altura `z` preservada em energia unitária na projeção horizontal, compatível com BS.1770-4).
     - Aplica filtro K-weighting 48 kHz e soma de potências BS.1770-4 (`G_L = G_R = G_C = 1.0`, `G_Ls = G_Rs = 1.4125` [+1.5 dB]) para obter `lufs_integrado_51` mirando **`-18.0 LUFS`** (teto padrão Apple Music / Dolby Atmos; boost limitado a `+6.0 dB` se a faixa já for mais baixa).
   - **Teto de True Peak (`<= -1.0 dBTP`):** mede True Peak 4× oversampled em **cada um dos 22 canais individuais** E no fold-down estéreo `LoRo` (`L_st = L_51 + 0.7071*C_51 + 0.7071*Ls_51`, `R_st = R_51 + 0.7071*C_51 + 0.7071*Rs_51`). Reduz `G_atmos` se necessário para garantir que nenhum canal nem o fold-down ultrapasse `-1.0 dBTP`.
   - Aplica o **mesmo** ganho linear `G_atmos` a todos os 22 canais (preservando 100% do balanço relativo sem compressão nem distorção).
   - **Duas passadas:** a primeira faz a conversão, a montagem, o K-weighting, os blocos de 400 ms com gating e os picos 4× em blocos, gravando os 22 canais em float num temporário em disco; como o ganho é linear, o True Peak depois do ganho é o medido vezes `G_atmos`. A segunda lê o temporário em blocos, aplica `G_atmos`, converte para int24 com dither e escreve o `data`. O temporário é apagado ao fim, com erro ou sem.
3. **Geração do XML ADM (`axml`) — Dolby Atmos Master ADM Profile (ITU-R BS.2076):**
   - Raiz: `<ebuCoreMain xmlns="urn:ebu:metadata-schema:ebuCore_2014" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" schema="EBU_CORE_20140201.xsd" xml:lang="en"><coreMetadata><format><audioFormatExtended>`.
   - **`audioProgramme` (`APR_1001`):** `start="00:00:00.00000"`, `end="<duracao>"`, referencia `ACO_1001`.
   - **`audioContent` (`ACO_1001`):** referencia `AO_1001` (Bed `7.1.2`) + `AO_1002..AO_100D` (os 12 objetos mono nomeados: `"Drums Air L"`, `"Drums Air R"`, `"Harmony L"`, …, `"FX R"`).
   - **Bed `7.1.2` (`AO_1001` → `AP_00011001` → `AC_00011001..AC_0001100A`):** IDs customizados `>= 0x1000` (nunca `AP_00010009`), `typeLabel="0001"` `typeDefinition="DirectSpeakers"`, 10 canais com os `audioChannelFormatName` `RoomCentric*` e os `speakerLabel` `RC_*` da Seção 3.3 e coordenadas cartesianas exatas da Seção 5.2 em 1 bloco cobrindo `[00:00:00.00000, duracao]`.
   - **Objetos Dinâmicos (`AO_1002..AO_100D` → `AP_00031001..AP_0003100C` → `AC_00031001..AC_0003100C`):** `typeLabel="0003"` `typeDefinition="Objects"`, `audioBlockFormat` contínuos sem gaps:
     - **Bloco inicial (`rtime="00:00:00.00000"`):** `<cartesian>1</cartesian>`, `<jumpPosition interpolationLength="0.00000">1</jumpPosition>` (salto imediato para a posição inicial).
     - **Blocos subsequentes:** se uma batida difere em `< 0.005` em `(X, Y, Z, Size)` da posição do bloco aberto, ela entra nele (a comparação é com o bloco, não com a batida anterior, para um deslize lento não ficar preso); em cada transição emite `<jumpPosition interpolationLength="<L>">1</jumpPosition>`, com `L` a duração da primeira batida do bloco (que é a do bloco quando ele não foi fundido) e **10 ms** quando o bloco abre uma seção (a entrada do drop nítida, como na guarda e no `L_smooth`). Ver o item 15 da Seção 8.
     - **Uma lista só de blocos:** as fronteiras, a fusão e os `L` saem de uma função só, lida pelo escritor do `axml` e pela projeção 5.1 da medição de loudness, para o LUFS medido ser o do que o renderizador toca.
     - Emite sempre os três elementos de tamanho idênticos `<width>s</width><depth>s</depth><height>s</height>` (`s ∈ [0.0, 0.65]`) e `<diffuse>0</diffuse>` (binário `{0, 1}` conforme perfil Dolby). Sem `<importance>`.
   - **`audioStreamFormat`, `audioTrackFormat`, `audioTrackUID` (`ATU_00000001..ATU_00000016`):** `sampleRate="48000"`, `bitDepth="24"`, referenciando 1:1 cada canal PCM.
4. **Geração do chunk `chna` (EBU Tech 3364):**
   - Header: `uint16 numTracks = 22`, `uint16 numUIDs = 22` (little-endian).
   - 22 registros de **40 bytes** cada: `uint16 trackIndex` (`1..22`), `char[12] trackUID` (`"ATU_00000001"`), `char[14] trackFormatID` (`"AT_00011001_01"`.. / `"AT_00031001_01"`..), `char[11] packFormatID` (`"AP_00011001"` / `"AP_00031001"`..), `uint8 pad = 0`.
5. **Escrita RF64 + BWF em streaming (segunda passada) e atômica:**
   - Grava `RF64` (12 bytes) + `ds64` (36 bytes com tamanhos 64-bit reais) + **`bext`** (BWF Broadcast Audio Extension v1, 602 bytes: `Originator="RemixStudio"`, `OriginationDate/Time`, `TimeReference=0`, `Version=1`) + `fmt ` (16 bytes PCM linear padrão `wFormatTag = 1`, 22 canais, 48.000 Hz, 24-bit, `nBlockAlign = 66`) + `data` (gravado em blocos de 65.536 frames convertidos para int24 little-endian com TPDF dither 1 LSB) + `axml` + `chna` (com padding de 1 byte se tamanho ímpar).
   - Grava em arquivo `.tmp` na pasta do render e renomeia atomicamente para `atmos_adm.wav`.
6. **Relatório diagnóstico `atmos.json` e sidecar `atmos_features.bin`:**
   - `atmos.json`: `taxa = 48000`, `bits = 24`, `canais = 22`, `lufs_integrado_51`, `true_peak_dbtp`, `ganho_global_db`, `modelo` (`"espacial-atmos-v1-<sha12>"` ou `"fallback-deterministico"`), `avisos`, `metricas_espaciais` (`desmascaramento_vocal_medio`, `desequilibrio_lr_medio`, `altura_media_por_objeto`, `distancia_binaural_estimada_por_objeto`, `resumo_por_secao`).
   - `atmos_features.bin`: sidecar compacto (~50–150 KB) com os tensores de entrada + timestamps das batidas, viabilizando *fine-tuning* futuro direto via `--adm-ref` quando o usuário editar `atmos_adm.wav` no Logic Pro.

---

### 5.6 Integração no `RemixStudio` (Pipeline, Pesos, UI e RAG)

- **`ModelosOpcionais.swift` + `AjustesView.swift`:** registra `ModelosOpcionais.diretorEspacial` (`espacial-atmos-v1.mlmodelc.zip`, release `modelos-v3`, tamanho + SHA-256) seguindo exatamente o padrão de `pitchVocal` / `drumSplitter` — nunca baixa sem confirmação do usuário.
- **`Projeto.swift` / `Estudio.swift` / `FilaDeJobs.swift`:** adiciona `exportarAtmos: Bool = false` (decodificado com default `false` para retrocompatibilidade total com projetos antigos).
- **`Pipeline.swift`:** quando `opcoes.exportarAtmos == true`:
  1. Adiciona os 8 sub-buses espaciais (`bateria_chao`, `bateria_aereos`, `baixo_espacial`, `harmonia_espacial`, `sintes_espacial`, `chops_espacial`, `vocal_seco`, `vocal_ambiencia`) + `fx` em `opcoesDeRender.buses`. A gravação de `stems/` passa a filtrar pelos 7 nomes padrão.
  2. Após gravar `remix.wav` (e MIDI/stems se ligados), executa extração de features → `DiretorEspacialCoreML` (ou fallback) → `ExportadorADMBWF`, salvando `atmos_adm.wav`, `atmos.json` e `atmos_features.bin` na pasta do render e registrando-os em `render.arquivos`.
- **`DirecaoView.swift` / `Comandos.swift` / `EstudioStore.swift`:**
  - Toggle `"Exportar Dolby Atmos (ADM BWF)"` ao lado de `"Exportar MIDI"` e `"Exportar stems"` em `DirecaoView.swift`.
  - Ação `exportarAtmos()` em `EstudioStore.swift` e item `"Dolby Atmos (ADM BWF)…"` no menu Exportar em `Comandos.swift` (salvando `atmos_adm.wav` via `NSSavePanel`, com mensagem clara se o render atual não foi gerado com a opção ligada).
- **RAG on-device & Skills:** atualiza o esquema do plano (`obter_schema_plano`) com o bloco opcional nativo `espacial` (raiz e seção) e adiciona uma seção concisa na skill `loudness-e-dinamica` (atualizando o `manifesto.json` de hashes) orientando Claude/Gemini sobre quando ajustar `plano.espacial` / `secoes[].espacial`.

---

## 6. Validação e Critérios de Aceitação

1. **Testes automatizados (`swift test`, 100% offline):**
   - **Isolamento (Propriedade 27 e 28):** render com `exportarAtmos = false` e sem sub-buses espaciais continua bit-a-bit idêntico; `plano.espacial` / `secoes[].espacial` não alteram 1 bit do `remix.wav` nem dos `stems/*.wav` quando `exportarStems` também estiver ligado.
   - **Sub-buses no motor**, numa matriz que cobre house e funk, `F-GRAVE-SAT-MULTIBANDA` e `F-SAT-NEURAL` na bateria, `F-BATERIA-PECAS`, `F-ESTICAR-*`, `F-GROOVE-SIMBOLICO`, `F-VOZ-ESTUDIO`, `F-VOZ-POR-SECAO`, `reverb_no_vocal` e `eco_no_vocal`:
     - (a) os 7 buses padrão, o master e as `metricas-v2` bit a bit iguais com e sem os sub-buses espaciais pedidos;
     - (b) a reconstrução: `bateria_chao + bateria_aereos == bateria` e `vocal_seco + vocal_ambiencia == vocal` dentro de `1e-6` (em planos sem varreduras de filtro, porque os buses padrão não as recebem e os espaciais sim);
     - (c) a qualidade da separação: `bateria_aereos` sem energia abaixo de 120 Hz, `bateria_chao` quase sem a banda do hat no house linear, e `vocal_ambiencia` com correlação de atraso zero perto de zero contra o seco.
     - Mutantes temporários, como no resto do repositório.
   - **Paridade Python ↔ Swift do extrator de features e da rede:** fixture sintética minúscula em `Tests/Referencias/espacial-atmos/` valida extração `vDSP` vs `torch.fft` (`< 1e-4`) e inferência CoreML vs PyTorch (`< 1e-4`).
   - **Validador estrito de Dolby Atmos Master ADM Profile em Swift:** teste lê o `atmos_adm.wav` gerado de volta e verifica estrutura RF64/`ds64`/`bext`/`fmt` (`wFormatTag=1`)/`data`/`axml`/`chna`, 48 kHz / 24-bit / 22 canais, IDs hexadecimais `>= 0x1000` + `RoomCentric*` / `RC_*`, `jumpPosition="1"` + `interpolationLength` válidos, `width == depth == height`, `diffuse ∈ {0, 1}`, 0 gaps temporais, `lufs_integrado_51` em `-18.0 ± 0.5 LU` — ou abaixo disso **só** quando o teto de True Peak ou o boost máximo de `+6 dB` limitarem o ganho, com o motivo em `atmos.json` — e `True Peak <= -1.0 dBTP` em todos os 22 canais e no fold-down estéreo.
   - **Fallback gracioso:** sem pesos instalados, `exportarAtmos = true` gera um `atmos_adm.wav` válido usando o fallback determinístico e registra aviso em `atmos.json`.
2. **Validação real no macOS / Logic Pro:**
   - Treinar `espacial-atmos-v1`, verificar convergência dos 6 termos da loss psicoacústica (comprovando desmascaramento vocal mensurável e equilíbrio L/R superior ao fallback estático), exportar `.mlmodelc.zip`, rodar render completo da música de referência (*Power Trip*), e verificar a importação direta do `atmos_adm.wav` gerado no **Logic Pro** (e leitura pelo `ADMDocument` / `MAFiles`) sem erros de validação!

---

## 7. O que fica a critério do implementador

- Divisão interna de arquivos Swift dentro de `RemixCore/Audio/` ou nova subpasta `RemixCore/Espacial/` (ex.: `CenaEspacialAtmos.swift`, `ExtratorDeFeaturesEspaciais.swift`, `DiretorEspacialCoreML.swift`, `GuardaFisicaEspacial.swift`, `ExportadorADMBWF.swift`).
- Hiperparâmetros finos de otimização no treino (`batch_size`, schedule de `lr`, proporção de músicas sintéticas por estilo e pesos exatos das 6 perdas, desde que o modelo final passe em todas as métricas de aceitação da Seção 6).
- Implementação dos filtros (o passa-alta de fase zero de 250 Hz e 120 Hz da bateria no motor, com o `filtroPassaAltaDeQuartaOrdem` que já existe; o passa-baixa de 100 Hz do LFE em Swift, com `vDSP_biquad`).
- Escolha entre `MLComputeUnits.cpuAndNeuralEngine` vs `.all` no `DiretorEspacialCoreML`, desde que determinístico dentro da tolerância `< 1e-4`.

---

## 8. Correções da revisão técnica (10/12/2026, aprovadas pelo usuário)

O texto acima já traz as correções; esta lista só registra o que mudou e por quê.

1. **Divisões por resíduo, com a parte arriscada acompanhada.** Na voz, acompanha-se `vocal_ambiencia` e o seco é o resíduo (antes era o contrário). O motivo: a `F-VOZ-ESTUDIO` roda sobre a voz molhada (`renderizador.cpp`, depois de `tratarVocal`), e o de-esser, o EQ dinâmico e a compensação de RMS dependem do sinal; aplicados só ao seco, deixavam voz seca na ambiência, que vai para objetos móveis atrás e no teto. Agora a cadeia é ligada (os controles saem da voz inteira) e o que ela não reproduz cai no seco, no bed. Na bateria, acompanha-se `bateria_aereos` (com passa-alta de 120 Hz) e o chão é o resíduo, para nenhum sub e nenhum resíduo não linear subir ao teto.
2. **Bateria sem DrumSep:** o crossover Linkwitz-Riley somado dá um passa-tudo, não a bateria original, e a reconstrução falharia. Agora o passa-alta é o Butterworth de fase zero que o motor já tem, e o complemento é por subtração.
3. **Ganho seco do reverb da voz:** é `dry_level × 2` (o `dryScaleFactor` do `juce::Reverb`), lido de `ganho_seco()`; o texto anterior usava `0,95`/`0,70` sem o fator 2.
4. **Cópias espaciais por um parâmetro próprio de `aplicarEfeitosDeSecao`**, porque a cauda do breque sai de `musicas.back()`.
5. **Voz no bed:** `C = √2·M` e o lado em L/R, no lugar de `C = 0,7071·M` com `0,5·M` em L/R, para não somar o centro real a um centro fantasma coerente (filtro pente no binaural). O `LoRo` continua exato.
6. **Memória do exportador:** duas passadas em blocos, com os 22 canais em float num temporário em disco.
7. **Timecodes do ADM:** fronteiras em amostras inteiras, convertidas uma vez cada, para não abrir lacunas de 10 µs.
8. **IDs ADM em hexadecimal** (`AO_1002..AO_100D`, `ATU_00000001..ATU_00000016`), por uma única função de formatação.
9. **Rótulos do bed conferidos nos binários do Logic Pro:** `audioChannelFormatName` `RoomCentric*` e `speakerLabel` `RC_*`; os canais de cima do 7.1.2 são `RoomCentricLeftTopSurround`/`RC_Lts` e `RoomCentricRightTopSurround`/`RC_Rts`. Sem `importance` (o `MAFiles` o lê, mas o padrão basta e evita descarte de objetos).
10. **Tamanho da rede:** a topologia descrita tem ~85K parâmetros (~350 KB), não ~220K; o campo receptivo é de ±14 batidas com os 2 blocos.
11. **Critério de LUFS:** `-18 ± 0,5 LU`, abaixo disso só quando o True Peak ou o boost máximo limitarem, com o motivo no `atmos.json`.
12. **Features da rede** sempre dos sub-buses `_espacial`.
13. **LFE:** passa-baixa de 100 Hz nos dois lugares do texto (antes 100 e 120 Hz).
14. **`Pipeline`:** a gravação de `stems/` filtra pelos 7 buses padrão.
15. **`interpolationLength` (decidido na implementação da 48.3, 10/12/2026):** com `jumpPosition=1`, o objeto anda da posição do bloco anterior até a do bloco durante `interpolationLength`. Igual à duração do bloco, um bloco fundido de várias batidas viraria um deslize lento por todas elas, e a fusão mudaria o movimento. Agora `L` é a duração da primeira batida do bloco (a do bloco quando não há fusão, como antes) e 10 ms nos blocos que abrem uma seção. O validador confere `0 ≤ L ≤ duração` em unidades inteiras de 10 µs.
16. **Silêncio limpo:** o dither TPDF não é aplicado a amostras exatamente zero, para os canais 5–10 do bed e os objetos de um bus ausente saírem zerados de fato; o validador confere.
17. **Biquads escalares (48.3, 10/12/2026):** o filtro K da medição e o passa-baixa de 100 Hz do LFE são uma conta escalar em forma direta II transposta (a do `scipy.signal.lfilter`), e não o `vDSP_biquad` da Seção 7: o `vDSP_biquadD` muda o último bit conforme o tamanho do bloco, e o master tem de sair igual, byte a byte, com qualquer bloco. A soma das energias dos blocos de 400 ms também é em ordem, amostra a amostra. Não voltar ao `vDSP` sem um teste de igualdade bit a bit entre tamanhos de bloco.
18. **O contrato exato das features, da guarda, das métricas e do sidecar (48.4, 10/12/2026):** o Apêndice A. O treino (48.5) e a paridade seguem o apêndice, não o resumo da Seção 5.3.
19. **A última batida acaba no fim da grade (48.5, 10/12/2026):** a `CenaEspacialAtmos` leva o fim da última batida (`fimDaUltimaBatidaS`, o `a_T` da grade), e a interpolação da última batida é a duração dela, não até o fim do arquivo: antes, a cauda depois da grade alongava a interpolação, e o objeto só chegava à posição da última batida no fim do áudio. Achado ao ler de volta, em Python (`adm_ref.py --conferir`), o master do palco determinístico.
20. **O treino (48.5, 10/12/2026):** a atenção entre os slots é escrita com `matmul` e `softmax` (a mesma conta do `nn.MultiheadAttention` de 4 cabeças), para o CoreML aceitar o eixo T flexível; a máscara zera o padding antes de cada convolução, e a saída das batidas válidas é a da sequência sem padding. São 82.885 parâmetros (uns 390 KB compilado). As definições exatas das perdas (o que a Seção 5.3 deixa em aberto em `L_gravity` e `L_arc`) estão no `tools/treino-espacial/README.md`; `L_unmask` e `L_balance` usam as fórmulas das métricas do Apêndice A.6. O peso do `L_balance` é 30, não 1,2 (Seção 7): com 1,2, a razão ao quadrado (na casa de 1e-3) não dava gradiente, e o modelo saía com o triplo do desequilíbrio do fallback; com 30, um ensaio de 4 minutos deu 0,0087 contra 0,0122 do fallback, com o desmascaramento vocal em 0,9673 contra 0,9645. O `espacial-atmos-v1` publicado em `modelos-v3` (60 min, 2.048 músicas) deu 0,0054 contra 0,0123 e 0,9776 contra 0,9649, em 128 músicas de validação.

---

## Apêndice A. Contrato exato (48.4)

Tudo em `Double`; os tensores são guardados em `float32`. `clamp(v, a, b) = min(max(v, a), b)`. `log10` e `ln` só recebem valores positivos por causa dos pisos indicados.

### A.1 As batidas

- `T = totalCompassos · 4`. O início da batida `t` (`0 ≤ t ≤ T`, com `t = T` o fim do último compasso) em amostras de 44,1 kHz é o da `Grade::amostra` do motor: `a_t = nearbyint((t / 4) · 240 / bpm · 44100)`, meio para par, nessa ordem de operações. O compasso 0 é a amostra 0 do `remix.wav`.
- A janela da batida `t` é `[a_t, a_{t+1})`, com `M_t = a_{t+1} − a_t` amostras. As amostras depois do fim do áudio valem zero (uma batida inteira depois do fim dá as features do silêncio).
- A lista `a_0 … a_T` é entrada do extrator e vai para o sidecar; nada abaixo recalcula as batidas a partir do `bpm`. A cena usa `inicioDasBatidasS[t] = a_t / 44100`.

### A.2 Os slots

`[0] bateria_chao, [1] baixo_espacial, [2] vocal_seco, [3] bateria_aereos, [4] harmonia_espacial, [5] sintes_espacial, [6] chops_espacial, [7] vocal_ambiencia, [8] fx`. Um bus ausente é silêncio; um bus mais curto é completado com zeros. Para cada slot: `L`, `R`, o meio `m = (L + R) / 2` e o lado `d = (L − R) / 2`.

### A.3 As 24 features da batida `t` no slot `s`

**Espectro (sobre `m`).** Quadros de 2048 amostras com salto de 1024 dentro da janela: `K = 1 + floor((M_t − 2048) / 1024)` quando `M_t ≥ 2048`, e `K = 1` quando não; o quadro `j` começa em `a_t + 1024·j`, e as amostras dele fora da janela (`≥ a_{t+1}`) valem zero. A janela de Hann periódica sai da fórmula, nunca de uma biblioteca: `w[i] = 0,5 − 0,5·cos(2π·i / 2048)`, `i = 0 … 2047`, com `S_w = Σ w[i]² = 768`. `X_j[k] = Σ_i w[i]·m[a_t + 1024j + i]·e^{−2πi·ik/2048}`, `k = 0 … 1024`; `P_j[k] = |X_j[k]|²`, `A_j[k] = |X_j[k]|` e `P̄[k] = (1/K)·Σ_j P_j[k]`. A frequência do bin é `f_k = k · 44100 / 2048`; `c_k = 1` em `k = 0` e `k = 1024`, e `2` nos outros.

- `[0…7]` as bandas: `[0, 80)`, `[80, 160)`, `[160, 350)`, `[350, 800)`, `[800, 2000)`, `[2000, 4500)`, `[4500, 9000)`, `[9000, ∞)` Hz, pelo `f_k` de cada bin (o DC na primeira, o de Nyquist na última). `ms_b = Σ_{k ∈ b} c_k·P̄[k] / (2048 · S_w)`, `dB_b = 10·log10(ms_b + 1e-12)` e a feature `clamp((dB_b + 60) / 60, 0, 1)`.

**Energia (no tempo, sobre `L` e `R` da janela).** `ms = Σ_n (L[n]² + R[n]²) / (2·M_t)`, `dB = 10·log10(ms + 1e-12)` (a referência é a média quadrática 1: um seno de amplitude 1 dá −3,01 dB), `pico = max_n max(|L[n]|, |R[n]|)`.

- `[8]` `clamp((dB + 60) / 60, 0, 1)`.
- `[9]` `1 / (1 + exp(−(dB + 48) / 6))`.
- `[10]` `clamp((20·log10(pico + 1e-6) − dB) / 30, 0, 1)` (o silêncio dá 0).

**Caráter.** `ms_tot = Σ_{k=0}^{1024} c_k·P̄[k] / (2048 · S_w)`; o espectro é mudo quando `ms_tot < 1e-12`.

- `[11]` o fluxo: 0 com `K = 1` (o primeiro quadro de cada batida não tem anterior, e a batida 0 não olha para trás); senão `(1/(K−1))·Σ_{j=1}^{K−1} Σ_k max(0, A_j[k] − A_{j−1}[k]) / (Σ_k A_j[k] + 1e-9)`.
- `[12]` o centroide: 0 no espectro mudo; senão `c = Σ_k f_k·P̄[k] / Σ_k P̄[k]` e `clamp(ln(max(c, 20) / 20) / ln(1000), 0, 1)`.
- `[13]` a planura: 0 no espectro mudo; senão, sobre `k = 1 … 1023`, `exp(média(ln(P̄[k] + 1e-20))) / (média(P̄[k]) + 1e-20)`, limitada a `[0, 1]`.
- `[14]` a largura: `Σd² / (Σm² + Σd² + 1e-12)` (silêncio 0, `L == R` 0, só um lado 0,5, polaridade invertida 1).
- `[15]` a correlação: `ρ = ΣLR / sqrt(ΣL²·ΣR²)`, com `ρ = 0` quando `ΣL²·ΣR² < 1e-24`, e a feature `(ρ + 1) / 2` (silêncio e só um lado 0,5; `L == R` 1).

**Seção.** A seção `i` cobre as batidas `[4·B_i, 4·(B_i + compassos_i))`, com `B_i` a soma dos compassos das anteriores; `u = t − 4·B_i` e `n_i = 4·compassos_i`.

- `[16]` o progresso: `u / max(1, n_i − 1)`.
- `[17]` a abertura de seção: 1 quando `u = 0` (também na primeira seção), senão 0. É o `abreSecao` da cena.
- `[18…23]` o one-hot do papel, na ordem `intro, verso, build, drop, breque, outro`. O papel sai do `PapelDaSecao` do lint: `intro → intro`; `build` e `virada → build`; `drop → drop`; `breakdown` e `breque → breque`; `outro → outro`; `outra → build` quando a seção tem `riser`, `filtro_abrindo` ou `rolo_de_caixa` nos efeitos, senão `verso`.

**Layout.** `entrada_slots[0, s, t, f]` na posição `(s·T + t)·24 + f`; `condicao[0, t, :] = [abertura, movimento, altura, kit_denso]` da seção da batida (`Plano.espacialResolvido(secao:)`; `kit_denso` 1 no funk e 0 no house); `mascara[0, t] = 1`.

### A.4 A saída do diretor e os objetos

`saida[0, p, t, :] = [x_centro, spread_x, y, z, size]` para os pares `p = 0 … 5` (os slots 3 … 8). O objeto L do par fica em `(clamp(x_centro − spread_x, −1, 1), y, z, size)` e o R em `(clamp(x_centro + spread_x, −1, 1), y, z, size)`.

### A.5 A guarda (`GuardaFisicaEspacial`), por objeto, batida a batida

1. Clamp: `x, y ∈ [−1, 1]`, `z ∈ [0, 1]`, `size ∈ [0, 0,65]`.
2. Passo máximo, exceto nas batidas que abrem seção (e na batida 0): `Δ = 0,20 + 0,35·movimento(t)`; o deslocamento em `(x, y, z)` desde a posição já guardada da batida anterior é encurtado para a norma euclidiana `Δ`, e o `size` anda no máximo `Δ`.
3. Zona vocal, quando o `vocal_seco` está ativo na batida (o `dB` de A.3 acima de −36): a zona é o cone frontal `|x| < 0,25`, `y > 0,7`, `z < 0,25`, guardado com margem de 0,01 (`|x| < 0,26`, `y > 0,69`, `z < 0,26`), maior que o limiar de fusão dos blocos (0,005), para o bloco tocado nunca cair dentro dela. Um ponto dentro da zona com margem sai pelo eixo mais curto (`x` para `±0,26`, com o sinal dele e `+` no zero; `y` para `0,69`; `z` para `0,26`). Depois, se o segmento da batida anterior até a atual (o que o renderizador toca durante a interpolação) cruza a zona com margem, as duas pontas sobem para `z ≥ 0,26`; subir `z` nunca faz outro segmento entrar na zona.
4. A zona vence o passo máximo: um empurrão pode passar de `Δ`, e a guarda conta os empurrões.

### A.6 As métricas espaciais (`atmos.json`, as mesmas fórmulas das perdas)

- `E_s(t)` é a feature `[8]` do slot; `e_{s,b}(t)` são as features `[0…7]`.
- A posição de um slot do bed é `(0, 1, 0)`; a de um par são as dos seus dois objetos.
- `O_ij(t) = Σ_b w_b·e_{i,b}(t)·e_{j,b}(t)`, com `w_b = 2` nas bandas `[4]` e `[5]` quando um dos dois é o `vocal_seco`, e 1 nos outros casos.
- `K_ij(t)` é a média de `exp(−‖p − q‖² / (2·0,45²))` sobre os lados `p` de `i` e `q` de `j`.
- `desmascaramento_vocal_medio`: a média, nas batidas com a voz ativa (A.5), de `Σ_j O_{2j}·(1 − K_{2j}) / (Σ_j O_{2j} + 1e-9)`, com `j` sobre os 6 pares. É `null` sem voz ativa.
- `desequilibrio_lr_medio`: a média sobre as batidas de `|Σ_s E_s·x_s| / (Σ_s E_s + 1e-9)`, sobre os 9 slots, com `x_s` o centro guardado do par (a média dos `x` dos seus dois objetos, depois da guarda) e 0 no bed.
- `altura_media_por_objeto`: a média de `z` de cada objeto sobre as batidas.
- `distancia_binaural_estimada_por_objeto`:
  - `distancia` é a média de `‖(x, y, z)‖`, com o ouvinte em `(0, 0, 0)`.
  - A `classe` sai de `d = distancia − size_médio / 2`: `near` quando `d < 0,5`, `mid` quando `d < 1,0`, e `far` nos outros casos.
- `resumo_por_secao`: para cada seção, o nome, o papel, as batidas, o espacial resolvido, as médias de `spread_x` (metade da distância entre os `x` dos dois objetos), `y` e `z` dos pares e o desmascaramento vocal da seção.

### A.7 O `atmos.json`

- `taxa`, `bits`, `canais`, `quadros`, `batidas`.
- `lufs_integrado_51`, `true_peak_dbtp` e `ganho_global_db`.
- `limitado_por`: `null`, `"true_peak"`, `"boost_maximo"` ou `"silencio"`. É o motivo exigido pelas Seções 6 e 8, item 11.
- `objetos_mudos`.
- `modelo`: `"espacial-atmos-v1-<sha12>"` ou `"fallback-deterministico"`.
- `avisos`: no fallback, `"Diretor espacial neural não instalado: usando palco Atmos determinístico."`.
- `guarda`: os empurrões da zona vocal e os passos encurtados.
- `metricas_espaciais`.

### A.8 O `atmos_features.bin`

O formato é little-endian, na ordem abaixo. São cerca de `0,9·T` KB (o resumo da Seção 5.5 subestimava).

| Campo | Tipo |
| --- | --- |
| a marca `"RSAF"` | 4 bytes |
| a versão, 1 | `u32` |
| `T` | `u32` |
| `N = 9` | `u32` |
| `F = 24` | `u32` |
| `C = 4` | `u32` |
| a taxa, 44100 | `u32` |
| as fronteiras `a_0 … a_T` | `i64[T+1]` |
| os mesmos instantes em segundos | `f64[T+1]` |
| `entrada_slots` | `f32[9·T·24]` |
| `condicao` | `f32[T·4]` |
| `mascara` | `f32[T]` |
