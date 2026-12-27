# remix-llm (RemixStudio)

App nativo para macOS (Apple Silicon) que cria remixes combinando **planejamento por LLM ou regras** com um **motor determinístico em C++20**. O LLM atua como produtor musical: inspeciona a análise da faixa, consulta skills técnicas, monta e revisa um plano declarativo em JSON (Formato 2) e valida prévias pelo verificador objetivo — mas nunca toca no áudio diretamente. O remix junta a voz, os stems originais e Apple Loops; nada é sintetizado. Sem chave de API, o planejador por regras gera o plano 100% offline.

```text
música (MP3, WAV, AIFF…)
   │  separação       htdemucs-cpp (GGML/CPU) · SeparadorCoreML (HTDemucs 4s FP16) · SeparadorCoreMLPro (2 estágios, + Mel-Band RoFormer) · DrumSep (bateria em 4 peças) · stems prontos
   ▼
   │  análise         grade, BPM, tom, seções, acordes, voz e letra alinhada + detalhes (Viterbi, Smart Tempo, Beat This! CoreML, Whisper on-device)
   ▼
   │  planejamento    Gemini v2 (Interactions API) · Meta (Responses API) · Claude Code e Codex (MCP local) · Gemini clássico · Regras (8 estilos)
   │                  ↳ 17 skills com SHA-256 · RAG híbrido on-device (SQLite3 FTS5 + Accelerate vDSP)
   ▼
   │  qualidade       validação estática · lint musical · verificador (portões duros/suaves + reparos)
   ▼
   │  render C++20    perfil único + 23 flags, 20 sempre ligadas no app (voz/master de estúdio, loops do Catálogo, BNNS TCN, reverb FDN, compressor de estúdio…)
   ▼
remix.wav · stems do remix · MIDI · master Atmos ADM BWF (atmos_adm.wav) · metricas-v2.json · verificador.json · sessões A/B e ABX às cegas
```

### Modo Set / AutoMix Nativo (ABI v16, zero Python)

Além dos projetos **Remix** (faixa única, `projeto.json` retrocompatível), o `RemixStudio` inclui projetos **Set / AutoMix** (multi-faixa, armazenados em `~/Library/Application Support/RemixStudio/Sets/<uuid>/`) com ponte direta **"Enviar remix para um Set…"** no player do remix:

- **DSP DJ em C++20 (`RemixMotor`, ABI v16):** `TempoRamp` (`constant`/`linear`/`s_curve`), EQ de 3 bandas (crossover LR4 + AP2), DJ Color Filter (Cytomic TPT-SVF), warp por rampa (`CRubberBand`), alinhamento de kick (`< 150 Hz`), 15 efeitos DJ beat-synced, waveform RGB, perfil espectral por batida e masterização do set (`EBU R128` + `BrickwallLimiter` True-Peak 4×).
- **Análise com as ferramentas do remix-llm:** cada faixa do set usa a análise do motor (tom, seções, compassos), a grade neural *Beat This!* e os stems dos separadores do app, com os mesmos caches dos remixes (`Pipeline.insumosDaFaixaDoSet`). Sobre isso, o AutoMix acha drops, risers, cues, loops e highlights.
- **Planejador `v2` (Swift 6):** sequenciador Held-Karp (≤ 12) + 2-opt/Or-opt (> 12), gramática dos 11 estilos, mashups vocais (com stems) e `MixPlanEditor` + undo/redo.
- **Render, Exportação e Auditoria:** `MotorNativo.renderizarTransicao` e `MotorNativo.renderizarSet` (timeline e áudio no C++), `AutoMixExporter` (WAV 16/24-bit, AIFF 24-bit, M4A AAC + tracklist), `MixAuditor` determinístico para o plano e `AuditoriaDoRender` para o áudio pronto: o motor mede a batida, as emendas, o volume e o grave do render contra as faixas originais, e os defeitos aparecem na aba Mix e vão para o Revisor (`audit_mix` e `check_render`).
- **Planejador do set:** como na Direção do remix, a folha **Montar Set** escolhe quem monta (Automático, Gemini v2 com modelo e raciocínio, Meta com o modelo de Ajustes, ou Claude Code e Codex com modelo e esforço na própria folha) e aceita uma Direção em texto livre. As regras montam o set base e o modelo o refaz pelas ferramentas de DJ; o resultado entra com desfazer, e se o modelo falhar fica o set das regras.
- **Set autônomo:** o modelo que monta ou revisa o set cria remixes sozinho quando uma faixa não casa (com um pedido próprio ou escrevendo o plano com as ferramentas do remix), escolhe as flags, troca faixas da biblioteca e põe loops do Catálogo sobre as transições (`MixPlan.layers`). Desliga em **Montar Set ▸ Deixar o modelo criar remixes**.
- **Ajudantes do set:** ao montar o set, o modelo pode chamar até 3 ajudantes ao mesmo tempo, que são outras sessões dele: o **Remixador** faz um remix, **Transições** propõe mudanças em passagens e o **Crítico** compara o set com a Direção. Só o modelo principal muda o set. Todos dividem um limite de chamadas (160 por montagem, em **Ajustes ▸ Qualidade**), e **Set ▸ Faixas ▸ Ajudantes** mostra e cancela cada um. Desliga em **Deixar o modelo chamar ajudantes**.
- **Revisor e Compositor DJ e UI Nativa:** `AutoMixReviewerService` com o planejador e o modelo do set (Gemini v2, Meta, Claude Code ou Codex; chave do Keychain e orçamento de Ajustes), numa cópia do plano com detecção de conflito e histórico JSON/MD; `DJConsoleEngine` dual-deck e `StudioAudioEngine` 100% `AVAudioEngine` in-process (abas Faixas, Mix, Harmonia, Decks e FX).

As ferramentas de DJ conferem campos obrigatórios, tipos, listas e opções antes de editar a cópia. Índices começam em zero e precisam ser inteiros. O ajuste de pitch segue a faixa do editor, de −2 a +2 semitons. Para remover um loop, envie somente `transition_index` e `deck`. Para defini-lo, informe também `at_beat` e `length_beats` juntos. A primeira chamada válida de `propose_plan` encerra o lote. Quando o plano muda, renderize novamente para exportar o áudio e a tracklist da nova versão: os tempos da tracklist vêm sempre do render.

O tom de cada faixa vale nela inteira, no solo e nas transições. Os loops de saída (`deck` A) e de entrada (`deck` B) repetem dentro da transição, os mashups vocais usam o mesmo trecho e o mesmo tom do deck, e os efeitos de uma faixa entram no render.

Quando três transições seguidas teriam o mesmo estilo, o AutoMix tenta variar a terceira. Ele considera os oito estilos anteriores e o estilo seguinte, preserva as escolhas explícitas e os mashups e deixa o modo sutil como está.

Com as duas faixas analisadas, o DJ pode chamar `suggest_transitions(index)` para comparar alternativas sem editar o set. Cada opção inclui a nota da transição, os efeitos e os argumentos de `update_transition`. As opções mantêm os cues e a duração e precisam alcançar pelo menos a nota atual na auditoria. A lista fica vazia quando a passagem usa stems ou loops, ou quando nenhuma troca atende às restrições musicais.

## Requisitos

- Mac com **Apple Silicon** e **macOS 27** ou superior (`Package.swift` exige `.macOS("27.0")`).
- **Swift 6.2+** (modo Swift 6, C++20 e GNU11; testado com Xcode / Command Line Tools no macOS 27).
- **Offline-first:** rede é necessária apenas para:
  1. baixar `swift-property-based` e `WhisperKit` (0.13.1, pinado exato) no primeiro build;
  2. baixar os pesos de separação/modelos opcionais e o modelo Whisper de transcrição da letra (sempre com confirmação explícita; os pacotes das releases são conferidos por tamanho + SHA-256);
  3. chamadas ao Gemini, à Meta Model API, ao Claude Code ou ao Codex quando um planejador por LLM estiver selecionado.

## Construir, testar e rodar

```bash
cd macos/RemixStudio
swift build            # compila RemixMotor (C++20), RemixCore e o app RemixStudio
swift test             # executa RemixMotorTests e RemixCoreTests
swift run RemixStudio  # abre o app nativo em SwiftUI
swift run -c release RemixStudio  # o mesmo, com o Swift otimizado: o indicado para usar o app no dia a dia
```

Se o SwiftPM falhar ao ler o `Package.swift` por estar rodando dentro de outro sandbox de terminal, acrescente `--disable-sandbox` ao `swift build` e ao `swift test`.

### Fixtures e variáveis de teste

- `macos/RemixStudio/Tests/Referencias/`: fixtures versionadas (incluindo modelos CoreML/BNNS sintéticos e tolerâncias em `manifesto.json`).
- `.stems/referencias/`: referências de músicas reais, fora do git. Suítes que dependem dela ficam puladas se a pasta não existir (`REMIX_REFERENCIAS_LOCAIS` aponta para outro caminho).

Algumas suítes são habilitadas explicitamente por variável de ambiente:

| Variável | O que habilita |
|---|---|
| `REMIX_TESTES_LENTOS=1` | separação real com pesos e testes longos do motor |
| `REMIX_MEDIR=1` | medição de tempo e memória (sem asserções rígidas) |
| `REMIX_MODELOS_REAIS=<pasta>` | `ModelosReaisTests`: valida Beat This! e HTDemucs CoreML reais contra referências |
| `REMIX_AUDICAO=1` | preparo de sessões de audição no armazém do app |
| `REMIX_AB_FLAGS=1` | preparo em lote de sessões A/B de aprovação das flags |
| `REMIX_TESTE_GEMINI=1` | testes integrados reais com a API do Gemini (consome créditos) |
| `REMIX_TESTE_CLAUDE=1` | testes integrados reais via CLI `claude` + `ServidorMCPLocal` (`REMIX_TESTE_CLAUDE_MODELO` escolhe o modelo) |
| `REMIX_TESTE_CODEX=1` | testes integrados reais via CLI `codex` + `ServidorMCPLocal`, com o GPT-6.3 Astra (gastam a cota da assinatura do ChatGPT) |
| `REMIX_TESTE_JUIZ_LOCAL=1` | `swift test --filter JuizDoClaudeCodeTests` exercita o modelo local da Apple com uma frase sintética e o Claude simulado. Requer Apple Intelligence disponível no Mac e não consome créditos. |
| `REMIX_Q1_PARTE2=1` | geração dos planos/renders da linha de base Q1 no armazém real |
| `REMIX_TESTE_META=1` | testes integrados reais com a Meta Model API (consome créditos) |
| `REMIX_TESTE_FALA=1` | avaliação de transcrição com fala sintetizada (confere WER ≤ 0,5) |
| `REMIX_TESTE_LETRA=1` | avaliação da letra real (`REMIX_LETRA_PASTA` com `vocals.wav` e `letra.txt`; `REMIX_LETRA_IDIOMA` escolhe o idioma) |

## Pesos e modelos opcionais

Todos os pesos são gerenciados por [`GerenciadorDePesos`](macos/RemixStudio/Sources/RemixCore/Audio/GerenciadorDePesos.swift) e [`ModelosOpcionais`](macos/RemixStudio/Sources/RemixCore/Audio/ModelosOpcionais.swift) — conferidos por tamanho exato e SHA-256 antes de irem para `~/Library/Application Support/RemixStudio/Modelos/`. Nenhum modelo opcional é baixado automaticamente; sem o arquivo local, o recurso correspondente degrada com aviso claro no log e no `render.json`.

Os pacotes CoreML/BNNS estão publicados nas releases [**`modelos-v1`**](https://github.com/thethiago27/remix-llm/releases/tag/modelos-v1), [`modelos-v2`](https://github.com/thethiago27/remix-llm/releases/tag/modelos-v2), [`modelos-v3`](https://github.com/thethiago27/remix-llm/releases/tag/modelos-v3), [`modelos-v4`](https://github.com/thethiago27/remix-llm/releases/tag/modelos-v4) e [`modelos-v5`](https://github.com/thethiago27/remix-llm/releases/tag/modelos-v5) do GitHub Releases deste repositório:

| Recurso | Arquivo | Tamanho | Origem | Pasta extraída | SHA-256 |
|---|---|---:|---|---|---|
| Separação nativa (`htdemucs-cpp`) | `ggml-model-htdemucs-4s-f16.bin` | 84 MB | Hugging Face (`Retrobear/demucs.cpp`) | arquivo único | `72b17c42…0064` |
| Separação CoreML (`SeparadorCoreML`) | [`htdemucs-4s-fp16-v1.mlmodelc.zip`](https://github.com/thethiago27/remix-llm/releases/download/modelos-v1/htdemucs-4s-fp16-v1.mlmodelc.zip) | 110,3 MB | GitHub Releases `modelos-v1` | `htdemucs-4s-fp16-v1.mlmodelc` | `e3c7ec13…06a2` |
| Grade/downbeat neural (`F-GRADE-NEURAL`) | [`beat-this-final-fp32-v1.mlmodelc.zip`](https://github.com/thethiago27/remix-llm/releases/download/modelos-v5/beat-this-final-fp32-v1.mlmodelc.zip) | 75,4 MB | GitHub Releases `modelos-v5` | `beat-this-final-fp32-v1.mlmodelc` | `6b5740d5…9c0b` |
| Grade/downbeat neural, reserva | [`beat-this-small-fp32-v1.mlmodelc.zip`](https://github.com/thethiago27/remix-llm/releases/download/modelos-v1/beat-this-small-fp32-v1.mlmodelc.zip) | 8,0 MB | GitHub Releases `modelos-v1` | `beat-this-small-fp32-v1.mlmodelc` | `c4617932…2cca` |
| Saturação neural BNNS (`F-SAT-NEURAL`, contratos v1/v2) | [`sat-bnns-v1.mlmodelc.zip`](https://github.com/thethiago27/remix-llm/releases/download/modelos-v1/sat-bnns-v1.mlmodelc.zip) | 426 KB | GitHub Releases `modelos-v1` | `sat-bnns-v1` (`calor`, `fita`, `clube`) | `c0ac3ca4…003d` |
| Pitch vocal neural (`F-CHOPS-PITCH-NEURAL`) | [`swift-f0-fp32-v1.mlmodelc.zip`](https://github.com/thethiago27/remix-llm/releases/download/modelos-v2/swift-f0-fp32-v1.mlmodelc.zip) | 121 KB | GitHub Releases `modelos-v2` | `swift-f0-fp32-v1.mlmodelc` | `b57b0e4f…023e` |
| Refino vocal (`SeparadorCoreMLPro`, 2º estágio, na GPU) | [`melband-roformer-vocals-gpu-v2.mlmodelc.zip`](https://github.com/thethiago27/remix-llm/releases/download/modelos-v5/melband-roformer-vocals-gpu-v2.mlmodelc.zip) | 71,6 MB | GitHub Releases `modelos-v5` | `melband-roformer-vocals-gpu-v2.mlmodelc` | `7c46fcf7…8250` |
| Refino vocal, reserva (na CPU) | [`melband-roformer-vocals-fp16-v1.mlmodelc.zip`](https://github.com/thethiago27/remix-llm/releases/download/modelos-v2/melband-roformer-vocals-fp16-v1.mlmodelc.zip) | 65,3 MB | GitHub Releases `modelos-v2` | `melband-roformer-vocals-fp16-v1.mlmodelc` | `b8a67d35…1015` |
| Divisão da bateria em peças (`F-BATERIA-PECAS`) | [`drumsep-4s-fp16-v1.mlmodelc.zip`](https://github.com/thethiago27/remix-llm/releases/download/modelos-v2/drumsep-4s-fp16-v1.mlmodelc.zip) | 185,3 MB | GitHub Releases `modelos-v2` | `drumsep-4s-fp16-v1.mlmodelc` | `efc4fdeb…07a1` |
| Diretor espacial Atmos | [`espacial-atmos-v1.mlmodelc.zip`](https://github.com/thethiago27/remix-llm/releases/download/modelos-v3/espacial-atmos-v1.mlmodelc.zip) | 320 KB | GitHub Releases `modelos-v3` | `espacial-atmos-v1.mlmodelc` | `25ef3ca7…d2fc` |

O Beat This! final e o RoFormer v2 são os que o app usa. Quem ainda não os tem na pasta fica com os de reserva, se instalados: o `small` e o v1.

Os scripts reprodutíveis (em Python/PyTorch/`coremltools`, licença MIT, **fora do build do SwiftPM**) ficam em [`tools/conversao-coreml/`](tools/conversao-coreml/README.md) (conversão do HTDemucs FP16, do Beat This! FP32, do SwiftF0, do Mel-Band RoFormer e do DrumSep para CoreML + gerador de fixtures sintéticas), [`tools/treino-bnns/`](tools/treino-bnns/README.md) (treinamento e exportação das redes causais da `F-SAT-NEURAL` para o `Accelerate BNNS Graph`: TCN v1 overlap-save legada sob `--v1` e WaveNet v2 stateful streaming como padrão) e [`tools/treino-espacial/`](tools/treino-espacial/README.md) (treinamento do diretor espacial Atmos e exportação para CoreML).

Fora das releases, o modelo de transcrição da letra — **Whisper medium** (~1,5 GB, via WhisperKit/CoreML, com detecção automática de idioma) — é baixado sob confirmação em **Ajustes ▸ Modelos** e fica em `~/Library/Application Support/RemixStudio/Modelos/whisper/`. Sem ele, a letra fica só pela colagem manual (ver [Letra da música](#letra-da-música)).

## Motor de áudio e flags (`RemixMotor`)

O motor em C++20 (fronteira C em [`remix_motor.h`](macos/RemixStudio/Sources/RemixMotor/include/remix_motor.h), **ABI v17**) opera em **perfil único**: renderizar **sem flags** reproduz bit a bit a linha de base histórica (garantido por testes de propriedade com impressões SHA-256). Cada evolução de DSP ou análise entra isolada atrás de uma `FlagDoMotor` registrada em [`catalogo.cpp`](macos/RemixStudio/Sources/RemixMotor/render/flags/catalogo.cpp), começando como `experimental`. Das 22 do catálogo atual, 19 estão no estado `padrao_do_v2`: todo job do app sai com elas, sem escolha na tela, e as flags gravadas em projetos antigos não valem mais. A `F-ESTICAR-NA-GRADE`, a `F-SAT-NEURAL-V3` e a `F-VOZ-MICRO-QUANT` são `experimental` e ficam desligadas: a primeira espera o A/B, a segunda espera pesos treinados com pares reais, e a terceira desfazia o fraseado do cantor.

### Catálogo atual (23 flags)

| Grupo | Flags | O que fazem |
|---|---|---|
| **Grave, dinâmica e masterização** | `F-MASTER-DINAMICO`, `F-MASTER-ESTUDIO`, `F-FX-SEM-SUB`, `F-BREQUE-COM-CAUDA`, `F-SAT-NEURAL`, `F-SAT-NEURAL-V3` (experimental), `F-REVERB-ESTUDIO`, `F-COMP-ESTUDIO` | Compressão/limiting dinâmico, cadeia de masterização de estúdio (mono-maker 4ª ordem, EQ mid/side, cola e true peak; com `F-COMP-ESTUDIO`, a cola multibanda usa o compressor de estúdio), limpeza de sub em FX, breques com cauda (`breque`), saturação causal em `Accelerate BNNS Graph` (`saturacao`: `calor`, `fita`, `clube`; contrato v1 overlap-save ou v2 stateful streaming autodetectado, `bypass_below_hz` opcional LR4 preserva o sub e DC blocker de 5 Hz nos modelos v2; a `F-SAT-NEURAL-V3` depende dela e troca só os pesos, pelos do pacote local `sat-bnns-v3`, ainda não publicado), reverb FDN (Feedback Delay Network) no lugar do Freeverb nos buses vocal, chops, sintes, fx e master (campo `reverb` da raiz, com presets musicais por bus) e compressores de estúdio Opto/VCA/FET no lugar do compressor comum nos buses bateria, chops, vocal e master; a cadeia de master de estúdio lê o campo `master` da raiz do plano |
| **Voz, esticamento e chops** | `F-VOZ-POR-SECAO`, `F-VOZ-ESTUDIO`, `F-VOZ-MICRO-QUANT` (experimental), `F-SWING-VOCAL`, `F-CHOPS-LIMITE`, `F-CHOPS-PITCH-NEURAL`, `F-ESTICAR-CONTINUO`, `F-ESTICAR-NA-GRADE` (experimental) | Cadeia vocal de estúdio (de-esser adaptativo, presença, ar e controle dinâmico), ganho/tratamento vocal por seção, micro-quantização rítmica dos ataques vocais sobre a grade reta (WSOLA em C++20, sem mudar afinação nem formantes), swing na voz, limites seguros de transposição em chops, pitch neural (SwiftF0) na seleção e afinação de sílabas em chops sem erros de oitava, esticamento contínuo no Rubber Band (sempre o motor R3) e, com a `F-ESTICAR-NA-GRADE`, esse esticamento e o dos loops sem se afastar da grade |
| **Análise, tempo e harmonia** | `F-GRADE-NEURAL`, `F-TOM-CONFIANCA`, `F-AFINACAO-REFERENCIA` | Grade/downbeat neural *Beat This!*, confiança/desempate de tom e compensação de afinação A4 |
| **Arranjo** | `F-PALETA-2`, `F-BATERIA-PECAS`, `F-SONS-DO-CATALOGO`, `F-INSTRUMENTOS` | O kit `rock` e os efeitos `parada_de_fita`, `eco_no_vocal` e `gate_ritmico`; peças isoladas da bateria original por seção (`secoes[].bateria_pecas`: kick, snare, toms, cymbals via DrumSep); os loops do Catálogo de Sons (`secoes[].loops`); e os músicos do app (`secoes[].instrumentos`), que compõem nos acordes da seção e são sintetizados pelo motor (por enquanto, o baixo) |

## Dolby Atmos (ADM BWF)

O master pode ser exportado em Dolby Atmos ADM BWF (RF64, 48 kHz, 24 bits, 22 canais: bed 7.1.2 + 12 objetos) a partir dos buses do render, em [`Sources/RemixCore/Espacial/`](macos/RemixStudio/Sources/RemixCore/Espacial): features espaciais por batida, diretor que posiciona os objetos — rede CoreML `espacial-atmos-v1` (release `modelos-v3`) ou, sem o modelo instalado, palco determinístico de fallback com aviso — guarda física, cena e exportador em duas passadas por blocos (sem guardar o master inteiro na memória), com medição de loudness e true peak no fold-down e validação do ADM gerado.

Cada exportação grava três arquivos: `atmos_adm.wav` (o ADM BWF, com os chunks `<axml>` e `chna`), `atmos.json` (relatório: modelo usado, métricas espaciais — desmascaramento vocal, desequilíbrio L/R, altura e distância por objeto — e resumo por seção) e `atmos_features.bin` (sidecar com as entradas do diretor e as fronteiras das batidas, para ajuste fino).

O condicionamento espacial vem do campo `espacial` do plano, na raiz (com override por seção, chave a chave; sem ele, o do `kit`). Ele não entra no JSON que vai ao motor: só a exportação Atmos o lê, então o render estéreo não muda.

O diretor é treinado em [`tools/treino-espacial/`](tools/treino-espacial/README.md) (PyTorch, MIT, fora do SwiftPM), que também confere o ADM gerado pelo app contra o palco refeito do sidecar (`adm_ref.py --conferir`). Variáveis de teste: `REMIX_ESPACIAL_MODELO` (roda a conferência do diretor com o modelo real) e `REMIX_ESPACIAL_COPIAR_PARA` (copia o master gerado no teste para a pasta da conferência).

## Planejador agêntico (v2), MCP local, Skills e RAG on-device

O `RemixCore` suporta 6 modos de planejamento (`TipoDePlanejador`):

- **`automatico`**: usa Gemini quando há chave no Keychain; caso contrário, cai nas regras locais.
- **`gemini-v2`**: produtor agêntico pela **Interactions API** do Gemini (`gemini-4-hydrogen` por padrão), com instruções modulares (`ConstrutorDeInstrucoes`), orçamento por sessão (`OrcamentoV2`), delta compacto entre versões do plano (`DeltaDoPlano`), detecção de leituras duplicadas sem avanço (`DetectorDeLeituraSemAvanco`), auditoria de conteúdo carregado (`AuditoriaDeExecucao`) e juiz local (`JuizDeRespostaOnDevice`).
- **`claude-code`**: executa a CLI `claude` conectada ao **`ServidorMCPLocal`** (servidor HTTP MCP in-process do próprio app), expondo as mesmas ferramentas do produtor v2 sem enviar o áudio a terceiros. O modelo é escolhido na tela: Opus, Sonnet, Haiku ou Fable na versão mais recente que o `claude` instalado conhece, uma versão fixa ou qualquer ID `claude-…`, com o esforço de raciocínio.
- **`codex`**: o mesmo pela CLI `codex`, com o login do ChatGPT (a sessão gasta a cota da assinatura; uma chave de API é recusada). O padrão é o **GPT-6.3 Astra** com esforço `high`; a lista tem os outros modelos, e qualquer ID `gpt-…` vale. A sessão não tem terminal, web nem escrita de arquivos. O que foi conferido na CLI está em [`docs/spikes-codex.md`](docs/spikes-codex.md).
- **`meta`**: produtor agêntico pela **Meta Model API** (Responses API stateless com `store: false` e replay criptografado de raciocínio): planejamento principal com `muse-wonder-1.0` e revisão pós-verificador com `muse-ember-1.1` por padrão (catálogo com `muse-ember-1.0`, esforço de raciocínio configurável para cada papel), reusando a mesma infraestrutura v2 de skills, ferramentas locais, RAG on-device, letra alinhada, orçamento e juiz anti-alucinação. Chave no Keychain (`RemixStudio.Meta`, ou `MODEL_API_KEY`/`META_API_KEY` do ambiente e do `.env`).
- **`gemini`**: planejador clássico com loop de validação/crítica.
- **`regras`**: gerador determinístico offline para 8 estilos (`house`, `brazilian_bass`, `piano_house`, `big_room`, `funk`, `garage`, `pop`, `synth_pop`).

Os presets de regras escolhem os loops com o mesmo ranqueador do `buscar_sons`: o segundo build e o último drop trocam de loop quando há outro que sirva. Onde nenhum loop combina, tocam os stems originais. O **Automático** usa o Gemini v2, porque o Gemini clássico não busca loops e só trabalha com a voz, os chops e os stems.

### Juiz local no planejamento e na revisão de remixes

Quando Claude Code, Codex, Gemini v2 ou Meta encerram uma sessão sem registrar um plano válido, o app confere se a resposta alega que o plano foi salvo ou se o modelo recusou o pedido por falta de uma ferramenta que o estúdio oferece. O juiz verifica expressões conhecidas e, se precisar, consulta o [Foundation Models da Apple](https://developer.apple.com/documentation/foundationmodels/generating-content-and-performing-tasks-with-foundation-models) no Mac. Só o texto da resposta vai para o juiz. Se o modelo estiver indisponível ou demorar demais, continuam valendo as regras locais.

No Claude Code e no Codex, o juiz pode pedir **uma correção por sessão** se ainda houver orçamento de modelo e de ferramentas. Como a [CLI roda sem persistência](https://code.claude.com/docs/en/cli-reference), o app abre uma nova rodada com o pedido original, a orientação de correção e o saldo da sessão. O log mostra o motivo e o `sessao-llm.jsonl` registra o evento `juiz`. O plano precisa passar pela validação de `registrar_plano` como de costume.

### Ferramentas do produtor (`FerramentasV2`)

| Ferramenta | Papel |
|---|---|
| `obter_schema_plano` | devolve o schema JSON do Formato 2 adaptado às flags ativas |
| `carregar_skill` | carrega uma das 17 skills musicais (ou referência específica) com rastreio por SHA-256 |
| `buscar_conhecimento` | busca híbrida local (vetorial `vDSP` + FTS5 BM25, offline) em skills, evidências, exemplos, limiares e flags sem gastar orçamento de `carregar_skill` |
| `inspecionar_analise` | consulta aspectos da análise e `detalhes.json` (seções, harmonia/Viterbi, confiança, grade, voz, baixo) |
| `ler_letra` | devolve a letra alinhada por seção da original (origem, idioma, confiança, fração ancorada, Ganchos e seções sem letra) ou as linhas da letra colada sem tempos; sem letra no job, recusa com aviso e o planejamento segue sem ela |
| `lint_musical` | aponta conflitos musicais e estruturais no plano antes do render |
| `registrar_plano` | valida atomicamente, registra nova versão e retorna delta de lint/plano |
| `previa_secoes` | renderiza prévias curtas no motor e devolve métricas v2 por seção |
| `verificar_plano` | roda o `Verificador` completo (portões duros/suaves + dívida normalizada) |
| `ouvir_previa` *(experimental, desligada por padrão)* | envia trecho curto da prévia ao Gemini; vereditos são só informativos e nunca decidem aprovação |

Nas sessões de remix do Gemini v2 e da Meta, o app prepara as instruções e as declarações das ferramentas uma vez por sessão. Cada envio inclui o contexto exigido pelo provedor. O Gemini mantém uma lista de entradas, com o histórico completo em modo local ou apenas as pendências quando o servidor guarda a conversa. A Meta recebe apenas ferramentas de texto. Quando o Gemini recusa áudio, o app remove os trechos do histórico e refaz as instruções e declarações sem áudio. Para medir o processamento local com 12 turnos simulados, rode `REMIX_MEDIR=1 swift test --filter contextoEstavel` em `macos/RemixStudio`.

### Skills e RAG híbrido on-device

- **17 skills musicais** embarcadas em `Sources/RemixCore/Recursos/Skills/` (`fluxo-do-produtor`, `forma-e-fraseado`, `tempo-e-groove`, `harmonia-e-afinacao`, `grave-808-e-kick`, `espaco-da-voz`, `voz-esticada-e-artefatos`, `tensao-e-drop`, `efeitos-e-transicoes`, `loudness-e-dinamica`, `house-e-vertentes`, `funk-de-baile`, `punk-rock`, `pop`, `synth-pop`, `camadas-e-loops`, `mixagem-de-set-dj`), acompanhadas de `limiares.json` calibrável e `manifesto.json`.
- **RAG on-device ativo no pipeline** (`Sources/RemixCore/Qualidade/RAG/`): motor híbrido 100% local combinando **SQLite3 FTS5 (BM25)** + busca vetorial acelerada por **`Accelerate vDSP`** (`vDSP_dotpr`) com fusão ponderada (vetorial 50%, BM25 40%, tags 10%) e banco persistente em `~/Library/Caches/RemixStudio/rag/conhecimento.sqlite` (reindexado só quando mudam o SHA-256 do corpus, o codificador ou o schema do banco; um arquivo de schema antigo é recriado ao abrir). No início de cada sessão (`gemini-v2`, `claude-code` e `meta`), o `Pipeline` injeta automaticamente os trechos mais relevantes para o pedido, análise, flags e portões do verificador no prompt do agente, além de expor a ferramenta `buscar_conhecimento` sob demanda (incluindo via `ServidorMCPLocal`).

## Letra da música

A etapa da letra roda na análise e no planejamento: transcreve o vocal separado, escolhe o idioma (automático ou fixo no seletor) e alinha as palavras às seções e à grade, produzindo a **Letra Alinhada** por seção — com Ganchos, palavras incertas, confiança média e fração ancorada.

- **Transcrição on-device (padrão Whisper):** o `TranscritorWhisper` (WhisperKit/CoreML, medium) é o transcritor padrão do `Pipeline` e detecta o idioma sozinho; o `SpeechTranscriber` da Apple implementa o mesmo protocolo `TranscritorDeVoz` como alternativa. Nenhum áudio vai à rede.
- **Letra colada:** no painel **Letra** da Tela de Análise, dá para colar, editar ou remover a letra oficial (até 20.000 caracteres); o alinhador ancora as linhas coladas nas palavras transcritas e, sem transcrição, devolve as linhas sem tempos.
- **Entrega ao planejador:** a letra entra nas sessões v2 (`gemini-v2`, `claude-code`, `codex` e `meta`) pela ferramenta `ler_letra` e por um resumo gravado na versão do plano; a chave em **Ajustes ▸ Qualidade** liga/desliga esse envio (ligada por padrão).
- **Degradação sem erro:** sem modelo baixado, sem vocal ou sem idioma decidido, o job segue sem letra (só com a colada, se houver), com aviso no log — nunca falha por causa da letra. Transcrições e decisões de idioma ficam em cache na pasta de detalhes (`~/Library/Caches/RemixStudio/detalhes/`), com chave pela assinatura da voz separada.

Especificação e tarefas em [`.kiro/specs/letra-da-musica/`](.kiro/specs/letra-da-musica/).

## Qualidade, Diagnóstico e Teste A/B

- **Métricas v2** (`metricas-v2.json`): Momentary (0,4 s) e Short-term (3 s) LUFS, True Peak sobreamostrado 4×, LRA (EBU Tech 3342), PLR, redução de ganho do limiter, dono do grave (kick + 808 abaixo de 120 Hz), SMR da voz (1,6–4 kHz), queda nas emendas, ataques da voz contra a grade, choque harmônico por compasso e impacto do drop.
- **Verificador e reparos** (`verificador.json`): portões duros (`V-NAO-FINITO`, `V-COMPRIMENTO`, `V-PICO`, `V-TRUE-PEAK`, `V-VOZ-AUSENTE`) e portões suaves calibrados em `limiares.json`, com laço opcional de até 2 rodadas de reparo determinístico (só aceita rodadas que reduzam estritamente a dívida).
- **Teste A/B e ABX às cegas** (**Qualidade ▸ Teste A/B…**, `⇧⌘B`): renderiza e iguala loudness automaticamente, embaralha ensaios com `PCG64`, inclui controles e calcula significância binomial para validar flags, separadores e planejadores pelo ouvido.

## Como usar

1. Crie um remix (**Arquivo ▸ Novo remix**, `⌘N`) e solte uma música nele (ou **Arquivo ▸ Abrir música…**, `⌘O`). Para um set, use **Arquivo ▸ Novo set** (`⇧⌘N`) ou solte várias músicas na lista lateral. **Arquivo ▸ Remixar várias músicas…** cria um remix para cada uma, com a mesma direção, e põe todos na fila.
2. No **Preparo**, escreva o pedido (ou escolha um dos chips de estilo) e o planejador (**Automático**, **Gemini**, **Gemini v2**, **Claude**, **GPT**, **Meta** ou **Regras**), com o modelo e o esforço quando houver. Em **Saída**, escolha o que exportar junto, se quer verificar o render e o **Preview parcial** de seções.
3. **Projeto ▸ Gerar remix completo** (`⌘R`) executa separação, análise, planejamento, verificação e render. Também há etapas avulsas: **Só analisar**, **Só planejar** e **Renderizar** (`⇧⌘R`). **Cancelar** é `⌘.`.
4. Ouça o remix e troque entre ele e a original (`⇧⌘O`); o **Histórico de renders** guarda as versões. No **inspetor** (`⌥⌘I`) ficam o plano em JSON e o diagnóstico (métricas v2, lint, verificador e registro da sessão). **Ajuda ▸ Skills…** mostra as skills.
5. Para mexer no arranjo, passe a janela para o modo **Editor** (o seletor **Remix | Editor** da barra ou `⌥⌘E`):
   - **Biblioteca** (`⌥⌘B`): busca, filtra e toca os loops e as batidas, no original, no BPM e tom do remix ou por cima dele. Arraste para a timeline ou use **Adicionar** e **Trocar**. Um loop que não cabe no BPM aparece apagado, com o motivo.
   - **Timeline**: arraste loops e seções, puxe as bordas para mudar a entrada, a saída e o tamanho, e use o menu de contexto para o resto. Tudo fica preso ao compasso, e `⌘Z` desfaz um gesto por vez.
   - **Ouvir seção** (`⌥⌘P`) renderiza só a seção escolhida, com as edições, sem criar versão. O volume da prévia pode diferir do final, porque o nível automático sai só do trecho.
   - **Mixer**: os volumes vão para o plano e valem no remix; mudo e solo são só para escutar.
   - **Chat** (`⌥⌘J`), no inspetor: peça uma mudança ou um loop. O modelo responde com uma proposta, e nada entra no plano antes de **Aplicar**. Cada mensagem gasta a cota do provedor escolhido; o áudio não é enviado.
   - **Salvar versão** (`⌘S`) guarda o plano, e **Renderizar** (`⇧⌘R`) refaz o remix com ele.
6. **Arquivo ▸ Exportar** grava o remix em WAV, o **Remix para DJ** (WAV com BPM e tom nas tags e XML do Rekordbox), MIDI, stems, Dolby Atmos e o plano em JSON.

Enquanto um projeto tem job na fila ou rodando, os arquivos dele não podem ser trocados nem apagados. Trocar a música de um projeto que usa stems prontos tira os stems da anterior, que ficam em `stems-anteriores/`, na pasta do projeto.

### Ajustes

- **Gemini**: chave no Keychain (`RemixStudio.Gemini`, com importação de `.env`), modelo padrão (`gemini-4-hydrogen`) e nível de raciocínio.
- **Meta**: chave no Keychain (`RemixStudio.Meta`, ou `MODEL_API_KEY`/`META_API_KEY` do ambiente, com importação de `.env`), modelo principal e modelo de revisão do catálogo Muse Wonder/Ember e o esforço de raciocínio de cada um.
- **Separação**: gestão dos pesos do `htdemucs` (baixar, verificar, apagar, apontar arquivo local) e número de threads.
- **Modelos opcionais**: baixar (com confirmação), verificar, usar arquivo local e apagar os pacotes CoreML/BNNS das releases `modelos-v1`, `modelos-v2` e `modelos-v3`, com o estado de cada um (instalado e verificado, ausente ou corrompido) — e, na mesma tela, o modelo Whisper de transcrição da letra (~1,6 GB).
- **Sons**: as pastas dos Apple Loops, das batidas do Logic e dos seus loops no Catálogo de Sons.
- **Armazenamento**: caminhos, tamanho e limpeza de caches, e a compactação dos renders antigos.
- **Qualidade**: transporte e retenção (`store`) do Gemini (com exclusão de interações no servidor), detecção das CLIs do **Claude Code** e do **Codex** e escolha do modelo e do esforço (a mesma do Preparo e de **Montar Set**), orçamento por sessão do planejador v2, controle opt-in do áudio experimental (`ouvir_previa`) e a chave que liga/desliga o envio da letra ao planejador.

## Onde ficam os dados

| O quê | Onde |
|---|---|
| Projetos (música, versões do plano, renders, `sessao-llm.jsonl`) | `~/Library/Application Support/RemixStudio/Projetos/` |
| Sets (faixas, análises, plano, renders) | `~/Library/Application Support/RemixStudio/Sets/` |
| Sessões A/B e ABX | `~/Library/Application Support/RemixStudio/AB/` |
| Pesos (`htdemucs` ggml + `.mlmodelc.zip` opcionais extraídos) e modelo Whisper em `whisper/` | `~/Library/Application Support/RemixStudio/Modelos/` |
| Caches (stems `htdemucs-cpp` e `htdemucs-coreml`, análises, detalhes com transcrições e decisões de idioma da letra, grade neural e banco RAG `rag/conhecimento.sqlite`) | `~/Library/Caches/RemixStudio/` |
| Chaves da API Gemini e da Meta Model API | Keychain do macOS (`RemixStudio.Gemini` e `RemixStudio.Meta`) |

`REMIX_ESTUDIO_RAIZ` e `REMIX_AB_RAIZ` redirecionam respectivamente o armazém principal e o de sessões A/B para pastas isoladas.

## O plano (Formato 2) e estilos

O planejador recebe o resumo da análise e devolve um plano JSON ([exemplo completo](exemplos/plano_gerado_pelas_regras.json)):

```json
{
  "formato": 2,
  "bpm": 124,
  "kit": "house",
  "secoes": [
    {
      "nome": "build", "compassos": 8, "fonte": "S3", "vocal": "stutter",
      "loops": [{"id": "loop:apple/perc/shaker-124", "volume": 0.7, "papel": "percussao"}],
      "fx": ["filtro_fechando", "pausa_antes_do_drop"]
    },
    {
      "nome": "drop", "compassos": 16, "fonte": "S3", "vocal": "normal", "harmonia_original": true,
      "loops": [
        {"id": "loop:apple/beats/house-beat-124", "volume": 1.0, "papel": "bateria"},
        {"id": "loop:apple/bass/house-bass-124", "volume": 0.9, "papel": "baixo"}
      ]
    }
  ],
  "saturacao": {"perfil": "fita", "drive": 0.35, "buses": ["bateria", "master"]}
}
```

- **Base do plano**: o remix toca só áudio que já existe, a voz, os stems originais, os Apple Loops e as batidas avulsas do Logic. Os loops ficam em `secoes[].loops` (até 6 por seção, com `id` do Catálogo, `volume`, `papel`: `percussao`, `bateria`, `baixo`, `harmonico` ou `textura`, e, se não tocarem a seção inteira, `entra` e `sai`, o primeiro e o último compasso); as batidas, em `batidas` (até 8 por seção, com `id`, `compasso`, `tempo` e `volume`, em até 2 compassos dela: impactos, viradas e reforços); os stems, em `bateria_original` e `harmonia_original`. Completam a seção `fonte`, `vocal`, `chops` e `fx` (filtros, reverb na voz e pausa; com a `F-PALETA-2`, eco, gate e parada de fita). Na raiz ficam `bpm`, `kit` (`house`, `funk` ou `rock`, o perfil da mix), `swing` dos chops (`0` a `0.4`) e `tom` opcional.
- **Planos antigos**: um projeto com `kick`, `baixo`, `sintes`, `timbres`, `riser` e outros sons sintetizados abre com o áudio já renderizado intacto. Para renderizar de novo, é preciso gerar outro plano, e o app avisa.
- **Campos opcionais do Formato 2** (validados na entrada e ativados pela flag correspondente; ignorados com aviso se a flag estiver desligada):
  - por seção: `loops` e `batidas` (`F-SONS-DO-CATALOGO`), `breque` (`F-BREQUE-COM-CAUDA`), `bateria_pecas` (`F-BATERIA-PECAS`), `volumes` (`F-VOZ-POR-SECAO`: `voz`, `bateria`, `harmonia` e as peças, de 0,2 a 1,5);
  - na raiz: `saturacao` (`F-SAT-NEURAL`, com `bypass_below_hz` opcional), `master` (`F-MASTER-ESTUDIO`), `reverb` (`F-REVERB-ESTUDIO`: `sala`, `pre_delay_ms`, `mono_maker_hz`).
- **Atmos**: o campo `espacial` (na raiz, sobrescrito por seção) condiciona só a exportação Dolby Atmos; não vai ao motor e não muda o render estéreo (ver [Dolby Atmos](#dolby-atmos-adm-bwf)).
- **Exemplos em [`exemplos/`](exemplos/)** (os IDs dos loops são ilustrativos; os seus vêm do Catálogo instalado): [`plano_radio_brazilian_bass.json`](exemplos/plano_radio_brazilian_bass.json), [`plano_nse_piano_house.json`](exemplos/plano_nse_piano_house.json), [`plano_telefone_big_room.json`](exemplos/plano_telefone_big_room.json), [`plano_telefone.json`](exemplos/plano_telefone.json), [`plano_funk.json`](exemplos/plano_funk.json), [`plano_garage.json`](exemplos/plano_garage.json) e [`plano_gerado_pelas_regras.json`](exemplos/plano_gerado_pelas_regras.json).

## Estrutura do repositório

| Caminho | Papel |
|---|---|
| `macos/RemixStudio/Sources/RemixMotor/` | motor em C++20: separação, análise (+ Viterbi / detalhes), render, 23 flags, chops, efeitos de estúdio (reverb FDN, compressor Opto/VCA/FET, + BNNS Graph v1/v2), métricas v1/v2 e exportação MIDI, timeline e render de sets, via ABI C v14 |
| `macos/RemixStudio/Sources/RemixCore/` | núcleo Swift 6: ponte com o motor, separadores CoreML (HTDemucs, Pro em 2 estágios, DrumSep) e grade neural Beat This!, `GerenciadorDePesos` / `ModelosOpcionais`, master Dolby Atmos (ADM BWF), planejadores (Regras, Gemini, Gemini v2, Meta, Claude Code, Codex), `ServidorMCPLocal`, `FerramentasV2` (incl. `ler_letra`), transcrição e alinhamento da letra (Whisper on-device), 17 skills, RAG local (`SQLite3` + `vDSP`), lint, verificador/reparos, pipeline, caches e A/B |
| `macos/RemixStudio/Sources/RemixStudio/` | interface nativa SwiftUI (`Shell`, `Remix`, `Fonte`, `Direcao`, `Analise` com painel `Letra`, `Plano`, `Critica`, `Diagnostico`, `AutoMix`, `Skills`, `AB`, `Ajustes` e o `Editor`, o modo de edição do remix na janela principal) |
| `macos/RemixStudio/Vendor/` | Rubber Band 3.3.0, libsoxr e demucs.cpp (com Eigen) — versões e patches em [`Vendor/VENDOR.md`](macos/RemixStudio/Vendor/VENDOR.md) |
| `macos/RemixStudio/Tests/` | `RemixMotorTests`, `RemixCoreTests` e fixtures versionadas |
| `tools/conversao-coreml/` | pipeline offline (MIT, fora do SwiftPM) para converter HTDemucs FP16, Beat This! FP32, SwiftF0, Mel-Band RoFormer e DrumSep para CoreML e gerar fixtures sintéticas |
| `tools/treino-bnns/` | pipeline offline (MIT, fora do SwiftPM) para treinar e exportar as redes causais (`calor`, `fita`, `clube`) para BNNS Graph nos contratos v1 (TCN overlap-save, `--v1`; zip publicado `sat-bnns-v1`) e v2 (WaveNet stateful streaming, padrão) |
| `tools/treino-espacial/` | pipeline offline (MIT, fora do SwiftPM) para treinar e exportar o diretor espacial Atmos para CoreML e conferir o ADM do app (`adm_ref.py --conferir`) |
| `docs/superpowers/specs/` | especificações de evoluções arquiteturais (ex.: [design de 09/12/2026](docs/superpowers/specs/2026-12-09-evolucoes-arquiteturais-design.md), [efeitos de estúdio (MADSP) de 13/12/2026](docs/superpowers/specs/2026-12-13-efeitos-estudio-madsp-design.md), [set autônomo de 22/12/2026](docs/superpowers/specs/2026-12-22-set-autonomo-design.md)) |
| `.kiro/specs/` (`app-nativo-macos`, `catalogo-de-sons`, `editor-de-remix` e `letra-da-musica`) | especificações detalhadas e tarefas por fase |
| `PRODUCT.md` e `CHANGELOG.md` | diretrizes de produto e histórico de mudanças |

## Licenças e uso pessoal

- O app incorpora **Rubber Band** (GPL-2.0-or-later) e código DSP portado do **pedalboard 0.9.26** (GPL-3.0) e do **JUCE `ddaa091`** (AGPLv3). **O binário resultante é GPL** e não pode ser distribuído sob termos incompatíveis.
- Outras dependências nativas: **libsoxr** (LGPL-2.1), **demucs.cpp** (MIT), **Eigen** (MPL-2.0), **nlohmann/json** (MIT) e **SQLite3** / frameworks do sistema macOS (`Accelerate`, `CoreML`, `SwiftUI`). Detalhes em [`macos/RemixStudio/Vendor/VENDOR.md`](macos/RemixStudio/Vendor/VENDOR.md).
- Os scripts em `tools/` e os checkpoints convertidos (**HTDemucs** da Meta e **Beat This!** da JKU) são licenciados sob **MIT**.
- O app é voltado a **uso pessoal** (sem App Sandbox nem hardened runtime).

## Limitações atuais

- **Compasso 4/4**: a grade e o fraseado estrutural assumem 4/4 com seções em múltiplos de 4 compassos.
- **Flags ainda sem todas as escutas**: 20 das 23 flags estão ligadas no app, mas parte delas ainda não passou pelas sessões A/B cegas. Sem flags, o motor continua a linha de base dos testes de referência.
- **Audição por LLM**: o modo `ouvir_previa` é experimental e opt-in (apenas Gemini); todas as decisões de aprovação continuam baseadas em validação estática, lint e métricas objetivas v2.
