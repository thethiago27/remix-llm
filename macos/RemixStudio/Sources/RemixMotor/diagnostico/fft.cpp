#include "diagnostico/registro.hpp"
#include "dsp/fft.hpp"
#include "dsp/stft.hpp"

namespace remix::diagnostico {
namespace {
using nlohmann::json;
std::vector<float> floats(const json &j) {
    std::vector<float> v;
    for (const auto &x : j) v.push_back(static_cast<float>(x.get<double>()));
    return v;
}
}  // namespace

void registrar_fft(Registro &r) {
    r["fft_real"] = [](Contexto &c) {  // {"x": [...]} -> {"re", "im"} dos n/2+1 bins; {"inversa": true, "re", "im"} -> {"x"}
        if (c.parametros.value("inversa", false)) {
            const auto re = floats(c.parametros.at("re")), im = floats(c.parametros.at("im"));
            std::vector<std::complex<float>> X(re.size());
            for (std::size_t i = 0; i < re.size(); ++i) X[i] = {re[i], im[i]};
            dsp::FFTReal fft((re.size() - 1) * 2);
            std::vector<float> x(fft.n());
            fft.inversa(X.data(), x.data());
            c.saida["x"] = x;
        } else {
            const auto x = floats(c.parametros.at("x"));
            dsp::FFTReal fft(x.size());
            std::vector<std::complex<float>> X(x.size() / 2 + 1);
            fft.direta(x.data(), X.data());
            json re = json::array(), im = json::array();
            for (const auto &v : X) {
                re.push_back(v.real());
                im.push_back(v.imag());
            }
            c.saida = {{"re", re}, {"im", im}};
        }
    };
    r["fft_complexa"] = [](Contexto &c) {  // {"re", "im", "inversa"} -> {"re", "im"}
        const auto re = floats(c.parametros.at("re")), im = floats(c.parametros.at("im"));
        std::vector<std::complex<float>> x(re.size()), y(re.size());
        for (std::size_t i = 0; i < re.size(); ++i) x[i] = {re[i], im[i]};
        dsp::FFTComplexa fft(x.size());
        if (c.parametros.value("inversa", false)) fft.inversa(x.data(), y.data());
        else fft.direta(x.data(), y.data());
        json ore = json::array(), oim = json::array();
        for (const auto &v : y) {
            ore.push_back(v.real());
            oim.push_back(v.imag());
        }
        c.saida = {{"re", ore}, {"im", oim}};
    };
    r["janela_hanning"] = [](Contexto &c) {  // {"m"} -> {"simetrica", "periodica"}
        const auto m = c.parametros.at("m").get<std::size_t>();
        c.saida = {{"simetrica", dsp::hanning_simetrica(m)}, {"periodica", dsp::hann_periodica(m)}};
    };
    r["stft"] = [](Contexto &c) {  // {"y", "n_fft", "hop"} -> {"quadros", "frequencias", "re", "im"} em ordem (freq, quadro)
        const auto y = floats(c.parametros.at("y"));
        const auto S = dsp::stft(y.data(), y.size(), c.parametros.at("n_fft").get<std::size_t>(), c.parametros.at("hop").get<std::size_t>());
        std::vector<float> re, im;
        re.reserve(S.dados.size());
        im.reserve(S.dados.size());
        for (const auto &v : S.dados) {
            re.push_back(v.real());
            im.push_back(v.imag());
        }
        c.saida = {{"quadros", S.quadros}, {"frequencias", S.frequencias}, {"re", re}, {"im", im}};
    };
    r["istft"] = [](Contexto &c) {  // {"re", "im", "frequencias", "quadros", "n_fft", "hop", "comprimento"} -> {"y"}
        dsp::MatrizEspectral S;
        S.frequencias = c.parametros.at("frequencias").get<std::size_t>();
        S.quadros = c.parametros.at("quadros").get<std::size_t>();
        const auto re = floats(c.parametros.at("re")), im = floats(c.parametros.at("im"));
        S.dados.resize(re.size());
        for (std::size_t i = 0; i < re.size(); ++i) S.dados[i] = {re[i], im[i]};
        c.saida["y"] = dsp::istft(S, c.parametros.at("n_fft").get<std::size_t>(), c.parametros.at("hop").get<std::size_t>(),
                                  c.parametros.at("comprimento").get<std::size_t>());
    };
}

}  // namespace remix::diagnostico
