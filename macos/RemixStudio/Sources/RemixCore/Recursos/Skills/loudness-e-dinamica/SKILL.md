---
name: loudness-e-dinamica
description: Como ler as métricas de loudness da prévia e do verificador (Momentary, Short-term, LRA, true peak, redução do limiter) e como fazer contraste de energia entre seções sem empurrar volume. Use ao ler uma prévia, quando o drop não sobe sobre o build, ou quando o verificador reprovar V-BUILD-MAIS-ALTO, V-IMPACTO-DO-DROP, V-PICO ou V-TRUE-PEAK.
license: uso pessoal
metadata:
  versao: "0.1.0"
  revisado_em: "2026-12-03"
  sintomas: "arranjo-sem-tensao voz-escondida"
  ferramentas: "previa_secoes verificar_plano"
---

# Loudness e dinâmica

## Quando usar

- Ao ler as métricas de `previa_secoes` e de `verificar_plano`.
- Quando o drop não sobe sobre o build, ou o build soa mais alto que o drop.
- Quando o verificador reprovar `V-BUILD-MAIS-ALTO`, `V-IMPACTO-DO-DROP`, `V-PICO` ou `V-TRUE-PEAK`.

## O que fazer

### Momentary e Short-term

- Para um respiro de um ou dois tempos, olhe o Momentary, de janela 0,4 s; para a energia de uma frase, o Short-term, de janela 3 s; os dois são medidos sem gate [formalizado · direta · F81]

### Contraste entre seções

- Faça o contraste entre seções, não o volume do remix inteiro: a força do drop acompanha a mudança do espectro, não a energia média [validado · a validar · F36, F37]
- Deixe o break e os builds abaixo do drop em energia: nas faixas de pista anotadas, o drop é a seção de mais energia por banda [validado · a validar · F14]
- Não persiga uma faixa dinâmica do remix inteiro: ela não prevê sucesso; o que o plano controla é o contraste entre as seções [validado · a validar · F56]

### Volume e limiter

- Não suba o `volume` das camadas para ganhar loudness: o limiter do master corta o excesso, e a redução de ganho sobe [heurística · F101 · calibrável: L-TETO-DBFS]
- Para o drop subir, tire camadas do build em vez de pôr mais no drop [heurística · F101 · calibrável: L-DROP-IMPACTO-MIN-LU]

### LRA

- Não julgue a dinâmica pelo LRA de um trecho curto de prévia: em programas curtos, ou com silêncio na borda, o LRA sai enganosamente alto [formalizado · direta · F82]

## O que evitar

- Build mais alto que o drop: nos planos de 27/11, o drop ficou de 1,0 a 1,4 LU abaixo do fim do build em 2 de 3 transições [heurística · F101 · calibrável: L-BUILD-MAIOR-QUE-DROP-LU]
- Julgar um respiro de um tempo pelo Short-term, que mistura o respiro com o que vem antes e depois [formalizado · direta · F81]

## Exemplos

- `exemplos/leitura-da-previa.json`: as métricas de uma prévia de build e drop e o que cada número diz.
- `exemplos/ruim-build-mais-alto.json`: o `build_1` de "Hot & Sexy" de 27/11, com quatro efeitos e o drop abaixo dele.
- `references/evidencias.md`: as normas de loudness e o que elas definem.

## Como conferir

- `previa_secoes`: por seção, `lufs_integrado`, `lufs_short_term` (p50) e `limiter_reducao_db` (p95); no drop, `impacto` com `delta_momentary_lu`.
- `verificar_plano`: `V-BUILD-MAIS-ALTO` e `V-IMPACTO-DO-DROP` (suaves), `V-PICO` e `V-TRUE-PEAK` (duros, com `L-TETO-DBFS`, `L-PICO-FOLGA-DB` e `L-TRUE-PEAK-MARGEM-DB`).

## Fontes

F14, F36, F37, F56, F79, F80, F81, F82, F101
