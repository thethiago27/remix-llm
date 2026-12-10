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

    /// Pós-processamento Smart Tempo (fase do tempo "1", dejitter e snap de BPM preservando `nCompassos()`).
    public struct SmartTempo: Sendable, Equatable {
        public let bpmOriginal: Double
        public let bpmAjustado: Double
        public let bpmSnapped: Bool
        public let deslocamentoTempos: Int
        public let confiancaDownbeat: Double
        public let iniciosCompasso: [Double]
    }

    /// Acumulador tonal multi-janela com vocabulário de 35 classes enarmônicas (inspirado em `KeyAnalyzer` / `KeyModel`).
    public struct KeyAccumulator: Sendable, Equatable {
        public struct Candidato: Sendable, Equatable {
            public let classe35: Int
            public let nome: String
            public let tonica: Int
            public let modo: String
            public let probabilidade: Double
        }

        public let janelasAcumuladas: Int
        public let estabilidade: Double
        public let indiceClasse35: Int
        public let tomEnarmonico: String
        public let candidatosRanqueados: [Candidato]
    }

    public var smartTempo: SmartTempo? {
        guard case .objeto(let st)? = objeto["smart_tempo"],
              let bpmOrig = st["bpm_original"]?.comoDoublePython,
              let bpmAj = st["bpm_ajustado"]?.comoDoublePython,
              case .booleano(let snapped)? = st["bpm_snapped"],
              let desl = st["deslocamento_tempos"]?.comoDoublePython,
              let conf = st["confianca_downbeat"]?.comoDoublePython,
              case .lista(let iniLista)? = st["inicios_compasso_s"] else { return nil }
        let inicios = iniLista.compactMap(\.comoDoublePython)
        guard inicios.count == iniLista.count, inicios.count >= 2 else { return nil }
        return SmartTempo(bpmOriginal: bpmOrig, bpmAjustado: bpmAj, bpmSnapped: snapped,
                          deslocamentoTempos: Int(desl), confiancaDownbeat: conf, iniciosCompasso: inicios)
    }

    public var keyAccumulator: KeyAccumulator? {
        guard case .objeto(let ka)? = objeto["key_accumulator"],
              let janelas = ka["janelas_acumuladas"]?.comoDoublePython,
              let estabilidade = ka["estabilidade"]?.comoDoublePython,
              let indice = ka["indice_classe_35"]?.comoDoublePython,
              case .texto(let nome)? = ka["tom_enarmonico"],
              case .lista(let lista)? = ka["candidatos_ranqueados"] else { return nil }
        let candidatos: [KeyAccumulator.Candidato] = lista.compactMap { item in
            guard case .objeto(let o) = item,
                  let c35 = o["classe_35"]?.comoDoublePython,
                  case .texto(let nm)? = o["nome"],
                  let ton = o["tonica"]?.comoDoublePython,
                  case .texto(let md)? = o["modo"],
                  let prob = o["probabilidade"]?.comoDoublePython else { return nil }
            return KeyAccumulator.Candidato(classe35: Int(c35), nome: nm, tonica: Int(ton), modo: md, probabilidade: prob)
        }
        return KeyAccumulator(janelasAcumuladas: Int(janelas), estabilidade: estabilidade,
                              indiceClasse35: Int(indice), tomEnarmonico: nome, candidatosRanqueados: candidatos)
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
