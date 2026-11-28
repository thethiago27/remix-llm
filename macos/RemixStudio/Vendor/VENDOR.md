# Código de terceiros vendorizado

Cada item abaixo foi copiado como veio, sem edições, para a pasta indicada. Os arquivos que este projeto acrescentou estão
listados em "Acrescentado". Qualquer patch futuro entra aqui, com o motivo, antes de ser aplicado.

| Item | Versão | Origem | Licença | Alvo SwiftPM |
|---|---|---|---|---|
| Rubber Band | v3.3.0, commit `2be46b0dffb13273a67396c77bc9278736bb03d2` | https://github.com/breakfastquay/rubberband | GPL-2.0-or-later (`COPYING`) | `CRubberBand` |
| libsoxr | `0.1.3-14-ga66f3ee` (`a66f3eeeeb62a32403ff143b756eed92b1ec6b62`) | https://github.com/dofuuz/soxr (o fork que o python-soxr 1.1.0 usa) | LGPL-2.1 (`LICENCE`, `COPYING.LGPL`) | `CSoxr` |
| demucs.cpp | commit `4edae497a114de1ccb17ac9b4a2b8fc0144714d7` | https://github.com/sevagh/demucs.cpp | MIT (`LICENSE`) | `CDemucs` |
| Eigen (submódulo do demucs.cpp) | commit `dd8c71e62852b2fe429edb6682ac91fd1c578a26` | https://gitlab.com/libeigen/eigen | MPL-2.0 (`vendor/eigen/COPYING.MPL2`; alguns arquivos BSD, Apache e MINPACK, ver `COPYING.*`) | parte do `CDemucs` |

Patches: **nenhum**. (Os dois patches do demucs.cpp, semente fixa do deslocamento e cancelamento, entram na tarefa 25.1.)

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

## Respostas dos spikes da Fase 2

**R3, libsoxr sem CMake.** O build fecha. O `soxr-config.h` à mão reproduz o que o CMake gera em arm64: NEON sem flags especiais (o `FindSIMD32.cmake` aceita `" "` em aarch64), os núcleos `cr32`, `cr32s`, `cr64` e `vr32` e PFFFT no núcleo SIMD. O núcleo `cr64s` **não existe em ARM**: o `FindSIMD64.cmake` só testa AVX, então o CMake desliga `WITH_CR64S`, e a config à mão faz o mesmo. A receita HQ do librosa (precisão de 20 bits, float32) usa o caminho de 32 bits (`cr32s`, escolhido em tempo de execução por `should_use_simd32()`, que em arm64 devolve verdadeiro). Decisão: **usar a libsoxr vendorizada; o sinc próprio da tarefa 6.4 não é necessário**. **Medido na tarefa 6.4: a saída é bit a bit igual à do python-soxr 1.1.0** (`librosa.resample(res_type="soxr_hq")`) em 10 casos de taxas de 22.050 a 96.000 Hz e 1 a 3 canais (erro relativo 0,0), apesar do `-ffp-contract` padrão do clang no `CSoxr`.

**R10, o scanner do SwiftPM e os módulos Clang dos alvos C++.** Com `publicHeadersPath: "src"` no `CDemucs` e `"rubberband"` no `CRubberBand`, o `swift build` e o `swift test` compilam o Swift sem tentar montar módulos Clang desses alvos: só o `RemixMotor` (cujo único cabeçalho público, `remix_motor.h`, é C) é importado pelo Swift. Os módulos que o build precompila são os do SDK (`_Builtin_*`, `_DarwinFoundation*`). **Não foi preciso um module map próprio.** Atenção: se algum dia um arquivo Swift fizer `import CDemucs` (ou `CRubberBand`), o scanner vai tentar montar o módulo, e aí vale trocar o `publicHeadersPath` por um module map à mão.

**Efeito do `-O2` no tempo de build do debug.** Build limpo (`rm -rf .build && swift build`, M4): 10,4 s com todas as `unsafeFlags` de otimização em `-O0` e 11,7 s com `-O2` (motor, Rubber Band e soxr) e `-O3` (demucs.cpp): +12%, desprezível. Mantém-se otimizar o C++ também no debug.
