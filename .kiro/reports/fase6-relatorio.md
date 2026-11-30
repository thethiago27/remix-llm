# Fase 6: separação com demucs.cpp (tasks 25.1 a 25.8)

Data: 2026-11-29. Pacote: `macos/RemixStudio`. Commits locais no `main`, a pedido do usuário, sem push: ver "Commits" no fim.
25.9 e 26 não são deste trabalho (Parada para o usuário): nenhum ensaio ABX foi respondido nem simulado.

## Resultado

| Medida | Resultado |
|---|---|
| Separação nativa (htdemucs 4 stems, demucs.cpp `4edae49` + 2 patches) | funciona do MP3 aos 4 stems float32 em `stems/htdemucs-cpp/<chave>/` |
| Mesma música, duas execuções | 0 amostras diferentes (sintética inteira; trechos com 1 e 2 segmentos) |
| SNR com ganho ajustado contra os stems do Python, músicas reais | 15,6 a 28,9 dB (tabela abaixo) |
| Pipeline completo sem rede, com os pesos presentes | 40 s da música de teste: separação, análise, regras, render, crítica e MIDI, 0 requisições |
| Tempo da separação, padrão (1 segmento, BLAS multithread) | 2,0 a 2,3 s por segundo de música; Guess (143 s) em 297 s |
| Pico de memória da separação, padrão | 4,2 GB (60 s de Guess) |
| Sessões ABX da Fase 6 | 4 preparadas, sem sirene, 8 ensaios cada, nenhum respondido |
| `swift test` inteiro | verde de primeira: 190 testes em 48 suítes (motor) e 162 em 33 (núcleo) |

## Subtasks

Marcadas `[x]` em `.kiro/specs/app-nativo-macos/tasks.md`: 25.1 a 25.8, com uma linha "Feito em 2026-11-29" em cada. Ficam abertas: 25 (por 25.9), 25.9 e 26.

| Subtask | Código | Teste |
|---|---|---|
| 25.1 | `Vendor/demucs.cpp-4edae49/src/model_apply.cpp` (patch 1), `Vendor/VENDOR.md` | `SeparacaoComPesosTests.determinismo`, `CancelamentoTests.separar` |
| 25.2 | `Sources/RemixMotor/separacao/{separacao,blas}.cpp`, `ponte/separacao.cpp`, `diagnostico/separacao.cpp`, `include/remix_motor.h`, `RemixCore/Motor/MotorNativo+Separacao.swift` | `SeparacaoComPesosTests` (3), `SeparacaoEntradasTests` (2), `CancelamentoTests.separar` |
| 25.3 | `RemixCore/Audio/GerenciadorDePesos.swift` | `GerenciadorDePesosTests` (9) |
| 25.4 | `RemixCore/Audio/Separador.swift`, `State/Pipeline.swift`, `State/FilaDeJobs.swift`, `RemixStudio/State/EstudioStore.swift`, `Views/Fonte/FonteView.swift`, `Views/Shell/JanelaPrincipalView.swift` | `PipelineTests` (`separar`, `separacaoNativa`, `separadores`, `stemsProntosDoUVR`) |
| 25.5 | `RemixStudio/Views/Ajustes/Separacao.swift`, `AjustesView.swift` | build |
| 25.6 | `Tests/RemixMotorTests/SeparacaoTests.swift` (`SeparacaoLentaTests`), metas no `manifesto.json` | `REMIX_TESTES_LENTOS=1` |
| 25.7 | `Tests/RemixMotorTests/MedicaoTests.swift` (`medirSeparacao`, `PipelineSemRedeTests`) | `REMIX_MEDIR=1`, `REMIX_TESTES_LENTOS=1` |
| 25.8 | `Tests/RemixMotorTests/AudicaoTests.swift` (`prepararAudicaoDaFase6`), `scripts/fase6_render_python_sem_sirene.py` | `REMIX_AUDICAO=1` |

**25.1, patches.** Registrados em `Vendor/VENDOR.md` ("Patches locais do demucs.cpp").
- Patch 1: o `rand() % max_shift` das duas `shift_inference` virou um `std::mt19937` local com a semente padrão. O deslocamento fica fixo em 8.912 amostras (0,202 s) para toda música e todo segmento. TDD: o teste de determinismo reprovou com o `rand()` (1 e 2 segmentos) e passou depois.
- Patch 2: nenhuma linha do `src/` muda. O cancelamento lança `remix::Cancelado` de dentro do callback de progresso (cerca de 40 chamadas por trecho de 7,8 s). Conferi que o `src/` não tem `catch` nem `noexcept` nesse caminho e que todo buffer é RAII. Cada segmento roda numa thread que captura a exceção e a devolve depois do `join`.

**25.2, motor.**
- `rm_separar` carrega os pesos (`load_demucs_model`), recusa arquivo que não abre, que o demucs.cpp não aceita ou que não é de 4 stems (`RM_ERRO_ARQUIVO`), e exige mix selado, estéreo, a 44.100 Hz (`RM_ERRO_ENTRADA`). Erro ou cancelamento deixam os 4 stems `NULL`.
- 1 segmento: `demucs_inference` na música inteira, como `cli-apps/demucs.cpp`. N segmentos: o `threaded_inference.hpp` (0,75 s de sobreposição, a primeira amostra repetida no início, zeros no fim, as mesmas rampas e a mesma normalização), juntando os segmentos em ordem.
- Música curta usa menos segmentos: cada um precisa de 1,5 s, e o último de 0,75 s (`segmentosEfetivos`), senão o recorte e a rampa do original leem fora do vetor.
- Progresso: a média das frações dos segmentos, com o limite de ~20 por segundo do `Progresso`.
- Silêncio (ou sinal constante) dá 4 stems de zero: o `demucs_inference` divide pelo desvio-padrão sem o `+ 1e-8` do Python e daria NaN.

**25.3, pesos.** `PesoDoModelo` (arquivo, tamanho, SHA-256 e a URL do dataset `Retrobear/demucs.cpp`), `SituacaoDoPeso` (ausente, verificado, corrompido) e `GerenciadorDePesos` em `Application Support/RemixStudio/Modelos/`.
- Download por `URLSession` para um temporário em `Modelos/`; tamanho e SHA-256 (CryptoKit, blocos de 1 MiB) conferidos antes de pôr no lugar. Qualquer falha apaga o temporário, e pesos bons que já estavam lá não são trocados por um download ruim.
- Mensagens: "Os pesos baixados não conferem (SHA-256). Nada foi salvo.", "Sem conexão para baixar os pesos. Use stems prontos ou tente de novo." e "Não foi possível baixar os pesos (HTTP <código>). Use stems prontos ou tente de novo.".
- Arquivo local: aceito com o hash fixado ou um da tabela "Hashes aceitos" do `VENDOR.md` (hoje, só o fixado; um teste confere que código e tabela batem). Os pesos da tarefa 2.10 (`.stems/referencias/pesos/`) têm o hash fixado e foram usados assim.
- Nenhum teste usa a rede: o download é sempre um `URLProtocol` simulado.

**25.4, separadores.** `Separador`, `Stems`, `PastaDeStems` ("Falta …/vocals.wav (drums.wav é opcional)") e `SeparadorNativo`: decodifica, converte para 44.100 Hz estéreo (soxr), separa e grava os 4 stems em float32 numa pasta temporária renomeada no fim.
- Pipeline: stems prontos, depois `htdemucs-cpp/<chave>`, depois `htdemucs/<chave>`; sem nenhum, ou com "Separar de novo", a separação nativa, com "Separando stems com Demucs (pode levar alguns minutos na CPU)..." e o progresso na faixa de 5–35%.
- Sem pesos verificados, o pipeline só baixa com `permitirDownloadDosPesos`; senão termina com "Baixar os pesos do htdemucs, 84 MB, do Hugging Face?". O `EstudioStore` faz essa pergunta antes de enfileirar o job e, com "Baixar", segue com a permissão.
- Stems prontos só com `vocals.wav` e `instrumental.wav` (o caso do UVR): testado no pipeline inteiro, com a harmonia do HPSS do instrumental gravada como `harmonia.wav`.

**25.5, Ajustes ▸ Separação.** Situação (verificados, corrompidos, ausentes), pasta, Baixar (com a mesma pergunta), Verificar, "Usar um arquivo local…", Apagar (com confirmação) e "Threads da separação" (1, 2, 4 ou 8, guardado no `UserDefaults`, com os números medidos de tempo e memória no texto de ajuda).

## SNR por música e meta (25.6)

Opções padrão do app (1 segmento, BLAS multithread). Referência: nas reais, os stems do Demucs 4.1.0 em `.stems/htdemucs/` (PCM_16, `--clip-mode rescale`, deslocamento aleatório, GPU pelo MPS); na sintética, os stems do gerador da GUI, que são os que o Python usa para ela. Meta = SNR observada − 10·log10(4) dB (critério 47.2), arredondada para baixo em 0,1 dB; o design não tem piso para a separação. Registradas em `Tests/Referencias/manifesto.json` e `scripts/captura/tolerancias_definitivas.json` (`primitivas.separacao`).

| Música | Stem | SNR (dB) | meta | SNR com ganho (dB) | meta |
|---|---|---|---|---|---|
| Sintética (108,8 s) | drums | 20,28 | 14,2 | 20,30 | 14,2 |
| | bass | 14,97 | 8,9 | 15,16 | 9,1 |
| | other | 2,76 | −3,3 | 3,74 | −2,3 |
| | vocals | −0,01 | −6,1 | 0,00 | −6,1 |
| Guess (143,4 s) | drums | 8,00 | 1,9 | 26,09 | 20,0 |
| | bass | 14,52 | 8,5 | 28,93 | 22,9 |
| | other | 14,92 | 8,8 | 15,61 | 9,5 |
| | vocals | 14,82 | 8,8 | 20,68 | 14,6 |
| Hot & Sexy (189,5 s) | drums | 10,05 | 4,0 | 22,25 | 16,2 |
| | bass | 21,22 | 15,1 | 21,23 | 15,2 |
| | other | 16,92 | 10,8 | 17,48 | 11,4 |
| | vocals | 24,03 | 18,0 | 24,68 | 18,6 |

Por que há duas colunas: o Python reescalou para o pico 0,9901 (1/1,01) todo stem que passaria de 0 dBFS. Isso pegou os 4 stems de Guess e drums, other e vocals de Hot & Sexy. O ganho de mínimos quadrados medido (0,717 a 0,995) bate com o previsto pelo pico do stem nativo (0,741 a 1,0). Os stems nativos ficam em float32, sem reescala (diferença já registrada no design, R15).

Na sintética, o htdemucs não reconhece a "voz" do gerador (SNR de cerca de 0 dB) e põe pouco no other. A meta só protege contra regressão.

Ordem do teste: os testes de separação (`sintetica`, `real`) separam e gravam o observado; `metas` relê os stems gravados e confere as duas metas. Na primeira rodada não havia meta: calibrei com essa rodada e rodei `metas` sozinho depois (13 s, sem separar de novo), verde.

## Tempo e memória (25.7)

60 s de Guess (60–120 s), `REMIX_MEDIR=1`, rodando sozinho. Pico de `phys_footprint` amostrado a cada 20 ms durante cada separação.

| Segmentos | BLAS | Tempo | s por s de música | Pico (início → pico) |
|---|---|---|---|---|
| 1 | multithread | 119,9 s | 2,00 | 261 → 4.211 MB |
| 1 | uma thread | 344,4 s | 5,74 | 803 → 3.937 MB |
| 2 | multithread | 150,4 s | 2,51 | 802 → 5.956 MB |
| 2 | uma thread | 122,7 s | 2,05 | 767 → 6.063 MB |
| 4 | multithread | 97,2 s | 1,62 | 754 → 9.541 MB |
| 4 | uma thread | 94,8 s | 1,58 | 650 → 10.070 MB |
| 8 | multithread | 113,6 s | 1,89 | 653 → 13.549 MB |
| 8 | uma thread | 94,2 s | 1,57 | 1.786 → 13.593 MB |

- Decisão: o padrão é 1 segmento com o BLAS multithread. Os segmentos em paralelo ganham no máximo 21% de tempo e custam 2,3 a 3,2 vezes a memória. Num Mac de 16 GB, 8 segmentos chegam a 13,6 GB.
- Com 1 segmento, o BLAS multithread é 2,9 vezes mais rápido que o de uma thread. Com 2 ou mais segmentos, as threads do Accelerate disputam com as dos segmentos (R5): o BLAS de uma thread empata ou ganha.
- Músicas inteiras nos testes lentos (padrão, com gravação dos WAV): sintética 238 a 250 s (2,2 a 2,3 s/s, parte em paralelo com o teste sem rede), Guess 297 s (2,07 s/s), Hot & Sexy 411 s (2,17 s/s).
- Python, da linha de base: 12,3 s para Guess inteira, na GPU (MPS), com RSS máximo de 1.352 MB. O nativo na CPU é cerca de 24 vezes mais lento.
- Sem rede: `PipelineSemRedeTests` rodou o pipeline completo de 40 s da música de teste em 119,5 s, com os pesos em `Modelos/` e uma sessão de rede que falha e conta: 0 requisições.

## Sessões ABX da Fase 6 (25.8)

Regra do usuário: nenhuma seção com "sirene". Os dois lados de cada sessão usam a mesma cópia do plano do job sem "sirene" (5 tiradas em Guess, 4 em Hot & Sexy). O lado do Python foi renderizado de novo com a `.venv` atual, sem Gemini, sem rede e sem ler o `.env`, pelo mesmo caminho que reproduziu bit a bit os `remix.wav` dos jobs na captura (`scripts/fase6_render_python_sem_sirene.py`). O teste confere que a cópia do Python e a do Swift são iguais e que nenhuma seção tem sirene. Não foi preciso escolher trechos sem sirene.

| Música | Comparação | Sessão | Semente | Linha de base | Candidata | Trechos |
|---|---|---|---|---|---|---|
| Guess | stems | `68CB9DFE-8A4F-4F05-8F67-0A03CF00CC93` | 20261206 | nativo v1, stems do Python | nativo v1, stems htdemucs-cpp | build 80–88 s, drop 88–104 s |
| Guess | completo | `70DED7C5-879C-4EB9-8D39-A8F804D4BE63` | 20261207 | Python sem sirene | v1 todo nativo | build 80–88 s, drop 88–104 s |
| Hot & Sexy | stems | `43B585A4-4193-4FEF-9E0A-8A54AD7E66FF` | 20261208 | nativo v1, stems do Python | nativo v1, stems htdemucs-cpp | build 16–32 s, drop 32–48 s |
| Hot & Sexy | completo | `3955B446-7C86-4810-AF97-F10907890631` | 20261209 | Python sem sirene | v1 todo nativo | build 16–32 s, drop 32–48 s |

- "stems": mesmo plano e mesma análise (a do Python, a das Fases 3 e 4); só os stems mudam.
- "completo": separação, análise (do MP3 e dos stems nativos) e render nativos. A cópia do plano passou na validação com a análise toda nativa.
- 8 ensaios por sessão (2 pares × 3 repetições + 2 controles), no armazém da tela A/B (`~/Library/Application Support/RemixStudio/AB/`). Resumo em `~/Library/Caches/RemixStudio/audicao/sessoes-fase6.json`; os WAV em `audicao/<musica>/` (`python_sem_sirene.wav`, `fase6_*.wav`, `plano_sem_sirene.json`).

## Desvios do design

- `rm_separar` ganhou `opcoes_json` (segmentos e BLAS) e a ABI foi para 2. A Função 3 do design não tinha opções; sem elas, o número de threads de Ajustes ▸ Separação exigiria recriar o motor.
- Os segmentos rodam em threads próprias, uma por segmento como o `threaded_inference.hpp`, com pilha de 64 MB e a QoS do motor, e não no pool do `RMMotor` (as threads do pool e do GCD têm 512 KB de pilha).
- O padrão de 1 segmento veio da medição. Os segmentos em paralelo continuam disponíveis (2, 4 e 8).
- Na sintética, "os stems do Python" são os do gerador, porque o Python nunca rodou o Demucs nela para o app.

## Comandos

```
cd macos/RemixStudio
export TMPDIR=/Users/thiagosouza/remix-llm/.build/tmp
swift build --disable-sandbox --build-tests
swift test --disable-sandbox --filter "SeparacaoComPesosTests|SeparacaoEntradasTests|GerenciadorDePesosTests|PipelineTests|CancelamentoTests"
REMIX_TESTES_LENTOS=1 swift test --disable-sandbox --filter "SeparacaoLentaTests/(sintetica|real)|PipelineSemRedeTests"   # ~20 min
REMIX_TESTES_LENTOS=1 swift test --disable-sandbox --filter "SeparacaoLentaTests/metas"
REMIX_MEDIR=1 swift test --disable-sandbox --filter "MedicaoDoRenderTests/medirSeparacao"                             # ~19 min
cd ../.. && .venv/bin/python -I scripts/fase6_render_python_sem_sirene.py                                             # lado Python sem sirene
cd macos/RemixStudio && REMIX_AUDICAO=1 swift test --disable-sandbox --filter "AudicaoTests/prepararAudicaoDaFase6"
```

## Resultado do swift test

Uma rodada da suíte inteira bastou (`swift test --disable-sandbox`, 16:57 a 17:09, log em `.build/tmp/f6_suite1.log`):

| Alvo | Testes | Suítes | Resultado | Tempo |
|---|---|---|---|---|
| RemixMotorTests | 190 | 48 | verde | 525 s |
| RemixCoreTests | 162 | 33 | verde | 178 s |

- Pulados, por variável de ambiente: as suítes de `REMIX_TESTES_LENTOS`, `REMIX_MEDIR`, `REMIX_AUDICAO` e `REMIX_TESTE_GEMINI`.
- Com os pesos locais presentes, as separações curtas rodam na suíte normal: `SeparacaoComPesosTests`, `CancelamentoTests.separar` e `PipelineTests.separacaoNativa`. Num clone limpo, sem `.stems/`, elas ficam desligadas.
- Testes lentos, uma rodada cada: `SeparacaoLentaTests/(sintetica|real)` e `PipelineSemRedeTests` verdes (1.220 s); `SeparacaoLentaTests/metas` verde depois da calibração (13 s); `medirSeparacao` (1.138 s) e `prepararAudicaoDaFase6` (70 s) verdes.

## O que espera o usuário

1. **25.9:** fazer as 4 sessões ABX acima na tela A/B (menu Qualidade ▸ Teste A/B…, ⌘⇧B) e trazer o resumo. Sem isso, o critério "ABX sem distinção nas duas comparações" da 26 não fecha.
2. **26:** checkpoint da Fase 6, depois da 25.9.
3. Da Fase 5, ainda abertas: 23.2 (chave do Gemini), 23.3 (sessões reais, custam dinheiro), 23.4 e o checkpoint 24.

## Riscos

- **Memória.** O padrão chega a 4,2 GB de pico. Com 8 threads foram 13,6 GB num Mac de 16 GB, e o sistema ficou com 4,4 GB de swap depois. O app não estima nem limita a memória da separação: só um `std::bad_alloc` vira `RM_ERRO_MEMORIA`.
- **Velocidade.** Cerca de 2 s por segundo de música no padrão: Guess em 5 min, Hot & Sexy em 7 min. O Python levava 12 s na GPU. Cada música só é separada uma vez (cache), mas a primeira separação é lenta.
- **SNR simples baixa** onde o Python reescalou os stems (drums de Guess, 8,0 dB). A fidelidade aparece na SNR com ganho. Os stems nativos ficam mais altos que os do Python; a sessão ABX "stems" mede se isso se ouve no remix.
- **Sintética.** A "voz" do gerador não sai no stem vocals (SNR de 0 dB). O teste da sintética não diz nada sobre a separação da voz.
- **TDD.** O patch 1 teve o vermelho visto antes. No `GerenciadorDePesos`, a primeira rodada reprovou 5 testes por um defeito real (fim de arquivo), consertado depois; mas o código foi escrito logo em seguida aos testes, sem um vermelho de compilação antes. No pipeline, código e teste novos entraram no mesmo passo, sem ver o teste reprovar.
- **Telas sem clique.** Ajustes ▸ Separação, a pergunta do download e "Separar de novo" só passaram pelo build. Não abri o app nem cliquei nelas.
- **Download real.** Só o `URLProtocol` simulado foi testado. A URL do Hugging Face e o progresso com um servidor de verdade não foram conferidos.
- **Saída no stdout.** O demucs.cpp imprime cerca de 10 linhas ao carregar os pesos e uma por trecho de 7,8 s. Não mexi (não é um dos dois patches).
- **Efeitos na máquina.** Ficaram cerca de 764 MB em `~/Library/Caches/RemixStudio/audicao/fase6/` (stems nativos das 3 músicas e cópias clonadas dos pesos), cerca de 260 MB de WAV em `audicao/guess/` e `audicao/hot-sexy/` (`python_sem_sirene.wav`, `fase6_*.wav`) e 4 sessões ABX (56 MB) em `~/Library/Application Support/RemixStudio/AB/`. Para apagar depois da 25.9: `rm -r ~/Library/Caches/RemixStudio/audicao/fase6 ~/Library/Caches/RemixStudio/audicao/*/fase6_*` e as 4 pastas de sessão pelos ids acima. Os `*sem_sirene*` ficam (achado F6 da revisão, corrigido em `fase6-correcoes.md`).
- **ABI 2.** `rm_separar` mudou de assinatura (era um stub). Nada fora do pacote usa a ABI.

## Commits

No `main`, sem push, com `git add` por caminho (sem `.kiro/settings/`, sem pesos, stems ou WAV):

| Commit | Mensagem |
|---|---|
| `0291e92` | feat: separação nativa com o demucs.cpp, pesos verificados e sessões ABX da Fase 6 (tasks 25.1-25.8) |

Este relatório entrou no `0291e92`. O hash acima vem num commit `docs:` logo depois, como nas fases anteriores.
