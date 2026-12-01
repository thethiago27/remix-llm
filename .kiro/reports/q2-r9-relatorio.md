# Relatório da R9: Q2, tarefas 33.5 a 33.8, e o motor de perfil único

Data: 01/12/2026. Início 16:44, fim por volta das 19:45 (-04), de 300 min. Item `it_b91afd8b`.
Base: `/Users/thiagosouza/remix-llm`, `main` em `0d16e72` (o fim da R8). Commits locais no `main`, por caminho, um por etapa, sem push.
Nenhuma escuta pedida, nenhuma sessão A/B preparada, nenhum teste Swift chama Python, `.env` e Keychain não lidos. Fiz só as 33.5 a 33.8 e a mudança do usuário; nenhuma flag da 34.

## 1. Resumo

| Etapa | O que entrou | Prova | Commit |
|---|---|---|---|
| Perfil único (pedido do usuário) | o perfil v1 sai do motor, do Swift, do `projeto.json` e da tela; a Propriedade 27 vira "sem flags, o render é o de antes da Q2" | `FlagsDoMotorTests`, `FlagsDoJobTests`, `SemFlagsTests`: vermelho, depois verde | `dcbbdbf` |
| 33.5 | formato 2 do plano como o padrão, com `formato` só igual a 2, o catálogo de campos do formato 2 e o aviso dos campos sem a flag | `Formato2Tests`, `Formato2MotorTests`, `SemFlagsTests.planosFormato2`: vermelho, depois verde | `461abb8` |
| 33.6 | os portões duros e suaves do verificador, com a dívida e o relatório do Modelo 11; os "a validar" só avisam (B1) | `PortoesDoVerificadorTests`, `LimiaresTests`: vermelho, depois verde | `6c42f93` |
| 33.7 | os reparos da tabela do Componente 12, o laço de 2 rodadas, a opção `verificar` e o relatório no Diagnóstico | `ReparosTests`, `PipelineTests` (2 novos, com o motor): vermelho, depois verde | `38c19e3` |
| 33.8 | Propriedade 33 | verde; um mutante quebra as duas partes | `253f543` |
| Suíte inteira | uma vez, depois de todo o código | motor 248 testes, núcleo 222, 0 falhas (seção 8) | — |

Marquei `[x]` nas 33.5 a 33.8 e na 33, com a nota "Feito em" de cada uma, no commit de docs deste relatório.

## 2. As mudanças do usuário durante a R9

O condutor (chat-5) mandou três mudanças no meio da rodada. Fiz as três.

### 2.1 O perfil v1 saiu (16:53)

O pedido: o app não tem público, então o v2 é o padrão e o único perfil. Remover o v1 do motor e do Swift, abrir os projetos antigos sem quebrar, fazer o formato 2 o padrão e pôr a remoção num commit próprio, antes da 33.5, com TDD.

| Parte | Como ficou (`dcbbdbf`) |
|---|---|
| Motor | `"perfil"` no `opcoes_render.json` é `RM_ERRO_ENTRADA`: "opcoes_render.json: 'perfil' saiu; o motor tem um perfil só, e as correções vão em 'flags'." Isso evita que quem ainda pede o v1 receba outro render sem saber. As flags pedidas valem sempre. O `render.json` traz só `flags_efetivas` e `avisos`. A ABI sobe para 5 |
| Swift | `PerfilDoMotor` saiu; `Qualidade/Perfis.swift` virou `Qualidade/Flags.swift`, com `FlagDoMotor.efetivas` e `FlagDoMotor.foraDoCatalogo`. `OpcoesDoJob.flags` e `OpcoesDeRender.flags` no lugar do perfil |
| Disco | o `projeto.json` e a versão do plano não gravam mais `perfil`; o decodificador ignora a chave nos arquivos que a têm. Um render com `"perfil": "v1"` abre como `"v2"` (`RenderDoProjeto.perfilNativo`), sem mudar o arquivo; o do Python continua `"python"`. Nenhuma migração no disco |
| Tela | a Saída só tem a lista de flags; Ajustes ▸ Qualidade não tem mais o perfil padrão |
| A/B | o `prepararAB` usa renders sem flags e grava a origem `{"flags": []}`, que o resumo mostra como "sem flags, plano …". As sessões antigas, com `"perfil": "v1"`, abrem e se descrevem como antes |
| Docs | Overview, D22, Componentes 1, 3, 6, 7, 12 e 13, Modelos 7 e 12, os exemplos, a estratégia de testes, o plano de migração e os Requisitos 31.4, 36, 47.6 e 49.6 |

### 2.2 A linha de base fica (17:00)

O segundo pedido corrigiu o primeiro: a Q2 aprova cada flag por A/B contra o render sem a flag. Então a linha de base é o render sem flags, e a propriedade de paridade fica, renomeada.

- **Propriedade 27, renomeada:** "Sem flags, o render é o de antes da Q2". `SemFlagsTests` (no lugar de `PerfilV1Tests`) roda os mesmos casos da antiga: os 8 planos de teste da paridade e 6 planos sorteados (semente `0x33_03`), 2 deles também com stems mudos. Em cada um, o render sem flags precisa dar, bit a bit, o mesmo master e os mesmos buses, o mesmo `render.json` fora das chaves da Q2 (`perfil`, `flags_efetivas` e `avisos`) e o mesmo `metricas-v2.json` do commit `9c6096b`, o último antes da 33.1.
- **As impressões de antes da Q2** foram gravadas num worktree desse commit (`.build/tmp/r9/pre-q2`), por um teste temporário que nunca entrou no `main` (cópia em `.build/tmp/r9/ImpressoesAntesDaQ2Tests.swift`). Ficam em `macos/RemixStudio/Tests/Impressoes/render-antes-da-q2.json`, com a origem escrita no arquivo.
- **Isso não melhora número nenhum.** As impressões são as do render de antes, e a suíte passou contra elas duas vezes: com o motor da R8, antes da remoção (o que prova que a R8 não mudou o áudio), e depois dela. As Propriedades 6 a 19 e 24, contra o Python, não mudaram, e a paridade com o Python segue provada pelo que a Fase 3 registrou e pela tag `python-referencia`.
- **Propriedade 28:** a comparação é contra o render sem flags. O teste "o v2 sem flags devolve o v1" saiu, porque a Propriedade 27 cobre o render sem flags.
- **Textos:** a 34.3 e as 43.1, 43.2 e 43.4 do `tasks.md` dizem "sem flags contra com a flag", e o design diz o mesmo no ABX, na preferência e na Q5.

### 2.3 A trava de build nova (17:05)

Depois da regra nova, todo `swift build` e `swift test` rodou pelo `/Users/thiagosouza/.remix-llm-trava/trava-build.sh`, em segundo plano, com o PID e o arquivo de código em `.build/tmp/r9/<passo>.pid` e `.codigo`. Ver a seção 10.

### 2.4 Por que o perfil v1 saiu

É decisão do usuário: o app não tem público, então não precisa de um perfil congelado para compatibilidade. Nenhum número foi melhorado para isso, e nenhuma tolerância mudou.

## 3. A dependência do checkpoint 32

No grafo, a Q2 vem depois do checkpoint 32, que segue `[~]`. O usuário liberou a Q2 sem o 32. Por isso ignorei essa dependência. Não mudei o 32, a 31.5 nem o grafo.

## 4. O que cada tarefa fez

### 4.1 33.5: formato 2 do plano, o padrão

| Parte | Como ficou |
|---|---|
| Sem `formato` | o plano já é do formato 2. Os planos de antes não têm campo do formato 2, então validam e decodificam igual: o corpus de 620 casos da validação, as Propriedades 1 a 4 e os planos de `exemplos/` seguem verdes |
| Com `formato` | só o inteiro 2. Validador: "formato deve ser o inteiro 2 (recebi 3); sem 'formato', o plano já é do formato 2." Leitor do Swift e do motor: "Plano: 'formato' só aceita o inteiro 2." |
| Campos do formato 2 | `CampoDoFormato2.catalogo` (`Models/Plano.swift`): nome, flag e validação. Nasce **vazio**, como o catálogo de flags; `grave` entra com a F-GRAVE-DUCK (34.1) e `breque` com a F-BREQUE-COM-CAUDA (34.12) |
| Validador | valida cada campo do catálogo em cada seção que o traz; nulo é como ausente; uma chave fora do catálogo segue ignorada, como no Python |
| Leitor e escritor | o leitor guarda os campos do catálogo em `SecaoDoPlano.camposDoFormato2`, para chegarem ao motor; o escritor os grava depois dos campos de sempre, com `"formato": 2` na frente só quando algum aparece. Sem campo, o JSON escrito é o de sempre |
| Motor | cada flag declara os `camposDoPlano` dela. O render sem a flag avisa, por flag: "Campos do formato 2 ignorados sem a flag F-A: secoes[1].grave, secoes[2].grave." |
| Propriedade 27, 2ª frase | o plano formato 2 de cada plano de teste da paridade, com um campo que nenhuma flag honra, dá o mesmo render bit a bit do commit `9c6096b`, sem aviso |

Como o catálogo é vazio, os casos com campo usam catálogos sintéticos: no Swift, pelo parâmetro interno `camposDoFormato2`; no motor, pelo `rm_diagnostico("resolver_flags")`, que ganhou `"campos"` e `"plano"` e roda a mesma função do render.

### 4.2 33.6: portões do verificador

`Verificador.verificar(_:master:plano:analise:detalhes:limiares:)` é uma função pura sobre as métricas v2 do render, o `SinalDoMaster` (canais, amostras e se todas são finitas) e o plano renderizado.

| Portão | Tipo | Regra | Limiar |
|---|---|---|---|
| `V-NAO-FINITO` | duro | alguma amostra do master é NaN ou infinita | — |
| `V-COMPRIMENTO` | duro | o master não tem a grade do plano (`Grade::amostra`, meio-para-par) mais a cauda de 2,5 s, ou não é estéreo | — |
| `V-PICO` | duro | pico de amostra acima de `L-TETO-DBFS` + `L-PICO-FOLGA-DB` | -1 dBFS + 0,01 dB |
| `V-TRUE-PEAK` | duro | true peak acima de `L-TETO-DBFS` + `L-TRUE-PEAK-MARGEM-DB` | -1 dBFS + 1 dB = 0 dBTP |
| `V-VOZ-AUSENTE` | duro | seção com `vocal` diferente de `nenhum` e o bus vocal nulo ou abaixo de `L-VOZ-MIN-LUFS` | -70 LUFS |
| `V-IMPACTO-DO-DROP` | suave | `impacto.delta_momentary_lu` abaixo do limiar | `L-DROP-IMPACTO-MIN-LU` |
| `V-BUILD-MAIS-ALTO` | suave | Short-term p50 da seção antes do drop menos o do drop acima do limiar | `L-BUILD-MAIOR-QUE-DROP-LU` |
| `V-SMR-DA-VOZ` | suave | fração dos compassos com SMR abaixo de `L-SMR-MIN-DB` acima do limiar (seções com 4 compassos medidos ou mais) | `L-SMR-FRACAO-MAX` |
| `V-GRAVE-SOMADO` | suave | `grave_soma_menos_808_db` acima do limiar | `L-GRAVE-SOMA-MENOS-808-MAX-DB` |
| `V-CHOQUE` | suave | o maior choque da seção acima do limiar | `L-CHOQUE-MAX` |
| `V-EMENDAS` | suave | a queda mediana nas emendas, em módulo, acima do limiar | `L-EMENDA-QUEDA-MAX-DB` |
| `V-ATRASO-DA-GRADE` | suave | o maior atraso dos blocos travados (contraste 2 ou mais) da fonte da seção acima do limiar; só com os detalhes da análise | `L-GRADE-ATRASO-MAX-MS` |

- **B1:** um portão cujo limiar está "a validar" só avisa. Ele entra no relatório com `"situacao": "aviso"`, mas não reprova o render nem conta na dívida. Hoje todos os 8 limiares suaves estão "a validar", então nenhum portão suave reprova até a escuta da 31.5, e o laço de reparo não roda. Os 4 limiares duros novos (`portao_duro`, `L-` como os outros) não estão "a validar".
- **`aprovado`** é verdadeiro se e somente se nenhum portão reprovou.
- **Dívida:** a soma, nos portões suaves que reprovaram, da violação dividida pelo módulo do limiar.
- **Relatório:** o JSON do Modelo 11, com `aprovado`, `divida`, `portoes` (`id`, `tipo`, `secoes` contadas de 1, `valor`, `limiar`, `valor_do_limiar`, `situacao`), `rodadas_de_reparo` e `reparos_aplicados`.
- Um limiar que falta no `limiares.json` é erro, nunca um número padrão.

### 4.3 33.7: reparos e laço de verificação

| Portão | Reparo (`Verificador.reparar`) | Edição |
|---|---|---|
| `V-GRAVE-SOMADO` | o volume do 808 um passo (0,1) abaixo, até 0,2 | `/secoes/2/baixo/volume: 1.2 -> 1.1` |
| `V-CHOQUE` | o baixo que segue a original passa a `graus: [1]` | `/secoes/2/baixo/seguir_original: true -> false; /secoes/2/baixo/graus: [5, 4] -> [1]` |
| `V-SMR-DA-VOZ` | sem `harmonia_original`, ou a sinte mais alta um passo abaixo | `/secoes/1/harmonia_original: true -> false` |
| `V-BUILD-MAIS-ALTO` | tira um efeito do build: sirene, depois riser, depois rolo de caixa | `/secoes/1/fx: -sirene` |
| `V-IMPACTO-DO-DROP` | garante `pausa_antes_do_drop` no build anterior | `/secoes/1/fx: +pausa_antes_do_drop` |

- Nenhum reparo cria seção nem muda `bpm`, `fonte` ou o total de compassos. Uma edição que deixaria o plano inválido não entra. Os portões que só avisam e os duros não pedem reparo.
- **Laço (Algoritmo 10):** `LacoDeVerificacao.executar`, genérico no render. Faz no máximo 2 rodadas (3 renders), descarta a rodada que não reduz estritamente a dívida e para nela. Um portão duro no render que fica vira `ErroDoVerificador.portaoDuro`: "O render reprovou num portão duro (V-VOZ-AUSENTE, seção 2)." (sem a seção nos portões do master inteiro).
- **Pipeline:** com `OpcoesDoJob.verificar` (Saída ▸ "Verificar o render"), só no render inteiro; no preview parcial, o log diz que o verificador não roda. Cada rodada aceita vira uma versão "reparo" (`planejador: "verificador"`, `VersaoDoPlano.reparos`). O render que fica grava o `verificador.json`. No portão duro, o log guarda o plano, as opções e o relatório, e nenhum render novo é registrado.
- **Diagnóstico:** o painel mostra o relatório no lugar de "vazio até a Q2" (`DiagnosticoView`, lido do `verificador.json` pelo `EstudioStore`). A tela compila, mas ninguém a abriu.
- **Teste com o motor:** `PipelineTests.verificacaoComReparo` usa o plano `completo_house` e um limiar de -100 para `V-BUILD-MAIS-ALTO`. A sirene sai do build, a dívida cai e a rodada é aceita, com a versão "reparo".

### 4.4 33.8: Propriedade 33

- 300 casos sorteados para o `verificar`: determinístico, `aprovado` só sem portão reprovado, nenhum portão "a validar" reprovando e nenhum suave marcado sem violação. Houve 1.506 portões reprovados e 1.637 avisos.
- 200 casos para o laço, com renders simulados: no máximo 2 rodadas, só planos válidos e com a mesma estrutura, dívida estritamente menor a cada rodada aceita, e portão duro sempre erro, nunca um render entregue. Houve 125 casos com rodada de reparo, 39 com rodada aceita e 92 com portão duro.

## 5. TDD: vermelho e verde

Logs em `/Users/thiagosouza/remix-llm/.build/tmp/r9/`.

| Passo | Log | Hora | Resultado |
|---|---|---|---|
| Impressões de antes da Q2 | `golden-antes-da-q2.log` | 16:55 a 16:58 | worktree `9c6096b`: 16 casos gravados |
| Remoção do v1, vermelho | `remocao-v1-vermelho.log` | 17:04 a 17:06 | o motor ainda com o perfil: 6 testes do motor falham (perfil no `render.json`, `"v1"` aceito, flags sem perfil não valem, ABI 4), o render antigo lido como `"v1"`; `SemFlagsTests` passa contra o motor da R8 |
| Remoção do v1, verde | `remocao-v1-verde.log`, `remocao-v1-build.log` | 17:07 a 17:13 | 27 testes do motor e 29 do núcleo; o app compila |
| 33.5 vermelho | `33.5-vermelho.log` | 17:22 a 17:26 | esqueleto da API: o leitor não guarda o campo, o escritor não marca o formato, o validador e o motor aceitam `formato: 3`, o aviso dos campos não sai; o áudio não muda |
| 33.5 verde | `33.5-verde.log` | 17:27 a 17:30 | 22 testes do motor e 49 do núcleo (com o corpus da validação, contrato, planos existentes e JSON) |
| 33.6 vermelho | `33.6-vermelho.log` | 17:37 | esqueleto que devolve relatório vazio: 31 falhas; e o `LimiaresTests` pegou meus limiares com prefixo `V-` (o padrão é `L-`), que renomeei |
| 33.6 verde | `33.6-verde.log` | 17:38 | 11 testes em 2 suítes e os 4 do `LimiaresTests` |
| 33.7 vermelho | `33.7-vermelho.log` | 17:50 | esqueleto (sem reparo e sem o erro do portão duro): falham os 4 testes de reparo e os 2 do pipeline. Uma rodada antes travou num índice do meu teste, que troquei por `#require` |
| 33.7 verde | `33.7-verde.log`, `33.7-build.log` | 17:51 a 17:55 | 46 testes em 8 suítes, com o `PipelineTests` inteiro; o app compila |
| 33.8 mutante | `33.8-mutante-vermelho.log` | 17:59 a 18:02 | ver a seção 6 |
| 33.8 verde | `33.8-verde.log` | 18:39 a 18:52 | 14 testes em 3 suítes, rodados nos acordares curtos do Mac (seção 9) |

## 6. Mutantes

Mudanças temporárias, nunca comitadas, nas 33.6 e 33.7 (`33.8-mutante-vermelho.log`):

- o laço aceita a rodada com dívida até 1 acima da anterior;
- o portão suave reprova mesmo com o limiar "a validar".

A Propriedade 33 reprova nas duas partes: 1.637 falhas de "portão a validar reprovou" e 12 de "rodada aceita sem reduzir a dívida". O teste do B1 da 33.6 também reprova. Depois, os arquivos voltaram das cópias, e o `git diff` de `Sources/` ficou vazio antes do commit da 33.8.

## 7. Itens protegidos

SHA-256 de cada arquivo antes da suíte (19:16) e depois dela, contra o último retrato da R8 (16:42, antes do meu primeiro build). Arquivos `antes-da-suite-*` e `depois-da-suite-*` em `.build/tmp/r9/`.

| Item | Resultado |
|---|---|
| `.stems/` | 337 arquivos, iguais aos da R8 |
| `exemplos/` | 7 arquivos, iguais |
| `~/Library/Application Support/RemixStudio/` | nenhum arquivo que já existia mudou. Há 22 arquivos novos de um projeto que o app criou, não os testes: "Projeto 7" (`0EACD06B…`, "Kyoto - Phoebe Bridgers.mp3"), criado às 16:43, com plano do Gemini às 17:11, uma edição às 17:26 e 3 renders até 17:27. Os renders dele já saíram sem `perfil` e com o registro `"v2"`, então o app que os fez rodava o código da R9 |
| `.env` | só tamanho, data e inode (68 bytes, 27/11 21:49, inode 31606801), sem ler o conteúdo |

Os testes novos usam a música sintética em repositórios temporários. Nenhum toca projeto, plano ou sessão do app.

## 8. Suíte inteira

Uma vez, depois de todo o código, no commit `253f543`: `swift build --disable-sandbox` e depois `swift test --disable-sandbox` em `macos/RemixStudio`, com `TMPDIR=/Users/thiagosouza/remix-llm/.build/tmp`, pela trava, das 19:17:04 às 19:42:32. Antes, `memory_pressure` dava 53% livre, e a trava estava livre. Log: `.build/tmp/r9/suite.log`; código de saída 0 em `suite.codigo`.

| Alvo | Testes | Suítes | Tempo | Falhas |
|---|---|---|---|---|
| `RemixMotorTests` | 248 | 63 | 1.114,5 s | 0 |
| `RemixCoreTests` | 222 | 44 | 410,5 s | 0 |

- Rodaram de verdade 454 testes. Os 16 pulados são das 6 suítes ligadas por variável (`REMIX_AUDICAO`, `REMIX_TESTES_LENTOS` (2), `REMIX_MEDIR`, `REMIX_TESTE_GEMINI` e `REMIX_Q1_PARTE2`), as mesmas da R8.
- Contra a R8 (247 e 200): no motor saíram `PerfilV1Tests` (2), um teste de `FlagsDoMotorTests` e um de `IsolamentoDasFlagsTests`, e entraram `SemFlagsTests` (3, um com 8 casos) e `Formato2MotorTests` (2). No núcleo entraram `Formato2Tests` (5), `PortoesDoVerificadorTests` (7, dois com argumentos), `ReparosTests` (5), `VerificadorTests` (2), 2 no `PipelineTests` e 1 no `FlagsDoJobTests`.
- Tempo das suítes novas, com as outras em paralelo: Propriedade 27 em 647 s, formato 2 no motor em 27 s, flags no motor em 37 s, Propriedade 28 em 17 s e Propriedade 33 em 12 s.
- A suíte do motor ficou mais longa (1.114 s, contra 663 s na R8): a Propriedade 27 renderiza 24 planos (os 16 casos e os 8 do formato 2), e a rodada foi na bateria.
- O Mac não dormiu durante a suíte: o último evento do `pmset` é o acordar das 19:14.
- Nenhum `.skip`, nenhum `.disabled`, nenhuma tolerância mexida.


## 9. O Mac dormiu

O Mac, na bateria, dormiu de mais ou menos 18:05 até 19:14. O `pmset -g log` mostra sono de manutenção a partir das 18:23, com acordares curtos (DarkWake) às 18:38, 18:51 e 19:07, e o acordar de verdade às 19:14:19, pela tampa e pelo teclado. A rodada verde da 33.8 só terminou num desses acordares (18:39 a 18:52), e a minha espera pelo resultado passou do tempo. Às 19:15 mandei `question` e parei, como a regra pede. O condutor mandou seguir às 19:16, com o Mac acordado e 58% de bateria. Não rodei `caffeinate`.

## 10. Trava de build

| Período | Como |
|---|---|
| Até 17:06 | à mão, por um script meu (`.build/tmp/r9/trava.sh`) com `mkdir` e o dono |
| Desde 17:07 | `/Users/thiagosouza/.remix-llm-trava/trava-build.sh`, em segundo plano, com `TRAVA_CHAT`, `TRAVA_CODIGO` e o PID guardado; li o código depois de cada rodada. Todas saíram com 0 ou 1 (teste vermelho), nunca 90 a 94 nem 143 |

Um erro meu, sem efeito em ninguém: na primeira versão do meu script, `status=$?` falha no zsh, onde `status` é variável só de leitura. O script parou sem soltar a trava depois das impressões de antes da Q2 (16:58). A trava era minha (dono "R9 … golden antes da Q2"); soltei-a à mão às 16:58 e corrigi o script. Nenhuma vez a trava estava com outra chat.

## 11. O que li e como usei

| Fonte | Ponto | O que fiz |
|---|---|---|
| `q2-r8-relatorio.md` | a 33.5 precisa da 2ª frase da Propriedade 27 | entrou como `SemFlagsTests.planosFormato2`, já no formato da propriedade renomeada |
| revisão do fecho da R5, B1 | portão "a validar" só avisa | regra do verificador (seção 4.2), com teste no bundle de verdade e na Propriedade 33 |
| revisão, D2 | a chat 1 da Q2 não cabia | esta é a chat 2, com 33.5 a 33.8 |
| mensagens do condutor | seção 2 | feitas |

## 12. Decisões e desvios do texto

1. **"perfil" no `opcoes_render.json` é erro**, e não uma chave ignorada: quem ainda pede o v1 recebe a mensagem, em vez de outro render.
2. **Formato 2 como o padrão:** li "padrão" como "sem `formato`, o plano é do formato 2". O escritor segue o Requisito 37.2 (grava `"formato": 2` só quando aparece um campo do formato 2), o que mantém o JSON dos planos de antes igual ao do Python.
3. **Assinatura do verificador:** `verificar` recebe também o `SinalDoMaster` (o NaN e o comprimento não estão nas métricas v2), o plano renderizado já decodificado e os detalhes da análise opcionais, e lança erro se falta um limiar. O design (Componente 12 e Função 14) foi atualizado.
4. **Limiares dos portões duros** novos no `limiares.json`, do tipo `portao_duro`: `L-TETO-DBFS` (-1, do limiter do master), `L-PICO-FOLGA-DB` (0,01), `L-TRUE-PEAK-MARGEM-DB` (1,0) e `L-VOZ-MIN-LUFS` (-70, o gate absoluto do BS.1770). Os 4 renders da linha de base passam neles: pico de -1,0000003 dBFS e true peak de -0,86 a -0,76 dBTP.
5. **O relatório não traz a sugestão de reparo por portão** (o campo `reparo` do exemplo do Modelo 11): os `reparos_aplicados` dizem o que mudou.
6. **Reparos fora do texto da tabela:** o do impacto do drop só garante a pausa, porque o plano não tem um "rolo de kick"; o do choque vale para a seção inteira, porque o plano não tem graus por compasso.
7. **O reparo do grave somado** baixa o 808, mas a medida atual (`grave_soma_menos_808_db`, a soma menos o 808) tende a subir quando o 808 desce. O laço descarta essa rodada. O A/B da 34.3 decide se a linha da tabela ou a medida muda.
8. **O portão do atraso da grade** não roda no pipeline clássico, que ainda não calcula os detalhes da análise.
9. **`verificar` não fica no `projeto.json`**: reabrir o projeto volta com ele desligado.
10. **`EstudioStore.swift`**: 6 linhas, para o painel Diagnóstico ler o `verificador.json`. A R8 evitou esse arquivo; a linha da UI pode ter mudanças nele no branch dela.
11. **Rótulo do lint no Diagnóstico:** a área do lint dizia "vazio até a Q2", mas o lint é a 39.1, da Q4. Corrigi o rótulo junto com a saída da área do verificador.
12. **`requirements.md`**: o pedido citava só o design e as tarefas, mas os Requisitos 36.1 a 36.3, 37.1, 37.4, 37.5, 47.6 e 49.6 contradiziam o código novo. Reescrevi esses critérios e deixei uma nota com a data.

## 13. Fora do escopo e riscos

- Não fiz: as flags da 34, sessões A/B, escutas, mudanças no checkpoint 32 ou na 31.5, nada nos arquivos do editor (`Editor/`). Nenhum push.
- Risco: com todos os limiares suaves "a validar", o verificador hoje só avisa e o laço de reparo não roda fora dos testes. Ele passa a reparar quando a 31.5 validar os limiares.
- Risco: os caminhos de uma edição de reparo inválida e de um campo do formato 2 de verdade ainda não rodaram com dados reais: o catálogo de campos é vazio e nenhum reparo de hoje gera plano inválido. Os testes usam catálogos sintéticos.
- Risco: as telas da Saída, do Diagnóstico e de Ajustes ▸ Qualidade compilam, mas ninguém as abriu.
- Risco: a 34.1 precisa declarar `grave` nos dois catálogos (o `CampoDoFormato2.catalogo` do Swift e os `camposDoPlano` da flag no motor).
- O Mac dormiu uma vez (seção 9).

## 14. Como desfazer

Em `/Users/thiagosouza/remix-llm`, do mais novo para o mais velho. O commit de docs deste relatório e das marcas do `tasks.md` é o último; ele não precisa sair para o código voltar.

```bash
git revert --no-edit 253f543 38c19e3 6c42f93 461abb8 dcbbdbf
```

| Commit | O que desfaz |
|---|---|
| `253f543` | a suíte da Propriedade 33 |
| `38c19e3` | os reparos, o laço, a opção `verificar`, o `verificador.json` e o painel |
| `6c42f93` | os portões e os limiares `portao_duro` |
| `461abb8` | o formato 2 (o `formato`, o catálogo de campos e o aviso) |
| `dcbbdbf` | volta o perfil v1 (ABI 4), o `PerfilV1Tests` e os textos de antes |

Projetos salvos pelo app depois disso não têm `perfil` nas opções nem nas versões, e os renders deles se chamam `"v2"`. O código da R8 lê esses arquivos: sem `perfil`, ele abre no v1.

O worktree das impressões (`.build/tmp/r9/pre-q2`) foi removido no fim da rodada; ele se recria com `git worktree add --detach .build/tmp/r9/pre-q2 9c6096b`.
