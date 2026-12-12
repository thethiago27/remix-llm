---
name: grave-808-e-kick
description: Como dividir o grave entre o kick e o baixo (808, sintetizado ou slap), com o dono do grave em cada seção, os padrões do kick e do 808, o volume, quando seguir o baixo original ou usar graus, e as peças da bateria original em bateria_pecas. Use ao escrever kick e baixo, ao escolher bateria_pecas, ou quando o lint apontar L-KICK-808 ou L-808-CONFIANCA ou o verificador reprovar V-GRAVE-SOMADO.
license: uso pessoal
metadata:
  versao: "0.2.0"
  revisado_em: "2026-12-11"
  sintomas: "grave-embolado choque-harmonico"
  ferramentas: "inspecionar_analise previa_secoes verificar_plano"
---

# Grave, 808 e kick

## Quando usar

- Ao escrever `kick`, `baixo.timbre`, `baixo.padrao`, `baixo.seguir_original` e `baixo.volume`.
- Quando o lint apontar `L-KICK-808` ou `L-808-CONFIANCA`.
- Quando o verificador reprovar `V-GRAVE-SOMADO`, ou a prévia mostrar o grave puxando o limiter.

## O que fazer

### Dono do grave

- Em cada seção, dê o grave a um dono só: o kick ou o baixo (`808`, `sintetizado` ou `slap`); com o campo `grave`, diga quem é em `grave.dono` [heurística · F101 · calibrável: L-GRAVE-SOMA-MENOS-808-MAX-DB]
- O campo `grave` só vale com a flag `F-GRAVE-DUCK` ligada; sem ela, o motor avisa e ignora o campo, então escreva também padrões que não se atropelem [heurística · F101]
- Se usar `grave.ducking`, use só com `grave.dono` em `kick`, `808` ou `baixo`; com dono compartilhado, a validação recusa o campo [manual · direta · F113]

### Padrões do kick e do 808

- Não copie no `808` o padrão do kick: ponha o `808` nos espaços entre os kicks, ou com notas mais longas e mais raras [heurística · F101]
- Se o estilo pede o `808` junto do kick, como no funk, diga o dono em `grave.dono` e baixe o `volume` do que não é dono [heurística · F101, F103]

### Volume do 808

- Mantenha o `baixo.volume` do `808` em até 1,2 nas seções que seguem o baixo original onde a confiança da nota é baixa [heurística · F101 · calibrável: L-808-VOL]

### Seguir o baixo original ou usar graus

- Use `seguir_original` só onde a confiança da nota do baixo passa de 0,5; onde ela cai, prefira `graus` na tônica e na quinta, ou um `volume` menor [heurística · F101 · calibrável: L-BAIXO-CONFIANCA-MIN]
- Antes de seguir o original num drop, leia o baixo por compasso em `inspecionar_analise(harmonia)` e a confiança em `inspecionar_analise(confianca)` [heurística · F101]

### Break sem grave

- No break, tire o grave (sem `808` e sem `kick`) e traga-o de volta no drop: o drop é a seção de mais energia e o break uma das de menos [heurística · a validar · F14, F40]

### Peças da bateria original

- Com `F-BATERIA-PECAS` ligada e os sub-stems de bateria disponíveis, `bateria_pecas` escolhe só as peças da bateria original da fonte (`kick`, `snare`, `toms`, `cymbals`) que soam na seção, mesmo com `bateria_original` falsa [manual · direta · F113]
- Use `bateria_pecas` para trazer o `snare` e os pratos sem o kick original, ou para tirar o kick da fonte quando o kick do plano é o dono do grave [manual · a validar · F113]

## O que evitar

- O `808` no mesmo padrão do kick sem dono do grave: em "Guess", isso acontece em 5 seções, e kick e `808` soam juntos em 24% das janelas de 10 ms [heurística · F101, F102 · calibrável: L-GRAVE-SOMA-MENOS-808-MAX-DB]
- O `808` a 1,45 e 1,5 sobre o baixo original nos drops de "Guess", com a nota do baixo da análise batendo com o pYIN em menos da metade dos compassos [heurística · F101, F102 · calibrável: L-808-VOL]

## Exemplos

- `exemplos/ruim-guess-drop.json`: o `drop_1` de "Guess" de 27/11, com o `808` copiando o kick a 1,45.
- `exemplos/bom-dono-do-grave.json`: o mesmo drop com o kick como dono do grave e o `808` nos espaços.
- `exemplos/bom-bateria-pecas.json`: o mesmo drop com `snare` e pratos da fonte, sem o kick original.

## Como conferir

- `previa_secoes`: `grave_parcela_do_pico` (quanto do pico do limiter vem do grave) e `limiter_reducao_db.p95` caem.
- `verificar_plano`: `V-GRAVE-SOMADO` passa (limiar `L-GRAVE-SOMA-MENOS-808-MAX-DB`).
- `lint_musical`: `L-KICK-808` e `L-808-CONFIANCA` somem.

## Fontes

F14, F40, F101, F102, F103, F113
