# Evoluções arquiteturais do RemixStudio: agente incremental, groove simbólico, análise neural/Viterbi, roteamento local e DSP/stems no Apple Silicon

Data: 09/12/2026. Estado: o usuário pediu a implementação em 09/12/2026 (tarefa 47 do `tasks.md`, começando pela Fase 2: Frentes B e C1; Fases 1 e 3 aguardam a 45.8) e fechou todas as 5 decisões de arquitetura/modelos em 09/12/2026 após revisão independente (builder check).

---

## 1. Intenção e contexto

O RemixStudio já tem uma arquitetura sólida em macOS 27 / Apple Silicon (Swift 6 + C++20 determinístico, `ServidorMCPLocal` HTTP compatível com MCP `2025-11-25`, catálogo de skills com hash, lint musical, verificador com reparos, `Partitura` em andamento na tarefa 46 e A/B cego). Ao mesmo tempo, o uso real e o `README.md` deixam claras cinco fronteiras onde o produto pode dar um salto qualitativo sem perder determinismo nem paridade:

1. **Agente produtor (`FerramentasV2`, Gemini v2 e Claude Code):** cada ajuste obriga o modelo a reenviar o JSON inteiro do plano em `registrar_plano` (gastando orçamento e arriscando regressões em seções já boas), não há proteção contra sequências improdutivas só de leitura, e a conferência entre `Partitura`, plano e riscos precisa de recibo explícito.
2. **Repetitividade de arranjo (sintoma 5):** padrões de 16/32 passos repetidos por 16 compassos soam mecânicos; o `programacao.cpp` já tem condução de vozes por centroide (`conduzirVozes`), mas não gera fills de frase, ghost notes, micro-timing nem notas de aproximação no baixo.
3. **Análise musical (sintomas 1 e 2):** `analise/grade.hpp` depende de autocorrelação heurística (que erra o tempo "1" em funk/reggaeton e assume 4/4 fixo) e `analise/harmonia.hpp` classifica cada compasso isoladamente contra 24 tríades sem suavização temporal.
4. **Roteamento de pedido livre e operação offline (Fase 3a da tarefa 46):** o app já exige macOS 27 + Apple Silicon, mas ainda não aproveita `FoundationModels` on-device para roteamento semântico sem custo de API ou planejamento offline assistido.
5. **Qualidade vocal, calor de estúdio e mixagem (sintomas 3, 4 e 6):** a separação hoje roda `htdemucs` 4-stems em CPU via `demucs.cpp`, o `tratamentoDe` fixa ganhos/envios por instrumento e `master.cpp`/`cadeia.cpp` não têm saturação harmônica analógica leve nos buses nem aceleração por Neural Engine / BNNS Graph.

**Princípio de propriedade intelectual e licenciamento:** nenhuma arquitetura aqui copia pesos, binários, scripts ou assets de terceiros proprietários. Toda capacidade neural usa exclusivamente frameworks públicos do SDK macOS (`CoreML`, `Accelerate/BNNS Graph`, `FoundationModels`) combinados com modelos de pesos abertos e licenças compatíveis (MIT / Apache-2.0) verificados por SHA-256 no `GerenciadorDePesos`.

---

## 2. Objetivos, não objetivos e antiobjetivos

### Objetivos
- **Frente A (Agente incremental e guardrails):** ferramenta `editar_secao`, retorno em `ResourceDelta` compacto, detector de leitura sem avanço (`DetectorDeLeituraSemAvanco`) e recibo estruturado `Partitura × Plano × Riscos` no `registrar_plano` — funcionando igualmente no Gemini v2 e no Claude Code via `ServidorMCPLocal`.
- **Frente B (Motor simbólico de groove, fills e transições — `F-GROOVE-SIMBOLICO`):** camada determinística em C++20 (com PRNG `PCG64` semeado por seção/compasso/camada) para fills de frase (compassos 4/8/12/16), mapa de acentos/ghost notes/micro-timing por kit, notas de aproximação no baixo e polimento de condução de vozes, refletidos também na exportação MIDI.
- **Frente C (Análise harmônica Viterbi `F-HARMONIA-VITERBI` + grade/downbeat neural CoreML `F-GRADE-NEURAL`):** melhorar acordes, desempate de relativo maior/menor e detecção do tempo "1" (inclusive em funk/reggaeton) sem quebrar o formato `Analise` v1 nem as fixtures de paridade.
- **Frente D (Roteamento semântico, `propor_naipe` e modo offline assistido via `FoundationModels`):** protocolo `RoteadorDePedido` com implementação on-device (`@Generable`) e fallback determinístico por regras, ferramenta `propor_naipe(naipe, secao)` compartilhada entre o agente (fechando a Fase 3a da Tarefa 46, total **10 ferramentas** após `registrar_partitura` e `editar_secao`) e um novo gerador opt-in `PlanejadorLocalFoundationModels` (sem alterar `.automatico` nem `Regras.swift`).
- **Frente E (Separação CoreML 4-stems + Buses/Envios `F-BUSES-MIX` + Saturação Neural BNNS Graph `F-SAT-NEURAL`):**
  - `SeparadorCoreML` (`htdemucs-coreml` 4-stems em FP16 no ANE/GPU) implementando `protocol Separador` (drop-in completo no cache, `bateria_original` e análise de bateria/baixo, com pré-checagem de RAM macOS e geometria de bloco proporcional à taxa de amostragem);
  - roteamento configurável de buses + dois envios compartilhados (`envio_sala`, `envio_eco`) atrás de `F-BUSES-MIX`;
  - mini-pipeline próprio em PyTorch + `coremltools` (MIT) para treinar/destilar 3 modelos TCN causais (`calor`, `fita`, `clube`) e executá-los em C++20 via `Accelerate BNNS Graph` (overlap-save sem clique, alocação única fora do render, zero GPL extra) atrás de `F-SAT-NEURAL`.

### Não objetivos
- **Não** embutir sandbox `JavaScriptCore` nem substituir o JSON declarativo do plano por geração de código JS pelo LLM. Com ~8–10 ferramentas MCP fechadas, o plano JSON declarativo preserva validação estática, `swift-property-based` e A/B cego.
- **Não** alterar o planejador clássico nem o planejador por regras puro (`Regras.swift`), que permanecem como baseline do A/B.
- **Não** mover o `ServidorMCPLocal` para um processo XPC separado; manter in-process evita duplicar stems e análises em memória.
- **Não** incluir busca semântica de samples (`CLAP` + `USearch`) nesta entrega — fica registrada como evolução futura caso o app adote bibliotecas grandes de samples/presets.
- **Não** alterar o site (`site/`) nem introduzir jargão técnico na interface pública (Princípio #1 do `PRODUCT.md`).

### Antiobjetivos (falha mesmo que tecnicamente funcione)
- Qualquer flag nova desligada alterar **um único bit** do render, do MIDI ou da análise das fixtures de paridade existentes.
- Qualquer frente quebrar a ordem das 5 paradas do Componente 11, violar `ConsumoDoOrcamento.dentroDosLimites` (Propriedade 32) ou deixar o veredito de áudio decidir algo (Propriedade 36).
- `editar_secao` permitir gravar um plano inválido ou contornar a trava de `Partitura` (Tarefa 46).
- O app falhar ou travar em Macs onde Apple Intelligence / `FoundationModels` esteja desligado, ou quando o usuário recusar baixar pesos opcionais de CoreML/BNNS.
- O motor fazer alocação dinâmica por bloco no caminho de inferência BNNS ou estourar RAM sem aviso prévio na separação CoreML.

---

## 3. Restrições e invariantes do projeto

1. **Alinhamento com Tarefas 45.8 e 46:**
   - A Frente A **só** altera `FerramentasV2.declaracoes` depois da parada da 45.8 (`ClaudeCodeRealTests`, que confere a contagem de ferramentas) e em cima da `registrar_partitura` da Fase 1 da Tarefa 46.
   - As Frentes B, C, D e E são independentes da lista de ferramentas base e podem avançar por trás de suas flags sem travar a 45.8.
2. **Regra D22 / D23 (Catálogo de Flags e Formato 2):**
   - Toda mudança de som ou análise entra atrás de uma `FlagDoMotor` registrada explicitamente em `Sources/RemixMotor/render/flags/catalogo.cpp`, nascendo como `.experimental` e só virando `.aprovada` após A/B cego pelo ouvido.
   - **Semântica real do Formato 2 no codebase (`Validacao.swift`, `resolucao.cpp`, `Formato2Tests`):** campos opcionais do Formato 2 (`CampoDoFormato2`, generalizado com `escopo: .secao | .plano`) são validados sintaticamente mesmo sem a flag e **ignorados com aviso** no motor quando a flag está desligada (`"Campos do formato 2 ignorados sem a flag..."`), preservando o A/B de um mesmo plano com e sem a flag. Apenas *novos valores de enum* (como `F-PALETA-2`) recusam na validação e lançam `ErroDeEntrada` sem a flag.
   - Novos valores em enums de `dominio.hpp` entram sempre **no fim**, nunca no meio.
3. **Fronteira C (`include/remix_motor.h`):**
   - Toda função da ABI continua `noexcept`, passando estruturas como JSON UTF-8 e `RMAudio` float32 planar.
   - Campos novos de análise vão em `detalhes.json` (passado em `opcoes_json["detalhes"]` já existente desde a ABI 6) — só subimos `rm_versao_abi()` se houver função C nova (ex.: `rm_bnns_validar_modelo` na Frente E3; Frentes B, C1, C2 e E2 operam dentro da ABI 6!).
4. **Determinismo e offline-first:**
   - Todo PRNG no `RemixMotor` reutiliza o `remix::Pcg64` já existente (`Sources/RemixMotor/comum/pcg64.hpp`), semeado por chaves estáveis do plano (nunca `std::random_device` ou relógio).
   - Pesos externos (modelos CoreML/BNNS das Frentes C2, E1 e E3) exigem evoluir o `GerenciadorDePesos` de arquivo único para catálogo multi-artefato suportando `.bin` plano e pacotes `.mlmodelc.zip` (download sob confirmação explícita, verificação de SHA-256 do arquivo antes da extração atômica em `Modelos/<id>/` e fallback limpo quando ausentes).
5. **Sessões reais de LLM e A/B:** continuam exigindo autorização explícita do usuário (`REMIX_TESTE_GEMINI=1`, `REMIX_TESTE_CLAUDE=1`, `REMIX_AUDICAO=1`).

---

## 4. Abordagens consideradas (trade-offs e escolhas)

### 4.1 Frente A — Edição incremental no agente
| Abordagem | Prós | Contras |
|---|---|---|
| **A. Ferramenta `editar_secao` + `ResourceDelta` no retorno + `registrar_plano` mantido (escolhida)** | Retrocompatível com planos inteiros e `Partitura`; reduz tokens em revisões em ~60–80%; mesma ferramenta no Gemini v2 e no Claude via `ServidorMCPLocal`; validada pelo mesmo `validarPlano` | Uma ferramenta adicional (vai de 8 para 9 na Fase 1, e para 10 com `propor_naipe` na Fase 3) |
| B. JSON Patch RFC 6902 genérico (`aplicar_patch`) | Muito flexível | LLMs erram índices e caminhos JSON Pointer com frequência, desperdiçando orçamento em recusas |
| C. Sandbox JavaScriptCore estilo `MAFlowSkillBridge` | Máxima expressividade | Complexidade desproporcional para 9 ferramentas; perde o formato fechado verificável por property-based tests |

### 4.2 Frente B — Variação musical e humanização (`F-GROOVE-SIMBOLICO`)
| Abordagem | Prós | Contras |
|---|---|---|
| **A. Motor simbólico C++20 determinístico em `render/flags/groove_simbolico.cpp` com campos declarativos no plano (escolhida)** | 100% determinístico, offline, latência zero, espelhado em áudio e MIDI, zero dependência nova, fácil de ajustar por ouvido no A/B | Exige curadoria musical das regras de fill/velocity/approach por estilo |
| B. Pedir ao LLM padrões de 64–256 passos ou variações por compasso no JSON | Nenhuma mudança no C++ | Explosão de tokens, alta taxa de erro de ritmo pelo LLM, não ajuda o modo por regras |
| C. Embutir VM Lua + arquivos `.style` como o Logic | Muito extensível para dezenas de gêneros | Over-engineering para 6 estilos de pista; aumenta superfície de runtime e testes |

### 4.3 Frente C — Análise harmônica e grade/downbeat
| Abordagem | Prós | Contras |
|---|---|---|
| **A. Duas flags independentes lendo `detalhes`: `F-HARMONIA-VITERBI` (C++ puro) e `F-GRADE-NEURAL` (CoreML ANE opcional) (escolhida)** | Entrega ganho imediato em harmonia sem nenhum peso externo; isola o risco de cada frente no A/B; preserva `Analise` v1 intacta | `rm_detalhar_analise` + `Pipeline` precisam aceitar `detalhes` enriquecidos pelo Swift antes do render |
| B. Substituir `analise/grade.cpp` e `analise/harmonia.cpp` diretamente | Código único | Quebra todas as fixtures de paridade do Python e impede A/B contra a linha de base |

### 4.4 Frente D — Roteamento e modo offline via `FoundationModels`
| Abordagem | Prós | Contras |
|---|---|---|
| **A. `RoteadorDePedido` híbrido (`FoundationModels` on-device com `@Generable` -> fallback `RoteadorPorRegras`) + `PlanejadorLocalFoundationModels` opcional (escolhida)** | Custo zero de API, latência < 300 ms no Apple Silicon, 100% offline, saída tipada sem JSON malformado, degradação transparente quando Apple Intelligence está indisponível | Exige testes com mock do protocolo para CI/ambientes sem Apple Intelligence ativa |
| B. Só regex/palavras-chave (Fase 3a simples) | Zero dependência de sistema | Frágil para pedidos descritivos de DJ (*"mais escuro e hipnótico pro pico das 3h, sem tirar a emoção da voz"*) |

### 4.5 Frente E — Separação CoreML + Buses + Saturação BNNS Graph
| Abordagem | Prós | Contras |
|---|---|---|
| **A. `SeparadorCoreML` em Swift (`protocol Separador`) + `F-BUSES-MIX` e `F-SAT-NEURAL` via `Accelerate BNNS Graph` no C++20 (escolhida)** | Separação no ANE/Metal sem tocar no `demucs.cpp` (mantém CPU como fallback); `BNNSGraph` já vem no `Accelerate` sem dependências extras nem conflito GPL; cada camada entra atrás da própria flag | Requer pipeline de conversão offline (`coremltools`) dos pesos abertos + hashes no `GerenciadorDePesos` |
| B. Portar BS-RoFormer para GGML/Eigen em C++ | Tudo dentro de `RemixMotor` | Muito lento em CPU comparado ao ANE/Metal e enorme esforço de manutenção |
| C. Chamar `CoreML` a partir do C++ para saturação por bus | Mesma stack do separador | Ponte ObjC++ por bloco de áudio, overhead de `MLMultiArray` e risco de não-determinismo entre backends ANE/GPU; `BNNSGraph` roda direto em float32 na CPU vetorizada AMX com determinismo previsível |

---

## 5. O design técnico detalhado

```mermaid
flowchart TD
    Pedido["Pedido do DJ (Texto / Chip)"] --> Roteador["Frente D: RoteadorDePedido (FoundationModels @Generable -> fallback Regras)"]
    Audio["Musica (MP3/WAV/AIFF)"] --> Sep["Frente E1: protocol Separador (SeparadorCoreML ANE ou SeparadorNativo CPU)"]
    Sep --> Analise["Analise v1 (C++) + Detalhes (Frente C1: Viterbi C++ + Frente C2: Beat/Downbeat CoreML)"]

    Roteador --> Agente["Frente A: PlanejadorAgentico (Gemini v2 / Claude MCP / Local FoundationModels)"]
    Analise --> Agente
    Agente <--> Tools["FerramentasV2 + ServidorMCPLocal (registrar_partitura, registrar_plano, editar_secao -> ResourceDelta, ReadBackDetector)"]

    Tools --> Render["RemixMotor C++20 (rm_renderizar, ABI 6/7)"]
    Render --> Groove["Frente B: F-GROOVE-SIMBOLICO (Fills, Accents, Bass Transitions, Voicings + MIDI)"]
    Groove --> Buses["Frente E2: F-BUSES-MIX (Cadeia por Bus + envio_sala + envio_eco)"]
    Buses --> BNNS["Frente E3: F-SAT-NEURAL (Accelerate BNNS Graph TCN/WaveNet em bateria, baixo e master)"]
    BNNS --> Saida["remix.wav + stems + MIDI + metricas-v2 + A/B cego"]
```

---

### 5.1 Frente A — Agente produtor incremental, `ResourceDelta` e guardrails

#### Peças afetadas (`Sources/RemixCore/Qualidade/Ferramentas/`)
| Arquivo | Mudança |
|---|---|
| `FerramentasV2.swift` | Adicionar `editar_secao` ao despacho; incluir `DetectorDeLeituraSemAvanco` e `ultimosAchadosPorRegra` em `EstadoDaSessaoV2`; gravar `delta` no `sessao-llm.jsonl`. |
| `Locais.swift` | Implementar `editarSecao(_:contexto:estado:)` e enriquecer o retorno de `registrarPlano` com `recibo_partitura` e `delta_lint`. |
| `DeltaDoPlano.swift` *(novo)* | Structs `DeltaDePlano`, `DeltaDeLint` e `ReciboDePartitura` + serialização compacta em `SaidaDaFerramenta`. |
| `DetectorDeLeitura.swift` *(novo)* | `DetectorDeLeituraSemAvanco` (equivalente ao `ReadBackDetector` do `MAFlowSkillBridge`). |
| `ServidorMCPLocal.swift` | Nenhuma mudança estrutural: `tools/list` e `tools/call` já delegam para `FerramentasV2`. |
| `PlanejadorGeminiV2.swift` e `PlanejadorClaudeCode.swift` | Checar `estado.avisoDeLeituraRepetida` (injeta aviso no retorno da ferramenta; nunca quebra a ordem das 5 paradas do Componente 11). |

#### Contrato da ferramenta `editar_secao`
- **Pré-condição:** exige um plano ativo na sessão — seja o último `registrar_plano` (`estado.registros.last`) ou, em sessões de `revisarV2`, um `planoBase` inicializado em `EstadoDaSessaoV2` *(decisão minha: separado de `registros` para não alterar `melhorPlano()` nem a parada 3 `semProgresso`, mas permitindo que `revisarV2` use `editar_secao` já no turno 1)*. Sem plano ativo, recusa com `"ERRO: nenhum plano registrado ainda. Registre o primeiro plano com registrar_plano."`.
- **Argumentos fechados (`Argumentos.ler`):**
  ```json
  {
    "indice": 3,
    "alteracoes": {
      "kick": "x...x...x...x...",
      "fx": ["impacto"],
      "baixo": {"volume": 0.9}
    }
  }
  ```
  - `indice` (`Int`, **1-based** `1...secoes.count`, consistente com `previa_secoes`, `validarPlano`, `lint_musical`, `verificar_plano` e `Partitura`) **ou** `nome` (`String`, aceito só se único no plano; se ambíguo, recusa listando os índices 1-based). Exatamente um dos dois é obrigatório.
  - `alteracoes`: objeto JSON parcial contendo apenas chaves válidas de `SecaoDoPlano` (e campos do formato 2 liberados pelas `flags` do job). `nome`, `compassos` e `fonte` são **recusados** se divergirem da `Partitura` registrada (mesma trava estrutural do `registrar_plano`).
  - **Merge determinístico:** aplica merge raso nos campos da seção (para subobjetos `baixo`, `chops` e `groove`, aplica merge de 1 nível; para listas `fx` e `sintes`, substitui a lista explicitamente).
  - **Validação atômica:** roda `validarPlano` completo no plano resultante; se falhar, **não registra** e devolve os erros exatos mantendo o plano anterior intacto. Se válido, registra um novo `EstadoDaSessaoV2.Registro` (conta nas paradas 2 e 3 e no `melhorPlano` exatamente como `registrar_plano`, sem criar estado paralelo).
- **Retorno em `ResourceDelta` compacto:**
  ```json
  {
    "registrado": true,
    "plano": 2,
    "sha256": "a1b2c3d4e5f6",
    "secao_editada": {"indice": 3, "nome": "drop_1", "campos_alterados": ["kick", "fx", "baixo.volume"]},
    "delta_lint": {
      "resolvidos": ["L-EMPILHAMENTO@3"],
      "novos": [],
      "restantes_fortes": 0,
      "restantes_avisos": 1
    },
    "recibo_partitura": {
      "estrutura_ok": true,
      "naipes_divergentes": [],
      "riscos_pendentes": ["confianca"]
    }
  }
  ```
  O mesmo `delta_lint` (contra o registro anterior) e `recibo_partitura` passam a voltar também no `registrar_plano`.

#### `DetectorDeLeituraSemAvanco` (`ReadBackDetector`)
- Classifica ferramentas em:
  - **Leitura:** `obter_schema_plano`, `carregar_skill`, `inspecionar_analise`, `lint_musical`, `previa_secoes`, `ouvir_previa`.
  - **Mutação / Marco:** `registrar_partitura`, `registrar_plano`, `editar_secao`, `verificar_plano`.
- Guarda um contador `leiturasConsecutivas` e um conjunto de assinaturas `(nome, hash_argumentos)` das leituras desde a última mutação:
  - Se o modelo repetir exatamente a mesma chamada de leitura (mesmos argumentos) sem mutação no meio: recusa barata (sem re-executar motor) dizendo *"Esta leitura idêntica já está no histórico desde o último plano; use o resultado anterior ou avance para registrar/editar o plano."*
  - Se `leiturasConsecutivas >= 5` sem nenhuma mutação: acrescenta campo `"aviso_fluxo"` no retorno orientando o agente a registrar a partitura ou editar o plano antes de estourar `OrcamentoV2.execucoesDeFerramenta`.

#### Orçamento e paradas
- `OrcamentoV2` **não muda** (`chamadasDeModelo = 16`, `execucoesDeFerramenta = 40`).
- A ordem das 5 paradas do Componente 11 **não muda** (`cancelamento` → `verificado` → `semProgresso` → `semChamada` → `orcamentoDeModelo`).

---

### 5.2 Frente B — Motor simbólico de groove, fills e transições (`F-GROOVE-SIMBOLICO`)

#### Registro da flag (D22 / D23)
- **ID:** `F-GROOVE-SIMBOLICO`
- **Sintomas:** `[5]` (*arranjo repetitivo*)
- **Buses alterados:** `["bateria", "baixo", "sintes", "harmonia", "chops", "fx", "vocal", "midi", "master"]` *(decisão minha: lista expandida como na `F-PALETA-2` porque alterar o LUFS de bateria/baixo/sintes reequilibra os ganhos relativos dos demais buses, mantendo a Propriedade 28 sem duplicar buffers estéreo em RAM)*
- **Altera análise:** `false`
- **Estado inicial:** `experimental`
- **Campo do formato 2 liberado:** `"groove"` (opcional por seção em `SecaoDoPlano`)

#### Novo campo opcional em `SecaoDoPlano` (atrás de `F-GROOVE-SIMBOLICO`)
```json
"groove": {
  "variacao": 0.5,
  "fills": "frase",
  "humanizar": 0.4,
  "transicoes_baixo": true
}
```
- `variacao`: `Double` em `[0.0, 1.0]` (padrão `0.5` quando a flag está ligada e o campo omitido). Controla evolução entre a 1ª e a 2ª metade de seções com `>= 8` compassos.
- `fills`: enum `"nenhum" | "sutil" | "frase"` (padrão `"frase"`). Atua nos últimos 2 tempos do compasso 4, 8, 12 e 16 (exceto quando a seção já tem `virada`, `rolo_de_caixa`, `pausa_antes_do_drop`, `breque` ou `parada_de_fita` no último compasso — evita colisão!).
- `humanizar`: `Double` em `[0.0, 1.0]` (padrão `0.35`). Aplica curva de acento métrico + micro-timing limitado (`±6 ms` máximo em hats/perc; **nunca** desloca o `kick` nem o tempo "1" do `baixo`, preservando fase e punch de pista!).
- `transicoes_baixo`: `Bool` (padrão `true`). Quando o compasso seguinte muda de acorde/tônica, insere nota de aproximação diatônica ou cromática (passando pela 5ª ou sensível diatônica) na última semicolcheia/colcheia ativa do compasso.

#### Arquitetura C++20 (`Sources/RemixMotor/render/flags/groove_simbolico.{hpp,cpp}`)
1. **Gerador determinístico:** reutiliza `remix::Pcg64` já existente em `Sources/RemixMotor/comum/pcg64.hpp`, semeado por `fnv1a64(secao.nome, compasso, papel, passo)`. Garantido idêntico em qualquer ordem de threads.
2. **4 transformadores puros** operando sobre a lista de eventos de nota antes do render (`programacao_render.cpp`) e antes da escrita MIDI (`ponte/midi.cpp`):
   - `aplicarFillsDeBateria(...)`: no compasso `c` com `(c + 1) % 4 == 0` e `secao.compassos >= 8`, substitui os passos `12..15` usando **exclusivamente as peças já existentes** em `KitDeBateria` (`kick`, `clap`, `hat`, `perc`) + `caixasDeRolo_` *(decisão minha: sem sintetizar novas peças de bateria na Fase 2, preservando as notas GM `{36, 39, 42, 64, 38}` em `midi/midi.cpp`)*; no kit *house*, sincopação de `hat`/`clap`/`caixasDeRolo_`; no kit *funk*, variação de `perc`/`clap` sem sujar o sub.
   - `aplicarAcentosEMicroTiming(...)`: tabela de pesos métricos por passo (`0..15`, ex.: downbeat `1.0`, offbeat `0.88`, ghost `0.52..0.68`) + jitter determinístico escalado por `humanizar` (`<= 6 ms` só em `hat`, `perc` e arpejos).
   - `aplicarTransicoesDeBaixo(...)`: olha o próximo compasso (`resolverNotaBaixo(..., compasso + 1)`). Se a nota mudar, na última batida do compasso atual (passos 14 ou 15 se ativos, ou inserindo passo 15 em `variacao >= 0.5`), escolhe aproximação diatônica de ±1 ou ±2 semitons na escala ativa dentro da faixa `[Mi1, Ré#2]`.
   - `refinarConducaoDeVozes(...)`: estende `conduzirVozes` de `programacao.cpp`:
     - penaliza notas abaixo de `Fá3` (MIDI 53) quando `baixo` está ativo na seção (evita lama nos médio-graves);
     - na segunda metade de seções `>= 16` compassos com `variacao >= 0.6`, abre opcionalmente uma dobra na oitava superior na voz mais aguda para elevação energética (estilo *Session Player Keyboard*).
3. **Paridade garantida:** sem `F-GROOVE-SIMBOLICO`, nenhum transformador roda; com `F-GROOVE-SIMBOLICO` ligada e `groove` omitido, os defaults moderados atuam automaticamente (permitindo A/B cego direto sobre qualquer plano existente, sem precisar gerar plano novo!).

---

### 5.3 Frente C — Análise harmônica Viterbi (`F-HARMONIA-VITERBI`) e Grade/Downbeat Neural (`F-GRADE-NEURAL`)

Ambas as flags preservam `Analise` v1 bit-a-bit e gravam seus resultados em **`detalhes.json`** (`DetalhesDaAnalise`), seguindo o mesmo padrão já validado por `F-GRADE-LOCAL`, `F-TOM-CONFIANCA` e `F-BAIXO-ROBUSTO` na ABI 6.

#### C1. `F-HARMONIA-VITERBI` (C++20 puro, zero peso externo)
- **Registro da flag:** `id: "F-HARMONIA-VITERBI"`, `sintomas: [2]` (*desafinado*), `buses: ["baixo", "sintes", "chops", "midi", "master"]`, `altera_analise: true`, `estado: experimental`, `campos: []`.
- **Onde calcula (`Sources/RemixMotor/analise/detalhes.cpp` + `analise/viterbi_harmonia.{hpp,cpp}`):**
  1. Em `rm_detalhar_analise`, além dos campos já existentes, calcula `harmonia_viterbi`:
     - **Segmentação em meio-compasso (`HalfBeatSegmenter`):** divide cada compasso `[t0, t1]` em 2 metades (`2 * nCompassos` janelas) sobre o croma CQT já extraído (zero custo de nova FFT!).
     - **Espaço de 25 estados:** 12 maiores (`0..11`), 12 menores (`12..23`) e `24` = sem harmonia (`indefinido`).
     - **Probabilidade de emissão:** similaridade de cosseno normalizada entre o croma da metade do compasso e os perfis de tríade + bônus de `+0.18` quando a nota do baixo (`notas_baixo`) coincide com a tônica ou 3ª/5ª do estado candidato.
     - **Matriz de transição $25 \times 25$ (`TRANSICAO_HARMONICA`):** construída por teoria funcional em espaço logarítmico:
       - auto-transição (manter acorde na 2ª metade do compasso): penalidade `0.0`;
       - mudança no início do compasso para grau diatônico do tom estimado (I, IV, V, vi, ii, iii) ou distância $\le 2$ no círculo de quintas: penalidade baixa (`-0.35` a `-0.65`);
       - mudança no **meio** do compasso: penalidade extra de `-0.85` (só muda de acorde no meio do compasso quando a evidência espectral é realmente forte);
       - salto cromático fora do campo harmônico: penalidade alta (`-1.4`).
     - **Decodificação Viterbi exata ($O(T \cdot 25^2)$):** para uma música de 120 compassos ($T = 240$), são apenas 150.000 operações em float64 (< 0,3 ms!).
     - **Desempate de tom relativo (`tom_viterbi`):** usa a distribuição de acordes decodificados (peso extra no acorde do compasso 1 das seções de maior energia/refrão + último acorde de cadência) para desempatar relativos como `Lá menor (8A)` vs `Dó maior (8B)`.
  2. **Formato em `detalhes.json`:**
     ```json
     "harmonia_viterbi": {
       "tom": {"tonica": 9, "modo": "menor", "confianca": 0.82},
       "acordes_meio_compasso": [{"tonica": 9, "qualidade": "menor"}, ...]
     }
     ```
  3. **Consumo no render, MIDI e inspeção (`render/flags/harmonia_viterbi.cpp` + `Locais.swift`) — decisão do usuário:**
     - **Sem troca silenciosa de `tom` no render:** quando `F-HARMONIA-VITERBI` está ligada e `detalhes.harmonia_viterbi` existe, `resolverNotasCamada` (para camadas com `seguir_original: true`) passa a consultar `acordes_meio_compasso[2 * origem + (passo >= 8 ? 1 : 0)]` (permitindo trocas de acorde no tempo 3!). O `tom` efetivo do render **não** é sobrescrito silenciosamente quando `plano.tom == nil`, evitando transpor ou inverter `graus`, melodias e `chops` que o planejador escreveu para o tom da `Analise` v1.
     - **Precedência no baixo:** `resolverNotaBaixo` continua priorizando `notas_baixo` / `F-BAIXO-ROBUSTO` quando presentes, usando `acordes_meio_compasso` apenas para preencher lacunas (`-1`), preservando composição limpa com `F-BAIXO-ROBUSTO` e `F-TOM-CONFIANCA`.
     - **Visibilidade para o planejador:** `inspecionar_analise(aspecto: "harmonia")` e `inspecionar_analise(aspecto: "confianca")` expõem `tom_viterbi` (e confiança) e os acordes de meio-compasso quando `detalhes.harmonia_viterbi` existe, permitindo ao agente decidir explicitamente preencher `plano.tom` antes de escolher `graus`. Se `detalhes` não trouxer o campo, a flag é ignorada com o aviso padrão da ABI 6.

#### C2. `F-GRADE-NEURAL` (CoreML on-device, Apple Neural Engine)
- **Registro da flag:** `id: "F-GRADE-NEURAL"`, `sintomas: [1]` (*vocal fora do tempo*), `buses: ["vocal", "bateria", "baixo", "sintes", "harmonia", "chops", "fx", "midi", "master"]`, `altera_analise: true`, `estado: experimental`, `campos: []`.
- **Arquitetura de modelo aberto (inspirada no `DownbeatTrackerCondMPS`):**
  - Modelo alvo: arquitetura aberta **Beat This!** (MIT, CPJKU — transformer/TCN multi-head de beat + downbeat, sem HMM pesada) exportada offline com `coremltools` para pacote `.mlmodelc.zip` (~10–15 MB em FP16).
  - **Contrato de tensores:**
    - Entrada: `mel_spec` `Float32 [1, T, 128]` (log-mel 128 bandas, 22.050 Hz, 50 fps, janela deslizante de 30 s com sobreposição de 5 s e média ponderada Hann na zona de sobreposição).
    - Saídas: `beat_logits [1, T]` e `downbeat_logits [1, T]`.
  - **Onde roda (`Sources/RemixCore/Audio/AnalisadorDeGradeCoreML.swift`):**
    - Roda em Swift puro usando `CoreML` (`MLModelConfiguration.computeUnits = .all`) + `Accelerate/vDSP` para o log-mel (100% determinístico e rápido no ANE: < 0,8 s para uma faixa de 4 minutos).
    - Gerenciado pelo `GerenciadorDePesos` (descritor `ModeloDePesos.gradeNeural` com URL, tamanho, SHA-256 obrigatório do `.mlmodelc.zip` e download sob confirmação do usuário em Ajustes).
    - **Alinhamento preservando `nCompassos()` (decisão do usuário):** o pós-processamento determinístico em Swift (peak-picking local + votação circular da fase do tempo "1") produz `deslocamento_tempos` em `{0, 1, 2, 3}` relativo à grade v1 e **re-alinha exatamente `analise.nCompassos() + 1` fronteiras** (`inicios_compasso_s.count == analise.iniciosCompasso.count`), deslocando a fase do tempo "1" e encaixando os inícios locais nos downbeats neurais sem alterar a contagem nem os índices de `secoes`, `acordes`, `notasBaixo` e `BancoDeSilabas`.
  - **Cache, precedência e integração sem mudar a ABI C:**
    - **Cache isolado:** gravado em sidecar próprio `grade-neural-<hash_modelo>.json` (ou chaveado pelo hash do modelo no `CacheDeDetalhes`), de modo que instalar o modelo depois de uma música já analisada não sirva `detalhes.json` obsoleto sem `grade_neural`. O `Pipeline` mescla `grade_neural` no objeto `detalhes` passado em `opcoes_json["detalhes"]`:
      ```json
      "grade_neural": {
        "modelo": "beat-this-small-fp16-v1",
        "inicios_compasso_s": [0.42, 2.42, ...],
        "bpm": 120.0,
        "deslocamento_tempos": 2,
        "confianca_downbeat": 0.91
      }
      ```
    - **Precedência sobre `F-GRADE-LOCAL`:** em `render/flags/grade_neural.cpp` (e `ponte/render.cpp`), quando `F-GRADE-NEURAL` está ligada e `confianca_downbeat >= limiar` (padrão `0.60`, validando `inicios_compasso_s.size() == analise.iniciosCompasso.size()`), ela tem **precedência sobre `F-GRADE-LOCAL`** (que registra aviso de que foi substituída pela grade neural quando ambas estiverem ativas), corrigindo o deslocamento do tempo "1" em funk e reggaeton sem risco de índice fora de faixa. Sem o modelo baixado, a flag entra em `avisos` (*"Flag F-GRADE-NEURAL ignorada: pesos do modelo de grade não instalados."*) e `F-GRADE-LOCAL` assume normalmente se ligada.

---

### 5.4 Frente D — Roteamento semântico e modo offline assistido via `FoundationModels`

Aproveita o fato de o `Package.swift` já exigir `.macOS("27.0")` (Apple Silicon), onde o framework `FoundationModels` é nativo do SO, zero-dependência e custo zero de API.

#### Peças novas (`Sources/RemixCore/Planejamento/Roteamento/`)
1. **Contrato de roteamento (`RoteadorDePedido.swift`):**
   ```swift
   public struct RotaDoPedido: Codable, Sendable, Equatable {
       public let estilo: EstiloDeRemix?          // um dos 6 estilos, ou nil ("livre")
       public let confianca: Double               // 0.0 .. 1.0
       public let bpmSugerido: Double?
       public let intensidadeVocal: String        // "protagonista" | "equilibrada" | "chops"
       public let clima: String                   // resumo curto em pt-BR para a Partitura
       public let flagsSugeridas: [FlagDoMotor.ID]
       public let origem: String                  // "foundation_models" | "regras"
   }

   public protocol RoteadorDePedido: Sendable {
       func rotear(pedido: String, chipSelecionado: EstiloDeRemix?, analise: Analise, flagsDisponiveis: [FlagDoMotor]) async -> RotaDoPedido
   }
   ```
2. **`RoteadorPorRegras` (determinístico, sempre disponível):**
   - Se o usuário clicou em um chip de estilo, respeita o chip com `confianca = 1.0`.
   - Caso contrário, classifica por dicionário de palavras-chave/sinônimos dos 6 estilos (`brazilian_bass`, `funk`, `piano_house`, `big_room`, `house`, `garage`) ou retorna `estilo = nil` ("livre").
3. **`RoteadorFoundationModels` (`#if canImport(FoundationModels)`):**
   - Verifica `SystemLanguageModel.default.availability` antes de chamar. Se indisponível (Apple Intelligence desligada, modelo baixando, erro de sessão ou timeout de 3 s), cai silenciosamente no `RoteadorPorRegras` e registra `origem = "regras"` no Diagnóstico.
   - Usa `@Generable` (guided generation estruturada do `FoundationModels`) com enum fechado para `estilo`, `intensidadeVocal` e `flagsSugeridas` — **zero parsing frágil de JSON**.
   - **Como alimenta o agente (Fase 3a da tarefa 46):** quando `confianca >= 0.75` e `estilo != nil`, o `PlanejadorAgentico` injeta a skill do gênero inteiro na instrução de sistema (economizando 1 chamada de `carregar_skill` e guiando a `Partitura` logo no turno 1) e registra a rota no `sessao-llm.jsonl`.
4. **Ferramenta `propor_naipe` + Modo offline assistido (`PlanejadorLocalFoundationModels`) — decisão do usuário:**
   - **Helper compartilhado e ferramenta MCP (`ProvedorDeNaipe.swift` + `FerramentasV2`):** implementa `propor_naipe(estilo, naipe, secao_tipo, energia)` de forma determinística (reutilizando as receitas musicais dos 6 estilos sem alterar `Regras.swift`), exposta como **10ª ferramenta** no `FerramentasV2` e `ServidorMCPLocal` (fechando a Fase 3a da Tarefa 46!).
   - **`PlanejadorLocalFoundationModels` (opt-in nos Ajustes, nova `TipoDePlanejador.localOnDevice`):** quando selecionado pelo usuário (sem alterar `.automatico` nem o baseline `Regras.swift` até aprovação no A/B), usa `FoundationModels` (`@Generable`) para criar uma **`Partitura`** adaptada ao pedido livre e um novo montador determinístico (`MontadorPorPartitura`) que preenche cada seção/naipe da `Partitura` consultando `ProvedorDeNaipe` + `validarPlano` — entregando um produtor local 100% offline com `OrigemDoPlano.localOnDevice` própria.
   - **`flagsSugeridas` estritamente consultivo:** a `RotaDoPedido` registra `flagsSugeridas` no Diagnóstico e no prompt do agente, mas **nunca** liga automaticamente flags `.experimental` em `OpcoesDoJob.flags` (preservando D22 e o isolamento do A/B).

---

### 5.5 Frente E — Separação CoreML (ANE), Buses/Envios (`F-BUSES-MIX`) e Saturação Neural BNNS Graph (`F-SAT-NEURAL`)

#### E1. `SeparadorCoreML` (`Sources/RemixCore/Audio/SeparadorCoreML.swift`)
Implementa `public protocol Separador: Sendable` já existente em `Separador.swift`, **sem alterar uma linha da ABI C nem do `demucs.cpp`**:
- **Modelo fechado (decisão do usuário): `HTDemucs` 4-stems em CoreML FP16 (`identificador = "htdemucs-coreml"`).**
  - Produz exatamente os mesmos 4 stems (`drums.wav`, `bass.wav`, `other.wav`, `vocals.wav`) em float32 a 44.100 Hz — drop-in completo que preserva `bateria_original: true` em `Validacao.swift` e toda a precisão de `F-GRADE-LOCAL` e `F-BAIXO-ROBUSTO` em `analise/detalhes.cpp`.
- **Cache isolado:** grava em `~/Library/Caches/RemixStudio/stems/htdemucs-coreml/<chave>/` usando o mesmo esquema de pasta temporária + rename atômico do `SeparadorNativo` (não invalida nem colide com o cache do `htdemucs-cpp`).
- **Segurança de memória e geometria (lições diretas do `MAMLStemSplitter`):**
  - `memoriaNecessariaBytes`: orçamento declarado de `450_000_000` bytes (~450 MB) para HTDemucs FP16. Antes de carregar o `MLModel`, confere a memória disponível no macOS via `vm_statistics64` (páginas livres + inativas + purgeable) e teto de `80%` de `ProcessInfo.processInfo.physicalMemory` (mesma linha do `Renderizador::conferirMemoria` em `renderizador.cpp`; `os_proc_available_memory` é indisponível no macOS); se insuficiente, retorna erro acionável sugerindo fallback para `htdemucs-cpp`.
  - **Cache e A/B:** estender `Caches.swift` e `Pipeline.swift` para respeitar o `identificador` do separador selecionado no cache (sem devolver stems antigos do `htdemucs-cpp` quando o usuário escolher `htdemucs-coreml`), e adicionar `separador` opcional em `PedidoDeVersoesAB` / `PreparoAB` para o A/B cego da Parada 4.
  - `geometriaDeBloco(taxaEntrada:taxaModelo:blocoModelo:hopModelo:)`: calcula `inBlock`, `inHop`, `outBlock`, `outHop` e faz overlap-add com janela Hann quadrática + reamostragem via `motor.converter` (`soxr HQ`) se o mix não estiver a 44.100 Hz.
  - **Execução:** `MLModelConfiguration` com `computeUnits = .all` (ANE + GPU), progresso por bloco via `Progresso` e cancelamento cooperativo (`Task.checkCancellation()` a cada bloco).
  - **Extensão futura já prevista:** um 2º estágio opcional (pós-Fase 4) rodando *BS-RoFormer* para refinar apenas `vocals.wav` ou um *Drum Splitter* sobre `drums.wav` (`drums_kick/snare/hat/other.wav`), preservando sempre os 4 stems base.

#### E2. Roteamento por Buses e Envios Compartilhados (`F-BUSES-MIX`)
Materializa a leitura **5.4(b)** da spec `2026-12-08` de forma limpa, atrás de flag própria:
- **Registro da flag:** `id: "F-BUSES-MIX"`, `sintomas: [3, 6]` (*grave embolado*, *voz sumida na mixagem*), `buses: ["bateria", "baixo", "sintes", "harmonia", "chops", "vocal", "fx", "master"]`, `altera_analise: false`, `estado: experimental`, `campos: ["mix"]`.
- **Campo opcional no nível raiz do `Plano` (`plano.mix`, via `CampoDoFormato2` com `escopo: .plano`):**
  ```json
  "mix": {
    "envio_sala": {"tamanho": 0.45, "corte_grave_hz": 220},
    "envio_eco": {"divisao": "3/8", "feedback": 0.35, "corte_grave_hz": 300},
    "buses": {
      "vocal": {"envio_sala": 0.25, "envio_eco": 0.15, "brilho_db": 1.5},
      "sintes": {"envio_sala": 0.30, "envio_eco": 0.20, "sidechain": 0.65},
      "baixo": {"corte_sub_hz": 30, "mono_abaixo_hz": 120},
      "bateria": {"cola_db": 2.0}
    }
  }
  ```
- **Implementação em `Sources/RemixMotor/render/flags/buses_mix.{hpp,cpp}`:**
  - **Novos blocos DSP em `Sources/RemixMotor/efeitos/`:** acrescentar biquad *high-shelf* (`brilho_db`), *M/S low-end mono-maker* (`mono_abaixo_hz`) e *makeup gain* no `efeitos::Compressor` (`cola_db`), combinados com `reverb.cpp`, `simples.cpp` e `cadeia.cpp`.
  - **Defaults quando `plano.mix` é omitido** *(decisão minha)*: aplica o preset conservador acima automaticamente quando `F-BUSES-MIX` está ligada, permitindo A/B cego sobre planos existentes sem cair no bloqueio `trechosIguais` do `PreparoAB`.
  - **Composição com o motor existente *(decisões minhas)*:** (a) ganhos individuais por instrumento de sinte continuam antes da soma no bus `"sintes"`; (b) o reverb/eco embutido de `tratarVocal` e `tratarChops` é desligado sob `F-BUSES-MIX` para evitar duplo reverb; (c) os retornos dos auxiliares (`aux_sala`, `aux_eco`, ambos com passa-alta `corte_grave_hz`) são computados separadamente para voz e música (somando o retorno da voz no bus `"vocal"` e o da música no bus `"fx"`), preservando o mesmo conjunto de chaves de `buses` da Propriedade 28 (`IsolamentoDasFlagsTests`) sem contaminar `somaBase` nem `V-SMR-DA-VOZ`; (d) em `breque`, as caudas dos envios soam naturalmente; em `parada_de_fita`, a parada atua também sobre o retorno auxiliar da música.

#### E3. Saturação / Coloração Neural via `Accelerate BNNS Graph` (`F-SAT-NEURAL`)
Aplica a técnica de inferência lock-free do `Mil2BNNSModel` usando exclusivamente a API pública `BNNSGraph` do `Accelerate.framework` (já linkado em `RemixMotor` no `Package.swift` — zero dependência externa e zero conflito de licença GPL):
- **Registro da flag:** `id: "F-SAT-NEURAL"`, `sintomas: [3, 6]` (*grave embolado/sem corpo*, *cola/calor de estúdio*), `buses: ["bateria", "baixo", "master"]`, `altera_analise: false`, `estado: experimental`, `campos: ["saturacao"]`.
- **Campo opcional no nível raiz do `Plano` (`plano.saturacao`, irmão independente de `plano.mix`):** *(decisão minha: separado de `plano.mix` para permitir A/B independente de `F-BUSES-MIX`, com default `{perfil: "fita", drive: 0.35, buses: ["bateria", "master"]}` quando omitido).*
  ```json
  "saturacao": {
    "perfil": "fita",
    "drive": 0.45,
    "buses": ["bateria", "master"]
  }
  ```
  - `perfil`: enum fechado `"calor" | "fita" | "clube"` (3 modelos TCN/WaveNet causais leves em licença **MIT**, < 500 KB cada, 44.100 Hz, entrada `audio [1, 1, 2048]` + `drive [1, 1, 1]` e saída `[1, 1, 2048]`).
  - `drive`: `Double` em `[0.0, 1.0]`.
- **Pipeline próprio de treinamento e conversão (decisão do usuário — `tools/treino-bnns/`, fora do build SwiftPM):**
  - Como não existem upstream 3 modelos TCN causais prontos em 44,1 kHz com entrada `drive` e licença MIT/Apache-2.0, a Fase 5 inclui um mini-pipeline reprodutível em Python (PyTorch + `coremltools`, sob licença MIT):
    1. **Dataset sintético + musical livre:** gera pares `(limpo, processado, drive)` em 44,1 kHz passando ruído colorido, transientes percussivos, senoides varridas e material musical livre de direitos por 3 cadeias analógicas de referência oversampled 8× (`calor` = triodo assimétrico + transformador de entrada; `fita` = histerese + compressão suave de agudos + bump de graves; `clube` = soft-clipper paralelo multibanda + cola de bus).
    2. **Arquitetura TCN causal leve:** 8–10 blocos residuais dilatados (dilatações `1, 2, 4, ..., 256`, campo receptivo `RF <= 512` amostras ≈ 11,6 ms, condicionamento FiLM pelo escalar `drive`), otimizada com loss híbrida ESR + multi-resolution STFT.
    3. **Exportação e empacotamento:** `coremltools` exporta cada perfil para `.mlpackage` → compilado com `xcrun coremlcompiler compile` → empacotado em `sat-bnns-v1.mlmodelc.zip` com SHA-256 registrado no `GerenciadorDePesos`.
- **Motor C++20 (`Sources/RemixMotor/efeitos/saturacao_bnns.{hpp,cpp}`):**
  1. Compila o `.mlmodelc` uma única vez por job/perfil via `BNNSGraphCompileFromFile(caminho_mlmodelc, NULL, options)` -> `bnns_graph_t`.
  2. Cria o contexto `BNNSGraphContextMake(graph)` e pré-aloca um único workspace (`BNNSGraphContextGetWorkspaceSize`) + buffers de entrada/saída (`2048` float32 por canal) **antes** do loop de processamento.
  3. **Continuidade sem cliques entre blocos:** processa cada canal estéreo com **overlap-save por bloco** (`hop = 2048 - RF`, onde `RF` é o campo receptivo causal do modelo, mantendo `RF` amostras de histórico da entrada em cada avanço — ou tensores de estado explícitos caso o modelo escolhido seja stateful), eliminando qualquer descontinuidade nas fronteiras de 2048 amostras, e aplica **pré/pós compensação de ganho RMS** para que a saturação nunca engane o A/B apenas ficando mais alta.
  4. **Composição e testes:** em `kit == .funk` com `F-GRAVE-SAT-MULTIBANDA` também ativa, `F-SAT-NEURAL` substitui a saturação em `bateria`/`baixo`/`master` (evitando dupla distorção); `Tests/Referencias/` embarca um modelo `.mlmodelc` sintético minúsculo (< 4 KB, função `tanh` exata) para `IsolamentoDasFlagsTests.todasJuntas()` passar offline sem depender de downloads externos. Sem pesos instalados em produção, a flag é ignorada com aviso claro (*"Flag F-SAT-NEURAL ignorada: pesos de saturação neural não instalados."*).

---

## 6. Estratégia de testes e portões de qualidade

Todos os testes seguem o ciclo vermelho → verde, com mutantes temporários nas travas e execução da suíte completa ao fim de cada frente:

| Frente | Suíte / Testes novos | Invariantes verificados |
|---|---|---|
| **A** | `EditarSecaoTests`, `DetectorDeLeituraTests`, `FerramentasV2Tests`, `LoopV2Tests`, `LoopClaudeCodeTests` (`PropertyBased`) | `editar_secao` sem plano recusa; patch inválido não altera `registros`; estrutura divergente da `Partitura` recusa; `delta_lint` bate com o diff exato entre registros; leitura idêntica consecutiva é recusada sem rodar motor; Propriedade 32 (`dentroDosLimites`) e ordem das 5 paradas mantidas. |
| **B** | `GrooveSimbolicoTests` (C++ / `RemixMotorTests`) | Sem `F-GROOVE-SIMBOLICO`, todas as fixtures atuais saem bit-a-bit idênticas; com a flag ligada, duas execuções geram exatamente os mesmos bits (determinismo `PCG64`); kick nunca sofre micro-timing; fills não colidem com `virada`/`parada_de_fita`/`breque`; `rm_exportar_midi` reflete fills e approach notes; buses alterados respeitam exatamente os declarados no catálogo. |
| **C** | `HarmoniaViterbiTests` (`RemixMotorTests`), `GradeNeuralTests` (`RemixCoreTests`) | Viterbi reduz transições espúrias em fixtures sintéticas com ruído de croma e desempata relativo maior/menor; sem `F-HARMONIA-VITERBI` / `F-GRADE-NEURAL`, `Analise` v1 e renders sem flags não mudam 1 bit; sem modelo CoreML instalado, `F-GRADE-NEURAL` degrada com aviso e sem crash. |
| **D** | `RoteadorDePedidoTests` (`RemixCoreTests`) | Chip explícito sempre vence com `confianca = 1.0`; mock de `FoundationModels` indisponível cai em `RoteadorPorRegras` sem erro; saída `@Generable` só aceita estilos e flags do catálogo; modo offline grava `OrigemDoPlano.localOnDevice` sem tocar no baseline `Regras`. |
| **E** | `SeparadorCoreMLTests`, `BusesMixTests`, `SaturacaoBNNSTests`, `IsolamentoDasFlagsTests` | `SeparadorCoreML` respeita checagem de RAM macOS (`vm_statistics64` / `physicalMemory`), recusa pacotes sem SHA-256, grava atomicamente em `stems/<id>/<chave>/` e cancela limpo; `F-BUSES-MIX` mantém sub limpo nos envios e o mesmo conjunto de chaves de `buses` (Propriedade 28); `F-SAT-NEURAL` roda overlap-save sem clique e sem alocação por bloco, compensa ganho RMS, passa em `todasJuntas()` com fixture sintética local e degrada com aviso sem pesos. |

---

## 7. Sequenciamento em fases e paradas de validação

As 5 frentes foram ordenadas para entregar ganho rápido onde o esforço é menor e isolar cada validação auditiva no A/B cego:

1. **Fase 1 — Frente A (`editar_secao` + `ResourceDelta` + `DetectorDeLeituraSemAvanco` + Recibo de Partitura)**
   - *Pré-requisito:* fechar a parada `45.8` (`ClaudeCodeRealTests`) e a Fase 1 da Tarefa 46 (`Partitura`).
   - *Parada 1:* sessão real autorizada (Gemini v2 e/ou Claude) medindo redução de tokens/turnos, zero regressão entre revisões e aderência Partitura × Plano.
2. **Fase 2 — Frente B (`F-GROOVE-SIMBOLICO`) + Frente C1 (`F-HARMONIA-VITERBI`)**
   - *Zero peso externo, C++20 puro, ABI 6 intacta.*
   - *Parada 2:* dois ensaios A/B cegos independentes pelo ouvido (um só para `F-GROOVE-SIMBOLICO`, outro só para `F-HARMONIA-VITERBI` em faixas com ambiguidade harmônica).
3. **Fase 3 — Frente D (`RoteadorDePedido` com `FoundationModels` + modo offline assistido)**
   - Fecha e eleva a Fase 3a da Tarefa 46 usando o macOS 27 já exigido pelo app.
   - *Parada 3:* bateria de 20 pedidos livres reais de DJ comparando precisão de roteamento `FoundationModels` vs `RoteadorPorRegras`.
4. **Fase 4 — Frente C2 (`F-GRADE-NEURAL` CoreML) + Frente E1 (`SeparadorCoreML` HTDemucs 4-stems FP16 no ANE)**
   - Evolui o `GerenciadorDePesos` para catálogo multi-artefato (`.bin` + `.mlmodelc.zip` verificados por SHA-256) e introduz *Beat This!* (alinhamento preservando `nCompassos()`) + *HTDemucs* 4-stems FP16 no ANE, além de `separador` por lado no `PreparoAB`.
   - *Parada 4:* benchmark de tempo/memória no Apple Silicon + A/B cego em faixas de funk/reggaeton (alinhamento do tempo "1") e comparação `htdemucs-cpp` vs `htdemucs-coreml`.
5. **Fase 5 — Frente E2 (`F-BUSES-MIX`) + Frente E3 (`F-SAT-NEURAL` via `Accelerate BNNS Graph` + `tools/treino-bnns/`)**
   - Fecha a leitura 5.4(b) da Tarefa 46, treina/empacota os 3 modelos TCN causais MIT (`calor`, `fita`, `clube`) e integra a inferência overlap-save no `RemixMotor` em `bateria`, `baixo` e `master`.
   - *Parada 5:* A/B cego com compensação de loudness (`LUFS` igualado) validando ganho real de clareza vocal e cola de estúdio.

---

## 8. O que fica com quem constrói

- Os coeficientes exatos da matriz de transição $25 \times 25$ de `viterbi_harmonia.cpp` e os valores iniciais de curva de acento/velocity do `groove_simbolico.cpp` (calibrados por testes sintéticos e afinados pelo ouvido na Parada 2).
- A escolha do script de conversão offline (`coremltools`) para gerar os artefatos `.mlmodelc` abertos da Frente C2, E1 e E3 e publicar seus hashes SHA-256 no `GerenciadorDePesos`.
- A UI exata nos Ajustes para escolher o separador (`htdemucs-cpp` vs `CoreML ANE`) e mostrar o estado dos pesos opcionais, seguindo o `DESIGN.md` e o vocabulário não-técnico do `PRODUCT.md`.
- O texto exato das mensagens de recusa do `editar_secao` e do `DetectorDeLeituraSemAvanco`, seguindo o tom de `Locais.swift`.

---

## 9. Decisões fechadas (suas + minhas para conferir)

### Decisões confirmadas pelo usuário (09/12/2026)
1. **Frente E1 (`SeparadorCoreML`):** `HTDemucs` 4-stems em CoreML FP16 (drop-in completo no cache, `bateria_original` e análise de bateria/baixo).
2. **Frente E3 (`F-SAT-NEURAL`):** montar pipeline próprio em PyTorch + `coremltools` (`tools/treino-bnns/`, MIT) para treinar 3 modelos TCN causais (`calor`, `fita`, `clube`) e rodar via `Accelerate BNNS Graph` com overlap-save.
3. **Frente C2 (`F-GRADE-NEURAL`):** preservar `nCompassos()` da Análise v1 (corrigindo fase do tempo "1" em `{0,1,2,3}` e encaixando inícios compatíveis com `secoes`/`chops`/`acordes`, com precedência sobre `F-GRADE-LOCAL`).
4. **Frente C1 (`F-HARMONIA-VITERBI`):** aplicar `acordes_meio_compasso` nas camadas `seguir_original: true` e expor `tom_viterbi` + acordes em `inspecionar_analise` (sem trocar `tom` silenciosamente no render quando `plano.tom == nil`, preservando `F-BAIXO-ROBUSTO`).
5. **Frente D (`FoundationModels`) + Tarefa 46 Fase 3a:** `RoteadorDePedido` on-device + `propor_naipe` como ferramenta MCP (total 10 ferramentas) + `PlanejadorLocalFoundationModels` opt-in nos Ajustes (sem alterar `.automatico` nem `Regras.swift`).

### Decisões minhas (para conferir na leitura)
1. **Manter o plano JSON declarativo + `editar_secao`** em vez de sandbox `JavaScriptCore` — preserva determinismo, `swift-property-based` e compatibilidade com Gemini v2 e Claude Code.
2. **Manter a ABI C em `rm_versao_abi = 6`** usando `detalhes.json` e `opcoes_json` (preservando paridade bit-a-bit das fixtures existentes).
3. **`editar_secao` com índice 1-based e `planoBase` no `revisarV2`** (alinhado ao resto do codebase, sem alterar `melhorPlano()` nem `semProgresso`).
4. **`F-GROOVE-SIMBOLICO` reutilizando `remix::Pcg64` e as 4 peças atuais do `KitDeBateria` + `caixasDeRolo_`**, declarando todos os buses afetados pelo reequilíbrio de `ganhoRelativo` (como na `F-PALETA-2`).
5. **Formato 2 e composição DSP:** `plano.saturacao` na raiz (irmão independente de `plano.mix`), defaults conservadores quando omitidos para permitir A/B sobre planos existentes, retornos de `aux_sala`/`aux_eco` separados por papel (voz -> `"vocal"`, música -> `"fx"`, preservando Propriedade 28 e `V-SMR-DA-VOZ`), `F-SAT-NEURAL` substituindo `F-GRAVE-SAT-MULTIBANDA` em `kit == .funk` quando ambas ativas, e fixture sintética `.mlmodelc` local (< 4 KB) em `Tests/Referencias/` para `IsolamentoDasFlagsTests.todasJuntas()`.
6. **Pré-checagem de memória macOS no `SeparadorCoreML` via `vm_statistics64` + `physicalMemory`** (substituindo `os_proc_available_memory`, indisponível no macOS) e `RotaDoPedido.flagsSugeridas` estritamente consultivo.
7. **Busca semântica (`CLAP` + `USearch`) fora deste ciclo**, pois hoje o motor sintetiza instrumentos/kits determinísticos em vez de navegar bibliotecas grandes de samples.

### Decisões da construção da 47.1 (minhas, para conferir)
A seção 5.2 deixou alguns pontos para quem constrói. Eles ficaram assim:

1. **Onde o fill toca.** A seção 5.2 fala em "últimos 2 tempos" e em "passos 12..15". Ficaram os dois:
   - um tempo (passos 12 a 15) no fill curto: compassos 4 e 12 com `frase`, e 8 e 16 com `sutil`;
   - dois tempos (passos 8 a 15) no fill longo: compassos múltiplos de 8 com `frase`.

   Só há fill em seções de 8 compassos ou mais.
2. **Os moldes de fill por kit.** O molde de cada compasso sai do PCG64, pelo nome da seção e pelo compasso.
   - No house, há três moldes curtos e dois longos, só com as peças que existem:
     - a caixa do rolo crescendo;
     - a caixa nos passos 13 e 15, com o clap fantasma no 14;
     - o hat no 13 e no 15, com a caixa no 14 e no 15.
   - No funk, os mesmos desenhos usam o perc no lugar da caixa, com claps fantasmas. A caixa nunca entra.
   - No render, a caixa do fill tem o ganho da caixa do rolo (0,5). No MIDI, é a nota 38, a mesma do rolo.
3. **O que o fill tira do lugar.**
   - O hat do padrão sai do trecho do fill.
   - O perc do padrão sai só quando o fill usa o perc.
   - O kick e o clap do padrão ficam.
   - O clap fantasma do fill só entra onde o clap do padrão não toca.
4. **Quando não há fill.**
   - No último compasso com `virada`, `rolo_de_caixa`, `pausa_antes_do_drop`, `parada_de_fita` ou `breque`. O `breque` só conta quando a F-BREQUE-COM-CAUDA também está ligada, porque sem ela o motor ignora o campo.
   - Em nenhum compasso de uma seção com `rolo_de_caixa`. A seção 5.2 só falava do último compasso, mas o rolo já toca a caixa na seção inteira.
5. **A variação.**
   - São hats fantasmas ('o', ganho 0,6) nas semicolcheias ímpares vazias, só na segunda metade das seções de 8 compassos ou mais, e só antes do fill.
   - Um mesmo conjunto vale para a metade inteira, sorteado pela seção e pelo passo, cada passo com chance `0,5 × variacao`.
   - Só entram onde o hat do compasso toca ao menos duas vezes. Uma seção sem hat continua sem hat.
6. **Os acentos e o micro-timing.**
   - Valem só no hat, no perc e nos fantasmas.
   - O peso de cada passo:
     - passos múltiplos de 4: 1,0;
     - passos pares: 0,88;
     - passos ímpares: 0,52 a 0,68, sorteado.
   - O ganho fica `1 − humanizar × (1 − peso)`.
   - O desvio fica `humanizar × 6 ms × (2v − 1)`, com `v` sorteado por golpe.
   - O kick, o clap e os golpes do fill ficam na grade.
   - O micro-timing dos arpejos fica na 47.2, com os sintes.
7. **A semente.** É o FNV-1a de 64 bits do nome da seção, de um byte 0, do compasso (4 bytes little-endian), do papel, de outro byte 0 e do passo. Duas seções com o mesmo nome têm o mesmo groove. Isso é de propósito: é a mesma seção repetida.
8. **O baixo.**
   - A nota seguinte é a do próximo compasso da mesma seção, já resolvida pelo render: a mesma lista de notas por compasso, com a F-BAIXO-ROBUSTO e a escala da F-TOM-CONFIANCA quando ligadas. O último compasso da seção não olha a seção seguinte.
   - A aproximação é a primeira destas que for da escala, diferente da nota atual e dentro de Mi1 a Ré#2: alvo − 1, alvo − 2, alvo + 1, alvo + 2. Se nenhuma servir, entra o cromatismo de ±1. Se ainda assim nada servir, fica o alvo.
   - A aproximação troca a última batida do compasso quando ela cai no passo 14 ou 15 e não é a primeira batida do compasso.
   - Fora disso, com `variacao` de 0,5 ou mais, entra uma batida nova 'o' no passo 15.
   - O tempo 1 nunca muda, nem de nota nem de lugar.
9. **A mesma conta no render e no MIDI.**
   - O render e o MIDI chamam as mesmas funções puras.
   - O micro-timing chega ao MIDI em ticks, no andamento do plano.
   - As primitivas de diagnóstico `groove_bateria` e `groove_baixo` expõem essas funções aos testes.

### Decisões da construção da 47.2 (minhas, para conferir)
1. **O piso da condução de vozes.**
   - O "penaliza notas abaixo de Fá3" virou um custo de 6 semitons. Uma candidata abaixo de Fá3 (53) só fica se estiver mais de 6 semitons mais perto da média do acorde anterior do que a da oitava de cima. Assim, a oitava que o plano pediu ainda manda quando a diferença é grande.
   - Vale só onde a condução já roda: camadas de acordes com acorde anterior e voicing que não é o `5`. O primeiro acorde de cada camada não muda.
   - "O baixo ativo na seção" quer dizer que o padrão do baixo tem alguma batida.
   - Sem a flag, ou sem baixo, a condução é a de sempre, bit a bit.
2. **A dobra na oitava de cima.**
   - O "opcionalmente" do design ficou assim: a dobra entra sempre que as condições valem (segunda metade das seções de 16 compassos ou mais, com `variacao` de 0,6 ou mais).
   - Só nas camadas de acordes. O lead e o acid ficam de fora, porque tocam só a mais aguda, e a dobra trocaria a nota deles.
   - A nota dobrada não entra no acorde anterior da condução, para não puxar o acorde seguinte para cima.
   - O teto é Mi6 (88), uma oitava acima do topo do centro da oitava 0.
3. **O micro-timing dos arpejos.**
   - Só o começo do toque sai da grade. A duração fica a da grade, no render e no MIDI, e o cache de notas do render continua valendo.
   - A semente leva o índice da camada (`arpejo0`, `arpejo1`…), para dois arpejos da mesma seção não andarem juntos.
   - Os acordes e a melodia ficam na grade.
   - No MIDI, um toque que cairia em cima da pausa ou depois dela fica de fora, como antes.

### Decisões da construção da 47.3 (minhas, para conferir)
1. **O croma.**
   - É o `chroma_cqt` padrão do sinal do tom dos detalhes (o harmônico da harmonia mais o da base). Os detalhes o calculam uma vez, e o tom e a harmonia de Viterbi leem o mesmo. Não há CQT nova, e o tom dos detalhes sai bit a bit igual.
   - O meio do compasso é o ponto médio, em tempo, entre dois inícios.
2. **A emissão.**
   - É a similaridade de cosseno com as mesmas tríades dos acordes da análise v1 (a tônica com 1,2).
   - Somam-se 0,18 quando o baixo do compasso é a tônica, a terça ou a quinta do estado.
   - O resultado é multiplicado por 5. Com essa escala, trocar no meio do compasso pede pelo menos 0,17 de vantagem naquela metade.
   - Abaixo do limiar de energia dos acordes da v1 (0,1 do percentil 85), a metade é forçada ao estado sem harmonia. Acima dele, esse estado é impossível.
3. **As transições.**
   - O campo harmônico são as seis tríades do maior relativo. No modo menor, entra também a dominante maior.
   - Para o campo: −0,35.
   - Fora dele, com a tônica do destino a até 2 quintas da tônica de onde sai: −0,65.
   - O resto: −1,4.
   - A troca no meio do compasso custa −0,85 a mais.
   - Entrar e sair do silêncio é de graça, porque a emissão já decide.
   - No empate, o Viterbi fica com o estado de menor índice.
4. **O desempate do tom.**
   - Só entre o tom da análise v1 e o relativo dele.
   - Cada metade de compasso com a tríade de tônica pesa 1.
   - As duas metades do primeiro compasso das seções de energia máxima pesam 2 a mais.
   - O último acorde com harmonia pesa 2 a mais.
   - A confiança é a parte do vencedor na soma das duas tônicas.
   - Sem nenhuma das duas, ou empatadas, fica o tom da análise com 0,5.
5. **O JSON.**
   - Os acordes saem como objetos `{"tonica", "qualidade"}`, como no design, e não como os pares da v1.
   - Sem harmonia, a tônica é −1 e a qualidade é `""`, o mesmo que a v1 usa para o acorde indefinido.
