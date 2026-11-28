# remix-llm

Remix automático em que **o LLM faz o papel de produtor**: ele lê a análise da música e escreve um
plano de arranjo em JSON. Um motor determinístico em Python transforma esse plano em áudio.
O LLM nunca toca no áudio.

```
música.mp3
   │  separacao.py   Demucs → vocals / drums / bass / other   (o "unzip" aproximado, em cache)
   ▼
   │  analise.py     grade de compassos, BPM, tom, seções, energia, onde tem vocal
   ▼
   │  planejamento/  LLM (tool use forçado) ou template de regras → plano JSON
   ▼
   │  validacao.py   erros voltam pro LLM corrigir; avisos só são exibidos
   ▼
   │  render.py      vocal esticado compasso a compasso + bateria e baixo programados + efeitos + master
   ▼
remix.wav
```

## Instalação

```bash
uv sync                             # ou: pip install -e . (já inclui demucs + google-antigravity)
uv sync --extra dev                 # adiciona pytest, jsonschema e ruff
export GEMINI_API_KEY=...           # usa Google Antigravity SDK (ou .env); crie em https://aistudio.google.com/app/api-keys
```

## Uso

```bash
# Completo: separa, analisa (em cache), pede o plano ao LLM e renderiza
python -m remixer musica.mp3 --pedido "deep house a 122 BPM, break longo e só um drop" --salvar-plano plano.json

# Com relatório objetivo pós-render e revisão automática pelo LLM (loop de crítica)
python -m remixer musica.mp3 --pedido "piano house a 124 BPM" --relatorio --revisar --salvar-plano plano.json

# Sem chave de API (presets: house, brazilian_bass, piano_house, big_room, funk, garage)
python -m remixer musica.mp3 --planejador regras --estilo brazilian_bass --bpm 124

# Editar o plano à mão, exportar stems + MIDI para a DAW ou fazer preview rápido só do build+drop
python -m remixer musica.mp3 --plano plano.json --exportar-stems stems_remix/ --exportar-midi arranjo.mid
python -m remixer musica.mp3 --plano plano.json --secoes build,drop --saida preview_drop.wav

# Interface gráfica local (Studio Web em Python puro: upload, prompt extra, seletor de modelos Gemini 4, player, editor, MIDI e stems)
remixer-gui                         # ou: python -m remixer.web --port 7860

# Escolher modelos Gemini modernos (gemini-4-carbon, gemini-4-neon, gemini-4-hydrogen, gemini-4-argon, gemini-3.8-flash...)
python -m remixer musica.mp3 --modelo gemini-4-neon --thinking high --pedido "UK garage com tétrades"
python -m remixer musica.mp3 --modelo gemini-4-carbon --pedido "piano house a 124 BPM" --relatorio --revisar

# Vocal mais limpo com MDX-Net (pip install -e ".[uvr]"); não separa bateria
python -m remixer musica.mp3 --separador uvr

# Stems já separados (por outro modelo, pela DAW) e samples seus (mono ou estéreo)
python -m remixer musica.mp3 --stems pasta_com_vocals/ --samples minha_lib/   # kick, clap, hat, perc (.wav)
```

### Estilos

O prompt do LLM traz três receitas, inspiradas nos estilos (timbres e convenções de arranjo, sempre com
melodias originais):

| Estilo | Na linha de | Ingredientes |
|---|---|---|
| Brazilian bass / slap house | Alok | 120–126 BPM, baixo `slap` sincopado, pluck em arpejo, pad de supersaw grave, vocal chops, `impacto` |
| Piano / disco house | Calvin Harris | 120–126 BPM, stabs de piano em 3+3+2, órgão no contratempo, chimbal disco, swing leve |
| Big room / future rave | David Guetta | 126–130 BPM, piano na intro, `rolo_de_caixa` no build, `impacto`, stabs e lead de supersaw |

Os planos das demos estão em `exemplos/plano_radio_brazilian_bass.json`, `exemplos/plano_nse_piano_house.json`
e `exemplos/plano_telefone_big_room.json`.

Exemplos de planos escritos para músicas reais:
[`plano_telefone.json`](exemplos/plano_telefone.json) (funk a 144 BPM levado para tech house a 130),
[`plano_funk.json`](exemplos/plano_funk.json) (indie rock a 127 BPM levado para funk a 120, com tamborzão e 808) e
[`plano_garage.json`](exemplos/plano_garage.json) (country a 122 BPM levado para UK garage a 130, com swing e um
gancho novo de vocal chops).

Para testar sem música nem Demucs:

```bash
python scripts/gerar_musica_teste.py teste/
python -m remixer teste/musica_teste.wav --stems teste/stems --saida teste/remix.wav
python -m pytest tests            # pip install pytest jsonschema
```

O modelo padrão vem do Google Antigravity SDK (`gemini-4-hydrogen`); troque com `--modelo` (`gemini-4-carbon`, `gemini-4-neon`, `gemini-4-argon`, `gemini-3.8-flash`, `gemini-3.7-flash`, `gemini-3.5-flash-lite`) ou com a variável `REMIX_MODELO`, e ajuste o raciocínio com `--thinking`.

## O que o LLM recebe e o que devolve

Ele recebe o resumo da análise (`Analise.resumo_para_llm()`), porque não ouve o áudio:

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

- **Padrões de 16 passos** (`x` batida, `o` batida fraca, `.` silêncio) são fáceis para o LLM escrever e triviais de renderizar.
  Com 32 passos o padrão vale para 2 compassos e alterna. Instrumentos: `kick`, `clap`, `hat` e `perc` (tambor do tamborzão).
- **`"kit"`**: `"house"` (sons com corpo, baixo com sidechain) ou `"funk"` (kick de 76 ms, tapa, tambor estalado,
  808 que some em 180 ms, bateria comprimida e saturada, master a −8 LUFS, vocal seco).
- **`harmonia_original`**: o instrumental da original sem percussão (o `other` do Demucs, ou o instrumental do UVR
  passado por HPSS), dos mesmos compassos do vocal. Entra como cama, com passa-alta e sidechain do kick.
- **`chops`** (vocal chop): uma melodia nova tocada com sílabas da própria voz. O render recorta sílabas
  sustentadas da seção-fonte, mede a nota de cada uma (pYIN + teste de série harmônica contra erro de oitava),
  limpa o vazamento abaixo da fundamental e afina cada batida no grau pedido, usando a sílaba mais próxima
  (zona de tecla) para afinar o mínimo. Passa por delay pontuado, no estilo UK garage.
- **`swing`** (0–0,4): atrasa as semicolcheias pares; 0,2 ≈ 60% de swing de MPC.
- **`sintes`**: camadas de sintetizador, cada uma com `instrumento` (`supersaw`, `pluck`, `piano`, `orgao`),
  `papel` (`acordes`, `arpejo`, `melodia`) e `padrao`. Acordes e arpejos seguem os acordes detectados nos compassos
  da fonte; `"voicing": "5"` toca só tônica, quinta e oitava (seguro quando a terça é duvidosa). O supersaw bombeia
  forte no sidechain, o pluck tem delay pontuado.
- **`tom`**: corrige o tom da análise para melodias, chops e graus quando os acordes mostram outro.
- **Baixo**: `"sintetizado"` (curto, para house), `"808"` e `"slap"` (estalado, de brazilian bass / slap house). Com `"seguir_original": true` ele toca,
  compasso a compasso, a nota do baixo da original (analisada sem percussão), então acompanha os acordes do vocal.
- **Graus da escala** no baixo, em vez de notas: o código converte para o tom detectado, então o LLM não erra de tom.
- **`fonte`** aponta para uma seção da original; o vocal (e opcionalmente a bateria original) sai dali.
- O LLM decide a forma; **contas de tempo ficam no código** (`render._Grade`).

## Decisões que importam

- **Acordes por compasso**: o croma do instrumental (sem percussão) é comparado com as 24 tríades, com a nota
  do baixo desempatando. Quando maior e menor empatam (power chord, guitarra distorcida), o acorde vira "5", sem
  terça, para nenhum sintetizador arriscar a terça errada. O LLM recebe os acordes de cada seção.
- **Cortes só nas pausas da voz**: cortar o vocal na linha do compasso parte palavras. Cada seção acha as pausas
  da voz (24 dB abaixo do nível dela): a frase que atravessa o fim termina no compasso seguinte; a que começa até
  um tempo antes do compasso (anacruse) entra inteira; um pedaço de frase no começo é pulado até a pausa; loops são
  aparados antes de repetir. Quando duas frases se encontram, a que termina cede numa pausa, e o stutter cede
  para uma frase inteira. Voz contínua sem pausa nenhuma sai com rampa de 80 ms.

- **Cada compasso da original é esticado sozinho** até caber num compasso do remix. O vocal cai na
  grade nova sem acumular atraso, e o mesmo código serve para músicas ao vivo com andamento oscilando.
- **BPM pelo compasso**: o beat tracker às vezes trava em 1,5× o tempo real (ritmos pontuados 3+3+2;
  numa das músicas reais ele deu 86 em vez de 127). O compasso é o pico mais forte da autocorrelação dos
  ataques entre 1,3 e 3,2 s, e o BPM sai dele.
- **Grade rígida em música de estúdio**: o beat tracker vem quantizado (~23 ms) e às vezes pula meio
  tempo entre seções. Quando o BPM local é estável, a análise ignora a fase dele e ajusta um "pente"
  aos ataques: o período que mais concentra os ataques, a fase na grade de semicolcheias (onde até ritmo
  sincopado cai) e o "1" entre as 16 semicolcheias, pelo grave e pela mudança de acorde. Na música de
  teste o primeiro compasso fica a 9 ms do real.
- **Seções por novidade entre frases de 4 compassos**: a média por frase apaga o ciclo de acordes e deixa
  aparecer a diferença entre verso e refrão. As 4 maneiras de agrupar compassos em frases são testadas
  (músicas com anacruse não começam a frase no compasso 0). O mesmo limiar decide quais seções recebem a mesma letra.
- **Harmonia sem o baixo original**: o instrumental da original passa por um passa-alta de 4ª ordem em 180 Hz.
  O do pedalboard é de 1ª ordem e deixava o baixo original vazar por baixo do baixo novo.
- **Vocal na frente**: o vocal separado chega no nível que tinha na mix original, e a base sintetizada em
  escala cheia (num funk com 808, o vocal ficou 11 LU abaixo). O render mede os dois em LUFS e põe o
  vocal 1 LU acima da base.
- **Mascarar a separação**: passa-alta, compressão e reverb no vocal, e a validação avisa quando o
  vocal ficaria sozinho, que é quando os artefatos aparecem.
- **Master**: −10 LUFS com `BrickwallLimiter` (teto −1 dBFS, true peak). O `Limiter` comum do pedalboard
  aplica ganho e clipa em 0 dB.

## Estrutura

| Arquivo | Papel |
|---|---|
| `remixer/dominio.py` | Entidades (`Analise`, `Secao`, `Plano`...), sem dependências de áudio |
| `remixer/analise.py` | librosa: grade de compassos, tom (Krumhansl), seções, energia, baixo, acordes e cache em disco |
| `remixer/separacao.py` | `Separador` (Protocol), `SeparadorDemucs` e `SeparadorUVR` com cache por hash, `PastaDeStems` |
| `remixer/planejamento/` | `PlanejadorAntigravity` (Google Antigravity SDK / Gemini 4 & 3.8), `PlanejadorPorRegras` (6 presets), schema dinâmico |
| `remixer/validacao.py` | Regras do plano (incluindo stems disponíveis, `voicing: "7"` e `volume` por camada); erros em português para o LLM ler |
| `remixer/sintese.py` | Kit de bateria (sintetizado ou WAVs mono/estéreo), baixo sintetizado e 808 |
| `remixer/instrumentos.py` | Sintetizadores melódicos (`supersaw`, `pluck`, `piano`, `orgao`), baixo `slap`, `caixa_de_rolo`, `impacto` |
| `remixer/chops.py` | Extração de sílabas (pYIN em passagem única), correção de oitava e vocal chops afinados |
| `remixer/render.py` | Grade, time-stretch por stem, bateria, baixo, sintes com voice-leading/tétrades, sidechain, `LadderFilter`, buses e master |
| `remixer/midi.py` | Exportação MIDI Format 1 multi-track (bateria GM, baixo, sintes, chops e marcadores de seção) em Python puro |
| `remixer/critica.py` | Medição objetiva pós-render (LUFS por seção, relação voz/base, vocal exposto, choques harmônicos) |
| `remixer/web.py` | Interface gráfica web local em Python puro (`remixer-gui` / `python -m remixer.web`) + `web_ui.html` |
| `remixer/cli.py` | Orquestração da CLI |

## Limitações e próximos passos

- Só 4/4, e as seções começam em frases de 4 compassos.
- Tom relativo é ambíguo: Lá menor e Dó maior têm as mesmas notas (na música de teste, Am–F–C–G sai como Dó maior).
  Na roda de Camelot 8A e 8B combinam, então o remix não sai do tom.
- A análise usa só librosa. `allin1` (estrutura e downbeats) e Essentia (`KeyExtractor`) são mais precisos;
  basta devolver a mesma `Analise`.
- O LLM continua sem ouvir diretamente: ele combina a análise inicial com o loop de crítica (`--revisar`) e
  `seguir_original`/`harmonia_original`, que o render resolve sozinho.
- Os sons do kit de funk são sintetizados. Com `--samples` (kick.wav, clap.wav, hat.wav, perc.wav) dá para usar
  um kit de verdade, que é o maior ganho possível de timbre.
- Ritmos em que o "1" é ambíguo (funk, reggaeton) podem ter o compasso começando um ou dois tempos fora;
  o vocal continua alinhado, só a frase fica deslocada em relação à bateria nova.
- Mais instrumentos: acordes/pads com FluidSynth + SoundFont, ou VST3 via `pedalboard.load_plugin`.
