# Sonda: o `codex` instalado como planejador

Data: 26/12/2026, com o `codex-cli` 0.180.0, o login do ChatGPT e o `gpt-6.3-astra` no esforço `low`. O app usa o que está aqui em
`Platform/Codex.swift`, `Platform/LeitorDoCodex.swift` e `Platform/CLIDoModelo.swift`.

## Montagem

Um servidor MCP de teste em Python, por HTTP, em `127.0.0.1`, com token, fora do repositório. O pedido vai pela entrada padrão, a pasta de trabalho
é vazia e as variáveis de chave da OpenAI saem do ambiente. O comando é o de `ArgumentosDoCodex.argv`.

## Resultado

| Conferência | Resultado |
|---|---|
| Cobrança | o JSONL não diz de onde vem; o app confere antes, com `codex login status`, que escreve na **saída de erro** ("Logged in using ChatGPT") |
| Token do MCP | por `bearer_token_env_var`, só no ambiente; nada no argv |
| Terminal e arquivos | sem `shell_tool`; o `apply_patch` ainda aparece e é recusado pelo modo só leitura; nenhum arquivo criado |
| Código do `exec` | JavaScript sem `require` nem `fetch` |
| Subagentes | só somem com `--no-subagents` e `multi_agent_v2` desligado |
| Histórico | com `--ephemeral`, nenhuma sessão gravada em `~/.codex` |
| `config.toml`, hooks, skills e MCP do usuário | não entram (`--ignore-user-config`) |
| `~/.codex/AGENTS.md` | **entra**, e nenhuma opção o desliga; a instrução de sistema manda ignorá-lo, e o modelo ignorou |
| Ferramenta de 35 s | terminou num `exec` só, com a linha `// @exec` pedida na instrução |
| Saída de ~60 mil caracteres | inteira, com `tool_output_token_limit=60000` |
| Encerrar | o SIGTERM no `codex` (um script do Node) encerra o processo filho |
| Modelo inexistente | `error`, depois `turn.failed` com a mensagem, código 1 |

## O que muda em relação ao Claude Code

- **O Astra só chama ferramentas pelo modo de código.** Com o `code_mode_host` desligado ele fica sem ferramentas, então esse recurso fica ligado.
- **Não há teto de turnos.** O app conta as respostas do modelo pelo JSONL e encerra a sessão no orçamento.
- **O início não lista o que foi carregado.** O isolamento é conferido a cada evento: um comando, um arquivo mudado, uma busca ou um servidor MCP de
  fora encerram a sessão.
- **O `codex exec` fica calado enquanto o modelo pensa.** A espera sem eventos é de 15 minutos, contra 5 no Claude.
- **O `codex` recusa um nome de recurso que não conhece.** O app lê o `codex features list` e desliga só os que existem. Sem `shell_tool` na lista, a
  sessão não abre.
- **O `PATH` de um app aberto pelo Finder não tem o `node`.** A pasta do `codex` entra no começo do `PATH` da sessão.
- **Não usar `forced_login_method`:** num login diferente do pedido, o Codex desconecta o usuário.

## Pelo código do app

`REMIX_TESTE_CODEX=1 swift test --filter 'peloCodexReal|planejaPeloCodexReal'` abre duas sessões reais e gasta a cota da assinatura. Em 26/12/2026,
no esforço `low`: o chat mudou o BPM pela ferramenta, e o planejador registrou um plano em 29 s, com 6 chamadas de modelo e 10 de ferramentas.
