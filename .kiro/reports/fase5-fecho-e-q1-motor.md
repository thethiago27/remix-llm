# Fecho da Fase 5 (23.4 e checkpoint 24) e Q1 do motor (30.1 a 30.5)

Data: 2026-11-29, das 17:15 às 21:30 (-04). Item `it_15ddaa4c`. Pacote: `macos/RemixStudio`. Caminhos curtos partem dessa pasta.

## Resumo

| Passo | O que saiu | Commit |
|---|---|---|
| 1 | Os 3 relatórios do worktree copiados por nome (`gemini-real-23-3.md`, `revisao-plano-q1-q2.md`, `revisao-fase6-e-r5a.md`); os logs ficaram lá | `2a05415`, `d173679` |
| 2 | 23.4 registrada no catálogo, no `tasks.md` e em 6 passagens do `design.md` | `bb8525c` |
| 3 | 23.2, 23.3, 23.4 e 23 marcadas | `63e4dd8` |
| 5 | Planos e renders sem sirene em `.stems/referencias/qualidade/sem-sirene-2026-11-29/`; 27.2 e 27.4 citam a pasta | `7dd2d92` |
| 6 | Ordem nova: nota no topo do `tasks.md`, grafo, Notes e D29 | `8435a0f`, `c13f459` |
| 4 | Checkpoint 24 fechado, com a suíte inteira verde antes da Q1 | `93eef54` |
| 7 | 30.1 a 30.3 (ABI 3) | `554c613` |
| 7 | 30.4, com as tolerâncias da Q1 no manifesto | `102b83d` |
| 7 | 30.5 | `cad4149` |
| fim | O teste da ABI que a 30.5 tornou velho, este relatório e a marca da 30.5 | `6001529` e o `docs:` final |

Parei antes da 30.6 e da 31, como pedido. O 26 e a 25 seguem abertos; a 25.9 não recebeu resumo.

## Passos 1 a 6

- **Cópias (1).** Os 3 relatórios têm o mesmo SHA-256 no `main` e no worktree. Nada mudou em `/Users/thiagosouza/remix-llm-gemini`.
- **23.4 (2).** O catálogo já tinha `transporte: .interactions` no `gemini-3.7-flash`. A entrada ganhou um comentário com a data, o commit `8dc1496` e o relatório. Sem lógica nova e sem teste novo: o `CatalogoGeminiTests.tabelaDoCatalogo` já confere `.interactions` em toda linha. No `design.md`, "confirmado em 29/11 pela 23.3" entrou nas linhas 41 e 487 (a tabela da API não lista o modelo), 491 (D12), 1151 (Componente 5), 3544 (R7) e 3561 (R21).
- **Sem sirene (5).** Antes de qualquer `swift test`. `jobs/` ficou intacto: os 6 arquivos têm o mesmo SHA-256 dos originais em `.stems/gui/jobs/`. A subpasta nova tem `guess/` e `hot-sexy/`, cada uma com `plano_sem_sirene.json` e `python_sem_sirene.wav`, e um `manifesto.json` com o SHA-256 dos 4 arquivos.
- **Ordem nova (6).** Nenhuma seção mudou de lugar. A nota "Ordem de execução" fica no topo do `tasks.md`. No grafo, as ondas da Q1 e da Q2 (51 a 71) vêm logo depois das 25.1 a 25.8 (onda 50); a 25.9 (72) e o 26 (73) vêm depois da Q2 e antes da Fase 7 (74 a 80), porque só a Fase 7 depende deles. A D29 ganhou a linha com a decisão de 16:50. Os requisitos não mudaram.

## Checkpoint 24

### (a) Inventário de capacidades (design, Componente 7)

As 30 linhas, com o código e o teste de cada uma. "Implementada" quer dizer que o código existe; "funciona" é a conferência do usuário no app, na 27.3. As telas (`Sources/RemixStudio/`) não têm teste de unidade: os testes cobrem a lógica que elas chamam no `RemixCore` e no motor.

| Nº | Capacidade hoje | No app | Código | Teste |
|---|---|---|---|---|
| 1 | Arquivo da música, upload até 250 MB | Arrastar ou Arquivo ▸ Abrir música… (⌘O), copiado para o projeto | `Views/Shell/JanelaPrincipalView.swift` (arrastar), `Views/Shell/Comandos.swift` (⌘O), `EstudioStore.abrirMusica`, `RepositorioDeProjetos.importarMusica` | `PersistenciaTests` "criar, listar, importarMusica e apagar"; leitura: `DecodificadorTests` |
| 2 | `--stems` e upload de stems | Fonte ▸ Stems prontos, com `vocals.wav` obrigatório, e Limpar | `Views/Fonte/FonteView.swift`, `EstudioStore.definirStemsProntos` e `limparStemsProntos`, `State/Estudio.swift`, `State/Pipeline.swift` | `EstudioTests` "stems prontos: sem vocals.wav dá a mensagem do Python"; `PipelineTests` "separar: stems prontos e dos caches primeiro" |
| 3 | `--samples` e upload de samples | Fonte ▸ Kit de bateria e Limpar | `FonteView`, `EstudioStore.definirSamples` e `limparSamples`, `Pipeline` | `PipelineTests` "os samples do kit vão para 44.100 Hz e mantêm os canais" |
| 4 | `--separador demucs` | Fonte ▸ Separação (nativa) ou Stems prontos | `FonteView`, `Audio/Separador.swift`, `Audio/GerenciadorDePesos.swift`, `Sources/RemixMotor/separacao/` | `PipelineTests` (separação nativa com pesos verificados), `SeparacaoTests`, `GerenciadorDePesosTests`, `CancelamentoTests.separar` |
| 5 | `--separador uvr` | Não migra (D13); stems prontos com `instrumental.wav` | `Pipeline` (instrumental como base e harmonia por HPSS) | `PipelineTests` "stems prontos só com vocals.wav e instrumental.wav (o caso do UVR)" |
| 6 | `--cache` | Ajustes ▸ Armazenamento | `Views/Ajustes/AjustesView.swift`, `EstudioStore.tamanhosDosCaches` e `limparCaches`, `Persistencia/Caches.swift` | `ChaveDeCacheTests`, `CacheDeAnaliseTests`; a tela sem teste |
| 7 | `--sem-cache-analise`, "Recalcular análise" | Opção "Recalcular análise" | `FonteView`, `OpcoesDoJob.recalcularAnalise`, `Pipeline.swift:139` | ida e volta da opção em `EstudioTests`, `FilaDeJobsTests` e `PersistenciaTests`; o desvio do cache sem teste próprio |
| 8 | `--pedido`, prompt extra e chips | Direção | `Views/Direcao/DirecaoView.swift`, `Estudio.swift` (chips), `Planejamento/Prompts.swift` (`montarPedido`) | `EstudioTests` "os 6 chips da Direção têm os textos, os estilos e os BPM da GUI web"; `SchemaTests` (prompts) |
| 9 | `--planejador` | Planejador: Automático, Gemini ou Regras | `DirecaoView`, `OpcoesDoJob.planejador`, `Pipeline` | `PipelineTests` "o planejador automático usa o Gemini quando há chave e as regras quando não há" |
| 10 | `--modelo`, `REMIX_MODELO` | Modelo do catálogo ou "Outro ID gemini-…"; padrão em Ajustes | `DirecaoView`, `AjustesView`, `API/ModelosGemini.swift` | `CatalogoGeminiTests` (Propriedade 22 e IDs fora do catálogo) |
| 11 | `--thinking` | Raciocínio com os níveis do modelo e "Padrão do modelo" | `DirecaoView`, `CatalogoGemini.nivelParaEnviar` | `CatalogoGeminiTests` |
| 12 | `GEMINI_API_KEY` | Ajustes ▸ Gemini, com a chave no Keychain | `AjustesView`, `EstudioStore.salvarChaveGemini`, `removerChaveGemini`, `importarChaveDoEnv` e `testarChaveGemini`, `Platform/CofreDeChaves.swift`, `API/TransporteInteractions.swift` (`GET /v1beta/models`) | `CofreDeChavesTests`; `TransporteGeminiTests` "helpers testarChave (GET /v1beta/models)"; a 23.3 leu a chave do Keychain |
| 13 | `--estilo`, `--bpm` | Regras: estilo (6 presets) e BPM alvo | `DirecaoView`, `Planejamento/Regras.swift` | `RegrasTests` (Propriedade 5); `PipelineTests` (6 estilos) |
| 14 | `--plano` | Plano ▸ Importar plano JSON…, validado e salvo como "importado" | `Views/Plano/PlanoView.swift`, `EstudioStore.importarPlano` | o fluxo da tela sem teste; as peças: `EstudioTests` (validação do editor), `PersistenciaTests` (`salvarVersaoDoPlano`), `ImportacaoPythonTests` (origem `importado`) |
| 15 | `--salvar-plano` | Toda versão salva no projeto; Exportar ▸ Plano JSON… | `RepositorioDeProjetos.salvarVersaoDoPlano`, `Comandos`, `EstudioStore.exportarPlano` | `PersistenciaTests` "salvarVersaoDoPlano grava bytes exatos de EscritorJSON" |
| 16 | Editor do plano | Formatar, Validar e "Aplicar e renderizar" | `PlanoView`, `Estudio.swift` (`EditorDoPlano`), `EstudioStore.formatarPlano`, `validarPlano` e `aplicarERenderizar` | `EstudioTests` "o editor do plano: JSON malformado diz motivo, linha e coluna"; `PipelineTests` "renderizar usa o plano do editor" |
| 17 | `--secoes` e timeline clicável | Preview parcial pela timeline ou pelo campo | `PlanoView` (timeline), `DirecaoView` (campo), `Models/Plano+Filtro.swift`, `EstudioStore.alternarSecaoDoPreview` | `PreviewParcialTests` (Propriedade 10); `PipelineTests` "o preview parcial filtra as seções" |
| 18 | `--saida` | `remix.wav` no projeto; Exportar ▸ Remix WAV… | `Pipeline`, `Comandos`, `EstudioStore.exportarRemix` | `PipelineTests` "música sintética: … o render fica no projeto"; `WAVTests` |
| 19 | `--exportar-stems`, stems em ZIP | Exportar ▸ Stems do remix… e a opção "Exportar stems" | `Comandos`, `EstudioStore.exportarStemsDoRemix`, `OpcoesDoJob.exportarStems`, `Pipeline` (buses) | opção em `EstudioTests`, `FilaDeJobsTests` e `PersistenciaTests`; buses em `ParidadeDoRenderTests`; o painel de salvar sem teste |
| 20 | `--exportar-midi`, "Exportar MIDI" | Opção ligada por padrão e Exportar ▸ MIDI… | `DirecaoView`, `OpcoesDoJob.exportarMIDI`, `Comandos`, `EstudioStore.exportarMIDI`, `MotorNativo.exportarMIDI` | `MIDITests` (Propriedade 9); `PipelineTests` (MIDI com os bytes do Python); `FilaDeJobsTests` "exportar MIDI ligado" |
| 21 | `--relatorio` | Painel Crítica e "Copiar relatório como texto" | `Views/Critica/CriticaView.swift`, `Planejamento/Critica.swift` (`resumoTexto`) | `CriticaTests` (Propriedade 24); `EstudioTests` "o relatorio.json e o render.json gravados voltam como a crítica" |
| 22 | `--revisar` | Opção "Loop de crítica (LLM)" | `DirecaoView`, `OpcoesDoJob.revisar`, `Pipeline`, `PlanejadorGemini.revisar` | `PipelineTests` "a revisão só roda com LLM e relatório não ok"; `LoopGeminiTests`; a revisão real da 23.3 |
| 23 | Completo, Só analisar, Só planejar, Re-renderizar | Barra de ferramentas e menu Remix | `Comandos.swift`, `EstudioStore.executar`, `Pipeline` | `PipelineTests` (cada ação); `FilaDeJobsTests` |
| 24 | Música de teste | Botão "Música de teste", projeto com mix e 4 stems | `JanelaPrincipalView`, `EstudioStore.criarMusicaDeTeste`, `Pipeline` (`musicaDeTeste`), `Sources/RemixMotor/teste/` | `MusicaDeTesteTests` (hash do Python); `PipelineTests` e `FilaDeJobsTests` |
| 25 | Progresso e logs | Painel de progresso com Cancelar | `JanelaPrincipalView`, `State/FilaDeJobs.swift`, `EstudioStore.cancelar` | `FilaDeJobsTests` (faixas da GUI e cancelar); `CancelamentoTests` (Propriedade 26) |
| 26 | Player, forma de onda, downloads | Player nativo, forma de onda com marcos e Exportar | `Audio/Player.swift`, `Views/Player/PlayerView.swift`, `Comandos` | `EstudioTests` "a forma de onda é o pico absoluto de cada coluna" e "o player troca entre o remix e o original mantendo a posição" |
| 27 | Resumo da análise e dos marcos | Painéis Análise e Plano | `Views/Analise/AnaliseView.swift`, `PlanoView`, `Models/Analise.swift` (Camelot) | `ModelosTests` "camelot e nome das 24 tonalidades"; `EstudioTests` (marcos do render.json) |
| 28 | Avisos da validação | Log do job e lista no painel Plano | `Planejamento/Validacao.swift`, `Pipeline`, `PlanoView` | `ValidacaoTests` (Propriedade 4); `EstudioTests` (editor com avisos) |
| 29 | Sessões em memória e jobs em `.stems/gui` | Projetos persistentes e importação de `.stems` | `Persistencia/RepositorioDeProjetos.swift`, `Persistencia/ImportacaoPython.swift`, `AjustesView` | `PersistenciaTests` (Propriedade 25); `ImportacaoPythonTests` |
| 30 | Vertex AI | Não migra (sem uso) | nenhum | nenhum |

Nenhuma linha falta. As que não têm teste próprio estão marcadas: as telas, o desvio do cache de "Recalcular análise" (7), o fluxo de importar um plano (14) e o painel de salvar dos stems (19).

### (b) Sessões reais com o Gemini (23.3)

Do relatório `.kiro/reports/gemini-real-23-3.md` (commit `8dc1496`, uma execução autorizada às 15:40):

| Modelo | `planejar` | `revisar` | Transporte |
|---|---|---|---|
| `gemini-4-hydrogen` | plano válido | plano válido | Interactions API |
| `gemini-3.8-flash` | plano válido | plano válido | Interactions API |
| `gemini-3.7-flash` | plano válido | não testado | Interactions API |

15 chamadas do modelo e 147.943 tokens. A decisão da 23.4: o `gemini-3.7-flash` fica no catálogo com `.interactions`; o `TransporteGenerateContent` não entra. A 23.4 não tem lógica nova nem teste novo: o catálogo já tinha o transporte certo e o `CatalogoGeminiTests.tabelaDoCatalogo` já confere `.interactions` em toda linha; a entrada ganhou só o registro.

### (c) Suíte inteira

Rodada sozinha, logo depois dos passos 1 a 6 e antes de qualquer código da Q1, no commit `c13f459`:

```
cd macos/RemixStudio
TMPDIR=/Users/thiagosouza/remix-llm/.build/tmp swift test --disable-sandbox
```

| Alvo | Testes | Suítes | Resultado | Tempo |
|---|---|---|---|---|
| `RemixMotorTests` | 190 | 48 | passou, nenhum `✘` | 536,7 s |
| `RemixCoreTests` | 162 | 33 | passou, nenhum `✘` | 169,2 s |

- Das 17:33:36 às 17:45:26, código de saída 0 (gravado em `.build/tmp/r5a_suite24.exit`). Log: `/Users/thiagosouza/remix-llm/.build/tmp/r5a_suite24.log`.
- O build já estava pronto (`Build complete! (0,69 seg)`); os arquivos da Q1 só foram escritos depois dele.
- Pulados, por variável de ambiente: 12 testes em 5 suítes, as de `REMIX_AUDICAO=1` (Fase 3, 4 e 6), `REMIX_TESTE_GEMINI=1`, `REMIX_MEDIR=1` e `REMIX_TESTES_LENTOS=1` (separação das músicas inteiras e pipeline sem rede).
- Com os pesos locais presentes, as separações curtas rodaram: `SeparacaoComPesosTests`, `CancelamentoTests.separar` e `PipelineTests` (separação nativa).

## Q1 do motor (30.1 a 30.5)

### O que cada tarefa entregou

| Tarefa | Código | O que faz |
|---|---|---|
| 30.1 | `Sources/RemixMotor/metricas/v2/loudness.*` | Momentary (0,4 s) e Short-term (3 s) sem gate, com o filtro K do pyloudnorm e janelas a cada 0,1 s; true peak 4× como o `resample_poly` do SciPy, e nunca abaixo do pico de amostra; LRA da EBU Tech 3342, `null` abaixo de 60 s; PLR |
| 30.2 | `Sources/RemixMotor/metricas/v2/render.*`, `render/master.*` | Redução de ganho do limiter, dono do grave, LUFS por bus, voz contra o resto em 1,6–4 kHz, emendas a ±6 ms, ataques da voz contra a grade, choque por compasso, bandas e impacto do drop |
| 30.3 | `ponte/medicao.cpp`, `ponte/render.cpp`, `MotorNativo+Medicao.swift`, `MotorNativo+Render.swift` | `rm_medir_audio` com seções, grade e lista de métricas, no formato do Modelo 8; `"metricas": "v2"` e `rm_render_metricas_v2`; `OpcoesDeMedicao` e `MetricasV2` |
| 30.4 | `MetricasV2Tests.swift`, `MetricasV2TriagemTests.swift`, `Suporte/Triagem.swift` | Propriedade 35 e a reprodução da triagem, com as tolerâncias no manifesto |
| 30.5 | `analise/detalhes.*`, `ponte/detalhes.cpp`, `MotorNativo+Detalhes.swift`, `Persistencia/CacheDeDetalhes.swift` | Tom com 3 candidatos e margem, classes fortes, afinação, blocos de grade, força do grave por tempo, frases e pausas da voz e baixo com o pYIN; cache em `detalhes/` |

### Escolhas que o texto da tarefa não fixava

- **Instrumentação do limiter no master, não no `efeitos/limiter.*`.** O master guarda uma cópia da entrada do primeiro limiter e o ganho da segunda passada (`CapturaDoMaster`). Assim a métrica segue o método da triagem (o `m7` espiava o `_masterizar`). O master sai com os mesmos bits com e sem `"v2"`.
- **A redução de ganho é só do limiter.** A segunda passada do master sobe o ganho em até 4 dB depois do limiter. A métrica soma esse ganho de volta, para ficar sempre maior ou igual a 0 (Propriedade 35). A triagem não separou: no render curto a compensação foi de 1,02 dB (Guess) e 0,90 dB (Hot & Sexy). O teste da triagem tira a compensação para comparar.
- **True peak.** O filtro do `resample_poly` tem ganho 1,013 em fs/4 na fase do meio e 1,0006 na fase das amostras. A porta dá o mesmo número do SciPy 1.17.1 (−5,9053497 dBTP num seno em fs/4, rodado na `.venv`). O valor final é o maior entre esse pico e o pico de amostra.
- **Métricas sem número na triagem**, definidas na Q1: o Δ fluxo espectral do impacto (fluxo relativo, que não depende do ganho), os ataques da voz (onset do librosa a 22.050 Hz com hop de 64, contra as semicolcheias com o swing do plano) e o choque por compasso (croma da voz contra o do baixo, dos sintes e dos chops, fração da energia a meio tom, de 0 a 1). As frases e pausas usam o envelope de 10 ms e o limiar de −24 dB do detector de pausas do render.
- **`"metricas"` só aceita `true`, `false` e `"v2"`.** O único chamador (`MotorNativo+Render.swift`) só mandava booleanos. Com `"v2"`, o `render.json` não muda, e o `metricas-v2.json` sai por `rm_render_metricas_v2`.
- **ABI 3.** `rm_medir_audio` devolve o Modelo 8 (`{"versao", "global", "secoes"}`); `rm_render_metricas_v2` é nova; `RMEntradaAnalise` ganhou `bateria`, que só o `rm_detalhar_analise` lê (os blocos de grade e a força do grave vêm da bateria, como na triagem). O `MedicaoTests` mudou junto: o pedido de exemplo virou uma métrica desconhecida e o formato esperado virou o do Modelo 8.
- **Tom dos detalhes.** O `harmonia.cpp` ganhou `croma_medio` e `correlacoes_do_tom`, extraídos do `estimar_tonalidade` sem mudar a conta; a Propriedade 19 continua verde.

### Entradas vizinhas testadas nas métricas v2 e nos detalhes

| Entrada | O que o teste confere | Teste |
|---|---|---|
| Sinal estacionário (1 a 3 senos, mono e estéreo) | Momentary e Short-term a até 0,1 LU do integrado | `MetricasV2Tests.estacionario` |
| Ganho g de 0,03 a 1,7 | soma 20·log10(g) no integrado, no Momentary e no Short-term (até 0,001) | `estacionario` |
| Ruído, seno e impulsos sorteados | true peak ≥ pico de amostra | `truePeak` |
| Seno em fs/4 defasado de 45° | true peak igual ao do SciPy, cerca de 3 dB acima do pico | `truePeak` |
| 59,9 s (menos de 1 minuto) | LRA `null` | `lra` |
| 70 s constante e 70 s em degrau de 10 dB | LRA de cerca de 0 e de 10 LU | `lra` |
| Clipping: seno cortado em 0 dBFS | pico 0 dBFS, true peak acima dele, PLR = true peak − integrado | `plrEClipping` |
| Silêncio de 61 s | integrado, picos, PLR, LRA, Momentary e Short-term `null`, sem erro | `silencio` |
| Mono contra estéreo | o mesmo sinal nos dois canais fica 3,01 LU acima | `monoContraEstereo` |
| Build a −30 dBFS e drop a −20 dBFS | Δ loudness e Δ grave de 10, Δ fluxo de 0, primeira seção sem impacto | `secoes` |
| Afundamento de 4 ms nas emendas; voz quieta em volta | queda de −20 dB; sem afundamento, 0; emenda com voz quieta não conta | `emendas` |
| Rajadas na grade e 15 ms atrasadas | p90 abaixo de 6 ms; mediana com sinal perto de +15 ms | `ataques` |
| Pedidos inválidos | métrica desconhecida, seções sem grade e grade inválida dão erro com mensagem | `pedido` |
| `"metricas"`: `true`, `false`, `"v2"`, `"v3"`, `1`, `null`, `"v1"`, `{}` | os 3 primeiros aceitos (render.json igual com `true` e `"v2"`), os outros `RM_ERRO_ENTRADA` | `MetricasV2DoRenderTests` |
| Planos sorteados e stems mudos | redução de ganho ≥ 0, frações e choque entre 0 e 1, uma entrada de SMR e de choque por compasso, nada de voz nas seções sem voz | `planosSorteados` |
| Vocal sintético com buracos de 300 e 60 ms | o de 300 ms vira pausa, o de 60 ms não corta a frase, posições em `[compasso, tempo]` | `DetalhesTests.frasesEPausas` |
| Sem mix, sem análise, áudio aberto | `RM_ERRO_ENTRADA` e saída nula | `DetalhesTests.erros`, `ABITests.erroComMensagem` |

### Reprodução da triagem (Propriedade 35 e 30.5)

As entradas são as da triagem: os dois `remix.wav` e planos de `qualidade/jobs/`, os stems do Demucs do Python em `.stems/htdemucs/`, a análise do cache do Python em "Guess" e `triagem-2026-11-28/analise_hot.json` em "Hot & Sexy", e os WAV do esticamento da triagem. Cada tolerância é o maior entre 4 vezes o erro de "Guess" e o piso; "Hot & Sexy" só confirma.

| Grupo (manifesto) | Comparações Guess / Hot | Maior erro Guess | Maior erro Hot | Piso | Tolerância |
|---|---|---|---|---|---|
| `metricas_v2_triagem_m1` | 114 / 104 | 0,0073 | 0,0079 | 0,01 | 0,0290 |
| `metricas_v2_triagem_m7_db` | 26 / 24 | 0,0064 | 0,0045 | 0,01 | 0,0257 |
| `metricas_v2_triagem_m7_smr` | 16 / 20 | 0,0500 | 0,0455 | 0,05 | 0,1999 |
| `metricas_v2_triagem_m7_fracao` | 3 / 3 | 0,0003 | 0,0004 | 0,001 | 0,0013 |
| `metricas_v2_triagem_m6` | 2 / 2 | 0,0041 | 0,0047 | 0,01 | 0,0164 |
| `detalhes_triagem_tom` | 4 / 4 | 0,0004 | 0,0004 | 0,001 | 0,0015 |
| `detalhes_triagem_afinacao` | 3 / 3 | 4e-16 | 9e-16 | 0,2 cent | 0,2 cent |
| `detalhes_triagem_contraste` | 20 / 26 | 0,0049 | 0,0049 | 0,01 | 0,0194 |
| `detalhes_triagem_atraso` | 20 / 13 | 0 | 0 | 1 ms | 1 ms |
| `detalhes_triagem_forca` | 4 / 4 | 0,0003 | 0,0004 | 0,001 | 0,0013 |

Os erros ficam no tamanho do arredondamento da triagem (2 casas, 1 casa no SMR, 3 casas nas frações). Alguns números (nativo contra triagem):

| Número | Guess | Hot & Sexy |
|---|---|---|
| LUFS integrado | −8,867 contra −8,87 | −8,870 contra −8,87 |
| True peak | −0,763 contra −0,76 dBTP | −0,763 contra −0,76 dBTP |
| PLR e LRA | 8,104 e 2,234 contra 8,1 e 2,23 | 8,107 e 4,908 contra 8,11 e 4,91 |
| Limiter no drop (p50, p95, máximo, sem a compensação) | 0,194, 2,785 e 7,519 contra 0,19, 2,79 e 7,52 dB | p95 1,907 contra 1,91 dB |
| Parcela do grave no pico | 0,3458 contra 0,346 | 0,6646 contra 0,665 |
| Kick e 808 juntos | 0,2367 contra 0,237 | — |
| Emendas, compasso a compasso e seção inteira | −6,787 e −6,716 contra −6,79 e −6,72 dB | −8,325 e −2,111 contra −8,33 e −2,11 dB |
| Margem do tom | 0,006 (Dó maior contra Dó menor) | Fá# menor bem à frente |
| Trava da grade | contraste de 3 a 8 | abaixo de 2 nos compassos 80–97 |
| Baixo do pYIN igual ao da triagem | 40 de 40 compassos | 48 de 48 compassos |

Sem o 808 (build_1 de Guess), a triagem marca −240 dB e conta "juntos" assim mesmo; o nativo deixa o nível `null` e não compara.

### TDD

Os testes vieram antes do código em cada passo, com o vermelho visto pelo motivo certo:

| Passo | Vermelho | Log |
|---|---|---|
| 30.1 a 30.3 | 16 de 20 testes reprovados com o motor antigo: "Métrica ainda não implementada: momentary.", o formato velho do `rm_medir_audio` e `"v2"`/`"v3"` aceitos como `true` | `.build/tmp/r5a_vermelho_30_1a3.log` |
| 30.4 | as tolerâncias ausentes no manifesto reprovaram a primeira rodada, que mediu os erros de Guess | `.build/tmp/r5a_triagem_30_4_calibracao.log` |
| 30.5 | 6 de 6 testes reprovados com o stub: "não implementado: rm_detalhar_analise" | `.build/tmp/r5a_vermelho_30_5.log` |

Para ver o vermelho de 30.1 a 30.3 e da 30.5, a implementação, já escrita enquanto a suíte do 24 rodava, saiu da árvore com `git stash` e voltou depois. Três testes mudaram depois da primeira rodada verde, cada um com o motivo no código: o true peak em fs/4 compara com o número do SciPy (o filtro dele não é o interpolador ideal); a trava de Hot & Sexy usa o contraste da própria triagem nos outros blocos (a introdução tem 2,24, não 3); e a redução de ganho da triagem é comparada sem a compensação. Nenhuma tolerância foi afrouxada; todas nasceram do erro de Guess.

## Comandos e resultados do `swift test`

Todos em `macos/RemixStudio`, com `TMPDIR=/Users/thiagosouza/remix-llm/.build/tmp` e `--disable-sandbox`; os logs ficam em `/Users/thiagosouza/remix-llm/.build/tmp/`.

| Hora | Comando (`swift test --skip-build --disable-sandbox …`) | Resultado | Log |
|---|---|---|---|
| 17:33–17:45 | suíte inteira (checkpoint 24, commit `c13f459`) | 190 testes em 48 suítes e 162 em 33, verdes; código de saída 0 | `r5a_suite24.log` |
| 17:51 | `--filter 'MetricasV2Tests\|MetricasV2DoRenderTests\|MedicaoTests'` com o motor antigo | vermelho esperado: 20 testes em 5 suítes, 28 problemas | `r5a_vermelho_30_1a3.log` |
| 17:53 | o mesmo filtro com o código novo | 19 de 20; o true peak em fs/4 comparava com o interpolador ideal e passou a comparar com o SciPy | `r5a_verde_30_1a3.log` |
| 17:56–18:44 | `--filter "ParidadeDoRender\|Determinismo\|LimitesDoRender\|CancelamentoTests\|MetricasV2\|MedicaoTests\|ABTests\|PipelineTests\|ImportacaoPython"` | 38 testes em 11 suítes (610,1 s) e 43 em 8 (188,8 s), verdes; paridade da 16.2 sem mudança | `r5a_alvo_30_1a3.log` |
| 18:46 | `--filter 'DetalhesTests\|DetalhesDaTriagemTests\|CancelamentoTests/detalharAnalise'` com o stub | vermelho esperado: 6 testes, "não implementado: rm_detalhar_analise" | `r5a_vermelho_30_5.log` |
| 18:47 | o mesmo filtro com o código novo | 5 de 6; o da triagem reprovou pelas tolerâncias ausentes e pela introdução de Hot & Sexy | `r5a_verde_30_5.log` |
| 18:49 e 18:50 | `--filter 'MetricasV2DaTriagemTests'` | calibração: erros de Guess medidos, tolerâncias ausentes; a segunda rodada já sem a compensação | `r5a_triagem_30_4_calibracao.log`, `…calibracao2.log` |
| 18:52 | `--filter 'MetricasV2DaTriagemTests\|DetalhesDaTriagemTests\|DetalhesTests\|ReferenciasTests'` | 12 testes em 5 suítes, verdes (70,6 s); Hot & Sexy confirma as tolerâncias de Guess | `r5a_triagem_confirmacao.log` |
| 19:20–21:25 | suíte inteira (fim, commit `cad4149`; o Mac dormiu no meio, os testes somam 652 s e 140 s) | motor: 212 testes em 53 suítes, 1 reprovado com 2 problemas; núcleo: 162 testes em 33 suítes, verdes; código de saída 1. Pulados por variável de ambiente: as mesmas 5 suítes do 24 | `r5a_suite_fim.log` |
| 21:26 | `--filter 'ABITests'` depois da correção | 7 testes, verdes; código de saída 0 | `r5a_abi_fim.log` |

O único reprovado da rodada final foi o `ABITests.erroComMensagem`, que conferia que o `rm_detalhar_analise` ainda era stub ("não implementado"). O próprio teste dizia para trocá-lo quando a função chegasse, e não sobrou nenhum stub na ABI. Ele passou a conferir o erro com mensagem de verdade (`RM_ERRO_ENTRADA`, "rm_detalhar_analise: argumento ausente.") e passou sozinho. A suíte inteira não rodou de novo, pela regra de uma rodada no fim; todo o resto dela, inclusive a paridade da 16.2, a Propriedade 26, a Propriedade 35 e a triagem, passou nessa rodada.

## Commits

No `main`, sem push, com `git add` por caminho; `.kiro/settings/` ficou de fora.

| Commit | Mensagem |
|---|---|
| `2a05415` | docs: traz para o main os relatórios da 23.3 e da revisão do plano Q1/Q2 |
| `bb8525c` | docs: registra que o gemini-3.7-flash respondeu pela Interactions API (tarefa 23.4) |
| `63e4dd8` | docs: marca as tarefas 23.2, 23.3, 23.4 e 23 como feitas |
| `7dd2d92` | docs: guarda os planos e renders sem sirene na linha de base e cita-os na 27.2 e na 27.4 |
| `8435a0f` | docs: põe a Q1 e a Q2 antes da Fase 7 no plano, por decisão do usuário |
| `d173679` | docs: traz para o main a revisão da Fase 6 e da R5a |
| `c13f459` | docs: nota de ordem de execução no topo, Q1 e Q2 sem esperar o 26 no grafo e a decisão junto da D29 |
| `93eef54` | docs: fecha o checkpoint 24 com o inventário, a 23.3 e a suíte inteira verde |
| `554c613` | feat: loudness e métricas v2 do render, rm_medir_audio no Modelo 8 e "metricas": "v2" (tarefas 30.1-30.3, ABI 3) |
| `102b83d` | test: métricas v2 contra a triagem, com as tolerâncias da Q1 calibradas em Guess e confirmadas em Hot & Sexy (tarefa 30.4) |
| `cad4149` | feat: detalhes da análise (rm_detalhar_analise) com cache em detalhes/ e contra a triagem (tarefa 30.5) |
| `6001529` | test: o erro com mensagem da ABI usa o rm_detalhar_analise de verdade, que deixou de ser stub na 30.5 |

Este relatório e a marca `[x]` da 30.5 entram num commit `docs:` logo depois; o hash dele vai no `work_report`.

## O que ficou de fora

- A 30.6, a 31 e o checkpoint 32, como pedido. A 30 segue aberta por causa da 30.6.
- A 25.9: nenhum resumo do ABX da Fase 6 chegou. O 26 e a 25 seguem abertos, e a limpeza da linha 169 do `fase6-relatorio.md` não rodou.
- O `design.md` não mostra a ABI 3 (`rm_render_metricas_v2`, `RMEntradaAnalise.bateria` e a saída do `rm_medir_audio` no Modelo 8); a revisão já tinha apontado o mesmo para a ABI 2 (D3).
- O pipeline e as telas ainda não usam as métricas v2 nem o cache de detalhes: isso é da 31.1 e da 31.2.
- O choque por compasso, os ataques da voz contra a grade e o Δ fluxo espectral não têm número na triagem; só as invariantes e os sinais sintéticos os conferem.
- Os commits `554c613` e `102b83d` não foram compilados sozinhos; a árvore final foi (o `CancelamentoTests` de `554c613` saiu do índice sem o teste da 30.5, que entrou em `cad4149`).
- As tolerâncias ficaram no manifesto e em `scripts/captura/tolerancias_definitivas.json`; o `docs/decisoes-limiares.md` não mudou, porque nenhum limiar mudou.

## Correções da revisão de fora (mensagem do conductor durante o trabalho)

| Nº | Como ficou |
|---|---|
| 1 | `revisao-fase6-e-r5a.md` copiado por nome; os logs ficaram no worktree |
| 2 | A cópia sem sirene já estava na subpasta pedida e veio antes de qualquer `swift test`; `jobs/` conferido intacto |
| 3 | Suíte inteira sozinha logo depois dos passos 1 a 6, antes da Q1; o log e os pulados estão no 24 |
| 4 | Nenhuma seção mudou de lugar; nota "Ordem de execução" no topo; Q1 e Q2 depois do 24 e das 25.1 a 25.8, sem depender do 26; linha na D29 |
| 5 | `"metricas"` só com `true`, `false` e `"v2"`; testes para `"v3"`, `1`, `null`, `"v1"` e `{}`; `render.json` igual byte a byte com `true` e `"v2"`; o único chamador só mandava booleanos |
| 6 | Propriedade 26 com músicas reais inteiras (o remix.wav e o job de Guess, e os detalhes de Guess), `cancelados >= 3` mantido; o cache de `detalhes/` conferido depois de cada cancelamento |
| 7 | Tolerâncias calibradas em Guess, confirmadas em Hot & Sexy, registradas com a origem no manifesto |
| 8 | A 30.5 usa os stems de `.stems/htdemucs/` e `triagem-2026-11-28/analise_hot.json` (Guess: a análise do cache do Python em `.stems/analises/`) |
| 9 | Nenhum resumo chegou; a 25.9, o 26 e a 25 seguem abertos; a linha 169 do `fase6-relatorio.md` não rodou |

## Riscos

- **ABI 3.** Quem chamar `rm_medir_audio` esperando `{"lufs_integrado": …}` no topo quebra. Dentro do pacote, o único chamador (`MotorNativo.medir`) mudou junto; nada fora do pacote usa a ABI.
- **Custo do `"v2"`.** O render com `"v2"` guarda uma cópia da entrada do limiter e duas somas de buses (cerca de 220 MB a mais numa música de 3,5 min) e calcula dois cromas e um onset; o tempo não foi medido à parte (M4).
- **Redução de ganho.** A métrica nativa mede só o limiter; a da triagem misturava a compensação. Quem comparar com números antigos precisa tirar `limiter_compensacao_db`.
- **Definições da Q1 sem A/B.** O limiar de −24 dB e os 120 ms das pausas, a definição do choque e a do fluxo são escolhas desta tarefa; a 30.6 e as sessões da Q1 podem mudá-las.
- **Testes locais.** As suítes da triagem e dos detalhes leem `.stems/` (dados do usuário, não Python) e ficam desligadas num clone sem eles.
