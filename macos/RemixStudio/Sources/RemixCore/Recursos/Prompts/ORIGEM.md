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
