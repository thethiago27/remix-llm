import Foundation

/// Resumo compacto do Retrato do Catálogo inserido nos pedidos de planejamento e revisão (Requisitos 9.1–9.3, Property 18).
public enum ResumoDoCatalogo {
    public static let limiteCaracteres = 1200
    public static let marcaDeCorte = "…"

    /// Gera o mapa curto do catálogo (≤ 1.200 caracteres):
    /// - contagem de loops por papel com Esticamento em `[0.8, 1.25]` para o BPM da original;
    /// - timbre automático de cada instrumento, baixo e bateria;
    /// - contagem de Recursos de Som por fonte.
    public static func texto(retrato: RetratoDoCatalogo, analise: Analise, kit: Kit = .house) -> String {
        let bpm = analise.bpm
        var loopsPorPapel: [PapelDoLoop: Int] = [:]
        for r in retrato.recursos where r.tipo == .loop {
            guard let b = r.bpmOriginal, b.isFinite, b > 0, bpm.isFinite, bpm > 0 else { continue }
            let est = bpm / b
            guard RanqueadorDeSons.faixaEsticamento.contains(est) else { continue }
            if let papel = r.papelPadrao {
                loopsPorPapel[papel, default: 0] += 1
            }
        }

        let contagensFonte = retrato.contagemPorFonte
        let linhasFontes = FonteDeSons.allCases
            .filter { (contagensFonte[$0] ?? 0) > 0 }
            .map { "\($0.rotulo): \(contagensFonte[$0] ?? 0)" }
            .joined(separator: ", ")

        let linhasPapeis = PapelDoLoop.allCases
            .map { "\($0.rawValue): \(loopsPorPapel[$0, default: 0])" }
            .joined(separator: ", ")

        var timbresAuto: [String] = []
        for inst in Instrumento.allCases {
            if let primeiro = RanqueadorDeSons.candidatosDeTimbre(instrumento: inst.rawValue, kit: kit, no: retrato).first {
                timbresAuto.append("\(inst.rawValue)=\(primeiro.id)")
            }
        }
        for bx in TimbreDoBaixo.allCases {
            if let primeiro = RanqueadorDeSons.candidatosDeTimbre(instrumento: bx.rawValue, kit: kit, no: retrato).first {
                timbresAuto.append("\(bx.rawValue)=\(primeiro.id)")
            }
        }
        if let kitAuto = RanqueadorDeSons.candidatosDeKit(kit: kit, no: retrato).first {
            timbresAuto.append("bateria=\(kitAuto.id)")
        } else {
            timbresAuto.append("bateria=sintese")
        }

        let partes = [
            "Catálogo de Sons (use buscar_sons para detalhes; assinatura \(retrato.assinatura.prefix(8))):",
            "Fontes: \(linhasFontes.isEmpty ? "nenhuma" : linhasFontes).",
            "Loops cabendo em \(Int(bpm.rounded())) BPM (estic. 0.8–1.25): \(linhasPapeis).",
            "Timbres automáticos: \(timbresAuto.joined(separator: "; ")).",
        ]
        return limitar(partes.joined(separator: "\n"), em: limiteCaracteres)
    }

    static func limitar(_ texto: String, em limite: Int) -> String {
        guard texto.count > limite else { return texto }
        let corte = max(0, limite - marcaDeCorte.count)
        return String(texto.prefix(corte)) + marcaDeCorte
    }
}
