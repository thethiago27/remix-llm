# Parada 4.7: conferir a grade, o desfazer, o "Salvar versão" e o rascunho

Esta é a conferência à mão da task 4 (4.6) e dos itens que ficaram da task 2 (R5-I1). Só você pode fazer: as chats não têm Acessibilidade.

Antes de começar:

- Deixe o Mac na tomada, com a tampa aberta.
- **Não toque na janela de teste fora desta lista.** Não aperte "Música de teste" nem "Gerar" em outro projeto: eles podem usar o Automático, que chama o Gemini.
- O projeto de teste é o "Projeto 1". Ele já tem a música de teste (feita no computador, sem rede) e o Planejador em Regras.
- Os jobs desta música são curtos (poucos segundos). Olhe a tela logo depois de apertar.
- Depois de digitar no JSON, espere um segundo antes de clicar ou apertar ⌘S: o editor lê o texto quando você para de digitar (até lá, a Grade diz "Lendo o plano…").
- Anote o que viu em cada passo: "ok" ou o que saiu diferente. Uma foto da tela ajuda quando algo sair diferente.

## Abrir o app

1. Abra o Terminal e cole este comando (uma linha só). Ele abre o app pela trava, porque a parada roda jobs. Se a outra linha estiver compilando, o Terminal diz "trava ocupada" e espera; o app abre sozinho depois.

```sh
cd /Users/thiagosouza/remix-llm-ui/macos/RemixStudio && TRAVA_CHAT="usuario (parada 4.7)" TRAVA_CODIGO=/Users/thiagosouza/remix-llm-ui/.build/tmp/editor/parada-4.7/app.codigo REMIX_ESTUDIO_RAIZ=/Users/thiagosouza/remix-llm-ui/.build/tmp/editor/estudio REMIX_AB_RAIZ=/Users/thiagosouza/remix-llm-ui/.build/tmp/editor/ab /Users/thiagosouza/.remix-llm-trava/trava-build.sh /Users/thiagosouza/remix-llm-ui/macos/RemixStudio/.build/debug/RemixStudio
```

2. Na lateral, clique em **Projeto 1**. Olhe: no Inspector (à direita), aba **Projeto**, o cartão **Planejador** mostra **Regras**. Se não mostrar Regras, pare aqui e feche o app com ⌘Q.

## O render e os painéis

3. Na barra de cima, aperte **Gerar remix completo** (o ícone de varinha). Espere a barra de baixo dizer "Nenhum job rodando". Olhe: a aba **Log** mostrou o progresso; a timeline mostra blocos; a barra de baixo diz "Plano válido" e "Referência: …".
4. Olhe os painéis do Inspector ▸ Projeto: **Fonte**, **Direção**, **Planejador** e **Saída** (com as flags e "Verificar o render"). Não mude nada. Olhe as abas de baixo **Análise**, **Player**, **Crítica** e **Diagnóstico**: cada uma mostra conteúdo. Player, Crítica e Diagnóstico dizem em cima "Render do estúdio: … (completo)".
5. Na barra de cima, **Exportar ▸ Plano JSON…**. Na janela de salvar, aperte ⇧⌘G, cole `/Users/thiagosouza/remix-llm-ui/.build/tmp/editor/parada-4.7` e salve com o nome `plano-exportado.json`. (Este arquivo volta no passo 22.)

## A timeline e o transporte

6. Compare os blocos da timeline com a aba **JSON (avançado)**: mesma ordem, mesmos nomes e compassos. Aperte as lupas − e + e "Ajustar": os números da régua mudam de passo. Clique num bloco: a aba **Seção** do Inspector mostra essa seção.
7. Olhe as faixas embaixo dos blocos (bateria, baixo…): são as medidas do render (traço cheio, não tracejado).
8. Aperte ▶ no transporte (barra de cima). A cabeça de leitura anda nos blocos. Clique na régua perto do fim e deixe tocar: a cabeça para no fim. Depois, na aba **Player**, aperte tocar lá: o tempo do transporte também anda (é o mesmo player). Pare.

## O preview parcial (R4-I1)

9. Inspector ▸ Projeto ▸ Saída: escreva `4` em "Preview parcial". Aperte **Renderizar** (⇧⌘R). Quando acabar, aperte ▶. Olhe: a cabeça de leitura **não** aparece nos blocos, e a barra de baixo diz que o estúdio tocou um preview. Pare.
10. **Apague o `4`** do Preview parcial (o campo fica vazio). Isto é importante: com o `4`, os próximos renders seriam parciais.

## JSON quebrado

11. Na aba **JSON (avançado)**, apague uma vírgula qualquer. Olhe: a timeline mostra a mensagem do erro, com linha e coluna, no lugar dos blocos; a aba **Grade** diz que não edita. Ponha a vírgula de volta.
12. Ainda no JSON, troque um `"compassos": 8` por `"compassos": "8"` (com aspas). Olhe: a timeline mostra a mensagem no lugar dos blocos. Tire as aspas.
13. Se a barra de baixo mostrar "Há edições guardadas de antes", clique **Descartar**. (Isto vem do texto que você digitou e desfez.)

## A grade

14. Clique num bloco que tenha bateria (um drop, por exemplo) e abra a aba **Grade**. Olhe: kick, clap, hat e perc, com "tocam no bus bateria". Clique num passo do **kick** três vezes: ele vira quadrado cheio, depois anel, depois ponto. Olhe: na aba JSON muda só a linha do kick; a barra de baixo diz **"edições não salvas"**; a timeline avisa que o plano mudou; nenhum job começa ("Nenhum job rodando").
15. Numa linha com poucos passos, clique nos quadrados e anéis até a linha ficar toda em ponto: a linha fica desligada (um traço em cada passo) e o botão 16/32 dela fica cinza. Clique num passo dessa linha: ela volta com 16 passos.
16. Aperte **16→32** numa linha: aparecem as colunas A e B; nas linhas de 16 passos, as colunas B ficam tracejadas e não aceitam clique. Aperte **32→16** para voltar.
17. Deixe a janela bem estreita: a grade rola para o lado, e os nomes kick, clap, hat e perc ficam parados. Volte a janela ao tamanho de antes.
18. Abra o menu **Editar**: ele diz "Desfazer passo … do …" (ou "16/32 do …"). Aperte ⌘Z duas vezes e ⇧⌘Z uma vez: a grade volta e avança.

## Desfazer com digitação (risco I7)

19. Na aba JSON, troque o número do `"bpm"` por um a mais (por exemplo, 124 para 125). Depois vá à aba **Grade** e clique num passo. Agora clique fora do texto (num bloco da timeline) e aperte ⌘Z duas vezes. Olhe e anote: o texto JSON ficou inteiro? (A barra de baixo diz "Plano válido"?) Qual é o bpm agora? Algo que você digitou sumiu sem aviso?

## Salvar versão

20. Se aparecer "Há edições guardadas de antes", clique **Descartar**. Depois, na Grade, clique num passo até a barra dizer "edições não salvas". Inspector ▸ Projeto ▸ Saída: ligue a flag **F-GRAVE-DUCK**. Aperte **⌘S** (ou o botão "Salvar versão" da barra). Olhe: "edições não salvas" some; na aba JSON, o histórico ganhou uma versão nova, marcada como atual.
21. Na aba JSON, troque o `"bpm"` por `999`. Aperte ⌘S. Olhe: aparece a mensagem de que o plano não passou na validação, e o histórico **não** ganha versão. Volte o bpm ao número de antes. Se aparecer "Há edições guardadas de antes", clique **Descartar**.

## Jobs, "Usar esta" e "Importar" com edições não salvas

22. Na Grade, clique num passo (aparece "edições não salvas"). Aperte **Renderizar** (⇧⌘R). Enquanto o job roda, a Grade diz que está só para leitura. No fim, a barra mostra "Há edições guardadas de antes" com **Restaurar edições**. Clique **Restaurar edições**: o seu clique volta à grade. Aperte ⌘Z: o restauro é desfeito. Aperte ⇧⌘Z: ele volta.
23. Com "edições não salvas" na barra, aperte **Só analisar** (na barra de cima). No fim: **não** aparece "Restaurar edições", e o seu clique continua na grade.
24. Na aba JSON, no histórico, aperte **Usar esta** numa versão mais velha. Olhe: aparece "Restaurar edições". Clique **Restaurar edições**.
25. Na aba JSON, aperte **Importar plano JSON…** e escolha `/Users/thiagosouza/remix-llm-ui/.build/tmp/editor/parada-4.7/plano-exportado.json` (o do passo 5). Olhe: aparece "Restaurar edições" de novo. Clique **Restaurar edições**.

## Fechar e abrir

26. Com "edições não salvas" na barra, feche o app com **⌘Q**. Rode de novo o comando do passo 1. Clique em **Projeto 1**. Olhe: aparece "Restaurar edições". Clique **Restaurar edições**.
27. Na lateral, aperte **Novo projeto** (cria um projeto vazio; não aperte nenhum job nele). Depois clique de novo em **Projeto 1**. Olhe: aparece "Restaurar edições". Clique **Restaurar edições** (assim a cópia das edições fica no disco para eu conferir).

## Arrastar uma música (fim)

28. No Finder, abra a pasta `/Users/thiagosouza/remix-llm-ui/.build/tmp/editor/parada-4.7` e arraste o arquivo `musica_teste.wav` para a janela do app, em cima da timeline. Olhe: o cartão **Fonte** mostra a música. Não aperte nenhum job depois disto.
29. Feche o app com **⌘Q**. O Terminal volta ao prompt. Avise que terminou e mande as anotações.
