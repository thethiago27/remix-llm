import CryptoKit
import Foundation

// Tarefas 39.3 e 39.4 (Componente 11, D25, Requisitos 39.1 a 39.5, 53.4 e 53.5): as ferramentas do planejador v2. Rodam no app, sem rede (salvo o
// render no motor), com argumentos conferidos contra um enum ou um formato fechado: um argumento fora do formato volta como mensagem com o formato
// esperado, nunca como erro para o loop. Só `registrar_plano` muda o plano registrado. As saídas são JSON em pt-BR, com a unidade no nome do campo
// e identificadores de seção e de prévia no lugar de caminhos de arquivo.

/// O que uma sessão do v2 sabe da música e do job, e não muda durante ela.
public struct ContextoDaSessaoV2: Sendable {
    public let analise: Analise
    public let detalhes: DetalhesDaAnalise?
    public let stems: Set<String>?
    public let flags: Set<FlagDoMotor.ID>
    public let limiares: Limiares
    /// Retrato imutável do Catálogo de Sons durante o job (`F-SONS-DO-CATALOGO`, Requisito 5.2).
    public let retrato: RetratoDoCatalogo?
    /// Índice SQLite usado só para persistir/reusar Perfis Harmônicos sob demanda.
    public let indiceDeCatalogo: IndiceDoCatalogo?
    /// Trava de Sons da versão (quando renderizando/editando versão travada).
    public let travaDeSons: TravaDeSons?
    /// Acordes por seção já transpostos (e de Viterbi quando aplicável, Requisitos 6.5, 6.6).
    public let acordesTranspostos: [String: [Acorde]]

    public init(analise: Analise, detalhes: DetalhesDaAnalise?, stems: Set<String>?, flags: Set<FlagDoMotor.ID>, limiares: Limiares,
                retrato: RetratoDoCatalogo? = nil, indiceDeCatalogo: IndiceDoCatalogo? = nil, travaDeSons: TravaDeSons? = nil,
                acordesTranspostos: [String: [Acorde]]? = nil) {
        self.analise = analise
        self.detalhes = detalhes
        self.stems = stems
        self.flags = flags
        self.limiares = limiares
        self.retrato = retrato
        self.indiceDeCatalogo = indiceDeCatalogo
        self.travaDeSons = travaDeSons
        self.acordesTranspostos = acordesTranspostos ?? PerfilHarmonico.acordesPorSecao(
            analise: analise, detalhes: detalhes, transporSemitons: 0
        )
    }

    public var sonsAtivos: Bool {
        flags.contains(LimitesDoPlano.flagDosSons) && (retrato.map { !$0.recursos.isEmpty } ?? false)
    }

    public var contextoDeValidacaoDeSons: ContextoDeValidacaoDeSons? {
        guard flags.contains(LimitesDoPlano.flagDosSons), let retrato else { return nil }
        return ContextoDeValidacaoDeSons(retrato: retrato, trava: travaDeSons)
    }
}

/// O que uma ferramenta devolve ao LLM: sempre um texto (JSON ou mensagem); `aceita` é falso numa recusa; `audio` só em `ouvir_previa`.
public struct ResultadoDeFerramenta: Sendable, Equatable {
    public let texto: String
    public let aceita: Bool
    public let audio: TrechoParaLLM?

    public init(texto: String, aceita: Bool, audio: TrechoParaLLM? = nil) {
        self.texto = texto
        self.aceita = aceita
        self.audio = audio
    }

    static func recusa(_ texto: String) -> ResultadoDeFerramenta { ResultadoDeFerramenta(texto: texto, aceita: false) }
}

/// O estado de uma sessão do v2: os planos registrados (só os válidos), a verificação de cada um, as skills carregadas e as linhas do registro.
public struct EstadoDaSessaoV2: Sendable {
    /// Um `registrar_plano` aceito.
    public struct Registro: Sendable, Equatable {
        /// A ordem do registro na sessão, de 1.
        public let numero: Int
        public let plano: JSONValor
        public let lint: [AchadoDoLint]
        /// A última verificação deste plano (`verificar_plano`), se houve.
        public internal(set) var verificacao: RelatorioDoVerificador?

        public var fortes: Int { lint.filter { $0.severidade == .forte }.count }
        public var verificadoEAprovado: Bool { verificacao?.aprovado == true }

        /// A impressão digital dos achados: os do lint e, se houve, os portões da verificação (Componente 11, critério 3).
        public var impressaoDigital: String {
            let doLint = lint.map { "\($0.regra)|\($0.severidade.rawValue)|\($0.secoes.map(String.init).joined(separator: ","))" }
            let daVerificacao = (verificacao?.portoes ?? []).map { "\($0.id)|\($0.reprova ? "reprovado" : "aviso")|\($0.secoes.map(String.init).joined(separator: ","))" }
            return doLint.joined(separator: ";") + "||" + daVerificacao.joined(separator: ";")
        }
    }

    public private(set) var registros: [Registro] = []
    /// Os erros do último `registrar_plano` recusado (para o `PlanoInvalido` quando nenhum plano válido foi registrado).
    public internal(set) var ultimosErros: [String] = []
    /// As skills usadas na sessão (nome, versão e hash), na ordem: o `fluxo-do-produtor`, que vai na instrução de sistema, e as carregadas.
    public internal(set) var skillsUsadas: [SkillRegistrada] = []
    /// Os itens já carregados (`nome` ou `nome/referência`), para não carregar de novo.
    var itensCarregados: Set<String> = []
    /// As linhas de `sessao-llm.jsonl`, na ordem.
    public internal(set) var linhas: [JSONValor] = []
    /// As prévias da sessão, por id (`P1`, `P2`...).
    public internal(set) var previas: [String: PreviaDaSessao] = [:]
    /// O áudio experimental foi desligado nesta sessão (Error Scenario 19), e o motivo.
    public internal(set) var audioDesligado = false
    public internal(set) var motivoDoAudioDesligado: String?
    /// Os vereditos do modelo sobre trechos de áudio: vai para o registro e o Diagnóstico, e nenhuma decisão o lê (Propriedade 36).
    public internal(set) var vereditosDeAudio: [VereditoDeAudio] = []
    /// Cache de snapshot do último plano registrado (`SnapshotCache` / `ResourceDelta`).
    public internal(set) var cacheDeSnapshot = CacheDeSnapshot()
    /// Auditoria de leituras vs. mutações (`ReadBackDetector` / `CoEmitMutationGuard`).
    public internal(set) var detectorDeLeitura = DetectorDeLeituraSemAvanco()
    /// Registro auditável do conteúdo efetivamente carregado na sessão (`LoadedContentLog`).
    public internal(set) var conteudoCarregado = RegistroDeConteudoCarregado()
    /// Tira a chave de um texto antes de ele ir ao registro (o planejador põe; sem ele, o texto vai como está). Roda antes de cortar o texto,
    /// para um pedaço da chave nunca sobrar no fim de um corte.
    var sanitizador: (@Sendable (String) -> String)?

    func limpar(_ texto: String) -> String { sanitizador.map { $0(texto) } ?? texto }

    public init() {}

    mutating func registrar(_ plano: JSONValor, lint: [AchadoDoLint]) -> Registro {
        let registro = Registro(numero: registros.count + 1, plano: plano, lint: lint, verificacao: nil)
        registros.append(registro)
        ultimosErros = []
        return registro
    }

    mutating func anotarVerificacao(_ relatorio: RelatorioDoVerificador) {
        guard !registros.isEmpty else { return }
        registros[registros.count - 1].verificacao = relatorio
    }

    /// O critério 2: o último plano registrado é válido e a última verificação dele passou nos portões.
    public var ultimoRegistroValidoEVerificado: Bool { registros.last?.verificadoEAprovado ?? false }

    /// O critério 3: os dois últimos registros têm a mesma impressão digital.
    public var semProgresso: Bool {
        guard registros.count >= 2 else { return false }
        return registros[registros.count - 1].impressaoDigital == registros[registros.count - 2].impressaoDigital
    }

    /// O melhor plano da sessão: entre os que passaram na verificação, o de menos achados fortes do lint, e no empate o mais recente; sem
    /// verificação aprovada, o último plano válido.
    public func melhorPlano() -> Registro? {
        let aprovados = registros.filter(\.verificadoEAprovado)
        if let melhor = aprovados.min(by: { ($0.fortes, -$0.numero) < ($1.fortes, -$1.numero) }) { return melhor }
        return registros.last
    }

    /// O SHA-256 (12 dígitos) do último plano registrado, que cada linha de ferramenta guarda para mostrar quem mudou o plano.
    public var impressaoDoPlanoRegistrado: String? { registros.last.map { FerramentasV2.resumoDoPlano($0.plano) } }

    mutating func anotarSkill(_ skill: Skill, item: String) {
        itensCarregados.insert(item)
        if !skillsUsadas.contains(where: { $0.nome == skill.id }) {
            skillsUsadas.append(SkillRegistrada(nome: skill.id, versao: skill.versao, hash: skill.sha256))
        }
    }

    mutating func anotar(_ linha: JSONValor) { linhas.append(linha) }

    mutating func desligarAudio(motivo: String) {
        audioDesligado = true
        motivoDoAudioDesligado = motivo
    }

    mutating func anotarVeredito(_ veredito: VereditoDeAudio) { vereditosDeAudio.append(veredito) }

    mutating func anotarSkillDaInstrucao(_ skill: Skill) {
        if !skillsUsadas.contains(where: { $0.nome == skill.id }) { skillsUsadas.insert(SkillRegistrada(nome: skill.id, versao: skill.versao, hash: skill.sha256), at: 0) }
    }

    /// O `sessao-llm.jsonl`: uma linha JSON por turno do modelo e por ferramenta.
    public var jsonl: String { linhas.map { EscritorJSON.escrever($0, indentacao: nil) }.joined(separator: "\n") + (linhas.isEmpty ? "" : "\n") }
}

/// Um veredito do modelo sobre um trecho de áudio: o texto do turno seguinte a um `ouvir_previa`.
public struct VereditoDeAudio: Sendable, Equatable {
    public let idDaChamada: String
    public let texto: String

    public init(idDaChamada: String, texto: String) {
        self.idDaChamada = idDaChamada
        self.texto = texto
    }
}

public struct FerramentasV2: Sendable {
    public static let nomesLocais = ["obter_schema_plano", "carregar_skill", "inspecionar_analise", "lint_musical", "registrar_plano"]
    public static let buscarConhecimento = "buscar_conhecimento"
    /// A ferramenta da letra (feature da Letra, 7.1); só aparece quando há Letra Alinhada no job.
    public static let lerLetra = "ler_letra"
    /// A ferramenta do Catálogo de Sons (`F-SONS-DO-CATALOGO`, Requisito 8.1); só aparece com flag e retrato não vazio.
    public static let buscarSons = "buscar_sons"

    public let skills: CatalogoDeSkills
    /// O motor das prévias e da verificação; sem ele, só as ferramentas locais.
    public let motor: (any MotorDasFerramentasV2)?
    /// Ajustes ▸ Qualidade: o áudio experimental (desligado por padrão, D26). Ligado, `ouvir_previa` entra nas declarações.
    public private(set) var audioExperimental: Bool
    /// Bloqueia chamadas de leitura repetidas com argumentos idênticos sem mutação intermediária (`ReadBackDetector`).
    public let bloquearLeituraDuplicada: Bool
    /// Serviço RAG híbrido on-device (SQLite3 FTS5 + Accelerate vDSP); presente, expõe `buscar_conhecimento`.
    public let rag: ServicoRAGLocal?
    /// A Letra Alinhada do job (feature da Letra); presente, expõe `ler_letra`. Nil mantém as declarações byte a byte iguais (Property 10).
    public let letra: LetraAlinhada?
    /// Retrato do Catálogo de Sons (presente só quando `F-SONS-DO-CATALOGO` está ligada e o índice tem recursos; Property 14).
    public let retratoDeSons: RetratoDoCatalogo?
    /// O índice do Catálogo de Sons, onde `buscar_sons` guarda o Perfil Harmônico de cada loop: sem ele, cada busca decodifica tudo de novo.
    public let indiceDeSons: IndiceDoCatalogo?

    public init(motor: (any MotorDasFerramentasV2)? = nil, skills: CatalogoDeSkills, audioExperimental: Bool = false,
                bloquearLeituraDuplicada: Bool = false, rag: ServicoRAGLocal? = nil, letra: LetraAlinhada? = nil,
                retratoDeSons: RetratoDoCatalogo? = nil, indiceDeSons: IndiceDoCatalogo? = nil) {
        self.motor = motor
        self.skills = skills
        self.audioExperimental = audioExperimental
        self.bloquearLeituraDuplicada = bloquearLeituraDuplicada
        self.rag = rag
        self.letra = letra
        self.retratoDeSons = retratoDeSons
        self.indiceDeSons = indiceDeSons
    }

    /// O contexto de uma sessão destas ferramentas. O Catálogo de Sons vai inteiro (retrato e índice) quando a flag dele está ligada.
    func contextoDaSessao(analise: Analise, detalhes: DetalhesDaAnalise?, stems: Set<String>?, flags: Set<FlagDoMotor.ID>,
                          limiares: Limiares) -> ContextoDaSessaoV2 {
        let comSons = flags.contains(LimitesDoPlano.flagDosSons)
        return ContextoDaSessaoV2(analise: analise, detalhes: detalhes, stems: stems, flags: flags, limiares: limiares,
                                  retrato: comSons ? retratoDeSons : nil, indiceDeCatalogo: comSons ? indiceDeSons : nil)
    }

    /// As mesmas ferramentas sem o áudio experimental. É uma cópia inteira: o resto (letra, RAG, Catálogo de Sons) segue junto.
    func semAudioExperimental() -> FerramentasV2 {
        var copia = self
        copia.audioExperimental = false
        return copia
    }

    /// As declarações das ferramentas, com os enums do catálogo e da análise. `flags` muda a descrição do formato 2; `ouvir_previa` só aparece com
    /// o áudio experimental ligado e não desligado na sessão.
    public func declaracoes(flags: Set<FlagDoMotor.ID>, analise: Analise, estado: EstadoDaSessaoV2 = EstadoDaSessaoV2()) -> [DeclaracaoDeFerramenta] {
        declaracoesLocais(flags: flags, analise: analise) + declaracoesDoMotor(audio: audioLigado(estado))
    }

    /// Executa uma chamada: confere o orçamento de execuções (a recusa conta como execução), o nome, os argumentos e o orçamento próprio da
    /// ferramenta, e grava a linha do registro. Só lança `CancellationError`.
    public func executar(_ chamada: ChamadaDeFuncao, contexto: ContextoDaSessaoV2, estado: inout EstadoDaSessaoV2,
                         orcamento: inout ConsumoDoOrcamento) async throws -> ResultadoDeFerramenta {
        try Task.checkCancellation()
        let inicio = ContinuousClock.now
        let resultado: ResultadoDeFerramenta
        if !orcamento.contarExecucao() {
            resultado = .recusa(orcamento.motivoDaRecusaDeExecucao)
        } else if bloquearLeituraDuplicada, estado.detectorDeLeitura.ehLeituraDuplicada(nome: chamada.nome, argumentos: chamada.argumentos) {
            resultado = .recusa("Esta leitura idêntica (\(chamada.nome)) já está no histórico desde o último plano; use o resultado anterior ou avance com registrar_plano.")
        } else {
            resultado = try await despachar(chamada, contexto: contexto, estado: &estado, orcamento: &orcamento)
            estado.detectorDeLeitura.registrar(nome: chamada.nome, argumentos: chamada.argumentos, aceita: resultado.aceita)
            if resultado.aceita {
                Self.anotarConteudoCarregado(chamada, estado: &estado)
            }
        }
        let duracao = inicio.duration(to: .now)
        estado.anotar(Self.linhaDaFerramenta(chamada, resultado, orcamento: orcamento, estado: estado, duracao: duracao))
        return resultado
    }

    func despachar(_ chamada: ChamadaDeFuncao, contexto: ContextoDaSessaoV2, estado: inout EstadoDaSessaoV2,
                   orcamento: inout ConsumoDoOrcamento) async throws -> ResultadoDeFerramenta {
        switch chamada.nome {
        case "obter_schema_plano": obterSchemaPlano(chamada.argumentos, contexto)
        case "carregar_skill": carregarSkill(chamada.argumentos, estado: &estado, orcamento: &orcamento)
        case Self.buscarConhecimento: await buscarConhecimento(chamada.argumentos, estado: estado)
        case "inspecionar_analise": inspecionarAnalise(chamada.argumentos, contexto)
        case Self.lerLetra: lerLetraDaFerramenta(chamada.argumentos, contexto)
        case Self.buscarSons: buscarSonsDaFerramenta(chamada.argumentos, contexto, estado: estado, orcamento: &orcamento)
        case "lint_musical": lintMusicalDaFerramenta(chamada.argumentos, contexto)
        case "registrar_plano": registrarPlano(chamada.argumentos, contexto, estado: &estado)
        case "previa_secoes": try await previaSecoes(chamada.argumentos, contexto, estado: &estado, orcamento: &orcamento)
        case "verificar_plano": try await verificarPlano(chamada.argumentos, contexto, estado: &estado, orcamento: &orcamento)
        case Self.ouvirPrevia: try await ouvirPrevia(chamada.argumentos, estado: &estado, orcamento: &orcamento)
        default: .recusa(Self.mensagemDeFerramentaDesconhecida(chamada.nome, disponiveis: nomesDisponiveis(estado)))
        }
    }

    // MARK: Registro

    private static func anotarConteudoCarregado(_ chamada: ChamadaDeFuncao, estado: inout EstadoDaSessaoV2) {
        switch chamada.nome {
        case "carregar_skill":
            if case .texto(let nome)? = chamada.argumentos.campo("nome") {
                if case .texto(let ref)? = chamada.argumentos.campo("referencia") {
                    estado.conteudoCarregado.anotar(.init(tipo: .referencia, nome: nome, detalhe: ref))
                } else {
                    estado.conteudoCarregado.anotar(.init(tipo: .skill, nome: nome))
                }
            }
        case Self.buscarConhecimento:
            if case .texto(let consulta)? = chamada.argumentos.campo("consulta") {
                let tipo: String? = if case .texto(let t)? = chamada.argumentos.campo("tipo") { t } else { nil }
                estado.conteudoCarregado.anotar(.init(tipo: .conhecimento, nome: Self.cortar(consulta, 80), detalhe: tipo))
            }
        case "inspecionar_analise":
            if case .texto(let aspecto)? = chamada.argumentos.campo("aspecto") {
                estado.conteudoCarregado.anotar(.init(tipo: .analise, nome: aspecto))
            }
        case Self.lerLetra:
            let secoes: String = if case .lista(let itens)? = chamada.argumentos.campo("secoes") {
                itens.compactMap { if case .texto(let s) = $0 { s } else { nil } }.joined(separator: ",")
            } else { "todas" }
            estado.conteudoCarregado.anotar(.init(tipo: .letra, nome: secoes.isEmpty ? "todas" : secoes))
        case "previa_secoes":
            if case .texto(let secoes)? = chamada.argumentos.campo("secoes") {
                estado.conteudoCarregado.anotar(.init(tipo: .previa, nome: secoes))
            }
        default:
            break
        }
    }

    /// O SHA-256 (12 dígitos) do JSON compacto do plano.
    static func resumoDoPlano(_ plano: JSONValor) -> String {
        SHA256.hash(data: Data(EscritorJSON.escrever(plano, indentacao: nil).utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    /// O argumento resumido: `plano_json` vira o tamanho e o SHA-256 do plano; o resto vai como veio, sem a chave e cortado.
    static func resumoDoArgumento(_ argumentos: JSONValor, limpar: (String) -> String) -> JSONValor {
        guard case .objeto(let o) = argumentos else { return .texto(Self.cortar(limpar(EscritorJSON.escrever(argumentos, indentacao: nil)))) }
        var saida = ObjetoJSON()
        for (chave, valor) in o.pares {
            if chave == "plano_json" || chave == "plano" {
                let texto: String = if case .texto(let t) = valor { t } else { EscritorJSON.escrever(valor, indentacao: nil) }
                let plano = try? LeitorJSON.ler(texto)
                saida[limpar(chave)] = .texto("plano de \(texto.count) caracteres, sha256 \(plano.map(Self.resumoDoPlano) ?? "-")")
            } else {
                saida[limpar(chave)] = .texto(Self.cortar(limpar(EscritorJSON.escrever(valor, indentacao: nil))))
            }
        }
        return .objeto(saida)
    }

    static func cortar(_ texto: String, _ limite: Int = 240) -> String {
        texto.count <= limite ? texto : String(texto.prefix(limite)) + "… (\(texto.count) caracteres)"
    }

    static func linhaDaFerramenta(_ chamada: ChamadaDeFuncao, _ resultado: ResultadoDeFerramenta, orcamento: ConsumoDoOrcamento,
                                  estado: EstadoDaSessaoV2, duracao: Duration) -> JSONValor {
        .objeto(ObjetoJSON([
            ("tipo", "ferramenta"), ("numero", .inteiro(Int64(orcamento.execucoesDeFerramenta))), ("nome", .texto(estado.limpar(chamada.nome))),
            ("call_id", .texto(estado.limpar(chamada.id))), ("argumento", resumoDoArgumento(chamada.argumentos, limpar: estado.limpar)),
            ("aceita", .booleano(resultado.aceita)), ("resultado", .texto(cortar(estado.limpar(resultado.texto)))),
            ("audio", resultado.audio.map { .texto("\($0.mime), \($0.taxa) Hz, \($0.canais) canal, \(TextoDoLint.numero($0.duracaoS)) s, \($0.dados.count) bytes") } ?? .nulo),
            ("plano_registrado", estado.impressaoDoPlanoRegistrado.map(JSONValor.texto) ?? .nulo),
            ("consumo", orcamento.paraDict()), ("tempo_ms", .inteiro(Int64(duracao.components.seconds * 1000 + duracao.components.attoseconds / 1_000_000_000_000_000))),
        ]))
    }
}

/// Os argumentos de uma chamada, conferidos contra um formato fechado: as chaves aceitas, os tipos e os enums. Cada conferência que falha
/// devolve a mensagem com o formato esperado.
struct Argumentos {
    let ferramenta: String
    let formato: String
    let objeto: ObjetoJSON

    /// `chaves` são as aceitas; `plano` é aceito como sinônimo de `plano_json`.
    static func ler(_ valor: JSONValor, ferramenta: String, chaves: [String], formato: String) -> Result<Argumentos, MensagemDeRecusa> {
        let objeto: ObjetoJSON
        switch valor {
        case .objeto(let o): objeto = o
        case .nulo: objeto = ObjetoJSON()
        default: return .failure(MensagemDeRecusa("ERRO: os argumentos de \(ferramenta) são um objeto JSON. Formato: \(formato)."))
        }
        var normalizado = ObjetoJSON()
        for (chave, v) in objeto.pares {
            let nome = chave == "plano" && chaves.contains("plano_json") ? "plano_json" : chave
            guard chaves.contains(nome) else {
                let aceitas = chaves.isEmpty ? "nenhum argumento" : chaves.joined(separator: ", ")
                return .failure(MensagemDeRecusa("ERRO: \(ferramenta) não aceita '\(chave)' (aceita \(aceitas)). Formato: \(formato)."))
            }
            normalizado[nome] = v
        }
        return .success(Argumentos(ferramenta: ferramenta, formato: formato, objeto: normalizado))
    }

    func recusa(_ motivo: String) -> MensagemDeRecusa { MensagemDeRecusa("ERRO: \(motivo) Formato: \(formato).") }

    /// O plano de `plano_json`: um texto com JSON, ou o objeto direto (como no clássico).
    func plano() -> Result<JSONValor, MensagemDeRecusa> {
        switch objeto["plano_json"] {
        case nil, .nulo?: return .failure(recusa("falta 'plano_json'."))
        case .texto(let t)?:
            do { return .success(try LeitorJSON.ler(t)) } catch {
                return .failure(MensagemDeRecusa("ERRO: JSON malformado em plano_json: \(error.motivo) (linha \(error.linha), coluna \(error.coluna))."))
            }
        case .objeto?: return .success(objeto["plano_json"] ?? .nulo)
        default: return .failure(recusa("'plano_json' é um texto com o JSON do plano."))
        }
    }
}

struct MensagemDeRecusa: Error {
    let texto: String
    init(_ texto: String) { self.texto = texto }
}

extension JSONValor {
    /// O valor de uma chave de um objeto (`nil` fora de objeto). Os testes têm um `subscript` próprio; este nome não colide com ele.
    func campo(_ chave: String) -> JSONValor? { if case .objeto(let o) = self { o[chave] } else { nil } }
}

/// As saídas em JSON das ferramentas: números com até 2 casas (3 na margem e no r do tom, que ficam abaixo de 0,01), `null` no lugar de NaN e
/// infinito, e o JSON compacto.
enum SaidaDaFerramenta {
    static let chavesComTresCasas: Set<String> = ["margem", "r"]

    static func arredondar(_ valor: JSONValor, casas: Int = 2) -> JSONValor {
        switch valor {
        case .real(let x):
            guard x.isFinite else { return .nulo }
            let fator = pow(10.0, Double(casas))
            return .real((x * fator).rounded() / fator)
        case .lista(let itens): return .lista(itens.map { arredondar($0, casas: casas) })
        case .objeto(let o): return .objeto(ObjetoJSON(o.pares.map { ($0.chave, arredondar($0.valor, casas: chavesComTresCasas.contains($0.chave) ? 3 : casas)) }))
        default: return valor
        }
    }

    static func texto(_ valor: JSONValor) -> String { EscritorJSON.escrever(arredondar(valor), indentacao: nil) }

    static func numero(_ x: Double, casas: Int = 2) -> JSONValor { arredondar(.real(x), casas: casas) }
}
