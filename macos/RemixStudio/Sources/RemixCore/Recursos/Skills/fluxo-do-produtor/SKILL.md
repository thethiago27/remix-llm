---
name: fluxo-do-produtor
description: Conduz uma sessão do planejador v2 da leitura do job ao plano verificado. Usa skills, RAG, letra, sons e áudio somente quando estão declarados e ajudam uma decisão. Esta skill já vai inteira na instrução de sistema.
license: uso pessoal
metadata:
  versao: "0.5.0"
  revisado_em: "2026-12-24"
  sintomas: "todos"
  ferramentas: "obter_schema_plano carregar_skill buscar_conhecimento inspecionar_analise ler_letra buscar_sons lint_musical previa_secoes ouvir_previa registrar_plano verificar_plano"
---

# Fluxo do produtor

## Quando usar

- Sempre: esta skill já vai inteira na instrução de sistema; não a carregue de novo.
- Quando uma ferramenta recusar a chamada, o lint trouxer achado `forte`, a Ficha de Sons divergir da intenção ou o verificador reprovar.

## O que fazer

### Ler o job

- Comece por `obter_schema_plano` e `inspecionar_analise(secoes)`; use somente campos, enums e ferramentas declarados neste job [manual · direta · F113]
- Antes de decidir grave, tom ou grade, consulte `inspecionar_analise(harmonia)` e `inspecionar_analise(confianca)`; simplifique onde a confiança cair [heurística · F101]
- Se a ferramenta de Letra Alinhada estiver declarada e palavras, Ganchos ou cortes afetarem a decisão, leia apenas os IDs da original relevantes e trate palavras incertas e tempos como incertos [manual · direta · F114]
- Carregue só as skills apontadas pelo pedido, lint ou verificador; se a busca local de conhecimento estiver declarada, use-a para uma dúvida factual estreita sem gastar outro carregamento de skill [manual · direta · F104, F114]

### Sons, quando disponíveis

- Se houver Resumo do Catálogo e o schema expuser `loops`, carregue `camadas-e-loops` e busque os loops de bateria, baixo e harmonia antes do esboço: eles são a base do remix [manual · direta · F113]
- Para loop tonal, passe em `secoes` os IDs da original usados como `fonte`; cite somente IDs devolvidos pela busca ou pelo schema [manual · direta · F113]
- Sem busca de sons, monte a base com `bateria_original`, `harmonia_original` e chops [manual · direta · F113]

### Propor, ouvir e registrar

- Esboce o plano inteiro e rode `lint_musical` antes da prévia; corrija primeiro os achados `forte` [heurística · F23]
- Peça `previa_secoes` apenas do trecho decisivo. Se a escuta experimental estiver declarada, crie a prévia com áudio e ouça só o recorte necessário; o relato não substitui métricas nem verificador [manual · direta · F114]
- Chame `registrar_plano` após corrigir o esboço; só ela troca o plano registrado e, com sons ativos, devolve a `ficha_de_sons` [manual · direta · F113]
- Rode `verificar_plano`; para portão suave, altere apenas as seções citadas, registre novamente e confira [heurística · F23]
- Use campo condicional do formato `2` somente com sua flag e presença no schema; flag sem campo continua sendo comportamento do motor [manual · direta · F113]
- Pare quando o plano registrado passar, duas tentativas repetirem os mesmos achados ou o orçamento acabar [heurística · F23]

## O que evitar

- Não invente ID, caminho, enum, campo ou ferramenta ausente da declaração [manual · direta · F113]
- Não liste a biblioteca inteira nem repita uma leitura idêntica; refine a consulta ou use o resultado já presente [manual · direta · F113, F114]
- Não peça prévia de todas as seções; forma e contrato passam primeiro pelo lint [heurística · F23]
- Não altere BPM, fonte ou duração total só para esconder um problema localizado [heurística · F101]
- Não trate heurística, transcrição ou relato de áudio como prova; confirme no render e no verificador [heurística · F104]

## Exemplos

- `exemplos/sessao-enxuta.json`: sequência condicional com análise, letra, RAG, sons, lint, prévia, áudio opcional, registro e verificação.

## Como conferir

- Toda chamada usa uma ferramenta declarada e argumentos do schema.
- `lint_musical` não deixa achado `forte` sem resposta.
- `registrar_plano` aceitou o JSON; com sons ativos, a Ficha corresponde ao plano.
- `verificar_plano` devolve `aprovado`; aviso isolado não reprova.

## Fontes

F23, F101, F104, F113, F114
