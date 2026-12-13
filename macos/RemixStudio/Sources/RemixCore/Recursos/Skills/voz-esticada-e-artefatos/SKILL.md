---
name: voz-esticada-e-artefatos
description: Como escolher o BPM do remix pela razão de esticamento da voz, quando transpor, como usar stutter, loop e chops sem picotar a voz e onde a separação de fontes aparece. Use ao escolher bpm e transpor_semitons, ao usar vocal stutter ou loop e chops, quando o lint apontar L-ESTICAMENTO ou quando o verificador reprovar V-EMENDAS. Não cobre trava da grade nem swing; isso é tempo-e-groove.
license: uso pessoal
metadata:
  versao: "0.3.0"
  revisado_em: "2026-12-13"
  sintomas: "artefatos"
  ferramentas: "inspecionar_analise previa_secoes verificar_plano"
---

# Voz esticada e artefatos

## Quando usar

- Ao escolher `bpm` e `transpor_semitons`.
- Ao usar `vocal` "stutter" ou "loop", `loop_compassos` e `chops`.
- Quando o lint apontar `L-ESTICAMENTO` ou o verificador reprovar `V-EMENDAS`.

## O que fazer

### Razão de esticamento

- Escolha o `bpm` do remix entre 0,9 e 1,1 do BPM da original: fora dessa faixa, o desconforto de quem ouve sobe [validado · a validar · F86 · calibrável: L-ESTICAMENTO-MIN, L-ESTICAMENTO-MAX]
- Quando o gênero pede um BPM fora da faixa, prefira o BPM mais perto da original dentro do gênero a esticar a voz [heurística · F86, F103]

### Transposição

- Use `transpor_semitons` só para casar o tom; cada semitom a mais na voz separada soma artefato [heurística · F101, F103]
- Nos `chops`, prefira graus perto das notas que a voz já canta: o motor limita quanto cada sílaba pode subir ou descer [heurística · calibrável: L-CHOPS-LIMITE-SEMITONS]

### Stutter, loop e chops

- Use `vocal` "stutter" e "loop" só em build ou breque, com `loop_compassos` de `1`, `2` ou `4`: cortes alinhados à batida e em potências de dois emendam melhor [heurística · a validar · F69]
- `gate_ritmico` (paleta dois) corta harmonia e sintes, não a voz; ele não protege sílaba picotada, então mantenha stutter e loop fora do drop como acima [manual · direta · F113]

### Onde a separação aparece

- A voz vem de separação de fontes e tem vazamento: não a deixe sozinha num trecho longo, e não a exponha sem base num drop [heurística · F22, F103]
- Evite cortar ou trocar de seção no meio de uma frase da voz; prefira as bordas das frases [validado · a validar · F17]
- Com `F-REVERB-ESTUDIO` ligada neste job, `reverb` na raiz (`sala`, `pre_delay_ms` de `0` a `80` e `mono_maker_hz` de `40` a `250`) troca o reverb metálico por um tanque FDN modulado com pré-atraso que separa a voz da cauda [manual · direta · F113]
- Com `F-COMP-ESTUDIO` ligada neste job, o compressor Opto com Stereo Link nivela a voz com soltura natural em dois estágios sem precisar de campo no plano [manual · direta · F113]

## O que evitar

- Esticar a voz para cair num BPM de gênero, como levar uma original de 100 BPM a 128 (razão de 1,28) [heurística · calibrável: L-ESTICAMENTO-MAX]
- `vocal` "stutter" num drop: o drop pede a frase inteira do refrão [heurística · F103]

## Exemplos

- `exemplos/ruim-esticar-demais.json`: um plano que leva a voz para fora da faixa de esticamento para caber no gênero.
- `exemplos/bom-bpm-perto-da-original.json`: o mesmo pedido com o BPM perto da original.

## Como conferir

- `inspecionar_analise(esticamento)`: a razão de esticamento por seção; `inspecionar_analise(frases_vocais)`: onde as frases da voz começam e acabam.
- `previa_secoes`: `emendas_queda_db_mediana` (a queda do envelope da voz nas emendas).
- `verificar_plano`: `V-EMENDAS` passa (limiar `L-EMENDA-QUEDA-MAX-DB`).

## Fontes

F17, F22, F69, F86, F101, F103, F113
