import Foundation

extension LimitesDoPlano {
    public static let flagDosInstrumentos: FlagDoMotor.ID = "F-INSTRUMENTOS"

    /// A sessão dos músicos de um job; nula sem a flag.
    static func instrumentos(_ flags: Set<FlagDoMotor.ID>, stems: StemsDoRender, analise: Analise, detalhes: DetalhesDaAnalise?) -> SessaoDeInstrumentos? {
        flags.contains(flagDosInstrumentos) ? SessaoDeInstrumentos(stems: stems, analise: analise, detalhes: detalhes) : nil
    }
}

extension CampoDoFormato2 {
    private static let chavesDoInstrumento = ["tipo", "timbre", "estilo", "complexidade", "intensidade", "viradas", "segue", "volume", "memento"]

    /// `secoes[].instrumentos`: os músicos da seção, no máximo um de cada tipo. O plano diz quem toca e com que intenção; as notas saem do app.
    public static let instrumentos = CampoDoFormato2(nome: "instrumentos", flag: LimitesDoPlano.flagDosInstrumentos) { valor, _, prefixo in
        let forma = "{tipo, timbre?, estilo?, complexidade?, intensidade?, viradas?, segue?, volume?}"
        guard case .lista(let itens) = valor else { return ["\(prefixo): instrumentos deve ser uma lista de \(forma)."] }
        var erros: [String] = []
        var tipos: Set<TipoDeInstrumento> = []
        for (j, item) in itens.enumerated() {
            let p = "\(prefixo).instrumentos[\(j)]"
            guard case .objeto(let o) = item else {
                erros.append("\(p): deve ser um objeto \(forma).")
                continue
            }
            let desconhecidas = o.chaves.filter { !chavesDoInstrumento.contains($0) }
            if !desconhecidas.isEmpty {
                erros.append("\(p): só aceita \(chavesDoInstrumento.joined(separator: ", ")) (recebi \(desconhecidas.map { "'\($0)'" }.joined(separator: ", "))); "
                             + "as notas saem do app, não do plano.")
            }
            guard case .texto(let t)? = o["tipo"], let tipo = TipoDeInstrumento(rawValue: t), TipoDeInstrumento.disponiveis.contains(tipo) else {
                erros.append("\(p).tipo: deve ser um de \(TipoDeInstrumento.disponiveis.map(\.rawValue).joined(separator: ", ")).")
                continue
            }
            if !tipos.insert(tipo).inserted { erros.append("\(p): a seção já tem um músico do tipo '\(tipo.rawValue)'.") }
            func umDe(_ chave: String, _ opcoes: [String]) {
                guard let v = o[chave], v != .nulo else { return }
                if case .texto(let t) = v, opcoes.contains(t) { return }
                erros.append("\(p).\(chave): deve ser um de \(opcoes.joined(separator: ", ")).")
            }
            umDe("timbre", tipo.timbres)
            umDe("estilo", EstilosMusicais.ids)
            umDe("segue", FonteDoRitmo.allCases.map(\.rawValue))
            for chave in ["complexidade", "intensidade", "viradas"] {
                guard let v = o[chave], v != .nulo else { continue }
                if case .inteiro(let n) = v, (0...100).contains(n) { continue }
                erros.append("\(p).\(chave): deve ser um inteiro de 0 a 100.")
            }
            if let v = o["volume"], v != .nulo, !(v.ehNumeroFinito && (0.2...1.5).contains(v.comoNumero ?? 0)) {
                erros.append("\(p).volume: deve ser um número entre 0.2 e 1.5.")
            }
            if let v = o["memento"], v != .nulo { erros += errosDoMemento(v, "\(p).memento", camadas: tipo.camadas + [.toque]) }
        }
        return erros
    }

    /// `memento`, na raiz: a escolha de cada camada para o remix todo. "Gerar de novo" soma 1.
    public static let memento = CampoDoFormato2(nome: "memento", flag: LimitesDoPlano.flagDosInstrumentos, nivel: .raiz) { valor, _, _ in
        errosDoMemento(valor, "memento", camadas: CamadaDaGeracao.allCases)
    }

    private static func errosDoMemento(_ valor: JSONValor, _ onde: String, camadas: [CamadaDaGeracao]) -> [String] {
        let nomes = camadas.map(\.rawValue).joined(separator: ", ")
        guard case .objeto(let o) = valor else { return ["\(onde): deve ser um objeto com uma escolha por camada (\(nomes))."] }
        return o.pares.compactMap { chave, v in
            guard camadas.contains(where: { $0.rawValue == chave }) else { return "\(onde): só aceita \(nomes) (recebi '\(chave)')." }
            if case .inteiro(let n) = v, (0...Int64(MementoDeSementes.maximo)).contains(n) { return nil }
            return "\(onde).\(chave): deve ser um inteiro de 0 a \(MementoDeSementes.maximo)."
        }
    }
}
