# Revisão do projeto remix-llm (RemixStudio): bugs e falhas de arquitetura

Commit revisado: `b9f33ec` (branch `main`, árvore limpa). Os caminhos abaixo são relativos a `macos/RemixStudio/`, salvo quando começam com a raiz do repositório.

## Resumo

O motor C++20 (`RemixMotor`) está bem protegido: toda função da ABI passa por `proteger`, os temporários de WAV têm nome único e são renomeados, o render reconfere as invariantes do plano e toda flag que lê os detalhes da análise tem pré-requisito antes de desreferenciar o ponteiro. Não achei defeito de memória na ponte C. Os problemas reais estão na camada Swift de orquestração (`Pipeline`, `EstudioStore`, `FilaDeJobs`), nos caches em disco e na integração do Whisper.

Os achados mais importantes, em ordem de impacto:

1. **Escolha automática do idioma da letra quebrada com o Whisper** (o transcritor padrão). O modo automático nunca usa a detecção de idioma do Whisper e só testa pt-BR, pt-PT e en-US. Uma música em espanhol, francês ou japonês é transcrita com o idioma forçado para português ou inglês, e a decisão errada fica em cache. (Alta)
2. **"Renderizar" num projeto sem plano roda o planejador Claude Code sem o aviso de consentimento e sem a conferência da assinatura.** A análise, o pedido e a letra vão à Anthropic sem o diálogo que o app exige nos outros caminhos. (Alta)
3. **O preparo de sessão A/B ignora o separador do projeto** (monta `OpcoesDoJob()` com os padrões). Os dois lados podem vir de separações e análises diferentes, o que contamina a comparação; ou o job cai na pergunta de download dos pesos do htdemucs. (Média-alta)
4. **O cache de detalhes da análise nunca é invalidado** (`detalhes-v1` desde 29/11). Entradas antigas sem `smart_tempo` ou `harmonia_viterbi` desligam `F-SMART-TEMPO` e `F-HARMONIA-VITERBI` em músicas já analisadas e fazem o A/B dessas flags falhar. (Média)
5. **"Limpar caches" apaga o modelo Whisper (~1,6 GB) e o banco do RAG**, embora o diálogo prometa só stems e análises, e o total exibido não inclua essas pastas. (Média)
6. **A suíte de testes está vermelha no `main`** (1 falha: 12 fixtures versionadas fora do manifesto desde três commits de features) e **o repositório não tem CI**. (Média)

Também há: ações da interface que mexem em arquivos do projeto, caches e modelos durante um job, sem exclusão mútua; duplo envio de job; stems e renders duplicados em memória; uma lista de projetos que some inteira por causa de um arquivo ruim; pastas de render órfãs; código copiado entre provedores; e documentação desatualizada.

## Como verifiquei

- Toolchain: Swift 6.4.2, macOS 27.2, arm64.
- Exportei o `HEAD` com `git archive` para `/tmp/remix-review` e rodei tudo lá; o workspace não foi alterado (exceto este relatório).
- `swift build --build-tests --disable-sandbox`: compilou em 68,9 s, com 6 avisos (2 do Eigen; `Sources/RemixCore/Audio/Decodificador.swift:37` var que devia ser let; `Sources/RemixCore/Letra/EscolhaDoIdioma.swift:102` resultado de `try?` ignorado; 2 em testes).
- `swift test --skip-build --disable-sandbox`: RemixMotorTests com 198 testes e **1 falha**; RemixCoreTests com 343 testes, todos passaram (229,6 s). Saída final `TEST_EXIT=1`.
- As suítes atrás de variáveis de ambiente (`REMIX_TESTES_LENTOS`, `REMIX_MODELOS_REAIS`, APIs reais etc.) não rodaram.
- Li: a ABI C e a ponte C++ (`ponte/*`, `comum/pool*`, `render/flags/*`, `ponte/wav.cpp`), `MotorNativo*`, `Pipeline`, `FilaDeJobs`, `EstudioStore` e as views que disparam ações, o repositório e os caches, `GerenciadorDePesos` e `ModelosOpcionais`, os transportes Gemini e Meta, os cofres de chaves, `ServidorMCPLocal`, o executor e o planejador do Claude Code, o Whisper e a escolha de idioma, os separadores CoreML, o exportador Atmos, o RAG em SQLite, o A/B e os scripts Python de `tools/`.

## Tabela dos achados

| # | Severidade | Achado | Onde (principal) |
|---|---|---|---|
| 1 | Alta | Idioma automático da letra nunca detectado pelo Whisper; candidatos fixos pt/pt/en | `Letra/TranscritorWhisper.swift:17,37`, `Letra/EscolhaDoIdioma.swift:83-102` |
| 2 | Alta | "Renderizar" sem plano planeja com Claude Code sem consentimento nem conferência da assinatura | `State/Pipeline.swift:248,304-314`, `State/AjustesDaQualidade.swift:104-106` |
| 3 | Média-alta | Preparo A/B usa `OpcoesDoJob()` e ignora o separador do projeto | `State/Pipeline.swift:662-685` |
| 4 | Média | Cache de detalhes `detalhes-v1` nunca invalidado; flags novas somem | `Persistencia/CacheDeDetalhes.swift:11` |
| 5 | Média | "Limpar caches" apaga o Whisper e o RAG; o total exibido não os inclui | `Persistencia/Caches.swift:238-262` |
| 6 | Média | Teste de fixtures falha no `main`; sem CI | `Tests/Referencias/manifesto.json`, `Tests/RemixMotorTests/ReferenciasTests.swift:39` |
| 7 | Média | Ações de arquivo na UI liberadas durante um job | `Views/Shell/Comandos.swift:51-53`, `Views/Fonte/FonteView.swift`, `State/EstudioStore.swift:187,197,725` |
| 8 | Média-baixa | Duplo envio de job e `jobAtual` único (cancelar atinge o job errado) | `State/EstudioStore.swift:332-401` |
| 9 | Média | Memória: stems duplicados no v2, cópia dos buses, renders retidos no laço de reparo, Whisper e jobs nunca liberados | vários (ver detalhe) |
| 10 | Média-baixa | Um `projeto.json` ilegível esconde todos os projetos | `Persistencia/RepositorioDeProjetos.swift:129-145` |
| 11 | Baixa | Pastas `renders/<job>` órfãs quando o job falha depois do `remix.wav` | `State/Pipeline.swift:546` |
| 12 | Baixa | Revisão clássica: estado trocado antes de salvar a versão | `State/Pipeline.swift:430-449` |
| 13 | Baixa | SHA-256 dos modelos repetido a cada consulta; pasta extraída nunca conferida | `Audio/ModelosOpcionais.swift:34-36`, `Audio/GerenciadorDePesos.swift:116-128` |
| 14 | Baixa | Temporários com nome fixo nos caches Swift | `Persistencia/CacheDe*.swift` |
| 15 | Baixa | POST repetido em 500/504; atraso do servidor sem teto | `API/TransporteInteractions.swift:52,231` |
| 16 | Baixa | `MODEL_API_KEY` genérica tem precedência sobre `META_API_KEY` | `Platform/CofreDeChavesMeta.swift:83` |
| 17 | Baixa | Leitor JSON recursivo sem limite de profundidade | `Utils/LeitorJSON.swift:55,183,199` |
| 18 | Baixa | Forma de onda de outro projeto depois de trocar de projeto durante um job | `State/EstudioStore.swift:474-501` |
| 19 | Baixa | Barra de progresso do A/B fica em 100% desde o primeiro render | `State/Pipeline.swift:606`, `State/FilaDeJobs.swift:259` |
| 20 | Baixa | Filtro de stems prontos sensível a maiúsculas | `State/EstudioStore.swift:218` |

Os caminhos `Letra/`, `State/`, `Persistencia/`, `Audio/`, `API/`, `Platform/`, `Utils/` e `Qualidade/` ficam em `Sources/RemixCore/`; `Views/` e `State/EstudioStore.swift` ficam em `Sources/RemixStudio/`.

## Achados detalhados

### 1. A escolha automática do idioma não funciona com o Whisper (Alta)

**Onde.** `Sources/RemixCore/Letra/TranscritorWhisper.swift:17` (`idiomasComuns`), `:37-40` (`idiomas()`), `:83-86` (`iso639`), `:98` (`detectLanguage: idiomaISO == nil`); `Sources/RemixCore/Letra/EscolhaDoIdioma.swift:72-76, 83, 88, 92, 102`. O `Pipeline` usa `TranscritorWhisper` por padrão (`fabricaDoTranscritor`).

**Mecanismo.** `EscolhaDoIdioma.decidir` foi escrito para o `SpeechTranscriber` da Apple, que tem um modelo por locale. O `TranscritorWhisper` declara os 10 `idiomasComuns` como "instalados" assim que o modelo existe. Com mais de um instalado, `decidir` transcreve um trecho de 30 s nos três primeiros da lista, `["pt-BR", "pt-PT", "en-US"]`, e escolhe a maior soma de confianças. `iso639` reduz pt-BR e pt-PT a `"pt"`, então duas das três transcrições são idênticas. O idioma que chega ao `transcrever` é sempre um BCP-47 não vazio, e por isso a detecção do Whisper (`detectLanguage` com `language: nil`) nunca roda no app.

**Impacto.**
- Em modo automático, música em espanhol, francês, alemão, italiano, japonês, coreano ou chinês nunca pode ter o idioma certo: a transcrição sai com o idioma forçado em português ou inglês, o que tende a produzir tradução ou texto errado, e isso alimenta o alinhamento e o planejador.
- A decisão é gravada (`gravarDecisaoDeIdioma`, linha 102) e reaproveitada para a mesma voz, então o erro persiste.
- Com letra colada, `linguaDominante` devolve códigos como `zh-Hans`, que não casam com `zh-CN` (linha 72-76); e qualquer língua fora das 10 (russo, holandês, turco…) segue sem transcrição, embora o Whisper as suporte.
- O README promete "detecção automática de idioma".
- Nenhum teste cobre a combinação: `EscolhaDoIdiomaTests` usa só `TranscritorFalso`.

**Correção.** Para transcritores multilíngues, pular o trecho de teste e transcrever com idioma automático, gravando o idioma que o Whisper detectar; se o trecho de teste continuar, deduplicar candidatos por código ISO-639. Mapear `zh-Hans`/`zh-Hant` para `zh`. Subir a versão do cache de decisão de idioma para descartar as decisões já gravadas. Acrescentar um teste com um transcritor que devolva a lista do Whisper.

### 2. "Renderizar" sem plano pula o consentimento e a conferência do Claude Code (Alta)

**Onde.** `Sources/RemixCore/State/Pipeline.swift:248-249` (a conferência do login só para `.completo` e `.planejar`); `:304-314` (um `.renderizar` sem `planoManual` e sem `versaoDoPlano`/`versaoAtual` cai no `else` que planeja); `Sources/RemixCore/State/AjustesDaQualidade.swift:104-106` (`precisaDoAvisoDoClaude` só para `.completo` e `.planejar`); `Projeto.versaoAtual` nasce `nil` (`Models/Projeto.swift:328,342`); o botão Renderizar só exige projeto e job parado (`Views/Shell/Comandos.swift`).

**Mecanismo.** Projeto novo com música, planejador "Claude Code", usuário aperta Renderizar (⇧⌘R). O app não mostra o aviso da primeira sessão, não roda `LocalizadorDoClaudeCode.conferir` e abre uma sessão do `claude`. A fábrica do planejador não passa `conferirAntes` ("a conferência do login já rodou no começo do job"), então a única proteção de cobrança que sobra é o supervisor encerrar a sessão se `apiKeySource != "none"` no `system/init`.

**Impacto.** Dados do usuário vão a um terceiro sem o consentimento que o app pede nos outros caminhos. Com Gemini ou Meta, o mesmo botão gasta chamadas de API sem que o usuário tenha pedido um plano.

**Correção.** A opção mais simples, que não muda o caminho com plano: `.renderizar` sem plano falha com uma mensagem ("Gere ou importe um plano antes de renderizar"). A alternativa é decidir o aviso e a conferência por "este job vai planejar", e não pela ação.

### 3. O preparo do A/B ignora o separador do projeto (Média-alta)

**Onde.** `Sources/RemixCore/State/Pipeline.swift:662-685` (`renderDaVersao`), em especial `var opcoes = OpcoesDoJob()` na linha 676; `OpcoesDoJob.separador` vale `.demucsNativo` por padrão (`State/FilaDeJobs.swift`); `GerenciadorDeCaches.buscarStems` só procura na pasta do separador pedido (`Persistencia/Caches.swift`).

**Mecanismo.** O lado sem flags reaproveita um render antigo do projeto, feito com o separador do projeto (por exemplo, CoreML). O lado com flags roda `executar(.renderizar)` com as opções padrão, ou seja, separação nativa. Num projeto separado por CoreML e sem stems prontos:
- se houver cache `htdemucs-cpp` da música, o lado novo usa outros stems e outra análise (o cache de análise é chaveado pelos stems);
- se não houver e os pesos estiverem verificados, o job separa de novo, em silêncio, por minutos;
- se os pesos não estiverem verificados, o job A/B falha com `downloadDosPesosNaoConfirmado`.

**Impacto.** A sessão A/B mede separação e análise diferentes junto com a flag, e o resultado estatístico fica contaminado.

**Correção.** Montar as opções com `OpcoesDoJob(projeto.opcoes)` (já existe em `State/Estudio.swift:68`) e sobrescrever só o que o A/B controla (flags, versão, `secoes = ""`, verificação, exportações). Guardar o separador usado em `RenderDoProjeto` e exigir o mesmo separador para reaproveitar o render do lado base.

### 4. Cache de detalhes sem invalidação (Média)

**Onde.** `Sources/RemixCore/Persistencia/CacheDeDetalhes.swift:11` (`versao = "detalhes-v1"`, criado em `cad4149`, 29/11/2026). Campos acrescentados depois em `Sources/RemixMotor/analise/detalhes.cpp`: `harmonia_viterbi` (`886e6e1`), `smart_tempo` e `key_accumulator` (`52fb654`, 10/12/2026). O próprio código admite o caso: `Motor/MotorNativo+Detalhes.swift:36` ("Nula nos detalhes de antes da 47.3 (o cache não guarda o campo)"). O motor desliga as flags em `render/flags/smart_tempo.cpp:23-31` e `render/flags/harmonia_viterbi.cpp:22-28`.

**Mecanismo.** A assinatura do cache não muda quando o `detalhes.json` ganha campos, e `DetalhesDaAnalise(texto:)` aceita o JSON antigo.

**Impacto.** Para toda música detalhada antes desses commits, `F-SMART-TEMPO` e `F-HARMONIA-VITERBI` saem do render com "os detalhes não têm smart_tempo" ou "…a harmonia de Viterbi", até o usuário limpar os caches. `renderDaVersao` recusa a sessão A/B dessas flags com `flagsIgnoradas`. A mensagem não aponta a causa.

**Correção.** Subir para `detalhes-v2` e adotar a regra "campo novo em `detalhes.cpp` sobe a versão"; melhor ainda, o motor emitir a versão do formato no próprio `detalhes.json` e o cache usá-la na assinatura. Um teste que compare as chaves de `rm_detalhar_analise` com uma lista versionada pega a próxima regressão.

### 5. "Limpar caches" apaga mais do que diz (Média)

**Onde.** `Sources/RemixCore/Persistencia/Caches.swift:255-262` (`limparTudo` apaga tudo dentro da raiz), `:117` (`pastaDoWhisper` fica dentro da raiz), `:122` (banco RAG), `:238-252` (`tamanhoPorCategoria` soma só stems, analises e detalhes); `Sources/RemixStudio/Views/Ajustes/AjustesView.swift:357-375` (o diálogo diz "Limpar os caches de stems e análises?").

**Impacto.** O usuário perde o modelo Whisper de ~1,6 GB, baixado com confirmação, e o banco RAG; depois a letra degrada em silêncio ("transcritor indisponível") até baixar de novo. O total exibido subestima o que será apagado. À parte, guardar esse modelo em `~/Library/Caches` deixa o macOS expurgá-lo sob pressão de disco.

**Correção.** Limpar só as categorias exibidas (`limparStems` e `limparAnalises` já existem), ou listar Whisper e RAG como categorias com tamanho e escolha própria. Mover o Whisper para `Application Support/RemixStudio/Modelos/`, como os outros modelos.

### 6. Suíte vermelha no `main` e ausência de CI (Média)

**Onde.** `Tests/RemixMotorTests/ReferenciasTests.swift:39-53` ("o manifesto e o disco concordam") e `Tests/Referencias/manifesto.json`. Doze arquivos versionados não têm entrada no manifesto:
- `pitch-vocal/pitch-sintetico.mlmodelc/*` (4 arquivos, commit `b9d4092`);
- `roformer/roformer-fp16.mlmodelc/*` (4 arquivos, commit `4d97010`);
- `saturacao-neural-v2/stateful-v2.mlmodelc/*` (4 arquivos, commit `71e172d`).

O repositório não tem `.github/workflows` nem outro CI.

**Impacto.** `swift test` falha no `main` desde esses commits e ninguém percebeu. O teste existe para garantir a integridade (SHA-256) das fixtures, e essas 12 estão fora da garantia.

**Correção.** Registrar as 12 entradas no manifesto e criar um workflow macOS com `swift build` e `swift test` (as suítes lentas continuam atrás das variáveis).

### 7. A interface muda arquivos durante um job (Média)

**Onde.** "Abrir música…" (⌘O) só exige um projeto (`Views/Shell/Comandos.swift:51-53`); em `Views/Fonte/FonteView.swift`, "Abrir música…" (21), stems prontos "Escolher…/Limpar" (26-27) e samples (35-36) não olham `ocupado`; "Novo projeto", "Música de teste" e "Apagar projeto" (`Views/Shell/JanelaPrincipalView.swift:24-25, 86-90, 101`); "Limpar caches" (`AjustesView.swift:372`); apagar pesos (`Ajustes/Separacao.swift:56`) e modelos (`Ajustes/Modelos.swift:117`, que só olha o estado local da tela). `EstudioStore.apagar` (187), `abrirMusica` (197) e `limparCaches` (725) não conferem o job em curso.

**Cenários.**
- Abrir outra música durante um job: `importarMusica` troca `projeto.musica`; no fim, o job faz `renders.append`, e o projeto passa a listar o render da música antiga como se fosse da nova.
- Apagar o projeto durante um job: o job continua; `gravarAtomicamente` e `criarPasta` recriam `planos/` ou `renders/` sem `projeto.json` (pasta órfã, invisível para `listar`), e o `atualizar` final falha.
- Limpar caches, limpar stems prontos ou apagar um modelo durante um job: o pipeline relê `vocals.wav`, `drums.wav` etc. na hora do render, minutos depois da separação, e falha; o CoreML pode perder o `.mlmodelc` em uso.

**Correção.** Desabilitar essas ações com `ocupado`, como já é feito na barra de ferramentas, ou fazê-las passar pela `FilaDeJobs`. Para apagar um projeto, cancelar e aguardar o job dele antes.

### 8. Duplo envio de job e um só `jobAtual` (Média-baixa)

**Onde.** `Sources/RemixStudio/State/EstudioStore.swift:332-401`; `ocupado` na linha 101.

**Mecanismo.** `executar` cria uma `Task` (que chama `precisaDosPesos`, e esta pode calcular o SHA-256 dos 84 MB dos pesos); `enfileirar` cria outra `Task`, que faz `await salvarOpcoes()` e só então `fila.enfileirar` e `jobAtual = id`. Até lá `ocupado` é falso e os botões seguem habilitados: ⌘R duas vezes enfileira dois jobs completos, com custo de LLM em dobro. Como `jobAtual` guarda só o último, "Cancelar" atinge o job da fila e não o que roda; depois que o segundo é cancelado, `ocupado` fica falso com o primeiro ainda rodando. O botão "Música de teste", sem `.disabled`, provoca o mesmo.

**Correção.** Marcar um "pedido em curso" de forma síncrona antes do primeiro `await`; derivar `ocupado` da fila (`fila.atual != nil` ou algum job `naFila`); cancelar pelo `fila.atual`.

### 9. Memória (Média)

- **Stems em dobro com os planejadores v2.** `prepararV2` (`State/Pipeline.swift:882`) decodifica e reamostra vocal, bateria, harmonia, samples e peças para as ferramentas; `executar` (`:393`) faz tudo de novo para o render. As duas cópias ficam vivas até o fim do job, porque `JobDoV2.planejador` guarda `FerramentasV2`, que guarda `MotorDasFerramentasNativo.stems` (`Qualidade/Ferramentas/FerramentasDoMotor.swift:96`). Numa música de 5 min, cada stem estéreo em float32 a 44,1 kHz ocupa cerca de 106 MB.
- **Cópia das saídas do render.** `lerRender` copia o master e cada bus do `RMRender` para novos `AudioNativo` antes de destruí-lo (`Motor/MotorNativo+Render.swift:191, 248`): o pico é o dobro das saídas. Com Atmos (até 16 buses), são cerca de 1,7 GB copiados numa música de 5 min.
- **Renders retidos no laço de reparo.** `LacoDeVerificacao.Rodada` guarda o render inteiro de cada rodada aceita (`Qualidade/Verificador/Reparos.swift:173-186, 207`), mas o `Pipeline` só usa `plano` e `reparos`; e `laco` continua vivo enquanto a revisão do v2 faz mais um render (`Pipeline.swift:469-523`). Ficam até três ou quatro renders completos na memória.
- **Whisper permanente.** `PoolDoWhisperKit` guarda o WhisperKit large-v3-turbo até o fim do processo (`Letra/TranscritorWhisper.swift:94`).
- **Jobs nunca liberados.** `FilaDeJobs.jobs` só cresce (`State/FilaDeJobs.swift:199, 214`), com o `ResultadoDoJob` inteiro (análise, plano, `sessaoV2.jsonl`, métricas, letra). A interface nem usa a lista.
- **Tetos que não contam o resto.** O teto do render (80% da RAM física, `Sources/RemixMotor/render/renderizador.cpp:265-271`) e o do CoreML (`parteDaMemoriaFisica = 0.8`) não descontam o que o processo já ocupa.

**Correção.** Reaproveitar o `StemsDoRender` do v2 no render; uma função de ABI que transfira a posse do bus em vez de copiar; não guardar o render em `Rodada` (ou soltar `laco` antes da revisão); liberar o Whisper ao fim do job; manter só os N últimos jobs terminados.

### 10. A lista de projetos depende de todos os arquivos estarem bons (Média-baixa)

**Onde.** `Sources/RemixCore/Persistencia/RepositorioDeProjetos.swift:129-145` (`projetos.append(try carregar(id))`); `Models/Projeto.swift:374-378` (um `versao_formato` diferente lança).

**Impacto.** Um `projeto.json` corrompido ou de outro formato faz `listar()` lançar, e a barra lateral não mostra nenhum projeto (`EstudioStore.recarregar` só exibe a mensagem). Não há caminho de migração para quando `versaoFormatoAtual` subir.

**Correção.** Pular e relatar os projetos ilegíveis; preparar a migração antes de mudar o formato.

### 11. Pastas de render órfãs (Baixa)

`State/Pipeline.swift:546` cria `renders/<job>` e grava o `remix.wav` antes do MIDI, do Atmos e dos JSONs. Um erro ou cancelamento depois disso deixa a pasta (dezenas de MB, ou GB com Atmos) sem registro no `projeto.json`. Gravar numa pasta temporária e renomear no fim resolve.

### 12. Revisão clássica: estado trocado antes de salvar (Baixa)

`State/Pipeline.swift:430-449`: `plano`, `render` e `relatorio` já são os da revisão quando `salvarVersaoDoPlano` roda. Se a gravação falhar, o `catch` registra "mantido render inicial", mas o render gravado é o revisado e `numeroDaVersao` aponta a versão anterior. Salvar antes de trocar o estado resolve.

### 13. Conferência dos modelos opcionais (Baixa)

`ModelosOpcionais.*Instalado` (`Audio/ModelosOpcionais.swift:34-36` e os equivalentes) chamam `situacao()` e depois `garantir()`, que chama `situacao()` de novo (`Audio/GerenciadorDePesos.swift:116-128`). O zip inteiro passa pelo SHA-256 duas vezes por consulta (o DrumSep tem 185 MB), em cada job e em cada atualização da Fonte. A pasta `.mlmodelc` extraída, que é o que o CoreML carrega, nunca é conferida. Cada consulta cria um `GerenciadorDePesos` novo, então o actor não serializa download, extração e remoção do mesmo modelo entre a interface e o pipeline. Memorizar o resultado por caminho, tamanho e data de modificação e compartilhar um gerenciador por modelo resolve as três coisas.

### 14. Temporários de nome fixo nos caches Swift (Baixa)

`Persistencia/CacheDeAnalise.swift:64`, `CacheDeDetalhes.swift:43`, `CacheDaLetra.swift:83`, `CacheDaGradeNeural.swift:40` e `CacheDePitchVocal.swift:40` gravam em `.<nome>.tmp`. É a mesma colisão que `Sources/RemixMotor/ponte/wav.cpp` corrigiu com pid e sequência. Hoje roda um job por vez, mas `ControladorAB.preparar` já trabalha fora da fila. Um sufixo UUID resolve.

### 15. Política de novas tentativas (Baixa)

`API/TransporteInteractions.swift:52, 231-232` (e a cópia em `API/TransporteMeta.swift:253`): o POST de geração é repetido em 500, 503 e 504, o que pode cobrar duas vezes e, com `store=true`, criar interações duplicadas. O `retryDelay`/`Retry-After` do servidor não tem teto. Pôr um teto (por exemplo, 60 s) e não repetir POST em 500/504 resolve.

### 16. Precedência da chave da Meta (Baixa)

`Platform/CofreDeChavesMeta.swift:83` e `chaveMetaDoAmbiente`: `MODEL_API_KEY`, nome genérico, vence `META_API_KEY` no ambiente e no `.env`. Uma chave genérica de outro provedor seguiria como Bearer para `api.meta.ai`. Preferir `META_API_KEY`.

### 17. Leitor JSON sem limite de profundidade (Baixa)

`Utils/LeitorJSON.swift:55, 183, 199`: descida recursiva sem limite. Uma entrada muito aninhada (o corpo MCP aceita até 16 MB; argumentos de ferramenta vêm do LLM) estoura a pilha e derruba o app. Um limite (por exemplo, 512 níveis) com erro resolve.

### 18. Forma de onda de outro projeto (Baixa)

`State/EstudioStore.swift:474-501`: `carregarRender` espera `motor.decodificar`, que fica na fila serial do motor atrás de um job de minutos, e depois grava `formaDeOnda` e `duracaoDoRemix` sem conferir se o projeto aberto ainda é o mesmo. Trocar para um projeto sem render durante a espera deixa a forma de onda do anterior.

### 19. Progresso do A/B (Baixa)

`prepararAB` chama `executar(.renderizar)` aninhado, que emite `etapa("Remix pronto!", fracao: 1.0)` (`State/Pipeline.swift:606`). `FilaDeJobs.aplicar` usa `max` (`State/FilaDeJobs.swift:259`), então a barra fica em 100% desde o primeiro render da sessão.

### 20. Filtro de stems prontos (Baixa)

`State/EstudioStore.swift:218`: na seleção de vários arquivos, `Vocals.wav` é descartado pelo `contains` sensível a maiúsculas, embora a cópia logo abaixo já converta o nome para minúsculas.

## Falhas de arquitetura (transversais)

1. **Um executor serial para todo o motor.** `MotorNativo` (`Motor/MotorNativo.swift:26-28`) roda tudo numa `DispatchSerialQueue`, inclusive `decodificar` (`Audio/Decodificador.swift:12`). Operações baratas (forma de onda, recortes do A/B) esperam separações e renders inteiros. Decodificação e conversão poderiam sair do actor, porque operam sobre handles próprios, ou ir para um segundo executor de operações curtas.
2. **Exclusão mútua só para jobs do motor.** A `FilaDeJobs` serializa o pipeline, mas a interface muda arquivos do projeto, caches e modelos por fora (achado 7), e `ControladorAB.preparar` (`Qualidade/AB/ControladorAB.swift:62-84`) roda trabalho do motor fora da fila. Falta um dono único para os recursos de cada projeto.
3. **Pipeline monolítico.** `Pipeline.executar` tem cerca de 360 linhas com separação, análise, cinco planejadores, validação, crítica, verificação com reparo, revisão do v2, Atmos e gravação, e dois laços de revisão com padrões diferentes. Os achados 2, 11 e 12 nascem dessa forma. Etapas com entrada e saída explícitas (stems, análise, planejamento, render, verificação, gravação) facilitariam os testes e a leitura.
4. **`EstudioStore` acumula responsabilidades** (810 linhas): estado de tela, I/O de arquivos no MainActor (cópia de stems, exclusões, tamanho dos caches, leitura do `letra.txt` a cada avaliação de `letraColadaAtual`), Keychain, modelos e exportação.
5. **Implementações paralelas copiadas.** `TransporteInteractions` e `TransporteMeta` têm 300 linhas não vazias idênticas; `CofreDeChaves` e `CofreDeChavesMeta`, 173; `PlanejadorGeminiV2` e `PlanejadorMeta`, 119. Toda correção precisa ser feita duas vezes; o achado 15 já está nas duas cópias.
6. **Caches sem disciplina de versão.** Assinaturas por nome, tamanho e 64 KiB do começo e do fim (a chave da música usa 32 bits de hash), versões manuais que não acompanham o formato (achado 4) e temporários fixos (achado 14). Uma versão de formato emitida pelo próprio motor resolveria a classe inteira.
7. **Trabalho síncrono pesado no pool cooperativo.** Os laços de inferência CoreML (`SeparacaoEmBlocos.separar`, RoFormer, DrumSep) e `MasterAtmos.exportar` rodam de forma síncrona dentro de funções `async` no executor global. Funciona, mas prende threads do pool por minutos.

## Documentação e higiene

- O README cita `site/` (linha 229), removido em `b9f33ec`; lista só as releases `modelos-v1` a `modelos-v3` (linha 66), mas o código usa `sat-bnns-v2` de `modelos-v4`; e promete a detecção automática de idioma do Whisper (achado 1). Ajustes ▸ Modelos mostra só a saturação v2: o fallback v1 que o pipeline usa fica invisível e não dá para apagá-lo pela interface.
- Não há LICENSE na raiz, embora o binário combine código GPL-2.0-or-later, GPL-3.0 e AGPL-3.0 (o README diz "o binário resultante é GPL"; com código AGPL, o conjunto fica AGPL-3.0).
- `Package.swift` usa `unsafeFlags` em alvos de um produto de biblioteca (`RemixCore`), o que impede outro pacote de depender dele. Não é problema enquanto for só o app.
- `.agents/tasks/` e `.impeccable/surfaces/site-src-app-tsx.md` (sobre o site removido) estão versionados.
- Aviso de compilação em `Tests/RemixMotorTests/ABITests.swift:91`: o teste muta uma variável capturada em código concorrente.

## O que está sólido

- ABI C: `proteger` converte toda exceção em `RMStatus`; cada handle tem `_destruir`; `rm_audio_criar` valida canais e taxa; o render reconfere seções, fontes e stems antes de chamar o renderizador.
- Pool de threads com um lote por chamada: chamadas aninhadas e concorrentes não travam, e há testes para isso.
- WAV com temporário único, rename e limpeza em toda saída; Atmos em RF64 com `ds64`, em duas passadas e com os temporários removidos.
- `ServidorMCPLocal`: só 127.0.0.1, token aleatório de 32 bytes por sessão, configuração em arquivo 0600 numa pasta 0700, timeout de leitura e limites de cabeçalho e corpo. A sessão do Claude roda isolada (`--tools ""`, `--strict-mcp-config`, `--restricted`, `--setting-sources ""`), e o supervisor confere ferramentas, servidores e `apiKeySource`.
- Chaves de API só em cabeçalho e removidas das mensagens de log; `URLSession` efêmera sem cache, cookies nem credenciais.
- Caminhos relativos do projeto validados contra travessia; termos do FTS5 só alfanuméricos; referências das skills pré-carregadas, sem leitura por caminho vindo do LLM.
- Scripts Python com `torch.load(weights_only=True)` e `subprocess` com lista de argumentos.

## Recomendações, em ordem

1. Registrar as 12 fixtures no manifesto e criar CI (`swift build` e `swift test`). É barato e protege as outras correções.
2. Corrigir a escolha de idioma com o Whisper e invalidar o cache de decisão de idioma.
3. Fechar o caminho "Renderizar sem plano": falhar com mensagem, ou aplicar o aviso e a conferência do Claude sempre que o job for planejar.
4. Subir `CacheDeDetalhes.versao` e criar a regra de versão (idealmente emitida pelo motor).
5. Montar as opções do A/B a partir do projeto em `renderDaVersao`.
6. Restringir "Limpar caches" às categorias exibidas e mover o Whisper para `Application Support`.
7. Desabilitar as ações de arquivo durante jobs e marcar o job como em curso antes do primeiro `await`.
8. Memória: reaproveitar os stems do v2, não reter renders em `Rodada`, podar `FilaDeJobs.jobs` e liberar o Whisper ao fim do job.
9. Depois: dividir `Pipeline.executar`, extrair o núcleo comum dos transportes e cofres, limitar a profundidade do `LeitorJSON` e pôr teto nas novas tentativas.

## Limitações

Não rodei as suítes lentas, os modelos reais nem as APIs reais, e não medi memória. A falha da suíte (achado 6) foi reproduzida; os demais achados vêm da leitura do código, com o caminho de execução citado em cada um, e não de uma reprodução no app.
