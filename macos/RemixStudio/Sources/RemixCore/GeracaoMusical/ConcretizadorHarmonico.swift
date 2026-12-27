import Foundation

/// Dá altura às notas abstratas de uma linha, em três passadas: primeiro o contorno, sem olhar a extensão do instrumento; depois as oitavas, em
/// grupos inteiros, para caber na extensão; e por fim as notas ligadas por oitava. O que ainda assim não couber não é tocado.
struct ConcretizadorHarmonico: Sendable {
    let contexto: ContextoMusical
    let tessitura: ClosedRange<Int>
    let centro: Int

    /// `eventos` em ordem de começo. A saída tem uma nota por evento que coube.
    func concretizar(_ eventos: [EventoAbstrato]) -> [NotaMusical] {
        guard !eventos.isEmpty else { return [] }
        var alturas = [Int?](repeating: nil, count: eventos.count)
        var grupos = [Int](repeating: 0, count: eventos.count)

        // 1. As âncoras em volta do centro, e depois quem se define por uma vizinha, que herda o grupo dela.
        var grupo = 0
        for (i, evento) in eventos.enumerated() {
            if i > 0, contexto.acorde(em: evento.inicio) != contexto.acorde(em: eventos[i - 1].inicio) { grupo += 1 }
            grupos[i] = grupo
            alturas[i] = altura(evento.nota, em: evento.inicio)
        }
        for i in eventos.indices.reversed() {
            guard case .referencia(.proxima, let passo) = eventos[i].nota else { continue }
            if i + 1 < eventos.count, let alvo = alturas[i + 1] {
                alturas[i] = deslocar(alvo, passo, em: eventos[i + 1].inicio)
                grupos[i] = grupos[i + 1]
            }
        }
        for i in eventos.indices {
            if case .referencia(.anterior, let passo) = eventos[i].nota, i > 0, let alvo = alturas[i - 1] {
                alturas[i] = deslocar(alvo, passo, em: eventos[i].inicio)
                grupos[i] = grupos[i - 1]
            }
            // sem a vizinha que a definiria, a nota vira a tônica
            if alturas[i] == nil { alturas[i] = altura(.acorde(1), em: eventos[i].inicio) }
        }

        // 2. O grupo inteiro anda de oitava; só um grupo mais largo que a extensão se dobra nota a nota.
        for (_, membros) in Dictionary(grouping: eventos.indices, by: { grupos[$0] }) {
            let notas = membros.compactMap { alturas[$0] }
            guard let menor = notas.min(), let maior = notas.max() else { continue }
            if let desvio = Self.oitavas(menor: menor, maior: maior, em: tessitura) {
                for i in membros { alturas[i]! += desvio }
            } else {
                for i in membros { alturas[i] = Self.dobrar(alturas[i]!, em: tessitura) }
                // 3. A oitava continua uma oitava acima da tônica do grupo ou, se não couber, junto dela.
                guard let raiz = membros.first(where: { eventos[$0].nota == .acorde(1) }).flatMap({ alturas[$0] }) else { continue }
                for i in membros where eventos[i].nota == .acorde(8) { alturas[i] = tessitura.contains(raiz + 12) ? raiz + 12 : raiz }
            }
        }
        return zip(eventos, alturas).compactMap { evento, altura in
            guard let altura, tessitura.contains(altura) else { return nil }
            return NotaMusical(inicio: evento.inicio, duracao: evento.duracao, altura: altura, forca: evento.forca, articulacao: evento.articulacao)
        }
    }

    /// A altura de uma nota que só depende do acorde; `nil` nas que dependem de uma vizinha.
    private func altura(_ nota: NotaAbstrata, em pulso: Int) -> Int? {
        let acorde = contexto.acorde(em: pulso)
        let base = Self.maisPerto(de: centro, classe: acorde.baixo)
        switch nota {
        case .acorde(let grau):
            let oitavas = grau > 0 ? (grau - 1) / 7 : -1, dentro = grau > 0 ? (grau - 1) % 7 + 1 : -grau
            if dentro == 1 { return base + 12 * (grau > 0 ? oitavas : -1) }
            let intervalo = Self.intervalo(dentro, no: acorde, escala: contexto.escala(em: pulso))
            // conta da tônica do acorde; com o baixo trocado, sobe até passar dele
            let subida = ((acorde.tonica + intervalo - base) % 12 + 12) % 12
            return base + (subida == 0 ? 0 : subida) + 12 * oitavas
        case .baixo: return base
        case .voz, .acordeInteiro: return base
        case .referencia: return nil
        }
    }

    /// Quantos semitons há da tônica ao grau (2 a 7). A tensão que não cabe no acorde ou briga com ele vira a nota dele mais próxima.
    static func intervalo(_ grau: Int, no acorde: ContextoMusical.AcordeDoCompasso, escala: Escala) -> Int {
        switch grau {
        case 1: return 0
        case 3: return acorde.qualidade == .maior ? 4 : acorde.qualidade == .menor ? 3 : 7
        case 5: return 7
        default:
            let naEscala = escala.andar(de: 60 + acorde.tonica, passos: grau - 1) - 60 - acorde.tonica
            switch (grau, naEscala) {
            case (7, 10): return 10
            case (7, 11) where acorde.qualidade == .maior: return 11
            case (7, _): return 12
            case (2, 2): return 2
            case (2, _): return 0
            case (4, 5) where acorde.qualidade != .maior: return 5
            case (4, _): return 7
            case (6, 9): return 9
            default: return 7
            }
        }
    }

    private func deslocar(_ alvo: Int, _ passo: NotaAbstrata.Passo, em pulso: Int) -> Int {
        switch passo {
        case .semitons(let n): alvo + n
        case .daEscala(let n): contexto.escala(em: pulso).andar(de: alvo, passos: n)
        }
    }

    /// A nota da classe pedida mais perto do centro: busca descendo e subindo e fica com a menor distância (no empate, a de baixo).
    static func maisPerto(de centro: Int, classe: Int) -> Int {
        let desce = ((centro - classe) % 12 + 12) % 12, sobe = (12 - desce) % 12
        return desce <= sobe ? centro - desce : centro + sobe
    }

    private static func oitavas(menor: Int, maior: Int, em faixa: ClosedRange<Int>) -> Int? {
        for n in [0, 1, -1, 2, -2, 3, -3, 4, -4] where faixa.contains(menor + 12 * n) && faixa.contains(maior + 12 * n) { return 12 * n }
        return nil
    }

    private static func dobrar(_ altura: Int, em faixa: ClosedRange<Int>) -> Int {
        var nota = altura
        while nota < faixa.lowerBound { nota += 12 }
        while nota > faixa.upperBound { nota -= 12 }
        return nota
    }
}
