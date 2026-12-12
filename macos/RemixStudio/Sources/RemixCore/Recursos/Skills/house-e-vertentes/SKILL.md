---
name: house-e-vertentes
description: As receitas de house do plano revistas com fontes próprias, com a base comum do house, brazilian bass e slap house, piano house, big room e garage, os instrumentos e o timbre da paleta 2, e o que cada fonte confirma e o que segue como heurística. Use quando o pedido citar house ou uma dessas vertentes, quando o plano tiver kit house ou quando o schema listar instrumento ou timbre da paleta 2.
license: uso pessoal
metadata:
  versao: "0.2.0"
  revisado_em: "2026-12-11"
  sintomas: "arranjo-sem-tensao"
  ferramentas: "inspecionar_analise lint_musical previa_secoes"
---

# House e vertentes

## Quando usar

- Quando o pedido citar house, brazilian bass, slap house, piano house, disco house, big room, future rave ou garage.
- Quando o plano tiver `kit` "house".

## O que fazer

### Base comum

- O house anda entre 120 e 126 BPM, com o kick nos quatro tempos (`x...x...x...x...`) [heurística · F103, F109 · calibrável: L-HOUSE-BPM-MIN, L-HOUSE-BPM-MAX]
- O kick nos quatro tempos já dá groove alto sem padrão complicado; a vertente muda o resto, não o kick [validado · a validar · F52]

### Brazilian bass e slap house

- No brazilian bass, a voz fica presente o tempo todo, sobre uma base de deep house de andamento baixo [heurística · F110]
- O baixo `slap` com `seguir_original` em contratempo é a receita do slap house no `PROMPT_SISTEMA`; nenhuma fonte aberta descreve esse baixo [heurística · F103]

### Piano house

- Toque o piano em acordes curtos e sincopados, alguns adiantados uma semicolcheia, perto de 124 BPM, dentro da faixa do house, de 120 a 126 [heurística · F109 · calibrável: L-HOUSE-BPM-MIN, L-HOUSE-BPM-MAX]
- Use `voicing: "7"` no piano e no órgão, e deixe `seguir_original` nos acordes [heurística · F103, F109]

### Big room

- No big room, o build cresce por cerca de sete compassos, para de repente antes do drop e o drop volta com o kick e o grave de uma vez [heurística · F40]
- O big room anda entre 126 e 130 BPM, com `rolo_de_caixa`, `riser` e `filtro_fechando` no build; escolha um deles como dominante (ver `tensao-e-drop`) [heurística · F103 · calibrável: L-BIG-ROOM-BPM-MIN, L-BIG-ROOM-BPM-MAX]

### Garage

- No garage, o kick sai dos quatro tempos: no tempo um e uma colcheia depois do três (`x.........x.....`), com palmas no dois e no quatro e chimbal com swing [heurística · F108]
- Use `swing` entre 0,15 e 0,25 no garage e `chops` de voz como gancho [heurística · F103, F108 · calibrável: L-GARAGE-SWING-MIN, L-GARAGE-SWING-MAX]
- O guia aberto monta o garage a 127 BPM; fique perto disso se a original deixar [heurística · F108 · calibrável: L-GARAGE-BPM]

### Instrumentos e timbre da paleta 2

- Com `F-PALETA-2` ligada neste job, `stab` é o acorde curto de house e rave, `pad` é a cama lenta de serras, `lead` é a serra monofônica com glide do big room e do brazilian bass, `acid` é a linha monofônica acentuada no `x` e `sino` é o FM de melodia do brazilian bass [manual · direta · F113]
- O timbre `reese` do baixo, duas serras desafinadas, é o grave do UK garage; fora do garage, o slap e o sintetizado continuam a receita das vertentes acima [manual · direta · F113]

## O que evitar

- Tratar as receitas do `PROMPT_SISTEMA` como fato: as faixas de BPM e os timbres de cada vertente não têm fonte conferida, só o que as linhas acima citam [heurística · F103]
- Garage sem swing e com o kick nos quatro tempos: vira house [heurística · F108]
- O `swing` do garage com a voz reta: ele passa do limite de swing com voz `normal`, e o lint avisa (`L-SWING-VOZ-RETA`); confira os ataques da voz na prévia [heurística · F108 · calibrável: L-SWING-MAX]

## Exemplos

- `exemplos/bom-piano-house.json`: uma seção de piano house com stabs sincopados e órgão.
- `exemplos/bom-garage.json`: uma seção de garage com o kick de dois passos e swing.
- `exemplos/ruim-garage-reto.json`: o mesmo garage com o kick nos quatro tempos e sem swing.
- `references/evidencias.md`: o que cada fonte confirma de cada vertente.

## Como conferir

- `inspecionar_analise(secoes)`: o BPM da original, para escolher o andamento dentro da faixa de esticamento (`voz-esticada-e-artefatos`).
- `lint_musical`: `L-SWING-VOZ-RETA` e `L-ESTICAMENTO`.
- `previa_secoes`: `voz_ataques_atraso_ms` (p90) com swing, e `impacto` no drop do big room.

## Fontes

F40, F52, F103, F108, F109, F110, F113
