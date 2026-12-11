import Foundation

// Tarefa 48.3 (design de 10/12/2026, seções 5.2 e 5.5): o palco Dolby Atmos fixo do master ADM BWF (22 canais: o bed 7.1.2 e 12 objetos mono,
// 6 pares L/R), a cena que diz onde cada objeto fica em cada batida e os blocos ADM que saem dela. Os blocos são uma lista só: o escritor do
// `axml` e a projeção 5.1 da medição de loudness leem a mesma, para o LUFS medido ser o do que o renderizador toca.

/// Uma posição ADM cartesiana (`RoomCentric`): `x` de −1 (esquerda) a +1 (direita), `y` de −1 (trás) a +1 (frente), `z` de 0 (chão) a 1
/// (teto), e o tamanho cúbico do objeto (`width == depth == height`).
public struct PosicaoNoPalco: Sendable, Hashable {
    public var x: Double
    public var y: Double
    public var z: Double
    public var tamanho: Double

    public init(x: Double, y: Double, z: Double, tamanho: Double = 0) {
        self.x = x
        self.y = y
        self.z = z
        self.tamanho = tamanho
    }

    /// Cada coordenada dentro da faixa do ADM (`x`, `y` em [−1, 1]; `z`, tamanho em [0, 1]); NaN vira o centro do chão.
    public var limitada: PosicaoNoPalco {
        func faixa(_ v: Double, _ a: Double, _ b: Double) -> Double { v.isFinite ? min(max(v, a), b) : 0 }
        return PosicaoNoPalco(x: faixa(x, -1, 1), y: faixa(y, -1, 1), z: faixa(z, 0, 1), tamanho: faixa(tamanho, 0, 1))
    }

    /// A maior diferença entre as quatro coordenadas.
    func diferencaMaxima(_ outra: PosicaoNoPalco) -> Double {
        max(abs(x - outra.x), abs(y - outra.y), abs(z - outra.z), abs(tamanho - outra.tamanho))
    }

    /// De `a` (fração 0) a `b` (fração 1), em linha reta, como o renderizador interpola um bloco ADM.
    static func interpolada(de a: PosicaoNoPalco, para b: PosicaoNoPalco, fracao t: Double) -> PosicaoNoPalco {
        PosicaoNoPalco(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t, z: a.z + (b.z - a.z) * t, tamanho: a.tamanho + (b.tamanho - a.tamanho) * t)
    }
}

/// O palco fixo do master: o bed 7.1.2 (canais 1–10) e os 6 pares de objetos (canais 11–22), na ordem do PCM.
public enum PalcoAtmos {
    public static let taxa = 48_000
    public static let bitsPorAmostra = 24
    public static let canaisDoBed = 10
    public static let totalDeObjetos = 12
    public static let totalDeCanais = canaisDoBed + totalDeObjetos

    /// Um canal do bed: o `audioChannelFormatName` e o `speakerLabel` que o Logic Pro reconhece (conferidos nos binários em 10/12/2026) e a
    /// posição cartesiana.
    public struct CanalDoBed: Sendable, Hashable {
        public let nome: String
        public let rotulo: String
        public let x: Double
        public let y: Double
        public let z: Double
    }

    public static let bed: [CanalDoBed] = [
        CanalDoBed(nome: "RoomCentricLeft", rotulo: "RC_L", x: -1, y: 1, z: 0),
        CanalDoBed(nome: "RoomCentricRight", rotulo: "RC_R", x: 1, y: 1, z: 0),
        CanalDoBed(nome: "RoomCentricCenter", rotulo: "RC_C", x: 0, y: 1, z: 0),
        CanalDoBed(nome: "RoomCentricLFE", rotulo: "RC_LFE", x: -1, y: 1, z: 0),
        CanalDoBed(nome: "RoomCentricLeftSideSurround", rotulo: "RC_Lss", x: -1, y: 0, z: 0),
        CanalDoBed(nome: "RoomCentricRightSideSurround", rotulo: "RC_Rss", x: 1, y: 0, z: 0),
        CanalDoBed(nome: "RoomCentricLeftRearSurround", rotulo: "RC_Lrs", x: -1, y: -1, z: 0),
        CanalDoBed(nome: "RoomCentricRightRearSurround", rotulo: "RC_Rrs", x: 1, y: -1, z: 0),
        CanalDoBed(nome: "RoomCentricLeftTopSurround", rotulo: "RC_Lts", x: -1, y: 0, z: 1),
        CanalDoBed(nome: "RoomCentricRightTopSurround", rotulo: "RC_Rts", x: 1, y: 0, z: 1),
    ]

    /// Um par de objetos: o sub-bus estéreo do motor que ele toca e o nome do par no ADM (os objetos são "<nome> L" e "<nome> R").
    public struct ParDeObjetos: Sendable, Hashable {
        public let bus: String
        public let nome: String
    }

    public static let pares: [ParDeObjetos] = [
        ParDeObjetos(bus: "bateria_aereos", nome: "Drums Air"),
        ParDeObjetos(bus: "harmonia_espacial", nome: "Harmony"),
        ParDeObjetos(bus: "sintes_espacial", nome: "Synths"),
        ParDeObjetos(bus: "chops_espacial", nome: "Vocal Chops"),
        ParDeObjetos(bus: "vocal_ambiencia", nome: "Vocal Ambience"),
        ParDeObjetos(bus: "fx", nome: "FX"),
    ]

    /// Os buses do bed: o chão da bateria e o baixo em L/R, e a voz seca no centro (o meio) e em L/R (o lado).
    public static let busesDoBed = ["bateria_chao", "baixo_espacial", "vocal_seco"]

    /// Os 9 buses estéreo que o exportador lê do render; um ausente vale silêncio.
    public static var busesDoExportador: [String] { busesDoBed + pares.map(\.bus) }

    /// Os 12 objetos, na ordem dos canais 11–22.
    public static var nomesDosObjetos: [String] { pares.flatMap { ["\($0.nome) L", "\($0.nome) R"] } }

    /// O LFE: o baixo mono, passa-baixa de 4ª ordem em 100 Hz, 12 dB abaixo.
    public static let corteDoLFEHz = 100.0
    public static let ganhoDoLFEDB = -12.0
}

/// Onde cada objeto está em cada batida, o que o diretor espacial (a rede ou o fallback, depois da guarda física) entrega ao exportador.
public struct CenaEspacialAtmos: Sendable, Hashable {
    /// O início de cada batida em segundos, do começo do render; crescente, e o primeiro em 0.
    public var inicioDasBatidasS: [Double]
    /// `true` nas batidas que abrem uma seção: a transição ali é nítida (10 ms) em vez de durar uma batida.
    public var abreSecao: [Bool]
    /// As 12 trajetórias, na ordem de `PalcoAtmos.nomesDosObjetos`, cada uma com uma posição por batida.
    public var objetos: [[PosicaoNoPalco]]
    /// O fim da última batida (o `a_T` da grade), em segundos. Sem ele, a última batida vai até o fim do áudio, e a cauda depois da grade
    /// alongaria a interpolação dela.
    public var fimDaUltimaBatidaS: Double?

    public init(inicioDasBatidasS: [Double], abreSecao: [Bool], objetos: [[PosicaoNoPalco]], fimDaUltimaBatidaS: Double? = nil) {
        self.inicioDasBatidasS = inicioDasBatidasS
        self.abreSecao = abreSecao
        self.objetos = objetos
        self.fimDaUltimaBatidaS = fimDaUltimaBatidaS
    }

    /// Os problemas de forma (vazio quando a cena serve ao exportador).
    public var problemas: [String] {
        var p: [String] = []
        let t = inicioDasBatidasS.count
        if t == 0 { p.append("a cena não tem batidas") }
        if abreSecao.count != t { p.append("abreSecao tem \(abreSecao.count) valores para \(t) batidas") }
        if objetos.count != PalcoAtmos.totalDeObjetos { p.append("a cena tem \(objetos.count) objetos, e não \(PalcoAtmos.totalDeObjetos)") }
        for (i, trajetoria) in objetos.enumerated() where trajetoria.count != t {
            p.append("o objeto \(i) tem \(trajetoria.count) posições para \(t) batidas")
        }
        if let primeira = inicioDasBatidasS.first, primeira != 0 { p.append("a primeira batida começa em \(primeira) s, e não em 0") }
        if zip(inicioDasBatidasS, inicioDasBatidasS.dropFirst()).contains(where: { !($0 < $1) }) || inicioDasBatidasS.contains(where: { !$0.isFinite }) {
            p.append("os inícios das batidas não são crescentes e finitos")
        }
        if let fim = fimDaUltimaBatidaS, !(fim.isFinite && fim > (inicioDasBatidasS.last ?? 0)) {
            p.append("o fim da última batida (\(fim) s) não vem depois do início dela")
        }
        return p
    }
}

/// Um bloco ADM de um objeto: `[inicio, fim)` em amostras de 48 kHz, a posição a que ele chega e a interpolação, em amostras, que o leva da
/// posição do bloco anterior até ela (0 no primeiro bloco: salta direto).
public struct BlocoDoObjeto: Sendable, Hashable {
    public var inicio: Int
    public var fim: Int
    public var posicao: PosicaoNoPalco
    public var interpolacao: Int

    public init(inicio: Int, fim: Int, posicao: PosicaoNoPalco, interpolacao: Int) {
        self.inicio = inicio
        self.fim = fim
        self.posicao = posicao
        self.interpolacao = interpolacao
    }
}

/// A lista de blocos de cada objeto e a posição em cada amostra, a mesma para o `axml` e para a medição.
public enum BlocosDoADM {
    /// Uma batida que difere em menos que isto da posição do bloco aberto entra nele.
    public static let limiarDeFusao = 0.005
    /// A transição de um bloco que abre uma seção: 10 ms.
    public static let interpolacaoNaSecao = PalcoAtmos.taxa / 100

    /// O início de cada batida que sobra, em amostras de 48 kHz, e o índice dela na cena: a primeira em 0, as outras arredondadas, sem repetir
    /// fronteira e antes de `total`.
    static func batidas(_ cena: CenaEspacialAtmos, total: Int) -> [(amostra: Int, indice: Int)] {
        var saida: [(amostra: Int, indice: Int)] = [(0, 0)]
        for (k, t) in cena.inicioDasBatidasS.enumerated().dropFirst() {
            let s = Int((t * Double(PalcoAtmos.taxa)).rounded())
            if s > saida[saida.count - 1].amostra && s < total { saida.append((s, k)) }
        }
        return saida
    }

    /// Os blocos de cada um dos 12 objetos. `mudos[i]` (o bus do par não existe ou é silêncio) dá um bloco estático só, na primeira posição.
    public static func blocos(_ cena: CenaEspacialAtmos, total: Int, mudos: [Bool]) -> [[BlocoDoObjeto]] {
        let lista = batidas(cena, total: total)
        // a última batida da lista acaba no fim da grade, quando é a última da cena e a grade acaba antes do áudio
        let fimDaUltima = cena.fimDaUltimaBatidaS.map { min(total, Int(($0 * Double(PalcoAtmos.taxa)).rounded())) }
        return cena.objetos.enumerated().map { i, trajetoria in
            let primeira = (trajetoria.first ?? PosicaoNoPalco(x: 0, y: 1, z: 0)).limitada
            if mudos.indices.contains(i) && mudos[i] || total <= 0 {
                return [BlocoDoObjeto(inicio: 0, fim: max(total, 0), posicao: primeira, interpolacao: 0)]
            }
            var blocos = [BlocoDoObjeto(inicio: 0, fim: total, posicao: primeira, interpolacao: 0)]
            for (j, batida) in lista.enumerated().dropFirst() {
                let posicao = trajetoria[batida.indice].limitada
                if posicao.diferencaMaxima(blocos[blocos.count - 1].posicao) < limiarDeFusao { continue }
                let fimDaBatida = j + 1 < lista.count ? lista[j + 1].amostra
                    : batida.indice == cena.inicioDasBatidasS.count - 1 ? max(batida.amostra + 1, fimDaUltima ?? total) : total
                let duracaoDaBatida = fimDaBatida - batida.amostra
                let interpolacao = cena.abreSecao[batida.indice] ? min(interpolacaoNaSecao, duracaoDaBatida) : duracaoDaBatida
                blocos[blocos.count - 1].fim = batida.amostra
                blocos.append(BlocoDoObjeto(inicio: batida.amostra, fim: total, posicao: posicao, interpolacao: interpolacao))
            }
            return blocos
        }
    }

    /// A posição do objeto nas amostras `[de, de + n)`, escrita em `saida` (x, y): do bloco anterior ao bloco durante a interpolação, e a do
    /// bloco depois dela. `cursor` guarda o bloco corrente entre chamadas em ordem.
    static func posicoes(_ blocos: [BlocoDoObjeto], de: Int, n: Int, cursor: inout Int, x: inout [Double], y: inout [Double]) {
        var i = 0
        while i < n {
            while cursor + 1 < blocos.count && de + i >= blocos[cursor + 1].inicio { cursor += 1 }
            let bloco = blocos[cursor]
            let ate = cursor + 1 < blocos.count ? min(n, blocos[cursor + 1].inicio - de) : n
            if cursor > 0 && bloco.interpolacao > 0 {
                let anterior = blocos[cursor - 1].posicao
                while i < ate && de + i - bloco.inicio < bloco.interpolacao {
                    let p = PosicaoNoPalco.interpolada(de: anterior, para: bloco.posicao,
                                                       fracao: Double(de + i - bloco.inicio) / Double(bloco.interpolacao))
                    x[i] = p.x
                    y[i] = p.y
                    i += 1
                }
            }
            while i < ate {
                x[i] = bloco.posicao.x
                y[i] = bloco.posicao.y
                i += 1
            }
        }
    }
}
