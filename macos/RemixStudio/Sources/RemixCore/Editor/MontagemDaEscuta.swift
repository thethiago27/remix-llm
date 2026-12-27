import Foundation

/// O plano da tela montado com o que já está pronto: as camadas do motor cortadas por seção, na ordem de agora, e os loops postos na grade. É conta
/// de posição e ganho, sem render: por isso uma edição soa na hora.
public struct MontagemDaEscuta: Sendable {
    public let documento: DocumentoDoPlano
    public let trechos: [TrechoDaEscuta]
    /// Onde a música acaba, em amostras.
    public let fim: Int
    public let bpm: Double
    /// As seções que o motor ainda precisa renderizar; até lá, tocam como eram.
    public let pendentes: [Int]
    /// Toca o master do render completo: nada mudou desde ele.
    public let assentada: Bool

    /// Rampas em amostras: a entrada curta não come o ataque da batida; a saída acaba antes da emenda.
    private static let entrada = 32, saida = 220, emenda = 512

    /// `nil` quando o plano não abre, tem uma seção fora do formato ou mudou de BPM: a grade é outra, e o que tocava continua até o render novo.
    /// `toca` diz os buses que soam (o mudo e o solo).
    public static func montar(_ documento: DocumentoDoPlano, completas: CamadasDaEscuta, avulsas: [CamadasDaEscuta] = [], sons: [ChaveDoSom: SomDaEscuta],
                              mixagem: MixagemDaEscuta = MixagemDaEscuta()) -> MontagemDaEscuta? {
        guard documento.erro == nil, !documento.secoes.isEmpty, case .objeto(let plano)? = documento.json, plano["bpm"]?.comoNumero == completas.bpm else { return nil }
        if mixagem.neutra, let master = completas.master, completas.tocam(documento) {
            let tudo = TrechoDaEscuta(audio: master, posicao: 0, duracao: master.amostras)
            return MontagemDaEscuta(documento: documento, trechos: [tudo], fim: master.amostras, bpm: completas.bpm, pendentes: [], assentada: true)
        }
        return somar(documento, completas: completas, avulsas: avulsas, sons: sons, toca: mixagem.toca)
    }

    static func somar(_ documento: DocumentoDoPlano, completas: CamadasDaEscuta, avulsas: [CamadasDaEscuta] = [], sons: [ChaveDoSom: SomDaEscuta],
                      toca: (String) -> Bool) -> MontagemDaEscuta {
        var obra = Obra(bpm: completas.bpm)
        var pendentes: [Int] = []
        let raizInteira = ChaveDaEscuta.raiz(documento.json), raiz = ChaveDaEscuta.raizDasCamadas(raizInteira)
        // as avulsas são mais novas que o render completo, mas ele emenda melhor uma seção na outra: vem primeiro
        let prontas = ([completas] + avulsas.reversed()).map { $0.raizDasCamadas == raiz && $0.bpm == completas.bpm ? $0 : nil }
        var anterior: (camadas: Int, secao: Int)?
        for secao in documento.secoes {
            let (camada, volumes) = (ChaveDaEscuta.camada(secao.objeto), ChaveDaEscuta.volumes(secao.objeto))
            func serve(_ s: CamadasDaEscuta.Secao) -> Bool {
                s.camada == camada && CanalDoMixer.allCases.allSatisfy { (s.volumes[$0] ?? 1) > 0 || (volumes[$0] ?? 1) == 0 }
            }
            var achada: (camadas: Int, secao: Int)?
            for (k, camadas) in prontas.enumerated() where achada == nil {
                guard let camadas else { continue }
                let candidatas = camadas.secoes.indices.filter { serve(camadas.secoes[$0]) }
                // a que vem logo depois da que acabou de tocar emenda sem corte
                let seguinte = anterior.flatMap { $0.camadas == k ? $0.secao + 1 : nil }
                achada = (candidatas.first { $0 == seguinte } ?? candidatas.min { abs($0 - secao.indice) < abs($1 - secao.indice) }).map { (k, $0) }
            }
            if achada == nil {
                pendentes.append(secao.indice)
                let nomes = completas.secoes.map(\.nome)
                let mesma = nomes.indices.contains(secao.indice) && nomes[secao.indice] == secao.nome ? secao.indice : nomes.firstIndex(of: secao.nome)
                achada = (mesma ?? (nomes.indices.contains(secao.indice) ? secao.indice : nil)).map { (0, $0) }
            }
            if let achada {
                let camadas = achada.camadas == 0 ? completas : prontas[achada.camadas] ?? completas
                obra.camadas(camadas, achada, de: secao) { canal in
                    guard toca(canal) else { return 0 }
                    guard let doMixer = CanalDoMixer.allCases.first(where: { $0.bus == canal }), let gravado = camadas.secoes[achada.secao].volumes[doMixer],
                          gravado > 0 else { return completas.nivelamento }
                    return completas.nivelamento * (volumes[doMixer] ?? 1) / gravado
                }
            }
            anterior = achada
            obra.sons(da: secao, sons, raiz: raizInteira) { som in
                guard toca(som.bus) else { return 0 }
                guard som.bus == "sintes" else { return completas.nivelamento }
                // sem loop harmônico no render, o nível é o do motor: 2 dB abaixo da bateria com o baixo
                let automatico = completas.ganhoDosSintes ?? completas.rmsDaBase.flatMap { base in
                    base > 0 && som.rms > 0 ? min(8, max(0.1, base * pow(10, -2.0 / 20) / som.rms)) : nil
                }
                return completas.nivelamento * (automatico ?? 1)
            }
        }
        let total = documento.secoes.reduce(0) { $0 + $1.compassos }
        obra.acabar()
        let fim = max(GradeDaEscuta.amostra(total, completas.bpm), obra.trechos.map(\.fim).max() ?? 0)
        return MontagemDaEscuta(documento: documento, trechos: obra.trechos, fim: fim, bpm: completas.bpm, pendentes: pendentes, assentada: false)
    }

    /// Para onde vai o ponto que toca quando `self` entra no lugar de `antiga`: a seção que ele ouvia, onde ela estiver agora.
    public func acompanhar(_ posicao: Int, de antiga: MontagemDaEscuta) -> (escala: Double, deslocamento: Int) {
        let escala = antiga.bpm / bpm
        let compasso = Double(posicao) / GradeDaEscuta.taxa * antiga.bpm / 240 + 1e-6
        guard let ouvida = antiga.documento.secoes.last(where: { Double($0.inicio) <= compasso }) else { return (escala, 0) }
        let secoes = documento.secoes
        func maisPerto(_ iguais: (DocumentoDoPlano.Secao) -> Bool) -> DocumentoDoPlano.Secao? {
            secoes.filter(iguais).min { abs($0.indice - ouvida.indice) < abs($1.indice - ouvida.indice) }
        }
        let mesma = maisPerto { $0.objeto == ouvida.objeto }
            ?? secoes.first { $0.indice == ouvida.indice && ($0.nome == ouvida.nome || secoes.count == antiga.documento.secoes.count) }
            ?? maisPerto { $0.nome == ouvida.nome }
        guard let mesma else { return (escala, 0) }
        let antes = (Double(GradeDaEscuta.amostra(ouvida.inicio, antiga.bpm)) * escala).rounded()
        return (escala, GradeDaEscuta.amostra(mesma.inicio, bpm) - Int(antes))
    }

    /// As amostras em que a seção toca, para repeti-la.
    public func intervalo(daSecao indice: Int) -> Range<Int>? {
        documento.secoes.first { $0.indice == indice }.map { GradeDaEscuta.amostra($0.inicio, bpm)..<GradeDaEscuta.amostra($0.inicio + $0.compassos, bpm) }
    }

    // MARK: Obra

    /// Os trechos em montagem. Uma camada que segue de uma seção para a outra, na ordem em que foi renderizada, é um trecho só: a emenda não existe.
    private struct Obra {
        let bpm: Double
        var trechos: [TrechoDaEscuta] = []
        /// O trecho aberto de cada canal, e se ele chegou ao fim da última seção do render dele.
        private var abertos: [String: (trecho: TrechoDaEscuta, noFim: Bool)] = [:]

        init(bpm: Double) { self.bpm = bpm }

        private func amostra(_ compasso: Int) -> Int { GradeDaEscuta.amostra(compasso, bpm) }

        mutating func camadas(_ camadas: CamadasDaEscuta, _ onde: (camadas: Int, secao: Int), de secao: DocumentoDoPlano.Secao, ganho: (String) -> Double) {
            let origem = camadas.secoes[onde.secao]
            let (inicio, fim) = (amostra(secao.inicio), amostra(secao.inicio + secao.compassos))
            let (daFonte, ateNaFonte) = (amostra(origem.inicio), amostra(origem.inicio + origem.compassos))
            for canal in CamadasDaEscuta.canais.keys.sorted() {
                guard let audio = camadas.audios[canal] else {
                    fechar(canal)
                    continue
                }
                let g = Float(ganho(canal))
                let noFim = onde.secao == camadas.secoes.count - 1 && secao.compassos >= origem.compassos
                // uma seção esticada só tem som até onde a do render ia
                let ate = secao.compassos > origem.compassos ? min(fim, inicio + ateNaFonte - daFonte) : fim
                var posicao = inicio
                // o áudio aberto já está no ponto em que esta seção começa: segue sem emenda (a grade arredonda em até uma amostra)
                if let aberto = abertos[canal]?.trecho, aberto.audio === audio, abs(aberto.inicioNaFonte + inicio - aberto.posicao - daFonte) <= 1 {
                    if aberto.ganho == g {
                        abertos[canal] = (Self.ate(ate, aberto), noFim)
                    } else {
                        // o mesmo som com outro volume: as duas pontas se cruzam
                        var velho = Self.ate(inicio + emenda, aberto)
                        velho.fadeSaida = max(0, velho.fim - inicio)
                        trechos.append(velho)
                        abertos[canal] = (Self.ate(ate, TrechoDaEscuta(audio: audio, inicioNaFonte: aberto.inicioNaFonte + inicio - aberto.posicao, posicao: inicio,
                                                                       duracao: 0, ganho: g, fadeEntrada: emenda)), noFim)
                    }
                    posicao = ate
                }
                // a seção esticada repete o que já existe até o render dela chegar
                while fim - posicao > 1 || posicao == inicio {
                    fechar(canal)
                    guard daFonte < audio.amostras, ateNaFonte > daFonte else { break }
                    let trecho = TrechoDaEscuta(audio: audio, inicioNaFonte: daFonte, posicao: posicao, duracao: 0, ganho: g, fadeEntrada: posicao == 0 ? 0 : entrada)
                    posicao = secao.compassos > origem.compassos ? min(fim, posicao + ateNaFonte - daFonte) : fim
                    abertos[canal] = (Self.ate(posicao, trecho), noFim)
                }
            }
        }

        /// Estica ou corta o trecho até `fim`, sem passar do áudio dele.
        private static func ate(_ fim: Int, _ trecho: TrechoDaEscuta) -> TrechoDaEscuta {
            var novo = trecho
            novo.duracao = max(0, min(fim - trecho.posicao, trecho.audio.amostras - trecho.inicioNaFonte))
            return novo
        }

        private mutating func fechar(_ canal: String) {
            guard var (trecho, _) = abertos.removeValue(forKey: canal), trecho.duracao > 0 else { return }
            trecho.fadeSaida = saida
            trechos.append(trecho)
        }

        /// O fim da música: a camada que acaba onde o render acabava leva a cauda dele.
        mutating func acabar() {
            for (canal, aberto) in abertos.sorted(by: { $0.key < $1.key }) {
                if aberto.noFim {
                    abertos[canal] = nil
                    trechos.append(Self.ate(.max / 2, aberto.trecho))
                } else {
                    fechar(canal)
                }
            }
            trechos.removeAll { $0.duracao <= 0 || $0.ganho == 0 }
        }

        mutating func sons(da secao: DocumentoDoPlano.Secao, _ prontos: [ChaveDoSom: SomDaEscuta], raiz: ObjetoJSON, ganho: (SomDaEscuta) -> Double) {
            guard let lida = try? SecaoDoPlano(json: .objeto(secao.objeto), rotulo: secao.nome) else { return }
            // no breque e na pausa antes do drop, a base para
            let corte = Self.tempoDoCorte(secao.objeto, lida).map { GradeDaEscuta.amostra(Double(secao.inicio + secao.compassos) - $0 / 4, bpm) }
            for loop in lida.loops {
                guard let som = prontos[ChaveDoSom(id: loop.id, papel: loop.papel)], som.compassos > 0 else { continue }
                let intervalo = loop.intervalo(naSecaoDe: secao.compassos)
                let (primeiro, ultimo) = (secao.inicio + intervalo.lowerBound - 1, secao.inicio + intervalo.upperBound)
                let fim = min(amostra(ultimo), corte ?? .max)
                for compasso in stride(from: primeiro, to: ultimo, by: som.compassos) {
                    let posicao = amostra(compasso)
                    let duracao = min(som.audio.amostras, fim - posicao)
                    guard duracao > 0 else { break }
                    trechos.append(TrechoDaEscuta(audio: som.audio, posicao: posicao, duracao: duracao, ganho: Float(ganho(som) * loop.volume),
                                                  fadeEntrada: compasso == primeiro ? saida : 0, fadeSaida: posicao + duracao == fim ? saida : 0))
                }
            }
            for musico in lida.instrumentos {
                guard let som = prontos[.musico(musico, na: secao.objeto, raiz: raiz)]
                    ?? prontos[.ultimo(musico.tipo, secao: secao.indice, compassos: secao.compassos)] else { continue }
                // a cauda passa do fim da seção; na pausa e no breque, a base para com os loops
                let posicao = amostra(secao.inicio), duracao = min(som.audio.amostras, (corte ?? .max) - posicao)
                guard duracao > 0 else { continue }
                trechos.append(TrechoDaEscuta(audio: som.audio, posicao: posicao, duracao: duracao, ganho: Float(ganho(som) * musico.volume),
                                              fadeSaida: duracao < som.audio.amostras ? saida : 0))
            }
            for batida in lida.batidas {
                guard let som = prontos[ChaveDoSom(id: batida.id, papel: nil)], som.compassos == 0 else { continue }
                let base = amostra(secao.inicio + batida.compasso - 1)
                let posicao = base + Int((((batida.tempo - 1) / 4) * Double(amostra(secao.inicio + batida.compasso) - base)).rounded())
                trechos.append(TrechoDaEscuta(audio: som.audio, posicao: max(0, posicao), duracao: som.audio.amostras, ganho: Float(ganho(som) * batida.volume)))
            }
        }

        /// Quantos tempos antes do fim da seção a base para.
        private static func tempoDoCorte(_ objeto: ObjetoJSON, _ secao: SecaoDoPlano) -> Double? {
            if case .objeto(let breque)? = objeto["breque"], let tempos = breque["tempos"]?.comoNumero, tempos > 0 { return tempos }
            return secao.fx.contains(.pausaAntesDoDrop) ? 1 : nil
        }
    }
}
