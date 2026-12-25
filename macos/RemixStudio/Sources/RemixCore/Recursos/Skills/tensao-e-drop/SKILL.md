---
name: tensao-e-drop
description: Constrói build, respiro e drop por retirada e retorno de elementos, com um recurso dominante por build. Inclui entrada e saída de loops como arranjo. Use em L-EMPILHAMENTO, L-BUILDS-IGUAIS, V-IMPACTO-DO-DROP ou V-BUILD-MAIS-ALTO.
license: uso pessoal
metadata:
  versao: "0.4.0"
  revisado_em: "2026-12-24"
  sintomas: "arranjo-sem-tensao drop-fraco arranjo-repetitivo"
  ferramentas: "lint_musical previa_secoes verificar_plano"
---

# Tensão e drop

## Quando usar

- Ao planejar builds, breques, breaks e drops.
- Quando o lint apontar `L-EMPILHAMENTO` ou `L-BUILDS-IGUAIS`.
- Quando o verificador reprovar `V-IMPACTO-DO-DROP` ou `V-BUILD-MAIS-ALTO`.

## O que fazer

### Build, respiro e drop

- Faça o build crescer até um respiro curto e use `pausa_antes_do_drop` ou `breque` para separar a volta [heurística · a validar · F35, F40]
- Retire os loops de bateria e de baixo do build, ou deixe somente um de `percussao` marcando o pulso [heurística · a validar · F35, F40]
- Traga bateria, baixo e as camadas centrais de volta juntos no drop [validado · a validar · F36, F37]
- Mude o espectro e a densidade de uma vez; o impacto depende mais dessa mudança que do nível médio [validado · a validar · F36, F37]

### Um recurso dominante por build

- Use no máximo `2` efeitos de tensão entre filtro, gate, breque, parada de fita e pausa; escolha um deles como gesto principal [heurística · F101 · calibrável: L-FX-POR-BUILD]

### Variedade entre builds

- Dê a cada build um recurso dominante diferente e varie também quais camadas ou loops saem antes do drop [heurística · F101, F102]
- Use loops como partes do arranjo: retire textura ou harmonia no build e introduza percussão ou outra camada no drop quando isso reforçar a forma [manual · direta · F113]

### O que não combinar

- Não junte mais de um corte no fim do build: pausa, breque e parada de fita dizem a mesma coisa [manual · direta · F113]
- Não use loop `bateria` no drop junto de `bateria_original`; procure `percussao` quando quiser acrescentar movimento [manual · direta · F113]

### Build abaixo do drop

- Se o fim do build superar o começo do drop, retire efeitos e camadas do build antes de subir o drop [heurística · F101 · calibrável: L-BUILD-MAIOR-QUE-DROP-LU]
- Se o Momentary não subir no drop, crie contraste por entrada e retirada antes de mexer nos volumes [heurística · calibrável: L-DROP-IMPACTO-MIN-LU]

## O que evitar

- Repetir o mesmo filtro, a mesma pausa e os mesmos loops em todos os builds [heurística · F101, F102]
- Drop de `1,0` a `1,4` LU abaixo do build, como nas transições medidas [heurística · F101 · calibrável: L-BUILD-MAIOR-QUE-DROP-LU]
- Deixar o mesmo loop em build e drop e tentar criar contraste apenas com volume [heurística · F103 · calibrável: L-LOOP-REPETIDO-FRAC]

## Exemplos

- `exemplos/ruim-guess-builds.json`: builds empilhados e iguais.
- `exemplos/bom-builds-alternados.json`: builds com gestos dominantes diferentes.
- `references/evidencias.md`: evidências sobre breakdown, build e drop.

## Como conferir

- `lint_musical`: elimine `L-EMPILHAMENTO` e `L-BUILDS-IGUAIS`.
- `previa_secoes`: renderize o fim do build e o começo do drop; compare `delta_momentary_lu`, `delta_grave_db` e `delta_fluxo`.
- `verificar_plano`: `V-IMPACTO-DO-DROP` e `V-BUILD-MAIS-ALTO` passam.

## Fontes

F35, F36, F37, F38, F40, F101, F102, F103, F113
