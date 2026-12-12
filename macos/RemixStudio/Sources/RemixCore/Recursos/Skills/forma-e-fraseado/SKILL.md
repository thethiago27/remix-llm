---
name: forma-e-fraseado
description: Como dividir o remix em seções que fecham frases de 8, 16 e 32 compassos, sustentar o drop e escolher e alternar as fontes da voz (refrão, verso). Use ao montar a sequência de seções, ao escolher compassos e fonte, ou quando o lint apontar L-FRASE-8, L-DROP-CURTO ou L-FONTE-REPETIDA. Não cobre o efeito dominante do build (tensao-e-drop) nem o nível das seções (loudness-e-dinamica).
license: uso pessoal
metadata:
  versao: "0.2.0"
  revisado_em: "2026-12-11"
  sintomas: "arranjo-sem-tensao"
  ferramentas: "inspecionar_analise lint_musical"
---

# Forma e fraseado

## Quando usar

- Ao montar a lista de `secoes` e o tamanho de cada uma.
- Quando o lint apontar `L-FRASE-8`, `L-DROP-CURTO` ou `L-FONTE-REPETIDA`.
- Quando o pedido falar de forma, de duração ou de "a música não anda".

## O que fazer

### Frases de 8 compassos

- Dê a cada seção que não é breque um comprimento em múltiplos de 8 compassos: 8, 16 ou 32; na música de pista, as seções e as transições se agrupam assim [validado · a validar · F10, F14, F15 · calibrável: L-FRASE-COMPASSOS]
- Um breque pode ter `compassos: 4`; a seção que vem depois dele começa na cabeça de uma frase [heurística · a validar · F3]
- O lint trata seção com breque no nome como pausa da frase, fora dos múltiplos de 8 compassos; o campo `breque` do formato dois, com tempos e cauda, é assunto de efeitos-e-transicoes [heurística · F101, F113 · calibrável: L-FRASE-COMPASSOS]

### Drop sustentado

- Dê ao drop pelo menos 8 compassos e nunca menos que o build que vem antes: a tensão do build ainda sobe nos primeiros segundos do drop e só depois se desfaz [heurística · a validar · F38 · calibrável: L-DROP-MIN]

### Forma de pista

- Monte a pista em ondas: intro sem voz, build, drop com o refrão, break mais vazio, segundo build e drop, outro sem voz [heurística · F14, F103]
- Faça o segundo par de build e drop mais intenso que o primeiro: mais camadas no drop, não mais efeitos no build [heurística · F35]
- Entre dois drops, deixe um break ou um verso com menos camadas, para o drop seguinte ter de onde subir [heurística · F14]

### Escolha e rodízio das fontes

- Ponha nos drops a fonte do refrão: a seção da original que se repete, com mais energia e voz alta [heurística · F103]
- Use a mesma fonte vocal em no máximo 3 seções; alterne refrão e verso entre os drops e use outra fonte no break [heurística · F101 · calibrável: L-FONTE-MAX]
- Prefira seções do remix do mesmo tamanho da fonte ou menores: a voz é cortada nas pausas dela [heurística · F103]

## O que evitar

- Seções de `compassos: 12` ou `compassos: 4` fora de breque: em "Guess" de 27/11, 5 das 10 seções ficaram fora de múltiplos de 8, e em "Hot & Sexy", 3 das 9 [heurística · F101, F102 · calibrável: L-FRASE-COMPASSOS]
- Um drop mais curto que o build que vem antes dele [heurística · calibrável: L-DROP-MIN]
- A mesma fonte em quatro seções, como `S4` em "Guess" (`build_1`, `drop_1`, `breque_final` e `drop_final`) [heurística · F102 · calibrável: L-FONTE-MAX]

## Exemplos

- `exemplos/ruim-guess-frases.json`: os tamanhos das seções de "Guess" de 27/11, com cinco fora de múltiplos de 8 e `S4` em quatro seções.
- `exemplos/bom-frases-de-8.json`: a mesma forma, corrigida: frases de 8 e 16, um breque de 4 e as fontes alternadas.
- `references/evidencias.md`: os estudos por trás das frases de 8 e do drop sustentado, com as ressalvas.

## Como conferir

- `lint_musical`: `L-FRASE-8`, `L-DROP-CURTO` e `L-FONTE-REPETIDA` somem.
- `inspecionar_analise(secoes)`: a energia e a voz de cada seção da original, para escolher o refrão e o verso.
- Some os `compassos`: o total muda quando você corrige as frases; confira que a forma ainda cabe no pedido.

## Fontes

F3, F10, F14, F15, F35, F38, F101, F102, F103, F113
