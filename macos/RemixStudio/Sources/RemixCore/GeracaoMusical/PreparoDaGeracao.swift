import Foundation

/// Uma parte pronta para tocar: um músico numa seção, com as notas dela.
public struct ParteGerada: Sendable, Hashable {
    /// O índice da seção no plano.
    public var secao: Int
    public var tipo: TipoDeInstrumento
    public var timbre: String
    public var estilo: String
    public var volume: Double
    public var notas: [NotaMusical]
    public var envelopes: [EnvelopeDaParte]
    /// Os controles do timbre no estilo, de 0 a 1, e os de cada peça da bateria.
    public var macros: [String: Double] = [:]
    public var macrosDasPecas: [String: [String: Double]] = [:]
    /// A semente do toque (a variação humana e os ruídos), em 53 bits.
    public var sementeDoToque: UInt64
    /// Onde a música para dentro da seção, em pulsos.
    public var fimMusical: Int
}

/// A primeira camada: transforma o plano e a análise no que os geradores leem, seção por seção.
public struct PreparoDaGeracao: Sendable {
    public let plano: Plano
    public let analise: Analise
    private let harmonia: [String: [Acorde]]
    private let claves: ClavesDaMusica
    private let tom: Tonalidade

    public init(plano: Plano, analise: Analise, detalhes: DetalhesDaAnalise? = nil, claves: ClavesDaMusica = .init()) {
        self.plano = plano
        self.analise = analise
        self.claves = claves
        harmonia = PerfilHarmonico.acordesPorSecao(analise: analise, detalhes: detalhes, transporSemitons: plano.transporSemitons)
        tom = PerfilHarmonico.tomEfetivo(tomDoPlano: plano.tom, analise: analise, transporSemitons: plano.transporSemitons)
    }

    func contexto(_ i: Int) -> ContextoMusical {
        let secao = plano.secoes[i], fonte = fonteDaHarmonia(i)
        let papel = PapelDaSecao.de(secao.nome)
        return ContextoMusical(bpm: plano.bpm, suingue: plano.swing, compassos: secao.compassos, papel: papel, tom: tom, acordes: acordes(secao, fonte: fonte),
                               claves: claves.porSecao[fonte?.id ?? ""] ?? .init(), temposMudos: Self.temposMudos(secao),
                               assinatura: "\(fonte?.rotulo ?? "-")|\(papel.rawValue)|\(secao.compassos)")
    }

    /// A seção da música que dá a harmonia: a do plano ou, numa seção sem fonte, a mais forte da música que tem acordes. Não olha as vizinhas:
    /// um preview de uma seção só toca o mesmo que o remix inteiro.
    private func fonteDaHarmonia(_ i: Int) -> Secao? {
        analise.secao(plano.secoes[i].fonte) ?? analise.secoes.filter { harmonia[$0.id]?.contains { $0.tonica >= 0 } ?? false }
            .max { ($0.energia + 0.5 * $0.vocal, -$0.compassoInicio) < ($1.energia + 0.5 * $1.vocal, -$1.compassoInicio) }
    }

    private func acordes(_ secao: SecaoDoPlano, fonte: Secao?) -> [ContextoMusical.AcordeDoCompasso] {
        guard let fonte, let daFonte = harmonia[fonte.id], daFonte.contains(where: { $0.tonica >= 0 }) else { return [] }
        // o mesmo ciclo do motor: um vocal em loop repete só os primeiros compassos da fonte
        let ciclo = max(1, min(daFonte.count, secao.vocal == .loop ? secao.loopCompassos : secao.vocal == .stutter ? 2 : daFonte.count))
        var anterior = daFonte.first { $0.tonica >= 0 }!
        return (0..<max(1, secao.compassos)).map { k in
            let acorde = daFonte[k % ciclo]
            if acorde.tonica >= 0 { anterior = acorde }
            let medido = fonte.compassoInicio + k % ciclo
            let nota = acorde.tonica >= 0 && analise.notasBaixo.indices.contains(medido) ? analise.notasBaixo[medido] : -1
            return .init(anterior, baixo: nota >= 0 ? Self.baixo(nota + plano.transporSemitons, em: anterior) : nil)
        }
    }

    /// O baixo medido só troca a tônica quando é a terça ou a quinta do acorde: fora disso a medida errou mais do que acertou.
    private static func baixo(_ nota: Int, em acorde: Acorde) -> Int? {
        let classe = ((nota % 12) + 12) % 12
        return PerfilHarmonico.notasDoAcorde(acorde).contains(classe) ? classe : nil
    }

    static func temposMudos(_ secao: SecaoDoPlano) -> Double {
        let doBreque = secao.camposDoFormato2["breque"]?.campo("tempos")?.comoNumero ?? 0
        return max(doBreque, secao.fx.contains(.pausaAntesDoDrop) || secao.fx.contains(.paradaDeFita) ? 1 : 0)
    }

    /// Os 0 a 100 de quem não escolheu: saem do papel da seção e da energia da fonte.
    func pedido(_ instrumento: InstrumentoDoPlano, naSecao i: Int) -> PedidoDeGeracao {
        let secao = plano.secoes[i], energia = fonteDaHarmonia(i)?.energia ?? 0.5
        let (complexidade, intensidade): (Double, Double) = switch PapelDaSecao.de(secao.nome) {
        case .drop: (58, 82)
        case .build: (48, 62)
        case .intro, .outro: (28, 40)
        case .breakdown: (25, 22)
        case .breque: (20, 18)
        case .virada: (60, 60)
        case .outra: (42, 50)
        }
        return PedidoDeGeracao(complexidade: instrumento.complexidade.map(Double.init) ?? complexidade,
                               intensidade: instrumento.intensidade.map(Double.init) ?? max(0, min(100, intensidade + 16 * (energia - 0.5))),
                               viradas: instrumento.viradas.map(Double.init) ?? 45, segue: instrumento.segue,
                               memento: plano.memento.sobrescrito(por: instrumento.memento))
    }

    /// As notas de um músico numa seção.
    public func parte(_ instrumento: InstrumentoDoPlano, naSecao i: Int) -> ParteGerada? {
        let id = instrumento.estilo ?? EstilosMusicais.padrao(do: plano.kit)
        guard plano.secoes.indices.contains(i), let estilo = EstilosMusicais.estilo(id) else { return nil }
        let contexto = contexto(i), pedido = pedido(instrumento, naSecao: i)
        var notas: [NotaMusical] = [], envelopes: [EnvelopeDaParte] = [], macros: [String: Double] = [:]
        let timbre: String
        switch instrumento.tipo {
        case .bateria:
            timbre = instrumento.timbre ?? estilo.bateria.kit
            notas = GeradorDeBateria(estilo: estilo).gerar(contexto, pedido: pedido).map {
                NotaMusical(inicio: $0.inicio, duracao: Pulso.passo, altura: $0.peca.notaGM, forca: $0.forca, peca: $0.peca)
            }
        case .baixo, .teclas, .pad:
            guard let camada = CamadaDaGeracao(rawValue: instrumento.tipo.rawValue), let gerador = GeradorMelodico(estilo: estilo, camada: camada) else { return nil }
            timbre = instrumento.timbre ?? gerador.regras.timbre
            macros = gerador.regras.macros?[timbre] ?? [:]
            // a corda dedilhada pede o dedilhado; o pad, a cama
            let marca = instrumento.tipo == .pad && timbre == "corda_dedilhada" ? "dedilhado" : nil
            (notas, envelopes) = gerador.gerar(contexto, pedido: pedido, marcaPreferida: marca)
        }
        return ParteGerada(secao: i, tipo: instrumento.tipo, timbre: timbre, estilo: id, volume: instrumento.volume, notas: notas, envelopes: envelopes, macros: macros,
                           sementeDoToque: pedido.memento.semente(.toque, contexto: "\(id)|\(instrumento.tipo.rawValue)|\(timbre)|\(contexto.assinatura)"),
                           fimMusical: contexto.fimMusical)
    }

    /// Todas as partes do plano, na ordem das seções; `incluir` limita as seções.
    public func partes(incluir: (Int) -> Bool = { _ in true }) -> [ParteGerada] {
        plano.secoes.indices.filter(incluir).flatMap { i in plano.secoes[i].instrumentos.compactMap { parte($0, naSecao: i) } }
    }

    /// Baixo e acordes de um plano que não escalou nenhum músico, para o produtor abrir no projeto dele: não tocam no remix.
    public func sugestoes() -> [ParteGerada] {
        guard !plano.temInstrumentos else { return [] }
        return plano.secoes.indices.flatMap { i in [.baixo, .teclas].compactMap { parte(InstrumentoDoPlano(tipo: $0), naSecao: i) } }
    }
}
