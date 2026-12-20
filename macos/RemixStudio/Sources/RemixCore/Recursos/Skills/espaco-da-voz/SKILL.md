---
name: espaco-da-voz
description: Mantém a voz acima de stems, sintes, chops e loops na faixa de presença. Use quando a voz some, no lint L-HARMONIA-EM-TUDO ou no portão V-SMR-DA-VOZ. Choque de notas pertence a harmonia-e-afinacao; escolha de loop pertence a camadas-e-loops.
license: uso pessoal
metadata:
  versao: "0.3.0"
  revisado_em: "2026-12-19"
  sintomas: "voz-escondida artefatos"
  ferramentas: "inspecionar_analise buscar_sons lint_musical previa_secoes registrar_plano verificar_plano"
---

# Espaço da voz

## Quando usar

- Quando a voz some ou disputa atenção com camadas no verso, build ou drop.
- Quando o lint apontar `L-HARMONIA-EM-TUDO`.
- Quando o verificador reprovar `V-SMR-DA-VOZ`.

## O que fazer

### Voz acima das camadas na presença

- Onde a voz canta, reduza sintes de `papel: "acordes"` no registro médio, chops simultâneos e loops `harmonico` ou `textura` densos; tire uma camada antes de subir o volume de todas [heurística · F101 · calibrável: L-SMR-MIN-DB]
- Se o timbre amostra um patch muito presente, baixe a camada ou escolha outro candidato; trocar o timbre não muda o padrão nem resolve automaticamente o mascaramento [heurística · F103]
- Para avaliar um loop tonal junto da voz, busque-o com as seções corretas e confirme a Ficha de Sons antes da prévia; o som resolvido é o que o medidor ouvirá [manual · direta · F113]

### harmonia_original como cama

- Use `harmonia_original` como cama quando ela sustenta a voz e retire-a quando sintes ou loops harmônicos já cumprem a mesma função [heurística · F101 · calibrável: L-HARM-FRAC]
- Em builds e breaks, deixe `harmonia_original` em no máximo `0,5` das seções e preserve espaço para a mudança de densidade [heurística · F101 · calibrável: L-HARM-FRAC]
- Não combine `harmonia_original: true` com loop `harmonico` por padrão; se a densidade for intencional, confirme na prévia e responda ao aviso `L-LOOP-HARMONIA-DUPLA` [heurística · F103 · calibrável: L-LOOP-DUPLO]

### Uma voz de cada vez

- Não ponha chops por cima da voz principal quando as duas cruzarem por mais de `2` segundos; escolha uma delas como foco [heurística · a validar · F22]
- Mantenha a frase principal contínua quando o acompanhamento muda entre seções [heurística · a validar · F59]

### Sintes e efeitos que disputam

- Use `reverb_no_vocal` numa passagem curta; nos drops, prefira a voz mais seca e à frente [heurística · F103]
- `eco_no_vocal` repete somente o último tempo e não deve virar uma segunda cama vocal durante o drop [manual · direta · F113]
- Sempre que houver voz, mantenha alguma base por baixo; exponha o stem sozinho apenas num respiro curto e deliberado [heurística · F103]

## O que evitar

- `harmonia_original` em quase todo o plano, como em `8` de `10` seções de "Guess" e `7` de `9` de "Hot & Sexy" [heurística · F101, F102 · calibrável: L-HARM-FRAC]
- Empilhar `harmonia_original`, pluck, supersaw e loop harmônico durante a mesma frase vocal [heurística · F102]
- Tentar corrigir `V-SMR-DA-VOZ` escolhendo um timbre mais alto ou aumentando o master [heurística · F101]

## Exemplos

- `exemplos/ruim-hot-sexy-harmonia.json`: harmonia original presente até onde deveria haver espaço.
- `exemplos/bom-cama-onde-canta.json`: cama preservada nos trechos úteis e retirada onde outras camadas assumem.
- `references/evidencias.md`: evidências e limites sobre voz contra o restante da mixagem.

## Como conferir

- `previa_secoes`: compare `smr_presenca_db_por_compasso` nas frases cantadas.
- `registrar_plano`: com sons ativos, confira quais timbres e loops a Ficha de Sons resolveu.
- `verificar_plano`: `V-SMR-DA-VOZ` passa com `L-SMR-MIN-DB` e `L-SMR-FRACAO-MAX`.
- `lint_musical`: `L-HARMONIA-EM-TUDO` e a duplicação harmônica deixam de aparecer.

## Fontes

F22, F59, F83, F84, F101, F102, F103, F113
