---
name: funk-de-baile
description: Receita do funk de baile no plano, revista com fontes próprias, com o BPM do funk clássico e do funk 150, o tamborzão no kick e no perc, o 808 sem atropelar o kick, o breque, a sirene e a voz do MC. Use quando o pedido for funk, baile funk ou funk 150, ou quando o plano tiver kit funk. Não é o house; BPM e grave do house estão em house-e-vertentes.
license: uso pessoal
metadata:
  versao: "0.2.0"
  revisado_em: "2026-12-11"
  sintomas: "voz-fora-do-tempo grave-embolado arranjo-sem-tensao"
  ferramentas: "inspecionar_analise lint_musical previa_secoes registrar_plano verificar_plano"
---

# Funk de baile

## Quando usar

- Quando o pedido for funk, baile funk, funk carioca ou funk 150.
- Quando o plano tiver `kit` "funk".

## O que fazer

### BPM

- O funk carioca clássico anda perto de 130 BPM, e o funk 150, a 150 BPM [heurística · F106 · calibrável: L-FUNK-BPM, L-FUNK-150-BPM]
- Escolha o andamento que deixa a voz dentro da faixa de esticamento, de 0,9 a 1,1 da original: uma original perto de 130 fica a 130 [heurística · F86, F106 · calibrável: L-FUNK-BPM, L-ESTICAMENTO-MIN, L-ESTICAMENTO-MAX]

### Tamborzão

- Escreva o tamborzão como uma célula de dois tempos: o grave (`kick`) na cabeça da célula, e os tambores (`perc`) fazendo a síncope por cima, no "tum pa-pá pum pá" [heurística · F105]
- Mantenha o `kick` na cabeça de cada compasso e deixe o `perc` preencher os espaços; a força vem do enlace do grave com os tambores [heurística · F105]

### 808

- O `808` do funk acompanha o kick; para os dois não somarem no grave, diga o dono em `grave.dono` ou baixe o `volume` do `808` [heurística · F101, F103]

### Breque

- Use o breque (`pausa_antes_do_drop` ou `breque`) só antes do drop e não junte com rolo de kick [heurística · F101, F102]

### Sirene

- Use a `sirene` como marca de virada, não em toda virada, e nunca no mesmo build com `riser` e `filtro_fechando` [heurística · F101 · calibrável: L-FX-POR-BUILD]

### Voz

- Deixe a voz do MC na frente e seca; não a deixe sozinha e não a estique além da faixa de esticamento [heurística · F86, F106 · calibrável: L-ESTICAMENTO-MAX]
- No funk 150 dos bailes, as vozes ficavam mais agudas porque o DJ acelerava a música; o app estica sem mudar a altura, então subir para 150 BPM não muda o tom da voz [heurística · F106 · calibrável: L-FUNK-150-BPM]
- O campo `groove` do formato dois pode preencher o tamborzão com fills na virada; o desenho do tamborzão continua seu, em `kick` e `perc`, e o campo é assunto de tempo-e-groove [manual · direta · F113]

## O que evitar

- O funk a 120 BPM sobre "Guess" (130 BPM) e "Hot & Sexy" (125 BPM), como nos planos de 27/11: abaixo do funk clássico e esticando a voz sem precisar [heurística · F102, F106 · calibrável: L-FUNK-BPM]
- O `808` no mesmo padrão do kick com `volume` de 1,45 a 1,5 [heurística · F102 · calibrável: L-808-VOL]
- A `sirene` em todos os builds e breques junto com `riser` [heurística · F101, F102]

## Exemplos

- `exemplos/ruim-funk-120.json`: o cabeçalho e o `drop_1` de "Guess" de 27/11, a 120 BPM sobre uma original de 130.
- `exemplos/bom-funk-130.json`: o mesmo drop a 130 BPM, com o kick como dono do grave e o `808` nos espaços.
- `references/evidencias.md`: o que as fontes dizem do Volt Mix, do tamborzão e do 150 BPM, e o que é leitura minha.

## Como conferir

- `lint_musical`: `L-KICK-808`, `L-EMPILHAMENTO` e `L-ESTICAMENTO` somem.
- `previa_secoes`: `grave_parcela_do_pico` e `limiter_reducao_db` (p95) no drop.
- `verificar_plano`: `V-GRAVE-SOMADO` e `V-IMPACTO-DO-DROP` passam.

## Fontes

F86, F101, F102, F103, F105, F106, F113
