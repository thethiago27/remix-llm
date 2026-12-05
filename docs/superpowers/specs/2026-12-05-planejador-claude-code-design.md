# Planejador Claude pelo Claude Code

Data: 05/12/2026. Estado: proposta, à espera da aprovação do usuário.

## 1. Intenção

O usuário quer escolher, no app, se o planejamento agêntico usa o Claude ou o Gemini. Ele viu no KiroCrew o Claude rodando pelo harness do Claude Code e escolheu esse caminho (o B). O motivo é usar o login do Claude Code dele, ou seja, a assinatura, em vez de pagar a API por uso.

A escolha do favorito continua como é hoje: pelo ouvido, no A/B cego (Requisito 44). Um plano do Claude e um do Gemini v2 viram versões de plano da mesma música, e o `prepararAB` já compara duas versões com as mesmas flags.

## 2. Objetivos, não objetivos e antiobjetivos

**Objetivos**
- Uma opção nova de planejador, "Claude (Claude Code)", ao lado de "Gemini v2". O job usa o `claude` instalado no Mac e o login dele.
- As mesmas 7 ferramentas do v2 (sem `ouvir_previa`), as mesmas skills, a mesma instrução de sistema e o mesmo orçamento.
- O mesmo pós-processamento do v2:
  - o verificador com reparo;
  - a revisão com o orçamento que sobrou;
  - a versão do plano com origem própria;
  - o registro da sessão para o Diagnóstico.
- Os critérios de parada do Componente 11 valem para o Claude na mesma ordem, aplicados pelo app.

**Não objetivos**
- O planejador clássico (uma chamada e a crítica) continua só com o Gemini. O B é um loop de agente e encaixa no v2, não no clássico.
- Usar a chave da API da Anthropic (o caminho A).
- O modo Automático usar o Claude; ele segue no clássico até a Q5.
- O Claude ouvir áudio. O Claude não recebe áudio; `ouvir_previa` fica fora das ferramentas dele.

**Antiobjetivos** (seria falha mesmo funcionando):
- A sessão do planejador ver ou mudar qualquer coisa do Claude Code do usuário:
  - o `CLAUDE.md`;
  - os hooks e os plugins;
  - os outros servidores MCP (Gmail, Vercel, Figma…);
  - as memórias;
  - os arquivos do disco.
- A sessão ser cobrada numa chave de API em vez da assinatura, sem o usuário saber.
- Um veredito de LLM decidir o A/B, ou um áudio do LLM decidir qualquer coisa (Propriedade 36).

## 3. Restrições

- O app é um executável do SwiftPM sem sandbox, então pode chamar o `claude`. Isso precisa continuar verdade; se o app ganhar sandbox, o B deixa de funcionar.
- O `claude` instalado é o 2.1.337, em `/opt/homebrew/bin/claude`. `claude auth status` devolve JSON com `loggedIn`, `authMethod` (`"claude.ai"` na assinatura), `subscriptionType` e `planTier`.
- `--bare` lê só `ANTHROPIC_API_KEY` e nunca o login, então não serve. O isolamento vem de outros flags (seção 5.3).
- O login da assinatura serve para o uso do próprio usuário, no Mac dele. A Anthropic não permite distribuir um app com o login do claude.ai para outras pessoas sem aprovação. O app é de um usuário só, então isso fica registrado como limite, não como bloqueio.
- Rodar uma sessão real gasta a cota da assinatura, então segue a mesma regra das sessões do Gemini: só com autorização explícita do usuário.
- O orçamento, as paradas e as Propriedades 32 e 36 são do app. O loop do Claude Code não as conhece, então o app supervisiona o processo de fora.

## 4. Abordagens consideradas

| Abordagem | O que é | Prós | Contras |
|---|---|---|---|
| A. API da Anthropic, chave no Keychain | Um transporte do Claude atrás do `TransporteGemini`; o loop do v2 fica igual | Encaixa no que existe; Propriedades 32 e 36 sem mudança; serve ao clássico também | Cobra por uso numa conta do Console, separada da assinatura |
| **B. Claude Code (escolhida)** | O app roda o `claude -p` com as ferramentas num servidor MCP e supervisiona o processo | Usa a assinatura, sem chave | O loop é do Claude Code: orçamento e paradas são aplicados de fora; só serve ao v2; depende dos flags do CLI, que mudam entre versões |

O usuário escolheu o B porque o ponto principal é usar a assinatura.

Dentro do B, o servidor MCP podia ser um executável auxiliar (stdio) ou um servidor HTTP dentro do próprio app. Fico com o HTTP no app (decisão minha):
- as ferramentas precisam do motor, do cache de compassos, da análise e dos stems que já estão na memória do app;
- um auxiliar teria de carregar tudo de novo ou repassar cada chamada ao app, o que dá mais código e o dobro de memória.

## 5. O design

### 5.1 As peças

| Peça | Onde | O que faz |
|---|---|---|
| `PlanejadorAgentico` (protocolo) | `Planejamento/` | `planejarV2`, `revisarV2` e `rotuloDoModelo`. `PlanejadorGeminiV2` passa a conformar; `JobDoV2.planejador` vira `any PlanejadorAgentico` |
| `PlanejadorClaudeCode` | `Planejamento/PlanejadorClaudeCode.swift` | Monta a sessão: o servidor MCP, o processo e o supervisor. Devolve `ResultadoDoPlanejamentoV2` |
| `ServidorMCPLocal` | `Qualidade/Ferramentas/ServidorMCPLocal.swift` | HTTP só em `127.0.0.1`, porta livre, token aleatório por sessão; JSON-RPC do MCP repassado às `FerramentasV2` |
| `ExecutorDoClaudeCode` (protocolo) | `Platform/` | Roda o processo e devolve os eventos do `stream-json`. A versão real usa `Process`; os testes usam uma simulada |
| `LocalizadorDoClaudeCode` | `Platform/` | Acha o `claude` (o caminho dos Ajustes, depois `PATH`, `/opt/homebrew/bin`, `~/.local/bin`, `~/.claude/local`), lê a versão e o `claude auth status` |
| `TipoDePlanejador.claudeCode` e `OrigemDoPlano.claudeCode` | `State/`, `Models/` | A opção nova e a origem das versões de plano |

### 5.2 O servidor MCP local

- **Transporte:** MCP por HTTP, só com `POST` (JSON-RPC) e resposta `application/json`. Um `GET` responde 405.
- **Métodos:** `initialize`, `notifications/initialized`, `ping`, `tools/list` e `tools/call`.
- **Acesso:** só aceita conexões de `127.0.0.1` com `Authorization: Bearer <token>`. Sem o token, responde 401.
- **Vida:** o servidor nasce e morre com a sessão.
- **`tools/list`:** devolve `FerramentasV2.declaracoes(flags:analise:estado:)` sem `ouvir_previa`. O `parametros` de cada declaração vira o `inputSchema`, e uma ferramenta sem parâmetros recebe `{"type": "object"}`.
- **`tools/call`:** chama `FerramentasV2.executar(_:contexto:estado:orcamento:)` com o `ContextoDaSessaoV2`, o `EstadoDaSessaoV2` e o `ConsumoDoOrcamento` da sessão.
  - O resultado vai como `content: [{type: "text", text}]`, com `isError: true` numa recusa (`aceita == false`).
  - Um ator guarda o estado. Chamadas em paralelo rodam uma de cada vez, na ordem em que chegam.
- **Avisos ao supervisor:** depois de cada chamada, o servidor manda ao supervisor o nome da ferramenta e o estado novo (para os critérios 2 e 3).

### 5.3 O processo `claude`

Cada flag abaixo é conferido no primeiro passo do plano, com o `claude` 2.1.337; o que não se comportar como descrito volta ao design.

| Flag | Para quê |
|---|---|
| `-p --output-format stream-json --verbose` | Os eventos, um JSON por linha |
| `--model <apelido>` (`opus` por padrão; `sonnet` e `fable` nos Ajustes) | O modelo; a assinatura decide quais estão disponíveis |
| `--effort <nível>` | O `NivelDeRaciocinio` do job, quando houver |
| `--max-turns <chamadasDeModelo>` | O teto de chamadas de modelo da sessão (o `OrcamentoV2`). Conferido no spike: com `--max-turns 2`, duas mensagens do modelo, as ferramentas da última executadas e um `result` com `error_max_turns` e código de saída 1, como o limite do Gemini v2. O supervisor continua contando um `message.id` novo como segunda proteção |
| `--system-prompt-file <arquivo temporário>` | O `Prompts.sistemaV2` sem a linha de `ouvir_previa`, mais uma linha dizendo que as ferramentas aparecem com o prefixo `mcp__remix__` |
| `--tools ""` | Nenhuma ferramenta embutida (Bash, Read, Edit…) |
| `--mcp-config <arquivo>` e `--strict-mcp-config` | Só o servidor `remix`, nenhum outro MCP do usuário. O arquivo é temporário, com permissão 0600, para o token não aparecer no `ps`: `{"mcpServers": {"remix": {"type": "http", "url": "http://127.0.0.1:<porta>/mcp", "headers": {"Authorization": "Bearer <token>"}}}}` |
| `--allowedTools mcp__remix` e `--permission-mode dontAsk --permission-prompts none` | As ferramentas do `remix` rodam sem pergunta; o resto é negado |
| `--restricted` e `--setting-sources ""` | Ignora os settings, os hooks e os plugins do usuário |
| `--disable-slash-commands` | Sem skills e comandos do usuário |
| `--no-session-persistence` | Não grava a conversa em `~/.claude/projects` |

**Ambiente e entrada:**
- **Pasta de trabalho:** uma pasta temporária vazia, apagada no fim.
- **Ambiente:** o do app, sem `ANTHROPIC_API_KEY`, `ANTHROPIC_AUTH_TOKEN` e `ANTHROPIC_BASE_URL`, para o `claude` usar o login da assinatura. Mais `CLAUDE_CODE_DISABLE_AUTO_MEMORY=1`.
- **O pedido:** vai pela entrada padrão, `Prompts.planejarV2` ou `Prompts.revisarV2`, com os mesmos bytes do Gemini.

**Antes de começar:** sem o `claude`, ou sem login (`claude auth status` com `loggedIn` falso), o job falha logo, com a mensagem de como resolver (instalar, ou rodar `claude` uma vez para entrar). Nada é renderizado.

**Erros do `claude`:** um evento `result` com `is_error` (limite da assinatura, modelo indisponível no plano, login expirado) vira um `ErroDoClaudeCode` com a mensagem dele, sem o e-mail. Um código de saída diferente de 0 sem `result` vira o mesmo erro, com as últimas linhas da saída de erro.

**A conferir no primeiro passo** (se falhar, volta ao design antes de seguir):
- O `~/.claude/CLAUDE.md` do usuário não chega ao modelo com esses flags.
- Nenhum hook roda.
- A cobrança vai na assinatura.

### 5.4 O supervisor e as paradas

O supervisor lê os eventos do `stream-json` e os avisos do servidor e aplica os critérios do Componente 11, na mesma ordem do Gemini v2:

1. **Cancelamento do job:** encerra o processo e o servidor e lança `CancellationError`.
2. **`verificado`:** o último plano registrado é válido e a última verificação dele passou. Encerra o processo.
3. **`semProgresso`:** dois registros seguidos com a mesma impressão digital de achados. Encerra o processo.
4. **`semChamada`:** o modelo terminou sem chamar ferramenta, ou seja, chegou o evento `result` do `claude`.
5. **`orcamentoDeModelo`:** as chamadas de modelo chegaram ao limite do `OrcamentoV2`.
   - Conta uma chamada por mensagem `assistant` com `message.id` novo; vários blocos da mesma mensagem não contam de novo.
   - Ao chegar ao limite, encerra o processo.

**Os orçamentos:**
- O de ferramentas (execuções, prévias, skills…) já é aplicado dentro das `FerramentasV2`, que recusam com texto quando acaba, como no Gemini.

**Como encerrar:**
- `SIGTERM` e, depois de 5 s, `SIGKILL`.
- Sem evento nenhum por 5 min, a sessão para com erro de inatividade (decisão minha; o Gemini não tem isso, mas um processo travado precisa de saída).

**O resultado:**
- O plano devolvido é `EstadoDaSessaoV2.melhorPlano()`, o mesmo do Gemini.
- Sem nenhum plano registrado válido, lança `PlanoInvalido`, como o v2.

### 5.5 Registro e consumo

- **`sessao-llm.jsonl`:** recebe, por evento, uma linha com `"provedor": "claude-code"`. Entram o texto do modelo, cada chamada e resultado de ferramenta, a parada e o `usage` e o `total_cost_usd` do evento `result`.
- **Custo:** na assinatura, o `total_cost_usd` é o equivalente em API, não uma cobrança. O Diagnóstico mostra os tokens e a nota "assinatura".
- **O que nunca vai ao registro:** o e-mail do `auth status` e o token do servidor.
- **`ResultadoDoPlanejamentoV2`:** sai igual ao do Gemini. `idsDasInteracoes` fica vazio, `vereditosDeAudio` fica vazio e `audioDesligado` diz "o Claude não recebe áudio".

### 5.6 Pipeline

- `.claudeCode` usa o mesmo `prepararV2`: os detalhes da análise em cache, as ferramentas com o motor, os stems e as flags do job, e os limiares.
- Depois, o mesmo caminho do `.geminiV2`: o verificador com reparo, a revisão (`revisarV2` numa sessão nova com o orçamento que sobrou) e a versão do plano com origem `claudeCode` e modelo = o apelido usado.
- Um `Pipeline.FabricaDoClaudeCode` injetável, como a do Gemini v2, deixa os testes usarem o executor simulado.

### 5.7 Interface

- **Planejador:** ganha "Claude (Claude Code)", com a legenda "Claude pelo seu Claude Code (assinatura)".
- **Ajustes ▸ Qualidade, seção Claude Code:**
  - o caminho do `claude`, detectado ou escolhido, com a versão;
  - o estado do login: conectado ou não, e se é assinatura (`subscriptionType`) ou chave de API, sem o e-mail;
  - o modelo (Opus, Sonnet ou Fable) e o esforço.
  - Se o login não for o do claude.ai, um aviso diz que a sessão será cobrada por uso.
- **Primeira sessão:** um aviso, uma vez, de que a análise e o plano vão à Anthropic pela conta do Claude Code do usuário, com confirmação.
- **Áudio experimental:** com o Claude escolhido, a chave do áudio diz "não se aplica ao Claude".
- **Diagnóstico:** mostra a sessão do Claude como mostra a do v2: parada, skills, consumo e o registro.

### 5.8 Testes

| Teste | O que confere |
|---|---|
| `ServidorMCPLocalTests` | O JSON-RPC (`initialize`, `tools/list`, `tools/call`), 401 sem o token, ferramenta desconhecida, chamadas em paralelo serializadas, `ouvir_previa` fora da lista |
| `ArgumentosDoClaudeCodeTests` | O argv e o ambiente exatos: sem as variáveis `ANTHROPIC_*`, com `--tools ""`, `--strict-mcp-config` e `--no-session-persistence` |
| `LoopClaudeCodeTests` (análogo à Propriedade 32) | Com o executor simulado e o servidor de verdade, sessões sorteadas param na ordem do Componente 11 e respeitam o orçamento de modelo e de ferramentas; o processo sempre é encerrado e a pasta temporária apagada |
| `ClaudeCodeRealTests` (`REMIX_TESTE_CLAUDE=1`) | Uma sessão real com o `claude` e a assinatura, só com autorização do usuário: plano válido, orçamento respeitado, registro completo, e o `CLAUDE.md` e os MCP do usuário fora da sessão |

Primeiro vermelho, depois verde, com mutantes temporários nas paradas e no isolamento, como nas rodadas anteriores. A suíte inteira roda uma vez no fim, pela trava.

### 5.9 Spec

- O plano de implementação entra no `tasks.md` como uma seção nova, depois da Q5, com uma parada para o usuário na sessão real.
- O requisito e o componente novos entram no `requirements.md` e no `design.md` da spec, com a referência a este documento.

## 6. O que fica com quem constrói

- **A versão do protocolo MCP:** responder o `protocolVersion` que o cliente pedir, se for uma das versões suportadas.
- **Como o `PlanejadorGeminiV2` passa a conformar ao protocolo:** sem mudar o comportamento dele; a suíte do v2 continua verde.
- **O formato exato de cada linha do `sessao-llm.jsonl` do Claude:** desde que o Diagnóstico leia os dois.
- **O texto do aviso da primeira sessão e da legenda.**
- **Se um flag da seção 5.3 não existir ou mudar de nome na versão instalada:** registrar no plano e trazer ao usuário só se mudar o isolamento ou a cobrança.

## 7. Decisões minhas, para o usuário conferir

1. Só o planejador agêntico ganha o Claude; o clássico fica com o Gemini.
2. O servidor MCP roda dentro do app, por HTTP local com token, em vez de um executável auxiliar.
3. Opus é o modelo padrão, com Sonnet e Fable nos Ajustes.
4. Uma parada por inatividade de 5 min.
5. O aviso de privacidade na primeira sessão.
6. As variáveis `ANTHROPIC_*` tiradas do ambiente do `claude`, para forçar a assinatura.
