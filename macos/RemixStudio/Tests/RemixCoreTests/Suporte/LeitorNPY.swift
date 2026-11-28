// Cópia de Tests/RemixMotorTests/Suporte/LeitorNPY.swift (os dois alvos de teste não compartilham código).
import Foundation

/// Leitor de `.npy` (formato do NumPy) para as fixtures: cabeçalho versões 1 a 3, `<f4`, `<f8`, `<i4`, `<i8` e `|b1`, em ordem C.
struct ArrayNPY {
    enum Tipo: String { case f4 = "<f4", f8 = "<f8", i4 = "<i4", i8 = "<i8", b1 = "|b1"
        var bytes: Int { switch self { case .f4, .i4: 4; case .f8, .i8: 8; case .b1: 1 } }
    }
    enum Erro: Error, CustomStringConvertible {
        case invalido(String)
        var description: String { if case .invalido(let m) = self { m } else { "" } }
    }

    let tipo: Tipo
    let forma: [Int]
    private let dados: Data

    var total: Int { forma.reduce(1, *) }

    init(url: URL) throws {
        let arquivo = try Data(contentsOf: url)
        let bytes = [UInt8](arquivo)
        guard bytes.count > 10, bytes[0] == 0x93, Array(bytes[1...5]) == Array("NUMPY".utf8) else { throw Erro.invalido("\(url.lastPathComponent): sem a assinatura do NumPy") }
        let maior = bytes[6]
        let tamanhoDoCabecalho: Int
        let inicioDoCabecalho: Int
        switch maior {
        case 1: tamanhoDoCabecalho = Int(bytes[8]) | Int(bytes[9]) << 8; inicioDoCabecalho = 10
        case 2, 3: tamanhoDoCabecalho = Int(bytes[8]) | Int(bytes[9]) << 8 | Int(bytes[10]) << 16 | Int(bytes[11]) << 24; inicioDoCabecalho = 12
        default: throw Erro.invalido("\(url.lastPathComponent): versão \(maior) do formato não suportada")
        }
        guard bytes.count >= inicioDoCabecalho + tamanhoDoCabecalho else { throw Erro.invalido("\(url.lastPathComponent): cabeçalho truncado") }
        let cabecalho = String(decoding: bytes[inicioDoCabecalho..<(inicioDoCabecalho + tamanhoDoCabecalho)], as: UTF8.self)

        guard let descr = Self.valor(de: "descr", em: cabecalho), let tipo = Tipo(rawValue: descr) else {
            throw Erro.invalido("\(url.lastPathComponent): descr não suportado em \(cabecalho)")
        }
        guard Self.valor(de: "fortran_order", em: cabecalho) == "False" else { throw Erro.invalido("\(url.lastPathComponent): só ordem C") }
        guard let forma = Self.forma(em: cabecalho) else { throw Erro.invalido("\(url.lastPathComponent): shape ilegível em \(cabecalho)") }
        self.tipo = tipo
        self.forma = forma
        let corpo = arquivo.subdata(in: (inicioDoCabecalho + tamanhoDoCabecalho)..<arquivo.count)
        guard corpo.count == forma.reduce(1, *) * tipo.bytes else {
            throw Erro.invalido("\(url.lastPathComponent): \(corpo.count) bytes de dados para forma \(forma) e tipo \(tipo.rawValue)")
        }
        self.dados = corpo
    }

    func comoDouble() -> [Double] {
        switch tipo {
        case .f8: return carregar(Double.self)
        case .f4: return carregar(Float.self).map(Double.init)
        case .i4: return carregar(Int32.self).map(Double.init)
        case .i8: return carregar(Int64.self).map(Double.init)
        case .b1: return dados.map { $0 == 0 ? 0 : 1 }
        }
    }
    func comoFloat() -> [Float] { tipo == .f4 ? carregar(Float.self) : comoDouble().map(Float.init) }
    func comoInt64() -> [Int64] {
        switch tipo {
        case .i8: return carregar(Int64.self)
        case .i4: return carregar(Int32.self).map(Int64.init)
        case .b1: return dados.map { Int64($0) }
        default: return comoDouble().map { Int64($0) }
        }
    }
    func comoBool() -> [Bool] { dados.map { $0 != 0 } }
    /// Bits exatos dos Double (para comparar sem tolerância).
    func bitsDeDouble() -> [UInt64] { carregar(UInt64.self) }

    private func carregar<T>(_ tipo: T.Type) -> [T] {
        dados.withUnsafeBytes { bruto in
            Array(UnsafeBufferPointer(start: bruto.baseAddress!.assumingMemoryBound(to: T.self), count: dados.count / MemoryLayout<T>.size))
        }
    }

    private static func valor(de chave: String, em cabecalho: String) -> String? {
        guard let achado = cabecalho.range(of: "'\(chave)':") else { return nil }
        var resto = cabecalho[achado.upperBound...].drop { $0 == " " }
        if resto.first == "'" {
            resto = resto.dropFirst()
            return String(resto.prefix { $0 != "'" })
        }
        return String(resto.prefix { $0 != "," && $0 != "}" })
    }

    private static func forma(em cabecalho: String) -> [Int]? {
        guard let abre = cabecalho.range(of: "'shape':"), let parenteses = cabecalho[abre.upperBound...].firstIndex(of: "(") else { return nil }
        let depois = cabecalho[cabecalho.index(after: parenteses)...]
        guard let fecha = depois.firstIndex(of: ")") else { return nil }
        return depois[..<fecha].split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
    }
}
