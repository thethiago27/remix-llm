---
name: tempo-e-groove
description: Como lidar com a trava da grade, o swing contra a voz reta, o tamborzão e o house sobre o fraseado pop e o primeiro tempo do compasso. Use ao escolher fontes e swing, quando a análise mostrar a grade sem trava, quando o lint apontar L-SWING-VOZ-RETA ou L-FONTE-SEM-TRAVA ou quando o verificador reprovar V-ATRASO-DA-GRADE.
license: uso pessoal
metadata:
  versao: "0.1.0"
  revisado_em: "2026-12-03"
  sintomas: "voz-fora-do-tempo"
  ferramentas: "inspecionar_analise previa_secoes verificar_plano"
---

# Tempo e groove

## Quando usar

- Ao escolher as fontes e o `swing` do plano.
- Quando `inspecionar_analise(confianca)` mostrar blocos da grade sem trava.
- Quando o lint apontar `L-SWING-VOZ-RETA` ou `L-FONTE-SEM-TRAVA`, ou o verificador reprovar `V-ATRASO-DA-GRADE`.

## O que fazer

### Trava da grade

- Evite como fonte uma seção da original cuja grade não trava, com contraste abaixo de 2 nos blocos dela: a voz e a bateria cortadas ali saem fora da grade [heurística · F101 · calibrável: L-GRADE-LOCAL-CONTRASTE-MIN]

### Swing contra voz reta

- Com a voz cantando reta (`vocal` "normal"), mantenha o `swing` em até 0,1; acima disso, as partes novas balançam e a voz não [heurística · F101, F103 · calibrável: L-SWING-MAX]

### Groove sem complicar

- O kick nos quatro tempos já dá groove alto sem padrão complicado; não aumente a síncope esperando mais groove [validado · a validar · F52]
- Num repertório amplo, mais síncope e mais notas mudam pouco o groove; o gosto pelo estilo pesa mais [validado · a validar · F52]

### O primeiro tempo

- Comece cada seção e cada troca de padrão no primeiro tempo do compasso, e faça o drop cair na cabeça da frase [heurística · a validar · F40, F86]
- Não deixe o tempo forte da base cair sobre o tempo fraco da voz: confira os ataques da voz contra a grade nova [heurística · a validar · F86]

### Tamborzão e house sobre fraseado pop

- Com tamborzão sob uma voz pop reta, mantenha o `kick` na cabeça do compasso e deixe a síncope para o `perc` [heurística · F105, F101]
- No house, o kick nos quatro tempos e as palmas no segundo e no quarto seguram a voz pop sem disputar com ela [heurística · F52, F103]

## O que evitar

- Cortar a fonte nos compassos 80 a 97 de "Hot & Sexy", onde a grade perde a trava (contraste de 1,3 a 1,5 contra 3 a 8 no resto) [heurística · F101 · calibrável: L-GRADE-LOCAL-CONTRASTE-MIN]
- `swing` 0,12 com seções de voz `normal`, como em "Hot & Sexy" de 27/11 [heurística · F102 · calibrável: L-SWING-MAX]

## Exemplos

- `exemplos/ruim-swing-voz-reta.json`: o cabeçalho e um drop de "Hot & Sexy" de 27/11, com swing acima do limite e voz normal.
- `exemplos/bom-swing-leve.json`: o mesmo drop com swing leve e o kick na cabeça do compasso.
- `references/evidencias.md`: os estudos de groove e de desconforto de tempo, com as ressalvas.

## Como conferir

- `inspecionar_analise(confianca)`: o contraste da grade por bloco de 8 compassos e o atraso da bateria contra a grade.
- `previa_secoes`: `voz_ataques_atraso_ms` (p90) nas seções com voz.
- `verificar_plano`: `V-ATRASO-DA-GRADE` passa (limiar `L-GRADE-ATRASO-MAX-MS`).

## Fontes

F40, F51, F52, F86, F101, F102, F103, F105
