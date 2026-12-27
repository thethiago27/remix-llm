import Foundation

/// Os acentos da linha: a nota que chega antes da troca de acorde e o reforço na cabeça de cada frase.
struct RegraDosAcentos: Sendable {
    let antecipacao: Double
    let cabeca: Double

    func aplicar(_ eventos: [EventoAbstrato], _ contexto: ContextoMusical, clave: ClaveRitmica?, _ sorteio: inout Pcg64) -> [EventoAbstrato] {
        var saida = eventos
        for k in 1..<max(1, contexto.compassos) {
            let sorte = sorteio.random()
            let troca = k * Pulso.compasso
            guard sorte < antecipacao, contexto.acorde(noCompasso: k) != contexto.acorde(noCompasso: k - 1) else { continue }
            let novo = troca - 2 * Pulso.passo
            guard let i = saida.firstIndex(where: { $0.inicio == troca }), !saida.contains(where: { $0.inicio >= novo && $0.inicio < troca }) else { continue }
            // a antecipada já é do acorde novo: escrita como referência à que ficou no lugar, ela não muda de harmonia
            for j in saida.indices where saida[j].inicio < novo { saida[j].duracao = min(saida[j].duracao, novo - saida[j].inicio) }
            var adiantada = saida[i]
            adiantada.inicio = novo
            adiantada.duracao = troca - novo
            adiantada.nota = saida[i].nota == .acordeInteiro ? .acordeInteiro : .referencia(.proxima, .semitons(0))
            saida[i].articulacao = .ligada
            saida.insert(adiantada, at: i)
        }
        return saida.map { evento in
            var novo = evento
            if evento.inicio % (4 * Pulso.compasso) == 0 { novo.forca = min(1, novo.forca * (1 + cabeca)) }
            if let clave, !clave.vazia {
                // onde o ritmo seguido ataca, a nota sai um pouco mais forte
                let passo = (evento.inicio / Pulso.passo) % ClaveRitmica.passos
                novo.forca = min(1, novo.forca * (0.92 + 0.16 * clave.ataques[passo]))
            }
            return novo
        }
    }
}

/// Uma curva de controle ao longo da seção: pares de pulso e valor de 0 a 1.
public struct EnvelopeDaParte: Sendable, Hashable {
    public enum Alvo: String, Sendable, Hashable, CaseIterable { case expressao, brilho, pedal }
    public struct Ponto: Sendable, Hashable {
        public var pulso: Int
        public var valor: Double
    }

    public var alvo: Alvo
    public var pontos: [Ponto]

    /// As curvas que os nós do estilo pedem nesta seção. O pedal troca em cada acorde, para um não borrar o outro.
    static func gerar(_ regras: [NoDoEstilo], _ contexto: ContextoMusical) -> [EnvelopeDaParte] {
        regras.compactMap { no in
            guard case .envelope(let nome, let papeis, let valores) = no, let alvo = Alvo(rawValue: nome), !valores.isEmpty, contexto.fimMusical > 0,
                  papeis.isEmpty || papeis.contains(contexto.papel.rawValue) else { return nil }
            if alvo == .pedal {
                var pontos: [Ponto] = []
                for k in 0..<contexto.compassos where k == 0 || contexto.acorde(noCompasso: k) != contexto.acorde(noCompasso: k - 1) {
                    let inicio = k * Pulso.compasso
                    guard inicio < contexto.fimMusical else { break }
                    if k > 0 { pontos.append(Ponto(pulso: inicio - Pulso.passo / 6, valor: 0)) }
                    pontos.append(Ponto(pulso: inicio + Pulso.passo / 3, valor: 1))
                }
                pontos.append(Ponto(pulso: contexto.fimMusical, valor: 0))
                return EnvelopeDaParte(alvo: alvo, pontos: pontos)
            }
            let passo = valores.count > 1 ? Double(contexto.fimMusical) / Double(valores.count - 1) : 0
            return EnvelopeDaParte(alvo: alvo, pontos: valores.enumerated().map { Ponto(pulso: Int(Double($0) * passo), valor: max(0, min(1, $1))) })
        }
    }
}
