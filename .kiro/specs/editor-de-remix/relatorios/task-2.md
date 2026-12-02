# Task 2: área de trabalho, timeline só de leitura, transporte, barra de status e tema (RemixStudio)

Item `it_aa764317`, linha UI. Worktree `/Users/thiagosouza/remix-llm-ui`, branch `ui/editor-nivel-a`. Começou às 20:48 de 2026-12-01 (-04), com 180 min. A noite e a espera pela permissão do macOS gastaram esse orçamento. Retomada em 2026-12-02 às 14:10 e às 14:32, com 90 min. Commits só locais, sem push. Os logs ficam em `/Users/thiagosouza/remix-llm-ui/.build/tmp/editor/`, e as capturas em `/Users/thiagosouza/remix-llm-ui/.build/tmp/editor/capturas/` (fora do git).

## Resumo

- As subtasks 2.1 a 2.5 foram feitas, com um commit cada. Antes delas entraram um commit de docs com as correções da R4 e um commit com o TDD do `RelogioDoArranjo` (R4-M5).
- R4-M5 teve TDD: o vermelho falhou em 5 expectativas pelo motivo certo, e o verde passou nos 15 testes da suíte.
- O alvo `RemixCoreTests` inteiro passou pela trava, sem `REMIX_REFERENCIAS_LOCAIS`: 257 testes em 48 suítes, código 0.
- O build do app pela trava deu código 0, sem avisos nos arquivos do editor.
- A conferência à mão foi feita sem cliques, porque a permissão Acessibilidade deu `false` em todos os testes. Conferi o que dá sem clique: o build, a abertura pela trava com as pastas de teste, três capturas e a chave `editor.tema`. O resto fica "não conferido" e vai para a parada da task 3.
- O último commit de código é `63f4adc`, sobre o `main` `b275d45`. O hash do commit deste relatório vai no `done`.

## Antes do código

| Passo | Resultado |
|---|---|
| rebase às 20:50 de 01/12 | no `main` `1995c30` (a 34.1, a 34.4 e a 34.6 da outra linha), sem conflito |
| `ProjetoView` | `git diff 8ae12a0 1995c30 -- .../Views/Shell/JanelaPrincipalView.swift` vazio: nenhum painel novo |
| commit de docs `bd6dbce` (era `9a2e761`) | R4-M1, R4-M2, R4-M3 e R4-M6; R4-I1, R4-M5 e R4-M7 na 2.3, na 2.4 e na conferência; a linha "Correção (R4-M1)" no `task-1.md` |
| `df -h /Users/thiagosouza` | 11 GB livres às 21:08 de 01/12; 14 GB às 14:22, 14:38 e 15:31 de 02/12 |
| rebase às 14:04 de 02/12 | no `main` `b275d45`, sem conflito. Esse commit só traz docs da outra spec: `git diff --stat 1995c30 b275d45 -- macos` sai vazio |
| `ProjetoView` de novo | `git diff 1995c30 b275d45 -- .../JanelaPrincipalView.swift` vazio |
| código depois do rebase | `git diff --stat 2c95042 63f4adc -- macos` vazio: é o mesmo código que passou nos testes |
| citações de linha | o `b275d45` muda `app-nativo-macos/design.md` a partir da linha 1675 e o `tasks.md` dela na linha 796; a única citação deles na spec do editor é `design.md:1320-1364`, que não anda |

## Subtasks

### 2.1 Ponte e estado do editor (`0a7b1c9`)

- `Sources/RemixStudio/State/EstudioStore+Editor.swift` (novo): `pasta(doRender:)` pelo `repositorio.resolverCaminho(render.pasta, campo: "renders.pasta", em:)`. Dá `nil` sem projeto ou com um caminho que sai da pasta do projeto.
- `Sources/RemixStudio/Editor/EditorDoRemix.swift` (novo): o `@Observable` da janela.
  - `textoMudou` lê o `DocumentoDoPlano` uma vez por mudança do texto e refaz as faixas e a validação (`EditorDoPlano.verificar` com a análise e os stems).
  - A seção escolhida que some vira a última que existe. Com o JSON quebrado, ela fica como estava.
  - `rendersMudaram` lê o Render de Referência (`RenderDeReferencia.escolher`, com o `remix.wav` no disco) e o render que o estúdio abriu (`renderAtual`). De cada um lê o `plano.json`, os marcos do `render.json`, o `metricas-v2.json` e a lista de `stems/`.
  - O relógio usa o `bpm` e o total de compassos do `plano.json` desse render e os marcos do `render.json` dele (R1-M3, R4-M5). O editor não lê o `estudio.marcos`.
- A `AreaDeTrabalhoView` recria o `EditorDoRemix` a cada projeto (`.id(estudio.projeto?.id)`).

### 2.2 `AreaDeTrabalhoView` com os painéis de hoje (`63f4adc`)

- Arquivos novos: `Sources/RemixStudio/Editor/AreaDeTrabalhoView.swift`, `InspectorDoEditorView.swift` e `PainelDeBaixoView.swift`. Diff de uma linha em `JanelaPrincipalView.swift:17`: `ProjetoView()` virou `AreaDeTrabalhoView()`. O `ProjetoView` ficou no arquivo, sem uso.
- Um `VSplitView`: em cima, um `HSplitView` com a timeline e o inspector; embaixo, o painel de baixo na largura toda. A barra de status fica no `safeAreaInset` de baixo. O transporte e dois botões (painel de baixo e inspector) ficam na barra, junto da `BarraDeFerramentas` de hoje.
- Só a visibilidade vai para `@SceneStorage` (`editor.mostrarInspector` e `editor.mostrarPainelDeBaixo`); o tamanho das divisórias não (R1-M4).
- Inspector: Seção (o nome e os compassos da seção escolhida; os campos chegam na task 5), Plano (vazia) e Projeto, com `FonteView`, `DirecaoView`, `PlanejadorView` e `SaidaView`, nessa ordem.
- Painel de baixo: Grade e Mixer (vazias), JSON (avançado) com o `PlanoView`, Log com o `ProgressoView`, Player, Análise, Crítica e Diagnóstico. A aba inicial é a JSON (avançado).
- Em cima do Player, da Crítica e do Diagnóstico, a linha "Render do estúdio: `<job>` (completo)" ou "(preview, seções N)" (R1-M12).
- O `.dropDestination` e o `.navigationTitle` do `ProjetoView` foram repetidos, iguais.

### 2.3 `TimelineDoArranjoView` só de leitura (`d117794`)

- A régua num `Canvas`, com os rótulos no passo da `LayoutDaTimeline`; o clique nela leva a cabeça àquele compasso.
- Um botão por bloco, com o rótulo de acessibilidade do Req 11.3 e o ícone de filtro; o clique escolhe a seção.
- As faixas medidas (a opacidade segue o LUFS) ou as tracejadas pelo plano, com legenda diferente; o aviso de plano mudado e o de filtro.
- O `job` do Render de Referência e, quando o transporte toca outro, o render que ele toca.
- A cabeça de leitura num desenho à parte; zoom com −, Ajustar, + e pinça.
- R4-M7: com o texto vazio, a timeline mostra "sem plano". Com o JSON quebrado ou `compassos` em texto, mostra a mensagem do `DocumentoDoPlano` (com linha e coluna, quando há) no lugar dos blocos.

### 2.4 Transporte e barra de status (`9c5c7df`), com o TDD do `RelogioDoArranjo` (`8ef40c3`)

- `TransporteDoEditor` (`ToolbarContent`): ⏮, tocar e parar, "compasso.tempo  m:ss / m:ss · BPM", e Arranjo | Preview, com o Preview desligado até a task 6. Toca o `PlayerDoEstudio` de hoje, na faixa Remix. O valor de acessibilidade é "compasso N, tempo T, M minutos e S segundos".
- R4-I1: com `estudio.renderAtual?.secoes` não vazio, a cabeça não aparece no arranjo, o clique na régua não faz nada e o compasso vira "–.–". A barra de status diz "O estúdio tocou um preview (seções N): a cabeça de leitura fica fora do arranjo".
- R4-M5: os marcos vêm do `render.json` do render que toca, lido pela `pasta(doRender:)`. Sem marcos, `andar` para no total de compassos do `plano.json` desse render. O comentário do atalho velho (`RelogioDoArranjo.swift:41-42`) saiu.
- `BarraDeStatusView`: o job de `fila.atual` (ação, etapa, barra e porcentagem), "Na fila" para o job do estúdio que espera, e Cancelar só com `estudio.ocupado`, que é o job do estúdio. Mostra também a validação do texto (JSON inválido, erros, válido com avisos, sem análise, sem plano) e o Render de Referência.
- Nada de `AVAudioEngine`.

### 2.5 Tema (`aaef8f7`)

- `Theme/Tema.swift`: `Tema.Escuro` (fundo `#1d1d1d`, painel `#242424`, elevado `#2c2c2c`, acento `#2d8ceb`, cantos de 3 pt) e `TemaDoEditor` (`sistema` e `escuroFixo`, na chave `editor.tema`).
- `Sources/RemixStudio/Editor/ComandosDoEditor.swift` (novo): Visualização ▸ Tema, com `CommandGroup(after: .toolbar)`. O `RemixStudioApp.swift` ganhou uma linha: `.commands { ComandosDoEditor() }`.
- Na área de trabalho: `.preferredColorScheme(tema.esquema)` (R1-I6), `.tint`, e no escuro fixo `.toolbarBackground(Tema.Escuro.elevado)` com `.toolbarBackgroundVisibility(.visible)`.
- Sem teste de unidade, como a 2.5 pede.

## TDD do `RelogioDoArranjo` (R4-M5)

Pelo script da trava, de `/Users/thiagosouza/remix-llm-ui/macos/RemixStudio`, com `TMPDIR=/Users/thiagosouza/remix-llm-ui/.build/tmp`.

| Log | Comando | Código | Horário (01/12) | Resultado |
|---|---|---|---|---|
| `2.4-vermelho-interrompido` | `swift test --disable-sandbox --filter EditorLayoutTests` | 143 | 21:06:00-21:06:28 | esperou a trava da R10 desde 20:56; o script recebeu TERM no meio do build do motor, quando a vez da chat caiu; não conta |
| `2.4-vermelho` | idem | 1 | 21:09:44-21:11:11 | 15 testes, 1 falha com 5 expectativas (`EditorLayoutTests.swift:243, 245, 246, 247, 250`): `andar` passava do fim, por exemplo `andar(-1, de: 163)` dava 162 e, com 0 compassos, `andar(1, de: 0)` dava 2 |
| `2.4-verde` | idem | 0 | 21:13:06-21:13:11 | 15 testes passam |

O vermelho rodou contra um esboço com a API do design: o `init(bpmDoRender:marcos:compassosDoRender:)` já guardava o total, mas o `andar` não o usava. O teste novo também confere que, com marcos, valem os marcos, e não o total.

## Builds e a suíte

| Log | Comando | Código | Horário | Resultado |
|---|---|---|---|---|
| `2-build` | `swift build --disable-sandbox` | 0 | 01/12 21:15:55-21:15:59 | "Build complete! (2,28 seg)" |
| `task2-remixcoretests` | `swift test --disable-sandbox --filter RemixCoreTests`, com `env -u REMIX_REFERENCIAS_LOCAIS` | 0 | 01/12 21:18:20-21:46:57 | "Test run with 257 tests in 48 suites passed after 231.599 seconds" |
| `2-build-63f4adc` | `swift build --disable-sandbox` | 0 | 02/12 14:38:04-14:38:11 | "Build complete! (3,75 seg)"; 0 avisos e 0 erros no log |

- A suíte rodou em `2c95042`, que tem o mesmo código de `63f4adc`.
- O Mac dormiu de 21:21:07 a 21:46:27, com a tampa fechada (`pmset -g log`: "Clamshell Sleep", "Thermal Emergency Sleep" e "Maintenance Sleep"). A rodada parou e terminou depois do despertar, com código 0. Ela não foi cortada, então não rodou de novo, pela regra do condutor.
- Nenhum log de build tem aviso nos arquivos do editor.

## Conferência à mão

### Por que sem cliques

| Quando | `permissoes.js` (Acessibilidade) | `gravacao.js` (Gravação de Tela) |
|---|---|---|
| 01/12 21:11 | `acessibilidade=false` | não rodou; o `screencapture` da janela funcionou às 21:17 |
| 02/12 14:01:11 | `acessibilidade=false` | não rodou |
| 02/12 14:22:11 | `acessibilidade=false` | não rodou |
| 02/12 14:36:44 | `acessibilidade=false` | não rodou |
| 02/12 15:31 | `acessibilidade=false` | `gravacao_de_tela=true` |

- O teste é `/usr/bin/osascript -l JavaScript`. Ele chama `AXIsProcessTrusted` e `CGPreflightScreenCaptureAccess`, que só leem e não abrem aviso.
- O `osascript` é filho do `zsh` do agente. O `zsh` é filho do pid 20273, o binário `/Applications/KiroCrew.app/Contents/Resources/backend-dist/kas/0.66.117-node22.23.4/node/node-v22.23.4-darwin-arm64/bin/node`. O ambiente tem `__CFBundleIdentifier=com.amazon.kiro.crew` e `KIROCREW_SANDBOX_LEVEL=standard`.
- O usuário liberou a Acessibilidade para o KiroCrew e reabriu o app, e o teste seguiu `false`. Não conferi se o macOS olha o `KiroCrew.app` ou esse `node`. Quem quiser liberar depois precisa saber qual dos dois.
- O app não tem variável de ambiente nem chave do `defaults` que abra um projeto (só `REMIX_ESTUDIO_RAIZ`, `REMIX_AB_RAIZ`, o argumento `--abrir-ab` e as chaves do Gemini e da separação). O código do app não mudou para a conferência.

### Como abri o app

Sempre pelo script da trava, com `REMIX_ESTUDIO_RAIZ=/Users/thiagosouza/remix-llm-ui/.build/tmp/editor/estudio` e `REMIX_AB_RAIZ=/Users/thiagosouza/remix-llm-ui/.build/tmp/editor/ab`. Usei `TRAVA_PASSO_S=1` e `TRAVA_LIMITE_S=2`, para não ficar esperando a outra linha. Fechei com TERM no pid do app; o script soltou a trava e gravou 143.

| Log | Horário | O que foi |
|---|---|---|
| `app` | 01/12 21:17:04-21:17:59 | captura 01 |
| `app-2` | 02/12 14:39:31-14:39:35 | a captura falhou ("could not create image from window"): ela saiu 2 s depois de a janela nascer, quando a janela ainda tinha 1324x832 |
| `app-3` | 02/12 15:31:49-15:31:56 | captura 02, com 6 s de espera |
| `app-4` | 02/12 15:32:34-15:32:41 | captura 03, com `editor.tema` em `escuroFixo` |

### Cliques de fora do agente

O agente não mandou nenhum clique: o processo dele não tem Acessibilidade. Mesmo assim, a janela de teste mudou duas vezes enquanto estava aberta:

- O "Projeto 1" foi criado às 21:17:35 de 01/12, com o app de teste aberto. Ele está vazio (sem música, sem plano, Planejador no Automático) e fica só na pasta de teste.
- Na abertura das 15:32:34, alguém escolheu o "Projeto 1" na lateral e a aba Grade, nos 7 s em que a janela ficou aberta. A aba inicial do código é a JSON (avançado). É o que aparece na captura 03.

Nenhum job rodou: o log não mostra job, e a pasta do projeto só tem o `projeto.json`, com a hora de 21:17:35.

### Itens

| # | Item | Resultado | Prova |
|---|---|---|---|
| 1 | Planejador ▸ Regras, o primeiro passo | não conferido: pede clique | — |
| 2 | "Gerar remix completo" | não conferido: pede clique. Nenhum render foi feito, nem o completo nem o preview "4" | — |
| 3 | a janela abre com a lateral de projetos, a barra de hoje, a timeline, o inspector e o painel de baixo | conferido na captura 03: a lateral com o "Projeto 1", a `BarraDeFerramentas` de hoje, o transporte, os dois botões dos painéis, a timeline, o inspector (Seção, Plano e Projeto) e o painel de baixo com as 8 abas, mais a barra de status ("Nenhum job rodando", "Sem plano", "Sem render de referência") | capturas 02 e 03 |
| 4 | o arrastar de uma música funciona | não conferido: pede arrastar | — |
| 5 | cada painel de hoje no lugar da tabela do design, funcionando como antes | em parte: a captura 03 mostra a Fonte e o começo da Direção no Inspector ▸ Projeto, e a aba Grade vazia. As outras abas e o funcionamento pedem clique | captura 03 |
| 6 | os blocos batem com o plano; a régua troca o passo com o zoom; clicar num bloco escolhe a seção | não conferido: o projeto de teste não tem plano, e criar um pede clique. A conta está nos testes da task 1 (`EditorLayoutTests`) | — |
| 7 | sem stems, as faixas vêm do `metricas-v2.json`; editar o JSON muda os blocos e mostra o aviso | não conferido: sem render | — |
| 8 | tocar move a cabeça e para no fim; o player da aba Player também move o transporte | não conferido: sem render | — |
| 9 | Preview parcial "4", Renderizar, tocar: a cabeça não anda nos blocos do começo, e a barra de status avisa (R4-I1) | não conferido: sem render | — |
| 10 | JSON quebrado e `compassos` em texto: a mensagem no lugar dos blocos (R4-M7) | não conferido o erro: pede digitar no JSON. Conferido o texto vazio: "sem plano" no lugar dos blocos, com os botões de zoom desligados, e "Sem plano" na barra de status | captura 03 |
| 11 | as abas Player, Crítica e Diagnóstico mostram o `job` | não conferido: pede clique nas abas, e o projeto não tem render | — |
| 12 | as duas opções do tema, com as capturas da área de trabalho no claro e no escuro do sistema e no escuro fixo | em parte: o escuro fixo com a área de trabalho (captura 03); o seguir o sistema só na tela sem projeto, no escuro do sistema (capturas 01 e 02). O claro do sistema não, porque mudar a aparência do macOS é mexer nos Ajustes. A área de trabalho no seguir o sistema pede abrir um projeto | capturas 01, 02 e 03 |
| 13 | o `toolbarBackground` no escuro fixo (2.5) | a barra saiu opaca. Na captura 03 a parte vazia da barra é cinza neutro, `#3a3a3a`, a mesma cor da barra de status, que usa `Tema.Escuro.elevado`. Na captura 02 (seguir o sistema) a barra é `#383636`, com o tom do vidro | `pixels.js` sobre as capturas |
| 14 | `editor.tema` volta ao valor de antes (R1-M14) | conferido: antes, a chave não existia; ficou `escuroFixo` só durante a abertura das 15:32:34; depois, `defaults delete RemixStudio editor.tema`, e o `defaults read` diz de novo "Could not find key" | log do comando |

As cores da captura saem uns 10 pontos acima da paleta, todas por igual: a timeline dá `#272727` (fundo `#1d1d1d`), o inspector e o painel de baixo dão `#303030` (painel `#242424`), e a barra e o status dão `#3a3a3a` (elevado `#2c2c2c`).

### Capturas

| Arquivo | Quando | O que mostra |
|---|---|---|
| `/Users/thiagosouza/remix-llm-ui/.build/tmp/editor/capturas/01-janela-sem-projeto.png` | 01/12 21:17 | a janela sem projeto, seguindo o sistema (escuro), com a lateral vazia |
| `/Users/thiagosouza/remix-llm-ui/.build/tmp/editor/capturas/02-janela-63f4adc.png` | 02/12 15:31 | a janela sem projeto, seguindo o sistema, com o "Projeto 1" da pasta de teste na lateral |
| `/Users/thiagosouza/remix-llm-ui/.build/tmp/editor/capturas/03-area-de-trabalho-escuro-fixo.png` | 02/12 15:32 | a área de trabalho do "Projeto 1" no escuro fixo, com a aba Grade |

As cópias menores, em `capturas/ver/`, servem só para olhar.

## Para a parada da task 3

O usuário abre o binário já compilado (`63f4adc`), sem a trava, só para olhar:

```sh
REMIX_ESTUDIO_RAIZ=/Users/thiagosouza/remix-llm-ui/.build/tmp/editor/estudio REMIX_AB_RAIZ=/Users/thiagosouza/remix-llm-ui/.build/tmp/editor/ab /Users/thiagosouza/remix-llm-ui/macos/RemixStudio/.build/debug/RemixStudio
```

- No fim da olhada, fechar o app, antes de o agente voltar a compilar.
- Os itens 3, 5, 10 e 12 pedem só clique: abrir o "Projeto 1", trocar as abas e o tema em Visualização ▸ Tema.
- Os itens 6 a 9 e 11 pedem um render. Uma olhada sem job não os fecha. Se o condutor quiser que a olhada rode jobs, ela passa pela trava, com Planejador ▸ Regras primeiro: projeto novo começa no Automático, que pode chamar o Gemini.

## O que ficou de fora

- Os itens "não conferido" da tabela acima e os renders da conferência.
- O claro do sistema e o contraste de 4,5:1 e 3:1 (Req 11.7), que não medi.
- Os rótulos de acessibilidade (VoiceOver) não foram ouvidos nem lidos pela árvore de acessibilidade, que pede a permissão.
- Só o último commit foi compilado e testado. Os commits do meio não foram compilados um a um.
- Suítes que não rodaram: o `RemixMotorTests` inteiro, que fica para a task 11; as de referências locais (rodada sem `REMIX_REFERENCIAS_LOCAIS`); a Q1 parte 2 (`REMIX_Q1_PARTE2=1`) e o Gemini real (`REMIX_TESTE_GEMINI=1`). O `RemixCoreTests` não tem suítes lentas nem de medição.

## Riscos

- No escuro fixo, a janela só fica escura com um projeto aberto. A tela "Nenhum projeto aberto" segue o sistema, porque o tema é posto pela área de trabalho (R1-I6). No escuro do sistema isso não aparece; no claro, a tela sem projeto fica clara. Isso vem do código e não foi visto.
- Com um preview aberto no estúdio, a cabeça some do arranjo até o `MapaDoPreview` da task 6.
- Pessoas podem clicar na janela de teste durante a conferência, como na captura 03. Uma captura pode ter ações que não são do agente.
- Sem a Acessibilidade, as próximas conferências à mão (tasks 4 a 10) também não terão cliques.

## Prova dos donos

`git diff --name-status b275d45...HEAD -- macos .kiro/specs/editor-de-remix`, sem os arquivos da spec que já estavam no branch:

```text
A	.kiro/specs/editor-de-remix/relatorios/task-1.md
A	macos/RemixStudio/Sources/RemixCore/Editor/DocumentoDoPlano.swift
A	macos/RemixStudio/Sources/RemixCore/Editor/FaixasDosBuses.swift
A	macos/RemixStudio/Sources/RemixCore/Editor/LayoutDaTimeline.swift
A	macos/RemixStudio/Sources/RemixCore/Editor/RelogioDoArranjo.swift
A	macos/RemixStudio/Sources/RemixCore/Editor/RenderDeReferencia.swift
A	macos/RemixStudio/Sources/RemixStudio/Editor/AreaDeTrabalhoView.swift
A	macos/RemixStudio/Sources/RemixStudio/Editor/BarraDeStatusView.swift
A	macos/RemixStudio/Sources/RemixStudio/Editor/ComandosDoEditor.swift
A	macos/RemixStudio/Sources/RemixStudio/Editor/EditorDoRemix.swift
A	macos/RemixStudio/Sources/RemixStudio/Editor/InspectorDoEditorView.swift
A	macos/RemixStudio/Sources/RemixStudio/Editor/PainelDeBaixoView.swift
A	macos/RemixStudio/Sources/RemixStudio/Editor/TimelineDoArranjoView.swift
A	macos/RemixStudio/Sources/RemixStudio/Editor/TransporteDoEditor.swift
M	macos/RemixStudio/Sources/RemixStudio/RemixStudioApp.swift
A	macos/RemixStudio/Sources/RemixStudio/State/EstudioStore+Editor.swift
M	macos/RemixStudio/Sources/RemixStudio/Theme/Tema.swift
M	macos/RemixStudio/Sources/RemixStudio/Views/Shell/JanelaPrincipalView.swift
A	macos/RemixStudio/Tests/RemixCoreTests/EditorDocumentoTests.swift
A	macos/RemixStudio/Tests/RemixCoreTests/EditorFaixasTests.swift
A	macos/RemixStudio/Tests/RemixCoreTests/EditorLayoutTests.swift
```

Os três `M` são os diffs pequenos das notas: uma linha no `RemixStudioApp.swift`, a paleta e a chave no `Tema.swift`, e a linha 17 do `JanelaPrincipalView.swift`. Em `Tests/` só há arquivos novos desta linha; o `EditorLayoutTests.swift` é da task 1 e ganhou um teste.

## Commits

| Commit (antes do rebase de 02/12) | O quê |
|---|---|
| `bd6dbce` (`9a2e761`) | docs: as correções da R4 na spec |
| `8ef40c3` (`0e7413e`) | R4-M5: `RelogioDoArranjo` sem marcos para no total do `plano.json` |
| `0a7b1c9` (`f90d0f4`) | 2.1: a ponte e o `EditorDoRemix` |
| `aaef8f7` (`9eb80e5`) | 2.5: o tema |
| `d117794` (`c4c2534`) | 2.3: a timeline |
| `9c5c7df` (`1959c5d`) | 2.4: o transporte e a barra de status |
| `63f4adc` (`2c95042`) | 2.2: a área de trabalho e a linha 17 da janela |
| o deste relatório | `relatorios/task-2.md` e as marcas da 2.1 a 2.5 no `tasks.md` |

A 2.5 entrou antes da 2.3 porque a timeline usa o `TemaDoEditor`. A task 2 fica sem a marca até a parada da task 3, porque a conferência ainda tem itens abertos.
