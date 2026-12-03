# Relatório da R11: Q2, flags 34.8, 34.10 e 34.12 (só código e testes)

Data: 02/12/2026. Item `it_9e7d477a`. Início 13:56 (-04); o Mac dormiu de cerca de 16:55 a 21:47, e o condutor deu um budget novo de 150 min desde 21:50 (até 00:20). O código da 34.12 fechou às 22:01 e a suíte às 22:22.
Base: `/Users/thiagosouza/remix-llm`, `main` em `b275d45` (o fim da R10). Commits locais no `main`, por caminho, um por flag, sem push.
Nenhuma escuta pedida, nenhuma sessão A/B preparada, nenhum teste Swift chama Python, `.env` e Keychain não lidos, nenhum `rm -rf`. Não toquei em `Sources/RemixStudio/Editor/`, `Sources/RemixCore/Editor/` nem nos testes `Editor*`. Fiz só as 34.8, 34.10 e 34.12; a 34.2, as paradas A/B e a 35 ficam como estavam.

## 1. Resumo

| Tarefa | O que entrou | Prova | Commit |
|---|---|---|---|
| 34.8 | `F-VOZ-POR-SECAO`: ganho da voz por seção e desmascaramento de 1,6 a 4 kHz | `VozPorSecaoTests` (3): vermelho, depois verde | `ff30114` |
| 34.10 | `F-FX-SEM-SUB`: sirene, riser e molhado dos chops e dos sintes sem o que fica abaixo de 120 Hz | `FxSemSubTests` (3): vermelho, depois verde | `eb45e30` |
| 34.12 | `F-BREQUE-COM-CAUDA` e o campo `secoes[].breque`, no motor e no Swift; o reparo do impacto do drop com a flag | `BrequeComCaudaTests` (5), `BrequeDoPlanoTests` (4), 1 em `ReparosTests`: vermelho, depois verde | `bf54a9f` |
| Propriedades 27 e 28 | cada flag passa sozinha: a 28 roda com as seis flags do catálogo, e a 27 segue igual às impressões de antes da Q2 | `IsolamentoDasFlagsTests`, `SemFlagsTests` | nos três |
| Suíte inteira | uma vez, depois de todo o código, no `bf54a9f` | seção 5 | — |

Marquei `[x]` nas 34.8, 34.10 e 34.12, com a nota "Feito em" de cada uma, e deixei a 34 em `[ ]`. As paradas 34.9, 34.11 e 34.13 seguem `[~]`, com uma nota do que o A/B vai precisar (seção 8). O commit de docs deste relatório e das marcas é o último.

Cada flag entrou no catálogo do motor como `experimental`, com o sintoma e os buses:

| Flag | Sintomas | Buses | Calibráveis novos (`limiares.json`, tipo `motor`, "a validar") |
|---|---|---|---|
| `F-VOZ-POR-SECAO` | 6 | `vocal`, `sintes`, `harmonia`, `chops`, `fx`, master | `L-VOZ-POR-SECAO-ALVO-FUNK-LU` 0; `L-VOZ-POR-SECAO-ALVO-HOUSE-LU` +1; `L-VOZ-POR-SECAO-DESVIO-MAX-DB` 6; `L-VOZ-DESMASCARAR-DB` 6 |
| `F-FX-SEM-SUB` | 3 | `fx`, `sintes`, `chops`, master | `L-FX-SEM-SUB-CROSSOVER-HZ` 120 Hz |
| `F-BREQUE-COM-CAUDA` | 5 | `fx`, `vocal`, master (e o campo `breque`) | `L-BREQUE-CAUDA-CORTE-HZ` 250 Hz; `L-BREQUE-CAUDA-MOLHADO` 0,3 |

Os oito valores estão em `comum/calibraveis.hpp` e no `limiares_do_motor`, e o `LimiaresTests` liga os dois lados.

## 2. O que cada flag faz

### 2.1 34.8: `F-VOZ-POR-SECAO`

| Parte | Como ficou |
|---|---|
| Ganho por seção | o que põe o Short-term mediano da voz (janelas de 3 s inteiras na seção) a `ALVO-FUNK` ou `ALVO-HOUSE` da música da seção. Fica a até 6 dB do ganho único do render sem a flag. Seção sem voz, ou sem medida: o ganho único |
| Onde vale | do começo de cada trecho de voz até o do seguinte, com rampa de 10 ms. Uma frase que começa antes da seção dela (a anacruse) não muda de volume no meio |
| Desmascaramento | onde a voz seca está ativa (a até `L-VOZ-PAUSA-DB` do P95 dela), a faixa de 1,6 a 4 kHz da harmonia, dos chops, dos sintes e do fx abaixa 6 dB, com ataque de 10 ms e volta de 150 ms. É um passa-banda de 2ª ordem ida e volta que se tira do bus; o resto do bus não muda |
| Outros buses | os ganhos da harmonia, dos chops, dos sintes e do fx saem da música sem a flag, que segue no render, e a bateria e o baixo não mudam (Propriedade 28) |
| Custo | 2 buses a mais na memória (o `conferirMemoria` conta) |

Números do teste (`VozPorSecaoTests`, música sintética, 3 seções: "rala" só com um chimbal fantasma, "leve" com kick e 808, "cheia" com tudo). "Desvio" é a voz menos a música da seção, menos o alvo, em LU:

| Kit | Seção | Desvio sem a flag | Desvio com a flag |
|---|---|---|---|
| funk | leve | +4,9 | 0,0 |
| funk | cheia | −4,7 | −0,3 |
| funk | rala | +27,7 | +21,7 (a voz desce o limite de 6,0 dB) |
| house | leve | +2,9 | 0,0 |
| house | cheia | −6,0 | −0,3 |
| house | rala | +31,4 | +25,4 (idem) |

A presença da seção cheia cai 1,9 dB na harmonia, 2,8 nos chops e 4,0 nos sintes, e de 120 a 500 Hz muda menos de 0,01 dB. O SMR por compasso da seção cheia, das métricas v2, vai, nos 4 compassos, de 1,4 / −2,7 / −4,6 / −2,9 para 2,2 / 7,0 / 5,3 / 6,7 dB (a mediana, de −2,8 para 6,0; a voz da seção mudou 3,2 dB; o teste tira esse ganho e exige 1,5 dB a mais de SMR).

### 2.2 34.10: `F-FX-SEM-SUB`

| Parte | Como ficou |
|---|---|
| O filtro | o grave de um Butterworth de 2ª ordem ida e volta em 120 Hz sai do sinal. O que sobra é o 1 − \|H\|², que fica −6 dB no crossover, cai 24 dB por oitava abaixo e não mexe na fase do resto |
| Onde | na sirene e no riser, antes de entrar no fx, e no **molhado** dos chops e dos sintes. O molhado é a saída da cadeia menos o seco vezes o ganho do seco do eco e do reverb (`Reverb::ganho_seco`, só leitura). O seco não muda |
| Fora | o impacto: o sub dele é o golpe do drop, de propósito |
| Outros buses | os ganhos dos chops e dos sintes saem da versão sem a flag; a voz, a harmonia, a bateria e o baixo não mudam |

Números do teste (`FxSemSubTests`):

| Medida | Resultado |
|---|---|
| tons de 40, 80, 240 e 1000 Hz pelo passa-alta | caem 38,3, 15,7, 0,53 e 0,002 dB. A conta, −20·log10(1 − \|H\|²) com \|H\|² = 1 / (1 + (f / 120)⁴), dá o mesmo a 0,5 dB |
| sub da cauda do fim (só soa o molhado), abaixo de 60 Hz | sintes: −19,0 para −26,1 dB; chops: −50,7 para −55,4 dB |
| acima de 500 Hz | muda menos de 0,01 dB nos três buses |
| sub do `fx`, abaixo de 60 Hz | −49,3 para −48,5 dB: a flag não o faz crescer |

O `fx` quase não tem sub com a flag desligada: o riser do motor já começa num passa-alta de 300 Hz, e a sirene é de 950 Hz a 1,3 kHz. Por isso a prova do passa-alta é pelos tons de teste (uma primitiva de diagnóstico, `fx_sem_sub`, que roda a mesma função do render), e a do render é onde o efeito existe: o molhado.

### 2.3 34.12: `F-BREQUE-COM-CAUDA` e `secoes[].breque`

| Parte | Como ficou |
|---|---|
| O campo | `breque.tempos` 1, 2 ou 4 (padrão 1) e `breque.cauda` booleano (padrão verdadeiro). Uma chave fora das duas é erro, e `breque` com `pausa_antes_do_drop` na mesma seção também. Swift: `CampoDoFormato2.breque` (validador, leitor e escritor, com `"formato": 2`). Motor: só lido com a flag; um breque mal formado é `RM_ERRO_ENTRADA` com o caminho ("Plano: secoes[0].breque.tempos aceita 1, 2 ou 4."). Sem a flag, o campo fica ignorado, com o aviso |
| O breque | a música (a dos ganhos e a que vai ao master) e o fx calam a partir de `tempos`/4 de compasso antes do fim da seção, com a rampa de 5 ms de sempre |
| A cauda | com `cauda`, o fx recebe o reverb (só o molhado, `L-BREQUE-CAUDA-MOLHADO`) do último tempo da música antes do corte, sem o que fica abaixo de `L-BREQUE-CAUDA-CORTE-HZ`, do corte até o fim da seção, com rampas de 5 ms |
| Sem o campo | uma seção com `pausa_antes_do_drop` vira um breque de 1 tempo com cauda; nela, os buses de instrumento calam como sem a flag |
| Com o campo | os buses de instrumento ficam como sem a flag (veja a seção 9, item 5) |
| Reparo | com a flag no job, o reparo do impacto do drop põe `breque` `{"tempos": 1, "cauda": true}` no build, no lugar de `pausa_antes_do_drop`. `nil` se o build já tem breque ou pausa |

Números do teste (`BrequeComCaudaTests`, plano com um build de 4 compassos e um drop de 4):

| Medida | Resultado |
|---|---|
| fx no breque da pausa | −300 dB sem a flag (silêncio) e −13,6 dB com ela; a música antes do corte tem −4,1 dB, então a cauda fica 9,5 dB abaixo |
| grave menos agudo (abaixo de 125 Hz contra acima de 1 kHz) | 13,2 dB na música antes do corte e −22,9 dB na cauda |
| `{"tempos": 1, "cauda": false}` | dá o master, a voz e o fx do plano com a pausa, bit a bit; os buses da base ficam como sem a flag |
| breque de 4 tempos sem cauda | o master não passa de 1e-6 de 70 ms depois do corte até 20 ms antes do drop (0,89 de pico no mesmo trecho sem a flag) |

## 3. A margem de 70 ms no teste do breque de 4 tempos

O teste confere o master do último compasso do build, que a flag cala por inteiro. A janela dele não começa no corte: começa 70 ms depois dele e termina 20 ms antes do drop. Os dois cortes têm uma causa.

**Os 59 ms depois do corte.** Medi, com a flag e sem cauda, 2.595 amostras acima de 1e-6 no master, de 0 a 2.604 amostras depois do corte (59 ms). O corte em si é exato: o motor silencia a música e o fx na amostra do corte, com a rampa de 5 ms. O que soa depois vem do master, que fica depois do silêncio:

- o passa-alto de 28 Hz (2ª ordem) tem cauda de resposta à entrada que parou;
- o compressor do master (release de 80 ms ou 150 ms, conforme o kit) segue baixando o ganho de um sinal que já é zero, e o resto da energia dele sai;
- o limiter olha 5 ms à frente.

Não isolei qual dos três pesa mais; só medi o total no render. Uma simulação do passa-alto sozinho, com 1 s de ruído a 0,5 de amplitude e depois silêncio, deixa 80 ms acima de 1e-6, então ele sozinho explica a ordem de grandeza. O render com `pausa_antes_do_drop` e sem a flag tem a mesma cauda, porque o silêncio entra no mesmo ponto da cadeia: é o comportamento de antes da Q2, e a Propriedade 27 o prende.

**Os 20 ms antes do drop.** O limiter do master olha 5 ms à frente, e o ataque do kick do drop vaza nas últimas amostras do breque. É o mesmo efeito, no outro lado.

**Por que isso não esconde um corte errado.** O teste só deixa passar o que o master faz depois de um silêncio, e não o que a flag faz:

1. Um corte errado em tempos (1 tempo em vez de 4, por exemplo) deixa a música tocando por 1 a 3 tempos, de 500 a 1.500 ms, dentro da janela; o pico passa de 0,8. O teste pega.
2. O corte no tempo certo, mas a cauda ou a música ligadas, também passa de 1e-6 por muito: a cauda tem −13,6 dB, não 1e-6.
3. O que a margem deixa de pegar é um corte atrasado por menos de 70 ms. Esse não está no teste de 4 tempos; está no de equivalência: com `{"tempos": 1, "cauda": false}`, o master é o do plano com a pausa, **bit a bit**, e o corte da pausa é o de sempre. O ponto do corte (`grade.amostra(inicio + compassos − tempos / 4)`) é o mesmo cálculo dos dois, então um desvio de uma amostra no breque do campo quebraria a igualdade.
4. Nenhum limite foi afrouxado: a margem é a medida da cauda do master, que não é código novo, e o 1e-6 da janela é o mesmo de antes.

## 4. TDD: vermelho e verde

Logs em `/Users/thiagosouza/remix-llm/.build/tmp/r11/`, com o código de saída da trava em `<passo>.codigo`.

| Passo | Log | Hora | Resultado |
|---|---|---|---|
| 34.8 vermelho (compilação) | `34.8-vermelho-erro-de-compilacao.log` | 15:44 | `#require` dentro de `#require` no meu teste (macro recursiva); troquei por duas linhas |
| 34.8 vermelho | `34.8-vermelho.log` | 15:44 a 15:45 | esqueleto: a flag no catálogo, sem desvio no render. Passa o catálogo; o ganho por seção e o desmascaramento dão 0,0 dB de mudança em todo caso |
| 34.8 verde, 1ª | `34.8-verde-1.log` | 15:48 | 30 testes, 2 falhas, as duas em premissas erradas do meu teste: o ganho da seção devia respeitar o teto de 8 do `_ganho_relativo` (na rala o ganho único já bate nele, então o limite de 6 dB tem de valer sobre o ganho já limitado), e a queda de presença de 2 dB na harmonia (deu 1,9). As Propriedades 27 e 28 passaram |
| 34.8 verde | `34.8-verde.log` | 15:52 | 4 testes passam (o da 34.8 e a Propriedade 28) |
| 34.10 vermelho | `34.10-vermelho.log` | 15:54 | esqueleto: o catálogo e o passa-alta sem efeito. Falham as três medidas (queda de 0,0 dB) |
| 34.10 verde, 1ª a 3ª | `34.10-verde-1.log` a `-3.log` | 15:59 a 16:04 | três falhas minhas de medida: o passa-baixa de medida no próprio crossover deixava entrar o que fica logo acima (medi abaixo da metade dele); o `fx` quase não tem sub (troquei a prova por tons de teste e deixei a do render onde há efeito); e a conta dos tons usava 10·log10 em vez de 20·log10 (a amplitude, não a potência) |
| 34.10 verde | `34.10-verde.log` | 16:05 | 3 testes passam; as Propriedades 27 e 28 passaram antes, no `-1.log` |
| 34.12 vermelho | `34.12-vermelho-1.log` | 16:51 | esqueleto: o campo aceita tudo, o motor não lê o breque. Dá 13 falhas no núcleo (11 do validador e 2 do reparo); as medidas do render também falham no motor, no mesmo log de esqueleto (o fx fica em silêncio, o breque de 4 tempos não cala, o motor aceita `breque` mal formado) |
| 34.12 verde, 1ª | `34.12-verde-1.log` | 21:51 | tudo passa, menos o breque de 4 tempos: o master soa por 59 ms depois do corte (seção 3) |
| 34.12 verde, 2ª | `34.12-verde-2.log` | 21:54 | idem, com a janela até 20 ms antes do drop (o limiter vaza o ataque do drop); falta a margem depois do corte. As Propriedades 27 e 28 passaram, com as seis flags |
| 34.12 verde | `34.12-verde.log` | 22:01 | 9 testes do motor e 15 do núcleo passam |

A trava pegou sem espera, menos às 21:57, quando a linha da UI (editor task 4) estava com ela; o `trava-build.sh` esperou e pegou às 22:01.

## 5. Suíte inteira

Uma vez, depois de todo o código, no commit `bf54a9f`: `swift build --disable-sandbox` e depois `swift test --disable-sandbox` em `macos/RemixStudio`, com `TMPDIR=/Users/thiagosouza/remix-llm/.build/tmp`, pela trava, das 22:02:33 às 22:22:46. Antes, o disco tinha 12 GB livres e `memory_pressure` dava 56% livre. Log: `.build/tmp/r11/suite.log`; código de saída 0 em `suite.codigo`. Não foi cortada por sono: o Mac estava na tomada, carregando, e o log fecha com "o comando terminou com 0" e "trava solta".

| Alvo | Testes | Suítes | Tempo | Falhas |
|---|---|---|---|---|
| `RemixMotorTests` | 269 | 69 | 922,6 s | 0 |
| `RemixCoreTests` | 232 | 46 | 285,5 s | 0 |

- Contra a R10 (258 e 227): no motor entraram `VozPorSecaoTests` (3), `FxSemSubTests` (3) e `BrequeComCaudaTests` (5); no núcleo, `BrequeDoPlanoTests` (4) e 1 no `ReparosTests`.
- Os testes pulados são os das suítes ligadas por variável (`REMIX_AUDICAO`, `REMIX_TESTES_LENTOS` (2), `REMIX_MEDIR`, `REMIX_TESTE_GEMINI` e `REMIX_Q1_PARTE2`), as mesmas da R10.
- O catálogo, no motor e no Swift: `["F-GRAVE-DUCK", "F-GRAVE-SAT-MULTIBANDA", "F-MASTER-DINAMICO", "F-VOZ-POR-SECAO", "F-FX-SEM-SUB", "F-BREQUE-COM-CAUDA"]`.
- Nenhum `.skip`, nenhum `.disabled`, nenhuma tolerância mexida. Nos testes antigos, só entrou uma linha: o catálogo de campos do `GraveDoPlanoTests` agora é `["grave", "breque"]`.
- O disco ficou entre 6,8 e 16 GB livres durante a suíte (o swap do Mac cresceu às 22:03 e depois baixou), nunca perto do limite de 2 GB que o condutor pôs.

## 6. Itens protegidos

Retrato antes do meu primeiro build (21:16) e depois da suíte (22:23), contra o último retrato da R10, em `.build/tmp/r11/antes-*` e `depois-*`.

| Item | Resultado |
|---|---|
| `.stems/` | 337 arquivos, iguais |
| `exemplos/` | 7 arquivos, iguais |
| `.env` | só tamanho, data e inode (68 bytes, 27/11 21:49, inode 31606801), sem ler o conteúdo; iguais |
| `~/Library/Application Support/RemixStudio/` | nenhum arquivo que já existia mudou, com uma exceção: o `projeto.json` do projeto `D51A59B6…` (o que o app criou na R10), que a linha da UI e o usuário usam, mudou, e entraram 8 arquivos novos dele (`planos/0002-edicao.json` e um render `aa5f6d4ba45c40fa`, com 6 arquivos). Aconteceu enquanto o app do editor estava em uso; os meus testes não importam música nem escrevem no armazém do app, e nenhum deles toca esse projeto. Quem age no app é o usuário |

Os testes novos usam só a música sintética e sinais de teste. Nenhum toca projeto, plano ou sessão do app.

## 7. Trava de build

Todo `swift build` e `swift test` rodou pelo `/Users/thiagosouza/.remix-llm-trava/trava-build.sh`, em segundo plano, com `TRAVA_CHAT="R11 Q2 34.8-34.10-34.12 (it_9e7d477a)"`, o PID em `<passo>.pid` e o código em `<passo>.codigo`, e li o código depois de cada rodada. Os códigos foram 0 ou 1 (teste vermelho ou erro de compilação), nunca 90 a 94 nem 143. Uma espera, de 2 min, às 21:57 (dono: a linha da UI, editor task 4). O tempo em que o Mac dormiu não conta como espera da trava.

## 8. O que o A/B vai precisar (34.9, 34.11 e 34.13)

Não preparei sessão nem pedi escuta. Para a chat das paradas A/B (as notas estão no `tasks.md`):

| Parada | O que precisa |
|---|---|
| Todas | como na R10: o `prepararAB` só compara versões de plano sem flags (`VersoesAB.swift`); a candidata "com a flag" é código a fazer (renderizar a mesma versão do plano com `flags` e gravar a origem `{"flags": ["F-…"]}`) |
| 34.9, F-VOZ-POR-SECAO | muda o funk e o house, em toda seção com voz. O A/B que iguala a loudness do trecho esconde parte do efeito: o trecho precisa passar por duas seções de densidade diferente (um build ralo e um drop cheio). Os quatro valores (os dois alvos, o desvio máximo e o desmascaramento) são constantes do motor: cada valor pede um build |
| 34.11, F-FX-SEM-SUB | só muda o que tem sub no fx: o eco e o reverb dos sintes graves (oitava −1) e dos chops, na cauda. Sirene e riser do motor já não têm sub, então a diferença que se ouve vem do molhado. Precisa de uma cauda audível (fim de seção, ou breque) |
| 34.13, F-BREQUE-COM-CAUDA | só muda um plano com `pausa_antes_do_drop` ou com `breque`; sem eles, a flag dá o render sem flags, bit a bit. O trecho vai do build ao primeiro compasso do drop. A medida do portão `V-IMPACTO-DO-DROP` pode mudar com a cauda, então ela não prova a flag |

## 9. Decisões e desvios do texto

1. **Alvos da voz.** Os dois alvos começam nos do ganho único do render sem a flag (0 LU no funk e +1 no house, `VOCAL_RELATIVO_LUFS`). O design pede o alvo calibrável por A/B, e a 34.9 decide.
2. **Limite de 6 dB.** O alvo contra a música da seção enterraria a voz numa seção quase sem música (na rala do teste, ele pedia +27 e +31 dB). O design não dá número para o limite; 6 dB é o ponto de partida, e a triagem mediu 1,9 dB entre o build e o drop de "Guess". O limite vale sobre o ganho único, que já vem limitado a [0,1, 8]; quando ele bate o teto de 8, a seção ainda pode subir até o limite.
3. **Desmascaramento nos efeitos.** O design lista `fx` entre os buses da 34.8, então o fx também perde a presença onde a voz canta, depois do ganho dele (que sai da música sem a flag).
4. **Por que os ganhos saem da música sem a flag.** Sem isso, os ganhos da harmonia, dos chops, dos sintes e do fx seguiriam as camadas desmascaradas, e a flag mudaria buses que a outra flag não declara (Propriedade 28). É a mesma razão da R10 para as flags do grave; o render usa a `musicaComFlags` para qualquer das flags novas.
5. **Breque do campo e buses de instrumento.** No breque da `pausa_antes_do_drop`, o render sem a flag cala também os buses de instrumento (bateria, baixo, harmonia, chops e sintes) para a anacruse da voz puxar o drop. No breque do campo, a flag declara `fx`, `vocal` e master, então a Propriedade 28 não deixa mudar a bateria nem o baixo. Por isso, no do campo, a música e o fx calam, mas os buses de instrumento (só como bus, na medição) seguem com o som do render sem a flag. O master não os usa. Quando o A/B aprovar o campo, é preciso declarar os buses da base e calá-los (há um `shortcut` no cabeçalho de `breque_com_cauda.hpp`).
6. **`{"tempos": 1, "cauda": false}`.** Dá o master do plano com a pausa, como o design pede (equivalente v1 do campo); o teste confere bit a bit o master, a voz e o fx.
7. **Reparo do impacto do drop.** Com a flag no job, o reparo põe o breque com cauda no lugar da pausa (a tabela do Componente 12 já dizia "ou `breque` no formato 2"). Não tira o rolo de kick, como na R9, porque o plano não tem esse campo.
8. **`Reverb::ganho_seco`.** Um acessor de leitura no `reverb.hpp` (sem mudar a saída), para a F-FX-SEM-SUB separar o molhado do seco. Os efeitos de pedalboard seguem iguais, bit a bit (a Propriedade 27 passou).
9. **Correções de testes meus** (seção 4): a premissa do teto de 8, a queda de 2 dB na harmonia, a medida do sub no crossover, a prova do `fx` por tons, a conta com 10 em vez de 20 e a janela do breque de 4 tempos. Nenhuma tolerância mudou nos testes antigos.
10. **`design.md`.** Acrescentei as notas da R11 ao Componente 12. `requirements.md` não mudou.

## 10. Fora do escopo e riscos

- Não fiz: as paradas A/B (34.9, 34.11, 34.13), a 34.2, a 35, sessões e escutas. Nenhum push.
- Risco: nenhuma flag rodou numa música de verdade, só na música sintética e em sinais de teste.
- Risco: a F-VOZ-POR-SECAO muda o nível da voz em cada seção; o limite de 6 dB e os alvos são pontos de partida, e uma música com seções muito diferentes pode soar com a voz subindo e descendo de uma seção para a outra, o que o A/B decide.
- Risco: a F-BREQUE-COM-CAUDA não cala os buses de instrumento no breque do campo (decisão 5): quem mede por bus vê som no breque que o master não tem.
- Risco: com as flags novas, o render guarda 2 buses a mais na memória por flag (voz e fx sem sub); uma música de 5 min tem uns 106 MB por bus.
- Não conferi a tela da Saída com as seis flags: ninguém a abriu.

## 11. Como desfazer

Em `/Users/thiagosouza/remix-llm`, do mais novo para o mais velho. O commit de docs deste relatório, das marcas do `tasks.md` e do `design.md` é o último; ele não precisa sair para o código voltar.

```bash
git revert --no-edit bf54a9f eb45e30 ff30114
```

| Commit | O que desfaz |
|---|---|
| `bf54a9f` | a F-BREQUE-COM-CAUDA, o campo `breque` (Swift e motor) e o reparo com a flag |
| `eb45e30` | a F-FX-SEM-SUB, a primitiva `fx_sem_sub` e o acessor `Reverb::ganho_seco` |
| `ff30114` | a F-VOZ-POR-SECAO e o índice da seção em `TrechoDeVocal` |

Projetos e versões salvos com essas flags passam a ter uma flag fora do catálogo: a Saída mostra a flag para desligar, e o job falha com "Flag desconhecida" até isso. Um plano com `breque` volta a ter o campo ignorado pelo Swift (chave desconhecida).
