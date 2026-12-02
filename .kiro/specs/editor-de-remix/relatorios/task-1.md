# Task 1: base pura da timeline e do transporte (RemixCore)

Item `it_c7f5ed13`, linha UI. Worktree `/Users/thiagosouza/remix-llm-ui`, branch `ui/editor-nivel-a`. De 19:22 a 20:27 de 2026-12-01 (-04), dentro do orçamento de 240 min. Commits só locais, sem push. Os logs ficam em `/Users/thiagosouza/remix-llm-ui/.build/tmp/editor/`.

## Resumo

- As três subtasks foram feitas com TDD no RemixCore. São 5 tipos novos em `Sources/RemixCore/Editor/` e 3 arquivos de teste novos, com 29 testes.
- Cada teste novo falhou primeiro nas expectativas, contra um esboço com a API do design e o corpo vazio, e depois passou.
- O alvo `RemixCoreTests` inteiro passou pelo script da trava: 251 testes em 47 suítes, 0 falhas, código 0 (`task1-remixcoretests.log`).
- Nenhum teste que já existe mudou. O `git diff --stat main...HEAD` só lista arquivos dos donos.
- A task não tem tela, então não há conferência à mão.

## Antes do código

| Passo | Resultado |
|---|---|
| `git log --oneline 77e8094..main` | 6 commits: `0d16e72`, `dcbbdbf` (R9: sai o perfil v1), `461abb8` (33.5: formato 2), `6c42f93` (33.6), `38c19e3` (33.7: `verificar`), `253f543` (33.8) |
| `EditorDoPlano.verificar` | igual, em `Estudio.swift:50-58`; a mensagem do JSON quebrado está na linha 53 |
| `Validacao.swift` | mudou: `formato` só aceita o inteiro 2 e há o catálogo vazio de campos do formato 2; as linhas andaram (`padraoValido` foi de 307-314 para 325-332) |
| `Pipeline.buses` | igual, em `Pipeline.swift:50` |
| formato do `metricas-v2.json` | igual: `metricas/v2/render.cpp` e `MotorNativo+Medicao.swift` não mudaram; o `render.json` perdeu a chave `perfil`, e os `marcos` ficaram iguais |
| `exemplos/plano_funk.json` | igual |
| escolha do perfil | o perfil v1 saiu (`dcbbdbf`): `OpcoesDoJob.perfil` virou `flags` e `verificar` (`FilaDeJobs.swift:56-59`) |
| rebase às 19:27 | em `253f543`, 4 commits de docs reaplicados, sem conflito |
| `ProjetoView` (`git diff 77e8094 main -- .../Views/Shell/JanelaPrincipalView.swift`) | vazio: nenhum painel novo para a área de trabalho |
| citações de linha | 46 linhas refeitas em `requirements.md`, `design.md`, `tasks.md` e `maquete.html` (commit `066ebe8`) |
| `question` ao condutor (19:3x) | resposta: a task 1 segue como está, e a troca perfil -> flags na spec é desta task, num commit só de docs |
| `df -h /Users/thiagosouza` | 19 a 21 GB livres às 19:25, 19:39, 19:46 e 20:04 |
| 1.1, primeiro passo: `true` pela trava de verdade | esperou de 19:25:31 a 19:43:32 (dono: "R9 Q2 33.5-33.8", pid 60769, desde 19:17); depois pegou a trava, rodou e soltou, código 0. O `mkdir` em `/Users/thiagosouza` funciona no sandbox desta chat |

## Subtasks

### 1.1 `DocumentoDoPlano`

Arquivos: `Sources/RemixCore/Editor/DocumentoDoPlano.swift` e `Tests/RemixCoreTests/EditorDocumentoTests.swift` (9 testes, 21 casos). Commit `a26a932`.

O tipo lê o texto uma vez (Requisito 2.10). Ele guarda `texto`, `json`, `formaCanonica` (`EscritorJSON.escrever(_, indentacao: 2)`), `erro` e as `secoes`, com `indice`, `nome`, `compassos`, `inicio` e o objeto cru.

Regras escolhidas onde o design não diz:

- `compassos` entra se for inteiro de 1 a 160 (`LimitesDoPlano.maximoDeCompassos`). O que não é inteiro, o 0, o negativo e o maior que 160 dão erro, e a seção fica de fora. A timeline não desenha uma seção de 0 compassos nem negativa, e o teto evita o estouro da soma dos começos com um número enorme digitado no JSON. O formato do plano (múltiplo de 4, de 4 a 32) continua com a validação.
- `nome` precisa ser texto, como em `Plano(json:)`. O nome vazio entra.
- Quando há mais de um problema, `erro` é o primeiro.
- A seção que fica de fora não ocupa compassos: a seguinte começa logo depois da anterior que entrou, e os índices guardam a posição no JSON.
- O texto vazio dá o erro de JSON, como em `EditorDoPlano.verificar`.

Testados, além dos exemplos do tasks.md:

- JSON quebrado com `[}`, texto vazio, vírgula sobrando, chave que não fecha, e o `plano_funk.json` cortado em 1500 caracteres. A mensagem é a de `EditorDoPlano.verificar` nos cinco.
- `compassos` com `8.0`, `"8"`, `null`, `true`, `[]`, `0`, `-4`, `161`, `9223372036854775807` e ausente; e as bordas 1 e 160, que entram.
- Duas seções ruins, em que vale o erro da primeira.
- Seção que não é objeto, sem `nome`, com `nome` número e com `nome` vazio.
- Plano sem seções: `"secoes": []` sem erro; sem `secoes`, com `{}`, com `null` e com uma lista no topo, com erro.
- Forma Canônica: a ordem das chaves, o `1.0` e o `0.0`, o `"formato": 2`, as chaves que o app não conhece, e o texto já canônico que volta igual.

Ficaram de fora: inteiro maior que o Int64 (`inteiroGrande`), que cai no mesmo erro pelo código; o texto com BOM; e a chave repetida no JSON.

### 1.2 `LayoutDaTimeline` e `RelogioDoArranjo`

Arquivos: `Sources/RemixCore/Editor/LayoutDaTimeline.swift`, `Sources/RemixCore/Editor/RelogioDoArranjo.swift` e `Tests/RemixCoreTests/EditorLayoutTests.swift` (14 testes, 34 casos). Commit `1534102`.

Regras escolhidas onde o design não diz:

- O zoom fica em `4...80`; o NaN vira 4. `ajustar` sem compassos dá 80.
- `passoDosRotulos` devolve 16 quando nenhum passo chega a 30 pontos (abaixo de 1,875 ponto por compasso, fora do zoom).
- A régua tem uma marca por compasso, de 0 ao último; só as do passo têm o número, a partir de 1.
- `compasso(emX:)` e `x(doCompasso:)` ficam no começo ou no fim do arranjo fora dele.
- `RelogioDoArranjo.compasso(emSegundos:)` espera no fim de uma seção até o `inicio_s` da seguinte, para a cabeça não voltar.
- `andar` para trás, do meio de um compasso, vai ao começo dele; do começo, ao anterior. Uma posição a até 1e-6 compasso de um começo conta como o começo (os marcos vêm em amostras arredondadas).
- Sem marcos, o relógio não sabe onde o arranjo acaba e só limita o começo. Isso tem um comentário `shortcut:` no código.

Testados, além dos exemplos do tasks.md:

- Os blocos no zoom 4, 10 e 80; `temFiltro` com riser e sirene só, `fx` nulo, `fx` ausente, `fx` em texto e lista mista.
- O passo dos rótulos em 80, 30, 29,9, 15, 14,9, 10, 7,5, 7,4, 4, 3,75, 3,7, 1,875 e 1.
- O zoom pedido em 2, 3,99, 4, 4,01, 79,99, 80, 100, -10 e NaN.
- `ajustar` com 0 e -8 compassos e com largura 0 e -5.
- As conversões nos zooms 4, 7,3, 10 e 80; o fim da música (`compasso(emX: largura)` dá 80, e depois do fim também); o x negativo; o compasso 81 e o -1.
- O relógio sem marcos a 120 e 124 BPM; com marcos deslocados 0,5 s; com uma seção que o render começou 1 s mais tarde.
- O `bpm` do texto editado em 130 e o do `plano.json` do render em 120: o relógio segue o 120 (R1-M3).
- `andar` com 1, -1, 0 e 2, a 1e-9 s de um começo, na passagem para a seção seguinte, no fim, depois do fim, antes do primeiro marco e sem marcos.

Ficaram de fora: o BPM 0 ou negativo, sem proteção, porque o `plano.json` do render é saída do motor já validada; marcos com 0 compassos ou fora de ordem; e o NaN nas conversões, que o `Double.minimum` e o `Double.maximum` cobrem pelo código.

### 1.3 `FaixasDosBuses` e `RenderDeReferencia`

Arquivos: `Sources/RemixCore/Editor/FaixasDosBuses.swift`, `Sources/RemixCore/Editor/RenderDeReferencia.swift` e `Tests/RemixCoreTests/EditorFaixasTests.swift` (6 testes). Commit `6df52b7`.

Regras escolhidas onde o design não diz:

- `doRender` dá uma faixa por bus de `Pipeline.buses` que aparece no `lufs_por_bus` de alguma seção. Um bus fora da lista é ignorado, e um bus que falta numa seção é silêncio nela.
- São silêncio o `null`, o valor que não é número, o não finito e o abaixo de -45 LUFS. Exatamente -45 é medida.
- As seções batem pela contagem e, na ordem, pelo `nome` e pelos `compassos`. O número é comparado pelo valor.
- `peloPlano` conta como batida o `x` ou o `o` num padrão de texto. O vocal soa quando é texto diferente de `nenhum`; o vocal ausente vale `nenhum`, como na validação.
- `RenderDeReferencia.escolher` olha só `secoes` e o `existe`; ele não confere a lista `arquivos`.

Testados, além dos exemplos do tasks.md:

- `lufs_por_bus` com as chaves fora de ordem, um bus desconhecido, o inteiro -14, o texto, o `-Infinity`, o bus ausente numa seção, o -45,0001 e o -58,3.
- Seções que não batem: o mesmo nome com outros compassos, outro nome, outra ordem, uma seção a menos, uma a mais, nenhuma; e o documento que perdeu uma seção por erro.
- `peloPlano` com o padrão só de `.`, `bateria_original`, `virada`, `rolo_de_caixa`, o baixo com `o`, com `.` e nulo, os chops e os sintes com e sem batida, a harmonia, o vocal `nenhum`, ausente, `loop` e `stutter`, o `impacto`, o `filtro_abrindo` e o `reverb_no_vocal`, e o `fx` em texto.
- `peloPlano` sem seções, com JSON quebrado e só com bateria.
- `escolher` numa pasta de teste: o render do Python, o v2 com flags, o preview, a pasta sem o `remix.wav`, o render só listado (sem pasta), e a lista vazia. O mais novo que vale ganha; depois o do Python; depois nenhum.

Ficaram de fora: `lufs_por_bus` que não é objeto, que o código trata como vazio; `compassos` real (16.0) no `metricas-v2.json`; a sirene sozinha, porque no funk ela vem junto do riser; e o render com o `remix.wav` no disco mas fora de `arquivos`, que conta pelo design.

## Comandos e códigos de saída

Todos pelo script fixo, de `/Users/thiagosouza/remix-llm-ui/macos/RemixStudio`, em segundo plano, com `TRAVA_CHAT="linha UI, task 1"`, `TRAVA_CODIGO` ao lado do log e `TMPDIR=/Users/thiagosouza/remix-llm-ui/.build/tmp`:

```sh
TRAVA_CHAT="linha UI, task 1" TRAVA_CODIGO=/Users/thiagosouza/remix-llm-ui/.build/tmp/editor/<nome>.codigo \
TMPDIR=/Users/thiagosouza/remix-llm-ui/.build/tmp REMIX_REFERENCIAS_LOCAIS=/Users/thiagosouza/remix-llm/.stems/referencias \
  nohup /Users/thiagosouza/.remix-llm-trava/trava-build.sh swift test --disable-sandbox --filter <Suíte> \
  > /Users/thiagosouza/remix-llm-ui/.build/tmp/editor/<nome>.log 2>&1 &
```

| Log | Comando | Código | Horário | Resultado |
|---|---|---|---|---|
| `1.1-true` | `true` | 0 | 19:43:32 | trava pega e solta |
| `1.1-vermelho` | `swift test --filter EditorDocumentoTests` | 1 | 19:46:32-19:49:47 | 9 de 9 testes falham, 78 expectativas; é o primeiro build do worktree |
| `1.1-verde` | idem | 0 | 19:50:15-19:50:23 | 9 testes passam |
| `1.1-build` | `swift build --disable-sandbox` | 0 | 19:51:22 | build completo |
| `1.2-vermelho-1` | `swift test --filter EditorLayoutTests` | 1 | 19:52:10-19:52:38 | 13 de 14 falham; o teste de `andar` passou contra o esboço |
| `1.2-vermelho` | idem | 1 | 19:54:05-19:54:10 | 14 de 14 falham, 145 expectativas |
| `1.2-verde-1` | idem | 1 | 19:56:37-19:56:45 | 1 expectativa falha, por erro do teste |
| `1.2-verde` | idem | 0 | 19:57:40-19:57:44 | 14 testes passam |
| `1.2-build` | `swift build --disable-sandbox` | 0 | 19:58:09 | build completo |
| `1.3-vermelho-1` | `swift test --filter EditorFaixasTests` | 1 | 19:59:00-19:59:08 | o teste não compila: `SecaoMedida` já existe |
| `1.3-vermelho-2` | idem | 1 | 20:00:10-20:00:23 | o teste não compila: o `#expect` com caminho de chave |
| `1.3-vermelho` | idem | 1 | 20:01:26-20:01:43 | 6 de 6 falham, 31 expectativas |
| `1.3-verde` | idem | 0 | 20:02:20-20:02:27 | 6 testes passam |
| `1.3-build` | `swift build --disable-sandbox` | 0 | 20:03:09 | build completo |
| `task1-remixcoretests-com-locais` | `swift test --filter RemixCoreTests`, com `REMIX_REFERENCIAS_LOCAIS` | 1 | 20:04:20-20:09:16 | 251 testes, 2 falhas de ambiente (abaixo) |
| `task1-remixcoretests` | `swift test --filter RemixCoreTests`, sem `REMIX_REFERENCIAS_LOCAIS` | 0 | 20:09:54-20:21:16 | 251 testes em 47 suítes passam, 0 falhas |

Os builds de app não levam `REMIX_REFERENCIAS_LOCAIS`. A última rodada foi lançada sem a variável (`env -u REMIX_REFERENCIAS_LOCAIS`).

O que mudou entre as rodadas, sempre antes da implementação ou no próprio teste:

- `1.2-vermelho-1`: o teste de `andar` comparava `andar` com `segundos(doCompasso:)`, e os dois davam 0 no esboço. Ele passou a usar segundos fixos (o compasso k começa em 2k s a 120 BPM). A segunda rodada vermelha falhou nos 14.
- `1.2-verde-1`: o teste das conversões usava x = 333,3 no zoom 4, fora do arranjo (largura 320), e esperava a ida e volta. O próprio teste diz que fora do arranjo vale o fim, então o valor virou `largura / 3`. O código não mudou.
- `1.3-vermelho-1` e `-2`: o nome `SecaoMedida` já existe em `Tests/RemixCoreTests/PortoesDoVerificadorTests.swift:11` e virou `SecaoDeMetricasDeTeste`; e o macro do Swift Testing não compila `#expect(faixas.allSatisfy(\.medida))`, que virou `allSatisfy { $0.medida }`.

## A rodada do alvo `RemixCoreTests` inteiro

- Com `REMIX_REFERENCIAS_LOCAIS` (o comando das notas), rodaram 241 testes que passaram e 2 que falharam. Os dois leem `.stems/gui` pela raiz do repositório (`Referencias.repositorio`), que no worktree não tem `.stems`: `ChaveDeCacheTests.swift:204` e `PlanosExistentesTests.swift:16-18` (pelo `resolverCaminho`). A variável só muda `.stems/referencias`. Os outros testes de referências locais passaram nessa rodada, inclusive a separação nativa com os pesos locais.
- Sem a variável, as suítes de referências locais não rodam, e o alvo passou com 0 falhas: 234 testes passaram, e 3 suítes e 17 testes não rodaram (lista abaixo). Esta é a rodada verde da task.
- A máquina estava com carga alta na segunda rodada (média de carga de 33 a 72 e 6,6 GB de 8 GB de swap às 20:16-20:19). Ela levou 639 s, contra 293 s da primeira.

## Suítes que não rodaram

- `RemixMotorTests` inteiro: a task 1 pede só o alvo `RemixCoreTests`; a suíte inteira fica para a task 11.
- Na rodada verde, as de referências locais: "Chave de cache contra músicas reais locais", "as músicas reais e os 2 planos da GUI", as duas de paridade com o Python nas músicas reais, a dos pesos da 2.10, a do `metricas-v2.json` real de Hot & Sexy, a dos chips lidos da GUI, a da paridade exata contra os renders locais e a da separação nativa (`PipelineTests.swift`, que precisa de `pesos/ggml-model-htdemucs-4s-f16.bin`). Todas, menos as 2 de `.stems/gui`, passaram na rodada com a variável.
- Nas duas rodadas: a Q1 parte 2 (`REMIX_Q1_PARTE2=1`, os passos 1 a 6 da linha de base, que usam o armazém do app de verdade) e o Gemini real (`REMIX_TESTE_GEMINI=1`).
- Lentas (`REMIX_TESTES_LENTOS=1`) e de medição (`REMIX_MEDIR=1`): o `RemixCoreTests` não tem nenhuma.

## Prova dos donos

`git diff --name-status main...HEAD` antes do commit deste relatório:

```text
A	.kiro/specs/editor-de-remix/design.md
A	.kiro/specs/editor-de-remix/maquete.html
A	.kiro/specs/editor-de-remix/requirements.md
A	.kiro/specs/editor-de-remix/tasks.md
A	.kiro/specs/editor-de-remix/trava-build-teste.sh
A	.kiro/specs/editor-de-remix/trava-build.sh
A	macos/RemixStudio/Sources/RemixCore/Editor/DocumentoDoPlano.swift
A	macos/RemixStudio/Sources/RemixCore/Editor/FaixasDosBuses.swift
A	macos/RemixStudio/Sources/RemixCore/Editor/LayoutDaTimeline.swift
A	macos/RemixStudio/Sources/RemixCore/Editor/RelogioDoArranjo.swift
A	macos/RemixStudio/Sources/RemixCore/Editor/RenderDeReferencia.swift
A	macos/RemixStudio/Tests/RemixCoreTests/EditorDocumentoTests.swift
A	macos/RemixStudio/Tests/RemixCoreTests/EditorFaixasTests.swift
A	macos/RemixStudio/Tests/RemixCoreTests/EditorLayoutTests.swift
```

O commit deste relatório soma `.kiro/specs/editor-de-remix/relatorios/task-1.md` e as marcas de `tasks.md`, também dos donos. Em `macos/RemixStudio/Tests` só há arquivos novos (`A`), então nenhum teste que já existe mudou.

## Commits

| Commit | O quê |
|---|---|
| `066ebe8` | docs: as citações de linha refeitas no rebase em `253f543` |
| `a26a932` | 1.1 `DocumentoDoPlano` |
| `1534102` | 1.2 `LayoutDaTimeline` e `RelogioDoArranjo` |
| `6df52b7` | 1.3 `FaixasDosBuses` e `RenderDeReferencia` |
| `7f3d74a` | docs: a troca perfil -> flags na spec |
| o deste relatório | `relatorios/task-1.md` e as marcas da task 1 no `tasks.md` |

Os hashes são os de depois do rebase do fim da task. As rodadas foram feitas antes dele, nos commits `1604fee`, `fef41dc` e `1cbcc29`, com o mesmo código: `git diff --stat 1cbcc29 6df52b7 -- macos exemplos` sai vazio.

## Spec

Commits só de docs: `066ebe8` (as citações de linha) e `7f3d74a` (a troca perfil -> flags, pela decisão do condutor das 19:4x).

O que mudou em `7f3d74a`:

| Onde | Mudança |
|---|---|
| tasks 1.3 | o perfil (`v2` ou `python`) e as flags não importam |
| tasks 2.2 e a conferência da 2 | a `SaidaView` já com as flags da 33.2 e o "Verificar o render" da 33.7 |
| tasks 4.2 | o plano de teste com `"formato": 2` |
| tasks 4.6 | a ponte grava as flags efetivas como o pipeline, sem reparos; a conferência do ⌘S olha as `flags_efetivas` da versão (com o catálogo vazio, `[]`) |
| tasks 6.1 | `verificar` desligado com MIDI, `recalcularAnalise` e `revisar`; as `flags` copiadas; no teste por `Mirror`, `flags` é `.copiar` e `verificar` é fixo em `false` |
| tasks 6.3 | a conferência olha as `flags_efetivas` no `render.json` e que o log do preview não fala do verificador |
| design F19, F23, F29 | o render sem flags do A/B; a chamada longa com `flagsEfetivas` e `reparos`; `OpcoesDoJob` com `flags` e `verificar` |
| design ponte, fluxo "Salvar versão" e R2-M4 | sem `perfil:` na chamada longa |
| design `OpcoesDoEditor` e as linhas de `EditorEdicaoTests` e `EditorPreviewTests` | `verificar = false` nos dois jobs do editor, as `flags` copiadas, e o `"formato": 2` |
| Req 3.1, 7.1, 8.7 e 17.2 | o perfil e as flags não importam no Render de Referência; os dois jobs do editor desligam `verificar` e copiam as `flags`; o ⌘S grava com as flags efetivas |

A ponte `salvarVersaoDoEditor` passa `repositorio.salvarVersaoDoPlano(plano, origem: .edicao, planejador: "edicao", transporte: nil, modelo: nil, skills: [], flagsEfetivas: flags, em: id)`, com `flags = try FlagDoMotor.efetivas(opcoes.flags, catalogo: MotorNativo.catalogoDeFlags())`. Por quê:

- É a chamada do pipeline para um plano editado: `Pipeline.swift:208-211`, em que o `planejador` vale `origem.rawValue`, ou seja `"edicao"`.
- As flags são calculadas como em `Pipeline.swift:127`, com `Flags.swift:59` e `MotorNativo+Flags.swift:6`.
- `perfil:` saiu da assinatura (`RepositorioDeProjetos.swift:201-211`).
- `reparos` fica no padrão vazio (`RepositorioDeProjetos.swift:209`): reparos só nascem no laço do verificador, nas versões `.reparo` (`Pipeline.swift:302`).

Pontos que pediriam comportamento novo ou ficaram fora da troca (não inventei nada):

- O catálogo de flags nasce vazio (`DirecaoView.swift:134`), então as conferências da 4.6 e da 6.3 só podem ver `[]`. A cópia de flags de verdade só se confere quando o catálogo ganhar a primeira (34.1 ou 34.12).
- Correção (R4-M1): a fonte do catálogo é `Sources/RemixMotor/render/flags/catalogo.cpp`, que no `main` `1995c30` já tem a F-GRAVE-DUCK, a F-GRAVE-SAT-MULTIBANDA e a F-MASTER-DINAMICO; as conferências da 4.6 e da 6.3 ligam a F-GRAVE-DUCK e esperam `["F-GRAVE-DUCK"]`.
- O Req 6.3 ainda cita `formato` entre as chaves que o app não conhece; desde a 33.5 a validação conhece (só o inteiro 2). A propriedade não muda, e o texto ficou como estava.
- A linha de riscos do design sobre a 33.2, a 33.5, a 33.7 e a 40.6 ainda diz que só a 33.2 está no `main`; a 33.5 e a 33.7 também estão. O texto ficou como estava.
- Os documentos dizem que a base é `253f543`; o código é igual ao de `8ae12a0`, a base depois do rebase do fim.

`git log --oneline 253f543..main` na hora do relatório:

```text
8ae12a0 docs: relatório da R9 (33.5 a 33.8 e o perfil único) e tasks.md com a 33 inteira feita: formato 2 como o padrão, verificador com portões, reparos e laço de 2 rodadas, Propriedade 33, e a suíte inteira verde (motor 248, núcleo 222)
```

O `main` andou de novo com `8ae12a0` (19:44:12). Esse commit só muda `.kiro/reports/q2-r9-relatorio.md` e `.kiro/specs/app-nativo-macos/tasks.md`; não toca código nem `exemplos/` (`git diff --stat 253f543 8ae12a0 -- macos exemplos` sai vazio). Ele não afeta a task 1. O rebase do fim da task foi nele, às 20:23, sem conflito, e a comparação do `ProjetoView` saiu vazia de novo.

## Riscos

- Com o comando das notas (`REMIX_REFERENCIAS_LOCAIS` apontando para o `main`), 2 testes que já existem falham no worktree, porque leem `.stems/gui` pela raiz do worktree. Para a suíte inteira da task 11, o condutor precisa decidir entre rodar sem a variável (as suítes locais não rodam) ou dar ao worktree acesso só de leitura a `.stems/gui`.
- A máquina estava com carga e swap altos na rodada final; os builds e testes podem levar o dobro.
- `DocumentoDoPlano.erro` só cobre o que a timeline lê. Os outros erros do plano (`bpm`, `kit`, `formato` e o resto) vêm da validação, que a task 2.4 mostra na barra de status.
- O texto vazio (projeto sem plano) dá o erro de JSON "Expecting value (linha 1, coluna 1)", como o `EditorDoPlano`. A timeline da 2.3 pode querer mostrar "sem plano" nesse caso; é decisão da tela.
- `andar` sem marcos só limita o começo; o `render.json` de hoje sempre traz os marcos.

Não conferido: o `RemixMotorTests`, as suítes de referências locais na rodada verde, e as telas, que esta task não tem.
