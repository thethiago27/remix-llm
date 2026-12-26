# tools/conversao-coreml: os modelos CoreML do app e dos testes

Licença MIT. Tarefas 47.8 e 47.9, design de 09/12/2026 (`docs/superpowers/specs/2026-12-09-evolucoes-arquiteturais-design.md`, Frentes C2, E1
e E3, e a seção 9).

Nada daqui entra no build do SwiftPM.

## O ambiente

É o de `tools/treino-bnns/.venv` (uv, Python 3.11), fora do git, com:

- torch 2.7.0 e torchaudio 2.7.0, coremltools 9.0;
- **numpy abaixo de 2.4** (2.3.5): o numpy 2.4 transformou em erro a conversão de um array de uma dimensão para escalar, e o coremltools 9.0
  faz isso ao converter os `int()` do grafo do HTDemucs ("only 0-dimensional arrays can be converted to Python scalars");
- `demucs==4.0.1` e o `beat_this` do GitHub (commit `b95c8ab`), instalados com o torch preso:

```
uv pip install --python tools/treino-bnns/.venv/bin/python -c <restrições: torch==2.7.0, torchaudio==2.7.0, coremltools==9.0> \
    demucs==4.0.1 "beat_this @ git+https://github.com/CPJKU/beat_this@b95c8ab0c58c2d9fcfd40508ae8dffbc05ac4f5c" "numpy>=2.3,<2.4"
```

A compilação usa o `xcrun coremlcompiler`.

## Os checkpoints

Cada um numa pasta própria em `checkpoints/` (fora do git). Os dois são pickles: abrem com `weights_only=True`, liberando só as classes que o
arquivo declara.

| Modelo | Arquivo | Origem | SHA-256 | Licença |
|---|---|---|---|---|
| HTDemucs 4 stems | `checkpoints/htdemucs/955717e8-8726e21a.th` (84.141.911 bytes) | `https://dl.fbaipublicfiles.com/demucs/hybrid_transformer/955717e8-8726e21a.th` | `8726e21a993978c7ba086d3872e7608d7d5bfca646ca4aca459ffda844faa8b4` (o nome traz o prefixo) | MIT (código e pesos, Meta) |
| Beat This! small0 | `checkpoints/beat-this/small0.ckpt` (8.451.101 bytes) | `https://cloud.cp.jku.at/public.php/dav/files/7ik4RrBKTS273gp/small0.ckpt` | `6074be2c4d490c5f6101fcc374a1ec72ae93456e23bb6019783b849f5dc7d47b` (conferido no download de 10/12/2026; não há hash publicado) | MIT (código e pesos, JKU) |
| Beat This! final0 | `checkpoints/beat-this-final0/final0.ckpt` (81.058.141 bytes) | `https://cloud.cp.jku.at/public.php/dav/files/7ik4RrBKTS273gp/final0.ckpt` | `8c328b45f59d8dd3dff219253ff6a8d6482be57d0133a29140e2febbf8eb8331` | MIT |

O checkpoint do HTDemucs é o mesmo de onde saíram os pesos ggml do htdemucs-cpp (`.stems/referencias/pesos/pesos.json`).

## `converter_htdemucs.py`

```
tools/treino-bnns/.venv/bin/python -I tools/conversao-coreml/converter_htdemucs.py saida --musica <mp3> [--inicio 60] [--precisao fp16|fp32] \
    [--referencia .stems/referencias/guess/separacao-coreml]
```

- **A interface** é a do `ModeloDeSeparacaoCoreML`: `mix` Float32 [1, 2, 343980] (7,8 s, o trecho de treino) → `stems` [1, 4, 2, 343980]
  (drums, bass, other, vocals).
- **O STFT.** O CoreML não converte complexos. Os quatro métodos do HTDemucs que tocam no espectrograma (`_spec`, `_magnitude`, `_mask`,
  `_ispec`) são trocados por versões reais: o STFT é uma conv1d com a base de Fourier janelada e o iSTFT é a conv_transpose1d com a mesma base,
  dividida pela soma das janelas ao quadrado. O modelo trocado reproduz o original com diferença de 1,1e-5 (SDR acima de 100 dB).
- **A atenção.** O atalho do `nn.MultiheadAttention` (`_native_multi_head_attention`) não tem conversão no coremltools; o script o desliga
  (`torch.backends.mha.set_fastpath_enabled(False)`) antes de rastrear.
- **A precisão e a unidade.** Medido num trecho de 7,8 s (Guess, aos 60 s), contra o PyTorch em FP32 (as linhas de FP16 e FP32 na CPU são
  da conversão final, com a música lida em float32; as outras, dos experimentos com a música lida em 16 bits):

| Versão | Unidade | Tempo por trecho | SDR (drums, bass, other, vocals) | Tamanho |
|---|---|---|---|---|
| FP32 | CPU | 0,92 s | 107, 108, 85, 102 dB | 264 MB |
| FP32 | todas (GPU) | 118 s | 118, 123, 97, 112 dB | |
| FP16 | CPU | 0,41 s | 43, 45, 19, 38 dB | 132 MB (zip de 110 MB) |
| FP16 misto (reduções, DFT e normas em FP32) | CPU e Neural Engine | 3,7 a 8,2 s | 45, 49, 25, 45 dB | 164 a 173 MB |
| FP32 com pesos int8 por canal | CPU | 0,92 s | 34, 41, 12, 28 dB | 121 MB |

  Na CPU, os modelos mistos saíram errados (SDR negativo). O app abre o separador na CPU (`ModeloDeSeparacaoCoreML`, `unidades: .cpuOnly`).
- **O publicado é o FP16** (`htdemucs-4s-fp16-v1`, 132 MB). Na música inteira (Guess, 2 min 23 s, pelo separador do Swift):

| | drums | bass | other | vocals |
|---|---|---|---|---|
| CoreML FP32 x PyTorch nos mesmos blocos (SDR) | 107 dB | 106 dB | 94 dB | 101 dB |
| CoreML FP16 x PyTorch nos mesmos blocos (SDR) | 44 dB | 46 dB | 33 dB | 38 dB |
| CoreML x htdemucs-cpp (SDR, FP16 ou FP32) | 25 dB | 25 dB | 16 dB | 22 dB |
| PyTorch, 4 sementes do deslocamento, x demucs do Python (SI-SDR) | 25,6 a 26,8 dB | 25,8 a 26,7 dB | 14,9 a 17,8 dB | 20,5 a 23,0 dB |

  O erro do FP16 fica muito abaixo da diferença entre dois separadores que dividem a música em blocos diferentes, e o FP16 é mais rápido
  (27 s contra 39 s na música inteira) e mais leve (pico de 482 MB contra 670 a 760 MB). O FP32 exato mostra que a normalização, os blocos e a
  sobreposição do Swift são os do script. O erro do FP16 não é uniforme: o other dá 19 dB no trecho dos 60 s e 33 dB na música inteira, e
  nos trechos baixos o erro relativo cresce (o pior segundo do other fica em 6 dB). Mesmo assim, fica abaixo do erro do próprio HTDemucs
  contra as fontes de verdade, que é bem maior. Ninguém ouviu ainda.
- **Os limites do conversor mudaram depois de reprovar.** A etapa 3 começou com 25 dB num trecho de 7,8 s. O other deu 22,3 dB, e o limite
  desceu para 20 dB. Com a música lida em float32, o mesmo trecho deu 19,3 dB e reprovou de novo. Aí a etapa 3 passou a olhar a música
  inteira, com 30 dB em cada stem (o limite do `ModelosReaisTests`), onde o FP16 dá 33 dB ou mais; o trecho só sai como informação.
- **A referência** (`--referencia`) é a música inteira separada pelo PyTorch (o modelo original, em FP32) do mesmo jeito que o
  `SeparacaoEmBlocos.separar` do Swift. Ela fica em `.stems/`, fora do git.

## `converter_roformer_v2.py`

Gera o `melband-roformer-vocals-gpu-v2`: o RoFormer do `converter_roformer.py` com o grafo reescrito para rodar na GPU. Os pesos saem do
`.mlmodelc` do v1, então o checkpoint não é necessário. O script procura o v1 na pasta dos modelos do app, que desde 26/12/2026 instala só o v2:
para reconverter, extraia lá o zip do v1 da release `modelos-v2`.

```bash
python converter_roformer_v2.py --trecho trecho.npy   # float32 [1, 2, 131584] a 44,1 kHz; sem ele, um sinal sintético
```

O v1 fica sem memória na GPU por causa do STFT em convoluções de 2.050 canais. No v2 o STFT é fatias e um produto de matrizes, e só os
transformers e os estimadores de máscara são FP16. O script para se o grafo em FP32 ficar abaixo de 100 dB contra o v1 no PyTorch, ou se o
modelo final ficar abaixo de 40 dB na GPU.

Medido num M4 em 21/12/2026, por bloco de 2,98 s:

| Modelo | Unidade | Tempo por bloco | Fidelidade no trecho |
|---|---|---|---|
| v1 | CPU | 0,90 s | referência |
| v2 | GPU | 0,24 s | 65,8 dB |
| v2 | CPU | 0,41 s | 52,5 dB |

Na música inteira (Guess, 2 min 23 s), contra o PyTorch: o v1 tem 63,0 dB e o v2 na GPU, 52,6 dB, com 24,8 dB no pior segundo. O limite do
projeto é 30 dB na música inteira.

## `converter_beat_this.py`

```
tools/treino-bnns/.venv/bin/python -I tools/conversao-coreml/converter_beat_this.py saida --musica <mp3> [--referencia <json>]
```

- **A interface** é a do `ModeloDeGradeCoreML`: `mel_spec` Float32 [1, 1500, 128] → `beat_logits` e `downbeat_logits` [1, 1500].
- **A precisão.** O `small0` sai em FP32 (`beat-this-small-fp32-v1`, 8 MB): o CoreML reproduz o PyTorch com diferença de logit de 1e-4 e nenhum quadro
  muda de lado do limiar. Em FP16 os logits se afastam até 1, alguns quadros mudam de lado e uma janela perde um downbeat; o modelo é pequeno
  demais para a economia valer.
- **A referência.** Com `--referencia`, grava os beats e downbeats da música inteira pelo pipeline do próprio beat_this (`Audio2Beats`, sem
  DBN), para o teste do Swift. Fica em `.stems/`, fora do git.
- **O alinhamento do MP3.** Os dois conversores leem a música como o app: o Core Audio (`afconvert`) descarta o atraso do decodificador de MP3,
  e o app põe 529 amostras de silêncio no começo (`MotorNativo.atrasoDoDecodificadorMP3`), para ficar no alinhamento do libsndfile do Python
  antigo, que é o da análise. Sem isso, a referência fica 12 ms adiantada e 5 dos 96 downbeats mudam.
- **O `final0`, o do app desde 26/12/2026.** `--variante final0 --manifesto final0.json` converte a rede maior para `saida/final0`, com a mesma conferência
  (diferença de logit até 1e-3 em FP32 e nenhum quadro mudando de lado). O manifesto fica ao lado do checkpoint, fora do git:
  `{"variante": "final0", "arquivo": "final0.ckpt", "bytes": …, "sha256": "…", "origem": "…", "licenca": "…"}`. O script não baixa pesos e
  recusa o arquivo com outro tamanho, outro hash ou o número de parâmetros de outra variante. Os testes, sem rede e sem checkpoint, são
  `tools/treino-bnns/.venv/bin/python -I tools/conversao-coreml/test_variantes_grade.py`.
  - São 20,3 milhões de parâmetros (o `small0` tem 2,1 milhões) e 75 MB no zip. Em FP32, a maior diferença de logit contra o PyTorch foi 5,2e-5 e
    nenhum dos 6.000 quadros mudou de lado. Uma janela de 30 s leva 0,12 s com todas as unidades de cálculo.
  - Nas 7 montagens de desenvolvimento, contra o `small0`, o F1 mediano dos picos subiu de 0,74 para 0,88 nas batidas e de 0,86 para 0,91 nos
    primeiros tempos. **Na grade que o render usa, o F1 não mudou** (0,66 e 0,65), porque o erro que sobra é o andamento e o começo de compasso da
    análise; o erro mediano das batidas caiu de 12,1 para 8,4 ms, e o da grade do set, de 10,8 para 3,1 ms. Falta medir com marcação humana.
    `REMIX_ML_MODELO=small` repete a medida com o de reserva.

## `ModelosReaisTests` (no SwiftPM)

```
REMIX_MODELOS_REAIS=<pasta com os .mlmodelc> swift test --filter ModelosReaisTests
```

Roda só com essa variável e com as referências locais (`.stems`). Compara, na música inteira:

- a grade: o log-mel do Swift, as janelas, o CoreML e os picos contra o beat_this do Python;
- a separação, com dois limites, o tempo e a memória:
  - contra o PyTorch nos mesmos blocos (a referência do `--referencia`): 30 dB em cada stem;
  - contra os stems do demucs do Python, pelo SI-SDR (o demucs grava cada stem dividido pelo próprio pico), 1,5 dB abaixo do que o PyTorch
    com `shifts=0` dá contra eles. É a âncora independente. O demucs do Python sorteia o deslocamento da grade (`shifts=1`), e quatro
    sementes dão de 25,8 a 26,7 dB no bass; com `shifts=0`, dá 25,0.
  - A distância até o htdemucs-cpp sai no relatório, sem limite. Ele sorteia outro deslocamento (o `mt19937` com a semente padrão) e fica mais
    perto do demucs do Python no bass (28,9 dB), provavelmente porque o deslocamento dele cai perto do que o Python sorteou; não foi
    investigado.

## A avaliação com material local (`.stems/avaliacao-ml`)

As frentes de ML do roteiro de 26/12/2026 (`docs/superpowers/specs/2026-12-26-ml-de-audio-fases-1-e-3-design.md`) medem os modelos com
insumos locais e autorizados, fora do git, em `.stems/avaliacao-ml/<frente>/` (ou onde `REMIX_AVALIACAO_ML` apontar). Cada frente tem um
`manifesto.json`, conferido antes de qualquer medida:

```json
{"versao": 1, "frente": "separacao", "faixas": [{
  "id": "faixa-01", "grupo": "obra-01", "particao": "desenvolvimento", "autorizacao": "gravação própria",
  "arquivos": {"mix": {"caminho": "faixa-01/mix.wav", "bytes": 0, "sha256": "…", "taxa": 44100, "canais": 2, "duracao": 180.0}},
  "anotacoes": {}
}]}
```

- `id` é anônimo. `grupo` é a obra e a gravação de origem: todas as versões e todos os trechos dela ficam na mesma `particao`
  (`desenvolvimento` ou `teste`).
- `autorizacao` diz por que o material pode ser usado, e vazia recusa o manifesto. Os caminhos são relativos à pasta da frente, e o tamanho e o
  SHA-256 têm de bater.
- As medidas só rodam com `REMIX_ML_REAL=1`. `REMIX_ML_PARTICAO` escolhe a partição (sem ela, a de desenvolvimento), e `REMIX_ML_EXECUCAO` dá o
  nome da pasta em `<frente>/resultados/<execucao>/relatorio.json`. Uma execução nunca escreve por cima de outra.
- Teste pulado por falta de material não aprova nenhum modelo.

### A frente `grade`

Os arquivos de cada faixa são o `mix`, a bateria (`drums`) e os outros stems, congelados: a comparação de grades nunca separa de novo. As anotações:

```json
{"origem": "humana", "batidas": [0.52, 1.02], "primeiros_tempos": [0.52], "trechos_validos": [[0.0, 180.0]],
 "mudancas_de_andamento": [[90.0, 128.0]], "casos": ["intro", "break", "swing", "sincope", "tempo_variavel", "metade_ou_dobro"]}
```

- **O zero é a primeira amostra do áudio já decodificado pelo app.** No MP3, ele vem 529 amostras (12 ms) depois do WAV da mesma origem, porque o
  app repõe o atraso do decodificador. Quem marcou no WAV e mede o MP3 soma os 12 ms uma vez só.
- **`origem`** é `humana` ou `montagem` (a posição vem de como o áudio foi construído). A montagem confere a medição, e não aprova um modelo.
- O que está fora de `trechos_validos` sai da conta, com o número de descartes.

```
REMIX_ML_REAL=1 REMIX_ML_EXECUCAO=linha-de-base swift test --filter AvaliacaoDeGradeTestsReais
```

O relatório traz o F1 a ±70 ms, um acerto por marcação, e a mediana e o P90 dos erros, com batidas e primeiros tempos em separado, em seis etapas:
`picos` (o modelo), `analise` (o motor sozinho), `alinhada` (a grade neural), `consenso` (a neural com a bateria como segunda evidência), `render` (a
alinhada, ou a da análise com confiança abaixo de 0,60) e `set`. A diferença entre `picos` e `alinhada` é o erro do alinhamento, não o da rede. O desvio da voz no render é outra medida, a do
`V-ATRASO-DA-GRADE` do verificador: voz sincopada não é erro da grade.

Na primeira medida (26/12/2026, 7 montagens de 40 s com Apple Loops), o F1 mediano dos primeiros tempos foi 0,86 nos picos e 0,65 na grade alinhada:

- Em 4 das 7 faixas o andamento sai na metade, no dobro ou em outro valor. Nas montagens a referência é o andamento declarado do loop, que também
  poderia ser lido na metade ou no dobro.
- **Uma faixa tinha F1 0,99 nos picos e zero na grade alinhada, com confiança 1,00.** A análise começava cada compasso 100 ms antes, fora da
  janela de ±70 ms, e os votos somavam 0,84 em 19 compassos. A confiança era a parte do tempo vencedor nos quatro votos, então não acusava.
  Corrigido no mesmo dia (`grade-neural-v2`): a confiança conta também os downbeats fora da grade, e, quando eles estão todos a um mesmo desvio,
  a grade inteira anda. O F1 do render foi de 0 para 0,97 nessa faixa e em outra, da partição reservada, com o mesmo defeito. As outras 12 não
  mudaram.
- **Em 4 das 14 faixas o render ainda usa um andamento errado da análise**, com F1 abaixo de 0,35. Nelas o set acerta mais (0,65 a 1,00), porque
  refaz a grade com as batidas do modelo.
- **O consenso com a bateria não trouxe ganho**, e o app não o usa. O F1 não mudou em nenhuma faixa. Nas 3 em que houve consenso, o erro mediano das
  batidas caiu 3,7 ms numa e subiu 1,4 e 4,0 ms nas outras. Falta comparar com marcação humana, e com o `final0`, antes de encerrar a ideia.

### A frente `separacao`

Os arquivos de cada faixa são o `mix` e os quatro stems de referência (`drums`, `bass`, `other` e `vocals`), alinhados e somando o mix. A saída
de outro separador não é referência: só serve de comparação. As anotações:

```json
{"material": "seco", "trechos": {"voz": [[30.0, 52.5]], "instrumental": [[0.0, 12.0]], "coro": [], "caudas": [[52.5, 56.0]]}}
```

`material` é `seco` ou `com_ambiencia`, e os trechos são `[início, fim]` em segundos. Para medir a linha de base do Pro instalado:

```
REMIX_ML_REAL=1 REMIX_ML_EXECUCAO=linha-de-base swift test --filter LinhaDeBaseDaSeparacaoTests
```

O relatório traz, por trecho, o SDR de cada stem, o vazamento (a projeção do erro de `other` na voz de referência, em dB), a voz inventada onde a
referência cala, o erro da soma e as amostras limitadas, sempre no pior canal. `erroDeSomaDaReferencia` alto diz que o mix foi masterizado
depois dos stems, e aí o SDR não vale. `pesos` guarda qual RoFormer rodou: use o mesmo nos dois lados de uma comparação.

Para comparar o Pro com a voz do HTDemucs, a média das duas redes e a segunda passagem seletiva (10%, 25% e 100% da faixa), nos mesmos mixes:

```
REMIX_ML_REAL=1 REMIX_ML_EXECUCAO=dev-1 swift test --filter EnsaioDoRefinoSeletivoTests
REMIX_ML_REAL=1 REMIX_ML_EXECUCAO=teste-1 REMIX_ML_PARTICAO=teste REMIX_ML_ESTRATEGIA=media swift test --filter EnsaioDoRefinoSeletivoTests
```

A partição de teste só aceita uma estratégia, a já escolhida no desenvolvimento. O ensaio de 26/12/2026 usou 14 montagens de 40 s com Apple Loops,
7 em cada partição. São as medianas, por música, da diferença para o Pro nos trechos cantados (voz e coro):

| Estratégia | Partição | SDR da voz | SDR de `other` | Vazamento | Inferência a mais |
|---|---|---|---|---|---|
| segunda passagem, 10% | desenvolvimento | 0,00 dB | 0,00 dB | 0,00 dB | sim |
| segunda passagem, 25% | desenvolvimento | 0,00 dB | 0,00 dB | 0,00 dB | sim |
| segunda passagem, 100% | desenvolvimento | +0,09 dB | +0,06 dB | +0,44 dB (pior) | sim |
| só a voz do HTDemucs | desenvolvimento | +1,61 dB | +1,78 dB | −15,44 dB | não |
| média das duas redes | desenvolvimento | +1,96 dB | +1,38 dB | −4,79 dB | não |
| média das duas redes | teste | +1,40 dB | +0,92 dB | −4,78 dB | não |

- **A segunda passagem seletiva não passou no critério**, e o Pro continua como estava. Os 25% escolhidos pelo desacordo cobrem, em média, 23% do
  erro real, o mesmo que uma escolha ao acaso.
- **A média tem um custo**: onde não há voz, o SDR de `other` cai 0,2 dB na mediana e até 5,1 dB no pior caso, porque metade do que o HTDemucs
  inventa ali entra na voz.
- **O material é montado, não é música lançada**: vozes quase todas secas, sem masterização e nem sempre no tom da base. O RoFormer deixou parte
  da voz em `other` nessas faixas. A v1 e a v2 dele concordam a 56 dB ou mais, então não é defeito da conversão. Falta medir e escutar com
  música de verdade antes de mudar o app.

## `modelos_sinteticos.py`

Gera os modelos CoreML pequenos dos testes, sem pesos treinados e com a interface dos de verdade:

```
tools/treino-bnns/.venv/bin/python -I tools/conversao-coreml/modelos_sinteticos.py <pasta> [todos|grade|saturacao|separacao]
```

| Alvo | Arquivos | Vão para | Interface |
|---|---|---|---|
| `grade` | `grade-sintetica.mlmodelc` | `Tests/Referencias/grade-neural` | `mel_spec` [1, 1500, 128] → `beat_logits` e `downbeat_logits` [1, 1500] |
| `saturacao` | `calor`, `fita` e `clube.mlmodelc` | `Tests/Referencias/saturacao-neural` | `audio` [1, 1, 2048] e `drive` [1, 1, 1] → `saida` [1, 1, 2048] |
| `separacao` | `separacao-fp32` e `separacao-fp16.mlmodelc` | `Tests/Referencias/separacao-coreml` | `mix` [1, 2, 4096] → `stems` [1, 4, 2, 4096] |

A conta de cada um está no começo do script. O `clube` é o único com memória, e é ele que prova o overlap-save do motor. Os de separação
trocam os canais num dos stems, para pegar um erro de layout ou de strides.

## `referencia_logmel.py`

Grava `Tests/Referencias/grade-neural/logmel.json`: o log-mel do Beat This! calculado pelo torchaudio, com os parâmetros publicados, sobre um
sinal que o teste do Swift sabe gerar igual.

## Os artefatos publicados em 10/12/2026 (`modelos-v1`)

Publicados no GitHub Releases do repositório (`https://github.com/thethiago27/remix-llm/releases/tag/modelos-v1`) e registrados em `ModelosOpcionais.swift` (junto com `sat-bnns-v1.mlmodelc.zip`, de `tools/treino-bnns`):

| Zip | Bytes | SHA-256 | Pasta dentro |
|---|---|---|---|
| `htdemucs-4s-fp16-v1.mlmodelc.zip` | 110.324.027 | `e3c7ec1319dc9ff68f57cb96b0ade96cbc83673d85b8478dddc27737d53e06a2` | `htdemucs-4s-fp16-v1.mlmodelc` |
| `beat-this-small-fp32-v1.mlmodelc.zip` | 8.033.993 | `c46179323b161ed275ee0a65c67fe3ff366923e85cf6bb95882d02b940342cca` | `beat-this-small-fp32-v1.mlmodelc` |

Em 26/12/2026, a [`modelos-v5`](https://github.com/thethiago27/remix-llm/releases/tag/modelos-v5) trouxe os dois que o app passou a usar:

| Zip | Bytes | SHA-256 | Pasta dentro |
|---|---|---|---|
| `beat-this-final-fp32-v1.mlmodelc.zip` | 75.403.806 | `6b5740d5b25a5c17be809cbf19bea78490637f409189f77af423f4cfb5919c0b` | `beat-this-final-fp32-v1.mlmodelc` |
| `melband-roformer-vocals-gpu-v2.mlmodelc.zip` | 71.561.505 | `7c46fcf7068e5b2933dfa6ff75cdf271f6983f3ce09d8b5dc6fd297f73708250` | `melband-roformer-vocals-gpu-v2.mlmodelc` |

Ao reconverter no futuro, o zip muda de SHA-256 a cada geração (o `ditto` grava as datas), então o descritor em `ModelosOpcionais.swift` deve sempre sair do zip efetivamente publicado na release correspondente.
