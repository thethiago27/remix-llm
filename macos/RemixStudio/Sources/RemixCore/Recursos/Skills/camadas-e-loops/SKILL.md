---
name: camadas-e-loops
description: Referência central para pesquisar e citar loops do Catálogo de Sons, a base de todo remix. Cobre papéis, volume, esticamento, compatibilidade por seção, variedade, IDs e Ficha de Sons. Use em todo plano com loops e nos lints L-LOOP-*.
license: uso pessoal
metadata:
  versao: "0.6.0"
  revisado_em: "2026-12-26"
  sintomas: "arranjo-repetitivo choque-harmonico grave-embolado voz-escondida"
  ferramentas: "obter_schema_plano buscar_sons lint_musical registrar_plano previa_secoes verificar_plano"
---

# Camadas e loops

## Quando usar

- Em todo plano com `buscar_sons` declarado: a bateria, o baixo e a harmonia novos vêm de `secoes[].loops` e, com a `F-INSTRUMENTOS`, dos músicos de `secoes[].instrumentos`.
- Ao decidir se um loop entra numa seção ou qual papel ele cumpre.
- Quando o lint apontar `L-LOOP-CHOQUE`, `L-LOOP-ESTICAMENTO`, `L-LOOP-HARMONIA-DUPLA`, `L-LOOP-BATERIA-DUPLA`, `L-LOOP-REPETIDO` ou `L-LOOP-CAMADAS`.

## O que fazer

### Pesquisar sem inventar

- Use o Resumo do Catálogo como mapa e chame `buscar_sons` com um objetivo por vez: papel, tags, consulta curta e os IDs das seções da original relevantes; a ferramenta devolve metadados, não caminhos nem áudio [manual · direta · F113]
- Cite somente IDs devolvidos por `buscar_sons` ou candidatos do schema; para reconferir um ID, peça-o em `ids` e use o formato detalhado em vez de reconstruí-lo pelo nome [manual · direta · F113]

### Papéis e volumes

- Cada seção aceita até `6` loops; cada item usa `id`, `volume` de `0,2` a `1,5` e, opcionais, `papel`, `entra` e `sai`. O papel deve estar entre os permitidos para o recurso [manual · direta · F113]
- O que não vier de loop vem da voz, dos chops, dos stems originais ou, com a `F-INSTRUMENTOS`, de um músico do app; o plano nunca escreve notas [manual · direta · F113]
- Monte a base de um drop com um loop de `bateria`, um de `baixo` e um `harmonico`; troque um deles por `percussao` ou `textura` quando a seção pedir outra cor [heurística · F103]
- Use `bateria` para o kit completo, `percussao` para top loops, shaker e tamborim, `baixo` para a linha grave, `harmonico` para acordes e riffs e `textura` para cama tonal ou atmosférica [heurística · F103]
- Comece camadas de fundo com `harmonico` e `textura` entre `0,4` e `0,8`, e `percussao` entre `0,6` e `1`; ajuste pela prévia, sem usar o volume para esconder incompatibilidade [heurística · F103 · calibrável: L-LOOP-COMPAT-MIN]

### Entrada e saída

- `entra` e `sai` são o primeiro e o último compasso da seção em que o loop toca, a partir de `1` e inclusivos; sem eles, o loop toca a seção inteira, e o mesmo loop pode voltar em compassos que não se cruzam [manual · direta · F113]
- Mantenha até `3` loops soando no mesmo compasso; para mais variedade, faça um sair quando outro entra, em pontos de `4` compassos [heurística · F103 · calibrável: L-LOOP-CAMADAS-MAX]

### Esticamento confortável

- Prefira esticamento entre `0,9` e `1,12`; fora dessa faixa, mesmo quando o plano ainda aceita o loop, transientes e timbre podem soar artificiais [heurística · F103 · calibrável: L-LOOP-ESTIC-MIN, L-LOOP-ESTIC-MAX]
- O validador aceita somente loops entre `0,8` e `1,25` para o BPM do plano; fora disso, escolha outro recurso em vez de forçar o ID [manual · direta · F113]

### Compatibilidade harmônica

- Para `baixo`, `harmonico` ou `textura`, informe em `buscar_sons` os IDs `S…` das seções da original usadas como `fonte` onde o loop tocará e escolha compatibilidade de pelo menos `0,5` em cada uma [heurística · F87 · calibrável: L-LOOP-COMPAT-MIN]
- Leia a transposição calculada pela busca; não altere o ID nem some outra transposição manual ao loop [manual · direta · F113]
- Se `V-CHOQUE` reprovar uma seção com loop tonal, retire primeiro o loop de menor compatibilidade, registre e verifique antes de reescrever a harmonia inteira [heurística · F87 · calibrável: L-LOOP-COMPAT-MIN]

### Evitar camadas duplas

- Não use loop `harmonico` junto de `harmonia_original: true` na mesma seção, salvo se a prévia confirmar que a duplicação é intencional [heurística · F103 · calibrável: L-LOOP-DUPLO]
- Não combine loop `bateria` com `bateria_original: true` na mesma seção; para acrescentar movimento sobre a bateria da música, procure `percussao` [heurística · F103 · calibrável: L-LOOP-DUPLO]

### Variedade entre seções

- Evite o mesmo loop em `0,8` ou mais das seções: faça a camada entrar e sair com a forma, ou alterne recursos entre verso, build, drop e break; no segundo drop, troque o loop de bateria ou some outra camada [heurística · F103 · calibrável: L-LOOP-REPETIDO-FRAC]

### Estilo pelo loop

- O som de um gênero vem da escolha do loop: use `tags` e `consulta` com o caráter do pedido, como piano, guitarra, 808, shaker ou synth, e navegue por `tags_disponiveis` [manual · direta · F113]
- Loops do mesmo pacote costumam combinar em timbre e tom; prefira-os quando a compatibilidade empatar [heurística · F103]

### Batidas avulsas

- Para um impacto, uma virada ou um reforço, chame `buscar_sons` com `tipo: batida` e cite o ID em `secoes[].batidas` com `compasso` e `tempo`; cada item toca uma vez [manual · direta · F113]
- O plano aceita até `8` batidas por seção, em até `2` compassos dela (`1` nas de menos de `4` compassos): elas não substituem o loop de `bateria` [manual · direta · F113]
- Ponha o impacto no tempo `1` do compasso `1` do drop e a virada no último compasso da seção anterior; use poucas peças e confira na prévia [heurística · F103]

### Músicos do app

- Com a `F-INSTRUMENTOS`, `secoes[].instrumentos` aceita um músico de cada `tipo` listado em `obter_schema_plano`; você dá `timbre`, `estilo`, `complexidade`, `intensidade` e `segue`, e o app compõe nos acordes da seção [manual · direta · F113]
- Escale o músico quando nenhum loop do papel combinar com os acordes das fontes, ou quando a harmonia muda de seção para seção; com um loop compatível, prefira o loop [heurística · F103 · calibrável: L-LOOP-COMPAT-MIN]
- Não ponha loop e músico no mesmo papel da mesma seção, e mantenha o mesmo músico, com o mesmo timbre, nos drops [heurística · F103 · calibrável: L-LOOP-DUPLO]

### Quando não há loop que sirva

- Com a `F-INSTRUMENTOS`, escale o músico do papel que faltou, se ele existir [manual · direta · F113]
- Use `bateria_original` ou `harmonia_original` no lugar do papel que faltou, se o stem existir, em vez de forçar um loop incompatível [manual · direta · F113]

### Confirmar o resultado

- Trate a `ficha_de_sons` de `registrar_plano` como confirmação dos loops, das transposições e das compatibilidades resolvidas; a Trava de Sons é persistida pelo app e não é um campo que o planejador escreve [manual · direta · F113]

## O que evitar

- Copiar um ID de exemplo, deduzi-lo pelo nome ou citar caminho local; IDs válidos vêm do retrato deste job [manual · direta · F113]
- Preencher todas as seções com o mesmo loop só porque ele ficou em primeiro na busca [heurística · F103 · calibrável: L-LOOP-REPETIDO-FRAC]
- Manter loop tonal abaixo de `0,5`, usar loop fora da faixa confortável sem ouvir ou compensar choque com mais volume [heurística · F87 · calibrável: L-LOOP-COMPAT-MIN, L-LOOP-ESTIC-MIN, L-LOOP-ESTIC-MAX]

## Exemplos

- `exemplos/bom-camadas-com-loops.json`: bateria, baixo e harmonia por loops, com o segundo drop trocando a bateria; os IDs são ilustrativos e devem ser substituídos pelos retornados no job.

## Como conferir

- `buscar_sons`: revise `esticamento`, `transposicao` e `compatibilidade` das seções antes de citar o ID.
- `lint_musical`: zere `L-LOOP-CHOQUE` e responda aos avisos de duplicação e esticamento.
- `registrar_plano`: compare a `ficha_de_sons` com a intenção do arranjo.
- `previa_secoes` e `verificar_plano`: confirme voz, grave, choque e contraste com os sons realmente resolvidos.

## Fontes

F87, F103, F113
