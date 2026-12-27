import Foundation

/// As ferramentas do chat do editor sobre uma cópia do plano: as de leitura do planejador v2 (análise, letra, skills, sons, lint e prévia) e duas
/// próprias, `editar_plano` e `mostrar_loops`. Uma sessão por mensagem do usuário; no fim, a cópia mudada vira uma proposta.
actor FerramentasDaConversa: ExecutorDeSessao {
    static let editarPlano = "editar_plano"
    static let mostrarLoops = "mostrar_loops"
    static let maximoDeLoopsMostrados = 12
    /// As ferramentas do v2 que servem ao chat. As que recebem o plano aqui usam a cópia da sessão.
    private static let doPlanejador: Set<String> = ["obter_schema_plano", "carregar_skill", FerramentasV2.buscarConhecimento, "inspecionar_analise",
                                                    FerramentasV2.lerLetra, FerramentasV2.buscarSons]

    nonisolated let declaracoes: [DeclaracaoDeFerramenta]
    nonisolated var terminou: Bool { false }
    private let ferramentas: FerramentasV2
    private let contexto: ContextoDaSessaoV2
    private let original: DocumentoDoPlano
    private let errosDaOriginal: Set<String>
    private let aoInformar: @Sendable (String) -> Void
    private var copia: DocumentoDoPlano
    private var mudancas: [String] = []
    private var ajustes: [String] = []
    private var avisos: [String] = []
    private(set) var loops: [String] = []
    private var estado = EstadoDaSessaoV2()
    private var consumo: ConsumoDoOrcamento

    init(plano: String, ferramentas: FerramentasV2, contexto: ContextoDaSessaoV2, orcamento: OrcamentoV2, aoInformar: @escaping @Sendable (String) -> Void) {
        self.ferramentas = ferramentas
        self.contexto = contexto
        self.aoInformar = aoInformar
        original = DocumentoDoPlano(texto: plano)
        copia = original
        errosDaOriginal = Set(Self.erros(plano, contexto).erros)
        // a sessão já conta as execuções; aqui só valem os limites próprios (skills, prévias e buscas de sons)
        var limites = orcamento
        limites.execucoesDeFerramenta = .max
        consumo = ConsumoDoOrcamento(limites: limites)
        declaracoes = Self.declarar(ferramentas, contexto)
    }

    func encerrarTrabalho() async {}

    /// A proposta, se o plano da cópia ficou diferente do que estava na tela.
    func proposta() -> PropostaDoEditor? {
        guard copia.formaCanonica != original.formaCanonica else { return nil }
        return PropostaDoEditor(base: PropostaDoEditor.impressao(original.texto), plano: copia.texto, mudancas: mudancas, avisos: ajustes + avisos,
                                secoesTocadas: PropostaDoEditor.secoesTocadas(de: original, para: copia))
    }

    func execute(_ chamada: ChamadaDeFuncao) async -> String {
        aoInformar(Self.etapa(chamada.nome))
        do {
            switch chamada.nome {
            case Self.editarPlano: return try editar(chamada.argumentos)
            case Self.mostrarLoops: return try mostrar(chamada.argumentos)
            case "lint_musical": return try await doV2(chamada, com: [("plano_json", .texto(copia.texto))])
            case "previa_secoes":
                var secoes = chamada.argumentos.campo("secoes") ?? .nulo
                // o modelo às vezes manda o número solto ou a lista de números
                if let numero = secoes.comoNumero { secoes = .texto(String(Int(numero))) }
                if case .lista(let itens) = secoes { secoes = .texto(itens.map { $0.comoNumero.map { String(Int($0)) } ?? reprDoValor($0) }.joined(separator: ",")) }
                return try await doV2(chamada, com: [("plano_json", .texto(copia.texto)), ("secoes", secoes)])
            case let nome where Self.doPlanejador.contains(nome): return try await doV2(chamada, com: nil)
            default: return Self.recusa("Ferramenta desconhecida: \(chamada.nome).")
            }
        } catch let erro as ErroDeEdicao {
            return Self.recusa(erro.errorDescription ?? "edição inválida")
        } catch is CancellationError {
            return Self.recusa("A conversa foi interrompida.")
        } catch {
            return Self.recusa(Pipeline.descrever(error))
        }
    }

    // MARK: editar_plano

    /// Aplica todas as operações ou nenhuma, e recusa o que criaria um erro de validação que o plano da tela não tinha.
    private func editar(_ argumentos: JSONValor) throws(ErroDeEdicao) -> String {
        var pedido = argumentos.campo("operacoes")
        if case .texto(let texto)? = pedido { pedido = try? LeitorJSON.ler(texto) }
        guard case .lista(let itens)? = pedido, !itens.isEmpty else { throw .valorInvalido("'operacoes' é uma lista com uma operação ou mais.") }
        var documento = copia
        var frases: [String] = [], perdas: [String] = []
        for (posicao, item) in itens.enumerated() {
            do throws(ErroDeEdicao) {
                let operacao = try OperacaoDoPlano.ler(item)
                let frase = operacao.descricao(em: documento) { contexto.retrato?.porID[$0]?.nome ?? $0 }
                let editado = try EdicaoDoPlano.aplicar([operacao], em: documento.texto)
                documento = DocumentoDoPlano(texto: editado.texto)
                frases.append(frase)
                perdas += editado.ajustes
            } catch {
                throw .valorInvalido("Operação \(posicao + 1) de \(itens.count): \(error.errorDescription ?? "inválida") Nada foi aplicado.")
            }
        }
        let (erros, avisosDoPlano) = Self.erros(documento.texto, contexto)
        let novos = erros.filter { !errosDaOriginal.contains($0) }
        guard novos.isEmpty else { throw .valorInvalido("O plano deixaria de ser válido; nada foi aplicado: \(novos.joined(separator: " | "))") }
        copia = documento
        mudancas += frases
        ajustes += perdas
        avisos = avisosDoPlano
        var saida = ObjetoJSON([("aplicado_na_copia", .textos(frases)), ("secoes", .lista(Self.resumo(documento)))])
        if !perdas.isEmpty { saida["saiu_do_plano"] = .textos(perdas) }
        if !avisosDoPlano.isEmpty { saida["avisos"] = .textos(avisosDoPlano) }
        if !erros.isEmpty { saida["erros_que_ja_existiam"] = .textos(erros) }
        return SaidaDaFerramenta.texto(.objeto(saida))
    }

    private static func erros(_ texto: String, _ contexto: ContextoDaSessaoV2) -> (erros: [String], avisos: [String]) {
        switch EditorDoPlano.verificar(texto, analise: contexto.analise, stems: contexto.stems, flags: contexto.flags, sons: contexto.contextoDeValidacaoDeSons) {
        case .jsonInvalido(let mensagem, _, _): ([mensagem], [])
        case .reprovado(let erros): (erros, [])
        case .aprovado(_, let avisos): ([], avisos)
        }
    }

    /// As seções com os números que as operações usam: os do plano depois de cada edição.
    static func resumo(_ documento: DocumentoDoPlano) -> [JSONValor] {
        documento.secoes.map { secao in
            var o = ObjetoJSON([("secao", .inteiro(Int64(secao.indice + 1))), ("nome", .texto(secao.nome)), ("compassos", .inteiro(Int64(secao.compassos)))])
            for chave in ["fonte", "vocal", "loops", "batidas", "instrumentos"] { o[chave] = secao.objeto[chave] }
            return .objeto(o)
        }
    }

    // MARK: mostrar_loops

    private func mostrar(_ argumentos: JSONValor) throws(ErroDeEdicao) -> String {
        guard case .lista(let itens)? = argumentos.campo("ids") else { throw .valorInvalido("'ids' é uma lista de IDs de buscar_sons.") }
        let ids = itens.compactMap { if case .texto(let id) = $0 { id } else { nil } }
        let recursos = ids.compactMap { contexto.retrato?.porID[$0] }
        let faltam = ids.filter { contexto.retrato?.porID[$0] == nil }
        guard !recursos.isEmpty else { throw .valorInvalido("Nenhum destes IDs está no catálogo; use os que buscar_sons devolve.") }
        for recurso in recursos where !loops.contains(recurso.id) && loops.count < Self.maximoDeLoopsMostrados { loops.append(recurso.id) }
        var saida = ObjetoJSON([("na_conversa", .textos(loops))])
        if !faltam.isEmpty { saida["fora_do_catalogo"] = .textos(faltam) }
        return SaidaDaFerramenta.texto(.objeto(saida))
    }

    // MARK: As do planejador

    private func doV2(_ chamada: ChamadaDeFuncao, com argumentos: [(String, JSONValor)]?) async throws -> String {
        // cópias locais: a sessão roda uma chamada por vez, então nada muda o estado no meio
        var (e, c) = (estado, consumo)
        defer { (estado, consumo) = (e, c) }
        let pedida = argumentos.map { ChamadaDeFuncao(id: chamada.id, nome: chamada.nome, argumentos: .objeto(ObjetoJSON($0))) } ?? chamada
        let resultado = try await ferramentas.executar(pedida, contexto: contexto, estado: &e, orcamento: &c)
        return resultado.aceita ? resultado.texto : Self.recusa(resultado.texto)
    }

    static func recusa(_ motivo: String) -> String {
        EscritorJSON.escrever(.objeto(ObjetoJSON([("error", .texto(motivo))])), indentacao: nil)
    }

    /// O que a tela mostra enquanto a ferramenta roda.
    private static func etapa(_ nome: String) -> String {
        switch nome {
        case editarPlano: "Montando a proposta…"
        case mostrarLoops, FerramentasV2.buscarSons: "Procurando loops…"
        case "previa_secoes": "Medindo uma prévia…"
        case "lint_musical": "Conferindo o arranjo…"
        case FerramentasV2.lerLetra: "Lendo a letra…"
        case "inspecionar_analise": "Lendo a análise da música…"
        default: "Consultando as técnicas de produção…"
        }
    }

    // MARK: Declarações

    private static func declarar(_ ferramentas: FerramentasV2, _ contexto: ContextoDaSessaoV2) -> [DeclaracaoDeFerramenta] {
        var lista = ferramentas.declaracoes(flags: contexto.flags, analise: contexto.analise).filter { doPlanejador.contains($0.nome) }
        lista.append(DeclaracaoDeFerramenta(
            nome: "lint_musical", descricao: "Confere a cópia do plano, com as suas edições, contra as regras de produção. Não muda nada.", parametros: nil))
        if ferramentas.motor != nil {
            lista.append(DeclaracaoDeFerramenta(
                nome: "previa_secoes",
                descricao: "Renderiza seções da cópia do plano (até \(OrcamentoV2.compassosPorPreviaMaximo) compassos) e devolve as métricas de cada uma. Só com necessidade de medir; você não ouve o áudio.",
                parametros: FerramentasV2.parametros([
                    ("secoes", ["type": "string", "description": "Os números das seções na cópia, separados por vírgula, como \"2,3\"."]),
                ], requeridos: ["secoes"])))
        }
        let formatos = OperacaoDoPlano.formatos.map { "\($0.op)(\($0.campos))" }.joined(separator: "; ")
        let inteiro: JSONValor = ["type": "integer"], numero: JSONValor = ["type": "number"], texto: JSONValor = ["type": "string"]
        let operacao: JSONValor = FerramentasV2.parametros([
            ("op", ["type": "string", "enum": .textos(OperacaoDoPlano.formatos.map(\.op))]),
            ("secao", ["type": "integer", "description": "O número da seção na cópia atual, a partir de 1."]),
            ("loop", ["type": "integer", "description": "A posição do loop na lista da seção, a partir de 1."]),
            ("batida", ["type": "integer", "description": "A posição da batida na lista da seção, a partir de 1."]),
            ("para_secao", inteiro), ("posicao", ["type": "integer", "description": "A posição na ordem das seções, a partir de 1."]),
            ("id", ["type": "string", "description": "Um ID de buscar_sons."]),
            ("papel", ["type": "string", "enum": .textos(PapelDoLoop.allCases.map(\.rawValue))]),
            ("volume", ["type": "number", "description": "1 é o original; de 0,2 a 1,5."]),
            ("entra", ["type": "integer", "description": "O primeiro compasso em que o loop toca, contado de 1 na seção."]),
            ("sai", ["type": "integer", "description": "O último compasso em que o loop toca."]),
            ("nome", texto), ("compassos", ["type": "integer", "description": "Múltiplo de 4, de 4 a 32."]),
            ("fonte", ["type": "string", "enum": .textos(contexto.analise.secoes.map(\.id))]),
            ("compasso", inteiro), ("tempo", numero),
            ("campo", ["type": "string", "enum": .textos(OperacaoDoPlano.camposDaSecaoNoChat.map(\.chave) + CampoDoPlano.allCases.map(\.rawValue))]),
            ("valor", ["type": "string", "description": "O valor em JSON, como \"124\", \"true\", \"normal\" ou \"[\\\"filtro_abrindo\\\"]\". Os formatos estão em obter_schema_plano."]),
            ("canal", ["type": "string", "enum": .textos(CanalDoMixer.allCases.map(\.rawValue))]),
        ], requeridos: ["op"])
        lista.append(DeclaracaoDeFerramenta(
            nome: editarPlano,
            descricao: "Edita a cópia do plano com operações, aplicadas em ordem, todas ou nenhuma. O usuário vê o resultado como proposta e decide se aplica. Os números de seção valem para a cópia no momento de cada operação. Operações: \(formatos).",
            parametros: FerramentasV2.parametros([("operacoes", ["type": "array", "items": operacao])], requeridos: ["operacoes"])))
        if contexto.sonsAtivos {
            lista.append(DeclaracaoDeFerramenta(
                nome: mostrarLoops,
                descricao: "Mostra sons do catálogo na conversa, com os botões Ouvir e Adicionar, para o usuário escolher. Até \(maximoDeLoopsMostrados) por mensagem.",
                parametros: FerramentasV2.parametros([
                    ("ids", ["type": "array", "items": ["type": "string"], "description": "Os IDs de buscar_sons, do melhor para o pior."]),
                ], requeridos: ["ids"])))
        }
        return lista
    }
}
