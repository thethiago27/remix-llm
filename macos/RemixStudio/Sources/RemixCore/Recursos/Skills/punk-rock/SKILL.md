---
name: punk-rock
description: Cria energia punk rock e pop-punk com power chords, bateria direta e baixo elétrico. Com o Catálogo de Sons, separa a composição da escolha entre sampler e síntese. Use em pedidos de punk, pop-punk, kit rock ou guitarras distorcidas.
license: uso pessoal
metadata:
  versao: "0.2.0"
  revisado_em: "2026-12-19"
  sintomas: "arranjo-sem-tensao grave-embolado voz-escondida"
  ferramentas: "inspecionar_analise buscar_sons lint_musical previa_secoes registrar_plano"
---

# Punk rock

## Quando usar

- Quando o pedido citar punk rock, pop-punk, power chords ou uma base de rock direta.
- Quando a intenção for aproximar o remix de uma banda sem prometer uma gravação humana que o material não contém.

## O que fazer

### Guitarra

- Com `F-PALETA-2`, use `guitarra` como camada de acordes e prefira `voicing: "5"` para power chords [heurística · F103]
- Programe palhetadas em colcheias ou semínimas e deixe a análise fornecer as notas; retire a guitarra das partes contidas para criar contraste [heurística · F103]
- Se o stem harmônico já traz guitarra gravada, use `harmonia_original: true` como primeira opção e acrescente outra guitarra somente quando a voz e a bateria ainda tiverem espaço [heurística · F103]
- Com sons ativos, pesquise um instrumento de guitarra e escolha-o em `timbres.sintes.guitarra`, ou use `"sintese"`; essa escolha não altera acordes, padrão ou voicing [manual · direta · F113]

### Arranjo e ritmo

- Com `F-PALETA-2`, use `kit: "rock"`; programe caixa no dois e no quatro, chimbal em colcheias e crash apenas no início das frases [heurística · F52, F103]
- Quando o pedido exigir bateria acústica gravada e o stem `drums` existir, prefira `bateria_original: true`; para uma substituição, escolha `timbres.bateria` pelo catálogo ou `"sintese"` [manual · direta · F113]
- Use `baixo_eletrico` com `seguir_original: true` somente quando a confiança do baixo for suficiente; caso contrário, escreva fundamentais coerentes com os acordes [heurística · F103]
- Busque o timbre de baixo separadamente da linha; o sampler não corrige notas ou sobreposição com o kick [manual · direta · F113]

### Camadas e loops

- Use loops de bateria completa com cautela: se o plano já programa kick e caixa, procure antes percussão ou textura para não duplicar o kit [manual · direta · F113]
- Faça guitarras, loops e pratos acompanharem a forma, entrando nos refrões e saindo nos versos ou breaks [heurística · F103]

## O que evitar

- Guitarra em todas as seções sem verificar se a voz e o ataque da caixa continuam claros [heurística · F103]
- Chamar todo resultado de "instrumento gravado": o som pode vir de stem, sampler, banco GM ou síntese [manual · direta · F113]
- Inventar afinação, tonalidade, patch ou ID sem consultar análise, schema e catálogo [manual · direta · F113]
- Trocar para um patch mais agressivo para compensar um arranjo sem contraste [heurística · F103]

## Exemplos

- `exemplos/bom-power-chords.json`: power chords de quinta, baixo elétrico e kit rock; o exemplo descreve a composição e deixa a fonte sonora para o job.

## Como conferir

- `inspecionar_analise(secoes)`: confirme harmonia, energia e disponibilidade de `drums` e harmonia.
- `registrar_plano`: com sons ativos, leia a procedência resolvida na Ficha de Sons.
- `lint_musical`: procure disputa de grave, duplicação de bateria e excesso de harmonia.
- `previa_secoes`: confirme que guitarra, voz e caixa permanecem distinguíveis.

## Fontes

F52, F103, F113
