# Fase 4: análise nativa (tasks 18 a 19.10)

Data: 2026-11-29. Pacote: `macos/RemixStudio`. A Fase 4 foi commitada no `main` como **`e2a8cd4`** "feat: análise nativa, portas do
librosa e cache de análise (Fase 4, tasks 18-19.10)", a pedido do usuário. Sem push.

## Commit da Fase 3

A pedido do usuário, a árvore da Fase 3 (51 entradas do `git status`, sem `.kiro/settings/`) foi commitada antes de começar:
**`d025da2`** "feat: render nativo, MIDI e paridade com o Python (Fase 3, tasks 14-16.4)". Sem push.

Depois, com o resumo das sessões ABX trazido pelo usuário, 16.5, 16 e 17 foram marcadas `[x]` em `tasks.md` (ids conferidos em
`~/Library/Application Support/RemixStudio/AB/`):

| Música | Sessão | Acertos | n | p | Resultado |
|---|---|---|---|---|---|
| Guess | `B8B3CE52-378A-4E0B-AF9F-EA1E80D24B06` | 5 | 6 | 0,1094 | não distinguiu, **perto do limite** |
| Hot & Sexy | `F8B916E1-D694-454F-9CDC-5E7EAF77B3D1` | 3 | 6 | 0,6562 | não distinguiu |

## Subtasks

Marcadas `[x]`: 13.5 a 13.10 (conferidas contra o texto: os efeitos, a cadeia, os 5 compressores, os reverbs, o LadderFilter, o limiter com
oversampling 4× e as Propriedades 7 e 18 existem e passam), 18, 18.1 a 18.3 e 19.1 a 19.10. Ficam abertas: 19 (por causa da 19.11), 19.11 e 20.

| Subtask | Código | Teste | Medido |
|---|---|---|---|
| 18.1 | `Sources/RemixMotor/librosa/beat.*`, `fft64.*` | `LibrosaFase4Tests` | batidas iguais; BPM igual; autocorrelação 2,7e-7 relativo |
| 18.2 | `librosa/cqt.*` | idem | CQT e croma 5,5e-7 por quadro; `estimate_tuning`, `pitch_tuning` iguais; `piptrack` com os mesmos picos |
| 18.3 | `librosa/espectral.*` | idem | MFCC 4,0e-7 por quadro; HPSS 3,5e-7 (margens 1, 3 e 4) |
| 19.1 | `analise/grade.*` | `CascataDaAnaliseTests` | ataques, pente, "1" e inícios de compasso iguais |
| 19.2 | `analise/secoes.*` | idem | features, energia, vocal, segmentação e rótulos iguais |
| 19.3 | `analise/harmonia.*` | idem | baixo e tom iguais; acordes iguais salvo 1 empate |
| 19.4 | `analise/analise.*`, `ponte/analise.cpp`, `RemixCore/Motor/MotorNativo+Analise.swift` | `AnaliseTests`, `CancelamentoTests` | JSON igual byte a byte ao `json.dumps` do Python; cancelamento por etapa; HPSS do instrumental |
| 19.5 | `Tests/RemixMotorTests/CascataDaAnaliseTests.swift`, `Tests/Referencias/analise/empates.json` | idem e `AnaliseRealTests` | primeira etapa fora da tolerância apontada; só empates registrados passam |
| 19.6 | `Tests/RemixMotorTests/AnaliseTests.swift` | Property 19 | 3 variantes sintéticas; inícios de compasso a menos de 1 ms |
| 19.7 | `Tests/RemixMotorTests/VerificacaoCruzadaTests.swift` | informativo | ver abaixo |
| 19.8 | `RemixCore/Persistencia/CacheDeAnalise.swift` | `CacheDeAnaliseTests`, `AnaliseTests` | assinatura `nativo-v1`, gravação atômica, Python nunca reaproveitado |
| 19.9 | `ParidadeDoRenderTests` (análise nativa), `MedicaoTests` (`REMIX_MEDIR`), `AudicaoTests` (`REMIX_AUDICAO`) | idem | sintética: 8 planos a ≤ 2,6e-6 LU; reais: ver empates |
| 19.10 | `AudicaoTests.prepararAudicaoDaFase4` | `REMIX_AUDICAO=1` | sessões abaixo |

Outras mudanças:
- `MotorNativoTests.cancelamentoDuranteAChamada`: o cancel sai do callback de progresso (ver "Falha conhecida"); `LibrosaFase4Tests` e o teste
  de ataques das músicas reais chamam o `rm_diagnostico` numa fila do GCD (`diagnosticarForaDoPool`), fora do pool cooperativo.
- `rm_analisar_diagnostico` na ABI (`include/remix_motor.h`): a análise com o Rastro, só para os testes.
- `ABITests`: o teste do "stub de fase futura" passou a usar `rm_detalhar_analise`.
- **Decodificador de MP3** (`RemixCore/Audio/Decodificador.swift`): acrescenta 529 amostras de silêncio no início e descarta as 529 finais,
  como decidido no spike R2 (`docs/spikes-da-fase-2.md`). Sem isso, os inícios de compasso das músicas reais saíam 12 ms antes dos do Python.
  `DecodificadorMP3Tests` agora exige deslocamento 0 contra o libsndfile nas quatro músicas.
- Fixtures novas: `Tests/Referencias/librosa_fase4/` (gerador `scripts/captura/librosa_fase4.py`, que também registra os arquivos no
  `manifesto.json`). O total versionado ficou abaixo de 25 MB e nenhum arquivo passa de 2 MB.
- Tolerâncias definitivas novas (`beat`, `cqt_croma`, `mfcc`, `hpss`, `analise`) no `manifesto.json` e em
  `scripts/captura/tolerancias_definitivas.json`, todas no piso da tabela do design.

## Músicas reais (metas da seção "Fidelidade")

| Medida | Meta | Guess | Hot & Sexy |
|---|---|---|---|
| BPM | 0,1% | 6,7e-5% | 2,6e-6% |
| Início de compasso, mediana | 2 ms | 0,20 ms | 0,002 ms |
| Acordes iguais | 95% | 100% | 100% |
| Baixo igual | 95% | 100% | 100% |
| Limites de seção | 90% | 100% | 100% |
| Tom | igual | igual | igual |
| Tempo da análise (sem decodificar) | Python 12,1 s em Guess | 8,7 s | 11,7 s |

MusicUnderstanding (19.7, só informação): Guess 130,00 BPM (Python 130,01), mediana de 10,4 ms ao compasso mais próximo; Hot & Sexy 124,27 BPM
(Python 125,02), mediana de 7,1 ms, 78 de 99 inícios a até meio tempo.

## Empates registrados (`Tests/Referencias/analise/empates.json`)

Nenhum limiar mudou (`docs/decisoes-limiares.md`).

| Música | Compasso | Etapa | Nativo | Python | Causa |
|---|---|---|---|---|---|
| sintetica-completa | 52 | acordes | Sol maior | Si menor | fim do ISTFT do HPSS: quadros quase zero, croma decidido por ruído float32 |
| as 3 variantes | 52 | croma por compasso | até 0,16 | | idem |
| as 3 variantes | | correlações das 24 tonalidades | até 0,007 | | idem; o tom é igual |
| Guess (render com análise nativa) | | intro: bus vocal | −33,25 LU | −32,52 LU | ver abaixo |
| Guess (render com análise nativa) | | verso: bus chops | −31,97 LU | −32,37 LU | ver abaixo |
| Guess (render com análise nativa) | | crítica | break −9,0 LUFS | −8,9 LUFS | mesmos 2 problemas, só o número arredonda diferente |

Causa dos empates de Guess: o Python decodificou o MP3 com o libsndfile/mpg123, que avisou "dequantization failed" num quadro; o nativo usa
o AVFoundation. Os dois sinais a 22.050 Hz têm SNR de 64 dB (Hot & Sexy: 85 dB). Um ataque (21,66 s) muda, e os inícios de compasso andam
0,20 a 0,24 ms. Isso desloca cortes do vocal e dos chops em ~9 amostras no render. Com a análise do Python, o mesmo render bate a 2,6e-6 LU.

## Sessões ABX da Fase 4 (19.10, preparadas, nenhum ensaio respondido)

Resumo em `~/Library/Caches/RemixStudio/audicao/sessoes-fase4.json`; render em `audicao/<musica>/nativo_v1_analise_nativa.wav`.

| Música | Sessão | Semente | Trechos |
|---|---|---|---|
| Guess | `03FF9CE0-1DDA-4335-AB0F-7E464BCD9169` | 20261201 | build 80–88 s, drop 88–104 s |
| Hot & Sexy | `D68449DA-D3D1-42D6-816D-23C8D1584D27` | 20261202 | build 16–32 s, drop 32–48 s |

## Comandos

```
cd macos/RemixStudio
export TMPDIR=/Users/thiagosouza/remix-llm/.build/tmp
swift test --disable-sandbox                       # suíte inteira (resultado abaixo)
swift test --disable-sandbox --filter "LibrosaFase4Tests|AnaliseTests|CascataDaAnaliseTests|AnaliseRealTests|CacheDeAnaliseTests"
REMIX_AUDICAO=1 swift test --disable-sandbox --filter AudicaoTests/prepararAudicaoDaFase4
REMIX_MEDIR=1   swift test --disable-sandbox --filter MedicaoDoRenderTests/medirAnalise
.venv/bin/python scripts/captura/librosa_fase4.py   # regera as fixtures de librosa_fase4 e o manifesto
```

Resultado da última rodada da suíte inteira (`swift test --disable-sandbox`, 14:02):

| Alvo | Testes | Suítes | Falhas |
|---|---|---|---|
| RemixMotorTests | 178 | 44 | **1** (`MotorNativoTests.cancelamentoDuranteAChamada`) |
| RemixCoreTests | 123 | 26 | 0 |

Todos os testes da Fase 4 passam, na suíte inteira e sozinhos. A falha é a única da suíte; ver "Falha conhecida".

## Falha conhecida: `MotorNativoTests.cancelamentoDuranteAChamada` (vai para uma task separada)

O teste (da Fase 2) cancela uma chamada longa do motor (`job_simular`, 500 passos de 10 ms, ~5 s) e espera o fim em menos de 2 s.
Sozinho, passa sempre (0,11 s, 3 de 3 rodadas). Na suíte inteira da Fase 4, falhou nas 5 rodadas, com o teste levando 7 a 16 s.

O que já se sabe:
1. Rodadas 1 a 3: o `CancellationError` chegou, mas tarde (só a asserção de tempo falhou).
2. Rodada 4: o job chegou ao fim (progresso 1,0) e nenhum erro veio. O cancelamento não interrompeu o motor.
3. Com o pool cooperativo do Swift ocupado por trabalho síncrono, a tarefa e o `Task.sleep` do teste só andam quando uma thread vaga.
   O job roda na fila própria do motor e não espera o pool. Reproduzido num teste de diagnóstico: com o pool ocupado por 3 s, a tarefa
   começou aos 6,0 s e o erro veio 0,3 ms depois do cancel. Cancelar antes de a tarefa começar também chegou ao motor. Nesses dois casos
   a corrida entre `tarefa.cancel()` e o registro do job em `noMotor` **não** se reproduziu.
4. Mudança feita no teste (mantida, os testes alvo passam): o cancel sai do callback de progresso, no passo 10, na thread do motor, e o
   tempo conta a partir do pedido. O limite de 2 s não mudou. Mesmo assim, a rodada 5 falhou: do pedido ao fim passaram mais de 2 s.
   Então o atraso também acontece entre `rm_job_cancelar`/`Task.cancel()` e o motor parar, com a suíte rodando. A causa ainda não foi
   achada.
5. O teste de diagnóstico `CorridaDoCancelamentoTests` foi criado para reproduzir e **depois apagado**: ele ocupa o pool de propósito por
   3 s e piorava os outros testes da suíte. O código dele está descrito no item 3 e pode ser refeito na task do bug.
6. Hipóteses abertas: o `onCancel` de `withTaskCancellationHandler` rodando atrasado sob carga; o `Task.cancel()` vindo de uma thread do
   motor dentro do callback; algum ponto do `noMotor` ou do `Progresso` (trava do callback) segurando o cancel.

O código de produção do cancelamento (`MotorNativo.noMotor`, `rm_job_cancelar`) não foi mudado na Fase 4.

## O que ficou de fora

- **19.11 e 20.** São do usuário: fazer as duas sessões ABX acima. Sem elas o checkpoint 20 não fecha.
- **Suíte inteira verde.** Falta a falha conhecida acima, que vai para outra task.
- **Decodificador de MP3 igual ao do Python.** A análise nativa de MP3 parte do AVFoundation, não do mpg123. Para Guess isso basta nas metas de
  concordância, mas gera os empates de render acima.

## Riscos

- Guess ficou perto do limite no ABX da Fase 3 (5/6). Os empates de render de Guess com a análise nativa (0,73 LU no vocal da intro) podem
  aparecer na sessão `03FF9CE0`.
- O cancelamento do motor pode atrasar segundos sob carga (falha conhecida acima). Um usuário que cancela uma análise ou um render longo
  com a máquina ocupada pode esperar mais do que o esperado.
