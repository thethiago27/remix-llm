import SwiftUI

/// A janela principal. As telas do app (projetos, planejamento, render) entram nas próximas fases; por ora só abre o teste A/B.
struct RaizView: View {
    @Environment(\.openWindow) private var abrirJanela

    var body: some View {
        VStack(spacing: Tema.espaco) {
            Image(systemName: "waveform")
                .font(.system(size: 44))
                .foregroundStyle(.tint)
            Text("Remix Studio").font(Tema.titulo)
            Text("Motor nativo, interface em construção.").foregroundStyle(.secondary)
            Button("Teste A/B…") { abrirJanela(id: JanelaAB.id) }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
        }
        .padding(Tema.margem * 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            // `swift run RemixStudio --abrir-ab` já abre o teste A/B (atalho de desenvolvimento)
            if CommandLine.arguments.contains("--abrir-ab") { abrirJanela(id: JanelaAB.id) }
        }
    }
}

struct AjustesView: View {
    var body: some View {
        Form {
            Text("Os ajustes (Gemini, pastas, pesos) chegam nas fases seguintes.")
                .foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
        .frame(width: 420, height: 160)
    }
}
