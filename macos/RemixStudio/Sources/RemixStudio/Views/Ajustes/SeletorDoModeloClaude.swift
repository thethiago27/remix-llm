import RemixCore
import SwiftUI

/// O modelo e o esforço do planejador Claude Code, em Ajustes ▸ Qualidade, no Preparo do remix e em Montar Set: a versão mais recente de cada
/// família, uma versão fixa ou um ID `claude-…` digitado.
struct SeletorDoModeloClaude: View {
    @Binding var modelo: ModeloDoClaudeCode
    @Binding var esforco: EsforcoDoClaudeCode?
    /// O ID em edição; nulo quando o modelo vem da lista. Só um ID válido chega ao ajuste.
    @State private var digitado: String?

    private static let outro = "outro"
    private var usaID: Bool { digitado != nil || !modelo.estaNoCatalogo }
    private var texto: String { digitado ?? modelo.rawValue }

    var body: some View {
        Picker("Modelo", selection: Binding(
            get: { usaID ? Self.outro : modelo.rawValue },
            set: { novo in
                if novo == Self.outro {
                    digitado = modelo.estaNoCatalogo ? ModeloDoClaudeCode.prefixoDoID : modelo.rawValue
                } else if let m = ModeloDoClaudeCode(rawValue: novo) {
                    digitado = nil
                    modelo = m
                }
            })) {
            Section("Sempre a mais recente") {
                ForEach(ModeloDoClaudeCode.apelidos, id: \.self) { Text($0.rotulo).tag($0.rawValue) }
            }
            Section("Versão fixa") {
                ForEach(ModeloDoClaudeCode.versoes, id: \.self) { Text($0.rotulo).tag($0.rawValue) }
            }
            Divider()
            Text("Outro ID claude-…").tag(Self.outro)
        }
        if usaID {
            TextField("ID do modelo", text: Binding(get: { texto }, set: { novo in
                digitado = novo
                if let m = ModeloDoClaudeCode(rawValue: novo.trimmingCharacters(in: .whitespacesAndNewlines)) { modelo = m }
            }), prompt: Text("claude-…"))
            if ModeloDoClaudeCode(rawValue: texto.trimmingCharacters(in: .whitespacesAndNewlines)) == nil {
                Ajuda("Digite o ID completo, como claude-opus-5-6. Até lá, vale \(modelo.rotulo).")
            }
        }
        Picker("Esforço", selection: $esforco) {
            Text("Padrão do modelo").tag(EsforcoDoClaudeCode?.none)
            ForEach(EsforcoDoClaudeCode.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
        }
    }
}
