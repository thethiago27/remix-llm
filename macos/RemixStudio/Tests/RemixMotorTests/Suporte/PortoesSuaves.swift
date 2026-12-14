import Foundation
import Testing
@testable import RemixCore

/// A regra que tira os limiares iniciais dos portões suaves da distribuição medida nos renders v1 da linha de base (tarefa 30.6): o limiar é o P10 (portão de
/// mínimo) ou o P90 (portão de máximo) dos itens da música de calibração, e cada outra música confirma quando o limiar marca nela no máximo 30% dos itens.
/// Os dados são os `metricas-v2.json` e os `detalhes.json` de `qualidade/linha-de-base-v1-2026-11-30/`, com SHA-256 no manifesto.
enum PortoesSuaves {
    static let calibracao = "guess"
    static let musicas = ["guess", "hot-sexy", "danceteria", "im-your-girl-right"]
    static let fracaoMaximaParaConfirmar = 0.30
    static let raiz = Referencias.local("qualidade/linha-de-base-v1-2026-11-30")

    struct Dados: Sendable {
        let metricas: MetricasV2
        let blocos: [ObjetoJSON]
    }

    enum Direcao { case minimo, maximo }

    struct Regra: Sendable {
        let id: String
        let unidade: String
        let direcao: Direcao
        let quantil: Double
        let metrica: String
        /// Os itens da música; `limiarDeSmr` só é lido pelo portão da fração de compassos com SMR baixo.
        let itens: @Sendable (Dados, _ limiarDeSmr: Double) -> [Double]
    }

    static func numero(_ o: ObjetoJSON, _ caminho: String...) -> Double? { MetricasV2.numero(em: o, caminho) }

    static func lista(_ o: ObjetoJSON, _ chave: String) -> [Double] {
        guard case .lista(let itens)? = o[chave] else { return [] }
        return itens.compactMap { $0.comoNumero }
    }

    static let regras: [Regra] = [
        Regra(id: "L-DROP-IMPACTO-MIN-LU", unidade: "LU (Momentary do início do drop menos o do fim do build)", direcao: .minimo, quantil: 10,
              metrica: "impacto.delta_momentary_lu dos drops") { d, _ in d.metricas.secoes.compactMap { numero($0, "impacto", "delta_momentary_lu") } },
        Regra(id: "L-BUILD-MAIOR-QUE-DROP-LU", unidade: "LU (Short-term p50 da seção antes do drop menos o do drop)", direcao: .maximo, quantil: 90,
              metrica: "lufs_short_term.p50 da seção antes de cada drop menos o do drop") { d, _ in
            d.metricas.secoes.indices.dropFirst().compactMap { i in
                guard numero(d.metricas.secoes[i], "impacto", "delta_momentary_lu") != nil,
                      let antes = numero(d.metricas.secoes[i - 1], "lufs_short_term", "p50"), let drop = numero(d.metricas.secoes[i], "lufs_short_term", "p50") else { return nil }
                return antes - drop
            }
        },
        Regra(id: "L-SMR-MIN-DB", unidade: "dB (voz contra o resto em 1,6 a 4 kHz, por compasso)", direcao: .minimo, quantil: 10,
              metrica: "smr_presenca_db_por_compasso") { d, _ in d.metricas.secoes.flatMap { lista($0, "smr_presenca_db_por_compasso") } },
        Regra(id: "L-SMR-FRACAO-MAX", unidade: "fração dos compassos de uma seção com SMR abaixo de L-SMR-MIN-DB (seções com pelo menos 4 compassos medidos)", direcao: .maximo, quantil: 90,
              metrica: "fração de smr_presenca_db_por_compasso abaixo de L-SMR-MIN-DB") { d, limiar in
            d.metricas.secoes.compactMap { s in
                let smr = lista(s, "smr_presenca_db_por_compasso")
                return smr.count >= 4 ? Double(smr.filter { $0 < limiar }.count) / Double(smr.count) : nil
            }
        },
        Regra(id: "L-GRAVE-SOMA-MENOS-808-MAX-DB", unidade: "dB (RMS do grave de kick e 808 juntos menos o do 808)", direcao: .maximo, quantil: 90,
              metrica: "grave_soma_menos_808_db") { d, _ in d.metricas.secoes.compactMap { numero($0, "grave_soma_menos_808_db") } },
        Regra(id: "L-CHOQUE-MAX", unidade: "fração da energia da voz em segundas menores das camadas novas, por compasso", direcao: .maximo, quantil: 90,
              metrica: "choque_por_compasso") { d, _ in d.metricas.secoes.flatMap { lista($0, "choque_por_compasso") } },
        Regra(id: "L-EMENDA-QUEDA-MAX-DB", unidade: "dB (queda mediana do envelope da voz nas emendas de compasso, em módulo)", direcao: .maximo, quantil: 90,
              metrica: "-emendas_queda_db_mediana") { d, _ in d.metricas.secoes.compactMap { numero($0, "emendas_queda_db_mediana").map { -$0 } } },
        Regra(id: "L-GRADE-ATRASO-MAX-MS", unidade: "ms (atraso da grade num bloco de 8 compassos com contraste de pelo menos 2, em módulo)", direcao: .maximo, quantil: 90,
              metrica: "grade.blocos[].atraso_ms com contraste >= 2") { d, _ in
            d.blocos.compactMap { b in
                guard let contraste = numero(b, "contraste"), contraste >= 2, let atraso = numero(b, "atraso_ms") else { return nil }
                return abs(atraso)
            }
        },
    ]

    /// `numpy.percentile` com interpolação linear.
    static func percentil(_ v: [Double], _ q: Double) -> Double {
        let s = v.sorted()
        let k = Double(s.count - 1) * q / 100
        let f = Int(k.rounded(.down)), c = Int(k.rounded(.up))
        return s[f] + (s[c] - s[f]) * (k - Double(f))
    }

    static func carregar(_ musica: String) throws -> Dados {
        for nome in ["metricas-v2.json", "detalhes.json"] { _ = try conferido("\(musica)/\(nome)") }
        let metricas = try MetricasV2(texto: String(contentsOf: raiz.appending(path: "\(musica)/metricas-v2.json"), encoding: .utf8))
        let detalhes = try #require(try LeitorJSON.ler(String(contentsOf: raiz.appending(path: "\(musica)/detalhes.json"), encoding: .utf8)).objeto)
        guard case .objeto(let grade)? = detalhes["grade"], case .lista(let blocos)? = grade["blocos"] else { throw ErroDosLimiares.invalido("\(musica)/detalhes.json sem grade.blocos") }
        return Dados(metricas: metricas, blocos: blocos.compactMap { $0.objeto })
    }

    struct Alterada: Error, CustomStringConvertible {
        let arquivo: String, esperado: String, lido: String
        var description: String { "\(arquivo): SHA-256 \(lido), o manifesto da pasta diz \(esperado)" }
    }

    /// O arquivo conferido pelo SHA-256 do manifesto da pasta.
    static func conferido(_ relativo: String) throws -> URL {
        let manifesto = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: raiz.appending(path: "manifesto.json"))) as? [String: Any])
        let arquivos = try #require(manifesto["arquivos"] as? [String: [String: Any]])
        let url = raiz.appending(path: relativo)
        let esperado = arquivos[relativo]?["sha256"] as? String ?? "(fora do manifesto)"
        let lido = GerenciadorDePesos.sha256(de: url) ?? "(arquivo ausente)"
        guard lido == esperado else { throw Alterada(arquivo: url.path, esperado: esperado, lido: lido) }
        return url
    }

    struct Resultado {
        let regra: Regra
        let limiar: Double
        /// Por música: n, mínimo, P10, P50, P90, máximo e quantos itens o limiar marca.
        let distribuicao: [String: [String: Double]]
        let confirmadoEm: [String], naoConfirmadoEm: [String], semDadosEm: [String]
    }

    static func calcular() throws -> [Resultado] {
        let dados = Dictionary(uniqueKeysWithValues: try musicas.map { ($0, try carregar($0)) })
        var limiarDeSmr = 0.0
        var resultados: [Resultado] = []
        for regra in regras {
            let itens = Dictionary(uniqueKeysWithValues: musicas.map { ($0, regra.itens(dados[$0]!, limiarDeSmr)) })
            let base = try #require(itens[calibracao], "\(regra.id): a música de calibração não tem itens")
            let limiar = percentil(base, regra.quantil)
            if regra.id == "L-SMR-MIN-DB" { limiarDeSmr = limiar }
            func marcados(_ v: [Double]) -> Int { v.filter { regra.direcao == .minimo ? $0 < limiar : $0 > limiar }.count }
            var distribuicao: [String: [String: Double]] = [:]
            var confirmadas: [String] = [], nao: [String] = [], sem: [String] = []
            for musica in musicas {
                let v = itens[musica]!
                guard !v.isEmpty else { sem.append(musica); continue }
                distribuicao[musica] = ["n": Double(v.count), "min": v.min()!, "p10": percentil(v, 10), "p50": percentil(v, 50), "p90": percentil(v, 90), "max": v.max()!,
                                        "marcados": Double(marcados(v))]
                guard musica != calibracao else { continue }
                if Double(marcados(v)) / Double(v.count) <= fracaoMaximaParaConfirmar { confirmadas.append(musica) } else { nao.append(musica) }
            }
            resultados.append(Resultado(regra: regra, limiar: limiar, distribuicao: distribuicao, confirmadoEm: confirmadas, naoConfirmadoEm: nao, semDadosEm: sem))
        }
        return resultados
    }

    /// Os resultados como o JSON de `limiares.json` (para gerar o arquivo na primeira vez, e para o log mostrar de onde vêm os números).
    static func json(_ resultados: [Resultado]) -> String {
        let itens: [[String: Any]] = resultados.map { r in
            var o: [String: Any] = ["id": r.regra.id, "tipo": "portao_suave", "valor": r.limiar, "unidade": r.regra.unidade, "status": "a validar",
                                    "metrica": r.regra.metrica, "direcao": r.regra.direcao == .minimo ? "minimo" : "maximo", "quantil": r.regra.quantil,
                                    "calibrado_em": calibracao, "confirmado_em": r.confirmadoEm, "nao_confirmado_em": r.naoConfirmadoEm, "sem_dados_em": r.semDadosEm,
                                    "distribuicao": r.distribuicao]
            o["data"] = "2026-11-30"
            return o
        }
        let dados = (try? JSONSerialization.data(withJSONObject: itens, options: [.sortedKeys])) ?? Data()
        return String(decoding: dados, as: UTF8.self)
    }
}
