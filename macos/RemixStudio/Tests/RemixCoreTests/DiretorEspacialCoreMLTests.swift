import CoreML
import Foundation
import Testing
@testable import RemixCore

// Tarefa 48.7 (design de 10/12/2026, seção 6): o `DiretorEspacialCoreML` contra o PyTorch, sem o modelo publicado. A fixture
// Tests/Referencias/espacial-atmos/coreml/ é o mesmo `CrossStemSpatialTransformer` com largura 16 (sem treino, semente fixa), compilado pelo
// exportar.py de tools/treino-espacial com o T flexível, e um par entrada/saída do PyTorch (gerar_fixtures.py). A meta é 1e-4.

private let fixture = "espacial-atmos/coreml"

/// Com REMIX_ESPACIAL_MODELO=<pasta>, a mesma paridade com o modelo de verdade: o `espacial-atmos-v1.mlmodelc` (o do zip publicado, de
/// preferência) e a `referencia-swift/` que o `exportar.py --ponto` grava ao lado do zip. Sem a variável, o teste não roda.
private let modeloReal: URL? = ProcessInfo.processInfo.environment["REMIX_ESPACIAL_MODELO"].flatMap {
    $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true)
}

/// Uma entrada do contrato com `t` batidas, montada de arrays crus (as features e a condição), em seções de 16 batidas.
private func entrada(slots: [Float], condicao: [Float], t: Int) -> EntradaEspacial {
    let papeis = (0..<t).map { b in PapelEspacial.allCases[(b / 16) % PapelEspacial.allCases.count] }
    return EntradaEspacial(batidas: t, fronteiras: (0...t).map { $0 * 22_050 }, slots: slots, condicao: condicao,
                           mascara: [Float](repeating: 1, count: t),
                           energiaDB: [[Double]](repeating: [Double](repeating: -20, count: t), count: ContratoEspacial.totalDeSlots),
                           secaoDaBatida: (0..<t).map { $0 / 16 }, papeis: papeis)
}

/// Features plausíveis de um LCG (as 16 de sinal em [0, 1], o contexto de seção coerente) e a condição.
private func sorteada(_ t: Int, semente: UInt64) -> EntradaEspacial {
    var x = semente
    func proximo() -> Float {
        x = x &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Float(x >> 40) / Float(1 << 24)
    }
    var slots = [Float](repeating: 0, count: ContratoEspacial.totalDeSlots * t * ContratoEspacial.totalDeFeatures)
    for s in 0..<ContratoEspacial.totalDeSlots {
        for b in 0..<t {
            let base = (s * t + b) * ContratoEspacial.totalDeFeatures
            for q in 0..<16 { slots[base + q] = proximo() }
            slots[base + 16] = Float(b % 16) / 15
            slots[base + 17] = b % 16 == 0 ? 1 : 0
            slots[base + 18 + (b / 16) % 6] = 1
        }
    }
    let condicao = (0..<(t * ContratoEspacial.totalDeCondicoes)).map { k in k % 4 == 3 ? Float(k / 4 % 2) : proximo() }
    return entrada(slots: slots, condicao: condicao, t: t)
}

@Suite("O diretor espacial em CoreML (tarefa 48.7)")
struct DiretorEspacialCoreMLTests {
    @Test("a saída do CoreML bate com a do PyTorch a menos de 1e-4, no CPU e com todas as unidades")
    func paridade() throws {
        try conferirParidade(modelo: Referencias.versionada("\(fixture)/espacial-sintetico.mlmodelc"),
                             referencia: Referencias.versionada(fixture), rotulo: "sintetico")
    }

    @Test("com o modelo de verdade (REMIX_ESPACIAL_MODELO), a saída do CoreML bate com a do PyTorch a menos de 1e-4; com o zip publicado, instalado pelo descritor de ModelosOpcionais",
          .enabled(if: modeloReal != nil))
    func paridadeDoModeloReal() async throws {
        let pasta = try #require(modeloReal)
        let referencia = pasta.appendingPathComponent("referencia-swift", isDirectory: true)
        let descritor = try #require(ModelosOpcionais.diretorEspacial)
        let zip = pasta.appendingPathComponent(descritor.arquivo)
        guard FileManager.default.fileExists(atPath: zip.path) else {  // só a pasta do exportar.py, sem o zip: o .mlmodelc compilado
            try conferirParidade(modelo: pasta.appendingPathComponent(descritor.pastaDoModelo ?? "", isDirectory: true), referencia: referencia,
                                 rotulo: ModelosOpcionais.identificadorDoDiretorEspacial)
            return
        }
        // o zip publicado: conferido pelo tamanho e pelo SHA-256 do descritor, extraído e aberto como o pipeline o abre
        let modelos = FileManager.default.temporaryDirectory.appendingPathComponent("modelos-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: modelos) }
        let pesos = GerenciadorDePesos(peso: descritor, pasta: modelos)
        _ = try await pesos.usarArquivoLocal(zip)
        let diretor = try #require(try await ModelosOpcionais.diretorEspacialInstalado(pasta: modelos))
        #expect(diretor.identificador == "\(ModelosOpcionais.identificadorDoDiretorEspacial)-\(descritor.sha256.prefix(12))")
        try conferirParidade(modelo: pesos.caminhoDoModelo, referencia: referencia, rotulo: diretor.identificador)
    }

    /// O par entrada/saída do PyTorch em `referencia` (entrada_slots.npy, condicao.npy e saida.npy) contra o `.mlmodelc`, no CPU e com todas
    /// as unidades.
    private func conferirParidade(modelo: URL, referencia: URL, rotulo: String) throws {
        let slots = try ArrayNPY(url: referencia.appendingPathComponent("entrada_slots.npy"))
        let t = slots.forma[2]
        #expect(slots.forma == [1, 9, t, 24])
        let condicao = try ArrayNPY(url: referencia.appendingPathComponent("condicao.npy")).comoFloat()
        let esperada = try ArrayNPY(url: referencia.appendingPathComponent("saida.npy"))
        #expect(esperada.forma == [1, 6, t, 5])
        let e = entrada(slots: slots.comoFloat(), condicao: condicao, t: t)
        for unidades in [MLComputeUnits.cpuOnly, .all] {
            let diretor = try DiretorEspacialCoreML(compilado: modelo, identificador: rotulo, unidades: unidades)
            let saida = try diretor.dirigir(e)
            #expect(saida.batidas == t)
            let maior = zip(saida.valores, esperada.comoFloat()).map { Double(abs($0 - $1)) }.max() ?? .infinity
            print("ESPACIAL: \(rotulo), CoreML (\(unidades.rawValue)) contra o PyTorch a \(maior) em T = \(t)")
            #expect(maior < 1e-4)
        }
    }

    @Test("as janelas cobrem a música sem vão, cada uma valendo longe das bordas internas")
    func janelas() {
        for (t, janela, margem) in [(1, 1024, 16), (1024, 1024, 16), (1025, 1024, 16), (3000, 1024, 16), (200, 64, 16), (97, 64, 16)] {
            let lista = DiretorEspacialCoreML.janelas(batidas: t, janela: janela, margem: margem)
            #expect(lista.first?.inicio == 0 && lista.first?.de == 0 && lista.last?.fim == t && lista.last?.ate == t)
            #expect(lista.allSatisfy { $0.fim - $0.inicio <= janela && $0.inicio <= $0.de && $0.de < $0.ate && $0.ate <= $0.fim })
            #expect(zip(lista, lista.dropFirst()).allSatisfy { $1.de <= $0.ate && $1.inicio > $0.inicio })
            // fora das pontas da música, o trecho escrito fica a `margem` das bordas da janela
            #expect(lista.allSatisfy { ($0.de == 0 || $0.de - $0.inicio >= margem) && ($0.ate == t || $0.fim - $0.ate >= margem) })
            if t <= janela { #expect(lista.count == 1) }
        }
    }

    @Test("uma música mais longa que a janela sai igual à passada inteira (o campo receptivo cabe na margem)")
    func janelamentoIgualAPassadaInteira() throws {
        let modelo = Referencias.versionada("\(fixture)/espacial-sintetico.mlmodelc")
        let e = sorteada(200, semente: 48)
        let inteira = try DiretorEspacialCoreML(compilado: modelo, identificador: "inteira", unidades: .cpuOnly).dirigir(e)
        let emJanelas = try DiretorEspacialCoreML(compilado: modelo, identificador: "janelas", unidades: .cpuOnly, janela: 64, margem: 16).dirigir(e)
        let maior = zip(inteira.valores, emJanelas.valores).map { Double(abs($0 - $1)) }.max() ?? .infinity
        print("ESPACIAL: 200 batidas em janelas de 64 contra a passada inteira: \(maior)")
        #expect(maior < 1e-5)
        // sem margem, a borda das janelas aparece (o teste de cima não passaria por acaso)
        let semMargem = try DiretorEspacialCoreML(compilado: modelo, identificador: "sem-margem", unidades: .cpuOnly, janela: 64, margem: 1).dirigir(e)
        #expect((zip(inteira.valores, semMargem.valores).map { Double(abs($0 - $1)) }.max() ?? 0) > 1e-3)
    }

    @Test("o master Atmos com o diretor neural: o modelo no atmos.json, sem o aviso do fallback, e o arquivo passa no validador")
    func masterComODiretor() throws {
        let diretor = try DiretorEspacialCoreML(compilado: Referencias.versionada("\(fixture)/espacial-sintetico.mlmodelc"),
                                                identificador: "espacial-sintetico-000000000000")
        let plano = Plano(bpm: 128, secoes: ["intro", "drop"].map { SecaoDoPlano(nome: $0, compassos: 1) })
        let n = Int(4.0 * 44_100)
        var buses: [String: AudioNativo] = [:]
        for (k, nome) in ContratoEspacial.slots.enumerated() where nome != "fx" {
            buses[nome] = try AudioNativo.construir(canais: 2, amostras: n, taxa: 44_100) { c, b in
                for i in 0..<n { b[i] = Float(0.2 * sin(2 * Double.pi * 110 * Double(k + 1) * Double(i) / 44_100 + Double(c))) }
            }
        }
        let pasta = FileManager.default.temporaryDirectory.appendingPathComponent("master-atmos-coreml-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: pasta) }
        let r = try MasterAtmos.exportar(buses: buses, plano: plano, diretor: diretor, pasta: pasta, opcoes: OpcoesDoExportadorAtmos())
        #expect(r.modelo == "espacial-sintetico-000000000000" && r.avisos.isEmpty)
        let texto = try String(contentsOf: pasta.appendingPathComponent("atmos.json"), encoding: .utf8)
        guard case .objeto(let json) = try LeitorJSON.ler(texto) else { Issue.record("atmos.json sem objeto"); return }
        #expect(json["modelo"] == .texto("espacial-sintetico-000000000000"))
        #expect(json["objetos_mudos"] == .lista([.texto("FX L"), .texto("FX R")]))
        // a guarda roda sobre a saída da rede como sobre a do fallback: a cena só tem posições dentro do palco
        #expect(r.cena.objetos.allSatisfy { $0.allSatisfy { $0 == $0.limitada && $0.tamanho <= GuardaFisicaEspacial.tamanhoMaximo } })
        let limitado = json["limitado_por"] ?? .nulo
        let v = try ValidadorADMBWF.validar(pasta.appendingPathComponent("atmos_adm.wav"), ganhoLimitado: limitado != .nulo)
        #expect(v.ok, "\(v.problemas)")
    }

    @Test("um modelo que não abre é um erro do diretor; sem o descritor, ou com ele e sem o arquivo na pasta, nada fica instalado, e nada é baixado")
    func semModelo() async throws {
        let inexistente = FileManager.default.temporaryDirectory.appendingPathComponent("nao-existe-\(UUID().uuidString).mlmodelc")
        #expect(throws: ErroDoDiretorEspacial.self) { try DiretorEspacialCoreML(compilado: inexistente, identificador: "x") }
        let vazia = FileManager.default.temporaryDirectory.appendingPathComponent("modelos-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: vazia) }
        #expect(try await ModelosOpcionais.diretorEspacialInstalado(descritor: nil, pasta: vazia) == nil)
        #expect(try await ModelosOpcionais.diretorEspacialInstalado(pasta: vazia) == nil)
        let baixados = (try? FileManager.default.contentsOfDirectory(atPath: vazia.path)) ?? []
        #expect(baixados.filter { !$0.hasPrefix(".") }.isEmpty, "\(baixados)")
    }
}
