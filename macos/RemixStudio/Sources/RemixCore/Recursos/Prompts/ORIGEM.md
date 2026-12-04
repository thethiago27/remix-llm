# Prompts do planejador clássico

Texto copiado, sem alteração, de `remixer/planejamento/` (Python), conferido byte a byte contra as fixtures da tarefa 2.8:

| Arquivo | Origem |
|---|---|
| `sistema.txt` | `PROMPT_SISTEMA` de `llm.py` |
| `fluxo_de_ferramentas.txt` | o sufixo de `_INSTRUCOES_AGENTE` em `antigravity.py` (depois do prompt do sistema e de uma linha em branco) |
| `planejar.txt`, `revisar.txt` | os prompts de `PlanejadorAntigravity.planejar` e `.revisar`, com `{pedido}`, `{resumo}`, `{plano}` e `{relatorio}` no lugar dos f-strings |
| `pedido_padrao.txt` | o pedido usado quando o texto vem vazio |
| `ferramenta_obter_schema_plano.txt`, `ferramenta_registrar_plano.txt` | as docstrings das ferramentas, que o SDK mandava como descrição |
| `schema_plano.json` | `SCHEMA_PLANO` de `schema.py`, antes da especialização por música |

Os arquivos não terminam em quebra de linha: o conteúdo é exatamente o texto do Python.

# Prompts do planejador v2 (tarefa 40.1)

Não vêm do Python: são do app, e o planejador clássico não os usa.

| Arquivo | O que é |
|---|---|
| `PROMPT_SISTEMA_V2.txt` | a descrição do formato do plano de `sistema.txt` sem as receitas de estilo (que viraram skills), as boas práticas que não são de gênero e as regras das ferramentas e do orçamento, com `{skills}`, `{previas}`, `{compassos_por_previa}`, `{verificacoes}`, `{chamadas_de_modelo}`, `{execucoes_de_ferramenta}` e `{audio}` trocados por `Prompts.sistemaV2`; o corpo do `fluxo-do-produtor` e o resumo do catálogo entram depois, na hora |
| `planejar_v2.txt`, `revisar_v2.txt` | os pedidos das sessões de planejar e de revisar do v2, com `{pedido}`, `{resumo}`, `{flags}`, `{plano}` e `{relatorio}` |

Três linhas de "Como o plano funciona" mudaram para tirar o que era receita de gênero: o 808 "costuma seguir o kick" (o lint `L-KICK-808` aponta isso), o balanço do swing por gênero e o voicing 7 por gênero.
