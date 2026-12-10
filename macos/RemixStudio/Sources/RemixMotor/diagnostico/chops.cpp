#include "diagnostico/registro.hpp"

#include <cstdint>
#include <memory>
#include <string>
#include <vector>

#include "chops/chops.hpp"
#include "comum/erros.hpp"
#include "ponte/dominio.hpp"
#include "render/flags/chops_pitch_neural.hpp"
#include "render/grade.hpp"

namespace remix::diagnostico {
namespace {

using nlohmann::json;

json silabaParaJSON(const Silaba &s) {
    return {
        {"inicio", s.inicio},
        {"fim", s.fim},
        {"midi", s.midi},
        {"instabilidade", s.instabilidade},
        {"nivel_db", s.nivelDb},
    };
}

Silaba silabaDeJSON(const json &j) {
    Silaba s;
    s.inicio = j.at("inicio").get<std::int64_t>();
    s.fim = j.at("fim").get<std::int64_t>();
    s.midi = j.at("midi").get<double>();
    s.instabilidade = j.value("instabilidade", 0.0);
    s.nivelDb = j.value("nivel_db", 0.0);
    return s;
}

Secao secaoDeJSON(const json &j) {
    Secao s;
    s.id = j.at("id").get<std::string>();
    s.rotulo = j.value("rotulo", "-");
    s.compassoInicio = j.at("compasso_inicio").get<int>();
    s.compassos = j.at("compassos").get<int>();
    s.energia = j.value("energia", 1.0);
    s.vocal = j.value("vocal", 1.0);
    return s;
}

}  // namespace

void registrar_chops(Registro &r) {
    r["chops_fundamental"] = [](Contexto &c) {
        std::vector<float> trecho;
        if (c.entrada != nullptr && c.entrada->canais > 0) {
            const float *p = c.entrada->canal(0);
            trecho.assign(p, p + c.entrada->amostras);
        } else {
            for (const auto &x : c.parametros.at("trecho")) trecho.push_back(static_cast<float>(x.get<double>()));
        }
        const double sr = c.parametros.value("sr", 22050.0);
        const double f0 = c.parametros.at("f0").get<double>();
        const auto det = fundamentalDetalhado(trecho.data(), trecho.size(), sr, f0);
        json cands = json::array();
        for (const auto &item : det.candidatos) {
            cands.push_back({
                {"candidato_hz", item.candidatoHz},
                {"impares", item.impares},
                {"pares", item.pares},
                {"aceito", item.aceito},
                {"descartado", item.descartado},
            });
        }
        c.saida = {
            {"fundamental_hz", det.fundamentalHz},
            {"candidatos", cands},
        };
    };

    r["chops_extrair"] = [](Contexto &c) {
        if (!c.entrada) throw ErroDeEntrada("chops_extrair: áudio vocal de entrada ausente.");
        const Analise analise = lerAnalise(c.parametros.at("analise"));
        const Secao fonte = secaoDeJSON(c.parametros.at("secao"));
        const double sr = c.parametros.value("sr", c.entrada->taxa);
        const int quantas = c.parametros.value("quantas", 5);

        std::optional<F0VocalNeural> f0Neural;
        if (c.parametros.contains("f0_vocal") && !c.parametros["f0_vocal"].is_null()) {
            f0Neural = flags::lerF0VocalNeural(json{{"f0_vocal", c.parametros["f0_vocal"]}});
        }
        BancoDeSilabas banco(*c.entrada, sr, analise, f0Neural ? &*f0Neural : nullptr);
        if (c.parametros.contains("tonalidade") && !c.parametros["tonalidade"].is_null()) {
            const auto &tj = c.parametros["tonalidade"];
            banco.tonalidade.tonica = tj.at("tonica").get<int>();
            banco.tonalidade.modo = (tj.at("modo").get<std::string>() == "menor") ? Modo::menor : Modo::maior;
        }

        const auto &todas = banco.candidatas(fonte);
        const auto finais = banco.silabas(fonte, quantas);

        json jTodas = json::array();
        for (const auto &s : todas) jTodas.push_back(silabaParaJSON(s));
        json jFinais = json::array();
        for (const auto &s : finais) jFinais.push_back(silabaParaJSON(s));

        c.saida = {
            {"candidatas_em_ordem", jTodas},
            {"silabas_finais", jFinais},
        };
        if (!finais.empty()) {
            const int base = banco.notaBase(finais);
            json alvos = json::array();
            for (int g = 1; g <= 14; ++g) alvos.push_back(banco.alvo(base, g));
            c.saida["nota_base"] = base;
            c.saida["alvo_por_grau_1_a_14"] = alvos;
        }
    };

    r["chops_tocar"] = [](Contexto &c) {
        if (!c.entrada) throw ErroDeEntrada("chops_tocar: áudio vocal de entrada ausente.");
        const Analise analise = lerAnalise(c.parametros.at("analise"));
        const Silaba silaba = silabaDeJSON(c.parametros.at("silaba"));
        const int alvoMidi = c.parametros.at("alvo_midi").get<int>();
        const std::int64_t duracao = c.parametros.at("duracao").get<std::int64_t>();
        const int transpor = c.parametros.value("transpor", 0);
        const double sr = c.parametros.value("sr", c.entrada->taxa);

        BancoDeSilabas banco(*c.entrada, sr, analise);
        Audio out = banco.tocar(silaba, alvoMidi, duracao, transpor);
        c.saida = {
            {"ajuste_semitons", ajusteDeAfinacao(silaba, alvoMidi, transpor)},
            {"canais", out.canais},
            {"amostras", out.amostras},
        };
        c.audio_saida = std::make_unique<Audio>(std::move(out));
    };

    // F-CHOPS-LIMITE (tarefa 36.5): a transposição de cada chop com a escolha por zona de tecla e o teto da flag. Para uma lista de alvos,
    // escolhe a sílaba mais próxima (por midi) e limita o ajuste. {"silabas": [midi...], "alvos": [midi...], "transpor"?, "limite"?}
    // -> {"escolhidas": [midi...], "ajustes": [semitons...]}
    r["chops_limite"] = [](Contexto &c) {
        std::vector<Silaba> silabas;
        for (const auto &m : c.parametros.at("silabas")) {
            Silaba s;
            s.midi = m.get<double>();
            silabas.push_back(s);
        }
        const int transpor = c.parametros.value("transpor", 0);
        const double limite = c.parametros.value("limite", 12.0);
        json escolhidas = json::array(), ajustes = json::array();
        for (const auto &alvoJson : c.parametros.at("alvos")) {
            const int alvo = alvoJson.get<int>();
            const Silaba &s = escolherSilabaPorZona(silabas, alvo, transpor);
            escolhidas.push_back(s.midi);
            ajustes.push_back(ajusteDeAfinacao(s, alvo, transpor, limite));
        }
        c.saida = {{"escolhidas", escolhidas}, {"ajustes", ajustes}};
    };

    r["chops_escolher_zona"] = [](Contexto &c) {
        std::vector<Silaba> lista;
        for (const auto &sj : c.parametros.at("silabas")) lista.push_back(silabaDeJSON(sj));
        const int tonica = c.parametros.at("tonica").get<int>();
        const Modo modo = (c.parametros.at("modo").get<std::string>() == "menor") ? Modo::menor : Modo::maior;
        const int grau = c.parametros.at("grau").get<int>();
        const int transpor = c.parametros.value("transpor", 0);

        Analise dummy;
        dummy.tonalidade = Tonalidade{tonica, modo};
        Audio audioDummy(2, 1, 44100.0);
        BancoDeSilabas banco(audioDummy, 44100.0, dummy);

        const int base = banco.notaBase(lista);
        const int alvoMidi = banco.alvo(base, grau);
        const Silaba &escolhida = escolherSilabaPorZona(lista, alvoMidi, transpor);
        const double ajuste = ajusteDeAfinacao(escolhida, alvoMidi, transpor);

        c.saida = {
            {"nota_base", base},
            {"alvo_midi", alvoMidi},
            {"silaba", silabaParaJSON(escolhida)},
            {"ajuste_semitons", ajuste},
        };

        if (c.parametros.contains("bpm")) {
            Grade grade;
            grade.bpm = c.parametros.at("bpm").get<double>();
            grade.sr = c.parametros.value("sr", 44100);
            grade.swing = c.parametros.value("swing", 0.0);
            const int compasso = c.parametros.value("compasso", 0);
            const int passo = c.parametros.value("passo", 0);
            const std::int64_t a = grade.passo(compasso, passo);
            const std::int64_t proxima = c.parametros.contains("proxima")
                                             ? c.parametros.at("proxima").get<std::int64_t>()
                                             : grade.amostra(compasso + 1);
            const std::int64_t colcheia = grade.passo(compasso, passo + 2) - a;
            const std::int64_t dur = duracaoMaximaDoChop(grade, compasso, passo, proxima);
            const std::int64_t durTocada = static_cast<std::int64_t>(static_cast<double>(dur) * 0.95);
            c.saida["colcheia"] = colcheia;
            c.saida["duracao"] = dur;
            c.saida["duracao_tocada"] = durTocada;
        }
    };
}

}  // namespace remix::diagnostico
