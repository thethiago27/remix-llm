// F-FX-SEM-SUB (tarefa 34.10, Componente 12): os efeitos sem o sub-grave. A sirene e o riser e o molhado (eco e reverb) dos chops e dos sintes
// perdem o que fica abaixo de `L-FX-SEM-SUB-CROSSOVER-HZ`; o seco dos chops e dos sintes não muda. Buses `fx`, `sintes`, `chops` e master: os
// ganhos dos chops e dos sintes saem da versão sem a flag, e a voz e os efeitos seguem os ganhos da música sem a flag (renderizador.cpp), para a
// flag só mudar o que declara (Propriedade 28). O impacto fica de fora: o sub dele é o golpe do drop, de propósito.
#pragma once

#include <string_view>

#include "comum/audio.hpp"
#include "render/flags/flags.hpp"

namespace remix::flags {

inline constexpr std::string_view F_FX_SEM_SUB = "F-FX-SEM-SUB";

// O áudio menos o grave dele, no lugar: o grave é um Butterworth de 2ª ordem ida e volta no crossover (|H|², sem fase), então o que sai fica
// 6 dB abaixo no crossover e cai 24 dB por oitava abaixo dele, sem mudar a fase do resto.
void tirarOSub(Audio &audio, double crossoverHz, int sr);

// `saida` é a saída de uma cadeia que termina em eco e reverb, lineares; `seco` é o sinal que entrou neles, e `ganhoDoSeco`, o quanto dele
// atravessa os dois sem atraso (o seco do Delay vezes o do Reverb). saida - seco · ganhoDoSeco é o molhado, e dele sai o grave do crossover.
void tirarOSubDoMolhado(Audio &saida, const Audio &seco, double ganhoDoSeco, double crossoverHz, int sr);

void registrar_fx_sem_sub(Catalogo &catalogo);

}  // namespace remix::flags
