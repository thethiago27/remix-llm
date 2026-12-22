---
name: pop
description: Monta remix pop e dance pop com voz na frente, verso enxuto, refrão que abre e uma novidade por vez, a partir de técnicas de Max Martin, Ian Kirkpatrick, Finneas e Jack Antonoff. Use em pedidos de pop, dance pop, nu-disco pop ou refrão de rádio.
license: uso pessoal
metadata:
  versao: "0.1.0"
  revisado_em: "2026-12-21"
  sintomas: "arranjo-sem-tensao voz-escondida"
  ferramentas: "inspecionar_analise buscar_sons sugerir_variacoes lint_musical previa_secoes registrar_plano"
---

# Pop

## Quando usar

- Quando o pedido citar pop, dance pop, nu-disco pop, refrão de rádio ou um dos produtores desta skill.
- Quando a canção (verso, subida e refrão) importar mais que um drop instrumental.
- Para timbre e pulso dos anos 80, carregue `synth-pop` no lugar desta.

## O que fazer

### Forma de canção

- Monte verso, subida, refrão, segundo verso, subida, refrão, ponte e refrão final; o dance pop segue a forma da canção mais que outros gêneros eletrônicos [heurística · F122]
- No plano, chame a subida de `build` e o refrão de `drop`, para o lint e `sugerir_variacoes` reconhecerem os papéis [manual · direta · F113]
- Faça a música começar menor e terminar maior: guarde uma camada inédita para o último refrão [heurística · F116]

### Uma novidade por vez

- Apresente um elemento novo por entrada de seção, em vez de abrir o arranjo com todas as camadas [heurística · F116]
- Na dúvida entre somar e tirar, tire: cada parte precisa ser ouvida com clareza [heurística · F116]
- Varie a repetição por volta de cada frase longa com chimbal, transição ou camada, mantendo kick, palma e acordes [heurística · F118]

### Contraste entre verso e refrão

- Se o verso tem muitas notas ou palavras, faça o refrão mais simples; se o verso é contido, o refrão pode ser cheio [heurística · F116]
- Quando verso e refrão tiverem melodia parecida, separe-os pela energia: instrumentos mais densos e bateria mais forte no refrão [heurística · F116]
- No verso, prefira kick espaçado, baixo e uma camada no máximo; o vazio também é arranjo [heurística · F120]

### Baixo como gancho

- No dance pop com cor de disco, escreva um baixo sincopado e melódico, próximo do house europeu, e deixe-o abaixar a cada kick [heurística · F119]
- Misture o antigo e o novo: linha de baixo de disco com bateria pesada e atual, para não soar como cópia de época [heurística · F119]
- Use `seguir_original` no baixo só com confiança suficiente na análise; o padrão rítmico continua sendo escolha do plano [manual · direta · F113]

### Acordes e pulso

- No dance pop, parta de `124` BPM com kick em todos os tempos, desde que a original chegue lá sem esticar demais a voz [heurística · F122 · calibrável: L-POP-BPM]
- Use piano com o segundo acorde do compasso adiantado, uma colcheia antes do tempo três: `x.....x.........` [heurística · F122]
- Para um pop lento ou íntimo, fique perto do BPM original e troque o kick reto por um padrão espaçado [heurística · F120 · calibrável: L-ESTICAMENTO-MIN, L-ESTICAMENTO-MAX]

### Voz na frente

- Deixe a voz quase seca e guarde `reverb_no_vocal` para um momento escolhido, como a ponte [heurística · F120, F121]
- Corte a base por um instante antes do refrão com `pausa_antes_do_drop` e um só efeito de subida [heurística · F118]
- Use um chop curto da voz para dar assunto a uma ponte ou subida fraca [heurística · F119]

## O que evitar

- Tratar pop como house com voz: kick reto do começo ao fim e nenhuma diferença entre verso e refrão [heurística · F116]
- Mostrar baixo, piano, serra e chops juntos no primeiro refrão, sem nada para o último [heurística · F116]
- Reverb longo na voz inteira [heurística · F120, F121]
- Copiar melodia, letra, riff ou sample de uma música citada; o nome do produtor aponta uma técnica, não um material [heurística · F103]
- Prometer a sonoridade exata de um produtor: o motor tem outros timbres, e estas regras vêm de entrevistas e guias [heurística · F113, F116]

## Exemplos

- `exemplos/bom-refrao-que-abre.json`: verso contido e refrão com baixo sincopado e piano adiantado.
- `exemplos/ruim-verso-igual-ao-refrao.json`: as mesmas camadas nas duas seções.
- `references/evidencias.md`: o que cada produtor ou guia sustenta, e o que não diz.

## Como conferir

- `inspecionar_analise(secoes)`: escolha a fonte do verso e a do refrão pela energia e pela voz.
- `inspecionar_analise(esticamento)`: confira o BPM antes de fixar o pulso.
- `lint_musical`: responda a `L-EMPILHAMENTO`, `L-BUILDS-IGUAIS` e `L-FONTE-REPETIDA`.
- `previa_secoes`: compare o verso com o refrão; se a diferença não aparece, tire camadas do verso antes de somar no refrão.

## Fontes

F103, F113, F116, F118, F119, F120, F121, F122
