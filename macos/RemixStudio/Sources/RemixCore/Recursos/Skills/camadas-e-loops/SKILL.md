---
name: camadas-e-loops
description: Referência central para pesquisar e citar loops e timbres do Catálogo de Sons. Cobre papéis, volume, esticamento, compatibilidade por seção, variedade, IDs e Ficha de Sons. Use com F-SONS-DO-CATALOGO ou nos lints L-LOOP-* e L-TIMBRE-INCOERENTE.
license: uso pessoal
metadata:
  versao: "0.2.0"
  revisado_em: "2026-12-19"
  sintomas: "arranjo-repetitivo choque-harmonico grave-embolado voz-escondida"
  ferramentas: "obter_schema_plano buscar_sons lint_musical registrar_plano previa_secoes verificar_plano"
---

# Camadas e loops

## Quando usar

- Quando o pedido trouxer um Resumo do Catálogo e `obter_schema_plano` expuser `secoes[].loops` ou `timbres`.
- Ao decidir se um loop entra numa seção, qual papel ele cumpre ou qual timbre toca um instrumento.
- Quando o lint apontar `L-LOOP-CHOQUE`, `L-LOOP-ESTICAMENTO`, `L-LOOP-HARMONIA-DUPLA`, `L-LOOP-BATERIA-DUPLA`, `L-LOOP-REPETIDO` ou `L-TIMBRE-INCOERENTE`.

## O que fazer

### Pesquisar sem inventar

- Use o Resumo do Catálogo como mapa e chame `buscar_sons` com um objetivo por vez: tipo, papel ou instrumento, consulta curta e os IDs das seções da original relevantes; a ferramenta devolve metadados, não caminhos nem áudio [manual · direta · F113]
- Cite somente IDs devolvidos por `buscar_sons` ou candidatos do schema; para reconferir um ID, peça-o em `ids` e use o formato detalhado em vez de reconstruí-lo pelo nome [manual · direta · F113]

### Papéis e volumes

- Cada seção aceita até `3` loops; cada item usa `id`, `volume` de `0,2` a `1,5` e `papel` opcional. O papel deve estar entre os permitidos para o recurso [manual · direta · F113]
- Use `percussao` para top loops, shaker e tamborim sobre a bateria programada; reserve `bateria` para um loop de kit completo, `baixo` para a linha grave, `harmonico` para acordes e `textura` para cama tonal ou atmosférica [heurística · F103]
- Comece camadas de fundo com `harmonico` e `textura` entre `0,4` e `0,8`, e `percussao` entre `0,6` e `1`; ajuste pela prévia, sem usar o volume para esconder incompatibilidade [heurística · F103 · calibrável: L-LOOP-COMPAT-MIN]

### Esticamento confortável

- Prefira esticamento entre `0,9` e `1,12`; fora dessa faixa, mesmo quando o plano ainda aceita o loop, transientes e timbre podem soar artificiais [heurística · F103 · calibrável: L-LOOP-ESTIC-MIN, L-LOOP-ESTIC-MAX]
- O validador aceita somente loops entre `0,8` e `1,25` para o BPM do plano; fora disso, escolha outro recurso em vez de forçar o ID [manual · direta · F113]

### Compatibilidade harmônica

- Para `baixo`, `harmonico` ou `textura`, informe em `buscar_sons` os IDs `S…` das seções da original usadas como `fonte` onde o loop tocará e escolha compatibilidade de pelo menos `0,5` em cada uma [heurística · F87 · calibrável: L-LOOP-COMPAT-MIN]
- Leia a transposição calculada pela busca; não altere o ID nem some outra transposição manual ao loop [manual · direta · F113]
- Se `V-CHOQUE` reprovar uma seção com loop tonal, retire primeiro o loop de menor compatibilidade, registre e verifique antes de reescrever a harmonia inteira [heurística · F87 · calibrável: L-LOOP-COMPAT-MIN]

### Evitar camadas duplas

- Não use loop `harmonico` junto de `harmonia_original: true` na mesma seção, salvo se a prévia confirmar que a duplicação é intencional [heurística · F103 · calibrável: L-LOOP-DUPLO]
- Não combine loop `bateria` com `kick` programado na mesma seção; para acrescentar movimento sobre o kick, procure `percussao` [heurística · F103 · calibrável: L-LOOP-DUPLO]

### Variedade entre seções

- Evite o mesmo loop em `0,8` ou mais das seções: faça a camada entrar e sair com a forma, ou alterne recursos entre verso, build, drop e break [heurística · F103 · calibrável: L-LOOP-REPETIDO-FRAC]

### Timbres por gênero

- Em `timbres.sintes` e `timbres.baixo`, associe cada chave a um ID de instrumento compatível com a categoria; em `timbres.bateria`, use um ID de kit. Use `"sintese"` quando quiser preservar a síntese clássica [manual · direta · F113]
- Para `supersaw`, `acid`, `808`, `reese` e outros timbres eletrônicos característicos, prefira `"sintese"` quando a busca não trouxer um patch equivalente claro [heurística · F103 · calibrável: L-TIMBRE-INCOERENTE]
- Omitir uma escolha deixa o ranqueador resolver o primeiro candidato disponível; depois de registrar, leia a Ficha de Sons para saber o que de fato foi resolvido e se houve fallback [manual · direta · F113]

### Confirmar o resultado

- Trate a `ficha_de_sons` de `registrar_plano` como confirmação dos loops, transposições, compatibilidades e timbres resolvidos; a Trava de Sons é persistida pelo app e não é um campo que o planejador escreve [manual · direta · F113]

## O que evitar

- Copiar um ID de exemplo, deduzi-lo pelo nome ou citar caminho local; IDs válidos vêm do retrato deste job [manual · direta · F113]
- Preencher todas as seções com o mesmo loop só porque ele ficou em primeiro na busca [heurística · F103 · calibrável: L-LOOP-REPETIDO-FRAC]
- Manter loop tonal abaixo de `0,5`, usar loop fora da faixa confortável sem ouvir ou compensar choque com mais volume [heurística · F87 · calibrável: L-LOOP-COMPAT-MIN, L-LOOP-ESTIC-MIN, L-LOOP-ESTIC-MAX]
- Escolher um patch cuja categoria não corresponde à chave de `timbres` [heurística · F103 · calibrável: L-TIMBRE-INCOERENTE]

## Exemplos

- `exemplos/bom-camadas-com-loops.json`: estrutura de plano com percussão entrando por seção, loop harmônico sem `harmonia_original` e timbres explícitos; os IDs são ilustrativos e devem ser substituídos pelos retornados no job.

## Como conferir

- `buscar_sons`: revise `esticamento`, `transposicao` e `compatibilidade` das seções antes de citar o ID.
- `lint_musical`: zere `L-LOOP-CHOQUE` e responda aos avisos de duplicação e esticamento.
- `registrar_plano`: compare a `ficha_de_sons` com a intenção do arranjo.
- `previa_secoes` e `verificar_plano`: confirme voz, grave, choque e contraste com os sons realmente resolvidos.

## Fontes

F87, F103, F113
