import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// F-ESTICAR-NA-GRADE: o Rubber Band R3 arredonda o salto de saída de cada quadro e só corrige o erro uma vez por process(). Com a entrada em
// blocos do tamanho máximo, como o pedalboard faz, o erro acumula: até 2,4 ms por segundo, conforme a velocidade e a transposição, também sem
// transpor. As regiões contínuas da F-ESTICAR-CONTINUO terminavam dezenas de ms fora da grade. Os testes medem o ataque de cada clique.

private let sr = 44100.0
private let naGrade: FlagDoMotor.ID = "F-ESTICAR-NA-GRADE"
private let continuo: FlagDoMotor.ID = "F-ESTICAR-CONTINUO"

/// Um clique de 30 ms em 1.500 Hz a cada batida; o primeiro, meia batida depois do começo.
private func cliques(bpm: Double, batidas: Int) -> [Float] {
    let porBatida = 60.0 / bpm
    var x = [Float](repeating: 0, count: Int((Double(batidas) * porBatida * sr).rounded()))
    for b in 0..<batidas {
        let inicio = Int(((Double(b) + 0.5) * porBatida * sr).rounded())
        for i in 0..<Int(0.03 * sr) where inicio + i < x.count {
            let t = Double(i) / sr
            x[inicio + i] = Float(0.6 * min(1, Double(i) / 20) * exp(-t / 0.006) * sin(2 * .pi * 1500 * t))
        }
    }
    return x
}

private func audio(_ x: [Float]) throws -> AudioNativo {
    try AudioNativo.construir(canais: 2, amostras: x.count, taxa: sr) { _, buf in _ = buf.update(fromContentsOf: x) }
}

/// O desvio de cada ataque, em ms, contra os tempos esperados (positivo: atrasado). O ataque é o primeiro ponto com metade do pico da
/// envoltória de 1 ms, numa janela de ±150 ms.
private func desvios(_ x: [Float], esperados: [Double]) -> [Double] {
    esperados.map { t in
        let lo = max(0, Int((t - 0.15) * sr)), hi = min(x.count, Int((t + 0.15) * sr))
        guard hi - lo > 88 else { return .infinity }
        var soma = 0.0
        var envoltoria: [Double] = []
        for i in lo..<hi {
            soma += Double(x[i]) * Double(x[i])
            if i - lo >= 44 { soma -= Double(x[i - 44]) * Double(x[i - 44]) }
            envoltoria.append(max(soma, 0).squareRoot())
        }
        guard let pico = envoltoria.max(), pico > 1e-3, let k = envoltoria.firstIndex(where: { $0 > pico / 2 }) else { return .infinity }
        return (Double(lo + k) / sr - t) * 1000
    }
}

private func maior(_ x: [Double]) -> Double { x.map(abs).max() ?? .infinity }

@Suite("F-ESTICAR-NA-GRADE")
struct EsticarNaGradeTests {
    @Test("está no catálogo do motor: sintoma 1, experimental e sem campo do plano")
    func catalogo() throws {
        let doMotor = try #require(try MotorNativo.catalogoDeFlags().first { $0.id == naGrade }, "a flag não está no catálogo")
        #expect(doMotor == FlagDoMotor(id: naGrade, sintomas: [1], busesAlterados: ["vocal", "bateria", "harmonia", "chops", "baixo", "sintes", "master"],
                                       estado: .experimental))
        #expect(CampoDoFormato2.catalogo.allSatisfy { $0.flag != naGrade })
    }

    /// Os pares saem da medição: transposição sem mudar a duração, mudança de andamento sem transpor e as duas juntas.
    @Test("time_stretch de 30 s: com sem_deriva, todo ataque fica a menos de 3 ms do lugar; sem, o fim sai mais de 15 ms",
          arguments: [(1.0, 1.0), (1.0, -3.0), (1.035, 0.0), (0.923, 0.0), (1 / 1.035, 2.0)])
    func primitiva(_ fator: Double, _ semitons: Double) throws {
        let entrada = try audio(cliques(bpm: 120, batidas: 60))
        let esperados = (0..<59).map { (Double($0) + 0.5) * 0.5 / fator }
        func esticar(_ semDeriva: Bool) throws -> [Float] {
            var saida: OpaquePointer?, erro: OpaquePointer?
            let status = rm_diagnostico(nil, "time_stretch", #"{"stem": "vocal", "fator": \#(fator), "semitons": \#(semitons), "sem_deriva": \#(semDeriva)}"#,
                                        entrada.handle, nil, &saida, &erro)
            let mensagem = consumir(erro)
            guard status == RM_OK, let saida else { throw ErroDeDiagnostico(status: status, mensagem: mensagem) }
            defer { rm_audio_destruir(saida) }
            return Array(UnsafeBufferPointer(start: rm_audio_canal(saida, 0), count: Int(rm_audio_amostras(saida))))
        }
        let comum = try esticar(false), corrigido = try esticar(true)
        #expect(comum.count == corrigido.count)
        #expect(maior(Array(desvios(comum, esperados: esperados).suffix(4))) > 15, "o defeito que a flag corrige sumiu do caminho padrão")
        let resto = desvios(corrigido, esperados: esperados)
        #expect(maior(resto) < 3, "desvios \(resto)")
    }

    /// Uma seção de 16 compassos: a harmonia sobe com o plano e a bateria original não, então as duas derivavam para lados opostos.
    private func remix(_ flags: Set<FlagDoMotor.ID>, compassos: Int = 16) async throws -> ResultadoDoRender {
        let n = compassos
        let analise = try Analise(json: [
            "bpm": 120.0, "tonalidade": ["tonica": 0, "modo": "maior"],
            "inicios_compasso": .lista((0...n).map { .real(Double($0) * 2) }),
            "secoes": [["id": "S1", "rotulo": "a", "compasso_inicio": 0, "compassos": .inteiro(Int64(n)), "energia": 0.5, "vocal": 0.5]],
            "duracao": .real(Double(n) * 2), "notas_baixo": .lista((0..<n).map { _ in .inteiro(0) }),
            "acordes": .lista((0..<n).map { _ in .lista([0, "maior"]) }),
        ])
        var secao = SecaoDoPlano(nome: "drop", compassos: n)
        secao.fonte = "S1"
        secao.harmoniaOriginal = true
        secao.bateriaOriginal = true
        var plano = Plano(bpm: 125, secoes: [secao])
        plano.transporSemitons = -3
        let batida = try audio(cliques(bpm: 120, batidas: 4 * n))
        let vocal = try audio([Float](repeating: 0, count: batida.amostras))
        return try await MotorNativo(threads: 2, cacheDeCompassosMB: 64)
            .renderizar(analise: analise, plano: plano, stems: StemsDoRender(vocal: vocal, bateria: batida, harmonia: batida),
                        opcoes: OpcoesDeRender(buses: ["bateria", "harmonia"], metricas: false, flags: flags))
    }

    @Test("render: numa seção de 16 compassos, a harmonia transposta e a bateria original ficam na grade; sem a flag, uma se afasta da outra")
    func regiaoContinua() async throws {
        let esperados = (0..<62).map { (Double($0) + 0.5) * 60 / 125 }
        func medir(_ flags: Set<FlagDoMotor.ID>) async throws -> (harmonia: [Double], bateria: [Double]) {
            let r = try await remix(flags)
            return (desvios(try #require(r.buses["harmonia"]).copiarCanal(0), esperados: esperados),
                    desvios(try #require(r.buses["bateria"]).copiarCanal(0), esperados: esperados))
        }
        let sem = try await medir([continuo]), com = try await medir([continuo, naGrade])
        print("NA GRADE, último ataque: sem a flag harmonia \(sem.harmonia.last!) ms e bateria \(sem.bateria.last!) ms; com a flag \(com.harmonia.last!) e \(com.bateria.last!) ms")
        #expect(abs(sem.harmonia.last! - sem.bateria.last!) > 40, "o defeito que a flag corrige sumiu do caminho padrão")
        #expect(maior(com.harmonia) < 4, "harmonia \(com.harmonia)")
        #expect(maior(com.bateria) < 4, "bateria \(com.bateria)")
    }

    @Test("sem a F-ESTICAR-CONTINUO e sem loops, a flag não muda nenhuma amostra")
    func sozinhaNaoMudaNada() async throws {
        let sem = try await remix([], compassos: 4), com = try await remix([naGrade], compassos: 4)
        #expect(sem.master.copiarCanal(0) == com.master.copiarCanal(0))
        #expect(sem.master.copiarCanal(1) == com.master.copiarCanal(1))
    }

    @Test("um loop de 8 compassos do Catálogo de Sons termina na grade")
    func loopDoCatalogo() async throws {
        let n = 8
        let analise = try Analise(json: [
            "bpm": 125.0, "tonalidade": ["tonica": 0, "modo": "maior"],
            "inicios_compasso": .lista((0...n).map { .real(Double($0) * 1.92) }),
            "secoes": [["id": "S1", "rotulo": "a", "compasso_inicio": 0, "compassos": .inteiro(Int64(n)), "energia": 0.5, "vocal": 0.5]],
            "duracao": .real(Double(n) * 1.92), "notas_baixo": .lista((0..<n).map { _ in .inteiro(0) }),
            "acordes": .lista((0..<n).map { _ in .lista([0, "maior"]) }),
        ])
        var secao = SecaoDoPlano(nome: "drop", compassos: n)
        secao.fonte = "S1"
        secao.loops = [LoopDoPlano(id: "loop:teste/cliques", volume: 1, papel: .percussao)]
        let loop = try audio(cliques(bpm: 120, batidas: 4 * n))
        let vocal = try audio([Float](repeating: 0, count: Int(Double(n) * 1.92 * sr)))
        let esperados = (0..<(4 * n - 1)).map { (Double($0) + 0.5) * 60 / 125 }
        func medir(_ flags: Set<FlagDoMotor.ID>) async throws -> [Double] {
            let r = try await MotorNativo(threads: 1, cacheDeCompassosMB: 16)
                .renderizar(analise: analise, plano: Plano(bpm: 125, secoes: [secao]),
                            stems: StemsDoRender(vocal: vocal, loops: [LoopDoCatalogoDoRender(id: "loop:teste/cliques", audio: loop, compassos: n, papel: .percussao)]),
                            opcoes: OpcoesDeRender(buses: ["bateria"], metricas: false, flags: flags))
            return desvios(try #require(r.buses["bateria"]).copiarCanal(0), esperados: esperados)
        }
        let sem = try await medir([LimitesDoPlano.flagDosSons]), com = try await medir([LimitesDoPlano.flagDosSons, naGrade])
        #expect(abs(sem.last!) > 10, "o defeito que a flag corrige sumiu do caminho padrão")
        #expect(maior(com) < 4, "loop \(com)")
    }
}
