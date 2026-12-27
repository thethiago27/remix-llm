import RemixCore
import SwiftUI

/// O seletor de quem monta o set: Automático, Gemini v2 (com modelo e raciocínio), Meta, Claude Code e Codex (com o
/// modelo e o esforço, os mesmos dos Ajustes).
struct PlanejadorDoSetView: View {
    @Environment(AutoMixStore.self) private var store
    @Environment(ChavesDosProvedores.self) private var chaves
    @State private var temChave = true
    @State private var temChaveMeta = true
    @State private var outroModelo = ""

    var body: some View {
        @Bindable var store = store
        @Bindable var estudio = store.estudio
        let ajustes = estudio.ajustesDaQualidade
        Picker("Planejador", selection: $store.planejador) {
            ForEach(PlanejadorDoSet.allCases, id: \.self) { Text($0.rotulo).tag($0) }
        }
        .task(id: store.planejador) {
            // o Keychain só é lido quando o usuário escolhe o provedor correspondente
            if store.planejador == .geminiV2 { temChave = chaves.gemini.temChave() }
            if store.planejador == .meta { temChaveMeta = chaves.meta.temChave() }
            // o `claude` só é consultado (versão e login, sem gastar a cota) quando o usuário escolhe o Claude
            if store.planejador == .claudeCode, store.estudio.situacaoDoClaude == nil { await store.estudio.verificarOClaude() }
            if store.planejador == .codex, store.estudio.situacaoDoCodex == nil { await store.estudio.verificarOCodex() }
        }
        Group {
            switch store.planejador {
            case .automatico:
                Text("Usa o Gemini v2 quando há chave em Ajustes ▸ Gemini, senão a Meta quando há chave dela; sem nenhuma, fica o set das regras.")
            case .geminiV2:
                Text("Gemini v2: parte do set das regras e refaz ordem, transições, cues, efeitos e loops com as ferramentas de DJ, dentro do "
                     + "orçamento de Ajustes ▸ Qualidade.")
            case .meta:
                Text("Meta Model API (stateless): \(CatalogoMeta.buscar(ajustes.modeloMeta)?.nome ?? ajustes.modeloMeta) "
                     + "(\(ajustes.esforcoMeta?.rawValue ?? "padrão")). Troque em Ajustes ▸ Meta.")
            case .claudeCode:
                Text("Claude pelo seu Claude Code (assinatura), sem áudio. O modelo e o esforço são os mesmos de Ajustes ▸ Qualidade e do Remix.")
            case .codex:
                Text("GPT pelo seu Codex (assinatura do ChatGPT), sem áudio. O modelo e o esforço são os mesmos de Ajustes ▸ Qualidade e do Remix.")
            }
        }
        .font(Tema.legenda).foregroundStyle(.secondary)
        if store.planejador == .geminiV2 {
            if !temChave { Aviso(texto: ErroGemini.mensagemSemChave, simbolo: "key.slash") }
            modelo
            nivel
        }
        if store.planejador == .meta, !temChaveMeta {
            Aviso(texto: ErroMeta.mensagemSemChave, simbolo: "key.slash")
        }
        if store.planejador == .claudeCode {
            if let situacao = store.estudio.situacaoDoClaude, !situacao.pronto {
                Aviso(texto: situacao.avisoDeCobranca ?? situacao.linhaDoLogin)
            }
            SeletorDoModeloClaude(modelo: $estudio.ajustesDaQualidade.modeloClaude, esforco: $estudio.ajustesDaQualidade.esforcoClaude)
            if !ajustes.claudeNoSetConfirmado {
                Text(AutoMixStore.avisoDoClaude).font(Tema.legenda)
                Button("Usar o Claude") { store.confirmarAvisoDoClaude() }
            }
        }
        if store.planejador == .codex {
            if let situacao = store.estudio.situacaoDoCodex, !situacao.pronto {
                Aviso(texto: situacao.linhaDoLogin)
            }
            SeletorDoModeloCodex(modelo: $estudio.ajustesDaQualidade.modeloCodex, esforco: $estudio.ajustesDaQualidade.esforcoCodex)
            if !ajustes.codexNoSetConfirmado {
                Text(AutoMixStore.avisoDoCodex).font(Tema.legenda)
                Button("Usar o GPT") { store.confirmarAvisoDoCodex() }
            }
        }
    }

    private var modeloEscolhido: ModeloGemini? { CatalogoGemini.buscar(store.modeloGemini ?? CatalogoGemini.idPadrao) }

    @ViewBuilder private var modelo: some View {
        Picker("Modelo", selection: Binding(
            get: { modeloEscolhido == nil ? "outro" : (store.modeloGemini ?? CatalogoGemini.idPadrao) },
            set: { novo in
                store.modeloGemini = novo == "outro" ? (outroModelo.isEmpty ? "gemini-" : outroModelo) : novo
                if let m = CatalogoGemini.buscar(novo), let n = store.nivelGemini, !m.aceita(n) { store.nivelGemini = nil }
            })) {
            ForEach(CatalogoGemini.modelos) { Text($0.nome).tag($0.id) }
            Text("Outro ID gemini-…").tag("outro")
        }
        if modeloEscolhido == nil {
            TextField("ID do modelo (gemini-…)", text: Binding(get: { store.modeloGemini ?? "" },
                                                            set: { outroModelo = $0; store.modeloGemini = $0 }))
        } else if let descricao = modeloEscolhido?.descricao {
            Ajuda(descricao)
        }
    }

    @ViewBuilder private var nivel: some View {
        @Bindable var store = store
        Picker("Raciocínio", selection: $store.nivelGemini) {
            Text("Padrão do modelo").tag(NivelDeRaciocinio?.none)
            ForEach(modeloEscolhido?.niveisOferecidos ?? NivelDeRaciocinio.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
        }
    }
}
