import Foundation

/// A passagem de um acorde para o outro no baixo: o último espaço antes da troca ganha uma nota que leva até a tônica nova.
struct TransicoesDeBaixo: Sendable {
    enum Tipo: String, Sendable, CaseIterable { case cromatica, diatonica, quinta, fantasma, deslizada }

    let chance: Double
    let pesos: [Tipo: Double]

    init(chance: Double, pesos: [String: Double]) {
        self.chance = chance
        self.pesos = Dictionary(pesos.compactMap { nome, peso in Tipo(rawValue: nome).map { ($0, peso) } }) { a, _ in a }
    }

    func aplicar(_ eventos: [EventoAbstrato], _ contexto: ContextoMusical, _ sorteio: inout Pcg64) -> [EventoAbstrato] {
        var saida = eventos
        for k in 1..<max(1, contexto.compassos) {
            let antes = contexto.acorde(noCompasso: k - 1), depois = contexto.acorde(noCompasso: k), troca = k * Pulso.compasso
            guard antes.baixo != depois.baixo else { continue }
            // os dois números saem sempre, para uma troca não mudar o sorteio da próxima
            let sorte = sorteio.random(), qual = sorteio.random()
            guard sorte < chance, let chegada = saida.firstIndex(where: { $0.inicio >= troca - Pulso.passo && $0.inicio < troca + Pulso.seminima }),
                  let tipo = escolher(de: antes.baixo, para: depois.baixo, sorte: qual) else { continue }
            let alvo = saida[chegada].inicio
            if tipo == .deslizada {
                saida[chegada].articulacao = .deslizada
                continue
            }
            // cabe uma colcheia; a nota que soava ali acaba mais cedo, e as que começavam ali saem
            let inicio = alvo - 2 * Pulso.passo
            guard inicio > (k - 1) * Pulso.compasso else { continue }
            let forca = chegada > 0 ? saida[chegada - 1].forca : saida[chegada].forca
            let nota: NotaAbstrata = switch tipo {
            case .cromatica: .referencia(.proxima, .semitons(qual < 0.5 ? -1 : 1))
            case .diatonica: .referencia(.proxima, .daEscala(sobe(antes.baixo, depois.baixo) ? -1 : 1))
            case .quinta: .acorde(5)
            default: .acorde(1)
            }
            saida = saida.compactMap { evento in
                guard evento.inicio < alvo else { return evento }
                guard evento.inicio < inicio else { return nil }
                var cortado = evento
                cortado.duracao = min(evento.duracao, inicio - evento.inicio)
                return cortado
            }
            let lugar = saida.firstIndex { $0.inicio >= alvo } ?? saida.count
            saida.insert(EventoAbstrato(inicio: inicio, duracao: alvo - inicio, forca: forca * (tipo == .fantasma ? 0.6 : 0.85), nota: nota,
                                        articulacao: tipo == .fantasma ? .fantasma : tipo == .quinta ? .normal : .ligada), at: lugar)
        }
        return saida
    }

    /// Entre vizinhas, a aproximação cromática não tem por onde passar; num salto grande, a escala leva melhor que a quinta.
    private func escolher(de antes: Int, para depois: Int, sorte: Double) -> Tipo? {
        let salto = min((depois - antes + 12) % 12, (antes - depois + 12) % 12)
        let ajustados = Tipo.allCases.map { tipo -> Double in
            let peso = pesos[tipo] ?? 0
            switch tipo {
            case .cromatica: return salto <= 1 ? 0 : peso
            case .diatonica: return salto <= 2 ? peso * 0.4 : peso
            case .quinta: return salto <= 2 ? peso * 1.5 : peso * 0.8
            default: return peso
            }
        }
        let total = ajustados.reduce(0, +)
        guard total > 0 else { return nil }
        var soma = 0.0
        for (tipo, peso) in zip(Tipo.allCases, ajustados) where peso > 0 {
            soma += peso
            if sorte * total < soma { return tipo }
        }
        return nil
    }

    private func sobe(_ a: Int, _ b: Int) -> Bool { (b - a + 12) % 12 <= 6 }
}
