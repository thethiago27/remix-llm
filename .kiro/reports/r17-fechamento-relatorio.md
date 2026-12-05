# Relatório da R17: fechamento do que é do agente no `tasks.md`

Data: 05/12/2026. Base: `main` em `83166c4`. Commits locais no `main`, um por caminho, sem push.

O pedido foi fechar as tarefas abertas do `tasks.md` e preparar o que só o usuário pode fazer. As respostas do usuário no começo da rodada:
- "I'm your girl right" está certa a 164 BPM.
- As flags do funk usam versões novas do plano funk das regras, sem sirene.
- As sessões pagas do Gemini (41.1 e 41.4) ficam para depois.
- Os commits são locais.

Não chamei o Gemini, não liguei o áudio experimental, não mexi em versões de plano nem em sessões A/B que já existiam e não li o `.env`.

## 1. Resumo

| O quê | Resultado | Commit |
|---|---|---|
| A/B das flags no `prepararAB` (destrava 34.3 a 36.16 e 43.2) | feito, `PreparoABComFlagsTests` (4) | `091f576` |
| Propriedade 29 (34.2) | feita, `FormatoDoPlanoTests` (5) e `SemFlagsTests.planosFormato2ComBreque` | `55a33a5` |
| M4 do v2 (41.3) | medida em Guess; M5 e M6 dependem do usuário | `a76c7d3` |
| Sessões A/B das flags | 13 preparadas no armazém do app; F-TOM-CONFIANCA sem sessão | `a76c7d3`, `6c714b8` |
| Sessões respondidas pelo usuário | 4 de 13: nenhuma flag passou pela regra de decisão | seção 6 |
| Suíte inteira | verde uma vez no `a76c7d3`: motor 308 testes, núcleo 317 | seção 7 |
| `tasks.md` | pais 1, 2 e 30 `[x]`; 34.2 `[x]`; notas R17 nas paradas, na 41.1, 41.3, 41.4 e 43.2 | commit de docs |

## 2. A candidata com flags no `prepararAB`

Antes, o `prepararAB` só fazia renders sem flags, e isso travava as 14 paradas A/B das flags.

**O pedido.** Cada lado do `PedidoDeVersoesAB` leva as próprias flags (`flagsDaLinhaDeBase` e `flagsDaCandidata`, vazias por padrão). A mesma versão do plano pode ir aos dois lados, sem flags contra com a flag.

**Antes de qualquer render:**
- O job confere as flags no catálogo do motor. Uma flag desconhecida dá `Flag desconhecida: X.`
- O job recusa os dois lados iguais: mesma versão do plano e mesmas flags.

**Os renders:**
- A linha de base sem flags reaproveita um render inteiro sem flags que já exista.
- A candidata com flags é renderizada de novo a cada preparo, porque as constantes das flags mudam a cada build.

**As recusas:**
- Se o motor deixa de fora uma flag pedida, a sessão é recusada com os avisos dele (`flagsIgnoradas`).
- Se o trecho sai igual, amostra por amostra, nos dois lados de alguma música, a sessão é recusada e diz em quais músicas (`trechosIguais`). Assim o ouvinte não julga dois estímulos idênticos.

**Os detalhes da análise (Error Scenario 21).** Com flags e sem o v2, o render e o MIDI do job recebem os detalhes da análise, pelo `CacheDeDetalhes`. Antes, F-GRADE-LOCAL, F-BAIXO-ROBUSTO, F-TOM-CONFIANCA e F-AFINACAO-REFERENCIA ficavam de fora no app, com o aviso "a análise não tem os detalhes".

**Os testes.** `PreparoABComFlagsTests` tem 4 testes, rodados no projeto da música de teste com o plano house das regras:

| Teste | O que confere |
|---|---|
| `candidataComFlag` | F-BREQUE-COM-CAUDA: as origens, a linha de base reaproveitada e a candidata renderizada de novo |
| `trechoIgualRecusa` | F-GRAVE-DUCK num plano house sem `grave` recusa a sessão, e nada vai ao armazém |
| `recusasAntesDoRender` | flag desconhecida e lados iguais são recusados sem render |
| `flagsQueLeemOsDetalhes` | as 4 flags que leem os detalhes ficam efetivas, sem aviso de "ignorada", e o `arranjo.mid` sai |

Primeiro vermelho em stubs (4 de 4), depois verde. Três mutantes temporários foram pegos. O M1 rodou sozinho. Os M2 e M3 rodaram numa rodada só, junto com os M4 a M6 da seção 3, e cada falha bate com o teste do seu mutante:

| Mutante | Testes que falharam |
|---|---|
| M1: a candidata renderizada sem flags | `candidataComFlag` e `trechoIgualRecusa` |
| M2: sem a guarda do trecho igual | `trechoIgualRecusa` |
| M3: sem os detalhes no render | `flagsQueLeemOsDetalhes` |

## 3. Propriedade 29 (34.2)

`FormatoDoPlanoTests` tem 5 testes:
- Os 7 planos de `exemplos/` e os 2 da GUI, com `"formato": 2`, dão as validações e a forma normalizada gravadas do Python.
- Planos gerados (400 sementes), com e sem `"formato": 2`, validam e decodificam igual, e o JSON escrito não ganha `"formato"`.
- Os campos nos valores de antes (300 sementes) não mudam a validação nem o resto do plano. Os valores são `grave` compartilhado, e `breque` `{"tempos": 1, "cauda": false}` fora das seções com pausa.
- `breque` com `pausa_antes_do_drop` na mesma seção dá exatamente um erro a mais (200 sementes).

O render sem flags do plano com `breque` é bit a bit o de antes da Q2 (`SemFlagsTests.planosFormato2ComBreque`). O aviso lista cada `breque` ignorado.

Três mutantes temporários foram pegos, aplicados juntos com os M2 e M3 numa rodada só. Falharam os 5 testes do `FormatoDoPlanoTests`:
- M4: o `breque` sem a regra da pausa.
- M5: o leitor sem os campos do formato 2.
- M6: o escritor sempre com `"formato"`.

Depois dos mutantes, as fontes voltaram ao estado limpo: o `git diff` dos arquivos mutados não mostra nada, e não há "MUTANTE R17" nas fontes.

## 4. M4 do v2 (41.3)

`MedicaoV2Tests` (`REMIX_MEDIR=1`) fica no alvo do motor, porque as músicas reais só estão lá. A medição usa "Guess", com as entradas de 27/11, pelo `MotorDasFerramentasNativo` e o `Verificador`:

| Medida | Tempo |
|---|---|
| Prévia de `build_1`+`drop_1` (16 compassos), cache frio | 2,34 s |
| A mesma prévia, cache quente | 1,84 s |
| `verificar_plano` (render inteiro de 84 compassos e o verificador), cache quente | 10,56 s, aprovado |

M5 e M6 dependem do usuário. M5 são os tokens por sessão, que saem das sessões reais da 41.1, não autorizadas nesta rodada. M6 é a concordância dos vereditos de áudio, que pede o áudio experimental da 41.2. Por isso a 41.3 segue `[~]`.

## 5. Sessões A/B das flags no armazém do app

`SessoesDasFlagsTests` (`REMIX_AB_FLAGS=1`, fora da suíte normal) prepara uma sessão de preferência por flag. Cada sessão usa a mesma versão do plano sem flags contra com a flag, 3 repetições e 2 controles. No passo 2, uma sessão de uma música só usa 6 repetições. As sessões que já existiam foram conferidas pelo SHA-256 nas duas rodadas e não mudaram. O armazém foi de 11 para 24 sessões.

Os planos:
- **funk:** versões novas do funk das regras e as cópias sem sirene. Guess v5/v6, Hot & Sexy v6/v7, Danceteria v3/v4, "I'm your girl right" v3/v4.
- **house:** as versões já ouvidas na 31.5. Guess v3, Hot & Sexy v3, Danceteria v1, "I'm your girl right" v1 (a 164 BPM).
- **garage (passo 2, escolha do usuário):** versões novas, com swing 0,2 e chops, sem sirene. Guess v7, Hot & Sexy v8, Danceteria v5, "I'm your girl right" v5.

| Tarefa | Flag | Plano | Sessão | Músicas | Estado |
|---|---|---|---|---|---|
| 34.3 | F-GRAVE-DUCK | funk | `1D437FB9` | 4 | a responder |
| 34.5 | F-GRAVE-SAT-MULTIBANDA | funk | `3261736B` | 4 | a responder |
| 34.7 | F-MASTER-DINAMICO | house | `92EA9672` | 4 | respondida |
| 34.9 | F-VOZ-POR-SECAO | house | `6A0EA8C2` | 4 | respondida |
| 34.11 | F-FX-SEM-SUB | house | `BAF2B318` | 4 | a responder |
| 34.13 | F-BREQUE-COM-CAUDA | funk | `25B66364` | 4 | a responder |
| 36.2 | F-ESTICAR-CONTINUO | house | `13BDB8E7` | 4 | a responder |
| 36.4 | F-ESTICAR-OPCOES | house | `94312A7C` | 4 | respondida |
| 36.6 | F-CHOPS-LIMITE | garage | `B162342E` | 4 | a responder |
| 36.8 | F-SWING-VOCAL | garage | `930DF9BC` | 4 | a responder |
| 36.10 | F-GRADE-LOCAL | house | `EF6EDF0D` | 3 (sem "I'm your girl right", onde o trecho sai igual) | a responder |
| 36.12 | F-BAIXO-ROBUSTO | house | `71D53FEC` | 4 | respondida |
| 36.14 | F-TOM-CONFIANCA | house e garage | nenhuma | o trecho sai igual nas 4 | decisão do usuário |
| 36.16 | F-AFINACAO-REFERENCIA | house | `AF61FA09` | 1 ("I'm your girl right"), 6 repetições | a responder |

Correção do que eu disse na conversa: a F-BREQUE-COM-CAUDA também muda os planos house das regras, que têm `pausa_antes_do_drop` nos builds. A sessão dela usa o funk por decisão do usuário.

## 6. As 4 sessões respondidas (05/12)

O resumo segue a regra do `Resumo.swift`, replicada só para leitura em `.build/tmp/r17/resumos-das-flags.json`. Vitórias e derrotas contam do ponto de vista da candidata, sem os empates. A regra aprova quando o sintoma-alvo melhora com p ≤ 0,05, nenhum outro sintoma piora com p ≤ 0,05 e o ouvinte confirma.

| Flag | Alvo | Geral (V×D) | Sintomas marcados | Consistência | Pela regra |
|---|---|---|---|---|---|
| F-MASTER-DINAMICO | arranjo, voz, grave | 1×11 (p de piora 0,003) | arranjo 0×6 (piora, p = 0,016); grave 2×5; voz 1×5; tempo 0×3; afinação 0×2; artefatos 0×1 | 0,75 | não aprovada; piorou |
| F-VOZ-POR-SECAO | voz | 6×6 | voz 2×0 (p = 0,25); grave 2×0 | 0,25 | não aprovada |
| F-ESTICAR-OPCOES | artefatos | 4×8 (p de piora 0,194) | nenhum | 0,25 | não aprovada |
| F-BAIXO-ROBUSTO | afinação | 7×5 | nenhum | 0 | não aprovada |

Por música, no geral (C = candidata, B = linha de base, nas 3 repetições):
- F-MASTER-DINAMICO: B em todas as repetições de Guess, Hot & Sexy e "I'm your girl right"; Danceteria BCB.
- F-VOZ-POR-SECAO: Guess CCC, e as outras dividem.

As duas últimas sessões foram respondidas em cerca de 3 min para 14 ensaios. Elas leem como "não ouvi diferença", sem nenhum sintoma marcado.

Propostas, que faltam o usuário confirmar:
- F-MASTER-DINAMICO: remover a flag ou mantê-la `experimental`.
- As outras três: manter `experimental`.

Nenhuma muda o catálogo, porque nenhuma foi aprovada. Por isso as paradas seguem `[~]`.

## 7. Suíte inteira

Rodei a suíte uma vez no `a76c7d3`, com `swift test --disable-sandbox --parallel --num-workers 3` pela trava. Código 0:
- Motor: 308 testes em 83 suítes, 728,8 s.
- Núcleo: 317 testes em 62 suítes, 245,3 s.

O `6c714b8` só muda o arquivo de teste do preparo, que fica fora da suíte normal. Ele rodou sozinho, verde. Ao fim da rodada, o disco tinha 7,4 GB livres.

## 8. O que fica com o usuário

1. Confirmar as propostas das 4 sessões respondidas (34.7, 34.9, 36.4 e 36.12).
2. Responder as 9 sessões de flags abertas: 34.3, 34.5, 34.11, 34.13, 36.2, 36.6, 36.8, 36.10 e 36.16.
3. F-TOM-CONFIANCA (36.14): decidir o plano ou o trecho de Guess.
4. Responder os ABX de Guess `68CB9DFE` e `70DED7C5`, que continuam 0 de 8. Eles fecham 25.9, 26, 31.5 e 32.
5. O inventário da 27.3.
6. Autorizar as sessões pagas do Gemini, que fecham 41.1, 41.4, 41.5 e 42.
7. Ligar o áudio experimental, que fecha a 41.2 e o M6.
8. Depois disso: 43.2 a 43.4 e o checkpoint 44.
