# Fusão Nativa do AutoMix ao RemixStudio — Design Mestre

Data: 2026-12-20
Status: Implementado e verificado (Fases 1–7)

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
