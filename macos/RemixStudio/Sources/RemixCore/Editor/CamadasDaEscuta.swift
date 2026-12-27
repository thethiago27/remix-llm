import Accelerate
import Foundation

/// A grade do motor (`render/grade.cpp`): o compasso em amostras, com o mesmo arredondamento.
enum GradeDaEscuta {
    static let taxa = 44_100.0
    static func amostra(_ compasso: Double, _ bpm: Double) -> Int { Int((compasso * 240 / bpm * taxa).rounded(.toNearestOrEven)) }
    static func amostra(_ compasso: Int, _ bpm: Double) -> Int { amostra(Double(compasso), bpm) }
}

/// Um som citado numa seção: o ID e o papel pedido nela (`nil` é o do catálogo).
public struct ChaveDoSom: Hashable, Sendable {
    let id: String
    let papel: PapelDoLoop?
}

extension ChaveDoSom {
    /// A parte de um músico: tudo o que muda as notas ou o som dela, menos o volume. Seções iguais dividem a mesma.
    static func musico(_ instrumento: InstrumentoDoPlano, na secao: ObjetoJSON, raiz: ObjetoJSON) -> ChaveDoSom {
        var semVolume = instrumento
        semVolume.volume = 1
        var contexto = ObjetoJSON([("musico", semVolume.paraDict()), ("raiz", .objeto(raiz))])
        if case .texto(let nome)? = secao["nome"] { contexto["papel"] = .texto(PapelDaSecao.de(nome).rawValue) }
        for chave in ["compassos", "fonte", "vocal", "loop_compassos", "fx", "breque"] { contexto[chave] = secao[chave] }
        return ChaveDoSom(id: "musico:" + EscritorJSON.escrever(.objeto(contexto), indentacao: nil), papel: nil)
    }

    /// O último som deste músico neste lugar, que segue tocando enquanto o novo não fica pronto.
    static func ultimo(_ tipo: TipoDeInstrumento, secao: Int, compassos: Int) -> ChaveDoSom {
        ChaveDoSom(id: "ultimo:\(tipo.rawValue):\(secao):\(compassos)", papel: nil)
    }
}

/// Um loop ou uma batida prontos para tocar: no andamento e no tom do plano, com o tratamento do bus.
public struct SomDaEscuta: Sendable {
    let audio: AudioNativo
    let compassos: Int
    /// O bus do mixer em que ele toca.
    let bus: String
    /// O nível do som, para um loop harmônico num plano que ainda não tinha nenhum.
    let rms: Double

    static func bus(_ papel: PapelDoLoop) -> String {
        switch papel {
        case .percussao, .bateria: "bateria"
        case .baixo: "baixo"
        case .harmonico, .textura: "sintes"
        }
    }

    /// O papel cujo bus o músico usa.
    static func papel(_ tipo: TipoDeInstrumento) -> PapelDoLoop {
        switch tipo {
        case .baixo: .baixo
        case .teclas, .pad: .harmonico
        case .bateria: .bateria
        }
    }
}

/// O que o motor já renderizou, separado para a escuta ao vivo remontar sem ele: a voz, a bateria original, a harmonia, os chops e os efeitos, sem os
/// loops, que tocam à parte. Um render completo traz também o master, que toca quando o plano da tela é o dele.
public struct CamadasDaEscuta: Sendable {
    struct Secao: Sendable {
        let nome: String
        let compassos: Int
        let inicio: Int
        /// A seção sem o nome: tudo o que muda o som dela.
        let audivel: ObjetoJSON
        /// O que o motor precisa para as camadas dela; o resto (loops, batidas, músicos e volumes) a escuta faz sozinha.
        let camada: ObjetoJSON
        let volumes: [CanalDoMixer: Double]

        init(_ secao: DocumentoDoPlano.Secao, inicio: Int) {
            nome = secao.nome
            compassos = secao.compassos
            self.inicio = inicio
            audivel = ChaveDaEscuta.audivel(secao.objeto)
            camada = ChaveDaEscuta.camada(secao.objeto)
            volumes = ChaveDaEscuta.volumes(secao.objeto)
        }
    }

    /// Os canais do mixer que vêm do motor, e o bus do render de cada um.
    static let canais = ["vocal": "vocal", "bateria": "escuta_bateria", "harmonia": "escuta_harmonia", "chops": "escuta_chops", "fx": "fx"]

    let raiz: ObjetoJSON
    /// A raiz sem o que só muda os músicos.
    var raizDasCamadas: ObjetoJSON { ChaveDaEscuta.raizDasCamadas(raiz) }
    let bpm: Double
    let secoes: [Secao]
    let audios: [String: AudioNativo]
    let master: AudioNativo?
    /// Põe a soma das camadas e dos loops no nível do master.
    var nivelamento = 1.0
    /// O ganho automático dos loops harmônicos neste render; `nil` quando ele não tem nenhum.
    var ganhoDosSintes: Double?
    /// O nível da bateria com o baixo, a referência desse ganho.
    var rmsDaBase: Double?
    /// A onda do master, para o transporte.
    public private(set) var picos: [Float] = []

    /// As camadas do render de `documento`, ou só das seções `indices` dele, na ordem.
    init(documento: DocumentoDoPlano, indices: [Int]? = nil, bpm: Double, audios: [String: AudioNativo], master: AudioNativo?) {
        raiz = ChaveDaEscuta.raiz(documento.json)
        self.bpm = bpm
        var inicio = 0
        secoes = documento.secoes.filter { indices?.contains($0.indice) ?? true }.map { secao in
            defer { inicio += secao.compassos }
            return Secao(secao, inicio: inicio)
        }
        self.audios = audios
        self.master = master
        picos = master.map { FormaDeOnda.picos($0, colunas: 600) } ?? []
    }

    /// O documento está no BPM destas camadas: a grade é a mesma.
    public func mesmoAndamento(que documento: DocumentoDoPlano) -> Bool {
        guard case .objeto(let plano)? = documento.json else { return false }
        return plano["bpm"]?.comoNumero == bpm
    }

    /// O que o render destas camadas tocou é, a menos dos nomes das seções, o que o documento pede.
    public func tocam(_ documento: DocumentoDoPlano) -> Bool {
        documento.erro == nil && raiz == ChaveDaEscuta.raiz(documento.json) && secoes.map(\.audivel) == documento.secoes.map { ChaveDaEscuta.audivel($0.objeto) }
    }
}

/// O que, no JSON do plano, obriga o motor a trabalhar de novo e o que a escuta ao vivo resolve sozinha.
enum ChaveDaEscuta {
    private static func sem(_ chaves: Set<String>, _ objeto: ObjetoJSON) -> ObjetoJSON {
        ObjetoJSON(objeto.pares.filter { !chaves.contains($0.chave) }.map { ($0.chave, $0.valor) })
    }

    /// Os campos do plano inteiro, que valem para todas as seções.
    static func raiz(_ json: JSONValor?) -> ObjetoJSON {
        guard case .objeto(let plano)? = json else { return ObjetoJSON() }
        return sem(["secoes", "justificativa"], plano)
    }

    static func raizDasCamadas(_ raiz: ObjetoJSON) -> ObjetoJSON { sem(["memento"], raiz) }

    static func audivel(_ secao: ObjetoJSON) -> ObjetoJSON { sem(["nome"], secao) }

    static func camada(_ secao: ObjetoJSON) -> ObjetoJSON {
        var camada = sem(["nome", "loops", "batidas", "instrumentos", "volumes", "chops"], secao)
        if case .objeto(let chops)? = secao["chops"] { camada["chops"] = .objeto(sem(["volume"], chops)) }
        // os volumes das peças da bateria continuam no motor
        if case .objeto(let volumes)? = secao["volumes"] {
            let resto = sem(Set(CanalDoMixer.allCases.map(\.rawValue)), volumes)
            if resto.count > 0 { camada["volumes"] = .objeto(resto) }
        }
        return camada
    }

    static func volumes(_ secao: ObjetoJSON) -> [CanalDoMixer: Double] {
        Dictionary(uniqueKeysWithValues: CanalDoMixer.allCases.map { ($0, $0.volume(em: secao)) })
    }
}

/// O nível de um áudio, para casar a soma ao vivo com o render.
enum NivelDaEscuta {
    /// O RMS do áudio inteiro.
    static func rms(_ audio: AudioNativo) -> Double {
        guard audio.amostras > 0, audio.canais > 0 else { return 0 }
        let soma = (0..<audio.canais).reduce(0.0) { $0 + audio.comCanal($1) { Double(vDSP.meanSquare($0)) } }
        return (soma / Double(audio.canais)).squareRoot()
    }

    /// O RMS dos trechos que soam: janelas de 400 ms, sem as que ficam 10 dB abaixo da média, como na medida de volume percebido.
    static func rmsDoQueSoa(_ audio: AudioNativo) -> Double {
        let janela = Int(GradeDaEscuta.taxa * 0.4)
        guard audio.canais > 0, audio.amostras > 0 else { return 0 }
        var energias = [Double](repeating: 0, count: (audio.amostras + janela - 1) / janela)
        for canal in 0..<audio.canais {
            audio.comCanal(canal) { x in
                for k in energias.indices {
                    energias[k] += Double(vDSP.meanSquare(x[(k * janela)..<min(x.count, (k + 1) * janela)])) / Double(audio.canais)
                }
            }
        }
        let audiveis = energias.filter { $0 > 1e-7 }
        guard !audiveis.isEmpty else { return 0 }
        let media = audiveis.reduce(0, +) / Double(audiveis.count)
        let altas = audiveis.filter { $0 > media / 10 }
        return (altas.reduce(0, +) / Double(max(1, altas.count))).squareRoot()
    }
}
