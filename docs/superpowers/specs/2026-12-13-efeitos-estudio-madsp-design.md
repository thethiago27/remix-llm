# Efeitos de Estúdio no `RemixMotor` e Saturação Neural Stateful v2 (Inspirados no REA do `MADSP` / `MAMachineLearning`)

Data: 13/12/2026. Estado: aprovado pelo usuário em 13/12/2026 — em implementação (Fase 1).
Referências anteriores:
- `docs/superpowers/specs/2026-12-09-evolucoes-arquiteturais-design.md` (`F-SAT-NEURAL` v1 / `modelos-v1`)
- `docs/superpowers/specs/2026-12-10-audio-ml-studio-v2-design.md` (`F-MASTER-ESTUDIO` v2 / `F-VOZ-MICRO-QUANT` / `F-BATERIA-PECAS` / `modelos-v2`)
- `docs/superpowers/specs/2026-12-10-dolby-atmos-espacial-neural-design.md` (`modelos-v3` / sub-buses espaciais da tarefa 48.1)

---

## 1. Intenção, contexto e princípio de promovibilidade

A engenharia reversa estática (`arm64`) dos efeitos de estúdio do Logic Pro (`MADSP.framework`, `MADSPCore.framework` e `MAMachineLearning.framework`) confrontada com o código atual do `RemixMotor` revelou **três gargalos audíveis diretos** onde nosso motor ainda opera com implementações básicas:

1. **Reverb (`efeitos/reverb.cpp`):** hoje é um **Freeverb** (porta do `juce::Reverb`) com 8 filtros comb fixos sem modulação, amortecimento simples de 1 polo, sem *early reflections* e sem *Mono Maker* no canal Side — produzindo cauda metálica (*ringing*) e dispersão de graves em vocais, chops, breques e sintetizadores.
2. **Compressor (`efeitos/compressor.cpp`):** hoje é um compressor *hard-knee* genérico (porta do `juce::dsp::Compressor`), sem *stereo link* entre canais L/R, sem joelho contínuo e sem circuitos modelados por função musical — usado em vocal, bateria (funk), chops e nas 3 bandas do `F-MASTER-ESTUDIO` / `master.cpp`.
3. **Saturação Neural (`efeitos/saturacao_bnns.cpp`, `render/flags/sat_neural.cpp` e `tools/treino-bnns/`):** hoje o `F-SAT-NEURAL` v1 roda via *overlap-save* com campo receptivo travado em **512 amostras (11,6 ms)** e ativação `tanh`, sem proteção de sub-grave (*Bypass Below*) nem filtro DC de 5 Hz — tanto que `tools/treino-bnns/cadeias.py` precisou encurtar o *sag* e a cola analógica para poucos ms só para caber nos 11,6 ms.

*(Time-stretch com RubberBand R3 e detecção de grade com Beat This! + Smart Tempo já entregam qualidade de estúdio e ficam fora deste escopo.)*

### Princípio de promovibilidade (decisão do usuário em 13/12/2026)

> As flags existem para isolar testes A/B e validar o ganho real de qualidade; em breve o projeto passará por uma poda de flags, mantendo permanente no motor padrão apenas o que comprovar ganho audível real.

Por isso, esta spec impõe uma **separação rígida em duas camadas**:
- **Primitivas DSP/ML puras** (`efeitos/reverb_fdn.*`, `efeitos/compressor_estudio.*`, `efeitos/saturacao_bnns.*`): autocontidas, zero dependência de `render/flags/`, prontas para serem promovidas a padrão do motor apenas removendo o `if` nos call-sites.
- **Adaptadores finos de flag** (`render/flags/reverb_estudio.*`, `render/flags/comp_estudio.*`, `render/flags/sat_neural.*`): responsáveis apenas por parsing opcional do JSON do plano, registro no catálogo e roteamento condicional enquanto a flag existir.

### Propriedade intelectual e licenciamento

Todo o código (C++20, Swift, Python) e todos os pesos (`sat-bnns-v2`) são 100% originais sob licença **MIT**, usando exclusivamente APIs públicas do macOS (`Accelerate` / `BNNSGraph`, `CoreML`) e bibliotecas abertas (`PyTorch`, `coremltools`, `scipy`). Nenhuma tabela, código, `.mlmodelc` ou asset proprietário é copiado.

---

## 2. Objetivos, não objetivos e antiobjetivos

### Objetivos

A entrega é dividida em **2 fases sequenciais**:

- **Fase 1 — DSP de Estúdio em C++20 + Infraestrutura Dual-Mode BNNS (ABI 7 intacta):**
  1. **`F-REVERB-ESTUDIO`** (`efeitos::ReverbFDN` + `render/flags/reverb_estudio.*`): tanque **FDN de 8 caminhos modulados** (matriz ortogonal Hadamard, **PolyLFO** de 8 fases, **Early Reflections** de 12 taps estéreo, **Damping EQ multibanda** de 2 bandas dentro do loop de feedback, **Pre-Delay** e **Mono Maker** no Side da cauda), substituindo o Freeverb em `vocal`, `chops`, `sintes` e `breque_com_cauda`. Aceita campo opcional `plano.reverb` na raiz do plano (Formato 2).
  2. **`F-COMP-ESTUDIO`** (`efeitos::CompressorEstudio` + `render/flags/comp_estudio.*`): compressor multi-circuito com **Stereo Link** (`max` / `rmsSum`) e **3 circuitos modelados** — **Opto (LA-2A)** com release não-linear de 2 estágios na voz, **VCA OverEasy** com curva de ganho em **spline cúbica de Hermite (`C¹`)** na bateria e no master (incluindo as 3 bandas de `F-MASTER-ESTUDIO`), e **FET (1176)** rápido com distorção polinomial `Soft` opcional em chops. Substitui exclusivamente os call-sites reais de `efeitos::Compressor` (sem introduzir compressor novo no bus `baixo`). Sem campos obrigatórios novos no plano.
  3. **`F-SAT-NEURAL` v2 — Camada C++ (retrocompatível com `sat-bnns-v1`):**
     - Adiciona **`Bypass Below` opt-in** (crossover Linkwitz-Riley 4ª ordem preservando o sub-bass limpo e em fase, padrão `0` / desligado igual ao ChromaGlow do Logic Pro, configurável via `plano.saturacao.bypass_below_hz` em `30..250 Hz`) + **DC Blocker de 5 Hz** (ativo automaticamente em modelos v2 e sempre que `bypass_below_hz > 0`) em `sat_neural.cpp`.
     - Evolui `efeitos::SaturacaoBNNS` para **autodetecção dual-mode**: continua executando modelos **v1** (3 argumentos, *overlap-save* de 512 amostras) e passa a executar modelos **v2** (**stateful streaming** com tensores explícitos `estado_in_0..B-1` → `estado_out_0..B-1` e troca de ponteiros ping-pong sem cópia).
  4. **Sincronização Swift (`RemixCore`), RAG, Skills e métricas objetivas de ganho:** catálogo de flags (25 → 27), validação de `plano.reverb` e `plano.saturacao.bypass_below_hz`, schemas de ferramentas (`Locais.swift`), skills atualizadas com `manifesto.json` e suíte de testes unitários + isolamento + combinação + provas numéricas de qualidade.

- **Fase 2 — WaveNet Stateful Gated-Softsign (`sat-bnns-v2`) em `tools/treino-bnns/` + Publicação:**
  1. Nova arquitetura `WaveNetStateful` em `tools/treino-bnns/modelo.py`: **13 blocos causais**, `kernel = 13`, `canais = 8` (16 no gate/skip), ativação **Gated-Softsign** (`x / (1 + |x|) * sigmoid(g)`), **dilatações híbridas em 2 estágios** (base 2: `1..32` + base 3: `1..729`) → campo receptivo de **13.873 amostras (~314,6 ms @ 44,1 kHz)** com ~45k pesos FP32 por perfil.
  2. Cadeias analógicas de referência em `tools/treino-bnns/cadeias.py` v2 (sobreamostragem 8×) explorando a memória de 314 ms: `calor` (transformador + triodo assimétrico + *power-supply sag* real 15/180 ms + DC blocker 5 Hz), `fita` (histerese magnética + compressão de agudos + *head bump* 85 Hz + leve *Silk*) e `clube` (compressor de bus VCA real ataque 20 ms / release 150 ms + saturação paralela 3 bandas).
  3. Exportação stateful (`exportar.py`) validada amostra-a-amostra por `verificar_bnns.cpp` contra o PyTorch em passada completa (`erro_max < 1e-4`), empacotada em `sat-bnns-v2.mlmodelc.zip`, publicada no GitHub Releases e plugada em `ModelosOpcionais.swift` com fallback automático para `sat-bnns-v1` instalado localmente.

### Não objetivos

- **Não** alterar o render sem flags nem a `Analise` v1 (Propriedade 27 preservada bit a bit).
- **Não** alterar a ABI C (`rm_versao_abi()` continua **7**; `include/remix_motor.h` inalterado).
- **Não** substituir o RubberBand R3 (`time_stretch.cpp`) nem o Beat This! (`AnalisadorDeGradeCoreML`).
- **Não** incluir convolução FFT de IRs externos (Space Designer) nesta entrega — os remixes não carregam biblioteca externa de `.SDIR`, e o FDN modulado resolve 100% do reverb algorítmico sem peso extra em disco.
- **Não** incluir os 3 perfis extras de Master *Silk* (`thermionic_silk`, `api_silk`, `gml_silk`) nesta versão — `sat-bnns-v2` mantém os 3 perfis (`calor`, `fita`, `clube`) para manter o treino enxuto e o contrato de `plano.saturacao.perfil` limpo.
- **Não** tocar no subsistema de A/B cego (`VersoesAB.swift` etc.) nem redesenhar telas do app macOS.

### Antiobjetivos (falha mesmo que tecnicamente funcione)

- Qualquer flag desligada alterar **1 único bit** do render sem flags ou quebrar qualquer teste existente (incluindo `SaturacaoNeuralTests` com modelos sintéticos v1).
- `F-REVERB-ESTUDIO` violar o contrato de cauda vocal do Dolby Atmos (`tarefa 48.1`) ou do `F-FX-SEM-SUB`: o caminho seco do `ReverbFDN` **não pode** ter latência nem filtro; `saida - ganho_seco * seco` precisa reproduzir exatamente o sinal wet.
- `F-REVERB-ESTUDIO` ou `F-COMP-ESTUDIO` vazar alteração para buses fora de `flag.buses` (falha na Propriedade 28 / `IsolamentoDasFlagsTests`) ou causar instabilidade numérica (`NaN`/`Inf`/feedback divergente > 1) para qualquer combinação de parâmetros válidos.
- `F-COMP-ESTUDIO` gerar deslocamento de imagem estéreo (desbalanceamento L/R) ou degrau audível na transição do joelho.
- `SaturacaoBNNS` v2 apresentar clique ou divergência > `1e-4` nas fronteiras de bloco de 2048 amostras em comparação ao PyTorch rodando no sinal inteiro, ou quebrar quando apenas `sat-bnns-v1` estiver instalado.
- Qualquer modelo novo ser baixado sem confirmação explícita do usuário nos Ajustes.

---

## 3. Abordagens consideradas

Antes de fechar esta spec, três arquiteturas foram avaliadas junto ao usuário (que escolheu a **Abordagem 1** em 13/12/2026):

| Abordagem | Resumo | Trade-offs | Decisão |
|---|---|---|---|
| **1 — 2 flags novas (`F-REVERB-ESTUDIO`, `F-COMP-ESTUDIO`) + upgrade retrocompatível da `F-SAT-NEURAL`** | Primitivas DSP puras atrás de 2 flags independentes (25 → 27 flags) + `Bypass Below`, DC blocker 5 Hz e `SaturacaoBNNS` dual-mode v1/v2 + `sat-bnns-v2` stateful nos 3 perfis. | Preserva Propriedade 27 e A/B limpo por efeito; facilita podar ou promover individualmente cada frente depois; adiciona 2 flags ao catálogo/validação. | **Escolhida** — melhor equilíbrio entre rigor de validação, modularidade e futura remoção de flags. |
| **2 — Embutir tudo nas flags existentes (`F-VOZ-ESTUDIO`, `F-MASTER-ESTUDIO`, `F-SAT-NEURAL`)** | Zero flags novas; acopla Reverb FDN e Compressor multi-circuito às flags existentes. | Menos boilerplate de catálogo, porém acopla reverb de chops/breques/sintes ao master e impede validar Reverb e Compressor isoladamente no A/B. | Descartada. |
| **3 — 1 flag guarda-chuva (`F-DSP-ESTUDIO`) + 6 modelos no `sat-bnns-v2` (3 bus + 3 Master *Silk*)** | Uma flag para todo DSP novo e 6 modelos neurais no treino. | Dobra tempo de treino/validação PyTorch e mistura Reverb + Compressor no mesmo toggle. | Descartada (perfis *Silk* ficam como extensão futura se `sat-bnns-v2` provar valor). |

---

## 4. Restrições e invariantes do projeto

1. **Catálogo de Flags e Formato 2 (D22 / D23):**
   - `F-REVERB-ESTUDIO` e `F-COMP-ESTUDIO` nascem como `EstadoDaFlag::experimental` em `Sources/RemixMotor/render/flags/catalogo.cpp`, no final da lista de registro (ordem determinística preservada para as 25 flags anteriores).
   - Ambos participam automaticamente de `IsolamentoDasFlagsTests` (Propriedade 28) e `CombinacaoDeFlagsTests`.
   - `plano.reverb` (nível raiz, `F-REVERB-ESTUDIO`) e `plano.saturacao.bypass_below_hz` (chave opcional de `plano.saturacao`, `F-SAT-NEURAL`) são validados sintaticamente mesmo com a flag desligada, e ignorados com aviso quando a flag estiver desligada (`avisosDosCamposDoFormato2`).
2. **ABI 7 mantida intacta:**
   - Nenhuma alteração em `include/remix_motor.h` nem em `rm_versao_abi()`.
3. **Orçamento de memória (`conferirMemoria` em `renderizador.cpp`):**
   - Atualizar o cálculo de buses vivos adicionais em `renderizador.cpp` quando `F-REVERB-ESTUDIO` ou `F-COMP-ESTUDIO` estiverem ativas, mantendo compatibilidade com o teto de memória do motor.
4. **Determinismo completo:**
   - `ReverbFDN`: fases iniciais do PolyLFO determinísticas (`2π * k / 8`, sem aleatoriedade em runtime), buffer circular zerado no `preparar()`/`resetar()`.
   - `CompressorEstudio`: 100% determinístico em float/double.
   - `SaturacaoBNNS`: mantém `BNNSGraphCompileOptionsSetTargetSingleThread(opcoes, true)` tanto no modo v1 quanto no modo v2.
5. **Compatibilidade de testes offline:**
   - `tools/conversao-coreml/modelos_sinteticos.py` (ou gerador sintético equivalente em `Tests/Referencias/`) ganha um micro-modelo sintético **v2 stateful** (< 20 KB) para testar o modo v2 do `SaturacaoBNNS` em `swift test` sem depender de download da internet.

---

## 5. Design técnico detalhado

```mermaid
flowchart TD
    subgraph P["Plano Formato 2 (opcional)"]
        PR["plano.reverb (sala, pre_delay_ms, mono_maker_hz)"]
        PS["plano.saturacao (..., bypass_below_hz)"]
    end

    subgraph F1["Frente 1: F-REVERB-ESTUDIO (efeitos::ReverbFDN)"]
        R_IN["Audio In (Mono/Stereo)"] --> R_DRY["Dry Path (0 latencia, ganho_seco constante)"]
        R_IN --> R_PRE["Pre-Delay (0..120 ms)"]
        R_PRE --> R_ER["Early Reflections (12 taps estereo)"]
        R_PRE --> R_FDN["FDN 8 Caminhos (Primos + PolyLFO + Hadamard 8x8)"]
        R_FDN --> R_DAMP["Damping EQ interno (Low Shelf + High Shelf por caminho)"]
        R_DAMP --> R_FDN
        R_ER --> R_WET["Soma Early + Late -> Width M/S -> Mono Maker Side HPF"]
        R_FDN --> R_WET
        R_DRY --> R_OUT["Out = dry + wet"]
        R_WET --> R_OUT
    end

    subgraph F2["Frente 2: F-COMP-ESTUDIO (efeitos::CompressorEstudio)"]
        C_IN["Audio In"] --> C_LINK["Detector Stereo-Link (Max / RMS Sum)"]
        C_LINK --> C_CIRC["Circuito: Opto LA-2A (2-stage) | VCA Hermite OverEasy | FET 1176"]
        C_CIRC --> C_DIST["Ganho + Distorcao Polinomial Soft (opcional)"]
    end

    subgraph F3["Frente 3: F-SAT-NEURAL v2 (efeitos::SaturacaoBNNS)"]
        S_IN["Bus (bateria / baixo / master)"] --> S_XO["Crossover LR4 Bypass Below (opt-in: 0 padrao, 30..250 Hz)"]
        S_XO -->|"<= Fc (Sub protegido)"| S_SUM["Soma + Compensacao RMS final"]
        S_XO -->|"> Fc (ou full-band se Fc=0)"| S_NORM["Norm -18 dBFS -> BNNS Dual-Mode (v1 OS / v2 Stateful)"]
        S_NORM --> S_DC["DC Blocker 5 Hz (v2 ou Fc>0) + Compensacao RMS"]
        S_DC --> S_SUM
    end

    PR -.-> F1
    PS -.-> F3
```

---

### 5.1 Frente 1 — `efeitos::ReverbFDN` e Flag `F-REVERB-ESTUDIO`

#### Primitiva pura: `macos/RemixStudio/Sources/RemixMotor/efeitos/reverb_fdn.hpp` e `.cpp`

Herda de `efeitos::Efeito` (implementando `preparar`, `processar`, `resetar`) e expõe `float ganho_seco() const noexcept`.

**Estruturas públicas:**
```cpp
enum class SalaFDN { vocalHall, chamber, room, denseRoom, airy };

struct ParametrosFDN {
    SalaFDN sala = SalaFDN::vocalHall;
    float room_size = 0.5f;       // [0, 1] -> controla RT60 efetivo (~0.4 s .. 4.5 s)
    float damping = 0.5f;         // [0, 1] -> atenuação de agudos dentro do loop de feedback
    float wet_level = 0.25f;      // [0, 1]
    float dry_level = 0.95f;      // [0, 1]
    float dry_scale = 1.0f;       // [0, 4] -> fator de escala do seco (1.0 padrão limpo; 2.0 no adaptador para paridade com Freeverb)
    float width = 1.0f;           // [0, 1] -> abertura Mid/Side do sinal wet
    float pre_delay_ms = 12.0f;   // [0, 120] ms aplicados apenas ao ramo wet
    float mono_maker_hz = 140.0f; // 0 = desligado; [40, 300] Hz HPF 2ª ordem no Side do wet
    float mod_depth = 0.35f;      // [0, 1] -> profundidade do PolyLFO (0..1.2 ms)
    float mod_rate_hz = 0.65f;    // [0.1, 4.0] Hz -> frequência base do PolyLFO
};
```

**Especificação DSP exata:**
1. **Caminho seco (invariante Atmos + `F-FX-SEM-SUB` + `eco_no_vocal`) *(chamada técnica documentada)*:**
   - `ReverbFDN` mantém `dry_level` em `[0, 1]` e aplica `ganho_seco() = dry_level * dry_scale` diretamente e de forma constante desde a amostra 0 (zero latência, zero suavização no seco estático).
   - Para uso standalone, `dry_scale` vale `1.0f`; no adaptador `render/flags/reverb_estudio.cpp`, ao substituir o Freeverb em `tratarVocal`, `tratarChops` e `tratarSintes`, passamos `dry_scale = 2.0f` (reproduzindo exatamente o `dry_scale = 2.0f` do Freeverb: `1,90`, `1,80` e `1,40`). Isso evita queda de `-6 dB` em `chops`/`sintes` (que reutilizam `ganhoRelativo` da passada sem flag), evita salto de `+6 dB` em `eco_no_vocal` (`F-PALETA-2`), e garante extração exata da cauda para `F-FX-SEM-SUB` e Dolby Atmos (`caudaVocal`, tarefa 48.1). Quando o Freeverb for removido numa futura poda de flags, basta unificar `dry_scale = 1.0f` em um único ponto.
   - Resultado garantido: `out[c][i] = ganho_seco() * in[c][i] + wet[c][i]`. Para qualquer sinal, `out - ganho_seco() * in == wet` com precisão `float32` (`< 1e-6`).
2. **Pre-Delay (wet-only):**
   - Buffer circular estéreo de até `ceil(0.125 * sr)` amostras; atraso de `round(pre_delay_ms * 0.001 * sr)` amostras aplicado à entrada do bloco Early + FDN.
3. **Early Reflections Multi-Tap (`12` taps estéreo, wet-only):**
   - Alimentado pelo sinal pós-pre-delay (mono ou L/R cruzado).
   - 12 tempos primos assimétricos por canal L/R em ms (escalados pelo fator de escala de cada `SalaFDN`, faixa `4,3 ms .. 47,9 ms`), com ganhos exponenciais decrescentes e sinais alternados, normalizados por energia (`sum(g_k^2) == 1`).
   - Mixados ao sinal tardio com peso `early_mix` específico de cada `SalaFDN` (ex.: `room`: `0,42`; `chamber`: `0,35`; `vocalHall`: `0,22`; `denseRoom`: `0,28`; `airy`: `0,15`).
4. **Tanque FDN de 8 Caminhos Modulados (`N = 8`):**
   - **Comprimentos base em amostras @ 44,1 kHz (primos):** `{1301, 1487, 1699, 1933, 2179, 2459, 2767, 3089}` (`29,5 ms .. 70,0 ms`), escalados por `(sr / 44100.0)` e pelo fator de tamanho de cada `SalaFDN` (`room`: `0,72×`, `chamber`: `0,85×`, `vocalHall`: `1,00×`, `denseRoom`: `0,92×`, `airy`: `1,22×`).
   - **Injeção estéreo:** canais pares recebem `+L`, ímpares `+R` (com atenuação de entrada `1/sqrt(8)` e sinal alternado para decorrelação imediata).
   - **Leitura modulada (PolyLFO):** 8 osciladores senoidais com fase inicial `2π * k / 8` e frequências `mod_rate_hz * {0.83, 0.91, 0.97, 1.03, 1.09, 1.13, 1.19, 1.27}`, variando o atraso em `±(mod_depth * 0.0012 * sr)` amostras com **interpolação cúbica ou linear** (deixado ao builder escolher linear vs allpass de 1ª ordem, desde que sem cliques nem aliasing audível).
   - **Matriz de realimentação Hadamard `8 × 8` normalizada (`1 / sqrt(8) ≈ 0,35355339`):** implementada via Fast Walsh-Hadamard Transform em 3 estágios de borboleta (24 adições/subtrações, zero alocação). Como a matriz é estritamente ortogonal (`||H||_2 = 1`), o ganho de realimentação por caminho `g_k = 10^(-3 * tau_k / RT60)` (com `g_k <= 0,995` clampado) garante estabilidade absoluta e decaimento perfeitamente exponencial independente do comprimento da linha!
   - **Damping EQ interno ao feedback (2 filtros 1-polo / shelving por caminho):**
     - **High-Damping (lowpass/high-shelf em ~4,5–8 kHz):** controla decaimento dos agudos proporcional a `damping` (mantém `|H_hi(z)| <= 1.0`).
     - **Low-Damping (high-shelf/highpass suave em ~220 Hz):** atenua levemente o decaimento de graves dentro do loop (fator dependente da `SalaFDN`, mantendo `|H_lo(z)| <= 1.0`), evitando acúmulo de lama em caudas longas.
   - **Saída estéreo + Width + Mono Maker (wet-only):**
     - Tap de saída decorrelacionado: `outL = sum_k wL[k] * y[k]`, `outR = sum_k wR[k] * y[k]` com `wL = {+1,-1,+1,-1,+1,-1,+1,-1} / sqrt(8)` e `wR = {+1,+1,-1,-1,+1,+1,-1,-1} / sqrt(8)` (vetores estritamente ortogonais: `<wL, wR> = 0`!).
     - Controle de largura Mid/Side: `M = 0.5*(L+R)`, `S = 0.5*(L-R)`.
     - **Mono Maker:** quando `mono_maker_hz > 0`, um biquad Butterworth HPF de 2ª ordem em `mono_maker_hz` filtra exclusivamente `S` (mantendo todo o grave do reverb centralizado em mono).
     - Reconstrução: `wetL = M + width * S`, `wetR = M - width * S`, seguido de um HPF suave de 30 Hz (remove qualquer DC acumulado no loop) e multiplicação por `wet_gain` calibrado para paridade de RMS com o Freeverb atual!

#### Flag `F-REVERB-ESTUDIO` (`render/flags/reverb_estudio.hpp` e `.cpp`)

- **Registro no catálogo:**
  - `id = "F-REVERB-ESTUDIO"`
  - `sintomas = {3, 5, 6}`
  - `buses = {"vocal", "chops", "sintes", "fx", "master"}`
  - `camposDaRaiz = {"reverb"}`
  - `alteraAnalise = false`
  - `estado = EstadoDaFlag::experimental`
- **Campo opcional `plano.reverb` (Formato 2, nível raiz):**
  - Objeto JSON aceitando apenas `"sala"` (`"vocal_hall"`, `"chamber"`, `"room"`, `"dense_room"`, `"airy"`), `"pre_delay_ms"` (`0...80`), `"mono_maker_hz"` (`0` ou `40...250`). Qualquer chave desconhecida ou valor fora da faixa gera `ErroDeEntrada` (mesma convenção de `plano.master` e `plano.saturacao`).
  - Se `plano.reverb` for omitido ou nulo, cada call-site usa seu preset musical padrão:
    - `vocal` leve (`mix.cpp`): `vocalHall`, `pre_delay_ms = 18`, `mono_maker_hz = 140`, `room_size = 0.42`, `damping = 0.50`
    - `vocal` distante (`mix.cpp`, seção com `reverb_no_vocal`): `airy`, `pre_delay_ms = 28`, `mono_maker_hz = 140`, `room_size = 0.85`, `damping = 0.35`
    - `chops` (`mix.cpp`): `chamber`, `pre_delay_ms = 10`, `mono_maker_hz = 150`, `room_size = 0.35`, `damping = 0.55`
    - `sintes` (`programacao_render.cpp`): `denseRoom`, `pre_delay_ms = 12`, `mono_maker_hz = 150`, `room_size = t.sala`, `damping = 0.50`
    - `breque` (`breque_com_cauda.cpp`): `airy`, `pre_delay_ms = 0`, `mono_maker_hz = 140`, `room_size = 0.85`, `damping = 0.45`
  - Quando `plano.reverb` é informado, a `sala`, `pre_delay_ms` e `mono_maker_hz` especificados sobrescrevem os padrões de sala/pre-delay/mono-maker dos buses principais (`vocal` leve, `chops`, `sintes`), preservando o `room_size` maior no `vocal` distante e `pre_delay_ms = 0` no `breque` para não criar buraco no corte do breque.
- **Integração e isolamento em `renderizador.cpp`:**
  - `bateria`, `baixo` e `harmonia` nunca passam por reverb → ficam bit a bit idênticos.
  - Em `tratarChops` e `tratarSintes`, a versão sem flag continua alimentando `musica` (para o cálculo dos ganhos relativos de `fx` e `vocal`), enquanto a versão com `ReverbFDN` alimenta `musicaComFlags` e o bus de saída — exatamente no mesmo padrão de `fxSemSub`!
  - `tratarVocal` recebe um ponteiro opcional `const flags::ReverbDoPlano *reverbEstudio`; quando não-nulo, usa `ReverbFDN` tanto no `leve` quanto no `distante` e extrai `caudaVocal` usando `ganho_seco()` exatamente como hoje.
  - `caudaDoBreque` recebe `bool reverbEstudio` e usa `ReverbFDN` (`dry_level = 0.0f`) quando ligado.

---

### 5.2 Frente 2 — `efeitos::CompressorEstudio` e Flag `F-COMP-ESTUDIO`

#### Primitiva pura: `macos/RemixStudio/Sources/RemixMotor/efeitos/compressor_estudio.hpp` e `.cpp`

Herda de `efeitos::Efeito`.

**Estruturas públicas:**
```cpp
enum class CircuitoCompressor { digital, opto, vcaHermite, fet };
enum class ModoLinkEstereo { independente, max, rmsSum };
enum class DistorcaoCompressor { off, soft, hard };

struct ParametrosCompressorEstudio {
    CircuitoCompressor circuito = CircuitoCompressor::vcaHermite;
    float threshold_db = -16.0f;
    float ratio = 3.0f;              // >= 1.0
    float attack_ms = 10.0f;         // >= 0.1
    float release_ms = 100.0f;       // >= 5.0
    float knee_db = -1.0f;           // < 0 -> usa padrão do circuito (digital: 0, fet: 4, opto: 8, vcaHermite: 10)
    ModoLinkEstereo link = ModoLinkEstereo::max;
    DistorcaoCompressor distorcao = DistorcaoCompressor::off;
    float mix = 1.0f;                // [0, 1] dry/wet paralelo (1.0 = 100% comprimido)
    bool auto_release = false;       // programa-dependente (ativo por padrão em vcaHermite no master)
};
```

**Especificação DSP exata dos circuitos:**
1. **Detector Stereo-Link (antes da curva de ganho):**
   - Para 2 canais:
     - `max`: `det[i] = max(|L[i]|, |R[i]|)` — ambos os canais recebem o **mesmo** ganho `g[i]`, garantindo preservação absoluta de imagem estéreo (`|GR_L - GR_R| == 0`).
     - `rmsSum`: `det[i] = sqrt(0.5 * (L[i]^2 + R[i]^2))` — detector RMS estéreo suave.
     - `independente`: canal a canal (compatibilidade com `digital`).
   - Para 1 canal: `det[i] = |x[i]|`.
2. **Curva de Redução de Ganho com Joelho em Spline Cúbica de Hermite (`vcaHermite`, `opto`, `fet`):**
   - Seja $x_{\text{dB}} = 20 \log_{10}(\max(\text{env}, 10^{-10}))$, limiar $T = \text{threshold\_db}$, largura do joelho $W = \text{knee\_db} \ge 0$, inclinação acima do joelho $s = 1 - 1/\text{ratio} \in [0, 1)$.
   - Abaixo do joelho ($x_{\text{dB}} \le T - W/2$): $\text{GR}_{\text{dB}} = 0$.
   - Acima do joelho ($x_{\text{dB}} \ge T + W/2$): $\text{GR}_{\text{dB}} = s \cdot (x_{\text{dB}} - T)$.
   - Dentro do joelho ($T - W/2 < x_{\text{dB}} < T + W/2$, com $u = (x_{\text{dB}} - (T - W/2)) / W \in (0, 1)$):
     - Condições de contorno $C^1$: $f(0) = 0$, $f'(0) = 0$, $f(1) = s W / 2$, $f'(1) = s W$.
     - Polinômio de Hermite exato:
       $$\text{GR}_{\text{dB}}(u) = h_{01}(u) \cdot \frac{s W}{2} + h_{11}(u) \cdot (s W) = \frac{s W}{2} \left(3u^2 - 2u^3 + 2(u^3 - u^2)\right) = \frac{s W}{2} u^2$$
     - *(Nota matemática: no caso simétrico com derivada 0 na entrada e $s$ na saída, a spline cúbica de Hermite degenera exatamente na parábola $C^1$ de curvatura constante; para o circuito `vcaHermite` OverEasy estilo dbx, usamos dois segmentos Hermite assimétricos ou tangente de saída $m_1 = s W$ e ponto médio $f(0.5) = 0.18 s W$ para reproduzir o "abraço" progressivo do OverEasy, mantendo $C^1$ exato nas duas extremidades e monotonicidade estrita!)*
3. **Balística específica por circuito:**
   - **`opto` (LA-2A):**
     - Ataque suave de 1 polo (`max(attack_ms, 8.0f)` ms).
     - **Release não-linear de 2 estágios (memória fotoelétrica T4B):** mantém dois estados de envelope de GR (`gr_rapido` com `tau_fast = min(release_ms, 65 ms)` e `gr_lento` com `tau_slow = release_ms * (2.5 + 0.18 * gr_lento_db)`, limitado a `1200 ms`); a redução aplicada é `0.55 * gr_rapido + 0.45 * gr_lento` (em ataque ambos sobem juntos; na soltura, metade recupera rápido para manter a voz presente e metade solta lentamente evitando bombeamento).
   - **`vcaHermite` (dbx 160 / SSL Bus):**
     - Ataque e release limpos com opção `auto_release`: quando `auto_release == true`, mantém um integrador lento de GR (`tau = 400 ms`) que modula `release_efetivo` entre `0.6 * release_ms` (transientes curtos) e `2.2 * release_ms` (compressão sustentada).
   - **`fet` (UREI 1176):**
     - Ataque ultrarrápido (`min(attack_ms, 2.5f)` ms), release rápido proporcional ao excesso sobre o limiar, joelho de `4 dB`.
4. **Distorção de Saída Polinomial (`DistorcaoCompressor`, inspirada em `CCompressor::CalcDistortion`):**
   - `off`: bypass.
   - `soft`: modelador cúbico/quadrático suave limitado (`y = x - 0.08 * x^3 + 0.03 * x^2`, seguido de DC blocker 1-polo a 5 Hz e clamp suave em `±1.5`) — adiciona 2ª e 3ª harmônicas sutis sem clipping duro.
   - `hard`: `y = tanh(1.35 * x) / 1.35` (saturação firme de transiente).

#### Flag `F-COMP-ESTUDIO` (`render/flags/comp_estudio.hpp` e `.cpp`)

- **Registro no catálogo *(chamada técnica: `"baixo"` removido pois `baixo`/`baixo808` não usam `efeitos::Compressor` no motor atual)*:**
  - `id = "F-COMP-ESTUDIO"`
  - `sintomas = {3, 5, 6}`
  - `buses = {"bateria", "chops", "vocal", "master"}`
  - `camposDaRaiz = {}` / `camposDoPlano = {}` *(roteamento automático inteligente por bus — zero complexidade extra para o LLM!)*
  - `alteraAnalise = false`
  - `estado = EstadoDaFlag::experimental`
- **Tabela de roteamento por call-site quando `F-COMP-ESTUDIO` está ligada:**

| Call-site | Circuito `CompressorEstudio` | Link | Distorção | Auto-Release | Por quê |
|---|---|---|---|---|---|
| `tratarVocal` (`mix.cpp`) | `opto` (`knee = 8 dB`) | `max` | `off` | `false` | Nivela a voz sem bombeamento nem perda de respiro |
| `tratarChops` (`mix.cpp`) | `fet` (`knee = 4 dB`) | `max` | `soft` | `false` | Pega ataques de sílabas instantaneamente com presença |
| `pegadaDaBateriaDeFunk` (`mix.cpp`) & `pegadaMultibanda` (`grave_sat.cpp`) | `vcaHermite` (`knee = 10 dB`) | `max` | `soft` | `false` | Punch coeso no centro estéreo sem degrau |
| `master.cpp` (bus master) | `vcaHermite` (`knee = 10 dB`) | `max` | `off` | `true` | Cola de bus transparente e musical |
| `master_estudio.cpp` (3 bandas LR4) | `vcaHermite` (`knee = 8 dB`) | `max` | `off` | `true` | Controle multibanda sem deslocar fase/estéreo |

- **Isolamento (Propriedade 28) em `renderizador.cpp`:**
  - Buses **não** declarados (`baixo`, `harmonia`, `sintes`, `fx`) precisam permanecer bit a bit idênticos!
  - Portanto, quando `compEstudio` está ativa:
    - Em `funk`, a pegada sem flag continua gerando `base` e `musica` (para os ganhos de `harmonia`, `sintes`, `fx` e `vocal`), enquanto a pegada com `CompressorEstudio` entra em `bateriaComFlags` → `musicaComFlags` (mesmo padrão de `graveComFlags`!), mantendo `baixo`/`baixo808` completamente intactos.
    - Em `chops`, a versão sem flag entra em `musica` (para ganhos de `fx` e `vocal`), e a versão com `CompressorEstudio` entra em `musicaComFlags` e no bus `chops` de saída (mesmo padrão de `chopsComFlagsAtivos`).
    - No `vocal`, `tratarVocal` usa `CompressorEstudio(opto)` e o ganho da voz continua medido contra `musica` (sem flag) quando `outraMusica` está ativa — ou melhor: o ganho da voz sempre usa `musica` sem flag e só muda o bus `vocal` (que está declarado em `flag.buses`).
    - No `master` / `master_estudio`, o flag `compEstudio` é passado via `masterizar(..., compEstudio)` e `masterizarEstudio(..., compEstudio)`.
    - **Atenção ao sub-bus espacial `bateria_aereos` (`tarefa 48.1`):** quando `espacial` e `funk` e `compEstudio` estiverem juntos, `pegadaDaBateriaDeFunk(aereosProgramados, compEstudio)` usa a mesma flag da bateria para manter `bateria_chao + bateria_aereos == bateria`.

---

### 5.3 Frente 3 — `F-SAT-NEURAL` v2: Proteção ChromaGlow + WaveNet Stateful `sat-bnns-v2`

#### Parte 3A — C++20 (Fase 1): `Bypass Below` (opt-in), DC Blocker 5 Hz e `SaturacaoBNNS` Dual-Mode

1. **Extensão retrocompatível de `plano.saturacao` (`sat_neural.hpp/.cpp` + `Validacao.swift` + `Locais.swift`) *(decisão do usuário em 13/12/2026)*:**
   - Aceita a nova chave opcional `"bypass_below_hz"` (número finito: `0` desativa, ou intervalo `[30, 250]` Hz; qualquer outro valor gera `ErroDeEntrada`).
   - `double bypassBelowHz = 0.0` em `SaturacaoDoPlano`:
     - **Padrão = `0.0` (desligado / full-band)** — igual ao comportamento padrão do ChromaGlow no Logic Pro! Isso permite que os 3 perfis de `sat-bnns-v2` entreguem imediatamente suas características de grave analógico (transformador `< 120 Hz`, *head bump* em `85 Hz`, *bus glue* VCA acionado pelo kick/sub) quando o plano omite o campo, além de manter 100% dos testes existentes de v1 (`SaturacaoNeuralTests`) bit a bit preservados.
     - Quando o produtor (Claude / Gemini / usuário) quiser proteger o sub-grave em gêneros de grave pesado (funk, rave, brazilian bass), declara `bypass_below_hz` (ex.: `110`–`130` Hz no `master`/`bateria` ou `90` Hz no `baixo`). As skills são atualizadas para orientar esse uso.
2. **Pipeline de `saturarBus(Audio &bus, const SaturacaoNeural &saturacao, int sr = 44100)`:**
   - Se `rms < 1e-9`: retorna sem alteração (piso de silêncio existente preservado).
   - Guarda energia total inicial `somaAntes` do bus inteiro.
   - Determina `fc = saturacao.plano.bypassBelowHz` (`0.0` ou `[30, 250]`), e `usarDcBlocker = (saturacao.modelo->versao() >= 2) || (fc > 0.0)`:
     - **Nota de retrocompatibilidade:** com modelo v1 e `fc == 0.0`, o caminho executa exatamente o loop v1 original (sem filtro 5 Hz extra que deslocaria fase em 55 Hz), mantendo todas as asserções amostra-a-amostra (`<= 1e-5`) e de energia (`<= 1e-4`) de `SaturacaoNeuralTests` 100% intactas.
   - **Com `fc > 0.0` (Bypass Below ativo):**
     - Separa cada canal com crossover **Linkwitz-Riley 4ª ordem** (`lr4` causal, igual ao `master_estudio.cpp`: 2× Butterworth 2ª ordem em cascata, soma em fase plana `low + high = AllPass(x)`):
       - `sub = LR4_LP(x, fc, sr)`
       - `alto = LR4_HP(x, fc, sr)`
     - Mede RMS da banda `alto` (sobre todos os canais; se `rms_alto < 1e-9`, devolve `bus` intacto).
     - Escala `alto` para `NIVEL_DE_ENTRADA_DA_SATURACAO_DBFS` (`-18 dBFS`), executa `saturacao.modelo->processar(...)` canal a canal, aplica o **DC Blocker de 5 Hz** (`butter(2, {5.0}, "highpass", sr)`), e compensa o RMS de `alto_saturado` de volta para o RMS original de `alto`.
     - Recompõe `y = sub + alto_saturado` e aplica **normalização final de energia RMS do bus total** (`sqrt(somaAntes / somaTotalDepois)`) para eliminar qualquer desvio de nível causado pelo termo cruzado na faixa de transição do crossover e honrar a invariante de energia `|E_depois / E_antes - 1| <= 1e-4`!
   - **Com `fc == 0.0` (full-band):**
     - Escala para `-18 dBFS`, executa `saturacao.modelo->processar(...)`, aplica **DC Blocker de 5 Hz** se `usarDcBlocker` (`versao() >= 2`), e compensa o RMS de volta para `somaAntes`.
3. **Contrato Dual-Mode em `efeitos::SaturacaoBNNS` (`efeitos/saturacao_bnns.hpp/.cpp`):**
   - **Modo v1 (Overlap-Save, legado — 100% preservado):**
     - Detectado quando `BNNSGraphGetArgumentCount == 3` com nomes `"audio"` (`[1, 1, 2048]`), `"drive"` (`[1, 1, 1]`), `"saida"` (`[1, 1, 2048]`), float32.
     - Executa exatamente o loop de *overlap-save* atual (`HISTORICO = 512`, `AVANCO = 1536`).
   - **Modo v2 (Stateful Streaming — padrão ChromaGlow):**
     - Detectado quando o grafo possui `"audio"` (`[1, 1, BLOCO_V2]`), `"drive"` (`[1, 1, 1]`), `"saida"` (`[1, 1, BLOCO_V2]`) **e** `B >= 1` pares de tensores float32 3D `"estado_in_0" .. "estado_in_{B-1}"` e `"estado_out_0" .. "estado_out_{B-1}"` onde cada par `i` tem forma idêntica `[1, C_i, L_i]` (`L_i >= 1`), totalizando `3 + 2 * B` argumentos.
     - `BLOCO_V2` é lido dinamicamente de `tensor("audio").shape[2]` (esperado `2048`, aceitando qualquer múltiplo positivo `>= 64` validado igual entre `audio` e `saida`).
     - No `abrir()`: aloca `estadosA[0..B-1]` e `estadosB[0..B-1]` com tamanhos exatos `C_i * L_i` floats cada.
     - No `processar(float *canal, int64_t n, float drive)`:
       - Zera `estadosA[0..B-1]` no início do canal.
       - Itera `inicio = 0; inicio < n; inicio += bloco` (zero overlap!):
         - Copia `m = min(bloco, n - inicio)` amostras para `entrada[0..m)` e zera o resto.
         - Vincula `estado_in_i` ao banco atual (`ping ? estadosA[i] : estadosB[i]`) e `estado_out_i` ao banco oposto (`ping ? estadosB[i] : estadosA[i]`).
         - Chama `BNNSGraphContextExecute(...)`.
         - Copia `saida[0..m)` de volta para `canal + inicio`.
         - Inverte `ping = !ping` (zero `memcpy` de estado!).
   - Expõe `int versao() const noexcept` (`1` ou `2`) para diagnóstico e testes.

#### Parte 3B — Python / PyTorch / CoreML (Fase 2): `tools/treino-bnns/` v2 → `sat-bnns-v2`

1. **Arquitetura `WaveNetStateful` (`tools/treino-bnns/modelo.py`):**
   - **Hiperparâmetros padrão (v2):**
     - `canais = 8` (residuais), `canais_gate = 16` (convolução source + gate), `kernel = 13`, `condicao = 16`.
     - **Dilatações híbridas em 2 estágios (13 blocos):**
       - Estágio 1 (base 2, 6 blocos): `(1, 2, 4, 8, 16, 32)` → soma `63`
       - Estágio 2 (base 3, 7 blocos): `(1, 3, 9, 27, 81, 243, 729)` → soma `1.093`
     - **Campo receptivo total:**
       $$RF = 1 + (13 - 1) \times (63 + 1093) = 13.873\text{ amostras} \approx 314{,}6\text{ ms @ 44,1 kHz}$$
       *(27× maior que o v1 de 512 amostras / 11,6 ms!)*
     - **Tamanho estimado:** ~45.000 parâmetros FP32 ≈ **180 KB** por perfil (~540 KB total nos 3 perfis compilados).
   - **Bloco residual com ativação *Gated-Softsign*:**
     - `condNet`: `Linear(1 → 8) → Softsign → Linear(8 → 16) → Softsign` (calculada uma vez por bloco a partir de `drive [1, 1, 1]`).
     - Em cada bloco `i` (`c_in = 1` no bloco 0; `c_in = 8` nos blocos `1..12`):
       - `sourceConv: Conv1d(c_in → 16, k=13, dilation=d_i)` + projeção aditiva de condicionamento `Linear(16 → 16)`.
       - `gateConv: Conv1d(c_in → 16, k=13, dilation=d_i)` + projeção aditiva de condicionamento `Linear(16 → 16)`.
       - **Ativação:** `z = (s / (1 + |s|)) * sigmoid(g)` (*Gated-Softsign*, sem `tanh`).
       - `bottleneck: Conv1d(16 → 8, k=1)` somado ao resíduo (blocos `1..12`); skip `z` (`16` canais) acumulado.
     - **Mixer de saída:** concatenação (ou projeção `1×1` por bloco somada — equivalente matematicamente ao `mixerConv 208→1` do ChromaGlow com menor memória intermediária!) → `saida = seco * audio + mixer(skips)`.
   - **Exportação Stateful (`ParaExportarStateful`):**
     - Assinatura do `forward` rastreado pelo `torch.jit.trace`:
       `(audio [1,1,2048], drive [1,1,1], estado_in_0..12) -> (saida [1,1,2048], estado_out_0..12)`
     - Em cada bloco `i`: `x_cat = torch.cat([estado_in_i, x], dim=-1)` (comprimento `12*d_i + 2048`), aplica `sourceConv` e `gateConv` com `padding=0` → comprimento exato `2048`, e `estado_out_i = x_cat[:, :, -12*d_i:]`.
     - **Nota crítica de memória no estado `d=729`:** `12 * 729 = 8748` amostras × `8` canais × `4 B` ≈ **280 KB** (soma de todos os 13 estados em ping-pong < **900 KB** total em RAM — irrisório!).
     - Mantém `TCNDeSaturacao` v1 acessível sob flag `--v1` ou classe separada durante a migração para não quebrar scripts/referências antigas.

2. **Cadeias Analógicas de Memória Longa (`tools/treino-bnns/cadeias.py` v2, sobreamostragem 8×):**
   - **`calor` (Válvula Triodo + *Power-Supply Sag* + Transformador):**
     - Saturação de transformador no grave (`< 120 Hz`), triodo assimétrico (2ª + 3ª harmônica), **sag de fonte de alimentação** (detector RMS/envelope causal com ataque `15 ms` e release `180 ms` modulando o ponto de operação e comprimindo suavemente sob demanda de corrente) + filtro passa-alta causal de 5 Hz.
   - **`fita` (Fita Magnética + Histerese + *Head Bump* + *Silk*):**
     - Histerese de 1ª ordem + compressão dinâmica suave dos agudos acima de `5,5 kHz` (constante de tempo `8 ms / 60 ms`) + *head bump* proporcional ao drive em `85 Hz` (`+1,5 dB` máx.) + coloração suave de transformador *Silk* nos médio-agudos (`2,5–5 kHz`).
   - **`clube` (Bus Glue VCA Real + Clipper Paralelo 3 Bandas):**
     - Compressor de bus VCA real com joelho suave *OverEasy*, **ataque `20 ms` e release `150 ms`** (3–5 dB de cola no drive alto, agora 100% dentro dos 314 ms de campo receptivo!) + saturação paralela de 3 bandas (`150 Hz` / `3 kHz`).
   - *(O treino usa trechos de `32.768` amostras = `743 ms` com aquecimento de `14.000` amostras, garantindo que o campo receptivo inteiro de `13.873` amostras seja preenchido antes de calcular a loss ESR + multi-resolution STFT. Em `tools/treino-bnns/dados.py`, geramos ~70% de exemplos full-band e ~30% de exemplos pré-filtrados com HPF LR4 em `90..140 Hz` renormalizados a `-18 dBFS`, assegurando generalização fiel tanto no padrão full-band quanto quando `bypass_below_hz > 0` estiver ativo no plano!)*

3. **Empacotamento, Verificação e Publicação (`sat-bnns-v2`):**
   - `exportar.py` compila cada perfil com `coremltools` (`mlprogram`, `FLOAT32`, `macOS15`) + `xcrun coremlcompiler`, valida via `verificar_bnns.cpp` (usando o `SaturacaoBNNS` real do `RemixMotor`!) contra o modelo PyTorch em passada contínua de `44.100` amostras (`1,0 s`, passando por `22` blocos consecutivos com estados propagados!) exigindo **`erro_max < 1e-4`**.
   - Empacota `sat-bnns-v2.mlmodelc.zip` (contendo `calor.mlmodelc`, `fita.mlmodelc`, `clube.mlmodelc`), publica na release `modelos-v3` (ou `modelos-v4` conforme preferência na hora de publicar — ver seção 6), e atualiza `ModelosOpcionais.swift` (`identificadorDaSaturacao = "sat-bnns-v2"`, mantendo fallback de leitura para `sat-bnns-v1` já presente em disco caso `sat-bnns-v2` ainda não tenha sido baixado pelo usuário).

---

### 5.4 Integração no `RemixCore` (Swift), RAG e Skills

1. **`Planejamento/Validacao.swift`:**
   - Novo `CampoDoFormato2.reverb` (nível `.raiz`, `flag: "F-REVERB-ESTUDIO"`), validando `sala`, `pre_delay_ms` e `mono_maker_hz`.
   - Atualiza `CampoDoFormato2.saturacao` para aceitar a chave opcional `bypass_below_hz` (`0` ou `30...250`).
   - Registra `reverb` em `CampoDoFormato2.catalogo`.
2. **`Qualidade/Ferramentas/Locais.swift`:**
   - Expõe `reverb` no schema JSON do plano quando `F-REVERB-ESTUDIO` está ativa, e documenta `bypass_below_hz` em `saturacao` quando `F-SAT-NEURAL` está ativa.
3. **`Recursos/Skills/` + `manifesto.json`:**
   - Atualiza `loudness-e-dinamica/SKILL.md` e `voz-esticada-e-artefatos/SKILL.md` com instruções curtas para `F-REVERB-ESTUDIO`, `F-COMP-ESTUDIO` e `bypass_below_hz` em `F-SAT-NEURAL`, e regenera os hashes SHA-256 em `manifesto.json` para manter o RAG local e os testes de integridade verdes.
4. **`Audio/ModelosOpcionais.swift` e `CatalogoDeModelos.swift` (Fase 2):**
   - Atualiza descritor `saturacaoNeural` para `sat-bnns-v2.mlmodelc.zip` (tamanho + SHA-256 exatos), com fallback em `saturacaoInstalada()` verificando primeiro `sat-bnns-v2` e, se ausente, aceitando `sat-bnns-v1` já verificado localmente.

---

### 5.5 Critérios objetivos de qualidade (base para a futura poda de flags)

Cada frente entrega testes automatizados que verificam **ganho mensurável**, não apenas "rodou sem crash":

1. **`F-REVERB-ESTUDIO`:**
   - **Anti-ringing:** em resposta ao impulso, a razão pico/mediana espectral na cauda tardia (150–600 ms) é significativamente menor que a do Freeverb (provando difusão modulada sem picos metálicos).
   - **Mono Maker comprovado:** energia do canal Side abaixo de `mono_maker_hz` na cauda wet atenuada em ≥ `12 dB` em relação ao Mid (correlação grave ≥ `0,95`).
   - **Invariante Atmos / `F-FX-SEM-SUB`:** `max |saida - ganho_seco * seco - wet_puro| < 1e-5` (zero latência no seco).
   - **Estabilidade:** 10 s de impulso + ruído branco em todos os 5 presets de `SalaFDN` com `room_size = 1.0`, `damping = 0.0` sem divergência nem `NaN`/`Inf`.
2. **`F-COMP-ESTUDIO`:**
   - **Joelho `C¹` Hermite:** curva de redução de ganho monotônica e suave na região de transição `T ± W/2` (sem salto de derivada segunda acima do esperado).
   - **Stereo Link exato:** alimentando sinal assimétrico (`L = -6 dBFS`, `R = -24 dBFS`), a razão `L_out / L_in` e `R_out / R_in` coincide dentro de `1e-5` (zero desvio de panorama!).
   - **Opto 2-stage release:** tempo de recuperação até `-1 dB` de GR após um burst longo (500 ms) é comprovadamente maior que após um transiente curto (30 ms).
   - **FET Soft distortion:** gera conteúdo harmônico controlado (> -60 dB de 2ª/3ª harmônica) com DC residual `< -80 dBFS`.
3. **`F-SAT-NEURAL` v2:**
   - **Bypass Below:** injetando seno de `50 Hz` + seno de `1 kHz` com `bypass_below_hz = 120`, a banda `< 90 Hz` sai preservada com distorção harmônica de sub `< 0,2%` enquanto a banda `> 200 Hz` ganha harmônicos da saturação.
   - **DC Blocker:** entrada com offset/assimetria extrema produz saída com DC residual `< -80 dBFS`.
   - **Dual-mode v1 + v2:** `SaturacaoBNNS` abre e passa testes com fixture sintética v1 (overlap-save) **e** fixture sintética v2 (stateful streaming com `erro_max < 1e-4` contra referência).
   - **Treino `sat-bnns-v2` (Fase 2):** ESR de validação `< 0,025` nos 3 perfis (`calor`, `fita`, `clube`) e erro máximo `verificar_bnns` vs PyTorch `< 1e-4`.

---

## 6. O que fica a cargo do builder

- Escolha exata dos coeficientes dos 12 taps de Early Reflections e das constantes de ganho de calibração `wet_gain` do `ReverbFDN` para igualar a percepção de nível wet do Freeverb nos testes de mix.
- Interpolação da linha de delay modulada do `ReverbFDN` (linear vs allpass de 1ª ordem), desde que passe os testes de estabilidade e anti-ringing.
- Detalhes internos de organização de buffers/SIMD (`vDSP`) dentro de `ReverbFDN` e `CompressorEstudio`.
- Estrutura exata do gerador de fixture sintética v2 em `Tests/Referencias/` para `swift test` offline.
- Tagueamento da release do GitHub para o `sat-bnns-v2.mlmodelc.zip` (anexar na `modelos-v3` existente ou abrir `modelos-v4` — confirmar antes de subir o asset na Fase 2).
