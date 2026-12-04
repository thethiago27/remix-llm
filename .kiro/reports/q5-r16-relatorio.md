# Relatório da R16: Q5, tarefa 43.1 (só código e teste, sem escuta)

Data: 04/12/2026. Item `it_c25560f8`. Início às 13:51 (-04), com 150 min de budget.
Base: `/Users/thiagosouza/remix-llm`, `main` em `0187d1b` (o fim da R15). Commits locais no `main`, por caminho, sem push.
Fiz só a 43.1. Não fiz as 43.2 a 43.4, que dependem do usuário. Não rodei o Gemini real, não liguei o áudio experimental, não preparei nem toquei em sessões A/B, não abri projetos do app e não rodei `caffeinate`. Não mexi em `.kiro/settings/`, `.impeccable/`, `site/`, `DESIGN.md`, `PRODUCT.md` nem no `design.md`.

## 1. Resumo

| O quê | Resultado | Onde |
|---|---|---|
| Premissa "flags aprovadas" | vazia: as 14 flags do catálogo estão `experimental` | seção 2 |
| Teste | `CombinacaoDeFlagsTests` (2 testes): as aprovadas juntas e o pior caso | `macos/RemixStudio/Tests/RemixMotorTests/CombinacaoDeFlagsTests.swift`, commit `970d8b3` |
| Vermelho | 3 mutantes temporários, 26 falhas; a Propriedade 28 seguiu verde com eles | seção 4 |
| Verde | rodada A (catálogo com 2 flags aprovadas) e a suíte inteira | seções 4 e 5 |
| Propriedade 27 | a base sem flags de cada caso é o render de antes da Q2; `SemFlagsTests` verde na suíte | seções 3 e 5 |
| Suíte inteira | uma vez, no `970d8b3` | seção 5 |

Marquei `[x]` na 43.1, com a nota "Feito em". A 43 segue `[ ]`, e as 43.2 a 43.4 seguem `[~]`.

## 2. A premissa: nenhuma flag está aprovada

A tarefa pede "todas as flags aprovadas ligadas". Hoje esse conjunto é vazio:

- O estado de cada flag vem do catálogo do motor. O padrão é `experimental` (`render/flags/flags.hpp`), e nenhum `registrar_*` de `render/flags/*.cpp` muda o estado.
- As aprovações são os A/B das Q2 e Q3 (34.3, 34.5, 34.7, 34.9, 34.11, 34.13, 36.2, 36.4, 36.6, 36.8, 36.10, 36.12, 36.14 e 36.16). Todas são paradas do usuário e estão `[~]`.

Com o conjunto vazio, o teste ao pé da letra não confere nada e não fica vermelho com mutante.

Há um segundo ponto. Com todas as flags juntas, a união dos buses declarados cobre todos os buses do render. O caso "todas juntas" da Propriedade 28 (`IsolamentoDasFlagsTests.todasJuntas`) não tem bus fora da união para conferir; ele confere tamanho e amostras finitas. A R13 já tinha anotado isso (seção 5 do relatório dela).

Perguntei ao condutor antes de escrever o teste. Às 13:59 ele decidiu pela opção B: o caso literal mais o pior caso. O teste cobre o pior caso de qualquer conjunto que o A/B aprovar.

## 3. O teste

`CombinacaoDeFlagsTests` tem dois testes. Os dois leem o catálogo do motor (`MotorNativo.catalogoDeFlags`), então uma flag nova ou um estado novo entra sem editar o teste.

| Teste | Conjunto | Hoje |
|---|---|---|
| `aprovadasJuntas` | as flags com estado `aprovada` ou `padrao_do_v2`, juntas | vazio: imprime "0 flag(s)" e passa sem render |
| `piorCaso` | para cada bus do render e o MIDI, todas as flags do catálogo que não o declaram, juntas | 8 conjuntos |

Um conjunto aprovado que deixa um bus fora da união está dentro do conjunto desse bus. O conjunto do bus é o maior que o deixa de fora. A F-GRADE-LOCAL (`alteraAnalise`) fica fora da Propriedade 28, mas entra aqui: depois do A/B sozinha, ela pode ser combinada (Requisito 49.4).

Os 8 conjuntos do pior caso, como a rodada A os imprimiu:

| Bus | Flags juntas | Fora da união |
|---|---|---|
| baixo | 9: MASTER-DINAMICO, VOZ-POR-SECAO, FX-SEM-SUB, BREQUE-COM-CAUDA, SWING-VOCAL, CHOPS-LIMITE, ESTICAR-OPCOES, ESTICAR-CONTINUO, GRADE-LOCAL | baixo, midi |
| bateria | 10: GRAVE-DUCK, MASTER-DINAMICO, VOZ-POR-SECAO, FX-SEM-SUB, BREQUE-COM-CAUDA, SWING-VOCAL, CHOPS-LIMITE, BAIXO-ROBUSTO, TOM-CONFIANCA, AFINACAO-REFERENCIA | bateria |
| chops | 6: GRAVE-DUCK, GRAVE-SAT-MULTIBANDA, MASTER-DINAMICO, BREQUE-COM-CAUDA, SWING-VOCAL, BAIXO-ROBUSTO | chops, harmonia, sintes |
| fx | 10: GRAVE-DUCK, GRAVE-SAT-MULTIBANDA, MASTER-DINAMICO, SWING-VOCAL, CHOPS-LIMITE, ESTICAR-OPCOES, ESTICAR-CONTINUO, BAIXO-ROBUSTO, TOM-CONFIANCA, AFINACAO-REFERENCIA | fx |
| harmonia | 10: GRAVE-DUCK, GRAVE-SAT-MULTIBANDA, MASTER-DINAMICO, FX-SEM-SUB, BREQUE-COM-CAUDA, SWING-VOCAL, CHOPS-LIMITE, BAIXO-ROBUSTO, TOM-CONFIANCA, AFINACAO-REFERENCIA | harmonia |
| sintes | 9: GRAVE-DUCK, GRAVE-SAT-MULTIBANDA, MASTER-DINAMICO, BREQUE-COM-CAUDA, SWING-VOCAL, CHOPS-LIMITE, ESTICAR-OPCOES, ESTICAR-CONTINUO, BAIXO-ROBUSTO | sintes |
| vocal | 8: GRAVE-DUCK, GRAVE-SAT-MULTIBANDA, MASTER-DINAMICO, FX-SEM-SUB, CHOPS-LIMITE, BAIXO-ROBUSTO, TOM-CONFIANCA, AFINACAO-REFERENCIA | harmonia, vocal |
| midi | 12: todas menos BAIXO-ROBUSTO e TOM-CONFIANCA | midi (a união cobre todos os buses de áudio, então só o MIDI é conferido) |

O master está na lista de toda flag, então ele nunca fica fora da união.

O que cada conjunto confere, em cada caso:

- todas as flags do conjunto ficam efetivas, na ordem do catálogo;
- os buses fora da união ficam iguais ao render sem flags, bit a bit (o SHA-256 dos floats, como nas Propriedades 27 e 28), e nenhum bus aparece fora da união;
- quando nenhuma flag do conjunto declara `midi`, o MIDI sai igual ao sem flags, byte a byte;
- todo conjunto que renderiza muda algum bus em algum caso. Sem isso, a igualdade valeria à toa.

Os casos são 7, pelo nome com que as impressões de antes da Q2 os gravaram: `completo_house`, `completo_funk` e `regras_funk` (os planos mais curtos da paridade, os mesmos da Propriedade 28) e os planos sorteados 0 e 1 da Propriedade 27, com stems reais e mudos. Os três planos da paridade têm `pausa_antes_do_drop`, então a F-BREQUE-COM-CAUDA age neles.

A base sem flags de cada caso é conferida contra `Tests/Impressoes/render-antes-da-q2.json`: esta é a parte "a Propriedade 27 continua passando" dentro do teste. A suíte da Propriedade 27 (`SemFlagsTests`) também rodou verde na suíte inteira.

Os detalhes da análise são os da Propriedade 28 (`DetalhesDeTeste.quePedemCorrecao`), com uma troca: a grade travada e 20 ms adiantada em todo bloco. Sem bloco travado, a F-GRADE-LOCAL não muda a grade e não seria exercitada.

Custo do pior caso: 56 renders (7 casos, a base e 7 conjuntos com áudio) e 21 exportações MIDI. Sozinho, levou 176,8 s (rodada A); dentro da suíte paralela, 533,2 s. A suíte inteira levou 20 s a mais que a da R15 (16 min 47 s contra 16 min 27 s).

## 4. TDD: vermelho e verde

| Rodada | Código | Resultado | Log |
|---|---|---|---|
| A | o teste, com o catálogo mutado (M3: F-FX-SEM-SUB e F-CHOPS-LIMITE `aprovada`) | verde: aprovadas com 2 flags em 33,7 s, pior caso em 176,8 s (código 0) | `.build/tmp/r16/a-aprovadas.log` |
| B | o teste e a Propriedade 28, com M1, M2 e M3 | vermelho: 26 falhas no teste; a Propriedade 28 verde (código 1) | `.build/tmp/r16/b-mutantes.log` |
| Suíte | tudo desfeito, no `970d8b3` | seção 5 | `.build/tmp/r16/suite.log` |

A verificação "todo conjunto muda algum bus" entrou depois da rodada A e antes da B. A rodada B e a suíte rodaram o teste do commit.

Os mutantes, todos temporários e desfeitos antes do commit (cópias em `.build/tmp/r16/*.orig`; depois, `git diff` vazio e nenhum "MUTANTE R16" nas fontes):

| Mutante | Arquivo | O que faz | Quem pegou |
|---|---|---|---|
| M1 | `render/renderizador.cpp` | com a F-FX-SEM-SUB e a F-CHOPS-LIMITE juntas, o ganho da voz sai da música com as flags, e não da sem flags | aprovadas: vocal em `completo_funk` e no sorteado 1 com stems reais; pior caso, conjunto do vocal: vocal em `completo_funk`, `regras_funk` e no sorteado 1 com stems reais (5 falhas) |
| M2 | `ponte/midi.cpp` | com as duas juntas, o MIDI sobe um semitom | aprovadas: os 7 casos; pior caso, conjuntos do baixo e do MIDI: os 7 casos de cada (21 falhas) |
| M3 | `render/flags/fx_sem_sub.cpp` e `chops_limite.cpp` | as duas flags com estado `aprovada` | faz a parte das aprovadas rodar com 2 flags |

Os dois vazamentos só aparecem com as duas flags juntas. A Propriedade 28 não os vê: cada flag sozinha não liga o mutante, e no caso de todas juntas a voz e o MIDI estão dentro da união. Na rodada B, os dois testes da Propriedade 28 passaram com os mutantes (264,5 s e 58,8 s).

## 5. Suíte inteira

Uma vez, no `970d8b3` (o teste, com os mutantes já desfeitos): `swift test --disable-sandbox --parallel --num-workers 3` em `macos/RemixStudio`, com `TMPDIR=/Users/thiagosouza/remix-llm/.build/tmp` e sem `REMIX_TESTE_GEMINI`, pela trava, das 14:16:24 às 14:33:11 de 04/12. Código de saída 0 em `.build/tmp/r16/suite.codigo`, commit em `suite.commit`, log em `suite.log`.

| Alvo | Testes | Tempo |
|---|---|---|
| `RemixMotorTests` | 306 em 82 suítes (os 304 da R15 e os 2 novos) | 766,3 s |
| `RemixCoreTests` | 307 em 59 suítes (os mesmos da R15) | 232,9 s |

Dentro dela, `CombinacaoDeFlagsTests` passou em 545,1 s, e as aprovadas imprimiram "0 flag(s)". `SemFlagsTests` (Propriedade 27) passou em 426,3 s, e `IsolamentoDasFlagsTests` (Propriedade 28) em 714,4 s. As suítes do Gemini real e as presas a `REMIX_MEDIR`, `REMIX_AUDICAO` e `REMIX_TESTES_LENTOS` ficaram de fora, como nas rodadas anteriores. Nenhum `.skip`, nenhum `.disabled`, nenhuma tolerância mexida, e nenhum teste antigo mudou.

## 6. Limites

- O pior caso não roda cada subconjunto do catálogo (são 2^14). O teste deixa isso num comentário `shortcut`. Quando um A/B aprovar flags, `aprovadasJuntas` roda o conjunto exato.
- A pendência da combinação da R13 segue aberta: com uma flag de esticamento, a voz esticada com a flag troca a voz inteira depois da F-VOZ-POR-SECAO e da F-SWING-VOCAL. A 43.1 não pega isso, porque a voz está dentro da união nesses conjuntos. Fica para o checkpoint 37 e o A/B do conjunto (43.2).
- A verificação "todo conjunto muda algum bus" não foi provada com um mutante.
- A F-GRADE-LOCAL só roda com a grade inteira adiantada 20 ms; o caso de blocos sem trava, com a fase da reta, fica no `GradeLocalTests`.
- Se o usuário aprovar um conjunto que nenhum dos 7 casos exercita, `aprovadasJuntas` falha com "os casos não o exercitam". Aí o certo é acrescentar um caso.

## 7. Trava, disco e arquivos

Todo `swift test` rodou pelo `/Users/thiagosouza/.remix-llm-trava/trava-build.sh`, em segundo plano, com `TRAVA_CHAT=chat-42-1796406671`, `TMPDIR=/Users/thiagosouza/remix-llm/.build/tmp`, o PID em `<rodada>.pid` e o código em `<rodada>.codigo`. Não mandei sinal ao script e não apaguei a trava.

Os códigos foram 0 (rodada A), 1 (rodada B, os mutantes) e 0 (a suíte). Conferi o `df -h` antes de cada rodada: 8,8 GB livres nas três. Durante a suíte, o mínimo que vi foi 5,8 GB (14:17), longe do limite de 2 GB.

Minha saída em `.build/tmp/r16/` são os logs, os códigos, os PIDs e as cópias dos 4 arquivos mutados. Não apaguei nada.

## 8. Commits

| Commit | O quê |
|---|---|
| `970d8b3` | `CombinacaoDeFlagsTests.swift` (só o teste) |
| o commit de docs, o último | este relatório e a 43.1 marcada no `tasks.md` |
