import CryptoKit
import Foundation
import Testing
@testable import RemixCore

// As sessões A/B de aprovação das flags (34.3 a 36.16) no armazém REAL do app, uma por flag: a mesma versão do plano nos dois lados, sem flags na
// linha de base e com a flag na candidata, nas 4 músicas da linha de base, 3 repetições e 2 controles. Escreve dados do usuário, então só roda com
// `REMIX_AB_FLAGS=1`, fora da suíte normal. Decisões do usuário em 05/12/2026: "I'm your girl right" fica no plano a 164 BPM; as três flags que
// só agem no funk (F-GRAVE-DUCK, F-GRAVE-SAT-MULTIBANDA e F-BREQUE-COM-CAUDA) usam uma versão nova do plano funk das regras, e as outras o plano
// house das regras (a versão já ouvida na 31.5). Os dois lados não têm sirene, pela regra do usuário das sessões da 25.8: a versão funk vai à
// escuta na cópia sem sirene. Nenhuma versão de plano que já existe muda.
//
// Uma flag cujo trecho sai igual nos dois lados em alguma música não ganha sessão: o `prepararAB` recusa, e o passo anota as músicas no resumo
// (`.build/tmp/r17/sessoes-das-flags.json`) para o usuário decidir. Rodar de novo reaproveita as sessões que já atendem o pedido. As sessões que
// já existiam no armazém ficam com o mesmo SHA-256. O passo 2 (`passo2`) trata as flags que saíram iguais no passo 1, pelas decisões do usuário
// anotadas em `flagsDoPasso2`.

private let ligada = ProcessInfo.processInfo.environment["REMIX_AB_FLAGS"] == "1"

enum SessoesDasFlags {
    typealias L = LinhaDeBase

    /// As flags com parada A/B, na ordem das tarefas, e o preset das regras do plano de cada uma.
    static let flags: [(id: FlagDoMotor.ID, tarefa: String, estilo: String)] = [
        ("F-GRAVE-DUCK", "34.3", "funk"), ("F-GRAVE-SAT-MULTIBANDA", "34.5", "funk"), ("F-MASTER-DINAMICO", "34.7", "house"),
        ("F-VOZ-POR-SECAO", "34.9", "house"), ("F-FX-SEM-SUB", "34.11", "house"), ("F-BREQUE-COM-CAUDA", "34.13", "funk"),
        ("F-ESTICAR-CONTINUO", "36.2", "house"), ("F-ESTICAR-OPCOES", "36.4", "house"), ("F-CHOPS-LIMITE", "36.6", "house"),
        ("F-SWING-VOCAL", "36.8", "house"), ("F-GRADE-LOCAL", "36.10", "house"), ("F-BAIXO-ROBUSTO", "36.12", "house"),
        ("F-TOM-CONFIANCA", "36.14", "house"), ("F-AFINACAO-REFERENCIA", "36.16", "house"),
    ]

    static let semente: UInt64 = 20_261_205
    static let saida = L.repositorioDoGit.appendingPathComponent(".build/tmp/r17", isDirectory: true)

    /// O rótulo do plano na sessão: o preset, igual nas 4 músicas (o BPM de cada uma está na versão do plano e no resumo).
    static func rotuloDoPlano(_ estilo: String) -> String { estilo == "funk" ? "regras funk (sem sirene)" : "regras \(estilo)" }

    /// O passo 2 (decisões do usuário em 05/12/2026, depois do passo 1): as três flags que saíram iguais nas 4 músicas com o plano house usam uma
    /// versão nova do plano garage das regras (swing 0,2 e chops), nas músicas em que o trecho muda; a F-GRADE-LOCAL fica com as 3 músicas em que
    /// ela muda; a F-AFINACAO-REFERENCIA, só com "I'm your girl right". Com uma música só, 6 repetições, para um resultado unânime chegar a
    /// p ≈ 0,016 (a escolha do usuário para a afinação, estendida a qualquer sessão de uma música).
    static let flagsDoPasso2: [(id: FlagDoMotor.ID, tarefa: String, estilo: String, musicas: [String]?)] = [
        ("F-CHOPS-LIMITE", "36.6", "garage", nil), ("F-SWING-VOCAL", "36.8", "garage", nil), ("F-TOM-CONFIANCA", "36.14", "garage", nil),
        ("F-GRADE-LOCAL", "36.10", "house", ["Guess", "Hot & Sexy", "Danceteria"]), ("F-AFINACAO-REFERENCIA", "36.16", "house", ["I'm your girl right"]),
    ]

    /// A versão do plano que vai à escuta no preset: a house já ouvida na 31.5; outro preset (o funk no passo 1, o garage no passo 2), criado aqui
    /// se faltar e, se tiver sirene, na cópia sem sirene.
    static func versaoDeEscuta(_ m: L.Musica, estilo: String) async throws -> (projeto: Projeto.ID, versao: Int, bpm: Double) {
        var p = try await L.projeto(de: m)
        if estilo != "house", L.versao(p, L.etiquetaDasRegras(estilo, semSirene: false)) == nil {
            let analisado = try await L.rodar(.analisar, p.id)
            let analise = try #require(analisado.analise), stems = try #require(analisado.stems)
            let dados = try PlanejadorPorRegras(bpmAlvo: L.bpm, estilo: estilo).planejar(analise, stems: stems)
            let validacao = validarPlano(dados, analise: analise, stems: stems)
            try #require(validacao.ok, "\(m.rotulo) \(estilo): \(validacao.erros)")
            _ = try await L.repositorio.salvarVersaoDoPlano(dados, origem: .regras, planejador: L.etiquetaDasRegras(estilo, semSirene: false), transporte: nil,
                                                             modelo: nil, skills: [], em: p.id)
            p = try await L.repositorio.carregar(p.id)
        }
        if estilo != "house", L.versao(p, L.etiquetaDasRegras(estilo, semSirene: true)) == nil {
            let numero = try #require(L.versao(p, L.etiquetaDasRegras(estilo, semSirene: false)))
            let dados = try await L.repositorio.carregarPlano(versao: numero, em: p.id)
            if try Plano(json: dados).secoes.contains(where: { $0.fx.contains(.sirene) }) {
                _ = try await L.repositorio.salvarVersaoDoPlano(L.planoSemSirene(dados), origem: .edicao, planejador: L.etiquetaDasRegras(estilo, semSirene: true),
                                                                 transporte: nil, modelo: nil, skills: [], em: p.id)
                p = try await L.repositorio.carregar(p.id)
            }
        }
        let numero = try #require(L.versao(p, L.versaoDeEscuta(p, estilo: estilo)), "\(m.rotulo): sem o plano \(estilo)")
        let plano = try Plano(json: try await L.repositorio.carregarPlano(versao: numero, em: p.id))
        try #require(!plano.secoes.contains { $0.fx.contains(.sirene) }, "\(m.rotulo) \(estilo): o plano que vai à escuta tem sirene")
        return (p.id, numero, plano.bpm)
    }

    /// A sessão do armazém que já atende o pedido: o mesmo tipo, a mesma semente, a mesma comparação e as mesmas versões em cada música.
    static func sessaoExistente(_ pedido: PedidoDeVersoesAB, em armazem: ArmazemAB) async -> SessaoAB? {
        let comparacao = ComparacaoAB(linhaDeBase: OrigemAB(flags: Array(pedido.flagsDaLinhaDeBase), plano: pedido.rotuloDaLinhaDeBase),
                                      candidata: OrigemAB(flags: Array(pedido.flagsDaCandidata), plano: pedido.rotuloDaCandidata))
        let versoes = Set(pedido.musicas.flatMap { ["\($0.rotulo)|\($0.linhaDeBase)", "\($0.rotulo)|\($0.candidata)"] })
        return await armazem.listar().first { s in
            s.tipo == pedido.tipo && s.semente == pedido.semente && s.comparacao == comparacao
                && Set(s.estimulos.map { "\($0.musica)|\($0.versaoDoPlano)" }) == versoes
        }
    }

    static func salvarResumo(_ objeto: Any, nome: String = "sessoes-das-flags.json") throws {
        try FileManager.default.createDirectory(at: saida, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: objeto, options: [.prettyPrinted, .sortedKeys]).write(to: saida.appendingPathComponent(nome))
    }

    /// O SHA-256 de cada `sessao.json` do armazém, pelo id.
    static func impressoesDoArmazem() async throws -> [UUID: String] {
        var saida: [UUID: String] = [:]
        for s in await L.armazemAB.listar() {
            let dados = try Data(contentsOf: L.armazemAB.pasta(de: s.id).appendingPathComponent("sessao.json"))
            saida[s.id] = SHA256.hash(data: dados).map { String(format: "%02x", $0) }.joined()
        }
        return saida
    }
}

@Suite("Sessões A/B das flags (REMIX_AB_FLAGS=1): armazém do app", .serialized, .enabled(if: ligada))
struct SessoesDasFlagsTests {
    typealias S = SessoesDasFlags
    typealias L = LinhaDeBase

    @Test("uma sessão de preferência por flag, sem flags contra com a flag, nas 4 músicas; as que saem iguais em alguma música ficam para o usuário")
    func prepararAsSessoes() async throws {
        let antes = try await S.impressoesDoArmazem()
        var resumo: [String: Any] = ["semente": S.semente, "sessoes_que_ja_existiam": antes.count]
        var porFlag: [[String: Any]] = []
        for (n, flag) in S.flags.enumerated() {
            var linha: [String: Any] = ["flag": flag.id, "tarefa": flag.tarefa, "plano": S.rotuloDoPlano(flag.estilo)]
            var musicas: [MusicaDeVersoesAB] = []
            var versoes: [String: Any] = [:]
            for m in L.musicas {
                let (projeto, versao, bpm) = try await S.versaoDeEscuta(m, estilo: flag.estilo)
                musicas.append(MusicaDeVersoesAB(projeto: projeto, rotulo: m.rotulo, linhaDeBase: versao, candidata: versao))
                versoes[m.rotulo] = ["versao_do_plano": versao, "bpm": bpm]
            }
            linha["versoes"] = versoes
            let pedido = PedidoDeVersoesAB(tipo: .preferencia, semente: S.semente + UInt64(n), musicas: musicas,
                                           rotuloDaLinhaDeBase: S.rotuloDoPlano(flag.estilo), rotuloDaCandidata: S.rotuloDoPlano(flag.estilo),
                                           repeticoes: 3, controles: 2, flagsDaCandidata: [flag.id])
            if let existente = await S.sessaoExistente(pedido, em: L.armazemAB) {
                linha["sessao"] = existente.id.uuidString
                linha["reaproveitada"] = true
                print("ABFLAGS \(flag.id): a sessão \(existente.id.uuidString) já atende o pedido")
            } else {
                var opcoes = OpcoesDoJob()
                opcoes.pedidoAB = pedido
                let inicio = Date()
                do {
                    let r = try await L.rodar(.prepararAB, musicas[0].projeto, opcoes)
                    let id = try #require(r.sessaoAB)
                    let sessao = try await L.armazemAB.carregar(id)
                    #expect(sessao.tipo == .preferencia && sessao.estimulos.count == 8 && sessao.ensaios.count == 4 * 3 + 2 && !sessao.revelada)
                    linha["sessao"] = id.uuidString
                    print("ABFLAGS \(flag.id): sessão \(id.uuidString) em \(Int(Date().timeIntervalSince(inicio))) s")
                    for e in sessao.estimulos {
                        print("ABFLAGS   \(e.id) \(e.musica) plano \(e.versaoDoPlano) \(e.origem.descricao) trecho \(e.trecho.inicioS)-\(e.trecho.fimS) s, LUFS \(e.lufs) -> \(e.lufsIgualado)")
                    }
                } catch ErroDePreparoAB.trechosIguais(let iguais) {
                    linha["sem_sessao"] = "o trecho sai igual nos dois lados"
                    linha["musicas_iguais"] = iguais
                    print("ABFLAGS \(flag.id): sem sessão, o trecho sai igual em \(iguais)")
                } catch ErroDePreparoAB.flagsIgnoradas(let musica, let avisos) {
                    linha["sem_sessao"] = "o motor deixou a flag de fora em \(musica)"
                    linha["avisos"] = avisos
                    print("ABFLAGS \(flag.id): sem sessão, a flag ficou de fora em \(musica): \(avisos)")
                }
                linha["segundos"] = Int(Date().timeIntervalSince(inicio))
            }
            porFlag.append(linha)
            resumo["flags"] = porFlag
            try S.salvarResumo(resumo)
        }
        let depois = try await S.impressoesDoArmazem()
        for (id, sha) in antes { #expect(depois[id] == sha, "a sessão \(id.uuidString), que já existia, mudou") }
        resumo["sessoes_depois"] = depois.count
        try S.salvarResumo(resumo)
    }
    @Test("passo 2: as flags que saíram iguais no passo 1, com o plano garage ou só nas músicas em que o trecho muda (decisões do usuário em 05/12/2026)")
    func passo2() async throws {
        let antes = try await S.impressoesDoArmazem()
        var resumo: [String: Any] = ["semente": S.semente + 100, "sessoes_que_ja_existiam": antes.count]
        var porFlag: [[String: Any]] = []
        for (n, flag) in S.flagsDoPasso2.enumerated() {
            var linha: [String: Any] = ["flag": flag.id, "tarefa": flag.tarefa, "plano": S.rotuloDoPlano(flag.estilo)]
            var todas: [MusicaDeVersoesAB] = []
            var versoes: [String: Any] = [:]
            for m in L.musicas where flag.musicas?.contains(m.rotulo) ?? true {
                let (projeto, versao, bpm) = try await S.versaoDeEscuta(m, estilo: flag.estilo)
                todas.append(MusicaDeVersoesAB(projeto: projeto, rotulo: m.rotulo, linhaDeBase: versao, candidata: versao))
                versoes[m.rotulo] = ["versao_do_plano": versao, "bpm": bpm]
            }
            linha["versoes"] = versoes
            var musicas = todas
            var excluidas: [String] = []
            while !musicas.isEmpty {
                let pedido = PedidoDeVersoesAB(tipo: .preferencia, semente: S.semente + 100 + UInt64(n), musicas: musicas,
                                               rotuloDaLinhaDeBase: S.rotuloDoPlano(flag.estilo), rotuloDaCandidata: S.rotuloDoPlano(flag.estilo),
                                               repeticoes: musicas.count == 1 ? 6 : 3, controles: 2, flagsDaCandidata: [flag.id])
                if let existente = await S.sessaoExistente(pedido, em: L.armazemAB) {
                    linha["sessao"] = existente.id.uuidString
                    linha["reaproveitada"] = true
                    break
                }
                var opcoes = OpcoesDoJob()
                opcoes.pedidoAB = pedido
                do {
                    let r = try await L.rodar(.prepararAB, musicas[0].projeto, opcoes)
                    let id = try #require(r.sessaoAB)
                    let sessao = try await L.armazemAB.carregar(id)
                    #expect(sessao.estimulos.count == 2 * musicas.count && sessao.ensaios.count == musicas.count * pedido.repeticoes + 2 && !sessao.revelada)
                    linha["sessao"] = id.uuidString
                    linha["repeticoes"] = pedido.repeticoes
                    print("ABFLAGS2 \(flag.id): sessão \(id.uuidString) com \(musicas.map(\.rotulo)), \(pedido.repeticoes) repetições")
                    for e in sessao.estimulos {
                        print("ABFLAGS2   \(e.id) \(e.musica) plano \(e.versaoDoPlano) \(e.origem.descricao) trecho \(e.trecho.inicioS)-\(e.trecho.fimS) s")
                    }
                    break
                } catch ErroDePreparoAB.trechosIguais(let iguais) {
                    excluidas += iguais
                    musicas.removeAll { iguais.contains($0.rotulo) }
                    print("ABFLAGS2 \(flag.id): o trecho sai igual em \(iguais); \(musicas.isEmpty ? "sem sessão" : "de novo com \(musicas.map(\.rotulo))")")
                } catch ErroDePreparoAB.flagsIgnoradas(let musica, let avisos) {
                    linha["sem_sessao"] = "o motor deixou a flag de fora em \(musica)"
                    linha["avisos"] = avisos
                    print("ABFLAGS2 \(flag.id): sem sessão, a flag ficou de fora em \(musica): \(avisos)")
                    break
                }
            }
            if !excluidas.isEmpty { linha["musicas_iguais"] = excluidas }
            if musicas.isEmpty { linha["sem_sessao"] = "o trecho sai igual em todas as músicas" }
            porFlag.append(linha)
            resumo["flags"] = porFlag
            try S.salvarResumo(resumo, nome: "sessoes-das-flags-passo2.json")
        }
        let depois = try await S.impressoesDoArmazem()
        for (id, sha) in antes { #expect(depois[id] == sha, "a sessão \(id.uuidString), que já existia, mudou") }
        resumo["sessoes_depois"] = depois.count
        try S.salvarResumo(resumo, nome: "sessoes-das-flags-passo2.json")
    }
}
