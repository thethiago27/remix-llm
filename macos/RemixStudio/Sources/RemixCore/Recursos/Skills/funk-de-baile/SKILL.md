---
name: funk-de-baile
description: Constrói funk carioca clássico ou funk 150 com tamborzão, breque, voz do MC e grave controlado. Traduz o estilo em consultas ao Catálogo de Sons, sem inventar IDs. Use em pedidos de funk ou com kit funk; house pertence a house-e-vertentes.
license: uso pessoal
metadata:
  versao: "0.4.0"
  revisado_em: "2026-12-24"
  sintomas: "voz-fora-do-tempo grave-embolado arranjo-sem-tensao"
  ferramentas: "inspecionar_analise buscar_sons lint_musical previa_secoes registrar_plano verificar_plano"
---

# Funk de baile

## Quando usar

- Quando o pedido citar funk carioca, baile funk, tamborzão ou funk 150.
- Quando o plano usar `kit: "funk"`.
- Quando a intenção for manter a voz do MC na frente de uma base rítmica direta.

## O que fazer

### BPM

- Use perto de 130 BPM para o funk clássico e de 150 BPM para o funk 150 [heurística · F106 · calibrável: L-FUNK-BPM, L-FUNK-150-BPM]
- Escolha dentro do estilo o andamento que deixa a voz entre `0,9` e `1,1` da original; não acelere só para alcançar o rótulo do gênero [heurística · F86, F106 · calibrável: L-ESTICAMENTO-MIN, L-ESTICAMENTO-MAX]

### Tamborzão

- Procure loops de `percussao` com congas, atabaques ou o caráter do tamborzão, e um loop de `bateria` seco para o pulso [heurística · F105]
- Prefira a célula com o kick na cabeça e a síncope nos tambores, o "tum pa-pá pum pá"; ouça na prévia se o loop faz isso [heurística · F105]
- Se nenhum loop tiver a célula, use `bateria_original` quando a música já for funk, ou conte ao usuário na justificativa que a biblioteca não tem tamborzão [manual · direta · F113]

### Grave

- Busque o grave pesado em loops de papel `baixo` com `tags` como `808` ou `sub`, e deixe um só dono do subgrave por seção [heurística · F101, F103]

### Breque

- Use `pausa_antes_do_drop` ou `breque` antes do drop e deixe só a voz ou a percussão no compasso anterior [heurística · F101, F102]

### Voz

- Mantenha a voz do MC seca, apoiada pela base e dentro da faixa de esticamento; um breque curto pode expô-la, mas o drop precisa de sustentação [heurística · F86, F106 · calibrável: L-ESTICAMENTO-MAX]
- Acelerar para o funk 150 no app não torna a voz mais aguda por si só; use `transpor_semitons` apenas por razão harmônica [heurística · F106 · calibrável: L-FUNK-150-BPM]

### Sons do catálogo

- Pesquise por papel e caráter, como percussão seca, congas ou bateria eletrônica; cite apenas o ID retornado e confirme a resolução na Ficha de Sons [manual · direta · F113]

## O que evitar

- Levar uma original perto de `130` BPM para `120` sem necessidade, como nos planos de referência [heurística · F102, F106 · calibrável: L-FUNK-BPM]
- Repetir `filtro_fechando` e a mesma pausa em todos os builds [heurística · F101, F102]
- Escolher um loop apenas porque o nome contém "funk" sem conferir papel, esticamento e compatibilidade [manual · direta · F113]

## Exemplos

- `exemplos/ruim-funk-120.json`: plano abaixo do andamento clássico e com esticamento desnecessário.
- `exemplos/bom-funk-130.json`: base de loops de bateria, percussão e baixo no andamento da original.
- `references/evidencias.md`: fontes sobre Volt Mix, tamborzão e funk 150.

## Como conferir

- `lint_musical`: elimine `L-EMPILHAMENTO`, `L-ESTICAMENTO` e duplicação de bateria por loop.
- `registrar_plano`: com sons ativos, confira bateria, percussões e baixo na Ficha de Sons.
- `previa_secoes`: leia `grave_parcela_do_pico` e `limiter_reducao_db` no drop.
- `verificar_plano`: `V-GRAVE-SOMADO` e `V-IMPACTO-DO-DROP` passam.

## Fontes

F86, F101, F102, F103, F105, F106, F113
