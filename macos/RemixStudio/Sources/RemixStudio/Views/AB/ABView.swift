import RemixCore
import SwiftUI

/// A janela do teste A/B: escolhe a fase pelo estado do controlador. Nada aqui chama o motor.
struct ABView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        let ab = store.ab
        VStack(spacing: 0) {
            if let mensagem = ab.mensagemDeErro {
                Label(mensagem, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .padding(Tema.espaco)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.orange.opacity(0.12))
            }
            switch ab.fase {
            case .inicio: ABInicioView()
            case .preparando: ABPreparandoView()
            case .ensaios: ABEnsaioView()
            case .completa: ABCompletaView()
            case .revelada: ABResumoView()
            }
        }
        .task { await ab.recarregarSessoes() }
    }
}

struct ABPreparandoView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        let progresso = store.ab.progresso
        VStack(spacing: Tema.espaco) {
            Spacer()
            ProgressView(value: progresso?.fracao ?? 0) {
                Text(progresso?.etapa ?? "Preparando").font(Tema.secao)
            }
            .frame(maxWidth: 360)
            Text("Recortando os trechos, medindo a loudness e igualando só com atenuação.")
                .font(Tema.legenda).foregroundStyle(.secondary)
            Button("Cancelar") { store.ab.cancelarPreparo() }
            Spacer()
        }
        .padding(Tema.margem)
        .frame(maxWidth: .infinity)
    }
}

struct ABCompletaView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        VStack(spacing: Tema.espaco) {
            Spacer()
            Image(systemName: "checkmark.circle.fill").font(.system(size: 44)).foregroundStyle(.green)
            Text("Todos os ensaios foram respondidos").font(Tema.titulo)
            Text("Os rótulos continuam escondidos. Ao revelar, nenhuma resposta nova é aceita.").foregroundStyle(.secondary)
            Button("Revelar e ver o resumo") { Task { await store.ab.revelar() } }
                .buttonStyle(.borderedProminent).controlSize(.large)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}
