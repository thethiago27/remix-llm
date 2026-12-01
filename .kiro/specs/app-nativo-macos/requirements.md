# Requirements Document

## Introduction

Esta feature reescreve o remix-llm como um app nativo para macOS em Apple Silicon, de uso pessoal, sem Python e sem CLI. O motor de áudio (separação, análise, render, chops, síntese, efeitos, métricas e MIDI) vira uma biblioteca C++20; a interface, o planejamento, a validação, o schema, a persistência e o player ficam em Swift 6 com SwiftUI.

Os requisitos abaixo derivam do `design.md` desta mesma spec e cobrem três blocos de trabalho, na ordem em que o design os encadeia:

1. **Paridade fiel ao Python**, aceita por tolerâncias explícitas contra referências capturadas antes de o Python ser apagado.
2. **App nativo**, cobrindo cada opção da CLI e cada recurso da GUI web de hoje, mais jobs com progresso e cancelamento, persistência em `~/Library` e Keychain.
3. **Qualidade depois da paridade**: métricas v2, um motor de perfil único com flags (o perfil `v1` saiu em 01/12/2026, por decisão do usuário), planejador v2 com skills, ferramentas e lint, verificador com reparos, e teste A/B cego para um único ouvinte.

Pontos de revisão que o usuário não respondeu são tratados como aceitos, conforme o pedido desta fase: exatidão numérica e JSON compatível (D11, D16), loudness por porta do pyloudnorm (D9), Swift 6 e Swift Testing (D4, D5), UVR fora de escopo (D13), transporte pela Interactions API com `store=false` por padrão e `generateContent` só de reserva (D12), e remoção do Python logo depois da paridade (D29).

Convenções deste documento:

- Prosa em pt-BR; identificadores, chaves JSON, nomes de bibliotecas, nomes de arquivos e as palavras-chave EARS (WHEN, WHILE, IF/THEN, WHERE, THE, SHALL) ficam como estão.
- Cada requisito traz uma linha `_Deriva de:_` apontando as decisões (D*), os componentes, os modelos, os algoritmos, as funções e as fases do design que o originam.
- Só são usados os números que o design já fixa. O que o design deixa para calibrar por audição vira critério de processo (por exemplo, "registrado em `limiares.json` com origem e data"), nunca um número inventado.

## Glossary

- **Motor**: a biblioteca C++20 `RemixMotor`, acessível só pela ABI C `remix_motor.h`. Faz separação, análise, esticamento, efeitos, síntese, render, chops, métricas e MIDI.
- **Ponte do Motor**: o `actor MotorNativo` em Swift, que expõe o Motor ao resto do app com `async`, progresso e cancelamento, sem revelar ponteiros C.
- **App**: o executável SwiftUI `RemixStudio`.
- **Pipeline**: o orquestrador em Swift que reproduz o fluxo da GUI web (`_rodar_pipeline`) e da CLI (`cli.main`).
- **Fila de Jobs**: o `FilaDeJobs`, que enfileira e acompanha jobs do App.
- **Validador**: a função `validarPlano`, que opera sobre o JSON cru do plano.
- **Gerador de Schema**: a função `schemaParaAnalise`, que monta o JSON Schema por música.
- **Resumo da Análise**: a função `resumoParaLLM`, que resume a análise para o LLM.
- **Crítica**: a função `julgarCritica`, que reproduz `critica.analisar_render`.
- **Leitor JSON** e **Escritor JSON**: `LeitorJSON` e `EscritorJSON`, compatíveis com o módulo `json` do Python.
- **Planejador por Regras**: `PlanejadorPorRegras`, a porta de `regras.py`.
- **Planejador Gemini**: `PlanejadorGemini`, o planejador clássico que conversa com a API Gemini.
- **Planejador Gemini v2**: `PlanejadorGeminiV2`, o planejador das fases de qualidade, com skills, ferramentas, lint, prévia e verificador.
- **Transporte Gemini**: o protocolo `TransporteGemini`, com `TransporteInteractions` (Interactions API, padrão) e `TransporteGenerateContent` (reserva).
- **Separador**: o protocolo `Separador`, com a separação nativa pelo demucs.cpp (via Motor) e a opção de stems prontos.
- **Gerenciador de Pesos**: `GerenciadorDePesos`, que baixa e verifica os pesos ggml do htdemucs.
- **Repositório de Projetos**: `RepositorioDeProjetos`, que guarda projetos em `~/Library`.
- **Gerenciador de Caches**: a camada que guarda stems e análises em `~/Library/Caches/RemixStudio`.
- **Cofre de Chaves**: `CofreDeChaves`, a abstração do Keychain para a chave do Gemini.
- **Verificador**: `Verificador`, o verificador pós-render com reparos determinísticos.
- **Lint Musical**: a função `lintMusical`, que opina sobre o plano sem bloquear.
- **Catálogo de Skills**: `CatalogoDeSkills`, que carrega e valida as skills de produção.
- **Ferramentas v2**: `FerramentasV2`, as ferramentas locais do Planejador Gemini v2.
- **Sessão A/B**: `SessaoAB`, uma sessão cega de ABX ou de preferência pareada.
- **Captura de Referências**: o script `scripts/capturar_referencias.py` da Fase 1.
- **Plano**: o arranjo do remix em JSON, formato v1 (sem `formato`) ou formato 2 (`"formato": 2`).
- **Perfil do Motor**: até 01/12/2026, `v1` (paridade, sem flags) ou `v2` (com flags). Desde então o motor tem um perfil só, e o que muda o render são as flags; o render sem flags é a linha de base do A/B.
- **Flag do Motor**: `FlagDoMotor`, uma correção de qualidade com identificador, sintoma-alvo, buses afetados e estado.
- **Referência**: um valor capturado do Python na Fase 1, usado como verdade nos testes de paridade.

## Requirements

### Requirement 1: Fronteira Swift↔C++ por ABI C

**User Story:** Como desenvolvedor do app, quero uma única fronteira em C puro entre o Swift e o C++, para isolar a interoperabilidade e garantir que o Swift 6 nunca importe C++.

_Deriva de: D2, D3, Componente 1 (`remix_motor.h`), Componente 2 (`RemixCore/Motor`), Modelo 6, Função 1 a 3 e 11._

#### Acceptance Criteria

1. THE Motor SHALL expor toda a sua funcionalidade por meio do único cabeçalho C `remix_motor.h`, sem exigir interoperabilidade C++ de nenhum alvo Swift que o importe.
2. WHEN uma função da ABI encontra qualquer exceção do C++, THE Motor SHALL capturá-la e retornar um dos valores de `RMStatus` (`RM_OK`, `RM_CANCELADO`, `RM_ERRO_ENTRADA`, `RM_ERRO_ANALISE`, `RM_ERRO_ARQUIVO`, `RM_ERRO_MEMORIA` ou `RM_ERRO_INTERNO`), sem propagar a exceção pela fronteira.
3. WHEN uma função da ABI retorna erro, THE Motor SHALL preencher o parâmetro de erro com um `RMTexto` descritivo em UTF-8.
4. THE Motor SHALL ser dono da memória de todo handle `RM*` que cria, e liberar cada handle apenas pelo `rm_*_destruir` correspondente.
5. WHEN `rm_diagnostico` é chamado com a primitiva `"eco_plano"` para um Plano válido, THE Motor SHALL devolver o Plano exatamente como o C++ o interpretou, de modo que o Plano decodificado no Swift seja igual ao decodificado diretamente pelo Swift.
6. WHILE um `RMAudio` não foi selado por `rm_audio_selar`, THE Motor SHALL permitir escrita em seus canais, e depois de selado SHALL tratá-lo como imutável e seguro para leitura por várias threads.
7. WHEN `rm_job_cancelar` é chamado de qualquer thread e a qualquer momento, THE Motor SHALL tratar a chamada como idempotente e segura.
8. THE Ponte do Motor SHALL converter cada `RMStatus` de erro em `ErroDoMotor` com a mensagem do Motor, e `RM_CANCELADO` em `CancellationError`.

### Requirement 2: Modelos de domínio no Swift com espelhos no C++

**User Story:** Como desenvolvedor do app, quero que os modelos canônicos e todo texto destinado ao LLM fiquem no Swift, para que o C++ produza apenas números, áudio e bytes de MIDI.

_Deriva de: D3, Modelo 1 (`Analise`), Modelo 2 (`Plano`), Modelo 6 (espelho C++), Modelo 3 (`JSONValor`)._

#### Acceptance Criteria

1. THE App SHALL manter no Swift os modelos canônicos de domínio (`Analise`, `Plano`, `Projeto` e `JSONValor`) e tudo o que gera texto para o LLM (validação, schema, regras, resumo da análise, prompts e crítica).
2. THE Motor SHALL manter apenas espelhos internos do que consome, lidos do mesmo JSON dos modelos do Swift.
3. WHEN a crítica é produzida, THE Motor SHALL medir os números (LUFS por seção, pico e fração de vocal exposto) e THE Crítica SHALL decidir os problemas e escrever as frases em pt-BR.
4. WHERE o verificador v2 está ativo, THE Motor SHALL medir as métricas v2 e THE Verificador SHALL decidir os portões, escrever os achados e propor os reparos.
5. THE `Analise` e o `Plano` SHALL respeitar as regras de validação dos Modelos 1 e 2 (seções contíguas começando no compasso 0, `notasBaixo` e `acordes` com `nCompassos` itens quando não vazios, limites de `compassos`, BPM, `swing`, `volume`, graus e oitava).

### Requirement 3: Pacote Swift, toolchain e comandos de build

**User Story:** Como desenvolvedor do app, quero um pacote SwiftPM único em `macos/RemixStudio` com Swift 6 e Swift Testing, para construir, testar e rodar o app nesta máquina sem Xcode project.

_Deriva de: D1, D4, D5, D6, "Alvos do SwiftPM", "Estrutura do repositório", "Modelo de execução"._

#### Acceptance Criteria

1. THE App SHALL morar num pacote SwiftPM em `macos/RemixStudio`, sem `.xcodeproj`, com `Package.resolved` versionado.
2. THE App SHALL usar o modo de linguagem Swift 6, `platforms: [.macOS("27.0")]`, e o alvo executável SHALL usar `.defaultIsolation(MainActor.self)`.
3. THE App SHALL expor os alvos `CRubberBand`, `CSoxr`, `CDemucs`, `RemixMotor`, `RemixCore`, `RemixStudio`, `RemixMotorTests` e `RemixCoreTests`, com o C++ compilado com `-O2` e `-ffp-contract=off` no motor.
4. THE App SHALL ser construído, testado e executado por `swift build`, `swift test` e `swift run RemixStudio` dentro de `macos/RemixStudio`.
5. THE Ponte do Motor SHALL rodar como `actor MotorNativo` cujo `unownedExecutor` é uma `DispatchSerialQueue` própria, executando um job do Motor por vez.
6. WHILE roda no MainActor, THE App SHALL nunca chamar o Motor diretamente, delegando toda chamada à Ponte do Motor.

### Requirement 4: JSON compatível com o Python

**User Story:** Como desenvolvedor do app, quero um leitor e um escritor de JSON compatíveis com o módulo `json` do Python, para preservar byte a byte os textos que o LLM lê e as mensagens de validação.

_Deriva de: D16, Modelo 3 (`JSONValor`, `LeitorJSON`, `EscritorJSON`), Função 5, Property 1._

#### Acceptance Criteria

1. THE Leitor JSON e THE Escritor JSON SHALL satisfazer, para todo `JSONValor` sem `NaN`, a igualdade `LeitorJSON.ler(EscritorJSON.escrever(v)) == v`.
2. THE Leitor JSON SHALL distinguir inteiro de real (`8` não é `8.0`), guardar o lexema de inteiros fora de Int64 como `inteiroGrande`, e aceitar `NaN`, `Infinity` e `-Infinity`.
3. WHEN um objeto JSON tem uma chave duplicada, THE Leitor JSON SHALL fazer a última chave vencer, na posição da primeira, como o `dict` do Python.
4. THE Escritor JSON SHALL reproduzir `json.dumps(ensure_ascii=False, indent=2)`, com a ordem de inserção das chaves e a representação de floats do Python.
5. WHEN o texto de entrada é JSON malformado, THE Leitor JSON SHALL lançar um erro com motivo, linha e coluna no formato de `json.JSONDecodeError`.
6. WHEN um payload de referência (schema, resumo, plano das regras ou prompt) é serializado, THE Escritor JSON SHALL produzir os mesmos bytes UTF-8 que o Python para o mesmo valor.

### Requirement 5: Base numérica determinística e DSP

**User Story:** Como desenvolvedor do motor, quero portar a base numérica (gerador PCG64, soma, arredondamento, FFT, filtros e reamostragem) com fidelidade ao NumPy, SciPy e libsoxr, para que todas as etapas acima dela batam com as referências.

_Deriva de: D8, D11, Componente 3 (`comum/`, `dsp/`), Property 12, Property 16, "O que a Fase 1 captura" (PCG64, DSP)._

#### Acceptance Criteria

1. WHEN inicializado com uma semente de referência, THE Motor SHALL produzir os primeiros N valores de `proximo64`, `proximoReal` e `normalPadrao` iguais bit a bit aos de `np.random.default_rng(semente)`.
2. THE Motor SHALL portar `SeedSequence`, o PCG64 (LCG de 128 bits com saída XSL-RR) e o zigurate de 256 camadas com as tabelas `ki/wi/fi_double` do NumPy 2.4.6.
3. THE Motor SHALL reproduzir a soma pareada do `np.sum`, o arredondamento meio-para-par (`std::nearbyint` em `FE_TONEAREST`) e o truncamento do `int()`, somando buses e camadas na mesma ordem do Python.
4. THE Motor SHALL portar `butter` (pré-distorção, bilinear, `zpk2sos`), `sosfilt`, `sosfiltfilt` (`padtype="odd"`), `lfilter`, FFT/STFT com vDSP e o filtro de mediana, de modo que a resposta no corte fique a −3,01 dB ± 0,01 dB e as saídas batam com as referências dentro da tolerância do manifesto.
5. WHEN um filtro linear recebe `a·x + b·y`, THE Motor SHALL produzir um resultado que difere de `a·sosfilt(x) + b·sosfilt(y)` apenas pelo erro de arredondamento.
6. THE Motor SHALL reamostrar com o libsoxr na revisão `0.1.3-14-ga66f3ee`, reproduzindo o `soxr_hq` do librosa; e, se o build sem CMake não fechar no spike da Fase 2, SHALL usar um sinc próprio com o efeito nos intermediários medido e registrado.

### Requirement 6: Loudness e métricas v1 (porta do pyloudnorm)

**User Story:** Como desenvolvedor do motor, quero medir loudness por uma porta fiel do pyloudnorm 0.2.0, para preservar os limiares da crítica e os ganhos relativos do render.

_Deriva de: D9, Componente 3 (`metricas/`), Algoritmo 4, Property 15._

#### Acceptance Criteria

1. THE Motor SHALL portar o filtro K (high-shelf de +4 dB em 1.500 Hz com Q de 1/√2 e high-pass de 38 Hz com Q de 0,5, por `lfilter`), os blocos de 400 ms com 75% de sobreposição e os gates de −70 LUFS e −10 LU.
2. WHEN um sinal não silencioso de pelo menos 0,45 s é multiplicado por um ganho `g` em [0,01, 10], THE Motor SHALL produzir `lufs(g·x) − lufs(x)` dentro de 0,01 LU de `20·log10(g)`.
3. WHEN o sinal é silencioso, THE Motor SHALL devolver o valor que equivale a `-inf` do Python (`nil` no Swift); e, nos sinais de referência, a diferença para o pyloudnorm SHALL ser no máximo 0,01 LU.
4. IF o sinal tem menos de 0,4 s, THEN THE Motor SHALL sinalizar o mesmo erro do pyloudnorm ("Audio must have length greater than the block size.").
5. THE Motor SHALL calcular o true peak apenas dentro do BrickwallLimiter, com o detector sobreamostrado 4×.

### Requirement 7: Análise nativa (porta do librosa)

**User Story:** Como desenvolvedor do motor, quero portar a análise inteira do librosa 0.11.0 em C++, para gerar a mesma `Analise` que o Python a partir da mesma música.

_Deriva de: D14, Componente 3 (`librosa/`, `analise/`), Algoritmo 7, Função 2, Modelo 1, Property 19._

#### Acceptance Criteria

1. THE Motor SHALL portar a cascata de `analise.analisar` (batidas, grade de compassos, BPM pelo compasso, pente de semicolcheias, seções por novidade, rótulos, energia, vocal, baixo, acordes e tom Krumhansl-Kessler) na mesma ordem de etapas do Python.
2. WHEN a análise roda sobre uma entrada de referência, THE Motor SHALL produzir uma `Analise` que respeita as regras do Modelo 1.
3. WHEN a análise roda sobre a música sintética, THE Motor SHALL produzir compassos, seções, rótulos, acordes, notas do baixo e tom iguais aos da Referência, com inícios de compasso diferindo em no máximo 1 ms.
4. WHEN a análise roda sobre as músicas reais, THE Motor SHALL atingir as metas de concordância da seção "Tolerâncias" (acordes e baixo iguais em 95% dos compassos, limites de seção iguais em 90% e tom igual) ou registrar as divergências em `empates.json`.
5. IF o áudio é silencioso ou tem menos de 1 s, THEN THE Motor SHALL devolver `RM_ERRO_ANALISE` com a mensagem de `AnaliseError` correspondente do Python.
6. THE Motor SHALL ser determinístico na análise, produzindo o mesmo JSON byte a byte para a mesma entrada.

### Requirement 8: Grade de tempo

**User Story:** Como desenvolvedor do motor, quero portar a grade de tempo e o arredondamento de amostras, para posicionar todos os eventos do render exatamente como o Python.

_Deriva de: Algoritmo 1 (`Grade`), Componente 3 (`render/`), Property 6._

#### Acceptance Criteria

1. THE Motor SHALL calcular a amostra de um compasso como `nearbyint(compasso · 240 / bpm · sr)`, não decrescente em `compasso`, com `amostra(c+1) − amostra(c)` diferindo de `240·sr/bpm` em no máximo 1 amostra.
2. WHEN `swing` está em [0, 0,4], THE Motor SHALL deixar `passo(c, i)` independente de `swing` para `i` par e aplicar o atraso de `swing` apenas às semicolcheias ímpares.
3. WHEN a grade é avaliada nos pontos de referência, THE Motor SHALL produzir os mesmos valores do Python.

### Requirement 9: Esticamento de compassos

**User Story:** Como desenvolvedor do motor, quero portar o esticamento de compassos usando o Rubber Band v3.3.0 com as defines do pedalboard, para esticar e afinar cada compasso como o Python.

_Deriva de: D7, Componente 3 (`render/`), Algoritmo 2, Property 17._

#### Acceptance Criteria

1. THE Motor SHALL usar o Rubber Band v3.3.0 com as mesmas defines e o mesmo mapeamento de `pedalboard/TimeStretch.h` (`OptionProcessOffline | OptionThreadingNever | OptionChannelsTogether | OptionPitchHighQuality`, motor R3 quando `high_quality`).
2. WHEN um compasso de referência é esticado com fator em [0,8, 1,25], transposição em [−3, 3] e qualquer tipo de stem, THE Motor SHALL devolver `alvo + CROSSFADE` amostras por canal e bater com o `pb.time_stretch` da Referência dentro da tolerância.
3. WHEN a entrada de um compasso é silenciosa, THE Motor SHALL produzir silêncio.
4. THE Motor SHALL esticar compassos em paralelo com cache, de modo que o resultado não dependa do número de threads nem da ordem de processamento.

### Requirement 10: Efeitos de áudio

**User Story:** Como desenvolvedor do motor, quero portar o comportamento dos efeitos do pedalboard 0.9.26 e do JUCE, para reproduzir a cadeia de efeitos do render.

_Deriva de: D10, Componente 3 (`efeitos/`), Property 18._

#### Acceptance Criteria

1. THE Motor SHALL portar Compressor, Reverb (Freeverb), LadderFilter (com a tabela de 128 pontos do tanh), IIR de 1ª ordem, Delay, Distortion, Gain, BrickwallLimiter e Oversampling, com a cadeia offline em blocos de 8.192 amostras, reset a cada chamada e compensação de latência.
2. WHEN um efeito de referência processa um sinal de referência, THE Motor SHALL produzir uma saída com o mesmo tamanho da entrada, alinhada a ela, batendo com o pedalboard dentro da tolerância (SNR de 60 dB).
3. WHEN o BrickwallLimiter processa qualquer sinal com teto de −1 dBFS, THE Motor SHALL manter a saída dentro de ±10^(−1/20).

### Requirement 11: Síntese de instrumentos e kits

**User Story:** Como desenvolvedor do motor, quero portar a síntese de kits, baixo, 808, slap, supersaw, pluck, piano, órgão e efeitos sonoros, para gerar os mesmos sons do Python amostra a amostra.

_Deriva de: D11, Componente 3 (`sintese/`), "O que a Fase 1 captura" (Síntese)._

#### Acceptance Criteria

1. THE Motor SHALL portar os kits house e funk, `nota_808`, `nota_de_baixo`, `nota_slap`, supersaw (PolyBLEP), pluck, piano, órgão, `caixa_de_rolo`, `impacto`, `sirene` e `ruido_branco`.
2. WHEN um som sintetizado de referência é gerado com a mesma semente, THE Motor SHALL bater com a Referência com erro absoluto máximo de 1e-6.
3. THE Motor SHALL usar o ruído determinístico do PCG64 portado para todo componente estocástico (kit de bateria, riser, martelo do piano, impacto e fase do supersaw).

### Requirement 12: Render e orquestração

**User Story:** Como desenvolvedor do motor, quero portar a orquestração do render com os buses e o master, para produzir o mesmo remix que o Python, de forma determinística.

_Deriva de: Componente 3 (`render/`), Algoritmo 3, Função 1, Property 7, Property 8, Property 13, Property 14._

#### Acceptance Criteria

1. THE Motor SHALL reproduzir `Renderizador.renderizar_com_buses` na ordem do Python (vocal, bateria original, harmonia, bateria programada, rolo de caixa, baixo, sintes, chops, sidechain, efeitos de seção, tratamento do vocal e master).
2. WHEN o mesmo plano válido e os mesmos stems são renderizados duas vezes, THE Motor SHALL produzir master e buses idênticos bit a bit, e o render com 1 thread SHALL ser idêntico ao render com N threads.
3. THE Motor SHALL produzir um master com `amostra(totalCompassos) + CAUDA` amostras e 2 canais, sem amostra NaN ou infinita, com o módulo de toda amostra em no máximo 0,99.
4. THE Motor SHALL posicionar cada marco de seção em `amostra(soma dos compassos anteriores) / sr`.
5. WHEN um padrão de 32 passos é aplicado ao compasso `k`, THE Motor SHALL usar a primeira metade do padrão para `k` par e a segunda para `k` ímpar, e usar o padrão inteiro para padrões de 16 passos ou vazios.
6. WHEN uma nota de baixo é resolvida, THE Motor SHALL mantê-la em [28, 39] (Mi1 a Ré#2) mesmo com transposição, e com `seguir_original` SHALL usar a classe da nota do baixo da origem, do acorde ou do recuo de até 3 compassos, como o Python.
7. WHEN a condução de vozes posiciona uma camada, THE Motor SHALL preservar o conjunto de classes de altura do acorde e manter cada nota em `[48 + 12·oitava, 76 + 12·oitava]` sempre que houver candidata na faixa.

### Requirement 13: Chops

**User Story:** Como desenvolvedor do motor, quero portar o banco de sílabas e o toque dos chops, para escolher e afinar sílabas como o Python.

_Deriva de: Componente 3 (`chops/`), Property 23._

#### Acceptance Criteria

1. THE Motor SHALL portar `BancoDeSilabas` (pYIN numa passagem, `fundamental` contra erro de oitava, afinação com Rubber Band e formantes).
2. WHEN uma sílaba é escolhida para um grau e uma transposição, THE Motor SHALL minimizar `|alvo + transpor − midi|` (zona de tecla), manter o ajuste de afinação em [−12, 12] semitons e limitar a duração tocada a uma colcheia.

### Requirement 14: Crítica

**User Story:** Como desenvolvedor do app, quero reproduzir a crítica a partir das métricas do render, para julgar o remix com as mesmas regras e frases do Python.

_Deriva de: D3, Componente 4 (`julgarCritica`), Modelo 4 (`render.json`), Property 24._

#### Acceptance Criteria

1. WHEN as métricas de um render de referência chegam, THE Crítica SHALL produzir o mesmo conjunto de problemas do Python, salvo os empates registrados.
2. THE Crítica SHALL aplicar os limiares de `critica.py` (−5,5 LU e +6,5 LU para voz/base, 35% de vocal exposto, choque harmônico com 40% das notas a meio tom, dinâmica do drop contra o break de 0,5 LU e distância do alvo de 2,5 LU).
3. THE Crítica SHALL manter `vocal_exposto_frac` em [0, 1].
4. THE Crítica SHALL devolver `lufs_mix` nulo se e somente se o trecho tem menos de 0,45 s ou é silencioso.
5. THE Crítica SHALL gerar `paraDict()` e `resumoTexto()` idênticos a `para_dict()` e `resumo_texto()` do Python.

### Requirement 15: Exportação MIDI

**User Story:** Como desenvolvedor do motor, quero portar a exportação MIDI, para gerar o mesmo arquivo `arranjo.mid` que o Python.

_Deriva de: Componente 3 (`midi/`), Property 9._

#### Acceptance Criteria

1. WHEN um plano válido é exportado, THE Motor SHALL gravar um SMF formato 1 bem formado (TPQN 480), com os tamanhos de chunk corretos, toda VLQ decodificando para o valor codificado, cada Note On com um Note Off posterior ou no mesmo tick, e a bateria no canal 10.
2. WHEN um plano de referência é exportado, THE Motor SHALL produzir bytes iguais aos de `midi.exportar_midi`.

### Requirement 16: Música de teste

**User Story:** Como usuário, quero gerar uma música de teste no app, para exercitar o pipeline sem uma música real.

_Deriva de: D19, Componente 3 (`teste/`), "O que a Fase 1 captura" (Música sintética)._

#### Acceptance Criteria

1. THE Motor SHALL portar o gerador `web._gerar_musica_demo` (118 BPM, Lá menor, com anacruse), reusando um único som de cada instrumento, e produzir o mix e os 4 stems.
2. WHEN a música de teste é gerada, THE Motor SHALL reproduzir a Referência versionada da música sintética (hash do mix e dos 4 stems em PCM_16).

### Requirement 17: Formatos de arquivo de saída

**User Story:** Como usuário, quero que os arquivos de saída usem os mesmos formatos do Python, para que remixes, stems e MIDI sejam intercambiáveis com os antigos.

_Deriva de: D17, Componente 1 (`rm_audio_gravar_wav`), Modelo 4._

#### Acceptance Criteria

1. THE Motor SHALL gravar o remix e os stems do remix em WAV PCM de 24 bits, os stems da separação em float32 e a música de teste em PCM de 16 bits.
2. WHEN converte float para inteiro, THE Motor SHALL seguir o libsndfile (multiplicação por 0x7FFF e arredondamento `lrint`).
3. THE App SHALL decodificar as entradas com AVFoundation direto num buffer do Motor, sem cópia intermediária.
4. WHEN grava um arquivo de saída, THE Motor SHALL escrever num arquivo temporário e renomeá-lo ao final, sem deixar arquivo pela metade.

### Requirement 18: Separação de stems e pesos

**User Story:** Como usuário, quero separar a música em 4 stems com o demucs.cpp, sem PyTorch, e também importar stems prontos, para obter vocal, bateria, baixo e harmonia.

_Deriva de: D13, Componente 9, Função 3, Função 10, Error Scenario 3 e 4._

#### Acceptance Criteria

1. THE Separador SHALL oferecer a separação nativa pelo htdemucs (4 stems, pesos ggml f16) via demucs.cpp e a opção de stems prontos, mantendo o protocolo `Separador` para novos separadores.
2. THE Motor SHALL aplicar os patches locais registrados em `VENDOR.md`: semente fixa para o deslocamento aleatório do `shift_inference` e cancelamento por exceção do callback de progresso.
3. WHEN separa a mesma música, THE Motor SHALL produzir os mesmos stems, cada um com o tamanho e a taxa do mix, e ordem drums, bass, other, vocals.
4. WHEN os pesos estão ausentes, THE App SHALL pedir confirmação ao usuário para baixar 84 MB do Hugging Face antes de baixar.
5. WHEN os pesos são obtidos, THE Gerenciador de Pesos SHALL verificar o tamanho (83.994.361 bytes) e o SHA-256 fixado no código antes de usá-los, e THE Motor SHALL abrir os pesos apenas depois de verificados.
6. IF o download falha ou o hash não confere, THEN THE Gerenciador de Pesos SHALL apagar o arquivo temporário e não deixar arquivo em `Modelos/`.
7. THE Separador SHALL converter a música para 44.100 Hz estéreo (soxr) antes da inferência e rodar os segmentos em paralelo com junção sobreposta, reportando progresso por segmento.
8. IF o stem `vocals.wav` falta nos stems prontos, THEN THE App SHALL recusar com a mensagem "Falta …/vocals.wav (drums.wav é opcional)".
9. THE App SHALL deixar UVR/MDX-Net fora do escopo e cobrir o caso de vocal mais limpo por meio de stems prontos (`vocals.wav` + `instrumental.wav`, com harmonia por HPSS do instrumental).

### Requirement 19: Validação de plano

**User Story:** Como desenvolvedor do app, quero validar o plano sobre o JSON cru com as mesmas mensagens do Python, para que o LLM e o editor recebam os mesmos erros e avisos de hoje.

_Deriva de: Componente 4 (`validarPlano`), Função 4, Modelo 2, Property 4._

#### Acceptance Criteria

1. WHEN um caso do corpus de mutações é validado, THE Validador SHALL devolver `erros` e `avisos` idênticos aos do Python, com o mesmo texto e a mesma ordem.
2. THE Validador SHALL operar sobre o `JSONValor` cru, nunca sobre o `Plano` decodificado, e nunca lançar erro nem travar para qualquer `JSONValor`.
3. THE Validador SHALL deixar `ok` verdadeiro se e somente se `erros` está vazio, sem alterar a entrada.
4. THE Validador SHALL aplicar os limites de `validacao.py`: `compassos` múltiplo de 4 entre 4 e 32, total de até 160, BPM entre 0,8× e 1,25× o original (com aviso fora de 0,9×–1,12×), `transpor_semitons` entre -3 e 3, `swing` entre 0 e 0,4, padrões `^([xo.]{16}|[xo.]{32})?$`, `volume` entre 0,2 e 1,5, `oitava` entre -2 e 2 e graus de 1 a 7 no baixo e de 1 a 14 em chops e sintes.
5. THE Validador SHALL reproduzir as mensagens que embutem `repr()` do Python e formatos como `{bpm_original:.1f}` e `{fonte.vocal:.0%}`, apoiado em `reprPython` e `formatarComoPython`.
6. WHEN valida a seção `i`, THE Validador SHALL usar como `total` a soma dos `compassos` válidos das seções anteriores e já ter registrado os erros dessas seções na ordem.

### Requirement 20: Schema dinâmico por música

**User Story:** Como desenvolvedor do app, quero gerar o JSON Schema por música exatamente como o Python, para que o schema entregue ao LLM seja idêntico ao de hoje.

_Deriva de: Componente 4 (`schemaParaAnalise`), Função 5, Property 11._

#### Acceptance Criteria

1. THE Gerador de Schema SHALL calcular `bpm.minimum` como `round(bpm × 0,8, 1)` e `bpm.maximum` como `round(bpm × 1,25, 1)` com o arredondamento do Python.
2. THE Gerador de Schema SHALL montar o `enum` de `fonte` como `[""]` seguido dos ids das seções.
3. WHEN não há `drums` entre os stems, THE Gerador de Schema SHALL fixar `bateria_original.enum == [false]`; e quando não há stem de harmonia, SHALL fixar `harmonia_original.enum == [false]`; com `stems == nil`, SHALL não restringir nada.
4. WHEN um plano usa um campo restrito pelo schema a `[false]` como `true`, THE Validador SHALL também rejeitá-lo, mantendo schema e validação coerentes.
5. THE Gerador de Schema SHALL produzir uma serialização idêntica, byte a byte, à de `json.dumps(schema_para_analise(...), ensure_ascii=False, indent=2)`.

### Requirement 21: Resumo da análise, pedido e prompts

**User Story:** Como desenvolvedor do app, quero preservar o resumo da análise, a montagem do pedido e os prompts, para que os textos enviados ao LLM não mudem.

_Deriva de: Componente 4 (`resumoParaLLM`, `montarPedido`), Função 7, Recursos/Prompts._

#### Acceptance Criteria

1. THE Resumo da Análise SHALL construir o `JSONValor` com a mesma ordem de chaves do Python, reproduzindo `round(x, 1)` por formatação decimal e nova leitura.
2. THE App SHALL guardar `PROMPT_SISTEMA`, as instruções das ferramentas e os modelos de prompt de `planejar` e `revisar` em `Recursos/Prompts/` como texto, sem alteração.
3. WHEN monta o pedido de `planejar`, THE Planejador Gemini SHALL enviar "Pedido do usuário: …" (com o pedido padrão quando vazio), a análise em bloco `json` e a instrução final, idênticos ao Python.
4. WHEN monta o pedido de `revisar`, THE Planejador Gemini SHALL enviar o pedido original, a análise, o plano atual e o relatório em blocos `json`, com o mesmo texto de correção do Python.

### Requirement 22: Planejador por regras

**User Story:** Como usuário sem chave do Gemini, quero gerar um plano pelas regras, para obter um arranjo válido sem LLM.

_Deriva de: Componente 4 (`PlanejadorPorRegras`), Função 6, Property 5._

#### Acceptance Criteria

1. WHEN planeja com um dos 6 estilos (`house`, `brazilian_bass`, `piano_house`, `big_room`, `funk`, `garage`), THE Planejador por Regras SHALL produzir, byte a byte depois de serializado, o mesmo plano de `regras.PlanejadorPorRegras(bpm_alvo, estilo).planejar(analise, stems_disponiveis=stems)`.
2. THE Planejador por Regras SHALL produzir um plano cujo BPM fica entre 0,9× e 1,12× o original (arredondado como `_bpm_ajustado`) e que passa no Validador sem erros.

### Requirement 23: Decodificação de planos e preview parcial

**User Story:** Como usuário, quero que todos os planos de hoje continuem decodificando e que o preview parcial por seção funcione, para reaproveitar planos antigos e renderizar partes.

_Deriva de: Componente 4, Modelo 2 (`Plano.de_dict`), Função 9 (`filtrarSecoes`), Property 3, Property 10._

#### Acceptance Criteria

1. WHEN um arquivo de `exemplos/*.json` ou um `plano.json` da GUI é validado com a análise de referência correspondente, THE Validador SHALL devolver o mesmo resultado do Python.
2. WHEN um plano existente é aprovado, THE App SHALL decodificá-lo sem lançar erro, com a forma normalizada igual a `Plano.de_dict(dados).para_dict()`, incluindo a semântica do `or` do Python (`fonte` nula vira `""`, `baixo` nulo vira `{}`, graus vazios viram `[1]` ou `[]`, `tom.tonica` por `classeDaNota`).
3. WHEN uma seleção de seções é aplicada, THE App SHALL devolver uma subsequência das seções na ordem original, preservar os campos globais, e devolver o plano inteiro para a seleção "1,2,…,n".
4. IF nenhuma seção corresponde à seleção, THEN THE App SHALL lançar o erro com a lista de seções disponíveis ("Nenhuma seção corresponde a '…'. Disponíveis: 1:intro, 2:build, …").

### Requirement 24: Cliente e transporte do Gemini

**User Story:** Como usuário com chave do Gemini, quero que o app fale com a API por REST direta, com a Interactions API por padrão, para planejar sem o SDK Antigravity.

_Deriva de: D12, Componente 5 (`TransporteGemini`, `TransporteInteractions`, `TransporteGenerateContent`), Error Scenario 5._

#### Acceptance Criteria

1. THE Planejador Gemini SHALL usar a Interactions API (`v1beta/interactions`) como transporte padrão, atrás do protocolo `TransporteGemini`, para o planejador clássico e para o v2.
2. THE App SHALL usar `store=false` por padrão, enviando o histórico inteiro em cada requisição; e WHERE `store=true` é escolhido em Ajustes, SHALL enviar só as entradas novas com o `previous_interaction_id` e explicar na tela o prazo de retenção (55 dias no plano pago, 1 dia no gratuito).
3. THE App SHALL enviar `tools`, `system_instruction` e `generation_config` em toda requisição, porque não ficam guardados na interação.
4. WHERE um modelo do catálogo não responde pela Interactions API, THE App SHALL implementar o `TransporteGenerateContent` apenas para esse modelo, mantendo o mesmo corpo e as mesmas regras descritas no Componente 5.
5. WHEN recebe 429, 500, 503, 504 ou falha de rede transitória, THE Transporte Gemini SHALL repetir até 3 vezes, esperando 1 s, 2 s e 4 s ou o `retryDelay` informado pela API.
6. IF recebe 400, THEN THE Transporte Gemini SHALL não repetir e registrar a mensagem da API no log; e IF recebe 401 ou 403, THEN SHALL mostrar "Chave do Gemini inválida ou sem permissão." com atalho para Ajustes.
7. WHEN uma requisição é cancelada pela `Task`, THE Transporte Gemini SHALL cancelar a requisição do `URLSession` em andamento e encerrar o loop com `CancellationError`.

### Requirement 25: Loop de ferramentas do planejador clássico

**User Story:** Como usuário, quero que o planejador clássico mantenha o mesmo loop de ferramentas, limites e textos de hoje, para que seja a linha de base estável do A/B.

_Deriva de: Componente 5 (respostas e política de erros), Algoritmo 5, Função 7, Property 21._

#### Acceptance Criteria

1. THE Planejador Gemini SHALL fazer no máximo 8 chamadas de modelo e executar no máximo 12 ferramentas numa sessão.
2. THE Planejador Gemini SHALL devolver o último plano que `registrar_plano` aceitou; na ausência dele, o JSON extraído do texto final quando válido; e, senão, lançar `PlanoInvalido` com os últimos erros.
3. THE Planejador Gemini SHALL anexar a cada resultado de função o `id` (ou `call_id`) da chamada respondida.
4. WHILE `store=false`, THE Planejador Gemini SHALL repassar todos os passos do modelo intactos (inclusive as assinaturas de pensamento) em todas as requisições seguintes; e WHILE `store=true`, SHALL levar em cada requisição seguinte o `previous_interaction_id` da anterior e só as entradas novas.
5. THE Planejador Gemini SHALL enviar a chave somente no cabeçalho `x-goog-api-key`, e WHEN registra qualquer log, erro ou corpo de requisição SHALL omitir a chave.
6. WHEN o modelo faz uma chamada de função malformada, THE Planejador Gemini SHALL contá-la como chamada de modelo e anexar um lembrete em texto pedindo `registrar_plano(plano_json=...)` com uma string JSON.
7. THE Planejador Gemini SHALL oferecer as ferramentas `obter_schema_plano()` e `registrar_plano(plano_json: string)` com os mesmos textos de resposta de `antigravity.py` (plano válido, plano inválido, JSON malformado, objeto aceito direto e ferramenta desconhecida).
8. THE Planejador Gemini SHALL obter o mesmo comportamento observável no `TransporteInteractions` e no `TransporteGenerateContent`, quando este existir.

### Requirement 26: Níveis de raciocínio e catálogo de modelos

**User Story:** Como usuário, quero escolher o modelo e o nível de raciocínio entre os aceitos por cada modelo, para evitar erros 400 e usar o modelo certo.

_Deriva de: Componente 5 (catálogo `MODELOS_GEMINI`, níveis), Property 22, Risco R7._

#### Acceptance Criteria

1. THE App SHALL manter o catálogo de modelos atualizável, com o transporte de cada modelo, e usar `gemini-4-hydrogen` como padrão.
2. WHEN a UI oferece um nível de raciocínio para um modelo do catálogo, THE App SHALL oferecer apenas os níveis que pertencem a `modelo.niveis`.
3. WHEN o usuário escolhe "Padrão do modelo", THE App SHALL enviar `nivelPadrao` explicitamente.
4. WHERE o usuário digita um ID fora do catálogo que começa com `gemini-`, THE App SHALL aceitá-lo, oferecer todos os níveis e usar a Interactions API, deixando a API validar.
5. THE App SHALL validar o nível de raciocínio contra os níveis aceitos pelo modelo antes de enviar a requisição.

### Requirement 27: Pipeline e ações do estúdio

**User Story:** Como usuário, quero as mesmas ações da GUI web (completo, só analisar, só planejar, renderizar), para rodar o pipeline com as regras de hoje.

_Deriva de: Componente 6 (`Pipeline`, `AcaoDoJob`), "Pipeline completo", Error Scenario 6 e 8._

#### Acceptance Criteria

1. THE Pipeline SHALL oferecer as ações `completo`, `analisar`, `planejar`, `renderizar`, `separar` e `musicaDeTeste`, parando ou começando nos mesmos pontos de `_rodar_pipeline`.
2. WHEN a ação é `analisar`, THE Pipeline SHALL refazer separação e análise; e WHEN é `renderizar`, SHALL usar o plano do editor se houver, senão a versão atual.
3. WHEN o planejador é automático, THE Pipeline SHALL usar o Gemini clássico quando há chave e as regras quando não há.
4. THE Pipeline SHALL só executar a revisão quando o planejador é LLM, no próprio job, e o relatório não está ok; e IF a revisão lança erro ou devolve um plano reprovado, THEN SHALL manter o render inicial e registrar "Revisão automática ignorada (<erro>); mantido render inicial.".
5. THE Pipeline SHALL carregar a harmonia apenas se alguma seção usa `harmonia_original` ou se há revisão com LLM, usando `harmonia.wav`, senão `other.wav`, senão o HPSS do instrumental gravado como `harmonia.wav`.
6. THE Pipeline SHALL usar `bass` ou `instrumental` como base da análise e `other` ou `instrumental` como harmonia.
7. IF o LLM esgota os limites sem plano válido e o texto final não contém JSON válido, THEN THE Pipeline SHALL reportar "O LLM não conseguiu gerar um plano válido:" seguido dos últimos erros.

### Requirement 28: Fila de jobs, progresso e cancelamento

**User Story:** Como usuário, quero acompanhar o progresso de cada job por etapa e cancelá-lo, para controlar operações longas sem travar a interface.

_Deriva de: Componente 6 (`FilaDeJobs`, faixas de progresso), Algoritmo 6, "Cancelamento de um job", "Estados de um job", Property 26, Error Scenario 11._

#### Acceptance Criteria

1. THE Fila de Jobs SHALL enfileirar jobs por projeto e manter um job do Motor por vez, permitindo que um job fique na fila enquanto outro termina.
2. THE App SHALL reportar progresso por etapa nas mesmas faixas percentuais da GUI (separação 5–35%, análise 35–55%, planejamento 55–72%, render 72–84%, crítica ou verificador 84–88%, revisão/reparo 88–95%, gravação 95–100%), limitando a cerca de 20 atualizações por segundo.
3. THE App SHALL representar o estado de um job como `naFila`, `executando`, `concluido`, `erro` ou `cancelado`.
4. WHEN o usuário cancela um job, THE App SHALL ligar a flag atômica do Motor, e THE Motor SHALL lançar o cancelamento no próximo ponto de verificação (a cada compasso esticado, a cada seção do render, a cada etapa da análise e a cada callback de progresso do demucs.cpp).
5. WHEN um job é cancelado em qualquer instante, THE Motor SHALL terminar como cancelado sem arquivos parciais, sem vazamento de handles e com os caches no estado anterior ou com entradas completas.

### Requirement 29: Inventário de capacidades (paridade com CLI e GUI)

**User Story:** Como usuário, quero que cada opção da CLI e cada recurso da GUI web de hoje tenha um controle no app, para não perder nenhuma função na migração.

_Deriva de: Componente 7 ("Inventário de capacidades"), Overview._

#### Acceptance Criteria

1. THE App SHALL oferecer a importação da música (arrastar ou Arquivo ▸ Abrir música…), copiando o arquivo para o projeto.
2. THE App SHALL oferecer stems prontos (pasta ou arquivos, com `vocals.wav` obrigatório e `drums`, `bass`, `other`, `instrumental` e `harmonia` opcionais) e o kit de bateria (`kick`, `clap`, `hat`, `perc`).
3. THE App SHALL oferecer a Direção (6 chips de estilo, pedido principal e prompt extra) com os mesmos textos da GUI, e o Planejador (Automático, Gemini ou Regras, com estilo e BPM alvo nas regras e modelo e raciocínio no Gemini).
4. THE App SHALL oferecer as saídas: preview parcial, loop de crítica, exportar MIDI (ligado por padrão) e exportar stems.
5. THE App SHALL oferecer importar plano JSON (validado contra a análise atual, salvo como versão "importado"), o editor do plano (Formatar, Validar, "Aplicar e renderizar") e o histórico de versões.
6. THE App SHALL oferecer a exportação de remix WAV, MIDI, plano JSON e stems do remix, e a opção "Recalcular análise".
7. THE App SHALL deixar Vertex AI (`vertex`, `project`, `location`) fora do escopo, por não ter uso na CLI nem na GUI.

### Requirement 30: Player de áudio

**User Story:** Como usuário, quero tocar o remix e o original com forma de onda e marcos, para ouvir e comparar os resultados.

_Deriva de: D18, Componente 7 (Player)._

#### Acceptance Criteria

1. THE App SHALL tocar o remix e o original com `AVAudioPlayer`, trocando entre eles e mantendo a posição.
2. THE App SHALL desenhar a forma de onda (calculada com vDSP sobre o buffer do Motor) com os marcos do render sobrepostos.

### Requirement 31: Ajustes

**User Story:** Como usuário, quero uma tela de Ajustes para a chave do Gemini, a separação e o armazenamento, para configurar o app num só lugar.

_Deriva de: Componente 7 (Ajustes), Componente 8, Componente 5 (teste da chave)._

#### Acceptance Criteria

1. THE App SHALL oferecer em Ajustes ▸ Gemini definir, substituir, remover, importar de `.env` e testar a chave (via `GET /v1beta/models`), além do modelo e do raciocínio padrão.
2. THE App SHALL oferecer em Ajustes ▸ Separação a situação dos pesos, baixar, verificar, apagar e o número de threads.
3. THE App SHALL oferecer em Ajustes ▸ Armazenamento as pastas, o tamanho dos caches, limpar caches e importar os dados do remix-llm em Python.
4. WHERE as fases de qualidade estão ativas, THE App SHALL oferecer em Ajustes ▸ Qualidade o transporte e o `store` do Gemini, o áudio experimental (desligado por padrão, com o aviso de privacidade), o orçamento do v2 e apagar as interações guardadas no servidor.

### Requirement 32: Persistência de projetos e caches em ~/Library

**User Story:** Como usuário, quero que projetos, caches e pesos fiquem em `~/Library`, fora do repositório, e que a gravação seja atômica, para não perder trabalho.

_Deriva de: D15, Componente 8, Modelo 5, Função 8, Property 20, Property 25, Error Scenario 10._

#### Acceptance Criteria

1. WHEN um projeto é salvo e reaberto, THE Repositório de Projetos SHALL devolver o mesmo projeto.
2. WHEN uma gravação é interrompida em qualquer ponto, THE Repositório de Projetos SHALL deixar a versão anterior intacta, porque escreve num temporário e renomeia.
3. THE Repositório de Projetos SHALL guardar projetos e pesos em `~/Library/Application Support/RemixStudio/` e os caches (stems e análises) em `~/Library/Caches/RemixStudio/`.
4. THE Gerenciador de Caches SHALL buscar stems na ordem projeto (stems prontos), depois `htdemucs-cpp/<chave>`, depois `htdemucs/<chave>`, e "Separar de novo" SHALL forçar a separação nativa.
5. WHEN calcula a chave de cache de uma música, THE App SHALL produzir o mesmo valor de `separacao._chave_cache` do Python (stem do arquivo mais 8 hex de `sha256(tamanho + 64 KiB iniciais + 64 KiB finais)`).
6. WHEN um byte dos 64 KiB iniciais, um byte dos 64 KiB finais ou o tamanho muda, THE App SHALL produzir uma chave de cache diferente; e dois arquivos com o mesmo conteúdo e nome SHALL ter a mesma chave.
7. IF a gravação de um arquivo falha (disco cheio, permissão ou caminho inválido), THEN THE App SHALL reportar "Não foi possível gravar '<arquivo>': <motivo>." sem deixar arquivo pela metade.
8. WHEN lê `projeto.json`, THE Repositório de Projetos SHALL rejeitar caminhos relativos com `..` ou absolutos, exceto o campo `original`, que é só informativo.

### Requirement 33: Chave do Gemini no Keychain

**User Story:** Como usuário, quero que minha chave do Gemini fique no Keychain e nunca apareça em logs, para manter a credencial segura.

_Deriva de: Componente 5 (`CofreDeChaves`), Componente 8 (Keychain), Security Considerations, Error Scenario 13._

#### Acceptance Criteria

1. THE Cofre de Chaves SHALL guardar a chave num item `kSecClassGenericPassword` com serviço `RemixStudio.Gemini` e conta `GEMINI_API_KEY`, no keychain de login.
2. WHEN a chave não está no Keychain, THE Cofre de Chaves SHALL ler `GEMINI_API_KEY` ou `GOOGLE_API_KEY` do ambiente.
3. WHEN importa de `.env`, THE Cofre de Chaves SHALL ler só `GEMINI_API_KEY` e `GOOGLE_API_KEY`, nunca exibir o valor, e só agir por ação explícita do usuário.
4. IF o usuário nega o acesso ao item do Keychain ou o item não existe, THEN THE App SHALL reportar "Não foi possível ler a chave do Gemini no Keychain (<código>)." e oferecer definir a chave de novo.
5. WHEN não há chave e o modo é Gemini, THE App SHALL mostrar "Configure a chave do Gemini em Ajustes ▸ Gemini (crie em https://aistudio.google.com/app/api-keys)".

### Requirement 34: Importação dos dados do Python

**User Story:** Como usuário, quero importar os dados do remix-llm em Python, para reaproveitar stems, sessões e remixes antigos como linha de base.

_Deriva de: Componente 8 (importação), Modelo 5, Error Scenario 14, Componente 13 (linha de base)._

#### Acceptance Criteria

1. WHEN o usuário confirma a importação, THE App SHALL copiar `.stems/htdemucs/*` para `stems/htdemucs/` e transformar cada sessão de `.stems/gui/sessoes` com música em um projeto, trazendo os `plano.json` dos jobs como versões "importado".
2. THE App SHALL trazer os `remix.wav` dos jobs como renders "Python (linha de base)", ligados à versão do plano e ao projeto da música certa.
3. THE App SHALL registrar os dois jobs de 27/11 como a primeira linha de base do A/B: `5be1a1ff214444f2` no projeto de "Guess" e `e1358f4eed6c4985` no de "Hot & Sexy".
4. WHEN um job não diz a música, THE App SHALL comparar um trecho do render salvo com um render curto do plano em cada candidata e pedir confirmação.
5. IF uma sessão não tem música, um job não tem `plano.json` ou um plano é reprovado pela análise nativa, THEN THE App SHALL continuar a importação e listar o que foi pulado, com o motivo.
6. THE App SHALL não reaproveitar as análises do Python, porque a assinatura da análise nativa é outra, usando-as apenas como referência nos testes.

### Requirement 35: Métricas v2, detalhes da análise e diagnóstico

**User Story:** Como usuário, quero métricas v2 e detalhes da análise num painel de diagnóstico, para enxergar as causas dos problemas sem decidir a qualidade por elas.

_Deriva de: D28, Componente 1 (`rm_detalhar_analise`, `rm_medir_audio`), Componente 12, Modelo 8, Função 11, Property 35._

#### Acceptance Criteria

1. THE Motor SHALL calcular as métricas v2 (Momentary de 0,4 s, Short-term de 3 s, true peak sobreamostrado, LRA, redução de ganho do limiter, dono do grave, voz contra o resto em 1,6–4 kHz, queda nas emendas, ataques da voz contra a grade, choque por compasso e impacto do drop) usando o mesmo filtro K da porta do LUFS.
2. WHEN mede qualquer sinal, THE Motor SHALL manter o true peak maior ou igual ao pico de amostra, a redução de ganho do limiter maior ou igual a 0, e o Momentary e o Short-term de um sinal estacionário a até 0,1 LU do LUFS integrado; e WHEN o sinal é multiplicado por `g`, SHALL somar `20·log10(g)` ao Momentary e ao Short-term.
3. WHEN o sinal tem menos de 1 minuto, THE Motor SHALL devolver o LRA como `null`.
4. THE Motor SHALL calcular `rm_detalhar_analise` (tom com margem, trava da grade por bloco, força do grave por tempo, afinação de referência, frases e pausas da voz e baixo com segundo estimador) sem alterar o JSON da análise v1 nem o cache dela.
5. THE Motor SHALL manter as métricas v2 sempre adicionais, nunca substituindo as métricas v1 que a crítica usa no `render.json`.
6. THE App SHALL mostrar no painel Diagnóstico as métricas v2 por seção e por compasso sobre a forma de onda, os achados do lint com link para a skill, o relatório do verificador com os reparos, as skills carregadas e o consumo do orçamento do LLM.
7. WHEN mede os dois remixes de 27/11, THE Motor SHALL reproduzir os números da triagem dentro das tolerâncias fixadas na fase Q1.

### Requirement 36: Perfis do motor e flags de correção

**User Story:** Como usuário, quero correções atrás de flags independentes num motor de perfil único, com o render sem flags preso ao de antes da Q2, para comparar cada correção sozinha sem perder a paridade.

Mudança de 01/12/2026 (R9, decisão do usuário): o app não tem público, então o perfil `v1` saiu. Os critérios 1 e 2 deixaram de falar do `v1` e passaram a falar do render sem flags; o 3 compara contra o render sem flags.

_Deriva de: D22, Componente 12, Modelo 7, Property 27, Property 28, Error Scenario 21._

#### Acceptance Criteria

1. WHEN renderiza sem flags, THE Motor SHALL produzir um resultado idêntico, bit a bit, ao render do motor de antes da Q2 nos mesmos planos e stems; e SHALL recusar o campo `perfil` com `RM_ERRO_ENTRADA`.
2. WHILE nenhuma flag está ligada, THE Motor SHALL não executar nenhum caminho das flags e SHALL passar em todas as propriedades de paridade.
3. WHEN renderiza com uma única flag `f` sem `alteraAnalise`, THE Motor SHALL manter idênticos, bit a bit, os buses fora de `f.busesAlterados` em relação ao render sem flags.
4. THE Motor SHALL representar cada flag como `FlagDoMotor` com identificador, sintomas-alvo, buses alterados, `alteraAnalise` e estado (`experimental`, `aprovada` ou `padraoDoV2`).
5. WHEN a lista de flags inclui uma flag desconhecida, THE Motor SHALL devolver `RM_ERRO_ENTRADA`, nunca ignorá-la em silêncio; e SHALL registrar no `render.json` as flags efetivas.
6. IF uma flag precisa de algo ausente (por exemplo, `F-GRADE-LOCAL` sem detalhes da análise), THEN THE Motor SHALL desligar a flag para aquele render, registrar "Flag <id> ignorada: <motivo>." e usar as flags efetivas no A/B.

### Requirement 37: Formato 2 do plano

**User Story:** Como desenvolvedor do app, quero um formato 2 do plano com campos novos opcionais, para que correções que precisam de decisão musical convivam com os planos de hoje.

_Deriva de: D23, Modelo 9, Property 29._

#### Acceptance Criteria

1. WHEN um plano não tem `formato`, THE Validador SHALL tratá-lo como formato 2, o padrão desde 01/12/2026 (decisão do usuário), e validar os planos sem campo do formato 2 sem nenhuma mudança em relação ao Python; e `formato` SHALL aceitar apenas o inteiro 2.
2. WHEN algum campo v2 aparece, THE Escritor JSON SHALL gravar `"formato": 2`.
3. THE Validador SHALL validar `breque` (`tempos` 1, 2 ou 4; `cauda` booleano) e `grave` (`dono` `"kick"`, `"808"`, `"baixo"` ou `"compartilhado"`; `ducking` em [0, 1] só com dono definido), e tratar `breque` e `pausa_antes_do_drop` na mesma seção como erro.
4. WHEN um plano formato 2 tem os campos v2 nos valores equivalentes aos de antes, THE Motor SHALL produzir sem flags o mesmo render do plano sem esses campos.
5. THE Motor SHALL honrar cada campo do formato 2 só se a flag correspondente estiver ligada; sem ela, SHALL ignorar o campo e emitir o aviso "Campos do formato 2 ignorados sem a flag <id>: …" listando cada campo. (Até 01/12/2026, o perfil `v1` ignorava `breque` e `grave` com o aviso "Campos do formato 2 ignorados no perfil v1: …".)

### Requirement 38: Skills de produção

**User Story:** Como desenvolvedor do app, quero skills de produção no formato Agent Skills, carregadas sob demanda e com evidência conferida, para dar ao planejador v2 conhecimento confiável.

_Deriva de: D24, D28, Componente 10, Modelo 10, Função 15, Property 31, Error Scenario 15._

#### Acceptance Criteria

1. THE Catálogo de Skills SHALL seguir a especificação Agent Skills: um diretório por skill com `SKILL.md` (frontmatter com `name` até 64 caracteres igual ao diretório e `description` até 1.024 caracteres), `references/` a um nível de profundidade e exemplos.
2. THE Catálogo de Skills SHALL manter o `fluxo-do-produtor` e o resumo do catálogo (nome e descrição de cada skill) na instrução de sistema, e carregar o corpo das outras skills só pela ferramenta `carregar_skill`.
3. THE Catálogo de Skills SHALL respeitar o orçamento de tokens (catálogo até 1.500, `fluxo-do-produtor` até 1.000, corpo de cada skill até 3.000 e menos de 500 linhas, cada referência até 2.000) e conferir o SHA-256 de cada arquivo contra o `manifesto.json` da versão.
4. THE Catálogo de Skills SHALL exigir que toda marca de evidência cite uma fonte de `FONTES.md` ou um limiar de `limiares.json`, e que toda regra `validado` ou `formalizado` cite fonte `conferida`.
5. WHEN produz o resumo do catálogo, THE Catálogo de Skills SHALL gerar os mesmos bytes para a mesma versão do bundle.
6. IF uma skill tem frontmatter inválido, hash divergente ou evidência sem fonte, THEN THE Catálogo de Skills SHALL deixá-la fora do catálogo, mostrá-la em Diagnóstico e continuar com as outras.
7. WHEN o LLM pede uma skill ou referência que não existe, THE Catálogo de Skills SHALL devolver a lista do que existe, sem lançar erro.

### Requirement 39: Ferramentas do LLM v2

**User Story:** Como desenvolvedor do app, quero ferramentas determinísticas e locais para o planejador v2 inspecionar a análise, o lint e o motor, para que ele confira o plano antes de registrar.

_Deriva de: D25, Componente 11, Modelo 8, Modelo 11, Error Scenario 16._

#### Acceptance Criteria

1. THE Ferramentas v2 SHALL oferecer `obter_schema_plano`, `carregar_skill`, `inspecionar_analise`, `lint_musical`, `previa_secoes`, `registrar_plano` e `verificar_plano`, executando-as localmente sem rede, salvo o render no Motor.
2. THE Ferramentas v2 SHALL devolver resultados em JSON e pt-BR, com unidades no nome do campo e com identificadores de seção e de prévia no lugar de caminhos de arquivo.
3. WHEN uma ferramenta não tem orçamento, THE Ferramentas v2 SHALL responder com o motivo e não executar, contando a recusa como execução de ferramenta.
4. IF o LLM chama uma ferramenta com argumento inválido ou pede prévia acima de 32 compassos, THEN THE Ferramentas v2 SHALL devolver uma mensagem com o formato esperado e não executar, sem lançar erro para o loop.
5. WHEN executa uma ferramenta, THE Ferramentas v2 SHALL registrar a chamada, o argumento resumido, o resultado resumido, o consumo do orçamento e o tempo em `sessao-llm.jsonl`, sem a chave.

### Requirement 40: Planejador Gemini v2 e critério de parada

**User Story:** Como usuário, quero um planejador v2 que use skills e ferramentas dentro de um orçamento e pare por um critério claro, para melhorar o plano sem gastar à toa.

_Deriva de: Componente 11 (orçamento e parada), Algoritmo 8, Função 13, Property 32._

#### Acceptance Criteria

1. THE Planejador Gemini v2 SHALL respeitar o `OrcamentoV2` (16 chamadas de modelo, 40 execuções de ferramenta, 8 skills, 4 prévias de até 32 compassos, 2 verificações e 3 trechos de áudio de até 15 s), sem ultrapassar nenhum limite.
2. THE Planejador Gemini v2 SHALL devolver um plano válido; e se alguma verificação passou na sessão, SHALL devolver um dos planos verificados (o que passou na verificação com menos achados fortes do lint, e no empate o mais recente).
3. WHEN dois registros seguidos têm a mesma impressão digital de achados, THE Planejador Gemini v2 SHALL encerrar a sessão; e SHALL também encerrar por cancelamento, por plano registrado válido e verificado, por fim sem chamada de ferramenta ou por orçamento de modelo esgotado.
4. THE Planejador Gemini v2 SHALL deixar apenas `registrar_plano` mudar o plano registrado.
5. WHILE o áudio experimental está desligado, THE Planejador Gemini v2 SHALL não declarar a ferramenta `ouvir_previa`.
6. THE Planejador Gemini v2 SHALL omitir a chave de todo registro da sessão e usar `PROMPT_SISTEMA_V2` (descrição do formato do plano, `fluxo-do-produtor`, catálogo de skills e regras das ferramentas).

### Requirement 41: Lint musical

**User Story:** Como usuário, quero um lint que aponte problemas do plano e explique cada achado, sem bloquear, para orientar o planejador v2 e a mim.

_Deriva de: D25, Componente 11, Algoritmo 9, Função 12, Modelo 11, Property 30._

#### Acceptance Criteria

1. THE Lint Musical SHALL ser total e determinístico, devolver a mesma lista para a mesma entrada, e nunca mudar o plano nem o resultado do Validador.
2. WHEN o plano é inválido, THE Lint Musical SHALL devolver lista vazia, e WHEN é válido SHALL devolver os achados ordenados por severidade (`forte`, `aviso`, `sugestao`), primeira seção e regra.
3. THE Lint Musical SHALL fazer todo achado apontar uma skill e um título existentes no bundle e um limiar que existe em `limiares.json`.
4. WHEN não recebe os detalhes da análise, THE Lint Musical SHALL não disparar as regras que dependem deles (`L-808-CONFIANCA`, `L-TOM-SEM-MARGEM`, `L-FONTE-SEM-TRAVA`).
5. WHEN roda sobre os planos de 27/11, THE Lint Musical SHALL apontar pelo menos `L-EMPILHAMENTO`, `L-KICK-808` e `L-FRASE-8`.

### Requirement 42: Verificador pós-render e reparos

**User Story:** Como usuário, quero um verificador que confira cada render e repare o plano de forma determinística, para evitar falhas catastróficas antes de chamar o LLM.

_Deriva de: Componente 12, Algoritmo 10, Função 14, Modelo 11, Property 33, Error Scenario 17 e 18._

#### Acceptance Criteria

1. THE Verificador SHALL aplicar portões duros (NaN ou infinito, comprimento errado, pico acima do teto, true peak acima do teto mais a margem, seção que pede voz e sai sem voz) e portões suaves (impacto do drop, build mais alto que o drop, SMR da voz, grave somado, choque por compasso, queda nas emendas e atraso da grade), todos com limiares calibráveis de `limiares.json`.
2. THE Verificador SHALL ser determinístico e deixar `aprovado` verdadeiro se e somente se nenhum portão reprovou.
3. WHEN um portão suave reprova, THE Verificador SHALL rodar no máximo 2 rodadas de reparo (até 3 renders), mantendo todo plano intermediário válido e aceitando uma rodada só se ela reduz estritamente a dívida.
4. THE Verificador SHALL aplicar apenas reparos que editam o plano, sem criar seção, mudar `bpm`, `fonte` ou o total de compassos, gravando cada reparo como versão "reparo" com as edições.
5. IF um portão duro reprova, THEN THE Pipeline SHALL terminar o job com erro ("O render reprovou num portão duro (<portão>, seção <n>).") e guardar o plano e as opções; e WHEN só portões suaves reprovam, SHALL entregar o render com o relatório no painel Diagnóstico.

### Requirement 43: Áudio experimental para o LLM

**User Story:** Como usuário, quero poder ligar o envio de trechos curtos de áudio ao LLM como experimento, sabendo que nenhuma decisão depende disso, para avaliar se o veredito do modelo ajuda.

_Deriva de: D26, Componente 11 (`ouvir_previa`), Property 36, Error Scenario 19, Security Considerations._

#### Acceptance Criteria

1. THE App SHALL manter a ferramenta `ouvir_previa` desligada por padrão e pedir confirmação do usuário na primeira vez que for ligada, avisando que trechos de músicas reais vão para o Google.
2. WHERE o áudio experimental está ligado, THE Ferramentas v2 SHALL enviar um trecho curto (mono, até 15 s) da última prévia com o que se espera ouvir, registrando o veredito do modelo no diagnóstico.
3. THE App SHALL manter os portões do verificador, os reparos e a aprovação de uma flag no A/B iguais com e sem os vereditos de `ouvir_previa`, de modo que trocar esses vereditos por outros textos não mude nenhuma decisão automática.
4. IF a API recusa o áudio (400 citando o bloco de áudio) ou o modelo não aceita áudio em resposta de função, THEN THE App SHALL desligar `ouvir_previa` na sessão, devolver o resultado só em texto e registrar o motivo.

### Requirement 44: Teste A/B cego para um ouvinte

**User Story:** Como único ouvinte, quero aprovar a paridade por ABX e cada correção por preferência pareada cega, para decidir a qualidade pelo meu ouvido com cegueira e controles.

_Deriva de: D27, Componente 13, Algoritmo 11, Função 16, Modelo 12, Property 34, Error Scenario 20._

#### Acceptance Criteria

1. THE Sessão A/B SHALL oferecer o teste ABX (paridade: X sorteado entre A e B, aprovação quando o ouvinte não acerta acima do acaso pela binomial unilateral com α = 0,05) e a preferência pareada (qualidade: lados sorteados, preferência geral e nota por sintoma de −2 a +2).
2. WHEN prepara os trechos, THE Sessão A/B SHALL igualar a loudness pelo LUFS integrado só com atenuação, sem limiter, deixando o ganho de igualação menor ou igual a 0 dB e a diferença residual dentro de 0,1 LU, e rejeitar trechos com menos de 0,45 s.
3. THE Sessão A/B SHALL sortear com o PCG64 e uma semente guardada na sessão a ordem dos ensaios, os lados e, no ABX, a identidade de X, com cada par aparecendo nas duas posições e dois ensaios de controle com o mesmo estímulo dos dois lados.
4. WHEN a mesma semente é usada, THE Sessão A/B SHALL gerar a mesma ordem, os mesmos lados e o mesmo X.
5. WHILE a sessão não foi revelada, THE App SHALL mostrar apenas "X" e "Y", sem rótulo, origem, nome de arquivo nem duração diferente, e gravar cada resposta assim que dada (temporário e rename).
6. WHEN a sessão é resumida (só depois de revelada), THE Sessão A/B SHALL calcular, por comparação e por sintoma, as vitórias da candidata, a proporção com intervalo de Clopper-Pearson a 95% e o p da binomial exata unilateral, sem contar os ensaios de controle nas vitórias.
7. THE App SHALL aprovar uma correção quando, em N músicas (padrão 4) e R repetições (padrão 3), a candidata vence no sintoma-alvo com p ≤ 0,05 e nenhum outro sintoma piora com p ≤ 0,05, e o ouvinte confirma ao ver o resumo.

### Requirement 45: Política de evidência e limiares calibráveis

**User Story:** Como usuário, quero que todo número que vira limiar ou regra tenha origem registrada e que as skills só afirmem fatos conferidos, para não aprender regras falsas.

_Deriva de: D28, Componente 10 (`FONTES.md`, `limiares.json`), "Qualidade: ciência aplicada ao remix-llm"._

#### Acceptance Criteria

1. THE App SHALL guardar em `limiares.json` todo número calibrável usado por motor, lint, verificador e skills, com origem e data, salvo quando a fonte valida aquele uso específico.
2. THE App SHALL marcar cada regra com o nível de evidência do material, a transferência (`direta` ou `a validar`) e a fonte em `FONTES.md` ou o limiar em `limiares.json`.
3. THE App SHALL só deixar uma skill afirmar algo como fato quando a fonte está `conferida` em `FONTES.md`, com página, tabela ou figura anotadas.
4. WHEN um número do material é usado numa skill, THE App SHALL exigir a conferência da fonte primária antes de a skill sair do rascunho, tratando fontes só com preprint como `só preprint`.

### Requirement 46: Captura de referências antes de apagar o Python

**User Story:** Como desenvolvedor do app, quero capturar todas as referências do Python na Fase 1 antes de qualquer remoção, para ter a verdade de paridade depois que o Python sair.

_Deriva de: D29, "O que a Fase 1 captura", "Formato e local", Fase 1, Risco R14._

#### Acceptance Criteria

1. THE Captura de Referências SHALL rodar com a `.venv` atual, sem ler o `.env`, sem chamar `tem_chave_gemini()` e sem usar a rede.
2. THE Captura de Referências SHALL gravar o manifesto (versões de Python, numpy, scipy, librosa, soxr, pedalboard, pyloudnorm, soundfile, demucs, torch e o commit), as fixtures da música sintética, os intermediários da análise etapa por etapa, DSP, PCG64, síntese, render, planejamento, o corpus de validação (cerca de 600 casos) e MIDI.
3. THE Captura de Referências SHALL rodar duas vezes e registrar no manifesto qualquer diferença entre as execuções como não determinismo do Python, deixando esse campo de ser comparado com tolerância zero.
4. THE App SHALL versionar as fixtures sem WAV, MP3 ou `.stems/`, em `macos/RemixStudio/Tests/Referencias/`, e guardar as referências de músicas reais em `.stems/referencias/`.
5. THE App SHALL manter as fixtures versionadas dentro do orçamento de até 2 MB por arquivo e 25 MB no total, conferido por um teste.
6. THE Captura de Referências SHALL gerar os pesos ggml localmente com `scripts/convert-pth-to-ggml.py`, comparados com o SHA-256 do Hugging Face, antes de a `.venv` ser apagada.

### Requirement 47: Fidelidade, tolerâncias e determinismo

**User Story:** Como desenvolvedor do app, quero um processo claro de tolerâncias, empates e mudança de limiar, para aceitar cada porta sem apagar os defeitos herdados nem mascarar divergências.

_Deriva de: "Tolerâncias", "O que fazer quando a análise em C++ divergir", "Aprovação por audição na porta fiel", Property 13._

#### Acceptance Criteria

1. THE App SHALL manter como igualdade exata as comparações de PCG64, grade, notas MIDI, marcos, comprimentos, regras, schema, resumo, prompts, mensagens de validação e `para_dict` da crítica.
2. THE App SHALL fixar cada tolerância numérica no manifesto como o maior entre 4 vezes o erro observado nas fixtures e o piso da tabela, reprovando depois qualquer regressão acima dela.
3. WHEN a análise em C++ diverge, THE App SHALL localizar a primeira etapa fora da tolerância pela cascata e corrigir a porta nela, nunca numa etapa posterior.
4. WHEN uma decisão discreta muda por um valor a menos de ε de um limiar, THE App SHALL registrar o caso em `empates.json` e aceitar os dois resultados só para os casos registrados.
5. THE App SHALL mudar um limiar apenas com uma entrada em `docs/decisoes-limiares.md`, reprocessamento de todas as referências, concordância igual ou maior e aprovação do usuário por audição.
6. WHEN a porta reproduz um comportamento ruim do Python, THE App SHALL tratá-lo como paridade e corrigi-lo apenas por uma flag, mantendo o render sem flags igual ao Python.

### Requirement 48: Fases de paridade (1 a 7)

**User Story:** Como desenvolvedor do app, quero as fases 1 a 7 com critérios de saída objetivos, para avançar a paridade com portas verificáveis.

_Deriva de: "Plano de migração" (tabela das Fases 1 a 7), Fase 5 (tela A/B primeiro), Fase 3/4/6 (ABX)._

#### Acceptance Criteria

1. THE App SHALL cumprir o critério da Fase 1 (os 67 testes pytest passam, a captura roda duas vezes com resultado igual ou com diferenças registradas, o manifesto lista versões e hashes e o orçamento de fixtures é respeitado) antes de prosseguir.
2. THE App SHALL cumprir o critério da Fase 2 (`swift build` e `swift test` passam num clone limpo, sem rede além da resolução do PropertyBased, com PCG64, filtros, LUFS e síntese nas tolerâncias) antes de prosseguir.
3. THE App SHALL cumprir o critério da Fase 3 (MIDI, marcos e comprimentos iguais, LUFS por seção e por bus dentro de 0,2 LU, problemas da crítica iguais e ABX sem distinção em duas músicas reais com as análises do Python, incluindo os planos de 27/11).
4. THE App SHALL cumprir o critério da Fase 4 (saídas discretas iguais na música sintética, metas de concordância nas reais ou empates registrados, nenhum limiar mudado sem registro, e o render com a análise nativa passando nos critérios da Fase 3).
5. THE App SHALL cumprir o critério da Fase 5 (todo o inventário implementado; paridade em validação, regras, schema, resumo, prompts e crítica; uma sessão real gera plano válido em `gemini-4-hydrogen` e `gemini-3.8-flash`; o `gemini-3.7-flash` responde pela Interactions API ou tem decisão registrada; a estatística do ABX passa nos testes), e entregar a tela A/B como a primeira parte da Fase 5.
6. THE App SHALL cumprir o critério da Fase 6 (duas músicas reais separadas com SNR acima da meta calibrada, pipeline offline após o download dos pesos, tempo e memória medidos, e ABX sem distinção entre stems do Python e nativos no mesmo plano).
7. THE App SHALL permitir que a Fase 5 ande em paralelo com as Fases 3 e 4, por depender apenas da Fase 2.

### Requirement 49: Fases de qualidade (Q1 a Q5)

**User Story:** Como desenvolvedor do app, quero as fases Q1 a Q5 que começam depois da paridade de cada etapa, para que cada correção entre com medição e A/B.

_Deriva de: "Plano de migração" (tabela das Fases Q1 a Q5), D22, D27._

#### Acceptance Criteria

1. THE App SHALL só começar uma fase de qualidade depois que a etapa que ela corrige está em paridade.
2. THE App SHALL cumprir o critério da Q1 (métricas nativas reproduzindo a triagem dentro das tolerâncias registradas, ABX da linha de base passando e limiares iniciais dos portões suaves registrados com a distribuição medida).
3. WHEN uma flag é avaliada nas Q2 e Q3, THE App SHALL exigir que ela passe sozinha nas Propriedades 27 e 28 e melhore em A/B o seu sintoma-alvo sem piora nos outros, deixando `experimental` ou removendo a flag que não melhora.
4. THE App SHALL aprovar `F-GRADE-LOCAL` sozinha antes de combiná-la com outras flags.
5. THE App SHALL cumprir o critério da Q4 (toda regra das skills passando na política de evidência, Propriedades 30, 32 e 36 passando, e o planejador v2 melhorando o sintoma 5 em A/B sem piora nos outros).
6. THE App SHALL só ligar por padrão as flags aprovadas e fazer o modo Automático usar o planejador v2 depois do A/B da Q5 com as flags aprovadas juntas e o planejador v2 contra a linha de base (o render sem flags com o planejador clássico), mantendo desligar as flags e o planejador clássico possíveis.

### Requirement 50: Remoção do Python e confirmações do usuário

**User Story:** Como usuário, quero que o Python só seja apagado depois da paridade e com minha confirmação, e que as ações irreversíveis peçam confirmação, para não perder nada por engano.

_Deriva de: D29, "Critério para apagar o Python", Fase 7, Fase 1 (commit inicial), D26._

#### Acceptance Criteria

1. WHEN o usuário confirma o primeiro commit, THE App SHALL commitar o Python como está e criar a tag `python-referencia`, sem incluir `.env`, `.claude/settings.local.json` nem `.stems/`.
2. THE App SHALL só apagar o Python quando as Fases 1 a 6 cumpriram seus critérios, todo o inventário funciona conferido pelo usuário, a tabela de rastreio dos 67 testes está completa, as referências locais e os pesos ggml existem com cópia de segurança, a tag `python-referencia` existe, o ABX passou em pelo menos duas músicas reais com análise e separação nativas e a linha de base de qualidade está guardada.
3. WHEN executa a remoção, THE App SHALL pedir confirmação do usuário na hora e remover `remixer/`, `scripts/`, `tests/`, `pyproject.toml`, `requirements.txt`, `uv.lock`, `remix_llm.egg-info/`, `.venv/`, `.pytest_cache/`, `.ruff_cache/` e os `__pycache__/`, limpando a seção Python do `.gitignore` e reescrevendo o README em pt-BR.
4. THE App SHALL deixar `.stems/`, `exemplos/` e `.env` fora da remoção, apenas sugerindo apagar o `.env` depois de importar a chave.
5. WHEN o usuário liga o áudio experimental, THE App SHALL exigir uma confirmação explícita antes do primeiro envio.

### Requirement 51: Memória

**User Story:** Como usuário, quero que o app estime e controle o uso de memória, para renderizar músicas longas sem estourar a RAM.

_Deriva de: Performance Considerations (memória), Error Scenario 9, Risco R9._

#### Acceptance Criteria

1. WHEN vai renderizar, THE Motor SHALL estimar o pico de memória (número de buses × 2 canais × amostras × 4 bytes, mais os stems); e IF o pico estimado passa de um limite configurável, THEN THE Pipeline SHALL sugerir o preview parcial ou desligar a exportação de stems.
2. THE Motor SHALL liberar cada bus de trabalho assim que ele é somado e guardar apenas os buses pedidos para exportação e os dois que a crítica usa (vocal e soma dos instrumentais).
3. THE App SHALL decodificar o áudio direto no buffer do Motor, ler a forma de onda por ponteiro e gravar os WAV pelo C++, sem copiar o áudio inteiro no Swift.
4. IF uma alocação falha, THEN THE Motor SHALL devolver `RM_ERRO_MEMORIA` e o job SHALL terminar com "Memória insuficiente para <etapa>.".

### Requirement 52: Desempenho medido

**User Story:** Como desenvolvedor do app, quero medir o desempenho contra a linha de base do Python sem metas inventadas, para decidir otimizações com dados.

_Deriva de: Performance Considerations, Riscos M1 a M6, "Integration Testing Approach" (REMIX_MEDIR)._

#### Acceptance Criteria

1. WHERE a medição está ligada (`REMIX_MEDIR=1`), THE App SHALL registrar tempo e pico de memória de separação, análise, render completo, preview e re-render com cache quente, comparando com a linha de base do Python.
2. THE App SHALL não impor metas de desempenho nos primeiros ciclos, registrando os números sem asserção.
3. THE Motor SHALL manter o cache de compassos esticados no `RMMotor` entre renders, com orçamento em MB e despejo LRU, de modo que re-renderizar após editar o plano estique só os compassos novos.
4. THE App SHALL medir os tokens por sessão do planejador v2 (com e sem `store`, com e sem áudio) e a concordância dos vereditos de áudio do LLM com o ouvinte, registrando-os.

### Requirement 53: Segurança e privacidade

**User Story:** Como usuário, quero que o app minimize o que sai da máquina e proteja a chave e meus áudios, para usar o Gemini sem vazar dados.

_Deriva de: Security Considerations, D12, D26, Componente 11 (saídas de ferramentas)._

#### Acceptance Criteria

1. THE App SHALL enviar a chave do Gemini só no cabeçalho `x-goog-api-key`, por HTTPS, numa `URLSession` efêmera, e remover a chave de qualquer texto antes de exibir ou gravar.
2. THE App SHALL usar a rede só para `generativelanguage.googleapis.com` e `huggingface.co`, deixando análise e render funcionando offline.
3. THE App SHALL usar `store=false` por padrão; e WHERE `store=true`, SHALL oferecer apagar as interações guardadas pelo `id` e explicar o prazo de retenção antes de ligar.
4. THE App SHALL usar identificadores de seção e de prévia nas saídas de ferramentas enviadas ao LLM, nunca caminhos de arquivo, nome de usuário ou nome de pasta.
5. THE Ferramentas v2 SHALL não executar nenhum código, comando ou caminho vindo do LLM, validando todo argumento contra um enum ou um formato fechado antes de executar.
6. THE App SHALL validar o JSON do LLM e os planos importados pelo Validador antes de chegar ao Motor, e a ABI SHALL reconferir as invariantes mínimas (`RM_ERRO_ENTRADA`).
7. THE App SHALL guardar as sessões A/B em `Application Support`, fora do git, por conterem trechos de músicas reais.

### Requirement 54: Licenças e uso pessoal

**User Story:** Como usuário, quero que o uso de componentes GPL/AGPL seja aceito e registrado, para manter o app legal no uso pessoal.

_Deriva de: Security Considerations (licença), Dependencies, Risco R13._

#### Acceptance Criteria

1. THE App SHALL registrar no README que inclui o Rubber Band (GPL) e código portado do pedalboard (GPL-3.0) e do JUCE (AGPLv3), e que o resultado é GPL.
2. THE App SHALL destinar-se a uso pessoal, sem App Sandbox nem hardened runtime, e SHALL registrar que a distribuição exigiria revisão de licença e de sandbox.
