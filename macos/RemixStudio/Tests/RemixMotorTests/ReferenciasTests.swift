import CryptoKit
import Foundation
import Testing

@Suite("Referências do Python (fixtures)")
struct ReferenciasTests {
    @Test("o leitor de .npy lê f4, f8, i4, i8 e bool, com a forma e os valores certos")
    func leitorDeNPY() throws {
        let sementes = try ArrayNPY(url: Referencias.versionada("pcg64/sementes_fixas.npy"))
        #expect(sementes.tipo == .f8)
        #expect(sementes.forma == [12, 2, 4096])
        let onset = try ArrayNPY(url: Referencias.versionada("analise/sintetica-completa/etapas/onset_strength_0_hop512.npy"))
        #expect(onset.tipo == .f4)
        #expect(onset.forma.count == 1)
        #expect(onset.comoFloat().count == onset.forma[0])
        let trechos = try ArrayNPY(url: Referencias.versionada("musica/trechos_mix.npy"))
        #expect(trechos.tipo == .i4)
        #expect(trechos.forma == [3, 22050])
        #expect(trechos.comoInt64().contains { $0 != 0 })
        let picos = try ArrayNPY(url: Referencias.versionada("chops/sintetica/T1/picos.npy"))
        #expect(picos.tipo == .i8)
        let voiced = try ArrayNPY(url: Referencias.versionada("chops/sintetica/T1/pyin_voiced.npy"))
        #expect(voiced.tipo == .b1)
        #expect(voiced.comoBool().contains(true) && voiced.comoBool().contains(false))
    }

    @Test("todo .npy do manifesto tem o tipo e a forma que o manifesto registra")
    func formasDoManifesto() throws {
        let arquivos = try #require(Referencias.manifesto()["arquivos"] as? [String: [String: Any]])
        var lidos = 0
        for (relativo, entrada) in arquivos where relativo.hasSuffix(".npy") {
            let npy = try ArrayNPY(url: Referencias.versionada(relativo))
            #expect(npy.tipo.rawValue == entrada["dtype"] as? String, "\(relativo)")
            #expect(npy.forma == (entrada["forma"] as? [Int]), "\(relativo)")
            lidos += 1
        }
        #expect(lidos > 80)
    }

    @Test("orçamento: nenhum arquivo acima de 2 MB, total até 25 MB, sem WAV nem MP3")
    func orcamento() throws {
        let gerenciador = FileManager.default
        let enumerador = try #require(gerenciador.enumerator(at: Referencias.versionadas, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]))
        var total = 0
        var arquivos = 0
        for case let url as URL in enumerador {
            let valores = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard valores.isRegularFile == true else { continue }
            let tamanho = valores.fileSize ?? 0
            #expect(tamanho <= 2 * 1024 * 1024, "\(url.lastPathComponent) tem \(tamanho) bytes")
            #expect(!["wav", "mp3", "flac", "m4a", "ogg", "aif", "aiff"].contains(url.pathExtension.lowercased()), "\(url.lastPathComponent) é áudio")
            total += tamanho
            arquivos += 1
        }
        #expect(total <= 25 * 1024 * 1024, "total de \(total) bytes")
        #expect(arquivos > 100)
    }

    @Test("o manifesto e o disco concordam: cada arquivo tem entrada e o SHA-256 confere")
    func manifestoEDisco() throws {
        let arquivos = try #require(Referencias.manifesto()["arquivos"] as? [String: [String: Any]])
        let enumerador = try #require(FileManager.default.enumerator(at: Referencias.versionadas, includingPropertiesForKeys: [.isRegularFileKey]))
        var noDisco: Set<String> = []
        let raiz = Referencias.versionadas.path + "/"
        for case let url as URL in enumerador where (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
            noDisco.insert(String(url.path.dropFirst(raiz.count)))
        }
        noDisco.remove("manifesto.json")
        #expect(noDisco == Set(arquivos.keys))
        for (relativo, entrada) in arquivos {
            let dados = try Data(contentsOf: Referencias.versionada(relativo))
            let hash = SHA256.hash(data: dados).map { String(format: "%02x", $0) }.joined()
            #expect(hash == entrada["sha256"] as? String, "\(relativo)")
        }
    }

    @Test("o manifesto registra o ambiente do Python e os pesos ggml com o hash esperado")
    func ambienteEPesos() throws {
        let manifesto = try Referencias.manifesto()
        let ambiente = try #require(manifesto["ambiente"] as? [String: Any])
        let pacotes = try #require(ambiente["pacotes"] as? [String: Any])
        #expect(pacotes["numpy"] as? String == "2.4.6")
        #expect(pacotes["librosa"] as? String == "0.11.0")
        #expect(ambiente["libsoxr"] as? String == "0.1.3-14-ga66f3ee")
        let pesos = try #require(manifesto["pesos_ggml"] as? [String: Any])
        #expect(pesos["sha256"] as? String == "72b17c42d308982ddb5069bc3bf48b81a5aac4cb6516e4366c0fa7cef6df0064")
        #expect(pesos["confere_com_o_esperado"] as? Bool == true)
        let naoDeterminismo = manifesto["nao_determinismo"] as? [String: Any]
        #expect((naoDeterminismo?["arquivos"] as? [String: Any])?.isEmpty ?? true, "arquivos que mudaram entre duas execuções do Python")
    }
}

@Suite("Referências locais (músicas reais)", .enabled(if: Referencias.locaisDisponiveis, "sem .stems/referencias nesta máquina"))
struct ReferenciasLocaisTests {
    @Test("o manifesto local lista os arquivos das músicas reais e o hash confere")
    func manifestoLocal() throws {
        let arquivos = try #require(Referencias.manifesto(local: true)["arquivos"] as? [String: [String: Any]])
        #expect(arquivos.count > 100)
        let amostra = arquivos.filter { $0.key.hasSuffix("analise.json") }
        #expect(amostra.count >= 2)  // Guess e Hot & Sexy
        for (relativo, entrada) in amostra {
            let dados = try Data(contentsOf: Referencias.local(relativo))
            #expect(SHA256.hash(data: dados).map { String(format: "%02x", $0) }.joined() == entrada["sha256"] as? String, "\(relativo)")
        }
    }
}
