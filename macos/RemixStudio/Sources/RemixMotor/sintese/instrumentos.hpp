// Instrumentos sintéticos: `tocar` (supersaw, pluck, piano e órgão), `nota_slap`, `caixa_de_rolo` e `impacto`. No fim, a paleta 2
// (tarefa 46.8).
// Cálculo em float64 como o NumPy, com uma ordem de operações fixa; as saídas são float32. As partes estocásticas
// (fase das serras do supersaw, martelo do piano, ruído da caixa e prato do impacto) usam o PCG64 com sementes fixas.
#pragma once

#include <array>
#include <cstdint>
#include <string>
#include <string_view>
#include <vector>

#include "comum/audio.hpp"
#include "sintese/sintese.hpp"  // SR

namespace remix::sintese {

// Os instrumentos da paleta 1, nesta ordem.
inline constexpr std::array<std::string_view, 4> INSTRUMENTOS = {"supersaw", "pluck", "piano", "orgao"};

// tocar(instrumento, notas, n, sr): um acorde (ou uma nota) de `n` amostras, estéreo. As notas são MIDI (podem ser
// fracionárias). Sem notas ou com n <= 0, devolve silêncio estéreo de max(n, 0) amostras, sem olhar o instrumento.
// Um instrumento fora de INSTRUMENTOS lança ErroDeEntrada.
Audio tocar(const std::string &instrumento, const std::vector<double> &notas, std::int64_t n, double sr = SR);

// nota_slap(midi, n, sr): baixo de FM com a puxada de afinação no ataque, mono. n <= 0 dá áudio vazio. `desvioSemitons` sobe a nota uma
// fração de semitom (F-AFINACAO-REFERENCIA, tarefa 36.15); 0 dá os mesmos bits de sempre.
Audio nota_slap(int midi, std::int64_t n, double sr = SR, double desvioSemitons = 0.0);

// caixa_de_rolo(sr, pitch_semitons): caixa curta (int(0,12 * sr) amostras) do rufar do build, mono e com pico em 1.
Audio caixa_de_rolo(double sr = SR, double pitch_semitons = 0.0);

// impacto(n, sr): sub que despenca de 90 para 35 Hz mais o prato de ruído aberto no estéreo. n <= 0 dá áudio estéreo vazio.
Audio impacto(std::int64_t n, double sr = SR);

// Paleta 2 (F-PALETA-2): instrumentos novos do motor, determinísticos (as fases são fixas). A guitarra é uma síntese
// saturada aproximada, não uma amostra real. A ordem acompanha o fim do enum Instrumento.
inline constexpr std::array<std::string_view, 6> INSTRUMENTOS_DA_PALETA_2 = {"pad", "stab", "lead", "acid", "sino", "guitarra"};

// tocar_paleta_2(instrumento, notas, n, sr, anterior, acento): como `tocar`, para a paleta 2. O pad, o stab e o sino somam as notas e dividem
// por max(1, √notas), como `tocar`; o lead e o acid são monofônicos e tocam só a nota mais aguda. `anterior` é a nota (MIDI) do toque anterior
// da mesma camada na seção, de onde o lead desliza (glide); negativa, sem glide. `acento` é o toque forte ('x') do acid: o filtro abre mais e
// fecha mais rápido. Sem notas ou com n <= 0, silêncio estéreo; fora da paleta 2, ErroDeEntrada.
Audio tocar_paleta_2(const std::string &instrumento, const std::vector<double> &notas, std::int64_t n, double sr = SR, double anterior = -1.0,
                     bool acento = true);

// nota_reese(midi, n, sr, desvioSemitons): o baixo reese do UK garage (paleta 2), duas serras desafinadas e um seno na fundamental,
// filtrados e saturados; mono, como os outros baixos. n <= 0 dá áudio vazio.
Audio nota_reese(int midi, std::int64_t n, double sr = SR, double desvioSemitons = 0.0);
// nota_baixo_eletrico: baixo elétrico sintético de palheta, com transiente curto, fundamental firme e harmônicos saturados.
Audio nota_baixo_eletrico(int midi, std::int64_t n, double sr = SR, double desvioSemitons = 0.0);

}  // namespace remix::sintese
