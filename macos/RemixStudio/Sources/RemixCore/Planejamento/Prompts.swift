import Foundation

/// Os textos do planejador clássico, copiados de `remixer/planejamento/` sem alteração para `Recursos/Prompts/` (ver `ORIGEM.md` lá) e
/// conferidos byte a byte contra as fixtures da tarefa 2.8.
public enum Prompts {
    static func texto(_ nome: String, extensao: String = "txt") -> String {
        guard let url = Bundle.module.url(forResource: nome, withExtension: extensao, subdirectory: "Prompts"),
              let dados = try? Data(contentsOf: url) else {
            preconditionFailure("Recurso de prompt ausente: Prompts/\(nome).\(extensao)")
        }
        return String(decoding: dados, as: UTF8.self)
    }

    public static let sistema = texto("sistema")
    /// `_INSTRUCOES_AGENTE`: o prompt do sistema e o fluxo obrigatório de ferramentas.
    public static let instrucoesDoAgente = sistema + "\n\n" + texto("fluxo_de_ferramentas")
    public static let pedidoPadrao = texto("pedido_padrao")
    public static let descricaoDeObterSchemaPlano = texto("ferramenta_obter_schema_plano")
    public static let descricaoDeRegistrarPlano = texto("ferramenta_registrar_plano")
    static let modeloDePlanejar = texto("planejar")
    static let modeloDeRevisar = texto("revisar")

    /// O prompt de `PlanejadorAntigravity.planejar`: o pedido (ou o padrão, se vazio), a análise em bloco `json` e a instrução final.
    public static func planejar(analise: Analise, pedido: String, stems: Set<String>?) -> String {
        preencher(modeloDePlanejar, ["pedido": pedido.isEmpty ? pedidoPadrao : pedido, "resumo": resumoEmTexto(analise, stems)])
    }

    /// O prompt de `PlanejadorAntigravity.revisar`: o pedido original, a análise, o plano atual e o relatório da crítica, cada um em bloco `json`.
    public static func revisar(analise: Analise, pedido: String, planoAtual: JSONValor, relatorio: JSONValor, stems: Set<String>?) -> String {
        preencher(modeloDeRevisar, ["pedido": pedido, "resumo": resumoEmTexto(analise, stems),
                                    "plano": EscritorJSON.escrever(planoAtual), "relatorio": EscritorJSON.escrever(relatorio)])
    }

    static func resumoEmTexto(_ analise: Analise, _ stems: Set<String>?) -> String {
        EscritorJSON.escrever(resumoParaLLM(analise, stems: stems))
    }

    /// Troca `{nome}` pelos valores numa só passada: um valor que contenha `{outro}` não é trocado de novo.
    static func preencher(_ modelo: String, _ valores: [String: String]) -> String {
        var saida = ""
        var resto = Substring(modelo)
        while let abre = resto.firstIndex(of: "{") {
            saida += resto[..<abre]
            let depois = resto[resto.index(after: abre)...]
            if let fecha = depois.firstIndex(of: "}"), let valor = valores[String(depois[..<fecha])] {
                saida += valor
                resto = depois[depois.index(after: fecha)...]
            } else {
                saida += "{"
                resto = depois
            }
        }
        return saida + resto
    }
}

/// `web.montar_pedido`: combina o pedido principal com as instruções extras do usuário.
public func montarPedido(_ pedido: String, extra: String) -> String {
    let principal = pedido.trimmingCharacters(in: .whitespacesAndNewlines)
    let complemento = extra.trimmingCharacters(in: .whitespacesAndNewlines)
    if !principal.isEmpty && !complemento.isEmpty { return "\(principal)\n\nInstruções extras do usuário:\n\(complemento)" }
    if !complemento.isEmpty { return complemento }
    if !principal.isEmpty { return principal }
    return Prompts.pedidoPadrao
}
