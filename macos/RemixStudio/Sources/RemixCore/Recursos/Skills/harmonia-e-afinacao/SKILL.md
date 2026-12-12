---
name: harmonia-e-afinacao
description: Como lidar com o tom e a margem do tom, quando corrigir o campo tom, acordes e voicing, o choque por compasso e os graus dos chops nas notas que a voz canta. Use ao escrever tom, graus, chops e sintes, quando a análise mostrar o tom empatado, quando o lint apontar L-TOM-SEM-MARGEM ou quando o verificador reprovar V-CHOQUE. Não cobre a voz enterrada pelas camadas; isso é espaco-da-voz.
license: uso pessoal
metadata:
  versao: "0.2.0"
  revisado_em: "2026-12-11"
  sintomas: "choque-harmonico"
  ferramentas: "inspecionar_analise previa_secoes verificar_plano"
---

# Harmonia e afinação

## Quando usar

- Ao escrever `tom`, os `graus` do baixo e dos `chops`, e os `sintes` com `voicing`.
- Quando `inspecionar_analise(harmonia, confianca)` mostrar dois tons com notas parecidas.
- Quando o lint apontar `L-TOM-SEM-MARGEM` ou o verificador reprovar `V-CHOQUE`.

## O que fazer

### Tom e margem do tom

- Leia a margem do tom antes de escrever graus: com margem abaixo de 0,05, o modo do tom (maior ou menor) não é confiável [heurística · F101 · calibrável: L-TOM-MARGEM]

### Quando corrigir tom

- Corrija `tom` só quando os acordes das seções mostram outro tom com folga; com a margem baixa, deixe o tom da análise e use `voicing: "5"` nos acordes [heurística · F101, F103 · calibrável: L-TOM-MARGEM]

### Choque por compasso

- Confira o choque compasso a compasso, não só o tom: a consonância entre as partes que soam juntas prevê o agrado melhor que casar os tons pela roda das quintas [validado · a validar · F87]

### Acordes e voicing

- Use `voicing: "5"` quando a terça for duvidosa e `voicing: "7"` só nas vertentes de house com piano ou órgão [heurística · F103]
- Deixe `seguir_original` nos acordes e arpejos: eles seguem os acordes detectados na fonte, e a nota errada sai do plano [heurística · F103]
- Instrumentos da paleta dois com papel acordes ou arpejo seguem os acordes detectados na fonte como os demais sintes; o de papel melodia segue os graus do tom [manual · direta · F113]

### Chops nas notas da voz

- Escreva os `graus` dos `chops` nas notas que a voz canta naquela seção; evite nota meio tom acima de uma nota do acorde do compasso [heurística · F101, F103]
- Na dúvida, use a pentatônica do modo nos `chops` e nas melodias [heurística · F103]

### Afinação de referência

- Um desvio de afinação abaixo de 5 cents não pede nada no plano: a síntese fica no lugar [heurística · calibrável: L-AFINACAO-REFERENCIA-CENTS]

## O que evitar

- Trocar Dó maior por Dó menor com a margem de 0,006 de "Guess" (0,607 contra 0,601), como no plano de 27/11 [heurística · F101, F102 · calibrável: L-TOM-MARGEM]
- O `808` a meio tom da classe mais forte da voz: 5% dos compassos em "Guess" e 15% em "Hot & Sexy" [heurística · F101 · calibrável: L-CHOQUE-MAX]

## Exemplos

- `exemplos/ruim-guess-tom.json`: o `tom` corrigido para Dó menor em "Guess", com o tom empatado.
- `exemplos/bom-tom-da-analise.json`: o mesmo plano sem corrigir o tom, com `voicing: "5"` e os chops nos graus que valem nos dois modos.

## Como conferir

- `inspecionar_analise(harmonia)`: o tom, o candidato rival e a margem; os acordes e o baixo por compasso.
- `previa_secoes`: `choque_por_compasso` baixa nos compassos com voz.
- `verificar_plano`: `V-CHOQUE` passa (limiar `L-CHOQUE-MAX`).

## Fontes

F87, F101, F102, F103, F113
