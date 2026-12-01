# remix-llm

App nativo para macOS que faz remixes. **O LLM faz o papel de produtor**: ele lê a análise da música e escreve
um plano de arranjo em JSON. Um motor determinístico em C++ transforma esse plano em áudio. O LLM nunca toca
no áudio. Sem chave de API, um planejador por regras escreve o plano.

```
música (MP3, WAV, AIFF…)
   │  separação    htdemucs no demucs.cpp → vocals / drums / bass / other (em cache)
   ▼
   │  análise      grade de compassos, BPM, tom, seções, energia, acordes, onde tem voz (em cache)
   ▼
   │  plano        Gemini (com ferramentas) ou regras por estilo → plano JSON
   ▼
   │  validação    os erros voltam para o Gemini corrigir; os avisos só aparecem na tela
   ▼
   │  render       voz esticada compasso a compasso, bateria, baixo e sintes programados, efeitos e master
   ▼
remix.wav, stems, MIDI e o relatório da crítica
```

## Requisitos

- Mac com Apple Silicon e macOS 27 ou mais novo (o `Package.swift` pede `.macOS("27.0")`).
- Swift 6.2 ou mais novo (Xcode ou Command Line Tools). Testado com Swift 6.4.2 no macOS 27.2.
- Rede só para três coisas: o pacote `swift-property-based` dos testes, no primeiro build; os pesos do htdemucs
  (84 MB, uma vez, depois de perguntar); e as chamadas ao Gemini. O resto roda offline.

## Construir, testar e rodar

```bash
cd macos/RemixStudio
swift build            # o app e as bibliotecas
swift test             # RemixMotorTests e RemixCoreTests
swift run RemixStudio  # abre o app
```

Se o SwiftPM falhar ao ler o `Package.swift` por causa do sandbox (quando o terminal já roda dentro de outro
sandbox), acrescente `--disable-sandbox` ao `swift build` e ao `swift test`.

Os testes comparam o motor com referências fixas:

- `macos/RemixStudio/Tests/Referencias/`: as fixtures versionadas, com as tolerâncias no `manifesto.json`.
- `.stems/referencias/`: as referências das músicas reais, fora do git. Sem essa pasta, as suítes que dependem
  dela não rodam. `REMIX_REFERENCIAS_LOCAIS` aponta para outra pasta.

Algumas suítes só rodam quando uma variável pede:

| Variável | O que liga |
|---|---|
| `REMIX_TESTES_LENTOS=1` | separação com os pesos de verdade e outros testes demorados |
| `REMIX_MEDIR=1` | medição de tempo e memória, sem asserção |
| `REMIX_AUDICAO=1` | preparo das sessões de audição (grava no armazém do app) |
| `REMIX_TESTE_GEMINI=1` | chamadas reais ao Gemini (custam dinheiro) |
| `REMIX_Q1_PARTE2=1` | passos da linha de base no armazém real do app |

## Como usar

1. Na barra lateral, **Novo projeto** e depois arraste a música para a janela ou use **Arquivo ▸ Abrir música…** (⌘O).
   **Música de teste** gera uma música sintética.
2. Na Direção, escreva o pedido (ou toque num dos 6 chips de estilo) e escolha o planejador: **Automático** usa o
   Gemini quando há chave e, sem ela, as regras (com estilo e BPM alvo). Ali também ficam o modelo, o raciocínio,
   o **Loop de crítica (LLM)** e o **Preview parcial**, que renderiza só algumas seções (ex.: `build,drop`).
3. **Remix ▸ Gerar remix completo** (⌘R) separa, analisa, planeja e renderiza. Também dá para ir por partes:
   **Só analisar**, **Só planejar** e **Renderizar** (⇧⌘R). **Cancelar** é ⌘. (ponto).
4. O plano abre num editor de JSON com validação. **Importar plano JSON…** traz um plano escrito à mão.
5. **Exportar**: remix WAV, MIDI, plano JSON e stems do remix.
6. **Qualidade ▸ Teste A/B…** (⇧⌘B) abre as sessões ABX e de preferência às cegas.

Nos Ajustes:

- **Gemini**: a chave vai para o Keychain (item `RemixStudio.Gemini`); dá para importar de um arquivo `.env`.
  O modelo padrão é o `gemini-4-hydrogen`.
- **Separação**: situação dos pesos (baixar, verificar, apagar, apontar um arquivo local) e número de threads.
- **Armazenamento**: as pastas, o tamanho dos caches e o botão de limpar. Ali também fica **Importar os dados do
  remix-llm em Python…**, que traz os jobs, os stems e as análises da pasta `.stems/` da versão antiga.

## Onde ficam os dados

| O quê | Onde |
|---|---|
| Projetos (música, versões do plano, renders) | `~/Library/Application Support/RemixStudio/Projetos/` |
| Sessões A/B | `~/Library/Application Support/RemixStudio/AB/` |
| Pesos do htdemucs (`ggml-model-htdemucs-4s-f16.bin`, 84 MB, SHA-256 conferido) | `~/Library/Application Support/RemixStudio/Modelos/` |
| Caches (stems, análises e detalhes da análise) | `~/Library/Caches/RemixStudio/` |
| Chave do Gemini | Keychain, item `RemixStudio.Gemini` |

`REMIX_ESTUDIO_RAIZ` aponta projetos, caches e pesos para outra pasta, e `REMIX_AB_RAIZ` faz o mesmo com as
sessões A/B. Servem para testes à mão sem mexer nos dados de verdade.

## O plano

O Gemini recebe um resumo da análise, porque não ouve o áudio:

```json
{"bpm": 118.0, "tom": "Lá menor", "camelot": "8A", "compassos": 52,
 "secoes": [{"id": "S3", "rotulo": "C", "compasso_inicio": 24, "compassos": 8,
             "inicio_s": 49.8, "energia": 1.0, "vocal": 1.0}, ...]}
```

E devolve um plano ([exemplo completo](exemplos/plano_gerado_pelas_regras.json)):

```json
{"bpm": 124, "secoes": [
  {"nome": "build", "compassos": 8, "fonte": "S3", "vocal": "stutter",
   "clap": "....x.......x...", "hat": "x.x.x.x.x.x.x.x.",
   "fx": ["filtro_fechando", "riser", "virada", "pausa_antes_do_drop"]},
  {"nome": "drop", "compassos": 16, "fonte": "S3", "vocal": "normal",
   "kick": "x...x...x...x...", "clap": "....x.......x...", "hat": "..x...x...x...x.",
   "baixo": {"padrao": "..x...x...x...x.", "graus": [1, 6, 4, 5]}}
]}
```

- **Padrões de 16 passos** (`x` batida, `o` batida fraca, `.` silêncio). Com 32 passos, o padrão vale para 2
  compassos e alterna. Instrumentos: `kick`, `clap`, `hat` e `perc`.
- **`kit`**: `house` (sons com corpo, baixo com sidechain) ou `funk` (kick curto, tapa, tambor, 808 que some
  rápido, master a −8 LUFS, voz seca).
- **`fonte`** aponta para uma seção da original; a voz (e, se pedido, a bateria original) sai dali.
- **`harmonia_original`**: o instrumental da original sem percussão, dos mesmos compassos da voz, como cama.
- **`chops`**: uma melodia nova tocada com sílabas da própria voz, afinadas no grau pedido.
- **`swing`** (0 a 0,4): atrasa as semicolcheias pares.
- **`sintes`**: camadas com `instrumento` (`supersaw`, `pluck`, `piano`, `orgao`), `papel` (`acordes`, `arpejo`,
  `melodia`) e `padrao`. Seguem os acordes detectados na fonte. `"voicing": "5"` toca só tônica, quinta e oitava.
- **`tom`**: corrige o tom da análise quando os acordes mostram outro.
- **Baixo**: `sintetizado`, `808` ou `slap`, por **graus da escala** (o código converte para o tom). Com
  `"seguir_original": true`, toca a nota do baixo da original, compasso a compasso.
- O plano decide a forma. As contas de tempo ficam no motor.

### Estilos

O planejador por regras tem 6 estilos: `house`, `brazilian_bass`, `piano_house`, `big_room`, `funk` e
`garage`. O prompt do Gemini traz três receitas, com melodias sempre originais:

| Estilo | Na linha de | Ingredientes |
|---|---|---|
| Brazilian bass / slap house | Alok | 120–126 BPM, baixo `slap` sincopado, pluck em arpejo, pad de supersaw grave, vocal chops, `impacto` |
| Piano / disco house | Calvin Harris | 120–126 BPM, stabs de piano em 3+3+2, órgão no contratempo, chimbal disco, swing leve |
| Big room / future rave | David Guetta | 126–130 BPM, piano na intro, `rolo_de_caixa` no build, `impacto`, stabs e lead de supersaw |

Os planos de `exemplos/` validam no schema e nos testes:
[`plano_radio_brazilian_bass.json`](exemplos/plano_radio_brazilian_bass.json),
[`plano_nse_piano_house.json`](exemplos/plano_nse_piano_house.json),
[`plano_telefone_big_room.json`](exemplos/plano_telefone_big_room.json),
[`plano_telefone.json`](exemplos/plano_telefone.json) (funk a 144 BPM levado para tech house a 130),
[`plano_funk.json`](exemplos/plano_funk.json) (indie rock a 127 BPM levado para funk a 120, com tamborzão e 808) e
[`plano_garage.json`](exemplos/plano_garage.json) (country a 122 BPM levado para UK garage a 130).

## Estrutura

| Pasta (em `macos/RemixStudio/`) | Papel |
|---|---|
| `Sources/RemixMotor/` | o motor em C++20: separação, análise, render, chops, síntese, efeitos, métricas e MIDI, com uma ABI em C |
| `Sources/RemixCore/` | Swift: ponte com o motor, planejamento (regras, Gemini, validação, schema, crítica), pipeline, projetos, caches, pesos e A/B |
| `Sources/RemixStudio/` | o app em SwiftUI |
| `Vendor/` | Rubber Band, libsoxr e demucs.cpp (com o Eigen), com versões e patches em `Vendor/VENDOR.md` |
| `Tests/` | os testes e as fixtures; `Tests/RASTREIO-PYTEST.md` diz qual teste Swift cobre cada pytest antigo |

A especificação está em `.kiro/specs/app-nativo-macos/` e os relatórios de cada fase em `.kiro/reports/`.

## O Python antigo

O remix-llm começou como um pipeline em Python. Ele saiu na Fase 7, depois que cada pytest ganhou um teste Swift
ou um motivo escrito (`macos/RemixStudio/Tests/RASTREIO-PYTEST.md`). A tag `python-referencia` guarda o Python da
Fase 1 e as fixtures capturadas dele. Para recriar aquele ambiente
pelo `uv.lock` da tag, numa pasta separada:

```bash
git worktree add ../remix-llm-python python-referencia
cd ../remix-llm-python
uv sync
```

A última versão do Python, com os scripts de captura que vieram depois da tag, está no commit `e0c0ac7`.

## Licenças e uso pessoal

- O app inclui o Rubber Band (GPL-2.0-or-later) e código portado do pedalboard 0.9.26 (GPL-3.0) e do JUCE
  `ddaa091` (AGPLv3). **O resultado é GPL** e não pode ser distribuído sob outros termos.
- As outras bibliotecas: libsoxr (LGPL-2.1), demucs.cpp (MIT), Eigen (MPL-2.0) e nlohmann/json (MIT). Versões e
  licenças em `macos/RemixStudio/Vendor/VENDOR.md`.
- O app é de **uso pessoal**: não usa App Sandbox nem hardened runtime, porque lê pastas quaisquer e
  `~/Library`. Distribuir exigiria rever a licença e o sandbox.

## Limitações

- Só 4/4, e as seções começam em frases de 4 compassos.
- Tom relativo é ambíguo: Lá menor e Dó maior têm as mesmas notas. Na roda de Camelot, 8A e 8B combinam, então o
  remix não sai do tom.
- O LLM não ouve: ele combina a análise com o relatório da crítica e com `seguir_original` e
  `harmonia_original`, que o motor resolve sozinho.
- Em ritmos em que o "1" é ambíguo (funk, reggaeton), o compasso pode começar um ou dois tempos fora. A voz
  continua alinhada; só a frase fica deslocada em relação à bateria nova.
