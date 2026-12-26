// F-VOZ-MICRO-QUANT (Frente 2): detecção de ataques vocais por seção + alinhamento WSOLA estéreo sincronizado preservando pitch.
#include "render/flags/voz_micro_quant.hpp"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <limits>
#include <numbers>
#include <utility>
#include <vector>

#include "comum/numerico.hpp"
#include "dsp/reamostragem.hpp"
#include "librosa/onset.hpp"

namespace remix::flags {
namespace {

constexpr double PI = std::numbers::pi;
constexpr double SR_ONSET = 22050.0;
constexpr int HOP_ONSET = 256;
constexpr double ZONA_MORTA_S = 0.006;      // 6 ms: ataques já no tempo não sofrem warp
constexpr double ESPACO_MIN_ATAQUES_S = 0.110;  // 110 ms entre ataques elegíveis
constexpr double RAZAO_MIN = 0.85;
constexpr double RAZAO_MAX = 1.18;

struct AncoraWsola {
    std::int64_t inPos = 0;
    std::int64_t outPos = 0;
    bool fixa = false;  // bordas da seção ou vales de silêncio
};

std::int64_t semicolcheiaMaisProxima(const Grade &gradeReta, int compassoInicio, int compassos, std::int64_t alvoGlobal) {
    std::int64_t melhor = gradeReta.amostra(compassoInicio);
    std::int64_t melhorDist = std::abs(alvoGlobal - melhor);
    for (int k = 0; k < compassos; ++k) {
        const int comp = compassoInicio + k;
        for (int passo = 0; passo <= PASSOS_POR_COMPASSO; ++passo) {
            const std::int64_t candidato = (passo == PASSOS_POR_COMPASSO) ? gradeReta.amostra(comp + 1) : gradeReta.passo(comp, passo);
            const std::int64_t dist = std::abs(alvoGlobal - candidato);
            if (dist < melhorDist) {
                melhorDist = dist;
                melhor = candidato;
            }
        }
    }
    return melhor;
}

std::vector<std::int64_t> detectarValesDeSilencio(const std::vector<float> &mono, int sr) {
    std::vector<std::int64_t> vales;
    const std::int64_t n = static_cast<std::int64_t>(mono.size());
    const std::int64_t hop = std::max<std::int64_t>(1, static_cast<std::int64_t>(std::llround(0.010 * sr)));
    const std::int64_t nQuadros = n / hop;
    if (nQuadros < 8) return vales;

    std::vector<double> rms(static_cast<std::size_t>(nQuadros), 0.0);
    for (std::int64_t q = 0; q < nQuadros; ++q) {
        const std::int64_t ini = q * hop;
        const std::int64_t fim = std::min(ini + hop, n);
        double e = 0.0;
        for (std::int64_t i = ini; i < fim; ++i) {
            const double v = static_cast<double>(mono[static_cast<std::size_t>(i)]);
            e += v * v;
        }
        rms[static_cast<std::size_t>(q)] = std::sqrt(e / static_cast<double>(std::max<std::int64_t>(1, fim - ini)));
    }
    const double p95 = percentil(rms, 95.0);
    if (!(p95 > 1e-6)) return vales;
    const double limiarSilencio = p95 * std::pow(10.0, -36.0 / 20.0);

    std::int64_t runInicio = -1;
    for (std::int64_t q = 0; q <= nQuadros; ++q) {
        const bool quieto = (q < nQuadros) && (rms[static_cast<std::size_t>(q)] <= limiarSilencio);
        if (quieto && runInicio < 0) {
            runInicio = q;
        } else if (!quieto && runInicio >= 0) {
            const std::int64_t durQuadros = q - runInicio;
            if (durQuadros >= 4) {  // >= 40 ms de vale silencioso
                const std::int64_t meio = ((runInicio + q) * hop) / 2;
                vales.push_back(meio);
            }
            runInicio = -1;
        }
    }
    return vales;
}

void imporRazaoLocal(std::vector<AncoraWsola> &ancoras, std::int64_t secLen) {
    if (ancoras.size() <= 2) return;
    // Remove quaisquer âncoras interiores duplicadas mantendo endpoints 0 e secLen
    std::vector<AncoraWsola> limpas;
    limpas.reserve(ancoras.size());
    limpas.push_back(ancoras.front());
    for (std::size_t i = 1; i + 1 < ancoras.size(); ++i) {
        if (ancoras[i].inPos > limpas.back().inPos + 64 && ancoras[i].inPos < secLen - 64) {
            limpas.push_back(ancoras[i]);
        }
    }
    limpas.push_back(ancoras.back());
    ancoras = std::move(limpas);
    if (ancoras.size() <= 2) return;

    // Passagem direta + reversa garante 0.85 <= dt_out / dt_in <= 1.18 e monotonicidade estrita com extremos fixos.
    for (int iter = 0; iter < 3; ++iter) {
        for (std::size_t i = 1; i + 1 < ancoras.size(); ++i) {
            const double dtIn = static_cast<double>(ancoras[i].inPos - ancoras[i - 1].inPos);
            const std::int64_t outMin = ancoras[i - 1].outPos + static_cast<std::int64_t>(std::ceil(RAZAO_MIN * dtIn));
            const std::int64_t outMax = ancoras[i - 1].outPos + static_cast<std::int64_t>(std::floor(RAZAO_MAX * dtIn));
            ancoras[i].outPos = std::clamp(ancoras[i].outPos, outMin, std::max(outMin, outMax));
        }
        for (std::size_t i = ancoras.size() - 2; i >= 1; --i) {
            const double dtIn = static_cast<double>(ancoras[i + 1].inPos - ancoras[i].inPos);
            const std::int64_t outMax = ancoras[i + 1].outPos - static_cast<std::int64_t>(std::ceil(RAZAO_MIN * dtIn));
            const std::int64_t outMin = ancoras[i + 1].outPos - static_cast<std::int64_t>(std::floor(RAZAO_MAX * dtIn));
            const std::int64_t low = std::max<std::int64_t>(ancoras[i - 1].outPos + 1, outMin);
            const std::int64_t high = std::min<std::int64_t>(ancoras[i + 1].outPos - 1, outMax);
            if (low <= high) {
                ancoras[i].outPos = std::clamp(ancoras[i].outPos, low, high);
            } else {
                // Interpola linearmente se duas âncoras estiverem perto demais dos extremos
                const double frac = static_cast<double>(ancoras[i].inPos - ancoras[i - 1].inPos) /
                                    static_cast<double>(std::max<std::int64_t>(1, ancoras[i + 1].inPos - ancoras[i - 1].inPos));
                ancoras[i].outPos = ancoras[i - 1].outPos +
                                    static_cast<std::int64_t>(std::llround(frac * static_cast<double>(ancoras[i + 1].outPos - ancoras[i - 1].outPos)));
            }
            if (i == 1) break;
        }
    }
}

double mapearSaidaParaEntrada(const std::vector<AncoraWsola> &ancoras, double y) {
    if (ancoras.empty()) return y;
    if (y <= static_cast<double>(ancoras.front().outPos)) return static_cast<double>(ancoras.front().inPos);
    if (y >= static_cast<double>(ancoras.back().outPos)) return static_cast<double>(ancoras.back().inPos);
    for (std::size_t i = 0; i + 1 < ancoras.size(); ++i) {
        const double y0 = static_cast<double>(ancoras[i].outPos);
        const double y1 = static_cast<double>(ancoras[i + 1].outPos);
        if (y >= y0 && y <= y1) {
            const double dy = y1 - y0;
            if (!(dy > 0.0)) return static_cast<double>(ancoras[i].inPos);
            const double t = (y - y0) / dy;
            return static_cast<double>(ancoras[i].inPos) + t * static_cast<double>(ancoras[i + 1].inPos - ancoras[i].inPos);
        }
    }
    return y;
}

void aplicarWsolaSecao(Audio &voz, std::int64_t secIni, std::int64_t secFim, const std::vector<float> &mono,
                       const std::vector<AncoraWsola> &ancoras, int sr) {
    const std::int64_t secLen = secFim - secIni;
    std::int64_t L = static_cast<std::int64_t>(std::llround(0.025 * sr));
    if (L % 2 != 0) ++L;
    L = std::max<std::int64_t>(64, L);
    const std::int64_t Hs = L / 2;
    if (secLen < 2 * L) return;

    std::vector<double> janela(static_cast<std::size_t>(L));
    for (std::int64_t i = 0; i < L; ++i) {
        janela[static_cast<std::size_t>(i)] = 0.5 * (1.0 - std::cos(2.0 * PI * static_cast<double>(i) / static_cast<double>(L)));
    }

    const std::int64_t deltaMax = std::max<std::int64_t>(8, static_cast<std::int64_t>(std::llround(0.007 * sr)));
    const std::int64_t maxInicioIn = secLen - L;
    const std::int64_t nCorr = Hs;

    const int canais = voz.canais;
    std::vector<std::vector<double>> out(static_cast<std::size_t>(canais), std::vector<double>(static_cast<std::size_t>(secLen), 0.0));
    std::vector<double> winSum(static_cast<std::size_t>(secLen), 0.0);

    auto acumularQuadros = [&](std::int64_t yPos, std::int64_t xBest) {
        const std::int64_t limite = std::min(L, secLen - yPos);
        for (std::int32_t c = 0; c < canais; ++c) {
            const float *in = voz.canal(c) + secIni;
            double *dst = out[static_cast<std::size_t>(c)].data() + yPos;
            for (std::int64_t i = 0; i < limite; ++i) {
                dst[i] += janela[static_cast<std::size_t>(i)] * static_cast<double>(in[xBest + i]);
            }
        }
        double *ws = winSum.data() + yPos;
        for (std::int64_t i = 0; i < limite; ++i) ws[i] += janela[static_cast<std::size_t>(i)];
    };

    auto ncc = [&](std::int64_t cand, std::int64_t templ, double eTempl, int passo) -> double {
        double num = 0.0;
        double eCand = 0.0;
        for (std::int64_t i = 0; i < nCorr; i += passo) {
            const double a = static_cast<double>(mono[static_cast<std::size_t>(cand + i)]);
            const double b = static_cast<double>(mono[static_cast<std::size_t>(templ + i)]);
            num += a * b;
            eCand += a * a;
        }
        const double denom = std::sqrt(eCand * eTempl);
        return (denom > 1e-12) ? (num / denom) : 0.0;
    };

    std::int64_t prevXBest = 0;
    bool primeiro = true;
    for (std::int64_t yPos = 0; yPos < secLen; yPos += Hs) {
        const std::int64_t xCenter = static_cast<std::int64_t>(std::llround(mapearSaidaParaEntrada(ancoras, static_cast<double>(yPos + Hs))));
        const std::int64_t xNom = std::clamp<std::int64_t>(xCenter - Hs, 0, maxInicioIn);
        std::int64_t xBest = xNom;
        if (!primeiro) {
            const std::int64_t xNatural = prevXBest + Hs;
            if (xNom == xNatural && xNatural <= maxInicioIn) {
                xBest = xNatural;
            } else if (xNatural >= 0 && xNatural + nCorr <= secLen) {
                double eTempl = 0.0;
                for (std::int64_t i = 0; i < nCorr; i += 2) {
                    const double b = static_cast<double>(mono[static_cast<std::size_t>(xNatural + i)]);
                    eTempl += b * b;
                }
                if (eTempl > 1e-10) {
                    const std::int64_t lo = std::max<std::int64_t>(0, xNom - deltaMax);
                    const std::int64_t hi = std::min<std::int64_t>(maxInicioIn, xNom + deltaMax);
                    std::int64_t coarseBest = xNom;
                    double bestScore = -2.0;
                    for (std::int64_t cand = lo; cand <= hi; cand += 2) {
                        const double score = ncc(cand, xNatural, eTempl, 2) -
                                             1e-4 * static_cast<double>(std::abs(cand - xNom)) / static_cast<double>(deltaMax);
                        if (score > bestScore) {
                            bestScore = score;
                            coarseBest = cand;
                        }
                    }
                    double eTemplFull = 0.0;
                    for (std::int64_t i = 0; i < nCorr; ++i) {
                        const double b = static_cast<double>(mono[static_cast<std::size_t>(xNatural + i)]);
                        eTemplFull += b * b;
                    }
                    const std::int64_t rLo = std::max(lo, coarseBest - 2);
                    const std::int64_t rHi = std::min(hi, coarseBest + 2);
                    xBest = coarseBest;
                    double bestFine = -2.0;
                    for (std::int64_t cand = rLo; cand <= rHi; ++cand) {
                        const double score = ncc(cand, xNatural, eTemplFull, 1) -
                                             1e-4 * static_cast<double>(std::abs(cand - xNom)) / static_cast<double>(deltaMax);
                        if (score > bestFine) {
                            bestFine = score;
                            xBest = cand;
                        }
                    }
                }
            }
        }
        acumularQuadros(yPos, xBest);
        prevXBest = xBest;
        primeiro = false;
    }

    for (std::int32_t c = 0; c < canais; ++c) {
        float *dst = voz.canal(c) + secIni;
        const auto &src = out[static_cast<std::size_t>(c)];
        for (std::int64_t i = 0; i < secLen; ++i) {
            const double w = winSum[static_cast<std::size_t>(i)];
            if (w > 1e-4) {
                dst[i] = static_cast<float>(src[static_cast<std::size_t>(i)] / w);
            }
        }
    }
}

}  // namespace

void microQuantizarVoz(Audio &voz, const Plano &plano, const Grade &grade, double maxDeslocamentoMs,
                       double capturaMs, double forca, RelatorioVozMicroQuant *relatorio) {
    RelatorioVozMicroQuant info;
    if (voz.amostras <= 0 || voz.canais <= 0 || grade.sr <= 0 || !(grade.bpm > 0.0)) {
        if (relatorio) *relatorio = info;
        return;
    }

    const int sr = static_cast<int>(grade.sr);
    const double maxMs = std::max(0.0, maxDeslocamentoMs);
    const double capMs = std::max(0.0, capturaMs);
    const double fClamped = std::clamp(forca, 0.0, 1.0);
    if (!(maxMs > 0.0) || !(capMs > ZONA_MORTA_S * 1000.0) || !(fClamped > 0.0)) {
        if (relatorio) *relatorio = info;
        return;
    }

    const Grade gradeReta{grade.bpm, grade.sr, 0.0};
    double somaAbsAjustadaMs = 0.0;

    int compassoInicio = 0;
    for (const auto &secao : plano.secoes) {
        const std::int64_t secIni = std::clamp<std::int64_t>(gradeReta.amostra(compassoInicio), 0, voz.amostras);
        const std::int64_t secFim = std::clamp<std::int64_t>(gradeReta.amostra(compassoInicio + secao.compassos), secIni, voz.amostras);
        const int compIni = compassoInicio;
        compassoInicio += secao.compassos;

        if (secao.vocal != ModoVocal::normal && secao.vocal != ModoVocal::loop) continue;
        const std::int64_t secLen = secFim - secIni;
        if (secLen < static_cast<std::int64_t>(0.25 * sr)) continue;

        std::vector<float> mono(static_cast<std::size_t>(secLen), 0.0f);
        float pico = 0.0f;
        for (std::int64_t i = 0; i < secLen; ++i) {
            double s = 0.0;
            for (std::int32_t c = 0; c < voz.canais; ++c) s += static_cast<double>(voz.canal(c)[secIni + i]);
            const float m = static_cast<float>(s / static_cast<double>(voz.canais));
            mono[static_cast<std::size_t>(i)] = m;
            pico = std::max(pico, std::abs(m));
        }
        if (pico < 1e-5f) continue;

        Audio fatia(1, secLen, static_cast<double>(sr));
        std::copy(mono.begin(), mono.end(), fatia.canal(0));
        const Audio monoOnset = dsp::converter(fatia, SR_ONSET, 1);
        if (monoOnset.amostras < HOP_ONSET * 4) continue;

        librosa::OpcoesOnsetStrength opForca;
        opForca.sr = SR_ONSET;
        opForca.hop_length = HOP_ONSET;
        const auto envelope = librosa::onset_strength(monoOnset.canal(0), static_cast<std::size_t>(monoOnset.amostras), opForca);
        if (envelope.empty()) continue;

        librosa::OpcoesOnsetDetect opDet;
        opDet.sr = SR_ONSET;
        opDet.hop_length = HOP_ONSET;
        const auto picos = librosa::onset_detect(envelope, opDet);
        if (picos.empty()) continue;

        const auto quadros = librosa::onset_backtrack(picos, envelope);
        const double maxEnv = *std::ranges::max_element(envelope);
        const double p95Env = percentil(envelope, 95.0);
        const double limiarEnv = std::max(0.25 * p95Env, 0.20 * maxEnv);
        const double limiarRmsAtaque = 0.12 * static_cast<double>(pico);

        struct CandidatoAtaque {
            std::int64_t pos = 0;
            double forca = 0.0;
        };
        std::vector<CandidatoAtaque> brutos;
        for (std::size_t i = 0; i < picos.size() && i < quadros.size(); ++i) {
            const std::int64_t qPico = picos[i];
            const std::int64_t qBack = quadros[i];
            if (qPico < 0 || static_cast<std::size_t>(qPico) >= envelope.size()) continue;
            const double e = envelope[static_cast<std::size_t>(qPico)];
            if (e < limiarEnv) continue;
            const std::int64_t iniWin = std::clamp<std::int64_t>(
                static_cast<std::int64_t>(std::llround(static_cast<double>(qBack * HOP_ONSET) * static_cast<double>(sr) / SR_ONSET)),
                0, secLen - 1);
            const std::int64_t fimWin = std::clamp<std::int64_t>(
                static_cast<std::int64_t>(std::llround(static_cast<double>((qPico + 1) * HOP_ONSET) * static_cast<double>(sr) / SR_ONSET)),
                iniWin + 1, secLen);

            // Refina a posição exata do ataque na escala de 2 ms para eliminar viés de quantização (11,6 ms) do onset_backtrack.
            const std::int64_t passoRef = std::max<std::int64_t>(1, static_cast<std::int64_t>(std::llround(0.002 * sr)));
            double rmsPico = 0.0;
            for (std::int64_t p = iniWin; p < fimWin; p += passoRef) {
                const std::int64_t pFim = std::min(p + passoRef, fimWin);
                double soma = 0.0;
                for (std::int64_t k = p; k < pFim; ++k) {
                    const double v = static_cast<double>(mono[static_cast<std::size_t>(k)]);
                    soma += v * v;
                }
                rmsPico = std::max(rmsPico, std::sqrt(soma / static_cast<double>(std::max<std::int64_t>(1, pFim - p))));
            }
            if (rmsPico < limiarRmsAtaque) continue;
            std::int64_t pos = iniWin;
            const double corte = 0.25 * rmsPico;
            for (std::int64_t p = iniWin; p < fimWin; p += passoRef) {
                const std::int64_t pFim = std::min(p + passoRef, fimWin);
                double soma = 0.0;
                for (std::int64_t k = p; k < pFim; ++k) {
                    const double v = static_cast<double>(mono[static_cast<std::size_t>(k)]);
                    soma += v * v;
                }
                if (std::sqrt(soma / static_cast<double>(std::max<std::int64_t>(1, pFim - p))) >= corte) {
                    pos = p;
                    break;
                }
            }
            brutos.push_back({pos, e});
        }

        const std::int64_t minEspaco = static_cast<std::int64_t>(std::llround(ESPACO_MIN_ATAQUES_S * sr));
        std::vector<CandidatoAtaque> limpos;
        for (const auto &c : brutos) {
            if (!limpos.empty() && c.pos - limpos.back().pos < minEspaco) {
                if (c.forca > limpos.back().forca) limpos.back() = c;
            } else {
                limpos.push_back(c);
            }
        }
        info.ataquesDetectados += static_cast<int>(limpos.size());

        std::vector<AncoraWsola> ancoras;
        ancoras.push_back({0, 0, true});
        bool mudouAlgum = false;
        for (const auto &atq : limpos) {
            const std::int64_t gPos = secIni + atq.pos;
            const std::int64_t gAlvo = semicolcheiaMaisProxima(gradeReta, compIni, secao.compassos, gPos);
            const double erroS = static_cast<double>(gAlvo - gPos) / static_cast<double>(sr);
            const double absErroMs = std::abs(erroS) * 1000.0;
            if (std::abs(erroS) <= ZONA_MORTA_S || absErroMs > capMs) continue;

            const double deltaS = std::clamp(fClamped * erroS, -maxMs / 1000.0, maxMs / 1000.0);
            const std::int64_t delta = static_cast<std::int64_t>(std::llround(deltaS * static_cast<double>(sr)));
            if (delta == 0) continue;

            const std::int64_t outPos = std::clamp<std::int64_t>(atq.pos + delta, 1, secLen - 1);
            ancoras.push_back({atq.pos, outPos, false});
            mudouAlgum = true;
            ++info.ataquesAjustados;
            const double shiftMs = std::abs(static_cast<double>(outPos - atq.pos)) / static_cast<double>(sr) * 1000.0;
            somaAbsAjustadaMs += shiftMs;
            info.deslocamentoMaximoMs = std::max(info.deslocamentoMaximoMs, shiftMs);
        }
        if (!mudouAlgum) continue;

        ancoras.push_back({secLen, secLen, true});
        std::ranges::sort(ancoras, [](const AncoraWsola &a, const AncoraWsola &b) { return a.inPos < b.inPos; });

        // Insere âncoras fixas em vales de silêncio entre ataques espaçados (>= 120 ms) para isolar frases e evitar propagar estiramento.
        const auto vales = detectarValesDeSilencio(mono, sr);
        const std::int64_t folga = static_cast<std::int64_t>(std::llround(0.040 * sr));
        const std::int64_t minGap = static_cast<std::int64_t>(std::llround(0.120 * sr));
        std::vector<AncoraWsola> comVales;
        comVales.reserve(ancoras.size() + vales.size());
        for (std::size_t i = 0; i < ancoras.size(); ++i) {
            comVales.push_back(ancoras[i]);
            if (i + 1 < ancoras.size() && ancoras[i + 1].inPos - ancoras[i].inPos >= minGap) {
                const std::int64_t midMin = ancoras[i].inPos + folga;
                const std::int64_t midMax = ancoras[i + 1].inPos - folga;
                const auto it = std::ranges::find_if(vales, [&](std::int64_t v) { return v >= midMin && v <= midMax; });
                if (it != vales.end()) comVales.push_back({*it, *it, true});
            }
        }
        std::ranges::sort(comVales, [](const AncoraWsola &a, const AncoraWsola &b) { return a.inPos < b.inPos; });
        imporRazaoLocal(comVales, secLen);

        aplicarWsolaSecao(voz, secIni, secFim, mono, comVales, sr);
    }

    if (info.ataquesAjustados > 0) {
        info.deslocamentoMedioMs = somaAbsAjustadaMs / static_cast<double>(info.ataquesAjustados);
    }
    if (relatorio) *relatorio = info;
}

void registrar_voz_micro_quant(Catalogo &catalogo) {
    DefinicaoDeFlag flag;
    flag.id = std::string(F_VOZ_MICRO_QUANT);
    // Fixa de 22 a 25/12/2026. Voltou a experimental, que o app não liga: puxar cada sílaba por conta própria muda a distância entre vizinhas e
    // desfaz o fraseado do cantor, mesmo com o BPM do remix igual ao da original.
    flag.estado = EstadoDaFlag::experimental;
    flag.sintomas = {1};
    flag.buses = {"vocal", "master"};
    catalogo.push_back(std::move(flag));
}

}  // namespace remix::flags
