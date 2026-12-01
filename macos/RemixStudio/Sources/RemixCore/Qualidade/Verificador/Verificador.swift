import Foundation

// Tarefa 33.6 (Componente 12, Algoritmo 10, Modelo 11, Requisitos 2.4, 42.1 e 42.2): os portões do verificador pós-render. É uma função pura
// sobre as métricas v2 do render, o resumo do master e o plano renderizado, com os limiares do limiares.json. Os portões duros reprovam sempre;
// os suaves reprovam e pedem reparo. Um portão cujo limiar está "a validar" só avisa: entra no relatório, mas não reprova o render nem conta na
// dívida (B1 da revisão do fecho da R5), e é o caso de todos os portões suaves até a escuta da 31.5. A dívida soma, nos portões suaves que
// reprovaram, a violação normalizada pelo limiar; o laço de reparo (33.7) só aceita uma rodada que a diminui.

/// O que o verificador precisa saber do master além das métricas v2: o tamanho e se alguma amostra é NaN ou infinita.
public struct SinalDoMaster: Sendable, Equatable {
    public let canais: Int
    public let amostras: Int
    public let finito: Bool

    public init(canais: Int, amostras: Int, finito: Bool) {
        self.canais = canais
        self.amostras = amostras
        self.finito = finito
    }

    /// Varre as amostras do master uma vez.
    public init(_ audio: AudioNativo) {
        var finito = true
        for canal in 0..<audio.canais where finito { finito = audio.comCanal(canal) { $0.allSatisfy(\.isFinite) } }
        self.init(canais: audio.canais, amostras: audio.amostras, finito: finito)
    }
}

/// Um portão que reprovou ou avisou, como no Modelo 11.
public struct PortaoDoVerificador: Sendable, Equatable {
    public enum Tipo: String, Sendable { case duro, suave }

    public let id: String
    public let tipo: Tipo
    /// As seções do plano renderizado, contadas de 1, como nas mensagens do validador; vazia nos portões do master inteiro.
    public let secoes: [Int]
    /// O valor medido (no V-COMPRIMENTO, o número de amostras do master).
    public let valor: Double?
    /// O id do limiar em limiares.json, e o valor com que o portão comparou (no V-COMPRIMENTO, as amostras esperadas).
    public let limiar: String?
    public let valorDoLimiar: Double?
    /// Falso quando o limiar está "a validar": o portão só avisa.
    public let reprova: Bool
    /// A violação normalizada pelo limiar: (valor − limiar) / |limiar| nos portões de máximo e (limiar − valor) / |limiar| nos de mínimo; 0 nos duros.
    public let excesso: Double
}

/// Um reparo que virou versão do plano: o portão e a edição em caminho JSON ("/secoes/2/fx: -sirene"), como no Modelo 11 (tarefa 33.7).
public struct ReparoAplicado: Codable, Hashable, Sendable {
    public let portao: String
    public let edicao: String

    public init(portao: String, edicao: String) {
        self.portao = portao
        self.edicao = edicao
    }
}

/// O relatório do verificador (Modelo 11).
public struct RelatorioDoVerificador: Sendable, Equatable {
    public var portoes: [PortaoDoVerificador]
    public var rodadasDeReparo = 0
    public var reparosAplicados: [ReparoAplicado] = []

    public init(portoes: [PortaoDoVerificador]) { self.portoes = portoes }

    /// Verdadeiro se e somente se nenhum portão reprovou (os avisos não contam).
    public var aprovado: Bool { !portoes.contains(where: \.reprova) }
    public var temPortaoDuroReprovado: Bool { portoes.contains { $0.tipo == .duro && $0.reprova } }
    public var primeiroPortaoDuroReprovado: PortaoDoVerificador? { portoes.first { $0.tipo == .duro && $0.reprova } }
    /// A soma dos excessos dos portões suaves que reprovaram.
    public var divida: Double { portoes.filter { $0.tipo == .suave && $0.reprova }.reduce(0) { $0 + $1.excesso } }

    public func paraDict() -> JSONValor {
        func numero(_ x: Double?) -> JSONValor { x.map { $0.isFinite ? .real($0) : .nulo } ?? .nulo }
        let lista: [JSONValor] = portoes.map { p in
            .objeto(ObjetoJSON([
                ("id", .texto(p.id)), ("tipo", .texto(p.tipo.rawValue)), ("secoes", .lista(p.secoes.map { .inteiro(Int64($0)) })),
                ("valor", numero(p.valor)), ("limiar", p.limiar.map(JSONValor.texto) ?? .nulo), ("valor_do_limiar", numero(p.valorDoLimiar)),
                ("situacao", .texto(p.reprova ? "reprovado" : "aviso")),
            ]))
        }
        let reparos: [JSONValor] = reparosAplicados.map { .objeto(ObjetoJSON([("portao", .texto($0.portao)), ("edicao", .texto($0.edicao))])) }
        return .objeto(ObjetoJSON([
            ("aprovado", .booleano(aprovado)), ("divida", .real(divida)), ("portoes", .lista(lista)),
            ("rodadas_de_reparo", .inteiro(Int64(rodadasDeReparo))), ("reparos_aplicados", .lista(reparos)),
        ]))
    }

    /// Lê o `verificador.json` que o pipeline grava ao lado do render (o `paraDict`), para o painel Diagnóstico. O excesso de cada portão não
    /// vai ao arquivo: o lido tem excesso 0 e a dívida do arquivo fica em `dividaGravada`.
    public init(json: JSONValor) throws {
        guard case .objeto(let o) = json, case .lista(let itens)? = o["portoes"] else { throw ErroDeModelo("verificador.json sem 'portoes'.") }
        portoes = try itens.map { item in
            guard case .objeto(let p) = item, case .texto(let id)? = p["id"], case .texto(let tipo)? = p["tipo"], let tipoLido = PortaoDoVerificador.Tipo(rawValue: tipo),
                  case .lista(let secoes)? = p["secoes"], case .texto(let situacao)? = p["situacao"] else { throw ErroDeModelo("verificador.json: portão incompleto.") }
            var limiar: String?
            if case .texto(let t)? = p["limiar"] { limiar = t }
            return PortaoDoVerificador(id: id, tipo: tipoLido, secoes: secoes.compactMap { $0.comoDoublePython.map { Int($0) } }, valor: p["valor"]?.comoDoublePython,
                                       limiar: limiar, valorDoLimiar: p["valor_do_limiar"]?.comoDoublePython, reprova: situacao == "reprovado", excesso: 0)
        }
        rodadasDeReparo = Int(o["rodadas_de_reparo"]?.comoDoublePython ?? 0)
        if case .lista(let lidos)? = o["reparos_aplicados"] {
            reparosAplicados = lidos.compactMap { item in
                guard case .objeto(let r) = item, case .texto(let portao)? = r["portao"], case .texto(let edicao)? = r["edicao"] else { return nil }
                return ReparoAplicado(portao: portao, edicao: edicao)
            }
        }
        dividaGravada = o["divida"]?.comoDoublePython
    }

    /// A dívida que o arquivo lido trazia (`nil` no relatório que o verificador acabou de montar).
    public private(set) var dividaGravada: Double?
}

public struct Verificador: Sendable {
    /// O status dos limiares que ainda não passaram pela escuta (limiares.json, D28): com ele, o portão só avisa.
    public static let statusAValidar = "a validar"
    static let taxa = 44100.0
    /// A cauda depois do último compasso (`CAUDA` em render/mix.hpp).
    static let caudaEmAmostras = Int(2.5 * 44100)
    /// Da unidade de L-GRADE-ATRASO-MAX-MS: só os blocos de grade travados (contraste de pelo menos 2) contam.
    static let contrasteMinimoDaGrade = 2.0
    /// Da unidade de L-SMR-FRACAO-MAX: só as seções com pelo menos 4 compassos de SMR medido contam.
    static let compassosMinimosDoSMR = 4

    public init() {}

    /// O tamanho do master que o motor dá: o fim musical na grade do plano (`Grade::amostra`, com o arredondamento meio-para-par) mais a cauda.
    public static func amostrasEsperadas(_ plano: Plano) -> Int {
        Int((Double(plano.totalCompassos) * 240.0 / plano.bpm * taxa).rounded(.toNearestOrEven)) + caudaEmAmostras
    }

    /// Os portões duros e depois os suaves, cada um nas seções em ordem. `metricas` são as do render de `plano` (o plano renderizado, já validado);
    /// sem `detalhes`, o portão do atraso da grade não roda. Um limiar que falta no limiares.json é erro.
    public func verificar(_ metricas: MetricasV2, master: SinalDoMaster, plano: Plano, analise: Analise, detalhes: DetalhesDaAnalise?,
                          limiares: Limiares) throws -> RelatorioDoVerificador {
        var regras = Regras(limiares: limiares)
        try portoesDuros(metricas, master: master, plano: plano, &regras)
        try portoesSuaves(metricas, plano: plano, analise: analise, detalhes: detalhes, &regras)
        return RelatorioDoVerificador(portoes: regras.portoes)
    }

    private func portoesDuros(_ metricas: MetricasV2, master: SinalDoMaster, plano: Plano, _ regras: inout Regras) throws {
        if !master.finito { regras.duro("V-NAO-FINITO") }
        let esperadas = Self.amostrasEsperadas(plano)
        if master.amostras != esperadas || master.canais != 2 {
            regras.duro("V-COMPRIMENTO", valor: Double(master.amostras), valorDoLimiar: Double(esperadas))
        }
        let teto = try regras.entrada("L-TETO-DBFS").valor
        if let pico = metricas.numero("pico_amostra_dbfs") { try regras.duroAcimaDe("V-PICO", valor: pico, base: teto, folga: "L-PICO-FOLGA-DB") }
        if let truePeak = metricas.numero("true_peak_dbtp") {
            try regras.duroAcimaDe("V-TRUE-PEAK", valor: truePeak, base: teto, folga: "L-TRUE-PEAK-MARGEM-DB")
        }
        let vozMinima = try regras.entrada("L-VOZ-MIN-LUFS")
        for (i, secao) in plano.secoes.enumerated() where secao.vocal != .nenhum && i < metricas.secoes.count {
            // sem a medida do bus vocal, o portão não decide; o nulo é a seção sem voz medível
            guard case .objeto(let buses)? = metricas.secoes[i]["lufs_por_bus"], let voz = buses["vocal"] else { continue }
            let lufs = voz.comoDoublePython
            guard lufs.map({ $0 < vozMinima.valor }) ?? true else { continue }
            regras.duro("V-VOZ-AUSENTE", secoes: [i + 1], valor: lufs, limiar: vozMinima.id, valorDoLimiar: vozMinima.valor,
                        reprova: vozMinima.status != Self.statusAValidar)
        }
    }

    private func portoesSuaves(_ metricas: MetricasV2, plano: Plano, analise: Analise, detalhes: DetalhesDaAnalise?, _ regras: inout Regras) throws {
        let secoes = metricas.secoes
        func numero(_ i: Int, _ caminho: String...) -> Double? { MetricasV2.numero(em: secoes[i], caminho) }
        func lista(_ i: Int, _ chave: String) -> [Double] {
            guard case .lista(let itens)? = secoes[i][chave] else { return [] }
            return itens.compactMap(\.comoDoublePython)
        }
        for i in secoes.indices {
            if let impacto = numero(i, "impacto", "delta_momentary_lu") {
                try regras.suave("V-IMPACTO-DO-DROP", secoes: [i + 1], valor: impacto, limiar: "L-DROP-IMPACTO-MIN-LU", maximo: false)
            }
        }
        for i in secoes.indices.dropFirst() where numero(i, "impacto", "delta_momentary_lu") != nil {
            guard let antes = numero(i - 1, "lufs_short_term", "p50"), let drop = numero(i, "lufs_short_term", "p50") else { continue }
            try regras.suave("V-BUILD-MAIS-ALTO", secoes: [i, i + 1], valor: antes - drop, limiar: "L-BUILD-MAIOR-QUE-DROP-LU", maximo: true)
        }
        let smrMinimo = try regras.entrada("L-SMR-MIN-DB").valor
        for i in secoes.indices {
            let smr = lista(i, "smr_presenca_db_por_compasso")
            guard smr.count >= Self.compassosMinimosDoSMR else { continue }
            let fracao = Double(smr.filter { $0 < smrMinimo }.count) / Double(smr.count)
            try regras.suave("V-SMR-DA-VOZ", secoes: [i + 1], valor: fracao, limiar: "L-SMR-FRACAO-MAX", maximo: true, outrosLimiares: ["L-SMR-MIN-DB"])
        }
        for i in secoes.indices {
            if let grave = numero(i, "grave_soma_menos_808_db") {
                try regras.suave("V-GRAVE-SOMADO", secoes: [i + 1], valor: grave, limiar: "L-GRAVE-SOMA-MENOS-808-MAX-DB", maximo: true)
            }
        }
        for i in secoes.indices {
            if let choque = lista(i, "choque_por_compasso").max() {
                try regras.suave("V-CHOQUE", secoes: [i + 1], valor: choque, limiar: "L-CHOQUE-MAX", maximo: true)
            }
        }
        for i in secoes.indices {
            if let queda = numero(i, "emendas_queda_db_mediana") {
                try regras.suave("V-EMENDAS", secoes: [i + 1], valor: -queda, limiar: "L-EMENDA-QUEDA-MAX-DB", maximo: true)
            }
        }
        guard let detalhes else { return }
        for (i, secao) in plano.secoes.enumerated() {
            guard let fonte = analise.secao(secao.fonte) else { continue }
            let compassos = fonte.compassoInicio...(fonte.compassoInicio + max(fonte.compassos, 1) - 1)
            let atrasos = detalhes.blocos.filter { $0.contraste >= Self.contrasteMinimoDaGrade && $0.compassos.overlaps(compassos) }.map { abs($0.atrasoMs) }
            if let atraso = atrasos.max() {
                try regras.suave("V-ATRASO-DA-GRADE", secoes: [i + 1], valor: atraso, limiar: "L-GRADE-ATRASO-MAX-MS", maximo: true)
            }
        }
    }
}

/// Os portões marcados até aqui e os limiares que eles leem.
private struct Regras {
    let limiares: Limiares
    var portoes: [PortaoDoVerificador] = []

    init(limiares: Limiares) { self.limiares = limiares }

    func entrada(_ id: String) throws -> Limiares.Entrada {
        guard let e = limiares.entrada(id) else { throw ErroDosLimiares.invalido("o limiar \(id) não existe") }
        return e
    }

    mutating func duro(_ id: String, secoes: [Int] = [], valor: Double? = nil, limiar: String? = nil, valorDoLimiar: Double? = nil, reprova: Bool = true) {
        portoes.append(PortaoDoVerificador(id: id, tipo: .duro, secoes: secoes, valor: valor, limiar: limiar, valorDoLimiar: valorDoLimiar,
                                           reprova: reprova, excesso: 0))
    }

    /// O portão duro de um valor acima de `base` mais a folga do limiar `folga`.
    mutating func duroAcimaDe(_ id: String, valor: Double, base: Double, folga idDaFolga: String) throws {
        let folga = try entrada(idDaFolga)
        let maximo = base + folga.valor
        guard valor > maximo else { return }
        duro(id, valor: valor, limiar: idDaFolga, valorDoLimiar: maximo, reprova: folga.status != Verificador.statusAValidar)
    }

    /// O portão suave: marca quando `valor` passa do limiar (acima, nos de máximo; abaixo, nos de mínimo). Reprova só se nenhum dos limiares
    /// que ele lê está "a validar".
    mutating func suave(_ id: String, secoes: [Int], valor: Double, limiar idDoLimiar: String, maximo: Bool, outrosLimiares: [String] = []) throws {
        let limiar = try entrada(idDoLimiar)
        let violacao = maximo ? valor - limiar.valor : limiar.valor - valor
        guard violacao > 0 else { return }
        let aValidar = try ([idDoLimiar] + outrosLimiares).contains { try entrada($0).status == Verificador.statusAValidar }
        portoes.append(PortaoDoVerificador(id: id, tipo: .suave, secoes: secoes, valor: valor, limiar: idDoLimiar, valorDoLimiar: limiar.valor,
                                           reprova: !aValidar, excesso: violacao / max(abs(limiar.valor), .leastNormalMagnitude)))
    }
}
