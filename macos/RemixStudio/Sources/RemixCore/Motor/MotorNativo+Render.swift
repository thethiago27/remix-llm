import Foundation
internal import RemixMotor

/// Um marco do remix: onde cada seção começa no áudio final.
public struct MarcoDoRemix: Sendable, Equatable {
    public let nome: String
    public let inicioS: Double
    public let compassos: Int
    public let fonte: String
    public let vocal: String
}

/// Loop de áudio do Catálogo de Sons enviado na tabela da ABI 9 (`F-SONS-DO-CATALOGO`).
public struct LoopDoCatalogoDoRender: Sendable {
    public var id: String
    public var audio: AudioNativo
    public var compassos: Int
    public var semitons: Double
    public var ganho: Double
    public var papel: PapelDoLoop

    public init(id: String, audio: AudioNativo, compassos: Int, semitons: Double = 0.0, ganho: Double = 1.0, papel: PapelDoLoop) {
        self.id = id
        self.audio = audio
        self.compassos = compassos
        self.semitons = semitons
        self.ganho = ganho
        self.papel = papel
    }
}

/// Os stems e samples que o plano usa. `vocal` é obrigatório; todos a 44.100 Hz, estéreo e selados.
public struct StemsDoRender: Sendable {
    public var vocal: AudioNativo
    public var bateria: AudioNativo?
    public var harmonia: AudioNativo?
    /// kick, clap, hat, perc (samples do usuário, já a 44.100 Hz).
    public var samples: [AudioNativo?]
    /// kick, snare, toms, cymbals (sub-stems da bateria do DrumSep, 44.100 Hz estéreo, ABI 7).
    public var bateriaPecas: [AudioNativo?]
    /// Sintetizador externo opcional (ABI 8, ex.: `AVAudioUnitSampler`); `nil` usa apenas síntese C++20.
    public var sintetizadorExterno: (any SintetizadorExterno)?
    /// Tabela de loops do Catálogo de Sons (ABI 9, `F-SONS-DO-CATALOGO`).
    public var loops: [LoopDoCatalogoDoRender]

    public init(vocal: AudioNativo, bateria: AudioNativo? = nil, harmonia: AudioNativo? = nil,
                samples: [AudioNativo?] = [nil, nil, nil, nil],
                bateriaPecas: [AudioNativo?] = [nil, nil, nil, nil],
                sintetizadorExterno: (any SintetizadorExterno)? = nil,
                loops: [LoopDoCatalogoDoRender] = []) {
        self.vocal = vocal
        self.bateria = bateria
        self.harmonia = harmonia
        self.samples = samples
        self.bateriaPecas = bateriaPecas
        self.sintetizadorExterno = sintetizadorExterno
        self.loops = loops
    }
}

/// Ponte entre o callback C da ABI 8 e o `SintetizadorExterno` em Swift.
/// Vive durante `rm_renderizar` (`withExtendedLifetime`).
private final class CaixaDeSintetizador: Sendable {
    let sintetizador: any SintetizadorExterno
    init(_ sintetizador: any SintetizadorExterno) { self.sintetizador = sintetizador }
}

private let sintetizarNotaC: RMSintetizarNota = { contexto, instrumentoUTF8, notasPtr, numNotas, duracaoAmostras, taxa, desvioSemitons, acento, saida in
    guard let contexto, let instrumentoUTF8, let notasPtr, let saida, numNotas > 0, duracaoAmostras > 0 else { return false }
    let caixa = Unmanaged<CaixaDeSintetizador>.fromOpaque(contexto).takeUnretainedValue()
    let instrumento = String(cString: instrumentoUTF8)
    let notas = Array(UnsafeBufferPointer(start: notasPtr, count: Int(numNotas)))
    guard let audio = caixa.sintetizador.sintetizar(
        instrumento: instrumento,
        notasMIDI: notas,
        duracaoAmostras: Int(duracaoAmostras),
        taxa: taxa,
        desvioSemitons: desvioSemitons,
        acento: acento
    ) else { return false }
    guard audio.canais > 0, audio.amostras > 0 else { return false }
    // Aloca um novo RMAudio pertencente ao motor C++ (evita double-free com `AudioNativo.deinit`).
    guard let novo = rm_audio_criar(Int32(audio.canais), Int64(audio.amostras), audio.taxa) else { return false }
    for c in 0..<audio.canais {
        guard let dst = rm_audio_canal_mutavel(novo, Int32(c)) else {
            rm_audio_destruir(novo)
            return false
        }
        audio.comCanal(c) { src in
            if let base = src.baseAddress {
                dst.update(from: base, count: src.count)
            }
        }
    }
    rm_audio_selar(novo)
    saida.pointee = novo
    return true
}

/// `opcoes_render.json` do Modelo 4.
public struct OpcoesDeRender: Sendable {
    /// Os buses que o chamador quer receber (para exportar stems).
    public var buses: [String]
    public var metricas: Bool
    /// `"metricas": "v2"` (tarefa 30.3): as métricas v1 de sempre no render.json e, à parte, o metricas-v2.json do Modelo 8.
    public var metricasV2: Bool
    /// Teto de memória do render, em MB. `nil` usa 80% da memória física.
    public var limiteDeMemoriaMB: Int?
    /// `"flags"` (tarefa 33.2): as correções pedidas ao motor, que tem um perfil só desde a R9. Vazio não manda o campo: o render sem flags.
    public var flags: Set<FlagDoMotor.ID>
    /// `"detalhes"` (ABI 6, tarefas 36.9, 36.11 e 36.13): os detalhes da mesma análise, que só as flags que os leem usam; sem eles, essas
    /// flags ficam de fora com o aviso. `nil` não manda o campo.
    public var detalhes: DetalhesDaAnalise?
    /// `"pesos_saturacao"` (tarefa 47.9): a pasta com calor.mlmodelc, fita.mlmodelc e clube.mlmodelc, os modelos da F-SAT-NEURAL; sem ela, a
    /// flag fica de fora com o aviso. `nil` não manda o campo.
    public var pesosDeSaturacao: URL?

    public init(buses: [String] = [], metricas: Bool = true, metricasV2: Bool = false, limiteDeMemoriaMB: Int? = nil, flags: Set<FlagDoMotor.ID> = [],
                detalhes: DetalhesDaAnalise? = nil, pesosDeSaturacao: URL? = nil) {
        self.buses = buses
        self.metricas = metricas
        self.metricasV2 = metricasV2
        self.limiteDeMemoriaMB = limiteDeMemoriaMB
        self.flags = flags
        self.detalhes = detalhes
        self.pesosDeSaturacao = pesosDeSaturacao
    }

    /// O valor de `"metricas"`: `true`, `false` ou `"v2"`, os únicos que o motor aceita.
    var valorDasMetricas: JSONValor { metricasV2 ? .texto("v2") : .booleano(metricas) }
}

/// Métricas diagnósticas da `F-MASTER-ESTUDIO` v2 emitidas em `render.json["master_estudio"]` quando a flag está efetiva.
public struct RelatorioMasterEstudio: Sendable, Equatable {
    public let perfil: String
    public let largura: Double
    public let cola: Double
    public let fatorSpread: Double
    public let correlacaoAntes: Double
    public let correlacaoDepois: Double
    public let ganhosMatchEqDb: [Double]
    public let releaseEstagio2Ms: Double
    public let reducaoPicoDb: Double

    public init(perfil: String, largura: Double, cola: Double, fatorSpread: Double, correlacaoAntes: Double, correlacaoDepois: Double,
                ganhosMatchEqDb: [Double], releaseEstagio2Ms: Double, reducaoPicoDb: Double) {
        self.perfil = perfil
        self.largura = largura
        self.cola = cola
        self.fatorSpread = fatorSpread
        self.correlacaoAntes = correlacaoAntes
        self.correlacaoDepois = correlacaoDepois
        self.ganhosMatchEqDb = ganhosMatchEqDb
        self.releaseEstagio2Ms = releaseEstagio2Ms
        self.reducaoPicoDb = reducaoPicoDb
    }

    public init?(json: JSONValor) {
        guard case .objeto(let o) = json,
              case .texto(let perfil)? = o["perfil"],
              let largura = o["largura"]?.comoNumero,
              let cola = o["cola"]?.comoNumero,
              let fatorSpread = o["fator_spread"]?.comoNumero,
              let correlacaoAntes = o["correlacao_antes"]?.comoNumero,
              let correlacaoDepois = o["correlacao_depois"]?.comoNumero,
              case .lista(let listaGanhos)? = o["ganhos_match_eq_db"],
              let releaseEstagio2Ms = o["release_estagio2_ms"]?.comoNumero,
              let reducaoPicoDb = o["reducao_pico_db"]?.comoNumero else {
            return nil
        }
        let ganhos = listaGanhos.compactMap(\.comoNumero)
        guard ganhos.count == listaGanhos.count else { return nil }
        self.init(perfil: perfil, largura: largura, cola: cola, fatorSpread: fatorSpread, correlacaoAntes: correlacaoAntes,
                  correlacaoDepois: correlacaoDepois, ganhosMatchEqDb: ganhos, releaseEstagio2Ms: releaseEstagio2Ms,
                  reducaoPicoDb: reducaoPicoDb)
    }

    public init?(renderJSON: JSONValor) {
        guard case .objeto(let render) = renderJSON, let bloco = render["master_estudio"] else { return nil }
        self.init(json: bloco)
    }

    public func paraJSON() -> JSONValor {
        .objeto(ObjetoJSON([
            ("perfil", .texto(perfil)),
            ("largura", .real(largura)),
            ("cola", .real(cola)),
            ("fator_spread", .real(fatorSpread)),
            ("correlacao_antes", .real(correlacaoAntes)),
            ("correlacao_depois", .real(correlacaoDepois)),
            ("ganhos_match_eq_db", .lista(ganhosMatchEqDb.map { .real($0) })),
            ("release_estagio2_ms", .real(releaseEstagio2Ms)),
            ("reducao_pico_db", .real(reducaoPicoDb)),
        ]))
    }
}

public struct ResultadoDoRender: Sendable {
    public let master: AudioNativo
    /// Só os buses pedidos em `OpcoesDeRender.buses` (e que existem).
    public let buses: [String: AudioNativo]
    /// Todos os buses que o render produziu, em ordem alfabética.
    public let nomesDosBuses: [String]
    public let fimMusical: Int
    public let lufsAlvo: Double
    public let marcos: [MarcoDoRemix]
    public let metricas: MetricasDoRender?
    /// O `render.json` do motor, como veio.
    public let json: String
    /// O `metricas-v2.json` (Modelo 8), só com `OpcoesDeRender.metricasV2`.
    public let metricasV2: MetricasV2?
    /// Diagnóstico da `F-MASTER-ESTUDIO` v2 quando a flag está efetiva; `nil` sem ela.
    public let masterEstudio: RelatorioMasterEstudio?
    /// As flags que o motor usou, e os avisos das que ele desligou ("Flag <id> ignorada: <motivo>.").
    public let flagsEfetivas: [String]
    public let avisos: [String]
    /// Procedência em memória dos timbres resolvidos neste render (vazia quando não houve `SintetizadorExterno`).
    public let procedenciaDosTimbres: [String: FonteDeTimbre]
    /// Procedência textual dos sons (IDs de loops e timbres efetivamente enviados ao motor neste render).
    public let procedenciaDosSons: [String: String]
}

extension MotorNativo {
    /// Renderiza o plano (Algoritmo 3): master, buses pedidos, marcos e métricas v1.
    public func renderizar(analise: Analise, plano: Plano, stems: StemsDoRender, opcoes: OpcoesDeRender = OpcoesDeRender(),
                           progresso: @escaping @Sendable (Progresso) -> Void = { _ in }) async throws -> ResultadoDoRender {
        let analiseJSON = EscritorJSON.escrever(analise.paraDict(), indentacao: nil)
        let planoJSON = EscritorJSON.escrever(plano.paraDictDoMotor(), indentacao: nil)  // sem o `espacial` (48.2)
        var opcoesObjeto = ObjetoJSON([("taxa", .inteiro(44100)), ("buses", .lista(opcoes.buses.map { .texto($0) })),
                                       ("metricas", opcoes.valorDasMetricas)])
        if let limite = opcoes.limiteDeMemoriaMB { opcoesObjeto["limite_de_memoria_mb"] = .inteiro(Int64(limite)) }
        if !opcoes.flags.isEmpty { opcoesObjeto["flags"] = .lista(opcoes.flags.sorted().map { .texto($0) }) }
        if let detalhes = opcoes.detalhes { opcoesObjeto["detalhes"] = .objeto(detalhes.objeto) }
        if let pesos = opcoes.pesosDeSaturacao { opcoesObjeto["pesos_saturacao"] = .texto(pesos.path) }
        let opcoesJSON = EscritorJSON.escrever(.objeto(opcoesObjeto), indentacao: nil)

        let caixaSintetizador = stems.sintetizadorExterno.map { CaixaDeSintetizador($0) }
        return try await noMotor(progresso: progresso) { job in
            var render: OpaquePointer?
            var erro: OpaquePointer?
            let status = try withExtendedLifetime((stems, caixaSintetizador)) {
                let s: (OpaquePointer?, OpaquePointer?, OpaquePointer?, OpaquePointer?) = (
                    stems.samples.count > 0 ? stems.samples[0]?.handle : nil,
                    stems.samples.count > 1 ? stems.samples[1]?.handle : nil,
                    stems.samples.count > 2 ? stems.samples[2]?.handle : nil,
                    stems.samples.count > 3 ? stems.samples[3]?.handle : nil
                )
                let p: (OpaquePointer?, OpaquePointer?, OpaquePointer?, OpaquePointer?) = (
                    stems.bateriaPecas.count > 0 ? stems.bateriaPecas[0]?.handle : nil,
                    stems.bateriaPecas.count > 1 ? stems.bateriaPecas[1]?.handle : nil,
                    stems.bateriaPecas.count > 2 ? stems.bateriaPecas[2]?.handle : nil,
                    stems.bateriaPecas.count > 3 ? stems.bateriaPecas[3]?.handle : nil
                )
                let cb: RMSintetizarNota? = caixaSintetizador != nil ? sintetizarNotaC : nil
                let ctx: UnsafeMutableRawPointer? = caixaSintetizador.map { Unmanaged.passUnretained($0).toOpaque() }
                var stringsC: [UnsafeMutablePointer<CChar>] = []
                stringsC.reserveCapacity(stems.loops.count * 2)
                defer { for ptr in stringsC { free(ptr) } }
                var loopsC: [RMLoopDoCatalogo] = []
                loopsC.reserveCapacity(stems.loops.count)
                for loop in stems.loops {
                    guard let idPtr = strdup(loop.id), let papelPtr = strdup(loop.papel.rawValue) else {
                        throw ErroDoMotor.interno("Falha ao alocar string C para loop '\(loop.id)'.")
                    }
                    stringsC.append(idPtr)
                    stringsC.append(papelPtr)
                    loopsC.append(RMLoopDoCatalogo(
                        id_utf8: idPtr,
                        audio: loop.audio.handle,
                        compassos: Int32(loop.compassos),
                        semitons: loop.semitons,
                        ganho: loop.ganho,
                        papel_utf8: papelPtr
                    ))
                }
                return loopsC.withUnsafeBufferPointer { buf in
                    var entrada = RMStemsDoRender(
                        vocal: stems.vocal.handle, bateria: stems.bateria?.handle, harmonia: stems.harmonia?.handle,
                        samples: s, bateria_pecas: p, sintetizar_nota: cb, contexto_sintetizador: ctx,
                        loops: buf.baseAddress, num_loops: Int32(buf.count))
                    return rm_renderizar(motor.ponteiro, job, analiseJSON, planoJSON, &entrada, opcoesJSON, &render, &erro)
                }
            }
            try verificar(status, erro: erro)
            guard let render else { throw ErroDoMotor.interno("rm_renderizar não devolveu o render.") }
            defer { rm_render_destruir(render) }
            let procedencia = stems.sintetizadorExterno?.procedenciaAtual() ?? [:]
            var procedenciaSons: [String: String] = [:]
            for (k, v) in procedencia { procedenciaSons[k] = v.rotulo }
            for loop in stems.loops { procedenciaSons["loop:\(loop.id)"] = loop.papel.rawValue }
            return try Self.lerRender(render, buses: opcoes.buses, procedencia: procedencia, procedenciaSons: procedenciaSons)
        }
    }

    /// Exporta o plano como arquivo MIDI (SMF formato 1). O motor grava num temporário e renomeia. Desde a ABI 6 (tarefa 36.11), com as
    /// mesmas `flags` e os mesmos `detalhes` do render, para o MIDI tocar as notas dele; sem flags, o MIDI de sempre.
    public func exportarMIDI(analise: Analise, plano: Plano, destino: URL, flags: Set<FlagDoMotor.ID> = [],
                             detalhes: DetalhesDaAnalise? = nil) async throws {
        let analiseJSON = EscritorJSON.escrever(analise.paraDict(), indentacao: nil)
        let planoJSON = EscritorJSON.escrever(plano.paraDictDoMotor(), indentacao: nil)  // sem o `espacial` (48.2)
        var opcoes = ObjetoJSON()
        if !flags.isEmpty { opcoes["flags"] = .lista(flags.sorted().map { .texto($0) }) }
        if let detalhes { opcoes["detalhes"] = .objeto(detalhes.objeto) }
        let opcoesJSON = EscritorJSON.escrever(.objeto(opcoes), indentacao: nil)
        try await noMotor(progresso: { _ in }) { _ in
            var erro: OpaquePointer?
            let status = rm_exportar_midi(analiseJSON, planoJSON, opcoesJSON, destino.path, &erro)
            try verificar(status, erro: erro)
        }
    }

    private static func lerRender(_ render: OpaquePointer, buses pedidos: [String],
                                  procedencia: [String: FonteDeTimbre] = [:],
                                  procedenciaSons: [String: String] = [:]) throws -> ResultadoDoRender {
        let texto = String(cString: rm_render_json(render))
        let json: JSONValor
        do { json = try LeitorJSON.ler(texto) } catch { throw ErroDoMotor.interno("rm_renderizar devolveu um JSON inválido: \(error)") }
        guard case .objeto(let objeto) = json, let fim = objeto["fim_musical"]?.comoNumero, let alvo = objeto["lufs_alvo"]?.comoNumero,
              case .lista(let listaDeMarcos)? = objeto["marcos"], case .lista(let nomes)? = objeto["buses"],
              case .lista(let efetivas)? = objeto["flags_efetivas"], case .lista(let avisos)? = objeto["avisos"] else {
            throw ErroDoMotor.interno("O render.json do motor está incompleto.")
        }
        func textos(_ lista: [JSONValor]) -> [String] { lista.compactMap { if case .texto(let t) = $0 { t } else { nil } } }
        var marcos: [MarcoDoRemix] = []
        for item in listaDeMarcos {
            guard case .objeto(let m) = item, case .texto(let nome)? = m["nome"], let inicio = m["inicio_s"]?.comoNumero,
                  let compassos = m["compassos"]?.comoNumero, case .texto(let fonte)? = m["fonte"], case .texto(let vocal)? = m["vocal"] else {
                throw ErroDoMotor.interno("Um marco do render.json está incompleto.")
            }
            marcos.append(MarcoDoRemix(nome: nome, inicioS: inicio, compassos: Int(compassos), fonte: fonte, vocal: vocal))
        }
        guard let master = rm_render_master(render) else { throw ErroDoMotor.interno("O render não tem master.") }
        var buses: [String: AudioNativo] = [:]
        for nome in pedidos {
            if let bus = rm_render_bus(render, nome) { buses[nome] = try copiar(bus) }
        }
        let metricas: MetricasDoRender? = objeto["metricas"] == nil ? nil : try MetricasDoRender(renderJSON: json)
        let masterEstudio = RelatorioMasterEstudio(renderJSON: json)
        let textoV2 = String(cString: rm_render_metricas_v2(render))
        return ResultadoDoRender(
            master: try copiar(master), buses: buses,
            nomesDosBuses: textos(nomes),
            fimMusical: Int(fim), lufsAlvo: alvo, marcos: marcos, metricas: metricas, json: texto,
            metricasV2: textoV2.isEmpty ? nil : try MetricasV2(texto: textoV2),
            masterEstudio: masterEstudio,
            flagsEfetivas: textos(efetivas), avisos: textos(avisos),
            procedenciaDosTimbres: procedencia, procedenciaDosSons: procedenciaSons)
    }

    /// O áudio do `RMRender` morre com ele; o chamador recebe uma cópia que o Swift possui.
    private static func copiar(_ origem: OpaquePointer) throws -> AudioNativo {
        let canais = Int(rm_audio_canais(origem))
        let amostras = Int(rm_audio_amostras(origem))
        return try AudioNativo.construir(canais: canais, amostras: amostras, taxa: rm_audio_taxa(origem)) { canal, buffer in
            guard let base = buffer.baseAddress, let fonte = rm_audio_canal(origem, Int32(canal)) else { return }
            base.update(from: fonte, count: amostras)
        }
    }
}
