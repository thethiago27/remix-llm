import CryptoKit
import Foundation
@testable import RemixCore

// Tarefas 38.2 e 38.3: uma pasta com o layout de `Recursos/Skills` (FONTES.md, manifesto.json e uma pasta por skill), para as skills de teste.

enum SkillsDeTeste {
    static let fontes = """
    # Fontes de teste

    **F1.** Fonte conferida. Revista de teste 1(1), 2020.
    - Situação: conferida
    - Conferido: p. 1, Tabela 1.

    **F2.** Fonte a conferir. Livro de teste, 2010.
    - Situação: a conferir
    - O que conferir: tudo.

    **F3.** Fonte só preprint. arXiv de teste, 2026.
    - Situação: só preprint

    """

    /// L-A é de skill (8, e o texto tem de mostrar o valor), L-B é de portão (sem a regra do valor).
    static func limiares() throws -> Limiares {
        try Limiares(json: LeitorJSON.ler("""
        {"versao": 1, "limiares": [
          {"id": "L-A", "tipo": "skill", "valor": 8, "unidade": "compassos", "status": "a validar", "origem": "skill de teste", "data": "2026-12-03"},
          {"id": "L-B", "tipo": "portao_suave", "valor": -34.5, "unidade": "dB", "status": "a validar", "origem": "portão de teste", "data": "2026-12-03"}
        ]}
        """))
    }

    /// As regras de "O que fazer" da skill boa; os testes trocam uma delas para quebrar a skill.
    static let regras = [
        "- Use frases de 8 compassos [validado · a validar · F1 · calibrável: L-A]",
        "- Corte seco antes do drop [manual · a validar · F2]",
        "- Prefira um recurso por build [heurística · F3]",
    ]

    /// O SKILL.md de uma skill que passa em tudo, com as partes que os testes mudam.
    static func skillMD(nome: String, descricao: String = "Skill de teste. Use nos testes do catálogo.", versao: String = "\"0.1.0\"",
                        extraNoFrontmatter: String = "", regras: [String] = regras, evitar: String = "- Builds iguais [heurística · F2]",
                        exemplos: String = "- `exemplos/bom.json`: um exemplo.\n- `references/evidencias.md`: as fontes.",
                        secoes: [String] = ValidadorDeSkill.secoes, fontes: String = "F1, F2, F3") -> String {
        var corpo: [String: String] = [
            "Quando usar": "- Nos testes.",
            "O que fazer": regras.joined(separator: "\n"),
            "O que evitar": evitar,
            "Exemplos": exemplos,
            "Como conferir": "- Com o lint.",
            "Fontes": fontes,
        ]
        corpo["Extra"] = "- Uma seção fora do roteiro."
        let texto = secoes.map { "## \($0)\n\n\(corpo[$0] ?? "")\n" }.joined(separator: "\n")
        return "---\nname: \(nome)\ndescription: \(descricao)\nlicense: uso pessoal\n\(extraNoFrontmatter)metadata:\n  versao: \(versao)\n  revisado_em: \"2026-12-03\"\n---\n\n# Teste\n\n\(texto)"
    }

    /// Os arquivos de uma skill boa.
    static func boa(_ nome: String) -> [String: String] {
        ["SKILL.md": skillMD(nome: nome),
         "references/evidencias.md": "# Evidências\n\n- Um estudo com 24 pessoas [validado · a validar · F1]\n",
         "exemplos/bom.json": "{\"tipo\": \"bom\"}\n"]
    }

    /// A entrada do manifesto que os arquivos dão (o SHA-256 de cada um e os tokens estimados).
    static func entradaDoManifesto(_ nome: String, _ arquivos: [String: String], versao: String = "0.1.0") -> String {
        var hashes: [String] = []
        var tokens: [String] = []
        for (caminho, texto) in arquivos.sorted(by: { $0.key < $1.key }) {
            hashes.append("\"\(caminho)\": \"\(sha256(texto))\"")
            if caminho == "SKILL.md" {
                let corpo = ValidadorDeSkill.separarFrontmatter(texto)?.1 ?? texto
                tokens.append("\"corpo\": \(OrcamentoDeSkills.estimarTokens(corpo))")
            } else {
                tokens.append("\"\(caminho)\": \(OrcamentoDeSkills.estimarTokens(texto))")
            }
        }
        return "{\"nome\": \"\(nome)\", \"versao\": \"\(versao)\", \"arquivos\": {\(hashes.joined(separator: ", "))}, \"tokens_estimados\": {\(tokens.joined(separator: ", "))}}"
    }

    static func sha256(_ texto: String) -> String { SHA256.hash(data: Data(texto.utf8)).map { String(format: "%02x", $0) }.joined() }

    /// Cria a pasta. O manifesto sai dos arquivos de `manifesto` (por padrão, os mesmos de `skills`), para os testes poderem mudar um arquivo
    /// depois de o manifesto estar pronto, como quem muda o texto sem mudar a versão.
    static func criar(_ skills: [String: [String: String]], manifesto: [String: [String: String]]? = nil, fontes: String = fontes) throws -> URL {
        let pasta = FileManager.default.temporaryDirectory.appending(path: "skills-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
        try fontes.write(to: pasta.appending(path: "FONTES.md"), atomically: true, encoding: .utf8)
        let entradas = (manifesto ?? skills).sorted(by: { $0.key < $1.key }).map { entradaDoManifesto($0.key, $0.value) }
        try "{\"versao_bundle\": \"0.1.0\", \"skills\": [\(entradas.joined(separator: ", "))]}\n"
            .write(to: pasta.appending(path: "manifesto.json"), atomically: true, encoding: .utf8)
        for (nome, arquivos) in skills {
            for (caminho, texto) in arquivos {
                let url = pasta.appending(path: nome).appending(path: caminho)
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try texto.write(to: url, atomically: true, encoding: .utf8)
            }
        }
        return pasta
    }

    static func carregar(_ pasta: URL, orcamento: OrcamentoDeSkills = .padrao) throws -> CatalogoDeSkills {
        try CatalogoDeSkills.carregar(de: pasta, limiares: limiares(), orcamento: orcamento)
    }
}
