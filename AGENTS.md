# AGENTS.md

Instruções para agentes de código no RemixStudio. Este arquivo reúne o steering do Kiro: [`product.md`](.kiro/steering/product.md), [`tech.md`](.kiro/steering/tech.md) e [`structure.md`](.kiro/steering/structure.md). Ao mudar uma regra, atualize o arquivo de steering e esta cópia.

## Produto

**RemixStudio** (Remix Studio) é um app nativo para macOS (Apple Silicon, macOS 27+) que transforma uma música (MP3, WAV, AIFF) num remix de estúdio no estilo escolhido, mantendo a voz original limpa, no tempo e no tom. O público principal são DJs de clube e eventos que preparam sets sem abrir uma DAW. O secundário são produtores que exportam stems e MIDI para continuar na DAW.

### Modos
- **Remix** (uma faixa): separação → análise → planejamento → qualidade → render → exportação (WAV master, stems, MIDI, master Dolby Atmos ADM BWF, métricas e relatório do verificador).
- **Set / AutoMix** (várias faixas): ordem do set, transições de DJ, mashups vocais, console DJ e exportação do set com tracklist. Um remix pode ser enviado para um Set.
- **Teste A/B e ABX às cegas**: ferramenta interna para aprovar flags, separadores e planejadores pelo ouvido.

### Princípios
- **O LLM planeja e nunca toca no áudio.** O modelo age como produtor: lê a análise, consulta skills, monta e revisa um plano JSON declarativo (Formato 2) e confere prévias pelo verificador. Quem mixa é o motor C++ determinístico. No chat do editor, o modelo só propõe: a edição entra no plano quando o usuário aplica.
- **Som sintetizado, só pelos instrumentistas.** O remix toca a voz, os stems originais, loops do Catálogo de Sons (Apple Loops) e os músicos do app (`secoes[].instrumentos`, `F-INSTRUMENTOS`): o Swift compõe as notas (`GeracaoMusical/`) e o motor as interpreta e gera o som (`RemixMotor/instrumentos/`). O plano escolhe o músico e a intenção, nunca as notas. As batidas avulsas dos patches de kit do Logic (`secoes[].batidas`) seguem só para impactos, viradas e reforços. Não reintroduza os instrumentos e efeitos removidos em 24/12/2026 (`PartesRemovidas`), nem o código deles.
- **Offline-first.** Sem chave de API, o planejador por regras monta o plano localmente. A rede serve só para as dependências do SwiftPM, para baixar modelos (sempre com confirmação e conferência de SHA-256) e para o LLM escolhido. O áudio não sai da máquina; a única exceção é a `ouvir_previa`, experimental e opt-in.
- **Degradar sem falhar.** Sem modelo opcional, sem letra ou sem chave, o job segue com um aviso no log e no `render.json`.
- **Aprovação objetiva.** Som novo entra atrás de uma flag `experimental` e só vira padrão depois do A/B cego. Validação, lint e métricas do verificador decidem a aprovação; o veredito de um LLM é só informativo.
- **Visual "macOS puro"** (decisão de 20/12/2026): sem identidade de marca, com cores e controles do sistema, no padrão de acabamento do Logic Pro, do Música e do inspetor do Xcode. Remix e Set dividem a mesma janela; os painéis técnicos ficam no inspetor recolhível.

### Planejadores (`TipoDePlanejador`)
`automatico` (Gemini quando há chave, senão regras), `gemini-v2` (agêntico pela Interactions API), `meta` (Meta Model API), `claude-code` e `codex` (CLIs `claude` e `codex` ligadas ao servidor MCP local do app), `gemini` (clássico) e `regras` (offline e determinístico).

### Restrições
- Uso pessoal: o binário é GPL (Rubber Band e código portado do pedalboard e do JUCE) e roda sem App Sandbox nem hardened runtime.
- Só macOS. Não prometa Windows, Linux, mobile ou versão web.
- Compasso 4/4, com seções em múltiplos de 4 compassos.
- A interface é só em português (pt-BR), com os textos direto no código, sem catálogo de strings.
- Não invente preço, licença comercial, data de lançamento, depoimentos ou benchmarks.
- O `PRODUCT.md` ainda cita o site em `site/`, que foi removido. As regras de texto público dele eram do site e não valem para o app.

## Tecnologia

### Stack
- **SwiftPM** sem projeto Xcode: `macos/RemixStudio/Package.swift` (swift-tools 6.2, modo Swift 6, C++20, GNU11), plataforma `.macOS("27.0")`, Apple Silicon.
- **RemixMotor**: motor de áudio em C++20 atrás de uma ABI C (`Sources/RemixMotor/include/remix_motor.h`). Usa Eigen, nlohmann/json, Accelerate (vDSP, BLAS, BNNS Graph) e os alvos vendorizados `CRubberBand`, `CSoxr` e `CDemucs`.
- **RemixCore**: biblioteca Swift 6 com concorrência estrita. Usa CoreML, WhisperKit, SQLite3 (FTS5), CryptoKit, AVFoundation, Speech e Keychain.
- **RemixStudio**: app SwiftUI + AppKit com `@Observable` e isolamento padrão `MainActor`.
- Dependências pinadas com `exact:`: `swift-property-based` 2.1.0 e `WhisperKit` 0.13.1. Não suba o WhisperKit: da 0.15 em diante ele puxa Vapor e OpenAPI.
- Provedores de LLM: Gemini (Interactions API), Meta Model API (Responses API com `store: false`), Claude Code e Codex (CLIs `claude` e `codex`, com a assinatura do usuário, ligadas ao `ServidorMCPLocal`, um servidor MCP HTTP dentro do app).
- `tools/`: Python 3.11, PyTorch 2.7.0 e coremltools 9.0 (numpy abaixo de 2.4) num venv `uv` em `tools/treino-bnns/.venv`, fora do git e do build. Os scripts convertem e treinam os modelos CoreML/BNNS.

### Comandos
Rode em `macos/RemixStudio`:

```bash
swift build                         # motor C++, núcleo e app
swift test                          # RemixMotorTests e RemixCoreTests
swift test --filter <Suite>         # uma suíte ou um teste
swift run RemixStudio               # abre o app
swift run -c release RemixStudio    # o app otimizado, para uso diário
REMIX_GOLDEN_GRAVAR=1 swift test --disable-sandbox --filter GoldenRendersTests  # regrava os renders de referência; só de propósito
```

- Se o SwiftPM falhar ao ler o `Package.swift` dentro do sandbox de outro terminal, acrescente `--disable-sandbox` ao `swift build` e ao `swift test`.
- Os scripts de `tools/` rodam da raiz do repo: `tools/treino-bnns/.venv/bin/python -I tools/<pasta>/<script>.py`. Cada pasta tem um README.

#### Suítes ligadas por variável de ambiente
- `REMIX_TESTES_LENTOS=1` (separação real e testes longos), `REMIX_MEDIR=1` (tempo e memória), `REMIX_MODELOS_REAIS=<pasta>` (modelos CoreML reais).
- `REMIX_TESTE_GEMINI=1`, `REMIX_TESTE_META=1`, `REMIX_TESTE_CLAUDE=1` e `REMIX_TESTE_CODEX=1` chamam os serviços reais e gastam créditos. Ligue só com autorização do usuário.
- `REMIX_ESTUDIO_RAIZ` e `REMIX_AB_RAIZ` apontam o armazém e as sessões A/B para pastas isoladas. Use-as em vez de tocar nos dados reais em `~/Library`.
- Suítes com músicas reais leem `.stems/referencias/` (fora do git) ou `REMIX_REFERENCIAS_LOCAIS` e ficam puladas sem a pasta.
- A tabela completa está no `README.md`.

### Testes
- Swift Testing (`@Suite`, `@Test("descrição em português")`, `#expect`, `#require`); não há XCTest. Testes de propriedade usam `PropertyBased` (`propertyCheck`, `Gen`).
- O C++ é testado pelo Swift através da ABI: `RemixMotorTests` importa `RemixMotor`. Não há framework de teste em C++.
- Fixtures versionadas ficam em `Tests/Referencias/`, e cada arquivo tem entrada no `manifesto.json` (SHA-256, bytes, origem e tolerância).
- Testes novos não usam rede nem créditos: use os dublês de `Tests/*/Suporte/` (`ClaudeCodeSimulado`, `CodexSimulado`, `TransporteRoteirizado`…).

### Convenções de código
- **Idioma:** identificadores, comentários, mensagens de erro, textos da interface, docs e CHANGELOG em português (pt-BR). O AutoMix (`RemixCore/AutoMix/`, `RemixMotor/automix/` e as ferramentas de DJ como `propose_plan`) usa muito inglês: siga o idioma do arquivo que está editando. As chaves do plano JSON são em português, em `snake_case` (`secoes`, `bateria_pecas`).
- Na interface e nos docs: caminhos de menu com `▸` (“Ajustes ▸ Modelos”), reticências `…`, aspas curvas e vírgula decimal.
- Comentários `///` citam a spec (“tarefa 47.8”, “Requisito 18.4”, “Componente 6”, “Property 30”). Mantenha essas referências ao editar.
- Swift: 4 espaços; tipos `Sendable`; estado compartilhado em `actor`; extensões em arquivos `Tipo+Assunto.swift` (`MotorNativo+Render.swift`, `Pipeline+Letra.swift`); `internal import RemixMotor` no núcleo, para a ABI C não vazar; nada de `print` no código do app (o job recebe closures `log`).
- Erros Swift são tipos `ErroDo…`/`ErroDe…` (`Error`, `LocalizedError`) com mensagem em português que diz ao usuário o que fazer, citando o menu.
- C++: namespace `remix` (`remix::flags`), `#pragma once`, arquivos `snake_case.hpp/.cpp`, tipos em PascalCase em português e includes a partir da raiz do motor (`"comum/erros.hpp"`). Há funções em `snake_case` e em `camelCase`: siga o arquivo. Erros pelas exceções de `comum/erros.hpp` (`ErroDeEntrada`, `ErroDeAnalise`, `ErroDeArquivo`, `ErroDeMemoria`, `Cancelado`).
- Mantenha `-O2` e `-ffp-contract=off` no `Package.swift`: os testes de fidelidade comparam arredondamentos com o NumPy.

### Regras do motor e da ABI
- Nenhuma exceção atravessa a fronteira C: toda função da ABI é `RM_NOEXCEPT` e roda dentro de `proteger` (`ponte/protecao.hpp`). Todo handle tem `*_destruir`, e destruir nulo é seguro. Dados estruturados trafegam como JSON UTF-8.
- Mudou a assinatura de uma função ou o formato de um JSON da ABI: suba `rm_versao_abi()` (`ponte/motor.cpp`, hoje 16) e os testes que conferem a versão.
- Renderizar sem flags reproduz bit a bit a linha de base, conferida por impressões SHA-256. Comportamento novo de DSP ou análise entra numa `FlagDoMotor` nova, `experimental` (a `F-INSTRUMENTOS` nasceu fixa por decisão do usuário, em 26/12/2026), no arquivo `render/flags/<flag>.cpp`, com um `registrar_<flag>` chamado por `catalogo.cpp`.
- Campo novo do Formato 2 entra junto da flag que o honra, nos dois lados: em Swift, o `CampoDoFormato2` (lista em `Models/Plano.swift`, validação em `Planejamento/Validacao.swift`) e o `SchemaDoFormato2` (`Qualidade/Ferramentas/Locais.swift`); em C++, `camposDoPlano` ou `camposDaRaiz` da flag. Flag fora do catálogo é erro de entrada; campo sem a flag ligada é ignorado com aviso.
- Aleatoriedade no motor e no A/B só pelo `PCG64` com semente (compatível com o NumPy).
- Limiar da análise só muda com entrada em `docs/decisoes-limiares.md` e aprovação do usuário por audição. Os limiares do lint e do verificador ficam em `Recursos/Skills/limiares.json`.

### Skills e prompts
- O `CatalogoDeSkills` recusa uma skill (`Recursos/Skills/<id>/`) quando o `manifesto.json` não bate (versão, arquivos, SHA-256, `tokens_estimados`), quando um arquivo de `exemplos/` ou `references/` não é citado no `SKILL.md` ou quando o corpo passa do orçamento de tokens. Mudou o conteúdo: suba a versão da skill (e `versao_bundle` se o resumo mudar) e atualize o retrato em `SkillsTests`, que imprime `SKILL_SHA256` e `RESUMO_SHA256`.
- Os arquivos de `Recursos/Prompts/` não terminam em quebra de linha. O `ORIGEM.md` descreve cada um e os marcadores (`{pedido}`, `{resumo}`…).

### Segredos e dados
- As chaves de API ficam no Keychain (`RemixStudio.Gemini`, `RemixStudio.Meta`), com importação do `.env`, que está no `.gitignore`. Nunca leia, imprima, registre em log nem faça commit de chaves.
- Pesos e modelos são conferidos por tamanho exato e SHA-256 (`GerenciadorDePesos`, `ModelosOpcionais`) e nunca são baixados sem confirmação.
- Áudio (`*.wav`, `*.mp3`…), pesos (`*.onnx`, `*.pth`…) e `.stems/` ficam fora do git.

### Git e docs
- Conventional Commits com o escopo do módulo em minúsculas: `feat(automix,planejador): …`, `fix(persistencia): …`, `perf(catalogo): …`, `test(coreml): …`. A descrição pode ser em português ou inglês.
- Branches `feat/`, `fix/`, `perf/`, `ui/`, `docs/` ou `chore/`, com nome curto em português e kebab-case.
- Mudança visível ao usuário entra no `CHANGELOG.md` (Keep a Changelog 1.1.0, seções em português, sob `[Não publicado]`). Atualize o `README.md` quando mudarem flags, ABI, modelos ou comandos.

## Estrutura

Um único pacote SwiftPM em `macos/RemixStudio/`; os comandos rodam lá. Os caminhos `Sources/`, `Tests/` e `Vendor/` abaixo são relativos a essa pasta.

### Camadas
`RemixStudio` (SwiftUI) → `RemixCore` (Swift, orquestração) → `RemixMotor` (C++20, pela ABI C) → `Vendor/` (C/C++ de terceiros).

- As views não chamam o motor, o repositório nem a fila de jobs: passam pelos stores (`EstudioStore`, `AutoMixStore`) e controladores de `Sources/RemixStudio/State/`. Só o `AppStore` cria o `MotorNativo`.
- O `MotorNativo` é um `actor` com fila serial própria, fora do pool cooperativo: um job do motor por vez no app inteiro.
- O `RemixCore` não importa SwiftUI. As regras das telas que precisam de teste ficam no núcleo (`State/Estudio.swift`, `State/AjustesDaQualidade.swift`).
- O `Pipeline` (`RemixCore/State/Pipeline.swift` e `Pipeline+<Etapa>.swift`) encadeia separação → análise e letra → planejamento → qualidade (validação, lint, verificador e reparos) → render → exportação. Modelos, provedores de LLM e transcritores entram por protocolos e fábricas injetadas, o que permite os dublês nos testes.
- Cada grupo de funções da ABI tem um par: `RemixMotor/ponte/<modulo>.cpp` ↔ `RemixCore/Motor/MotorNativo+<Modulo>.swift`.

### Árvore
```text
macos/RemixStudio/
  Package.swift
  Sources/
    RemixMotor/                motor C++20
      include/remix_motor.h    a ABI C, única fronteira com o Swift
      ponte/                   implementação da ABI (proteger, JSON ↔ domínio)
      comum/                   erros, PCG64, pool de threads, cancelamento, constantes calibráveis
      analise/  librosa/       grade, BPM, tom, seções, acordes; portas do librosa
      render/  render/flags/   render, mix, master, esticamento; uma flag por arquivo + catalogo.cpp
      dsp/ efeitos/ chops/ midi/ metricas/ separacao/ automix/ diagnostico/ teste/
      terceiros/nlohmann/      json.hpp
    RemixCore/                 núcleo Swift (biblioteca)
      Motor/                   MotorNativo e extensões por módulo da ABI
      State/                   Pipeline, FilaDeJobs (TipoDePlanejador, TipoDeSeparador), regras das telas
      Planejamento/            planejadores (Regras, Gemini, Gemini v2, Meta, Claude Code, Codex), prompts, schema, validação
      API/                     transportes HTTP e modelos de cada provedor de LLM
      Platform/                CLIs do Claude Code e do Codex, Keychain (CofreDeChaves), sessões
      Qualidade/               AB, Ferramentas (FerramentasV2, ServidorMCPLocal), Lint, RAG, Skills, Verificador, Limiares
      Audio/                   separadores CoreML, grade neural, GerenciadorDePesos, ModelosOpcionais, player
      AutoMix/                 modo Set (em inglês): Agent, Analysis, Audio, Domain, Planner, Render, Storage
      Catalogo/  Timbres/      Catálogo de Sons, Apple Loops e decodificação dos loops
      Editor/                  regras do editor do remix: OperacaoDoPlano, gestos, biblioteca, mesa de prévias, escuta ao vivo, Conversa/ (chat)
      Espacial/                master Dolby Atmos (ADM BWF)
      Letra/                   transcrição (Whisper, Apple) e alinhamento da letra
      Models/                  Plano (Formato 2), Analise, Projeto, Partitura, JSONValor
      Persistencia/            repositório de projetos e caches em disco
      Recursos/Prompts/        prompts empacotados (ver ORIGEM.md)
      Recursos/Skills/         <id>/SKILL.md, exemplos/, references/; manifesto.json, limiares.json, FONTES.md
      Utils/                   leitor e escritor de JSON
    RemixStudio/               app SwiftUI
      RemixStudioApp.swift
      Store/AppStore.swift     cria o único MotorNativo
      State/                   EstudioStore, AutoMixStore, controladores de Ajustes, navegação
      Theme/Tema.swift         grade de 4 pt, papéis de tipo, cores de estado
      Editor/                  modo Editor do remix: timeline, biblioteca, mixer, inspetor e chat
      Views/<Tela>/            Shell, Remix, Fonte, Analise, Direcao, Plano, Critica, Diagnostico, Skills, AB, Ajustes, AutoMix
  Tests/
    RemixMotorTests/           o C++, testado pela ABI
    RemixCoreTests/            o núcleo; Golden/ (renders de referência), Suporte/ (dublês e auxiliares)
    Referencias/               fixtures versionadas + manifesto.json
  Vendor/                      Rubber Band 3.3.0, libsoxr, demucs.cpp + Eigen (ver VENDOR.md)
tools/                         Python offline: conversao-coreml/, treino-bnns/, treino-espacial/
exemplos/                      planos Formato 2 de referência (plano_*.json)
docs/                          decisões, spikes e superpowers/{specs,plans}/AAAA-MM-DD-<tema>-{design,plan}.md
.kiro/specs/<feature>/         requirements.md, design.md, tasks.md
```

### Onde mexer
- **Função nova na ABI:** `include/remix_motor.h`, `ponte/<modulo>.cpp`, `MotorNativo+<Modulo>.swift` e teste em `RemixMotorTests`.
- **Flag nova do motor:** `render/flags/<flag>.{hpp,cpp}` e `catalogo.cpp`; com campo no plano, também `CampoDoFormato2` e `SchemaDoFormato2`; testes nos dois alvos.
- **Ferramenta nova do produtor v2:** `Qualidade/Ferramentas/` (`FerramentasV2`); o Claude Code e o Codex a recebem pelo `ServidorMCPLocal`.
- **Tela nova:** `Views/<Tela>/`, com o estado num store e as regras testáveis no `RemixCore`. Use o `Tema` e controles nativos. No `ForEach`, passe os itens por valor, nunca por posição (`indices`): uma lista que encolhe derruba o app. Rode a captura (`REMIX_CAPTURA=<pasta>` com `REMIX_ESTUDIO_RAIZ` de teste) também nos estados vazios; um `estouros.txt` na pasta quer dizer conteúdo maior que a janela.

### Regras de pasta
- `Vendor/` é código de terceiros copiado sem edições. Um patch só entra com o motivo registrado antes em `Vendor/VENDOR.md`.
- `.kiro/specs/`: o conteúdo é em português, e as marcas do formato (`_Requirements:_`, `**Property N**`) ficam em inglês. Não reordene nem renumere tarefas, porque o código e os relatórios citam os números. Tarefas marcadas **Parada para o usuário** dependem de uma ação do usuário; não simule o resultado delas.
- Os dados do app ficam fora do repo: `~/Library/Application Support/RemixStudio/` (`Projetos/`, `Sets/`, `AB/`, `Modelos/`) e `~/Library/Caches/RemixStudio/` (stems, análises, detalhes, `whisper/`, `rag/`).
- `.stems/` (ignorada pelo git) guarda stems e músicas de referência locais. `file.md` é um relatório de revisão do commit `b9f33ec`, não documentação viva. `.agents/` e `.impeccable/` são artefatos de ferramentas de agente.
