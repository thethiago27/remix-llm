# Relatório da R14: Q4, tarefa 38 (fontes e skills de produção, sem escuta)

Data: 03/12/2026. Item `it_8a077e58`. Início 18:54 (-04), com 420 min de budget; a pesquisa e os textos fecharam às 19:33, o código às 19:58, e a suíte inteira às 20:12.
Base: `/Users/thiagosouza/remix-llm`, `main` em `6ce19e3` (o fim da R13). Commits locais no `main`, por caminho, um por sub-tarefa, sem push.
Nenhuma escuta pedida, nenhuma pergunta ao usuário, nenhuma sessão A/B, nenhum teste chama a rede ou o Gemini, `.env` e Keychain não lidos, nenhum `rm -rf`. Não toquei em `Sources/RemixStudio/`, em `.kiro/settings/`, `.impeccable`, `site/`, `DESIGN.md` ou `PRODUCT.md`. Fiz só a 38 (38.1 a 38.8); a 39 em diante fica como estava.

## 1. Resumo

| Tarefa | O que entrou | Prova | Commit |
|---|---|---|---|
| 38.1 | `FONTES.md`: 111 fontes, 31 conferidas na fonte primária | seção 2 | `a816b76` (o campo "Usada em" ajustado em `760e763`) |
| 38.4 | `fluxo-do-produtor`, `forma-e-fraseado`, `tensao-e-drop`; o tipo `skill` em `limiares.json` e no leitor | `LimiaresTests.limiaresDeSkill`: vermelho, depois verde | `55a13e8` |
| 38.5 | `grave-808-e-kick`, `espaco-da-voz`, `harmonia-e-afinacao` | Propriedade 31 no bundle | `65c234c` |
| 38.6 | `tempo-e-groove`, `loudness-e-dinamica`, `voz-esticada-e-artefatos`, `efeitos-e-transicoes` | Propriedade 31 no bundle | `42c1d63` |
| 38.7 | `funk-de-baile`, com pesquisa própria (F105 a F107) | Propriedade 31 no bundle | `ddcb3f0` |
| 38.8 | `house-e-vertentes`, com pesquisa própria (F108 a F111) | Propriedade 31 no bundle | `760e763` |
| 38.2 | `CatalogoDeSkills` e o `manifesto.json` das 12 skills | `CatalogoDeSkillsTests` (11): vermelho num stub, depois verde | `6f6e668` |
| 38.3 | Propriedade 31 (`SkillsTests`, 6) | verde, e 4 mutantes pegos | `9fa1bcb` |
| Suíte inteira | uma vez, no `9fa1bcb` | seção 7 | — |

Marquei `[x]` nas 38.1 a 38.8 e na 38, com a nota "Feito em" de cada uma. O commit de docs deste relatório, do `tasks.md` e do `design.md` é o último.

A ordem dos commits seguiu a sugestão do condutor: primeiro a pesquisa e os textos (que não compilam), depois o código do catálogo e a Propriedade 31. Escrevi e testei o catálogo antes de commitar os textos, então cada texto commitado já passou na conferência; o `manifesto.json` entrou com o catálogo, que o define.

## 2. A conferência das fontes (38.1)

`FONTES.md` tem uma entrada por fonte, no formato do Modelo 10 (citação, situação, o que foi conferido ou o que falta conferir, data, onde é usada, observações):

| Grupo | Entradas | conferida | só preprint | a conferir |
|---|---|---|---|---|
| Manuais, livros e guias (material, Seção 3 e 8.1) | F1 a F9 | 2 | 0 | 7 |
| Pilar 1, mixes reais e sistemas (4.1 e 8.2) | F10 a F28 | 5 | 2 | 12 |
| Pilar 2, tensão, drops e groove (4.2 e 8.3) | F29 a F57 | 9 | 2 | 18 |
| Pilar 3, loops e stems (4.3 e 8.4) | F58 a F78 | 0 | 2 | 19 |
| Pilar 4, loudness, tempo e rugosidade (4.4 e 8.5) | F79 a F87 | 6 | 0 | 3 |
| Pilar 5, avaliação (4.5 e 8.6) | F88 a F100 | 0 | 0 | 13 |
| Repositório (triagem, planos de 27/11, `PROMPT_SISTEMA`, especificação Agent Skills) | F101 a F104 | 4 | 0 | 0 |
| Pesquisa de funk (38.7) | F105 a F107 | 2 | 0 | 1 |
| Pesquisa de house (38.8) | F108 a F111 | 3 | 0 | 1 |
| **Total** | **111** | **31** | **6** | **74** |

Como abri: os PDFs com `curl` e o PDFKit do macOS (um script JXA em `.build/tmp/r14/pdftexto.js`, que extrai o texto por página), e as páginas HTML com `web_fetch` ou `curl`. Cópias e textos ficaram em `.build/tmp/r14/fontes/` (47 MB, fora do git). `só resumo` ficou vazio: nenhuma fonte que abri parou no resumo. As 74 `a conferir` dizem o motivo: a maioria eu não abri nesta rodada porque nenhuma regra depende delas. As que tentei e não abriram: o manual do Traktor (HTTP 403), a tese de Ward (HTTP 401), as duas da UPF, de Vega e de Pérez-Fernández (desafio anti-robô), o artigo de Palombini na Dancecult (o download falhou) e o PDF de Lee et al. 2015 (o texto das páginas de resultados não sai do arquivo).

### 2.1 O "F(1,55, 1,47)" de Solberg & Dibben

O número está impresso assim no artigo (Music Perception 36(4), p. 381): "F(1.55, 1.47) = 5.65, p < .01, ηp² = .197". O material copiou certo; quem erra é o artigo. A conta:

| Graus de liberdade | ηp² = F·gl1 / (F·gl1 + gl2) | p (distribuição F) |
|---|---|---|
| (1,55, 1,47), como impresso | 0,856 | ≈ 0,20 |
| (2, 46), sem correção, N = 24 e três seções | 0,197 | ≈ 0,006 |
| (1,55, 35,65), Greenhouse-Geisser, 1,55 × 23 | 0,197 | ≈ 0,012 |

O ηp² publicado só bate com N = 24, e o "p < .01" corresponde aos graus sem correção. Então o 1,47 é erro de impressão. Conta feita em `python3` (integração numérica da distribuição F, sem bibliotecas). As skills usam só o resultado qualitativo: o drop deu resposta de condutância da pele maior que o breakdown (p < .05) e o build-up (p < .01). Também conferi a Tabela 5 (p. 384): a resposta da pele acompanha o fluxo espectral (Spearman 0,832) e não a energia global (0,536, não significativa).

### 2.2 Outras correções do material

| Fonte | O material diz | A fonte diz |
|---|---|---|
| EBU Tech 3342 (F82) | o LRA "não deve ser calculado em trechos < 1 minuto" | programas muito curtos, com silêncio na borda, podem dar LRA enganosamente alto (p. 5); não há duração mínima |
| Gebhardt, Davies & Seeber (F87) | título da extensão de 2016 e URL do DAFx-15 `submission_59` | a URL abre outro artigo (Marchand & Peeters, "Swing Ratio Estimation"); o DAFx-15 deles é o `submission_36`, "Harmonic mixing based on roughness and pitch commonality" |
| Kim et al. 2020 (F10) e Raveform (F14) | "≈ 780 transições em 32 batidas", "−9 dB na banda Low no breakdown" | são leituras das figuras; o texto diz só os picos a cada 32 batidas e que o drop tem a maior energia e o breakdown pouca |
| Turrell et al. 2025 (F38) | drops truncados em 6 s dão valência negativa; sustentar o drop por 8 a 16 compassos | todos os drops do estudo tinham 6 s; o estudo não compara drops curtos e longos, então a regra é inferência (virou `heurística` com `L-DROP-MIN`) |
| Yadati et al. 2014 (F39) | o drop é definido pelo contraste de ±15 s | a Tabela 3 mede a janela de tolerância do acerto, não o contexto que define o drop |
| EDM-CUE (F15) | "Argüello, J." | a primeira autora é Giulia Argüello |

### 2.3 Pesquisa própria (38.7 e 38.8)

O material não cobre gêneros. Para o funk, a fonte mais útil é Caceres, Ferrari & Palombini (2014, RIEB 58): o Volt Mix sai da TR-808 (pp. 183–186), o "Tamborzão puro" da Roland R-8 junta bumbo, tom-tons e congas (p. 195), e a "Ursatz" do DJ Luciano, "tum pa-pá pum pá", diz onde cada batida cai na célula de dois tempos (pp. 195–196). Novaes (2022, Ponto Urbe 30(1)) dá o andamento: perto de 130 BPM, acelerado nos bailes a partir de 2015 e com a primeira base em 150 BPM em 2016 (§5–6). Não achei fonte conferida sobre a sirene e o breque no funk; essas regras são `heurística` (o `PROMPT_SISTEMA` e a triagem). A passagem da Ursatz para os 16 passos do plano é leitura minha, registrada como tal.

Para o house, só achei guias editoriais [C] que abrem sem login (MusicRadar, para UK garage e piano house) e uma reportagem de 2017 sobre o brazilian bass (Correio Braziliense). Nenhum confirma as faixas de BPM do `PROMPT_SISTEMA` além do "about 124bpm" do guia de piano house; o big room usa Smith 2021 (a análise de builds). Tudo em `house-e-vertentes` é `heurística`, menos a regra do kick nos quatro tempos (Senn et al. 2018, conferida).

## 3. As skills (38.4 a 38.8)

Cada `SKILL.md` segue o roteiro do Componente 10 (Quando usar, O que fazer, O que evitar, Exemplos, Como conferir, Fontes), no vocabulário do plano (campos e valores em código), com uma marca no fim de cada regra. Os exemplos ruins são trechos copiados dos planos de 27/11 (só leitura em `.stems/referencias/qualidade/jobs/`); os bons são corrigidos a partir deles, ou construídos e marcados como tal.

| Skill | Corpo (tokens) | Regras | Níveis | Referências | Fontes | Limiares citados |
|---|---|---|---|---|---|---|
| `efeitos-e-transicoes` | 612 | 12 | heurística 9, manual 3 | 2 | F1, F2, F3, F5, F101, F102, F103 | — |
| `espaco-da-voz` | 632 | 10 | heurística 10 | 3 | F22, F59, F83, F84, F101, F102, F103 | `L-HARM-FRAC`, `L-SMR-MIN-DB` |
| `fluxo-do-produtor` | 534 | 11 | heurística 11 | 1 | F23, F101, F103, F104 | — |
| `forma-e-fraseado` | 739 | 12 | heurística 11, validado 1 | 3 | F3, F10, F14, F15, F35, F38, F101, F102, F103 | `L-DROP-MIN`, `L-FONTE-MAX`, `L-FRASE-COMPASSOS` |
| `funk-de-baile` | 697 | 12 | heurística 12 | 3 | F86, F101, F102, F103, F105, F106 | `L-808-VOL`, `L-ESTICAMENTO-MAX`, `L-ESTICAMENTO-MIN`, `L-FUNK-150-BPM`, `L-FUNK-BPM`, `L-FX-POR-BUILD` |
| `grave-808-e-kick` | 699 | 10 | heurística 10 | 2 | F14, F40, F101, F102, F103 | `L-808-VOL`, `L-BAIXO-CONFIANCA-MIN`, `L-GRAVE-SOMA-MENOS-808-MAX-DB` |
| `harmonia-e-afinacao` | 644 | 10 | heurística 9, validado 1 | 2 | F87, F101, F102, F103 | `L-AFINACAO-REFERENCIA-CENTS`, `L-CHOQUE-MAX`, `L-TOM-MARGEM` |
| `house-e-vertentes` | 806 | 14 | heurística 13, validado 1 | 4 | F40, F52, F103, F108, F109, F110 | `L-BIG-ROOM-BPM-MAX`, `L-BIG-ROOM-BPM-MIN`, `L-GARAGE-BPM`, `L-GARAGE-SWING-MAX`, `L-GARAGE-SWING-MIN`, `L-HOUSE-BPM-MAX`, `L-HOUSE-BPM-MIN`, `L-SWING-MAX` |
| `loudness-e-dinamica` | 639 | 9 | formalizado 3, heurística 3, validado 3 | 3 | F14, F36, F37, F56, F79, F80, F81, F82, F101 | `L-BUILD-MAIOR-QUE-DROP-LU`, `L-DROP-IMPACTO-MIN-LU`, `L-TETO-DBFS` |
| `tempo-e-groove` | 667 | 10 | heurística 8, validado 2 | 3 | F40, F51, F52, F86, F101, F102, F103, F105 | `L-GRADE-LOCAL-CONTRASTE-MIN`, `L-SWING-MAX` |
| `tensao-e-drop` | 793 | 12 | heurística 10, validado 2 | 3 | F35, F36, F37, F38, F40, F101, F102 | `L-BUILD-MAIOR-QUE-DROP-LU`, `L-DROP-IMPACTO-MIN-LU`, `L-FX-POR-BUILD` |
| `voz-esticada-e-artefatos` | 573 | 9 | heurística 7, validado 2 | 2 | F17, F22, F69, F86, F101, F103 | `L-CHOPS-LIMITE-SEMITONS`, `L-ESTICAMENTO-MAX`, `L-ESTICAMENTO-MIN` |

- São 131 regras nos `SKILL.md` e 51 linhas marcadas nas referências: 182 marcas (heurística 142, validado 29, formalizado 7, manual 4). Toda regra `validado` ou `formalizado` cita só fontes conferidas.
- O resumo do catálogo (nome e descrição das 12) tem cerca de 1.013 tokens, abaixo de 1.500. O maior corpo tem 806 tokens, abaixo de 3.000.
- As 18 linhas novas de `limiares.json` são do tipo `skill`, todas "a validar", com a origem e a fonte de cada número. Os nomes seguem os que o lint da Q4 usa (Algoritmo 9). Os de gênero (`L-FUNK-BPM`, `L-HOUSE-BPM-*` e os outros) servem às skills de gênero.
- O texto das skills é rascunho, como diz a 38.4: o que só a escuta decide fica `heurística`, e a revisão por A/B é da tarefa 41.

## 4. O catálogo (38.2)

`Sources/RemixCore/Qualidade/Skills/CatalogoDeSkills.swift`, com a interface do design (`Skill`, `CatalogoDeSkills.carregarDoBundle`, `resumoParaInstrucao`, `corpo(_:referencia:)`, `ErroDeSkill`) e o que faltava para o Diagnóstico e os testes (`foraDoCatalogo`, `SkillForaDoCatalogo.mensagem`, `ErroDeSkill.mensagem`, `OrcamentoDeSkills`, `carregar(de:limiares:orcamento:)`).

| Confere | Como |
|---|---|
| frontmatter | subconjunto de YAML: `chave: valor` numa linha e o `metadata` indentado; só os campos da especificação (F104); `name` de 1 a 64 caracteres em `a-z`, `0-9` e hífens simples, igual ao diretório; `description` de 1 a 1.024; `metadata` só com textos (um valor sem aspas que o YAML leria como número, booleano ou nulo, ou com ": " ou " #", não é texto); `metadata.versao` semver |
| roteiro | as seis seções, na ordem, e nenhuma outra |
| evidência | toda linha de lista de "O que fazer", "O que evitar" e das referências `.md` termina com `[nível · transferência · referências]`; cada `F<n>` existe em `FONTES.md` e cada `L-…` em `limiares.json`; `validado` e `formalizado` só com fonte `conferida`; a seção Fontes lista exatamente as fontes das marcas |
| números (D28) | um algarismo numa regra (fora de código e de datas) pede um limiar `calibrável`, salvo regra `direta` só com fontes conferidas; em "O que fazer", o texto mostra o valor de cada limiar `skill` citado |
| arquivos | referências só em pastas, a um nível do `SKILL.md`, `.md` ou `.json`; cada uma citada no `SKILL.md` e cada citação existente; exemplos em JSON válido |
| manifesto | a versão, o conjunto de arquivos, o SHA-256 e os tokens de cada arquivo da versão em uso |
| orçamento | corpo até 3.000 tokens e menos de 500 linhas; `fluxo-do-produtor` até 1.000; cada referência até 2.000; 4 caracteres (escalares Unicode) por token |

Uma skill que falha fica em `foraDoCatalogo` com todos os motivos, e as outras seguem. `FONTES.md`, `manifesto.json` ou `limiares.json` ausentes ou mal formados são `ErroDoCatalogo`, porque sem eles nenhuma skill pode ser conferida.

## 5. A Propriedade 31 (38.3)

`Tests/RemixCoreTests/SkillsTests.swift`:

| Teste | O que mostra |
|---|---|
| bundle real | as 12 skills entram, nenhuma de fora, com nome, descrição, versão, orçamento, referências a um nível e exemplos |
| evidência no bundle | uma conferência independente das 182 marcas (sem usar a do catálogo) |
| retrato do resumo | o resumo tem os mesmos bytes a cada carga e o SHA-256 do retrato da versão 0.1.0 do bundle |
| retrato das versões | cada skill com a versão do retrato tem o hash do retrato: hash novo com versão velha reprova |
| mutações geradas | 27 tipos de mutação (frontmatter, manifesto, marcas, números, referências, roteiro, Fontes e orçamento), 160 casos, com a linha e o valor variando: a skill mudada fica fora com o motivo certo, e a vizinha boa entra |
| boas geradas | 1 a 4 skills boas, com descrição e marca variando, 60 casos: todas entram, em ordem de nome, e o resumo tem os mesmos bytes a cada carga |

## 6. TDD: vermelho, verde e mutantes

Logs em `/Users/thiagosouza/remix-llm/.build/tmp/r14/`, com o código de saída da trava em `<passo>.codigo`.

| Passo | Log | Resultado |
|---|---|---|
| tipo `skill`, vermelho | `limiares-vermelho.log` (código 1) | 4 falhas, todas "tipo desconhecido" (o bundle já tinha os limiares de skill) |
| tipo `skill`, verde | `limiares-verde.log` (código 0) | `LimiaresTests` (5) e `VerificadorTests`, `PortoesDoVerificadorTests`, `ReparosTests` e `DiagnosticoTests` (20), que leem o `limiares.json` |
| 38.2 vermelho | `38.2-vermelho.log` (código 1) | stub com a mesma interface e sem conferência: os 11 testes falham, 52 problemas |
| 38.2 verde | `38.2-verde.log` (código 1), `38.2-verde2.log` (erro de compilação do teste), `38.2-verde3.log` (código 0) | a primeira rodada achou um erro do teste (o orçamento apertado derrubava também a vizinha); corrigido o teste, 11 verdes |
| 38.3 | `38.3-primeira.log` (código 0) | 17 testes em 2 suítes (as 6 da Propriedade 31 e as 11 da 38.2) |
| mutante 1: sem a conferência de `conferida` | `mutante1.log` (código 1) | 6 problemas: validado com fonte a conferir, formalizado com só preprint e a mutação gerada `validadoSemConferida` |
| mutante 2: sem a conferência do SHA-256 | `mutante2.log` (código 1) | 3 problemas: o texto mudado sem mudar a versão e a mutação `hashDivergente` |
| mutante 3: o resumo em ordem invertida | `mutante3.log` (código 1) | 2 problemas: a ordem fixa e o retrato do resumo |
| mutante 4: sem a regra dos números | `mutante4.log` (código 1) | 5 problemas: número sem limiar e a mutação `numeroSemLimiar` |

Os mutantes foram feitos depois dos commits e desfeitos com `git checkout` do arquivo; nenhum foi commitado, e o `git status` ficou limpo depois de cada um. Antes do código, chequei os textos com um rascunho em Python das mesmas regras (`.build/tmp/r14/checar_skills.py`). Ele achou três problemas: duas regras com `voicing` "5" e "7" fora de código, que corrigi nos textos, e uma data (27/11) contada como número, que levou à exceção das datas. Os testes de verdade são os do Swift.

## 7. Suíte inteira

Uma vez, depois de todo o código e dos mutantes desfeitos, no commit `9fa1bcb`: `swift test --disable-sandbox --parallel --num-workers 3` em `macos/RemixStudio`, com `TMPDIR=/Users/thiagosouza/remix-llm/.build/tmp`, pela trava, das 19:58:30 às 20:12:29. Log: `.build/tmp/r14/suite.log`; código de saída 0 em `suite.codigo`; commit em `suite.commit`.

| Alvo | Testes | Suítes | Tempo | Falhas |
|---|---|---|---|---|
| `RemixMotorTests` | 304 | 81 | 629,1 s | 0 |
| `RemixCoreTests` | 249 | 48 | 206,0 s | 0 |

- Contra a R13 (303 e 232): no motor entrou `LimiaresTests.limiaresDeSkill` (1); no núcleo, `CatalogoDeSkillsTests` (11) e `SkillsTests` (6), em duas suítes novas.
- Os 23 testes pulados são os das suítes ligadas por variável, os mesmos da R13.
- Nenhum `.skip`, nenhum `.disabled`, nenhuma tolerância mexida. Nos testes antigos, só `LimiaresTests` ganhou um teste; os que leem o `limiares.json` (o verificador, os reparos e o Diagnóstico) seguem iguais.

## 8. Itens protegidos

Retrato antes do meu primeiro build (19:35) e depois da suíte (20:13), em `.build/tmp/r14/antes-*` e `depois-*` (nome, tamanho e data de cada arquivo), comparados com `cmp`.

| Item | Resultado |
|---|---|
| `.stems/` | 337 arquivos, iguais |
| `exemplos/` | 7 arquivos, iguais |
| `.env` | só tamanho, data e inode (68 bytes, inode 31606801), sem ler o conteúdo; iguais |
| `~/Library/Application Support/RemixStudio/` | 205 arquivos, iguais (os projetos e as sessões A/B do usuário estão aí) |

Li, sem mudar, os planos de 27/11 em `.stems/referencias/qualidade/jobs/` para os exemplos. Os testes novos usam o bundle e pastas temporárias em `TMPDIR`; nenhum lê `.stems/` ou o armazém do app.

## 9. Trava de build e disco

Todo `swift test` rodou pelo `/Users/thiagosouza/.remix-llm-trava/trava-build.sh`, em segundo plano, com `TRAVA_CHAT`, o PID em `<passo>.pid` e o código em `<passo>.codigo`, lido depois de cada rodada. Os códigos foram 0 ou 1 (teste vermelho, mutante ou erro de compilação). Não esperei pela trava, não mandei sinal ao script, e o Mac não dormiu. Conferi o `df -h` antes de cada build: entre 8,1 e 9,4 GB livres antes da suíte. Durante a suíte, um vigia só de leitura (`vigia-disco.sh`, sem mandar sinal a ninguém) gravou o espaço livre a cada 30 s em `vigia-disco.log`: o mínimo foi 4,2 GB às 19:59:10 (o swap cresce nos primeiros minutos), nunca abaixo do limite de 2 GB, e a suíte terminou com 6,9 GB. Minha saída em `.build/tmp/r14/` tem 47 MB (as cópias das fontes, os logs e os rascunhos); não apaguei nada, porque o disco não chegou perto do limite e os logs são a prova do TDD.

## 10. Decisões e desvios do texto

1. **A gramática das marcas** está no `design.md` (Componente 10, "Feito na R14"). A transferência é obrigatória menos na `heurística`, como no exemplo `[heurística · calibrável: L-DROP-MIN]` do design.
2. **A regra dos números** do design ("uma regra com número sem limiar registrado reprova o teste") ganhou três detalhes: códigos e datas não contam; a exceção do D28 ("salvo quando a fonte valida aquele uso específico") é a regra `direta` com fontes conferidas; e, em "O que fazer", o texto mostra o valor de cada limiar `skill` citado, para o texto não divergir do `limiares.json`. Os anti-exemplos de "O que evitar" citam os números medidos e não precisam mostrar o valor do limiar.
3. **O tipo `skill` em `limiares.json`.** Os tipos eram `motor`, `portao_suave` e `portao_duro`; os números das skills não são nenhum deles. O leitor ganhou o caso, e os 18 ficam "a validar".
4. **"Hash novo com versão velha reprova"** é o retrato das versões no teste: o manifesto guarda só a versão em uso, e um manifesto regravado sem mudar a versão passaria na conferência do catálogo. O retrato é o registro de fora do bundle.
5. **O Diagnóstico.** A skill inválida sai em `foraDoCatalogo` com a mensagem do Error Scenario 15. Não mexi na tela (`Sources/RemixStudio/`): a área de skills do painel é da 40.6, que monta "Diagnóstico com lint, verificador, skills carregadas e consumo do orçamento", e a mudança não teria teste nem clique conferido aqui.
6. **O frontmatter sem dois-pontos.** Quatro descrições tinham ": " sem aspas, o que um leitor de YAML não aceita; reescrevi sem os dois-pontos, e o catálogo passa a recusar esse caso.
7. **Exemplos em JSON.** Os exemplos são trechos (seções, cabeçalho), não planos completos; o catálogo confere que são JSON válido, não que validam como plano.
8. **FONTES.md cobre a seção 8 inteira.** As Seções 3 a 5 e a matriz citam as fontes da lista de referências; incluí todas as entradas da lista (algumas são citadas só nas Seções 2 e 6) para nada ficar sem entrada, com "Usada em: nenhuma skill" onde vale.
9. **`design.md`.** Acrescentei a conferência do F(1,55, 1,47) ao D28 e o bloco "Feito na R14" ao Componente 10. `requirements.md` não mudou.

## 11. Fora do escopo e riscos

- Não fiz: a 39 em diante (lint, ferramentas, planejador v2, `PROMPT_SISTEMA_V2`, telas), sessões, escutas, push.
- Risco: o conteúdo é rascunho. 142 das 182 marcas são `heurística`; nenhuma regra foi ouvida no A/B, que é da tarefa 41.
- Risco: 74 fontes ficaram `a conferir`. Nenhuma regra `validado` ou `formalizado` depende delas, mas algumas regras `heurística` as citam como contexto (Ward, Vega, Lee et al., o manual do Traktor e a documentação da DJM).
- Risco: os 18 limiares de skill são pontos de partida sem fonte que dê o número (salvo o 130 e o 150 do funk, o 124 do piano house e a faixa de 0,90 a 1,10 de Ishizaki, que vêm de fontes conferidas, de outro contexto).
- Risco: a estimativa de tokens é 4 caracteres por token; em português com acentos, a contagem real pode ser maior. O teste com a contagem da API é da 40.5.
- Risco: a leitura do tamborzão em 16 passos (F105) é minha; o A/B decide.
- Não conferi o texto das skills dentro de uma sessão do planejador: o v2 ainda não existe.

## 12. Como desfazer

Em `/Users/thiagosouza/remix-llm`, do mais novo para o mais velho. O commit de docs (este relatório, o `tasks.md` e o `design.md`) é o último; ele não precisa sair para o resto voltar.

```bash
git revert --no-edit 9fa1bcb 6f6e668 760e763 ddcb3f0 42c1d63 65c234c 55a13e8 a816b76
```

| Commit | O que desfaz |
|---|---|
| `9fa1bcb` | a Propriedade 31 (`SkillsTests`) |
| `6f6e668` | o `CatalogoDeSkills`, o `manifesto.json` e os testes da 38.2 |
| `760e763` | `house-e-vertentes`, os limiares de house e o "Usada em" do `FONTES.md` |
| `ddcb3f0` | `funk-de-baile` e os limiares de funk |
| `42c1d63` | as quatro skills da 38.6 e os limiares delas |
| `65c234c` | as três skills da 38.5 e os limiares delas |
| `55a13e8` | as três skills da 38.4, os primeiros limiares de skill e o tipo `skill` no leitor |
| `a816b76` | o `FONTES.md` |

Nada fora do repositório muda: as skills não são lidas pelo app ainda, e nenhum projeto ou sessão do usuário depende delas.
