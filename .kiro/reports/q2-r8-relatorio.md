# Relatório da R8: Q2, tarefas 33.1 a 33.4

Data: 01/12/2026. Início 15:41, fim por volta das 16:50 (-04), de 300 min. Item `it_7f46e4fb`.
Base: `/Users/thiagosouza/remix-llm`, `main` em `9c6096b`. Commits locais no `main`, um por subtarefa, por caminho, sem push.
Nenhuma escuta pedida, nenhuma sessão A/B preparada, nenhum Python rodado por teste, `.env` e Keychain não lidos.

## 1. Resumo

| Tarefa | O que entrou | Prova | Commit |
|---|---|---|---|
| 33.1 | perfil e flags no motor: `perfil`, `flags`, catálogo, `rm_catalogo_de_flags` (ABI 4), `render.json` com perfil, flags efetivas e avisos | `FlagsDoMotorTests`: vermelho 10 de 10, depois verde | `7ebf1ab` |
| 33.2 | `PerfilDoMotor`, `FlagDoMotor`, perfil no job e no `projeto.json`, render e versão do plano com perfil e flags, Saída e Ajustes ▸ Qualidade | `PerfisTests` e `PipelineTests.perfilDoJob`: vermelho 6 de 7, depois verde | `8d67b26` |
| 33.3 | Propriedade 27 (`PerfilV1Tests`) | verde; um mutante reprova | `010a51d` |
| 33.4 | Propriedade 28 (`IsolamentoDasFlagsTests`) | verde; um mutante reprova só a flag que vaza | `77e8094` |
| Suíte inteira | uma vez, depois de todo o código | motor 247 testes, núcleo 200, 0 falhas | — |

Marquei `[x]` nas 33.1 a 33.4 do `tasks.md`, com a nota "Feito em" de cada uma. A 33 segue `[ ]`, porque as 33.5 a 33.8 são de outra chat.

## 2. A dependência do checkpoint 32

No grafo, a 33.1 (onda 56) vem depois do checkpoint 32 (onda 55), e o 32 segue `[~]`: falta o ABX de Guess (`70DED7C5`) e a revisão do ranking. O usuário liberou a Q2 sem esperar o 32. Por isso ignorei essa dependência da onda 55. Não mudei o 32, a 31.5 nem o grafo.

O pedido citou uma "nota de ordem no topo da Q2". Não achei uma nota dentro da seção da Q2. A ordem nova está no grafo (`603d6e5`) e na nota "Ordem de execução" do topo do arquivo. Segui o grafo: a 33.1 primeiro, depois a 33.2, a 33.3 e a 33.4 (a onda 57).

## 3. O que cada tarefa fez

### 33.1: perfil e flags no motor

| Parte | Como ficou |
|---|---|
| Arquivos | `Sources/RemixMotor/render/flags/flags.hpp`, `catalogo.cpp`, `resolucao.cpp`; mudanças em `ponte/render.cpp`, `ponte/motor.cpp`, `render/renderizador.hpp`, `include/remix_motor.h` e `diagnostico/render.cpp` |
| Catálogo | registro explícito, como o do diagnóstico: cada flag é um arquivo `render/flags/<flag>.cpp` com os desvios e um `registrar_<flag>`, mais uma linha na lista de `catalogo.cpp`. Nasce **vazio**. A primeira flag é a F-GRAVE-DUCK (34.1) |
| `perfil` | só "v1" ou "v2"; sem ele, "v1". Outro valor: `RM_ERRO_ENTRADA` com "opcoes_render.json: 'perfil' aceita "v1" ou "v2", não …." |
| `flags` | só uma lista de textos. Flag fora do catálogo: `RM_ERRO_ENTRADA` com "Flag desconhecida: <id>.", no v2, no v1 e sem perfil |
| No v1 | a lista não liga nada: `flags_efetivas` sempre vazia |
| No v2 | as flags pedidas, na ordem do catálogo, sem repetir. A flag cujo pré-requisito falta fica de fora, com o aviso "Flag <id> ignorada: <motivo>." |
| Desvios | só rodam quando `FlagsDoRender::ligada` diz sim. No v1 ela nunca diz sim |
| `render.json` | sempre com `perfil`, `flags_efetivas` e `avisos`. Antes, `flags_efetivas` só aparecia quando o pedido trazia `perfil` |
| ABI | sobe para 4: `rm_catalogo_de_flags` devolve `{"flags": [{"id", "sintomas", "buses", "altera_analise", "estado"}]}` |
| Teste do pré-requisito | o catálogo é vazio, então a resolução com flags conhecidas e com pré-requisito roda num catálogo sintético, pelo `rm_diagnostico("resolver_flags")`. É a mesma função do render |

### 33.2: perfis e flags no Swift e na interface

| Parte | Como ficou |
|---|---|
| Tipos | `Sources/RemixCore/Qualidade/Perfis.swift`: `PerfilDoMotor` (nome e flags), `FlagDoMotor` (id, sintomas, buses alterados, `alteraAnalise` e estado), `EstadoDaFlag` e os nomes dos 6 sintomas da triagem |
| Catálogo no Swift | `MotorNativo.catalogoDeFlags()` (`Motor/MotorNativo+Flags.swift`), lido do motor |
| Job | `OpcoesDoJob.perfil`, um `PerfilDoMotor` com as flags. Vai ao `projeto.json` como `perfil` e `flags`. Projetos de antes da Q2 abrem no v1 sem flags |
| Render | `OpcoesDeRender.perfil` manda `perfil` e `flags` ao motor. `ResultadoDoRender` traz o perfil, as flags efetivas e os avisos |
| Pipeline | confere o perfil e as flags antes de separar e planejar, para uma flag fora do catálogo não gastar o planejamento. Grava no render o que o motor usou. Leva ao log os avisos das flags desligadas |
| Versão do plano | `VersaoDoPlano` ganhou `perfil` e `flags_efetivas`: o perfil do job e as flags efetivas do perfil (v1: nenhuma; v2: as escolhidas, na ordem do catálogo). Versões antigas abrem no v1 |
| Saída | `Views/Direcao/DirecaoView.swift`: v1 ou v2; no v2, cada flag com o sintoma-alvo e o estado, e as que saíram do catálogo, para desligar. Com o catálogo vazio, a tela diz que o v2 sem flags renderiza igual ao v1 |
| Ajustes ▸ Qualidade | `Views/Ajustes/AjustesView.swift`: o perfil padrão v1, travado até a Q5 |

As telas compilam (`swift build`), mas **ninguém as abriu**: o repositório não tem teste de interface. Não mexi em `Editor/`, `JanelaPrincipalView.swift`, `Tema.swift` nem `EstudioStore.swift`.

### 33.3: Propriedade 27, o perfil v1 é a paridade

- Nos 8 planos de teste da paridade, com os mesmos stems de `ParidadeDoRenderTests`, e em 6 planos sorteados (2 também com stems mudos).
- O v1 com cada lista de flags do catálogo dá, contra o render sem `perfil`: o mesmo SHA-256 do master e de cada bus, o mesmo `render.json` byte a byte e o mesmo `metricas-v2.json`.
- As listas vêm do catálogo: nenhuma flag, cada flag sozinha e todas. Com o catálogo vazio, só a lista vazia.
- Como o v1 dá os mesmos bits do render sem perfil, ele passa nas suítes de paridade (Propriedades 6 a 19 e 24) pelo mesmo render.
- **Falta** a segunda frase da propriedade: o plano formato 2 no v1, com o aviso dos campos ignorados. O formato 2 só nasce na 33.5. A 33.5 precisa acrescentar esse caso a esta suíte. Escrevi isso na nota da 33.3.

### 33.4: Propriedade 28, cada flag só altera o que declara

- O v2 sem flags devolve o v1: o mesmo áudio bit a bit, o mesmo `render.json` fora do `perfil` e as mesmas métricas v2. Em 3 planos de teste e 4 sorteados, 1 com stems mudos.
- Cada flag do catálogo sem `alteraAnalise`, sozinha no v2, deixa iguais os buses que não declara. Se o motor a desliga por falta de pré-requisito, o render precisa ser o v1 inteiro, com o aviso.
- Os casos vêm do catálogo do motor. Cada flag nova entra sem editar o teste.
- Com o catálogo vazio, a parte por flag **não tem caso** até a 34.1. A prova de que ela reprova está na seção 5.

## 4. TDD: vermelho e verde

Logs em `/Users/thiagosouza/remix-llm/.build/tmp/r8/`.

| Passo | Log | Hora | Resultado |
|---|---|---|---|
| 33.1 vermelho | `33.1-vermelho.log` | 15:56 | 10 testes, 10 falham pelo motivo certo: v2 recusado, sem `perfil` no `render.json`, flag desconhecida aceita, primitiva `resolver_flags` inexistente, catálogo "não implementado", ABI 3 |
| 33.1 verde | `33.1-verde.log` | 16:00 a 16:01 | 25 testes em 3 suítes passam (com `MetricasV2Tests`, por causa da ABI) |
| 33.2 vermelho | `33.2-vermelho.log` | 16:05 a 16:06 | 7 testes, 6 falham: os tipos existiam com os comportamentos vazios, e o pipeline ainda não mandava o perfil. O 7º, a integridade do catálogo, passa com o catálogo vazio |
| 33.2 verde | `33.2-verde.log` | 16:10 | `swift build` com o app; 22 testes em 6 suítes passam |
| 33.3 e 33.4 verde | `33.3-33.4-verde.log` | 16:14 a 16:16 | 4 testes em 2 suítes passam |

A 33.3 e a 33.4 testam o que a 33.1 e a 33.2 já tinham feito. O vermelho delas é o mutante da seção 5.

## 5. Mutantes: as propriedades reprovam

Mudanças temporárias no motor, nunca comitadas (`33.4-mutante.diff`):

- o v1 passa a ligar as flags pedidas (tirei a volta antecipada do `resolver`);
- duas flags no catálogo: `F-MUTANTE-VAZA`, que declara `fx` e `master`, e `F-MUTANTE-DECLARA`, que declara `vocal` e `master`;
- um desvio que corta o vocal pela metade quando uma das duas está ligada.

Rodada das 16:18 às 16:24 (`33.3-33.4-mutante-vermelho.log`):

| Suíte | O que aconteceu |
|---|---|
| Propriedade 27 | reprova nas 3 listas com flag, em 14 renders cada (8 planos da paridade e 6 sorteados com som): "mudou o áudio de [master, vocal]" e "o render.json mudou". Os stems mudos não mudam, como deve ser |
| Propriedade 28, v2 sem flags | passa, como deve ser |
| Propriedade 28, por flag | `F-MUTANTE-VAZA` reprova nos 6 planos que soam, no bus `vocal`. `F-MUTANTE-DECLARA` não reprova em nenhum |

Depois, `git checkout` dos 3 arquivos. O `git diff` de `Sources/` ficou vazio antes do commit da 33.3.

## 6. Suíte inteira

Uma vez, depois de todo o código, no commit `77e8094`: `swift build --disable-sandbox` e depois `TMPDIR=/Users/thiagosouza/remix-llm/.build/tmp swift test --disable-sandbox` em `macos/RemixStudio`, das 16:25:04 às 16:39:33. Antes, `memory_pressure` dava 56% livre, e nenhum outro `swift` rodava. Log: `.build/tmp/r8/suite.log`.

| Alvo | Testes | Suítes | Tempo | Falhas |
|---|---|---|---|---|
| `RemixMotorTests` | 247 | 62 | 663,2 s | 0 |
| `RemixCoreTests` | 200 | 40 | 202,5 s | 0 |

- Rodaram de verdade 430 testes. Os 17 pulados são das mesmas 6 suítes ligadas por variável da Fase 7 (`REMIX_AUDICAO`, `REMIX_TESTES_LENTOS` (2), `REMIX_MEDIR`, `REMIX_TESTE_GEMINI` e `REMIX_Q1_PARTE2`).
- Testes novos: 14 no motor (`FlagsDoMotorTests` 10, `PerfilV1Tests` 2, um deles com 8 casos, `IsolamentoDasFlagsTests` 2) e 7 no núcleo (`PerfisTests` 6 e `perfilDoJob`).
- Tempo das suítes novas, com as outras em paralelo: Propriedade 27 em 395 s, Propriedade 28 em 182 s, 33.1 em 40 s.
- Nenhum `.skip`, nenhum `.disabled`, nenhuma tolerância mexida.

## 7. Itens protegidos

SHA-256 de cada arquivo às 15:52, antes de qualquer mudança, e às 16:42, depois da suíte (`antes-*` e `depois-*` em `.build/tmp/r8/`):

| Item | Resultado |
|---|---|
| `~/Library/Application Support/RemixStudio/` (projetos, as 11 sessões A/B, pesos) | 167 arquivos, iguais |
| `.stems/` | 337 arquivos, iguais |
| `exemplos/` | 7 arquivos, iguais |
| `.env` | só tamanho, data e inode (68 bytes, 27/11 21:49, inode 31606801), sem ler o conteúdo |

Os testes novos usam só a música sintética, num repositório temporário. Nenhum toca projeto, plano ou sessão do app.

## 8. Trava de build

Peguei a trava antes de cada `swift build` ou `swift test`, com o dono "R8 Q2 33.1-33.4 (item `it_7f46e4fb`, sess_80748cfb)" e a hora, e soltei logo depois, com `rm -f` do `dono` e `rmdir`. Pegas às 15:56, 16:00, 16:05, 16:10, 16:14 (até o fim do mutante, 16:24) e 16:24:59 (a suíte). A última foi solta às 16:41:58. Nenhuma vez a pasta já existia.

## 9. O que li e como usei

| Fonte | Ponto | O que fiz |
|---|---|---|
| `q1-fecho-315-relatorio.md`, seção 6 | I'm your girl right: 181,42 BPM na análise, 164 nos planos | nada a fazer nas 33.1 a 33.4: não mexi em planos, versões, sessões nem rótulos, e nenhum teste meu usa essa música. A regra do rótulo com o BPM do plano vale para as sessões da onda 67 |
| revisão, D2 | dividir a chat 1 | fiz só 33.1 a 33.4 |
| revisão, D3 | flags da 34 em fila | fora do meu escopo; não toquei na 34 |
| revisão, B1 | portão "a validar" só avisa | nada nas 33.1 a 33.4 lê `limiares.json` ou portões. O B1 vale para a 33.6, que é da próxima chat |

## 10. Decisões e desvios do texto

1. **Catálogo vazio.** As flags são da 34 e da 36. Sem uma flag real, o caminho de uma flag ligada num render de verdade ainda não rodou. A resolução foi testada num catálogo sintético, e as propriedades, com mutantes.
2. **Flag desconhecida no v1.** O requisito 36.1 diz que o v1 ignora "qualquer lista de flags"; o 36.5 diz que flag desconhecida é erro, "nunca ignorada em silêncio". Escolhi erro nos dois perfis. "Qualquer lista" ficou como qualquer lista de flags do catálogo.
3. **`render.json` sempre com perfil.** Assim o v1 com flags e o render sem perfil dão o mesmo `render.json` byte a byte.
4. **ABI 4.** Função nova e formato novo do `render.json`. O teste da 30.3 que conferia `abi == 3` passou a conferir 4 (`MetricasV2Tests.swift`), com o histórico no comentário.
5. **Versão do plano.** Ela guarda as flags efetivas do perfil do job. O pré-requisito de cada flag só o motor confere, no render, e o render guarda o que ele usou. Hoje os dois coincidem, porque nenhuma flag da Q2 tem pré-requisito.
6. **"perfil e flags no OpcoesDoJob"** virou um campo só, `perfil`, do tipo `PerfilDoMotor`, que tem as flags, como no Componente 12.
7. **Ajustes ▸ Qualidade.** O seletor do perfil padrão aparece travado no v1, porque "fica v1 até a Q5".
8. Não fiz o `PedidoDeSessaoAB` com perfil e flags (Achado 9 da revisão do plano da Q1 e da Q2): preparar A/B não é meu, e a primeira A/B com flag é a 34.3.
9. **Um erro meu, sem efeito:** num laço de shell que lia o tamanho das fixtures, rodei `python3 -c ""` (programa vazio) 8 vezes, por engano. Não rodou código nem leu arquivo. Nenhum teste Swift chama Python.

## 11. Fora do escopo e riscos

- Não fiz: 33.5 a 33.8, as flags da 34, sessões A/B, escutas, mudanças no checkpoint 32 ou na 31.5, nada nos arquivos da UI do editor. Nenhum push.
- Risco: as telas da Saída e de Ajustes ▸ Qualidade nunca foram abertas.
- Risco: a primeira flag real (34.1) vai exercitar pela primeira vez o caminho de uma flag ligada no render. As Propriedades 27 e 28 já a cobrem sem editar os testes.
- Risco: o contexto do pré-requisito tem só o plano e os stems. Uma flag que precise dos detalhes da análise (a F-GRADE-LOCAL, na Q3) vai precisar que o render receba os detalhes primeiro.
- Risco: uma flag salva num projeto e depois tirada do catálogo para o job com "Flag desconhecida". A Saída mostra essa flag para o usuário desligar.
- A suíte do motor ficou mais longa: 663 s, contra 575 s na Fase 7, por causa das Propriedades 27 e 28.
- O Mac ficou na bateria (de 97% a 84%) e não dormiu.

## 12. Como desfazer

Em `/Users/thiagosouza/remix-llm`, do mais novo para o mais velho. O commit de docs deste relatório e do `tasks.md` é o que vem logo depois do `77e8094`; ele não precisa sair para o código voltar.

```bash
git revert --no-edit 77e8094 010a51d 8d67b26 7ebf1ab
```

| Commit | O que desfaz |
|---|---|
| `77e8094` | a suíte da Propriedade 28 |
| `010a51d` | a suíte da Propriedade 27 e o apoio `Suporte/ImpressoesDoRender.swift` |
| `8d67b26` | os tipos e as telas da 33.2, o perfil no pipeline, no projeto e na versão do plano |
| `7ebf1ab` | o perfil e as flags no motor, e a ABI volta a 3 |

Os projetos salvos pelo app depois disso podem ter `perfil` e `flags` no `projeto.json`. O código de antes ignora essas chaves.
