# Planejador do Set: escolher o modelo que monta o set — Design

Data: 2026-12-20
Status: aprovado em 2026-12-20; implementado (fases 1 a 3), sem commit

## 1. Intenção

Na Direção de um remix, o usuário escolhe quem planeja (o planejador) e, no Gemini, o modelo e o nível de raciocínio. Nos sets do AutoMix
não há escolha: "Montar Set v2" usa só as regras (`AutoMixPlannerV2`), e o modelo de linguagem só aparece depois, no Revisor e no
Compositor, escolhido sozinho pelo app (Gemini se houver chave, senão Meta, sempre com o modelo padrão do catálogo).

O usuário quer escolher na criação do set como escolhe no remix, e quer que o modelo escolhido **monte** o set, não só revise depois.

## 2. Objetivos

- Um seletor **Planejador** na criação do set com quatro opções: **Automático**, **Gemini v2**, **Meta** e **Claude Code**.
- No Gemini v2, os seletores de **modelo** (catálogo do `CatalogoGemini`, com "outro" para um id livre, como no remix) e de **raciocínio**.
- Na Meta e no Claude Code, o modelo e o esforço dos Ajustes, como no remix (uma linha diz qual é e onde trocar).
- Um campo **Direção**, em texto livre (por exemplo, "começar calmo e terminar no pico").
- O modelo monta o set partindo do set das regras (abordagem A, seção 5).
- O Revisor e o Compositor passam a usar o mesmo planejador e modelo escolhidos no set.

## 3. Não objetivos

- **O seletor do remix não muda.** O Gemini clássico e as Regras continuam na Direção do remix; a remoção vale só para o set.
- O modelo não recebe áudio.
- O modelo não monta o set do zero (abordagem B).
- As ferramentas de DJ entram no servidor MCP local só para o Claude Code dos sets; o planejador de remix não as vê.

## 4. Anti-objetivos (falha mesmo que "funcione")

- Ficar sem set porque o modelo falhou, parou no meio ou estourou o orçamento.
- Reordenar faixas e deixar transições genéricas em janelas desalinhadas (o que o `MixPlanEditor.reorderTracks` faz hoje: cada par novo
  ganha `bass_swap` fixo, até 16 tempos, com os cues dos vizinhos antigos).
- Duas cópias dos Ajustes se sobrescrevendo (por exemplo, o "sim" ao aviso do Claude voltando a `false`).
- Chave fora do Keychain, ou a chave aparecendo em log ou erro.
- Quebrar o Claude Code do remix.

## 5. Abordagens

- **A. O modelo parte do set das regras e refaz (escolhida).** As regras montam um set base; o modelo recebe esse set, a análise das
  faixas e as ferramentas de DJ, e muda ordem, transições, cues, efeitos, loops e stems. Se ele parar no meio, sobra um set válido. Risco:
  ancorar na ordem das regras; as ferramentas de leitura (análise e compatibilidade) existem para ele ter base para mudar.
- **B. O modelo monta do zero.** Mais liberdade, mais chamadas, e sem set se ele não terminar. Descartada.
- **C. Uma resposta só com ordem e estilos.** Barata, mas foge do jeito agêntico do Gemini v2 no remix. Descartada.

O usuário escolheu A.

## 6. Como (decidido)

### 6.1 O seletor e onde fica guardado

- Tipo novo `PlanejadorDoSet`: `automatico`, `geminiV2` (`"gemini-v2"`), `meta`, `claudeCode` (`"claude-code"`), com os mesmos nomes
  gravados do `TipoDePlanejador` do remix.
- Guardado no próprio set (`AutoMixSetProject`), com as chaves camelCase do Codable sintetizado do `set.json` (o snake_case fica só no
  `MixPlan`): `planejador`, `modeloGemini`, `nivelGemini` e `direcao`, todos opcionais na leitura (um set antigo abre com Automático,
  modelo e nível padrão e Direção vazia).
- As opções da folha (arco, modo, criatividade, stems, loops, cortes, mashups) também ficam no set (`opcoesDoPlanejador`), porque o
  Revisor e o Compositor precisam delas para remontar pela `reorder_tracks` (seção 6.4). Um set antigo sem elas usa o arco, o modo e a
  criatividade do `master` do plano e os padrões de `PlanOptions` no resto.
- O `AutoMixStore` guarda a seleção do set ativo. Os dois pontos de entrada usam a mesma seleção: o botão da Biblioteca (que hoje chama
  `planejarSet()` sem abrir a folha) e a folha de opções (`CreateMixSheet`).
- A folha de opções ganha uma seção **Planejador** no molde da `DirecaoView`: o seletor, o modelo e o raciocínio do Gemini v2, a linha
  da Meta e do Claude Code com o modelo dos Ajustes, o aviso de chave ausente e a verificação do `claude` (como no remix).

### 6.2 Automático

Gemini v2 se houver chave do Gemini no Keychain; senão Meta se houver chave da Meta; senão só as regras, com o status
"Set montado pelas regras (sem chave de modelo)". O Automático nunca escolhe o Claude Code (no remix também não).

No Revisor e no Compositor vale a mesma resolução; sem nenhuma chave, eles avisam que precisam de um modelo, como hoje.

### 6.3 O fluxo de criação

1. As regras montam o set base: `AutoMixPlannerV2.planSet(analyses:options:)` com as opções da folha (arco, modo, criatividade, stems,
   loops, cortes, mashups).
2. Com um planejador de modelo, roda a sessão de DJ no modo **montar**, sobre o set base, com a Direção e as opções.
3. O resultado vira o plano do set na hora (é criação, não revisão pendente). O plano anterior, se havia, vai para o undo.
4. Se a sessão falhar (rede, chave, orçamento zerado, erro do provedor), o set base das regras fica e a mensagem diz o motivo.
   **Cancelar** não aplica nada.
5. O status mostra o provedor e o modelo, as chamadas usadas e o motivo da parada. A sessão entra no histórico das revisões
   (`ReviewStorage`) com a origem `planejador`.

### 6.4 As ferramentas de DJ

As de hoje continuam: `inspect_plan`, `audit_mix`, `list_tracks`, `update_transition`, `update_track_cues`, `add_track_fx`, `set_loop`
e `propose_plan`. Mudam ou entram:

- **`reorder_tracks` remonta pelo planejador.** Recebe a nova ordem e, opcionalmente, escolhas por transição (cue de saída de A, cue de
  entrada de B, tempos, estilo, mashup → `TransitionChoice`). Roda `AutoMixPlannerV2.planSet` com `PlanDirectives(order:choices:)` e
  `strict: false`, com as mesmas opções da criação, e devolve ao modelo os `fallbacks` (as escolhas que o planejador não aceitou e por
  quê). Isso descarta as edições finas feitas antes; a descrição da ferramenta diz para reordenar primeiro e refinar depois. A troca
  vale também para o Revisor e o Compositor, que hoje herdam o defeito.
- **`read_track_analysis` (nova).** Para uma faixa: BPM, tom Camelot, energia média, LUFS, duração, seções (início, fim, rótulo,
  energia), drop principal, os melhores candidatos de cue de entrada e de saída, loops candidatos e se há atividade de stems. O id da
  faixa é o mesmo que a `reorder_tracks` aceita (o `PlanChain.orderedByFiles` casa caminho exato, caminho resolvido ou nome do arquivo).
- **`pair_compatibility` (nova).** Uma faixa contra as outras (ou contra as que o modelo listar), ordenadas pela nota do
  `AutoMixSequencer.pairScore`, com as partes da nota: esticamento de BPM, harmonia (com o pitch shift sugerido), timbre e energia.

### 6.5 Um laço para montar, revisar e compor

- A `SessaoDoRevisorDJ` vira uma sessão de DJ com **modo** (`montar(direcao)`, `revisar(pedido)`, `compor(direcao)`) e o prompt de cada
  modo (`Recursos/Prompts/planejador_dj.txt` novo, ao lado do `revisor_dj.txt`). O `ProvedorDoRevisorDJ` vira o provedor de DJ, com
  `gemini(modelo:nivel:)`, `meta(modelo:esforco:)` e, na fase do Claude Code, `claudeCode(...)`. A closure de execução do provedor é o
  ponto de encaixe do Claude Code, que não é uma `ConversaV2`.
- **Orçamento:** o `orcamentoV2` dos Ajustes, como no remix (chamadas de modelo e execuções de ferramenta). Vale para os três modos.
- **Gemini nos sets: sempre `store=false`.** Nada fica guardado no servidor do Google, e não há interação para apagar depois. (O remix
  respeita o ajuste de retenção; nos sets fica fixo, para não precisar registrar ids em `interacoesGuardadas`.)
- O conhecimento de DJ continua no RAG local próprio (`conhecimento_dj.md`).

### 6.6 Ajustes compartilhados

O `AutoMixStore` lê e grava os Ajustes (Meta, Claude Code, orçamento, o "sim" ao aviso do Claude) pela **mesma instância** do
`EstudioStore`, que grava a struct inteira no `didSet`. Não abre uma cópia própria com `AjustesDaQualidade.ler()`. A verificação do
`claude` (`verificarOClaude`, `situacaoDoClaude`) também vem do `EstudioStore`.

### 6.7 Claude Code (fase própria, por último)

- Um adaptador das ferramentas de DJ para o `FerramentasDoServidorMCP`, com o orçamento.
- A sessão segue as mesmas garantias do remix: a origem da chave é `none` (assinatura); só ferramentas com o prefixo do app; um único
  servidor MCP; `conferirAntes` (login da assinatura); o aviso da primeira sessão (`claudeConfirmado`); modelo e esforço de
  `modeloClaude` / `esforcoClaude`; o executável de `caminhoDoClaude` ou da detecção.
- O caminho preferido é extrair do `PlanejadorClaudeCode` a supervisão da sessão (leitura do stream JSON, as conferências de isolamento,
  inatividade e cancelamento) para um tipo comum aos dois. O remix passa a usá-lo sem mudar de comportamento, e os testes do Claude Code
  do remix guardam isso.

### 6.8 O que sai do Mac

Como no remix: a análise das faixas (sem áudio), os nomes dos arquivos, a Direção e o plano vão ao provedor escolhido.

## 7. Testes

Com os transportes roteirizados e o executor falso do Claude Code (nada vai à rede):

- montar aplica as edições do modelo; com falha do provedor, o set das regras fica; cancelar não aplica nada;
- a escolha do Automático para cada combinação de chaves;
- `reorder_tracks` remonta pelo planejador (transições planejadas, não `bass_swap` fixo) e devolve os `fallbacks`;
- `read_track_analysis` e `pair_compatibility` devolvem os campos e a ordem esperados;
- os campos novos do set fazem ida e volta em JSON, e um set antigo sem eles abre com os padrões;
- o orçamento dos Ajustes é respeitado nos três modos;
- Claude Code: o adaptador lista e executa as ferramentas; cada garantia de isolamento recusa a sessão que a viola;
- as suítes do Claude Code do remix continuam verdes.

## 8. Ordem sugerida

1. Seletor, persistência, Automático e montagem com Gemini v2 e Meta (laço compartilhado, ferramentas novas, `reorder_tracks` pelo
   planejador).
2. Revisor e Compositor com o mesmo provedor e orçamento.
3. Claude Code.

## 9. Decisões minhas, para conferir

- Aplicar o set do modelo direto, com o anterior no undo (em vez de uma proposta pendente como a do Revisor).
- Cancelar não aplica nada, nem o set das regras.
- O Automático nunca escolhe o Claude Code.
- Gemini dos sets sempre sem retenção no servidor (`store=false`).
- O orçamento dos sets é o mesmo `orcamentoV2` dos Ajustes do remix.
- As opções da folha ficam guardadas no set.

## 10. Deixado para quem constrói

O formato exato do JSON das ferramentas novas, quantos candidatos de cue mostrar, o texto dos prompts, o layout da folha, o rótulo do botão
da Biblioteca e os nomes dos tipos novos.
