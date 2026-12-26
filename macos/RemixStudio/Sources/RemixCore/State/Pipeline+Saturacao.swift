import CryptoKit
import Foundation

/// A saturação neural de um job, resolvida uma vez (tarefa C4 do plano da WaveNet v3): a prévia, a verificação e o render usam os mesmos pesos e
/// as mesmas flags.
struct ResolucaoDeSaturacao: Sendable, Equatable {
    static let flagDaV3: FlagDoMotor.ID = "F-SAT-NEURAL-V3"
    static let pesosMudaram = "Os pesos de saturação mudaram durante o job: a prévia e o render podem ter usado versões diferentes."

    /// A pasta com os três perfis, que vai ao motor em `pesos_saturacao`; nula sem pesos ou sem a F-SAT-NEURAL.
    let pasta: URL?
    /// `sat-bnns-v3`, `sat-bnns-v2` ou `sat-bnns-v1`.
    let identificador: String?
    /// As flags que vão ao motor: as do job, sem a v3 quando os pesos dela não servem. Sem pesos nenhuns, a F-SAT-NEURAL continua aqui, e é o
    /// motor que a desliga, com o aviso de sempre.
    let flagsEfetivas: Set<FlagDoMotor.ID>
    /// Os avisos do que caiu antes do motor, que entram nos do render.
    let avisos: [String]
    private let assinatura: String?

    init(pasta: URL? = nil, identificador: String? = nil, flagsEfetivas: Set<FlagDoMotor.ID>, avisos: [String] = []) {
        self.pasta = pasta
        self.identificador = identificador
        self.flagsEfetivas = flagsEfetivas
        self.avisos = avisos
        assinatura = pasta.flatMap(Self.assinar)
    }

    /// Se os arquivos dos modelos não são mais os da resolução. O motor abre o modelo a cada render, então uma troca no meio do job chega a ele.
    var mudou: Bool { pasta.flatMap(Self.assinar) != assinatura }

    /// O SHA-256 dos arquivos dos três perfis (menos de 1 MB), com os caminhos deles.
    private static func assinar(_ pasta: URL) -> String? {
        guard let caminhos = FileManager.default.enumerator(atPath: pasta.path)?.allObjects as? [String] else { return nil }
        var sha = SHA256()
        for caminho in caminhos.sorted() {
            guard let bytes = try? Data(contentsOf: pasta.appendingPathComponent(caminho)) else { continue }  // as pastas
            sha.update(data: Data("\(caminho)\0\(bytes.count)\0".utf8))
            sha.update(data: bytes)
        }
        return sha.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

extension Pipeline {
    /// Os pesos e as flags da saturação do job. Com a F-SAT-NEURAL e a v3, o pacote `sat-bnns-v3` conferido; se ele não servir, a flag da v3 sai
    /// com o aviso e o job segue no fluxo de sempre (a v2, a v1 ou nada). Nunca baixa pesos. O cancelamento passa adiante.
    func pesosDeSaturacaoDoJob(_ flags: Set<FlagDoMotor.ID>, log: (@Sendable (String) -> Void)?) async throws -> ResolucaoDeSaturacao {
        guard flags.contains("F-SAT-NEURAL") else { return ResolucaoDeSaturacao(flagsEfetivas: flags) }
        var flags = flags, avisos: [String] = [], quedaDaV3: String?
        if flags.contains(ResolucaoDeSaturacao.flagDaV3) {
            do {
                if let pasta = try await pesosDeSaturacaoV3() {
                    return ResolucaoDeSaturacao(pasta: pasta, identificador: ModelosOpcionais.identificadorDaSaturacaoV3, flagsEfetivas: flags)
                }
                quedaDaV3 = "pesos \(ModelosOpcionais.identificadorDaSaturacaoV3) não instalados"
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                quedaDaV3 = Self.descrever(error)
            }
        }
        var pasta: URL?, semPesos: String?
        do {
            pasta = try await pesosDeSaturacao()
            if pasta == nil { semPesos = "Modelos de saturação neural não instalados: a F-SAT-NEURAL fica de fora." }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            semPesos = "Modelos de saturação neural indisponíveis (\(Self.descrever(error))): a F-SAT-NEURAL fica de fora."
        }
        let identificador = pasta?.lastPathComponent
        if let quedaDaV3 {
            flags.remove(ResolucaoDeSaturacao.flagDaV3)
            avisos.append("Flag \(ResolucaoDeSaturacao.flagDaV3) ignorada: \(quedaDaV3).")
            log?("Saturação v3 indisponível (\(quedaDaV3)): o job segue \(identificador.map { "com a \($0)" } ?? "sem ela").")
        }
        if let semPesos { log?(semPesos) }
        return ResolucaoDeSaturacao(pasta: pasta, identificador: identificador, flagsEfetivas: flags, avisos: avisos)
    }
}

extension ResultadoDoRender {
    /// O render com avisos a mais, também no `render.json`; sem nenhum, o mesmo, com o texto do motor intacto.
    func comAvisos(_ novos: [String]) -> ResultadoDoRender {
        guard !novos.isEmpty else { return self }
        let todos = avisos + novos
        let texto = (try? LeitorJSON.ler(json)).map { EscritorJSON.escrever($0.comChave("avisos", .textos(todos)), indentacao: 2) } ?? json
        return ResultadoDoRender(master: master, buses: buses, nomesDosBuses: nomesDosBuses, fimMusical: fimMusical, lufsAlvo: lufsAlvo, marcos: marcos,
                                 metricas: metricas, json: texto, metricasV2: metricasV2, masterEstudio: masterEstudio, flagsEfetivas: flagsEfetivas,
                                 avisos: todos, procedenciaDosSons: procedenciaDosSons)
    }
}
