# Revisão do plano: Q1 e Q2 antes da Fase 7, e o fecho da Fase 5

Data: 2026-11-29, das 16:52 às 17:15 (-04). Item `it_ef4045ca`. Revisão só de leitura: nenhum código, build, teste ou commit.

Base lida:
- `main` em `8dc1496`, com a Fase 6 sem commit: 17 arquivos modificados e 9 novos às 16:52 (`git status --porcelain` e `git diff --stat`).
- `/Users/thiagosouza/remix-llm/.kiro/specs/app-nativo-macos/{tasks,design,requirements}.md`.
- Relatórios em `/Users/thiagosouza/remix-llm/.kiro/reports/` e `/Users/thiagosouza/remix-llm-gemini/.kiro/reports/gemini-real-23-3.md`.
- Nomes de pastas em `.stems/`. Nenhum `.env` foi lido.

Caminhos curtos: `tasks.md`, `design.md` e `requirements.md` são os da spec acima. `Sources/` e `Tests/` ficam em `/Users/thiagosouza/remix-llm/macos/RemixStudio/`.

As linhas do `tasks.md` foram conferidas às 17:05. A chat da Fase 6 está editando esse arquivo agora (25.1 a 25.8 viraram `[x]`), então as linhas depois da 584 ainda podem mudar.

## Os que bloqueiam

| Nº | Achado | Correção curta |
|---|---|---|
| 1 | A R5 não pode fechar o checkpoint 32: ele precisa da 31.5, que é do usuário. A Q2 depende da Q1 inteira. | Aceite da R5 sem o 32. Entre R5 e R6: a 31.5 e o fecho do 32. |
| 2 | Três perguntas ao usuário param a Q1 no meio (31.3, 31.4 e a sirene), e a 30.6 depende da 31.3. | Perguntar antes de despachar a R5. |

## 1. Dependências escondidas da nova ordem

### Achado 1 — bloqueia — a R5 não pode fechar o checkpoint 32

- O seed põe o checkpoint 32 na R5 e manda parar na 31.5. O critério do 32 pede "ABX da linha de base aprovado" e "ranking de sintomas revisado pelo usuário" (`tasks.md:712`). Os dois só existem depois da 31.5 (`tasks.md:707-709`). No grafo, a 31.5 é a onda 63 e o 32 é a 64 (`tasks.md:1053-1054`).
- A Q2 depende da Q1 inteira (`design.md:3514`, coluna "Depende de"). O ranking da 31.5 também diz quais sintomas pesam mais, o que pode mudar a prioridade das flags da Q2.
- Correção: aceite da R5 = relatório e commit com 31.5, 31 e 32 abertos. Entre a R5 e a R6 entra uma parada do usuário (31.5) e um passo curto que anota o resumo trazido por ele e fecha o 32. Esse passo pode ser o primeiro da R6, antes de qualquer 33.x.

### Achado 2 — bloqueia — perguntas ao usuário no meio da Q1

- A 31.3 pergunta se os planos de "Danceteria" e "I'm your girl right" saem das regras ou do Gemini clássico. Com Gemini, a sessão custa dinheiro e precisa de autorização (`tasks.md:699-702`).
- A 31.4 pergunta o par da primeira sessão de preferência, que o design não define (`tasks.md:705`; Notes em `tasks.md:983`).
- A 30.6 depende da 31.3: os portões suaves começam "pela distribuição medida nos renders da linha de base" (`tasks.md:689`, `design.md:1662`). No grafo, a 31.3 é a onda 60 e a 30.6 é a 62 (`tasks.md:1050-1052`).
- Sem as respostas, a R5 para no meio: 30.6, 31.3 e 31.4 ficam presas, e a 31.1 fica sem dados reais para mostrar.
- Correção: fazer as três perguntas antes de despachar a R5:
  1. Regras ou Gemini para as duas músicas sem plano. Referência de custo: uma sessão de `planejar` no 23.3 gastou cerca de 28 mil tokens (`gemini-real-23-3.md:59-69`).
  2. O par da primeira sessão de preferência.
  3. Planos com ou sem sirene (Achado 6).

### Achado 3 — importante — a Q1 precisa da separação nativa para duas músicas

- `.stems/htdemucs/` só tem Guess e Hot & Sexy. `.stems/referencias/danceteria/` e `.stems/referencias/im-your-girl-right/` só têm `decodificacao.json` e `decodificacao_inicio_2s.npy`. O design diz que essas duas músicas "só entram depois da separação nativa ou com stems prontos" (`design.md:1717`).
- Por isso, a 31.3, a 31.4 e toda A/B da Q2 com 4 músicas (`tasks.md:759`) dependem da Fase 6 e dos pesos verificados. Na ordem nova a Fase 6 já vem antes, mas a R5 pode parar no pedido de download: `ErroDoPipeline.downloadDosPesosNaoConfirmado` (`Sources/RemixCore/State/Pipeline.swift:8`, `:332`, sem commit).
- Custo medido pela Fase 6: com 1 segmento e o BLAS multithread, a separação leva 2,0 s por segundo de música, com pico de 4,2 GB (`tasks.md:611`). Uma música de 3,5 min leva cerca de 7 min.
- Correção: no começo da R5, conferir a situação dos pesos (Ajustes ▸ Separação). Se faltar, apontar o arquivo local `.stems/referencias/pesos/ggml-model-htdemucs-4s-f16.bin` em vez de baixar. Separar as duas músicas uma vez, sem outro build pesado rodando, e anotar o tempo no relatório.

### Achado 4 — importante — o `tasks.md` ainda diz a ordem antiga

- `tasks.md:13-14` ("Fase 6 e, logo depois, a Fase 7 (D29)" e "Q1 a Q5"), `tasks.md:982` ("as fases Q vêm depois da Fase 7 (D29)") e o grafo, que põe o 30.1 na onda 60, logo depois do 29 na onda 59 (`tasks.md:1049-1050`).
- O design aceita a ordem nova: as fases Q começam quando a etapa delas está em paridade, e "A Fase 7 não espera as fases Q" (`design.md:3497`; `requirements.md:746`). Mas o D29 diz "logo depois da paridade" (`design.md:574`). Um worker que siga o grafo vai achar que a Q1 espera o checkpoint 29.
- Correção: a R5, que é o primeiro item a mexer no `tasks.md` depois da Fase 6, troca as três passagens. No grafo, as ondas 53 a 59 (Fase 7) vão para depois da onda 80 (checkpoint 35), e as ondas de Q3 a Q5 ficam depois da Fase 7. Uma linha nas Notes ou no D29 registra a decisão do usuário (2026-11-29, 16:10). Os requisitos não mudam.

### Achado 5 — importante — Fase 7: renders do Python sem sirene só no cache

- O render do Python sem sirene da 25.8 fica em `~/Library/Caches/RemixStudio/audicao/<musica>/` (`scripts/fase6_render_python_sem_sirene.py:11`), e não em `.stems/referencias/qualidade/`. "Limpar caches", em Ajustes ▸ Armazenamento, apaga esses arquivos.
- Depois da Fase 7 não dá para refazê-los, porque o script usa a `.venv` e `remixer/`. A 27.2 só confere `.stems/referencias/` e a linha de base em `.stems/referencias/qualidade/` (`tasks.md:634`). A 27.4 só guarda `.stems/referencias/` e os pesos (`tasks.md:641`).
- A ordem nova piora isso: a 31.4 quer reaproveitar a sessão da 25.8, e as decisões da Q2 guardam o resumo das A/B (`tasks.md:795`) em `~/Library/Application Support/RemixStudio/AB/`, que nenhuma das duas tarefas cobre.
- Correção:
  - Copiar `plano_sem_sirene.json` e `python_sem_sirene.wav` das duas músicas para `.stems/referencias/qualidade/`.
  - Acrescentar à 27.2 e à 27.4 esses arquivos e a pasta `~/Library/Application Support/RemixStudio/AB/`.

### Achado 6 — importante — a regra "sem sirene" não está no plano da Q1 e da Q2

- A Fase 6 trouxe uma regra do usuário: as sessões ABX da 25.8 usam uma cópia do plano sem "sirene" no `fx` (`Tests/RemixMotorTests/AudicaoTests.swift:27`, sem commit; `scripts/fase6_render_python_sem_sirene.py:1`). A 25.8 registra a regra no "Feito em" (`tasks.md:616`), mas o segundo item dela ainda fala do `remix.wav` de 27/11 (`tasks.md:615`).
- A 31.4 manda fazer o ABX "dos dois remixes de 27/11 contra o `v1` nativo" e reaproveitar a 25.8 "se ela já fez essa comparação" (`tasks.md:704`). A 25.8 comparou outro render do Python, o sem sirene, e não o `remix.wav`. Ao pé da letra, a regra de reaproveitar não se aplica.
- A 31.3 fixa os planos de 27/11, que têm sirene (`tasks.md:700-702`).
- Nenhuma tarefa da Q2 tira a sirene. A única tarefa da Q2 que cita a sirene é o passa-alta da `F-FX-SEM-SUB` (`tasks.md:781`). Se alguém espera que "a Q2 tire a sirene", essa premissa está errada.
- Correção: perguntar ao usuário antes da R5 se a linha de base da Q1 e todas as A/B da Q2 usam planos sem sirene. A recomendação é que sim, pela coerência com a 25.8:
  - A 31.3 fixa a cópia sem sirene como versão "editado" do plano.
  - A 31.4 reaproveita o ABX da 25.8 e da 25.9, e o texto da 31.4 registra isso.
- Se o usuário quer o remix sem sirene de verdade, isso pede uma tarefa própria de planejamento. Mudar as regras quebraria a paridade da Propriedade 5. Pelo critério 47.6, a correção teria de ir para um caminho `v2`.

### Achado 7 — importante — a 25.9 ainda está aberta

- A 25.9 é do usuário e está `[~]` (`tasks.md:618-620`). A 31.4 depende do resultado dela para reaproveitar o ABX (Achado 6).
- Há um risco a mais: se a chat da Fase 6 anotar a 25.9 e o 26 enquanto a R5 roda, as duas chats editam o `tasks.md` e o `AudicaoTests.swift` no mesmo checkout.
- Correção: anotar a 25.9 e fechar o 26 antes de despachar a R5, ou fazer da R5 a dona desse registro quando o usuário trouxer o resumo.

### Achado 8 — menor — o Python vivo ajuda a Q1, mas cria dependências para a Fase 7

- Com a `.venv` presente, a 30.4 pode medir as diferenças de filtros e janelas rodando de novo os scripts da triagem (`tasks.md:681`; `.stems/referencias/qualidade/triagem-2026-11-28/m1_remixes.py`). Isso é bom.
- O custo: cada script novo em `scripts/` e cada teste Swift que manda rodar Python vira limpeza na Fase 7. Já existem dois casos:
  - `Tests/RemixMotorTests/AudicaoTests.swift:157`, que diz "rode antes .venv/bin/python scripts/fase6_render_python_sem_sirene.py".
  - `Tests/RemixCoreTests/EstudioTests.swift:7` e `:21`, que leem `remixer/web_ui.html` e passam calados se o arquivo sumir.
- O checkpoint 29 exige que "nenhum arquivo do repositório depende de `remixer/` nem da `.venv`" (`tasks.md:662`).
- Correção: uma regra para a R5 e a R6: nenhum teste Swift chama Python nem lê `remixer/`. Uma saída do Python usada como referência vai para `Tests/Referencias/` (versionada) ou para `.stems/referencias/` (local, com `.enabled(if:)`). A 27.1 lista os dois casos acima.

## 2. Arquivos da Fase 6 que a Q1 ou a Q2 também mexem

A R5 começa depois do commit da Fase 6, então não há edição ao mesmo tempo, salvo no caso do Achado 7. A ordem de dono abaixo vale para as rodadas.

| Arquivo | Fase 6 (sem commit) | Q1 | Q2 | Dono e ordem |
|---|---|---|---|---|
| `tasks.md` | marcando 25.1 a 25.8 agora; depois 25.9 e 26 | 23.x, 24, 30–32 e a ordem nova (Achado 4) | 33–35 | um escritor por vez: F6 → R5 → R6 |
| `Sources/RemixCore/State/Pipeline.swift` | 25.4 (+31 −13) | 31.2, se `prepararAB` virar ação do pipeline | 33.7 (laço de verificação) | F6 → 31.2 → 33.7 |
| `Sources/RemixCore/State/FilaDeJobs.swift` | +8 | 31.2: `AcaoDoJob.prepararAB` (hoje só `completo` … `musicaDeTeste`, `FilaDeJobs.swift:7`) | 33.2: perfil e flags no `OpcoesDoJob` (`FilaDeJobs.swift:26-27`); 33.7: `verificar` | F6 → 31.2 → 33.2 → 33.7 |
| `Sources/RemixMotor/include/remix_motor.h` | 25.2: `rm_separar` com `opcoes_json`, ABI 2 (`Sources/RemixMotor/ponte/motor.cpp:12`) | nada: `rm_detalhar_analise` e `rm_medir_audio` já estão declarados (`remix_motor.h:111-119`) | nada: perfil, flags e métricas vão no `opcoes_json` do `rm_renderizar` (`remix_motor.h:88-90`) | F6. Quem mudar uma assinatura sobe `rm_versao_abi` e anota |
| `Sources/RemixMotor/diagnostico/registro.cpp` e `.hpp` | `registrar_separacao` | registro das métricas v2 e dos detalhes | primitivas das flags, se houver | uma linha por módulo; conflito só de texto |
| `Sources/RemixStudio/State/EstudioStore.swift` | +81 | 31.1 e 31.2 | 33.2 | F6 → 31.1/31.2 → 33.2 |
| `Sources/RemixStudio/Views/Shell/JanelaPrincipalView.swift` | +6 | 31.1 (painel Diagnóstico) | — | F6 → 31.1 |
| `Sources/RemixStudio/Views/Ajustes/AjustesView.swift` | 25.5 (aba Separação) | — | 33.2 (Ajustes ▸ Qualidade) | F6 → 33.2 |
| `Sources/RemixStudio/Views/Fonte/FonteView.swift` | 25.x | — | — | sem choque: a Saída da 33.2 fica em `Views/Direcao/DirecaoView.swift`, que a F6 não mexe |
| `Tests/RemixMotorTests/AudicaoTests.swift` | 25.8 (+98) | 31.4 (preparo das sessões) | preparo de cada A/B da 34 | F6 → 31.4 → 34.x, uma função por fase |
| `Tests/RemixMotorTests/CancelamentoTests.swift` | 25.2 (Propriedade 26) | 30.3 e 30.5 deveriam entrar (Achado 10) | — | F6 → Q1 |
| `Tests/RemixCoreTests/PipelineTests.swift` | +133 | 31.2 | 33.7 | F6 → 31.2 → 33.7 |
| `Tests/RemixMotorTests/MedicaoTests.swift` | 25.7 (+121) | — | — | sem choque |

Arquivos que só a Q1 e a Q2 dividem:

| Arquivo | Q1 | Q2 | Dono e ordem |
|---|---|---|---|
| `Sources/RemixMotor/ponte/render.cpp` | 30.3 (`"metricas": "v2"`) | 33.1 (perfil e flags) | 30.3 → 33.1 |
| `Sources/RemixMotor/efeitos/limiter.*` | 30.2 (instrumentação que não muda o v1) | 34.6 (`F-MASTER-DINAMICO`) | 30.2 → 34.6 |
| `Sources/RemixCore/Qualidade/AB/PreparoAB.swift` | 31.2 | 33.2 (Achado 9) e o preparo das A/B da 34 | 31.2 → 33.2 |
| `Sources/RemixCore/Recursos/Skills/limiares.json` | 30.6 cria | 33.6 lê; 34.1 e seguintes acrescentam chaves | Q1 cria, Q2 só acrescenta |

## 3. Tamanho

### Q1 cabe numa chat, se as perguntas vierem antes

- A R5 tem 12 itens: 23.4, 24, 30.1 a 30.6 e 31.1 a 31.4. A Fase 4 tinha 13 subtarefas, com 300 min, e a Fase 5 parte 2 tinha 11. As duas fecharam numa chat cada.
- A Q1 pesa mais que a contagem sugere:
  - DSP novo: a 30.1, a 30.2 com 8 métricas e a 30.5 com 6 detalhes da análise.
  - Uma tela (31.1) e um job novo (31.2).
  - Duas separações de cerca de 7 min cada (Achado 3), duas análises e renders de 4 músicas para a linha de base (31.3 e 31.4).
  - A suíte inteira levou cerca de 13 min por rodada antes da Fase 6: 627 s no `RemixMotorTests` e 155 s no `RemixCoreTests` (`fase5p2-relatorio.md:128-129`).
- Recomendação: uma chat com 300 a 360 min, depois das respostas do Achado 2.
- Se for preciso cortar: R5a = 23.4, 24 e 30.1 a 30.5 (motor, sem usuário); R5b = 31.1 a 31.4 e 30.6. A 30.6 vai junto da R5b porque depende da 31.3.

### Q2 não cabe numa chat

- A Q2 tem 21 itens e 6 paradas do usuário. No grafo, as paradas são em série: cada flag espera a A/B da anterior (`tasks.md:1059-1069`). Uma chat só ficaria parada 6 vezes, cada vez por 30 a 50 min de escuta (seção 4) mais a espera.
- Corte recomendado:

| Chat | Itens | Paradas | Por quê |
|---|---|---|---|
| R6a | 33.1 a 33.8 | nenhuma | base: perfis, flags, formato 2, verificador e as Propriedades 27, 28 e 33 |
| R6b | 34.1 a 34.7 | 34.3, 34.5 e 34.7 | grave e master; a 34.6 depende da instrumentação do limiter da 30.2 |
| R6c | 34.8 a 34.13 e 35 | 34.9, 34.11 e 34.13 | voz, fx e breque; fecha o checkpoint 35 |

- Alternativa: implementar as 6 flags antes das 6 A/B. A Propriedade 28 isola cada flag (`design.md:3138-3142`), e cada A/B é `v1` contra `v1` com uma flag (`tasks.md:759`). O ganho são 5 voltas a menos. O custo: se uma A/B mostrar que a abordagem do grave está errada, a flag seguinte do grave (34.4 depois da 34.1) vira retrabalho. A ordem em série é a do grafo hoje; a escolha é do conductor ou do usuário.
- Se o usuário ouvir enquanto uma chat compila a próxima flag, o `swift run RemixStudio` dele recompila o código pela metade. Nesse caso, o usuário abre o app por uma cópia do binário já pronto.

### Dono de cada arquivo dividido

Ver as tabelas da seção 2. Regra geral: o item que cria o arquivo é o dono, e os seguintes só acrescentam. Exemplos: `limiares.json` (30.6), `PreparoAB.swift` (9.4; depois a 31.2 e a 33.2), `Pipeline.swift` (21.2; depois 25.4, 31.2 e 33.7) e `remix_motor.h` (5.2; só a Fase 6 mudou, a Q1 e a Q2 não precisam mudar).

## 4. O que o usuário faz na Q1 e na Q2

Base do cálculo:
- Trechos de cerca de 8 s (último build) e 16 s (8 compassos do drop) a 120 BPM, como na 19.10 ("build 80–88 s, drop 88–104 s", `tasks.md:498`).
- 2 pares por música, R = 3 e 2 controles por sessão (`design.md:1716`).
- Um ABX tem 8 ensaios por música (`fase3-relatorio.md:69`).
- Uma preferência com 4 músicas tem 26 ensaios numa sessão, ou 32 em 4 sessões de 8. Nos dois casos ficam 24 ensaios válidos.
- Cada ensaio leva 1 a 1,5 min: ouvir X e Y cerca de duas vezes, e dar a nota geral e as 6 notas por sintoma.
- Com 24 ensaios válidos, a candidata precisa de 17 vitórias no sintoma-alvo (p ≈ 0,032, binomial exata).

### Q1

| Quando | Item | O que o usuário faz | Tempo |
|---|---|---|---|
| antes da R5 | 31.3 | escolhe regras ou Gemini para as duas músicas sem plano; com Gemini, autoriza o gasto | 2 min |
| antes da R5 | 31.4 | escolhe o par da primeira sessão de preferência | 2 min |
| antes da R5 | Achado 6 | decide entre planos com ou sem sirene | 1 min |
| R5, talvez | 31.3 | confirma o download dos pesos ou aponta o arquivo local | 1 min |
| 31.5 | ABX da linha de base | nada, se reaproveitar a 25.9; senão, 2 sessões de 8 ensaios | 0 ou 10–20 min |
| 31.5 | primeira preferência com notas por sintoma | 26 a 32 ensaios | 30–50 min |
| 31.5 | ranking de sintomas | revisa e confirma | 10 min |

Total da Q1: cerca de 45 a 80 min de escuta, em 1 a 3 sessões.

### Q2

| Parada | Flag | Tempo |
|---|---|---|
| 34.3 | `F-GRAVE-DUCK` | 30–50 min |
| 34.5 | `F-GRAVE-SAT-MULTIBANDA` | 30–50 min |
| 34.7 | `F-MASTER-DINAMICO`; também decide o alvo de LUFS do funk (`tasks.md:772`) | 30–50 min |
| 34.9 | `F-VOZ-POR-SECAO` | 30–50 min |
| 34.11 | `F-FX-SEM-SUB` | 30–50 min |
| 34.13 | `F-BREQUE-COM-CAUDA` | 30–50 min |

- Em cada parada, o usuário também confirma a decisão (aprovar, manter `experimental` ou remover) depois de ver o resumo (`tasks.md:760`). São uns 5 min.
- Total da Q2: cerca de 3,5 a 5,5 h de escuta, em 6 blocos. O R19 pede sessões curtas (`design.md:3559`), então cada bloco pode virar 4 sessões de 8 ensaios, uma por música.

## 5. Premissas erradas e trabalho que muda de item

- Achado 1: o checkpoint 32 está na R5, mas depende da 31.5.
- Achado 6: "a Q2 tira a sirene" não está em nenhuma tarefa. E "reaproveitar a 25.8" não vale ao pé da letra por causa da sirene.
- A premissa do seed sobre o design está certa: "A Fase 7 não espera as fases Q" (`design.md:3497`). O D29 ("logo depois da paridade", `design.md:574-577`) fica dobrado e deve registrar a mudança (Achado 4).

### Achado 9 — importante — a 31.2 já fala de perfil e flags, que só existem na Q2

- A 31.2 diz que o `PedidoDeSessaoAB` "renderiza … as versões que faltam (perfil, flags e versão do plano)" (`tasks.md:697`). Hoje o motor recusa qualquer perfil que não seja `v1`, com "O perfil v2 do render ainda não existe." (`Sources/RemixMotor/ponte/render.cpp:45-47`). O `PedidoDeSessaoAB` atual não tem esses campos (`Sources/RemixCore/Qualidade/AB/PreparoAB.swift:33`). Perfil e flags chegam na 33.1 e na 33.2 (`tasks.md:719-726`).
- Risco: a R5 cria campos que não consegue testar, ou para para perguntar. Isso é trabalho da Q2 dentro da Q1.
- Correção: a 31.2 faz só versões de plano, com o perfil fixo em `v1`. O texto da 33.2 ganha "`PedidoDeSessaoAB` com perfil e flags", com o teste.

### Achado 10 — menor — operações novas do motor fora da Propriedade 26

- `rm_detalhar_analise` e `rm_medir_audio` recebem um `RMJob` (`remix_motor.h:114-119`). A Propriedade 26 vale "para toda operação do motor" (`design.md:3126-3130`). A 25.2 pôs a separação na suíte (`tasks.md:587`), mas a 30.3 e a 30.5 não dizem o mesmo (`tasks.md:676-687`).
- Correção: acrescentar à 30.3 e à 30.5 "entrar na suíte da Propriedade 26 (`Tests/RemixMotorTests/CancelamentoTests.swift`)".

### Achado 11 — menor — a 30.3 muda a leitura de `metricas`

- Hoje `"metricas"` é booleano, e qualquer outro valor vira `true` (`render.cpp:41-43`). A 30.3 usa `"metricas": "v2"` (`tasks.md:677`).
- Correção: aceitar `true` e `false` como hoje e também `"v2"`, com um teste para os três. Os renders de paridade da 16.2 não podem mudar (`tasks.md:674`).

## 6. A 23.4 e o checkpoint 24: o que falta de verdade

### Achado 12 — importante — a evidência da 23.3 está fora do git

- O relatório, o `gemini-real.log` e o `build.log` estão sem git no worktree: `git -C /Users/thiagosouza/remix-llm-gemini status` mostra os três como `??` (`gemini-real-23-3.md:82`). O `main` não tem esse relatório (`git ls-files .kiro/reports` lista só `fase3`, `fase4` e `fase5p2`).
- Correção: a R5 copia `gemini-real-23-3.md` para `/Users/thiagosouza/remix-llm/.kiro/reports/` e põe no commit. O log pode ficar no worktree. O relatório diz que ele foi conferido e não tem chave (`gemini-real-23-3.md:74-78`).

### Achado 13 — menor — a 23.4 é um registro, não código novo

- O catálogo já tem `transporte: .interactions` no `gemini-3.7-flash` (`Sources/RemixCore/API/ModelosGemini.swift:134-140`). O `Tests/RemixCoreTests/CatalogoGeminiTests.swift:33` já confere `.interactions` em cada linha. O teste real conferiu `transporte.tipo == .interactions` com plano válido (`gemini-real-23-3.md:55`; `Tests/RemixCoreTests/GeminiRealTests.swift:48-61`).
- Então a 23.4 se resume a:
  - Um comentário na entrada do `gemini-3.7-flash` com a data, o commit `8dc1496` e o relatório.
  - A nota em `tasks.md:567-571`.
  - Nenhuma lógica nova e nenhum teste novo; o relatório da R5 diz isso.
- O `TransporteGenerateContent` não entra (`gemini-real-23-3.md:57`; `requirements.md:380`, critério 24.4).
- Quatro trechos do design ainda dizem que o modelo não foi confirmado: `design.md:491`, `:1151`, `:3544` (R7) e `:3561` (R21). Cada um ganha uma linha: "confirmado em 29/11 pela 23.3".
- Sem ação, só para registro: `TipoDeTransporte.generateContent` (`ModelosGemini.swift:10`) não tem implementação, e o `PlanejadorGemini` usa `TransporteInteractions()` por padrão (`Sources/RemixCore/Planejamento/PlanejadorGemini.swift:138`). O campo do catálogo não escolhe o transporte. Hoje isso não importa.

### Achado 14 — importante — o checkpoint 24 pede uma conferência do inventário e a suíte depois da Fase 6

- O critério (`tasks.md:574`; `requirements.md:734`) pede:
  - Toda linha do inventário implementada.
  - Paridade nas Propriedades 3, 4, 5, 11 e 24.
  - Sessões reais com plano válido.
  - A decisão do `gemini-3.7-flash`.
  - A estatística do ABX passando (Propriedade 34).
- O que já existe:
  - Sessões reais com plano válido e revisão funcionando (`gemini-real-23-3.md:51-55`).
  - A chave veio do Keychain, item `RemixStudio.Gemini`, então a 23.2 foi cumprida pelo usuário (`gemini-real-23-3.md:74`).
  - A suíte da Propriedade 34 (`Tests/RemixCoreTests/ABTests.swift:354-356`, mais o teste de interrupção em `:293`).
  - As Propriedades 3, 4, 5, 11 e 24 estão em `PlanosExistentesTests`, `ValidacaoTests`, `RegrasTests`, `SchemaTests` e `CriticaTests` (tarefas 10.4, 10.3, 10.10, 10.11 e 10.13).
- O que falta:
  1. Ninguém conferiu as 30 linhas do inventário (`design.md:1321-1352`) uma a uma. O relatório da Fase 5 parte 2 diz que as telas não foram percorridas (`fase5p2-relatorio.md:152`). A R5 escreve uma tabela com linha, código e teste. Isso mostra "implementada"; "funciona" é da 27.3, do usuário.
  2. A suíte inteira na árvore com o commit da Fase 6. A última rodada inteira foi antes dela (`fase5p2-relatorio.md:120-129`).
  3. Os resultados da 23.3 escritos no texto do 24, como a 23.3 pede (`tasks.md:565`).
- Correção: a R5 faz os passos 1 a 3 antes de marcar 23.2, 23.3, 23.4, 23 e 24.

## Fora desta revisão

Não rodei build nem testes, então os tempos são estimativas a partir dos relatórios. Não abri o `.env`, o Keychain nem as sessões A/B do usuário. Li as mudanças da Fase 6 como estavam entre 16:52 e 17:05; elas podem mudar até o commit.
