# Estrutura

Um único pacote SwiftPM em `macos/RemixStudio/`; os comandos rodam lá. Os caminhos `Sources/`, `Tests/` e `Vendor/` abaixo são relativos a essa pasta.

## Camadas
`RemixStudio` (SwiftUI) → `RemixCore` (Swift, orquestração) → `RemixMotor` (C++20, pela ABI C) → `Vendor/` (C/C++ de terceiros).

- As views não chamam o motor, o repositório nem a fila de jobs: passam pelos stores (`EstudioStore`, `AutoMixStore`) e controladores de `Sources/RemixStudio/State/`. Só o `AppStore` cria o `MotorNativo`.
- O `MotorNativo` é um `actor` com fila serial própria, fora do pool cooperativo: um job do motor por vez no app inteiro.
- O `RemixCore` não importa SwiftUI. As regras das telas que precisam de teste ficam no núcleo (`State/Estudio.swift`, `State/AjustesDaQualidade.swift`).
- O `Pipeline` (`RemixCore/State/Pipeline.swift` e `Pipeline+<Etapa>.swift`) encadeia separação → análise e letra → planejamento → qualidade (validação, lint, verificador e reparos) → render → exportação. Modelos, provedores de LLM e transcritores entram por protocolos e fábricas injetadas, o que permite os dublês nos testes.
- Cada grupo de funções da ABI tem um par: `RemixMotor/ponte/<modulo>.cpp` ↔ `RemixCore/Motor/MotorNativo+<Modulo>.swift`.

## Árvore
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

## Onde mexer
- **Função nova na ABI:** `include/remix_motor.h`, `ponte/<modulo>.cpp`, `MotorNativo+<Modulo>.swift` e teste em `RemixMotorTests`.
- **Flag nova do motor:** `render/flags/<flag>.{hpp,cpp}` e `catalogo.cpp`; com campo no plano, também `CampoDoFormato2` e `SchemaDoFormato2`; testes nos dois alvos.
- **Ferramenta nova do produtor v2:** `Qualidade/Ferramentas/` (`FerramentasV2`); o Claude Code e o Codex a recebem pelo `ServidorMCPLocal`.
- **Tela nova:** `Views/<Tela>/`, com o estado num store e as regras testáveis no `RemixCore`. Use o `Tema` e controles nativos. No `ForEach`, passe os itens por valor, nunca por posição (`indices`): uma lista que encolhe derruba o app. Rode a captura (`REMIX_CAPTURA=<pasta>` com `REMIX_ESTUDIO_RAIZ` de teste) também nos estados vazios; um `estouros.txt` na pasta quer dizer conteúdo maior que a janela.

## Regras de pasta
- `Vendor/` é código de terceiros copiado sem edições. Um patch só entra com o motivo registrado antes em `Vendor/VENDOR.md`.
- `.kiro/specs/`: o conteúdo é em português, e as marcas do formato (`_Requirements:_`, `**Property N**`) ficam em inglês. Não reordene nem renumere tarefas, porque o código e os relatórios citam os números. Tarefas marcadas **Parada para o usuário** dependem de uma ação do usuário; não simule o resultado delas.
- Os dados do app ficam fora do repo: `~/Library/Application Support/RemixStudio/` (`Projetos/`, `Sets/`, `AB/`, `Modelos/`) e `~/Library/Caches/RemixStudio/` (stems, análises, detalhes, `whisper/`, `rag/`).
- `.stems/` (ignorada pelo git) guarda stems e músicas de referência locais. `file.md` é um relatório de revisão do commit `b9f33ec`, não documentação viva. `.agents/` e `.impeccable/` são artefatos de ferramentas de agente.
