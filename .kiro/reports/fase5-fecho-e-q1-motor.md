# Fecho da Fase 5 (23.4 e checkpoint 24) e Q1 do motor (30.1 a 30.5)

Data: 2026-11-29 (-04). Item `it_15ddaa4c`. Pacote: `macos/RemixStudio`. Caminhos curtos partem dessa pasta.

Rascunho: as seções da Q1, os comandos finais, os commits e os riscos entram no fim do trabalho.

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
