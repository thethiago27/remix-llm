# Tecnologia

## Stack
- **SwiftPM** sem projeto Xcode: `macos/RemixStudio/Package.swift` (swift-tools 6.2, modo Swift 6, C++20, GNU11), plataforma `.macOS("27.0")`, Apple Silicon.
- **RemixMotor**: motor de áudio em C++20 atrás de uma ABI C (`Sources/RemixMotor/include/remix_motor.h`). Usa Eigen, nlohmann/json, Accelerate (vDSP, BLAS, BNNS Graph) e os alvos vendorizados `CRubberBand`, `CSoxr` e `CDemucs`.
- **RemixCore**: biblioteca Swift 6 com concorrência estrita. Usa CoreML, WhisperKit, SQLite3 (FTS5), CryptoKit, AVFoundation, Speech e Keychain.
- **RemixStudio**: app SwiftUI + AppKit com `@Observable` e isolamento padrão `MainActor`.
- Dependências pinadas com `exact:`: `swift-property-based` 2.1.0 e `WhisperKit` 0.13.1. Não suba o WhisperKit: da 0.15 em diante ele puxa Vapor e OpenAPI.
- Provedores de LLM: Gemini (Interactions API), Meta Model API (Responses API com `store: false`), Claude Code e Codex (CLIs `claude` e `codex`, com a assinatura do usuário, ligadas ao `ServidorMCPLocal`, um servidor MCP HTTP dentro do app).
- `tools/`: Python 3.11, PyTorch 2.7.0 e coremltools 9.0 (numpy abaixo de 2.4) num venv `uv` em `tools/treino-bnns/.venv`, fora do git e do build. Os scripts convertem e treinam os modelos CoreML/BNNS.

## Comandos
Rode em `macos/RemixStudio`:

```bash
swift build                         # motor C++, núcleo e app
swift test                          # RemixMotorTests e RemixCoreTests
swift test --filter <Suite>         # uma suíte ou um teste
swift run RemixStudio               # abre o app
swift run -c release RemixStudio    # o app otimizado, para uso diário
REMIX_GOLDEN_GRAVAR=1 swift test --disable-sandbox --filter GoldenRendersTests  # regrava os renders de referência; só de propósito
```

- Se o SwiftPM falhar ao ler o `Package.swift` dentro do sandbox de outro terminal, acrescente `--disable-sandbox` ao `swift build` e ao `swift test`.
- Os scripts de `tools/` rodam da raiz do repo: `tools/treino-bnns/.venv/bin/python -I tools/<pasta>/<script>.py`. Cada pasta tem um README.

### Suítes ligadas por variável de ambiente
- `REMIX_TESTES_LENTOS=1` (separação real e testes longos), `REMIX_MEDIR=1` (tempo e memória), `REMIX_MODELOS_REAIS=<pasta>` (modelos CoreML reais).
- `REMIX_TESTE_GEMINI=1`, `REMIX_TESTE_META=1`, `REMIX_TESTE_CLAUDE=1` e `REMIX_TESTE_CODEX=1` chamam os serviços reais e gastam créditos. Ligue só com autorização do usuário.
- `REMIX_ESTUDIO_RAIZ` e `REMIX_AB_RAIZ` apontam o armazém e as sessões A/B para pastas isoladas. Use-as em vez de tocar nos dados reais em `~/Library`.
- Suítes com músicas reais leem `.stems/referencias/` (fora do git) ou `REMIX_REFERENCIAS_LOCAIS` e ficam puladas sem a pasta.
- A tabela completa está no `README.md`.

## Testes
- Swift Testing (`@Suite`, `@Test("descrição em português")`, `#expect`, `#require`); não há XCTest. Testes de propriedade usam `PropertyBased` (`propertyCheck`, `Gen`).
- O C++ é testado pelo Swift através da ABI: `RemixMotorTests` importa `RemixMotor`. Não há framework de teste em C++.
- Fixtures versionadas ficam em `Tests/Referencias/`, e cada arquivo tem entrada no `manifesto.json` (SHA-256, bytes, origem e tolerância).
- Testes novos não usam rede nem créditos: use os dublês de `Tests/*/Suporte/` (`ClaudeCodeSimulado`, `CodexSimulado`, `TransporteRoteirizado`…).

## Convenções de código
- **Idioma:** identificadores, comentários, mensagens de erro, textos da interface, docs e CHANGELOG em português (pt-BR). O AutoMix (`RemixCore/AutoMix/`, `RemixMotor/automix/` e as ferramentas de DJ como `propose_plan`) usa muito inglês: siga o idioma do arquivo que está editando. As chaves do plano JSON são em português, em `snake_case` (`secoes`, `bateria_pecas`).
- Na interface e nos docs: caminhos de menu com `▸` (“Ajustes ▸ Modelos”), reticências `…`, aspas curvas e vírgula decimal.
- Comentários `///` citam a spec (“tarefa 47.8”, “Requisito 18.4”, “Componente 6”, “Property 30”). Mantenha essas referências ao editar.
- Swift: 4 espaços; tipos `Sendable`; estado compartilhado em `actor`; extensões em arquivos `Tipo+Assunto.swift` (`MotorNativo+Render.swift`, `Pipeline+Letra.swift`); `internal import RemixMotor` no núcleo, para a ABI C não vazar; nada de `print` no código do app (o job recebe closures `log`).
- Erros Swift são tipos `ErroDo…`/`ErroDe…` (`Error`, `LocalizedError`) com mensagem em português que diz ao usuário o que fazer, citando o menu.
- C++: namespace `remix` (`remix::flags`), `#pragma once`, arquivos `snake_case.hpp/.cpp`, tipos em PascalCase em português e includes a partir da raiz do motor (`"comum/erros.hpp"`). Há funções em `snake_case` e em `camelCase`: siga o arquivo. Erros pelas exceções de `comum/erros.hpp` (`ErroDeEntrada`, `ErroDeAnalise`, `ErroDeArquivo`, `ErroDeMemoria`, `Cancelado`).
- Mantenha `-O2` e `-ffp-contract=off` no `Package.swift`: os testes de fidelidade comparam arredondamentos com o NumPy.

## Regras do motor e da ABI
- Nenhuma exceção atravessa a fronteira C: toda função da ABI é `RM_NOEXCEPT` e roda dentro de `proteger` (`ponte/protecao.hpp`). Todo handle tem `*_destruir`, e destruir nulo é seguro. Dados estruturados trafegam como JSON UTF-8.
- Mudou a assinatura de uma função ou o formato de um JSON da ABI: suba `rm_versao_abi()` (`ponte/motor.cpp`, hoje 16) e os testes que conferem a versão.
- Renderizar sem flags reproduz bit a bit a linha de base, conferida por impressões SHA-256. Comportamento novo de DSP ou análise entra numa `FlagDoMotor` nova, `experimental` (a `F-INSTRUMENTOS` nasceu fixa por decisão do usuário, em 26/12/2026), no arquivo `render/flags/<flag>.cpp`, com um `registrar_<flag>` chamado por `catalogo.cpp`.
- Campo novo do Formato 2 entra junto da flag que o honra, nos dois lados: em Swift, o `CampoDoFormato2` (lista em `Models/Plano.swift`, validação em `Planejamento/Validacao.swift`) e o `SchemaDoFormato2` (`Qualidade/Ferramentas/Locais.swift`); em C++, `camposDoPlano` ou `camposDaRaiz` da flag. Flag fora do catálogo é erro de entrada; campo sem a flag ligada é ignorado com aviso.
- Aleatoriedade no motor e no A/B só pelo `PCG64` com semente (compatível com o NumPy).
- Limiar da análise só muda com entrada em `docs/decisoes-limiares.md` e aprovação do usuário por audição. Os limiares do lint e do verificador ficam em `Recursos/Skills/limiares.json`.

## Skills e prompts
- O `CatalogoDeSkills` recusa uma skill (`Recursos/Skills/<id>/`) quando o `manifesto.json` não bate (versão, arquivos, SHA-256, `tokens_estimados`), quando um arquivo de `exemplos/` ou `references/` não é citado no `SKILL.md` ou quando o corpo passa do orçamento de tokens. Mudou o conteúdo: suba a versão da skill (e `versao_bundle` se o resumo mudar) e atualize o retrato em `SkillsTests`, que imprime `SKILL_SHA256` e `RESUMO_SHA256`.
- Os arquivos de `Recursos/Prompts/` não terminam em quebra de linha. O `ORIGEM.md` descreve cada um e os marcadores (`{pedido}`, `{resumo}`…).

## Segredos e dados
- As chaves de API ficam no Keychain (`RemixStudio.Gemini`, `RemixStudio.Meta`), com importação do `.env`, que está no `.gitignore`. Nunca leia, imprima, registre em log nem faça commit de chaves.
- Pesos e modelos são conferidos por tamanho exato e SHA-256 (`GerenciadorDePesos`, `ModelosOpcionais`) e nunca são baixados sem confirmação.
- Áudio (`*.wav`, `*.mp3`…), pesos (`*.onnx`, `*.pth`…) e `.stems/` ficam fora do git.

## Git e docs
- Conventional Commits com o escopo do módulo em minúsculas: `feat(automix,planejador): …`, `fix(persistencia): …`, `perf(catalogo): …`, `test(coreml): …`. A descrição pode ser em português ou inglês.
- Branches `feat/`, `fix/`, `perf/`, `ui/`, `docs/` ou `chore/`, com nome curto em português e kebab-case.
- Mudança visível ao usuário entra no `CHANGELOG.md` (Keep a Changelog 1.1.0, seções em português, sob `[Não publicado]`). Atualize o `README.md` quando mudarem flags, ABI, modelos ou comandos.
