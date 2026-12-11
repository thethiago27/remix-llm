# Implementation Plan: app-nativo-macos

> **Ordem de execução** (decisão do usuário em 2026-11-29, às 16:50): depois das 25.1 a 25.8 vêm a Q1 e a Q2, sem esperar a 25.9 nem o checkpoint 26; a Fase 7 vem depois da Q2, da 25.9 e do 26; a Q3 a Q5 vêm depois da Fase 7. As seções abaixo ficam na ordem original, porque relatórios citam as linhas; o grafo no fim segue a ordem nova. O design permite, porque "A Fase 7 não espera as fases Q" (D29). Os requisitos não mudam.

## Overview

O plano segue o "Plano de migração" do design. O motor é C++20 atrás da ABI C `remix_motor.h`; o app, o planejamento e os testes são Swift 6 com Swift Testing e PropertyBased. O C++ é testado pelo Swift, através da ABI. Os comandos rodam em `macos/RemixStudio`: `swift build`, `swift test` e `swift run RemixStudio`. Caminhos que começam por `Sources/`, `Tests/` ou `Vendor/` são relativos a essa pasta.

Ordem das fases:

1. Fase 1 e Fase 2.
2. Fase 5, parte 1: o que depende só da Fase 2 (tela A/B, modelos, validação, schema, regras, crítica, cliente Gemini e persistência). Ela vem antes da Fase 3 porque o ABX da Fase 3 usa a tela A/B e o critério da Fase 3 compara os problemas da crítica.
3. Fase 3 e Fase 4.
4. Fase 5, parte 2: pipeline, telas, importação e sessões reais com o Gemini, que precisam do motor. Ela fecha a Fase 5.
5. Fase 6 (25.1 a 25.8), depois a Q1 e a Q2, e então a 25.9, o 26 e a Fase 7 (D29), pela "Ordem de execução" do topo.
6. Q3 a Q5, na ordem das dependências do design.

Cada tarefa de porta inclui o teste de fidelidade contra as fixtures da Fase 1. A tolerância definitiva de cada primitiva é o maior entre 4 vezes o erro observado e o piso da tabela "Tolerâncias", fixada no manifesto (critério 47.2). Cada Correctness Property tem uma tarefa própria, ao lado do que ela verifica.

Tarefas marcadas **Parada para o usuário** só avançam com uma ação ou uma resposta do usuário. O agente não simula o resultado delas.

As marcas `_Requirements:_`, `**Property N**` e `**Validates: Requirements**` ficam em inglês porque o formato de spec exige, como nos outros documentos desta spec.

## Tasks

### Fase 1: commit inicial e referências

- [x] 1. Fase 1 · Guardar a triagem e fazer o primeiro commit
  - [x] 1.1 Preservar os scripts e as saídas da triagem de 28/11 (`.stems/referencias/qualidade/triagem-2026-11-28/`)
    - Copiar de `/tmp/kiro-triagem/` os scripts e as saídas de m1 a m7 (`.py`, `.json` e `.txt`), `analise_hot.json`, `notas.md` e os WAV dos renders curtos, sem `numba-cache/`, com um `manifesto.json` de SHA-256 por arquivo
    - Se a pasta já não existir, refazer a triagem pelo método da seção "Qualidade: triagem dos remixes atuais": scripts com a `.venv` atual, só leitura sobre o repositório e `.stems/`, renders curtos de 16 e 20 compassos em `/tmp`, sem Gemini, sem separação e sem ler o `.env`
    - Registrar no manifesto o caminho seguido e conferir os números contra a tabela "O que foi medido", anotando qualquer diferença
    - _Requirements: 35.7, 46.1, 50.2_
  - [x] 1.2 **Parada para o usuário:** primeiro commit do Python como está
    - O agente confere com `git check-ignore` que `.env`, `.claude/settings.local.json` e `.stems/` ficam de fora, mostra a lista do que entra (inclusive `.kiro/` e `docs/`) e para
    - O usuário faz o commit ou autoriza o agente a fazê-lo; sem essa resposta, nada é commitado
    - A tag `python-referencia` fica para a tarefa 2.12, quando as referências existirem
    - _Requirements: 50.1_

- [x] 2. Fase 1 · Capturar as referências do Python (`scripts/capturar_referencias.py`)
  - [x] 2.1 Esqueleto da captura e manifesto do ambiente
    - Ponto de entrada `scripts/capturar_referencias.py` que roda os grupos de `scripts/captura/`, um módulo por grupo, para que as tarefas 2.2 a 2.9 não editem o mesmo arquivo
    - Roda com a `.venv` atual, não lê o `.env`, não chama `tem_chave_gemini()` e falha se algo tentar abrir conexão de rede
    - Escritores de `.npy`, `.json`, `.jsonl` e `.mid`; destino versionado `macos/RemixStudio/Tests/Referencias/` e destino local `.stems/referencias/<musica>/`
    - `manifesto.json` com as versões do grupo "Ambiente", o commit da tarefa 1.2 e, por arquivo, SHA-256, origem e a tolerância inicial da tabela "Tolerâncias"; interceptação das funções do librosa e do `scipy.signal.butter` no namespace onde são chamadas
    - _Requirements: 46.1, 46.2, 46.4_
  - [x] 2.2 Música sintética e decodificação dos MP3
    - Música de `web._gerar_musica_demo` (D19): hash do mix e dos 4 stems em PCM_16, RMS por compasso e três trechos de 0,5 s por stem (versionado)
    - Para cada MP3 real das sessões: número de amostras e os 2 s iniciais decodificados pelo libsndfile (local)
    - _Requirements: 16.2, 46.2_
  - [x] 2.3 Análise etapa por etapa
    - Refazer a sequência de `analisar()` chamando as funções privadas na mesma ordem e gravar cada intermediário do grupo "Análise, etapa por etapa" do design, do sinal a 22.050 Hz às correlações das 24 tonalidades
    - Música sintética versionada; músicas reais em `.stems/referencias/<musica>/`, inclusive a análise refeita de "Hot & Sexy"
    - _Requirements: 7.3, 7.4, 46.2_
  - [x] 2.4 Chops
    - Sinal da seção a 22.050 Hz, envelope, picos, ataques, `f0` e `voiced` do pYIN, candidatas, sílabas finais, decisões de `fundamental` e saídas de `tocar` para alguns ajustes
    - _Requirements: 13.1, 46.2_
  - [x] 2.5 DSP, efeitos, esticamento e loudness
    - Impulso, ruído com semente 7, varredura logarítmica, senoide de 1 kHz a −20 dBFS e 2 s do vocal sintético passando por cada `butter` registrado durante um render e uma análise, com `sosfilt` e `sosfiltfilt`
    - Cada configuração de efeito do render: filtros de 1ª ordem, os cinco compressores, os reverbs, o delay pontuado, distorções, ganhos, LadderFilter com as varreduras de `_varrer_filtro_com_cauda` e BrickwallLimiter
    - `time_stretch` com as três opções por stem, fatores 0,85, 0,95, 1,0, 1,05 e 1,2 e transposições −2, 0 e +3; afinação com formantes de −12, −5,5, 0 e +7 semitons; pyloudnorm em senoides, ruído e estéreo assimétrico
    - _Requirements: 5.4, 6.3, 9.2, 10.2, 46.2_
  - [x] 2.6 PCG64 e síntese
    - Primeiros 4.096 valores de `standard_normal` e `random()` para cada semente usada no código (lista do grupo "PCG64" do design)
    - Kits house e funk, `nota_808` (notas 28 a 39, seca ou não, três durações), `nota_de_baixo`, `nota_slap`, `tocar` de cada instrumento com notas soltas e acordes, `caixa_de_rolo` nas 5 afinações, `impacto` e `sirene`
    - _Requirements: 5.1, 11.2, 46.2_
  - [x] 2.7 Render, crítica e MIDI
    - Música sintética com cada plano de teste (os 6 estilos das regras e variantes que exercitam todos os campos): comprimento, `fim_musical`, marcos, LUFS por bus e por seção, RMS por compasso do master, energia por oitava, `para_dict` da crítica e posições dos cortes do vocal (versionado)
    - As métricas brutas que `analisar_render` calcula antes de decidir, no formato `metricas` do `render.json` (Modelo 4), para testar a crítica do Swift sozinha
    - Músicas reais: os mesmos resumos e os WAV completos (local); bytes de `exportar_midi` para cada plano de teste e para os planos de `exemplos/` e da GUI com as análises reais compatíveis
    - _Requirements: 12.1, 14.1, 15.2, 46.2_
  - [x] 2.8 Planejamento e corpus de validação
    - Regras (6 estilos × análises de referência × BPM alvo de 90, 118, 124, 130 e 174), `schema_para_analise` e `resumo_para_llm` com várias combinações de stems, prompts de `planejar` e `revisar` capturados com uma fábrica de agente falsa, e casos de `_extrair_json_texto`, `montar_pedido`, `classe_da_nota`, `camelot` e `filtrar_secoes`
    - Corpus de cerca de 600 casos em `.jsonl` (plano base, mutações por caminho e valor, conjunto de stems) com `erros` e `avisos` do Python
    - _Requirements: 19.1, 20.5, 21.1, 22.1, 46.2_
  - [x] 2.9 Linhas de base de desempenho e de qualidade
    - `linha-de-base-python.json` com tempo e pico de memória da separação, da análise e do render da música sintética e de uma música real (versionado)
    - Em `.stems/referencias/qualidade/`: as saídas dos scripts da triagem rodados de novo a partir da cópia de 1.1, e `remix.wav`, `plano.json` e `arranjo.mid` dos jobs `5be1a1ff214444f2` e `e1358f4eed6c4985`, com hash
    - _Requirements: 35.7, 50.2, 52.1_
  - [x] 2.10 Pesos ggml gerados localmente (`.stems/referencias/pesos/`)
    - Rodar `scripts/convert-pth-to-ggml.py` de um clone temporário do demucs.cpp `4edae49`, fora do repositório, com a `.venv` atual; este passo usa a rede para o clone e por isso fica fora do script de captura
    - Comparar com o tamanho de 83.994.361 bytes e o SHA-256 `72b17c42…6df0064` do Hugging Face e gravar o hash obtido num `pesos.json` ao lado do arquivo, mesmo que seja outro
    - _Requirements: 46.6_
  - [x] 2.11 Rodar a captura duas vezes e conferir
    - Comparar as duas execuções; cada diferença vira um campo de não determinismo no manifesto, que deixa de ser comparado com tolerância zero
    - Conferir o orçamento das fixtures versionadas (até 2 MB por arquivo e 25 MB no total, nenhum WAV ou MP3), copiar o hash dos pesos de 2.10 para o manifesto e rodar os 67 testes pytest
    - _Requirements: 46.3, 46.5, 48.1_
  - [x] 2.12 **Parada para o usuário:** commit das referências e tag `python-referencia`
    - O agente mostra o que entra (o script, `scripts/captura/` e `macos/RemixStudio/Tests/Referencias/`), confere de novo as exclusões de 1.2 e para
    - O usuário faz o commit e cria nele a tag `python-referencia`, ou autoriza o agente a fazê-lo; a tag precisa apontar para o commit que tem o Python e as fixtures
    - _Requirements: 50.1, 50.2_

- [x] 3. Checkpoint da Fase 1
  - Critério de saída: os 67 testes pytest passam, a captura rodou duas vezes com resultado igual ou com as diferenças registradas, o manifesto lista versões e hashes, o orçamento das fixtures é respeitado e o usuário confirmou os commits sem `.env`, `.claude/settings.local.json` nem `.stems/`
  - Garantir que todos os testes passam e perguntar ao usuário se surgirem dúvidas
  - _Requirements: 48.1_

### Fase 2: pacote, C++ e base de DSP

- [x] 4. Fase 2 · Pacote SwiftPM e código vendorizado
  - [x] 4.1 Criar o pacote `macos/RemixStudio` (`Package.swift`)
    - Manifesto do esboço "Alvos do SwiftPM": swift-tools-version 6.2, `.macOS("27.0")`, modo Swift 6, C++20, `-O2 -ffp-contract=off` no `RemixMotor`, `.defaultIsolation(MainActor.self)` no executável e PropertyBased 2.1.0 `exact`, com `Package.resolved` versionado
    - Alvos `RemixMotor`, `RemixCore` (com as pastas `Recursos/Prompts` e `Recursos/Skills` já criadas), `RemixStudio` com um `@main` mínimo, `RemixMotorTests` e `RemixCoreTests`; os alvos vendorizados entram em 4.2 a 4.4
    - Acrescentar `.build/` e `.swiftpm/` ao `.gitignore`
    - _Requirements: 3.1, 3.2, 3.3, 3.4_
  - [x] 4.2 Rubber Band v3.3.0 (`Vendor/rubberband-3.3.0`, alvo `CRubberBand`)
    - Build de arquivo único `single/RubberBandSingle.cpp` com as defines do `setup.py` do pedalboard 0.9.26 e o Accelerate
    - Criar `Vendor/VENDOR.md` com versão, commit `2be46b0`, licença GPL-2.0-or-later e patches (nenhum)
    - _Requirements: 3.3, 9.1_
  - [x] 4.3 libsoxr `0.1.3-14-ga66f3ee` (`Vendor/soxr-a66f3ee`, alvo `CSoxr`) e o spike do R3
    - `soxr-config.h` escrito à mão, variantes SIMD `cr32s` e `cr64s` e pffft; entrada no `VENDOR.md` (LGPL-2.1)
    - Se o build sem CMake não fechar, registrar a decisão no `VENDOR.md` e seguir com um sinc próprio na tarefa 6.4
    - _Requirements: 3.3, 5.6_
  - [x] 4.4 demucs.cpp `4edae49` com Eigen `dd8c71e` (`Vendor/demucs.cpp-4edae49`, alvo `CDemucs`) e o spike do R10
    - Sem os patches, que entram na Fase 6; `EIGEN_USE_BLAS`, `NDEBUG`, `-O3` e o BLAS do Accelerate; entrada no `VENDOR.md` (MIT e MPL-2.0)
    - Conferir se o scanner do SwiftPM tenta montar módulos Clang dos alvos C++ ao compilar o Swift; se tentar, trocar `publicHeadersPath` por um module map próprio
    - Registrar no `VENDOR.md` as respostas do spike: R3, R10 e o efeito do `-O2` no tempo de build do debug
    - _Requirements: 3.3, 3.4_

- [x] 5. Fase 2 · Base do motor, ABI C e ponte Swift
  - [x] 5.1 Base `comum/` do motor (`Sources/RemixMotor/comum/`)
    - `Audio` planar com alocação alinhada em 64 bytes, soma pareada igual à do `np.sum`, `linspace`, `percentile` linear, mediana, `round` meio-para-par por `std::nearbyint` e truncamento do `int()`
    - Pool de `std::jthread` com junção em ordem fixa, `Cancelamento` e `Progresso` com limite de frequência
    - Testes com casos em que a soma ingênua e a pareada diferem, e com valores no meio do caminho do arredondamento
    - _Requirements: 5.3, 28.4_
  - [x] 5.2 ABI C (`Sources/RemixMotor/include/remix_motor.h`, `ponte/`, `diagnostico/`)
    - Cabeçalho completo do Componente 1; motor, job, texto e áudio implementados agora; as funções das fases seguintes devolvem `RM_ERRO_INTERNO` com "não implementado" até a tarefa de cada uma trocar o stub em `ponte/<modulo>.cpp`
    - Toda função `noexcept`, com exceções convertidas em `RMStatus` e mensagem em `RMTexto`; `rm_job_cancelar` idempotente em qualquer thread; `RMAudio` mutável só antes de `rm_audio_selar`
    - `rm_diagnostico` com registro por módulo (`diagnostico/<modulo>.cpp`) e nlohmann/json 3.12.0 em `terceiros/`
    - Testes em `Tests/RemixMotorTests/ABITests.swift`: ciclo de vida dos handles, selagem, cancelamento repetido e erro com mensagem
    - _Requirements: 1.1, 1.2, 1.3, 1.4, 1.6, 1.7_
  - [x] 5.3 Ponte Swift (`Sources/RemixCore/Motor/`)
    - `AudioNativo`, `Progresso`, `ErroDoMotor` e `actor MotorNativo` com `unownedExecutor` numa `DispatchSerialQueue` própria; `noMotor` do Algoritmo 6 com `withTaskCancellationHandler`, `withExtendedLifetime` e progresso por `AsyncStream` limitado a cerca de 20 atualizações por segundo
    - `RMStatus` convertido em `ErroDoMotor` ou `CancellationError`; um job do motor por vez; as tarefas seguintes acrescentam métodos em arquivos `MotorNativo+<Modulo>.swift`
    - _Requirements: 1.8, 3.5, 28.2_
  - [x] 5.4 Leitor de `.npy` e acesso às referências (`Tests/RemixMotorTests/Suporte/`)
    - Cabeçalho, `<f4`, `<f8`, `<i4`, `<i8` e `|b1` em ordem C; referências achadas pelo `#filePath` ou por `REMIX_REFERENCIAS_LOCAIS`; suítes locais com `.enabled(if:)`
    - Teste de orçamento: nenhum arquivo de `Tests/Referencias/` acima de 2 MB e total até 25 MB
    - _Requirements: 46.4, 46.5_
  - [x] 5.5 PCG64 do NumPy (`Sources/RemixMotor/comum/pcg64.*`)
    - `SeedSequence`, PCG64 (LCG de 128 bits com saída XSL-RR), `random()` e `standard_normal` pelo zigurate de 256 camadas com as tabelas `ki/wi/fi_double` do NumPy 2.4.6 (BSD-3, com atribuição); entradas `pcg64_*` no `rm_diagnostico`
    - _Requirements: 5.1, 5.2_
  - [x] 5.6 Teste de propriedade do PCG64 (`Tests/RemixMotorTests/PCG64Tests.swift`)
    - **Property 12: PCG64**
    - Igualdade bit a bit com as fixtures de 2.6 e estatística de 10⁵ normais para sementes geradas
    - **Validates: Requirements 5.1, 5.2**

- [x] 6. Fase 2 · DSP, loudness, WAV e síntese básica
  - [x] 6.1 FFT e STFT com vDSP (`Sources/RemixMotor/dsp/fft.*`, `dsp/stft.*`)
    - FFT real e complexa, STFT e ISTFT (Hann periódica, `center=True`, `pad_mode="constant"`), `np.hanning` simétrica e janelas
    - Teste de fidelidade com erro relativo de até 1e-4 por quadro, com a tolerância fixada no manifesto
    - _Requirements: 5.4, 47.2_
  - [x] 6.2 Filtros do SciPy (`Sources/RemixMotor/dsp/filtros.*`)
    - `butter` (pré-distorção, bilinear e `zpk2sos`), `sosfilt`, `sosfiltfilt` (`padtype="odd"` e `sosfilt_zi`), `lfilter`, mediana com `mode="reflect"`, `find_peaks` e `np.convolve` (`same` e `valid`)
    - Teste de fidelidade com cada `butter` registrado em 2.5, com erro relativo de até 1e-9 em float64
    - _Requirements: 5.4_
  - [x] 6.3 Teste de propriedade dos filtros (`Tests/RemixMotorTests/FiltrosTests.swift`)
    - **Property 16: Filtros**
    - **Validates: Requirements 5.4, 5.5**
  - [x] 6.4 Reamostragem e `rm_audio_converter` (`Sources/RemixMotor/dsp/reamostragem.*`, `ponte/conversao.cpp`)
    - soxr HQ como o `soxr_hq` do librosa, ou o sinc próprio se 4.3 o escolheu, com o efeito nos intermediários medido e registrado; `canais = 1` faz a média dos canais e `canais = 2` duplica o mono ou fica com os dois primeiros; `MotorNativo.converter`
    - Teste contra o sinal a 22.050 Hz capturado em 2.3
    - _Requirements: 5.6_
  - [x] 6.5 Loudness integrado, porta do pyloudnorm 0.2.0 (`Sources/RemixMotor/metricas/lufs.*`)
    - Algoritmo 4: filtro K por `lfilter` em float64, blocos de 400 ms com 75% de sobreposição, gates de −70 LUFS e −10 LU, `nullopt` no silêncio e o erro "Audio must have length greater than the block size." abaixo de 0,4 s; entrada `lufs` no `rm_diagnostico`
    - Teste contra as fixtures do pyloudnorm, com diferença de até 0,01 LU
    - _Requirements: 6.1, 6.3, 6.4_
  - [x] 6.6 Teste de propriedade do loudness (`Tests/RemixMotorTests/LoudnessTests.swift`)
    - **Property 15: Loudness**
    - **Validates: Requirements 6.2, 6.3**
  - [x] 6.7 Gravação de WAV (`Sources/RemixMotor/ponte/wav.cpp`)
    - `rm_audio_gravar_wav` com PCM de 16 e 24 bits e float32, conversão float→int como o libsndfile (0x7FFF e `lrint`), temporário e rename; `MotorNativo.gravarWAV`
    - Teste de ida e volta numa pasta temporária: o motor grava e o `AVAudioFile` lê
    - _Requirements: 17.1, 17.2, 17.4_
  - [x] 6.8 Decodificação com AVFoundation (`Sources/RemixCore/Audio/Decodificador.swift`)
    - `MotorNativo.decodificar` com `AVAudioFile` em float32 não intercalado, em blocos de 1 s, direto no buffer de `rm_audio_criar`, sem cópia intermediária; erro "Não foi possível ler '<arquivo>' (<motivo do sistema>). Converta para WAV, FLAC, AIFF, M4A ou MP3."
    - Teste local do R2: número de amostras e correlação cruzada contra os 2 s do libsndfile capturados em 2.2, com o deslocamento registrado
    - _Requirements: 17.3, 51.3_
  - [x] 6.9 Síntese de `sintese.py` (`Sources/RemixMotor/sintese/`)
    - Kits house e funk (com os samples de `kick`, `clap`, `hat` e `perc` já a 44.100 Hz), `nota_808`, `nota_de_baixo`, `sirene` e `ruido_branco`, com o ruído do PCG64 portado
    - Teste de fidelidade contra as fixtures de 2.6, com erro absoluto de até 1e-6
    - _Requirements: 11.1, 11.2, 11.3_
  - [x] 6.10 Música de teste (`Sources/RemixMotor/teste/`, `ponte/teste.cpp`)
    - Porta de `web._gerar_musica_demo` (118 BPM, Lá menor, anacruse, um único som de cada instrumento e `default_rng(3)`), com `rm_gerar_musica_teste` e `MotorNativo.gerarMusicaDeTeste`
    - Teste: hash do mix e dos 4 stems em PCM_16 igual ao da fixture de 2.2; se não bater, achar a primeira diferença pelos trechos de 0,5 s e pelo RMS por compasso
    - _Requirements: 16.1, 16.2, 17.1_

- [x] 7. Fase 2 · JSON compatível com o Python
  - [x] 7.1 `JSONValor` e `LeitorJSON` (`Sources/RemixCore/Models/JSONValor.swift`, `Sources/RemixCore/Utils/LeitorJSON.swift`)
    - Inteiro e real distintos, `inteiroGrande` com o lexema, `NaN`, `Infinity` e `-Infinity`, chave duplicada com a última vencendo na posição da primeira e `ObjetoJSON` em ordem de inserção, com `Hashable` por pares
    - Erros no formato do `json.JSONDecodeError` (motivo, linha e coluna base 1)
    - _Requirements: 4.2, 4.3, 4.5_
  - [x] 7.2 `EscritorJSON`, `reprPython` e `formatarComoPython` (`Sources/RemixCore/Utils/`)
    - `json.dumps(ensure_ascii=False, indent=2)` com a ordem das chaves e o `repr` de float do Python; `repr()` de textos, `None`, `True` e `8.0`; formatos `:.1f` e `:.0%`
    - _Requirements: 4.4, 4.6_
  - [x] 7.3 Teste de propriedade do JSON (`Tests/RemixCoreTests/JSONTests.swift`)
    - **Property 1: Ida e volta do JSON**
    - Cria o acesso às fixtures `.json` e `.jsonl` em `Tests/RemixCoreTests/Suporte/` e compara bytes com os payloads de 2.8
    - **Validates: Requirements 4.1, 4.6**

- [x] 8. Checkpoint da Fase 2
  - Critério de saída: `swift build` e `swift test` passam num clone limpo, sem rede além da resolução do PropertyBased; as fixtures de PCG64, filtros, LUFS e síntese passam nas tolerâncias; R3, R10 e o efeito do `-O2` no debug estão respondidos; a leitura de MP3 pelo AVFoundation foi comparada com o libsndfile (R2)
  - Garantir que todos os testes passam e perguntar ao usuário se surgirem dúvidas
  - Verificado num `git clone` do commit `c79729d`: `swift build` (15 s) e `swift test` passam, com 82 testes do motor e 14 do núcleo
  - _Requirements: 48.2_

### Fase 5, parte 1: o que depende só da Fase 2

- [x] 9. Fase 5 (parte 1) · Tela A/B com ABX
  - [x] 9.1 Casca do app (`Sources/RemixStudio/RemixStudioApp.swift`, `Theme/`)
    - `@main`, `AppDelegate` com `setActivationPolicy(.regular)` e as cenas `WindowGroup`, `Settings` e a janela própria do A/B, ainda com conteúdo mínimo; nenhuma view chama o motor direto
    - _Requirements: 3.2, 3.6_
  - [x] 9.2 PCG64 em Swift para o sorteio (`Sources/RemixCore/Qualidade/AB/Pcg64.swift`)
    - `SeedSequence`, PCG64, `random()` e embaralhamento determinístico, conferidos contra as fixtures de 2.6
    - O Algoritmo 11 usa `Pcg64(semente:)` no Swift e a ABI não expõe o gerador do motor; por isso a porta mora no `RemixCore`
    - _Requirements: 44.3, 44.4_
  - [x] 9.3 Sessão A/B em disco (`Sources/RemixCore/Qualidade/AB/SessaoAB.swift`)
    - Modelo 12 em `~/Library/Application Support/RemixStudio/AB/<sessao>/sessao.json`, fora do git
    - Cada resposta gravada assim que dada (temporário e rename), sessão reaberta no próximo ensaio sem resposta, nenhuma resposta aceita depois de `revelada` e estímulo ausente invalidando só os ensaios que o usam
    - _Requirements: 44.5, 53.7_
  - [x] 9.4 Medição de loudness e preparo por arquivos (`Sources/RemixMotor/ponte/medicao.cpp`, `Sources/RemixCore/Qualidade/AB/PreparoAB.swift`)
    - `rm_medir_audio` só com a métrica `lufs_integrado` e `MotorNativo.medir`; as métricas v2 entram na Q1
    - `PreparoAB.preparar` do Algoritmo 11 com estímulos em WAV: recorte, rejeição de trechos abaixo de 0,45 s ("O trecho <id> tem menos de 0,45 s; escolha outro."), igualação só com atenuação até o trecho mais baixo e sem limiter, resíduo de até 0,1 LU e trechos igualados gravados
    - Ordem, lados e X sorteados pela semente da sessão, R repetições com metade de cada lado e dois controles com o mesmo estímulo dos dois lados
    - _Requirements: 44.2, 44.3_
  - [x] 9.5 Resumo estatístico (`Sources/RemixCore/Qualidade/AB/Resumo.swift`)
    - `resumir` só depois de `revelada`: vitórias e derrotas sem empates, proporção, Clopper-Pearson a 95%, caudas exatas da binomial com p = 0,5, consistência entre repetições e viés de lado nos controles
    - Decisão do ABX (acertos não significativos com α = 0,05) e regra de aprovação de uma correção (sintoma-alvo com p ≤ 0,05, nenhum outro piorando com p ≤ 0,05, confirmação do ouvinte)
    - Teste com a tabela do design: 7 de 8 (p ≈ 0,035), 10 de 12 (p ≈ 0,019) e 12 de 16 (p ≈ 0,038)
    - _Requirements: 44.1, 44.6, 44.7_
  - [x] 9.6 Teste de propriedade do A/B (`Tests/RemixCoreTests/ABTests.swift`)
    - **Property 34: A/B cego e reproduzível**
    - **Validates: Requirements 44.3, 44.4, 44.6**
  - [x] 9.7 Tela A/B (`Sources/RemixStudio/Views/AB/`)
    - Escolha dos arquivos e do tipo (ABX ou preferência), preparo, ensaios só com "X" e "Y", troca sincronizada com dois `AVAudioPlayer` quando os trechos têm a mesma duração e o mesmo começo musical, e reprodução em sequência nos outros casos
    - Preferência geral, nota por sintoma de −2 a +2 e comentário; revelar os rótulos e mostrar o resumo
    - Decisão: na preferência a tela mostra só "X" e "Y"; no ABX mostra "A", "B" e "X" (referências anônimas e o desconhecido), porque a pergunta "X é A ou B?" precisa dos três. A origem de cada um continua escondida até revelar. O estado da tela mora em `ControladorAB` (`RemixCore`), testado sem SwiftUI
    - Abrir já no A/B: `swift run RemixStudio --abrir-ab`; `REMIX_AB_RAIZ=<pasta>` troca a pasta das sessões
    - _Requirements: 44.1, 44.5_

- [x] 10. Fase 5 (parte 1) · Modelos, validação, schema, regras e crítica
  - [x] 10.1 `Analise` e `Plano` no Swift (`Sources/RemixCore/Models/`)
    - Modelos 1 e 2 lidos e escritos por `JSONValor` no formato de `Analise.para_dict()`, com `Tonalidade.camelot`, `classeDaNota` ("Dó#", "Réb", "Do#", "C#") e a semântica do `or` do `Plano.de_dict`; `bpm` inteiro ou real e chaves desconhecidas ignoradas
    - Teste: os planos de `exemplos/` e os 9 `plano.json` da GUI decodificam
    - _Requirements: 2.1, 2.5, 23.2_
  - [x] 10.2 `validarPlano` (`Sources/RemixCore/Planejamento/Validacao.swift`)
    - Porta de `validacao.py` sobre o `JSONValor` cru, total e sem efeitos colaterais, com as faixas de `validacao.py` e as mensagens com `reprPython` e `formatarComoPython`; `total` acumulado só com os `compassos` válidos das seções anteriores
    - _Requirements: 19.2, 19.3, 19.4, 19.5, 19.6_
  - [x] 10.3 Teste de propriedade da validação (`Tests/RemixCoreTests/ValidacaoTests.swift`)
    - **Property 4: Paridade da validação**
    - Corpus de 2.8 e `JSONValor` gerado por `GeradoresDePlano`
    - **Validates: Requirements 19.1, 19.2, 19.3**
  - [x] 10.4 Teste de propriedade dos planos existentes (`Tests/RemixCoreTests/PlanosExistentesTests.swift`)
    - **Property 3: Decodificação dos planos existentes**
    - **Validates: Requirements 23.1, 23.2**
  - [x] 10.5 Preview parcial (`Sources/RemixCore/Models/Plano+Filtro.swift`)
    - `filtrarSecoes` da Função 9, com o erro "Nenhuma seção corresponde a '…'. Disponíveis: 1:intro, 2:build, …"
    - _Requirements: 23.3, 23.4_
  - [x] 10.6 Teste de propriedade do preview parcial (`Tests/RemixCoreTests/PreviewParcialTests.swift`)
    - **Property 10: Preview parcial**
    - **Validates: Requirements 23.3, 23.4**
  - [x] 10.7 Schema por música (`Sources/RemixCore/Planejamento/Schema.swift`)
    - Função 5: limites de BPM com o `round` do Python, `enum` de `fonte`, restrições de `bateria_original` e `harmonia_original` pelos stems e serialização igual às fixtures de 2.8
    - _Requirements: 20.1, 20.2, 20.3, 20.5_
  - [x] 10.8 Resumo da análise, pedido e prompts (`Sources/RemixCore/Planejamento/Resumo.swift`, `Recursos/Prompts/`)
    - `resumoParaLLM` com a ordem de chaves do Python e o `round(x, 1)` por formatação e nova leitura; `montarPedido`; `PROMPT_SISTEMA`, instruções das ferramentas e modelos de prompt de `planejar` e `revisar` copiados sem alteração de `remixer/planejamento/`
    - Teste: bytes iguais às fixtures de 2.8
    - _Requirements: 21.1, 21.2_
  - [x] 10.9 Planejador por regras (`Sources/RemixCore/Planejamento/Regras.swift`)
    - Porta de `regras.py` com os 6 estilos e o `_bpm_ajustado`; teste byte a byte contra as saídas de 2.8
    - _Requirements: 22.1, 22.2_
  - [x] 10.10 Teste de propriedade das regras (`Tests/RemixCoreTests/RegrasTests.swift`)
    - **Property 5: O planejador por regras sempre gera um plano válido**
    - **Validates: Requirements 22.1, 22.2**
  - [x] 10.11 Teste de propriedade do schema (`Tests/RemixCoreTests/SchemaTests.swift`)
    - **Property 11: Schema e stems**
    - Inclui um validador mínimo de JSON Schema, só nos testes
    - **Validates: Requirements 20.3, 20.4**
  - [x] 10.12 Crítica (`Sources/RemixCore/Planejamento/Critica.swift`)
    - `julgarCritica` a partir das métricas do `render.json`, com os limiares de `critica.py`, e `paraDict()` e `resumoTexto()` iguais aos do Python
    - O design lista a crítica na Fase 5, e o critério da Fase 3 compara os problemas dela; por isso esta parte da Fase 5 vem antes da Fase 3
    - _Requirements: 2.3, 14.1, 14.2, 14.3, 14.4, 14.5_
  - [x] 10.13 Teste de propriedade da crítica (`Tests/RemixCoreTests/CriticaTests.swift`)
    - **Property 24: Crítica**
    - Usa as métricas brutas do Python capturadas em 2.7; o render nativo entra na tarefa 16.2
    - **Validates: Requirements 14.1, 14.4**

- [x] 11. Fase 5 (parte 1) · Cliente Gemini, Keychain e persistência
  - [x] 11.1 Transporte pela Interactions API (`Sources/RemixCore/API/`)
    - `TransporteGemini`, `RequisicaoAoModelo`, `TurnoDoModelo` com os passos brutos preservados e `TransporteInteractions` (`POST v1beta/interactions`, `URLSession` efêmera, timeout de 300 s, chave só no `x-goog-api-key`); `tools`, `system_instruction` e `generation_config` em toda requisição; `store=false` por padrão e `previous_interaction_id` com `store=true`; sem Vertex AI
    - Conferir na referência da Interactions API o formato de `system_instruction`, o equivalente ao modo `AUTO` e o de `MALFORMED_FUNCTION_CALL`, citando a fonte no código
    - Até 3 novas tentativas em 429, 500, 503, 504 e falha de rede (1 s, 2 s, 4 s ou `retryDelay`); 400 sem nova tentativa e com a mensagem no log; "Chave do Gemini inválida ou sem permissão." em 401 e 403; cancelamento da `Task` cancela a requisição; filtro que tira a chave de toda mensagem
    - _Requirements: 24.1, 24.2, 24.3, 24.5, 24.6, 24.7, 29.7, 53.1, 53.2_
  - [x] 11.2 Catálogo de modelos e níveis (`Sources/RemixCore/API/ModelosGemini.swift`)
    - Tabela do Componente 5 com as descrições de `MODELOS_GEMINI`, níveis aceitos, nível padrão e transporte por modelo; `gemini-4-hydrogen` como padrão; ID fora do catálogo começando com `gemini-` aceito com todos os níveis; nível validado antes de enviar
    - _Requirements: 26.1, 26.2, 26.3, 26.4, 26.5_
  - [x] 11.3 Teste de propriedade do catálogo (`Tests/RemixCoreTests/CatalogoGeminiTests.swift`)
    - **Property 22: Catálogo e níveis**
    - **Validates: Requirements 26.2, 26.3**
  - [x] 11.4 Cofre de chaves (`Sources/RemixCore/Platform/CofreDeChaves.swift`)
    - Item `kSecClassGenericPassword` com serviço `RemixStudio.Gemini` e conta `GEMINI_API_KEY`; fallback para `GEMINI_API_KEY` e `GOOGLE_API_KEY` do ambiente; importação de `.env` só dessas chaves, sem exibir o valor; erro "Não foi possível ler a chave do Gemini no Keychain (<código>)."
    - Testes com um cofre em memória; nenhum teste automático lê o Keychain real nem o `.env` do repositório
    - _Requirements: 33.1, 33.2, 33.3, 33.4_
  - [x] 11.5 Planejador Gemini clássico (`Sources/RemixCore/Planejamento/PlanejadorGemini.swift`)
    - Algoritmo 5 com `HistoricoDaSessao`, 8 chamadas de modelo e 12 de ferramenta, `obter_schema_plano` e `registrar_plano` com os textos de `antigravity.py`, lembrete para chamada malformada, extração do JSON do texto final e `PlanoInvalido`; prompts de `planejar` e `revisar` iguais aos do Python
    - Eventos de log com as chamadas, os erros de cada tentativa e o uso de tokens, sem a chave
    - _Requirements: 21.3, 21.4, 25.1, 25.2, 25.3, 25.4, 25.5, 25.6, 25.7, 25.8_
  - [x] 11.6 Teste de propriedade do loop do Gemini (`Tests/RemixCoreTests/LoopGeminiTests.swift`)
    - **Property 21: Loop do Gemini**
    - Transporte simulado com `GeradoresDeRespostaGemini`, nos modos `store=false` e `store=true`
    - **Validates: Requirements 25.1, 25.2, 25.4, 25.5**
  - [x] 11.7 Repositório de projetos (`Sources/RemixCore/Persistencia/RepositorioDeProjetos.swift`)
    - Modelo 5 em `~/Library/Application Support/RemixStudio/Projetos/<uuid>/projeto.json`, temporário e rename, caminhos com `..` ou absolutos rejeitados (exceto `original`), versões do plano por arquivo com origem, planejador, transporte e modelo, e plano gravado como `json.dumps(ensure_ascii=False, indent=2)`
    - Erro "Não foi possível gravar '<arquivo>': <motivo>."
    - _Requirements: 32.1, 32.2, 32.3, 32.7, 32.8_
  - [x] 11.8 Chave da música e caches de stems (`Sources/RemixCore/Persistencia/Caches.swift`)
    - `chaveDaMusica` igual à `_chave_cache`; stems procurados no projeto, em `htdemucs-cpp/<chave>` e em `htdemucs/<chave>` de `~/Library/Caches/RemixStudio/stems/`; tamanho e limpeza dos caches
    - _Requirements: 32.3, 32.4, 32.5_
  - [x] 11.9 Teste de propriedade da chave de cache (`Tests/RemixCoreTests/ChaveDeCacheTests.swift`)
    - **Property 20: Chave de cache**
    - **Validates: Requirements 32.5, 32.6**
  - [x] 11.10 Teste de propriedade da persistência (`Tests/RemixCoreTests/PersistenciaTests.swift`)
    - **Property 25: Persistência**
    - **Validates: Requirements 32.1, 32.2**

- [x] 12. Checkpoint da Fase 5, parte 1
  - A tela A/B prepara, sorteia, grava e resume uma sessão ABX com dois WAV de teste; as Propriedades 3, 4, 5, 10, 11, 20, 21, 22, 24, 25 e 34 passam
  - Garantir que todos os testes passam e perguntar ao usuário se surgirem dúvidas
  - Verificado: `swift build` limpo e `swift test` passam com 203 testes em 45 suítes (85 do motor e 118 do núcleo), com Properties 3, 4, 5, 10, 11, 20, 21, 22, 24, 25 e 34
  - _Requirements: 48.5, 48.7_

### Fase 3: render nativo com a análise do Python

- [x] 13. Fase 3 · Contrato, grade e efeitos
  - [x] 13.1 Espelho do domínio no C++ (`Sources/RemixMotor/ponte/dominio.*`)
    - Modelo 6 lido do mesmo JSON com as regras de padrão do `Plano.de_dict`; entradas `eco_plano` e `eco_analise` no `rm_diagnostico`
    - _Requirements: 1.5, 2.2_
  - [x] 13.2 Teste de propriedade do contrato (`Tests/RemixMotorTests/ContratoTests.swift`)
    - **Property 2: Contrato Swift↔C++**
    - **Validates: Requirements 1.5**
  - [x] 13.3 Grade e padrões (`Sources/RemixMotor/render/grade.*`)
    - Algoritmo 1 (`amostra` com `std::nearbyint` e `passo` com swing nas semicolcheias ímpares) e `padraoDoCompasso` para padrões de 16 e 32 passos; entradas no `rm_diagnostico`
    - _Requirements: 8.1, 8.2, 8.3, 12.5_
  - [x] 13.4 Teste de propriedade da grade (`Tests/RemixMotorTests/GradeTests.swift`)
    - **Property 6: Grade**
    - **Validates: Requirements 8.1, 8.2**
  - [x] 13.5 Teste de propriedade dos padrões de 32 passos (`Tests/RemixMotorTests/PadroesTests.swift`)
    - **Property 7: Padrões de 32 passos**
    - **Validates: Requirements 12.5**
  - [x] 13.6 Efeitos simples e cadeia offline (`Sources/RemixMotor/efeitos/`)
    - IIR de 1ª ordem, Gain, Distortion (Gain e WaveShaper tanh), Delay (`DelayLine` sem interpolação) e `CadeiaOffline` do `process.h` (blocos de 8.192, reset a cada chamada e compensação de latência)
    - Teste de fidelidade com SNR de 60 dB contra as fixtures de 2.5
    - _Requirements: 10.1, 10.2_
  - [x] 13.7 Compressor e Reverb (`Sources/RemixMotor/efeitos/compressor.*`, `efeitos/reverb.*`)
    - `juce::dsp::Compressor` e `juce::Reverb` do JUCE `ddaa091`, nas cinco configurações de compressor e nos reverbs do vocal, dos sintes e dos chops; teste com SNR de 60 dB
    - _Requirements: 10.1, 10.2_
  - [x] 13.8 LadderFilter (`Sources/RemixMotor/efeitos/ladder.*`)
    - Tabela de 128 pontos do tanh, suavização de corte e ressonância, modos LPF24, HPF24 e HPF12 e as varreduras de `_varrer_filtro_com_cauda`; teste com SNR de 60 dB
    - _Requirements: 10.1, 10.2_
  - [x] 13.9 BrickwallLimiter e Oversampling 4× (`Sources/RemixMotor/efeitos/limiter.*`)
    - Código do pedalboard com o `Oversampling` 4× por FIR equiripple de meia banda do JUCE; no perfil v1, o true peak só existe aqui
    - _Requirements: 6.5, 10.1, 10.3_
  - [x] 13.10 Teste de propriedade dos efeitos (`Tests/RemixMotorTests/EfeitosTests.swift`)
    - **Property 18: Efeitos**
    - **Validates: Requirements 10.2, 10.3**

- [x] 14. Fase 3 · Esticamento, instrumentos e chops
  - [x] 14.1 Wrapper do Rubber Band (`Sources/RemixMotor/render/time_stretch.*`)
    - Mapeamento de `pedalboard/TimeStretch.h` (opções, R3 quando `altaQualidade`, transientes, detector, janela, suavização e formantes), `study()` em blocos de 2.048, `setExpectedInputDuration`, `setMaxProcessSize(getProcessSizeLimit())` e o laço `process`/`retrieve`; entrada `time_stretch` no `rm_diagnostico`
    - Teste contra as fixtures de `time_stretch` e de afinação; medir se é bit a bit e, se não for, usar a meta de SNR de 90 dB
    - _Requirements: 9.1_
  - [x] 14.2 Compassos esticados com cache (`Sources/RemixMotor/render/esticamento.*`)
    - Algoritmo 2: chaves ordenadas e únicas, esticamento em paralelo no pool, `fatiarComoNumPy`, `ajustarTamanho`, rampas de 6 ms e ponto de cancelamento por compasso
    - `CacheDeCompassos` no `RMMotor`, com orçamento em MB e despejo LRU, compartilhado entre renders
    - _Requirements: 9.2, 9.3, 9.4, 28.4, 52.3_
  - [x] 14.3 Teste de propriedade do esticamento (`Tests/RemixMotorTests/EsticamentoTests.swift`)
    - **Property 17: Time-stretch**
    - **Validates: Requirements 9.2, 9.3**
  - [x] 14.4 Instrumentos de `instrumentos.py` (`Sources/RemixMotor/sintese/instrumentos.*`)
    - `tocar` com supersaw (PolyBLEP e fase pelo PCG64), pluck, piano e órgão, mais `nota_slap`, `caixa_de_rolo` e `impacto`; teste com erro absoluto de até 1e-6
    - _Requirements: 11.1, 11.2, 11.3_
  - [x] 14.5 Mel, onset e pYIN do librosa (`Sources/RemixMotor/librosa/`)
    - Filtros mel e `melspectrogram`, `power_to_db`, `onset_strength` (lag 1 e preenchimento de centragem), `onset_detect`/`peak_pick`, `onset_backtrack`, `pyin` (YIN, beta, Boltzmann, HMM e Viterbi) e as conversões de frames, amostras, notas e Hz
    - Teste de fidelidade: 1e-4 por quadro no mel e no onset; 1e-3 ou 1 cent no pYIN, nos quadros sonoros
    - _Requirements: 13.1_
  - [x] 14.6 Banco de sílabas (`Sources/RemixMotor/chops/`)
    - `BancoDeSilabas` com pYIN numa passagem, `fundamental` contra erro de oitava, passa-alta de 4ª ordem, afinação com Rubber Band e formantes, e `tocar`; teste contra as fixtures de 2.4
    - _Requirements: 13.1, 13.2_
  - [x] 14.7 Teste de propriedade dos chops (`Tests/RemixMotorTests/ChopsTests.swift`)
    - **Property 23: Chops**
    - **Validates: Requirements 13.2**

- [x] 15. Fase 3 · Render e MIDI
  - [x] 15.1 Estrutura do render, vocal, bateria original e harmonia (`Sources/RemixMotor/render/renderizador.*`)
    - Algoritmo 3 até o fim do laço de seções: kit, buses, marcos, `prepararEsticamentos`, `DetectorDePausas`, trechos de vocal (normal, loop, stutter e nenhum), `resolverSobreposicoes`, bateria original, harmonia e ponto de cancelamento por seção
    - _Requirements: 12.1, 12.4, 28.4_
  - [x] 15.2 Bateria programada, baixo, sintes e chops (`Sources/RemixMotor/render/programacao.*`)
    - Bateria programada e rolo de caixa; `resolver_nota_baixo` (808, sintetizado, slap e `seguir_original` com recuo de até 3 compassos); `resolver_notas_camada` com condução de vozes e as camadas de sinte em ordem de inserção; chops com o banco de 14.6
    - _Requirements: 12.1, 12.6, 12.7_
  - [x] 15.3 Teste de propriedade das notas (`Tests/RemixMotorTests/NotasTests.swift`)
    - **Property 8: Notas**
    - **Validates: Requirements 12.6, 12.7**
  - [x] 15.4 Mixagem e master (`Sources/RemixMotor/render/mix.*`, `render/master.*`)
    - Na ordem de `render.py`: sidechain do baixo, pegada de funk ou sidechain do 808, base, harmonia (passa-alta de 4ª ordem em 180 Hz, sidechain e −6 ou −9 LU), chops (−1 LU), sintes (−2 LU), efeitos de seção, fx (−6 LU, entre 0,35 e 2) e vocal tratado (+1 ou 0 LU)
    - Master: passa-alta de 28 Hz, compressor, fade da cauda, normalização para −10 ou −8 LUFS, BrickwallLimiter com teto de −1 dB, compensação de até +4 dB e clip em ±0,99
    - _Requirements: 12.1, 12.3_
  - [x] 15.5 Métricas v1 e `rm_renderizar` (`Sources/RemixMotor/metricas/`, `ponte/render.cpp`, `Sources/RemixCore/Motor/MotorNativo+Render.swift`)
    - LUFS por seção (mix, vocal e base), pico em dBFS e fração de vocal exposto; `render.json` do Modelo 4, com `null` onde o Python usa `None`
    - `rm_renderizar`, `rm_render_json`, `rm_render_master`, `rm_render_bus`, `rm_render_destruir`, `buses` do `opcoes_render.json` e `MotorNativo.renderizar`; invariantes mínimas reconferidas na entrada (`RM_ERRO_ENTRADA`)
    - Estimativa do pico de memória antes do render, cada bus de trabalho liberado assim que somado e `RM_ERRO_MEMORIA` com "Memória insuficiente para <etapa>."
    - _Requirements: 2.3, 12.3, 51.1, 51.2, 51.4, 53.6_
  - [x] 15.6 Teste de propriedade do determinismo (`Tests/RemixMotorTests/DeterminismoTests.swift`)
    - **Property 13: Determinismo do render**
    - **Validates: Requirements 12.2**
  - [x] 15.7 Teste de propriedade dos limites do render (`Tests/RemixMotorTests/LimitesDoRenderTests.swift`)
    - **Property 14: Limites do render**
    - **Validates: Requirements 12.3, 12.4**
  - [x] 15.8 Exportação MIDI (`Sources/RemixMotor/midi/`, `ponte/midi.cpp`)
    - SMF formato 1, TPQN 480, mesma ordem de eventos e de faixas e bateria no canal 10; `rm_exportar_midi` e `MotorNativo.exportarMIDI`, gravando em temporário e renomeando
    - _Requirements: 15.1, 15.2, 17.4_
  - [x] 15.9 Teste de propriedade do MIDI (`Tests/RemixMotorTests/MIDITests.swift`)
    - **Property 9: MIDI**
    - **Validates: Requirements 15.1, 15.2**

- [x] 16. Fase 3 · Paridade, cancelamento, audição e ABX
  - [x] 16.1 Teste de propriedade do cancelamento (`Tests/RemixMotorTests/CancelamentoTests.swift`)
    - **Property 26: Cancelamento**
    - Cobre `rm_renderizar`, `rm_audio_converter` e `rm_audio_gravar_wav`; as tarefas 19.4 e 25.2 acrescentam a análise e a separação à mesma suíte
    - **Validates: Requirements 28.4, 28.5**
  - [x] 16.2 Testes de paridade do render (`Tests/RemixMotorTests/ParidadeDoRenderTests.swift`)
    - Música sintética, todos os planos de teste e a análise do Python: comprimentos e marcos iguais, LUFS por seção e por bus dentro de 0,2 LU, problemas da crítica iguais e MIDI com bytes iguais
    - Músicas reais com `.enabled(if:)` sobre `.stems/referencias/`; tolerâncias fixadas no manifesto; defeitos herdados do Python, como as quedas nas emendas e o 808 sem sidechain no funk, continuam iguais
    - _Requirements: 12.1, 14.1, 15.2, 47.1, 47.2, 47.6_
  - [x] 16.3 Renders de audição e medição (`Tests/RemixMotorTests/AudicaoTests.swift`, `MedicaoTests.swift`)
    - `REMIX_AUDICAO=1` grava em `~/Library/Caches/RemixStudio/audicao/` o render nativo `v1` e o do Python, lado a lado, dos planos dos jobs `5be1a1ff214444f2` ("Guess") e `e1358f4eed6c4985` ("Hot & Sexy"), com as análises e os stems do Python
    - `REMIX_MEDIR=1` registra tempo e pico de memória (`phys_footprint`) do render completo, do preview e do re-render com cache quente, ao lado da linha de base do Python e sem asserção
    - _Requirements: 48.3, 52.1, 52.2_
  - [x] 16.4 Preparar as sessões ABX da Fase 3
    - Uma sessão ABX por música na tela A/B com os pares de 16.3, nos trechos do último build e dos 8 primeiros compassos do drop seguinte, calculados pelos marcos
    - _Requirements: 44.1, 48.3_
  - [x] 16.5 **Parada para o usuário:** sessões ABX da Fase 3
    - O agente pede ao usuário que faça as sessões de 16.4 e espera; não responde ensaios nem simula resultado
    - Com o resumo trazido pelo usuário, anotar no checkpoint o id de cada sessão, os acertos, o número de ensaios e o p; se o ouvinte distinguir, tratar como defeito da porta e investigar, mesmo que o nativo pareça melhor
    - Resultado anotado em 2026-11-29 (resumo trazido pelo usuário; ids conferidos em `~/Library/Application Support/RemixStudio/AB/`; o agente não respondeu nenhum ensaio):
      - Guess, sessão `B8B3CE52-378A-4E0B-AF9F-EA1E80D24B06` (semente 20261129, linha de base Python `5be1a1ff214444f2`): 5 de 6 acertos (83%), IC95 36%-100%, p = 0,1094, consistência entre repetições 50%, viés de lado nos controles 0%. Não distinguiu (α = 0,05), mas ficou perto do limite (5/6); se a Fase 4 ou outra mudança mexer no render, repetir esta sessão com mais ensaios.
      - Hot & Sexy, sessão `F8B916E1-D694-454F-9CDC-5E7EAF77B3D1` (semente 20261130, linha de base Python `e1358f4eed6c4985`): 3 de 6 acertos (50%), IC95 12%-88%, p = 0,6562, consistência 100%, viés de lado 0,5. Não distinguiu.
    - _Requirements: 44.1, 48.3_

- [x] 17. Checkpoint da Fase 3
  - Critério de saída: na música sintética e em todos os planos de teste, MIDI com bytes iguais, marcos e comprimentos iguais, LUFS por seção e por bus dentro de 0,2 LU e problemas da crítica iguais; Propriedades 13, 14, 17 e 18 passam; ABX sem distinção nas duas músicas reais, incluindo os planos de 27/11
  - Garantir que todos os testes passam e perguntar ao usuário se surgirem dúvidas
  - Fechado em 2026-11-29: paridade, MIDI, marcos, LUFS (maior diferença 2,6e-6 LU) e crítica iguais nos 8 planos sintéticos e nos 2 jobs reais de 27/11; Propriedades 13, 14, 17 e 18 passam; ABX sem distinção nas duas músicas (16.5: Guess 5/6, p = 0,1094, perto do limite; Hot & Sexy 3/6, p = 0,6562)
  - _Requirements: 48.3_

### Fase 4: análise nativa

- [x] 18. Fase 4 · Portas do librosa restantes
  - [x] 18.1 Batidas e andamento (`Sources/RemixMotor/librosa/beat.*`)
    - `beat_track` (tempo por tempograma com prior log-normal, programação dinâmica e aparo) e `autocorrelate`; teste com BPM a até 0,1% e batidas iguais às da referência
    - _Requirements: 7.1_
  - [x] 18.2 CQT, croma e afinação (`Sources/RemixMotor/librosa/cqt.*`)
    - `vqt`, `cqt` e `chroma_cqt` (filtros, `sparsify_rows` com quantil 0,01 e decimação por oitava com soxr), `estimate_tuning`, `piptrack` e `pitch_tuning`; teste com erro relativo de até 1e-3 por quadro
    - _Requirements: 7.1_
  - [x] 18.3 MFCC e HPSS (`Sources/RemixMotor/librosa/espectral.*`)
    - `mfcc` (DCT-II ortonormal sobre o mel de 14.5) e `effects.harmonic` (HPSS com máscara suave e mediana de 31 pontos); teste com 1e-4 por quadro no MFCC e 1e-3 no HPSS
    - _Requirements: 7.1_

- [x] 19. Fase 4 · Análise nativa
  - [x] 19.1 Grade de compassos (`Sources/RemixMotor/analise/grade.*`)
    - Etapas "batidas" e "grade" do Algoritmo 7: BPM pelo compasso (75 a 185), teste de andamento estável, ataques, pente de semicolcheias e o "1", com o `Rastro` de diagnóstico
    - _Requirements: 7.1_
  - [x] 19.2 Features, energia, vocal e seções (`Sources/RemixMotor/analise/secoes.*`)
    - Croma e MFCC por compasso, energia em dB, presença vocal, segmentação por novidade (nitidez, limiar e deslocamentos) e rótulos A, B, …, Z, AA, AB
    - _Requirements: 7.1_
  - [x] 19.3 Baixo, acordes e tom (`Sources/RemixMotor/analise/harmonia.*`)
    - HPSS da base e dos acordes reaproveitado quando são o mesmo arquivo, notas do baixo (croma a partir de Mi1), acordes com `MARGEM_DA_TERCA` de 0,03 e tom por Krumhansl-Kessler; mensagens de `AnaliseError` iguais às do Python
    - _Requirements: 7.1, 7.5_
  - [x] 19.4 `rm_analisar` e `rm_harmonia_do_instrumental` (`Sources/RemixMotor/ponte/analise.cpp`, `Sources/RemixCore/Motor/MotorNativo+Analise.swift`)
    - Entrada convertida para 22.050 Hz mono, JSON do Modelo 1 igual byte a byte para a mesma entrada, ponto de cancelamento por etapa e HPSS do instrumental com margem 4 por canal; `MotorNativo.analisar` e `harmoniaDoInstrumental`
    - Acrescentar a análise à suíte da Propriedade 26 (tarefa 16.1)
    - _Requirements: 7.2, 7.5, 7.6, 28.4, 28.5_
  - [x] 19.5 Comparação em cascata (`Tests/RemixMotorTests/CascataDaAnaliseTests.swift`)
    - Compara o `Rastro` com as referências etapa por etapa e aponta a primeira que sai da tolerância; `empates.json` com música, compasso, etapa, valores e limiar, aceitando os dois resultados só nos casos registrados
    - Se uma divergência pedir mudança de limiar, parar e seguir o critério 47.5: entrada em `docs/decisoes-limiares.md`, reprocessamento de todas as referências, concordância igual ou maior e aprovação do usuário por audição
    - _Requirements: 7.3, 7.4, 47.3, 47.4, 47.5_
  - [x] 19.6 Teste de propriedade da análise (`Tests/RemixMotorTests/AnaliseTests.swift`)
    - **Property 19: Análise**
    - **Validates: Requirements 7.2, 7.3, 7.5**
  - [x] 19.7 Verificação cruzada opcional com o MusicUnderstanding (`Tests/RemixMotorTests/VerificacaoCruzadaTests.swift`)
    - Comparar BPM e inícios de compasso das músicas reais com o framework MusicUnderstanding do macOS 27, só como informação (D14)
    - _Requirements: 7.4_
  - [x] 19.8 Cache da análise (`Sources/RemixCore/Persistencia/CacheDeAnalise.swift`)
    - `assinaturaDaAnalise` ("nativo-v1" mais nome, tamanho, 64 KiB iniciais e 64 KiB finais de mix, vocal, base e harmonia) e `~/Library/Caches/RemixStudio/analises/<stem>_<assinatura>.json`, gravado em temporário e renomeado; análises do Python nunca reaproveitadas
    - _Requirements: 32.3, 34.6_
  - [x] 19.9 Render com a análise nativa e medição (`Tests/RemixMotorTests/ParidadeDoRenderTests.swift`, `MedicaoTests.swift`)
    - Rodar os testes de paridade de 16.2 com a análise nativa no lugar da do Python e estender `REMIX_AUDICAO` e `REMIX_MEDIR` à análise
    - _Requirements: 48.4, 52.1_
  - [x] 19.10 Preparar as sessões ABX da Fase 4
    - Render do Python contra o render nativo `v1` com análise nativa, nas duas músicas reais da Fase 3 e nos mesmos trechos
    - Preparadas em 2026-11-29 (`REMIX_AUDICAO=1 swift test --filter AudicaoTests/prepararAudicaoDaFase4`), resumo em `~/Library/Caches/RemixStudio/audicao/sessoes-fase4.json`: Guess `03FF9CE0-1DDA-4335-AB0F-7E464BCD9169` (semente 20261201, build 80–88 s, drop 88–104 s) e Hot & Sexy `D68449DA-D3D1-42D6-816D-23C8D1584D27` (semente 20261202, build 16–32 s, drop 32–48 s); 8 ensaios cada, nenhum respondido
    - _Requirements: 44.1, 48.4_
  - [x] 19.11 **Parada para o usuário:** sessões ABX da Fase 4
    - Mesmo procedimento de 16.5: o agente espera o usuário fazer as sessões, não simula resultado e anota o resumo trazido por ele
    - Resultado anotado em 2026-11-29 (resumo trazido pelo usuário; ids, sementes, linhas de base e acertos conferidos nos `sessao.json` de `~/Library/Application Support/RemixStudio/AB/`, 8 de 8 ensaios respondidos em cada; o agente não respondeu nenhum ensaio):
      - Guess, sessão `03FF9CE0-1DDA-4335-AB0F-7E464BCD9169` (semente 20261201, linha de base Python `5be1a1ff214444f2`): 3 de 6 acertos (50%), IC95 12%-88%, p = 0,6562, consistência entre repetições 0%, viés de lado nos controles 0%. Não distinguiu (α = 0,05).
      - Hot & Sexy, sessão `D68449DA-D3D1-42D6-816D-23C8D1584D27` (semente 20261202, linha de base Python `e1358f4eed6c4985`): 5 de 6 acertos (83%), IC95 36%-100%, p = 0,1094, consistência 50%, viés de lado 50%. Não distinguiu, mas ficou perto do limite (5/6), como Guess na Fase 3.
    - _Requirements: 44.1, 48.4_

- [x] 20. Checkpoint da Fase 4
  - Critério de saída: saídas discretas iguais na música sintética (Propriedade 19), metas de concordância nas músicas reais atingidas ou empates registrados, nenhum limiar mudado sem entrada em `docs/decisoes-limiares.md` e render com a análise nativa passando nos critérios da Fase 3, inclusive o ABX
  - Garantir que todos os testes passam e perguntar ao usuário se surgirem dúvidas
  - Fechado em 2026-11-29: Propriedade 19 passa nas três variantes sintéticas; metas de concordância atingidas em Guess e Hot & Sexy, com os empates em `Tests/Referencias/analise/empates.json`; nenhum limiar mudou; render com a análise nativa nos 8 planos sintéticos a até 2,6e-6 LU e, no pipeline, MIDI com os bytes do Python nos 6 estilos das regras; ABX sem distinção nas duas músicas (19.11: Guess 3/6, p = 0,6562; Hot & Sexy 5/6, p = 0,1094, perto do limite); suíte inteira verde (`.kiro/reports/fase5p2-relatorio.md`)
  - _Requirements: 48.4_

### Fase 5, parte 2: pipeline, telas e sessões reais

- [x] 21. Fase 5 (parte 2) · Jobs, pipeline e importação
  - [x] 21.1 Fila de jobs (`Sources/RemixCore/State/FilaDeJobs.swift`)
    - `AcaoDoJob`, `EstadoDoJob` (`naFila`, `executando`, `concluido`, `erro`, `cancelado`), `OpcoesDoJob` com os campos da paridade e `FilaDeJobs` no MainActor, com um job do motor por vez e as faixas de progresso do Componente 6
    - _Requirements: 28.1, 28.2, 28.3_
  - [x] 21.2 Pipeline (`Sources/RemixCore/State/Pipeline.swift`)
    - Ações `completo`, `analisar`, `planejar`, `renderizar`, `separar` e `musicaDeTeste` com as regras de `_rodar_pipeline`: planejador automático, plano do editor, revisão só com LLM no mesmo job e relatório não ok, "Revisão automática ignorada (<erro>); mantido render inicial.", "O LLM não conseguiu gerar um plano válido:", carga condicional da harmonia e base e harmonia da análise
    - Samples convertidos para 44.100 Hz, plano validado antes do motor e sugestão de preview parcial quando a estimativa de memória passa do limite; até a Fase 6, `separar` só aceita stems prontos e stems importados do Python
    - Teste de integração com a música sintética: regras nos 6 estilos, render, crítica e MIDI contra as referências
    - _Requirements: 27.1, 27.2, 27.3, 27.4, 27.5, 27.6, 27.7, 51.1, 53.6_
  - [x] 21.3 Importação dos dados do Python (`Sources/RemixCore/Persistencia/ImportacaoPython.swift`)
    - Copiar `.stems/htdemucs/*`, criar um projeto por sessão de `.stems/gui/sessoes` com música, trazer os `plano.json` como versões "importado" e os `remix.wav` como renders "Python (linha de base)"; `5be1a1ff214444f2` no projeto de "Guess" e `e1358f4eed6c4985` no de "Hot & Sexy"
    - Para job sem música, comparar um trecho do render salvo com um render curto do plano em cada candidata e pedir confirmação; listar o que foi pulado, com o motivo
    - Feito em 2026-11-29: a mesma música em duas sessões (mesma chave de cache) vira um projeto só, porque a sessão `c62c221ec34e48c2` tem "Guess" e "Hot & Sexy" e as duas músicas também têm sessões próprias; a importação real não foi rodada (é do usuário, em Ajustes ▸ Armazenamento)
    - _Requirements: 34.1, 34.2, 34.3, 34.4, 34.5, 34.6_

- [x] 22. Fase 5 (parte 2) · Telas do app
  - [x] 22.1 Janela principal e store (`Sources/RemixStudio/Views/Shell/`, `Sources/RemixStudio/State/EstudioStore.swift`)
    - `NavigationSplitView` com a lista de projetos, "Novo projeto", "Música de teste" (projeto com mix e 4 stems) e menu de contexto (renomear, revelar no Finder e apagar com confirmação)
    - `EstudioStore` `@Observable` como único caminho entre as views e o `Pipeline`, a `FilaDeJobs`, o player e a persistência
    - _Requirements: 3.6, 16.1, 29.1_
  - [x] 22.2 Coluna de configuração (`Sources/RemixStudio/Views/Fonte/`, `Views/Direcao/`)
    - Fonte: música por arrastar ou Arquivo ▸ Abrir música… (⌘O), copiada para o projeto; stems prontos com `vocals.wav` obrigatório e "Falta …/vocals.wav (drums.wav é opcional)"; kit de bateria; separação; "Recalcular análise"
    - Direção (6 chips com os textos da GUI, pedido e prompt extra), Planejador (Automático, Gemini ou Regras; estilo e BPM; modelo e só os níveis aceitos) e Saída (preview parcial, loop de crítica, exportar MIDI ligado por padrão e exportar stems)
    - _Requirements: 18.8, 26.2, 29.1, 29.2, 29.3, 29.4, 29.6_
  - [x] 22.3 Progresso e player (`Sources/RemixStudio/Views/Player/`, `Sources/RemixCore/Audio/Player.swift`)
    - Painel de progresso com etapa, porcentagem, log e Cancelar; dois `AVAudioPlayer` (remix e original) que trocam mantendo a posição; forma de onda por vDSP sobre o buffer do motor, com os marcos do render; justificativa do plano
    - _Requirements: 28.2, 30.1, 30.2, 51.3_
  - [x] 22.4 Painéis de análise e crítica (`Sources/RemixStudio/Views/Analise/`, `Views/Critica/`)
    - BPM, tom com Camelot, compassos, duração, stems disponíveis e timeline de seções; situação, LUFS integrado e alvo, pico, problemas, tabela por seção e "Copiar relatório como texto"
    - _Requirements: 14.5, 29.6_
  - [x] 22.5 Painel do plano (`Sources/RemixStudio/Views/Plano/`)
    - Timeline clicável que monta o preview parcial, editor JSON com Formatar, Validar e "Aplicar e renderizar" ("JSON do plano inválido: <motivo> (linha L, coluna C)" com o cursor posicionado e os erros de validação em lista), avisos, histórico de versões e Importar plano JSON validado e salvo como "importado"
    - _Requirements: 23.3, 29.5_
  - [x] 22.6 Barra de ferramentas, menu Remix e exportação (`Sources/RemixStudio/Views/Shell/Comandos.swift`)
    - Gerar remix completo (⌘R), Só analisar, Só planejar, Renderizar (⌘⇧R), Cancelar (⌘.) e Exportar (remix WAV, MIDI, plano JSON e stems do remix numa pasta) por `NSSavePanel`
    - _Requirements: 27.1, 29.6_
  - [x] 22.7 Ajustes de Gemini e de armazenamento (`Sources/RemixStudio/Views/Ajustes/`)
    - Gemini: definir, substituir, remover, importar de `.env` (e sugerir apagar o `.env` depois), testar com `GET /v1beta/models`, modelo e raciocínio padrão, e "Configure a chave do Gemini em Ajustes ▸ Gemini (crie em https://aistudio.google.com/app/api-keys)" quando faltar a chave
    - Armazenamento: pastas, tamanho dos caches, limpar caches e importar os dados do remix-llm em Python, com confirmação
    - _Requirements: 31.1, 31.3, 33.3, 33.5, 50.4_

- [x] 23. Fase 5 (parte 2) · Sessões reais com o Gemini
  - [x] 23.1 Teste de integração com o Gemini real (`Tests/RemixCoreTests/GeminiRealTests.swift`)
    - Atrás de `REMIX_TESTE_GEMINI=1`, desligado por padrão: uma sessão de `planejar` e uma de `revisar` em `gemini-4-hydrogen` e em `gemini-3.8-flash`, e uma chamada ao `gemini-3.7-flash`, conferindo só que o plano final é válido
    - _Requirements: 24.1, 25.2, 48.5_
  - [x] 23.2 **Parada para o usuário:** chave do Gemini no Keychain
    - O usuário define a chave em Ajustes ▸ Gemini ou importa do `.env`; o agente não lê, não copia e não exibe o valor
    - Feito em 2026-11-29 pelo usuário: a chave está no Keychain, item `RemixStudio.Gemini`; a 23.3 leu a chave de lá sem `GEMINI_API_KEY` nem `GOOGLE_API_KEY` no ambiente, e nenhum agente leu, copiou ou exibiu o valor
    - _Requirements: 33.1, 33.3_
  - [x] 23.3 **Parada para o usuário:** sessões reais com o Gemini
    - O agente avisa que a execução custa dinheiro e só roda `REMIX_TESTE_GEMINI=1 swift test --filter GeminiRealTests` com autorização explícita; o usuário também pode rodar e trazer a saída
    - Registrar no checkpoint os modelos que geraram plano válido, se a revisão funcionou e se o `gemini-3.7-flash` respondeu pela Interactions API
    - Feito em 2026-11-29: uma execução, autorizada pelo usuário às 15:40, no commit `8dc1496` (worktree `/Users/thiagosouza/remix-llm-gemini`); 2 testes passaram em 226,2 s, com 15 chamadas e 147.943 tokens; os resultados estão no texto do checkpoint 24 e em `.kiro/reports/gemini-real-23-3.md`
    - _Requirements: 25.2, 48.5_
  - [x] 23.4 Decisão sobre o `gemini-3.7-flash` (`Sources/RemixCore/API/`)
    - Se o modelo respondeu em 23.3, registrar isso no catálogo
    - Se não respondeu, perguntar ao usuário entre implementar o `TransporteGenerateContent` só para ele (corpo do Componente 5, mesmas regras, Propriedade 21 rodando também nesse transporte) e tirá-lo do catálogo; executar a escolha e registrá-la no catálogo
    - Em espera (2026-11-29): depende do resultado de 23.3. O teste `GeminiRealTests.gemini37Flash` já imprime "GEMINI REAL gemini-3.7-flash …" com a resposta ou o erro da Interactions API
    - Feito em 2026-11-29: o modelo respondeu na 23.3 pela Interactions API com plano válido (commit `8dc1496`, `.kiro/reports/gemini-real-23-3.md`). A entrada dele no catálogo (`Sources/RemixCore/API/ModelosGemini.swift`) já tinha `transporte: .interactions` e ganhou o registro com a data, o commit e o relatório. O `TransporteGenerateContent` não entra. Sem lógica nova, sem teste novo: o `CatalogoGeminiTests.tabelaDoCatalogo` já confere `.interactions` em toda linha
    - _Requirements: 24.4, 25.8_

- [x] 24. Checkpoint da Fase 5
  - Critério de saída: toda linha do inventário de capacidades implementada (a separação nativa fica disponível na Fase 6); paridade exata em validação, regras, schema, resumo, prompts e crítica (Propriedades 3, 4, 5, 11 e 24); plano válido numa sessão real em `gemini-4-hydrogen` e em `gemini-3.8-flash`, revisão funcionando, decisão do `gemini-3.7-flash` registrada e estatística do ABX passando (Propriedade 34)
  - Garantir que todos os testes passam e perguntar ao usuário se surgirem dúvidas
  - Fechado em 2026-11-29. Inventário: as 30 linhas do Componente 7 têm código, e a tabela com o código e o teste de cada uma está em `.kiro/reports/fase5-fecho-e-q1-motor.md` ("funciona" é da 27.3). Sessões reais (23.3, `.kiro/reports/gemini-real-23-3.md`): plano válido em `gemini-4-hydrogen` e em `gemini-3.8-flash`, no `planejar` e no `revisar`, com a revisão funcionando nos dois; o `gemini-3.7-flash` respondeu pela Interactions API com plano válido e fica no catálogo com ela (23.4); 15 chamadas e 147.943 tokens. Suíte inteira verde no commit `c13f459`, rodada sozinha antes de qualquer código da Q1 (`swift test --disable-sandbox`, das 17:33 às 17:45, log em `.build/tmp/r5a_suite24.log`): 190 testes em 48 suítes no motor (536,7 s) e 162 em 33 no núcleo (169,2 s), nenhum `✘`, com as Propriedades 3, 4, 5, 11, 24 e 34; pulados por variável de ambiente: 12 testes em 5 suítes (`REMIX_AUDICAO`, `REMIX_TESTE_GEMINI`, `REMIX_MEDIR` e duas de `REMIX_TESTES_LENTOS`)
  - _Requirements: 48.5_

### Fase 6: separação com demucs.cpp

- [ ] 25. Fase 6 · Separação com demucs.cpp
  - [x] 25.1 Patches locais no demucs.cpp (`Vendor/demucs.cpp-4edae49/`, `Vendor/VENDOR.md`)
    - Semente fixa para o deslocamento `rand() % max_shift` do `shift_inference` e cancelamento por exceção lançada do callback de progresso, os dois registrados no `VENDOR.md`
    - Feito em 2026-11-29: patch 1 nas duas `shift_inference` (`std::mt19937` local com a semente padrão: deslocamento fixo de 8.912 amostras); o teste de determinismo reprovou antes do patch e passou depois. Patch 2 sem linha de código: o `src/` não tem `catch` nem `noexcept` no caminho, e a exceção do callback volta pela thread do segmento (`CancelamentoTests.separar`)
    - _Requirements: 18.2_
  - [x] 25.2 Separação no motor (`Sources/RemixMotor/separacao/`, `ponte/separacao.cpp`, `Sources/RemixCore/Motor/MotorNativo+Separacao.swift`)
    - Pesos carregados e validados, inferência segmentada em paralelo como o `threaded_inference.hpp`, junção sobreposta em ordem fixa, progresso por segmento e cancelamento; `rm_separar` com drums, bass, other e vocals no tamanho e na taxa do mix
    - Acrescentar a separação à suíte da Propriedade 26 (tarefa 16.1)
    - Feito em 2026-11-29: `rm_separar` ganhou `opcoes_json` (`{"segmentos", "blas_multithread"}`, ABI 2); 1 segmento chama o `demucs_inference` na música inteira, como `cli-apps/demucs.cpp`; N > 1 segue o `threaded_inference.hpp`, cada segmento numa thread com pilha de 64 MB e QoS do motor; silêncio dá stems de zero (o `src/` dividiria por zero)
    - _Requirements: 18.3, 18.7, 28.4, 28.5_
  - [x] 25.3 Gerenciador de pesos (`Sources/RemixCore/Audio/GerenciadorDePesos.swift`)
    - `PesoDoModelo` com tamanho e SHA-256 fixados, situação (ausente, verificado ou corrompido), download por `URLSession` para um temporário, SHA-256 por CryptoKit em blocos de 1 MiB e mudança para `Modelos/` só depois de verificado; temporário apagado em qualquer falha
    - Mensagens do Error Scenario 4; arquivo local aceito se tiver o hash fixado ou um hash registrado no `VENDOR.md`
    - Feito em 2026-11-29: download testado só por `URLProtocol` (`GerenciadorDePesosTests`); a tabela "Hashes aceitos" do `VENDOR.md` é conferida contra o código
    - _Requirements: 18.5, 18.6_
  - [x] 25.4 Separadores e stems (`Sources/RemixCore/Audio/Separador.swift`, `Sources/RemixCore/State/Pipeline.swift`)
    - Protocolo `Separador`, separador nativo (conversão para 44.100 Hz estéreo e stems em float32 em `htdemucs-cpp/<chave>/`), `PastaDeStems`, `Stems` e "Separar de novo"; stems prontos com `instrumental.wav` e harmonia por HPSS cobrem o caso do UVR
    - Ação `separar` nativa no pipeline, com a confirmação "Baixar os pesos do htdemucs, 84 MB, do Hugging Face?" antes do primeiro download
    - Feito em 2026-11-29: a pergunta aparece antes de enfileirar (`EstudioStore.pedidoDosPesos`); o pipeline também recusa baixar sem `permitirDownloadDosPesos`; "Separar de novo" fica em Fonte ▸ Separação
    - _Requirements: 17.1, 18.1, 18.4, 18.7, 18.9, 32.4_
  - [x] 25.5 Ajustes ▸ Separação (`Sources/RemixStudio/Views/Ajustes/Separacao.swift`)
    - Situação dos pesos, baixar, verificar, apagar, apontar um arquivo local e número de threads
    - Feito em 2026-11-29: conferido pelo build; a tela não tem teste de unidade (a lógica é do `GerenciadorDePesos`, testado)
    - _Requirements: 31.2_
  - [x] 25.6 Testes de separação (`Tests/RemixMotorTests/SeparacaoTests.swift`)
    - Atrás de `REMIX_TESTES_LENTOS=1` e com os pesos presentes (os de 2.10, se o hash conferir): música sintética e duas músicas reais com SNR contra os stems do Python acima da meta calibrada e registrada no manifesto, e os mesmos stems em duas execuções
    - Feito em 2026-11-29: metas em `tolerancias_definitivas.primitivas.separacao` (SNR simples e com ganho de mínimos quadrados, porque o Python reescalou os stems que passavam de 0 dBFS); sintética em duas execuções com 0 amostras diferentes (`.kiro/reports/fase6-relatorio.md`)
    - _Requirements: 18.3, 48.6_
  - [x] 25.7 Medição e funcionamento offline (`Tests/RemixMotorTests/MedicaoTests.swift`)
    - Tempo e memória da separação com 1, 2, 4 e 8 segmentos e com as threads do BLAS ajustadas (R5), registrados sem asserção
    - Pipeline completo sem rede depois que os pesos existem
    - Feito em 2026-11-29: 60 s de Guess, de 1,57 s (8 segmentos) a 5,74 s (1 segmento, BLAS de uma thread) por segundo de música, com pico de 3,9 a 13,6 GB; padrão de 1 segmento com o BLAS multithread (2,0 s/s, 4,2 GB). Pipeline completo de 40 s sem nenhuma requisição de rede
    - _Requirements: 48.6, 52.1, 53.2_
  - [x] 25.8 Preparar as sessões ABX da Fase 6
    - Mesmo plano, render nativo com stems do Python contra render nativo com stems nativos
    - Remix do Python (`remix.wav` dos jobs de 27/11) contra o `v1` inteiramente nativo (separação, análise e render) no mesmo plano, que é o item 6 do critério para apagar o Python
    - Feito em 2026-11-29, com a regra do usuário: os dois lados de cada sessão usam a cópia do plano sem "sirene" em nenhuma seção, e o lado do Python foi renderizado de novo com a `.venv` (`scripts/fase6_render_python_sem_sirene.py`). Sessões: Guess `68CB9DFE` (stems) e `70DED7C5` (completo); Hot & Sexy `43B585A4` (stems) e `3955B446` (completo); nenhum ensaio respondido
    - _Requirements: 44.1, 48.6, 50.2_
  - [~] 25.9 **Parada para o usuário:** sessões ABX da Fase 6
    - O agente espera o usuário fazer as sessões de 25.8, não simula resultado e anota o resumo trazido por ele
    - _Requirements: 48.6, 50.2_

- [~] 26. Checkpoint da Fase 6
  - Critério de saída: a música sintética e duas músicas reais separadas com SNR acima da meta calibrada, pipeline completo offline depois do download dos pesos, tempo e memória medidos e registrados, ABX sem distinção nas duas comparações de 25.8
  - Regra nova (achado A1, R5c, decisão do conductor): na sintética, `other` e `vocals` não têm meta de SNR, porque as antigas ficavam abaixo de 0 dB e um stem mudo passava (o motivo está em `nao_se_aplica` no manifesto). No lugar, em todas as músicas, nenhum stem abaixo da energia mínima (um degrau do PCM_16) e o mix contra a soma dos 4 stems acima da meta calibrada em Guess (`soma_dos_stems`)
  - Garantir que todos os testes passam e perguntar ao usuário se surgirem dúvidas
  - _Requirements: 48.6_

### Fase 7: remoção do Python

- [ ] 27. Fase 7 · Preparar a remoção
  - [x] 27.1 Tabela de rastreio dos 67 testes pytest (`macos/RemixStudio/Tests/RASTREIO-PYTEST.md`)
    - Para cada teste de `tests/test_*.py`, o teste Swift equivalente ou a justificativa escrita para não ter; escrever os testes Swift que faltarem
    - Feito em 2026-12-01 (R6a): 35 com teste Swift igual, 19 com teste novo (os 18 testes de `RastreioPytestTests`, `RastreioPytestMotorTests` e `SchemaTests`, com o nome do pytest no título), 8 só pela paridade com o Python (funções do C++ sem entrada de diagnóstico) e 5 que não se aplicam (CLI, servidor HTTP e SDK Antigravity). O porte de `test_analise_comecando_em_zero_alinha_todos_compassos` achou um abort no `segmentar` com 3 frases, corrigido em `9ed332f`
    - Trocar a fixture `remixer/web_ui.html` de `Tests/RemixCoreTests/EstudioTests.swift` por cópia em `.stems/referencias/` e fazer o teste falhar se ela faltar (B3 da revisão do fecho da R5)
      - Feito em 2026-12-01 (R6a): cópia em `.stems/referencias/gui/web_ui.html` com o SHA-256 no `manifesto.json` da pasta; o teste `chipsDaGUI` lê só dela e reprova sem a cópia ou com outro hash. Num clone sem `.stems/referencias/`, não roda, como as outras suítes de referências locais
    - _Requirements: 50.2_
  - [x] 27.2 Conferência do critério para apagar o Python
    - Conferir os checkpoints 3, 8, 12, 17, 20, 24 e 26, a tabela de 27.1, as referências locais em `.stems/referencias/` e os pesos com hash, a tag `python-referencia` no commit com o Python e as fixtures, as sessões ABX aprovadas (16.5, 19.11 e 25.9) e a linha de base de qualidade em `.stems/referencias/qualidade/`
    - Conferir também as cópias dos planos sem "sirene" e dos renders do Python deles (`plano_sem_sirene.json` e `python_sem_sirene.wav` de "Guess" e de "Hot & Sexy", da 25.8) em `.stems/referencias/qualidade/sem-sirene-2026-11-29/`, com o `manifesto.json` de SHA-256, e a pasta das sessões A/B `~/Library/Application Support/RemixStudio/AB/`; depois da Fase 7, esses renders não podem ser refeitos
    - Relatar ao usuário o que falta; nenhuma remoção começa com item pendente
    - Feito em 2026-12-01 (Fase 7, só leitura): checkpoints 3, 8, 12, 17, 20 e 24 `[x]`; a tabela da 27.1 tem os mesmos 67 nomes dos `def test_`; os 308 arquivos dos 6 manifestos de `.stems/referencias/` e os dois pesos (`Modelos/` e `.stems/referencias/pesos/`, `72b17c42…`, o hash fixado) conferem pelo SHA-256; a tag `python-referencia` aponta para `456e01b`, com `remixer/`, `tests/`, `scripts/captura/`, `Tests/Referencias/` e o `uv.lock` (só neste clone: o `origin` não tem tags); ABX da 16.5 e da 19.11 aprovados; os 4 arquivos sem sirene e a linha de base conferem; 11 sessões em `AB/`. Pendentes quando a remoção começou: 25.9 e 26 (as sessões de Guess `68CB9DFE` e `70DED7C5`, sem resposta), 27.3 e 27.4. O usuário autorizou remover o Python por completo mesmo assim (2026-12-01). Detalhes em `.kiro/reports/fase7-relatorio.md`
    - _Requirements: 50.2_
  - [~] 27.3 **Parada para o usuário:** conferência do inventário de capacidades
    - O usuário confere no app cada linha do inventário do Componente 7 e diz quais funcionam; o agente registra a resposta e trata o que falhar antes da remoção
    - Pendente (2026-12-01): é do usuário e espera a integração da UI do editor; a remoção do Python seguiu antes, com a autorização dele
    - _Requirements: 50.2_
  - [~] 27.4 **Parada para o usuário:** cópia de segurança
    - O usuário confirma que `.stems/referencias/` e os pesos ggml (baixados e gerados) têm cópia de segurança, por exemplo no Time Machine
    - A cópia inclui `.stems/referencias/qualidade/sem-sirene-2026-11-29/` (planos sem "sirene" e renders do Python deles) e a pasta das sessões A/B `~/Library/Application Support/RemixStudio/AB/`
    - Pulada pelo usuário em 2026-12-01: sem cópia. O que saiu do git volta pelos commits da Fase 7 (`.kiro/reports/fase7-relatorio.md`, "Como desfazer"); `.stems/`, os pesos e `AB/` não foram tocados
    - _Requirements: 50.2_

- [x] 28. Fase 7 · Remover o Python
  - [x] 28.1 **Parada para o usuário:** remover `remixer/`, `scripts/` e `tests/`
    - O agente lista o que será apagado, pede confirmação de cada pasta e só apaga depois do sim
    - Antes da remoção: a cópia de `scripts/captura/copiar_entradas_da_triagem.py` fica em `.stems/referencias/qualidade/entradas-2026-11-30/`, com o SHA-256 no `manifesto.json` da pasta, e o `EntradasDaTriagemTests` reprova sem ela (B7 da revisão do fecho da R5, feito em 2026-12-01 na R6a)
    - Feito em 2026-12-01: o usuário autorizou remover o Python por completo, direto, por pasta, com `git rm` e um commit local por pasta, sem cópia. Antes de cada pasta, o grep não achou uso de Python nem da pasta em `macos/` (`.build/tmp/fase7/prova-*.log`), e o `swift build` e os testes da área passaram. Commits `49af07c` (`remixer/`, 20 arquivos), `f514199` (`scripts/`, 22) e `9591767` (`tests/`, 7). Antes, `e0c0ac7` tirou de uma mensagem de teste o pedido de rodar `scripts/captura/copiar_entradas_da_triagem.py`
    - _Requirements: 50.3_
  - [x] 28.2 **Parada para o usuário:** remover `pyproject.toml`, `requirements.txt`, `uv.lock` e `remix_llm.egg-info/`
    - Mesma regra: lista, confirmação de cada item e só então a remoção
    - Feito em 2026-12-01: commit `31f7a11` (os 3 arquivos); `remix_llm.egg-info/` (não rastreado, 6 arquivos) foi para o Lixo
    - _Requirements: 50.3_
  - [x] 28.3 **Parada para o usuário:** remover `.venv/`, `.pytest_cache/`, `.ruff_cache/` e os `__pycache__/`
    - Mesma regra; `.stems/`, `exemplos/` e `.env` ficam fora da remoção
    - Feito em 2026-12-01: os 27.010 arquivos e links não rastreados (`.venv/` com 1,2 GB, os dois caches, os 5 `__pycache__/` e dois `.DS_Store` das pastas que saíram), listados antes no relatório, foram para `~/.Trash/remix-llm-python-2026-12-01/`, sem `rm -rf`; as pastas vazias saíram com `rmdir`
    - _Requirements: 50.3, 50.4_
  - [x] 28.4 **Parada para o usuário:** limpar a seção Python do `.gitignore`
    - O agente mostra o diff, mantém as regras de `.stems/`, de áudio, de segredos e do SwiftPM e só grava depois da confirmação
    - Feito em 2026-12-01: commit `cda4b33`, com o diff no relatório; ficaram as regras de `.stems/`, de áudio e modelos, de segredos e do SwiftPM, conferidas com `git check-ignore`
    - _Requirements: 50.3_
  - [x] 28.5 README reescrito em pt-BR (`README.md`)
    - O app, como construir e rodar (`swift build`, `swift test` e `swift run RemixStudio` em `macos/RemixStudio`), onde ficam projetos, caches e pesos, a tag `python-referencia` para recriar o ambiente antigo pelo `uv.lock`, as licenças (Rubber Band GPL, código portado do pedalboard GPL-3.0 e do JUCE AGPLv3, resultado GPL) e o uso pessoal sem App Sandbox nem hardened runtime
    - Feito em 2026-12-01: commit `cbe2edf`
    - _Requirements: 50.3, 54.1, 54.2_

- [x] 29. Checkpoint da Fase 7
  - `swift build` e `swift test` passam num clone limpo sem Python; nenhum arquivo do repositório depende de `remixer/` nem da `.venv`; `.stems/`, `exemplos/` e `.env` continuam intactos
  - Garantir que todos os testes passam e perguntar ao usuário se surgirem dúvidas
  - Fechado em 2026-12-01: `git clone` local do `cbe2edf` (1.332 arquivos rastreados, nenhum `.py`, sem `pyproject.toml`, `requirements.txt`, `uv.lock`, `.venv` nem `__pycache__`), com o `.stems/` do repositório por link para rodarem as mesmas suítes. `swift build` do zero em 35,5 s; `swift test --disable-sandbox` uma vez, das 14:47:00 às 15:00:20: motor com 233 testes em 59 suítes (575,0 s) e núcleo com 193 em 39 (206,0 s), 0 falhas, 17 pulados, todos das 6 suítes ligadas por variável. Em `macos/`, o grep não acha uso de Python, de `remixer/`, `scripts/`, `tests/` nem da `.venv`: sobram menções de procedência em comentários, títulos de teste e no manifesto. `.stems/` (337 arquivos), a pasta do app (167) e `exemplos/` (7) têm os mesmos SHA-256 de antes, e o `.env` o mesmo tamanho, data e inode. Seguem abertos 25.9 e 26 (Guess), 27.3 e 27.4 (`.kiro/reports/fase7-relatorio.md`)
  - _Requirements: 50.3, 50.4_

### Q1: métricas v2 e linha de base A/B

- [x] 30. Q1 · Métricas v2 e detalhes da análise
  - [x] 30.1 Loudness v2 (`Sources/RemixMotor/metricas/v2/loudness.*`)
    - Momentary de 0,4 s e Short-term de 3 s, sem gate e com o filtro K da porta do pyloudnorm; true peak sobreamostrado só nas métricas v2 (o perfil v1 continua com o true peak só no limiter); LRA pela EBU Tech 3342, `null` com menos de 1 minuto; PLR
    - Feito em 2026-11-29: os métodos da triagem (`m1_remixes.py`): janelas a cada 0,1 s, true peak pelo `resample_poly(x, 4, 1)` do SciPy (FIR de 81 coeficientes, Kaiser 5), que dá o mesmo número do SciPy 1.17.1 num seno em fs/4, e o maior entre ele e o pico de amostra; PLR = true peak − integrado. Testes em `MetricasV2Tests` (Propriedade 35: estacionário, ganho, true peak, LRA, PLR, silêncio, mono e estéreo, clipping)
    - _Requirements: 35.1, 35.3_
  - [x] 30.2 Métricas v2 de render (`Sources/RemixMotor/metricas/v2/render.*`, `efeitos/limiter.*`)
    - Redução de ganho do limiter por uma instrumentação que não muda a saída do v1; dono do grave (kick e 808 juntos por janela de 10 ms, soma menos 808 abaixo de 120 Hz e parcela do grave no pico); voz contra o resto em 1,6–4 kHz por compasso; queda nas emendas a ±6 ms; ataques da voz contra a grade; choque por compasso; impacto do drop (Δ Momentary, Δ grave e Δ fluxo espectral)
    - Os testes de paridade de 16.2 continuam passando sem mudança
    - Feito em 2026-11-29: a instrumentação ficou no master (`render/master.*`, `CapturaDoMaster`): uma cópia da entrada do primeiro limiter e o ganho da segunda passada, sem mexer no `efeitos/limiter.*`; o master sai com os mesmos bits com e sem `"v2"`. A redução de ganho soma de volta a compensação da segunda passada, para medir só o limiter (sempre >= 0). Emendas, bandas e impacto seguem `m6` e `m1`; o fluxo espectral relativo, os ataques da voz (onset do librosa contra as semicolcheias com swing) e o choque por compasso (croma da voz contra o do baixo, sintes e chops, fração em meio tom) são definições da Q1, sem número da triagem. Paridade da 16.2 sem mudança e verde
    - _Requirements: 35.1, 35.5_
  - [x] 30.3 `rm_medir_audio` completo e métricas v2 no render (`Sources/RemixMotor/ponte/medicao.cpp`, `ponte/render.cpp`, `Sources/RemixCore/Motor/MotorNativo+Medicao.swift`)
    - Opções `secoes`, `grade` e lista de métricas; `"metricas": "v2"` no `opcoes_render.json` gera o `metricas-v2.json` do Modelo 8 sem tocar nas métricas v1 do `render.json`; `MotorNativo.medir` com `OpcoesDeMedicao` e `MetricasV2`
    - Entrar na suíte da Propriedade 26 (`Tests/RemixMotorTests/CancelamentoTests.swift`), com uma entrada longa; `"metricas"` aceita só `true`, `false` e `"v2"`, com um teste para cada, e `true` e `false` fazem o mesmo que antes
    - Feito em 2026-11-29 (ABI 3): `rm_medir_audio` devolve o Modelo 8 (`{"versao", "global", "secoes"}`) e o render ganhou `rm_render_metricas_v2`; com `true` e com `"v2"`, o `render.json` sai igual byte a byte e o master igual bit a bit; `"v3"`, `1`, `null`, `"v1"` e `{}` dão `RM_ERRO_ENTRADA` (o único chamador, `MotorNativo+Render.swift`, só mandava booleanos). Na Propriedade 26: a medição do remix.wav inteiro de "Guess" e o render inteiro do job de "Guess" com `"v2"`, os dois com pelo menos 3 cancelamentos em 6
    - _Requirements: 35.1, 35.5_
  - [x] 30.4 Teste de propriedade das métricas v2 (`Tests/RemixMotorTests/MetricasV2Tests.swift`)
    - **Property 35: Métricas v2 coerentes**
    - A parte da triagem roda com `.enabled(if:)` sobre `.stems/referencias/qualidade/`; as diferenças de implementação (filtros e janelas) são medidas antes de fixar e registrar as tolerâncias da Q1
    - Feito em 2026-11-29: a parte geral em `MetricasV2Tests` e a da triagem em `MetricasV2TriagemTests`, com as entradas da triagem: m1 nos dois remix.wav, m7 no render curto nativo (stems do Demucs do Python e a análise da triagem) e m6 nos WAV do esticamento. A única diferença de método medida foi a compensação da segunda passada do master no render curto (1,02 dB em "Guess" e 0,90 dB em "Hot & Sexy"), que a triagem deixou dentro da redução de ganho; o teste a tira para comparar. As 5 tolerâncias (`metricas_v2_triagem_*` no manifesto) foram calibradas em "Guess" e confirmadas em "Hot & Sexy", com o erro dos dois no mesmo nível do arredondamento da triagem
    - **Validates: Requirements 35.2, 35.7**
  - [x] 30.5 Detalhes da análise (`Sources/RemixMotor/analise/detalhes.*`, `ponte/detalhes.cpp`, `Sources/RemixCore/Motor/MotorNativo+Detalhes.swift`)
    - `rm_detalhar_analise` com o Modelo 8: tom com 3 candidatos, margem e classes fortes da harmonia e da voz; afinação de referência; blocos de grade de 8 compassos com atraso e contraste; força do grave por tempo; frases e pausas da voz de pelo menos 120 ms em `[compasso, tempo]`; baixo por compasso com segundo estimador e confiança
    - Cache em `~/Library/Caches/RemixStudio/detalhes/` com a assinatura da análise; o JSON e o cache da análise v1 não mudam
    - Teste com "Guess" e "Hot & Sexy" contra os números da triagem (margem do tom de 0,006 em "Guess" e trava perdida nos compassos 80–97 de "Hot & Sexy")
    - Entrar na suíte da Propriedade 26 (`Tests/RemixMotorTests/CancelamentoTests.swift`), com uma música real inteira, e conferir que o cache de `detalhes/` fica intacto ou completo depois de cancelar
    - Feito em 2026-11-29: `analise/detalhes.*` segue `m2`, `m2b`, `m4` e `m5`; as frases e pausas usam o envelope de 10 ms e o limiar de -24 dB do detector de pausas do render. `RMEntradaAnalise` ganhou `bateria` (ABI 3), que só os detalhes leem. Cache em `Persistencia/CacheDeDetalhes.swift`. Com as entradas da triagem, a margem do tom de "Guess" dá 0,006, a trava de "Hot & Sexy" cai nos compassos 80–97 (contraste abaixo de 2) e o baixo do pYIN bate em 40 de 40 e 48 de 48 compassos; as 5 tolerâncias (`detalhes_triagem_*` no manifesto) foram calibradas em "Guess" e confirmadas em "Hot & Sexy"
    - _Requirements: 35.4_
  - [x] 30.6 Limiares iniciais (`Sources/RemixCore/Recursos/Skills/limiares.json`, `Sources/RemixCore/Qualidade/Limiares.swift`)
    - Cada número calibrável com origem e data; os portões suaves começam pela distribuição medida nos renders da linha de base; leitor `Limiares` no Swift
    - Feito em 2026-11-30, depois dos renders v1 da linha de base (as 4 músicas, com "v2"): `limiares.json` com 9 limiares do tipo "motor" (os números do C++ que o detalhar e as métricas v2 usam, agora numa definição só em `comum/calibraveis.hpp`; `rm_diagnostico("limiares_do_motor")` devolve o que o motor usa e um teste liga cada um ao JSON, nos dois sentidos) e 8 portões suaves (impacto do drop, build contra drop, SMR mínimo e fração, grave kick+808, choque, queda nas emendas e atraso da grade). Cada portão suave é o P10 ou o P90 da distribuição de "Guess" (calibração), com as outras 3 músicas confirmando ou não (o limiar marca no máximo 30% dos itens delas) e a distribuição de cada uma guardada. Todos ficam "a validar": só valem depois da escuta da 31.5. Os dados são os `metricas-v2.json` e `detalhes.json` copiados com SHA-256 para `.stems/referencias/qualidade/linha-de-base-v1-2026-11-30/`, e um teste recalcula os valores deles (`LimiaresTests`, `PortoesSuaves`)
    - Os números do C++ que ficam fora do JSON são definições de método dos scripts da triagem (janelas, hops, tamanhos de FFT, tabela de bandas, faixa do pYIN, o bloco de 8 compassos, o piso de 1e-12), não limiares
    - _Requirements: 45.1, 49.2_

- [ ] 31. Q1 · Diagnóstico e linha de base A/B
  - [x] 31.1 Painel Diagnóstico (`Sources/RemixStudio/Views/Diagnostico/`)
    - Métricas v2 por seção e por compasso sobre a forma de onda; as áreas de lint, verificador, skills e orçamento ficam vazias até a Q2 e a Q4
    - Feito em 2026-11-30: o render do pipeline pede `"v2"` e grava o `metricas-v2.json` ao lado do `render.json` (Propriedade 25 testada em `PipelineTests`); `DiagnosticoDoRender` (RemixCore, com teste) vira a tabela por seção e os pontos por compasso, e `DiagnosticoView` desenha o SMR da voz e o choque sobre a forma de onda, com as 4 áreas pendentes marcadas "vazio até a Q2/Q4". A tela compila mas não foi aberta nem vista por ninguém: não há teste de interface
    - _Requirements: 35.6_
  - [x] 31.2 Preparo do A/B como job (`Sources/RemixCore/State/FilaDeJobs.swift`, `Sources/RemixCore/Qualidade/AB/PreparoAB.swift`)
    - `AcaoDoJob.prepararAB` e `PedidoDeSessaoAB`: renderiza pelo `MotorNativo`, um por vez, as versões que faltam (perfil, flags e versão do plano), mede e iguala; com planos diferentes, trechos do mesmo papel (último build e começo do drop, break) e da mesma duração
    - Feito em 2026-11-30, só com versões de plano no perfil v1 (as flags e o perfil v2 entram na Q2): `OpcoesDoJob.pedidoAB` (`PedidoDeVersoesAB`: por música, a versão de base e a candidata) e `OpcoesDoJob.versaoDoPlano` (renderizar uma versão que não é a atual); o job reaproveita o render completo em v1 que o projeto já tem e renderiza só o que falta; `TrechosDeVersoesAB` escolhe o último build (até 2 compassos) e o começo do drop (até 8), ou o break sem drop, com a mesma duração nos dois lados mesmo com BPMs diferentes; `OrigemAB.plano` leva o rótulo do plano, porque a mesma origem v1 dos dois lados reprovava no `PreparoAB.validar` (`Qualidade/AB/VersoesAB.swift`, `PreparoDeVersoesABTests`)
    - _Requirements: 28.1, 44.2_
  - [x] 31.3 Planos de linha de base das quatro músicas
    - "Guess" e "Hot & Sexy" usam os planos de 27/11; "Danceteria" e "I'm your girl right" ainda não têm plano
    - Perguntar ao usuário se esses dois planos saem das regras ou do Gemini clássico; com Gemini, a sessão só roda com a autorização dele, porque custa dinheiro; fixar cada plano como versão do projeto
    - Feito em 2026-11-30 (R5b), no armazém do app: 4 projetos (`ImportacaoPython` com os jobs de 27/11 de "Guess" e "Hot & Sexy"; os outros dois pelo mesmo `criar` e `importarMusica`), "Danceteria" e "I'm your girl right" separadas e analisadas pelo motor nativo com os pesos do app, sem baixar nada. O usuário escolheu as regras, sem Gemini: o plano é `house` a 124 BPM (o padrão), registrado como `regras house 124 BPM`; nenhum plano das regras (house e big_room) tem sirene. Em "Guess" e "Hot & Sexy" a versão que vai à escuta é a cópia do plano do Python sem sirene de `qualidade/sem-sirene-2026-11-29/`. Os passos são `LinhaDeBaseQ1Tests` (`REMIX_Q1_PARTE2=1`, fora da suíte normal); o relatório `q1-parte2-relatorio.md` lista o que foi criado e como desfazer
    - _Requirements: 44.7_
  - [x] 31.4 Preparar as sessões da linha de base
    - ABX dos dois remixes de 27/11 contra o `v1` nativo dos mesmos planos; se a sessão de 25.8 já fez essa comparação com o `v1` inteiramente nativo, reaproveitá-la
    - Primeira sessão de preferência com notas por sintoma sobre os renders atuais; o design não define contra o que eles são comparados, então perguntar ao usuário o par antes de preparar
    - Feito em 2026-11-30 (R5b). ABX: reaproveitadas as sessões "completo" da 25.8 (`70DED7C5` de "Guess" e `3955B446` de "Hot & Sexy"). A diferença para o texto acima: elas comparam o render do Python refeito sem sirene contra o `v1` todo nativo (análise e separação nativas), e não o `remix.wav` de 27/11, que tem sirene; os dois lados sem sirene, por regra do usuário. Só cobrem as duas músicas com job em `.stems/gui`; "Danceteria" e "I'm your girl right" não têm render do Python, então não têm ABX da linha de base. Nenhuma sessão repetida do mesmo par foi criada. Preferência: a proposta (para aceitar ou trocar na 31.5) é as regras `house` a 124 BPM contra as regras `big_room` a 124 BPM nas 4 músicas, sem custo, perfil v1, sem sirene; preparada como a sessão `3313CB83` (semente 20261130, 3 repetições e 2 controles, 14 ensaios) pelo job `prepararAB`
    - _Requirements: 44.1, 49.2_
  - [~] 31.5 **Parada para o usuário:** sessões da linha de base
    - O usuário faz as sessões de 31.4 e revisa o ranking de sintomas da linha de base; o agente não simula respostas e registra o resumo trazido por ele
    - _Requirements: 49.2_

- [~] 32. Checkpoint da Q1
  - Critério de saída: métricas nativas reproduzindo a triagem dentro das tolerâncias registradas (Propriedade 35), ABX da linha de base aprovado, limiares iniciais dos portões suaves registrados com a distribuição medida e ranking de sintomas revisado pelo usuário; as fases Q seguintes só começam com a etapa correspondente em paridade
  - Garantir que todos os testes passam e perguntar ao usuário se surgirem dúvidas
  - _Requirements: 49.1, 49.2_

### Q2: motor v2 de grave, mix e master

> **Perfil único** (decisão do usuário em 01/12/2026, R9): o app não tem público, então o perfil `v1` saiu do motor, do Swift, do `projeto.json` e da interface; não há mais campo `perfil` nem seletor v1/v2, só a lista de flags. A linha de base do A/B de cada flag é o render sem flags, e a Propriedade 27, renomeada, prende esse render às impressões do render de antes da Q2 (commit `9c6096b`). As tarefas 33.1 a 33.4 abaixo foram feitas com os dois perfis (R8) e ajustadas na R9; as notas de cada uma dizem o que mudou. Projetos, versões e renders gravados com `"perfil": "v1"` abrem sem migração. O formato 2 do plano (33.5) é o formato padrão: um plano sem `formato` é lido como formato 2. Relatório: `.kiro/reports/q2-r9-relatorio.md`.

- [x] 33. Q2 · Perfis, flags, formato 2 e verificador
  - [x] 33.1 Perfis e flags no motor (`Sources/RemixMotor/render/flags/`, `ponte/render.cpp`)
    - `perfil`, `flags` e `metricas` no `opcoes_json`; com `perfil: "v1"`, a lista de flags é ignorada; flag desconhecida devolve `RM_ERRO_ENTRADA`; `render.json` com o perfil e as `flags_efetivas`
    - Desvios em funções separadas, chamadas só no v2; catálogo de flags com registro por arquivo; flag sem pré-requisito desligada com o aviso "Flag <id> ignorada: <motivo>."
    - Feito em 2026-12-01 (R8, ABI 4): `render/flags/flags.hpp`, `catalogo.cpp` (registro explícito: cada flag é um `render/flags/<flag>.cpp` com os desvios e um `registrar_<flag>`, mais uma linha na lista) e `resolucao.cpp` (`flags::resolver`). O catálogo nasce vazio; a primeira flag é a F-GRAVE-DUCK (34.1). `perfil` aceita só "v1" e "v2", e `flags` só uma lista de textos. Flag fora do catálogo é `RM_ERRO_ENTRADA` também no v1 e sem perfil, porque "nunca ignorada em silêncio" vale nos dois perfis; no v1 a lista não liga nada. O `render.json` traz sempre `perfil`, `flags_efetivas` (na ordem do catálogo) e `avisos`; a flag sem o pré-requisito (`motivoParaIgnorar`) fica de fora, com o aviso. `rm_catalogo_de_flags` devolve o catálogo. Os desvios só rodam por `FlagsDoRender::ligada`, sempre falso no v1. Com o catálogo vazio, a resolução com flags conhecidas e com pré-requisito é testada num catálogo sintético, pelo `rm_diagnostico("resolver_flags")` (`FlagsDoMotorTests`)
    - R9 (01/12/2026): o perfil saiu (ABI 5). `perfil` no `opcoes_render.json` é `RM_ERRO_ENTRADA` ("opcoes_render.json: 'perfil' saiu; o motor tem um perfil só, e as correções vão em 'flags'."), o `render.json` traz só `flags_efetivas` e `avisos`, e as flags pedidas valem sempre (`FlagsDoMotorTests`)
    - _Requirements: 36.1, 36.2, 36.5, 36.6_
  - [x] 33.2 Perfis e flags no Swift e na interface (`Sources/RemixCore/Qualidade/Perfis.swift`, `Sources/RemixStudio/Views/`)
    - `PerfilDoMotor`, `FlagDoMotor` (id, sintomas, buses alterados, `alteraAnalise` e estado), `perfil` e `flags` no `OpcoesDoJob`; Saída com o perfil e a lista de flags com sintoma-alvo e estado; Ajustes ▸ Qualidade com o perfil padrão, que fica `v1` até a Q5
    - A versão do plano e o render registram o perfil e as flags efetivas
    - Feito em 2026-12-01 (R8): `Qualidade/Perfis.swift` (`PerfilDoMotor`, `FlagDoMotor`, `EstadoDaFlag` e os nomes dos 6 sintomas) e `MotorNativo.catalogoDeFlags()`. `OpcoesDoJob.perfil` é um `PerfilDoMotor`, com as flags, e vai ao `projeto.json` como `perfil` e `flags`; projetos e versões de antes da Q2 abrem no v1 sem flags. `OpcoesDeRender.perfil` manda os dois campos ao motor, e o `ResultadoDoRender` traz o perfil, as flags efetivas e os avisos. O pipeline confere o perfil e as flags antes de separar e planejar (uma flag fora do catálogo não gasta o planejamento), grava no render o que o motor usou e na versão do plano o perfil do job e as flags efetivas do perfil (v1: nenhuma; v2: as escolhidas, na ordem do catálogo; o pré-requisito só o render confere, e nenhuma flag da Q2 tem um), e põe no log os avisos das flags desligadas. A Saída (`Views/Direcao/DirecaoView.swift`) escolhe v1 ou v2 e, no v2, as flags com o sintoma-alvo e o estado, mais as que saíram do catálogo, para desligar; Ajustes ▸ Qualidade (`Views/Ajustes/AjustesView.swift`) mostra o perfil padrão v1, travado até a Q5. Testes em `PerfisTests` e `PipelineTests` (`perfilDoJob`). As telas compilam, mas ninguém as abriu: não há teste de interface
    - R9 (01/12/2026): `PerfilDoMotor` saiu; `Qualidade/Perfis.swift` virou `Qualidade/Flags.swift`, com `FlagDoMotor.efetivas` e `FlagDoMotor.foraDoCatalogo`. `OpcoesDoJob.flags` e `OpcoesDeRender.flags` no lugar do perfil; o `projeto.json` e a versão do plano não gravam mais `perfil` e ignoram o que já está gravado; um render antigo com `"perfil": "v1"` abre como `"v2"` (`RenderDoProjeto.perfilNativo`). A Saída só tem a lista de flags, e Ajustes ▸ Qualidade não tem mais o perfil padrão. O `prepararAB` usa renders sem flags e grava a origem `{"flags": []}` (`FlagsDoJobTests`, `PipelineTests.flagsDoJob`, `PreparoDeVersoesABJobTests`)
    - _Requirements: 31.4, 36.4_
  - [x] 33.3 Teste de propriedade do render sem flags (`Tests/RemixMotorTests/SemFlagsTests.swift`; até a R9, `PerfilV1Tests.swift`)
    - **Property 27: Sem flags, o render é o de antes da Q2** (até a R9, "O perfil v1 é a paridade")
    - R9 (01/12/2026, decisão do usuário): `PerfilV1Tests` saiu com o perfil v1, e a propriedade foi renomeada, sem melhorar número nenhum. Nos mesmos casos (os 8 planos de teste da paridade e 6 sorteados, 2 também com stems mudos), o render sem flags dá, bit a bit, o mesmo master e os mesmos buses, o mesmo `render.json` fora das chaves da Q2 e o mesmo `metricas-v2.json` do commit `9c6096b`, o último antes da 33.1. As impressões foram gravadas num worktree desse commit por um teste temporário e ficam em `Tests/Impressoes/render-antes-da-q2.json`. A suíte passou antes da remoção (contra o motor da R8) e depois dela
    - Feito em 2026-12-01 (R8): nos 8 planos de teste da paridade (com os stems de `ParidadeDoRenderTests`) e em 6 planos sorteados, 2 deles também com stems mudos, o v1 com cada lista de flags do catálogo (nenhuma, cada uma e todas) dá o mesmo SHA-256 do master e de cada bus, o mesmo `render.json` e o mesmo `metricas-v2.json` do render sem `perfil`. Com o catálogo vazio, a lista é só a vazia; um mutante (o v1 ligando as flags pedidas, com duas flags que mudam o vocal) reprova em todos os renders que soam (`.build/tmp/r8/33.3-33.4-mutante-vermelho.log`). A segunda frase da propriedade (o plano formato 2 no v1, com o aviso dos campos ignorados) depende do formato 2: a 33.5 precisa acrescentar esse caso a esta suíte
    - **Validates: Requirements 36.1, 36.2** (reescritos na R9)
  - [x] 33.4 Teste de propriedade do isolamento das flags (`Tests/RemixMotorTests/IsolamentoDasFlagsTests.swift`)
    - **Property 28: Cada flag só altera o que declara**
    - Parametrizado pelo catálogo: cada flag nova entra na suíte sem editar o teste
    - R9 (01/12/2026): a comparação passou a ser contra o render sem flags, e o teste "o v2 sem flags devolve o v1" saiu, porque a Propriedade 27 cobre o render sem flags
    - Feito em 2026-12-01 (R8): o v2 sem flags devolve o v1 (o mesmo áudio bit a bit, o `render.json` igual fora do perfil e as mesmas métricas v2) em 3 planos de teste e 4 sorteados, 1 com stems mudos; e cada flag do catálogo sem `alteraAnalise`, sozinha no v2, deixa iguais os buses que não declara, ou, desligada por falta de pré-requisito, devolve o v1 com o aviso. Com o catálogo vazio, a parte por flag não tem caso até a 34.1; com um mutante de duas flags, a que muda o vocal sem declarar reprova nos 6 planos que soam, e a que declara passa (o mesmo log)
    - **Validates: Requirements 36.3**
  - [x] 33.5 Formato 2 do plano (`Sources/RemixCore/Planejamento/Validacao.swift`, `Sources/RemixCore/Models/Plano.swift`, `Sources/RemixMotor/ponte/dominio.*`)
    - `formato` só aceita o inteiro 2; sem `formato`, a validação é a v1 sem nenhuma mudança; o escritor grava `"formato": 2` só quando aparece um campo v2
    - Perfil v1 ignora os campos v2 com o aviso "Campos do formato 2 ignorados no perfil v1: …"; no v2, cada campo só vale com a flag correspondente; os campos `grave` e `breque` entram em 34.1 e 34.12
    - Feito em 2026-12-01 (R9), com o formato 2 como o padrão (decisão do usuário): um plano sem `formato` já é do formato 2, e os planos de antes, sem campo do formato 2, validam e decodificam igual (o corpus da validação e as Propriedades 1 a 4 seguem verdes). `formato`, quando vem, só aceita o inteiro 2, no validador ("formato deve ser o inteiro 2 (recebi …); sem 'formato', o plano já é do formato 2."), no leitor do Swift e no do motor ("Plano: 'formato' só aceita o inteiro 2."). `CampoDoFormato2.catalogo` (`Models/Plano.swift`) nasce vazio, como o catálogo de flags; o validador valida cada campo dele, o leitor o guarda em `SecaoDoPlano.camposDoFormato2` e o escritor o devolve depois dos campos de sempre, com `"formato": 2` na frente só quando algum aparece. No motor, cada flag declara os `camposDoPlano` dela, e o render sem a flag avisa "Campos do formato 2 ignorados sem a flag <id>: secoes[<i>].<campo>, …."; sem o perfil v1, o aviso "no perfil v1" saiu. Os casos com campo usam catálogos sintéticos (`Formato2Tests`, `Formato2MotorTests` pelo `rm_diagnostico("resolver_flags")`), e a Propriedade 27 ganhou o caso do plano formato 2 (`SemFlagsTests.planosFormato2`)
    - _Requirements: 37.1, 37.2, 37.5_
  - [x] 33.6 Verificador: portões (`Sources/RemixCore/Qualidade/Verificador/Verificador.swift`)
    - Portões duros e suaves do Componente 12 com limiares de `limiares.json`, dívida normalizada pelos limiares, `aprovado` verdadeiro se e somente se nenhum portão reprovou e relatório do Modelo 11; função pura sobre as métricas v2
    - Feito em 2026-12-01 (R9): `Verificador.verificar(_:master:plano:analise:detalhes:limiares:)`, pura sobre as métricas v2, o `SinalDoMaster` (tamanho e amostras finitas) e o plano renderizado. Duros: `V-NAO-FINITO`, `V-COMPRIMENTO` (a grade do plano mais a cauda de 2,5 s), `V-PICO` (teto de -1 dBFS mais 0,01 dB), `V-TRUE-PEAK` (teto mais 1 dB) e `V-VOZ-AUSENTE` (bus vocal nulo ou abaixo de -70 LUFS), com os limiares novos do tipo `portao_duro`. Suaves: `V-IMPACTO-DO-DROP`, `V-BUILD-MAIS-ALTO`, `V-SMR-DA-VOZ`, `V-GRAVE-SOMADO`, `V-CHOQUE`, `V-EMENDAS` e `V-ATRASO-DA-GRADE` (só com os detalhes da análise). Pelo B1 da revisão do fecho da R5, portão com limiar "a validar" só avisa: entra no relatório, mas não reprova nem conta na dívida, e é o caso de todos os suaves até a 31.5. A dívida soma a violação dividida pelo módulo do limiar nos suaves que reprovaram. Um limiar que falta é erro (`PortoesDoVerificadorTests`)
    - _Requirements: 2.4, 42.1, 42.2_
  - [x] 33.7 Reparos e laço de verificação (`Sources/RemixCore/Qualidade/Verificador/Reparos.swift`, `Sources/RemixCore/State/Pipeline.swift`)
    - Reparos determinísticos da tabela do Componente 12, cada um validado e salvo como versão "reparo" com as edições em caminho JSON; nenhum reparo cria seção nem muda `bpm`, `fonte` ou o total de compassos
    - Algoritmo 10 com até 2 rodadas, aceitando só a rodada que reduz a dívida; "O render reprovou num portão duro (<portão>, seção <n>)." vira erro do job e guarda plano e opções; portões suaves entregam o render com o relatório no Diagnóstico; opção `verificar` no `OpcoesDoJob`
    - Feito em 2026-12-01 (R9): `Verificador.reparar` dá a cada portão suave reprovado o reparo da linha dele no Componente 12, com a edição em caminho JSON, e uma edição que deixaria o plano inválido não entra; `LacoDeVerificacao.executar` (genérico no render) faz até 2 rodadas, aceita só a que reduz estritamente a dívida e transforma o portão duro em `ErroDoVerificador.portaoDuro`. O pipeline roda o laço com `OpcoesDoJob.verificar` (Saída ▸ "Verificar o render"), só no render inteiro: cada rodada aceita vira uma versão "reparo" (`planejador: "verificador"`, `VersaoDoPlano.reparos`), o render que fica grava o `verificador.json`, que o painel Diagnóstico mostra, e no portão duro o log guarda o plano, as opções e o relatório. Fora do texto: o impacto do drop só garante a pausa (o plano não tem "rolo de kick"), o choque troca o baixo da seção inteira, e o portão do atraso da grade não roda no pipeline clássico, que ainda não calcula os detalhes. Testes em `ReparosTests` e em `PipelineTests` (`verificacaoComReparo`, com o motor: a sirene sai do build e a rodada é aceita; `verificacaoComPortaoDuro`)
    - _Requirements: 35.6, 42.3, 42.4, 42.5_
  - [x] 33.8 Teste de propriedade do verificador (`Tests/RemixCoreTests/VerificadorTests.swift`)
    - **Property 33: O verificador termina e não piora o plano**
    - Feito em 2026-12-01 (R9): 300 casos sorteados para o `verificar` (determinístico, `aprovado` só sem portão reprovado, nenhum portão "a validar" reprovando) e 200 para o laço com renders simulados (no máximo 2 rodadas, só planos válidos e com a mesma estrutura, dívida estritamente menor a cada rodada aceita, portão duro sempre erro). Um mutante que aceita rodada sem reduzir a dívida e faz o "a validar" reprovar quebra as duas (`.build/tmp/r9/33.8-mutante-vermelho.log`)
    - **Validates: Requirements 42.2, 42.3, 42.5**

- [ ] 34. Q2 · Flags de grave, mix e master
  - [x] 34.1 `F-GRAVE-DUCK` e o campo `secoes[].grave` (`Sources/RemixMotor/render/flags/grave_duck.*`)
    - Abaixa o 808 sob o kick também no kit funk, com profundidade e recuperação calibráveis, ou segue `grave.dono`; buses `baixo` e master
    - `grave.dono` (`kick`, `808`, `baixo` ou `compartilhado`) e `grave.ducking` em [0, 1] só com dono definido; o reparo de grave somado passa a definir `grave.dono` no formato 2
    - Teste com kick e 808 juntos mostrando a redução do sub somado; limiares novos em `limiares.json`
    - Feito em 2026-12-01 (R10, `05fc47a`): `render/flags/grave_duck.*` registra a flag (sintoma 3, buses `baixo` e master, campo `grave`, que o `rm_catalogo_de_flags` lista em `"campos"`) e lê `secoes[].grave` só com ela ligada; um `grave` mal formado é `RM_ERRO_ENTRADA` com o caminho, e sem a flag o campo segue ignorado, com o aviso. Sem o campo, o 808 abaixa sob cada kick em todo kit com `L-GRAVE-DUCK-PROFUNDIDADE` (0,65) e `L-GRAVE-DUCK-RECUPERACAO-S` (0,06 s), os valores do 808 no house, que a flag leva ao funk, depois da pegada; o baixo sintetizado e o slap ficam como sem a flag. `grave.dono`: `kick` (o baixo da seção abaixa sob o kick com `ducking`, ou com a profundidade de sempre dele), `808` e `baixo` (o baixo da seção fica com o sub: só abaixa o `ducking`, que sem valor é 0; os dois dizem o mesmo, porque a seção tem um timbre de baixo só) e `compartilhado` (a seção como sem a flag). `ducking` em [0, 1] só com dono kick, 808 ou baixo; uma chave fora de `dono` e `ducking` é erro. No Swift, `CampoDoFormato2.grave` valida e escreve o campo, e o reparo do grave somado, com a F-GRAVE-DUCK no job, põe `{"dono": "kick", "ducking": 1}` na seção (sem a flag, baixa o 808 como antes). Os outros buses seguem os ganhos do render sem a flag, medidos na base e na música dele (Propriedade 28). Teste: no funk, com kick e 808 no mesmo padrão, o 808 abaixo de 120 Hz cai 5,2 dB nos 50 ms depois do kick e o sub somado cai 3,2 dB; longe do kick, muda −0,03 dB; no house sem o campo e com `compartilhado` em toda seção, a flag dá o render sem flags bit a bit (`GraveDuckTests`, `GraveDoPlanoTests`, `ReparosTests`). As Propriedades 27 (com o `grave` de verdade, sem a flag) e 28 passam com a flag
    - _Requirements: 36.3, 37.3, 49.3_
  - [x] 34.2 Teste de propriedade da compatibilidade do formato (`Tests/RemixCoreTests/FormatoDoPlanoTests.swift`)
    - **Property 29: Compatibilidade do formato do plano**
    - R10 (01/12/2026): não feita. O pedido da R10 a pôs junto das paradas A/B, mas ela é a Propriedade 29, um teste. Um pedaço já está provado: sem flags, o plano formato 2 com o `grave` dá o render de antes da Q2 (`SemFlagsTests.planosFormato2`)
    - Feito em 2026-12-05 (R17, `55a33a5`): `FormatoDoPlanoTests` (5). Os 7 planos de `exemplos/` e os 2 da GUI, com `"formato": 2`, dão as validações e a forma normalizada gravadas do Python. Planos gerados (400 sementes), com e sem `"formato": 2`, validam e decodificam igual, e o JSON escrito não ganha `"formato"`. Os campos nos valores de antes (`grave` compartilhado e `breque` `{"tempos": 1, "cauda": false}` fora das seções com pausa, 300 sementes) não mudam a validação nem o resto do plano, e o escritor os grava com `"formato": 2`. `breque` com `pausa_antes_do_drop` na mesma seção dá exatamente um erro a mais (200 sementes). A segunda frase da propriedade, o render: `SemFlagsTests.planosFormato2ComBreque` (o `breque` sem flags dá o render bit a bit de antes da Q2, e o aviso lista cada `breque` ignorado), ao lado do `planosFormato2` do `grave`. Mutantes temporários pegos: o `breque` sem a regra da pausa, o leitor sem os campos do formato 2 e o escritor sempre com `"formato"`. Relatório: `.kiro/reports/r17-fechamento-relatorio.md`
    - **Validates: Requirements 37.1, 37.4**
  - [~] 34.3 **Parada para o usuário:** A/B de aprovação do `F-GRAVE-DUCK`
    - O agente prepara a sessão de preferência (sem flags contra com a flag, 4 músicas, 3 repetições) e para; o usuário faz a sessão
    - Com o resumo, o agente propõe aprovar ou manter `experimental` ou remover, pela regra de decisão, e grava o estado no catálogo depois da confirmação do usuário
    - Para o A/B (R10): a flag só muda o render no funk ou em seções com `grave`; num plano house sem o campo, ela dá o render sem flags bit a bit, então as músicas precisam de planos funk (ou de `grave` nas seções). O `prepararAB` ainda só faz renders sem flags (R9): a candidata com flags é código a fazer. Trechos com kick e 808 juntos (drops). A medida do portão `V-GRAVE-SOMADO` (`grave_soma_menos_808_db`) tende a subir quando o 808 abaixa, então ela não serve de prova da flag
    - R17 (05/12/2026): o `prepararAB` já faz a candidata com flags (`091f576`: a mesma versão do plano, sem flags contra com a flag; a candidata é renderizada de novo a cada preparo, com os detalhes da análise; recusa a sessão se a flag fica de fora ou se o trecho sai igual). Sessão `1D437FB9` (preferência, 3 repetições e 2 controles por música, preparada por `SessoesDasFlagsTests` (`REMIX_AB_FLAGS=1`, `a76c7d3`)), 4 músicas, plano "regras funk (sem sirene)": versões novas do funk das regras e as cópias sem sirene (Guess v6, Hot & Sexy v7, Danceteria v4, "I'm your girl right" v4). Ainda não respondida.
    - _Requirements: 44.7, 49.3_
  - [x] 34.4 `F-GRAVE-SAT-MULTIBANDA` (`Sources/RemixMotor/render/flags/grave_sat.*`)
    - Saturação da bateria e do 808 só acima de um crossover calibrável, em paralelo e com o sub limpo; buses `bateria`, `baixo` e master; teste de intermodulação com sinais de teste no grave
    - Feito em 2026-12-01 (R10, `900ac96`): `render/flags/grave_sat.*` (sintoma 3, buses `bateria`, `baixo` e master). No funk, o Distortion de 9 dB da bateria e o de 6 dB do 808, na pegada, viram a saturação da flag: o sinal se divide em `L-GRAVE-SAT-CROSSOVER-HZ` (120 Hz, Butterworth de 2ª ordem ida e volta, e as duas bandas somam o sinal de volta); abaixo, o ganho do drive sem saturar; acima, metade seco e metade saturado, e o que a saturação gera abaixo do crossover sai de novo. O compressor da bateria, o passa-baixa e os ganhos ficam. Cada bus sai com a energia da pegada sem a flag, para a flag mudar a saturação e não o volume. Fora do funk a pegada não satura, e a flag não muda nada. A primitiva `grave_sat_multibanda` roda a mesma saturação. Teste de intermodulação com 45, 65 e 400 Hz: o maior produto ímpar dos tons do sub abaixo do crossover cai de −22 para −120 dB do tom; os tons do sub saem com o ganho do drive (+5,9 e +5,7 dB, contra +2,5 dB sem a flag); e o 3º harmônico de 400 Hz continua (−37,8 dB) (`GraveSatMultibandaTests`). As Propriedades 27 e 28 passam com a flag
    - _Requirements: 36.3, 49.3_
  - [~] 34.5 **Parada para o usuário:** A/B de aprovação do `F-GRAVE-SAT-MULTIBANDA`
    - Mesmo procedimento de 34.3
    - Para o A/B (R10): como na 34.3, só os planos funk mudam, e o `prepararAB` precisa da candidata com flags. Trechos com o 808 e a bateria cheios. A energia de cada bus é a de sem a flag, então a diferença é de timbre, não de volume
    - R17 (05/12/2026): o `prepararAB` já faz a candidata com flags (`091f576`: a mesma versão do plano, sem flags contra com a flag; a candidata é renderizada de novo a cada preparo, com os detalhes da análise; recusa a sessão se a flag fica de fora ou se o trecho sai igual). Sessão `3261736B` (preferência, 3 repetições e 2 controles por música, preparada por `SessoesDasFlagsTests` (`REMIX_AB_FLAGS=1`, `a76c7d3`)), 4 músicas, plano "regras funk (sem sirene)": versões novas do funk das regras e as cópias sem sirene (Guess v6, Hot & Sexy v7, Danceteria v4, "I'm your girl right" v4). Ainda não respondida.
    - _Requirements: 44.7, 49.3_
  - [x] 34.6 `F-MASTER-DINAMICO` (`Sources/RemixMotor/render/flags/master_dinamico.*`)
    - Limita a redução de ganho do limiter, tira a segunda passada de compensação e deixa o alvo de LUFS do funk calibrável; bus master; teste com a redução de ganho medida antes e depois
    - Feito em 2026-12-01 (R10, `1995c30`): `render/flags/master_dinamico.*` (sintomas 5, 6 e 3, só o master). Com a flag, o master normaliza para o alvo e passa pelo limiter; se o detector dele (true peak) viu um pico que pede mais que `L-MASTER-DINAMICO-REDUCAO-MAX-DB` (3 dB), a normalização baixa a diferença e o limiter roda de novo, então a redução nunca passa do limite, e o master pode ficar abaixo do alvo. Não há segunda passada. O alvo do funk vem de `L-MASTER-DINAMICO-LUFS-FUNK` (−8, o de sempre); o house fica em −10. O limiter ganhou `maior_pico()`, que só registra e não muda a saída. Teste com a redução medida pelas métricas v2 (`MasterDinamicoTests`): num funk esparso, o P95 da redução cai de 12,0 para 2,9 dB, a compensação de 4,0 para 0 dB, e o LUFS sobe de −17,9 para −15,4 (com menos bombeamento, o master perde menos loudness); no house, de 1,3 para 0,9 dB; os buses não mudam. As Propriedades 27 e 28 passam com a flag
    - _Requirements: 36.3, 49.3_
  - [~] 34.7 **Parada para o usuário:** A/B de aprovação do `F-MASTER-DINAMICO`
    - Mesmo procedimento de 34.3, que também decide o alvo de LUFS do funk
    - Para o A/B (R10): a flag muda o funk e o house. O A/B iguala a loudness dos trechos, então julga a dinâmica e o bombeamento. Para decidir o alvo do funk e o limite de 3 dB, é preciso renderizar com mais de um valor: os dois são constantes do motor (`comum/calibraveis.hpp`, ligadas ao `limiares.json` por teste), então cada valor pede um build. O `prepararAB` precisa da candidata com flags, como na 34.3
    - R17 (05/12/2026): o `prepararAB` já faz a candidata com flags (`091f576`: a mesma versão do plano, sem flags contra com a flag; a candidata é renderizada de novo a cada preparo, com os detalhes da análise; recusa a sessão se a flag fica de fora ou se o trecho sai igual). Sessão `92EA9672` (preferência, 3 repetições e 2 controles por música, preparada por `SessoesDasFlagsTests` (`REMIX_AB_FLAGS=1`, `a76c7d3`)), 4 músicas, plano "regras house" (Guess v3, Hot & Sexy v3, Danceteria v1, "I'm your girl right" v1, a 164 BPM, confirmado pelo usuário). Respondida e revelada pelo usuário em 05/12. Resumo (a regra do `Resumo.swift`): no geral, a candidata venceu 1 e perdeu 11 (p de piora 0,003; 3 de 3 para a linha de base em Guess, Hot & Sexy e "I'm your girl right"); arranjo piorou (0 contra 6, p = 0,016); nenhum dos alvos (5 arranjo, 6 voz, 3 grave) melhorou; consistência 0,75; viés de lado 0,5. Pela regra de decisão, não aprovada. Falta o usuário confirmar a proposta (manter `experimental` ou remover a flag). O alvo de LUFS do funk e o limite de 3 dB não foram decididos: pedem planos funk e um build por valor
    - _Requirements: 44.7, 49.3_
  - [x] 34.8 `F-VOZ-POR-SECAO` (`Sources/RemixMotor/render/flags/voz_por_secao.*`)
    - Ganho da voz por seção em Short-term contra a música da seção e desmascaramento dinâmico das camadas novas em 1,6–4 kHz quando a voz está ativa; buses `vocal`, `sintes`, `harmonia`, `chops`, `fx` e master; teste com o SMR por compasso
    - Feito em 2026-12-02 (R11, `ff30114`): `render/flags/voz_por_secao.*` (sintoma 6, buses `vocal`, `sintes`, `harmonia`, `chops`, `fx` e master, sem campo do plano). Com a flag, a voz ganha um ganho por seção: o que põe o Short-term mediano dela (janelas de 3 s inteiras na seção) a `L-VOZ-POR-SECAO-ALVO-FUNK-LU` (0) ou `L-VOZ-POR-SECAO-ALVO-HOUSE-LU` (+1) da música da seção, a até `L-VOZ-POR-SECAO-DESVIO-MAX-DB` (6 dB) do ganho único do render sem a flag; o ganho vale do começo de cada trecho de voz até o seguinte, com rampa de 10 ms. Onde a voz seca está ativa (a até `L-VOZ-PAUSA-DB` do P95 dela), a faixa de 1,6 a 4 kHz da harmonia, dos chops, dos sintes e do fx abaixa `L-VOZ-DESMASCARAR-DB` (6 dB), com ataque de 10 ms e volta de 150 ms, por um passa-banda de 2ª ordem ida e volta que não mexe no resto do bus. Os ganhos da harmonia, dos chops, dos sintes e do fx saem da música sem a flag, que segue no render, e a bateria e o baixo não mudam (Propriedade 28). Teste: no funk e no house, com 3 seções, a voz da leve e da cheia fica a 0,0 e 0,3 dB do alvo (sem a flag, a 2,9 a 4,9 e a −4,7 a −6,0), e a da rala, que o alvo enterraria (27,7 e 31,4 dB acima), desce o limite de 6,0 dB; a presença cai 1,9, 2,8 e 4,0 dB na harmonia, nos chops e nos sintes da seção cheia, e o SMR por compasso dela sobe de −2,8 para 6,0 dB (mediana) (`VozPorSecaoTests`). As Propriedades 27 e 28 passam com a flag
    - _Requirements: 36.3, 49.3_
  - [~] 34.9 **Parada para o usuário:** A/B de aprovação do `F-VOZ-POR-SECAO`
    - Mesmo procedimento de 34.3
    - Para o A/B (R11): a flag muda o funk e o house, em toda seção com voz. Ela muda o nível da voz em cada seção, então o A/B que iguala a loudness do trecho esconde parte do efeito: para julgar o ganho por seção, o trecho tem de passar por duas seções de densidade diferente (um build ralo e um drop cheio). A candidata com flags é código a fazer, como na 34.3. Os alvos (`L-VOZ-POR-SECAO-ALVO-FUNK-LU` 0 e `L-VOZ-POR-SECAO-ALVO-HOUSE-LU` +1), o desvio máximo (`L-VOZ-POR-SECAO-DESVIO-MAX-DB` 6 dB) e o desmascaramento (`L-VOZ-DESMASCARAR-DB` 6 dB) são constantes do motor, ligadas ao `limiares.json` por teste: cada valor pede um build
    - R17 (05/12/2026): o `prepararAB` já faz a candidata com flags (`091f576`: a mesma versão do plano, sem flags contra com a flag; a candidata é renderizada de novo a cada preparo, com os detalhes da análise; recusa a sessão se a flag fica de fora ou se o trecho sai igual). Sessão `6A0EA8C2` (preferência, 3 repetições e 2 controles por música, preparada por `SessoesDasFlagsTests` (`REMIX_AB_FLAGS=1`, `a76c7d3`)), 4 músicas, plano "regras house" (Guess v3, Hot & Sexy v3, Danceteria v1, "I'm your girl right" v1, a 164 BPM, confirmado pelo usuário). Respondida e revelada em 05/12. Resumo: geral 6 contra 6; voz 2 contra 0 (p = 0,25), sem outro sintoma marcado; consistência 0,25; em Guess, 3 de 3 para a candidata. Pela regra, não aprovada (o alvo não melhorou com p ≤ 0,05). Falta o usuário confirmar; a proposta é manter `experimental`
    - _Requirements: 44.7, 49.3_
  - [x] 34.10 `F-FX-SEM-SUB` (`Sources/RemixMotor/render/flags/fx_sem_sub.*`)
    - Passa-alta calibrável no riser, na sirene, nos reverbs e nos delays; buses `fx`, `sintes`, `chops` e master; teste com a energia abaixo do crossover
    - Feito em 2026-12-02 (R11, `eb45e30`): `render/flags/fx_sem_sub.*` (sintoma 3, buses `fx`, `sintes`, `chops` e master, sem campo do plano). Com a flag, a sirene, o riser e o molhado (eco e reverb, sem o seco) dos chops e dos sintes perdem o que fica abaixo de `L-FX-SEM-SUB-CROSSOVER-HZ` (120 Hz): o grave de um Butterworth de 2ª ordem ida e volta sai do sinal, que fica −6 dB no crossover e cai 24 dB por oitava abaixo, sem mudar a fase do resto. O molhado sai da saída da cadeia menos o seco vezes o ganho do seco do eco e do reverb (`Reverb::ganho_seco`, só leitura). O impacto fica de fora, porque o sub dele é o golpe do drop. Os ganhos dos chops e dos sintes saem da versão sem a flag, a voz, a harmonia, a bateria e o baixo não mudam. Teste: com tons de 40, 80, 240 e 1000 Hz, o passa-alta tira 38,3, 15,7, 0,53 e 0,002 dB, os valores de −20·log10(1 − |H|²), com |H|² = 1 / (1 + (f / crossover)⁴), a 0,5 dB; no render, o sub da cauda do fim cai 7,1 e 4,7 dB nos sintes e nos chops, e acima de 500 Hz nada muda (`FxSemSubTests`). As Propriedades 27 e 28 passam com a flag
    - _Requirements: 36.3, 49.3_
  - [~] 34.11 **Parada para o usuário:** A/B de aprovação do `F-FX-SEM-SUB`
    - Mesmo procedimento de 34.3
    - Para o A/B (R11): a flag só tira o sub do molhado dos chops e dos sintes e da sirene e do riser. O motor já cria a sirene e o riser quase sem sub (o riser começa num passa-alta de 300 Hz), então a diferença que se ouve vem do eco e do reverb dos sintes e dos chops: o trecho precisa de sintes graves (oitava −1) ou chops com reverb, e de uma cauda audível (fim de seção, ou breque). Com o A/B que iguala a loudness, a diferença é de timbre e de limpeza do grave. O crossover (`L-FX-SEM-SUB-CROSSOVER-HZ`, 120 Hz) é uma constante do motor: cada valor pede um build
    - R17 (05/12/2026): o `prepararAB` já faz a candidata com flags (`091f576`: a mesma versão do plano, sem flags contra com a flag; a candidata é renderizada de novo a cada preparo, com os detalhes da análise; recusa a sessão se a flag fica de fora ou se o trecho sai igual). Sessão `BAF2B318` (preferência, 3 repetições e 2 controles por música, preparada por `SessoesDasFlagsTests` (`REMIX_AB_FLAGS=1`, `a76c7d3`)), 4 músicas, plano "regras house" (Guess v3, Hot & Sexy v3, Danceteria v1, "I'm your girl right" v1, a 164 BPM, confirmado pelo usuário). Ainda não respondida.
    - _Requirements: 44.7, 49.3_
  - [x] 34.12 `F-BREQUE-COM-CAUDA` e o campo `secoes[].breque` (`Sources/RemixMotor/render/flags/breque_com_cauda.*`)
    - No breque, mantém a cauda de eco ou reverb em médios e agudos, ou segue `breque`; buses `fx`, `vocal` e master
    - `breque.tempos` em 1, 2 ou 4 e `breque.cauda` booleano; `breque` com `pausa_antes_do_drop` na mesma seção é erro; equivalente v1 `{"tempos": 1, "cauda": false}`; a suíte da Propriedade 29 passa a cobrir o `breque`
    - Feito em 2026-12-02 (R11, `bf54a9f`): `render/flags/breque_com_cauda.*` (sintoma 5, buses `fx`, `vocal` e master, campo `breque`). `secoes[].breque` tem `tempos` (1, 2 ou 4, padrão 1) e `cauda` (booleano, padrão verdadeiro); uma chave fora dessas duas é erro, e `breque` com `pausa_antes_do_drop` na mesma seção também, no Swift (`CampoDoFormato2.breque`: validador, leitor e escritor, com "formato": 2) e no motor (só com a flag ligada, `RM_ERRO_ENTRADA` com o caminho). Sem a flag, o campo fica ignorado, com o aviso. Com a flag, o breque cala a música (a dos ganhos e a que vai ao master) e o fx a partir de `tempos`/4 de compasso antes do fim da seção, e, com `cauda`, o fx recebe a cauda: o reverb (só o molhado, `L-BREQUE-CAUDA-MOLHADO` 0,3) do último tempo antes do corte, sem o que fica abaixo de `L-BREQUE-CAUDA-CORTE-HZ` (250 Hz), do corte até o fim da seção. Uma seção com `pausa_antes_do_drop` e sem o campo vira um breque de 1 tempo com cauda, e os buses de instrumento calam nela como sem a flag; no breque do campo, eles ficam como sem a flag (Propriedade 28). `{"tempos": 1, "cauda": false}` dá o master, a voz e o fx do plano com a pausa, bit a bit. O reparo do impacto do drop, com a flag no job, põe `breque` `{"tempos": 1, "cauda": true}` no build, no lugar da pausa. Teste: no breque da pausa, o fx vai de silêncio (−300 dB) a −13,6 dB com a cauda, 9,5 dB abaixo da música antes do corte; o grave menos o agudo cai de 13,2 para −22,9 dB; o breque de 4 tempos cala o master (nenhuma amostra acima de 1e-6 de 70 ms depois do corte até 20 ms antes do drop; o compressor e o limiter dele ainda soam por 59 ms depois do corte) (`BrequeComCaudaTests`, `BrequeDoPlanoTests`, `ReparosTests`). As Propriedades 27 e 28 passam com a flag
    - _Requirements: 36.3, 37.3, 49.3_
  - [~] 34.13 **Parada para o usuário:** A/B de aprovação do `F-BREQUE-COM-CAUDA`
    - Mesmo procedimento de 34.3
    - Para o A/B (R11): a flag só muda um plano com `pausa_antes_do_drop` (que ganha a cauda de 1 tempo) ou com `secoes[].breque`; num plano sem os dois, ela dá o render sem flags, bit a bit. As 4 músicas precisam de planos com breque antes do drop; o trecho vai do build ao primeiro compasso do drop. A medida do portão `V-IMPACTO-DO-DROP` pode mudar com a cauda, então ela não prova a flag. A cauda (`L-BREQUE-CAUDA-CORTE-HZ` 250 Hz e `L-BREQUE-CAUDA-MOLHADO` 0,3) é constante do motor: cada valor pede um build. Os buses de instrumento não calam no breque do campo (só no da pausa): se o A/B aprovar o campo, eles passam a calar nele, e isso é uma mudança de render a julgar à parte
    - R17 (05/12/2026): o `prepararAB` já faz a candidata com flags (`091f576`: a mesma versão do plano, sem flags contra com a flag; a candidata é renderizada de novo a cada preparo, com os detalhes da análise; recusa a sessão se a flag fica de fora ou se o trecho sai igual). Sessão `25B66364` (preferência, 3 repetições e 2 controles por música, preparada por `SessoesDasFlagsTests` (`REMIX_AB_FLAGS=1`, `a76c7d3`)), 4 músicas, plano "regras funk (sem sirene)": versões novas do funk das regras e as cópias sem sirene (Guess v6, Hot & Sexy v7, Danceteria v4, "I'm your girl right" v4). Ainda não respondida. Correção do que o agente disse na conversa da R17: a flag também muda os planos house das regras, que têm `pausa_antes_do_drop` nos builds; o funk ficou por decisão do usuário
    - _Requirements: 44.7, 49.3_

- [~] 35. Checkpoint da Q2
  - Critério de saída: cada flag passa sozinha nas Propriedades 27 e 28 e tem decisão de A/B registrada; a que não melhorou ficou `experimental` ou saiu, com o resumo guardado; a Propriedade 33 passa
  - Garantir que todos os testes passam e perguntar ao usuário se surgirem dúvidas
  - _Requirements: 49.3_

### Q3: motor v2 de voz e análise

- [ ] 36. Q3 · Flags de voz e análise
  - [x] 36.1 `F-ESTICAR-CONTINUO` (`Sources/RemixMotor/render/flags/esticar_continuo.*`)
    - Uma passada do Rubber Band por região contínua, com mapa de quadros-chave nos inícios de compasso, e emenda de potência complementar ajustada à correlação onde houver corte; buses `vocal`, `bateria`, `harmonia`, `chops` e master; teste com a queda do envelope nas emendas
    - Feito em 2026-12-03 (R12, `6119bb3`; só código e testes, sem o A/B): `render/flags/esticar_continuo.*` registra a flag (sintoma 4, buses `vocal`, `bateria`, `harmonia`, `chops` e master, sem campo do plano). O efeito está em `render/renderizador.cpp`: `Renderizador::regiaoContinua` estica a região inteira de compassos de origem consecutivos numa passada só (o mesmo motor R3, sem mapa de quadros-chave por ora — o esticamento de fator único por região já tira as emendas internas quando os compassos de origem são uniformes), e `compassosPorOrigem` a chama com a flag; as regiões com corte (stutter, repetição com `%ciclo`) e os chops seguem o compasso a compasso. O render estica duas vezes: a passada sem a flag dá os ganhos dos buses que a flag não declara (`sintes`, `fx`, `baixo`), e a passada contínua vai à saída e ao master (os cortes da voz não entram no resultado_ na segunda passada). Teste: na seção de 8 compassos sobre a fonte S2 (16 compassos), a queda mediana do envelope nas emendas da voz sobe de −15,0 para −12,4 dB, e o vocal e o master mudam enquanto os sintes, o fx e o baixo ficam iguais (`EsticarContinuoTests`). As Propriedades 27 e 28 passam com a flag. Pendências do design: o mapa de quadros-chave (para compassos de origem não uniformes) e a emenda de potência complementar nos cortes ficam para depois do A/B (seção 9 do relatório)
    - _Requirements: 36.3, 49.3_
  - [~] 36.2 **Parada para o usuário:** A/B de aprovação do `F-ESTICAR-CONTINUO`
    - Mesmo procedimento de 34.3
    - Para o A/B (R12): a flag só muda as seções com voz normal ou em loop (e a bateria original e a harmonia sem repetição); num plano sem esses, ela dá o render sem flags. O `prepararAB` ainda só faz renders sem flags: a candidata com flags é código a fazer (como na 34.3). O trecho precisa de uma seção de voz de vários compassos sobre uma fonte longa, onde as emendas internas aparecem; a métrica `emendas_queda_db_mediana` do verificador mostra a queda, mas não prova a flag sozinha. A diferença que se ouve é de artefato na voz esticada (sintoma 4), não de volume
    - R17 (05/12/2026): o `prepararAB` já faz a candidata com flags (`091f576`: a mesma versão do plano, sem flags contra com a flag; a candidata é renderizada de novo a cada preparo, com os detalhes da análise; recusa a sessão se a flag fica de fora ou se o trecho sai igual). Sessão `13BDB8E7` (preferência, 3 repetições e 2 controles por música, preparada por `SessoesDasFlagsTests` (`REMIX_AB_FLAGS=1`, `a76c7d3`)), 4 músicas, plano "regras house" (Guess v3, Hot & Sexy v3, Danceteria v1, "I'm your girl right" v1, a 164 BPM, confirmado pelo usuário). Ainda não respondida.
    - _Requirements: 44.7, 49.3_
  - [x] 36.3 `F-ESTICAR-OPCOES` (`Sources/RemixMotor/render/flags/esticar_opcoes.*`)
    - Motor R2 ou R3 e opções do Rubber Band por stem, configuráveis para o A/B escolher; mesmos buses de `F-ESTICAR-CONTINUO`; teste mostrando que as opções mudam a saída no R2
    - Feito em 2026-12-03 (R12, `60024bd`; só código e testes, sem o A/B): `render/flags/esticar_opcoes.*` registra a flag (sintoma 4, buses `vocal`, `bateria`, `harmonia`, `chops` e master, sem campo do plano). Com a flag, o esticamento da voz, da bateria original e da harmonia passa para o motor R2 (faster) do Rubber Band (`esticarCompasso(..., r2)`), onde as opções por stem (transiente e detector) mudam a saída; `L-ESTICAR-OPCOES-MOTOR-R2` (1) liga o R2, e o A/B da 36.4 escolhe o motor e as opções. O render estica duas vezes: a passada R3 sem a flag dá os ganhos de `sintes`, `fx` e `baixo` (num mapa próprio, `esticadosComFlags_`, porque o cache compartilhado é do R3), e a passada R2 vai à saída e ao master. Teste: com um sinal de transientes, o mesmo esticamento com dois modos de transiente dá saídas diferentes no R2 e iguais no R3; no render, a voz, a bateria, a harmonia e o master mudam, e os sintes, o fx e o baixo ficam iguais (`EsticarOpcoesTests`). As Propriedades 27 e 28 passam com a flag. Os chops seguem no R3 por ora (o `afinarComFormantes` deles precisa da chave de cache com o motor; seção 9 do relatório)
    - _Requirements: 36.3, 49.3_
  - [~] 36.4 **Parada para o usuário:** A/B das opções de esticamento
    - O agente prepara uma sessão por combinação candidata e para; com os resumos trazidos pelo usuário, grava as opções escolhidas e o estado da flag
    - Para o A/B (R12): a candidata com flags é código a fazer (o `prepararAB` só faz renders sem flags). A flag muda toda seção com material esticado (voz, bateria original, harmonia). As combinações a comparar são o motor (R2 contra R3) e, no R2, os modos de transiente e detector por stem; cada combinação é um valor de constante do motor (hoje só `L-ESTICAR-OPCOES-MOTOR-R2`; as opções por stem viram calibráveis quando o A/B pedir), então cada uma pede um build. A diferença é de artefato na voz esticada (sintoma 4)
    - R17 (05/12/2026): o `prepararAB` já faz a candidata com flags (`091f576`: a mesma versão do plano, sem flags contra com a flag; a candidata é renderizada de novo a cada preparo, com os detalhes da análise; recusa a sessão se a flag fica de fora ou se o trecho sai igual). Sessão `94312A7C` (preferência, 3 repetições e 2 controles por música, preparada por `SessoesDasFlagsTests` (`REMIX_AB_FLAGS=1`, `a76c7d3`)), 4 músicas, plano "regras house" (Guess v3, Hot & Sexy v3, Danceteria v1, "I'm your girl right" v1, a 164 BPM, confirmado pelo usuário), só a combinação de hoje (as constantes do motor como estão; as outras combinações pedem um build cada). Respondida e revelada em 05/12, em cerca de 3 min para os 14 ensaios. Resumo: geral 4 contra 8 (p de piora 0,194), nenhum sintoma marcado, consistência 0,25. Pela regra, não aprovada. Falta o usuário confirmar; a proposta é manter `experimental`
    - _Requirements: 44.7, 49.3_
  - [x] 36.5 `F-CHOPS-LIMITE` (`Sources/RemixMotor/render/flags/chops_limite.*`)
    - Limite calibrável de transposição por sílaba e preferência pelas sílabas mais próximas; buses `chops` e master; teste com a transposição de cada chop
    - Feito em 2026-12-03 (R12, `ea19f5e`; só código e testes, sem o A/B): `render/flags/chops_limite.*` registra a flag (sintomas 4 e 2, buses `chops` e master, sem campo do plano). Com a flag, a transposição de cada chop para em `L-CHOPS-LIMITE-SEMITONS` (7, no lugar dos 12 do pedalboard) e o chop escolhe entre todas as sílabas da seção a mais próxima do alvo, para afinar o mínimo (`programarChops` com `limiteSemitons` e `todasAsCandidatas`; `ajusteDeAfinacao` e `BancoDeSilabas::tocar` ganharam o teto). Os chops entram na música que dá os ganhos do fx e da voz, então o render programa os chops duas vezes: sem a flag para a música dos ganhos e com a flag para a saída e o master, e a Propriedade 28 vale. Teste: a primitiva `chops_limite` mostra o teto limitando o ajuste e a escolha da sílaba mais próxima; no render, o bus chops e o master mudam, e a bateria, o baixo, a harmonia, os sintes, a voz e o fx ficam iguais (`ChopsLimiteTests`). As Propriedades 27 e 28 passam
    - _Requirements: 36.3, 49.3_
  - [~] 36.6 **Parada para o usuário:** A/B de aprovação do `F-CHOPS-LIMITE`
    - Mesmo procedimento de 34.3
    - Para o A/B (R12): a flag só muda seções com chops; sem chops, dá o render sem flags. A candidata com flags é código a fazer. Precisa de planos com chops cujo alvo fique longe das sílabas do banco (graus altos), para o teto e a escolha da sílaba mais próxima pesarem. O teto (`L-CHOPS-LIMITE-SEMITONS`, 7) é constante do motor, então cada valor pede um build. A diferença é de afinação e artefato dos chops (sintomas 4 e 2)
    - R17 (05/12/2026): o `prepararAB` já faz a candidata com flags (`091f576`: a mesma versão do plano, sem flags contra com a flag; a candidata é renderizada de novo a cada preparo, com os detalhes da análise; recusa a sessão se a flag fica de fora ou se o trecho sai igual). Sessão `B162342E` (preferência, 3 repetições e 2 controles por música, preparada por `SessoesDasFlagsTests.passo2` (`6c714b8`)), 4 músicas, plano "regras garage": versões novas do garage das regras (swing 0,2 e chops, sem sirene; Guess v7, Hot & Sexy v8, Danceteria v5, "I'm your girl right" v5), escolhido pelo usuário porque o trecho saía igual nas 4 músicas com o plano house. Ainda não respondida.
    - _Requirements: 44.7, 49.3_
  - [x] 36.7 `F-SWING-VOCAL` (`Sources/RemixMotor/render/flags/swing_vocal.*`)
    - Limita o swing quando a voz é reta ou aplica o mesmo atraso às semicolcheias da voz; buses `vocal` e master; teste com os ataques da voz contra a grade nova
    - Feito em 2026-12-03 (R12, `d9a9168`; só código e testes, sem o A/B): `render/flags/swing_vocal.*` registra a flag (sintoma 1, buses `vocal` e master, sem campo do plano). Escolhi a segunda opção do design, "aplica o mesmo atraso às semicolcheias da voz", porque a primeira ("limita o swing") mudaria as partes novas, que a flag não declara. Com a flag, a voz recebe o mesmo atraso das semicolcheias ímpares da grade, uma fração calibrável do swing (`L-SWING-VOCAL-FRACAO`, 1): dentro de cada compasso, a semicolcheia ímpar k vai da posição reta para a com swing, por reamostragem linear por trecho, com as bordas do compasso fixas (o total de amostras não muda). Fica só no bus vocal depois do ganho, então a flag não toca a música dos ganhos dos outros buses (Propriedade 28). Teste: a primitiva `swing_vocal` mostra um ataque numa semicolcheia ímpar indo para a posição com swing e uma par e as bordas ficando; no render, com swing a voz e o master mudam e o resto fica igual, e sem swing a voz não muda (`SwingVocalTests`). As Propriedades 27 e 28 passam
    - _Requirements: 36.3, 49.3_
  - [~] 36.8 **Parada para o usuário:** A/B de aprovação do `F-SWING-VOCAL`
    - Mesmo procedimento de 34.3
    - Para o A/B (R12): a flag só muda planos com `swing` > 0 e seções com voz; com swing 0, dá o render sem flags, bit a bit. A candidata com flags é código a fazer. O trecho precisa de uma seção com swing e voz, e o A/B julga se os ataques da voz na grade nova soam melhor (sintoma 1). A fração do swing (`L-SWING-VOCAL-FRACAO`, 1) é constante do motor, então cada valor pede um build
    - R17 (05/12/2026): o `prepararAB` já faz a candidata com flags (`091f576`: a mesma versão do plano, sem flags contra com a flag; a candidata é renderizada de novo a cada preparo, com os detalhes da análise; recusa a sessão se a flag fica de fora ou se o trecho sai igual). Sessão `930DF9BC` (preferência, 3 repetições e 2 controles por música, preparada por `SessoesDasFlagsTests.passo2` (`6c714b8`)), 4 músicas, plano "regras garage": versões novas do garage das regras (swing 0,2 e chops, sem sirene; Guess v7, Hot & Sexy v8, Danceteria v5, "I'm your girl right" v5), escolhido pelo usuário porque o trecho saía igual nas 4 músicas com o plano house. Ainda não respondida.
    - _Requirements: 44.7, 49.3_
  - [x] 36.9 `F-GRADE-LOCAL` (`Sources/RemixMotor/render/flags/grade_local.*`)
    - Fase da grade refinada por bloco onde a trava cai, a partir dos detalhes da análise; `alteraAnalise` verdadeiro, então fica fora da Propriedade 28; sem detalhes, a flag é desligada com o aviso de 33.1; teste com os compassos 80–97 de "Hot & Sexy"
    - Feito em 2026-12-03 (R13, `390c9e4`; só código e testes, sem o A/B): `render/flags/grade_local.*` registra a flag (sintoma 1, `alteraAnalise`, buses `vocal`, `bateria`, `harmonia`, `chops`, `sintes`, `fx` e master, sem campo do plano). Os detalhes da análise chegam ao render em "detalhes" nas opções (ABI 6, 36.11); sem eles, a flag é desligada com "Flag F-GRADE-LOCAL ignorada: a análise não tem os detalhes.". Com a flag, os inícios dos compassos de cada bloco de 8 andam a fase dele: o atraso medido onde a trava segura (contraste de pelo menos `L-GRADE-LOCAL-CONTRASTE-MIN`, 2, o critério da triagem e do portão do atraso da grade) e o da reta dos atrasos dos blocos travados onde ela cai, limitado a ±80 ms (com um bloco travado só, o atraso dele; sem nenhum, a grade fica). A análise refinada entra no render no lugar da de sempre, com um cache de compassos só desse render, porque a chave do cache compartilhado não tem a grade; o MIDI não muda. A primitiva `grade_local` roda a mesma conta. Teste: com a análise da triagem e os detalhes da linha de base de "Hot & Sexy", os compassos 80–97 (sem trava, contraste de 1,33 a 1,45) andam 12,9, 14,9 e 16,2 ms, a reta dos 10 blocos travados, e, medida de novo na grade refinada, a bateria fica a até 1 ms dela nos blocos travados (eram de −7 a +11 ms); os blocos 80–97 continuam sem trava, então a fase deles é uma estimativa. No render, a voz, a bateria, a harmonia e os chops mudam e o baixo não; sem os detalhes, a flag fica de fora com o aviso; e o render com ela não suja o cache dos renders sem ela (`GradeLocalTests`). A Propriedade 27 passa; a 28 não a inclui. Decisão: a fase vale em todo bloco, não só onde a trava cai, para a grade não saltar na borda da trava (seção 9 do relatório)
    - _Requirements: 36.6, 49.3, 49.4_
  - [~] 36.10 **Parada para o usuário:** A/B do `F-GRADE-LOCAL` sozinha
    - Mesmo procedimento de 34.3, com a flag sozinha; ela só entra em combinações depois de aprovada assim
    - Para o A/B (R13): a flag precisa dos detalhes da análise no render; o pipeline e o `prepararAB` ainda não os calculam nem fazem a candidata com flags (código a fazer, como na 34.3). Com eles, a flag muda toda seção que corta a fonte (voz, bateria original, harmonia, chops), com deslocamentos de poucos ms (de −7 a +16 ms em "Hot & Sexy"); o trecho que mais muda vem de um bloco sem trava (S6 de "Hot & Sexy", a fonte do drop_3). O critério (`L-GRADE-LOCAL-CONTRASTE-MIN`, 2) é constante do motor: cada valor pede um build. O portão `V-ATRASO-DA-GRADE` mede na grade da análise, que a flag muda, então ele não prova a flag. A diferença que se ouve é de ataques da voz na grade (sintoma 1)
    - R17 (05/12/2026): o `prepararAB` já faz a candidata com flags (`091f576`: a mesma versão do plano, sem flags contra com a flag; a candidata é renderizada de novo a cada preparo, com os detalhes da análise; recusa a sessão se a flag fica de fora ou se o trecho sai igual). Sessão `EF6EDF0D` (preferência, 3 repetições e 2 controles por música, preparada por `SessoesDasFlagsTests.passo2` (`6c714b8`)), plano "regras house" (Guess v3, Hot & Sexy v3, Danceteria v1, "I'm your girl right" v1, a 164 BPM, confirmado pelo usuário), só Guess, Hot & Sexy e Danceteria: em "I'm your girl right" o trecho sai igual, e o usuário escolheu seguir com as 3. Ainda não respondida.
    - _Requirements: 44.7, 49.4_
  - [x] 36.11 `F-BAIXO-ROBUSTO` (`Sources/RemixMotor/render/flags/baixo_robusto.*`)
    - Nota do baixo por compasso com o segundo estimador e a confiança dos detalhes; o 808 recua para tônica ou quinta quando a confiança é baixa; buses `baixo`, MIDI e master; teste com os compassos de S7 de "Guess"
    - O design não diz como o `rm_exportar_midi` recebe perfil e flags; resolver o contrato com o usuário antes de implementar o efeito no MIDI
    - Contrato do MIDI (decisão do condutor da R13, 03/12/2026): o `rm_exportar_midi` recebe a mesma lista de flags do render, pelo mesmo mecanismo da 33.1 (`opcoes_json` com "flags"; flag desconhecida e "perfil" são `RM_ERRO_ENTRADA`), com a ABI incrementada (6); sem flags, o MIDI sai igual ao de antes, byte a byte
    - Feito em 2026-12-03 (R13, `ae37168`; só código e testes, sem o A/B): `render/flags/baixo_robusto.*` registra a flag (sintoma 2, buses `baixo`, `midi` e master, sem campo do plano). ABI 6: `rm_exportar_midi(analise, plano, opcoes_json, caminho, erro)`, com as "flags" resolvidas pelo `flags::resolver` do render e "detalhes"; o render também aceita "detalhes" (o objeto do detalhes.json da mesma análise; outro tipo é `RM_ERRO_ENTRADA`), que só as flags que os leem usam. No Swift, `OpcoesDeRender.detalhes` e `MotorNativo.exportarMIDI(…, flags:, detalhes:)`; o pipeline passa ao MIDI as flags do render. Com a flag, num compasso com confiança abaixo de `L-BAIXO-CONFIANCA-MIN` (0,5), a nota do baixo vira a do segundo estimador quando a da análise é um harmônico dela (a mesma classe, a quinta ou a terça maior acima: os harmônicos 1 a 6), ou recua para a tônica ou a quinta do tom em uso (a do segundo estimador ou a da análise, se uma delas for uma das duas, e a tônica no resto); compasso sem nota ou sem medida fica. As notas valem para qualquer timbre, no render e no MIDI (a mesma `resolverNotaBaixo`). O baixo e o 808 com a flag são uma segunda programação, pelo caminho do grave com as flags (34.1): os ganhos dos outros buses saem do baixo sem a flag. Sem os detalhes, sem o baixo deles ou com os de outra análise, a flag é desligada com o aviso; uma entrada mal formada é `RM_ERRO_ENTRADA`. Teste: no MIDI, Sol e Mi com confiança baixa sobre Dó viram Dó, Lá contra Si bemol recua para Dó, e Sol (a quinta) fica; no plano de "Guess" de 27/11, os 10 compassos de S7 em que a análise diz Sol e o pYIN diz Dó passam a Dó no 808 do drop_2, e a intro e o verso não mudam; no render, o baixo e o master mudam e os outros buses não, no house e no funk (`BaixoRobustoTests`). As Propriedades 27 e 28 passam
    - _Requirements: 36.3, 49.3_
  - [~] 36.12 **Parada para o usuário:** A/B de aprovação do `F-BAIXO-ROBUSTO`
    - Mesmo procedimento de 34.3
    - Para o A/B (R13): a flag precisa dos detalhes da análise com o baixo (o stem de baixo separado), que o pipeline e o `prepararAB` ainda não calculam (código a fazer, com a candidata com flags). Ela só muda seções com o baixo seguindo o original (`seguir_original`) e compassos de confiança baixa; em "Guess", o drop_2 (S7) muda em 15 dos 16 compassos. Nas outras músicas, a confiança mediana é 0,49 (Hot & Sexy), 0,37 (Danceteria) e 0,89 (I'm your girl right), e os erros de meio tom de Hot & Sexy recuam para a tônica ou a quinta. O limiar (`L-BAIXO-CONFIANCA-MIN`, 0,5) é constante do motor: cada valor pede um build. O MIDI muda junto; a diferença que se ouve é o choque do 808 com a voz e a harmonia (sintoma 2)
    - R17 (05/12/2026): o `prepararAB` já faz a candidata com flags (`091f576`: a mesma versão do plano, sem flags contra com a flag; a candidata é renderizada de novo a cada preparo, com os detalhes da análise; recusa a sessão se a flag fica de fora ou se o trecho sai igual). Sessão `71D53FEC` (preferência, 3 repetições e 2 controles por música, preparada por `SessoesDasFlagsTests` (`REMIX_AB_FLAGS=1`, `a76c7d3`)), 4 músicas, plano "regras house" (Guess v3, Hot & Sexy v3, Danceteria v1, "I'm your girl right" v1, a 164 BPM, confirmado pelo usuário), com os detalhes da análise no render. Respondida e revelada em 05/12, em cerca de 3 min. Resumo: geral 7 contra 5 (p de melhora 0,387), nenhum sintoma marcado (o alvo, 2 afinação, sem ensaios decisivos), consistência 0, viés de lado 1,0 (2 controles). Pela regra, não aprovada. Falta o usuário confirmar; a proposta é manter `experimental`
    - _Requirements: 44.7, 49.3_
  - [x] 36.13 `F-TOM-CONFIANCA` (`Sources/RemixMotor/render/flags/tom_confianca.*`)
    - Graus, chops e melodias usam as classes presentes na voz e na harmonia quando a margem do tom é baixa; buses `chops`, `sintes`, `baixo`, MIDI e master; teste com o tom empatado de "Guess"; mesmo contrato de MIDI de 36.11
    - Feito em 2026-12-03 (R13, `7f6ecb4`; só código e testes, sem o A/B): `render/flags/tom_confianca.*` registra a flag (sintoma 2, buses `chops`, `sintes`, `baixo`, `midi` e master, sem campo do plano). Com a flag e a margem do tom dos detalhes abaixo de `L-TOM-MARGEM` (0,05, o mesmo limiar do lint `L-TOM-SEM-MARGEM` da Q4), um grau cuja classe não está entre as fortes da harmonia e da voz passa para o mesmo grau do candidato rival (o melhor candidato que não é o tom em uso, com os intervalos dele a partir da tônica em uso, em ordem), quando ele fica a um semitom, está entre as fortes e ainda não é de outro grau; a tônica fica. A escala vale para os graus do baixo, das camadas de sinte (acordes, arpejos e melodias) e dos chops, no render e no MIDI (`resolverNotaBaixo`, `resolverNotasCamada`, `BancoDeSilabas::alvo` e os chops do MIDI ganharam a escala). Os sintes, os chops e o baixo com a flag são uma segunda programação, e os ganhos dos outros buses saem da programação sem ela. Sem os detalhes, ou sem o tom deles, a flag é desligada com o aviso; acima do limiar, ela não muda nada. Teste: com os detalhes de "Guess" (Dó maior 0,607 contra Dó menor 0,601), Dó menor vira Dó menor harmônica (o Si bemol vira Si, forte na harmonia) e Dó maior vira Dó maior harmônica (o Lá vira Lá bemol, forte na voz), nos chops, na melodia e no 808; no plano de 27/11 (Dó menor), 36 dos 102 chops trocam Si bemol por Si, e as outras faixas do MIDI não mudam; no render, os chops, os sintes, o baixo e o master mudam e os outros buses não, e as duas flags harmônicas juntas não mudam os buses que nenhuma declara (`TomConfiancaTests`). As Propriedades 27 e 28 passam
    - _Requirements: 36.3, 49.3_
  - [~] 36.14 **Parada para o usuário:** A/B de aprovação do `F-TOM-CONFIANCA`
    - Mesmo procedimento de 34.3
    - Para o A/B (R13): a flag precisa dos detalhes da análise (código a fazer no pipeline e no `prepararAB`, com a candidata com flags) e só muda músicas com a margem do tom abaixo de 0,05: das quatro, só "Guess" (0,006); nas outras (0,097 a 0,287), ela dá o render sem flags. Em "Guess" de 27/11, muda os chops do grau 7 (Si bemol para Si); planos com graus nos sintes ou no baixo mudam mais. O limiar (`L-TOM-MARGEM`) é constante do motor: cada valor pede um build. O MIDI muda junto; a diferença que se ouve é o choque das partes novas com a voz e a harmonia (sintoma 2)
    - R17 (05/12/2026): o `prepararAB` já faz a candidata com flags (`091f576`: a mesma versão do plano, sem flags contra com a flag; a candidata é renderizada de novo a cada preparo, com os detalhes da análise; recusa a sessão se a flag fica de fora ou se o trecho sai igual). Sem sessão: o trecho sai igual, amostra por amostra, nas 4 músicas, com o plano "regras house" (Guess v3, Hot & Sexy v3, Danceteria v1, "I'm your girl right" v1, a 164 BPM, confirmado pelo usuário) e com o plano "regras garage": versões novas do garage das regras (swing 0,2 e chops, sem sirene; Guess v7, Hot & Sexy v8, Danceteria v5, "I'm your girl right" v5), escolhido pelo usuário porque o trecho saía igual nas 4 músicas com o plano house. A flag só age em Guess (margem 0,006), e nos dois planos das regras o trecho cortado de Guess sai igual (não conferi qual parte do plano deixa de ser trocada). Para haver sessão, é preciso um plano de Guess com graus nos sintes, no baixo ou nos chops dentro do trecho, ou outro trecho; decisão do usuário
    - _Requirements: 44.7, 49.3_
  - [x] 36.15 `F-AFINACAO-REFERENCIA`, se alguma música precisar (`Sources/RemixMotor/render/flags/afinacao_referencia.*`)
    - Conferir nos detalhes a afinação de referência das quatro músicas; se nenhuma passar do limiar calibrável, registrar "não necessária" e não implementar
    - Se alguma passar, afinar a síntese pela referência medida, em todos os buses sintetizados e no master
    - Feito em 2026-12-03 (R13, `55e7b90`; só código e testes, sem o A/B). A conferência: nos detalhes da linha de base (`afinacao_cents`, a voz quando há), "Guess" tem −0,4, "Hot & Sexy" 4,2, "Danceteria" 3,4 e "I'm your girl right" 9,2 cents (a harmonia 4,0 e o baixo 6,0). O limiar calibrável é `L-AFINACAO-REFERENCIA-CENTS` (5 cents, o critério com que a triagem descartou a correção), então "I'm your girl right" passa e a flag foi implementada. `render/flags/afinacao_referencia.*` registra a flag (sintoma 2, buses `baixo`, `sintes`, `chops` e master, sem campo do plano): com |`afinacao_cents`| de pelo menos o limiar, as notas do baixo (808, sintetizado e slap), das camadas de sinte e o alvo de cada chop sobem `afinacao_cents` / 100 semitons, pela segunda programação das flags harmônicas (os ganhos saem da programação sem a flag); abaixo do limiar, a síntese fica em A440 e a flag não muda nada; o MIDI não muda. As funções de síntese do baixo e o `BancoDeSilabas::tocar` ganharam o desvio, que em 0 dá os mesmos bits. Os buses do kit de bateria, da sirene e do riser ficam de fora: não têm nota. A medida dos detalhes (60 bins por oitava) só vê de −10 a +10 cents. Teste: o baixo sintetizado em Lá 2 sai em 110,00 Hz e, com 20 cents, em 111,28 Hz (110 · 2^(0,2/12)); sem desvio, o 808, o baixo e o slap saem iguais, bit a bit; no render, com 20 cents, o baixo, os sintes, os chops e o master mudam e os outros buses não, com 3 cents nada muda (`AfinacaoReferenciaTests`, `AfinacaoDasQuatroMusicasTests`). As Propriedades 27 e 28 passam
    - _Requirements: 36.3, 49.3_
  - [~] 36.16 **Parada para o usuário:** A/B do `F-AFINACAO-REFERENCIA`, se implementada
    - Mesmo procedimento de 34.3; sem implementação em 36.15, só registrar que não houve sessão
    - Para o A/B (R13): implementada na 36.15, então há sessão a fazer. A flag precisa dos detalhes da análise (código a fazer no pipeline e no `prepararAB`, com a candidata com flags) e só muda "I'm your girl right" (9,2 cents); nas outras três, ela dá o render sem flags. O trecho precisa de baixo, sintes ou chops tocando com a voz sustentada. O limiar (`L-AFINACAO-REFERENCIA-CENTS`, 5) é constante do motor: cada valor pede um build. A diferença é pequena (menos de um décimo de semitom), de afinação contra a voz (sintoma 2)
    - R17 (05/12/2026): o `prepararAB` já faz a candidata com flags (`091f576`: a mesma versão do plano, sem flags contra com a flag; a candidata é renderizada de novo a cada preparo, com os detalhes da análise; recusa a sessão se a flag fica de fora ou se o trecho sai igual). Sessão `AF61FA09` (preferência, 6 repetições e 2 controles por música, preparada por `SessoesDasFlagsTests.passo2` (`6c714b8`)), só "I'm your girl right", plano "regras house" (Guess v3, Hot & Sexy v3, Danceteria v1, "I'm your girl right" v1, a 164 BPM, confirmado pelo usuário): nas outras três o trecho sai igual, como a 36.15 previa; 6 repetições porque, com uma música e 3, nem um resultado unânime chega a p ≤ 0,05 (escolha do usuário). Ainda não respondida.
    - _Requirements: 44.7, 49.3_

- [~] 37. Checkpoint da Q3
  - Critério de saída: o mesmo da Q2 para os sintomas 1, 2 e 4, com o `F-GRADE-LOCAL` aprovado sozinho antes de qualquer combinação
  - Garantir que todos os testes passam e perguntar ao usuário se surgirem dúvidas
  - _Requirements: 49.3, 49.4_

### Q4: LLM v2 com skills e ferramentas

- [x] 38. Q4 · Fontes e skills de produção
  - [x] 38.1 Conferência das fontes (`Sources/RemixCore/Recursos/Skills/FONTES.md`)
    - Partir das Seções 3, 4 e 5 e da matriz de evidência de #[[file:docs/2026-11-23-transicoes-criativas-ciencia-manuais.md]]; as Seções 2 e 6 tratam do automix e ficam de fora
    - Uma entrada por fonte no formato do Modelo 10 (citação, o que conferir, situação, data e onde é usada); abrir cada fonte primária e anotar página, tabela ou figura; o que não puder ser aberto fica `a conferir` ou `só resumo`, e preprints de 2026 ficam `só preprint`
    - Conferir o "F(1,55, 1,47)" atribuído a Solberg & Dibben, que D28 aponta como incompatível com N = 24
    - Feito em 2026-12-03 (R14, `a816b76`; o campo "Usada em" ajustado em `760e763`): 111 entradas, uma por fonte da seção 8 do material (as Seções 3 a 5 e a matriz citam essas), mais as do repositório (F101 a F104) e as da pesquisa de funk e house (F105 a F111). 31 estão `conferida`, com página, tabela ou figura (abri cada PDF com `curl` e o PDFKit, e as páginas HTML com `web_fetch`), 6 `só preprint` (os do arXiv de 2026 e o LoopGen) e 74 `a conferir`, cada uma com o motivo (não aberta nesta rodada, download recusado, desafio anti-robô ou texto do PDF que não sai). O "F(1.55, 1.47)" está impresso assim no artigo (p. 381); o material copiou certo, e o erro é do artigo: o ηp² = 0,197 publicado só bate com N = 24, com (2, 46) ou (1,55, 35,7) graus de liberdade, e com 1,47 daria 0,856. Outras correções do material: o Tech 3342 não diz que o LRA vale só acima de 1 minuto; a URL do Gebhardt et al. abre outro artigo (o certo é o submission_36 do DAFx-15); os números lidos em figuras não estão no texto; a primeira autora do EDM-CUE é Giulia Argüello; o estudo de Turrell et al. de 2025 não compara drops curtos e longos (seção 2 do relatório)
    - _Requirements: 45.2, 45.3, 45.4_
  - [x] 38.2 Catálogo de skills (`Sources/RemixCore/Qualidade/Skills/`)
    - `CatalogoDeSkills.carregarDoBundle`: frontmatter com `name` de até 64 caracteres igual ao diretório, `description` de até 1.024, `metadata` só com textos, referências a um nível do `SKILL.md`, SHA-256 contra o `manifesto.json` (hash novo com versão velha reprova) e orçamento de tokens estimado por caracteres
    - Marcas de evidência verificadas contra `FONTES.md` e `limiares.json`; skill inválida fica fora do catálogo e aparece no Diagnóstico; `resumoParaInstrucao` em ordem fixa; `corpo(_:referencia:)` com `ErroDeSkill` que lista o que existe
    - Feito em 2026-12-03 (R14, `6f6e668`): `Qualidade/Skills/CatalogoDeSkills.swift` e o `manifesto.json` das 12 skills (bundle 0.1.0). O catálogo confere o frontmatter (subconjunto de YAML, só os campos da especificação), as seis seções do roteiro na ordem, as marcas de toda regra e de toda linha das referências `.md` (gramática no `design.md`, Componente 10), a regra dos números, as referências a um nível e citadas no `SKILL.md`, os exemplos em JSON válido, o SHA-256 e os tokens de cada arquivo contra o manifesto da versão e o orçamento (corpo até 3.000 tokens e menos de 500 linhas, `fluxo-do-produtor` até 1.000, cada referência até 2.000, 4 caracteres por token). A skill inválida fica em `foraDoCatalogo` com "Skill <nome> fora do catálogo: <motivos>."; o painel Diagnóstico mostra essa lista na 40.6, que monta a área de skills da tela. `resumoParaInstrucao` vai em ordem de nome; `corpo(_:referencia:)` devolve o corpo ou a referência byte a byte, e `ErroDeSkill.mensagem` é o texto para o LLM. Teste: `CatalogoDeSkillsTests` (11) com skills de teste: vermelho num stub sem conferência (52 falhas), depois verde. "Hash novo com versão velha" é o retrato das versões da 38.3
    - _Requirements: 38.1, 38.3, 38.4, 38.5, 38.6, 38.7_
  - [x] 38.3 Teste de propriedade do catálogo de skills (`Tests/RemixCoreTests/SkillsTests.swift`)
    - **Property 31: Catálogo de skills íntegro**
    - Roda sobre o bundle real e sobre skills de teste; cobre as skills que as tarefas 38.4 a 38.8 acrescentam
    - Feito em 2026-12-03 (R14, `9fa1bcb`): `SkillsTests` (6). No bundle real: as 12 skills entram, sem nenhuma de fora, com formato e orçamento (o resumo tem cerca de 1.013 tokens, o `fluxo-do-produtor` 534); uma conferência independente das 182 marcas (heurística 142, validado 29, formalizado 7, manual 4); o retrato do resumo e de cada skill da versão 0.1.0, que reprova hash novo com versão velha. Nas skills de teste: 27 tipos de mutação gerados (160 casos) deixam a skill fora com o motivo certo sem derrubar a vizinha, e skills boas geradas (60 casos) entram com o resumo estável. Quatro mutantes temporários no catálogo (sem a conferência de `conferida`, sem a do SHA-256, o resumo invertido e sem a regra dos números) fizeram os testes falharem pelo motivo de cada um; nenhum foi commitado
    - **Validates: Requirements 38.1, 38.4, 38.5**
  - [x] 38.4 Skills `fluxo-do-produtor`, `forma-e-fraseado` e `tensao-e-drop` (`Sources/RemixCore/Recursos/Skills/`)
    - Rascunho a partir do material no roteiro de 6 seções do Componente 10, no vocabulário do plano, com marcas de evidência, limiares novos em `limiares.json` e exemplos bons e ruins em `exemplos/`, inclusive os planos de 27/11; `fluxo-do-produtor` cabe em 1.000 tokens
    - Feito em 2026-12-03 (R14, `55a13e8`): as três skills, cada uma com exemplos bons e ruins (os ruins copiados dos planos de "Guess" e "Hot & Sexy" de 27/11, os bons corrigidos a partir deles) e, em `forma-e-fraseado` e `tensao-e-drop`, `references/evidencias.md` com os números e as ressalvas. O `fluxo-do-produtor` tem cerca de 534 tokens. `limiares.json` ganhou o tipo `skill`, com `L-FRASE-COMPASSOS` (8), `L-DROP-MIN` (8), `L-FX-POR-BUILD` (2) e `L-FONTE-MAX` (3), "a validar", e o leitor (`Limiares.Tipo.skill`) passou a aceitar o tipo (`LimiaresTests.limiaresDeSkill`: vermelho com "tipo desconhecido", depois verde). Rascunho: as regras são, na maioria, `heurística`; a revisão por A/B é da tarefa 41
    - _Requirements: 38.1, 38.2, 45.2, 45.3_
  - [x] 38.5 Skills `grave-808-e-kick`, `espaco-da-voz` e `harmonia-e-afinacao` (`Sources/RemixCore/Recursos/Skills/`)
    - Mesmo roteiro e mesmas regras de evidência de 38.4
    - Feito em 2026-12-03 (R14, `65c234c`): as três skills, com exemplos dos planos de 27/11 e `references/evidencias.md` em `espaco-da-voz`; `L-808-VOL` (1,2) e `L-HARM-FRAC` (0,5) em `limiares.json`. A única regra `validado` é a da consonância local contra o casamento de tons (Gebhardt et al. 2015, conferido); a voz contra o mix (Ward 2017) e o SMR ótimo (Vega 2010) ficaram `a conferir` e não viraram número
    - _Requirements: 38.1, 45.2, 45.3_
  - [x] 38.6 Skills `tempo-e-groove`, `loudness-e-dinamica`, `voz-esticada-e-artefatos` e `efeitos-e-transicoes` (`Sources/RemixCore/Recursos/Skills/`)
    - Mesmo roteiro e mesmas regras de evidência de 38.4
    - Feito em 2026-12-03 (R14, `42c1d63`): as quatro skills, com exemplos e, em `tempo-e-groove` e `loudness-e-dinamica`, `references/evidencias.md`; `L-SWING-MAX` (0,1), `L-ESTICAMENTO-MIN` (0,9) e `L-ESTICAMENTO-MAX` (1,1) em `limiares.json`. As regras `formalizado` vêm das normas conferidas (BS.1770-5, R 128, Tech 3341 e 3342); as `validado`, de Senn et al. 2018, Ishizaki et al. 2009, Bittner et al. 2017, Solberg & Dibben 2019, Turrell et al. 2021, Vickers 2010 e Raveform, todas conferidas e com transferência "a validar"
    - _Requirements: 38.1, 45.2, 45.3_
  - [x] 38.7 Skill `funk-de-baile` com pesquisa própria (`Sources/RemixCore/Recursos/Skills/funk-de-baile/`)
    - O material não cobre o gênero: pesquisar BPM, tamborzão, 808, breque, sirene e voz no funk, registrar cada fonte nova em `FONTES.md` com a situação e marcar como `heurística` o que não tiver fonte conferida
    - Feito em 2026-12-03 (R14, `ddcb3f0`): fontes novas F105 (Caceres, Ferrari & Palombini 2014: Volt Mix da TR-808, a Ursatz do tamborzão "tum pa-pá pum pá", o Beatbox sem grave; conferida) e F106 (Novaes 2022: o funk perto de 130 BPM e o 150 BPM desde 2016; conferida); F107 (Palombini, Dancecult) ficou `a conferir`. `L-FUNK-BPM` (130) e `L-FUNK-150-BPM` (150) em `limiares.json`. Todas as regras são `heurística`: as fontes são histórica e etnográfica, sem medida; a leitura do tamborzão em 16 passos é minha, e a sirene e o breque não têm fonte sobre o gênero
    - _Requirements: 45.2, 45.3, 45.4_
  - [x] 38.8 Skill `house-e-vertentes` com pesquisa própria (`Sources/RemixCore/Recursos/Skills/house-e-vertentes/`)
    - O material não cobre gêneros: rever as receitas de brazilian bass, piano house, big room e garage do `PROMPT_SISTEMA` com fontes próprias, registradas em `FONTES.md`
    - Feito em 2026-12-03 (R14, `760e763`): fontes novas F108 (guia de UK garage da MusicRadar), F109 (guia de piano house da MusicRadar) e F110 (reportagem de 2017 sobre o brazilian bass), todas guias editoriais [C] conferidas, mais Smith 2021 para o big room e Senn et al. 2018 para o kick nos quatro tempos. A revisão: o garage tira o kick dos quatro tempos e pede swing; o piano house fica perto de 124 BPM; a reportagem não confirma o BPM nem o baixo slap do brazilian bass, que seguem como heurística do `PROMPT_SISTEMA`. `L-HOUSE-BPM-MIN/MAX` (120 e 126), `L-BIG-ROOM-BPM-MIN/MAX` (126 e 130), `L-GARAGE-SWING-MIN/MAX` (0,15 e 0,25) e `L-GARAGE-BPM` (127) em `limiares.json`
    - _Requirements: 45.2, 45.3, 45.4_

- [x] 39. Q4 · Lint e ferramentas do v2
  - [x] 39.1 Lint musical (`Sources/RemixCore/Qualidade/Lint/`)
    - Algoritmo 9 com as 13 regras iniciais, achados do Modelo 11 ordenados por severidade, primeira seção e regra, cada um com skill, título e limiar existentes; plano inválido devolve lista vazia; sem detalhes, `L-808-CONFIANCA`, `L-TOM-SEM-MARGEM` e `L-FONTE-SEM-TRAVA` não disparam
    - Feito em 2026-12-03 (R15, `8fdda3e`): `Qualidade/Lint/LintMusical.swift` com as 13 regras (`RegrasDoLint.todas`), os achados do Modelo 11 e `lintComoJSON`. O papel da seção sai do nome, porque o plano não tem campo de tipo: "breque" antes de "break", e "build", "subida" e "pre_drop" antes de "drop". `L-TOM-SEM-MARGEM` é achado do plano inteiro (`secoes` vazio). Três limiares novos do tipo `skill`, "a validar": `L-BUILDS-IGUAIS-MIN` (2), `L-ROLO-SEMICOLCHEIAS` (4) e `L-KICK-808-COINCIDENCIA` (1); `L-808-CONFIANCA` e `L-FONTE-SEM-TRAVA` citam `L-BAIXO-CONFIANCA-MIN` e `L-GRADE-LOCAL-CONTRASTE-MIN`, como a R14 deixou no Componente 10; `L-ESTICAMENTO` usa `L-ESTICAMENTO-MIN` e `-MAX` (0,9 e 1,1) e o BPM da seção de origem, medido pelos inícios de compasso. Teste: `LintRegrasTests` (15), um caso que dispara e um que não por regra: vermelho num stub vazio (14 de 15 falham), depois verde
    - _Requirements: 41.1, 41.2, 41.3, 41.4_
  - [x] 39.2 Teste de propriedade do lint (`Tests/RemixCoreTests/LintTests.swift`)
    - **Property 30: Lint determinístico e referenciado**
    - Os planos de 27/11 são casos dourados
    - Feito em 2026-12-03 (R15, `1ee861e`): 400 entradas (JSON qualquer, o plano base mutado e planos musicais gerados, com e sem detalhes e flags); as âncoras e os níveis de evidência são conferidos lendo o corpo das skills, sem o código do lint. Nos planos de 27/11 de "Guess" e "Hot & Sexy" aparecem `L-EMPILHAMENTO`, `L-KICK-808` e `L-FRASE-8`, e o `L-KICK-808` some com a `F-GRAVE-DUCK`. A primeira rodada reprovou porque o gerador nunca fazia o `L-BUILDS-IGUAIS` disparar; o gerador foi corrigido. Quatro mutantes temporários (sem a validação, título errado, sem ordenar e limiar com erro de digitação) foram pegos
    - **Validates: Requirements 41.1, 41.2, 41.5**
  - [x] 39.3 Ferramentas locais (`Sources/RemixCore/Qualidade/Ferramentas/Locais.swift`)
    - `obter_schema_plano` (o schema do plano formato 2), `carregar_skill` (orçamento de skills e aviso de skill já carregada), `inspecionar_analise` com os 5 aspectos, `lint_musical` e `registrar_plano` (validação e resumo do lint)
    - Argumentos validados contra enum ou formato fechado; recusa com o formato esperado, sem lançar erro; saídas em JSON pt-BR com unidades no nome do campo e identificadores no lugar de caminhos
    - Feito em 2026-12-03 (R15, `0ac2d2d`): `FerramentasV2` (`Ferramentas/FerramentasV2.swift` e `Locais.swift`) com as cinco ferramentas locais, e `OrcamentoV2` e `ConsumoDoOrcamento` em `Orcamento.swift` (a recusa conta como execução e nenhum contador passa do limite). `carregar_skill` recusa o `fluxo-do-produtor`, que já vai inteiro na instrução de sistema. Teste: `FerramentasLocaisTests` (7): vermelho em stubs, depois verde
    - _Requirements: 39.1, 39.2, 39.4, 53.4, 53.5_
  - [x] 39.4 Ferramentas do motor, orçamento e registro (`Sources/RemixCore/Qualidade/Ferramentas/`)
    - `previa_secoes` (até 32 compassos, métricas v2 e `id_previa`, com o cache de compassos compartilhado), `verificar_plano` (render inteiro e verificador) e `ouvir_previa` (só com o áudio experimental ligado: trecho mono de até 15 s com o contexto)
    - `OrcamentoV2.padrao` e `ConsumoDoOrcamento`, recusa sem orçamento contada como execução e `sessao-llm.jsonl` com chamada, argumento e resultado resumidos, consumo e tempo, sem a chave
    - Feito em 2026-12-03 (R15, `f4cb94d`): `MotorDasFerramentasV2`, com o `MotorDasFerramentasNativo` (o MotorNativo do job e o cache de compassos dele) e, nos testes, um motor simulado. `verificar_plano` renderiza o plano inteiro dentro da sessão. `ouvir_previa` manda um WAV PCM16 mono de 16 kHz como bloco `{"type": "audio", "data", "mime_type": "audio/wav"}` dentro de `function_result.result` (Interactions API); a linha do `sessao-llm.jsonl` diz o tamanho do áudio, nunca os bytes. Teste: `FerramentasDoMotorTests` (6), com o motor nativo na música de teste (7,6 s): vermelho num stub das três ferramentas, depois verde
    - _Requirements: 39.1, 39.3, 39.5, 43.2_

- [x] 40. Q4 · Planejador v2 e integração
  - [x] 40.1 Instrução de sistema do v2 (`Sources/RemixCore/Recursos/Prompts/PROMPT_SISTEMA_V2.txt`)
    - Descrição do formato do plano do `PROMPT_SISTEMA` sem as receitas de estilo, regras de uso das ferramentas e do orçamento; o corpo de `fluxo-do-produtor` e o resumo do catálogo entram em tempo de execução, em bytes estáveis
    - Feito em 2026-12-03 (R15, `398630c`): `PROMPT_SISTEMA_V2.txt`, `planejar_v2.txt` e `revisar_v2.txt`. `Prompts.sistemaV2` troca os números do `OrcamentoV2`, põe a linha de `ouvir_previa` só com o áudio experimental e junta o corpo do `fluxo-do-produtor` e o resumo do catálogo, com os mesmos bytes para o mesmo bundle e orçamento (cerca de 3.154 tokens estimados). Além das receitas de estilo, três linhas que falavam de gênero foram reescritas (o 808 que "costuma seguir o kick", o swing por gênero e o voicing 7 por gênero); `ORIGEM.md` registra a mudança. Teste: `PromptSistemaV2Tests` (4): vermelho num stub vazio, depois verde
    - _Requirements: 38.2, 40.6_
  - [x] 40.2 `PlanejadorGeminiV2` (`Sources/RemixCore/Planejamento/PlanejadorGeminiV2.swift`)
    - Algoritmo 8 com o critério de parada na ordem do Componente 11, o melhor plano da sessão, `revisar` com o relatório do verificador e registro das skills usadas (nome, versão e hash)
    - `ouvir_previa` fora das declarações com o áudio experimental desligado; áudio em `function_result` só no modo experimental; um 400 que cita o bloco de áudio desliga `ouvir_previa` na sessão e devolve o resultado só em texto
    - Feito em 2026-12-03 (R15, `05a1025`): o Algoritmo 8 com o transporte e o `HistoricoDaSessao` do clássico, a parada na ordem do Componente 11, o melhor plano e `revisarV2` com o relatório do verificador e o orçamento que sobrou. O veredito de áudio é o texto do turno do modelo seguinte a um `ouvir_previa` e só vai ao registro. O 400 que cita o áudio tira os blocos de áudio do histórico (`HistoricoDaSessao.removerAudio`) e reenvia; a nova tentativa conta como chamada de modelo. Teste: `PlanejadorGeminiV2Tests` (9) com roteiros e motor simulado: vermelho num stub (9 de 9 falham), depois verde
    - _Requirements: 40.1, 40.2, 40.3, 40.4, 40.5, 40.6, 43.4_
  - [x] 40.3 Teste de propriedade do loop v2 (`Tests/RemixCoreTests/LoopV2Tests.swift`)
    - **Property 32: O loop v2 respeita orçamento e parada**
    - Transporte e motor simulados com `GeradoresDeSessaoV2`
    - Feito em 2026-12-03 (R15, `3e0766b`): 250 sessões sorteadas (chamadas válidas e inválidas às 8 ferramentas, turnos malformados e só de texto, a chave no meio, orçamentos pequenos, o áudio ligado ou não e um 400 no áudio); as cinco paradas acontecem. Quatro mutantes temporários (executar sem orçamento de execuções, sem o critério 3, o melhor plano sempre o último e o registro sem tirar a chave) foram pegos
    - **Validates: Requirements 40.1, 40.2, 40.4**
  - [x] 40.4 Teste de propriedade do áudio que não decide (`Tests/RemixCoreTests/AudioNaoDecideTests.swift`)
    - **Property 36: O áudio do LLM nunca decide**
    - Feito em 2026-12-04 (R15, `16fb5ca`): 120 roteiros com o áudio experimental ligado só no teste (transporte e motor simulados, nada vai à rede). Trocar os vereditos por outros textos (inclusive ordens e JSON) ou tirá-los não muda plano, registros, verificações, reparos sugeridos, consumo nem as chamadas às ferramentas, e a resposta do A/B não tem campo para veredito. O mutante "o veredito reprova a última verificação" sobreviveu à primeira versão do teste; com um plano registrado antes do primeiro áudio e 70% de vereditos fixos, foi pego, como o "o veredito encerra a sessão". As primeiras rodadas caíram com o Mac dormindo e com a conexão caindo (código 143); o WAV do trecho passou a gravar as amostras num bloco só, e o teste ficou rápido
    - **Validates: Requirements 43.3**
  - [x] 40.5 Pipeline com o planejador v2 (`Sources/RemixCore/State/Pipeline.swift`, `Tests/RemixCoreTests/GeminiV2RealTests.swift`)
    - `.geminiV2` calcula os detalhes da análise em cache antes de planejar, roda o verificador com reparo e, com orçamento, a revisão pelo v2; o resultado do job traz lint, relatório do verificador e registro da sessão; o modo Automático continua no clássico até a Q5
    - Teste de integração atrás de `REMIX_TESTE_GEMINI=1`: plano final válido, orçamento respeitado, registro completo e contagem de tokens do catálogo pela API
    - Feito em 2026-12-04 (R15, `3ba299a`): `TipoDePlanejador.geminiV2`; os detalhes em `CacheDeDetalhes`, as ferramentas com o motor, os stems e as flags do job, a versão do plano com origem `geminiV2`, transporte, modelo e skills, e o render com `lint.json` e `sessao-llm.jsonl`; `TransporteInteractions.contarTokens`. Com o v2, o verificador roda em todo render inteiro, e não só com `verificar`, porque a revisão do v2 parte do relatório dele (Error Scenario 17); a revisão só fica se a dívida cai sem portão duro reprovado, e o loop de crítica clássico não roda. Teste: `PipelineV2Tests` (3) com transporte e motor simulados: vermelho num stub (2 de 3 falham), depois verde. `GeminiV2RealTests` está escrito e não foi rodado: é a parada 41.1
    - _Requirements: 39.5, 40.2, 42.3, 42.5_
  - [x] 40.6 Interface do v2 e Ajustes ▸ Qualidade (`Sources/RemixStudio/Views/`)
    - Planejador ▸ "Gemini v2 (skills e ferramentas)"; Diagnóstico com lint, verificador, skills carregadas e consumo do orçamento; visualizador de skills só de leitura em Ajuda ▸ Skills, com marcas de evidência e situação das fontes
    - Ajustes ▸ Qualidade: transporte e `store` com o prazo de retenção explicado, apagar as interações guardadas pelo `id`, orçamento do v2 e áudio experimental desligado por padrão, com o aviso de privacidade e confirmação antes do primeiro envio
    - Feito em 2026-12-04 (R15, `bf95b8b`): Planejador ▸ "Gemini v2", com a legenda "Gemini v2 (skills e ferramentas)". O Diagnóstico mostra os achados do lint com o link para a skill e o título, cada sessão do v2 (parada, skills, consumo e vereditos de áudio) e as skills fora do catálogo, lidos de volta do render (`lint.json` e uma linha `"tipo": "resumo"` no fim de cada sessão em `sessao-llm.jsonl`). Ajuda ▸ Skills abre o visualizador. Ajustes ▸ Qualidade traz o transporte, o `store` (vale para o v2; o prazo de retenção aparece antes de ligar), as interações guardadas para apagar, inclusive um id copiado do log, o orçamento do v2 e o áudio experimental, desligado e ligado só depois do aviso confirmado. As regras estão no RemixCore (`AjustesDaQualidade`, `ResumoDaSessaoV2`, `lerLint` e `FichaDaSkill`). Teste: `InterfaceV2Tests` (7): vermelho em stubs (7 de 7, e 2 de 3 do `PipelineV2Tests`), depois verde. O app compila (`swift build`); a tela não foi conferida por clique
    - _Requirements: 24.2, 31.4, 35.6, 43.1, 50.5, 53.3_

- [ ] 41. Q4 · Sessões reais e A/B do planejador
  - [~] 41.1 **Parada para o usuário:** sessão real do planejador v2
    - O agente avisa que custa dinheiro e só roda o teste de 40.5 com autorização explícita; o usuário também pode rodar e trazer a saída
    - 2026-12-05 (R17): perguntado, o usuário não autorizou agora a sessão paga; nada foi chamado. O `GeminiV2RealTests` segue escrito e não rodado
    - _Requirements: 38.3, 40.1_
  - [~] 41.2 **Parada para o usuário:** áudio experimental
    - Só o usuário decide ligar o envio de trechos ao Google, em Ajustes ▸ Qualidade, depois do aviso; o agente nunca liga a opção
    - Sem o áudio ligado, a concordância dos vereditos de áudio (M6) fica registrada como não medida
    - _Requirements: 43.1, 50.5_
  - [~] 41.3 Medições M4, M5 e M6 (`Tests/RemixCoreTests/MedicaoV2Tests.swift`)
    - Tempo de uma prévia de até 32 compassos e do verificador com cache quente; tokens por sessão com e sem `store` e com e sem áudio, lidos dos registros das sessões que o usuário rodou; concordância dos vereditos de áudio com o ouvinte, se houver; revisar o orçamento inicial com esses números
    - M4 feita em 2026-12-05 (R17, `a76c7d3`): `MedicaoV2Tests` (`REMIX_MEDIR=1`), no alvo do motor e não em `RemixCoreTests`, porque as músicas reais (`MusicaReal`) só estão lá. Em "Guess" (entradas de 27/11), pelo `MotorDasFerramentasNativo` e o `Verificador`, o mesmo caminho da sessão: a prévia de `build_1`+`drop_1` (16 compassos) levou 2,34 s com o cache frio e 1,84 s com o quente; o `verificar_plano` (render inteiro de 84 compassos e o verificador, cache quente) levou 10,56 s e aprovou. Log em `.build/tmp/r17/h-m4.log`
    - Falta: M5 (tokens por sessão) sai dos registros das sessões reais da 41.1, que o usuário não autorizou em 05/12/2026; M6 (concordância dos vereditos de áudio) só existe com o áudio experimental da 41.2, que só o usuário liga. Sem eles, o orçamento inicial do v2 não foi revisto
    - _Requirements: 52.1, 52.4_
  - [~] 41.4 **Parada para o usuário:** A/B entre o planejador clássico e o v2
    - Os planos das quatro músicas pelos dois planejadores, com o mesmo perfil de motor, exigem sessões reais com o Gemini; o agente prepara depois da autorização do usuário e para
    - O usuário faz a sessão de preferência; o agente registra o resumo trazido por ele
    - 2026-12-05 (R17): sem autorização para as sessões pagas (a mesma resposta da 41.1), os planos do v2 não foram gerados. O `prepararAB` já aceita o par clássico contra v2 (versões de plano diferentes, flags iguais)
    - _Requirements: 44.7, 49.5_
  - [~] 41.5 Revisão das skills pelo A/B (`Sources/RemixCore/Recursos/Skills/`)
    - Regras que não ajudaram saem ou viram `heurística` com aviso; versões e `manifesto.json` atualizados
    - _Requirements: 45.2, 49.5_

- [~] 42. Checkpoint da Q4
  - Critério de saída: toda regra das skills passa na política de evidência (Propriedade 31); Propriedades 30, 32 e 36 passam; o v2 melhora o sintoma 5 no A/B sem piora nos outros; a concordância dos vereditos de áudio aparece no resumo, se o modo experimental foi usado
  - Garantir que todos os testes passam e perguntar ao usuário se surgirem dúvidas
  - _Requirements: 49.5_

### Q5: consolidação do v2

- [ ] 43. Q5 · Consolidação
  - [x] 43.1 Teste das flags aprovadas juntas (`Tests/RemixMotorTests/CombinacaoDeFlagsTests.swift`)
    - Com todas as flags aprovadas ligadas, os buses fora da união dos `busesAlterados` ficam iguais aos do render sem flags, e a Propriedade 27 continua passando
    - Feito em 2026-12-04 (R16, `970d8b3`; só código e teste, sem escuta). A premissa "flags aprovadas" ainda é vazia: as 14 flags do catálogo do motor estão `experimental`, porque os A/B de 34.3 a 36.16 são do usuário; e com todas as flags juntas a união dos buses cobre todos os buses, então o caso "todas juntas" da Propriedade 28 não confere isolamento. Por decisão do condutor (opção B), `CombinacaoDeFlagsTests` tem duas partes, ambas lidas do catálogo: as flags aprovadas (`aprovada` ou `padrao_do_v2`) ligadas juntas, vazia até o primeiro A/B aprovar uma flag; e o pior caso de qualquer conjunto aprovado: para cada bus do render e o MIDI, todas as flags que não o declaram (a F-GRADE-LOCAL também, pelo Requisito 49.4) ligadas juntas, com os detalhes que pedem correção e a grade travada (8 conjuntos). Em 7 casos (3 planos da paridade e os 2 primeiros sorteados da Propriedade 27, com stems reais e mudos), todas as flags do conjunto ficam efetivas, os buses fora da união ficam iguais ao render sem flags, bit a bit, o MIDI fica igual byte a byte quando nenhuma declara `midi`, todo conjunto muda algum bus, e a base sem flags é a do render de antes da Q2 (Propriedade 27). Três mutantes temporários foram pegos (26 falhas): o ganho da voz tirado da música com as flags quando a F-FX-SEM-SUB e a F-CHOPS-LIMITE estão juntas, o MIDI transposto com as duas e o catálogo com as duas aprovadas; a Propriedade 28 seguiu verde com eles. O teste não roda cada subconjunto (2^14): quando um A/B aprovar flags, a primeira parte roda o conjunto exato. Relatório: `.kiro/reports/q5-r16-relatorio.md`
    - _Requirements: 36.1, 49.6_
  - [~] 43.2 **Parada para o usuário:** A/B do conjunto
    - O agente prepara duas sessões: com todas as flags aprovadas contra sem flags, e com as flags aprovadas e o planejador v2 contra sem flags com o clássico (a segunda pode reaproveitar os planos de 41.4, ou pedir novas sessões reais com autorização)
    - O usuário faz as sessões; o agente registra os resumos trazidos por ele
    - R17 (05/12/2026): ainda sem flags aprovadas (das 4 sessões de flags respondidas, nenhuma passou pela regra; ver 34.7, 34.9, 36.4 e 36.12), então não há conjunto a comparar. O código já serve: cada lado do `PedidoDeVersoesAB` leva as próprias flags (`091f576`), então "todas as aprovadas contra sem flags" é um pedido com a mesma versão do plano nos dois lados
    - _Requirements: 44.7, 49.6_
  - [~] 43.3 Revisão dos limiares (`Sources/RemixCore/Recursos/Skills/limiares.json`)
    - Atualizar os limiares calibráveis com os resultados das sessões, com origem e data novas
    - _Requirements: 45.1_
  - [~] 43.4 Promoção do v2 (`Sources/RemixCore/Qualidade/`, `Sources/RemixCore/State/Pipeline.swift`)
    - Só se 43.2 aprovou: flags aprovadas viram `padraoDoV2` e ficam ligadas por padrão, e o modo Automático passa a usar o planejador v2; desligar as flags e o planejador clássico continuam possíveis para A/B
    - _Requirements: 49.6_

- [~] 44. Checkpoint da Q5
  - Critério de saída: o conjunto melhora em A/B cada sintoma tratado pelas flags aprovadas, sem piora nos outros, antes de o `v2` virar padrão
  - Garantir que todos os testes passam e perguntar ao usuário se surgirem dúvidas
  - _Requirements: 49.6_

- [ ] 45. Planejador Claude pelo Claude Code (design aprovado pelo usuário em 2026-12-05: `docs/superpowers/specs/2026-12-05-planejador-claude-code-design.md`)
  - [x] 45.1 Spike do `claude` instalado (`docs/spikes-claude-code.md`)
    - Com o `claude` 2.1.337 e o login da assinatura, conferir os flags da seção 5.3 do design: só o servidor `remix` (MCP por HTTP com token), nenhuma ferramenta embutida, nenhum `CLAUDE.md`, hook, plugin, comando ou MCP do usuário, sessão não gravada, cobrança na assinatura (`apiKeySource`); registrar o que divergir e trazer ao usuário só se mudar o isolamento ou a cobrança
    - O usuário autorizou o spike em 2026-12-05 ("aprovado, pode seguir"); usa o modelo mais barato e prompts mínimos
    - Feito em 2026-12-05: tudo como o design (assinatura, só o `remix`, nenhum hook, comando, skill, memória ou `CLAUDE.md` do usuário, sessão não gravada). Acréscimos para o servidor: responder `-32601` ao `server/discover`, ecoar o `protocolVersion` (`2025-11-25`), 405 ao `GET`; uma chamada de modelo por `message.id` novo
  - [x] 45.2 Localizador e argumentos (`Sources/RemixCore/Platform/ClaudeCode.swift`, `Tests/RemixCoreTests/ArgumentosDoClaudeCodeTests.swift`)
    - `LocalizadorDoClaudeCode` (caminho, versão e `claude auth status` sem o e-mail) e o argv e o ambiente exatos da sessão (sem `ANTHROPIC_*`, com `CLAUDE_CODE_DISABLE_AUTO_MEMORY=1`), o `--mcp-config` num arquivo temporário 0600; o `--max-turns` com o teto de chamadas de modelo (conferido no spike: exato, `error_max_turns` e código 1)
  - [x] 45.3 Servidor MCP local (`Sources/RemixCore/Qualidade/Ferramentas/ServidorMCPLocal.swift`, `Tests/RemixCoreTests/ServidorMCPLocalTests.swift`)
    - HTTP só em `127.0.0.1`, token por sessão, JSON-RPC (`initialize`, `notifications/initialized`, `ping`, `tools/list`, `tools/call`) repassado às `FerramentasV2`, sem `ouvir_previa`, chamadas serializadas, avisos ao supervisor
    - Feito: o servidor é genérico (`FerramentasDoServidorMCP`) e recusa um nome fora da lista antes de chegar à ferramenta; a ponte para as `FerramentasV2` (sem `ouvir_previa`, serializada, com os avisos ao supervisor) fica na 45.5
  - [x] 45.4 Executor e eventos (`Sources/RemixCore/Platform/ExecutorDoClaudeCode.swift`)
    - O processo real (`Process`, `SIGTERM` e `SIGKILL` em 5 s) e o simulado; o leitor do `stream-json` (init, assistant, user, result) e os erros (`ErroDoClaudeCode`)
    - Feito: `ExecutorDoClaudeCodeTests` lê a saída real do spike (`Tests/RemixCoreTests/Suporte/SaidaDoClaudeCode.swift`, só a pasta de trabalho trocada) e roda o processo real com scripts de shell; o simulado que fala com o servidor MCP fica com os testes da 45.5
  - [x] 45.5 O planejador e o supervisor (`Sources/RemixCore/Planejamento/PlanejadorClaudeCode.swift`, `Tests/RemixCoreTests/LoopClaudeCodeTests.swift`)
    - **Análogo da Property 32**: sessões sorteadas com o executor simulado e o servidor de verdade param na ordem do Componente 11, respeitam os orçamentos, sempre encerram o processo e apagam a pasta temporária; inatividade de 5 min; o `sessao-llm.jsonl` com `"provedor": "claude-code"`
    - Feito: a propriedade (150 sessões sorteadas, as 5 paradas ocorrem) e 11 testes de caso (sessão verificada passo a passo, teto do `--max-turns`, o teto ignorado pelo `claude` e parado pelo supervisor, login fora da assinatura, isolamento, erros do `result`, inatividade, cancelamento). As paradas 2 e 3 são conferidas depois de cada ferramenta (o Gemini confere depois do lote); o `_meta` `claudecode/toolUseId` da chamada faz a linha do modelo sair antes da das ferramentas dele
  - [x] 45.6 Pipeline (`Sources/RemixCore/State/Pipeline.swift`, `Sources/RemixCore/Planejamento/PlanejadorAgentico.swift`, `Tests/RemixCoreTests/PipelineClaudeCodeTests.swift`)
    - `PlanejadorAgentico`, `TipoDePlanejador.claudeCode`, `OrigemDoPlano.claudeCode`, `FabricaDoClaudeCode`; o mesmo caminho do `.geminiV2` (detalhes, verificador com reparo, revisão, versão do plano e Diagnóstico)
    - Feito: o protocolo `PlanejadorAgentico` (o Gemini v2 e o Claude atrás dele; o `transporteGravado` é `nil` no Claude); `.claudeCode` pelo mesmo ramo do `.geminiV2`, com a conferência do `claude` (achado, login, assinatura) antes de separar e analisar, a versão do plano `claude-code` com o apelido do modelo, e a revisão numa sessão nova com o orçamento que sobrou. O `.claudeCode` nunca lê a chave do Gemini (cofre que conta as leituras, zero). O resumo da sessão e o `ResultadoDoPlanejamentoV2` ganham o `provedor`; a linha do registro só traz a chave quando não é o Gemini, então o formato do Gemini não muda. Testes: sessão completa, conferência que falha (sem login, sem `claude`, fora da assinatura: nenhuma etapa roda e nenhum processo sobe) e a revisão com portão suave que reprova
  - [x] 45.7 Interface (`Sources/RemixStudio/Views/`, `Sources/RemixCore/Platform/SituacaoDoClaudeCode.swift`, `Tests/RemixCoreTests/InterfaceClaudeCodeTests.swift`)
    - Planejador ▸ "Claude (Claude Code)"; Ajustes ▸ Qualidade ▸ Claude Code (caminho, versão, login sem e-mail, modelo e esforço, aviso de cobrança por uso); aviso da primeira sessão; áudio "não se aplica ao Claude"; Diagnóstico
    - Feito: a regra de cada tela fica no núcleo, com teste: `AjustesDaQualidade` ganha modelo (Opus por padrão), esforço, caminho e o aviso confirmado (o JSON de antes abre com os padrões; o job recebe os três, com o caminho em branco virando nulo) e `precisaDoAvisoDoClaude` (só `.completo` e `.planejar` sem plano manual, e uma vez); `SituacaoDoClaudeCode` lê o caminho, a versão e o login (assinatura e plano, nunca o e-mail nem a organização, conferido com um `claude` falso em script) e avisa quando o login não é o da assinatura (cobrança por uso, sessão recusada). Telas: o seletor do Planejador, a seção Claude Code em Ajustes ▸ Qualidade (lê o `claude` sem gastar a cota), o aviso da primeira sessão (diálogo antes de o job entrar na fila), o áudio "não se aplica ao Claude" e o Diagnóstico com "Sessão do Claude". As telas compilam, mas não foram conferidas por clique (como na 40.6)
  - [ ] 45.8 **Parada para o usuário:** sessão real (`Tests/RemixCoreTests/ClaudeCodeRealTests.swift`, `REMIX_TESTE_CLAUDE=1`)
    - Gasta a cota da assinatura: só com autorização explícita; plano válido, orçamento respeitado, registro completo e o Claude Code do usuário fora da sessão
    - Pronto para rodar: o teste está escrito e compila (pulado sem a variável). Confere o plano, o orçamento, uma linha por chamada de modelo e por ferramenta, `origem_da_chave` none (assinatura), só as 7 ferramentas `mcp__remix__*` (sem `ouvir_previa`) e que o e-mail do login e o token do servidor não estão no registro. Roda uma sessão, com o modelo de `REMIX_TESTE_CLAUDE_MODELO` (padrão sonnet). Não rodou: aguarda a autorização do usuário (a do spike 45.1 não vale)
  - [ ] 45.9 Suíte inteira pela trava e o relatório
    - A suíte inteira passou antes da sessão real (motor: 308 testes em 83 suítes; núcleo: 358 testes em 69 suítes; os testes reais, de medição e de sessões A/B pulados). Falta repetir só se algum código mudar depois da 45.8, e o relatório com o resultado da sessão real

- [ ] 46. Partitura, produtor proativo (ReAct), paleta 2 e roteamento (design aprovado pelo usuário em 2026-12-08: `docs/superpowers/specs/2026-12-08-partitura-react-instrumentos-design.md`)
  - [x] 46.1 A partitura no núcleo (`Sources/RemixCore/Models/Partitura.swift`, `Tests/RemixCoreTests/PartituraTests.swift`)
    - O formato fechado e a validação nos dois modos (agente e derivada), a leitura e a escrita em JSON, a derivação a partir do plano, a diferença de estrutura (seções, compassos, fontes, ordem e `bpm`), a orquestração de cada seção do plano por naipe e a regra de risco conferido (só por chamada depois do registro; no esticamento, o `bpm_alvo` da partitura)
    - **Propriedade:** a partitura derivada de qualquer plano válido valida no modo derivado, não tem diferença de estrutura nem de orquestração com o plano, e o modo derivado é recusado numa partitura do agente
    - Feito: 11 testes (26 casos do formato fechado, 12 da regra de risco, a propriedade com o corpus da validação e 300 planos sorteados com sintes e chops). Os 6 mutantes temporários (arpejo como harmonia, esticamento sem o bpm, derivada com riscos, estrutura sem a fonte, batida fraca ignorada, origem sem conferência) reprovaram
  - [x] 46.2 A partitura em cada versão do plano (`Models/Projeto.swift`, `Persistencia/RepositorioDeProjetos.swift`)
    - `VersaoDoPlano.partitura` opcional (as versões antigas abrem iguais); toda versão nova grava `planos/NNNN-origem.partitura.json`: a derivada nas origens sem agente; a do agente nas do v2 e do Claude (na 46.4)
    - Feito: `salvarVersaoDoPlano` ganha `partitura:` (no protocolo; a sobrecarga curta passa nula) e grava a derivada quando o plano decodifica e tem seções; `carregarPartitura` lê a gravada ou deriva na hora numa versão antiga; a falha ao gravar o projeto apaga o plano e a partitura; o caminho passa pela conferência dos caminhos do projeto. `PartituraNaVersaoTests` (6), com 2 mutantes (sem limpeza, sem derivação) reprovados. Até a 46.4, as versões do v2 e do Claude também levam a derivada
  - [x] 46.3 A aba Partitura (`Sources/RemixStudio/Views/`), só de leitura, com a regra da tela no núcleo e teste
    - Feito: `QuadroDaPartitura` no núcleo (origem, conceito, gancho, uma coluna por seção com energia, função e fonte, uma linha por naipe e os riscos), com 2 testes; `PartituraView` no cartão Plano, atrás de um seletor "Plano JSON | Partitura", lendo a partitura da versão atual. A tela compila, mas não foi conferida por clique (como na 40.6 e na 45.7). A situação de cada risco entra na 46.6. Suíte do núcleo inteira verde: 377 testes em 72 suítes
  - [ ] 46.4 **Espera a 45.8 rodar ou ser dispensada pelo usuário:** a ferramenta `registrar_partitura` e a trava em `registrar_plano` nas `FerramentasV2` e no servidor MCP; a partitura no estado da sessão (sem contar como registro), na revisão e no resultado; os geradores da Propriedade 32 e do análogo do Claude registram a partitura antes; o `ClaudeCodeRealTests` com 8 ferramentas
  - [ ] 46.5 A skill `partitura-e-orquestracao` e as regras da partitura no lint (naipe que não toca, instrumento fora da partitura, risco não conferido), com os limiares em `limiares.json` e o bundle 0.2.0
  - [ ] 46.6 ReAct: o `PROMPT_SISTEMA_V2` e o `fluxo-do-produtor` 0.2.0 (o ciclo, a ordem nova e o gancho), o texto do modelo no registro com até 2.000 caracteres e o Diagnóstico (a partitura, os riscos e as chamadas sem pensamento)
  - [ ] 46.7 **Parada para o usuário:** sessão real (Gemini v2 e/ou Claude) com a partitura; só com autorização
  - [ ] 46.8 Paleta 2 atrás da `F-PALETA-2` (motor, schema, validação, MIDI, skills), com as fixtures de hoje intactas sem a flag
    - [x] 46.8a O motor: a flag, os sintes `pad`, `stab`, `lead`, `acid` e `sino`, o baixo `reese`, o `tratamentoDe`, os programas do MIDI e a recusa sem a flag no render e no MIDI
      - A recusa vem depois de resolver as flags (`flags::conferirPaleta2`), porque o resolvedor precisa do plano lido: o leitor do plano aceita os valores novos e a conferência os recusa sem a flag, com a mensagem da seção
      - Os enums do Swift ganham os valores no fim, com `paleta1`; quem sorteia a paleta de sempre usa `paleta1`, nunca `allCases` (os planos sorteados da paridade não mudam). A validação do Swift continua recusando a paleta 2 até a 46.8c
      - Feito: `Paleta2Tests` (10 testes: o catálogo, a forma de cada sinte em 4 acordes, o timbre, o reese, as impressões fixas, a mensagem de sempre do `tocar`, a recusa no render e no MIDI, a flag sozinha sem mudar nenhum bus, onde cada valor toca comparado ao piano e ao slap, e os programas do MIDI). Três mutantes temporários (sem a recusa no render, o reese fora da paleta, o MIDI polifônico) reprovaram. Suíte inteira do motor verde, 318 testes em 84 suítes, com a paridade do Python e a Propriedade 27 bit a bit; núcleo verde, 377 testes
    - [x] 46.8b Os efeitos (`downlifter`, `prato_reverso`, `parada_de_fita`, `eco_no_vocal`, `gate_ritmico`), com os buses de cada um decididos e declarados na flag
      - Decidido no design (seção 5.3, decisões da 46.8b): o downlifter e o prato no `fx`, a parada de fita na base inteira (como a pausa), o eco na voz e o gate na harmonia e nos sintes, antes do tratamento; a flag declara todos os buses do render, o `midi` e o master. `parada_de_fita` com `pausa_antes_do_drop` na mesma seção é recusada
      - Feito: `Paleta2Tests` com 13 testes (mais 3: os buses que cada efeito muda, o som de cada um medido na grade e a parada com a pausa recusada; o catálogo declara os buses novos e a recusa sem a flag cobre os efeitos). Três mutantes temporários (sem a recusa dos efeitos, a parada de fita fora dos buses de instrumento, sem o gate) reprovaram. Suíte inteira do motor verde, 321 testes em 84 suítes, com a paridade do Python e a Propriedade 27 bit a bit
    - [x] 46.8c O núcleo: a validação com as flags (`validarPlano(…, flags:)`, padrão vazio, que recusa), as listas da paleta 2 separadas das de hoje (as mensagens de hoje não mudam), o schema de `obter_schema_plano` só com a flag, as chamadas que engolem a validação (lint, reparos do verificador, ferramentas, revisão) com as flags, e o vocabulário da partitura derivada com a paleta 2
      - Feito (decisões no design, seção 5.3, decisões da 46.8c): sem a flag, um valor da paleta 2 tem a mensagem que diz a flag e o desconhecido a de sempre. As flags chegam ao pipeline (plano e revisões), ao editor do plano (as flags da Saída), ao lint, aos reparos do verificador e às ferramentas `lint_musical`, `registrar_plano` e `previa_secoes`. Ficam sem elas o planejador v1 e a importação do Python. `parada_de_fita` com `pausa_antes_do_drop`, ou com o `breque`, é recusada também aqui (e o `breque` com ela, no motor). A partitura aceita a paleta 2 no vocabulário; a do agente é conferida contra a flag na 46.4. `Paleta2NucleoTests` com 8 testes, um deles com 11 casos; a propriedade da derivação da partitura sorteia a paleta 2. Seis mutantes temporários (a flag ignorada na validação, o schema sem a paleta, o lint sem as flags, o vocabulário sem o reese, a mensagem sem a flag, o editor sem as flags) reprovaram. Suíte inteira do núcleo verde, 385 testes em 73 suítes. A tela não foi clicada
      - Depois, a recusa do `breque` com a `parada_de_fita` (no motor, na leitura do `breque`; no núcleo, no campo): `Paleta2Tests` com 14 testes, dois mutantes temporários reprovados. As duas suítes inteiras de novo, verdes: o motor com 322 testes em 84 suítes, o núcleo com 385 em 73
    - A referência `references/paleta-2.md` das skills entra na 46.5, junto do pacote 0.2.0: entrar antes mudaria o manifesto duas vezes e deixaria a referência ao alcance do `carregar_skill` sem a flag
    - Também na 46.5, junto da referência: o `prato_reverso` e a `parada_de_fita` nos efeitos de tensão do lint (L-EMPILHAMENTO, L-BUILDS-IGUAIS), e a parada contando como a pausa na L-ROLO-E-BREQUE
  - [ ] 46.9 **Parada para o usuário:** A/B pelo ouvido da paleta 2
  - [ ] 46.10 Roteamento e orquestração do agente (leitura (a) do design, seção 5.4)

- [ ] 47. Evoluções arquiteturais (design de 2026-12-09: `docs/superpowers/specs/2026-12-09-evolucoes-arquiteturais-design.md`; o usuário pediu a implementação e fechou as decisões das Frentes C1, C2, D, E1 e E3 em 2026-12-09). Começa pela Fase 2 do design
  - [x] 47.1 Frente B, bateria e baixo, no motor e no núcleo: a `F-GROOVE-SIMBOLICO` (`render/flags/groove_simbolico.{hpp,cpp}`), com os fills por kit só com as peças que existem (house: caixa do rolo, clap e hat; funk: perc e clap), a variação da segunda metade, os acentos e o micro-timing do hat e do perc (o kick e o clap nunca saem da grade) e as notas de aproximação do baixo (com a batida nova no passo 15 a partir de `variacao` 0,5), no render e no MIDI pelas mesmas funções; o PCG64 de `comum/pcg64` semeado pelo nome da seção, o compasso, o papel e o passo. O campo `groove` do formato 2 (`CampoDoFormato2.catalogo` e o `camposDoPlano` da flag), validado mesmo sem a flag e ignorado com o aviso no motor sem ela; o schema de `obter_schema_plano` só com a flag. Sem a flag, tudo bit a bit igual (Propriedade 27); os buses declarados são todos os do render, o `midi` e o master (Propriedade 28)
    - Feito: `GrooveSimbolicoTests` no motor (12 testes: o catálogo, o kick e o clap na grade, os fills por kit, onde não há fill, os acentos e o micro-timing, o determinismo, a variação, a aproximação do baixo, a propriedade com 300 casos, o render, o MIDI e o breque no último compasso) e `GrooveDoPlanoTests` no núcleo (5). Doze mutantes temporários (M13 a M24) reprovaram. Decisões no design, seção 9, "Decisões da construção da 47.1"
  - [x] 47.2 Frente B, sintes: o micro-timing dos arpejos e o polimento da condução de vozes (a penalidade abaixo de Fá3 com baixo na seção e a dobra na oitava de cima na segunda metade das seções de 16 compassos com `variacao >= 0,6`)
    - Feito: `GrooveDosSintesTests` (5 testes: a condução com o piso, a dobra, o micro-timing só do arpejo, o render e o MIDI). Quatro mutantes temporários (sem a penalidade do piso, a dobra na seção inteira, o micro-timing em toda camada, o MIDI sem o micro-timing) reprovaram. Decisões no design, "Decisões da construção da 47.2"
  - [x] 47.3 Frente C1 no motor: os detalhes `harmonia_viterbi` (meio compasso, 25 estados, transições funcionais, Viterbi, `tom_viterbi`) em `rm_detalhar_analise`, sem mudar a `Analise` v1 nem as fixtures dos detalhes de hoje
    - Feito: `HarmoniaViterbiTests` (6 testes: as transições, a progressão limpa com pausa, a troca no meio do compasso, o baixo que desempata, o tom relativo pelo refrão e a cadência, e a música sintética com pelo menos 80% dos compassos iguais aos da v1; nela saem 52 de 53, em Lá menor com confiança 0,567). Quatro mutantes temporários (a troca no meio sem custo a mais, sem o bônus do baixo, o refrão sem peso, o silêncio não forçado) reprovaram. Decisões no design, "Decisões da construção da 47.3"
  - [x] 47.4 Frente C1 no render, no MIDI e na inspeção (decisão do usuário): a `F-HARMONIA-VITERBI` aplica os acordes de meio compasso só às camadas com `seguir_original`, não troca o tom do render em silêncio, o baixo continua com as `notas_baixo` (e a F-BAIXO-ROBUSTO) e só preenche as lacunas; `inspecionar_analise` (harmonia e confiança) mostra o `tom_viterbi` e os acordes
    - Feito: `HarmoniaViterbiRenderTests` no motor (5 testes: o catálogo, os acordes da camada por metade, as lacunas do baixo, a flag ignorada com o aviso ou recusada com o acorde mal formado, o render e o MIDI) e `InspecaoViterbiTests` no núcleo (2: a leitura dos detalhes e a inspeção com e sem a flag); os detalhes sintéticos de `quePedemCorrecao` ganham a harmonia de Viterbi. Seis mutantes temporários (os sintes sem a segunda metade, o acorde antes da nota da análise, o render e o MIDI sem os acordes, sem conferir o tamanho, a inspeção sem a flag) reprovaram. Os mutantes rodaram num worktree separado (`/Users/thiagosouza/remix-llm-47`), porque o commit `886e6e1` levou o M37 do repositório principal (o MIDI passava `nullptr` no lugar dos acordes); a linha certa está de volta no `ponte/midi.cpp`, sem commit. Decisões no design, "Decisões da construção da 47.4". As suítes inteiras ficam para o fim da 47
  - [ ] 47.5 **Parada para o usuário:** os dois A/B pelo ouvido da Parada 2 (um da `F-GROOVE-SIMBOLICO`, outro da `F-HARMONIA-VITERBI`)
  - [ ] 47.6 Fase 1 do design (Frente A: `editar_secao` 1-based, o delta, o detector de leitura sem avanço e o recibo da partitura): espera a 45.8 e a `registrar_partitura` da 46.4, porque muda a lista de ferramentas
  - [ ] 47.7 Fase 3 do design (Frente D: o roteador com o `FoundationModels`, a `propor_naipe` como 10ª ferramenta e o `PlanejadorLocalFoundationModels` opcional): espera a 45.8 e fecha a 46.10, porque muda a lista de ferramentas e o que o agente vê
  - [ ] 47.8 Fase 4 do design (Frentes C2 e E1, decididas pelo usuário: o Beat This! preservando `nCompassos()` e o HTDemucs de 4 stems em CoreML FP16): o `GerenciadorDePesos` com vários artefatos e os downloads, cada um só com a confirmação do usuário; a conversão com o `coremltools` precisa de um ambiente Python fora do build
    - Em andamento: o código das duas frentes está pronto, sem os modelos de verdade. Baixar e converter o checkpoint do Beat This! e o do HTDemucs, e escolher onde publicar os `.mlmodelc.zip`, são decisões do usuário; os descritores de `ModelosOpcionais` ficam nulos até lá. C2: a `F-GRADE-NEURAL` (`render/flags/grade_neural.{hpp,cpp}`, precedência sobre a F-GRADE-LOCAL), o log-mel do Beat This! conferido contra o torchaudio, as janelas de 30 s, o alinhamento que preserva o `nCompassos()`, o cache da grade e o `GerenciadorDePesos` com `.mlmodelc.zip`; testes `GradeNeuralTests` (4), `GradeNeuralNucleoTests` (7) e `GradeNeuralNoPipelineTests`. E1: o `SeparadorCoreML` (`Audio/SeparadorCoreML.swift`: a interface provisória lida da descrição do modelo, os blocos com sobreposição de um quarto, a conferência da memória antes de abrir o modelo, a saída lida pelos strides em Float32 e Float16), o cache `stems/htdemucs-coreml/<chave>` separado do nativo, `TipoDeSeparador.demucsCoreML` gravado no projeto e o pipeline sem download; testes `SeparadorCoreMLTests` (7) e `SeparadorCoreMLNoPipelineTests` (1). Ficam para depois o seletor na Fonte, o separador no A/B (Parada 4) e o segundo estágio. Mutantes temporários M58 a M63 (C2) e M64 a M73 (E1) reprovaram. Decisões no design, "Decisões da construção da 47.8"
    - Os modelos de verdade (10/12/2026, com a autorização do usuário para baixar os dois checkpoints): os conversores `tools/conversao-coreml/converter_htdemucs.py` e `converter_beat_this.py` (README com as versões, os SHA-256 e as medidas), os zips `htdemucs-4s-fp16-v1.mlmodelc.zip` e `beat-this-small-fp32-v1.mlmodelc.zip` em `tools/conversao-coreml/saida` (fora do git) e o `ModelosReaisTests` (só com `REMIX_MODELOS_REAIS`). C2: o Beat This! publicado em FP32; as janelas copiadas do `split_predict_aggregate` (as de 30 s perdiam 13 de 94 downbeats); na música inteira, 308 de 308 beats e 96 de 96 downbeats do beat_this. E1: o STFT dentro do modelo como convolução real; a normalização da música inteira no `SeparacaoEmBlocos`; o modelo na CPU (a GPU e a Neural Engine são mais lentas); o FP16 a 33 dB ou mais do PyTorch nos mesmos blocos, em 27 s contra 228 s do htdemucs-cpp. Mutantes temporários M74 a M81 (a normalização, as janelas e a CPU por padrão) reprovaram. Suíte inteira verde no worktree `remix-llm-47` em 10/12/2026, das 08:15 às 08:38: 372 testes em 93 suítes no motor (987 s) e 427 em 85 no núcleo (389 s), nenhum `✘`; o `ModelosReaisTests` (2 testes, 276 s) passou à parte com `REMIX_MODELOS_REAIS`. **Publicação (10/12/2026, decisão do usuário):** publicados em GitHub Releases (`https://github.com/thethiago27/remix-llm/releases/tag/modelos-v1`) e registrados com URL, bytes e SHA-256 em `ModelosOpcionais.swift`. Decisões no design, "Os modelos de verdade, 47.8"
  - [ ] 47.9 Fase 5 do design (Frente E3: `F-SAT-NEURAL` com o pipeline próprio de treino em `tools/treino-bnns/`; Frente E2 `F-BUSES-MIX` removida por decisão do usuário em 10/12/2026 em favor de `F-VOZ-ESTUDIO` e `F-MASTER-ESTUDIO`)
    - Em andamento: a E3 está pronta e publicada; `F-BUSES-MIX` foi descartada por preferência às novas `F-VOZ-ESTUDIO` e `F-MASTER-ESTUDIO`. Falta apenas a validação auditiva (Parada 5).
      - A `F-SAT-NEURAL` (`render/flags/sat_neural.{hpp,cpp}` e `efeitos/saturacao_bnns.{hpp,cpp}`) roda o BNNS Graph com o overlap-save de 512 amostras. O bus entra a −18 dBFS e volta ao RMS que tinha. A flag tem precedência por bus sobre a F-GRAVE-SAT-MULTIBANDA no funk.
      - O campo `saturacao` é o primeiro campo da raiz do formato 2 (`CampoDoFormato2.Nivel`, `camposDaRaiz` no motor). Os pesos vão em `pesos_saturacao`, e o pipeline os passa ao render e às prévias.
      - O pipeline de treino fica em `tools/treino-bnns`: a TCN de 34.850 parâmetros, as cadeias de referência, o treino e a exportação conferida pelo código do motor. O primeiro treino deu ESR de 0,0248 (calor), 0,0187 (fita) e 0,0189 (clube), com o motor e o PyTorch a menos de 2,1e-7.
      - **Publicação (10/12/2026, decisão do usuário):** `sat-bnns-v1.mlmodelc.zip` (425.741 bytes, SHA-256 `c0ac3ca4…`) publicado em GitHub Releases (`https://github.com/thethiago27/remix-llm/releases/tag/modelos-v1`) e registrado em `ModelosOpcionais.saturacaoNeural`.
      - Testes: `SaturacaoNeuralTests` (7) no motor e `SaturacaoDoPlanoTests` (4), `SaturacaoNeuralNoPipelineTests` (1) e o teste dos pesos da saturação no núcleo. O isolamento das flags (Property 28) passa com o catálogo de 22 flags, já com as do outro agente.
      - Mutantes temporários M40 a M57 reprovaram. Decisões no design, "Decisões da construção da 47.9".
  - Suítes inteiras de 09/12/2026, no worktree `/Users/thiagosouza/remix-llm-47`, com o código juntado ao do outro agente (sem commit; as duas árvores iguais):
    - Motor: 372 testes em 93 suítes, em 926,5 s.
    - Núcleo: 424 testes em 84 suítes, em 296,2 s.
    - Nenhum `✘`. Ficaram de fora as 5 suítes de cada lado ligadas por variável de ambiente.
    - A primeira rodada teve 4 testes reprovados, todos da 47: as listas fixas do catálogo do formato 2 (`GraveDoPlanoTests` e `GrooveSimbolicoTests`), o manifesto das fixtures sem os modelos CoreML sintéticos e o `CombinacaoDeFlagsTests` sem os pesos da saturação e sem a precedência das grades.

- [ ] 48. Master Dolby Atmos (ADM BWF) com diretor espacial neural (design aprovado pelo usuário em 10/12/2026, com as correções da revisão técnica: `docs/superpowers/specs/2026-12-10-dolby-atmos-espacial-neural-design.md`). Código e testes no worktree `/Users/thiagosouza/remix-llm-48`; commit só quando o usuário pedir
  - [x] 48.1 O motor: os 8 sub-buses espaciais pedidos por `opcoes.buses` (ABI 7 intacta), com `bateria_aereos` e `vocal_ambiencia` acompanhados e `bateria_chao` e `vocal_seco` por resíduo, as cópias `_espacial` com os efeitos de seção por um parâmetro próprio, fora das métricas e de `nomesDosBuses`
    - Testes (`SubBusesEspaciaisTests`): a matriz da seção 6 do design (house e funk; as flags da bateria, do esticamento, do groove e da voz; `reverb_no_vocal` e `eco_no_vocal`), com (a) os 7 buses, o master e as métricas v2 bit a bit iguais, (b) a reconstrução a `1e-6` e (c) a qualidade da separação; mutantes temporários
    - Feito em 10/12/2026: 7 testes verdes (reconstrução a ~6e-8; só hat e perc deixam 0,2–0,6% da energia no chão; depois que a voz para, o seco fica com < 1e-8 da energia, também com o `eco_no_vocal` da paleta 2 e a `F-VOZ-ESTUDIO`). A cauda da voz sai da saída final com o eco menos o seco vezes o ganho dele, exata qualquer que seja o eco. 10 mutantes temporários, todos mortos: as cópias pelas `outrasMusicas`, as cópias fora das varreduras, sem o passa-alta de 120 Hz, os aéreos da primeira passada com as peças, a cauda sem o eco, sem a cadeia de estúdio, sem o ganho, sem o swing e sem os ganhos por seção, e o hat e o perc fora dos aéreos
  - [x] 48.2 O núcleo: o campo opcional `espacial` (`abertura`, `movimento`, `altura`) em `Plano` e `SecaoDoPlano`, lido e escrito só quando presente, validado com as chaves fechadas, no schema de `obter_schema_plano`, e ignorado pelo render estéreo (o JSON que vai ao motor não o leva)
    - Feito em 10/12/2026: `EspacialDoPlano` (`Plano+Espacial.swift`), com `Plano.espacialResolvido(secao:)` (a seção sobre a raiz, a raiz sobre o padrão do kit); `paraDict()` grava o `espacial` antes dos campos do formato 2, sem pedir o `"formato": 2`; `paraDictDoMotor()` o tira; a validação vale sem flag, na raiz e na seção; o schema de `obter_schema_plano` o mostra sempre, e o do planejador clássico não muda. `EspacialDoPlanoTests` (6) e um teste de render em `SubBusesEspaciaisTests` (o master, os buses, o `render.json` e as métricas v2 bit a bit iguais com e sem o campo), mais as 17 suítes do plano e das ferramentas (86 testes) verdes. Mutante vivo, de propósito: mandar ao motor o `paraDict()` com o `espacial` não muda nada observável, porque o motor ignora chaves desconhecidas; o que se vê (o render bit a bit igual) está coberto
  - [x] 48.3 O `ExportadorADMBWF` (RF64, `ds64`, `bext`, `fmt `, `data`, `axml`, `chna`) em duas passadas, a conversão para 48 kHz, a normalização a −18 LUFS no fold-down 5.1 com o teto de −1 dBTP, e o validador estrito do perfil Dolby Atmos Master ADM em Swift, conferido contra o arquivo gravado
    - Feito em 10/12/2026, em `Sources/RemixCore/Espacial/`: `PalcoAtmos` (o bed 7.1.2, os 6 pares, a `CenaEspacialAtmos` e os `BlocosDoADM`, uma lista só para o `axml` e para a medição), `MedidoresAtmos` (o loudness da porta do pyloudnorm e o true peak 4× em streaming, e a `MedicaoDoPalco` do fold-down 5.1 e do LoRo, a mesma no exportador e no validador), `EscritorADM` (o `axml`, o `chna`, o `bext` e o `fmt`, com os IDs e os tempos por uma função cada), `ExportadorADMBWF` (as duas passadas, com os 22 canais em float num temporário, o `AVAudioConverter` de masterização, o dither TPDF sem tocar nos zeros e a troca de nome atômica) e `ValidadorADMBWF` (relê o arquivo: os chunks, o `fmt`, o `chna` contra o `axml` lido pelo `XMLDocument`, os vãos entre blocos, os canais do bed que devem ser mudos, e remede o LUFS e o true peak)
    - `ExportadorADMBWFTests`, 12 testes verdes: o loudness 5.1 a 4e-10 LU do `rm_medir_audio` do motor e o true peak a 4e-7 dB, os dois bit a bit iguais com blocos de 65.536, 997 e 7 quadros; o impulso no lugar depois da reamostragem; o arquivo no validador estrito; os mesmos bytes com blocos de 65.536 e 997 quadros; cada canal do bed e dos objetos a 2 LSB da conta do design; o CoreAudio (`AVAudioFile`) lendo as mesmas amostras; a projeção 5.1 (atrás +1,49 dB, no meio +0,81 dB); os três limites do ganho (`true_peak`, `boost_maximo`, silêncio); e o validador acusando arquivos estragados de propósito. 13 mutantes temporários, todos mortos
    - Mudança contra o texto do design (seção 8, item 17): os biquads (o filtro K e o passa-baixa do LFE) são uma conta escalar em forma direta II transposta, e não o `vDSP_biquad`, que muda o último bit conforme o tamanho do bloco
  - [x] 48.4 A cena: `CenaEspacialAtmos`, o extrator de features (`vDSP`), o `DiretorEspacialFallback`, a `GuardaFisicaEspacial`, as métricas espaciais, o `atmos.json` e o `atmos_features.bin`
    - Feito em 10/12/2026, com o contrato exato no Apêndice A do design (as batidas da `Grade::amostra` do motor, as 24 features com todos os pisos e o que o silêncio dá, a guarda, as métricas com as fórmulas das perdas, o `atmos.json` e o formato do sidecar): `ExtratorDeFeaturesEspaciais` (FFT de Hann periódica pela fórmula, em Double, guardada em Float32), `DiretorEspacial` (o protocolo, a `SaidaDoDiretorEspacial` [6, T, 5], o `DiretorEspacialFallback` dos priors do `L_prior` e a `GuardaFisicaEspacial`) e `MasterAtmos` (as `MetricasEspaciais`, o `SidecarDeFeaturesEspaciais` e o orquestrador, que cai no fallback com aviso sem diretor ou quando ele falha)
    - A guarda (Apêndice A.5): o cone da voz com margem de 0,01, maior que o limiar de fusão dos blocos, e a subida das duas pontas quando o segmento tocado cruza o cone; a zona vence o passo máximo, e a guarda conta os empurrões
    - `EspacialAtmosTests`, 9 testes verdes: as features a 3e-8 de uma segunda implementação do Apêndice A escrita no teste (com FFT recursiva própria), nos casos de canto (silêncio, ausente, mono, um lado só, polaridade invertida, batida curta, batida depois do fim); o seno de 1 kHz; as seções do plano; o fallback; a guarda com as três propriedades juntas e o cone conferido amostra a amostra no caminho dos `BlocosDoADM`; as métricas; o sidecar; e o "fallback gracioso" da seção 6 de ponta a ponta (o validador estrito com o limite lido do `atmos.json`, o aviso, o modelo, o cone no caminho lido do `axml` e o sidecar igual). 17 mutantes temporários, todos mortos (o da margem só depois de um caso com o bloco aberto duas batidas antes da voz)
  - [x] 48.5 O treino em `tools/treino-espacial/` (contrato, gerador multi-stem, `CrossStemSpatialTransformer`, as 6 perdas, o `--adm-ref`, a exportação CoreML conferida contra o PyTorch) e as fixtures de paridade das features em `Tests/Referencias/espacial-atmos/` (com o manifesto)
    - Feito em 10/12/2026, documentado no `tools/treino-espacial/README.md` (com as definições exatas das perdas): `contrato_espacial.py` (o Apêndice A em NumPy), `fallback.py` (o palco determinístico, a guarda e as métricas), `dados.py` (músicas sintéticas de house e funk com os 9 buses, seções, ausências e controles sorteados), `modelo.py` (82.885 parâmetros), `perdas.py`, `treinar.py`, `exportar.py`, `adm_ref.py` e `gerar_fixtures.py`
    - Paridade com o Swift: `ParidadeDasFeaturesEspaciaisTests` dá diferença 0,0 nas features, no fallback e na guarda; o `adm_ref.py --conferir` relê o `atmos_adm.wav` do app a 5e-7, com a fusão dos blocos emulada e o fim da última batida no fim da grade (Seção 8, item 19). As 26 fixtures estão no grupo `espacial_atmos` do manifesto
    - O peso do `L_balance` passou a 30 (Seção 8, item 20): com 1,2, o modelo saía com o triplo do desequilíbrio do fallback. Num ensaio de 4 minutos, o modelo deu desmascaramento vocal de 0,9673 (fallback 0,9645) e desequilíbrio L/R de 0,0087 (fallback 0,0122), e subiu com os três controles em 100% das músicas. Exportado, conferiu contra o PyTorch a 5,7e-7 (CPU e ALL, T de 1 a 1024, com padding); o zip deu 318.283 bytes. O `--adm-ref` foi conferido com o master do fallback (o `L_sup` entra um passo em cada quatro)
    - O `xcrun coremlcompiler` não é determinístico byte a byte (o `coremldata.bin` muda): o gerador de fixtures mantém o `.mlmodelc` que existe, salvo com `--refazer-coreml`, e confere o modelo contra o PyTorch toda vez
  - [x] 48.6 **Parada para o usuário:** o ambiente Python com `coremltools` e o treino de verdade do `espacial-atmos-v1`
    - Feito em 10/12/2026, a pedido do usuário, no `tools/treino-bnns/.venv` (torch 2.7, coremltools 9): `treinar.py --minutos 60 --musicas 2048 --validacao 128`, 32.811 passos no MPS. Em 128 músicas de validação, depois da guarda: desmascaramento vocal 0,9776 (palco determinístico 0,9649), desequilíbrio L/R 0,0054 (0,0123), e resposta aos três controles em 100% das músicas. Exportado, o CoreML reproduz o PyTorch a até 5,3e-6 (CPU e ALL, T de 1 a 1.024)
    - A geração dos dados limita os workers a uma thread de BLAS e FFT e usa 4 processos: com as threads soltas, 10 workers disputavam a máquina, e 4.224 músicas passavam de uma hora. Ela esbarra na banda de memória (0,7 s por música com 4 processos)
  - [x] 48.7 O `DiretorEspacialCoreML`, com `ModelosOpcionais.diretorEspacial` nulo até a publicação e a paridade CoreML × PyTorch quando houver o modelo
    - Feito em 10/12/2026: `Espacial/DiretorEspacialCoreML.swift`, com janelas de 1.024 batidas e margem de 16 (o campo receptivo do modelo é de ±14 batidas). `ModelosOpcionais` ganhou `baseDoGitHubReleasesV3`, `identificadorDoDiretorEspacial` e `diretorEspacialInstalado`, que nunca baixa: sem o modelo instalado, o `MasterAtmos` usa o fallback com o aviso
    - `DiretorEspacialCoreMLTests`, 5 testes, com um `.mlmodelc` sintético de largura 16 nas fixtures: a paridade com o PyTorch a 2,1e-7; as janelas; o janelamento igual à passada inteira (diferença 0,0, e acima de 1e-3 com margem de 1); o `MasterAtmos` com o diretor; e o erro sem modelo. Em `GerenciadorDePesosTests`, o modelo instalado de um zip local
  - [x] 48.8 A integração: `exportarAtmos` no projeto, no estúdio e na fila; o `Pipeline` (os sub-buses pedidos, `stems/` filtrado pelos 7 buses padrão, a exportação depois do `remix.wav`); o toggle na `DirecaoView`, o menu Exportar e o `EstudioStore`; a skill `loudness-e-dinamica` e o manifesto
    - Feito em 10/12/2026: `OpcoesDoProjeto.exportarAtmos` (chave `exportar_atmos`, gravada só quando ligada), `Estudio`, `OpcoesDoJob`, `Pipeline.busesDoRender` e o `MasterAtmos.exportar` depois do `remix.wav`, com os avisos no log; o toggle "Exportar Dolby Atmos (ADM BWF)" na `DirecaoView`, o item "Dolby Atmos (ADM BWF)…" no menu Exportar e `EstudioStore.exportarAtmos()`
    - A skill `loudness-e-dinamica` passou a 0.2.0 (o palco do Atmos: o que o `espacial` faz e o que não faz, e as métricas do `atmos.json`), com a fonte F112 (o design) em `FONTES.md` e o bundle em 0.2.0; os retratos de `SkillsTests` foram atualizados. O schema de `obter_schema_plano` já tinha o `espacial` desde a 48.2
    - Testes: em `PipelineTests`, `busesDoRender` e `masterAtmosNoRender` (o render com o Atmos grava os três arquivos, o ADM BWF passa no validador estrito, o aviso do fallback sai no log, os stems ficam nos 7 buses padrão, e o `remix.wav` é igual byte a byte ao do render sem o Atmos); em `EstudioTests.opcoesNoProjeto`, a ida e volta da opção e o projeto antigo sem a chave
    - O `Pipeline` pega o diretor por um fornecedor injetável (`diretorEspacial`), na pasta dos modelos dele, como os outros modelos opcionais; os testes não dependem de o modelo estar instalado na máquina
  - [x] 48.9 **Parada para o usuário:** publicar o `espacial-atmos-v1.mlmodelc.zip` em `modelos-v3`
    - Publicado em 10/12/2026, a pedido do usuário, na release `modelos-v3` (319.811 bytes, SHA-256 `25ef3ca72d5011c3885d24bf0376612c12c6c3692dd2c9cf8a907aa0e2e3d2fc`); baixado de volta, o arquivo confere. `ModelosOpcionais.diretorEspacial` tem o descritor, e o modelo entrou em Ajustes ▸ Modelos (`ModelosOpcionais.espacial` no catálogo)
    - Com `REMIX_ESPACIAL_MODELO=<pasta com o zip e a referencia-swift/ do exportar.py>`, `DiretorEspacialCoreMLTests.paridadeDoModeloReal` instala o zip pelo descritor publicado e confere o Swift contra o PyTorch: 2,9e-6 no CPU e 3,1e-6 com todas as unidades, em T = 333
  - [ ] 48.10 **Parada para o usuário:** a importação do `atmos_adm.wav` no Logic Pro e o A/B pelo ouvido

## Notes

- Paradas para o usuário: os dois commits e a tag `python-referencia` (1.2 e 2.12), a chave no Keychain (23.2), toda sessão real com o Gemini (23.3, 31.3, 41.1, 41.4 e 43.2), todas as sessões ABX e A/B (16.5, 19.11, 25.9, 31.5, as aprovações de flags da Q2 e da Q3, 41.4 e 43.2), o áudio experimental (41.2), a conferência do inventário e a cópia de segurança (27.3 e 27.4) e cada remoção da Fase 7 (28.1 a 28.4).
- Os testes de propriedade e de paridade não levam `*`: o design faz deles o critério de saída das fases e a única verdade depois que o Python sair. Só a verificação cruzada com o MusicUnderstanding (19.7), que o design chama de opcional, leva `*`.
- Para permitir as ondas paralelas, cada módulo do motor registra as próprias primitivas em `diagnostico/<modulo>.cpp`, o cabeçalho da ABI nasce completo na tarefa 5.2 e cada tarefa acrescenta seus métodos da ponte num arquivo `MotorNativo+<Modulo>.swift`.
- Os checkpoints serializam as fases no grafo. A Fase 5, parte 1, fica logo depois da Fase 2 porque só depende dela (critério 48.7); a Q1 e a Q2 vêm depois do checkpoint 24 e das 25.1 a 25.8 e antes da Fase 7, e a Q3 a Q5 vêm depois da Fase 7, todas respeitando as dependências do design.
- Ordem nova, decidida pelo usuário em 2026-11-29 às 16:50: a Q1 e a Q2 antes da Fase 7, e a Q3 a Q5 depois dela. O design permite, porque "A Fase 7 não espera as fases Q" (seção "Plano de migração" e D29). A Q1 e a Q2 não dependem da 25.9 nem do 26: no grafo, a 25.9 e o 26 ficam depois da Q2 só porque a Fase 7 depende deles, e podem fechar antes, assim que o usuário trouxer o ABX da Fase 6. As seções não mudaram de lugar. Os requisitos não mudam.
- Pontos que o design deixou abertos e como as tarefas os tratam: a crítica entra na Fase 5, parte 1, antes da Fase 3 (10.12); o `rm_medir_audio` nasce só com o LUFS integrado para o preparo do A/B (9.4); o PCG64 ganha uma porta em Swift para o sorteio (9.2); os planos de linha de base de duas músicas e o par da primeira sessão de preferência viram perguntas ao usuário (31.3 e 31.4); o contrato do MIDI com perfil e flags fica para o usuário decidir (36.11; decidido pelo condutor da R13 em 03/12/2026: o `rm_exportar_midi` recebe as mesmas flags do render, ABI 6).

## Task Dependency Graph

```json
{
  "waves": [
    { "id": 0, "tasks": ["1.1", "1.2"] },
    { "id": 1, "tasks": ["2.1"] },
    { "id": 2, "tasks": ["2.2", "2.3", "2.4", "2.5", "2.6", "2.7", "2.8", "2.9", "2.10"] },
    { "id": 3, "tasks": ["2.11"] },
    { "id": 4, "tasks": ["2.12"] },
    { "id": 5, "tasks": ["3"] },
    { "id": 6, "tasks": ["4.1"] },
    { "id": 7, "tasks": ["4.2"] },
    { "id": 8, "tasks": ["4.3"] },
    { "id": 9, "tasks": ["4.4"] },
    { "id": 10, "tasks": ["5.1", "5.4", "7.1"] },
    { "id": 11, "tasks": ["5.2", "5.5", "6.1", "6.2", "7.2"] },
    { "id": 12, "tasks": ["5.3", "5.6", "6.3", "6.5", "7.3"] },
    { "id": 13, "tasks": ["6.4", "6.6", "6.7", "6.8", "6.9"] },
    { "id": 14, "tasks": ["6.10"] },
    { "id": 15, "tasks": ["8"] },
    { "id": 16, "tasks": ["9.1", "9.2", "9.3", "10.1", "11.1", "11.2", "11.4", "11.8"] },
    { "id": 17, "tasks": ["9.4", "9.5", "10.2", "10.5", "10.7", "10.8", "10.9", "10.12", "11.3", "11.7", "11.9"] },
    { "id": 18, "tasks": ["9.6", "9.7", "10.3", "10.4", "10.6", "10.10", "10.11", "10.13", "11.5", "11.10"] },
    { "id": 19, "tasks": ["11.6"] },
    { "id": 20, "tasks": ["12"] },
    { "id": 21, "tasks": ["13.1", "13.3", "13.6", "14.1", "14.4", "14.5"] },
    { "id": 22, "tasks": ["13.2", "13.4", "13.5", "13.7", "13.8", "13.9", "14.2", "14.6"] },
    { "id": 23, "tasks": ["13.10", "14.3", "14.7", "15.1"] },
    { "id": 24, "tasks": ["15.2"] },
    { "id": 25, "tasks": ["15.3", "15.4", "15.8"] },
    { "id": 26, "tasks": ["15.5", "15.9"] },
    { "id": 27, "tasks": ["15.6", "15.7", "16.1", "16.2", "16.3"] },
    { "id": 28, "tasks": ["16.4"] },
    { "id": 29, "tasks": ["16.5"] },
    { "id": 30, "tasks": ["17"] },
    { "id": 31, "tasks": ["18.1", "18.2", "18.3", "19.8"] },
    { "id": 32, "tasks": ["19.1"] },
    { "id": 33, "tasks": ["19.2", "19.3"] },
    { "id": 34, "tasks": ["19.4"] },
    { "id": 35, "tasks": ["19.5", "19.6", "19.7", "19.9"] },
    { "id": 36, "tasks": ["19.10"] },
    { "id": 37, "tasks": ["19.11"] },
    { "id": 38, "tasks": ["20"] },
    { "id": 39, "tasks": ["21.1", "21.3", "23.1"] },
    { "id": 40, "tasks": ["21.2"] },
    { "id": 41, "tasks": ["22.1"] },
    { "id": 42, "tasks": ["22.2", "22.3", "22.4", "22.5", "22.6", "22.7"] },
    { "id": 43, "tasks": ["23.2"] },
    { "id": 44, "tasks": ["23.3"] },
    { "id": 45, "tasks": ["23.4"] },
    { "id": 46, "tasks": ["24"] },
    { "id": 47, "tasks": ["25.1", "25.3"] },
    { "id": 48, "tasks": ["25.2", "25.5"] },
    { "id": 49, "tasks": ["25.4", "25.6"] },
    { "id": 50, "tasks": ["25.7", "25.8"] },
    { "id": 51, "tasks": ["30.1", "30.2", "30.5", "31.2", "31.3"] },
    { "id": 52, "tasks": ["30.3"] },
    { "id": 53, "tasks": ["30.4", "31.1", "31.4"] },
    { "id": 54, "tasks": ["30.6", "31.5"] },
    { "id": 55, "tasks": ["32"] },
    { "id": 56, "tasks": ["33.1"] },
    { "id": 57, "tasks": ["33.2", "33.3", "33.4"] },
    { "id": 58, "tasks": ["33.5", "33.6"] },
    { "id": 59, "tasks": ["33.7"] },
    { "id": 60, "tasks": ["33.8", "34.1"] },
    { "id": 61, "tasks": ["34.2"] },
    { "id": 62, "tasks": ["34.4"] },
    { "id": 63, "tasks": ["34.6"] },
    { "id": 64, "tasks": ["34.8"] },
    { "id": 65, "tasks": ["34.10"] },
    { "id": 66, "tasks": ["34.12"] },
    { "id": 67, "tasks": ["34.3", "34.5", "34.7", "34.9", "34.11", "34.13"] },
    { "id": 68, "tasks": ["35"] },
    { "id": 69, "tasks": ["25.9"] },
    { "id": 70, "tasks": ["26"] },
    { "id": 71, "tasks": ["27.1", "27.3", "27.4"] },
    { "id": 72, "tasks": ["27.2"] },
    { "id": 73, "tasks": ["28.1"] },
    { "id": 74, "tasks": ["28.2"] },
    { "id": 75, "tasks": ["28.3"] },
    { "id": 76, "tasks": ["28.4", "28.5"] },
    { "id": 77, "tasks": ["29"] },
    { "id": 78, "tasks": ["36.1"] },
    { "id": 79, "tasks": ["36.2"] },
    { "id": 80, "tasks": ["36.3"] },
    { "id": 81, "tasks": ["36.4"] },
    { "id": 82, "tasks": ["36.5"] },
    { "id": 83, "tasks": ["36.6"] },
    { "id": 84, "tasks": ["36.7"] },
    { "id": 85, "tasks": ["36.8"] },
    { "id": 86, "tasks": ["36.9"] },
    { "id": 87, "tasks": ["36.10"] },
    { "id": 88, "tasks": ["36.11"] },
    { "id": 89, "tasks": ["36.12"] },
    { "id": 90, "tasks": ["36.13"] },
    { "id": 91, "tasks": ["36.14"] },
    { "id": 92, "tasks": ["36.15"] },
    { "id": 93, "tasks": ["36.16"] },
    { "id": 94, "tasks": ["37"] },
    { "id": 95, "tasks": ["38.1", "38.2", "39.4"] },
    { "id": 96, "tasks": ["38.3", "38.4"] },
    { "id": 97, "tasks": ["38.5", "40.1"] },
    { "id": 98, "tasks": ["38.6"] },
    { "id": 99, "tasks": ["38.7"] },
    { "id": 100, "tasks": ["38.8"] },
    { "id": 101, "tasks": ["39.1"] },
    { "id": 102, "tasks": ["39.2", "39.3"] },
    { "id": 103, "tasks": ["40.2"] },
    { "id": 104, "tasks": ["40.3", "40.4", "40.5"] },
    { "id": 105, "tasks": ["40.6"] },
    { "id": 106, "tasks": ["41.1", "41.2"] },
    { "id": 107, "tasks": ["41.3", "41.4"] },
    { "id": 108, "tasks": ["41.5"] },
    { "id": 109, "tasks": ["42"] },
    { "id": 110, "tasks": ["43.1"] },
    { "id": 111, "tasks": ["43.2"] },
    { "id": 112, "tasks": ["43.3", "43.4"] },
    { "id": 113, "tasks": ["44"] },
    { "id": 114, "tasks": ["45.1"] },
    { "id": 115, "tasks": ["45.2", "45.3", "45.4"] },
    { "id": 116, "tasks": ["45.5"] },
    { "id": 117, "tasks": ["45.6"] },
    { "id": 118, "tasks": ["45.7"] },
    { "id": 119, "tasks": ["45.8"] },
    { "id": 120, "tasks": ["45.9"] }
  ]
}
```
