import CryptoKit
import Foundation

// Construtor determinístico de corpus para o RAG on-device:
// transforma o `CatalogoDeSkills` (via `FichaDaSkill`), `references/*.md`, `exemplos/*.json`, `Limiares` (`limiares.json`)
// e opcionalmente `[FlagDoMotor]` em trechos (`TrechoRAG`) com citações exatas e hash SHA-256 agregado do corpus.

public enum ConstrutorDeCorpusRAG {
    /// Constrói a lista ordenada e determinística de trechos a partir do conhecimento embutido do app.
    public static func construir(catalogo: CatalogoDeSkills, limiares: Limiares, flags: [FlagDoMotor] = []) -> [TrechoRAG] {
        var trechos: [TrechoRAG] = []

        // 1. Skills (por seção/bloco oficial da `FichaDaSkill`, mantendo âncora `skill#ancora`) + Evidências + Exemplos.
        for ficha in catalogo.fichas {
            let skill = ficha.skill
            for (idx, bloco) in ficha.blocos.enumerated() {
                let corpo = bloco.linhas.map(\.texto).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !corpo.isEmpty else { continue }
                let titulo = bloco.titulo.isEmpty ? skill.id : bloco.titulo
                let ancora = bloco.ancora.isEmpty ? "bloco-\(idx)" : bloco.ancora
                let id = "\(skill.id)#\(ancora)"

                var tags = Set<String>([skill.id, "skill"])
                for marca in bloco.linhas.compactMap(\.marca) {
                    tags.formUnion(marca.fontes)
                    tags.formUnion(marca.limiares)
                    tags.insert(marca.nivel)
                }

                let textoCompleto = "\(skill.id) — \(titulo)\n\(skill.descricao)\n\n\(corpo)"
                trechos.append(TrechoRAG(
                    id: id,
                    tipo: .skill,
                    fonte: skill.id,
                    titulo: titulo,
                    ancora: ancora,
                    conteudo: textoCompleto,
                    tags: tags.sorted(),
                    sha256: sha256Hex(textoCompleto)
                ))
            }

            // Referências (evidências em Markdown e exemplos em JSON)
            for caminho in skill.referencias.keys.sorted() {
                guard let conteudoBruto = skill.referencias[caminho] else { continue }
                if caminho.hasSuffix(".md") {
                    trechos.append(contentsOf: fatiarEvidenciaMarkdown(skill: skill, caminho: caminho, texto: conteudoBruto))
                } else if caminho.hasSuffix(".json") {
                    trechos.append(construirTrechoExemplo(skill: skill, caminho: caminho, jsonTexto: conteudoBruto))
                }
            }
        }

        // 2. Limiares calibráveis (`limiares.json`).
        for entrada in limiares.entradas.sorted(by: { $0.id < $1.id }) {
            let valorTexto = TextoDoLint.numero(entrada.valor)
            let corpo = """
                Limiar \(entrada.id): \(valorTexto) \(entrada.unidade)
                Tipo: \(entrada.tipo.rawValue) | Status: \(entrada.status) | Data: \(entrada.data)
                Origem: \(entrada.origem)
                """
            var tags = [entrada.id, entrada.tipo.rawValue, entrada.status, "limiar"]
            if let cal = entrada.calibradoEm { tags.append(cal) }
            trechos.append(TrechoRAG(
                id: "limiar:\(entrada.id)",
                tipo: .limiar,
                fonte: "limiares.json",
                titulo: entrada.id,
                ancora: entrada.id,
                conteudo: corpo,
                tags: Array(Set(tags)).sorted(),
                sha256: sha256Hex(corpo)
            ))
        }

        // 3. Catálogo de flags do motor (`FlagDoMotor`), quando fornecido.
        for flag in flags.sorted(by: { $0.id < $1.id }) {
            let sintomas = flag.sintomas.map(String.init).joined(separator: ", ")
            let buses = flag.busesAlterados.joined(separator: ", ")
            let campos = CampoDoFormato2.catalogo.filter { $0.flag == flag.id }
            let linhaCampos = campos.isEmpty ? "" : "\nCampos do formato 2: " + campos.map { "\($0.nome) (\($0.nivel == .raiz ? "raiz" : "seção"))" }.joined(separator: ", ")
            let corpo = """
                Flag do motor \(flag.id) (estado: \(flag.estado.rawValue))
                Sintomas tratados: [\(sintomas)]
                Buses alterados: \(buses)
                Altera análise: \(flag.alteraAnalise ? "sim" : "não")\(linhaCampos)
                """
            var tags = [flag.id, "flag", flag.estado.rawValue] + flag.busesAlterados + campos.map(\.nome)
            for s in flag.sintomas { tags.append("sintoma_\(s)") }
            trechos.append(TrechoRAG(
                id: "flag:\(flag.id)",
                tipo: .flag,
                fonte: "catalogo_flags",
                titulo: flag.id,
                ancora: flag.id,
                conteudo: corpo,
                tags: Array(Set(tags)).sorted(),
                sha256: sha256Hex(corpo)
            ))
        }

        // Garante unicidade determinística de ids
        var vistos: Set<String> = []
        var unicos: [TrechoRAG] = []
        for t in trechos {
            if vistos.insert(t.id).inserted {
                unicos.append(t)
            }
        }
        return unicos.sorted { $0.id < $1.id }
    }

    /// Calcula SHA-256 determinístico do conjunto inteiro de trechos (detecta qualquer mudança no bundle).
    public static func hashDoCorpus(_ trechos: [TrechoRAG]) -> String {
        let linhas = trechos.sorted { $0.id < $1.id }.map { "\($0.id)|\($0.sha256)" }.joined(separator: "\n")
        return sha256Hex(linhas)
    }

    // MARK: Helpers de chunking

    private static func fatiarEvidenciaMarkdown(skill: Skill, caminho: String, texto: String) -> [TrechoRAG] {
        var secoes: [(titulo: String, ancora: String, linhas: [String])] = []
        var tituloAtual = caminho
        var ancoraAtual = FichaDaSkill.ancora(caminho)
        var linhasAtuais: [String] = []

        func fechar() {
            let corpo = linhasAtuais.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !corpo.isEmpty {
                secoes.append((tituloAtual, ancoraAtual, linhasAtuais))
            }
        }

        for linha in texto.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            if let m = linha.wholeMatch(of: /(#{1,4}) +(.+)/) {
                fechar()
                tituloAtual = String(m.2).trimmingCharacters(in: .whitespaces)
                ancoraAtual = FichaDaSkill.ancora(tituloAtual)
                linhasAtuais = []
            } else {
                linhasAtuais.append(linha)
            }
        }
        fechar()

        return secoes.enumerated().map { idx, sec in
            let corpo = sec.linhas.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            let ancora = sec.ancora.isEmpty ? "ev-\(idx)" : sec.ancora
            let id = "\(skill.id)/\(caminho)#\(ancora)"
            var tags = Set<String>([skill.id, "evidencia", caminho])
            for m in corpo.matches(of: /L-[A-Z0-9-]+/) { tags.insert(String(m.0)) }
            for m in corpo.matches(of: /\bF[0-9]+\b/) { tags.insert(String(m.0)) }
            let textoCompleto = "\(skill.id) (\(caminho)) — \(sec.titulo)\n\n\(corpo)"
            return TrechoRAG(
                id: id,
                tipo: .evidencia,
                fonte: skill.id,
                titulo: sec.titulo,
                ancora: "\(caminho)#\(ancora)",
                conteudo: textoCompleto,
                tags: tags.sorted(),
                sha256: sha256Hex(textoCompleto)
            )
        }
    }

    private static func construirTrechoExemplo(skill: Skill, caminho: String, jsonTexto: String) -> TrechoRAG {
        let nomeArquivo = URL(fileURLWithPath: caminho).lastPathComponent
        let ehRuim = nomeArquivo.hasPrefix("ruim")
        let ehBom = nomeArquivo.hasPrefix("bom")
        var tags = Set<String>([skill.id, "exemplo", nomeArquivo])
        if ehBom { tags.insert("exemplo_bom") }
        if ehRuim { tags.insert("exemplo_ruim") }

        var resumoExtra: [String] = []
        if case .objeto(let obj) = try? LeitorJSON.ler(jsonTexto) {
            if case .texto(let kit)? = obj["kit"] {
                tags.insert(kit)
                resumoExtra.append("kit=\(kit)")
            }
            if let bpm = obj["bpm"]?.comoDoublePython {
                resumoExtra.append("bpm=\(Int(bpm))")
            }
            if case .texto(let just)? = obj["justificativa"] {
                resumoExtra.append("justificativa: \(just)")
            }
            if case .texto(let nota)? = obj["por_que"] {
                resumoExtra.append("nota: \(nota)")
            }
        }
        let rotulo = ehBom ? "Exemplo bom" : (ehRuim ? "Exemplo ruim" : "Exemplo")
        let cabecalho = "\(rotulo) (\(skill.id)/\(caminho))" + (resumoExtra.isEmpty ? "" : " — " + resumoExtra.joined(separator: " | "))
        let corpoLimitado = String(jsonTexto.prefix(1600))
        let conteudo = "\(cabecalho)\n\(corpoLimitado)"
        return TrechoRAG(
            id: "\(skill.id)/\(caminho)",
            tipo: .exemplo,
            fonte: skill.id,
            titulo: "\(rotulo): \(nomeArquivo)",
            ancora: caminho,
            conteudo: conteudo,
            tags: tags.sorted(),
            sha256: sha256Hex(conteudo)
        )
    }

    private static func sha256Hex(_ texto: String) -> String {
        SHA256.hash(data: Data(texto.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
