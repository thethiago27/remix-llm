import Foundation

/// Uma substituição pontual. Aplicar no JSON original preserva inclusive os campos opcionais do job.
struct VariacaoDeArranjo {
    let indice: Int
    let campo: String
    let valor: JSONValor
    let motivo: String

    static func aplicarAosPresets(_ dados: JSONValor) -> JSONValor {
        guard case .lista(var secoes) = dados.campo("secoes"), let plano = try? Plano(json: dados) else { return dados }
        for v in sugerir(plano) {
            secoes[v.indice] = secoes[v.indice].comChave(v.campo, v.valor)
        }
        return dados.comChave("secoes", .lista(secoes))
    }

    static func sugerir(_ plano: Plano) -> [Self] {
        var resultado = [Self]()
        var dominanteAnterior: Efeito?
        var ultimoDrop: SecaoDoPlano?
        for (i, s) in plano.secoes.enumerated() {
            switch PapelDaSecao.de(s.nome) {
            case .build, .breque:
                // Conservar a pausa e os efeitos fora da família de tensão (voz, virada etc.).
                let ordem: [Efeito] = [.riser, .sirene, .roloDeCaixa, .filtroFechando]
                let presentes = ordem.filter(s.fx.contains)
                guard let primeiro = presentes.first else { dominanteAnterior = nil; continue }
                let dominante = presentes.first { $0 != dominanteAnterior }
                    ?? (primeiro == .riser ? .filtroFechando : .riser)
                let repetido = primeiro == dominanteAnterior
                dominanteAnterior = dominante
                guard repetido || RegrasDoLint.recursosDeTensao(s).count > 2 else { continue }
                var fx = s.fx.filter { !ordem.contains($0) }
                fx.insert(dominante, at: 0)
                resultado.append(Self(indice: i, campo: "fx", valor: .textos(fx.map(\.rawValue)),
                                      motivo: repetido ? "Trocar o efeito dominante da subida anterior." : "Deixar um efeito conduzir a subida e abrir espaço para a pausa."))
            case .drop:
                let anterior = ultimoDrop
                ultimoDrop = s
                guard let anterior, s.compassos >= 2, !s.bateriaOriginal, !anterior.bateriaOriginal,
                      s.kick == anterior.kick, s.clap == anterior.clap, s.perc == anterior.perc,
                      s.hat == anterior.hat, let resposta = respostaDeChimbal(s) else { continue }
                // Se houver três drops iguais, o terceiro retoma o desenho de abertura.
                ultimoDrop?.hat = resposta
                resultado.append(Self(indice: i, campo: "hat", valor: .texto(resposta),
                                      motivo: "Responder ao primeiro compasso com notas leves de chimbal, sem mexer no kick e no baixo."))
            default: continue
            }
        }
        return resultado
    }

    /// Preserva o primeiro compasso. No segundo, evita dobrar os ataques das outras peças.
    private static func respostaDeChimbal(_ s: SecaoDoPlano) -> String? {
        guard [16, 32].contains(s.hat.count), s.hat.contains(where: { $0 != "." }) else { return nil }
        var passos = Array(s.hat.count == 16 ? s.hat + s.hat : s.hat)
        let outras = [s.kick, s.clap, s.perc].map { Array($0.suffix(16)) }
        // Quando a voz está em primeiro plano, uma única antecipação deixa mais espaço.
        let limite = s.vocal == .normal ? 1 : 2
        var alteracoes = 0
        for i in [15, 11, 13, 7, 3, 9, 5, 1] where passos[16 + i] == "." {
            guard !outras.contains(where: { $0.indices.contains(i) && $0[i] != "." }) else { continue }
            passos[16 + i] = "o"
            alteracoes += 1
            if alteracoes == limite { break }
        }
        if alteracoes == 0, let ataque = passos[24...].lastIndex(of: "x") {
            passos[ataque] = "o"
            alteracoes = 1
        }
        return alteracoes == 0 ? nil : String(passos)
    }
}
