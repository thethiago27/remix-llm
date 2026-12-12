---
name: efeitos-e-transicoes
description: O que cada efeito do plano faz no áudio (filtros, riser, virada, rolo de caixa, impacto, pausa, reverb, sirene e os da paleta 2), quando cortar seco e quando deixar cauda com o campo breque, e por que rolos, loops e stutters dividem em potências de dois. Use ao escolher a lista fx de cada seção, ao decidir entre pausa, breque e parada_de_fita, ou quando o lint apontar efeitos empilhados.
license: uso pessoal
metadata:
  versao: "0.2.0"
  revisado_em: "2026-12-11"
  sintomas: "arranjo-sem-tensao"
  ferramentas: "lint_musical previa_secoes"
---

# Efeitos e transições

## Quando usar

- Ao escolher a lista `fx` de cada seção.
- Ao decidir entre `pausa_antes_do_drop` e `breque`, e entre corte seco e cauda.
- Quando o lint apontar `L-EMPILHAMENTO` ou `L-BUILDS-IGUAIS` (as regras de quantos efeitos usar estão em `tensao-e-drop`).

## O que fazer

### O que cada efeito faz

- Use `filtro_abrindo` (passa-baixas abrindo) para entrar devagar, na intro ou na volta de um break [heurística · F103]
- Use `filtro_fechando` (passa-altas subindo) no build: ele tira o grave aos poucos e devolve tudo no drop [heurística · F103]
- Use `riser` (ruído subindo) para apontar o drop; ele soma agudo e enche o fim do build [heurística · F103]
- Use `virada` (rufar de palmas no último compasso) e `rolo_de_caixa` (rufar de caixa acelerando) para marcar o fim de uma frase [heurística · F103]
- Use `impacto` (estrondo no começo do drop) só quando o drop não tiver outro ataque forte [heurística · F103]
- Use `reverb_no_vocal` para afastar a voz no break [heurística · F103]
- Use `sirene` como marca de virada do funk de baile, não como enchimento [heurística · F103]

### Corte contra cauda

- Para o drop bater, corte seco antes dele: `pausa_antes_do_drop`, ou `breque` com `cauda` falsa; um eco ou reverb que segue depois do corte só serve de respiro suave, com `breque` e `cauda` verdadeira [manual · a validar · F1]
- Com `F-BREQUE-COM-CAUDA` ligada neste job, o campo `breque` usa `tempos` `1`, `2` ou `4` e `cauda` verdadeira para respiro com eco ou reverb depois do corte, e `cauda` falsa para corte seco; sem o campo, `tempos` vale `1` e `cauda` vale verdadeira [manual · direta · F113]
- Não junte `breque` com `pausa_antes_do_drop` na mesma seção; use um só respiro, e o equivalente da pausa no campo é `tempos` `1` com `cauda` falsa [manual · direta · F113]

### Divisões em potências de dois

- Rolos, loops e stutters dividem em metades: `loop_compassos` de `4`, `2` ou `1`, e rolos que aceleram por semicolcheias [manual · a validar · F2, F3]

### Efeitos sem grave

- Deixe o grave fora dos efeitos de cauda: eco e reverb no grave embolam o kick e o baixo [manual · a validar · F5]

### Efeitos da paleta 2

- Estes efeitos só existem com `F-PALETA-2` ligada neste job; sem a flag o schema não os lista e o motor não os honra [manual · direta · F113]
- Use `downlifter` (ruído descendo) na saída do drop e `prato_reverso` (prato ao contrário) logo antes do drop que vem [manual · direta · F113]
- Use `parada_de_fita` como tape stop no último tempo; não junte com `breque` nem com `pausa_antes_do_drop` na mesma seção [manual · direta · F113]
- `eco_no_vocal` repete só o último tempo da voz; `gate_ritmico` corta harmonia e sintes em semicolcheias, sem cortar a voz [manual · direta · F113]

## O que evitar

- O começo do drop cheio de efeitos: `impacto`, `sirene` e `virada` juntos no `drop_3` de "Hot & Sexy" de 27/11 [heurística · F102]
- `filtro_fechando`, `riser` e `sirene` em todos os builds (ver `tensao-e-drop`) [heurística · F101]

## Exemplos

- `exemplos/ruim-drop-cheio-de-fx.json`: o `drop_3` de "Hot & Sexy" de 27/11, com três efeitos no começo do drop.
- `exemplos/bom-corte-seco.json`: um build que corta seco com `breque` sem cauda e um drop só com o kick e o grave voltando.
- `exemplos/bom-breque-com-cauda.json`: o respiro como campo `breque` com cauda e, logo depois, o corte seco equivalente sem cauda.

## Como conferir

- `previa_secoes`: no drop, `impacto` com `delta_fluxo` e `delta_grave_db`; um drop que bate muda o espectro de uma vez.
- `lint_musical`: `L-EMPILHAMENTO` e `L-BUILDS-IGUAIS` somem.

## Fontes

F1, F2, F3, F5, F101, F102, F103, F113
