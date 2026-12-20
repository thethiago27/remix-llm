---
name: house-e-vertentes
description: Traduz house, brazilian bass, slap house, piano house, big room e garage em andamento, bateria, baixo e instrumentos. Usa o Catálogo de Sons como paleta, sem inventar IDs. Use em pedidos dessas vertentes ou com kit house.
license: uso pessoal
metadata:
  versao: "0.3.0"
  revisado_em: "2026-12-19"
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

- No house, use de `120` a `126` BPM e kick nos quatro tempos [heurística · F103, F109 · calibrável: L-HOUSE-BPM-MIN, L-HOUSE-BPM-MAX]
- Deixe a vertente aparecer no baixo, swing, instrumentos, forma e timbre; o kick reto já produz groove forte sem padrão complexo [validado · a validar · F52]

### Brazilian bass e slap house

- No brazilian bass, mantenha a voz presente sobre uma base de deep house contida [heurística · F110]
- No slap house, use baixo `slap` em contratempo quando a análise e o grave permitirem; trate essa receita como heurística do projeto [heurística · F103]
- Se o Catálogo de Sons estiver ativo, procure timbre de baixo por instrumento e caráter, mas mantenha padrão, notas e dono do grave no plano [manual · direta · F113]

### Piano house

- Use piano em acordes curtos e sincopados, perto de `124` BPM e dentro da faixa de `120` a `126` [heurística · F109 · calibrável: L-HOUSE-BPM-MIN, L-HOUSE-BPM-MAX]
- Use `voicing: "7"` em piano ou órgão quando a harmonia sustentar a extensão, com `seguir_original` para acompanhar os acordes detectados [heurística · F103, F109]
- Busque o timbre de piano ou órgão separadamente do padrão; um ID de sampler escolhe o som, não a síncope [manual · direta · F113]

### Big room

- Faça o build crescer por cerca de `7` compassos, interrompa antes do drop e devolva kick e grave juntos [heurística · F40]
- Use de `126` a `130` BPM e escolha entre rolo, riser e filtro um recurso dominante para o build [heurística · F103 · calibrável: L-BIG-ROOM-BPM-MIN, L-BIG-ROOM-BPM-MAX]

### Garage

- Tire o kick dos quatro tempos, preserve palmas no dois e no quatro e use chimbal com swing [heurística · F108]
- Use `swing` entre `0,15` e `0,25` e chops como gancho quando a voz suportar o deslocamento [heurística · F103, F108 · calibrável: L-GARAGE-SWING-MIN, L-GARAGE-SWING-MAX]
- Fique perto de `127` BPM quando a original permitir [heurística · F108 · calibrável: L-GARAGE-BPM]

### Instrumentos e timbre da paleta 2

- Com `F-PALETA-2`, use `stab` para acordes curtos, `pad` para cama, `lead` para linha com glide, `acid` para sequência acentuada, `sino` para melodia e `reese` como baixo de garage [manual · direta · F113]
- `F-PALETA-2` libera o instrumento ou timbre do plano; `timbres` pode escolher sampler, banco GM ou `"sintese"` para o mesmo papel musical [manual · direta · F113]

### Sons do catálogo

- Pesquise loops por papel e seção: percussão para movimento, harmônico somente quando não duplicar `harmonia_original`, e textura para entradas e breaks [manual · direta · F113]
- Use termos de consulta como intenção, não como prova de gênero; decida pelos metadados, esticamento, compatibilidade e resultado da prévia [heurística · F103]

## O que evitar

- Tratar toda receita de vertente como fato comprovado; parte dela vem do prompt clássico e continua heurística [heurística · F103]
- Fazer garage sem swing e com kick nos quatro tempos [heurística · F108]
- Usar swing acima do limite da voz reta sem conferir os ataques vocais [heurística · F108 · calibrável: L-SWING-MAX]
- Copiar um ID de exemplo ou escolher loop apenas pelo nome do pacote [manual · direta · F113]

## Exemplos

- `exemplos/bom-piano-house.json`: piano sincopado e órgão com função distinta.
- `exemplos/bom-garage.json`: kick quebrado e swing de garage.
- `exemplos/ruim-garage-reto.json`: garage reduzido a house reto.
- `references/evidencias.md`: alcance e limites das fontes de cada vertente.

## Como conferir

- `inspecionar_analise(secoes)`: compare BPM, voz e energia com a vertente pedida.
- `lint_musical`: responda a `L-SWING-VOZ-RETA`, `L-ESTICAMENTO` e lints de loops.
- `registrar_plano`: confira loops e timbres resolvidos na Ficha de Sons.
- `previa_secoes`: leia atraso da voz, grave e impacto do drop.

## Fontes

F40, F52, F103, F108, F109, F110, F113
