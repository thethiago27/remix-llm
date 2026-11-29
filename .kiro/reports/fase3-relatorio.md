# Fase 3: render nativo (tasks 14 a 16.4)

Data: 2026-11-29. Pacote: `macos/RemixStudio`. Nada foi commitado nem enviado (push). Tudo está na árvore de trabalho.

## Resultado

`swift test` inteiro verde: **155 testes em 39 suítes (motor) e 118 testes em 25 suítes (núcleo)**, 273 no total, sem `.skip`/`.only`.
O render nativo bate com o Python: nos 8 planos de teste da música sintética e nos 2 jobs reais de 27/11.

| Medida | Resultado |
|---|---|
| Comprimento, `fim_musical`, marcos, nomes dos buses | iguais ao Python nos 10 renders |
| LUFS por seção e por bus (mix, 7 buses) | maior diferença 2,6e-6 LU (tolerância 0,2 LU) |
| Problemas da crítica e texto do relatório | iguais ao Python nos 10 renders |
| MIDI | bytes iguais ao Python em todos os `midi/sintetica/*.mid` |
| Master nativo contra o `remix_captura.wav` (PCM_24) do Python | SNR 123,7 dB (Guess) e 121,8 dB (Hot & Sexy) |
| Master bit a bit contra o SHA-256 do Python | **não** é bit a bit (diferença máxima de amostra 3,4e-6 e 3,2e-5 nos jobs reais) |
| Tempo do render completo de Guess (84 compassos) | 8,7 s nativo contra 22,2 s do Python |
| Pico de memória do processo | 1.692 MB nativo contra 2.392 MB do Python |

A tolerância definitiva `render` (0,2 LU) entrou em `Tests/Referencias/manifesto.json` e em `scripts/captura/tolerancias_definitivas.json`.

## Comandos

O SwiftPM só roda aqui com `--disable-sandbox` (o `sandbox-exec` do manifesto falha com "Operation not permitted"). `TMPDIR` apontou para o disco com espaço.

```
cd macos/RemixStudio
export TMPDIR=/Users/thiagosouza/remix-llm/.build/tmp
swift build --disable-sandbox
swift test --disable-sandbox          # 155 + 118 testes, verde
REMIX_MEDIR=1   swift test --disable-sandbox --filter MedicaoDoRender
REMIX_AUDICAO=1 swift test --disable-sandbox --filter AudicaoTests
```

## Subtasks

Marcadas `[x]` em `.kiro/specs/app-nativo-macos/tasks.md`: 14, 14.1 a 14.7, 15, 15.1 a 15.9, 16.1 a 16.4. A 16 fica aberta por causa da 16.5.

**14 (já existia no código, não commitado).** Os testes de 14.1 a 14.7 já existiam e passavam, exceto um crash: o teste do R2 do Rubber Band morria com SIGBUS. O `R2Stretcher::study` usa `alloca` num laço e estoura a pilha de 512 KB das threads do Swift Testing. Correção em `render/time_stretch.cpp`: o caminho R2 roda numa thread de 64 MB. O R3, que o render usa, não muda e continua bit a bit com o pedalboard.

**15.1, 15.2, 15.4 (render).**
- `render/renderizador.*` e `renderizador_interno.hpp`: Algoritmo 3, `DetectorDePausas`, trechos de vocal (normal, loop, stutter), `resolverSobreposicoes`, bateria original e harmonia.
- `render/programacao_render.cpp`: bateria, rolo de caixa, baixo (808, sintetizado, slap), camadas de sinte e chops.
- `render/programacao.*`: `resolverNotaBaixo`, `resolverNotasCamada` e a condução de vozes, usadas também pelo MIDI.
- `render/mix.*` e `render/master.*`: sidechain, ganho relativo em LUFS, tratamentos, efeitos de seção e master.

**15.5 (métricas e ABI).**
- `metricas/metricas_render.*`: métricas v1.
- `ponte/render.cpp`: `rm_renderizar`, `rm_render_json`, `rm_render_master`, `rm_render_bus` e `rm_render_destruir`.
- `MotorNativo+Render.swift`: `MotorNativo.renderizar` e `exportarMIDI`.
- A entrada é reconferida (`RM_ERRO_ENTRADA`).
- Há estimativa de memória antes do render e `RM_ERRO_MEMORIA` com "Memória insuficiente para <etapa>.". O teto vem de `limite_de_memoria_mb` (opção só para teste) ou de 80% da RAM.
- Os buses de trabalho são liberados assim que somados. Só os buses pedidos em `opcoes_render.json` saem.

**15.8 (MIDI).** `midi/midi.*` e `ponte/midi.cpp`: SMF formato 1, TPQN 480, gravação em temporário e renomeação.

**Testes novos.**
- `NotasTests` (Property 8), `DeterminismoTests` (13), `LimitesDoRenderTests` (14), `MIDITests` (9) e `CancelamentoTests` (26).
- `ParidadeDoRenderTests`: 8 planos sintéticos e 2 jobs reais.
- `AudicaoTests` (`REMIX_AUDICAO=1`) e `MedicaoDoRenderTests` (`REMIX_MEDIR=1`, em `MedicaoTests.swift`).
- Suporte em `Tests/RemixMotorTests/Suporte/RenderDeReferencia.swift`.
- Primitivas de diagnóstico `resolver_nota_baixo` e `resolver_notas_camada` em `diagnostico/render.cpp`.
- `ABITests`: o teste do "stub de fase futura" usava `rm_exportar_midi`, que agora existe. Passou a usar `rm_analisar`, ainda stub (tarefa 19.4).
- Novo `ErroDeMemoria` em `comum/erros.hpp`, mapeado em `ponte/protecao.hpp`.

**16.3 e 16.4 (audição e ABX).** Rodei `REMIX_AUDICAO=1` uma vez.
- Renders e links em `~/Library/Caches/RemixStudio/audicao/{guess,hot-sexy}/`: `nativo_v1.wav`, `python.wav`, análise, plano e stems do Python. Os arquivos do Python são links físicos para `.stems/`, não cópias.
- Sessões ABX gravadas no armazém da tela A/B (`~/Library/Application Support/RemixStudio/AB/`), 8 ensaios cada (3 repetições de 2 pares, mais 2 controles):
  - **Guess:** `B8B3CE52-378A-4E0B-AF9F-EA1E80D24B06`, último build 80–88 s e drop 88–104 s.
  - **Hot & Sexy:** `F8B916E1-D694-454F-9CDC-5E7EAF77B3D1`, último build 16–32 s e drop 32–48 s.
- O resumo está em `~/Library/Caches/RemixStudio/audicao/sessoes.json`.
- Nenhum ensaio foi respondido nem simulado.

## O que ficou de fora

- **16.5 e 17.** Não são desta fase de trabalho. O ouvinte precisa fazer as duas sessões ABX acima. Sem esse resultado o critério "ABX sem distinção" da 17 não está cumprido.
- **Perfil v2 e flags.** `perfil: "v2"` é recusado com `RM_ERRO_ENTRADA`. `flags_efetivas: []` só sai quando `perfil: "v1"` vem nas opções.
- **13.5 a 13.10 em `tasks.md`.** Continuam como `[~]`/`[-]`, embora os testes correspondentes (`PadroesTests`, `EfeitosTests`) passem. Não mexi, porque são da task 13.
- **Cancelamento da gravação de WAV.** `rm_audio_gravar_wav` não recebe job (a ABI não prevê). O teste cobre a atomicidade (arquivo completo ou nenhum, sem temporário), não um instante de cancelamento.
- **Cancelamento dentro do master.** Não há ponto de cancelamento no master (compressor, limiter e as duas medidas de LUFS). O render é interrompido entre as etapas e entre as seções.

## Riscos

- **TDD.** Nesta fase portei o código do Python com o comportamento lido de `render.py`, `midi.py` e `critica.py` e escrevi os testes de paridade em seguida. Não vi cada teste falhar antes do código existir. O que sustenta o resultado são as fixtures do Python (10 renders, MIDI e WAV reais), que não dependem de mim.
- **Teste sensível ao relógio.** O teste "cancelar a Task durante a chamada" (`MotorNativoTests`) reprovou uma vez na primeira rodada completa. Esperava terminar em menos de 2 s e levou 4,3 s com a CPU ocupada pelos renders pesados. Passou na rodada seguinte, sem alterar o teste. Pode reprovar de novo se a máquina estiver carregada.
- **Efeitos colaterais na máquina do usuário.** O `REMIX_AUDICAO=1` escreveu em `~/Library/Caches/RemixStudio/audicao/` (cerca de 90 MB de renders, o resto são links) e criou 2 sessões em `~/Library/Application Support/RemixStudio/AB/`. A apagar: `rm -r ~/Library/Caches/RemixStudio/audicao` e as duas pastas de sessão pelos ids acima. As outras 2 sessões que já estavam lá não são minhas.
- **Disco.** O volume está em 99% (cerca de 2,4 GB livres). O SwiftPM só funcionou com `TMPDIR` em `.build/tmp`, que apaguei no fim (só os `.log`).
- **Memória do render.** A estimativa de pico é uma conta simples (cerca de `(16 + camadas)` buses estéreo de `n` amostras) contra 80% da RAM. Não mede o pico real. O pico medido em Guess foi de 1,7 GB.
- **Não é bit a bit.** A diferença mais provável vem da ordem de operações em float32 (LUFS do pyloudnorm, limiter). Está dentro da tolerância e a 120 dB de SNR do WAV do Python. Só o ABX da 16.5 diz se isso é inaudível.
- **Alterações da árvore anterior.** O trabalho não commitado que já existia (time_stretch, instrumentos, efeitos, `Package.swift`) ficou como estava, exceto o conserto do R2. Os arquivos `tasks.meta.json` e `.kiro/settings/` mudaram sem eu tocar neles.
- **Arquivos novos fora da lista da task.** `render/programacao_render.cpp` e `renderizador_interno.hpp` não estão nos caminhos citados em 15.1 e 15.2; a programação ficou separada para não misturar com as funções de notas. Nada além disso saiu do escopo.

Não verifiquei: `swift build -c release` (só o modo debug, com o C++ em `-O2`), nem o app SwiftUI (`RemixStudio`), que não usa as funções novas.
