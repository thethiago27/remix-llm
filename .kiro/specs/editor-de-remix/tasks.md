# Implementation Plan: editor-de-remix

## Overview

> **Situação em 2026-12-26.** As tasks 5 a 7 e a 10 não serão feitas como estão escritas: a task 12, no fim, as substitui. Da 4, a grade de
> passos saiu do app com os sons sintetizados. A 8, a 9 e a 11 eram do nível A em janela própria e ficam só como registro.

O plano entrega o editor de nível A em fatias que se podem ver: primeiro a área de trabalho com a timeline só de leitura, o tema e uma parada para o usuário; depois a grade com "Salvar versão" e o rascunho, o inspector, o preview, o mixer, os atalhos, a limpeza e o fecho. Cada fatia começa pelos tipos puros do RemixCore, com teste vermelho antes do verde, e termina na tela, conferida à mão.

Os comandos rodam em `/Users/thiagosouza/remix-llm-ui/macos/RemixStudio`. Caminhos que começam por `Sources/`, `Tests/` ou `Package.swift` são relativos a essa pasta. A base é o `main` em `aee2b40` (rebase da task 4, 2026-12-02, 15:53; depois de `1995c30`, o `main` só trouxe docs: `b275d45` e a spec da home page em `aee2b40`), no branch `ui/editor-nivel-a` (R5-M3). Tasks da outra spec são citadas pelo número.

As marcas `_Requirements:_` ficam em inglês, como na spec `app-nativo-macos`. Tarefas marcadas **Parada para o usuário** só avançam com uma resposta do usuário, que chega pelo condutor. O agente não simula a resposta.

## Notas (regras desta linha)

**Donos dos arquivos.**

- A UI cria só arquivos novos em `Sources/RemixStudio/Editor/` (inclusive `ComandosDoEditor.swift`), `Sources/RemixCore/Editor/`, `Tests/RemixCoreTests/Editor*Tests.swift` e `.kiro/specs/editor-de-remix/`.
- Diffs pequenos só nestes arquivos:
  - `Sources/RemixStudio/Views/Shell/JanelaPrincipalView.swift`: a linha 17 troca `ProjetoView()` por `AreaDeTrabalhoView()`. O `ProjetoView` fica no arquivo, sem uso, até a integração.
  - `Sources/RemixStudio/RemixStudioApp.swift`: uma linha só, `.commands { ComandosDoEditor() }`.
  - `Sources/RemixStudio/Theme/Tema.swift`: a paleta do escuro fixo e a chave do tema.
  - `Sources/RemixStudio/State/EstudioStore+Editor.swift`, novo.
- A UI não edita `Sources/RemixMotor/`, `Plano.swift`, `Validacao.swift`, `Pipeline.swift`, `FilaDeJobs.swift`, `Estudio.swift`, `Player.swift`, `Diagnostico.swift`, `Comandos.swift`, `EstudioStore.swift`, `Views/Direcao/`, `Views/Diagnostico/`, `Views/Ajustes/`, `Views/AB/`, `Package.swift`, `.kiro/specs/app-nativo-macos/` nem testes que já existem.
- Os painéis de hoje entram sem edição: também `Views/Fonte/`, `Views/Analise/`, `Views/Critica/`, `Views/Plano/` e `Views/Player/` ficam como estão.
- Se uma task precisar de um arquivo fora dos donos, ela diz a linha e o motivo no relatório e para com `question` antes de mudar.
- A cada rebase, comparar o `ProjetoView` do `main` com o da base (`git diff <base> main -- macos/RemixStudio/Sources/RemixStudio/Views/Shell/JanelaPrincipalView.swift`) e levar para a área de trabalho todo painel novo. Se um rebase der conflito num arquivo da outra linha, a task para com `question`.

**Rebase.** A task 1 começa com `git -C /Users/thiagosouza/remix-llm-ui rebase main`, se o `main` andou desde `77e8094`, e refaz as citações que andarem. Depois, rebase no fim de cada task. A 33.2 da outra spec já está no `main` (`8d67b26`), então nenhuma task espera por ela. Se um rebase trouxer a 34.12 da outra spec (`secoes[].breque` no formato 2, com validação), a task refaz o texto do Req 6.3, que ainda chama `breque` de chave que o app não conhece; a propriedade da 4.2 não muda, porque o plano de teste dela tem uma chave de fato desconhecida (R5-M5).

**TDD só no RemixCore.**

- Cada subtask de lógica nomeia o tipo puro em `Sources/RemixCore/Editor/` e o arquivo de teste. O `struct` de teste tem o nome do arquivo, para o `--filter` achar.
- Vermelho antes do verde: a primeira rodada do teste novo falha pelo motivo certo, e o log vai para `/Users/thiagosouza/remix-llm-ui/.build/tmp/editor/<subtask>-vermelho.log`; a rodada verde vai para `<subtask>-verde.log`.
- Sem `.skip`, `.only`, `.disabled` nem `withKnownIssue`. Suíte que depende de ambiente usa `.enabled(if:)`, como as que já existem.
- Cada subtask de tela traz uma lista de conferência à mão. O app não tem alvo de teste e não ganha um (`Package.swift:60-69`).

**Build, testes e app: um por vez nas duas linhas, pelo script da trava.**

- O script de uso fica fora dos worktrees: `/Users/thiagosouza/.remix-llm-trava/trava-build.sh` (cópia, não link). A fonte, no git, é `.kiro/specs/editor-de-remix/trava-build.sh`. As tasks chamam só o caminho fixo. Mudar o script é decisão do condutor.
- O dono da trava `/Users/thiagosouza/.remix-llm-compilando/dono` tem as linhas `chat:`, `pid:` (o PID de quem segura a trava), `hora:` e `comando:`. O condutor passa o caminho fixo e esse formato à outra linha.
- Todo `swift build`, `swift test`, `swift run` e toda conferência à mão que roda jobs no app passa pelo script. A única exceção é a olhada do usuário na task 3.
- O agente roda o script em segundo plano, guarda o PID (`$!`) e espera o arquivo do código de saída, para um tempo esgotado da ferramenta não deixar a trava presa.

```sh
mkdir -p /Users/thiagosouza/remix-llm-ui/.build/tmp/editor
cd /Users/thiagosouza/remix-llm-ui/macos/RemixStudio
TRAVA_CHAT="<id da chat>" \
TRAVA_CODIGO=/Users/thiagosouza/remix-llm-ui/.build/tmp/editor/4.3-verde.codigo \
TMPDIR=/Users/thiagosouza/remix-llm-ui/.build/tmp \
REMIX_REFERENCIAS_LOCAIS=/Users/thiagosouza/remix-llm/.stems/referencias \
  nohup /Users/thiagosouza/.remix-llm-trava/trava-build.sh \
    swift test --disable-sandbox --filter EditorGradeTests \
    > /Users/thiagosouza/remix-llm-ui/.build/tmp/editor/4.3-verde.log 2>&1 &
echo $! > /Users/thiagosouza/remix-llm-ui/.build/tmp/editor/4.3-verde.pid
# depois, de tempos em tempos (a espera do agente entre as leituras):
cat /Users/thiagosouza/remix-llm-ui/.build/tmp/editor/4.3-verde.codigo
```

| O que o agente lê | O que ele faz |
|---|---|
| código 0 | segue |
| outro código do comando | teste vermelho ou build quebrado: lê o log e corrige |
| 90 | a trava ficou ocupada por mais de 60 min: `blocked`, com o dono do log |
| 91 | a trava tem dono sem PID ou com PID morto: `question` ao condutor, com o dono; nunca apaga a trava |
| 92 | uso errado do script, ou a pasta do `TRAVA_CODIGO` não existe (o comando não rodou): confere o comando |
| 93 | o script pegou a trava e não gravou o dono (soltou de novo): confere o disco |
| 94 | o script não consegue criar a trava (permissão, pasta-mãe, arquivo no lugar): `blocked`, com o erro do `mkdir` do log |
| 143 | o script recebeu TERM: mandou INT ao grupo do comando e esperou até 5 s; o que sobrou levou TERM, com espera de até 10 s, e depois KILL; a trava foi solta. Um comando que morreu sozinho por TERM também dá 143: lê o log antes de rodar de novo ("recebi TERM" no log quer dizer que foi o script) |
| 130 | INT, só quando o script roda em primeiro plano; em segundo plano o INT é ignorado |
| sem arquivo de código e o PID guardado morto (`kill -0` diz "no such process") | o script morreu sem o `trap` (SIGKILL): trata como o 91, `question` com o dono |

- Trava ocupada: o script espera de 2 em 2 min e escreve o dono no log a cada espera. Na primeira espera, o agente manda `progress` com o dono.
- No primeiro cruzamento com a outra linha, se uma das duas sair com 91 em vez de esperar, o agente manda `question` ao condutor, com o dono e o log (R2-B2).
- Risco conhecido (R3-I2): um neto noutro grupo que ignora o INT pode seguir vivo depois de um cancelamento; por isso as tasks não mandam TERM ao script, e um build lento demais vira `blocked`, para o condutor decidir.
- `REMIX_REFERENCIAS_LOCAIS` aponta para as referências do `main`, só para leitura.
- O primeiro build no worktree compila o motor inteiro. Leva minutos e cerca de 1 GB em `.build` (R0, P2).
- Por subtask: os testes `Editor*` e o `swift build` do app. No fim de cada task: o alvo `RemixCoreTests` inteiro, uma vez. Na task 11: a suíte inteira, uma vez.
- Cada relatório diz que suítes não rodaram: as de referências locais sem o manifesto, as lentas (`REMIX_TESTES_LENTOS=1`) e as de medição (`REMIX_MEDIR=1`), quando for o caso.

**Teste da trava (2026-12-01: de 16:29 a 16:35 na R2, de 17:18 a 17:23 na R3).** Só travas temporárias, só comandos simples (nada de `swift`). A trava de verdade, `/Users/thiagosouza/.remix-llm-compilando`, não foi tocada; às 16:29 ela existia e era da outra linha.

`trava-build-teste.sh` (nesta pasta), com as travas em `/Users/thiagosouza/remix-llm-ui/.build/tmp/editor/trava-teste/`: na R2, 14 de 14 ok na fonte e na cópia de uso; na R3, 15 de 15 ok na fonte e, depois da instalação, na cópia de uso (casos 1 a 14; o 12 tem duas conferências).

| Caso | Esperado | Resultado |
|---|---|---|
| 1. `sleep 2` | 0, trava solta | ok |
| 2. `false` | 1, trava solta | ok |
| 3. TERM no script durante `sleep 37` | 143, o filho parado, trava solta | ok |
| 4. Trava ocupada com PID morto | 91, trava e dono intactos | ok |
| 5. Trava ocupada sem dono (sem PID) | 91 depois da graça, trava intacta | ok |
| 6. Trava ocupada por PID vivo além do limite (passo 1 s, limite 3 s) | 90, o dono no log a cada espera, trava intacta | ok, 3 esperas |
| 7. Trava que se solta durante a espera | pega, roda `true`, 0 | ok |
| 8. Sem comando | 92 | ok |
| 9. TERM com um neto rodando (o caso C da R2) | 143, o neto também parado, trava solta | ok |
| 10. A trava é um arquivo | 94, "File exists" no log | ok |
| 11. A pasta-mãe da trava não existe | 94, "No such file" no log | ok |
| 12. A trava de X é apagada e Y a pega | X não solta a de Y; Y solta a própria no fim | ok, 2 de 2 |
| 13. A pasta do `TRAVA_CODIGO` não existe | 92, sem pegar a trava e sem rodar o comando | ok |
| 14. TERM no script; o comando ignora o TERM (o N1 da R3) | 143 em menos de 18 s, "mando KILL" no log, trava solta | ok: 15 s na fonte, 16 s na cópia de uso |

Nos casos 3, 9 e 14, o INT ao grupo não para nada: o comando, lançado em segundo plano, herda o INT ignorado. O log diz "não parou em 5 s com INT; mando TERM", e cada um desses casos leva 5 s a mais.

O teste da R2 (`/Users/thiagosouza/remix-llm-gemini/.kiro/reports/editor-r2/trava-r2-teste.sh`), numa cópia com a pasta de saída trocada para `/Users/thiagosouza/remix-llm-ui/.build/tmp/editor/trava-r2/` (o resto igual), para não sobrescrever os resultados da R2:

| Caso | Antes (R2, 16:15) | Agora (16:34) |
|---|---|---|
| A. 5 chamadas ao mesmo tempo | 0 0 0 0 0, sem sobreposição | igual |
| B. Trava apagada à mão; Y pega | X soltou a trava de Y | X não mexe; Y solta a própria |
| C. TERM com neto | o neto seguiu vivo | o neto parou |
| D. INT em segundo plano | ignorado, saiu com 0 | igual, agora documentado |
| E. KILL no script | trava presa, sem código, filho vivo; a próxima 91 | igual (o agente trata como 91 pelo PID) |
| F1. A trava é um arquivo | laço sem fim, calado | 94 |
| F2. Pasta-mãe que falta | laço sem fim, calado | 94 |
| G. Espaços | ok | ok |
| H. Chamado de dentro do `main` | ok | ok |
| I. Pasta do código que falta | o comando rodava, o código se perdia | 92 antes de rodar |
| J. Comando que não existe | 127 | 127 |
| K. TERM durante a espera | 143, a trava do outro intacta | igual |

Na R3 (17:19 a 17:20), a mesma cópia deu o mesmo resultado nos 12 casos, e nenhum limite de tempo mudou. Só o caso C passa pela espera do INT: o código sai 5 s depois do TERM, e o teste espera até 10 s.

O teste da R3 (`/Users/thiagosouza/remix-llm-gemini/.kiro/reports/editor-r3/trava-r3-teste.sh`), numa cópia com a pasta de saída trocada para `/Users/thiagosouza/remix-llm-ui/.build/tmp/editor/trava-r3/` e o `S` apontado para a fonte, porque a cópia de uso só foi instalada depois dos três testes. Nenhum limite de tempo mudou.

| Caso | Antes (R3, 16:57) | Agora (17:20) |
|---|---|---|
| N1. O comando ignora o TERM | 143 só 28 s depois do TERM; a trava seguia pega 15 s depois | 143 em 16 s, depois do INT, do TERM e do KILL; aos 15 s a trava ainda está pega, como se espera com 5 s + 10 s |
| N2. O neto abre grupo próprio | 143, trava solta, neto vivo | igual: o neto segue vivo (o risco conhecido das notas) |
| N3 a N9 | ok | ok (N8: 0 1 127 137 143; N7: 0 de 3) |

**Instalação (R3, 17:21).** Só depois dos três testes: cópia da fonte para um arquivo temporário em `/Users/thiagosouza/.remix-llm-trava/`, `chmod +x` e `mv` por cima de `trava-build.sh`, nunca `cp` direto. O `cmp` com a fonte deu iguais (8374 bytes, sha256 `58993ef42259b65b644cd4df9d101e4d478ca112e8aa0ac4021900c16a15f023`).

Não testado: o `mkdir` na trava de verdade dentro do sandbox de outra chat (a 1.1 faz isso com um `true`), o `swift test` sob INT e TERM (se o SwiftPM para os próprios filhos com o INT), o SIGKILL além do caso E e os padrões de 120 s e 3600 s (os testes usam 1 s e 3 s). O `ps` e o `pgrep` são bloqueados no sandbox dos agentes, então o script usa `kill -0` e só conta como morto o "no such process".

**Commits.**

- Commits locais no branch `ui/editor-nivel-a`, um por subtask, com os testes verdes. `git add` por caminho, nunca `git add .`. Nunca push.
- Rebase no `main` depois de cada task: `git -C /Users/thiagosouza/remix-llm-ui rebase main`, com a comparação do `ProjetoView` dos donos.

**Testes à mão.**

- Só num projeto novo da "Música de teste", com as pastas de teste, pelo script:

```sh
TRAVA_CHAT="<id da chat>" \
TRAVA_CODIGO=/Users/thiagosouza/remix-llm-ui/.build/tmp/editor/app.codigo \
REMIX_ESTUDIO_RAIZ=/Users/thiagosouza/remix-llm-ui/.build/tmp/editor/estudio \
REMIX_AB_RAIZ=/Users/thiagosouza/remix-llm-ui/.build/tmp/editor/ab \
  nohup /Users/thiagosouza/.remix-llm-trava/trava-build.sh \
    /Users/thiagosouza/remix-llm-ui/macos/RemixStudio/.build/debug/RemixStudio \
    > /Users/thiagosouza/remix-llm-ui/.build/tmp/editor/app.log 2>&1 &
echo $! > /Users/thiagosouza/remix-llm-ui/.build/tmp/editor/app.pid
```

- O primeiro passo de toda conferência à mão é pôr o Planejador em Regras: projeto novo começa no Automático (`FilaDeJobs.swift:30`), e o Automático pode chamar o Gemini, que lê o Keychain e custa dinheiro. Nunca o Automático nem o Gemini.
- Antes de qualquer botão de job, o `"planejador"` do `projeto.json` do projeto de teste tem que ser `"regras"`: com o app fechado, o agente troca só esse valor e o lê de volta. O botão "Música de teste" da lateral cria um projeto novo, que grava o Automático no primeiro job; nas paradas, a música de teste já vem no projeto de teste, carregada pelo agente (R5-I3).
- A mensagem de cada parada do usuário diz para ele não tocar na janela de teste fora da lista que recebeu, e o agente não pede cliques fora dela (R5-I3).
- A trava fica com o app enquanto ele roda. Ao fechar o app, o script solta a trava e grava o código.
- Um `swift run` no lugar do binário também passa pelo script.

**Relatórios.** Cada task grava `.kiro/specs/editor-de-remix/relatorios/task-<n>.md` (por exemplo `task-2.md`) com: as subtasks, os commits, os comandos e os códigos de saída, os resultados, as suítes que não rodaram, a conferência à mão item por item e os riscos. O condutor usa esse arquivo como aceite da task.

**Proibido nesta linha.** Escrever em `/Users/thiagosouza/remix-llm` (lá é só leitura, sem `git status`); Python; ler `.env` ou o Keychain; usar o Gemini; `caffeinate`; `rm -rf`; mexer na trava de verdade fora do script; abrir ou mudar os projetos `18C9FD48` e `FB5638F9` ou as sessões A/B de verdade (as pastas de teste garantem isso); preparar sessões A/B ou pedir ao usuário que ouça alguma.

**Relato.** `work_report` com `progress` ao começar cada task. `blocked` se algo travar (90, 94); `blocked` com `reason=approval` se uma aprovação de ferramenta expirar; `question` se o Mac dormir, se a trava der 91 (ou o script morrer sem código) ou se um teste à mão mostrar um risco da seção "Riscos" do design. No fim de cada task, `done` com o `relatorios/task-<n>.md`, quando o próximo passo for do condutor.

## Tasks

- [x] 1. Base pura da timeline e do transporte (RemixCore)
  - Começa com o rebase das notas, se o `main` andou
  - [x] 1.1 `DocumentoDoPlano`
    - Primeiro, um `true` pelo script de uso, na trava de verdade, para provar que o `mkdir` em `/Users/thiagosouza` funciona no sandbox (R2-B1); com 94, `blocked` com o erro do log
    - Tipo: `Sources/RemixCore/Editor/DocumentoDoPlano.swift`. Teste: `Tests/RemixCoreTests/EditorDocumentoTests.swift`
    - Ler as seções de `exemplos/plano_funk.json` com `nome`, `compassos` e o início de cada uma (0, 8, 24, 28, 44, 52, 56, 72), e a Forma Canônica
    - JSON quebrado dá a mensagem com linha e coluna, a mesma de `EditorDoPlano.verificar` (`Estudio.swift:50-58`)
    - `compassos` que não é inteiro dá erro e a seção não entra
    - _Requirements: 2.1, 2.9, 2.10, 6.5_
  - [x] 1.2 `LayoutDaTimeline` e `RelogioDoArranjo`
    - Tipos: `Sources/RemixCore/Editor/LayoutDaTimeline.swift` e `RelogioDoArranjo.swift`. Teste: `Tests/RemixCoreTests/EditorLayoutTests.swift`
    - Blocos com `x` e largura proporcionais; `temFiltro` com `filtro_abrindo` ou `filtro_fechando`
    - Passo dos rótulos (1, 2, 4, 8 ou 16, o menor com 30 pt ou mais); zoom limitado a 4...80; `ajustar` à largura
    - `x(doCompasso:)` e `compasso(emX:)` são inversos
    - `RelogioDoArranjo`: 240/bpm segundos por compasso, com o BPM do render; com marcos, o começo de cada seção vem de `inicio_s`; `andar` vai para o começo do compasso e não passa do fim; um `bpm` editado no texto não muda o relógio (R1-M3)
    - _Requirements: 2.2, 2.3, 2.4, 2.6, 2.8, 2.11_
  - [x] 1.3 `FaixasDosBuses` e `RenderDeReferencia`
    - Tipos: `Sources/RemixCore/Editor/FaixasDosBuses.swift` e `RenderDeReferencia.swift`. Teste: `Tests/RemixCoreTests/EditorFaixasTests.swift`
    - `doRender` lê `lufs_por_bus` de um `metricas-v2.json` de teste montado no próprio teste, na ordem de `Pipeline.buses`; `null` e valores abaixo de -45 LUFS (por exemplo -52,2) dão silêncio; seções que não batem (nome ou compassos) dão `nil`
    - `peloPlano` com `plano_funk.json`: `bateria`, `baixo`, `harmonia`, `vocal` e `fx` soam; `chops` e `sintes` não aparecem; `fx` só nos dois breques (riser e sirene); `vocal` em silêncio no outro
    - `RenderDeReferencia.escolher`: o último com `secoes` vazio cujo `remix.wav` existe, com uma pasta de teste; preview, render sem o arquivo no disco e render só listado não contam; o perfil (`v2` ou `python`) e as flags não importam
    - Relatório: `relatorios/task-1.md`
    - _Requirements: 3.1, 3.2, 3.3, 3.4, 3.5, 3.7_

- [x] 2. Área de trabalho, timeline só de leitura e tema (RemixStudio)
  - Aceita pelo código na R5. A conferência à mão levada à parada da task 4 (R5-I1): os itens 2, 4 a 11 da lista abaixo vão para a 4.7; o item 12 (a área no "seguir o sistema", no claro e no escuro) vai para a task 10
  - [x] 2.1 Ponte e estado do editor
    - `Sources/RemixStudio/State/EstudioStore+Editor.swift` (novo) com `pasta(doRender:)`; o resto da ponte chega nas tasks 4 e 6
    - `Sources/RemixStudio/Editor/EditorDoRemix.swift`: o `@Observable` da janela, recriado quando o projeto muda; refaz o `DocumentoDoPlano` quando o `textoDoPlano` muda; abre o Render de Referência (métricas, `plano.json`, marcos e lista de `stems/`)
    - Seção escolhida que some depois de uma mudança no JSON vira a última que existe
    - _Requirements: 2.10, 3.1, 6.6, 7.12_
  - [x] 2.2 `AreaDeTrabalhoView` com os painéis de hoje
    - `Sources/RemixStudio/Editor/AreaDeTrabalhoView.swift`: `VSplitView` com um `HSplitView` em cima (timeline e inspector) e o `PainelDeBaixoView` na largura toda; o inspector com as abas Seção (vazia por ora), Plano (vazia) e Projeto (`FonteView`, `DirecaoView`, `PlanejadorView`, `SaidaView`, esta já com as flags da 33.2 e o "Verificar o render" da 33.7); abas de baixo Grade e Mixer (vazias por ora), JSON (avançado) com o `PlanoView`, Log com o `ProgressoView`, Player, Análise, Crítica e Diagnóstico
    - Botões na barra para mostrar e esconder o inspector e o painel de baixo; só a visibilidade vai para `@SceneStorage`, não o tamanho (R1-M4)
    - Diff em `JanelaPrincipalView.swift:17`: `ProjetoView()` vira `AreaDeTrabalhoView()`; o `ProjetoView` fica no arquivo, sem uso; o `.dropDestination` e o `.navigationTitle` são repetidos na área de trabalho
    - Em cima do Player, da Crítica e do Diagnóstico, uma linha com o `job` do render do estúdio e se é completo ou preview (R1-M12)
    - _Requirements: 1.1, 1.2, 1.3, 1.4, 1.5, 1.6, 1.7, 1.8, 1.11_
  - [x] 2.3 `TimelineDoArranjoView` só de leitura
    - Régua, blocos (botões com rótulo de acessibilidade), faixas do Render de Referência ou pelo plano, com estilos diferentes, aviso de plano mudado e de filtro, o `job` do Render de Referência, cabeça de leitura, clique na régua, seleção de seção, zoom (botões e pinça)
    - Com JSON quebrado ou `compassos` em texto, a timeline mostra a mensagem do erro, com linha e coluna quando houver, no lugar dos blocos (Req 2.9); com o texto vazio (projeto sem plano), mostra "sem plano" (R4-M7)
    - _Requirements: 2.1, 2.2, 2.3, 2.4, 2.5, 2.6, 2.7, 2.8, 2.9, 3.2, 3.4, 3.6, 11.3, 11.4_
  - [x] 2.4 Transporte e barra de status, com o player de hoje
    - `TransporteDoEditor` (`ToolbarContent`): voltar ao início, tocar e parar, compasso.tempo e mm:ss, fonte Arranjo (Preview desligado até a task 6), tocando o `PlayerDoEstudio` de hoje (`estudio.player`, faixa Remix); o relógio usa o `plano.json` e os marcos do render que toca (R1-M18, R1-M3)
    - Os marcos vêm do `render.json` do render que toca, lido pela `pasta(doRender:)`, e não do `estudio.marcos`. Sem marcos (render importado do Python), `andar` para no total de compassos do `plano.json` desse render: TDD no `RelogioDoArranjo`, em `EditorLayoutTests.swift`, com o vermelho antes do verde, e o comentário de `RelogioDoArranjo.swift:41-42` corrigido (R4-M5)
    - Com `estudio.renderAtual?.secoes` não vazio (o estúdio tocou um preview), a cabeça de leitura não aparece no arranjo, e a barra de status diz que o estúdio tocou um preview; o mapa certo do preview fica para a task 6 (R4-I1)
    - Nada de `AVAudioEngine` nesta task: o `MotorDeEscuta` entra na task 7
    - `BarraDeStatusView`: o job de `fila.atual` (etapa e porcentagem), o Render de Referência e a validação do texto; Cancelar só para o job do estúdio
    - _Requirements: 1.9, 1.10, 2.11, 8.10, 11.6_
  - [x] 2.5 Tema: as duas opções
    - Diff em `Theme/Tema.swift`: a paleta do escuro fixo e a chave `editor.tema` no `UserDefaults`
    - `.preferredColorScheme` na `AreaDeTrabalhoView` (R1-I6)
    - `Sources/RemixStudio/Editor/ComandosDoEditor.swift` (novo) com Visualização ▸ Tema (`CommandGroup(after: .toolbar)`), e a linha `.commands { ComandosDoEditor() }` no `RemixStudioApp.swift`
    - Conferir no macOS 27 se o `toolbarBackground` deixa a barra opaca no escuro fixo; sem ele, fica o vidro escuro do sistema, e o relatório diz qual saiu
    - Sem lógica pura nova, então sem teste de unidade: a opção é um `enum` de dois casos e uma leitura do `UserDefaults`
    - _Requirements: 14.3, 14.4_
  - Conferência à mão (pelo script, com as pastas de teste; primeiro passo: Planejador ▸ Regras; depois "Gerar remix completo"):
    - A janela abre com a lateral de projetos, a barra de hoje, a timeline, o inspector e o painel de baixo; o arrastar de uma música funciona
    - Cada painel de hoje aparece no lugar da tabela do design e funciona como antes (Fonte, Direção, Planejador, Saída com as flags e o "Verificar o render", Plano, Player, Análise, Crítica, Diagnóstico, Progresso)
    - Os blocos batem com o plano; a régua troca o passo dos rótulos com o zoom; clicar num bloco escolhe a seção
    - Sem stems, as faixas vêm do `metricas-v2.json`; editar o JSON muda os blocos e mostra o aviso de plano mudado
    - Tocar move a cabeça de leitura e para no fim; tocar o player da aba Player também move o transporte, porque é o mesmo player
    - Saída ▸ Preview parcial "4", Renderizar, tocar: a cabeça não anda nos blocos do começo, e a barra de status diz que o estúdio tocou um preview; depois, o Preview parcial volta a vazio (R4-I1)
    - JSON quebrado e `compassos` em texto: a mensagem aparece no lugar dos blocos (R4-M7)
    - As abas Player, Crítica e Diagnóstico mostram o `job`
    - As duas opções do tema funcionam; capturas de tela da área de trabalho no claro e no escuro do sistema e no escuro fixo, com a barra de cada uma
    - O valor de `editor.tema` volta ao de antes no fim (R1-M14)
  - Relatório: `relatorios/task-2.md`, com as capturas
  - _Requirements: 1.1, 2.1, 3.1, 14.1_

- [x] 3. **Parada para o usuário:** ver o app de verdade e escolher o tema
  - Resposta do usuário (2026-12-02, cerca de 15:40): "Layout serve, quero seguir o sistema". O padrão do tema é seguir o sistema (task 10), e nenhuma subtask nova entra antes da task 4
  - O agente reporta `done` da task 2 com o `relatorios/task-2.md`, o commit, as capturas das duas barras de verdade (seguir o sistema, claro e escuro, e escuro fixo) e o comando para o usuário abrir o binário, que já está compilado
  - O usuário abre o binário sem a trava, porque ele não roda job nesta olhada e o app já tem a fila de um job por vez (R2-I5): `REMIX_ESTUDIO_RAIZ=/Users/thiagosouza/remix-llm-ui/.build/tmp/editor/estudio REMIX_AB_RAIZ=/Users/thiagosouza/remix-llm-ui/.build/tmp/editor/ab /Users/thiagosouza/remix-llm-ui/macos/RemixStudio/.build/debug/RemixStudio`
  - A mensagem da parada diz ao usuário para fechar o app no fim da olhada, antes de o agente voltar a compilar
  - O usuário diz se o layout serve e escolhe o tema, uma vez só (R1-I1, R1-I2). A task 4 só começa com essa resposta, e o que ele pedir entra como subtask antes dela
  - _Requirements: 1.1, 14.2_

- [ ] 4. Grade de passos, desfazer, "Salvar versão" e o rascunho
  - [ ] 4.1 Medir o preview de uma seção
    - Teste: `Tests/RemixCoreTests/EditorMedicaoDoPreviewTests.swift`, ligado por `.enabled(if: REMIX_MEDIR == "1")`, como `Tests/RemixMotorTests/MedicaoTests.swift:130`
    - Na música de teste, um `renderizar` com `planoManual`, `secoes` de uma seção de 8 compassos e de uma de 16, `exportarStems` ligado, `exportarMIDI`, `recalcularAnalise` e `revisar` desligados, pelo `Pipeline` (o mesmo caminho de `Tests/RemixCoreTests/PipelineTests.swift:381`); registra o tempo do job e o tamanho da pasta do render
    - A `Bancada` de `PipelineTests.swift:51` é `private`, e testes que já existem não mudam: o teste novo monta a própria bancada no arquivo dele, copiando `PipelineTests.swift:58-81` (R5-M4)
    - A análise vai para o cache antes (um `planejar` com as Regras), para o tempo medido ser só o do preview
    - O relatório traz os números, que trocam a estimativa de 65 MB do design. Se o preview de 16 compassos passar de 10 s, a task reporta `question` ao condutor antes da task 6, com a medida
    - _Requirements: 7.1_
  - [ ] 4.2 `EdicaoDoPlano`
    - Tipo: `Sources/RemixCore/Editor/EdicaoDoPlano.swift`. Teste: `Tests/RemixCoreTests/EditorEdicaoTests.swift`
    - Propriedade: para cada plano de `exemplos/` e para um plano de teste com `"formato": 2`, `grave`, `breque`, um `1.0` e uma chave desconhecida dentro de uma seção, cada edição dá uma Forma Canônica igual à de antes em tudo menos o valor editado (comparar os `JSONValor` com o campo trocado de volta e as linhas do texto)
    - Campo do formato que falta vai para o fim do objeto; `baixo` ausente ou `null` vira objeto com o campo; nenhuma chave some; nenhuma chave fora do formato nasce
    - Inteiro continua inteiro; real continua real; campo novo segue o tipo do schema
    - Texto fora da Forma Canônica sai na Forma Canônica, igual ao `EditorDoPlano.formatar`
    - Índice de seção fora do intervalo e JSON quebrado dão erro, sem mudar o texto
    - _Requirements: 5.5, 5.6, 5.7, 6.1, 6.2, 6.3, 6.4, 6.5_
  - [ ] 4.3 `GradeDePassos`
    - Tipo: `Sources/RemixCore/Editor/GradeDePassos.swift`. Teste: `Tests/RemixCoreTests/EditorGradeTests.swift`
    - Ciclo `.` → `x` → `o` → `.`; `""` vira 16 passos com o clique aplicado; tudo `.` vira `""`
    - 16 → 32 repete o compasso; 32 → 16 fica com A; `""` não muda
    - `celulas` com 16 e 32 colunas, `repete` nas colunas B de uma linha de 16, `desligada` para `""`
    - Todo padrão que sai passa em `padraoValido` (`Validacao.swift:325-332`)
    - _Requirements: 4.2, 4.3, 4.4, 4.5, 4.6, 4.7, 4.8_
  - [ ] 4.4 `HistoricoDoEditor`
    - Tipo: `Sources/RemixCore/Editor/HistoricoDoEditor.swift`. Teste: `Tests/RemixCoreTests/EditorHistoricoTests.swift`
    - Registrar, desfazer e refazer; registrar limpa o refazer; texto mudado por fora esvazia a pilha e devolve `nil`; limite de 200 passos
    - _Requirements: 9.2, 9.3, 9.4, 9.6, 9.7_
  - [ ] 4.5 `GuardaDasEdicoes` e `RascunhoDoEditor`
    - Tipos: `Sources/RemixCore/Editor/GuardaDasEdicoes.swift` e `RascunhoDoEditor.swift`. Teste: `Tests/RemixCoreTests/EditorGuardaTests.swift`
    - Edições não salvas pela Forma Canônica (um texto só reformatado não conta; um texto que não abre conta)
    - Quando gravar: cada mudança com edições não salvas, do editor ou de fora (a digitação no JSON também); nada com uma oferta aberta
    - Quando apagar: no salvar, no "Descartar", quando o próprio editor volta o texto à versão atual, e ao abrir o projeto com um rascunho igual ao texto
    - Quando oferecer: uma mudança de fora (o fim de um job, "Usar esta", "Importar") que deixa o texto sem edições não salvas e diferente do rascunho; ao abrir o projeto com um rascunho diferente do texto; um job sem plano (Só analisar) não oferece
    - `restaurar` devolve o rascunho para virar o texto
    - `RascunhoDoEditor` numa pasta de teste: ler, gravar atômico, apagar, texto com JSON quebrado guardado cru, arquivo ilegível dá `nil`
    - _Requirements: 17.1, 17.6, 17.7, 17.8, 17.11, 17.12_
  - [ ] 4.6 Telas da grade, do desfazer, do salvar e do rascunho
    - `Sources/RemixStudio/Editor/GradeDePassosView.swift`: as quatro linhas, botão 16/32, colunas A e B, linha desligada, aviso de `virada`, nota de que o clique só edita, rolagem horizontal com os nomes fixos (R1-M15); cada passo é um elemento com foco, toque e Return, com traço de botão
    - Ligação com o `UndoManager` da janela, com o nome no menu Editar; abrir outro projeto esvazia a pilha
    - Ponte: `salvarVersaoDoEditor()` pela chamada longa de `salvarVersaoDoPlano`, com as flags efetivas das opções, calculadas e passadas como o pipeline (`Pipeline.swift:127, 208-211`), sem reparos (R2-M4); com uma flag fora do catálogo do motor, o ⌘S recusa com a mensagem do motor ("Flag desconhecida", `Flags.swift:60`) e não grava nada (R4-M2); `textoDaVersaoAtual()`; `rascunhoDoProjeto()`, `gravarRascunho` e `apagarRascunho` com `editor/rascunho.json` (R2-I4)
    - O `EditorDoRemix` liga a `GuardaDasEdicoes` às mudanças do `textoDoPlano` (as dele com `origem: .editor`) e à abertura do projeto
    - `ComandosDoEditor.swift`: o menu Editor com "Salvar versão" (⌘S), "Restaurar edições" e "Descartar edições guardadas", e o `@FocusedValue` do `EditorDoRemix`, que a 6.3 e a 9.2 usam depois (R1-M7)
    - Barra de status: "edições não salvas", o botão "Salvar versão" e a oferta "Restaurar edições" / "Descartar"
    - Grade e inspector só para leitura enquanto `estudio.ocupado`, com "o estúdio está rodando um job"
    - Sem conferência à mão do agente: as chats seguem sem Acessibilidade (R5-I2, `AX error -25211`), então a conferência abaixo é a parada 4.7, do usuário. O agente roda o código, o build e o `RemixCoreTests` inteiro pela trava
    - Conferência à mão (na parada 4.7, pelo script, pastas de teste, Planejador ▸ Regras primeiro):
      - Clicar cicla o passo e muda só a linha do campo no JSON (avançado); a linha toda em `.` vira `""` e aparece desligada; a grade rola na janela mínima
      - ⌘Z e ⇧⌘Z desfazem e refazem com o nome certo no menu Editar
      - Digitar no JSON, clicar num passo, desfazer duas vezes: o texto não se corrompe e nada que foi digitado se perde sem aviso (risco I7 do design; se falhar, `question` ao condutor)
      - O clique não cria job nem pasta em `renders/`; "edições não salvas" aparece, e `editor/rascunho.json` aparece na pasta do projeto de teste
      - ⌘S grava uma versão `edicao` no histórico, com as flags da Saída (ligar a F-GRAVE-DUCK na Saída do projeto de teste e conferir as `flags_efetivas` da versão no `projeto.json`: `["F-GRAVE-DUCK"]`, R4-M1); "edições não salvas" some; o rascunho some; um plano reprovado não grava
      - Editar e apertar ⇧⌘R: o render usa a versão salva, a grade fica só para leitura durante o job, e no fim "Restaurar edições" devolve as edições; ⌘Z desfaz o restauro
      - Editar e apertar "Só analisar": no fim não aparece oferta, e as edições continuam no texto
      - Editar e escolher "Usar esta" numa versão velha, e depois "Importar plano JSON…": as duas vezes aparece "Restaurar edições"
      - Editar, fechar o app e abrir de novo no mesmo projeto: aparece "Restaurar edições"; o mesmo trocando de projeto e voltando
    - _Requirements: 4.1, 4.9, 4.10, 4.11, 6.7, 9.1, 9.5, 10.1, 11.1, 11.2, 17.1, 17.2, 17.3, 17.4, 17.5, 17.7, 17.9, 17.10, 17.12_
  - [ ] 4.7 **Parada para o usuário:** a conferência à mão da 4.6 e os itens abertos da task 2 (R5-I1, R5-I2 opção a)
    - A opção b da R5-I2 (pedir de novo a Acessibilidade) não entra: o usuário já liberou o KiroCrew.app e reabriu, e o teste seguiu `false`
    - Antes, com o app fechado: o projeto de teste com a música de teste (carregada pelo agente, sem rede) e `"planejador": "regras"` no `projeto.json`, lido de volta; o estado do disco gravado (`projeto.json`, `editor/`, `renders/`) e o valor de `editor.tema`
    - O usuário abre o app pelo script, porque a parada roda jobs. Enquanto o app roda, a trava é dele, e a outra linha espera (e sai com 90 depois de 60 min)
    - A lista vai em passos curtos e numerados, em português simples, com o que olhar em cada passo, "não toque na janela fora desta lista" e "feche o app com ⌘Q no fim". Entram a conferência da 4.6 e, da task 2 (tabela da seção 7 da R5):
      - "Gerar remix completo" com as Regras (item 2)
      - cada painel de hoje funcionando: Fonte, Direção, Planejador, Saída com as flags e o "Verificar o render", Plano, Player, Análise, Crítica, Diagnóstico, Progresso (item 5)
      - os blocos batendo com o plano, a régua trocando o passo com o zoom, o clique num bloco escolhendo a seção (item 6)
      - as faixas do `metricas-v2.json`; editar o JSON e ver o aviso de plano mudado (item 7)
      - tocar, a cabeça parando no fim, e o player da aba Player movendo o transporte (item 8)
      - Saída ▸ Preview parcial "4", Renderizar, tocar: a cabeça fora do arranjo e o aviso na barra; depois, o Preview parcial de volta a vazio, antes de qualquer outro job (item 9, R4-I1)
      - o JSON quebrado e `compassos` em texto, com a mensagem no lugar dos blocos (item 10)
      - as abas Player, Crítica e Diagnóstico com o `job` (item 11)
      - arrastar uma música para a janela, no fim, sem job depois (item 4)
    - "Importar plano JSON…" usa um plano exportado na própria parada (Exportar ▸ Plano JSON…, num caminho fixo), para passar na validação desta análise
    - Depois, o agente confere o disco: `editor/rascunho.json`, a versão `edicao` com `flags_efetivas` `["F-GRAVE-DUCK"]`, `renders/`, o histórico e `editor.tema` igual ao de antes
    - Relatório: `relatorios/task-4.md`, com as medidas da 4.1 e o resultado da parada item por item
    - _Requirements: 4.1, 9.1, 17.1, 17.7, 17.12_

- [ ] 5. Inspector
  - [ ] 5.1 `CamposDoInspector`
    - Tipo: `Sources/RemixCore/Editor/CamposDoInspector.swift`. Teste: `Tests/RemixCoreTests/EditorInspectorTests.swift`
    - Propriedade com `validarPlano` (R1-M9): para `bpm`, `transpor_semitons`, `swing`, `baixo.volume` e `loop_compassos`, o valor na borda que o controle aceita passa, e o valor logo fora reprova; sem análise, `bpm` não tem limites e fica só para leitura
    - `temDrums` e `temHarmonia` pelos stems, como `Validacao.swift:153-159`
    - `alternarEfeito`: liga no fim, desliga tirando, a ordem dos outros fica, efeito fora da lista é recusado
    - Motivos de só leitura para `nome`, `compassos`, `baixo.graus`, `chops`, `sintes`, `tom` e `justificativa`
    - _Requirements: 5.2, 5.4, 5.8, 5.10, 5.11, 5.14_
  - [ ] 5.2 Tela do inspector
    - `Sources/RemixStudio/Editor/InspectorDoEditorView.swift`: as abas Seção e Plano com os controles da tabela do design; sliders gravam ao soltar; campos de texto ao Return ou ao perder o foco; erros e avisos de `validarPlano` embaixo; só leitura com job do estúdio
    - Cada edição passa por `EdicaoDoPlano`, pela `GuardaDasEdicoes` e pela `HistoricoDoEditor`
    - Conferência à mão (pelo script, pastas de teste, Planejador ▸ Regras primeiro):
      - Cada campo editável muda só a sua linha no JSON (avançado); `loop_compassos` só com `vocal` loop; `bateria_original` desligado sem `drums`
      - Um `bpm` fora da faixa mostra o erro, e "Salvar versão" não grava; um `swing` arrastado vira um passo só no desfazer
      - Os campos só de leitura mostram o motivo
    - Relatório: `relatorios/task-5.md`
    - _Requirements: 5.1, 5.3, 5.9, 5.12, 5.13, 11.5, 17.5_

- [ ] 6. Ouvir seção
  - [ ] 6.1 `ControleDoPreview`, `MapaDoPreview` e `OpcoesDoEditor`
    - Tipos: `Sources/RemixCore/Editor/ControleDoPreview.swift`, `MapaDoPreview.swift` e `OpcoesDoEditor.swift`. Teste: `Tests/RemixCoreTests/EditorPreviewTests.swift`
    - O último pedido vence: preview em curso é cancelado uma vez; um pendente só, trocado pelo mais novo; o completo com stems não é cancelado; `terminou` devolve o pendente; um `UUID` que o editor não criou nunca aparece em `.cancelar`
    - `MapaDoPreview`: o tempo do preview vai para dentro do bloco da seção e para no fim dela
    - `OpcoesDoEditor.preview(de:plano:secao:)` e `.completoComStems(de:plano:)`: `exportarStems` ligado; `exportarMIDI`, `recalcularAnalise`, `revisar` e `verificar` desligados (mesmo com eles ligados nas opções do projeto); `planoManual` e `secoes` postos; `versaoDoPlano` e `pedidoAB` vazios; as `flags` e o resto copiados (um projeto com flags dá um preview com as mesmas flags, R2-M4); `OpcoesDoJob()` continua com os padrões de hoje
    - Teste por `Mirror(reflecting: OpcoesDoJob())`: cada campo, inclusive `flags` (`.copiar`) e `verificar` (`.trocar`, para `false`, R4-M3), tem decisão em `OpcoesDoEditor.decisoes`; um campo novo reprova com "OpcoesDoJob ganhou o campo X: decida em OpcoesDoEditor se o job do editor copia ou troca o valor, ponha em `decisoes` e teste" (R1-I4)
    - _Requirements: 7.1, 7.2, 7.3, 7.4, 7.5, 7.11, 7.14, 8.7_
  - [ ] 6.2 `RegistroDePreviews`
    - Tipo: `Sources/RemixCore/Editor/RegistroDePreviews.swift`. Teste: `Tests/RemixCoreTests/EditorRegistroTests.swift`
    - Ler e gravar `editor/renders-do-editor.json` numa pasta de teste; arquivo ausente ou ilegível dá registro vazio; gravação atômica
    - _Requirements: 12.1_
  - [ ] 6.3 Ponte e tela do preview
    - `EstudioStore+Editor.swift`: `enfileirarDoEditor` (sem `salvarOpcoes`) e `stemsProntosParaPreview`
    - Botão "Ouvir seção" com ⌘↩ na barra e o item no menu Editor (pelo `@FocusedValue` da 4.6); espera o job, grava o registro, chama `estudio.recarregar()`, relê a Versão Atual, abre o `remix.wav` do preview num `PlayerDoEstudio` só do editor e toca do começo da seção na fonte Preview
    - Avisos no botão e no log: cada preview que passa da validação grava uma versão `edicao`, mesmo cancelado depois; o preview é masterizado sozinho
    - Barra de status: preview pendente, "cancelando…" e Cancelar para o job do editor
    - Com um preview no estúdio (`estudio.renderAtual?.secoes` não vazio), o transporte usa o `MapaDoPreview` com as `secoes` desse render, ou toca o Render de Referência: depois de um "Ouvir seção", reabrir o projeto abre `renders.last` (`EstudioStore.swift:331`), que é o preview, e a cabeça não pode sumir (R5-I4)
    - Conferência à mão (pelo script, pastas de teste, Planejador ▸ Regras primeiro):
      - Ouvir seção toca só a seção e a cabeça anda dentro do bloco dela; a timeline continua no Render de Referência
      - Ouvir seção, fechar e reabrir o projeto, tocar: a cabeça aparece no arranjo (R5-I4)
      - Três cliques rápidos em seções diferentes: o primeiro é cancelado, o segundo nunca roda, o terceiro toca
      - O histórico ganha uma versão por preview que passou da validação, mesmo cancelado (R1-M10): nos três cliques, contar as versões e anotar
      - Com "Gerar remix completo" rodando, o preview espera e o job do estúdio não é cancelado
      - O texto do plano não muda quando o preview termina; "edições não salvas" some e o rascunho é apagado, porque o preview gravou a versão
      - O render do preview registra no `render.json` as `flags_efetivas` da Saída (com a F-GRAVE-DUCK ligada na Saída do projeto de teste, `["F-GRAVE-DUCK"]`, R4-M1); com "Verificar o render" ligado na Saída, o log do preview não fala do verificador, porque o job do editor vai com `verificar` desligado
      - Um `bpm` fora da faixa desliga "Ouvir seção" (vindo da 5.2, R1-M6)
      - As opções salvas da Saída continuam iguais (MIDI ligado, stems desligado), e "Recalcular análise" ligado na Fonte não faz o preview refazer a análise (o log diz "Análise reaproveitada do cache em disco.")
    - Relatório: `relatorios/task-6.md`
    - _Requirements: 7.6, 7.7, 7.8, 7.9, 7.10, 7.12, 7.13, 10.1, 12.1, 17.11_

- [ ] 7. Mixer de escuta e `MotorDeEscuta`
  - [ ] 7.1 Os stems do job
    - Teste: `Tests/RemixCoreTests/EditorStemsDoJobTests.swift`, na música de teste pelo `Pipeline`
    - Um job com stems grava `stems/<bus>.wav` para cada bus de `nomesDosBuses` (o campo `buses` do `render.json`), em 24 bits (`AVAudioFile.fileFormat`), com o mesmo número de quadros do `remix.wav`
    - Se o tamanho não bater, a subtask reporta `question` com a medida, sem mudar o pipeline
    - _Requirements: 8.1_
  - [ ] 7.2 `EstadoDoMixer`
    - Tipo: `Sources/RemixCore/Editor/EstadoDoMixer.swift`. Teste: `Tests/RemixCoreTests/EditorMixerTests.swift`
    - Sem solo, tocam os sem mudo; com solo, só os em solo e sem mudo; Master zera os buses e liga o master; dB para linear; -60 dB é silêncio
    - _Requirements: 8.3, 8.8, 8.9_
  - [ ] 7.3 `MotorDeEscuta`
    - Tipo: `Sources/RemixCore/Editor/MotorDeEscuta.swift`. Teste: `Tests/RemixCoreTests/EditorMotorDeEscutaTests.swift`, com o motor em `.offline` (`enableManualRenderingMode`) e WAV sintéticos gravados no `TMPDIR` pelo teste
    - `tocar(aPartirDe:)` no segundo 2 dá, na primeira amostra renderizada, a amostra 88.200 do arquivo; `pausar` e `tocar` de novo continuam do mesmo ponto
    - Solo e mudo mudam a saída como o `EstadoDoMixer` diz; trocar para Master no quadro N dá o `remix.wav` a partir do quadro N
    - Proteção (R1-M13): conferir no SDK os parâmetros do `kAudioUnitSubType_PeakLimiter` e fixar ataque de 1 ms, soltura de 24 ms e pré-ganho de 0 dB; dois buses em 0 dBFS somados dão pico de no máximo 1,02 depois dos primeiros 50 ms. Se não passar, `.folgaFixa(dB: -9)`, com teste do ganho, e o relatório diz qual ficou
    - _Requirements: 8.2, 8.3, 8.4_
  - [ ] 7.4 Tela do mixer e transporte novo
    - `Sources/RemixStudio/Editor/MixerDeEscutaView.swift`: uma tira por `stems/<bus>.wav` do render que toca, M e S também nas faixas da timeline, botão Master, o texto "Escuta dos buses, antes do master" com o que falta, aviso de filtro pela seção da cabeça, e "Renderizar com stems" sem stems
    - O transporte passa a tocar o Render de Referência e o preview pelo `MotorDeEscuta`, no lugar dos dois `PlayerDoEstudio` do corte 1
    - Conferência à mão (pelo script, pastas de teste, Planejador ▸ Regras primeiro):
      - Solo da bateria toca só a bateria; Master troca para o remix no mesmo ponto, sem pulo
      - Numa seção com `filtro_fechando`, o aviso aparece e some com o Master
      - "Renderizar com stems" liga o mixer quando termina; a Saída continua com stems desligado
      - Volume alto nos buses não estoura
    - Relatório: `relatorios/task-7.md`
    - _Requirements: 8.1, 8.5, 8.6, 8.7, 8.10, 11.5_

- [ ] 8. Atalhos e acessibilidade
  - [ ] 8.1 `AtalhosDoEditor`
    - Tipo: `Sources/RemixCore/Editor/AtalhosDoEditor.swift`. Teste: `Tests/RemixCoreTests/EditorAtalhosTests.swift`
    - A tabela do design: espaço toca e para fora de campo de texto, também com o foco num passo; Return cicla o passo em foco; setas, M e S fora de campo de texto; nada age em campo de texto; num botão comum, o espaço fica com o botão
    - _Requirements: 10.1, 10.2, 10.3_
  - [ ] 8.2 Teclas e acessibilidade nas telas
    - `.onKeyPress` na raiz da área de trabalho e nos passos; rótulos e valores de acessibilidade em passos, blocos, faixas, tiras e transporte; formas de `x` e `o`
    - Conferência à mão (pelo script, pastas de teste, Planejador ▸ Regras primeiro):
      - Espaço toca e para com o foco na timeline e na grade; digita espaço no pedido da Direção e no JSON
      - Com o Acesso Total pelo Teclado ligado: no passo em foco, o espaço toca e para, e o Return cicla; num botão da barra ou do inspector, o espaço aperta o botão. O relatório anota o que vale em cada painel (R1-M5)
      - ⌘O, ⌘R, ⇧⌘R, ⌘., ⌘S e ⇧⌘B continuam; a janela do A/B (com `REMIX_AB_RAIZ` de teste) continua com as letras dela
      - Com o VoiceOver: escolher a seção, ouvir o rótulo e o valor de um passo, mudar o passo, ligar o solo de um bus, sem mouse
      - Contraste no claro e no escuro (Accessibility Inspector)
    - Relatório: `relatorios/task-8.md`
    - _Requirements: 10.4, 10.5, 11.1, 11.2, 11.3, 11.4, 11.5, 11.6, 11.7_

- [ ] 9. Limpeza de previews e de stems
  - [ ] 9.1 `LimpezaDePreviews`
    - Tipo: `Sources/RemixCore/Editor/LimpezaDePreviews.swift`. Teste: `Tests/RemixCoreTests/EditorLimpezaTests.swift`
    - Saem os previews do registro e a pasta `stems/` dos renders completos antigos do registro; o Render de Referência (com os stems dele), os renders em uso e os que o editor não criou ficam; `editor/rascunho.json` e `editor/renders-do-editor.json` nunca entram no plano da limpeza
    - _Requirements: 12.3, 12.4, 17.13_
  - [ ] 9.2 Tela da limpeza
    - Item "Limpar previews deste projeto…" no menu Editor (pelo `@FocusedValue` da 4.6), com o diálogo de contagem e tamanho; `trashItem` das pastas, `repositorio.atualizar` para tirar as entradas dos previews e os `stems/*.wav` dos completos, `estudio.recarregar()`
    - Conferência à mão (pelo script, pastas de teste, Planejador ▸ Regras primeiro):
      - Depois de três previews e de dois "Renderizar com stems", a limpeza mostra 3 previews, 1 pasta `stems/` (a do render velho) e o tamanho; depois dela, as pastas estão no Lixo, o `projeto.json` não lista os previews e o histórico de versões continua igual
      - O Render de Referência, com os stems, e o render da aba Player continuam; com edições não salvas, o rascunho continua
    - Relatório: `relatorios/task-9.md`
    - _Requirements: 12.2, 12.5, 15.2_

- [ ] 10. Tema escolhido
  - [ ] 10.1 O padrão do usuário
    - O app abre com a opção que o usuário escolheu na parada da task 3 (a 2.5 já fez as duas)
    - O usuário escolheu seguir o sistema na parada da task 3
    - Conferência à mão: o app abre com a escolhida; Visualização ▸ Tema troca na hora; contraste legível nas duas; anotar o valor de `editor.tema` antes e devolvê-lo no fim (R1-M14)
    - Capturas da área de trabalho no "seguir o sistema", no claro e no escuro, com a barra igual à do `ProjetoView` de hoje (R5-M1: o `toolbarBackground` só vale no escuro fixo)
    - Limite conhecido, para o integrador (R5-M2): no escuro fixo, a tela sem projeto fica no esquema do sistema, porque o `.preferredColorScheme` mora na área de trabalho. O conserto põe o esquema acima dela (`JanelaPrincipalView.swift:16-27` ou o `WindowGroup` do `RemixStudioApp.swift`), fora dos diffs desta linha
    - Relatório: `relatorios/task-10.md`
    - _Requirements: 14.2, 14.3, 14.4_

- [ ] 11. Fecho da linha
  - [ ] 11.1 Inventário no app
    - Conferir no app cada linha da tabela "onde fica hoje → onde fica no editor" do design e anotar o resultado
    - _Requirements: 13.1, 13.2, 13.3_
  - [ ] 11.2 Suíte inteira, provas e relatório
    - Rebase no `main`, depois a suíte inteira uma vez, pelo script
    - Provar que nada da outra linha mudou, com a saída vazia no relatório (R1-M17):
      - `git -C /Users/thiagosouza/remix-llm-ui diff main -- macos/RemixStudio/Sources/RemixMotor macos/RemixStudio/Sources/RemixCore/Recursos/Prompts/schema_plano.json macos/RemixStudio/Package.swift`
      - `git -C /Users/thiagosouza/remix-llm-ui diff main -- macos/RemixStudio/Sources/RemixStudio/Views/Fonte macos/RemixStudio/Sources/RemixStudio/Views/Direcao macos/RemixStudio/Sources/RemixStudio/Views/Plano macos/RemixStudio/Sources/RemixStudio/Views/Player macos/RemixStudio/Sources/RemixStudio/Views/Analise macos/RemixStudio/Sources/RemixStudio/Views/Critica macos/RemixStudio/Sources/RemixStudio/Views/Diagnostico macos/RemixStudio/Sources/RemixStudio/Views/AB macos/RemixStudio/Sources/RemixStudio/Views/Ajustes`
    - O relatório `relatorios/task-11.md` traz as subtasks, os commits, os comandos e os códigos, os resultados, as medidas da 4.1, o inventário conferido, o que não rodou e os riscos
    - Avisar no relatório os documentos da outra linha que ficam desatualizados, para o integrador: `Tests/RASTREIO-PYTEST.md:33` (cita o `dropDestination` da `JanelaPrincipalView`), `.kiro/reports/fase5-fecho-e-q1-motor.md:53` e o Componente 7 de `.kiro/specs/app-nativo-macos/design.md`; e o `ProjetoView` sem uso, que o integrador apaga
    - _Requirements: 13.3, 15.3, 15.4, 16.1, 16.2, 16.3_
  - [ ] 11.3 **Parada para o usuário:** aprovação e integração
    - O agente reporta `done` com o `relatorios/task-11.md` e os commits. O condutor e o usuário decidem a integração no `main`; a conferência da 27.3 da outra spec acontece na UI que fica
    - _Requirements: 13.3_

- [ ] 12. Editor completo na janela principal (Requisitos 18 a 23; plano aprovado em 2026-12-26)
  - [x] 12.1 Loops com `entra` e `sai`, até 6 por seção, no motor, no validador, no schema, no lint e na skill
    - `GoldenRendersTests` passou sem regravar; `LoopsDoPlanoTests`, `SonsDoCatalogoMotorTests` e `LintTests` cobrem os campos novos
    - _Requirements: 18.1, 18.2, 18.3, 18.4_
  - [x] 12.2 `OperacaoDoPlano` e o modo Editor na janela principal
    - _Requirements: 19.1, 19.2, 19.3, 19.4_
  - [x] 12.3 Biblioteca de loops
    - _Requirements: 20.1, 20.2, 20.3_
  - [x] 12.4 Timeline e inspetor editáveis
    - _Requirements: 21.1, 21.2, 21.3_
  - [x] 12.5 Mesa de prévias, escuta e mixer
    - Medida: prévia de 16 compassos em 1,8 s com a mesa aberta; no app, a primeira de 8 compassos levou 3,5 s, com a mesa abrindo
    - _Requirements: 22.1, 22.2, 22.3, 22.4_
  - [x] 12.6 Chat, com `editar_plano` e `mostrar_loops`, testado com provedores simulados
    - _Requirements: 23.1, 23.2, 23.3, 23.4, 23.5, 23.6_
  - [x] 12.7 Conferência no app, num estúdio isolado
    - Clique, arrasto, soltar um loop, apagar, desfazer e refazer; ouvir seção; mudo e solo; loop por cima do remix; salvar e renderizar
    - No WAV renderizado, o loop pedido nos compassos 3 a 6 toca só neles; depois sobra a cauda do reverb, que cai abaixo de -75 dB
    - Defeitos achados pelo usuário e corrigidos no mesmo dia:
      - Com o chat vazio, a janela inteira ficava com 1.793 pontos de altura: um texto de altura fixa era medido na coluna mínima. O estado vazio
        rola, a aba do inspetor não pede mais altura do que tem, e a captura anota qualquer estouro em `estouros.txt`
      - O app caía quando o plano perdia uma seção (desfazer uma duplicação): um `ForEach` por posição lia a lista já menor. Os itens vão por valor
      - Com o inspetor aberto, a largura mínima da janela cresce, em vez de cortar as colunas das pontas
  - [ ] 12.8 **Parada para o usuário:** chat com um provedor real (gasta cota) e escuta do resultado
  - [x] 12.9 Escuta ao vivo: o mixer no motor (`escuta/`, ABI 16), a montagem (`MontagemDaEscuta`), as camadas da mesa e o `AoVivoDoEditor`
    - Medida no app: uma edição entra no som em 3 a 4 ms. O teste de estresse edita 400 vezes com a thread de áudio tocando, e o mixer passou
      pelo ThreadSanitizer e pelo AddressSanitizer
    - A bateria e o baixo ao vivo batem com os buses do render; a compressão do master só entra no render de fundo
    - _Requirements: 24.1, 24.2, 24.3, 24.4, 24.5, 24.6, 24.7, 24.8_
  - [ ] 12.10 **Parada para o usuário:** escuta de uma música real, com edições ao vivo

## Ordem e dependências

```text
1 → 2 → 3 (parada) → 4 (4.7 é parada) → 5 → 6 → 7 → 8 → 9 → 10 → 11
```

- A 1.1 começa com um `true` pelo script, na trava de verdade.
- A 4.1 mede o preview antes de qualquer tela de preview. A 6 só começa se a medida não pediu decisão, ou depois da decisão.
- A 4.6 cria o menu Editor e o `@FocusedValue`, que a 6.3 e a 9.2 usam.
- A 7.1 é o primeiro passo do mixer, e o `MotorDeEscuta` só entra na task 7.
