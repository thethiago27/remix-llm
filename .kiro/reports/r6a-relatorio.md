# Relatório da R6a: 27.1, B3, B7, B2, B4 e B6, sem escuta

Data: 01/12/2026. Início 13:37, fim 14:25 (-04): 48 min de 150. Item `it_82eae1c6`. O Mac ficou na tomada e não dormiu.
Base: `/Users/thiagosouza/remix-llm`, `main` em `d85a3a1`. Commits locais no `main`, um por caminho e por subtarefa, sem push. Esta foi a única chat que compilou.
Logs: `.build/tmp/r6a/`. Nenhum Python rodou. Nenhum teste Swift chama Python. Nenhuma tolerância mudou. Nenhum `.skip` nem `.disabled`.

## 1. Resumo

| Item | Resultado | Commit |
|---|---|---|
| 27.1 | `macos/RemixStudio/Tests/RASTREIO-PYTEST.md`: 67 linhas. 35 iguais, 19 novos, 8 só por paridade, 5 não se aplicam. 18 testes Swift novos | `9dcefce` |
| 27.1 (defeito) | o porte de um pytest abortava o motor no `segmentar`; corrigido | `9ed332f` |
| B3 | o teste dos chips lê a cópia de `web_ui.html` em `.stems/referencias/gui/` e reprova sem ela | `2b934d8` |
| B7 | cópia do `copiar_entradas_da_triagem.py` em `.stems/referencias/qualidade/entradas-2026-11-30/`, com SHA-256 no manifesto | `5a3985e` |
| B2 | o passo 6 do `LinhaDeBaseQ1Tests` reaproveita a sessão que já atende o pedido | `312cbeb` |
| B4 | teste que monta o painel com o `metricas-v2.json` real do render `153c38a0` | `7489157` |
| B6 | o MP3 tem 169,17 s: bate com 181,42 BPM (169 s), não com 254 s nem com 339 s | só leitura |
| Sessões A/B de Hot & Sexy | 3955B446: 3 de 6, p = 0,656. 43B585A4: 4 de 6, p = 0,344. Stems com 1 segmento | só leitura |
| Suíte inteira | verde, uma vez, depois de todo o código: motor 233 testes, núcleo 193, 0 falhas, 17 pulados por variável de ambiente | `9dcefce` |

## 2. 27.1: rastreio dos 67 pytest

- Tabela: `macos/RemixStudio/Tests/RASTREIO-PYTEST.md`. Cada função de `tests/test_*.py` (iguais às da tag `python-referencia`) tem o teste Swift ou o motivo. O script de conferência dos nomes deu 67 de 67, sem falta nem repetição.
- Os 18 testes novos têm o nome do pytest no começo do título:
  - `Tests/RemixCoreTests/RastreioPytestTests.swift`: 11 de validação e plano (linhas 10, 12, 13, 14, 16, 19, 20, 27, 28, 29 e 63 da tabela), com as mesmas análises de teste dos pytest.
  - `Tests/RemixCoreTests/SchemaTests.swift`: 1, os 7 planos de `exemplos/` e o plano das regras no schema estático (linhas 25 e 31).
  - `Tests/RemixMotorTests/RastreioPytestMotorTests.swift`: 6, as notas dos sintes, o acorde diminuto, o voicing 7, a condução de vozes, a análise que começa em t = 0 e o render com buses (linhas 21, 46, 61, 62, 34 e 57).
- "Não se aplica" (5): o CLI (3 pytest) e o servidor HTTP (2). As políticas do SDK Antigravity e o `lru_cache` ficam como nota nas linhas 1 e 52.
- "Paridade" (8): funções do C++ sem entrada de diagnóstico, conferidas contra o Python pelas fixtures de render e de análise. A tabela diz quais referências usam cada recurso.

### Defeito achado: abort no `segmentar`

- O porte de `test_analise_comecando_em_zero_alinha_todos_compassos` (16 s a 120 BPM, batida desde t = 0) abortou o processo de teste: `libc++ Hardening assertion __n < size() failed: vector[] index out of bounds`, em `remix::analise::segmentar` (`Sources/RemixMotor/analise/secoes.cpp`). Relatório do sistema: `~/Library/Logs/DiagnosticReports/swiftpm-testing-helper-2026-12-01-140054.ips`. Log: `r271_analise_zero_vermelho.log`.
- Causa: a nitidez somava as 3 maiores novidades. Com 3 frases só há 2 novidades. O Python faz `np.sort(novidade)[-3:].mean()`, que usa as que existem.
- Quem pega: música curta, de cerca de 8 a 11 compassos, em que algum deslocamento dá 3 frases. No app, o job de análise derrubaria o processo.
- Correção: a média das até 3 maiores, somadas do maior para o menor. Com 3 ou mais, a conta e a ordem da soma são as de antes. `AnaliseTests`, `CascataDaAnaliseTests` e `ContratoTests` passaram depois (`r271_analise_vizinhos.log`). Verde: `r271_analise_zero_verde.log`.

### Vermelho e verde

Os outros 17 testes novos passaram na primeira vez: o comportamento já estava portado. Para provar que eles reprovam, rodei mutantes no código de produção e depois restaurei (o `git diff` de `Sources/` ficou vazio antes de cada verde):

| Teste | Primeira vez | Mutante (vermelho) | Verde |
|---|---|---|---|
| `RastreioPytestTests` (11) e o de `SchemaTests` | `r271_core_primeira.log` | `Validacao.swift`: swing até 1,0 e outro texto no aviso de artefatos; reprovam os 2 que olham isso (`r271_core_vermelho_mutante.log`). Os outros 9 e o de `SchemaTests` não têm mutante próprio | `r271_core_verde.log` |
| `RastreioPytestMotorTests` (notas) | `r271_motor_primeira.log` | `programacao.cpp`: tríade e tétrade diminutas, arpejo e condução; os 4 reprovam (`r271_motor_vermelho_mutante.log`) | `r271_motor_verde.log` |
| análise em t = 0 | vermelho de verdade (o abort) | — | `r271_analise_zero_verde.log` |
| render com buses | `r271_buses_primeira.log` | sem mutante | `r271_verde_tudo.log` |

## 3. B3: a fixture `web_ui.html`

- Cópia: `.stems/referencias/gui/web_ui.html` (39.349 bytes, SHA-256 `5b3f8251505fbf04d27a0b6facd07158efa2e816783ae8a714fce18c5bce9e21`, igual ao da tag `python-referencia` e ao do `HEAD`), com `manifesto.json` na pasta.
- `Tests/RemixCoreTests/EstudioTests.swift`: o `guard … else { return }` saiu. A comparação com a GUI virou o teste `chipsDaGUI`, que lê só a cópia, confere o SHA-256 e exige os 6 chips. Sem a cópia, sem o manifesto ou com outro hash, ele reprova.
- Vermelho: antes da cópia, `manifesto.json` ausente (`b3_vermelho.log`). Verde: `b3_verde.log`. Hash trocado numa cópia temporária, pelo `REMIX_REFERENCIAS_LOCAIS`: reprova com a mensagem do SHA-256 (`b3_hash_alterado.log`).
- Num clone sem `.stems/referencias/`, o teste não roda, como as outras suítes de referências locais. Assim a 29 ("`swift test` passa num clone limpo") continua possível.
- `tasks.md`: a linha do B3 entrou na 27.1.

## 4. B7: a cópia do script da triagem

- Cópia: `.stems/referencias/qualidade/entradas-2026-11-30/copiar_entradas_da_triagem.py` (3.790 bytes, SHA-256 `743efc718b3350b7590ba56cf142391c62fe1ac1dddac56cb90be158f103f854`, igual ao de `scripts/captura/`). Fica na pasta que o script gerou, e o manifesto dela ganhou a entrada com hash, origem e data. O manifesto antigo está em `.build/tmp/r6a/entradas-manifesto.antes.json`. Nada foi apagado.
- `EntradasDaTriagemTests` agora exige a cópia no manifesto e confere o hash dela com os outros arquivos. Vermelho: `b7_vermelho.log`. Verde: `b7_verde.log`.
- A cópia é registro. Para rodar o script, use o caminho original: ele acha a raiz por `Path(__file__).parents[2]`.
- `tasks.md`: a 28.1 ganhou a linha "antes da remoção".

## 5. B2: o passo 6 da linha de base

- `LinhaDeBase.sessaoExistente` procura no armazém uma sessão com o mesmo tipo, a mesma semente, os mesmos rótulos e as mesmas versões de plano por música. O passo 6 usa a que achar e não prepara outra. O cabeçalho do arquivo diz isso.
- O teste novo (`SessaoExistenteDoPasso6Tests`) roda na suíte normal, num armazém temporário: acha a sessão certa e recusa outra semente, versão, rótulo ou tipo. Vermelho com a busca ainda vazia: `b2_vermelho.log`. Verde: `b2_verde.log`.
- Não rodei o passo 6: ele usa o armazém real e só roda com `REMIX_Q1_PARTE2=1`. Pelos campos da `3313CB83`, ele acharia essa sessão e só leria.

## 6. B4: o painel com um arquivo real

- O `metricas-v2.json` de `Projetos/63B82031…/renders/153c38a01d5f458d/` tem o SHA-256 `5abe207b…` da cópia da R5b em `qualidade/linha-de-base-v1-2026-11-30/hot-sexy/`. O teste lê a cópia, confere o hash e o job no manifesto e monta o `DiagnosticoDoRender`.
- A conferência lê o mesmo arquivo pelo `JSONSerialization`, campo a campo: os 4 números globais, as 9 seções (tempos, LUFS, short-term, limiter, grave, emendas, ataques, impacto, SMR e choque) e os 84 compassos de 0 a 168 s. Também exige os `null` que o arquivo tem: sem voz na intro e no outro, impacto só nos 3 drops.
- Passou na primeira vez: o painel lê certo o arquivo real. Mutante (o limiter lido pelo `p50` em vez do `p95`): 9 falhas, uma por seção (`b4_vermelho_mutante.log`). Verde: `b4_verde.log`.

## 7. B6: a duração de I'm your girl right

Medido com `afinfo` no MP3 de `qualidade/entradas-2026-11-30/mp3/`: 6.476 quadros de 1.152 amostras a 44.100 Hz, **169,17 s**.

| BPM | 128 compassos duram | Diferença para o MP3 |
|---|---|---|
| 181,42 (o do motor) | 169,33 s | 0,16 s, menos de meia batida |
| 120,9 (3:2) | 254,09 s | 84,9 s |
| 90,7 (metade) | 338,70 s | 169,5 s |

- Os 128 compassos do motor cobrem a música inteira. A hipótese 3:2 da revisão, com esses 128 compassos, não vale.
- Isso não prova que o tempo sentido é 181: os compassos saem do mesmo rastreador de batidas. Quem decide é o ouvido, na 31.5.
- Fato novo: os dois planos das regras dessa música estão a **164 BPM**, e não a 124. O planejador prende o BPM entre 0,9 e 1,12 vezes o da análise (181,42 × 0,9 = 163,3). O esticamento é de 0,90, não o "grande" que o relatório da R5b descreve.
- Conferência igual em Danceteria: 235,89 s no MP3 e 235,98 s para 118 compassos a 120,01 BPM.

## 8. Sessões A/B de Hot & Sexy (pedido do usuário, só leitura)

O usuário disse que respondeu as duas e que valem. Li o `sessao.json` de cada uma, sem gravar nada. O resumo usa a conta do app (`Resumo.swift`): acerto quando a resposta aponta o lado de X, controles fora, p = P(X ≥ acertos) com p = 0,5. A paridade passa com p > 0,05.

| Sessão | Comparação | Acertos | p | Paridade | Controles | Tempo de resposta |
|---|---|---|---|---|---|---|
| `3955B446` | Python sem sirene contra v1 todo nativo (análise e separação nativas) | 3 de 6 | 0,656 | passa | 2: um A, um B | 131 s |
| `43B585A4` | stems do Python contra stems nativos (htdemucs-cpp), mesmo plano | 4 de 6 | 0,344 | passa | 2: os dois A | 214 s |

- Nos dois casos o ouvinte não distinguiu os lados acima do acaso.
- As de Guess (`68CB9DFE` e `70DED7C5`) não abri; só tirei o SHA-256 para a seção 9. Pela revisão, seguem sem resposta.
- Nota de segmentos (C1): os stems nativos das 4 sessões da 25.9 saíram com **1 segmento e BLAS multithread**. É o padrão de `OpcoesDaSeparacao()` no commit `0291e92`, usado pelo `SeparadorNativo` do preparo (`AudicaoTests.prepararAudicaoDaFase6`) e da 25.6. O H1 (`063c7ba`) só muda 2 segmentos ou mais. Então as sessões representam o motor de hoje.
- Os WAV das sessões são de 29/11 16:56. O cache em `audicao/fase6/caches/` foi refeito em 30/11 pelos testes lentos da R5c, com o mesmo padrão; as sessões não usam esse cache.
- O plano versão 5 de Hot & Sexy fica como o usuário disse: feito por ele na tela.

## 9. Itens protegidos

Conferido no começo e depois da suíte inteira, só lendo:

| Item | Como conferi | Resultado |
|---|---|---|
| `3955B446`, `43B585A4`, `3313CB83` | SHA-256 do `sessao.json` no começo e no fim: `6767357d…`, `d241e690…`, `b30df535…` | iguais |
| `68CB9DFE`, `70DED7C5` | nenhum arquivo mudou depois das 13:37 (SHA-256 no fim: `4666cc6e…`, `fcc55c3c…`) | intactas |
| projetos `18C9FD48` e `FB5638F9` | nenhum arquivo mudou depois das 13:37 | intactos |
| armazém A/B e projetos | 11 sessões e 6 projetos, como antes; nenhuma pasta nova | sem sessão nova |

## 10. Suíte inteira

Uma vez, depois de todo o código, no commit `9dcefce`: `TMPDIR=/Users/thiagosouza/remix-llm/.build/tmp swift test --disable-sandbox` em `macos/RemixStudio`, das 14:08:47 às 14:21:09. Log: `.build/tmp/r6a/suite.log`. Antes, `memory_pressure` dava 54% livre, e nenhum outro `swift test` rodava.

| Alvo | Testes | Suítes | Tempo | Falhas |
|---|---|---|---|---|
| `RemixMotorTests` | 233 (eram 227 na R5b; +6 da 27.1) | 59 | 571,2 s | 0 |
| `RemixCoreTests` | 193 (eram 178; +11 e +1 da 27.1, +1 do B3, +1 do B4, +1 do B2) | 39 | 167,4 s | 0 |

- Rodaram de verdade 409 testes. Os 17 pulados são todos de suítes ligadas por variável de ambiente: `REMIX_MEDIR`, `REMIX_TESTES_LENTOS` (2 suítes), `REMIX_AUDICAO`, `REMIX_TESTE_GEMINI` e `REMIX_Q1_PARTE2`.
- Os 22 testes novos ou mudados desta rodada aparecem como passados no log; nenhum deles foi pulado.

## 11. Fora do escopo e riscos

- Não fiz: escutas, 31.5, 33.x, nada nas sessões A/B nem nos projetos protegidos.
- Risco: soltar na janela um arquivo que não é áudio troca a música do projeto; o erro só vem na análise (linha 7 da tabela). O alvo do app não tem testes.
- Risco: 4 comportamentos só têm a paridade, sem caso próprio (fim da tabela).
