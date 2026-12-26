import RemixCore
import SwiftUI

/// Liga o `EditorDoRemix` à janela principal: cria o editor na primeira entrada no modo Editor, leva a ele o que muda no estúdio (o texto do plano,
/// a análise, os renders, o catálogo) e o solta quando o projeto muda. Fica na janela, e não na área do editor, para as edições e o desfazer
/// continuarem certos quando o usuário volta ao modo Remix.
struct LigacaoDoEditor: ViewModifier {
    @Environment(EstudioStore.self) private var estudio
    @Environment(AutoMixStore.self) private var autoMix
    @Environment(NavegacaoDoEstudio.self) private var navegacao
    /// O desfazer da janela, o mesmo do editor de JSON; os passos do editor entram nele (Requisito 9.1).
    @Environment(\.undoManager) private var undoManager

    func body(content: Content) -> some View {
        content
            .onChange(of: estudio.projeto?.id) {
                navegacao.editor?.desligar()
                navegacao.editor = nil
                if navegacao.noEditor { entrar() }
            }
            .onChange(of: navegacao.noEditor) { _, dentro in
                if dentro { entrar() } else { navegacao.editor?.sair() }
            }
            .onChange(of: undoManager) { _, novo in navegacao.editor?.undoManager = novo }
            .modifier(EstudioNoEditor())
    }

    private func entrar() {
        guard estudio.projeto != nil else { return }
        estudio.player.pausar()
        if navegacao.editor == nil {
            let editor = EditorDoRemix()
            let (estudio, autoMix) = (estudio, autoMix)
            editor.motorOcupado = { estudio.ocupado || autoMix.isBusy }
            navegacao.editor = editor
            editor.ligar(estudio: estudio, undoManager: undoManager)
            navegacao.inspetorAberto = true  // o chat e os campos da seção moram nele
        }
        navegacao.editor?.aoVivo.ligar()
        if estudio.sonsDoCatalogo == nil { Task { await estudio.carregarSonsDoCatalogo() } }
    }
}

/// O que muda no estúdio com um editor aberto.
private struct EstudioNoEditor: ViewModifier {
    @Environment(EstudioStore.self) private var estudio
    @Environment(AutoMixStore.self) private var autoMix
    @Environment(NavegacaoDoEstudio.self) private var navegacao

    func body(content: Content) -> some View {
        content
            .onChange(of: estudio.textoDoPlano) { _, texto in navegacao.editor?.textoDoEstudioMudou(texto) }
            .onChange(of: estudio.projeto?.versaoAtual) { navegacao.editor?.versaoDoEstudioMudou() }
            .onChange(of: estudio.projeto?.renders) { navegacao.editor?.rendersDoEstudioMudaram() }
            .onChange(of: estudio.analise) {
                navegacao.editor?.fecharMesa()
                navegacao.editor?.analiseMudou()
            }
            .onChange(of: estudio.stemsDisponiveis) { navegacao.editor?.analiseMudou() }
            .onChange(of: estudio.ocupado || autoMix.isBusy) { _, ocupado in
                guard let editor = navegacao.editor else { return }
                // o job precisa do motor e da memória que a mesa segura; quando ele acaba, a escuta ao vivo se acerta com o plano
                guard ocupado else { return editor.aoVivo.planoMudou() }
                editor.chat.cancelar()
                editor.fecharMesa()
            }
            .onChange(of: estudio.ultimaIndexacaoCatalogo) {
                if estudio.sonsDoCatalogo != nil { Task { await estudio.carregarSonsDoCatalogo() } }
            }
            .onChange(of: estudio.ajustesDaQualidade.timbres) {
                if estudio.sonsDoCatalogo != nil { Task { await estudio.carregarSonsDoCatalogo() } }
            }
            .onChange(of: estudio.sonsDoCatalogo?.retrato.assinatura) { navegacao.editor?.catalogoMudou() }
    }
}
