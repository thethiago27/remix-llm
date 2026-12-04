import RemixCore
import SwiftUI

enum JanelaSkills { static let id = "skills" }

/// Ajuda ▸ Skills (tarefa 40.6): as skills de produção do bundle, só para leitura. O corpo vai por título, cada regra com a marca de evidência; as
/// referências por caminho; e as fontes citadas com a situação de cada uma em FONTES.md. O link de um achado do lint abre a skill no título
/// dele. A leitura fica na `FichaDaSkill` (com teste); aqui só se desenha.
struct SkillsView: View {
    @Environment(EstudioStore.self) private var estudio
    @State private var carga = Result { try CatalogoDeSkills.carregarDoBundle() }
    @State private var escolhida: String?

    var body: some View {
        switch carga {
        case .failure(let erro):
            ContentUnavailableView("Skills indisponíveis", systemImage: "exclamationmark.triangle", description: Text(Pipeline.descrever(erro)))
        case .success(let catalogo):
            NavigationSplitView {
                List(selection: $escolhida) {
                    Section("Bundle \(catalogo.versaoDoBundle)") {
                        ForEach(catalogo.skills) { skill in Text(skill.id).tag(skill.id) }
                    }
                    if !catalogo.foraDoCatalogo.isEmpty {
                        Section("Fora do catálogo") {
                            ForEach(catalogo.foraDoCatalogo, id: \.nome) { fora in
                                Text(fora.mensagem).font(Tema.legenda).foregroundStyle(.orange)
                            }
                        }
                    }
                }
                .navigationSplitViewColumnWidth(min: 200, ideal: 240)
            } detail: {
                if let skill = catalogo.skills.first(where: { $0.id == escolhida }) {
                    FichaView(ficha: FichaDaSkill(skill, fontes: catalogo.fontes),
                              ancora: estudio.skillEmFoco?.nome == skill.id ? estudio.skillEmFoco?.ancora : nil)
                        .id(skill.id)
                } else {
                    ContentUnavailableView("Escolha uma skill", systemImage: "book.closed")
                }
            }
            .onAppear { focar(catalogo) }
            .onChange(of: estudio.skillEmFoco) { focar(catalogo) }
        }
    }

    private func focar(_ catalogo: CatalogoDeSkills) {
        if let nome = estudio.skillEmFoco?.nome, catalogo.skills.contains(where: { $0.id == nome }) {
            escolhida = nome
        } else if escolhida == nil {
            escolhida = catalogo.skills.first?.id
        }
    }
}

private struct FichaView: View {
    let ficha: FichaDaSkill
    let ancora: String?

    var body: some View {
        ScrollViewReader { leitor in
            ScrollView {
                VStack(alignment: .leading, spacing: Tema.espacoPequeno) {
                    cabecalho
                    ForEach(Array(ficha.blocos.enumerated()), id: \.offset) { _, bloco in
                        if bloco.nivel > 0 {
                            Text(bloco.titulo)
                                .font(bloco.nivel <= 1 ? Tema.titulo : bloco.nivel == 2 ? Tema.secao : .subheadline.weight(.semibold))
                                .padding(.top, bloco.nivel <= 2 ? Tema.espacoPequeno : 0)
                                .background(bloco.ancora == ancora ? Color.accentColor.opacity(0.15) : .clear)
                                .id(bloco.ancora)
                        }
                        ForEach(Array(bloco.linhas.enumerated()), id: \.offset) { _, linha in LinhaDaFichaView(linha: linha) }
                    }
                    if !ficha.referencias.isEmpty {
                        Text("Referências").font(Tema.secao).padding(.top, Tema.espacoPequeno)
                        ForEach(ficha.referencias, id: \.caminho) { referencia in
                            DisclosureGroup(referencia.caminho) {
                                VStack(alignment: .leading, spacing: 2) {
                                    if referencia.caminho.hasSuffix(".md") {
                                        ForEach(Array(referencia.linhas.enumerated()), id: \.offset) { _, linha in LinhaDaFichaView(linha: linha) }
                                    } else {
                                        Text(referencia.linhas.map(\.texto).joined(separator: "\n")).font(.callout.monospaced())
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                    Text("Fontes citadas").font(Tema.secao).padding(.top, Tema.espacoPequeno)
                    ForEach(ficha.fontes) { fonte in
                        VStack(alignment: .leading, spacing: 1) {
                            HStack {
                                Text(fonte.id).monospaced()
                                Text(fonte.situacao.rawValue).foregroundStyle(fonte.situacao == .conferida ? Color.green : .orange)
                            }
                            .font(.callout)
                            Text(fonte.referencia).font(Tema.legenda).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(Tema.margem)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            }
            .onAppear { if let ancora { leitor.scrollTo(ancora, anchor: .top) } }
            .onChange(of: ancora) { if let ancora { leitor.scrollTo(ancora, anchor: .top) } }
        }
    }

    private var cabecalho: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(ficha.skill.id).font(Tema.titulo)
            Text("versão \(ficha.skill.versao) · hash \(ficha.skill.sha256.prefix(12)) · \(contagem)").font(Tema.legenda).foregroundStyle(.secondary)
            Text(ficha.skill.descricao)
        }
    }

    /// As marcas por nível de evidência ("12 marcas: 3 validado, 9 heurística").
    private var contagem: String {
        let porNivel = Dictionary(grouping: ficha.marcas, by: \.nivel).sorted { $0.key < $1.key }.map { "\($0.value.count) \($0.key)" }
        return "\(ficha.marcas.count) marcas: " + porNivel.joined(separator: ", ")
    }
}

/// Uma linha da skill; a de regra mostra a marca de evidência embaixo, com o nível em cor.
private struct LinhaDaFichaView: View {
    let linha: FichaDaSkill.Linha

    var body: some View {
        if let marca = linha.marca {
            VStack(alignment: .leading, spacing: 1) {
                Text(linha.texto)
                Text(rotulo(marca)).font(Tema.legenda).foregroundStyle(cor(marca.nivel))
            }
        } else if !linha.texto.isEmpty {
            Text(linha.texto)
        }
    }

    private func rotulo(_ marca: MarcaDeEvidencia) -> String {
        var partes = [marca.nivel]
        if let transferencia = marca.transferencia { partes.append(transferencia) }
        if !marca.fontes.isEmpty { partes.append(marca.fontes.joined(separator: ", ")) }
        if !marca.limiares.isEmpty { partes.append("calibrável: " + marca.limiares.joined(separator: ", ")) }
        return partes.joined(separator: " · ")
    }

    private func cor(_ nivel: String) -> Color {
        switch nivel {
        case "validado", "formalizado": .green
        case "manual": .blue
        default: .secondary
        }
    }
}
