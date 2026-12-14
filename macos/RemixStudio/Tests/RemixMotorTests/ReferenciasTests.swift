import CryptoKit
import Foundation
import Testing

@Suite("Referências versionadas (fixtures)")
struct ReferenciasTests {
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
        #expect(lidos > 0)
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
        #expect(arquivos > 0)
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

    @Test("o manifesto registra os pesos ggml com o hash esperado")
    func pesos() throws {
        let pesos = try #require(try Referencias.manifesto()["pesos_ggml"] as? [String: Any])
        #expect(pesos["sha256"] as? String == "72b17c42d308982ddb5069bc3bf48b81a5aac4cb6516e4366c0fa7cef6df0064")
        #expect(pesos["confere_com_o_esperado"] as? Bool == true)
    }
}

