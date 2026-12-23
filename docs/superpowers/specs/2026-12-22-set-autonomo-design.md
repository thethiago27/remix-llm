# Set autônomo — Design

Data: 2026-12-22
Status: aprovado em 2026-12-22; implementado, sem commit

## Intenção

O modelo que monta o set só mexia em ordem, transições, cues, efeitos e loops da própria faixa. Quando duas faixas não casam, ele agora pode
remixar uma delas ou cobrir a passagem com um loop do Catálogo.

## Decisões do usuário

- Cria remixes sozinho e sem teto.
- Tem os dois modos: delegar com um pedido próprio ou escrever o plano com as ferramentas.
- Os loops do Catálogo valem nos remixes e nas transições.

## Como funciona

- `RecursosDoDJ` leva à sessão a biblioteca, o `RemixadorDoSet` e o `SonsDoSet`. Sem eles, a lista de ferramentas é a anterior.
- `RemixadorDoSet` cria o projeto e roda o job na fila do app. `BancadaDeRemix` guarda o remix aberto no modo direto; um por vez.
- O orçamento da sessão é o `OrcamentoV2.doSet`: pelo menos 60 chamadas de modelo e 240 ferramentas. Skills, prévias, verificações e buscas
  recomeçam a cada remix aberto.
- As flags fixas entram ligadas. O modelo só pode desligar, por remix, ids que existem no catálogo.
- Cancelar ou falhar não muda o plano. Os remixes prontos ficam na biblioteca.
- No Claude Code, uma ferramenta espera até 240 s e devolve `running`; `wait_remix` continua. A cada 15 s ela conta como atividade.
- `MixPlan.layers` só vai ao JSON quando existe. A camada cobre a janela e até 32 batidas de cada lado, com no máximo 4 por transição.
  Editar a transição ajusta ou tira a camada; remontar o set descarta todas.
- Um loop que sumiu do Catálogo sai do render com aviso.

## Alinhamento da rampa

O esticador em tempo real corta `getStartDelay()` sem antes preencher `getPreferredStartPad()`, como o Rubber Band pede. Por isso o áudio dos
decks dentro de uma transição com rampa sai adiantado da grade: 46 ms no render de alta qualidade e 23 ms no rápido. Os dois decks erram
juntos, então batem entre si, mas há um salto nas emendas da janela.

As transições com camada de loop já saem alinhadas. As outras continuam como eram, porque o plano aprovado pede áudio idêntico nos sets sem
camadas. Corrigir todas é passar `alinhar = true` em `render_window` e regravar o golden do set.
