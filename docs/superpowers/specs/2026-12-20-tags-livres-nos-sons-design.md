# Tags livres no Catálogo de Sons: design

Data: 2026-12-20. Emenda da feature `.kiro/specs/catalogo-de-sons` (Requisitos 7, 8 e o novo 21).

## Por quê

O agente escolhia loops quase às cegas. Os números vieram do índice real do Mac do usuário (1.721 loops no Retrato) e das sessões
gravadas nos projetos:

- 7 de 18 buscas reais de `buscar_sons` voltaram vazias. Todas tinham `consulta`: ela exigia todas as palavras, e as tags da Apple são
  em inglês ("funk tamborzão percussão seca baile", "UK garage shuffled shaker top loop", "conga shaker").
- O gênero só pontuava contra 3 kits (house, funk, rock). "Bass House" (65 loops) e "Electro House" (26) valiam 0 no kit house, porque o
  código comparava `== "house"`.
- Os descritores da Apple (Dark/Cheerful, Intense/Relaxed, Clean/Distorted, Part/Fill...) não entravam na nota.
- No máximo 6 buscas de 8 itens por sessão.
- Resultado: house, piano house e funk usaram as mesmas percussões do pacote Backlight Bounce.

Pedido do usuário: "vamos aproveitar as tags, deixe o agente livremente entre elas sem impeditivos".

## Objetivos

- O agente vê as tags de cada som e as tags que existem entre os candidatos da busca.
- O agente combina tags à vontade. Nenhuma tag e nenhuma palavra da `consulta` tira resultado.
- O gênero passa a ser escolha do agente. O kit do plano é só o palpite quando o agente não pede tags.
- Mais espaço de busca por sessão.

## Não objetivos

- Novos papéis do loop. Os 5 continuam, porque o motor roteia os buses por eles.
- Mudar a faixa de esticamento (0,8 a 1,25) ou os papéis permitidos: o validador e o motor dependem deles.
- Ligar a `F-SONS-DO-CATALOGO` por padrão. É decisão de produto, com A/B.
- Conteúdo novo. Funk de baile não existe no catálogo, e tag não cria som.
- A skill `camadas-e-loops`. O bundle de skills está em edição noutra linha (0.7.0); a descrição da ferramenta e a linha da
  instrução de sistema levam o uso das tags. Nada do que a skill diz hoje fica errado.

## Anti-objetivos

- Tag que some com resultado (filtro escondido).
- Resposta com caminho de arquivo (Requisito 19.1).
- Mudar os bytes de prompts e declarações sem a flag (Property 19).

## Abordagens

- **A. Tags como filtro (E/OU).** Volta a busca vazia e obriga o agente a adivinhar a combinação certa. Vai contra o pedido. Descartada.
- **B. Tags só pontuam (escolhida).** Os filtros duros ficam só tipo, papel, instrumento e esticamento. Tags e `consulta` reordenam. A
  resposta mostra as tags de cada resultado, o que casou, as tags disponíveis e as pedidas que não existem ali.
- **C. Busca semântica (embeddings) sobre os metadados.** Mais pesada, depende de modelo e de versão, e não acrescenta muito a um
  vocabulário pequeno e fixo como o da Apple. Fica para depois, se B não bastar.

## Desenho (B)

### Tags de um Recurso de Som

Gênero, categoria, subcategoria, descritores e pacote, nessa ordem, sem vazios e sem repetir (comparação sem maiúsculas e sem
acentos). Ficam em `Catalogo/TagsDeSom.swift`.

### Casamento de uma tag pedida

- Normalização: minúsculas, sem acentos, palavras separadas por qualquer coisa que não é letra ou dígito ("Hi-hat" vira `hi hat`).
- Uma palavra casa com outra igual ou com a mesma mais um "s" final (`drum` e `drums`).
- Tag exata: as palavras da pedida e da tag do som são as mesmas, na ordem. Vale 20.
- Tag por palavra: toda palavra da pedida está entre as palavras da tag do som (`house` em "Bass House"). Vale 14.
- Cada tag pedida conta uma vez por som, pela melhor tag dele.
- Português comum é traduzido antes (tabela curta e fixa: escuro → dark, seco → dry, chimbal → hi-hat, percussão → percussion...).

### Pontuação (Requisito 7.3 emendado)

| Parte | Pontos |
|---|---|
| Compatibilidade harmônica média | até 50 |
| Esticamento perto de 1 | até 20 |
| Tag pedida | 20 exata, 14 por palavra |
| Palavra da `consulta` | 10 no nome, 5 nas outras tags, 0 sem casar |
| Gênero × kit | até 15, só sem tags pedidas |
| Papel pedido igual ao padrão | 5 |

O palpite do kit passa a dar 15 a todo gênero com a palavra "house" (house, tech house, bass house, electro house).

### Resposta de `buscar_sons`

- Cada resultado ganha `tags` (no formato conciso também) e, quando a busca pediu tags ou consulta, `casou`: as tags e palavras
  pedidas que casaram com ele, como o agente escreveu.
- Na raiz: `candidatos` (quantos passam nos filtros duros), `tags_disponiveis` (por faceta, as tags mais comuns entre os candidatos,
  com a contagem, em ordem de contagem e depois de nome; até 12 por faceta e todos os descritores, até 20) e `nao_encontradas`
  (pedidas que nenhum candidato tem).
- O diagnóstico de filtro vazio deixa de citar `consulta`, que não filtra mais.

### Argumentos e orçamento

- Novo `tags`: lista de até 8 textos, cada um com até 40 caracteres.
- `limite`: de 1 a 12 (era 1 a 8). Padrão 5.
- Orçamento de buscas de sons: padrão 12 (era 6), com stepper em Ajustes ▸ Qualidade. Um ajuste já gravado continua valendo.

### Sem a flag

Nada muda: as declarações e os prompts sem a `F-SONS-DO-CATALOGO` saem com os mesmos bytes.

## Plano de testes

Escritos antes do código, vistos falhando (vermelho) e depois passando:

1. Property 24: tags e `consulta` nunca tiram resultado (mesmo conjunto de IDs com e sem elas, para qualquer combinação).
2. Property 25: casar uma tag pedida nunca piora a posição (dois sons iguais, um com a tag: ele vem antes).
3. Casamento: sem maiúsculas, acentos e plural; palavra inteira ("dar" não casa com "Dark"); português comum.
4. Com tags pedidas, o palpite do kit não conta (Hip Hop pedido vence House do kit).
5. Gênero com "house" ganha a nota do kit house ("Bass House" e "Electro House" valem 15).
6. Property 26: `tags_disponiveis` conta os candidatos, na ordem certa e com o teto por faceta.
7. `buscar_sons`: `tags` e `casou` nos resultados, `candidatos`, `tags_disponiveis`, `nao_encontradas`; consulta sem casamento não
   esvazia; recusa de `tags` mal formadas; `limite` 12 aceito e 13 recusado; orçamento padrão 12.
8. As Properties 11 a 19 já existentes continuam verdes (filtros duros, ordem, determinismo, privacidade, paridade sem a flag).

## Verificação (2026-12-20)

- Vermelho: os testes novos não compilavam sem o código (38 erros: sem `tags`, `TagsDeSom` e `casou`).
- Verde: 32 testes em 6 suítes do catálogo, das ferramentas de som e dos prompts.
- Mutantes temporários, revertidos depois: um filtro escondido (tirar quem não casa) derruba as Properties 24 e 25 e o teste da consulta;
  a volta do `== "house"` derruba o teste da família house.
- Suíte inteira do `RemixCoreTests`: 454 testes. Falhou um teste que fixava o orçamento antigo de 6 buscas no resumo da sessão
  (`InterfaceV2Tests`), atualizado para 12. A Propriedade 21 de `CatalogoTravaTests` (chave `versao_do_plano`) já falha no commit base
  `eca1d8c`, sem esta mudança. Os dois testes de tempo do `ExecutorDoClaudeCodeTests` passam quando rodam de novo, fora da carga da suíte.

## Decisões que tomei (o usuário pode corrigir)

- Os pesos da tabela acima.
- 12 buscas por sessão e até 12 resultados por busca.
- O teto das facetas (12, e 20 para descritores).
- A tradução PT → EN fixa e curta, sem dicionário externo.
