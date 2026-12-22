import Foundation

// Frente 3B: Drum Splitter (DrumSep Hybrid-Demucs MIT em CoreML FP16).
// Separa `drums.wav` nos 4 sub-stems (`kick.wav`, `snare.wav`, `toms.wav`, `cymbals.wav`) em float32 44,1 kHz estéreo, gravando
// atomicamente no cache isolado `stems/drumsep/<chave_do_drums_wav>/` (uniforme para htdemucs-cpp, htdemucs-coreml, htdemucs-roformer e
// stems prontos, sem jamais alterar `projeto/stems/`). Reaproveita integralmente `ModeloDeSeparacao` e `SeparacaoEmBlocos`.

public struct DivisorDeBateriaCoreML: Sendable {
    public let motor: MotorNativo
    public let caches: GerenciadorDeCaches
    public let separarDeNovo: Bool
    /// Abre o modelo; só é chamado depois da conferência da memória.
    public let carregarModelo: @Sendable () throws -> any ModeloDeSeparacao
    public let memoria: @Sendable () -> MemoriaDoSistema

    public init(motor: MotorNativo, caches: GerenciadorDeCaches, separarDeNovo: Bool = false,
                memoria: @escaping @Sendable () -> MemoriaDoSistema = { MemoriaDoSistema.atual() },
                carregarModelo: @escaping @Sendable () throws -> any ModeloDeSeparacao) {
        self.motor = motor
        self.caches = caches
        self.separarDeNovo = separarDeNovo
        self.memoria = memoria
        self.carregarModelo = carregarModelo
    }

    public static func temTodasAsPecas(em pasta: URL) -> Bool {
        let fm = FileManager.default
        return Stems.pecasDeBateria.allSatisfy { fm.fileExists(atPath: pasta.appendingPathComponent("\($0).wav").path) }
    }

    /// Divide `bateriaURL` (`drums.wav`) em `kick`, `snare`, `toms` e `cymbals` no cache isolado e devolve a pasta dos 4 sub-stems.
    public func dividir(_ bateriaURL: URL, progresso: @escaping @Sendable (Progresso) -> Void = { _ in }) async throws -> (pasta: URL, doCache: Bool) {
        let chave = try chaveDaMusica(bateriaURL)
        let destino = caches.pastaSubStemsDeBateria(chaveDoDrums: chave)
        if !separarDeNovo, Self.temTodasAsPecas(em: destino) { return (destino, true) }

        let drums = try await motor.converter(try await motor.decodificar(bateriaURL), taxa: SeparacaoEmBlocos.taxa, canais: 2)
        let n = drums.amostras
        let livre = memoria()
        try SeparacaoEmBlocos.conferirMemoria(amostras: n, memoria: livre)
        let modelo = try carregarModelo()
        let simultaneas = SeparacaoEmBlocos.simultaneas(modelo, amostras: n, limite: livre.limite)
        let pecas = try await SeparacaoEmBlocos.separar(drums, modelo: modelo, simultaneas: simultaneas, progresso: {
            progresso(Progresso(fracao: $0, etapa: "Dividindo bateria em peças (DrumSep CoreML)"))
        }, cancelado: { Task.isCancelled })

        let fm = FileManager.default
        let pai = destino.deletingLastPathComponent()
        try fm.createDirectory(at: pai, withIntermediateDirectories: true)
        let temporaria = pai.appendingPathComponent(".tmp_\(chave)_\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: temporaria) }
        do { try fm.createDirectory(at: temporaria, withIntermediateDirectories: true) }
        catch { throw ErroDePersistencia.gravacao(arquivo: temporaria.lastPathComponent, motivo: error.localizedDescription) }

        for (indice, nome) in Stems.pecasDeBateria.enumerated() {
            try Task.checkCancellation()
            let audio = try AudioNativo.construir(canais: 2, amostras: n, taxa: SeparacaoEmBlocos.taxa) { canal, buffer in
                let inicio = (2 * indice + canal) * n
                pecas.withUnsafeBufferPointer {
                    _ = buffer.update(fromContentsOf: UnsafeBufferPointer(rebasing: $0[inicio..<(inicio + n)]))
                }
            }
            try await motor.gravarWAV(audio, em: temporaria.appendingPathComponent("\(nome).wav"), bits: 32)
        }

        try Task.checkCancellation()
        do {
            if fm.fileExists(atPath: destino.path) { try fm.removeItem(at: destino) }
            try fm.moveItem(at: temporaria, to: destino)
        } catch {
            throw ErroDePersistencia.gravacao(arquivo: destino.lastPathComponent, motivo: error.localizedDescription)
        }
        return (destino, false)
    }
}
