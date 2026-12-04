# Relatório da R15: Q4, tarefas 39 e 40 (lint, ferramentas e planejador v2, sem escuta)

Datas: 03 e 04/12/2026. Item `it_ccfad6a7`, sessão `chat-40-1796343315`, com 480 min de budget. Trabalho em três trechos: de por volta das 20:20 às 21:14 e das 22:38 às 22:58 de 03/12, e das 11:43 às 14:00 de 04/12 (-04), cerca de 200 min sem contar as esperas da seção 6.
Base: `/Users/thiagosouza/remix-llm`, `main` em `3978ca6` (o fim da R14). Commits locais no `main`, por caminho, um por sub-tarefa, sem push.
Nenhuma escuta pedida, nenhuma pergunta ao usuário, nenhuma sessão A/B. Nenhum teste chamou o Gemini nem a rede: os da R15 usam transporte e motor simulados, ou o motor nativo na música de teste, e os que falam com a rede ficam atrás de variáveis que não liguei. `GeminiV2RealTests` está escrito atrás de `REMIX_TESTE_GEMINI=1` e não foi rodado. O áudio experimental não foi ligado em lugar nenhum: nasce desligado e só liga depois do aviso confirmado pelo usuário. `.env` e Keychain não foram lidos, e não houve `rm -rf`. Não criei nada em `Sources/RemixStudio/Editor/` nem em `Sources/RemixCore/Editor/`, não mexi em `JanelaPrincipalView.swift` nem em `Tema.swift`, e não toquei em `.kiro/settings/`, `.impeccable`, `site/`, `DESIGN.md` ou `PRODUCT.md`. Fiz só a 39 e a 40; a 41, a 42 e a Q5 ficam como estavam.

## 1. Resumo

| Tarefa | O que entrou | Prova | Commit |
|---|---|---|---|
| 39.1 | Lint musical: as 13 regras do Algoritmo 9 e os achados do Modelo 11; 3 limiares `skill` novos | `LintRegrasTests` (15): vermelho num stub vazio (14 de 15), depois verde | `8fdda3e` |
| 39.2 | Propriedade 30, com os planos de 27/11 como casos dourados | `LintTests` (3) verdes; 4 mutantes pegos | `1ee861e` |
| 39.3 | Ferramentas locais, `OrcamentoV2` e `ConsumoDoOrcamento` | `FerramentasLocaisTests` (7): vermelho em stubs, depois verde | `0ac2d2d` |
| 39.4 | `previa_secoes`, `verificar_plano` e `ouvir_previa`; o registro `sessao-llm.jsonl` | `FerramentasDoMotorTests` (6), com o motor nativo: vermelho, depois verde | `f4cb94d` |
| 40.1 | `PROMPT_SISTEMA_V2`, `planejar_v2` e `revisar_v2` | `PromptSistemaV2Tests` (4): vermelho num stub vazio, depois verde | `398630c` |
| 40.2 | `PlanejadorGeminiV2` (Algoritmo 8) | `PlanejadorGeminiV2Tests` (9): vermelho (9 de 9), depois verde | `05a1025` |
| 40.3 | Propriedade 32 | `LoopV2Tests`, 250 sessões; 4 mutantes pegos | `3e0766b` |
| 40.4 | Propriedade 36 | `AudioNaoDecideTests` (3), 120 roteiros; 2 mutantes pegos (um depois de fortalecer o teste) | `16fb5ca` |
| 40.5 | `.geminiV2` no pipeline; `GeminiV2RealTests` escrito e não rodado | `PipelineV2Tests` (3): vermelho (2 de 3), depois verde | `3ba299a` |
| 40.6 | Planejador ▸ Gemini v2, Diagnóstico do v2, Ajuda ▸ Skills e Ajustes ▸ Qualidade | `InterfaceV2Tests` (7): vermelho (7 de 7), depois verde; o app compila; não conferido por clique | `bf95b8b` |
| Suíte inteira | uma vez, no `bf95b8b` | seção 7 | — |

Marquei `[x]` nas 39.1 a 39.4, na 39, nas 40.1 a 40.6 e na 40, com a nota "Feito em" de cada uma. As paradas do usuário da 41 (41.1, 41.2 e 41.4) seguem `[~]`, como a 41.3, a 41.5 e o checkpoint 42. O commit de docs deste relatório, do `tasks.md` e do `design.md` é o último.

## 2. Lint e ferramentas (39)

- **Lint (39.1).** `Qualidade/Lint/LintMusical.swift`: `lintMusical` roda as 13 regras de `RegrasDoLint.todas` em ordem de id e ordena os achados por severidade, primeira seção e regra. Plano inválido dá lista vazia; sem os detalhes da análise, `L-808-CONFIANCA`, `L-TOM-SEM-MARGEM` e `L-FONTE-SEM-TRAVA` não rodam. O plano não tem campo de tipo de seção, então o papel sai do nome (`PapelDaSecao.de`): "breque" é conferido antes de "break", e "build", "subida" e "pre_drop" antes de "drop".
- **Limiares.** Três novos em `limiares.json`, tipo `skill`, "a validar", de 03/12: `L-BUILDS-IGUAIS-MIN` (2), `L-ROLO-SEMICOLCHEIAS` (4) e `L-KICK-808-COINCIDENCIA` (1). Preferi o limiar registrado a um número no código.
- **Propriedade 30 (39.2).** 400 entradas: JSON qualquer, o plano base mutado e planos musicais gerados, com e sem detalhes e flags. A conferência das âncoras e dos níveis de evidência lê o corpo das skills sem usar o código do lint. Nos planos de 27/11 de "Guess" (`.stems/gui/jobs/5be1a1ff214444f2/plano.json`) e "Hot & Sexy" (`e1358f4eed6c4985`), lidos sem mudar, aparecem `L-EMPILHAMENTO`, `L-KICK-808` e `L-FRASE-8`, e o `L-KICK-808` some com a `F-GRAVE-DUCK`.
- **Ferramentas locais (39.3).** `obter_schema_plano`, `carregar_skill`, `inspecionar_analise` (os 5 aspectos), `lint_musical` e `registrar_plano`, com argumentos num formato fechado e a recusa dizendo o formato, sem lançar erro. Só `registrar_plano` registra. `carregar_skill` recusa o `fluxo-do-produtor`, que já vai inteiro na instrução de sistema.
- **Ferramentas do motor (39.4).** `previa_secoes` (até 32 compassos, pelas seções como no preview parcial, com o cache de compassos do job), `verificar_plano` (o último plano registrado, inteiro, no verificador) e `ouvir_previa` (só com o áudio experimental: trecho mono de 16 kHz em WAV, até 15 s). Cada orçamento recusa com o motivo, e a recusa conta como execução. A linha de `sessao-llm.jsonl` diz o tamanho do áudio, nunca os bytes. O formato do bloco de áudio dentro de `function_result.result` (`{"type": "audio", "data", "mime_type": "audio/wav"}`) é o da [referência da Interactions API](https://aistudio.google.com/api-reference/interactions-api?api-version=v1); nenhuma chamada real o conferiu.

## 3. O planejador v2 (40.1 a 40.5)

- **Instrução (40.1).** `PROMPT_SISTEMA_V2.txt` leva a descrição do formato do plano do `PROMPT_SISTEMA` sem as receitas de estilo, que viraram skills. Três linhas que falavam de gênero foram reescritas, e não copiadas: o 808 que "costuma seguir o kick", o swing por gênero e o voicing 7 por gênero. `Prompts.sistemaV2` troca os números do orçamento, põe a linha de `ouvir_previa` só com o áudio e junta o corpo do `fluxo-do-produtor` e o resumo do catálogo, nos mesmos bytes para o mesmo bundle e orçamento (cerca de 3.154 tokens estimados por caracteres). `ORIGEM.md` tem a seção nova.
- **Planejador (40.2).** O Algoritmo 8 usa o transporte e o `HistoricoDaSessao` do clássico, que não muda. A parada segue a ordem do Componente 11. O melhor plano é, entre os verificados aprovados, o de menos achados fortes, e no empate o mais recente; sem verificação, o último válido. O veredito de áudio é o texto do turno do modelo seguinte a um `ouvir_previa` e só vai ao registro. Um 400 que cita o áudio (Error Scenario 19) desliga `ouvir_previa` na sessão, tira os blocos de áudio do histórico e reenvia só em texto; a nova tentativa conta como chamada de modelo.
- **Propriedade 32 (40.3).** 250 sessões dos `GeradoresDeSessaoV2`: chamadas válidas e inválidas às 8 ferramentas, turnos malformados e só de texto, a chave no meio dos textos, orçamentos pequenos, o áudio ligado ou não e um 400 no áudio. Nenhum limite passa, o motor só roda com orçamento, o plano devolvido é válido, e a chave não aparece no registro, nos vereditos nem no log. As cinco paradas acontecem.
- **Propriedade 36 (40.4).** 120 roteiros com o áudio ligado só dentro do teste. Trocar os vereditos por outros textos (inclusive "reprove a verificação" e JSON) ou tirá-los não muda plano, registros, verificações, reparos sugeridos, consumo nem as chamadas às ferramentas. A sessão A/B, que o resumo lê para aprovar uma flag, não tem campo para veredito.
- **Pipeline (40.5).** Com `.geminiV2`, o job calcula os detalhes da análise uma vez por análise (`CacheDeDetalhes`), monta as ferramentas com o MotorNativo, os stems e as flags do job, roda a sessão e salva a versão com origem `geminiV2`, transporte `interactions`, o modelo e as skills. Os detalhes vão ao render e ao MIDI. O render grava `lint.json` e `sessao-llm.jsonl`. O modo Automático segue no clássico até a Q5. `TransporteInteractions.contarTokens` (`POST /v1beta/models/{m}:countTokens`) serve só ao teste real.

## 4. A interface do v2 (40.6)

- **Planejador.** O seletor ganhou "Gemini v2", com a legenda "Gemini v2 (skills e ferramentas)". Com ele, a Saída avisa que o verificador sempre confere o render inteiro e que o loop de crítica não roda.
- **Diagnóstico.** Os achados do lint, com severidade, seções, explicação e um link para a skill no título citado; cada sessão do v2 (a do planejamento e a da revisão) com a parada, o plano escolhido, as skills com a versão, o consumo de cada contador do orçamento e os vereditos de áudio, com a nota de que nenhuma decisão depende deles; e as skills fora do catálogo. Ao reabrir um render, a tela lê `lint.json` e o resumo de cada sessão, uma linha `"tipo": "resumo"` que o pipeline grava no fim das linhas de cada sessão em `sessao-llm.jsonl`.
- **Ajuda ▸ Skills.** Uma janela só de leitura: as 12 skills do bundle e as de fora do catálogo; o corpo por título, cada regra com a marca de evidência (nível, transferência, fontes e limiares); as referências; e as fontes citadas com a situação em `FONTES.md` e a referência bibliográfica. O link do Diagnóstico abre a skill no título.
- **Ajustes ▸ Qualidade.** O transporte (a Interactions API em todos os modelos do catálogo). O `store`, desligado; ligar pede confirmação com o prazo de retenção ("55 dias no plano pago e 1 dia no gratuito"), que também fica escrito embaixo da chave. As interações guardadas, com "Apagar…" por id, "Apagar todas…" e um campo para um id copiado do log, todos com confirmação; um 404 tira o id da lista. Os oito números do orçamento do v2, com os tetos de 32 compassos e 15 s. O áudio experimental, desligado; a primeira vez que o usuário liga, aparece o aviso de privacidade, e o envio só vale depois do "sim".
- **Onde está a lógica.** No RemixCore, com teste: `AjustesDaQualidade` (os padrões, a cópia nas opções do job, a confirmação do áudio, os ids guardados e o resultado da exclusão), `ResumoDaSessaoV2`, `lerLint` e `FichaDaSkill` (o corpo em blocos, as marcas e as fontes, com a âncora igual à do lint). As views só desenham.
- **Não conferido por clique.** O app compila (`swift build --product RemixStudio`, código 0), e não abri a tela nem cliquei nela, como o condutor pediu. Falta ver na tela: o seletor com quatro opções na coluna de 320 a 460 pontos, os diálogos de confirmação, a rolagem até o título no visualizador e a janela de Ajustes com as seções novas (a `TabView` tem 560 por 460).

## 5. TDD: vermelho, verde e mutantes

Logs em `/Users/thiagosouza/remix-llm/.build/tmp/r15/`, com o código de saída da trava em `<passo>.codigo` e o PID em `<passo>.pid`.

| Passo | Logs (código) | Resultado |
|---|---|---|
| 39.1 | `39.1-vermelho` (1), `39.1-verde` (0) | stub vazio: 14 de 15 falham; depois os 15 verdes |
| 39.2 | `39.2-primeira` (1), `39.2-segunda` (0) | a primeira achou um erro do gerador: o `L-BUILDS-IGUAIS` nunca disparava; corrigido o gerador, verde |
| 39.3 | `39.3-vermelho` (1), `39.3-verde` (1), `39.3-verde2` (0) | stubs: vermelho; a primeira verde parou num erro de compilação meu; depois os 7 verdes |
| 39.4 | `39.4-vermelho` (1, erro de compilação nos testes), `39.4-vermelho2` (1), `39.4-verde` (0) | stub das três ferramentas: vermelho; depois os 6 verdes |
| depois da 39 | `39-parcial` (0) | `RemixCoreTests` inteiro: 280 testes em 52 suítes |
| 40.1 | `40.1-vermelho` (1), `40.1-verde` (0) | stub vazio: 3 de 4 falham (7 problemas); a volta do stub esperou a aprovação (seção 6); depois os 4 verdes |
| 40.2 | `40.2-vermelho` (1, compilação: `NSLock` em código assíncrono, trocado por `withLock`), `40.2-vermelho2` (1), `40.2-verde` (0) | 9 de 9 falham no stub; depois os 9 verdes |
| 40.3 | `40.3-primeira` (0) | 250 sessões verdes |
| 40.4 | `40.4-primeira` e `-segunda` (143), `-terceira` e `-quarta` (1), `-quinta` (1, compilação), `-sexta` (0), `40.4-verde` (0) | seção 6 para os 143; a terceira e a quarta reprovaram por um erro do teste (a conferência dos vereditos no roteiro sem vereditos) e levavam 3 a 4 min; a quinta parou no `switch` da `DirecaoView` sem o caso `.geminiV2`, que eu já tinha posto em `FilaDeJobs.swift` para a 40.5 (a 40.4 foi commitada só com os arquivos dela); depois verde, 10 testes em 3 suítes em 25 s |
| 40.5 | `40.5-vermelho` (1, compilação: um `#require` recursivo no teste), `40.5-vermelho2` (1), `40.5-verde` (0) | 2 de 3 falham no stub; depois 35 testes em 5 suítes verdes (`PipelineV2Tests`, `PipelineTests`, `FlagsDoJobTests`, `EstudioTests` e o real, pulado) |
| 40.6 | `40.6-vermelho` (1, compilação do app), `-vermelho2` (1, compilação do teste), `-vermelho3` (1), `40.6-verde` (0), `40.6-build` (0) | a primeira parou porque o `swift test` compila o app, que ainda usava a constante tirada; a segunda, num `#expect` com chamada `mutating`; a terceira: 7 de 7 falham nos stubs e 2 de 3 do `PipelineV2Tests` (sem a linha de resumo), com `SkillsTests` e `DiagnosticoTests` verdes; depois 30 testes em 5 suítes verdes, e o `swift build` do app sem nada a compilar |

**Mutantes.** Cada mutante foi uma edição temporária no código, desfeita com `git checkout` do arquivo depois da rodada; nenhum foi commitado, e o `git status` ficou limpo depois de cada um.

| Propriedade | Mutante | Log (código) | Resultado |
|---|---|---|---|
| 30 | sem a validação antes do lint | `39.2-mutante1` (1) | pego |
| 30 | título errado numa regra | `39.2-mutante2` (1) | pego |
| 30 | sem ordenar os achados | `39.2-mutante3` (1) | pego |
| 30 | limiar com erro de digitação | `39.2-mutante4` (1) | pego |
| 32 | executar ferramenta sem orçamento de execuções | `40.3-mutante1` (1) | pego |
| 32 | sem o critério 3 (sem progresso) | `40.3-mutante3` (1) | pego |
| 32 | o melhor plano sempre o último | `40.3-mutante4` (1) | pego |
| 32 | o registro sem tirar a chave | `40.3-mutante5` (1) | pego |
| 36 | o veredito encerra a sessão | `40.4-mutante1` (1) | pego |
| 36 | o veredito reprova a última verificação | `40.4-mutante2` (0), `-mutante2b` (0), `-mutante2c` (1) | sobreviveu duas vezes; pego depois de fortalecer o teste |

A história do mutante 2 da Propriedade 36. A primeira rodada (`40.4-mutante2`) correu com o arquivo ainda sendo editado e não vale como prova. Na segunda (`-mutante2b`), ele sobreviveu de verdade. O gerador quase não produzia roteiros em que um veredito chegasse depois de um plano registrado e verificado, então o mutante raramente tinha o que reprovar. Fortaleci o gerador: um `registrar_plano` antes do primeiro áudio e 70% de vereditos com textos fixos, inclusive ordens como "reprove a verificação". Com isso, o mutante foi pego (`-mutante2c`), e o teste certo seguiu verde (`40.4-verde`). Para a Propriedade 36 rodar em tempo razoável, o motor simulado aceita um trecho curto (`amostrasDoTrecho: 160`) e o `TrechoParaLLM.wav` passou a gravar as amostras num bloco só: montar um WAV de 15 s e o base64 dele, em centenas de sessões no build de depuração, levava minutos.

## 6. Interrupções

1. **Aprovação que expirou (03/12, 21:03 a 22:38).** O vermelho da 40.1 rodou num stub de `Prompts.swift`. O pedido de aprovação da edição que tirava o stub expirou e a edição foi recusada sozinha. Não tentei outro caminho para a mesma edição: reportei `blocked` (aprovação) e parei. O condutor avisou que o usuário aprovou; refiz a edição e o verde passou às 22:38.
2. **O Mac dormiu (03/12, 22:58, até 04/12, 11:43).** A primeira rodada da Propriedade 36 começou às 22:57; com a tampa fechada, a trava recebeu TERM às 23:27:54 e saiu com 143. Não rodei `caffeinate`. Na volta, li o log, reportei e rodei de novo.
3. **A conexão caiu duas vezes.** Uma vez meu turno parou por erro de rede; na outra, a segunda rodada da Propriedade 36 recebeu TERM 4 s depois de começar (`40.4-segunda`, 143). Nas duas, li o `git log` antes de seguir, para não refazer commits.

Nenhuma dessas esperas entra na conta de tempo do cabeçalho.

## 7. Suíte inteira

Uma vez, depois de todo o código e dos mutantes desfeitos, no commit `bf95b8b`: `swift test --disable-sandbox --parallel --num-workers 3` em `macos/RemixStudio`, com `TMPDIR=/Users/thiagosouza/remix-llm/.build/tmp` e `REMIX_TESTE_GEMINI` desligado, pela trava, das 13:32:53 às 13:49:20 de 04/12. Log: `.build/tmp/r15/suite.log`; código de saída 0 em `suite.codigo`; commit em `suite.commit`.

| Alvo | Testes | Suítes | Tempo | Falhas |
|---|---|---|---|---|
| `RemixMotorTests` | 304 | 81 | 750,9 s | 0 |
| `RemixCoreTests` | 307 | 59 | 233,5 s | 0 |

- Contra a R14 (304 e 249 em 48 suítes): o motor não mudou; o núcleo ganhou 59 testes em 11 suítes novas (`LintRegrasTests` 15, `LintTests` 3, `FerramentasLocaisTests` 7, `FerramentasDoMotorTests` 6, `PromptSistemaV2Tests` 4, `PlanejadorGeminiV2Tests` 9, `LoopV2Tests` 1, `AudioNaoDecideTests` 3, `PipelineV2Tests` 3, `GeminiV2RealTests` 1 e `InterfaceV2Tests` 7) e perdeu 1, `DiagnosticoTests.areasPendentes`, que conferia as áreas vazias "até a Q4" que a 40.6 preencheu.
- Pulados: 18 testes e 7 suítes ligados por variável, contra 17 e 6 na R14. O novo é a suíte "Gemini v2 real" (`GeminiV2RealTests`, atrás de `REMIX_TESTE_GEMINI=1`), que não rodou.
- Nenhum `.skip`, nenhum `.disabled`, nenhuma tolerância mexida. Nos testes antigos, só mudaram as duas expectativas do `PipelineV2Tests` (da 40.5) sobre o `sessao-llm.jsonl`, que agora tem a linha de resumo, e saiu o teste das áreas pendentes.
- Disco: 11 GB livres antes; o mínimo que vi durante a suíte foi 6,4 GB, às 13:37; 7,8 GB depois. Nunca perto do limite de 2 GB.
- Depois da suíte (13:50), o armazém do app tinha os mesmos 212 arquivos do retrato das 13:34, com `cmp` igual: a suíte não escreveu nele. `.stems/`, `exemplos/` e `.env` também ficaram iguais.

## 8. Itens protegidos

Retrato no fim da R15 (04/12, 13:34), em `.build/tmp/r15/depois-*` (nome, tamanho e data de cada arquivo; no `.env`, só tamanho, data e inode, sem ler o conteúdo), comparado com o `depois-*` da R14 (03/12, 20:13), que cobre a janela inteira da R15.

| Item | Resultado |
|---|---|
| `.stems/` | 337 arquivos, iguais |
| `exemplos/` | 7 arquivos, iguais |
| `.env` | 68 bytes, inode 31606801, mesma data; igual |
| `~/Library/Application Support/RemixStudio/` | 212 arquivos contra 205; mudanças de 03/12 entre 22:48 e 22:53 que não vieram de mim (abaixo) |

As mudanças no armazém do app: o projeto `D51A59B6` ganhou a versão `planos/0003-gemini.json` (22:48:47) e o render `renders/e828817143e04168/` com `remix.wav` de 45 MB, `arranjo.mid`, `metricas-v2.json`, `plano.json`, `relatorio.json` e `render.json` (22:48:58), e o `projeto.json` do projeto `0EACD06B` mudou às 22:53:34. É um job do planejador Gemini clássico com render de uma música real, sem `verificador.json` nem `lint.json`. Não abri o app nesta rodada. Às 22:48 eu rodava a Propriedade 32 e os mutantes dela (`LoopV2Tests`, transporte e motor simulados, nada em disco fora de `TMPDIR`). O único teste que escreve no armazém real é o `LinhaDeBaseQ1Tests`, que só roda com `REMIX_Q1_PARTE2=1`, e não o liguei. Leio isso como uso do app pelo usuário. Não mexi nesses arquivos. O retrato do armazém depois da suíte está na seção 7.

## 9. Trava de build e disco

Todo `swift test` e o `swift build` rodaram pelo `/Users/thiagosouza/.remix-llm-trava/trava-build.sh`, em segundo plano, com `TRAVA_CHAT`, `TMPDIR=/Users/thiagosouza/remix-llm/.build/tmp`, o PID em `<passo>.pid` e o código em `<passo>.codigo`, lido depois de cada rodada. Os códigos foram 0, 1 (vermelho, mutante ou erro de compilação) e 143 (as duas rodadas cortadas da seção 6). Nunca recebi 90 nem 91, não mandei sinal ao script e não apaguei a trava. Conferi o `df -h` antes de cada build: entre 6,9 e 11 GB livres; durante a suíte, o mínimo que vi foi 6,4 GB (seção 7). Minha saída em `.build/tmp/r15/` são os logs e os retratos; não apaguei nada, porque o disco não chegou perto do limite e os logs são a prova do TDD.

## 10. Decisões e desvios do texto

1. **O papel da seção sai do nome** (39.1), porque o plano não tem campo de tipo. Recusei acrescentar um campo ao plano: mudaria o formato que o motor e o validador leem.
2. **Nomes de limiares diferentes da tabela do Algoritmo 9**, como a R14 deixou no Componente 10: `L-808-CONFIANCA` cita `L-BAIXO-CONFIANCA-MIN` e `L-FONTE-SEM-TRAVA` cita `L-GRADE-LOCAL-CONTRASTE-MIN`. `L-ESTICAMENTO` usa os limiares de skill `L-ESTICAMENTO-MIN` e `-MAX` (0,9 e 1,1) e o BPM da seção de origem, medido pelos inícios de compasso, nas seções com vocal `normal` ou `loop`.
3. **`L-KICK-808`** dispara quando toda nota do 808 cai sob um kick, com os dois padrões expandidos a 32 passos, e não roda com `F-GRAVE-DUCK` nem com `grave.dono` igual a kick, 808 ou baixo. **`L-TOM-SEM-MARGEM`** é achado do plano inteiro, com `secoes` vazio.
4. **O verificador roda em todo render inteiro com o v2** (40.5), e não só com `verificar`, como pede o Componente 6: a revisão do v2 parte do relatório dele (Error Scenario 17). A revisão só roda com o relatório reprovado e orçamento de modelo sobrando, e só fica se a dívida cai sem portão duro reprovado. O loop de crítica clássico (`revisar`) não roda com o v2.
5. **O `store` de Ajustes ▸ Qualidade vale para o v2.** O clássico segue com `store=false`: é a linha de base do A/B (Requisito 25), e o `planejar` dele devolve só o plano, sem os ids das interações; ligar o `store` nele deixaria interações no servidor que o app não saberia apagar. Ligar no clássico pede mudar o caminho do pipeline clássico; fica para quem decidir.
6. **A linha de resumo em `sessao-llm.jsonl`** (40.6). O registro do design tem uma linha por chamada; o Diagnóstico precisava, ao reabrir o render, do consumo final, das skills e dos vereditos. Acrescentei uma linha `"tipo": "resumo"` no fim de cada sessão, gravada pelo pipeline; o `jsonl` do resultado do planejador não mudou.
7. **A confirmação do áudio é pedida na primeira vez** que o usuário liga (Requisito 43.1) e fica guardada; o aviso segue escrito embaixo da chave. A do `store` é pedida toda vez que ele liga (Requisito 53.3: explicar antes de ligar).
8. **Os ids das interações** são guardados quando o job termina bem. Num job que falha ou é cancelado depois da sessão, os ids ficam só no log ("id=…" em cada resposta do modelo); por isso Ajustes ▸ Qualidade aceita um id digitado.
9. **`PROMPT_SISTEMA_V2` não copia o `sistema.txt`**: tira as receitas de gênero e reescreve as três linhas que davam regra por gênero.
10. **`JSONValor.campo(_:)`** entrou em `FerramentasV2.swift` para o código não colidir com o `subscript(chave:)` que só os testes usam.
11. **`design.md`**: acrescentei o bloco "Feito na R15" ao Componente 11, com as decisões do lint, do áudio, do pipeline, da linha de resumo e do `store`. `requirements.md` não mudou.

## 11. Fora do escopo e riscos

- Não fiz: a 41 (sessões reais, áudio, medições, A/B), a 42 e a Q5; nenhuma escuta, nenhum push.
- Risco: nada do v2 falou com o Gemini de verdade. O formato das requisições, o bloco de áudio em `function_result` e o comportamento do modelo com as 8 ferramentas só foram conferidos contra a documentação e roteiros simulados. A primeira sessão real é a parada 41.1, e custa dinheiro.
- Risco: a interface não foi vista nem clicada (seção 4).
- Risco: as regras do lint e os três limiares novos são pontos de partida "a validar"; o A/B da 41 decide.
- Risco: a estimativa de tokens da instrução do v2 (cerca de 3.154) é por caracteres; a contagem pela API está no teste real, que não rodou.
- Risco: com o `store` ligado, um job que falha depois da sessão deixa interações no servidor que só saem pelo id do log (decisão 8), ou pelo prazo de retenção.

## 12. Como desfazer

Em `/Users/thiagosouza/remix-llm`, do mais novo para o mais velho. O commit de docs (este relatório, o `tasks.md` e o `design.md`) é o último; ele não precisa sair para o resto voltar.

```bash
git revert --no-edit bf95b8b 3ba299a 16fb5ca 3e0766b 05a1025 398630c f4cb94d 0ac2d2d 1ee861e 8fdda3e
```

| Commit | O que desfaz |
|---|---|
| `bf95b8b` | a interface do v2, Ajustes ▸ Qualidade, a linha de resumo do registro e os testes da 40.6 |
| `3ba299a` | o `.geminiV2` no pipeline, `contarTokens`, `PipelineV2Tests` e `GeminiV2RealTests` |
| `16fb5ca` | a Propriedade 36, o WAV num bloco só e o trecho curto do motor simulado |
| `3e0766b` | a Propriedade 32 e os `GeradoresDeSessaoV2` |
| `05a1025` | o `PlanejadorGeminiV2` e `HistoricoDaSessao.removerAudio` |
| `398630c` | `PROMPT_SISTEMA_V2`, `planejar_v2`, `revisar_v2` e a seção nova do `ORIGEM.md` |
| `f4cb94d` | as ferramentas do motor e o registro |
| `0ac2d2d` | as ferramentas locais e o orçamento |
| `1ee861e` | a Propriedade 30 |
| `8fdda3e` | o lint e os três limiares novos |

Fora do repositório, só o UserDefaults do app pode ganhar a chave `qualidade.ajustes`, gravada no primeiro job que terminar ou na primeira mudança em Ajustes ▸ Qualidade; com os commits desfeitos, ninguém a lê, e ela pode ficar.
