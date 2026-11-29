# Fase 5, parte 2: pipeline, telas e Gemini real (tasks 21 a 23.4)

Data: 2026-11-29. Pacote: `macos/RemixStudio`. Commits locais no `main`, a pedido do usuário, sem push: ver "Commits" no fim.

## Passo 1: a falha de `MotorNativoTests.cancelamentoDuranteAChamada`

**Causa.** O cancelamento não se perdia. O teste media o tempo na volta do pool cooperativo, não no motor.

- O motor para no passo seguinte ao cancel, cerca de 12 ms depois.
- O tempo do teste só fechava quando a continuação depois de `await tarefa.value` ganhava uma thread do pool.
- Na suíte inteira, o pool fica ocupado pelos testes pesados (nos logs da Fase 4, dezenas de testes terminam juntos aos 13,4 s). Então a medida dava 3,7 s, e o teste inteiro levava 7 a 16 s.
- A rodada 4 da Fase 4 (job até o fim, sem erro) era do desenho antigo do teste: o cancel saía de um `Task.sleep` do próprio teste, que acordava depois dos 5 s do job.

**Evidência** (experimento temporário, apagado depois):

| Medida | Resultado |
|---|---|
| Pool lotado de propósito logo depois do cancel (20 tarefas bloqueando 3 s em 10 threads), 3 rodadas | motor parou 11,3 a 12,4 ms depois do cancel; o teste retomou 6,00 s depois |
| Corrida entre o cancel e o registro do job em `noMotor`: 400 cancels de 0 a 1 ms depois de criar a `Task` | 400 `CancellationError`, 0 perdidos |

A corrida não existe: `withTaskCancellationHandler` roda o handler na hora se a `Task` já foi cancelada, e `noMotor` chama `Task.checkCancellation()` antes do C.

**Conserto** (só no teste; `MotorNativo.noMotor` e `ponte/job.cpp` não mudaram):

- O tempo conta do `tarefa.cancel()` até a chamada C voltar, os dois medidos na thread em que acontecem.
- O `Gatilho` passou a guardar o instante em que a ação roda de fato, também quando o `aoDisparar` chega depois do disparo.
- O teste agora espera 2,5 s antes de olhar o resultado. Isso reproduz o observador atrasado da suíte em qualquer rodada.
- O limite de 2 s não mudou. Nada foi marcado como instável.

**TDD.**
1. Vermelho: com a espera de 2,5 s e a medida antiga, o teste falhou sozinho em `MotorNativoTests.swift:124` com 2,413 s.
2. Verde: com a medida no motor, passou 3 de 3 rodadas sozinho e 1 de 1 com o pool lotado em paralelo.

## Fase 4: sessões ABX da 19.11 (pedido do usuário no meio do trabalho)

Resumo trazido pelo usuário. Ids, sementes, linhas de base e acertos conferidos nos `sessao.json` de `~/Library/Application Support/RemixStudio/AB/` (8 de 8 ensaios respondidos em cada). O agente não respondeu nenhum ensaio.

| Música | Sessão | Semente | Acertos | p | Resultado |
|---|---|---|---|---|---|
| Guess | `03FF9CE0-1DDA-4335-AB0F-7E464BCD9169` | 20261201 | 3 de 6 (IC95 12%-88%) | 0,6562 | não distinguiu |
| Hot & Sexy | `D68449DA-D3D1-42D6-816D-23C8D1584D27` | 20261202 | 5 de 6 (IC95 36%-100%) | 0,1094 | não distinguiu, perto do limite |

19.11 marcada `[x]` em `tasks.md`, com o resultado. A 18 já estava `[x]`. 20 e 19: ver "Resultado do swift test".

## Subtasks

| Subtask | Código | Teste |
|---|---|---|
| 21.1 | `Sources/RemixCore/State/FilaDeJobs.swift` | `FilaDeJobsTests` (6) |
| 21.2 | `Sources/RemixCore/State/Pipeline.swift` | `PipelineTests` (9) |
| 21.3 | `Sources/RemixCore/Persistencia/ImportacaoPython.swift` | `ImportacaoPythonTests` (2) |
| 22.1 | `Sources/RemixStudio/State/EstudioStore.swift`, `Views/Shell/JanelaPrincipalView.swift` | build e abertura do app |
| 22.2 | `Views/Fonte/FonteView.swift`, `Views/Direcao/DirecaoView.swift` | `EstudioTests` (chips, stems prontos, opções) |
| 22.3 | `Views/Player/PlayerView.swift`, `Sources/RemixCore/Audio/Player.swift` | `EstudioTests` (forma de onda, troca do player) |
| 22.4 | `Views/Analise/AnaliseView.swift`, `Views/Critica/CriticaView.swift` | `EstudioTests` (relatório gravado) |
| 22.5 | `Views/Plano/PlanoView.swift` | `EstudioTests` (editor do plano) |
| 22.6 | `Views/Shell/Comandos.swift` | build |
| 22.7 | `Views/Ajustes/AjustesView.swift` | build |
| 23.1 | `Tests/RemixCoreTests/GeminiRealTests.swift` | desligado por padrão (conferido: pulado) |

Marcadas `[x]`: 21, 21.1 a 21.3, 22, 22.1 a 22.7 e 23.1. Ficam abertas: 23 (por 23.2 a 23.4) e 24.

**21.1.** `AcaoDoJob`, `EstadoDoJob`, `OpcoesDoJob` (campos da paridade, padrões da GUI) e as faixas de progresso do Componente 6.
`FilaDeJobs` roda no MainActor, um job por vez, em ordem. Cancelar um job na fila o tira da fila; cancelar o que roda cancela a `Task`, e o `noMotor` liga a flag do motor.
O progresso fino do motor passa por um limite de cerca de 20 atualizações por segundo.

**21.2.** As 6 ações seguem `_rodar_pipeline` (`remixer/web.py`), com os mesmos textos de log e as mesmas faixas.
- Planejador automático: Gemini com chave, regras sem chave.
- `renderizar`: o plano do editor, senão a versão atual, senão planeja.
- Revisão só com LLM, no mesmo job, com relatório não ok. Se falha: "Revisão automática ignorada (<erro>); mantido render inicial.".
- Plano do LLM reprovado: "O LLM não conseguiu gerar um plano válido:" com os erros.
- Harmonia só com `harmonia_original` ou revisão com LLM: `harmonia.wav`, senão `other.wav`, senão o HPSS do instrumental gravado como `harmonia.wav`.
- Base da análise: `bass` ou `instrumental`; harmonia: `other` ou `instrumental`.
- Samples a 44.100 Hz, mantendo os canais. Plano editado validado antes do motor.
- Acima do limite de memória: a mensagem do motor mais "Use o preview parcial (Saída ▸ Preview parcial) ou desligue “Exportar stems”.".
- `separar` só aceita stems prontos e stems dos caches (importados do Python). Sem eles, diz que a separação nativa chega na Fase 6.
- Cada render vai para `renders/<job>/` (`remix.wav` PCM_24, `arranjo.mid`, `plano.json`, `relatorio.json`, `render.json`, `stems/`), registrado no `projeto.json` com perfil `v1`.

Teste de integração com a música sintética, nos 6 estilos das regras a 124 BPM: o plano é igual ao do Python. Também batem os marcos, os problemas e o texto da crítica, o tamanho do `remix.wav` e os bytes do MIDI (`midi/sintetica/regras_<estilo>.mid`). 36,5 s.

**21.3.** A importação faz, nesta ordem:
- Copia `.stems/htdemucs/*` para os caches, numa pasta temporária renomeada no fim. No APFS, `copyItem` clona e não ocupa espaço.
- Cria um projeto por música das sessões.
- Traz os `plano.json` como versões "importado" (validadas pela análise nativa) e os `remix.wav` como renders "Python (linha de base)".
- Põe `5be1a1ff214444f2` no projeto de Guess e `e1358f4eed6c4985` no de Hot & Sexy, pela chave da música.
- Para job sem música: compara um render curto da 1ª seção em cada candidata (correlação dos 8 s iniciais) e devolve a candidata para confirmar.
- Lista o que pulou, com o motivo. Rodar de novo não duplica nada.

**Decisão:** a mesma música em duas sessões vira um projeto só. A sessão `c62c221ec34e48c2` tem Guess e Hot & Sexy, e as duas músicas também têm sessões próprias. Um projeto por sessão daria dois projetos de cada música.

**22.** O `EstudioStore` (`@Observable`) é o único caminho das views até o `Pipeline`, a `FilaDeJobs`, o player e a persistência.
Ele usa o mesmo `MotorNativo` da tela A/B, então há um job do motor por vez no app inteiro.
A lógica que não depende do SwiftUI ficou no `RemixCore`, para os testes alcançarem: `ChipDeDirecao`, `EditorDoPlano`, `StemsProntos`, `FormaDeOnda`, `PlayerDoEstudio`, o mapeamento das opções para o `projeto.json` e a leitura do `relatorio.json` e do `render.json` gravados.
- Os chips batem com os de `remixer/web_ui.html` (o teste lê o arquivo enquanto ele existir).
- JSON malformado mostra "JSON do plano inválido: <motivo> (linha L, coluna C)" e leva o cursor ao erro.
- A chave do Gemini só é lida quando o usuário escolhe o Gemini, abre Ajustes ▸ Gemini ou roda um job no modo automático.
- `REMIX_ESTUDIO_RAIZ` aponta projetos e caches para outra pasta, para testes manuais.
- O `RaizView.swift` provisório saiu.

**Também mudou.** `RepositorioDeProjetosEmDisco.atualizar(_:_:)` lê, muda e grava o `projeto.json` sem suspender no meio. A fila e as telas mexem no mesmo arquivo, e `carregar` seguido de `salvar` perderia gravações. Teste: `AtualizacaoDoProjetoTests` (41 atualizações simultâneas, nenhuma perdida).

**23.1.** Atrás de `REMIX_TESTE_GEMINI=1`:
- `planejar` e `revisar` em `gemini-4-hydrogen` e em `gemini-3.8-flash`. A revisão parte do plano das regras e da crítica não ok da música sintética.
- Uma sessão de `planejar` no `gemini-3.7-flash`.
- Cada teste confere só que o plano final é válido e imprime linhas "GEMINI REAL …" para o registro do checkpoint.

**23.4.** Não feita: depende do resultado de 23.3. Nota em `tasks.md`.

## Comandos

```
cd macos/RemixStudio
export TMPDIR=/Users/thiagosouza/remix-llm/.build/tmp
swift build --disable-sandbox --build-tests
swift test --disable-sandbox --filter "FilaDeJobsTests|PipelineTests|ImportacaoPythonTests|EstudioTests|AtualizacaoDoProjetoTests|MotorNativoTests"
swift test --disable-sandbox                       # suíte inteira
REMIX_ESTUDIO_RAIZ=/tmp/estudio swift run --disable-sandbox RemixStudio   # o app numa pasta de teste
```

## Resultado do swift test

Duas rodadas da suíte inteira (`swift test --disable-sandbox`, logs em `.build/tmp/w5_suite*.log`):

| Rodada | Alvo | Testes | Suítes | Resultado |
|---|---|---|---|---|
| 1 (14:55) | RemixMotorTests | 178 | 44 | verde, 470 s, com `cancelamentoDuranteAChamada` |
| 1 | RemixCoreTests | 150 | 32 | 14 falhas, todas "No space left on device" (disco cheio pelo swap) |
| 2 (15:05) | RemixCoreTests | 150 | 32 | **verde**, 155 s |
| 2 | RemixMotorTests | 178 | 44 | **verde**, 627 s; `cancelamentoDuranteAChamada` levou 12,3 s e passou |

Na rodada 2, o núcleo rodou antes do motor, para não pegar o swap dos testes pesados. Os 2 testes de `GeminiRealTests` contam como pulados.

Com a suíte verde e a 19.11 anotada, todos os critérios da 20 estão cumpridos. Marquei 20 e 19 `[x]`, com o fechamento na 20.

**App aberto por outra pessoa.** Às 15:00, um `RemixStudio` aberto com `REMIX_ESTUDIO_RAIZ=.build/tmp/estudio-smoke` (não fui eu) criou projetos ali:
- a música de teste, com um remix das regras e um plano editado renderizado (os dois renders completos: `remix.wav`, MIDI, plano, relatório);
- um projeto com "Hootie Frutti - KATSEYE.mp3".

Deixei a pasta (cerca de 130 MB) e o app como estavam.

## O que espera o usuário

1. **23.2:** definir a chave em Ajustes ▸ Gemini ou importar do `.env`. O agente não leu o `.env` nem o Keychain.
2. **23.3:** rodar as sessões reais. Cada execução custa dinheiro: `REMIX_TESTE_GEMINI=1 swift test --disable-sandbox --filter GeminiRealTests`. Trazer as linhas "GEMINI REAL".
3. **23.4:** com o resultado do `gemini-3.7-flash`, registrar no catálogo. Se ele não responder pela Interactions API, escolher entre o `TransporteGenerateContent` e tirá-lo do catálogo.
4. **Opcional:** importar os dados do Python em Ajustes ▸ Armazenamento (pasta `.stems`). A importação real não foi rodada.
5. **24:** checkpoint da Fase 5, fora desta tarefa.

## Riscos

- **TDD.** No passo 1 vi o teste falhar pelo motivo certo. Nas tasks 21 e 22, cada arquivo de teste veio antes do código, mas o vermelho que vi foi só o de compilação (tipos que não existiam), não cada asserção falhando.
- **Telas sem clique.** As views e o `EstudioStore` não têm teste de unidade. Conferi o build e o app aberto por 7 s numa pasta de teste, sem falha. Não percorri as telas nem toquei áudio. O uso das 15:00 (acima) gerou os renders esperados, mas não vi a tela.
- **Comparação dos jobs sem música** (render curto mais correlação) sem teste com áudio real. Os dois jobs reais têm música conhecida e não passam por ela.
- **Disco.** Na rodada 1 o disco encheu com o swap dos testes pesados do motor. Depois o sistema liberou espaço: 31 GB livres às 15:19. Cada render da música sintética tem cerca de 40 MB, e o teste apaga cada um logo depois.
- **Chave do Gemini.** No modo automático, todo job lê o Keychain para decidir o planejador, como o `tem_chave_gemini()` do Python. Na primeira vez, o macOS pode pedir permissão ao usuário.

## Commits

No `main`, sem push, com `git add` por caminho (sem `.kiro/settings/`):

| Commit | Mensagem |
|---|---|
| `e2e9f0e` | test: mede o cancelamento na thread do motor, não na volta do pool cooperativo |
| `7d03c44` | feat: pipeline, fila de jobs, importação do Python e telas do estúdio (Fase 5 parte 2, tasks 21-23.1) |

Este relatório entrou no `7d03c44`. Os hashes acima vêm num commit `docs:` logo depois.
