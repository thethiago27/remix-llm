---
name: punk-rock
description: Cria energia punk rock e pop-punk com loops de guitarra, bateria direta e baixo elétrico do Catálogo de Sons e os stems da original. Use em pedidos de punk, pop-punk, kit rock ou guitarras distorcidas.
license: uso pessoal
metadata:
  versao: "0.3.0"
  revisado_em: "2026-12-24"
  sintomas: "arranjo-sem-tensao grave-embolado voz-escondida"
  ferramentas: "inspecionar_analise buscar_sons lint_musical previa_secoes registrar_plano"
---

# Punk rock

## Quando usar

- Quando o pedido citar punk rock, pop-punk, power chords ou uma base de rock direta.
- Quando a intenção for aproximar o remix de uma banda sem prometer uma gravação humana que o material não contém.

## O que fazer

### Guitarra

- Se o stem harmônico já traz guitarra gravada, use `harmonia_original: true` como primeira opção [heurística · F103]
- Sem ela, busque um loop `harmonico` de guitarra com power chords ou palhetada, com as seções da fonte para medir a compatibilidade [manual · direta · F113]
- Retire a guitarra das partes contidas para criar contraste [heurística · F103]

### Bateria e baixo

- Quando o stem `drums` existir e a original já for rock, prefira `bateria_original: true`; senão, busque um loop `bateria` de rock com caixa no dois e no quatro [heurística · F52, F103]
- Com `F-PALETA-2`, `kit: "rock"` dá a mix do estilo, mais seca; ele não toca nenhum som [manual · direta · F113]
- Busque um loop de `baixo` elétrico tocado com palheta, e só o cite com compatibilidade na fonte da seção [heurística · F103]

### Forma

- Faça guitarras e baixo acompanharem a forma, entrando nos refrões e saindo nos versos ou breaks [heurística · F103]

## O que evitar

- Guitarra em todas as seções sem verificar se a voz e o ataque da caixa continuam claros [heurística · F103]
- Prometer guitarra ou bateria que nem o stem nem a biblioteca de loops tem [manual · direta · F113]
- Inventar afinação, tonalidade ou ID sem consultar análise, schema e catálogo [manual · direta · F113]
- Trocar para um loop mais agressivo para compensar um arranjo sem contraste [heurística · F103]

## Exemplos

- `exemplos/bom-power-chords.json`: refrão com loops de guitarra, bateria de rock e baixo elétrico; os IDs são ilustrativos.

## Como conferir

- `inspecionar_analise(secoes)`: confirme harmonia, energia e disponibilidade de `drums` e harmonia.
- `registrar_plano`: com sons ativos, leia os loops resolvidos na Ficha de Sons.
- `lint_musical`: procure disputa de grave, duplicação de bateria e excesso de harmonia.
- `previa_secoes`: confirme que guitarra, voz e caixa permanecem distinguíveis.

## Fontes

F52, F103, F113
