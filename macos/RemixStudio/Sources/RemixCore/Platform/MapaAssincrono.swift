import Foundation

// O `map` com uma transformação assíncrona, em ordem e um item por vez (o motor é serial): para decodificar os stems que existem.

extension Array {
    func asyncMap<T>(_ transformar: (Element) async throws -> T) async rethrows -> [T] {
        var saida: [T] = []
        for item in self { saida.append(try await transformar(item)) }
        return saida
    }
}

extension Optional {
    func asyncMap<T>(_ transformar: (Wrapped) async throws -> T) async rethrows -> T? {
        switch self {
        case .some(let valor): try await transformar(valor)
        case .none: nil
        }
    }
}
