# Código de terceiros vendorizado

Cada item abaixo foi copiado como veio, sem edições, para a pasta indicada. Os arquivos que este projeto acrescentou estão
listados em "Acrescentado". Qualquer patch futuro entra aqui, com o motivo, antes de ser aplicado.

| Item | Versão | Origem | Licença | Alvo SwiftPM |
|---|---|---|---|---|
| Rubber Band | v3.3.0, commit `2be46b0dffb13273a67396c77bc9278736bb03d2` | https://github.com/breakfastquay/rubberband | GPL-2.0-or-later (`COPYING`) | `CRubberBand` |
| libsoxr | `0.1.3-14-ga66f3ee` (`a66f3eeeeb62a32403ff143b756eed92b1ec6b62`) | https://github.com/dofuuz/soxr (o fork que o python-soxr 1.1.0 usa) | LGPL-2.1 (`LICENCE`, `COPYING.LGPL`) | `CSoxr` |
| demucs.cpp | commit `4edae497a114de1ccb17ac9b4a2b8fc0144714d7` | https://github.com/sevagh/demucs.cpp | MIT (`LICENSE`) | `CDemucs` |
| Eigen (submódulo do demucs.cpp) | commit `dd8c71e62852b2fe429edb6682ac91fd1c578a26` | https://gitlab.com/libeigen/eigen | MPL-2.0 (`vendor/eigen/COPYING.MPL2`; alguns arquivos BSD, Apache e MINPACK, ver `COPYING.*`) | parte do `CDemucs` |

Patches: os dois do demucs.cpp (tarefa 25.1), descritos em "Patches locais do demucs.cpp" abaixo. Nenhum outro arquivo vendorizado foi editado.

## Rubber Band v3.3.0 (`rubberband-3.3.0/`)

- Copiado: `rubberband/` (cabeçalhos públicos), `src/` sem `test/` e `jni/`, `single/`, `COPYING`, `README.md`, `CHANGELOG`.
- Build: arquivo único `single/RubberBandSingle.cpp`, com as defines que o `setup.py` do pedalboard 0.9.26 usa no macOS
  (`ALREADY_CONFIGURED`, `USE_BQRESAMPLER=1`, `NO_THREADING`, `HAVE_VDSP=1`, `MACOS=1`, `NOMINMAX`) e o framework Accelerate (FFT vDSP).
- Cabeçalhos públicos em `rubberband/`; o código do motor inclui `"RubberBandStretcher.h"`.

## libsoxr `0.1.3-14-ga66f3ee` (`soxr-a66f3ee/`)

- Copiado: `src/` (sem os `.pc.in`), `LICENCE`, `COPYING.LGPL`, `README`, `NEWS`.
- Acrescentado: `include/soxr-config.h` (escrito à mão, no lugar do arquivo que o CMake gera) e `include/soxr.h` (atalho de uma linha para `../src/soxr.h`).
- Fontes compiladas, as do `src/CMakeLists.txt` para arm64: `soxr, data-io, dbesi0, filter, fft4g64, cr, cr32, fft4g32, cr64, vr32` e, do núcleo SIMD de 32 bits, `cr32s, pffft32s, util32s`. Ficam de fora `soxr-lsr.c` (ligações `libsamplerate`), `avfft*`, `vr-coefs.c` (gerador, o `vr-coefs.h` já vem pronto) e os arquivos `cr64s`, `pffft64s`, `util64s`.
- Define: `SOXR_LIB`. Flags: `-O2`. Sem OpenMP.

## demucs.cpp `4edae49` com Eigen `dd8c71e` (`demucs.cpp-4edae49/`)

- Copiado: `src/`, `LICENSE`, `README.md`, e do Eigen `Eigen/` e `unsupported/Eigen/` mais os `COPYING.*` (sem testes, documentação nem benchmarks do Eigen). Não vêm o libnyquist, o googletest, os aplicativos de linha de comando nem o submódulo `vendor/demucs`.
- Build: `src/*.cpp` com `EIGEN_USE_BLAS`, `NDEBUG`, `-O3` e o framework Accelerate (BLAS). O CMake do demucs.cpp usa `-Ofast -march=native`; aqui fica `-O3`, sem `-Ofast`, para o resultado não depender de reassociação de ponto flutuante. A diferença vai aparecer na tarefa 25.6 (SNR contra os stems do Python).
- O código do motor (`RemixMotor`) enxerga o Eigen por `.headerSearchPath("../../Vendor/demucs.cpp-4edae49/vendor/eigen")` e usa as mesmas `EIGEN_USE_BLAS` e `NDEBUG`.

### Patches locais do demucs.cpp (tarefa 25.1)

**Patch 1: semente fixa do deslocamento (`src/model_apply.cpp`, nas duas `shift_inference`, a do htdemucs e a do v3).**
O `shift_inference` sorteia o deslocamento da equivariância com o `rand()` global. Duas separações da mesma música no mesmo processo
saíam diferentes (o `rand()` avança), e segmentos em threads paralelas disputavam o estado dele. O teste
`SeparacaoComPesosTests.determinismo` reprovou assim antes do patch, com 1 e com 2 segmentos.

```diff
-    int offset = rand() % max_shift;
+    // remix-llm, patch 1 (Vendor/VENDOR.md): semente fixa no lugar do rand() global, para a mesma musica gerar os mesmos
+    // stems e para segmentos em threads paralelas nao disputarem o estado do rand()
+    std::mt19937 shift_rng(std::mt19937::default_seed);
+    int offset = static_cast<int>(shift_rng() % static_cast<unsigned int>(max_shift));
```

O gerador é local a cada chamada, então todo segmento recebe o mesmo deslocamento: o primeiro valor do `std::mt19937` com a semente
padrão (5489), que o padrão C++ fixa (3.499.211.612), módulo 22.050 = **8.912 amostras** (0,202 s). O Demucs em Python sorteia com
`random.randint(0, max_shift)` sem semente, então os stems do Python em `.stems/htdemucs/` vieram de um deslocamento desconhecido.

**Patch 2: cancelamento por exceção lançada do callback de progresso (nenhuma linha do `src/` muda).**
O motor cancela lançando `remix::Cancelado` de dentro do `ProgressCallback` que o `demucs_inference` recebe (cerca de 40 chamadas por
trecho de 7,8 s: 26 em `model_inference.cpp` e 13 em `crosstransformer.cpp`, contando o ramo que o htdemucs executa). Conferido no `4edae49`: não há `catch` nem `noexcept` em `src/`,
o modelo é lido por referência constante e todo buffer do caminho (`demucs_segment_buffers`, `stft_buffers`, tensores do Eigen) é
local e RAII, então a exceção sobe até o motor sem vazar memória nem deixar estado pela metade. Cada segmento roda numa thread
própria, que captura a exceção e a devolve depois do `join` (`Sources/RemixMotor/separacao/separacao.cpp`). Se uma atualização do
demucs.cpp passar a capturar exceções ou a marcar funções `noexcept` nesse caminho, este patch passa a exigir código; o teste
`CancelamentoTests.separar` reprova nesse caso.

**Não mudado, de propósito.** O `src/` escreve no `stdout` (carga dos pesos e uma linha por trecho de 7,8 s) e chama `std::exit(1)` se uma
dimensão do modelo for ímpar (`crosstransformer.cpp`, `layers.cpp`), o que não acontece com os pesos do htdemucs. O `load_demucs_model`
não fecha o arquivo quando um tensor falha; os pesos só chegam ao parser depois de conferidos por tamanho e SHA-256.

### Hashes aceitos para os pesos do htdemucs (`GerenciadorDePesos`)

Um arquivo local (Ajustes ▸ Separação ▸ "Usar um arquivo local…") é aceito se tiver o hash fixado no código ou um hash desta tabela.
O teste `GerenciadorDePesosTests.hashesDoVendor` confere que o código e esta tabela têm os mesmos valores.

| Arquivo | Bytes | SHA-256 | Origem |
|---|---|---|---|
| `ggml-model-htdemucs-4s-f16.bin` | 83.994.361 | `72b17c42d308982ddb5069bc3bf48b81a5aac4cb6516e4366c0fa7cef6df0064` | Hugging Face (`Retrobear/demucs.cpp`) e gerado na tarefa 2.10 (`.stems/referencias/pesos/pesos.json`): os dois iguais |

## Respostas dos spikes da Fase 2

**R3, libsoxr sem CMake.** O build fecha. O `soxr-config.h` à mão reproduz o que o CMake gera em arm64: NEON sem flags especiais (o `FindSIMD32.cmake` aceita `" "` em aarch64), os núcleos `cr32`, `cr32s`, `cr64` e `vr32` e PFFFT no núcleo SIMD. O núcleo `cr64s` **não existe em ARM**: o `FindSIMD64.cmake` só testa AVX, então o CMake desliga `WITH_CR64S`, e a config à mão faz o mesmo. A receita HQ do librosa (precisão de 20 bits, float32) usa o caminho de 32 bits (`cr32s`, escolhido em tempo de execução por `should_use_simd32()`, que em arm64 devolve verdadeiro). Decisão: **usar a libsoxr vendorizada; o sinc próprio da tarefa 6.4 não é necessário**. **Medido na tarefa 6.4: a saída é bit a bit igual à do python-soxr 1.1.0** (`librosa.resample(res_type="soxr_hq")`) em 10 casos de taxas de 22.050 a 96.000 Hz e 1 a 3 canais (erro relativo 0,0), apesar do `-ffp-contract` padrão do clang no `CSoxr`.

**R10, o scanner do SwiftPM e os módulos Clang dos alvos C++.** Com `publicHeadersPath: "src"` no `CDemucs` e `"rubberband"` no `CRubberBand`, o `swift build` e o `swift test` compilam o Swift sem tentar montar módulos Clang desses alvos: só o `RemixMotor` (cujo único cabeçalho público, `remix_motor.h`, é C) é importado pelo Swift. Os módulos que o build precompila são os do SDK (`_Builtin_*`, `_DarwinFoundation*`). **Não foi preciso um module map próprio.** Atenção: se algum dia um arquivo Swift fizer `import CDemucs` (ou `CRubberBand`), o scanner vai tentar montar o módulo, e aí vale trocar o `publicHeadersPath` por um module map à mão.

**Efeito do `-O2` no tempo de build do debug.** Build limpo (`rm -rf .build && swift build`, M4): 10,4 s com todas as `unsafeFlags` de otimização em `-O0` e 11,7 s com `-O2` (motor, Rubber Band e soxr) e `-O3` (demucs.cpp): +12%, desprezível. Mantém-se otimizar o C++ também no debug.
