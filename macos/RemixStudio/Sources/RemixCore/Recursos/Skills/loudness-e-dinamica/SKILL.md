---
name: loudness-e-dinamica
description: Como ler as métricas de loudness da prévia e do verificador (Momentary, Short-term, LRA, true peak, redução do limiter) e como fazer contraste de energia entre seções sem empurrar volume. Use ao ler uma prévia, quando o drop não sobe sobre o build, quando o verificador reprovar V-BUILD-MAIS-ALTO, V-IMPACTO-DO-DROP, V-PICO ou V-TRUE-PEAK, e ao ajustar o palco do master Dolby Atmos (o espacial do plano) e o master e a saturacao da raiz do plano. Não cobre montar o build; isso é tensao-e-drop.
license: uso pessoal
metadata:
  versao: "0.4.0"
  revisado_em: "2026-12-13"
  sintomas: "arranjo-sem-tensao voz-escondida"
  ferramentas: "previa_secoes verificar_plano"
---

# Loudness e dinâmica

## Quando usar

- Ao ler as métricas de `previa_secoes` e de `verificar_plano`.
- Quando o drop não sobe sobre o build, ou o build soa mais alto que o drop.
- Quando o verificador reprovar `V-BUILD-MAIS-ALTO`, `V-IMPACTO-DO-DROP`, `V-PICO` ou `V-TRUE-PEAK`.
- Ao ajustar `plano.espacial` ou `secoes[].espacial` de um render com o master Dolby Atmos (Saída ▸ Exportar Dolby Atmos).

## O que fazer

### Momentary e Short-term

- Para um respiro de um ou dois tempos, olhe o Momentary, de janela 0,4 s; para a energia de uma frase, o Short-term, de janela 3 s; os dois são medidos sem gate [formalizado · direta · F81]

### Contraste entre seções

- Faça o contraste entre seções, não o volume do remix inteiro: a força do drop acompanha a mudança do espectro, não a energia média [validado · a validar · F36, F37]
- Deixe o break e os builds abaixo do drop em energia: nas faixas de pista anotadas, o drop é a seção de mais energia por banda [validado · a validar · F14]
- Não persiga uma faixa dinâmica do remix inteiro: ela não prevê sucesso; o que o plano controla é o contraste entre as seções [validado · a validar · F56]

### Volume e limiter

- Não suba o `volume` das camadas para ganhar loudness: o limiter do master corta o excesso, e a redução de ganho sobe [heurística · F101 · calibrável: L-TETO-DBFS]
- Para o drop subir, tire camadas do build em vez de pôr mais no drop [heurística · F101 · calibrável: L-DROP-IMPACTO-MIN-LU]

### LRA

- Não julgue a dinâmica pelo LRA de um trecho curto de prévia: em programas curtos, ou com silêncio na borda, o LRA sai enganosamente alto [formalizado · direta · F82]

### Palco do Dolby Atmos (`espacial`)

- Use o `espacial` só para o palco do `atmos_adm.wav`: `abertura`, `movimento` e `altura` vão de `0` a `1`, na raiz ou por seção (a seção sobrescreve só as chaves que traz), e não mudam o `remix.wav`, os stems nem o loudness do estéreo [manual · direta · F112]
- Sem motivo no pedido, deixe o padrão do kit: o funk sai mais direto e firme, os demais mais envolventes [manual · direta · F112]
- O papel da seção já dá a forma do palco: o verso contido, o drop amplo, o intro, o breque e o outro mais fundos, e o fx e os sintes subindo no build [manual · direta · F112]
- Os controles escalam essa forma: a `abertura` alarga os pares e os recua, o `movimento` balança o centro lateral, e a `altura` sobe o palco em z, a subida do build junto [manual · direta · F112]
- Para o drop envolver mais, suba `abertura` e `movimento` só na seção do drop [manual · a validar · F112]

### Master e saturação da raiz

- Com `F-MASTER-ESTUDIO` ligada neste job, `master` na raiz ajusta o plano inteiro por `perfil` (`house`, `rave`, `brazilian_bass`, `piano_house`, `funk`, `garage`, `transparente`), `largura` de `0` a `1` e `cola` de `0` a `1`; sem o campo, o perfil segue o kit [manual · direta · F113]
- Não use `master` para fazer o drop subir sobre o build; isso se faz nas seções, e o master só muda cor e largura do plano inteiro [manual · a validar · F113]
- Com `F-SAT-NEURAL` ligada neste job, `saturacao` na raiz escolhe `perfil` (`calor`, `fita` ou `clube`), `drive` de `0` a `1`, `buses` (`bateria`, `baixo`, `master`) sem repetir bus e opcionalmente `bypass_below_hz` (`0` full-band padrão ou `30` a `250` Hz); sem o campo, o padrão é `fita`, `0,35`, bateria e master [manual · direta · F113]
- Em sub-grave pesado (funk, rave, brazilian bass), `saturacao.bypass_below_hz` entre `110` e `130` Hz mantém o sub limpo em paralelo sem embolar o grave [manual · a validar · F113]
- Saturação muda a cor do bus, não o nível dele; não conte com `saturacao` para corrigir build mais alto que o drop nem pico no teto [manual · direta · F113]
- Com `F-COMP-ESTUDIO` ligada, o motor troca a compressão por circuitos modelados com Stereo Link (Opto na voz, FET nos chops, VCA Hermite na bateria funk e no master) sem exigir campo novo no plano [manual · direta · F113]
- Com `F-REVERB-ESTUDIO` ligada, `reverb` na raiz opcionalmente ajusta a sala FDN de estúdio (`sala`, `pre_delay_ms` de `0` a `80` e `mono_maker_hz` de `40` a `250` ou `0`) sem sujar os graves estéreo [manual · direta · F113]

## O que evitar

- Build mais alto que o drop: nos planos de 27/11, o drop ficou de 1,0 a 1,4 LU abaixo do fim do build em 2 de 3 transições [heurística · F101 · calibrável: L-BUILD-MAIOR-QUE-DROP-LU]
- Julgar um respiro de um tempo pelo Short-term, que mistura o respiro com o que vem antes e depois [formalizado · direta · F81]
- Baixar a `abertura` para abrir espaço para a voz: a guarda já tira os objetos do cone frontal dela em qualquer valor, e uma abertura menor junta os pares no centro, perto dela [manual · direta · F112]
- Usar o `espacial` para ganhar loudness: o master Atmos é normalizado no fold-down `5.1`, com teto de true peak, e os controles só mudam posições [manual · direta · F112]

## Exemplos

- `exemplos/leitura-da-previa.json`: as métricas de uma prévia de build e drop e o que cada número diz.
- `exemplos/ruim-build-mais-alto.json`: o `build_1` de "Hot & Sexy" de 27/11, com quatro efeitos e o drop abaixo dele.
- `exemplos/master-e-saturacao.json`: a raiz com `master` e `saturacao` preenchidos e o que cada chave muda.
- `references/evidencias.md`: as normas de loudness e o que elas definem.

## Como conferir

- `previa_secoes`: por seção, `lufs_integrado`, `lufs_short_term` (p50) e `limiter_reducao_db` (p95); no drop, `impacto` com `delta_momentary_lu`.
- `verificar_plano`: `V-BUILD-MAIS-ALTO` e `V-IMPACTO-DO-DROP` (suaves), `V-PICO` e `V-TRUE-PEAK` (duros, com `L-TETO-DBFS`, `L-PICO-FOLGA-DB` e `L-TRUE-PEAK-MARGEM-DB`).
- `atmos.json` do render com o Atmos: `desmascaramento_vocal_medio` (a voz livre dos objetos que soam como ela), `desequilibrio_lr_medio`, `resumo_por_secao` e `limitado_por`.

## Fontes

F14, F36, F37, F56, F79, F80, F81, F82, F101, F112, F113
