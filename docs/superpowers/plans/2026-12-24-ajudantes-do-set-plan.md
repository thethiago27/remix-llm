# Plano de implementação — Ajudantes do set

**Design aprovado:** `docs/superpowers/specs/2026-12-24-ajudantes-do-set-design.md`
**Data:** 2026-12-24
**Validação principal:** `cd macos/RemixStudio && swift test --filter AjudantesDoSetTests`

## Fase 1 — Núcleo (`RemixCore/AutoMix/Agent/`)

1. `AjudantesDoSet.swift`: papéis, limites, achados do Crítico, proposta de transições e o retrato para a tela.
2. `EquipeDeAjudantes.swift`: o `actor` com as vagas, a reserva de chamadas, a espera, o cancelamento e o encerramento.
3. `LimitesDosAjudantes` em `AjustesDaQualidade` e `allowHelpers` em `OpcoesDoSet`, com padrão para arquivos antigos.

## Fase 2 — Sessão e ferramentas

1. `AutoMixDJToolExecutor`: papel, passagens permitidas, contagem de remontagens e `report_findings`.
2. `SessaoDJ`: modo de ajudante, executor pronto e aviso de cada chamada de modelo, no laço do app e no Claude Code.
3. `AutoMixDJToolExecutor+Ajudantes.swift`: `spawn_helper`, `list_helpers`, `wait_helpers`, `apply_proposal` e `cancel_helper`.
4. `propose_plan`: recusa com ajudante rodando ou resultado não lido, e cobra o Crítico uma vez.
5. Prompts dos três papéis e do principal com ajudantes; `ORIGEM.md`.

## Fase 3 — App

1. `AutoMixStore`: cria a equipe em "Montar set", guarda o estado e cancela um ajudante.
2. Set ▸ Faixas: a chave e a lista. Ajustes ▸ Qualidade: os dois limites.

## Fase 4 — Testes e docs

1. `AjudantesDoSetTests.swift`, com os casos da seção 13 do design, sem rede.
2. Suítes do AutoMix, do Claude Code e dos ajustes; depois, `RemixCoreTests` inteira.
3. README e CHANGELOG.

Fora deste plano, porque gasta créditos: o set real com e sem ajudantes.
