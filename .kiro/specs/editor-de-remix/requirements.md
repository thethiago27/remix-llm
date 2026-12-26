# Requirements Document

## Introduction

> **Situação em 2026-12-26.** O editor completo (Requisitos 18 a 23, no fim) substitui parte do nível A. Onde os dois divergem, valem os novos:
> o editor é um modo da janela principal, e não uma janela nem uma área com painel de baixo; não há grade de passos nem tema "Escuro fixo"; as
> seções se movem e se redimensionam; os volumes do mixer vão para o plano; e a prévia não cria versão nem pasta de render. O que segue valendo
> do nível A: o texto do plano como fonte, desfazer, rascunho, "Salvar versão", só leitura com job e a proteção das sessões A/B.

Esta feature dá ao Remix Studio um editor de remix de nível A. O projeto aberto vira uma área de trabalho no estilo da Adobe (Audition, Premiere): transporte na barra de cima, a timeline do arranjo no centro, um painel de baixo com abas, um inspector à direita e uma barra de status com o job. Dentro dela o usuário edita a bateria de cada seção numa grade de passos, edita os campos do formato do plano num inspector, salva a versão, ouve só a seção que mudou e escuta os buses do render num mixer. Desfazer, atalhos, acessibilidade, limpeza dos previews e tema completam o nível A.

O motor C++ (`Sources/RemixMotor/`) e o formato do plano (`schema_plano.json`) não mudam. O editor lê e escreve o texto do plano que o app já tem, salva versões pelo repositório de hoje e usa o job `renderizar` que já existe. Nenhuma capacidade de hoje sai do app, e nenhuma edição some sem aviso.

Fontes desta spec:

1. As 12 decisões do condutor de 2026-12-01 (seed do item `it_f9d00257`), citadas como E1 a E12. Elas mandam quando divergem das revisões.
2. A revisão do plano R0 (`/Users/thiagosouza/remix-llm-gemini/.kiro/reports/editor-r0-revisao-do-plano.md`), citada pelos códigos dela (B1 a B3, I1 a I9, M1 a M9).
3. A revisão da spec R1 (`/Users/thiagosouza/remix-llm-gemini/.kiro/reports/editor-r1-revisao-da-spec.md`), citada como R1-B1 a R1-M18, e a conferência R2 (`/Users/thiagosouza/remix-llm-gemini/.kiro/reports/editor-r2-conferencia-da-spec.md`), citada como R2-B1 a R2-M6, com as decisões do condutor sobre elas (2026-12-01, 15:47 e 16:25). O `design.md` abre com as tabelas "Respostas à R1" e "Respostas à R2".
4. O inventário de capacidades da spec `app-nativo-macos` (`.kiro/specs/app-nativo-macos/design.md:1320-1364`).
5. O código do `main` em `253f543` (2026-12-01; rebase da task 1 às 19:27, com as citações de linha refeitas), conferido no worktree `ui/editor-nivel-a`.

Convenções deste documento:

- Prosa em pt-BR; identificadores, chaves JSON, nomes de arquivos e as palavras-chave EARS (WHEN, WHILE, IF/THEN, WHERE, THE, SHALL) ficam como estão, como na spec `app-nativo-macos`.
- Cada requisito traz uma linha `_Deriva de:_` com as decisões, os itens das revisões e as provas no código.
- Caminhos que começam por `Sources/`, `Tests/` ou `Package.swift` são relativos a `macos/RemixStudio/`. Caminhos que começam por `.kiro/` são relativos à raiz do repositório. Tasks da outra spec são citadas pelo número, porque as linhas dela mudam.
- Um critério retirado fica com o número e o motivo, para as citações não mudarem.
- O nível A não move nem redimensiona seções. O que fica fora dele está em "Fora do nível A", no fim.

## Glossary

- **App**: o executável SwiftUI `RemixStudio`.
- **Estúdio**: o `EstudioStore` (`Sources/RemixStudio/State/EstudioStore.swift`), o estado de hoje entre as views e o pipeline.
- **Editor**: o conjunto novo de views em `Sources/RemixStudio/Editor/` e de tipos puros em `Sources/RemixCore/Editor/`.
- **Área de Trabalho**: o layout novo do projeto aberto, no lugar do `ProjetoView` de duas colunas (`Views/Shell/JanelaPrincipalView.swift:103-138`).
- **Painéis de Hoje**: `FonteView`, `DirecaoView`, `PlanejadorView`, `SaidaView`, `AnaliseView`, `CriticaView`, `DiagnosticoView`, `PlanoView`, `PlayerView` e `ProgressoView`, usados sem edição.
- **Texto do Plano**: `EstudioStore.textoDoPlano` (`EstudioStore.swift:37`), o mesmo texto que o `PlanoView` mostra no `TextEditor` (`Views/Plano/PlanoView.swift:16`).
- **Forma Canônica**: a saída de `EscritorJSON.escrever(_, indentacao: 2)` (`Sources/RemixCore/Utils/EscritorJSON.swift:1-6`), que é o `json.dumps(valor, ensure_ascii=False, indent=2)` do Python, com a ordem das chaves.
- **Versão Atual**: a versão do plano que o projeto marca como atual (`projeto.versaoAtual`), lida pelo repositório.
- **Edições Não Salvas**: o estado em que a Forma Canônica do Texto do Plano difere da Forma Canônica da Versão Atual.
- **Cópia das Edições** (o rascunho): o Texto do Plano com Edições Não Salvas, gravado em `editor/rascunho.json` na pasta do projeto a cada mudança, para sobreviver a um job, a "Usar esta", a "Importar", à troca de projeto e ao fim do app.
- **Timeline do Arranjo**: a régua, os blocos das seções e as faixas por bus, no centro da Área de Trabalho.
- **Bloco de Seção**: o retângulo de uma seção do plano na timeline.
- **Faixa de Bus**: uma linha da timeline para um dos buses do render: `bateria`, `baixo`, `harmonia`, `chops`, `sintes`, `vocal` e `fx` (`Sources/RemixCore/State/Pipeline.swift:50`).
- **Render de Referência**: o último render do projeto com `secoes` vazio cujo `remix.wav` existe no disco (`RenderDoProjeto`, `Sources/RemixCore/Models/Projeto.swift:217-229`).
- **Preview**: um render do Editor com `secoes` igual ao índice de uma seção (a partir de 1).
- **Job do Editor**: um job da `FilaDeJobs` que o Editor criou: um Preview ou um render completo com stems.
- **Grade de Passos**: a grade de kick, clap, hat e perc da seção escolhida.
- **Inspector**: o painel da direita, com as abas Seção, Plano e Projeto.
- **Mixer de Escuta**: o mixer dos buses antes do master, ao vivo, só para ouvir.
- **Master**: o `remix.wav` do mesmo render, tocado no mesmo ponto que os buses.
- **Pilha do Editor**: a pilha pura de desfazer e refazer do Editor, ligada ao `UndoManager` da janela.
- **Armazém A/B**: as sessões A/B (`Sources/RemixCore/Qualidade/AB/ArmazemAB.swift`).

## Requirements

### Requirement 1: Área de trabalho

**User Story:** Como usuário, quero o projeto aberto numa área de trabalho como a do Audition, com o arranjo no meio e os painéis encaixados em volta, para editar e ouvir sem rolar duas colunas.

_Deriva de: E1, E11; I4, I9; R1-M4, R1-M12, R1-B1; `Views/Shell/JanelaPrincipalView.swift:12-48, 103-138`; `Views/Shell/Comandos.swift:7-30`._

#### Acceptance Criteria

1. THE App SHALL mostrar o projeto aberto na Área de Trabalho: transporte na barra de ferramentas, Timeline do Arranjo no centro, painel de baixo com abas, Inspector à direita e barra de status embaixo.
2. THE App SHALL manter a barra lateral de projetos de hoje (lista, "Novo projeto", "Música de teste" e o menu de contexto com renomear, revelar e apagar) e a barra de ferramentas de hoje (`BarraDeFerramentas`).
3. THE painel de baixo SHALL ter as abas Grade, Mixer, JSON (avançado) e Log, e depois as abas Player, Análise, Crítica e Diagnóstico.
4. THE Inspector SHALL ter as abas Seção, Plano e Projeto.
5. THE Área de Trabalho SHALL usar os Painéis de Hoje sem editar o código deles: `FonteView`, `DirecaoView`, `PlanejadorView` e `SaidaView` na aba Projeto; `PlanoView` na aba JSON (avançado); `PlayerView`, `AnaliseView`, `CriticaView` e `DiagnosticoView` nas abas de mesmo nome; `ProgressoView` no topo da aba Log.
6. THE Inspector e o painel de baixo SHALL poder ser escondidos e mostrados; THE App SHALL guardar na cena só qual painel está aberto, e não o tamanho das divisórias.
7. WHEN o usuário arrasta um arquivo para a janela, THE App SHALL abrir a música como hoje (`JanelaPrincipalView.swift:132-136`).
8. WHILE nenhum projeto está aberto, THE App SHALL mostrar a tela vazia de hoje, com "Novo projeto" e "Música de teste".
9. THE barra de status SHALL mostrar o job que roda na `FilaDeJobs` (`FilaDeJobs.atual`, `Sources/RemixCore/State/FilaDeJobs.swift:157`), de qualquer origem, com etapa e porcentagem, o Preview pendente quando houver, "edições não salvas" quando houver, o Render de Referência e o resultado da validação do Texto do Plano.
10. THE botão Cancelar da barra de status SHALL aparecer só para o job do Estúdio (`EstudioStore.cancelar`) ou para um Job do Editor.
11. THE abas Player, Crítica e Diagnóstico SHALL dizer de que render são (o `job` e se é completo ou preview), e a timeline SHALL dizer qual é o Render de Referência, porque podem ser renders diferentes.

### Requirement 2: Timeline do arranjo

**User Story:** Como usuário, quero ver o arranjo como blocos ao longo dos compassos, com régua, cabeça de leitura, seleção e zoom, para achar e escolher a seção que vou editar.

_Deriva de: E2; I6, M6, M8; R1-M3; `Views/Plano/PlanoView.swift:106-133`; `EstudioStore.swift:412-415`; `Sources/RemixMotor/render/mix.cpp:236-243`._

#### Acceptance Criteria

1. THE Timeline do Arranjo SHALL desenhar cada seção do Texto do Plano como um Bloco de Seção, na ordem do plano, com largura proporcional a `compassos` e com o `nome`, os compassos e a `fonte`.
2. THE Timeline do Arranjo SHALL ter uma régua com os compassos numerados a partir de 1, com rótulos de 1 em 1, 2 em 2, 4 em 4, 8 em 8 ou 16 em 16, o menor passo que deixa pelo menos 30 pontos entre rótulos.
3. THE Timeline do Arranjo SHALL mostrar a cabeça de leitura na posição do transporte.
4. WHEN o usuário clica na régua, THE Editor SHALL levar a cabeça de leitura àquele ponto do arranjo.
5. WHEN o usuário clica num Bloco de Seção, THE Editor SHALL escolher a seção, e a Grade de Passos e a aba Seção do Inspector SHALL mostrar essa seção.
6. THE Timeline do Arranjo SHALL ter zoom de 4 a 80 pontos por compasso, com aproximar, afastar, ajustar à largura e o gesto de pinça.
7. THE Timeline do Arranjo SHALL NOT arrastar, redimensionar, criar nem apagar seção.
8. WHERE uma seção tem `filtro_abrindo` ou `filtro_fechando`, THE Bloco de Seção SHALL mostrar um aviso de que a escuta dos buses não tem essa varredura.
9. IF o Texto do Plano não abre como JSON ou não lê como plano, THEN THE Timeline do Arranjo SHALL mostrar a mensagem do erro, com linha e coluna quando houver, no lugar dos blocos.
10. THE Editor SHALL ler o Texto do Plano uma vez a cada mudança do texto, e não a cada redesenho.
11. THE cabeça de leitura SHALL converter segundos em compassos com o BPM do `plano.json` e os marcos do `render.json` do render que toca, e não com o `bpm` do Texto do Plano, que pode estar editado.

### Requirement 3: Faixas por bus

**User Story:** Como usuário, quero uma faixa por bus que soa no render, para ver em que seções cada parte toca.

_Deriva de: E2; M5; R1-M1, R1-M2; `Sources/RemixMotor/metricas/v2/render.cpp:634-638`; `Sources/RemixMotor/render/renderizador.cpp:519-575`; `Sources/RemixMotor/render/programacao_render.cpp:55-73`; `Sources/RemixMotor/render/mix.cpp:236-262`; `Pipeline.swift:414-422`._

#### Acceptance Criteria

1. THE Editor SHALL usar como Render de Referência o último render do projeto com `secoes` vazio cujo `remix.wav` existe no disco. Ao contrário do preparo do A/B (`Pipeline.swift:414-422`), que só usa o render sem flags, o perfil (`v2` ou `python`) e as flags não importam.
2. WHERE o Render de Referência tem `metricas-v2.json`, THE Timeline do Arranjo SHALL mostrar uma Faixa de Bus para cada bus que aparece em `lufs_por_bus`, na ordem `bateria`, `baixo`, `harmonia`, `chops`, `sintes`, `vocal`, `fx`.
3. THE Faixa de Bus SHALL mostrar o LUFS do bus em cada seção e SHALL mostrar como silêncio o `null` e todo valor abaixo de -45 LUFS (quase silêncio, R1-M2).
4. IF o projeto não tem Render de Referência, ou ele não tem `metricas-v2.json`, ou as seções do `metricas-v2.json` (nome e compassos, na ordem) não batem com as do Texto do Plano, THEN THE Timeline do Arranjo SHALL estimar as faixas pelo plano, com traço e legenda diferentes das faixas medidas.
5. THE estimativa pelo plano SHALL seguir o motor: `bateria` quando kick, clap, hat ou perc têm `x` ou `o`, ou com `bateria_original`, `virada` ou `rolo_de_caixa`; `baixo` quando `baixo.padrao` tem batida; `harmonia` com `harmonia_original`; `chops` quando `chops.padrao` tem batida; `sintes` quando uma camada tem batida; `vocal` quando `vocal` não é `nenhum`; `fx` com `riser`, `sirene` ou `impacto`.
6. WHILE o Texto do Plano difere do plano do Render de Referência, THE Timeline do Arranjo SHALL avisar que as faixas mostram o render, e não a edição.
7. THE Editor SHALL mostrar kick, clap, hat e perc numa faixa só, a `bateria`, porque o motor soma os quatro nesse bus (`programacao_render.cpp:55-58`).

### Requirement 4: Grade de passos

**User Story:** Como usuário, quero clicar nos passos de kick, clap, hat e perc da seção, para mudar a batida sem escrever JSON.

_Deriva de: E3; I1, M7; R1-M15; `Sources/RemixCore/Recursos/Prompts/schema_plano.json:138-156`; `Sources/RemixCore/Planejamento/Validacao.swift:251, 325-332`; `Sources/RemixMotor/render/grade.cpp:19-25`; `Sources/RemixMotor/render/renderizador.cpp:221`; `RemixStudioApp.swift:32`._

#### Acceptance Criteria

1. THE Grade de Passos SHALL mostrar as linhas `kick`, `clap`, `hat` e `perc` da seção escolhida, com um controle por passo, e SHALL dizer que as quatro tocam no bus `bateria`.
2. WHEN o usuário clica num passo, THE Editor SHALL trocar o símbolo na ordem `.` → `x` → `o` → `.`.
3. WHILE uma linha vale `""`, THE Grade de Passos SHALL mostrá-la desligada.
4. WHEN o usuário clica num passo de uma linha desligada, THE Editor SHALL criar 16 passos `.` e aplicar o clique a esse passo, numa edição só.
5. WHEN o usuário aperta 16/32 numa linha de 16 passos, THE Editor SHALL dobrar o padrão (o compasso A vira A A, que soa igual); WHEN a linha tem 32 passos, THE Editor SHALL deixar só o compasso A.
6. WHILE a linha está desligada, THE botão 16/32 SHALL ficar desligado.
7. IF uma edição deixa a linha toda em `.`, THEN THE Editor SHALL gravar `""`.
8. WHERE alguma linha da seção tem 32 passos, THE Grade de Passos SHALL mostrar as colunas A (compassos ímpares) e B (compassos pares); numa linha de 16 passos, as colunas B SHALL mostrar que repetem A e SHALL NOT aceitar clique.
9. WHEN o usuário clica num passo, THE Editor SHALL só editar o Texto do Plano, sem job e sem gravar em disco.
10. WHERE a seção tem `virada`, THE Grade de Passos SHALL avisar que no último compasso o motor troca o clap por um rufo (`programacao_render.cpp:59-66`).
11. WHEN a grade não cabe na largura do painel (a janela mínima tem 980 pontos, e 32 passos pedem cerca de 960), THE Grade de Passos SHALL rolar na horizontal, com os nomes das linhas fixos.

### Requirement 5: Inspector

**User Story:** Como usuário, quero editar num painel os campos do formato do plano, na seção e no plano inteiro, dentro dos limites da validação, para ajustar o arranjo sem errar o JSON.

_Deriva de: E4; I2; R1-M9, R1-M16; `Validacao.swift:18-33, 65-122, 124-257`; `schema_plano.json`; `Sources/RemixCore/Models/JSONValor.swift:21-35`._

#### Acceptance Criteria

1. THE aba Seção SHALL editar `fonte`, `vocal`, `loop_compassos`, `bateria_original`, `harmonia_original`, `baixo.padrao`, `baixo.timbre`, `baixo.seguir_original`, `baixo.volume` e `fx` da seção escolhida.
2. THE aba Seção SHALL mostrar só para leitura `nome`, `compassos`, `baixo.graus`, `chops` e `sintes`, com o motivo: são listas ou objetos aninhados, editáveis no JSON (avançado), porque o nível A não cria nem apaga itens de lista e o validador cruza campos (`papel`, `graus`, `seguir_original`) que um formulário simples não protege.
3. THE aba Plano SHALL editar `bpm`, `kit`, `transpor_semitons` e `swing`, e SHALL mostrar `tom` e `justificativa` só para leitura.
4. THE Inspector SHALL limitar cada controle aos limites de `validarPlano`, lidos de `LimitesDoPlano`: `bpm` entre 0,8 e 1,25 vezes o BPM da análise, com aviso fora de 0,9 a 1,12; `transpor_semitons` inteiro de -3 a 3; `swing` de 0 a 0,4; `baixo.volume` de 0,2 a 1,5; `loop_compassos` 1, 2 ou 4; padrões com 16 ou 32 caracteres de `x`, `o` e `.`, ou `""`; `vocal`, `kit`, `baixo.timbre` e `fx` só com os valores das listas.
5. THE Inspector SHALL editar só campos do formato do plano (`schema_plano.json`): ele pode criar na seção um campo que o formato tem e a seção não tem (por exemplo `loop_compassos` ou `baixo`), e SHALL NOT criar campo fora do formato nem apagar chave.
6. WHEN o campo editado não existe no objeto, THE Editor SHALL acrescentá-lo no fim do objeto; WHEN existe, THE Editor SHALL trocar o valor no lugar.
7. THE Editor SHALL manter o tipo JSON do valor que existia (inteiro continua inteiro quando o valor novo é inteiro); para um campo que falta, SHALL usar o tipo do schema (`transpor_semitons` e `loop_compassos` inteiros; `swing` e `baixo.volume` reais).
8. WHEN o usuário liga um efeito, THE Editor SHALL pô-lo no fim de `fx`; WHEN desliga, SHALL tirá-lo; a ordem dos outros SHALL ficar.
9. WHILE `vocal` não é `loop`, THE controle `loop_compassos` SHALL ficar desligado e mostrar o valor guardado, se houver.
10. IF o projeto não tem `drums` entre os stems, THEN THE controle `bateria_original` SHALL ficar desligado com o motivo; IF não tem `harmonia`, `other` nem `instrumental`, THEN o mesmo vale para `harmonia_original` (`Validacao.swift:153-159`).
11. WHILE o projeto não tem análise, THE controles que dependem dela (`fonte` e os limites de `bpm`) SHALL ficar só para leitura, com "Analise a música (Só analisar)".
12. THE sliders SHALL gravar ao soltar, e os campos de texto ao apertar Return ou ao perder o foco, uma edição por gesto.
13. WHEN o Texto do Plano muda, THE Inspector SHALL mostrar os erros e os avisos de `validarPlano` para a análise e os stems do projeto.
14. FOR ALL campo numérico do Inspector, o valor na borda que o controle aceita SHALL passar em `validarPlano`, e o valor logo fora SHALL reprovar.

### Requirement 6: Edição que preserva o JSON

**User Story:** Como usuário, quero que editar um passo ou um campo mude só aquele valor no plano, para não perder campos que o app ainda não conhece.

_Deriva de: E5; I2; R1-B1; `Sources/RemixCore/Models/Plano.swift:106-114, 262-298`; `JSONValor.swift:1-35`; `EscritorJSON.swift`; `Sources/RemixCore/State/Estudio.swift:50-61`._

#### Acceptance Criteria

1. THE Editor SHALL fazer cada edição da Grade de Passos e do Inspector assim: ler o Texto do Plano com `LeitorJSON.ler`, trocar só o valor do campo no `JSONValor` e escrever o texto com `EscritorJSON.escrever(_, indentacao: 2)`.
2. THE Editor SHALL NOT gravar o plano passando por `Plano(json:)` ou `paraDict()`.
3. FOR ALL Texto do Plano que abre como JSON e toda edição do Editor, a Forma Canônica do texto depois SHALL ser igual à Forma Canônica do texto antes em tudo menos o valor editado, inclusive as chaves que o Editor não edita: `formato` (a validação só aceita o inteiro 2), `grave` (campo do formato 2) e as que o app não conhece (`breque`), a ordem das chaves e a escrita dos números (`1.0` continua `1.0`).
4. IF o Texto do Plano não estava na Forma Canônica, THEN a primeira edição SHALL deixá-lo na Forma Canônica, como o botão Formatar (`Estudio.swift:61`), sem mudar o conteúdo além do campo editado.
5. IF o Texto do Plano não abre como JSON, THEN a Grade de Passos e o Inspector SHALL ficar desligados e mostrar o erro com linha e coluna.
6. IF a seção escolhida deixa de existir depois de uma mudança no JSON (avançado), THEN THE Editor SHALL escolher a última seção que existe.
7. THE edição SHALL ficar na memória, no Texto do Plano, até "Salvar versão" ou um job do Editor; as Edições Não Salvas seguem o Requisito 17.

### Requirement 7: Ouvir seção

**User Story:** Como usuário, quero ouvir só a seção que editei, com um botão e um atalho, para conferir a mudança em segundos sem esperar o remix inteiro.

_Deriva de: E6; B3, I6, P3; R1-I4, R1-M10, R1-M18; R2-M4; `FilaDeJobs.swift:29-61, 160-182`; `Pipeline.swift:127, 149-154, 174-212, 223-231, 241, 330-364`; `EstudioStore.swift:267-320`; `Sources/RemixCore/Persistencia/RepositorioDeProjetos.swift:201-238`; `Sources/RemixMotor/render/master.cpp:62`._

#### Acceptance Criteria

1. WHEN o usuário aperta "Ouvir seção" ou ⌘↩, THE Editor SHALL enfileirar na `FilaDeJobs` um job `renderizar` com `planoManual` igual ao Texto do Plano lido, `secoes` igual ao índice da seção escolhida (a partir de 1), `exportarStems` ligado, `exportarMIDI`, `recalcularAnalise`, `revisar` e `verificar` desligados, e as outras opções do projeto aberto, inclusive as `flags` (`FilaDeJobs.swift:57`), para o Preview soar como o render do projeto (R2-M4).
2. THE Editor SHALL NOT mudar os padrões de `OpcoesDoJob` (`exportarMIDI = true` e `exportarStems = false`, `FilaDeJobs.swift:40-41`) nem as opções salvas no `projeto.json`.
3. WHEN chega um pedido de Preview e já há um Preview do Editor na fila ou rodando, THE Editor SHALL cancelar esse Preview e guardar o pedido novo como pendente; THE Editor SHALL guardar no máximo um pedido pendente, e o mais novo SHALL trocar o anterior.
4. WHEN o job cancelado chega ao fim, THE Editor SHALL enfileirar o pedido pendente.
5. THE Editor SHALL NOT cancelar job que ele não criou; WHILE um job do Estúdio roda, o Preview SHALL esperar na fila.
6. IF o Texto do Plano não passa em `validarPlano`, THEN THE Editor SHALL NOT enfileirar nada e SHALL mostrar os erros.
7. IF os stems da música não estão no projeto nem no cache, THEN THE Editor SHALL NOT enfileirar e SHALL pedir "Só analisar" antes, para nunca começar uma separação a partir de um clique de preview.
8. THE Editor SHALL dizer, na ajuda do botão e no log do job, que cada Preview que passa da validação grava uma versão do plano com origem `edicao`, que vira a Versão Atual, mesmo quando o Preview é cancelado depois, e que cada Preview que termina grava uma pasta `renders/<job>/`, como o "Aplicar e renderizar" de hoje.
9. THE Editor SHALL avisar que o Preview é masterizado sozinho: o alvo de LUFS do master e os ganhos relativos de harmonia, chops e sintes olham só a seção (`master.cpp:62`; `renderizador.cpp:528, 535, 542`), então ela pode soar diferente dentro do remix.
10. WHEN o Preview termina bem, THE Editor SHALL trocar o transporte para a fonte Preview e tocar desde o começo da seção, num player próprio do Editor (um `PlayerDoEstudio` só dele até a task 7, e o Mixer de Escuta depois); a Timeline do Arranjo SHALL continuar mostrando o Render de Referência.
11. WHILE a fonte é Preview, THE cabeça de leitura SHALL andar dentro do Bloco de Seção, posta pelos marcos do `render.json` do Preview e pelo começo da seção no arranjo.
12. THE Job do Editor SHALL NOT passar pelo `concluir` do Estúdio (`EstudioStore.swift:295-320`): ele não troca o Texto do Plano nem o render aberto pelo Estúdio.
13. WHEN um Job do Editor termina, THE Editor SHALL recarregar o projeto (`EstudioStore.recarregar`) para o histórico de versões e a lista de renders ficarem em dia.
14. IF `OpcoesDoJob` ganha um campo novo, THEN um teste SHALL reprovar até o campo ter uma decisão escrita nas opções do Job do Editor (copiar ou trocar), com uma mensagem que diz o que fazer.

### Requirement 8: Mixer de escuta

**User Story:** Como usuário, quero ouvir cada bus sozinho ou sem ele, ao vivo, e trocar para o master no mesmo ponto, para entender o que cada parte faz na seção.

_Deriva de: E7; B1, M4, M9, P1; R1-M13; `Pipeline.swift:241, 341-346`; `renderizador.cpp:557-569`; `master.cpp:35, 43-44, 62-77`; `mix.cpp:236-243, 270-275`; `Sources/RemixCore/Audio/Player.swift:31-75`._

#### Acceptance Criteria

1. THE Mixer de Escuta SHALL ter uma tira por arquivo `stems/<bus>.wav` do render que toca (o de referência ou o Preview), com volume, mudo e solo, que agem ao vivo.
2. THE Mixer de Escuta SHALL tocar com um `AVAudioEngine`, um `AVAudioPlayerNode` por bus e um para o `remix.wav`, todos iniciados com `play(at:)` no mesmo `AVAudioTime`.
3. WHEN o usuário liga Master, THE Mixer de Escuta SHALL tocar o `remix.wav` do mesmo render no mesmo ponto, trocando só os volumes dos nós.
4. THE Mixer de Escuta SHALL ter uma proteção na soma dos buses, porque a soma passa de 0 dBFS (até +8,4 dBFS no render medido pela R0): o limiter do sistema com ataque e soltura fixados no design, e um teste com tolerância; IF o teste não passar, THEN um ganho fixo de folga de -9 dB na soma, em vez do limiter. O nó do Master SHALL NOT passar por essa proteção.
5. THE Mixer de Escuta SHALL se chamar "Escuta dos buses, antes do master" e dizer o que falta nele: o compressor, o limiter do master, o passa-alta de 28 Hz e as varreduras de filtro.
6. WHILE a cabeça de leitura está numa seção com `filtro_abrindo` ou `filtro_fechando` e o Master está desligado, THE Mixer de Escuta SHALL avisar que os buses tocam sem a varredura.
7. IF o render que toca não tem stems, THEN THE Mixer de Escuta SHALL ficar desligado e oferecer "Renderizar com stems", um Job do Editor completo com `exportarStems` ligado e `exportarMIDI`, `recalcularAnalise`, `revisar` e `verificar` desligados.
8. THE Mixer de Escuta SHALL NOT mudar o render, o plano nem a exportação.
9. WHILE algum bus está em solo, THE Mixer de Escuta SHALL tocar só os buses em solo e sem mudo; sem solo, SHALL tocar todos os buses sem mudo.
10. WHEN o transporte começa a tocar, THE Editor SHALL pausar o player do Estúdio (`PlayerDoEstudio.pausar`); WHEN o player do Estúdio passa a tocar, THE Editor SHALL pausar o transporte.

### Requirement 9: Desfazer e refazer

**User Story:** Como usuário, quero desfazer e refazer as edições da grade e do inspector com ⌘Z e ⇧⌘Z, para experimentar sem medo.

_Deriva de: E8; I7; R1-B1; `PlanoView.swift:16`._

#### Acceptance Criteria

1. THE Editor SHALL registrar cada edição da Grade de Passos e do Inspector na Pilha do Editor, um tipo puro do RemixCore, ligada ao `UndoManager` da janela, com o nome da edição no menu Editar ("Desfazer passo 5 do kick").
2. THE Pilha do Editor SHALL guardar o Texto do Plano inteiro antes e depois de cada passo.
3. WHEN o usuário desfaz, THE Editor SHALL pôr de volta o texto de antes, num passo só; refazer SHALL pôr o texto de depois.
4. IF o Texto do Plano atual não é o texto de depois do passo do topo (mudou por digitação no JSON avançado ou por um job), THEN THE Editor SHALL NOT aplicar o passo e SHALL esvaziar a Pilha do Editor, para nunca apagar o que foi digitado; um texto trocado por um job do Estúdio fica salvo na Cópia das Edições (Requisito 17).
5. WHILE o foco está no editor de texto do JSON (avançado), ⌘Z e ⇧⌘Z SHALL usar o desfazer do próprio `TextEditor`; a digitação no JSON não entra na Pilha do Editor.
6. WHEN o usuário abre outro projeto, THE Editor SHALL esvaziar a Pilha do Editor.
7. THE Pilha do Editor SHALL guardar no máximo 200 passos e descartar os mais velhos.

### Requirement 10: Atalhos

**User Story:** Como usuário, quero atalhos de teclado para tocar, andar, ouvir a seção, salvar e mexer nos buses, sem conflito com a digitação.

_Deriva de: E9; M1; R1-B1, R1-M5; `Views/Shell/Comandos.swift:51-63`; `RemixStudioApp.swift:58`; `Views/AB/ABEnsaioView.swift:63, 143`._

#### Acceptance Criteria

1. THE Editor SHALL ter estes atalhos na janela principal: espaço toca e para; Return cicla o passo da grade que tem o foco; ← e → andam um compasso; M e S ligam e desligam mudo e solo do bus escolhido; ⌘↩ é "Ouvir seção"; ⌘S é "Salvar versão"; ⌘Z e ⇧⌘Z desfazem e refazem.
2. WHILE o foco está num campo de texto, THE espaço, o Return, as setas, M e S SHALL ir para o campo.
3. WHILE o foco do teclado está num passo da grade, THE espaço SHALL tocar e parar, e o Return SHALL ciclar o passo; nos outros botões, com o Acesso Total pelo Teclado, o espaço aperta o botão, como no macOS.
4. THE App SHALL manter os atalhos de hoje: ⌘O, ⌘R, ⇧⌘R, ⌘. e ⇧⌘B.
5. THE Editor SHALL NOT pôr atalho de letra sem modificador em menu, para não pegar teclas da janela do A/B.

### Requirement 11: Acessibilidade

**User Story:** Como usuário de VoiceOver ou de teclado, quero usar a grade, a timeline e o mixer sem o mouse e sem depender de cor.

_Deriva de: E9; M2; R1-M5; `PlanoView.swift:106-133`._

#### Acceptance Criteria

1. THE Grade de Passos SHALL ter um elemento por passo com o traço de botão, rótulo ("Kick, passo 5 de 16") e valor ("forte", "fraca", "silêncio" ou "linha desligada"), e a ação de ciclar pelo VoiceOver.
2. THE Grade de Passos SHALL mostrar `x` e `o` com formas diferentes (quadrado cheio e anel), e não só com cor.
3. THE Bloco de Seção SHALL ser um botão com rótulo: número, nome, compassos, primeiro e último compasso, fonte e vocal.
4. THE Faixa de Bus SHALL ter rótulo com o nome do bus e em quantas seções ele soa.
5. THE sliders e os toggles do Mixer de Escuta e do Inspector SHALL ter rótulo ("Volume do bus bateria", "Mudo bateria", "Solo bateria").
6. THE transporte SHALL dar a posição como valor de acessibilidade (compasso, tempo e segundos).
7. THE cores do Editor SHALL ter contraste de pelo menos 4,5:1 no texto e 3:1 nas formas, no claro e no escuro.

### Requirement 12: Limpeza de previews

**User Story:** Como usuário, quero apagar os previews e os stems que o editor criou, para não encher o disco.

_Deriva de: E10; M3, P2; R1-I3, R1-M11; `Pipeline.swift:330-364`._

#### Acceptance Criteria

1. THE Editor SHALL registrar, num arquivo próprio na pasta do projeto, o `job` de cada render que um Job do Editor criou.
2. WHEN o usuário escolhe "Limpar previews deste projeto…" no menu Editor, THE Editor SHALL mostrar quantos previews, quantas pastas `stems/` e quanto disco, pedir confirmação e só então mover para o Lixo do macOS o que foi mostrado, e tirar de `projeto.renders` as entradas e os arquivos que saíram.
3. THE limpeza SHALL tirar só o que o Editor criou no projeto aberto: as pastas `renders/<job>/` dos Previews e a pasta `stems/` dos renders completos antigos do Editor (os de "Renderizar com stems").
4. THE limpeza SHALL NOT tirar o Render de Referência nem a pasta `stems/` dele, o render que toca, o render aberto pelo Estúdio, render que o Editor não criou, versão do plano nem o rascunho `editor/rascunho.json` (Requisito 17.13).
5. THE limpeza SHALL NOT tocar no Armazém A/B.

### Requirement 13: Inventário

**User Story:** Como usuário, quero saber onde cada capacidade de hoje fica no editor, e que nenhuma saia do app.

_Deriva de: E11; I8; `.kiro/specs/app-nativo-macos/design.md:1320-1364`; a task 27.3 da spec `app-nativo-macos`._

#### Acceptance Criteria

1. THE design SHALL trazer a tabela "onde fica hoje → onde fica no editor" com uma linha para cada linha do inventário e das capacidades novas da spec `app-nativo-macos`.
2. THE App SHALL manter cada capacidade do inventário, no lugar que a tabela diz.
3. WHEN o Editor fica pronto, THE agente SHALL conferir a tabela no app e registrar o resultado no relatório final; a conferência do usuário da 27.3 acontece na UI que fica.

### Requirement 14: Tema

**User Story:** Como usuário, quero escolher entre seguir o sistema e um escuro fixo como o da Adobe, vendo o app de verdade, para trabalhar no visual que prefiro.

_Deriva de: E12; I9; R1-I1, R1-I2, R1-I6, R1-M14; `Sources/RemixStudio/Theme/Tema.swift:3`._

#### Acceptance Criteria

1. THE maquete SHALL mostrar as duas opções, "Seguir o sistema" (claro e escuro, com o vidro do macOS 27 na barra) e "Escuro fixo", com uma chave para comparar, uma linha "o tema se escolhe depois, no app" e o aviso de que a barra do escuro fixo pode sair de vidro no app.
2. THE usuário SHALL escolher o tema uma vez só, na parada da task 3, vendo as capturas das duas barras de verdade (seguir o sistema e escuro fixo), e THE App SHALL começar com a opção escolhida.
3. THE App SHALL ter o item Visualização ▸ Tema, com as duas opções, guardado no `UserDefaults`.
4. WHILE a opção é "Seguir o sistema", THE App SHALL usar as cores e materiais do sistema, como hoje; WHILE é "Escuro fixo", THE App SHALL usar o esquema escuro e a paleta do Editor em `Tema.swift`, posto pela Área de Trabalho.

### Requirement 15: Proteção do resto do app

**User Story:** Como usuário, quero que o editor nunca mexa nas sessões A/B, no motor nem no formato do plano.

_Deriva de: decisões gerais do seed; E5, E6, E10; R1-I3, R1-M17; `FilaDeJobsTests.swift:135`; `PersistenciaTests.swift:155`._

#### Acceptance Criteria

1. _(Retirado pela R1-I3: proteger os projetos `18C9FD48` e `FB5638F9` é regra dos agentes, e não do produto. As conferências usam pastas de teste, nas notas do `tasks.md`.)_
2. THE Editor SHALL NOT ler nem escrever no Armazém A/B.
3. THE Editor SHALL NOT mudar `Sources/RemixMotor/`, o schema do plano, o `Package.swift` nem os Painéis de Hoje; o fecho da linha SHALL provar isso com `git diff main` vazio nesses caminhos.
4. THE Editor SHALL deixar os testes que já existem passando sem edição, entre eles os padrões de `OpcoesDoJob` (`FilaDeJobsTests.swift:135`) e do `projeto.json` (`PersistenciaTests.swift:155`).

### Requirement 16: Lógica testável

**User Story:** Como mantenedor, quero que a lógica do editor tenha testes, mesmo o app não tendo alvo de teste.

_Deriva de: I3, P4; `Package.swift:60-69`; `Estudio.swift:3`._

#### Acceptance Criteria

1. THE Editor SHALL pôr toda a lógica que não precisa do SwiftUI em tipos de `Sources/RemixCore/Editor/`, com testes do Swift Testing em `Tests/RemixCoreTests/Editor*Tests.swift`.
2. THE Editor SHALL NOT criar alvo de teste nem mudar o `Package.swift`.
3. THE tasks SHALL trazer, para cada tela, uma lista de conferência à mão.

### Requirement 17: Edições não salvas

**User Story:** Como usuário, quero salvar a versão quando eu quiser e nunca perder uma edição sem aviso, mesmo quando um job, um "Usar esta", um "Importar", a troca de projeto ou o fim do app trocam o plano.

_Deriva de: R1-B1, R2-I4 e R2-M4, com as decisões do condutor; `EstudioStore.swift:72, 105, 242-251, 303, 390-409`; `Pipeline.swift:127, 178, 208-211`; `RepositorioDeProjetos.swift:28-31, 201-238`; `Views/Shell/Comandos.swift:12-18, 61`._

#### Acceptance Criteria

1. WHILE há Edições Não Salvas, THE barra de status SHALL mostrar "edições não salvas".
2. WHEN o usuário escolhe "Salvar versão" (⌘S, no menu Editor e na barra de status), THE Editor SHALL validar o Texto do Plano com `EditorDoPlano.verificar` e, aprovado, gravar uma versão `.edicao` pela chamada longa de `salvarVersaoDoPlano`, com as flags efetivas das opções do projeto, como o pipeline faz (`Pipeline.swift:127, 208-211`), e não pela curta, que grava sem flags (`RepositorioDeProjetos.swift:28-31`); a versão salva SHALL virar a Versão Atual.
3. IF o Texto do Plano não passa na validação, THEN "Salvar versão" SHALL NOT gravar nada e SHALL mostrar os erros.
4. THE Editor SHALL NOT salvar sozinho a cada edição; "Ouvir seção" continua gravando a versão dele, como diz o Requisito 7.8.
5. WHILE um job do Estúdio está na fila ou roda (`EstudioStore.ocupado`), THE Grade de Passos e o Inspector SHALL ficar só para leitura, com o motivo na tela ("o estúdio está rodando um job").
6. WHILE há Edições Não Salvas, THE Editor SHALL gravar a Cópia das Edições em `editor/rascunho.json`, dentro da pasta do projeto, a cada mudança do Texto do Plano, venha ela da grade, do inspector ou da digitação no JSON (avançado).
7. WHEN o Texto do Plano é trocado por fora do Editor (o fim de um job do Estúdio, "Usar esta", "Importar plano JSON…") e o rascunho difere do texto novo, THE Editor SHALL oferecer "Restaurar edições" e "Descartar" na barra de status e no menu Editor.
8. WHEN o usuário escolhe "Restaurar edições", THE Editor SHALL pôr de volta o texto do rascunho como um passo da Pilha do Editor; "Descartar" SHALL apagar o rascunho.
9. WHEN o usuário aperta "Renderizar" (⇧⌘R) com Edições Não Salvas, THE render SHALL usar a Versão Atual, como hoje (`Pipeline.swift:178`), e as edições SHALL ficar no rascunho, para nada se perder.
10. THE mecanismo SHALL usar só arquivos dos donos desta linha; IF ele precisar de outro arquivo (por exemplo `Comandos.swift` ou `EstudioStore.swift`), THEN a spec diz a linha e o motivo, e a task para com `question`.
11. WHEN "Salvar versão" grava, THE Editor SHALL apagar o rascunho; WHEN o próprio Editor deixa o texto igual à Versão Atual (desfazer tudo, um Preview que gravou a versão), THE Editor SHALL apagar o rascunho também.
12. WHEN o projeto abre (também depois de trocar de projeto ou de reabrir o app) e o rascunho existe e difere do Texto do Plano, THE Editor SHALL oferecer "Restaurar edições"; IF o rascunho é igual ao texto, THEN o Editor SHALL apagá-lo sem perguntar.
13. THE limpeza de previews SHALL NOT apagar o rascunho.

### Requirement 18: Loops com entrada e saída

**User Story:** Como usuário, quero dizer em que compassos da seção cada loop toca, para montar o arranjo em camadas.

#### Acceptance Criteria

1. THE Plano SHALL aceitar em `secoes[].loops[]` os campos opcionais `entra` e `sai`, compassos da seção a partir de 1, inclusivos; sem eles, o loop toca a seção inteira.
2. THE Validador do Plano SHALL aceitar até 6 loops por seção e o mesmo loop mais de uma vez, se os intervalos não se cruzam.
3. THE Motor SHALL tocar o loop só no intervalo pedido, e SHALL gerar os mesmos bits de antes para um plano sem `entra` e `sai`.
4. IF mais de 3 loops soam no mesmo compasso, THEN o lint SHALL avisar com `L-LOOP-CAMADAS`.

### Requirement 19: Modo Editor e operações

**User Story:** Como usuário, quero editar o remix na mesma janela em que o ouço.

#### Acceptance Criteria

1. THE App SHALL ter o seletor "Remix | Editor" na barra do remix e ⌥⌘E para alternar; o modo Remix SHALL ficar como era.
2. THE Editor SHALL mudar o plano só por `OperacaoDoPlano`, o mesmo vocabulário para a tela e para o chat, preservando as chaves desconhecidas e a ordem do JSON.
3. WHEN um gesto termina, THE Editor SHALL criar um passo só de desfazer; desfazer tudo SHALL devolver o mesmo texto.
4. THE Editor SHALL validar com as flags do projeto e com o Catálogo de Sons.

### Requirement 20: Biblioteca de loops

**User Story:** Como usuário, quero achar e ouvir loops que combinam com a seção, e pô-los na timeline.

#### Acceptance Criteria

1. THE Biblioteca SHALL listar os loops e as batidas avulsas, com busca por texto, filtros e a ordem do `RanqueadorDeSons` para a seção escolhida.
2. THE Biblioteca SHALL tocar um loop no original, no BPM e tom do remix ou por cima do que está tocando.
3. THE usuário SHALL pôr um loop na seção por arrasto, "Adicionar" ou "Trocar"; IF o loop não cabe no BPM, THEN a linha SHALL aparecer apagada, com o motivo.

### Requirement 21: Timeline e inspetor

**User Story:** Como usuário, quero montar o arranjo arrastando.

#### Acceptance Criteria

1. THE Timeline SHALL mover e redimensionar loops em passos de 1 compasso, e seções em passos de 4, dentro dos limites do validador.
2. THE Timeline SHALL criar, duplicar, dividir, reordenar, renomear e apagar seções; IF o corte de uma seção recomeça a voz no meio da fonte, THEN o menu SHALL avisar antes.
3. THE Inspetor SHALL editar os campos da seção e os do plano, e mostrar o JSON no modo avançado.

### Requirement 22: Ouvir seção e mixer

**User Story:** Como usuário, quero ouvir a mudança sem renderizar a música inteira.

#### Acceptance Criteria

1. WHEN o usuário pede "Ouvir seção", THE Editor SHALL renderizar só ela, com as edições, sem criar versão nem pasta de render e sem disparar separação.
2. WHILE um job roda, THE Editor SHALL soltar a mesa de prévias e ficar só para leitura.
3. THE Mixer SHALL gravar no plano os volumes de voz, bateria, harmonia, chops e de cada loop, na seção ou na música toda; mudo e solo SHALL valer só na escuta.
4. WHILE toca o Remix ou uma Prévia, THE tela SHALL dizer que bateria e loops só mudam na próxima prévia, porque dividem o mesmo bus; ao vivo (Requisito 24), tudo muda na hora.

### Requirement 23: Chat

**User Story:** Como usuário, quero pedir mudanças e loops por escrito, e decidir o que entra.

#### Acceptance Criteria

1. THE Chat SHALL funcionar com Gemini, Meta e Claude Code; cada mensagem SHALL ser uma sessão curta, com o plano atual, a seção escolhida e o resumo da conversa.
2. THE Chat SHALL devolver as mudanças como proposta, com o que muda, os avisos e os botões "Aplicar", "Ouvir" e "Descartar"; nada SHALL entrar no plano antes de "Aplicar", que é um passo só de desfazer.
3. IF o plano mudou depois do pedido, THEN a proposta SHALL NOT ser aplicada, e o Chat SHALL oferecer "Pedir de novo".
4. THE Chat SHALL listar loops na conversa, com "Ouvir" e "Adicionar".
5. THE Chat SHALL NOT enviar áudio nem caminhos de arquivo, e SHALL poder ser interrompido.
6. THE conversa SHALL ficar em `editor/conversa.json`, no projeto, com "Limpar conversa".

### Requirement 24: Escuta ao vivo

**User Story:** Como usuário, quero ouvir cada edição na hora, sem esperar um render por bloco que mexo.

#### Acceptance Criteria

1. WHEN o plano muda só em loops, batidas, volumes ou na ordem das seções, THE Editor SHALL tocar a mudança sem chamar o motor e sem parar a reprodução.
2. WHEN muda algo que só o motor faz (voz, `fonte`, efeitos, chops), THE Editor SHALL renderizar só as seções que mudaram, em segundo plano, e tocar a seção como era até a nova chegar.
3. WHEN as edições param, THE Editor SHALL renderizar a música inteira em segundo plano e voltar a tocar o master; uma edição nova SHALL cancelar esse render.
4. WHEN a ordem das seções muda durante a reprodução, THE cabeça de leitura SHALL seguir a seção que se ouvia.
5. IF o BPM ou um campo do plano inteiro muda, THEN THE Editor SHALL continuar com o som anterior até o render novo, e passar para ele no mesmo compasso.
6. WHILE um job roda ou o chat usa o motor, THE render de fundo SHALL esperar. Ao sair do Editor, a memória das camadas SHALL ser solta.
7. THE escuta ao vivo SHALL NOT mudar o plano, criar versão nem mudar o remix renderizado.
8. THE soma ao vivo SHALL ficar no nível do master do mesmo plano, para uma edição não dar um salto de volume.

## Fora do editor completo

- Automação de volume dentro da seção, loops cortados fora do compasso, texto do chat chegando aos poucos.

## Fora do nível A

_(Lista de 2026-12-01. Os três primeiros itens e o preview sem versão entraram nos Requisitos 19, 21 e 22.)_

- Arrastar, redimensionar, criar, apagar, renomear ou reordenar seções.
- Editar `chops`, `sintes`, `baixo.graus`, `tom` e `justificativa` fora do JSON (avançado).
- Levar volume, mudo ou solo do mixer para o render ou a exportação (pediria campo novo no plano ou mudança no motor).
- Preview sem versão do plano e sem pasta de render (mudaria o `Pipeline.swift`, que é da outra linha; ver B3 na R0).
- Salvar sozinho a cada edição (traria de volta o B3 da R0).
- Avisar antes do "Renderizar" da barra (mudaria `Comandos.swift`, que é da outra linha; a Cópia das Edições cobre o caso).
- Grade para `baixo.padrao`, `chops.padrao` e `sintes[].padrao`.
