# Relatório da R10: Q2, flags 34.1, 34.4 e 34.6 (só código e testes)

Data: 01/12/2026. Início 19:49 (-04). O app do Kiro Crew reiniciou por volta das 21:06, depois da suíte, e cortou meu turno; retomei às 21:08 e fechei por volta das 21:15. Orçamento de 360 min, mais 120 do conductor. Item `it_73665b95`.
Base: `/Users/thiagosouza/remix-llm`, `main` em `8ae12a0` (o fim da R9). Commits locais no `main`, por caminho, um por flag, sem push.
Nenhuma escuta pedida, nenhuma sessão A/B preparada, nenhum teste Swift chama Python, `.env` e Keychain não lidos, nenhum `rm -rf`. Não toquei em `Sources/RemixStudio/Editor/`, `Sources/RemixCore/Editor/` nem nos testes `Editor*`.

## 1. Resumo

| Tarefa | O que entrou | Prova | Commit |
|---|---|---|---|
| 34.1 | `F-GRAVE-DUCK` e o campo `secoes[].grave`, no motor e no Swift; o reparo do grave somado com a flag | `GraveDuckTests` (5), `GraveDoPlanoTests` (4), `ReparosTests` (1 novo): vermelho, depois verde | `05fc47a` |
| 34.4 | `F-GRAVE-SAT-MULTIBANDA`, com a primitiva `grave_sat_multibanda` | `GraveSatMultibandaTests` (3): vermelho, depois verde | `900ac96` |
| 34.6 | `F-MASTER-DINAMICO`, e o `maior_pico()` do limiter | `MasterDinamicoTests` (2): vermelho, depois verde | `1995c30` |
| Propriedades 27 e 28 | cada flag passa sozinha: a 28 roda com as três, e a 27 ganhou o `grave` de verdade | `IsolamentoDasFlagsTests`, `SemFlagsTests` | nos três |
| Suíte inteira | uma vez, depois de todo o código, no `1995c30` | seção 5 | — |

Marquei `[x]` nas 34.1, 34.4 e 34.6, com a nota "Feito em" de cada uma. A 34 segue `[ ]`. As paradas 34.3, 34.5 e 34.7 seguem `[~]`, com uma nota do que o A/B vai precisar (seção 8). A 34.2 segue `[~]` (seção 9, item 11).

Cada flag entrou no catálogo do motor como `experimental`, com o sintoma-alvo e os buses:

| Flag | Sintomas | Buses | Calibráveis novos (`limiares.json`, tipo `motor`, "a validar") |
|---|---|---|---|
| `F-GRAVE-DUCK` | 3 | `baixo`, master | `L-GRAVE-DUCK-PROFUNDIDADE` 0,65; `L-GRAVE-DUCK-RECUPERACAO-S` 0,06 s |
| `F-GRAVE-SAT-MULTIBANDA` | 3 | `bateria`, `baixo`, master | `L-GRAVE-SAT-CROSSOVER-HZ` 120 Hz |
| `F-MASTER-DINAMICO` | 5, 6, 3 | master | `L-MASTER-DINAMICO-REDUCAO-MAX-DB` 3 dB; `L-MASTER-DINAMICO-LUFS-FUNK` −8 LUFS |

Os cinco valores estão em `comum/calibraveis.hpp` e no `limiares_do_motor`, e o `LimiaresTests` liga os dois lados.

## 2. O que cada flag faz

### 2.1 34.1: `F-GRAVE-DUCK` e `secoes[].grave`

| Parte | Como ficou |
|---|---|
| Sem o campo `grave` | o 808 abaixa sob cada kick em todo kit, com 0,65 e 60 ms. São os valores do 808 no house sem flags, que a flag leva ao funk. No funk, o bombeado vem depois da pegada (o Distortion e o passa-baixa do 808). O baixo sintetizado e o slap ficam como sem a flag |
| `grave.dono` | `kick`: o baixo da seção abaixa sob o kick com o `ducking`, ou com a profundidade de sempre dele. `808` e `baixo`: o baixo da seção fica com o sub e só abaixa o `ducking` (sem valor, 0). `compartilhado`: a seção como sem a flag |
| `grave.ducking` | em [0, 1], só com dono kick, 808 ou baixo; vale para o 808 e para o baixo sintetizado |
| Por seção | cada kick usa o `grave` da seção em que cai, e o bombeado dele pode entrar na seção seguinte, como sem a flag |
| Motor | `render/flags/grave_duck.*`. O campo só é lido com a flag ligada; um `grave` mal formado é `RM_ERRO_ENTRADA` com o caminho ("Plano: secoes[1].grave.dono aceita kick, 808, baixo ou compartilhado."). Sem a flag, o campo segue ignorado, com o aviso "Campos do formato 2 ignorados sem a flag F-GRAVE-DUCK: secoes[1].grave." O `rm_catalogo_de_flags` ganhou a chave `"campos"`, sem mudar a ABI |
| Swift | `CampoDoFormato2.grave` no catálogo de campos: o validador, o leitor e o escritor, com `"formato": 2` na frente. Mensagens como "Seção 2 (drop): grave.ducking só vale com grave.dono kick, 808 ou baixo." Uma chave fora de `dono` e `ducking` é erro; um nulo é como ausente |
| Reparo | com a F-GRAVE-DUCK entre as flags do job, o reparo do grave somado põe `{"dono": "kick", "ducking": 1}` na seção e não baixa o 808 (edição: `/secoes/2/grave: ausente -> {"dono": "kick", "ducking": 1}`). Sem a flag, é o de antes. `reparar` e o laço recebem as flags; o pipeline passa as do job |

Números do teste (`GraveDuckTests`, render da música sintética):

| Caso | Medida | Resultado |
|---|---|---|
| funk, kick e 808 no mesmo padrão | 808 abaixo de 120 Hz, nos 50 ms depois do kick | −5,2 dB |
| o mesmo | sub somado (bateria + baixo, abaixo de 120 Hz), nos 50 ms depois do kick | −3,2 dB |
| o mesmo | 808 de 300 a 450 ms depois do kick | −0,03 dB |
| house, dono 808 | 808 sob o kick | +5,0 dB (sem o bombeado de sempre) |
| funk, dono kick e ducking 1 | 808 nos 20 ms depois do kick | −14,9 dB |
| house, baixo sintetizado e dono baixo | baixo sob o kick | +7,8 dB |
| house sem o campo; `compartilhado` em toda seção, no funk e no house | render inteiro | igual ao sem flags, bit a bit |

### 2.2 34.4: `F-GRAVE-SAT-MULTIBANDA`

| Parte | Como ficou |
|---|---|
| Onde | só no funk, na pegada: o Distortion de 9 dB da bateria e o de 6 dB do 808. Fora do funk a pegada não satura, e a flag dá o render sem flags, bit a bit |
| A saturação | o sinal se divide em 120 Hz, com um Butterworth de 2ª ordem ida e volta: as duas bandas somam o sinal de volta, sem fase. Abaixo, o ganho do drive sem saturar. Acima, metade seco e metade saturado, e o que a saturação gera abaixo de 120 Hz sai de novo |
| O resto da pegada | o compressor da bateria, o passa-baixa de 2.500 Hz do 808 e os ganhos de −6 e −4 dB ficam |
| Volume | cada bus sai com a mesma energia da pegada sem a flag, para a flag mudar a saturação e não o volume do grave |
| Teste | a primitiva `grave_sat_multibanda` roda a mesma função do render |

Teste de intermodulação (`GraveSatMultibandaTests`), com 45 e 65 Hz (amplitude 0,4) e 400 Hz (0,3), drive de 6 dB:

| Medida | Sem a flag | Com a flag |
|---|---|---|
| ganho dos tons de 45 e 65 Hz | +2,5 e +2,5 dB (comprimidos) | +5,9 e +5,7 dB (o ganho do drive, 6 dB) |
| maior produto ímpar no sub (5, 25, 85 e 105 Hz), contra o tom de 45 Hz | −22,1 dB | −120,2 dB |
| 3º harmônico do tom de 400 Hz | −39,4 dB | −37,8 dB (a saturação acima do crossover continua) |

No render do funk, a bateria e o baixo mudam, e a energia de cada um fica igual à de sem a flag (diferença abaixo de 10⁻⁴).

### 2.3 34.6: `F-MASTER-DINAMICO`

| Parte | Como ficou |
|---|---|
| Limite da redução | o master normaliza para o alvo e passa pelo limiter. Se o detector do limiter (true peak) viu um pico que pede mais de 3 dB, a normalização baixa a diferença e o limiter roda de novo. A redução nunca passa do limite, e o master pode ficar abaixo do alvo |
| Segunda passada | não há (a compensação de até +4 dB sai) |
| Alvo | o do funk vem de `L-MASTER-DINAMICO-LUFS-FUNK` (−8, o de sempre); o house fica em −10. O `render.json` traz o alvo usado em `lufs_alvo` |
| Limiter | `BrickwallLimiter::maior_pico()` guarda o maior pico que o detector viu; só registra, e a saída não muda |
| Código | `render/flags/master_dinamico.*`; `masterizar` ganhou o parâmetro `dinamico`, e os auxiliares do master ficaram em `master::` |

Redução de ganho medida antes e depois (`MasterDinamicoTests`, `limiter_reducao_db` das métricas v2, P95 por seção):

| Plano | Medida | Sem a flag | Com a flag |
|---|---|---|---|
| funk esparso (kick e 808 no 1º tempo) | redução do limiter | 12,0 dB | 2,9 dB |
| o mesmo | compensação da 2ª passada | 4,0 dB | 0 dB |
| o mesmo | LUFS do master | −17,9 | −15,4 |
| o mesmo plano no house | redução do limiter | 1,3 dB | 0,9 dB |
| o mesmo | LUFS do master | −10,3 | −11,8 |

No funk esparso, o master com a flag fica mais alto, com menos limiter: sem a flag, o limiter e a segunda passada bombeiam o 808 depois de cada kick e tiram loudness. No house, o P95 já ficava abaixo de 3 dB, mas o maior pico passava, então a flag baixou 1,5 dB. Em todos os casos, os buses não mudam.

## 3. Como os outros buses ficam iguais (Propriedade 28)

As flags do grave mudam a bateria ou o baixo. Esses dois entram na base e na música de que saem os ganhos da harmonia, dos chops, dos sintes, dos efeitos e da voz. Se esses ganhos seguissem o grave com a flag, ela mudaria os buses que não declara.

Por isso, com uma flag do grave:

- o render calcula o grave sem as flags, como sempre, e tira dele a base e a música que dão os ganhos;
- o grave com as flags sai de cópias da bateria, do baixo e do 808, feitas antes do bombeado e da pegada;
- a música com as flags recebe os mesmos buses e as mesmas varreduras e pausas da outra (`aplicarEfeitosDeSecao` ganhou `outrasMusicas`), e é ela que vai ao master.

Sem flag do grave, o render é o de antes, bit a bit: a Propriedade 27 passou depois de cada mudança. O custo com as flags do grave é de 4 buses a mais na memória (o `conferirMemoria` conta) e as varreduras de filtro rodando duas vezes nas seções com `filtro_abrindo` ou `filtro_fechando`.

A Propriedade 28 rodou com as três flags (`IsolamentoDasFlagsTests`, 7 planos cada, um com stems mudos). A Propriedade 27 ganhou o campo de verdade: sem flags, o plano formato 2 com `grave` em toda seção dá o render de antes da Q2, e o aviso lista cada `grave` ignorado (`SemFlagsTests.planosFormato2`).

## 4. TDD: vermelho e verde

Logs em `/Users/thiagosouza/remix-llm/.build/tmp/r10/`, com o código de saída da trava em `<passo>.codigo`.

| Passo | Log | Hora | Resultado |
|---|---|---|---|
| 34.1 vermelho | `34.1-vermelho.log` | 20:18 a 20:23 (esperou a trava até 20:22) | esqueleto: a flag no catálogo e o campo com um validador que aceita tudo, sem desvio no render. Falham: o 808 não abaixa (0,0 dB), os donos não mudam nada, o motor aceita `grave` mal formado, o Swift aceita os valores inválidos, o reparo não usa o `grave`. Passam o catálogo e a equivalência com o render sem flags |
| 34.1 verde | `34.1-verde.log` | 20:25 a 20:29 | 24 testes do motor em 6 suítes (com as Propriedades 27 e 28) e 33 do núcleo em 7 (com a Propriedade 33 e o `PipelineTests` do verificador) |
| 34.4 vermelho | `34.4-vermelho.log` | 20:30 | esqueleto: a primitiva com a saturação de sempre, sem desvio no render. Falham a intermodulação (−22 dB) e o render do funk igual |
| 34.4 verde | `34.4-verde.log` | 20:32 a 20:34 | 25 testes do motor em 6 suítes e 7 do núcleo |
| 34.6 vermelho | `34.6-vermelho-erro-de-compilacao.log`, `34.6-vermelho.log` | 20:37 | a primeira rodada não compilou: meu teste usava subscritos que o `JSONValor` não tem no alvo do motor; corrigi o acesso e rodei de novo. Esqueleto: o `masterizar` ignora a flag. Falham a redução (12,0 dB com a flag), a compensação e o master igual |
| 34.6 verde, 1ª | `34.6-verde-1.log` | 20:38 a 20:40 | 27 testes, 2 falhas, as duas em premissas erradas do meu teste (seção 9, item 9). As outras suítes passam |
| 34.6 verde | `34.6-verde.log` | 20:41 | 2 testes passam |

## 5. Suíte inteira

Uma vez, depois de todo o código, no commit `1995c30`: `swift build --disable-sandbox` e depois `swift test --disable-sandbox` em `macos/RemixStudio`, com `TMPDIR=/Users/thiagosouza/remix-llm/.build/tmp`, pela trava, das 20:42:20 às 21:04:12. Antes, `memory_pressure` dava 53% livre, e a trava estava livre. Log: `.build/tmp/r10/suite.log`; código de saída 0 em `suite.codigo`.

O app do Kiro Crew reiniciou depois do fim da suíte (21:04:12) e do retrato das 21:05:27. Ao retomar, às 21:08, conferi: o `HEAD` segue em `1995c30`, o commit da suíte (`suite.commit`); o PID da trava (92154) não existe mais; `suite.codigo` é 0; e o log fecha com "o comando terminou com 0" e "trava solta". Desde então, só mudaram o `tasks.md`, o `design.md` e este relatório. Por isso não rodei a suíte de novo: seria a segunda vez, e o pedido é uma vez só, depois de todo o código.

| Alvo | Testes | Suítes | Tempo | Falhas |
|---|---|---|---|---|
| `RemixMotorTests` | 258 | 66 | 935,5 s | 0 |
| `RemixCoreTests` | 227 | 45 | 371,8 s | 0 |

- Rodaram de verdade 468 testes. Os 17 pulados são das 6 suítes ligadas por variável (`REMIX_AUDICAO`, `REMIX_TESTES_LENTOS` (2), `REMIX_MEDIR`, `REMIX_TESTE_GEMINI` e `REMIX_Q1_PARTE2`), a mesma lista do log da R9 (o relatório da R9 contou 16; o log dela tem as mesmas 17 linhas).
- Contra a R9 (248 e 222): no motor entraram `GraveDuckTests` (5), `GraveSatMultibandaTests` (3) e `MasterDinamicoTests` (2); no núcleo, `GraveDoPlanoTests` (4) e 1 no `ReparosTests`.
- Tempo das suítes das flags, com as outras em paralelo: Propriedade 27 em 528 s, Propriedade 28 em 299 s (agora com três flags, antes sem caso), F-GRAVE-DUCK em 77 s, F-GRAVE-SAT-MULTIBANDA em 37 s, F-MASTER-DINAMICO em 35 s.
- O catálogo, no motor e no Swift: `["F-GRAVE-DUCK", "F-GRAVE-SAT-MULTIBANDA", "F-MASTER-DINAMICO"]`.
- O Mac não dormiu: o último acordar no `pmset` é o das 19:14.
- Nenhum `.skip`, nenhum `.disabled`, nenhuma tolerância mexida. Nos testes antigos, só entraram linhas; o `SemFlagsTests` ficou mais estrito (o aviso tem de ser o exato, não mais vazio). Nos testes novos, `ResumoDoRenderDePython` e `comoDoublePython` são um resumo gravado e um leitor de número, que já existiam; nenhum roda Python.

## 6. Itens protegidos

Não tirei o retrato antes do meu primeiro build. Comparei contra o último retrato da R9 (`.build/tmp/r9/depois-da-suite-*`, 19:43, antes do meu início), com os arquivos `durante-a-suite-*` (20:44) e `depois-da-suite-*` (21:05) em `.build/tmp/r10/`.

| Item | Resultado |
|---|---|
| `~/Library/Application Support/RemixStudio/` | os 189 arquivos da R9 seguem iguais, menos o `.DS_Store` da pasta, que o Finder grava. Há 2 arquivos novos, de um projeto que o app criou às 20:58, durante a suíte: `Projetos/D51A59B6…/projeto.json` e `fonte/Rock Music - Charli XCX.mp3`. Os testes não importam música de verdade nem escrevem no armazém do app; pela regra, quem age no app é o usuário. O `projeto.json` dele mudou de novo às 21:11:10, sem teste nenhum rodando: é o app em uso |
| `.stems/` | 337 arquivos, iguais aos da R9 |
| `exemplos/` | 7 arquivos, iguais |
| `.env` | só tamanho, data e inode (68 bytes, 27/11 21:49, inode 31606801), sem ler o conteúdo |

Os testes novos usam só a música sintética e sinais de teste. Nenhum toca projeto, plano ou sessão do app.

## 7. Trava de build

Todo `swift build` e `swift test` rodou pelo `/Users/thiagosouza/.remix-llm-trava/trava-build.sh`, em segundo plano, com o PID e o código em `.build/tmp/r10/<passo>.pid` e `.codigo`, e li o código depois de cada rodada. Os códigos foram 0 ou 1 (teste vermelho ou erro de compilação), nunca 90 a 94 nem 143.

Uma espera: às 20:18, a trava estava com a "linha UI, task 1" (pid 79312, desde 20:09:54, `swift test --filter RemixCoreTests`). O script esperou e pegou a trava às 20:22:33; mandei `progress` com o dono na primeira espera.

## 8. O que o A/B vai precisar (34.3, 34.5 e 34.7)

Não preparei sessão nem pedi escuta. Para a chat das paradas A/B:

| Parada | O que precisa |
|---|---|
| Todas | o `prepararAB` (31.2) só compara versões de plano sem flags (`VersoesAB.swift`: "sempre sem flags (o A/B das flags é da Q2)"). A candidata "com a flag" é código a fazer: renderizar a mesma versão do plano com `flags` e gravar a origem `{"flags": ["F-…"]}` |
| 34.3, F-GRAVE-DUCK | a flag só muda o render no funk ou em seções com `grave`. Num plano house sem o campo, ela dá o mesmo render, bit a bit, e um ensaio assim gasta a escuta à toa. As 4 músicas precisam de planos funk, ou de `grave` nas seções. Trechos com kick e 808 juntos (drops). A medida do portão `V-GRAVE-SOMADO` (`grave_soma_menos_808_db`) tende a subir quando o 808 abaixa, então não serve de prova da flag |
| 34.5, F-GRAVE-SAT-MULTIBANDA | também só muda o funk. Trechos com a bateria e o 808 cheios. A energia de cada bus é a de sem a flag, então a diferença é de timbre |
| 34.7, F-MASTER-DINAMICO | muda o funk e o house. O A/B iguala a loudness dos trechos, então julga a dinâmica e o bombeamento. Para decidir o alvo do funk e o limite de 3 dB, é preciso renderizar com mais de um valor; os dois são constantes do motor, ligadas ao `limiares.json` por teste, então cada valor pede um build |

## 9. Decisões e desvios do texto

1. **Ganhos dos outros buses.** Com uma flag do grave, os ganhos da harmonia, dos chops, dos sintes, dos efeitos e da voz saem do render sem a flag (seção 3). Sem isso, a Propriedade 28 não vale, porque esses ganhos dependem da base.
2. **`grave.dono`.** "Dono definido" é kick, 808 ou baixo. `808` e `baixo` dizem o mesmo hoje: o plano tem um timbre de baixo por seção. O `ducking` é o quanto o baixo da seção abaixa sob o kick, para qualquer dono definido: com dono 808 ou baixo, a flag não pode abaixar o kick, porque a bateria não está nos buses dela.
3. **Chaves de `grave`.** Uma chave fora de `dono` e `ducking` é erro, no Swift e no motor. O resto do validador ignora chaves desconhecidas, como o Python; o `grave` é novo e não tem o Python para copiar.
4. **Padrão da F-GRAVE-DUCK.** Começa nos valores do 808 no house (0,65 e 60 ms). Assim, no house sem o campo a flag não muda nada, e no funk o 808 ganha o bombeado que não tinha. O baixo sintetizado só muda com `grave`.
5. **Kick da bateria original.** O bombeado segue só o kick programado, como sem a flag; o kick da bateria original não entra.
6. **Reparo com a flag.** `{"dono": "kick", "ducking": 1}` é a exclusão mútua inteira, num passo só. Com a medida atual do portão, o laço tende a descartar essa rodada, como a do volume (nota da R9).
7. **F-GRAVE-SAT-MULTIBANDA.** "Em paralelo" é metade seco e metade saturado, fixo; só o crossover é calibrável, como pede o texto. A energia de cada bus volta à de sem a flag, para o A/B ouvir a saturação e não o volume. A saturação da própria nota do 808 (`sintese::nota_808`) não muda: é de um tom só, sem intermodulação, e a flag fala da pegada.
8. **F-MASTER-DINAMICO.** O limite vale para a maior redução, no detector do próprio limiter, e não para um percentil: um pico isolado alto baixa o master inteiro. O design não dá número; 3 dB é o ponto de partida. O alvo do funk começa em −8, o de sempre, e a flag também vale no house (o limite e a falta da segunda passada), com o alvo de −10.
9. **Correção de um teste meu.** Na 1ª rodada verde da 34.6, falharam duas premissas minhas sobre o render sem a flag: que o master com o limite ficaria mais baixo (no funk esparso, ficou mais alto, com menos bombeamento) e que o house desse plano não mudaria (o P95 ficava abaixo de 3 dB, mas o maior pico não). Troquei as duas pelo contrato da flag: o LUFS do master não passa do alvo, e a redução, a compensação, o alvo e os buses são conferidos nos dois kits. A redução de 12,0 para 2,9 dB no funk segue no teste. Nenhuma tolerância mudou.
10. **`"campos"` no catálogo do motor.** É uma chave a mais no JSON do `rm_catalogo_de_flags`; a ABI segue 5. Um teste confere que os campos do formato 2 do Swift são os do motor.
11. **34.2.** O pedido a pôs junto das paradas A/B, mas ela é a Propriedade 29, um teste. Não a fiz e deixei uma nota no `tasks.md`.
12. **Design.** Acrescentei ao `design.md` as notas da R10 no Componente 12 (as três flags e os ganhos) e no Modelo 9 (o `grave`). O `requirements.md` não mudou.

## 10. Fora do escopo e riscos

- Não fiz: as paradas A/B, a 34.2, as 34.8 a 34.13, sessões, escutas. Nenhum push.
- Risco: a Saída lista as flags do catálogo; agora aparecem três, com o sintoma e o estado. Ninguém abriu a tela.
- Risco: com as flags do grave, o render usa 4 buses a mais na memória; uma música de 5 min tem uns 106 MB por bus.
- Risco: nenhuma flag rodou numa música de verdade, só na música sintética e em sinais de teste.
- Risco: a F-MASTER-DINAMICO baixa o master inteiro por causa do maior pico; uma música com um pico isolado pode ficar bem abaixo do alvo.
- Achei uma pasta `macos/RemixStudio/indigo/` (um repositório git de outro projeto, criado às 20:03), que não é minha. Não mexi nela nem a comitei. Às 21:11 ela já não existia (a pasta `macos/RemixStudio/` mudou às 20:57); não a apaguei.
- O Mac ficou na bateria de 38% (19:50) a 17% (21:05). Às 21:11 estava na tomada, com 20%, carregando. Não dormiu: o último acordar no `pmset` é o das 19:14.

## 11. Como desfazer

Em `/Users/thiagosouza/remix-llm`, do mais novo para o mais velho. O commit de docs deste relatório, do `tasks.md` e do `design.md` é o último; ele não precisa sair para o código voltar.

```bash
git revert --no-edit 1995c30 900ac96 05fc47a
```

| Commit | O que desfaz |
|---|---|
| `1995c30` | a F-MASTER-DINAMICO, o `maior_pico()` do limiter e o `dinamico` do master |
| `900ac96` | a F-GRAVE-SAT-MULTIBANDA e a primitiva `grave_sat_multibanda` |
| `05fc47a` | a F-GRAVE-DUCK, o campo `grave` no Swift e no motor, o reparo com a flag e os ganhos tirados do render sem a flag |

Projetos e versões salvos com essas flags passam a ter uma flag fora do catálogo: a Saída mostra a flag para desligar, e o job falha com "Flag desconhecida" até isso.
