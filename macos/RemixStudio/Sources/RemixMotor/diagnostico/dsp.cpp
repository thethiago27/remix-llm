// Primitivas do módulo dsp/: filtros do SciPy e rotinas de NumPy/ndimage.
#include "diagnostico/registro.hpp"
#include "dsp/filtros.hpp"

namespace remix::diagnostico {
namespace {

using nlohmann::json;

std::vector<double> doubles(const json &j) { return j.get<std::vector<double>>(); }

dsp::Sos sos_de(const json &j) {
    dsp::Sos sos;
    for (const auto &linha : j) {
        const auto v = doubles(linha);
        if (v.size() != 6) throw ErroDeEntrada("sos: cada seção precisa de 6 coeficientes.");
        sos.push_back({v[0], v[1], v[2], v[3], v[4], v[5]});
    }
    return sos;
}

json sos_para_json(const dsp::Sos &sos) {
    json r = json::array();
    for (const auto &s : sos) r.push_back(std::vector<double>(s.begin(), s.end()));
    return r;
}

}  // namespace

void registrar_dsp(Registro &r) {
    r["scipy_butter"] = [](Contexto &c) {  // {"N", "Wn": número ou [lo, hi], "btype", "fs"} -> {"sos"}
        const auto &wn = c.parametros.at("Wn");
        c.saida["sos"] = sos_para_json(dsp::butter(c.parametros.at("N").get<int>(), wn.is_array() ? doubles(wn) : std::vector<double>{wn.get<double>()},
                                                   c.parametros.at("btype").get<std::string>(), c.parametros.at("fs").get<double>()));
    };
    r["scipy_sosfilt"] = [](Contexto &c) {  // {"sos", "x"} -> {"y"}
        const auto x = doubles(c.parametros.at("x"));
        c.saida["y"] = dsp::sosfilt(sos_de(c.parametros.at("sos")), x.data(), x.size());
    };
    r["scipy_sosfiltfilt"] = [](Contexto &c) {
        const auto x = doubles(c.parametros.at("x"));
        c.saida["y"] = dsp::sosfiltfilt(sos_de(c.parametros.at("sos")), x.data(), x.size());
    };
    r["scipy_sosfilt_zi"] = [](Contexto &c) {
        json zi = json::array();
        for (const auto &s : dsp::sosfilt_zi(sos_de(c.parametros.at("sos")))) zi.push_back(std::vector<double>(s.begin(), s.end()));
        c.saida["zi"] = zi;
    };
    r["scipy_lfilter"] = [](Contexto &c) {  // {"b", "a", "x", "zi"?}
        const auto x = doubles(c.parametros.at("x"));
        if (c.parametros.contains("zi")) {
            auto zi = doubles(c.parametros.at("zi"));
            c.saida["y"] = dsp::lfilter(doubles(c.parametros.at("b")), doubles(c.parametros.at("a")), x.data(), x.size(), &zi);
            c.saida["zf"] = zi;
        } else {
            c.saida["y"] = dsp::lfilter(doubles(c.parametros.at("b")), doubles(c.parametros.at("a")), x.data(), x.size());
        }
    };
    r["scipy_mediana_reflect"] = [](Contexto &c) {  // {"x", "tamanho"}
        const auto x = doubles(c.parametros.at("x"));
        std::vector<double> y(x.size());
        dsp::mediana_reflect(x.data(), y.data(), x.size(), 1, c.parametros.at("tamanho").get<std::size_t>());
        c.saida["y"] = y;
    };
    r["scipy_find_peaks"] = [](Contexto &c) {
        const auto x = doubles(c.parametros.at("x"));
        c.saida["picos"] = dsp::find_peaks(x.data(), x.size());
    };
    r["np_convolve"] = [](Contexto &c) {  // {"a", "v", "modo"}
        c.saida["y"] = dsp::convolve(doubles(c.parametros.at("a")), doubles(c.parametros.at("v")), c.parametros.value("modo", "full"));
    };
}

}  // namespace remix::diagnostico
