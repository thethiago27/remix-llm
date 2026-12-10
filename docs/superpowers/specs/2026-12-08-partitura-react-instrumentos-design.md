# Partitura, produtor proativo, instrumentos novos e roteamento

Data: 08/12/2026. Estado: aprovado pelo usuário em 08/12/2026 ("pode começar a codar"). A 45.8 continua sem autorização: a fase 1 começa pelo que não muda a lista de ferramentas nem o que o agente vê.

## 1. Intenção

Em 08/12/2026 o usuário pediu quatro coisas para o RemixStudio:

1. instrumentos novos (sintetizadores e efeitos);
2. a obrigação de criar uma partitura do projeto antes do plano;
3. um pensamento proativo do agente, no estilo ReAct;
4. roteamento e orquestração.

O usuário preferiu começar sem a conversa de escopo ("pode começar"), então o motivo não foi dito. A leitura deste documento é esta:

- **A paleta é pequena.** Hoje o planejador escolhe entre 4 sintes, 3 baixos, 2 kits de bateria e 9 efeitos.
- **O agente vai direto ao plano.** Ele escreve o JSON e só reage ao que o lint e o verificador apontam.
- **O que o pedido busca.** Um agente que trabalhe como produtor: primeiro decide a música (a partitura: o que cada seção faz e quem toca), prevê o que pode dar errado, confere antes de registrar e tem mais sons para escolher.

## 2. Objetivos, não objetivos e antiobjetivos

**Objetivos**

- **Toda versão de plano tem uma partitura.**
  - O que ela diz:
    - o conceito do remix e o gancho;
    - as seções, com a energia pretendida e a função de cada uma;
    - quem toca em cada uma, por naipe: bateria, grave, harmonia, melodia, voz e transição;
    - os riscos previstos.
  - Nos planejadores agênticos (Gemini v2 e Claude), o agente registra a partitura antes do plano, e `registrar_plano` recusa sem ela.
  - Nos outros caminhos, o app deriva a partitura do plano.
- **O agente trabalha em ciclo de pensamento, ação e observação.**
  - Ele é proativo: põe os riscos na partitura e confere cada um com uma ferramenta antes de registrar o plano.
  - Ele propõe um gancho além do pedido.
- **Uma segunda paleta de instrumentos e efeitos no motor, atrás de uma flag nova.**
  - Os planejadores agênticos só a veem com a flag ligada.
- **Roteamento e orquestração** (fase 3): depende de uma resposta do usuário (seção 5.4).

**Não objetivos**

- **O planejador clássico e o por regras não mudam o plano que escrevem.**
  - Eles são a linha de base do A/B.
  - A partitura derivada deles é um arquivo ao lado do plano e não o altera.
- **O job não para para o usuário aprovar a partitura antes do plano.** Decisão minha (seção 7). Pode virar opção depois.
- **Um argumento `pensamento` obrigatório em cada ferramenta.** A seção 4 explica por quê.
- **Sub-sessões de LLM em paralelo** (um agente por naipe).

**Antiobjetivos** (seria falha mesmo funcionando):

- A partitura dizer uma coisa e o plano fazer outra sem ninguém ver.
- A obrigação da partitura fazer mais sessões terminarem sem plano: o orçamento acabar em recusas.
- A paleta nova mudar o som de um plano antigo ou das fixtures de paridade.
- A proatividade gastar mais do que o orçamento de hoje. O orçamento não muda.

## 3. Restrições

- **D23 vale para a paleta.**
  - Um valor novo num enum que já existe (`sintes[].instrumento`, `baixo.timbre`, `fx`) só vale com a flag `F-PALETA-2`:
    - o schema de `obter_schema_plano` só o lista com a flag;
    - a validação o recusa sem a flag;
    - o motor lança `ErroDeEntrada` sem a flag.
  - Os enums do Swift são `CaseIterable`. Nenhum schema ou validação pode listar a paleta 2 por `allCases` sem olhar a flag.
- **Acrescentar no fim, nunca inserir.**
  - Os instrumentos novos entram no fim de `INSTRUMENTOS` e do `enum Instrumento` do motor.
  - O cache de notas usa o índice do instrumento, e as fixtures de paridade não podem mudar.
- **As paradas do Componente 11 não mudam.**
  - A partitura não é um registro de plano: não entra nas paradas 2 e 3, na impressão digital nem no `melhorPlano`.
- **O orçamento `OrcamentoV2` não muda.**
  - `registrar_partitura` conta só nas execuções de ferramenta, como as outras.
- **As ferramentas são as mesmas para o Gemini v2 e o Claude.**
  - Elas vivem nas `FerramentasV2`, atrás do servidor MCP no caso do Claude.
  - A lista passa de 7 para 8, e o `ClaudeCodeRealTests` (45.8) confere 7.
- **As skills têm versão e hash no `manifesto.json`.**
  - Mudar o `fluxo-do-produtor` é versão nova, e o `PromptSistemaV2Tests` fixa os bytes da instrução.
- **Sessões reais só com autorização explícita do usuário:** Gemini, Claude e A/B.
- **O site não muda.** Isto é dentro do app, e o vocabulário público continua sem jargão.

## 4. Abordagens consideradas

**Partitura**

| Abordagem | Prós | Contras |
|---|---|---|
| **A. Ferramenta `registrar_partitura` e trava em `registrar_plano` (escolhida)** | Igual para os dois planejadores; a ordem "partitura antes" é conferida pelo app; dá para testar e medir | Uma ferramenta a mais e uma execução a mais por sessão |
| B. A partitura como campo dentro do plano | Nenhuma ferramenta nova | Plano e partitura nascem juntos, então não existe o "antes"; o formato do plano muda, e ele é a linha de base do A/B |
| C. Duas chamadas encadeadas (a primeira escreve a partitura, a segunda o plano) | Separação clara | Não encaixa no loop do Claude Code, que é um processo só; custa mais uma sessão |

**Pensamento proativo (ReAct)**

| Abordagem | Prós | Contras |
|---|---|---|
| **A. No prompt, na skill do fluxo e nos riscos da partitura (escolhida)** | Barato; nenhum schema muda; o Claude já escreve texto entre as chamadas, e o Gemini manda texto junto da chamada | O pensamento não é obrigatório: é pedido e medido |
| B. Argumento `pensamento` obrigatório em cada ferramenta | Dá para exigir | Muda os 8 schemas e o formato fechado dos argumentos, gasta tokens em toda chamada e mexe nos testes de propriedade |

**Instrumentos**

| Abordagem | Prós | Contras |
|---|---|---|
| **A. Sintetizados no motor em C++, como os de hoje, atrás da `F-PALETA-2` (escolhida)** | Determinísticos, offline, pelo mesmo caminho dos que existem | O timbre depende de ajuste de ouvido |
| B. Samples ou presets lidos de arquivos (como o `kit_com_samples`) | Som mais rico logo de saída | Licença dos samples, arquivos a distribuir, e o determinismo depende dos arquivos |

**Roteamento e orquestração:** duas leituras, na seção 5.4.

## 5. O design

### 5.1 A partitura

A partitura é o plano do produtor antes dos padrões. Ela diz:

- para que serve cada seção;
- a energia pretendida;
- quem toca em cada seção (a orquestração);
- o que pode dar errado.

Não traz os passos dos padrões: isso fica no plano.

**Formato** (fechado, passado como `partitura_json`, uma string JSON):

```json
{
  "conceito": "brazilian bass a 124 BPM: o refrão vira o drop com slap e pluck; a intro só com piano e voz filtrada",
  "bpm": 124,
  "gancho": "chops do refrão em arpejo no segundo drop",
  "secoes": [
    {"nome": "intro", "compassos": 8, "fonte": "S1", "energia": 0.3, "funcao": "apresentar a voz e o groove",
     "naipes": {"bateria": ["hat"], "grave": [], "harmonia": ["piano"], "melodia": [], "voz": ["voz"], "transicao": ["filtro_abrindo"]}},
    {"nome": "drop", "compassos": 16, "fonte": "S3", "energia": 1.0, "funcao": "o refrão com tudo",
     "naipes": {"bateria": ["kick", "clap", "hat"], "grave": ["slap"], "harmonia": ["supersaw"], "melodia": ["pluck"],
                "voz": ["voz", "chops"], "transicao": ["impacto"]}}
  ],
  "riscos": [
    {"risco": "a voz do S3 esticada de 118 para 124 BPM pode ganhar artefato", "conferir": "esticamento"},
    {"risco": "o tom da análise tem margem baixa", "conferir": "confianca"}
  ]
}
```

**Regras do formato**

- `conceito` e `gancho`: texto, obrigatórios.
- `bpm`: o do plano, com o mesmo limite de 0,8x a 1,25x do original.
- `secoes`: `nome`, `compassos` e `fonte` com as mesmas regras do plano:
  - de 4 a 32 compassos, múltiplo de 4;
  - no máximo 160 compassos no total;
  - `fonte` é uma seção da original.
- `energia`: de 0 a 1. `funcao`: texto curto.
- `naipes`: as 6 chaves, sempre presentes. Cada valor é uma lista, e cada naipe tem um vocabulário fechado, derivado do plano:

| Naipe | Vocabulário | No plano corresponde a |
|---|---|---|
| bateria | `kick`, `clap`, `hat`, `perc`, `bateria_original` | padrão não vazio, ou `bateria_original: true` |
| grave | `sintetizado`, `808`, `slap` (e os da paleta 2 com a flag) | `baixo.timbre` |
| harmonia | os instrumentos de sinte e `harmonia_original` | `sintes[]` com papel `acordes`, ou `harmonia_original: true` |
| melodia | os instrumentos de sinte | `sintes[]` com papel `arpejo` ou `melodia` (o pluck em arpejo do brazilian bass é melodia) |
| voz | `voz`, `chops` | `vocal` diferente de `nenhum`; `chops` presente |
| transicao | os nomes de `fx` | `fx` |

- `riscos`: de 1 a 6 itens. Cada `conferir` é um dos seguintes:
  - `secoes`, `frases_vocais`, `harmonia`, `confianca` ou `esticamento` (os aspectos de `inspecionar_analise`);
  - `previa` (`previa_secoes`);
  - `verificacao` (`verificar_plano`).
- **Quando um risco conta como conferido:** só por uma chamada aceita da ferramenta dele feita depois do registro da partitura que declarou o risco. No `esticamento`, o `bpm_alvo` tem de ser o `bpm` da partitura. Uma leitura da análise feita antes da partitura não vale, senão todo risco já nasceria conferido pelo primeiro passo do fluxo. Conferir custa uma execução local por risco, de 40.
- **A partitura derivada** (seção "Onde fica") é validada num modo relaxado, marcado por `"origem": "derivada"`: dispensa `gancho` e `riscos`, e o resto das regras vale igual. Uma partitura registrada pelo agente não pode usar esse modo.

**A ferramenta `registrar_partitura(partitura_json)`**

- Valida o formato e devolve `{"registrada": true, "partitura": n, "avisos": [...]}`. Uma partitura inválida volta como recusa, com os erros.
- Cada chamada aceita substitui a partitura da sessão.
- Conta uma execução de ferramenta e não mexe nos registros de plano.

**A trava em `registrar_plano`**

- **Sem partitura válida na sessão:** recusa com "Registre a partitura antes, com registrar_partitura."
- **Plano com estrutura diferente da partitura** (nome, compassos e fonte de cada seção, na ordem, e o `bpm`): recusa com a diferença, seção a seção. O agente muda o plano ou registra a partitura de novo.
- **Orquestração diferente** (quem toca em cada seção): não bloqueia. Vira achado do lint.

**O lint**

- Com partitura na sessão, o `lint_musical` acrescenta os achados de uma skill nova, `partitura-e-orquestracao`:

| Achado | Severidade |
|---|---|
| naipe declarado que não toca no plano | aviso |
| instrumento no plano fora da partitura | sugestão |
| risco não conferido (regra acima) | aviso |

- Sem partitura, o lint funciona como hoje, para os rascunhos.

**Revisão e reparo**

- A sessão de revisão (`revisarV2`) começa com a partitura do plano revisado já registrada, e o prompt de revisão a traz. O agente pode registrar outra.
- O reparo nunca muda a estrutura do plano, então não toca na partitura. Se o reparo tirar um efeito, o lint do plano entregue mostra a diferença.

**Onde fica**

- Ao lado do plano da versão: `planos/0003-gemini-v2.partitura.json`.
- `VersaoDoPlano` ganha `partitura: String?`, opcional, para as versões antigas abrirem iguais.
- Origem da partitura:
  - agente: a registrada na sessão;
  - reparo: a da versão reparada;
  - os outros (regras, Gemini clássico, edição, importado): derivada por `Partitura.derivar(plano:analise:)`, com `"origem": "derivada"`, conceito "derivada do plano", sem riscos e com a energia igual à fração de naipes ativos.

**A tela**

Uma aba "Partitura" ao lado do editor do plano, só de leitura. Esboço:

```
Conceito: brazilian bass a 124 BPM: o refrão vira o drop…        Gancho: chops do refrão no drop 2
            intro 8   verso 16   build 8     drop 16      break 8   outro 8
energia     ▂▂        ▄▄         ▆▆          ██           ▃▃        ▂▂
bateria     hat       kick hat   clap hat    kick clap…   —         hat
grave       —         slap       —           slap         —         —
harmonia    piano     piano      supersaw    supersaw     piano     piano
melodia     —         —          —           pluck        —         —
voz         voz       voz        voz         voz chops    voz       —
transição   filtro↑   —          riser rolo  impacto      reverb    —
Riscos: ✓ voz esticada (esticamento)   ! tom com margem baixa (confianca), não conferido
```

O Diagnóstico mostra a partitura da sessão, os riscos (conferidos ou não) e os pensamentos (seção 5.2).

### 5.2 O produtor proativo (ReAct)

**No `PROMPT_SISTEMA_V2` e no `fluxo-do-produtor` (versão 0.2.0)**

- **O ciclo.**
  - Antes de cada chamada de ferramenta, uma linha de texto "Pensamento:": o que já sabe, o que falta e o que espera dessa ação.
  - Depois do resultado, "Observação:": se bateu com o esperado, e o próximo passo.
- **A ordem nova:**
  1. ler a análise;
  2. registrar a partitura, com os riscos;
  3. conferir cada risco;
  4. esboçar o plano;
  5. passar o lint;
  6. pedir prévia só onde um risco ou o lint aponta;
  7. registrar o plano;
  8. verificar.
- **Proatividade:**
  - antes de registrar, perguntar o que o verificador vai reprovar e conferir antes;
  - o `gancho` é obrigatório: uma ideia além do pedido.

**No registro**

- O texto de cada turno já vai para o `sessao-llm.jsonl`, mas cortado em 240 caracteres (`FerramentasV2.cortar`).
- O corte do texto do modelo sobe para 2.000 caracteres, para o pensamento ficar inteiro. Vale nas duas `linhaDoModelo` (Gemini e Claude).

**Medida, sem obrigação**

- O Diagnóstico conta as chamadas sem pensamento: turnos com chamada de ferramenta e texto vazio.
- Também conta os riscos conferidos sobre os declarados.
- Se ajuda ou não, quem diz é o A/B das sessões reais.
- O "raciocínio" do Gemini (nível de thinking) é outra coisa e continua como está.

### 5.3 A paleta 2 (instrumentos e efeitos novos)

A flag nova `F-PALETA-2` é experimental, com o sintoma 5 (arranjo repetitivo) e os buses `sintes`, `baixo` e `fx`. Com ela ligada:

**Sintes**, no fim de `INSTRUMENTOS`, nesta ordem:

| Instrumento | Som | Onde cabe |
|---|---|---|
| `pad` | serras filtradas, ataque e soltura lentos | cama de house e garage, breaks |
| `stab` | acorde curto de house e rave (serra e quadrada, envelope de filtro rápido) | piano house, house |
| `lead` | lead de serra monofônico, com glide entre as notas | big room, brazilian bass |
| `acid` | linha 303 no filtro ladder ressonante que o motor já tem, com acento | tech house |
| `sino` | FM de sino ou marimba | melodias de brazilian bass |

**Baixo:** o timbre `reese` (duas serras desafinadas com filtro), do UK garage.

**Efeitos** de seção (`fx`):

| Efeito | O que faz |
|---|---|
| `downlifter` | ruído descendo, na saída do drop |
| `prato_reverso` | antes do drop |
| `parada_de_fita` | o tape stop no último tempo |
| `eco_no_vocal` | o último tempo da voz em eco pontuado |
| `gate_ritmico` | corta a harmonia em semicolcheias (trance gate) |

**O que cada item novo precisa**

- uma linha no `tratamentoDe` (ganho, sidechain, sala e eco);
- o programa General MIDI na exportação;
- o schema e a validação, presos à flag;
- uma referência `references/paleta-2.md` nas skills de gênero, dizendo quando usar cada um.

O planejador por regras não muda.

**Decisões da implementação (46.8a, 08/12/2026, minhas, para o usuário conferir)**

- A recusa sem a flag vem depois de resolver as flags, no render e no MIDI (`flags::conferirPaleta2`): o resolvedor precisa do plano lido, então o leitor do plano aceita os valores novos e a conferência os recusa, com a mensagem "Plano: secoes[i]: sintes[j].instrumento 'pad' só vale com a flag F-PALETA-2.".
- A flag não muda nenhum render por si: um plano sem a paleta 2 sai igual, bit a bit, em todos os buses, com e sem ela (teste). Os buses declarados são `sintes`, `baixo`, `midi` e `master`; os efeitos (46.8b) acrescentam os deles.
- Trocar o timbre do baixo muda também o ganho dos buses medidos contra a base (bateria mais baixo), como já acontece hoje do `sintetizado` para o `slap`. O `reese` muda os mesmos buses que o `slap` muda (teste).
- O `lead` e o `acid` são monofônicos: de um acorde, tocam a nota mais aguda, no render e no MIDI. O lead desliza da nota anterior da camada na seção (cerca de 50 ms); o acid abre o filtro mais no toque forte (`x`).
- Programas General MIDI: `pad` 89 (Pad 2 warm), `stab` 62 (Synth Brass 1), `lead` 81 (Lead 2 sawtooth, como o supersaw), `acid` 38 (Synth Bass 1) e `sino` 14 (Tubular Bells). O baixo continua no 38 em todos os timbres.
- Os timbres são um primeiro ajuste, com impressão fixa nos testes; o ajuste pelo ouvido é o da 46.9 e muda as impressões de propósito.

**Decisões da implementação (46.8b, 09/12/2026, minhas, para o usuário conferir)**

Cada efeito age onde age o efeito de hoje mais parecido:

| Efeito | Onde | Como |
|---|---|---|
| `downlifter` | `fx`, como o riser | ruído num passa-baixa que desce de 9 kHz a 250 Hz e some, nos 2 primeiros compassos da seção |
| `prato_reverso` | `fx` | prato de ruído agudo ao contrário, no último compasso, crescendo até o fim da seção |
| `parada_de_fita` | a base inteira (música, `fx` e os buses de instrumento), como a `pausa_antes_do_drop` | no último tempo, a velocidade cai de 1 a 0 e termina em silêncio; a voz segue |
| `eco_no_vocal` | `vocal`, como o `reverb_no_vocal` | o último tempo da voz num eco pontuado (3/4 de tempo, feedback 0,5), 2 compassos de cauda |
| `gate_ritmico` | `harmonia` e `sintes`, antes do tratamento | cada semicolcheia passa na primeira metade e cala na segunda, com rampas de 3 ms; o eco e o reverb dos sintes ficam por cima do corte |

- Os buses declarados pela flag passam a ser `sintes`, `baixo`, `harmonia`, `fx`, `vocal`, `bateria`, `chops`, `midi` e `master`, onde algum valor novo age. O design dizia `sintes`, `baixo` e `fx`, mas o eco muda a voz, o gate muda a harmonia, e a parada de fita muda a base inteira.
- O ganho da voz e o do `fx` são medidos contra a música. Então um efeito que muda a música (o gate, a parada) pode mudar também o ganho desses buses. Nos testes, cada efeito muda exatamente os buses dele.
- `parada_de_fita` com `pausa_antes_do_drop`, ou com o `breque` da F-BREQUE-COM-CAUDA, na mesma seção é recusada, no motor e na validação (46.8c), porque as três agem no último tempo. O motor só lê o `breque` no render, com a flag dele, e a recusa fica ao lado da recusa da pausa.
- O downlifter e o prato reverso perdem o sub com a F-FX-SEM-SUB, como o riser e a sirene.

**Decisões da implementação (46.8c, 09/12/2026, minhas, para o usuário conferir)**

- A validação recebe as flags do job (`validarPlano(…, flags:)`, padrão vazio). Sem a `F-PALETA-2`, um valor da paleta 2 tem a mensagem que diz a flag ("instrumento 'pad' só vale com a flag F-PALETA-2."). Um valor desconhecido continua com a mensagem de sempre, que lista a paleta de hoje, e com a flag lista a de hoje mais a 2.
- Recebem as flags: o pipeline (o plano, a revisão v1 e a revisão v2), o editor do plano (as flags da Saída), o lint, os reparos do verificador e as ferramentas `lint_musical`, `registrar_plano` e `previa_secoes`. Ficam sem elas o planejador v1 (o schema dele não tem a paleta 2) e a importação do Python (os projetos antigos não a usam).
- O schema de `obter_schema_plano` só lista a paleta 2 com a flag, no fim de cada enum, com uma descrição de cada valor.
- O lint ainda não vê os efeitos novos. A L-EMPILHAMENTO e a L-BUILDS-IGUAIS contam os efeitos de tensão por uma lista fixa, e a L-ROLO-E-BREQUE olha a pausa e o `breque`. O `prato_reverso` e a `parada_de_fita` seriam efeitos de tensão, e a parada contaria como a pausa. Mas as regras citam a skill `tensao-e-drop`, que só fala da paleta 2 na 46.5. Então eles entram nessas regras junto da referência, não antes. O reparo do verificador que acrescenta a pausa não entra num build com `parada_de_fita`, porque o plano ficaria inválido.
- O vocabulário da partitura aceita a paleta 2 sempre: a derivada vem de um plano que já passou pela validação com as flags do job. Conferir que a partitura do agente só usa a paleta 2 com a flag fica para a 46.4, quando ela for registrada.

**Aprovação**

- É pelo ouvido, no A/B cego entre duas versões de plano da mesma música, uma com a paleta e outra sem.
- É uma parada para o usuário, como as flags da Q2 e da Q3.

### 5.4 Roteamento e orquestração (fase 3, depende de uma resposta)

Há duas leituras.

**(a) Do agente.** É a que eu disse ao usuário que tinha entendido, e a resposta foi "pode começar", sem correção.

- **Roteamento.**
  - Antes da sessão, o app classifica o pedido por regra, sem chamada de LLM: os chips de estilo e as palavras do pedido levam a um dos 6 estilos ou a "livre".
  - A rota decide a skill do gênero que vai inteira na instrução de sistema (como o `fluxo-do-produtor` vai hoje) e a paleta sugerida.
  - Com "livre", nada vai junto.
- **Orquestração.**
  - O padrão orquestrador e trabalhadores, dentro da mesma sessão.
  - O agente (o orquestrador) escreve a partitura.
  - Uma ferramenta `propor_naipe(naipe, secao)` devolve uma sugestão determinística das receitas do gênero (o que as `Regras` já sabem fazer), e o agente aceita ou muda.
  - Sub-sessões de LLM por naipe ficam de fora: não cabem num processo `claude -p` só, nem no `--max-turns` e no orçamento do Componente 11.

**(b) Do áudio.**

- **Roteamento.**
  - Cada camada (sintes, baixo, chops, voz) vai para um bus com uma cadeia de efeitos escolhida no plano: eco, chorus, distorção, filtro, gate.
  - Também vai para buses de envio compartilhados (reverb e eco), com a quantidade de envio no plano.
  - Isso substitui o `tratamentoDe`, que hoje fixa ganho, reverb e eco por instrumento.
- **Orquestração.** São os naipes da partitura, que já entram na fase 1.

**Escolha:** fico com (a), salvo resposta contrária. A (b) combina com os efeitos novos e pode virar uma fase 4. Esta resposta só trava a fase 3.

### 5.5 Testes

| Teste | O que confere |
|---|---|
| `PartituraTests` | O formato fechado (cada campo, vocabulário e limite); a derivação (propriedade: a partitura derivada de qualquer plano válido, inclusive os 7 de `exemplos/`, bate com a estrutura dele e passa na validação do modo derivado); o modo derivado recusado numa partitura do agente; um risco conferido só por chamada depois do registro |
| `FerramentasV2Tests` (casos novos) | `registrar_plano` sem partitura recusa; com estrutura diferente recusa e mostra a diferença; a partitura não conta como registro nem muda a impressão digital; conta uma execução |
| `LoopV2Tests` e `LoopClaudeCodeTests` (Propriedade 32 e o análogo) | Os geradores registram a partitura antes dos planos; as paradas continuam na mesma ordem; caso novo: a sessão que nunca registra partitura termina sem plano, com a mensagem |
| `LintMusicalTests` (casos novos) | Os três achados da `partitura-e-orquestracao` |
| `PromptSistemaV2Tests` | Os bytes novos da instrução e o hash novo do `fluxo-do-produtor` |
| Motor (paleta 2) | Cada sinte, baixo e efeito novo com fixture determinística; com a flag desligada, todas as fixtures de hoje com os mesmos bits; o programa MIDI de cada um |
| `GeminiV2RealTests` e `ClaudeCodeRealTests` | 8 ferramentas, a partitura registrada antes do plano; só com autorização |

Primeiro vermelho, depois verde, com mutantes temporários na trava e nas paradas, como nas rodadas anteriores. A suíte inteira roda no fim de cada fase.

### 5.6 Fases e paradas

1. **Fase 1: partitura e ReAct.**
   - Formato, ferramenta, trava, lint e skill nova.
   - Derivação, versão do plano e tela.
   - Prompt, `fluxo-do-produtor` 0.2.0, corte de 2.000 caracteres e Diagnóstico.
   - **Parada:** uma sessão real (Gemini v2 e/ou Claude), com autorização. Mede se o plano foi registrado, se a partitura foi respeitada, os riscos conferidos e o orçamento.
2. **Fase 2: paleta 2 atrás da `F-PALETA-2`.**
   - **Parada:** o A/B pelo ouvido.
3. **Fase 3: roteamento e orquestração**, na leitura que o usuário confirmar.

**Antes da fase 1:** a fase 1 muda a lista de ferramentas que o `ClaudeCodeRealTests` (45.8) confere. Ela não toca nas `FerramentasV2` nem na lista do servidor MCP até a 45.8 rodar ou o usuário dispensá-la. Minha recomendação é rodar a 45.8 antes: assim a tarefa 45 fecha com o relatório da 45.9 descrevendo o fluxo que de fato rodou, e o teste real não é reescrito para 8 ferramentas sem nunca ter rodado com 7. O formato da partitura, a derivação e o lint podem começar antes, porque não mexem na lista.

Entra no `tasks.md` como a tarefa 46, com as paradas, só depois da aprovação deste documento. O requisito e o componente novos vão para o `requirements.md` e o `design.md` da spec, com a referência a este documento.

## 6. O que fica com quem constrói

- O texto exato das recusas e das linhas novas do prompt.
- Os parâmetros de cada sinte e efeito novos: valores de partida, ajustados de ouvido no A/B.
- Os números General MIDI de cada instrumento novo.
- Os detalhes visuais da aba Partitura: segue o `DESIGN.md` do app e o esboço acima.
- Onde a classe `Partitura` mora: em `Models/`, como o `Plano`.

## 7. Decisões minhas, para o usuário conferir

1. A partitura é registrada por uma ferramenta, e `registrar_plano` recusa sem ela ou com a estrutura diferente. A orquestração diferente só avisa. O arpejo conta como melodia, não como harmonia.
2. O job não para para o usuário aprovar a partitura.
3. As versões sem agente ganham uma partitura derivada do plano, para todo projeto ter uma.
4. O ReAct é pedido no prompt e medido no Diagnóstico, sem argumento obrigatório.
5. O texto do modelo no registro passa de 240 para 2.000 caracteres.
6. A paleta 2:
   - sintes `pad`, `stab`, `lead`, `acid` e `sino`;
   - baixo `reese`;
   - efeitos `downlifter`, `prato_reverso`, `parada_de_fita`, `eco_no_vocal` e `gate_ritmico`;
   - tudo atrás de uma flag só, aprovada pelo ouvido.
7. Roteamento e orquestração na leitura (a), do agente, sem sub-sessões de LLM.
8. A ordem: partitura e ReAct, depois a paleta, depois o roteamento; a 45.8 antes de a lista de ferramentas mudar.
