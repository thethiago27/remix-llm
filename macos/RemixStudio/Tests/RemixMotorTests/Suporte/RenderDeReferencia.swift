import Foundation
import Testing
@testable import RemixCore

extension JSONValor {
    var objeto: ObjetoJSON? { if case .objeto(let o) = self { o } else { nil } }
    var lista: [JSONValor]? { if case .lista(let l) = self { l } else { nil } }
    var texto: String? { if case .texto(let t) = self { t } else { nil } }
}

/// A música sintética da Fase 1 (vocals, drums, bass e other) já a 44.100 Hz estéreo, como o `Stems.carregar(nome, SR)` do Python, e a
/// análise de referência `analise/sintetica-completa`. Cada chamada gera tudo de novo: o motor é rápido e cada teste tem o seu.
struct MusicaSinteticaDeRender {
    let motor: MotorNativo
    let analise: Analise
    let stems: StemsDoRender

    static func criar(threads: Int = 4, cacheMB: Int = 1024) async throws -> MusicaSinteticaDeRender {
        let motor = MotorNativo(threads: threads, cacheDeCompassosMB: cacheMB)
        let (_, separados) = try await motor.gerarMusicaDeTeste()
        func estereo(_ a: AudioNativo) async throws -> AudioNativo { try await motor.converter(a, taxa: 44100, canais: 2) }
        let stems = StemsDoRender(vocal: try await estereo(separados.vocals), bateria: try await estereo(separados.drums),
                                  harmonia: try await estereo(separados.other))
        let texto = try String(contentsOf: Referencias.versionada("analise/sintetica-completa/analise.json"), encoding: .utf8)
        return MusicaSinteticaDeRender(motor: motor, analise: try Analise(json: try LeitorJSON.ler(texto)), stems: stems)
    }

    static func plano(_ json: JSONValor) throws -> Plano { try Plano(json: json) }
}

/// O resumo que o Python gravou de um render (`render/sintetica/<nome>.json`).
struct ResumoDoRenderDePython {
    let nome: String
    let json: ObjetoJSON

    static let nomes = ["completo_house", "completo_funk", "regras_house", "regras_funk", "regras_garage", "regras_big_room",
                        "regras_brazilian_bass", "regras_piano_house"]

    init(_ nome: String) throws { try self.init(nome, url: Referencias.versionada("render/sintetica/\(nome).json")) }

    init(_ nome: String, url: URL) throws {
        self.nome = nome
        json = try #require(LeitorJSON.ler(String(contentsOf: url, encoding: .utf8)).objeto)
    }

    var plano: JSONValor { json["plano"] ?? .nulo }
    init(nome: String, json: ObjetoJSON, plano: JSONValor) {
        self.nome = nome
        var copia = json
        copia["plano"] = plano
        self.json = copia
    }

    func numero(_ chave: String) -> Double { json[chave]?.comoDoublePython ?? .nan }
}

/// `critica._medir_lufs`: vazio abaixo de 0,45 s.
func lufsDoTrecho(_ audio: AudioNativo, de: Int, ate: Int, motor: MotorNativo) async throws -> Double? {
    guard ate - de >= Int(0.45 * 44100) else { return nil }
    let recorte = try audio.recorte(inicio: Double(de) / audio.taxa, fim: Double(ate) / audio.taxa)
    return try await motor.medir(recorte).lufsIntegrado
}

/// Gerador determinístico (SplitMix64) para as propriedades: o mesmo resultado em toda máquina.
struct Sorteio {
    var estado: UInt64
    mutating func proximo() -> UInt64 {
        estado &+= 0x9E37_79B9_7F4A_7C15
        var z = estado
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func inteiro(_ faixa: ClosedRange<Int>) -> Int { faixa.lowerBound + Int(proximo() % UInt64(faixa.count)) }
    mutating func escolher<T>(_ itens: [T]) -> T { itens[inteiro(0...(itens.count - 1))] }
}


/// Silêncio estéreo a 44.100 Hz (os "stems silenciosos" da Propriedade 14).
func silencioEstereo(amostras: Int) throws -> AudioNativo {
    try AudioNativo.construir(canais: 2, amostras: amostras, taxa: 44100) { _, _ in }
}

extension StemsDoRender {
    /// Preenche `bateriaPecas` (ABI 7) com os sub-stems sintéticos da bateria para exercitar `F-BATERIA-PECAS` nas suítes de propriedades.
    func comBateriaPecas() -> StemsDoRender {
        let peca = bateria
        return StemsDoRender(vocal: vocal, bateria: bateria, harmonia: harmonia, samples: samples, bateriaPecas: [peca, peca, peca, peca])
    }
}

extension MusicaSinteticaDeRender {
    /// Os mesmos stems, mas todos em silêncio.
    func stemsSilenciosos() throws -> StemsDoRender {
        StemsDoRender(vocal: try silencioEstereo(amostras: stems.vocal.amostras), bateria: try silencioEstereo(amostras: stems.vocal.amostras),
                      harmonia: try silencioEstereo(amostras: stems.vocal.amostras))
    }

    /// Um plano pequeno (3 seções de 1 a 3 compassos) com todos os campos sorteados: fonte, vocal, bateria, baixo, chops, sintes, efeitos.
    func planoSorteado(_ s: inout Sorteio) -> Plano {
        let padroes = ["x...x...x...x...", "....x.......x...", "..x...x...x...x.", "x.o.x..ox.o.x...", "x...x...x...x...o...o...x...x..."]
        let todosOsFx = Efeito.paleta1
        var secoes: [SecaoDoPlano] = []
        for i in 0..<3 {
            var secao = SecaoDoPlano(nome: "s\(i)", compassos: s.inteiro(1...3))
            let fonte = s.escolher(analise.secoes)
            secao.fonte = fonte.id
            secao.vocal = s.escolher(ModoVocal.allCases)
            secao.loopCompassos = s.inteiro(1...3)
            secao.bateriaOriginal = s.inteiro(0...1) == 1
            secao.harmoniaOriginal = s.inteiro(0...1) == 1
            secao.kick = s.escolher(padroes + [""])
            secao.clap = s.escolher(padroes + [""])
            secao.hat = s.escolher(padroes + [""])
            secao.perc = s.escolher(padroes + [""])
            secao.baixo.padrao = s.escolher(padroes + [""])
            secao.baixo.graus = (0..<s.inteiro(1...3)).map { _ in s.inteiro(1...7) }
            secao.baixo.timbre = s.escolher(TimbreDoBaixo.paleta1)
            secao.baixo.seguirOriginal = s.inteiro(0...1) == 1
            secao.fx = todosOsFx.filter { _ in s.inteiro(0...3) == 0 }
            if s.inteiro(0...1) == 1 {
                var chops = Chops(padrao: s.escolher(padroes))
                chops.graus = (0..<s.inteiro(1...4)).map { _ in s.inteiro(1...9) }
                secao.chops = chops
            }
            for _ in 0..<s.inteiro(0...2) {
                var camada = Sinte(instrumento: s.escolher(Instrumento.paleta1))
                camada.papel = s.escolher(Papel.allCases)
                camada.padrao = s.escolher(padroes)
                camada.graus = (0..<s.inteiro(1...3)).map { _ in s.inteiro(1...7) }
                camada.voicing = s.escolher(Voicing.allCases)
                camada.oitava = s.inteiro(-1...1)
                secao.sintes.append(camada)
            }
            secoes.append(secao)
        }
        var plano = Plano(bpm: s.escolher([90.0, 118.0, 124.0, 130.0, 174.0]), secoes: secoes)
        plano.transporSemitons = s.inteiro(-5...5)
        plano.kit = s.escolher(Kit.allCases)
        plano.swing = s.escolher([0.0, 0.1, 0.5])
        return plano
    }
}
