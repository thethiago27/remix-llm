# Fase 6: correções dos testes da separação (R5c)

Data: de 21:29 do dia 29 a 15:30 do dia 30 de novembro de 2026 (-04). Item `it_055fd572`, orçamento de 240 min e, depois do sono do Mac, mais 90 min a partir das 15:10 do dia 30 (o tempo com o Mac dormindo não conta).
Achados: `revisao-fase6-e-r5a.md`, seção 1 (A1, A2, A3, A4, B1, F6 e H1), com as correções do conductor da `revisao-r5a-e-planos-r5c-r5b.md`, seção 2 (C1 a C8).
Caminhos curtos partem de `macos/RemixStudio/`. Os logs ficam em `/Users/thiagosouza/remix-llm/.build/tmp/r5c/` (fora do git).

## Resumo

| Achado | Teste | Vermelho | Verde | Commit |
|---|---|---|---|---|
| H1 | `SeparacaoEntradasTests/blasPeloNumeroDeSegmentos` | `h1_vermelho.log` | `h1_verde.log`, `h1_vizinhos.log` | `063c7ba` |
| F6 | `LimpezaDaAudicaoTests/soOsArquivosDaFase3` | `f6_vermelho.log` | `f6_verde.log` | `a3dd4fc` |
| E3, F3 e F2 | `CopiaSemSireneTests/daLinhaDeBase` | `e3_vermelho.log` | `e3_verde.log` | `c1468c1` |
| B1 | `b1_conferir.sh` (4 rodadas do `swift test`) | `b1_vermelho_*.log` | `b1_verde_*.log` | `bfcffca` |
| A1 | `ConferenciaDaSeparacaoTests/stemMudoReprova` e `/nenhumaMetaPassaUmStemMudo` | `a1_vermelho.log` | `a1_verde.log` | `c2144a2` |
| A2 | `ConferenciaDaSeparacaoTests/stemComMetadeDoGanhoReprova` | `a2_vermelho.log` | `a2_verde.log` | `e6e84d0` |
| A3 | `SeparacaoComPesosTests/segmentosContraUm` | `a3_vermelho.log`, `a3_mutante.log` | `a3_verde.log` | `203fbae` |
| A4 | `SeparacaoLentaTests/sintetica` e `/real` | `a4_mutante.log` | `rodada_lenta.log` | `b5a2ff9` |

Cada correção teve o teste rodado e visto reprovando pelo motivo certo antes do conserto. No H1, no F6, no E3 e no A1, o vermelho veio do comportamento de antes, extraído primeiro numa função; no A2 e no A3, da regra ou da meta que ainda faltava; no A3 e no A4, também de mutantes temporários no `separacao.cpp`, desfeitos antes de cada commit (`a3_mutante.diff`, `a4_mutante.diff`). No B1, o "teste" é a própria rodada do `swift test`.

A rodada lenta nova não prova qualidade. O código da separação é o mesmo do `0291e92` e ela é determinística, então repete os mesmos SNR (os 8 stems das reais saíram com o mesmo SHA-256 da 25.6: `sha_stems_antes.txt` e `sha_stems_depois.txt`). Ela prova o A4 (medir e conferir na mesma execução) e o B1. A prova independente são as metas novas do A2 e do A3, calibradas em Guess e confirmadas em Hot & Sexy (e, no A1 e no A2, também na sintética).

## 1. Cada achado

### H1 · com 2 ou mais segmentos, o BLAS roda numa thread só

- **Mudança.** A regra saiu do alvo do app, que não tem testes, para o `OpcoesDaSeparacao` do RemixCore (`Sources/RemixCore/Motor/MotorNativo+Separacao.swift`): sem valor explícito, `blasMultithread = segmentos == 1`. O texto de Ajustes ▸ Separação diz "Partes da separação" e dá os números da 25.7 com o BLAS de uma thread (2 partes, 2 s por segundo com 6 GB; 4, 1,6 s com 10 GB; 8, 1,6 s com 13,6 GB).
- **Vermelho.** 2, 4 e 8 segmentos saíam com `blasMultithread == true`, e o JSON do `rm_separar` com `"blas_multithread": true` (6 problemas).
- **Verde.** O teste e os outros 2 de `SeparacaoEntradasTests`.

| Entrada vizinha | Testada? |
|---|---|
| `PadroesDaSeparacao.opcoes()` (Ajustes, jobs do app) | não diretamente: o alvo do app não tem testes. Chama `OpcoesDaSeparacao(segmentos:)` sem o BLAS, então pega a regra |
| `OpcoesDoJob.separacao` e `SeparadorNativo`, padrão `OpcoesDaSeparacao()` | sim: 1 segmento, multithread, como antes |
| valor explícito (`MedicaoTests.medirSeparacao`, 25.7) | sim: `true` e `false` explícitos valem |
| JSON que vai para o `rm_separar` | sim: a chave sai com o valor da regra |
| testes que pedem 2 segmentos: `CancelamentoTests.separar`, `SeparacaoComPesosTests` (determinismo, tamanho, silêncio), `PipelineTests.separacaoNativa` | sim, rodados: agora com o BLAS de uma thread, verdes (66,4 s, 91,8 s, 22,7 s, 0,4 s e 46,2 s, `h1_vizinhos.log`) |
| padrão do `rm_separar` em C sem `blas_multithread` | não mudou (continua `true`, como diz `remix_motor.h`); o Swift sempre manda a chave |
| o texto de Ajustes | só pelo build; não abri o app |

### F6 · o preparo da Fase 3 apaga só os arquivos dele

- **Mudança.** `limparArquivosDaFase3(em:)` (`Tests/RemixMotorTests/AudicaoTests.swift`) apaga só `nativo_v1.wav`, `python.wav`, `analise.json`, `plano.json` e `stems-do-python/`, e recria `stems-do-python/`. Antes, `prepararAudicao` apagava `audicao/<musica>/` inteira. A linha de limpeza de `.kiro/reports/fase6-relatorio.md:169` não tem mais `*sem_sirene*`.
- **Vermelho.** Numa pasta temporária, os 6 arquivos das Fases 4 e 6 sumiam: `nativo_v1_analise_nativa.wav`, `analise_nativa.json`, `plano_sem_sirene.json`, `python_sem_sirene.wav`, `fase6_nativo_v1_completo.wav`, `fase6_analise_nativa_stems_nativos.json`.
- **Verde.** Os 6 ficam; os 5 da Fase 3 saem; `stems-do-python/` volta vazia.
- **Vizinhas.** `prepararAudicao` chama a função (não rodei: C3). `prepararAudicaoDaFase4` e `prepararAudicaoDaFase6` só criam a pasta e gravam arquivos, sem apagar; não mudaram.

### E3 e F3 (e F2) · o preparo da Fase 6 lê a linha de base, conferida pelo SHA-256

Entrou nesta tarefa por decisão do conductor (C4): é o mesmo arquivo.
- **Mudança.** `CopiaSemSirene.conferida` lê `plano_sem_sirene.json` e `python_sem_sirene.wav` de `.stems/referencias/qualidade/sem-sirene-2026-11-29/<musica>/` e confere o SHA-256 de cada um pelo `manifesto.json` de lá. O mesmo manifesto liga o WAV ao plano (F3). `prepararAudicaoDaFase6` usa a função e não lê mais o cache. F2, na mesma linha: com as cópias diferentes, o `#require` para antes de salvar qualquer sessão no armazém A/B.
- **Vermelho.** A função de antes devolvia os caminhos do cache (`~/Library/Caches/RemixStudio/audicao/<musica>/`) e não reprovava nenhum arquivo alterado (6 problemas).
- **Verde.** As duas músicas saem da linha de base, com os hashes conferidos. Numa pasta temporária com links para os arquivos de lá (só leitura), um plano trocado e um hash de WAV trocado no manifesto reprovam.
- **Vizinhas.** `prepararAudicaoDaFase6` (não rodei: C3). O `scripts/fase6_render_python_sem_sirene.py` continua gravando no cache; não mudou. As cópias do cache não são mais lidas por teste nenhum.

### B1 · com a variável ligada e sem pesos válidos, a rodada reprova alto

- **Mudança.** As suítes ligam só pela variável. Dentro de cada teste, `PesosLocais.exigir()` e `Referencias.exigirLocais()` reprovam com mensagem: "pesos ausentes ou com hash errado em … (83.994.361 bytes e o SHA-256 do GerenciadorDePesos): a variável pediu testes que separam". Os 4 lugares do C5: `SeparacaoLentaTests`, `MedicaoDoRenderTests.medirSeparacao`, `PipelineSemRedeTests` e `AudicaoTests.prepararAudicaoDaFase6`.
- **Teste.** `b1_conferir.sh` roda o `swift test` 4 vezes com `REMIX_REFERENCIAS_LOCAIS` em pastas temporárias: uma sem pesos e outra com um arquivo do tamanho certo e hash errado. Nenhum teste passa da primeira linha, então as pastas reais de audição e o armazém A/B não foram tocados (conferi as datas depois).

| Rodada | Antes (`b1_vermelho_*`) | Depois (`b1_verde_*`) |
|---|---|---|
| as 3 variáveis, pesos e referências ausentes | saída 0, 11 testes pulados | saída 1, os 10 testes pedidos pelas variáveis reprovados com mensagem (13 problemas) |
| `REMIX_TESTES_LENTOS=1` e `REMIX_MEDIR=1`, hash errado | saída 0, 5 pulados | saída 1, 5 reprovados (8 problemas) |
| `REMIX_AUDICAO=1`, hash errado, só a Fase 6 | saída 0, 1 pulado | saída 1, 1 reprovado |
| sem variável | saída 0, 11 pulados | saída 0, 11 pulados, como antes |

O filtro também pega o teste do F6, que passa nas duas, e o do E3, que a suíte normal desliga sem as referências. As rodadas foram no `bfcffca`, antes de o A4 tirar o `metas`.

- **Vizinhas.** Os outros testes das mesmas suítes (`medir`, `medirAnalise`, as audições das Fases 3 e 4) também reprovam alto sem as referências locais, testados na primeira rodada. Na suíte normal, o desligar sem pesos ficou como estava (B2). `REMIX_TESTE_GEMINI` não depende de pesos; não mexi.

### A1 · um stem mudo não passa

Decisão do conductor: as 4 metas da sintética abaixo de 0 dB saem, e entram regras que um stem mudo não passa.
- **Mudança.** `falhasDaSeparacao` (`Tests/RemixMotorTests/SeparacaoTests.swift`) confere, para todo stem de toda música, a energia mínima (RMS de −90,31 dBFS) e, para a música, o mix contra a soma dos 4 stems (meta de 25,2 dB). As metas de SNR valem para os stems fora de `nao_se_aplica`. No manifesto, `other` e `vocals` da sintética saíram de `metas_db` e `metas_com_ganho_db`, e o motivo está em `nao_se_aplica.sintetica`. O texto do 26 em `tasks.md` ganhou a regra nova; o 26 continua `[~]`.
- **Vermelho.** Na conferência da sintética, `other` e `vocals` só de zeros passavam. O teste do manifesto achou as 4 metas em 0 dB ou abaixo: −3,3, −6,1, −2,3 e −6,1.
- **Verde.** Com 10 s do refrão da música de teste como separação perfeita, qualquer stem só de zeros reprova, e nenhuma meta fica em 0 dB ou abaixo (0 dB é a nota exata de um stem mudo, nas duas SNR).
- **Numa separação de verdade.** No vermelho do A4, o `vocals` mudo saiu "mudo, RMS −inf dBFS" e a soma caiu para 8,71 dB.
- **Vizinhas.** Os chamadores são `SeparacaoLentaTests.sintetica` e `.real` (rodada lenta). As metas das reais já eram todas acima de 0 dB; o teste do manifesto as confere.

### A2 · um stem no nível errado reprova, mesmo com a SNR com ganho boa

- **Mudança.** `niveisPeloMix` acha os ganhos de mínimos quadrados que refazem o mix com os 4 stems (mix ≈ Σ c·stem). O nível de cada stem é −20·log10(c), e −6 dB é metade da amplitude. Não depende da referência que o Python reescalou. Tolerância de ±1,0 dB, para os stems fora de `nao_se_aplica`.
- **Por que não o ganho previsto pelo pico** (a sugestão da revisão): ele não vê o erro quando o stem com o nível errado ainda passa de 0 dBFS. Na bateria de Guess, que o Python reescalou por passar de 0 dBFS, um stem com o dobro do ganho muda o ganho medido e o previsto na mesma proporção.
- **Vermelho.** Com metade do ganho, nenhum stem reprovou pelo nível. Na bateria, só a soma reprovou, e a SNR simples (6,02 dB) passou na meta de 1,9 dB de Guess, o caso do achado.
- **Verde.** Com metade do ganho, cada um dos 4 stems reprova pelo nível, com a SNR com ganho acima de 100 dB.
- **Numa separação de verdade.** No vermelho do A4, o bass com metade do ganho deu nível de −6,04 dB, e a SNR com ganho dele ficou em 15,16 dB, a mesma de antes.
- **Vizinhas.** `medirSeparacao` é o único chamador; o nível entra na conferência das 3 músicas (rodada lenta) e nos testes de unidade, todos rodados. Na sintética, só drums e bass são conferidos: `other` e `vocals` estão em `nao_se_aplica`, e o vocals deu um ganho que não é positivo (nível null).

### A3 · 2 segmentos contra 1, pela SNR e pelo nível

- **Mudança.** Um teste curto em `SeparacaoComPesosTests` (suíte normal, com os pesos): 10 s (60 a 70 s) de cada música real, separados com 1 e com 2 segmentos. A SNR e o nível somam os 4 stems e os dois canais.
- **Vermelho.** Sem meta no manifesto, o teste reprovou e mostrou os números (2 problemas).
- **Verde.** Guess calibrou e Hot & Sexy confirmou (135,9 s).
- **Mutante.** Um erro de fator 2 na junção (`separacao.cpp`, a divisão pela soma dos pesos sem os 2 canais, `a3_mutante.diff`) reprovou nas duas músicas: SNR de 5,95 e 5,75 dB, nível de −6,03 e −6,12 dB. O código voltou ao original antes do commit.
- **4 e 8 segmentos ficaram de fora, por memória.** Cada segmento em paralelo aloca os buffers de um trecho de 7,8 s do demucs.cpp, seja qual for o tamanho do áudio. A sonda em 10 s de Guess mediu +3,0 GB com 1 segmento e +4,9 GB com 2 (`sonda_memoria.log`). Pela mesma conta, 4 pediriam cerca de 9 GB e 8, cerca de 16 GB, e o `resource_status` dava 6,0 GB livres. Com 10 s, 8 pedidos também viram 6 efetivos. Para ligar o 4, basta trocar a lista `[2]` por `[2, 4]` numa máquina com memória.
- **Vizinhas.** A junção é o mesmo laço para qualquer número de segmentos. O teste de `segmentosEfetivos` e o determinismo com 2 segmentos já existiam.

### A4 · medir e conferir na mesma execução

- **Mudança.** `sintetica` e `real` chamam `falhasDaSeparacao` logo depois de separar. Na sintética, os stems conferidos são os que o `SeparadorNativo` acabou de gravar, iguais bit a bit aos da separação em memória. Nas reais, são os que ele acabou de gravar com `separarDeNovo`. O teste `metas`, que lia os WAV do cache, saiu, com o `arquivoDaMusicaSeparada` que só ele usava. Um valor que não é finito (o RMS de um stem mudo) vira `null` no `snr_observado.json`, em vez de derrubar o teste.
- **Vermelho.** Um mutante temporário em `separacao.cpp` (`a4_mutante.diff`) deixou o bass com metade do ganho e o vocals mudo. O `sintetica` novo reprovou na mesma execução, em 521 s, com 4 problemas: vocals mudo, nível do bass −6,04 dB, SNR simples do bass 5,94 dB abaixo de 8,9 dB e a soma 8,71 dB abaixo de 25,2 dB. O código voltou ao original e foi recompilado antes da rodada lenta.
- **Verde.** A rodada lenta da seção 3.
- **Vizinhas.** `prepararAudicaoDaFase6` ainda reaproveita os stems nativos de `audicao/fase6/caches`, mas ele prepara sessões, não confere meta.

## 2. Metas novas

Todas em `Tests/Referencias/manifesto.json` e `scripts/captura/tolerancias_definitivas.json` (`primitivas.separacao`), com a regra e a origem.

| Meta | Valor | Regra | Calibrada em | Confirmada em |
|---|---|---|---|---|
| `soma_dos_stems.meta_db` (A1) | 25,2 dB | observado − 10·log10(4), para baixo em 0,1 dB | Guess inteira: 31,29 dB | Hot & Sexy: 30,64 dB; sintética: 27,82 dB |
| `energia_minima.rms_minimo_dbfs` (A1) | −90,31 dBFS | um degrau do PCM_16 (1/32768) | não é calibrada: o vocals da sintética fica legitimamente quase mudo, e um piso tirado das reais o reprovaria | todos os stems das 3 músicas; o menor é o vocals da sintética, −57,47 dBFS |
| `nivel_pelo_mix.tolerancia_db` (A2) | ±1,0 dB | o maior entre 4 vezes o maior nível e 0,2 dB, para cima em 0,1 dB | Guess inteira: −0,008, +0,004, −0,241 e −0,071 dB | Hot & Sexy: −0,036, −0,011, −0,214 e −0,034 dB; sintética: −0,017 (drums) e −0,023 dB (bass) |
| `segmentos_contra_um.meta_snr_db` (A3) | 15,5 dB | observado − 10·log10(4), para baixo em 0,1 dB | Guess, 60–70 s: 21,60 dB | Hot & Sexy, 60–70 s: 16,91 dB |
| `segmentos_contra_um.tolerancia_nivel_db` (A3) | ±0,2 dB | o maior entre 4 vezes o nível e 0,2 dB | Guess, 60–70 s: −0,008 dB (vale o piso) | Hot & Sexy, 60–70 s: −0,099 dB |

- O piso de 0,2 dB vem da tabela "Tolerâncias" do design: é o do render (LUFS por seção e por bus, 0,2 LU), onde o nível de cada stem entra. A tabela não tem piso para a separação.
- A calibração do A1 e do A2 leu os stems nativos de Guess da 25.6 com um teste temporário, apagado antes do commit (`calibracao_a1.log`, `calibracao_a2.log`). Os 4 SNR por stem bateram com os do manifesto, e o SHA-256 dos 4 stems é o mesmo da rodada nova.
- Em Guess, a conferência da rodada nova passa por construção: é o render da calibração, separado de novo. A confirmação é Hot & Sexy e a sintética.

## 3. Rodada lenta nova

Com o código de `b5a2ff9`, depois do `resource_status` (5,8 GB livres). As duas suítes rodaram uma depois da outra, para não haver duas separações ao mesmo tempo:

```
cd macos/RemixStudio
export TMPDIR=/Users/thiagosouza/remix-llm/.build/tmp
REMIX_TESTES_LENTOS=1 swift test --disable-sandbox --skip-build --filter "SeparacaoLentaTests"
REMIX_TESTES_LENTOS=1 swift test --disable-sandbox --skip-build --filter "PipelineSemRedeTests"
```

Resultado (`rodada_lenta.log`): os 2 testes de `SeparacaoLentaTests` verdes (a sintética e as 2 reais), sem nenhum problema nas conferências, e o pipeline sem rede verde (7 etapas, 0 pedidos na sessão dos pesos). Código de saída 0 nas duas.

| Música | Stem | SNR (dB) | com ganho (dB) | RMS (dBFS) | nível pelo mix (dB) |
|---|---|---|---|---|---|
| Sintética | drums | 20,28 | 20,30 | −22,88 | −0,017 |
| | bass | 14,97 | 15,16 | −20,53 | −0,023 |
| | other | 2,76 | 3,74 | −27,12 | +0,014 (não se aplica) |
| | vocals | −0,01 | 0,00 | −57,47 | null: ganho que não é positivo (não se aplica) |
| | soma contra o mix | 27,82 | | | |
| Guess | drums | 8,00 | 26,09 | −11,54 | −0,008 |
| | bass | 14,52 | 28,93 | −13,51 | +0,004 |
| | other | 14,92 | 15,61 | −24,39 | −0,241 |
| | vocals | 14,82 | 20,68 | −18,30 | −0,071 |
| | soma contra o mix | 31,29 | | | |
| Hot & Sexy | drums | 10,05 | 22,25 | −14,19 | −0,036 |
| | bass | 21,22 | 21,23 | −15,98 | −0,011 |
| | other | 16,92 | 17,48 | −22,08 | −0,214 |
| | vocals | 24,03 | 24,68 | −16,98 | −0,034 |
| | soma contra o mix | 30,64 | | | |

- **O que ela prova.** O A4: as metas foram conferidas logo depois de cada separação, na mesma execução. E o B1: com a variável e os pesos válidos, tudo roda (o caso sem pesos está no B1). Ela não prova qualidade (C1): todos os SNR são os da 25.6 no manifesto, e os 8 stems das reais saíram com o mesmo SHA-256 de antes (`sha_stems_antes.txt` e `sha_stems_depois.txt`).
- **O que confirma.** As metas novas tiradas de Guess valeram nas outras músicas: a soma em Hot & Sexy (30,64 dB) e na sintética (27,82 dB), contra 25,2 dB; o nível em Hot & Sexy (de −0,214 a −0,011 dB) e na bateria e no baixo da sintética (−0,017 e −0,023 dB), contra ±1,0 dB; o RMS de todos os stems acima do piso (o menor é o vocals da sintética, −57,47 dBFS).
- **Tempo.** A rodada começou às 22:26 do dia 29. O Mac dormiu na bateria logo depois de 22:38 e só andou nos despertares curtos: `SeparacaoLentaTests` acabou às 05:44 e o pipeline sem rede às 06:41 do dia 30. O relógio do Swift Testing, que para no sono, deu 1.495,6 s para `SeparacaoLentaTests` (sintética 636,6 s, as 2 reais 859,0 s) e 105,0 s para o pipeline sem rede. Os tempos que os testes imprimem usam um relógio que conta o sono (Guess 7.459 s, Hot & Sexy 17.262 s) e não medem velocidade.

## 4. Suíte inteira

Uma rodada só, depois de todo o código desta tarefa (no `b5a2ff9`), de 15:11:57 a 15:24:44 do dia 30, sem outra chat compilando e depois do `resource_status` (4,2 GB livres no começo, 4,8 GB no meio, pressão normal):

```
cd macos/RemixStudio
TMPDIR=/Users/thiagosouza/remix-llm/.build/tmp swift test --disable-sandbox
```

| Alvo | Testes | Suítes | Resultado | Tempo |
|---|---|---|---|---|
| RemixMotorTests | 218 | 56 | verde | 628,8 s |
| RemixCoreTests | 162 | 33 | verde | 131,3 s |

- Código de saída 0. Log: `suite_inteira.log`. Nada falhou, então nada rodou de novo.
- Contra a última suíte inteira (R5a, no `cad4149`, 212 testes em 53 suítes no motor): 7 testes novos (H1, F6, E3, dois do A1, A2 e A3), 1 a menos (o `metas`) e 3 suítes novas (`LimpezaDaAudicaoTests`, `CopiaSemSireneTests`, `ConferenciaDaSeparacaoTests`). O núcleo ficou igual. O `ABITests.erroComMensagem`, que reprovou lá, passou.
- Pulados, por variável de ambiente, as mesmas 5 suítes de antes, com 12 testes: as 2 de `REMIX_TESTES_LENTOS` (separação lenta e pipeline sem rede), `REMIX_MEDIR`, `REMIX_AUDICAO` e `REMIX_TESTE_GEMINI`. Nenhum outro teste pulou.
- O teste do A3 levou 175,6 s dentro da suíte e deu os mesmos números da calibração e da confirmação.

## 5. Commits

No `main`, sem push, com `git add` por caminho (sem `.kiro/settings/`, sem WAV, stems ou pesos):

| Commit | Mensagem |
|---|---|
| `063c7ba` | fix: com 2 ou mais segmentos a separação usa o BLAS de uma thread, e Ajustes fala em partes (achado H1) |
| `a3dd4fc` | fix: o preparo da audição da Fase 3 apaga só os arquivos dele, e a limpeza do relatório da Fase 6 poupa os sem sirene (achado F6) |
| `c1468c1` | test: o preparo da Fase 6 lê o plano e o WAV sem sirene da linha de base, conferidos pelo SHA-256 do manifesto (achados E3, F3 e F2) |
| `bfcffca` | test: os testes pedidos por REMIX_TESTES_LENTOS, REMIX_MEDIR ou REMIX_AUDICAO reprovam alto sem pesos válidos (achado B1) |
| `c2144a2` | test: um stem mudo reprova na conferência da separação: energia mínima por stem e o mix contra a soma dos 4 stems (achado A1) |
| `e6e84d0` | test: um stem no nível errado reprova pela conferência do nível pelo mix, mesmo com a SNR com ganho boa (achado A2) |
| `203fbae` | test: 2 segmentos em paralelo contra 1 segmento, pela SNR e pelo nível, em 10 s de Guess e de Hot & Sexy (achado A3) |
| `b5a2ff9` | test: os testes lentos da separação conferem as metas logo depois de separar, na mesma execução (achado A4) |
| (o deste relatório) | docs: relatório das correções dos testes da Fase 6 (R5c) |

## 6. O que ficou de fora

- 4 e 8 segmentos no teste do A3, por memória (seção 1, A3).
- Nada rodou com `REMIX_AUDICAO=1` nas pastas reais, e o armazém A/B não foi tocado (C3). As 4 sessões da 25.9 seguem lá.
- O 25 e o 26 não foram marcados. O 26 ganhou só o texto da regra nova do A1.
- A 30.6 e a 31 são da próxima chat.
- Os menores da revisão fora da lista: B2, C2, D2, D3, D4, F4, F5, H2, H3 e H4. O F2 entrou por estar na mesma linha do E3.
- As seções de comandos do `fase6-relatorio.md` ainda citam `SeparacaoLentaTests/metas`, que saiu. É o relatório da época; só a linha 169 mudou.
- A tela de Ajustes ▸ Separação passou só pelo build.

## 7. Riscos

- **Prova de qualidade.** A rodada lenta repete os mesmos números (C1). A prova vem só do A2 e do A3, calibrados numa música e confirmados na outra. Uma música só de confirmação é pouco para uma tolerância de ±1,0 dB.
- **Energia mínima fraca na sintética.** O piso é um degrau do PCM_16. Um defeito que divida o vocals da sintética por 100 passaria: lá não há meta de SNR nem de nível, e o vocals nativo pesa pouco na soma.
- **Nível pelo mix.** Ele supõe que os 4 stems somam o mix (31,3 dB em Guess). Um stem quase mudo tem ganho mal definido; por isso o nível não vale para `other` e `vocals` da sintética.
- **Memória na suíte normal.** O teste do A3 soma cerca de 2,3 min e um pico de +4,9 GB. Ele pode rodar junto com outro teste de 2 segmentos de outra suíte (cerca de 10 GB juntos).
- **Sono do Mac.** Na bateria, o Mac dormiu no meio da rodada lenta. Ela só terminou porque o processo seguiu nos despertares curtos. Uma próxima rodada longa precisa do Mac na tomada ou acordado.
- **Cache da sintética.** O mutante do A4 gravou stems errados no cache da sintética por alguns minutos; a rodada lenta os regravou. Nenhuma sessão A/B usa esse cache.

## Apêndice: trechos dos logs

Linhas copiadas dos logs de `/Users/thiagosouza/remix-llm/.build/tmp/r5c/`, cortadas em cerca de 230 caracteres.

**H1, vermelho (`h1_vermelho.log`)**

```
✘ … issue at SeparacaoTests.swift:180:13: Expectation failed: opcoes.blasMultithread == (segmentos == 1)
✘ … issue at SeparacaoTests.swift:181:13: Expectation failed: opcoes.json == #"{"segmentos": \#(segmentos), "blas_multithread": \#(segmentos == 1)}"#
✘ Test run with 1 test in 1 suite failed after 0.001 seconds with 6 issues.
```

**H1, verde (`h1_verde.log`)**

```
✔ Test run with 3 tests in 1 suite passed after 0.010 seconds.
```

**H1, vizinhos com 2 segmentos (`h1_vizinhos.log`)**

```
✔ Suite "Cancelamento (Property 26)" passed after 66.374 seconds.
✔ Suite "Separação com o demucs.cpp (pesos locais)" passed after 114.907 seconds.
✔ Suite "Pipeline (Componente 6, _rodar_pipeline)" passed after 46.166 seconds.
EXIT=0
```

**F6, vermelho (`f6_vermelho.log`)**

```
↳ nativo_v1_analise_nativa.wav foi apagado
↳ analise_nativa.json foi apagado
↳ plano_sem_sirene.json foi apagado
↳ python_sem_sirene.wav foi apagado
↳ fase6_nativo_v1_completo.wav foi apagado
```

**F6, verde (`f6_verde.log`)**

```
✔ Test run with 1 test in 1 suite passed after 0.004 seconds.
```

**E3, vermelho (`e3_vermelho.log`)**

```
✘ … issue at AudicaoTests.swift:92:13: Expectation failed: copia.plano == raiz.appending(path: "\(musica.chave)/plano_sem_sirene.json")
✘ … issue at AudicaoTests.swift:93:13: Expectation failed: copia.wav == raiz.appending(path: "\(musica.chave)/python_sem_sirene.wav")
✘ … issue at AudicaoTests.swift:111:9: Expectation failed: an error was expected but none was thrown and "(plano: file:///Users/thiagosouza/Library/Caches/RemixStudio/audicao/guess/plano_sem_sirene.json, wav: file:///Users/thiagos…
✘ … issue at AudicaoTests.swift:112:9: Expectation failed: an error was expected but none was thrown and "(plano: file:///Users/thiagosouza/Library/Caches/RemixStudio/audicao/hot-sexy/plano_sem_sirene.json, wav: file:///Users/thia…
✘ Test run with 1 test in 1 suite failed after 0.012 seconds with 6 issues.
```

**E3, verde (`e3_verde.log`)**

```
✔ Test run with 2 tests in 2 suites passed after 0.069 seconds.
```

**B1, antes (`b1_vermelho_resumo.txt`)**

```
ausentes: exit 0 | 0 mensagens de pesos | 0 de referências | ✔ Test run with 12 tests in 6 suites passed after 0.004 seconds.
hash_lentos: exit 0 | 0 mensagens de pesos | 0 de referências | ✔ Test run with 5 tests in 3 suites passed after 0.001 seconds.
hash_audicao: exit 0 | 0 mensagens de pesos | 0 de referências | ✔ Test run with 1 test in 1 suite passed after 0.001 seconds.
sem_variavel: exit 0 | 0 mensagens de pesos | 0 de referências | ✔ Test run with 12 tests in 6 suites passed after 0.004 seconds.
```

**B1, depois (`b1_verde_resumo.txt`)**

```
ausentes: exit 1 | 9 mensagens de pesos | 4 de referências | ✘ Test run with 12 tests in 6 suites failed after 0.004 seconds with 13 issues.
hash_lentos: exit 1 | 8 mensagens de pesos | 0 de referências | ✘ Test run with 5 tests in 3 suites failed after 0.042 seconds with 8 issues.
hash_audicao: exit 1 | 1 mensagens de pesos | 0 de referências | ✘ Test run with 1 test in 1 suite failed after 0.039 seconds with 1 issue.
sem_variavel: exit 0 | 0 mensagens de pesos | 0 de referências | ✔ Test run with 12 tests in 6 suites passed after 0.004 seconds.
```

**A1, vermelho (`a1_vermelho.log`)**

```
↳ metas_db.sintetica.vocals = -6.1 dB: um stem mudo passa
↳ metas_db.sintetica.other = -3.3 dB: um stem mudo passa
↳ metas_com_ganho_db.sintetica.other = -2.3 dB: um stem mudo passa
↳ metas_com_ganho_db.sintetica.vocals = -6.1 dB: um stem mudo passa
↳ other só de zeros passou na sintética: []
↳ vocals só de zeros passou na sintética: []
✘ Test run with 2 tests in 1 suite failed after 2.344 seconds with 6 issues.
```

**A1, verde (`a1_verde.log`)**

```
✔ Test run with 8 tests in 3 suites passed after 2.286 seconds.
```

**A2, vermelho (`a2_vermelho.log`)**

```
↳ drums com metade do ganho passou pelo nível: ["guess/soma: o mix contra a soma dos 4 stems dá 11.484574797899521 dB, abaixo da meta 25.2 dB"]
↳ bass com metade do ganho passou pelo nível: ["guess/soma: o mix contra a soma dos 4 stems dá 9.323891118601377 dB, abaixo da meta 25.2 dB", "guess/bass: snr_db 6.020599913279624 dB abaixo da meta 8.5 dB"]
↳ other com metade do ganho passou pelo nível: ["guess/soma: o mix contra a soma dos 4 stems dá 15.002157289602778 dB, abaixo da meta 25.2 dB", "guess/other: snr_db 6.020599913279624 dB abaixo da meta 8.8 dB"]
↳ vocals com metade do ganho passou pelo nível: ["guess/soma: o mix contra a soma dos 4 stems dá 17.52142419473277 dB, abaixo da meta 25.2 dB", "guess/vocals: snr_db 6.020599913279624 dB abaixo da meta 8.8 dB"]
✘ Test run with 1 test in 1 suite failed after 2.547 seconds with 4 issues.
```

**A2, verde (`a2_verde.log`)**

```
✔ Test run with 9 tests in 3 suites passed after 2.600 seconds.
```

**A3, vermelho (`a3_vermelho.log`)**

```
SEGMENTOS guess 60–70 s, 2 contra 1: SNR 21.60 dB, nível -0.008 dB
SEGMENTOS hot-sexy 60–70 s, 2 contra 1: SNR 16.91 dB, nível -0.099 dB
✘ Test run with 1 test in 1 suite failed after 120.817 seconds with 2 issues.
```

**A3, verde (`a3_verde.log`)**

```
SEGMENTOS guess 60–70 s, 2 contra 1: SNR 21.60 dB, nível -0.008 dB
SEGMENTOS hot-sexy 60–70 s, 2 contra 1: SNR 16.91 dB, nível -0.099 dB
✔ Test run with 1 test in 1 suite passed after 135.876 seconds.
```

**A3, mutante de fator 2 na junção (`a3_mutante.log`)**

```
SEGMENTOS guess 60–70 s, 2 contra 1: SNR 5.95 dB, nível -6.029 dB
SEGMENTOS hot-sexy 60–70 s, 2 contra 1: SNR 5.75 dB, nível -6.119 dB
✘ Test run with 1 test in 1 suite failed after 146.481 seconds with 4 issues.
```

**A4, mutante: bass pela metade e vocals mudo (`a4_mutante.log`)**

```
SEPARAÇÃO sintetica: o mix contra a soma dos 4 stems, 8.71 dB
✘ Test run with 1 test in 1 suite failed after 521.042 seconds with 4 issues.
sintetica/bass: nível -6.0400994035766296 dB pelo mix, fora de ±1.0 dB
sintetica/bass: snr_db 5.936068300394485 dB abaixo da meta 8.9 dB
sintetica/soma: o mix contra a soma dos 4 stems dá 8.712074927502858 dB, abaixo da meta 25.2 dB
sintetica/vocals: mudo, RMS -inf dBFS abaixo do piso -90.31 dBFS
```

**A4, verde: rodada lenta (`rodada_lenta.log`)**

```
✔ Test run with 2 tests in 1 suite passed after 1495.601 seconds.
EXIT_SEPARACAO=0
SEM REDE: pipeline completo de 40 s, 7 etapas, render 6fbdecb8c77d44dd, 0 requisições
✔ Test run with 1 test in 1 suite passed after 104.951 seconds.
EXIT_SEM_REDE=0
```

**Suíte inteira (`suite_inteira.log`)**

```
✔ Test run with 218 tests in 56 suites passed after 628.837 seconds.
✔ Test run with 162 tests in 33 suites passed after 131.290 seconds.
EXIT=0
```
