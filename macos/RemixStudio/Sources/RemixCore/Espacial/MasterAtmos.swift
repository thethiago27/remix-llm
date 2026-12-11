import Foundation

// Tarefa 48.4 (design de 10/12/2026, seção 5.5 item 6, e Apêndice A.6–A.8): as métricas espaciais (com as fórmulas das perdas `L_unmask` e
// `L_balance`, para o modelo e o fallback serem comparados com a mesma régua com que a rede treina), o `atmos.json`, o sidecar
// `atmos_features.bin` e o `MasterAtmos`, que junta tudo: as features, o diretor (ou o fallback, com aviso), a guarda, a cena e o exportador.

/// As métricas espaciais do Apêndice A.6.
public struct MetricasEspaciais: Sendable, Hashable {
    public struct Distancia: Sendable, Hashable {
        public let distancia: Double
        public let classe: String
    }

    public struct ResumoDaSecao: Sendable, Hashable {
        public let nome: String
        public let papel: PapelEspacial
        public let batidas: Int
        public let espacial: EspacialResolvido
        public let spreadMedio: Double
        public let yMedio: Double
        public let zMedio: Double
        public let desmascaramentoVocal: Double?
    }

    public let desmascaramentoVocalMedio: Double?
    public let desequilibrioLRMedio: Double
    public let alturaMediaPorObjeto: [Double]
    public let distanciaPorObjeto: [Distancia]
    public let resumoPorSecao: [ResumoDaSecao]

    static let sigma = 0.45
    static let posicaoDoBed = PosicaoNoPalco(x: 0, y: 1, z: 0)

    /// `objetos` são as 12 trajetórias guardadas; `nomes` os das seções do plano.
    public static func calcular(entrada: EntradaEspacial, objetos: [[PosicaoNoPalco]], nomesDasSecoes: [String]) -> MetricasEspaciais {
        let t = entrada.batidas
        func lados(_ s: Int, _ b: Int) -> [PosicaoNoPalco] { s < 3 ? [posicaoDoBed] : [objetos[2 * (s - 3)][b], objetos[2 * (s - 3) + 1][b]] }
        func proximidade(_ i: Int, _ j: Int, _ b: Int) -> Double {
            let (a, c) = (lados(i, b), lados(j, b))
            var soma = 0.0
            for p in a {
                for q in c {
                    let d2 = (p.x - q.x) * (p.x - q.x) + (p.y - q.y) * (p.y - q.y) + (p.z - q.z) * (p.z - q.z)
                    soma += exp(-d2 / (2 * sigma * sigma))
                }
            }
            return soma / Double(a.count * c.count)
        }
        func sobreposicao(_ i: Int, _ j: Int, _ b: Int) -> Double {
            let voz = i == ContratoEspacial.slotDaVoz || j == ContratoEspacial.slotDaVoz
            return (0..<8).reduce(0.0) { soma, banda in
                let w = voz && (banda == 4 || banda == 5) ? 2.0 : 1.0
                return soma + w * Double(entrada.feature(slot: i, batida: b, banda)) * Double(entrada.feature(slot: j, batida: b, banda))
            }
        }
        /// `nil` sem a voz ativa na batida.
        func desmascaramento(_ b: Int) -> Double? {
            guard entrada.vozAtiva(b) else { return nil }
            var numerador = 0.0, denominador = 0.0
            for j in 3..<ContratoEspacial.totalDeSlots {
                let o = sobreposicao(ContratoEspacial.slotDaVoz, j, b)
                numerador += o * (1 - proximidade(ContratoEspacial.slotDaVoz, j, b))
                denominador += o
            }
            return numerador / (denominador + 1e-9)
        }
        func centro(_ p: Int, _ b: Int) -> Double { (objetos[2 * p][b].x + objetos[2 * p + 1][b].x) / 2 }
        func spread(_ p: Int, _ b: Int) -> Double { (objetos[2 * p + 1][b].x - objetos[2 * p][b].x) / 2 }
        func media(_ v: [Double]) -> Double? { v.isEmpty ? nil : v.reduce(0, +) / Double(v.count) }

        let porBatida = (0..<t).map(desmascaramento)
        let desequilibrio = (0..<t).map { b -> Double in
            var soma = 0.0, energia = 0.0
            for s in 0..<ContratoEspacial.totalDeSlots {
                let e = Double(entrada.feature(slot: s, batida: b, 8))
                energia += e
                if s >= 3 { soma += e * centro(s - 3, b) }
            }
            return abs(soma) / (energia + 1e-9)
        }
        let alturas = objetos.map { trajetoria in media(trajetoria.map(\.z)) ?? 0 }
        let distancias = objetos.map { trajetoria -> Distancia in
            let d = media(trajetoria.map { ($0.x * $0.x + $0.y * $0.y + $0.z * $0.z).squareRoot() }) ?? 0
            let efetiva = d - (media(trajetoria.map(\.tamanho)) ?? 0) / 2
            return Distancia(distancia: d, classe: efetiva < 0.5 ? "near" : efetiva < 1.0 ? "mid" : "far")
        }
        var resumos: [ResumoDaSecao] = []
        var inicio = 0
        while inicio < t {
            let secao = entrada.secaoDaBatida[inicio]
            var fim = inicio
            while fim < t && entrada.secaoDaBatida[fim] == secao { fim += 1 }
            let batidas = Array(inicio..<fim)
            let pares = 0..<ContratoEspacial.totalDePares
            resumos.append(ResumoDaSecao(
                nome: nomesDasSecoes.indices.contains(secao) ? nomesDasSecoes[secao] : "secao_\(secao + 1)",
                papel: entrada.papeis[inicio], batidas: batidas.count,
                espacial: EspacialResolvido(abertura: entrada.abertura(inicio), movimento: entrada.movimento(inicio), altura: entrada.altura(inicio)),
                spreadMedio: media(batidas.flatMap { b in pares.map { spread($0, b) } }) ?? 0,
                yMedio: media(batidas.flatMap { b in pares.map { objetos[2 * $0][b].y } }) ?? 0,
                zMedio: media(batidas.flatMap { b in pares.map { objetos[2 * $0][b].z } }) ?? 0,
                desmascaramentoVocal: media(batidas.compactMap { porBatida[$0] })))
            inicio = fim
        }
        return MetricasEspaciais(desmascaramentoVocalMedio: media(porBatida.compactMap { $0 }), desequilibrioLRMedio: media(desequilibrio) ?? 0,
                                 alturaMediaPorObjeto: alturas, distanciaPorObjeto: distancias, resumoPorSecao: resumos)
    }

    func paraJSON() -> JSONValor {
        func real(_ v: Double?) -> JSONValor { v.map { .real($0) } ?? .nulo }
        let nomes = PalcoAtmos.nomesDosObjetos
        return .objeto(ObjetoJSON([
            ("desmascaramento_vocal_medio", real(desmascaramentoVocalMedio)),
            ("desequilibrio_lr_medio", .real(desequilibrioLRMedio)),
            ("altura_media_por_objeto", .objeto(ObjetoJSON(zip(nomes, alturaMediaPorObjeto).map { ($0, .real($1)) }))),
            ("distancia_binaural_estimada_por_objeto", .objeto(ObjetoJSON(zip(nomes, distanciaPorObjeto).map {
                ($0, .objeto(ObjetoJSON([("distancia", .real($1.distancia)), ("classe", .texto($1.classe))])))
            }))),
            ("resumo_por_secao", .lista(resumoPorSecao.map { r in
                .objeto(ObjetoJSON([
                    ("nome", .texto(r.nome)), ("papel", .texto(r.papel.nome)), ("batidas", .inteiro(Int64(r.batidas))),
                    ("abertura", .real(r.espacial.abertura)), ("movimento", .real(r.espacial.movimento)), ("altura", .real(r.espacial.altura)),
                    ("spread_medio", .real(r.spreadMedio)), ("y_medio", .real(r.yMedio)), ("z_medio", .real(r.zMedio)),
                    ("desmascaramento_vocal", real(r.desmascaramentoVocal)),
                ]))
            })),
        ]))
    }
}

/// O `atmos_features.bin` do Apêndice A.8: as entradas do diretor e as fronteiras das batidas, para o ajuste fino com `--adm-ref`.
public enum SidecarDeFeaturesEspaciais {
    public static let marca = "RSAF"
    public static let versao: UInt32 = 1

    public struct Conteudo: Sendable, Hashable {
        public let batidas: Int
        public let taxa: Int
        public let fronteiras: [Int]
        public let segundos: [Double]
        public let slots: [Float]
        public let condicao: [Float]
        public let mascara: [Float]
    }

    public static func dados(_ entrada: EntradaEspacial) -> Data {
        var d = Data()
        d.append(contentsOf: Array(marca.utf8))
        d.anexar(versao)
        for v in [entrada.batidas, ContratoEspacial.totalDeSlots, ContratoEspacial.totalDeFeatures, ContratoEspacial.totalDeCondicoes,
                  ContratoEspacial.taxa] { d.anexar(UInt32(v)) }
        for a in entrada.fronteiras { d.anexar(Int64(a)) }
        for a in entrada.fronteiras { d.anexar((Double(a) / Double(ContratoEspacial.taxa)).bitPattern) }
        for lista in [entrada.slots, entrada.condicao, entrada.mascara] {
            for v in lista { d.anexar(v.bitPattern) }
        }
        return d
    }

    public static func ler(_ url: URL) throws -> Conteudo {
        let d = try Data(contentsOf: url)
        var k = 0
        func bytes(_ n: Int) throws -> Data {
            guard k + n <= d.count else { throw ErroDoExportadorAtmos.arquivo("\(url.lastPathComponent) truncado") }
            defer { k += n }
            return d.subdata(in: (d.startIndex + k)..<(d.startIndex + k + n))
        }
        func inteiro<T: FixedWidthInteger>(_: T.Type) throws -> T {
            let b = try bytes(MemoryLayout<T>.size)
            return b.enumerated().reduce(T(0)) { $0 | T($1.element) << (8 * $1.offset) }
        }
        guard String(decoding: try bytes(4), as: UTF8.self) == marca, try inteiro(UInt32.self) == versao else {
            throw ErroDoExportadorAtmos.arquivo("\(url.lastPathComponent) não é um atmos_features.bin da versão \(versao)")
        }
        let t = Int(try inteiro(UInt32.self))
        let (n, f, c) = (Int(try inteiro(UInt32.self)), Int(try inteiro(UInt32.self)), Int(try inteiro(UInt32.self)))
        let taxa = Int(try inteiro(UInt32.self))
        guard n == ContratoEspacial.totalDeSlots, f == ContratoEspacial.totalDeFeatures, c == ContratoEspacial.totalDeCondicoes else {
            throw ErroDoExportadorAtmos.arquivo("\(url.lastPathComponent) com forma [\(n), \(t), \(f)] e \(c) condições")
        }
        let fronteiras = try (0...t).map { _ in Int(try inteiro(Int64.self)) }
        let segundos = try (0...t).map { _ in Double(bitPattern: try inteiro(UInt64.self)) }
        func floats(_ quantos: Int) throws -> [Float] { try (0..<quantos).map { _ in Float(bitPattern: try inteiro(UInt32.self)) } }
        let slots = try floats(n * t * f), condicao = try floats(t * c), mascara = try floats(t)
        guard k == d.count else { throw ErroDoExportadorAtmos.arquivo("\(url.lastPathComponent) com \(d.count - k) bytes a mais") }
        return Conteudo(batidas: t, taxa: taxa, fronteiras: fronteiras, segundos: segundos, slots: slots, condicao: condicao, mascara: mascara)
    }
}

public struct ResultadoDoMasterAtmos: Sendable {
    public let exportacao: ResultadoDoExportadorAtmos
    public let modelo: String
    public let avisos: [String]
    public let guarda: RelatorioDaGuarda
    public let metricas: MetricasEspaciais
    public let cena: CenaEspacialAtmos
    /// `atmos_adm.wav`, `atmos.json` e `atmos_features.bin`.
    public let arquivos: [URL]
}

/// O master Atmos inteiro de um render: as features, o diretor (sem ele, ou se ele falhar, o fallback com aviso), a guarda, a cena, o
/// exportador, o `atmos.json` e o sidecar.
public enum MasterAtmos {
    public static let nomeDoWAV = "atmos_adm.wav"
    public static let nomeDoRelatorio = "atmos.json"
    public static let nomeDoSidecar = "atmos_features.bin"
    public static let avisoDoFallback = "Diretor espacial neural não instalado: usando palco Atmos determinístico."

    public static func exportar(buses: [String: AudioNativo], plano: Plano, diretor: (any DiretorEspacial)?, pasta: URL,
                                opcoes: OpcoesDoExportadorAtmos = OpcoesDoExportadorAtmos()) throws -> ResultadoDoMasterAtmos {
        let entrada = try ExtratorDeFeaturesEspaciais.extrair(buses: buses, plano: plano)
        var avisos: [String] = []
        let fallback = DiretorEspacialFallback()
        var modelo = fallback.identificador
        var saida: SaidaDoDiretorEspacial
        if let diretor {
            do {
                saida = try diretor.dirigir(entrada)
                modelo = diretor.identificador
            } catch {
                avisos.append("Diretor espacial neural falhou (\(error.localizedDescription)): usando palco Atmos determinístico.")
                saida = try fallback.dirigir(entrada)
            }
        } else {
            avisos.append(avisoDoFallback)
            saida = try fallback.dirigir(entrada)
        }
        let (objetos, guarda) = GuardaFisicaEspacial.aplicar(saida.objetos, entrada: entrada)
        let cena = CenaEspacialAtmos(inicioDasBatidasS: entrada.inicioDasBatidasS, abreSecao: (0..<entrada.batidas).map(entrada.abreSecao),
                                     objetos: objetos, fimDaUltimaBatidaS: Double(entrada.fronteiras[entrada.batidas]) / Double(ContratoEspacial.taxa))
        let wav = pasta.appendingPathComponent(nomeDoWAV)
        let exportacao = try ExportadorADMBWF.exportar(buses: buses, cena: cena, destino: wav, opcoes: opcoes)
        let metricas = MetricasEspaciais.calcular(entrada: entrada, objetos: objetos, nomesDasSecoes: plano.secoes.map(\.nome))

        func real(_ v: Double?) -> JSONValor { v.map { .real($0) } ?? .nulo }
        let relatorio: JSONValor = .objeto(ObjetoJSON([
            ("taxa", .inteiro(Int64(PalcoAtmos.taxa))), ("bits", .inteiro(Int64(PalcoAtmos.bitsPorAmostra))),
            ("canais", .inteiro(Int64(PalcoAtmos.totalDeCanais))), ("quadros", .inteiro(Int64(exportacao.quadros))),
            ("batidas", .inteiro(Int64(entrada.batidas))),
            ("lufs_integrado_51", real(exportacao.lufsIntegrado51)), ("true_peak_dbtp", real(exportacao.truePeakDBTP)),
            ("ganho_global_db", .real(exportacao.ganhoGlobalDB)),
            ("limitado_por", exportacao.limitadoPor.map { .texto($0.rawValue) } ?? .nulo),
            ("objetos_mudos", .lista(zip(PalcoAtmos.nomesDosObjetos, exportacao.objetosMudos).filter(\.1).map { .texto($0.0) })),
            ("modelo", .texto(modelo)),
            ("avisos", .lista(avisos.map { .texto($0) })),
            ("guarda", .objeto(ObjetoJSON([("passos_encurtados", .inteiro(Int64(guarda.passosEncurtados))),
                                           ("empurroes_da_voz", .inteiro(Int64(guarda.empurroesDaVoz)))]))),
            ("metricas_espaciais", metricas.paraJSON()),
        ]))
        let json = pasta.appendingPathComponent(nomeDoRelatorio), sidecar = pasta.appendingPathComponent(nomeDoSidecar)
        do {
            try Data((EscritorJSON.escrever(relatorio) + "\n").utf8).write(to: json, options: .atomic)
            try SidecarDeFeaturesEspaciais.dados(entrada).write(to: sidecar, options: .atomic)
        } catch {
            throw ErroDoExportadorAtmos.arquivo(error.localizedDescription)
        }
        return ResultadoDoMasterAtmos(exportacao: exportacao, modelo: modelo, avisos: avisos, guarda: guarda, metricas: metricas, cena: cena,
                                      arquivos: [wav, json, sidecar])
    }
}
