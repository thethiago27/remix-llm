# RemixStudio — plano de ML para as fases 1 e 3

**Proposta de 26/12/2026** · Base local `2606b13` · Regras do [AGENTS.md](../../../AGENTS.md) · Nenhum treino, download ou avanço de flag faz parte desta entrega de planejamento.

O objetivo é ouvir a harmonia sem restos de voz, encaixar a voz no tempo sem apagar o swing e preservar o ataque da bateria ao saturar a mixagem. Cada mudança precisa demonstrar benefício isolado. As fases seguem o roteiro de evolução do produto. Para executar só os itens 1 e 3 do ranking de modelos, use os planos A e C.

| Ordem | Entrega independente | O que decide se avança |
|---|---|---|
| A · Fase 1 | [Separação vocal com HTDemucs e RoFormer](../plans/2026-12-26-separacao-vocal-plan.md) | Menos voz em `other` com a voz principal intacta. Preferência em `.voz`. |
| B · Fase 1 | [Grade com Beat This!](../plans/2026-12-26-grade-ritmica-plan.md) | Menos erros do primeiro tempo e menor desvio ante marcações humanas. Preferência em `.tempo`. |
| C · Fase 3 | [WaveNet v3 para saturação](../plans/2026-12-26-wavenet-v3-plan.md) | Acompanhar melhor o processamento de referência sem degradar transientes ou estéreo. Preferência em `.artefatos`. |

**Ordem sugerida** — começar por A1 e C1 para saber quais referências existem. Medir B1 com stems congelados. As três frentes seguem em branches próprias. Integrar A+B só após as duas comparações individuais. Treinar C com entradas fixas para que uma troca de separador não altere o resultado do experimento. No fim, repetir as medições com as candidatas aprovadas juntas.

## O que sabemos e o que falta medir

- O [separador Pro](../../../macos/RemixStudio/Sources/RemixCore/Audio/RefinadorVocalCoreML.swift) aproveita dois stems do HTDemucs e estima a voz com o RoFormer a partir do mix. A harmonia é o resíduo limitado em amplitude. Uma falha na extração vocal pode reaparecer nele. A [conversão GPU v2](../../../tools/conversao-coreml/README.md) reutiliza os pesos do v1. Paridade com PyTorch mede a conversão, enquanto a qualidade da separação exige referências independentes.
- O [verificador](../../../macos/RemixStudio/Sources/RemixCore/Qualidade/Verificador/Verificador.swift) consulta `detalhes.blocos` da fonte em `V-ATRASO-DA-GRADE`. O [render](../../../macos/RemixStudio/Sources/RemixMotor/metricas/v2/render.cpp) mede a distância dos ataques vocais à subdivisão mais próxima. Na amostra exploratória local, 3 dos 6 relatórios registraram 14 avisos ao todo. Em B1, repetir a contagem por ID de verificação e por gravação única antes de interpretar a frequência. Uma síncope intencional também pode produzir desvio. Os renders podem repetir a mesma faixa e não formam um conjunto de avaliação independente.
- A [WaveNet v2](../../../tools/treino-bnns/contrato.py) já usa estado contínuo, três perfis e memória de 13.873 amostras. Os [alvos atuais](../../../tools/treino-bnns/cadeias.py) são cadeias DSP. Alimentar essas cadeias com uma gravação real ainda produz um alvo simulado. Para avaliar a v3 contra um equipamento ou plugin são necessários pares autorizados da mesma entrada antes e depois do processamento.

## Protocolo comum de teste

1. Guardar os insumos **locais e autorizados** fora do Git, em `.stems/avaliacao-ml/<frente>/`. Usar `manifesto.json` com ID anônimo de faixa, grupo de origem, partição, autorização de uso, caminhos relativos, bytes, SHA-256, taxa, canais, duração e anotações específicas de cada frente. Registrar a licença dos pesos separadamente. Sem trechos comerciais baixados, credenciais ou parâmetros pessoais no repositório.
2. Separar por obra e gravação antes de recortar. Todas as versões, stems, níveis de drive e janelas da mesma origem ficam na mesma partição. Usar desenvolvimento para escolher a variante, teste reservado para a decisão. Se faltarem alvos, declarar a métrica indisponível e manter o experimento sem promoção. Sinais sintéticos verificam contratos e erros numéricos.
3. Fixar o plano, as versões de stems e loops, o trecho, a semente PCG64, as flags restantes e o hardware. Medir cada par na mesma máquina com cache frio e quente. Registrar por faixa e consolidar pela mediana dos deltas pareados por origem, com percentil 90 e pior caso. Informar cobertura, picos de memória e tempo por minuto. Separar silêncio de sinal válido, sem médias com valores indefinidos.
4. Cada suíte de avaliação grava fora do Git `<frente>/resultados/<execucao>/relatorio.json`. O relatório inclui versão do código, hashes dos pesos e do manifesto, modo solicitado e efetivo, parâmetros, motivos de recuo, erros, métricas de cada lado, diferenças e arquivos para A/B. Usar uma nova pasta por execução. Ausência, falha ou identidade de áudio do par impede contabilizar suposta vitória.
5. **Parada para o usuário** — ouvir pares sincronizados com loudness igualado pelo [PreparoAB](../../../macos/RemixStudio/Sources/RemixCore/Qualidade/AB/PreparoAB.swift) em **Qualidade ▸ Teste A/B…**. Usar o mesmo plano nas duas versões, uma diferença por experimento, critério fixado antes de ouvir e controles. Em `.preferencia` aplicar [decidirCorrecao](../../../macos/RemixStudio/Sources/RemixCore/Qualidade/AB/Resumo.swift), com melhora significativa no alvo (`p ≤ 0,05`), nenhuma piora significativa nos demais sintomas e confirmação do ouvinte. ABX verifica discriminabilidade. A paridade ainda requer tolerâncias numéricas. Se inconclusivo, manter o padrão.
6. Só após aprovação, abrir mudança separada para promover uma flag ou publicar pesos. Registrar o resultado em `CHANGELOG.md` e atualizar `README.md`. Para reverter, desligar a candidata e reutilizar os artefatos originais. Não apagar projetos, sessões ou caches anteriores.

## Como executar as verificações planejadas

Os caminhos `Sources/` e `Tests/` partem de `macos/RemixStudio/`. Os caminhos `tools/`, `docs/`, `.stems/`, `CHANGELOG.md` e `README.md` partem da raiz. Cada plano identifica arquivos novos. Os comandos específicos só existirão depois das tarefas correspondentes.

Preparar no mesmo terminal, na raiz do repositório, antes das verificações Swift.

```bash
export REMIX_ESTUDIO_RAIZ="$(mktemp -d)"
export REMIX_AB_RAIZ="$(mktemp -d)"
export REMIX_AVALIACAO_ML="$PWD/.stems/avaliacao-ml"
cd macos/RemixStudio
swift build
swift test --filter 'FlagsDoMotorTests|FlagsFixasTests|FlagsDoJobTests|BinomialTests|ResumoTests|PreparoABTests|ControladorABTests|GoldenRendersTests'
```

Os testes reais propostos são opt-in com `REMIX_ML_REAL=1` e precisam do manifesto local. A suíte comum usa dublês e sinais de teste, sem acesso a serviços. Para cada tarefa, executar o filtro indicado depois de escrever os testes e confirmar que detecta a lacuna. Se o filtro selecionar zero testes, corrigir o filtro. Repetir após a implementação e exigir zero falhas. Para os scripts, usar o ambiente Python documentado no projeto com `-I` e resolver importações locais como em `treinar.py`.

Ao fechar **cada** frente, executar `swift build`, `swift test` e `git diff --check`. Conferir que a saída sem flags e com as flags atuais continua idêntica à referência onde o contrato pede igualdade bit a bit. Teste pulado por falta de material nunca aprova um modelo. Preservar os arquivos golden. Guardar as evidências e os nomes dos testes que falharem.

## Compatibilidade e integração

- Swift 6, macOS 27+, Apple Silicon, SwiftPM 6.2, C++20, `-O2` e `-ffp-contract=off`. Python 3.11, PyTorch 2.7.0 e coremltools 9.0 apenas em `tools/`. Sem dependência nova. LLM fora do áudio e da decisão de qualidade.
- Cada candidata fica `experimental` no [catálogo C++](../../../macos/RemixStudio/Sources/RemixMotor/render/flags/catalogo.cpp). O [EstudioStore](../../../macos/RemixStudio/Sources/RemixStudio/State/EstudioStore.swift) continua usando apenas flags fixas. Exercitar pelo pedido A/B ou pelo teste de integração. O [Pipeline de A/B](../../../macos/RemixStudio/Sources/RemixCore/State/Pipeline+AB.swift) precisa recusar uma comparação em que a flag solicitada caiu. Se um par precisa de dois arquivos prontos, usar `ComponenteAB`.
- A escolha de modelos e o descarte de candidatas indisponíveis acontecem antes da prévia e do render. Preservar os avisos no log e em `render.json`, mantendo separadas as flags solicitadas e as efetivas. Cancelamento interrompe o trabalho e limpa só os temporários da tentativa. Nunca simular modelo disponível ou aprovação.
- Manter quatro stems, Formato 2 e ABI 15 com os campos existentes. Um arquivo de avaliação externo à ABI guarda a proveniência. Caso seja indispensável alterar um JSON ou assinatura da ABI, separar a migração, incrementar `rm_versao_abi()` e atualizar todos os testes de versão antes da integração. Mudanças de limiar da análise dependem de registro em [decisoes-limiares.md](../../decisoes-limiares.md) e aprovação por audição.
- As condições quantitativas dos planos são critérios propostos para o experimento. Congelar antes do teste reservado. As referências externas orientam o desenho e não predizem ganhos no RemixStudio.
