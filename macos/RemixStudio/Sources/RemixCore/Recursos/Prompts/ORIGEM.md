# Prompts do planejador clássico

| Arquivo | O que é |
|---|---|
| `sistema.txt` | o prompt do sistema |
| `fluxo_de_ferramentas.txt` | as instruções do fluxo de ferramentas, que vêm depois do prompt do sistema e de uma linha em branco |
| `planejar.txt`, `revisar.txt` | os pedidos de planejar e de revisar, com `{pedido}`, `{resumo}`, `{plano}` e `{relatorio}` |
| `pedido_padrao.txt` | o pedido usado quando o texto vem vazio |
| `ferramenta_obter_schema_plano.txt`, `ferramenta_registrar_plano.txt` | as descrições das ferramentas |
| `schema_plano.json` | o schema do plano, antes da especialização por música |

Os arquivos não terminam em quebra de linha.

# Prompts do planejador v2 (tarefa 40.1)

O planejador clássico não os usa.

| Arquivo | O que é |
|---|---|
| `PROMPT_SISTEMA_V2.txt` | a descrição do formato do plano de `sistema.txt` sem as receitas de estilo (que viraram skills), as boas práticas que não são de gênero e as regras das ferramentas e do orçamento, com `{skills}`, `{previas}`, `{compassos_por_previa}`, `{verificacoes}`, `{chamadas_de_modelo}`, `{execucoes_de_ferramenta}` e `{audio}` trocados por `Prompts.sistemaV2`; o corpo do `fluxo-do-produtor` e o resumo do catálogo entram depois, na hora |
| `planejar_v2.txt`, `revisar_v2.txt` | os pedidos das sessões de planejar e de revisar do v2, com `{pedido}`, `{resumo}`, `{flags}`, `{plano}` e `{relatorio}` |

Desde 24/12/2026, o remix só usa voz, chops, stems originais e loops do Catálogo de Sons: os dois prompts e o schema perderam os padrões de bateria, o baixo, os sintetizadores e os efeitos sintetizados. O clássico não tem `buscar_sons` e por isso não cita `loops`; o v2 descreve o campo. Desde 25/12/2026, o v2 descreve também `batidas`, as peças avulsas dos patches de kit do Logic. No mesmo dia, ganhou `volumes`, o volume por seção da voz, da bateria e da harmonia originais.

# Prompts das sessões de DJ do AutoMix (montar, revisar e compor o set)

| Arquivo | O que é |
|---|---|
| `planejador_dj.txt` | a instrução de sistema da montagem do set pelo modelo escolhido (a partir do set base das regras), com `{conhecimento}` como no `revisor_dj.txt` |
| `revisor_dj.txt` | a instrução de sistema do Revisor e do Compositor DJ, com `{conhecimento}` trocado pelos trechos que o RAG local recuperou para o pedido |
| `remixes_dj.txt`, `loops_dj.txt` | as instruções dos remixes e das camadas de loop; entram antes do conhecimento só quando a sessão tem essas ferramentas |
| `ajudantes_dj.txt`, `remixes_com_ajudantes_dj.txt` | as instruções dos ajudantes para quem monta o set; com eles ligados, a segunda entra no lugar de `remixes_dj.txt` |
| `ajudante_remixador.txt`, `ajudante_transicoes.txt`, `ajudante_critico.txt` | a instrução de sistema de cada papel de ajudante; as duas últimas têm `{conhecimento}` |
| (a skill `mixagem-de-set-dj`) | o conhecimento de DJ do RAG local vem do catálogo de skills (`Recursos/Skills/mixagem-de-set-dj`), não de um arquivo de prompt |
