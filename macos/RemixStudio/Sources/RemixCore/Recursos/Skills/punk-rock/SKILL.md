---
name: punk-rock
description: Roteiro heurístico para remixes com energia punk rock e pop-punk, com guitarra elétrica sintética, kit rock e baixo de palheta (só com F-PALETA-2) e a opção de preservar a bateria original. Use quando o pedido citar punk, pop-punk ou guitarras distorcidas.
license: uso pessoal
metadata:
  versao: "0.1.0"
  revisado_em: "2026-12-11"
  sintomas: "arranjo-sem-tensao grave-embolado"
  ferramentas: "inspecionar_analise lint_musical previa_secoes"
---

# Punk rock

## Quando usar

- Quando o pedido citar punk rock, pop-punk, power chords ou uma base de rock direta.
- Quando a intenção for transformar um remix em uma versão mais orgânica e agressiva; não trate esta skill como substituta de uma banda gravada.

## O que fazer

### Guitarra

- Com `F-PALETA-2`, use `guitarra` em uma camada de acordes; o timbre é uma síntese saturada e determinística, não uma gravação real de amplificador [heurística · F103]
- Prefira acordes de quinta (`voicing: "5"`) e palhetadas repetidas em colcheias ou semínimas; deixe a análise da música determinar as notas [heurística · F103]
- Reduza o volume da guitarra se ela encobrir a voz ou o ataque da bateria; ouça uma prévia antes de engrossar o arranjo [heurística · F103]
- Se a original já tem guitarras e o stem de harmonia está em `stems_disponiveis`, prefira `harmonia_original: true`, que traz a guitarra gravada; a `guitarra` sintética só entra por cima se não embolar com ela [heurística · F103]

### Arranjo e ritmo

- Com `F-PALETA-2`, escolha `kit: "rock"` para kick, caixa, chimbal e crash sintéticos; a caixa usa o campo `clap` e o crash, `perc` [heurística · F103]
- Prefira a bateria `drums` original com `bateria_original: true` quando o pedido exigir uma bateria acústica gravada e o stem estiver disponível [heurística · F103]
- Faça a caixa tocar nos tempos dois e quatro; use o chimbal em colcheias e reserve o crash para o início de frases, evitando uma parede contínua de pratos [heurística · F52, F103]
- Com `F-PALETA-2`, use `baixo_eletrico` com `seguir_original: true` quando a análise do baixo for confiável; caso contrário, use fundamentais coerentes com os acordes [heurística · F103]
- Use a guitarra em seções de refrão ou clímax e retire-a em partes mais contidas para criar contraste [heurística · F103]

## O que evitar

- Usar a guitarra em toda seção sem verificar se a voz continua inteligível [heurística · F103]
- Descrever a guitarra, o baixo elétrico ou o kit rock como instrumentos gravados: são sínteses aproximadas [heurística · F103]
- Inventar uma afinação, tonalidade ou progressão sem consultar a análise e os stems disponíveis [heurística · F103]

## Exemplos

- `exemplos/bom-power-chords.json`: guitarra em power chords, baixo elétrico e padrões para o kit rock.

## Como conferir

- `inspecionar_analise(secoes)`: confira harmonia, energia e disponibilidade do stem `drums`.
- `lint_musical`: procure conflito de camadas e disputa de grave.
- `previa_secoes`: confira se a guitarra mascara voz ou bateria antes de registrar o plano.

## Fontes

F52, F103
