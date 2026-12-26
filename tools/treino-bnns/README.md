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

## Os pares da v3 (`dados_v3.py` e `avaliar_v3.py`)

A v3 é um experimento (`docs/superpowers/plans/2026-12-26-wavenet-v3-plan.md`): treinar contra pares gravados de verdade, com a mesma entrada
antes e depois de um equipamento ou plugin. O material é local e autorizado, e fica fora do git em `.stems/avaliacao-ml/saturacao/`, com um
`manifesto.json`:

```json
{"versao": 1, "frente": "saturacao",
 "pares": [{
   "id": "par-01", "grupo": "origem-01", "particao": "treino", "perfil": "calor", "drive": 0.6, "alvo": "real",
   "autorizacao": {"treino": true, "avaliacao": true, "base": "gravação própria"},
   "processador": "…", "configuracao": {}, "atraso_amostras": 64,
   "entrada": {"caminho": "par-01/entrada.wav", "bytes": 0, "sha256": "…", "taxa": 44100, "canais": 2, "duracao": 30.0, "ganho_db": -6.0},
   "saida": {"caminho": "par-01/saida.wav", "bytes": 0, "sha256": "…", "taxa": 44100, "canais": 2, "duracao": 30.0, "ganho_db": -6.0}}],
 "execucoes": {"v2-contra-v3": {"controle": "sat-bnns-v2", "candidata": "sat-bnns-v3",
   "saidas": {"sat-bnns-v2": {"par-01": {"caminho": "…", "bytes": 0, "sha256": "…"}}, "sat-bnns-v3": {}}}}}
```

- `particao` é `treino`, `validacao` ou `teste`. Todos os trechos, níveis e drives de uma origem (`grupo`) ficam na mesma.
- `alvo` é `real` (gravado do equipamento ou do plugin) ou `simulado` (as cadeias de `cadeias.py`). Um alvo simulado serve só de controle.
- `atraso_amostras` é a latência da saída, e é conferida por correlação em oito janelas. Um par com latência diferente da documentada, deriva,
  canais trocados, ganho diferente em cada arquivo, topo achatado ou valor não finito é recusado.
- O nível do par fica como está. A calibração para os −18 dBFS de RMS do motor é um ganho só, igual para a entrada e o alvo. As saídas das
  versões em `execucoes` são a do modelo com a entrada calibrada, dividida pelo mesmo ganho, sem a volta ao RMS original que o motor faz no bus.

```
tools/treino-bnns/.venv/bin/python -I tools/treino-bnns/test_v3.py
tools/treino-bnns/.venv/bin/python -I tools/treino-bnns/avaliar_v3.py --pares .stems/avaliacao-ml/saturacao/manifesto.json \
    --particao validacao --execucao controle-v2
```

O relatório sai em `resultados/<execucao>/relatorio.json`, com ESR, distância espectral, pico, crista, ataque, energia lateral e soma mono. São
erros contra o alvo (zero é igual), resumidos por perfil e por origem. A partição de teste é reservada para a candidata já congelada. Sem alvos
reais e autorizados, só os testes de contrato valem: não há conclusão sobre o som nem publicação.

### O treino da v3

```
tools/treino-bnns/.venv/bin/python -I tools/treino-bnns/treinar.py --v3 --variante longa --alvo real \
    --pares .stems/avaliacao-ml/saturacao/manifesto.json --perfis calor
```

- `--variante base` é a arquitetura da v2 (13.873 amostras de memória, uns 315 ms). A `longa` tem mais uma camada, com dilatação 1.024 (26.161
  amostras, uns 593 ms). O contrato de estados é o mesmo.
- `--alvo simulado` troca o alvo gravado pela cadeia de `cadeias.py`, com as mesmas entradas e os mesmos drives. São três ensaios com a mesma
  `--semente` e os mesmos passos: `base` simulado, `base` real e `longa` real. Assim o ganho dos dados e o do contexto aparecem separados. Se a
  `longa` empatar, fica a `base`. Se nenhum melhorar a validação, fica a v2.
- Cada trecho tem 65.536 amostras, e as primeiras 26.624 ficam fora da perda nas duas variantes.
- Os pontos vão para `saida/pontos-v3/<variante>-<alvo>/<perfil>.pt`, com a identidade do ensaio. `--retomar` recusa um ponto de outro
  manifesto, variante, alvo, semente ou hiperparâmetro.

Num M4, um passo com lote de 8 leva 0,67 s na `base` e 0,72 s na `longa`.

### A exportação da v3

```
tools/treino-bnns/.venv/bin/python -I tools/treino-bnns/exportar.py --v3 --variante longa --fumaca
tools/treino-bnns/.venv/bin/python -I tools/treino-bnns/exportar.py --v3 --variante longa --pontos tools/treino-bnns/saida/pontos-v3/longa-real
```

O zip `sat-bnns-v3.mlmodelc.zip` só sai com os três perfis da mesma variante aprovados na paridade com o motor (1e-4), e nunca escreve por cima
de outro. O `metadata.json` de cada modelo leva `pesos` (`sat-bnns-v3`), `variante` e `perfil`: a interface é a da v2, e é por ali que se sabe
quais pesos são. Com pesos sem treino, a diferença para o PyTorch foi de 3e-8. Num M4, 1 s de áudio mono leva 15,7 ms na `base` e 21,8 ms na
`longa`, que guarda 837 KB de estado por canal (a `base`, 444 KB).

### Da exportação à escuta

1. Mande os mesmos buses, já processados pela v2 e pela v3, ao `avaliar_v3.py`, com `--particao teste --execucao v2-contra-v3`. A partição de teste
   só se abre depois de escolhida a variante.
2. A v3 passa se cada perfil tiver ESR mediano e erro espectral menores que os da v2, sem piora no P90 do ataque, da crista, da energia lateral e
   da soma mono.
3. Para ouvir no app, o pacote precisa de um descritor (`ModelosOpcionais.saturacaoNeuralV3`, com o tamanho e o SHA-256 que o exportador mostra),
   hoje nulo, e do zip na pasta dos modelos. A comparação A/B usa `F-SAT-NEURAL` de um lado e `F-SAT-NEURAL` com `F-SAT-NEURAL-V3` do outro, com o
   mesmo plano e a loudness igualada. Se a v3 cair, o app recusa a comparação em vez de tocar a v2 dos dois lados.

## Os modelos sintéticos dos testes

`tools/conversao-coreml/modelos_sinteticos.py` gera os três modelos de `Tests/Referencias/saturacao-neural`:

- `calor` = tanh(x(1 + 2d));
- `fita` = tanh(x(1 + 3d));
- `clube` = tanh((0,6 x[i] + 0,4 x[i − 256])(1 + 6d)), o único com memória, que prova o overlap-save contra a fórmula exata.

Com eles, os testes da flag e o `todasJuntas()` rodam sem os modelos treinados.
