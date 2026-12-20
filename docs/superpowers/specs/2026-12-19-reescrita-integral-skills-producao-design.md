# Reescrita integral das skills de produção do RemixStudio

**Data:** 2026-12-19
**Status:** Aprovado e implementado
**Escopo:** `RemixCore/Recursos/Skills`, exemplos ligados às skills e testes de integridade do catálogo

## Intenção

Reescrever as 14 skills de produção para que o planejador v2 receba orientação coerente com o RemixStudio atual. A revisão deve incorporar o Catálogo de Sons, `buscar_sons`, loops e timbres explícitos, Ficha e Trava de Sons, sampler híbrido, novos campos e flags do formato 2, sem perder as regras musicais, as fontes e os limiares já validados.

A reescrita também deve eliminar ambiguidades introduzidas pelas novas funções. Em especial, deve distinguir o loop vocal de `vocal: "loop"` dos loops de áudio em `secoes[].loops`, impedir que skills de gênero inventem IDs do catálogo e deixar claro quando uma decisão pertence a `camadas-e-loops`.

## Objetivos

- Reescrever os 14 arquivos `SKILL.md`, incluindo descrições, metadados, instruções e verificações.
- Fazer cada skill refletir as ferramentas, campos, flags, métricas, lints e portões disponíveis no código atual.
- Integrar o Catálogo de Sons em todas as decisões musicais afetadas, sem repetir toda a explicação de `camadas-e-loops`.
- Manter cada skill focada numa responsabilidade e criar referências cruzadas explícitas para assuntos vizinhos.
- Atualizar exemplos que ficarem incompatíveis ou insuficientes depois da reescrita.
- Atualizar fontes internas, versões, hashes, estimativas de tokens e snapshots dos testes.
- Manter o catálogo determinístico e dentro dos orçamentos atuais.

## Não-objetivos

- Alterar o comportamento do motor, do pipeline, das ferramentas ou do validador.
- Criar novas flags, campos, lints, portões ou heurísticas musicais.
- Mudar os prompts gerais em `Recursos/Prompts`, salvo se um teste provar que a integração das skills ficou incoerente com eles.
- Fazer pesquisa externa nova ou promover uma heurística a regra validada sem fonte primária já conferida.
- Reescrever a arquitetura do catálogo de skills.

## Anti-objetivos

- Duplicar as mesmas instruções sobre `buscar_sons`, compatibilidade e timbres em todas as skills.
- Ensinar o modelo a citar caminhos de arquivos ou IDs inventados.
- Fazer uma skill recomendar campos que a flag do job ou `obter_schema_plano` não expõe.
- Estourar o limite de 1.000 tokens de `fluxo-do-produtor` ou de 3.000 tokens das demais skills.
- Alterar arquivos não relacionados no diff já existente.

## Restrições

- O workspace contém um diff grande e não commitado. A mudança deve preservar todo o trabalho existente e editar apenas os arquivos necessários.
- Toda regra em lista precisa manter a marca de evidência exigida pelo `ValidadorDeSkill`.
- Números calibráveis precisam continuar ligados a entradas de `limiares.json`.
- Cada referência precisa ficar a um nível do `SKILL.md`, ser citada no corpo e constar no manifesto.
- `fluxo-do-produtor` continua pré-carregada na instrução de sistema e, por isso, deve ser curta e operacional.
- Sem `F-SONS-DO-CATALOGO` e sem retrato cheio, as skills não podem pressupor `buscar_sons`, loops ou timbres ativos.

## Abordagens consideradas

### 1. Integração seletiva

Auditar todas as skills e alterar apenas as afetadas diretamente. Preserva mais texto, mas deixaria estilos e critérios editoriais diferentes entre prompts antigos e novos.

### 2. Reescrita integral — escolhida

Reescrever as 14 skills com uma estrutura editorial única e com o contrato atual do projeto. Exige atualizar todas as versões e snapshots, mas remove linguagem obsoleta e torna o catálogo coerente como conjunto.

### 3. Mudança mínima

Atualizar somente `fluxo-do-produtor` e `camadas-e-loops`. Tem menor risco imediato, mas deixa as skills de gênero, grave, harmonia, voz e dinâmica sem orientar o uso dos novos recursos.

## Desenho da reescrita

### Estrutura comum

Cada skill continuará com as seis seções exigidas, nesta ordem:

1. `Quando usar`
2. `O que fazer`
3. `O que evitar`
4. `Exemplos`
5. `Como conferir`
6. `Fontes`

A descrição do frontmatter deve funcionar como roteador: indicar o problema, os principais códigos de lint ou portão e os limites de responsabilidade. O corpo deve ser operacional, usar os nomes exatos do schema e dizer qual ferramenta confirma cada decisão.

### Divisão de responsabilidades

- `fluxo-do-produtor`: sequência de ferramentas, orçamentos, uso condicional de `buscar_sons`, leitura da Ficha de Sons e critério de parada.
- `camadas-e-loops`: única referência completa para pesquisa, seleção, papéis, esticamento, compatibilidade, volume, repetição e timbres do catálogo.
- `efeitos-e-transicoes`: efeitos, cortes e caudas; explica a interação de transições com camadas, sem ensinar busca de sons.
- `espaco-da-voz`: presença da voz contra stems, sintes e loops harmônicos/texturais; encaminha choque tonal para harmonia.
- `forma-e-fraseado`: tamanho e ordem das seções, fontes vocais e entrada/saída de camadas como parte da forma.
- `funk-de-baile`, `house-e-vertentes` e `punk-rock`: receitas de estilo; traduzem a intenção em consultas e categorias, mas nunca inventam IDs.
- `grave-808-e-kick`: dono do grave entre kick, baixo, stem e loop de papel `baixo`; considera timbre sampleado sem confundir timbre com padrão.
- `harmonia-e-afinacao`: tom, acordes, voicing, chops e compatibilidade dos loops tonais por seção.
- `loudness-e-dinamica`: métricas, contraste, master, saturação, Atmos e ganho das camadas; não escolhe o conteúdo do loop.
- `tempo-e-groove`: grade, swing, micro-timing e esticamento rítmico dos loops; compatibilidade harmônica permanece em `camadas-e-loops`.
- `tensao-e-drop`: construção de energia por entrada e retirada de elementos, incluindo loops, sem usar volume como substituto de arranjo.
- `voz-esticada-e-artefatos`: esticamento e cortes da voz; distingue `vocal: "loop"` dos loops do Catálogo de Sons.

### Contratos atuais que entram na revisão

- `buscar_sons` só existe com `F-SONS-DO-CATALOGO` e retrato não vazio; o orçamento padrão é limitado.
- Loops são citados em `secoes[].loops` e timbres em `timbres`; IDs vêm da ferramenta ou do resumo, nunca de suposição.
- `registrar_plano` devolve a Ficha de Sons; ela é a confirmação dos recursos resolvidos para o plano.
- A Trava de Sons preserva os arquivos efetivos da versão, mas não é um campo que o planejador escreve.
- Loops tonais devem ser buscados com as seções relevantes para obter compatibilidade e transposição.
- O intervalo permitido de esticamento e o intervalo confortável devem continuar distintos.
- A escolha de timbre não substitui as decisões de padrão, papel, voicing, volume ou dono do grave.
- A resolução automática continua válida quando o plano não escolhe timbre; `"sintese"` mantém a síntese clássica.
- `ler_letra` só existe quando o job tem Letra Alinhada; Ganchos, palavras e tempos carregam os avisos de incerteza da origem.
- `buscar_conhecimento` e `ouvir_previa` são opcionais; a primeira consulta o RAG local, e a segunda nunca substitui métricas nem verificador.
- Campos do formato 2 só devem ser usados quando a flag correspondente aparece no job e o schema os expõe.

### Evidências e versões

O registro interno que descreve o schema atual será atualizado para incluir `loops`, `timbres`, `buscar_sons`, Ficha de Sons e a flag dos sons. Regras musicais continuarão citando as fontes existentes. Afirmações sobre o contrato do app serão marcadas como manual direto, sem receber validação científica indevida.

Como todas as skills serão reescritas, cada uma terá incremento de versão menor dentro da série `0.x`. O bundle passa de `0.5.0` para `0.6.0`. O manifesto será regenerado com os hashes e as estimativas reais, e os snapshots dos testes serão atualizados para as novas versões.

## Exemplos

Os exemplos não serão alterados por uniformidade estética. Cada arquivo será verificado contra o schema atual e só mudará quando:

- contradizer o novo corpo da skill;
- usar um campo sem a flag ou o contexto correspondente;
- precisar demonstrar uma nova distinção essencial, como loop vocal contra loop do catálogo;
- precisar mostrar `buscar_sons`, `secoes[].loops`, `timbres` ou a Ficha de Sons para sustentar a orientação reescrita.

## Verificação

A mudança estará concluída quando:

- as 14 skills entrarem no catálogo sem `foraDoCatalogo`;
- todas respeitarem as seções, marcas de evidência, referências e orçamentos;
- o manifesto corresponder byte a byte aos arquivos;
- os snapshots refletirem o bundle `0.6.0` e as 14 skills;
- os testes do catálogo e dos prompts passarem;
- os testes do Catálogo de Sons confirmarem que nomes de ferramenta, campos e códigos usados nas skills são reais.

Comandos de validação previstos:

```sh
cd macos/RemixStudio
swift test --filter SkillsTests
swift test --filter CatalogoDeSkillsTests
swift test --filter PromptSistemaV2Tests
swift test --filter SonsFerramentasTests
swift test --filter SonsPipelineTests
```

Se esses filtros passarem, será executada a suíte completa de `RemixCoreTests` para detectar integração indireta.

## Decisões deixadas ao implementador

- A ordem das regras dentro de cada subseção, desde que a sequência favoreça decisão e verificação.
- Quais exemplos existentes precisam de atualização para permanecer verdadeiros.
- Pequenos cortes de texto necessários para cumprir o orçamento, sem remover contratos ou fontes.
- A forma mecânica de regenerar hashes e snapshots, seguindo os testes e utilitários já existentes no repositório.
