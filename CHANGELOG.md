# Changelog

Todas as mudanças relevantes deste projeto são registradas aqui.

O formato segue o [Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/), com as seções em português. O app ainda não publica
versões numeradas, então as entradas ficam em **Não publicado** até a primeira versão. O histórico anterior a este arquivo está no
`git log`.

## [Não publicado]

### Removido

- **Instrumentos e efeitos sintetizados** (`Models/Plano.swift`, `ponte/dominio.cpp`, `Recursos/Skills/`, `Recursos/Prompts/`): o remix
  toca só a voz, os stems originais e Apple Loops. Saíram a bateria, o baixo e os sintetizadores programados, a síntese em C++, o sampler
  do Logic, o Banco Livre e os efeitos `riser`, `virada`, `sirene`, `rolo_de_caixa`, `impacto`, `downlifter` e `prato_reverso`. Ficam os
  efeitos que processam áudio: filtros, reverb, eco, gate, parada de fita e pausa.
  - Um projeto antigo abre com o áudio já renderizado intacto. Para renderizar de novo, o app avisa que o plano usa sons removidos e pede
    outro plano; o motor recusa o antigo com a mesma mensagem.
  - Os presets de regras escolhem loops do Catálogo e, onde nenhum serve, tocam os stems originais. O planejador **Automático** passa a
    usar o Gemini v2, que busca loops; o Gemini clássico só trabalha com voz, chops e stems.
  - No editor, a grade de passos dá lugar à aba **Loops**, com volume e remoção. Ajustes ▸ Timbres virou **Sons**.
  - O MIDI exportado tem a estrutura do remix e a melodia dos chops. No set, saíram os efeitos `noise_riser` e `sub_drop`.
  - Saíram as flags `F-GRAVE-DUCK`, `F-GROOVE-SIMBOLICO`, `F-BAIXO-ROBUSTO` e `F-HARMONIA-VITERBI`, e a ferramenta `sugerir_variacoes`.
  - Motor na ABI 14; as 17 skills, os exemplos e os prompts foram reescritos para loops.
- **Janela separada do editor e tema "Escuro fixo"** (`Editor/`, `Theme/Tema.swift`): o editor virou um modo da janela principal e segue o
  tema do sistema.

### Alterado

- **Modelos trocados** (`Audio/ModelosOpcionais.swift`, `Letra/TranscritorWhisper.swift`): a letra usa o **Whisper medium** (~1,5 GB) no lugar do
  large-v3-turbo, a grade usa o **Beat This! final** no lugar do small, e o refino vocal padrão é o **RoFormer v2**, na GPU.
  - Sem o final ou o v2 na pasta, valem o small e o v1. Os dois novos estão na release `modelos-v5`.
  - A letra e a grade são refeitas quando a música é processada de novo; o cache antigo não é apagado.
  - As marcações que o medium escreve (`[Music]`, `♪`, `[BLANK_AUDIO]`) não entram na letra.
- **Menos voz picotada** (`Recursos/Prompts/PROMPT_SISTEMA_V2.txt`, `Recursos/Prompts/remixes_dj.txt`): o planejador v2 parte da voz cantada em
  frases inteiras e usa chops em até um terço dos compassos. Num pedido instrumental, a melodia vem dos loops e da harmonia original, e o
  modelo do set não pede mais chops por conta própria.
- **A voz mantém o tempo do cantor** (`render/flags/voz_micro_quant.cpp`): a `F-VOZ-MICRO-QUANT` voltou a `experimental`, e o app não a liga
  mais. Ela puxava cada sílaba para a semicolcheia mais próxima, até 25 ms, mesmo com o BPM do remix igual ao da original.
- **O volume do plano vale de fato** (`render/renderizador.cpp`): o motor mede os níveis automáticos com todos os volumes em 1 e aplica
  depois o `volume` dos loops, das batidas e dos chops. Antes, o nivelamento dos loops harmônicos, das texturas e dos chops desfazia o
  volume pedido, e baixar a bateria ou o baixo puxava as outras camadas junto.
  - Um plano com volumes diferentes de 1 soa diferente ao ser renderizado de novo; com todos em 1, o render não muda.
- **Tags livres no `buscar_sons`** (`Catalogo/TagsDeSom.swift`, `Catalogo/RanqueadorDeSons.swift`, `Qualidade/Ferramentas/SonsDoCatalogo.swift`;
  Requisito 21 de `.kiro/specs/catalogo-de-sons`, design em `docs/superpowers/specs/2026-12-20-tags-livres-nos-sons-design.md`)
  - O agente pede `tags` (gênero, categoria, subcategoria, descritores da Apple e pacote) e combina à vontade. Tags e `consulta` só
    reordenam: nenhuma tira resultado (antes a `consulta` exigia todas as palavras, e 7 de 18 buscas reais voltaram vazias).
  - Cada resultado traz `tags` e `casou`; a resposta traz `candidatos`, `tags_disponiveis` (as tags mais comuns entre os candidatos, com a
    contagem) e `nao_encontradas`. Português comum vira o vocabulário da Apple (escuro → Dark, seco → Dry, chimbal → Hi-hat).
  - Com tags pedidas, o palpite de gênero do kit não conta. No kit house, todo gênero com "house" ganha a nota (antes "Bass House" e
    "Electro House" valiam 0).
  - `limite` vai até 12 (era 8) e o orçamento padrão é de 12 buscas por sessão (era 6), com stepper em Ajustes ▸ Qualidade. Um ajuste já
    gravado continua valendo.
  - Sem a `F-SONS-DO-CATALOGO`, as declarações e os prompts saem com os mesmos bytes (Property 19).

### Adicionado

- **GPT pelo Codex** (`Platform/Codex.swift`, `Platform/LeitorDoCodex.swift`, `Platform/CLIDoModelo.swift`; sonda em `docs/spikes-codex.md`): o
  `codex` instalado no Mac, com a conta do ChatGPT, planeja e revisa remixes, monta e revisa sets e responde no chat do Editor, com as mesmas skills
  e ferramentas do Claude Code. O padrão é o GPT-6.3 Astra com esforço `high`.
  - O modelo, o esforço e o caminho do `codex` ficam em Ajustes ▸ Qualidade ▸ Codex; o modelo e o esforço, também no Preparo e em Montar Set.
  - A sessão não tem terminal, web nem escrita de arquivos, e usar algo de fora do app a encerra. Sem o login do ChatGPT, ou com uma chave de
    API, ela não abre. O primeiro uso pede confirmação, porque os dados vão à OpenAI e a sessão gasta a cota da assinatura.
  - O Automático continua sem usar o Codex.
- **Músicos do app, a começar pelo baixo** (`RemixCore/GeracaoMusical/`, `RemixMotor/instrumentos/`, flag `F-INSTRUMENTOS`): um baixista compõe a linha
  nos acordes de cada seção e o motor a toca, com som de sintetizador ou de baixo elétrico. É código novo, sem nada da síntese removida em 24/12.
  - Já nasce ligado: os planejadores escalam o baixista onde nenhum loop de baixo combina com os acordes. Um plano antigo soa como antes.
  - No Editor, a seção ganhou **Músicos**: som, estilo, complexidade, intensidade, volume e **Gerar de novo**, que troca só a ideia daquela
    seção. O chat faz o mesmo, sempre como proposta. A mudança soa ao vivo, sem render.
  - Há seis estilos: house, tech house, afro house, funk, trap e pop.
  - O `arranjo.mid` leva uma faixa por músico. Um plano sem músicos leva o baixo e os acordes como sugestão.
  - Motor na ABI 17, com `rm_tocar_instrumento` e a tabela `partes`; a skill `camadas-e-loops` foi à versão 0.6.0.
- **Escuta ao vivo no Editor** (`State/AoVivoDoEditor.swift`, `RemixCore/Editor/MontagemDaEscuta.swift`, `RemixMotor/escuta/`): as edições soam
  na hora, sem renderizar a cada mudança. O transporte ganhou a fonte **Ao vivo**, ao lado de Remix e Prévia.
  - Mover, trocar ou tirar loops, mudar volumes e mudar a ordem das seções só remonta o que já está pronto, com o som tocando. Mudar a voz,
    a `fonte` ou os efeitos de uma seção renderiza só ela em segundo plano; até chegar, ela toca como era.
  - Com as edições paradas por um segundo, um render de fundo refaz a música inteira e devolve o som do master. A barra de status diz em que
    ponto está. Mudar o BPM ou o tom espera esse render.
  - **Ouvir seção** leva a cabeça de leitura até a seção e a repete, sem render. Ao abrir o Editor, a música é preparada uma vez; até lá,
    tocam o Remix e a Prévia, como antes.
  - Motor na ABI 16, com o mixer da escuta (`rm_escuta_*`). O remix renderizado não muda.
- **Editor completo do remix** (`Editor/`, `RemixCore/Editor/`, `State/EscutaDoEditor.swift`): o seletor **Remix | Editor** (⌥⌘E) troca o
  conteúdo da janela principal.
  - **Biblioteca de loops** com busca, filtros e a combinação com a seção escolhida. Toca no original, no tom do remix ou por cima dele, e
    os loops entram por arrasto, **Adicionar** ou **Trocar**.
  - **Timeline editável**: mover, esticar, criar, duplicar, dividir, reordenar e apagar, com os limites do validador e um passo de ⌘Z por
    gesto. O inspetor tem os campos da seção e do plano.
  - **Ouvir seção** renderiza só o trecho, sem versão nem pasta de render. O **mixer** grava os volumes no plano; mudo e solo são só da escuta.
  - **Chat** com o Gemini, a Meta ou o Claude Code (`Editor/Conversa/`, `Recursos/Prompts/chat_do_remix.txt`): lista loops para ouvir e
    propõe edições, que só entram com **Aplicar**. Uma proposta feita sobre um plano que mudou não se aplica. A conversa fica em
    `editor/conversa.json`.
  - A validação do editor passa a usar as flags do projeto e o Catálogo, e aponta loop inexistente ou esticado demais.
- **Loops com entrada e saída** (`render/flags/sons_do_catalogo.cpp`, `Planejamento/Validacao.swift`): `secoes[].loops[]` ganhou `entra` e
  `sai`, compassos da seção a partir de 1, e o limite foi de 3 para 6 por seção. O mesmo loop pode repetir se os trechos não se cruzam.
  - Sem os campos novos, o render sai com os mesmos bits. O aviso `L-LOOP-CAMADAS` aponta mais de 3 loops soando no mesmo compasso.
- **Saturação neural v3, experimental** (`render/flags/sat_neural_v3.cpp`, `State/Pipeline+Saturacao.swift`, `tools/treino-bnns/`): a flag
  `F-SAT-NEURAL-V3` usa os pesos `sat-bnns-v3` na `F-SAT-NEURAL`, de que ela depende. Ainda não há pesos treinados nem publicados: o app não a
  liga, e o som de hoje não muda.
  - O pacote só vale com o SHA-256 conferido e os três perfis da mesma variante. Senão a flag sai com o motivo, no log e no `render.json`, e o
    job segue com a v2.
  - O job escolhe os pesos uma vez, antes da primeira prévia, e o render usa os mesmos. Se os arquivos mudarem no meio, o app avisa, e a
    comparação A/B é recusada.
  - Os scripts conferem pares gravados (alinhamento, ganho, canais e partições), treinam com alvos reais ou simulados e com mais contexto, e
    comparam v2 e v3 pelos mesmos pares.
- **Juiz local para o Claude Code**. No planejamento e na revisão de remixes, o app pode pedir uma correção se o Claude alegar que concluiu o
  trabalho sem registrar um plano ou recusar o pedido por falta de uma ferramenta que o estúdio oferece. A correção usa o saldo da sessão.
  O juiz usa o Foundation Models da Apple no Mac quando necessário e mantém as regras locais sem Apple Intelligence.
- **Volume dos sons da original** (`render/flags/volumes.cpp`, `Planejamento/Validacao.swift`): `secoes[].volumes` ajusta, por seção, `voz`,
  `bateria` e `harmonia`, e as peças de `bateria_pecas` (`kick`, `snare`, `toms`, `cymbals`), de 0,2 a 1,5. Campo da `F-VOZ-POR-SECAO`.
- **Aviso `L-VOZ-NA-HARMONIA`** (`Qualidade/Lint/LintMusical.swift`): o lint aponta a seção sem voz que toca só a `harmonia_original` de um
  trecho cantado. O stem da harmonia guarda um resto da voz, que aparece sem outra camada por cima; o aviso indica as fontes com pouca voz.
  O limiar (`L-VOZ-NA-HARMONIA-FRAC`, 0,5) está a validar.
- **Batidas avulsas do Logic** (`Catalogo/LeitorDePatch.swift`, `Planejamento/Validacao.swift`, `render/renderizador.cpp`): o Catálogo lê
  as peças de kit do Logic Pro que são uma amostra simples, sem efeitos, e o plano as toca em `secoes[].batidas`
  (`{id, compasso, tempo?, volume?}`), com a flag `F-SONS-DO-CATALOGO`.
  - Só para impactos, viradas e reforços: até 8 por seção, em até 2 compassos dela (1 nas de menos de 4 compassos).
  - `buscar_sons` ganhou `tipo` (`loop`, o padrão, ou `batida`). O motor aplica o trecho, a afinação e o volume do patch e toca a peça uma
    vez, no bus da bateria.
  - As amostras são lidas da biblioteca do usuário; nada é copiado para o app. Os patches com efeitos ou de sintetizador ficam de fora.
  - Fonte nova em Ajustes ▸ Sons, ligada por padrão. Motor na ABI 15.
- **Ajudantes na montagem do set** (`Agent/AjudantesDoSet.swift`, `Agent/EquipeDeAjudantes.swift`, `Agent/AutoMixDJToolExecutor+Ajudantes.swift`;
  design em `docs/superpowers/specs/2026-12-24-ajudantes-do-set-design.md`): o modelo que monta o set chama outras sessões dele com
  `spawn_helper` e continua trabalhando.
  - Três papéis: `remixer` faz um remix, `transitions` devolve uma proposta para as passagens da tarefa e `critic` compara o set com a Direção.
    Só o principal muda o plano, com `apply_proposal`, que recusa uma passagem que mudou.
  - Com ajudantes, `create_remix` dá lugar ao Remixador, e os remixes passam a dividir o limite comum: até 3 ajudantes ao mesmo tempo e 160
    chamadas por montagem, em Ajustes ▸ Qualidade.
  - Com a Direção preenchida, `propose_plan` cobra o Crítico uma vez. Se ele falhar ou não couber no limite, o set sai com um aviso.
  - Set ▸ Faixas ▸ Ajudantes liga, mostra e cancela. Desligados, as ferramentas e a instrução são as de antes.
- **Remover faixas do set** (`Storage/RemocaoDeFaixas.swift`, `Views/AutoMix/Library/AutoMixLibraryView.swift`): em Set ▸ Faixas, o botão
  **Remover**, a tecla ⌫ e o menu de contexto tiram uma ou várias faixas da biblioteca e do set montado. As outras faixas ficam com os cues,
  efeitos e transições delas; só a emenda entre as novas vizinhas é refeita. O áudio copiado e a análise vão para o Lixo, e ⌘Z traz de volta.
- **Auditoria do áudio do set** (`automix/set_audit.cpp`, `Render/AuditoriaDoRender.swift`, `Render/RenderizadorDoSet.swift`): depois de cada
  render, o app mede o áudio e mostra os defeitos, com o tempo de cada um, em Mix ▸ **Áudio do render**. A medição cobre batida fora da
  grade, salto na emenda, decks separados, buraco e silêncio nas emendas, transição ou solo que esvazia, grave somado, clipping e grade
  com o andamento errado.
  - O Revisor e o Compositor DJ recebem os defeitos do último render em `audit_mix` e conferem uma transição, só no trecho dela, com a
    ferramenta nova `check_render(index)`.
  - O auditor do plano ganhou avisos antes do render: `GRID_UNRELIABLE`, `PLAN_GRID_CHANGED`, `ANALYSIS_OUTDATED`, `WINDOW_LEVEL_DIP`,
    `LOOP_WEAK`, `LOOP_FAR`, `FX_NOT_RESOLVED`, `DECK_STRETCH_EXCESSIVE`, `TEMPO_JUMP`, `MASHUP_WITHOUT_BASE` e `STEMS_MISSING`.
  - `add_track_fx` e `set_loop` devolvem o aviso na hora em que o modelo põe um efeito ou um loop fora do lugar.
  - Motor na ABI 13.
- **Escolha do modelo Claude** (`Platform/ClaudeCode.swift`, `Views/Ajustes/SeletorDoModeloClaude.swift`): o planejador Claude Code oferece
  Opus, Sonnet, Haiku e Fable na versão mais recente que o `claude` instalado conhece, versões fixas (Opus 5.6, Sonnet 5.5…) e qualquer ID
  `claude-…`. O seletor aparece também no Preparo do remix e em **Montar Set**; a escolha é uma só, a de Ajustes ▸ Qualidade.
- **Set autônomo** (design em `docs/superpowers/specs/2026-12-22-set-autonomo-design.md`): ao montar, revisar ou compor um set, o modelo
  pode usar as ferramentas de remix, sem pedir confirmação e sem limite de quantidade.
  - Cria remixes de dois modos: com um pedido escrito por ele (`create_remix`) ou escrevendo o plano com as ferramentas do planejador
    (`open_remix`, `remix_*`, `finish_remix`). Cada um vira um projeto normal ligado ao set; a faixa original não muda.
  - Lê a biblioteca do set, põe, tira e troca faixas, e pode desligar uma flag do motor num remix, com motivo.
  - Põe loops do Catálogo de Sons por cima das transições (`search_loops`, `add_loop_layer`), na grade e na rampa de andamento do set. A
    transição mostra as camadas, com um botão para remover. O auditor avisa de grave dobrado, tons distantes e excesso de camadas.
  - "Deixar o modelo criar remixes", em Montar Set, desliga os remixes; "Permitir loops" desligado tira também as camadas.
  - O Claude Code pede uma confirmação nova nos sets, porque a sessão pode abrir outras e gastar mais da cota.
  - Motor na ABI 12.
- **Remix para DJ** (Arquivo ▸ Exportar): o `remix.wav` com o BPM e o tom nas tags ID3 (TBPM e TKEY) e, ao lado, um XML do Rekordbox com a grade de batidas e um hot cue em cada seção. Exportar um set em WAV ou AIFF grava também o XML, com um cue no começo de cada faixa.
- **Remixar várias músicas** (Arquivo e o "+" da lista): cada música vira um remix novo com a direção da tela e entra na fila. O rodapé da lista mostra quantos já terminaram.
- **Histórico de renders** na área do remix: clicar toca a versão, e a estrela a mantém completa.
- **Retenção dos renders** em Ajustes ▸ Armazenamento: mostra o espaço dos projetos e compacta os renders antigos, tirando os stems e o Dolby Atmos e mantendo o `remix.wav`, o plano e as métricas. Os 3 renders mais novos de cada remix e os marcados com estrela ficam completos. A compactação depois de cada render é opcional e vem desligada.
- **Atalhos de reprodução** (menu Reprodução): Espaço toca e pausa, ← e → andam 5 segundos, ⇧← e ⇧→ pulam de seção e ⇧⌘O troca entre a original e o remix. Os atalhos não agem enquanto um campo de texto tem o foco.
- Aviso no fim de um job (remix ou set) com o app em segundo plano: badge no Dock e notificação.
- Apagar um remix ou um set manda a pasta para o Lixo, e Editar ▸ Desfazer a traz de volta.
- A lista lateral ganhou busca, ordenação, o BPM e o tom de cada remix e um indicador de job em andamento. Soltar várias músicas na lista começa um set.
- A forma de onda do remix tem zoom (⌘− e ⌘=, ou o gesto de pinça), arrastar para tocar de outro ponto e o cursor de reprodução suave.
- `tools/git-hooks/pre-push` compila tudo e roda as suítes de referência antes do push. Liga com `git config core.hooksPath tools/git-hooks`.

### Corrigido

- **As batidas avulsas soam na escuta ao vivo** (`Models/Plano.swift`): o Editor só as tocava depois do render completo, porque a leitura de uma
  seção sozinha deixava de fora os campos do formato 2.
- **Busca de sons parada por minutos** (`Catalogo/PerfilHarmonico.swift`, `Catalogo/RanqueadorDeSons.swift`,
  `Qualidade/Ferramentas/FerramentasV2.swift`): os planejadores montavam a sessão sem o índice do Catálogo de Sons, então cada `buscar_sons` com
  seções analisava de novo o áudio de todos os loops tonais e jogava o resultado fora. Agora o perfil de cada loop fica guardado, a conta é
  feita pelo Accelerate em vários núcleos, e a busca responde em poucos segundos na primeira vez e em menos de um segundo nas seguintes.
- **Grade fora do lugar com confiança alta** (`Audio/AlinhamentoDaGradeNeural.swift`): quando a análise começava todos os compassos adiantados ou
  atrasados pelo mesmo tanto (100 ms, por exemplo), o remix e o set tocavam fora da batida, e a grade neural dizia ter 100% de confiança. Agora a
  grade inteira anda até os primeiros tempos que o modelo ouviu, e a confiança cai quando eles não batem com a grade. As grades em cache são
  refeitas; num set já analisado, use **Analisar** na biblioteca do set e monte o set de novo.
- **Voz cortada no meio na seção sem voz** (`render/renderizador.cpp`): quando a frase acabava logo antes da virada e a seguinte começava em
  cima dela, o motor tomava a nova pela anterior e deixava entrar até 1 compasso dela. No remix de "Housewife", 1,5 s de "go into my car"
  tocava no build sem voz e parava no meio. Agora a voz que começou até um tempo antes da virada e segue por mais de um tempo depois é
  cortada antes de entrar; a última palavra que cai no tempo 1 continua inteira. Vale com e sem flags: um remix com esse caso soa diferente
  ao ser renderizado de novo.
- **Remix do Claude sem Apple Loops** (`Planejamento/PlanejadorClaudeCode.swift`, `Qualidade/Ferramentas/FerramentasV2.swift`): o
  planejador do Claude Code perdia o Catálogo de Sons ao desligar o áudio experimental, então `buscar_sons` nunca chegava ao modelo e o
  remix saía só com voz e stems. O Gemini v2 e a Meta não tinham o problema.

- **Voz e harmonia fora da grade no remix** (`render/time_stretch.cpp`, flag nova `F-ESTICAR-NA-GRADE`, **experimental, ainda desligada no
  app**): ao mudar o andamento ou o tom, o esticamento se afastava da grade até 2,4 ms por segundo. No fim de um drop de 16 compassos, a
  voz ficava 37 ms atrasada em "Guess" e 31 ms adiantada em "Hot & Sexy"; com a flag, até 1,3 ms. Vale também para a bateria original e
  para os loops do Catálogo de Sons. Sem a flag, o render sai com os mesmos bits.
- **Batida e emendas do set** (`automix/stretch.cpp`, `automix/set_render.cpp`): as janelas saíam uns 46 ms adiantadas, as faixas com tom
  ajustado se afastavam da grade ao longo do solo (até 85 ms) e algumas emendas abriam até 20 ms de silêncio. Todo set renderizado de novo
  soa diferente.
  As repetições do eco em espiral também caem na batida: numa janela de 16 s, chegavam ao fim até 52 ms adiantadas.
- **Grade do set:** uma música com o andamento mal detectado (173 no lugar de 128 BPM) é conferida contra os ataques do áudio e refeita com as
  batidas do *Beat This!*, e a grade de uma música de andamento constante não oscila mais. **Analise a biblioteca de novo e monte o set outra
  vez** para os sets antigos ganharem a correção; o auditor avisa quais faixas faltam.
- **Montagem do set:** o loop de saída não vem mais de um trecho fraco ou distante; riser, filtro e repetição só entram quando resolvem num
  drop; a janela evita o ponto em que as duas faixas estão fracas; faixas de andamentos diferentes não usam mais a rampa constante; e trocar
  uma transição para mashup refaz as curvas.
- **Stems do set:** o app lembra o separador e a opção **Separar stems** de cada set e usa os stems que já existem, de qualquer separador.
  Antes, depois de reabrir o app, as transições com stems tocavam a mixagem inteira, sem aviso.
- O pipeline descarta stems vazios ou ilegíveis do cache e refaz a separação quando solicitada. O Set pode seguir sem esses stems.
- **Exportar sobre o próprio render não apaga mais o arquivo.** O app recusa quando a origem e o destino são o mesmo arquivo, e nos outros
  casos só troca o destino depois de a cópia estar completa. Vale para o remix, os stems e o Remix para DJ.
- **Projeto na fila fica protegido.** Trocar a música, mexer nos stems ou apagar um projeto é recusado também quando o job dele veio do
  **Remixar várias músicas** ou de um set, e não só da tela.
- **Trocar a música tira do projeto os stems prontos da anterior**, que ficam guardados em `stems-anteriores/`. Antes, o remix novo usava a voz
  da música antiga. Se a gravação falha, a música e os stems de antes continuam no lugar.
- O player carrega a música assim que ela é importada ou trocada, sem precisar reabrir o projeto.
- **Análise do set:** as músicas importadas durante a análise não somem mais, abrir outro set no meio dela não volta para o primeiro, e apagar
  o set não impede mais o Desfazer.
- **Transições do set** (`automix/set_render.cpp`, `automix/timeline.cpp`): os mashups e as trocas de vocal usam o trecho certo da música; o tom de
  uma faixa vale nela inteira, e não só nas transições; os loops de saída e de entrada repetem; e os efeitos que o modelo põe numa faixa soam
  no render. Sets que usam esses recursos soam diferente ao renderizar de novo.
- **Tracklist:** os tempos vêm do render, e copiar antes de renderizar, ou depois de mudar o plano, não dá mais tempos errados.
- **Set autônomo:** um remix que o modelo abre e abandona sai da lista e do disco, sem deixar referência no set.
- **Player do set:** buscar um ponto, retomar depois da pausa ou tocar outra faixa com uma tocando não faz mais o botão voltar para "Tocar"
  com o som saindo, nem recomeça a música com o Repetir ligado. No fim, Tocar recomeça. O cursor anda no tempo certo em arquivos fora de
  44,1 kHz. Abrir um set sem render não deixa mais o áudio e a onda do set anterior no transporte.
- **Player do remix:** com ele parado, clicar na onda, usar as setas ou abrir outra música atualiza o cursor, o tempo e a duração na hora.
- **Queda na análise:** num fade-out quase mudo, o HTDemucs em CoreML devolvia um bloco inteiro de NaN, que ia para os stems e derrubava o
  app na análise do baixo. O bloco agora é refeito com ganho e volta à escala. Stems do cache com NaN são separados de novo, e um áudio
  inválido vira mensagem de erro.
- O idioma automático da letra vem da detecção do Whisper. Antes, o app só testava português e inglês, e uma música em outra língua era transcrita na língua errada. As decisões antigas em cache são refeitas.
- "Renderizar" num projeto sem plano mostra o aviso do Claude Code e confere o login antes de planejar.
- "Limpar caches" apaga só os stems e as análises, como o diálogo diz. O modelo Whisper, o banco do RAG e o índice do catálogo ficam.
- Dois cliques seguidos não enfileiram dois jobs. Os arquivos de um projeto não podem ser trocados nem apagados durante um job dele.
- A sessão A/B renderiza com o separador do projeto.
- Um `projeto.json` ilegível não esconde os outros projetos da lista.
- Os detalhes de análise gravados antes de `smart_tempo` e `harmonia_viterbi` são recalculados.
- Um JSON aninhado demais é recusado com erro, sem derrubar o app.

### Alterado

- **As flags do motor ficaram fixas.** As 24 que sobraram no catálogo estão sempre ligadas (estado `padraoDoV2`) e saíram do
  Inspetor ▸ Motor. Todo job do app sai com elas, e as flags gravadas num projeto antigo não valem mais. Sem flags, o render
  continua a linha de base dos testes de referência, e os renders golden serão regravados de propósito.
- **F-SAT-NEURAL no funk satura também o baixo e o 808**, com o sub limpo abaixo do crossover (`bypass_below_hz`), no lugar
  da antiga multibanda. O grave do funk muda e precisa ser ouvido.
- **Abrir e renderizar ficou mais rápido.** Decodificar, converter e gravar WAV saíram da fila do motor e rodam em paralelo. Um job lê cada arquivo de áudio uma vez só. A letra e o RAG rodam junto com os detalhes da análise. A forma de onda de um render fica guardada (`picos.json`).
- A análise da biblioteca de um set separa a faixa seguinte enquanto analisa a atual.
- O modelo Whisper (1,5 GB) saiu de `~/Library/Caches`, que o macOS esvazia quando falta disco, e foi para a pasta dos modelos. A pasta antiga é movida na primeira abertura, sem baixar de novo.
- O "Preview parcial" escolhe as seções do plano com um clique. O estilo pronto em uso fica marcado. O modelo e o raciocínio do planejador ficam recolhidos.
- **Separação em CoreML mais rápida, com os mesmos modelos.** O HTDemucs, o DrumSep e o RoFormer preveem vários blocos ao mesmo tempo quando a memória permite, e as contas por amostra usam o Accelerate. O resultado não muda. Os três separadores passam a usar o mesmo `MotorDeBlocos`.
- **RoFormer para a GPU** (`melband-roformer-vocals-gpu-v2`, gerado por `converter_roformer_v2.py`). Com ele na pasta dos modelos, a separação Pro roda o HTDemucs na CPU e o RoFormer na GPU ao mesmo tempo. Sem ele, o app usa o v1. O pacote ainda não está publicado.
- O SHA-256 de cada modelo é calculado uma vez por processo enquanto o arquivo não muda.
- Os presets de remix variam o efeito das subidas e o chimbal dos drops repetidos. O Gemini clássico e os produtores v2 podem consultar `sugerir_variacoes` antes de registrar o arranjo.
- O AutoMix considera as transições recentes para variar passagens repetidas. A ferramenta `suggest_transitions` compara estilos na mesma janela e devolve opções auditadas para o DJ aplicar com `update_transition`.
- O cálculo de croma dos loops aplica a janela de Hann uma vez por trecho e reaproveita o sinal nas frequências analisadas.
- O Gemini mantém somente as entradas necessárias ao modo de retenção escolhido. O planejamento de remix reaproveita instruções e ferramentas por sessão e as atualiza quando o Gemini recusa áudio. A Meta deixa de receber a opção `com_audio` das prévias.
- O Set valida os argumentos de DJ antes de editar o plano e encerra o lote na primeira proposta válida. Alterar o plano invalida o render, os tempos da tracklist e as medições anteriores.
- A abertura de um remix compartilha a leitura da análise e dos stems com a letra. O identificador da pasta prevalece sobre o de um JSON copiado, e a importação do kit de bateria substitui cada sample de forma atômica.
- Os testes conferem também os arquivos CoreML sintéticos de pitch vocal, RoFormer e saturação v2. O exemplo de render sem trava usa as chaves do formato salvo.

- **Fusão AutoMix, etapa 5: Revisor e Compositor DJ sobre a sessão agêntica do v2**
  - O laço de ferramentas das sessões de DJ (Revisor, Compositor e Planejador do Set) é `SessaoAgenticaV2.conduzirFerramentas`: o mesmo
    orçamento, o mesmo tratamento de erro do provedor, a chave sanitizada nos logs e o lembrete de chamada malformada do laço do remix.
    `SessaoDJ.executar` deixou de ter laço próprio.
  - As ferramentas DJ chegam ao Claude Code pelo `ServidorMCPLocal` (`SessaoDJDoClaudeCode`); `FerramentasDJNoMCPTests` confere a lista, uma
    chamada, a recusa de ferramenta de remix e a parada em `propose_plan`.
  - O conhecimento de DJ saiu de `Recursos/Prompts/conhecimento_dj.md` e virou a skill `mixagem-de-set-dj` do catálogo (bundle 0.7.0, fonte
    F115 em `FONTES.md`, um exemplo). O RAG do Revisor fatia essa skill com o mesmo `ConstrutorDeCorpusRAG` do planejador de remix.
- **Fusão AutoMix, etapa 4: tempo real sobre o motor (ABI v11)**
  - `RemixMotor/automix/tempo_real.{hpp,cpp}` e `rm_tr_*`: console de dois decks com varispeed, EQ de 3 bandas LR4 (as mesmas cascatas do
    render), ganho, crossfader equal-power e limitador suave. `rm_tr_renderizar` não aloca nem trava. A prévia é aproximada de propósito
    e não bate amostra a amostra com o render offline.
  - `DJConsoleEngine` agora só liga um `AVAudioSourceNode` ao `TempoRealNativo`: saíram `AVAudioUnitEQ`, `AVAudioUnitTimePitch` e os
    mixers do AVAudioEngine. A API da classe não mudou. O `StudioAudioEngine` continua tocando arquivos já renderizados (sem DSP).
- **Fusão AutoMix, etapas 1 a 3 (ABI v11)**
  - **Golden renders e contrato da timeline** (`Tests/RemixCoreTests/GoldenRendersTests.swift`, `Tests/RemixCoreTests/Golden/golden-renders.json`):
    o render de um remix, de um set de duas faixas, de uma transição e de um set com cortes e loops, mais o texto da timeline compilada.
    Os áudios comparam-se por duração, pico, RMS e envelope por janela de 0,5 s; a timeline tem que ser idêntica. Para regravar de
    propósito: `REMIX_GOLDEN_GRAVAR=1 swift test --disable-sandbox --filter GoldenRendersTests`.
  - **Timeline e render do set num lugar só, o C++** (`RemixMotor/automix/timeline.cpp`, `automix/set_render.cpp`,
    `ponte/automix_set.cpp`): `rm_automix_compilar_timeline`, `rm_automix_renderizar_set` e `rm_automix_renderizar_transicao`.
    `TimelineCompiler.compile` e `MotorNativo.renderizarSet/renderizarTransicao` chamam a ABI. `rm_versao_abi() == 11`.
    Saiu `rm_automix_masterizar`: a master do set é `automix::master_set`, dentro do render.
  - **`AutoMixRendererV2` e `DeckStrip` removidos**: o `AutoMixStore` chama `MotorNativo.renderizarSet` direto.
  - **Dedup do DSP do AutoMix**: `lr4_sos` (antes duas cópias), `reamostrar_curva` (antes três), `mono_mix` e os ganhos da master
    (`master::ganhoLinear` e `master::multiplicar`) são compartilhados.

### Adicionado

- **Pop e synth-pop no gerador.** Dois estilos novos nas regras (`pop` e `synth_pop`), dois botões na Direção e duas receitas no prompt do Gemini clássico. O pop tem verso contido, refrão que abre e uma camada guardada para o fim; o synth-pop toca um gancho de sintetizador, sem voz, depois de cada refrão.
- **Skills `pop` e `synth-pop`** (bundle 0.8.0), com técnicas de Max Martin, Oscar Holter, Ian Kirkpatrick, Finneas, Jack Antonoff e Pet Shop Boys tiradas de entrevistas e guias (F116 a F125 em `FONTES.md`). Todas as regras são heurísticas.
- **Fusão nativa do AutoMix ao RemixStudio (ABI v10, zero Python em runtime)**
  (`Sources/RemixMotor/automix/`, `ponte/automix_dsp.cpp`, `Sources/RemixCore/AutoMix/`, `Sources/RemixCore/State/Pipeline+AutoMix.swift`,
  `Sources/RemixStudio/State/AutoMixStore.swift`, `Sources/RemixStudio/Views/AutoMix/`).
  - **DSP DJ C++20 + ABI v10 (`rm_versao_abi() == 10`)**: `TempoRamp` (rampa exata `constant`, `linear`, `s_curve`), EQ de 3 bandas
    (crossover LR4 + AP2), DJ Color Filter (Cytomic TPT-SVF), warping por rampa com `CRubberBand`, alinhamento de kick `< 150 Hz`,
    15 efeitos DJ beat-synced, waveform RGB 3-bandas, extrator de perfil espectral por batida e `rm_automix_masterizar`
    (EBU R128 + `BrickwallLimiter` True-Peak 4×, teto e fade-in do set).
  - **Análise sobre o que o remix-llm já calcula**: `Pipeline.insumosDaFaixaDoSet` reusa a análise do motor (tom, seções, compassos) com
    o `CacheDeAnalise`, a grade neural do Beat This! com o `CacheDaGradeNeural` e os stems dos separadores do app (HTDemucs nativo,
    CoreML ou CoreML + RoFormer), com os caches compartilhados com os remixes. A grade do set divide os compassos em 4 tempos (sem
    o antigo recuo silencioso para 120 BPM); a atividade de bateria, baixo e "outros" vem dos stems; o `MusicalKey` é uma visão
    Camelot da `Tonalidade`.
  - **Planejador `v2` (Swift 6)**: sequenciador Held-Karp (≤ 12) + 2-opt/Or-opt (> 12), gramática dos 11 estilos, mashups vocais,
    `MixPlanEditor` + `UndoStack`.
  - **Renderizador multi-deck `v2`, exportação e auditoria**: `TimelineCompiler`, `AutoMixRendererV2` (transição isolada e set completo,
    com os stems do cache nas transições com stems), `AutoMixExporter` (WAV 16/24-bit pelo gravador do motor, AIFF 24-bit e M4A AAC
    pelo `AVAudioFile`, + tracklist) e `MixAuditor` determinístico.
  - **Planejador do set, como na Direção do remix**: a folha **Montar Set** escolhe quem monta o set (`PlanejadorDoSet`: Automático,
    Gemini v2 com modelo e raciocínio, Meta e Claude Code com os modelos de Ajustes) e recebe uma Direção em texto livre. As regras
    montam o set base e o modelo escolhido o refaz pelas ferramentas de DJ (`read_track_analysis`, `pair_compatibility` e
    `reorder_tracks`, que remonta as transições pelo `AutoMixPlannerV2` em vez de pôr um bass swap fixo). O resultado entra direto,
    com desfazer; se o modelo falhar, fica o set das regras. O Automático usa o Gemini v2 com chave dele, senão a Meta, senão só as
    regras. A escolha, a Direção e as opções ficam no `set.json` (campos opcionais; um set antigo abre no Automático).
  - **Sessões de DJ (montar, revisar, compor)**: `AutoMixReviewerService` sobre `ConversaGeminiV2` e `ConversaMetaV2` (as conversas do
    planejador v2, com o histórico completo a cada turno) e sobre o Claude Code (a rodada e a supervisão do `PlanejadorClaudeCode`,
    agora em `RodadaDoClaudeCode`, comum ao remix e ao set, com as mesmas garantias: cobrança na assinatura, só as ferramentas do app,
    um único servidor MCP, conferência do login e o aviso da primeira sessão). O Revisor e o Compositor usam o planejador e o modelo
    do set; chave só do Keychain, orçamento `OrcamentoV2` de Ajustes e conhecimento de DJ (`Recursos/Prompts/conhecimento_dj.md`) num
    RAG local próprio, fora do catálogo de skills do planejador. As ferramentas rodam numa cópia do plano, com detecção de conflito
    (`staleBaseRevision`) e histórico JSON/Markdown.
  - **Interface unificada `.remix` / `.set` e Console DJ in-process**: `DJConsoleEngine` (dual-deck `AVAudioEngine`), `StudioAudioEngine`,
    projetos `.set` separados (`~/Library/Application Support/RemixStudio/Sets/<uuid>/`, preservando `projeto.json` 100% retrocompatível),
    abas Biblioteca (com a opção de separar stems), Mix, Console DJ, Roda de Camelot, FX Lab, Roteiro (o plano em JSON, editável) e
    Exportar, e ponte **"Enviar remix para um Set…"** no player de `.remix`.
  - **Não portados do AutoMix original**: o servidor FastAPI/Python, o motor `v1`, a CLI `TransitionPolicyNet` (PyTorch), o otimizador
    DDSP, o `StyleLearner` (Bradley-Terry) com os votos A/B, o `AppleMusicAnalyzer`, a estimativa de tom própria, o roteiro YAML e o
    seletor de motor do plano.

- **Planejador Meta (Meta Model API), com catálogo Muse Wonder/Ember e esforço configurável**
  (`PlanejadorMeta.swift`, `ModelosMeta.swift`, `TransporteMeta.swift`, `CofreDeChavesMeta.swift`, `Pipeline.swift`).
  - Novo modo `meta` em `TipoDePlanejador` (6 modos no total): Responses API stateless (`store: false`, replay com
    reasoning criptografado), `muse-wonder-1.0` no planejamento e `muse-ember-1.1` na revisão por padrão, reusando skills,
    ferramentas v2, RAG, orçamento e juiz. Chave no Keychain `RemixStudio.Meta` (ou `MODEL_API_KEY`/`META_API_KEY`),
    gerenciada na aba **Meta** dos Ajustes, com `REMIX_TESTE_META=1` para os testes integrados reais.

- **Letra da música: transcrição on-device, alinhamento por seção e ferramenta `ler_letra`**
  (`Letra/`, `CacheDaLetra.swift`, `Ferramentas/Letra.swift`, `Pipeline.etapaDaLetra`, `LetraView.swift`).
  - O `Pipeline` passou a transcrever o vocal com Whisper on-device (WhisperKit 0.13.1 pinado no `Package.swift`;
    modelo large-v3-turbo de ~1,6 GB baixado só com confirmação em Ajustes ▸ Modelos), escolher o idioma e alinhar à
    letra colada e às seções, com cache de transcrição/decisão de idioma. Sem modelo, sem vocal ou sem idioma, o job
    segue sem letra, com log. A ferramenta `ler_letra` expõe a Letra Alinhada (ou as linhas coladas sem tempos) às
    sessões v2, e a chave `letraParaOPlanejador` (Ajustes ▸ Qualidade, ligada por padrão) controla o envio.
    Avaliações opt-in: `REMIX_TESTE_FALA=1` e `REMIX_TESTE_LETRA=1` (+ `REMIX_LETRA_PASTA`, `REMIX_LETRA_IDIOMA`).

- **Efeitos de estúdio no motor: `F-REVERB-ESTUDIO` e `F-COMP-ESTUDIO`, e `F-SAT-NEURAL` v1/v2 dual-mode**
  (`efeitos/reverb_fdn.*`, `efeitos/compressor_estudio.*`, `efeitos/saturacao_bnns.*`, `render/flags/reverb_estudio.*`,
  `comp_estudio.*`, `sat_neural.*`; catálogo com 27 flags, ABI segue v7).
  - Reverb FDN substitui o Freeverb nos buses vocal/chops/sintes/fx/master (campo `reverb` da raiz, presets por bus);
    compressor Opto/VCA/FET substitui o comum em bateria/chops/vocal/master (inclusive a cola da master de estúdio).
    A saturação neural autodetecta o contrato v1 overlap-save ou o v2 stateful streaming (WaveNet, campo receptivo
    amplo), com `bypass_below_hz` LR4 opcional e DC blocker de 5 Hz nos modelos v2; o zip publicado continua o
    `sat-bnns-v1`, e `tools/treino-bnns/` passou a treinar/exportar o v2 por padrão (`--v1` mantém o legado).

- **README raiz sincronizado de novo.** O `README.md` dizia 25 flags e 5 planejadores; agora diz 27 flags e 6 modos
  (com `F-REVERB-ESTUDIO`, `F-COMP-ESTUDIO` e a `F-SAT-NEURAL` v1/v2 no catálogo), documenta o planejador Meta, a
  seção da letra (Whisper, letra colada, `ler_letra`, chave em Ajustes ▸ Qualidade), o campo `reverb` do Formato 2,
  as variáveis `REMIX_TESTE_META`, `REMIX_TESTE_FALA` e `REMIX_TESTE_LETRA` e a dependência `WhisperKit` no build.

### Removido

- **Quatro flags do motor, com o código**: F-GRADE-LOCAL e F-SMART-TEMPO (a F-GRADE-NEURAL já as descartava; eram só o
  plano B com confiança abaixo de 0,60), F-ESTICAR-OPCOES (experimento do motor R2, sem ganho; o esticamento usa sempre o
  R3) e F-GRAVE-SAT-MULTIBANDA (coberta pela F-SAT-NEURAL).
- **As últimas referências à implementação antiga em Python** (o código já tinha saído na Fase 7; ficam só os scripts vivos
  de `tools/`, o Python de terceiros citado como referência de algoritmo e as entradas antigas deste arquivo).
  - **Importação dos dados antigos**: `ImportacaoPython.swift`, a seção de Ajustes ▸ Armazenamento que a chamava,
    `EstudioStore.importarDadosDoPython` e a origem `python` das sessões A/B (`OrigemAB`). Projetos e sessões já
    gravados continuam abrindo: um render importado mantém o `perfil` `"python"` como texto, e o lado `python` de uma
    sessão A/B antiga passa a aparecer como "sem flags" no resumo.
  - **Fixtures capturadas na Fase 1** (`Tests/Referencias/{analise,chops,dsp,json,librosa_fase4,midi,musica,pcg64,
    planejamento,reamostragem,render,sintese,stft}`, `linha-de-base-python.json`), `Tests/RASTREIO-PYTEST.md` e os testes
    que as liam: de 1010 testes para 541 (núcleo 594 → 343, motor 416 → 198). O `manifesto.json` ficou com as 51
    referências vivas (`espacial-atmos`, `grade-neural`, `saturacao-neural`, `saturacao-neural-v2`, `separacao-coreml`,
    `pitch-vocal` e `roformer`) e o registro dos pesos ggml.
  - **Cobertura que saiu com essas fixtures** (o código C++ e Swift continua, sem o teste de paridade): primitivas de DSP
    (filtros, FFT/STFT, reamostragem, loudness, time-stretch, PCG64), síntese e instrumentos, análise e chops, MIDI,
    a paridade do render sem flags e o isolamento das flags (Propriedades 27 e 28), MADSP e Paleta 2 em parte, breque,
    espacial, grave, saturação, groove, master, reverb e Viterbi, e os loops dos planejadores (Gemini v2, Claude Code,
    Meta e lint).
  - **`.kiro/reports/`** (os relatórios de fase). O spec `.kiro/specs/app-nativo-macos/` fica: a Fase 1 e a Fase 7
    viraram resumos, o Requisito 34 (importação) saiu, e os Requisitos 46 e 50 foram reescritos e renumerados
    (o aviso de privacidade do áudio experimental passou de 50.5 para 50.3).

### Alterado

- **Nomes pelo comportamento, sem "Python"**: `reprPython` → `reprDoValor`, `formatarComoPython` → `formatarComCasas`,
  `formatarPercentualComoPython` → `formatarPercentual`, `strPython` → `textoDoValor`, `comoDoublePython` → `comoNumero`,
  `ehInteiroPython` → `ehInteiro`, `ehNumeroFinitoPython` → `ehNumeroFinito`, `arredondarPython` → `arredondarEmCasas`,
  `stemEstiloPython` → `nomeSemExtensao`, e no motor `analiseParaTextoPython`, `reprTextoPython`, `reprFloatPython` e
  `moduloPython` → `analiseParaTexto`, `reprTexto`, `reprFloat` e `moduloPositivo`. `ReprPython.swift` e
  `SemanticaPython.swift` viraram `ReprDosValores.swift` e `SemanticaDosValores.swift`. O comportamento não muda: os
  nomes dos caches e as mensagens de validação saem com os mesmos bytes.
- **`ModelosReaisTests`** (`REMIX_MODELOS_REAIS`) alinha a grade neural sobre a análise nativa da música, em vez da
  análise antiga gravada em `.stems/referencias/guess/analise/`.
- Os comentários, o `limiares.json`, o `ORIGEM.md` dos prompts, o `docs/` e o README descrevem o comportamento em vez de
  citar o `remixer/`, o `pytest` ou "o Python".

### Corrigido

- **RAG local: índice FTS5 coerente com a tabela e vetores que se repetem**
  (`BancoVetorialSQLite.swift`, `CodificadorVetorialLocal.swift`, `RAGLocalTests.swift`).
  - **O FTS5 passa a ser função da tabela `trechos`.** O `trechos_fts` é external content (`content='trechos'`) e declarava a
    coluna `tags`, mas `trechos` só tinha `tags_json`. A busca funcionava, porque o BM25 só lê o índice, mas `rebuild`,
    `integrity-check` e qualquer leitura de coluna pelo FTS falhavam (`no such column: T.tags`). Além disso, o índice era
    preenchido por inserções paralelas que podiam divergir do conteúdo. Agora `trechos` tem a coluna `tags` (o texto que o
    FTS indexa) e o índice é refeito com `rebuild` dentro da transação da reindexação.
  - **Schema 2 com migração.** Um `retriever.db` gravado pelo schema 1 (`user_version` 0) tem as tabelas apagadas e recriadas
    ao abrir, e o serviço reindexa. Só `CREATE IF NOT EXISTS` deixaria as tabelas antigas no lugar. O arquivo é um cache
    derivado do corpus, então não se perde nada.
  - **Codificador determinístico.** `CodificadorHibridoLocal` percorria os termos na ordem do `Dictionary` e mandava ao
    `NLEmbedding` os 32 primeiros dessa ordem. Essa ordem muda entre processos (semente de hash aleatória) e até entre
    dicionários do mesmo processo. Num documento de mais de 32 termos distintos (todos do corpus real), o mesmo texto dava
    vetores diferentes a cada vez, e o índice gravado num processo não batia com o recalculado em outro. Agora os termos vão
    na ordem da primeira aparição, para o hashing e para os 32 do reforço semântico. O nome passou a `hibrido-local-v2-*`,
    então os índices já gravados são recodificados.
  - **Testes novos.** Cobrem o `integrity-check` com rank 1 e o `rebuild` sem mudar a busca, a abertura de um arquivo do
    schema 1 e o determinismo do codificador, em processos filhos (exit tests, cada um com outra semente de hash) e no mesmo
    processo (em ordem, ao contrário e em paralelo). Os cinco falham sem a correção.

- **Ardilhas de borda do motor e das ferramentas de treino**
  (`render/flags/sat_neural.cpp`, `comum/pool.cpp`, `ponte/wav.cpp`, `ponte/audio.cpp`, `tools/treino-espacial/adm_ref.py`,
  `tools/treino-bnns/verificar_bnns.cpp`).
  - **Saturação neural com piso de silêncio.** `saturarBus` só guardava `soma <= 0`: uma cauda denormal de reverb/biquad
    (RMS abaixo de ~3.7e-40) fazia o ganho de entrada estourar para +inf em float e `0 * inf` virar NaN em cada amostra
    zerada, que o TCN propagava até o portão V-NAO-FINITO. Abaixo de RMS 1e-9 (-180 dBFS), ou com soma não finita, o bus fica
    como está. O teste usa zeros com uma amostra subnormal por canal, que dava NaN sem o piso.
  - **Pool solta o lote terminado e o contrato de chamada ficou escrito.** `lote_` guardava, depois de `executar` voltar, o
    ponteiro para a `tarefa` de quem chamou. Nenhum worker o seguia (um worker atrasado vê `proximo >= total` e sai), mas o
    lote agora é solto antes de voltar. Chamadas concorrentes e aninhadas a `executar` já eram corretas: cada chamada consome
    o próprio lote até o fim, e o ThreadSanitizer não acusa corrida nelas. Por isso não entrou trava entre chamadas, que faria
    a chamada aninhada esperar para sempre. O cabeçalho dizia que só uma chamada por vez era permitida e agora descreve isso. A
    primitiva de diagnóstico `pool_executar` ganhou `chamadas` e `aninhar`, e os testes fixam os dois casos.
  - **WAV: temporário sem vazamento nem colisão.** A falha ao escrever o cabeçalho deixava o arquivo temporário para trás
    (as falhas seguintes já o apagavam, uma a uma), e o nome do temporário era só o pid: duas threads gravando no mesmo destino
    escreviam no mesmo temporário. O nome agora leva pid + contador atômico, e uma guarda apaga o temporário em toda saída que
    não seja o rename bem-sucedido, inclusive uma exceção no meio da escrita. E `rm_audio_criar` passou a exigir taxa finita
    (`std::isfinite`), porque `!(taxa > 0)` aceitava +infinito.
  - **Ferramentas de treino sem carregar o WAV inteiro.** `adm_ref.ler_axml` lia o ADM de ~1 GB inteiro para achar o chunk
    `<axml>`; agora lê em fluxo e pula o `data` com `seek` (num BW64 de 1 GB, o pico de memória caiu de ~740 MiB para ~17 MiB,
    com o mesmo resultado no ADM que o app exporta). E `verificar_bnns` não conferia abertura nem o sinal do `tellg()`: numa
    entrada ausente, o -1 virava `SIZE_MAX` e o processo morria em `std::bad_alloc`. Agora ele sai com mensagem e código 1,
    também quando a leitura volta mais curta que o tamanho medido.

- **README raiz sincronizado com o código.** O `README.md` dizia ABI v6 e 22 flags; agora diz ABI v7 e 25 flags (com
  `F-VOZ-MICRO-QUANT`, `F-CHOPS-PITCH-NEURAL` e `F-BATERIA-PECAS` no catálogo), lista os pacotes das releases
  `modelos-v2` e `modelos-v3` ao lado dos da `modelos-v1`, ganhou a seção do master Dolby Atmos (ADM BWF:
  `atmos_adm.wav`, `atmos.json`, `atmos_features.bin`, campo `espacial`, `tools/treino-espacial/`) e os campos
  `master` e `bateria_pecas` do Formato 2. Saiu a limitação já vencida do seletor de modelos opcionais nos Ajustes,
  que a aba Modelos já entrega.


- **Processos do `claude` órfãos no cancelamento e o servidor MCP local sem desligamento**
  (`ExecutorDoClaudeCode.swift`, `ClaudeCode.swift`, `ServidorMCPLocal.swift`).
  - **`ProcessoReal.encerrar()` sem depender da referência.** A escalação para o SIGKILL capturava `[weak self]`: quem
    chamava podia soltar o processo antes dos 5 s de carência, e o filho que ignorou o SIGTERM nunca levava SIGKILL. Agora a
    tarefa captura o pid e um sinal de saída com trava (compartilhado com o `terminationHandler`), nunca `self`.
  - **`ComandoCurto.rodar()` com cancelamento de verdade.** `--version` e `auth status` esperavam o `for await` sem handler de
    cancelamento: cancelar a tarefa deixava o filho rodando até o tempo limite de 20 s, e nada passava do SIGTERM. Agora há
    `withTaskCancellationHandler` (SIGTERM na hora, SIGKILL depois de 1 s de carência, `CancellationError` ao sair) e o relógio
    do tempo limite faz a mesma escalada; ele é cancelado em toda saída.
  - **`ServidorMCPLocal` se desliga sozinho.** Faltava `deinit` chamando `parar()`, o `iniciar()` cancelado deixava o ouvinte
    escutando e uma conexão aceita sem enviar nada ficava aberta para sempre. Agora o `deinit` para o servidor, o `iniciar()`
    cancelado cancela o ouvinte e sai com `CancellationError`, e cada conexão tem tempo limite de leitura
    (`tempoLimiteDeLeitura`, padrão 5 s), rearmado a cada pedaço recebido e desarmado quando o pedido completa.
  - Teste: `ExecutorDoClaudeCodeTests` (encerrar sem referência, comando curto rápido, no limite e cancelado) e
    `ServidorMCPLocalTests` (`deinit` fecha a porta, `iniciar` cancelado, timeout de leitura).

- **Sessões de rede que ficavam vivas, trabalho bloqueante no pool cooperativo e a mensagem do arquivo local recusado**
  (`GerenciadorDePesos.swift`, `TransporteInteractions.swift`, `SessaoEfemera.swift`, `Pipeline.swift`, `EstudioStore.swift`).
  - **Uma `URLSession` por gerenciador e por transporte.** O `GerenciadorDePesos` e o `TransporteInteractions` criavam uma sessão
    efêmera nova sempre que eram construídos sem `sessao`, e nenhuma era invalidada. Ajustes ▸ Modelos e o `Pipeline` criam um
    gerenciador a cada conferência de modelo, e os planejadores e Ajustes criam um transporte por job ou por ação, então essas sessões
    se acumulavam até o fim do processo. Agora cada tipo tem uma `sessaoPadrao`, criada uma vez e nunca invalidada. As duas são efêmeras
    e não guardam cache, cookies nem credenciais, para que nenhuma requisição herde o estado de outra, como acontecia com uma sessão nova
    por chamada. Sem cache, "Testar chave" nunca recebe a resposta do `GET /v1beta/models` de uma chave anterior. Quem passa `sessao`
    (os testes) continua usando a própria.
  - **Um transporte só no `EstudioStore`.** "Testar chave" e a exclusão das interações guardadas usam o mesmo `TransporteInteractions`,
    em vez de um por chamada (e um por interação, no laço da exclusão). O `Pipeline` também deixou de criar um gerenciador só para ler a
    pasta padrão.
  - **A conferência dos pesos fora do pool cooperativo.** O `GerenciadorDePesos` passa a rodar na própria `DispatchSerialQueue`. A
    conferência lê o arquivo inteiro para o SHA-256 (até 185 MB), e a cópia do arquivo local e a extração pelo `ditto` também são
    síncronas: no pool cooperativo, cada uma prendia uma das poucas threads dele. Os métodos continuam síncronos, então nenhuma chamada
    entra no meio de outra. A espera pelo `ditto` usa o `terminationHandler` em vez do `waitUntilExit()`.
  - **A mensagem do arquivo local recusado.** `ErroDosPesos.arquivoLocalRecusado` agora leva o arquivo esperado. Para o htdemucs, o texto
    continua o mesmo, com o VENDOR.md. Para os outros, ele cita o arquivo: "O arquivo escolhido não é o <arquivo>: o tamanho ou o SHA-256 não
    confere." Antes, qualquer gerenciador mostrava o texto do htdemucs, e o `EstudioStore` trocava a mensagem por conta própria nos
    modelos opcionais.
  - Teste: `GerenciadorDePesosTests` (sessão compartilhada, fila própria, mensagem por modelo), `GerenciadorDeModelosCompiladosTests`
    (zip que o `ditto` não abre) e `TransporteGeminiTests` (sessão compartilhada).

- **Pipeline: quatro incoerências entre o planejamento do v2, a verificação, os re-renders e o Atmos** (`Pipeline.swift`).
  - **A grade neural no planejamento do v2.** Com a `F-GRADE-NEURAL`, o `gemini-v2` e o `claude-code` montavam as ferramentas do agente
    (`previa_secoes`, `verificar_plano`) com detalhes sem `grade_neural`, e o motor desligava a flag nas prévias. Só o render final a
    ligava, então o agente aprovava uma grade de tempos diferente da exportada. Agora a grade entra nos detalhes do v2 no preparo, como o
    pitch vocal da `F-CHOPS-PITCH-NEURAL`, e o render final usa esses mesmos detalhes sem calcular a grade de novo. A etapa de calcular a
    grade e a do contorno F0 vocal aparecem na faixa de progresso do planejamento, e não mais na do render.
  - **O verificador com os detalhes do render.** O verificador recebia só os detalhes do v2. No Gemini clássico, nas Regras e no plano
    editado, com "Verificar" e flags, os detalhes já calculados para o render ficavam de fora, e o portão `V-ATRASO-DA-GRADE` não rodava.
    Agora ele lê os mesmos detalhes do render e do MIDI.
  - **A harmonia nos re-renders do v2.** O stem da harmonia só era carregado com a revisão do Gemini clássico. Uma revisão do v2 que
    ligasse `harmonia_original` num plano que não a usava caía no erro do motor ("usa a harmonia original sem o stem") e era descartada.
    Agora, com o v2, a harmonia fica carregada. Os reparos do verificador não precisam dela, porque só desligam `harmonia_original`.
  - **O diretor espacial que não carrega.** Um erro ao carregar o modelo do diretor espacial derrubava o job depois de gravar o
    `remix.wav`. Agora o master Atmos cai no palco determinístico, com "Diretor espacial neural indisponível (…)" no log, como os outros
    modelos opcionais. O cancelamento continua cancelando o job.
  - Teste: `CoerenciaDoPipelineTests`.

- **Motor (render): as flags da voz com as flags de esticar.** Com a `F-ESTICAR-OPCOES` ou a `F-ESTICAR-CONTINUO` ligada, a
  `F-VOZ-POR-SECAO` e a `F-SWING-VOCAL` sumiam da voz que vai à saída. Isso valia para o bus `vocal`, o master e os sub-buses espaciais
  `vocal_seco` e `vocal_ambiencia` do Atmos, embora o `render.json` listasse as duas em `flags_efetivas`. A voz da segunda passada do
  esticamento recebia só o ganho único.
  - Agora ela recebe os ganhos por seção e o swing.
  - Os ganhos por seção saem da passada sem a flag, como o ganho único, e valem a partir dos começos dos trechos da própria voz esticada.
  - Os renders sem as flags de esticar, e os com elas mas sem as flags da voz, ficam bit a bit iguais aos de antes.
  - Teste: `FlagsDaVozComEsticarTests`.
