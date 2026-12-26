# Plano de implementação — A · Separação vocal seletiva

> **Para agentes de implementação** — usar `superpowers:executing-plans` ou `superpowers:subagent-driven-development` conforme o modo de execução escolhido. Acompanhar cada etapa com as caixas de seleção.

**Objetivo** — Reduzir a voz residual na harmonia sem perder consoantes, respirações, ambiência natural ou ataques da bateria.

**Arquitetura** — Comparar o Pro atual com uma segunda passagem do RoFormer somente onde duas estimativas de voz divergem. A saída continua sendo `drums`, `bass`, `other` e `vocals`.

**Tecnologias** — CoreML, Swift Testing, HTDemucs 4s FP16 e Mel-Band RoFormer do modo Pro, quando disponíveis.

**Especificação** — [Roteiro, contratos e protocolo de aceitação](../specs/2026-12-26-ml-de-audio-fases-1-e-3-design.md).

## Restrições globais

- macOS 27+, Apple Silicon, Swift 6, SwiftPM 6.2, C++20, `-O2` e `-ffp-contract=off`. Aplicam-se os contratos e as raízes de caminhos do roteiro.
- Sem rede nos testes comuns, sem serviço pago, sem downloads automáticos. Modelo opcional somente com confirmação, bytes e SHA-256 verificados.
- Uma branch por mudança lógica a partir da base indicada, sem commits em PR aberto. Cada entrega inclui testes e documentação. Manter flags experimentais fora do padrão e as referências golden intactas.

## Foco da revisão

- A1 · Um trecho sem voz não pode produzir uma divisão por zero nem uma falsa melhoria.
- A2 · Discordância em pratos ou reverberação instrumental não prova vazamento vocal.
- A3 · Janela que cruza um bloco, o início ou o fim de arquivo deve conservar o comprimento e evitar cliques.
- A4 · Um cache Pro anterior, stems fornecidos ou um arquivo temporário interrompido não podem se passar por resultado experimental.
- A5 · Falta de memória, pesos ou melhoria demonstrável preserva a linha de base e invalida o par experimental.

---

## Mapa de arquivos e dependências

Branch proposta `feat/refino-vocal-seletivo` a partir de `main`. De A1 até A3, trabalhar apenas na avaliação offline e no separador injetado dos testes. A4 e A5 ligam a candidata ao fluxo de remix se A3 justificar o custo. Ler também a [Frente 3A original](../specs/2026-12-10-audio-ml-studio-v2-design.md) e a [conversão CoreML](../../../tools/conversao-coreml/README.md).

### A1 · Medir a separação atual contra stems conhecidos

**Arquivos** — criar `Tests/RemixCoreTests/Suporte/MetricasDeSeparacao.swift` e `Tests/RemixCoreTests/AvaliacaoDeSeparacaoTests.swift`. Reutilizar `Tests/RemixCoreTests/RefinadorVocalCoreMLTests.swift`. Documentar o manifesto em `tools/conversao-coreml/README.md`.

**Interface** — `MetricasDeSeparacao.medir(mix: AudioNativo, referencia: [String: AudioNativo], estimativa: [String: AudioNativo]) throws -> MedidasDeSeparacao`. Em `MedidasDeSeparacao` guardar `sdrPorStem: [String: Double]`, `vazamentoDB: Double?`, `erroDeSoma: Double`, `pico: Double`, `amostrasLimitadas: Int` e `energiaVocalEmSilencio: Double?`.

- [ ] Escrever `silencioNaoVota` com `#expect(medidas.vazamentoDB == nil)` e `vozConhecidaNaHarmonia` com um erro igual a 0,1 da voz de referência e `#expect(abs(vazamentoDB + 20) < 0.01)`. Testar também um canal trocado e uma amostra a menos.
- [ ] Rodar `swift test --filter AvaliacaoDeSeparacaoTests`. Esperar falha por ausência do medidor.
- [ ] Implementar a medição por canal e trecho alinhado. Projetar `other_estimado − other_referencia` na voz de referência e expressar o módulo do coeficiente em dB. Registrar o pior canal. Em silêncio medir separadamente a energia indevida do vocal estimado. Distinguir projeção nula de alvo inexistente, sem gravar infinitos em JSON. Medir SDR de cada stem, maior erro absoluto da soma dos quatro contra o mix e amostras limitadas.
- [ ] Especificar `separacao/manifesto.json` com `mix`, quatro stems de referência, intervalos anotados de voz, instrumentais, coro e caudas. Separar material seco e com ambiência. Uma saída de outro separador só serve como comparação. Registrar o grafo RoFormer usado e manter a mesma versão nos dois lados.
- [ ] Repetir o filtro. Esperar os testes sintéticos verdes e `REMIX_ML_REAL=1 swift test --filter AvaliacaoDeSeparacaoTests` produzindo a linha de base se os insumos existirem.
- [ ] Registrar `test(separacao): medir vazamento, fidelidade e soma dos stems`.

### A2 · Localizar trechos candidatos sem alterar o áudio

**Arquivos** — alterar `Sources/RemixCore/Audio/RefinadorVocalCoreML.swift`. Criar `Sources/RemixCore/Audio/SelecaoDeTrechosVocais.swift` e `Tests/RemixCoreTests/SelecaoDeTrechosVocaisTests.swift`.

**Interface** — `SelecaoDeTrechosVocais.ordenar(demucs: AudioNativo, roformer: AudioNativo, tamanho: Int) throws -> [Range<Int>]`. Consumir as duas previsões da mesma faixa, com o mesmo atraso de decodificação e 44.100 Hz estéreo.

- [ ] Escrever `estimativasIguais` com `#expect(trechos.isEmpty)`, `desacordoLocalizado` com `#expect(trechos.first == (44100..<88200))` para uma diferença restrita ao intervalo entre 1 e 2 s e `empateMantemOrdem`. Cobrir silêncio, percussão sem voz e NaN.
- [ ] Rodar `swift test --filter SelecaoDeTrechosVocaisTests`. Esperar falha por ausência da seleção.
- [ ] Preservar `separarDrumsEBass` com `stems: 2` na base. Na experiência pedir `stems: 4` a `SeparacaoEmBlocos.separar` e reter também o índice 3, que contém a voz. Orçar os novos vetores antes de alocar. Reutilizar a previsão do mix original, sem alimentar o RoFormer com o vocal do Demucs.
- [ ] Ordenar janelas de um segundo pelo erro quadrático entre as vozes dividido pela soma de suas energias, em ambos os canais. Ignorar silêncio conjunto e diferença nula. Desempatar pelo início. Medir offline qual fração dos trechos escolhidos coincide com vazamento anotado. Comparar coberturas de 10%, 25% e 100% no desenvolvimento. A última é controle de custo.
- [ ] Rodar `swift test --filter 'SelecaoDeTrechosVocaisTests|RefinadorVocalCoreMLTests'`. Esperar ordem repetível, nenhuma alteração na saída Pro e nenhuma inferência extra no modo atual.
- [ ] Registrar `feat(separacao): localizar divergências entre as estimativas vocais`.

### A3 · Reprocessar e recompor com segurança

**Arquivos** — alterar `Sources/RemixCore/Audio/RefinadorVocalCoreML.swift` e `Tests/RemixCoreTests/RefinadorVocalCoreMLTests.swift`. Reutilizar `Sources/RemixCore/Audio/MotorDeBlocos.swift`. Criar `Sources/RemixCore/Audio/RefinoVocalSeletivo.swift`.

**Interface** — `RefinoVocalSeletivo.aplicar(mix: AudioNativo, vocal: [Float], trechos: [Range<Int>], modelo: any ModeloDeRefinoVocal) async throws -> [Float]`. Recebe os intervalos de A2 já selecionados e devolve os dois canais contíguos na ordem do contrato CoreML.

- [ ] Escrever `foraDosTrechosEhIdentico` com `#expect(antes.prefix(100) == depois.prefix(100))`, `semCliqueNaFronteira`, `blocoFinalIncompleto`, `cancelarNaSegundaPassagem` e `somaDosQuatroStems`. Com um dublê identidade exigir `#expect(depois == antes)`. Conferir que a soma só muda onde já ocorre limitação ou quantização documentada do WAV.
- [ ] Rodar `swift test --filter 'RefinadorVocalCoreMLTests|AvaliacaoDeSeparacaoTests'`. Esperar falha no refino ainda ausente.
- [ ] Unir intervalos contíguos. Estender o contexto pelo tamanho de sobreposição de `RefinoVocalEmBlocos`, deslocar a segunda grade de blocos por meio salto e descartar o preenchimento ao realinhar. Combinar a voz anterior e a segunda estimativa com pesos complementares, chegando a 50% no centro e voltando gradualmente a zero nas bordas. Usar a mesma curva nos dois canais. Validar tamanho e finitude antes da troca.
- [ ] Refazer `other` com `reconstruirOther`, mantendo bateria e baixo da primeira passagem. Comparar também, só no ensaio offline, o vocal do Demucs isolado e a média das duas redes. Usar essas alternativas para avaliar o custo real de combinar modelos.
- [ ] Rodar `swift test --filter 'AvaliacaoDeSeparacaoTests|SelecaoDeTrechosVocaisTests|RefinadorVocalCoreMLTests'`. Repetir a avaliação real de A1 no conjunto reservado com uma única estratégia escolhida no desenvolvimento. Exigir mediana de vazamento menor, mediana de SDR vocal e da harmonia sem queda, bateria e baixo idênticos, sem aumento de limitação, novo clique ou valor inválido. Inspecionar os piores trechos. Sem ganho, fechar o relatório e conservar o Pro.
- [ ] Registrar `feat(separacao): aplicar segunda passagem seletiva no vocal`.

### A4 · Isolar o cache e a execução experimental

**Arquivos** — alterar `Sources/RemixCore/Persistencia/Caches.swift`, `Sources/RemixCore/State/Pipeline+Contexto.swift`, `Sources/RemixCore/Audio/RefinadorVocalCoreML.swift` e `Tests/RemixCoreTests/ChaveDeCacheTests.swift`. Criar `Tests/RemixCoreTests/RefinoSeletivoNoPipelineTests.swift`.

**Interface** — `GerenciadorDeCaches.pastaRefinoSeletivo(chave: String, assinatura: String) -> URL`. Para `SeparadorCoreMLPro` acrescentar configuração interna opcional `refinoSeletivo: ConfiguracaoDeRefino?` com padrão `nil`. `ConfiguracaoDeRefino` guarda versão do algoritmo, fração escolhida e identificadores verificados dos dois modelos.

- [ ] Escrever `cacheProNaoServeParaCandidata` com `#expect(pro != candidata)` e `trocaDePesosInvalida`. Testar interrupção entre os quatro WAVs, cache parcial, falta de RAM, stems prontos e troca de candidata de volta à base.
- [ ] Rodar `swift test --filter 'ChaveDeCacheTests|RefinoSeletivoNoPipelineTests'`. Esperar a falha de isolamento.
- [ ] Resolver o modo antes da primeira busca em `obterStems`. Para a candidata, usar `htdemucs-roformer-seletivo/<assinatura>/<chave>`. Incluir hashes de ambos os pesos, algoritmo, cobertura e geometria na assinatura. Confirmar o conjunto completo, finito e alinhado antes de publicar a pasta por troca atômica. A busca genérica do Set continua vendo só os caches convencionais.
- [ ] Sem memória simultânea, executar em sequência. Se a segunda passagem não couber, usar o Pro normal com aviso e retirar a candidata do conjunto efetivo. Preservar o erro explícito de Pro sem HTDemucs ou RoFormer. Respeitar stems fornecidos e cancelar sem publicar cache parcial.
- [ ] Repetir o filtro. Esperar reuso apenas da mesma assinatura e resultados antigos disponíveis. Conferir invalidação dos caches de análise, grade, pitch e letra para o novo vocal.
- [ ] Registrar `feat(cache): isolar as variantes de separação vocal`.

### A5 · Comparar no app e decidir a promoção

**Arquivos** — criar `Sources/RemixMotor/render/flags/refino_vocal_seletivo.{hpp,cpp}`. Alterar `Sources/RemixMotor/render/flags/catalogo.cpp`, `Sources/RemixCore/State/Pipeline+Render.swift`, `Sources/RemixCore/State/Pipeline+Planejamento.swift`, `Sources/RemixCore/State/Pipeline+AB.swift`, `Tests/RemixMotorTests/FlagsDoMotorTests.swift`, `Tests/RemixCoreTests/PreparoABComFlagsTests.swift`, `README.md` e `CHANGELOG.md`.

**Interface** — `registrar_refino_vocal_seletivo(Catalogo &)` registra `F-REFINO-VOCAL-SELETIVO` como marcador experimental de pré-processamento Swift. O motor recebe apenas stems e flags existentes na ABI. A flag não autoriza uma nova separação no C++.

- [ ] Escrever `proSeletivoSoEmAB` com `#expect(!fixas.contains("F-REFINO-VOCAL-SELETIVO"))`. Em `recuaSemFalsificarAB`, exigir erro `flagsIgnoradas` se o refino não ocorreu e o usuário pediu comparação.
- [ ] Rodar `swift test --filter 'FlagsDoMotorTests|FlagsFixasTests|PreparoABComFlagsTests|RefinoSeletivoNoPipelineTests'`. Confirmar a ausência inicial da candidata no catálogo.
- [ ] Ligar A4 apenas com `.demucsCoreMLPro` e a nova flag. No A/B usar um projeto Pro e gerar os dois lados a partir do mesmo mix, com a mesma versão do plano. Em `renderDaVersao` impedir o reuso de um render de separador ou pesos diferentes. Se precisar congelar a análise para isolar a diferença de áudio, preparar os dois arquivos via `ComponenteAB` e registrar a análise usada. Propagar o resultado real do preparo às opções de prévia e render. Se não houver trecho elegível, retirar a flag e registrar o motivo. Impedir o A/B de comparar uma candidata descartada.
- [ ] Repetir o filtro e o protocolo comum. Ouvir a voz isolada, a harmonia em seção instrumental e o remix com o mesmo plano. Aprovar pelo critério `.voz` e registrar as limitações no relatório.
- [ ] Registrar `feat(separacao): disponibilizar refino vocal seletivo para A/B` com os documentos.

**Decisão posterior** — separar voz principal de coros e remover reverb exigem referências distintas de voz principal, apoio, voz seca e ambiência. Avaliar cada tarefa em pares independentes antes de propor novos modelos. Manter os coros e a ambiência originais quando não houver evidência ou escolha explícita. Uma saída pública adicional exige revisão de stems, caches, planejador, exportação e ABI.

**Base técnica** — o [trabalho sobre Mel-Band RoFormer](https://arxiv.org/abs/2310.01809) fundamenta a comparação de estimativas. O [estudo de avaliação perceptual de separação](https://arxiv.org/abs/2507.06917) justifica combinar medidas objetivas e audição. A [consistência de mistura](https://arxiv.org/abs/1811.08521) orienta a conferência de soma. A seleção por divergência e a segunda passagem são hipóteses deste plano.
