import Foundation

/// Roda um trabalho síncrono de disco fora da thread principal e devolve o resultado a quem espera: a cópia dos stems, as exclusões, a
/// leitura dos caches, da Letra Colada e dos arquivos de um render, as cópias da exportação. A tela continua respondendo enquanto ele roda.
@concurrent
func foraDaTela<Resultado: Sendable>(_ trabalho: @Sendable () throws -> Resultado) async rethrows -> Resultado {
    try trabalho()
}
