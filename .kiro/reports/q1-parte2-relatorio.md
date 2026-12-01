# Relatório da R5b: segunda parte da Q1 (30.6, 31.1 a 31.4, com Q1, Q2, Q3, M2 e M3)

Item `it_634e32bd`. Começou em `96259ed` (`main`), 30/11/2026 às 15:32 (-04). Os commits são locais, sem push. Os logs de vermelho e de verde estão em `/Users/thiagosouza/remix-llm/.build/tmp/r5b/`.
Não marquei o 25, o 26, a 31.5 nem o 32, e não pedi escuta a ninguém. Não rodei `caffeinate`. Não li o `.env` nem o Keychain, e nenhum teste Swift chama Python nem lê `remixer/`.

## Resumo

| Item | Resultado |
|---|---|
| Q1, Q2, Q3, M2, M3 | feitos, com vermelho por mutante e verde |
| 31.2 job `prepararAB` (só versões de plano, perfil v1) | feito |
| 31.3 quatro projetos, separação e análise nativas das duas músicas novas, planos pelas regras | feito |
| Render v1 das 4 músicas com `"v2"` | feito (6 a 12 s cada) |
| 30.6 limiares | feito, todos os portões "a validar" |
| 31.1 pipeline grava `metricas-v2.json` (B2) e painel Diagnóstico | feito; a tela compila, ninguém a viu |
| 31.4 sessões | duas reaproveitadas, uma de preferência nova, proposta do par escrita |
| Suíte inteira | verde, rodou **depois** de todo o código (ver seção 8) |
| `tasks.md` | 30.6, 31.1, 31.2, 31.3 e 31.4 em `[x]`; 31.5, 32, 25 e 26 intocados; 30.6 saiu da onda 53 |

## 1. Cada subtask: teste, vermelho, verde, commit

O vermelho das correções (testes novos sobre código que já existia) vem de **mutantes temporários no C++**, feitos e desfeitos com `git checkout`. Não são testes escritos depois do código sem prova: cada teste novo reprovou com o defeito e passou sem ele.

| Subtask | Commit | Teste | Vermelho | Verde |
|---|---|---|---|---|
| Q1 + M2 (choque, Δ fluxo, `#require` da redução de ganho, da parcela e do SMR) | `dfab401` | `MetricasV2Tests`: `deltaFluxoComEspectroNovo`, `choqueSintetico`, `planosSorteados` | `q1-vermelho-mutante1.log` (fluxo e choque sempre 0); `q1-m2-vermelho-mutante2.log` (as 4 chaves nulas) e um mutante por chave (`q1-m2-vermelho-mutante-grave_parcela_do_pico.log`, `...smr_presenca_db_por_compasso.log`, `...choque_por_compasso.log`) | `q1-m2-verde.log` (15 testes) |
| Q3 (entradas dentro de `.stems/referencias/`) | `043392b` | `EntradasDaTriagemTests`; a Propriedade 35 e os detalhes contra a triagem leem de `qualidade/entradas-2026-11-30/` | `q3-vermelho.log` | `q3-verde.log`: as duas suítes da triagem **passed**, não skipped |
| Q2 (cancelar `rm_detalhar_analise` direto) | `3677c12` | `CancelamentoTests/detalharAnaliseDireto`: decodifica antes do laço, cancela de dentro do callback de progresso em 6 cortes, conta só o que veio depois do progresso "detalhes da análise" | `q2-vermelho-mutante.log`: com um motor que ignora o job o teste **antigo passa** (61,9 s) e o novo reprova nos 6 cortes | `q2-verde.log` |
| M3 (pYIN do baixo exige o observado) | `77d75aa` | `DetalhesDaTriagemTests`: `iguais == total` (40 de 40 em Guess, 48 de 48 em Hot & Sexy) | `m3-vermelho-mutante.log`: com 1 compasso trocado (38 de 40, 95%) o teste antigo passava e o novo reprova | `m3-verde.log` |
| 31.2 job `prepararAB` | `da95a2e` | `PreparoDeVersoesABTests` (5 de trechos, 1 de job com motor), `FilaDeJobsTests` | `312-vermelho-compilacao.log` (API que não existia) | `312-verde.log` (41 testes) |
| 31.1, parte do pipeline (B2, Propriedade 25) | `54a275c` | `PipelineTests/metricasV2NoProjeto` | `311-pipeline-vermelho.log` (`metricas-v2.json` ausente do render) | `311-pipeline-verde.log`; `311-vizinhos-pipeline.log` (12 testes do pipeline) |
| 31.3 passos da linha de base | `e22c2dd` | `LinhaDeBaseQ1Tests` (`REMIX_Q1_PARTE2=1`, fora da suíte normal) | n/a: é operação sobre dados do usuário, não comportamento novo | logs `313-passo1.log` a `313-passo4.log`, `306-passo5.log`, `314-passo6.log` |
| 30.6 limiares (B7, B8) | `186fa49` | `LimiaresTests` (4), `PortoesSuaves` | `306-vermelho.log` (portões ausentes do JSON); mutantes `306-vermelho-mutante-json.log` (JSON diz -25), `...-cpp.log` (C++ usa -23) e `...-portao.log` (valor de um portão trocado) | `306-verde.log`; `306-311-verde-e-vizinhos.log` |
| 31.1, painel | `edb55f8` | `DiagnosticoTests` (3) sobre `DiagnosticoDoRender` | modelo e teste foram escritos juntos; o vermelho veio depois, por mutante: `311-painel-vermelho-mutante.log` | `311-painel-verde.log` |

Sobre a ordem do M9: no painel (31.1) o código e o teste nasceram juntos, e a prova de vermelho veio por mutante depois. Nas outras subtasks o teste veio antes.

Ordem trocada em relação ao pedido: o pipeline gravar o `metricas-v2.json` (parte da 31.1, B2) foi feito **antes** do render da 31.3, porque os 4 renders precisavam sair do pipeline do app já com o arquivo. O painel (a outra parte da 31.1) veio depois do 30.6, como pedido.

## 2. Entradas vizinhas que chegam ao mesmo código

| Mudança | Quem mais chega lá | O que rodei |
|---|---|---|
| Choque e Δ fluxo (testes) | `choquePorCompasso` pelo render com `"v2"`; `fluxoEspectral` por `rm_medir_audio` e pelo render (seções drop) | `MetricasV2Tests` (todas), `MetricasV2DaTriagemTests`, `CancelamentoTests/medirMetricasV2`, `PipelineTests`, suíte inteira |
| Cancelamento dos detalhes (Q2) | `rm_detalhar_analise` pelo cache (`detalharComCache`) e pelo motor direto | os dois testes (o antigo ficou como está) |
| Entradas da triagem (Q3) | `MusicaReal.stems()`, `mp3DoMix()` e `planoDoJob` também servem a `ParidadeDoRenderComMusicasReaisTests`, `AnaliseRealTests`, `SeparacaoTests`, `CancelamentoTests` e, por variável de ambiente, `AudicaoTests` | as duas suítes da triagem e `EntradasDaTriagemTests` na hora; o resto só na suíte inteira. `AudicaoTests` não rodou (variável desligada) |
| pYIN do baixo (M3) | só `DetalhesDaTriagemTests` | idem |
| `AcaoDoJob`, `OpcoesDoJob`, `OrigemAB.plano`, `renderizar` com versão | `FilaDeJobsTests` (lista as ações), `ABTests` (Codable da origem), `PipelineTests` (12), `ImportacaoPython` (usa o pipeline), `ABInicioView` e o store do app (compilam) | todos rodaram |
| `"v2"` no pipeline | `EstudioTests` (lê o `render.json`), `PlanosExistentesTests`, o `RenderDoProjeto.arquivos` | `PipelineTests` e suíte inteira |
| Constantes do C++ movidas para `calibraveis.hpp` (30.6) | `detalhes.cpp` e `metricas/v2/render.cpp`: tudo que mede detalhes e métricas v2 | `DetalhesTests`, `DetalhesDaTriagemTests`, `MetricasV2*`, `CancelamentoTests`, paridade do render, suíte inteira |

## 3. Invariantes

- Paridade do render v1 com o Python (16.2): `Paridade do render com o Python (música sintética)` e `(músicas reais)` passaram na suíte inteira. Nenhuma tolerância mudou: `git diff 96259ed HEAD` não toca `Tests/Referencias/` nem `tolerancias_definitivas.json`.
- SHA-256 de antes e de depois iguais (43 arquivos): `18C9FD48...`, `FB5638F9...` (o "Projeto 2", que também já existia) e as 4 sessões da 25.9 (`68CB9DFE`, `70DED7C5`, `43B585A4`, `3955B446`). Lista em `sha256-antes.txt` e `sha256-depois.txt`; o script é `verificar-sha.sh`. Conferido de novo depois da suíte.
- Nenhum `.skip`, `.only`, `.disabled` nem `withKnownIssue` no `Tests/`.

## 4. Os quatro projetos (31.3): o que criei e como desfazer

Em `~/Library/Application Support/RemixStudio/Projetos/`. A pasta já tinha **2** projetos, e não 1 como a revisão dizia: `18C9FD48...` ("Projeto 1", música JENNIE) e `FB5638F9...` ("Projeto 2", Power Trip). Nenhum é de uma das 4 músicas, e os dois ficaram iguais.

| Música | Projeto | Planos (versão: origem, rótulo) | Renders |
|---|---|---|---|
| Guess | `0F9B97ED-828C-4CA1-BAB8-58DDCA96BD99` | 1 importado do Python (com sirene); 2 importado "python (sem sirene)"; 3 regras "regras house 124 BPM"; 4 regras "regras big_room 124 BPM" | Python (linha de base), v1 dos planos 2, 3 e 4 |
| Hot & Sexy | `63B82031-C580-4856-BB09-359398E9FE65` | os mesmos 4, mais a versão 5 (ver abaixo) | idem |
| Danceteria | `268EE13E-AB14-44C6-94EA-16EA97814C3C` | 1 regras house 124 BPM; 2 regras big_room 124 BPM | v1 dos planos 1 e 2 |
| I'm your girl right | `E6DF385C-F47F-4FF9-A7A9-95578C31A625` | idem | idem |

- Guess e Hot & Sexy vieram da `ImportacaoPython`, com os jobs de 27/11 (`5be1a1ff214444f2` e `e1358f4eed6c4985`), a análise nativa e o plano validado contra ela. Danceteria e I'm your girl right foram criadas pelo mesmo `criar` mais `importarMusica` que o app usa: a `importar()` cria o projeto de toda música das sessões, então não usei um caminho separado.
- O plano do Python sem sirene é a cópia de `qualidade/sem-sirene-2026-11-29/`, conferida pelo SHA-256 do manifesto de lá. M7: os 4 SHA-256 dessa pasta são `guess/plano_sem_sirene.json` `849d112b90f649857b149a017e74729cf5ead6aed38e308569f8de48a17e3c7a`, `guess/python_sem_sirene.wav` `ee4734c656108121224afafd8d4a9111c02cc071b10452e70afaf753f30f4498`, `hot-sexy/plano_sem_sirene.json` `349cef8754220f4602b5198d3e29b955c065acbfe7e9a7e3b2db8e98d6a94e2c` e `hot-sexy/python_sem_sirene.wav` `60c29307fd3f46259f1ddfe3b371ffd579b67466d30dd28890d112e9a705844f`.
- Separação nativa, sem baixar nada (os pesos já estavam em `Modelos/` e o passo reprova se não estiverem verificados): Danceteria em 493 s, I'm your girl right em 299 s. Análise nativa: Danceteria 120,01 BPM, 5 seções, 118 compassos, Sol menor; I'm your girl right 181,42 BPM, 10 seções, 128 compassos, Fá menor. O pico de memória da separação não foi medido; antes de cada uma o `resource_status` dizia 5,3 a 6,8 GB livres, postura "ample", sem pressão.
- Planos pelas regras, sem Gemini (decisão do usuário): estilo `house` a 124 BPM (B6, o padrão do app), registrado no rótulo `regras house 124 BPM` de cada versão. Nenhum plano das regras (house e big_room) tem sirene; por isso não fiz cópia sem sirene deles. Para Guess e Hot & Sexy a versão que vai à escuta como base é a 2 (cópia sem sirene).
- Render v1 com `"v2"` do plano de escuta de cada música: Guess 12 s, Hot & Sexy 10 s, Danceteria 7 s, I'm your girl right 6 s (`renders-da-linha-de-base.json`).

**Como desfazer** (eu não rodo `rm -rf`; são comandos para você, ou o botão "Apagar projeto" e o ícone da lixeira do A/B no app):

```
rm -r "$HOME/Library/Application Support/RemixStudio/Projetos/0F9B97ED-828C-4CA1-BAB8-58DDCA96BD99"
rm -r "$HOME/Library/Application Support/RemixStudio/Projetos/63B82031-C580-4856-BB09-359398E9FE65"
rm -r "$HOME/Library/Application Support/RemixStudio/Projetos/268EE13E-AB14-44C6-94EA-16EA97814C3C"
rm -r "$HOME/Library/Application Support/RemixStudio/Projetos/E6DF385C-F47F-4FF9-A7A9-95578C31A625"
rm -r "$HOME/Library/Application Support/RemixStudio/AB/3313CB83-7A2E-4DF6-B956-12B0C3AFCB35"
```

Caches criados hoje (saem pelo "Limpar caches" de Ajustes ou à mão): `~/Library/Caches/RemixStudio/stems/htdemucs/` (Guess e Hot & Sexy do Python, 97 MB e 128 MB), `stems/htdemucs-cpp/Danceteria_-_Madonna_d55ef8d5` (317 MB) e `I_m_your_girl_right_-_Tove_Lo_79652eab` (228 MB), 4 arquivos novos em `analises/` e 4 em `detalhes/`. A separação é determinística: dá para refazer com os mesmos pesos.
Dados locais fora do git: `.stems/referencias/qualidade/entradas-2026-11-30/` (252 MB, 13 arquivos, manifesto SHA-256) e `.stems/referencias/qualidade/linha-de-base-v1-2026-11-30/` (4 `metricas-v2.json` e 4 `detalhes.json`, manifesto SHA-256). Estão ignorados pelo git; a cópia de segurança da 27.4 precisa incluí-los (27.2 e 27.4).
Tamanhos: os 4 projetos ocupam 175, 177, 92 e 70 MB; a sessão nova 37 MB.

Dois fatos que não são meus:
- O projeto do Hot & Sexy tem a **versão 5** do plano (regras, igual à 3), criada às 16:30:40, fora dos meus passos. Provavelmente alguém abriu o app e planejou. Não apaguei.
- A análise nativa deu **181 BPM** para I'm your girl right (provável tempo dobrado ou quebrado). O plano a 124 BPM estica o áudio por uma razão grande; vale ouvir esse sintoma na 31.5. Não há análise do Python dessa música para comparar.

## 5. Limiares (30.6)

`Sources/RemixCore/Recursos/Skills/limiares.json`, lido por `Limiares` (`Sources/RemixCore/Qualidade/Limiares.swift`), 17 entradas.

**Nove do motor** (B7): os números do C++ passaram para uma definição só (`Sources/RemixMotor/comum/calibraveis.hpp`), e `rm_diagnostico("limiares_do_motor")` devolve o que o motor usa. O teste liga cada um ao JSON, nos dois sentidos (ids e valores). Os valores: `L-VOZ-PAUSA-DB` -24 (herdado do `_DetectorDePausas` do Python), `L-VOZ-PAUSA-MIN-S` 0,12 (definição da Q1), `L-PRESENCA-DE-HZ` 1600 e `L-PRESENCA-ATE-HZ` 4000, `L-CHOQUE-RMS-MIN` 0,0001, `L-EMENDA-VOZ-QUIETA-DB` 30, `L-LIMITER-FAIXA-ATIVA-DB` 30, `L-GRAVE-FAIXA-ATIVA-DB` 10 e `L-GRAVE-CORTE-HZ` 120 (os cinco últimos herdados dos scripts m1, m6 e m7 da triagem de 28/11). Cada um tem origem e data. Ficam **fora** do JSON, de propósito, as definições de método (janelas, hops, FFT, tabela de bandas, faixa do pYIN, bloco de 8 compassos, o piso de 1e-12).

**Oito portões suaves**, todos "a validar" (B8): cada um é o P10 (mínimo) ou o P90 (máximo) dos itens de **Guess** (música de calibração, render v1 do plano sem sirene). As outras três músicas confirmam quando o limiar marca no máximo 30% dos itens delas. A distribuição de cada música (n, mínimo, P10, P50, P90, máximo e quantos itens marca) fica no JSON, e um teste recalcula tudo a partir dos `metricas-v2.json` e `detalhes.json` copiados com SHA-256.

| Limiar | Valor | Confirmado em | Não confirmado em |
|---|---|---|---|
| `L-DROP-IMPACTO-MIN-LU` (mínimo) | -1,242 LU | Hot & Sexy, I'm your girl right | Danceteria (marca 2 de 2) |
| `L-BUILD-MAIOR-QUE-DROP-LU` (máximo) | 0,917 LU | as 3 | nenhuma |
| `L-SMR-MIN-DB` (mínimo) | -34,19 dB | as 3 | nenhuma |
| `L-SMR-FRACAO-MAX` (máximo) | 0,25 | as 3 | nenhuma |
| `L-GRAVE-SOMA-MENOS-808-MAX-DB` (máximo) | 2,206 dB | Hot & Sexy | Danceteria, I'm your girl right |
| `L-CHOQUE-MAX` (máximo) | 0,188 | Hot & Sexy, I'm your girl right | Danceteria (marca 20 de 40) |
| `L-EMENDA-QUEDA-MAX-DB` (máximo) | 12,87 dB | Hot & Sexy | Danceteria, I'm your girl right |
| `L-GRADE-ATRASO-MAX-MS` (máximo) | 5,2 ms | nenhuma | Hot & Sexy, Danceteria (I'm your girl right não tem blocos com contraste de pelo menos 2) |

Leitura honesta, para ninguém tratar esses números como definitivos:
- Os portões de seção têm de 2 a 8 itens por música. A "confirmação" aí quase não mede nada.
- Os dois portões do SMR "confirmam" só porque marcam 0 itens nas outras músicas. O P10 de Guess (-34 dB) pega compassos em que a voz quase não existe; em Hot & Sexy o menor SMR é -2,6 dB.
- Nos renders de Danceteria e I'm your girl right o SMR chega a +58 a +62 dB: o "resto" fica quase mudo em 1,6 a 4 kHz naquelas seções. Não mexi no motor; é um sintoma a olhar.
- Só 4 dos 8 portões confirmam em pelo menos duas outras músicas, e o da grade não confirma em nenhuma.
- Eles só valem depois da escuta da 31.5. Mudar um limiar depois disso exige o registro do D28.

## 6. Pipeline e painel (31.1)

- O render do pipeline pede `"v2"` e grava `metricas-v2.json` ao lado do `render.json`; o arquivo entra em `RenderDoProjeto.arquivos`. O `render.json` e as métricas v1 não mudam (já eram testados byte a byte).
- `DiagnosticoDoRender` (`RemixCore`, com teste) vira a tabela por seção e os pontos por compasso (SMR da voz e choque). `DiagnosticoView` desenha isso sobre a forma de onda e deixa vazias as áreas de lint, verificador, skills e orçamento ("vazio até a Q2" ou "Q4"). O store lê o `metricas-v2.json` do render aberto; render sem o arquivo (os do Python) não mostra o painel.
- **Não abri o app.** Não há teste de interface, então o desenho (cores, escalas fixas de -12 a +12 dB do SMR e 0 a 1 do choque) não foi visto por ninguém.

## 7. Sessões A/B (31.4) e a proposta para a 31.5

**ABX da linha de base (B4): reaproveitei `70DED7C5` (Guess) e `3955B446` (Hot & Sexy)**, as sessões "completo" da 25.8. Não criei nenhuma sessão repetida do mesmo par. A diferença que está registrada no texto da 31.4: elas comparam o render do Python **refeito sem sirene** contra o v1 todo nativo (análise e separação nativas), e **não** o `remix.wav` de 27/11, que tem sirene. Os dois lados estão sem sirene, como o usuário mandou. Só cobrem as músicas que têm job em `.stems/gui`: Danceteria e I'm your girl right não têm render do Python e ficam sem ABX da linha de base.

> **Aviso:** `3955B446` está `revelada: true`, com 8 respostas de 12 a 24 s cada, gravadas em 29/11 às 17:20. Não sei quem respondeu (o pedido de escuta da Fase 6 foi às 21:17 e o usuário adiou às 21:42). Não toquei nela. Se foram respostas de teste e não do usuário, esse ABX não vale como linha de base e precisa de uma sessão nova do mesmo par (decisão de quem manda, não minha).

**Preferência (B5), a proposta para aceitar ou trocar na 31.5:** as regras `house` a 124 BPM (A, linha de base) contra as regras `big_room` a 124 BPM (B, candidata), perfil v1, nas 4 músicas, sem sirene, sem custo. Escolhi esse par porque existe nas 4 sem Gemini e `big_room` muda grave e arranjo de modo claro, o que dá ao usuário o que anotar por sintoma. A alternativa é reduzir a sessão a Guess e Hot & Sexy, ou trocar o preset B (`funk`, `garage`, `brazilian_bass` e `piano_house` também existem). Preparada pelo job `prepararAB`: sessão `3313CB83-7A2E-4DF6-B956-12B0C3AFCB35` (semente 20261130, 3 repetições, 2 controles, 8 estímulos, 14 ensaios, não revelada, nenhuma resposta). Os trechos têm a mesma duração nos dois lados (19,35 s; 14,63 s em I'm your girl right) e a loudness ficou igualada em -9,95 LUFS (só atenuação).

## 8. Suíte inteira

- Comando: `cd macos/RemixStudio && TMPDIR=/Users/thiagosouza/remix-llm/.build/tmp swift test --disable-sandbox`, **uma vez**, depois de todo o código (HEAD `edb55f8`, mais o passo 6 do harness já compilado), sem loop.
- Resultado: `exit 0`. Motor: **227 testes em 58 suítes, passed** (991 s). Core: **178 testes em 37 suítes, passed** (254 s). Zero falhas. 89 suítes passaram e 6 foram puladas de propósito (as ligadas por `REMIX_TESTES_LENTOS`, `REMIX_MEDIR`, `REMIX_AUDICAO`, `REMIX_Q1_PARTE2` e `REMIX_TESTE_GEMINI`).
- As suítes da triagem **passaram, não pularam**: `Métricas v2 contra a triagem de 28/11` (134 s) e `Detalhes da análise contra a triagem de 28/11` (189 s), mais `Entradas da triagem dentro de .stems/referencias (Q3)`.
- Log: `suite-inteira.log`. O Mac dormiu duas vezes durante a rodada (na bateria, entre 18:50 e 20:05, e até a manhã seguinte; a suíte terminou em 01/12 às 09:01). A suíte não falhou e não precisou rodar de novo.
- Registro de tempo: o trabalho de código acabou por volta das 16:35; houve um buraco de ~1 h 50 min sem comandos (16:32 a 18:22) e depois os sonos. O orçamento de 300 min passou do limite por causa disso, não por trabalho extra.

## 9. O que ficou de fora

- **M5** (mostrar a ABI 2 e a 3 no `design.md`), **M6** (um tipo só para as métricas em `OpcoesDeRender`) e **M4** (anotar no manifesto as duas escolhas feitas vendo Hot & Sexy): não fiz; nenhum estava na lista do pedido.
- Preparar as sessões repetidas de ABX para Danceteria e I'm your girl right: não existe render do Python deles.
- Conferir quem respondeu `3955B446` e de onde veio a versão 5 do Hot & Sexy: não consegui saber e não toquei em nada.
- `AudicaoTests` e os testes lentos (`REMIX_TESTES_LENTOS`, `REMIX_MEDIR`) não rodaram, de propósito (C3 da revisão).
- Copiar as duas músicas novas separadas para uma subpasta de `qualidade/` com SHA-256 (B9, opcional): não fiz; a separação é determinística e refaz com os mesmos pesos.
- Os hard gates (pico, true peak mais margem) não entraram no `limiares.json`: ficam para a Q2.

## 10. Riscos

1. Os limiares dos portões saem de poucos itens e de uma música só; uns confirmam por não marcar nada. Não use como régua antes da 31.5.
2. A tela do Diagnóstico não foi vista. Se algo ficar ilegível, o modelo (`DiagnosticoDoRender`) está testado; só o desenho não.
3. `3955B446` já está respondida: o ABX do Hot & Sexy da linha de base pode já ter sido feito por alguém, ou ser um teste.
4. I'm your girl right foi analisada a 181 BPM: o plano a 124 BPM pode soar esticado demais; o sintoma "tempo" aparece na 31.5.
5. A importação copiou os stems do Python para o cache do app (Guess e Hot & Sexy, 225 MB, `htdemucs/`); "Limpar caches" apaga. A cópia segura dos stems do Python fica em `qualidade/entradas-2026-11-30/`.
6. A suíte normal não escreve no armazém do usuário (os passos da linha de base só rodam com `REMIX_Q1_PARTE2=1`), mas esse passo escreve em dados reais: rode um por vez e só quando for preciso.
