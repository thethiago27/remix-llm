# Revisão (só leitura): saída da Fase 6 e plano da R5a

Data: 2026-11-29, 17:15 a 17:30 (-04). Item `it_17566810`.
Base lida: commits `0291e92` (feature) e `0d20bfd` (docs) sobre `8dc1496`, por `git show`, sem olhar a árvore do `main`.
Nada foi compilado, testado, mudado, commitado ou enviado. O `.env` e o Keychain não foram lidos.

Linhas: código e `manifesto.json` no `0291e92`; `tasks.md` e `fase6-relatorio.md` no `0d20bfd`.
Caminhos curtos partem de `macos/RemixStudio/`. Os outros partem da raiz do repositório.

## Resumo

| Gravidade | Achados |
|---|---|
| bloqueia | nenhum |
| importante | A1, A2, A3, A4, B1, B3, E3, F6, H1, R1, R4, R5, R6, R10 |
| menor | B2, C2, D2, D3, D4, F2, F3, F4, F5, H2, H3, H4, R7, R8, R9, R11 |

Confere com o relatório: `swift test` inteiro verde, 190 testes em 48 suítes e 162 em 33, nenhum `✘` (`.build/tmp/f6_suite1.log:787` e `:1200`).

## 1. Saída da Fase 6

### 1.1 Metas de SNR (25.6)

**A1 · importante · metas da sintética que um stem mudo passa.**
`Tests/Referencias/manifesto.json:280-281` e `:300-301`: `other` −3,3 / −2,3 dB, `vocals` −6,1 / −6,1 dB. O mesmo vale para `scripts/captura/tolerancias_definitivas.json:171` e `:191`.
Um stem só de zeros dá exatamente 0 dB nas duas SNR (`SeparacaoTests.swift:201-204`: ganho 0, erro igual ao sinal), e 0 > −6,1. Na sintética, a 26 aceita uma separação que não entrega voz nem other.
Correção: tirar essas 4 metas e escrever "não se aplica" com o motivo; ou exigir energia mínima no stem e conferir a soma dos 4 stems contra o mix.

**A2 · importante · a SNR com ganho não vê erro de nível, e a meta simples da bateria de Guess é larga.**
`manifesto.json:284`: `drums` de Guess, 1,9 dB. Pelo ganho medido (0,717) e pela SNR com ganho (26,1 dB), um stem nativo de 0,14 a 1,29 vez o nível de hoje (−17 dB a +2,2 dB) ainda passa nas duas metas.
Um defeito que corte a bateria pela metade passa. A meta com ganho (`metas_com_ganho_db`) é cega a nível por construção.
Correção: uma terceira conferência de nível. O ganho de mínimos quadrados fica perto do previsto pelo pico do stem nativo (o relatório já mediu 0,717–0,995 contra 0,741–1,0, `fase6-relatorio.md:77`), com folga de cerca de 1 dB.

**A3 · importante · 2, 4 e 8 segmentos sem nenhum teste de SNR ou de nível.**
Os testes lentos só rodam o padrão de 1 segmento (`SeparacaoTests.swift:273`, `:298`), e a medição 25.7 não mede SNR.
Com 2 segmentos há só:
- tamanho e correlação (`SeparacaoTests.swift:86-96`); a correlação não vê escala;
- duas execuções iguais (`:69-75`, `CancelamentoTests.swift:79-81`), o caminho contra ele mesmo.

Um erro de fator 2 na junção (`Sources/RemixMotor/separacao/separacao.cpp:248-255`) passaria em todos. Ajustes ▸ Separação oferece 2, 4 e 8.
Correção: um teste curto (6–10 s) com SNR de N segmentos contra 1 segmento, meta calibrada e registrada.

**A4 · importante · o teste `metas` mede arquivos velhos, e a única rodada verde foi a da calibração.**
- `SeparacaoTests.swift:305-321`: `metas` lê os WAV do cache em `~/Library/Caches/RemixStudio/audicao/fase6/caches`, não uma separação da mesma execução.
- `sintetica` e `real` (`:259-303`) só gravam o observado, sem meta. Rodado sozinho, como no relatório, `metas` passa com qualquer código novo.
- A meta veio dessa mesma rodada menos 6 dB (`fase6-relatorio.md:81`), então o verde era certo antes de rodar.

Correção: `sintetica` e `real` conferem a meta logo depois de medir. Antes da 26, uma rodada nova (separação de novo, com o código atual) confirma as metas.

### 1.2 Testes que passam calados

**B1 · importante · com a variável ligada e sem pesos válidos, a rodada sai verde.**
Com `REMIX_TESTES_LENTOS=1` (ou `REMIX_MEDIR=1`, `REMIX_AUDICAO=1`), um peso ausente ou com hash errado só marca as suítes como "skipped":
- `SeparacaoTests.swift:256-257`, `SeparacaoLentaTests`;
- `MedicaoTests.swift:219`, `PipelineSemRedeTests`;
- `MedicaoTests.swift:162`, `medirSeparacao`;
- `AudicaoTests.swift:141`, `prepararAudicaoDaFase6`.

Quem pediu os testes lentos espera que eles rodem.
Correção: ligar só pela variável e, dentro, `try #require(PesosLocais.conferidos, "pesos ausentes ou com hash errado")`.

**B2 · menor · na suíte normal, desligar sem pesos é o combinado, mas há duas regras.**
`SeparacaoTests.swift:63` e `CancelamentoTests.swift:61` conferem tamanho e SHA-256. `PipelineTests.swift:343` só confere se o arquivo existe; um arquivo corrompido reprova alto ali, o que é aceitável.
Correção: nenhuma obrigatória. Se quiser, a mesma conferência nos dois alvos.

**B3 · importante (vem da Fase 5) · passa calado e lê `remixer/`.**
`Tests/RemixCoreTests/EstudioTests.swift:7` aponta para `remixer/web_ui.html`, e `:21` faz `guard fileExists … else { return }`. Depois da Fase 7, a comparação com a GUI some sem aviso. O checkpoint 29 pede que nenhum arquivo dependa de `remixer/` (`tasks.md:662`).
Correção: antes da Fase 7, congelar os 6 chips da `web_ui.html` numa fixture em `Tests/Referencias/` e tirar o `guard`.

### 1.3 Determinismo

**C1 · ok.** O teste compara os bits de 4 stems × 2 canais entre duas execuções, com 1 e com 2 segmentos (`SeparacaoTests.swift:26-36`, `:65-76`).
A sintética inteira também é comparada, em memória contra o WAV float32 do `SeparadorNativo` (`:271-282`). O deslocamento fixo de 8.912 amostras confere: o primeiro valor do `mt19937` com a semente padrão é 3.499.211.612, e o resto por 22.050 é 8.912 (`Vendor/demucs.cpp-4edae49/src/model_apply.cpp:105-117`).

**C2 · menor · cobertura estreita.** Só no mesmo processo e no mesmo motor. `blas_multithread: false`, 4 e 8 segmentos e as músicas reais não são conferidos.
Correção: no teste curto, um laço com (1, true), (1, false) e (4, true).

### 1.4 `rm_separar`, `opcoes_json` e ABI 2

**D1 · ok.** Os dois chamadores foram trocados: `Sources/RemixCore/Motor/MotorNativo+Separacao.swift:34` e `Tests/RemixMotorTests/SeparacaoTests.swift:153`.
`rm_versao_abi` devolve 2 (`Sources/RemixMotor/ponte/motor.cpp:12`). `opcoes_json` nulo ou vazio dá o padrão (`ponte/separacao.cpp:11`). Opções inválidas dão `RM_ERRO_ENTRADA`, testado (`SeparacaoTests.swift:150-157`).

**D2 · menor · ninguém lê a versão da ABI.** `VersaoDoMotor.abi` (`Sources/RemixCore/Motor/VersaoDoMotor.swift:5`) não tem chamador nem teste; a troca para 2 não protege nada.
Correção: um teste `#expect(VersaoDoMotor.abi == 2)`.

**D3 · menor · o design ficou com a assinatura velha.** `.kiro/specs/app-nativo-macos/design.md:831-832` e `:2671-2672` ainda mostram `rm_separar` sem `opcoes_json`.
Correção: pôr `opcoes_json` e "ABI 2" no Componente 1 e na Função 3.

**D4 · menor · chave desconhecida passa calada.** `ponte/separacao.cpp:19-27` ignora qualquer chave fora de `segmentos` e `blas_multithread`; um `"segmento": 4` vira 1 segmento.
Correção: recusar chaves desconhecidas com `RM_ERRO_ENTRADA`.

### 1.5 Swift que chama Python ou lê `remixer/`

**E1 · ok.** Nenhum teste Swift roda Python (nenhum `Process` nem `executableURL` em `Tests/`).

**E2 · ver B3** (`EstudioTests.swift:7`, `:21`).

**E3 · importante para a Fase 7 · teste que depende da `.venv`.**
`Tests/RemixMotorTests/AudicaoTests.swift:152` e `:157` exigem `plano_sem_sirene.json` e `python_sem_sirene.wav`, feitos por `.venv/bin/python scripts/fase6_render_python_sem_sirene.py`. Depois da Fase 7, esse teste não roda mais, e o checkpoint 29 proíbe a dependência da `.venv`.
Correção: depois da cópia para `qualidade/` (R5), ler de lá; ou apagar `prepararAudicaoDaFase6` na Fase 7, porque o trabalho dele acabou.

### 1.6 As 4 sessões ABX da 25.8

**F1 · ok · os dois lados usam a mesma cópia sem sirene.**
- "stems": os dois lados são render nativo do mesmo `plano`, feito de `planoSemSirene(planoDoJob)` (`AudicaoTests.swift:151`, `:154`, `:168-169`).
- "completo": a base é o WAV que o script grava junto com `plano_sem_sirene.json` (`scripts/fase6_render_python_sem_sirene.py:51-73`). O teste confere que a cópia do Python é igual à do Swift (`AudicaoTests.swift:153`).
- Conferido com `ls`: as 4 pastas de sessão estão em `~/Library/Application Support/RemixStudio/AB/`, e os 2 JSON e os 2 WAV sem sirene estão no cache.

**F2 · menor · `#expect` onde devia ser `#require`.** `AudicaoTests.swift:153`: se as cópias diferirem, o teste reprova, mas salva as sessões no armazém A/B assim mesmo.
Correção: `try #require(copia == gravadaPeloPython, …)`.

**F3 · menor · nada liga o WAV ao plano.** O script imprime o hash do master (`scripts/fase6_render_python_sem_sirene.py:74-76`), mas não grava. Um WAV velho com um JSON novo passaria.
Correção: gravar o SHA-256 do WAV ao lado do JSON e conferir no teste.

**F4 · menor · "sirene" fica na `justificativa`.** Nos dois `plano.json` de `.stems/gui/jobs/`, a palavra está em `fx` e na `justificativa` de cima: 6 contra 5 tiradas em Guess, 5 contra 4 em Hot & Sexy. É texto, sem efeito no som.
Correção: só anotar no relatório.

**F5 · menor · trechos da sessão "completo".** Os trechos vêm dos marcos do render nativo (`AudicaoTests.swift:186-195`) e valem também para o WAV do Python. Hoje coincidem (`fase6-relatorio.md:110-113`), mas o teste não confere.
Correção: conferir contra os marcos que o script imprime (`:76`).

**F6 · importante · as únicas cópias sem sirene podem ser apagadas.**
- `AudicaoTests.swift:55` (`prepararAudicao`, Fase 3) apaga `audicao/<musica>/` inteira. É lá que estão `python_sem_sirene.wav` e `plano_sem_sirene.json`. Rodar `REMIX_AUDICAO=1` na suíte toda os apaga.
- A linha de limpeza do relatório manda apagar `*sem_sirene*` (`.kiro/reports/fase6-relatorio.md:169`).
- Depois da Fase 7, não dá para refazer esses arquivos.

Correção: a R5 copia antes de qualquer `swift test` (ver R5). Trocar o `removeItem` por apagar só os arquivos da Fase 3, e tirar `*sem_sirene*` da linha 169.

### 1.7 Notas "Feito em" das 25.x contra o código

| Task | Bate? | Nota |
|---|---|---|
| 25.1 (`tasks.md:583`) | sim | patch nas duas `shift_inference` (`model_apply.cpp:114-117`, `:362-365`); 8.912 confere (C1) |
| 25.2 (`tasks.md:588`) | em parte | H2: a Propriedade 26 só testa 2 segmentos |
| 25.3 (`tasks.md:593`) | sim, no que li | não li o `GerenciadorDePesos` linha a linha |
| 25.4 (`tasks.md:598`) | sim | `EstudioStore.pedidoDosPesos`; recusa sem `permitirDownloadDosPesos` (`Pipeline.swift:346`); não abri a `FonteView` |
| 25.5 (`tasks.md:602`) | não com a 25.7 | H1 |
| 25.6 (`tasks.md:606`) | sim, no texto | A4: o verde é da calibração |
| 25.7 (`tasks.md:611`) | exagera | H3: "sem nenhuma requisição" conta só a sessão dos pesos |
| 25.8 (`tasks.md:616`) | sim | F1 a F6 |

**H1 · importante · "Threads da separação" deixa 2 e 8 mais lentos.**
O seletor de Ajustes muda o número de segmentos (`Sources/RemixStudio/Views/Ajustes/Separacao.swift:43-46`). O BLAS fica multithread em todos (`Sources/RemixStudio/State/EstudioStore.swift:537-539`; padrão em `MotorNativo+Separacao.swift:16`).
Pela tabela da 25.7 (`fase6-relatorio.md:89-96`):
- 2 "threads": 150,4 s contra 119,9 s de 1, com 1,4 vez a memória;
- 8 "threads": 113,6 s contra 94,2 s com o BLAS de uma thread.

O próprio relatório diz que, com 2 ou mais segmentos, o BLAS de uma thread empata ou ganha (`:99`).
Correção: `blasMultithread: segmentos == 1` em `PadroesDaSeparacao.opcoes()`, com um teste; e o texto de ajuda dizer "partes", não "threads".

**H2 · menor · cancelamento sem o padrão do app.** `CancelamentoTests.swift:65` usa só 2 segmentos, e o padrão é 1. O caminho de 1 segmento usa o mesmo mecanismo (`separacao.cpp:168-177`), mas não está na suíte.
Correção: `for segmentos in [1, 2]`.

**H3 · menor · "sem rede" mais forte que o teste.** `MedicaoTests.swift:227` e `:252` só contam a sessão do `GerenciadorDePesos`. Um pedido por outra sessão não seria visto. O relatório diz "0 requisições" (`fase6-relatorio.md:13`, `:102`).
Correção: dizer "nenhum pedido de download dos pesos", ou registrar o `URLProtocol` para o processo todo no teste.

**H4 · menor (processo).** O relatório admite que não houve vermelho antes do código no `GerenciadorDePesos` e no pipeline (`fase6-relatorio.md:165`). As regras do projeto pedem um teste vermelho antes de cada subtask.
Correção: nada a refazer; registrar no checkpoint 26.

## 2. Plano da R5a

**R1 · importante · depende desta chat · copiar os relatórios do worktree.**
Hoje há 3 arquivos sem git em `/Users/thiagosouza/remix-llm-gemini/.kiro/reports/`: `gemini-real-23-3.md`, `revisao-plano-q1-q2.md` e este. Se a cópia já rodou, este falta no `main`.
A pasta do worktree também tem `fase3`, `fase4` e `fase5p2` do `8dc1496`.
Correção: copiar os 3 por nome, sem copiar a pasta inteira. Os logs (`gemini-real.log`, `build.log`) ficam no worktree, que não pode ser apagado, porque `gemini-real-23-3.md:21` aponta para eles.

**R2 · ok · 23.4 só como registro.** A premissa vale: o `gemini-3.7-flash` respondeu pela Interactions API com plano válido (`gemini-real-23-3.md:55-57`). As linhas do design a ajustar estão em `revisao-plano-q1-q2.md`, Achado 13 (não conferi de novo).

**R3 · ok · marcar 23.2, 23.3 e 23.** A chave veio do Keychain, item `RemixStudio.Gemini` (`gemini-real-23-3.md:74`). O 23 só fecha depois do registro da 23.4.

**R4 · importante · checkpoint 24 com a suíte inteira.**
- Roda na árvore com o `0291e92` e com a edição da 23.4, e antes de qualquer código da 30.x. Senão, a prova do 24 mistura código da Q1.
- Com os pesos em `.stems/referencias/pesos/`, a suíte normal agora separa áudio (`SeparacaoComPesosTests`, `CancelamentoTests.separar`, `PipelineTests.separacaoNativa`). Leva cerca de 12 min (525 s + 178 s) e pesa na memória.

Correção: rodar sozinha, sem outra chat compilando. Anotar no 24 o log, os testes pulados e a tabela das 30 linhas do inventário.

**R5 · importante · premissa errada: "copiar os renders sem sirene para `.stems/referencias/qualidade/`".**
A pasta já existe:
- `jobs/5be1a1ff214444f2/` e `jobs/e1358f4eed6c4985/`, com `remix.wav`, `plano.json` e `arranjo.mid`: os originais com sirene, com hash (`tasks.md:76`);
- `triagem-2026-11-28/` e `rodada-captura/`.

A Propriedade 35 lê esses `remix.wav` (`design.md:3450`). Copiar por cima, ou com o mesmo nome, estraga a linha de base da Q1.
Correção:
- Subpasta nova, por exemplo `qualidade/sem-sirene-2026-11-29/<musica>/`, com `plano_sem_sirene.json`, `python_sem_sirene.wav` e um manifesto com SHA-256.
- Fazer isso primeiro, antes de qualquer `swift test` (F6).
- Acrescentar essa pasta à 27.2 e à 27.4 (`tasks.md:634`, `:641`).

**R6 · importante · a ordem nova no `tasks.md` precisa mudar também o grafo.**
O "Task Dependency Graph" no fim (`tasks.md:1043-1069`) põe a Fase 7 nas ondas 53–59, antes da Q1 (60–64) e da Q2 (65 em diante). Ele também põe a Q1 depois do 26 (onda 52), que espera a 25.9 do usuário. Mudar só as seções deixa o grafo contra a ordem nova.
Correção: as ondas da Q1 e da Q2 vão para depois das ondas 46 a 50 (o 24 e a 25.1–25.8) e antes da 53, sem depender da 26. O design só pede a F3 e a tela A/B da F5 para a Q1 (`design.md:3531`). Anotar a escolha do usuário junto da D29 (`design.md:3515`).

**R7 · menor · mover blocos muda as linhas citadas.** Relatórios e revisões citam `tasks.md:NNN`, e esta revisão também.
Correção: uma nota "Ordem de execução" no topo e as ondas novas, sem mover as seções.

**R8 · menor · 30.3, `metricas` com `true`, `false` e `"v2"`.**
Hoje, qualquer valor que não seja booleano vira `true` (`Sources/RemixMotor/ponte/render.cpp:41-43`). Então `"v2"` já "passa" como v1, sem erro.
Correção: aceitar só `true`, `false` e `"v2"`, e recusar o resto com `RM_ERRO_ENTRADA`. Testar `"v3"`, `1` e `null`, e conferir o `render.json` igual byte a byte com `true` e com `"v2"`.

**R9 · menor · 30.3 e 30.5 na Propriedade 26.** A premissa vale: as duas recebem `RMJob` (`Sources/RemixMotor/include/remix_motor.h:114`, `:118`).
O risco é o molde da suíte, que exige `cancelados >= 3` (`CancelamentoTests.swift:34`, `:56`, `:79`). Uma medição de trecho curto acaba antes do cancelamento, e a saída fácil seria afrouxar o limite, o que as regras proíbem.
Correção: entrada longa (uma música real inteira). Na 30.5, conferir também que o cache de `detalhes/` fica intacto ou completo.

**R10 · importante · 30.4 pode repetir o A4.** Medir as diferenças de implementação e fixar a tolerância no mesmo render faz o teste passar por construção.
Correção: calibrar num render (por exemplo Guess) e confirmar no outro (Hot & Sexy). Registrar a tolerância e a origem no manifesto e em `docs/decisoes-limiares.md`.

**R11 · menor · 30.5 contra os números da triagem.** A triagem usou os stems e a análise do Python (`qualidade/triagem-2026-11-28/`; a análise de Hot & Sexy foi refeita, `design.md:3231`). Com os stems nativos, os números mudam.
Correção: no teste, as mesmas entradas da triagem (`.stems/htdemucs/` e `qualidade/triagem-2026-11-28/analise_hot.json`). Elas ficam depois da Fase 7.

**R12 · ok · parar antes da 30.6.** Ela precisa da distribuição dos renders da linha de base (`tasks.md:689`), que só vem com a 31.3 e a 31.4.

**R13 · depende do usuário.** A 25.9 e o 26 seguem abertos (`fase6-relatorio.md:155-156`). A R5a não marca o 25 nem o 26, e não roda a limpeza da linha 169.

## O que não conferi

Não compilei nem rodei testes. Não li linha a linha `GerenciadorDePesos.swift`, `GerenciadorDePesosTests.swift`, `FonteView.swift`, `JanelaPrincipalView.swift` e `VENDOR.md`. Não abri o app. As linhas do design para a 23.4 vêm de `revisao-plano-q1-q2.md`, sem nova conferência. A faixa de nível do A2 é uma conta com o ganho e a SNR medidos, não um teste rodado.
