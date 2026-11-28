#include "librosa/conversoes.hpp"

#include <cctype>
#include <cmath>
#include <string_view>

#include "comum/erros.hpp"
#include "comum/numerico.hpp"

namespace remix::librosa {
namespace {

std::int64_t divisao_piso(std::int64_t a, std::int64_t b) {
    std::int64_t q = a / b;
    const std::int64_t r = a % b;
    if ((r != 0) && ((a < 0) != (b < 0))) --q;
    return q;
}

}  // namespace

std::int64_t frames_to_samples(std::int64_t frame, int hop_length, std::optional<int> n_fft) {
    if (hop_length <= 0) throw ErroDeEntrada("frames_to_samples: hop_length precisa ser positivo.");
    const std::int64_t offset = n_fft.has_value() ? (*n_fft / 2) : 0;
    return frame * static_cast<std::int64_t>(hop_length) + offset;
}

std::vector<std::int64_t> frames_to_samples(const std::vector<std::int64_t> &frames, int hop_length,
                                            std::optional<int> n_fft) {
    std::vector<std::int64_t> saida(frames.size());
    for (std::size_t i = 0; i < frames.size(); ++i) saida[i] = frames_to_samples(frames[i], hop_length, n_fft);
    return saida;
}

std::int64_t samples_to_frames(std::int64_t sample, int hop_length, std::optional<int> n_fft) {
    if (hop_length <= 0) throw ErroDeEntrada("samples_to_frames: hop_length precisa ser positivo.");
    const std::int64_t offset = n_fft.has_value() ? (*n_fft / 2) : 0;
    return divisao_piso(sample - offset, static_cast<std::int64_t>(hop_length));
}

std::vector<std::int64_t> samples_to_frames(const std::vector<std::int64_t> &samples, int hop_length,
                                            std::optional<int> n_fft) {
    std::vector<std::int64_t> saida(samples.size());
    for (std::size_t i = 0; i < samples.size(); ++i) saida[i] = samples_to_frames(samples[i], hop_length, n_fft);
    return saida;
}

double samples_to_time(std::int64_t sample, double sr) {
    if (sr <= 0.0) throw ErroDeEntrada("samples_to_time: sr precisa ser positivo.");
    return static_cast<double>(sample) / sr;
}

std::int64_t time_to_samples(double time, double sr) {
    if (sr <= 0.0) throw ErroDeEntrada("time_to_samples: sr precisa ser positivo.");
    return static_cast<std::int64_t>(time * sr);
}

double frames_to_time(std::int64_t frame, double sr, int hop_length, std::optional<int> n_fft) {
    return samples_to_time(frames_to_samples(frame, hop_length, n_fft), sr);
}

std::vector<double> frames_to_time(const std::vector<std::int64_t> &frames, double sr, int hop_length,
                                   std::optional<int> n_fft) {
    std::vector<double> saida(frames.size());
    for (std::size_t i = 0; i < frames.size(); ++i) saida[i] = frames_to_time(frames[i], sr, hop_length, n_fft);
    return saida;
}

std::int64_t time_to_frames(double time, double sr, int hop_length, std::optional<int> n_fft) {
    return samples_to_frames(time_to_samples(time, sr), hop_length, n_fft);
}

std::vector<std::int64_t> time_to_frames(const std::vector<double> &times, double sr, int hop_length,
                                         std::optional<int> n_fft) {
    std::vector<std::int64_t> saida(times.size());
    for (std::size_t i = 0; i < times.size(); ++i) saida[i] = time_to_frames(times[i], sr, hop_length, n_fft);
    return saida;
}

double hz_to_midi(double hz) {
    return 12.0 * (std::log2(hz) - std::log2(440.0)) + 69.0;
}

double midi_to_hz(double midi) {
    return 440.0 * std::pow(2.0, (midi - 69.0) / 12.0);
}

double note_to_midi(const std::string &note, bool round_midi) {
    if (note.empty()) throw ErroDeEntrada("note_to_midi: nota vazia.");
    const char letra = static_cast<char>(std::toupper(static_cast<unsigned char>(note[0])));
    int pitch = -1;
    switch (letra) {
        case 'C': pitch = 0; break;
        case 'D': pitch = 2; break;
        case 'E': pitch = 4; break;
        case 'F': pitch = 5; break;
        case 'G': pitch = 7; break;
        case 'A': pitch = 9; break;
        case 'B': pitch = 11; break;
        default: throw ErroDeEntrada("note_to_midi: formato inválido '" + note + "'.");
    }

    std::size_t pos = 1;
    int offset = 0;
    const std::string_view sv(note);
    while (pos < sv.size()) {
        const char c = sv[pos];
        if (c == '#') {
            offset += 1;
            ++pos;
        } else if (c == 'b' || c == '!') {
            offset -= 1;
            ++pos;
        } else if (sv.substr(pos, 3) == "\xE2\x99\xAF") {  // ♯
            offset += 1;
            pos += 3;
        } else if (sv.substr(pos, 3) == "\xE2\x99\xAD") {  // ♭
            offset -= 1;
            pos += 3;
        } else if (sv.substr(pos, 3) == "\xE2\x99\xAE") {  // ♮
            pos += 3;
        } else if (sv.substr(pos, 4) == "\xF0\x9D\x84\xAA") {  // 𝄪
            offset += 2;
            pos += 4;
        } else if (sv.substr(pos, 4) == "\xF0\x9D\x84\xAB") {  // 𝄫
            offset -= 2;
            pos += 4;
        } else {
            break;
        }
    }

    // Opcionalmente: oitava ([+-]?\d+) seguida de cents ([+-]\d+), igual a librosa.core.notation.NOTE_RE.
    // Quando só existe um grupo assinado após os acidentes (ex.: "C+20" ou "C-1"), a regex do librosa captura
    // o primeiro grupo em `octave` (greedy) porque `octave` vem antes de `cents` e aceita `[+-]?\d+`.
    int octave = 0;
    double cents = 0.0;

    auto ler_inteiro = [&](bool exige_sinal, int &out) -> bool {
        if (pos >= sv.size()) return false;
        std::size_t p = pos;
        int sinal = 1;
        if (sv[p] == '+' || sv[p] == '-') {
            sinal = (sv[p] == '-') ? -1 : 1;
            ++p;
        } else if (exige_sinal) {
            return false;
        }
        if (p >= sv.size() || !std::isdigit(static_cast<unsigned char>(sv[p]))) return false;
        int val = 0;
        while (p < sv.size() && std::isdigit(static_cast<unsigned char>(sv[p]))) {
            val = val * 10 + (sv[p] - '0');
            ++p;
        }
        out = sinal * val;
        pos = p;
        return true;
    };

    if (pos < sv.size()) {
        if (!ler_inteiro(false, octave)) {
            throw ErroDeEntrada("note_to_midi: formato inválido '" + note + "'.");
        }
    }
    if (pos < sv.size()) {
        int c_int = 0;
        if (!ler_inteiro(true, c_int)) {
            throw ErroDeEntrada("note_to_midi: formato inválido '" + note + "'.");
        }
        cents = static_cast<double>(c_int) * 1e-2;
    }
    if (pos != sv.size()) {
        throw ErroDeEntrada("note_to_midi: formato inválido '" + note + "'.");
    }

    const double valor = 12.0 * (static_cast<double>(octave) + 1.0) + static_cast<double>(pitch + offset) + cents;
    return round_midi ? arredondar_par(valor) : valor;
}

double note_to_hz(const std::string &note, bool round_midi) {
    return midi_to_hz(note_to_midi(note, round_midi));
}

std::vector<double> fft_frequencies(double sr, int n_fft) {
    if (sr <= 0.0 || n_fft <= 0) throw ErroDeEntrada("fft_frequencies: sr e n_fft precisam ser positivos.");
    const std::size_t n_bins = static_cast<std::size_t>(n_fft / 2 + 1);
    const double val = 1.0 / (static_cast<double>(n_fft) * (1.0 / sr));  // np.fft.rfftfreq(n=n_fft, d=1.0/sr)
    std::vector<double> freqs(n_bins);
    for (std::size_t k = 0; k < n_bins; ++k) freqs[k] = static_cast<double>(k) * val;
    return freqs;
}

double hz_to_mel(double hz, bool htk) {
    if (htk) {
        return 2595.0 * std::log10(1.0 + hz / 700.0);
    }
    constexpr double f_min = 0.0;
    constexpr double f_sp = 200.0 / 3.0;
    constexpr double min_log_hz = 1000.0;
    constexpr double min_log_mel = (min_log_hz - f_min) / f_sp;
    const double logstep = std::log(6.4) / 27.0;
    if (hz >= min_log_hz) {
        return min_log_mel + std::log(hz / min_log_hz) / logstep;
    }
    return (hz - f_min) / f_sp;
}

double mel_to_hz(double mel, bool htk) {
    if (htk) {
        return 700.0 * (std::pow(10.0, mel / 2595.0) - 1.0);
    }
    constexpr double f_min = 0.0;
    constexpr double f_sp = 200.0 / 3.0;
    constexpr double min_log_hz = 1000.0;
    constexpr double min_log_mel = (min_log_hz - f_min) / f_sp;
    const double logstep = std::log(6.4) / 27.0;
    if (mel >= min_log_mel) {
        return min_log_hz * std::exp(logstep * (mel - min_log_mel));
    }
    return f_min + f_sp * mel;
}

std::vector<double> mel_frequencies(int n_mels, double fmin, double fmax, bool htk) {
    if (n_mels <= 0) throw ErroDeEntrada("mel_frequencies: n_mels precisa ser positivo.");
    const double min_mel = hz_to_mel(fmin, htk);
    const double max_mel = hz_to_mel(fmax, htk);
    const auto mels = linspace(min_mel, max_mel, static_cast<std::int64_t>(n_mels), true);
    std::vector<double> hz(mels.size());
    for (std::size_t i = 0; i < mels.size(); ++i) hz[i] = mel_to_hz(mels[i], htk);
    return hz;
}

}  // namespace remix::librosa
