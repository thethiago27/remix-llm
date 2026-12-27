import Foundation

// Tarefa 40.6 (Componente 7, painel Diagnóstico; Requisitos 35.6 e 43.2): o que o Diagnóstico mostra de uma sessão do planejador v2, as skills
// carregadas, o consumo do orçamento, o motivo da parada e os vereditos de áudio. O pipeline grava este resumo numa linha `"tipo": "resumo"`
// no fim das linhas de cada sessão, em `sessao-llm.jsonl`, e a tela o lê de volta ao reabrir o render.

/// A sessão no job: o planejamento ou a revisão a partir do relatório do verificador.
public enum PapelDaSessaoV2: String, Sendable, Equatable {
    case planejamento
    case revisao
}

public struct ResumoDaSessaoV2: Sendable, Equatable {
    /// Um contador do orçamento: o rótulo da tela, o que a sessão usou e o limite.
    public struct Item: Sendable, Equatable {
        public let rotulo: String
        public let usadas: Int
        public let limite: Int

        public init(rotulo: String, usadas: Int, limite: Int) {
            self.rotulo = rotulo
            self.usadas = usadas
            self.limite = limite
        }
    }

    public let papel: PapelDaSessaoV2
    public let motivoDaParada: MotivoDaParadaV2
    /// O número do registro do plano devolvido e quantos planos a sessão registrou.
    public let registro: Int
    public let registros: Int
    /// O consumo como as linhas de ferramenta o gravam (`ConsumoDoOrcamento.paraDict()`).
    let consumoJSON: JSONValor
    public let skills: [SkillRegistrada]
    public let vereditosDeAudio: [VereditoDeAudio]
    public let audioDesligado: String?
    /// `gemini`, `meta`, `claude-code` ou `codex`; a linha do registro só tem a chave quando não é o Gemini (o formato do Gemini não muda).
    public let provedor: String

    /// Quem planejou, como a tela diz.
    public var nomeDoPlanejador: String {
        switch provedor {
        case "claude-code": "Claude"
        case CodexCLI.provedor: "GPT (Codex)"
        case "meta": "Meta"
        default: "Gemini v2"
        }
    }

    static let rotulos = [
        "chamadas_de_modelo": "Chamadas do modelo", "execucoes_de_ferramenta": "Execuções de ferramenta", "skills": "Skills carregadas",
        "previas": "Prévias", "verificacoes": "Verificações", "trechos_de_audio": "Trechos de áudio", "buscas_de_sons": "Buscas de sons",
    ]

    public init(_ sessao: ResultadoDoPlanejamentoV2, papel: PapelDaSessaoV2) {
        self.papel = papel
        motivoDaParada = sessao.motivoDaParada
        registro = sessao.registro
        registros = sessao.registros.count
        consumoJSON = sessao.consumo.paraDict()
        skills = sessao.skills
        vereditosDeAudio = sessao.vereditosDeAudio
        audioDesligado = sessao.audioDesligado
        provedor = sessao.provedor
    }

    /// Os contadores do orçamento, na ordem do registro.
    public var consumo: [Item] {
        guard case .objeto(let o) = consumoJSON else { return [] }
        return o.pares.compactMap { entrada in
            guard case .objeto(let par) = entrada.1, case .inteiro(let usadas)? = par["usadas"], case .inteiro(let limite)? = par["limite"] else { return nil }
            return Item(rotulo: Self.rotulos[entrada.0] ?? entrada.0, usadas: Int(usadas), limite: Int(limite))
        }
    }

    /// As sessões de um job: a do planejamento e, se houve, a da revisão.
    public static func de(_ resultado: ResultadoDoJob) -> [ResumoDaSessaoV2] {
        [resultado.sessaoV2.map { ResumoDaSessaoV2($0, papel: .planejamento) }, resultado.revisaoV2.map { ResumoDaSessaoV2($0, papel: .revisao) }]
            .compactMap { $0 }
    }

    /// A linha `"tipo": "resumo"` do registro.
    public func paraDict() -> JSONValor {
        .objeto(ObjetoJSON([
            ("tipo", "resumo"), ("papel", .texto(papel.rawValue)), ("motivo_da_parada", .texto(motivoDaParada.rawValue)),
            ("registro", .inteiro(Int64(registro))), ("registros", .inteiro(Int64(registros))), ("consumo", consumoJSON),
            ("skills", .lista(skills.map { .objeto(ObjetoJSON([("nome", .texto($0.nome)), ("versao", .texto($0.versao)), ("hash", .texto($0.hash))])) })),
            ("vereditos_de_audio", .lista(vereditosDeAudio.map {
                .objeto(ObjetoJSON([("id_da_chamada", .texto($0.idDaChamada)), ("texto", .texto($0.texto))]))
            })),
            ("audio_desligado", audioDesligado.map(JSONValor.texto) ?? .nulo),
        ] + (provedor == "gemini" ? [] : [("provedor", JSONValor.texto(provedor))])))
    }

    /// O resumo de uma linha do registro; nil numa linha de outro tipo ou incompleta.
    public init?(json: JSONValor) {
        guard case .objeto(let o) = json, case .texto("resumo")? = o["tipo"], case .texto(let p)? = o["papel"], let papel = PapelDaSessaoV2(rawValue: p),
              case .texto(let m)? = o["motivo_da_parada"], let motivo = MotivoDaParadaV2(rawValue: m), case .inteiro(let registro)? = o["registro"],
              case .inteiro(let registros)? = o["registros"], let consumo = o["consumo"], case .objeto = consumo, case .lista(let skills)? = o["skills"],
              case .lista(let vereditos)? = o["vereditos_de_audio"], let audio = o["audio_desligado"] else { return nil }
        var lidas: [SkillRegistrada] = []
        for item in skills {
            guard case .objeto(let s) = item, case .texto(let nome)? = s["nome"], case .texto(let versao)? = s["versao"], case .texto(let hash)? = s["hash"] else {
                return nil
            }
            lidas.append(SkillRegistrada(nome: nome, versao: versao, hash: hash))
        }
        var lidos: [VereditoDeAudio] = []
        for item in vereditos {
            guard case .objeto(let v) = item, case .texto(let id)? = v["id_da_chamada"], case .texto(let texto)? = v["texto"] else { return nil }
            lidos.append(VereditoDeAudio(idDaChamada: id, texto: texto))
        }
        switch audio {
        case .nulo: audioDesligado = nil
        case .texto(let motivoDoAudio): audioDesligado = motivoDoAudio
        default: return nil
        }
        if case .texto(let p)? = o["provedor"] { provedor = p } else { provedor = "gemini" }
        self.papel = papel
        motivoDaParada = motivo
        self.registro = Int(registro)
        self.registros = Int(registros)
        consumoJSON = consumo
        self.skills = lidas
        vereditosDeAudio = lidos
    }

    /// Os resumos de um `sessao-llm.jsonl`, na ordem; as linhas de modelo, de ferramenta e as ilegíveis ficam de fora.
    public static func ler(jsonl: String) -> [ResumoDaSessaoV2] {
        jsonl.split(separator: "\n").compactMap { linha in (try? LeitorJSON.ler(String(linha))).flatMap { ResumoDaSessaoV2(json: $0) } }
    }

    /// O `sessao-llm.jsonl` de um job: as linhas da sessão e o resumo dela, e depois as da revisão e o resumo dela.
    public static func jsonl(sessao: ResultadoDoPlanejamentoV2, revisao: ResultadoDoPlanejamentoV2?) -> String {
        func comResumo(_ s: ResultadoDoPlanejamentoV2, _ papel: PapelDaSessaoV2) -> String {
            s.jsonl + EscritorJSON.escrever(ResumoDaSessaoV2(s, papel: papel).paraDict(), indentacao: nil) + "\n"
        }
        return comResumo(sessao, .planejamento) + (revisao.map { comResumo($0, .revisao) } ?? "")
    }
}

extension MotivoDaParadaV2 {
    /// O motivo como a tela mostra.
    public var descricao: String {
        switch self {
        case .verificado: "plano verificado e aprovado"
        case .semProgresso: "sem progresso (dois registros seguidos com os mesmos achados)"
        case .semChamada: "o modelo encerrou sem chamar ferramenta"
        case .orcamentoDeModelo: "acabou o orçamento de chamadas do modelo"
        }
    }
}
