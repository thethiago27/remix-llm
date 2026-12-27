import Foundation

/// O tempo da geração: 480 pulsos por semínima, como o `arranjo.mid`, contados do começo da seção. Todo compasso é 4/4.
enum Pulso {
    static let seminima = 480
    static let passo = seminima / 4
    static let compasso = seminima * 4
}
