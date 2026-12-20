---
name: loudness-e-dinamica
description: Interpreta loudness, true peak, limiter e contraste entre seções. Orienta volume de stems, sintes e loops, além de master, saturação, reverb e palco Atmos. Use nos portões V-BUILD-MAIS-ALTO, V-IMPACTO-DO-DROP, V-PICO e V-TRUE-PEAK.
license: uso pessoal
metadata:
  versao: "0.5.0"
  revisado_em: "2026-12-19"
  sintomas: "arranjo-sem-tensao voz-escondida grave-embolado"
  ferramentas: "previa_secoes registrar_plano verificar_plano"
---

# Loudness e dinâmica

## Quando usar

- Ao interpretar as métricas de `previa_secoes` e `verificar_plano`.
- Quando o build parece maior que o drop, o limiter trabalha demais ou o pico passa do teto.
- Ao ajustar volume de loops e camadas, `master`, `saturacao`, `reverb` ou `espacial`.

## O que fazer

### Momentary e Short-term

- Use o Momentary, com janela de `0,4` s, para respiros e ataques; use o Short-term, com janela de `3` s, para a energia da frase [formalizado · direta · F81]

### Contraste entre seções

- Faça o drop crescer por mudança de espectro e arranjo, não pelo volume médio do remix inteiro [validado · a validar · F36, F37]
- Mantenha break e build abaixo do drop na curva de energia [validado · a validar · F14]
- Não persiga uma faixa dinâmica global como sinal de sucesso; o plano controla melhor o contraste local [validado · a validar · F56]

### Volume, loops e limiter

- Para ganhar impacto, retire camadas do build antes de aumentar o drop; o limiter devolve o excesso em redução de ganho [heurística · F101 · calibrável: L-DROP-IMPACTO-MIN-LU]
- Ajuste `secoes[].loops[].volume` depois de confirmar papel, esticamento e compatibilidade; volume não corrige choque harmônico, duplicação de bateria ou grave somado [manual · direta · F113]
- Julgue timbres sampleados pelo áudio resolvido na prévia e na Ficha de Sons; não compense preventivamente uma procedência que o app já calibra ou pode substituir por fallback [manual · direta · F113]

### LRA

- Não use o LRA de uma prévia curta ou com silêncio na borda para decidir a dinâmica do plano [formalizado · direta · F82]

### Palco do Dolby Atmos (`espacial`)

- Use `espacial` apenas para o palco de `atmos_adm.wav`: `abertura`, `movimento` e `altura` vão de `0` a `1`, na raiz ou por seção, sem mudar o estéreo [manual · direta · F112]
- Sem intenção específica, preserve o padrão do kit; o papel da seção já deixa versos mais contidos, drops mais amplos e builds em elevação [manual · direta · F112]
- Para ampliar um drop, altere o `espacial` daquela seção; não use o campo para tentar ganhar loudness [manual · a validar · F112]

### Master e saturação da raiz

- Com `F-MASTER-ESTUDIO`, use `master.perfil`, `largura` e `cola` para a cor global; não tente corrigir contraste entre seções no master [manual · direta · F113]
- Com `F-SAT-NEURAL`, use `saturacao` para escolher perfil, drive e buses; em subgrave pesado, `bypass_below_hz` entre `110` e `130` Hz pode preservar o sub limpo [manual · a validar · F113]
- Saturação muda a cor e os harmônicos do bus, não substitui correção de nível, pico ou arranjo [manual · direta · F113]
- Com `F-COMP-ESTUDIO`, o motor escolhe os circuitos de compressão sem campo novo; avalie o resultado, sem inventar controles [manual · direta · F113]
- Com `F-REVERB-ESTUDIO`, `reverb` ajusta `sala`, `pre_delay_ms` e `mono_maker_hz`; preserve o grave mono quando a cauda começar a ocupar o sub [manual · direta · F113]

## O que evitar

- Build de `1,0` a `1,4` LU acima do drop, como em duas das três transições medidas nos planos de referência [heurística · F101 · calibrável: L-BUILD-MAIOR-QUE-DROP-LU]
- Julgar um respiro de um tempo pelo Short-term, que mistura o entorno [formalizado · direta · F81]
- Subir todos os loops e instrumentos porque um timbre parece discreto antes de ouvir o render resolvido [manual · direta · F113]
- Usar `espacial`, `master` ou `saturacao` como substituto de entrada e retirada de elementos [manual · direta · F112, F113]

## Exemplos

- `exemplos/leitura-da-previa.json`: leitura das métricas de build e drop.
- `exemplos/ruim-build-mais-alto.json`: build empilhado que supera o drop.
- `exemplos/master-e-saturacao.json`: campos globais e o que cada um controla.
- `references/evidencias.md`: definições e limites das métricas de loudness.

## Como conferir

- `previa_secoes`: compare `lufs_integrado`, `lufs_short_term`, `limiter_reducao_db` e o `delta_momentary_lu` do impacto.
- `registrar_plano`: com sons ativos, confira volumes, timbres e fallbacks na Ficha de Sons.
- `verificar_plano`: passam `V-BUILD-MAIS-ALTO`, `V-IMPACTO-DO-DROP`, `V-PICO` e `V-TRUE-PEAK`.
- No Atmos, leia `atmos.json` para desmascaramento vocal, desequilíbrio lateral, resumo por seção e limitador.

## Fontes

F14, F36, F37, F56, F79, F80, F81, F82, F101, F112, F113
