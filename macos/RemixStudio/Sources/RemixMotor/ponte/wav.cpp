// rm_audio_gravar_wav (tarefa 6.7): WAV PCM de 16 ou 24 bits, ou float32. A conversão float -> PCM reproduz a do libsndfile 1.2.2 que o
// soundfile 0.14 traz (a que gravou os WAV do Python): o valor vira int32 com `lrint(x * 2^31)`, saturado, e é deslocado para a
// profundidade com um shift aritmético (>> 16 ou >> 8). Medido contra o soundfile em 900 mil amostras: 0 divergências.
// (Não é a `lrint(x * 0x7FFF)` que a documentação do libsndfile sugere.) O arquivo é gravado num temporário e renomeado.
#include <unistd.h>

#include <algorithm>
#include <atomic>
#include <cerrno>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <filesystem>
#include <vector>

#include "comum/erros.hpp"
#include "comum/pcm.hpp"
#include "ponte/protecao.hpp"

namespace {

constexpr std::int64_t FRAMES_POR_BLOCO = 1 << 15;

// Sequência dos temporários de gravação: com o pid ela é única entre processos e, com o contador, entre threads do mesmo
// processo escrevendo no mesmo destino (só o pid colidia e as duas escritas se misturavam no mesmo arquivo).
std::atomic<std::uint64_t> sequencia_dos_temporarios{0};

void escrever_u16(std::vector<std::uint8_t> &v, std::uint16_t x) {
    v.push_back(static_cast<std::uint8_t>(x & 0xFF));
    v.push_back(static_cast<std::uint8_t>(x >> 8));
}
void escrever_u32(std::vector<std::uint8_t> &v, std::uint32_t x) {
    for (int i = 0; i < 4; ++i) v.push_back(static_cast<std::uint8_t>((x >> (8 * i)) & 0xFF));
}
void escrever_tag(std::vector<std::uint8_t> &v, const char *tag) { v.insert(v.end(), tag, tag + 4); }

struct Arquivo {
    std::FILE *f = nullptr;
    ~Arquivo() {
        if (f) std::fclose(f);
    }
};

// Apaga o temporário em toda saída que não seja o rename bem-sucedido: falha de escrita, de fflush ou de rename, e também uma exceção no
// meio (std::bad_alloc ao montar um bloco). Declarado antes do Arquivo, morre depois dele: o arquivo já está fechado quando é apagado.
// O nome é único (pid + sequência), então nunca apaga o temporário de outra gravação.
struct TemporarioDeGravacao {
    std::filesystem::path caminho;
    bool entregue = false;
    ~TemporarioDeGravacao() {
        if (!entregue) std::remove(caminho.c_str());
    }
};

}  // namespace

extern "C" RMStatus rm_audio_gravar_wav(const RMAudio *audio, const char *caminho, int32_t bits, RMTexto **erro) noexcept {
    return remix::proteger(erro, [&] {
        if (!audio || !caminho) throw remix::ErroDeEntrada("rm_audio_gravar_wav: áudio ou caminho ausente.");
        if (bits != 16 && bits != 24 && bits != 32) throw remix::ErroDeEntrada("rm_audio_gravar_wav: bits precisa ser 16, 24 ou 32 (float).");
        const auto &a = audio->audio;
        const std::filesystem::path destino(caminho);
        const bool flutuante = bits == 32;
        const std::int64_t bytes_por_amostra = bits / 8;
        const std::uint64_t bytes_de_dados = static_cast<std::uint64_t>(a.amostras) * static_cast<std::uint64_t>(a.canais) * static_cast<std::uint64_t>(bytes_por_amostra);
        if (bytes_de_dados > 0xFFFFFFFFull - 60) throw remix::ErroDeArquivo("Não foi possível gravar '" + destino.filename().string() + "': o áudio passa de 4 GB.");

        auto falha = [&](const std::string &motivo) { return remix::ErroDeArquivo("Não foi possível gravar '" + destino.filename().string() + "': " + motivo + "."); };
        const auto temporario = destino.parent_path() /
            ("." + destino.filename().string() + ".tmp-" + std::to_string(::getpid()) + "-" +
             std::to_string(sequencia_dos_temporarios.fetch_add(1, std::memory_order_relaxed)));
        TemporarioDeGravacao guarda{temporario};
        {
            Arquivo arq;
            arq.f = std::fopen(temporario.c_str(), "wb");
            if (!arq.f) throw falha(std::strerror(errno));
            std::vector<std::uint8_t> cab;
            const std::uint32_t taxa = static_cast<std::uint32_t>(std::llround(a.taxa));
            const std::uint16_t alinhamento = static_cast<std::uint16_t>(a.canais * bytes_por_amostra);
            const std::uint32_t tamanho_fmt = flutuante ? 18 : 16;
            const std::uint32_t tamanho_fact = flutuante ? 12 : 0;  // chunk "fact" (4 bytes de dados) é obrigatório para formatos não PCM
            escrever_tag(cab, "RIFF");
            escrever_u32(cab, static_cast<std::uint32_t>(4 + 8 + tamanho_fmt + tamanho_fact + 8 + bytes_de_dados));
            escrever_tag(cab, "WAVE");
            escrever_tag(cab, "fmt ");
            escrever_u32(cab, tamanho_fmt);
            escrever_u16(cab, flutuante ? 3 : 1);  // WAVE_FORMAT_IEEE_FLOAT ou WAVE_FORMAT_PCM
            escrever_u16(cab, static_cast<std::uint16_t>(a.canais));
            escrever_u32(cab, taxa);
            escrever_u32(cab, taxa * alinhamento);
            escrever_u16(cab, alinhamento);
            escrever_u16(cab, static_cast<std::uint16_t>(bits));
            if (flutuante) escrever_u16(cab, 0);  // cbSize
            if (flutuante) {
                escrever_tag(cab, "fact");
                escrever_u32(cab, 4);
                escrever_u32(cab, static_cast<std::uint32_t>(a.amostras));
            }
            escrever_tag(cab, "data");
            escrever_u32(cab, static_cast<std::uint32_t>(bytes_de_dados));
            if (std::fwrite(cab.data(), 1, cab.size(), arq.f) != cab.size()) throw falha(std::strerror(errno));

            std::vector<std::uint8_t> bloco;
            for (std::int64_t inicio = 0; inicio < a.amostras; inicio += FRAMES_POR_BLOCO) {
                const std::int64_t fim = std::min(a.amostras, inicio + FRAMES_POR_BLOCO);
                bloco.clear();
                bloco.reserve(static_cast<std::size_t>((fim - inicio) * a.canais * bytes_por_amostra));
                for (std::int64_t i = inicio; i < fim; ++i) {
                    for (int32_t c = 0; c < a.canais; ++c) {
                        const float x = a.canal(c)[i];
                        if (flutuante) {
                            std::uint32_t u;
                            std::memcpy(&u, &x, 4);
                            escrever_u32(bloco, u);
                        } else {
                            const std::int32_t v = remix::float_para_pcm(x, bits);
                            for (int b = 0; b < bits / 8; ++b) bloco.push_back(static_cast<std::uint8_t>((static_cast<std::uint32_t>(v) >> (8 * b)) & 0xFF));
                        }
                    }
                }
                if (std::fwrite(bloco.data(), 1, bloco.size(), arq.f) != bloco.size()) throw falha(std::strerror(errno));
            }
            if (std::fflush(arq.f) != 0) throw falha(std::strerror(errno));
        }
        std::error_code ec;
        std::filesystem::rename(temporario, destino, ec);
        if (ec) throw falha(ec.message());
        guarda.entregue = true;
    });
}
