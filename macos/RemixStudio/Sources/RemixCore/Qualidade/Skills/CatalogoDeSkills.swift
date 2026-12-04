import CryptoKit
import Foundation

// Componente 10, D24 e D28 (tarefa 38.2): o catálogo das skills de produção do planejador v2, no formato Agent Skills (F104 em FONTES.md).
// Cada skill é um diretório em `Recursos/Skills/` com `SKILL.md` (frontmatter e corpo) e referências a um nível (`references/`, `exemplos/`).
// O catálogo confere o formato, o manifesto (SHA-256 de cada arquivo da versão), o orçamento de tokens e a política de evidência; uma skill que
// falha fica fora do catálogo, com os motivos, e o planejador segue com as outras (Error Scenario 15).

/// Uma skill do catálogo.
public struct Skill: Sendable, Identifiable, Equatable {
    /// O `name` do frontmatter, igual ao nome do diretório.
    public let id: String
    public let descricao: String
    /// `metadata.versao` (semver).
    public let versao: String
    /// O `metadata` do frontmatter (só textos).
    public let metadados: [String: String]
    /// O `SKILL.md` sem o frontmatter, byte a byte como no bundle.
    public let corpo: String
    /// Caminho relativo à skill (`references/evidencias.md`, `exemplos/ruim.json`) e o conteúdo.
    public let referencias: [String: String]
    /// SHA-256 do conjunto: das linhas "<caminho> <sha256 do arquivo>\n" de todos os arquivos da skill, em ordem de caminho.
    public let sha256: String
}

/// Uma skill que ficou fora do catálogo, com os motivos, para o Diagnóstico.
public struct SkillForaDoCatalogo: Sendable, Equatable {
    public let nome: String
    public let motivos: [String]
    /// "Skill <nome> fora do catálogo: <motivos>." (Error Scenario 15).
    public var mensagem: String { "Skill \(nome) fora do catálogo: \(motivos.joined(separator: "; "))." }
}

/// O que `corpo(_:referencia:)` devolve quando a skill ou a referência não existe; a ferramenta `carregar_skill` passa `mensagem` ao LLM.
public enum ErroDeSkill: Error, Sendable, Equatable {
    case desconhecida(nome: String, disponiveis: [String])
    case referenciaDesconhecida(skill: String, disponiveis: [String])

    public var mensagem: String {
        switch self {
        case .desconhecida(let nome, let disponiveis):
            "Não há skill \"\(nome)\". Skills disponíveis: \(disponiveis.joined(separator: ", "))."
        case .referenciaDesconhecida(let skill, let disponiveis):
            disponiveis.isEmpty ? "A skill \(skill) não tem referências."
                : "A skill \(skill) não tem essa referência. Referências: \(disponiveis.joined(separator: ", "))."
        }
    }
}

/// Um problema do bundle inteiro (sem pasta, sem FONTES.md ou manifesto, ou um deles mal formado): nenhuma skill pode ser conferida.
public enum ErroDoCatalogo: Error, Equatable, Sendable, LocalizedError {
    case ausente(String)
    case invalido(String)

    public var errorDescription: String? {
        switch self {
        case .ausente(let item): "As skills não estão no bundle do app: falta \(item)."
        case .invalido(let motivo): "As skills do bundle estão inválidas: \(motivo)."
        }
    }
}

/// A situação de uma fonte em `FONTES.md` (D28).
public enum SituacaoDaFonte: String, Sendable, Equatable, CaseIterable {
    case conferida
    case aConferir = "a conferir"
    case soResumo = "só resumo"
    case soPreprint = "só preprint"
}

/// O orçamento de tokens do catálogo (Componente 10, parâmetros iniciais revistos com M5).
public struct OrcamentoDeSkills: Sendable, Equatable {
    public var catalogo = 1_500
    public var fluxoDoProdutor = 1_000
    public var corpo = 3_000
    /// O corpo tem menos linhas que isto.
    public var linhasDoCorpo = 500
    public var referencia = 2_000

    public static let padrao = OrcamentoDeSkills()

    /// shortcut: 4 caracteres (escalares Unicode) por token, como os testes offline do design; a contagem da API entra no teste de 40.5.
    public static func estimarTokens(_ texto: String) -> Int { (texto.unicodeScalars.count + 3) / 4 }
}

public struct CatalogoDeSkills: Sendable {
    /// A skill que vai inteira na instrução de sistema.
    public static let nomeDoFluxo = "fluxo-do-produtor"

    /// `versao_bundle` do `manifesto.json`.
    public let versaoDoBundle: String
    /// As skills válidas, em ordem de nome.
    public let skills: [Skill]
    /// As inválidas e as do manifesto sem diretório, em ordem de nome.
    public let foraDoCatalogo: [SkillForaDoCatalogo]
    /// As entradas de FONTES.md, por identificador, para o visualizador de skills (tarefa 40.6).
    public let fontes: [String: FonteDoBundle]

    /// A pasta `Skills` do bundle (a do `limiares.json`).
    public static var urlDoBundle: URL? { Limiares.urlDoBundle?.deletingLastPathComponent() }

    /// O catálogo do bundle, conferido contra o `FONTES.md`, o `manifesto.json` e o `limiares.json` do próprio bundle.
    public static func carregarDoBundle() throws -> CatalogoDeSkills {
        guard let pasta = urlDoBundle else { throw ErroDoCatalogo.ausente("a pasta Skills") }
        return try carregar(de: pasta, limiares: try Limiares.doBundle())
    }

    /// O catálogo de uma pasta com o layout de `Recursos/Skills` (o bundle ou as skills de teste).
    public static func carregar(de pasta: URL, limiares: Limiares, orcamento: OrcamentoDeSkills = .padrao) throws -> CatalogoDeSkills {
        let entradas = try LeitorDeFontes.lerEntradas(texto(pasta.appending(path: "FONTES.md"), "FONTES.md"))
        let fontes = entradas.mapValues(\.situacao)
        let manifesto = try Manifesto(json: texto(pasta.appending(path: "manifesto.json"), "manifesto.json"))
        let nomes = try FileManager.default.contentsOfDirectory(atPath: pasta.path).filter { nome in
            var diretorio: ObjCBool = false
            return !nome.hasPrefix(".") && FileManager.default.fileExists(atPath: pasta.appending(path: nome).path, isDirectory: &diretorio) && diretorio.boolValue
        }.sorted()
        let contexto = ContextoDaValidacao(fontes: fontes, limiares: limiares, orcamento: orcamento, manifesto: manifesto)
        var skills: [Skill] = []
        var fora: [SkillForaDoCatalogo] = []
        for nome in nomes {
            switch ValidadorDeSkill.validar(pasta.appending(path: nome, directoryHint: .isDirectory), nome: nome, contexto) {
            case .success(let skill): skills.append(skill)
            case .failure(let falha): fora.append(SkillForaDoCatalogo(nome: nome, motivos: falha.motivos))
            }
        }
        for nome in manifesto.skills.keys.sorted() where !nomes.contains(nome) {
            fora.append(SkillForaDoCatalogo(nome: nome, motivos: ["está no manifesto, mas não no bundle"]))
        }
        return CatalogoDeSkills(versaoDoBundle: manifesto.versaoDoBundle, skills: skills, foraDoCatalogo: fora.sorted { $0.nome < $1.nome },
                                fontes: entradas)
    }

    /// O nome e a descrição de cada skill, em ordem de nome: os mesmos bytes para o mesmo bundle (Requisito 38.5).
    public func resumoParaInstrucao() -> String {
        var linhas = ["Skills de produção (bundle \(versaoDoBundle)). Carregue o corpo de uma com carregar_skill(nome) e uma referência com carregar_skill(nome, referencia)."]
        for skill in skills { linhas.append("- \(skill.id): \(skill.descricao)") }
        return linhas.joined(separator: "\n") + "\n"
    }

    /// O corpo do `SKILL.md` (sem o frontmatter) ou o conteúdo da referência, byte a byte como no bundle (Função 15).
    public func corpo(_ nome: String, referencia: String? = nil) throws(ErroDeSkill) -> String {
        guard let skill = skills.first(where: { $0.id == nome }) else {
            throw ErroDeSkill.desconhecida(nome: nome, disponiveis: skills.map(\.id))
        }
        guard let referencia else { return skill.corpo }
        guard let conteudo = skill.referencias[referencia] else {
            throw ErroDeSkill.referenciaDesconhecida(skill: nome, disponiveis: skill.referencias.keys.sorted())
        }
        return conteudo
    }

    private static func texto(_ url: URL, _ nome: String) throws -> String {
        guard FileManager.default.fileExists(atPath: url.path) else { throw ErroDoCatalogo.ausente(nome) }
        guard let texto = try? String(contentsOf: url, encoding: .utf8) else { throw ErroDoCatalogo.invalido("\(nome) não é texto UTF-8") }
        return texto
    }
}

/// As fontes do `FONTES.md`: o identificador de cada entrada (`**F12.** …`) e a primeira linha "- Situação: …" dela.
enum LeitorDeFontes {
    static func ler(_ texto: String) throws -> [String: SituacaoDaFonte] { try lerEntradas(texto).mapValues(\.situacao) }

    /// As entradas com a referência de cada uma (o resto da linha `**F12.** …`), para o visualizador de skills (tarefa 40.6).
    static func lerEntradas(_ texto: String) throws -> [String: FonteDoBundle] {
        var fontes: [String: FonteDoBundle] = [:]
        var atual: (id: String, referencia: String)?
        func fechar() throws {
            if let atual, fontes[atual.id] == nil { throw ErroDoCatalogo.invalido("FONTES.md: \(atual.id) sem 'Situação'") }
        }
        for linha in texto.split(separator: "\n", omittingEmptySubsequences: false) {
            if let m = linha.wholeMatch(of: /\*\*(F[0-9]+)\.\*\* (.+)/) {
                try fechar()
                let id = String(m.1)
                guard !fontes.keys.contains(id), id != atual?.id else { throw ErroDoCatalogo.invalido("FONTES.md: \(id) aparece duas vezes") }
                atual = (id, String(m.2))
            } else if let atual, fontes[atual.id] == nil, let m = linha.wholeMatch(of: /- Situação: (.+)/) {
                guard let situacao = SituacaoDaFonte(rawValue: String(m.1)) else {
                    throw ErroDoCatalogo.invalido("FONTES.md: \(atual.id) com situação desconhecida '\(m.1)'")
                }
                fontes[atual.id] = FonteDoBundle(id: atual.id, referencia: atual.referencia, situacao: situacao)
            }
        }
        try fechar()
        guard !fontes.isEmpty else { throw ErroDoCatalogo.invalido("FONTES.md sem entradas") }
        return fontes
    }
}

/// O `manifesto.json` (Modelo 10): a versão do bundle e, por skill, a versão, o SHA-256 de cada arquivo e os tokens estimados.
struct Manifesto {
    struct Entrada {
        let versao: String
        let arquivos: [String: String]
        let tokens: [String: Int]
    }

    let versaoDoBundle: String
    let skills: [String: Entrada]

    init(json texto: String) throws {
        func invalido(_ motivo: String) -> ErroDoCatalogo { .invalido("manifesto.json: \(motivo)") }
        guard case .objeto(let raiz)? = try? LeitorJSON.ler(texto), case .texto(let versao)? = raiz["versao_bundle"], case .lista(let itens)? = raiz["skills"] else {
            throw invalido("falta 'versao_bundle' ou 'skills'")
        }
        var skills: [String: Entrada] = [:]
        for item in itens {
            guard case .objeto(let o) = item, case .texto(let nome)? = o["nome"], case .texto(let versaoDaSkill)? = o["versao"],
                  case .objeto(let arquivos)? = o["arquivos"], case .objeto(let tokens)? = o["tokens_estimados"] else {
                throw invalido("entrada sem 'nome', 'versao', 'arquivos' ou 'tokens_estimados'")
            }
            guard skills[nome] == nil else { throw invalido("\(nome) aparece duas vezes") }
            var hashes: [String: String] = [:]
            for (caminho, valor) in arquivos.pares {
                guard case .texto(let hash) = valor else { throw invalido("\(nome): o hash de \(caminho) não é texto") }
                hashes[caminho] = hash
            }
            var estimados: [String: Int] = [:]
            for (chave, valor) in tokens.pares {
                guard case .inteiro(let n) = valor else { throw invalido("\(nome): os tokens de \(chave) não são inteiros") }
                estimados[chave] = Int(n)
            }
            skills[nome] = Entrada(versao: versaoDaSkill, arquivos: hashes, tokens: estimados)
        }
        versaoDoBundle = versao
        self.skills = skills
    }
}

struct ContextoDaValidacao {
    let fontes: [String: SituacaoDaFonte]
    let limiares: Limiares
    let orcamento: OrcamentoDeSkills
    let manifesto: Manifesto
}

struct FalhaDaSkill: Error {
    let motivos: [String]
}

/// A conferência de uma skill: formato, arquivos, manifesto, orçamento e evidência. Junta todos os motivos em vez de parar no primeiro.
enum ValidadorDeSkill {
    static let secoes = ["Quando usar", "O que fazer", "O que evitar", "Exemplos", "Como conferir", "Fontes"]
    private static let camposDoFrontmatter: Set<String> = ["name", "description", "license", "compatibility", "metadata", "allowed-tools"]

    static func validar(_ pasta: URL, nome: String, _ contexto: ContextoDaValidacao) -> Result<Skill, FalhaDaSkill> {
        var motivos: [String] = []
        // Os arquivos: SKILL.md na raiz e as referências a um nível, em pastas.
        let caminhos = ((try? FileManager.default.subpathsOfDirectory(atPath: pasta.path)) ?? []).filter { caminho in
            var diretorio: ObjCBool = false
            let partes = caminho.split(separator: "/")
            return !partes.contains { $0.hasPrefix(".") }
                && FileManager.default.fileExists(atPath: pasta.appending(path: caminho).path, isDirectory: &diretorio) && !diretorio.boolValue
        }.sorted()
        var conteudos: [String: String] = [:]
        var hashes: [String: String] = [:]
        for caminho in caminhos {
            guard let dados = FileManager.default.contents(atPath: pasta.appending(path: caminho).path) else {
                motivos.append("não consegui ler \(caminho)")
                continue
            }
            hashes[caminho] = SHA256.hash(data: dados).map { String(format: "%02x", $0) }.joined()
            guard let texto = String(data: dados, encoding: .utf8) else {
                motivos.append("\(caminho) não é texto UTF-8")
                continue
            }
            conteudos[caminho] = texto
        }
        guard let skillMD = conteudos["SKILL.md"] else { return .failure(FalhaDaSkill(motivos: motivos + ["falta o SKILL.md"])) }
        for caminho in caminhos where caminho != "SKILL.md" {
            let partes = caminho.split(separator: "/")
            if partes.count != 2 { motivos.append("\(caminho) não está a um nível do SKILL.md") }
            if !caminho.hasSuffix(".md") && !caminho.hasSuffix(".json") { motivos.append("\(caminho) não é .md nem .json") }
        }

        // O frontmatter (Agent Skills): name, description, metadata só com textos, versão semver.
        guard let separado = separarFrontmatter(skillMD) else {
            return .failure(FalhaDaSkill(motivos: motivos + ["o SKILL.md não começa com um frontmatter entre linhas '---'"]))
        }
        let (linhasDoFrontmatter, corpo) = separado
        var campos: [String: String] = [:]
        var metadados: [String: String] = [:]
        var dentroDoMetadata = false
        for linha in linhasDoFrontmatter where !linha.trimmingCharacters(in: .whitespaces).isEmpty {
            if linha.hasPrefix("  ") {
                guard dentroDoMetadata, let par = parChaveValor(String(linha.dropFirst(2))) else {
                    motivos.append("linha do frontmatter fora do formato: '\(linha)'")
                    continue
                }
                switch escalar(par.valor) {
                case .texto(let t): metadados[par.chave] = t
                case .outro: motivos.append("metadata.\(par.chave) não é texto")
                }
                continue
            }
            guard let par = parChaveValor(linha) else {
                motivos.append("linha do frontmatter fora do formato: '\(linha)'")
                continue
            }
            let (chave, valor) = (par.chave, par.valor)
            dentroDoMetadata = chave == "metadata" && valor.isEmpty
            guard camposDoFrontmatter.contains(chave) else {
                motivos.append("campo desconhecido no frontmatter: \(chave)")
                continue
            }
            if chave == "metadata" {
                if !valor.isEmpty { motivos.append("metadata não é um mapa") }
                continue
            }
            switch escalar(valor) {
            case .texto(let t): campos[chave] = t
            case .outro: motivos.append("\(chave) não é texto")
            }
        }
        let id = campos["name"] ?? ""
        if id.isEmpty { motivos.append("falta o name") }
        else if id.unicodeScalars.count > 64 || id.wholeMatch(of: /[a-z0-9]+(-[a-z0-9]+)*/) == nil {
            motivos.append("name fora da especificação (até 64 caracteres em a-z, 0-9 e hífens simples): \(id)")
        }
        if !id.isEmpty, id != nome { motivos.append("name '\(id)' diferente do diretório '\(nome)'") }
        let descricao = campos["description"] ?? ""
        if descricao.isEmpty || descricao.count > 1_024 { motivos.append("description vazia ou com mais de 1.024 caracteres") }
        if let compatibilidade = campos["compatibility"], compatibilidade.isEmpty || compatibilidade.count > 500 {
            motivos.append("compatibility vazia ou com mais de 500 caracteres")
        }
        let versao = metadados["versao"] ?? ""
        if versao.wholeMatch(of: /[0-9]+\.[0-9]+\.[0-9]+/) == nil { motivos.append("metadata.versao não é semver: '\(versao)'") }

        // O corpo: as seis seções do roteiro, as marcas de evidência e as referências citadas.
        let referencias = conteudos.filter { $0.key != "SKILL.md" }
        var citadas: Set<String> = []
        var declaradas: Set<String>?
        motivos += conferirCorpo(corpo, contexto, &citadas, &declaradas)
        for (caminho, texto) in referencias.sorted(by: { $0.key < $1.key }) where caminho.hasSuffix(".md") {
            motivos += conferirReferencia(texto, caminho: caminho, contexto, &citadas)
        }
        for (caminho, texto) in referencias.sorted(by: { $0.key < $1.key }) where caminho.hasSuffix(".json") {
            if (try? LeitorJSON.ler(texto)) == nil { motivos.append("\(caminho) não é JSON válido") }
        }
        if let declaradas {
            for id in declaradas.sorted() where contexto.fontes[id] == nil { motivos.append("Fontes cita \(id), que não está em FONTES.md") }
            if declaradas != citadas {
                let faltam = citadas.subtracting(declaradas).sorted(), sobram = declaradas.subtracting(citadas).sorted()
                motivos.append("a seção Fontes não bate com as marcas (faltam \(faltam), sobram \(sobram))")
            }
        }
        let mencionadas = Set(corpo.matches(of: /`([a-z0-9-]+\/[^`\s]+\.[a-z]+)`/).map { String($0.1) })
        for caminho in mencionadas.subtracting(referencias.keys).sorted() { motivos.append("o SKILL.md cita \(caminho), que não existe") }
        for caminho in Set(referencias.keys).subtracting(mencionadas).sorted() { motivos.append("\(caminho) não é citado no SKILL.md") }

        // O orçamento.
        let tokensDoCorpo = OrcamentoDeSkills.estimarTokens(corpo)
        let limiteDoCorpo = nome == CatalogoDeSkills.nomeDoFluxo ? contexto.orcamento.fluxoDoProdutor : contexto.orcamento.corpo
        if tokensDoCorpo > limiteDoCorpo { motivos.append("o corpo tem cerca de \(tokensDoCorpo) tokens, acima de \(limiteDoCorpo)") }
        let linhas = corpo.reduce(0) { $1 == "\n" ? $0 + 1 : $0 }
        if linhas >= contexto.orcamento.linhasDoCorpo { motivos.append("o corpo tem \(linhas) linhas, e o limite é menos de \(contexto.orcamento.linhasDoCorpo)") }
        var tokens = ["corpo": tokensDoCorpo]
        for (caminho, texto) in referencias.sorted(by: { $0.key < $1.key }) {
            let n = OrcamentoDeSkills.estimarTokens(texto)
            tokens[caminho] = n
            if n > contexto.orcamento.referencia { motivos.append("\(caminho) tem cerca de \(n) tokens, acima de \(contexto.orcamento.referencia)") }
        }

        // O manifesto da versão.
        if let entrada = contexto.manifesto.skills[nome] {
            if entrada.versao != versao { motivos.append("o manifesto tem a versão \(entrada.versao), e o SKILL.md diz \(versao)") }
            let noManifesto = Set(entrada.arquivos.keys), noBundle = Set(hashes.keys)
            if noManifesto != noBundle {
                motivos.append("arquivos diferentes do manifesto (faltam \(noBundle.subtracting(noManifesto).sorted()), sobram \(noManifesto.subtracting(noBundle).sorted()))")
            }
            for (caminho, hash) in hashes.sorted(by: { $0.key < $1.key }) where entrada.arquivos[caminho].map({ $0 != hash }) ?? false {
                motivos.append("o SHA-256 de \(caminho) não bate com o manifesto da versão \(entrada.versao)")
            }
            if entrada.tokens != tokens { motivos.append("os tokens estimados não batem com o manifesto") }
        } else {
            motivos.append("não está no manifesto")
        }

        guard motivos.isEmpty else { return .failure(FalhaDaSkill(motivos: motivos)) }
        let conjunto = hashes.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)\n" }.joined()
        let sha = SHA256.hash(data: Data(conjunto.utf8)).map { String(format: "%02x", $0) }.joined()
        return .success(Skill(id: id, descricao: descricao, versao: versao, metadados: metadados, corpo: corpo, referencias: referencias, sha256: sha))
    }

    // MARK: frontmatter

    /// As linhas entre os dois '---' e o corpo depois da segunda.
    static func separarFrontmatter(_ texto: String) -> ([String], String)? {
        guard texto.hasPrefix("---\n") else { return nil }
        let resto = texto.dropFirst(4)
        var linhas: [String] = []
        var indice = resto.startIndex
        while indice < resto.endIndex {
            let fim = resto[indice...].firstIndex(of: "\n") ?? resto.endIndex
            let linha = String(resto[indice..<fim])
            let proximo = fim < resto.endIndex ? resto.index(after: fim) : fim
            if linha == "---" { return (linhas, String(resto[proximo...])) }
            linhas.append(linha)
            indice = proximo
        }
        return nil
    }

    private static func parChaveValor(_ linha: String) -> (chave: String, valor: String)? {
        guard let m = linha.wholeMatch(of: /([A-Za-z0-9_-]+):(?: (.*))?/) else { return nil }
        return (String(m.1), String(m.2 ?? "").trimmingCharacters(in: .whitespaces))
    }

    private enum Escalar { case texto(String), outro }

    /// Um valor do YAML: entre aspas é texto; sem aspas, é texto se não for número, booleano, nulo, coleção ou algo que pediria aspas.
    private static func escalar(_ valor: String) -> Escalar {
        if valor.count >= 2, valor.hasPrefix("\""), valor.hasSuffix("\"") {
            return .texto(String(valor.dropFirst().dropLast()).replacingOccurrences(of: "\\\"", with: "\""))
        }
        if valor.count >= 2, valor.hasPrefix("'"), valor.hasSuffix("'") {
            return .texto(String(valor.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'"))
        }
        let minusculo = valor.lowercased()
        if ["true", "false", "yes", "no", "on", "off", "null", "~", ""].contains(minusculo) { return .outro }
        if valor.wholeMatch(of: /[-+]?([0-9]+(\.[0-9]*)?|\.[0-9]+)([eE][-+]?[0-9]+)?/) != nil { return .outro }
        if let primeiro = valor.first, "[]{}#&*!|>'\"%@`,?:-".contains(primeiro) { return .outro }
        if valor.contains(": ") || valor.contains(" #") { return .outro }
        return .texto(valor)
    }

    // MARK: corpo e evidência

    /// As seis seções em ordem, as regras de "O que fazer" e "O que evitar" e os identificadores da seção Fontes (só F<n>, por vírgula).
    private static func conferirCorpo(_ corpo: String, _ contexto: ContextoDaValidacao, _ citadas: inout Set<String>,
                                      _ declaradas: inout Set<String>?) -> [String] {
        var motivos: [String] = []
        var achadas: [String] = []
        var secao: String?
        for linha in corpo.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            if linha.hasPrefix("## ") {
                secao = String(linha.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                achadas.append(secao ?? "")
                if secao == "Fontes" { declaradas = [] }
                continue
            }
            if secao == "Fontes" {
                declaradas?.formUnion(linha.split(whereSeparator: { $0 == "," || $0.isWhitespace }).map(String.init))
                continue
            }
            guard let secao, secao == "O que fazer" || secao == "O que evitar", linha.hasPrefix("- ") else { continue }
            motivos += conferirMarca(linha, onde: secao, regra: true, mostraValores: secao == "O que fazer", contexto, &citadas)
        }
        if achadas != secoes { motivos.append("as seções do corpo são \(achadas), e o roteiro pede \(secoes)") }
        return motivos
    }

    /// Numa referência `.md`, toda linha de lista leva marca; sem a regra dos números, porque ali os números descrevem as fontes.
    private static func conferirReferencia(_ texto: String, caminho: String, _ contexto: ContextoDaValidacao, _ citadas: inout Set<String>) -> [String] {
        texto.split(separator: "\n", omittingEmptySubsequences: false).map(String.init).filter { $0.hasPrefix("- ") }.flatMap {
            conferirMarca($0, onde: caminho, regra: false, mostraValores: false, contexto, &citadas)
        }
    }

    /// Confere a marca no fim da linha: `[nível · transferência · F<n>, … · calibrável: L-…]` (D28 e Modelo 10).
    static func conferirMarca(_ linha: String, onde: String, regra: Bool, mostraValores: Bool, _ contexto: ContextoDaValidacao,
                              _ citadas: inout Set<String>) -> [String] {
        let resumo = String(linha.prefix(60))
        guard let m = linha.firstMatch(of: /\[([^\[\]]+)\]\s*$/) else { return ["\(onde): regra sem marca de evidência: '\(resumo)'"] }
        var partes = m.1.split(separator: "·").map { $0.trimmingCharacters(in: .whitespaces) }
        var motivos: [String] = []
        guard !partes.isEmpty else { return ["\(onde): marca vazia em '\(resumo)'"] }
        let nivel = partes.removeFirst()
        guard ["validado", "formalizado", "manual", "heurística"].contains(nivel) else { return ["\(onde): nível desconhecido '\(nivel)' em '\(resumo)'"] }
        var transferencia: String?
        if let primeira = partes.first, primeira == "direta" || primeira == "a validar" { transferencia = partes.removeFirst() }
        if transferencia == nil, nivel != "heurística" { motivos.append("\(onde): regra \(nivel) sem a transferência (direta ou a validar): '\(resumo)'") }
        guard !partes.isEmpty else { return motivos + ["\(onde): marca sem fonte nem limiar: '\(resumo)'"] }
        var fontes: [String] = []
        var limiares: [String] = []
        for parte in partes {
            if parte.hasPrefix("calibrável:") {
                limiares += parte.dropFirst("calibrável:".count).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            } else {
                fontes += parte.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            }
        }
        for id in fontes {
            if id.wholeMatch(of: /F[0-9]+/) == nil || contexto.fontes[id] == nil { motivos.append("\(onde): a fonte \(id) não está em FONTES.md") }
        }
        for id in limiares where contexto.limiares.entrada(id) == nil { motivos.append("\(onde): o limiar \(id) não está em limiares.json") }
        if nivel == "validado" || nivel == "formalizado" {
            if fontes.isEmpty { motivos.append("\(onde): regra \(nivel) sem fonte: '\(resumo)'") }
            for id in fontes where contexto.fontes[id].map({ $0 != .conferida }) ?? false {
                motivos.append("\(onde): regra \(nivel) cita \(id), que não está conferida")
            }
        }
        citadas.formUnion(fontes)
        guard regra else { return motivos }
        // A regra dos números (D28): um número no texto (fora de código e de datas) pede um limiar calibrável, salvo quando a fonte valida
        // aquele uso (transferência direta, só fontes conferidas); e, em "O que fazer", o texto mostra o valor de cada limiar de skill citado.
        let texto = String(linha[..<m.range.lowerBound]).replacing(/`[^`]*`/, with: "").replacing(/\b[0-9]{1,2}\/[0-9]{1,2}\b/, with: "")
        guard texto.contains(where: { $0.isASCII && $0.isNumber }) else { return motivos }
        let direta = transferencia == "direta" && !fontes.isEmpty && fontes.allSatisfy { contexto.fontes[$0] == .conferida }
        if limiares.isEmpty, !direta { motivos.append("\(onde): regra com número sem limiar calibrável: '\(resumo)'") }
        if mostraValores {
            for id in limiares {
                guard let e = contexto.limiares.entrada(id), e.tipo == .skill else { continue }
                let valor = formatoBR(e.valor)
                if !texto.contains(valor), !texto.contains(valor.replacingOccurrences(of: "-", with: "−")) {
                    motivos.append("\(onde): o texto não mostra o valor de \(id) (\(valor)): '\(resumo)'")
                }
            }
        }
        return motivos
    }

    /// O número como no texto das skills: inteiro sem casas, decimal com vírgula.
    static func formatoBR(_ valor: Double) -> String {
        if valor == valor.rounded(), abs(valor) < 1e15 { return String(Int64(valor)) }
        return String(valor).replacingOccurrences(of: ".", with: ",")
    }
}
