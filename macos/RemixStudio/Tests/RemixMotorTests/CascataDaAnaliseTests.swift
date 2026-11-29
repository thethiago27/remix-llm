import Foundation
import Testing
@testable import RemixCore

// Tarefa 19.5: compara o Rastro da análise nativa com as referências do Python, etapa por etapa, e aponta a PRIMEIRA que sai da
// tolerância (Algoritmo 7). `Tests/Referencias/analise/empates.json` registra os empates aceitos: música, compasso, etapa, valores
// e limiar; só os casos registrados aceitam os dois resultados. Mudar um limiar exige uma entrada em docs/decisoes-limiares.md (47.5).

/// Um desvio de uma etapa.
struct DesvioDaEtapa: CustomStringConvertible {
    let etapa: String
    let detalhe: String
    var compassos: [Int]? = nil  // os compassos em que a etapa diverge, quando ela é indexada por compasso
    var description: String { "\(etapa): \(detalhe)" }
}

/// Os empates registrados: a análise pode ficar com qualquer um dos dois lados nestes casos, e só neles.
struct EmpatesRegistrados {
    struct Empate { let musica: String; let compasso: Int?; let etapa: String }
    let lista: [Empate]

    static func carregar() throws -> EmpatesRegistrados {
        let url = Referencias.versionada("analise/empates.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return EmpatesRegistrados(lista: []) }
        let itens = (try lerJSONExato(url) as? [String: Any])?["empates"] as? [[String: Any]] ?? []
        return EmpatesRegistrados(lista: itens.map {
            Empate(musica: $0["musica"] as? String ?? "", compasso: ($0["compasso"] as? Int), etapa: $0["etapa"] as? String ?? "")
        })
    }

    /// Só os casos registrados aceitam os dois resultados: a etapa e, quando indexada por compasso, cada compasso que diverge.
    func aceita(musica: String, desvio: DesvioDaEtapa) -> Bool {
        let daMusica = lista.filter { $0.musica == musica && $0.etapa == desvio.etapa }
        guard let compassos = desvio.compassos else { return daMusica.contains { $0.compasso == nil } }
        return compassos.allSatisfy { c in daMusica.contains { $0.compasso == c } }
    }
}

private func maiorDiferenca(_ a: [Double], _ b: [Double]) -> Double { zip(a, b).map { abs($0 - $1) }.max() ?? 0 }

/// As etapas na ordem do `analise.py`. Devolve os desvios, o primeiro é o que se corrige.
func compararAsEtapas(variante: VarianteDeAnalise, rastro: RastroDaAnalise, analise texto: String) throws -> [DesvioDaEtapa] {
    let ref = try variante.etapas()
    var desvios: [DesvioDaEtapa] = []
    func registrar(_ etapa: String, _ detalhe: String?, compassos: [Int]? = nil) {
        if let detalhe { desvios.append(DesvioDaEtapa(etapa: etapa, detalhe: detalhe, compassos: compassos)) }
    }
    func serie(_ nome: String, _ obtido: [Double]?, _ arquivo: String, abs tol: Double, etapa: String, porCompasso: Bool = false) throws {
        guard FileManager.default.fileExists(atPath: variante.pasta.appendingPathComponent("etapas/\(arquivo).npy").path) else { return }  // a variante não guardou esta etapa
        guard let obtido else { return registrar(etapa, "o rastro não tem '\(nome)'") }
        let esperado = try variante.npy(arquivo).comoDouble()
        guard obtido.count == esperado.count else { return registrar(etapa, "\(nome): \(obtido.count) valores contra \(esperado.count)") }
        let d = maiorDiferenca(obtido, esperado)
        let onde = zip(obtido, esperado).enumerated().max { abs($0.element.0 - $0.element.1) < abs($1.element.0 - $1.element.1) }?.offset ?? 0
        let colunas = (try variante.npy(arquivo)).forma.last ?? 1
        let ruins = Set(zip(obtido, esperado).enumerated().filter { abs($0.element.0 - $0.element.1) > tol }.map { $0.offset % colunas }).sorted()
        registrar(etapa, d <= tol ? nil : "\(nome): \(ruins.count) colunas fora da tolerância, de \(ruins.first ?? 0) a \(ruins.last ?? 0) \(ruins.prefix(70)); diferença máxima \(d) acima de \(tol), no índice \(onde) (linha \(onde / colunas), coluna \(onde % colunas), forma \(try variante.npy(arquivo).forma)); coluna obtida \(stride(from: onde % colunas, to: obtido.count, by: colunas).map { String(format: "%.4g", obtido[$0]) }) esperada \(stride(from: onde % colunas, to: obtido.count, by: colunas).map { String(format: "%.4g", esperado[$0]) })", compassos: porCompasso ? ruins : nil)
    }
    func relativo(_ nome: String, _ obtido: Double?, _ esperado: Double, tol: Double, etapa: String) {
        guard let obtido else { return registrar(etapa, "o rastro não tem '\(nome)'") }
        let d = abs(obtido - esperado) / max(abs(esperado), 1e-12)
        registrar(etapa, d <= tol ? nil : "\(nome): \(obtido) contra \(esperado) (relativo \(d))")
    }

    // sinal
    let inicioDoSinal = try ArrayNPY(url: VarianteDeAnalise.completa.pasta.appendingPathComponent("etapas/sinal_22050_inicio_10s.npy")).comoDouble()
    if let obtido = rastro.series["sinal_22050_inicio_10s"] {
        registrar("sinal", obtido.count == inicioDoSinal.count && maiorDiferenca(obtido, inicioDoSinal) <= 1e-6 ? nil : "o início do sinal a 22.050 Hz difere")
    }

    // batidas
    let bat = ref["batidas"] as! [String: Any]
    relativo("tempo_do_tracker", rastro.escalares["tempo_do_tracker"].map(numero), numero(bat["tempo_do_tracker"]), tol: 1e-3, etapa: "batidas")
    relativo("bpm_pelo_compasso", rastro.escalares["bpm_pelo_compasso"].map(numero), numero(bat["bpm_pelo_compasso"]), tol: 1e-3, etapa: "batidas")
    let pico = (rastro.escalares["autocorrelacao_e_pico"] as? [String: Any]) ?? [:]
    let picoRef = bat["autocorrelacao_e_pico"] as! [String: Any]
    registrar("batidas", inteiro(pico["indice_do_pico"]) == inteiro(picoRef["indice_do_pico"])
              ? nil : "indice_do_pico \(inteiro(pico["indice_do_pico"])) contra \(inteiro(picoRef["indice_do_pico"]))")
    try serie("batidas_finais", rastro.series["batidas_finais"], "batidas_finais", abs: 1e-3, etapa: "batidas")

    // grade
    let grade = ref["grade"] as! [String: Any]
    try serie("ataques_t", rastro.series["ataques_t"], "ataques_t", abs: 1e-3, etapa: "grade")
    try serie("ataques_forca", rastro.series["ataques_forca"], "ataques_forca", abs: 1e-3, etapa: "grade")
    try serie("semicolcheias", rastro.series["semicolcheias"], "semicolcheias", abs: 1e-3, etapa: "grade")
    let pont = (grade["pontuacao_das_16_semicolcheias"] as! [String: Any])
    let medias = (pont["medias_das_16"] as! [Any]).map(numero)
    if let obtidas = rastro.series["pontuacao_das_16_semicolcheias"] {
        let melhorObtida = obtidas.indices.max { obtidas[$0] < obtidas[$1] }
        registrar("grade", melhorObtida == inteiro(pont["fase_um"]) ? nil : "fase do 1: \(String(describing: melhorObtida)) contra \(inteiro(pont["fase_um"]))")
        registrar("grade", maiorDiferenca(obtidas, medias) <= 1e-2 ? nil : "pontuação das 16 semicolcheias: diferença \(maiorDiferenca(obtidas, medias))")
    } else if rastro.escalares["caminho"] as? String == "rigido" { registrar("grade", "o rastro não tem a pontuação das 16 semicolcheias") }
    try serie("inicios_compasso", rastro.series["inicios_compasso"], "inicios_compasso", abs: 1e-3, etapa: "grade")

    // features, energia, vocal
    try serie("features_por_compasso", rastro.series["features_por_compasso"], "features_por_compasso", abs: 1e-3, etapa: "features")
    try serie("energia_db", rastro.series["energia_db"], "energia_db", abs: 1e-3, etapa: "energia")
    try serie("presenca_vocal", rastro.series["presenca_vocal"], "presenca_vocal", abs: 0, etapa: "vocal")

    // segmentação
    let segRef = ref["segmentacao"] as! [String: Any]
    let seg = (rastro.escalares["segmentacao"] as? [String: Any]) ?? [:]
    let limitesObtidos = (seg["limites"] as? [Any])?.map(inteiro) ?? []
    let limitesRef = (segRef["limites"] as! [Any]).map(inteiro)
    registrar("segmentacao", limitesObtidos == limitesRef ? nil : "limites \(limitesObtidos) contra \(limitesRef)")
    relativo("limiar", seg["limiar"].map(numero), numero(segRef["limiar"]), tol: 1e-3, etapa: "segmentacao")
    try serie("matriz_das_frases", rastro.series["matriz_das_frases"], "matriz_das_frases", abs: 1e-3, etapa: "segmentacao")

    // HPSS
    try serie("rms_db_hpss_base", rastro.series["rms_db_hpss_base"], "rms_db_hpss_base", abs: 0.05, etapa: "hpss_base")
    let reaproveitado = ((ref["hpss_acordes"] as? [String: Any])?["reaproveitado_da_base"] as? Bool) == true
    try serie("rms_db_hpss_acordes", rastro.series["rms_db_hpss_acordes"], reaproveitado ? "rms_db_hpss_base" : "rms_db_hpss_acordes", abs: 0.05, etapa: "hpss_acordes")

    // baixo, acordes e tom
    try serie("chroma_por_compasso_notas_baixo", rastro.series["chroma_por_compasso_notas_baixo"], "chroma_por_compasso_notas_baixo", abs: 1e-2, etapa: "notas_baixo", porCompasso: true)
    let baixoRef = ((ref["notas_baixo"] as! [String: Any])["notas"] as! [Any]).map(inteiro)
    let baixoObtido = (rastro.escalares["notas_baixo"] as? [Any])?.map(inteiro) ?? []
    registrar("notas_baixo", baixoObtido == baixoRef ? nil : "notas do baixo diferentes: \(zip(baixoObtido, baixoRef).enumerated().filter { $1.0 != $1.1 }.map { $0.offset })")
    try serie("chroma_por_compasso_acordes", rastro.series["chroma_por_compasso_acordes"], "chroma_por_compasso_acordes", abs: 1e-2, etapa: "acordes", porCompasso: true)
    try serie("correlacoes_das_24_tonalidades", rastro.series["correlacoes_das_24_tonalidades"], "correlacoes_das_24_tonalidades", abs: 1e-3, etapa: "tonalidade")

    // saídas discretas finais, pela análise inteira
    let obtida = try JSONDecoder().decode(JSONExato.self, from: Data(texto.utf8)).comoAny as! [String: Any]
    let python = try variante.analiseDePython()
    let acordesObtidos = (obtida["acordes"] as! [[Any]]).map { "\($0[0])\($0[1])" }
    let acordesPython = (python["acordes"] as! [[Any]]).map { "\($0[0])\($0[1])" }
    registrar("acordes", acordesObtidos == acordesPython
              ? nil : "acordes diferentes: \(zip(acordesObtidos, acordesPython).enumerated().filter { $0.element.0 != $0.element.1 }.map { "compasso \($0.offset): nativo \($0.element.0), python \($0.element.1)" })",
              compassos: zip(acordesObtidos, acordesPython).enumerated().filter { $0.element.0 != $0.element.1 }.map(\.offset))
    func canonico(_ valor: Any?) -> String {
        guard let valor, let dados = try? JSONSerialization.data(withJSONObject: valor, options: [.sortedKeys, .fragmentsAllowed]) else { return "" }
        return String(decoding: dados, as: UTF8.self)
    }
    registrar("tonalidade", canonico(obtida["tonalidade"]) == canonico(python["tonalidade"]) ? nil : "tom \(canonico(obtida["tonalidade"])) contra \(canonico(python["tonalidade"]))")
    registrar("secoes", canonico(obtida["secoes"]) == canonico(python["secoes"]) ? nil : "seções \(canonico(obtida["secoes"])) contra \(canonico(python["secoes"]))")
    return desvios
}

@Suite("Cascata da análise (Algoritmo 7)")
struct CascataDaAnaliseTests {
    @Test("o rastro da análise nativa bate com o do Python etapa por etapa nas três variantes sintéticas", arguments: VarianteDeAnalise.allCases)
    func cascata(variante: VarianteDeAnalise) async throws {
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let entrada = try await variante.entrada(motor)
        let (analise, rastroJSON) = try await motor.analisarComRastro(entrada)
        let rastro = try RastroDaAnalise(json: rastroJSON)
        print("pico do HPSS dos acordes em \(variante.rawValue): \(rastro.escalares["pico_do_hpss_acordes"] ?? "-")")
        let desvios = try compararAsEtapas(variante: variante, rastro: rastro, analise: analise)
        let empates = try EmpatesRegistrados.carregar()
        let naoRegistrados = desvios.filter { !empates.aceita(musica: variante.rawValue, desvio: $0) }
        if let primeiro = naoRegistrados.first { Issue.record("Primeira etapa fora da tolerância em \(variante.rawValue): \(primeiro). Todos os desvios: \(desvios)") }
        for d in desvios where !naoRegistrados.contains(where: { $0.etapa == d.etapa && $0.detalhe == d.detalhe }) {
            print("empate registrado em \(variante.rawValue): \(d)")
        }
    }
}
