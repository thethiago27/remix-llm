import Foundation
internal import RemixMotor

extension MotorNativo {
    /// O catálogo de flags do motor (`rm_catalogo_de_flags`, desde a ABI 4), na ordem de registro. Não depende de um motor criado.
    public static func catalogoDeFlags() throws -> [FlagDoMotor] {
        var texto: OpaquePointer?
        var erro: OpaquePointer?
        let status = rm_catalogo_de_flags(&texto, &erro)
        let json = consumirTexto(texto)
        try verificar(status, erro: erro)
        struct Lido: Decodable { let flags: [FlagDoMotor] }
        do {
            return try JSONDecoder().decode(Lido.self, from: Data(json.utf8)).flags
        } catch {
            throw ErroDoMotor.interno("rm_catalogo_de_flags devolveu um catálogo inválido: \(error)")
        }
    }
}
