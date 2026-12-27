import Foundation

/// Uma nota escrita em relação à harmonia, e não como altura: só vira altura no `ConcretizadorHarmonico`, com o acorde do momento.
///
/// Nos estilos: `1`, `3`, `5`, `8`, `10` são graus do acorde contados na escala (a oitava conta: `8` é a tônica de cima), e `-5` é a quinta de baixo;
/// `7` e `9` são tensões, que viram nota do acorde se não couberem nele; `b` é o baixo do acorde; `p-1` fica um semitom abaixo da próxima nota, `p+e1` um
/// grau da escala acima dela, e `a…` o mesmo em relação à anterior; `*` é o acorde aberto inteiro e `v1`, `v2`… uma voz dele, de baixo para cima.
enum NotaAbstrata: Sendable, Hashable {
    enum Vizinha: Sendable, Hashable { case proxima, anterior }
    enum Passo: Sendable, Hashable { case semitons(Int), daEscala(Int) }

    /// Grau contado de 1, com a oitava: 8 = 1 na oitava de cima; negativo desce uma oitava (`-5`).
    case acorde(Int)
    case baixo
    case referencia(Vizinha, Passo)
    case acordeInteiro
    case voz(Int)

    init?(texto: String) {
        switch texto {
        case "*": self = .acordeInteiro
        case "b": self = .baixo
        default:
            if let grau = Int(texto), grau != 0, abs(grau) <= 15, !texto.hasPrefix("+") { self = .acorde(grau); return }
            var resto = Substring(texto)
            guard let tipo = resto.popFirst() else { return nil }
            if tipo == "v", let n = Int(resto), (1...8).contains(n) { self = .voz(n); return }
            guard tipo == "p" || tipo == "a", let sinal = resto.popFirst(), sinal == "+" || sinal == "-" else { return nil }
            let naEscala = resto.first == "e"
            if naEscala { resto.removeFirst() }
            guard let n = Int(resto), (0...12).contains(n) else { return nil }
            let passo = sinal == "-" ? -n : n
            self = .referencia(tipo == "p" ? .proxima : .anterior, naEscala ? .daEscala(passo) : .semitons(passo))
        }
    }
}

/// Um toque melódico antes de ter altura.
struct EventoAbstrato: Sendable, Hashable {
    var inicio: Int
    var duracao: Int
    var forca: Double
    var nota: NotaAbstrata
    var articulacao: Articulacao = .normal
}

/// Como o músico toca a nota. O motor interpreta; no MIDI, ela muda a duração e a força.
public enum Articulacao: String, Sendable, Hashable, CaseIterable { case normal, ligada, deslizada, abafada, fantasma }

/// Uma nota pronta: a altura MIDI (nas peças de bateria, a nota General MIDI), o começo e a duração em pulsos e a força de 0 a 1.
public struct NotaMusical: Sendable, Hashable {
    public var inicio: Int
    public var duracao: Int
    public var altura: Int
    public var forca: Double
    public var articulacao: Articulacao
    /// A peça, nas notas de bateria e percussão.
    public var peca: UIDDePeca?

    public init(inicio: Int, duracao: Int, altura: Int, forca: Double, articulacao: Articulacao = .normal, peca: UIDDePeca? = nil) {
        self.inicio = inicio
        self.duracao = duracao
        self.altura = altura
        self.forca = forca
        self.articulacao = articulacao
        self.peca = peca
    }

    public var fim: Int { inicio + duracao }
}
