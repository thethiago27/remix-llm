---
name: voz-esticada-e-artefatos
description: Protege a voz ao escolher BPM, transposição, cortes, stutter, loop vocal e chops. Distingue o esticamento da voz do esticamento dos loops do Catálogo de Sons. Use em L-ESTICAMENTO ou V-EMENDAS; grade e swing pertencem a tempo-e-groove.
license: uso pessoal
metadata:
  versao: "0.4.1"
  revisado_em: "2026-12-24"
  sintomas: "artefatos voz-fora-do-tempo"
  ferramentas: "inspecionar_analise ler_letra buscar_sons lint_musical previa_secoes verificar_plano"
---

# Voz esticada e artefatos

## Quando usar

- Ao escolher `bpm`, `transpor_semitons`, `vocal`, `loop_compassos` ou chops.
- Ao diferenciar o loop da voz dos loops externos citados em `secoes[].loops`.
- Quando o lint apontar `L-ESTICAMENTO` ou o verificador reprovar `V-EMENDAS`.

## O que fazer

### Razão de esticamento

- Mantenha o BPM do remix entre `0,9` e `1,1` do BPM original quando a voz for central [validado · a validar · F86 · calibrável: L-ESTICAMENTO-MIN, L-ESTICAMENTO-MAX]
- Se o gênero pedir outro andamento, escolha o valor mais próximo da original que ainda preserve a intenção [heurística · F86, F103]
- Verifique separadamente os loops do catálogo: a faixa confortável deles é de `0,9` a `1,12`, calculada com o BPM original de cada recurso [heurística · F103 · calibrável: L-LOOP-ESTIC-MIN, L-LOOP-ESTIC-MAX]

### Transposição

- Use `transpor_semitons` por necessidade harmônica; cada deslocamento adicional da voz separada aumenta o risco de artefato [heurística · F101, F103]
- Nos chops, escolha graus próximos das notas cantadas; o motor limita quanto cada sílaba pode se afastar [heurística · calibrável: L-CHOPS-LIMITE-SEMITONS]
- A transposição devolvida por `buscar_sons` pertence ao loop pesquisado e não deve ser somada manualmente em outro campo [manual · direta · F113]

### Stutter, loop e chops

- Use `vocal: "stutter"` ou `vocal: "loop"` em build ou breque, com `loop_compassos` de `1`, `2` ou `4`, alinhado às bordas da frase [heurística · a validar · F69]
- Se `ler_letra` estiver declarado, leia o ID da fonte para respeitar inícios, finais, anacruses e linhas que terminam depois da seção; trate tempos e palavras incertos como aproximações [manual · direta · F114]
- `secoes[].loops` não recorta a voz: ele cita recursos do Catálogo de Sons que o motor repete e corta no limite da seção [manual · direta · F113]
- `gate_ritmico` recorta a harmonia original e os loops harmônicos, não protege sílabas do stutter vocal [manual · direta · F113]

### Onde a separação aparece

- A voz separada contém vazamento; mantenha apoio sob ela e evite expô-la por muito tempo no drop [heurística · F22, F103]
- Faça cortes e trocas nas bordas das frases, não no meio de palavras sustentadas [validado · a validar · F17]
- Com `F-REVERB-ESTUDIO`, use `reverb` para sala, pré-atraso e grave mono; o campo muda a cauda, não repara um corte ruim [manual · direta · F113]
- Com `F-COMP-ESTUDIO`, o compressor da voz funciona sem campo novo; não invente parâmetros para ele [manual · direta · F113]

## O que evitar

- Levar uma voz de `100` BPM a `128` apenas para alcançar um gênero [heurística · calibrável: L-ESTICAMENTO-MAX]
- Usar `vocal: "stutter"` durante o refrão inteiro do drop [heurística · F103]
- Confundir `loop_compassos` com a duração de um item de `secoes[].loops` [manual · direta · F113]
- Rejeitar um loop externo pelo esticamento da voz ou aceitar a voz porque o loop externo está confortável; são medidas independentes [manual · direta · F113]

## Exemplos

- `exemplos/ruim-esticar-demais.json`: BPM de gênero que força a voz além do limite.
- `exemplos/bom-bpm-perto-da-original.json`: andamento ajustado para preservar a voz.

## Como conferir

- `inspecionar_analise(esticamento)`: confira a razão da voz por seção.
- `inspecionar_analise(frases_vocais)`: localize inícios, finais e pausas.
- `buscar_sons`: para loops externos, leia o esticamento calculado pelo catálogo.
- `previa_secoes`: compare `emendas_queda_db_mediana` nas bordas editadas.
- `verificar_plano`: `V-EMENDAS` passa.

## Fontes

F17, F22, F69, F86, F101, F103, F113, F114
