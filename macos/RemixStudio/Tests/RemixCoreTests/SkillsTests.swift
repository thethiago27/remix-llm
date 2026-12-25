import Foundation
import PropertyBased
import Testing
@testable import RemixCore

// Tarefa 38.3, Propriedade 31 (Requisitos 38.1, 38.4 e 38.5): para toda skill do bundle, o frontmatter segue a especificação Agent Skills e o
// nome é o do diretório; o corpo e as referências cabem no orçamento; as referências ficam a um nível do SKILL.md; o hash de cada arquivo bate
// com o manifesto da versão; toda marca de evidência cita uma fonte de FONTES.md ou um limiar de limiares.json; toda regra validado ou
// formalizado cita fonte conferida; e o resumo do catálogo tem os mesmos bytes para a mesma versão do bundle. Roda sobre as 17
// skills do bundle real e sobre skills de teste geradas.

@Suite("Propriedade 31: catálogo de skills íntegro (tarefa 38.3)")
struct SkillsTests {
    static let esperadas = ["camadas-e-loops", "efeitos-e-transicoes", "espaco-da-voz", "fluxo-do-produtor", "forma-e-fraseado", "funk-de-baile", "grave-808-e-kick",
                            "harmonia-e-afinacao", "house-e-vertentes", "loudness-e-dinamica", "mixagem-de-set-dj", "pop", "punk-rock", "synth-pop",
                            "tempo-e-groove", "tensao-e-drop", "voz-esticada-e-artefatos"]

    /// Retrato do bundle 0.11.0: as 17 skills sem instrumentos programados, só com voz, stems e loops do Catálogo.
    static let retratoDoResumo = (versao: "0.11.0", sha256: "45f5a7afc34a5c4d4c14aa1804f2ec73134b62a6aea8b5b63f2838ae982f1f19")
    static let retratoDasSkills: [String: (versao: String, sha256: String)] = [
        "camadas-e-loops": ("0.3.0", "328ca197bb847e5ece36b6ef7c68d3daecf67171ade2c546af654f8a660bc3a6"),
        "efeitos-e-transicoes": ("0.4.0", "0f029085c207ca4e04b51b7bb61c319962029e728ded88bbe33b2cfd2a73659a"),
        "espaco-da-voz": ("0.4.0", "1c0d30c6974c883a598a2276fe194ecd00643aa6e6329c0c72c51f7b610b1bcb"),
        "fluxo-do-produtor": ("0.5.0", "7ee087d463b3a208c2bea3ae958a95cf74999d6a02a6bb4c7b42873efaf88ec6"),
        "forma-e-fraseado": ("0.3.1", "be8a0c0b93003f9608673b29ddc10bbfbfbfc03e72822547a55d1ee09ac43df5"),
        "funk-de-baile": ("0.4.0", "fe608e51cb0d4847093f4a331fc3c982cd7a3494dd0ea80c7f877d2fc6d03d5e"),
        "grave-808-e-kick": ("0.4.0", "4484d912371f83595b14f1c855e9445d79e52b8e6398c927f4420cd438179e17"),
        "harmonia-e-afinacao": ("0.4.0", "2e35557c733124a1607093e2448594741b6bb28df1833ec69c0d54f733462fcf"),
        "house-e-vertentes": ("0.4.0", "b619ed23601e5677ba230bd22fbd05f444fe1e3c067af5013616da32c6124798"),
        "loudness-e-dinamica": ("0.6.0", "fd3a704bb4937b19ce2938bb0af027a069d55782ab7a45a17eccef028a0b76e4"),
        "mixagem-de-set-dj": ("0.4.0", "6c43043d7dcd8cd8a05f4bdb16b42a0c7292ae0fb44d299360d487f6f60042bd"),
        "pop": ("0.2.0", "5b78b669148b7453387087e787db0770e2444f8afd5c4c4d8cab09035bc31cc6"),
        "punk-rock": ("0.3.0", "c58cfc08b6458b670733b70b29ee166188a0f90eb72106fae8cdb28918b35715"),
        "synth-pop": ("0.2.0", "13386169558e6181286db5ee64992b52830cbd991a9ddb50b52589b95a6256f9"),
        "tempo-e-groove": ("0.4.0", "48257c67d10b650886b6550b5acd186cf45fa946bc4e2af40fba7c1fb3ffdb3c"),
        "tensao-e-drop": ("0.4.0", "8220eb8823fe9555494a5754fa3623b48db202d23b054365e656df0400372f0c"),
        "voz-esticada-e-artefatos": ("0.4.1", "67009778254ca6ad80b70b892fe58c68e53155992a1725d245752b51b6e81e61"),
    ]

    // MARK: o bundle real

    @Test("no bundle real, as 17 skills entram no catálogo, com o nome do diretório, a descrição, o orçamento e as referências a um nível")
    func bundleReal() throws {
        let catalogo = try CatalogoDeSkills.carregarDoBundle()
        #expect(catalogo.foraDoCatalogo.isEmpty, "\(catalogo.foraDoCatalogo.map(\.mensagem))")
        #expect(catalogo.skills.map(\.id) == Self.esperadas)
        for skill in catalogo.skills {
            #expect(skill.id.unicodeScalars.count <= 64 && skill.id.wholeMatch(of: /[a-z0-9]+(-[a-z0-9]+)*/) != nil, "\(skill.id)")
            #expect(!skill.descricao.isEmpty && skill.descricao.count <= 1_024, "\(skill.id)")
            #expect(skill.versao.wholeMatch(of: /[0-9]+\.[0-9]+\.[0-9]+/) != nil, "\(skill.id): \(skill.versao)")
            let limite = skill.id == CatalogoDeSkills.nomeDoFluxo ? 1_000 : 3_000
            let tokens = OrcamentoDeSkills.estimarTokens(skill.corpo)
            #expect(tokens <= limite, "\(skill.id): \(tokens) tokens")
            #expect(skill.corpo.filter { $0 == "\n" }.count < 500, "\(skill.id)")
            #expect(!skill.referencias.isEmpty, "\(skill.id): sem exemplos")
            for (caminho, texto) in skill.referencias {
                #expect(caminho.split(separator: "/").count == 2, "\(skill.id): \(caminho)")
                #expect(OrcamentoDeSkills.estimarTokens(texto) <= 2_000, "\(skill.id): \(caminho)")
            }
            #expect(skill.referencias.keys.contains { $0.hasPrefix("exemplos/") }, "\(skill.id): sem exemplos/")
            print("SKILL \(skill.id) \(skill.versao): corpo ~\(tokens) tokens, \(skill.referencias.count) referências")
        }
        let resumo = OrcamentoDeSkills.estimarTokens(catalogo.resumoParaInstrucao())
        print("RESUMO ~\(resumo) tokens")
        #expect(resumo <= 1_500)
    }

    @Test("no bundle real, toda marca cita uma fonte de FONTES.md ou um limiar de limiares.json, e toda regra validado ou formalizado cita fonte conferida")
    func evidenciaNoBundle() throws {
        let pasta = try #require(CatalogoDeSkills.urlDoBundle)
        let fontes = try LeitorDeFontes.ler(String(contentsOf: pasta.appending(path: "FONTES.md"), encoding: .utf8))
        let limiares = try Limiares.doBundle()
        let catalogo = try CatalogoDeSkills.carregarDoBundle()
        var niveis: [String: Int] = [:]
        var regras = 0
        for skill in catalogo.skills {
            let textos = [("SKILL.md", skill.corpo)] + skill.referencias.filter { $0.key.hasSuffix(".md") }.sorted { $0.key < $1.key }
            for (arquivo, texto) in textos {
                for linha in texto.split(separator: "\n") where linha.hasPrefix("- ") {
                    guard let m = linha.firstMatch(of: /\[([^\[\]]+)\]\s*$/) else { continue }
                    regras += 1
                    let nivel = String(m.1.split(separator: "·").first ?? "").trimmingCharacters(in: .whitespaces)
                    niveis[nivel, default: 0] += 1
                    let ids = m.1.matches(of: /F[0-9]+/).map { String($0.0) }
                    let ls = m.1.matches(of: /L-[A-Z0-9-]+/).map { String($0.0) }
                    #expect(!ids.isEmpty || !ls.isEmpty, "\(skill.id)/\(arquivo): marca sem fonte nem limiar: \(linha)")
                    for id in ids { #expect(fontes[id] != nil, "\(skill.id)/\(arquivo): \(id) não está em FONTES.md") }
                    for l in ls { #expect(limiares.entrada(l) != nil, "\(skill.id)/\(arquivo): \(l) não está em limiares.json") }
                    if nivel == "validado" || nivel == "formalizado" {
                        for id in ids { #expect(fontes[id] == .conferida, "\(skill.id)/\(arquivo): \(nivel) cita \(id), \(String(describing: fontes[id]))") }
                    }
                }
            }
        }
        print("MARCAS \(regras): \(niveis.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))")
        #expect(regras > 0)
    }

    @Test("o resumo do bundle tem os mesmos bytes a cada carga e o do retrato da versão do bundle")
    func retratoDoResumo() throws {
        let um = try CatalogoDeSkills.carregarDoBundle()
        let dois = try CatalogoDeSkills.carregarDoBundle()
        #expect(Array(um.resumoParaInstrucao().utf8) == Array(dois.resumoParaInstrucao().utf8))
        let sha = SkillsDeTeste.sha256(um.resumoParaInstrucao())
        print("RESUMO_SHA256 \(um.versaoDoBundle) \(sha)")
        if um.versaoDoBundle == Self.retratoDoResumo.versao {
            #expect(sha == Self.retratoDoResumo.sha256, "o resumo mudou sem mudar a versão do bundle \(um.versaoDoBundle): suba versao_bundle e atualize o retrato")
        } else {
            Issue.record("a versão do bundle passou a \(um.versaoDoBundle): atualize o retrato do resumo")
        }
    }

    @Test("hash novo com versão velha reprova: cada skill com a versão do retrato tem o hash do retrato")
    func retratoDasVersoes() throws {
        let catalogo = try CatalogoDeSkills.carregarDoBundle()
        #expect(Set(catalogo.skills.map(\.id)) == Set(Self.retratoDasSkills.keys))
        for skill in catalogo.skills {
            print("SKILL_SHA256 \(skill.id) \(skill.versao) \(skill.sha256)")
            guard let retrato = Self.retratoDasSkills[skill.id] else { continue }
            if skill.versao == retrato.versao {
                #expect(skill.sha256 == retrato.sha256, "\(skill.id) mudou sem mudar a versão \(skill.versao): hash novo com versão velha")
            } else {
                Issue.record("\(skill.id) passou de \(retrato.versao) a \(skill.versao): atualize o retrato")
            }
        }
    }

    // MARK: skills de teste geradas

    enum Mutacao: CaseIterable {
        case nomeMaiusculo, nomeDiferente, nomeHifenDuplo, nomeLongo, descricaoLonga, descricaoVazia, metadataNaoTexto, campoDesconhecido
        case hashDivergente, versaoSemManifesto, foraDoManifesto
        case semMarca, fonteDesconhecida, limiarDesconhecido, validadoSemConferida, validadoSemTransferencia, numeroSemLimiar, valorAusente
        case referenciaFunda, referenciaNaoCitada, citacaoSemArquivo, exemploInvalido
        case secaoFaltando, secoesForaDeOrdem, fontesDiferentes, corpoAcimaDoOrcamento, referenciaAcimaDoOrcamento
    }

    /// A skill boa com a mutação, o manifesto que vale (nil: o dos próprios arquivos; vazio: sem entrada), o orçamento e o motivo esperado.
    static func aplicar(_ mutacao: Mutacao, linha: Int, n: Int) -> (arquivos: [String: String], manifesto: [String: String]?, orcamento: OrcamentoDeSkills, esperado: String) {
        let boa = SkillsDeTeste.boa("alvo")
        var arquivos = boa
        var manifesto: [String: String]?
        var orcamento = OrcamentoDeSkills.padrao
        func skillMD(_ texto: String) { arquivos["SKILL.md"] = texto }
        func regra(_ texto: String) {
            var regras = SkillsDeTeste.regras
            regras[linha] = texto
            skillMD(SkillsDeTeste.skillMD(nome: "alvo", regras: regras))
        }
        let esperado: String
        switch mutacao {
        case .nomeMaiusculo: skillMD(SkillsDeTeste.skillMD(nome: "Alvo\(n)")); esperado = "name fora da especificação"
        case .nomeDiferente: skillMD(SkillsDeTeste.skillMD(nome: "outra-\(n)")); esperado = "diferente do diretório"
        case .nomeHifenDuplo: skillMD(SkillsDeTeste.skillMD(nome: "al--vo\(n)")); esperado = "name fora da especificação"
        case .nomeLongo: skillMD(SkillsDeTeste.skillMD(nome: String(repeating: "a", count: 65 + n % 30))); esperado = "name fora da especificação"
        case .descricaoLonga: skillMD(SkillsDeTeste.skillMD(nome: "alvo", descricao: String(repeating: "a", count: 1_025 + n))); esperado = "description vazia ou com mais de 1.024"
        case .descricaoVazia: skillMD(SkillsDeTeste.skillMD(nome: "alvo", descricao: "")); esperado = "description vazia"
        case .metadataNaoTexto: skillMD(SkillsDeTeste.skillMD(nome: "alvo", versao: "\(n).0")); esperado = "metadata.versao não é texto"
        case .campoDesconhecido: skillMD(SkillsDeTeste.skillMD(nome: "alvo", extraNoFrontmatter: "autor\(n): eu\n")); esperado = "campo desconhecido no frontmatter"
        case .hashDivergente:
            manifesto = boa
            switch linha {
            case 0: skillMD((boa["SKILL.md"] ?? "").replacingOccurrences(of: "- Nos testes.", with: "- Nos testes, \(n) vezes."))
            case 1: arquivos["references/evidencias.md"] = (boa["references/evidencias.md"] ?? "") + "- Mais um estudo, o \(n) [heurística · F2]\n"
            default: arquivos["exemplos/bom.json"] = "{\"tipo\": \"bom\", \"n\": \(n)}\n"
            }
            esperado = "não bate com o manifesto da versão 0.1.0"
        case .versaoSemManifesto:
            manifesto = boa
            skillMD(SkillsDeTeste.skillMD(nome: "alvo", versao: "\"1.\(n).0\""))
            esperado = "o manifesto tem a versão 0.1.0"
        case .foraDoManifesto: manifesto = [:]; esperado = "não está no manifesto"
        case .semMarca: regra("- Regra sem marca, a \(n)"); esperado = "regra sem marca de evidência"
        case .fonteDesconhecida: regra("- Regra [heurística · F\(900 + n)]"); esperado = "não está em FONTES.md"
        case .limiarDesconhecido: regra("- Regra [heurística · calibrável: L-X\(n)]"); esperado = "não está em limiares.json"
        case .validadoSemConferida: regra("- Regra [\(n % 2 == 0 ? "validado" : "formalizado") · a validar · \(n % 3 == 0 ? "F3" : "F2")]"); esperado = "que não está conferida"
        case .validadoSemTransferencia: regra("- Regra [validado · F1]"); esperado = "sem a transferência"
        case .numeroSemLimiar: regra("- Use \(n) compassos [heurística · F3]"); esperado = "regra com número sem limiar calibrável"
        case .valorAusente: regra("- Use \(10 + n % 7) compassos [heurística · calibrável: L-A]"); esperado = "o texto não mostra o valor de L-A"
        case .referenciaFunda: arquivos["references/sub/x\(n).md"] = "# Funda\n"; esperado = "não está a um nível do SKILL.md"
        case .referenciaNaoCitada: arquivos["exemplos/extra\(n).json"] = "{}\n"; esperado = "não é citado no SKILL.md"
        case .citacaoSemArquivo: arquivos["exemplos/bom.json"] = nil; esperado = "que não existe"
        case .exemploInvalido: arquivos["exemplos/bom.json"] = "{\"n\": \(n),"; esperado = "não é JSON válido"
        case .secaoFaltando:
            var secoes = ValidadorDeSkill.secoes
            secoes.remove(at: linha + 1)
            skillMD(SkillsDeTeste.skillMD(nome: "alvo", secoes: secoes)); esperado = "as seções do corpo são"
        case .secoesForaDeOrdem:
            var secoes = ValidadorDeSkill.secoes
            secoes.swapAt(linha, linha + 1 + n % 2)
            skillMD(SkillsDeTeste.skillMD(nome: "alvo", secoes: secoes)); esperado = "as seções do corpo são"
        case .fontesDiferentes: skillMD(SkillsDeTeste.skillMD(nome: "alvo", fontes: ["F1, F2", "F2, F3", "F1, F2, F3, F\(900 + n)"][linha])); esperado = "Fontes"
        case .corpoAcimaDoOrcamento:
            // O orçamento fica no tamanho da vizinha (que é a skill boa), e a alvo ganha uma regra longa.
            orcamento.corpo = OrcamentoDeSkills.estimarTokens(ValidadorDeSkill.separarFrontmatter(boa["SKILL.md"] ?? "")?.1 ?? "")
            var regras = SkillsDeTeste.regras
            regras.append("- Uma regra longa " + String(repeating: "com mais palavras ", count: 20 + n % 40) + "[heurística · F3]")
            skillMD(SkillsDeTeste.skillMD(nome: "alvo", regras: regras))
            esperado = "o corpo tem cerca de"
        case .referenciaAcimaDoOrcamento:
            orcamento.referencia = OrcamentoDeSkills.estimarTokens(boa["references/evidencias.md"] ?? "")
            arquivos["references/evidencias.md"] = (boa["references/evidencias.md"] ?? "")
                + (0..<(5 + n % 20)).map { "- Mais um estudo, o \($0) [heurística · F2]\n" }.joined()
            esperado = "references/evidencias.md tem cerca de"
        }
        return (arquivos, manifesto, orcamento, esperado)
    }

    @Test("Propriedade 31 nas skills de teste: para toda mutação gerada, a skill mudada fica fora com o motivo, e a boa ao lado entra")
    func mutacoes() async {
        await propertyCheck(count: 160, input: Gen.int(in: 0...(Mutacao.allCases.count - 1)), Gen.int(in: 0...2), Gen.int(in: 1...999)) { indice, linha, n in
            let mutacao = Mutacao.allCases[indice]
            let caso = Self.aplicar(mutacao, linha: linha, n: n)
            let vizinha = SkillsDeTeste.boa("vizinha")
            var noManifesto = ["vizinha": vizinha]
            if let manifesto = caso.manifesto {
                if !manifesto.isEmpty { noManifesto["alvo"] = manifesto }
            } else {
                noManifesto["alvo"] = caso.arquivos
            }
            do {
                let pasta = try SkillsDeTeste.criar(["alvo": caso.arquivos, "vizinha": vizinha], manifesto: noManifesto)
                defer { try? FileManager.default.removeItem(at: pasta) }
                let catalogo = try SkillsDeTeste.carregar(pasta, orcamento: caso.orcamento)
                #expect(catalogo.skills.map(\.id) == ["vizinha"], "\(mutacao): \(catalogo.skills.map(\.id))")
                let motivos = catalogo.foraDoCatalogo.first { $0.nome == "alvo" }?.motivos ?? []
                #expect(motivos.contains { $0.contains(caso.esperado) }, "\(mutacao) (linha \(linha), n \(n)): \(motivos)")
                #expect(!catalogo.resumoParaInstrucao().contains("- alvo:"))
            } catch {
                Issue.record("\(mutacao): \(error)")
            }
        }
    }

    @Test("Propriedade 31 nas skills de teste: skills boas geradas entram, em ordem de nome, e o resumo tem os mesmos bytes a cada carga")
    func boasGeradas() async {
        let marcas = [("- Prefira um recurso por build [heurística · F3]", "F1, F2, F3"), ("- Corte seco [manual · a validar · F2]", "F1, F2"),
                      ("- O Short-term usa janela de 3 s [formalizado · direta · F1]", "F1, F2"), ("- Use 8 compassos [heurística · calibrável: L-A]", "F1, F2")]
        await propertyCheck(count: 60, input: Gen.int(in: 1...4), Gen.int(in: 1...900), Gen.int(in: 0...(marcas.count - 1))) { quantas, tamanho, variante in
            var skills: [String: [String: String]] = [:]
            let descricao = String(repeating: "Faz a coisa e diz quando usar. ", count: 40).prefix(tamanho).trimmingCharacters(in: .whitespaces)
            for i in (1...quantas).reversed() {
                var regras = SkillsDeTeste.regras
                regras[2] = marcas[variante].0
                var arquivos = SkillsDeTeste.boa("boa-\(i)")
                arquivos["SKILL.md"] = SkillsDeTeste.skillMD(nome: "boa-\(i)", descricao: descricao.isEmpty ? "x" : descricao, regras: regras,
                                                             fontes: marcas[variante].1)
                skills["boa-\(i)"] = arquivos
            }
            do {
                let pasta = try SkillsDeTeste.criar(skills)
                defer { try? FileManager.default.removeItem(at: pasta) }
                let um = try SkillsDeTeste.carregar(pasta)
                let dois = try SkillsDeTeste.carregar(pasta)
                #expect(um.foraDoCatalogo.isEmpty, "\(um.foraDoCatalogo.map(\.mensagem))")
                #expect(um.skills.map(\.id) == (1...quantas).map { "boa-\($0)" })
                #expect(Array(um.resumoParaInstrucao().utf8) == Array(dois.resumoParaInstrucao().utf8))
                for skill in um.skills {
                    #expect(try um.corpo(skill.id) == skill.corpo)
                    #expect(um.resumoParaInstrucao().contains("- \(skill.id): \(skill.descricao)\n"))
                }
            } catch {
                Issue.record("\(error)")
            }
        }
    }
}
