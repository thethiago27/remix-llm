import RemixCore
import SwiftUI

/// A barra de status do editor (Requisitos 1.9 e 1.10): a validação do plano, as edições não salvas, a prévia em preparo e o erro do último
/// gesto. O job do motor aparece ao lado do transporte, como no resto do app.
struct BarraDeStatusView: View {
    @Environment(EstudioStore.self) private var estudio
    let editor: EditorDoRemix

    var body: some View {
        HStack(spacing: Tema.espaco) {
            validacao
            edicoes
            Spacer(minLength: Tema.espaco)
            if let preparando = editor.preparando {
                ProgressView().controlSize(.mini)
                Text(preparando).foregroundStyle(.secondary)
                Button("Cancelar") { editor.cancelarPrevia() }.controlSize(.small)
            } else if let andamento {
                ProgressView().controlSize(.mini)
                Text(andamento.texto).foregroundStyle(.secondary).help(andamento.ajuda)
            } else if case .falhou(let motivo) = editor.aoVivo.estado {
                Label("Sem escuta ao vivo", systemImage: "exclamationmark.triangle").foregroundStyle(Tema.atencao).help(motivo)
            } else if editor.escutaAtrasada {
                Text("A escuta é de antes das últimas edições").foregroundStyle(.secondary)
                    .help("Ouvir seção (⌥⌘P) toca a seção com as edições; Renderizar (⇧⌘R) refaz o remix inteiro")
            }
        }
        .font(Tema.legenda)
        .lineLimit(1)
        .padding(.horizontal, Tema.espaco)
        .frame(height: 28)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    /// O que a escuta ao vivo está fazendo em segundo plano.
    private var andamento: (texto: String, ajuda: String)? {
        switch editor.aoVivo.estado {
        case .preparando: ("Preparando a escuta ao vivo…", "Quando ficar pronta, as edições soam na hora, sem renderizar")
        case .refazendo: ("Refazendo o que mudou…", "A escuta continua com o som de antes nessa parte até o novo chegar")
        case .masterizando: ("Masterizando em segundo plano…", "As edições já estão soando; falta o acabamento do som final")
        case .parada, .pronta, .falhou: nil
        }
    }

    /// "edições não salvas" com o "Salvar versão", ou a oferta "Restaurar edições" / "Descartar", e o erro do último gesto (Requisitos 17.1,
    /// 17.2 e 17.7).
    @ViewBuilder private var edicoes: some View {
        if editor.guarda.oferecendo {
            Divider().frame(height: 14)
            Label("Há edições guardadas de antes", systemImage: "doc.on.clipboard").foregroundStyle(Tema.atencao)
            Button("Restaurar edições") { editor.restaurarEdicoes() }
                .controlSize(.small)
                .disabled(estudio.ocupado)
                .help("Põe de volta as edições guardadas em editor/rascunho.json (⌘Z desfaz)")
            Button("Descartar") { editor.descartarEdicoes() }
                .controlSize(.small)
                .help("Apaga as edições guardadas")
        } else if editor.naoSalvas && editor.pronto {
            Divider().frame(height: 14)
            Label("Edições não salvas", systemImage: "pencil.circle.fill").foregroundStyle(.secondary)
            Button("Salvar versão") { Task { await editor.salvarVersao() } }
                .controlSize(.small)
                .disabled(!editor.podeSalvar)
                .help("Guarda o plano como uma versão nova do projeto (⌘S)")
        }
        if let mensagem = editor.mensagem ?? editor.escuta.erro {
            Label(mensagem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Tema.erro).help(mensagem)
        } else if let ajuste = editor.ajustes.first {
            Label(ajuste, systemImage: "info.circle").foregroundStyle(Tema.atencao).help(editor.ajustes.joined(separator: "\n"))
        }
    }

    @ViewBuilder private var validacao: some View {
        switch editor.verificacao {
        case .jsonInvalido(let mensagem, _, _)?:
            Label(mensagem, systemImage: "xmark.octagon.fill").foregroundStyle(Tema.erro).help(mensagem)
        case .reprovado(let erros)?:
            Label(erros.count == 1 ? "1 erro no plano: \(erros[0])" : "\(erros.count) erros no plano: \(erros.first ?? "")",
                  systemImage: "xmark.circle.fill")
                .foregroundStyle(Tema.erro)
                .help(erros.joined(separator: "\n"))
        case .aprovado(_, let avisos)?:
            Label(avisos.isEmpty ? "Plano válido" : avisos.count == 1 ? "Plano válido, com 1 aviso" : "Plano válido, com \(avisos.count) avisos",
                  systemImage: "checkmark.circle.fill")
                .foregroundStyle(.secondary)
                .help(avisos.joined(separator: "\n"))
        case nil:
            if let erro = editor.documento.erro {
                Label(erro, systemImage: "xmark.octagon.fill").foregroundStyle(Tema.erro).help(erro)
            } else {
                Text("Sem análise: rode Etapas ▸ Só analisar para conferir o plano").foregroundStyle(.secondary)
            }
        }
    }
}
