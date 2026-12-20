# Conhecimento de DJ do Revisor e do Compositor

Cada seção `## id — título` vira um trecho do RAG local; a linha `tags:` logo abaixo do título vira as tags do trecho.

## transicoes — Estilos de transição do motor v2
tags: transição, bass_swap, eq_blend, filter_sweep, echo_out, drop_swap, stem_vocal_bridge
- `bass_swap`: troca de graves no compasso ou na frase com o EQ LR4; é o padrão para beatmatch eletrônico.
- `eq_blend`: blend longo (32 batidas ou mais) quando a similaridade TIV é de 0,70 ou mais e as duas faixas têm groove estável.
- `filter_sweep`: varredura do filtro de cor (HPF saindo, LPF entrando) para diferenças moderadas de BPM ou pouca percussão.
- `echo_out`: saída limpa por delay sincronizado (3/4 ou 1/2 batida) para evitar choque de vozes ou grande diferença de BPM.
- `drop_swap` e `riser_drop_swap`: entregam o drop de B no ponto de troca (`swap_beat`).
- `vinyl_brake_cut` e `backspin_cut`: só como `fx_out` de transição curta, nunca na zona solo.
- `stem_vocal_bridge` e `vocal_mashup_a`: mantêm a voz de A sobre o instrumental de B; precisam dos stems da faixa.
- Evite 3 transições seguidas com o mesmo estilo fora do modo `subtle`.

## harmonia-e-energia — Harmonia Camelot e arco de energia
tags: camelot, tom, energia, arco, pitch_shift, bpm, sequenciamento
- Compatibilidade Camelot: mesmo código (1,0), relativa A↔B (0,94), um passo (0,92), dois passos para cima como impulso de energia (0,80).
- Prefira `pitch_shift_semitones` entre -1 e +1; acima disso aparecem artefatos de formantes.
- Arcos de energia: `warmup_peak_cooldown`, `ascending`, `club_peak`, `chill` e `keep_order`.
- Com BPMs muito distantes (custo de esticamento acima de 9%), encurte a transição ou use `echo_out` ou `filter_sweep`.

## fx-e-loops — Efeitos solo, loops e alinhamento de compasso
tags: fx, loop, solo, compasso, alinhamento, vinyl_brake, noise_riser
- Todo `cue_in`, `cue_out` e corte interno deve cair no downbeat de um compasso.
- Efeitos e loops solo ficam estritamente dentro de `[cue_in + tr_in .. cue_out - tr_out]`.
- Proibidos na zona solo: `vinyl_brake`, `backspin`, `echo_out` e `spiral_echo` (silenciam o sinal seco).
- Camadas seguras na zona solo: `noise_riser` e `sub_drop`.
- Deixe pelo menos 12 batidas de solo em cada faixa antes da próxima virada.