---
name: grave-808-e-kick
description: Divide o subgrave entre os loops de bateria e de baixo e a bateria original. Cobre dono do grave, volume, compatibilidade e bateria_pecas. Use ao citar loop de papel baixo ou bateria ou quando o verificador reprovar V-GRAVE-SOMADO.
license: uso pessoal
metadata:
  versao: "0.4.0"
  revisado_em: "2026-12-24"
  sintomas: "grave-embolado choque-harmonico"
  ferramentas: "inspecionar_analise buscar_sons lint_musical previa_secoes registrar_plano verificar_plano"
---

# Grave, 808 e kick

## Quando usar

- Ao citar um loop de papel `baixo` ou `bateria`, ou ao ligar `bateria_original` ou `bateria_pecas`.
- Quando o verificador reprovar `V-GRAVE-SOMADO`.
- Quando o pedido falar em 808, sub, kick forte ou grave pesado: esses sons vêm de loops, não de campos do plano.

## O que fazer

### Dono do grave

- Dê o subgrave de cada seção a um dono: o kick do loop de `bateria`, o loop de `baixo` ou a bateria original; os outros ficam mais baixos ou saem [heurística · F101 · calibrável: L-GRAVE-SOMA-MENOS-808-MAX-DB]
- Use um loop de papel `baixo` por seção; dois graves ativos brigam entre si antes de o limiter agir [heurística · F101]
- Baixe `loops[].volume` do loop de baixo, e não o do drop inteiro, quando o grave somar com o kick [heurística · F101, F103]

### Escolher o loop de baixo

- Passe em `buscar_sons` os IDs das seções da original usadas como `fonte` e exija compatibilidade de pelo menos `0,5` [heurística · F87 · calibrável: L-LOOP-COMPAT-MIN]
- Peça o caráter em `tags` ou `consulta`, como sub, 808, reese ou baixo elétrico; o som vem pronto no loop, e o plano não escreve notas de baixo [manual · direta · F113]
- Consulte `inspecionar_analise(harmonia)` antes de trocar de loop num drop em que os acordes mudam [heurística · F101]

### Break sem grave

- Retire os loops de bateria e de baixo no break e faça o grave voltar no drop para criar contraste de energia [heurística · a validar · F14, F40]

### Peças da bateria original

- Com `F-BATERIA-PECAS` e sub-stems disponíveis, use `bateria_pecas` para trazer `snare`, `toms` ou `cymbals` sem reintroduzir o kick original [manual · direta · F113]
- Sob um loop de `bateria` completo, deixe `bateria_original` desligada: os dois kicks não caem juntos [heurística · F103 · calibrável: L-LOOP-DUPLO]

## O que evitar

- Loop de `baixo` alto sobre um loop de bateria com kick longo; em "Guess", kick e 808 coincidiam em `24%` das janelas medidas [heurística · F101, F102 · calibrável: L-GRAVE-SOMA-MENOS-808-MAX-DB]
- Escolher outro loop de baixo só pelo nome para corrigir um choque de notas: a compatibilidade por seção é que decide [manual · direta · F113]
- Subir o master para esconder um grave que não tem dono [heurística · F101]

## Exemplos

- `exemplos/ruim-grave-somado.json`: loop de baixo alto sobre bateria com kick longo e bateria original.
- `exemplos/bom-dono-do-grave.json`: a bateria como dona do grave e o loop de baixo mais baixo.
- `exemplos/bom-bateria-pecas.json`: caixa e pratos da fonte sobre um loop de percussão.

## Como conferir

- `lint_musical`: elimine `L-LOOP-BATERIA-DUPLA` e `L-LOOP-CHOQUE`.
- `registrar_plano`: confirme na Ficha de Sons a transposição e a compatibilidade do loop de baixo.
- `previa_secoes`: `grave_parcela_do_pico` e `limiter_reducao_db.p95` caem.
- `verificar_plano`: `V-GRAVE-SOMADO` passa.

## Fontes

F14, F40, F87, F101, F102, F103, F113
