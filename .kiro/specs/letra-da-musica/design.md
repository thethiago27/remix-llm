# Design Document

## Overview

Esta feature dá a letra da música ao planejador v2. Hoje o LLM recebe só BPM, tom, seções, energia e fração de voz; nenhuma palavra. O desenho acrescenta uma **Etapa da Letra** ao Pipeline que, para um job com um Planejador v2 e a Chave da Letra ligada:

1. escolhe o idioma (preferência do projeto, Letra Colada ou um trecho de teste);
2. transcreve a Voz Separada (`vocals.wav`) no próprio Mac com `SpeechAnalyzer` + `SpeechTranscriber`, guardando a Transcrição em cache;
3. alinha a Transcrição à grade de compassos e às seções da análise, agrupa as linhas repetidas (Ganchos) e, se houver Letra Colada, troca as palavras transcritas pelas coladas herdando os tempos;
4. entrega a **Letra Alinhada** ao Planejador v2 de duas formas: o **Resumo da Letra** no pedido da sessão e a ferramenta **`ler_letra`**, com o detalhe por seção.

O desenho segue três restrições que vêm do repositório e das decisões do usuário:

- **Nada quebra sem letra.** Sem Letra Alinhada (Chave desligada, sem voz, modelo de fala ausente, transcritor indisponível), as ferramentas, a instrução de sistema e os pedidos do v2 saem byte a byte iguais aos de hoje; o Planejador Clássico e o Planejador por Regras não mudam.
- **On-device por padrão.** A transcrição nunca manda áudio nem texto pela rede; o único dado que sai do Mac é a letra que vai ao planejador na nuvem, sob a Chave da Letra.
- **Determinismo onde dá.** O Alinhador da Letra, o Leitor da Letra Colada, o Resumo da Letra e a resposta de `ler_letra` são funções puras da Transcrição, da análise e da Letra Colada: as mesmas entradas dão a mesma saída. Só a transcrição em si (o `SpeechTranscriber`) e a instalação de modelos de fala dependem do sistema.

### Verificações feitas para este design

- A API do `Speech.framework` foi lida no `.swiftinterface` do SDK do macOS 27 instalado (`SpeechAnalyzer`, `SpeechTranscriber`, `AnalyzerInput`, `AssetInventory`, `AssetInstallationRequest`, `AttributeScopes.SpeechAttributes` com `audioTimeRange` e `transcriptionConfidence`). O `SpeechTranscriber.Result` traz `text: AttributedString`, `range: CMTimeRange` e `alternatives`. O construtor `SpeechAnalyzer(inputAudioFile:modules:...)` e `analyzeSequence(from:)` transcrevem um arquivo inteiro; `cancelAndFinishNow()` interrompe.
- O padrão do `CacheDePitchVocal` (assinatura da Voz Separada + identificador do modelo + versão do formato, gravação atômica por arquivo temporário, pasta `pastaDeDetalhes`) é reaproveitado no `CacheDaLetra`.
- O ponto de entrada no Pipeline é o `prepararV2` (monta `FerramentasV2` e os detalhes do job) e o `detalhesDoJob`/`obterStems` (já têm a Voz Separada e a análise em mãos). A ação "Só analisar" retorna antes do planejamento, então a Etapa da Letra para ela entra logo depois da análise.
- A convenção `[compasso, tempo]` (Posição na Grade) e o limiar de pausa vocal (silêncio de 120 ms) vêm de `MotorNativo+Detalhes` / `detalhes.cpp` (`frases` e `posicao`); o limiar de quebra de linha da letra (0,45 s) é desta feature e fica calibrável.
- As declarações de ferramentas, a instrução de sistema e os pedidos do v2 têm testes que fixam os bytes (`PromptSistemaV2Tests`, `FerramentasLocaisTests`, `FerramentasDoMotorTests`, `PlanejadorGeminiV2Tests`). O desenho mantém esses bytes quando não há letra, acrescentando conteúdo só sob `comLetra`/`resumoDaLetra`.

## Architecture

### Onde o código vive

Um módulo novo `RemixCore/Letra/` concentra a feature; o resto são pontos de enxerto em arquivos existentes.

| Arquivo | Papel |
|---|---|
| `RemixCore/Letra/TranscricaoDaVoz.swift` | Modelos `PalavraTranscrita` e `TranscricaoDaVoz` e o JSON do cache |
| `RemixCore/Letra/TranscritorDeVoz.swift` | Protocolo `TranscritorDeVoz` e `IdiomasDeFala` (disponibilidade, idiomas aceitos e instalados) |
| `RemixCore/Letra/TranscritorDaApple.swift` | `TranscritorDaApple`: `SpeechAnalyzer` + `SpeechTranscriber`, extração de palavras, cancelamento |
| `RemixCore/Letra/LetraColada.swift` | `LetraColada.ler(_:)`: texto colado em linhas e palavras |
| `RemixCore/Letra/LetraAlinhada.swift` | Modelos `PalavraDaLetra`, `LinhaDaLetra`, `Gancho`, `LetraAlinhada` e o JSON de `ler_letra` |
| `RemixCore/Letra/AlinhadorDaLetra.swift` | `AlinhadorDaLetra`: monta a Letra Alinhada (função pura) |
| `RemixCore/Letra/EscolhaDoIdioma.swift` | `EscolhaDoIdioma`: decide o idioma |
| `RemixCore/Letra/NormalizacaoDaLetra.swift` | Normalização da Letra, tokens, distância de edição, Similaridade de Palavras |
| `RemixCore/Persistencia/CacheDaLetra.swift` | `CacheDaLetra`: Transcrições e decisões de idioma em cache |
| `RemixCore/Qualidade/Ferramentas/Letra.swift` | `ler_letra`: declaração, despacho e resposta JSON (extensão de `FerramentasV2`) |

Pontos de enxerto em arquivos existentes:

- `FerramentasV2` (`FerramentasV2.swift`, `FerramentasDoMotor.swift`): guarda a `LetraAlinhada?`, declara e despacha `ler_letra`, registra o conteúdo carregado, trata-a como leitura no detector de duplicadas.
- `ServidorMCPLocal` / `PlanejadorClaudeCode`: `ler_letra` entra na lista de ferramentas MCP por tabela (o servidor já reflete `FerramentasV2.declaracoes`).
- `Prompts` (`Prompts.swift`, `Recursos/Prompts/`): `resumoDaLetra`, parâmetro opcional em `planejarV2`/`revisarV2`/`sistemaV2`, e a linha de `ler_letra` no `PROMPT_SISTEMA_V2`.
- `ConstrutorDeInstrucoes`: parâmetro `comLetra` que acrescenta a linha de `ler_letra`.
- `PlanejadorGeminiV2` e `PlanejadorClaudeCode`: passam a `LetraAlinhada` ao pedido e à instrução.
- `Pipeline` (`State/Pipeline.swift`): a Etapa da Letra em `prepararV2` e na ação "Só analisar"; a `LetraAlinhada` no `ResultadoDoJob`; o registro na `VersaoDoPlano`.
- `AjustesDaQualidade`: a Chave da Letra (`letraParaOPlanejador`), o texto de privacidade, a letra no aviso do Claude.
- `OpcoesDoJob` / `OpcoesDoProjeto` / `Estudio`: a Chave da Letra no job, o idioma e a Letra Colada no projeto.
- `Projeto` / `RepositorioDeProjetosEmDisco`: a Letra Colada num arquivo na pasta do projeto, o idioma preferido no `projeto.json`.
- `RemixStudio/Views/Analise/AnaliseView.swift` e `Ajustes/Modelos.swift`: o painel da letra e a lista de idiomas de fala.

### Modelo de execução

A Etapa da Letra roda no `actor MotorNativo`/`Pipeline` como as outras etapas: `async`, com progresso e cancelamento cooperativo. O `TranscritorDaApple` encapsula o `SpeechAnalyzer` (que trabalha por `AsyncSequence`); o cancelamento do job chama `cancelAndFinishNow()`. A transcrição é a parte cara (segundos a dezenas de segundos), então o cache a evita nos jobs seguintes.

## Components and Interfaces

### Componente 1: Transcritor de voz (`RemixCore/Letra`)

```swift
public protocol TranscritorDeVoz: Sendable {
    /// Identificador estável para a chave de cache (ex.: "apple-speechtranscriber-v1").
    var identificador: String { get }
    /// O transcritor funciona neste Mac (framework presente e SpeechTranscriber.isAvailable).
    func disponivel() async -> Bool
    /// Os idiomas (BCP-47) que o transcritor aceita e os que já têm Modelo de Fala instalado.
    func idiomas() async -> IdiomasDeFala
    /// Transcreve o arquivo inteiro no idioma dado; `nil` se o idioma não está instalado.
    /// Propaga CancellationError; interrompe a análise em andamento ao ser cancelado.
    func transcrever(_ voz: URL, idioma: String, progresso: @escaping @Sendable (Double) -> Void) async throws -> TranscricaoDaVoz?
    /// Transcreve só um trecho [inicio, inicio+duracao) para a Escolha do Idioma.
    func transcreverTrecho(_ voz: URL, idioma: String, inicio: Double, duracao: Double) async throws -> TranscricaoDaVoz?
}

public struct IdiomasDeFala: Sendable, Equatable {
    public let aceitos: [String]      // BCP-47, ordem de preferência do sistema
    public let instalados: [String]
}
```

`TranscritorDaApple` implementa o protocolo com o `Speech.framework`:

- `disponivel()` devolve `SpeechTranscriber.isAvailable`.
- `idiomas()` lê `SpeechTranscriber.supportedLocales` e `installedLocales` e devolve os identificadores BCP-47 na ordem do sistema.
- `transcrever(_:idioma:progresso:)`: cria `SpeechTranscriber(locale:transcriptionOptions:[] reportingOptions:[] attributeOptions:[.audioTimeRange, .transcriptionConfidence])`, confere `installedLocales` (idioma ausente devolve `nil`), abre `AVAudioFile(forReading: voz)`, monta `SpeechAnalyzer(inputAudioFile:modules:[transcriber] finishAfterFile: true)`, consome `transcriber.results` (só resultados finalizados), e para cada `Result` extrai as palavras com `ExtratorDePalavras.palavras(de: result.text, intervalo: result.range)`. O progresso vem de `range.end / duração`.
- `transcreverTrecho(...)`: copia `[inicio, inicio+duracao)` para um arquivo temporário e transcreve esse trecho; devolve a Transcrição com os tempos deslocados para 0 (a Escolha do Idioma só usa a soma das confianças).
- Cancelamento: a tarefa que consome `results` checa `Task.isCancelled`; ao cancelar, chama `analyzer.cancelAndFinishNow()` e lança `CancellationError`.

`ExtratorDePalavras.palavras(de:intervalo:)` é a **função pura** testável de 1.2: percorre as *runs* do `AttributedString`; cada run tem `audioTimeRange: CMTimeRange?` e `transcriptionConfidence: Double?`. Divide o texto da run em palavras por espaço; quando uma run tem mais de uma palavra, reparte o intervalo proporcionalmente ao número de caracteres de cada palavra (bordas não decrescentes), herdando a confiança da run. Runs sem `audioTimeRange` herdam o intervalo por interpolação entre as vizinhas com tempo. Saída: `[PalavraTranscrita]` ordenada por início, sem texto vazio, com `fim >= inicio`.

### Componente 2: Cache da Letra (`CacheDaLetra`)

Espelha o `CacheDePitchVocal`. Grava em `GerenciadorDeCaches.pastaDeDetalhes`.

```swift
public struct CacheDaLetra: Sendable {
    public static let versao = "letra-v1"
    public let pasta: URL

    // chave: assinaturaDaAnalise(vocal) + identificador do transcritor + versao + idioma
    func arquivoDaTranscricao(voz: URL, transcritor: String, idioma: String) throws -> URL
    public func lerTranscricao(voz: URL, transcritor: String, idioma: String) throws -> TranscricaoDaVoz?
    @discardableResult public func gravarTranscricao(_ t: TranscricaoDaVoz, voz: URL, transcritor: String) throws -> URL

    // decisão de idioma automático por trecho de teste
    func arquivoDaDecisao(voz: URL, transcritor: String) throws -> URL
    public func lerDecisaoDeIdioma(voz: URL, transcritor: String) throws -> DecisaoDeIdioma?
    @discardableResult public func gravarDecisaoDeIdioma(_ d: DecisaoDeIdioma, voz: URL, transcritor: String) throws -> URL
}
```

Gravação atômica (arquivo temporário + `replaceItemAt`), leitura tolerante (arquivo ausente ou JSON ilegível vira `nil`). A assinatura da Voz Separada usa `CacheDeAnalise.assinaturaDaAnalise(mix: voz)`, já existente.

### Componente 3: Escolha do Idioma (`EscolhaDoIdioma`)

```swift
public enum PreferenciaDeIdioma: Equatable, Sendable {
    case automatico
    case fixo(String)   // BCP-47
}

public struct DecisaoDeIdioma: Sendable, Equatable, Codable {
    public let idioma: String
    public let como: ComoEscolhido     // fixado | coladaDominante | trechoDeTeste | unico
    public let candidatos: [String]
}
```

`EscolhaDoIdioma.decidir(preferencia:colada:transcritor:voz:analise:cache:)` segue a ordem dos Requisitos 3.2–3.9:

1. `.fixo(l)` → usa `l`.
2. Automático + Letra Colada → língua dominante do texto (`NLLanguageRecognizer`); se ela tem Modelo de Fala instalado, usa-a (`como = coladaDominante`); se não, devolve `nil` com o motivo "idioma X não instalado".
3. Automático, sem colada, um único instalado → esse (`como = unico`), sem trecho de teste.
4. Automático, sem colada, vários instalados → se há `DecisaoDeIdioma` em cache para a Voz Separada, usa-a; senão transcreve o mesmo trecho de teste em até 3 instalados (ordem do sistema), escolhe a maior soma de confianças, empate pela ordem; grava a decisão.
5. Trecho de teste: até 30 s a partir do início da Seção da Original de maior fração de voz (`transcreverTrecho`).

A Escolha devolve `(idioma: String?, como: ComoEscolhido, candidatos: [String])`. `idioma == nil` sinaliza "seguir sem Transcrição".

### Componente 4: Leitor da Letra Colada (`LetraColada`)

`LetraColada.ler(_ texto: String) -> [LinhaColada]` (função pura):

- separa por quebras de linha; descarta linhas vazias após `trim`;
- descarta linhas que são só marcação de seção entre colchetes (`^\[.*\]$`) ou só marca de repetição (cobrindo `x2`, `2x`, `(x2)` e `bis`);
- cada linha restante vira `LinhaColada(texto: original, palavras: [palavras na ordem])`, guardando a grafia original para exibição e os tokens normalizados para o alinhamento.

### Componente 5: Alinhador da Letra (`AlinhadorDaLetra`)

`AlinhadorDaLetra.alinhar(transcricao:analise:colada:idioma:como:transcritor:) -> LetraAlinhada` é a **função pura** central. Etapas:

1. **Linhas transcritas** (Algoritmo 1): quebra as palavras da Transcrição em linhas a cada silêncio ≥ 0,45 s entre palavras consecutivas; divide uma linha que passa de 8 tempos da grade no maior silêncio interno até cada parte ter ≤ 8 tempos ou uma palavra só.
2. **Letra Colada** (Algoritmo 2), quando há colada e Transcrição: emparelha as palavras coladas com as transcritas; cada palavra colada emparelhada herda o início/fim da transcrita; as não emparelhadas recebem tempos interpolados; blocos de ≥ 4 palavras transcritas sem par viram linhas transcritas intercaladas. Mantém as linhas da colada como escritas.
3. **Sem Transcrição, só colada**: linhas só com texto, sem tempos nem seções, `semTempos = true`.
4. **Grade e seções** (Algoritmo 3): Posição na Grade de início e fim de cada linha com tempo; seção pelo ponto médio (bordas na primeira/última seção); Anacruse se o início é antes do começo da seção; "termina depois" se o fim passa do fim da seção.
5. **Ganchos** (Algoritmo 4): agrupa linhas de ≥ 2 palavras com Similaridade de Palavras ≥ 0,75; grupos com ≥ 2 linhas viram `Gancho` (`R1`, `R2`...).
6. **Confiança**: palavra incerta se confiança < 0,5; confiança da linha transcrita = média das palavras; "confiança" da linha colada = fração de Palavras Ancoradas dela; Fração Ancorada global; `alinhamentoFraco` se < 0,3.

Determinístico: ordenação por tempo e por índice estável, sem conjunto/dicionário iterado por ordem de hash.

### Componente 6: Ferramenta `ler_letra` (`FerramentasV2`)

`FerramentasV2` ganha um campo `letra: LetraAlinhada?` (default `nil`) e a constante `static let lerLetra = "ler_letra"`.

- **Declaração** (`declaracoesLocais`): quando `letra != nil`, insere a declaração de `ler_letra` logo depois de `inspecionar_analise`, com `secoes?` restrito aos ids de `analise.secoes`. Quando `letra == nil`, a lista é idêntica à de hoje (`nomesLocais` não muda; os testes continuam válidos).
- **Despacho** (`despachar`): `case Self.lerLetra: lerLetraDaFerramenta(...)`.
- **Resposta** (Modelo da resposta de `ler_letra`, abaixo): JSON com cabeçalho (origem, transcritor, idioma, como, número de palavras, confiança/Fração Ancorada, aviso), `ganchos`, `secoes` pedidas com as linhas, e `secoes_sem_letra`. Argumentos conferidos como em `inspecionar_analise`: chave desconhecida, seção inexistente ou tipo errado → recusa com o formato.
- **Registro/auditoria**: `anotarConteudoCarregado` ganha `case ler_letra` com um tipo novo `.letra` em `RegistroDeConteudoCarregado.Item.Tipo`; `DetectorDeLeituraSemAvanco.ferramentasDeLeitura` inclui `ler_letra`.
- **MCP**: como o `ServidorMCPLocal` espelha `FerramentasV2.declaracoes` e despacha por nome, `ler_letra` aparece e responde ao Claude Code sem mudança no servidor; só a ordem/entrada da lista é coberta por teste.

### Componente 7: Prompts e instrução de sistema

- `Prompts.resumoDaLetra(_ letra: LetraAlinhada) -> String`: monta o Resumo da Letra (Requisito 8.3), ≤ 1.500 caracteres, cortado numa quebra de linha com marca de corte.
- `Prompts.planejarV2(..., resumoDaLetra: String? = nil)` e `revisarV2(..., resumoDaLetra: String? = nil)`: quando `resumoDaLetra != nil`, inserem o bloco logo depois do `{resumo}` da análise; quando `nil`, o texto é byte a byte o de hoje. Os modelos `planejar_v2.txt`/`revisar_v2.txt` ganham um marcador `{letra}` que, vazio, não muda os bytes (a troca numa passada já suporta marcador vazio).
- `Prompts.sistemaV2(..., comLetra: Bool = false)` e `ConstrutorDeInstrucoes.planejar(..., comLetra: Bool = false)`: `comLetra` acrescenta a linha de `ler_letra` à lista de ferramentas (análoga à linha `{rag}`/`{audio}`), com o aviso de que a transcrição erra palavras. `comLetra == false` → bytes de hoje. O `PROMPT_SISTEMA_V2.txt` ganha o marcador `{letra}` ao lado de `{rag}`.

### Componente 8: Pipeline (Etapa da Letra)

No `prepararV2`, antes de montar `FerramentasV2`, e na ação `.analisar`, depois da análise:

```
func etapaDaLetra(analise, stems, opcoes, eventos) async throws -> LetraAlinhada?
  guard opcoes.letraParaOPlanejador else { return nil }           // R9.4
  let colada = repositorio.lerLetraColada(projeto)
  guard precisaTranscrever(analise) || colada != nil else { ... }  // R1.9
  guard await transcritor.disponivel() else { log; return letraSoColada(colada) }  // R1.4 / R5.13
  let (idioma, como, candidatos) = EscolhaDoIdioma.decidir(...)
  guard let idioma else { log; return letraSoColada(colada) }      // R3.9 / R1.5
  let transcricao = cache.lerTranscricao(...) ?? (try await transcritor.transcrever(...))  // R1/R2
  // erros nao-cancelamento: log e segue sem Transcricao (R1.6)
  return AlinhadorDaLetra.alinhar(transcricao, analise, colada, idioma, como, transcritor.identificador)
```

`precisaTranscrever(analise)` = alguma `Secao.vocal >= 0,1`. A `LetraAlinhada` vai para `FerramentasV2(letra:)`, para `PlanejadorGeminiV2.planejarV2(letra:)` / `PlanejadorClaudeCode`, e para `ResultadoDoJob.letra`. O log traz origem, idioma, como, número de palavras/linhas/Ganchos e confiança/Fração Ancorada — nunca o texto. A `VersaoDoPlano` ganha `letra: ResumoDaLetraNaVersao?` (origem, idioma, transcritor, número de palavras, SHA-256 do texto) ou `nil`.

A Tela de Análise monta a Letra Alinhada sem job: `Pipeline.letraEmCache(de: projeto)` lê a Transcrição do cache (se houver) + a Letra Colada e chama o Alinhador — espelhando `analiseEmCache`.

### Componente 9: Ajustes, projeto e UI

- `AjustesDaQualidade.letraParaOPlanejador: Bool = true`, chave `CodingKeys` `"letra_para_o_planejador"`, `init(from:)` com default `true` (R9.3), copiada em `aplicar(em:)`. Texto `avisoDaLetra` e menção à letra em `avisoDoClaude`.
- `OpcoesDoJob.letraParaOPlanejador: Bool`. `OpcoesDoProjeto.idiomaDaLetra: String?` (nil = automático). A Letra Colada vai **fora** do `projeto.json`, num arquivo `letra.txt` na pasta do projeto (como os stems).
- `RepositorioDeProjetosEmDisco`: `lerLetraColada`, `salvarLetraColada` (atômico), `removerLetraColada`.
- `AnaliseView`: painel da letra por seção (ou linhas sem seção), com Ganchos e palavras incertas destacados, origem/idioma/como, seletor de idioma, e as mensagens de "desligada"/"como obter".
- `Ajustes/Modelos.swift`: seção "Idiomas da letra" com a lista de `SpeechTranscriber.supportedLocales`, situação (instalado/baixando/não instalado), botão instalar com confirmação, progresso via `AssetInstallationRequest`, e aviso quando `SpeechTranscriber` não está disponível.

## Data Models

### Modelo 1: Transcrição (`TranscricaoDaVoz`)

```swift
public struct PalavraTranscrita: Sendable, Equatable, Codable {
    public let texto: String
    public let inicio: Double   // s na original
    public let fim: Double
    public let confianca: Double?   // 0..1 quando informada
}
public struct TranscricaoDaVoz: Sendable, Equatable, Codable {
    public let transcritor: String
    public let idioma: String
    public let palavras: [PalavraTranscrita]
}
```

JSON compacto do cache: `{ "versao": "letra-v1", "transcritor": ..., "idioma": ..., "palavras": [[texto, inicio, fim, confianca?], ...] }`.

### Modelo 2: Letra Alinhada (`LetraAlinhada`)

```swift
public enum OrigemDaLetra: String, Sendable, Codable { case transcrita, colada, coladaSemTempos }

public struct PalavraDaLetra: Sendable, Equatable {
    public let texto: String
    public let inicio: Double?
    public let fim: Double?
    public let incerta: Bool        // transcrita com confianca < 0,5
    public let ancorada: Bool?      // so nas coladas
}
public struct LinhaDaLetra: Sendable, Equatable, Identifiable {
    public let id: String           // "L1", "L2"...
    public let texto: String
    public let palavras: [PalavraDaLetra]
    public let inicioS: Double?
    public let fimS: Double?
    public let inicioNaGrade: [Double]?   // [compasso, tempo]
    public let fimNaGrade: [Double]?
    public let secao: String?       // id da Secao da Original
    public let anacruse: Bool
    public let terminaDepoisDaSecao: Bool
    public let confianca: Double?   // media (transcrita) ou Fracao Ancorada da linha (colada)
    public let gancho: String?      // id do Gancho
    public let origem: OrigemDaLetra
}
public struct Gancho: Sendable, Equatable, Identifiable {
    public let id: String           // "R1"...
    public let texto: String        // a primeira linha do grupo
    public let vezes: Int
    public let secoes: [String]
    public let linhas: [String]     // ids das Linhas da Letra
}
public struct LetraAlinhada: Sendable, Equatable {
    public let origem: OrigemDaLetra
    public let transcritor: String
    public let idioma: String
    public let comoEscolhido: ComoEscolhido
    public let semTempos: Bool
    public let alinhamentoFraco: Bool
    public let numeroDePalavras: Int
    public let confiancaMedia: Double?     // transcrita
    public let fracaoAncorada: Double?     // colada
    public let linhas: [LinhaDaLetra]
    public let ganchos: [Gancho]
    public var textoParaHash: String       // concatenacao deterministica, para o SHA-256 da Versao do Plano
}
```

### Modelo 3: Resposta de `ler_letra`

```json
{
  "origem": "colada", "transcritor": "apple-speechtranscriber-v1",
  "idioma": "pt-BR", "como": "coladaDominante",
  "palavras": 184, "fracao_ancorada": 0.78,
  "aviso": "A letra foi corrigida pela letra colada; os tempos vem da transcricao e podem errar.",
  "ganchos": [{"id": "R1", "texto": "vai, vai, vai", "vezes": 3, "secoes": ["S3", "S5", "S7"]}],
  "secoes": [
    {"id": "S3", "rotulo": "C", "linhas": [
      {"id": "L10", "texto": "vai, vai, vai", "inicio": [48, 3.5], "fim": [50, 1.0],
       "inicio_s": 94.1, "gancho": "R1", "anacruse": true, "confianca": 0.81,
       "palavras_incertas": []}
    ]}
  ],
  "secoes_sem_letra": ["S1", "S2"]
}
```

Transcrita ou fraca: `aviso` diz que as palavras/tempos podem estar errados. Sem tempos: `{"sem_tempos": true, "linhas": ["..."]}` sem `secoes`. Números arredondados pelo `SaidaDaFerramenta` (2 casas).

## Algoritmos

### Algoritmo 1: linhas a partir da Transcrição

Entrada: palavras ordenadas; `iniciosCompasso`. Varre as palavras; abre uma linha na primeira; fecha quando o intervalo até a próxima palavra ≥ 0,45 s (ou acabou). Para cada linha, mede a duração em tempos de grade (via Posição na Grade do início e do fim). Enquanto > 8 tempos e > 1 palavra, divide no maior silêncio interno entre palavras consecutivas, recursivamente. Saída: linhas transcritas, cada uma com as suas palavras e os tempos.

### Algoritmo 2: alinhar a Letra Colada à Transcrição

Distância de edição (Needleman–Wunsch) entre as listas de tokens normalizados: coladas (na ordem do texto) × transcritas (na ordem do tempo). Custo: 0 para token igual, 1 para substituição/inserção/remoção; um "quase igual" (Similaridade de Palavras do par de tokens ≥ limiar de caractere) conta como casamento para fins de âncora. Do alinhamento:

- palavra colada casada com transcrita → herda `[inicio, fim]`, `ancorada = true`;
- palavra colada sem par → `ancorada = false`, tempos por interpolação linear entre as âncoras vizinhas (inícios não decrescentes; antes da primeira âncora, usa o início da primeira; depois da última, o fim da última);
- bloco de ≥ 4 transcritas sem par → vira uma linha transcrita, inserida na posição temporal entre as linhas coladas.

Fração Ancorada = âncoras / total de palavras coladas.

### Algoritmo 3: grade e seções

Para cada linha com tempo: `inicioNaGrade = posicao(inicioS, inicios)`, `fimNaGrade = posicao(fimS, inicios)` (a mesma `posicao` de `detalhes.cpp`, reimplementada em Swift). Ponto médio `(inicioS+fimS)/2`; seção = a `Secao` cujo intervalo em segundos (de `iniciosCompasso[compassoInicio]` a `iniciosCompasso[compassoInicio+compassos]`) contém o ponto médio; antes da primeira → primeira; depois da última → última. `anacruse = inicioS < inicio da seção`; `terminaDepoisDaSecao = fimS > fim da seção`.

### Algoritmo 4: Ganchos

Normaliza cada linha em tokens. Agrupa por Similaridade de Palavras ≥ 0,75 (comparando linhas de ≥ 2 palavras), por união incremental determinística (ordem das linhas). Cada grupo com ≥ 2 linhas é um Gancho; `vezes` = tamanho; `texto` = a primeira linha (menor id); `secoes` = seções distintas das linhas, na ordem da análise. Ids `R1`, `R2`... na ordem da primeira ocorrência.

### Algoritmo 5: Resumo da Letra

Linhas: cabeçalho (`origem`, `idioma`, confiança média/Fração Ancorada, aviso se transcrita/fraca); por seção com letra, `Sx (rótulo): "primeira linha" — N linhas`; `Sem letra: S1, S2`; até 3 Ganchos `R1 ×3: S3, S5, S7 — "texto"`. Corta em 1.500 caracteres numa quebra de linha e marca `… (resumo cortado)`.

## Error Handling

| Situação | Resposta |
|---|---|
| `SpeechTranscriber` indisponível (R1.4) | Pipeline segue; sem colada, sem letra; com colada, `coladaSemTempos`; log do motivo |
| Modelo de Fala ausente (R1.5, R3.9) | Pipeline segue sem Transcrição; log aponta Ajustes ▸ Modelos |
| Falha de transcrição não-cancelamento (R1.6) | Pipeline segue sem Transcrição; log do erro |
| Cancelamento (R1.7, R1.8) | `cancelAndFinishNow()`, `CancellationError`, nada gravado no cache |
| Sem voz na original (R1.9) | pula a transcrição; log |
| Letra Colada > 20.000 caracteres (R5.4) | a Tela de Análise recusa e diz o limite; nada é salvo |
| Cache ilegível (R2.4) | tratado como ausente; transcreve de novo |
| Argumento inválido em `ler_letra` (R7.9) | recusa com o formato; não conta como erro do laço |

Todos os erros recuperáveis da Etapa da Letra são contidos no Pipeline: a letra é um enriquecimento, nunca uma causa de falha do job.
## Correctness Properties

Cada propriedade vira um teste de propriedade (`swift-property-based`), salvo a Property 12, que é um golden de bytes.

### Property 1: Palavras das runs
`ExtratorDePalavras.palavras`, para qualquer lista de runs com intervalos e confiança, devolve palavras sem texto vazio, ordenadas por início, com `fim >= inicio`; a soma das durações das palavras de uma run cabe no intervalo da run, sem sobra nem falta além de um epsilon.
**Validates: Requirements 1.2**

### Property 2: Cache ida e volta
Para qualquer `TranscricaoDaVoz` gerada, gravar e ler de volta do `CacheDaLetra` dá uma Transcrição igual à gravada.
**Validates: Requirements 2.6**

### Property 3: Chave de cache sensível
Mudar a assinatura da voz, o transcritor, a versão do formato ou o idioma muda o nome do arquivo de cache; manter os quatro mantém o nome.
**Validates: Requirements 2.1**

### Property 4: Letra Colada preservada
Para qualquer texto colado e qualquer Transcrição, cada palavra colada aparece exatamente uma vez na Letra Alinhada, na ordem do texto, e os inícios das palavras nunca decrescem.
**Validates: Requirements 5.10**

### Property 5: Interpolação monótona
As palavras coladas sem âncora recebem inícios dentro do intervalo das âncoras vizinhas e não decrescentes em relação às palavras anteriores.
**Validates: Requirements 5.9**

### Property 6: Seção pelo ponto médio
Para qualquer análise com seções contíguas e qualquer Linha da Letra com tempo, a seção atribuída contém o ponto médio da linha, ou é a primeira quando o ponto médio está antes de todas, ou a última quando está depois de todas.
**Validates: Requirements 6.6, 6.7**

### Property 7: Determinismo do Alinhador
Alinhar duas vezes as mesmas entradas (Transcrição, análise e Letra Colada) produz Letras Alinhadas iguais.
**Validates: Requirements 6.15**

### Property 8: Ganchos
Toda Linha da Letra com um Gancho pertence a um grupo de pelo menos 2 linhas com Similaridade de Palavras de pelo menos 0,75 entre si, e nenhum grupo de uma linha só vira Gancho.
**Validates: Requirements 6.10, 6.11**

### Property 9: Resumo limitado
Para qualquer Letra Alinhada, o Resumo da Letra tem no máximo 1.500 caracteres e, quando cortado, termina na marca de corte.
**Validates: Requirements 8.4**

### Property 10: `ler_letra` só com letra
As declarações das Ferramentas do v2 incluem `ler_letra` se e somente se há Letra Alinhada no job; sem ela, a lista de ferramentas é igual à de hoje.
**Validates: Requirements 7.1, 7.2**

### Property 11: Argumentos de `ler_letra`
Uma chave desconhecida, uma seção inexistente ou um tipo errado são recusados com a mensagem do formato; um `secoes` válido devolve só as seções pedidas, na ordem da análise.
**Validates: Requirements 7.3, 7.4, 7.9**

### Property 12: Bytes de prompt sem letra
Sem Letra Alinhada, `Prompts.planejarV2`, `Prompts.revisarV2`, `Prompts.sistemaV2` e `ConstrutorDeInstrucoes.planejar` produzem, para as mesmas entradas, os mesmos bytes de hoje.
**Validates: Requirements 8.5, 8.7, 8.8**

## Testing Strategy

Swift Testing + `swift-property-based`, como o resto do `RemixCoreTests`. A transcrição real do `Speech.framework` fica atrás de variáveis de ambiente (`REMIX_TESTE_FALA`, `REMIX_TESTE_LETRA`); o resto usa um `TranscritorFalso` roteirizado (devolve uma Transcrição fixa, conta chamadas, simula indisponível, idioma ausente, erro e cancelamento), como o projeto já faz com transportes e modelos.

### Testes por exemplo e de integração

- Pipeline com `TranscritorFalso`: indisponível, idioma ausente e erro seguem sem letra com log (R1.4–1.6); cancelamento não grava cache (R1.8); sem voz pula (R1.9); Chave desligada pula a etapa (R9.4, R9.5); Clássico e Regras não recebem letra (R9.8, R9.9).
- Escolha do Idioma: fixo, único, dominante da colada, trecho de teste com empate e decisão em cache (R3).
- `ler_letra`: resposta por seção, seções sem letra, sem tempos, aviso em transcrita ou fraca, registro de conteúdo e leitura duplicada (R7).
- MCP: `ler_letra` na lista do Claude Code e a mesma resposta para os mesmos argumentos (R7.13, R7.14).
- Suíte de Avaliação da Letra (variáveis de ambiente): fala sintetizada com WER de no máximo 0,5 (R12.1); por referência local, WER mais Fração Ancorada mais tempo (R12.2).

## Design Decisions

- **D1 — Transcritor da Apple, sem peso.** Escolhido pelo usuário: já vem no macOS 27, com tempo e confiança por palavra, sem download do app e sem áudio na rede. O risco (treinado em fala, sem benchmark público em canto) é mitigado pela Letra Colada e medido pela Suíte de Avaliação da Letra. Um `TranscritorDeVoz` protocolar deixa a porta aberta para um Whisper ou Parakeet opcional depois, sem refazer o alinhamento nem a UI.
- **D2 — Letra fora do `projeto.json`.** A Letra Colada vai para `letra.txt` na pasta do projeto (como os stems), não para o `projeto.json`, para não inchar o manifesto nem mexer na compatibilidade byte a byte dos projetos antigos. O idioma preferido, curto, fica no `projeto.json` (`idioma_da_letra`, ausente = automático).
- **D3 — Letra não vai ao motor.** Como o campo `espacial`, a Letra Alinhada é só do planejamento: não entra no plano, no schema nem no render. O remix não muda por causa dela; ela muda as escolhas do planejador.
- **D4 — Enriquecimento, nunca bloqueio.** Toda falha da Etapa da Letra é contida e logada; o job continua. A letra é opcional por construção, então os caminhos sem letra preservam os bytes de hoje e os testes existentes.
- **D5 — Correção pela Letra Colada por alinhamento, não por substituição cega.** As palavras vêm da colada (corretas), os tempos vêm da transcrição (aproximados). O alinhamento por distância de edição tolera a Transcrição errar palavras — o cenário esperado — e ainda assim posiciona a letra certa na grade. A Fração Ancorada mede a confiança do casamento e vira aviso quando baixa.
- **D6 — `ler_letra` separada do Resumo da Letra.** O Resumo, barato e sempre no pedido, dá o mapa; a ferramenta, sob orçamento, dá o detalhe por seção só quando o planejador precisa. Espelha o par instrução-de-sistema e `inspecionar_analise` que já existe.
- **D7 — Idioma automático com cache de decisão.** Transcrever um trecho em vários idiomas é caro; a decisão é guardada por música para o próximo job não repetir. Com um único modelo instalado, nem o trecho de teste roda.
