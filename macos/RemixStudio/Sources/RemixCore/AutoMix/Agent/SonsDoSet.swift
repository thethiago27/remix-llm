import Foundation

/// Os loops do Catálogo de Sons para as camadas sobre as transições do set: a busca, na grade e nos dois tons da passagem, e os áudios do render.
public struct SonsDoSet: Sendable {
    let retrato: RetratoDoCatalogo
    let indice: IndiceDoCatalogo?

    public init(retrato: RetratoDoCatalogo, indice: IndiceDoCatalogo? = nil) {
        self.retrato = retrato
        self.indice = indice
    }

    public var vazio: Bool { !retrato.recursos.contains { $0.tipo == .loop } }

    /// Um loop com o que a camada precisa.
    struct Achado {
        let recurso: RecursoDeSom
        let papel: PapelDoLoop
        let semitons: Int
        /// De 0 a 1, com cada faixa; `nil` nos loops sem altura ou sem perfil.
        let compatibilidade: (a: Double, b: Double)?
        /// Quanto o loop estica no andamento de cada ponta da transição.
        let esticamento: (a: Double, b: Double)
    }

    private static let secoes = ["A", "B"].map { Secao(id: $0, rotulo: $0, compassoInicio: 0, compassos: 1, energia: 0, vocal: 0) }

    /// Os loops que servem à transição, do melhor para o pior. Fora da faixa de esticamento em uma das pontas, o loop não entra.
    func buscar(transicao i: Int, plano: MixPlan, papel: PapelDoLoop? = nil, tags: [String] = [], consulta: String = "", limite: Int = 5,
                somente id: String? = nil) -> [Achado] {
        guard plano.transitions.indices.contains(i) else { return [] }
        let a = plano.tracks[i], b = plano.tracks[i + 1]
        // o andamento da janela segue A; B a quase o dobro ou a metade entra na oitava dele, como no motor
        let razao = b.bpm / a.bpm
        let bpmB = b.bpm * (razao > 1.45 ? 0.5 : razao < 0.68 ? 2.0 : 1.0)
        var acordes: [String: [Acorde]] = [:]
        for (nome, t) in [("A", a), ("B", b)] {
            if let tom = (try? MusicalKey.parse(t.key))?.transposed(by: t.pitchShiftSemitones) {
                acordes[nome] = [Acorde(tonica: tom.tonic, qualidade: tom.mode == .minor ? .menor : .maior)]
            }
        }
        let c = ConsultaDeSons(tipo: .loop, papel: papel, termos: consulta.split(whereSeparator: \.isWhitespace).map(String.init), tags: tags,
                               secoes: Self.secoes, bpmAlvo: (a.bpm + bpmB) / 2, acordesPorSecao: acordes, limite: 0)
        let fonte = id.map { id in RetratoDoCatalogo(recursos: retrato.recursos.filter { $0.id == id }) } ?? retrato
        var achados: [Achado] = []
        for r in RanqueadorDeSons.buscar(c, no: fonte, indice: indice) where achados.count < limite {
            guard let bpm = r.recurso.bpmOriginal, bpm > 0 else { continue }
            let esticamento = (a: a.bpm / bpm, b: bpmB / bpm)
            guard (0.8...1.25).contains(esticamento.a), (0.8...1.25).contains(esticamento.b) else { continue }
            let papelDoLoop = papel ?? r.recurso.papelPadrao ?? .textura
            let ca = r.compatibilidadePorSecao["A"], cb = r.compatibilidadePorSecao["B"]
            achados.append(Achado(recurso: r.recurso, papel: papelDoLoop, semitons: papelDoLoop.ehTonal ? r.transposicao : 0,
                                  compatibilidade: ca.flatMap { x in cb.map { (x, $0) } }, esticamento: esticamento))
        }
        return achados
    }

    static func sha256(_ r: RecursoDeSom) -> String { TravaDeSons.sha256DoArquivo(r.urlCompleta) ?? "" }

    /// Os áudios das camadas do plano na taxa do render. Um som que sumiu ou não decodifica sai do render, com o aviso; o set não cai por isso.
    public func loopsDoRender(_ plano: MixPlan) -> (loops: [LoopDoCatalogoDoRender], avisos: [String]) {
        var loops: [LoopDoCatalogoDoRender] = [], avisos: [String] = [], vistos: Set<String> = []
        for camada in plano.layers where vistos.insert(camada.soundID).inserted {
            let nome = camada.name.isEmpty ? camada.soundID : camada.name
            guard let r = retrato.porID[camada.soundID], r.compassos > 0,
                  let audio = ResolvedorDeTimbres.decodificarSample(r.urlCompleta, taxaAlvo: Double(plano.master.sampleRate), duracaoMaximaS: 64,
                                                                   forcarEstereo: true) else {
                avisos.append("O loop “\(nome)” não está mais no Catálogo de Sons e ficou fora do render.")
                continue
            }
            if !camada.sha256.isEmpty, Self.sha256(r) != camada.sha256 {
                avisos.append("O arquivo do loop “\(nome)” mudou desde que o set foi montado; o render usa o atual.")
            }
            loops.append(LoopDoCatalogoDoRender(id: r.id, audio: audio, compassos: r.compassos, papel: camada.role))
        }
        return (loops, avisos)
    }
}

extension Pipeline {
    /// O Catálogo de Sons para um set (indexado na primeira vez); vazio se as fontes estão desligadas ou o índice não abre.
    public func sonsDoSet(_ preferencia: PreferenciaDeTimbres) async throws -> SonsDoSet {
        let (_, eventos) = AsyncStream<EventoDoJob>.makeStream(bufferingPolicy: .bufferingNewest(1))
        defer { eventos.finish() }
        let sessao = try await carregarSessaoDeSons(preferencia: preferencia, trava: nil, flagAtiva: true, exibirLog: false, eventos: eventos)
        return SonsDoSet(retrato: sessao.retrato, indice: sessao.indiceDeCatalogo)
    }
}
