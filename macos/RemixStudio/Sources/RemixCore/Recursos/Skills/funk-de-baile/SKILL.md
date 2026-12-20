---
name: funk-de-baile
description: Constrói funk carioca clássico ou funk 150 com tamborzão, breque, voz do MC e grave controlado. Traduz o estilo em padrões e consultas ao Catálogo de Sons sem inventar IDs. Use em pedidos de funk ou com kit funk; house pertence a house-e-vertentes.
license: uso pessoal
metadata:
  versao: "0.3.0"
  revisado_em: "2026-12-19"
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

- Escreva o tamborzão como célula de dois tempos: o kick marca a cabeça, e `perc` faz a síncope do "tum pa-pá pum pá" [heurística · F105]
- Deixe o kick sustentar o pulso e use tambores, congas e percussão para preencher os espaços [heurística · F105]
- Com o Catálogo de Sons ativo, procure loop `percussao` para complementar a célula ou um kit coerente; não use loop `bateria` junto do kick programado [manual · direta · F113]

### 808

- Faça o `808` conversar com o kick sem duplicá-lo: use os espaços, notas mais longas ou `grave.dono` para declarar quem lidera o subgrave [heurística · F101, F103]
- A escolha em `timbres.baixo` muda a fonte sonora, não o padrão nem o dono do grave; use `"sintese"` quando quiser preservar o comportamento dedicado do 808 [manual · direta · F113]

### Breque

- Use `pausa_antes_do_drop` ou `breque` antes do drop e não combine o corte com rolo de kick que termina no mesmo ponto [heurística · F101, F102]

### Sirene

- Use `sirene` como assinatura de uma virada, no máximo junto de outro recurso de tensão no build [heurística · F101 · calibrável: L-FX-POR-BUILD]

### Voz

- Mantenha a voz do MC seca, apoiada pela base e dentro da faixa de esticamento; um breque curto pode expô-la, mas o drop precisa de sustentação [heurística · F86, F106 · calibrável: L-ESTICAMENTO-MAX]
- Acelerar para o funk 150 no app não torna a voz mais aguda por si só; use `transpor_semitons` apenas por razão harmônica [heurística · F106 · calibrável: L-FUNK-150-BPM]
- Com `F-GROOVE-SIMBOLICO`, use `groove` para variação e fills, sem entregar ao campo o desenho principal de kick e `perc` [manual · direta · F113]

### Sons do catálogo

- Pesquise por papel e caráter, como percussão seca, tamborzão ou kit eletrônico; cite apenas o ID retornado e confirme a resolução na Ficha de Sons [manual · direta · F113]

## O que evitar

- Levar uma original perto de `130` BPM para `120` sem necessidade, como nos planos de referência [heurística · F102, F106 · calibrável: L-FUNK-BPM]
- Copiar o kick no `808` e usar `volume` de `1,45` a `1,5` [heurística · F102 · calibrável: L-808-VOL]
- Usar `sirene`, `riser` e `filtro_fechando` em todos os builds [heurística · F101, F102]
- Escolher um loop apenas porque o nome contém "funk" sem conferir papel, esticamento e compatibilidade [manual · direta · F113]

## Exemplos

- `exemplos/ruim-funk-120.json`: plano abaixo do andamento clássico e com esticamento desnecessário.
- `exemplos/bom-funk-130.json`: base corrigida com o kick como dono e 808 nos espaços.
- `references/evidencias.md`: fontes sobre Volt Mix, tamborzão e funk 150.

## Como conferir

- `lint_musical`: elimine `L-KICK-808`, `L-EMPILHAMENTO`, `L-ESTICAMENTO` e duplicação de bateria por loop.
- `registrar_plano`: com sons ativos, confira kit, percussões e timbres na Ficha de Sons.
- `previa_secoes`: leia `grave_parcela_do_pico` e `limiter_reducao_db` no drop.
- `verificar_plano`: `V-GRAVE-SOMADO` e `V-IMPACTO-DO-DROP` passam.

## Fontes

F86, F101, F102, F103, F105, F106, F113
