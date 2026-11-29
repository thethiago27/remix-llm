import Foundation
internal import RemixMotor

/// O que a análise lê: o mix e, opcionalmente, a voz, o baixo (bass ou instrumental) e a harmonia (other ou instrumental).
/// Qualquer taxa e número de canais; o motor converte para 22.050 Hz mono, como o `librosa.load(sr=22050, mono=True)`.
public struct EntradaDaAnalise: Sendable {
    public var mix: AudioNativo
    public var vocal: AudioNativo?
    public var base: AudioNativo?
    public var harmonia: AudioNativo?
    /// Só os detalhes da análise (tarefa 30.5) leem: blocos da grade e força do grave por tempo. A análise v1 ignora.
    public var bateria: AudioNativo?

    public init(mix: AudioNativo, vocal: AudioNativo? = nil, base: AudioNativo? = nil, harmonia: AudioNativo? = nil, bateria: AudioNativo? = nil) {
        self.mix = mix
        self.vocal = vocal
        self.base = base
        self.harmonia = harmonia
        self.bateria = bateria
    }

    var paraC: RMEntradaAnalise {
        RMEntradaAnalise(mix: mix.handle, vocal: vocal?.handle, base: base?.handle, harmonia: harmonia?.handle, bateria: bateria?.handle)
    }
}

extension MotorNativo {
    /// A análise nativa (Algoritmo 7). Os erros de análise vêm como `ErroDoMotor.analise` com a mensagem do Python.
    public func analisar(_ entrada: EntradaDaAnalise, progresso: @escaping @Sendable (Progresso) -> Void = { _ in }) async throws -> Analise {
        let (analise, _) = try await executarAnalise(entrada, comRastro: false, progresso: progresso)
        return analise.modelo
    }

    /// O JSON da análise como o motor o escreveu (os mesmos bytes que o Python escreve para os mesmos valores).
    public func analisarJSON(_ entrada: EntradaDaAnalise, progresso: @escaping @Sendable (Progresso) -> Void = { _ in }) async throws -> String {
        let (analise, _) = try await executarAnalise(entrada, comRastro: false, progresso: progresso)
        return analise.texto
    }

    /// HPSS com margem 4 em cada canal do instrumental (`Stems.carregar_harmonia`); a taxa do instrumental não muda.
    public func harmoniaDoInstrumental(_ instrumental: AudioNativo,
                                       progresso: @escaping @Sendable (Progresso) -> Void = { _ in }) async throws -> AudioNativo {
        try await noMotor(progresso: progresso) { job in
            var saida: OpaquePointer?
            var erro: OpaquePointer?
            let status = withExtendedLifetime(instrumental) {
                rm_harmonia_do_instrumental(motor.ponteiro, job, instrumental.handle, &saida, &erro)
            }
            try verificar(status, erro: erro)
            guard let saida else { throw ErroDoMotor.interno("rm_harmonia_do_instrumental não devolveu áudio.") }
            return AudioNativo(selado: saida)
        }
    }

    struct ResultadoDaAnalise: Sendable {
        let texto: String
        let modelo: Analise
    }

    /// Só para os testes de fidelidade: a análise e o Rastro de diagnóstico (JSON `{"escalares", "series"}`).
    func analisarComRastro(_ entrada: EntradaDaAnalise) async throws -> (analise: String, rastro: String) {
        let (analise, rastro) = try await executarAnalise(entrada, comRastro: true, progresso: { _ in })
        return (analise.texto, rastro)
    }

    private func executarAnalise(_ entrada: EntradaDaAnalise, comRastro: Bool,
                                 progresso: @escaping @Sendable (Progresso) -> Void) async throws -> (ResultadoDaAnalise, String) {
        try await noMotor(progresso: progresso) { job in
            var analiseJSON: OpaquePointer?
            var rastroJSON: OpaquePointer?
            var erro: OpaquePointer?
            let status = withExtendedLifetime(entrada) {
                var e = entrada.paraC
                return comRastro
                    ? rm_analisar_diagnostico(motor.ponteiro, job, &e, &analiseJSON, &rastroJSON, &erro)
                    : rm_analisar(motor.ponteiro, job, &e, &analiseJSON, &erro)
            }
            let rastro = consumirTexto(rastroJSON)
            let texto = consumirTexto(analiseJSON)
            try verificar(status, erro: erro)
            let valor: JSONValor
            do { valor = try LeitorJSON.ler(texto) } catch { throw ErroDoMotor.interno("rm_analisar devolveu um JSON inválido: \(error)") }
            do { return (ResultadoDaAnalise(texto: texto, modelo: try Analise(json: valor)), rastro) }
            catch { throw ErroDoMotor.interno("rm_analisar devolveu uma análise inválida: \(error)") }
        }
    }
}
