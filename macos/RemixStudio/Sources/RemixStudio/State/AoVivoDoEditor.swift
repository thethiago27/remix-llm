import Foundation
import Observation
import RemixCore

/// A escuta ao vivo do editor: o plano da tela tocando, sem render a cada edição. Mover um loop, mudar um volume ou a ordem das seções só remonta a
/// partitura, na hora. O que depende do motor (a voz, a fonte, os efeitos) toca como era até a seção chegar, renderizada em segundo plano; quando as
/// edições param, um render completo devolve o som do master.
@Observable
final class AoVivoDoEditor {
    enum Estado: Equatable {
        /// Fora do editor, sem análise, com o motor em outro job ou com o plano reprovado.
        case parada
        /// O primeiro render da música: a escuta ainda é o último remix.
        case preparando
        case pronta
        /// As seções que mudaram estão no motor.
        case refazendo
        /// Tudo já soa como o plano; o render completo está acertando o master.
        case masterizando
        case falhou(String)
    }

    private(set) var estado = Estado.parada
    @ObservationIgnored weak var editor: EditorDoRemix?
    /// O modo Editor está na tela: fora dele, nada é renderizado.
    @ObservationIgnored private var ligada = false
    @ObservationIgnored private var completas: CamadasDaEscuta?
    @ObservationIgnored private var avulsas: [CamadasDaEscuta] = []
    /// Os sons no andamento de `completas`.
    @ObservationIgnored private var sons: [ChaveDoSom: SomDaEscuta] = [:]
    @ObservationIgnored private var montagem: MontagemDaEscuta?
    @ObservationIgnored private var tarefa: Task<Void, Never>?

    /// Junta os gestos seguidos num pedido só ao motor.
    private static let espera = Duration.milliseconds(150)
    /// Quanto as edições ficam paradas antes do render completo.
    private static let sossego = Duration.seconds(1)
    /// Acima disso, o render completo chega quase junto com as seções uma a uma.
    private static let maximoDeAvulsas = 4
    /// As seções avulsas guardadas, para o desfazer também ser na hora.
    private static let avulsasGuardadas = 6

    /// Há o que tocar ao vivo.
    var pronta: Bool { montagem != nil }
    /// Toca o master do render completo, sem nada por refazer.
    var assentada: Bool { montagem?.assentada ?? false }
    /// Quantas seções ainda soam como eram.
    var pendentes: Int { montagem?.pendentes.count ?? 0 }

    func ligar() {
        ligada = true
        planoMudou()
    }

    /// Saiu do editor: solta a memória das camadas.
    func desligar() {
        ligada = false
        descartar()
    }

    /// A música é outra (a análise ou os stems mudaram): nada do que foi renderizado serve.
    func descartar() {
        suspender()
        completas = nil
        avulsas = []
        sons = [:]
        montagem = nil
        editor?.escuta.soltarAoVivo()
    }

    /// Um job vai usar o motor: o render de fundo para, e o que já está pronto continua tocando.
    func suspender() {
        tarefa?.cancel()
        tarefa = nil
        estado = .parada
    }

    /// O plano da tela mudou, ou algo de que ele depende: toca a mudança já e pede ao motor o que faltar.
    func planoMudou() {
        guard ligada, let editor else { return }
        remontar(editor.documento)
        tarefa?.cancel()
        tarefa = nil
        guard editor.motivoDeNaoOuvir == nil else {
            estado = .parada
            return
        }
        let documento = editor.documento
        if completas?.tocam(documento) == true, montagem != nil {
            estado = .pronta
            return
        }
        estado = completas == nil ? .preparando : estado == .refazendo ? .refazendo : .pronta
        tarefa = Task { [weak self] in
            do { try await self?.acertar(documento) } catch {
                guard let self, !(error is CancellationError), !Task.isCancelled else { return }
                self.estado = .falhou(Pipeline.descrever(error))
            }
        }
    }

    /// Monta e publica `documento` com o que já está pronto. O fader em movimento passa um plano que ainda não é o da tela.
    func remontar(_ documento: DocumentoDoPlano) {
        guard let editor, let completas,
              let nova = MontagemDaEscuta.montar(documento, completas: completas, avulsas: avulsas, sons: sons, mixagem: editor.escuta.mixagem) else { return }
        montagem = nova
        editor.escuta.atualizarAoVivo(nova, picos: completas.picos, ciclo: ciclo(nova))
    }

    /// "Repetir a seção": a escolhida na timeline.
    private func ciclo(_ montagem: MontagemDaEscuta) -> Range<Int>? {
        guard let editor, editor.escuta.repetirSecao else { return nil }
        return editor.secaoEscolhida.flatMap { montagem.intervalo(daSecao: $0) }
    }

    /// Os passos que precisam da mesa, do mais rápido ao mais lento: os loops novos, as seções que mudaram e a música inteira.
    private func acertar(_ documento: DocumentoDoPlano) async throws {
        try await Task.sleep(for: Self.espera)
        guard let editor else { return }
        let mesa = try await editor.mesaAberta()
        try Task.checkCancellation()
        let texto = documento.texto
        if let completas, completas.mesmoAndamento(que: documento) {
            let prontos = try await mesa.sonsDaEscuta(texto)
            try Task.checkCancellation()
            sons.merge(prontos) { _, novo in novo }
            remontar(documento)
            let pendentes = montagem?.pendentes ?? []
            if !pendentes.isEmpty {
                estado = .refazendo
                if pendentes.count <= Self.maximoDeAvulsas {
                    // a que está mais perto da cabeça de leitura primeiro
                    let naCabeca = editor.cabeca.flatMap { GestosDaTimeline.secao(em: $0, documento.secoes)?.indice } ?? editor.secaoEscolhida ?? 0
                    for secao in pendentes.sorted(by: { abs($0 - naCabeca) < abs($1 - naCabeca) }) {
                        let camadas = try await mesa.camadasDaEscuta(texto, secao: secao)
                        try Task.checkCancellation()
                        avulsas = Array((avulsas + [camadas]).suffix(Self.avulsasGuardadas))
                        remontar(documento)
                    }
                }
            }
            if montagem?.pendentes.isEmpty == true { estado = .pronta }
            try await Task.sleep(for: Self.sossego)
            // as ferramentas do chat usam o mesmo motor: ele termina primeiro
            while editor.chat.respondendo { try await Task.sleep(for: Self.sossego) }
            if estado == .pronta { estado = .masterizando }
        } else if completas != nil {
            estado = .refazendo
        }
        let (camadas, prontos) = try await mesa.camadasDaEscuta(texto)
        try Task.checkCancellation()
        let primeira = completas == nil
        completas = camadas
        avulsas = []
        sons = prontos
        remontar(documento)
        estado = .pronta
        // quem está ouvindo uma prévia ou uma proposta do chat continua nela
        if primeira, editor.escuta.fonte == .remix { editor.ouvirAoVivo() }
    }
}
