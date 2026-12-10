import Foundation
internal import RemixMotor

/// O `detalhes.json` do Modelo 8 (tarefa 30.5): tom com 3 candidatos e margem, afinação de referência, blocos de grade, força do grave por
/// tempo, frases e pausas da voz e o baixo com o segundo estimador. Não muda a análise v1.
public struct DetalhesDaAnalise: Sendable, Equatable {
    public struct Bloco: Sendable, Equatable {
        public let compassos: ClosedRange<Int>
        public let atrasoMs: Double
        public let contraste: Double
    }

    public struct Baixo: Sendable, Equatable {
        public let compasso: Int
        public let analise: Int
        public let alternativo: Int
        public let confianca: Double?
    }

    /// A harmonia de meio compasso por Viterbi (tarefa 47.3): o tom com o relativo desempatado e dois acordes por compasso (tônica -1 sem
    /// harmonia).
    public struct HarmoniaViterbi: Sendable, Equatable {
        public let tom: Tonalidade
        public let confianca: Double
        public let acordes: [Acorde]

        /// O nome do acorde de uma metade de compasso, como os da análise ("Am", "F"), e "-" sem harmonia.
        public func nome(_ metade: Int) -> String {
            guard metade >= 0, metade < acordes.count, acordes[metade].tonica >= 0 else { return "-" }
            return Notas.nomes[acordes[metade].tonica] + (acordes[metade].qualidade == .menor ? "m" : "")
        }
    }

    public let texto: String
    public let objeto: ObjetoJSON
    /// Nula nos detalhes de antes da 47.3 (o cache não guarda o campo) e quando o campo está mal formado: quem a usa de verdade é o motor, que
    /// confere o campo e recusa o mal formado com a F-HARMONIA-VITERBI ligada.
    public var harmoniaViterbi: HarmoniaViterbi? {
        guard case .objeto(let h)? = objeto["harmonia_viterbi"], case .objeto(let tom)? = h["tom"],
              let tonica = tom["tonica"]?.comoDoublePython, (0...11).contains(Int(tonica)), case .texto(let m)? = tom["modo"], let modo = Modo(rawValue: m),
              let confianca = tom["confianca"]?.comoDoublePython, case .lista(let lista)? = h["acordes_meio_compasso"] else { return nil }
        var acordes: [Acorde] = []
        for item in lista {
            guard case .objeto(let a) = item, let t = a["tonica"]?.comoDoublePython, case .texto(let q)? = a["qualidade"],
                  let qualidade = QualidadeDoAcorde(rawValue: q), (-1...11).contains(Int(t)) else { return nil }
            acordes.append(Acorde(tonica: Int(t), qualidade: qualidade))
        }
        return HarmoniaViterbi(tom: Tonalidade(tonica: Int(tonica), modo: modo), confianca: confianca, acordes: acordes)
    }
    public let margemDoTom: Double
    public let afinacaoCents: Double
    public let blocos: [Bloco]
    public let forcaDoGravePorTempo: [Double]
    public let baixo: [Baixo]

    public init(texto: String) throws {
        func erro(_ campo: String) -> ErroDoMotor { .interno("detalhes.json sem '\(campo)'.") }
        guard case .objeto(let o) = try LeitorJSON.ler(texto) else { throw erro("objeto") }
        guard case .objeto(let tom)? = o["tom"], let margem = tom["margem"]?.comoDoublePython else { throw erro("tom.margem") }
        guard let afinacao = o["afinacao_cents"]?.comoDoublePython else { throw erro("afinacao_cents") }
        guard case .objeto(let grade)? = o["grade"], case .lista(let blocos)? = grade["blocos"], case .lista(let forca)? = grade["forca_grave_por_tempo"] else {
            throw erro("grade")
        }
        guard case .lista(let baixo)? = o["baixo"] else { throw erro("baixo") }
        self.texto = texto
        objeto = o
        margemDoTom = margem
        afinacaoCents = afinacao
        self.blocos = try blocos.map { item in
            guard case .objeto(let b) = item, case .lista(let c)? = b["compassos"], c.count == 2, let de = c[0].comoDoublePython, let ate = c[1].comoDoublePython,
                  let atraso = b["atraso_ms"]?.comoDoublePython, let contraste = b["contraste"]?.comoDoublePython else { throw erro("grade.blocos") }
            return Bloco(compassos: Int(de)...Int(ate), atrasoMs: atraso, contraste: contraste)
        }
        forcaDoGravePorTempo = forca.compactMap(\.comoDoublePython)
        self.baixo = try baixo.map { item in
            guard case .objeto(let b) = item, let k = b["compasso"]?.comoDoublePython, let a = b["analise"]?.comoDoublePython,
                  let alt = b["alternativo"]?.comoDoublePython else { throw erro("baixo") }
            return Baixo(compasso: Int(k), analise: Int(a), alternativo: Int(alt), confianca: b["confianca"]?.comoDoublePython)
        }
    }
}

extension MotorNativo {
    /// `rm_detalhar_analise`: os detalhes da análise `analise` desta mesma entrada.
    public func detalharAnalise(_ entrada: EntradaDaAnalise, analise: Analise,
                                progresso: @escaping @Sendable (Progresso) -> Void = { _ in }) async throws -> DetalhesDaAnalise {
        let analiseJSON = EscritorJSON.escrever(analise.paraDict(), indentacao: nil)
        return try await noMotor(progresso: progresso) { job in
            var saida: OpaquePointer?
            var erro: OpaquePointer?
            let status = withExtendedLifetime(entrada) {
                var e = entrada.paraC
                return rm_detalhar_analise(motor.ponteiro, job, &e, analiseJSON, &saida, &erro)
            }
            let texto = consumirTexto(saida)
            try verificar(status, erro: erro)
            return try DetalhesDaAnalise(texto: texto)
        }
    }
}
