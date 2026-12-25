---
name: house-e-vertentes
description: Traduz house, brazilian bass, slap house, piano house, big room e garage em andamento, swing, forma e escolha de loops do Catálogo de Sons, sem inventar IDs. Use em pedidos dessas vertentes ou com kit house.
license: uso pessoal
metadata:
  versao: "0.4.0"
  revisado_em: "2026-12-24"
  sintomas: "arranjo-sem-tensao voz-fora-do-tempo grave-embolado"
  ferramentas: "inspecionar_analise buscar_sons lint_musical previa_secoes registrar_plano"
---

# House e vertentes

## Quando usar

- Quando o pedido citar house, brazilian bass, slap house, piano house, disco house, big room, future rave ou garage.
- Quando o plano usar `kit: "house"`.
- Quando for preciso escolher quais características definem a vertente sem sobrecarregar o plano.

## O que fazer

### Base comum

- No house, use de `120` a `126` BPM e um loop de bateria com kick nos quatro tempos [heurística · F103, F109 · calibrável: L-HOUSE-BPM-MIN, L-HOUSE-BPM-MAX]
- Deixe a vertente aparecer no loop de baixo, no swing dos chops, na forma e nos timbres dos loops; o kick reto já produz groove forte sem padrão complexo [validado · a validar · F52]

### Brazilian bass e slap house

- No brazilian bass, mantenha a voz presente sobre uma base de deep house contida [heurística · F110]
- No slap house, busque um loop de baixo estalado em contratempo quando a harmonia permitir; trate essa receita como heurística do projeto [heurística · F103]
- Use chops do refrão como gancho do drop em que a voz não canta [heurística · F103]

### Piano house

- Busque um loop harmônico de piano em acordes curtos e sincopados, perto de `124` BPM e dentro da faixa de `120` a `126` [heurística · F109 · calibrável: L-HOUSE-BPM-MIN, L-HOUSE-BPM-MAX]
- Um segundo loop, de órgão ou de cordas, entra só no último drop, se ainda couber entre os `3` da seção [manual · direta · F113]

### Big room

- Faça o build crescer por cerca de `7` compassos, interrompa antes do drop e devolva os loops de bateria e baixo juntos [heurística · F40]
- Use de `126` a `130` BPM e escolha entre filtro e pausa um recurso dominante para o build [heurística · F103 · calibrável: L-BIG-ROOM-BPM-MIN, L-BIG-ROOM-BPM-MAX]

### Garage

- Procure um loop de bateria sem kick nos quatro tempos, com palmas no dois e no quatro e chimbal com swing [heurística · F108]
- Use `swing` entre `0,15` e `0,25` e chops como gancho quando a voz suportar o deslocamento [heurística · F103, F108 · calibrável: L-GARAGE-SWING-MIN, L-GARAGE-SWING-MAX]
- Fique perto de `127` BPM quando a original permitir [heurística · F108 · calibrável: L-GARAGE-BPM]

### Sons do catálogo

- Pesquise loops por papel e seção: percussão para movimento, harmônico somente quando não duplicar `harmonia_original`, e textura para entradas e breaks [manual · direta · F113]
- Use termos de consulta como intenção, não como prova de gênero; decida pelos metadados, esticamento, compatibilidade e resultado da prévia [heurística · F103]

## O que evitar

- Tratar toda receita de vertente como fato comprovado; parte dela vem do prompt clássico e continua heurística [heurística · F103]
- Fazer garage com loop de bateria reto e chops sem swing [heurística · F108]
- Usar swing acima do limite da voz reta sem conferir os ataques vocais [heurística · F108 · calibrável: L-SWING-MAX]
- Copiar um ID de exemplo ou escolher loop apenas pelo nome do pacote [manual · direta · F113]

## Exemplos

- `exemplos/bom-piano-house.json`: loops de bateria, baixo e piano com funções distintas.
- `exemplos/bom-garage.json`: bateria quebrada e chops com swing de garage.
- `exemplos/ruim-garage-reto.json`: garage reduzido a house reto.
- `references/evidencias.md`: alcance e limites das fontes de cada vertente.

## Como conferir

- `inspecionar_analise(secoes)`: compare BPM, voz e energia com a vertente pedida.
- `lint_musical`: responda a `L-SWING-VOZ-RETA`, `L-ESTICAMENTO` e lints de loops.
- `registrar_plano`: confira os loops resolvidos na Ficha de Sons.
- `previa_secoes`: leia atraso da voz, grave e impacto do drop.

## Fontes

F40, F52, F103, F108, F109, F110, F113
