import RemixCore
import SwiftUI

/// A grade de passos da seção escolhida (E3, Requisito 4): kick, clap, hat e perc, que tocam no bus `bateria`. O clique só edita o texto do
/// plano; "Salvar versão" grava e "Ouvir seção" (task 6) renderiza. A conta mora na `GradeDePassos` (RemixCore, com teste).
struct GradeDePassosView: View {
    @AppStorage(TemaDoEditor.chave) private var tema = TemaDoEditor.sistema
    let editor: EditorDoRemix

    static let lado: CGFloat = 22
    static let espaco: CGFloat = 2
    static let larguraDosNomes: CGFloat = 104

    var body: some View {
        if let secao = editor.secao {
            VStack(alignment: .leading, spacing: Tema.espaco) {
                cabecalho(secao)
                grade(secao)
            }
        } else if editor.documento.secoes.isEmpty {
            PainelVazio(texto: editor.documento.json == nil && !editor.documento.texto.isEmpty
                        ? (editor.documento.erro ?? "O plano não abre.") : "Sem seções no plano.")
        } else {
            PainelVazio(texto: "Clique num bloco da timeline para escolher a seção.")
        }
    }

    // MARK: Cabeçalho

    @ViewBuilder private func cabecalho(_ secao: DocumentoDoPlano.Secao) -> some View {
        HStack(spacing: Tema.espaco) {
            Text("Seção \(secao.indice + 1): \(secao.nome)").font(Tema.secao)
            Text("kick, clap, hat e perc tocam no bus bateria").font(Tema.legenda).foregroundStyle(.secondary)
        }
        Text("O clique só edita o plano: nada é renderizado nem gravado. \"Salvar versão\" (⌘S) grava a versão.")
            .font(Tema.legenda)
            .foregroundStyle(.secondary)
        if let motivo = editor.motivoDeSoLeitura {
            Label(motivo, systemImage: "lock.fill").font(Tema.legenda).foregroundStyle(.orange)
        }
        if case .lista(let fx)? = secao.objeto["fx"], fx.contains(.texto("virada")) {
            Label("virada: no último compasso o motor troca o clap por um rufo", systemImage: "exclamationmark.triangle")
                .font(Tema.legenda)
                .foregroundStyle(.orange)
        }
    }

    // MARK: Grade

    private func grade(_ secao: DocumentoDoPlano.Secao) -> some View {
        let padroes = LinhaDaBateria.allCases.map { editor.padrao($0, em: secao) }
        let colunas = padroes.contains { $0?.count == 32 } ? 32 : 16
        let editavel = editor.motivoDeSoLeitura == nil
        return HStack(alignment: .top, spacing: Tema.espacoPequeno) {
            // os nomes ficam fixos; só os passos rolam (Requisito 4.11, R1-M15)
            VStack(alignment: .leading, spacing: Self.espaco) {
                Color.clear.frame(height: Self.lado)
                ForEach(Array(LinhaDaBateria.allCases.enumerated()), id: \.element) { i, linha in
                    nomeDaLinha(linha, padrao: padroes[i], editavel: editavel)
                }
            }
            .frame(width: Self.larguraDosNomes, alignment: .leading)
            ScrollView(.horizontal) {
                VStack(alignment: .leading, spacing: Self.espaco) {
                    regua(colunas: colunas)
                    ForEach(Array(LinhaDaBateria.allCases.enumerated()), id: \.element) { i, linha in
                        linhaDePassos(linha, padrao: padroes[i], colunas: colunas, editavel: editavel)
                    }
                }
                .padding(.bottom, Tema.espacoPequeno)
            }
        }
    }

    private func nomeDaLinha(_ linha: LinhaDaBateria, padrao: String?, editavel: Bool) -> some View {
        HStack(spacing: Tema.espacoPequeno) {
            Text(linha.rawValue).font(.body.monospaced()).frame(width: 40, alignment: .leading)
            let tamanho = padrao.map { $0.isEmpty ? "–" : "\($0.count)" } ?? "?"
            Button(tamanho == "32" ? "32→16" : "16→32") { editor.alternarTamanho(linha) }
                .controlSize(.mini)
                .disabled(!editavel || padrao == nil || padrao?.isEmpty == true || !GradeDePassos.valido(padrao ?? ""))
                .help(padrao?.isEmpty == true ? "A linha está desligada" : "16 passos dobram (o compasso A repete); 32 ficam com o compasso A")
                .accessibilityLabel("Alternar 16 e 32 passos de \(linha.rawValue)")
        }
        .frame(height: Self.lado)
    }

    /// Os números dos passos e as colunas A e B quando alguma linha tem 32 (Requisito 4.8).
    private func regua(colunas: Int) -> some View {
        HStack(spacing: Self.espaco) {
            ForEach(0..<colunas, id: \.self) { coluna in
                let rotulo = colunas == 32 ? (coluna == 0 ? "A" : coluna == 16 ? "B" : coluna % 4 == 0 ? "\(coluna % 16 + 1)" : "")
                    : (coluna % 4 == 0 ? "\(coluna + 1)" : "")
                Text(rotulo).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    .frame(width: Self.lado, height: Self.lado)
                    .padding(.leading, coluna > 0 && coluna % 4 == 0 ? 4 : 0)
            }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder private func linhaDePassos(_ linha: LinhaDaBateria, padrao: String?, colunas: Int, editavel: Bool) -> some View {
        if let padrao, GradeDePassos.valido(padrao) {
            let celulas = GradeDePassos.celulas(padrao, colunas: colunas)
            HStack(spacing: Self.espaco) {
                ForEach(0..<colunas, id: \.self) { coluna in
                    PassoDaGrade(linha: linha, passo: coluna, total: padrao.isEmpty ? 16 : padrao.count, celula: celulas[coluna],
                                 editavel: editavel && celulas[coluna] != .repete, acento: tema.acento) {
                        editor.clicar(linha, passo: coluna)
                    }
                    .padding(.leading, coluna > 0 && coluna % 4 == 0 ? 4 : 0)
                }
            }
        } else {
            Label("Padrão fora da regra (16 ou 32 de x, o e .): edite no JSON (avançado)", systemImage: "exclamationmark.triangle")
                .font(Tema.legenda)
                .foregroundStyle(.red)
                .frame(height: Self.lado)
        }
    }
}

/// Um passo: um elemento com foco, toque e Return, com o traço de botão, e não um `Button`, para o espaço chegar à área de trabalho e
/// tocar (R1-M5, Requisito 11.1). `x` é um quadrado cheio, `o` um anel, `.` um ponto e a linha desligada tem um traço: a cor nunca é a única
/// pista (Requisito 11.2).
private struct PassoDaGrade: View {
    let linha: LinhaDaBateria
    let passo: Int
    let total: Int
    let celula: CelulaDaGrade
    let editavel: Bool
    let acento: Color
    let ciclar: () -> Void

    var body: some View {
        desenho
            .frame(width: GradeDePassosView.lado, height: GradeDePassosView.lado)
            .background(RoundedRectangle(cornerRadius: 3).fill(Color.secondary.opacity(passo / 4 % 2 == 0 ? 0.10 : 0.18)))
            .opacity(editavel || celula == .repete ? 1 : 0.55)
            .contentShape(Rectangle())
            .onTapGesture { if editavel { ciclar() } }
            .focusable(editavel)
            .onKeyPress(.return) {
                guard editavel else { return .ignored }
                ciclar()
                return .handled
            }
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("\(linha.rawValue.capitalized), passo \(passo + 1) de \(total)")
            .accessibilityValue(valor)
            .accessibilityAction { if editavel { ciclar() } }
            .help(celula == .repete ? "Numa linha de 16 passos, o compasso B repete o A" : valor)
    }

    @ViewBuilder private var desenho: some View {
        switch celula {
        case .forte: RoundedRectangle(cornerRadius: 2).fill(acento).padding(4)
        case .fraca: Circle().strokeBorder(acento, lineWidth: 2.5).padding(5)
        case .silencio: Circle().fill(Color.secondary).frame(width: 4, height: 4)
        case .desligada: Rectangle().fill(Color.secondary.opacity(0.6)).frame(width: 10, height: 1.5).rotationEffect(.degrees(-45))
        case .repete: RoundedRectangle(cornerRadius: 2).strokeBorder(Color.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [2, 2])).padding(4)
        }
    }

    private var valor: String {
        switch celula {
        case .forte: "forte"
        case .fraca: "fraca"
        case .silencio: "silêncio"
        case .desligada: "linha desligada"
        case .repete: "repete o compasso A"
        }
    }
}
