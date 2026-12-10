// rm_exportar_midi (tarefa 15.8): grava o SMF do plano num temporário e renomeia. Desde a ABI 6 (tarefa 36.11, decisão do condutor da R13), ele
// recebe as mesmas flags do render, pelo mesmo mecanismo (flags::resolver: flag fora do catálogo e "perfil" são RM_ERRO_ENTRADA, e a flag sem o
// pré-requisito fica de fora), e os detalhes da análise. Sem flags, o MIDI sai igual ao de antes, byte a byte. Só as flags harmônicas mudam o
// MIDI: a F-BAIXO-ROBUSTO troca as notas do baixo por compasso, e a F-TOM-CONFIANCA, a escala dos graus (36.13), as mesmas do render.
#include <optional>
#include <string>

#include "comum/erros.hpp"
#include "midi/midi.hpp"
#include "ponte/dominio.hpp"
#include "ponte/protecao.hpp"
#include "render/flags/baixo_robusto.hpp"
#include "render/flags/breque_com_cauda.hpp"
#include "render/flags/flags.hpp"
#include "render/flags/groove_simbolico.hpp"
#include "render/flags/harmonia_viterbi.hpp"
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
            if (secao.compassos <= 0 || secao.baixo.graus.empty()) throw remix::ErroDeEntrada("rm_exportar_midi: seção '" + secao.nome + "' inválida.");
            if (!secao.fonte.empty() && !analise.secao(secao.fonte)) throw remix::ErroDeEntrada("rm_exportar_midi: fonte inexistente na seção '" + secao.nome + "'.");
        }
        const json *detalhes = remix::flags::detalhesDasOpcoes(opcoes, "opcoes_midi.json");
        const auto flags = remix::flags::resolver(opcoes, remix::flags::catalogo(), {&plano, nullptr, detalhes, &analise});
        remix::flags::conferirPaleta2(plano, flags);  // F-PALETA-2 (tarefa 46.8): os valores novos só com a flag
        const remix::Tonalidade tom = plano.tom.value_or(analise.tonalidade);
        remix::Analise doMidi = analise;
        if (flags.ligada(remix::flags::F_BAIXO_ROBUSTO)) doMidi.notasBaixo = remix::flags::notasDoBaixoRobustas(analise, tom, *detalhes);
        std::optional<remix::Escala> escala;
        if (flags.ligada(remix::flags::F_TOM_CONFIANCA)) escala = remix::flags::escalaComConfianca(tom, *detalhes);
        // F-GROOVE-SIMBOLICO (tarefa 47.1): a bateria e o baixo do render, com o `breque` que a F-BREQUE-COM-CAUDA honraria nele
        std::optional<remix::flags::GrooveDoPlano> groove;
        if (flags.ligada(remix::flags::F_GROOVE_SIMBOLICO)) {
            const json planoJSON = json::parse(plano_json);
            groove = remix::flags::lerGroove(planoJSON);
            if (flags.ligada(remix::flags::F_BREQUE_COM_CAUDA)) {
                for (const auto &breque : remix::flags::lerBreque(planoJSON)) groove->comBreque.push_back(breque.has_value());
            }
        }
        // F-HARMONIA-VITERBI (tarefa 47.4): os acordes de meio compasso dos detalhes, nos sintes e nas lacunas do baixo, como no render
        std::optional<std::vector<remix::Acorde>> meioCompasso;
        if (flags.ligada(remix::flags::F_HARMONIA_VITERBI)) meioCompasso = remix::flags::acordesDeMeioCompasso(analise, *detalhes);
        remix::exportarMidi(plano, doMidi, caminho, escala ? &*escala : nullptr, groove ? &*groove : nullptr, meioCompasso ? &*meioCompasso : nullptr);
    });
}
