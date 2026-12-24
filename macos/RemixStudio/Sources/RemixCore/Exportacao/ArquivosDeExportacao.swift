import Darwin
import Foundation

/// Cada arquivo só substitui o destino depois da cópia e da escrita opcional das tags.
package enum ArquivosDeExportacao {
    package static func copiar(_ origem: URL, para destino: URL) throws {
        try copiar(origem, para: destino) { _ in }
    }

    static func copiar<T>(_ origem: URL, para destino: URL, preparar: (URL) throws -> T) throws -> T {
        // Dois caminhos podem apontar para o mesmo arquivo, inclusive por links ou diferenças de caixa.
        var fonte = stat(), alvo = stat()
        if stat(origem.path(percentEncoded: false), &fonte) == 0, stat(destino.path(percentEncoded: false), &alvo) == 0,
           fonte.st_dev == alvo.st_dev, fonte.st_ino == alvo.st_ino {
            throw ErroDePersistencia.gravacao(arquivo: destino.lastPathComponent,
                                               motivo: "O destino é o próprio arquivo do render. Escolha outro nome ou pasta.")
        }
        return try RepositorioDeProjetosEmDisco.substituir(destino) { temporario in
            try FileManager.default.copyItem(at: origem.resolvingSymlinksInPath(), to: temporario)
            return try preparar(temporario)
        }
    }
}
