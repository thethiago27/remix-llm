# Implementation Plan: editor-de-remix

## Overview

O plano entrega o editor de nível A em fatias que se podem ver: primeiro a área de trabalho com a timeline só de leitura e uma parada para o usuário; depois a grade, o inspector, o preview, o mixer, os atalhos, a limpeza e o tema. Cada fatia começa pelos tipos puros do RemixCore, com teste vermelho antes do verde, e termina na tela, conferida à mão.

Os comandos rodam em `/Users/thiagosouza/remix-llm-ui/macos/RemixStudio`. Caminhos que começam por `Sources/`, `Tests/` ou `Package.swift` são relativos a essa pasta. A base é o `main` em `cbe2edf`, no branch `ui/editor-nivel-a`.

As marcas `_Requirements:_` ficam em inglês, como na spec `app-nativo-macos`. Tarefas marcadas **Parada para o usuário** só avançam com uma resposta do usuário, que chega pelo condutor. O agente não simula a resposta.

## Notas (regras desta linha)

**Donos dos arquivos.**

- A UI cria só arquivos novos em `Sources/RemixStudio/Editor/`, `Sources/RemixCore/Editor/`, `Tests/RemixCoreTests/Editor*Tests.swift` e `.kiro/specs/editor-de-remix/`. Os relatórios desta linha ficam em `.kiro/specs/editor-de-remix/relatorios/`.
- Diffs pequenos só em `Sources/RemixStudio/Views/Shell/JanelaPrincipalView.swift`, `Sources/RemixStudio/RemixStudioApp.swift`, `Sources/RemixStudio/Theme/Tema.swift` e num `Sources/RemixStudio/State/EstudioStore+Editor.swift` novo.
- A UI não edita `Sources/RemixMotor/`, `Plano.swift`, `Validacao.swift`, `Pipeline.swift`, `FilaDeJobs.swift`, `Estudio.swift`, `Player.swift`, `Diagnostico.swift`, `Views/Direcao/`, `Views/Diagnostico/`, `Views/Ajustes/`, `Views/AB/`, `Package.swift`, `.kiro/specs/app-nativo-macos/` nem testes que já existem.
- Os painéis de hoje entram sem edição: também `Views/Fonte/`, `Views/Analise/`, `Views/Critica/`, `Views/Plano/` e `Views/Player/` ficam como estão.
- Este design não precisa mudar o `EstudioStore.swift`: a ponte usa só o que não é `private`. Se uma task precisar, ela diz a linha e o motivo e para com `question` antes de mudar.
- Se um rebase der conflito num arquivo da outra linha, a task para e reporta `question`.

**TDD só no RemixCore.**

- Cada subtask de lógica nomeia o tipo puro em `Sources/RemixCore/Editor/` e o arquivo de teste. O `struct` de teste tem o nome do arquivo, para o `--filter` achar.
- Vermelho antes do verde: a primeira rodada do teste novo falha pelo motivo certo, e o log vai para `/Users/thiagosouza/remix-llm-ui/.build/tmp/editor/<subtask>-vermelho.log`; a rodada verde vai para `<subtask>-verde.log`.
- Sem `.skip`, `.only`, `.disabled` nem `withKnownIssue`. Suíte que depende de ambiente usa `.enabled(if:)`, como as que já existem.
- Cada subtask de tela traz uma lista de conferência à mão. O app não tem alvo de teste e não ganha um (`Package.swift:60-69`).

**Build e testes, um por vez nas duas linhas.** A outra chat compila no `main`, em `/Users/thiagosouza/remix-llm`. A trava é a pasta `/Users/thiagosouza/.remix-llm-compilando`:

```sh
# pegar (se o mkdir falhar, espere 2 min e tente de novo)
mkdir /Users/thiagosouza/.remix-llm-compilando && \
  printf 'chat: %s\nhora: %s\n' "<id da chat>" "$(date '+%Y-%m-%d %H:%M:%S %z')" > /Users/thiagosouza/.remix-llm-compilando/dono

# rodar, com o TMPDIR e as referências desta linha
mkdir -p /Users/thiagosouza/remix-llm-ui/.build/tmp/editor
cd /Users/thiagosouza/remix-llm-ui/macos/RemixStudio
TMPDIR=/Users/thiagosouza/remix-llm-ui/.build/tmp \
REMIX_REFERENCIAS_LOCAIS=/Users/thiagosouza/remix-llm/.stems/referencias \
  swift test --disable-sandbox --filter EditorGradeTests 2>&1 | tee /Users/thiagosouza/remix-llm-ui/.build/tmp/editor/4.3-verde.log

# soltar, sempre, mesmo com teste vermelho
rm -f /Users/thiagosouza/.remix-llm-compilando/dono && rmdir /Users/thiagosouza/.remix-llm-compilando
```

- Um `swift build` ou `swift test` por vez, sempre com a trava. Nunca compilar enquanto a outra linha roda a suíte inteira.
- `REMIX_REFERENCIAS_LOCAIS` aponta para as referências do `main`, só para leitura.
- O primeiro build no worktree compila o motor inteiro. Leva minutos e cerca de 1 GB em `.build` (R0, P2).
- Por subtask: os testes `Editor*` e o `swift build` do app. No fim de cada task: o alvo `RemixCoreTests` inteiro, uma vez. Na task 11: a suíte inteira, uma vez.
- Cada relatório diz que suítes não rodaram: as de referências locais sem o manifesto, as lentas (`REMIX_TESTES_LENTOS=1`) e as de medição (`REMIX_MEDIR=1`), quando for o caso.

**Commits.**

- Commits locais no branch `ui/editor-nivel-a`, um por subtask, com os testes verdes. `git add` por caminho, nunca `git add .`. Nunca push.
- Rebase no `main` depois de cada task: `git -C /Users/thiagosouza/remix-llm-ui rebase main`.

**Testes à mão.**

- Só num projeto novo da "Música de teste", com o app apontado para uma pasta de teste:

```sh
REMIX_ESTUDIO_RAIZ=/Users/thiagosouza/remix-llm-ui/.build/tmp/editor/estudio \
  /Users/thiagosouza/remix-llm-ui/macos/RemixStudio/.build/debug/RemixStudio
```

- Nos testes à mão, não escolher o planejador Gemini (ele lê o Keychain). Use Regras ou Automático sem chave.

**Proibido nesta linha.** Escrever em `/Users/thiagosouza/remix-llm` (lá é só leitura, sem `git status`); Python; ler `.env` ou o Keychain; `caffeinate`; abrir ou mudar os projetos `18C9FD48` e `FB5638F9` ou qualquer sessão A/B; preparar sessões A/B ou pedir ao usuário que ouça alguma.

**Relato.** `work_report` com `progress` ao começar cada task. `blocked` se algo travar; `blocked` com `reason=approval` se uma aprovação de ferramenta expirar; `question` se o Mac dormir ou se um teste à mão mostrar um risco da seção "Riscos" do design.

## Tasks

- [ ] 1. Base pura da timeline e do transporte (RemixCore)
  - [ ] 1.1 `DocumentoDoPlano`
    - Tipo: `Sources/RemixCore/Editor/DocumentoDoPlano.swift`. Teste: `Tests/RemixCoreTests/EditorDocumentoTests.swift`
    - Ler as seções de `exemplos/plano_funk.json` com `nome`, `compassos` e o início de cada uma (0, 8, 24, 28, 44, 52, 56, 72)
    - JSON quebrado dá a mensagem com linha e coluna, a mesma de `EditorDoPlano.verificar` (`Estudio.swift:50-58`)
    - `compassos` que não é inteiro dá erro e a seção não entra
    - _Requirements: 2.1, 2.9, 2.10, 6.5_
  - [ ] 1.2 `LayoutDaTimeline` e `RelogioDoArranjo`
    - Tipos: `Sources/RemixCore/Editor/LayoutDaTimeline.swift` e `RelogioDoArranjo.swift`. Teste: `Tests/RemixCoreTests/EditorLayoutTests.swift`
    - Blocos com `x` e largura proporcionais; `temFiltro` com `filtro_abrindo` ou `filtro_fechando`
    - Passo dos rótulos (1, 2, 4, 8 ou 16, o menor com 30 pt ou mais); zoom limitado a 4...80; `ajustar` à largura
    - `x(doCompasso:)` e `compasso(emX:)` são inversos
    - `RelogioDoArranjo`: 240/bpm segundos por compasso; com marcos, o começo de cada seção vem de `inicio_s`; `andar` vai para o começo do compasso e não passa do fim
    - _Requirements: 2.2, 2.3, 2.4, 2.6, 2.8_
  - [ ] 1.3 `FaixasDosBuses`, `RenderDeReferencia` e `ProjetosProtegidos`
    - Tipos: `Sources/RemixCore/Editor/FaixasDosBuses.swift`, `RenderDeReferencia.swift` e `ProjetosProtegidos.swift`. Testes: `Tests/RemixCoreTests/EditorFaixasTests.swift` e `EditorProtecaoTests.swift`
    - `doRender` lê `lufs_por_bus` de um `metricas-v2.json` de teste montado no próprio teste, com `null` como silêncio, na ordem de `Pipeline.buses`; seções que não batem (nome ou compassos) dão `nil`
    - `peloPlano` com `plano_funk.json`: `bateria`, `baixo`, `harmonia`, `vocal` e `fx` soam; `chops` e `sintes` não aparecem; `fx` só nos dois breques (riser e sirene); `vocal` em silêncio no outro
    - `RenderDeReferencia.escolher`: o último com `secoes` vazio e `remix.wav`; preview e render sem `remix.wav` não contam
    - `ProjetosProtegidos.contem`: verdadeiro para UUIDs que começam por `18C9FD48` ou `FB5638F9`, em maiúsculas ou minúsculas; falso para os outros
    - _Requirements: 3.1, 3.2, 3.3, 3.4, 3.5, 3.7, 15.1_
  - [ ] 1.4 `MotorDeEscuta` só com o Master
    - Tipo: `Sources/RemixCore/Editor/MotorDeEscuta.swift`. Teste: `Tests/RemixCoreTests/EditorMotorDeEscutaTests.swift`, com o motor em `.offline` (`enableManualRenderingMode`) e um WAV sintético gravado no `TMPDIR` pelo teste
    - `tocar(aPartirDe:)` no segundo 2 dá, na primeira amostra renderizada, a amostra 88.200 do arquivo
    - `pausar` e `tocar` de novo continuam do mesmo ponto; `posicao` anda com os quadros renderizados
    - _Requirements: 8.2_

- [ ] 2. Área de trabalho e timeline só de leitura (RemixStudio)
  - [ ] 2.1 Ponte e estado do editor
    - `Sources/RemixStudio/State/EstudioStore+Editor.swift` (novo) com `pasta(doRender:)`; o resto da ponte chega na task 6
    - `Sources/RemixStudio/Editor/EditorDoRemix.swift`: o `@Observable` da janela, recriado quando o projeto muda; refaz o `DocumentoDoPlano` quando o `textoDoPlano` muda; abre o Render de Referência (métricas, marcos e lista de `stems/`)
    - Seção escolhida que some depois de uma mudança no JSON vira a última que existe
    - _Requirements: 2.10, 3.1, 6.6, 7.12_
  - [ ] 2.2 `AreaDeTrabalhoView` com os painéis de hoje
    - `Sources/RemixStudio/Editor/AreaDeTrabalhoView.swift`: `VSplitView` com um `HSplitView` em cima (timeline e inspector) e o `PainelDeBaixoView` na largura toda; o inspector com as abas Seção (vazia por ora), Plano (vazia) e Projeto (`FonteView`, `DirecaoView`, `PlanejadorView`, `SaidaView`) e um botão na barra para mostrar e esconder; abas de baixo Grade e Mixer (vazias por ora), JSON (avançado) com o `PlanoView`, Log com o `ProgressoView`, Player, Análise, Crítica e Diagnóstico
    - Diff em `JanelaPrincipalView.swift`: `ProjetoView()` vira `AreaDeTrabalhoView()` (linha 17); o `ProjetoView` sai; o `.dropDestination` e o `.navigationTitle` vão iguais para a área de trabalho
    - Tamanhos e visibilidade em `@SceneStorage`
    - _Requirements: 1.1, 1.2, 1.3, 1.4, 1.5, 1.6, 1.7, 1.8_
  - [ ] 2.3 `TimelineDoArranjoView` só de leitura
    - Régua, blocos (botões com rótulo de acessibilidade), faixas do Render de Referência ou pelo plano, com estilos diferentes, aviso de plano mudado e de filtro, cabeça de leitura, clique na régua, seleção de seção, zoom (botões e pinça)
    - _Requirements: 2.1, 2.2, 2.3, 2.4, 2.5, 2.6, 2.7, 2.8, 2.9, 3.2, 3.4, 3.6, 11.3, 11.4_
  - [ ] 2.4 Transporte e barra de status
    - `TransporteDoEditor` (`ToolbarContent`): voltar ao início, tocar e pausar, compasso.tempo e mm:ss, fonte Arranjo (Preview desligado até a task 6), com o `MotorDeEscuta` tocando o `remix.wav` do Render de Referência
    - Tocar pausa o `PlayerDoEstudio`; o player do estúdio tocando pausa o transporte (conferência a cada 0,1 s)
    - `BarraDeStatusView`: o job de `fila.atual` (etapa e porcentagem), o Render de Referência e a validação do texto; Cancelar só para o job do estúdio
    - _Requirements: 1.9, 1.10, 8.10, 11.6_
  - Conferência à mão (projeto novo da "Música de teste", depois de "Gerar remix completo" com Regras):
    - A janela abre com a lateral de projetos, a barra de hoje, a timeline, o inspector e o painel de baixo; o arrastar de uma música funciona
    - Cada painel de hoje aparece no lugar da tabela do design e funciona como antes (Fonte, Direção, Planejador, Saída, Plano, Player, Análise, Crítica, Diagnóstico, Progresso)
    - Os blocos batem com o plano; a régua troca o passo dos rótulos com o zoom; clicar num bloco escolhe a seção
    - Sem stems, as faixas vêm do `metricas-v2.json`; editar o JSON muda os blocos e mostra o aviso de plano mudado
    - Tocar move a cabeça de leitura e para no fim; tocar o player da aba Player pausa o transporte
    - Claro e escuro do sistema legíveis
  - _Requirements: 1.1, 2.1, 3.1_

- [ ] 3. **Parada para o usuário:** ver o app de verdade
  - O agente reporta `done` da task 2 com o commit e o comando para abrir o binário já compilado (sem `swift run`, então sem trava): `/Users/thiagosouza/remix-llm-ui/macos/RemixStudio/.build/debug/RemixStudio`; com `REMIX_ESTUDIO_RAIZ=/Users/thiagosouza/remix-llm-ui/.build/tmp/editor/estudio` na frente, ele abre só os projetos de teste
  - Junto, uma captura de tela da área de trabalho no claro e no escuro
  - O usuário diz se o layout serve e qual tema prefere. A task 4 só começa com essa resposta, e o que ele pedir entra como subtask antes dela
  - _Requirements: 1.1, 14.2_

- [ ] 4. Grade de passos e desfazer
  - [ ] 4.1 Medir o preview de uma seção
    - Teste: `Tests/RemixCoreTests/EditorMedicaoDoPreviewTests.swift`, ligado por `.enabled(if: REMIX_MEDIR == "1")`, como `Tests/RemixMotorTests/MedicaoTests.swift:130`
    - Na música de teste, um `renderizar` com `planoManual`, `secoes` de uma seção de 8 compassos e de uma de 16, `exportarStems` ligado e `exportarMIDI` desligado, pelo `Pipeline` (o mesmo caminho de `Tests/RemixCoreTests/PipelineTests.swift:293`); registra o tempo do job e o tamanho da pasta do render
    - O relatório da task traz os números. Se o preview de 16 compassos passar de 10 s, a task reporta `question` ao condutor antes da task 6, com a medida
    - _Requirements: 7.1_
  - [ ] 4.2 `EdicaoDoPlano`
    - Tipo: `Sources/RemixCore/Editor/EdicaoDoPlano.swift`. Teste: `Tests/RemixCoreTests/EditorEdicaoTests.swift`
    - Propriedade: para cada plano de `exemplos/` e para um plano de teste com `formato`, `grave`, `breque`, um `1.0` e uma chave desconhecida dentro de uma seção, cada edição dá uma Forma Canônica igual à de antes em tudo menos o valor editado (comparar os `JSONValor` com o campo trocado de volta e as linhas do texto)
    - Chave que falta vai para o fim do objeto; `baixo` ausente ou `null` vira objeto com o campo; nenhuma chave some
    - Inteiro continua inteiro; real continua real; campo novo segue o tipo do schema
    - Texto fora da Forma Canônica sai na Forma Canônica, igual ao `EditorDoPlano.formatar`
    - Índice de seção fora do intervalo e JSON quebrado dão erro, sem mudar o texto
    - _Requirements: 5.5, 5.6, 5.7, 6.1, 6.2, 6.3, 6.4, 6.5_
  - [ ] 4.3 `GradeDePassos`
    - Tipo: `Sources/RemixCore/Editor/GradeDePassos.swift`. Teste: `Tests/RemixCoreTests/EditorGradeTests.swift`
    - Ciclo `.` → `x` → `o` → `.`; `""` vira 16 passos com o clique aplicado; tudo `.` vira `""`
    - 16 → 32 repete o compasso; 32 → 16 fica com A; `""` não muda
    - `celulas` com 16 e 32 colunas, `repete` nas colunas B de uma linha de 16, `desligada` para `""`
    - Todo padrão que sai passa em `padraoValido` (`Validacao.swift:307-314`)
    - _Requirements: 4.2, 4.3, 4.4, 4.5, 4.6, 4.7, 4.8_
  - [ ] 4.4 `HistoricoDoEditor`
    - Tipo: `Sources/RemixCore/Editor/HistoricoDoEditor.swift`. Teste: `Tests/RemixCoreTests/EditorHistoricoTests.swift`
    - Registrar, desfazer e refazer; registrar limpa o refazer; texto mudado por fora esvazia a pilha e devolve `nil`; limite de 200 passos
    - _Requirements: 9.2, 9.3, 9.4, 9.6, 9.7_
  - [ ] 4.5 Tela da grade e desfazer
    - `Sources/RemixStudio/Editor/GradeDePassosView.swift`: as quatro linhas, botão 16/32, colunas A e B, linha desligada, aviso de `virada`, nota de que o clique só edita
    - Ligação com o `UndoManager` da janela, com o nome no menu Editar; abrir outro projeto esvazia a pilha
    - Em projeto protegido, a grade fica desligada com o motivo
    - Conferência à mão:
      - Clicar cicla o passo e muda só a linha do campo no JSON (avançado); a linha toda em `.` vira `""` e aparece desligada
      - ⌘Z e ⇧⌘Z desfazem e refazem com o nome certo no menu Editar
      - Digitar no JSON, clicar num passo, desfazer duas vezes: o texto não se corrompe e nada que foi digitado se perde sem aviso (risco I7 do design; se falhar, `question` ao condutor)
      - O clique não cria job nem pasta em `renders/`
    - _Requirements: 4.1, 4.9, 4.10, 6.7, 9.1, 9.5, 11.1, 11.2, 15.1_

- [ ] 5. Inspector
  - [ ] 5.1 `CamposDoInspector`
    - Tipo: `Sources/RemixCore/Editor/CamposDoInspector.swift`. Teste: `Tests/RemixCoreTests/EditorInspectorTests.swift`
    - `LimitesDoInspector` lê os números de `LimitesDoPlano` (o teste confere contra as constantes, sem repetir números): `bpm` 0,8 a 1,25 vezes a análise e a faixa confortável; sem análise, `nil`
    - `temDrums` e `temHarmonia` pelos stems, como `Validacao.swift:141-147`
    - `alternarEfeito`: liga no fim, desliga tirando, a ordem dos outros fica, efeito fora da lista é recusado
    - Motivos de só leitura para `nome`, `compassos`, `baixo.graus`, `chops`, `sintes`, `tom` e `justificativa`
    - _Requirements: 5.2, 5.4, 5.8, 5.10, 5.11_
  - [ ] 5.2 Tela do inspector
    - `Sources/RemixStudio/Editor/InspectorDoEditorView.swift`: as abas Seção e Plano com os controles da tabela do design; sliders gravam ao soltar; campos de texto ao Return ou ao perder o foco; erros e avisos de `validarPlano` embaixo
    - Cada edição passa por `EdicaoDoPlano` e pela `HistoricoDoEditor`
    - Conferência à mão:
      - Cada campo editável muda só a sua linha no JSON (avançado); `loop_compassos` só com `vocal` loop; `bateria_original` desligado sem `drums`
      - Um `bpm` fora da faixa mostra o erro e desliga "Ouvir seção"; um `swing` arrastado vira um passo só no desfazer
      - Os campos só de leitura mostram o motivo
    - _Requirements: 5.1, 5.3, 5.9, 5.12, 5.13, 11.5_

- [ ] 6. Ouvir seção
  - [ ] 6.1 `ControleDoPreview`, `MapaDoPreview` e as opções do job do editor
    - Tipos: `Sources/RemixCore/Editor/ControleDoPreview.swift`, `MapaDoPreview.swift` e `OpcoesDoEditor.swift`. Teste: `Tests/RemixCoreTests/EditorPreviewTests.swift`
    - O último pedido vence: preview em curso é cancelado uma vez; um pendente só, trocado pelo mais novo; o completo com stems não é cancelado; `terminou` devolve o pendente; um `UUID` que o editor não criou nunca aparece em `.cancelar`
    - `MapaDoPreview`: o tempo do preview vai para dentro do bloco da seção e para no fim dela
    - `OpcoesDoEditor.preview(de:plano:secao:)` e `.completoComStems(de:plano:)`: `exportarStems` ligado, `exportarMIDI` desligado, `planoManual` e `secoes` postos, o resto copiado; `OpcoesDoJob()` continua com os padrões de hoje
    - _Requirements: 7.1, 7.2, 7.3, 7.4, 7.5, 7.11, 8.7_
  - [ ] 6.2 `RegistroDePreviews`
    - Tipo: `Sources/RemixCore/Editor/RegistroDePreviews.swift`. Teste: `Tests/RemixCoreTests/EditorRegistroTests.swift`
    - Ler e gravar `editor/renders-do-editor.json` numa pasta de teste; arquivo ausente ou ilegível dá registro vazio; gravação atômica
    - _Requirements: 12.1_
  - [ ] 6.3 Ponte e tela do preview
    - `EstudioStore+Editor.swift`: `enfileirarDoEditor` (sem `salvarOpcoes`) e `stemsProntosParaPreview`; recusa em projeto protegido
    - Botão "Ouvir seção" com ⌘↩ na barra; espera o job, grava o registro, chama `estudio.recarregar()`, abre o preview no `MotorDeEscuta` e toca do começo da seção na fonte Preview
    - Avisos: cada preview grava uma versão `edicao` e uma pasta em `renders/`; o preview é masterizado sozinho
    - Barra de status: preview pendente, "cancelando…" e Cancelar para o job do editor
    - Conferência à mão:
      - Ouvir seção toca só a seção e a cabeça anda dentro do bloco dela; a timeline continua no Render de Referência
      - Três cliques rápidos em seções diferentes: o primeiro é cancelado, o segundo nunca roda, o terceiro toca
      - Com "Gerar remix completo" rodando, o preview espera e o job do estúdio não é cancelado
      - O texto do plano não muda quando o preview termina; o histórico ganha uma versão por preview
      - As opções salvas da Saída continuam iguais (MIDI ligado, stems desligado)
    - _Requirements: 7.6, 7.7, 7.8, 7.9, 7.10, 7.12, 7.13, 10.1, 12.1, 15.1_

- [ ] 7. Mixer de escuta
  - [ ] 7.1 Os stems do job
    - Teste: `Tests/RemixCoreTests/EditorStemsDoJobTests.swift`, na música de teste pelo `Pipeline`
    - Um job com stems grava `stems/<bus>.wav` para cada bus de `nomesDosBuses` (o campo `buses` do `render.json`), em 24 bits (`AVAudioFile.fileFormat`), com o mesmo número de quadros do `remix.wav`
    - Se o tamanho não bater, a subtask reporta `question` com a medida, sem mudar o pipeline
    - _Requirements: 8.1_
  - [ ] 7.2 `EstadoDoMixer`
    - Tipo: `Sources/RemixCore/Editor/EstadoDoMixer.swift`. Teste: `Tests/RemixCoreTests/EditorMixerTests.swift`
    - Sem solo, tocam os sem mudo; com solo, só os em solo e sem mudo; Master zera os buses e liga o master; dB para linear; -60 dB é silêncio
    - _Requirements: 8.3, 8.8, 8.9_
  - [ ] 7.3 `MotorDeEscuta` com os buses
    - Teste: `EditorMotorDeEscutaTests.swift`, offline, com três WAV sintéticos
    - Solo e mudo mudam a saída como o `EstadoDoMixer` diz; dois buses em 0 dBFS somados ficam abaixo de 1,0 depois do limiter; trocar para Master no quadro N dá o `remix.wav` a partir do quadro N
    - _Requirements: 8.2, 8.3, 8.4_
  - [ ] 7.4 Tela do mixer
    - `Sources/RemixStudio/Editor/MixerDeEscutaView.swift`: uma tira por `stems/<bus>.wav` do render que toca, M e S também nas faixas da timeline, botão Master, o texto "Escuta dos buses, antes do master" com o que falta, aviso de filtro pela seção da cabeça, e "Renderizar com stems" sem stems
    - Conferência à mão:
      - Solo da bateria toca só a bateria; Master troca para o remix no mesmo ponto, sem pulo
      - Numa seção com `filtro_fechando`, o aviso aparece e some com o Master
      - "Renderizar com stems" liga o mixer quando termina; a Saída continua com stems desligado
      - Volume alto nos buses não estoura
    - _Requirements: 8.1, 8.5, 8.6, 8.7, 11.5_

- [ ] 8. Atalhos e acessibilidade
  - [ ] 8.1 `AtalhosDoEditor`
    - Tipo: `Sources/RemixCore/Editor/AtalhosDoEditor.swift`. Teste: `Tests/RemixCoreTests/EditorAtalhosTests.swift`
    - A tabela do design: espaço, setas, M e S fora de campo de texto; espaço não age com botão em foco; nada age em campo de texto
    - _Requirements: 10.1, 10.2, 10.3_
  - [ ] 8.2 Teclas e acessibilidade nas telas
    - `.onKeyPress` na raiz da área de trabalho; rótulos e valores de acessibilidade em passos, blocos, faixas, tiras e transporte; formas de `x` e `o`
    - Conferência à mão:
      - Espaço toca e pausa com o foco na timeline e na grade; digita espaço no pedido da Direção e no JSON
      - ⌘O, ⌘R, ⇧⌘R, ⌘. e ⇧⌘B continuam; a janela do A/B continua com as letras dela
      - Com o VoiceOver: escolher a seção, ouvir o rótulo e o valor de um passo, mudar o passo, ligar o solo de um bus, sem mouse
      - Contraste no claro e no escuro (Accessibility Inspector)
    - _Requirements: 10.4, 10.5, 11.1, 11.2, 11.3, 11.4, 11.5, 11.6, 11.7_

- [ ] 9. Limpeza de previews
  - [ ] 9.1 `LimpezaDePreviews`
    - Tipo: `Sources/RemixCore/Editor/LimpezaDePreviews.swift`. Teste: `Tests/RemixCoreTests/EditorLimpezaTests.swift`
    - Só saem previews do registro; o Render de Referência, os renders em uso e os que o editor não criou ficam; render completo nunca sai
    - _Requirements: 12.3, 12.4_
  - [ ] 9.2 Tela da limpeza
    - Item "Limpar previews deste projeto…" (no menu Editor do `RemixStudioApp.swift`) com o diálogo de contagem e tamanho; `trashItem` das pastas, `repositorio.atualizar` para tirar as entradas, `estudio.recarregar()`; desligado em projeto protegido
    - Conferência à mão:
      - Depois de três previews, a limpeza mostra 3 e o tamanho; depois dela, as pastas estão no Lixo, `projeto.json` não lista os três e o histórico de versões continua igual
      - O Render de Referência e o render da aba Player continuam
    - _Requirements: 12.2, 12.5, 15.1, 15.2_

- [ ] 10. Tema
  - [ ] 10.1 As duas opções
    - Diff em `Theme/Tema.swift`: a opção (`editor.tema` no `UserDefaults`) e a paleta do escuro fixo; diff em `RemixStudioApp.swift`: `preferredColorScheme` e o item Visualização ▸ Tema
    - Sem lógica pura nova, então sem teste de unidade: a opção é um `enum` de dois casos e uma leitura do `UserDefaults`
    - Conferir se `toolbarBackground` vale na janela do macOS 27; sem ele, a barra do escuro fixo fica com o vidro escuro do sistema
    - Conferência à mão: as duas opções, o app abre com a escolhida pelo usuário na task 3, a troca vale na hora, contraste legível
    - _Requirements: 14.2, 14.3, 14.4_

- [ ] 11. Fecho da linha
  - [ ] 11.1 Inventário no app
    - Conferir no app cada linha da tabela "onde fica hoje → onde fica no editor" do design e anotar o resultado
    - _Requirements: 13.1, 13.2, 13.3_
  - [ ] 11.2 Suíte inteira e relatório
    - Rebase no `main`, depois a suíte inteira uma vez, com a trava; o relatório em `.kiro/specs/editor-de-remix/relatorios/editor-nivel-a.md` com as subtasks, os commits, os comandos, os resultados, as medidas da 4.1, o inventário conferido, o que não rodou e os riscos
    - Avisar no relatório os documentos da outra linha que ficam desatualizados, para o integrador: `Tests/RASTREIO-PYTEST.md:33` (cita o `dropDestination` da `JanelaPrincipalView`), `.kiro/reports/fase5-fecho-e-q1-motor.md:53` e o Componente 7 de `.kiro/specs/app-nativo-macos/design.md`
    - _Requirements: 13.3, 15.3, 15.4, 16.1, 16.2, 16.3_
  - [ ] 11.3 **Parada para o usuário:** aprovação e integração
    - O agente reporta `done` com o relatório e os commits. O condutor e o usuário decidem a integração no `main`; a conferência da 27.3 da outra spec acontece na UI que fica
    - _Requirements: 13.3_

## Ordem e dependências

```text
1 → 2 → 3 (parada) → 4 → 5 → 6 → 7 → 8 → 9 → 10 → 11
```

- A 4.1 mede o preview antes de qualquer tela de preview. A 6 só começa se a medida não pediu decisão, ou depois da decisão.
- A 7.1 é o primeiro passo do mixer.
- A 10 pode vir antes da 4 se o usuário pedir na parada da task 3.
