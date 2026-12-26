# Plano de implementação — B · Grade rítmica com Beat This!

> **Para agentes de implementação** — usar `superpowers:executing-plans` ou `superpowers:subagent-driven-development` conforme o modo de execução escolhido. Acompanhar cada etapa com as caixas de seleção.

**Objetivo** — Melhorar a posição das batidas e do primeiro tempo do compasso em 4/4, respeitando síncopes e mudanças reais de andamento.

**Arquitetura** — Medir a grade atual, comparar os pesos com a entrada fixa e depois avaliar o consenso entre mix e bateria. Usar o alinhamento atual como controle e recuo.

**Tecnologias** — Beat This!, conversor PyTorch → CoreML FP32, Swift Testing e consumidor C++ da grade.

**Especificação** — [Roteiro, contratos e protocolo de aceitação](../specs/2026-12-26-ml-de-audio-fases-1-e-3-design.md).

## Restrições globais

- macOS 27+, Apple Silicon, Swift 6, SwiftPM 6.2, C++20, `-O2` e `-ffp-contract=off`. Aplicam-se os contratos e as raízes de caminhos do roteiro.
- Sem rede nos testes comuns, sem serviço pago, sem downloads automáticos. Modelo opcional somente com confirmação, bytes e SHA-256 verificados.
- Uma branch por mudança lógica a partir da base indicada, sem commits em PR aberto. Cada entrega inclui testes e documentação. Manter flags experimentais fora do padrão e as referências golden intactas.

## Foco da revisão

- B1 · Uma síncope vocal ou um atraso de decodificação não deve virar erro de anotação.
- B2 · Checkpoint incompatível ou com identidade incorreta deve ser recusado antes de uso.
- B3 · Intro sem percussão, batida dobrada ou votação instável devem preservar a grade de controle.
- B4 · Alterar apenas a bateria ou a versão dos pesos deve invalidar o cache experimental.
- B5 · A comparação deve detectar a ausência da candidata mesmo se o render convencional terminar normalmente.

---

## Mapa de arquivos e dependências

Branch proposta `feat/grade-consenso` a partir de `main`. Pode começar sem A. Congelar os stems para toda a comparação. B2 e B3 dependem de B1. B3 pode usar `small0` mesmo se B2 reprovar `final0`. Consultar a [Frente E](../specs/2026-12-09-evolucoes-arquiteturais-design.md) e a [conversão atual](../../../tools/conversao-coreml/README.md).

### B1 · Separar erro de detecção, de alinhamento e de render

**Arquivos** — criar `Tests/RemixCoreTests/Suporte/MetricasDeGrade.swift` e `Tests/RemixCoreTests/AvaliacaoDeGradeTests.swift`. Ler `Sources/RemixCore/Audio/AlinhamentoDaGradeNeural.swift` e `Sources/RemixCore/AutoMix/Analysis/GradeDasBatidas.swift`.

**Interface** — `MetricasDeGrade.medir(referencia: [Double], previsao: [Double], tolerancia: Double) throws -> MedidasDeGrade`. Os instantes são em segundos. Guardar em `MedidasDeGrade` os acertos, falsos positivos, omissões, F1 opcional e erros absolutos em ms.

- [ ] Escrever `semDuplicarAcertos` com uma referência em 1 s e previsões em 0,99 e 1,01 s. Exigir `#expect(m.acertos == 1 && m.falsosPositivos == 1)`. Cobrir deslocamento de 71 ms, lista vazia, NaN, primeiro tempo errado e andamento pela metade. Uma voz sincopada com grade correta deve manter `#expect(m.f1 == 1)`.
- [ ] Rodar `swift test --filter AvaliacaoDeGradeTests`. Esperar falha por ausência das métricas.
- [ ] Implementar pareamento um a um em ordem temporal, maximizando acertos e depois minimizando a soma dos erros. Calcular F1 a ±70 ms, mediana e P90 dos erros pareados. Usar a [definição de F1 do mir_eval](https://mir-eval.readthedocs.io/latest/api/beat.html) como referência, sem dependência nova. Pontuar batidas e primeiros tempos em separado. Excluir trechos sem anotação, registrar os descartes.
- [ ] Definir `grade/manifesto.json` com mix, bateria, batidas, primeiros tempos, trechos válidos, mudanças de andamento e origem das marcações humanas. Incluir intro, break, swing, síncope, tempo variável e casos de metade ou dobro. Documentar o zero temporal do áudio decodificado. Conferir WAV e MP3 da mesma origem para evitar compensar o atraso duas vezes.
- [ ] Repetir o filtro. Com `REMIX_ML_REAL=1 swift test --filter AvaliacaoDeGradeTests` medir picos brutos, grade alinhada e grade usada pelo consumidor. Relatar os desvios vocais do render à parte. Fixar os cortes de avaliação antes da comparação, incluindo faixas com anotação humana revisada, como no conjunto JSIR do [MIREX 2026](https://music-ir.org/mirex/wiki/2026%3AAudio_Beat_Tracking_Results).
- [ ] Registrar `test(grade): medir batidas e primeiros tempos anotados`.

### B2 · Medir se a rede maior compensa

**Arquivos** — alterar `tools/conversao-coreml/converter_beat_this.py` e `tools/conversao-coreml/README.md`. Criar `tools/conversao-coreml/test_variantes_grade.py`. Ampliar `Tests/RemixCoreTests/ModelosReaisTests.swift`.

**Interface** — `carregar_variante(variante: str, checkpoint: Path, sha256_esperado: str, bytes_esperados: int) -> torch.nn.Module`. Expor `--variante small0|final0`, `--checkpoint` e o manifesto de identidade local `--manifesto`. Preservar o comando original para `small0`.

- [ ] Escrever `test_arquivo_divergente` garantindo que a função de carga não é chamada em caso de tamanho ou hash incorreto. Cobrir variante desconhecida, arquivo ausente, dimensões incompatíveis e preservação da saída de `small0`.
- [ ] Rodar da raiz `tools/treino-bnns/.venv/bin/python -I tools/conversao-coreml/test_variantes_grade.py`. Esperar falha por ausência de `carregar_variante`.
- [ ] Aceitar apenas arquivos locais verificados. Confirmar licença e procedência do [Beat This! oficial](https://github.com/CPJKU/beat_this) antes de obter pesos com autorização. Conferir sobreposição dos dados de treino com a avaliação. Separar resultados de origem incerta. Usar diretórios distintos para pacote, metadados e referências de cada variante.
- [ ] Exigir `mel_spec` FP32 de forma `[1, 1500, 128]` e 1.500 logits por saída de batidas e primeiros tempos. Repetir a comparação PyTorch/CoreML existente, com máximo absoluto de `1e-3` em FP32 e zero trocas de picos. Rejeitar a conversão divergente. Preservar a fixture original.
- [ ] Repetir o teste Python e o filtro `swift test --filter 'ModelosReaisTests|AvaliacaoDeGradeTests'` com os artefatos verificados e `REMIX_MODELOS_REAIS` configurado. Comparar `small0` e `final0` no mesmo mix. Registrar paridade, qualidade, RAM e tempo separadamente. Se o novo peso não compensar, prosseguir com o pequeno.
- [ ] Registrar `test(coreml): comparar variantes do Beat This em FP32`.

### B3 · Usar a bateria como segunda evidência

**Arquivos** — alterar `Sources/RemixCore/Audio/AnalisadorDeGradeCoreML.swift` e `Tests/RemixCoreTests/GradeNeuralNucleoTests.swift`. Criar `Sources/RemixCore/Audio/ConsensoDaGrade.swift`.

**Interface** — `ConsensoDaGrade.combinar(mix: LogitsDaGrade, bateria: LogitsDaGrade?, inicios: [Double]) -> LogitsDaGrade`. `LogitsDaGrade` contém `beat: [Float]` e `downbeat: [Float]` obtidos de `AnalisadorDeGrade.logits`. Encaminhar o resultado a `AlinhamentoDaGradeNeural.alinhar(iniciosDaAnalise:duracao:beat:downbeat:modelo:)`.

- [ ] Criar `silencioMantemMix`, `metadeEDobroNaoFundem`, `viradaSemConsenso`, `concordanciaReforcaPico` e `finalParcial`. Para bateria ausente, não finita ou deslocada exigir `#expect(resultado == mix)`. Confirmar limites estritamente crescentes e a mesma contagem de compassos.
- [ ] Rodar `swift test --filter GradeNeuralNucleoTests`. Esperar falha pela ausência de `ConsensoDaGrade`.
- [ ] Processar as entradas separadamente com os mesmos pesos, origem temporal e janelas. Comparar grupos de quatro compassos completos. Exigir ao menos dois picos de cada entrada, mesma fase na votação local, mesma contagem de batidas e correspondência um a um dentro da tolerância vigente. Proteger silêncio e empates. Em qualquer dúvida conservar os logits do mix.
- [ ] Nos grupos aceitos testar média simples dos logits, sem alterar limiares do motor. Revalidar fase global, limites e duração após o alinhamento. Se inválido, retornar a grade original. Registrar grupos usados e recusados fora da ABI.
- [ ] Repetir B1 e B3. No desenvolvimento cruzar cada checkpoint aceito com mix sozinho e mix mais bateria. Comparar a fusão apenas contra o mesmo checkpoint no mix. Escolher uma variante e congelar parâmetros. Medir no teste reservado contra `small0` no mix. Exigir melhora da mediana de F1 dos primeiros tempos e queda do erro temporal mediano, sem queda de F1 de batidas, aumento do P90 ou novos erros de metade e dobro.
- [ ] Registrar `feat(grade): avaliar consenso local entre mix e bateria`.

### B4 · Isolar as entradas e a persistência

**Arquivos** — alterar `Sources/RemixCore/Persistencia/CacheDaGradeNeural.swift`, `Sources/RemixCore/State/Pipeline+Contexto.swift` e `Tests/RemixCoreTests/GradeNeuralNoPipelineTests.swift`. Conferir `Sources/RemixCore/State/Pipeline+AutoMix.swift`. Se vencer um peso novo, alterar `Sources/RemixCore/Audio/CatalogoDeModelos.swift`, `Sources/RemixCore/Audio/ModelosOpcionais.swift` e `Tests/RemixCoreTests/CatalogoDeModelosTests.swift`.

**Interface** — acrescentar a `gradeComCache` os argumentos `bateria: URL? = nil` e `variante: VarianteDeGrade = .atual`. A variante experimental especifica SHA-256 do modelo, versão de alinhamento e uso de bateria.

- [ ] Testar `trocaSoDaBateria`, `trocaSoDosPesos`, `trocaDosInicios`, `cacheAntigoContinuaValido` e `setPreservaBase`. Com duas leituras idênticas exigir `#expect(inferenciasNaSegundaLeitura == 0)`.
- [ ] Rodar `swift test --filter 'GradeNeuralNoPipelineTests|CatalogoDeModelosTests'` e confirmar falha com as assinaturas antigas.
- [ ] Em `comGradeNeural` passar `stems.arquivo("drums")` para a fusão somente quando `stems.disponiveis.contains("drums")`. Derivar uma chave experimental dos insumos atuais, bateria efetiva, limites da análise e variante. Não gravar o recuo na chave experimental. Manter o caminho convencional de `insumosDaFaixaDoSet`. Se necessário, cadastrar o artefato aprovado com identidade própria e instalação opcional verificada.
- [ ] Repetir o filtro. Confirmar que a falta de bateria em variante que exige fusão preserva a base, gera aviso e invalida o par.
- [ ] Registrar `feat(cache): distinguir os insumos da grade experimental`.

### B5 · Comparar no render e ouvir

**Arquivos** — criar `Sources/RemixMotor/render/flags/grade_consenso.{hpp,cpp}` e alterar `Sources/RemixMotor/render/flags/catalogo.cpp`, `Sources/RemixCore/State/Pipeline+Planejamento.swift`, `Sources/RemixCore/State/Pipeline+Render.swift`, `Sources/RemixCore/State/Pipeline+AB.swift`, `Tests/RemixMotorTests/GradeNeuralTests.swift`, `Tests/RemixCoreTests/PreparoABComFlagsTests.swift`, `README.md` e `CHANGELOG.md`.

**Contrato** — `F-GRADE-CONSENSO` experimental requer `F-GRADE-NEURAL`. Registrar com `registrar_grade_consenso`. Usar `GradeNeural.modelo` para identificar a estratégia efetiva em `detalhes.grade_neural`. Se apenas o checkpoint vencer, pular a fusão em B4 e substituir os nomes da flag, dos dois arquivos e do registro nesta tarefa por `F-GRADE-MODELO`, `grade_modelo.{hpp,cpp}` e `registrar_grade_modelo`, com a mesma dependência. Se nenhuma variante vencer, encerrar em B3.

- [ ] Testar `candidataSemGradeBase`, `previaERenderUsamMesmaGrade` e `recuoInvalidaPar`. Verificar que o lado B nunca recebe silenciosamente o cache de A.
- [ ] Rodar `swift test --filter 'GradeNeuralTests|GradeNeuralNoPipelineTests|PreparoABComFlagsTests|FlagsDoMotorTests'` e confirmar a rejeição da flag ainda sem registro.
- [ ] Registrar a flag, resolver a variante antes da prévia, conservar a mesma grade no render e rejeitar o A/B se o modo efetivo divergir. Manter fixos `F-VOZ-MICRO-QUANT`, swing, plano e stems.
- [ ] Repetir o filtro, `swift test --filter 'EsticarNaGradeTests|GoldenRendersTests'` e o protocolo comum. Ouvir em `.tempo`, incluindo intros e viradas. Registrar resultado, custo e procedimento de recuo. Sem aprovação, manter o padrão.
- [ ] Registrar `feat(grade): expor a variante experimental ao teste cego` com os documentos.
