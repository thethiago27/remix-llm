# Ajudantes do set — Design

Data: 2026-12-24
Status: aprovado em 2026-12-24

## 1. Intenção

O modelo que monta o set decide tudo sozinho, numa sessão só, e às vezes decide coisas que a Direção não pediu. Ele passa a poder chamar
ajudantes durante a montagem: outras sessões do mesmo modelo, cada uma com um papel, que trabalham em paralelo e devolvem propostas.

Decisões do usuário:

- O agente principal cria agentes durante o trabalho, para ajudar na produção.
- Sem conversa com o usuário: a montagem continua autônoma.
- Caminho A: três especialistas prontos (Remixador, Transições e Crítico).

Os itens marcados com **(escolha do design)** não foram pedidos pelo usuário e podem mudar na revisão.

## 2. Objetivos e limites

Objetivos:

- O principal continua trabalhando enquanto os ajudantes rodam.
- Mais de um remix pode ser planejado ao mesmo tempo.
- O set montado é conferido contra o texto da Direção antes de ser entregue.
- O usuário vê quem está rodando, em quê, e quanto já foi gasto.

Fora do escopo:

- Perguntas ao usuário, em qualquer momento.
- Ajudantes no modo Remix, no Revisor e no Compositor. Só "Montar set".
- Papéis inventados pelo modelo e ajudantes que criam ajudantes.
- Renders em paralelo: o motor continua rodando um por vez.

Seria um fracasso, mesmo funcionando: um ajudante mudar o set sem o principal aceitar; um ajudante com erro derrubar a montagem; ou o gasto
crescer sem o usuário perceber.

## 3. Abordagens

| Caminho | A favor | Contra |
|---|---|---|
| **A. Especialistas prontos (escolhido)** | previsível, testável, cada um só com as ferramentas de que precisa | um papel novo exige mudar o app |
| B. Ajudantes livres | o mais flexível | depende de o modelo delegar bem; custo e erros difíceis de limitar |
| C. Equipe fixa | simples de acompanhar | gasta tudo até num set fácil; o principal não escolhe |

## 4. Como é hoje

- `SessaoDJ` roda o laço do modelo sobre um `AutoMixDJToolExecutor`, que edita uma cópia do plano (`workingPlan`).
- `create_remix` já abre outra sessão de IA, mas ocupa o único `trabalho` do executor, e o principal espera o fim.
- `RemixadorDoSet.abrir` e `terminar` já separam as etapas: a análise e o render passam pela `FilaDeJobs`; o plano é escrito fora dela, numa
  `BancadaDeRemix`. Por isso, planejar vários remixes em paralelo não exige mudar o job de remix.
- O `MotorNativo` é um `actor`: prévias pedidas ao mesmo tempo esperam a vez.

## 5. Os papéis

| Papel | Recebe | Ferramentas | Devolve |
|---|---|---|---|
| **Remixador** | uma faixa da biblioteca, estilo, BPM e `brief` | as `remix_*` da bancada dele | um remix pronto na biblioteca |
| **Transições** | uma ou mais passagens e o objetivo | leitura, `suggest_transitions`, `update_transition`, `set_loop`, loops do Catálogo, `check_render` | uma proposta de edições |
| **Crítico** | a Direção, as opções e o plano atual | só leitura, `audit_mix` e `check_render` | uma lista de achados |

- Todos usam o provedor e o modelo do principal. **(escolha do design)**
- Todos recebem a Direção inteira, além da tarefa.
- Cada papel tem um arquivo de prompt em `Recursos/Prompts/`: `ajudante_remixador.txt`, `ajudante_transicoes.txt` e `ajudante_critico.txt`.
  O Remixador recebe também as instruções da bancada; os outros dois, o conhecimento da skill `mixagem-de-set-dj`.
- Transições não muda cues, ordem nem efeitos de faixa, porque eles afetam as passagens vizinhas. Se achar que precisa, escreve a sugestão no
  resumo.
- Cada achado do Crítico traz: o alvo (faixa, transição ou set), a gravidade (`alta`, `media` ou `baixa`), o trecho da Direção, o que o set faz e
  uma sugestão. Ele aponta tanto o que foi ignorado quanto o que foi inventado.

## 6. As ferramentas do principal

| Ferramenta | O que faz |
|---|---|
| `spawn_helper` | cria um ajudante (`role`, `task` e o alvo) e volta na hora, com o `helper_id` |
| `list_helpers` | o estado de cada um e o gasto comum |
| `wait_helpers` | espera um (`any`) ou todos (`all`) e devolve os resultados novos |
| `apply_proposal` | aplica a proposta de um ajudante de Transições |
| `cancel_helper` | cancela um ajudante |

- Com os ajudantes ligados, `create_remix` sai da lista, porque o Remixador faz o papel dele. `open_remix` continua para o principal escrever um
  plano ele mesmo. Com os ajudantes desligados, a lista é exatamente a de hoje.
- O papel Remixador só existe com "Deixar o modelo criar remixes" ligado.
- No Claude Code, `wait_helpers` espera até 240 s e devolve `running`, como o `wait_remix`.
- `propose_plan` é recusado enquanto houver ajudante rodando: o principal espera ou cancela.

## 7. Propostas de transição

O ajudante trabalha numa cópia do plano feita na hora em que foi criado. A proposta é o estado final de cada passagem da tarefa: a transição e as
camadas de loop dela. Editar uma transição não mexe em mais nada do plano, então não é preciso repetir as edições.

`apply_proposal` troca as passagens numa cópia do plano atual, e só fica com ela se todas couberem e o plano passar na validação. Antes, confere
cada passagem pelo par de arquivos das faixas, porque o índice muda quando o principal reordena:

- as duas faixas não são mais vizinhas, ou o par aparece mais de uma vez: recusa;
- a transição ou os cues das duas faixas mudaram desde a cópia: recusa e diz o que mudou;
- só o índice mudou: aplica no índice novo.

Duas tarefas de Transições rodando não podem ter a mesma passagem; `spawn_helper` recusa a segunda.

## 8. O Crítico

Para a conferência não depender da vontade do principal, o app a exige: com ajudantes ligados e Direção preenchida, o primeiro `propose_plan` é
recusado se nenhum Crítico terminou desde a última mudança de ordem ou de faixas. **(escolha do design)**

- A exigência vale uma vez por sessão. Se o Crítico falhar, for cancelado ou não houver orçamento, o plano segue, com um aviso no resumo.
- O veredito é informativo: o principal pode discordar, mas o resumo do `propose_plan` precisa dizer o que fez com cada achado `alta`.
- O auditor e a validação do plano continuam sendo a aprovação objetiva.

## 9. Gasto

| Limite | Padrão |
|---|---|
| Ajudantes ao mesmo tempo | 3 |
| Chamadas de modelo de todos os ajudantes, por montagem | 160 |
| Por Remixador | o orçamento de Ajustes ▸ Qualidade (16 chamadas) |
| Por Transições | 12 |
| Por Crítico | 8 |

- Os números são pontos de partida **(escolha do design)**. O limite comum e o de simultâneos ficam em Ajustes ▸ Qualidade.
- Ao criar um ajudante, o app reserva o limite do papel no gasto comum e devolve o que sobrar no fim. Sem saldo, `spawn_helper` recusa e diz
  quanto resta. O principal tem o orçamento próprio de hoje.
- **Muda uma decisão de 22/12:** os remixes delegados não tinham teto. Com 160 chamadas comuns, cabem cerca de 10, contando que cada um gaste
  tudo o que pode.

## 10. Falha e cancelamento

- Um ajudante que falha devolve `failed` e o motivo. O principal decide se tenta de novo, resolve sozinho ou segue sem ele.
- Cancelar a montagem cancela todos, inclusive os processos do `claude`. A tela é liberada na hora, como hoje, e a limpeza termina ao fundo.
- O principal que termina sem `propose_plan`, por orçamento, encerra os ajudantes. Propostas não aplicadas são descartadas e citadas no resumo.
- Remixes prontos ficam na biblioteca. Projetos vazios são apagados, como hoje.
- Automático sem chave monta pelas regras, sem ajudantes.

## 11. A tela

Em Set ▸ Faixas, no preparo, abaixo de "Remixes":

```
Ajudantes
[x] Deixar o modelo chamar ajudantes
    Outras sessões do mesmo modelo planejam remixes, comparam
    transições e conferem a Direção. Gasta mais chamadas.
```

Ligado por padrão **(escolha do design)** e guardado em `OpcoesDoSet`. Durante a montagem, a mesma seção mostra:

```
Ajudantes                              42 de 160 chamadas
Remixador    faixa-4.mp3, house 126    planejando         (x)
Transições   2→3 e 5→6                 pronto, aplicada
Crítico      Direção                   conferindo         (x)
```

O `(x)` cancela só aquele ajudante. A lista fica visível até a próxima montagem. O histórico das revisões guarda, por ajudante, o papel, a
tarefa, o resultado e as chamadas gastas.

## 12. Onde muda

- **Novo, em `RemixCore/AutoMix/Agent/`:** os papéis e seus limites; a equipe, um `actor` com os ajudantes, as vagas e o gasto comum; a proposta de
  transições; e `AutoMixDJToolExecutor+Ajudantes.swift`, com as ferramentas da seção 6.
- **`SessaoDJ`:** ganha o modo de ajudante e aceita um executor pronto. O `ProvedorDJ` não muda, então os três provedores servem.
- **`AutoMixDJToolExecutor`:** aceita um papel, que restringe as ferramentas e as passagens que ele pode editar.
- **`RecursosDoDJ`, `OpcoesDoSet`, ajustes da qualidade e `AutoMixStore`:** levam a opção, os limites e o estado até a tela.
- **Docs:** README, CHANGELOG e `Recursos/Prompts/ORIGEM.md`.

O motor C++, a ABI e o formato do plano não mudam.

## 13. Testes

Sem rede nem créditos, com os dublês que já existem:

- `spawn_helper` volta antes de o ajudante terminar, e o quarto simultâneo é recusado;
- o gasto comum nunca passa do limite, e a reserva não usada volta;
- uma proposta sobrevive à reordenação, é recusada se o par se separou ou mudou, e não aplica pela metade;
- cada papel só enxerga as ferramentas dele;
- dois Remixadores planejam em paralelo, e os dois remixes chegam à biblioteca;
- a exigência do Crítico vale uma vez, e a falha dele não trava a montagem;
- cancelar não deixa tarefa, processo nem projeto vazio;
- com os ajudantes desligados, as ferramentas e o pedido são idênticos aos de hoje;
- um set gravado antes desta versão abre.

Depois, com autorização do usuário porque gasta créditos: montar o mesmo set real com e sem ajudantes, comparar o tempo, as chamadas e a nota do
auditor, e escutar os dois.

## 14. A cargo de quem constrói

Nomes dos tipos, a divisão em arquivos, o texto dos prompts e o formato exato das respostas JSON.
