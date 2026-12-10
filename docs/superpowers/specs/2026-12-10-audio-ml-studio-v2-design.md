# Evoluções de Áudio e ML de Estúdio (v2): Masterização por Gênero, Micro-Quantização Vocal + Pitch Neural nos Chops, e Separação 2º Estágio (Mel-Band RoFormer + Drum Splitter)

Data: 10/12/2026. Estado: aprovado pelo usuário em 10/12/2026 — em implementação (Fase 1 / Frente 1).
Referência anterior: `docs/superpowers/specs/2026-12-09-evolucoes-arquiteturais-design.md` (Frentes B, C1, C2, E1 e E3 implementadas e publicadas na release `modelos-v1`).

---

## 1. Intenção e contexto

Após a entrega da base de áudio/ML da `modelos-v1` (`SeparadorCoreML` HTDemucs FP16, `F-GRADE-NEURAL` *Beat This!* FP32, `F-HARMONIA-VITERBI`, `F-GROOVE-SIMBOLICO`, `F-VOZ-ESTUDIO`, `F-MASTER-ESTUDIO`, `F-SAT-NEURAL` BNNS Graph e RAG on-device), os testes auditivos reais em faixas comerciais (*Power Trip — JENNIE*, v1 Piano/Deep House e v2 Future Rave Experimental) confirmaram um salto imediato de qualidade — e evidenciaram as **três próximas alavancas com maior ganho audível direto**:

1. **Masterização com caráter por gênero e largura estéreo sob controle (`F-MASTER-ESTUDIO` v2):** hoje `master_estudio.cpp` já implementa Match EQ adaptativo em 3 passadas e Stereo Spread Mid/Side com mono-maker `< 120 Hz` + guarda de correlação (`0,35`), mas escolhe apenas entre 2 curvas binárias (`house` vs `funk`) e largura fixa até `1,16×`, sem campo declarativo no plano para o produtor (Claude / Gemini / usuário) controlar perfil tonal, largura ou intensidade de cola.
2. **Alinhamento fino da voz e afinação limpa dos `chops` (`F-VOZ-MICRO-QUANT` + `F-CHOPS-PITCH-NEURAL`):** nos renders reais, os ataques vocais ficaram com atraso mediano de ~25–34 ms em relação à grade, e `chops.cpp` ainda estima o F0 das sílabas com `librosa::pyin` + heurística de harmônicos pares/ímpares (sujeita a erros de oitava em sílabas soprosas ou com cauda de reverb).
3. **Limpeza vocal de 2º estágio e peças isoladas da bateria original (`SeparadorCoreML` 2º estágio + `F-BATERIA-PECAS`):** o HTDemucs 4-stems ainda deixa sangramento perceptível de pratos/reverb no `vocals.wav`, e `bateria_original` no plano é tudo-ou-nada (impedindo o produtor de puxar só *snare* ou *cymbals/hi-hats* da música original sem que o *kick* original brigue com o nosso sub/808).

**Princípio de propriedade intelectual e licenciamento:** todas as evoluções usam exclusivamente frameworks nativos do macOS (`CoreML`, `Accelerate`) e checkpoints abertos sob licença **MIT**, sem copiar código, pesos ou assets proprietários. Todo peso novo entra no `GerenciadorDePesos` com tamanho exato e SHA-256 verificados, publicado no GitHub Releases (`modelos-v2`) e baixado somente com confirmação explícita do usuário.

---

## 2. Objetivos, não objetivos e antiobjetivos

### Objetivos
- **Frente 1 — `F-MASTER-ESTUDIO` v2 (C++20 puro, ABI 6 intacta):**
  - Campo opcional na raiz do plano (Formato 2) `plano.master`: `perfil` (7 curvas espectrais calibradas por gênero + modo transparente), `largura` (`0.0...1.0`) com busca binária contínua protegida por `correlacaoDeFase`, e `cola` (`0.0...1.0`) acoplando compressor multibanda + pressão/release do limiter dual-stage.
  - Exposição de `master_estudio` no `render.json` (somente quando a flag está efetiva), decodificada em `ResultadoDoRender.masterEstudio` e encaminhada para o produtor LLM (`previa_secoes` e `verificar_plano` via `MotorDasFerramentasV2`) e para o `DiagnosticoDoRender` — mantendo o schema de `metricas-v2.json` intacto.
- **Frente 2 — `F-VOZ-MICRO-QUANT` (C++20 puro) + `F-CHOPS-PITCH-NEURAL` (CoreML *SwiftF0*, ABI 6 intacta):**
  - `F-VOZ-MICRO-QUANT`: micro-alinhamento de ataques vocais na grade usando **WSOLA (Waveform Similarity Overlap-Add)** com preservação de pitch/formantes (`< 0,15` semitom), puxando ataques vocais confiáveis até a subdivisão de semicolcheia mais próxima (deslocamento limitado a `±25 ms`, força `65%`, âncoras em vales de silêncio para zero cliques).
  - `F-CHOPS-PITCH-NEURAL`: inferência offline via **SwiftF0** (MIT, ~95K parâmetros, ~400 KB em CoreML FP32) em Swift, gravando o contorno `f0_vocal` em cache sidecar e injetando em `detalhes.json`; `BancoDeSilabas` passa a usar o F0 neural + confiança de vocalização na seleção e afinação das sílabas (caindo limpo com aviso quando os pesos não estiverem instalados).
- **Frente 3 — Separação em 2º Estágio (*Mel-Band RoFormer* vocal MIT + *DrumSep* Hybrid-Demucs MIT) + `F-BATERIA-PECAS` (ABI 7):**
  - Refino vocal opcional em 2º estágio via **Mel-Band RoFormer** (MIT, ZFTurbo, 44,1 kHz estéreo) produzindo `vocals.wav` refinado e recalculando `other.wav` residual em cache isolado `stems/htdemucs-roformer/<chave>/`.
  - **Drum Splitter** opcional via **DrumSep** (`inagoy/drumsep`, Hybrid-Demucs MIT — reutilizando o mesmo pipeline `converter_htdemucs.py`) dividindo `drums.wav` em 4 sub-stems no cache dedicado `stems/drumsep/<chave_do_drums_wav>/` (`drums_kick.wav`, `drums_snare.wav`, `drums_toms.wav`, `drums_cymbals.wav`).
  - Nova flag `F-BATERIA-PECAS` + campo opcional por seção `bateria_pecas` (lista não vazia de `"kick" | "snare" | "toms" | "cymbals"`) permitindo ao produtor incluir apenas peças escolhidas da bateria original em cada seção (ex.: `["snare", "cymbals"]` no drop sem o kick original), esticadas pelo mesmo motor de `bateria_original` e misturadas no bus `bateria`.

### Não objetivos
- **Não** alterar o render sem flags nem a `Analise` v1 (Propriedade 27 bit a bit preservada).
- **Não** alterar o subsistema de A/B cego (`VersoesAB.swift`, `OrigemAB`, `PreparoAB`, `Pipeline.prepararAB`) — decisão do usuário em 10/12/2026; a validação auditiva será feita ouvindo diretamente os renders gerados no projeto.
- **Não** usar modelos com licença não-comercial (`CC BY-NC 4.0` como LarsNet) nem modelos de afinação vocal contínua (Auto-Tune na voz principal) nesta entrega — o pitch neural entra focado em `chops` e na análise de sílabas.
- **Não** substituir `htdemucs-cpp` nem `htdemucs-coreml` (4-stems base): o 2º estágio vocal e o Drum Splitter são camadas opcionais em cache isolado.
- **Não** alterar a UI completa do editor (ajustes de interface nos painéis de Fonte/Ajustes ficam fora do núcleo desta spec, mantendo compatibilidade total com `OpcoesDoProjeto`).

### Antiobjetivos (falha mesmo que tecnicamente funcione)
- Qualquer flag nova desligada alterar **1 único bit** do render, do MIDI ou das fixtures existentes.
- `F-MASTER-ESTUDIO` com `plano.master` omitido regredir ou estourar `-1,0 dBTP` / `V-TRUE-PEAK` / `V-PICO`, ou colapsar a correlação de fase abaixo de `0,35` em mono.
- `F-VOZ-MICRO-QUANT` introduzir estalos/cliques nas emendas, "efeito robô" por warps bruscos, ou deslocar sílabas fora da janela segura (`±25 ms`), piorando `V-EMENDAS`.
- `F-CHOPS-PITCH-NEURAL` ou `F-BATERIA-PECAS` travar, baixar pesos sem confirmação, ou falhar com crash quando os `.mlmodelc.zip` opcionais não estiverem instalados (devem sempre degradar com aviso padrão da flag).
- O 2º estágio de separação violar o teto de memória (80% da RAM / páginas disponíveis) ou corromper stems do cache `htdemucs-coreml` base.

---

## 3. Restrições e invariantes do projeto

1. **Regra D22 / D23 (Catálogo de Flags e Formato 2):**
   - Toda flag nova nasce como `EstadoDaFlag::experimental` em `Sources/RemixMotor/render/flags/catalogo.cpp`, participa da Propriedade 28 (`IsolamentoDasFlagsTests`) e da `CombinacaoDeFlagsTests` (Requisito 43.1).
   - Campos do Formato 2 (`plano.master` na raiz; `secoes[].bateria_pecas` por seção) são validados sintaticamente mesmo sem a flag correspondente, e **ignorados com aviso** no motor quando a flag está desligada (`"Campos do formato 2 ignorados sem a flag..."`), preservando A/B do mesmo plano com e sem a flag.
   - `F-MASTER-ESTUDIO` já existe no catálogo (hoje com `campos = []`); passa a declarar `camposDaRaiz = ["master"]`. Com `plano.master` omitido, o comportamento mantém o fallback conservador pelo `kit`.
2. **Fronteira C (`include/remix_motor.h`) e ABI:**
   - **Frentes 1 e 2 operam 100% dentro da ABI 6** (`plano.master` chega no `plano_json`; `f0_vocal` chega em `opcoes_json["detalhes"]`; `F-VOZ-MICRO-QUANT` roda internamente sobre o bus `vocal`).
   - **Frente 3 sobe `rm_versao_abi()` de `6` para `7`** ao acrescentar `const RMAudio *bateria_pecas[4]` (`kick`, `snare`, `toms`, `cymbals`, todos opcionais `NULL` quando ausentes) em `RMStemsDoRender`, seguindo exatamente o mesmo padrão de `samples[4]` (zero I/O em disco dentro de `rm_renderizar`, zero risco de path traversal, testável com `AudioNativo` em RAM). Os dois testes que conferem `rm_versao_abi()` (`BaixoRobustoTests` e `FlagsDoMotorTests`) atualizam para `7` junto com a Frente 3.
3. **Determinismo e offline-first:**
   - Todos os cálculos de `F-MASTER-ESTUDIO` v2 e `F-VOZ-MICRO-QUANT` são 100% determinísticos em C++20.
   - Os 3 novos modelos opcionais (`swift-f0-fp32-v1`, `melband-roformer-vocals-fp16-v1`, `drumsep-4s-fp16-v1`) seguem o contrato exato de `GerenciadorDePesos` + `ModelosOpcionais` (`.mlmodelc.zip` verificados por tamanho + SHA-256 na release `modelos-v2` do GitHub Releases) e possuem **fixtures sintéticas minúsculas** (< 10 KB cada) em `Tests/Referencias/` para que toda a suíte `swift test` rode 100% offline.
4. **Atualização do RAG on-device:**
   - Como o `ServicoRAGLocal` indexa automaticamente `MotorNativo.catalogoDeFlags()`, `limiares.json` e as 12 skills, as 3 novas flags e os novos campos entram no RAG e no `obter_schema_plano` automaticamente; convém atualizar também as skills `loudness-e-dinamica`, `voz-esticada-e-artefatos` e `tempo-e-groove` (atualizando o `manifesto.json` de hashes) para que Claude e Gemini saibam quando usar `master`, `F-VOZ-MICRO-QUANT`, `F-CHOPS-PITCH-NEURAL` e `bateria_pecas`.

---

## 4. Abordagens consideradas (decididas pelo usuário em 10/12/2026)

| Frente | Abordagem escolhida | Alternativa descartada | Por quê |
|---|---|---|---|
| **Frente 1 (Masterização)** | **1A — `plano.master` declarativo no Formato 2** (`perfil`, `largura`, `cola`) + 7 curvas de gênero + busca binária de spread + macro acoplada | 1B — Só inferência automática sem campo no plano | Permite ao produtor LLM / usuário escolher exatamente o balanço tonal e largura (ex.: *rave* brilhante e largo vs. *funk* denso e seco), mantendo fallback automático pelo `kit` quando omitido. |
| **Frente 2 (Voz & Chops)** | **2A — Duas flags independentes**: `F-VOZ-MICRO-QUANT` (C++20) + `F-CHOPS-PITCH-NEURAL` (**SwiftF0** CoreML MIT, ~400 KB) | 2B — Melhorar só heurísticas de `pYIN` sem modelo neural | Separa o A/B de ritmo vocal vs. afinação de chops; *SwiftF0* (95K params, MIT) elimina erros de oitava em sílabas soprosas com custo de disco/tempo quase nulo (< 0,3 s). |
| **Frente 3 (Separação 2º Estágio & Bateria)** | **3A — `Mel-Band RoFormer` (MIT) + `DrumSep` Hybrid-Demucs (MIT, 4 peças)** + campo `bateria_pecas` atrás de `F-BATERIA-PECAS` | 3B — `LarsNet` (5 peças, `CC BY-NC 4.0`) | Mantém 100% licença MIT em toda a pilha ML e reaproveita diretamente `tools/conversao-coreml/converter_htdemucs.py` (STFT/iSTFT real já validado), entregando peças isoladas (`kick`, `snare`, `toms`, `cymbals`) no plano. |

---

## 5. Design técnico detalhado

```mermaid
flowchart TD
    Mix["Musica (44.1 kHz Estereo)"] --> Sep1["SeparadorCoreML Estagio 1: HTDemucs 4s FP16 -> drums, bass, other, vocals"]
    Sep1 --> SepV["Frente 3a (opcional): RefinadorVocalCoreML (Mel-Band RoFormer FP16) -> vocals limpo + other residual"]
    Sep1 --> SepD["Frente 3b (opcional): DivisorDeBateriaCoreML (DrumSep FP16) -> drums_kick/snare/toms/cymbals"]

    SepV --> Pitch["Frente 2b (opcional): AnalisadorDePitchCoreML (SwiftF0 FP32) -> cache f0_vocal -> detalhes.json"]
    Sep1 --> Analise["Analise v1 + Detalhes (Viterbi, Grade Neural Beat This!, f0_vocal)"]

    Analise --> Agente["Claude Code (MCP) / Gemini v2 + RAG Local -> Plano Formato 2 (master, bateria_pecas, ...)"]
    Agente --> Render["RemixMotor C++20 (ABI 7 na Frente 3)"]

    Render --> VocalMQ["Frente 2a: F-VOZ-MICRO-QUANT (Warping suave de ataques <= ±25ms)"]
    Render --> ChopsN["Frente 2b: F-CHOPS-PITCH-NEURAL (BancoDeSilabas usa f0_vocal neural)"]
    Render --> BatPecas["Frente 3c: F-BATERIA-PECAS (Soma seletiva de sub-stems por secao)"]

    VocalMQ --> Master2["Frente 1: F-MASTER-ESTUDIO v2 (7 perfis Match EQ + Spread busca binaria + Macro cola)"]
    ChopsN --> Master2
    BatPecas --> Master2
    Master2 --> Out["remix.wav + stems + MIDI + render.json + metricas-v2.json"]
```

---

### 5.1 Frente 1 — Masterização por Gênero e Stereo Spread Protegido (`F-MASTER-ESTUDIO` v2)

#### Registro da flag e campo do Formato 2
- **Flag:** `F-MASTER-ESTUDIO` (já registrada em `catalogo.cpp`, `sintomas: [3, 5, 6]`, `buses: ["master"]`, `altera_analise: false`, `estado: experimental`).
- **Alteração no registro:** passa a declarar `camposDaRaiz = ["master"]` (segundo campo da raiz do Formato 2, irmão de `saturacao`).
- **Schema do campo opcional na raiz (`plano.master`):**
  ```json
  "master": {
    "perfil": "rave",
    "largura": 0.65,
    "cola": 0.55
  }
  ```
  - `perfil`: enum fechado `"house" | "rave" | "brazilian_bass" | "piano_house" | "funk" | "garage" | "transparente"`. Quando omitido, usa `"funk"` se `plano.kit == .funk`, senão `"house"` *(preserva compatibilidade semântica com a implementação atual)*.
  - `largura`: `Double` em `[0.0, 1.0]` (padrão por perfil: `0.50` em `house`/`piano_house`/`garage`, `0.70` em `rave`, `0.40` em `brazilian_bass`, `0.25` em `funk`, `0.0` em `transparente`). Mapeia para o fator máximo desejado de abertura do canal Side acima de 250 Hz: `fatorAlvo = 1.0 + 0.30 * largura` (de `1,00×` até `1,30×`).
  - `cola`: `Double` em `[0.0, 1.0]` (padrão por perfil: `0.45` em `house`/`piano_house`/`garage`, `0.65` em `rave`/`brazilian_bass`, `0.75` em `funk`, `0.15` em `transparente`). Controla de forma acoplada (macro única inspirada no `CAutoMaster`):
    - threshold/ratio do compressor multibanda LR4 (`-11.5 dB / 1.6:1` em `cola=0` até `-16.0 dB / 3.0:1` em `cola=1`);
    - mix/drive da saturação analógica 4× oversampled (`mix 0.0` em `transparente` ou `cola=0`, até `0.38` em `cola=1`);
    - release base do estágio 2 do limiter dual-stage (`55 ms` a `135 ms` combinado com a pressão do ganho de LUFS).
  - Regras de validação (`Validacao.swift` + `master_estudio.cpp`): objeto vazio `{}` é válido (usa defaults do kit); chave desconhecida ou valor fora do enum/`[0, 1]` devolve erro com caminho `"master.<chave>"`.

#### 7 curvas espectrais do Match EQ adaptativo (6 bandas logarítmicas: 60 / 150 / 380 / 1100 / 3500 / 9500 Hz)
Valores alvo relativos à média das 6 bandas (em dB), com teto por banda de `±2,5 dB` (`±1,2 dB` em `transparente` para atuação ultrassuave) e 3 passadas `[0.45, 0.35, 0.25]`:

| Perfil | Sub (60 Hz) | Grave (150 Hz) | Médio-Grave (380 Hz) | Médios (1,1 kHz) | Presença (3,5 kHz) | Ar (9,5 kHz) |
|---|---:|---:|---:|---:|---:|---:|
| `house` | `+2.0` | `+1.2` | `-0.5` | `-0.2` | `-0.8` | `-1.7` |
| `rave` | `+2.6` | `+1.0` | `-1.1` | `-0.3` | `-0.4` | `-1.8` |
| `brazilian_bass` | `+3.0` | `+1.6` | `-1.0` | `-0.4` | `-0.9` | `-2.3` |
| `piano_house` | `+1.6` | `+1.0` | `-0.4` | `+0.1` | `-0.6` | `-1.7` |
| `funk` | `+3.2` | `+1.8` | `-1.0` | `-0.4` | `-1.2` | `-2.4` |
| `garage` | `+2.3` | `+1.3` | `-0.7` | `-0.1` | `-0.7` | `-2.1` |
| `transparente` | `+1.2` | `+0.7` | `-0.3` | `-0.1` | `-0.4` | `-1.1` |

*(Nota: `house` e `funk` mantêm exatamente os alvos já validados nos testes atuais; em `transparente`, além da curva mais neutra, o limite de correção cai para `±1,2 dB`.)*

#### Stereo Spread Mid/Side com busca binária contínua protegida por correlação
Substitui a lista discreta `{1.16, 1.12, ...}` em `aplicarSpreadMidSideSeguro` por:
1. Mono-maker de 4ª ordem abaixo de `120 Hz` no canal Side (sempre ativo — garante sub mono-compatível).
2. Separação de `sideAlto` acima de `250 Hz` (`Butterworth` 2ª ordem).
3. Se `largura > 0` e a correlação inicial (medida em `[0, fimMusical)` **e** no pior bloco de 2 s com energia relevante — *decisão minha: piso por janela evita esconder cancelamento de fase localizado num drop atrás de uma média global alta!*) estiver acima de `CORRELACAO_PISO_SEGURO` (`0,35`):
   - **8 iterações de busca binária** em `[1.0, fatorAlvo]` encontrando o maior fator `f` que mantém tanto a correlação global quanto o P10 das janelas de 2 s `>= 0,35` (precisão `< 0,002`!).
4. Se a correlação inicial já estiver `< 0,35`: busca binária em `[0.55, 1.0]` fechando suavemente o `sideAlto` até recuperar `>= 0,35`.
5. Compensação exata de RMS após o spread.

#### Diagnóstico, `render.json`, ferramentas LLM e `DiagnosticoDoRender` (decisão 2a do usuário)
- Quando `F-MASTER-ESTUDIO` está efetiva, `render.json` ganha a chave opcional `"master_estudio"` com `{ "perfil", "largura", "cola", "fator_spread", "correlacao_antes", "correlacao_depois", "ganhos_match_eq_db", "release_estagio2_ms", "reducao_pico_db" }` (sem a flag, a chave não aparece, preservando a Propriedade 27 byte a byte e sem alterar o schema de `metricas-v2.json`).
- **Propagação no Swift:**
  1. `ResultadoDoRender` (`MotorNativo+Render.swift`) decodifica `masterEstudio: RelatorioMasterEstudio?` diretamente do `render.json`.
  2. `MotorDasFerramentasV2` (`FerramentasDoMotor.swift`) acrescenta `masterEstudio: RelatorioMasterEstudio?` no retorno de `previa(...)` e `renderInteiro(...)` (com default `nil` para mocks existentes), permitindo que `previa_secoes` e `verificar_plano` incluam `"master_estudio"` na resposta JSON enviada ao Claude / Gemini quando a flag estiver ativa.
  3. `DiagnosticoDoRender` (`Diagnostico.swift`) aceita `masterEstudio: RelatorioMasterEstudio? = nil` (lido de `render.json` ao carregar o render no `EstudioStore`), expondo os valores de perfil, fator de spread, correlação antes/depois e ganhos do Match EQ no painel Diagnóstico.

---

### 5.2 Frente 2 — Micro-Quantização Vocal (`F-VOZ-MICRO-QUANT`) e Pitch Tracking Neural nos Chops (`F-CHOPS-PITCH-NEURAL`)

#### 2A. `F-VOZ-MICRO-QUANT` (C++20 puro, zero peso externo)
- **Registro da flag:** `id: "F-VOZ-MICRO-QUANT"`, `sintomas: [1]` (*vocal fora do tempo*), `buses: ["vocal", "master"]`, `altera_analise: false`, `estado: experimental`, `campos: []`.
- **Onde atua no `Renderizador`:** logo após o esticamento vocal (e antes de `F-SWING-VOCAL`, `tratarVocal` e `F-VOZ-ESTUDIO`), operando **apenas sobre o stem `vocal` seco**. Assim, se `F-SWING-VOCAL` também estiver ativa, a voz primeiro encaixa na grade reta e depois ganha o swing exato do arranjo — composição limpa sem dupla distorção!
- **Algoritmo determinístico (`Sources/RemixMotor/render/flags/voz_micro_quant.{hpp,cpp}`):**
  1. Processa **seção a seção** (apenas seções com `vocal == normal` ou `loop`; ignora `stutter` e `nenhum`, que já são fatiados na grade!).
  2. Dentro de cada seção, calcula o envelope de ataque vocal (`librosa::onset_strength` + `onset_detect` + `onset_backtrack` em mono 22.050 Hz, `hop = 256`, mesma primitiva já existente em `librosa/onset.hpp` e usada em `chops.cpp` e `metricas/v2/render.cpp`).
  3. Filtra apenas **ataques confiáveis** (força de onset acima de `0,25 × P95` da seção e separados por pelo menos `110 ms` — evita puxar sílabas coladas ou consoantes fracas).
  4. Para cada ataque detectado em `t_i`, encontra a **subdivisão de semicolcheia** mais próxima na grade reta do remix (`g_i`), com erro `e_i = g_i - t_i`:
     - Se `|e_i| <= 6 ms`: já está no tempo → deslocamento `0`.
     - Se `|e_i| > 45 ms`: provavelmente é síncope/antecipação intencional ou ataque de meio-tempo fora de captura → **não puxa** (`deslocamento = 0`, protege fraseado humano!).
     - Se `6 ms < |e_i| <= 45 ms`: aplica correção parcial suave `delta_i = clamp(0.65 * e_i, -25 ms, +25 ms)` (puxa 65% rumo à grade, teto rígido de `±25 ms`).
  5. **Time-stretching local com preservação de pitch via WSOLA (Waveform Similarity Overlap-Add):**
     - *Por que WSOLA em vez de varispeed/Catmull-Rom:* reamostragem temporal pura a `0,85–1,18×` dobraria o pitch vocal em até `±2,8` semitons; WSOLA altera apenas o tempo preservando 100% da afinação e dos formantes (`desvio de pitch < 0,15 semitom`, validado por teste!).
     - Insere pontos de ancoragem fixos (`delta = 0`) nas fronteiras da seção e nos vales de silêncio (`RMS < -36 dB` relativo) entre frases, e impõe restrição de razão local `0.85 <= dt_out / dt_in <= 1.18` para evitar compressão/expansão extrema.
     - Para cada intervalo entre duas âncoras/ataques consecutivos `[s_in, e_in] → [s_out, e_out]`, aplica **WSOLA determinístico em C++20** (grão de análise de `25 ms` com janela Hann, avanço de síntese de `12,5 ms` — 50% overlap — e busca de correlação cruzada normalizada numa janela de `±6 ms` ao redor da posição nominal, sincronizando o deslocamento entre os dois canais estéreo a partir do sinal mono para preservar imagem estéreo e fase!).
     - Em vales de silêncio puro, ajusta o comprimento diretamente sem custo de correlação; o comprimento final da seção é preservado exatamente amostra por amostra, com zero descontinuidade nas emendas.
  6. **Limiares calibráveis (`comum/calibraveis.hpp` + `limiares.json`):** `L-VOZ-QUANT-MAX-MS = 25.0`, `L-VOZ-QUANT-CAPTURA-MS = 45.0`, `L-VOZ-QUANT-FORCA = 0.65`.

#### 2B. `F-CHOPS-PITCH-NEURAL` (CoreML **SwiftF0** MIT + `BancoDeSilabas`, ABI 6 intacta)
- **Registro da flag:** `id: "F-CHOPS-PITCH-NEURAL"`, `sintomas: [2, 4]` (*desafinado*, *artefatos na voz*), `buses: ["chops", "master"]`, `altera_analise: false`, `estado: experimental`, `campos: []`.
- **Modelo aberto escolhido: `SwiftF0` (`lars76/swift-f0`, licença MIT, ~95K parâmetros):**
  - Conversor offline em `tools/conversao-coreml/converter_swift_f0.py` (usando o mesmo `.venv` de `tools/treino-bnns/.venv` + `coremltools 9.0`).
  - **Contrato CoreML (`swift-f0-fp32-v1.mlmodelc`, ~400 KB em FP32, `computeUnits = .cpuAndNeuralEngine` / `.cpuOnly` medido na conversão):**
    - Entrada: `audio` `Float32 [1, 160000]` (janela fixa de 10 s a 16.000 Hz mono — **ou** forma nativa verificada no checkpoint oficial do `swift-f0` na hora da conversão; o protocolo Swift `ModeloDePitchVocal` abstrai a forma exata).
    - Saídas: `pitch_hz` `Float32 [1, T]` e `confidence` `Float32 [1, T]` a hop fixo (`hop_ms` exato da arquitetura SwiftF0, tipicamente `16 ms` / `256` amostras a 16 kHz).
  - Descritor em `ModelosOpcionais.pitchVocal` (`identificadorDoPitchVocal = "swift-f0-fp32-v1"`), publicado em GitHub Releases (`modelos-v2`) com tamanho e SHA-256 exatos.
  - Fixture sintética minúscula (`Tests/Referencias/pitch-vocal/pitch-sintetico.mlmodelc`, < 6 KB) para todos os testes rodarem offline.
- **Execução em Swift (`Sources/RemixCore/Audio/AnalisadorDePitchCoreML.swift` + `CacheDePitchVocal.swift`):**
  - Converte `vocals.wav` para 16.000 Hz mono via `motor.converter` (`soxr HQ`), roda janelas deslizantes com pequena sobreposição (descartando bordas como em `AnalisadorDeGradeCoreML`) e produz um objeto compacto `PitchVocalNeural`:
    ```json
    "f0_vocal": {
      "modelo": "swift-f0-fp32-v1-a1b2c3d4e5f6",
      "taxa_hz": 16000,
      "hop_amostras": 256,
      "f0_hz": [0.0, 220.4, 221.1, ...],
      "confianca": [0.08, 0.94, 0.96, ...]
    }
    ```
    *(Nota de tamanho: uma música de 3,5 min a `hop = 256` / 16 kHz tem ~13.125 quadros → `f0_hz` arredondado a 1 casa decimal + `confianca` a 2 casas dá ~150 KB em JSON, trivial para `detalhes.json` em cache!)*
  - Cache sidecar isolado `<chave_vocal>_<assinatura>_pitch-vocal.json` em `pastaDeDetalhes` (chaveado pelo SHA do `vocals.wav` + identificador do modelo — se o usuário trocar para o vocal refinado do Mel-Band RoFormer, o cache invalida automaticamente!).
  - O `Pipeline` só calcula `f0_vocal` quando `F-CHOPS-PITCH-NEURAL` está ligada (e o modelo está instalado), mesclando em `detalhes` antes do render **e** das prévias do agente (`prepararV2`).
- **Consumo no C++ (`chops/chops.cpp` + `render/flags/chops_pitch_neural.{hpp,cpp}`):**
  - Se `F-CHOPS-PITCH-NEURAL` está ligada mas `detalhes.f0_vocal` está ausente: flag sai com o aviso `"Flag F-CHOPS-PITCH-NEURAL ignorada: pesos do modelo de pitch vocal não instalados."` (ou `"a análise não tem os detalhes"`).
  - Quando presente, `BancoDeSilabas::extrair(fonte)` substitui a passagem `librosa::pyin` pelo fatiamento direto de `detalhes.f0_vocal` nos quadros da sílaba (`confianca >= 0.65` e `65 Hz <= f0 <= 1200 Hz`, exigindo `fracaoValida >= 0.55`):
    - Mantém a checagem de estabilidade (`instabilidade <= 0.6` semitons) e dispensa o fallback frágil de oitava `f0/2, f0, 2*f0` quando a confiança mediana do SwiftF0 for `>= 0.85` (mantendo a verificação harmônica apenas na zona de confiança `0.65...0.85`).
    - Também aceita sílabas levemente mais curtas ou suaves que o `pYIN` perdia, aumentando a variedade e a precisão de afinação dos `chops`!

---

### 5.3 Frente 3 — Separação em 2º Estágio (*Mel-Band RoFormer* + *DrumSep*) e `F-BATERIA-PECAS`

#### 3A. Refino Vocal em 2º Estágio (`RefinadorVocalCoreML` — *Mel-Band RoFormer* MIT)
- **Modelo aberto escolhido:** `ZFTurbo` / `KimberleyJensen` **Mel-Band RoFormer Vocals** (`model_vocals_mel_band_roformer_sdr_8.42.ckpt` ou variante MIT equivalente em `ZFTurbo/Music-Source-Separation-Training`, ~33M parâmetros, 44,1 kHz estéreo).
- **Conversor offline (`tools/conversao-coreml/converter_roformer.py`):**
  - Aplica a mesma técnica verificada no REA (`MAMLStemSplitter`) e no nosso `converter_htdemucs.py`: substitui `torch.stft` / `torch.istft` complexos por convoluções 1D reais com base de Fourier janelada + desliga `mha.fastpath`, exportando em FP16 (`melband-roformer-vocals-fp16-v1.mlmodelc.zip`, ~70–90 MB) com validação contra o PyTorch na música inteira (`SDR >= 30 dB` entre CoreML e PyTorch nos mesmos blocos).
  - **Contrato CoreML (`ModeloDeRefinoVocal`):** entrada `mix` `Float32 [1, 2, L]` (tamanho de janela nativo do checkpoint, ex.: `352800` ≈ 8 s a 44,1 kHz) → saída `vocals` `Float32 | Float16 [1, 2, L]`.
  - **Reconstrução do residual (`other`):** além de gravar o `vocals.wav` ultra-limpo, calcula `instrumental_roformer = mix - vocals_roformer` e, para preservar compatibilidade com os 4 stems (`drums`, `bass`, `other`, `vocals`), atualiza `other.wav = clip(mix - vocals_roformer - drums_htdemucs - bass_htdemucs)` (ou mantém `drums` e `bass` do HTDemucs e limpa o vazamento vocal de `other.wav` por projeção/subtração protegida por piso de energia — *decisão validada por medida de SDR/escuta na conversão!*).
- **Cache isolado e política de falha sem modelo:**
  - Grava em `~/Library/Caches/RemixStudio/stems/htdemucs-roformer/<chave>/` (novo `OrigemDeStems.htdemucsRoformer` e `TipoDeSeparador.demucsCoreMLPro = "htdemucs-roformer"`), **sem sobrescrever** `stems/htdemucs-coreml/<chave>/` nem `stems/htdemucs-cpp/<chave>/`.
  - **Política de modelo ausente (mesma regra rígida do `.demucsCoreML`):** se `.demucsCoreMLPro` estiver selecionado e **qualquer um** dos dois modelos (`htdemucs-4s-fp16-v1` ou `melband-roformer-vocals-fp16-v1`) não estiver instalado, `Pipeline.obterStems` falha imediatamente com `ErroDoPipeline.separacaoCoreMLIndisponivel` (ou erro dedicado indicando exatamente qual modelo falta) — nunca fazendo fallback silencioso para `htdemucs-cpp` nem gravando vocal não refinado dentro do cache `htdemucs-roformer/`.
- **Segurança de memória:** mesma pré-checagem `SeparacaoEmBlocos.conferirMemoria` via `vm_statistics64` + 80% RAM antes de abrir o `MLModel` (orçamento declarado `600 MB` + buffers de áudio), liberando o `HTDemucs` da memória **antes** de carregar o `Mel-Band RoFormer` (nunca os dois modelos grandes em RAM ao mesmo tempo!).

#### 3B. Drum Splitter (`DivisorDeBateriaCoreML` — *DrumSep* Hybrid-Demucs MIT)
- **Modelo aberto escolhido:** **`inagoy/drumsep`** (arquitetura **Hybrid-Demucs** treinada sobre stem de bateria, licença **MIT**, 4 sub-stems: `kick`, `snare`, `toms`, `cymbals` — onde `cymbals` cobre hi-hats + pratos/crash/ride).
- **Conversor offline (`tools/conversao-coreml/converter_drumsep.py`):**
  - Reutiliza diretamente a infraestrutura de STFT/iSTFT real de `converter_htdemucs.py`!
  - **Contrato CoreML (`drumsep-4s-fp16-v1.mlmodelc.zip`, ~110 MB, FP16 na CPU como o HTDemucs):**
    - Entrada: `drums` `Float32 [1, 2, 343980]` (7,8 s a 44,1 kHz estéreo — exatamente o `ModeloDeSeparacaoCoreML` já pronto!).
    - Saída: `stems` `Float32 | Float16 [1, 4, 2, 343980]` na ordem fixa `[kick, snare, toms, cymbals]`.
  - **Orquestração e armazenamento unificado (incluindo `.stemsProntos`):**
    - Roda **logo após `obterStems`** (antes de `resumoParaLLM`, `prepararV2` e do render) sempre que `F-BATERIA-PECAS` estiver em `opcoes.flags`, `drums.wav` existir e `drumsep-4s-fp16-v1` estiver instalado.
    - Grava os 4 sub-stems atomicamente num cache dedicado `~/Library/Caches/RemixStudio/stems/drumsep/<chave_do_drums_wav>/` (chaveado por `chaveDaMusica(drums.wav)` via `GerenciadorDeCaches.pastaSubStemsDeBateria(chaveDoDrums:)`), funcionando de forma uniforme para `htdemucs-cpp`, `htdemucs-coreml`, `htdemucs-roformer` **e** `.stemsProntos` sem jamais modificar `projeto/stems/`.
    - `StemsEncontrados` passa a carregar `pastaSubStemsDeBateria: URL?` e incluir `"drums_kick"`, `"drums_snare"`, `"drums_toms"`, `"drums_cymbals"` em `disponiveis` assim que o cache estiver populado.

#### 3C. Peças Isoladas da Bateria Original no Plano (`F-BATERIA-PECAS`, ABI 7)
- **Registro da flag:** `id: "F-BATERIA-PECAS"`, `sintomas: [3, 5]` (*grave embolado*, *arranjo repetitivo*), `buses: ["bateria", "master"]`, `altera_analise: false`, `estado: experimental`, `camposDoPlano: ["bateria_pecas"]`.
- **Campo opcional por seção (`secoes[].bateria_pecas`):**
  ```json
  {
    "nome": "drop_1",
    "compassos": 16,
    "fonte": "S3",
    "bateria_pecas": ["snare", "cymbals"],
    "kick": "x...x...x...x..."
  }
  ```
  - Aceita lista **não vazia e sem duplicatas** com elementos no enum fechado `["kick", "snare", "toms", "cymbals"]`.
  - **Validação, `obter_schema_plano` e interação com `bateria_original`:**
    - `validarPlano` valida sintaxe + existência de `fonte` (nunca dá erro duro por ausência dos sub-stems `drums_*`, para preservar portabilidade do plano e permitir que o motor emita o aviso padrão quando o DrumSep não está instalado); se uma seção trouxer `bateria_pecas` junto com `bateria_original: true`, emite **aviso** informando que `bateria_pecas` prevalece quando `F-BATERIA-PECAS` estiver ativa.
    - `obter_schema_plano` expõe `bateria_pecas` no schema da seção somente quando `F-BATERIA-PECAS` está nas flags **e** os 4 sub-stems (`drums_kick`, `drums_snare`, `drums_toms`, `drums_cymbals`) constam em `stems` (evitando que Claude/Gemini escrevam `bateria_pecas` quando o DrumSep não foi instalado).
    - Funciona **mesmo com `bateria_original: false`** (caso principal: puxar só `["cymbals"]` ou `["snare", "cymbals"]` sem ligar o kick original).
    - **Pré-requisito e degradação:** quando `F-BATERIA-PECAS` está ligada, mas os sub-stems de bateria não existem (`stems.bateria_pecas` todos `NULL`), a flag sai com o aviso `"Flag F-BATERIA-PECAS ignorada: sub-stems da bateria (Drum Splitter) não instalados."` e o campo `bateria_pecas` ganha o aviso padrão de campo ignorado (sem quebrar o render!).
- **Fronteira C (ABI 7 — `include/remix_motor.h`):**
  - `rm_versao_abi()` sobe de `6` para `7`.
  - `RMStemsDoRender` ganha:
    ```c
    const RMAudio *bateria_pecas[4]; // kick, snare, toms, cymbals (opcionais, 44.100 Hz estéreo, ABI 7)
    ```
  - No `Renderizador` (`renderizador.cpp`), para cada seção com `bateria_pecas` ativo:
    - Combina em memória os sub-stems pedidos (`kick`, `snare`, `toms`, `cymbals`) da seção `fonte` (ou estica cada sub-stem usando o **mesmo cache de compassos esticados** do `MotorNativo` chaveado por `id` do stem!), soma no bus `bateriaOriginal` da seção e aplica o mesmo balanço/tratamento de `somarABateriaOriginal` (sem incluir sub-grave do `kick` original quando `"kick"` não foi pedido!).
  - **Visibilidade para o agente (`SchemaDoFormato2` + `inspecionar_analise` + `Validacao`):**
    - `Stems.disponiveis()` passa a reportar `"drums_kick"`, `"drums_snare"`, `"drums_toms"`, `"drums_cymbals"` quando presentes.
    - `obter_schema_plano` expõe `bateria_pecas` na seção quando `F-BATERIA-PECAS` está ativa **e** os 4 sub-stems existem em `stems`.
    - `Pipeline` carrega os 4 sub-stems em `StemsDoRender` apenas quando `F-BATERIA-PECAS` está nas flags do job (economia de RAM quando a flag não está em uso!).

---

## 6. Estratégia de testes e portões de qualidade

Todos os testes seguem o ciclo vermelho → verde com mutantes temporários nas invariantes críticas, mantendo 100% da suíte `swift test` offline (via fixtures sintéticas em `Tests/Referencias/`):

| Frente | Suítes novas / atualizadas | Invariantes e provas |
|---|---|---|
| **Frente 1** | `MasterEstudioTests` (`RemixMotorTests`), `MasterDoPlanoTests`, `FerramentasDoMotorTests`, `DiagnosticoTests` (`RemixCoreTests`), `SemFlagsTests` (Prop. 27), `IsolamentoDasFlagsTests` (Prop. 28), `FormatoDoPlanoTests` (Prop. 29) | Sem `F-MASTER-ESTUDIO`, `plano.master` dá render bit a bit idêntico + aviso de campo ignorado; os 7 perfis produzem assinaturas espectrais distintas e coerentes; busca binária de spread nunca derruba correlação abaixo de `0,35` (nem em sinal parcialmente fora de fase); `cola` escala compressor + release de forma monotônica; `true_peak <= -1.0 dBTP` em todos os perfis; `master_estudio` aparece em `render.json`, `previa_secoes`, `verificar_plano` e `DiagnosticoDoRender` apenas com a flag ligada (e `metricas-v2.json` não muda). |
| **Frente 2** | `VozMicroQuantTests` (`RemixMotorTests`), `ChopsPitchNeuralTests` (`RemixMotorTests`), `AnalisadorDePitchCoreMLTests` (`RemixCoreTests`), `PitchVocalNoPipelineTests` (`RemixCoreTests`) | Sinal vocal sintético (seno/harmônicos com envelope de sílabas) com ataques deslocados em `+20 ms` / `-18 ms` reduz erro mediano `voz_ataques_atraso_ms` em ≥ 50% com `F-VOZ-MICRO-QUANT`, mantendo **desvio de pitch `< 0,15` semitom** (provando WSOLA vs. varispeed), sem cliques (`V-EMENDAS` preservado), sem puxar síncopes `> 45 ms`, e compondo limpo com `F-SWING-VOCAL`; `SwiftF0` sintético em CoreML grava e relê cache `f0_vocal`, `BancoDeSilabas` afina sílaba com erro `< 10 cents` usando `f0_vocal` neural e degrada com aviso sem pesos. |
| **Frente 3** | `BateriaPecasTests` (`RemixMotorTests`), `BateriaPecasDoPlanoTests` (`RemixCoreTests`), `RefinadorVocalCoreMLTests` (`RemixCoreTests`), `DivisorDeBateriaCoreMLTests` (`RemixCoreTests`), `ModelosReaisTests` (`REMIX_MODELOS_REAIS`) | Com sub-stems sintéticos de frequências distintas (`kick=60 Hz`, `snare=400 Hz`, `toms=180 Hz`, `cymbals=8 kHz`), `bateria_pecas: ["cymbals"]` inclui exclusivamente energia em 8 kHz (zero vazamento de 60 Hz no sub!), nunca dobra `drums.wav` inteiro, e degrada com aviso sem sub-stems; `RefinadorVocalCoreML` e `DivisorDeBateriaCoreML` conferem RAM antes de abrir modelo, gravam atomicamente em cache isolado e cancelam limpo; `ModelosReaisTests` valida `SwiftF0`, `Mel-Band RoFormer` e `DrumSep` reais contra PyTorch (`SDR >= 30 dB` / F0 `<= 15 cents`). |

---

## 7. Sequenciamento em fases e paradas de validação

1. **Fase 1 — Frente 1 (`F-MASTER-ESTUDIO` v2 + `plano.master` + exposição no LLM/Diagnóstico)**
   - *Zero peso externo, C++20 + Swift puro, ABI 6 intacta.*
   - *Parada 1:* escuta direta dos renders de `plano.master` (`rave` vs `house` vs `transparente`) em *Power Trip* e *Guess*, conferindo os valores de `master_estudio` no Diagnóstico e no retorno do Claude.
2. **Fase 2 — Frente 2 (`F-VOZ-MICRO-QUANT` WSOLA + `F-CHOPS-PITCH-NEURAL` / *SwiftF0*)**
   - *ABI 6 intacta; conversão MIT rápida de `SwiftF0` (~400 KB) + publicação.*
   - *Parada 2:* medição de `voz_ataques_atraso_ms` antes/depois + escuta direta da naturalidade vocal e da afinação dos `chops` (ex.: `break` e `drop_2b` da v2 de *Power Trip*).
3. **Fase 3 — Frente 3 (`Mel-Band RoFormer` + `DrumSep` + `F-BATERIA-PECAS`, ABI 7)**
   - *Conversão dos 2 checkpoints MIT em `tools/conversao-coreml/`, publicação na release `modelos-v2` do GitHub Releases, e `RMStemsDoRender` ABI 7 (sem alterar o subsistema de A/B).*
   - *Parada 3:* escuta direta comparando limpeza vocal (`HTDemucs` vs `HTDemucs + Mel-Band RoFormer`) e teste real com Claude usando `bateria_pecas: ["snare", "cymbals"]` em um remix completo.

---

## 8. O que fica com quem constrói

- Calibração fina dos 6 alvos de dB das novas curvas (`rave`, `brazilian_bass`, `piano_house`, `garage`, `transparente`) a partir de faixas de referência e ajuste auditivo na Parada 1.
- Escolha do limiar exato de silêncio e da suavização das âncoras de warping em `voz_micro_quant.cpp` (respeitando o teto `±25 ms` e zero regressão em `V-EMENDAS`).
- Verificação na conversão real do `Mel-Band RoFormer` e `SwiftF0` da melhor `MLComputeUnits` (`.cpuOnly` vs `.cpuAndNeuralEngine` vs `.all`) por benchmark em Apple Silicon, seguindo o mesmo critério usado no HTDemucs e no Beat This!.
- Detalhes internos da fórmula de reconstrução do residual `other.wav` após o refino vocal (subtração direta vs. mascaramento suave para evitar cancelamento de fase nos pratos/sintes), validados por SDR contra PyTorch e escuta.
- Texto exato dos exemplos nas skills `loudness-e-dinamica`, `voz-esticada-e-artefatos` e `tempo-e-groove` (mantendo o `manifesto.json` de SHA-256 sincronizado).

---

## 9. Decisões fechadas (usuário + propostas do autor)

### Decisões confirmadas pelo usuário (10/12/2026)
1. **Frente 1 (1A + 2a):** `plano.master` declarativo no Formato 2 (`perfil`, `largura`, `cola`) atrás de `F-MASTER-ESTUDIO`, com 7 perfis de gênero, Stereo Spread contínuo protegido por correlação, macro acoplada, e `master_estudio` exposto no `render.json`, nas ferramentas do Claude/Gemini (`previa_secoes` / `verificar_plano`) e no `DiagnosticoDoRender`.
2. **Frente 2 (2A):** duas flags independentes — `F-VOZ-MICRO-QUANT` (C++20) e `F-CHOPS-PITCH-NEURAL` (*SwiftF0* CoreML MIT).
3. **Frente 3 (3A + 1b):** 2º estágio vocal com *Mel-Band RoFormer* (MIT) + *DrumSep* Hybrid-Demucs (MIT, 4 peças) + `F-BATERIA-PECAS` permitindo ao plano/Claude usar peças isoladas da bateria original (`kick`, `snare`, `toms`, `cymbals`); **sem** alterar `PreparoAB` / `VersoesAB` (testes A/B formais fora de escopo).
4. **Ordem de execução:** Frente 1 → Frente 2 → Frente 3.

### Decisões técnicas minhas (para conferir na leitura)
1. **WSOLA em C++20 no `F-VOZ-MICRO-QUANT` (correção do *builder check*):** em vez de varispeed Catmull-Rom (que dobraria o pitch em até ±2,8 semitons), usar WSOLA estéreo sincronizado (grão 25 ms, overlap 50%, busca ±6 ms, âncoras em silêncio) garantindo desvio de pitch `< 0,15` semitom antes do `F-SWING-VOCAL`, com janela de captura `[6 ms, 45 ms]`, força `65%` e teto `±25 ms`.
2. **Cache dedicado do DrumSep e execução antecipada (`eager`) pós-`obterStems`:** os 4 sub-stems ficam em `stems/drumsep/<chave_do_drums_wav>/` (funcionando igual para todos os separadores e `.stemsProntos`, sem tocar em `projeto/stems/`), e `obter_schema_plano` só expõe `bateria_pecas` quando `F-BATERIA-PECAS` está ligada **e** os sub-stems existem.
3. **Falha explícita sem fallback silencioso no `.demucsCoreMLPro`:** se faltar o `HTDemucs` ou o `Mel-Band RoFormer`, `obterStems` falha com `ErroDoPipeline.separacaoCoreMLIndisponivel` para nunca contaminar o cache `stems/htdemucs-roformer/<chave>/`.
4. **Manter ABI 6 nas Frentes 1 e 2 e subir para ABI 7 apenas na Frente 3** (`RMStemsDoRender.bateria_pecas[4]`) — evita I/O em disco dentro de `rm_renderizar` e preserva paridade com `samples[4]`.
5. **Guarda de correlação em janelas de 2 s (P10) além da correlação global** no `F-MASTER-ESTUDIO` v2 — protege drops largos contra cancelamento localizado de fase em mono.
6. **Liberar o `HTDemucs` da memória antes de abrir o `Mel-Band RoFormer` ou o `DrumSep`** e publicar os 3 novos `.mlmodelc.zip` na release `modelos-v2` do GitHub Releases (mantendo `modelos-v1` imutável).
