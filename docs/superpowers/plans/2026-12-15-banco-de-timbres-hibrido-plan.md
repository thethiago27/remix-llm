# Plano de Implementação — Banco de Timbres Híbrido (Abordagem 2)

**Spec aprovada:** [2026-12-15-banco-de-timbres-hibrido-design.md](../specs/2026-12-15-banco-de-timbres-hibrido-design.md)
**Data:** 2026-12-19
**Build & testes:** `cd macos/RemixStudio && swift build && swift test` (acrescentar `--disable-sandbox` se necessário)

---

## Fase 1 — Evolução da ABI do `RemixMotor` (ABI 7 → ABI 8)

**Objetivo:** Permitir que o `RemixMotor` (C++20) delegue a síntese de notas/acordes de baixo e camadas de sinte para um callback C opcional, mantendo 100% de retrocompatibilidade bit-a-bit quando `sintetizar_nota == NULL`.

### Arquivos
- `macos/RemixStudio/Sources/RemixMotor/include/remix_motor.h`
- `macos/RemixStudio/Sources/RemixMotor/ponte/motor.cpp`
- `macos/RemixStudio/Sources/RemixMotor/ponte/render.cpp`
- `macos/RemixStudio/Sources/RemixMotor/render/renderizador_interno.hpp`
- `macos/RemixStudio/Sources/RemixMotor/render/programacao_render.cpp`
- `macos/RemixStudio/Sources/RemixCore/Motor/VersaoDoMotor.swift`
- `macos/RemixStudio/Tests/RemixMotorTests/` (novo arquivo `SintetizadorExternoTests.swift` + atualização do teste de versão da ABI)

### Tarefas
1. Subir `rm_versao_abi()` de `7` para `8` em `ponte/motor.cpp` e atualizar testes que checam a versão exata da ABI.
2. Declarar `RMSintetizarNota` em `remix_motor.h` e adicionar `RMSintetizarNota sintetizar_nota;` e `void *contexto_sintetizador;` ao final de `RMStemsDoRender`.
3. Em `ponte/render.cpp`, ler os dois ponteiros opcionais e passá-los ao `Renderizador` (`renderizador_interno.hpp`).
4. Em `programacao_render.cpp`:
   - Criar helper interno `tentarSintetizarExterno(instrumento, notas, duracao, taxa, desvio, acento, canaisEsperados)` que invoca o callback, valida taxa (`44100`), canais (`1` para baixo, `2` para sinte), ajusta duração exata (truncar/zerar sobra se necessário) e libera o `RMAudio*` via `rm_audio_destruir`.
   - Integrar em `programarSinte` no cache miss de `notasCache_` (antes de `sintese::tocar` / `sintese::tocar_paleta_2`).
   - Integrar em `programarBaixo` (com cache simples de notas do baixo durante o render, antes de `sintese::nota_*`).
   - Se o callback for `NULL` ou retornar `false`, executar exatamente a síntese C++20 atual.
5. **Verificação:** `swift test --filter RemixMotorTests` — todos os testes existentes passam sem alteração de bits, mais novos testes cobrindo callback retornando `true`, retornando `false`, posse de memória e validação de formato.

---

## Fase 2 — Ponte Swift `StemsDoRender` e `SintetizadorExterno`

**Objetivo:** Expor o callback da ABI 8 em Swift 6 (`Sendable`) de forma segura, sem vazamento de memória e sem exceções atravessando a fronteira C.

### Arquivos
- `macos/RemixStudio/Sources/RemixCore/Motor/MotorNativo+Render.swift`
- `macos/RemixStudio/Sources/RemixCore/Motor/SintetizadorExterno.swift` (novo)

### Tarefas
1. Definir `FonteDeTimbre: Sendable, Equatable` (`.projeto(URL)`, `.logic(String)`, `.bancoLivre(String)`, `.sintese`) e o protocolo `SintetizadorExterno: Sendable` com método `sintetizar(instrumento:notasMIDI:duracaoAmostras:taxa:desvioSemitons:acento:) -> AudioNativo?` + `procedenciaAtual() -> [String: FonteDeTimbre]`.
2. Adicionar `sintetizadorExterno: (any SintetizadorExterno)? = nil` a `StemsDoRender`.
3. Em `MotorNativo+Render.swift`, empacotar o sintetizador com `Unmanaged.passUnretained` dentro de `withExtendedLifetime`, fornecer a função C trampoline que converte `AudioNativo` para um novo `RMAudio*` selado (o motor assume a posse) e captura qualquer falha retornando `false`.
4. Adicionar `public let procedenciaDosTimbres: [String: FonteDeTimbre]` a `ResultadoDoRender` (em memória, padrão `[:]`).
5. **Verificação:** `swift build` limpo em modo Swift 6 strict concurrency + teste de ponte Swift → C++ → Swift em `RemixCoreTests`.

---

## Fase 3 — `BancoDeTimbres`: Descoberta do Logic Pro, Índice e Banco Livre

**Objetivo:** Localizar a biblioteca local do Logic Pro (somente leitura), gerenciar o banco livre distribuível (CC0/MIT) e resolver cada timbre pela ordem de prioridade definida.

### Arquivos
- `macos/RemixStudio/Package.swift` (incluir recurso do banco livre se embutido em `Recursos/Timbres`)
- `macos/RemixStudio/Sources/RemixCore/Timbres/PreferenciaDeTimbres.swift` (novo)
- `macos/RemixStudio/Sources/RemixCore/Timbres/IndiceLogicPro.swift` (novo)
- `macos/RemixStudio/Sources/RemixCore/Timbres/BancoLivre.swift` (novo)
- `macos/RemixStudio/Sources/RemixCore/Timbres/ResolvedorDeTimbres.swift` (novo)
- `macos/RemixStudio/Tests/RemixCoreTests/BancoDeTimbresTests.swift` (novo)

### Tarefas
1. `PreferenciaDeTimbres`: persistir `ModoDeTimbres` (`automatico`, `bancoLivre`, `sintese`) e bookmark opcional de pasta customizada do Logic em `UserDefaults`.
2. `IndiceLogicPro`:
   - Verificar (em ordem): pasta customizada (bookmark) → `~/Music/Logic Pro Library.bundle` → `/Library/Application Support/Logic`.
   - Escanear `Samples/` (`.caf`, `.aif`, `.aiff`, `.wav`) e `Plug-In Settings/Sampler/` (`.exs`) com cache em memória invalidado por `mtime` da raiz.
   - Mapear heurísticas de nome/categoria para os 3 kits (`house`, `funk`, `rock`) e para os instrumentos melódicos/baixo (`piano`, `orgao`, `guitarra`, `pad`, `sino`, `baixo_eletrico`, `slap`, `pluck`, `lead`, `stab`; e opcionalmente `supersaw`, `reese`, `b808`, `acid`, `padrao` só se houver match explícito).
3. `BancoLivre`:
   - Integrar 1 SoundFont `.sf2` permissivo (CC0/MIT) + 12 one-shots `.wav` CC0 (`house`, `funk`, `rock`) com manifesto de tamanho + SHA-256 (seguindo o mesmo padrão offline-first dos recursos/modelos do app).
   - Mapear cada instrumento melódico/baixo para `(bankMSB, bankLSB, program)` no `.sf2`.
4. `ResolvedorDeTimbres`:
   - Resolver bateria por slot respeitando precedência: `<projeto>/samples/{kick,clap,hat,perc}.wav` → `Logic` → `Banco Livre` → `nil` (síntese C++). No modo `sintese`, manter os samples explícitos do projeto e devolver `nil` para o restante.
   - Decodificar `.caf`/`.aif`/`.wav` para `AudioNativo` a `44.100 Hz` usando `AVAudioFile` + `AVAudioConverter`.
5. **Verificação:** `swift test --filter BancoDeTimbresTests` cobrindo prioridades, bibliotecas parciais, precedência por slot de `projeto/samples/*.wav`, modo `sintese` e arquivos ausentes/corrompidos.

---

## Fase 4 — `RenderizadorSamplerOffline` (`AVAudioEngine` + `AVAudioUnitSampler`)

**Objetivo:** Renderizar notas e acordes MIDI offline em `Float32` 44.100 Hz com cache *lazy* por job, microafinação, thread-safety e ganho calibrado.

### Arquivos
- `macos/RemixStudio/Sources/RemixCore/Timbres/RenderizadorSamplerOffline.swift` (novo)
- `macos/RemixStudio/Tests/RemixCoreTests/RenderizadorSamplerOfflineTests.swift` (novo)

### Tarefas
1. Implementar `RenderizadorSamplerOffline: SintetizadorExterno`:
   - Cache *lazy* por instrumento (`[String: SlotDeSampler]`), onde cada slot encapsula `AVAudioEngine` (em `enableManualRenderingMode(.offline, format: 44100 Hz Float32)`) + `AVAudioUnitSampler` + `NSLock`.
   - Ao carregar pela primeira vez no job: tenta `.exs` do Logic (`loadInstrument(at:)`); em caso de erro ou ausência, tenta `.sf2` do Banco Livre (`loadSoundBankInstrument(at:program:bankMSB:bankLSB:)`); se falhar, marca como `.sintese` e retorna `nil` (fallback sem crash).
   - No `sintetizar(...)`:
     - Reseta/silencia vozes anteriores de forma determinística.
     - Aplica `desvioSemitons` via `sendPitchBend` (14-bit, range ±2 semitons).
     - Dispara `startNote` para cada nota MIDI com velocity baseada em `acento` (`112` vs `88`), renderiza em blocos até o ponto de `stopNote` (~92% da duração ou `duracao - releaseCurto`), termina os frames restantes e aplica fade-out de 3 ms no fim para evitar cliques.
     - Aplica calibração de ganho por instrumento (offset em dB / teto de pico) para alinhar com `tratamentoDe(instrumento)` no `RemixMotor`.
     - Converte para `AudioNativo` mono (baixos) ou estéreo (sintes).
2. **Verificação:** `swift test --filter RenderizadorSamplerOfflineTests` verificando áudio não-silencioso, sem `NaN`/`Inf`, duração exata, aplicação de `desvioSemitons`, fallback em `.exs` corrompido e chamadas concorrentes.

---

## Fase 5 — Integração no `Pipeline` e nas Prévias/Verificador v2

**Objetivo:** Plugar a mesma `SessaoDeTimbresDoJob` (cache *lazy* por job) tanto nas prévias/verificações do planejador v2 quanto nas revisões e no render final.

### Arquivos
- `macos/RemixStudio/Sources/RemixCore/State/Pipeline+Render.swift`
- `macos/RemixStudio/Sources/RemixCore/State/Pipeline+Planejamento.swift`
- `macos/RemixStudio/Sources/RemixCore/Qualidade/Ferramentas/FerramentasDoMotor.swift`
- `macos/RemixStudio/Sources/RemixCore/Qualidade/Ferramentas/FerramentasV2.swift`
- `macos/RemixStudio/Tests/RemixCoreTests/` (teste de integração ponta a ponta do pipeline)

### Tarefas
1. Criar `SessaoDeTimbresDoJob` no início do job do `Pipeline`, resolvendo a preferência atual (`PreferenciaDeTimbres`), os samples do projeto e mantendo o `RenderizadorSamplerOffline` vivo durante todo o job.
2. Injetar `stems.samples` (mesclados por slot com `<projeto>/samples/*.wav`) e `stems.sintetizadorExterno` tanto em `RenderizadorDoJob` (`Pipeline+Render.swift`) quanto em `MotorDasFerramentasNativo` (`FerramentasDoMotor.swift`), de modo que `previa_secoes`, `verificar_plano`, `Pipeline+Revisao` e o render final usem exatamente os mesmos timbres e compartilhem o cache.
3. Registrar no log do job (uma vez por job) a fonte detectada (ex.: `"Timbres: Logic Pro Library.bundle + Banco Livre"` ou `"Timbres: Síntese Clássica"`).
4. **Verificação:** `swift test --filter RemixCoreTests` + render completo de um plano de exemplo confirmando que o verificador aprova os portões duros sem regressão de loudness/headroom.

---

## Fase 6 — Preferências na UI (`RemixStudio`) e Validação Final

**Objetivo:** Dar controle simples ao usuário nas Preferências e validar o app inteiro compilado e testado.

### Arquivos
- `macos/RemixStudio/Sources/RemixStudio/Views/Ajustes/AjustesView.swift`
- `macos/RemixStudio/Sources/RemixStudio/Views/Ajustes/Timbres.swift` (novo)

### Tarefas
1. Adicionar aba/seção **Timbres** em `AjustesView.swift`:
   - Seletor de modo: `Automático (Logic → Livre → Síntese)`, `Somente Banco Livre`, `Síntese Clássica`.
   - Indicador de status da biblioteca do Logic Pro (detectada + contagem de kits/`.exs`, ou não encontrada) e status do Banco Livre.
   - Botão opcional **Escolher pasta da biblioteca do Logic…** (para discos externos) e **Restaurar padrão**.
2. Exibir de forma discreta no diagnóstico do render atual a lista de procedência dos timbres usados (`procedenciaDosTimbres`).
3. **Verificação final:**
   - `cd macos/RemixStudio && swift build --disable-sandbox`
   - `cd macos/RemixStudio && swift test --disable-sandbox`
   - Teste manual no `RemixStudio` renderizando um remix em modo `Automático` (verificando detecção da `~/Music/Logic Pro Library.bundle` nesta máquina) e comparando com `Síntese Clássica`.
