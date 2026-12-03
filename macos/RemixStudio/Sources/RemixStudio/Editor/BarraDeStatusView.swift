import RemixCore
import SwiftUI

/// A barra de status (Requisitos 1.9 e 1.10): o job que roda na fila, de qualquer origem, com etapa e porcentagem; Cancelar só para o job do
/// estúdio; a validação do texto do plano; o aviso de que o estúdio abriu um preview (R4-I1) e o Render de Referência.
struct BarraDeStatusView: View {
    @Environment(EstudioStore.self) private var estudio
    @AppStorage(TemaDoEditor.chave) private var tema = TemaDoEditor.sistema
    let editor: EditorDoRemix

    var body: some View {
        HStack(spacing: Tema.espaco) {
            job
            Divider().frame(height: 14)
            validacao
            edicoes
            Spacer(minLength: Tema.espaco)
            if let preview = editor.tocado?.render, editor.estudioAbriuPreview {
                Label("O estúdio tocou um preview (seções \(preview.secoes)): a cabeça de leitura fica fora do arranjo", systemImage: "eye.slash")
                    .foregroundStyle(.orange)
            }
            Text(editor.referencia.map { "Referência: \($0.render.job)" } ?? "Sem render de referência")
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
        .font(Tema.legenda)
        .lineLimit(1)
        .padding(.horizontal, Tema.espaco)
        .padding(.vertical, 5)
        .background(tema.elevado.map { AnyShapeStyle($0) } ?? AnyShapeStyle(Material.bar))
        .overlay(alignment: .top) { Divider() }
    }

    /// "edições não salvas" com o "Salvar versão", ou a oferta "Restaurar edições" / "Descartar", e o erro do último salvar (Requisitos 17.1,
    /// 17.2 e 17.7).
    @ViewBuilder private var edicoes: some View {
        if editor.guarda.oferecendo {
            Divider().frame(height: 14)
            Label("Há edições guardadas de antes", systemImage: "doc.on.clipboard").foregroundStyle(.orange)
            Button("Restaurar edições") { editor.restaurarEdicoes() }
                .controlSize(.small)
                .disabled(estudio.ocupado)
                .help("Põe de volta as edições guardadas em editor/rascunho.json (⌘Z desfaz)")
            Button("Descartar") { editor.descartarEdicoes() }
                .controlSize(.small)
                .help("Apaga as edições guardadas")
        } else if editor.naoSalvas && editor.pronto {
            Divider().frame(height: 14)
            Label("edições não salvas", systemImage: "pencil.circle.fill").foregroundStyle(.orange)
            Button("Salvar versão") { Task { await editor.salvarVersao() } }
                .controlSize(.small)
                .disabled(!editor.podeSalvar)
                .help("Grava uma versão edição com as flags da Saída (⌘S)")
        }
        if let mensagem = editor.mensagem {
            Label(mensagem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red).help(mensagem)
        }
    }

    @ViewBuilder private var job: some View {
        if let atual = estudio.fila.atual {
            HStack(spacing: Tema.espacoPequeno) {
                Circle().fill(Color.green).frame(width: 7, height: 7).accessibilityHidden(true)
                Text("\(Self.nome(atual.acao)) · \(atual.etapa.isEmpty ? "executando" : atual.etapa)")
                ProgressView(value: atual.progresso).frame(width: 70)
                Text("\(Int((atual.progresso * 100).rounded()))%").font(.caption.monospacedDigit())
            }
            .help(atual.etapa)
        } else if estudio.ocupado, let doEstudio = estudio.job {
            Text("Na fila: \(Self.nome(doEstudio.acao))")
        } else {
            Text("Nenhum job rodando").foregroundStyle(.secondary)
        }
        // Requisito 1.10: o Cancelar só aparece para o job do estúdio (o do editor chega na task 6)
        if estudio.ocupado {
            Button("Cancelar", role: .cancel) { estudio.cancelar() }
                .controlSize(.small)
                .help("Cancelar o job do estúdio (⌘.)")
        }
    }

    @ViewBuilder private var validacao: some View {
        if editor.documento.texto.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Text("Sem plano").foregroundStyle(.secondary)
        } else {
            switch editor.verificacao {
            case .jsonInvalido(let mensagem, _, _)?:
                Label(mensagem, systemImage: "xmark.octagon.fill").foregroundStyle(.red).help(mensagem)
            case .reprovado(let erros)?:
                Label(erros.count == 1 ? "1 erro no plano: \(erros[0])" : "\(erros.count) erros no plano: \(erros.first ?? "")",
                      systemImage: "xmark.circle.fill")
                    .foregroundStyle(.red)
                    .help(erros.joined(separator: "\n"))
            case .aprovado(_, let avisos)?:
                Label(avisos.isEmpty ? "Plano válido" : "Plano válido, com \(avisos.count) aviso(s)", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .help(avisos.joined(separator: "\n"))
            case nil:
                if let erro = editor.documento.erro {
                    Label(erro, systemImage: "xmark.octagon.fill").foregroundStyle(.red).help(erro)
                } else {
                    Text("Sem análise: a validação do plano vem depois de Só analisar").foregroundStyle(.secondary)
                }
            }
        }
    }

    private static func nome(_ acao: AcaoDoJob) -> String {
        switch acao {
        case .completo: "Gerar remix completo"
        case .analisar: "Só analisar"
        case .planejar: "Só planejar"
        case .renderizar: "Renderizar"
        case .separar: "Separar"
        case .musicaDeTeste: "Música de teste"
        case .prepararAB: "Preparar A/B"
        }
    }
}
