---
name: forma-e-fraseado
description: Organiza seções, frases e fontes vocais para o remix avançar em ondas. Use ao definir ordem e compassos ou nos lints L-FRASE-8, L-DROP-CURTO e L-FONTE-REPETIDA. Camadas e loops entram e saem seguindo essa forma, mas são escolhidos em camadas-e-loops.
license: uso pessoal
metadata:
  versao: "0.3.0"
  revisado_em: "2026-12-19"
  sintomas: "arranjo-sem-tensao arranjo-repetitivo"
  ferramentas: "inspecionar_analise ler_letra lint_musical previa_secoes"
---

# Forma e fraseado

## Quando usar

- Ao montar a ordem das `secoes`, escolher seus `compassos` e mapear as fontes da original.
- Quando o lint apontar `L-FRASE-8`, `L-DROP-CURTO` ou `L-FONTE-REPETIDA`.
- Quando a música parece não avançar, embora cada seção isolada funcione.

## O que fazer

### Frases de 8 compassos

- Dê às seções que não são breques comprimentos em múltiplos de `8`, normalmente `8`, `16` ou `32` compassos; música de pista agrupa entradas e saídas nessas frases [validado · a validar · F10, F14, F15 · calibrável: L-FRASE-COMPASSOS]
- Um breque pode ter `compassos: 4` quando a seção seguinte volta na cabeça da frase [heurística · a validar · F3]
- O campo `breque` interrompe tempos dentro da seção e não substitui o tamanho dela; cauda e corte pertencem a `efeitos-e-transicoes` [manual · direta · F113]

### Drop sustentado

- Dê ao drop pelo menos `8` compassos e não o faça menor que o build anterior; a tensão ainda pode subir nos primeiros segundos do drop antes de cair [heurística · a validar · F38 · calibrável: L-DROP-MIN]

### Forma de pista

- Construa ondas: intro contida, build, drop com refrão, break ou verso mais vazio, outro build e novo drop [heurística · F14, F103]
- Faça o segundo clímax crescer por mudança de arranjo: outra camada, outro loop ou outra combinação de instrumentos, sem repetir o mesmo pacote de efeitos [heurística · F35]
- Entre drops, retire elementos suficientes para que a próxima entrada tenha contraste [heurística · F14]

### Escolha e rodízio das fontes

- Use nos drops uma fonte de refrão que se repete, tem energia alta e sustenta a voz; use versos ou outra fonte nos trechos de contraste [heurística · F103]
- Se `ler_letra` estiver declarado, compare os IDs candidatos da original e use os Ganchos repetidos para reconhecer o refrão; palavras ou tempos incertos não devem decidir sozinhos [manual · direta · F114]
- Repita a mesma fonte vocal em no máximo `3` seções; depois alterne refrão, verso ou trecho instrumental [heurística · F101 · calibrável: L-FONTE-MAX]
- Prefira seções do remix do tamanho da fonte ou menores para não cortar a voz fora das pausas naturais [heurística · F103]

### Camadas seguindo a forma

- Faça loops e camadas entrarem e saírem nos limites das seções: textura na intro, percussão no movimento e novas camadas no clímax; não use o mesmo loop como fundo permanente [heurística · F103 · calibrável: L-LOOP-REPETIDO-FRAC]
- Lembre que `vocal: "loop"` repete a voz da fonte, enquanto `secoes[].loops` contém recursos do Catálogo de Sons; os dois têm funções diferentes na forma [manual · direta · F113]

## O que evitar

- Seções de `12` compassos ou de `4` fora de breques, como nos planos de referência [heurística · F101, F102 · calibrável: L-FRASE-COMPASSOS]
- Um drop menor que o build anterior [heurística · calibrável: L-DROP-MIN]
- A mesma fonte em `4` seções, como `S4` em "Guess" [heurística · F102 · calibrável: L-FONTE-MAX]
- Variar somente o volume enquanto fonte, loops, instrumentos e densidade permanecem iguais [heurística · F103]

## Exemplos

- `exemplos/ruim-guess-frases.json`: seções irregulares e fonte repetida.
- `exemplos/bom-frases-de-8.json`: forma corrigida com frases regulares, breque curto e rodízio de fontes.
- `references/evidencias.md`: estudos sobre fraseado e sustentação do drop.

## Como conferir

- `inspecionar_analise(secoes)`: confira energia, voz e limites das fontes candidatas.
- `lint_musical`: elimine `L-FRASE-8`, `L-DROP-CURTO` e `L-FONTE-REPETIDA`.
- Some os compassos e leia a lista de seções como uma curva de densidade; a forma final ainda precisa caber no pedido.

## Fontes

F3, F10, F14, F15, F35, F38, F101, F102, F103, F113, F114
