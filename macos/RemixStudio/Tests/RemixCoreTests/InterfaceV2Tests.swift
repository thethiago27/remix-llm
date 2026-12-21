import Foundation
import Testing
@testable import RemixCore

// Tarefa 40.6 (Requisitos 24.2, 31.4, 35.6, 43.1, 50.5 e 53.3): as regras das telas do v2 que não dependem do SwiftUI. Ajustes ▸ Qualidade
// nasce com o store e o áudio desligados, e o áudio só chega a um job depois da confirmação do aviso; os ids das interações guardadas ficam
// para apagar; o Diagnóstico lê de volta o lint e o resumo de cada sessão gravados no render; e o visualizador de skills mostra as marcas e
// as fontes do bundle com a situação de FONTES.md, com um título para cada link do lint. A tela em si não é conferida por clique.

private func sessaoDeTeste(ids: [String] = [], motivo: MotivoDaParadaV2 = .verificado, vereditos: [VereditoDeAudio] = [],
                           audioDesligado: String? = nil) -> ResultadoDoPlanejamentoV2 {
    var consumo = ConsumoDoOrcamento(limites: .padrao)
    consumo.contarModelo()
    consumo.contarModelo()
    consumo.contarExecucao()
    consumo.contar(.skill)
    consumo.contar(.previa)
    let plano: JSONValor = ["justificativa": "teste", "secoes": []]
    return ResultadoDoPlanejamentoV2(
        plano: plano, registro: 1, lint: [], verificacao: nil,
        skills: [SkillRegistrada(nome: "fluxo-do-produtor", versao: "0.1.0", hash: "abc123"), SkillRegistrada(nome: "tensao-e-drop", versao: "0.1.0", hash: "def456")],
        consumo: consumo, motivoDaParada: motivo, jsonl: "{\"tipo\":\"modelo\",\"numero\":1}\n", idsDasInteracoes: ids, vereditosDeAudio: vereditos,
        audioDesligado: audioDesligado, registros: [EstadoDaSessaoV2.Registro(numero: 1, plano: plano, lint: [], verificacao: nil)])
}

@Suite("Interface do v2 e Ajustes ▸ Qualidade (40.6)")
struct InterfaceV2Tests {
    @Test("Ajustes ▸ Qualidade nasce com o store e o áudio desligados; o job recebe o store e o orçamento dentro dos tetos; o JSON gravado volta igual")
    func ajustesPadrao() throws {
        let padrao = AjustesDaQualidade()
        #expect(!padrao.guardarNoServidor && !padrao.audioExperimental && !padrao.audioConfirmado && !padrao.audioLigado)
        #expect(padrao.orcamentoV2 == .padrao && padrao.interacoesGuardadas.isEmpty)
        var opcoes = OpcoesDoJob()
        opcoes.guardarNoServidor = true
        opcoes.audioExperimental = true
        padrao.aplicar(em: &opcoes)
        #expect(!opcoes.guardarNoServidor && !opcoes.audioExperimental && opcoes.orcamentoV2 == .padrao)

        var ajustes = padrao
        ajustes.guardarNoServidor = true
        ajustes.orcamentoV2.chamadasDeModelo = 20
        ajustes.orcamentoV2.compassosPorPrevia = 99
        ajustes.orcamentoV2.segundosPorTrecho = 60
        ajustes.orcamentoV2.previas = -2
        ajustes.aplicar(em: &opcoes)
        #expect(opcoes.guardarNoServidor && opcoes.orcamentoV2.chamadasDeModelo == 20 && opcoes.orcamentoV2.previas == 0)
        #expect(opcoes.orcamentoV2.compassosPorPrevia == OrcamentoV2.compassosPorPreviaMaximo && opcoes.orcamentoV2.segundosPorTrecho == OrcamentoV2.segundosPorTrechoMaximo)

        // um JSON sem campos (de uma versão anterior) dá os padrões; o gravado volta igual; um ilegível dá os padrões
        #expect(try JSONDecoder().decode(AjustesDaQualidade.self, from: Data("{}".utf8)) == padrao)
        #expect(try JSONDecoder().decode(AjustesDaQualidade.self, from: JSONEncoder().encode(ajustes)) == ajustes)
        let suite = "remix-teste-qualidade-\(UUID().uuidString)"
        let padroes = try #require(UserDefaults(suiteName: suite))
        defer { padroes.removePersistentDomain(forName: suite) }
        #expect(AjustesDaQualidade.ler(padroes) == padrao)
        ajustes.gravar(padroes)
        #expect(AjustesDaQualidade.ler(padroes) == ajustes)
        padroes.set(Data("lixo".utf8), forKey: AjustesDaQualidade.chaveNosPadroes)
        #expect(AjustesDaQualidade.ler(padroes) == padrao)

        // o planejador v2 escolhido no projeto volta do projeto.json; os ajustes não vão para o projeto
        var doProjeto = OpcoesDoJob()
        doProjeto.planejador = .geminiV2
        #expect(OpcoesDoJob(doProjeto.paraProjeto).planejador == .geminiV2)
        #expect(AjustesDaQualidade.retencao.contains("55 dias no plano pago") && AjustesDaQualidade.retencao.contains("1 dia no gratuito"))
    }

    @Test("o áudio experimental só chega ao job depois de o usuário confirmar o aviso de privacidade, pedido na primeira vez que ele liga")
    func audioSoComConfirmacao() {
        var ajustes = AjustesDaQualidade()
        var opcoes = OpcoesDoJob()
        let primeiraVez = ajustes.pedirAudio(true)
        #expect(primeiraVez, "ligar pela primeira vez pede o aviso")
        #expect(!ajustes.audioLigado)
        ajustes.aplicar(em: &opcoes)
        #expect(!opcoes.audioExperimental)
        // o pedido sem a confirmação (um JSON mexido à mão) não liga o envio
        ajustes.audioExperimental = true
        ajustes.aplicar(em: &opcoes)
        #expect(!ajustes.audioLigado && !opcoes.audioExperimental)
        ajustes.audioExperimental = false
        ajustes.confirmarAudio()
        ajustes.aplicar(em: &opcoes)
        #expect(ajustes.audioLigado && ajustes.audioConfirmado && opcoes.audioExperimental)
        let desligar = ajustes.pedirAudio(false)
        #expect(!desligar && !ajustes.audioLigado && ajustes.audioConfirmado)
        ajustes.aplicar(em: &opcoes)
        #expect(!opcoes.audioExperimental)
        let religar = ajustes.pedirAudio(true)
        #expect(!religar, "já confirmado, religar não pede o aviso de novo")
        #expect(ajustes.audioLigado)
        #expect(AjustesDaQualidade.avisoDoAudio.contains("Google") && AjustesDaQualidade.avisoDoAudio.contains("15 s"))
    }

    @Test("os ids das interações guardadas entram uma vez e na ordem, e saem quando a interação é apagada ou o servidor já não a tem")
    func interacoesGuardadas() {
        var ajustes = AjustesDaQualidade()
        var resultado = ResultadoDoJob()
        resultado.sessaoV2 = sessaoDeTeste(ids: ["int_a", "int_b"])
        resultado.revisaoV2 = sessaoDeTeste(ids: ["int_b", "int_c"])
        ajustes.guardarInteracoes(de: resultado)
        ajustes.guardarInteracoes(de: resultado)
        #expect(ajustes.interacoesGuardadas == ["int_a", "int_b", "int_c"])
        ajustes.guardarInteracoes(de: ResultadoDoJob())
        ajustes.esquecer(interacao: "int_b")
        #expect(ajustes.interacoesGuardadas == ["int_a", "int_c"])

        let apagada = AjustesDaQualidade.resultadoDaExclusao("int_a", erro: nil)
        #expect(apagada.sai && apagada.mensagem.contains("int_a") && apagada.mensagem.contains("apagada"))
        let expirada = AjustesDaQualidade.resultadoDaExclusao("int_a", erro: ErroGemini.http(status: 404, mensagem: "Not found"))
        #expect(expirada.sai && expirada.mensagem.contains("já não estava"))
        let semPermissao = AjustesDaQualidade.resultadoDaExclusao("int_a", erro: ErroGemini.http(status: 403, mensagem: "denied"))
        #expect(!semPermissao.sai && !semPermissao.mensagem.isEmpty)
        #expect(!AjustesDaQualidade.resultadoDaExclusao("int_a", erro: ErroGemini.semChave).sai)
    }

    @Test("o resumo de cada sessão do v2 vai ao fim das linhas dela no registro e volta igual ao reabrir o render")
    func resumoDaSessao() throws {
        let planejamento = sessaoDeTeste(motivo: .verificado)
        let revisao = sessaoDeTeste(motivo: .semChamada, vereditos: [VereditoDeAudio(idDaChamada: "c1", texto: "Soa cheio, \"sem\" choque.\nOutra linha.")],
                                    audioDesligado: "400: audio not supported")
        let texto = ResumoDaSessaoV2.jsonl(sessao: planejamento, revisao: revisao)
        let linhas = texto.split(separator: "\n").map { try? LeitorJSON.ler(String($0)) }
        #expect(texto.hasPrefix(planejamento.jsonl) && texto.hasSuffix("\n"))
        #expect(linhas.map { $0?["tipo"] } == ["modelo", "resumo", "modelo", "resumo"])
        let resumos = ResumoDaSessaoV2.ler(jsonl: texto)
        #expect(resumos == [ResumoDaSessaoV2(planejamento, papel: .planejamento), ResumoDaSessaoV2(revisao, papel: .revisao)])
        var resultado = ResultadoDoJob()
        resultado.sessaoV2 = planejamento
        resultado.revisaoV2 = revisao
        #expect(ResumoDaSessaoV2.de(resultado) == resumos)

        let primeiro = try #require(resumos.first)
        #expect(primeiro.consumo == [
            .init(rotulo: "Chamadas do modelo", usadas: 2, limite: 16), .init(rotulo: "Execuções de ferramenta", usadas: 1, limite: 40),
            .init(rotulo: "Skills carregadas", usadas: 1, limite: 8), .init(rotulo: "Prévias", usadas: 1, limite: 4),
            .init(rotulo: "Verificações", usadas: 0, limite: 2), .init(rotulo: "Trechos de áudio", usadas: 0, limite: 3),
            .init(rotulo: "Buscas de sons", usadas: 0, limite: 12),
        ])
        #expect(primeiro.skills.map(\.nome) == ["fluxo-do-produtor", "tensao-e-drop"] && primeiro.motivoDaParada == .verificado)
        #expect(primeiro.registro == 1 && primeiro.registros == 1 && primeiro.vereditosDeAudio.isEmpty && primeiro.audioDesligado == nil)
        #expect(resumos.last?.vereditosDeAudio == revisao.vereditosDeAudio && resumos.last?.audioDesligado == "400: audio not supported")

        // sem revisão, uma sessão só; um registro sem resumo, ou com um resumo incompleto, não dá resumo
        #expect(ResumoDaSessaoV2.jsonl(sessao: planejamento, revisao: nil).split(separator: "\n").count == 2)
        var soPlanejamento = ResultadoDoJob()
        soPlanejamento.sessaoV2 = planejamento
        #expect(ResumoDaSessaoV2.de(soPlanejamento).map(\.papel) == [.planejamento] && ResumoDaSessaoV2.de(ResultadoDoJob()).isEmpty)
        #expect(ResumoDaSessaoV2.ler(jsonl: planejamento.jsonl).isEmpty)
        #expect(ResumoDaSessaoV2.ler(jsonl: "lixo\n{\"tipo\":\"resumo\",\"papel\":\"planejamento\"}\n").isEmpty)
    }

    @Test("o lint.json do render volta aos mesmos achados, inclusive o do plano inteiro; outro formato dá lista vazia")
    func lintDoArquivo() throws {
        let achados = [
            AchadoDoLint(regra: "L-EMPILHAMENTO", severidade: .forte, secoes: [2, 4], explicacao: "Build com rolo, riser e breque juntos.",
                         skill: "tensao-e-drop#um-recurso-dominante-por-build", evidencia: "heurística", limiar: "L-FX-POR-BUILD"),
            AchadoDoLint(regra: "L-TOM-SEM-MARGEM", severidade: .aviso, secoes: [], explicacao: "O tom \"lá menor\" tem margem baixa.",
                         skill: "harmonia-e-afinacao#tom-e-margem", evidencia: "validado", limiar: "L-TOM-MARGEM-MIN"),
            AchadoDoLint(regra: "L-FRASE-8", severidade: .sugestao, secoes: [1], explicacao: "A intro tem 6 compassos.",
                         skill: "forma-e-fraseado#frases-de-8-compassos", evidencia: "validado", limiar: "L-FRASE-COMPASSOS"),
        ]
        #expect(lerLint(lintComoJSON(achados)) == achados)
        #expect(lerLint(try LeitorJSON.ler(EscritorJSON.escrever(lintComoJSON(achados), indentacao: 2))) == achados)
        #expect(lerLint(lintComoJSON([])).isEmpty && lerLint(.texto("lixo")).isEmpty)
        let estranho: JSONValor = ["achados": [["regra": "L-X", "severidade": "grave", "secoes": [], "explicacao": "", "skill": "a#b", "evidencia": "", "limiar": ""]]]
        #expect(lerLint(estranho).isEmpty)
        #expect(achados[0].nomeDaSkill == "tensao-e-drop" && achados[0].ancoraDaSkill == "um-recurso-dominante-por-build")
    }

    @Test("no bundle real, a ficha de cada skill mostra todas as marcas com as fontes e os limiares delas, e as fontes com a situação de FONTES.md")
    func fichasDoBundle() throws {
        let catalogo = try CatalogoDeSkills.carregarDoBundle()
        let pasta = try #require(CatalogoDeSkills.urlDoBundle)
        let textoDasFontes = try String(contentsOf: pasta.appending(path: "FONTES.md"), encoding: .utf8)
        let ids = textoDasFontes.split(separator: "\n").compactMap { $0.wholeMatch(of: /\*\*(F[0-9]+)\.\*\* .+/).map { String($0.1) } }
        #expect(catalogo.fontes.count == ids.count && Set(catalogo.fontes.keys) == Set(ids))
        #expect(catalogo.fontes.mapValues(\.situacao) == (try LeitorDeFontes.ler(textoDasFontes)))
        #expect(catalogo.fontes.values.allSatisfy { !$0.referencia.isEmpty && textoDasFontes.contains("**\($0.id).** \($0.referencia)\n") })

        let fichas = catalogo.fichas
        #expect(fichas.map(\.id) == catalogo.skills.map(\.id) && fichas.count == 17)
        var total = 0
        for ficha in fichas {
            let skill = ficha.skill
            // a conferência independente: as linhas de lista com marca no fim, no corpo e nas referências .md
            let textos = [skill.corpo] + skill.referencias.filter { $0.key.hasSuffix(".md") }.sorted { $0.key < $1.key }.map(\.value)
            var niveis: [String] = [], fontes: [[String]] = [], limiares: [[String]] = []
            for texto in textos {
                for linha in texto.split(separator: "\n") where linha.hasPrefix("- ") {
                    guard let m = linha.firstMatch(of: /\[([^\[\]]+)\]\s*$/) else { continue }
                    niveis.append(String(m.1.split(separator: "·").first ?? "").trimmingCharacters(in: .whitespaces))
                    fontes.append(m.1.matches(of: /F[0-9]+/).map { String($0.0) })
                    limiares.append(m.1.matches(of: /L-[A-Z0-9-]+/).map { String($0.0) })
                }
            }
            total += niveis.count
            #expect(!niveis.isEmpty && ficha.marcas.map(\.nivel) == niveis, "\(skill.id)")
            #expect(ficha.marcas.map(\.fontes) == fontes && ficha.marcas.map(\.limiares) == limiares, "\(skill.id)")
            // as fontes da ficha: as das marcas e as da seção Fontes, em ordem de número, iguais às de FONTES.md
            let daSecao = skill.corpo.components(separatedBy: "\n## Fontes").last?.matches(of: /F[0-9]+/).map { String($0.0) } ?? []
            let citadas = Set(fontes.joined()).union(daSecao).sorted { Int($0.dropFirst()) ?? 0 < Int($1.dropFirst()) ?? 0 }
            #expect(ficha.fontes.map(\.id) == citadas && ficha.fontes.allSatisfy { catalogo.fontes[$0.id] == $0 }, "\(skill.id)")
            // o corpo inteiro está nos blocos (cada título e as linhas debaixo dele), com as seis seções do roteiro
            let linhasDoCorpo = skill.corpo.split(separator: "\n", omittingEmptySubsequences: false).count
            #expect(ficha.blocos.reduce(0) { $0 + ($1.nivel > 0 ? 1 : 0) + $1.linhas.count } == linhasDoCorpo, "\(skill.id)")
            #expect(ficha.blocos.filter { $0.nivel == 2 }.map(\.titulo) == ["Quando usar", "O que fazer", "O que evitar", "Exemplos", "Como conferir", "Fontes"],
                    "\(skill.id)")
            #expect(ficha.referencias.map(\.caminho) == skill.referencias.keys.sorted(), "\(skill.id)")
            for referencia in ficha.referencias where !referencia.caminho.hasSuffix(".md") {
                #expect(referencia.linhas.allSatisfy { $0.marca == nil } && referencia.linhas.map(\.texto).joined(separator: "\n") == skill.referencias[referencia.caminho],
                        "\(skill.id)/\(referencia.caminho)")
            }
        }
        print("FICHAS \(fichas.count) skills, \(total) marcas, \(catalogo.fontes.count) fontes")
    }

    @Test("cada regra do lint abre no visualizador um título que existe na skill dela")
    func linksDoLint() throws {
        let fichas = try CatalogoDeSkills.carregarDoBundle().fichas
        for regra in RegrasDoLint.todas {
            let ficha = try #require(fichas.first { $0.id == regra.skill }, "\(regra.id)")
            let bloco = ficha.bloco(ancora: regra.ancora)
            #expect(bloco != nil && (bloco?.nivel ?? 0) > 0, "\(regra.id): \(regra.referencia)")
        }
        #expect(FichaDaSkill.ancora("O que não combinar") == "o-que-nao-combinar")
        #expect(FichaDaSkill.ancora("Build, respiro e drop") == "build-respiro-e-drop")
        #expect(FichaDaSkill.ancora("Padrões do kick e do 808") == "padroes-do-kick-e-do-808")
    }
}
