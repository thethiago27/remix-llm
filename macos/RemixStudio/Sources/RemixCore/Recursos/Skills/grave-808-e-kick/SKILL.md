---
name: grave-808-e-kick
description: Divide o subgrave entre kick, baixo, stem e loop de papel baixo. Cobre padrões, dono do grave, confiança, bateria_pecas e timbre sampleado sem confundir som com composição. Use em L-KICK-808, L-808-CONFIANCA ou V-GRAVE-SOMADO.
license: uso pessoal
metadata:
  versao: "0.3.0"
  revisado_em: "2026-12-19"
  sintomas: "grave-embolado choque-harmonico"
  ferramentas: "inspecionar_analise buscar_sons lint_musical previa_secoes registrar_plano verificar_plano"
---

# Grave, 808 e kick

## Quando usar

- Ao escrever `kick`, `baixo`, `grave`, `bateria_pecas` ou um loop de papel `baixo`.
- Ao escolher o timbre de um baixo já composto no plano.
- Quando o lint apontar `L-KICK-808` ou `L-808-CONFIANCA`, ou o verificador reprovar `V-GRAVE-SOMADO`.

## O que fazer

### Dono do grave

- Dê o subgrave de cada seção a um dono: kick, `808`, outro baixo ou loop de papel `baixo`; com `F-GRAVE-DUCK`, registre a decisão em `grave.dono` [heurística · F101 · calibrável: L-GRAVE-SOMA-MENOS-808-MAX-DB]
- Sem `F-GRAVE-DUCK`, o campo `grave` é ignorado; ainda assim escreva padrões que não se sobreponham [manual · direta · F113]
- Use `grave.ducking` somente quando `grave.dono` estiver definido como `kick`, `808` ou `baixo`; o schema recusa a combinação sem dono [manual · direta · F113]

### Padrões do kick e do 808

- Não copie o kick no `808`: use os intervalos entre kicks, notas sustentadas ou menos ataques [heurística · F101]
- Quando o gênero pede ataque conjunto, declare o dono e reduza o volume de quem não lidera [heurística · F101, F103]

### Volume do 808

- Mantenha `baixo.volume` do `808` em até `1,2` quando ele segue um baixo original de confiança baixa [heurística · F101 · calibrável: L-808-VOL]

### Seguir o baixo original ou usar graus

- Use `seguir_original` quando a confiança do baixo passa de `0,5`; abaixo disso, prefira graus simples, como tônica e quinta, ou reduza a camada [heurística · F101 · calibrável: L-BAIXO-CONFIANCA-MIN]
- Consulte `inspecionar_analise(harmonia)` e `inspecionar_analise(confianca)` antes de seguir o original num drop [heurística · F101]

### Loops e timbres de baixo

- Para um loop de papel `baixo`, passe em `buscar_sons` os IDs das seções da original usadas como `fonte`, exija compatibilidade de pelo menos `0,5` e trate o loop como mais um candidato a dono do grave [heurística · F87 · calibrável: L-LOOP-COMPAT-MIN]
- Não use loop `baixo`, baixo programado e baixo original juntos por padrão; retire os que não têm função própria antes de mexer no limiter [heurística · F101]
- `timbres.baixo` escolhe o recurso de sampler para cada timbre usado pelo plano; ele não muda notas, padrão, `seguir_original`, volume nem `grave.dono` [manual · direta · F113]
- Para `808`, `reese` e sínteses com comportamento característico, use `"sintese"` quando o catálogo não trouxer um patch equivalente claro [heurística · F103]

### Break sem grave

- Retire kick e baixo no break e faça o grave voltar no drop para criar contraste de energia [heurística · a validar · F14, F40]

### Peças da bateria original

- Com `F-BATERIA-PECAS` e sub-stems disponíveis, use `bateria_pecas` para trazer `snare`, `toms` ou `cymbals` sem reintroduzir o kick original [manual · direta · F113]
- Samples explícitos do projeto continuam tendo precedência por peça sobre o kit resolvido pelo catálogo [manual · direta · F113]

## O que evitar

- `808` e kick com o mesmo padrão sem dono; em "Guess", os dois coincidem em `24%` das janelas medidas [heurística · F101, F102 · calibrável: L-GRAVE-SOMA-MENOS-808-MAX-DB]
- `808` a `1,45` ou `1,5` sobre baixo original de confiança baixa [heurística · F101, F102 · calibrável: L-808-VOL]
- Escolher outro timbre de baixo para tentar corrigir notas erradas ou sobreposição rítmica [manual · direta · F113]

## Exemplos

- `exemplos/ruim-guess-drop.json`: kick e 808 coincidentes e altos.
- `exemplos/bom-dono-do-grave.json`: kick como dono e 808 nos espaços.
- `exemplos/bom-bateria-pecas.json`: caixa e pratos da fonte sem o kick original.

## Como conferir

- `lint_musical`: elimine `L-KICK-808`, `L-808-CONFIANCA` e conflitos de loops de grave.
- `registrar_plano`: confirme o timbre e o kit efetivamente resolvidos na Ficha de Sons.
- `previa_secoes`: `grave_parcela_do_pico` e `limiter_reducao_db.p95` caem.
- `verificar_plano`: `V-GRAVE-SOMADO` passa.

## Fontes

F14, F40, F87, F101, F102, F103, F113
