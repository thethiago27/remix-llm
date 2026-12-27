import Foundation

/// Uma virada pronta: a janela que ela toma no fim da frase e o que toca nela.
struct ViradaGerada: Sendable, Hashable {
    let janela: Range<Int>
    let toques: [ToqueDePeca]
    /// As peças do groove que seguem por baixo.
    let mantem: [UIDDePeca]
}

/// Decide onde cabe virada e a encaixa de trás para frente, terminando no fim da frase ou no silêncio que o render põe ali.
struct GeradorDeViradas: Sendable {
    let grafo: GrafoDePadroes<PadraoDePecas>
    let regras: [NoDoEstilo]

    /// `quantidade` vai de 0 (nenhuma) a 100 (em toda frase). A última frase da seção tem o dobro da chance das outras.
    func gerar(_ contexto: ContextoMusical, x: Double, y: Double, quantidade: Double, sorteio: inout Pcg64) -> [ViradaGerada] {
        guard quantidade > 0, contexto.compassos >= 2 else { return [] }
        let aCada = regras.compactMap { if case .viradas(let n, _) = $0 { n } else { nil } }.first ?? 8
        var fins = Array(stride(from: aCada, to: contexto.compassos, by: aCada))
        fins.append(contexto.compassos)
        let metrica = AdaptacaoMetrica(contexto)
        var viradas: [ViradaGerada] = []
        for fim in fins {
            // o sorteio anda igual com ou sem virada aqui: mudar a quantidade só acrescenta ou tira, sem trocar as que ficam
            let sorte = sorteio.random()
            let escolha = grafo.caminhar(compassos: 1, x: x, y: y, clave: contexto.claves.voz, relacao: .responde,
                                         peso: { regras.peso(marcas: $0.marcas, papel: contexto.papel) }, sorteio: &sorteio).first
            let chance = quantidade / 100 * (fim == contexto.compassos ? 2 : 1)
            guard sorte < chance, let padrao = escolha?.padrao, !padrao.toques.isEmpty else { continue }
            let fimDaVirada = min(fim * Pulso.compasso, metrica.limite)
            // o silêncio do fim empurra a virada para trás em tempos inteiros
            let recuo = (fim * Pulso.compasso - fimDaVirada + Pulso.seminima - 1) / Pulso.seminima * 4
            let primeiroPasso = (fim - 1) * ClaveRitmica.passos - recuo
            let de = primeiroPasso + padrao.comeca
            guard de >= 0 else { continue }
            let comprimento = Double(ClaveRitmica.passos - padrao.comeca)
            let toques = padrao.toques.compactMap { toque -> ToqueDePeca? in
                guard toque.passo >= padrao.comeca, let (inicio, _) = metrica.janela(passo: primeiroPasso + toque.passo, passos: 1) else { return nil }
                // cresce até a chegada
                let andou = Double(toque.passo - padrao.comeca) / comprimento
                return ToqueDePeca(inicio: inicio, peca: toque.peca, forca: min(1, toque.forca * (0.8 + 0.25 * andou)), camada: .viradas)
            }
            viradas.append(ViradaGerada(janela: metrica.pulso(passo: de)..<max(metrica.pulso(passo: de) + 1, fimDaVirada), toques: toques, mantem: padrao.mantem))
        }
        return viradas
    }

    /// Sobrepõe a virada ao groove: dentro da janela só ficam as peças que ela mantém.
    static func sobrepor(_ viradas: [ViradaGerada], a groove: [ToqueDePeca]) -> [ToqueDePeca] {
        var toques = groove
        for virada in viradas {
            toques.removeAll { toque in virada.janela.contains(toque.inicio) && !virada.mantem.contains { toque.peca.pertence(a: $0) } }
            toques += virada.toques
        }
        return toques
    }

    /// A subida de caixa de um build: os toques dobram de velocidade conforme o fim chega, e a força cresce junto.
    static func rufo(_ contexto: ContextoMusical, peca: UIDDePeca, compassos: Int, forca: Double) -> [ToqueDePeca] {
        let metrica = AdaptacaoMetrica(contexto), total = min(compassos, contexto.compassos) * ClaveRitmica.passos
        guard total > 0 else { return [] }
        let de = contexto.compassos * ClaveRitmica.passos - total
        var toques: [ToqueDePeca] = []
        var passo = 0
        while passo < total {
            let andou = Double(passo) / Double(total)
            guard let (inicio, _) = metrica.janela(passo: de + passo, passos: 1) else { break }
            toques.append(ToqueDePeca(inicio: inicio, peca: peca, forca: forca * (0.35 + 0.65 * andou), camada: .viradas))
            passo += andou < 0.5 ? 4 : andou < 0.75 ? 2 : 1
        }
        return toques
    }
}
