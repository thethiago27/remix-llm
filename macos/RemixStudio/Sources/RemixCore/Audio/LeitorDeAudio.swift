import Foundation

/// Lê cada arquivo de áudio uma vez por job (mapeamento de 22/12, item 1.2). A análise, os detalhes, a grade neural, o pitch vocal, as
/// ferramentas do v2 e o render pedem os mesmos WAVs; sem o leitor, cada etapa decodificava de novo. Pedidos simultâneos do mesmo arquivo
/// esperam a mesma leitura.
///
/// A chave é o caminho com o tamanho e a data de modificação: um arquivo regravado no meio do job (a harmonia do HPSS, os stems de "Separar
/// de novo") é lido de novo. O leitor vive com o `ContextoDoJob`, e `esvaziar()` solta o que só as etapas de análise usavam antes do render.
public actor LeitorDeAudio {
    struct Arquivo: Hashable {
        let caminho: String
        let tamanho: Int
        let modificacao: Date?

        init(_ url: URL) {
            let padrao = url.standardizedFileURL
            let atributos = try? FileManager.default.attributesOfItem(atPath: padrao.path)
            caminho = padrao.path
            tamanho = (atributos?[.size] as? NSNumber)?.intValue ?? -1
            modificacao = atributos?[.modificationDate] as? Date
        }
    }

    struct Conversao: Hashable {
        let arquivo: Arquivo
        let taxa: Double
        let canais: Int
    }

    private let motor: MotorNativo
    private var lidos: [Arquivo: Task<AudioNativo, any Error>] = [:]
    private var convertidos: [Conversao: Task<AudioNativo, any Error>] = [:]

    public init(motor: MotorNativo) { self.motor = motor }

    /// O arquivo decodificado, na taxa e nos canais dele.
    public func decodificar(_ url: URL) async throws -> AudioNativo {
        let chave = Arquivo(url)
        let tarefa: Task<AudioNativo, any Error>
        if let existente = lidos[chave] {
            tarefa = existente
        } else {
            let motor = motor
            tarefa = Task { try await motor.decodificar(url) }
            lidos[chave] = tarefa
        }
        do {
            return try await Self.esperar(tarefa)
        } catch {
            if lidos[chave] == tarefa { lidos[chave] = nil }  // uma falha (ou o cancelamento) não fica guardada: o próximo pedido tenta de novo
            throw error
        }
    }

    /// O arquivo convertido como no `MotorNativo.converter` (`librosa.load(sr:mono:)`).
    public func converter(_ url: URL, taxa: Double, canais: Int) async throws -> AudioNativo {
        let chave = Conversao(arquivo: Arquivo(url), taxa: taxa, canais: canais)
        let tarefa: Task<AudioNativo, any Error>
        if let existente = convertidos[chave] {
            tarefa = existente
        } else {
            let motor = motor
            tarefa = Task { try await motor.converter(try await self.decodificar(url), taxa: taxa, canais: canais) }
            convertidos[chave] = tarefa
        }
        do {
            return try await Self.esperar(tarefa)
        } catch {
            if convertidos[chave] == tarefa { convertidos[chave] = nil }
            throw error
        }
    }

    /// `Stems.carregar(nome, SR)`: estéreo a 44.100 Hz.
    public func estereo(_ url: URL) async throws -> AudioNativo { try await converter(url, taxa: 44100, canais: 2) }

    /// Esquece o que foi lido. Os áudios que alguém ainda segura (os stems do render) continuam vivos; o resto volta para o sistema.
    public func esvaziar() {
        lidos.removeAll()
        convertidos.removeAll()
    }

    /// Espera a leitura compartilhada; o cancelamento de quem espera cancela a leitura (num job, todos os que esperam são cancelados juntos).
    private static func esperar(_ tarefa: Task<AudioNativo, any Error>) async throws -> AudioNativo {
        try await withTaskCancellationHandler { try await tarefa.value } onCancel: { tarefa.cancel() }
    }
}

extension MotorNativo {
    /// Pelo leitor do job quando há um; senão, direto do disco.
    nonisolated func decodificar(_ url: URL, via leitor: LeitorDeAudio?) async throws -> AudioNativo {
        if let leitor { return try await leitor.decodificar(url) }
        return try await decodificar(url)
    }

    /// Pelo leitor do job quando há um; senão, direto do disco e do conversor.
    nonisolated func converter(_ url: URL, taxa: Double, canais: Int, via leitor: LeitorDeAudio?) async throws -> AudioNativo {
        if let leitor { return try await leitor.converter(url, taxa: taxa, canais: canais) }
        return try await converter(try await decodificar(url), taxa: taxa, canais: canais)
    }
}
