# tools/treino-bnns: os modelos da F-SAT-NEURAL

Licença MIT. Tarefa 47.9, design de 09/12/2026 (`docs/superpowers/specs/2026-12-09-evolucoes-arquiteturais-design.md`, Frente E3).

Aqui se treinam e se exportam os três perfis de saturação neural do motor: `calor`, `fita` e `clube`. Cada um é uma TCN causal pequena
(34.850 parâmetros, uns 228 KB compilado) que o motor roda pelo BNNS Graph do Accelerate, sem dependência nova no app. Nada daqui entra no
build do SwiftPM.

## O contrato com o motor (`contrato.py`)

- Interface: `audio` [1, 1, 2048] e `drive` [1, 1, 1] entram, `saida` [1, 1, 2048] sai. Tudo float32 a 44.100 Hz.
- O campo receptivo vai até 513 amostras. O motor roda em overlap-save com 512 amostras de histórico (`efeitos/saturacao_bnns.cpp`), e um
  modelo que lembre mais que isso erra em silêncio nas fronteiras dos blocos. O construtor da TCN (`modelo.py`) recusa uma arquitetura
  assim.
- O nível de entrada: o motor põe o bus inteiro em −18 dBFS de RMS antes do modelo (`NIVEL_DE_ENTRADA_DA_SATURACAO_DBFS` em
  `render/flags/sat_neural.hpp`). Depois do modelo, devolve o bus ao RMS que ele tinha. O treino usa esse nível, com −12 a +6 dB de variação
  por trecho.
- A pasta que o motor recebe em `pesos_saturacao` tem `calor.mlmodelc`, `fita.mlmodelc` e `clube.mlmodelc`. O zip publicado é
  `sat-bnns-v1.mlmodelc.zip` e se abre na pasta `sat-bnns-v1`.

## Como rodar

Os comandos são da raiz do repositório. O ambiente fica em `tools/treino-bnns/.venv` (uv, Python 3.11, torch 2.7.0, coremltools 9.0) e é
ignorado pelo git, como a pasta `saida/`.

1. Para provar a arquitetura antes de treinar, rode a fumaça:

   ```
   tools/treino-bnns/.venv/bin/python -I tools/treino-bnns/exportar.py --fumaca
   ```

   Ela exporta um modelo sem treino e o roda pelo mesmo código do motor (`verificar_bnns.cpp`). Depois compara com o PyTorch na música
   inteira, com o silêncio que o motor põe antes do primeiro bloco. A diferença tem de ficar em 1e-4 ou menos (deu 1,2e-7).

2. Para treinar, rode:

   ```
   tools/treino-bnns/.venv/bin/python -I tools/treino-bnns/treinar.py --minutos 20
   ```

   O treino usa o MPS quando há. Os pares são gerados na memória, sem nenhum WAV gravado. Ele grava `saida/pontos/<perfil>.pt` com o melhor
   ponto na validação. `--musica <pasta>` mistura trechos de WAVs a 44,1 kHz aos sinais sintéticos; o treino não confere os direitos deles.

3. Para exportar, conferir e empacotar, rode:

   ```
   tools/treino-bnns/.venv/bin/python -I tools/treino-bnns/exportar.py --pontos tools/treino-bnns/saida/pontos
   ```

   Ele imprime o tamanho e o SHA-256 do zip. O artefato de 10/12/2026 (`sat-bnns-v1.mlmodelc.zip`, 425.741 bytes, SHA-256
   `c0ac3ca4008ebb2c9a47729b00921273070dfcffdaf19391ab22a6eaf359003d`) está publicado na release `modelos-v1` do repositório
   (`https://github.com/thethiago27/remix-llm/releases/tag/modelos-v1`) e registrado em `ModelosOpcionais.saturacaoNeural`.

## O que cada perfil imita (`cadeias.py`)

As cadeias de referência rodam com sobreamostragem de 8x e só usam memória que cabe no campo receptivo (11,6 ms):

| Perfil | Cadeia |
|---|---|
| `calor` | o transformador de entrada (o grave satura um pouco antes) e um triodo assimétrico, cuja parte par perde o DC por uma média móvel de 256 amostras |
| `fita` | histerese de primeira ordem, agudos comprimidos de leve acima de 6 kHz e um pico de até +2 dB em 90 Hz |
| `clube` | soft-clipper paralelo em três bandas (150 Hz e 3 kHz) e uma cola rápida (envelope de 1 ms de ataque e 6 ms de release) |

A loss é ESR com pré-ênfase mais a STFT em várias resoluções (256, 1024 e 4096). As primeiras 512 amostras de cada trecho ficam fora dela,
porque o modelo ainda está aquecendo.

## Os modelos sintéticos dos testes

`tools/conversao-coreml/modelos_sinteticos.py` gera os três modelos de `Tests/Referencias/saturacao-neural`:

- `calor` = tanh(x(1 + 2d));
- `fita` = tanh(x(1 + 3d));
- `clube` = tanh((0,6 x[i] + 0,4 x[i − 256])(1 + 6d)), o único com memória, que prova o overlap-save contra a fórmula exata.

Com eles, os testes da flag e o `todasJuntas()` rodam sem os modelos treinados.
