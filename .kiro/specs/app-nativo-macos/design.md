# Design Document: app-nativo-macos

Remix LLM nativo para macOS: motor de áudio em C++20 e app em Swift 6 com SwiftUI, sem Python e sem CLI. A reescrita é fiel ao Python primeiro. As correções de qualidade, a camada nova do LLM (skills e ferramentas) e o teste A/B cego entram depois da paridade.

## Overview

Hoje o remix-llm é um pipeline em Python (cerca de 5.200 linhas em `remixer/`, mais `web_ui.html`, `scripts/` e 67 testes pytest). O LLM faz o papel de produtor: lê a análise da música e escreve um plano de arranjo em JSON. Um motor determinístico transforma esse plano em áudio, e o LLM nunca toca no áudio. Esta feature reescreve o sistema inteiro como um app nativo para macOS em Apple Silicon, de uso pessoal. O motor (separação, análise, render, chops, síntese, efeitos, métricas e MIDI) vira uma biblioteca C++20. Interface, planejamento (Gemini e regras), validação, schema, persistência e player ficam em Swift 6 com SwiftUI. No fim, o Python sai do repositório e não existe CLI. Cada opção da CLI e cada recurso da GUI web ganha um controle no app (ver "Inventário de capacidades").

O pipeline e os formatos não mudam: separação, análise, planejamento, validação (os erros voltam ao LLM), render, crítica e revisão opcional. O plano JSON, o schema dinâmico, o resumo da análise, os prompts e as mensagens de validação em português são preservados byte a byte, porque o LLM e os planos salvos dependem deles. A implementação nova reproduz o comportamento das bibliotecas atuais: librosa 0.11.0, scipy 1.17.1, NumPy 2.4.6 (inclusive o gerador PCG64), pedalboard 0.9.26 (Rubber Band 3.3.0 e efeitos do JUCE), pyloudnorm 0.2.0 e Demucs (via demucs.cpp). O Gemini passa a ser chamado direto pela REST da Interactions API (D12, revista nesta atualização e pendente de confirmação), a chave vai para o Keychain e projetos e caches ficam em `~/Library`.

Como o Python será apagado, a Fase 1 captura referências da música sintética e das músicas reais já separadas em `.stems/`, tanto os resultados finais quanto os intermediários. Cada porta é aceita por tolerâncias explícitas contra essas referências. Ficam fora do escopo: UVR/MDX-Net (o caso de uso fica coberto por "stems prontos", ver D13), Vertex AI (só existia no construtor do planejador, sem uso na CLI nem na GUI), iOS e iPad, distribuição e App Store.

### Qualidade depois da paridade

Os dois últimos remixes (funk de baile a 120 BPM, gerados em 27/11) soaram ruins em seis frentes: vocal fora do tempo, desafinação, grave embolado ou distorcido, artefatos na voz, arranjo repetitivo sem tensão e mixagem sem espaço para a voz. O usuário escolheu tratar isso dentro desta reescrita. O motor é portado fiel, com os problemas de hoje, e as correções entram depois da paridade de cada etapa, cada uma atrás de uma flag e aprovada por A/B cego. A melhora só aparece no meio da reescrita. A triagem de 28/11 (seção "Qualidade: triagem dos remixes atuais") mediu parte das causas e deixou o resto como hipótese, com a forma de medir.

O trabalho de qualidade tem quatro partes:
- **Motor v2.** O motor tem um perfil só: o motor portado mais um conjunto de flags, uma por correção (D22, Componente 12). O render sem flags é o motor portado, coberto pelos testes de paridade e pelas impressões do render de antes da Q2 (Propriedade 27), e é a linha de base do A/B de cada flag. Até 01/12/2026 havia um perfil `v1` congelado e um `v2` com as flags; o usuário tirou o `v1` nessa data (R9), porque o app não tem público. Neste documento, onde um trecho antigo ainda diz render `v1` como linha de base ou lado do ABX, leia render sem flags.
- **LLM v2.** Um planejador novo, com skills de produção no formato `SKILL.md`, ferramentas para inspecionar a análise, um lint musical do plano, prévia renderizada com métricas e um verificador pós-render com laço de reparo (D24 a D26, Componentes 10 a 12). O planejador atual continua disponível como linha de base.
- **Medição.** Métricas novas no motor (loudness Momentary e Short-term, redução de ganho do limiter, dono do grave, voz contra camadas em 1,6–4 kHz, emendas do esticamento, choque harmônico por compasso, deriva da grade) servem de diagnóstico e de portão, nunca de nota de qualidade (D28).
- **A/B cego no app**, para um único ouvinte: ABX para aprovar a paridade ("soa igual ao Python") e preferência pareada repetida para aprovar cada correção (D27, Componente 13).

A ciência vem do material de pesquisa #[[file:docs/2026-11-23-transicoes-criativas-ciencia-manuais.md]], escrito para o automix, outro projeto do usuário, sobre transições de DJ entre duas faixas. As Seções 2 e 6 dele diagnosticam o código do automix e não se aplicam aqui. As Seções 3, 4 e 5 e a matriz de evidência foram mapeadas para uma música só, com as seções do remix e as camadas novas sobre a voz e a harmonia da original (seção "Qualidade: ciência aplicada ao remix-llm"). Todo número que vira limiar ou regra entra como heurística calibrável por audição, salvo quando a fonte valida aquele uso específico.

### Verificações feitas para este design

As sondagens abaixo rodaram em 28/11/2026, em pastas descartáveis (`/tmp/kiro-inspecao` e, na triagem de qualidade, `/tmp/kiro-triagem`). Nada foi criado no repositório nem em `.stems/`.

| Pergunta | Resultado |
|---|---|
| O demucs.cpp compila sem CMake e sem OpenMP? | Sim. `src/*.cpp` do commit `4edae49` (nov/2026) com Eigen `dd8c71e` (3.4.90) compila com Apple clang 21 em C++17 e C++20 com `-DEIGEN_USE_BLAS`, e linka como dylib com `-framework Accelerate`: `sgemm_` e `sgemv_` são resolvidos pelo Accelerate. Não há OpenMP em `src/` (o README menciona OpenMP, mas só o Eigen o usaria, e o autor restringe threads na biblioteca). |
| O Rubber Band usado pelo pedalboard tem build de arquivo único? | Sim. O submódulo do pedalboard 0.9.26 aponta para `2be46b0`, que é exatamente a tag `v3.3.0`. `single/RubberBandSingle.cpp` compila em C++20 com as defines do pedalboard e linka com o Accelerate. A v4.0.0 existe (tag `1d95888`). |
| A interop C++ do Swift pode ficar restrita a um módulo? | Não. Com `.interoperabilityMode(.Cxx)` num módulo-ponte, o módulo Swift que o importa falha com "module 'Ponte' was built with C++ interoperability enabled, but current compilation does not enable C++ interoperability", mesmo com `internal import`. Com cabeçalho C (`extern "C"`) e implementação C++20, nenhum alvo precisa de interop. |
| `.defaultIsolation(MainActor.self)` e Swift Testing funcionam no SwiftPM local? | Sim, com swift-tools-version 6.2 no Swift 6.4.2, inclusive testes parametrizados no `swift test`. |
| `Tests/` pode conviver com `tests/` na raiz? | Não. O volume é APFS sem distinção de maiúsculas (`ls TESTS` lista `tests/`). |
| O MP3 e os stems do Demucs estão alinhados? | Na faixa "Guess", o MP3 lido pelo libsndfile e a soma dos quatro stems têm 6.325.632 amostras e atraso zero na correlação cruzada. O mpg123 acusou um quadro corrompido ("dequantization failed"), então decodificadores diferentes podem divergir nesse arquivo. |
| Os IDs `gemini-4-*` e o `thinkingLevel` existem na API pública? | Sim, segundo a documentação oficial consultada (ver Componente 5 e "Fontes consultadas"). |
| O SDK Antigravity 0.1.24 é um cliente do binário `localharness`? | Sim. `LocalConnection` sobe `google/antigravity/bin/localharness` (Mach-O arm64, 126 MB, compilado com Go 1.28) com `subprocess.Popen`, troca a configuração por stdin/stdout em protobuf com prefixo de tamanho e depois conversa por um WebSocket local com eventos protobuf (`proto/localharness_pb2.py`). O binário contém `SKILL.md` e pacotes da Interactions API. `LocalAgentConfig` aceita `skills_paths` ou `inline_skills`, nunca os dois. Há `lookup_skill` e configuração de skills por subagente. O pacote se declara Alpha. |
| As opções de transiente do Rubber Band mudam o vocal no motor R3? | Não. Com `high_quality=True` (motor R3, o padrão do pedalboard), `transient_mode="smooth"` e `transient_detector="soft"` deram saída idêntica à padrão (diferença máxima 0,0) num compasso de cada música. No R2, a diferença máxima foi 0,98. `use_long_fft_window` não foi testado. |
| O Gemini aceita áudio na resposta de função? | Sim, nos modelos Gemini 3 em diante e nas duas APIs: partes `inlineData` ou `fileData` dentro de `functionResponse` no `generateContent`, e blocos `audio` no `result` de `function_result` na Interactions API. O áudio vira um canal só e é reamostrado, e cada segundo custa 32 tokens. |
| A Interactions API está pronta para uso? | Sim. Está disponível para todos desde junho de 2026 e é a interface recomendada para projetos novos. O `generateContent` virou legado, com suporte completo. `store=true` é o padrão e guarda as interações por 55 dias no plano pago e por 1 dia no gratuito. `store=false` desliga o estado no servidor. A tabela de modelos consultada não lista o `gemini-3.7-flash`, mas ele responde pela Interactions API: confirmado em 29/11 pela 23.3. |
| De qual música é cada um dos dois últimos jobs? | `5be1a1ff214444f2` é "Guess" e `e1358f4eed6c4985` é "Hot & Sexy". Um render curto de cada plano com os stems da música correspondente correlaciona 0,997 e 0,999 com o trecho do `remix.wav` salvo. A análise de "Hot & Sexy" não estava em cache e foi refeita em `/tmp`. |

## Architecture

### Camadas

```mermaid
graph TD
    subgraph APP["RemixStudio (executável SwiftUI, MainActor)"]
        V["Views: Projetos, Fonte, Direção, Análise, Plano, Player, Crítica, Diagnóstico, A/B, Ajustes"]
        ST["EstudioStore (@Observable)"]
    end
    subgraph CORE["RemixCore (biblioteca Swift 6)"]
        PI["Pipeline e FilaDeJobs"]
        PL["Planejamento: Gemini clássico e v2, Regras, Validação, Schema, Prompts"]
        QL["Qualidade: skills, ferramentas v2, lint, verificador, A/B"]
        MD["Models: Analise, Plano, Projeto, JSONValor"]
        AU["Audio: decodificação AVFoundation, player, forma de onda"]
        PE["Persistência: projetos, caches, pesos, Keychain, sessões A/B"]
        MN["MotorNativo (actor com executor próprio)"]
    end
    subgraph MOTOR["RemixMotor (C++20 atrás de uma ABI C)"]
        ABI["remix_motor.h (extern C, JSON e handles)"]
        AN["Análise (porta do librosa) e detalhes v2"]
        RE["Render, chops, síntese, efeitos (sem flags e com flags)"]
        ME["Métricas (LUFS v1 e métricas v2) e MIDI"]
        SE["Separação (demucs.cpp)"]
        DSP["DSP comum: FFT vDSP, filtros, soxr, PCG64"]
    end
    subgraph VENDOR["Código vendorizado"]
        RB["CRubberBand 3.3.0"]
        SX["CSoxr 0.1.3"]
        DM["CDemucs e Eigen"]
    end
    V --> ST --> PI
    PI --> PL
    PI --> QL
    QL --> PL
    QL --> MN
    PI --> MN
    PI --> PE
    PI --> AU
    PL --> MD
    MN --> ABI
    ABI --> AN
    ABI --> RE
    ABI --> ME
    ABI --> SE
    AN --> DSP
    RE --> DSP
    RE --> RB
    DSP --> SX
    SE --> DM
    DSP --> ACC["Accelerate: vDSP e BLAS"]
    DM --> ACC
    PL --> GEM["API Gemini: generativelanguage.googleapis.com"]
    PE --> KC["Keychain"]
    PE --> FS["~/Library: Application Support e Caches"]
    PE --> HF["Hugging Face: download único dos pesos"]
```

Regras de dependência:

- Views só falam com o `EstudioStore`. O store só fala com o `Pipeline`, a `FilaDeJobs`, o player e a persistência.
- Nenhum código Swift importa C++. O único cabeçalho visível ao Swift é `remix_motor.h`, em C puro.
- Todo texto em português que o LLM lê nasce no Swift. O C++ produz números, áudio e bytes de MIDI.
- As ferramentas do LLM v2, o lint e o verificador ficam em `Qualidade/`, no Swift, e chamam o motor pela mesma ABI. Nenhuma ferramenta executa código vindo do LLM.
- O render sem flags não depende de nada em `Qualidade/` e é o comportamento da paridade.

### Estrutura do repositório

Durante a migração, o pacote Swift convive com o Python na raiz (`remixer/`, `scripts/`, `tests/`). A estrutura final, depois da Fase 7, fica assim:

```text
remix-llm/
├── macos/RemixStudio/                  # pacote SwiftPM, sem .xcodeproj
│   ├── Package.swift
│   ├── Package.resolved                # versionado (fixa o PropertyBased)
│   ├── Sources/
│   │   ├── RemixMotor/                 # C++20
│   │   │   ├── include/remix_motor.h   # ABI C, único cabeçalho público
│   │   │   ├── ponte/                  # implementação da ABI, JSON <-> structs, captura de exceções
│   │   │   ├── comum/                  # Audio planar, alocador alinhado, PCG64, soma pareada, pool de threads
│   │   │   ├── dsp/                    # FFT (vDSP), STFT, janelas, butter/sosfilt/sosfiltfilt, mediana, soxr
│   │   │   ├── librosa/                # onset, beat, tempo, CQT/chroma, tuning, mel/MFCC, HPSS, pYIN
│   │   │   ├── analise/                # grade de compassos, seções, acordes, baixo, tom
│   │   │   ├── efeitos/                # Compressor, Reverb, LadderFilter, IIR, Delay, Distortion, Gain, BrickwallLimiter
│   │   │   ├── sintese/                # kits house/funk, 808, baixo, slap, supersaw, pluck, piano, órgão, FX
│   │   │   ├── render/                 # grade, pausas da voz, renderizador, sidechain, master, notas, flags v2
│   │   │   ├── chops/  metricas/  midi/  separacao/  teste/  diagnostico/
│   │   │   └── terceiros/nlohmann/json.hpp
│   │   ├── RemixCore/                  # Swift 6
│   │   │   ├── Models/  API/  Audio/  Motor/  Planejamento/  State/
│   │   │   ├── Qualidade/              # Skills/, Ferramentas/, Lint/, Verificador/, AB/ (fases de qualidade)
│   │   │   ├── Persistencia/  Platform/  Utils/
│   │   │   ├── Recursos/Prompts/       # PROMPT_SISTEMA e instruções das ferramentas, sem alteração; PROMPT_SISTEMA_V2
│   │   │   └── Recursos/Skills/        # um diretório por skill (SKILL.md, references/, exemplos/), FONTES.md, limiares.json
│   │   └── RemixStudio/                # app SwiftUI
│   │       ├── RemixStudioApp.swift    # @main e AppDelegate com setActivationPolicy(.regular)
│   │       ├── Theme/
│   │       └── Views/{Shell,Projeto,Fonte,Direcao,Analise,Plano,Player,Critica,Diagnostico,AB,Ajustes,Componentes}/
│   ├── Vendor/
│   │   ├── VENDOR.md                   # versão, commit, licença e patches de cada item
│   │   ├── rubberband-3.3.0/           # GPL-2.0-or-later
│   │   ├── soxr-a66f3ee/               # LGPL-2.1
│   │   └── demucs.cpp-4edae49/         # MIT, com vendor/eigen (MPL-2.0) e patches locais
│   └── Tests/
│       ├── RemixMotorTests/            # Swift Testing chamando a ABI C
│       ├── RemixCoreTests/             # Swift Testing + PropertyBased
│       └── Referencias/                # fixtures versionadas (.npy, .json, .jsonl, .mid) + manifesto.json
├── exemplos/                           # planos de exemplo (continuam na raiz)
├── .stems/                             # dados locais, ignorado pelo git (inclui .stems/referencias/)
└── README.md                           # reescrito em pt-BR na Fase 7
```

### Alvos do SwiftPM

```swift
// swift-tools-version: 6.2
import PackageDescription

// Otimiza o C++ também no debug: Eigen, Rubber Band e as portas do librosa ficam inviáveis em -O0.
// -ffp-contract=off evita FMA implícito, para os arredondamentos baterem com os do NumPy.
let cxxMotor: [CXXSetting] = [.unsafeFlags(["-O2", "-ffp-contract=off"])]

let package = Package(
    name: "RemixStudio",
    platforms: [.macOS("27.0")],
    products: [
        .library(name: "RemixCore", targets: ["RemixCore"]),
        .executable(name: "RemixStudio", targets: ["RemixStudio"]),
    ],
    dependencies: [
        .package(url: "https://github.com/x-sheep/swift-property-based.git", exact: "2.1.0"),
    ],
    targets: [
        .target(
            name: "CRubberBand", path: "Vendor/rubberband-3.3.0",
            sources: ["single/RubberBandSingle.cpp"], publicHeadersPath: "rubberband",
            cxxSettings: [  // as mesmas defines que o setup.py do pedalboard 0.9.26 usa no macOS
                .define("ALREADY_CONFIGURED"), .define("USE_BQRESAMPLER", to: "1"), .define("NO_THREADING"),
                .define("HAVE_VDSP", to: "1"), .define("MACOS", to: "1"), .define("NOMINMAX"),
                .unsafeFlags(["-O2"]),
            ],
            linkerSettings: [.linkedFramework("Accelerate")]),
        .target(
            name: "CSoxr", path: "Vendor/soxr-a66f3ee",
            sources: ["src"], publicHeadersPath: "include",       // soxr-config.h escrito à mão (ver R3)
            cSettings: [.unsafeFlags(["-O2"])]),
        .target(
            name: "CDemucs", path: "Vendor/demucs.cpp-4edae49",
            sources: ["src"], publicHeadersPath: "src",
            cxxSettings: [.headerSearchPath("vendor/eigen"), .define("EIGEN_USE_BLAS"), .define("NDEBUG"),
                          .unsafeFlags(["-O3"])],
            linkerSettings: [.linkedFramework("Accelerate")]),
        .target(
            name: "RemixMotor", dependencies: ["CRubberBand", "CSoxr", "CDemucs"],
            cxxSettings: cxxMotor, linkerSettings: [.linkedFramework("Accelerate")]),
        .target(
            name: "RemixCore", dependencies: ["RemixMotor"],
            resources: [.copy("Recursos/Prompts"), .copy("Recursos/Skills")]),
        .executableTarget(
            name: "RemixStudio", dependencies: ["RemixCore"],
            swiftSettings: [.defaultIsolation(MainActor.self)]),
        .testTarget(name: "RemixMotorTests", dependencies: ["RemixCore", "RemixMotor"]),
        .testTarget(
            name: "RemixCoreTests",
            dependencies: ["RemixCore", .product(name: "PropertyBased", package: "swift-property-based")]),
    ],
    swiftLanguageModes: [.v6],
    cLanguageStandard: .gnu11,
    cxxLanguageStandard: .cxx20
)
```

O manifesto acima é um esboço. Os caminhos de cabeçalhos públicos dos alvos vendorizados e as flags finais saem do spike da Fase 2 (R3 e R10).

Comandos, sempre em `macos/RemixStudio`: `swift build`, `swift test` e `swift run RemixStudio`. As `unsafeFlags` são aceitas porque este é o pacote raiz. Elas impediriam o uso do pacote como dependência remota, o que não é um objetivo.

### Modelo de execução

| Onde | O que roda | Regra |
|---|---|---|
| MainActor | SwiftUI, `EstudioStore`, estado da `FilaDeJobs`, player | Nunca chama o motor diretamente. |
| Tarefas do `Pipeline` (Swift concurrency) | Orquestração, chamadas HTTP ao Gemini e downloads | Só trabalho assíncrono. Nada de CPU pesado. |
| `actor MotorNativo`, executor numa `DispatchSerialQueue` própria | Decodificação AVFoundation e todas as chamadas da ABI C | As chamadas C são síncronas e longas, então ficam fora do pool cooperativo do Swift. Um job do motor por vez. |
| Pool de threads do `RMMotor` (C++, `std::jthread`) | Esticamento de compassos, segmentos do Demucs, síntese por bus | Cada tarefa escreve num destino próprio. A junção segue uma ordem fixa, então o resultado não depende do número de threads. |
| Threads internas do Accelerate | BLAS do demucs.cpp | Medir se há disputa com o pool (R5). |
| Tarefas do `Pipeline` (fases de qualidade) | Loop do planejador v2, lint, verificador e preparo do A/B | O lint e a leitura de skills são Swift puro e rápidos. Prévias, medições e renders do verificador passam pelo `MotorNativo`, um por vez, dentro do mesmo job. |
| MainActor (tela de A/B) | Player com troca sincronizada entre X e Y e registro das respostas | O preparo dos trechos (render, medição e igualação) roda antes, num job do motor. A tela só toca arquivos prontos. |

## Sequence Diagrams

### Pipeline completo ("Gerar remix completo")

O fluxo reproduz `EstadoStudio._rodar_pipeline` da GUI web e `cli.main`. As ações "Só analisar", "Só planejar" e "Renderizar" param ou começam nos mesmos pontos que hoje.

```mermaid
sequenceDiagram
    actor U as Usuário
    participant UI as Views
    participant ST as EstudioStore
    participant PI as Pipeline
    participant MO as MotorNativo
    participant C as RemixMotor C++
    participant PL as Planejador
    participant G as API Gemini
    participant D as Disco

    U->>UI: Gerar remix completo
    UI->>ST: executar(.completo)
    ST->>PI: Task executar(projeto, opções)
    PI->>D: procura stems no cache pela chave da música
    alt stems ausentes e sem stems prontos
        PI->>MO: separar(música)
        MO->>C: rm_separar(pesos, mix a 44,1 kHz)
        C-->>MO: drums, bass, other, vocals
        MO->>D: grava os stems (temporário e rename)
    end
    PI->>D: procura a análise no cache
    alt análise ausente ou "Recalcular análise"
        PI->>MO: analisar(mix, vocal, base, harmonia)
        MO->>C: rm_analisar
        C-->>MO: analise.json
        MO->>D: grava o cache da análise
    end
    PI->>PL: planejar(análise, pedido, stems disponíveis)
    PL->>G: Interactions API (loop de ferramentas, D12)
    G-->>PL: registrar_plano(plano_json)
    PL-->>PI: plano válido ou PlanoInvalido
    PI->>PI: validarPlano (erros bloqueiam, avisos vão ao log)
    PI->>D: salva uma nova versão do plano
    PI->>MO: renderizar(análise, plano filtrado, stems)
    MO->>C: rm_renderizar
    C-->>MO: master, buses, marcos e métricas
    PI->>PI: julgarCritica(métricas, plano, análise)
    opt loop de crítica ligado, planejador LLM e relatório com problemas
        PI->>PL: revisar(plano, relatório)
        PL->>G: Interactions API (loop de ferramentas)
        PI->>MO: renderizar de novo (cache de compassos já aquecido)
    end
    PI->>MO: grava remix.wav, arranjo.mid e os stems pedidos
    PI-->>ST: progresso, logs e resultado
    ST-->>UI: player, análise, crítica e plano
```

### Loop de ferramentas do planejador clássico

O transporte é a Interactions API (D12). Com `store=false`, cada requisição leva o histórico inteiro; com `store=true`, leva só as entradas novas e o `previous_interaction_id`.

```mermaid
sequenceDiagram
    participant PG as PlanejadorGemini (clássico)
    participant T as TransporteInteractions
    participant G as API Interactions
    participant V as validarPlano

    PG->>PG: monta a instrução de sistema, o prompt e as 2 ferramentas
    loop até 8 chamadas de modelo
        PG->>T: requisição com as entradas do turno
        T->>G: POST v1beta/interactions com x-goog-api-key
        G-->>T: interação com id e passos (thought, function_call, texto)
        T-->>PG: TurnoDoModelo com os passos brutos preservados
        PG->>PG: guarda os passos do modelo sem alterar nada
        alt nenhuma function_call
            PG->>PG: guarda o texto final e sai do loop
        else function_call (até 12 no total)
            alt obter_schema_plano
                PG->>PG: schemaParaAnalise serializado como no Python
            else registrar_plano
                PG->>V: validarPlano(plano_json)
                V-->>PG: OK com avisos ou ERROS DE VALIDAÇÃO
            end
            PG->>PG: prepara function_result com o mesmo call_id
        end
    end
    PG->>PG: último plano válido, senão JSON do texto final, senão PlanoInvalido
```

### Planejador v2: skills, ferramentas e verificador

```mermaid
sequenceDiagram
    participant PI as Pipeline
    participant P2 as PlanejadorGeminiV2
    participant G as API Interactions
    participant F as FerramentasV2
    participant MO as MotorNativo
    participant VR as Verificador

    PI->>P2: planejar(análise, detalhes, pedido, stems, flags)
    P2->>G: instrução de sistema com o catálogo de skills, ferramentas v2 e pedido
    loop até esgotar o orçamento ou cumprir o critério de parada
        G-->>P2: function_call
        alt carregar_skill
            P2->>F: corpo do SKILL.md ou de uma referência
        else inspecionar_analise
            P2->>F: seções, frases e pausas da voz, harmonia, confiança ou esticamento
        else lint_musical
            P2->>F: achados com explicação e âncora de skill
        else previa_secoes
            F->>MO: renderizar só as seções pedidas, com métricas v2
            MO-->>F: métricas por seção e por compasso
        else registrar_plano
            F->>F: validarPlano e lint
        end
        F-->>P2: resultado em JSON, com áudio só no modo experimental
        P2->>G: function_result com o mesmo call_id
    end
    P2-->>PI: melhor plano válido e o registro da sessão
    PI->>MO: renderizar o plano inteiro
    PI->>VR: verificar(render, plano, análise, detalhes)
    alt portão reprovado com reparo determinístico
        VR-->>PI: plano reparado e validado (até 2 rodadas)
        PI->>MO: renderizar de novo com o cache quente
    else reprovado sem reparo e com orçamento restante
        PI->>P2: revisar com o relatório do verificador
    end
```

### Sessão A/B cega

```mermaid
sequenceDiagram
    actor U as Ouvinte
    participant AB as TelaAB
    participant SA as SessaoAB
    participant MO as MotorNativo
    participant D as Disco

    U->>AB: escolhe a comparação (ex.: sem flags contra com F-GRAVE-DUCK)
    AB->>SA: preparar(músicas, versões, trechos, repetições)
    SA->>MO: renderiza as versões que faltam e mede a loudness de cada trecho
    SA->>SA: iguala a loudness só com atenuação e sorteia ordem e lados
    SA->>D: grava sessao.json com o mapa oculto
    loop cada ensaio
        AB->>U: toca X e Y, com troca sincronizada quando o trecho é o mesmo
        U->>AB: preferência geral e nota por sintoma
        AB->>SA: registrar(resposta)
        SA->>D: grava a resposta (temporário e rename)
    end
    SA-->>AB: revela os rótulos e mostra o resumo estatístico
```

### Cancelamento de um job

```mermaid
sequenceDiagram
    actor U as Usuário
    participant ST as EstudioStore
    participant TK as Task do job
    participant MO as MotorNativo
    participant C as RemixMotor C++

    U->>ST: Cancelar
    ST->>TK: cancel()
    TK->>C: onCancel chama rm_job_cancelar em qualquer thread
    C->>C: liga a flag atômica do job
    C->>C: o próximo ponto de verificação lança Cancelado
    C-->>MO: RM_CANCELADO, temporários apagados
    MO-->>TK: CancellationError
    TK-->>ST: estado cancelado, caches intactos
```

Pontos de verificação do C++: a cada compasso esticado, a cada seção do render, a cada etapa da análise e a cada chamada do callback de progresso do demucs.cpp (cerca de 60 por segmento de 7,8 s). No Gemini, o cancelamento da `Task` cancela a requisição do `URLSession` em andamento.

### Estados de um job

```mermaid
stateDiagram-v2
    [*] --> naFila
    naFila --> executando
    naFila --> cancelado
    executando --> concluido
    executando --> erro
    executando --> cancelado
    concluido --> [*]
    erro --> [*]
    cancelado --> [*]
```

## Decisões de design

Cada decisão registra o contexto, as alternativas, a escolha e o custo dela. Onde a escolha diverge das convenções do AutoMix Studio, o motivo está explícito.

**D1. Local do pacote: `macos/RemixStudio/`.**
- Contexto: o AutoMix usa `macos/AutoMixStudio`. O volume é APFS sem distinção de maiúsculas, então `Tests/` colidiria com o `tests/` do Python durante a migração.
- Alternativas: `Package.swift` na raiz com pastas de teste renomeadas, ou subpasta.
- Escolha: subpasta, como no AutoMix. Não há colisão e nada precisa ser movido no fim.
- Custo: os comandos rodam dentro de `macos/RemixStudio`. Os testes acham `exemplos/` por caminho relativo ao `#filePath`.

**D2. Fronteira Swift↔C++: ABI C com JSON e handles opacos.**
- Alternativas: (A) interop C++ direta, com tipos C++ usados no Swift; (B) ABI C só com structs simples; (C) ABI C com JSON para dados estruturados e handles para áudio e jobs.
- Evidência: (A) obriga `.interoperabilityMode(.Cxx)` em todo módulo Swift que importa o módulo-ponte, direta ou indiretamente (verificado). Também deixa tipos C++ não-Sendable no caminho do Swift 6 e depende de uma API importada que ainda muda entre toolchains. (B) exigiria achatar o plano (seções, camadas e listas opcionais) em structs C, um trabalho manual e frágil.
- Escolha: (C). São 30 funções C (Componente 1): 28 cobrem a paridade e 2 (`rm_detalhar_analise` e `rm_medir_audio`) servem às fases de qualidade. Análise, plano, opções, métricas e marcos trafegam em JSON nos formatos que já existem (`Analise.para_dict()`, plano JSON). O áudio fica em buffers float32 planares cujo dono é o C++. Progresso e cancelamento usam um callback C e uma flag atômica.
- Custo: serialização de alguns KB por chamada, desprezível perto do áudio. O domínio existe nas duas linguagens, e o descompasso é controlado por testes de contrato (Propriedade 2).

**D3. Os modelos de domínio pertencem ao Swift.**
- O Swift tem os modelos canônicos (`Codable`) e tudo o que gera texto para o LLM: validação, schema, regras, resumo da análise, prompts e o julgamento da crítica. O C++ tem espelhos internos só do que o motor consome, lidos do mesmo JSON.
- A crítica se divide em duas partes. O C++ mede (LUFS por seção, pico, fração de vocal exposto). O Swift decide os problemas e escreve as frases, que são as mesmas de `critica.py`.
- O verificador v2 segue a mesma divisão: o C++ mede (métricas v2) e o Swift decide os portões, escreve os achados e propõe os reparos. O lint musical é Swift puro, porque só lê o plano, a análise e os detalhes da análise.
- Alternativa descartada: modelos no C++ expostos ao Swift, que voltaria à interop direta (D2).

**D4. Swift 6 language mode, diferente do `.v5` do AutoMix.**
- Motivo: o código é novo, então não há custo de migração. Os jobs longos rodam em segundo plano com progresso e cancelamento entre threads, exatamente o tipo de código em que a checagem estrita de concorrência pega erros. Com a fronteira C, o que cruza domínios de isolamento são structs Sendable e wrappers imutáveis.
- App com `.defaultIsolation(MainActor.self)` (verificado). Motor como `actor MotorNativo` cujo `unownedExecutor` é uma `DispatchSerialQueue` própria, para que as chamadas C longas não ocupem o pool cooperativo.
- Saída de emergência: um alvo com atrito pode usar `.swiftLanguageMode(.v5)` sozinho.

**D5. Swift Testing com PropertyBased, diferente do XCTest do AutoMix.**
- Motivo: testes parametrizados, `.enabled(if:)` para suítes que dependem de referências locais, async nativo, e a biblioteca de PBT escolhida só funciona com Swift Testing.
- O C++ é testado pelo Swift, através da ABI C e de `rm_diagnostico`. Não há runner C++, gtest nem CMake.

**D6. Deployment target macOS 27.0.** O app só roda nesta máquina (27.2). Subir o alvo dispensa `#available` e libera qualquer API do SDK instalado. O AutoMix usa `.v14`, mas lá não havia motivo para subir.

**D7. Time-stretch: Rubber Band v3.3.0, a mesma versão do pedalboard 0.9.26.**
- Mesmo build de arquivo único e mesmas defines do `setup.py` do pedalboard no macOS (`ALREADY_CONFIGURED`, `USE_BQRESAMPLER=1`, `NO_THREADING`, `HAVE_VDSP=1`, `MACOS=1`, `NOMINMAX`), portanto o mesmo FFT (vDSP) e o mesmo reamostrador (BQResampler).
- Mesmo wrapper de `pedalboard/TimeStretch.h`: `OptionProcessOffline | OptionThreadingNever | OptionChannelsTogether | OptionPitchHighQuality`, motor R3 (`OptionEngineFiner`) quando `high_quality`, mapeamento de transientes, detector, janela, suavização e formantes, `study()` em blocos de 2.048 amostras, `setExpectedInputDuration`, `setMaxProcessSize(getProcessSizeLimit())` e o mesmo laço de `process`/`retrieve`.
- Alternativas: Rubber Band 4.0.0 ou Signalsmith Stretch (MIT). Ficam para depois e só entram com aprovação por audição.

**D8. Reamostragem: libsoxr na revisão do python-soxr 1.1.0.**
- O librosa 0.11 usa `soxr_hq` no `load` (para 22.050 Hz) e na decimação por oitava do CQT. O python-soxr 1.1.0 embute o libsoxr `0.1.3-14-ga66f3ee`, do repositório `dofuuz/soxr`.
- Alternativas: AVAudioConverter (filtro diferente, que mudaria os intermediários) ou um sinc próprio.
- Escolha: vendorizar o libsoxr nessa revisão, com `soxr-config.h` escrito à mão. Se o build sem CMake não fechar no spike da Fase 2, a alternativa é um sinc próprio, medindo o efeito nos intermediários (R3).

**D9. Loudness: porta do pyloudnorm 0.2.0, sem libebur128.**
- A porta reproduz os filtros RBJ (high-shelf de +4 dB em 1.500 Hz com Q de 1/√2 e high-pass de 38 Hz com Q de 0,5, aplicados com `lfilter`), os blocos de 400 ms com 75% de sobreposição e os gates de −70 LUFS e −10 LU.
- Motivo: os limiares da crítica (−5,5 LU, +6,5 LU, ±2,5 LU, drop 0,5 LU acima do break) e os ganhos relativos do render foram calibrados com o pyloudnorm. O libebur128 calcula os coeficientes por outra fórmula e daria números um pouco diferentes. O true peak só existe dentro do BrickwallLimiter, que tem o próprio detector 4×.
- O libebur128 (MIT) continua como opção se o relatório passar a mostrar true peak.
- As métricas v2 (Momentary de 0,4 s, Short-term de 3 s, true peak sobreamostrado e LRA) usam o mesmo filtro K da porta, para que as duas famílias de números sejam comparáveis. O LRA só é calculado com pelo menos 1 minuto de sinal, como pede a EBU Tech 3342. A triagem mostrou por que a distinção importa: os dois remixes têm LRA de 2,2 e 4,9 LU, e o Short-term mediano de build, drop e break varia menos de 1,5 LU dentro de cada remix.

**D10. Efeitos: porta própria do comportamento do pedalboard 0.9.26.**
- Compressor (`juce::dsp::Compressor`), Reverb (`juce::Reverb`, tipo Freeverb), LadderFilter (incluindo a tabela de 128 pontos do tanh e a suavização de corte e ressonância), IIR de 1ª ordem (`makeFirstOrderHighPass`/`LowPass`), Delay do pedalboard (`DelayLine` sem interpolação), Distortion (Gain + WaveShaper tanh), Gain e BrickwallLimiter (código do próprio pedalboard, com o `Oversampling` 4× por FIR equiripple de meia banda do JUCE).
- A cadeia offline reproduz o `process.h` do pedalboard: blocos de 8.192 amostras, reset a cada chamada e compensação de latência (a saída fica alinhada à entrada e tem o mesmo tamanho).
- O código do JUCE (commit `ddaa091`, o submódulo do pedalboard 0.9.26, AGPLv3) serve de referência. Isso é aceitável porque o uso é pessoal.

**D11. Ruído determinístico: porta do PCG64 do NumPy.**
- A porta cobre `SeedSequence`, PCG64 (LCG de 128 bits com saída XSL-RR), `random()` e `standard_normal` (zigurate de 256 camadas com as tabelas `ki/wi/fi_double` do NumPy 2.4.6, BSD-3).
- Alternativa: outro gerador, com comparação só estatística.
- Motivo: com a porta exata, ficam comparáveis amostra a amostra o kit de bateria, o riser, o martelo do piano, o impacto, a fase do supersaw e a música de teste, que é a base de todas as referências versionadas.

**D12. Transporte do Gemini: Interactions API, com o `generateContent` só como alternativa por modelo (revisada em 28/11/2026, pendente de confirmação).**
- Correção: a versão anterior desta decisão dizia que o usuário tinha pedido o `generateContent`. Ele não pediu. A escolha foi sugestão do assistente, e a API continua sendo um ponto de revisão em aberto.
- O que mudou a conta: o planejador v2 conversa bem mais (skills, inspeções, lint, prévias com métricas, verificador e, no modo experimental, trechos de áudio). A documentação consultada em 28/11 diz que a Interactions API está disponível para todos desde junho de 2026, é a recomendada para projetos novos e é onde os recursos novos vão sair. O `generateContent` virou legado, com suporte completo. As duas aceitam áudio na resposta de função nos modelos Gemini 3 em diante.
- Alternativas:
  - (A) `generateContent` com loop próprio para os dois planejadores. Já estava desenhado. Cada requisição reenvia o histórico inteiro, inclusive trechos de áudio, e o cliente devolve as assinaturas de pensamento a cada turno.
  - (B) Interactions API com loop próprio para os dois planejadores. Com `store=true`, cada turno manda só as entradas novas e o `previous_interaction_id`, e o servidor guarda o histórico, o que também favorece o cache implícito. Com `store=false`, o cliente reenvia todos os passos do modelo sem alteração, como no (A). Ferramentas, instrução de sistema e configuração de geração vão em toda requisição nos dois modos. A tabela de modelos consultada não lista o `gemini-3.7-flash`, mas ele responde pela Interactions API: confirmado em 29/11 pela 23.3.
  - (C) Reaproveitar o `localharness` do SDK Antigravity. Ele já traz skills `SKILL.md`, subagentes e orçamento. Mas é um binário Go de 126 MB, de um SDK em Alpha, com protocolo privado (stdin/stdout e WebSocket local em protobuf) e cliente só em Python, que o app elimina. A licença do binário não foi verificada.
- Escolha: (B) para o planejador clássico e para o v2, atrás do protocolo `TransporteGemini`. O transporte não faz parte da linha de base: o Python usava o binário do Antigravity, que contém pacotes da Interactions API, então nenhuma das opções reproduz o transporte de hoje. O que define o planejador clássico são os prompts, as ferramentas, os textos de resposta e os limites, e isso não muda.
- `store=false` é o padrão, porque o plano, a análise e, no modo experimental, trechos de música ficariam no servidor por até 55 dias. `store=true` fica como opção em Ajustes, com o prazo de retenção explicado na tela.
- O `generateContent` só é implementado se algum modelo do catálogo não responder pela Interactions API (o candidato é o `gemini-3.7-flash`). O corpo e as regras dele continuam descritos no Componente 5. O `gemini-3.7-flash` respondeu pela Interactions API, confirmado em 29/11 pela 23.3, e o `generateContent` não foi implementado.
- O loop é nosso em qualquer transporte: orçamentos, critério de parada, execução local das ferramentas e registro de cada passo ficam no Swift. Os passos do modelo voltam sem alteração quando o histórico é do cliente, porque as assinaturas de pensamento são obrigatórias no function calling dos modelos Gemini 3 e 4.
- Ferramentas do planejador clássico iguais às do Python: `obter_schema_plano()` e `registrar_plano(plano_json: string)`. O parâmetro em string evita as limitações do campo `parameters`, que aceita um subconjunto do OpenAPI e rejeita `additionalProperties` e enums numéricos, e mantém o protocolo de erros que o LLM já conhece.
- Escolha de ferramenta automática (o modo `AUTO` do `generateContent`). Forçar uma chamada em toda resposta faria o loop nunca terminar. Limites do clássico: 8 chamadas de modelo e 12 de ferramenta, como o `BudgetConfig` atual. O v2 tem orçamento próprio (Componente 11).
- O nível de raciocínio é sempre validado contra os níveis que o modelo aceita.

**D13. Separação: demucs.cpp com o BLAS do Accelerate. UVR não migra.**
- Modelo `htdemucs` com 4 stems e pesos ggml f16. A inferência é segmentada em paralelo, como o `threaded_inference.hpp` das cli-apps.
- Patches locais, registrados em `VENDOR.md`: (1) semente fixa para o deslocamento aleatório `rand() % max_shift` do `shift_inference`, para que a mesma música gere os mesmos stems; (2) cancelamento por exceção lançada do callback de progresso, que o `src/` não captura.
- Pesos baixados uma vez do dataset `Retrobear/demucs.cpp` no Hugging Face e conferidos por SHA-256 fixado no código. Como garantia, a Fase 1 gera os pesos localmente com `scripts/convert-pth-to-ggml.py` do demucs.cpp, usando a `.venv` atual (torch 2.15.0, demucs 4.1.0), antes que ela seja apagada.
- UVR/MDX-Net: hoje é opcional e o `audio-separator` não está instalado. Portá-lo exigiria ONNX Runtime ou uma conversão para Core ML. O caso de uso (vocal mais limpo e instrumental) fica coberto por "stems prontos": o usuário separa em outra ferramenta e importa `vocals.wav` + `instrumental.wav`. A harmonia sai por HPSS do instrumental, como em `Stems.carregar_harmonia`. O protocolo `Separador` continua, então um separador novo entra sem mexer no resto.

**D14. Análise: porta fiel do librosa 0.11.0 em C++.**
- Alternativas: o framework MusicUnderstanding do macOS 27 (usado no AutoMix; dá rhythm, key, loudness e structure, mas não dá acordes, baixo por compasso nem pYIN), Essentia e allin1.
- Motivo: todos os limiares de `analise.py` foram calibrados nos números do librosa (limiar de novidade, margem da terça de 0,03, percentis, 85% na desambiguação de oitava etc.).
- O MusicUnderstanding pode servir de verificação cruzada opcional de BPM e compassos nos testes locais.

**D15. Persistência em `~/Library`.**
- `~/Library/Application Support/RemixStudio/` guarda projetos e pesos, que não são caches baratos de refazer.
- `~/Library/Caches/RemixStudio/` guarda stems separados e análises, que podem ser recalculados.
- A chave da música é a mesma do Python (`_chave_cache`), para importar `.stems/htdemucs/*` sem separar de novo.

**D16. JSON no Swift: leitor e escritor próprios, compatíveis com o `json` do Python.**
- O leitor preserva inteiro e real como valores distintos (`8` não é `8.0`, como em `_eh_int`), guarda o lexema de inteiros que não cabem em Int64, aceita `NaN`, `Infinity` e `-Infinity`, faz a última chave duplicada vencer e produz as mensagens do `json.JSONDecodeError` (motivo, linha e coluna) que `registrar_plano` devolve ao LLM.
- O escritor reproduz `json.dumps(ensure_ascii=False, indent=2)` com a ordem de inserção das chaves e a representação de floats do Python.
- Motivo: `JSONSerialization` e `JSONDecoder` perdem a distinção entre inteiro e real e reordenam objetos, o que mudaria as mensagens de validação e os textos enviados ao LLM.

**D17. Quem grava arquivos de saída.**
- O C++ grava os WAV direto no caminho que o Swift indica: PCM de 24 bits para o remix e os stems do remix (como `sf.write(..., subtype="PCM_24")`), float32 para os stems da separação e PCM de 16 bits para a música de teste (o padrão do `sf.write`). A conversão float→int segue o libsndfile: multiplicação por 0x7FFF e arredondamento `lrint`.
- O Swift decodifica as entradas com AVFoundation direto dentro de um buffer do motor (`rm_audio_criar` + `rm_audio_canal_mutavel`), sem cópia intermediária.

**D18. Player: AVAudioPlayer.** Dois players (remix e original) que trocam mantendo a posição, forma de onda calculada com vDSP sobre o buffer do motor e marcos do render desenhados sobre ela. O AVAudioEngine não é necessário, porque não há mixagem em tempo real.

**D19. Música de teste: porta do gerador da GUI.** O app porta `web._gerar_musica_demo`, não `scripts/gerar_musica_teste.py`, porque os dois divergem: o script sorteia um ruído novo a cada caixa e chimbal, e a GUI reusa um único som de cada. As referências versionadas usam o gerador da GUI.

**D20. Empacotamento: `swift run RemixStudio`, como no AutoMix.** Um script opcional que monta e assina um `.app` só entra se os pedidos de acesso ao Keychain depois de cada rebuild incomodarem (R8).

**D21. Fixtures versionadas sem WAV.**
- Só a música sintética, os vetores de DSP e os corpora de planejamento entram no git, em `.npy`, `.json`, `.jsonl` e `.mid`. Isso elimina o conflito com a regra `*.wav` do `.gitignore`.
- As referências das músicas reais ficam em `.stems/referencias/`, que o `.gitignore` já ignora.
- Orçamento: até 2 MB por arquivo e 25 MB no total, conferido por um teste.
- Se um WAV versionado ficar necessário, entra uma negação restrita no `.gitignore`: `!macos/RemixStudio/Tests/Referencias/**/*.wav`.
- As skills são texto versionado em `Sources/RemixCore/Recursos/Skills/`. As sessões de A/B e os trechos igualados ficam em `~/Library/Application Support/RemixStudio/AB/`, fora do git, porque contêm áudio de músicas reais.

**D22. Paridade primeiro, qualidade em perfis e flags.**
- Contexto: o usuário escolheu portar fiel, com os problemas de hoje, e corrigir depois da paridade, com audição A/B. A triagem achou causas prováveis em várias etapas (análise, esticamento, render, master e planejamento), então cada correção precisa ser comparável sozinha.
- Alternativas: (A) um motor 2 inteiro, trocado de uma vez; (B) correções direto no código portado, sem chave; (C) perfil `v1` congelado e perfil `v2` igual ao `v1` mais flags independentes.
- Escolha: (C). Cada correção é uma `FlagDoMotor` com identificador, sintoma-alvo, etapas e buses que pode alterar e estado (`experimental`, `aprovada` ou `padrão do v2`). O perfil `v1` desliga todas e é o único usado nos testes de paridade. Uma flag só vira padrão do `v2` depois de passar no A/B (D27).
- Atualização de 01/12/2026 (R9, decisão do usuário): o app não tem público, então o perfil `v1` saiu e o motor tem um perfil só. O `opcoes_render.json` não aceita mais `perfil`, o `render.json` não o registra, e a interface só tem a lista de flags. A linha de base do A/B de cada flag é o render sem flags, que a Propriedade 27 prende às impressões do render de antes da Q2. Projetos, versões e renders gravados com `"perfil": "v1"` abrem sem migração: o render lido como o perfil único.
- Custo: o motor ganha ramos condicionais, e combinações de flags precisam de teste. A Propriedade 28 limita o efeito de cada flag aos buses declarados, e a fase Q5 testa as flags aprovadas juntas.

**D23. Formato do plano versionado, com campos novos opcionais.**
- Contexto: algumas correções precisam de uma decisão musical no plano (por exemplo, quem é o dono do grave numa seção ou como é o breque). O plano de hoje não tem versão, o validador ignora chaves desconhecidas e o schema enviado ao LLM usa `additionalProperties: false`.
- Alternativas: (A) mudar o significado dos campos atuais; (B) um formato novo e separado; (C) `"formato": 2` com campos opcionais cujo padrão reproduz o v1.
- Escolha: (C). Sem `formato`, o plano é v1. O escritor põe `"formato": 2` só quando algum campo v2 aparece. O perfil `v1` renderiza um plano formato 2 ignorando os campos novos e emite um aviso que lista cada um, para que o mesmo plano possa ir ao A/B entre motores. Os planos de `exemplos/` e os da GUI continuam decodificando e validando igual (Propriedade 29).
- Atualização de 01/12/2026 (R9, decisão do usuário): o formato 2 é o padrão. Um plano sem `formato` já é do formato 2; os planos de antes não têm campo do formato 2, então validam e decodificam igual. O escritor segue pondo `"formato": 2` só quando algum campo do formato 2 aparece. Sem o perfil `v1`, o motor honra cada campo só com a flag dele ligada; sem ela, ignora o campo e avisa "Campos do formato 2 ignorados sem a flag <id>: …", para que o mesmo plano possa ir ao A/B entre o render sem flags e o render com a flag.
- Um campo só entra no formato junto da flag que o usa, na fase de qualidade daquela flag. Os candidatos de hoje são `secoes[].breque` e `secoes[].grave` (Modelo 9). As flags que não precisam de decisão musical (por exemplo, o master) não mudam o formato.

**D24. Skills no formato Agent Skills (`SKILL.md`), carregadas sob demanda.**
- Contexto: o `PROMPT_SISTEMA` atual tem cerca de 40 linhas com formato, receitas de estilo e boas práticas misturados. O LLM não tem outra fonte de conhecimento de produção, e o loop de crítica atual só mede loudness e balanço voz/base.
- Alternativas: (A) um prompt de sistema maior; (B) skills num formato próprio em JSON; (C) skills no formato aberto Agent Skills: um diretório por skill com `SKILL.md` (frontmatter YAML com `name` e `description`, corpo em Markdown), `references/` e exemplos, com revelação progressiva (o catálogo vai na instrução de sistema e o corpo só é carregado quando o modelo pede).
- Escolha: (C). É o formato que o `localharness` do Antigravity lê, o que deixa a porta aberta para outros executores, mas o carregamento é nosso: a ferramenta `carregar_skill` devolve o corpo ou uma referência. O conteúdo segue a política de evidência (D28), e a versão de cada skill usada fica registrada na versão do plano.
- Custo: o conteúdo precisa ser escrito e conferido nas fontes primárias, o que é trabalho de pesquisa (tarefa da fase Q4). O catálogo ocupa tokens em toda requisição, então tem orçamento e teste (Propriedade 31).

**D25. Ferramentas do LLM v2 são determinísticas e locais.**
- Contexto: o LLM não ouve e hoje só recebe o resumo da análise, que mostra baixo e acordes só dos 8 primeiros compassos de cada seção e nenhuma medida de confiança. A triagem achou três casos que esse resumo esconde: o tom empatado em "Guess", a nota do baixo divergente em cerca de metade dos compassos dos drops e a grade sem trava no fim de "Hot & Sexy".
- Escolha: ferramentas em Swift que leem a análise, os detalhes da análise (`rm_detalhar_analise`) e o motor (Componente 11). O lint aponta e explica, mas não bloqueia; o que bloqueia continua sendo a validação. O verificador decide os portões depois do render. O planejador clássico não ganha nada disso, para continuar sendo a linha de base.
- Alternativa descartada: deixar o LLM ajustar parâmetros internos do motor. O plano deixaria de ser a fonte única do resultado, e o A/B ficaria impossível de interpretar.

**D26. Áudio para o LLM: experimental, curto e nunca usado como verdade.**
- Fatos: os modelos Gemini 3 em diante aceitam áudio na resposta de função nas duas APIs, e também aceitam áudio como entrada comum do usuário, no histórico (a página de áudio da documentação mostra exemplos com `gemini-4-hydrogen`; a lista por modelo é conferida na Fase 5). O áudio vira um canal só e é reamostrado, e cada segundo custa 32 tokens. O modelo não percebe estéreo nem detalhe fino de agudos, e a reamostragem impede julgar o nível real, que é parte dos sintomas.
- Escolha: a ferramenta `ouvir_previa`, desligada por padrão. Quando ligada em Ajustes, ela manda um trecho curto da última prévia junto com o que se espera ouvir nele. O veredito do modelo vai para o registro da sessão e para o painel de diagnóstico, mas nenhum portão nem reparo depende dele (Propriedade 36). O resumo do A/B acompanha quanto esses vereditos concordam com o ouvinte. Se a concordância não aparecer, a ferramenta sai.
- Custo e privacidade: trechos de música vão para o Google. Com `store=false` (padrão, D12), nada fica guardado no servidor além do que os termos da API preveem.

**D27. A/B cego para um único ouvinte.**
- Contexto: o critério de qualidade é o ouvido do usuário. As métricas objetivas padrão falham como medida única de qualidade de mixagem (material, Seção 4.5.2). O MUSHRA prevê vários ouvintes, triagem de ouvintes e uma referência, e aqui há um ouvinte e nenhuma referência.
- Escolha: dois testes no app. Para aprovar a paridade, ABX: o ouvinte diz se X é A ou B, e "soa igual" quando ele não acerta acima do acaso. Para aprovar uma correção, preferência pareada repetida, com loudness igualada, ordem e lados sorteados, rótulos ocultos, ensaios de controle com o mesmo estímulo dos dois lados e nota por sintoma. A estatística é a binomial exata sobre os ensaios desse ouvinte, sem generalizar para outras pessoas (Algoritmo 11).
- Custo: com poucos ensaios só diferenças grandes aparecem, e "não distinguiu" no ABX não prova igualdade. Por isso a paridade continua exigindo as tolerâncias numéricas, e uma correção sutil pode precisar de mais repetições.

**D28. Política de evidência.**
- Os níveis são os do material (Seção 5): `empírico validado`, `formalizado matematicamente`, `consenso de manuais oficiais [A]` e `heurística [B/C] a testar por audição A/B`. O design acrescenta uma segunda marca, a transferência: `direta` quando o fenômeno é o mesmo do estudo (por exemplo, a definição de Short-term) e `a validar` quando o estudo é de outro contexto (transição entre duas faixas, mixagem multipista, loops gerados).
- Todo número que vira limiar ou regra, no motor, no lint ou numa skill, é `calibrável` e mora em `Recursos/Skills/limiares.json`, com origem e data, salvo quando a fonte valida aquele uso específico. Hoje nenhum limiar novo cumpre essa condição.
- Uma skill só afirma algo como fato quando a fonte está marcada como `conferida` em `FONTES.md`, isto é, alguém abriu a fonte primária e anotou página, tabela ou figura. O material tem números que precisam dessa conferência antes de virar texto de skill. Exemplo: o "F(1,55, 1,47)" atribuído a Solberg & Dibben (N = 24, três seções). Com a correção de Greenhouse-Geisser, o segundo grau de liberdade seria perto de 23 × 1,55 ≈ 35,7, e não 1,47 (cálculo do design). O resumo oficial do artigo confirma só o resultado qualitativo: o drop teve resposta de condutância da pele maior que as outras seções da rotina. Conferido na R14 (`FONTES.md`, F36): o "F(1.55, 1.47)" está impresso assim no artigo (p. 381), e o ηp² = 0,197 publicado só bate com N = 24, com (2, 46) ou (1,55, 35,7) graus de liberdade; o 1,47 é erro de impressão do artigo, e as skills usam só o resultado qualitativo.
- Custo: a conferência das fontes vira uma tarefa explícita da fase Q4, antes de qualquer skill sair do rascunho.

**D29. A remoção do Python fica logo depois da paridade.**
- Alternativas: (A) remover depois da Fase 6 e das aprovações por ABX, como no plano original; (B) esperar o fim das fases de qualidade.
- Escolha: (A). Depois da paridade, o render nativo sem flags é a linha de base de qualquer música nova, e as fases de qualidade comparam cada flag contra ele, sem precisar do Python. As referências e os WAV do Python ficam em `.stems/referencias/`, e a tag `python-referencia` permite recriar a `.venv` pelo `uv.lock` se faltar algum intermediário. Os scripts da triagem de 28/11 entram na captura da Fase 1, para que os números deles fiquem guardados como referência local.
- Custo: experimentos rápidos em Python, como a triagem de 28/11, deixam de existir sem voltar à tag. Depois da Fase 7, eles são feitos com o motor nativo e as flags.
- Ordem de execução (decisão do usuário em 2026-11-29, às 16:50): a Q1 e a Q2 vêm antes da Fase 7, logo depois do checkpoint 24 e das tarefas 25.1 a 25.8, sem esperar o checkpoint 26; a Fase 7 vem depois da Q2, da 25.9 e do 26, e a Q3 a Q5 vêm depois dela. A escolha (A) continua valendo para o que a remoção exige; só a posição dela no plano mudou. O `tasks.md` registra a ordem na nota "Ordem de execução" e no grafo de dependências. Os requisitos não mudam.

## Qualidade: triagem dos remixes atuais

### Material e método

- Material: os dois últimos jobs da GUI, em `.stems/gui/jobs/`, ambos de 27/11, funk de baile a 120 BPM com `kit: funk` e 84 compassos. O job `5be1a1ff214444f2` é "Guess" (Charli XCX, 130 BPM, análise em cache) e passou pelo loop de revisão. O job `e1358f4eed6c4985` é "Hot & Sexy" (Zara Larsson, 125 BPM, Fá# menor); a análise dele não estava em cache e foi refeita em `/tmp` com o mesmo código.
- Como a música de cada job foi descoberta: as justificativas dos planos citam seções de alta energia que batem com cada análise, e um render curto de cada plano com os stems da música correspondente correlaciona 0,997 ("Guess", `build_1` e `drop_1`) e 0,999 ("Hot & Sexy", `breque_1` e `drop_2`) com o trecho do `remix.wav` salvo.
- Método: scripts em `/tmp/kiro-triagem`, rodando com a `.venv` atual, só de leitura sobre o repositório e `.stems/`. Os renders foram curtos (16 e 20 compassos) e gravados em `/tmp`. O Gemini não foi chamado, a separação não rodou e o `.env` não foi lido.
- Marcação: **medido** quer dizer número tirado dos arquivos nesta triagem. **Hipótese** quer dizer mecanismo plausível, com o código que o produz e a forma de medir, ainda sem medição. Medidas feitas com uma ferramenta independente (por exemplo, pYIN sobre o stem de baixo) não são verdade absoluta: stems separados têm vazamento.

### O que foi medido

| Grupo | "Guess" (`5be1…`) | "Hot & Sexy" (`e135…`) |
|---|---|---|
| Loudness integrada, pico de amostra, true peak (sobreamostragem 4× por polifásico do SciPy) | −8,87 LUFS, −1,00 dBFS, −0,76 dBTP | −8,87 LUFS, −1,00 dBFS, −0,76 dBTP |
| PLR e LRA (EBU Tech 3342, remix inteiro) | 8,1 dB e 2,2 LU | 8,1 dB e 4,9 LU |
| LUFS integrado por seção | builds −7,71 e −8,18; drops −8,62, −8,47 e −8,27; break −8,93; breque −9,59 | build −8,07; breques −7,75 e −8,26; drops −8,38, −8,52 e −8,34; break −9,10 |
| Fim do build (2 últimos compassos sem o último tempo) contra os 4 primeiros compassos do drop | drop 1,0 LU mais baixo em 2 de 3 transições | drop 1,2 e 1,4 LU mais baixo em 2 de 3 |
| Grave abaixo de 120 Hz no mesmo par de janelas | sobe 7 a 22 dB no drop | sobe 2 a 49 dB no drop |
| Sub (20–60 Hz) no break contra os drops | −55,6 dB contra −16,7 a −20,9 dB | −52,4 dB contra −17,6 a −19,3 dB |
| Limiter no render curto do primeiro drop medido: redução de ganho p50, p95 e máxima | 0,2, 2,8 e 7,5 dB, com pico de +6,4 dBFS na entrada | 0,2, 1,9 e 4,2 dB, com pico de +3,2 dBFS na entrada |
| Fração do pico de entrada do limiter que vem do grave (< 120 Hz) | 0,35 | 0,67 |
| RMS abaixo de 120 Hz: kick, 808 e soma | −21,8, −13,8 e −13,0 dB | −21,7, −14,6 e −13,5 dB |
| Janelas de 10 ms com kick e 808 ativos juntos (cada um a até 10 dB do próprio máximo) | 24% | 24% |
| Voz contra o resto em 1,6–4 kHz, por compasso do drop (mediana e faixa) | +2,8 dB (−1,6 a +5,6) | +4,3 dB (+2,1 a +7,7) |
| Bus vocal no render curto (LUFS) | −7,7 no build e −9,6 no drop | −10,0 no breque e −11,4 no drop |
| Grade: atraso da caixa e do chimbal em relação à grade, por bloco de 8 compassos | de −7 a +4 ms (deriva de cerca de 11 ms) | de −7 a +11 ms até o compasso 79 (cerca de 18 ms); nos compassos 80–97 a trava cai (contraste 1,3–1,5 contra 3–8 no resto) |
| Força dos ataques graves por tempo do compasso (1, 2, 3, 4) | 1,0, 0,84, 0,89, 0,90 | 1,0, 0,90, 0,89, 0,78 |
| Tom (correlação de Krumhansl sobre harmonia e baixo) | Dó maior 0,607 contra Dó menor 0,601; Dó# é a segunda classe mais forte | Fá# menor 0,594 contra 0,366 do segundo |
| Afinação de referência (desvio de A440) | −0,4 a +2 cents | +4,2 a +4,8 cents |
| Nota do 808 nos drops igual ao pYIN do stem de baixo | 45% de 40 compassos | 48% de 48 compassos (21% sem pYIN) |
| 808 a meio tom da classe mais forte da voz, por compasso | 5% | 15% |
| Esticamento por compasso: queda mediana do envelope da voz a ±6 ms das emendas, contra esticar a seção inteira | −6,8 contra −6,7 dB (11 emendas, S4) | −8,3 contra −2,1 dB (15 emendas, S2) |
| Opções de transiente do vocal no motor R3 | sem efeito (saída idêntica) | sem efeito (saída idêntica) |
| Tempo do render curto em Python (informativo) | 3,7 s para 16 compassos | 4,2 s para 20 compassos |

Medido nos planos:
- "Guess": seções de `[8, 8, 4, 12, 8, 4, 16, 4, 12, 8]` compassos, 5 fora de múltiplos de 8. Os três builds empilham `filtro_fechando`, `riser`, `sirene` e `pausa_antes_do_drop` (um deles com `rolo_de_caixa`). `harmonia_original` aparece em 8 de 10 seções, inclusive builds e break. O 808 segue o baixo original nos drops com volume 1,45, 1,5 e 1,5. O padrão do kick é igual ao do 808 em 5 seções. A fonte S4 aparece em 4 seções. O `build_1` combina rolo de kick em semicolcheias com `pausa_antes_do_drop`. O plano corrige o tom para Dó menor.
- "Hot & Sexy": seções de `[8, 8, 16, 8, 4, 16, 4, 12, 8]` compassos, 3 fora de múltiplos de 8. Builds e breques com o mesmo empilhamento. `harmonia_original` em 7 de 9 seções. 808 de 1,1 a 1,3. Kick igual ao 808 em 2 seções. A fonte S5 aparece em 2 seções.
- O schema e a validação aceitam tudo isso, e o prompt do funk pede o 808 no padrão do kick. O LLM não recebe nenhum sinal contrário.

### Diagnóstico por sintoma

Cada tabela traz as hipóteses do sintoma, o código Python que as produz, a situação, a forma de medir no app e onde a correção fica no motor nativo. As flags estão no Componente 12, as regras de lint no Componente 11 e as skills no Componente 10.

#### Sintoma 1: vocal fora do tempo da batida

Etapas candidatas: análise (grade), esticamento, render (swing e cortes), master (bombeamento) e planejamento (groove).

| Hipótese | Código Python | Situação | Como medir | Correção (v2) |
|---|---|---|---|---|
| A grade usa um período e uma fase para a música inteira e deriva ou perde a trava em trechos | `analise._grade_de_semicolcheias`, `analise._semicolcheia_do_um` | Medido: deriva de cerca de 11 ms ("Guess") e 18 ms ("Hot & Sexy"); "Hot & Sexy" perde a trava nos compassos 80–97, onde está S6, a fonte do `drop_3`. Nenhum erro de colcheia ou de tempo inteiro | Contraste e atraso da grade por bloco de 8 compassos, com envelope de ataque no domínio do tempo | `F-GRADE-LOCAL`: fase refinada por bloco onde a trava cai, e confiança exposta ao LLM |
| O swing atrasa só as partes novas; a voz esticada continua reta | `render._Grade.passo` | Hipótese. Os planos usam 0,06 e 0,12, ou 7,5 e 15 ms a 120 BPM (cálculo) | Ataques da voz renderizada contra a grade nova, com e sem swing; A/B com swing 0 | `F-SWING-VOCAL` e regra de lint para swing com voz reta |
| O limiter, guiado pelo grave, abaixa tudo a cada kick e 808 e "puxa" a voz | `render.Renderizador._masterizar` | Medido: redução de até 7,5 dB, com 35% a 67% do pico vindo do grave. O efeito no tempo percebido é hipótese | Redução de ganho por tempo do compasso | `F-MASTER-DINAMICO` |
| Groove do tamborzão (3-3-4-3-3) sobre fraseado pop reto | `planejamento/llm.PROMPT_SISTEMA` (receita de funk) | Hipótese | A/B entre padrões | Skill `tempo-e-groove` |
| "1" ambíguo deslocando a frase (README) | `analise._semicolcheia_do_um` | Medido nestas duas músicas: o grave mais forte cai no tempo 1. Descartada para elas | Força dos ataques graves por tempo | Confiança do "1" nos detalhes da análise |

#### Sintoma 2: desafinado

Etapas candidatas: análise (tom, acordes e baixo), planejamento (`tom` e graus), render (808 `seguir_original`, sintes e chops) e esticamento (afinação dos chops).

| Hipótese | Código Python | Situação | Como medir | Correção (v2) |
|---|---|---|---|---|
| A nota do baixo por compasso erra quinta ou meio tom: o croma começa em Mi1 (41,2 Hz), e um baixo em Dó1 (32,7 Hz) fica abaixo do primeiro bin, deixando o terceiro harmônico vencer | `analise._notas_do_baixo` | Medido em parte: o 808 bate com o pYIN do stem de baixo em 45% e 48% dos compassos dos drops; em S7 de "Guess", a análise diz Sol onde o pYIN diz Dó em 11 de 16 compassos. O mecanismo do harmônico é hipótese | Segundo estimador de fundamental no stem de baixo e concordância por compasso | `F-BAIXO-ROBUSTO`: fundamental com teste de série harmônica e confiança; o 808 recua para tônica ou quinta quando a confiança é baixa |
| O 808 alto e saturado amplifica qualquer nota errada | `sintese.nota_808` (tanh com drive 3,5), `render._pegada_de_funk` (Distortion de 6 dB) | Medido: o 808 fica cerca de 8 dB acima do kick abaixo de 120 Hz | Choque por compasso entre o 808 e a voz | Regra de lint para volume alto com baixo de baixa confiança |
| Tom ambíguo, corrigido pelo LLM sem evidência | `analise._estimar_tonalidade`; campo `tom` do plano | Medido: "Guess" empata Dó maior e Dó menor (0,607 contra 0,601), com Dó# forte; o plano escolheu Dó menor. O efeito nos chops e graus é hipótese | Margem do tom e classes presentes na voz e na harmonia | `F-TOM-CONFIANCA` e regra de lint para `tom` com margem baixa |
| Acordes alternando maior e menor em compassos vizinhos | `analise._acordes` (`MARGEM_DA_TERCA`) | Medido no resumo de "Hot & Sexy" (Fá# e Fá#m vizinhos em S3); os planos usam `voicing: "5"`, o que limita o dano | Choque por compasso das camadas de acordes | Skill `harmonia-e-afinacao` |
| Afinação de referência fora de A440, com síntese sempre em A440 | `analise` (o `chroma_cqt` estima a afinação e descarta) | Medido: menos de 5 cents nas duas. Descartada para estas músicas | Afinação de referência nos detalhes da análise | `F-AFINACAO-REFERENCIA`, barata, entra se outra música precisar |
| Chops afinados até ±12 semitons a partir de uma nota medida com erro | `chops.BancoDeSilabas.tocar` | Hipótese | Ajuste de afinação de cada chop e choque por compasso | `F-CHOPS-LIMITE` |

#### Sintoma 3: grave embolado ou distorcido

Etapas candidatas: render (síntese do kick e do 808, pegada de funk, sidechain), master e planejamento (padrões iguais e volumes altos).

| Hipótese | Código Python | Situação | Como medir | Correção (v2) |
|---|---|---|---|---|
| Kick e 808 no mesmo padrão e sem exclusão mútua: no kit funk o 808 não passa pelo sidechain | `render.Renderizador.renderizar_com_buses` (o ramo funk chama `_pegada_de_funk` no lugar de `_sidechain`); `PROMPT_SISTEMA` pede o 808 no padrão do kick | Medido: kick e 808 juntos em 24% das janelas; a soma abaixo de 120 Hz fica só 0,8 a 1,1 dB acima do 808 sozinho, ou seja, o kick some no grave | Dono do grave por janela e soma contra componentes | `F-GRAVE-DUCK` e campo v2 `secoes[].grave` |
| Saturação em cascata no sub: tanh na nota, Distortion no bus, compressor e limiter no master | `sintese.nota_808`, `render._pegada_de_funk`, `render._masterizar` | Hipótese (intermodulação não medida) | Distorção e intermodulação com sinais de teste no grave | `F-GRAVE-SAT-MULTIBANDA`: saturação só acima do crossover, em paralelo |
| O limiter trabalha em cima do grave | `render._masterizar` | Medido: até 7,5 dB de redução, pico de entrada de +6,4 dBFS, grave com 35% a 67% do pico | Redução de ganho por banda | `F-MASTER-DINAMICO` |
| A normalização por LUFS subestima o sub, porque o filtro K atenua graves, e o sub sobra depois do ganho | `render._masterizar`, `render._ganho_relativo` | Hipótese plausível (o filtro K atenua graves por construção) | Energia por banda antes e depois da normalização | `F-MASTER-DINAMICO` |

#### Sintoma 4: artefatos na voz (robótica, metálica ou picotada)

Etapas candidatas: separação, esticamento, render (cortes, stutter e chops), mix e master.

| Hipótese | Código Python | Situação | Como medir | Correção (v2) |
|---|---|---|---|---|
| Cada compasso é esticado sozinho e emendado com rampas lineares de 6 ms; as bordas de cada trecho processado afundam o envelope | `render.Renderizador._compasso_esticado`, `CROSSFADE`, `_aplicar_fades` | Medido: em "Hot & Sexy" a queda mediana nas emendas com voz foi −8,3 dB, contra −2,1 dB esticando a seção inteira; em "Guess", sem diferença. Não houve estalo | Queda do envelope nas emendas | `F-ESTICAR-CONTINUO`: uma passada do Rubber Band por região, com mapa de quadros-chave nos inícios de compasso, ou emenda de potência complementar ajustada à correlação |
| As opções por stem não têm efeito no R3 | `render._opcoes_time_stretch` | Medido: transiente e detector do vocal não mudam nada no R3; no R2 mudam | Diferença de saída por opção e motor | `F-ESTICAR-OPCOES`: escolher motor e opções por stem com A/B |
| Artefatos da separação aparecem quando a voz fica exposta (stutter, loop, break) e com o reverb quase seco do funk | `separacao.SeparadorDemucs`, `render.Renderizador._tratar_vocal` (`wet_level` 0,04 no funk) | Hipótese | Fração de voz exposta, SMR e A/B | Skill `voz-esticada-e-artefatos` e regra de lint |
| Chops com transposição grande, mesmo com formantes preservados | `chops.BancoDeSilabas.tocar` | Hipótese | Transposição de cada chop | `F-CHOPS-LIMITE` |
| O bombeamento do limiter modula a voz | `render._masterizar` | Medido: redução de até 7,5 dB; o efeito na voz é hipótese | Redução de ganho sobre trechos com voz | `F-MASTER-DINAMICO` |

#### Sintoma 5: arranjo repetitivo, sem tensão e com drop que não bate

Etapas candidatas: planejamento (LLM e prompt), validação e schema, render (efeitos), master e crítica.

| Hipótese | Código Python | Situação | Como medir | Correção (v2) |
|---|---|---|---|---|
| O LLM empilha os mesmos efeitos em todo build e repete fontes | prompt e loop de `planejamento/antigravity.py` | Medido nos planos | Distância entre os conjuntos de efeitos e padrões dos builds; contagem de fontes | Lint e skill `tensao-e-drop` |
| Seções de 4 e 12 compassos | `validacao._validar_secao` e `schema` (aceitam múltiplos de 4) | Medido: 5 e 3 seções fora de múltiplos de 8 | Contagem | Lint e skill `forma-e-fraseado` |
| O master iguala a loudness das seções: builds tão altos ou mais altos que os drops | `render._masterizar`, `render._aplicar_efeitos` (riser, sirene e filtro no build) | Medido: em 4 de 6 transições o fim do build fica 1,0 a 1,4 LU acima do começo do drop, apesar do grave subir; LRA de 2,2 e 4,9 LU | Salto de Momentary e Short-term, fluxo espectral e grave no downbeat do drop | `F-MASTER-DINAMICO`; métrica de impacto no verificador |
| Rolo de kick em semicolcheias e `pausa_antes_do_drop` no mesmo build | `render._programar_bateria`, `render._aplicar_efeitos` | Medido no `build_1` de "Guess" | Regra sobre o plano | Lint |
| A crítica só compara a loudness de drop e break, e a revisão "reforçou" os drops com mais camadas | `critica.analisar_render` | Medido no código e na justificativa do plano revisado | Métricas v2 no verificador | Verificador (Componente 12) |
| Nada no schema nem na validação aponta esses padrões | `validacao.py`, `planejamento/schema.py` | Medido no código | Não se aplica | Lint, que avisa sem bloquear |

#### Sintoma 6: mixagem com voz sumida, tudo alto ou sem espaço

Etapas candidatas: render (ganhos relativos e camadas), master e planejamento (`harmonia_original` em todo lugar e volumes).

| Hipótese | Código Python | Situação | Como medir | Correção (v2) |
|---|---|---|---|---|
| O ganho da voz é um só para o remix inteiro, calculado por LUFS integrado contra a música inteira | `render.Renderizador.renderizar_com_buses` (`_ganho_relativo` com `VOCAL_RELATIVO_LUFS`) | Medido: no render curto de "Guess", o bus vocal fica em −7,7 LUFS no build e −9,6 no drop | Voz menos música por seção, em Short-term | `F-VOZ-POR-SECAO` |
| A faixa de presença da voz disputa com sintes, efeitos, harmonia e chops | `render._tratar_sintes`, `render._aplicar_efeitos` | Medido: voz só +2,8 e +4,3 dB acima do resto em 1,6–4 kHz (medianas nos drops) | SMR por compasso | `F-VOZ-POR-SECAO`, com desmascaramento dinâmico das camadas novas |
| O master espreme tudo: alvo de −8 LUFS no funk, limiter e uma segunda passada de compensação de até +4 dB | `render._masterizar`, `LUFS_ALVO` | Medido: PLR de 8,1 dB, LRA de 2,2 e 4,9 LU, toda seção encosta no teto; true peak de −0,76 dBTP, 0,24 dB acima do teto pedido (o detector do limiter é outro) | Redução de ganho, PLR, LRA (só com ≥ 1 min) e true peak | `F-MASTER-DINAMICO` |
| `harmonia_original` como cama em quase todas as seções, inclusive build e break | campo do plano; `PROMPT_SISTEMA` recomenda usar "quando o vocal estiver cantando sobre uma base cheia" | Medido: 8 de 10 e 7 de 9 seções | Contagem e SMR | Lint e skill `espaco-da-voz` |
| No funk, a voz fica no mesmo nível da música (`VOCAL_RELATIVO_LUFS["funk"] = 0.0`); o "1 LU acima" do README vale só para o house | `render.VOCAL_RELATIVO_LUFS` | Medido no código | Voz menos música por seção | `F-VOZ-POR-SECAO`, alvo calibrável por A/B |

### O que a triagem não respondeu

- Quanto de cada sintoma vem do LLM e quanto vem do motor. Separar isso exige renders A/B do mesmo plano com uma flag por vez (fase Q1 em diante) e o planejador v2 contra o clássico.
- Se a separação do htdemucs contribui para a voz "metálica". A triagem não comparou stems de outros separadores.
- O efeito perceptivo de cada número medido. Todos os números acima descrevem o áudio; só o A/B diz se uma mudança neles soa melhor.

## Qualidade: ciência aplicada ao remix-llm

O material (#[[file:docs/2026-11-23-transicoes-criativas-ciencia-manuais.md]]) trata de transições entre duas faixas num set de DJ. Aqui a unidade é uma música só: as seções do remix (intro, build, drop, break, outro), as fronteiras entre elas e as camadas novas tocadas sobre a voz e a harmonia da original. A coluna "Nível" usa os níveis da matriz do material (Seção 5). A coluna "Transferência" diz se o estudo trata do mesmo fenômeno (`direta`) ou de outro contexto (`a validar`). A coluna "Efeito" diz se o item muda o comportamento do motor no perfil `v2` ou fica só na medição, no lint e nas skills.

| Tema | O que o material diz | Nível | Transferência | Tradução para o remix-llm | Efeito |
|---|---|---|---|---|---|
| Fraseado em 8, 16 e 32 compassos | No corpus Raveform, os segmentos de faixas EDM se concentram em 16, 32, 8 e 24 compassos (§4.1.4); a pedagogia de DJ estrutura a pista em frases de 8 a 32 compassos (§3.2) | Empírico validado (descritivo) e [B] | A validar: descreve faixas, não testa preferência | Seções do remix em 8, 16 ou 32 compassos (24 aceitável); 4 compassos só para breques e viradas | Lint e skill `forma-e-fraseado` |
| Rotina build → respiro → drop | Cerca de 7 compassos de intensificação, 1 de rarefação e o drop com o retorno de kick e baixo (Smith 2021, §4.2.3); a rotina nativa eleva condutância da pele e ativação pré-frontal (Solberg & Dibben 2019; Turrell et al. 2021, §4.2.2) | Empírico validado para a rotina dentro de faixas EDM; a coreografia montada entre seções é heurística [B/C] (§5) | A validar | Build com um recurso dominante que cresce e uma rarefação curta no fim; drop com kick e grave voltando juntos no downbeat | Skill `tensao-e-drop`, lint e `F-BREQUE-COM-CAUDA` |
| Drop sustentado | A tensão só cai 2 a 3 s depois do drop; com um build de 12 a 16 s e o drop cortado em 6 s, a tensão média passa a correlacionar negativamente com a valência (Turrell et al. 2025, §4.2.2) | Empírico validado (clipes EDM) | A validar | Drop pelo menos tão longo quanto o build anterior; "pelo menos 8 compassos" é inferência do material | Lint |
| Impacto medido do drop | A força percebida do drop acompanha o fluxo espectral, o brilho e a rugosidade, e não a clareza de batida (Turrell et al. 2021, §4.2.2) | Empírico validado | Direta para a medição | Métrica de impacto no downbeat: fluxo espectral, grave e Momentary antes e depois | Medição e verificador |
| Variedade entre builds | O material não tem estudo de variedade entre builds. Groove em EDM é puxado por excitação energética e regularidade, não por complexidade rítmica (Senn et al., §4.2.4) | Heurística | A validar | Cada build com um ou dois recursos dominantes, alternados entre builds; não repetir o mesmo conjunto de efeitos nem a mesma fonte em todos os drops | Lint e skill |
| Efeito de corte (insert) contra cauda depois do fader | Freios e cortes atuam antes do fader; delay e reverb ficam depois do fader e a cauda sobrevive ao corte (§3.1.1) | Consenso de manuais [A] | A validar | O breque pode manter uma cauda de eco ou reverb em médios e agudos em vez do silêncio total | `F-BREQUE-COM-CAUDA` e campo v2 `secoes[].breque` |
| Efeitos sem o sub-grave | Os botões FX Frequency mantêm o grave fora de eco, reverb, flanger e phaser (§3.1.2) | Consenso de manuais [A] | A validar | Saturação, reverb, delay, sirene e riser sem conteúdo abaixo de um crossover calibrável; saturação do 808 e da bateria só acima dele | `F-FX-SEM-SUB` e `F-GRAVE-SAT-MULTIBANDA` |
| Divisões em potências de 2 | Loops e rolls dos equipamentos dividem por 2 (§3.1.3); loops alinhados à batida e em potências de 2 reduzem a perplexidade na costura e melhoram a nota humana (LoopGen, §4.3.2) | [A] e empírico validado (loops gerados) | A validar | O stutter (4, 8 e 16 por compasso), `loop_compassos` (1, 2 e 4) e o `rolo_de_caixa` (4, 2, 1 e ½ semicolcheia) já obedecem | Propriedade de teste e regra de skill; sem mudança no motor |
| Costuras e emendas | Crossfade de potência complementar depende da correlação entre os sinais (Fink, Holters & Zölzer, §4.3.2); cortes de voz devem cair em silêncio (Sowula & Knees: −40 dBFS e 400 ms) | Formalizado e empírico validado | Direta para a emenda; a validar para os limiares | Emendas do esticamento e dos loops de voz com crossfade ajustado à correlação; os cortes já usam as pausas da voz (`_DetectorDePausas`, −24 dB relativos) | `F-ESTICAR-CONTINUO`; medição de queda nas emendas |
| Grave: exclusão mútua, saturação, sidechain | Um só dono do grave por vez nas técnicas de troca de faixa (§3.3); grave alto espalha mascaramento para cima (Ward 2017, §4.4.2) | [A]/[B] e formalizado | A validar | Kick e 808 não somam sub no mesmo instante: ducking, alternância ou dono por seção | `F-GRAVE-DUCK`, lint e skill `grave-808-e-kick` |
| Espaço da voz | Ótimo perceptivo com coeficiente de mascaramento 0,7 e SMR de 10 dB; 20 dB já piora (Vega & Janer 2010, multipista, N = 8); em mixagens humanas a voz fica 1,6 a 3,7 LU abaixo do mix total (Ward 2017) | Empírico validado | A validar: equalização multipista, não camadas novas sobre voz separada | Desmascaramento dinâmico das camadas novas em 1,6–4 kHz quando a voz está ativa; ganho da voz por seção | `F-VOZ-POR-SECAO`; SMR na medição |
| Choque harmônico entre a voz e as camadas novas | Vetores de intervalos tonais por batida vencem rugosidade e croma puro na compatibilidade de loops (Pérez-Fernández 2020); rugosidade ERB vence o "key match" global (Gebhardt et al. 2015) (§4.3.3, §4.4.4) | Empírico validado | A validar | Choque por compasso entre a voz (e a harmonia original) e as notas do 808, do baixo, dos sintes e dos chops | Medição, verificador e lint; no motor, só o recuo do 808 (`F-BAIXO-ROBUSTO`) |
| Ataques da voz na grade | Falhas percebidas quando tempo forte e fraco colidem (Ishizaki et al. 2009); grades de DnB com precisão de 1 ms (Vande Veire & De Bie 2018) (§4.1.6, §4.4.3) | Empírico validado | A validar | Deriva da grade por bloco, alinhamento dos ataques da voz renderizada à grade nova e swing contra voz reta | `F-GRADE-LOCAL`, `F-SWING-VOCAL` e medição |
| Momentary contra Short-term | Momentary usa janela de 0,4 s e Short-term de 3 s, ambas sem gate; o LRA não vale abaixo de 1 minuto (EBU Tech 3341 e 3342, §4.4.1) | Formalizado (norma) | Direta | O respiro pré-drop é medido em Momentary; a sustentação, em Short-term; o verificador não pune o respiro | Medição e verificador |
| Contraste do grave entre break e drop | No Raveform, a banda grave fica cerca de 9 dB mais baixa no breakdown que no drop (§4.1.4) | Empírico validado (descritivo) | A validar | Os remixes atuais já têm contraste de sub muito maior (cerca de −55 contra −17 dB), mas a loudness das seções fica igual; o problema medido é o master, não o grave | Medição; não vira regra |
| Master menos espremido | Fator de crista e LRA não correlacionam com vendas nem com preferência fora de clipping severo (Vickers 2010; Hjortkjær & Walther-Hansen 2014, só o resumo foi lido) (§4.2.4) | Empírico validado, como evidência contra uma regra universal | A validar | Não há base para um alvo de LRA ou PLR. O master v2 limita a redução de ganho e preserva as diferenças entre seções; o alvo de LUFS do funk sai do A/B | `F-MASTER-DINAMICO` |
| Ordem de entrada dos stems | A bateria é o stem mais intercambiável entre faixas (Stem-JEPA), e misturar na ordem bateria, baixo, harmonia e voz venceu 5 de 6 categorias MUSHRA (Yeh et al. 2026) (§4.3.3) | Empírico validado | A validar | No drop, a fundação rítmica entra primeiro; a bateria original pode conviver com o kit novo com passa-alta | Skill |
| Verificador pós-render com reparo | Um verificador determinístico sobre o áudio renderizado eliminou as falhas catastróficas de corte vocal (DJustify, §4.1.7) | Empírico validado | A validar | Verificador depois do render, com reparos determinísticos antes de chamar o LLM | Componente 12 |
| Métricas objetivas como nota | L1, MR-STFT, FAD, CLAP e MERT falham como medida única (§4.5.2) | Empírico validado | Direta | As métricas são portões de falha e diagnóstico; a decisão de qualidade é do A/B | Política (D28) |
| Protocolo perceptivo | MUSHRA e APE pressupõem vários ouvintes e referência (§4.5.1) | Formalizado (norma) | A validar para um ouvinte | ABX para paridade e preferência pareada repetida para qualidade | Componente 13 |

Conferências pendentes antes de qualquer número acima virar texto afirmativo de skill (D28):
- Todos os números da tabela vêm do material, que declara ter lido as fontes, mas o design não as abriu. Cada número usado numa skill precisa de uma entrada `conferida` em `FONTES.md`.
- O "F(1,55, 1,47)" de Solberg & Dibben tem graus de liberdade incompatíveis com N = 24 (ver D28).
- Várias fontes do material são de 2026 e têm só preprint (por exemplo, DJustify, Sequential Stem Blending, TimeCues). Elas entram como `só preprint` até a versão revisada sair.
- O material não cobre funk brasileiro nem as vertentes de house. As skills de gênero dependem de pesquisa própria.

## Components and Interfaces

### Componente 1: ABI C do motor (`remix_motor.h`)

**Purpose**: única porta entre o Swift e o C++. Expõe operações de alto nível (analisar, renderizar, separar, exportar MIDI, gravar WAV) e uma entrada de diagnóstico para os testes de fidelidade.

**Interface**:

```c
// remix_motor.h: fronteira C entre o RemixCore (Swift) e o RemixMotor (C++20).
// Nenhuma exceção atravessa esta fronteira. Todo handle tem uma função *_destruir.
// Dados estruturados trafegam como JSON UTF-8 nos formatos da seção "Data Models".
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct RMMotor RMMotor;    // pool de threads e cache de compassos esticados
typedef struct RMJob RMJob;        // progresso e cancelamento de uma operação
typedef struct RMAudio RMAudio;    // áudio float32 planar, imutável depois de selado
typedef struct RMTexto RMTexto;    // string UTF-8 alocada pelo motor
typedef struct RMRender RMRender;  // master, buses e render.json

typedef enum RMStatus {
    RM_OK = 0,
    RM_CANCELADO = 1,
    RM_ERRO_ENTRADA = 2,   // argumento ou JSON inválido (não deveria passar pela validação do Swift)
    RM_ERRO_ANALISE = 3,   // equivale ao AnaliseError do Python
    RM_ERRO_ARQUIVO = 4,   // pesos, WAV ou MIDI
    RM_ERRO_MEMORIA = 5,   // std::bad_alloc
    RM_ERRO_INTERNO = 6    // qualquer outra exceção
} RMStatus;

typedef void (*RMProgresso)(void *contexto, double fracao, const char *etapa_utf8);

// Motor e jobs
RMMotor *rm_motor_criar(const char *config_json);  // {"threads": 7, "cache_compassos_mb": 1024}
void rm_motor_destruir(RMMotor *motor);
RMJob *rm_job_criar(RMProgresso progresso, void *contexto);
void rm_job_cancelar(RMJob *job);                  // qualquer thread, idempotente
void rm_job_destruir(RMJob *job);

// Texto
const char *rm_texto_utf8(const RMTexto *texto);
void rm_texto_destruir(RMTexto *texto);

// Áudio: o motor é dono da memória
RMAudio *rm_audio_criar(int32_t canais, int64_t amostras, double taxa);  // zerado
float *rm_audio_canal_mutavel(RMAudio *audio, int32_t canal);           // só antes de selar
void rm_audio_selar(RMAudio *audio);
int32_t rm_audio_canais(const RMAudio *audio);
int64_t rm_audio_amostras(const RMAudio *audio);
double rm_audio_taxa(const RMAudio *audio);
const float *rm_audio_canal(const RMAudio *audio, int32_t canal);
void rm_audio_destruir(RMAudio *audio);
// soxr HQ como o soxr_hq do librosa. canais = 1: média dos canais (to_mono);
// canais = 2: estéreo (mono duplicado, acima de 2 fica com os dois primeiros), como Stems.carregar.
RMStatus rm_audio_converter(RMJob *job, const RMAudio *entrada, double taxa, int32_t canais,
                            RMAudio **saida, RMTexto **erro);
RMStatus rm_audio_gravar_wav(const RMAudio *audio, const char *caminho, int32_t bits,  // 16, 24 ou 32 (float)
                             RMTexto **erro);

// Análise e harmonia
typedef struct RMEntradaAnalise {
    const RMAudio *mix;       // obrigatório, qualquer taxa
    const RMAudio *vocal;     // opcional
    const RMAudio *base;      // opcional: bass ou instrumental
    const RMAudio *harmonia;  // opcional: other ou instrumental
} RMEntradaAnalise;
RMStatus rm_analisar(RMMotor *motor, RMJob *job, const RMEntradaAnalise *entrada,
                     RMTexto **analise_json, RMTexto **erro);
RMStatus rm_harmonia_do_instrumental(RMMotor *motor, RMJob *job, const RMAudio *instrumental,
                                     RMAudio **harmonia, RMTexto **erro);  // HPSS com margem 4 por canal

// Render, métricas e MIDI
typedef struct RMStemsDoRender {
    const RMAudio *vocal;       // obrigatório, 44.100 Hz, estéreo
    const RMAudio *bateria;     // opcional
    const RMAudio *harmonia;    // opcional
    const RMAudio *samples[4];  // kick, clap, hat, perc (opcionais, já a 44.100 Hz)
} RMStemsDoRender;
RMStatus rm_renderizar(RMMotor *motor, RMJob *job, const char *analise_json, const char *plano_json,
                       const RMStemsDoRender *stems, const char *opcoes_json,
                       RMRender **render, RMTexto **erro);
const char *rm_render_json(const RMRender *render);                     // render.json
const RMAudio *rm_render_master(const RMRender *render);
const RMAudio *rm_render_bus(const RMRender *render, const char *nome);  // NULL se ausente
void rm_render_destruir(RMRender *render);
// ABI 6 (tarefa 36.11): opcoes_json (NULL ou "" = {}) com as mesmas "flags" do render e "detalhes"; sem flags, o MIDI de sempre
RMStatus rm_exportar_midi(const char *analise_json, const char *plano_json, const char *opcoes_json,
                          const char *caminho, RMTexto **erro);

// Separação e música de teste. Ordem dos stems: drums, bass, other, vocals.
RMStatus rm_separar(RMMotor *motor, RMJob *job, const char *caminho_pesos, const RMAudio *mix,
                    RMAudio *stems[4], RMTexto **erro);
RMStatus rm_gerar_musica_teste(RMJob *job, RMAudio **mix, RMAudio *stems[4], RMTexto **erro);

// Diagnóstico: chama uma primitiva interna pelo nome (só os testes de fidelidade usam)
RMStatus rm_diagnostico(RMMotor *motor, const char *primitiva, const char *parametros_json,
                        const RMAudio *entrada, RMTexto **saida_json, RMAudio **saida_audio,
                        RMTexto **erro);

// Fases de qualidade (D22). Não alteram o JSON da análise v1 nem o render sem flags.
// Detalhes da análise (Modelo 8): frases e pausas da voz, margem do tom, trava da grade,
// força do grave por tempo, afinação de referência e baixo com segundo estimador.
RMStatus rm_detalhar_analise(RMMotor *motor, RMJob *job, const RMEntradaAnalise *entrada,
                             const char *analise_json, RMTexto **detalhes_json, RMTexto **erro);
// Métricas v2 de qualquer áudio (por exemplo, um remix.wav do Python numa sessão A/B):
// {"secoes": [...], "grade": {"bpm": 120, "inicio_s": 0}, "metricas": ["momentary", "short_term", ...]}
RMStatus rm_medir_audio(RMMotor *motor, RMJob *job, const RMAudio *audio, const char *opcoes_json,
                        RMTexto **metricas_json, RMTexto **erro);

#ifdef __cplusplus
}
#endif
```

**Responsibilities**:
- Propriedade da memória: todo `RM*` criado pelo motor é liberado pelo `rm_*_destruir` correspondente. O Swift encapsula cada handle numa classe com `deinit`.
- `RMAudio` só pode ser escrito entre `rm_audio_criar` e `rm_audio_selar`. Depois disso fica imutável e pode ser lido por várias threads.
- Os ponteiros devolvidos por `rm_audio_canal`, `rm_texto_utf8` e `rm_render_json` valem enquanto o handle dono existir.
- Cada função da ABI é `noexcept`: captura qualquer exceção, devolve um `RMStatus` e, quando há erro, um `RMTexto` com a mensagem.
- `rm_job_cancelar` pode ser chamado de qualquer thread, a qualquer momento e quantas vezes for preciso.
- O callback de progresso roda na thread do motor ou num worker. Ele precisa retornar rápido e não pode chamar a ABI.
- Saídas parciais não existem. Arquivos são gravados num temporário e renomeados, e um job cancelado não deixa handles nem arquivos pela metade.
- `opcoes_json` do render aceita também `flags` (lista de identificadores) e `metricas` (`true`, `false` ou `"v2"`). Sem esses campos, o render sai sem flags, com as métricas v1, igual ao de antes da Q2 (Propriedade 27). Desde a ABI 5 (R9) o motor tem um perfil só, e `perfil` no `opcoes_json` é `RM_ERRO_ENTRADA`. O `render.json` registra as flags efetivas e os avisos.
- Desde a ABI 6 (R13, tarefa 36.11, decisão do condutor), o `opcoes_json` do render e o do `rm_exportar_midi` aceitam `detalhes`, o objeto do `detalhes.json` da mesma análise, que só as flags que o leem usam (36.9, 36.11, 36.13 e 36.15); e o MIDI recebe as mesmas `flags` do render, resolvidas do mesmo jeito. Sem flags, o render e o MIDI saem iguais aos de antes.
- `rm_detalhar_analise` e `rm_medir_audio` só leem. Os detalhes da análise ficam num JSON à parte, então o JSON da análise v1 e o cache dela continuam iguais aos do Python.
- `rm_diagnostico` aceita nomes como `"onset_strength"`, `"chroma_cqt"`, `"pyin"`, `"butter_sosfiltfilt"`, `"pcg64_normal"`, `"time_stretch"`, `"compressor"`, `"lufs"` e `"eco_plano"`. A tabela fica em `diagnostico/`, e cada entrada tem uma fixture correspondente.

### Componente 2: ponte Swift (`RemixCore/Motor`)

**Purpose**: dar ao resto do Swift uma API Sendable, com `async`, cancelamento e progresso, sem expor ponteiros C.

**Interface**:

```swift
internal import RemixMotor

/// Áudio do motor. @unchecked Sendable é seguro porque o RMAudio é selado antes de este
/// objeto ficar visível. Depois disso só há leituras.
public final class AudioNativo: @unchecked Sendable {
    let handle: OpaquePointer
    init(selado handle: OpaquePointer) { self.handle = handle }
    deinit { rm_audio_destruir(handle) }
    public var canais: Int { Int(rm_audio_canais(handle)) }
    public var amostras: Int { Int(rm_audio_amostras(handle)) }
    public var taxa: Double { rm_audio_taxa(handle) }
    /// O ponteiro não pode escapar do bloco.
    public func comCanal<R>(_ canal: Int, _ corpo: (UnsafeBufferPointer<Float>) throws -> R) rethrows -> R {
        try corpo(UnsafeBufferPointer(start: rm_audio_canal(handle, Int32(canal)), count: amostras))
    }
}

public struct Progresso: Sendable { public let fracao: Double; public let etapa: String }

public enum ErroDoMotor: Error, Sendable, Equatable {
    case entrada(String), analise(String), arquivo(String), memoria(String), interno(String)
}

public actor MotorNativo {
    private let fila = DispatchSerialQueue(label: "remix.motor", qos: .userInitiated)
    public nonisolated var unownedExecutor: UnownedSerialExecutor { fila.asUnownedSerialExecutor() }

    public init(threads: Int, cacheDeCompassosMB: Int)
    public func decodificar(_ url: URL) throws -> AudioNativo                       // AVFoundation
    public func converter(_ audio: AudioNativo, taxa: Double, canais: Int) async throws -> AudioNativo
    public func analisar(_ entrada: EntradaDeAnalise,
                         progresso: @escaping @Sendable (Progresso) -> Void) async throws -> Analise
    public func harmoniaDoInstrumental(_ instrumental: AudioNativo,
                                       progresso: @escaping @Sendable (Progresso) -> Void) async throws -> AudioNativo
    public func renderizar(analise: Analise, plano: JSONValor, stems: StemsDoRender, opcoes: OpcoesDeRender,
                           progresso: @escaping @Sendable (Progresso) -> Void) async throws -> ResultadoDoRender
    public func separar(_ mix: AudioNativo, pesos: URL,
                        progresso: @escaping @Sendable (Progresso) -> Void) async throws -> StemsSeparados
    public func gerarMusicaDeTeste() async throws -> (mix: AudioNativo, stems: StemsSeparados)
    public func exportarMIDI(analise: Analise, plano: JSONValor, para url: URL) throws
    public func gravarWAV(_ audio: AudioNativo, em url: URL, bits: Int) throws

    // Fases de qualidade
    public func detalharAnalise(_ entrada: EntradaDeAnalise, analise: Analise,
                                progresso: @escaping @Sendable (Progresso) -> Void) async throws -> DetalhesDaAnalise
    public func medir(_ audio: AudioNativo, opcoes: OpcoesDeMedicao) async throws -> MetricasV2
}
```

**Responsibilities**:
- Converter `RMStatus` em `ErroDoMotor` ou `CancellationError`, com a mensagem do motor.
- Ligar o cancelamento da `Task` ao `rm_job_cancelar`, via `withTaskCancellationHandler` (Algoritmo 6).
- Repassar o progresso: o callback C publica num `AsyncStream`, limitado a cerca de 20 atualizações por segundo, e a UI consome no MainActor.
- Decodificar com AVFoundation (`AVAudioFile`, formato de processamento float32 não intercalado) direto nos buffers do motor, em blocos de 1 s.
- Manter vivo, durante a chamada C, todo objeto Swift cujo ponteiro foi passado (`withExtendedLifetime`).

### Componente 3: motor C++ (`RemixMotor`)

**Purpose**: reproduzir o comportamento numérico do pipeline Python.

| Módulo | Porta de | Responsabilidades |
|---|---|---|
| `comum/` | NumPy | `Audio` planar com alocação alinhada em 64 bytes, `Pcg64`, soma pareada igual à do `np.sum`, `linspace`, `percentile` linear, mediana, `round` meio-para-par, pool de threads, `Cancelamento` |
| `dsp/` | scipy, NumPy, libsoxr | FFT real e complexa com vDSP, STFT/ISTFT (Hann periódica, `center=True`, `pad_mode="constant"`), `np.hanning` simétrica, `butter` (pré-distorção, bilinear, `zpk2sos`), `sosfilt`, `sosfiltfilt` (`padtype="odd"`, `sosfilt_zi`), `lfilter`, filtro de mediana com `mode="reflect"`, `find_peaks`, `np.convolve` (`same` e `valid`), reamostragem soxr |
| `librosa/` | librosa 0.11.0 | `onset_strength` (mel, `power_to_db`, lag 1, preenchimento de centragem), `onset_detect`/`peak_pick`, `onset_backtrack`/`match_events`, `beat_track` (tempo por tempograma com prior log-normal, programação dinâmica, aparo), `autocorrelate`, `vqt`/`cqt`/`chroma_cqt` (filtros, `sparsify_rows` com quantil 0,01, decimação soxr), `estimate_tuning`/`piptrack`/`pitch_tuning`, `melspectrogram`, `mfcc` (DCT-II ortonormal), `effects.harmonic` (HPSS com máscara suave), `pyin` (YIN, beta, Boltzmann, HMM e Viterbi), conversões de frames, tempo, notas e Hz |
| `analise/` | `analise.py` | `analisar` inteiro: grade de compassos, BPM pelo compasso, pente de semicolcheias, seções por novidade, rótulos, energia, vocal, baixo, acordes e tom (Krumhansl-Kessler). Nas fases de qualidade, também os detalhes da análise (Modelo 8), que não têm equivalente no Python |
| `efeitos/` | pedalboard 0.9.26, JUCE `ddaa091` | Compressor, Reverb, LadderFilter, IIR de 1ª ordem, Delay, Distortion, Gain, BrickwallLimiter, Oversampling, `CadeiaOffline` (blocos de 8.192, reset e latência) |
| `sintese/` | `sintese.py`, `instrumentos.py` | Kits house e funk, `nota_808`, `nota_de_baixo`, `nota_slap`, supersaw (PolyBLEP), pluck, piano, órgão, `caixa_de_rolo`, `impacto`, `sirene`, `ruido_branco` |
| `render/` | `render.py` | `Grade`, `DetectorDePausas`, `Renderizador` (vocal, bateria original, harmonia, bateria programada, rolo de caixa, baixo, sintes, chops, sidechain, efeitos de seção, tratamento do vocal, master), `resolver_nota_baixo`, `resolver_notas_camada`, condução de vozes. Com flags, os pontos de desvio delas (Componente 12) |
| `chops/` | `chops.py` | `BancoDeSilabas` (pYIN numa passagem, `fundamental` contra erro de oitava, afinação com Rubber Band e formantes) |
| `metricas/` | pyloudnorm 0.2.0, `critica.py` | `lufsIntegrado`, LUFS por seção (mix, vocal, base), pico em dBFS, fração de vocal exposto. Métricas v2 (Modelo 8): Momentary e Short-term com o mesmo filtro K, true peak sobreamostrado, LRA, redução de ganho do limiter, dono do grave, voz contra o resto em 1,6–4 kHz, queda nas emendas, ataques da voz contra a grade, choque por compasso e impacto do drop |
| `midi/` | `midi.py` | SMF formato 1, TPQN 480, mesma ordem de eventos e de faixas |
| `separacao/` | demucs.cpp | Carregar e validar os pesos, inferência segmentada em paralelo, cancelamento, semente fixa |
| `teste/` | `web._gerar_musica_demo` | Música de teste de 118 BPM em Lá menor, com anacruse, mix e 4 stems |
| `ponte/`, `diagnostico/` | | Implementação da ABI, JSON (nlohmann/json 3.12.0) e tabela de primitivas |

**Interface interna** (C++20, não exposta ao Swift):

```cpp
namespace remix {

struct Audio {                                     // planar, float32
    int32_t canais = 0;
    int64_t amostras = 0;
    double taxa = 0;
    std::vector<VetorAlinhado<float>> dados;       // dados[canal][amostra]
};

class Cancelamento {
public:
    void pedir() noexcept { pedido_.store(true, std::memory_order_relaxed); }
    void verificar() const { if (pedido_.load(std::memory_order_relaxed)) throw Cancelado{}; }
private:
    std::atomic<bool> pedido_{false};
};

struct Contexto {
    Cancelamento& cancelamento;
    Progresso& progresso;       // informar(fracao, etapa) com limite de frequência
    PoolDeThreads& pool;
};

Analise analisar(const Audio& mix, const Audio* vocal, const Audio* base, const Audio* harmonia, Contexto&);
Audio harmoniaDoInstrumental(const Audio& instrumental, Contexto&);
ResultadoRender renderizar(const Analise&, const Plano&, const StemsDoRender&, const OpcoesDeRender&,
                           CacheDeCompassos&, Contexto&);
std::vector<uint8_t> exportarMidi(const Plano&, const Analise&);
MetricasDoRender medir(const ResultadoRender&, const Plano&, double taxa);
std::array<Audio, 4> separar(const PesosDemucs&, const Audio& mix44k, Contexto&);

// Mesmo mapeamento de pedalboard/TimeStretch.h. No motor R3 (altaQualidade), transientes e detector
// não mudam a saída (medido na triagem de 28/11); a porta herda isso porque usa o mesmo Rubber Band.
struct OpcoesTimeStretch {
    bool altaQualidade = true;                     // R3 (finer) ou R2 (faster)
    Transientes transientes = Transientes::crisp;  // crisp | mixed | smooth
    Detector detector = Detector::compound;        // compound | percussive | soft
    bool continuidadeDeFase = true;
    std::optional<bool> janelaLonga;
    bool suavizacaoNoTempo = false;
    bool preservarFormantes = true;
};
Audio timeStretch(const Audio& entrada, double taxa, double fator, double semitons, const OpcoesTimeStretch&);

}  // namespace remix
```

**Responsibilities**:
- Usar em cada operação a mesma precisão do NumPy: buffers em float32 e cálculo em float64 onde o NumPy promove (síntese, envelopes, `sosfiltfilt`, LUFS).
- Somar buses e camadas na mesma ordem do Python (por exemplo, as camadas de sinte seguem a ordem de inserção do `dict`), sem contêineres desordenados nos caminhos de saída.
- Reproduzir o arredondamento do Python: `round`/`np.round` com `std::nearbyint` (meio-para-par) e `int()` com truncamento.
- Respeitar `Cancelamento` e publicar `Progresso` nos pontos de verificação.
- Sem flags, nenhum caminho novo é executado. Os desvios das flags ficam em funções separadas, chamadas só quando a flag está ligada.

### Componente 4: planejamento (`RemixCore/Planejamento`)

**Purpose**: gerar e conferir planos, com o mesmo comportamento observável do Python.

**Interface**:

```swift
public protocol Planejador: Sendable {
    func planejar(_ analise: Analise, pedido: String, stems: Set<String>?) async throws -> JSONValor
}

public protocol PlanejadorRevisor: Planejador {
    func revisar(_ analise: Analise, pedido: String, planoAtual: JSONValor,
                 relatorio: JSONValor, stems: Set<String>?) async throws -> JSONValor
}

public struct PlanejadorPorRegras: Planejador {        // porta de regras.py
    public static let estilos = ["house", "brazilian_bass", "piano_house", "big_room", "funk", "garage"]
    public init(bpmAlvo: Double = 124, estilo: String = "house") throws
}

public struct PlanejadorGemini: PlanejadorRevisor {    // substitui PlanejadorAntigravity; é o planejador clássico
    public init(modelo: String?, nivel: NivelDeRaciocinio?, transporte: any TransporteGemini,
                cofre: any CofreDeChaves, limiteDeModelo: Int = 8, limiteDeFerramentas: Int = 12)
}

/// Fases de qualidade: skills, ferramentas, lint, prévia e verificador (Componentes 10 a 12).
public struct PlanejadorGeminiV2: PlanejadorRevisor {
    public init(modelo: String?, nivel: NivelDeRaciocinio?, transporte: any TransporteGemini,
                cofre: any CofreDeChaves, skills: CatalogoDeSkills, ferramentas: FerramentasV2,
                orcamento: OrcamentoV2 = .padrao)
    /// Igual a planejar(_:pedido:stems:), mas recebe os detalhes da análise e devolve o registro da sessão.
    public func planejarV2(_ analise: Analise, detalhes: DetalhesDaAnalise, pedido: String,
                           stems: Set<String>?, flags: Set<FlagDoMotor.ID>) async throws -> ResultadoDoPlanejamentoV2
}

public struct ResultadoValidacao: Sendable, Equatable {
    public var erros: [String] = []
    public var avisos: [String] = []
    public var ok: Bool { erros.isEmpty }
}

public func validarPlano(_ dados: JSONValor, analise: Analise, stems: Set<String>?) -> ResultadoValidacao
public func schemaParaAnalise(_ analise: Analise, stems: Set<String>?) -> JSONValor
public func resumoParaLLM(_ analise: Analise, stems: Set<String>?) -> JSONValor
public func montarPedido(_ pedido: String, extra: String) -> String
public func julgarCritica(_ metricas: MetricasDoRender, plano: Plano, analise: Analise) -> RelatorioCritica
public struct PlanoInvalido: Error, Sendable { public let erros: [String] }
```

**Responsibilities**:
- `validarPlano` opera sobre o JSON cru, nunca sobre o `Plano` decodificado, para que um plano malformado vire uma lista de erros legíveis em vez de uma exceção. As mensagens são as mesmas de `validacao.py`, inclusive as que embutem `repr()` do Python (`(recebi 'oito')`, `None`, `True`, `8.0`) e formatos como `{bpm_original:.1f}` e `{fonte.vocal:.0%}`. Por isso existem `reprPython` e `formatarComoPython` em `Utils/`.
- `schemaParaAnalise` e `resumoParaLLM` constroem `JSONValor` com a mesma ordem de chaves do Python. O `round(x, 1)` é reproduzido por formatação decimal correta (`"%.1f"`) e nova leitura, que é o que o `round` de float do Python faz.
- Prompts (`PROMPT_SISTEMA`, as instruções de ferramentas e os modelos de prompt de `planejar` e `revisar`) ficam em `Recursos/Prompts/` como texto, sem alteração.
- O planejador clássico e o v2 convivem. O clássico mantém prompts, ferramentas, textos e limites do Python e é a linha de base do A/B. O v2 usa `PROMPT_SISTEMA_V2`, que reaproveita a descrição do formato do plano do `PROMPT_SISTEMA` e acrescenta o fluxo de trabalho com ferramentas e o catálogo de skills.
- `validarPlano` continua sendo a única regra que bloqueia. Para planos `"formato": 2`, ela valida também os campos v2 (Modelo 9); para planos sem `formato`, o resultado é idêntico ao do Python.
- `julgarCritica` reproduz `analisar_render` a partir das métricas: limiares de −5,5 LU e +6,5 LU para voz/base, 35% de vocal exposto, choque harmônico (40% das notas meio tom acima de uma nota do acorde), dinâmica do drop contra o break (0,5 LU) e distância do alvo (2,5 LU). Também gera `paraDict()` (igual a `para_dict()`) e `resumoTexto()` (igual a `resumo_texto()`).

### Componente 5: cliente Gemini (`RemixCore/API`)

**Purpose**: substituir o SDK Antigravity por chamadas REST diretas, mantendo as mesmas ferramentas, limites e textos no planejador clássico e servindo de transporte ao planejador v2 (D12).

**Interface**:

```swift
public enum TipoDeTransporte: String, Codable, Sendable { case interactions, generateContent }

/// Uma requisição já sem detalhes de API: o transporte traduz para o corpo de cada uma.
public struct RequisicaoAoModelo: Sendable {
    public var modelo: String
    public var instrucaoDeSistema: String
    public var ferramentas: [DeclaracaoDeFerramenta]      // reenviadas em toda requisição
    public var nivel: NivelDeRaciocinio?
    public var entradas: [JSONValor]                      // passos novos, ou o histórico inteiro sem estado no servidor
    public var guardarNoServidor: Bool                    // store; padrão false (D12)
    public var interacaoAnterior: String?                 // previous_interaction_id, só com store=true
}

/// O turno do modelo normalizado. `passosBrutos` volta sem alteração quando o histórico é do cliente.
public struct TurnoDoModelo: Sendable {
    public let idDaInteracao: String?
    public let passosBrutos: [JSONValor]                  // thought, function_call e texto, com assinaturas
    public let chamadas: [ChamadaDeFuncao]                // id, nome e argumentos
    public let texto: String
    public let motivoDeFim: String?
    public let motivoDeBloqueio: String?
    public let uso: JSONValor?                            // tokens de entrada e saída
}

public protocol TransporteGemini: Sendable {
    var tipo: TipoDeTransporte { get }
    func enviar(_ requisicao: RequisicaoAoModelo, chave: String) async throws -> TurnoDoModelo
}

/// POST https://generativelanguage.googleapis.com/v1beta/interactions (padrão, D12)
public struct TransporteInteractions: TransporteGemini {  // URLSession .ephemeral, timeout de 300 s por requisição
    public static let sessaoPadrao: URLSession                // uma para o processo, sem cache, cookies nem credenciais
    public init(sessao: URLSession = TransporteInteractions.sessaoPadrao)
}

/// POST https://generativelanguage.googleapis.com/v1beta/models/{modelo}:generateContent
/// Só é implementado se algum modelo do catálogo não responder pela Interactions API (D12).
public struct TransporteGenerateContent: TransporteGemini {
    public init(sessao: URLSession = .init(configuration: .ephemeral))
}

public enum NivelDeRaciocinio: String, Sendable, CaseIterable { case minimal, low, medium, high, xhigh }

public struct ModeloGemini: Sendable, Identifiable {
    public let id: String
    public let nome: String
    public let descricao: String                   // os mesmos textos de MODELOS_GEMINI
    public let niveis: [NivelDeRaciocinio]          // vazio = desconhecido (ID digitado pelo usuário)
    public let nivelPadrao: NivelDeRaciocinio?
}

public protocol CofreDeChaves: Sendable {
    func chaveGemini() throws -> String            // Keychain; se não houver, GEMINI_API_KEY ou GOOGLE_API_KEY do ambiente
    func salvarChaveGemini(_ chave: String) throws
    func removerChaveGemini() throws
    func importarDeArquivoEnv(_ url: URL) throws -> Bool  // lê só GEMINI_API_KEY/GOOGLE_API_KEY e nunca exibe o valor
}

public enum ErroGemini: Error, Sendable {
    case semChave
    case http(status: Int, mensagem: String)       // mensagem da API, sem a chave
    case semCandidato(motivo: String?)              // promptFeedback.blockReason ou finishReason
    case rede(String)
}
```

**Catálogo** (níveis segundo a página "Thinking" do Gemini API e o guia do Gemini 3.7 Flash; ver "Fontes consultadas"):

| ID | Níveis aceitos | Padrão do modelo |
|---|---|---|
| `gemini-4-carbon` | low, medium, high | medium |
| `gemini-4-neon` | low, medium, high, xhigh | high |
| `gemini-4-hydrogen` (padrão do app, como o `DEFAULT_MODEL` do SDK) | low, medium, high, xhigh | high |
| `gemini-4-argon` | low, medium, high | medium |
| `gemini-3.8-flash` | low, medium, high | medium |
| `gemini-3.7-flash` | low, medium, high | medium |
| `gemini-3.5-flash-lite` | minimal e outros (a tabela consultada foi cortada) | minimal |

Hoje o Python oferece os cinco níveis para qualquer modelo, mas a documentação diz que `minimal` não vale para os Gemini 4 nem para o `gemini-3.8-flash`, e que `xhigh` só vale para o `neon` e o `hydrogen`. O app só oferece os níveis aceitos. "Padrão do modelo" envia o nível padrão explicitamente, porque a documentação descreve o `thinkingLevel` como obrigatório no Gemini 4. Para um ID digitado à mão, o app oferece todos os níveis e deixa a API validar.

A tabela de modelos da Interactions API consultada em 28/11 lista `gemini-4-carbon`, `gemini-4-argon`, `gemini-4-neon`, `gemini-4-hydrogen`, `gemini-3.8-flash`, `gemini-3.6-flash`, `gemini-3.1-pro-preview` e `gemini-3.5-flash-lite`. O `gemini-3.7-flash` não aparece. A Fase 5 confirma com uma chamada real: se ele não responder, ou entra o `TransporteGenerateContent` só para ele, ou o usuário decide tirá-lo do catálogo. Ele respondeu com plano válido e fica no catálogo com a Interactions API: confirmado em 29/11 pela 23.3.

**Corpo de uma requisição na Interactions API** (planejador clássico, primeira requisição, `store=false`):

```json
{
  "model": "gemini-4-hydrogen",
  "store": false,
  "system_instruction": "<PROMPT_SISTEMA + fluxo obrigatório de ferramentas>",
  "generation_config": {"thinking_level": "high"},
  "tools": [
    {"type": "function", "name": "obter_schema_plano",
     "description": "Retorna o JSON Schema exato aceito para o plano desta música (limites de BPM, seções e stems)."},
    {"type": "function", "name": "registrar_plano",
     "description": "Valida e registra o plano de arranjo do remix em formato JSON.",
     "parameters": {"type": "object",
                    "properties": {"plano_json": {"type": "string",
                                                  "description": "String JSON representando o objeto completo do plano de remix."}},
                    "required": ["plano_json"]}}
  ],
  "input": [
    {"type": "user_input",
     "content": [{"type": "text", "text": "Pedido do usuário: ...\n\nAnálise da música original:\n```json\n{...}\n```\n\nChame `registrar_plano` com o JSON completo do arranjo."}]}
  ]
}
```

Nas requisições seguintes com `store=false`, `input` leva o histórico inteiro: a entrada do usuário, todos os passos do modelo exatamente como chegaram (inclusive `thought`, `function_call` e os campos de assinatura) e um passo `{"type": "function_result", "name": ..., "call_id": ..., "result": [{"type": "text", "text": ...}]}` para cada chamada. Com `store=true`, `input` leva só os `function_result` novos, junto com `previous_interaction_id`. `tools`, `system_instruction` e `generation_config` vão em toda requisição, porque não ficam guardados na interação. O formato exato de `system_instruction` e o campo equivalente ao modo de escolha de ferramenta são conferidos na referência da Interactions API na Fase 5.

**Corpo equivalente no `generateContent`** (só se o `TransporteGenerateContent` for implementado):

```json
{
  "systemInstruction": {"parts": [{"text": "<PROMPT_SISTEMA + fluxo obrigatório de ferramentas>"}]},
  "contents": [
    {"role": "user", "parts": [{"text": "Pedido do usuário: ...\n\nAnálise da música original:\n```json\n{...}\n```\n\nChame `registrar_plano` com o JSON completo do arranjo."}]}
  ],
  "tools": [{"functionDeclarations": [
    {"name": "obter_schema_plano",
     "description": "Retorna o JSON Schema exato aceito para o plano desta música (limites de BPM, seções e stems)."},
    {"name": "registrar_plano",
     "description": "Valida e registra o plano de arranjo do remix em formato JSON.",
     "parameters": {"type": "object",
                    "properties": {"plano_json": {"type": "string",
                                                  "description": "String JSON representando o objeto completo do plano de remix."}},
                    "required": ["plano_json"]}}
  ]}],
  "toolConfig": {"functionCallingConfig": {"mode": "AUTO"}},
  "generationConfig": {"thinkingConfig": {"thinkingLevel": "high"}}
}
```

Respostas às ferramentas do planejador clássico, com os mesmos textos de `antigravity.py`:

| Situação | Texto devolvido (bloco `text` do `function_result`, ou `functionResponse.response.result` no `generateContent`) |
|---|---|
| `obter_schema_plano` | `schemaParaAnalise` serializado como `json.dumps(..., ensure_ascii=False, indent=2)` |
| plano válido | `OK: plano válido registrado com sucesso.` e, se houver avisos, `\nAvisos (opcionais):\n- ...` |
| plano inválido | `ERROS DE VALIDAÇÃO (corrija todos e chame registrar_plano novamente):\n- ...` |
| JSON malformado | `ERRO: JSON malformado — JSON inválido: <motivo> (linha L, coluna C).` |
| `plano_json` enviado como objeto | aceito direto, como no Python |
| nome de ferramenta desconhecido | `ERRO: ferramenta desconhecida.` (no SDK, a política `deny_all` bloqueava) |

Política de erros HTTP:

| Caso | Ação |
|---|---|
| 429, 500, 503, 504 ou falha de rede transitória | Até 3 novas tentativas, esperando 1 s, 2 s e 4 s, ou o `retryDelay` informado pela API |
| 400 | Sem nova tentativa. A mensagem da API vai para o log (por exemplo, nível de raciocínio inválido para o modelo) |
| 401 ou 403 | "Chave do Gemini inválida ou sem permissão." com atalho para Ajustes |
| Chamada de função malformada (`finishReason` `MALFORMED_FUNCTION_CALL` no `generateContent`; o equivalente da Interactions API é conferido na Fase 5) | Conta como chamada de modelo. Um lembrete em texto pede `registrar_plano(plano_json=...)` com uma string JSON |
| Áudio recusado numa resposta de função (400 que cita o bloco de áudio) | Só no v2 experimental: a sessão desliga `ouvir_previa`, devolve o resultado só em texto e registra o motivo |
| Bloqueio por segurança, sem candidato | `ErroGemini.semCandidato` com o motivo |
| Cancelamento | A `Task` cancelada cancela a requisição e o loop termina com `CancellationError` |

**Responsibilities**:
- Executar o loop de ferramentas do clássico (Algoritmo 5) e oferecer o mesmo transporte ao v2 (Algoritmo 8), registrando no log do job as chamadas de ferramenta, os erros de validação de cada tentativa e o uso de tokens de cada resposta.
- Nunca registrar a chave: ela só aparece no cabeçalho `x-goog-api-key`, e toda mensagem de erro passa por um filtro que remove a chave.
- Manter `MODELOS_GEMINI` atualizável, com o transporte de cada modelo. Um ID fora do catálogo é aceito se começar com `gemini-`, como em `validar_modelo_gemini`, e usa a Interactions API.
- Com `store=true`, guardar o `id` de cada interação no registro da sessão, para que Ajustes possa apagar as interações no servidor pelo método `delete` da API.

### Componente 6: pipeline e jobs (`RemixCore/State`)

**Purpose**: reproduzir as ações da GUI web e o fluxo da CLI, com progresso e cancelamento.

**Interface**:

```swift
public enum AcaoDoJob: String, Codable, Sendable {
    case completo, analisar, planejar, renderizar, separar, musicaDeTeste
    case prepararAB                                // renders, medições e igualação de uma sessão A/B (Componente 13)
}
public enum EstadoDoJob: String, Codable, Sendable { case naFila, executando, concluido, erro, cancelado }

public struct OpcoesDoJob: Codable, Sendable {
    public var planejador: TipoDePlanejador        // .automatico, .gemini (clássico), .geminiV2, .regras
    public var flags: Set<FlagDoMotor.ID>          // as correções do motor, que tem um perfil só desde a R9
    public var verificar: Bool                     // verificador pós-render com reparo (padrão true no .geminiV2)
    public var orcamentoV2: OrcamentoV2?           // nil = OrcamentoV2.padrao
    public var modelo: String?
    public var nivel: NivelDeRaciocinio?
    public var estilo: String                      // padrão "house"
    public var bpmAlvo: Double                     // padrão 124
    public var pedido: String                      // padrão "remix house, 124 BPM, drop forte no refrão"
    public var promptExtra: String
    public var secoes: String                      // preview parcial: "build,drop" ou "2,3"
    public var revisar: Bool
    public var exportarMIDI: Bool                  // padrão true, como na GUI
    public var exportarStems: Bool
    public var recalcularAnalise: Bool
    public var separador: TipoDeSeparador          // .demucsNativo ou .stemsProntos
    public var planoManual: JSONValor?             // Aplicar e renderizar com o editor
}

@MainActor @Observable
public final class FilaDeJobs {
    public private(set) var jobs: [Job]
    public func enfileirar(_ acao: AcaoDoJob, projeto: Projeto.ID, opcoes: OpcoesDoJob) -> Job.ID
    public func cancelar(_ id: Job.ID)
}

public struct Pipeline: Sendable {
    public func executar(_ acao: AcaoDoJob, projeto: Projeto, opcoes: OpcoesDoJob,
                         eventos: AsyncStream<EventoDoJob>.Continuation) async throws -> ResultadoDoJob
}
```

Progresso por etapa, com os mesmos marcos percentuais da GUI web e o progresso fino do C++ dentro de cada faixa:

| Etapa | Faixa |
|---|---|
| Separação ou carga dos stems prontos | 5–35% |
| Análise (ou cache) | 35–55% |
| Planejamento (Gemini ou regras) e validação | 55–72% |
| Render | 72–84% |
| Crítica (v1) ou verificador (v2) | 84–88% |
| Revisão, reparo e novo render (opcional) | 88–95% |
| Gravação de WAV, MIDI e stems | 95–100% |

No planejador v2, a faixa de planejamento (55–72%) inclui as prévias, e o progresso dentro dela é o consumo do orçamento (Componente 11).

**Responsibilities**:
- Seguir as regras de `_rodar_pipeline`. `analisar` refaz separação e análise. `renderizar` usa o plano do editor se houver, senão a versão atual. O planejador automático usa o Gemini quando há chave e as regras quando não há. A revisão só acontece com planejador LLM no próprio job e com relatório não ok. A harmonia só é carregada se alguma seção usa `harmonia_original` ou se há revisão com LLM.
- Base para a análise: `bass` ou `instrumental`. Harmonia: `other` ou `instrumental`. A harmonia do render vem de `harmonia.wav`, senão de `other.wav`, senão do HPSS do instrumental, gravado como `harmonia.wav`.
- Manter um job do motor por vez (D4). Um job pode ficar na fila enquanto outro termina.
- O modo Automático continua escolhendo o planejador clássico quando há chave, até a fase Q5 decidir o contrário. O `.geminiV2` é escolhido explicitamente.
- Com `.geminiV2`, calcular os detalhes da análise uma vez por análise (em cache, como a análise) antes de planejar, e rodar o verificador com reparo depois do render quando `verificar` estiver ligado (Algoritmo 10). O resultado do job traz os achados do lint, o relatório do verificador e o registro da sessão do LLM.
- Gravar no `render.json` e na versão do plano as flags efetivas, o planejador, o transporte, o modelo e as skills usadas, para que qualquer render possa entrar num A/B depois.

### Componente 7: app SwiftUI (`RemixStudio`)

**Purpose**: cobrir tudo o que a GUI web e a CLI fazem, com recursos nativos.

Telas:
- **Janela principal** (`WindowGroup` com `NavigationSplitView`). A barra lateral lista os projetos, com "Novo projeto", "Música de teste" e um menu de contexto para renomear, revelar no Finder e apagar (com confirmação). O detalhe é o projeto aberto, com duas colunas como na GUI web:
  - Coluna de configuração: **Fonte** (música, stems prontos, kit de bateria, separação, "Recalcular análise"), **Direção** (6 chips de estilo, pedido principal, prompt extra), **Planejador** (Automático, Gemini ou Regras; estilo e BPM alvo nas regras; modelo e raciocínio no Gemini) e **Saída** (preview parcial, loop de crítica, exportar MIDI, exportar stems).
  - Coluna de resultados: **Progresso** (etapa, porcentagem, log e Cancelar), **Player** (remix ou original, forma de onda com marcos, justificativa), **Análise** (BPM, tom com Camelot, compassos, duração, stems disponíveis, timeline de seções com rótulo, energia, vocal e acordes), **Crítica** (situação, LUFS integrado e alvo, pico, problemas, tabela por seção, "Copiar relatório como texto") e **Plano** (timeline clicável que monta o preview parcial, editor JSON com Formatar, Validar e "Aplicar e renderizar", histórico de versões).
- **Barra de ferramentas e menu Remix**: Gerar remix completo (⌘R), Só analisar, Só planejar, Renderizar (⌘⇧R), Cancelar (⌘.) e Exportar (remix WAV, MIDI, plano JSON, stems do remix).
- **Ajustes** (`Settings`): Gemini (chave no Keychain: definir, substituir, remover, importar de `.env` e testar com `GET /v1beta/models`; modelo e raciocínio padrão), Separação (pesos: situação, baixar, verificar, apagar; número de threads) e Armazenamento (pastas, tamanho dos caches, limpar caches, importar dados do remix-llm em Python).
- **Qualidade** (fases Q, Componentes 10 a 13):
  - Coluna de configuração: o Planejador ganha "Gemini v2 (skills e ferramentas)", e a Saída ganha a lista de flags, cada uma com o sintoma-alvo e o estado (`experimental`, `aprovada`, `padrão do v2`), sem seletor de perfil.
  - Painel **Diagnóstico**: métricas v2 por seção e por compasso sobre a forma de onda, achados do lint com link para a skill, relatório do verificador com os reparos aplicados, skills carregadas e consumo do orçamento do LLM.
  - Tela **A/B** (janela própria): escolha da comparação, preparo, ensaios cegos com troca sincronizada entre X e Y, notas por sintoma e resumo estatístico depois de revelar os rótulos.
  - Visualizador de skills (só leitura): corpo, referências, marcas de evidência e fontes com a situação de cada uma.
  - Ajustes ▸ Qualidade: transporte e `store` do Gemini (com o prazo de retenção), áudio experimental para o LLM (desligado por padrão, com o aviso de privacidade), orçamento do v2 e apagar interações guardadas no servidor.
- **AppDelegate** com `setActivationPolicy(.regular)`, como no AutoMix, para o app aparecer no Dock sem bundle.

**Inventário de capacidades** (CLI e GUI → app):

| Capacidade hoje | Origem | No app |
|---|---|---|
| Arquivo da música (`musica`), upload até 250 MB | CLI, GUI | Arrastar para a janela ou Arquivo ▸ Abrir música… (⌘O). O arquivo é copiado para o projeto |
| `--stems` e upload de stems | CLI, GUI | Fonte ▸ Stems prontos: pasta ou arquivos (`vocals.wav` obrigatório; `drums`, `bass`, `other`, `instrumental` e `harmonia` opcionais) e Limpar |
| `--samples` e upload de samples | CLI, GUI | Fonte ▸ Kit de bateria: `kick`, `clap`, `hat` e `perc` em WAV, e Limpar |
| `--separador demucs` | CLI, GUI | Fonte ▸ Separação: Demucs htdemucs (nativo) ou Stems prontos |
| `--separador uvr` | CLI, GUI | Não migra (D13). Stems prontos com `instrumental.wav` cobrem o caso |
| `--cache` | CLI | Ajustes ▸ Armazenamento |
| `--sem-cache-analise`, "Recalcular análise" | CLI, GUI | Opção "Recalcular análise" |
| `--pedido`, prompt extra e chips | CLI, GUI | Direção. Os chips preenchem pedido, estilo e BPM com os mesmos textos da GUI |
| `--planejador` (auto, gemini, regras) | CLI, GUI | Planejador: Automático, Gemini ou Regras |
| `--modelo`, `REMIX_MODELO` | CLI, GUI | Modelo (catálogo ou "Outro ID gemini-…"). O padrão fica em Ajustes |
| `--thinking` | CLI, GUI | Raciocínio, só com os níveis do modelo, mais "Padrão do modelo" |
| `GEMINI_API_KEY` (ambiente, `.env`, campo da sessão) | CLI, GUI | Ajustes ▸ Gemini, com a chave no Keychain |
| `--estilo`, `--bpm` | CLI, GUI | Regras: estilo (6 presets) e BPM alvo |
| `--plano` | CLI | Plano ▸ Importar plano JSON… (validado contra a análise atual e salvo como versão "importado") |
| `--salvar-plano` | CLI | Toda versão do plano fica salva no projeto. Exportar ▸ Plano JSON… |
| Editor do plano (formatar, aplicar e re-renderizar) | GUI | Editor nativo com Formatar, Validar e "Aplicar e renderizar" |
| `--secoes` e timeline clicável | CLI, GUI | Preview parcial pela timeline ou pelo campo de texto |
| `--saida` | CLI | `remix.wav` salvo no projeto. Exportar ▸ Remix WAV… |
| `--exportar-stems`, stems em ZIP | CLI, GUI | Exportar ▸ Stems do remix… (uma pasta com um WAV por bus) e a opção "Exportar stems" no job |
| `--exportar-midi`, "Exportar MIDI" | CLI, GUI | Opção "Exportar MIDI" (ligada por padrão) e Exportar ▸ MIDI… |
| `--relatorio` | CLI | Painel Crítica depois de todo render e "Copiar relatório como texto" |
| `--revisar` | CLI, GUI | Opção "Loop de crítica (LLM)" |
| Completo, Só analisar, Só planejar, Re-renderizar | GUI | Barra de ferramentas e menu Remix |
| Música de teste | GUI, `scripts/` | Botão "Música de teste", que cria um projeto com mix e 4 stems |
| Progresso e logs (polling) | GUI | Painel de progresso com Cancelar (novo) |
| Player remix e original, forma de onda, downloads | GUI | Player nativo, forma de onda com marcos e menu Exportar |
| Resumo da análise e dos marcos em texto | CLI | Painéis Análise e Plano |
| Avisos da validação | CLI, GUI | Log do job e lista no painel Plano |
| Sessões em memória e jobs em `.stems/gui` | GUI | Projetos persistentes e importação de `.stems` |
| Vertex AI (`vertex`, `project`, `location`) | só no construtor | Não migra (sem uso) |

**Capacidades novas** (fases de qualidade, sem equivalente no Python):

| Capacidade | No app | Fase |
|---|---|---|
| Teste ABX e A/B cego por preferência, com notas por sintoma | Tela A/B | F5 (tela) e Q1 (sessões de qualidade) |
| Métricas v2 e painel de diagnóstico | Painel Diagnóstico | Q1 |
| Perfis do motor e flags de correção | Saída e Ajustes ▸ Qualidade | Q2 e Q3 |
| Planejador v2 com skills, ferramentas, lint, prévia e verificador | Planejador ▸ Gemini v2 | Q4 |
| Áudio para o LLM (experimental) | Ajustes ▸ Qualidade | Q4 |
| Visualizador de skills e fontes | Menu Ajuda ▸ Skills | Q4 |

### Componente 8: persistência, caches e Keychain (`RemixCore/Persistencia`, `Platform`)

**Purpose**: guardar projetos, caches e pesos fora do repositório, de forma atômica.

Locais:

```text
~/Library/Application Support/RemixStudio/
├── Projetos/<uuid>/
│   ├── projeto.json            # metadados, opções, versões e renders
│   ├── fonte/                  # cópia da música (e musica_teste.wav)
│   ├── stems/                  # stems prontos importados e harmonia.wav derivada
│   ├── samples/                # kick.wav, clap.wav, hat.wav, perc.wav
│   ├── planos/0001-regras.json # uma versão por arquivo (origem: regras, gemini, gemini-v2, revisao, reparo, edicao, importado)
│   └── renders/<job>/          # remix.wav, arranjo.mid, plano.json, relatorio.json, stems/
│                               # e, nas fases Q: metricas-v2.json, verificador.json, sessao-llm.jsonl
├── AB/<sessao>/                # sessao.json (mapa oculto, ensaios e respostas) e trechos/ igualados
└── Modelos/ggml-model-htdemucs-4s-f16.bin
~/Library/Caches/RemixStudio/
├── stems/htdemucs-cpp/<chave>/ # separação nativa (float32)
├── stems/htdemucs/<chave>/     # stems importados do Python (PCM_16)
├── analises/<stem>_<assinatura>.json
└── detalhes/<stem>_<assinatura>.json   # detalhes da análise (Modelo 8), mesma assinatura da análise
```

**Interface**:

```swift
public protocol RepositorioDeProjetos: Sendable {
    func listar() async throws -> [Projeto]
    func criar(nome: String) async throws -> Projeto
    func salvar(_ projeto: Projeto) async throws          // grava em temporário e renomeia
    func apagar(_ id: Projeto.ID) async throws             // só depois da confirmação na UI
    func importarMusica(_ url: URL, em id: Projeto.ID) async throws -> Projeto
    func salvarVersaoDoPlano(_ plano: JSONValor, origem: OrigemDoPlano, em id: Projeto.ID) async throws -> VersaoDoPlano
}

/// stem do arquivo + 8 primeiros hex de sha256(tamanho + 64 KiB iniciais + 64 KiB finais),
/// igual a separacao._chave_cache.
public func chaveDaMusica(_ url: URL) throws -> String

/// "nativo-v1" + nome, tamanho, 64 KiB iniciais e 64 KiB finais de mix, vocal, base e harmonia.
/// A versão difere da v2 do Python para não confundir análises nativas com as do librosa.
public func assinaturaDaAnalise(mix: URL, vocal: URL?, base: URL?, harmonia: URL?) throws -> String
```

**Responsibilities**:
- Ordem de busca dos stems: projeto (stems prontos), depois `htdemucs-cpp/<chave>`, depois `htdemucs/<chave>`. "Separar de novo" força a separação nativa.
- Keychain: item `kSecClassGenericPassword` com serviço `RemixStudio.Gemini` e conta `GEMINI_API_KEY`, no keychain de login.
- Importação dos dados Python (Ajustes ▸ Armazenamento, com confirmação): copia `.stems/htdemucs/*` para `stems/htdemucs/` e transforma cada sessão de `.stems/gui/sessoes` com música em um projeto, trazendo os `plano.json` dos jobs como versões "importado". As análises do Python não são reaproveitadas pelo app, porque a assinatura nativa é outra. Elas servem como referência nos testes.
- A importação traz também os `remix.wav` dos jobs como renders "Python (linha de base)", ligados à versão do plano e ao projeto da música certa. Os dois jobs de 27/11 viram a primeira linha de base do A/B (Componente 13): `5be1a1ff214444f2` no projeto de "Guess" e `e1358f4eed6c4985` no de "Hot & Sexy". Quando o job não diz a música, a importação compara um trecho do render salvo com um render curto do plano em cada candidata, como na triagem, e pede confirmação.
- Cada versão do plano guarda, além da origem, o planejador, o transporte, o modelo e as skills usadas (nome, versão e hash). Cada render guarda as flags efetivas.

### Componente 9: separação e pesos (`RemixCore/Audio`, `RemixMotor/separacao`)

**Purpose**: separar a música em 4 stems sem PyTorch.

**Interface**:

```swift
public protocol Separador: Sendable {
    var identificador: String { get }               // "htdemucs-cpp" ou "pasta"
    func separar(_ musica: URL, progresso: @escaping @Sendable (Progresso) -> Void) async throws -> Stems
}

public struct Stems: Sendable {
    public let pasta: URL
    public static let todos = ["vocals", "drums", "bass", "other", "instrumental", "harmonia"]
    public func tem(_ nome: String) -> Bool
    public func disponiveis() -> Set<String>
}

public struct PesoDoModelo: Sendable {
    public let arquivo: String
    public let tamanho: Int64
    public let sha256: String
    public var url: URL { URL(string: "https://huggingface.co/datasets/Retrobear/demucs.cpp/resolve/main/\(arquivo)")! }
}

public actor GerenciadorDePesos {                         // na própria fila serial, fora do pool cooperativo
    public static let sessaoPadrao: URLSession                // uma para o processo, sem cache, cookies nem credenciais
    public static let htdemucs = PesoDoModelo(
        arquivo: "ggml-model-htdemucs-4s-f16.bin", tamanho: 83_994_361,
        sha256: "72b17c42d308982ddb5069bc3bf48b81a5aac4cb6516e4366c0fa7cef6df0064")
    public func situacao() -> SituacaoDoPeso                // ausente, verificado ou corrompido
    public func baixar(progresso: @escaping @Sendable (Double) -> Void) async throws -> URL
    public func garantir() async throws -> URL              // baixa se faltar, sempre verifica
}
```

O tamanho e o SHA-256 vêm da API do Hugging Face (`lfs.oid` do arquivo no dataset). O mesmo dataset tem `htdemucs_6s` (54.855.129 bytes), os quatro `htdemucs_ft` (83.994.361 bytes cada) e `hdemucs_mmi` (167.294.211 bytes). Nenhum deles é usado hoje, e um modelo novo é só uma entrada a mais no catálogo.

**Responsibilities**:
- Na primeira separação sem pesos, pedir confirmação ("Baixar os pesos do htdemucs, 84 MB, do Hugging Face?"), baixar com `URLSession` para um temporário, verificar o SHA-256 com CryptoKit lendo em blocos e mover para `Modelos/`. Os pesos só são abertos pelo demucs.cpp depois de verificados.
- Converter a música para 44.100 Hz estéreo (soxr) antes da inferência. Gravar os stems em float32 (diferença registrada: o Demucs em Python gravava PCM_16 com `--clip-mode rescale`).
- Rodar os segmentos em paralelo com junção sobreposta, como `threaded_inference.hpp`, e reportar progresso por segmento.
- `PastaDeStems` exige `vocals.wav`, com a mesma mensagem do Python: "Falta …/vocals.wav (drums.wav é opcional)".

### Componente 10: skills de produção (`RemixCore/Qualidade/Skills`, `Recursos/Skills`)

**Purpose**: dar ao planejador v2 conhecimento de produção conferido, em pedaços que ele carrega quando precisa (D24, D28).

**Formato** (compatível com a especificação Agent Skills):

```text
Recursos/Skills/
├── manifesto.json                 # nome, versão e SHA-256 de cada arquivo; conferido por teste
├── FONTES.md                      # bibliografia única, com a situação de cada fonte
├── limiares.json                  # todo número calibrável usado por lint, verificador e skills
├── forma-e-fraseado/
│   ├── SKILL.md                   # frontmatter + corpo
│   ├── references/evidencias.md   # números, estudos e ressalvas, carregado só se pedido
│   └── exemplos/                  # trechos de plano bons e ruins (.json), incluindo os planos de 27/11
└── ...
```

```markdown
---
name: tensao-e-drop
description: Como montar build, respiro e drop num remix de pista para o drop bater. Use ao planejar ou revisar builds, breques e drops, ou quando o lint ou o verificador apontar drop fraco, build repetido ou efeitos empilhados.
license: uso pessoal
metadata:
  versao: "0.1.0"
  revisado_em: "2026-11-28"
  sintomas: "arranjo-sem-tensao drop-fraco"
  ferramentas: "previa_secoes lint_musical"
---
```

Regras do formato, conferidas por teste: `name` com até 64 caracteres em `a-z`, `0-9` e hífens simples, igual ao nome do diretório; `description` com até 1.024 caracteres, dizendo o que a skill faz e quando usar; `metadata` só com textos; referências a um nível de profundidade a partir do `SKILL.md`.

**Catálogo inicial**:

| Skill | Conteúdo | Sintomas | Ferramentas relacionadas |
|---|---|---|---|
| `fluxo-do-produtor` | Como trabalhar: inspecionar a análise, esboçar, passar o lint, pedir prévia, registrar e verificar; quando parar | todos | todas |
| `forma-e-fraseado` | Frases de 8, 16 e 32 compassos; forma de pista; drop sustentado; escolha e rodízio das fontes (refrão, verso) | 5 | `inspecionar_analise(secoes)`, `lint_musical` |
| `tensao-e-drop` | Rotina build → respiro → drop; um recurso dominante por build; variedade entre builds; o que não combinar (rolo de kick com breque) | 5 | `previa_secoes`, `lint_musical` |
| `grave-808-e-kick` | Dono do grave; padrões do kick e do 808; volume; saturação; quando seguir o baixo original e quando usar graus | 3, 2 | `inspecionar_analise(harmonia)`, `previa_secoes` |
| `espaco-da-voz` | Voz acima das camadas na presença; `harmonia_original` como cama e quando tirá-la; sintes e efeitos que disputam a faixa | 6, 4 | `previa_secoes` |
| `harmonia-e-afinacao` | Tom e margem do tom; quando corrigir `tom`; acordes e `voicing`; choque por compasso; chops nas classes presentes na voz | 2 | `inspecionar_analise(harmonia, confianca)` |
| `tempo-e-groove` | Trava da grade; swing contra voz reta; tamborzão e house sobre fraseado pop; o "1" | 1 | `inspecionar_analise(confianca)` |
| `loudness-e-dinamica` | Momentary e Short-term; contraste entre seções; como ler as métricas da prévia e do verificador | 5, 6 | `previa_secoes`, `verificar_plano` |
| `voz-esticada-e-artefatos` | Razão de esticamento e transposição; stutter, loop e chops; quando a separação aparece | 4 | `inspecionar_analise(esticamento, frases_vocais)` |
| `efeitos-e-transicoes` | O que cada efeito do plano faz no áudio; corte contra cauda; divisões em potências de 2 | 5 | `lint_musical` |
| `funk-de-baile` | BPM, tamborzão, 808, breque, sirene e voz no funk. O material não cobre o gênero: pesquisa própria | 1, 3, 5 | todas |
| `house-e-vertentes` | Receitas atuais (brazilian bass, piano house, big room, garage), revistas com fontes. O material não cobre gêneros: pesquisa própria | 5 | todas |

**Roteiro de cada `SKILL.md`** (seções na ordem):
1. Quando usar (o que no pedido, no lint ou no verificador leva a esta skill).
2. O que fazer, em regras curtas no vocabulário do plano (campos, valores e seções). Cada regra leva as marcas de evidência.
3. O que evitar, com os anti-exemplos dos planos de 27/11 quando couber.
4. Exemplos de plano, bons e ruins, em `exemplos/`.
5. Como conferir: qual ferramenta e qual métrica mostram se a regra funcionou.
6. Fontes: só identificadores de `FONTES.md`.

**Padrão de evidência** (D28): cada regra termina com marcas entre colchetes, por exemplo `[validado · a validar · F12]`, `[manual · a validar · F3]` ou `[heurística · calibrável: L-DROP-MIN]`. A primeira marca é o nível do material; a segunda, a transferência; a terceira, a fonte em `FONTES.md` ou o limiar em `limiares.json`. Cada entrada de `FONTES.md` traz citação, o que foi conferido (página, tabela ou figura), situação (`conferida`, `a conferir`, `só resumo` ou `só preprint`), data e observações. Uma regra com nível `validado` ou `formalizado` só pode citar fonte `conferida`. Uma regra com número sem limiar registrado reprova o teste.

**Orçamento de tokens** (parâmetros iniciais, revistos com M5):
- Catálogo (nome e descrição de todas as skills) na instrução de sistema: até 1.500 tokens.
- `fluxo-do-produtor` vai inteiro na instrução de sistema: até 1.000 tokens.
- Corpo de cada outra skill: até 3.000 tokens (a especificação recomenda menos de 5.000) e menos de 500 linhas.
- Cada referência: até 2.000 tokens.
- Os testes offline estimam tokens por caracteres; um teste opcional (`REMIX_TESTE_GEMINI=1`) mede com a contagem de tokens da API.

**Carregamento sob demanda**: o catálogo e o `fluxo-do-produtor` vão na instrução de sistema. O corpo das outras skills só entra pela ferramenta `carregar_skill(nome, referencia?)`, que conta no orçamento de skills da sessão (Componente 11). Uma skill já carregada na sessão não é carregada de novo: a ferramenta responde que ela já está no histórico.

**Versionamento**: `metadata.versao` segue semver. Mudou o texto, muda a versão, e o `manifesto.json` guarda o SHA-256 de cada arquivo; um teste reprova hash novo com versão velha. A versão do plano registra as skills carregadas (nome, versão e hash), então um A/B entre versões de skills é possível.

**Interface**:

```swift
public struct Skill: Sendable, Identifiable {
    public let id: String                      // name do frontmatter
    public let descricao: String
    public let versao: String
    public let corpo: String
    public let referencias: [String: String]   // nome do arquivo -> conteúdo
    public let sha256: String
}

public struct CatalogoDeSkills: Sendable {
    public static func carregarDoBundle() throws -> CatalogoDeSkills     // valida formato, manifesto e evidência
    public var skills: [Skill] { get }
    public func resumoParaInstrucao() -> String                         // nome e descrição, em ordem fixa
    public func corpo(_ nome: String, referencia: String?) throws(ErroDeSkill) -> String
}

public enum ErroDeSkill: Error, Sendable, Equatable {
    case desconhecida(nome: String, disponiveis: [String])
    case referenciaDesconhecida(skill: String, disponiveis: [String])
}
```

**Responsibilities**:
- Carregar e validar as skills na inicialização. Uma skill inválida fica fora do catálogo e aparece em Diagnóstico; o planejador v2 continua com as outras.
- Gerar o resumo do catálogo sempre na mesma ordem e com os mesmos bytes para a mesma versão do bundle.
- Escrever o conteúdo é tarefa da fase Q4 (Plano de migração): rascunho a partir das Seções 3 a 5 do material, conferência das fontes, adaptação ao vocabulário do plano, exemplos reais e revisão por A/B. Regras que não ajudam no A/B saem ou viram `heurística` com aviso.

**Feito na R14 (tarefa 38, 03/12/2026).** Detalhes em `.kiro/reports/q4-r14-relatorio.md`:
- Marca de evidência: `[nível · transferência · referências]` no fim da linha. O nível é `validado`, `formalizado`, `manual` ou `heurística`; a transferência (`direta` ou `a validar`) é obrigatória menos na `heurística`; as referências são `F<n>`, separadas por vírgula, e `calibrável: L-…`. Toda linha de lista de "O que fazer" e "O que evitar", e de cada referência `.md`, leva uma marca. `validado` e `formalizado` só citam fontes `conferida`.
- A regra dos números: um algarismo numa regra (fora de trechos de código e de datas como 27/11) pede um limiar `calibrável`, salvo quando a regra é `direta` e só cita fontes `conferida` (a fonte valida aquele uso, como a janela de 3 s do Short-term). Em "O que fazer", uma regra com número que cita um limiar do tipo `skill` mostra o valor dele no texto, para o texto não divergir do `limiares.json`. Nas referências, os números descrevem as fontes e não pedem limiar.
- `limiares.json` ganhou o tipo `skill` (18 limiares, todos "a validar"), com os nomes que o lint da Q4 usa (`L-FRASE-COMPASSOS`, `L-DROP-MIN`, `L-FX-POR-BUILD`, `L-FONTE-MAX`, `L-808-VOL`, `L-HARM-FRAC`, `L-SWING-MAX`, `L-ESTICAMENTO-MIN` e `-MAX`, e os de gênero). O lint pode citar os limiares que já existiam no lugar dos nomes do Algoritmo 9: `L-BAIXO-CONFIANCA-MIN` no lugar de `L-BAIXO-CONF` e `L-GRADE-LOCAL-CONTRASTE-MIN` no lugar de `L-GRADE-CONTRASTE`.
- O frontmatter é um subconjunto de YAML: `chave: valor` numa linha e o `metadata` com chaves indentadas em dois espaços. Um valor sem aspas que um leitor de YAML leria como número, booleano ou nulo, ou que tem ": " ou " #", não é texto. Os campos aceitos são os da especificação (`name`, `description`, `license`, `compatibility`, `metadata`, `allowed-tools`).
- `Skill.sha256` é o SHA-256 das linhas "<caminho> <sha256 do arquivo>" de todos os arquivos, em ordem de caminho. O manifesto guarda o SHA-256 e os tokens de cada arquivo da versão em uso; "hash novo com versão velha reprova" é o retrato das versões em `SkillsTests` (versão e hash de cada skill, e o hash do resumo para a versão do bundle), que reprova quando o hash muda e a versão fica.
- O resumo é uma linha de cabeçalho com a versão do bundle e "- <nome>: <descrição>" por skill, em ordem de nome. A skill inválida fica em `foraDoCatalogo` com "Skill <nome> fora do catálogo: <motivos>."; mostrar essa lista no painel Diagnóstico fica para a 40.6, que monta a área de skills da tela.

### Componente 11: ferramentas do LLM v2 (`RemixCore/Qualidade/Ferramentas`)

**Purpose**: deixar o planejador v2 conferir o que está fazendo antes de registrar o plano (D25).

**Catálogo**:

| Ferramenta | Parâmetros | Saída | Custo |
|---|---|---|---|
| `obter_schema_plano` | nenhum | Schema da música e do plano formato 2 (texto JSON) | Local |
| `carregar_skill` | `nome` (enum do catálogo), `referencia` (opcional, enum dos arquivos da skill) | `{"nome", "versao", "conteudo"}` | Local; orçamento de skills |
| `inspecionar_analise` | `aspecto` (`secoes`, `frases_vocais`, `harmonia`, `confianca` ou `esticamento`), `secoes` (opcional, ids), `bpm_alvo` (só em `esticamento`) | JSON do aspecto (Modelo 8) | Local |
| `lint_musical` | `plano_json` (texto) | `{"achados": [...], "resumo": {...}}` (Modelo 11) | Local |
| `previa_secoes` | `plano_json`, `secoes` (texto, como o preview parcial), `com_audio` (só com o áudio experimental ligado) | Métricas v2 por seção e por compasso, mais o `id_previa` (Modelo 8) | Render no motor, até 32 compassos; orçamento de prévias |
| `ouvir_previa` (experimental) | `id_previa`, `compasso_inicial`, `compassos` | Bloco de áudio mono curto e o texto do contexto (seção, compassos e o que observar) | 32 tokens por segundo; desligada por padrão (D26) |
| `registrar_plano` | `plano_json` | Validação (erros bloqueiam), avisos e resumo do lint | Local |
| `verificar_plano` | nenhum (usa o último plano registrado) | Relatório do verificador, com portões e reparos sugeridos (Modelo 11) | Render inteiro no motor; orçamento de verificações |

Regras das saídas: unidades no nome do campo (`lufs_short_term`, `atraso_ms`), números com 1 ou 2 casas, identificadores de seção e de prévia no lugar de caminhos de arquivo, e textos em português.

Saída de `inspecionar_analise` por aspecto (dados da análise v1 e dos detalhes, Modelo 8):

| Aspecto | O que devolve |
|---|---|
| `secoes` | Todas as seções com id, rótulo, início, compassos, energia e vocal, sem o corte de 8 compassos do resumo atual; frases de 4 compassos de cada seção; se o comprimento é múltiplo de 8 |
| `frases_vocais` | Para as seções pedidas: frases da voz e pausas de pelo menos 120 ms, em `[compasso, tempo]`; fração de compassos com voz; pontos de corte seguros no começo e no fim |
| `harmonia` | Por compasso das seções pedidas: acorde e margem da terça, nota do baixo da análise, nota do segundo estimador e confiança, classes mais fortes da voz e da harmonia |
| `confianca` | Tom com os 3 melhores candidatos e a margem; trava da grade por bloco de 8 compassos (atraso e contraste) e blocos sem trava; força do grave por tempo; afinação de referência |
| `esticamento` | Para o `bpm_alvo`: razão de BPM de cada seção, se fica na faixa confortável (0,9× a 1,12×, a mesma da validação), e as seções de voz exposta onde a razão é maior |

**Orçamento padrão** (`OrcamentoV2.padrao`, parâmetros iniciais e configuráveis, revistos com M5): 16 chamadas de modelo, 40 execuções de ferramenta, 8 skills, 4 prévias de até 32 compassos, 2 verificações e 3 trechos de áudio de até 15 s cada. Uma ferramenta sem orçamento responde com o motivo e não executa.

**Critério de parada**, na ordem:
1. Cancelamento.
2. O último plano registrado é válido e a última verificação dele passou nos portões.
3. Sem progresso: dois registros seguidos com a mesma impressão digital de achados (lint e verificação).
4. O modelo terminou sem chamar ferramenta.
5. Orçamento de chamadas de modelo esgotado.

O resultado é o melhor plano da sessão: o que passou na verificação com menos achados fortes do lint; no empate, o mais recente. Sem verificação, vale o último plano válido.

**Instrução de sistema do v2** (`PROMPT_SISTEMA_V2`, em `Recursos/Prompts/`): a descrição do formato do plano do `PROMPT_SISTEMA` atual, sem as receitas de estilo (que viram skills), o corpo de `fluxo-do-produtor`, o catálogo de skills e as regras de uso das ferramentas e do orçamento.

**Interface**:

```swift
public struct OrcamentoV2: Codable, Sendable, Equatable {
    public var chamadasDeModelo = 16, execucoesDeFerramenta = 40, skills = 8
    public var previas = 4, compassosPorPrevia = 32, verificacoes = 2
    public var trechosDeAudio = 3, segundosPorTrecho = 15.0
    public static let padrao = OrcamentoV2()
}

public struct FerramentasV2: Sendable {
    public init(motor: MotorNativo, skills: CatalogoDeSkills, audioExperimental: Bool)
    public func declaracoes(flags: Set<FlagDoMotor.ID>) -> [DeclaracaoDeFerramenta]
    public func executar(_ chamada: ChamadaDeFuncao, contexto: ContextoDaSessaoV2,
                         orcamento: inout ConsumoDoOrcamento) async throws -> ResultadoDeFerramenta
}

public struct ResultadoDeFerramenta: Sendable {
    public let texto: String                   // JSON ou mensagem, sempre presente
    public let audio: TrechoParaLLM?           // só em ouvir_previa
}
```

**Responsibilities**:
- Executar as ferramentas localmente, sem rede, salvo o render no motor.
- Nunca deixar o resultado de uma ferramenta mudar o plano registrado: só `registrar_plano` registra.
- Registrar cada chamada, argumento resumido, resultado resumido, consumo do orçamento e tempo em `sessao-llm.jsonl` no render.
- Recusar argumentos inválidos com uma mensagem que diga o formato esperado, sem lançar erro para o loop.

**Feito na R15 (tarefas 39 e 40, 03 e 04/12/2026).** Detalhes em `.kiro/reports/q4-r15-relatorio.md`:
- Lint: o papel da seção sai do nome, porque o plano não tem campo de tipo ("breque" antes de "break"; "build", "subida" e "pre_drop" antes de "drop"). `L-TOM-SEM-MARGEM` é achado do plano inteiro, com `secoes` vazio. Três limiares novos do tipo `skill`, "a validar": `L-BUILDS-IGUAIS-MIN` (2), `L-ROLO-SEMICOLCHEIAS` (4) e `L-KICK-808-COINCIDENCIA` (1). `L-KICK-808` dispara quando toda nota do 808 cai sob um kick, com os dois padrões em 32 passos, e não roda com `F-GRAVE-DUCK` nem com `grave.dono` igual a kick, 808 ou baixo.
- `carregar_skill` recusa o `fluxo-do-produtor`, que já vai inteiro na instrução de sistema. `verificar_plano` renderiza o plano inteiro dentro da sessão, no MotorNativo do job.
- `ouvir_previa` manda um WAV PCM16 mono de 16 kHz como bloco `{"type": "audio", "data", "mime_type": "audio/wav"}` dentro de `function_result.result`. O veredito é o texto do turno do modelo seguinte e só vai ao registro e ao Diagnóstico. O 400 que cita o áudio (Error Scenario 19) tira os blocos de áudio do histórico e reenvia; a nova tentativa conta como chamada de modelo.
- Pipeline com `.geminiV2` (desvio do Componente 6, que pede o verificador só com `verificar`): o verificador roda em todo render inteiro, porque a revisão do v2 parte do relatório dele; a revisão só roda com o relatório reprovado e orçamento de modelo sobrando, e só fica se a dívida cai sem portão duro reprovado; o loop de crítica clássico não roda.
- `sessao-llm.jsonl` termina cada sessão (a do planejamento e a da revisão) com uma linha `"tipo": "resumo"`: papel, motivo da parada, registro, consumo, skills e vereditos de áudio. O Diagnóstico a lê ao reabrir o render.
- O `store` de Ajustes ▸ Qualidade vale para o v2. O clássico segue com `store=false`: é a linha de base do A/B, e o resultado dele não devolve os ids das interações para apagar.

### Componente 12: motor v2, verificador e reparo (`RemixMotor/render`, `RemixCore/Qualidade/Verificador`)

**Purpose**: aplicar as correções de qualidade como flags independentes e conferir cada render antes de entregá-lo (D22, D25).

**Flags iniciais** (todas começam `experimental`; números entre parênteses são calibráveis e moram em `limiares.json`):

| Flag | Sintoma-alvo | O que muda | Buses e etapas que pode alterar | Base (seção "Qualidade: ciência aplicada") |
|---|---|---|---|---|
| `F-GRAVE-DUCK` | 3 | Abaixa o 808 sob o kick também no kit funk (profundidade e recuperação calibráveis) ou respeita `secoes[].grave.dono` | `baixo`, master | Exclusão mútua do grave |
| `F-GRAVE-SAT-MULTIBANDA` | 3 | Saturação da bateria e do 808 só acima de um crossover, em paralelo, com o sub limpo | `bateria`, `baixo`, master | Efeitos sem sub-grave |
| `F-MASTER-DINAMICO` | 5, 6, 3 | Limita a redução de ganho do limiter, tira a segunda passada de compensação e revê o alvo de LUFS do funk por A/B | master | Master menos espremido |
| `F-VOZ-POR-SECAO` | 6 | Ganho da voz por seção em Short-term contra a música da seção, e desmascaramento dinâmico das camadas novas em 1,6–4 kHz quando a voz está ativa | `vocal`, `sintes`, `harmonia`, `chops`, `fx`, master | Espaço da voz |
| `F-FX-SEM-SUB` | 3 | Passa-alta nos efeitos (riser, sirene, reverbs e delays) | `fx`, `sintes`, `chops`, master | Efeitos sem sub-grave |
| `F-BREQUE-COM-CAUDA` | 5 | No breque, mantém a cauda de eco ou reverb em médios e agudos, ou segue `secoes[].breque` | `fx`, `vocal`, master | Corte contra cauda |
| `F-ESTICAR-CONTINUO` | 4 | Uma passada do Rubber Band por região contínua, com mapa de quadros-chave nos inícios de compasso, no lugar do compasso a compasso; emenda de potência complementar onde houver corte | `vocal`, `bateria`, `harmonia`, `chops`, master | Costuras e emendas |
| `F-ESTICAR-OPCOES` | 4 | Motor (R2 ou R3) e opções por stem escolhidos por A/B | os mesmos de `F-ESTICAR-CONTINUO` | Medição da triagem (opções sem efeito no R3) |
| `F-CHOPS-LIMITE` | 4, 2 | Limita a transposição de cada sílaba (limite calibrável) e prefere sílabas mais próximas | `chops`, master | Hipótese da triagem |
| `F-SWING-VOCAL` | 1 | Limita o swing quando a voz é reta ou aplica o mesmo atraso às semicolcheias da voz | `vocal`, master | Ataques da voz na grade |
| `F-GRADE-LOCAL` | 1 | Fase da grade refinada por bloco onde a trava cai | análise (detalhes) e todos os buses que usam a grade | Ataques da voz na grade |
| `F-BAIXO-ROBUSTO` | 2 | Nota do baixo por compasso com segundo estimador de fundamental e confiança; o 808 recua para tônica ou quinta quando a confiança é baixa | `baixo`, MIDI, master | Choque harmônico |
| `F-TOM-CONFIANCA` | 2 | Graus, chops e melodias usam as classes presentes na voz e na harmonia quando a margem do tom é baixa | `chops`, `sintes`, `baixo`, MIDI, master | Choque harmônico |
| `F-AFINACAO-REFERENCIA` | 2 | Afinação da síntese pela afinação de referência medida | todos os buses sintetizados, master | Medição da triagem (não necessária nas duas músicas) |

`F-GRADE-LOCAL` muda a grade da análise, que alimenta todo o render. Por isso ela é a única flag que exige uma análise com detalhes v2 e não entra em combinação com outras no mesmo A/B antes de ser aprovada sozinha.

**Verificador pós-render** (Algoritmo 10):
- Portões duros (reprovam sempre): amostra NaN ou infinita; comprimento diferente do esperado; pico de amostra acima do teto; true peak acima do teto mais uma margem calibrável; seção com `vocal` diferente de `nenhum` e voz ausente.
- Portões suaves (reprovam e pedem reparo): impacto do drop abaixo do limiar; build mais alto que o drop seguinte em Short-term; SMR da voz abaixo do limiar em mais de uma fração dos compassos; kick e 808 somando sub acima do limiar; choque por compasso acima do limiar; queda nas emendas acima do limiar; atraso da grade acima do limiar em seção usada como fonte.
- Todos os limiares dos portões suaves são calibráveis (D28). Os valores iniciais saem da distribuição medida na linha de base (Q1) e só ficam depois do A/B.

**Reparos determinísticos** (só editam o plano; cada edição é validada antes de virar versão "reparo"):

| Portão | Reparo |
|---|---|
| Kick e 808 somando sub | Baixa o `volume` do 808 um passo, até o mínimo da faixa; no formato 2, define `grave.dono` |
| Choque do 808 em compassos de baixo com baixa confiança | Troca `seguir_original` por `graus` com a tônica nos compassos afetados |
| SMR da voz baixo | Tira `harmonia_original` da seção, ou baixa um passo o `volume` da camada de sinte mais alta |
| Build mais alto que o drop | Tira um efeito do build (na ordem `sirene`, `riser`, `rolo_de_caixa`) |
| Impacto do drop baixo | Garante `pausa_antes_do_drop` (ou `breque` no formato 2) no build anterior e tira o rolo de kick do último compasso |

Feito na 33.7 (`Qualidade/Verificador/Reparos.swift`): cada portão suave que reprovou ganha o reparo da linha dele, na ordem do relatório, e uma edição que deixaria o plano inválido não entra. O passo de volume é 0,1, até o mínimo de 0,2. O choque troca `seguir_original` por `graus: [1]` na seção inteira, porque o plano não tem graus por compasso. O impacto do drop só garante a pausa: o plano não tem um "rolo de kick" para tirar, porque o kick é um padrão da seção. `grave.dono` e `breque` entram com as flags deles (34.1 e 34.12). Os portões que só avisam (limiar "a validar") e os duros não pedem reparo. Com a medida atual (`grave_soma_menos_808_db`, a soma menos o 808), baixar o 808 tende a subir o número, e o laço descarta a rodada; o A/B da 34.3 decide se a linha muda.

Feito na 34.1 (R10): com a F-GRAVE-DUCK entre as flags do job, o reparo do grave somado põe `{"dono": "kick", "ducking": 1}` na seção, a exclusão mútua (o baixo some no ataque de cada kick), e não baixa o 808; sem a flag, o reparo é o de antes. `reparar` e o laço recebem as flags do job.

**Flags da Q2 feitas na R10** (01/12/2026; só código e testes, sem o A/B):
- **Os outros buses não mudam.** As flags do grave (F-GRAVE-DUCK e F-GRAVE-SAT-MULTIBANDA) mudam a bateria ou o baixo, que entram na base e na música de que saem os ganhos da harmonia, dos chops, dos sintes, dos efeitos e da voz. Com elas, o render calcula o grave sem as flags como sempre e tira dele esses ganhos; o grave com as flags sai de cópias da bateria, do baixo e do 808 feitas antes do bombeado e da pegada, e vai ao master numa segunda música, com as mesmas varreduras e pausas da primeira. É isso que faz a Propriedade 28 valer para elas.
- **F-GRAVE-DUCK** (`render/flags/grave_duck.*`): sem `grave`, o 808 abaixa sob o kick em todo kit com `L-GRAVE-DUCK-PROFUNDIDADE` e `L-GRAVE-DUCK-RECUPERACAO-S`, que começam nos valores do 808 no house (0,65 e 60 ms); no funk, depois da pegada. Com `grave`, segue o Modelo 9. No house sem o campo, a flag dá o render sem flags.
- **F-GRAVE-SAT-MULTIBANDA** (`render/flags/grave_sat.*`): só no funk, onde a pegada satura. O Distortion da bateria e o do 808 viram uma saturação que divide o sinal em `L-GRAVE-SAT-CROSSOVER-HZ` (Butterworth de 2ª ordem ida e volta, que soma o sinal de volta): abaixo, o ganho do drive sem saturar; acima, metade seco e metade saturado, e o que a saturação gera abaixo do crossover sai de novo. Cada bus sai com a energia da pegada sem a flag.
- **F-MASTER-DINAMICO** (`render/flags/master_dinamico.*`): o limiter tira no máximo `L-MASTER-DINAMICO-REDUCAO-MAX-DB` no maior pico do detector dele (a normalização baixa o resto, então o master pode ficar abaixo do alvo), não há segunda passada, e o alvo do funk é `L-MASTER-DINAMICO-LUFS-FUNK`.

**Flags da Q2 feitas na R11** (02/12/2026; só código e testes, sem o A/B). Cada uma passa sozinha nas Propriedades 27 e 28, com os ganhos dos outros buses tirados da música sem a flag:
- **F-VOZ-POR-SECAO** (`render/flags/voz_por_secao.*`): a voz tem um ganho por seção, que põe o Short-term mediano dela a `L-VOZ-POR-SECAO-ALVO-FUNK-LU` (0) ou `L-VOZ-POR-SECAO-ALVO-HOUSE-LU` (+1) da música da seção, a até `L-VOZ-POR-SECAO-DESVIO-MAX-DB` (6 dB) do ganho único do render sem a flag; e a faixa de 1,6 a 4 kHz da harmonia, dos chops, dos sintes e do fx abaixa `L-VOZ-DESMASCARAR-DB` (6 dB) onde a voz está ativa.
- **F-FX-SEM-SUB** (`render/flags/fx_sem_sub.*`): a sirene, o riser e o molhado dos chops e dos sintes perdem o que fica abaixo de `L-FX-SEM-SUB-CROSSOVER-HZ` (120 Hz). O impacto fica de fora, porque o sub dele é o golpe do drop.
- **F-BREQUE-COM-CAUDA** (`render/flags/breque_com_cauda.*`): o breque (o do campo `secoes[].breque`, ou o da `pausa_antes_do_drop`, que vale 1 tempo com cauda) cala a música e o fx, e a cauda de um reverb do último tempo, acima de `L-BREQUE-CAUDA-CORTE-HZ` (250 Hz) e com `L-BREQUE-CAUDA-MOLHADO` (0,3), soa no fx até o drop. Os buses de instrumento só calam no breque da pausa, como sem a flag; no do campo, eles ficam como sem a flag, para a Propriedade 28 valer, e o A/B decide se passam a calar.

**Flags da Q3 feitas na R12** (03/12/2026; só código e testes, sem o A/B). As duas flags de esticamento mudam os buses que vêm dos stems (voz, bateria original, harmonia), que entram na base e na música de que saem os ganhos dos outros buses; então o render estica duas vezes (a passada sem a flag para os ganhos de `sintes`, `fx` e `baixo`, que elas não declaram, e a passada com a flag para a saída e o master), como as flags do grave da R10, e as Propriedades 27 e 28 valem:
- **F-SWING-VOCAL** (`render/flags/swing_vocal.*`): a voz recebe o mesmo atraso das semicolcheias ímpares da grade (uma fração de `L-SWING-VOCAL-FRACAO`, 1, do swing), para os ataques da voz caírem na grade nova; é uma reamostragem linear por trecho dentro de cada compasso, com as bordas fixas. Escolhida a segunda opção do design ("aplica o mesmo atraso"), porque a primeira ("limita o swing") mudaria as partes novas. Fica só no bus vocal depois do ganho, então não precisa do esticamento duplo.
- **F-CHOPS-LIMITE** (`render/flags/chops_limite.*`): a transposição de cada chop para em `L-CHOPS-LIMITE-SEMITONS` (7, no lugar dos 12 do pedalboard) e o chop escolhe entre todas as sílabas da seção a mais próxima do alvo. Os chops entram na música dos ganhos do fx e da voz, então o render os programa duas vezes (sem a flag para os ganhos, com a flag para a saída e o master).
- **F-ESTICAR-OPCOES** (`render/flags/esticar_opcoes.*`): o esticamento da voz, da bateria original e da harmonia passa para o motor R2 (faster) do Rubber Band (`L-ESTICAR-OPCOES-MOTOR-R2`, 1), onde as opções por stem (transiente e detector) mudam a saída; no R3 (finer) elas não mudam nada (medido na triagem). Os chops seguem no R3.
- **F-ESTICAR-CONTINUO** (`render/flags/esticar_continuo.*`): cada região de compassos de origem consecutivos (a voz normal e em loop, a bateria original e a harmonia sem repetição) é esticada numa passada só, no lugar do compasso a compasso, então as emendas internas da região não afundam o envelope (na música de teste, a queda mediana nas emendas da voz sobe de −15,0 para −12,4 dB). Feito com fator único por região (o mapa de quadros-chave para compassos não uniformes e a emenda de potência complementar nos cortes ficam para depois do A/B); os chops e as regiões com corte seguem o compasso a compasso.

**Flags da Q3 feitas na R13** (03/12/2026; só código e testes, sem o A/B). As quatro leem os detalhes da análise (Modelo 8), que o render e o MIDI recebem em "detalhes" nas opções (ABI 6); sem eles, cada uma é desligada com o aviso "Flag <id> ignorada: a análise não tem os detalhes." (Error Scenario 21). O pipeline ainda não calcula os detalhes para o render, então no app elas ficam desligadas com o aviso até isso entrar, junto da candidata com flags do `prepararAB`:
- **Contrato do MIDI** (decisão do condutor da R13, tarefa 36.11): o `rm_exportar_midi` ganhou `opcoes_json`, com as mesmas "flags" do render, resolvidas pelo mesmo `flags::resolver` (flag desconhecida e "perfil" são `RM_ERRO_ENTRADA`; a flag sem o pré-requisito fica de fora), e "detalhes". Sem flags, o MIDI sai igual ao de antes, byte a byte. Só as flags harmônicas mudam o MIDI (a F-BAIXO-ROBUSTO e a F-TOM-CONFIANCA), porque o render e o MIDI usam as mesmas funções de notas; o pipeline passa ao MIDI as flags do render.
- **F-BAIXO-ROBUSTO** (`render/flags/baixo_robusto.*`): num compasso com confiança (`baixo[].confianca`) abaixo de `L-BAIXO-CONFIANCA-MIN` (0,5), a nota do baixo vira a do segundo estimador quando a da análise é um harmônico dela (a mesma classe, a quinta ou a terça maior acima), ou recua para a tônica ou a quinta do tom em uso. Em S7 de "Guess", os 10 compassos em que a análise diz Sol e o pYIN diz Dó passam a Dó.
- **F-TOM-CONFIANCA** (`render/flags/tom_confianca.*`): com a margem do tom abaixo de `L-TOM-MARGEM` (0,05), um grau cuja classe não está entre as fortes da harmonia e da voz passa para o mesmo grau do candidato rival, a um semitom, quando ele está entre elas; a escala vale para os graus do baixo, dos sintes e dos chops. Em "Guess", Dó menor vira Dó menor harmônica.
- **F-GRADE-LOCAL** (`render/flags/grade_local.*`, `alteraAnalise`): os inícios dos compassos de cada bloco de 8 andam a fase dele, o atraso medido onde a trava segura (contraste de pelo menos `L-GRADE-LOCAL-CONTRASTE-MIN`, 2) e o da reta dos blocos travados onde ela cai. A fase vale em todo bloco, e não só onde a trava cai, para a grade não saltar na borda da trava. A análise refinada entra no render com um cache de compassos só dele, porque a chave do cache compartilhado não tem a grade. Em "Hot & Sexy", a bateria medida de novo na grade refinada fica a até 1 ms dela nos blocos travados (eram de −7 a +11 ms), e os compassos 80–97, sem trava, andam de 12,9 a 16,2 ms.
- **F-AFINACAO-REFERENCIA** (`render/flags/afinacao_referencia.*`): conferida a afinação de referência das quatro músicas na 36.15, "I'm your girl right" tem 9,2 cents, acima de `L-AFINACAO-REFERENCIA-CENTS` (5, o critério com que a triagem a descartou), então a flag entrou: a síntese do baixo, dos sintes e dos chops sobe `afinacao_cents` / 100 semitons; abaixo do limiar, nada muda. A medida (60 bins por oitava) só vê de −10 a +10 cents.
- **As flags harmônicas e a segunda programação.** A F-BAIXO-ROBUSTO, a F-TOM-CONFIANCA e a F-AFINACAO-REFERENCIA mudam o baixo, que entra na base, e os sintes e os chops, que entram na música dos ganhos; o render programa essas partes duas vezes (sem as flags para os ganhos, com as flags para a saída e o master), pelo caminho do grave com as flags da R10, e as Propriedades 27 e 28 valem.
- **Todas as flags juntas.** A Propriedade 28 ganhou o caso das flags sem `alteraAnalise` todas ligadas: o render termina com todas efetivas e cada bus sai com o tamanho de sempre. Ele achou um erro da combinação: uma flag do grave (ou harmônica) com uma do esticamento deixava a bateria com as flags vazia; a correção soma a bateria programada com a saturação da flag (ou a de sempre) ao original esticado com a flag (ou o de sempre). Na combinação, as flags de esticamento ainda trocam a voz inteira depois da F-VOZ-POR-SECAO e da F-SWING-VOCAL, que perdem o efeito nela; isso fica para o checkpoint da Q3 (37), que combina as flags aprovadas.

**Interface**:

```swift
// Sem `PerfilDoMotor` desde a R9: o job e o render levam só `flags: Set<FlagDoMotor.ID>`.

public struct FlagDoMotor: Codable, Sendable, Identifiable {
    public let id: String                      // "F-GRAVE-DUCK"
    public let sintomas: [Int]                 // 1 a 6, na ordem da triagem
    public let busesAlterados: Set<String>     // inclui "master" quando o master muda
    public let alteraAnalise: Bool
    public var estado: EstadoDaFlag            // .experimental, .aprovada, .padraoDoV2
}

public struct Verificador: Sendable {
    // 33.6: o master entra como `SinalDoMaster` (tamanho e amostras finitas), o plano é o renderizado já decodificado, e sem detalhes da
    // análise o portão do atraso da grade não roda; um limiar que falta no limiares.json é erro
    public func verificar(_ metricas: MetricasV2, master: SinalDoMaster, plano: Plano, analise: Analise,
                          detalhes: DetalhesDaAnalise?, limiares: Limiares) throws -> RelatorioDoVerificador
    public func reparar(_ plano: JSONValor, relatorio: RelatorioDoVerificador, analise: Analise,
                        stems: Set<String>?) -> (plano: JSONValor, reparos: [ReparoAplicado])?
}
```

**Responsibilities**:
- Garantir que o render sem flags não passe por nenhum desvio e continue igual ao de antes da Q2 (Propriedade 27), e que cada flag só altere os buses declarados (Propriedade 28).
- Rodar no máximo 2 rodadas de reparo determinístico por render. Depois disso, o planejador v2 recebe o relatório se ainda houver orçamento; o clássico nunca recebe.
- Entregar o render mesmo reprovado nos portões suaves, com os achados no painel Diagnóstico. Um portão duro reprovado vira erro do job.

### Componente 13: teste A/B cego (`RemixCore/Qualidade/AB`, `RemixStudio/Views/AB`)

**Purpose**: decidir paridade e qualidade pelo ouvido de um único ouvinte, com cegueira e controles (D27).

**Tipos de sessão**:
- **ABX (paridade)**: para cada música e versão, X é sorteado entre A (render do Python) e B (render nativo sem flags). O ouvinte diz se X é A ou B. Aprovação: o número de acertos não é significativamente maior que o acaso (binomial unilateral, α = 0,05). Como "não distinguiu" não prova igualdade, a paridade também exige as tolerâncias numéricas.
- **Preferência pareada (qualidade)**: A é a linha de base (o render sem flags ou o Python) e B é a candidata (uma flag, o planejador v2, uma versão de skill). Cada ensaio mostra X e Y, com lados sorteados. O ouvinte escolhe o melhor no geral e dá uma nota comparativa por sintoma, de −2 (X muito melhor) a +2 (Y muito melhor), com 0 para sem diferença.

**Preparo**:
- Trechos: com o mesmo plano, a mesma faixa de amostras nas duas versões (por exemplo, o último build e os 8 primeiros compassos do drop seguinte). Com planos diferentes, trechos do mesmo papel (último build e começo do drop, break), com a mesma duração.
- Loudness igualada pelo LUFS integrado de cada trecho, só com atenuação, até o trecho mais baixo. Nenhum limiter é aplicado. A diferença que sobra fica registrada e não passa de 0,1 LU (tolerância de projeto).
- Sorteio com o PCG64 e uma semente guardada na sessão: ordem dos ensaios, lados e, no ABX, a identidade de X.
- Repetições: cada par aparece R vezes (padrão 3), metade com cada lado. Dois ensaios de controle por sessão mostram o mesmo estímulo dos dois lados, para medir viés de lado e consistência.
- Músicas: padrão de 4, as que já existem nas sessões locais ("Guess", "Hot & Sexy", "Danceteria" e "I'm your girl right"). "Danceteria" e "I'm your girl right" só entram depois da separação nativa ou com stems prontos.

**Linha de base**: os dois remixes de 27/11 entram como o primeiro conjunto. Eles servem ao ABX contra o render nativo sem flags dos mesmos planos (paridade) e como linha de base das primeiras sessões de qualidade.

**Resumo estatístico** (Algoritmo 11): por comparação e por sintoma, o número de vitórias da candidata, a proporção com intervalo de 95% de Clopper-Pearson e o p da binomial exata unilateral (empates fora). Também mostra a consistência entre repetições, o viés de lado nos controles e, quando houver, a concordância dos vereditos de áudio do LLM com o ouvinte. Referência para o tamanho da sessão (cálculo exato da binomial com p = 0,5): com 8 ensaios, são precisas 7 vitórias para p ≤ 0,05 (p ≈ 0,035); com 12, 10 vitórias (p ≈ 0,019); com 16, 12 vitórias (p ≈ 0,038).

**Regra de decisão de uma correção**: aprovada quando, em N músicas (padrão 4) e R repetições, a candidata vence no sintoma-alvo com p ≤ 0,05 e nenhum outro sintoma piora com p ≤ 0,05 na direção contrária, e o ouvinte confirma ao ver o resumo. Uma flag aprovada vira `aprovada`; vira `padrão do v2` na fase Q5, depois do A/B das flags aprovadas juntas.

**Interface**:

```swift
public enum TipoDeSessaoAB: String, Codable, Sendable { case abx, preferencia }

public struct SessaoAB: Codable, Sendable, Identifiable {
    public let id: UUID
    public let tipo: TipoDeSessaoAB
    public let semente: UInt64
    public var estimulos: [EstimuloAB]         // origem completa, trecho, LUFS e ganho de igualação
    public var ensaios: [EnsaioAB]             // par, lado, repetição, controle e resposta
    public var revelada: Bool
}

public enum PreparoAB {
    public static func preparar(_ pedido: PedidoDeSessaoAB, motor: MotorNativo) async throws -> SessaoAB
}

public func resumir(_ sessao: SessaoAB) -> ResumoAB
```

**Responsibilities**:
- Nunca mostrar rótulo, origem, nome de arquivo nem duração diferente antes de `revelada`. A tela usa só "X" e "Y".
- Gravar cada resposta assim que dada (temporário e rename), para que uma sessão interrompida continue de onde parou.
- Tocar X e Y com troca sincronizada (mesma posição) quando os trechos têm a mesma duração e o mesmo começo musical; nos outros casos, tocar em sequência.
- Manter o mapa oculto dentro de `sessao.json`. Só a tela de resumo o lê.

## Data Models

### Modelo 1: análise (`Analise`)

```swift
public enum Modo: String, Codable, Sendable { case maior, menor }

public struct Tonalidade: Codable, Hashable, Sendable {
    public var tonica: Int                 // classe de altura 0...11 (0 = Dó)
    public var modo: Modo
    public var nome: String { "\(Notas.nomes[tonica]) \(modo.rawValue)" }
    public var camelot: String             // 8A = Lá menor, 8B = Dó maior
}

public struct Secao: Codable, Hashable, Sendable {
    public var id: String                  // "S1", "S2"...
    public var rotulo: String              // A, B, ..., Z, AA, AB...
    public var compassoInicio: Int         // chave JSON compasso_inicio
    public var compassos: Int
    public var energia: Double             // 0...1, relativa às outras seções
    public var vocal: Double               // fração dos compassos com vocal, 0...1
}

public enum QualidadeDoAcorde: String, Codable, Sendable { case maior, menor, cinco = "5", indefinida = "" }

public struct Acorde: Codable, Hashable, Sendable {  // no JSON é um par: [tonica, qualidade]
    public var tonica: Int                 // -1 = compasso sem harmonia
    public var qualidade: QualidadeDoAcorde
}

public struct Analise: Codable, Hashable, Sendable {
    public var bpm: Double
    public var tonalidade: Tonalidade
    public var iniciosCompasso: [Double]   // segundos; n_compassos + 1 valores
    public var secoes: [Secao]
    public var duracao: Double
    public var notasBaixo: [Int]           // -1 = indefinida
    public var acordes: [Acorde]
    public var nCompassos: Int { iniciosCompasso.count - 1 }
}
```

**Validation Rules**:
- `iniciosCompasso` é estritamente crescente e tem pelo menos 2 valores.
- As seções são contíguas: a primeira começa no compasso 0, cada `compassoInicio` é o fim da anterior e a última termina em `nCompassos`. A primeira seção pode ter menos de 4 compassos (anacruse).
- `notasBaixo` e `acordes` têm `nCompassos` itens quando não estão vazios. `notasBaixo` contém -1 ou um valor de 0 a 11.
- Formato JSON: exatamente o de `Analise.para_dict()`, então o cache do Python e o nativo têm o mesmo formato (por exemplo, `"acordes": [[5, "5"], [5, "maior"], [2, "menor"]]`).

### Modelo 2: plano (`Plano`)

```swift
public enum Kit: String, Codable, Sendable { case house, funk }
public enum ModoVocal: String, Codable, Sendable { case normal, loop, stutter, nenhum }
public enum Efeito: String, Codable, Sendable {
    case filtroAbrindo = "filtro_abrindo", filtroFechando = "filtro_fechando", riser, virada
    case pausaAntesDoDrop = "pausa_antes_do_drop", reverbNoVocal = "reverb_no_vocal", sirene
    case roloDeCaixa = "rolo_de_caixa", impacto
}
public enum TimbreDoBaixo: String, Codable, Sendable { case sintetizado, b808 = "808", slap }
public enum Instrumento: String, Codable, Sendable { case supersaw, pluck, piano, orgao }
public enum Papel: String, Codable, Sendable { case acordes, arpejo, melodia }
public enum Voicing: String, Codable, Sendable { case triade, cinco = "5", setima = "7" }

public struct Baixo: Codable, Hashable, Sendable {
    public var padrao = ""; public var graus = [1]; public var timbre = TimbreDoBaixo.sintetizado
    public var seguirOriginal = false; public var volume = 1.0
}
public struct Chops: Codable, Hashable, Sendable {
    public var padrao: String; public var graus = [1]; public var fonte = ""; public var volume = 1.0
}
public struct Sinte: Codable, Hashable, Sendable {
    public var instrumento: Instrumento; public var papel = Papel.acordes; public var padrao = ""
    public var graus: [Int] = []; public var oitava = 0; public var voicing = Voicing.triade
    public var seguirOriginal = true; public var volume = 1.0
}
public struct SecaoDoPlano: Codable, Hashable, Sendable {
    public var nome: String; public var compassos: Int; public var fonte = ""
    public var vocal = ModoVocal.nenhum; public var loopCompassos = 2; public var bateriaOriginal = false
    public var kick = ""; public var clap = ""; public var hat = ""; public var perc = ""
    public var baixo = Baixo(); public var fx: [Efeito] = []; public var harmoniaOriginal = false
    public var chops: Chops?; public var sintes: [Sinte] = []
}
public struct Plano: Codable, Hashable, Sendable {
    public var bpm: Double; public var transporSemitons = 0; public var secoes: [SecaoDoPlano]
    public var justificativa = ""; public var kit = Kit.house; public var tom: Tonalidade?; public var swing = 0.0
    public var totalCompassos: Int { secoes.reduce(0) { $0 + $1.compassos } }
    public func filtrarSecoes(_ selecao: String) throws -> Plano   // por nome ou índice 1-based
}
```

**Validation Rules**:
- O `Plano` só é decodificado depois de `validarPlano` aprovar o JSON cru. A decodificação segue `Plano.de_dict`, inclusive a semântica do `or` do Python: `fonte` nula vira `""`, `baixo` nulo vira `{}`, `baixo.graus` vazio ou nulo vira `[1]`, `chops.graus` vazio vira `[1]`, `sintes[].graus` nulo vira `[]` e `tom.tonica` passa por `classeDaNota` (aceita "Dó#", "Réb", "Do#", "C#"...).
- O decodificador aceita `bpm` inteiro ou real (os exemplos têm os dois), ignora chaves desconhecidas e decodifica todos os planos de `exemplos/` e os `plano.json` gerados pela GUI (9 arquivos hoje: 75 seções, com e sem `tom`, `swing`, `kit`, `chops`, `sintes`, `perc`, `loop_compassos` e `bateria_original`).
- O plano salvo é o JSON cru como foi recebido ou editado, formatado como `json.dumps(dados, ensure_ascii=False, indent=2)`, exatamente o que o Python grava hoje.
- Os limites da validação são os de `validacao.py`: `compassos` múltiplo de 4 entre 4 e 32; total de até 160; BPM entre 0,8× e 1,25× o original, com aviso fora de 0,9×–1,12×; `transpor_semitons` entre -3 e 3; `swing` entre 0 e 0,4; padrões `^([xo.]{16}|[xo.]{32})?$`; `volume` entre 0,2 e 1,5; `oitava` entre -2 e 2; graus de 1 a 7 no baixo e de 1 a 14 em chops e sintes.

### Modelo 3: JSON cru (`JSONValor`)

```swift
public struct ObjetoJSON: Hashable, Sendable {
    public private(set) var pares: [(chave: String, valor: JSONValor)]  // ordem de inserção
    public subscript(chave: String) -> JSONValor? { get set }            // atribuir mantém a posição
}

public indirect enum JSONValor: Hashable, Sendable {
    case nulo
    case booleano(Bool)
    case inteiro(Int64)
    case inteiroGrande(String)   // lexema de inteiro fora de Int64, como o int do Python
    case real(Double)            // inclui NaN e ±Infinity, aceitos pelo json do Python
    case texto(String)
    case lista([JSONValor])
    case objeto(ObjetoJSON)
}

public enum LeitorJSON {
    /// Mensagens no formato de json.JSONDecodeError: "Expecting ',' delimiter", linha e coluna base 1.
    public static func ler(_ texto: String) throws(ErroDeJSON) -> JSONValor
}
public enum EscritorJSON {
    /// Igual a json.dumps(v, ensure_ascii=False, indent=2), com repr de float do Python.
    public static func escrever(_ valor: JSONValor, indentacao: Int? = 2) -> String
}
```

**Validation Rules**:
- Um número sem fração e sem expoente vira `.inteiro` (ou `.inteiroGrande`). Caso contrário vira `.real`, como no `json.loads`.
- Chave duplicada: vale a última, na posição da primeira, como no `dict` do Python.
- `ObjetoJSON` implementa `Hashable` comparando a sequência de pares.

### Modelo 4: contratos na fronteira C

`opcoes_render.json`:

```json
{"taxa": 44100, "buses": ["vocal", "bateria", "baixo", "harmonia", "chops", "sintes", "fx"], "metricas": true}
```

`buses` lista os buses que o Swift quer receber (para exportar stems). A crítica sempre precisa de `vocal` e da soma dos instrumentais, que o motor guarda enquanto calcula as métricas e depois libera.

`render.json`:

```json
{
  "fim_musical": 8542170,
  "lufs_alvo": -10.0,
  "duracao_amostras": 8652420,
  "marcos": [{"nome": "intro", "inicio_s": 0.0, "compassos": 16, "fonte": "-", "vocal": "nenhum"}],
  "buses": ["baixo", "bateria", "sintes", "vocal"],
  "metricas": {
    "lufs_integrado": -10.1,
    "pico_dbfs": -0.09,
    "secoes": [{"nome": "intro", "compassos": 16, "inicio_s": 0.0, "fim_s": 31.0,
                "lufs_mix": -12.3, "lufs_vocal": null, "lufs_base": -12.4, "vocal_exposto_frac": 0.0}]
  }
}
```

As métricas são números brutos (`null` onde o Python usa `None`). O arredondamento e os problemas ficam no `julgarCritica`, em Swift, que monta o mesmo `para_dict()` de `RelatorioCritica` enviado ao LLM na revisão.

### Modelo 5: projeto em disco

```json
{
  "versao_formato": 1,
  "id": "6F1C2D0E-...",
  "nome": "Guess (Charli XCX)",
  "criado_em": "2026-12-02T14:03:11Z",
  "atualizado_em": "2026-12-02T15:20:40Z",
  "musica": {"arquivo": "fonte/Guess_featuring_billie_eilish_-_Charli_XCX.mp3", "original": "/Users/.../Guess.mp3",
             "chave": "Guess_featuring_billie_eilish_-_Charli_XCX_5cda6c05"},
  "stems_prontos": ["stems/vocals.wav", "stems/instrumental.wav"],
  "samples": [],
  "opcoes": {"planejador": "automatico", "modelo": "gemini-4-hydrogen", "nivel": "high", "estilo": "house",
             "bpm_alvo": 124, "pedido": "remix house, 124 BPM, drop forte no refrão", "prompt_extra": "",
             "secoes": "", "revisar": false, "exportar_midi": true, "exportar_stems": false,
             "recalcular_analise": false, "separador": "htdemucs-cpp"},
  "versoes_do_plano": [{"numero": 1, "arquivo": "planos/0001-gemini.json", "origem": "gemini",
                        "modelo": "gemini-4-hydrogen", "criado_em": "2026-12-02T14:10:02Z"}],
  "versao_atual": 1,
  "renders": [{"job": "c1a2...", "pasta": "renders/c1a2...", "versao_do_plano": 1, "secoes": "",
               "arquivos": ["remix.wav", "arranjo.mid", "plano.json", "relatorio.json"]}]
}
```

**Validation Rules**: `versao_formato` permite migrar o formato no futuro. Os caminhos são relativos à pasta do projeto, e caminhos com `..` ou absolutos (exceto `original`, que é só informativo) são rejeitados na leitura.

### Modelo 6: espelho interno no C++

```cpp
namespace remix {
struct Secao { std::string id, rotulo; int compassoInicio, compassos; double energia, vocal; };
struct Acorde { int tonica; Qualidade qualidade; };  // tonica -1 = indefinido
struct Analise {
    double bpm; Tonalidade tonalidade; std::vector<double> iniciosCompasso; std::vector<Secao> secoes;
    double duracao; std::vector<int> notasBaixo; std::vector<Acorde> acordes;
    const Secao* secao(std::string_view id) const;
    int nCompassos() const { return int(iniciosCompasso.size()) - 1; }
};
struct Plano { double bpm; int transporSemitons; std::vector<SecaoDoPlano> secoes; std::string justificativa;
               Kit kit; std::optional<Tonalidade> tom; double swing; int totalCompassos() const; };
}  // namespace remix
```

O C++ lê o mesmo JSON com as mesmas regras de padrão do `Plano.de_dict`. A entrada `"eco_plano"` do `rm_diagnostico` devolve o plano como o C++ o entendeu, para o teste de contrato (Propriedade 2).

### Modelo 7: opções de render nas fases de qualidade

```json
{"taxa": 44100, "buses": ["vocal", "baixo", "bateria"], "metricas": "v2",
 "flags": ["F-GRAVE-DUCK", "F-MASTER-DINAMICO"],
 "previa": {"secoes": "build_1,drop_1", "max_compassos": 32}}
```

**Validation Rules**:
- Sem `flags`, o render sai sem flags e o `render.json` registra `"flags_efetivas": []`. `perfil` é `RM_ERRO_ENTRADA` desde a R9, quando o perfil `v1` saiu por decisão do usuário.
- Cada flag existe no catálogo do motor. Uma flag desconhecida é `RM_ERRO_ENTRADA`, nunca ignorada em silêncio.
- `previa.max_compassos` limita o preview pedido pelas ferramentas do v2; acima dele, o Swift recusa antes de chamar o motor.

### Modelo 8: detalhes da análise e métricas v2

`detalhes.json` (saída de `rm_detalhar_analise`, em cache com a mesma assinatura da análise):

```json
{
  "versao": 1,
  "tom": {"candidatos": [{"tonica": 0, "modo": "maior", "r": 0.607}, {"tonica": 0, "modo": "menor", "r": 0.601}],
          "margem": 0.006, "classes_fortes_harmonia": [0, 1, 11], "classes_fortes_voz": [7, 8, 6]},
  "afinacao_cents": -0.4,
  "grade": {"blocos": [{"compassos": [0, 7], "atraso_ms": -7.0, "contraste": 8.2}],
            "forca_grave_por_tempo": [1.0, 0.84, 0.89, 0.9]},
  "frases_vocais": [{"secao": "S4", "frases": [{"inicio": [31, 0.75], "fim": [33, 2.5]}],
                     "pausas": [{"inicio": [33, 2.5], "fim": [33, 3.25]}]}],
  "baixo": [{"compasso": 52, "analise": 7, "alternativo": 0, "confianca": 0.2}]
}
```

Posições de frase e pausa são pares `[compasso, tempo]`, com o tempo contado de 0 a 4 dentro do compasso. Os números do exemplo são os medidos em "Guess" na triagem.

`metricas-v2.json` (saída do render com `"metricas": "v2"` ou de `rm_medir_audio`):

```json
{
  "global": {"lufs_integrado": -8.87, "true_peak_dbtp": -0.76, "plr_db": 8.1, "lra_lu": 2.2},
  "secoes": [{
    "nome": "drop_1", "lufs_short_term": {"p10": -9.1, "p50": -8.6, "max": -8.0}, "lufs_momentary_max": -7.5,
    "limiter_reducao_db": {"p50": 0.2, "p95": 2.8, "max": 7.5}, "grave_parcela_do_pico": 0.35,
    "grave_kick_808_juntos_frac": 0.24, "grave_soma_menos_808_db": 0.8,
    "smr_presenca_db_por_compasso": [5.1, 1.0, -1.6],
    "emendas_queda_db_mediana": -6.8, "voz_ataques_atraso_ms": {"p50": 4.0, "p90": 21.0},
    "choque_por_compasso": [0.1, 0.0, 0.4],
    "impacto": {"delta_momentary_lu": -1.0, "delta_grave_db": 22.1, "delta_fluxo": 0.0}
  }]
}
```

**Validation Rules**:
- Unidades no nome do campo; `null` quando a métrica não se aplica (por exemplo, LRA com menos de 1 minuto ou SMR sem voz).
- As métricas v2 nunca substituem as v1: o `render.json` continua trazendo as métricas v1 que a crítica do Python usava.
- Os exemplos acima juntam números medidos na triagem (Seção "Qualidade: triagem") com campos ainda sem medição nativa, que aparecem como ilustração do formato.

### Modelo 9: plano formato 2

```json
{
  "formato": 2,
  "bpm": 120, "kit": "funk",
  "secoes": [
    {"nome": "build", "compassos": 8, "fonte": "S4", "vocal": "stutter",
     "breque": {"tempos": 1, "cauda": true}},
    {"nome": "drop", "compassos": 16, "fonte": "S4", "vocal": "normal",
     "grave": {"dono": "808", "ducking": 0.6},
     "kick": "x..x..x...x..x..", "baixo": {"padrao": "x..x..x...x..x..", "timbre": "808", "seguir_original": true}}
  ]
}
```

**Validation Rules**:
- Sem `formato`, o plano é do formato 2, o padrão desde a R9; os planos de antes não têm campo do formato 2 e passam pela validação de sempre, sem mudança nenhuma. `formato`, quando vem, só aceita o inteiro 2 ("formato deve ser o inteiro 2 (recebi …); sem 'formato', o plano já é do formato 2."), no validador, no leitor do Swift e no do motor.
- `breque.tempos` é 1, 2 ou 4; `breque.cauda` é booleano. Num plano formato 2, `breque` e `pausa_antes_do_drop` na mesma seção são erro. O equivalente v1 de `pausa_antes_do_drop` é `{"tempos": 1, "cauda": false}`.
- `grave.dono` é `"kick"`, `"808"`, `"baixo"` ou `"compartilhado"` (padrão, que reproduz o v1); `grave.ducking` fica em [0, 1] e só vale com dono definido.
- Feito na 34.1 (R10): "dono definido" é kick, 808 ou baixo. Com a F-GRAVE-DUCK, `kick` faz o baixo da seção (808, sintetizado ou slap) abaixar sob cada kick com o `ducking`, ou com a profundidade de sempre dele (a do 808 vem de `L-GRAVE-DUCK-PROFUNDIDADE`); `808` e `baixo` deixam o sub com o baixo da seção, que só abaixa o `ducking` (sem valor, 0); os dois dizem o mesmo hoje, porque a seção tem um timbre de baixo só; `compartilhado` é a seção sem a flag. Uma seção sem `grave` usa o padrão da flag: o 808 abaixa sob o kick em todo kit. Uma chave fora de `dono` e `ducking` é erro, porque o campo é novo; um valor nulo é como ausente. O motor confere o campo de novo, só com a flag ligada.
- O motor só honra cada campo se a flag correspondente estiver ligada; sem ela, ignora o campo e devolve, por flag, o aviso "Campos do formato 2 ignorados sem a flag <id>: secoes[<i>].<campo>, …." (até a R9, o perfil `v1` ignorava todos com "Campos do formato 2 ignorados no perfil v1: …"). Cada flag declara os campos dela: `camposDoPlano` no catálogo do motor e `CampoDoFormato2.catalogo` no Swift, que guarda os campos na seção e os devolve ao escrever.
- Campos novos só entram junto da flag que os usa (D23). Os dois acima são candidatos e podem mudar na fase de cada flag.

### Modelo 10: skill e manifesto

```json
{"versao_bundle": "0.1.0",
 "skills": [{"nome": "tensao-e-drop", "versao": "0.1.0",
             "arquivos": {"SKILL.md": "<sha256>", "references/evidencias.md": "<sha256>"},
             "tokens_estimados": {"corpo": 2100, "references/evidencias.md": 1400}}]}
```

Entrada de `FONTES.md` (uma por fonte):

```markdown
**F12.** Turrell, Halpern & Javadi (2021). Wait for it… The Drop in Electronic Dance Music. Music Perception 38(4), 345–359.
- Situação: a conferir
- O que conferir: correlações de fluxo espectral, brilho e rugosidade com a força do drop (tabelas de resultados)
- Usada em: tensao-e-drop, loudness-e-dinamica
```

**Validation Rules**: as do formato no Componente 10, mais: todo identificador citado nas marcas existe em `FONTES.md` ou em `limiares.json`; toda fonte citada por regra `validado` ou `formalizado` está `conferida`.

### Modelo 11: achados do lint e relatório do verificador

```json
{"achados": [
  {"regra": "L-EMPILHAMENTO", "severidade": "forte", "secoes": [3, 6, 8],
   "explicacao": "Os três builds usam filtro_fechando, riser, sirene e pausa_antes_do_drop. Escolha um recurso dominante por build e alterne entre eles.",
   "skill": "tensao-e-drop#variedade-entre-builds", "evidencia": "heurística", "limiar": "L-FX-POR-BUILD"}
],
 "resumo": {"forte": 1, "aviso": 0, "sugestao": 0}}
```

```json
{"aprovado": false, "divida": 0.13,
 "portoes": [{"id": "V-BUILD-MAIS-ALTO", "tipo": "suave", "secoes": [3, 4], "valor": 1.04, "limiar": "L-BUILD-MAIOR-QUE-DROP-LU",
              "valor_do_limiar": 0.92, "situacao": "reprovado"}],
 "rodadas_de_reparo": 1, "reparos_aplicados": [{"portao": "V-BUILD-MAIS-ALTO", "edicao": "/secoes/2/fx: -sirene"}]}
```

**Validation Rules**: severidades do lint são `forte`, `aviso` e `sugestao`, e nenhuma bloqueia; `skill` aponta um título existente no `SKILL.md` citado; portões são `duro` ou `suave`; cada reparo cita a edição do plano em forma de caminho JSON.
- Feito na 33.6: `situacao` é `reprovado` ou `aviso`. Um portão cujo limiar está "a validar" só avisa, não reprova o render nem entra na `divida` (B1 da revisão do fecho da R5); é o caso de todos os portões suaves até a escuta da 31.5. `limiar` é o id em `limiares.json` (os portões duros leem `L-TETO-DBFS`, `L-PICO-FOLGA-DB`, `L-TRUE-PEAK-MARGEM-DB` e `L-VOZ-MIN-LUFS`, do tipo `portao_duro`), e `valor_do_limiar` o número com que o portão comparou. A `divida` soma, nos portões suaves que reprovaram, a violação dividida pelo módulo do limiar. As seções contam de 1, como nas mensagens do validador. A sugestão de reparo por portão não entrou no relatório: os `reparos_aplicados` dizem o que mudou.

### Modelo 12: sessão A/B

```json
{
  "id": "3B7A…", "tipo": "preferencia", "semente": 914371, "criada_em": "2026-12-10T20:11:00Z",
  "comparacao": {"linha_de_base": {"flags": []}, "candidata": {"flags": ["F-GRAVE-DUCK"]}},
  "estimulos": [{"id": "e1", "musica": "Guess", "versao_do_plano": 1, "origem": {"flags": []},
                 "trecho": {"inicio_s": 32.0, "fim_s": 56.0}, "lufs": -8.9, "ganho_db": -0.3}],
  "ensaios": [{"indice": 1, "x": "e2", "y": "e1", "repeticao": 1, "controle": false,
               "resposta": {"preferido": "x", "sintomas": {"grave": 2, "voz": 0, "tempo": 0, "afinacao": 0, "artefatos": 0, "arranjo": 1},
                            "comentario": "", "segundos": 41}}],
  "revelada": false
}
```

**Validation Rules**: nenhuma resposta aceita depois de `revelada`; `ganho_db` ≤ 0; a diferença de loudness entre os trechos de um ensaio depois da igualação não passa de 0,1 LU; cada par aparece nas duas posições; os ensaios de controle usam o mesmo estímulo em X e Y.

## Algorithmic Pseudocode

Os algoritmos estão em C++20 (motor) e Swift 6 (app), as linguagens do pedido. Cada um traz pré-condições, pós-condições e invariantes de laço.

### Algoritmo 1: grade de tempo e arredondamento

```cpp
// Equivale a render._Grade e às contas de tick de midi.py.
struct Grade {
    double bpm;
    int sr;
    double swing = 0.0;  // fração de semicolcheia que as semicolcheias pares atrasam

    int64_t amostra(double compasso) const {
        // Python: int(round(compasso * 240.0 / self.bpm * self.sr)). round() é meio-para-par,
        // como std::nearbyint no modo FE_TONEAREST. A ordem das operações é a mesma.
        return static_cast<int64_t>(std::nearbyint(compasso * 240.0 / bpm * sr));
    }
    int64_t passo(int compasso, int passo) const {
        const double atraso = (passo % 2 == 1) ? swing : 0.0;
        return amostra(compasso + (passo + atraso) / 16.0);
    }
};
```

**Preconditions:** `bpm > 0`, `sr > 0`, `0 <= swing <= 0.4` e modo de arredondamento `FE_TONEAREST`.

**Postconditions:**
- `amostra` é não decrescente em `compasso`.
- `passo(c, i)` com `i` par não depende de `swing`. Com `i` ímpar, `passo(c, i) == amostra(c + (i + swing) / 16)`.
- Resultados idênticos aos do Python para os mesmos argumentos (Propriedade 6).

**Loop Invariants:** N/A.

### Algoritmo 2: compassos esticados, em paralelo e com cache

```cpp
// Equivale a Renderizador._compasso_esticado. Antes do laço de seções, o render junta todas as chaves de
// que vai precisar e estica as que faltam em paralelo. Cada chave é independente, então o resultado
// não depende da ordem nem do número de threads.
struct ChaveDeCompasso {
    IdDoAudio stem;        // identidade do RMAudio selado (vocal, bateria ou harmonia)
    TipoDeStem tipo;       // escolhe as opções do Rubber Band (_opcoes_time_stretch)
    int indice;            // compasso da original
    int64_t alvo;          // amostras do compasso na grade nova
    int transpor;          // semitons
    auto operator<=>(const ChaveDeCompasso&) const = default;
};

void Renderizador::prepararEsticamentos(std::vector<ChaveDeCompasso> chaves, Contexto& ctx) {
    std::ranges::sort(chaves);
    chaves.erase(std::ranges::unique(chaves).begin(), chaves.end());
    const auto faltando = cache_.ausentes(chaves);                 // ordem estável
    ctx.pool.paraCada(faltando, [&](const ChaveDeCompasso& k) {
        ctx.cancelamento.verificar();
        cache_.inserir(k, esticarCompasso(k));                    // inserção protegida por mutex
        ctx.progresso.avancar(1.0 / faltando.size(), "Esticando compassos");
    });
}

AudioEstereo Renderizador::esticarCompasso(const ChaveDeCompasso& k) const {
    const auto& inicios = analise_.iniciosCompasso;
    const int64_t s0 = static_cast<int64_t>(std::nearbyint(inicios[k.indice] * sr_));
    const int64_t s1 = static_cast<int64_t>(std::nearbyint(inicios[k.indice + 1] * sr_));
    const double fator = double(s1 - s0) / double(k.alvo);       // > 1 acelera
    const auto trecho = fatiarComoNumPy(stem(k.stem), s0, s1 + int64_t(std::nearbyint(CROSSFADE * fator)));
    if (trecho.amostras < 2048) return AudioEstereo::zeros(k.alvo + CROSSFADE);
    auto esticado = timeStretch(trecho, sr_, fator, double(k.transpor), opcoesPorStem(k.tipo));
    auto resultado = ajustarTamanho(std::move(esticado), k.alvo + CROSSFADE);
    aplicarFades(resultado, CROSSFADE);                           // rampas lineares de 6 ms nas pontas
    return resultado;
}
```

**Preconditions:**
- `0 <= k.indice < analise_.nCompassos()` e `k.alvo > 0`. O render ignora origens fora da faixa, como `_compassos_por_origem`.
- `stem(k.stem)` existe e tem 44.100 Hz e 2 canais.

**Postconditions:**
- `esticarCompasso(k)` tem exatamente `k.alvo + CROSSFADE` amostras por canal e só depende de `k` e dos stems (é uma função pura).
- Depois de `prepararEsticamentos`, toda chave pedida está no cache, e o conteúdo é igual ao de uma execução sequencial.

**Loop Invariants:** em `paraCada`, o cache contém exatamente as chaves já processadas, cada uma com o valor de `esticarCompasso(k)`. Nenhum worker lê uma entrada que outro worker ainda está escrevendo, porque a inserção é atômica sob o mutex e as leituras acontecem depois da junção.

### Algoritmo 3: orquestração do render

```cpp
// Estrutura de Renderizador.renderizar_com_buses. Os detalhes de cada passo seguem render.py linha a linha.
ResultadoRender Renderizador::renderizar(const Plano& plano, const OpcoesDeRender& opcoes, Contexto& ctx) {
    const Grade grade{plano.bpm, sr_, plano.swing};
    tom_ = plano.tom.value_or(analise_.tonalidade);
    kit_ = KitDeBateria::carregar(samples_, sr_, plano.kit);
    const int64_t fimMusical = grade.amostra(plano.totalCompassos());
    const int64_t n = fimMusical + CAUDA;                              // 2,5 s para o reverb terminar
    Bus vocal(n), bateria(n), bateriaOriginal(n), baixo(n), baixo808(n), harmonia(n), chops(n), fx(n);
    BusesEmOrdem camadas;                                              // ordem de inserção, como o dict
    std::vector<int64_t> kicks;
    std::vector<Marco> marcos;
    std::vector<Trecho> trechos;

    prepararEsticamentos(chavesNecessarias(plano, grade), ctx);         // Algoritmo 2

    int inicio = 0;
    for (const auto& secao : plano.secoes) {
        ctx.cancelamento.verificar();
        marcos.push_back({secao.nome, grade.amostra(inicio) / double(sr_), secao.compassos,
                          secao.fonte.empty() ? "-" : secao.fonte, nome(secao.vocal)});
        anexar(trechos, trechosDeVocal(secao, inicio, grade, plano.transporSemitons));
        if (secao.bateriaOriginal) colocarBateriaOriginal(secao, inicio, grade, bateriaOriginal);
        if (secao.harmoniaOriginal) colocarHarmonia(secao, inicio, grade, harmonia, plano.transporSemitons);
        anexar(kicks, programarBateria(secao, inicio, grade, bateria));
        if (secao.chops) programarChops(secao, inicio, grade, chops, plano.transporSemitons);
        for (const auto& camada : secao.sintes)
            programarSinte(camada, secao, inicio, grade, camadas.obterOuCriar(camada.instrumento, n),
                           plano.transporSemitons);
        programarBaixo(secao, inicio, grade, secao.baixo.timbre == TimbreDoBaixo::b808 ? baixo808 : baixo,
                       plano.transporSemitons, plano.kit == Kit::funk);
        inicio += secao.compassos;
        ctx.progresso.informar(double(inicio) / plano.totalCompassos(), "Renderizando " + secao.nome);
    }

    for (const auto& t : resolverSobreposicoes(std::move(trechos), pausas_, grade.amostra(1) - grade.amostra(0), sr_))
        somar(vocal, t.posicao, t.audio);
    // Daqui em diante, na mesma ordem de render.py: sidechain do baixo, pegada de funk ou sidechain do 808,
    // soma da base, harmonia (passa-alta de 4ª ordem em 180 Hz com sosfiltfilt, sidechain e ganho relativo
    // de -6 ou -9 LU), chops tratados (-1 LU), sintes tratados (-2 LU), efeitos de seção, ganho do fx
    // (-6 LU, limitado a 0,35–2), vocal tratado (+1 ou 0 LU) e master (passa-alta de 28 Hz, compressor,
    // fade da cauda, normalização para -10 ou -8 LUFS, BrickwallLimiter com teto de -1 dB e true peak,
    // compensação de até +4 dB e clip em ±0,99).
    return montarResultado(/* master, buses pedidos em opcoes.buses, marcos, fimMusical, lufsAlvo */);
}
```

**Preconditions:**
- O plano passou por `validarPlano` com a mesma análise e os mesmos stems disponíveis.
- `stems.vocal` existe. `stems.bateria` e `stems.harmonia` existem se alguma seção os usa.

**Postconditions:**
- `master.amostras == grade.amostra(totalCompassos) + CAUDA`, com 2 canais e `|amostra| <= 0.99`, sem NaN nem infinito.
- `marcos[i].inicio_s == grade.amostra(soma dos compassos anteriores) / sr`.
- O mesmo plano com os mesmos stems produz os mesmos bits, com qualquer número de threads (Propriedade 13).

**Loop Invariants:** no início de cada iteração, `inicio` é a soma dos compassos das seções já processadas, e todo bus só recebeu som em posições menores que `grade.amostra(inicio) + CAUDA`, salvo anacruses e caudas permitidas por `_somar`.

### Algoritmo 4: loudness integrado (porta do pyloudnorm 0.2.0)

```cpp
// Meter(rate).integrated_loudness(data): K-weighting e gating da BS.1770.
std::optional<double> lufsIntegrado(const Audio& x) {              // nullopt equivale a -inf
    if (x.amostras < int64_t(0.4 * x.taxa)) throw ErroDeEntrada("Audio must have length greater than the block size.");
    const auto y = aplicarK(x);    // lfilter em float64: high_shelf(G=4, Q=1/√2, 1500 Hz) e high_pass(G=0, Q=0,5, 38 Hz)
    const double Tg = 0.4, passo = 1.0 - 0.75;
    const double T = double(x.amostras) / x.taxa;
    const int64_t nBlocos = int64_t(std::nearbyint((T - Tg) / (Tg * passo))) + 1;
    std::vector<double> l(nBlocos);
    std::vector<std::array<double, 2>> z(nBlocos);
    for (int64_t j = 0; j < nBlocos; ++j) {
        const int64_t a = int64_t(Tg * (j * passo) * x.taxa);
        const int64_t b = std::min<int64_t>(int64_t(Tg * (j * passo + 1) * x.taxa), x.amostras);
        double soma = 0.0;
        for (int c = 0; c < x.canais; ++c) {
            z[j][c] = (1.0 / (Tg * x.taxa)) * somaPareadaDeQuadrados(y[c], a, b);   // como np.sum
            soma += z[j][c];                                                         // G = 1 até 3 canais
        }
        l[j] = -0.691 + 10.0 * std::log10(soma);
    }
    const auto absoluto = blocosOnde(l, [](double v) { return v >= -70.0; });
    const double gammaR = -0.691 + 10.0 * std::log10(somaDasMedias(z, absoluto)) - 10.0;
    const auto relativo = blocosOnde(l, [&](double v) { return v > gammaR && v > -70.0; });
    const double final = -0.691 + 10.0 * std::log10(somaDasMedias(z, relativo, /*nanParaZero=*/true));
    return std::isfinite(final) ? std::optional(final) : std::nullopt;
}
```

**Preconditions:** `x.amostras >= 0.4 * x.taxa` (o pyloudnorm lança `ValueError` abaixo disso; quem chama, como a crítica, exige 0,45 s), 1 ou 2 canais, taxa positiva.

**Postconditions:**
- Igual ao pyloudnorm 0.2.0 dentro de 0,01 LU nas referências.
- Silêncio devolve `nullopt`, que equivale ao `-inf` do Python.
- Multiplicar o sinal por um ganho `g` soma `20·log10(g)` ao resultado (Propriedade 15).

**Loop Invariants:** depois da iteração `j`, `z[0...j]` e `l[0...j]` contêm a média quadrática filtrada e o loudness de cada bloco já visitado. O bloco `j` cobre `[a, b)` com `a` não decrescente.

### Algoritmo 5: loop de ferramentas do planejador clássico

O loop não depende do transporte (D12). `HistoricoDaSessao` guarda as entradas que ainda não foram enviadas e, quando o estado é do cliente (`store=false`), todos os passos anteriores, sem alteração.

```swift
extension PlanejadorGemini {
    func executarSessao(analise: Analise, prompt: String, stems: Set<String>?) async throws -> JSONValor {
        let chave = try cofre.chaveGemini()                                   // ErroGemini.semChave
        let schema = schemaParaAnalise(analise, stems: stems)
        var historico = HistoricoDaSessao(guardarNoServidor: ajustes.guardarNoServidor)
        historico.anexarEntrada(.entradaDoUsuario(texto: prompt))
        var estado = EstadoDaSessao()                                         // planoValido, ultimosErros
        var chamadasDoModelo = 0, chamadasDeFerramenta = 0
        var textoFinal = ""

        laco: while chamadasDoModelo < limiteDeModelo {
            try Task.checkCancellation()
            let requisicao = RequisicaoAoModelo(
                modelo: modelo.id, instrucaoDeSistema: Prompts.sistemaClassico, ferramentas: Ferramentas.classicas,
                nivel: nivel, entradas: historico.entradasParaEnviar(), guardarNoServidor: historico.guardarNoServidor,
                interacaoAnterior: historico.ultimaInteracao)
            let turno = try await comNovasTentativas {                        // 429/5xx: 1 s, 2 s, 4 s
                try await transporte.enviar(requisicao, chave: chave)
            }
            chamadasDoModelo += 1
            historico.registrarTurno(turno)                // passos brutos sem alterar: assinaturas e ids preservados
            if turno.chamadaMalformada {
                historico.anexarEntrada(.entradaDoUsuario(texto: Prompts.lembreteDeChamada))
                continue laco
            }
            if turno.passosBrutos.isEmpty {
                throw ErroGemini.semCandidato(motivo: turno.motivoDeBloqueio ?? turno.motivoDeFim)
            }
            if turno.chamadas.isEmpty { textoFinal = turno.texto; break laco }
            for chamada in turno.chamadas {
                guard chamadasDeFerramenta < limiteDeFerramentas else { break laco }
                chamadasDeFerramenta += 1
                let texto = executarFerramenta(chamada, schema: schema, analise: analise, stems: stems, estado: &estado)
                historico.anexarEntrada(.resultadoDeFuncao(id: chamada.id, nome: chamada.nome, texto: texto))
            }
        }
        if let plano = estado.planoValido { return plano }                    // último plano válido registrado
        if let candidato = extrairJSONDoTexto(textoFinal) {                    // mesma regex de _extrair_json_texto
            let resultado = validarPlano(candidato, analise: analise, stems: stems)
            if resultado.ok { return candidato }
            estado.ultimosErros = resultado.erros
        }
        throw PlanoInvalido(erros: estado.ultimosErros.isEmpty
            ? ["O Gemini encerrou sem registrar um plano válido via registrar_plano."]
            : estado.ultimosErros)
    }
}
```

**Preconditions:** a chave existe; `modelo.id` começa com `gemini-`; se `modelo.niveis` não estiver vazio, o nível enviado pertence a ele.

**Postconditions:**
- No máximo `limiteDeModelo` (8) requisições e `limiteDeFerramentas` (12) execuções de ferramenta.
- O plano devolvido sempre passou por `validarPlano` sem erros.
- Todo resultado de função carrega o `id` da chamada correspondente. Com `store=false`, todo passo do modelo aparece intacto nas requisições seguintes; com `store=true`, cada requisição depois da primeira leva o `previous_interaction_id` da anterior.
- A chave não aparece em nenhum log, erro ou arquivo.

**Loop Invariants:**
- O histórico começa pela entrada do usuário e alterna turnos do modelo com entradas do cliente (resultados de função ou lembretes).
- `estado.planoValido`, quando existe, é o último plano que `registrar_plano` aceitou.
- `chamadasDoModelo <= limiteDeModelo` e `chamadasDeFerramenta <= limiteDeFerramentas`.

### Algoritmo 6: chamada ao motor com cancelamento e progresso

```swift
/// Ponteiro do job para o onCancel. @unchecked: rm_job_cancelar é seguro em qualquer thread.
struct HandleDeJob: @unchecked Sendable { let ponteiro: OpaquePointer }

final class CaixaDeProgresso: Sendable {
    let publicar: @Sendable (Progresso) -> Void            // repassa a um AsyncStream, com limite de frequência
    init(_ publicar: @escaping @Sendable (Progresso) -> Void) { self.publicar = publicar }
}

private let progressoC: RMProgresso = { contexto, fracao, etapa in
    guard let contexto else { return }
    let caixa = Unmanaged<CaixaDeProgresso>.fromOpaque(contexto).takeUnretainedValue()
    caixa.publicar(Progresso(fracao: fracao, etapa: etapa.map { String(cString: $0) } ?? ""))
}

extension MotorNativo {
    func noMotor<T>(progresso: @escaping @Sendable (Progresso) -> Void,
                    _ corpo: (OpaquePointer) throws -> T) async throws -> T {
        let caixa = CaixaDeProgresso(progresso)
        guard let job = rm_job_criar(progressoC, Unmanaged.passUnretained(caixa).toOpaque()) else {
            throw ErroDoMotor.memoria("rm_job_criar")
        }
        defer { rm_job_destruir(job) }
        let handle = HandleDeJob(ponteiro: job)
        return try await withExtendedLifetime(caixa) {
            try await withTaskCancellationHandler {
                try Task.checkCancellation()
                return try corpo(job)                // roda na fila do motor (executor do actor)
            } onCancel: {
                rm_job_cancelar(handle.ponteiro)
            }
        }
    }
}
```

**Preconditions:** chamado de dentro do `MotorNativo`; `corpo` só usa `job` de forma síncrona e converte `RM_CANCELADO` em `CancellationError`.

**Postconditions:**
- O job é destruído uma vez, depois que o C++ retornou.
- O callback nunca roda depois de `rm_job_destruir`, porque o motor só o chama durante a operação.
- Cancelar antes, durante ou depois da chamada é seguro.

**Loop Invariants:** N/A.

### Algoritmo 7: análise com cascata de etapas

```cpp
// Estrutura de analise.analisar. Cada etapa grava seu resultado num Rastro quando o diagnóstico está
// ligado. Os testes comparam o rastro com as referências etapa por etapa e apontam a primeira que diverge.
Analise analisar(const Audio& mix, const Audio* vocal, const Audio* base, const Audio* harmonia,
                 Contexto& ctx, Rastro* rastro = nullptr) {
    const auto y = converter(mix, 22050, 1);                                 // soxr HQ e média dos canais
    if (duracao(y) < 1.0 || picoAbsoluto(y) < 1e-6) throw ErroDeAnalise("Áudio silencioso ou curto demais para analisar.");
    auto etapa = [&](std::string_view nome, auto&& f) {
        ctx.cancelamento.verificar();
        auto r = f();
        if (rastro) rastro->gravar(nome, r);
        ctx.progresso.avancar(PESO_ETAPA, nome);
        return r;
    };
    const auto [beats, bpmCompasso] = etapa("batidas", [&] { return batidas(y); });        // beat_track e autocorrelação
    const auto [inicios, bpm] = etapa("grade", [&] { return gradeDeCompassos(y, beats, bpmCompasso); });
    const auto features = etapa("features", [&] { return featuresPorCompasso(y, inicios); });  // croma e MFCC
    const auto energiaDb = etapa("energia", [&] { return rmsDbPorCompasso(y, inicios); });
    const auto presenca = etapa("vocal", [&] { return vocal ? presencaVocal(*vocal, inicios) : zeros(inicios.size() - 1); });
    const auto segm = etapa("segmentacao", [&] { return segmentar(features, energiaDb, presenca); });
    const auto harmBase = etapa("hpss_base", [&] { return harmonico(base ? converter(*base, 22050, 1) : y, 3.0); });
    // hpss_acordes, notas_baixo, acordes e tonalidade seguem a mesma ordem de analise.py, reaproveitando o HPSS
    // quando base e harmonia são o mesmo arquivo, como o cache local _harmonico.
    return montar(bpm, inicios, segm, energiaDb, presenca /* , notas, acordes, tonalidade */);
}
```

**Preconditions:** `mix` com pelo menos 1 canal e taxa positiva; os stems opcionais com a mesma duração aproximada do mix.

**Postconditions:**
- Os mesmos erros de `AnaliseError`, com as mesmas mensagens.
- A análise respeita as regras do Modelo 1.
- Na música sintética, as saídas discretas (compassos, seções, rótulos, acordes, baixo e tom) são iguais às da referência, salvo os empates registrados.

**Loop Invariants:** as etapas rodam na ordem de `analise.py`, e cada uma só lê resultados de etapas anteriores, o que permite comparar a cascata etapa por etapa.

### Algoritmo 8: loop do planejador v2

```swift
extension PlanejadorGeminiV2 {
    func executarSessaoV2(_ ctx: ContextoDaSessaoV2) async throws -> ResultadoDoPlanejamentoV2 {
        let chave = try cofre.chaveGemini()
        let instrucao = Prompts.sistemaV2 + skills.resumoParaInstrucao()      // bytes estáveis por versão do bundle
        let declaracoes = ferramentas.declaracoes(flags: ctx.flags)
        var historico = HistoricoDaSessao(guardarNoServidor: ajustes.guardarNoServidor)
        historico.anexarEntrada(.entradaDoUsuario(texto: Prompts.pedidoV2(ctx)))
        var consumo = ConsumoDoOrcamento(limites: orcamento)
        var estado = EstadoDaSessaoV2()        // registros: plano, validação, lint, verificação, impressão digital

        laco: while consumo.podeChamarModelo {
            try Task.checkCancellation()
            let turno = try await comNovasTentativas {
                try await transporte.enviar(.init(modelo: modelo.id, instrucaoDeSistema: instrucao,
                                                  ferramentas: declaracoes, nivel: nivel,
                                                  entradas: historico.entradasParaEnviar(),
                                                  guardarNoServidor: historico.guardarNoServidor,
                                                  interacaoAnterior: historico.ultimaInteracao), chave: chave)
            }
            consumo.contarModelo()
            historico.registrarTurno(turno)
            if turno.chamadas.isEmpty { break laco }                            // o modelo terminou
            for chamada in turno.chamadas {
                guard consumo.podeExecutar(chamada.nome) else {
                    historico.anexarEntrada(.resultadoDeFuncao(id: chamada.id, nome: chamada.nome,
                                                               texto: consumo.motivoDaRecusa(chamada.nome)))
                    continue
                }
                let resultado = try await ferramentas.executar(chamada, contexto: ctx, orcamento: &consumo)
                estado.registrar(chamada, resultado)                           // só registrar_plano muda o plano
                historico.anexarEntrada(.resultadoDeFuncao(id: chamada.id, nome: chamada.nome,
                                                           texto: resultado.texto, audio: resultado.audio))
            }
            if estado.ultimoRegistroValidoEVerificado || estado.semProgresso { break laco }
        }
        guard let melhor = estado.melhorPlano() else {
            throw PlanoInvalido(erros: estado.ultimosErros.isEmpty
                ? ["O Gemini encerrou sem registrar um plano válido via registrar_plano."] : estado.ultimosErros)
        }
        return ResultadoDoPlanejamentoV2(plano: melhor, sessao: estado.registroDaSessao, consumo: consumo)
    }
}
```

**Preconditions:** a chave existe; o catálogo de skills foi carregado e validado; `ctx` traz análise, detalhes, stems, flags e o orçamento; o áudio só é declarado como ferramenta se o modo experimental estiver ligado.

**Postconditions:**
- Nenhum limite do orçamento é ultrapassado (Propriedade 32).
- O plano devolvido passou por `validarPlano` sem erros. Se alguma verificação passou na sessão, o plano devolvido é um dos que passaram.
- Nenhuma ferramenta além de `registrar_plano` muda o plano registrado.
- O registro da sessão tem uma linha por turno e por ferramenta, sem a chave.

**Loop Invariants:**
- `consumo` nunca passa dos limites, e cada contador só cresce.
- `estado.melhorPlano()` é sempre um plano válido já registrado, ou `nil` se nenhum foi registrado.
- Dois registros seguidos com a mesma impressão digital de achados ligam `semProgresso`.

### Algoritmo 9: lint musical

```swift
public func lintMusical(_ dados: JSONValor, analise: Analise, detalhes: DetalhesDaAnalise?,
                        stems: Set<String>?, flags: Set<FlagDoMotor.ID>, limiares: Limiares) -> [AchadoDoLint] {
    guard validarPlano(dados, analise: analise, stems: stems).ok, let plano = try? Plano(json: dados) else {
        return []                                    // o lint só opina sobre planos válidos
    }
    var achados: [AchadoDoLint] = []
    for regra in RegrasDoLint.todas {                // ordem fixa por identificador
        achados += regra.avaliar(plano, analise, detalhes, flags, limiares)
    }
    return achados.sorted { ($0.severidade, $0.primeiraSecao, $0.regra) < ($1.severidade, $1.primeiraSecao, $1.regra) }
}
```

Regras iniciais (cada uma cita uma skill e um limiar calibrável):

| Regra | Dispara quando | Severidade inicial | Skill |
|---|---|---|---|
| `L-FRASE-8` | Seção que não é breque nem virada com comprimento fora de múltiplos de 8 | aviso | `forma-e-fraseado` |
| `L-DROP-CURTO` | Drop mais curto que o build anterior ou abaixo do mínimo (`L-DROP-MIN`) | forte | `forma-e-fraseado` |
| `L-EMPILHAMENTO` | Build ou breque com mais efeitos de tensão que `L-FX-POR-BUILD` | forte | `tensao-e-drop` |
| `L-BUILDS-IGUAIS` | Todos os builds com o mesmo conjunto de efeitos | forte | `tensao-e-drop` |
| `L-ROLO-E-BREQUE` | Rolo de kick em semicolcheias no último compasso junto com `pausa_antes_do_drop` | aviso | `tensao-e-drop` |
| `L-FONTE-REPETIDA` | A mesma fonte vocal em mais seções que `L-FONTE-MAX` | aviso | `forma-e-fraseado` |
| `L-KICK-808` | Kick e 808 com o mesmo padrão, sem `grave.dono` e sem `F-GRAVE-DUCK` | forte | `grave-808-e-kick` |
| `L-808-CONFIANCA` | 808 com `seguir_original` e volume acima de `L-808-VOL` sobre compassos com confiança do baixo abaixo de `L-BAIXO-CONF` | forte | `grave-808-e-kick` |
| `L-HARMONIA-EM-TUDO` | `harmonia_original` em build e break e em mais de `L-HARM-FRAC` das seções | aviso | `espaco-da-voz` |
| `L-TOM-SEM-MARGEM` | Plano com `tom` diferente da análise quando a margem do tom é menor que `L-TOM-MARGEM` | aviso | `harmonia-e-afinacao` |
| `L-SWING-VOZ-RETA` | `swing` acima de `L-SWING-MAX` com seções de voz `normal` | sugestao | `tempo-e-groove` |
| `L-FONTE-SEM-TRAVA` | Fonte com bloco de grade de contraste abaixo de `L-GRADE-CONTRASTE` | aviso | `tempo-e-groove` |
| `L-ESTICAMENTO` | Razão de BPM fora da faixa confortável numa seção de voz exposta | aviso | `voz-esticada-e-artefatos` |

**Preconditions:** nenhuma além dos tipos; a função é total.

**Postconditions:**
- Determinística: a mesma entrada gera os mesmos achados, na mesma ordem (Propriedade 30).
- Nunca muda o plano nem o resultado de `validarPlano`.
- Todo achado aponta uma skill e um título existentes.

**Loop Invariants:** depois de avaliar a regra `i`, `achados` contém exatamente os achados das regras `1...i`.

### Algoritmo 10: verificador pós-render com reparo

```swift
extension Pipeline {
    func renderizarComVerificacao(_ dados: JSONValor, _ ctx: ContextoDoRender) async throws -> RenderVerificado {
        var plano = dados
        var render = try await motor.renderizar(analise: ctx.analise, plano: plano, stems: ctx.stems,
                                                opcoes: ctx.opcoes.comMetricasV2(), progresso: ctx.progresso)
        var relatorio = verificador.verificar(render.metricasV2, plano: plano, analise: ctx.analise,
                                              detalhes: ctx.detalhes, limiares: ctx.limiares)
        var rodadas = 0
        var divida = relatorio.divida                       // soma das violações normalizadas pelos limiares
        while !relatorio.aprovado, !relatorio.temPortaoDuroReprovado, rodadas < 2 {
            try Task.checkCancellation()
            guard let (novo, reparos) = verificador.reparar(plano, relatorio: relatorio,
                                                             analise: ctx.analise, stems: ctx.stems),
                  validarPlano(novo, analise: ctx.analise, stems: ctx.stems).ok else { break }
            let novoRender = try await motor.renderizar(analise: ctx.analise, plano: novo, stems: ctx.stems,
                                                        opcoes: ctx.opcoes.comMetricasV2(), progresso: ctx.progresso)
            let novoRelatorio = verificador.verificar(novoRender.metricasV2, plano: novo, analise: ctx.analise,
                                                      detalhes: ctx.detalhes, limiares: ctx.limiares)
            rodadas += 1
            guard novoRelatorio.divida < divida else { break }   // reparo que não melhora é descartado
            (plano, render, relatorio, divida) = (novo, novoRender, novoRelatorio.comReparos(reparos), novoRelatorio.divida)
        }
        if relatorio.temPortaoDuroReprovado { throw ErroDoVerificador.portaoDuro(relatorio) }
        return RenderVerificado(plano: plano, render: render, relatorio: relatorio, rodadas: rodadas)
    }
}
```

**Preconditions:** o plano passou por `validarPlano`; as opções pedem métricas v2; os limiares vêm de `limiares.json`.

**Postconditions:**
- No máximo 2 rodadas de reparo e 3 renders.
- O plano devolvido é válido e é o original ou um reparo com dívida estritamente menor que a do anterior.
- Um portão duro reprovado vira erro; portões suaves reprovados voltam no relatório, com o render (Propriedade 33).
- Cada reparo aplicado vira uma versão do plano com origem "reparo" e a lista de edições.
- Feito na 33.7: o laço é o `LacoDeVerificacao.executar`, genérico no render, e o pipeline o roda com a opção `verificar` do job, só no render inteiro (com preview parcial, o verificador não roda). As rodadas contam as tentadas; cada rodada aceita vira uma versão "reparo" (`planejador: "verificador"`, `reparos` com o portão e a edição), e o render que fica grava o `verificador.json`, que o painel Diagnóstico mostra. No portão duro, o log guarda o plano, as opções e o relatório antes do erro. Os detalhes da análise ainda não entram no pipeline clássico, então o portão do atraso da grade só roda quando quem chama os passa.

**Loop Invariants:** `divida` decresce estritamente a cada rodada aceita, e `plano` é sempre válido.

### Algoritmo 11: sessão A/B (preparo e resumo)

```swift
public enum PreparoAB {
    public static func preparar(_ pedido: PedidoDeSessaoAB, motor: MotorNativo) async throws -> SessaoAB {
        var gerador = Pcg64(semente: pedido.semente)                        // a mesma porta do NumPy (D11)
        var estimulos: [EstimuloAB] = []
        for versao in pedido.versoes {                                      // renders que faltam, um por vez
            let audio = try await versao.renderOuArquivo(motor: motor)
            for trecho in pedido.trechos(para: versao) {
                let lufs = try await motor.medir(audio.recorte(trecho), opcoes: .lufsIntegrado).lufsIntegrado
                estimulos.append(EstimuloAB(versao: versao, trecho: trecho, lufs: lufs))
            }
        }
        let alvo = estimulos.map(\.lufs).min()!                             // só atenuação: nunca aumenta o ganho
        for i in estimulos.indices { estimulos[i].ganhoDB = alvo - estimulos[i].lufs }
        var ensaios = pedido.pares.flatMap { par in
            (0..<pedido.repeticoes).map { r in EnsaioAB(par: par, repeticao: r, xEhA: r % 2 == 0) }
        }
        ensaios += pedido.controles(estimulos)                              // mesmo estímulo em X e Y
        ensaios.embaralhar(com: &gerador)
        for i in ensaios.indices where pedido.tipo == .abx { ensaios[i].sortearX(com: &gerador) }
        return SessaoAB(tipo: pedido.tipo, semente: pedido.semente, estimulos: estimulos, ensaios: ensaios)
    }
}

public func resumir(_ s: SessaoAB) -> ResumoAB {
    precondition(s.revelada)
    var resumo = ResumoAB()
    for (comparacao, ensaios) in s.ensaiosPorComparacao() where !ensaios.isEmpty {
        let validos = ensaios.filter { !$0.controle && $0.resposta != nil }
        for criterio in [Criterio.geral] + Criterio.sintomas {
            let (vitorias, derrotas) = validos.contarVitoriasDaCandidata(criterio)   // empates fora
            let n = vitorias + derrotas
            resumo[comparacao, criterio] = .init(
                vitorias: vitorias, n: n,
                proporcao: n > 0 ? Double(vitorias) / Double(n) : nil,
                ic95: clopperPearson(vitorias, n, nivel: 0.95),
                pMelhora: caudaBinomialSuperior(vitorias, n, p: 0.5),          // P(X ≥ vitórias)
                pPiora: caudaBinomialSuperior(derrotas, n, p: 0.5))
        }
        resumo[comparacao].consistencia = validos.concordanciaEntreRepeticoes()
        resumo[comparacao].viesDeLado = ensaios.filter(\.controle).fracaoEscolheuX()
    }
    return resumo
}
```

**Preconditions:** todas as versões existem ou podem ser renderizadas; cada trecho tem pelo menos 0,45 s; no ABX, cada par tem exatamente uma versão A e uma B.

**Postconditions:**
- Todo `ganhoDB` é menor ou igual a 0, e a diferença de loudness dentro de cada ensaio depois da igualação fica dentro da tolerância de 0,1 LU.
- A mesma semente gera a mesma ordem, os mesmos lados e o mesmo X (Propriedade 34).
- `pMelhora` e `pPiora` são as caudas exatas da binomial com p = 0,5.
- `resumir` só roda depois de `revelada`.

**Loop Invariants:** no preparo, cada estímulo medido tem `lufs` finito; no resumo, cada ensaio contado pertence a uma única comparação e a um único critério de cada vez.

## Key Functions with Formal Specifications

### Função 1: `rm_renderizar`

```c
RMStatus rm_renderizar(RMMotor *motor, RMJob *job, const char *analise_json, const char *plano_json,
                       const RMStemsDoRender *stems, const char *opcoes_json, RMRender **render, RMTexto **erro);
```

**Preconditions:**
- `analise_json` no formato do Modelo 1 e `plano_json` aprovado por `validarPlano` com a mesma análise e os mesmos stems.
- `stems->vocal` selado, a 44.100 Hz e estéreo. Os stems usados pelo plano estão presentes.
- `*render == NULL` e `*erro == NULL`.

**Postconditions:**
- `RM_OK`: `*render` contém o master (Algoritmo 3), os buses pedidos em `opcoes_json` e o `render.json` (Modelo 4).
- `RM_CANCELADO`: `*render == NULL` e nenhum arquivo foi escrito.
- Qualquer erro: `*render == NULL` e `*erro` traz a mensagem.
- O cache de compassos do `motor` pode ter crescido, dentro do orçamento configurado.

**Loop Invariants:** os do Algoritmo 3.

### Função 2: `rm_analisar`

```c
RMStatus rm_analisar(RMMotor *motor, RMJob *job, const RMEntradaAnalise *entrada,
                     RMTexto **analise_json, RMTexto **erro);
```

**Preconditions:** `entrada->mix` selado. Os demais campos são `NULL` ou áudios selados.

**Postconditions:**
- `RM_OK`: `*analise_json` segue o Modelo 1, com todas as regras de validação.
- `RM_ERRO_ANALISE`: `*erro` é uma das mensagens de `AnaliseError` ("Áudio silencioso ou curto demais para analisar.", "Não foi possível detectar batidas suficientes para estimar o andamento.", "Andamento detectado é inválido.", "Áudio curto demais: não foi possível formar nenhum compasso completo." ou "Áudio curto demais: é necessário pelo menos 1 compasso completo.").
- A função é determinística: a mesma entrada produz o mesmo JSON, byte a byte.

**Loop Invariants:** os do Algoritmo 7.

### Função 3: `rm_separar`

```c
RMStatus rm_separar(RMMotor *motor, RMJob *job, const char *caminho_pesos, const RMAudio *mix,
                    RMAudio *stems[4], RMTexto **erro);
```

**Preconditions:** `caminho_pesos` aponta para um arquivo já verificado por SHA-256; `mix` selado, a 44.100 Hz e estéreo.

**Postconditions:**
- `RM_OK`: `stems` contém drums, bass, other e vocals, cada um com o tamanho e a taxa do `mix`.
- A mesma entrada gera os mesmos stems (semente fixa).
- `RM_CANCELADO` ou erro: `stems` fica com quatro `NULL`.

**Loop Invariants:** cada segmento é inferido de forma independente, e a junção com sobreposição segue a ordem dos segmentos.

### Função 4: `validarPlano`

```swift
public func validarPlano(_ dados: JSONValor, analise: Analise, stems: Set<String>?) -> ResultadoValidacao
```

**Preconditions:** nenhuma. A função é total e aceita qualquer `JSONValor`.

**Postconditions:**
- Nunca lança erro nem trava.
- `erros` e `avisos` são iguais, texto e ordem, aos de `validacao.validar_plano` para a mesma entrada (Propriedade 4).
- `ok` se e somente se `erros` está vazio.
- Não altera `dados`.

**Loop Invariants:** ao validar a seção `i` (contando de 1), `total` é a soma dos `compassos` válidos das seções `1...i-1`, e os erros dessas seções já estão em `erros`, na ordem.

### Função 5: `schemaParaAnalise`

```swift
public func schemaParaAnalise(_ analise: Analise, stems: Set<String>?) -> JSONValor
```

**Preconditions:** `analise.bpm > 0` e `analise.secoes` não vazia.

**Postconditions:**
- `bpm.minimum == round(bpm × 0,8, 1)` e `bpm.maximum == round(bpm × 1,25, 1)`, com o arredondamento do Python.
- O `enum` de `fonte` (da seção e dos chops) é `[""]` seguido dos ids das seções.
- Sem `drums` entre os stems, `bateria_original.enum == [false]`. Sem nenhum stem de harmonia, `harmonia_original.enum == [false]`. Com `stems == nil`, nada é restringido.
- A serialização com `EscritorJSON` é idêntica à de `json.dumps(schema_para_analise(...), ensure_ascii=False, indent=2)`.

**Loop Invariants:** N/A.

### Função 6: `PlanejadorPorRegras.planejar`

```swift
public func planejar(_ analise: Analise, pedido: String, stems: Set<String>?) async throws -> JSONValor
```

**Preconditions:** `estilo` está entre os 6 presets; a análise tem pelo menos uma seção.

**Postconditions:**
- O resultado é igual, byte a byte depois de serializado, ao de `regras.PlanejadorPorRegras(bpm_alvo, estilo).planejar(analise, stems_disponiveis=stems)`.
- O BPM fica na faixa confortável (0,9× a 1,12× o original), arredondado como `_bpm_ajustado`.
- `validarPlano(resultado, analise, stems).ok` é verdadeiro (Propriedade 5).

**Loop Invariants:** N/A.

### Função 7: `PlanejadorGemini.planejar` e `revisar`

```swift
public func planejar(_ analise: Analise, pedido: String, stems: Set<String>?) async throws -> JSONValor
public func revisar(_ analise: Analise, pedido: String, planoAtual: JSONValor,
                    relatorio: JSONValor, stems: Set<String>?) async throws -> JSONValor
```

**Preconditions:** a chave existe no Keychain ou no ambiente. `relatorio` é o `paraDict()` de `julgarCritica`.

**Postconditions:**
- Os prompts são idênticos aos do Python. `planejar` envia "Pedido do usuário: …" (com o pedido padrão quando vazio), a análise em bloco `json` e a instrução final. `revisar` envia o pedido original, a análise, o plano atual e o relatório em blocos `json`, com o mesmo texto de correção.
- Devolve um plano aprovado por `validarPlano`, ou lança `PlanoInvalido` com os últimos erros, `ErroGemini` ou `CancellationError`.
- Respeita as pós-condições do Algoritmo 5.

**Loop Invariants:** os do Algoritmo 5.

### Função 8: `chaveDaMusica`

```swift
public func chaveDaMusica(_ url: URL) throws -> String
```

**Preconditions:** `url` é um arquivo legível.

**Postconditions:**
- O resultado é `"\(stem)_\(hex8)"`, em que `hex8` são os 8 primeiros caracteres hexadecimais de `sha256(String(tamanho) + 64 KiB iniciais + 64 KiB finais)`. Os 64 KiB finais só entram quando o arquivo passa de 64 KiB, como em `_chave_cache`.
- O resultado é igual ao do Python para o mesmo arquivo (Propriedade 20).

**Loop Invariants:** N/A.

### Função 9: `Plano.filtrarSecoes`

```swift
public func filtrarSecoes(_ selecao: String) throws -> Plano
```

**Preconditions:** nenhuma.

**Postconditions:**
- Os tokens são separados por vírgula, sem espaços nas pontas e comparados em minúsculas. Uma seção é escolhida se o seu índice (contando de 1) ou o seu nome estiver entre os tokens.
- Sem tokens, devolve o próprio plano.
- Sem nenhuma seção escolhida, lança erro com a mensagem do Python: "Nenhuma seção corresponde a '…'. Disponíveis: 1:intro, 2:build, …".
- O resultado preserva a ordem original e os campos globais (`bpm`, `kit`, `tom`, `swing`, `transpor_semitons` e `justificativa`).

**Loop Invariants:** N/A.

### Função 10: `GerenciadorDePesos.garantir`

```swift
public func garantir() async throws -> URL
```

**Preconditions:** há espaço em disco para o arquivo e o temporário. O usuário confirmou o download quando ele é necessário.

**Postconditions:**
- Devolve o caminho de um arquivo cujo SHA-256 é `PesoDoModelo.sha256` e cujo tamanho é `PesoDoModelo.tamanho`.
- Um download interrompido ou com hash errado não deixa arquivo em `Modelos/`.

**Loop Invariants:** durante a verificação, o hash cobre exatamente os bytes já lidos, em blocos de 1 MiB.

### Função 11: `rm_detalhar_analise`

```c
RMStatus rm_detalhar_analise(RMMotor *motor, RMJob *job, const RMEntradaAnalise *entrada,
                             const char *analise_json, RMTexto **detalhes_json, RMTexto **erro);
```

**Preconditions:** `entrada->mix` selado; `analise_json` é a análise da mesma entrada; `*detalhes_json == NULL`.

**Postconditions:**
- `RM_OK`: `*detalhes_json` segue o Modelo 8, com um bloco de grade a cada 8 compassos, uma força de grave por tempo e uma entrada de baixo por compasso.
- Não altera nada da análise v1. A mesma entrada gera o mesmo JSON, byte a byte.
- `RM_CANCELADO` ou erro: `*detalhes_json == NULL`.

**Loop Invariants:** os blocos da grade são processados em ordem, e o bloco `k` cobre os compassos `8k ... 8k + 7`.

### Função 12: `lintMusical`

```swift
public func lintMusical(_ dados: JSONValor, analise: Analise, detalhes: DetalhesDaAnalise?,
                        stems: Set<String>?, flags: Set<FlagDoMotor.ID>, limiares: Limiares) -> [AchadoDoLint]
```

**Preconditions:** nenhuma; a função é total.

**Postconditions:**
- Plano inválido: devolve lista vazia, porque os erros já vêm de `validarPlano`.
- Plano válido: devolve os achados do Algoritmo 9, ordenados por severidade, primeira seção e regra.
- Sem `detalhes`, as regras que dependem deles (`L-808-CONFIANCA`, `L-TOM-SEM-MARGEM`, `L-FONTE-SEM-TRAVA`) não disparam.
- Não altera `dados`.

**Loop Invariants:** os do Algoritmo 9.

### Função 13: `PlanejadorGeminiV2.planejarV2`

```swift
public func planejarV2(_ analise: Analise, detalhes: DetalhesDaAnalise, pedido: String,
                       stems: Set<String>?, flags: Set<FlagDoMotor.ID>) async throws -> ResultadoDoPlanejamentoV2
```

**Preconditions:** a chave existe; o catálogo de skills é válido; `detalhes` é da mesma análise.

**Postconditions:**
- Devolve um plano válido e o registro da sessão, ou lança `PlanoInvalido`, `ErroGemini` ou `CancellationError`.
- Respeita o orçamento e o critério de parada do Algoritmo 8.
- O registro lista as skills carregadas (nome, versão e hash) e o consumo do orçamento.

**Loop Invariants:** os do Algoritmo 8.

### Função 14: `Verificador.verificar` e `Verificador.reparar`

```swift
public func verificar(_ metricas: MetricasV2, master: SinalDoMaster, plano: Plano, analise: Analise,
                      detalhes: DetalhesDaAnalise?, limiares: Limiares) throws -> RelatorioDoVerificador
public func reparar(_ plano: JSONValor, relatorio: RelatorioDoVerificador, analise: Analise,
                    stems: Set<String>?) -> (plano: JSONValor, reparos: [ReparoAplicado])?
```

**Preconditions:** `metricas` são do render de `plano`; `plano` é válido.

**Postconditions:**
- `verificar` é pura e determinística; `aprovado` é verdadeiro se e somente se nenhum portão reprovou.
- `reparar` devolve `nil` quando nenhum portão reprovado tem reparo. Quando devolve um plano, ele difere do original só nas edições listadas.
- Nenhum reparo cria seção, muda `bpm`, `fonte` ou o número total de compassos.

**Loop Invariants:** N/A.

### Função 15: `CatalogoDeSkills.corpo`

```swift
public func corpo(_ nome: String, referencia: String?) throws(ErroDeSkill) -> String
```

**Preconditions:** o catálogo foi carregado por `carregarDoBundle`.

**Postconditions:**
- Devolve o corpo do `SKILL.md` (sem o frontmatter) ou o conteúdo da referência pedida, byte a byte como no bundle.
- Nome ou referência desconhecidos lançam o erro com a lista do que existe, que a ferramenta devolve ao LLM como texto.

**Loop Invariants:** N/A.

### Função 16: `resumir` (sessão A/B)

```swift
public func resumir(_ sessao: SessaoAB) -> ResumoAB
```

**Preconditions:** `sessao.revelada`.

**Postconditions:**
- Para cada comparação e critério, `n = vitorias + derrotas`, com empates fora, e `pMelhora = Σ_{k ≥ vitorias} C(n, k) / 2^n`.
- O intervalo é o de Clopper-Pearson a 95%.
- Os ensaios de controle não entram nas contagens; entram só no viés de lado.

**Loop Invariants:** N/A.

## Example Usage

```swift
// 1. Uso pela interface: o store enfileira um job completo para o projeto aberto.
let id = store.fila.enfileirar(.completo, projeto: projeto.id, opcoes: projeto.opcoes)
// A UI observa store.fila.jobs[id]: etapa, porcentagem, logs e estado. Cancelar chama:
store.fila.cancelar(id)
```

```swift
// 2. Pipeline sem UI (testes de integração): música sintética, planejador por regras e render.
let motor = MotorNativo(threads: 7, cacheDeCompassosMB: 1024)
let (mix, stems) = try await motor.gerarMusicaDeTeste()
let analise = try await motor.analisar(.init(mix: mix, vocal: stems.vocals, base: stems.bass,
                                             harmonia: stems.other)) { _ in }
let dados = try await PlanejadorPorRegras(bpmAlvo: 124, estilo: "garage")
    .planejar(analise, pedido: "", stems: ["vocals", "drums", "bass", "other"])
let validacao = validarPlano(dados, analise: analise, stems: ["vocals", "drums", "bass", "other"])
precondition(validacao.ok, validacao.erros.joined(separator: "\n"))
let render = try await motor.renderizar(analise: analise, plano: dados,
                                        stems: .init(vocal: stems.vocals, bateria: stems.drums, harmonia: stems.other),
                                        opcoes: .init(buses: .todos, metricas: true)) { _ in }
let relatorio = julgarCritica(render.metricas, plano: try Plano(json: dados), analise: analise)
try motor.gravarWAV(render.master, em: pasta.appending(path: "remix.wav"), bits: 24)
try motor.exportarMIDI(analise: analise, plano: dados, para: pasta.appending(path: "arranjo.mid"))
print(relatorio.resumoTexto())
```

```swift
// 3. Propriedade com PropertyBased (Swift Testing): a validação nunca lança erro e ok ⇔ sem erros.
import PropertyBased
import Testing
@testable import RemixCore

@Test func validacaoETotal() async {
    await propertyCheck(input: GeradoresDePlano.jsonQualquer) { dados in
        let r = validarPlano(dados, analise: .fixtureCincoSecoes, stems: nil)
        #expect(r.ok == r.erros.isEmpty)
    }
}
```

```swift
// 4. Teste de fidelidade de uma primitiva do C++ via rm_diagnostico.
@Test(.enabled(if: Referencias.versionadas.existem))
func chromaCqtIgualAoLibrosa() async throws {
    let ref = try Referencias.versionadas.npy("sintetica/analise/croma_acordes.npy")
    let obtido = try await motor.diagnostico("chroma_cqt", parametros: ["fmin": "C2", "n_octaves": 5],
                                             entrada: Referencias.versionadas.harmonicoSintetico())
    #expect(erroRelativoMaximo(obtido, ref) <= Tolerancias.atual.chromaCqt)
}
```

```swift
// 5. Fases de qualidade: o mesmo plano de 27/11 sem flags e com uma flag, com métricas v2 e lint.
let dados = try projeto.versaoDoPlano(1)                       // o plano importado do job 5be1a1ff214444f2
let achados = lintMusical(dados, analise: analise, detalhes: detalhes, stems: stems.disponiveis(),
                          flags: [], limiares: .doBundle)
// esperado nesse plano: L-EMPILHAMENTO, L-BUILDS-IGUAIS, L-KICK-808, L-ROLO-E-BREQUE, L-FRASE-8, ...
let base = try await motor.renderizar(analise: analise, plano: dados, stems: stemsDoRender,
                                      opcoes: .init(buses: .todos, metricas: .v2)) { _ in }
let candidata = try await motor.renderizar(analise: analise, plano: dados, stems: stemsDoRender,
                                           opcoes: .init(buses: .todos, metricas: .v2,
                                                         flags: ["F-GRAVE-DUCK"])) { _ in }
#expect(candidata.buses["vocal"] == base.buses["vocal"])        // Propriedade 28: a flag só mexe no grave e no master
```

```swift
// 6. Sessão de preferência A/B: sem flags contra com F-GRAVE-DUCK em 4 músicas, 3 repetições.
let pedido = PedidoDeSessaoAB(tipo: .preferencia, semente: .aleatoria(),
                              musicas: ["Guess", "Hot & Sexy", "Danceteria", "I'm your girl right"],
                              linhaDeBase: .flags([]),
                              candidata: .flags(["F-GRAVE-DUCK"]),
                              trechos: .ultimoBuildEInicioDoDrop(compassosDeDrop: 8), repeticoes: 3)
let id = store.fila.enfileirar(.prepararAB, projeto: projeto.id, opcoes: .init(pedidoAB: pedido))
// A tela A/B toca X e Y, registra as respostas e, depois de revelar, mostra resumir(sessao).
```

## Correctness Properties

Cada propriedade é universal e vira um teste baseado em propriedades (PropertyBased) ou um teste dourado sobre todas as entradas de referência. "Referência" quer dizer o valor capturado do Python na Fase 1. As propriedades 1 a 11 tratam de formato, JSON e domínio; as 12 a 19, do motor; as 20 a 26, de persistência, planejamento e app; as 27 a 36, das fases de qualidade. Os cabeçalhos usam "Property N" porque o formato de spec exige, e o resto do documento as chama de Propriedade N.

### Property 1: Ida e volta do JSON

Para todo `JSONValor` `v` sem `NaN`, `LeitorJSON.ler(EscritorJSON.escrever(v)) == v`. Para todo payload de referência (schemas, resumos, planos das regras, prompts), `EscritorJSON.escrever` produz os mesmos bytes UTF-8 que `json.dumps(..., ensure_ascii=False, indent=2)`.

**Validates: Requirements 4.1, 4.6**

### Property 2: Contrato Swift↔C++

Para todo plano válido `p` (gerado ou de referência), o plano que o C++ devolve em `rm_diagnostico("eco_plano")`, decodificado no Swift, é igual a `Plano(json: p)`. Para toda análise `a`, `Analise(json: eco(a)) == a`.

**Validates: Requirements 1.5**

### Property 3: Decodificação dos planos existentes

Para todo arquivo em `exemplos/*.json` e todo `plano.json` gerado pela GUI, `validarPlano` com a análise da referência correspondente devolve o mesmo resultado do Python e, quando aprovado, `Plano(json:)` não lança erro e sua forma normalizada é igual a `Plano.de_dict(dados).para_dict()`.

**Validates: Requirements 23.1, 23.2**

### Property 4: Paridade da validação

Para todo caso do corpus de mutações (plano base, mutações, conjunto de stems), `validarPlano` devolve `erros` e `avisos` idênticos aos do Python, mesmo texto e mesma ordem. Para todo `JSONValor` gerado aleatoriamente, `validarPlano` termina sem lançar erro e `ok == erros.isEmpty`.

**Validates: Requirements 19.1, 19.2, 19.3**

### Property 5: O planejador por regras sempre gera um plano válido

Para toda análise gerada (1 a 12 seções contíguas, energias e vocais em [0, 1], BPM entre 75 e 185, tom qualquer), todo estilo, todo `bpmAlvo` entre 60 e 200 e todo conjunto de stems, `validarPlano(planejar(...)).erros` é vazio e o BPM fica entre 0,9× e 1,12× o original.

**Validates: Requirements 22.1, 22.2**

### Property 6: Grade

Para todo BPM em [40, 240], todo `swing` em [0, 0,4] e todo compasso `c` em [0, 160]: `amostra` é não decrescente; `amostra(c + 1) − amostra(c)` difere de `240·sr/bpm` em no máximo 1 amostra; `passo(c, i)` não depende de `swing` para `i` par; e, nos pontos de referência, os valores são iguais aos do Python.

**Validates: Requirements 8.1, 8.2**

### Property 7: Padrões de 32 passos

Para todo padrão `p` de 32 passos e todo compasso `k`, `padraoDoCompasso(p, k)` é a primeira metade de `p` se `k` é par e a segunda se é ímpar. Para todo padrão de 16 passos ou vazio, o resultado é o próprio padrão.

**Validates: Requirements 12.5**

### Property 8: Notas

Para toda análise, plano válido, seção e compasso: `resolverNotaBaixo` fica em [28, 39] (Mi1 a Ré#2) mesmo com transposição; com `seguir_original`, a classe da nota é a nota do baixo da origem (ou do acorde, ou do recuo de até 3 compassos), como no Python. A condução de vozes preserva o conjunto de classes de altura do acorde e mantém cada nota em `[48 + 12·oitava, 76 + 12·oitava]` sempre que existe candidata nessa faixa.

**Validates: Requirements 12.6, 12.7**

### Property 9: MIDI

Para todo plano válido, o arquivo exportado é um SMF formato 1 bem formado. Os tamanhos dos chunks batem, toda VLQ decodifica para o valor codificado, todo Note On tem um Note Off posterior ou no mesmo tick (com o Note Off antes do Note On no mesmo tick) e a bateria está no canal 10. Para todo plano de referência, os bytes são iguais aos do `midi.exportar_midi`.

**Validates: Requirements 15.1, 15.2**

### Property 10: Preview parcial

Para todo plano e toda seleção, `filtrarSecoes` devolve uma subsequência das seções na ordem original, preserva os campos globais, a seleção "1,2,…,n" devolve o plano inteiro e uma seleção sem correspondência lança o erro com a lista de seções disponíveis.

**Validates: Requirements 23.3, 23.4**

### Property 11: Schema e stems

Para toda análise e todo conjunto de stems, um plano que o schema restringe (`bateria_original` ou `harmonia_original` com `enum [false]`) e que usa o campo como `true` também é rejeitado por `validarPlano`. Para todo plano gerado pelas regras, um validador de JSON Schema mínimo (só nos testes) aceita o plano contra `schemaParaAnalise`.

**Validates: Requirements 20.3, 20.4**

### Property 12: PCG64

Para toda semente de referência, os primeiros N valores de `proximo64`, `proximoReal` e `normalPadrao` são iguais bit a bit aos de `np.random.default_rng(semente)`. Para toda semente gerada, a média e a variância de 10⁵ normais ficam dentro de 5 desvios padrão de 0 e 1.

**Validates: Requirements 5.1, 5.2**

### Property 13: Determinismo do render

Para todo plano válido e todos os stems, dois renders seguidos produzem master e buses idênticos bit a bit, e o render com 1 thread é idêntico ao render com N threads.

**Validates: Requirements 12.2**

### Property 14: Limites do render

Para todo plano válido, inclusive com stems silenciosos: o master tem `amostra(totalCompassos) + CAUDA` amostras, nenhuma amostra é NaN ou infinita, o módulo de toda amostra é no máximo 0,99 e os marcos começam nas posições da grade.

**Validates: Requirements 12.3, 12.4**

### Property 15: Loudness

Para todo sinal não silencioso `x` com pelo menos 0,45 s e todo ganho `g` em [0,01, 10], `lufs(g·x) − lufs(x)` difere de `20·log10(g)` em no máximo 0,01 LU; trocar os canais não muda o resultado; e silêncio devolve `nil`. Nos sinais de referência, a diferença para o pyloudnorm é de no máximo 0,01 LU.

**Validates: Requirements 6.2, 6.3**

### Property 16: Filtros

Para toda especificação de Butterworth usada pelo código (ordem, corte e tipo) e todos os sinais `x` e `y` e escalares `a` e `b`, `sosfilt(a·x + b·y)` difere de `a·sosfilt(x) + b·sosfilt(y)` por no máximo o erro de arredondamento; a resposta no corte fica a −3,01 dB ± 0,01 dB; e as saídas de referência batem dentro da tolerância do manifesto.

**Validates: Requirements 5.4, 5.5**

### Property 17: Time-stretch

Para todo compasso de referência, todo fator em [0,8, 1,25], toda transposição em [−3, 3] e todo tipo de stem, `esticarCompasso` devolve `alvo + CROSSFADE` amostras; uma entrada silenciosa produz silêncio; e o resultado bate com o `pb.time_stretch` da referência dentro da tolerância.

**Validates: Requirements 9.2, 9.3**

### Property 18: Efeitos

Para todo efeito e configuração usados pelo render e todo sinal de referência, a saída tem o mesmo tamanho da entrada, está alinhada a ela (a latência do BrickwallLimiter é compensada) e bate com o pedalboard dentro da tolerância. Para todo sinal, a saída do BrickwallLimiter com teto de −1 dBFS fica dentro de ±10^(−1/20).

**Validates: Requirements 10.2, 10.3**

### Property 19: Análise

Para toda entrada de referência, a análise nativa respeita as regras do Modelo 1. Na música sintética, compassos, seções, rótulos, acordes, notas do baixo e tom são iguais aos da referência, e os inícios de compasso diferem em no máximo 1 ms. Nas músicas reais, valem as metas de concordância da seção "Fidelidade". Para todo áudio silencioso ou com menos de 1 s, `rm_analisar` devolve `RM_ERRO_ANALISE` com a mensagem do Python.

**Validates: Requirements 7.2, 7.3, 7.5**

### Property 20: Chave de cache

Para todo arquivo, `chaveDaMusica` é igual à `_chave_cache` do Python. Para todos os bytes gerados, alterar um byte dos 64 KiB iniciais ou dos 64 KiB finais, ou o tamanho, muda a chave, e dois arquivos com o mesmo conteúdo e o mesmo nome têm a mesma chave.

**Validates: Requirements 32.5, 32.6**

### Property 21: Loop do Gemini

Para toda sequência gerada de respostas do modelo (planos válidos e inválidos, JSON malformado, pedidos de schema, chamadas malformadas, só texto e combinações), com um transporte simulado:
- o loop faz no máximo 8 requisições e executa no máximo 12 ferramentas;
- devolve o último plano válido registrado, quando existe;
- com `store=false`, todo passo do modelo aparece intacto, inclusive as assinaturas, em todas as requisições seguintes; com `store=true`, cada requisição depois da primeira leva o `previous_interaction_id` da anterior e só as entradas novas;
- todo resultado de função tem o `id` da chamada respondida;
- a chave nunca aparece em log, erro ou corpo de requisição;
- o comportamento acima vale igual para o `TransporteInteractions` e para o `TransporteGenerateContent`, quando ele existir.

**Validates: Requirements 25.1, 25.2, 25.4, 25.5**

### Property 22: Catálogo e níveis

Para todo modelo do catálogo e todo nível oferecido pela UI, o nível pertence a `modelo.niveis`. "Padrão do modelo" envia `nivelPadrao`.

**Validates: Requirements 26.2, 26.3**

### Property 23: Chops

Para todo banco de sílabas, todo grau e toda transposição, a sílaba escolhida minimiza `|alvo + transpor − midi|` (zona de tecla), o ajuste de afinação fica em [−12, 12] semitons e a duração tocada nunca passa de uma colcheia.

**Validates: Requirements 13.2**

### Property 24: Crítica

Para todas as métricas e todo plano, `julgarCritica` só gera os problemas previstos em `critica.py`. `vocal_exposto_frac` fica em [0, 1]. `lufs_mix` é `nil` se e somente se o trecho tem menos de 0,45 s ou é silencioso. Para todo render de referência, o conjunto de problemas é igual ao do Python, salvo os empates registrados.

**Validates: Requirements 14.1, 14.4**

### Property 25: Persistência

Para todo projeto, salvar e reabrir devolve o mesmo projeto. Uma gravação interrompida em qualquer ponto deixa a versão anterior intacta, porque a escrita é feita num temporário e depois renomeada.

**Validates: Requirements 32.1, 32.2**

### Property 26: Cancelamento

Para toda operação do motor e todo instante de cancelamento, o job termina como cancelado sem arquivos parciais, sem vazamento de handles e com os caches no estado anterior ou com entradas completas.

**Validates: Requirements 28.4, 28.5**

### Property 27: Sem flags, o render é o de antes da Q2

Renomeada em 01/12/2026 (R9), quando o usuário tirou o perfil `v1` (antes: "O perfil v1 é a paridade"). Para todo plano e todos os stems, o render sem flags é idêntico, bit a bit (master, cada bus, `render.json` fora das chaves da Q2 e `metricas-v2.json`), ao render do motor de antes da Q2 (commit `9c6096b`), cujas impressões ficam em `Tests/Impressoes/render-antes-da-q2.json`, e passa em todas as propriedades de paridade (6 a 19 e 24). É a guarda contra regressão da linha de base do A/B de cada flag; nenhum número foi melhorado. Para todo plano formato 2, o render sem flags é igual ao render do mesmo plano sem os campos v2, e o aviso lista exatamente os campos ignorados.

**Validates: Requirements 36.1, 36.2**

### Property 28: Cada flag só altera o que declara

Para toda flag `f` sem `alteraAnalise` e todo plano válido, os buses fora de `f.busesAlterados` são idênticos, bit a bit, entre o render sem flags e o render com só `f` ligada. Uma flag que o motor desliga por faltar o pré-requisito devolve o render sem flags inteiro, com o aviso. (Até a R9, a comparação era contra o render `v1`.)

**Validates: Requirements 36.3**

### Property 29: Compatibilidade do formato do plano

Para todo plano sem campo do formato 2 (os de `exemplos/`, os da GUI e os gerados, com ou sem `"formato": 2`), a validação e a decodificação no código das fases de qualidade dão o mesmo resultado que na paridade (Propriedades 3 e 4). Para todo plano formato 2 cujos campos estão nos valores equivalentes aos de antes, o render sem flags é igual ao render sem flags do plano sem esses campos (até a R9: o render `v2` sem flags igual ao render `v1` do plano v1).

**Validates: Requirements 37.1, 37.4**

### Property 30: Lint determinístico e referenciado

Para todo `JSONValor`, `lintMusical` termina sem erro, devolve a mesma lista para a mesma entrada, não muda o resultado de `validarPlano` e só devolve achados para planos válidos. Todo achado aponta uma skill e um título que existem no bundle e um limiar que existe em `limiares.json`. Nos planos de 27/11, o lint aponta pelo menos `L-EMPILHAMENTO`, `L-KICK-808` e `L-FRASE-8`.

**Validates: Requirements 41.1, 41.2, 41.5**

### Property 31: Catálogo de skills íntegro

Para toda skill do bundle: o frontmatter segue a especificação Agent Skills (nome, descrição e metadados) e o nome é igual ao do diretório; o corpo e as referências cabem no orçamento; as referências ficam a um nível do `SKILL.md`; o hash de cada arquivo bate com o manifesto da versão; toda marca de evidência cita uma fonte de `FONTES.md` ou um limiar de `limiares.json`; e toda regra `validado` ou `formalizado` cita fonte `conferida`. O resumo do catálogo tem os mesmos bytes para a mesma versão do bundle.

**Validates: Requirements 38.1, 38.4, 38.5**

### Property 32: O loop v2 respeita orçamento e parada

Para toda sequência gerada de respostas do modelo, com transporte e motor simulados: nenhum limite do `OrcamentoV2` é ultrapassado; ferramentas sem orçamento respondem com o motivo e não executam; o plano devolvido é válido e, se alguma verificação passou, é um dos verificados; dois registros seguidos com a mesma impressão digital encerram a sessão; nenhuma ferramenta além de `registrar_plano` muda o plano; `ouvir_previa` não aparece nas declarações com o áudio experimental desligado; e a chave não aparece em nenhum registro.

**Validates: Requirements 40.1, 40.2, 40.4**

### Property 33: O verificador termina e não piora o plano

Para todo plano válido e todas as métricas geradas: `verificar` é determinístico; o laço de reparo faz no máximo 2 rodadas; todo plano intermediário é válido; cada rodada aceita reduz estritamente a dívida; e um portão duro reprovado sempre vira erro do job, nunca um render entregue como aprovado.

**Validates: Requirements 42.2, 42.3, 42.5**

### Property 34: A/B cego e reproduzível

Para todo pedido de sessão: a mesma semente gera a mesma ordem, os mesmos lados e o mesmo X; cada par aparece nas duas posições; todo ganho de igualação é menor ou igual a 0 dB e a diferença de loudness dentro de cada ensaio fica em até 0,1 LU; nenhuma informação de origem aparece na tela antes de revelar; e respostas gravadas sobrevivem a uma interrupção em qualquer ponto.

**Validates: Requirements 44.3, 44.4, 44.6**

### Property 35: Métricas v2 coerentes

Para todo sinal: o true peak é maior ou igual ao pico de amostra; a redução de ganho do limiter é maior ou igual a 0; o Momentary e o Short-term de um sinal estacionário ficam a até 0,1 LU do LUFS integrado dele; multiplicar o sinal por `g` soma `20·log10(g)` ao Momentary e ao Short-term (como na Propriedade 15); e o LRA é `null` com menos de 1 minuto de sinal. Nos dois remixes de 27/11, as métricas nativas reproduzem os números da triagem dentro das tolerâncias fixadas na fase Q1.

**Validates: Requirements 35.2, 35.7**

### Property 36: O áudio do LLM nunca decide

Para toda sessão do planejador v2, o resultado dos portões do verificador, os reparos aplicados e a aprovação de uma flag no A/B são os mesmos com e sem os vereditos de `ouvir_previa`: trocar esses vereditos por outros textos quaisquer não muda nenhuma decisão automática.

**Validates: Requirements 43.3**

## Fidelidade ao Python e referências

### O que a Fase 1 captura

Um script temporário, `scripts/capturar_referencias.py`, roda com a `.venv` atual e grava tudo abaixo. Ele não lê o `.env`, não chama `tem_chave_gemini()` e não usa a rede. Para gravar os intermediários, o script refaz a sequência de `analisar()` chamando as funções privadas na mesma ordem, e envolve as funções do librosa no namespace onde elas são chamadas (por exemplo, `estimate_tuning` dentro de `librosa.feature.spectral`) para registrar entradas e saídas.

| Grupo | Conteúdo | Onde fica |
|---|---|---|
| Ambiente | Python 3.11, numpy 2.4.6, scipy 1.17.1, librosa 0.11.0, soxr 1.1.0 (libsoxr 0.1.3-14-ga66f3ee), pedalboard 0.9.26, pyloudnorm 0.2.0, soundfile 0.14.0 (libsndfile 1.2.2), demucs 4.1.0, torch 2.15.0, commit do repositório | `manifesto.json` (versionado) |
| Música sintética | Hash do mix e dos 4 stems em PCM_16, RMS por compasso e três trechos de 0,5 s por stem | versionado |
| Decodificação | Número de amostras e os 2 s iniciais de cada MP3 real decodificado pelo libsndfile | local |
| Análise, etapa por etapa | Sinal a 22.050 Hz (hash e RMS por compasso); `onset_strength` (hops 512, 256, 128 e 64); tempo do tracker; batidas das duas chamadas; autocorrelação e pico do BPM pelo compasso; teste de andamento estável; ataques e forças; período e fase do pente; pontuação das 16 semicolcheias e o "1"; `inicios_compasso`; `tuning` de cada `chroma_cqt`; features por compasso; energia; presença vocal; novidade, nitidez, limiar e limites de cada deslocamento; seções; RMS por compasso dos HPSS; croma do baixo e dos acordes por compasso; notas do baixo; acordes; correlações das 24 tonalidades | sintética versionada; reais locais |
| Chops | Sinal da seção a 22.050 Hz, envelope, picos, ataques, `f0` e `voiced` do pYIN, candidatas e sílabas finais, decisões de `fundamental` e saídas de `tocar` para alguns ajustes | idem |
| DSP | Para impulso, ruído com semente 7, varredura logarítmica, senoide de 1 kHz a −20 dBFS e 2 s do vocal sintético: cada `butter` com os parâmetros que o código usa (registrados interceptando `scipy.signal.butter` durante um render e uma análise) com `sosfilt` e `sosfiltfilt`; cada configuração de efeito do render (filtros de 1ª ordem de 150, 200 e 2.500 Hz; os cinco compressores; os reverbs do vocal, dos sintes e dos chops; o delay pontuado; distorções; ganhos; LadderFilter LPF24, HPF24 e HPF12 com as varreduras de `_varrer_filtro_com_cauda`; BrickwallLimiter); `time_stretch` com as três opções por stem, fatores 0,85, 0,95, 1,0, 1,05 e 1,2 e transposições −2, 0 e +3; afinação com formantes de −12, −5,5, 0 e +7 semitons; pyloudnorm em senoides, ruído e estéreo assimétrico | versionado (sinais curtos) |
| PCG64 | Primeiros 4.096 valores de `standard_normal` e `random()` para cada semente usada no código (1, 2, 3, 4, 7, 11, 12, 13, 14, 21, 22, 23, as de `ruido_branco` dos risers e as do supersaw e do piano) | versionado |
| Síntese | Kits house e funk, `nota_808` (todas as notas de 28 a 39, seca ou não, com três durações), `nota_de_baixo`, `nota_slap`, `tocar` para cada instrumento com notas soltas e acordes, `caixa_de_rolo` nas 5 afinações, `impacto`, `sirene` | versionado |
| Render | Para a música sintética e cada plano de teste (os 6 estilos das regras e variantes que exercitam todos os campos): comprimento, `fim_musical`, marcos, LUFS por bus e por seção, RMS por compasso do master, energia por oitava em cada seção, relatório (`para_dict`) e posições dos cortes do vocal. Para as músicas reais, os mesmos resumos e os WAV completos | resumos versionados; WAV locais |
| Planejamento | Saídas das regras (6 estilos × análises de referência × BPM alvo de 90, 118, 124, 130 e 174); `schema_para_analise` e `resumo_para_llm` com várias combinações de stems; prompts de `planejar` e `revisar` (capturados com uma fábrica de agente falsa, como nos testes atuais); casos de `_extrair_json_texto`, `montar_pedido`, `classe_da_nota`, `camelot` e `filtrar_secoes` | versionado |
| Corpus de validação | Cerca de 600 casos descritos como plano base, mutações (caminho e valor) e stems, com `erros` e `avisos` do Python. As mutações trocam tipos, saem das faixas, apagam chaves, usam enums inválidos, `NaN`, booleanos no lugar de números e números reais no lugar de inteiros | versionado (`.jsonl`) |
| MIDI | Bytes de `exportar_midi` para cada plano de teste com a análise sintética e para os planos de `exemplos/` e da GUI com as análises reais compatíveis | sintética versionada; reais locais |
| Linha de base | Tempo e pico de memória do Python para separação, análise e render da música sintética e de uma música real | versionado (`linha-de-base-python.json`) |
| Linha de base de qualidade | Os scripts da triagem de 28/11 (métricas dos dois `remix.wav`, trava da grade, margem do tom, afinação, 808 contra o pYIN do baixo, emendas do esticamento e render curto com buses), rodados de novo e com as saídas guardadas; o `remix.wav`, o `plano.json` e o `arranjo.mid` dos dois jobs de 27/11, com hash; a análise de "Hot & Sexy" refeita | local (`.stems/referencias/qualidade/`) |

O script roda duas vezes. Qualquer diferença entre as duas execuções é registrada no manifesto como não determinismo do Python, e esse campo deixa de ser comparado com tolerância zero.

### Formato e local

- Versionado, em `macos/RemixStudio/Tests/Referencias/`: arrays em `.npy` (o Swift lê com um parser de cerca de 80 linhas: cabeçalho, `descr` `<f4`, `<f8`, `<i4`, `<i8` ou `|b1`, ordem C), estruturas em `.json` e `.jsonl` e MIDI em `.mid`. O `manifesto.json` lista cada arquivo com SHA-256, origem e tolerância.
- Local: `.stems/referencias/<musica>/`, para tudo o que vem de músicas reais. As suítes que dependem disso usam `.enabled(if:)` e são puladas quando a pasta não existe.
- Os testes acham os dois locais pelo caminho relativo ao `#filePath` ou pela variável `REMIX_REFERENCIAS_LOCAIS`.

### Tolerâncias

As metas abaixo são iniciais. Na primeira porta de cada primitiva, o erro observado é medido nas fixtures, e a tolerância definitiva é fixada no manifesto como o maior entre 4 vezes o erro observado e o piso da tabela. Depois de fixada, qualquer regressão acima dela reprova o teste.

| Artefato | Comparação | Meta inicial |
|---|---|---|
| PCG64, grade, notas MIDI, marcos, comprimentos | igualdade exata | 0 |
| Regras, schema, resumo, prompts, mensagens de validação, `para_dict` da crítica | bytes iguais | 0 |
| MIDI | bytes iguais | 0 |
| Síntese (kits, notas, instrumentos) | erro absoluto máximo | 1e-6 |
| `butter`, `sosfilt`, `sosfiltfilt`, `lfilter` | erro relativo máximo, float64 | 1e-9 |
| LUFS | diferença absoluta | 0,01 LU |
| Rubber Band (mesma versão e flags) | SNR da diferença | medir; se não for bit a bit, meta de 90 dB |
| Efeitos portados do JUCE e do pedalboard | SNR da diferença | 60 dB |
| STFT, mel, onset, MFCC | erro relativo por quadro | 1e-4 |
| CQT, croma, HPSS, pYIN (f0 em quadros sonoros) | erro relativo por quadro ou em cents | 1e-3 ou 1 cent |
| BPM | erro relativo | 0,1% |
| Inícios de compasso | diferença absoluta | sintética: 1 ms; reais: mediana de 2 ms |
| Seções, rótulos, acordes, baixo, tom | sintética: igualdade; reais: concordância | acordes e baixo iguais em 95% dos compassos, limites de seção iguais em 90%, tom igual |
| Render: LUFS por seção e por bus | diferença absoluta | 0,2 LU |
| Render: problemas da crítica | conjunto igual | 0, salvo empates registrados |

### O que fazer quando a análise em C++ divergir

1. **Localizar.** A cascata do Algoritmo 7 compara as etapas na ordem e aponta a primeira que sai da tolerância. A correção começa nela, nunca numa etapa posterior.
2. **Corrigir a porta.** Diferenças de parâmetro, janela, preenchimento, ordem de soma ou arredondamento são defeitos da porta.
3. **Registrar empates.** Se uma decisão discreta muda porque um valor está a menos de ε de um limiar (por exemplo, a margem da terça de 0,03 ou o limiar de novidade) e a referência está do outro lado, o caso entra em `empates.json` (música, compasso, etapa, valores e limiar). O teste aceita os dois resultados só para os casos registrados.
4. **Trocar a implementação antes do limiar.** Uma divergência sistemática que a porta não resolve, como a energia de croma deslocada por outro reamostrador, leva primeiro a trocar a implementação (por exemplo, voltar ao soxr), não a mexer no limiar.
5. **Mudar um limiar só com registro.** Um limiar muda apenas com uma entrada em `docs/decisoes-limiares.md`, reprocessamento de todas as referências, concordância igual ou maior que a anterior em todas elas e aprovação do usuário por audição. Os números do Python continuam sendo a referência.
6. **Não corrigir defeito herdado na porta.** Se a porta reproduz um comportamento ruim do Python (por exemplo, as quedas nas emendas do esticamento ou o 808 sem sidechain no funk), isso é paridade, não defeito. A correção vira uma flag (D22), e o render sem flags continua igual ao Python.

### Aprovação por audição na porta fiel

Aprovar a porta fiel quer dizer "soa igual ao Python", não "soa bem". Os critérios de audição das Fases 3, 4 e 6 usam o ABX da tela A/B (Componente 13): para cada música real e cada versão de plano escolhida, o ouvinte compara o render do Python com o render nativo sem flags do mesmo plano. A etapa passa quando o ouvinte não distingue os dois acima do acaso e as tolerâncias numéricas da tabela acima também passam. Se o ouvinte distingue, a diferença é tratada como defeito da porta e investigada pela cascata, mesmo que o nativo pareça melhor. Melhorar é trabalho das fases de qualidade.

### Conflito com o `.gitignore`

O `.gitignore` ignora `*.wav`, `*.mp3` e `.stems/`. As fixtures versionadas não usam WAV (D21), então não há conflito. Os testes de leitura e escrita de WAV geram os arquivos numa pasta temporária: o motor grava e o AVFoundation lê de volta. Os testes de MP3 usam os MP3 locais das sessões e são pulados sem eles. Um teste reprova se algum arquivo em `Tests/Referencias/` passar de 2 MB ou se o total passar de 25 MB.

## Error Handling

Os erros aparecem no painel de progresso (faixa de erro, como o `errorBox` da GUI) e no log do job. As mensagens de domínio são as do Python. As mensagens novas, sobre Keychain, pesos e formatos, são em português e dizem o que fazer.

### Error Scenario 1: formato de áudio não suportado ou arquivo corrompido

**Condition**: o `AVAudioFile` não abre o arquivo ou falha no meio da leitura. Os candidatos são OGG Vorbis e Opus (a GUI aceitava `.ogg` e `.opus`, mas o suporte do AVFoundation no macOS 27 ainda precisa ser confirmado, R12) e MP3 com quadros corrompidos.
**Response**: "Não foi possível ler '<arquivo>' (<motivo do sistema>). Converta para WAV, FLAC, AIFF, M4A ou MP3." O projeto não muda.
**Recovery**: o usuário importa outro arquivo. Se OGG ou Opus forem necessários, um decodificador vendorizado (stb_vorbis ou libopus com opusfile) entra como item novo.

### Error Scenario 2: áudio que não pode ser analisado

**Condition**: silêncio, menos de 1 s, batidas insuficientes ou nenhum compasso completo (`RM_ERRO_ANALISE`).
**Response**: as mensagens de `AnaliseError`, que estão listadas na Função 2. O job termina com erro e nada vai para o cache.
**Recovery**: o usuário troca a música ou os stems.

### Error Scenario 3: stems prontos incompletos ou incoerentes

**Condition**: falta `vocals.wav`; o plano usa `bateria_original` sem `drums.wav`; ou usa `harmonia_original` sem nenhum stem de harmonia.
**Response**: "Falta …/vocals.wav (drums.wav é opcional)" e os erros de validação do Python, como "usa bateria_original, mas não há drums.wav disponível (o separador UVR não separa bateria)". O texto é mantido mesmo sem o UVR, porque vale também para stems prontos de vocal e instrumental.
**Recovery**: o usuário completa os stems ou o LLM corrige o plano no loop de ferramentas.

### Error Scenario 4: pesos do Demucs ausentes, corrompidos ou indisponíveis

**Condition**: o arquivo não existe, o tamanho ou o SHA-256 não confere, ou o download falha.
**Response**: sem pesos, a UI pede confirmação para baixar 84 MB do Hugging Face. Com hash errado, o temporário é apagado e aparece "Os pesos baixados não conferem (SHA-256). Nada foi salvo.". Sem rede, aparece "Sem conexão para baixar os pesos. Use stems prontos ou tente de novo.".
**Recovery**: tentar de novo, apontar em Ajustes para um arquivo local (por exemplo, os pesos gerados na Fase 1, que precisam ter o mesmo hash ou um hash registrado em `VENDOR.md`) ou usar stems prontos.

### Error Scenario 5: falhas da API do Gemini

**Condition**: chave ausente, chave inválida (401 ou 403), cota (429), erro do servidor (5xx), timeout, bloqueio de segurança, nível de raciocínio não aceito (400) ou chamada de função malformada.
**Response**: a política de novas tentativas do Componente 5. A mensagem final diz a causa e nunca mostra a chave. Sem chave, o modo Automático usa as regras, como `tem_chave_gemini()`. No modo Gemini, aparece "Configure a chave do Gemini em Ajustes ▸ Gemini (crie em https://aistudio.google.com/app/api-keys)".
**Recovery**: o usuário corrige a chave, troca o modelo ou o nível, ou usa as regras.

### Error Scenario 6: o LLM não produz um plano válido

**Condition**: os limites de 8 chamadas de modelo ou 12 de ferramenta acabam sem plano aprovado, e o texto final não contém JSON válido.
**Response**: `PlanoInvalido`, com o texto do Python: "O LLM não conseguiu gerar um plano válido:" seguido dos últimos erros. O log mostra os erros de cada tentativa.
**Recovery**: o usuário ajusta o pedido, troca o modelo ou o nível, ou parte do plano das regras e edita.

### Error Scenario 7: plano editado inválido

**Condition**: o JSON do editor não abre ou é reprovado por `validarPlano`.
**Response**: JSON malformado mostra "JSON do plano inválido: <motivo> (linha L, coluna C)" e posiciona o cursor. Erros de validação aparecem como lista no painel Plano, e nada é renderizado.
**Recovery**: o usuário corrige. "Validar" pode ser usado sem renderizar.

### Error Scenario 8: falha na revisão

**Condition**: `revisar` lança erro ou devolve um plano reprovado.
**Response**: como no Python, o render inicial é mantido e o log mostra "Revisão automática ignorada (<erro>); mantido render inicial.".
**Recovery**: nenhuma ação necessária.

### Error Scenario 9: memória insuficiente

**Condition**: o render, a análise ou a separação pedem mais memória do que há (`RM_ERRO_MEMORIA`), ou a estimativa prévia passa do limite.
**Response**: antes do render, o motor estima o pico (número de buses × 2 canais × amostras × 4 bytes, mais os stems) e, acima de um limite configurável, sugere o preview parcial ou desligar a exportação de stems. Se a alocação falhar mesmo assim, o job termina com "Memória insuficiente para <etapa>.".
**Recovery**: preview parcial, menos buses exportados ou um cache de compassos menor.

### Error Scenario 10: falha ao gravar arquivos

**Condition**: disco cheio, permissão negada ou caminho de exportação inválido.
**Response**: "Não foi possível gravar '<arquivo>': <motivo>.". Gravações acontecem num temporário com rename, então nenhum arquivo fica pela metade.
**Recovery**: liberar espaço (Ajustes ▸ Armazenamento mostra o tamanho dos caches) ou escolher outro destino.

### Error Scenario 11: cancelamento

**Condition**: o usuário cancela um job ou fecha o projeto durante um job.
**Response**: o job vai para "cancelado". Os caches ficam como estavam ou com entradas completas.
**Recovery**: rodar de novo. O cache de compassos e os stems já gravados aceleram a nova execução.

### Error Scenario 12: erro interno do motor

**Condition**: exceção inesperada no C++ (`RM_ERRO_INTERNO`) ou violação de pré-condição na ABI (`RM_ERRO_ENTRADA`).
**Response**: "Erro interno do motor em <etapa>: <mensagem>." O log guarda o JSON de entrada (plano e opções, nunca áudio) para reproduzir o problema num teste.
**Recovery**: o job termina com erro sem derrubar o app, porque a fronteira captura todas as exceções. Uma falha de memória (EXC_BAD_ACCESS) derrubaria o app, e por isso o motor roda com `_LIBCPP_HARDENING_MODE` nos testes.

### Error Scenario 13: Keychain

**Condition**: o usuário nega o acesso ao item, ou o item não existe.
**Response**: "Não foi possível ler a chave do Gemini no Keychain (<código>)." Com o binário assinado ad hoc, o sistema pode pedir permissão de novo depois de cada rebuild (R8).
**Recovery**: autorizar ("Permitir sempre") ou definir a chave de novo em Ajustes.

### Error Scenario 14: dados importados do Python incompletos

**Condition**: uma sessão de `.stems/gui` sem música, um job sem `plano.json` ou um plano reprovado pela análise nativa.
**Response**: a importação continua e lista o que foi pulado, com o motivo.
**Recovery**: nenhuma ação necessária.

### Error Scenario 15: skill inválida ou ausente

**Condition**: um `SKILL.md` com frontmatter fora da especificação, hash diferente do manifesto, marca de evidência sem fonte, ou o LLM pede uma skill ou referência que não existe.
**Response**: na inicialização, a skill inválida fica fora do catálogo e aparece em Diagnóstico ("Skill <nome> fora do catálogo: <motivo>."). Durante a sessão, `carregar_skill` devolve ao LLM a lista do que existe, sem lançar erro.
**Recovery**: corrigir a skill no repositório. O planejador v2 continua com as outras.

### Error Scenario 16: ferramenta do v2 com argumentos inválidos ou sem orçamento

**Condition**: o LLM chama uma ferramenta com argumento fora do formato, pede prévia acima de 32 compassos, ou o orçamento daquela ferramenta acabou.
**Response**: a ferramenta devolve uma mensagem que diz o formato esperado ou o orçamento restante e não executa. A recusa conta como execução de ferramenta.
**Recovery**: o LLM corrige a chamada ou segue sem a ferramenta. O critério de parada encerra a sessão quando o orçamento de modelo acaba.

### Error Scenario 17: verificador sem convergência

**Condition**: depois de 2 rodadas de reparo, algum portão suave continua reprovado, ou nenhum reparo diminui a dívida.
**Response**: o render é entregue com o relatório e os achados no painel Diagnóstico. Com o planejador v2 e orçamento restante, o pipeline chama `revisar` com o relatório.
**Recovery**: o usuário decide: aceitar, editar o plano, ou rodar de novo com outra flag ou outro planejador.

### Error Scenario 18: portão duro reprovado

**Condition**: NaN ou infinito no master, comprimento errado, pico acima do teto, true peak acima do teto mais a margem, ou seção que pede voz e sai sem voz.
**Response**: o job termina com "O render reprovou num portão duro (<portão>, seção <n>)." e o log guarda o plano e as opções, como no Error Scenario 12.
**Recovery**: é defeito do motor ou de uma flag. Desligar a flag recém-ligada é o primeiro passo; sem flags, o caso vira teste de regressão.

### Error Scenario 19: áudio recusado pelo Gemini

**Condition**: com o áudio experimental ligado, a API devolve 400 citando o bloco de áudio, ou o modelo escolhido não aceita áudio na resposta de função.
**Response**: a sessão desliga `ouvir_previa`, devolve o resultado da ferramenta só em texto e registra o motivo no log do job.
**Recovery**: nenhuma ação necessária. O usuário pode trocar de modelo.

### Error Scenario 20: sessão A/B interrompida ou inválida

**Condition**: o app fecha no meio de uma sessão, um estímulo some do disco, ou um trecho fica curto demais para medir loudness.
**Response**: a sessão reabre no próximo ensaio sem resposta. Um estímulo ausente invalida só os ensaios que o usam, e o resumo diz quantos foram descartados. Trechos curtos são rejeitados no preparo: "O trecho <id> tem menos de 0,45 s; escolha outro."
**Recovery**: preparar de novo os estímulos que faltam, com a mesma semente, ou abrir uma sessão nova.

### Error Scenario 21: flag incompatível com o plano ou com os stems

**Condition**: uma flag precisa de algo que não existe (por exemplo, `F-GRADE-LOCAL` sem detalhes da análise, ou um campo v2 usado sem a flag correspondente).
**Response**: a flag é desligada para aquele render, com o aviso "Flag <id> ignorada: <motivo>.", e o `render.json` registra as flags efetivas.
**Recovery**: calcular os detalhes da análise ou ligar a flag certa. O A/B usa sempre as flags efetivas, nunca as pedidas.

## Testing Strategy

### Unit Testing Approach

- Framework: Swift Testing (`import Testing`), rodando com `swift test` em `macos/RemixStudio` (D5).
- `RemixCoreTests` cobre o código Swift puro: leitor e escritor JSON, `reprPython` e `formatarComoPython`, `classeDaNota`, `camelot`, `montarPedido`, `filtrarSecoes`, `validarPlano`, `schemaParaAnalise`, `resumoParaLLM`, regras, `julgarCritica`, chave de cache, persistência, catálogo do Gemini e o loop de ferramentas com um `TransporteGemini` simulado.
- `RemixMotorTests` cobre o C++ pela ABI: comparações com as referências via `rm_diagnostico`, ida e volta de WAV (motor grava, AVFoundation lê), cancelamento, ciclo de vida dos handles e determinismo.
- Cada um dos 67 testes pytest atuais ganha um equivalente ou uma justificativa por escrito para não ter, numa tabela de rastreio na Fase 7. Exemplos: `test_validacao_aponta_cada_erro` vira um teste de paridade; `test_antigravity_*` vira testes do loop com transporte simulado; `test_gui_*` vira testes do `Pipeline` e da persistência.
- Fases de qualidade, em `RemixCoreTests`:
  - Lint: cada regra tem casos que disparam e que não disparam, e os dois planos de 27/11 são casos dourados (Propriedade 30).
  - Skills: frontmatter, nomes, orçamento, manifesto, referências e política de evidência (Propriedade 31), mais um retrato do resumo do catálogo.
  - Ferramentas do v2: formato de cada saída, recusas e orçamento, com motor e transporte simulados (Propriedade 32).
  - Verificador: portões e reparos sobre métricas geradas (Propriedade 33).
  - A/B: sorteio, igualação, cegueira e estatística (Propriedade 34), incluindo a cauda binomial exata contra uma tabela calculada (8, 12 e 16 ensaios).
- Fases de qualidade, em `RemixMotorTests`: o render sem flags contra as impressões do render de antes da Q2 (Propriedade 27), isolamento de cada flag (Propriedade 28), métricas v2 com sinais sintéticos (Propriedade 35) e um teste por flag com o sinal que ela deve mudar (por exemplo, kick e 808 juntos para `F-GRAVE-DUCK`).

### Property-Based Testing Approach

Cada propriedade da seção "Correctness Properties" vira um teste.

**Property Test Library**: PropertyBased (`x-sheep/swift-property-based`, 2.1.0, MIT). É uma biblioteca Swift 6 que roda sobre o Swift Testing, com geradores compostos, encolhimento (shrinking) e sementes fixas reproduzíveis (`.fixedSeed("…")`). O C++ é exercitado pelo Swift através da ABI C, sem CMake e sem RapidCheck. Ficou de fora o SwiftCheck, cuja última versão é de 2019.

Geradores principais em `Tests/RemixCoreTests/Geradores/`:
- `GeradoresDeAnalise`: seções contíguas (1 a 12), rótulos, energias, vocais, inícios de compasso crescentes, notas de baixo e acordes coerentes.
- `GeradoresDePlano`: planos válidos (dentro de todas as faixas da validação), planos quase válidos (uma mutação) e `JSONValor` arbitrário.
- `GeradoresDeRespostaGemini`: sequências de turnos com chamadas de função, texto, passos de pensamento com assinatura e motivos de fim, nos formatos da Interactions API e do `generateContent`.
- `GeradoresDeSessaoV2`: sequências de chamadas às ferramentas do v2, com argumentos válidos e inválidos, para o orçamento e o critério de parada.
- `GeradoresDeMetricasV2`: métricas por seção e por compasso dentro e fora dos limiares, para o verificador.
- `GeradoresDeSinal`: senoides, ruído com semente, impulsos e silêncio, para as propriedades de DSP.

Os testes de propriedade do motor usam sinais curtos (até 2 s) para caber no tempo de uma execução de `swift test`. As versões longas ficam atrás de `REMIX_TESTES_LENTOS=1`.

### Integration Testing Approach

- **Pipeline sintético** (sempre ligado): gera a música de teste, analisa, planeja com as regras nos 6 estilos, renderiza, julga a crítica e exporta MIDI, comparando com as referências versionadas.
- **Referências locais** (ligado quando existe `.stems/referencias`): análise nativa e render das músicas reais contra as referências do Python, com as metas de concordância.
- **Separação** (`REMIX_TESTES_LENTOS=1` e pesos presentes): separa a música sintética e uma música real e compara com os stems do Python por SNR. A meta é calibrada na Fase 6, porque o demucs.cpp não é idêntico ao PyTorch.
- **Gemini real** (`REMIX_TESTE_GEMINI=1`, desligado por padrão, usa a chave do Keychain): uma sessão de `planejar` e uma de `revisar` por família de modelo (Gemini 4 e Gemini 3 Flash), conferindo só que o plano final é válido.
- **Audição** (`REMIX_AUDICAO=1`): grava em `~/Library/Caches/RemixStudio/audicao/` os renders nativo e Python lado a lado, para escuta livre. Não é o critério de aprovação: as Fases 3, 4 e 6 aprovam por ABX na tela A/B ("Aprovação por audição na porta fiel").
- **Medição** (`REMIX_MEDIR=1`): registra tempo e pico de memória (`phys_footprint` do `task_vm_info`) de separação, análise, render completo, preview e re-render com cache quente, e compara com a linha de base do Python. Nos primeiros ciclos não há asserção sobre os números.
- **Triagem reproduzida** (ligado quando existe `.stems/referencias/qualidade`): as métricas v2 nativas sobre os dois `remix.wav` de 27/11 e sobre os renders curtos reproduzem os números da triagem dentro das tolerâncias fixadas na fase Q1 (Propriedade 35). Diferenças de implementação (filtros e janelas) são medidas e registradas antes de fixar a tolerância.
- **Planejador v2 real** (`REMIX_TESTE_GEMINI=1`): uma sessão por família de modelo, conferindo que o plano final é válido, que o orçamento foi respeitado e que o registro da sessão está completo. Não há asserção sobre a qualidade do plano: isso é papel do A/B.
- **A/B de qualidade**: não é teste automatizado. Cada flag e cada versão do planejador v2 passa pelo protocolo do Componente 13, e o resumo da sessão fica guardado com o projeto.

## Performance Considerations

Não há números de desempenho do app neste design, porque nada foi medido ainda. Tudo o que depende de medição está em "Riscos e itens a medir".

Pontos quentes e estratégia:
- **Separação**: o demucs.cpp foi desenhado para pouca memória, ao custo de velocidade. O autor publicou, num Ryzen 5950X, cerca de 10 min para uma música de 4 min no programa de uma thread (com BLAS multithread) e cerca de 4 min no programa com 4 threads ([PERFORMANCE.md](https://github.com/sevagh/demucs.cpp/blob/main/.github/PERFORMANCE.md)). No Apple Silicon com Accelerate, o número é desconhecido. A estratégia é segmentar em paralelo e ajustar o número de segmentos e de threads do BLAS medindo, e cachear o resultado por chave da música. Separar é a etapa mais rara: uma vez por música.
- **Esticamento de compassos**: no Python é sequencial, um `pb.time_stretch` por compasso. No C++ é paralelo (Algoritmo 2) e o cache de compassos fica no `RMMotor` entre renders, com orçamento em MB e despejo LRU. Assim, re-renderizar depois de editar o plano só estica os compassos novos. O Python só reaproveitava esse cache dentro de um mesmo job (no `--revisar`).
- **Análise**: as portas do librosa rodam em C++ com vDSP. O HPSS (filtros de mediana de 31 pontos sobre o espectrograma) e o CQT dominam. O HPSS é reaproveitado quando base e harmonia são o mesmo arquivo, como no `_harmonico` do Python. A análise fica em cache em disco.
- **Build**: o C++ compila com `-O2` também no debug (o Eigen em `-O0` inviabiliza os testes). O probe compilou o `src/` do demucs.cpp em cerca de 4 s de parede em 8 processos, e o `RubberBandSingle.cpp` em cerca de 2,6 s. Os tempos do pacote inteiro serão medidos na Fase 2.
- **Sem `-ffast-math`**: preserva o determinismo, o comportamento de NaN e a fidelidade numérica. O custo de desempenho é aceito.

Memória (contas exatas, sem medição):
- Um stem estéreo de 4 min a 44,1 kHz em float32 ocupa 240 × 44.100 × 2 × 4 = 84,7 MB. Mix, quatro stems e a harmonia somam cerca de 508 MB.
- Um bus do remix ocupa `2 × 4 × (amostra(total) + CAUDA)` bytes. Com 160 compassos a 120 BPM (320 s mais 2,5 s de cauda), são 113,8 MB por bus. Quando o BPM pelo compasso fica na faixa de `_bpm_pelo_compasso` (75 a 185), o remix tem no mínimo 60 BPM, e 160 compassos a 60 BPM ocupam 226,7 MB por bus.
- O render do Python mantém até 12 buses de trabalho e 7 exportáveis ao mesmo tempo. O C++ libera cada bus de trabalho assim que ele é somado e só guarda os buses pedidos para exportação e os dois que a crítica usa (vocal e soma dos instrumentais). A estimativa prévia (Error Scenario 9) usa essas contas.
- O Swift nunca copia o áudio inteiro. A decodificação escreve direto no buffer do motor, a forma de onda lê por ponteiro e os WAV são gravados pelo C++.

Fases de qualidade:
- **Prévias do v2**: cada `previa_secoes` é um render parcial de até 32 compassos com métricas v2. Na triagem, o Python levou 3,7 s para 16 compassos e 4,2 s para 20 nesta máquina, com o cache de compassos frio; é só uma referência da linha de base, não uma meta do nativo. O cache de compassos do `RMMotor` é compartilhado entre as prévias e o render final, então uma prévia aquece o render seguinte. O tempo nativo é medido em M4.
- **Verificador**: até 3 renders inteiros por job (o original e 2 reparos). Os reparos mexem em poucas seções, e o cache de compassos evita esticar de novo o que não mudou.
- **Tokens do v2**: o catálogo e o `fluxo-do-produtor` vão em toda requisição; com `store=false`, o histórico inteiro também. Áudio custa 32 tokens por segundo, então o orçamento padrão de 3 trechos de 15 s soma 1.440 tokens de áudio por sessão (cálculo). O consumo real por sessão é medido em M5 e define o orçamento definitivo.
- **A/B**: o preparo renderiza só as versões que faltam e grava os trechos igualados; a tela toca arquivos prontos, sem processamento em tempo real.

## Security Considerations

- **Chave do Gemini**: fica no Keychain de login (`kSecClassGenericPassword`). Ela vai só no cabeçalho `x-goog-api-key`, por HTTPS, numa `URLSession` efêmera (sem cache em disco), e nunca entra em log, mensagem de erro, projeto ou arquivo de diagnóstico. O filtro de mensagens remove a chave de qualquer texto antes de exibir ou gravar. A importação do `.env` lê só `GEMINI_API_KEY` e `GOOGLE_API_KEY`, nunca mostra o valor e só acontece por ação explícita do usuário. Depois da importação, o app sugere apagar o `.env` manualmente, porque ele guarda uma chave real em texto puro.
- **Rede**: só dois destinos, `generativelanguage.googleapis.com` (planejamento) e `huggingface.co` (download único dos pesos). A análise e o render funcionam offline.
- **Dados enviados ao Gemini nas fases de qualidade**: o planejador v2 manda mais que o clássico (detalhes da análise, métricas de prévia e, no modo experimental, trechos de áudio da música). Com `store=false` (padrão, D12), o servidor não guarda as interações para estado. Com `store=true`, elas ficam guardadas por 55 dias no plano pago e 1 dia no gratuito; Ajustes explica isso antes de ligar e oferece apagar as interações guardadas pelo `id`. O áudio experimental pede confirmação na primeira vez e avisa que trechos de músicas reais vão para o Google.
- **Saídas de ferramentas**: os resultados enviados ao LLM usam identificadores de seção e de prévia, nunca caminhos de arquivo, nome de usuário ou nome de pasta.
- **Skills e lint**: são texto e código locais. Nenhuma ferramenta do v2 executa código, comando ou caminho vindo do LLM; todo argumento é validado contra um enum ou um formato fechado antes de executar.
- **Sessões A/B**: ficam em `Application Support`, fora do git, porque contêm trechos de músicas reais.
- **Pesos**: o arquivo é binário, de terceiros, e é lido por um parser C++. Por isso só é aberto depois de conferir tamanho e SHA-256 fixados no código.
- **Entrada não confiável**: o JSON do LLM e os planos importados passam por `validarPlano` antes de chegar ao motor. A ABI confere de novo as invariantes mínimas (`RM_ERRO_ENTRADA`). Os limites da validação (160 compassos, BPM entre 0,8× e 1,25×) limitam também o tamanho dos buffers.
- **Arquivos**: os nomes de pastas de projeto e de job são UUIDs. Caminhos de exportação vêm de `NSSavePanel` e `NSOpenPanel`. Caminhos relativos dentro de `projeto.json` com `..` são rejeitados.
- **Sem sandbox**: o app não usa App Sandbox nem hardened runtime, porque é pessoal e precisa ler pastas arbitrárias e `~/Library`. Isso deve ser revisto se algum dia houver distribuição.
- **Licença**: o app inclui o Rubber Band (GPL) e código portado do pedalboard (GPL-3.0) e do JUCE (AGPLv3). O resultado é GPL e não pode ser distribuído sob outros termos, o que não é problema para uso pessoal. O README registra isso.

## Plano de migração

```mermaid
flowchart LR
    F1["Fase 1: commit inicial e referências"] --> F2["Fase 2: pacote, C++ e base de DSP"]
    F2 --> F3["Fase 3: render nativo com a análise do Python"]
    F3 --> F4["Fase 4: análise nativa"]
    F2 --> F5["Fase 5: app SwiftUI e planejamento em Swift"]
    F4 --> F6["Fase 6: separação com demucs.cpp"]
    F5 --> F6
    F6 --> F7["Fase 7: remoção do Python e README"]
    F3 --> Q1["Q1: métricas v2 e linha de base A/B"]
    F5 --> Q1
    Q1 --> Q2["Q2: motor v2 de grave, mix e master"]
    Q1 --> Q3["Q3: motor v2 de voz e análise"]
    F4 --> Q3
    Q1 --> Q4["Q4: LLM v2 com skills e ferramentas"]
    Q2 --> Q5["Q5: consolidação do v2"]
    Q3 --> Q5
    Q4 --> Q5
```

A Fase 5 só depende da Fase 2 e pode andar em paralelo com as Fases 3 e 4, porque planejamento, validação e UI são Swift puro. Até a Fase 6, o app aceita stems prontos, como o `--stems` de hoje, e usa as análises e os stems importados do Python.

As fases de qualidade (Q1 a Q5) começam assim que a etapa que cada uma corrige está em paridade, como o usuário escolheu: a melhora aparece no meio da reescrita, nunca antes da paridade daquela etapa. A Fase 7 não espera as fases Q (D29). A tela A/B é a primeira entrega da Fase 5, porque as aprovações por ABX das Fases 3, 4 e 6 dependem dela.

| Fase | Entregas | Critério de saída |
|---|---|---|
| **1. Commit inicial e referências** | Commit do Python como está (o repositório não tem commits) e tag `python-referencia`; `scripts/capturar_referencias.py`; fixtures versionadas e referências locais; pesos ggml gerados localmente com o conversor do demucs.cpp e comparados com o SHA-256 do Hugging Face; linha de base de desempenho do Python | Os 67 testes pytest passam. A captura roda duas vezes com resultado igual (ou com as diferenças registradas). O manifesto lista versões e hashes. O orçamento de tamanho das fixtures é respeitado. O usuário confirmou o commit, que não inclui `.env`, `.claude/settings.local.json` nem `.stems/` |
| **2. Pacote, C++ e base de DSP** | `macos/RemixStudio` com todos os alvos; Rubber Band 3.3.0 e libsoxr vendorizados; ABI C mínima; `Audio`, PCG64, soma pareada, arredondamento; FFT vDSP, STFT, `butter`, `sosfilt`, `sosfiltfilt`, `lfilter`; LUFS; gravador WAV; leitor `.npy`; leitor e escritor JSON compatíveis com o Python; PropertyBased | `swift build` e `swift test` passam num clone limpo, sem rede além da resolução do PropertyBased. As fixtures de PCG64, filtros, LUFS e síntese passam nas tolerâncias. O spike responde R3 (soxr), R10 (scanner do SwiftPM) e o efeito de `-O2` no debug. Leitura de MP3 pelo AVFoundation comparada com a referência do libsndfile (R2) |
| **3. Render nativo com a análise do Python** | Efeitos (JUCE e pedalboard), BrickwallLimiter, wrapper do Rubber Band, síntese completa, render, chops (com onset, pYIN e reamostragem já portados), métricas, MIDI, `rm_renderizar`, `rm_exportar_midi`; testes de audição | Na música sintética e em todos os planos de teste: MIDI com bytes iguais, marcos e comprimentos iguais, LUFS por seção e por bus dentro de 0,2 LU, problemas da crítica iguais. Propriedades 13, 14, 17 e 18 passam. No ABX, o usuário não distingue o render do Python do render nativo sem flags em duas músicas reais renderizadas com as análises do Python, incluindo os dois planos de 27/11. Isso aprova "soa igual ao Python", não "soa bem" |
| **4. Análise nativa** | Portas do librosa restantes (beat e tempo, CQT e croma, tuning, MFCC, HPSS, autocorrelação), `rm_analisar`, `rm_harmonia_do_instrumental`, cache de análise | Na música sintética, as saídas discretas são iguais às da referência (Propriedade 19). Nas músicas reais, as metas de concordância são atingidas ou os empates estão registrados. Nenhum limiar mudou sem uma entrada em `docs/decisoes-limiares.md`. O render com a análise nativa passa nos critérios da Fase 3, inclusive o ABX |
| **5. App SwiftUI e planejamento em Swift** | Primeiro a tela A/B com ABX (Componente 13); depois modelos, `validarPlano`, `schemaParaAnalise`, `resumoParaLLM`, regras, `julgarCritica`, cliente Gemini pela Interactions API (D12), Keychain, `Pipeline`, `FilaDeJobs`, projetos, player, todas as telas, música de teste, importação dos dados do Python (com os `remix.wav` dos jobs como linha de base) | Toda linha do inventário de capacidades está implementada. Paridade exata em validação, regras, schema, resumo, prompts e crítica (Propriedades 3, 4, 5, 11 e 24). Uma sessão real com o Gemini gera um plano válido em `gemini-4-hydrogen` e em `gemini-3.8-flash`, e o loop de revisão funciona. O `gemini-3.7-flash` responde pela Interactions API ou tem decisão registrada (D12). A estatística do ABX passa nos testes (Propriedade 34) |
| **6. Separação com demucs.cpp** | `CDemucs` com os patches, `rm_separar`, `GerenciadorDePesos`, paralelismo por segmentos, cancelamento | A música sintética e duas músicas reais são separadas, com SNR contra os stems do Python acima da meta calibrada. O pipeline completo funciona offline depois do download dos pesos. Tempo e memória medidos e registrados. No ABX, o usuário não distingue o remix com stems do Python do remix com stems nativos, no mesmo plano |
| **7. Remoção do Python** | Remoção de `remixer/`, `scripts/`, `tests/`, `pyproject.toml`, `requirements.txt`, `uv.lock`, `remix_llm.egg-info/`, `.venv/`, `.pytest_cache/`, `.ruff_cache/` e de todos os `__pycache__/`; limpeza da seção Python do `.gitignore`; README reescrito em pt-BR | Ver o critério abaixo. Cada remoção é confirmada pelo usuário na hora de executar |

Fases de qualidade. "Melhora em A/B" quer dizer a regra de decisão do Componente 13: no sintoma-alvo, a candidata vence com p ≤ 0,05 (binomial exata unilateral) nas N músicas e R repetições (padrão 4 e 3), nenhum outro sintoma piora com p ≤ 0,05 e o ouvinte confirma ao ver o resumo.

| Fase | Depende de | Entregas | Critério de saída |
|---|---|---|---|
| **Q1. Métricas v2 e linha de base** | F3 e a tela A/B da F5 | Métricas v2 no motor (Modelo 8), `rm_medir_audio`, `rm_detalhar_analise`, painel Diagnóstico, `limiares.json` inicial, sessões A/B da linha de base: os dois remixes de 27/11 contra o render nativo sem flags dos mesmos planos (ABX) e o primeiro A/B de preferência em que o ouvinte dá notas por sintoma aos renders atuais | As métricas nativas reproduzem os números da triagem dentro das tolerâncias registradas (Propriedade 35). O ABX da linha de base passa. Os limiares iniciais dos portões suaves estão registrados com a distribuição medida. O usuário revisou o ranking de sintomas da linha de base |
| **Q2. Motor v2: grave, mix e master** | Q1 | Flags `F-GRAVE-DUCK`, `F-GRAVE-SAT-MULTIBANDA`, `F-MASTER-DINAMICO`, `F-VOZ-POR-SECAO`, `F-FX-SEM-SUB` e `F-BREQUE-COM-CAUDA`; campos v2 `grave` e `breque`, se as flags precisarem; verificador e reparos determinísticos | Cada flag passa sozinha nas Propriedades 27 e 28 e melhora em A/B o seu sintoma-alvo (3, 5 ou 6), sem piora nos outros. Flag que não melhora fica `experimental` ou sai, com o resumo guardado |
| **Q3. Motor v2: voz e análise** | Q1 e F4 | Flags `F-ESTICAR-CONTINUO`, `F-ESTICAR-OPCOES`, `F-CHOPS-LIMITE`, `F-SWING-VOCAL`, `F-GRADE-LOCAL`, `F-BAIXO-ROBUSTO`, `F-TOM-CONFIANCA` e, se alguma música precisar, `F-AFINACAO-REFERENCIA` | Mesmo critério da Q2 para os sintomas 1, 2 e 4. `F-GRADE-LOCAL` é aprovada sozinha antes de entrar em combinações |
| **Q4. LLM v2** | Q1 e F5; as ferramentas que leem detalhes v2 entram quando a Q3 os entrega | Conferência das fontes (`FONTES.md`) antes de qualquer skill sair do rascunho; as 12 skills; `PROMPT_SISTEMA_V2`; ferramentas do Componente 11; lint; `PlanejadorGeminiV2`; áudio experimental (opcional) | Toda regra das skills passa na política de evidência (Propriedade 31). Propriedades 30, 32 e 36 passam. No A/B entre o planejador clássico e o v2, com as mesmas flags do motor, o v2 melhora o sintoma 5 sem piora nos outros. O resumo mostra a concordância dos vereditos de áudio do LLM com o ouvinte, se o modo experimental foi usado |
| **Q5. Consolidação** | Q2, Q3 e Q4 | A/B do render com todas as flags aprovadas juntas, e do conjunto flags aprovadas + planejador v2, contra o render sem flags com o planejador clássico; revisão dos limiares; decisão do modo Automático | O conjunto melhora em A/B cada sintoma que as flags aprovadas tratam, sem piora nos outros. Só então as flags aprovadas ficam ligadas por padrão e o modo Automático passa a usar o planejador v2. Desligar as flags e o planejador clássico continuam possíveis para A/B |

### Critério para apagar o Python

Todos os itens precisam ser verdadeiros:

1. As Fases 1 a 6 cumpriram seus critérios de saída.
2. Todas as linhas do inventário de capacidades funcionam no app, conferidas pelo usuário.
3. A tabela de rastreio dos 67 testes pytest está completa.
4. Existem fora da `.venv`, e com cópia de segurança (por exemplo, Time Machine), as referências locais em `.stems/referencias/` e os pesos ggml (baixados e gerados localmente).
5. A tag `python-referencia` existe e aponta para o commit com o Python e as fixtures.
6. O ABX passou em pelo menos duas músicas reais, com análise e separação nativas: o usuário não distinguiu o remix nativo sem flags do remix do Python no mesmo plano. Isso aprova "soa igual ao Python", não "soa bem"; a qualidade é das fases Q.
7. A linha de base de qualidade (os dois jobs de 27/11 e as saídas dos scripts da triagem) está em `.stems/referencias/qualidade/`, com cópia de segurança.
8. O usuário confirmou a remoção.

`.stems/` (dados do usuário), `exemplos/` e `.env` não fazem parte da remoção. O app sugere apagar o `.env` depois de importar a chave, mas quem decide é o usuário.

## Riscos e itens a medir

| ID | Risco ou item | Impacto | Mitigação ou como medir | Quando |
|---|---|---|---|---|
| R1 | Análise nativa diverge do librosa perto dos limiares calibrados | Seções, acordes ou compassos diferentes e outro plano do LLM | Porta fiel, cascata por etapa, política de empates e mudança de limiar só com registro | Fases 3 e 4 |
| R2 | AVFoundation decodifica MP3 com outro deslocamento, outro tamanho ou outro tratamento de quadros corrompidos que o libsndfile e o mpg123 | Grade de compassos deslocada em relação às referências | Comparar número de amostras e correlação cruzada com a referência local; compensar o deslocamento nos testes. No pipeline nativo, mix e separação usam o mesmo decodificador | Fase 2 |
| R3 | libsoxr sem CMake (config à mão, variantes SIMD `cr32s` e `cr64s`, pffft) | Reamostragem diferente da do librosa | Spike na Fase 2. Se falhar, sinc próprio, medindo o impacto nos intermediários | Fase 2 |
| R4 | Detalhes do JUCE: tabela do tanh no LadderFilter, `SmoothedValue`, FIR do `Oversampling`, `snapToZero` | Diferença audível nos efeitos | Vetores de teste por efeito; SNR mínimo; código do JUCE `ddaa091` como referência | Fase 3 |
| R5 | Desempenho do demucs.cpp no Apple Silicon e disputa entre o pool e as threads do Accelerate | Separação lenta | Medir com 1, 2, 4 e 8 segmentos; ajustar as threads do BLAS; separar só uma vez por música | Fase 6 |
| R6 | Os pesos ficam num dataset de terceiro no Hugging Face | Download indisponível no futuro | Gerar os pesos localmente na Fase 1 e manter cópia de segurança | Fase 1 |
| R7 | IDs de modelo e níveis de raciocínio mudam com o tempo. A lista de níveis do `gemini-3.5-flash-lite` não foi confirmada, e o `gemini-3.7-flash` não aparece na tabela da Interactions API (mas responde por ela: confirmado em 29/11 pela 23.3) | Erro 400 ou modelo removido | Transporte atrás de protocolo, catálogo atualizável com o transporte de cada modelo, campo "Outro ID" e mensagem da API exibida (ver também R21) | Fase 5 |
| R8 | Keychain com binário assinado ad hoc pede permissão de novo depois de cada rebuild | Atrito no desenvolvimento | "Permitir sempre" ou assinar com um certificado estável (`.app` opcional, D20) | Fase 5 |
| R9 | Memória no pior caso (160 compassos lentos e todos os buses exportados) | Falta de memória | Estimativa prévia, liberação antecipada dos buses e preview parcial | Fase 3 |
| R10 | O scanner de dependências do SwiftPM pode tentar construir os módulos Clang dos alvos C++ vendorizados ao compilar o Swift | Erro de build parecido com o da sondagem | Verificar no spike. Se acontecer, trocar `publicHeadersPath` por um module map próprio ou cabeçalhos não públicos | Fase 2 |
| R11 | Determinismo: vDSP e BLAS multithread, contração FMA, ordem de soma | Renders diferentes entre execuções | Propriedade 13, buffers alinhados, `-ffp-contract=off` no motor e somas em ordem fixa. No PCG64, a contração FMA precisa casar com a do binário do NumPy, e o teste dourado decide | Fases 2 e 3 |
| R12 | Suporte a OGG e Opus no AVFoundation | Formatos que a GUI aceitava deixam de abrir | Testar no macOS 27. Se faltar e for necessário, vendorizar um decodificador | Fase 5 |
| R13 | GPL do Rubber Band e do código portado | O app não pode ser distribuído sob outros termos | Uso pessoal, registrado no README | Fase 7 |
| R14 | O próprio Python pode não ser determinístico em algum ponto | Referências instáveis | A captura roda duas vezes e registra as diferenças | Fase 1 |
| R15 | O demucs.cpp não é idêntico ao PyTorch, e o Python gravava os stems em PCM_16 com rescale | Stems novos um pouco diferentes dos antigos | Os stems importados do Python continuam válidos no cache. Comparar por SNR | Fase 6 |
| M1 | Tempo e memória de separação, análise, render completo, preview e re-render com cache quente, contra a linha de base do Python | | `REMIX_MEDIR=1` | Fases 3, 4 e 6 |
| M2 | Latência do Gemini por modelo e nível (informativo) | | Log do uso de tokens e do tempo de cada chamada | Fase 5 |
| M3 | Tamanho final das fixtures e tempo do `swift test` | | Teste de orçamento e tempo do `swift test` | Fases 2 e 3 |
| R16 | Conteúdo das skills errado ou sem fonte conferida | O LLM aprende regra falsa e repete o erro com confiança | Política de evidência (D28), conferência como tarefa da Q4, Propriedade 31 e revisão por A/B | Q4 |
| R17 | O lint engessa o arranjo e tira a criatividade | Planos parecidos entre si | O lint não bloqueia; severidades revistas por A/B; achados com explicação para o LLM decidir | Q4 |
| R18 | O LLM ignora skills e ferramentas ou gasta o orçamento à toa | Custo maior sem melhora | Registro da sessão, orçamento, critério de parada e A/B clássico contra v2 | Q4 |
| R19 | Ouvinte único: viés, cansaço, aprendizado da ordem e efeito de loudness | Decisão errada sobre uma flag | Cegueira, igualação de loudness, sorteio, repetições, controles, sessões curtas e registro da consistência | Q1 a Q5 |
| R20 | Flags aprovadas sozinhas interagem mal juntas | Piora no conjunto | Propriedade 28 e A/B do conjunto na Q5 antes de virar padrão | Q5 |
| R21 | A Interactions API muda, ou um modelo do catálogo não responde por ela | Erro 400 ou modelo indisponível | Protocolo `TransporteGemini`, `TransporteGenerateContent` como alternativa por modelo e confirmação real na Fase 5 (o `gemini-3.7-flash` foi confirmado em 29/11 pela 23.3, com o `gemini-4-hydrogen` e o `gemini-3.8-flash`) | Fase 5 |
| R22 | Privacidade e custo do áudio experimental e do `store=true` | Trechos de músicas e planos guardados no servidor; tokens a mais | Ambos desligados por padrão, com aviso; orçamento de áudio; apagar interações por `id` | Q4 |
| R23 | Atribuição errada de um sintoma a uma etapa | Esforço numa correção que não ajuda | A/B de uma flag por vez sobre o mesmo plano e os mesmos stems; planejador e motor variam em sessões separadas | Q1 a Q4 |
| R24 | As métricas v2 viram meta de otimização no lugar do ouvido | Números melhores com som pior | Métricas só como diagnóstico e portão (D28); limiares calibráveis; a decisão final é do A/B | Q1 a Q5 |
| M4 | Tempo de uma prévia de até 32 compassos e do verificador com cache quente, no nativo | | `REMIX_MEDIR=1` | Q1 e Q4 |
| M5 | Tokens por sessão do planejador v2, com e sem `store`, com e sem áudio | | Uso de tokens de cada turno no registro da sessão | Q4 |
| M6 | Concordância dos vereditos de áudio do LLM com o ouvinte | | Resumo das sessões A/B com o modo experimental ligado | Q4 |

## Dependencies

| Dependência | Versão ou commit | Licença | Uso | Como entra |
|---|---|---|---|---|
| Rubber Band Library | v3.3.0 (`2be46b0`), a mesma do pedalboard 0.9.26 | GPL-2.0-or-later | Time-stretch e pitch shift (render e chops) | Vendorizado, build de arquivo único (`CRubberBand`) |
| libsoxr | `0.1.3-14-ga66f3ee` (repositório `dofuuz/soxr`, a mesma do python-soxr 1.1.0) | LGPL-2.1 | Reamostragem HQ como o `soxr_hq` do librosa | Vendorizado (`CSoxr`) |
| demucs.cpp | `4edae49` (nov/2026) com patches locais | MIT | Separação htdemucs | Vendorizado (`CDemucs`) |
| Eigen | `dd8c71e` (3.4.90), o submódulo do demucs.cpp | MPL-2.0 | Álgebra do demucs.cpp | Só cabeçalhos, dentro do `CDemucs` |
| Pesos ggml do htdemucs | `ggml-model-htdemucs-4s-f16.bin`, 83.994.361 bytes, SHA-256 `72b17c42…6df0064` | Os do Demucs (MIT) | Inferência | Download único para `Application Support`, fora do git |
| nlohmann/json | 3.12.0 | MIT | JSON na ponte do C++ | Cabeçalho único em `RemixMotor/terceiros` |
| PropertyBased (`x-sheep/swift-property-based`) | 2.1.0 | MIT | Testes baseados em propriedades | Dependência SwiftPM só dos testes, fixada no `Package.resolved` |
| Frameworks da Apple | SDK do macOS 27.2 | | Accelerate (vDSP e BLAS), AVFoundation, SwiftUI, AppKit, Observation, Security (Keychain), Foundation (`URLSession`), CryptoKit (SHA-256), UniformTypeIdentifiers | Sistema |
| JUCE | `ddaa091` (submódulo do pedalboard 0.9.26) | AGPLv3 | Referência para portar Compressor, Reverb, LadderFilter, IIR, DelayLine, Oversampling, Gain e WaveShaper | Não é vendorizado: só o código portado |
| pedalboard | 0.9.26 | GPL-3.0 | Referência para o wrapper do time-stretch, a cadeia offline e o BrickwallLimiter | Não é vendorizado: só o código portado |
| librosa, scipy, NumPy | 0.11.0, 1.17.1, 2.4.6 | ISC, BSD-3, BSD-3 | Referência das portas (as tabelas do zigurate vêm do NumPy) | Não é vendorizado: só o código portado, com atribuição |
| pyloudnorm | 0.2.0 | MIT | Referência da porta do LUFS | Idem |
| Python e a `.venv` atual | Até a Fase 7 | | Captura de referências, geração local dos pesos e os scripts da triagem de 28/11 | Removidos na Fase 7 |
| API Gemini: Interactions API | `v1beta/interactions`, consultada em 28/11/2026 | Termos da API | Transporte dos dois planejadores (D12) | REST direta com `URLSession` |
| Especificação Agent Skills | Versão publicada em agentskills.io, consultada em 28/11/2026 | | Formato das skills (D24) | Só o formato; a validação é nossa, nos testes |
| Material de pesquisa | `docs/2026-11-23-transicoes-criativas-ciencia-manuais.md` | | Ciência das fases de qualidade, com as conferências pendentes (D28) | Referência no repositório |

Avaliados e não adotados agora: Rubber Band 4.0.0 e Signalsmith Stretch (mudariam o som; ficam para avaliação por audição), libebur128 (D9), ONNX Runtime ou Core ML para o UVR (D13), MusicUnderstanding, Essentia e allin1 (D14), SwiftCheck (sem versão desde 2019), RapidCheck e gtest (exigiriam um runner C++ e, na prática, CMake), o `localharness` do SDK Antigravity (D12) e o validador `skills-ref` da especificação Agent Skills, que é em Python (os testes do Swift conferem as mesmas regras).

## Fontes consultadas

- Gemini API, página de raciocínio: o `thinkingLevel` e a tabela de níveis por modelo (aistudio.google.com/docs/thinking?generate-content=true). [Thinking](https://aistudio.google.com/docs/thinking?generate-content=true)
- Gemini API, function calling: modos `AUTO`, `ANY`, `VALIDATED` e `NONE`, `id` nas chamadas e respostas (aistudio.google.com/docs/function-calling?generate-content=true). [Function calling](https://aistudio.google.com/docs/function-calling?generate-content=true)
- Gemini API, assinaturas de pensamento: obrigatórias no function calling dos modelos Gemini 3 e 4 quando o histórico é montado à mão. [Thought signatures](https://aistudio.google.com/docs/thought-signatures?generate-content=true)
- Gemini API, catálogo de modelos com os códigos `gemini-4-carbon`, `gemini-4-neon`, `gemini-4-hydrogen` e `gemini-4-argon`. [Models](https://ai.google.dev/models?hl=it)
- Gemini 3.7 Flash: níveis LOW, MEDIUM (padrão) e HIGH. [Gemini Enterprise Agent Platform: 3.7 Flash](https://docs.cloud.google.com/gemini-enterprise-agent-platform/models/gemini/3-7-flash?hl=de)
- Migração para a Interactions API: recomendada para projetos novos, com o `generateContent` ainda suportado. [Migrating to the Interactions API](https://aistudio.google.com/docs/migrate-to-interactions)
- Limitações do campo `parameters` (subconjunto do OpenAPI que rejeita `additionalProperties`, `$ref` e enums numéricos), relatadas por projetos que integram o Gemini. [picoclaw #408](https://github.com/afjcjsbx/picoclaw/pull/408/changes) e [discussão no Discourse](https://meta.discourse.org/t/discourse-workflows/407100/12?tl=en)
- demucs.cpp: README, `CMakeLists.txt`, `src/` e PERFORMANCE.md. [sevagh/demucs.cpp](https://github.com/sevagh/demucs.cpp)
- Tamanhos e SHA-256 dos pesos: API do Hugging Face. [Retrobear/demucs.cpp](https://huggingface.co/api/datasets/Retrobear/demucs.cpp/tree/main)
- pedalboard 0.9.26: `pedalboard/TimeStretch.h`, `plugins/BrickwallLimiter.h`, `process.h` e `setup.py`. [spotify/pedalboard v0.9.26](https://github.com/spotify/pedalboard/tree/v0.9.26)
- Rubber Band: tags v3.3.0 e v4.0.0 e `single/RubberBandSingle.cpp`. [breakfastquay/rubberband](https://github.com/breakfastquay/rubberband)
- python-soxr 1.1.0 e o submódulo libsoxr. [dofuuz/python-soxr](https://github.com/dofuuz/python-soxr)
- PropertyBased: README e `Package.swift`. [x-sheep/swift-property-based](https://github.com/x-sheep/swift-property-based)
- Interop C++ do Swift: guia oficial. [Mixing Swift and C++](https://www.swift.org/documentation/cxx-interop/)
- Interactions API: visão geral, disponibilidade para todos desde junho de 2026, `generateContent` como legado, `store`, `previous_interaction_id`, retenção de 55 dias no plano pago e 1 dia no gratuito, cache implícito e tabela de modelos. [Interactions API](https://aistudio.google.com/docs/interactions)
- Migração do `generateContent` para a Interactions API: estado no servidor, passos tipados e uso de ferramentas em vários passos. [Migrating to the Interactions API](https://aistudio.google.com/docs/migrate-to-interactions)
- Function calling: `function_result` com `call_id`, ferramentas reenviadas a cada requisição, modo sem estado com os passos do modelo devolvidos sem alteração e respostas de função multimodais com áudio a partir do Gemini 3. [Function calling](https://aistudio.google.com/docs/function-calling) e [versão generateContent](https://aistudio.google.com/docs/function-calling?generate-content=true)
- Entendimento de áudio: formatos aceitos, 32 tokens por segundo, redução para um canal e reamostragem. [Audio understanding](https://aistudio.google.com/docs/audio)
- Especificação Agent Skills: estrutura de diretório, frontmatter, revelação progressiva e limites recomendados. [Specification](https://agentskills.io/specification)
- Solberg & Dibben (2019), resumo oficial na *Music Perception*, usado só para conferir o resultado qualitativo citado em D28. [Peak Experiences with Electronic Dance Music](https://online.ucpress.edu/mp/article/36/4/371/62966/Peak-Experiences-with-Electronic-Dance)
- SDK Antigravity 0.1.24 instalado na `.venv` (lido localmente): `connections/local/local_connection.py`, `types.py` (`InlineSkill`, configurações de skills por subagente) e o binário `bin/localharness`.
- Triagem de 28/11/2026: scripts e saídas em `/tmp/kiro-triagem/` (fora do repositório; entram na captura da Fase 1).

O conteúdo das fontes foi reformulado para cumprir as restrições de licenciamento.
