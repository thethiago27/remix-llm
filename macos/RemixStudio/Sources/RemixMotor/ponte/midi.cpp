// rm_exportar_midi (tarefa 15.8): grava o SMF do plano num temporário e renomeia. Desde a ABI 6 (tarefa 36.11, decisão do condutor da R13), ele
// recebe as mesmas flags do render, pelo mesmo mecanismo (flags::resolver: flag fora do catálogo e "perfil" são RM_ERRO_ENTRADA, e a flag sem o
// pré-requisito fica de fora), e os detalhes da análise. Sem flags, o MIDI sai igual ao de antes, byte a byte. Só a F-TOM-CONFIANCA
// (36.13) muda o MIDI: a escala dos graus dos chops, a mesma do render.
#include <optional>
#include <string>

#include "comum/erros.hpp"
#include "midi/midi.hpp"
#include "ponte/dominio.hpp"
#include "ponte/protecao.hpp"
#include "render/flags/flags.hpp"
#include "render/flags/paleta_2.hpp"
#include "render/flags/tom_confianca.hpp"

namespace {

using nlohmann::json;

json lerOpcoes(const char *texto) {
    json opcoes = json::object();
    if (texto && *texto) {
        try {
            opcoes = json::parse(texto);
        } catch (const json::exception &e) {
            throw remix::ErroDeEntrada(std::string("opcoes_midi.json inválido: ") + e.what());
        }
    }
    if (!opcoes.is_object()) throw remix::ErroDeEntrada("opcoes_midi.json precisa ser um objeto.");
    return opcoes;
}

}  // namespace

extern "C" RMStatus rm_exportar_midi(const char *analise_json, const char *plano_json, const char *opcoes_json, const char *caminho,
                                     RMTexto **erro) noexcept {
    return remix::proteger(erro, [&] {
        if (!analise_json || !plano_json || !caminho) throw remix::ErroDeEntrada("rm_exportar_midi: argumento ausente.");
        const auto analise = remix::lerAnaliseJSON(analise_json);
        const auto plano = remix::lerPlanoJSON(plano_json);
        const json opcoes = lerOpcoes(opcoes_json);
        if (plano.secoes.empty() || !(plano.bpm > 0.0)) throw remix::ErroDeEntrada("rm_exportar_midi: plano sem seções ou com BPM inválido.");
        for (const auto &secao : plano.secoes) {
            if (secao.compassos <= 0) throw remix::ErroDeEntrada("rm_exportar_midi: seção '" + secao.nome + "' inválida.");
            if (!secao.fonte.empty() && !analise.secao(secao.fonte)) throw remix::ErroDeEntrada("rm_exportar_midi: fonte inexistente na seção '" + secao.nome + "'.");
        }
        const json *detalhes = remix::flags::detalhesDasOpcoes(opcoes, "opcoes_midi.json");
        const auto flags = remix::flags::resolver(opcoes, remix::flags::catalogo(), {&plano, nullptr, detalhes, &analise});
        remix::flags::conferirPaleta2(plano, flags);  // F-PALETA-2 (tarefa 46.8): os valores novos só com a flag
        const remix::Tonalidade tom = plano.tom.value_or(analise.tonalidade);
        std::optional<remix::Escala> escala;
        if (flags.ligada(remix::flags::F_TOM_CONFIANCA)) escala = remix::flags::escalaComConfianca(tom, *detalhes);
        remix::exportarMidi(plano, analise, caminho, escala ? &*escala : nullptr);
    });
}
