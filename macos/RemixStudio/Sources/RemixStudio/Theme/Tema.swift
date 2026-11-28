import SwiftUI

/// Medidas e estilos comuns. As cores são as do sistema (claro e escuro, acessibilidade) e só entram aqui quando o design as nomear.
enum Tema {
    static let margem: CGFloat = 20
    static let espaco: CGFloat = 12
    static let espacoPequeno: CGFloat = 6
    static let raio: CGFloat = 8

    static let titulo = Font.title2.weight(.semibold)
    static let secao = Font.headline
    static let legenda = Font.caption
    static let numero = Font.body.monospacedDigit()
}

/// Cartão com fundo do sistema, usado nos blocos das telas.
struct Cartao<Conteudo: View>: View {
    var titulo: String?
    @ViewBuilder var conteudo: () -> Conteudo

    var body: some View {
        VStack(alignment: .leading, spacing: Tema.espaco) {
            if let titulo { Text(titulo).font(Tema.secao) }
            conteudo()
        }
        .padding(Tema.margem * 0.8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: Tema.raio))
    }
}
