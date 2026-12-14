import Foundation

// Feature da Letra (Componente 6, tarefa 7.1): o despacho e a resposta de `ler_letra` (Modelo 3). Confere os argumentos como `inspecionar_analise`
// (chave desconhecida, seção inexistente ou tipo errado → recusa com o formato) e devolve o JSON por seção, com os Ganchos e as seções sem letra.

extension FerramentasV2 {
    func lerLetraDaFerramenta(_ argumentos: JSONValor, _ contexto: ContextoDaSessaoV2) -> ResultadoDeFerramenta {
        guard let letra else {
            return .recusa("ERRO: ler_letra não está disponível neste job (não há letra para a música).")
        }
        let analise = contexto.analise
        let args: Argumentos
        switch Argumentos.ler(argumentos, ferramenta: Self.lerLetra, chaves: ["secoes"], formato: "ler_letra(secoes?: [ids da original])") {
        case .failure(let m): return .recusa(m.texto)
        case .success(let a): args = a
        }

        // Sem tempos (só colada): devolve as linhas, sem seções.
        if letra.semTempos {
            let obj = ObjetoJSON([
                ("origem", .texto(letra.origem.rawValue)),
                ("idioma", .texto(letra.idioma)),
                ("sem_tempos", .booleano(true)),
                ("palavras", .inteiro(Int64(letra.numeroDePalavras))),
                ("aviso", .texto(Self.avisoDaLetra(letra))),
                ("linhas", .lista(letra.linhas.map { .texto($0.texto) })),
            ])
            return ResultadoDeFerramenta(texto: SaidaDaFerramenta.texto(.objeto(obj)), aceita: true)
        }

        // Seções pedidas (restritas aos ids da original, na ordem da análise).
        var idsPedidos = analise.secoes.map(\.id)
        if let bruto = args.objeto["secoes"], bruto != .nulo {
            let ids = analise.secoes.map(\.id).joined(separator: ", ")
            guard case .lista(let itens) = bruto else {
                return .recusa(args.recusa("'secoes' é uma lista de ids das seções da original (\(ids)).").texto)
            }
            var pedidas: [String] = []
            for item in itens {
                guard case .texto(let id) = item, analise.secao(id) != nil else {
                    return .recusa(args.recusa("a seção \(item.textoDoValor) não existe; as seções da original são \(ids).").texto)
                }
                pedidas.append(id)
            }
            idsPedidos = analise.secoes.map(\.id).filter { pedidas.contains($0) }
        }

        var secoesJSON: [JSONValor] = []
        var semLetra: [String] = []
        for secao in analise.secoes where idsPedidos.contains(secao.id) {
            let linhas = letra.linhas.filter { $0.secao == secao.id }
            if linhas.isEmpty { semLetra.append(secao.id); continue }
            secoesJSON.append(.objeto(ObjetoJSON([
                ("id", .texto(secao.id)), ("rotulo", .texto(secao.rotulo)), ("linhas", .lista(linhas.map(Self.linhaJSON))),
            ])))
        }

        var campos: [(String, JSONValor)] = [
            ("origem", .texto(letra.origem.rawValue)),
            ("transcritor", .texto(letra.transcritor)),
            ("idioma", .texto(letra.idioma)),
            ("como", .texto(letra.comoEscolhido.rawValue)),
            ("palavras", .inteiro(Int64(letra.numeroDePalavras))),
        ]
        if let f = letra.fracaoAncorada { campos.append(("fracao_ancorada", .real(f))) }
        if let c = letra.confiancaMedia { campos.append(("confianca_media", .real(c))) }
        campos.append(("aviso", .texto(Self.avisoDaLetra(letra))))
        campos.append(("ganchos", .lista(letra.ganchos.map(Self.ganchoJSON))))
        campos.append(("secoes", .lista(secoesJSON)))
        campos.append(("secoes_sem_letra", .textos(semLetra)))
        return ResultadoDeFerramenta(texto: SaidaDaFerramenta.texto(.objeto(ObjetoJSON(campos))), aceita: true)
    }

    static func linhaJSON(_ l: LinhaDaLetra) -> JSONValor {
        var campos: [(String, JSONValor)] = [("id", .texto(l.id)), ("texto", .texto(l.texto))]
        if let g = l.inicioNaGrade { campos.append(("inicio", .lista(g.map { .real($0) }))) }
        if let g = l.fimNaGrade { campos.append(("fim", .lista(g.map { .real($0) }))) }
        if let s = l.inicioS { campos.append(("inicio_s", .real(s))) }
        if let g = l.gancho { campos.append(("gancho", .texto(g))) }
        if l.anacruse { campos.append(("anacruse", .booleano(true))) }
        if l.terminaDepoisDaSecao { campos.append(("termina_depois", .booleano(true))) }
        if let c = l.confianca { campos.append(("confianca", .real(c))) }
        campos.append(("palavras_incertas", .textos(l.palavras.filter(\.incerta).map(\.texto))))
        return .objeto(ObjetoJSON(campos))
    }

    static func ganchoJSON(_ g: Gancho) -> JSONValor {
        .objeto(ObjetoJSON([
            ("id", .texto(g.id)), ("texto", .texto(g.texto)), ("vezes", .inteiro(Int64(g.vezes))), ("secoes", .textos(g.secoes)),
        ]))
    }

    static func avisoDaLetra(_ l: LetraAlinhada) -> String {
        switch l.origem {
        case .colada where l.alinhamentoFraco:
            return "A letra foi corrigida pela letra colada, mas o alinhamento ficou fraco: os tempos podem errar."
        case .colada:
            return "A letra foi corrigida pela letra colada; os tempos vêm da transcrição e podem errar."
        case .transcrita:
            return "A letra foi transcrita da voz e pode errar palavras e tempos."
        case .coladaSemTempos:
            return "A letra é a colada, sem tempos nem seções."
        }
    }
}
