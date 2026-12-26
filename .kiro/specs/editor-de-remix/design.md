# Design Document: editor de remix (nível A)

> **Situação em 2026-12-26.** Este desenho é do nível A. O editor completo (Requisitos 18 a 23) mudou a estrutura:
>
> - **Tela:** `AreaDoEditorView` na janela principal, com `BibliotecaDeLoopsView`, `TimelineDoArranjoView` e `MixerDoEditorView`; o inspetor da
>   janela mostra `ChatDoEditorView`, `SecaoDoEditorView` e `PlanoDoEditorView`. Saíram `AreaDeTrabalhoView`, `InspectorDoEditorView`,
>   `PainelDeBaixoView` e `TemaDoEditor`. O `LigacaoDoEditor` cria e solta o `EditorDoRemix`.
> - **Núcleo:** `OperacaoDoPlano` é o vocabulário da tela e do chat, sobre o `EdicaoDoPlano`. `GestosDaTimeline` prende os gestos ao compasso,
>   `BibliotecaDeLoops` busca e ordena, e `MixagemDaEscuta` tem os ganhos e o mapa da cabeça de leitura.
> - **Áudio:** `MesaDoEditor` abre stems, análise e sons uma vez e renderiza trechos sem versão nem pasta; `EscutaDoEditor` toca com
>   `AVAudioEngine` (master, buses ou loop, uma fonte por vez).
> - **Chat:** `Editor/Conversa/` reusa o laço do v2 e a sessão do Claude Code. `editar_plano` trabalha numa cópia; só "Aplicar" muda o plano.

## Respostas à R1

A revisão da spec (R1, `/Users/thiagosouza/remix-llm-gemini/.kiro/reports/editor-r1-revisao-da-spec.md`) e a decisão do condutor sobre cada ponto (2026-12-01, 15:47) mudaram estes documentos:

| Código | O que mudou | Onde |
|---|---|---|
| R1-B1 | "Salvar versão" (⌘S) explícito, origem `.edicao`; "edições não salvas" na barra de status; grade e inspector só para leitura com job do estúdio; Cópia das Edições com "Restaurar edições"; nada de salvar sozinho | `requirements.md` Req 17, 6.7, 9.4, 1.9; `design.md` `GuardaDasEdicoes`, ponte e fluxos; `tasks.md` 4.5 e 4.6; `maquete.html` |
| R1-B2 | Script `trava-build.sh` com `mkdir`, dono com chat, PID e hora, `trap` em EXIT, INT e TERM, código de saída num arquivo, espera de 2 em 2 min até 60 min, dono morto sai com código próprio sem apagar nada; testado agora | `trava-build.sh`, `trava-build-teste.sh`; `tasks.md`, notas e "Teste da trava" |
| R1-I1 | O tema se escolhe uma vez, na parada da task 3, no app de verdade | Req 14.2; `tasks.md` 3 e 10.1; `maquete.html` |
| R1-I2 | A captura da task 3 mostra as duas barras de verdade; a maquete avisa que a barra pode ser de vidro | Req 14.1 e 14.2; `tasks.md` 2.5 e 3; `maquete.html` |
| R1-I3 | Saem o Req 15.1 e o `ProjetosProtegidos`; a proteção dos dois projetos fica nas notas dos agentes, pelas pastas de teste | Req 15.1 (retirado), 12.5; `design.md`; `tasks.md` |
| R1-I4 | O preview desliga `recalcularAnalise` e `revisar`, com teste; um teste por `Mirror` reprova campo novo de `OpcoesDoJob` | Req 7.1, 7.14, 8.7; `OpcoesDoEditor`; `tasks.md` 6.1 |
| R1-I5 | `REMIX_AB_RAIZ` de teste no comando; só Regras; pôr em Regras é o primeiro passo de toda conferência | `tasks.md`, notas |
| R1-I6 | Comandos novos em `Editor/ComandosDoEditor.swift`, com uma linha no `RemixStudioApp.swift`; `preferredColorScheme` na `AreaDeTrabalhoView`; o `ProjetoView` fica no arquivo, sem uso; cada rebase compara o `ProjetoView`; a 33.2 chega ao `main` antes das telas | `design.md` Layout e Tema; `tasks.md` notas, 2 e 2.2 |
| R1-I7 | Sai da maquete o cartão "Última edição" e o desfazer da digitação no JSON; "Limpar previews…" só no menu; o tamanho do preview é a estimativa do design | `maquete.html` |
| R1-M1 | Render de Referência: o último com `secoes` vazio cujo `remix.wav` existe no disco, com teste | Glossário, Req 3.1; `RenderDeReferencia`; `tasks.md` 1.3 |
| R1-M2 | Limiar de quase silêncio de -45 LUFS nas faixas, com teste | Req 3.3; `FaixasDosBuses`; `tasks.md` 1.3 |
| R1-M3 | O relógio usa o BPM do `plano.json` e os marcos do `render.json` do render que toca, com teste de `bpm` editado | Req 2.11; `RelogioDoArranjo`; `tasks.md` 1.2 |
| R1-M4 | Guarda só qual painel está aberto, não o tamanho | Req 1.6; Layout |
| R1-M5 | Espaço toca e para; Return cicla o passo em foco; a conferência diz o que vale com o Acesso Total pelo Teclado | Req 10.1 a 10.3, 11.1; `AtalhosDoEditor`; `tasks.md` 8.2 |
| R1-M6 | O "Ouvir seção" saiu da conferência da 5.2 e foi para a 6.3 | `tasks.md` 5.2 e 6.3 |
| R1-M7 | O menu Editor e o `@FocusedValue` nascem na 4.6, com o ⌘S do R1-B1, antes de a 6.3 e a 9.2 os usarem | `tasks.md` 4.6 |
| R1-M8 | Cada task grava `.kiro/specs/editor-de-remix/relatorios/task-<n>.md` | `tasks.md`, notas e cada task |
| R1-M9 | Limites do inspector testados por propriedade com `validarPlano` | Req 5.14; `tasks.md` 5.1 |
| R1-M10 | "Uma versão por preview que passou da validação, mesmo cancelado" | Req 7.8; `tasks.md` 6.3 |
| R1-M11 | A limpeza mostra o tamanho e pode tirar a pasta `stems/` de renders completos antigos do editor, nunca a do de referência, com confirmação | Req 12; `LimpezaDePreviews`; `tasks.md` 9 |
| R1-M12 | Cada aba diz de que render é (o `job`) | Req 1.11; Layout |
| R1-M13 | Limiter com ataque e soltura fixos e teste com tolerância; plano B: ganho fixo de -9 dB | Req 8.4; `MotorDeEscuta`; `tasks.md` 7.3 |
| R1-M14 | A conferência do tema devolve o valor do `UserDefaults` no fim | `tasks.md` 10.1 |
| R1-M15 | A grade rola na horizontal | Req 4.11; `tasks.md` 4.5 |
| R1-M16 | E4 quer dizer "campos do formato do plano": o inspector pode criar um campo que o formato tem e a seção não tem | Req 5.5 |
| R1-M17 | O fecho prova com `git diff main` que o motor, o schema, o `Package.swift` e os painéis de hoje ficaram iguais; tasks da outra spec pelo número; F5 com `ensure_ascii=False` | Req 15.3, 13; F5; `tasks.md` 11.2 |
| R1-M18 | No corte 1, o transporte usa o `PlayerDoEstudio` de hoje; o `MotorDeEscuta` entra na task 7 | Req 7.10; Transporte; `tasks.md` 1, 2.4, 6.3 e 7 |

## Respostas à R2

A conferência R2 (`/Users/thiagosouza/remix-llm-gemini/.kiro/reports/editor-r2-conferencia-da-spec.md`) e a decisão do condutor (2026-12-01, 16:25) mudaram:

| Código | O que mudou | Onde |
|---|---|---|
| R2-B1 | Depois da graça, o script tenta o `mkdir` de novo; se falhar outra vez, sai com 94 e o erro do `mkdir` no log. A primeira chamada de verdade da 1.1 é um `true` pelo script | `trava-build.sh`; `tasks.md`, tabela dos códigos e 1.1 |
| R2-B2 | A outra linha é do condutor (caminho fixo e formato do `dono`). Se no primeiro cruzamento uma linha sair com 91 em vez de esperar, `question` | `tasks.md`, notas |
| R2-I1 | O comando roda num grupo de processos próprio (`set -m`); o TERM vai ao grupo inteiro, e o que sobrar em 10 s leva KILL, antes de soltar a trava. Caso 9 novo no teste | `trava-build.sh`; `trava-build-teste.sh` |
| R2-I2 | O agente guarda o PID do script (`$!`); sem arquivo de código e com o PID morto, trata como 91 | `tasks.md`, notas |
| R2-I3 | A cópia de uso fica em `/Users/thiagosouza/.remix-llm-trava/trava-build.sh` (cópia, não link, com `chmod +x`); a de `.kiro/specs/editor-de-remix/` é a fonte no git; a spec só chama o caminho fixo; mudar o script é decisão do condutor | `tasks.md`; cabeçalho do `trava-build.sh` |
| R2-I4 | O rascunho `editor/rascunho.json`: gravado a cada mudança com edições não salvas, apagado no salvar, oferecido ao abrir o projeto, depois de "Usar esta" e de "Importar"; a limpeza nunca o apaga; teste no RemixCore | Req 17.6 a 17.13, 12.4; `GuardaDasEdicoes`; `tasks.md` 4.5, 4.6 e 9.1 |
| R2-I5 | Na olhada da task 3, o usuário abre o binário sem a trava; a mensagem diz para fechar o app no fim | `tasks.md` 3 e notas |
| R2-M1 | O script só solta a trava se o `dono` ainda tem o PID dele; senão loga "a trava não é mais minha". Caso 12 novo | `trava-build.sh`; `trava-build-teste.sh` |
| R2-M2 | O cabeçalho e a tabela dizem que o INT só vale em primeiro plano (em segundo plano o `sh` o herda ignorado) | `trava-build.sh`; `tasks.md` |
| R2-M3 | Sem a pasta do `TRAVA_CODIGO`, o script sai com 92 antes de pegar a trava e de rodar o comando. Caso 13 novo | `trava-build.sh`; `trava-build-teste.sh` |
| R2-M4 | "Salvar versão" grava pela chamada longa, com as flags efetivas das opções do projeto; o preview copia as `flags`, e o teste por `Mirror` registra isso (o `perfil` saiu na R9 da outra linha: o motor tem um perfil só) | Req 17.2, 7.1; ponte; `OpcoesDoEditor`; `tasks.md` 4.6 e 6.1 |
| R2-M5 | Rebase no `main` (`77e8094`); citações refeitas nos arquivos que andaram (`Pipeline.swift`, `FilaDeJobs.swift`, `RepositorioDeProjetos.swift`, `Projeto.swift`, `Estudio.swift`, `MotorNativo+Render.swift`, `PipelineTests.swift`) | os três documentos |
| R2-M6 | Sai da maquete a menção a "projetos protegidos" | `maquete.html` |
| Seção 4 | A nota "a task 2 só começa com a 33.2 no `main`" sai: a 33.2 já está no `main` (`8d67b26`). A task 1 começa com outro rebase, se o `main` andar | `tasks.md`, notas e 1 |

## Respostas à R3

O teste de novo da trava (R3, `/Users/thiagosouza/remix-llm-gemini/.kiro/reports/editor-r3-teste-da-trava.md`) e a decisão do condutor (2026-12-01, 17:04) mudaram:

| Código | O que mudou | Onde |
|---|---|---|
| R3-I1 | No `parar_grupo`, primeiro a espera com `kill -0 -- "-$grupo"`, depois o KILL ao grupo, e só no fim o `wait "$filho"`: um comando que ignora o TERM não segura mais a trava. Caso 14 novo (o N1 da R3): 143 em menos de 18 s | `trava-build.sh`; `trava-build-teste.sh` |
| R3-I2 | Antes do TERM, INT ao grupo e espera de até 5 s; depois TERM, com espera de até 10 s, e então KILL. O risco que sobra (um neto noutro grupo que ignora o INT) vai para as notas: as tasks não mandam TERM ao script, e um build lento demais vira `blocked` | `trava-build.sh`; `tasks.md`, notas; Riscos |
| R3-I3 | A outra linha ainda pega a trava à mão: é implantação, fica com o condutor, como o R2-B2. Esta spec não muda | nenhum |
| R3-M1 | O `grupo` é gravado na mesma linha do `filho=$!` | `trava-build.sh` |
| R3-M2 | A linha do 143 diz "lê o log antes de rodar de novo": um comando morto por TERM também dá 143, e só o script escreve "recebi TERM" | `tasks.md`, tabela dos códigos; cabeçalho do `trava-build.sh` |
| Testes | O `trava-build-teste.sh`, mais os testes da R2 e da R3 em cópias com a saída em `/Users/thiagosouza/remix-llm-ui/.build/tmp/editor/`; nenhum limite de tempo mudou. O N2 da R3 segue falhando (o risco do R3-I2) | `tasks.md`, "Teste da trava" |
| Instalação | Só depois dos três testes: cópia para um arquivo temporário na mesma pasta, `chmod +x` e `mv`, nunca `cp` por cima; `cmp` igual à fonte | `/Users/thiagosouza/.remix-llm-trava/trava-build.sh`; `tasks.md` |

## Overview

O editor troca o projeto aberto de duas colunas (`ProjetoView`) por uma área de trabalho no estilo da Adobe e acrescenta a timeline do arranjo, a grade de bateria, o inspector dos campos do plano e o mixer de escuta. O usuário clica, salva a versão quando quer, ouve a seção num preview e desfaz com ⌘Z. Nenhuma edição some sem aviso.

O que não muda:

- O motor C++ (`Sources/RemixMotor/`), a ABI e o formato do plano (`schema_plano.json`).
- O `Pipeline`, a `FilaDeJobs`, os padrões de `OpcoesDoJob`, o `Plano`, a validação, o player do estúdio e o diagnóstico.
- Os painéis de hoje, que entram no layout novo sem edição.

O que é novo:

- Views em `Sources/RemixStudio/Editor/` (sem testes de unidade, conferidas à mão), entre elas `ComandosDoEditor.swift`.
- Tipos puros em `Sources/RemixCore/Editor/`, com testes em `Tests/RemixCoreTests/Editor*Tests.swift`.
- Uma ponte, `Sources/RemixStudio/State/EstudioStore+Editor.swift`, e diffs pequenos: a troca do `ProjetoView()` em `JanelaPrincipalView.swift:17`, uma linha `.commands { ComandosDoEditor() }` no `RemixStudioApp.swift` e a paleta do escuro fixo no `Tema.swift`.

A maquete (`maquete.html`, nesta pasta) mostra a janela inteira com os dados de `exemplos/plano_funk.json`.

Caminhos que começam por `Sources/`, `Tests/` ou `Package.swift` são relativos a `macos/RemixStudio/`. A base é o `main` em `aee2b40` (rebase da task 4, 2026-12-02, 15:53; depois de `1995c30`, só docs) (R5-M3). Tasks da outra spec são citadas pelo número.

## Base conferida no código

Cada linha abaixo foi conferida no worktree `ui/editor-nivel-a` em 2026-12-01, e a R1 conferiu 18 delas de novo. O design depende delas.

| # | Fato | Prova |
|---|---|---|
| F1 | O projeto aberto é o `ProjetoView`, duas colunas de `Cartao` num `HSplitView`, com o arrastar da música | `Views/Shell/JanelaPrincipalView.swift:103-138`; `Theme/Tema.swift:17-29` |
| F2 | O texto do plano é `textoDoPlano`; `secoesDoPlano` lê o JSON inteiro a cada acesso | `State/EstudioStore.swift:37, 412-415` |
| F3 | `ObjetoJSON` guarda a ordem das chaves; atribuir a chave existente mantém a posição; chave nova vai para o fim | `Sources/RemixCore/Models/JSONValor.swift:1-35` |
| F4 | `JSONValor` distingue `.inteiro` de `.real`; `atualizando` só anda por chaves de objeto, não por índice de lista | `JSONValor.swift:53-62, 82-87` |
| F5 | `EscritorJSON.escrever(_, indentacao: 2)` é o `json.dumps(valor, ensure_ascii=False, indent=2)` do Python, com o `repr` de float (`1.0`) | `Sources/RemixCore/Utils/EscritorJSON.swift:1-6` |
| F6 | `LeitorJSON.ler` falha com linha e coluna; o editor de hoje já mostra isso | `Sources/RemixCore/Utils/LeitorJSON.swift:14`; `Sources/RemixCore/State/Estudio.swift:50-58` |
| F7 | `Plano(json:)` ignora chaves desconhecidas; `paraDict()` grava todos os campos com os padrões, na ordem do dataclass | `Sources/RemixCore/Models/Plano.swift:109, 265-298` |
| F8 | Os limites estão em `LimitesDoPlano`; o padrão é 16 ou 32 de `x`, `o`, `.`, ou `""`; uma linha só de `.` conta como base | `Sources/RemixCore/Planejamento/Validacao.swift:18-33, 251, 325-332` |
| F9 | `x` vale ganho 1,0 e `o` vale 0,45; o padrão de 32 alterna os compassos A e B | `Sources/RemixMotor/render/renderizador.cpp:221`; `Sources/RemixMotor/render/grade.cpp:19-25` |
| F10 | kick, clap, hat e perc tocam no bus `bateria`; `virada` troca o clap do último compasso por um rufo; `rolo_de_caixa` também vai à `bateria` | `Sources/RemixMotor/render/programacao_render.cpp:55-73` |
| F11 | Só entram os buses que soam: os instrumentais com `temSom`, depois `vocal` e `fx` | `renderizador.cpp:520-542, 574-575` |
| F12 | `lufs_por_bus` vem por seção, com `null` só para trecho menor que 0,5 s ou sem medida; um bus quase mudo pode vir com -52 a -58 LUFS (R1-M2) | `Sources/RemixMotor/metricas/v2/render.cpp:634-638` |
| F13 | O bus `fx` recebe `impacto`, `sirene` e `riser`; os filtros varrem só a soma `musica`; a pausa silencia tudo | `Sources/RemixMotor/render/mix.cpp:236-275` |
| F14 | Os stems só saem com `exportarStems`, em 24 bits, em `renders/<job>/stems/<bus>.wav`; o padrão é desligado e há testes que fixam isso | `Sources/RemixCore/State/Pipeline.swift:241, 341-346`; `Sources/RemixCore/State/FilaDeJobs.swift:40-41`; `Tests/RemixCoreTests/FilaDeJobsTests.swift:135`; `Tests/RemixCoreTests/PersistenciaTests.swift:155` |
| F15 | O master acrescenta passa-alta de 28 Hz, compressor, ganho para o alvo, limiter, compensação de até 4 dB e corte em 0,99; o alvo é -8 LUFS no funk e -10 nos outros | `Sources/RemixMotor/render/master.cpp:35, 43-44, 62-77`; `renderizador.cpp:567` |
| F16 | `renderizar` com `planoManual` valida, grava uma versão `edicao` e ela vira a atual; a versão é gravada antes do render, então um preview cancelado já gravou a dele | `Pipeline.swift:174-177, 200-212, 241`; `Sources/RemixCore/Persistencia/RepositorioDeProjetos.swift:201-238` |
| F17 | Cada render que termina cria `renders/<job>/` e entra em `projeto.renders` com `secoes` igual ao filtro | `Pipeline.swift:330-364` |
| F18 | O preview parcial aceita índice a partir de 1 ou nome e conserva bpm, kit, tom e swing | `Sources/RemixCore/Models/Plano+Filtro.swift:9-27`; `Pipeline.swift:223-231` |
| F19 | O preparo do A/B chama de "render completo" o render sem flags (perfil `v2`, `flagsEfetivas` vazio) com `secoes` vazio e `remix.wav` no disco; o editor usa `secoes` vazio e `remix.wav` no disco, de qualquer perfil (`v2` ou `python`) e com quaisquer flags | `Pipeline.swift:414-422`; `Projeto.swift:225-226, 231-232` |
| F20 | A fila roda um job por vez, na ordem; cancelar um job na fila o marca cancelado; o que roda tem a `Task` cancelada; `atual` é público | `FilaDeJobs.swift:157-198` |
| F21 | No `EstudioStore`, `enfileirar`, `concluir`, `carregarRender`, `precisaDosPesos` e `pastaDoRender` são `private`; `fila`, `repositorio`, `caches`, `opcoes`, `player`, `ocupado`, `executar` e `recarregar` não são | `EstudioStore.swift:11-24, 72, 77, 242, 261, 267, 295, 339, 459` |
| F22 | O `concluir` do estúdio troca o texto do plano pelo plano do job e abre o render do job; ao abrir o projeto, abre `renders.last`, que pode ser um preview; o "Renderizar" da barra usa a versão salva, e não o texto | `EstudioStore.swift:242-251, 303, 310, 331`; `Pipeline.swift:178` |
| F23 | O repositório é um `actor`; a versão salva vira a atual; a chamada curta `salvarVersaoDoPlano(_:origem:em:)` grava sem flags, e a longa recebe `flagsEfetivas` e `reparos`, os dois com o padrão vazio no `RepositorioDeProjetosEmDisco` | `RepositorioDeProjetos.swift:28-31, 37, 201-238` |
| F24 | O player de hoje são dois `AVAudioPlayer`; o `PlayerView` lê a posição a cada 0,1 s | `Sources/RemixCore/Audio/Player.swift:34-75`; `Views/Player/PlayerView.swift:54` |
| F25 | `REMIX_ESTUDIO_RAIZ` aponta projetos e caches para outra pasta; `REMIX_AB_RAIZ` aponta as sessões A/B | `EstudioStore.swift:53-58`; `Sources/RemixStudio/Store/AppStore.swift:15-17` |
| F26 | Atalhos de hoje: ⌘O, ⌘R, ⇧⌘R, ⌘. e ⇧⌘B; a janela do A/B usa letras sem modificador e ⌘↩ nela mesma; os botões da barra só se desligam com job do estúdio | `Views/Shell/Comandos.swift:12-18, 51-63`; `RemixStudioApp.swift:58`; `Views/AB/ABEnsaioView.swift:63, 143` |
| F27 | O app não tem alvo de teste; a lógica das telas mora no RemixCore | `Package.swift:60-69`; `Estudio.swift:3` |
| F28 | "Recalcular análise" faz o job refazer a análise inteira e gravar o cache; projeto novo começa no planejador Automático | `Pipeline.swift:149-154`; `FilaDeJobs.swift:30` |
| F29 | Desde a 33.2 e a R9, `OpcoesDoJob` tem `flags` (vazio por padrão), e o motor tem um perfil só; desde a 33.7, tem também `verificar` (`false` por padrão), que liga o verificador e os reparos no render inteiro. O pipeline grava a versão com as flags efetivas calculadas pelo catálogo do motor | `FilaDeJobs.swift:56-59`; `Pipeline.swift:127, 208-211, 280-323` |
| F30 | Trocam o texto sem job: fechar o projeto (`fechar` zera o texto), "Importar plano JSON…" e "Usar esta" | `EstudioStore.swift:94-105, 390-409` |

## Decisões aplicadas

| Decisão | Como entra no design |
|---|---|
| E1 Área de trabalho da Adobe | `AreaDeTrabalhoView`: transporte na barra, timeline no centro, inspector à direita, painel de baixo com abas, barra de status. Painéis de hoje sem edição |
| E2 Timeline | `LayoutDaTimeline`, `RelogioDoArranjo` e `FaixasDosBuses`. Faixas de `lufs_por_bus` do Render de Referência; o plano é a base sem render |
| E3 Grade | `GradeDePassos` e `GradeDePassosView`. O clique só edita |
| E4 Inspector | `CamposDoInspector` e `InspectorDoEditorView`. Campos do formato do plano, nos limites de `validarPlano` (R1-M16) |
| E5 Edição que preserva o JSON | `EdicaoDoPlano`: troca o valor no `JSONValor` e escreve com o `EscritorJSON`. Nunca pelo `Plano` |
| E6 Ouvir seção | `ControleDoPreview` (o último vence), `MapaDoPreview`, `OpcoesDoEditor` e a ponte `enfileirarDoEditor`. O job `renderizar` de hoje, com stems e sem MIDI só nos jobs do editor. Cada preview grava versão, como hoje |
| E7 Mixer | `EstadoDoMixer` e `MotorDeEscuta` (`AVAudioEngine`), com Master no mesmo ponto e proteção na soma |
| E8 Desfazer | `HistoricoDoEditor`, ligado ao `UndoManager` da janela. O `PlanoView` vira a aba JSON (avançado) |
| E9 Atalhos e acessibilidade | `AtalhosDoEditor` e as regras de acessibilidade abaixo |
| E10 Limpeza | `RegistroDePreviews` e `LimpezaDePreviews`, só no projeto aberto, nunca no A/B |
| E11 Inventário | A tabela "onde fica hoje → onde fica no editor", abaixo |
| E12 Tema | Duas opções; o usuário escolhe na parada da task 3, no app de verdade; Visualização ▸ Tema |
| R1-B1 Salvar | `GuardaDasEdicoes` e a ponte `salvarVersaoDoEditor`. Salvar é explícito |

## Arquitetura

```text
RemixStudio (app, conferido à mão)                     RemixCore (puro, com testes)
┌───────────────────────────────────────────┐         ┌───────────────────────────────────────────┐
│ Editor/AreaDeTrabalhoView                 │         │ Editor/DocumentoDoPlano                   │
│   TransporteDoEditor (ToolbarContent)     │         │ Editor/EdicaoDoPlano                      │
│   TimelineDoArranjoView                   │  usa    │ Editor/GradeDePassos                      │
│   InspectorDoEditorView                   │ ──────▶ │ Editor/CamposDoInspector                  │
│   PainelDeBaixoView                       │         │ Editor/HistoricoDoEditor                  │
│     GradeDePassosView · MixerDeEscutaView │         │ Editor/GuardaDasEdicoes                   │
│     PlanoView, PlayerView, AnaliseView,   │         │ Editor/LayoutDaTimeline · RelogioDoArranjo│
│     CriticaView, DiagnosticoView (de hoje)│         │ Editor/FaixasDosBuses · RenderDeReferencia│
│     LogDoEditorView + ProgressoView       │         │ Editor/ControleDoPreview · MapaDoPreview  │
│   BarraDeStatusView                       │         │ Editor/OpcoesDoEditor                     │
│ Editor/ComandosDoEditor (menus)           │         │ Editor/EstadoDoMixer · MotorDeEscuta      │
│ Editor/EditorDoRemix (@Observable)        │         │ Editor/RegistroDePreviews                 │
│ State/EstudioStore+Editor.swift (ponte)   │         │ Editor/LimpezaDePreviews · AtalhosDoEditor│
└───────────────────────────────────────────┘         └───────────────────────────────────────────┘
                     │
                     ▼
   EstudioStore (de hoje) ── FilaDeJobs ── Pipeline ── MotorNativo ── RemixMotor (nada muda)
```

**Quem guarda o quê.**

- O `EstudioStore` continua dono do projeto, das opções, do texto do plano, da análise e dos stems disponíveis. O editor lê e escreve o `textoDoPlano` dele, que é o mesmo texto do `PlanoView`.
- O `EditorDoRemix` (`@Observable`, um por janela) guarda o resto: o `DocumentoDoPlano` lido do texto, a Forma Canônica da Versão Atual, a `GuardaDasEdicoes`, a seção escolhida, o zoom, o transporte, o `ControleDoPreview`, o `EstadoDoMixer`, o player da vez e a `HistoricoDoEditor`. A `AreaDeTrabalhoView` o cria como `@State` e o recria quando o projeto aberto muda.
- Os jobs do editor vão direto para a `FilaDeJobs` pela ponte. Eles não passam pelo `concluir` do estúdio (F22), então não trocam o texto do plano nem o render que o estúdio abriu.

**A ponte `EstudioStore+Editor.swift`.** Uma extensão do `EstudioStore` num arquivo novo. Ela só usa o que não é `private` (F21), então o `EstudioStore.swift` não muda.

```swift
extension EstudioStore {
    /// Job do editor: o `renderizar` de hoje com o plano do editor, sem mudar `opcoes` nem o projeto.json.
    func enfileirarDoEditor(_ opcoesDoJob: OpcoesDoJob) -> Result<Job.ID, ErroDoEditor>
    /// "Salvar versão": valida o texto e grava uma versão `.edicao` com as flags efetivas das opções do projeto, que vira a atual (R1-B1, R2-M4).
    func salvarVersaoDoEditor() async -> Result<Int, ErroDoEditor>
    /// O rascunho `editor/rascunho.json` do projeto aberto: ler, gravar (atômico) e apagar (R2-I4).
    func rascunhoDoProjeto() -> RascunhoDoEditor?
    func gravarRascunho(_ rascunho: RascunhoDoEditor) throws
    func apagarRascunho()
    /// A Forma Canônica da versão atual, para "edições não salvas".
    func textoDaVersaoAtual() async -> String?
    /// A pasta de um render do projeto aberto, pelo `resolverCaminho` do repositório.
    func pasta(doRender render: RenderDoProjeto) -> URL?
    /// Os stems da música estão no projeto (stems prontos) ou no cache.
    var stemsProntosParaPreview: Bool { get }
}
```

- `enfileirarDoEditor` recebe as opções montadas por `OpcoesDoEditor` (RemixCore, com teste) e põe `separacao = PadroesDaSeparacao.opcoes()`, que mora no app (`EstudioStore.swift:546`), como o `enfileirar` de hoje (`EstudioStore.swift:273`). Depois chama `fila.enfileirar(.renderizar, projeto:, opcoes:)`. Ela não chama `salvarOpcoes`, então o `projeto.json` guarda as opções do usuário, e não as do job. Ela recusa com `ErroDoEditor` quando os stems não estão prontos, para um clique de preview nunca começar uma separação.
- `salvarVersaoDoEditor` faz o que o `importarPlano` de hoje faz (`EstudioStore.swift:390-399`), com outra origem e as flags: `EditorDoPlano.verificar` com a análise e os stems, e então a chamada longa `repositorio.salvarVersaoDoPlano(plano, origem: .edicao, planejador: "edicao", transporte: nil, modelo: nil, skills: [], flagsEfetivas: flags, em: id)`, a mesma do pipeline (`Pipeline.swift:208-211`), com `flags = try FlagDoMotor.efetivas(opcoes.flags, catalogo: MotorNativo.catalogoDeFlags())`, como o pipeline calcula (`Pipeline.swift:127`), e `recarregar()`. `reparos` fica no padrão vazio (`RepositorioDeProjetos.swift:209`): reparos só nascem no laço do verificador, nas versões `.reparo`. A chamada curta gravaria a versão sem as flags da Saída (F23). Sem análise, ela recusa com "Analise a música (Só analisar)". Com uma flag fora do catálogo do motor (por exemplo, uma removida depois do A/B), `FlagDoMotor.efetivas` lança "Flag desconhecida" (`Flags.swift:60`): o ⌘S recusa com essa mensagem do motor e não grava nada, como o pipeline, que falha antes do job (`Pipeline.swift:125-127`) (R4-M2). Depois de gravar, apaga o rascunho.
- `rascunhoDoProjeto`, `gravarRascunho` e `apagarRascunho` usam `pastaDoProjeto` (`EstudioStore.swift:73`) e o `RascunhoDoEditor` do RemixCore, que lê e grava o arquivo.
- `stemsProntosParaPreview` refaz a conta de `precisaDosPesos` (`EstudioStore.swift:261-265`), que é `private`: com `opcoes.separador == .stemsProntos`, os stems do projeto; senão, `caches.buscarStems(chave:pastaDoProjeto:)` diferente de `nil`.

## Layout

```text
┌ ● ● ● ▤ Funk de baile │ ⏮ ▶  13.2  0:26 / 2:42 · 120 BPM │ Arranjo|Preview │ [Ouvir seção ⌘↩] … Gerar Analisar Planejar Renderizar Cancelar Exportar ┐
├ PROJETOS ┬ Arranjo · render de referência 0007, completo, com stems      [− Ajustar +] ┬ Seção | Plano | Projeto ┤
│ Funk …   │ Compassos  1   5   9   13  17 …                                            │ nome, compassos (🔒)     │
│ Música … │ Seções     [intro ][verso          ][b ][drop           ] …               │ fonte, vocal, loop       │
│          │ bateria M S ▇▇▇▇▇▇ ▇▇▇▇▇▇▇▇▇▇▇▇▇▇▇▇ ▇▇▇ ▇▇▇▇▇▇▇▇▇▇▇▇▇▇▇▇ …               │ bateria/harmonia orig.   │
│          │ baixo   M S ░░░░░░ ▇▇▇▇▇▇▇▇▇▇▇▇▇▇▇▇ ░░░ ▇▇▇▇▇▇▇▇▇▇▇▇▇▇▇▇ …               │ baixo, fx                │
│          ├ Grade | Mixer | JSON (avançado) | Log ‖ Player | Análise | Crítica | Diagnóstico ─────────────────┤
│ ＋ Novo  │ kick  [16→32] ■ · · ■ · · ■ · · · ■ · · ■ · ·                     (rola na horizontal)          │
│ ♪ Teste  │ clap  …                                                                                          │
├──────────┴──────────────────────────────────────────────────────────────────────────────────────────────────┤
│ ● Preview · seção 3 · 72% [Cancelar] · 1 pendente · edições não salvas [Salvar versão ⌘S]   Ouvindo: arranjo ✓ │
└───────────────────────────────────────────────────────────────────────────────────────────────────────────────┘
```

Em SwiftUI:

- `JanelaPrincipalView` troca `ProjetoView()` por `AreaDeTrabalhoView()` no `detail` (`JanelaPrincipalView.swift:17`). O `ProjetoView` fica no arquivo, sem uso, até a integração (R1-I6). O `.dropDestination` e o `.navigationTitle` dele são repetidos, iguais, na `AreaDeTrabalhoView`.
- A cada rebase, a task compara o `ProjetoView` do `main` com o da base. Todo painel novo que outra linha puser nele (a 33.2 mexe na Saída) entra na área de trabalho, no lugar da tabela abaixo.
- A `AreaDeTrabalhoView` é um `VSplitView`: em cima, um `HSplitView` com a timeline e o `InspectorDoEditorView`; embaixo, o `PainelDeBaixoView` na largura toda. Mais um `.safeAreaInset(edge: .bottom)` com a `BarraDeStatusView`, um `.toolbar` com o `TransporteDoEditor` e o `.preferredColorScheme` do tema. O `.toolbar { BarraDeFerramentas() }` de hoje fica.
- O inspector fica num `HSplitView`, e não no `.inspector` do SwiftUI, porque o `.inspector` ocupa a altura toda e tiraria largura do painel de baixo. A grade rola na horizontal quando não cabe (a janela mínima tem 980 pontos, `RemixStudioApp.swift:32`).
- Um botão da barra mostra e esconde o inspector, outro o painel de baixo. Só essa visibilidade vai para `@SceneStorage`; o tamanho das divisórias não é guardado no nível A (R1-M4).
- Cada aba que mostra um render diz qual: "Render do estúdio: `<job>` (completo)" em cima do Player, da Crítica e do Diagnóstico, e "Render de referência: `<job>`" na timeline (R1-M12).
- Onde ficam os painéis de hoje, sem edição:

| Painel | Lugar |
|---|---|
| `FonteView`, `DirecaoView`, `PlanejadorView`, `SaidaView` | Inspector ▸ Projeto, nessa ordem, num `ScrollView` |
| `PlanoView` | aba JSON (avançado) |
| `PlayerView` | aba Player |
| `AnaliseView`, `CriticaView`, `DiagnosticoView` | abas Análise, Crítica e Diagnóstico |
| `ProgressoView` | topo da aba Log, acima do log dos jobs do editor |

## Componentes

### `DocumentoDoPlano` (RemixCore)

Lê o texto do plano uma vez por mudança (M6). A timeline, a grade e o inspector leem dele.

```swift
public struct DocumentoDoPlano: Sendable, Equatable {
    public struct Secao: Sendable, Equatable {
        public let indice: Int              // a partir de 0
        public let nome: String
        public let compassos: Int
        public let inicio: Int              // primeiro compasso no arranjo, a partir de 0
        public let objeto: ObjetoJSON       // o objeto cru da seção, para o inspector e a grade
    }
    public let texto: String
    public let json: JSONValor?
    public let formaCanonica: String?       // EscritorJSON.escrever(json, indentacao: 2), para comparar com a versão atual
    public let erro: String?                // "JSON do plano inválido: … (linha L, coluna C)" ou "secoes[2]: 'compassos' …"
    public let secoes: [Secao]
    public init(texto: String)
}
```

`compassos` que não é inteiro vira erro e a seção não entra na timeline.

### `EdicaoDoPlano` (RemixCore)

Troca um valor e devolve o texto novo na Forma Canônica (E5, I2).

```swift
public enum LinhaDaBateria: String, CaseIterable, Sendable { case kick, clap, hat, perc }

public enum CampoDaSecao: Sendable, Equatable {
    case fonte, vocal, loopCompassos, bateriaOriginal, harmoniaOriginal
    case baixoPadrao, baixoTimbre, baixoSeguirOriginal, baixoVolume
    case fx
    case padrao(LinhaDaBateria)
}
public enum CampoDoPlano: String, Sendable { case bpm, kit, transporSemitons = "transpor_semitons", swing }

public enum EdicaoDoPlano {
    public static func trocar(_ campo: CampoDaSecao, daSecao indice: Int, por valor: JSONValor, em texto: String) throws(ErroDeEdicao) -> String
    public static func trocar(_ campo: CampoDoPlano, por valor: JSONValor, em texto: String) throws(ErroDeEdicao) -> String
}
```

`ErroDeEdicao` tem três casos: `jsonInvalido(mensagem:linha:coluna:)`, `secaoInexistente(Int)` e `valorInvalido(String)`. Em erro, o texto não muda.

Regras:

1. Lê com `LeitorJSON.ler`. Erro de leitura vira `ErroDeEdicao.jsonInvalido`.
2. Anda até `secoes[indice]` por índice de lista (F4: o `atualizando` de hoje não faz isso, então o helper é novo e fica neste arquivo).
3. Os campos de `baixo` ficam dentro de `secoes[i].baixo`. Se `baixo` falta ou é `null`, ele vira `{}` com o campo pedido, no fim da seção. `baixo` é campo do formato, então pode ser criado (Req 5.5).
4. Chave existente muda no lugar; chave que falta vai para o fim do objeto (F3). Nenhuma chave é apagada, e nenhuma chave fora do formato é criada.
5. Escreve com `EscritorJSON.escrever(_, indentacao: 2)`.

Números, pela função `numero(_ novo: Double, como antigo: JSONValor?, tipoDoSchema: TipoNumerico) -> JSONValor`:

- `antigo` é `.inteiro` e `novo` é inteiro: `.inteiro`.
- `antigo` é `.real`: `.real`.
- Sem `antigo`: `.inteiro` para `transpor_semitons` e `loop_compassos`; `.real` para `swing` e `baixo.volume`; `bpm` segue o mesmo teste do inteiro.

### `GradeDePassos` (RemixCore)

```swift
public enum CelulaDaGrade: Sendable, Equatable { case forte, fraca, silencio, desligada, repete }

public enum GradeDePassos {
    /// Ciclo . → x → o → .; "" vira 16 "." antes do clique; tudo "." vira "".
    public static func clicar(_ padrao: String, passo: Int) -> String
    /// 16 → 32 repete o compasso (A A); 32 → 16 fica com A; "" fica "".
    public static func alternarTamanho(_ padrao: String) -> String
    /// As células para desenhar, com `colunas` 16 ou 32 (32 quando alguma linha da seção tem 32).
    public static func celulas(_ padrao: String, colunas: Int) -> [CelulaDaGrade]
}
```

`clicar` num passo fora do tamanho do padrão (a coluna B de uma linha de 16) devolve o padrão igual. A view nem oferece o clique ali.

Cada passo é um elemento com `.focusable()`, toque e `.onKeyPress(.return)` para ciclar, com o traço de botão e a ação de acessibilidade, e não um `Button`: assim o espaço chega à área de trabalho e toca, e o Return cicla (R1-M5). A grade fica num `ScrollView(.horizontal)` com os nomes das linhas fixos.

### `CamposDoInspector` (RemixCore)

Diz o que cada controle pode mostrar e aceitar, com os números de `LimitesDoPlano` (sem copiar números).

```swift
public struct LimitesDoInspector: Sendable, Equatable {
    public let bpm: ClosedRange<Double>?            // nil sem análise
    public let bpmConfortavel: ClosedRange<Double>?
    public let fontes: [String]                      // ids das seções da análise; vazio sem análise
    public let temDrums: Bool                        // para bateria_original
    public let temHarmonia: Bool                     // harmonia, other ou instrumental
    public init(analise: Analise?, stems: Set<String>?)
}

public enum CamposDoInspector {
    public static func alternarEfeito(_ efeito: String, ligado: Bool, em fx: [JSONValor]) -> [JSONValor]  // liga no fim, desliga tirando
    public static func motivoDeSoLeitura(_ campo: String) -> String?                                     // graus, chops, sintes, tom, justificativa, nome, compassos
}
```

Controles:

| Campo | Controle | Limites |
|---|---|---|
| `fonte` | menu com "nenhuma" (`""`) e as seções da análise | só com análise |
| `vocal` | segmentado com os 4 modos | `LimitesDoPlano.modosDeVocal` |
| `loop_compassos` | segmentado 1, 2, 4 | só com `vocal` = `loop` |
| `bateria_original`, `harmonia_original` | toggle | desligado sem o stem |
| `baixo.padrao` | campo monoespaçado | o padrão de F8; grava ao Return ou ao perder o foco |
| `baixo.timbre` | menu | `LimitesDoPlano.timbresDoBaixo` |
| `baixo.seguir_original` | toggle | |
| `baixo.volume` | slider | `LimitesDoPlano.faixaDoVolume`; grava ao soltar |
| `fx` | 9 toggles | `LimitesDoPlano.efeitos`; aviso nos filtros |
| `bpm` | campo numérico | `razaoDoBPM` vezes o BPM da análise; aviso fora de `razaoConfortavelDoBPM` |
| `kit` | segmentado | `LimitesDoPlano.kits` |
| `transpor_semitons` | stepper | `transposicaoMaxima` |
| `swing` | slider de 0 a 0,4, passo 0,05 | o limite de `validar` (`Validacao.swift:82-83`) |

O teste dos limites é uma propriedade com `validarPlano` (R1-M9): para cada campo numérico, o valor na borda do controle passa, e o valor logo fora reprova.

Depois de cada edição, o editor roda `EditorDoPlano.verificar` (`Estudio.swift:50-58`) com a análise e os stems do estúdio e mostra erros e avisos no inspector e na barra de status.

### `HistoricoDoEditor` (RemixCore)

```swift
public struct HistoricoDoEditor: Sendable, Equatable {
    public struct Passo: Sendable, Equatable { public let nome, antes, depois: String }
    public static let limite = 200
    public private(set) var paraDesfazer: [Passo] = []
    public private(set) var paraRefazer: [Passo] = []
    public mutating func registrar(_ passo: Passo)                  // limpa `paraRefazer`; corta os mais velhos
    public mutating func desfazer(textoAtual: String) -> String?    // nil e esvazia se textoAtual != topo.depois
    public mutating func refazer(textoAtual: String) -> String?     // nil e esvazia se textoAtual != topo.antes
    public mutating func esvaziar()
}
```

Ligação com o `UndoManager` da janela (`@Environment(\.undoManager)`):

1. Cada edição chama `historico.registrar` e `undoManager.registerUndo(withTarget:)` com `setActionName(passo.nome)`.
2. O alvo do desfazer chama `historico.desfazer(textoAtual:)`, põe o texto de volta e registra o refazer, no padrão do `UndoManager`.
3. Se o texto mudou por fora (digitação no JSON ou job), o passo não se aplica e a pilha se esvazia (Requisito 9.4). A digitação no JSON nunca vira passo da pilha (Requisito 9.5). Um texto trocado por job fica na `GuardaDasEdicoes`.

**Risco do `TextEditor` (I7).** O `TextEditor` do `PlanoView` registra a digitação no mesmo `UndoManager`. Quando a grade troca o texto, os passos de digitação antigos apontam para um texto que mudou. A regra 3 protege o que o editor desfaz. O que o `TextEditor` desfaz depois de uma troca é do AppKit e fica na lista de conferência da task 4. Se falhar, a task para e pergunta ao condutor, com duas saídas: uma task na outra linha para o `PlanoView` ter `UndoManager` próprio, ou limpar as ações de digitação quando o texto muda por fora.

### `GuardaDasEdicoes` (RemixCore)

Nenhuma edição some sem aviso (R1-B1, R2-I4). A Cópia das Edições mora num arquivo do projeto, `editor/rascunho.json`, e não só na memória: assim ela sobrevive a um job, a "Usar esta", a "Importar", à troca de projeto (que zera o texto, F30) e ao fim do app. O tipo diz, para cada evento, se o editor grava, apaga ou oferece o rascunho; a ponte faz o disco.

```swift
public struct RascunhoDoEditor: Codable, Sendable, Equatable {
    public static let arquivo = "editor/rascunho.json"                      // relativo à pasta do projeto
    public let texto: String                                                // o Texto do Plano cru, mesmo com JSON quebrado
    public let versaoAtual: Int?                                            // a versão sobre a qual as edições foram feitas
    public let gravadoEm: Date
    public static func ler(pastaDoProjeto: URL) -> RascunhoDoEditor?        // ausente ou ilegível: nil
    public func gravar(pastaDoProjeto: URL) throws                          // gravação atômica
    public static func apagar(pastaDoProjeto: URL)
}

public struct GuardaDasEdicoes: Sendable, Equatable {
    public enum Origem: Sendable { case editor, fora }                      // editor: grade, inspector, desfazer, restaurar, preview do editor
    public enum Acao: Sendable, Equatable { case gravar(String), apagar, oferecer }
    public private(set) var rascunho: String?                               // espelho do arquivo
    public private(set) var oferecendo = false
    /// Edições não salvas: as Formas Canônicas do texto e da versão atual diferem (texto que não abre conta como não salvo).
    public static func temEdicoesNaoSalvas(formaDoTexto: String?, formaDaVersaoAtual: String?) -> Bool
    public init(rascunhoNoDisco: String?)
    public mutating func projetoAbriu(texto: String) -> [Acao]              // rascunho diferente: oferecer; igual: apagar
    public mutating func textoMudou(_ texto: String, naoSalvas: Bool, origem: Origem) -> [Acao]
    public mutating func salvou() -> [Acao]                                 // apagar
    public mutating func restaurar() -> String?                             // devolve o rascunho para virar o texto (passo do desfazer)
    public mutating func descartar() -> [Acao]                              // apagar
}
```

As regras de `textoMudou`, nesta ordem:

| Situação | Ação |
|---|---|
| Uma oferta está aberta | nada: o rascunho fica como está até "Restaurar" ou "Descartar" |
| Há edições não salvas | `gravar(texto)`, venha a mudança do editor ou de fora (a digitação no JSON também) |
| Sem edições não salvas, mudança do editor | `apagar` (desfazer tudo, um preview que gravou a versão) |
| Sem edições não salvas, mudança de fora, rascunho diferente do texto | `oferecer` (o fim de um job, "Usar esta", "Importar") |
| Sem edições não salvas, mudança de fora, sem rascunho ou igual | nada |

Como o editor usa:

- O `EditorDoRemix` observa `estudio.textoDoPlano`. Ele sabe quais mudanças são dele (`origem: .editor`); as outras são `.fora`.
- Ao abrir o projeto, a ponte lê o arquivo e o editor chama `projetoAbriu`. A "Música de teste" e um projeto novo começam sem rascunho.
- Enquanto `estudio.ocupado`, a grade e o inspector ficam só para leitura, com "o estúdio está rodando um job". A digitação no JSON durante o job grava o rascunho, como fora do job.
- O `concluir` do estúdio troca o texto pelo plano do job, que é a Versão Atual (F22): sem edições não salvas, mudança de fora, rascunho diferente, então `oferecer`. Um job sem plano (Só analisar) não troca o texto, e nada acontece.
- "Usar esta" e "Importar" trocam o texto e a versão atual (F30), e caem na mesma regra.
- "Restaurar edições" põe o rascunho de volta como um passo da `HistoricoDoEditor`, então ⌘Z desfaz o restauro. O texto volta a ter edições não salvas, e o rascunho é gravado de novo.
- O rascunho guarda o texto cru, mesmo com JSON quebrado, para nunca perder uma digitação pela metade.
- A limpeza de previews nunca apaga o rascunho (Req 17.13).
- Com isso, ⇧⌘R com edições não salvas renderiza a versão atual (F22), e as edições voltam com um clique.

Os arquivos dos donos bastam: a ponte (`salvarVersaoDoEditor`, `textoDaVersaoAtual`, `rascunhoDoProjeto`, `gravarRascunho`, `apagarRascunho`), o `ComandosDoEditor` (⌘S, Restaurar, Descartar) e o `EditorDoRemix`. Avisar antes do ⇧⌘R mudaria `Comandos.swift:61`, que é da outra linha; a cópia cobre o caso, e isso fica fora do nível A. Se a conferência da 4.6 mostrar que falta outro arquivo, a task diz a linha e o motivo e para com `question`.

### `LayoutDaTimeline` e `RelogioDoArranjo` (RemixCore)

```swift
public struct LayoutDaTimeline: Sendable, Equatable {
    public struct Bloco: Sendable, Equatable { public let indice: Int; public let x, largura: Double; public let temFiltro: Bool }
    public struct Marca: Sendable, Equatable { public let compasso: Int; public let x: Double; public let rotulo: String? }
    public static let zoom: ClosedRange<Double> = 4...80          // pontos por compasso
    public let pontosPorCompasso, largura: Double
    public let blocos: [Bloco]
    public let marcas: [Marca]
    public init(secoes: [DocumentoDoPlano.Secao], pontosPorCompasso: Double)
    public static func ajustar(larguraVisivel: Double, compassos: Int) -> Double
    public static func passoDosRotulos(pontosPorCompasso: Double) -> Int   // 1, 2, 4, 8 ou 16, o menor com 30 pt ou mais
    public func compasso(emX x: Double) -> Double
    public func x(doCompasso compasso: Double) -> Double
}

public struct RelogioDoArranjo: Sendable, Equatable {
    /// O BPM vem do plano.json e os marcos do render.json do render que toca, nunca do texto editado (R1-M3). Sem marcos (render importado
    /// do Python), `compassosDoRender`, o total do plano.json desse render, é o fim do arranjo para `andar` (R4-M5).
    public init(bpmDoRender: Double, marcos: [MarcoDoRemix], compassosDoRender: Int? = nil)
    public func segundos(doCompasso compasso: Double) -> Double
    public func compasso(emSegundos segundos: Double) -> Double
    public func andar(_ compassos: Int, de segundos: Double) -> Double  // para o começo do compasso, limitado ao arranjo
}
```

O compasso dura `240 / bpmDoRender` segundos (4 tempos). Com marcos, o começo de cada seção vem de `inicio_s`, e dentro dela vale a conta. Um teste usa um `bpm` editado no texto diferente do `bpm` do render e confere que o relógio segue o render.

### `FaixasDosBuses` e `RenderDeReferencia` (RemixCore)

```swift
public enum PresencaNaSecao: Sendable, Equatable { case lufs(Double), silencio, peloPlano(Bool) }
public struct FaixaDeBus: Sendable, Equatable { public let bus: String; public let secoes: [PresencaNaSecao]; public let medida: Bool }

public enum FaixasDosBuses {
    public static let ordem = Pipeline.buses                                  // bateria, baixo, harmonia, chops, sintes, vocal, fx
    public static let limiarDeSilencio = -45.0                                // LUFS; abaixo disso, a faixa mostra silêncio (R1-M2)
    /// nil quando as seções do metricas-v2.json (nome e compassos, na ordem) não batem com as do documento.
    public static func doRender(_ metricas: MetricasV2, documento: DocumentoDoPlano) -> [FaixaDeBus]?
    /// A estimativa pelo plano (Requisito 3.5); só os buses que soam em alguma seção.
    public static func peloPlano(_ documento: DocumentoDoPlano) -> [FaixaDeBus]
}

public enum RenderDeReferencia {
    /// O último render com `secoes` vazio cujo remix.wav existe; `existe` olha o disco (R1-M1).
    public static func escolher(_ renders: [RenderDoProjeto], existe: (RenderDoProjeto) -> Bool) -> RenderDoProjeto?
}
```

`doRender` lê `lufs_por_bus` de `MetricasV2.secoes` (`MotorNativo+Medicao.swift:77-92`), um `[ObjetoJSON]` cru, sem mudar o `DiagnosticoDoRender`. O editor lê `metricas-v2.json`, `plano.json`, `render.json` e a lista de `stems/` do Render de Referência pela pasta que a ponte devolve.

### `ControleDoPreview`, `MapaDoPreview` e `OpcoesDoEditor` (RemixCore)

O último pedido vence (E6, B3). A máquina não conhece a fila; ela devolve ações e a view as executa.

```swift
public struct ControleDoPreview: Sendable, Equatable {
    public enum Tipo: Sendable, Equatable { case preview(secao: Int), completoComStems }
    public struct Pedido: Sendable, Equatable { public let tipo: Tipo; public let plano: JSONValor }
    public enum Acao: Sendable, Equatable { case enfileirar(Pedido), cancelar(UUID) }
    public struct EmCurso: Sendable, Equatable { public let id: UUID; public let tipo: Tipo }
    public private(set) var emCurso: EmCurso?                        // o job do editor na fila ou rodando
    public private(set) var cancelando = false
    public private(set) var pendente: Pedido?
    public mutating func pedir(_ pedido: Pedido) -> [Acao]
    public mutating func enfileirado(_ id: UUID, tipo: Tipo)
    public mutating func terminou(_ id: UUID) -> [Acao]
    public func criou(_ id: UUID) -> Bool                             // para o Cancelar da barra de status
}
```

| Situação | `pedir` faz |
|---|---|
| Nada em curso | `[.enfileirar(pedido)]` |
| Um preview em curso | guarda `pendente = pedido` e, na primeira vez, `[.cancelar(id)]` |
| Um completo com stems em curso | guarda `pendente = pedido`; não cancela |
| Já havia pendente | o novo troca o pendente |

`terminou(id)` limpa `emCurso` e, com pendente, devolve `[.enfileirar(pendente)]`. Job que o editor não criou nunca aparece em `.cancelar`.

```swift
public enum OpcoesDoEditor {
    /// O preview de uma seção (índice a partir de 0; `secoes` vira "\(secao + 1)").
    public static func preview(de opcoes: OpcoesDoJob, plano: JSONValor, secao: Int) -> OpcoesDoJob
    /// "Renderizar com stems": o plano inteiro (`secoes` vazio).
    public static func completoComStems(de opcoes: OpcoesDoJob, plano: JSONValor) -> OpcoesDoJob
    /// A decisão de cada campo de `OpcoesDoJob`, que o teste por `Mirror` confere.
    public static let decisoes: [String: Decisao]                     // .copiar ou .trocar
}
```

As duas funções copiam as opções do projeto e trocam: `planoManual`, `secoes`, `exportarStems = true`, `exportarMIDI = false`, `recalcularAnalise = false` (F28: senão cada preview refaz a análise), `revisar = false`, `separarDeNovo = false`, `permitirDownloadDosPesos = false`, `versaoDoPlano = nil`, `pedidoAB = nil` (R1-I4) e `verificar = false`. Os jobs do editor são prévias, e o editor só muda o plano com ⌘S; o verificador pode gravar versões `.reparo` e trocar o plano do job (`Pipeline.swift:280-323`), então não roda neles, e o "Verificar o render" da Saída vale só para o render da Saída. As `flags` são copiadas (F29), para o preview soar como o render do projeto (R2-M4); em `decisoes`, `flags` é `.copiar` e `verificar` é `.trocar` (para `false`) (R4-M3).

O teste por `Mirror(reflecting: OpcoesDoJob())` lista os campos e compara com `decisoes`. Um campo novo (como foram `flags`, na 33.2 e na R9, e `verificar`, na 33.7) reprova com: "OpcoesDoJob ganhou o campo X: decida em OpcoesDoEditor se o job do editor copia ou troca o valor, ponha em `decisoes` e teste".

```swift
public struct MapaDoPreview: Sendable, Equatable {
    public init(marcosDoPreview: [MarcoDoRemix], secao: Int, inicioNoArranjo: Int, segundosPorCompasso: Double)
    public func compassoNoArranjo(emSegundosDoPreview t: Double) -> Double   // dentro do bloco da seção, limitado ao fim dela
    public var duracaoMusical: Double                                          // sem a cauda de 2,5 s
}
```

O preview começa em 0 s (I6). O mapa usa o primeiro marco do `render.json` do preview (`MarcoDoRemix.lista`, `Estudio.swift:113-122`) e o começo da seção no arranjo para pôr a cabeça de leitura no bloco certo.

### Transporte, em dois cortes

- **Corte 1 (tasks 2 a 6).** O transporte toca o `PlayerDoEstudio` de hoje (`estudio.player`, F24), na faixa Remix, que tem o render que o estúdio abriu. A timeline diz se ele não é o Render de Referência (R1-M12). O relógio lê o `plano.json` e o `render.json` desse render pela `pasta(doRender:)`, e não o `estudio.marcos` (R4-M5). Quando o estúdio abriu um preview (`renderAtual.secoes` não vazio), os marcos só têm as seções do preview, a partir de 0 s: a cabeça de leitura não aparece no arranjo, e a barra de status diz que o estúdio tocou um preview, até o `MapaDoPreview` da task 6 (R4-I1). O preview da task 6 toca num `PlayerDoEstudio` só do editor, com o `remix.wav` do preview. Nada de `AVAudioEngine` antes da parada da task 3 (R1-M18).
- **Corte 2 (task 7).** O `MotorDeEscuta` toca o Render de Referência e o preview, com os buses e o Master.
- Em todo corte, tocar um player pausa o outro: a `AreaDeTrabalhoView` confere `estudio.player.tocando` a cada 0,1 s, como o `PlayerView`.

### `EstadoDoMixer` e `MotorDeEscuta` (RemixCore, task 7)

```swift
public struct EstadoDoMixer: Sendable, Equatable {
    public struct Tira: Sendable, Equatable { public let bus: String; public var volumeDB = 0.0; public var mudo = false; public var solo = false }
    public static let volume: ClosedRange<Double> = -60...6            // -60 dB é -∞
    public private(set) var tiras: [Tira]
    public var master = false
    public init(buses: [String])
    public func ganho(_ bus: String) -> Float      // 0 com master, com mudo ou fora do solo; senão 10^(dB/20)
    public var ganhoDoMaster: Float                // 1 com master, senão 0
    public mutating func alternarMudo(_ bus: String)
    public mutating func alternarSolo(_ bus: String)
    public mutating func definirVolume(_ bus: String, dB: Double)
}

@MainActor public final class MotorDeEscuta {
    public enum Modo { case tempoReal, offline(quadros: AVAudioFrameCount) }   // offline só nos testes
    public enum Protecao { case limiter, folgaFixa(dB: Double) }              // plano B: .folgaFixa(dB: -9)
    public init(modo: Modo = .tempoReal, protecao: Protecao = .limiter) throws
    public func carregar(master: URL, buses: [String: URL]) throws
    public func tocar(aPartirDe segundos: Double)
    public func pausar()
    public var posicao: Double { get }
    public var tocando: Bool { get }
    public func aplicar(_ estado: EstadoDoMixer)
}
```

Grafo do `MotorDeEscuta`:

```text
bateria ─┐
baixo  ──┤
…        ├─▶ AVAudioMixerNode (soma dos buses) ─▶ proteção (limiter ou folga fixa) ─┐
fx     ──┘                                                                           ├─▶ mainMixerNode ─▶ saída
remix.wav ──────────────────────────────────────────────────────────────────────────┘
```

- Cada arquivo entra num `AVAudioPlayerNode` com `scheduleSegment` a partir do quadro da posição, e todos recebem `play(at:)` com o mesmo `AVAudioTime` (um pouco à frente do `lastRenderTime`). O `AVAudioPlayerNode` lê do disco, então 7 buses não ficam inteiros na memória.
- Master e buses trocam só o volume dos nós, no mesmo ponto (E7).
- A proteção vale só na soma dos buses (B1); o Master não passa por ela.
- Limiter: o `kAudioUnitSubType_PeakLimiter` do sistema, com ataque de 1 ms (o mínimo), soltura de 24 ms e pré-ganho de 0 dB. Os nomes e as faixas dos parâmetros (`kLimiterParam_AttackTime`, `kLimiterParam_DecayTime`, `kLimiterParam_PreGain`) são conferidos no SDK na task 7.3 (não foram conferidos aqui).
- O teste do limiter (R1-M13): dois buses em 0 dBFS somados dão pico de no máximo 1,02 (cerca de +0,2 dBFS) depois dos primeiros 50 ms. Se não passar, a task troca para `.folgaFixa(dB: -9)`, que cobre os +8,4 dBFS da R0, e o mixer avisa que os buses tocam 9 dB mais baixo que o Master.
- O mixer nunca grava nada e não muda o plano (M9).

Sem stems no render que toca, o motor carrega só o `remix.wav`, o mixer fica desligado e mostra "Renderizar com stems".

### `RegistroDePreviews` e `LimpezaDePreviews` (RemixCore)

```swift
public struct RegistroDePreviews: Codable, Sendable, Equatable {
    public static let arquivo = "editor/renders-do-editor.json"      // relativo à pasta do projeto
    public var jobs: [String]                                         // o `job` de cada render criado por um job do editor
    public static func ler(pastaDoProjeto: URL) -> RegistroDePreviews // ausente ou ilegível: vazio
    public func gravar(pastaDoProjeto: URL) throws                    // gravação atômica
}

public enum LimpezaDePreviews {
    public struct Plano: Sendable, Equatable {
        public let previews: [RenderDoProjeto]                        // a pasta inteira sai
        public let stemsDeCompletos: [RenderDoProjeto]                // só a pasta stems/ sai (R1-M11)
    }
    /// Previews (secoes não vazio) e renders completos do registro, fora de `emUso` e fora do Render de Referência.
    public static func escolher(_ renders: [RenderDoProjeto], registro: RegistroDePreviews, referencia: String?, emUso: Set<String>) -> Plano
}
```

- `emUso` tem o render que toca e o `renderAtual` do estúdio; `referencia` é o `job` do Render de Referência, que nunca perde nada.
- O diálogo mostra quantos previews, quantas pastas `stems/` e o tamanho somado no disco, e só age com a confirmação.
- A ponte move para o Lixo (`FileManager.trashItem`), para um engano ter volta, e atualiza `projeto.renders` com `repositorio.atualizar`: tira as entradas dos previews e tira `stems/*.wav` de `arquivos` dos completos. As versões do plano ficam.
- A limpeza nunca abre o Armazém A/B e nunca apaga `editor/rascunho.json` nem o `editor/renders-do-editor.json`.

### `AtalhosDoEditor` (RemixCore)

```swift
public enum TeclaDoEditor: Sendable { case espaco, retorno, esquerda, direita, letraM, letraS }
public enum FocoDoTeclado: Sendable { case campoDeTexto, passoDaGrade, outroBotao, nenhum }
public enum AcaoDoAtalho: Sendable, Equatable { case tocarOuParar, ciclarPassoEmFoco, andar(Int), alternarMudo, alternarSolo }

public enum AtalhosDoEditor {
    public static func acao(_ tecla: TeclaDoEditor, foco: FocoDoTeclado) -> AcaoDoAtalho?
}
```

A view liga as teclas com `.onKeyPress` na raiz da `AreaDeTrabalhoView` e nos passos. ⌘↩ fica no botão "Ouvir seção" da barra (`.keyboardShortcut(.return, modifiers: .command)`), na janela principal só. ⌘Z e ⇧⌘Z vêm do `UndoManager` e do menu Editar.

Os comandos novos ficam em `Sources/RemixStudio/Editor/ComandosDoEditor.swift`, com uma linha só no `RemixStudioApp.swift`: `.commands { ComandosDoEditor() }` (R1-I6). Lá ficam o menu Editor ("Salvar versão" ⌘S, "Ouvir seção", "Restaurar edições", "Descartar edições guardadas" e "Limpar previews deste projeto…") e o item Visualização ▸ Tema (`CommandGroup(after: .toolbar)`). O menu Editor lê o `EditorDoRemix` da janela ativa por `@FocusedValue`, que a `AreaDeTrabalhoView` publica com `focusedSceneValue`.

| Tecla | Ação | Quando |
|---|---|---|
| espaço | tocar ou parar | fora de campo de texto; também com o foco num passo da grade |
| Return | ciclar o passo | com o foco num passo da grade |
| ← e → | andar um compasso (para o começo do compasso) | fora de campo de texto |
| M | mudo do bus escolhido | fora de campo de texto |
| S | solo do bus escolhido | fora de campo de texto |
| ⌘↩ | Ouvir seção | janela principal |
| ⌘S | Salvar versão | janela principal |
| ⌘Z e ⇧⌘Z | desfazer e refazer do editor | fora do `TextEditor` do JSON (lá vale o desfazer dele) |
| ⌘O, ⌘R, ⇧⌘R, ⌘., ⇧⌘B | os de hoje | iguais (F26) |

Com o Acesso Total pelo Teclado ligado, o espaço num botão comum (barra, inspector, mixer) aperta o botão, como no macOS. O passo da grade não é um `Button`, então nele o espaço toca e para, e o Return cicla. A conferência da 8.2 confere os dois casos.

## Fluxos

**Clique num passo.**

1. `GradeDePassosView` chama `editor.clicar(.kick, passo: 4)`. Com `estudio.ocupado`, a grade está só para leitura e nada acontece.
2. O editor calcula `GradeDePassos.clicar(padrão, passo: 4)` e `EdicaoDoPlano.trocar(.padrao(.kick), daSecao: i, por: .texto(novo), em: texto)`.
3. O editor grava `estudio.textoDoPlano`, registra o passo na `HistoricoDoEditor` e no `UndoManager`, refaz o `DocumentoDoPlano` e chama `guarda.textoMudou(…, origem: .editor)`, que grava o rascunho.
4. A timeline, a grade, o inspector e o `PlanoView` redesenham; a barra de status mostra "edições não salvas". Nenhum job, nenhum disco.

**Salvar versão.** ⌘S, o menu Editor ou o botão da barra de status → `estudio.salvarVersaoDoEditor()` → `EditorDoPlano.verificar` → a chamada longa de `salvarVersaoDoPlano(…, origem: .edicao, …, flagsEfetivas:, em:)` → `recarregar()` → `guarda.salvou()` apaga o rascunho → o editor relê a Forma Canônica da Versão Atual, e "edições não salvas" some. Reprovado: os erros no inspector e na barra, nada gravado.

**Edições não salvas e o rascunho.** Cada mudança do texto com edições não salvas grava `editor/rascunho.json` (gravação atômica, pela ponte).

**Job do estúdio com edições não salvas.**

1. "Gerar remix completo", "Só planejar" ou "Renderizar" da barra. `estudio.ocupado` vira verdadeiro; a grade e o inspector ficam só para leitura. O rascunho já está no disco.
2. O job termina; o `concluir` troca o texto pelo plano do job (F22). `guarda.textoMudou(…, naoSalvas: false, origem: .fora)` devolve `oferecer`.
3. A barra de status e o menu Editor oferecem "Restaurar edições" e "Descartar".
4. Restaurar põe o rascunho de volta como passo do desfazer; as edições continuam não salvas até "Salvar versão".

**"Usar esta", "Importar" e abrir o projeto.** "Usar esta" e "Importar plano JSON…" trocam o texto por fora (F30), e a mesma regra oferece o rascunho. Ao abrir o projeto, inclusive depois de trocar de projeto ou de reabrir o app, `guarda.projetoAbriu(texto:)` oferece o rascunho se ele difere do texto, e o apaga se é igual.

**Ouvir seção.**

1. Botão ou ⌘↩. O editor confere: plano aprovado por `EditorDoPlano.verificar` e `stemsProntosParaPreview`.
2. `ControleDoPreview.pedir` devolve as ações. `.cancelar(id)` vira `estudio.fila.cancelar(id)`; `.enfileirar` vira `estudio.enfileirarDoEditor(OpcoesDoEditor.preview(…))`.
3. O editor espera `fila.aguardar(id)` numa `Task`. No fim, `ControleDoPreview.terminou(id)` pode devolver o pendente.
4. Concluído: o editor grava o `job` no `RegistroDePreviews`, chama `estudio.recarregar()`, relê a Versão Atual (o preview gravou uma), abre o `remix.wav` do preview no player da vez, troca a fonte para Preview e toca do começo da seção. A timeline continua no Render de Referência.
5. Erro: a mensagem vai para a barra de status e para o log. Cancelado: só o log, com o aviso de que a versão daquele pedido já foi gravada (F16).

**Master e buses (task 7).** `MotorDeEscuta.carregar(master:buses:)` com a fonte da vez; cada mudança no `EstadoDoMixer` chama `aplicar`; o botão Master troca `master` e só os volumes mudam.

**Desfazer.** ⌘Z → `UndoManager` → `editor.desfazer()` → `HistoricoDoEditor.desfazer(textoAtual:)` → texto de antes, ou pilha vazia se o texto mudou por fora.

**Limpeza.** Menu "Editor ▸ Limpar previews deste projeto…" → `LimpezaDePreviews.escolher` → diálogo com as contagens e o tamanho → `trashItem` → `repositorio.atualizar` → `estudio.recarregar()`.

## Acessibilidade

- Grade: um elemento por passo, com o traço de botão, `accessibilityLabel` "Kick, passo 5 de 16", `accessibilityValue` "forte", "fraca", "silêncio" ou "linha desligada" e a ação de ciclar. `x` é um quadrado cheio, `o` é um anel, `.` é um ponto, e a linha desligada tem hachura. A cor nunca é a única pista (M2).
- Timeline: cada Bloco de Seção é um `Button`, como na `TimelineDoPlano` de hoje (`PlanoView.swift:106-133`), com rótulo "Seção 3: breque, 4 compassos, do 25 ao 28, fonte S8, vocal stutter". O desenho das faixas fica num `Canvas` com um elemento de acessibilidade por faixa ("Faixa bateria: soa em 8 de 8 seções").
- Mixer e inspector: `Slider` e `Toggle` com rótulo ("Volume do bus bateria", "Mudo bateria", "Solo bateria").
- Transporte: `accessibilityValue` com "compasso 13, tempo 2, 0 minutos e 26 segundos".
- Contraste de 4,5:1 no texto e 3:1 nas formas, conferido no claro e no escuro.

## Tema

| Opção | Como fica |
|---|---|
| Seguir o sistema | As cores e os materiais do sistema, como hoje (`Tema.swift:3`). No macOS 27 a barra e a lateral já vêm com o vidro do sistema |
| Escuro fixo | `.preferredColorScheme(.dark)` na `AreaDeTrabalhoView` (R1-I6) e a paleta do editor em `Tema.swift`: fundos cinza de `#1d1d1d` a `#2c2c2c`, acento azul `#2d8ceb`, cantos de 3 pt, como a Adobe. A barra fica opaca com `toolbarBackground`, se o macOS aceitar na janela; senão fica o vidro escuro do sistema |

- A task 2.5 faz as duas opções e confere o `toolbarBackground` no macOS 27, antes da parada.
- Na parada da task 3, o usuário vê as capturas das duas barras de verdade e escolhe uma vez (R1-I1, R1-I2). O app começa com ela.
- A escolha fica no `UserDefaults` (`editor.tema`) e no item Visualização ▸ Tema. Uma conferência que muda o tema anota o valor antes e o devolve no fim (R1-M14).

## Inventário: onde fica hoje → onde fica no editor

Uma linha por linha do inventário de `.kiro/specs/app-nativo-macos/design.md:1320-1364`. Nenhuma capacidade sai.

| Capacidade | Hoje no app | No editor |
|---|---|---|
| Arquivo da música | Arrastar para a janela ou ⌘O; Fonte | Igual: arrastar para a Área de Trabalho, ⌘O e Inspector ▸ Projeto ▸ Fonte |
| `--stems` e upload de stems | Fonte ▸ Stems prontos | Inspector ▸ Projeto ▸ Fonte |
| `--samples` | Fonte ▸ Kit de bateria | Inspector ▸ Projeto ▸ Fonte |
| `--separador demucs` | Fonte ▸ Separação | Inspector ▸ Projeto ▸ Fonte |
| `--separador uvr` | Não migra (D13) | Não migra |
| `--cache` | Ajustes ▸ Armazenamento | Igual (Ajustes não muda) |
| `--sem-cache-analise`, "Recalcular análise" | Fonte | Inspector ▸ Projeto ▸ Fonte (os jobs do editor não recalculam) |
| `--pedido`, prompt extra e chips | Direção | Inspector ▸ Projeto ▸ Direção |
| `--planejador` | Planejador | Inspector ▸ Projeto ▸ Planejador |
| `--modelo` | Planejador; padrão em Ajustes | Inspector ▸ Projeto ▸ Planejador; Ajustes igual |
| `--thinking` | Planejador ▸ Raciocínio | Inspector ▸ Projeto ▸ Planejador |
| `GEMINI_API_KEY` | Ajustes ▸ Gemini | Igual |
| `--estilo`, `--bpm` | Planejador ▸ Regras | Inspector ▸ Projeto ▸ Planejador |
| `--plano` | Plano ▸ Importar plano JSON… | Aba JSON (avançado) ▸ Importar plano JSON… |
| `--salvar-plano` | Versões no projeto; Exportar ▸ Plano JSON… | Igual; mais "Salvar versão" (⌘S); o histórico fica na aba JSON (avançado) |
| Editor do plano | Plano: Formatar, Validar, "Aplicar e renderizar" | Aba JSON (avançado), igual; mais a Grade, o Inspector e "Salvar versão" |
| `--secoes` e timeline clicável | Saída ▸ Preview parcial; timeline do Plano | "Ouvir seção" (⌘↩); os dois de hoje ficam na Saída e na aba JSON (avançado) |
| `--saida` | `remix.wav`; Exportar ▸ Remix WAV… | Igual |
| `--exportar-stems` | Saída ▸ Exportar stems; Exportar ▸ Stems do remix… | Igual; mais "Renderizar com stems" no Mixer |
| `--exportar-midi` | Saída ▸ Exportar MIDI; Exportar ▸ MIDI… | Igual. Os jobs do editor não gravam MIDI: o MIDI sai do Renderizar da barra |
| `--relatorio` | Crítica | Aba Crítica, com o `job` do render |
| `--revisar` | Saída ▸ Loop de crítica | Inspector ▸ Projeto ▸ Saída (os jobs do editor não revisam) |
| Completo, Só analisar, Só planejar, Re-renderizar | Barra e menu Remix | Igual. Com edições não salvas, o render usa a versão atual e as edições ficam na Cópia das Edições (Req 17) |
| Música de teste | Barra lateral | Igual |
| Progresso e logs | Progresso, com Cancelar | Barra de status e aba Log (`ProgressoView` no topo) |
| Player remix e original, forma de onda | Player | Aba Player (`PlayerView`), com o `job` do render; o transporte toca o render do estúdio no corte 1 e o Render de Referência e o preview na task 7 |
| Resumo da análise e dos marcos | Análise e Plano | Aba Análise; blocos e régua da timeline |
| Avisos da validação | Log e lista no Plano | Aba JSON (avançado), Inspector e barra de status |
| Sessões e jobs | Projetos persistentes; importação de `.stems` | Igual |
| Vertex AI | Não migra | Não migra |
| Teste ABX e A/B (capacidade nova) | Janela Teste A/B (⇧⌘B) | Igual, sem mudança |
| Métricas v2 e Diagnóstico (nova) | Painel Diagnóstico | Aba Diagnóstico, com o `job`; e os LUFS por bus nas faixas |
| Perfis e flags (nova, Q2 e Q3) | Saída e Ajustes ▸ Qualidade | Inspector ▸ Projeto ▸ Saída; o que a 33.2 puser na `SaidaView` ou no `ProjetoView` entra no rebase |
| Planejador v2 (nova, Q4) | Planejador ▸ Gemini v2 | Inspector ▸ Projeto ▸ Planejador; idem para a 40.6 |
| Áudio para o LLM (nova) | Ajustes ▸ Qualidade | Igual |
| Visualizador de skills (nova) | Ajuda ▸ Skills | Igual |

## Erros e casos de borda

| Caso | O que o editor faz |
|---|---|
| Texto do plano não abre | Timeline mostra o erro; grade e inspector desligados com linha e coluna; "Ouvir seção" e "Salvar versão" desligados |
| Seção escolhida sumiu | Escolhe a última que existe |
| Sem análise | Grade funciona; `fonte` e limites de `bpm` só para leitura; "Ouvir seção" e "Salvar versão" pedem "Só analisar" |
| Sem stems no cache | "Ouvir seção" pede "Só analisar"; nada de separação por clique |
| Job do estúdio rodando | Grade e inspector só para leitura, com o motivo; a Cópia das Edições guarda o que não foi salvo |
| Job do estúdio, "Usar esta" ou "Importar" trocou o texto com edições não salvas | "Restaurar edições" e "Descartar" na barra de status e no menu Editor, pelo rascunho |
| O app fecha, ou o usuário troca de projeto, com edições não salvas | O rascunho fica no disco; ao reabrir o projeto, o editor oferece "Restaurar edições" |
| Preview falha | Mensagem na barra de status e no log; o pendente, se houver, segue |
| Preview cancelado | O log diz que a versão daquele pedido já foi gravada (F16) |
| Cancelamento demora (o motor pode levar segundos sob carga, `.kiro/reports/fase4-relatorio.md:115-119`) | A barra mostra "cancelando…"; o pendente espera |
| Render de referência sem `metricas-v2.json` (importado do Python) | Faixas pelo plano |
| Render de referência sem stems | Mixer desligado com "Renderizar com stems"; o transporte toca o `remix.wav` |
| Sem render completo no disco | Faixas pelo plano; transporte desligado até o primeiro render |
| Projeto muda com job do editor rodando | O job termina; o registro vai para o projeto do job (`Job.projeto`); o editor novo não toca o resultado |
| Ao reabrir, o estúdio abre `renders.last`, que pode ser um preview (F22) | A aba Player diz o `job`; a timeline diz o Render de Referência |

## Testes

Lógica (TDD, Swift Testing, em `Tests/RemixCoreTests/`):

| Arquivo | O que prova |
|---|---|
| `EditorDocumentoTests.swift` | Leitura das seções, início de cada uma, Forma Canônica, erro com linha e coluna |
| `EditorLayoutTests.swift` | Blocos, régua, passo dos rótulos, zoom e conversões x ↔ compasso; `RelogioDoArranjo` com o BPM do render, mesmo com `bpm` editado no texto |
| `EditorFaixasTests.swift` | `lufs_por_bus` com `null` e abaixo de -45 LUFS como silêncio; seções que não batem dão `nil`; estimativa pelo plano com `plano_funk.json`; `RenderDeReferencia` só com `remix.wav` no disco |
| `EditorEdicaoTests.swift` | Propriedade: para cada plano de `exemplos/` (mais um com `"formato": 2`, `grave` e `breque`) e cada edição, a Forma Canônica só muda no campo; números `1.0` e inteiros; chave nova no fim; nada fora do formato |
| `EditorGradeTests.swift` | Ciclo, linha desligada, 16/32, tudo `.` vira `""`, colunas e `repete` |
| `EditorHistoricoTests.swift` | Desfazer e refazer, texto mudado por fora esvazia, limite de 200 |
| `EditorGuardaTests.swift` | Edições não salvas pela Forma Canônica; a tabela de `textoMudou` (gravar com edições não salvas, de qualquer origem; apagar quando o editor volta à versão atual; oferecer quando a troca vem de fora e o rascunho difere; nada com oferta aberta); `projetoAbriu` oferece ou apaga; `salvou` e `descartar` apagam; `restaurar`; e o `RascunhoDoEditor` numa pasta de teste: ler, gravar atômico, apagar, texto com JSON quebrado, arquivo ilegível dá `nil` (R2-I4) |
| `EditorInspectorTests.swift` | Propriedade com `validarPlano`: borda passa, logo fora reprova; efeitos no fim e fora; motivos de só leitura |
| `EditorPreviewTests.swift` | `ControleDoPreview` (último vence, um pendente, nunca cancela o completo com stems), `MapaDoPreview` e `OpcoesDoEditor`: stems ligado; MIDI, `recalcularAnalise`, `revisar` e `verificar` desligados; as `flags` e o resto copiados (um projeto com flags dá um preview com as mesmas flags); o `Mirror` de `OpcoesDoJob` contra `decisoes`; os padrões de `OpcoesDoJob()` intactos |
| `EditorRegistroTests.swift` | `RegistroDePreviews`: ler, gravar atômico, arquivo ausente ou ilegível dá vazio |
| `EditorMedicaoDoPreviewTests.swift` | Com `REMIX_MEDIR=1`: o tempo do preview de uma seção, com stems e sem MIDI, na música de teste (P3) |
| `EditorStemsDoJobTests.swift` | Um job com stems grava `stems/<bus>.wav` para cada bus de `nomesDosBuses`, em 24 bits, com o tamanho do `remix.wav` (M4) |
| `EditorMixerTests.swift` | `EstadoDoMixer`: solo, mudo, dB e master |
| `EditorMotorDeEscutaTests.swift` | O `MotorDeEscuta` offline: começa no ponto pedido, solo e mudo na saída, limiter com pico de no máximo 1,02 depois de 50 ms, Master no mesmo quadro |
| `EditorAtalhosTests.swift` | A tabela de atalhos por foco, com espaço e Return no passo da grade |
| `EditorLimpezaTests.swift` | Só previews do registro saem; `stems/` de completos antigos do editor sai; referência, em uso e não registrados ficam |

Telas: cada task traz uma lista de conferência à mão, num projeto novo da "Música de teste", com o planejador em Regras e as pastas de teste (`REMIX_ESTUDIO_RAIZ` e `REMIX_AB_RAIZ`, F25), pelo script de uso `/Users/thiagosouza/.remix-llm-trava/trava-build.sh`. A exceção é a olhada do usuário na task 3, sem a trava (R2-I5).

Não rodam no worktree sem preparo: as suítes de referências locais (só com `REMIX_REFERENCIAS_LOCAIS`), as lentas (`REMIX_TESTES_LENTOS=1`) e as de medição (`REMIX_MEDIR=1`). Cada relatório diz quais não rodaram.

## Riscos e perguntas abertas

| Risco | Tratamento |
|---|---|
| O desfazer do `TextEditor` se mistura com o do editor (I7) | Regra do texto mudado por fora; conferência à mão na task 4; pergunta ao condutor se falhar |
| Uma edição some quando um job do estúdio troca o texto (R1-B1) | Salvar explícito, só leitura com job, Cópia das Edições e "Restaurar edições" (Req 17) |
| O preview pode ser lento (P3) | Medido na 4.1 antes das telas de preview; o preview não recalcula a análise |
| Cada preview que passa da validação grava uma versão `edicao`, mesmo cancelado (F16) | Aviso no botão e no log; o histórico cresce. Mudar isso é da outra linha (B3) |
| O preview soa diferente dentro do remix (master sozinho) | Aviso no botão e no log |
| O mixer não soa como o remix (B1 da R0) | Nome "antes do master", lista do que falta, aviso nos filtros e o botão Master |
| O limiter do sistema deixa passar pico (R1-M13) | Teste com tolerância; plano B de folga fixa de -9 dB |
| Disco: cerca de 65 MB por preview de 16 compassos com 7 buses (M3, estimativa) e cerca de 450 MB de stems por render completo de 4 min | Limpeza de previews e dos `stems/` de completos antigos, com o tamanho |
| As tasks 33.2, 33.5, 33.7, 34.1 e 40.6 mexem em `SaidaView`, `ProjetoView`, `Plano.swift`, `Validacao.swift`, `OpcoesDoJob` e no Diagnóstico (P5, R1-I6) | O editor não edita esses arquivos; `ProjetoView` comparado a cada rebase; o `Mirror` reprova campo novo de `OpcoesDoJob`; a 33.2, a 33.5, a 33.7 e a 34.1 (o campo `grave` do formato 2) já estão no `main` (`1995c30`, rebase da task 2; a base da task 4 é `aee2b40`, que só trouxe docs, R5-M3); a 40.6 ainda não (R4-M6) |
| A trava fica presa se o processo morrer com SIGKILL (R1-B2, R2-I2) | O script nunca apaga trava alheia: a próxima chamada sai com 91; o agente guarda o PID do script e trata "sem código e PID morto" como 91; ele pergunta ao condutor |
| O `mkdir` da trava de verdade, em `/Users/thiagosouza`, pode ser negado no sandbox de uma chat (R2-B1) | O script sai com 94 e o erro do `mkdir`; a primeira chamada da 1.1 é um `true` pelo script |
| A outra linha pega a pasta da trava sem o script e sem `pid:` no dono (R2-B2) | O condutor passa à outra linha o caminho fixo e o formato do dono; se no primeiro cruzamento uma linha sair com 91 em vez de esperar, `question` |
| Um neto noutro grupo que ignora o INT segue vivo depois de um cancelamento, e a trava se solta com ele rodando (R3-I2, o N2 da R3) | O script manda INT, TERM e KILL ao grupo; as tasks não mandam TERM ao script; um build lento demais vira `blocked`, para o condutor decidir. Não foi conferido se o `swift test` para os próprios filhos com o INT |
| O rascunho é gravado a cada mudança do texto, até a cada tecla no JSON (R2-I4) | Gravação atômica de um arquivo pequeno (o plano tem cerca de 10 KB); o teste confere ler, gravar e apagar |
| O espaço e as setas podem ir para o lugar errado com outro painel em foco | `AtalhosDoEditor` mais a conferência à mão em cada painel de hoje |
| `toolbarBackground` na janela do macOS 27 não foi conferido | A 2.5 confere antes da parada; a captura da task 3 mostra o que saiu. Desde a R5-M1, ele só vale no escuro fixo; no seguir o sistema, a barra é a do `ProjetoView` de hoje (Req 14.4) |
| No escuro fixo, a tela sem projeto fica no esquema do sistema, porque o `.preferredColorScheme` mora na área de trabalho (R5-M2) | Limite conhecido, anotado na task 10 para o integrador: o conserto põe o esquema na `JanelaPrincipalView.swift:16-27` ou no `WindowGroup`, fora dos diffs desta linha. Com o padrão em seguir o sistema, só aparece se alguém escolher o escuro fixo no menu |
| Duas janelas do app mostram o mesmo projeto, cada uma com a sua pilha | Caso não suportado no nível A; a conferência usa uma janela |

Pergunta para o usuário na aprovação: se ⌘↩ serve para "Ouvir seção". O tema fica para a parada da task 3.

## Onde esta spec diverge das revisões

| Item | A revisão sugeria | Esta spec, pelas decisões |
|---|---|---|
| R0 B3 | Preview sem versão e sem MIDI, mudando `Pipeline.swift` numa task da outra linha | O preview grava versão, como hoje; MIDI desligado e stems ligados só nos jobs do editor; `Pipeline.swift` não muda (E6) |
| R0 M8 | Painel de propriedades só para leitura; a grade é a única edição | O inspector edita os campos do formato (E4, R1-M16) |
| R0 B2 | Trava em `/Users/thiagosouza/remix-llm/.build/tmp/compilando.trava` | Trava em `/Users/thiagosouza/.remix-llm-compilando`, pelo script de uso `/Users/thiagosouza/.remix-llm-trava/trava-build.sh` (R1-B2, R2-I3) |
| R0 I8 | O integrador atualiza o `design.md` da outra spec | Igual, e a tabela de inventário fica aqui (E11) |
| R1-B1 5 | Perguntar ao usuário se o editor salva sozinho | Não se pergunta: salvar é explícito (decisão do condutor) |
| R1-I3 | Perguntar ao usuário sobre a trava nos dois projetos | Não se pergunta: sai do produto e fica nas notas dos agentes (decisão do condutor) |
| R1-M7 | Menu Editor e `@FocusedValue` na 6.3 | Na 4.6, porque o ⌘S do R1-B1 chega antes |
