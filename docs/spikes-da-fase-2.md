# Spikes da Fase 2 (app-nativo-macos): respostas medidas

Registro das perguntas em aberto do design que a Fase 2 respondeu. O detalhe de R3 e R10 também está em `macos/RemixStudio/Vendor/VENDOR.md`.

## R2: decodificação de MP3 pelo AVFoundation contra o libsndfile

Medido em 28/11/2026 nas quatro músicas das sessões da GUI (Guess, Hot & Sexy, Danceteria e I'm your girl right), com `MotorNativo.decodificar`
(AVAudioFile, float32 não intercalado) contra os 2 s iniciais e a contagem de amostras que o libsndfile 1.2.2 (via soundfile 0.14) devolveu
(`.stems/referencias/<musica>/decodificacao*.{json,npy}`).

| | Resultado |
|---|---|
| Número de amostras decodificadas | **igual** ao do libsndfile nas quatro músicas (diferença 0). O `AVAudioFile.length` já vem certo, ao contrário do `info.frames` do libsndfile, que passa em 5.440 a 8.946 amostras |
| Taxa e canais | iguais (44.100 Hz, estéreo) |
| Correlação cruzada dos 2 s iniciais (mono) | 0,99999996 a 0,9999999997 |
| Deslocamento | **constante de −529 amostras (12 ms)** nas quatro: `avf[j] = libsndfile[j + 529]`, ou seja, o AVFoundation já descarta o atraso do decodificador MP3 e o libsndfile o mantém. Como o total é igual, as últimas 529 amostras também diferem entre os dois (o que cada um coloca no fim não foi medido) |

Consequência: se a análise nativa usar a saída do AVFoundation sem ajuste, os inícios de compasso saem cerca de 12 ms mais cedo que os da referência, que
decodificou com o libsndfile. A tolerância de "inícios de compasso" das músicas reais (mediana de 2 ms, tabela "Tolerâncias") não passa com isso.
Decisão para a Fase 4 (porta da análise): reproduzir o alinhamento do libsndfile na decodificação (acrescentar 529 amostras de silêncio no início e
descartar 529 do fim, só para MP3), ou compensar os 529 ao comparar. Para WAV, FLAC e AIFF não há deslocamento.

## R3: libsoxr sem CMake

O build fecha e a saída é **bit a bit igual** à do python-soxr 1.1.0 (erro relativo 0,0 em 10 casos de taxas de 22.050 a 96.000 Hz e de 1 a 3 canais).
Não há necessidade do sinc próprio. Ver `Vendor/VENDOR.md`.

## R10: scanner do SwiftPM e módulos Clang dos alvos C++

Não tenta montar módulos Clang dos alvos C++ enquanto o Swift não faz `import` deles. Ver `Vendor/VENDOR.md`.

## Conversão float para PCM do libsndfile

A documentação do libsndfile sugere `lrint(x * 0x7FFF)`, e o design cita isso. O libsndfile 1.2.2 do soundfile 0.14 faz outra coisa: converte para int32 com
`lrint(x * 2^31)` (saturado) e desloca com `>> 16` (PCM_16) ou `>> 8` (PCM_24). Medido contra `sf.write` em 900 mil amostras aleatórias e nos casos de
borda: 0 divergências. É o que `rm_audio_gravar_wav` implementa, e é o que a música de teste precisa (hash do WAV em PCM_16). Efeitos visíveis:
valores negativos minúsculos viram −1 (`floor`), e em 24 bits a transição acontece 2⁻⁹ abaixo do inteiro.
