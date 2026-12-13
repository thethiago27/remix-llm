---
name: fluxo-do-produtor
description: Como trabalhar no plano do remix com as ferramentas do v2, na ordem certa (ler a análise, esboçar, passar o lint, pedir prévia, registrar, verificar) e quando parar. Vai inteira na instrução de sistema, então não carregue esta skill com carregar_skill; releia quando não souber o próximo passo ou quando uma ferramenta recusar a chamada.
license: uso pessoal
metadata:
  versao: "0.3.0"
  revisado_em: "2026-12-13"
  sintomas: "todos"
  ferramentas: "obter_schema_plano carregar_skill inspecionar_analise lint_musical previa_secoes registrar_plano verificar_plano"
---

# Fluxo do produtor

## Quando usar

- Sempre: esta skill vai inteira na instrução de sistema.
- Quando uma ferramenta recusar a chamada, o lint der um achado `forte` ou o verificador reprovar um portão.

## O que fazer

- Comece por `inspecionar_analise(secoes)` e escolha as fontes dos drops entre as seções de mais energia e com voz alta [heurística · F103]
- Antes de decidir grave, tom ou grade, leia `inspecionar_analise(harmonia)` e `inspecionar_analise(confianca)`: a análise erra mais onde a confiança é baixa [heurística · F101]
- Carregue só as skills que o pedido, o lint ou o verificador apontam; cada achado do lint diz a skill e o título [heurística · F104]
- Esboce o plano inteiro e passe `lint_musical` antes de pedir prévia; corrija primeiro os achados `forte` [heurística · F23]
- Peça `previa_secoes` só do trecho que decide: o fim de um build com o começo do drop, ou a seção que o lint apontou [heurística · F23]
- Registre com `registrar_plano` e rode `verificar_plano` no plano registrado; só `registrar_plano` muda o plano [heurística · F23]
- Use campo novo do formato `2` (`breque`, `grave`, `groove`, `bateria_pecas`, `saturacao`, `master`, `reverb`, `espacial`) só quando o pedido lista a flag dele neste job e o `obter_schema_plano` o expõe; sem a flag, o motor ignora o campo com aviso e o plano não muda [manual · direta · F113]
- Não invente campo para flag de motor (`F-SWING-VOCAL`, `F-VOZ-MICRO-QUANT`, `F-VOZ-POR-SECAO`, `F-COMP-ESTUDIO`); flag é comportamento do motor neste job, não chave do plano. Carregue a skill do campo que o schema expôs (`groove` em tempo-e-groove, `master`, `saturacao` e `reverb` em loudness-e-dinamica, `bateria_pecas` em grave-808-e-kick, `breque` em efeitos-e-transicoes) [manual · direta · F113]
- Quando o verificador reprovar um portão suave, mude só as seções que ele cita e registre de novo [heurística · F23]
- Pare quando o plano registrado passar no verificador, quando dois registros seguidos derem os mesmos achados ou quando o orçamento acabar [heurística · F23]

## O que evitar

- Não peça prévia de cada seção: a prévia gasta orçamento, e o lint já pega o que é de forma [heurística · F23]
- Não mude `bpm`, `fonte` ou o total de compassos para fugir de um achado; mude a parte que ele aponta [heurística · F101]
- Não trate uma regra `heurística` como lei: ela é um ponto de partida que o A/B confere [heurística · F104]

## Exemplos

- `exemplos/sessao-enxuta.json`: a ordem das chamadas numa sessão que termina com o plano verificado.

## Como conferir

- `lint_musical` devolve os achados com a severidade e o resumo por severidade.
- `verificar_plano` devolve `aprovado` e cada portão com a situação; um portão `aviso` não reprova.
- A recusa de uma ferramenta diz o formato esperado ou o orçamento que falta.

## Fontes

F23, F101, F103, F104, F113
