# Fusão Nativa do AutoMix ao RemixStudio — Design Mestre

Data: 2026-12-20
Status: Implementado (Fases 1–7), com a revisão de escopo de 2026-12-20 (seção 5), que prevalece sobre as seções anteriores onde divergem

## 1. Objetivo

Eliminar **100% do Python de runtime** do `/Users/thiagosouza/automix` e incorporar as capacidades de DJ Set / AutoMix nativamente na stack do `/Users/thiagosouza/remix-llm`:

- **`RemixMotor` (C++20, ABI C v10+)**: DSP de DJ em tempo real/offline, warping por rampa de andamento (`TempoRamp`), alinhamento sub-milissegundo de kick, efeitos DJ sincronizados ao BPM, waveform RGB 3-bandas, análise multi-faixa (SSM/Foote, loops, perfis espectrais por batida), otimizador DDSP zero-shot analítico (Adam sobre curvas de 64 pontos × 12 canais) e renderizador multi-deck `v2`.
- **`RemixCore` (Swift 6)**: domínio AutoMix (`BeatGrid`, `TempoRamp`, Camelot/Tonnetz/TIV/ERB, `MixPlan` JSON + YAML), `AppleMusicAnalyzer` (`MusicUnderstanding`) in-process, reuso de separadores e analisadores CoreML existentes (HTDemucs, Beat This!, RoFormer, DrumSep), planejador `v2` (Held-Karp / 2-opt, janelas, gramática de 11 estilos, mashups vocais, edição com undo/redo), `StyleLearner` Bradley-Terry em Swift puro + `Accelerate`, `MixAuditor` determinístico, Compositor e Revisor LLM sobre `SessaoAgenticaV2` (Gemini v2 / Meta / Claude Code + MCP + skills DJ no RAG) e engines `AVAudioEngine` (`DJConsoleEngine`, `StudioAudioEngine`).
- **`RemixStudio` (SwiftUI)**: experiência unificada com dois tipos de projeto na barra lateral — **Remix** (faixa única, 100% retrocompatível com `projeto.json` existentes) e **Set / AutoMix** (multi-faixa) — com ponte direta **"Enviar remix para um Set…"**.

## 2. Decisões Arquiteturais Fechadas

1. **Zero Python em runtime**: nenhum servidor FastAPI, nenhum subprocesso Python, nenhuma dependência de PyTorch, SciPy, Numba ou `google-antigravity`.
2. **Motor DJ único `v2`**: o motor legado `v1` do `automix` é descartado.
3. **Aprendizado de estilo sem PyTorch**: a `TransitionPolicyNet` de CLI é descartada; o aprendizado contínuo a partir de votos A/B, edições manuais e revisões de IA usa o modelo convexo **Bradley-Terry com penalidade L2** (`StyleLearner`) em Swift 6 + `Accelerate`.
4. **DDSP zero-shot nativo em C++20**: `DifferentiableDJMixer` + `PsychoacousticMixLoss` + Adam são implementados analiticamente em C++20 no `RemixMotor`, preservando a matemática das curvas contínuas sobre envelopes de 3 bandas.
5. **Análise e áudio in-process**: `AppleMusicAnalyzer` (`MusicUnderstanding`) deixa de rodar como CLI separada (`AutoMixAnalyzer`) e `DJConsoleEngine`/`StudioAudioEngine` deixam de depender de HTTP/FastAPI.
6. **Agentes LLM unificados**: o Revisor e o Compositor DJ reutilizam `SessaoAgenticaV2`, `ServidorMCPLocal`, Keychain, RAG on-device e orçamento já existentes no `RemixCore`.

## 3. Fluxo de Projetos Unificados

- **Projeto `.remix` (faixa única)**: mantém integralmente o comportamento e o schema de `projeto.json` atuais (sem migração destrutiva). Ganha a ação **"Enviar remix para um Set…"**, que importa o WAV renderizado (e metadados de análise disponíveis) em um projeto `.set`.
- **Projeto `.set` (AutoMix multi-faixa)**: abre as telas nativas portadas do `AutoMixStudio` sob o tema e `Ajustes` do `RemixStudio`: Biblioteca, Mix (timeline, transições, detalhes de faixa, editor de curvas, A/B), Console DJ (dual-deck), Roda de Camelot, FX Lab, Roteiro (JSON/YAML) e Exportar, mais o dock de transporte.

## 4. Plano em 7 Fases Incrementais

Cada fase deve compilar e passar `swift test` antes de avançar.

### Fase 1 — Domínio AutoMix + DSP DJ C++20 + ABI v10
- **C++20 (`Sources/RemixMotor/automix/` e `ponte/automix_dsp.cpp`)**:
  - `tempo_ramp.{hpp,cpp}`: `BeatGrid` e `TempoRamp` (`constant`, `linear`, `s_curve` exata via substituição de Weierstrass).
  - `crossover.{hpp,cpp}`: isolador EQ 3 bandas Linkwitz-Riley LR4 + compensação All-Pass Butterworth 2ª ordem.
  - `svf.{hpp,cpp}`: filtro Cytomic TPT-SVF e filtro bipolar DJ Color FX (LPF/HPF logarítmico).
  - `stretch.{hpp,cpp}`: `time_stretch_constant`, `warp_to_tempo_ramp` via `CRubberBand`, `estimate_alignment_lag`, `refine_kick_phase` (`< 150 Hz` + envelope RMS 2 ms + NCC).
  - `dj_effects.{hpp,cpp}`: os 15 efeitos DJ beat-synced (`filter_sweep`, `echo_out`, `reverb_wash`, `beat_repeat`, `vinyl_brake`, `flanger`, `eq_kill`, `backspin`, `trans_gate`, `phaser`, `noise_riser`, `spiral_echo`, `bitcrush`, `slip_roll`, `sub_drop`), `render_loop_clip`, `apply_effect_clip`, `apply_track_effects` e `compute_waveform_rgb`.
- **ABI v10 (`include/remix_motor.h`, `ponte/motor.cpp`)**: funções `rm_automix_eq_3bandas`, `rm_automix_filtro_svf`, `rm_automix_efeito_dj`, `rm_automix_warp_rampa`, `rm_automix_alinhar_kick`, `rm_automix_waveform_rgb`.
- **Swift 6 (`Sources/RemixCore/AutoMix/Domain/` e `Motor/MotorNativo+AutoMixDSP.swift`)**: `BeatGrid`, `TempoRamp`, `Harmony` (Camelot/Tonnetz/TIV/ERB), `AutoMixTrackAnalysis`, `MixPlan`, `SetMath`, `MixPlanYAML` (parser/serializador YAML puro sem dependências externas) e ponte Swift para as 6 funções da ABI v10.
- **Testes**: `AutoMixDSPTests` e `AutoMixDomainTests` verificando invariantes numéricos e acústicos (LR4 < 0,01 dB, estabilidade SVF, 15 efeitos, quadratura Simpson de `TempoRamp`, lag sintético de kick, round-trip JSON/YAML).

### Fase 2 — Análise Multi-Faixa + DDSP Zero-Shot C++20
- Perfis espectrais por batida, matriz de auto-similaridade (SSM) + novidade de Foote, detecção de seções/drops/risers/cues e candidatos de loop em C++20.
- Otimizador DDSP zero-shot analítico (`DifferentiableDJMixer` + `PsychoacousticMixLoss` + Adam) em C++20.
- Integração de `AppleMusicAnalyzer` (`MusicUnderstanding`) in-process e reuso dos separadores/grade CoreML já presentes no `RemixCore`.

### Fase 3 — Planejador Engine v2 + Mashup + `StyleLearner`
- Sequenciador em grafo (Held-Karp DP até 12 faixas; 2-opt acima disso).
- Serviço de janelas/cues, gramática dos 11 estilos, mashups vocais por stems, edição incremental com undo/redo.
- `StyleLearner` (Bradley-Terry com penalidade L2) em Swift 6 + `Accelerate`.

### Fase 4 — Renderizador Multi-Deck v2 + Exportação + Auditoria
- Render de transição isolada (`WindowRender`), render de set completo e prévia das viradas reaproveitando `BrickwallLimiter` True-Peak 4× e medição EBU R128 do `RemixMotor`.
- Exportação WAV/AIFF/M4A e painel diagnóstico espectral nativo.
- `MixAuditor` determinístico e testes de conformidade acústica/estrutural I1–I13.

### Fase 5 — Compositor e Revisor LLM Unificados
- Ferramentas DJ registradas sobre `SessaoAgenticaV2` (Gemini v2, Meta, Claude Code + `ServidorMCPLocal`).
- Revisão em cópia com revisão pendente (controle de conflito sem sobrescrever edições manuais) e histórico persistente.
- Novas skills de DJ/transições indexadas no RAG híbrido on-device (`SQLite3 FTS5 + vDSP`).

### Fase 6 — Interface Nativa Unificada + Console DJ + Ponte Remix → Set
- Suporte a projetos `.remix` e `.set` na barra lateral e persistência do `RemixStudio`.
- `DJConsoleEngine` e `StudioAudioEngine` (`AVAudioEngine`) em Swift 6.
- Port completo das views do `AutoMixStudio` para `Sources/RemixStudio/Views/AutoMix/` usando `AutoMixStore` in-process.
- Ação **"Enviar remix para um Set…"** nos projetos `.remix`.

### Fase 7 — Verificação Ponta-a-Ponta e Documentação
- `swift build` e `swift test` completos com zero regressões.
- Atualização de `README.md`, `CHANGELOG.md` e documentação de ABI/skills.

## 5. Revisão de escopo (2026-12-20)

Depois do port, uma auditoria mostrou que parte do que veio do AutoMix original duplicava ferramentas mais fortes do remix-llm ou não tinha
uso, e que vários reusos descritos acima não estavam no código. Esta revisão vale sobre as decisões 3 a 6 e as fases 1, 2, 3 e 5.

### Retirado

- **Aprendizado de máquina próprio**: o otimizador DDSP (C++ e ponte), as funções `rm_automix_otimizar_ddsp` e `rm_automix_avaliar_curvas`
  e o `StyleLearner` (Bradley-Terry), junto com o painel de votos A/B. As curvas saem da gramática dos estilos; o refino fica com o Revisor DJ.
- **`AppleMusicAnalyzer`** e a estimativa de tom própria (`KeyEstimation`): o tom, as seções e os compassos vêm da análise do motor; a grade,
  do Beat This!.
- **Roteiro YAML** (`MixPlanYAML`, `mix.yaml`): a aba Roteiro mostra e aplica o plano em JSON.
- **Campos só do Python**: segmentos de tom, confiança do tom, `analysis_backend`, fronteiras de frase e ritmo da Apple na análise, e o
  seletor de motor (`engine`) no plano. As chaves continuam em snake_case, como o resto do que o remix-llm grava em disco.
- **Pontes Swift sem uso**: `separarBandaLR4` e `aplicarFiltroSVF` (com os desvios do C que só elas usavam). O código C++ por trás, que o render
  usa, fica; a ABI continua na v10, ainda não publicada.

### Reuso efetivo

- **Análise** (`Pipeline.insumosDaFaixaDoSet`): análise do motor com o `CacheDeAnalise`, grade neural com o `CacheDaGradeNeural` e stems de
  `obterStems` (com consentimento para baixar pesos) ou do cache, com os caches compartilhados com os remixes. A grade do set divide cada
  compasso em 4 tempos; uma faixa sem compassos falha em vez de cair numa grade de 120 BPM.
- **Stems no render**: as transições com stems recebem o vocal e o instrumental (o stem `instrumental` ou a soma dos outros) do cache.
- **Revisor e Compositor DJ**: rodam sobre `ConversaGeminiV2` e `ConversaMetaV2`, a camada abaixo da `SessaoAgenticaV2` (que é ligada ao
  fluxo do plano de remix), com modelos de `CatalogoGemini` / `CatalogoMeta`, chave só do Keychain, `OrcamentoV2` / `ConsumoDoOrcamento`,
  `SanitizadorDeChave` e um RAG local (`ServicoRAGLocal`) com o conhecimento de DJ de `Recursos/Prompts/conhecimento_dj.md`, separado do
  catálogo de skills do planejador de remix.
- **Exportação WAV** pelo gravador do motor (`MotorNativo.gravarWAV`).

### Mantido de propósito

- **`rm_automix_masterizar`**: o `remix::masterizar` fixa o teto em −1 dBFS, aplica compressor de barramento e não tem fade-in; a master do set
  já reusa `BrickwallLimiter`, LUFS e true peak do motor.
- **Rubber Band de taxa variável** em `automix/stretch.cpp`: o `timeStretch` compartilhado só aceita fator constante (que o AutoMix já usa nos
  trechos constantes); as rampas de andamento precisam do modo de tempo real com razão por bloco.
- **Operações de `DeckStrip`** (recorte, ganho, envelope, mixagem): a ABI do motor não tem essas primitivas.

### Fora desta revisão

- **Claude Code + `ServidorMCPLocal` para o Revisor DJ**: as ferramentas DJ ainda não estão no servidor MCP; fica como trabalho futuro.

## 6. Andamento da fusão em um motor só (etapas 1 a 3, ABI v11)

Decisões de 2026-12-20: a ABI sobe para v11; a prévia em tempo real pode ser aproximada; o `~/automix` sai por inteiro ao fim.

- **Etapa 1, feita.** `GoldenRendersTests` guarda o golden de remix, set, transição e set com cortes e loops, e o contrato da timeline.
- **Etapa 2, feita no motor, faltando a UI.** A timeline e o render do set são C++ (`automix/timeline.cpp`, `automix/set_render.cpp`).
  `rm_automix_masterizar` saiu (a seção 5 o mantinha; agora a master do set é `master_set`, que reusa `master::ganhoLinear`,
  `master::multiplicar` e o `BrickwallLimiter`). `AutoMixRendererV2` e `DeckAudioOps` ficaram como fachadas até o
  `AutoMixStore.swift` chamar `MotorNativo.renderizarSet`.
- **Etapa 3, parcial.** Unificados: `lr4_sos`, `reamostrar_curva`, `mono_mix`, ganhos da master. Fica para depois: trocar o limitador
  do `master_set` (75 ms / 3 ms) pelo `master::limitar` (80 ms / 5 ms), o que muda o som; e usar o `render_loop_clip` (com modos) no lugar
  do loop simples do render do set.
- **Etapa 4, feita.** `automix/tempo_real.cpp` (`rm_tr_*`) é o console de dois decks em tempo real. `DJConsoleEngine` usa só o
  `AVAudioSourceNode` sobre ele. Limites: o pitch é varispeed (muda o tom junto), o EQ suaviza por bloco de até 2048 quadros, e a prévia
  das viradas (transição renderizada) ainda toca o WAV pelo `StudioAudioEngine`. O console não foi testado com alto-falante, só com
  render fora do tempo real (`TempoRealTests`).
- **Etapa 5, feita.** O laço das sessões de DJ é `SessaoAgenticaV2.conduzirFerramentas`. As ferramentas DJ já saem pelo `ServidorMCPLocal`
  (`SessaoDJDoClaudeCode`), agora com teste próprio. O conhecimento de DJ é a skill `mixagem-de-set-dj` (bundle 0.7.0): o planejador de
  remix passa a ver essa skill no resumo do catálogo, mas a descrição diz que ela é só para sessões de Set. A seção 5 ("Fora desta revisão"
  e "separado do catálogo de skills") ficou superada por esta etapa. Limite: o laço do remix (`executar`) e o de ferramentas simples ainda
  são dois métodos; juntá-los pede abstrair o contexto, o estado e o verificador do plano de remix.
