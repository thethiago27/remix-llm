import Foundation
import Testing
@testable import RemixCore

// Tarefa 30.4, Property 35 (parte da triagem): nos dois remixes de 27/11, as métricas nativas reproduzem os números da triagem de 28/11 dentro das
// tolerâncias da Q1. A tolerância de cada grupo foi calibrada em "Guess" (4 vezes o maior erro observado, ou o piso) e só confirmada em "Hot & Sexy",
// nunca no mesmo render; as duas ficam no manifesto (`tolerancias_definitivas.primitivas.metricas_v2_triagem_*`), com a origem.
// Entradas: as da triagem, só leitura (os remix.wav e planos de `qualidade/jobs/`, os stems do Demucs do Python, a análise
// do cache do Python em "Guess" (os dois em `qualidade/entradas-2026-11-30/`) e `triagem-2026-11-28/analise_hot.json` em "Hot & Sexy", e os WAV do esticamento da triagem).

/// Um número nativo ao lado do da triagem.
struct Comparacao {
    let grupo: String
    let nome: String
    let nativo: Double?
    let triagem: Double?
    var erro: Double? { if let nativo, let triagem { abs(nativo - triagem) } else { nil } }
}

private func numero(_ v: JSONValor?) -> Double? { v?.comoDoublePython }
private func lista(_ v: JSONValor?) -> [JSONValor] { v?.lista ?? [] }

enum ReproducaoDaTriagem {
    static let grupos = ["metricas_v2_triagem_m1", "metricas_v2_triagem_m7_db", "metricas_v2_triagem_m7_smr", "metricas_v2_triagem_m7_fracao",
                         "metricas_v2_triagem_m6"]

    /// m1: as medições do remix.wav inteiro até o fim musical, com a grade e as seções do plano.
    static func m1(_ job: MetricasDaTriagem.Job, motor: MotorNativo) async throws -> [Comparacao] {
        let triagem = try #require(try MetricasDaTriagem.m1()[job.id]?.objeto)
        let plano = try job.plano()
        let inteiro = try await motor.decodificar(job.remix)
        let fim = Double(Int((Double(plano.totalCompassos) * 240.0 / plano.bpm * 44100).rounded())) / 44100
        let m = try await motor.medir(try inteiro.recorte(inicio: 0, fim: fim), opcoes: OpcoesDeMedicao(plano: plano))
        let g = "metricas_v2_triagem_m1"
        var c: [Comparacao] = [
            .init(grupo: g, nome: "lufs_integrado", nativo: m.numero("lufs_integrado"), triagem: numero(triagem["lufs_integrado"])),
            .init(grupo: g, nome: "pico_amostra_dbfs", nativo: m.numero("pico_amostra_dbfs"), triagem: numero(triagem["pico_amostra_dbfs"])),
            .init(grupo: g, nome: "true_peak_dbtp", nativo: m.numero("true_peak_dbtp"), triagem: numero(triagem["true_peak_4x_dbtp"])),
            .init(grupo: g, nome: "plr_db", nativo: m.numero("plr_db"), triagem: numero(triagem["plr_db"])),
            .init(grupo: g, nome: "lra_lu", nativo: m.numero("lra_lu"), triagem: numero(triagem["lra_lu"])),
        ]
        let st = lista(triagem["st_p10_p50_p95"])
        for (i, q) in ["p10", "p50", "p95"].enumerated() {
            c.append(.init(grupo: g, nome: "short_term \(q)", nativo: m.numero("lufs_short_term", q), triagem: numero(st[i])))
        }
        for secao in lista(triagem["secoes"]).compactMap(\.objeto) {
            let nome = try #require(secao["nome"]?.texto)
            c.append(.init(grupo: g, nome: "\(nome) lufs_integrado", nativo: m.numero(secao: nome, "lufs_integrado"), triagem: numero(secao["lufs_i"])))
            c.append(.init(grupo: g, nome: "\(nome) short_term p50", nativo: m.numero(secao: nome, "lufs_short_term", "p50"), triagem: numero(secao["st_mediana"])))
            c.append(.init(grupo: g, nome: "\(nome) short_term max", nativo: m.numero(secao: nome, "lufs_short_term", "max"), triagem: numero(secao["st_max"])))
            c.append(.init(grupo: g, nome: "\(nome) momentary max", nativo: m.numero(secao: nome, "lufs_momentary_max"), triagem: numero(secao["m_max"])))
            for (banda, valor) in try #require(secao["bandas_db"]?.objeto).pares {
                c.append(.init(grupo: g, nome: "\(nome) \(banda)", nativo: m.numero(secao: nome, "bandas_db", banda), triagem: numero(valor)))
            }
        }
        for t in lista(triagem["build_para_drop"]).compactMap(\.objeto) {
            let drop = try #require(t["para"]?.texto)
            let lu = try #require(numero(t["lufs_inicio_drop"])) - (try #require(numero(t["lufs_fim_build_sem_breque"])))
            let grave = try #require(numero(t["grave_inicio_drop_db"])) - (try #require(numero(t["grave_fim_build_db"])))
            c.append(.init(grupo: g, nome: "\(drop) impacto delta_momentary_lu", nativo: m.numero(secao: drop, "impacto", "delta_momentary_lu"), triagem: lu))
            c.append(.init(grupo: g, nome: "\(drop) impacto delta_grave_db", nativo: m.numero(secao: drop, "impacto", "delta_grave_db"), triagem: grave))
        }
        return c
    }

    /// m7: o render curto nativo (perfil v1, "metricas": "v2") das mesmas duas seções, com as entradas da triagem, contra o render curto do Python.
    static func m7(_ job: MetricasDaTriagem.Job, motor: MotorNativo) async throws -> (comparacoes: [Comparacao], compensacaoDb: Double?) {
        let triagem = try job.saida("m7")
        let analise = try job.analise()
        let plano = try job.plano().filtrarSecoes(job.secoesDoRenderCurto)
        let pasta = try job.pastaDosStems
        func carregar(_ nome: String) async throws -> AudioNativo {
            try await motor.converter(try await motor.decodificar(pasta.appendingPathComponent("\(nome).wav")), taxa: 44100, canais: 2)
        }
        let stems = StemsDoRender(vocal: try await carregar("vocals"), bateria: try await carregar("drums"), harmonia: try await carregar("other"))
        let r = try await motor.renderizar(analise: analise, plano: plano, stems: stems, opcoes: OpcoesDeRender(metricasV2: true))
        let v2 = try #require(r.metricasV2)
        // a triagem mediu o envelope do master final contra o da entrada do limiter, com o ganho da segunda passada do master dentro; a métrica
        // nativa devolve esse ganho somado (só o que o limiter tirou, sempre >= 0). Para comparar com a triagem, ele sai de novo.
        let compensacao = try #require(v2.numero("limiter_compensacao_db"))
        var c: [Comparacao] = []
        for secao in lista(triagem.objeto?["secoes"]).compactMap(\.objeto) {
            let nome = try #require(secao["nome"]?.texto)
            let gr = lista(secao["limiter_gr_db_p50_p95_max"])
            for (i, q) in ["p50", "p95", "max"].enumerated() {
                c.append(.init(grupo: "metricas_v2_triagem_m7_db", nome: "\(nome) limiter \(q)",
                               nativo: v2.numero(secao: nome, "limiter_reducao_db", q).map { $0 - compensacao }, triagem: numero(gr[i])))
            }
            c.append(.init(grupo: "metricas_v2_triagem_m7_db", nome: "\(nome) pico pré-limiter", nativo: v2.numero(secao: nome, "pico_pre_limiter_dbfs"),
                           triagem: numero(secao["pico_pre_limiter_dbfs"])))
            c.append(.init(grupo: "metricas_v2_triagem_m7_fracao", nome: "\(nome) grave parcela do pico", nativo: v2.numero(secao: nome, "grave_parcela_do_pico"),
                           triagem: numero(secao["grave_share_do_pico_pre_limiter"])))
            // a triagem marca o 808 mudo com -240 dB (o piso de 1e-12) e conta "juntos" assim mesmo; o nativo deixa o nível null e não compara
            let grave = lista(secao["grave_rms_db_kick_808_soma"]).map(numero)
            let mudo808 = (grave.count > 1 ? grave[1] : nil).map { $0 <= -200 } ?? true
            for (i, q) in ["kick", "808", "soma"].enumerated() where !(q == "808" && mudo808) {
                c.append(.init(grupo: "metricas_v2_triagem_m7_db", nome: "\(nome) grave rms \(q)", nativo: v2.numero(secao: nome, "grave_rms_db", q), triagem: grave[i]))
            }
            if !mudo808, let soma = grave[2], let b808 = grave[1] {
                c.append(.init(grupo: "metricas_v2_triagem_m7_db", nome: "\(nome) soma menos 808", nativo: v2.numero(secao: nome, "grave_soma_menos_808_db"), triagem: soma - b808))
                c.append(.init(grupo: "metricas_v2_triagem_m7_fracao", nome: "\(nome) kick e 808 juntos", nativo: v2.numero(secao: nome, "grave_kick_808_juntos_frac"),
                               triagem: numero(secao["grave_kick_e_808_juntos_frac"])))
            }
            for (bus, valor) in try #require(secao["lufs_bus"]?.objeto).pares {
                c.append(.init(grupo: "metricas_v2_triagem_m7_db", nome: "\(nome) LUFS do bus \(bus)", nativo: v2.numero(secao: nome, "lufs_por_bus", bus), triagem: numero(valor)))
            }
            let nativos = (v2.lista(secao: nome, "smr_presenca_db_por_compasso") ?? []).compactMap { $0 }
            let daTriagem = lista(secao["smr_presenca_db_por_compasso"]).compactMap(numero)
            #expect(nativos.count == daTriagem.count, "\(job.chave) \(nome): \(nativos.count) compassos com voz no nativo, \(daTriagem.count) na triagem")
            for (k, (a, b)) in zip(nativos, daTriagem).enumerated() {
                c.append(.init(grupo: "metricas_v2_triagem_m7_smr", nome: "\(nome) SMR do compasso \(k)", nativo: a, triagem: b))
            }
        }
        return (c, v2.numero("limiter_compensacao_db"))
    }

    /// m6: queda mediana nas emendas, nos WAV do esticamento da triagem (compasso a compasso e seção inteira), a 120 BPM.
    static func m6(_ job: MetricasDaTriagem.Job, motor: MotorNativo) async throws -> [Comparacao] {
        let triagem = try #require(try job.saida("m6").objeto)
        var c: [Comparacao] = []
        for (arquivo, chave) in [("voz_por_compasso", "queda_mediana_compasso_a_compasso_db"), ("voz_secao_inteira", "queda_mediana_secao_inteira_db")] {
            let audio = try await motor.decodificar(MetricasDaTriagem.triagem.appendingPathComponent("\(arquivo)_\(job.rotulo).wav"))
            let compassos = (audio.amostras - Int(0.006 * 44100)) / 88200
            let opcoes = OpcoesDeMedicao(metricas: [.emendas], secoes: [.init(nome: "trecho", compassos: compassos)], grade: .init(bpm: 120))
            let m = try await motor.medir(audio, opcoes: opcoes)
            c.append(.init(grupo: "metricas_v2_triagem_m6", nome: arquivo, nativo: m.numero(secao: "trecho", "emendas_queda_db_mediana"), triagem: numero(triagem[chave])))
        }
        return c
    }

    static func todas(_ job: MetricasDaTriagem.Job, motor: MotorNativo) async throws -> [Comparacao] {
        var c = try await m1(job, motor: motor)
        let (m7, compensacao) = try await m7(job, motor: motor)
        print("TRIAGEM \(job.chave): compensação da segunda passada do master no render curto nativo = \(compensacao.map { String($0) } ?? "null") dB")
        c += m7
        c += try await m6(job, motor: motor)
        return c
    }
}

@Suite("Métricas v2 contra a triagem de 28/11 (Propriedade 35, tarefa 30.4)", .serialized,
       .enabled(if: MetricasDaTriagem.disponivel && MusicaReal.todas.allSatisfy(\.disponivel)))
struct MetricasV2DaTriagemTests {
    @Test("Guess calibrou as tolerâncias da Q1 e Hot & Sexy as confirma: as métricas nativas reproduzem a triagem em cada grupo",
          arguments: MetricasDaTriagem.jobs.map(\.chave))
    func reproduzATriagem(chave: String) async throws {
        let job = try #require(MetricasDaTriagem.jobs.first { $0.chave == chave })
        let motor = MotorNativo(threads: 4, cacheDeCompassosMB: 512)
        let comparacoes = try await ReproducaoDaTriagem.todas(job, motor: motor)
        for grupo in ReproducaoDaTriagem.grupos {
            let doGrupo = comparacoes.filter { $0.grupo == grupo }
            let pior = doGrupo.compactMap { c in c.erro.map { (c.nome, $0) } }.max { $0.1 < $1.1 }
            print("TRIAGEM \(chave) \(grupo): \(doGrupo.count) comparações, maior erro \(pior.map { "\($0.1) (\($0.0))" } ?? "-")")
        }
        for c in comparacoes {
            print("TRIAGEM \(chave) \(c.grupo) | \(c.nome) | nativo \(c.nativo.map { String($0) } ?? "null") | triagem \(c.triagem.map { String($0) } ?? "null")")
            #expect((c.nativo == nil) == (c.triagem == nil), "\(chave) \(c.nome): nativo \(String(describing: c.nativo)), triagem \(String(describing: c.triagem))")
        }
        for grupo in ReproducaoDaTriagem.grupos {
            let tolerancia = try Referencias.toleranciaDefinitiva(grupo)
            for c in comparacoes where c.grupo == grupo {
                if let erro = c.erro { #expect(erro <= tolerancia, "\(chave) \(c.nome): erro \(erro) acima da tolerância \(tolerancia) de \(grupo)") }
            }
        }
    }
}
