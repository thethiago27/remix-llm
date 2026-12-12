---
name: espaco-da-voz
description: Como deixar a voz acima das camadas na faixa de presença, com harmonia_original como cama e quando tirá-la, os sintes, chops e efeitos que disputam com a voz, e a voz que nunca fica sozinha. Use quando a voz some no drop, quando o lint apontar L-HARMONIA-EM-TUDO ou quando o verificador reprovar V-SMR-DA-VOZ. Não cobre choque de tom entre camadas e voz; isso é harmonia-e-afinacao.
license: uso pessoal
metadata:
  versao: "0.2.0"
  revisado_em: "2026-12-11"
  sintomas: "voz-escondida artefatos"
  ferramentas: "previa_secoes verificar_plano"
---

# Espaço da voz

## Quando usar

- Quando a voz some ou briga com as camadas no drop.
- Quando o lint apontar `L-HARMONIA-EM-TUDO`.
- Quando o verificador reprovar `V-SMR-DA-VOZ`.

## O que fazer

### Voz acima das camadas na presença

- Onde a voz canta, deixe livre a faixa de presença dela: menos sintes de `papel` "acordes" no registro médio e `volume` menor nos sintes e nos `chops` [heurística · F101 · calibrável: L-SMR-MIN-DB]
- Se a voz precisa subir num drop, tire uma camada em vez de subir tudo: o limiter do master devolve o volume que você somar [heurística · F101]

### harmonia_original como cama

- Use `harmonia_original` como cama nos versos e nos drops; tire-a nos builds e no break quando as camadas novas já fazem a harmonia [heurística · F101 · calibrável: L-HARM-FRAC]
- Com `harmonia_original` em build e break, deixe-a em no máximo 0,5 das seções [heurística · F101 · calibrável: L-HARM-FRAC]

### Uma voz de cada vez

- Não ponha `chops` por cima da voz principal na mesma seção: duas vozes que se cruzam por mais de dois segundos soam como choque [heurística · a validar · F22]
- Mantenha a voz principal contínua quando trocar o acompanhamento entre seções [heurística · a validar · F59]

### Sintes e efeitos que disputam

- Use `reverb_no_vocal` só no break ou numa passagem curta; nos drops, a voz fica seca e na frente [heurística · F103]
- `eco_no_vocal` (paleta dois) só repete o último tempo da voz; não use como cama dela no drop inteiro [manual · direta · F113]
- Sempre que houver voz, ponha alguma base por baixo; a voz sozinha só num break curto com `reverb_no_vocal` [heurística · F103]

## O que evitar

- `harmonia_original` em quase tudo: em 8 de 10 seções em "Guess" e 7 de 9 em "Hot & Sexy", inclusive builds e break [heurística · F101, F102 · calibrável: L-HARM-FRAC]
- Pluck e supersaw de `papel` "acordes" juntos com a `harmonia_original` no drop em que a voz canta, como no `drop_1` de "Guess" [heurística · F102]

## Exemplos

- `exemplos/ruim-hot-sexy-harmonia.json`: as seções de "Hot & Sexy" de 27/11 com `harmonia_original`, inclusive builds, break e breques.
- `exemplos/bom-cama-onde-canta.json`: a mesma forma com a cama só nos drops e no break sem sintes por cima.
- `references/evidencias.md`: o que se sabe sobre a voz contra o resto da mixagem, e o que ainda falta conferir.

## Como conferir

- `previa_secoes`: `smr_presenca_db_por_compasso` (a voz contra o resto em 1,6 a 4 kHz) sobe onde a voz canta.
- `verificar_plano`: `V-SMR-DA-VOZ` passa (limiares `L-SMR-MIN-DB` e `L-SMR-FRACAO-MAX`).
- `lint_musical`: `L-HARMONIA-EM-TUDO` some.

## Fontes

F22, F59, F83, F84, F101, F102, F103, F113
