# Spike 45.1: o `claude` instalado como planejador

Data: 05/12/2026. Rodado com autorização do usuário, que aprovou o design e o primeiro passo. Usou o modelo mais barato (`--model haiku`, `claude-haiku-5-5`) e um prompt mínimo. O equivalente em API foi US$ 0,0004, mas a sessão foi na assinatura.

Design: `docs/superpowers/specs/2026-12-05-planejador-claude-code-design.md`, seção 5.3.

## Montagem

**O servidor.** Um servidor MCP de teste em Python, por HTTP, em `127.0.0.1`, numa porta livre e com token. Ele tem uma ferramenta, `eco`. Fica fora do repositório, no scratchpad da sessão.

**O processo:**
- **Pasta:** uma pasta vazia fora de `/Users`.
- **Ambiente:** sem `ANTHROPIC_API_KEY`, `ANTHROPIC_AUTH_TOKEN` e `ANTHROPIC_BASE_URL`; com `CLAUDE_CODE_DISABLE_AUTO_MEMORY=1`.
- **Comando:**

```
claude -p --output-format stream-json --verbose --model haiku --system-prompt-file <arquivo> --tools "" \
  --mcp-config <arquivo 0600> --strict-mcp-config --allowedTools mcp__remix --permission-mode dontAsk --permission-prompts none \
  --restricted --setting-sources "" --disable-slash-commands --no-session-persistence --debug-file <arquivo>
```

O `--mcp-config` aponta para `{"mcpServers": {"remix": {"type": "http", "url": "http://127.0.0.1:<porta>/mcp", "headers": {"Authorization": "Bearer <token>"}}}}`. O `--debug-file` só foi usado no spike.

**O pedido.** Chamar `eco` com "oi" e dizer se recebeu alguma instrução sobre `rtk`. O `rtk` vem do `/Users/thiagosouza/CLAUDE.md` do usuário.

## Resultado

| Conferência | Resultado |
|---|---|
| Cobrança na assinatura | `apiKeySource: "none"` no evento `system/init` (login do claude.ai) |
| Ferramentas | `tools: ["mcp__remix__eco"]`: nenhuma embutida |
| Servidores MCP | só `remix`, `status: connected`: nenhum MCP do usuário |
| Comandos e skills | `slash_commands: []`, `skills: []` |
| Memória | `memory_paths: null`; nada gravado |
| Sessão gravada | `~/.claude/projects` com 21 pastas antes e depois |
| Hooks do usuário | os três do `settings.json` (`SessionStart`, `PostToolUse`, `Stop`, do `impeccable`) não rodaram: 0 menções no debug, "Registered 0 hooks from 6 plugins" |
| `CLAUDE.md` do usuário | o modelo respondeu "NAO" sobre o `rtk` |
| Instrução de sistema | a marca pedida no arquivo do `--system-prompt-file` abriu as duas respostas |
| Permissão | a ferramenta do `remix` rodou sem pergunta; `permission_denials: []` |
| Código de saída | 0; `result` com `subtype: "success"`, `terminal_reason: "completed"` |

## O que muda ou se acrescenta ao design

1. **`server/discover`.** O cliente do `claude` manda `server/discover` antes do `initialize`. Um erro JSON-RPC `-32601` (método desconhecido) basta, e ele segue.
2. **A versão do protocolo.** O `initialize` pede `protocolVersion: "2025-11-25"`. O servidor devolve a mesma versão.
3. **O `GET`.** Ele chega depois do `initialized`, para o fluxo de eventos do servidor. O 405 basta.
4. **O `Accept`.** O `claude` manda `application/json, text/event-stream`, e a resposta em `application/json` é aceita.
5. **A contagem de chamadas de modelo.** Uma mensagem do modelo chega em vários eventos `assistant` com o mesmo `message.id`, um por bloco (`thinking`, `text`, `tool_use`). Contar uma chamada por `message.id` novo, como o design diz.
6. **Os eventos.** O `stream-json` traz também:
   - `system/thinking_tokens`;
   - `rate_limit_event` (`status`, `rateLimitType`, `resetsAt`), que serve para dizer ao usuário que o limite da assinatura chegou.
7. **Os módulos internos do binário.** Os plugins internos (`cc-plugin-agents-md`, `telemetry`, `privacy`, `easel`, `verbs`, `plugin-authoring`) carregam sempre. Nenhum registrou hook do usuário nem ferramenta. O `agents-md` procura um `AGENTS.md` na pasta de trabalho, que é vazia.
   - A lista `agents` aparece no `init`, mas sem a ferramenta `Agent` o modelo não chama subagentes.
8. **O `--debug-file`.** Fica fora do argv do app, porque grava o log em disco.

Nenhum ponto muda o isolamento nem a cobrança. O design segue como aprovado.
