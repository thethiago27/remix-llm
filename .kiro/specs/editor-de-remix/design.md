# Design Document: editor de remix (nível A)

## Overview

O editor troca o projeto aberto de duas colunas (`ProjetoView`) por uma área de trabalho no estilo da Adobe e acrescenta quatro coisas: a timeline do arranjo, a grade de bateria, o inspector dos campos do plano e o mixer de escuta. O usuário clica, ouve a seção num preview e desfaz com ⌘Z.

O que não muda:

- O motor C++ (`Sources/RemixMotor/`), a ABI e o formato do plano (`schema_plano.json`).
- O `Pipeline`, a `FilaDeJobs`, os padrões de `OpcoesDoJob`, o `Plano`, a validação, o player do estúdio e o diagnóstico.
- Os painéis de hoje, que entram no layout novo sem edição.

O que é novo:

- Views em `Sources/RemixStudio/Editor/` (sem testes de unidade, conferidas à mão).
- Tipos puros em `Sources/RemixCore/Editor/`, com testes em `Tests/RemixCoreTests/Editor*Tests.swift`.
- Uma ponte pequena, `Sources/RemixStudio/State/EstudioStore+Editor.swift`, e diffs pequenos em `JanelaPrincipalView.swift`, `RemixStudioApp.swift` e `Tema.swift`.

A maquete (`maquete.html`, nesta pasta) mostra a janela inteira com os dados de `exemplos/plano_funk.json`.

Caminhos que começam por `Sources/`, `Tests/` ou `Package.swift` são relativos a `macos/RemixStudio/`. A base é o `main` em `cbe2edf`.

## Base conferida no código

Cada linha abaixo foi conferida no worktree `ui/editor-nivel-a` em 2026-12-01. O design depende delas.

| # | Fato | Prova |
|---|---|---|
| F1 | O projeto aberto é o `ProjetoView`, duas colunas de `Cartao` num `HSplitView`, com o arrastar da música | `Views/Shell/JanelaPrincipalView.swift:103-138`; `Theme/Tema.swift:17-29` |
| F2 | O texto do plano é `textoDoPlano`; `secoesDoPlano` lê o JSON inteiro a cada acesso | `State/EstudioStore.swift:35, 406-409` |
| F3 | `ObjetoJSON` guarda a ordem das chaves; atribuir a chave existente mantém a posição; chave nova vai para o fim | `Sources/RemixCore/Models/JSONValor.swift:1-35` |
| F4 | `JSONValor` distingue `.inteiro` de `.real`; `atualizando` só anda por chaves de objeto, não por índice de lista | `JSONValor.swift:53-62, 82-87` |
| F5 | `EscritorJSON.escrever(_, indentacao: 2)` é o `json.dumps(indent=2)` do Python, com o `repr` de float (`1.0`) | `Sources/RemixCore/Utils/EscritorJSON.swift:1-6` |
| F6 | `LeitorJSON.ler` falha com linha e coluna; o editor de hoje já mostra isso | `Sources/RemixCore/Utils/LeitorJSON.swift:14`; `Sources/RemixCore/State/Estudio.swift:50-58` |
| F7 | `Plano(json:)` ignora chaves desconhecidas; `paraDict()` grava todos os campos com os padrões, na ordem do dataclass | `Sources/RemixCore/Models/Plano.swift:88, 232-261` |
| F8 | Os limites estão em `LimitesDoPlano`; o padrão é 16 ou 32 de `x`, `o`, `.`, ou `""`; uma linha só de `.` conta como base | `Sources/RemixCore/Planejamento/Validacao.swift:18-33, 233, 307-314` |
| F9 | `x` vale ganho 1,0 e `o` vale 0,45; o padrão de 32 alterna os compassos A e B | `Sources/RemixMotor/render/renderizador.cpp:221`; `Sources/RemixMotor/render/grade.cpp:19-25` |
| F10 | kick, clap, hat e perc tocam no bus `bateria`; `virada` troca o clap do último compasso por um rufo | `Sources/RemixMotor/render/programacao_render.cpp:55-66` |
| F11 | Só entram os buses que soam: os instrumentais com `temSom`, depois `vocal` e `fx` | `renderizador.cpp:520-542, 574-575` |
| F12 | `lufs_por_bus` vem por seção, com `null` para silêncio ou trecho menor que 0,5 s | `Sources/RemixMotor/metricas/v2/render.cpp:634-638` |
| F13 | O bus `fx` recebe `impacto`, `sirene` e `riser`; os filtros varrem só a soma `musica`; a pausa silencia tudo | `Sources/RemixMotor/render/mix.cpp:236-275` |
| F14 | Os stems só saem com `exportarStems`, em 24 bits, em `renders/<job>/stems/<bus>.wav`; o padrão é desligado e há testes que fixam isso | `Sources/RemixCore/State/Pipeline.swift:234, 283-288`; `Sources/RemixCore/State/FilaDeJobs.swift:40-41`; `Tests/RemixCoreTests/FilaDeJobsTests.swift:135`; `Tests/RemixCoreTests/PersistenciaTests.swift:155` |
| F15 | O master acrescenta passa-alta de 28 Hz, compressor, ganho para o alvo, limiter, compensação de até 4 dB e corte em 0,99; o alvo é -8 LUFS no funk e -10 nos outros | `Sources/RemixMotor/render/master.cpp:35, 43-44, 62-77`; `renderizador.cpp:567` |
| F16 | `renderizar` com `planoManual` valida, grava uma versão `edicao` e ela vira a atual | `Pipeline.swift:168-171, 194-205`; `Sources/RemixCore/Persistencia/RepositorioDeProjetos.swift:198-231` |
| F17 | Cada render cria `renders/<job>/` e entra em `projeto.renders` com `secoes` igual ao filtro | `Pipeline.swift:272-301` |
| F18 | O preview parcial aceita índice a partir de 1 ou nome e conserva bpm, kit, tom e swing | `Sources/RemixCore/Models/Plano+Filtro.swift:9-27`; `Pipeline.swift:216-224` |
| F19 | "Render completo" é `secoes` vazio com `remix.wav`, a regra do preparo do A/B | `Pipeline.swift:357` |
| F20 | A fila roda um job por vez, na ordem; cancelar um job na fila o marca cancelado; o que roda tem a `Task` cancelada; `atual` é público | `FilaDeJobs.swift:151-192` |
| F21 | No `EstudioStore`, `enfileirar`, `concluir`, `carregarRender` e `pastaDoRender` são `private`; `fila`, `repositorio`, `caches`, `opcoes`, `player`, `executar` e `recarregar` não são | `EstudioStore.swift:11-24, 75, 239, 264, 292, 335, 453` |
| F22 | O `concluir` do estúdio troca o texto do plano pelo plano do job e abre o render do job; ao abrir o projeto, abre `renders.last`, que pode ser um preview | `EstudioStore.swift:300, 306, 327` |
| F23 | O repositório é um `actor`, então as gravações do editor e do pipeline não se cruzam | `RepositorioDeProjetos.swift:34` |
| F24 | O player de hoje são dois `AVAudioPlayer`; o `PlayerView` lê a posição a cada 0,1 s | `Sources/RemixCore/Audio/Player.swift:34-75`; `Views/Player/PlayerView.swift:54` |
| F25 | `REMIX_ESTUDIO_RAIZ` aponta projetos e caches para outra pasta, sem tocar nos dados de verdade | `EstudioStore.swift:51-56` |
| F26 | Atalhos de hoje: ⌘O, ⌘R, ⇧⌘R, ⌘. e ⇧⌘B; a janela do A/B usa letras sem modificador e ⌘↩ nela mesma | `Views/Shell/Comandos.swift:51-63`; `RemixStudioApp.swift:58`; `Views/AB/ABEnsaioView.swift:63, 143` |
| F27 | O app não tem alvo de teste; a lógica das telas mora no RemixCore | `Package.swift:60-69`; `Estudio.swift:3` |

## Decisões aplicadas

| Decisão | Como entra no design |
|---|---|
| E1 Área de trabalho da Adobe | `AreaDeTrabalhoView`: transporte na barra, timeline no centro, inspector à direita, painel de baixo com abas, barra de status. Painéis de hoje sem edição |
| E2 Timeline | `LayoutDaTimeline` e `FaixasDosBuses`. Faixas de `lufs_por_bus` do Render de Referência; o plano é a base sem render |
| E3 Grade | `GradeDePassos` e `GradeDePassosView`. O clique só edita |
| E4 Inspector | `CamposDoInspector` e `InspectorDoEditorView`. Só campos que o plano já tem, nos limites de `validarPlano` |
| E5 Edição que preserva o JSON | `EdicaoDoPlano`: troca o valor no `JSONValor` e escreve com o `EscritorJSON`. Nunca pelo `Plano` |
| E6 Ouvir seção | `ControleDoPreview` (o último vence), `MapaDoPreview` e a ponte `enfileirarDoEditor`. O job `renderizar` de hoje, com stems e sem MIDI só nos jobs do editor. Cada preview grava versão, como hoje |
| E7 Mixer | `EstadoDoMixer` e `MotorDeEscuta` (`AVAudioEngine`), com Master no mesmo ponto e limiter de segurança |
| E8 Desfazer | `HistoricoDoEditor`, ligado ao `UndoManager` da janela. O `PlanoView` vira a aba JSON (avançado) |
| E9 Atalhos e acessibilidade | `AtalhosDoEditor` e as regras de acessibilidade abaixo |
| E10 Limpeza | `RegistroDePreviews` e `LimpezaDePreviews`, só no projeto aberto, nunca em projeto protegido ou no A/B |
| E11 Inventário | A tabela "onde fica hoje → onde fica no editor", abaixo |
| E12 Tema | Duas opções na maquete; o app começa com a escolhida e tem Visualização ▸ Tema |

## Arquitetura

```text
RemixStudio (app, conferido à mão)                     RemixCore (puro, com testes)
┌───────────────────────────────────────────┐         ┌───────────────────────────────────────────┐
│ Editor/AreaDeTrabalhoView                 │         │ Editor/DocumentoDoPlano                   │
│   TransporteDoEditor (ToolbarContent)     │         │ Editor/EdicaoDoPlano                      │
│   TimelineDoArranjoView                   │  usa    │ Editor/GradeDePassos                      │
│   InspectorDoEditorView                   │ ──────▶ │ Editor/CamposDoInspector                  │
│   PainelDeBaixoView                       │         │ Editor/HistoricoDoEditor                  │
│     GradeDePassosView · MixerDeEscutaView │         │ Editor/LayoutDaTimeline · RelogioDoArranjo│
│     PlanoView, PlayerView, AnaliseView,   │         │ Editor/FaixasDosBuses · RenderDeReferencia│
│     CriticaView, DiagnosticoView (de hoje)│         │ Editor/ControleDoPreview · MapaDoPreview  │
│     LogDoEditorView + ProgressoView       │         │ Editor/OpcoesDoEditor                     │
│                                           │         │ Editor/EstadoDoMixer · MotorDeEscuta      │
│   BarraDeStatusView                       │         │ Editor/RegistroDePreviews                 │
│ Editor/EditorDoRemix (@Observable)        │         │ Editor/LimpezaDePreviews                  │
│ State/EstudioStore+Editor.swift (ponte)   │         │ Editor/ProjetosProtegidos · AtalhosDoEditor│
└───────────────────────────────────────────┘         └───────────────────────────────────────────┘
                     │
                     ▼
   EstudioStore (de hoje) ── FilaDeJobs ── Pipeline ── MotorNativo ── RemixMotor (nada muda)
```

**Quem guarda o quê.**

- O `EstudioStore` continua dono do projeto, das opções, do texto do plano, da análise e dos stems disponíveis. O editor lê e escreve o `textoDoPlano` dele, que é o mesmo texto do `PlanoView`.
- O `EditorDoRemix` (`@Observable`, um por janela) guarda o resto: o `DocumentoDoPlano` lido do texto, a seção escolhida, o zoom, o transporte, o `ControleDoPreview`, o `EstadoDoMixer`, o `MotorDeEscuta`, a `HistoricoDoEditor` e o render de referência aberto. A `AreaDeTrabalhoView` o cria como `@State` e o recria quando o projeto aberto muda.
- Os jobs do editor vão direto para a `FilaDeJobs` pela ponte. Eles não passam pelo `concluir` do estúdio (F22), então não trocam o texto do plano nem o render que o estúdio abriu.

**A ponte `EstudioStore+Editor.swift`.** Uma extensão do `EstudioStore` num arquivo novo. Ela só usa o que não é `private` (F21), então o `EstudioStore.swift` não muda.

```swift
extension EstudioStore {
    /// Job do editor: o `renderizar` de hoje com o plano do editor, stems ligados e MIDI desligado, sem mudar `opcoes` nem o projeto.json.
    func enfileirarDoEditor(plano: JSONValor, secoes: String) -> Result<Job.ID, ErroDoEditor>
    /// A pasta de um render do projeto aberto, pelo `resolverCaminho` do repositório.
    func pasta(doRender render: RenderDoProjeto) -> URL?
    /// Os stems da música estão no projeto (stems prontos) ou no cache.
    var stemsProntosParaPreview: Bool { get }
}
```

`stemsProntosParaPreview` refaz a conta de `precisaDosPesos` (`EstudioStore.swift:258-262`), que é `private`: com `opcoes.separador == .stemsProntos`, os stems do projeto; senão, `caches.buscarStems(chave:pastaDoProjeto:)` diferente de `nil`.

`enfileirarDoEditor` monta as opções com `OpcoesDoEditor` (RemixCore, com teste): uma cópia de `opcoes` com `planoManual`, `secoes`, `exportarStems = true`, `exportarMIDI = false`, `separarDeNovo = false` e `permitirDownloadDosPesos = false`. A ponte põe `separacao = PadroesDaSeparacao.opcoes()`, que mora no app (`EstudioStore.swift`), como o `enfileirar` de hoje faz (`EstudioStore.swift:270`). Depois chama `fila.enfileirar(.renderizar, projeto:, opcoes:)`. Ela não chama `salvarOpcoes`, então o `projeto.json` guarda as opções do usuário, e não as do job. Ela recusa com `ErroDoEditor` quando o projeto é protegido ou quando os stems não estão prontos (para um clique de preview nunca começar uma separação).

## Layout

```text
┌ ● ● ● ▤ Funk de baile │ ⏮ ▶  13.2  0:26 / 2:42 · 120 BPM │ Arranjo|Preview │ [Ouvir seção ⌘↩] … Gerar Analisar Planejar Renderizar Cancelar Exportar ┐
├ PROJETOS ┬ Arranjo · render de referência 0007, completo, com stems      [− Ajustar +] ┬ Seção | Plano | Projeto ┤
│ Funk …   │ Compassos  1   5   9   13  17 …                                            │ nome, compassos (🔒)     │
│ Música … │ Seções     [intro ][verso          ][b ][drop           ] …               │ fonte, vocal, loop       │
│          │ bateria M S ▇▇▇▇▇▇ ▇▇▇▇▇▇▇▇▇▇▇▇▇▇▇▇ ▇▇▇ ▇▇▇▇▇▇▇▇▇▇▇▇▇▇▇▇ …               │ bateria/harmonia orig.   │
│          │ baixo   M S ░░░░░░ ▇▇▇▇▇▇▇▇▇▇▇▇▇▇▇▇ ░░░ ▇▇▇▇▇▇▇▇▇▇▇▇▇▇▇▇ …               │ baixo, fx                │
│          ├ Grade | Mixer | JSON (avançado) | Log ‖ Player | Análise | Crítica | Diagnóstico ─────────────────┤
│ ＋ Novo  │ kick  [16→32] ■ · · ■ · · ■ · · · ■ · · ■ · ·                                                  │
│ ♪ Teste  │ clap  …                                                                                          │
├──────────┴──────────────────────────────────────────────────────────────────────────────────────────────────┤
│ ● Preview · seção 3 · Carregando stems e renderizando áudio... 72% [Cancelar] · 1 pendente   Ouvindo: arranjo · ✓ │
└───────────────────────────────────────────────────────────────────────────────────────────────────────────────┘
```

Em SwiftUI:

- `JanelaPrincipalView` troca `ProjetoView()` por `AreaDeTrabalhoView()` no `detail` (`JanelaPrincipalView.swift:17`). O `ProjetoView` sai do arquivo. O `.dropDestination` e o `.navigationTitle` vão para a `AreaDeTrabalhoView`, iguais.
- A `AreaDeTrabalhoView` é um `VSplitView`: em cima, um `HSplitView` com a timeline e o `InspectorDoEditorView`; embaixo, o `PainelDeBaixoView` na largura toda. Mais um `.safeAreaInset(edge: .bottom)` com a `BarraDeStatusView` e um `.toolbar` com o `TransporteDoEditor`. O `.toolbar { BarraDeFerramentas() }` de hoje fica.
- O inspector fica num `HSplitView`, e não no `.inspector` do SwiftUI, porque o `.inspector` ocupa a altura toda e tiraria largura do painel de baixo: a grade de 32 passos pede cerca de 960 pontos. Um botão da barra mostra e esconde o inspector.
- Tamanhos e visibilidade do inspector e do painel de baixo vão para `@SceneStorage`.
- Onde ficam os painéis de hoje, sem edição:

| Painel | Lugar |
|---|---|
| `FonteView`, `DirecaoView`, `PlanejadorView`, `SaidaView` | Inspector ▸ Projeto, nessa ordem, num `ScrollView` |
| `PlanoView` | aba JSON (avançado) |
| `PlayerView` | aba Player |
| `AnaliseView`, `CriticaView`, `DiagnosticoView` | abas Análise, Crítica e Diagnóstico |
| `ProgressoView` | topo da aba Log, acima do log dos jobs do editor |

## Componentes

### `DocumentoDoPlano` (RemixCore)

Lê o texto do plano uma vez por mudança (M6). A timeline, a grade e o inspector leem dele.

```swift
public struct DocumentoDoPlano: Sendable, Equatable {
    public struct Secao: Sendable, Equatable {
        public let indice: Int              // a partir de 0
        public let nome: String
        public let compassos: Int
        public let inicio: Int              // primeiro compasso no arranjo, a partir de 0
        public let objeto: ObjetoJSON       // o objeto cru da seção, para o inspector e a grade
    }
    public let texto: String
    public let json: JSONValor?
    public let erro: String?                // "JSON do plano inválido: … (linha L, coluna C)" ou "secoes[2]: 'compassos' …"
    public let secoes: [Secao]
    public init(texto: String)
}
```

`compassos` que não é inteiro vira erro e a seção não entra na timeline.

### `EdicaoDoPlano` (RemixCore)

Troca um valor e devolve o texto novo na Forma Canônica (E5, I2).

```swift
public enum LinhaDaBateria: String, CaseIterable, Sendable { case kick, clap, hat, perc }

public enum CampoDaSecao: Sendable, Equatable {
    case fonte, vocal, loopCompassos, bateriaOriginal, harmoniaOriginal
    case baixoPadrao, baixoTimbre, baixoSeguirOriginal, baixoVolume
    case fx
    case padrao(LinhaDaBateria)
}
public enum CampoDoPlano: String, Sendable { case bpm, kit, transporSemitons = "transpor_semitons", swing }

public enum EdicaoDoPlano {
    public static func trocar(_ campo: CampoDaSecao, daSecao indice: Int, por valor: JSONValor, em texto: String) throws(ErroDeEdicao) -> String
    public static func trocar(_ campo: CampoDoPlano, por valor: JSONValor, em texto: String) throws(ErroDeEdicao) -> String
}
```

`ErroDeEdicao` tem três casos: `jsonInvalido(mensagem:linha:coluna:)`, `secaoInexistente(Int)` e `valorInvalido(String)`. Em erro, o texto não muda.

Regras:

1. Lê com `LeitorJSON.ler`. Erro de leitura vira `ErroDeEdicao.jsonInvalido`.
2. Anda até `secoes[indice]` por índice de lista (F4: o `atualizando` de hoje não faz isso, então o helper é novo e fica neste arquivo).
3. Os campos de `baixo` ficam dentro de `secoes[i].baixo`. Se `baixo` falta ou é `null`, ele vira `{}` com o campo pedido, no fim da seção. `baixo` é chave do schema, então não é campo novo.
4. Chave existente muda no lugar; chave que falta vai para o fim do objeto (F3). Nenhuma chave é apagada.
5. Escreve com `EscritorJSON.escrever(_, indentacao: 2)`.

Números, pela função `numero(_ novo: Double, como antigo: JSONValor?, tipoDoSchema: TipoNumerico) -> JSONValor`:

- `antigo` é `.inteiro` e `novo` é inteiro: `.inteiro`.
- `antigo` é `.real`: `.real`.
- Sem `antigo`: `.inteiro` para `transpor_semitons` e `loop_compassos`; `.real` para `swing` e `baixo.volume`; `bpm` segue o mesmo teste do inteiro.

### `GradeDePassos` (RemixCore)

```swift
public enum CelulaDaGrade: Sendable, Equatable { case forte, fraca, silencio, desligada, repete }

public enum GradeDePassos {
    /// Ciclo . → x → o → .; "" vira 16 "." antes do clique; tudo "." vira "".
    public static func clicar(_ padrao: String, passo: Int) -> String
    /// 16 → 32 repete o compasso (A A); 32 → 16 fica com A; "" fica "".
    public static func alternarTamanho(_ padrao: String) -> String
    /// As células para desenhar, com `colunas` 16 ou 32 (32 quando alguma linha da seção tem 32).
    public static func celulas(_ padrao: String, colunas: Int) -> [CelulaDaGrade]
}
```

`clicar` num passo fora do tamanho do padrão (a coluna B de uma linha de 16) devolve o padrão igual. A view nem oferece o clique ali.

### `CamposDoInspector` (RemixCore)

Diz o que cada controle pode mostrar e aceitar, com os números de `LimitesDoPlano` (sem copiar números).

```swift
public struct LimitesDoInspector: Sendable, Equatable {
    public let bpm: ClosedRange<Double>?            // nil sem análise
    public let bpmConfortavel: ClosedRange<Double>?
    public let fontes: [String]                      // ids das seções da análise; vazio sem análise
    public let temDrums: Bool                        // para bateria_original
    public let temHarmonia: Bool                     // harmonia, other ou instrumental
    public init(analise: Analise?, stems: Set<String>?)
}

public enum CamposDoInspector {
    public static func alternarEfeito(_ efeito: String, ligado: Bool, em fx: [JSONValor]) -> [JSONValor]  // liga no fim, desliga tirando
    public static func motivoDeSoLeitura(_ campo: String) -> String?                                     // graus, chops, sintes, tom, justificativa, nome, compassos
}
```

Controles:

| Campo | Controle | Limites |
|---|---|---|
| `fonte` | menu com "nenhuma" (`""`) e as seções da análise | só com análise |
| `vocal` | segmentado com os 4 modos | `LimitesDoPlano.modosDeVocal` |
| `loop_compassos` | segmentado 1, 2, 4 | só com `vocal` = `loop` |
| `bateria_original`, `harmonia_original` | toggle | desligado sem o stem |
| `baixo.padrao` | campo monoespaçado | o padrão de F8; grava ao Return ou ao perder o foco |
| `baixo.timbre` | menu | `LimitesDoPlano.timbresDoBaixo` |
| `baixo.seguir_original` | toggle | |
| `baixo.volume` | slider | `LimitesDoPlano.faixaDoVolume`; grava ao soltar |
| `fx` | 9 toggles | `LimitesDoPlano.efeitos`; aviso nos filtros |
| `bpm` | campo numérico | `razaoDoBPM` vezes o BPM da análise; aviso fora de `razaoConfortavelDoBPM` |
| `kit` | segmentado | `LimitesDoPlano.kits` |
| `transpor_semitons` | stepper | `transposicaoMaxima` |
| `swing` | slider de 0 a 0,4, passo 0,05 | o limite de `validar` (`Validacao.swift:70-71`) |

Depois de cada edição, o editor roda `EditorDoPlano.verificar` (`Estudio.swift:50-58`) com a análise e os stems do estúdio e mostra erros e avisos no inspector e na barra de status.

### `HistoricoDoEditor` (RemixCore)

```swift
public struct HistoricoDoEditor: Sendable, Equatable {
    public struct Passo: Sendable, Equatable { public let nome, antes, depois: String }
    public static let limite = 200
    public private(set) var paraDesfazer: [Passo] = []
    public private(set) var paraRefazer: [Passo] = []
    public mutating func registrar(_ passo: Passo)                  // limpa `paraRefazer`; corta os mais velhos
    public mutating func desfazer(textoAtual: String) -> String?    // nil e esvazia se textoAtual != topo.depois
    public mutating func refazer(textoAtual: String) -> String?     // nil e esvazia se textoAtual != topo.antes
    public mutating func esvaziar()
}
```

Ligação com o `UndoManager` da janela (`@Environment(\.undoManager)`):

1. Cada edição chama `historico.registrar` e `undoManager.registerUndo(withTarget:)` com `setActionName(passo.nome)`.
2. O alvo do desfazer chama `historico.desfazer(textoAtual:)`, põe o texto de volta e registra o refazer, no padrão do `UndoManager`.
3. Se o texto mudou por fora (digitação no JSON), o passo não se aplica e a pilha se esvazia (Requisito 9.4).

**Risco do `TextEditor` (I7).** O `TextEditor` do `PlanoView` registra a digitação no mesmo `UndoManager`. Quando a grade troca o texto, os passos de digitação antigos apontam para um texto que mudou. A regra 3 protege o que o editor desfaz. O que o `TextEditor` desfaz depois de uma troca é do AppKit e fica na lista de conferência da task 4. Se falhar, a task para e pergunta ao condutor, com duas saídas: uma task na outra linha para o `PlanoView` ter `UndoManager` próprio, ou limpar as ações de digitação quando o texto muda por fora.

### `LayoutDaTimeline` e `RelogioDoArranjo` (RemixCore)

```swift
public struct LayoutDaTimeline: Sendable, Equatable {
    public struct Bloco: Sendable, Equatable { public let indice: Int; public let x, largura: Double; public let temFiltro: Bool }
    public struct Marca: Sendable, Equatable { public let compasso: Int; public let x: Double; public let rotulo: String? }
    public static let zoom: ClosedRange<Double> = 4...80          // pontos por compasso
    public let pontosPorCompasso, largura: Double
    public let blocos: [Bloco]
    public let marcas: [Marca]
    public init(secoes: [DocumentoDoPlano.Secao], pontosPorCompasso: Double)
    public static func ajustar(larguraVisivel: Double, compassos: Int) -> Double
    public static func passoDosRotulos(pontosPorCompasso: Double) -> Int   // 1, 2, 4, 8 ou 16, o menor com 30 pt ou mais
    public func compasso(emX x: Double) -> Double
    public func x(doCompasso compasso: Double) -> Double
}

public struct RelogioDoArranjo: Sendable, Equatable {
    public init(bpm: Double, marcos: [MarcoDoRemix])                  // marcos do render.json; vazio sem render
    public func segundos(doCompasso compasso: Double) -> Double
    public func compasso(emSegundos segundos: Double) -> Double
    public func andar(_ compassos: Int, de segundos: Double) -> Double  // para o começo do compasso, limitado ao arranjo
}
```

O compasso dura `240 / bpm` segundos (4 tempos). Com marcos, o começo de cada seção vem de `inicio_s`, e dentro dela vale a conta.

### `FaixasDosBuses` e `RenderDeReferencia` (RemixCore)

```swift
public enum PresencaNaSecao: Sendable, Equatable { case lufs(Double), silencio, peloPlano(Bool) }
public struct FaixaDeBus: Sendable, Equatable { public let bus: String; public let secoes: [PresencaNaSecao]; public let medida: Bool }

public enum FaixasDosBuses {
    public static let ordem = Pipeline.buses                                  // bateria, baixo, harmonia, chops, sintes, vocal, fx
    /// nil quando as seções do metricas-v2.json (nome e compassos, na ordem) não batem com as do documento.
    public static func doRender(_ metricas: MetricasV2, documento: DocumentoDoPlano) -> [FaixaDeBus]?
    /// A estimativa pelo plano (Requisito 3.5); só os buses que soam em alguma seção.
    public static func peloPlano(_ documento: DocumentoDoPlano) -> [FaixaDeBus]
}

public enum RenderDeReferencia {
    /// O último render com `secoes` vazio e "remix.wav" em `arquivos` (F19).
    public static func escolher(_ renders: [RenderDoProjeto]) -> RenderDoProjeto?
}
```

`doRender` lê `lufs_por_bus` de `MetricasV2.secoes` (`MotorNativo+Medicao.swift:77-92`), sem mudar o `DiagnosticoDoRender`. O editor lê `metricas-v2.json`, `render.json` e a lista de `stems/` do Render de Referência pela pasta que a ponte devolve.

### `ControleDoPreview` e `MapaDoPreview` (RemixCore)

O último pedido vence (E6, B3). A máquina não conhece a fila; ela devolve ações e a view as executa.

```swift
public struct ControleDoPreview: Sendable, Equatable {
    public enum Tipo: Sendable, Equatable { case preview(secao: Int), completoComStems }
    public struct Pedido: Sendable, Equatable { public let tipo: Tipo; public let plano: JSONValor }
    public enum Acao: Sendable, Equatable { case enfileirar(Pedido), cancelar(UUID) }
    public struct EmCurso: Sendable, Equatable { public let id: UUID; public let tipo: Tipo }
    public private(set) var emCurso: EmCurso?                        // o job do editor na fila ou rodando
    public private(set) var cancelando = false
    public private(set) var pendente: Pedido?
    public mutating func pedir(_ pedido: Pedido) -> [Acao]
    public mutating func enfileirado(_ id: UUID, tipo: Tipo)
    public mutating func terminou(_ id: UUID) -> [Acao]
    public func criou(_ id: UUID) -> Bool                             // para o Cancelar da barra de status
}
```

| Situação | `pedir` faz |
|---|---|
| Nada em curso | `[.enfileirar(pedido)]` |
| Um preview em curso | guarda `pendente = pedido` e, na primeira vez, `[.cancelar(id)]` |
| Um completo com stems em curso | guarda `pendente = pedido`; não cancela |
| Já havia pendente | o novo troca o pendente |

`terminou(id)` limpa `emCurso` e, com pendente, devolve `[.enfileirar(pendente)]`. Job que o editor não criou nunca aparece em `.cancelar`.

```swift
public enum OpcoesDoEditor {
    /// O preview de uma seção (índice a partir de 0; `secoes` vira "\(secao + 1)").
    public static func preview(de opcoes: OpcoesDoJob, plano: JSONValor, secao: Int) -> OpcoesDoJob
    /// "Renderizar com stems": o plano inteiro (`secoes` vazio).
    public static func completoComStems(de opcoes: OpcoesDoJob, plano: JSONValor) -> OpcoesDoJob
}
```

```swift
public struct MapaDoPreview: Sendable, Equatable {
    public init(marcosDoPreview: [MarcoDoRemix], secao: Int, inicioNoArranjo: Int, segundosPorCompasso: Double)
    public func compassoNoArranjo(emSegundosDoPreview t: Double) -> Double   // dentro do bloco da seção, limitado ao fim dela
    public var duracaoMusical: Double                                          // sem a cauda de 2,5 s
}
```

O preview começa em 0 s (I6). O mapa usa o primeiro marco do `render.json` do preview (`MarcoDoRemix.lista`, `Estudio.swift:111-120`) e o começo da seção no arranjo para pôr a cabeça de leitura no bloco certo.

### `EstadoDoMixer` e `MotorDeEscuta` (RemixCore)

```swift
public struct EstadoDoMixer: Sendable, Equatable {
    public struct Tira: Sendable, Equatable { public let bus: String; public var volumeDB = 0.0; public var mudo = false; public var solo = false }
    public static let volume: ClosedRange<Double> = -60...6            // -60 dB é -∞
    public private(set) var tiras: [Tira]
    public var master = false
    public init(buses: [String])
    public func ganho(_ bus: String) -> Float      // 0 com master, com mudo ou fora do solo; senão 10^(dB/20)
    public var ganhoDoMaster: Float                // 1 com master, senão 0
    public mutating func alternarMudo(_ bus: String)
    public mutating func alternarSolo(_ bus: String)
    public mutating func definirVolume(_ bus: String, dB: Double)
}

@MainActor public final class MotorDeEscuta {
    public enum Modo { case tempoReal, offline(quadros: AVAudioFrameCount) }   // offline só nos testes
    public init(modo: Modo = .tempoReal) throws
    public func carregar(master: URL, buses: [String: URL]) throws
    public func tocar(aPartirDe segundos: Double)
    public func pausar()
    public var posicao: Double { get }
    public var tocando: Bool { get }
    public func aplicar(_ estado: EstadoDoMixer)
}
```

Grafo do `MotorDeEscuta`:

```text
bateria ─┐
baixo  ──┤
…        ├─▶ AVAudioMixerNode (soma dos buses) ─▶ AVAudioUnitEffect (PeakLimiter) ─┐
fx     ──┘                                                                          ├─▶ mainMixerNode ─▶ saída
remix.wav ─────────────────────────────────────────────────────────────────────────┘
```

- Cada arquivo entra num `AVAudioPlayerNode` com `scheduleSegment` a partir do quadro da posição, e todos recebem `play(at:)` com o mesmo `AVAudioTime` (um pouco à frente do `lastRenderTime`). O `AVAudioPlayerNode` lê do disco, então 7 buses não ficam inteiros na memória.
- Master e buses trocam só o volume dos nós, no mesmo ponto (E7).
- O limiter é o `kAudioUnitSubType_PeakLimiter` do sistema, só na soma dos buses (B1). O Master não passa por ele.
- O mixer nunca grava nada e não muda o plano (M9).
- Tocar pausa o `PlayerDoEstudio`; a `AreaDeTrabalhoView` confere `estudio.player.tocando` a cada 0,1 s, como o `PlayerView` (F24), e pausa o motor de escuta se o player do estúdio começou.

Sem stems no render que toca, o motor carrega só o `remix.wav`, o mixer fica desligado e mostra "Renderizar com stems".

### `RegistroDePreviews`, `LimpezaDePreviews` e `ProjetosProtegidos` (RemixCore)

```swift
public struct RegistroDePreviews: Codable, Sendable, Equatable {
    public static let arquivo = "editor/renders-do-editor.json"      // relativo à pasta do projeto
    public var jobs: [String]                                         // o `job` de cada render criado por um job do editor
    public static func ler(pastaDoProjeto: URL) -> RegistroDePreviews // ausente ou ilegível: vazio
    public func gravar(pastaDoProjeto: URL) throws                    // gravação atômica
}

public enum LimpezaDePreviews {
    /// Os renders que podem sair: previews (secoes não vazio) do registro, fora de `emUso`.
    public static func escolher(_ renders: [RenderDoProjeto], registro: RegistroDePreviews, emUso: Set<String>) -> [RenderDoProjeto]
}

public enum ProjetosProtegidos {
    public static let prefixos = ["18C9FD48", "FB5638F9"]
    public static func contem(_ id: UUID) -> Bool
}
```

- `emUso` tem o Render de Referência, o render que toca e o `renderAtual` do estúdio.
- A ponte move as pastas escolhidas para o Lixo (`FileManager.trashItem`), para um engano ter volta, e tira as entradas de `projeto.renders` com `repositorio.atualizar`. As versões do plano ficam.
- Em projeto protegido, o editor não grava o registro, não enfileira e não limpa (Requisito 15.1). Ele nunca abre o Armazém A/B.

### `AtalhosDoEditor` (RemixCore)

```swift
public enum TeclaDoEditor: Sendable { case espaco, esquerda, direita, letraM, letraS }
public enum FocoDoTeclado: Sendable { case campoDeTexto, botao, nenhum }
public enum AcaoDoAtalho: Sendable, Equatable { case tocarOuPausar, andar(Int), alternarMudo, alternarSolo }

public enum AtalhosDoEditor {
    public static func acao(_ tecla: TeclaDoEditor, foco: FocoDoTeclado) -> AcaoDoAtalho?
}
```

A view liga as teclas com `.onKeyPress` na raiz da `AreaDeTrabalhoView`. ⌘↩ fica no botão "Ouvir seção" da barra (`.keyboardShortcut(.return, modifiers: .command)`), na janela principal só. ⌘Z e ⇧⌘Z vêm do `UndoManager` e do menu Editar.

Os menus novos ficam no `RemixStudioApp.swift`: o menu Editor ("Ouvir seção" sem atalho próprio e "Limpar previews deste projeto…") lê o `EditorDoRemix` da janela ativa por `@FocusedValue`, que a `AreaDeTrabalhoView` publica com `focusedSceneValue`; o item Visualização ▸ Tema entra com `CommandGroup(after: .toolbar)`.

| Tecla | Ação | Quando |
|---|---|---|
| espaço | tocar ou pausar | fora de campo de texto e sem botão com o foco do teclado |
| ← e → | andar um compasso (para o começo do compasso) | fora de campo de texto |
| M | mudo do bus escolhido | fora de campo de texto |
| S | solo do bus escolhido | fora de campo de texto |
| ⌘↩ | Ouvir seção | janela principal |
| ⌘Z e ⇧⌘Z | desfazer e refazer do editor | fora do `TextEditor` do JSON (lá vale o desfazer dele) |
| ⌘O, ⌘R, ⇧⌘R, ⌘., ⇧⌘B | os de hoje | iguais (F26) |

## Fluxos

**Clique num passo.**

1. `GradeDePassosView` chama `editor.clicar(.kick, passo: 4)`.
2. O editor calcula `GradeDePassos.clicar(padrão, passo: 4)` e `EdicaoDoPlano.trocar(.padrao(.kick), daSecao: i, por: .texto(novo), em: texto)`.
3. O editor grava `estudio.textoDoPlano`, registra o passo na `HistoricoDoEditor` e no `UndoManager`, e refaz o `DocumentoDoPlano`.
4. A timeline, a grade, o inspector e o `PlanoView` redesenham. Nenhum job, nenhum disco.

**Ouvir seção.**

1. Botão ou ⌘↩. O editor confere: projeto não protegido, plano aprovado por `EditorDoPlano.verificar`, `stemsProntosParaPreview`.
2. `ControleDoPreview.pedir` devolve as ações. `.cancelar(id)` vira `estudio.fila.cancelar(id)`; `.enfileirar` vira `estudio.enfileirarDoEditor`.
3. O editor espera `fila.aguardar(id)` numa `Task`. No fim, `ControleDoPreview.terminou(id)` pode devolver o pendente.
4. Concluído: o editor grava o `job` no `RegistroDePreviews`, chama `estudio.recarregar()`, abre o render do preview no `MotorDeEscuta`, troca a fonte para Preview e toca do começo da seção. A timeline continua no Render de Referência.
5. Erro: a mensagem vai para a barra de status e para o log. Cancelado: só o log.

**Master e buses.** `MotorDeEscuta.carregar(master:buses:)` com a fonte da vez; cada mudança no `EstadoDoMixer` chama `aplicar`; o botão Master troca `master` e só os volumes mudam.

**Desfazer.** ⌘Z → `UndoManager` → `editor.desfazer()` → `HistoricoDoEditor.desfazer(textoAtual:)` → texto de antes, ou pilha vazia se o texto mudou por fora.

**Limpeza.** Menu "Editor ▸ Limpar previews deste projeto…" → `LimpezaDePreviews.escolher` → diálogo com a contagem e o tamanho → `trashItem` → `repositorio.atualizar` → `estudio.recarregar()`.

## Acessibilidade

- Grade: um `Button` por passo, com `accessibilityLabel` "Kick, passo 5 de 16" e `accessibilityValue` "forte", "fraca", "silêncio" ou "linha desligada". `x` é um quadrado cheio, `o` é um anel, `.` é um ponto, e a linha desligada tem hachura. A cor nunca é a única pista (M2).
- Timeline: cada Bloco de Seção é um `Button`, como na `TimelineDoPlano` de hoje (`PlanoView.swift:106-133`), com rótulo "Seção 3: breque, 4 compassos, do 25 ao 28, fonte S8, vocal stutter". O desenho das faixas fica num `Canvas` com um elemento de acessibilidade por faixa ("Faixa bateria: soa em 8 de 8 seções").
- Mixer e inspector: `Slider` e `Toggle` com rótulo ("Volume do bus bateria", "Mudo bateria", "Solo bateria").
- Transporte: `accessibilityValue` com "compasso 13, tempo 2, 0 minutos e 26 segundos".
- Contraste de 4,5:1 no texto e 3:1 nas formas, conferido no claro e no escuro.

## Tema

| Opção | Como fica |
|---|---|
| Seguir o sistema | As cores e os materiais do sistema, como hoje (`Tema.swift:3`). No macOS 27 a barra e a lateral já vêm com o vidro do sistema |
| Escuro fixo | `preferredColorScheme(.dark)` na janela e a paleta do editor em `Tema.swift`: fundos cinza de `#1d1d1d` a `#2c2c2c`, acento azul `#2d8ceb`, cantos de 3 pt, como a Adobe. A barra fica opaca (`toolbarBackground`, se o macOS aceitar na janela; senão fica o vidro escuro do sistema) |

A escolha fica no `UserDefaults` (`editor.tema`) e no item Visualização ▸ Tema, posto em `RemixStudioApp.swift`. O app começa com a opção que o usuário escolher ao aprovar a maquete.

## Inventário: onde fica hoje → onde fica no editor

Uma linha por linha do inventário de `.kiro/specs/app-nativo-macos/design.md:1320-1364`. Nenhuma capacidade sai.

| Capacidade | Hoje no app | No editor |
|---|---|---|
| Arquivo da música | Arrastar para a janela ou ⌘O; Fonte | Igual: arrastar para a Área de Trabalho, ⌘O e Inspector ▸ Projeto ▸ Fonte |
| `--stems` e upload de stems | Fonte ▸ Stems prontos | Inspector ▸ Projeto ▸ Fonte |
| `--samples` | Fonte ▸ Kit de bateria | Inspector ▸ Projeto ▸ Fonte |
| `--separador demucs` | Fonte ▸ Separação | Inspector ▸ Projeto ▸ Fonte |
| `--separador uvr` | Não migra (D13) | Não migra |
| `--cache` | Ajustes ▸ Armazenamento | Igual (Ajustes não muda) |
| `--sem-cache-analise`, "Recalcular análise" | Fonte | Inspector ▸ Projeto ▸ Fonte |
| `--pedido`, prompt extra e chips | Direção | Inspector ▸ Projeto ▸ Direção |
| `--planejador` | Planejador | Inspector ▸ Projeto ▸ Planejador |
| `--modelo` | Planejador; padrão em Ajustes | Inspector ▸ Projeto ▸ Planejador; Ajustes igual |
| `--thinking` | Planejador ▸ Raciocínio | Inspector ▸ Projeto ▸ Planejador |
| `GEMINI_API_KEY` | Ajustes ▸ Gemini | Igual |
| `--estilo`, `--bpm` | Planejador ▸ Regras | Inspector ▸ Projeto ▸ Planejador |
| `--plano` | Plano ▸ Importar plano JSON… | Aba JSON (avançado) ▸ Importar plano JSON… |
| `--salvar-plano` | Versões no projeto; Exportar ▸ Plano JSON… | Igual; o histórico fica na aba JSON (avançado) |
| Editor do plano | Plano: Formatar, Validar, "Aplicar e renderizar" | Aba JSON (avançado), igual; mais a Grade e o Inspector |
| `--secoes` e timeline clicável | Saída ▸ Preview parcial; timeline do Plano | "Ouvir seção" (⌘↩); os dois de hoje ficam na Saída e na aba JSON (avançado) |
| `--saida` | `remix.wav`; Exportar ▸ Remix WAV… | Igual |
| `--exportar-stems` | Saída ▸ Exportar stems; Exportar ▸ Stems do remix… | Igual; mais "Renderizar com stems" no Mixer |
| `--exportar-midi` | Saída ▸ Exportar MIDI; Exportar ▸ MIDI… | Igual. Os jobs do editor não gravam MIDI: o MIDI sai do Renderizar da barra |
| `--relatorio` | Crítica | Aba Crítica |
| `--revisar` | Saída ▸ Loop de crítica | Inspector ▸ Projeto ▸ Saída |
| Completo, Só analisar, Só planejar, Re-renderizar | Barra e menu Remix | Igual |
| Música de teste | Barra lateral | Igual |
| Progresso e logs | Progresso, com Cancelar | Barra de status e aba Log (`ProgressoView` no topo) |
| Player remix e original, forma de onda | Player | Aba Player (`PlayerView`); o transporte toca o Render de Referência e o preview |
| Resumo da análise e dos marcos | Análise e Plano | Aba Análise; blocos e régua da timeline |
| Avisos da validação | Log e lista no Plano | Aba JSON (avançado), Inspector e barra de status |
| Sessões e jobs | Projetos persistentes; importação de `.stems` | Igual |
| Vertex AI | Não migra | Não migra |
| Teste ABX e A/B (capacidade nova) | Janela Teste A/B (⇧⌘B) | Igual, sem mudança |
| Métricas v2 e Diagnóstico (nova) | Painel Diagnóstico | Aba Diagnóstico; e os LUFS por bus nas faixas |
| Perfis e flags (nova, Q2 e Q3) | Saída e Ajustes ▸ Qualidade | Inspector ▸ Projeto ▸ Saída; o que a 33.2 puser na `SaidaView` aparece no rebase |
| Planejador v2 (nova, Q4) | Planejador ▸ Gemini v2 | Inspector ▸ Projeto ▸ Planejador; idem para a 40.6 |
| Áudio para o LLM (nova) | Ajustes ▸ Qualidade | Igual |
| Visualizador de skills (nova) | Ajuda ▸ Skills | Igual |

## Erros e casos de borda

| Caso | O que o editor faz |
|---|---|
| Texto do plano não abre | Timeline mostra o erro; grade e inspector desligados com linha e coluna; "Ouvir seção" desligado |
| Seção escolhida sumiu | Escolhe a última que existe |
| Sem análise | Grade funciona; `fonte` e limites de `bpm` só para leitura; "Ouvir seção" pede "Só analisar" |
| Sem stems no cache | "Ouvir seção" pede "Só analisar"; nada de separação por clique |
| Preview falha | Mensagem na barra de status e no log; o pendente, se houver, segue |
| Cancelamento demora (o motor pode levar segundos sob carga, `.kiro/reports/fase4-relatorio.md:115-119`) | A barra mostra "cancelando…"; o pendente espera |
| Render de referência sem `metricas-v2.json` (importado do Python) | Faixas pelo plano |
| Render de referência sem stems | Mixer desligado com "Renderizar com stems"; transporte toca o `remix.wav` |
| Sem render completo | Faixas pelo plano; transporte desligado até o primeiro render |
| Projeto muda com job do editor rodando | O job termina; o registro vai para o projeto do job (`Job.projeto`); o editor novo não toca o resultado |
| Projeto protegido | Editor só para leitura, com o motivo |
| Ao reabrir, o estúdio abre `renders.last`, que pode ser um preview (F22) | O transporte usa o Render de Referência; a aba Player mostra o que o estúdio abriu, como hoje |

## Testes

Lógica (TDD, Swift Testing, em `Tests/RemixCoreTests/`):

| Arquivo | O que prova |
|---|---|
| `EditorDocumentoTests.swift` | Leitura das seções, início de cada uma, erro com linha e coluna |
| `EditorLayoutTests.swift` | Blocos, régua, passo dos rótulos, zoom e conversões x ↔ compasso; `RelogioDoArranjo` |
| `EditorFaixasTests.swift` | `lufs_por_bus` com `null`; seções que não batem dão `nil`; estimativa pelo plano com `plano_funk.json`; `RenderDeReferencia` |
| `EditorEdicaoTests.swift` | Propriedade: para cada plano de `exemplos/` (mais um com `formato`, `grave` e `breque`) e cada edição, a Forma Canônica só muda no campo; números `1.0` e inteiros; chave nova no fim |
| `EditorGradeTests.swift` | Ciclo, linha desligada, 16/32, tudo `.` vira `""`, colunas e `repete` |
| `EditorInspectorTests.swift` | Limites lidos de `LimitesDoPlano`; efeitos no fim e fora; motivos de só leitura |
| `EditorHistoricoTests.swift` | Desfazer e refazer, texto mudado por fora esvazia, limite de 200 |
| `EditorPreviewTests.swift` | `ControleDoPreview` (último vence, um pendente, nunca cancela o completo com stems) e `MapaDoPreview` |
| `EditorProtecaoTests.swift` | `ProjetosProtegidos` pelos prefixos, em maiúsculas e minúsculas |
| `EditorPreviewTests.swift` (inclui `OpcoesDoEditor`) | As opções do job do editor: stems ligado, MIDI desligado, o resto copiado, padrões de `OpcoesDoJob` intactos |
| `EditorRegistroTests.swift` | `RegistroDePreviews`: ler, gravar atômico, arquivo ausente ou ilegível dá vazio |
| `EditorMixerTests.swift` | `EstadoDoMixer`: solo, mudo, dB e master |
| `EditorMotorDeEscutaTests.swift` | O `MotorDeEscuta` offline: começa no ponto pedido, solo e mudo na saída, limiter abaixo de 1,0, Master no mesmo quadro |
| `EditorStemsDoJobTests.swift` | Um job com stems grava `stems/<bus>.wav` para cada bus de `nomesDosBuses`, em 24 bits, com o tamanho do `remix.wav` (M4) |
| `EditorMedicaoDoPreviewTests.swift` | Com `REMIX_MEDIR=1`: o tempo do preview de uma seção, com stems e sem MIDI, na música de teste (P3) |
| `EditorLimpezaTests.swift` | Só previews do registro saem; referência, em uso e não registrados ficam |
| `EditorAtalhosTests.swift` | A tabela de atalhos por foco |

Telas: cada task traz uma lista de conferência à mão, num projeto novo da "Música de teste", com `REMIX_ESTUDIO_RAIZ` apontando para `/Users/thiagosouza/remix-llm-ui/.build/tmp/editor/estudio` (F25).

Não rodam no worktree sem preparo: as suítes de referências locais (só com `REMIX_REFERENCIAS_LOCAIS`), as lentas (`REMIX_TESTES_LENTOS=1`) e as de medição (`REMIX_MEDIR=1`). Cada relatório diz quais não rodaram.

## Riscos e perguntas abertas

| Risco | Tratamento |
|---|---|
| O desfazer do `TextEditor` se mistura com o do editor (I7) | Regra do texto mudado por fora; conferência à mão na task 4; pergunta ao condutor se falhar |
| O preview pode ser lento (P3) | Medido na task 4 antes das telas de preview |
| Cada preview grava uma versão `edicao` e ela vira a atual (F16) | Aviso no botão; o histórico cresce. Mudar isso é da outra linha (B3) |
| O preview soa diferente dentro do remix (master sozinho) | Aviso no botão e no log |
| O mixer não soa como o remix (B1) | Nome "antes do master", lista do que falta, aviso nos filtros e o botão Master |
| Disco: cerca de 65 MB por preview de 16 compassos com 7 buses (M3) | Limpeza de previews, com contagem e tamanho |
| As tasks 33.2, 33.5 e 40.6 mexem em `SaidaView`, `Plano.swift`, `Validacao.swift` e no Diagnóstico (P5) | O editor não edita esses arquivos; rebase depois de cada task |
| O espaço e as setas podem ir para o lugar errado com outro painel em foco | `AtalhosDoEditor` mais a conferência à mão em cada painel de hoje |
| `toolbarBackground` na janela do macOS 27 não foi conferido | A task do tema confere e, sem ele, usa o vidro escuro do sistema |
| Duas janelas do app mostram o mesmo projeto, cada uma com a sua pilha | Caso não suportado no nível A; a conferência usa uma janela |

Perguntas para o usuário na aprovação: qual tema o app usa ao abrir; se ⌘↩ serve para "Ouvir seção".

## Onde esta spec diverge da revisão R0

| Item | A R0 sugeria | Esta spec, pelas decisões |
|---|---|---|
| B3 | Preview sem versão e sem MIDI, mudando `Pipeline.swift` numa task da outra linha | O preview grava versão, como hoje; MIDI desligado e stems ligados só nos jobs do editor; `Pipeline.swift` não muda (E6) |
| M8 | Painel de propriedades só para leitura; a grade é a única edição | O inspector edita os campos que o plano já tem (E4) |
| B2 | Trava em `/Users/thiagosouza/remix-llm/.build/tmp/compilando.trava` | Trava em `/Users/thiagosouza/.remix-llm-compilando`, com `mkdir` (ver as notas do `tasks.md`) |
| I8 | O integrador atualiza o `design.md` da outra spec | Igual, e a tabela de inventário fica aqui (E11) |
