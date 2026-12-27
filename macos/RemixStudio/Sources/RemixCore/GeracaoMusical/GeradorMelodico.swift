import Foundation

/// Compõe o baixo, as teclas e o pad: anda pelo grafo de padrões, aplica os nós do estilo na ordem em que estão escritos e concretiza.
struct GeradorMelodico: Sendable {
    let estilo: EstiloMusical
    let regras: EstiloMusical.Melodico
    let camada: CamadaDaGeracao

    init?(estilo: EstiloMusical, camada: CamadaDaGeracao) {
        self.estilo = estilo
        self.camada = camada
        switch camada {
        case .baixo: regras = estilo.baixo
        case .teclas: regras = estilo.teclas
        case .pad: regras = estilo.pad
        default: return nil
        }
    }

    private var tessitura: ClosedRange<Int> { (regras.tessitura.first ?? 28)...max(regras.tessitura.first ?? 28, regras.tessitura.last ?? 84) }

    func gerar(_ contexto: ContextoMusical, pedido: PedidoDeGeracao, marcaPreferida: String? = nil) -> (notas: [NotaMusical], envelopes: [EnvelopeDaParte]) {
        guard contexto.compassos > 0 else { return ([], []) }
        let (x, y) = estilo.faixa.interno(complexidade: pedido.complexidade, intensidade: pedido.intensidade)
        let clave = pedido.segue.flatMap { $0 == .voz ? contexto.claves.voz : contexto.claves.bateria }
        var sorteio = pedido.memento.sorteio(camada, contexto: "\(estilo.id)|\(contexto.assinatura)")
        let peso = { (p: PadraoMelodico) -> Double in
            guard !p.marcas.contains("figura") else { return 0 }
            let preferencia = marcaPreferida.map { p.marcas.contains($0) ? 4.0 : 0.25 } ?? 1
            return regras.regras.peso(marcas: p.marcas, papel: contexto.papel) * preferencia
        }
        // o baixo soa junto do ritmo seguido; as teclas respondem nos espaços
        var escolhas = regras.padroes.caminhar(compassos: contexto.compassos, x: x, y: y, clave: clave, relacao: camada == .baixo ? .acompanha : .responde,
                                               peso: peso, sorteio: &sorteio)
        inserirFiguras(&escolhas, x: x, y: y, contexto, &sorteio)
        var eventos = escrever(escolhas, contexto)
        for no in regras.regras {
            switch no {
            case .acentos(let antecipacao, let cabeca):
                eventos = RegraDosAcentos(antecipacao: antecipacao * (0.5 + x), cabeca: cabeca).aplicar(eventos, contexto, clave: clave, &sorteio)
            case .transicaoDeBaixo(let chance, let pesos):
                eventos = TransicoesDeBaixo(chance: chance * (0.4 + x), pesos: pesos).aplicar(eventos, contexto, &sorteio)
            default: break
            }
        }
        let notas = camada == .baixo ? linha(eventos, contexto) : acordes(eventos, contexto, &sorteio)
        let dinamica = 0.72 + 0.28 * y
        return (notas.map { nota in
            var nova = nota
            nova.forca = max(0.05, min(1, nota.forca * dinamica))
            return nova
        }, EnvelopeDaParte.gerar(regras.regras, contexto))
    }

    /// Troca o último compasso de algumas frases por uma figura do estilo.
    private func inserirFiguras(_ escolhas: inout [GrafoDePadroes<PadraoMelodico>.Escolha], x: Double, y: Double, _ contexto: ContextoMusical, _ sorteio: inout Pcg64) {
        guard let chance = regras.regras.compactMap({ if case .figuras(let c) = $0 { c } else { nil } }).first else { return }
        for k in stride(from: 3, to: escolhas.count, by: 4) {
            let sorte = sorteio.random()
            let figura = regras.padroes.caminhar(compassos: 1, x: x, y: y, peso: { $0.marcas.contains("figura") ? 1 : 0 }, sorteio: &sorteio).first
            // a figura leva até a frase seguinte: no fim da seção calma ela sobraria
            if sorte < chance * (0.4 + x), let figura, contexto.papel != .breakdown, contexto.papel != .breque { escolhas[k] = figura }
        }
    }

    private func escrever(_ escolhas: [GrafoDePadroes<PadraoMelodico>.Escolha], _ contexto: ContextoMusical) -> [EventoAbstrato] {
        let metrica = AdaptacaoMetrica(contexto), passos = ClaveRitmica.passos
        return escolhas.enumerated().flatMap { compasso, escolha in
            escolha.padrao.toques.compactMap { toque -> EventoAbstrato? in
                guard toque.passo / passos == escolha.parte,
                      let (inicio, duracao) = metrica.janela(passo: compasso * passos + toque.passo % passos, passos: toque.passos) else { return nil }
                return EventoAbstrato(inicio: inicio, duracao: duracao, forca: toque.forca, nota: toque.nota)
            }
        }
    }

    /// Uma nota de cada vez: a seguinte corta a anterior.
    private func linha(_ eventos: [EventoAbstrato], _ contexto: ContextoMusical) -> [NotaMusical] {
        let notas = ConcretizadorHarmonico(contexto: contexto, tessitura: tessitura, centro: regras.centro).concretizar(eventos)
        var saida: [NotaMusical] = []
        for nota in notas {
            if let ultima = saida.last {
                if ultima.inicio == nota.inicio { saida.removeLast() } else { saida[saida.count - 1].duracao = min(ultima.duracao, nota.inicio - ultima.inicio) }
            }
            saida.append(nota)
        }
        return saida
    }

    private func acordes(_ eventos: [EventoAbstrato], _ contexto: ContextoMusical, _ sorteio: inout Pcg64) -> [NotaMusical] {
        guard case .vozes(let aberturas, let maximo)? = regras.regras.first(where: { if case .vozes = $0 { true } else { false } }) else { return [] }
        let vozes = RegraDasVozes(contexto: contexto, aberturas: aberturas, maximo: maximo, tessitura: tessitura, centro: regras.centro).conduzir(&sorteio)
        let ligar = regras.regras.reduce(0.0) { if case .transicaoPolifonica(let chance) = $1 { chance } else { $0 } }
        var saida: [NotaMusical] = []
        for (i, evento) in eventos.enumerated() {
            // a antecipada toca o acorde que vem
            let antecipada = i + 1 < eventos.count && eventos[i + 1].articulacao == .ligada && eventos[i + 1].inicio == evento.inicio + evento.duracao
            let compasso = min(vozes.count - 1, (antecipada ? eventos[i + 1].inicio : evento.inicio) / Pulso.compasso)
            let abertura = vozes[compasso]
            guard !abertura.isEmpty else { continue }
            let alturas: [Int] = switch evento.nota {
            case .voz(let n): [abertura[(n - 1) % abertura.count]]
            case .referencia where antecipada:
                if case .voz(let n) = eventos[i + 1].nota { [abertura[(n - 1) % abertura.count]] } else { abertura }
            default: abertura
            }
            let sorte = sorteio.random()
            for altura in alturas {
                // a nota em comum com o acorde anterior continua soando, em vez de atacar de novo
                if sorte < ligar, evento.nota == .acordeInteiro, evento.duracao >= Pulso.compasso / 2,
                   let j = saida.lastIndex(where: { $0.altura == altura && $0.fim == evento.inicio && $0.duracao >= Pulso.compasso / 2 }) {
                    saida[j].duracao += evento.duracao
                } else {
                    saida.append(NotaMusical(inicio: evento.inicio, duracao: evento.duracao, altura: altura, forca: evento.forca, articulacao: evento.articulacao))
                }
            }
        }
        return saida.sorted { ($0.inicio, $0.altura) < ($1.inicio, $1.altura) }
    }
}
