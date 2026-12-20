# Banco de Timbres Híbrido para o RemixStudio (Design)

**Data:** 2026-12-15
**Status:** Aprovado
**Escopo:** Projeto — `RemixCore` (Swift) + `RemixMotor` (C++20, ABI 7 → ABI 8) + Preferências do `RemixStudio`

---

## 1. Intenção e porquê

Hoje todos os instrumentos programados do RemixStudio — kits de bateria (`house`, `funk`, `rock`), baixos (`padrao`, `808`, `slap`, `reese`, `baixo_eletrico`) e camadas melódicas (`supersaw`, `pluck`, `piano`, `orgao`, `pad`, `stab`, `lead`, `acid`, `sino`, `guitarra`) — são sintetizados por DSP puro em C++20 (`Sources/RemixMotor/sintese/`). Embora determinístico e leve, isso limita o realismo de timbres acústicos e de estúdio (especialmente bateria, piano, órgão, guitarra, baixo elétrico e pads).

O objetivo é **elevar a qualidade sonora desses timbres por baixo dos panos**, sem exigir que o usuário configure plugins manualmente e sem alterar o contrato do `plano.json` nem os prompts do LLM. A arquitetura é **híbrida e distribuível**:

1. Se o usuário já tiver a biblioteca do **Logic Pro** instalada no Mac (`~/Music/Logic Pro Library.bundle` ou `/Library/Application Support/Logic`), o app aproveita localmente os samples (`.caf`/`.aif`) e instrumentos Sampler (`.exs`) disponíveis, sem copiar nem redistribuir nenhum arquivo da Apple.
2. Para timbres não encontrados no Logic — ou em Macs sem Logic Pro instalado — o app usa um **banco livre distribuível** (`.sf2` + one-shots `.wav` sob licença CC0/MIT).
3. Como último recurso (ou quando o usuário escolher o modo sintético), o motor cai transparentemente para a **síntese C++20 atual**.

---

## 2. Objetivos, não-objetivos e anti-objetivos

### Objetivos
- Melhorar automaticamente os timbres existentes do `RemixStudio` (bateria + baixos + camadas melódicas) mantendo o mesmo `plano.json` (Formato 2).
- Preservar integralmente o pipeline do `RemixMotor`: micro-timing (`F-GROOVE-SIMBOLICO`), harmonia Viterbi, afinação de referência (`F-AFINACAO-REFERENCIA`), cadeia de efeitos (`tratarSintes`, `F-FX-SEM-SUB`, `sidechain`, reverb FDN), masterização, Dolby Atmos e verificador.
- Funcionar 100% offline-first no macOS Apple Silicon, com fallback automático e zero configuração obrigatória.
- Manter 100% de retrocompatibilidade bit-a-bit nos testes de fidelidade existentes do `RemixMotor`.

### Não-objetivos
- Não criar um navegador visual de milhares de patches com tags estilo Logic Pro (o objetivo é upgrade transparente da paleta existente).
- Não executar `.patch` / `#Root.cst` sintetizados do Logic (ex.: *Vintage Clav*, *Alchemy*, *Retro Synth*), pois dependem de frameworks privados do app Logic Pro e não são Audio Units públicos.
- Não hospedar plugins AUv3 de terceiros nesta entrega.
- Não alterar o schema do `plano.json` nem o comportamento dos planejadores por LLM/regras.

### Anti-objetivos (o que faria o projeto falhar)
- **Redistribuir ativos da Apple:** nenhum arquivo `.caf`, `.aif`, `.exs`, `.SDIR` ou `.patch` do Logic pode ser copiado para o repositório ou empacotado no `.app`.
- **Quebrar o verificador ou a mixagem:** timbres sampleados com ganho descalibrado (muito altos, estourando headroom, ou baixos demais) ou com latência deslocando a grade.
- **Falha fatal por biblioteca incompleta:** se um `.exs` falhar ao carregar, estiver faltando um sample ou o usuário mover a pasta do Logic, o render nunca deve falhar — deve registrar um aviso e cair para o próximo nível de fallback.

---

## 3. Restrições técnicas e legais

- **Licença Apple (Logic Pro SLA):** permite que o usuário utilize os sons do Logic em suas próprias composições/remixes, mas proíbe redistribuir a biblioteca como conteúdo de outro aplicativo. Portanto, o `RemixStudio` apenas **lê em tempo de execução** a biblioteca local já presente no Mac do usuário.
- **Conteúdo real da biblioteca local:** uma instalação básica do Logic Pro Creator Studio (`~/Music/Logic Pro Library.bundle`) pode conter apenas pacotes essenciais (~31 MB: 5 kits eletrônicos e ~19 `.exs` de synth), sem piano acústico ou guitarra baixados. O sistema precisa lidar naturalmente com bibliotecas parciais, misturando Logic + Banco Livre por instrumento.
- **Distribuição sem App Sandbox (decisão de projeto):** o `RemixStudio` é distribuído fora da Mac App Store (sem `.entitlements` de App Sandbox, rodando binários/CLIs locais). Portanto, a leitura somente-leitura de `~/Music/Logic Pro Library.bundle` e `/Library/Application Support/Logic` funciona diretamente sem fluxo obrigatório de permissão; o seletor de pasta customizada (com bookmark) fica apenas como opção para quem moveu a biblioteca do Logic para um volume externo.
- **Formato de áudio do motor:** o `RemixMotor` opera internamente a `44.100 Hz`, `Float32` planar (mono para baixos/one-shots sintéticos, até estéreo para kits com samples e camadas de sinte).
- **ABI C (`remix_motor.h`):** atualmente na versão **7** (`rm_versao_abi() == 7`). Qualquer adição à estrutura `RMStemsDoRender` exige subir para **ABI 8** e atualizar `VersaoDoMotor.swift` e os testes de ABI.
- **Nenhuma exceção atravessa a fronteira C:** o callback C++ → Swift deve ser `noexcept` no C++ e capturar erros no lado Swift (retornando `false` em caso de falha para acionar o fallback).

---

## 4. Abordagens consideradas e escolha

| Abordagem | Resumo | Trade-off |
|---|---|---|
| **1 — Híbrido em 2 fases** | Fase 1 injeta bateria via `RMStemsDoRender.samples[4]` (sem mudar ABI); Fase 2 adiciona `AVAudioUnitSampler` para melódicos depois. | Menor risco inicial, mas entrega a arquitetura pela metade e adia o ganho nos instrumentos melódicos. |
| **2 — Banco de Timbres unificado (Escolhida)** | Bateria + baixos + melódicos integrados desde o início sob um único `BancoDeTimbres` (`RemixCore`) + `AVAudioUnitSampler` offline + callback na ABI 8 do `RemixMotor`. | Mexe na ABI C++ logo na primeira entrega e exige calibração cuidadosa de nível/determinismo, mas entrega uma arquitetura única, limpa e melhora toda a paleta de uma vez. |
| **3 — Sampler simples dentro do C++20** | Extrai samples/notas-âncora e implementa interpolação/envelopes em C++. | Determinismo bit-a-bit puro em C++, mas reimplementa um sampler com qualidade inferior ao `AVAudioUnitSampler` em piano, guitarra e pads. |

**Decisão:** **Abordagem 2**, escolhida pelo usuário para já entregar a arquitetura unificada (bateria + melódicos/baixo) melhorando toda a paleta do RemixStudio.

---

## 5. Arquitetura da solução

### 5.1 Fluxo geral de render

```text
Plano (JSON) + Preferência de Fonte de Timbres
        │
        ▼
  BancoDeTimbres (RemixCore / Swift)
   ├─ Resolve kit de bateria (house/funk/rock) → 4 AudioNativo (44,1 kHz)
   │   prioridade: Logic (.caf/.aif) → Banco Livre (.wav CC0) → nil (síntese C++)
   └─ Prepara RenderizadorSamplerOffline (AVAudioUnitSampler) para instrumentos ativos no plano
       prioridade por instrumento: Logic (.exs) → Banco Livre (.sf2) → fallback síntese C++
        │
        ▼  RMStemsDoRender (ABI 8: samples[4] + callback sintetizar_nota)
  RemixMotor (C++20)
   ├─ Bateria: usa samples[4] via kit_com_samples (já existente)
   ├─ Baixo / Camadas: consulta notasCache_; em cache miss, chama callback Swift
   │   ├─ callback retorna true  → usa RMAudio retornado e armazena em notasCache_
   │   └─ callback retorna false → usa sintese::tocar / tocar_paleta_2 / nota_* atual
   └─ Segue pipeline idêntico: tratarSintes, sidechain, reverb FDN, mix, master, Atmos, verificador
```

### 5.2 Descoberta e resolução de fontes (`BancoDeTimbres`)

1. **Ordem de prioridade e escopo da configuração:**
   - A escolha da fonte é uma **preferência global do app** (`UserDefaults`, sem alterar `Projeto` nem `SessaoAB` nesta entrega — decisão de escopo para manter o upgrade "por baixo dos panos"):
     - `automatico` (padrão): `Logic Pro local` → `Banco Livre` → `Síntese C++20`
     - `bancoLivre`: `Banco Livre` → `Síntese C++20`
     - `sintese`: apenas `Síntese C++20` (não envia callback nem substitui bateria pelo banco)
   - **Precedência de samples customizados do projeto (compatibilidade):** arquivos explícitos de bateria do projeto (`<projeto>/samples/{kick,clap,hat,perc}.wav`) têm **prioridade máxima por slot** sobre o `BancoDeTimbres` (ex.: `kick.wav` do projeto + `clap`/`hat`/`perc` do Logic/Banco Livre) e continuam sendo respeitados mesmo quando a preferência global está em `sintese`.

2. **Locais verificados para a biblioteca do Logic Pro (somente leitura):**
   - Pasta customizada pelo usuário (se configurada via painel de Preferências, persistida com *security-scoped bookmark*).
   - `~/Music/Logic Pro Library.bundle` (Logic Pro Creator Studio).
   - `/Library/Application Support/Logic` (Logic Pro clássico).

3. **Indexação leve:**
   - Varre `Samples/` (extensões `.caf`, `.aif`, `.aiff`, `.wav`) e `Plug-In Settings/Sampler/` (extensão `.exs`).
   - Cacheia o índice por `mtime` das pastas-raiz para não reescanear o disco a cada render.

4. **Mapeamento por instrumento (comportamento padrão):**
   - **Kits de bateria (`house`, `funk`, `rock`):** mapeiam `kick`, `clap`, `hat`, `perc` por regras de nome/subpasta (ex.: kits eletrônicos do Logic para `house`/`funk`, kits acústicos quando baixados para `rock`, caindo para one-shots CC0 do Banco Livre quando não houver match).
   - **Instrumentos melódicos e baixo:**
     - Prioridade alta para sampler (`.exs` / `.sf2`): `piano`, `orgao`, `guitarra`, `pad`, `sino`, `baixo_eletrico`, `slap`, `pluck`, `lead`, `stab`.
     - Timbres característicos de síntese (`b808`, `acid`, `supersaw`, `reese`, `padrao`): usam `.exs` do Logic apenas se houver correspondência direta mapeada; caso contrário, preservam a síntese C++20 dedicada do motor (onde o glide/filtro do `acid` e o sub do `808` já são otimizados para o estilo).

### 5.3 Renderizador offline (`RenderizadorSamplerOffline`)

- **Motor Apple nativo:** `AVAudioEngine` configurado em `enableManualRenderingMode(.offline, format: 44100 Hz, Float32)` com `AVAudioUnitSampler`.
- **Ciclo de vida com cache por job (prévia, verificação, revisão e render final):** o `BancoDeTimbres` atua tanto nas prévias/verificações do planejador v2 (`MotorDasFerramentasNativo`, `Pipeline+Revisao`) quanto no render final, garantindo que o verificador e o LLM avaliem exatamente o mesmo áudio que será exportado (mesmo padrão já usado para `detalhes` e `pesosDeSaturacao`). Para evitar recarregar `.exs`/`.sf2` a cada prévia (5–15 chamadas por job), o `RenderizadorSamplerOffline` mantém um **cache lazy com escopo de job**: carrega cada instrumento sob demanda na primeira vez em que aparecer em qualquer plano do job e reutiliza a instância nas prévias seguintes e no render final, liberando tudo ao fim do job.
- **Render de uma chamada do callback `(instrumento, notas[], duracaoAmostras, desvioSemitons, acento)`:**
  - Envia `noteOff` / reset limpo antes da frase ou usa instância dedicada/limpa por instrumento para garantir isolamento entre chamadas do cache.
  - Aplica `desvioSemitons` via Pitch Bend MIDI (range ±2 semitons, 14 bits) para compatibilidade com `F-AFINACAO-REFERENCIA`.
  - Define velocity MIDI conforme `acento` (`true` → ~112, `false` → ~88); a dinâmica da grade (`velocidadeDoSimbolo * volume`) continua sendo aplicada no `RemixMotor`.
  - Renderiza `duracaoAmostras` frames (com `noteOn` no frame 0, `noteOff` próximo ao fim da duração — ex.: ~92% ou `duracao - releaseCurto` — e fade-out curto de segurança nos últimos ~3 ms para evitar cliques).
  - **Calibração de ganho:** aplica normalização/calibração por instrumento para alinhar o nível RMS/pico com a síntese C++20 equivalente, de modo que os ganhos de `tratamentoDe(instrumento)` e os portões do verificador continuem equilibrados.
  - Converte para `RMAudio` (mono para baixos, estéreo para camadas de sinte) via `rm_audio_criar` + `rm_audio_selar`.
- **Thread-safety:** como o `RemixMotor` pode renderizar seções/camadas em paralelo ou em thread própria, o callback Swift serializa o acesso por instrumento (um `NSLock` por sampler ou pool isolado).

### 5.4 Evolução da ABI do `RemixMotor` (ABI 7 → ABI 8)

Em [remix_motor.h](file:///Users/thiagosouza/remix-llm/macos/RemixStudio/Sources/RemixMotor/include/remix_motor.h):

1. `rm_versao_abi()` passa a retornar `8`.
2. Novo tipo de callback:
   ```c
   typedef bool (*RMSintetizarNota)(
       void *contexto,
       const char *instrumento_utf8,
       const double *notas_midi,
       int32_t num_notas,
       int64_t duracao_amostras,
       double taxa,
       double desvio_semitons,
       bool acento,
       RMAudio **saida
   );
   ```
   - `instrumento_utf8` usa exatamente os identificadores já existentes no motor (`"piano"`, `"orgao"`, `"guitarra"`, `"pad"`, `"stab"`, `"lead"`, `"acid"`, `"sino"`, `"supersaw"`, `"pluck"`, `"baixo_eletrico"`, `"slap"`, `"reese"`, `"808"`, `"padrao"`).
   - Se o callback retornar `true`, `*saida` deve ser um `RMAudio*` selado na mesma `taxa` (`44100`), com `amostras == duracao_amostras` (ou truncado/preenchido com zeros no motor) e 1 canal (baixos) ou 2 canais (sintes); o `RemixMotor` assume a posse e chama `rm_audio_destruir`.
   - Se retornar `false`, `*saida` é ignorado e o motor executa a síntese C++20 original.
3. `RMStemsDoRender` recebe dois campos opcionais no final (ambos `NULL` por padrão):
   ```c
   RMSintetizarNota sintetizar_nota;  // opcional (ABI 8); NULL = síntese C++20
   void *contexto_sintetizador;       // opcional (ABI 8)
   ```
4. **Pontos de integração em [programacao_render.cpp](file:///Users/thiagosouza/remix-llm/macos/RemixStudio/Sources/RemixMotor/render/programacao_render.cpp):**
   - `programarBaixo`: usa cache de notas do baixo (ou consulta o callback antes de `sintese::nota_*`).
   - `programarSinte`: no cache miss de `notasCache_`, consulta o callback antes de `sintese::tocar` / `sintese::tocar_paleta_2`.
5. **Observabilidade:** o `ResultadoDoRender` no `RemixCore` expõe um resumo em memória de procedência por timbre (`[instrumento: FonteDeTimbre]` — `.projeto(arquivo)`, `.logic(nome)`, `.bancoLivre(nome)`, `.sintese`) para diagnóstico e exibição discreta na UI do render atual, sem alterar o schema persistido de `Versao` nem de `SessaoAB`.

### 5.5 Pacote Livre de Fallback (distribuível)

- **Conteúdo:** 1 arquivo `.sf2` General MIDI de qualidade sob licença permissiva (CC0 / MIT / domínio público, sem restrições GPL) + 3 kits de bateria em `.wav` 44,1 kHz CC0 (`house`, `funk`, `rock` — 12 one-shots no total).
- **Integridade:** validado por tamanho + SHA-256 (mesmo padrão usado para pesos CoreML no `RemixStudio`).

### 5.6 Validação e testes

- **Regressão zero:** todos os testes existentes de `RemixMotorTests` e `RemixCoreTests` passam `sintetizar_nota = NULL` e devem continuar passando sem alteração de bits.
- **Testes unitários (`RemixMotorTests`):**
  - Callback C fake retornando `true` (substitui nota e entra no `notasCache_`).
  - Callback retornando `false` (cai para síntese C++20 idêntica).
  - Verificação de posse de memória (`RMAudio*` liberado sem leak) e tratamento de `taxa`/canais inválidos.
- **Testes de integração (`RemixCoreTests`):**
  - Resolução de prioridade (`Logic → Livre → Síntese`) com diretórios temporários simulados e com `.exs` corrompido (fallback sem crash).
  - Render offline com `AVAudioUnitSampler` produzindo áudio não-silencioso, sem NaN/Inf, sem clipping e com duração exata.
  - Render completo de um plano de exemplo passando pelos portões duros do verificador.

---

## 6. O que fica a critério do implementador

- Escolha exata do SoundFont `.sf2` livre (desde que licença CC0/MIT verificável e tamanho razoável, ex. 15–50 MB) e se ele entra embutido nos `Resources/` do bundle ou baixado sob demanda com confirmação + SHA-256 (seguindo o padrão dos modelos opcionais do app).
- Escolha dos 12 one-shots CC0 de bateria (`house`, `funk`, `rock`).
- Heurística exata de casamento de nomes/subpastas ao escanear `Logic Pro Library.bundle` (incluindo suporte a futuros pacotes baixados pelo usuário no Logic, como pianos acústicos, guitarras e baterias acústicas).
- Layout visual exato do seletor de **Fonte de timbres** e do botão de pasta do Logic dentro das Preferências do `RemixStudio`.
- Detalhes internos de calibração de ganho (tabela de offsets em dB por instrumento ou normalização por RMS de referência) e estratégia de reutilização/pool das instâncias `AVAudioUnitSampler`.
