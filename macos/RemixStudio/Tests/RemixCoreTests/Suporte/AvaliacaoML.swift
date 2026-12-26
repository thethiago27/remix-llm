import CryptoKit
import Darwin
import Foundation

// Protocolo comum das frentes de ML de áudio (docs/superpowers/specs/2026-12-26-ml-de-audio-fases-1-e-3-design.md). Os insumos são locais e
// autorizados, ficam fora do git em `.stems/avaliacao-ml/<frente>/` e chegam por um `manifesto.json` conferido antes de qualquer medida.

enum AvaliacaoML {
    private static let ambiente = ProcessInfo.processInfo.environment

    /// As medições com modelos e músicas de verdade são opt-in.
    static let ligada = ambiente["REMIX_ML_REAL"] == "1"

    /// `REMIX_AVALIACAO_ML` ou `.stems/avaliacao-ml` do repositório.
    static let raiz: URL = {
        if let pasta = ambiente["REMIX_AVALIACAO_ML"], !pasta.isEmpty { return URL(fileURLWithPath: pasta, isDirectory: true) }
        return Referencias.repositorio.appendingPathComponent(".stems/avaliacao-ml", isDirectory: true)
    }()

    static func temManifesto(_ frente: String) -> Bool {
        FileManager.default.fileExists(atPath: raiz.appendingPathComponent("\(frente)/manifesto.json").path)
    }

    /// A partição medida (`REMIX_ML_PARTICAO`). Sem a variável, a de desenvolvimento: a de teste é reservada para a decisão.
    static let particao = ambiente["REMIX_ML_PARTICAO"].flatMap(ParticaoDaAvaliacao.init(rawValue:)) ?? .desenvolvimento

    /// O nome da execução (`REMIX_ML_EXECUCAO`) ou a data, para cada medida ter a sua pasta.
    static let execucao: String = {
        if let nome = ambiente["REMIX_ML_EXECUCAO"], !nome.isEmpty { return nome }
        return Date.now.formatted(.verbatim("\(year: .defaultDigits)\(month: .twoDigits)\(day: .twoDigits)-\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))\(minute: .twoDigits)\(second: .twoDigits)",
                                            timeZone: .current, calendar: .current))
    }()

    static func sha256(_ arquivo: URL) throws -> String {
        let leitor = try FileHandle(forReadingFrom: arquivo)
        defer { try? leitor.close() }
        var hasher = SHA256()
        while let bloco = try leitor.read(upToCount: 1 << 20), !bloco.isEmpty { hasher.update(data: bloco) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

enum ParticaoDaAvaliacao: String, Codable, Sendable { case desenvolvimento, teste }

enum ErroDaAvaliacaoML: Error, Equatable {
    case frenteErrada(String)
    case versaoDesconhecida(Int)
    case idRepetido(String)
    case semAutorizacao(String)
    case origemEmDuasParticoes(String)
    case caminhoInvalido(String)
    case arquivoNaoConfere(String)
    case execucaoRepetida(String)
}

/// O `manifesto.json` de uma frente. `Anotacoes` é o que cada frente marca nas faixas.
struct ManifestoDeAvaliacao<Anotacoes: Codable & Sendable>: Sendable {
    struct Arquivo: Codable, Sendable {
        let caminho: String
        let bytes: Int
        let sha256: String
        let taxa: Double
        let canais: Int
        let duracao: Double
    }

    struct Faixa: Codable, Sendable {
        /// Um ID anônimo: o relatório nunca leva o nome da música.
        let id: String
        /// A obra e a gravação de origem. Todas as versões e todos os trechos dela ficam na mesma partição.
        let grupo: String
        let particao: ParticaoDaAvaliacao
        /// Por que o material pode ser usado aqui.
        let autorizacao: String
        let arquivos: [String: Arquivo]
        let anotacoes: Anotacoes
    }

    private struct Conteudo: Codable {
        let versao: Int
        let frente: String
        let faixas: [Faixa]
    }

    let pasta: URL
    let sha256: String
    let faixas: [Faixa]

    func faixas(_ particao: ParticaoDaAvaliacao) -> [Faixa] { faixas.filter { $0.particao == particao } }

    func url(_ faixa: Faixa, _ arquivo: String) -> URL? { faixa.arquivos[arquivo].map { pasta.appendingPathComponent($0.caminho) } }

    /// Lê e confere tudo antes de devolver: as partições, as autorizações e o tamanho e o SHA-256 de cada arquivo.
    static func ler(frente: String, raiz: URL = AvaliacaoML.raiz) throws -> Self {
        let pasta = raiz.appendingPathComponent(frente, isDirectory: true)
        let arquivo = pasta.appendingPathComponent("manifesto.json")
        let conteudo = try JSONDecoder().decode(Conteudo.self, from: Data(contentsOf: arquivo))
        guard conteudo.frente == frente else { throw ErroDaAvaliacaoML.frenteErrada(conteudo.frente) }
        guard conteudo.versao == 1 else { throw ErroDaAvaliacaoML.versaoDesconhecida(conteudo.versao) }
        var ids = Set<String>(), particoes: [String: ParticaoDaAvaliacao] = [:]
        for faixa in conteudo.faixas {
            guard ids.insert(faixa.id).inserted else { throw ErroDaAvaliacaoML.idRepetido(faixa.id) }
            guard !faixa.autorizacao.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ErroDaAvaliacaoML.semAutorizacao(faixa.id) }
            guard particoes.updateValue(faixa.particao, forKey: faixa.grupo) ?? faixa.particao == faixa.particao else {
                throw ErroDaAvaliacaoML.origemEmDuasParticoes(faixa.grupo)
            }
            for item in faixa.arquivos.values {
                guard !item.caminho.isEmpty, !item.caminho.hasPrefix("/"), !item.caminho.split(separator: "/").contains("..") else {
                    throw ErroDaAvaliacaoML.caminhoInvalido(item.caminho)
                }
                let url = pasta.appendingPathComponent(item.caminho)
                guard try url.resourceValues(forKeys: [.fileSizeKey]).fileSize == item.bytes, try AvaliacaoML.sha256(url) == item.sha256.lowercased() else {
                    throw ErroDaAvaliacaoML.arquivoNaoConfere(item.caminho)
                }
            }
        }
        return Self(pasta: pasta, sha256: try AvaliacaoML.sha256(arquivo), faixas: conteudo.faixas)
    }
}

/// A mediana, o percentil 90 (para o lado pior) e o pior caso das medidas que existem. O que não pôde ser medido só entra na cobertura.
struct ResumoDeMedidas: Codable, Equatable, Sendable {
    let mediana: Double
    let p90: Double
    let pior: Double
    let medidos: Int
    let total: Int

    init?(_ valores: [Double?], piorEhMaior: Bool) {
        let validos = valores.compactMap { $0 }.filter(\.isFinite).sorted { piorEhMaior ? $0 < $1 : $0 > $1 }
        guard let ultimo = validos.last else { return nil }
        mediana = Self.percentil(validos, 0.5)
        p90 = Self.percentil(validos, 0.9)
        pior = ultimo
        medidos = validos.count
        total = valores.count
    }

    private static func percentil(_ ordenados: [Double], _ fracao: Double) -> Double {
        let posicao = fracao * Double(ordenados.count - 1), i = Int(posicao)
        return i + 1 < ordenados.count ? ordenados[i] + (posicao - Double(i)) * (ordenados[i + 1] - ordenados[i]) : ordenados[i]
    }
}

/// Uma medida dos dois lados na mesma faixa. As faixas da mesma origem não são independentes: contam uma vez só.
struct ParDeMedida: Sendable {
    let origem: String
    let controle: Double?
    let candidata: Double?

    /// A mediana de candidata − controle em cada origem que tem os dois lados.
    static func deltasPorOrigem(_ pares: [ParDeMedida]) -> [String: Double] {
        Dictionary(grouping: pares, by: \.origem).compactMapValues { grupo in
            ResumoDeMedidas(grupo.map { par in par.controle.flatMap { c in par.candidata.map { $0 - c } } }, piorEhMaior: true)?.mediana
        }
    }
}

/// O `relatorio.json` de uma execução, em `<frente>/resultados/<execucao>/`. Uma execução nunca escreve por cima de outra.
struct RelatorioDeAvaliacao<Faixas: Encodable>: Encodable {
    let frente: String
    let execucao: String
    let modoSolicitado: String
    let modoEfetivo: String
    let manifestoSHA256: String
    /// O SHA-256 de cada arquivo de pesos usado.
    let pesos: [String: String]
    let parametros: [String: String]
    let recuos: [String]
    let erros: [String: String]
    let faixas: Faixas
    var codigo = VersaoDoCodigo.atual
    var maquina = "\(ProcessInfo.processInfo.operatingSystemVersionString), \(ProcessInfo.processInfo.activeProcessorCount) núcleos, "
        + "\(ProcessInfo.processInfo.physicalMemory / 1_073_741_824) GB"

    static func pasta(frente: String, execucao: String, raiz: URL = AvaliacaoML.raiz) -> URL {
        raiz.appendingPathComponent("\(frente)/resultados/\(execucao)", isDirectory: true)
    }

    @discardableResult
    func gravar(raiz: URL = AvaliacaoML.raiz) throws -> URL {
        let codificador = JSONEncoder()
        codificador.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let dados = try codificador.encode(self)
        let arquivo = Self.pasta(frente: frente, execucao: execucao, raiz: raiz).appendingPathComponent("relatorio.json")
        guard !FileManager.default.fileExists(atPath: arquivo.path) else { throw ErroDaAvaliacaoML.execucaoRepetida(execucao) }
        try FileManager.default.createDirectory(at: arquivo.deletingLastPathComponent(), withIntermediateDirectories: true)
        try dados.write(to: arquivo, options: .atomic)
        return arquivo
    }
}

/// O commit medido e se havia mudanças fora dele.
struct VersaoDoCodigo: Codable, Sendable {
    let commit: String
    let alterado: Bool

    static let atual = VersaoDoCodigo(commit: git("rev-parse", "HEAD") ?? "desconhecido", alterado: git("status", "--porcelain")?.isEmpty == false)

    private static func git(_ argumentos: String...) -> String? {
        let processo = Process(), saida = Pipe()
        processo.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        processo.arguments = ["-C", Referencias.repositorio.path] + argumentos
        processo.standardOutput = saida
        processo.standardError = FileHandle.nullDevice
        guard (try? processo.run()) != nil else { return nil }
        let dados = saida.fileHandleForReading.readDataToEndOfFile()
        processo.waitUntilExit()
        return processo.terminationStatus == 0 ? String(decoding: dados, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) : nil
    }
}

/// A memória do processo (phys_footprint): a de agora e o pico desde o começo, em bytes.
func memoriaDoProcesso() -> (atual: UInt64, pico: UInt64) {
    var info = task_vm_info_data_t()
    var contagem = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    let resultado = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(contagem)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &contagem) }
    }
    return resultado == KERN_SUCCESS ? (info.phys_footprint, UInt64(max(info.ledger_phys_footprint_peak, 0))) : (0, 0)
}
