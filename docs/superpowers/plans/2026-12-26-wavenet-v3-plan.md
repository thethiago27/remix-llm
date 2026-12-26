# Plano de implementação — C · WaveNet v3 para saturação

> **Para agentes de implementação** — usar `superpowers:executing-plans` ou `superpowers:subagent-driven-development` conforme o modo de execução escolhido. Acompanhar cada etapa com as caixas de seleção.

**Objetivo** — Avaliar se alvos reais e mais contexto temporal permitem aproximar a saturação de referência sem perder transientes, graves ou imagem estéreo.

**Arquitetura** — Comparar dados e arquitetura separadamente. Manter o contrato de estados da v2, com pesos v3 em pacote próprio. O C++ aplica o efeito apenas aos buses escolhidos no plano.

**Tecnologias** — PyTorch 2.7.0, coremltools 9.0, Accelerate BNNS Graph, Swift Testing e os scripts locais de treino.

**Especificação** — [Roteiro, contratos e protocolo de aceitação](../specs/2026-12-26-ml-de-audio-fases-1-e-3-design.md).

## Restrições globais

- macOS 27+, Apple Silicon, Swift 6, SwiftPM 6.2, C++20, `-O2` e `-ffp-contract=off`. Aplicam-se os contratos e as raízes de caminhos do roteiro.
- Sem rede nos testes comuns, sem serviço pago, sem downloads automáticos. Modelo opcional somente com confirmação, bytes e SHA-256 verificados.
- Uma branch por mudança lógica a partir da base indicada, sem commits em PR aberto. Cada entrega inclui testes e documentação. Manter flags experimentais fora do padrão e as referências golden intactas.

## Foco da revisão

- C1 · Um par com atraso variável, origem repetida em outra partição ou normalização independente pode distorcer a avaliação.
- C2 · Um trecho sem histórico suficiente mede o início artificial do estado em vez do efeito.
- C3 · Estados trocados ou compartilhados entre canais podem causar cliques ou vazamento de áudio.
- C4 · Perfil ausente, pesos trocados ou pacote corrompido não podem ser aceitos como v3.
- C5 · Volume mais alto, subgrave alterado ou perda de estéreo podem esconder regressões no teste cego.

---

## Mapa de arquivos e dependências

Branch proposta `feat/saturacao-wavenet-v3` a partir de `main`. Independente de A e B. Congelar os mesmos buses de entrada em todas as versões. Usar o [contrato local](../../../tools/treino-bnns/contrato.py), o [treino atual](../../../tools/treino-bnns/README.md) e o [estudo de modelagem de efeitos não lineares](https://arxiv.org/abs/2502.14405) como referências. A dilatação adicional e os critérios de promoção são hipóteses locais.

### C1 · Qualificar pares e medir a v2

**Arquivos** — criar `tools/treino-bnns/dados_v3.py`, `tools/treino-bnns/avaliar_v3.py` e `tools/treino-bnns/test_v3.py`. Documentar em `tools/treino-bnns/README.md`. Reutilizar `tools/treino-bnns/cadeias.py` apenas para o controle simulado.

**Interface** — `ler_pares(manifesto: Path, particao: str) -> list[ParDeSaturacao]`. Cada par identifica origem, entrada seca, saída processada, perfil, drive, autorização de treino e avaliação, processador e configuração, ganho comum e atraso em amostras. `medir(saida: Tensor, alvo: Tensor) -> dict[str, float | None]` devolve as medidas por par. Em `avaliar_v3.py` expor `--pares <manifesto> --particao validacao|teste --execucao <id>`. Associar a cada execução os caminhos das saídas já processadas e respectivas versões no manifesto local. Recusar resultados da mesma origem em partições distintas.

- [ ] Criar `test_par_desalinhado`, `test_origem_em_duas_particoes`, `test_sem_autorizacao`, `test_ganho_comum` e `test_silencio`. Para cópia idêntica com sinal exigir `assert medidas["esr"] == 0`. Para alvo silencioso registrar energia espúria e ESR indefinido.
- [ ] Rodar da raiz `tools/treino-bnns/.venv/bin/python -I tools/treino-bnns/test_v3.py`. Esperar falha de importação das funções novas.
- [ ] Validar `saturacao/manifesto.json` e os arquivos locais a 44.100 Hz. Corrigir só latência constante documentada e conferida por correlação em várias janelas. Recortar a interseção. Rejeitar deriva, canais invertidos, saturação digital acidental, ganho independente e valores não finitos. Preservar o nível do par. Registrar a calibração para a entrada de referência do motor a −18 dBFS RMS.
- [ ] Dividir por origem antes dos recortes. Incluir ataques de bateria, caudas, baixo sustentado, sinal estéreo, mix completa e vários drives por perfil. Medir a v2 instalada contra os alvos do teste apenas após congelar a candidata. Durante o desenvolvimento usar os pares de validação. Registrar ESR relativo, distância espectral multirresolução, erro de pico, fator de crista, energia lateral e soma mono em relação ao alvo.
- [ ] Repetir o teste Python. Com saídas de validação disponíveis, rodar `tools/treino-bnns/.venv/bin/python -I tools/treino-bnns/avaliar_v3.py --pares .stems/avaliacao-ml/saturacao/manifesto.json --particao validacao --execucao controle-v2`. Confirmar partições disjuntas e identificador do processador em cada par. Sem alvos autorizados, prosseguir apenas com testes de contrato, pesos de teste e simulação declarada. Bloquear conclusões perceptuais e publicação.
- [ ] Registrar `test(bnns): validar os pares e a referência da saturação`.

### C2 · Isolar dados de treino e campo receptivo

**Arquivos** — alterar `tools/treino-bnns/contrato.py`, `tools/treino-bnns/modelo.py`, `tools/treino-bnns/treinar.py` e `tools/treino-bnns/test_v3.py`.

**Interface** — `criar_modelo_v3(variante: str) -> WaveNetStateful` aceita `base` e `longa`. Acrescentar `--v3 --variante base|longa --pares <manifesto> --alvo real|simulado` ao treino. Sem `--v3` preservar os comandos anteriores. Proibir combinar `--v1` e `--v3`.

- [ ] Escrever `test_campo_receptivo` com `assert (rf_base, rf_longa) == (13873, 26161)`, `test_aquecimento` com `assert 26624 >= rf_longa - 1` e `test_retomar_outra_variante`. Verificar que trocar amostras futuras não altera a saída anterior.
- [ ] Rodar o teste Python de C1. Esperar falha por ausência da variante longa.
- [ ] Preservar kernel 13, 8 canais residuais, 16 de gate, condicionamento 16, bloco 2.048 e perfis `calor`, `fita` e `clube`. Na longa usar `DILATACOES_V2 + (1024,)`. A fórmula `1 + (kernel − 1) × soma(dilatações)` passa de 13.873 para 26.161 amostras, aproximadamente 315 e 593 ms. Medir tempo e memória de estados no Mac.
- [ ] Nas duas variantes de treino v3 usar 65.536 amostras por trecho, descartar 26.624 iniciais da perda e medir as 38.912 restantes. Manter a perda atual de `0,5 × ESR + 0,5 × ESR com pré-ênfase + 0,35 × STFT multirresolução`, com janelas de 256, 1.024 e 4.096 amostras. Identificar cada checkpoint pelo manifesto, perfil, variante, partição, semente e hiperparâmetros. Recusar retomada incompatível.
- [ ] Executar três ensaios comparáveis com a mesma semente, entradas, drives e orçamento de passos. Usar a arquitetura base com alvos simulados, a base com alvos reais e a longa com os mesmos alvos reais. Comparar também com os pesos v2 instalados. Se a longa empatar, escolher a menor. Preservar a v2 se nenhum ensaio melhorar a validação.
- [ ] Repetir os testes e, com manifesto local autorizado, fazer primeiro um treino curto por variante. Por exemplo, executar da raiz `tools/treino-bnns/.venv/bin/python -I tools/treino-bnns/treinar.py --v3 --variante longa --alvo real --pares .stems/avaliacao-ml/saturacao/manifesto.json --perfis calor --passos 2 --lote 1 --saida .stems/avaliacao-ml/saturacao/fumaca-longa`. Conferir perda finita, retomada e ausência de escrita nos pontos da v2.
- [ ] Registrar `feat(bnns): comparar treino pareado com e sem contexto estendido`.

### C3 · Exportar e provar continuidade no motor

**Arquivos** — alterar `tools/treino-bnns/exportar.py`, `tools/treino-bnns/verificar_bnns.cpp`, `tools/treino-bnns/test_v3.py` e `Tests/RemixMotorTests/SaturacaoNeuralTests.swift`. Conferir `Sources/RemixMotor/efeitos/saturacao_bnns.{hpp,cpp}`.

**Contrato** — `sat-bnns-v3` designa os pesos. `SaturacaoBNNS::versao() == 2` continua identificando a interface com estado. Tensores FP32 de áudio e saída `[1, 1, 2048]`, drive `[1, 1, 1]` em `[0, 1]` e pares `estado_in_N` e `estado_out_N` conforme `formas_dos_estados()`.

- [ ] Escrever `test_blocos_equivalem_ao_continuo` e `test_estado_incompleto`. No motor testar 1, 2.047, 2.048, 2.049 e vários blocos, impulso na fronteira, canal direito silencioso, nova faixa após sinal forte e troca de drive entre execuções. Exigir `#expect(erroMaximo <= 1e-4)` contra a execução contínua de referência.
- [ ] Rodar o teste Python e `swift test --filter SaturacaoNeuralTests`. Verificar que a ausência de metadados da variante ou um estado trocado são detectados.
- [ ] Adicionar `--v3 --variante base|longa` ao exportador. Reconstruir a arquitetura pelos metadados verificados, usar `ParaExportarStateful` e `para_mlmodelc_v2`. Comparar `forward` com `forward_stateful` e BNNS em série, sem reiniciar estados entre blocos do mesmo canal. Completar o último bloco com zeros e cortar a sobra.
- [ ] Rodar da raiz `tools/treino-bnns/.venv/bin/python -I tools/treino-bnns/exportar.py --v3 --variante longa --fumaca`. Verificar compilação e paridade pelo executável C++ com pesos de teste. Confirmar reinício por canal e por faixa e alocação de buffers antes do processamento, conforme o [fluxo BNNS Graph da Apple](https://developer.apple.com/videos/play/wwdc2024/10211/).
- [ ] Repetir os testes com a variante selecionada e os três perfis reais quando disponíveis. Empacotar localmente só se os três passarem. Criar `sat-bnns-v3.mlmodelc.zip` com `calor.mlmodelc`, `fita.mlmodelc` e `clube.mlmodelc`. Gerar bytes e SHA-256 do arquivo final, preservar os pacotes anteriores.
- [ ] Registrar `test(bnns): validar continuidade e paridade do pacote v3`.

### C4 · Resolver a versão uma vez por job

**Arquivos** — alterar `Sources/RemixCore/Audio/ModelosOpcionais.swift`, `Sources/RemixCore/Audio/CatalogoDeModelos.swift`, `Sources/RemixCore/State/Pipeline.swift`, `Sources/RemixCore/State/Pipeline+Planejamento.swift`, `Sources/RemixCore/State/Pipeline+Render.swift`, `Tests/RemixCoreTests/SaturacaoDoPlanoTests.swift` e `Tests/RemixCoreTests/CatalogoDeModelosTests.swift`.

**Interface** — `ResolucaoDeSaturacao` guarda `pasta: URL?`, `identificador: String?`, `flagsEfetivas: Set<FlagDoMotor.ID>` e `avisos: [String]`. Adaptar `pesosDeSaturacaoDoJob` para resolver essa estrutura antes da primeira prévia e reutilizá-la até o render.

- [ ] Escrever `v3NuncaEntraSemFlag`, `faltaPerfilClube`, `arquivoAdulterado`, `legadoDisponivel`, `semPesos` e `mesmaVersaoAteORender`. Com o repositório simulado exigir `#expect(resolucoes == 1)` mesmo com prévia e render.
- [ ] Rodar `swift test --filter 'SaturacaoNeuralNoPipelineTests|CatalogoDeModelosTests'`. Esperar falha no teste de resolução única.
- [ ] Manter `sat-bnns-v2` como padrão. Com as duas flags solicitar a v3 verificada, sem mistura de perfis ou versões. Na indisponibilidade retirar a flag v3, avisar e consultar o fluxo existente v2 → v1 → sem saturação. Usar o campo atual `pesos_saturacao`. Invalidar a comparação se a candidata cair. Se os arquivos mudarem durante o job, descartar a comparação e avisar.
- [ ] Repetir o filtro. Exigir avisos no log e em `render.json`, sem download ou substituição silenciosa dos pesos. Usar descritores injetados nos testes até existir pacote aprovado e publicado.
- [ ] Registrar `feat(modelos): resolver a saturação experimental por job`.

### C5 · Ligar a flag, validar e ouvir

**Arquivos** — criar `Sources/RemixMotor/render/flags/sat_neural_v3.{hpp,cpp}`. Alterar `Sources/RemixMotor/render/flags/catalogo.cpp`, `Sources/RemixMotor/render/flags/sat_neural.cpp`, `Sources/RemixCore/State/Pipeline+AB.swift`, `Tests/RemixMotorTests/SaturacaoNeuralTests.swift`, `Tests/RemixCoreTests/PreparoABComFlagsTests.swift`, `README.md`, `CHANGELOG.md` e `tools/treino-bnns/README.md`.

**Contrato** — `registrar_sat_neural_v3(Catalogo &)` registra `F-SAT-NEURAL-V3` experimental, dependente de `F-SAT-NEURAL`. A resolução efetiva de C4 deve corresponder ao pacote recebido pelo motor.

- [ ] Testar `v3SozinhaNaoAtiva`, `pacoteErradoNaoConta`, `subgraveProtegido`, `monoPermaneceMono` e `ladoBRecuou`. Com pesos e flags atuais exigir igualdade com a referência atual. Com a v3 verificar saídas finitas e a ausência de descontinuidade de bloco.
- [ ] Rodar `swift test --filter 'SaturacaoNeuralTests|SaturacaoNeuralNoPipelineTests|FlagsDoMotorTests|PreparoABComFlagsTests'`. Esperar falha pela ausência da flag nova.
- [ ] Validar a dependência e o pacote antes de `prepararSaturacaoNeural`. Preservar `saturarBus`, o ganho de entrada e sua restauração, `bypass_below_hz` com LR4, o bloqueio de DC e o processamento independente dos canais. Usar os campos atuais do Formato 2.
- [ ] Repetir o filtro e o protocolo comum. Depois de exportar os mesmos buses de entrada processados nas duas versões, repetir o comando de C1 com `--particao teste --execucao v2-contra-v3`. No teste reservado exigir menor ESR mediano e menor erro espectral por perfil, sem piora no P90 dos erros de ataque, crista, energia lateral e soma mono. Escutar os piores casos. Comparar v2 e v3 em `.artefatos` com loudness igualado e os mesmos buses, drive e corte de graves.
- [ ] Registrar `feat(motor): habilitar a WaveNet v3 em A/B experimental` com os documentos. Publicação e promoção dependem da decisão descrita no roteiro.

**Extensão posterior** — testar especialização para voz, bateria, baixo e master com referências dedicadas. Uma rede que acople os dois canais requer outro contrato de tensores e testes de fase. Um novo bus de voz ou perfil público requer mudança coordenada no schema, no validador e no C++, atrás de flag própria. Tratar cada hipótese em avaliação separada para distinguir seu efeito do ganho de contexto.
