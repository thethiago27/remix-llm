/* soxr-config.h escrito à mão para este pacote (Apple Silicon, sem CMake).
 * Reproduz o que o CMake gera para libsoxr 0.1.3-14-ga66f3ee em arm64 com os padrões do projeto:
 *   - NEON sem flags especiais (FindSIMD32/FindSIMD64 aceitam " " em aarch64);
 *   - os núcleos cr32, cr32s, cr64 e vr32 (o cr64s não existe em ARM); PFFFT no lugar da FFT4G no núcleo SIMD;
 *   - sem libavcodec, sem OpenMP (o clang da Apple não traz), sem as ligações `libsamplerate` (soxr-lsr).
 * Licença deste arquivo: LGPL v2.1, como o resto da libsoxr (ver ../LICENCE). */

#if !defined soxr_config_included
#define soxr_config_included

#define AVCODEC_FOUND 0
#define AVUTIL_FOUND 0
#define WITH_PFFFT 1

#define HAVE_FENV_H 1
#define HAVE_STDBOOL_H 1
#define HAVE_STDINT_H 1
#define HAVE_GETAUXVAL 0
#define HAVE_LRINT 1
#define HAVE_BIGENDIAN 0

#define WITH_CR32 1
#define WITH_CR32S 1
#define WITH_CR64 1
#define WITH_CR64S 0  /* FindSIMD64.cmake não ativa o núcleo SIMD de 64 bits em ARM (só AVX no x86) */
#define WITH_VR32 1

#define WITH_HI_PREC_CLOCK 1
#define WITH_FLOAT_STD_PREC_CLOCK 0
#define WITH_DEV_TRACE 1

#endif
