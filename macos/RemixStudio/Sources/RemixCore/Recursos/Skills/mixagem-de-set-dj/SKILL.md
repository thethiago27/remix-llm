---
name: mixagem-de-set-dj
description: Conduz a montagem, a revisão e a composição de um set DJ no motor de transições do app. Cobre os estilos de transição, harmonia Camelot, zona solo, efeitos, loops, remixes e camadas do Catálogo. Use só nas sessões de Set (Revisor, Compositor e Planejador do Set); remix de faixa única não usa esta skill.
license: uso pessoal
metadata:
  versao: "0.4.0"
  revisado_em: "2026-12-24"
  ferramentas: "inspect_plan audit_mix list_tracks update_transition update_track_cues add_track_fx set_loop read_track_analysis pair_compatibility reorder_tracks propose_plan list_library add_track remove_track replace_track remix_options create_remix open_remix finish_remix discard_remix search_loops add_loop_layer remove_loop_layer check_render"
---

# Mixagem de set DJ

## Quando usar

- Ao revisar ou compor um set e o auditor apontar `HARMONIC_CLASH`, `BPM_GAP_LARGE`, `BASS_CLASH`, `VOCAL_CLASH` ou `STYLE_REPETITION`.
- Ao receber achados do áudio do render (`RENDER_LEVEL_DIP`, `RENDER_SOLO_HOLE`, `RENDER_BASS_BUILDUP`).
- Ao escolher o estilo e a duração de uma transição entre duas faixas.
- Ao posicionar efeitos, loops e cortes dentro de uma faixa, sem invadir as janelas de transição.

## O que fazer

### Estilos de transição

- Use `bass_swap` como padrão entre faixas eletrônicas de groove estável: o grave de A sai e o de B entra no ponto de troca, com o EQ LR4 [manual · direta · F115]
- Use `eq_blend` quando as duas faixas são compatíveis e o groove é estável; o blend longo dá tempo para as camadas de A e B conviverem [heurística · F10, F115]
- Use `filter_sweep` quando a diferença de andamento é moderada ou a percussão é pouca; o filtro de cor tira A e traz B [manual · direta · F115]
- Use `echo_out` para uma saída limpa por delay sincronizado quando as vozes colidiriam ou os andamentos estão distantes [manual · direta · F115]
- Use `drop_swap` ou `riser_drop_swap` para entregar o drop de B exatamente no `swap_beat` [manual · direta · F115]
- Use `stem_vocal_bridge` ou o modo de stems `vocal_mashup_a` só quando a faixa tem stems; sem eles o motor ignora o modo [manual · direta · F115]
- Use `vinyl_brake_cut` e `backspin_cut` só como saída curta de uma transição, nunca no meio do trecho solo [manual · direta · F115]

### Harmonia e energia

- Prefira pares de tons Camelot iguais, relativos (A e B do mesmo número) ou vizinhos; um par distante gera `HARMONIC_CLASH` e pede corte curto ou `pitch_shift_semitones` [manual · direta · F115]
- Mantenha `pitch_shift_semitones` em `-1`, `0` ou `+1`; acima disso o auditor avisa `PITCH_SHIFT_EXCESSIVE` por causa dos artefatos [manual · direta · F115]
- Siga o arco de energia pedido (`warmup_peak_cooldown`, `ascending`, `club_peak`, `chill` ou `keep_order`) ao ordenar as faixas com `reorder_tracks` [manual · direta · F115]
- Com andamentos diferentes, use a rampa `s_curve`: na `constant` a faixa que entra salta de andamento no fim (`TEMPO_JUMP`); acima de `9%` de esticamento o auditor avisa `DECK_STRETCH_EXCESSIVE` [manual · direta · F115]
- Com andamentos muito distantes, encurte a transição ou use `echo_out` ou `filter_sweep` em vez de um blend longo [manual · direta · F115]
- Não cruze o fim que apaga de uma faixa com a pausa antes do drop da outra: o auditor avisa `WINDOW_LEVEL_DIP` [manual · direta · F115]
- Transições longas que seguem a frase musical (blocos de `32` batidas) são as mais comuns em mixes reais [validado · a validar · F10]

### Zona solo, efeitos e loops

- Posicione `cue_in`, `cue_out` e cortes no primeiro tempo de um compasso; o auditor avisa `CUE_IN_NOT_BAR_ALIGNED`, `CUE_OUT_NOT_BAR_ALIGNED` e `CUT_NOT_BAR_ALIGNED` [manual · direta · F115]
- Mantenha efeitos e loops dentro do trecho solo, entre o fim da transição de entrada e o começo da de saída [manual · direta · F115]
- Não use `vinyl_brake`, `backspin`, `echo_out` nem `spiral_echo` no trecho solo: eles silenciam o sinal seco [manual · direta · F115]
- No trecho solo, separe os efeitos: dois ao mesmo tempo geram `SOLO_FX_OVERLAP` [manual · direta · F115]
- Um efeito de tensão (`filter_sweep`, `beat_repeat`, `slip_roll`) acaba no primeiro tempo de um drop; no meio dele abre um buraco e o auditor avisa `FX_NOT_RESOLVED` [manual · direta · F115]
- O loop de saída vem de até `64` batidas antes da janela e toca com a força do trecho que substitui; senão o auditor avisa `LOOP_FAR` ou `LOOP_WEAK` [manual · direta · F115]
- Deixe pelo menos `12` batidas de solo em cada faixa; abaixo disso o auditor avisa `SOLO_TOO_SHORT` [manual · direta · F115]

### Remixes e loops do Catálogo

- Antes de um remix, tente ordem, estilo de transição, cue, pitch e loop; crie um remix quando andamento, tom, energia ou forma da faixa não casam com os vizinhos [manual · direta · F115]
- No `brief` de `create_remix`, diga a função no set, o BPM e o tom dos vizinhos, a intro e o outro mixáveis em compassos, a energia, o que manter da voz e o papel do grave [manual · direta · F115]
- Troque a original pelo remix com `replace_track` antes de refinar: ele remonta as transições [manual · direta · F115]
- Use `add_loop_layer` de percussão ou textura para segurar o groove de uma passagem vazia; o auditor avisa `LOOP_LAYER_BASS`, `LOOP_LAYER_HARMONIC_CLASH` e `LOOP_LAYERS_EXCESSIVE` [manual · direta · F115]

## O que evitar

- Repetir o mesmo estilo em três transições seguidas; varie com `eq_blend`, `filter_sweep` ou `loop_out_blend` [manual · direta · F115]
- Editar o plano sem rodar `audit_mix` antes e depois: a nota do auditor é o critério da revisão [manual · direta · F115]
- Encerrar sem chamar `propose_plan` com o resumo do que mudou e por quê [manual · direta · F115]

## Exemplos

- `exemplos/bom-bass-swap-com-troca-no-meio.json`: transição de `16` batidas com a troca de grave na metade.

## Como conferir

- `audit_mix`: a nota deve subir e os avisos de transição e de zona solo devem sumir.
- `check_render`: nas transições mudadas, nenhum achado `RENDER_*` que dependa do plano; um achado do render em si vai no resumo.
- `pair_compatibility`: confira o par de tons e de andamentos antes de trocar o estilo.
- `inspect_plan`: confirme que cada `swap_beat` fica entre `1` e a duração da transição menos `1`.

## Fontes

F10, F115
