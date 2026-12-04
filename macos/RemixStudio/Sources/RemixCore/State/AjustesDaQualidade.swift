import Foundation

// Tarefa 40.6 (Componente 7, Requisitos 24.2, 31.4, 43.1, 50.5 e 53.3): Ajustes ▸ Qualidade, guardado no UserDefaults como JSON e copiado nas
// opções de cada job. O `store` e o áudio experimental nascem desligados; o áudio só chega a um job depois de o usuário confirmar o aviso de
// privacidade, e os ids das interações guardadas no servidor ficam aqui para ele apagar.

public struct AjustesDaQualidade: Codable, Sendable, Equatable {
    /// O `store` do Gemini no planejador v2. O clássico segue com `store=false`: é a linha de base do A/B e não guarda os ids para apagar.
    public var guardarNoServidor = false
    public var orcamentoV2 = OrcamentoV2.padrao
    /// O usuário pediu o áudio experimental; só vale com `audioConfirmado`.
    public var audioExperimental = false
    /// O usuário confirmou o aviso de privacidade (Requisito 50.5). Fica guardado: o aviso é pedido na primeira vez que o áudio é ligado.
    public var audioConfirmado = false
    /// Os ids das interações guardadas no servidor pelos jobs com o `store`, na ordem, para apagar em Ajustes ▸ Qualidade (Requisito 53.3).
    public var interacoesGuardadas: [String] = []

    public static let chaveNosPadroes = "qualidade.ajustes"

    /// O prazo de retenção, explicado antes de ligar o `store` (Requisitos 24.2 e 53.3).
    public static let retencao = "Com o store ligado, o Google guarda cada interação no servidor por 55 dias no plano pago e 1 dia no gratuito. "
        + "O app envia só as entradas novas de cada chamada e anota os ids aqui, para você apagar. Vale para o planejador Gemini v2; "
        + "o clássico segue sem store, como linha de base do A/B."

    /// O aviso de privacidade do áudio experimental (Requisito 43.1).
    public static let avisoDoAudio = "Com o áudio ligado, o planejador Gemini v2 pode mandar ao Google trechos mono de até 15 s das prévias da música "
        + "que você está remixando, até o número de trechos do orçamento por sessão. O que o modelo disser do trecho só aparece no Diagnóstico: "
        + "nenhum portão, reparo ou aprovação depende disso."

    public init() {}

    /// Um campo que falta fica no padrão, para um ajuste gravado por uma versão anterior abrir.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guardarNoServidor = try c.decodeIfPresent(Bool.self, forKey: .guardarNoServidor) ?? false
        orcamentoV2 = try c.decodeIfPresent(OrcamentoV2.self, forKey: .orcamentoV2) ?? .padrao
        audioExperimental = try c.decodeIfPresent(Bool.self, forKey: .audioExperimental) ?? false
        audioConfirmado = try c.decodeIfPresent(Bool.self, forKey: .audioConfirmado) ?? false
        interacoesGuardadas = try c.decodeIfPresent([String].self, forKey: .interacoesGuardadas) ?? []
    }

    /// O áudio só vai a um job depois da confirmação.
    public var audioLigado: Bool { audioExperimental && audioConfirmado }

    /// Copia os ajustes nas opções de um job: o `store`, o orçamento dentro dos tetos e o áudio confirmado.
    public func aplicar(em opcoes: inout OpcoesDoJob) {
        opcoes.guardarNoServidor = guardarNoServidor
        opcoes.orcamentoV2 = orcamentoV2.limitado
        opcoes.audioExperimental = audioLigado
    }

    /// O usuário mexeu na chave do áudio. Devolve verdadeiro quando é preciso mostrar o aviso antes (ligar sem confirmação): o áudio fica
    /// desligado até `confirmarAudio()`.
    public mutating func pedirAudio(_ ligar: Bool) -> Bool {
        guard ligar else {
            audioExperimental = false
            return false
        }
        guard audioConfirmado else { return true }
        audioExperimental = true
        return false
    }

    /// O "sim" ao aviso de privacidade: liga o áudio e guarda a confirmação.
    public mutating func confirmarAudio() {
        audioConfirmado = true
        audioExperimental = true
    }

    /// Anota os ids das interações guardadas por um job (a sessão e a revisão do v2), na ordem e sem repetir.
    public mutating func guardarInteracoes(de resultado: ResultadoDoJob) {
        for id in (resultado.sessaoV2?.idsDasInteracoes ?? []) + (resultado.revisaoV2?.idsDasInteracoes ?? [])
        where !id.isEmpty && !interacoesGuardadas.contains(id) {
            interacoesGuardadas.append(id)
        }
    }

    public mutating func esquecer(interacao id: String) { interacoesGuardadas.removeAll { $0 == id } }

    /// O que fazer com um id depois do pedido de exclusão (`DELETE /v1beta/interactions/{id}`): ele sai da lista quando a interação foi apagada
    /// e quando o servidor já não a tem (404, o prazo de retenção passou); com outro erro, fica, e a mensagem diz o erro.
    public static func resultadoDaExclusao(_ id: String, erro: (any Error)?) -> (sai: Bool, mensagem: String) {
        guard let erro else { return (true, "Interação \(id) apagada no servidor.") }
        if case .http(404, _)? = erro as? ErroGemini {
            return (true, "A interação \(id) já não estava no servidor (o prazo de retenção pode ter passado); saiu da lista.")
        }
        return (false, "A interação \(id) não foi apagada: \(Pipeline.descrever(erro))")
    }

    /// Os ajustes gravados; sem gravação, ou com um JSON ilegível, os padrões (tudo desligado).
    public static func ler(_ padroes: UserDefaults = .standard) -> AjustesDaQualidade {
        guard let dados = padroes.data(forKey: chaveNosPadroes), let lidos = try? JSONDecoder().decode(AjustesDaQualidade.self, from: dados) else {
            return AjustesDaQualidade()
        }
        return lidos
    }

    public func gravar(_ padroes: UserDefaults = .standard) {
        guard let dados = try? JSONEncoder().encode(self) else { return }
        padroes.set(dados, forKey: Self.chaveNosPadroes)
    }

    enum CodingKeys: String, CodingKey {
        case guardarNoServidor = "store"
        case orcamentoV2 = "orcamento_v2"
        case audioExperimental = "audio_experimental"
        case audioConfirmado = "audio_confirmado"
        case interacoesGuardadas = "interacoes_guardadas"
    }
}
