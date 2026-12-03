# Relatório da R13: Q3, flags 36.9, 36.11, 36.13 e 36.15 (só código e testes)

Data: 03/12/2026. Item `it_8eb63742`. Início 16:56 (-04), com 360 min de budget; o código fechou às 18:22, e a suíte inteira às 18:51 (na segunda rodada; a primeira foi parada pelo disco, seção 10).
Base: `/Users/thiagosouza/remix-llm`, `main` em `1e6b090` (o fim da R12). Commits locais no `main`, por caminho, um por flag, mais uma correção, sem push.
Nenhuma escuta pedida, nenhuma sessão A/B preparada, nenhum teste Swift chama Python, `.env` e Keychain não lidos, nenhum `rm -rf`. Não toquei em `Sources/RemixStudio/Editor/`, `Sources/RemixCore/Editor/` nem nos testes `Editor*`, nem em `.kiro/settings/`, `.impeccable`, `site/`, `DESIGN.md` ou `PRODUCT.md`. Fiz só as 36.9, 36.11, 36.13 e 36.15; as paradas A/B (36.10, 36.12, 36.14, 36.16) ficam `[~]` com as notas, e a 37 fica como estava.

## 1. Resumo

| Tarefa | O que entrou | Prova | Commit |
|---|---|---|---|
| 36.11 | `F-BAIXO-ROBUSTO`, o MIDI com as flags do render e os detalhes da análise nas opções (ABI 6) | `BaixoRobustoTests` (6, um em S7 de "Guess"): vermelho, depois verde | `ae37168` |
| 36.13 | `F-TOM-CONFIANCA`: a escala dos graus pelas classes presentes quando a margem do tom é baixa | `TomConfiancaTests` (6, um no tom empatado de "Guess"): vermelho, depois verde | `7f6ecb4` |
| 36.9 | `F-GRADE-LOCAL`: a fase da grade por bloco de 8 compassos (`alteraAnalise`) | `GradeLocalTests` (5, um nos compassos 80–97 de "Hot & Sexy"): vermelho, depois verde | `390c9e4` |
| — | correção: as flags do grave (e as harmônicas) com as do esticamento juntas deixavam a bateria vazia | `IsolamentoDasFlagsTests.todasJuntas`: vermelho (o motor lê fora do vetor), depois verde | `14ac6d8` |
| 36.15 | conferida a afinação de referência das 4 músicas: "I'm your girl right" passa do limiar, então `F-AFINACAO-REFERENCIA` entrou | `AfinacaoReferenciaTests` (3) e `AfinacaoDasQuatroMusicasTests` (1): vermelho, depois verde | `55e7b90` |
| Propriedades 27 e 28 | cada flag passa sozinha; a 28 roda as 13 flags sem `alteraAnalise`, cada uma sozinha e todas juntas, com detalhes que pedem correção | `SemFlagsTests`, `IsolamentoDasFlagsTests` | em cada commit |
| Suíte inteira | uma vez, depois de todo o código, no `55e7b90` (a primeira rodada foi parada pelo disco) | seção 8 | — |

Marquei `[x]` nas 36.9, 36.11, 36.13 e 36.15, com a nota "Feito em" de cada uma, e deixei a 36 em `[ ]`. As paradas 36.10, 36.12, 36.14 e 36.16 seguem `[~]`, com uma nota do que o A/B vai precisar (seção 11). O commit de docs deste relatório, das marcas e do `design.md` é o último.

Cada flag entrou no catálogo do motor como `experimental`:

| Flag | Sintomas | Buses | `alteraAnalise` | Calibrável novo (`limiares.json`, tipo `motor`, "a validar") |
|---|---|---|---|---|
| `F-BAIXO-ROBUSTO` | 2 | `baixo`, `midi`, master | não | `L-BAIXO-CONFIANCA-MIN` 0,5 |
| `F-TOM-CONFIANCA` | 2 | `chops`, `sintes`, `baixo`, `midi`, master | não | `L-TOM-MARGEM` 0,05 |
| `F-GRADE-LOCAL` | 1 | `vocal`, `bateria`, `harmonia`, `chops`, `sintes`, `fx`, master | sim | `L-GRADE-LOCAL-CONTRASTE-MIN` 2 |
| `F-AFINACAO-REFERENCIA` | 2 | `baixo`, `sintes`, `chops`, master | não | `L-AFINACAO-REFERENCIA-CENTS` 5 cents |

"midi" na lista quer dizer que a exportação MIDI muda; ele já estava entre os buses conhecidos do teste do catálogo. Os quatro calibráveis estão em `comum/calibraveis.hpp` e no `limiares_do_motor`, e o `LimiaresTests` liga os dois lados. O catálogo tem 14 flags.

## 2. O contrato do MIDI e os detalhes nas opções (ABI 6)

**Decisão do condutor (registrada aqui e no `design.md`):** o `rm_exportar_midi` passa a receber a mesma lista de flags do render, pelo mesmo mecanismo da 33.1, com a ABI incrementada e flag desconhecida como erro; sem flags, o MIDI sai igual ao de antes.

Como ficou:

| Parte | Antes (ABI 5) | Agora (ABI 6) |
|---|---|---|
| Assinatura | `rm_exportar_midi(analise, plano, caminho, erro)` | `rm_exportar_midi(analise, plano, opcoes_json, caminho, erro)`; `opcoes_json` nulo ou vazio vale `{}` |
| Flags do MIDI | nenhuma | "flags" resolvidas pelo mesmo `flags::resolver` do render: flag fora do catálogo e "perfil" são `RM_ERRO_ENTRADA`; a flag sem o pré-requisito fica de fora |
| Detalhes da análise | o render não os recebia | o render e o MIDI aceitam "detalhes", o objeto do `detalhes.json` da mesma análise; outro tipo é `RM_ERRO_ENTRADA`; só as flags que os leem usam |
| Sem flags | — | o MIDI sai igual, byte a byte (o `MIDITests.bytesIguaisAoPython` segue verde), e o render também (Propriedade 27) |
| Swift | `exportarMIDI(analise:plano:destino:)` | `exportarMIDI(analise:plano:destino:flags:detalhes:)`, com os padrões vazios; `OpcoesDeRender.detalhes` |
| Pipeline | o MIDI sem flags | o MIDI com as flags do render |

Os detalhes eram necessários porque as quatro flags leem o Modelo 8 (o segundo estimador do baixo, o tom com a margem, os blocos da grade e a afinação de referência), e o render não tem o stem de baixo. Sem eles, cada flag é desligada com "Flag <id> ignorada: a análise não tem os detalhes." (Error Scenario 21). O `rm_exportar_midi` não devolve JSON, então ele não tem avisos: quem os mostra é o render, que recebe as mesmas flags e os mesmos detalhes.

Só as flags harmônicas mudam o MIDI, porque o render e o MIDI tocam as notas pelas mesmas funções (`resolverNotaBaixo`, `resolverNotasCamada`, e os chops, que ganharam a escala nos dois). A F-GRADE-LOCAL não muda o MIDI (ele não usa a grade da fonte), e a F-AFINACAO-REFERENCIA também não (o MIDI não guarda afinação fora das notas).

## 3. O que cada flag faz

### 3.1 36.11: `F-BAIXO-ROBUSTO`

A análise tira a nota do baixo do croma, que começa em Mi1: um baixo em Dó1 fica abaixo do primeiro bin, e o terceiro harmônico (a quinta) vence. Os detalhes trazem, por compasso, o pYIN do stem de baixo (`alternativo`) e a confiança na nota da análise (`confianca`, a fração dos quadros do compasso nessa classe). Com a flag, num compasso com confiança abaixo de `L-BAIXO-CONFIANCA-MIN` (0,5):

| Caso | Nota do baixo |
|---|---|
| a nota da análise é um harmônico do segundo estimador: a mesma classe, a quinta ou a terça maior acima dele (os harmônicos 1 a 6) | a do segundo estimador, a fundamental |
| sem relação | recua para a tônica ou a quinta do tom em uso: a do segundo estimador ou a da análise, se uma delas for uma das duas, e a tônica no resto |
| compasso sem nota na análise, ou sem medida de confiança | fica como está |

A nota vale para qualquer timbre de baixo (o 808, o sintetizado e o slap leem a mesma), no render e no MIDI. Os detalhes de outra análise (outro número de compassos) desligam a flag com o aviso; uma entrada com outra nota da análise é `RM_ERRO_ENTRADA`.

Números dos testes:

| Caso | Sem a flag | Com a flag |
|---|---|---|
| MIDI, 5 compassos em Dó maior: análise Sol, Mi, Lá, Dó, Sol; segundo estimador Dó, Dó, Si bemol, Fá, Ré; confiança 0, 0,1, 0, 0,9, 0,2 | Sol, Mi, Lá, Dó, Sol | Dó, Dó, Dó, Dó, Sol |
| "Guess", plano de 27/11, drop_2 (16 compassos de S7, 808 que segue o original) | Sol nos 10 compassos em que a análise diz Sol e o pYIN diz Dó | Dó nesses 10; o drop_2 muda em 15 dos 16 compassos; a intro e o verso não mudam |
| render na música sintética, house e funk | — | o baixo e o master mudam; a bateria, a harmonia, os chops, os sintes, a voz e o fx ficam iguais, bit a bit |

### 3.2 36.13: `F-TOM-CONFIANCA`

"Guess" empata Dó maior e Dó menor (0,607 contra 0,601), com Dó# e Si fortes na harmonia, e o plano pôs Dó menor. Com a flag e a margem do tom abaixo de `L-TOM-MARGEM` (0,05), a escala dos graus do tom em uso muda grau a grau: um grau cuja classe não está entre as presentes (as 3 mais fortes da harmonia e as 3 da voz) passa para o mesmo grau do candidato rival (o melhor candidato que não é o tom em uso), quando ele fica a um semitom, está entre as presentes e ainda não é de outro grau. A tônica nunca muda. A escala vale para os graus do baixo, das camadas de sinte (acordes, arpejos e melodias) e dos chops.

| Caso | Escala sem a flag | Com a flag |
|---|---|---|
| detalhes de "Guess", tom Dó menor | Dó Ré Mi♭ Fá Sol Lá♭ Si♭ | Dó Ré Mi♭ Fá Sol Lá♭ **Si** (menor harmônica: o Si é forte na harmonia) |
| detalhes de "Guess", tom Dó maior | Dó Ré Mi Fá Sol Lá Si | Dó Ré Mi Fá Sol **Lá♭** Si (maior harmônica: o Lá♭ é forte na voz) |
| margem 0,1 | — | igual, byte a byte no MIDI |
| plano de "Guess" de 27/11 (Dó menor) | — | 36 dos 102 chops (os do grau 7) trocam Si bemol por Si; as faixas de bateria, baixo e sintes não mudam |

No render, os chops, os sintes, o baixo e o master mudam, e a bateria, a harmonia, a voz e o fx ficam iguais; as duas flags harmônicas juntas não mudam os buses que nenhuma declara. Só "Guess" tem a margem abaixo do limiar entre as quatro músicas (seção 11).

### 3.3 36.9: `F-GRADE-LOCAL`

A grade da análise tem um período e uma fase para a música inteira, e ela deriva (de −7 a +11 ms nos blocos de "Hot & Sexy") ou perde a trava (compassos 80–97, onde está S6, a fonte do drop_3). Com a flag, os inícios dos compassos de cada bloco de 8 andam a fase dele:

| Bloco | Fase |
|---|---|
| travado (contraste de pelo menos `L-GRADE-LOCAL-CONTRASTE-MIN`, 2, o critério da triagem e do portão do atraso da grade) | o atraso medido nos detalhes |
| onde a trava cai | o da reta dos atrasos dos blocos travados (mínimos quadrados pelo compasso do meio de cada bloco), limitado a ±80 ms |
| um só bloco travado na música | todos andam o atraso dele |
| nenhum bloco travado | a grade fica |

A análise refinada entra no render no lugar da de sempre: a voz, a bateria original, a harmonia e os chops são cortados nela, e os ganhos que saem deles mudam. Por isso `alteraAnalise` é verdadeiro e a flag fica fora da Propriedade 28. O render com a flag usa um cache de compassos esticados só dele, porque a chave do cache compartilhado não tem a grade. A primitiva `grade_local` roda a mesma conta.

"Hot & Sexy", com a análise da triagem e os detalhes da linha de base (a mesma análise):

| Compassos | Contraste | Atraso medido | Fase com a flag | Atraso medido de novo na grade refinada |
|---|---|---|---|---|
| 0–7 | 2,24 | −7 ms | −7 ms | 0 ms |
| 8–15 | 7,10 | −6 | −6 | 0 |
| 16–23 | 6,50 | −4 | −4 | 0 |
| 24–31 | 7,55 | −2 | −2 | 0 |
| 32–39 | 7,20 | 0 | 0 | 0 |
| 40–47 | 8,05 | +3 | +3 | 0 |
| 48–55 | 3,23 | +5 | +5 | −1 |
| 56–63 | 3,47 | +6 | +6 | 0 |
| 64–71 | 6,14 | +9 | +9 | 0 |
| 72–79 | 7,18 | +11 | +11 | 0 |
| 80–87 | 1,45 (sem trava) | 0 | +12,9 (reta) | sem trava (1,48) |
| 88–95 | 1,33 (sem trava) | +23 | +14,9 (reta) | sem trava (1,34) |
| 96–97 | 1,41 (sem trava) | −37 | +16,2 (reta) | sem trava (1,37) |

A medida de novo usa o `rm_detalhar_analise` com o stem de bateria e a grade refinada. Nos blocos travados, a bateria fica a até 1 ms da grade (era de −7 a +11 ms). Nos blocos 80–97 a bateria quase some (o RMS do agudo do stem cai para −50 dB nos compassos 80–87, contra cerca de −25 dB nos drops; medido com o `ffmpeg`, fora dos testes), então nenhuma medida trava ali, e a fase deles é uma estimativa pela reta. No render da música sintética, com a grade toda 20 ms adiantada nos detalhes, a voz, a bateria, a harmonia e os chops mudam e o baixo não; o render é determinístico e não suja o cache dos renders sem a flag.

### 3.4 36.15: a afinação de referência das quatro músicas e `F-AFINACAO-REFERENCIA`

A conferência, nos `detalhes.json` da linha de base (`afinacao_cents` é o da voz quando há stem de voz):

| Música | `afinacao_cents` | voz | harmonia | baixo | passa de 5 cents? |
|---|---|---|---|---|---|
| Guess | −0,4 | −0,4 | 2,0 | −1,2 | não |
| Hot & Sexy | 4,2 | 4,2 | 4,4 | 4,8 | não |
| Danceteria | 3,4 | 3,4 | 6,6 | −8,8 | não |
| I'm your girl right | 9,2 | 9,2 | 4,0 | 6,0 | **sim** |

O limiar calibrável é `L-AFINACAO-REFERENCIA-CENTS`, 5 cents: o critério com que a triagem de 28/11 descartou a correção ("menos de 5 cents nas duas"), perto do limiar de discriminação de altura. "I'm your girl right" passa, então a 36.15 implementou a flag, como a segunda linha da tarefa pede.

Com a flag e |`afinacao_cents`| de pelo menos o limiar, as notas do baixo (808, sintetizado e slap), das camadas de sinte e o alvo de cada chop sobem `afinacao_cents` / 100 semitons; abaixo do limiar, a síntese fica em A440 e a flag não muda nada. O kit de bateria, a sirene e o riser ficam de fora (não têm nota), e o MIDI não muda. As funções de síntese do baixo e o `BancoDeSilabas::tocar` ganharam o desvio, que em 0 dá os mesmos bits.

| Medida | Resultado |
|---|---|
| baixo sintetizado em Lá 2, sem desvio | 110,00 Hz |
| o mesmo, com 20 cents | 111,28 Hz (110 · 2^(0,2/12) = 111,28) |
| 808, baixo e slap com desvio 0 contra sem o parâmetro | iguais, bit a bit |
| render com 20 cents | o baixo, os sintes, os chops e o master mudam; a bateria, a harmonia, a voz e o fx ficam iguais |
| render com 3 cents | a flag vale e o render é o sem flags, bit a bit |

## 4. A segunda programação das flags harmônicas (Propriedade 28)

O baixo entra na base, de que saem os ganhos da harmonia, dos chops e dos sintes; os chops e os sintes entram na música de que saem os ganhos do fx e da voz. Se esses ganhos seguissem as notas com as flags, a F-BAIXO-ROBUSTO mudaria a harmonia, que ela não declara.

Por isso, com uma flag harmônica (F-BAIXO-ROBUSTO, F-TOM-CONFIANCA ou F-AFINACAO-REFERENCIA):
- o render programa o baixo, os sintes e os chops como sempre, e tira deles a base, a música e todos os ganhos;
- uma segunda programação toca as mesmas partes com as notas das flags (`programarBaixo`, `programarSinte` e `programarChops` com `comFlags`), com os mesmos ganhos; o baixo e o 808 dela seguem o caminho do grave com as flags da R10 (a pegada do funk e o bombeado do house de sempre), e os sintes e os chops seguem o da F-CHOPS-LIMITE (o tratamento de sempre, a versão com a flag na saída e no master).

## 5. Todas as flags juntas: o erro da combinação e a correção

O condutor pediu as Propriedades 27 e 28 "com cada flag e com todas juntas". A 28 só rodava cada flag sozinha; entrou o caso das flags sem `alteraAnalise` todas ligadas, com os detalhes que pedem correção: o render tem de terminar com todas efetivas, cada bus sai com o tamanho de sempre e amostras finitas, e os buses fora da união dos que elas declaram ficam iguais (hoje a união cobre todos os buses, então essa parte não tem caso).

O primeiro render com as 12 flags de então parou o processo de teste: "libc++ Hardening assertion __n < size() failed: vector[] index out of bounds" (`juntas-vermelho.log`). A causa era da R12: com uma flag do grave (F-GRAVE-DUCK ou F-GRAVE-SAT-MULTIBANDA) e uma do esticamento (F-ESTICAR-OPCOES ou F-ESTICAR-CONTINUO) juntas, o render pulava a montagem da bateria com as flags, e o bus de bateria saía vazio. As flags harmônicas da R13 seguem o caminho do grave, então elas também caíam nisso. A correção (`14ac6d8`) monta a bateria com as flags uma vez só: a programada com a saturação da flag (ou a de sempre) mais o original esticado com a flag (ou o de sempre). Cada flag sozinha dá os mesmos bits de antes (a Propriedade 28 por flag seguiu verde).

Fica uma pendência da combinação, que não corrigi: com uma flag de esticamento, a voz esticada com a flag troca a voz inteira depois da F-VOZ-POR-SECAO e da F-SWING-VOCAL, que perdem o efeito nela. Sozinhas, as duas funcionam. Isso é do checkpoint da Q3 (37), que combina as flags aprovadas.

## 6. TDD: vermelho e verde

Logs em `/Users/thiagosouza/remix-llm/.build/tmp/r13/`, com o código de saída da trava em `<passo>.codigo`. Para o vermelho, como na R12, desliguei o efeito com `false &&` na condição da flag (no render e no MIDI); o catálogo e as primitivas já passam, e o que depende do efeito falha.

| Passo | Log | Resultado |
|---|---|---|
| 36.11 vermelho | `36.11-vermelho.log` (código 1) | 16 falhas: as notas do MIDI, o "a flag com os detalhes muda o MIDI", os 10 compassos de S7 e o render (baixo e master iguais); passam o catálogo, a ABI 6, os erros do contrato e os detalhes de outra análise |
| 36.11 verde | `36.11-verde.log` (código 0) | 37 testes em 7 suítes (com `MIDITests`, `FlagsDoMotorTests`, `LimiaresTests` e `MetricasV2Tests`) |
| 36.11 Propriedades 27 e 28 | `36.11-prop2728.log` (código 0) | 11 flags |
| 36.13 vermelho | `36.13-vermelho.log` (código 1) | 49 falhas: as escalas no MIDI, os chops de "Guess" e o render; passam o catálogo, a margem larga e as duas flags juntas (pelo baixo da F-BAIXO-ROBUSTO) |
| 36.13 verde | `36.13-verde.log` (código 0) | 34 testes em 9 suítes |
| 36.13 Propriedades 27 e 28 | `36.13-prop2728.log` (código 0) | 12 flags |
| 36.9 vermelho | `36.9-vermelho.log` (código 1) | 5 falhas, todas do render (os buses ficam iguais); passam o catálogo, a primitiva `grade_local` e o teste de "Hot & Sexy", que mede a primitiva e não o render |
| 36.9 verde | `36.9-verde.log` (código 0) | 18 testes em 4 suítes |
| 36.9 Propriedade 27 | `36.9-prop27.log` (código 0) | a 28 não inclui a flag (`alteraAnalise`) |
| todas juntas, vermelho | `juntas-vermelho.log` (código 1) | o processo de teste para no assert do libc++ |
| todas juntas, verde | `juntas-verde.log` (código 0) | 1 teste, 68 s |
| correção, Propriedades 27 e 28 | `juntas-prop2728.log` (código 0) | 12 flags, cada uma sozinha e todas juntas |
| 36.15 vermelho | `36.15-vermelho.log` (erro de compilação: o comentário de um `#expect` era `String`, não `Comment`), `36.15-vermelho2.log` (código 1) | 4 falhas, do render; passam o catálogo, a síntese afinada e a conferência das 4 músicas |
| 36.15 verde | `36.15-verde.log` (código 0) | 44 testes em 12 suítes (com `InstrumentosTests`, `SinteseTests`, `ChopsTests` e as outras flags harmônicas) |
| 36.15 Propriedades 27 e 28 | `36.15-prop2728.log` (código 0) | 13 flags, cada uma sozinha e todas juntas |

## 7. Os testes com música de verdade

Os três testes com música de verdade não renderizam áudio dela: o de "Guess" (S7 e o tom) olha o MIDI, que sai da análise, do plano e dos detalhes; o de "Hot & Sexy" olha a primitiva `grade_local` e mede de novo a grade com o stem de bateria. As entradas são as da triagem, conferidas pelo SHA-256 dos manifestos: a análise de "Guess" e os stems do Demucs em `qualidade/entradas-2026-11-30/`, a análise de "Hot & Sexy" da triagem, os planos de 27/11 em `qualidade/jobs/` e os `detalhes.json` da linha de base em `qualidade/linha-de-base-v1-2026-11-30/` (que são da mesma análise: as notas do baixo batem compasso a compasso). Cada teste roda só com esses arquivos (`.enabled(if:)`), como os da triagem, e leva menos de 7 s.

## 8. Suíte inteira

Uma vez, depois de todo o código, no commit `55e7b90`: `swift test --disable-sandbox --parallel --num-workers 3` em `macos/RemixStudio`, com `TMPDIR=/Users/thiagosouza/remix-llm/.build/tmp`, pela trava, das 18:27:31 às 18:51:36. Log: `.build/tmp/r13/suite.log`; código de saída 0 em `suite.codigo`; commit em `suite.commit`. A primeira rodada (18:22:17) foi parada às 18:23:18 pelo vigia do disco e não conta: `suite-1-parada.*`, código 143 (seção 10). O `--parallel --num-workers 3` só põe menos testes na memória ao mesmo tempo; os testes são os mesmos.

| Alvo | Testes | Suítes | Tempo | Falhas |
|---|---|---|---|---|
| `RemixMotorTests` | 303 | 81 | 1.186,2 s | 0 |
| `RemixCoreTests` | 232 | 46 | 254,8 s | 0 |

- Contra a R12 (281 e 232): no motor entraram `BaixoRobustoTests` (5) e `BaixoRobustoGuessTests` (1), `TomConfiancaTests` (5) e `TomConfiancaGuessTests` (1), `GradeLocalTests` (4) e `GradeLocalHotSexyTests` (1), `AfinacaoReferenciaTests` (3), `AfinacaoDasQuatroMusicasTests` (1) e o caso de todas as flags juntas da Propriedade 28 (1); o núcleo não mudou.
- O catálogo, no motor e no Swift, tem 14 flags: as dez de antes mais `F-BAIXO-ROBUSTO`, `F-TOM-CONFIANCA`, `F-GRADE-LOCAL` e `F-AFINACAO-REFERENCIA`.
- Os 23 testes pulados são das suítes ligadas por variável (`REMIX_AUDICAO`, `REMIX_TESTES_LENTOS`, `REMIX_MEDIR`, `REMIX_TESTE_GEMINI`, `REMIX_Q1_PARTE2`), as mesmas da R12.
- Nenhum `.skip`, nenhum `.disabled`, nenhuma tolerância mexida. Nos testes antigos mudaram só: a versão da ABI (5 para 6) em `FlagsDoMotorTests` e `MetricasV2Tests`, o `impressao` do suporte (ganhou `detalhes`) e a Propriedade 28 (os detalhes que pedem correção e o caso de todas juntas).
- O disco começou com 7,8 GB livres, desceu a 2,26 GB às 18:29 (o swap chegou a 14 GB), voltou a ficar entre 5,4 e 8,6 GB e terminou com 8,4 GB; nunca abaixo do limite de 2 GB.

## 9. Itens protegidos

Retrato antes do meu primeiro build (17:20) e depois da suíte (18:52), em `.build/tmp/r13/antes-*` e `depois-*` (nome, tamanho e data de cada arquivo).

| Item | Resultado |
|---|---|
| `.stems/` | 337 arquivos, iguais |
| `exemplos/` | 7 arquivos, iguais |
| `.env` | só tamanho, data e inode (68 bytes, inode 31606801), sem ler o conteúdo; iguais |
| `~/Library/Application Support/RemixStudio/` | 205 arquivos, iguais |

Os testes novos leem as entradas da triagem e da linha de base em `.stems/referencias/qualidade/` (só leitura, conferidas pelo SHA-256) e usam a música sintética e sinais de teste. Nenhum importa música nem escreve no armazém do app. Fora dos testes, para escolher os limiares e o método, li os JSON da triagem e da linha de base com o `python3` do sistema (só a biblioteca `json`) e medi o RMS do stem de bateria de "Hot & Sexy" com o `ffmpeg`, os dois só lendo.

## 10. Trava de build e disco

Todo `swift test` rodou pelo `/Users/thiagosouza/.remix-llm-trava/trava-build.sh`, em segundo plano, com `TRAVA_CHAT`, o PID em `<passo>.pid` e o código em `<passo>.codigo`, e li o código depois de cada rodada. Os códigos foram 0 ou 1 (teste vermelho ou erro de compilação), menos a primeira rodada da suíte inteira, que saiu com 143 pela parada do disco (abaixo). Duas rodadas curtas sondaram a opção do paralelismo antes da segunda rodada (`sonda.log`, código 1: "--num-workers must be used with --parallel"; `sonda2.log`, código 0, com `--parallel --num-workers 3`). Sem espera pela trava. O Mac não dormiu (na tomada, 100%).

O disco caiu de 16 para cerca de 8 GB livres durante as rodadas das Propriedades 27 e 28, e o condutor pediu, por volta das 17:48, para conferir o `df -h` antes de cada build e parar a suíte abaixo de 4 GB. A causa é o swap do Mac: ele cresceu de 6 GB para 10 GB nas rodadas e para 14 GB na suíte inteira (`vm.swapusage`), e o espaço volta quando o swap baixa. Um vigia (`vigia-disco.sh`) gravou o espaço livre durante a suíte e, abaixo do limite, mandou TERM ao `trava-build.sh`, que é o protocolo da trava. A primeira rodada da suíte (18:22) foi parada assim às 18:23:18, com 3,6 GB livres (`suite-1-parada.*`, código 143, trava solta). Por volta das 18:24, o condutor mudou o limite para 2 GB e pediu para apagar só a minha saída que não serve mais: apaguei os rascunhos que eu tinha guardado em `r13/salvos-*` (124 KB, já commitados) e mantive os logs de vermelho e verde, que são a prova do TDD; `r12/` é da R12 e ficou. Depois disso, o disco tinha 7,4 GB livres, que informei ao condutor. A segunda rodada rodou com `--parallel --num-workers 3`, para pôr menos testes de uma vez na memória, e com o limite de 2 GB: desceu a 2,26 GB às 18:29, voltou e terminou com 8,4 GB, sem parar.

## 11. O que o A/B vai precisar (36.10, 36.12, 36.14 e 36.16)

Não preparei sessão nem pedi escuta. Em todas, a candidata com flags é código a fazer (o `prepararAB` só faz renders sem flags), e agora também os detalhes da análise: o pipeline e o `prepararAB` ainda não os calculam para o render, então no app as quatro flags ficam desligadas com o aviso. As notas por parada estão no `tasks.md`; em resumo:

| Parada | O que precisa |
|---|---|
| 36.10 F-GRADE-LOCAL, sozinha | os detalhes no render; muda toda seção que corta a fonte, com deslocamentos de poucos ms (de −7 a +16 ms em "Hot & Sexy"); o trecho que mais muda vem de um bloco sem trava (S6, a fonte do drop_3). O portão `V-ATRASO-DA-GRADE` mede na grade que a flag muda, então não prova a flag |
| 36.12 F-BAIXO-ROBUSTO | os detalhes com o baixo (o stem de baixo separado); só muda seções que seguem o baixo original, em compassos de confiança baixa: o drop_2 de "Guess" muda em 15 dos 16 compassos; nas outras, a confiança mediana é 0,49, 0,37 e 0,89 |
| 36.14 F-TOM-CONFIANCA | os detalhes; só muda músicas com a margem abaixo de 0,05, das quatro só "Guess" (os chops do grau 7, de Si bemol para Si) |
| 36.16 F-AFINACAO-REFERENCIA | implementada, então há sessão; só muda "I'm your girl right" (9,2 cents), e a diferença é menor que um décimo de semitom |

Os quatro limiares são constantes do motor: cada valor pede um build. O MIDI muda junto nas duas flags harmônicas.

## 12. Decisões e desvios do texto

1. **O contrato do MIDI** é a decisão do condutor (seção 2). Acrescentei os "detalhes" nas opções do render e do MIDI, que as flags precisam e o design não previa no render. O MIDI não devolve avisos; o render os dá, com as mesmas flags.
2. **F-BAIXO-ROBUSTO em todo timbre.** O design diz "o 808 recua"; a nota corrigida vale para o 808, o baixo sintetizado e o slap, porque os três leem a mesma nota por compasso. O teste de série harmônica usa os harmônicos 1 a 6 (a mesma classe, a quinta e a terça maior). Em "Guess", o compasso 55 vai a Dó# pelo teste (Fá é a terça maior de Dó#), fora de Dó menor; o A/B julga.
3. **F-TOM-CONFIANCA, "as classes presentes".** Os detalhes só trazem as 3 classes mais fortes da harmonia e as 3 da voz, e é com elas que a flag trabalha. O grau só troca para o mesmo grau do candidato rival, a um semitom; um vizinho qualquer que fosse forte não basta (no meu primeiro esboço, o Ré de Dó maior virava Mi bemol, que é a terça de Dó menor, e não a segunda).
4. **F-GRADE-LOCAL, a fase em todo bloco.** O texto diz "fase refinada por bloco onde a trava cai". Apliquei a fase a todo bloco: o atraso medido onde a trava segura e o da reta onde ela cai. Os motivos: (a) só nos blocos sem trava, a grade saltaria na borda (72–79 em 0 ms e 80–87 em +12,9 ms), e a deriva medida da triagem ficaria; (b) o atraso medido é o que o portão do atraso da grade usa; (c) nos compassos 80–97 de "Hot & Sexy" a bateria quase some, nenhuma medida trava a ±80 ms, e uma busca mais larga acharia a subdivisão errada (a triagem conferiu que não há erro de colcheia). Não usei o atraso do grave nem o da voz no lugar do agudo: o grave fica até 27 ms longe do agudo no mesmo bloco, e a voz não trava em nenhum.
5. **F-GRADE-LOCAL, os buses.** Declarei a voz, a bateria, a harmonia, os chops, os sintes, o fx e o master, e não o baixo, que não usa a grade da fonte (o teste confere que ele não muda).
6. **F-AFINACAO-REFERENCIA, o limiar e a implementação.** O plano manda implementar se alguma música passar do limiar calibrável, e não dá o número; 5 cents é o critério da triagem. "I'm your girl right" passa pela voz (9,2); pelos instrumentos ela ficaria entre 4,0 e 6,0. A flag usa o `afinacao_cents` dos detalhes, que é o da voz. Os buses de bateria, sirene e riser ficam de fora porque não têm nota.
7. **A correção das flags juntas** (seção 5) é do código da R12, e entrou porque o pedido de "todas juntas" a expôs e as flags harmônicas caíam no mesmo caminho.
8. **A Propriedade 28 com detalhes.** Para as flags que leem os detalhes não ficarem desligadas, a 28 passa a elas detalhes que pedem correção em todo compasso (`DetalhesDeTeste.quePedemCorrecao`); o render sem flags é o de sempre, sem detalhes.
9. **`design.md`.** Acrescentei o bloco "Flags da Q3 feitas na R13" ao Componente 12, a assinatura nova do `rm_exportar_midi` e uma linha de responsabilidade do Componente 1. `requirements.md` não mudou.

## 13. Fora do escopo e riscos

- Não fiz: as paradas A/B (36.10, 36.12, 36.14, 36.16), a 37, os detalhes no pipeline e no `prepararAB`, sessões, escutas. Nenhum push.
- Risco: nenhuma das quatro flags rodou num render de música de verdade. Em música de verdade, só o MIDI (36.11 e 36.13) e a grade (36.9) foram conferidos, não o áudio.
- Risco: no app, as quatro flags ficam desligadas com o aviso até o pipeline calcular os detalhes para o render.
- Risco: a F-GRADE-LOCAL dá aos blocos sem trava uma fase estimada pela reta, que pode errar se a deriva não for linear, e ela também move os blocos travados.
- Risco: a F-AFINACAO-REFERENCIA confia numa medida que só vê de −10 a +10 cents (60 bins por oitava): um desvio maior aparece dobrado nessa faixa. Em "Danceteria", o baixo dá −8,8 e a harmonia +6,6, o que sugere esse dobramento.
- Risco: as flags harmônicas guardam 2 buses a mais (baixo e 808) e uma cópia das camadas de sinte; numa música de 5 min, uns 106 MB por bus.
- Risco: com uma flag de esticamento, a F-VOZ-POR-SECAO e a F-SWING-VOCAL perdem o efeito na voz (seção 5).
- Não conferi a tela da Saída com as 14 flags: ninguém a abriu.

## 14. Como desfazer

Em `/Users/thiagosouza/remix-llm`, do mais novo para o mais velho. O commit de docs (este relatório, o `tasks.md` e o `design.md`) é o último; ele não precisa sair para o código voltar.

```bash
git revert --no-edit 55e7b90 14ac6d8 390c9e4 7f6ecb4 ae37168
```

| Commit | O que desfaz |
|---|---|
| `55e7b90` | a F-AFINACAO-REFERENCIA e o desvio da síntese |
| `14ac6d8` | a correção das flags juntas e o teste de todas juntas (sem ele, a combinação volta a ler fora do vetor) |
| `390c9e4` | a F-GRADE-LOCAL e a primitiva `grade_local` |
| `7f6ecb4` | a F-TOM-CONFIANCA e a escala nas funções de notas |
| `ae37168` | a F-BAIXO-ROBUSTO, os detalhes nas opções e o MIDI com flags (a ABI volta a 5, no motor e no Swift) |

Projetos e versões salvos com essas flags passam a ter uma flag fora do catálogo: a Saída mostra a flag para desligar, e o job falha com "Flag desconhecida" até isso.
