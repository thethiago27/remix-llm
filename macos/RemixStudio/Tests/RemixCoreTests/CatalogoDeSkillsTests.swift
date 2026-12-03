import Foundation
import Testing
@testable import RemixCore

// Tarefa 38.2: o catálogo de skills com skills de teste (Componente 10, Função 15, Requisito 38, Error Scenario 15).

@Suite("Catálogo de skills (tarefa 38.2)")
struct CatalogoDeSkillsTests {
    /// Carrega uma pasta com a skill `alvo` (os arquivos dados) e uma vizinha boa, e devolve os motivos da alvo (vazio se ela entrou).
    private func motivos(_ arquivos: [String: String], manifesto: [String: String]? = nil, orcamento: OrcamentoDeSkills = .padrao,
                         nome: String = "alvo") throws -> [String] {
        let vizinha = SkillsDeTeste.boa("vizinha")
        let pasta = try SkillsDeTeste.criar([nome: arquivos, "vizinha": vizinha], manifesto: [nome: manifesto ?? arquivos, "vizinha": vizinha])
        defer { try? FileManager.default.removeItem(at: pasta) }
        let catalogo = try SkillsDeTeste.carregar(pasta, orcamento: orcamento)
        #expect(catalogo.skills.contains { $0.id == "vizinha" }, "a skill boa ao lado também saiu: \(catalogo.foraDoCatalogo.map(\.mensagem))")
        return catalogo.foraDoCatalogo.first { $0.nome == nome }?.motivos ?? []
    }

    private func comSkillMD(_ texto: String) -> [String: String] {
        var arquivos = SkillsDeTeste.boa("alvo")
        arquivos["SKILL.md"] = texto
        return arquivos
    }

    @Test("uma skill boa entra no catálogo com nome, descrição, versão, metadados, o corpo sem o frontmatter, as referências e o hash do conjunto")
    func skillBoa() throws {
        let arquivos = SkillsDeTeste.boa("alvo")
        let pasta = try SkillsDeTeste.criar(["alvo": arquivos])
        defer { try? FileManager.default.removeItem(at: pasta) }
        let catalogo = try SkillsDeTeste.carregar(pasta)
        #expect(catalogo.foraDoCatalogo.isEmpty, "\(catalogo.foraDoCatalogo.map(\.mensagem))")
        let skill = try #require(catalogo.skills.first)
        #expect(skill.id == "alvo" && skill.versao == "0.1.0" && skill.descricao == "Skill de teste. Use nos testes do catálogo.")
        #expect(skill.metadados == ["versao": "0.1.0", "revisado_em": "2026-12-03"])
        let skillMD = try #require(arquivos["SKILL.md"])
        let fimDoFrontmatter = try #require(skillMD.range(of: "\n---\n"))
        #expect(skill.corpo == String(skillMD[fimDoFrontmatter.upperBound...]))
        #expect(skill.referencias == arquivos.filter { $0.key != "SKILL.md" })
        let conjunto = arquivos.sorted { $0.key < $1.key }.map { "\($0.key) \(SkillsDeTeste.sha256($0.value))\n" }.joined()
        #expect(skill.sha256 == SkillsDeTeste.sha256(conjunto))
        #expect(catalogo.versaoDoBundle == "0.1.0")
    }

    @Test("frontmatter fora da especificação Agent Skills deixa a skill fora, com o motivo, e a vizinha fica")
    func frontmatter() throws {
        let casos: [(String, String, String)] = [
            ("name maiúsculo", SkillsDeTeste.skillMD(nome: "Alvo"), "name fora da especificação"),
            ("name com hífen duplo", SkillsDeTeste.skillMD(nome: "al--vo"), "name fora da especificação"),
            ("name de 65 caracteres", SkillsDeTeste.skillMD(nome: String(repeating: "a", count: 65)), "name fora da especificação"),
            ("name diferente do diretório", SkillsDeTeste.skillMD(nome: "outra"), "diferente do diretório"),
            ("description de 1.025 caracteres", SkillsDeTeste.skillMD(nome: "alvo", descricao: String(repeating: "a", count: 1_025)), "description vazia ou com mais de 1.024"),
            ("description com dois-pontos sem aspas", SkillsDeTeste.skillMD(nome: "alvo", descricao: "Faz isto: aquilo"), "description não é texto"),
            ("metadata com número sem aspas", SkillsDeTeste.skillMD(nome: "alvo", versao: "1.0"), "metadata.versao não é texto"),
            ("versão que não é semver", SkillsDeTeste.skillMD(nome: "alvo", versao: "\"1.0\""), "não é semver"),
            ("campo desconhecido", SkillsDeTeste.skillMD(nome: "alvo", extraNoFrontmatter: "autor: eu\n"), "campo desconhecido no frontmatter: autor"),
            ("sem frontmatter", "# Sem frontmatter\n", "não começa com um frontmatter"),
        ]
        for (caso, texto, esperado) in casos {
            let m = try motivos(comSkillMD(texto))
            #expect(m.contains { $0.contains(esperado) }, "\(caso): \(m)")
        }
        #expect(try motivos(comSkillMD(SkillsDeTeste.skillMD(nome: "alvo", descricao: "\"Faz isto: aquilo\""))).isEmpty, "entre aspas, o dois-pontos vale")
    }

    @Test("hash divergente do manifesto deixa a skill fora: o texto mudou sem mudar a versão, ou a versão mudou sem o manifesto")
    func manifesto() throws {
        let boa = SkillsDeTeste.boa("alvo")
        var mudada = boa
        mudada["SKILL.md"] = (boa["SKILL.md"] ?? "").replacingOccurrences(of: "Nos testes.", with: "Nos testes, e em mais lugares.")
        #expect(try motivos(mudada, manifesto: boa).contains { $0.contains("o SHA-256 de SKILL.md não bate com o manifesto da versão 0.1.0") })
        var versaoNova = boa
        versaoNova["SKILL.md"] = SkillsDeTeste.skillMD(nome: "alvo", versao: "\"0.2.0\"")
        let m = try motivos(versaoNova, manifesto: boa)
        #expect(m.contains { $0.contains("o manifesto tem a versão 0.1.0, e o SKILL.md diz 0.2.0") }, "\(m)")
        var semExemplo = boa
        semExemplo["exemplos/bom.json"] = nil
        semExemplo["SKILL.md"] = SkillsDeTeste.skillMD(nome: "alvo", exemplos: "- `references/evidencias.md`: as fontes.")
        #expect(try motivos(semExemplo, manifesto: boa).contains { $0.contains("arquivos diferentes do manifesto") })
    }

    @Test("marca de evidência: sem marca, fonte ou limiar que não existe, validado sem fonte conferida, número sem limiar e valor do limiar fora do texto")
    func evidencia() throws {
        let casos: [(String, String, String)] = [
            ("sem marca", "- Use frases de oito compassos", "regra sem marca de evidência"),
            ("fonte desconhecida", "- Use frases longas [heurística · F9]", "a fonte F9 não está em FONTES.md"),
            ("limiar desconhecido", "- Use frases longas [heurística · calibrável: L-NAO]", "o limiar L-NAO não está em limiares.json"),
            ("validado com fonte a conferir", "- Use frases longas [validado · a validar · F2]", "cita F2, que não está conferida"),
            ("formalizado com só preprint", "- Use frases longas [formalizado · direta · F3]", "cita F3, que não está conferida"),
            ("validado sem transferência", "- Use frases longas [validado · F1]", "sem a transferência"),
            ("nível desconhecido", "- Use frases longas [lei · F1]", "nível desconhecido"),
            ("número sem limiar", "- Use 16 compassos [heurística · F3]", "regra com número sem limiar calibrável"),
            ("número com limiar de skill sem o valor", "- Use 16 compassos [heurística · calibrável: L-A]", "o texto não mostra o valor de L-A (8)"),
        ]
        for (caso, regra, esperado) in casos {
            var regras = SkillsDeTeste.regras
            regras[2] = regra
            let m = try motivos(comSkillMD(SkillsDeTeste.skillMD(nome: "alvo", regras: regras)))
            #expect(m.contains { $0.contains(esperado) }, "\(caso): \(m)")
        }
        // O que vale: número com limiar de portão (sem a regra do valor), número com fonte conferida e transferência direta, data, código.
        for (regra, fontes) in [("- Fique acima de −34 dB [heurística · calibrável: L-B]", "F1, F2"),
                                ("- O Short-term usa janela de 3 s [formalizado · direta · F1]", "F1, F2"),
                                ("- Como no plano de 27/11 [heurística · F3]", "F1, F2, F3"),
                                ("- Use `compassos: 4` no breque [heurística · F3]", "F1, F2, F3")] {
            var regras = SkillsDeTeste.regras
            regras[2] = regra
            let m = try motivos(comSkillMD(SkillsDeTeste.skillMD(nome: "alvo", regras: regras, fontes: fontes)))
            #expect(m.isEmpty, "\(regra): \(m)")
        }
        // Em "O que evitar", o número pede limiar, mas o texto não precisa mostrar o valor (é o anti-exemplo medido).
        let evitar = SkillsDeTeste.skillMD(nome: "alvo", evitar: "- Drops de 12 compassos [heurística · F2 · calibrável: L-A]")
        #expect(try motivos(comSkillMD(evitar)).isEmpty)
        var semMarcaNaReferencia = SkillsDeTeste.boa("alvo")
        semMarcaNaReferencia["references/evidencias.md"] = "# Evidências\n\n- Um estudo sem marca\n"
        #expect(try motivos(semMarcaNaReferencia).contains { $0.contains("references/evidencias.md: regra sem marca de evidência") })
    }

    @Test("as seis seções do roteiro na ordem, e a seção Fontes igual às fontes das marcas")
    func roteiro() throws {
        var secoes = ValidadorDeSkill.secoes
        secoes.swapAt(1, 2)
        #expect(try motivos(comSkillMD(SkillsDeTeste.skillMD(nome: "alvo", secoes: secoes))).contains { $0.contains("as seções do corpo são") })
        #expect(try motivos(comSkillMD(SkillsDeTeste.skillMD(nome: "alvo", secoes: Array(ValidadorDeSkill.secoes.dropLast(2)) + ["Fontes"])))
            .contains { $0.contains("as seções do corpo são") })
        #expect(try motivos(comSkillMD(SkillsDeTeste.skillMD(nome: "alvo", secoes: ValidadorDeSkill.secoes + ["Extra"])))
            .contains { $0.contains("as seções do corpo são") })
        #expect(try motivos(comSkillMD(SkillsDeTeste.skillMD(nome: "alvo", fontes: "F1, F2"))).contains { $0.contains("a seção Fontes não bate com as marcas") })
        #expect(try motivos(comSkillMD(SkillsDeTeste.skillMD(nome: "alvo", fontes: "F1, F2, F3, F9"))).contains { $0.contains("Fontes cita F9") })
    }

    @Test("referências a um nível, citadas no SKILL.md e existentes; exemplos em JSON válido")
    func referencias() throws {
        var funda = SkillsDeTeste.boa("alvo")
        funda["references/a/b.md"] = "# Funda\n"
        #expect(try motivos(funda).contains { $0.contains("references/a/b.md não está a um nível do SKILL.md") })
        var naoCitada = SkillsDeTeste.boa("alvo")
        naoCitada["exemplos/outro.json"] = "{}\n"
        #expect(try motivos(naoCitada).contains { $0.contains("exemplos/outro.json não é citado no SKILL.md") })
        var semArquivo = SkillsDeTeste.boa("alvo")
        semArquivo["exemplos/bom.json"] = nil
        #expect(try motivos(semArquivo).contains { $0.contains("o SKILL.md cita exemplos/bom.json, que não existe") })
        var invalido = SkillsDeTeste.boa("alvo")
        invalido["exemplos/bom.json"] = "{\"tipo\": "
        #expect(try motivos(invalido).contains { $0.contains("exemplos/bom.json não é JSON válido") })
        var naRaiz = SkillsDeTeste.boa("alvo")
        naRaiz["NOTAS.md"] = "# Notas\n"
        #expect(try motivos(naRaiz).contains { $0.contains("NOTAS.md não está a um nível do SKILL.md") })
    }

    @Test("orçamento: o corpo, as linhas, cada referência, e o fluxo-do-produtor com o limite dele")
    func orcamento() throws {
        // O limite fica no tamanho da vizinha (a skill boa), que passa; a alvo é maior e fica fora.
        let boa = SkillsDeTeste.boa("alvo")
        let corpoDaBoa = ValidadorDeSkill.separarFrontmatter(boa["SKILL.md"] ?? "")?.1 ?? ""
        let tokensDaBoa = OrcamentoDeSkills.estimarTokens(corpoDaBoa)
        let linhasDaBoa = corpoDaBoa.filter { $0 == "\n" }.count
        var regras = SkillsDeTeste.regras
        regras += (0..<30).map { _ in "- Regra extra \(String(repeating: "com mais texto ", count: 4))[heurística · F3]" }
        let maior = comSkillMD(SkillsDeTeste.skillMD(nome: "alvo", regras: regras))
        let tokensDaMaior = OrcamentoDeSkills.estimarTokens(ValidadorDeSkill.separarFrontmatter(maior["SKILL.md"] ?? "")?.1 ?? "")
        var apertado = OrcamentoDeSkills.padrao
        apertado.corpo = tokensDaBoa
        #expect(try motivos(maior, orcamento: apertado).contains { $0.contains("o corpo tem cerca de \(tokensDaMaior) tokens, acima de \(tokensDaBoa)") })
        apertado = .padrao
        apertado.linhasDoCorpo = linhasDaBoa + 1
        #expect(try motivos(maior, orcamento: apertado).contains { $0.contains("linhas, e o limite é menos de \(linhasDaBoa + 1)") })
        apertado = .padrao
        apertado.referencia = OrcamentoDeSkills.estimarTokens(boa["references/evidencias.md"] ?? "")
        var referenciaMaior = boa
        referenciaMaior["references/evidencias.md"] = (boa["references/evidencias.md"] ?? "") + "- Mais um estudo, com mais texto [heurística · F2]\n"
        #expect(try motivos(referenciaMaior, orcamento: apertado).contains { $0.contains("references/evidencias.md tem cerca de") })
        // O fluxo-do-produtor usa o limite próprio, e não o das outras.
        var fluxo = SkillsDeTeste.boa(CatalogoDeSkills.nomeDoFluxo)
        fluxo["SKILL.md"] = SkillsDeTeste.skillMD(nome: CatalogoDeSkills.nomeDoFluxo, regras: regras)
        apertado = .padrao
        apertado.fluxoDoProdutor = tokensDaBoa
        #expect(try motivos(fluxo, orcamento: apertado, nome: CatalogoDeSkills.nomeDoFluxo).contains { $0.contains("acima de \(tokensDaBoa)") })
        #expect(try motivos(maior, orcamento: apertado).isEmpty)
    }

    @Test("o resumo traz nome e descrição em ordem fixa, com os mesmos bytes a cada carga")
    func resumo() throws {
        let pasta = try SkillsDeTeste.criar(["b-skill": SkillsDeTeste.boa("b-skill"), "a-skill": SkillsDeTeste.boa("a-skill")])
        defer { try? FileManager.default.removeItem(at: pasta) }
        let um = try SkillsDeTeste.carregar(pasta).resumoParaInstrucao()
        let dois = try SkillsDeTeste.carregar(pasta).resumoParaInstrucao()
        #expect(Array(um.utf8) == Array(dois.utf8))
        #expect(um == """
        Skills de produção (bundle 0.1.0). Carregue o corpo de uma com carregar_skill(nome) e uma referência com carregar_skill(nome, referencia).
        - a-skill: Skill de teste. Use nos testes do catálogo.
        - b-skill: Skill de teste. Use nos testes do catálogo.

        """)
    }

    @Test("corpo(_:referencia:) devolve o corpo e as referências byte a byte e, para o que não existe, o erro com a lista do que existe")
    func corpo() throws {
        let arquivos = SkillsDeTeste.boa("alvo")
        let pasta = try SkillsDeTeste.criar(["alvo": arquivos])
        defer { try? FileManager.default.removeItem(at: pasta) }
        let catalogo = try SkillsDeTeste.carregar(pasta)
        #expect(try catalogo.corpo("alvo") == catalogo.skills[0].corpo)
        #expect(try catalogo.corpo("alvo", referencia: "references/evidencias.md") == arquivos["references/evidencias.md"])
        #expect(try catalogo.corpo("alvo", referencia: "exemplos/bom.json") == arquivos["exemplos/bom.json"])
        #expect(throws: ErroDeSkill.desconhecida(nome: "nao-existe", disponiveis: ["alvo"])) { try catalogo.corpo("nao-existe") }
        #expect(throws: ErroDeSkill.referenciaDesconhecida(skill: "alvo", disponiveis: ["exemplos/bom.json", "references/evidencias.md"])) {
            try catalogo.corpo("alvo", referencia: "references/outra.md")
        }
        #expect(ErroDeSkill.desconhecida(nome: "x", disponiveis: ["a", "b"]).mensagem == "Não há skill \"x\". Skills disponíveis: a, b.")
        #expect(ErroDeSkill.referenciaDesconhecida(skill: "a", disponiveis: ["r.md"]).mensagem == "A skill a não tem essa referência. Referências: r.md.")
    }

    @Test("a skill inválida e a do manifesto sem diretório aparecem no Diagnóstico com a mensagem do Error Scenario 15")
    func diagnostico() throws {
        let boa = SkillsDeTeste.boa("alvo")
        let pasta = try SkillsDeTeste.criar(["alvo": boa], manifesto: ["alvo": boa, "sumida": SkillsDeTeste.boa("sumida")])
        defer { try? FileManager.default.removeItem(at: pasta) }
        let catalogo = try SkillsDeTeste.carregar(pasta)
        #expect(catalogo.skills.map(\.id) == ["alvo"])
        #expect(catalogo.foraDoCatalogo.map(\.mensagem) == ["Skill sumida fora do catálogo: está no manifesto, mas não no bundle."])
        let fora = SkillForaDoCatalogo(nome: "x", motivos: ["a", "b"])
        #expect(fora.mensagem == "Skill x fora do catálogo: a; b.")
    }

    @Test("FONTES.md ou manifesto ausente ou mal formado é erro do bundle")
    func erroDoBundle() throws {
        let boa = SkillsDeTeste.boa("alvo")
        for (caso, fontes) in [("sem situação", "**F1.** Fonte.\n- Usada em: nada\n"), ("situação desconhecida", "**F1.** Fonte.\n- Situação: lida\n"),
                               ("repetida", "**F1.** A.\n- Situação: conferida\n\n**F1.** B.\n- Situação: conferida\n")] {
            let pasta = try SkillsDeTeste.criar(["alvo": boa], fontes: fontes)
            defer { try? FileManager.default.removeItem(at: pasta) }
            #expect(throws: ErroDoCatalogo.self, "\(caso)") { try SkillsDeTeste.carregar(pasta) }
        }
        let pasta = try SkillsDeTeste.criar(["alvo": boa])
        defer { try? FileManager.default.removeItem(at: pasta) }
        try "{\"skills\": []}".write(to: pasta.appending(path: "manifesto.json"), atomically: true, encoding: .utf8)
        #expect(throws: ErroDoCatalogo.self) { try SkillsDeTeste.carregar(pasta) }
        try FileManager.default.removeItem(at: pasta.appending(path: "manifesto.json"))
        #expect(throws: ErroDoCatalogo.ausente("manifesto.json")) { try SkillsDeTeste.carregar(pasta) }
    }
}
