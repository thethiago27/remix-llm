import Foundation
import RemixMotor
import Testing

struct ErroDeDiagnostico: Error, CustomStringConvertible {
    let status: RMStatus
    let mensagem: String
    var description: String { "RMStatus \(status.rawValue): \(mensagem)" }
}

/// Texto de um `RMTexto*` e liberação do handle.
func consumir(_ texto: OpaquePointer?) -> String {
    guard let texto else { return "" }
    defer { rm_texto_destruir(texto) }
    return String(cString: rm_texto_utf8(texto))
}

/// Chama `rm_diagnostico` e devolve o JSON de saída. Doubles viajam como texto de ida e volta (descrição mais curta que reconstrói o valor).
@discardableResult
func diagnosticar(_ primitiva: String, _ parametros: String = "{}", entrada: OpaquePointer? = nil) throws -> [String: Any] {
    var saida: OpaquePointer?
    var erro: OpaquePointer?
    let status = rm_diagnostico(nil, primitiva, parametros, entrada, &saida, nil, &erro)
    let texto = consumir(saida)
    let mensagem = consumir(erro)
    guard status == RM_OK else { throw ErroDeDiagnostico(status: status, mensagem: mensagem) }
    // Não use JSONSerialization: a Foundation perde precisão em alguns doubles de 17 dígitos (1 ulp em ~2% deles).
    // O JSONDecoder lê cada número com Double(String), exato.
    let arvore = try JSONDecoder().decode(JSONExato.self, from: Data(texto.utf8))
    return arvore.comoAny as? [String: Any] ?? [:]
}

/// JSON com números exatos: números integrais viram `Int` (menos -0.0) e o resto vira `Double`, sem passar por NSNumber.
enum JSONExato: Decodable {
    case nulo, booleano(Bool), inteiro(Int), real(Double), texto(String), lista([JSONExato]), objeto([String: JSONExato])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .nulo }
        else if let v = try? c.decode(Bool.self) { self = .booleano(v) }
        else if let v = try? c.decode(Double.self) {  // Double primeiro: lê "-0.0" sem perder o sinal
            if v == v.rounded(), abs(v) < 9e15, !(v == 0 && v.sign == .minus) { self = .inteiro(Int(v)) } else { self = .real(v) }
        }
        else if let v = try? c.decode(String.self) { self = .texto(v) }
        else if let v = try? c.decode([JSONExato].self) { self = .lista(v) }
        else { self = .objeto(try c.decode([String: JSONExato].self)) }
    }

    var comoAny: Any {
        switch self {
        case .nulo: NSNull()
        case .booleano(let v): v
        case .inteiro(let v): v
        case .real(let v): v
        case .texto(let v): v
        case .lista(let v): v.map(\.comoAny)
        case .objeto(let v): v.mapValues(\.comoAny)
        }
    }
}

func numero(_ x: Any?) -> Double {
    if let d = x as? Double { return d }
    if let i = x as? Int { return Double(i) }
    return (x as! NSNumber).doubleValue
}
func inteiro(_ x: Any?) -> Int { (x as? Int) ?? Int(numero(x)) }

func listaJSON(_ valores: [Double]) -> String { "[" + valores.map { "\($0)" }.joined(separator: ",") + "]" }
func valor(_ saida: [String: Any]) -> Double { numero(saida["valor"]) }
func valores(_ saida: [String: Any], _ chave: String = "valores") -> [Double] { (saida[chave] as! [Any]).map(numero) }

/// Lê um arquivo JSON da pasta de referências com números exatos (ver `JSONExato`).
func lerJSONExato(_ url: URL) throws -> Any {
    try JSONDecoder().decode(JSONExato.self, from: Data(contentsOf: url)).comoAny
}

/// Maior diferença absoluta dividida pelo maior valor absoluto da referência (o "erro relativo máximo" dos filtros).
func erroRelativoMaximo(_ obtido: [Double], _ referencia: [Double]) -> Double {
    precondition(obtido.count == referencia.count, "tamanhos diferentes: \(obtido.count) e \(referencia.count)")
    let escala = max(referencia.map(abs).max() ?? 0, 1e-300)
    return zip(obtido, referencia).map { abs($0 - $1) }.max().map { $0 / escala } ?? 0
}

/// Chama `rm_diagnostico` e devolve o status bruto (para os testes que esperam erro).
func rm_diagnostico_para_teste(_ primitiva: String, _ parametros: String, _ erro: UnsafeMutablePointer<OpaquePointer?>) -> Int32 {
    Int32(rm_diagnostico(nil, primitiva, parametros, nil, nil, nil, erro).rawValue)
}

func toleranciaDefinitiva(_ primitiva: String) throws -> Double { try Referencias.toleranciaDefinitiva(primitiva) }

/// Chama `rm_diagnostico` e devolve o áudio de saída (canal a canal, como arrays de Float).
func diagnosticarAudio(_ primitiva: String, _ parametros: String = "{}") throws -> [[Float]] {
    var saida: OpaquePointer?
    var erro: OpaquePointer?
    let status = rm_diagnostico(nil, primitiva, parametros, nil, nil, &saida, &erro)
    let mensagem = consumir(erro)
    guard status == RM_OK, let saida else { throw ErroDeDiagnostico(status: status, mensagem: mensagem) }
    defer { rm_audio_destruir(saida) }
    let n = Int(rm_audio_amostras(saida))
    return (0..<Int(rm_audio_canais(saida))).map { c in Array(UnsafeBufferPointer(start: rm_audio_canal(saida, Int32(c)), count: n)) }
}

/// Um pacote de arrays float32 achatados (`_empacotar` da captura) e o índice que o manifesto guarda em `extra.indice`.
struct PacoteNPY {
    let dados: [Float]
    let indice: [(nome: String, forma: [Int], inicio: Int, amostras: Int)]
    init(_ relativo: String) throws {
        dados = try ArrayNPY(url: Referencias.versionada(relativo)).comoFloat()
        let arquivos = try #require(Referencias.manifesto()["arquivos"] as? [String: [String: Any]])
        let lista = try #require(arquivos[relativo]?["indice"] as? [[String: Any]])
        indice = lista.map { ($0["nome"] as! String, ($0["forma"] as! [Any]).map(inteiro), inteiro($0["inicio"]), inteiro($0["amostras"])) }
    }
    func fatia(_ nome: String) -> [Float]? {
        indice.first { $0.nome == nome }.map { Array(dados[$0.inicio..<($0.inicio + $0.amostras)]) }
    }
    func forma(_ nome: String) -> [Int]? { indice.first { $0.nome == nome }?.forma }
}
