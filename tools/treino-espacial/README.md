# tools/treino-espacial: o diretor espacial do master Dolby Atmos

Licença MIT. Tarefa 48.5, design de 10/12/2026 (`docs/superpowers/specs/2026-12-10-dolby-atmos-espacial-neural-design.md`, Seção 5.3 e
Apêndice A).

Aqui se treina e se exporta o `espacial-atmos-v1`, a rede que posiciona os 6 pares de objetos do `atmos_adm.wav` batida a batida. É o
`CrossStemSpatialTransformer`, com 82.885 parâmetros e uns 390 KB compilado. O app roda essa rede pelo CoreML (`DiretorEspacialCoreML`). Sem
ela instalada, o app usa o palco determinístico (`DiretorEspacialFallback`). Nada daqui entra no build do SwiftPM.

## O contrato com o app (`contrato_espacial.py`)

As contas são as mesmas de `Sources/RemixCore/Espacial/ExtratorDeFeaturesEspaciais.swift`, e quem manda é o Apêndice A do design:

- as batidas da grade do motor;
- as 24 features de cada slot em cada batida (FFT de Hann periódica de 2048, salto de 1024, em float64);
- a condição e a máscara;
- as faixas da saída;
- o sidecar `atmos_features.bin`.

A paridade com o Swift é bit a bit no float32 e cobre também o palco determinístico e a guarda de `fallback.py`. Quem a confere é
`ParidadeDasFeaturesEspaciaisTests`, sobre as fixtures de `Tests/Referencias/espacial-atmos/`.

A interface do modelo:

- entram `entrada_slots` [1, 9, T, 24], `condicao` [1, T, 4] e `mascara` [1, T];
- sai `saida` [1, 6, T, 5], com x_centro, spread_x, y, z e size de cada par;
- T vai de 1 a 1024 batidas (`ct.RangeDim`);
- tudo é float32.

A máscara zera o padding antes de cada convolução, então a saída das batidas válidas é a da sequência sem padding.

A atenção entre os 9 slots é escrita com `matmul` e `softmax`. É a mesma conta do `nn.MultiheadAttention` com 4 cabeças, mas converte para
o CoreML com o eixo T flexível.

## Os arquivos

| Arquivo | O que faz |
|---|---|
| `contrato_espacial.py` | as constantes, as features (`extrair`), as fronteiras da grade, os objetos da saída e o sidecar (gravar e ler) |
| `fallback.py` | o palco determinístico, a guarda e as métricas espaciais do app (a régua do `atmos.json`) |
| `dados.py` | as músicas sintéticas multi-stem (house e funk, os 6 papéis de seção, os 9 sub-buses), com cache em `.npz` |
| `modelo.py` | o `CrossStemSpatialTransformer` (largura 64; 16 só na fixture do CoreML) |
| `perdas.py` | as 6 perdas e o `L_sup` |
| `treinar.py` | o treino (AdamW, cosseno pelo tempo, MPS) e a avaliação contra o fallback |
| `exportar.py` | PyTorch → CoreML → `.mlmodelc`, conferido contra o PyTorch, e o zip com o SHA-256 |
| `adm_ref.py` | o `--adm-ref`: as trajetórias de um ADM editado no Logic, nas batidas do sidecar |
| `gerar_fixtures.py` | as fixtures de paridade e as entradas delas no manifesto |

## Como rodar

Os comandos são da raiz do repositório. O ambiente é o de `tools/treino-bnns/.venv` (uv, Python 3.11, torch 2.7.0, coremltools 9.0). A
pasta `saida/` fica fora do git.

1. Para provar que o CoreML aceita a arquitetura com o T flexível, rode a fumaça:

   ```
   tools/treino-bnns/.venv/bin/python -I tools/treino-espacial/exportar.py --fumaca
   ```

   A fumaça exporta um modelo sem treino e confere o `.mlmodelc` compilado contra o PyTorch. Testa T = 1, 7, 64, 333 (com 40 batidas de
   padding) e 1024, com `CPU_ONLY` e com `ALL`. A diferença tem de ficar abaixo de 1e-4; deu 3,3e-7.

2. Para treinar, rode:

   ```
   tools/treino-bnns/.venv/bin/python -I tools/treino-espacial/treinar.py --minutos 12
   ```

   Na primeira vez o treino gera as músicas (768 de treino e 64 de validação) em `saida/dados/`, com cache por quantidade e semente. A
   geração esbarra na banda de memória, não na CPU: num Apple Silicon de 16 GB, sai cerca de 0,7 s por música com 4 processos, e 10
   processos não rendem mais. Cada processo usa uma thread de BLAS e FFT; sem esse limite, os workers disputavam threads, e 4.224 músicas
   passavam de uma hora. O treino usa o MPS quando há e grava `saida/pontos/espacial-atmos-v1.pt` e `saida/avaliacao.json`.

   A avaliação compara o modelo e o palco determinístico depois da guarda, em músicas que o treino não viu:

   - o desmascaramento vocal médio (maior é melhor);
   - o desequilíbrio L/R médio (menor é melhor);
   - os termos da perda;
   - a fração das músicas em que subir cada controle (`abertura`, `altura` e `movimento`, de 0,2 a 0,8) move o que deve mover.

   Com `--adm-ref <pasta>` (repetível), o treino lê renders do app em que o palco foi editado no Logic. Uma em cada quatro iterações usa um
   lote desses renders e soma o `L_sup`.

   O `espacial-atmos-v1` publicado em `modelos-v3` saiu de `treinar.py --minutos 60 --musicas 2048 --validacao 128`, em 10/12/2026, num
   Apple Silicon com MPS (32.811 passos). Para comparar, um ensaio de 4 minutos com 384 músicas e 32 de validação:

   | | v1 (60 min) | Ensaio (4 min) | Palco determinístico |
   |---|---|---|---|
   | Desmascaramento vocal médio | 0,9776 | 0,9673 | 0,9649 |
   | Desequilíbrio L/R médio | 0,0054 | 0,0087 | 0,0123 |

   Nos dois, a resposta aos três controles foi a esperada em 100% das músicas. A perda total parou de cair perto dos 40 minutos (0,242).
   O zip do v1 tem 319.811 bytes, e o CoreML reproduz o PyTorch a até 5,3e-6.

   Para conferir no Swift o zip publicado, ponha o zip e a `referencia-swift/` que o `exportar.py --ponto` grava numa pasta e rode
   `REMIX_ESPACIAL_MODELO=<pasta> swift test --filter DiretorEspacialCoreMLTests`. O teste instala o zip pelo descritor de
   `ModelosOpcionais` e compara a saída com a do PyTorch.

3. Para exportar, conferir e empacotar, rode:

   ```
   tools/treino-bnns/.venv/bin/python -I tools/treino-espacial/exportar.py --ponto tools/treino-espacial/saida/pontos/espacial-atmos-v1.pt
   ```

   O comando imprime o tamanho e o SHA-256 de `espacial-atmos-v1.mlmodelc.zip` e a linha do descritor `PesoDoModelo` para
   `ModelosOpcionais.diretorEspacial`. O zip se abre em `espacial-atmos-v1.mlmodelc`. A publicação em `modelos-v3` é a parada 48.9.

4. As fixtures de paridade se regeneram assim (`<worktree>` é a raiz do repositório do app):

   ```
   tools/treino-bnns/.venv/bin/python -I tools/treino-espacial/gerar_fixtures.py --referencias <worktree>/macos/RemixStudio/Tests/Referencias
   ```

   O script troca só as entradas `espacial-atmos/` do manifesto, sem reescrever o resto. O compilador do CoreML não é determinístico byte
   a byte: o `coremldata.bin` muda de um processo para outro. Por isso o `coreml/espacial-sintetico.mlmodelc` existente fica, a menos de
   `--refazer-coreml`. Nos dois casos ele é conferido contra o PyTorch.

5. Para conferir o leitor do `--adm-ref` contra um master de verdade do app:

   ```
   cd macos/RemixStudio && REMIX_ESPACIAL_COPIAR_PARA=/tmp/master swift test --filter fallbackGracioso
   tools/treino-bnns/.venv/bin/python -I tools/treino-espacial/adm_ref.py --conferir /tmp/master
   ```

   O teste do app grava o master do palco determinístico. O `adm_ref.py` refaz o palco a partir do sidecar (com a guarda e a fusão dos
   blocos) e compara com as trajetórias lidas do `axml`. A diferença tem de ficar em 1e-5 ou menos; deu 5,1e-7, o arredondamento das 6
   casas do XML.

## As perdas (`perdas.py`)

Os pesos são os do design (2,0, 1,5, 1,5, 1,0 e 0,6, mais 3,0 no `L_sup`), menos o do `L_balance`, que é 30 e não 1,2. A razão ao quadrado
fica na casa de 1e-3, e com 1,2 o gradiente não pesava. Num treino de 7 minutos, o modelo saiu com 0,037 de desequilíbrio contra 0,012 do
fallback. Com 12, deu 0,0165; com 30, 0,0087 em 4 minutos, sem perder o desmascaramento. A Seção 7 do design deixa os pesos exatos ao
implementador, desde que o modelo passe nas métricas de aceitação. `--peso nome=valor` troca qualquer um.

`L_unmask` e `L_balance` usam as fórmulas das métricas do `atmos.json` (Apêndice A.6) sobre os objetos com o clamp de x. Baixar essas
perdas é subir o desmascaramento e baixar o desequilíbrio que o app relata.

- **`L_unmask`**: Σ O_ij·K_ij / Σ O_ij sobre todos os pares de slots com pelo menos um dinâmico.
  - O_ij é o produto das 8 bandas, com peso 2 nas bandas 4 e 5 quando um dos slots é a voz.
  - K_ij é a média gaussiana (σ 0,45) sobre os lados L e R. O bed fica em (0, 1, 0).
- **`L_balance`**: (Σ E_s·x_s)² / (Σ E_s)².
  - E_s é a feature 8.
  - x_s é o centro dos dois lados do par; o bed vale 0.
- **`L_gravity`**: usa frações de potência linear das bandas (de volta de (dB + 60)/60), pesadas pela atividade (feature 9).
  - O grave é (P0 + P1 + 0,5·P2)/ΣP e paga g_low·(z² + 0,5·(1 − y)²).
  - O brilho é (0,5·P5 + P6 + P7)/ΣP e paga g_high·relu(0,25 + 0,5·altura − z)².
- **`L_arc`** tem três termos.
  - As médias de spread_x, y e z de cada seção vão perto das metas, por Huber com β 0,05. As metas usam os priors, os modificadores do papel
    e os controles `abertura` e `altura`, com as contas do palco determinístico, sem a energia e sem o movimento lateral.
  - O z dos sintes e do fx sobe batida a batida no build.
  - O passo médio de x_centro fica acima de (0,02 + 0,06·movimento)·(1,5 no drop).
- **`L_smooth`**: a velocidade e o jerk (com peso 0,5) das 12 trajetórias dentro da seção. As fronteiras de seção ficam livres, e o peso é
  (1,25 − movimento).
- **`L_prior`**: Huber (β 0,1) da distância até as faixas da Seção 5.3, zero dentro delas.
- **`L_sup`** (com `--adm-ref`): Huber (β 0,05) entre os 12 objetos previstos e os do ADM editado. Os objetos mudos ou ausentes ficam de
  fora.

## O `--adm-ref` (`adm_ref.py`)

Cada pasta de render tem o `atmos_features.bin` e o ADM: `*_editado.wav` (o reexportado do Logic) ou, sem ele, o `atmos_adm.wav`. Os
objetos se casam pelos nomes fixos, de "Drums Air L" a "FX R". Os mudos são lidos do `atmos.json`; sem ele, contam como mudos os pares com o
bus em silêncio no sidecar.

A posição de cada batida é a do fim dela, pela semântica do ADM. Cada bloco anda da posição alcançada até a dele em `interpolationLength`
(ou na duração inteira, sem `jumpPosition`). Há uma folga de meio milissegundo nas fronteiras para absorver os arredondamentos das amostras
de 48 kHz e dos 10 µs. O leitor aceita RIFF, RF64 e BW64 e os dois formatos de tempo do ADM (`HH:MM:SS.fffff` e `HH:MM:SS.zzzzzS48000`). Só
lê coordenadas cartesianas.
