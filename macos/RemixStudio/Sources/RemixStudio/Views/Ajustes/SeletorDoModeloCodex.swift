import RemixCore
import SwiftUI

/// O modelo e o esforço do planejador GPT, em Ajustes ▸ Qualidade, no Preparo do remix e em Montar Set: um modelo da lista ou um ID `gpt-…`
/// digitado.
struct SeletorDoModeloCodex: View {
    @Binding var modelo: ModeloDoCodex
    @Binding var esforco: EsforcoDoCodex
    /// O ID em edição; nulo quando o modelo vem da lista. Só um ID válido chega ao ajuste.
    @State private var digitado: String?

    private static let outro = "outro"
    private var usaID: Bool { digitado != nil || !modelo.estaNoCatalogo }
    private var texto: String { digitado ?? modelo.rawValue }

    private static func ler(_ texto: String) -> ModeloDoCodex? {
        ModeloDoCodex(rawValue: texto.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    var body: some View {
        Picker("Modelo", selection: Binding(
            get: { usaID ? Self.outro : modelo.rawValue },
            set: { novo in
                if novo == Self.outro {
                    digitado = modelo.estaNoCatalogo ? ModeloDoCodex.prefixoDoID : modelo.rawValue
                } else if let m = ModeloDoCodex(rawValue: novo) {
                    digitado = nil
                    modelo = m
                }
            })) {
            ForEach(ModeloDoCodex.versoes, id: \.self) { Text($0.rotulo).tag($0.rawValue) }
            Divider()
            Text("Outro ID gpt-…").tag(Self.outro)
        }
        if usaID {
            TextField("ID do modelo", text: Binding(get: { texto }, set: { novo in
                digitado = novo
                if let m = Self.ler(novo) { modelo = m }
            }), prompt: Text("gpt-…"))
            if Self.ler(texto) == nil {
                Ajuda("Digite o ID completo, como gpt-6.3-astra. Até lá, vale \(modelo.rotulo).")
            }
        }
        Picker("Esforço", selection: $esforco) {
            ForEach(EsforcoDoCodex.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
    }
}
