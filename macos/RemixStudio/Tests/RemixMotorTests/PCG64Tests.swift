import CryptoKit
import Foundation
import PropertyBased
import Testing

// Property 12: PCG64. O gerador do motor repete o do NumPy 2.4.6 bit a bit: SeedSequence, PCG64 XSL-RR de 128 bits, random() e o zigurate
// de standard_normal. As fixtures da tarefa 2.6 trazem os primeiros 4.096 valores das sementes do código.

private struct Normais {
    let valores: [Double]
    var media: Double { valores.reduce(0, +) / Double(valores.count) }
    var desvio: Double {
        let m = media
        return (valores.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(valores.count)).squareRoot()
    }
    var fracaoAlemDeTresSigmas: Double { Double(valores.filter { abs($0) > 3 }.count) / Double(valores.count) }
}

private func valoresDoMotor(semente: Int, n: Int, metodo: String = "standard_normal") throws -> [Double] {
    valores(try diagnosticar("pcg64_valores", #"{"semente": \#(semente), "n": \#(n), "metodo": "\#(metodo)"}"#))
}

private func brutos(semente: Int, n: Int) throws -> Data {
    let r = try diagnosticar("pcg64_valores", #"{"semente": \#(semente), "n": \#(n), "formato": "bytes"}"#)
    return try #require(Data(base64Encoded: r["base64"] as! String))
}

private func sementes(_ arquivo: String) throws -> [Int] {
    let manifesto = try Referencias.manifesto()
    let entrada = try #require((manifesto["arquivos"] as? [String: [String: Any]])?[arquivo])
    return try #require(entrada["sementes"] as? [Int])
}

@Suite("PCG64 do NumPy")
struct PCG64Tests {
    @Test("sementes fixas: 4.096 normais e 4.096 random() batem bit a bit com o NumPy")
    func sementesFixas() throws {
        let npy = try ArrayNPY(url: Referencias.versionada("pcg64/sementes_fixas.npy"))
        let bits = npy.bitsDeDouble()
        let lista = try sementes("pcg64/sementes_fixas.npy")
        #expect(npy.forma == [lista.count, 2, 4096])
        for (k, semente) in lista.enumerated() {
            let normais = try valoresDoMotor(semente: semente, n: 4096).map(\.bitPattern)
            let uniformes = try valoresDoMotor(semente: semente, n: 4096, metodo: "random").map(\.bitPattern)
            #expect(normais == Array(bits[(k * 2) * 4096..<(k * 2 + 1) * 4096]), "standard_normal, semente \(semente)")
            #expect(uniformes == Array(bits[(k * 2 + 1) * 4096..<(k * 2 + 2) * 4096]), "random, semente \(semente)")
        }
    }

    @Test("risers: as 64 sementes de ruído de 100 a 163 (256 normais cada)")
    func risers() throws {
        let npy = try ArrayNPY(url: Referencias.versionada("pcg64/risers.npy"))
        let bits = npy.bitsDeDouble()
        for (k, semente) in (100..<164).enumerated() {
            #expect(try valoresDoMotor(semente: semente, n: 256).map(\.bitPattern) == Array(bits[k * 256..<(k + 1) * 256]), "semente \(semente)")
        }
    }

    @Test("supersaw: random() das sementes 1000 + 10*nota + índice")
    func supersaw() throws {
        let npy = try ArrayNPY(url: Referencias.versionada("pcg64/supersaw_random.npy"))
        let bits = npy.bitsDeDouble()
        for (k, semente) in try sementes("pcg64/supersaw_random.npy").enumerated() {
            #expect(try valoresDoMotor(semente: semente, n: 16, metodo: "random").map(\.bitPattern) == Array(bits[k * 16..<(k + 1) * 16]), "semente \(semente)")
        }
    }

    @Test("piano: normais das sementes do martelo")
    func piano() throws {
        let npy = try ArrayNPY(url: Referencias.versionada("pcg64/piano_normal.npy"))
        let bits = npy.bitsDeDouble()
        for (k, semente) in try sementes("pcg64/piano_normal.npy").enumerated() {
            #expect(try valoresDoMotor(semente: semente, n: 256).map(\.bitPattern) == Array(bits[k * 256..<(k + 1) * 256]), "semente \(semente)")
        }
    }

    @Test("o estado depois de semear (state e inc de 128 bits) é o do NumPy")
    func estadoDoGerador() throws {
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: Referencias.versionada("pcg64/pcg64.json"))) as! [String: Any]
        let estados = json["estado_depois_de_semear"] as! [String: [String: String]]
        #expect(estados.count == 12)
        for (semente, esperado) in estados {
            let r = try diagnosticar("pcg64_estado", #"{"semente": \#(semente)}"#)
            #expect(r["state"] as? String == esperado["state"], "state, semente \(semente)")
            #expect(r["inc"] as? String == esperado["inc"], "inc, semente \(semente)")
        }
    }

    @Test("um milhão de normais: o SHA-256 dos bytes bate com o do NumPy (cauda do zigurate incluída)")
    func sequenciasLongas() throws {
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: Referencias.versionada("pcg64/pcg64.json"))) as! [String: Any]
        let longas = json["longas"] as! [String: [String: Any]]
        for (semente, esperado) in longas {
            let dados = try brutos(semente: Int(semente)!, n: 1_000_000)
            // O `sha256_array` da captura (scripts/captura/base.py) prefixa o dtype e a forma ao hash: "<f8" + "(1000000,)" + bytes.
            let hash = SHA256.hash(data: Data("<f8(1000000,)".utf8) + dados).map { String(format: "%02x", $0) }.joined()
            #expect(hash == esperado["sha256_float64"] as? String, "semente \(semente)")
        }
    }

    @Test("propriedade: para qualquer semente, 10⁵ normais têm média 0, desvio 1 e caudas de ruído branco, e a sequência se repete")
    func estatisticaDasNormais() async {
        await propertyCheck(count: 25, input: Gen.int(in: 0...(1 << 31))) { semente in
            let dados = try brutos(semente: semente, n: 100_000)
            let valores = dados.withUnsafeBytes { Array($0.bindMemory(to: Double.self)) }
            let normais = Normais(valores: valores)
            #expect(abs(normais.media) < 5 / 100_000.0.squareRoot(), "média \(normais.media), semente \(semente)")
            #expect(abs(normais.desvio - 1) < 0.02, "desvio \(normais.desvio), semente \(semente)")
            #expect(abs(normais.fracaoAlemDeTresSigmas - 0.0026998) < 0.0008, "cauda \(normais.fracaoAlemDeTresSigmas), semente \(semente)")
            let todosFinitos = valores.allSatisfy { $0.isFinite }
            #expect(todosFinitos)
            let repetido = try brutos(semente: semente, n: 1000)
            #expect(repetido == dados.prefix(8000), "determinismo, semente \(semente)")
        }
    }

    @Test("propriedade: sementes diferentes dão sequências diferentes e random() fica em [0, 1)")
    func sementesDiferentes() async {
        await propertyCheck(count: 50, input: Gen.int(in: 0...100_000)) { semente in
            let a = try valoresDoMotor(semente: semente, n: 64, metodo: "random")
            let b = try valoresDoMotor(semente: semente + 1, n: 64, metodo: "random")
            #expect(a != b)
            let dentroDeZeroAUm = a.allSatisfy { $0 >= 0 && $0 < 1 }
            #expect(dentroDeZeroAUm)
        }
    }
}
