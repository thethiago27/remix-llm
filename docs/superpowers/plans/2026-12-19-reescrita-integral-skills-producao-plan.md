# Plano de implementação — Reescrita integral das skills de produção

**Design aprovado:** `docs/superpowers/specs/2026-12-19-reescrita-integral-skills-producao-design.md`
**Data:** 2026-12-19
**Validação principal:** `cd macos/RemixStudio && swift test --filter SkillsTests`

## Fase 1 — Fixar o contrato atual

1. Ler o schema, as ferramentas, os lints e os portões atuais ligados às skills.
2. Registrar nos testes a expectativa de 14 skills e do bundle `0.6.0`.
3. Manter o teste vermelho até versões, manifesto e snapshots refletirem a reescrita.

## Fase 2 — Reescrever o núcleo de orquestração e sons

1. Reescrever `fluxo-do-produtor` com a sequência condicional de RAG, Letra Alinhada, `buscar_sons`, áudio experimental, lint, prévia, registro, Ficha de Sons e verificação.
2. Reescrever `camadas-e-loops` como referência central para loops, timbres, compatibilidade, esticamento e IDs.
3. Atualizar o exemplo de sessão quando necessário para demonstrar a nova ordem sem pressupor a flag.

## Fase 3 — Reescrever as skills musicais

1. Reescrever as skills estruturais: efeitos, voz, forma, grave, harmonia, loudness, tempo, tensão e artefatos.
2. Reescrever as receitas de estilo: funk, house e punk rock.
3. Em cada skill, manter os nomes exatos do schema, os limites de responsabilidade e as marcas de evidência.
4. Atualizar somente os exemplos que contradigam ou deixem de sustentar o novo corpo.

## Fase 4 — Atualizar evidências e manifesto

1. Atualizar `FONTES.md` para descrever o schema atual do Catálogo de Sons.
2. Incrementar a versão menor de cada skill e definir o bundle como `0.6.0`.
3. Regenerar hashes SHA-256 e estimativas de tokens de todos os arquivos no manifesto.
4. Atualizar os snapshots de resumo e de cada skill com os valores emitidos pelos testes.

## Fase 5 — Validar

1. Rodar `SkillsTests` até as 14 skills entrarem no catálogo e os snapshots passarem.
2. Rodar `CatalogoDeSkillsTests` e `PromptSistemaV2Tests`.
3. Rodar `SonsFerramentasTests` e `SonsPipelineTests` para conferir nomes e contratos de sons.
4. Rodar a suíte completa de `RemixCoreTests`.
5. Revisar o diff final para garantir que nenhuma mudança fora do escopo foi incluída.
