---
name: tempo-e-groove
description: Alinha fonte, voz, bateria programada e loops à grade sem apagar o caráter rítmico. Cobre swing, micro-timing, groove simbólico e esticamento rítmico de loops. Use em L-SWING-VOZ-RETA, L-FONTE-SEM-TRAVA ou V-ATRASO-DA-GRADE.
license: uso pessoal
metadata:
  versao: "0.3.0"
  revisado_em: "2026-12-19"
  sintomas: "voz-fora-do-tempo artefatos"
  ferramentas: "inspecionar_analise buscar_sons lint_musical previa_secoes verificar_plano"
---

# Tempo e groove

## Quando usar

- Ao escolher fontes, BPM, `swing`, padrões e `groove`.
- Ao colocar loops rítmicos no plano ou comparar o groove interno deles com a voz.
- Quando o lint apontar `L-SWING-VOZ-RETA` ou `L-FONTE-SEM-TRAVA`, ou o verificador reprovar `V-ATRASO-DA-GRADE`.

## O que fazer

### Trava da grade

- Evite uma fonte cujo contraste local da grade fique abaixo de `2`; voz e bateria recortadas nesse trecho tendem a sair do pulso [heurística · F101 · calibrável: L-GRADE-LOCAL-CONTRASTE-MIN]

### Swing contra voz reta

- Com `vocal: "normal"`, mantenha `swing` em até `0,1`; acima disso, a base nova balança enquanto a voz permanece reta [heurística · F101, F103 · calibrável: L-SWING-MAX]

### Groove simbólico do formato dois

- Com `F-GROOVE-SIMBOLICO`, `groove` controla `variacao`, `fills`, `humanizar` e `transicoes_baixo`; sem o campo, o motor usa os padrões do schema [manual · direta · F113]
- Use `variacao` para acentos e notas de aproximação, `fills` para viradas de frase e `humanizar` para micro-timing de hat e percussão [manual · direta · F113]
- `groove` altera as partes programadas, não reescreve o áudio interno de `secoes[].loops`; escolha um loop cujo movimento já combine com a seção [manual · direta · F113]

### Groove sem complicar

- Kick nos quatro tempos pode produzir groove alto sem padrão complexo [validado · a validar · F52]
- Mais síncope e mais notas não garantem mais groove; familiaridade com o estilo pesa mais [validado · a validar · F52]

### O primeiro tempo

- Comece seções e mudanças de padrão na cabeça do compasso e faça o drop cair no começo da frase [heurística · a validar · F40, F86]
- Compare os ataques da voz com a nova grade para não pôr tempo forte da base sobre sílaba fraca [heurística · a validar · F86]

### Loops na grade

- Prefira loops com esticamento entre `0,9` e `1,12`; a faixa confortável do loop é verificada separadamente da razão de esticamento da voz [heurística · F103 · calibrável: L-LOOP-ESTIC-MIN, L-LOOP-ESTIC-MAX]
- Para percussão e bateria, use o BPM e o caráter rítmico da busca; para loops tonais, acrescente também as seções para calcular compatibilidade [manual · direta · F113]
- Um loop é repetido e cortado nos limites da seção; use o número de compassos retornado para prever onde o padrão reinicia [manual · direta · F113]

### Tamborzão e house sobre fraseado pop

- Sob voz pop reta, deixe o kick do tamborzão na cabeça e concentre a síncope em `perc` [heurística · F101, F105]
- No house, kick nos quatro tempos e palmas no dois e no quatro sustentam a voz sem competir com o fraseado [heurística · F52, F103]

## O que evitar

- Usar como fonte os compassos `80` a `97` de "Hot & Sexy", onde a grade medida perde trava [heurística · F101 · calibrável: L-GRADE-LOCAL-CONTRASTE-MIN]
- `swing` de `0,12` com voz normal, como no plano de referência [heurística · F102 · calibrável: L-SWING-MAX]
- Escolher um loop pelo BPM e ignorar que seu groove interno empurra contra a voz [heurística · F103]

## Exemplos

- `exemplos/ruim-swing-voz-reta.json`: swing excessivo sob voz reta.
- `exemplos/bom-swing-leve.json`: swing reduzido e kick na cabeça.
- `exemplos/bom-groove-simbolico.json`: variação e fill sem mudar o desenho principal.
- `references/evidencias.md`: estudos de groove e desconforto temporal.

## Como conferir

- `inspecionar_analise(confianca)`: veja contraste da grade e atraso da bateria por bloco.
- `buscar_sons`: leia BPM original, esticamento e compassos do loop.
- `previa_secoes`: compare `voz_ataques_atraso_ms` nas seções cantadas.
- `verificar_plano`: `V-ATRASO-DA-GRADE` passa.

## Fontes

F40, F51, F52, F86, F101, F102, F103, F105, F113
