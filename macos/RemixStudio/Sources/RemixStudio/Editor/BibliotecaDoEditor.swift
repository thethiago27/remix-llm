import Foundation
import Observation
import RemixCore

/// A biblioteca de loops na tela: o filtro, os resultados e a busca, que roda fora da thread principal a cada mudança do filtro ou da seção.
@Observable
final class BibliotecaDoEditor {
    /// Como um som toca na biblioteca.
    enum ModoDeOuvir: String, CaseIterable, Identifiable {
        case noRemix = "No tom do remix"
        case porCima = "Por cima do remix"
        case original = "Como é"

        var id: String { rawValue }
    }

    var modoDeOuvir = ModoDeOuvir.noRemix
    var filtro = FiltroDaBiblioteca() { didSet { if filtro != oldValue { buscar() } } }
    private(set) var itens: [ItemDaBiblioteca] = []
    /// Quantos sons passam no filtro; a lista mostra só os primeiros.
    private(set) var total = 0
    private(set) var generos: [String] = []
    private(set) var instrumentos: [String] = []
    private(set) var pacotes: [String] = []
    /// O catálogo já foi lido (e pode estar vazio).
    private(set) var pronta = false
    private(set) var contexto = ContextoDaBiblioteca.vazio
    private var biblioteca: BibliotecaDeLoops?
    @ObservationIgnored private var indice: IndiceDoCatalogo?
    @ObservationIgnored private var busca: Task<Void, Never>?

    var vazia: Bool { pronta && (biblioteca?.retrato.recursos.isEmpty ?? true) }

    /// O catálogo foi lido de novo.
    func abrir(_ sons: SonsDoCatalogoAberto) {
        indice = sons.indice
        Task {
            biblioteca = await foraDaTela { BibliotecaDeLoops(retrato: sons.retrato) }
            pronta = true
            await lerOpcoes()
            buscar()
        }
    }

    /// O plano ou a seção escolhida mudou: a combinação e a ordem mudam junto.
    func mudarContexto(_ novo: ContextoDaBiblioteca) {
        guard novo != contexto else { return }
        contexto = novo
        buscar()
    }

    func som(_ id: String) -> RecursoDeSom? { biblioteca?.retrato.porID[id] }

    /// Os loops que o chat mostrou, com a combinação de agora.
    func itens(ids: [String]) async -> [ItemDaBiblioteca] {
        guard let biblioteca else { return [] }
        let (contexto, indice) = (contexto, indice)
        // sem o perfil guardado, a combinação decodifica o loop
        return await foraDaTela { biblioteca.itens(ids: ids, contexto: contexto, indice: indice) }
    }

    private func buscar() {
        guard let biblioteca else { return }
        busca?.cancel()
        let (filtro, contexto, indice) = (filtro, contexto, indice)
        busca = Task {
            // a digitação e o arrasto de um campo disparam várias mudanças seguidas
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            let achados = await foraDaTela { biblioteca.listar(filtro, contexto: contexto, indice: indice) }
            guard !Task.isCancelled else { return }
            itens = achados.itens
            total = achados.total
        }
    }

    /// Troca entre loops e batidas: os filtros de uma lista não existem na outra.
    func escolher(_ tipo: TipoDeRecurso) {
        guard tipo != filtro.tipo else { return }
        var novo = FiltroDaBiblioteca(tipo: tipo, texto: filtro.texto)
        novo.fonte = nil
        filtro = novo
        Task { await lerOpcoes() }
    }

    private func lerOpcoes() async {
        guard let biblioteca else { return }
        let tipo = filtro.tipo
        let lidas = await foraDaTela {
            [TagsDeSom.Faceta.genero, .subcategoria, .pacote].map { biblioteca.opcoes($0, tipo: tipo).map(\.valor) }
        }
        guard tipo == filtro.tipo else { return }
        (generos, instrumentos, pacotes) = (lidas[0], lidas[1], lidas[2])
    }
}

extension PapelDoLoop {
    /// O nome do papel na tela.
    var rotulo: String {
        switch self {
        case .percussao: "Percussão"
        case .bateria: "Bateria"
        case .baixo: "Baixo"
        case .harmonico: "Harmonia"
        case .textura: "Textura"
        }
    }

    var simbolo: String {
        switch self {
        case .percussao: "circle.grid.2x1"
        case .bateria: "circle.circle"
        case .baixo: "waveform.path"
        case .harmonico: "pianokeys"
        case .textura: "cloud"
        }
    }
}
