import Foundation

/// O pedido de um instrumentista numa seção, já com os padrões preenchidos: 0 a 100 na escala da tela.
struct PedidoDeGeracao: Sendable, Hashable {
    var complexidade = 50.0
    var intensidade = 50.0
    var viradas = 50.0
    /// O ritmo que a parte segue; `nil` não segue ninguém.
    var segue: FonteDoRitmo?
    var memento = MementoDeSementes()
}

/// De quem um instrumentista copia o ritmo, na música original.
public enum FonteDoRitmo: String, Sendable, Hashable, CaseIterable { case voz, bateria }

/// Compõe a bateria camada a camada, na ordem do documento: a base, o sistema, os acentos, as viradas e a percussão. Cada camada tem o próprio
/// sorteio e não lê o resultado das outras, então gerar uma de novo deixa as demais como estavam.
struct GeradorDeBateria: Sendable {
    let estilo: EstiloMusical

    func gerar(_ contexto: ContextoMusical, pedido: PedidoDeGeracao) -> [ToqueDePeca] {
        let bateria = estilo.bateria, regras = bateria.regras
        let (x, y) = estilo.faixa.interno(complexidade: pedido.complexidade, intensidade: pedido.intensidade)
        let clave = pedido.segue.flatMap { $0 == .voz ? contexto.claves.voz : contexto.claves.bateria }
        let metrica = AdaptacaoMetrica(contexto)
        let lugar = "\(estilo.id)|\(contexto.assinatura)"

        func camada(_ qual: CamadaDaGeracao, relacao: GrafoDePadroes<PadraoDePecas>.RelacaoComAClave) -> [ToqueDePeca] {
            guard let grafo = bateria.grafo(qual) else { return [] }
            var sorteio = pedido.memento.sorteio(qual, contexto: lugar)
            let escolhas = grafo.caminhar(compassos: contexto.compassos, x: x, y: y, clave: clave, relacao: relacao,
                                          peso: { regras.peso(marcas: $0.marcas, papel: contexto.papel) }, sorteio: &sorteio)
            return escolhas.enumerated().flatMap { compasso, escolha in
                escolha.padrao.toques.compactMap { toque -> ToqueDePeca? in
                    guard toque.passo / ClaveRitmica.passos == escolha.parte % max(1, (escolha.padrao.compassos)) else { return nil }
                    let passo = compasso * ClaveRitmica.passos + toque.passo % ClaveRitmica.passos
                    return metrica.janela(passo: passo, passos: 1).map { ToqueDePeca(inicio: $0.inicio, peca: toque.peca, forca: toque.forca, camada: qual) }
                }
            }
        }

        var groove = camada(.base, relacao: .acompanha) + camada(.sistema, relacao: .acompanha) + camada(.acentos, relacao: .acompanha)
        var sorteioDaVirada = pedido.memento.sorteio(.viradas, contexto: lugar)
        let gerador = GeradorDeViradas(grafo: bateria.viradas, regras: regras)
        let viradas = gerador.gerar(contexto, x: x, y: y, quantidade: pedido.viradas, sorteio: &sorteioDaVirada)
        if contexto.papel == .build, pedido.viradas > 0, contexto.compassos >= 4 {
            groove += GeradorDeViradas.rufo(contexto, peca: .caixa, compassos: min(8, contexto.compassos / 2), forca: 0.5 + 0.4 * y)
        }
        groove = GeradorDeViradas.sobrepor(viradas, a: groove)
        groove += chegadas(contexto, viradas, regras)
        groove += camada(.percussao, relacao: .responde)
        return Self.semRepetidas(Self.comCabeca(groove, regras))
    }

    /// O prato (ou o que o estilo pedir) no primeiro tempo do drop e no compasso depois de cada virada.
    private func chegadas(_ contexto: ContextoMusical, _ viradas: [ViradaGerada], _ regras: [NoDoEstilo]) -> [ToqueDePeca] {
        let pecas = regras.flatMap { if case .viradas(_, let chegada) = $0 { chegada } else { [String]() } }.compactMap(UIDDePeca.init(nome:))
        var inicios = viradas.map { ($0.janela.upperBound + Pulso.compasso - 1) / Pulso.compasso * Pulso.compasso }.filter { $0 < contexto.fimMusical }
        if contexto.papel == .drop { inicios.insert(0, at: 0) }
        return inicios.flatMap { inicio in pecas.map { ToqueDePeca(inicio: inicio, peca: $0, forca: inicio == 0 ? 0.95 : 0.8, camada: .viradas) } }
    }

    private static func comCabeca(_ toques: [ToqueDePeca], _ regras: [NoDoEstilo]) -> [ToqueDePeca] {
        let reforco = regras.reduce(0.0) { if case .acentos(_, let cabeca) = $1 { max($0, cabeca) } else { $0 } }
        guard reforco > 0 else { return toques }
        return toques.map { toque in
            guard toque.inicio % (4 * Pulso.compasso) == 0 else { return toque }
            var forte = toque
            forte.forca = min(1, toque.forca * (1 + reforco))
            return forte
        }
    }

    /// Dois toques da mesma peça no mesmo pulso viram um, o mais forte.
    private static func semRepetidas(_ toques: [ToqueDePeca]) -> [ToqueDePeca] {
        var unicos: [Int: [ToqueDePeca]] = [:]
        for toque in toques {
            if let i = unicos[toque.inicio]?.firstIndex(where: { $0.peca == toque.peca }) {
                if unicos[toque.inicio]![i].forca < toque.forca { unicos[toque.inicio]![i] = toque }
            } else {
                unicos[toque.inicio, default: []].append(toque)
            }
        }
        return unicos.values.joined().sorted { ($0.inicio, $0.peca.bits) < ($1.inicio, $1.peca.bits) }
    }
}
