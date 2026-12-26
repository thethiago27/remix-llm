import Foundation

/// Os textos do planejador clássico, em `Recursos/Prompts/` (ver `ORIGEM.md` lá).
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

    // MARK: Planejador v2 (tarefa 40.1)

    static let modeloDoSistemaV2 = texto("PROMPT_SISTEMA_V2")
    static let modeloDePlanejarV2 = texto("planejar_v2")
    static let modeloDeRevisarV2 = texto("revisar_v2")

    /// A linha de `ler_letra` na lista de ferramentas da instrução de sistema (feature da Letra, 8.2), com o aviso de que a transcrição erra.
    /// Vazia sem letra no job, para os bytes do `{letra}` não mudarem (Property 12). Análoga às linhas `{rag}`/`{audio}`.
    static func linhaDeLerLetra(_ comLetra: Bool) -> String {
        comLetra
            ? "\n- ler_letra(secoes?): a letra da música alinhada à grade, por seção, com os Ganchos e as palavras incertas; a transcrição pode errar palavras."
            : ""
    }

    /// O bloco da Letra nos pedidos do v2 (feature da Letra, 8.2): vem logo depois do resumo da análise. Vazio sem Resumo da Letra (Property 12).
    static func blocoDaLetra(_ resumoDaLetra: String?) -> String {
        resumoDaLetra.map { "\n\nLetra da música (resumo; o detalhe vem de ler_letra):\n" + $0 } ?? ""
    }

    /// A linha de `buscar_sons` e do campo `loops` na instrução de sistema (`F-SONS-DO-CATALOGO`, Requisito 9.4).
    /// Vazia sem flag + retrato cheio, para manter paridade de bytes (Property 19).
    static func linhaDeBuscarSons(_ comSons: Bool, buscasDeSons: Int) -> String {
        comSons
            ? "\n- buscar_sons(tipo?, papel?, tags?, consulta?, secoes?, bpm_alvo?, ids?, limite?, formato?): busca loops no Catálogo de Sons local (só metadados); tags e consulta só reordenam, nunca tiram resultados, e cada resposta traz tags_disponiveis para você navegar entre gêneros, descritores e pacotes; no máximo \(buscasDeSons) buscas. Cite os IDs em secoes[].loops ([{id, volume?, papel?}]). Com tipo: batida, busca peças avulsas de bateria para secoes[].batidas ([{id, compasso, tempo?, volume?}]): só impactos, viradas e reforços, nunca a bateria inteira."
            : ""
    }

    /// O bloco do Catálogo de Sons (Resumo e, na revisão, Ficha de Sons). Vazio sem a flag ou sem resumo (Property 19).
    static func blocoDeSons(resumo: String?, ficha: String? = nil) -> String {
        var partes: [String] = []
        if let resumo, !resumo.isEmpty {
            partes.append("\n\n" + resumo)
        }
        if let ficha, !ficha.isEmpty {
            partes.append("\n\nFicha de Sons do plano atual:\n```json\n" + ficha + "\n```")
        }
        return partes.joined()
    }

    /// A instrução de sistema do v2 (Componente 11, Requisitos 38.2 e 40.6): a descrição do formato do plano sem as receitas de estilo, as regras
    /// das ferramentas com os números do orçamento, o corpo do `fluxo-do-produtor` e o resumo do catálogo. Os mesmos bytes para o mesmo bundle, o
    /// mesmo orçamento e o mesmo modo de áudio. Sem o `fluxo-do-produtor` no catálogo (skill inválida), a instrução segue sem ele.
    public static func sistemaV2(orcamento: OrcamentoV2, audio: Bool, catalogo: CatalogoDeSkills, comBuscaRAG: Bool = false,
                                 comLetra: Bool = false, comSons: Bool = false) -> String {
        let o = orcamento.limitado
        let linhaDoAudio = audio
            ? "\n- ouvir_previa(id_previa, compasso_inicial, compassos), experimental: um trecho mono de até \(TextoDoLint.numero(o.segundosPorTrecho)) s de uma "
                + "prévia feita com com_audio: true; no máximo \(o.trechosDeAudio) trechos. O que você disser do trecho vai para o registro e não decide nada."
            : ""
        let linhaDoRAG = comBuscaRAG
            ? "\n- buscar_conhecimento(consulta, tipo?, limite?): busca híbrida local (vetorial + BM25, offline) nas skills, evidências, exemplos, limiares e flags do motor; devolve trechos citados sem gastar o orçamento de carregar_skill."
            : ""
        let regras = preencher(modeloDoSistemaV2, [
            "skills": "\(o.skills)", "compassos_por_previa": "\(o.compassosPorPrevia)", "previas": "\(o.previas)", "verificacoes": "\(o.verificacoes)",
            "chamadas_de_modelo": "\(o.chamadasDeModelo)", "execucoes_de_ferramenta": "\(o.execucoesDeFerramenta)", "audio": linhaDoAudio, "rag": linhaDoRAG,
            "letra": linhaDeLerLetra(comLetra), "sons": linhaDeBuscarSons(comSons, buscasDeSons: o.buscasDeSons),
        ])
        let fluxo = ((try? catalogo.corpo(CatalogoDeSkills.nomeDoFluxo)) ?? "").trimmingCharacters(in: .newlines)
        return [regras, fluxo, catalogo.resumoParaInstrucao()].filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    /// O pedido da sessão de planejamento do v2: o pedido, o resumo da análise e as flags do job.
    public static func planejarV2(analise: Analise, pedido: String, stems: Set<String>?, flags: Set<FlagDoMotor.ID>,
                                  resumoDaLetra: String? = nil, resumoDeSons: String? = nil) -> String {
        let sons = flags.contains(LimitesDoPlano.flagDosSons) ? blocoDeSons(resumo: resumoDeSons) : ""
        return preencher(modeloDePlanejarV2, ["pedido": pedido.isEmpty ? pedidoPadrao : pedido, "resumo": resumoEmTexto(analise, stems),
                                               "flags": textoDasFlags(flags), "letra": blocoDaLetra(resumoDaLetra), "sons": sons])
    }

    /// O pedido da revisão pelo v2: o plano renderizado e o relatório do verificador (Modelo 11).
    public static func revisarV2(analise: Analise, pedido: String, planoAtual: JSONValor, relatorio: JSONValor, stems: Set<String>?,
                                 flags: Set<FlagDoMotor.ID>, resumoDaLetra: String? = nil, resumoDeSons: String? = nil,
                                 fichaDeSons: String? = nil) -> String {
        let sons = flags.contains(LimitesDoPlano.flagDosSons) ? blocoDeSons(resumo: resumoDeSons, ficha: fichaDeSons) : ""
        return preencher(modeloDeRevisarV2, ["pedido": pedido.isEmpty ? pedidoPadrao : pedido, "resumo": resumoEmTexto(analise, stems), "flags": textoDasFlags(flags),
                                              "letra": blocoDaLetra(resumoDaLetra), "sons": sons,
                                              "plano": EscritorJSON.escrever(planoAtual), "relatorio": EscritorJSON.escrever(relatorio)])
    }

    static func textoDasFlags(_ flags: Set<FlagDoMotor.ID>) -> String { flags.isEmpty ? "nenhuma" : flags.sorted().joined(separator: ", ") }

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
