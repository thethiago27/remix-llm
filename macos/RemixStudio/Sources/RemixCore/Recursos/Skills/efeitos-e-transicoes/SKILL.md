---
name: efeitos-e-transicoes
description: Escolhe efeitos, cortes e caudas de cada seção sem empilhar transições. Distingue efeitos, loop vocal e loops do Catálogo de Sons. Use ao preencher fx ou breque e nos lints de empilhamento; tensão global pertence a tensao-e-drop.
license: uso pessoal
metadata:
  versao: "0.4.0"
  revisado_em: "2026-12-24"
  sintomas: "arranjo-sem-tensao drop-fraco artefatos"
  ferramentas: "obter_schema_plano lint_musical previa_secoes"
---

# Efeitos e transições

## Quando usar

- Ao escolher `fx` por seção ou decidir entre `pausa_antes_do_drop`, `breque` e `parada_de_fita`.
- Ao decidir se uma transição termina seca ou deixa eco e reverb depois do corte.
- Quando o lint apontar `L-EMPILHAMENTO` ou `L-BUILDS-IGUAIS`.

## O que fazer

### O que cada efeito faz

- Use `filtro_abrindo` para revelar a faixa na intro ou na volta do break, e `filtro_fechando` para retirar o grave durante o build [heurística · F103]
- Os efeitos só tratam o áudio que já toca: não há riser, impacto, sirene nem rolo; se a passagem pedir um deles, procure um loop de `textura` ou `percussao` com esse caráter [manual · direta · F113]
- Use `reverb_no_vocal` para afastar a voz numa passagem curta, como o break ou a ponte [heurística · F103]

### Corte contra cauda

- Para um drop seco, use `pausa_antes_do_drop` ou `breque` com `cauda: false`; para um respiro que ainda deixa eco ou reverb, use `breque` com `cauda: true` [manual · direta · F113]
- Com `F-BREQUE-COM-CAUDA`, `breque.tempos` aceita `1`, `2` ou `4`; sem o campo, o motor usa a duração e a cauda padrão definidas pelo schema [manual · direta · F113]
- Não junte `breque`, `pausa_antes_do_drop` e `parada_de_fita` na mesma seção; escolha a interrupção que comunica a transição [manual · direta · F113]

### Divisões em potências de dois

- Para o loop da voz, use `loop_compassos` de `1`, `2` ou `4`; stutters também soam mais previsíveis quando dividem a frase em metades [manual · a validar · F2, F3]
- Não confunda `vocal: "loop"` com `secoes[].loops`: o primeiro recorta a voz da fonte, e o segundo cita áudio do Catálogo de Sons que toca como camada da seção [manual · direta · F113]

### Efeitos sem grave

- Mantenha eco, reverb e outras caudas fora do subgrave; a cauda grave soma energia depois do corte e disputa com os loops de bateria e baixo [manual · a validar · F5]

### Efeitos da paleta 2

- Com `F-PALETA-2`, use `parada_de_fita` no último tempo e `eco_no_vocal` para repetir apenas o fim da frase [manual · direta · F113]
- `gate_ritmico` recorta a harmonia original e os loops harmônicos, não a voz; use-o como movimento de acompanhamento, sem esperar que corrija um stutter vocal [manual · direta · F113]

### Efeitos contra loops do catálogo

- Trate a entrada ou saída de um loop como decisão de arranjo: o motor o repete e o corta no limite da seção; use `fx` somente se a passagem ainda precisar de um gesto próprio [manual · direta · F113]

## O que evitar

- Encher a virada de gestos; o `drop_3` de "Hot & Sexy" mostrava como três ataques juntos escondem o próprio drop [heurística · F102]
- Repetir `filtro_fechando` e `pausa_antes_do_drop` em todos os builds sem mudar os loops [heurística · F101]
- Usar um loop do catálogo como se fosse uma cauda de efeito ou esperar que `breque` altere o arquivo do loop [manual · direta · F113]

## Exemplos

- `exemplos/ruim-build-cheio-de-fx.json`: build com quatro gestos concorrentes.
- `exemplos/bom-corte-seco.json`: build que termina sem cauda antes da volta do grave.
- `exemplos/bom-breque-com-cauda.json`: contraste entre respiro com cauda e corte seco.

## Como conferir

- `obter_schema_plano`: confirme quais efeitos e campos a combinação de flags aceita.
- `lint_musical`: elimine `L-EMPILHAMENTO` e `L-BUILDS-IGUAIS`.
- `previa_secoes`: ouça o último compasso do build e o primeiro do drop; o efeito deve revelar a entrada, não cobri-la.

## Fontes

F2, F3, F5, F101, F102, F103, F113
