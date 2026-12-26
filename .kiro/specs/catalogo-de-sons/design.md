# Design Document

## Overview

Esta feature transforma o Banco de Timbres Híbrido que está no diff não commitado num **Catálogo de Sons** que o planejador LLM consulta, cita no plano e deixa gravado na versão. O que hoje acontece escondido depois do planejamento (dois Apple Loops escolhidos por heurística, instrumentos de sampler resolvidos por palavras-chave, kits de bateria trocados em silêncio) passa a ser decidido pelo modelo, visível nas prévias, verificado pelo lint e reproduzível pela Trava de Sons.

A espinha dorsal é um padrão já comprovado em dois lugares:

- **Mapa curto no contexto, detalhe sob demanda.** O pedido da sessão leva um Resumo do Catálogo de no máximo 1.200 caracteres; o detalhe de cada som vem de uma única ferramenta `buscar_sons` que já devolve esticamento, transposição e compatibilidade por seção. É a engenharia de contexto que a [Anthropic descreve para agentes](https://www.anthropic.com/research/effective-context-engineering-for-ai-agents) e o desenho de ferramenta consolidada, com IDs legíveis e resposta conciso/detalhado, de [Writing effective tools for agents](https://www.anthropic.com/research/writing-tools-for-agents). O conteúdo foi reescrito para cumprir as restrições de licenciamento das fontes.
- **Tabela de atributos compartilhada.** A Sessão de Sons do Job mantém um Retrato do Catálogo imutável durante o job e uma Ficha de Sons por plano, lidos por busca, validação, lint, prévia, verificação, revisão e render. É o papel da Global Attribute Table do [Loop Copilot](https://arxiv.org/abs/2310.12404): um quadro único que mantém a coerência entre as rodadas de edição.

A compatibilidade harmônica por seção segue o **croma sincronizado com a batida e a busca da melhor transposição** do [AutoMashUpper](https://staff.aist.go.jp/m.goto/PAPER/IEEETASLP201412davies.pdf), adaptado ao que o projeto já tem: acordes por compasso na análise e, com a flag, a harmonia de Viterbi.

Decisões-chave:

- **D1 — Explícito no plano, não mais injeção automática.** O motor toca só os loops que `secoes[].loops` cita. A injeção automática dos dois loops sai. O Planejador por Regras passa a citar loops pelo mesmo Ranqueador que o LLM usa, para o caminho sem chave de API não ficar mudo.
- **D2 — Uma flag liga tudo.** `F-SONS-DO-CATALOGO` liga os campos `loops` e `timbres`, a ferramenta `buscar_sons`, o Resumo do Catálogo e o comportamento do motor. Sem a flag, as declarações, os prompts, as instruções e os bits do render ficam idênticos aos de hoje, como já é a regra dos outros campos do formato 2 e da feature da Letra.
- **D3 — ABI 9 redefinida.** O rascunho não commitado tinha ABI 8 (callback de síntese) e ABI 9 com dois `RMLoopExterno` (`loop_ritmico`, `loop_harmonico`). Mantemos a ABI 8 e **substituímos** os dois campos por uma tabela `loops` de N itens com ID, papel, compassos, transposição e ganho. Como nada dessa ABI foi liberado, não há camada de compatibilidade com o rascunho.
- **D4 — Índice persistido e incremental.** Um banco SQLite em `catalogo-de-sons/` guarda os Recursos de Som, a assinatura de cada arquivo e o Perfil Harmônico, relendo só o que mudou. É o mesmo SQLite do RAG local (`BancoVetorialSQLite`), com o mesmo padrão de versão de schema.
- **D5 — Trava de Sons na versão.** Cada versão do plano grava o caminho relativo, o tamanho e o SHA-256 de cada arquivo usado, mais os parâmetros aplicados. O render reproduz o mesmo som; uma troca na biblioteca fica detectável, sem quebrar os projetos antigos.
- **D6 — Enriquecimento, nunca bloqueio (salvo falta de arquivo travado).** Toda falha de fonte, índice, decodificação ou carga de timbre é contida e logada; o job segue. A exceção é um render de versão travada cujo arquivo de loop sumiu: aí o job falha antes do render, para não entregar um som diferente em silêncio.
- **D7 — Licença respeitada.** As fontes são lidas só para leitura. Ao LLM vão só metadados (nome, pacote, categoria, BPM, tom, números), nunca caminho absoluto, áudio ou bytes. A Trava guarda raiz + caminho relativo. Isso cumpre a [licença do conteúdo do Logic Pro](https://support.apple.com/en-lamr/101908), que permite usar os sons nas composições do usuário mas não redistribuí-los isoladamente.

### Verificações feitas para este design

- Diff não commitado lido por inteiro: `remix_motor.h`, `ponte/render.cpp`, `render/renderizador.cpp`, `programacao_render.cpp`, `renderizador_interno.hpp` (ABI 8/9 rascunho), `MotorNativo+Render.swift`, `FerramentasDoMotor.swift`, `AjustesDaQualidade.swift`, `FilaDeJobs.swift`, e `Sources/RemixCore/Timbres/*` (índices, resolvedor, renderizador de sampler, sessão de timbres).
- Biblioteca local real medida: `~/Music/Logic Pro Library.bundle/Apple Loops` com 1.677 arquivos `.caf` (559 MB). Amostra dos chunks confirmou as chaves `category`, `subcategory`, `genre`, `beat count`, `time signature`, `key signature`, `key type`, `descriptors` e `comments`.
- Infra reaproveitada conferida: `BancoVetorialSQLite` (SQLite3 + FTS5 + versão de schema), `CatalogoDeSkills`, `FerramentasV2`/`Locais.swift`, `ServidorMCPLocal`, `Validacao.swift`, `LintMusical.swift`, `Reparos.swift`, `Verificador.swift`, o modelo `Plano`/`Analise` e o orçamento `OrcamentoV2`.

## Architecture

### Onde o código vive

```
Sources/RemixCore/
  Catalogo/                         (novo)
    RecursoDeSom.swift              RecursoDeSom, TipoDeRecurso, PapelDoLoop, FonteDeSons, IDDoRecurso
    FontesDeSons.swift              varredura das 4 fontes (reusa IndiceAppleLoops/IndiceLogicPro/BancoLivre)
    IndiceDoCatalogo.swift          SQLite: recursos, assinaturas, perfis; incremental e transacional
    CatalogoDeSons.swift            monta o Retrato; forma IDs; assinatura
    PerfilHarmonico.swift           croma por compasso, compatibilidade por seção, Krumhansl, transposição
    RanqueadorDeSons.swift          filtro + pontuação + ordenação determinística
    ResumoDoCatalogo.swift          mapa curto para o pedido (<= 1.200)
  Timbres/                          (já existe, estendido)
    SessaoDeSonsDoJob.swift         (renomeia/substitui SessaoDeTimbresDoJob) retrato + trava + loops + sampler
    RenderizadorSamplerOffline.swift (ajustado: carrega por ID do Recurso, calibração)
  Qualidade/Ferramentas/
    SonsDoCatalogo.swift            (novo) buscar_sons + Ficha de Sons em FerramentasV2
  Qualidade/Lint/LintMusical.swift  (estendido) regras L-LOOP-*
  Planejamento/Validacao.swift      (estendido) loops/timbres
  Planejamento/Regras.swift         (estendido) cita loops pelo Ranqueador
  Qualidade/Verificador/Reparos.swift (estendido) V-CHOQUE tira loop
  Models/Plano.swift                (estendido) secoes[].loops, timbres
  Models/Projeto.swift              (estendido) TravaDeSons na VersaoDoPlano e no RenderDoProjeto
  Recursos/Skills/camadas-e-loops/  (novo) skill + exemplos

Sources/RemixMotor/
  include/remix_motor.h             ABI 9: RMLoopDoCatalogo[], num_loops (substitui loop_ritmico/harmonico)
  ponte/render.cpp                  lê a tabela loops; valida; passa ao renderizador
  render/renderizador.*             EntradaDoRender.loops; coloca por seção/papel; HPF; fade
  render/flags/sons_do_catalogo.*   (novo) registro da flag e validação de loops/timbres

Sources/RemixStudio/
  Views/Ajustes/Timbres.swift       fontes com toggle, pastas do usuário, reindexar
  Views/Diagnostico/DiagnosticoView.swift  lista de sons por seção a partir da trava
```

### Modelo de execução

```mermaid
flowchart TD
  A[App abre] --> B[Indexador atualiza o Índice em 2º plano]
  C[Job com F-SONS-DO-CATALOGO] --> D{Índice existe?}
  D -- não --> E[Indexa as fontes ligadas, com progresso]
  D -- sim --> F
  E --> F[Sessão de Sons carrega o Retrato imutável + assinatura]
  F --> G[Planejamento v2]
  subgraph Sessão
    G -->|Resumo no pedido| H[LLM]
    H -->|buscar_sons| I[Ranqueador sobre o Retrato]
    I --> H
    H -->|registrar_plano| J[Validador + Lint + Ficha de Sons]
    J --> H
    H -->|previa_secoes / verificar_plano| K[Motor + loops + sampler]
  end
  G --> L[Melhor plano]
  L --> M[Render final: Sessão resolve loops/timbres, monta tabela ABI 9]
  M --> N[Grava Versão + Trava de Sons; grava render + Trava efetiva]
```

Reaproveita a `SessaoAgenticaV2` sem mudança de laço: a novidade entra por `FerramentasV2` (uma ferramenta a mais), pelo `ContextoDaSessaoV2` (ganha o Retrato) e pela `SessaoDeSonsDoJob` (o que hoje é `SessaoDeTimbresDoJob`).

## Components and Interfaces

### Componente 1: Recurso de Som e ID (`Catalogo/RecursoDeSom.swift`)

```swift
public enum TipoDeRecurso: String, Sendable, Codable { case loop, inst, gm, kit }
public enum PapelDoLoop: String, Sendable, Codable, CaseIterable {
    case percussao, bateria, baixo, harmonico, textura
}
public enum FonteDeSons: String, Sendable, Codable, CaseIterable {
    case appleLoops, logic, bancoLivre, pastaDoUsuario
}

public struct RecursoDeSom: Sendable, Equatable, Codable {
    public let id: String                  // <tipo>:<fonte>/<caminho>
    public let tipo: TipoDeRecurso
    public let fonte: FonteDeSons
    public let raiz: URL                    // raiz da fonte (não vai ao LLM)
    public let caminhoRelativo: String
    public let nome: String
    public let pacote: String               // pasta imediata ("Cory Wong", "GM macOS")
    public let categoria, subcategoria, genero: String
    public let descritores: [String]
    public let beatCount: Int
    public let compassos: Int               // 1,2,4,8
    public let bpmOriginal: Double?
    public let tonica: Int?                 // 0..11
    public let modo: Modo?
    public let papelPadrao: PapelDoLoop?    // nil para inst/gm/kit
    public let papeisPermitidos: [PapelDoLoop]
    // sampler (inst/gm) e kit
    public let program, bankMSB, bankLSB: Int?
    public let slotsDeBateria: [String: String]?  // "kick":"caminho.wav" (kit)
    public let ganhoCalibracaoDB: Float
}
```

- `FormadorDeID.id(tipo:fonte:caminhoRelativo:colisoes:)` é uma **função pura** (Property 1). Normaliza o caminho (minúsculas, `folding` sem acento, troca o que não for `[a-z0-9-/]` por `-`, colapsa `-` repetidos, tira extensão), prefixa `tipo:fonte/`, e aplica o teto de 96 (corta e acrescenta `-<6 hex do SHA-256 do caminho completo>`). O prefixo da fonte do usuário é `usuario-<slug do nome>-<4 hex do caminho da pasta>`.
- A dedup por prioridade (1.7) acontece no Catálogo, não no formador.

### Componente 2: Fontes de Sons (`Catalogo/FontesDeSons.swift`)

Reaproveita os varredores que o diff já tem e acrescenta a pasta do usuário:

- `IndiceAppleLoops.lerMetadadosCAF` já lê o chunk `uuid` do Apple Loop (categoria, subcategoria, gênero, tempos, fórmula, tônica, modo). Estende para ler também `descriptors` (lista separada por vírgula).
- `IndiceLogicPro` já acha `.exs` e kits. `BancoLivre` já mapeia programas GM e kits `.wav`.
- Novo `PastaDoUsuario`: varre `.wav/.aif/.aiff/.caf` com subpastas; usa o parser de Apple Loop quando o cabeçalho tem o chunk; senão lê BPM/tom do nome (4.4, 4.5) e, por fim, infere o BPM pela duração (4.6, 4.7).
- `AtribuidorDePapel.papel(categoria:subcategoria:descritores:)` é pura: devolve `(padrao, permitidos)`. Invariante: o padrão está sempre nos permitidos (Property 4).

Cada fonte devolve `[RecursoDeSomBruto]` (sem perfil harmônico), que o Indexador grava.

### Componente 3: Índice do Catálogo (`Catalogo/IndiceDoCatalogo.swift`)

SQLite espelhando `BancoVetorialSQLite`:

```sql
CREATE TABLE meta (chave TEXT PRIMARY KEY, valor TEXT);          -- versao_formato, versao_perfil
CREATE TABLE arquivos (caminho TEXT PRIMARY KEY, fonte TEXT, tamanho INTEGER, mtime REAL,
                       id_recurso TEXT, recurso_json TEXT);       -- 1 linha por arquivo
CREATE TABLE perfis (chave_arquivo TEXT PRIMARY KEY, versao INTEGER, croma BLOB);
```

- `atualizar(fontes:cancelamento:) -> ResumoDaIndexacao` relê só arquivos novos ou com `tamanho`/`mtime` diferente (3.3); remove os sumidos (3.4); pula ilegíveis contando-os (3.5); confirma numa transação (3.6); cancela sem confirmar (3.10). Versão de formato diferente apaga e refaz (3.2).
- A equivalência incremental (Property 2) vale contra um modelo de referência: indexar incrementalmente após um conjunto de mudanças dá o mesmo conjunto de recursos que indexar do zero.

### Componente 4: Catálogo de Sons e Retrato (`Catalogo/CatalogoDeSons.swift`)

```swift
public struct RetratoDoCatalogo: Sendable {
    public let recursos: [RecursoDeSom]          // só fontes/modo ligados, dedup aplicado
    public let porID: [String: RecursoDeSom]
    public let assinatura: String                // SHA-256 de id|tamanho|mtime ordenado por id
}
public struct CatalogoDeSons: Sendable {
    public func retrato(modo: ModoDeTimbres, fontesLigadas: Set<FonteDeSons>) throws -> RetratoDoCatalogo
}
```

A assinatura (Property 6) muda se qualquer arquivo entra, sai ou muda, e fica estável se nada muda. As exclusões do retrato (Vocals, fora de 4/4, sem BPM, tempos inválidos) são invariantes do Retrato (Property 5).

### Componente 5: Perfil Harmônico (`Catalogo/PerfilHarmonico.swift`)

- `cromaPorCompasso(_ audio:compassos:) -> [[Double]]`: croma de 12 classes por compasso via DFT/CQT simples sobre o áudio decodificado, cada vetor normalizado para somar 1. Guardado no índice por assinatura + versão do algoritmo (Property 7, round trip do BLOB).
- `compatibilidade(perfil:acordesPorCompasso:) -> Double`: para cada compasso da seção, alinha ao compasso `k mod nLoop` (Property 9), soma a fração do croma nas notas do acorde, subtrai a fração meio tom acima de uma nota do acorde fora do acorde, limita a `[0,1]`; a seção é a média dos compassos com acorde. Invariante: um croma concentrado só nas notas do acorde dá 1; o resultado fica em `[0,1]` (Property 8).
- `melhorTransposicao(perfil:acordes:) -> (shift: Int, compat: Double)`: argmax de `shift ∈ [-4,4]` com desempate pelo menor `|shift|` e depois o negativo (Property 10).
- Sem acorde na seção: correlação de Pearson do croma médio com o perfil de Krumhansl do Tom Efetivo, levada a `(r+1)/2 ∈ [0,1]` (Property 11). A estimativa de tom (6.10) usa o Krumhansl de maior correlação.

### Componente 6: Ranqueador de Sons (`Catalogo/RanqueadorDeSons.swift`)

```swift
public struct ConsultaDeSons: Sendable {
    var tipo: TipoDeRecurso; var papel: PapelDoLoop?; var instrumento: String?
    var termos: [String]; var secoes: [Secao]; var bpmAlvo: Double
    var acordesPorSecao: [[Acorde]]; var kit: Kit; var transpor: Int; var limite: Int
}
public enum RanqueadorDeSons {
    public static func buscar(_ c: ConsultaDeSons, no retrato: RetratoDoCatalogo) -> [ResultadoDeSom]
    public static func candidatosDeTimbre(instrumento:no:) -> [RecursoDeSom]
}
```

Função pura e determinística (Property 15). Filtra só por tipo, papel, instrumento e esticamento em `[0.8,1.25]` (`candidatos(_:no:)`, Property 12), pontua por compatibilidade média + proximidade de esticamento a 1 + tags pedidas (`TagsDeSom`: 20 exata, 14 por palavra) + termos (10 no nome, 5 nas outras tags) + gênero×kit (só sem tags pedidas), e ordena por pontuação decrescente, ID crescente no empate, com compatibilidade indisponível por último (Property 13). Tags e termos nunca filtram (Requisito 21, Property 24); cada resultado diz em `casou` o que casou com ele. Candidatos de timbre vêm com a Fonte Instrumentos do Logic antes da Fonte Banco Livre (Property 14). O Ranqueador é o ponto único que o LLM, o Resumo, o Planejador por Regras e a resolução automática chamam.

### Componente 7: `buscar_sons` e Ficha de Sons (`Qualidade/Ferramentas/SonsDoCatalogo.swift`)

Estende `FerramentasV2`:

- `ContextoDaSessaoV2` ganha `retrato: RetratoDoCatalogo?` e `acordesTranspostos`.
- `declaracoesLocais` acrescenta `buscar_sons` só quando `retrato != nil && !retrato.recursos.isEmpty` (Property 16). Sem isso, as declarações saem byte a byte como hoje (Property 17 cobre o golden junto dos prompts).
- `executar` despacha `buscar_sons` com validação de argumentos pelo mesmo `Argumentos.ler` dos outros (Property 18) e conta no novo campo de orçamento `buscasDeSons` (8.12, 8.13).
- A resposta nunca traz caminho, áudio ou bytes (Property 19, privacidade).
- `registrar_plano` numa sessão com retrato devolve a Ficha de Sons (determinística, Property 20), e a revisão recebe a ficha no pedido.

Orçamento: `OrcamentoV2.buscasDeSons = 12` (novo campo com decode tolerante, padrão 12 desde o Requisito 21, como os outros), com stepper em Ajustes ▸ Qualidade.

### Componente 8: Resumo e instruções (`Catalogo/ResumoDoCatalogo.swift`, `ConstrutorDeInstrucoes`, `Prompts`)

- `ResumoDoCatalogo.texto(retrato:analise:) -> String`: contagens por papel (loops com esticamento 0,8–1,25 para o BPM da original), timbre automático por instrumento/baixo/bateria, contagem por fonte. Cortado em 1.200 com marca (Property 21).
- `Prompts.planejarV2`/`revisarV2` inserem o resumo só com flag + retrato cheio; o `ConstrutorDeInstrucoes` descreve `buscar_sons`, o orçamento e os campos. Sem a flag, os bytes são idênticos (Property 22, golden que cobre 8.2, 9.5, 9.6).

### Componente 9: Plano, validação, lint, regras, reparo

- `Plano`: `SecaoDoPlano.loops: [LoopDoPlano]` (`id`, `volume`, `papel?`) e `Plano.timbres: TimbresDoPlano?` (`sintes`, `baixo`, `bateria`). Entram como campos do formato 2 (`CampoDoFormato2`: `loops` nível seção, `timbres` nível raiz), ligados à flag `F-SONS-DO-CATALOGO`.
- `Validacao`: com a flag, confere ID existe no retrato (ou na trava), tipo e papel aceitos, esticamento na faixa, sem repetição (10.4–10.8). Sem a flag, só o formato (10.9), como os outros campos.
- `LintMusical`: regras `L-LOOP-CHOQUE` (forte), `L-LOOP-ESTICAMENTO` (aviso), `L-LOOP-HARMONIA-DUPLA` (aviso), `L-LOOP-BATERIA-DUPLA` (aviso), `L-LOOP-REPETIDO` (sugestão), `L-LOOP-CAMADAS` (aviso, mais de 3 loops no mesmo compasso), `L-TIMBRE-INCOERENTE` (sugestão), todas na skill `camadas-e-loops`.
- `Regras`: com a flag, cita o primeiro loop `percussao` nas seções com `kick` e o primeiro `harmonico` só onde a compatibilidade ≥ 0,7. Sem a flag, planos idênticos.
- `Reparos`: `V-CHOQUE` numa seção com loop tonal tira o de menor compatibilidade antes do reparo antigo.

### Componente 10: Sessão de Sons do Job (`Timbres/SessaoDeSonsDoJob.swift`)

Substitui `SessaoDeTimbresDoJob`. Guarda o Retrato, resolve o plano em loops decodificados + mapa de timbres + Trava, e entrega ao `StemsDoRender`:

```swift
public final class SessaoDeSonsDoJob: @unchecked Sendable {
    public init(retrato: RetratoDoCatalogo, trava: TravaDeSons?, preferencia: PreferenciaDeTimbres, projetoSamples: [AudioNativo?])
    public func aplicar(em base: StemsDoRender, plano: Plano, analise: Analise) throws -> (StemsDoRender, TravaDeSons)
}
```

`aplicar` resolve cada `loops[]` por seção (via Trava, senão Retrato), decodifica e sela o áudio a 44.100 Hz estéreo, calcula a transposição, monta a tabela de loops do motor com o papel; monta o mapa de timbres (plano ou primeiro candidato) para o callback de sampler; mescla os kits com os samples do projeto por slot. A mesma sessão serve prévia, verificação, revisão e render (13.3). O render de versão travada resolve pela Trava (13.4) e falha antes do render se um loop sumiu (13.6).

### Componente 11: Motor (ABI 9)

Em `remix_motor.h`, troca `loop_ritmico`/`loop_harmonico` por:

```c
typedef struct RMLoopDoCatalogo {
    const char *id_utf8;
    const RMAudio *audio;   // selado, estéreo, 44100 Hz
    int32_t compassos;      // 1,2,4,8
    double semitons;        // -12..12
    double ganho;           // > 0
    const char *papel_utf8; // percussao|bateria|baixo|harmonico|textura
} RMLoopDoCatalogo;
// em RMStemsDoRender:
const RMLoopDoCatalogo *loops; int32_t num_loops;
```

`rm_versao_abi()` → 9. Nova flag `F-SONS-DO-CATALOGO` (`render/flags/sons_do_catalogo.cpp`) com campo de seção `loops` e campo da raiz `timbres`; valida `secoes[].loops[].id` contra a tabela. O renderizador coloca cada loop só na seção que o cita, repetido a cada `compassos` a partir do início da seção e cortado no fim, esticado à grade, transposto, somado ao bus do papel com o HPF do papel, multiplicado por ganho×volume, com fade de 5 ms só no início e no corte (14.4–14.8). Sem a flag, `num_loops==0` e `sintetizar_nota==nil` dão os mesmos bits de hoje (Property 23); o motor é determinístico (Property 24).

### Componente 12: Renderizador de Sampler

`RenderizadorSamplerOffline` passa a carregar por `RecursoDeSom` (ID), com cache por job, sonda de sanidade e fallback para o próximo candidato (15.3, 15.5). Cada nota sai com a duração pedida, finita e calibrada (Property 25). `"sintese"` devolve falso ao motor (15.4).

### Componente 13: Persistência da Trava

`VersaoDoPlano.trava: TravaDeSons?` e `RenderDoProjeto.trava: TravaDeSons?`, ambos opcionais e ausentes do JSON quando nulos — versões antigas abrem iguais (Property 27). A Trava guarda só raiz + caminho relativo, nunca caminho absoluto nem áudio (Property 26). Round trip da Trava preservado (Property 28). Sessão A/B recusa trava inconsistente (13.10).

### Componente 14: UI

Ajustes ▸ Timbres: cada fonte com toggle, contagem e data; adicionar/remover pastas do usuário; botão Reindexar com progresso e total de ignorados; aviso de que o catálogo só vale com a flag. Diagnóstico: lista por seção (loop, papel, esticamento) e por instrumento (timbre, fonte), a partir da Trava.

## Data Models

### Modelo 1: `secoes[].loops` e `timbres` no plano

```json
{
  "secoes": [{ "nome": "Drop", "compassos": 16,
    "loops": [{ "id": "loop:apple/cory-wong/bounty-hunter-verse-drums", "volume": 0.9, "papel": "percussao" }] }],
  "timbres": { "sintes": { "piano": "inst:logic/piano/steinway-grand-piano" },
               "baixo": "gm:livre/gm-finger-bass", "bateria": "sintese" }
}
```

### Modelo 2: resposta de `buscar_sons` (conciso)

```json
{ "bpm_alvo": 124.0, "bpm_alvo_de": "plano", "candidatos": 163, "total": 2, "resultados": [
  { "id": "loop:apple/...", "nome": "Bounty Hunter Verse Drums", "papel": "percussao",
    "bpm_original": 112.0, "esticamento": 1.11, "compassos": 2, "transposicao": 0,
    "compatibilidade": { "S2": 0.0 },
    "tags": ["Hip Hop", "Drums", "Electronic Beats", "Dark", "Grooving", "Step Sequencer"], "casou": ["dark"] } ],
  "nao_encontradas": ["tamborzao"],
  "tags_disponiveis": { "genero": { "Electronic/Dance": 60, "House": 31 }, "descritores": { "Grooving": 90, "Dark": 12 } } }
```

`casou` só vem quando a busca pede `tags` ou `consulta`; `nao_encontradas` só quando alguma pedida não casa com nenhum candidato (Requisito 21.6).

### Modelo 3: Trava de Sons

```json
{ "assinatura_catalogo": "ab12…", "itens": [
  { "id": "loop:apple/...", "fonte": "appleLoops", "raiz_id": "apple",
    "caminho_relativo": "Cory Wong/Bounty Hunter Verse Drums.caf",
    "tamanho": 1234567, "sha256": "…", "bpm_original": 112.0,
    "esticamento": 1.11, "transposicao": 0, "ganho": 0.9, "papel": "percussao" } ] }
```

## Error Handling

- Índice ilegível → retrato vazio + log (5.5); arquivo ilegível → pulado e contado (3.5); loop sem decodificar → compatibilidade indisponível (6.11).
- ID inválido no plano → erro de validação com parecidos (10.4); no motor → `RM_ERRO_ENTRADA` com o campo e o ID (14.9).
- Arquivo de loop travado ausente → job falha antes do render (13.6); SHA-256 diferente → segue com log no job e no render (13.7); timbre ausente → próximo candidato + log (13.8).
- Cancelamento durante indexação → transação não confirmada (3.10); durante o job → propaga como `CancellationError`.
- Orçamento de buscas esgotado → recusa com motivo, contando como execução (8.13), como as outras ferramentas.

## Testing Strategy

Swift Testing + `swift-property-based` (já no `Package.swift`), como o `RemixCoreTests`. As fontes reais (Logic/Apple Loops) e a Suíte de Avaliação dos Sons ficam atrás de variáveis de ambiente; o resto usa fontes de diretório temporário e CAF sintético, como `AppleLoopsTests` já faz. Os testes de fidelidade do `RemixMotorTests` rodam com `num_loops==0` e devem continuar bit-a-bit idênticos.

- **Exemplos e integração:** varredura das 4 fontes; prefixo por fonte (1.3); dedup por prioridade (1.7); BPM/tom pelo nome (4.4, 4.5); acordes transpostos e Viterbi (6.5, 6.6); estimativa de tom (6.10); argumentos, formatos, `ids`, sugestões e diagnóstico de filtro de `buscar_sons` (8.3–8.11); schema com candidatos (10.3); erros de validação (10.4, 10.5, 10.8); ficha e revisão (11.1–11.4); regras do lint (12.1–12.8); motor por seção/papel/HPF/fade (14.1–14.8, 14.11); sampler por ID, uma carga por job, síntese e bateria por slot (15.1–15.6); regras citam loops (16.4–16.6); reparo de choque (17.1–17.3); MCP paridade (8.15); pipeline ponta a ponta com e sem flag (5.1, 13.3, 16.1, 16.2).
- **Casos de borda:** colisão de ID (1.5); sem BPM (4.7); índice/arquivo corrompido (3.5, 5.5); cancelamento (3.10); orçamento esgotado (8.13); ID repetido (10.7); arquivo/sha/timbre da trava (13.6–13.8, 13.10); ID fora da tabela e tabela inválida no motor (14.9, 14.10); `.exs` quebrado (15.5).
- **Smoke:** as telas de Ajustes e Diagnóstico (18.1, 18.3–18.6), o gate e a saída da Suíte de Avaliação (20.1, 20.3).
- **Suíte de Avaliação dos Sons** (`REMIX_AVALIACAO_SONS`): ≥ 8 tarefas de pedido com critério verificável no plano final e métricas por tarefa (20.2), no espírito da avaliação por tarefas realistas da Anthropic.

## Correctness Properties

Cada propriedade vira um teste de propriedade (`swift-property-based`), salvo as de paridade de bytes/bits (Properties 17, 22, 23), que são goldens.

### Property 1: ID bem-formado e com teto
Para qualquer tipo, fonte e caminho, o ID do Recurso começa com `<tipo>:<fonte>/`, só tem `[a-z0-9:/-]`, não tem `--` nem `/` no fim, e tem no máximo 96 caracteres; quando o caminho normalizado estouraria 96, o ID termina em `-<6 hex>`.
**Validates: Requirements 1.2, 1.6**

### Property 2: ID estável e índice incremental equivalente
Indexar duas vezes a mesma árvore de fontes dá os mesmos IDs; indexar incrementalmente após um conjunto de criações, alterações e remoções dá o mesmo conjunto de Recursos de Som que indexar do zero.
**Validates: Requirements 1.4, 3.3**

### Property 3: BPM pelos tempos
Para qualquer número de tempos em {4,8,16,32} e qualquer duração de quadros válidos positiva, o BPM calculado é finito, positivo e igual a tempos×60÷duração em segundos.
**Validates: Requirements 4.2**

### Property 4: BPM inferido é o mais próximo de 120
Para qualquer duração, quando alguma contagem de {4,8,16,32} dá BPM em [70,180], o BPM inferido é o da contagem cujo BPM é o mais próximo de 120, com empate pela menor contagem; quando nenhuma dá, o loop fica sem BPM.
**Validates: Requirements 4.6, 4.7**

### Property 5: Papel padrão nos permitidos e exclusões do retrato
Para qualquer categoria, subcategoria e descritores, o papel padrão de um loop está na lista de papéis permitidos; e nenhum loop do Retrato é da categoria Vocals, está fora de 4/4, está sem BPM ou tem número de tempos fora de {4,8,16,32}.
**Validates: Requirements 4.8, 4.9**

### Property 6: Assinatura do Retrato sensível
Para qualquer Retrato, mudar o tamanho ou a data de um arquivo, acrescentar ou remover um Recurso muda a assinatura; manter todos iguais mantém a assinatura.
**Validates: Requirements 5.3**

### Property 7: Perfil Harmônico ida e volta
Para qualquer Perfil Harmônico gerado, gravar e ler de volta do Índice do Catálogo dá um perfil igual, e a chave muda quando a assinatura do arquivo ou a versão do algoritmo muda.
**Validates: Requirements 6.2**

### Property 8: Compatibilidade em faixa e alinhada
Para qualquer Perfil Harmônico e quaisquer acordes por compasso, a Compatibilidade Harmônica fica em [0,1]; um croma concentrado só nas notas do acorde de cada compasso dá 1; e o compasso k da seção é comparado ao compasso k módulo o número de compassos do loop.
**Validates: Requirements 6.3, 6.4**

### Property 9: Transposição é o argmax
Para qualquer loop tonal e quaisquer acordes, a transposição escolhida em [-4,4] maximiza a Compatibilidade Harmônica média, com empate pelo menor valor absoluto e depois pelo negativo.
**Validates: Requirements 6.7**

### Property 10: Compatibilidade sem acorde em faixa
Para qualquer croma médio e qualquer Tom Efetivo, a Compatibilidade Harmônica de uma seção sem acorde é (r+1)/2 da correlação de Pearson com o perfil de Krumhansl e fica em [0,1].
**Validates: Requirements 6.9**

### Property 11: Ranqueador filtra e limita o esticamento
Para qualquer Retrato e qualquer consulta, todo resultado satisfaz os filtros pedidos de tipo, papel e instrumento e, sendo loop, tem Esticamento em [0,8;1,25] para o BPM alvo.
**Validates: Requirements 7.1, 7.2**

### Property 12: Ranqueador ordena de forma estável
Para qualquer Retrato e consulta, a saída está ordenada por pontuação não crescente e, no empate, por ID crescente; com seções pedidas, os de Compatibilidade Harmônica indisponível vêm depois dos que a têm; e os candidatos de timbre trazem a Fonte Instrumentos do Logic antes da Fonte Banco Livre.
**Validates: Requirements 7.4, 7.5, 7.7**

### Property 13: Ranqueador determinístico
Para o mesmo Retrato, a mesma análise e os mesmos argumentos, duas chamadas do Ranqueador de Sons dão a mesma lista, na mesma ordem.
**Validates: Requirements 7.6**

### Property 14: `buscar_sons` só com flag e retrato cheio
As declarações das Ferramentas do v2 incluem `buscar_sons` se e somente se a Flag dos Sons está ligada e o Retrato do Catálogo tem pelo menos um Recurso de Som.
**Validates: Requirements 8.1**

### Property 15: Argumentos de `buscar_sons`
Para qualquer argumento, uma chave desconhecida, um enum inválido ou um tipo errado são recusados com a mensagem do formato, sem executar a busca; argumentos válidos são aceitos.
**Validates: Requirements 8.4**

### Property 16: `buscar_sons` sem caminho, áudio ou bytes
Para qualquer busca, a resposta de `buscar_sons` não contém caminho de arquivo, dados de áudio nem bytes de arquivo de som.
**Validates: Requirements 8.14, 19.1**

### Property 17: Ficha de Sons determinística
Para o mesmo plano, a mesma análise e o mesmo Retrato do Catálogo, duas montagens da Ficha de Sons dão a mesma ficha.
**Validates: Requirements 11.5**

### Property 18: Resumo do Catálogo limitado
Para qualquer Retrato, o Resumo do Catálogo tem no máximo 1.200 caracteres e, quando cortado, termina na marca de corte.
**Validates: Requirements 9.3**

### Property 19: Paridade de bytes sem a flag
Sem a Flag dos Sons (ou com Retrato vazio), as declarações das Ferramentas do v2, `Prompts.planejarV2`, `Prompts.revisarV2`, `Prompts.sistemaV2` e `ConstrutorDeInstrucoes.planejar` produzem, para as mesmas entradas, os mesmos bytes de antes desta feature.
**Validates: Requirements 8.2, 9.5, 9.6**

### Property 20: Trava de Sons ida e volta e sem caminho absoluto
Para qualquer Trava de Sons gerada, gravar e ler de volta dá uma Trava igual; e toda Trava gravada traz só o identificador da raiz e o caminho relativo, nunca caminho absoluto nem áudio.
**Validates: Requirements 13.1, 19.2**

### Property 21: Versões sem Trava abrem como antes
Para qualquer Versão do Plano e qualquer registro de render sem Trava de Sons, decodificar e reescrever o JSON dá os mesmos bytes de antes desta feature, sem a chave da Trava.
**Validates: Requirements 13.11**

### Property 22: Nota do sampler com duração, finita e calibrada
Para qualquer pedido de nota, o áudio devolvido pelo Renderizador de Sampler tem exatamente a duração pedida, não tem NaN nem infinito e tem pico menor ou igual ao teto de calibração.
**Validates: Requirements 15.7**

### Property 23: Bits idênticos sem a flag
Para qualquer plano e stems, com a Flag dos Sons desligada, `num_loops==0` e `sintetizar_nota` nulo, o render do Motor é bit-a-bit igual ao de antes desta feature, e duas renderizações das mesmas entradas dão os mesmos bits.
**Validates: Requirements 14.12, 14.13**

### Property 24: Tags e consulta nunca tiram resultado
Para qualquer Retrato e qualquer combinação de tags e termos pedidos, o Ranqueador de Sons devolve o mesmo conjunto de Recursos de Som que devolve sem eles, e esse conjunto é o de `candidatos(_:no:)`.
**Validates: Requirements 7.1, 21.2**

### Property 25: Casar uma tag pedida nunca piora a posição
Para dois Recursos de Som iguais, menos uma tag que só um deles tem, uma busca que pede essa tag põe na frente o que a tem, com a diferença de pontos de uma tag exata, e diz em `casou` que ela casou.
**Validates: Requirements 21.4, 21.6**

### Property 26: Tags disponíveis contam os candidatos
Para qualquer lista de recursos, cada faceta de `tags_disponiveis` conta quantos recursos têm cada tag, em ordem de contagem decrescente e de nome, até o teto da faceta.
**Validates: Requirements 21.6**

## Design Decisions

- **D8 — Croma leve, não CQT pesada.** O Perfil Harmônico usa um croma por compasso simples e barato, calculado uma vez e guardado. É suficiente para ordenar loops e pegar choque; não é transcrição.
- **D9 — Compatibilidade mede choque, como o verificador.** A fórmula premia o croma nas notas do acorde e pune o meio tom acima de uma nota do acorde, o mesmo que o portão `V-CHOQUE` já persegue. Assim o lint, o ranqueador e o verificador falam a mesma língua.
- **D10 — `timbres` na raiz, `loops` na seção.** O timbre de um instrumento vale para a música inteira (como o kit); o loop é escolhido por seção. Isso casa com a estrutura do plano e com `obter_schema_plano`.
- **D11 — Fallback de timbre determinístico.** Uma carga que falha cai sempre para o próximo candidato do Ranqueador, que é determinístico, então a procedência e a Trava efetiva do render continuam reproduzíveis.
- **D12 — A injeção automática sai de vez.** Com a flag, só o plano manda; o Planejador por Regras cobre o caminho sem chave. Sem a flag, o motor volta ao comportamento de síntese pura. Não há meio-termo de injeção escondida, para o que se ouve ser sempre o que está no plano.
