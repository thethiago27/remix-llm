# Implementation Plan

## Overview

O plano implementa a feature da Letra sobre o `RemixCore`, sem mexer no motor C++ (D3). Os comandos rodam em `macos/RemixStudio`: `swift build`, `swift test` e `swift run RemixStudio`. Caminhos que começam por `Sources/` ou `Tests/` são relativos a essa pasta.

A ordem segue as dependências: primeiro os modelos e as funções puras (determinísticas, com testes de propriedade), depois o transcritor da Apple e o cache, o alinhador, a ferramenta `ler_letra`, os prompts, os ajustes e o enxerto no Pipeline, e por fim a interface e a suíte de avaliação. Cada Correctness Property do design tem uma tarefa própria, ao lado do que ela verifica.

As marcas `_Requirements:_`, `**Property N:**` e `**Validates: Requirements**` ficam em inglês porque o formato de spec exige, como nos outros documentos.

## Tasks

- [x] 1. Modelos e utilidades puras da letra (`Sources/RemixCore/Letra`)
  - [x] 1.1 Modelos da Transcrição (`Letra/TranscricaoDaVoz.swift`)
    - `PalavraTranscrita` (texto, inicio, fim, confianca?) e `TranscricaoDaVoz` (transcritor, idioma, palavras), `Sendable`/`Equatable`/`Codable`, com o JSON compacto do Modelo 1 (`versao`, `transcritor`, `idioma`, `palavras` como `[texto, inicio, fim, confianca?]`)
    - Leitura e escrita pelo `LeitorJSON`/`EscritorJSON` do projeto, tolerante a `confianca` ausente
    - _Requirements: 1.2, 2.6_
  - [x] 1.2 Normalização da Letra (`Letra/NormalizacaoDaLetra.swift`)
    - Normalização da Letra (minúsculas, sem acento via `folding`, sem pontuação, um espaço só), `tokens(_:)`, distância de edição entre listas de tokens e Similaridade de Palavras (1 − distância/|maior|)
    - Testes de exemplo: pares com similaridade 1,0, 0,0 e intermediária; normalização de acentos e pontuação
    - _Requirements: 6.10, 12.3_
  - [x] 1.3 Extração de palavras das runs (`Letra/ExtratorDePalavras.swift`)
    - `ExtratorDePalavras.palavras(de:intervalo:)`: função pura que recebe pares (texto da run, intervalo, confiança) e devolve `[PalavraTranscrita]`, repartindo o intervalo de uma run com várias palavras por número de caracteres e interpolando runs sem intervalo (Componente 1)
    - **Property 1: Palavras das runs**
    - **Validates: Requirements 1.2**

- [x] 2. Transcritor de voz (`Sources/RemixCore/Letra`)
  - [x] 2.1 Protocolo e idiomas (`Letra/TranscritorDeVoz.swift`)
    - `protocol TranscritorDeVoz` (identificador, `disponivel()`, `idiomas()`, `transcrever(...)`, `transcreverTrecho(...)`) e `IdiomasDeFala` (aceitos, instalados), como no Componente 1
    - _Requirements: 1.1, 1.2, 4.1_
  - [x] 2.2 Transcritor da Apple (`Letra/TranscritorDaApple.swift`)
    - `import Speech`; `SpeechTranscriber(locale:...attributeOptions:[.audioTimeRange, .transcriptionConfidence])`, `SpeechAnalyzer(inputAudioFile:modules: finishAfterFile:true)`, consumo de `results` finalizados, extração via `ExtratorDePalavras`; `disponivel()` por `SpeechTranscriber.isAvailable`; `idiomas()` por `supportedLocales`/`installedLocales`; idioma não instalado devolve `nil`; sem rede
    - Cancelamento: checar `Task.isCancelled`, chamar `cancelAndFinishNow()` e lançar `CancellationError`; `transcreverTrecho` por recorte temporário para a Escolha do Idioma
    - _Requirements: 1.1, 1.3, 1.5, 1.7, 3.5, 4.5_

- [x] 3. Cache da Letra (`Sources/RemixCore/Persistencia`)
  - [x] 3.1 `CacheDaLetra` (`Persistencia/CacheDaLetra.swift`)
    - Espelha o `CacheDePitchVocal`: pasta `pastaDeDetalhes`, chave da Transcrição = assinatura da Voz Separada (`CacheDeAnalise.assinaturaDaAnalise`) + identificador do transcritor + `versao` + idioma; gravação atômica (temporário + `replaceItemAt`); leitura tolerante (ausente/ilegível → `nil`); cache da `DecisaoDeIdioma` por assinatura da voz
    - **Property 2: Cache ida e volta**
    - **Property 3: Chave de cache sensível**
    - **Validates: Requirements 2.1, 2.2, 2.4, 2.5, 2.6, 3.8**

- [x] 4. Letra Colada (`Sources/RemixCore/Letra`)
  - [x] 4.1 Leitor da Letra Colada (`Letra/LetraColada.swift`)
    - `LetraColada.ler(_:) -> [LinhaColada]`: linhas não vazias viram linhas; descarta marcação de seção entre colchetes e marcas de repetição (`x2`, `2x`, `(x2)`, `bis`); guarda grafia original e tokens
    - Testes de exemplo: linhas de seção e de repetição descartadas, palavras na ordem, texto preservado
    - _Requirements: 5.5, 5.6_

- [x] 5. Letra Alinhada e Alinhador (`Sources/RemixCore/Letra`)
  - [x] 5.1 Modelos da Letra Alinhada (`Letra/LetraAlinhada.swift`)
    - `OrigemDaLetra`, `ComoEscolhido`, `PalavraDaLetra`, `LinhaDaLetra`, `Gancho`, `LetraAlinhada` do Modelo 2, com `textoParaHash` determinístico
    - _Requirements: 3.10, 6.1, 6.2_
  - [x] 5.2 Linhas a partir da Transcrição (`Letra/AlinhadorDaLetra.swift`, Algoritmo 1)
    - Quebra por silêncio ≥ 0,45 s entre palavras; divisão de linha > 8 tempos no maior silêncio interno até ≤ 8 tempos ou uma palavra; `posicao(t, inicios)` reimplementada em Swift (convenção `[compasso, tempo]`)
    - Testes de exemplo: quebra por pausa, divisão por tamanho, Posições na Grade
    - _Requirements: 6.3, 6.4_
  - [x] 5.3 Grade e seções (Algoritmo 3)
    - Posição na Grade de início/fim; segundos; seção pelo ponto médio (bordas na primeira/última); Anacruse e fim depois da seção; confiança por palavra (< 0,5 incerta) e por linha
    - **Property 6: Seção pelo ponto médio**
    - **Validates: Requirements 6.6, 6.7, 6.8, 6.9, 6.12, 6.13**
  - [x] 5.4 Alinhamento da Letra Colada (Algoritmo 2)
    - Needleman–Wunsch entre tokens colados (ordem do texto) e transcritos (ordem do tempo); palavra colada casada herda tempos (`ancorada`), sem par interpola; bloco de ≥ 4 transcritas sem par vira linha transcrita; Fração Ancorada e `alinhamentoFraco` < 0,3; sem Transcrição, linhas só texto (`coladaSemTempos`)
    - **Property 4: Letra Colada preservada**
    - **Property 5: Interpolação monótona**
    - **Validates: Requirements 5.7, 5.8, 5.9, 5.10, 5.11, 5.12, 5.13, 5.14, 6.14**
  - [x] 5.5 Ganchos (Algoritmo 4)
    - Agrupa linhas de ≥ 2 palavras com Similaridade ≥ 0,75 por união determinística; grupos de ≥ 2 linhas viram `Gancho` (`R1`...) com vezes, seções na ordem da análise e ids das linhas
    - **Property 8: Ganchos**
    - **Validates: Requirements 6.10, 6.11**
  - [x] 5.6 Alinhador completo e determinismo (`AlinhadorDaLetra.alinhar`)
    - Junta 5.2–5.5 numa função pura `alinhar(transcricao:analise:colada:idioma:como:transcritor:)`; registra origem, idioma, como, números e confiança/Fração Ancorada
    - **Property 7: Determinismo do Alinhador**
    - **Validates: Requirements 3.10, 6.1, 6.2, 6.15**

- [x] 6. Escolha do Idioma (`Sources/RemixCore/Letra`)
  - [x] 6.1 `EscolhaDoIdioma` (`Letra/EscolhaDoIdioma.swift`)
    - `PreferenciaDeIdioma`, `DecisaoDeIdioma` e `decidir(preferencia:colada:transcritor:voz:analise:cache:)` do Componente 3: fixo; colada por `NLLanguageRecognizer`; único instalado; trecho de teste de até 30 s em até 3 idiomas com maior soma de confianças e empate pela ordem; decisão em cache; `nil` quando falta o modelo
    - Testes de exemplo com `TranscritorFalso`: cada ramo, empate, reuso da decisão em cache, idioma da colada sem modelo
    - _Requirements: 3.2, 3.3, 3.4, 3.5, 3.6, 3.7, 3.9_

- [x] 7. Ferramenta `ler_letra` (`Sources/RemixCore/Qualidade/Ferramentas`)
  - [x] 7.1 Declaração e resposta (`Ferramentas/Letra.swift`)
    - Campo `letra: LetraAlinhada?` em `FerramentasV2` e `static let lerLetra`; declaração de `ler_letra` (com `secoes?` restrito aos ids) só quando há letra, logo depois de `inspecionar_analise`; despacho e resposta JSON do Modelo 3 (cabeçalho, ganchos, seções, `secoes_sem_letra`, sem tempos, aviso em transcrita/fraca); argumentos conferidos como em `inspecionar_analise`
    - **Property 10: `ler_letra` só com letra**
    - **Property 11: Argumentos de `ler_letra`**
    - **Validates: Requirements 7.1, 7.2, 7.3, 7.4, 7.5, 7.6, 7.7, 7.8, 7.9**
  - [x] 7.2 Orçamento, auditoria e MCP
    - `ler_letra` conta como Execução de Ferramenta sem outro orçamento; tipo `.letra` em `RegistroDeConteudoCarregado`; `DetectorDeLeituraSemAvanco.ferramentasDeLeitura` inclui `ler_letra`; teste de que o `ServidorMCPLocal` lista `ler_letra` e devolve a mesma resposta ao Claude Code
    - _Requirements: 7.10, 7.11, 7.12, 7.13, 7.14_

- [x] 8. Prompts e instrução de sistema (`Sources/RemixCore/Planejamento`, `Recursos/Prompts`)
  - [x] 8.1 Resumo da Letra (`Prompts.resumoDaLetra`, Algoritmo 5)
    - Cabeçalho, linha por seção com letra, seções sem letra, até 3 Ganchos; corte em 1.500 caracteres numa quebra de linha com marca
    - **Property 9: Resumo limitado**
    - **Validates: Requirements 8.3, 8.4**
  - [x] 8.2 Pedidos, instrução e planejadores
    - Marcador `{letra}` em `planejar_v2.txt`/`revisar_v2.txt`/`PROMPT_SISTEMA_V2.txt`; `resumoDaLetra?` em `planejarV2`/`revisarV2`; `comLetra` em `sistemaV2` e `ConstrutorDeInstrucoes.planejar` (linha de `ler_letra` com aviso); `PlanejadorGeminiV2` e `PlanejadorClaudeCode` passam a `LetraAlinhada` ao pedido e à instrução
    - **Property 12: Bytes de prompt sem letra**
    - **Validates: Requirements 8.1, 8.2, 8.5, 8.6, 8.7, 8.8**

- [x] 9. Ajustes, projeto e opções (`Sources/RemixCore/State`, `Models`, `Persistencia`)
  - [x] 9.1 Chave da Letra nos Ajustes da Qualidade (`State/AjustesDaQualidade.swift`) — + campo em `OpcoesDoJob` (adiantado de 9.2 p/ compilar)
    - `letraParaOPlanejador: Bool = true`, `CodingKeys` `"letra_para_o_planejador"`, `init(from:)` default `true`, cópia em `aplicar(em:)`; texto `avisoDaLetra` (Google/Anthropic) e menção à letra em `avisoDoClaude`
    - Testes de exemplo: padrão ligado, ausência no JSON vira ligado, cópia nas opções, textos de privacidade
    - _Requirements: 9.1, 9.2, 9.3, 9.6, 9.7_
  - [x] 9.2 Opções e projeto (`State/FilaDeJobs.swift`, `State/Estudio.swift`, `Models/Projeto.swift`, `Persistencia/RepositorioDeProjetos.swift`)
    - `OpcoesDoJob.letraParaOPlanejador`; `OpcoesDoProjeto.idiomaDaLetra: String?` (`"idioma_da_letra"`, ausente = automático) com projetos antigos abrindo iguais; Letra Colada em `letra.txt` na pasta do projeto com `lerLetraColada`/`salvarLetraColada` (atômico)/`removerLetraColada`
    - Testes de exemplo: projeto antigo byte a byte igual, idioma ida e volta, letra salva/lida/removida
    - _Requirements: 3.1, 5.2, 5.3_

- [x] 10. Etapa da Letra no Pipeline (`Sources/RemixCore/State/Pipeline.swift`)
  - [x] 10.1 `etapaDaLetra` e enxerto no Pipeline
    - `etapaDaLetra(...)` do Componente 8: respeita a Chave, `precisaTranscrever` (voz ≥ 0,1), Escolha do Idioma, cache/transcrição, Alinhador; chamada em `prepararV2` (antes das `FerramentasV2`) e na ação `.analisar`; `FerramentasV2(letra:)` e planejadores recebem a `LetraAlinhada`; progresso e log sem o texto; `letraEmCache(de:)` para a UI; `ResultadoDoJob.letra`; `VersaoDoPlano.letra` (origem, idioma, transcritor, nº de palavras, SHA-256) ou `nil`
    - _Requirements: 1.4, 1.6, 1.8, 1.9, 9.4, 9.5, 9.8, 9.9, 10.1, 10.2, 10.3, 10.4, 10.5, 10.6, 10.7, 10.8, 11.6_
  - [x] 10.2 `TranscritorFalso` e testes de integração do Pipeline (`Tests/RemixCoreTests`)
    - `TranscritorFalso` roteirizado (Transcrição fixa, contagem de chamadas, indisponível/idioma ausente/erro/cancelamento); testes do Pipeline: segue sem letra com log, cancelamento não grava cache, sem voz pula, Chave desligada pula, reaproveita cache, Clássico/Regras não recebem letra
    - _Requirements: 1.4, 1.5, 1.6, 1.8, 1.9, 2.2, 2.3, 9.4, 9.5, 9.8, 9.9_

- [x] 11. Interface (`Sources/RemixStudio/Views`)
  - [x] 11.1 Painel da letra na Tela de Análise (`Views/Analise/AnaliseView.swift`)
    - Letra por seção (ou linhas sem seção) montada por `letraEmCache` sem job; Ganchos e palavras incertas destacados; origem/idioma/como; colar/editar/remover a Letra Colada com limite de 20.000 caracteres; seletor de idioma (Automático + idiomas aceitos); mensagens de "desligada em Ajustes ▸ Qualidade" e "como obter"
    - _Requirements: 5.1, 5.4, 5.15, 11.1, 11.2, 11.3, 11.4, 11.5, 11.6, 11.7, 11.8_
  - [x] 11.2 Idiomas da letra em Ajustes ▸ Modelos (`Views/Ajustes/Modelos.swift`)
    - Lista de `SpeechTranscriber.supportedLocales` com situação (instalado/baixando/não instalado); instalar com confirmação explícita e progresso via `AssetInstallationRequest`; erro mantém a situação; aviso quando o transcritor não está disponível
    - _Requirements: 4.1, 4.2, 4.3, 4.4, 4.6_

- [x] 12. Suíte de Avaliação da Letra (`Tests/RemixCoreTests`)
  - [x] 12.1 Testes de avaliação sob variáveis de ambiente
    - `REMIX_TESTE_FALA=1`: transcreve fala sintetizada (`AVSpeechSynthesizer`) com frase conhecida e confere WER ≤ 0,5; `REMIX_TESTE_LETRA=1` com `letra.txt` ao lado de `vocals.wav`: imprime WER, Fração Ancorada e tempo; WER sobre a Normalização da Letra; pular sem as variáveis
    - _Requirements: 12.1, 12.2, 12.3, 12.4_

## Notes

- Escopo: só `RemixCore`, `RemixStudio` e os testes; o motor C++ (`RemixMotor`) não muda (D3). A letra não entra no plano, no schema nem no render.
- Compatibilidade: sem Letra Alinhada, as ferramentas, a instrução de sistema e os pedidos do v2 saem byte a byte iguais aos de hoje (Property 12); projetos e ajustes antigos abrem sem migração.
- Testes: `swift test` em `macos/RemixStudio`. As Correctness Properties usam `swift-property-based`. A transcrição real e a Suíte de Avaliação da Letra ficam atrás de `REMIX_TESTE_FALA` e `REMIX_TESTE_LETRA`; o resto usa o `TranscritorFalso`.
- Limiares (0,45 s, 8 tempos, 0,5, 0,75, 0,3, 30 s, 1.500 caracteres, 20.000 caracteres) são valores iniciais, a calibrar com a Suíte de Avaliação da Letra.
- As tarefas de Correctness Property ficam junto do código que verificam; o grafo abaixo dá a ordem de execução por ondas.

## Task Dependency Graph

```json
{
  "waves": [
    { "id": 0, "tasks": ["1.1", "1.2", "9.1"] },
    { "id": 1, "tasks": ["1.3", "2.1", "3.1", "4.1", "5.1", "9.2"] },
    { "id": 2, "tasks": ["2.2", "5.2", "6.1", "11.2"] },
    { "id": 3, "tasks": ["5.3"] },
    { "id": 4, "tasks": ["5.4"] },
    { "id": 5, "tasks": ["5.5"] },
    { "id": 6, "tasks": ["5.6"] },
    { "id": 7, "tasks": ["7.1", "8.1", "12.1"] },
    { "id": 8, "tasks": ["7.2", "8.2"] },
    { "id": 9, "tasks": ["10.1"] },
    { "id": 10, "tasks": ["10.2", "11.1"] }
  ]
}
```
