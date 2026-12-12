---
name: tensao-e-drop
description: Como montar build, respiro e drop num remix de pista para o drop bater, com um efeito de tensão dominante por build. Use ao planejar ou revisar builds, breques e drops, quando o lint apontar L-EMPILHAMENTO, L-BUILDS-IGUAIS ou L-ROLO-E-BREQUE, ou quando o verificador reprovar V-IMPACTO-DO-DROP ou V-BUILD-MAIS-ALTO. Para ler a métrica e corrigir o nível, use loudness-e-dinamica; para o que cada efeito faz, efeitos-e-transicoes.
license: uso pessoal
metadata:
  versao: "0.2.0"
  revisado_em: "2026-12-11"
  sintomas: "arranjo-sem-tensao drop-fraco"
  ferramentas: "previa_secoes lint_musical verificar_plano"
---

# Tensão e drop

## Quando usar

- Ao planejar ou revisar builds, breques e drops.
- Quando o lint apontar `L-EMPILHAMENTO`, `L-BUILDS-IGUAIS` ou `L-ROLO-E-BREQUE`.
- Quando o verificador reprovar `V-IMPACTO-DO-DROP` ou `V-BUILD-MAIS-ALTO`.

## O que fazer

### Build, respiro e drop

- Faça o build crescer até o fim e termine com um respiro curto antes do drop: `pausa_antes_do_drop` ou `breque` [heurística · a validar · F35, F40]
- O respiro pode ser o campo `breque` do formato dois em vez de `pausa_antes_do_drop` nos fx; tempos, cauda e quando não juntar os dois estão em efeitos-e-transicoes [manual · direta · F113]
- No build, tire o `kick` ou deixe só caixa, palmas e chimbal marcando os tempos; guarde o kick e o grave para o drop [heurística · a validar · F35, F40]
- Traga de volta no drop, de uma vez, o kick e o grave: na rotina de breakdown, build e drop, o drop é a seção de maior resposta do corpo [validado · a validar · F36, F37]
- No drop, mude o timbre de uma vez (o grave e as camadas novas entram juntos), não só o volume: a força do drop acompanha a mudança do espectro, não a energia média [validado · a validar · F36, F37]

### Um recurso dominante por build

- Use no máximo 2 efeitos de tensão por build ou breque, entre `filtro_fechando`, `riser`, `sirene`, `rolo_de_caixa` e `pausa_antes_do_drop` [heurística · F101 · calibrável: L-FX-POR-BUILD]

### Variedade entre builds

- Dê a cada build um recurso dominante diferente: por exemplo, `filtro_fechando` no primeiro, `rolo_de_caixa` no segundo e `sirene` no terceiro [heurística · F101, F102]

### O que não combinar

- Não junte rolo de kick em semicolcheias no fim do build com `pausa_antes_do_drop`: o rolo prepara um ataque que a pausa corta [heurística · F102]

### Build abaixo do drop

- O fim do build não pode soar mais alto que o começo do drop; tire efeitos e camadas do build antes de subir o drop [heurística · F101 · calibrável: L-BUILD-MAIOR-QUE-DROP-LU]
- O drop precisa subir sobre o fim do build no Momentary; se não sobe, tire uma camada do build em vez de pôr `impacto` [heurística · calibrável: L-DROP-IMPACTO-MIN-LU]

## O que evitar

- O mesmo empilhamento em todos os builds: em "Guess" e em "Hot & Sexy", builds e breques usam juntos `filtro_fechando`, `riser`, `sirene` e `pausa_antes_do_drop` [heurística · F101, F102]
- O `build_1` de "Guess": rolo de kick em semicolcheias no último compasso junto com `pausa_antes_do_drop` [heurística · F102]
- Drop mais baixo que o fim do build: nos dois planos de 27/11, o drop ficou de 1,0 a 1,4 LU abaixo em 2 de 3 transições [heurística · F101 · calibrável: L-BUILD-MAIOR-QUE-DROP-LU]

## Exemplos

- `exemplos/ruim-guess-builds.json`: os três builds de "Guess" de 27/11, empilhados e iguais, com o rolo de kick junto da pausa.
- `exemplos/bom-builds-alternados.json`: os mesmos três, corrigidos, cada um com um recurso dominante.
- `references/evidencias.md`: os estudos de breakdown, build e drop, com os números e as ressalvas.

## Como conferir

- `lint_musical`: `L-EMPILHAMENTO`, `L-BUILDS-IGUAIS` e `L-ROLO-E-BREQUE` somem.
- `previa_secoes` do fim do build com o começo do drop: no drop, `impacto` traz `delta_momentary_lu`, `delta_grave_db` e `delta_fluxo`; os três devem subir.
- `verificar_plano`: `V-IMPACTO-DO-DROP` e `V-BUILD-MAIS-ALTO` passam.

## Fontes

F35, F36, F37, F38, F40, F101, F102, F113
