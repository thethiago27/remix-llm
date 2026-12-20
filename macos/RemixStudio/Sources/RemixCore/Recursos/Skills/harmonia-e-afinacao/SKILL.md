---
name: harmonia-e-afinacao
description: Decide tom, graus, acordes, voicing, chops e compatibilidade de loops tonais por seção. Use quando a análise do tom estiver ambígua, no lint L-TOM-SEM-MARGEM ou no portão V-CHOQUE. Mascaramento da voz pertence a espaco-da-voz.
license: uso pessoal
metadata:
  versao: "0.3.0"
  revisado_em: "2026-12-19"
  sintomas: "choque-harmonico"
  ferramentas: "inspecionar_analise buscar_sons lint_musical previa_secoes registrar_plano verificar_plano"
---

# Harmonia e afinação

## Quando usar

- Ao escrever `tom`, `transpor_semitons`, graus, chops, sintes ou `voicing`.
- Ao escolher um loop de papel `baixo`, `harmonico` ou `textura`.
- Quando a análise mostrar tons próximos, o lint apontar `L-TOM-SEM-MARGEM` ou o verificador reprovar `V-CHOQUE`.

## O que fazer

### Tom e margem do tom

- Leia a margem antes de escrever graus; abaixo de `0,05`, a diferença entre os candidatos não sustenta uma troca confiante de modo [heurística · F101 · calibrável: L-TOM-MARGEM]

### Quando corrigir tom

- Corrija `tom` somente quando os acordes por seção sustentarem outro candidato; com margem baixa, preserve o tom analisado e use `voicing: "5"` quando a terça for incerta [heurística · F101, F103 · calibrável: L-TOM-MARGEM]

### Choque por compasso

- Julgue as partes que soam juntas em cada compasso, não apenas a relação global entre tons [validado · a validar · F87]
- Se `V-CHOQUE` reprovar uma seção com loop tonal, retire primeiro o loop de menor compatibilidade; sem loop tonal, corrija a parte programada que criou a dissonância [heurística · F87 · calibrável: L-LOOP-COMPAT-MIN]

### Acordes e voicing

- Use `voicing: "5"` quando a terça for duvidosa e `voicing: "7"` quando a linguagem do estilo pedir extensões, como piano ou órgão house [heurística · F103]
- Use `seguir_original` em acordes e arpejos quando quiser acompanhar os acordes detectados; melodias continuam seguindo os graus definidos [manual · direta · F113]
- Escolher outro patch em `timbres.sintes` não muda notas, voicing ou papel harmônico [manual · direta · F113]

### Chops nas notas da voz

- Coloque os graus dos chops perto das notas cantadas e evite a classe meio tom acima de uma nota do acorde quando ela não pertence ao acorde [heurística · F101, F103]
- Na dúvida, prefira a pentatônica do modo para chops e melodias [heurística · F103]

### Loops tonais por seção

- Em `buscar_sons`, passe os IDs das seções da original usadas como `fonte` onde o loop tonal tocará e escolha compatibilidade de pelo menos `0,5` em cada uma [heurística · F87 · calibrável: L-LOOP-COMPAT-MIN]
- Use a transposição calculada pela busca; o motor aplica essa transposição ao loop, enquanto `transpor_semitons` continua sendo a decisão global do plano [manual · direta · F113]
- Não use o mesmo resultado harmônico em seções cujos acordes mudam sem conferir a compatibilidade de cada seção [heurística · F87 · calibrável: L-LOOP-COMPAT-MIN]

### Afinação de referência

- Um desvio abaixo de `5` cents não pede mudança no plano [heurística · calibrável: L-AFINACAO-REFERENCIA-CENTS]

## O que evitar

- Trocar Dó maior por Dó menor com margem de `0,006`, como em "Guess" [heurística · F101, F102 · calibrável: L-TOM-MARGEM]
- Manter 808 ou loop tonal a meio tom da classe forte da voz [heurística · F101 · calibrável: L-CHOQUE-MAX]
- Escolher timbre pelo nome e supor que ele corrigirá uma progressão ou transposição errada [manual · direta · F113]

## Exemplos

- `exemplos/ruim-guess-tom.json`: correção de modo sem margem suficiente.
- `exemplos/bom-tom-da-analise.json`: tom preservado, voicing de quinta e chops compatíveis.

## Como conferir

- `inspecionar_analise(harmonia)`: leia tom, rival, margem, acordes e baixo por compasso.
- `buscar_sons`: confira compatibilidade e transposição por seção para loops tonais.
- `previa_secoes`: `choque_por_compasso` cai nas partes com voz.
- `verificar_plano`: `V-CHOQUE` passa; com sons ativos, a Ficha confirma o loop realmente usado.

## Fontes

F87, F101, F102, F103, F113
