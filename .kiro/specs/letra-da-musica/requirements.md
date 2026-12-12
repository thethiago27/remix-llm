# Requirements Document

## Introduction

Hoje o planejador LLM do RemixStudio não sabe o que é cantado. O resumo da análise traz BPM, tom, seções com energia e fração de voz, e as ferramentas do v2 mostram harmonia, frases e pausas da voz. Nada disso diz as palavras. O RAG on-device também não ajuda: ele indexa só as skills, as evidências, os exemplos, os limiares e as flags do motor, não a música do job.

Esta feature dá a letra ao planejador. A Etapa da Letra transcreve a voz separada (`vocals.wav`) no próprio Mac com o transcritor de fala do macOS (`SpeechAnalyzer` com `SpeechTranscriber`). Em seguida, alinha cada linha à grade de compassos e às seções da análise e marca as linhas que se repetem (os ganchos). Quando o usuário cola a letra oficial no projeto, as palavras coladas substituem as transcritas e herdam os tempos delas. O resultado chega aos planejadores v2 (Gemini v2 e Claude Code) de duas formas: um resumo curto no pedido da sessão e a ferramenta `ler_letra`, com o detalhe por seção.

Com a letra, o planejador pode escolher a fonte do drop pelo gancho, a frase curta do build e a linha do break, evitar cortar uma linha que começa antes da seção e atender pedidos que citam um trecho da letra.

Escolhas já confirmadas pelo usuário:
- O motor de transcrição é o da Apple, sem peso para o app baixar. A precisão em voz cantada é o risco principal: no MIREX 2026, o melhor ASR em letras multilíngues ainda errou de 27% a 29% das palavras. Por isso cada linha leva a confiança, e a letra colada corrige as palavras.
- A letra vai ao planejador na nuvem (Google ou Anthropic), com a chave ligada por padrão em Ajustes ▸ Qualidade.
- O idioma é Automático por padrão, e o projeto pode fixar um idioma.
- Só os planejadores v2 recebem a letra. O Planejador Clássico e o Planejador por Regras ficam como estão.

Convenções deste documento, as mesmas da spec `app-nativo-macos`:
- Prosa em pt-BR. Identificadores, chaves JSON, nomes de arquivos e as palavras-chave EARS (WHEN, WHILE, IF/THEN, WHERE, THE, SHALL) ficam como estão.
- Os números de limiar (0,45 s, 8 tempos, 0,5, 0,75, 0,3, 30 s, 1.500 caracteres) são valores iniciais, a calibrar com a Suíte de Avaliação da Letra.

## Glossary

- **Pipeline**: o orquestrador `Pipeline` de `RemixCore/State`, que roda separação, análise, planejamento, verificação e render de um job.
- **Etapa da Letra**: a parte do Pipeline que escolhe o idioma, obtém a Transcrição (do cache ou transcrevendo), lê a Letra Colada e monta a Letra Alinhada.
- **Voz Separada**: o arquivo `vocals.wav` dos stems do job.
- **Seção da Original**: uma seção da análise da música original (`Secao`, ids `S1`, `S2`...), com compasso de início, número de compassos, energia e fração de voz (`vocal`, de 0 a 1).
- **Transcritor da Letra**: o protocolo `TranscritorDeVoz` e a implementação `TranscritorDaApple`, que usa `SpeechAnalyzer` e `SpeechTranscriber` do framework Speech do macOS.
- **Modelo de Fala**: o modelo de reconhecimento de um idioma que o macOS instala e guarda (`AssetInventory`), fora da pasta de modelos do app.
- **Transcrição**: a `TranscricaoDaVoz`, a lista de palavras reconhecidas na Voz Separada, cada uma com texto, início e fim em segundos e confiança de 0 a 1 quando o transcritor a informa.
- **Cache da Letra**: o `CacheDaLetra`, que guarda Transcrições e decisões de idioma na pasta de detalhes dos caches (`~/Library/Caches/RemixStudio`).
- **Escolha do Idioma**: a `EscolhaDoIdioma`, que decide o idioma da transcrição a partir da preferência do projeto, da Letra Colada ou de um trecho de teste.
- **Idioma Automático**: a preferência de idioma do projeto quando o usuário não fixou um idioma.
- **Letra Colada**: o texto da letra que o usuário colou no projeto.
- **Leitor da Letra Colada**: a função `LetraColada.ler(_:)`, que transforma a Letra Colada em linhas e palavras.
- **Alinhador da Letra**: o `AlinhadorDaLetra`, que monta a Letra Alinhada a partir da Transcrição, da análise e da Letra Colada.
- **Letra Alinhada**: a `LetraAlinhada`, o resultado do Alinhador da Letra: as Linhas da Letra com tempos, Posições na Grade, seções, confiança e Ganchos, mais a origem, o transcritor e o idioma.
- **Linha da Letra**: uma linha da Letra Alinhada, transcrita ou colada.
- **Posição na Grade**: o par `[compasso, tempo]`: o compasso da grade da análise e o tempo de 0 a 4 dentro dele, com 2 casas. É a convenção das frases vocais dos detalhes da análise.
- **Normalização da Letra**: o texto em minúsculas, sem acentos, sem pontuação e com um espaço só entre as palavras.
- **Similaridade de Palavras**: 1 menos a distância de edição entre as listas de palavras normalizadas de duas linhas, dividida pelo tamanho da lista maior.
- **Palavra Ancorada**: uma palavra colada que o Alinhador da Letra emparelhou com uma palavra transcrita igual ou parecida depois da Normalização da Letra.
- **Fração Ancorada**: a fração das palavras coladas que são Palavras Ancoradas.
- **Gancho**: um grupo de pelo menos 2 Linhas da Letra parecidas (refrão, bordão ou frase repetida), com id `R1`, `R2`...
- **Anacruse**: uma Linha da Letra que começa antes do início da sua seção, como a primeira linha de um refrão que entra no último tempo da seção anterior.
- **Ferramentas do v2**: as `FerramentasV2`, que declaram e executam as ferramentas do planejador v2.
- **Execução de Ferramenta**: uma chamada de ferramenta contada no orçamento `execucoesDeFerramenta` da sessão, aceita ou recusada.
- **Servidor MCP Local**: o `ServidorMCPLocal`, que expõe as Ferramentas do v2 ao Claude Code.
- **Planejador Gemini v2**: o `PlanejadorGeminiV2`.
- **Planejador Claude Code**: o `PlanejadorClaudeCode`.
- **Planejador v2**: o Planejador Gemini v2 ou o Planejador Claude Code.
- **Planejador Clássico**: o `PlanejadorGemini`.
- **Planejador por Regras**: o `PlanejadorPorRegras`.
- **Prompts do v2**: as funções `Prompts.planejarV2`, `Prompts.revisarV2` e `Prompts.sistemaV2` e os modelos de texto delas em `Recursos/Prompts`.
- **Construtor de Instruções**: o `ConstrutorDeInstrucoes`, que monta a instrução de sistema das sessões do Planejador v2.
- **Resumo da Letra**: o bloco de texto curto sobre a letra que entra no pedido de uma sessão do Planejador v2.
- **Ajustes da Qualidade**: o `AjustesDaQualidade` e a aba Ajustes ▸ Qualidade do app.
- **Chave da Letra**: o ajuste "Letra para o planejador" dos Ajustes da Qualidade.
- **Ajustes de Modelos**: a aba Ajustes ▸ Modelos do app.
- **Tela de Análise**: a aba Análise do app (`AnaliseView`), com o painel da letra.
- **Repositório de Projetos**: o `RepositorioDeProjetosEmDisco`, que guarda os projetos em `~/Library/Application Support/RemixStudio/Projetos/`.
- **Versão do Plano**: a `VersaoDoPlano`, o registro de cada plano salvo no projeto.
- **WER**: a taxa de erro de palavras, a distância de edição entre as palavras de uma transcrição e as de uma referência, dividida pelo número de palavras da referência.
- **Suíte de Avaliação da Letra**: os testes do `RemixCoreTests` que rodam o Transcritor da Letra de verdade e só rodam com uma variável de ambiente.

## Requirements

### Requirement 1: Transcrição da voz no Mac

**User Story:** Como DJ que remixa uma música cantada, quero que o app transcreva a voz separada no próprio Mac, para o planejador saber o que é cantado sem o áudio sair do computador.

#### Acceptance Criteria

1. WHEN a Etapa da Letra precisa de uma Transcrição que não está no Cache da Letra, THE Transcritor da Letra SHALL transcrever a Voz Separada com o `SpeechTranscriber` do macOS no idioma escolhido.
2. THE Transcritor da Letra SHALL devolver, para cada palavra reconhecida, o texto, o início e o fim em segundos da música original e a confiança de 0 a 1 quando o `SpeechTranscriber` a informa.
3. THE Transcritor da Letra SHALL transcrever sem enviar áudio nem texto pela rede.
4. IF o `SpeechTranscriber` não está disponível neste Mac, THEN THE Pipeline SHALL seguir o job sem Transcrição e registrar o motivo no log do job.
5. IF o Modelo de Fala do idioma escolhido não está instalado, THEN THE Pipeline SHALL seguir o job sem Transcrição e registrar no log que o idioma se instala em Ajustes ▸ Modelos.
6. IF a transcrição falha por um erro que não é cancelamento, THEN THE Pipeline SHALL seguir o job sem Transcrição e registrar o erro no log do job.
7. WHEN o job é cancelado durante a transcrição, THE Transcritor da Letra SHALL interromper a análise de fala em andamento.
8. WHEN o job é cancelado durante a transcrição, THE Pipeline SHALL propagar o cancelamento sem gravar Transcrição parcial no Cache da Letra.
9. IF nenhuma Seção da Original tem fração de voz de pelo menos 0,1, THEN THE Pipeline SHALL pular a transcrição e registrar no log que a original não tem voz para transcrever.

### Requirement 2: Cache da transcrição

**User Story:** Como DJ, quero que a transcrição de uma música seja feita uma vez só, para os jobs seguintes não esperarem por ela de novo.

#### Acceptance Criteria

1. WHEN uma transcrição termina, THE Cache da Letra SHALL gravá-la na pasta de detalhes dos caches, com uma chave feita da assinatura da Voz Separada, do identificador do Transcritor da Letra, da versão do formato e do idioma.
2. WHEN a Etapa da Letra precisa da Transcrição de uma Voz Separada que já está no Cache da Letra com o mesmo transcritor, formato e idioma, THE Pipeline SHALL usar a Transcrição guardada sem transcrever de novo.
3. WHEN o Pipeline reaproveita uma Transcrição guardada, THE Pipeline SHALL registrar o reaproveitamento no log do job.
4. IF o arquivo da Transcrição falta ou não pode ser lido, THEN THE Cache da Letra SHALL tratá-lo como ausente.
5. THE Cache da Letra SHALL gravar cada arquivo num temporário e depois trocá-lo pelo definitivo numa operação atômica.
6. THE Cache da Letra SHALL ler de volta, de um arquivo que ele mesmo gravou, uma Transcrição igual à gravada.

### Requirement 3: Idioma da letra

**User Story:** Como DJ que toca músicas em português, inglês e espanhol, quero que o app escolha o idioma da letra sozinho e me deixe fixá-lo, para a transcrição não sair no idioma errado.

#### Acceptance Criteria

1. THE Repositório de Projetos SHALL guardar no projeto a preferência de idioma da letra, que é o Idioma Automático quando o usuário não fixou um idioma.
2. WHILE o projeto fixa um idioma, THE Escolha do Idioma SHALL usar esse idioma.
3. WHILE a preferência é o Idioma Automático e o projeto tem Letra Colada, THE Escolha do Idioma SHALL usar o idioma instalado cuja língua é a língua dominante do texto colado.
4. WHILE a preferência é o Idioma Automático, o projeto não tem Letra Colada e há um único Modelo de Fala instalado, THE Escolha do Idioma SHALL usar esse idioma sem transcrever trecho de teste.
5. WHILE a preferência é o Idioma Automático, o projeto não tem Letra Colada e há mais de um Modelo de Fala instalado, THE Escolha do Idioma SHALL transcrever o mesmo trecho de teste em até 3 idiomas instalados, na ordem de preferência de idiomas do sistema, e escolher o de maior soma das confianças das palavras.
6. WHEN dois idiomas candidatos têm a mesma pontuação, THE Escolha do Idioma SHALL escolher o que vem primeiro na ordem dos candidatos.
7. THE Escolha do Idioma SHALL usar como trecho de teste até 30 s a partir do início da Seção da Original de maior fração de voz.
8. WHEN a Escolha do Idioma decide pelo trecho de teste, THE Cache da Letra SHALL guardar a decisão com a assinatura da Voz Separada e a lista de candidatos, para o próximo job reaproveitá-la.
9. IF a língua dominante da Letra Colada não tem Modelo de Fala instalado, THEN THE Pipeline SHALL seguir com a Letra Colada sem tempos e registrar no log o idioma que falta instalar.
10. THE Alinhador da Letra SHALL registrar na Letra Alinhada o idioma usado e como ele foi escolhido: fixado no projeto, pela Letra Colada ou pelo trecho de teste.

### Requirement 4: Modelo de fala do sistema

**User Story:** Como DJ, quero instalar o modelo de fala de cada idioma quando eu decidir, para nenhum download acontecer sem eu saber.

#### Acceptance Criteria

1. THE Ajustes de Modelos SHALL listar os idiomas que o `SpeechTranscriber` aceita, com a situação de cada um: instalado, não instalado ou baixando.
2. WHEN o usuário pede para instalar um idioma, THE Ajustes de Modelos SHALL pedir uma confirmação explícita que diz o idioma e que o macOS vai baixá-lo da Apple.
3. WHEN o usuário confirma a instalação, THE Ajustes de Modelos SHALL pedir a instalação ao macOS e mostrar o progresso e a situação final.
4. IF a instalação falha, THEN THE Ajustes de Modelos SHALL mostrar o erro e manter a situação anterior do idioma.
5. THE Pipeline SHALL usar só Modelos de Fala já instalados, sem iniciar download durante um job.
6. WHILE o `SpeechTranscriber` não está disponível neste Mac, THE Ajustes de Modelos SHALL mostrar que a letra não pode ser transcrita aqui.

### Requirement 5: Letra colada pelo usuário

**User Story:** Como DJ que tem a letra oficial, quero colá-la no projeto, para o planejador ler as palavras certas, com os tempos que a transcrição achou.

#### Acceptance Criteria

1. THE Tela de Análise SHALL permitir colar, editar e remover a letra oficial da música do projeto.
2. WHEN o usuário salva a Letra Colada, THE Repositório de Projetos SHALL gravá-la na pasta do projeto numa operação atômica.
3. WHEN o usuário remove a Letra Colada, THE Repositório de Projetos SHALL apagar o arquivo dela.
4. IF a Letra Colada passa de 20.000 caracteres, THEN THE Tela de Análise SHALL recusar o texto e dizer o limite.
5. THE Leitor da Letra Colada SHALL tratar cada linha não vazia como uma Linha da Letra, com as palavras na ordem do texto.
6. THE Leitor da Letra Colada SHALL ignorar as linhas que são só marcação de seção entre colchetes, como `[Refrão]`, ou só marca de repetição, como `x2`, `2x`, `(x2)` ou `bis`.
7. WHEN há Letra Colada e Transcrição, THE Alinhador da Letra SHALL emparelhar as palavras coladas com as transcritas, nas duas ordens: a do texto colado e a do tempo.
8. WHEN uma palavra colada é emparelhada com uma palavra transcrita, THE Alinhador da Letra SHALL dar a ela o início e o fim da palavra transcrita.
9. WHEN uma palavra colada fica sem palavra transcrita emparelhada, THE Alinhador da Letra SHALL dar a ela tempos interpolados entre as vizinhas que têm tempo.
10. THE Alinhador da Letra SHALL manter cada palavra colada exatamente uma vez, na ordem do texto colado, com inícios que nunca diminuem.
11. WHEN pelo menos 4 palavras transcritas seguidas ficam sem palavra colada emparelhada, THE Alinhador da Letra SHALL mantê-las na Letra Alinhada como Linhas da Letra de origem transcrita.
12. THE Alinhador da Letra SHALL calcular a Fração Ancorada da Letra Colada.
13. IF a Fração Ancorada fica abaixo de 0,3, THEN THE Alinhador da Letra SHALL marcar o alinhamento como fraco.
14. IF há Letra Colada e nenhuma Transcrição disponível, THEN THE Alinhador da Letra SHALL montar a Letra Alinhada só com o texto das linhas, sem tempos nem seções, marcada como sem tempos.
15. WHEN o usuário salva ou remove a Letra Colada, THE Tela de Análise SHALL atualizar a letra mostrada a partir da Transcrição em cache, sem rodar um job.

### Requirement 6: Letra alinhada à grade e às seções

**User Story:** Como produtor que monta o arranjo por seções e compassos, quero cada linha da letra no compasso e na seção da original em que é cantada, para escolher fontes e cortes sem adivinhar.

#### Acceptance Criteria

1. THE Alinhador da Letra SHALL dar a cada Linha da Letra com tempo uma Posição na Grade de início e outra de fim.
2. THE Alinhador da Letra SHALL dar a cada Linha da Letra com tempo o início e o fim em segundos da original.
3. THE Alinhador da Letra SHALL quebrar as palavras transcritas em linhas a cada silêncio de pelo menos 0,45 s entre uma palavra e a seguinte.
4. WHEN uma linha transcrita passa de 8 tempos da grade, THE Alinhador da Letra SHALL dividi-la no maior silêncio interno até cada parte ter no máximo 8 tempos ou uma palavra só.
5. THE Alinhador da Letra SHALL manter as linhas da Letra Colada como o usuário as escreveu.
6. THE Alinhador da Letra SHALL atribuir cada Linha da Letra com tempo à Seção da Original que contém o ponto médio da linha.
7. WHEN o ponto médio de uma linha fica antes da primeira seção ou depois da última, THE Alinhador da Letra SHALL atribuí-la à primeira ou à última seção, nessa ordem.
8. WHEN uma Linha da Letra começa antes do início da sua seção, THE Alinhador da Letra SHALL marcá-la como Anacruse.
9. WHEN uma Linha da Letra termina depois do fim da sua seção, THE Alinhador da Letra SHALL marcar que ela termina depois da seção.
10. THE Alinhador da Letra SHALL juntar no mesmo grupo as Linhas da Letra de pelo menos 2 palavras com Similaridade de Palavras de pelo menos 0,75.
11. THE Alinhador da Letra SHALL tratar como Gancho só os grupos com pelo menos 2 linhas.
12. THE Alinhador da Letra SHALL marcar como incertas as palavras transcritas com confiança abaixo de 0,5.
13. THE Alinhador da Letra SHALL dar a cada linha transcrita a confiança média das suas palavras.
14. THE Alinhador da Letra SHALL dar a cada linha colada a fração das suas palavras que são Palavras Ancoradas.
15. THE Alinhador da Letra SHALL produzir a mesma Letra Alinhada para a mesma Transcrição, a mesma análise e a mesma Letra Colada.

### Requirement 7: Ferramenta `ler_letra`

**User Story:** Como planejador v2, quero uma ferramenta que devolva a letra por seção, com tempos e confiança, para usar o que é cantado nas escolhas criativas do arranjo.

#### Acceptance Criteria

1. WHILE o job tem Letra Alinhada, THE Ferramentas do v2 SHALL declarar a ferramenta `ler_letra`, com o argumento opcional `secoes`, uma lista restrita aos ids das Seções da Original.
2. WHILE o job não tem Letra Alinhada, THE Ferramentas do v2 SHALL declarar as mesmas ferramentas de hoje, na mesma ordem.
3. WHEN `ler_letra` é chamada sem `secoes`, THE Ferramentas do v2 SHALL devolver todas as Seções da Original, na ordem da análise.
4. WHEN `ler_letra` é chamada com `secoes`, THE Ferramentas do v2 SHALL devolver só as seções pedidas, na ordem da análise.
5. THE Ferramentas do v2 SHALL devolver em `ler_letra` a origem da letra, o transcritor, o idioma e como ele foi escolhido, o número de palavras, a confiança média ou a Fração Ancorada, os Ganchos e, por seção, as Linhas da Letra com texto, Posições na Grade, segundos, confiança ou ancoragem, palavras incertas, Gancho, Anacruse e fim depois da seção.
6. WHEN a Letra Alinhada é transcrita ou tem alinhamento fraco, THE Ferramentas do v2 SHALL incluir na resposta de `ler_letra` o aviso de que as palavras ou os tempos podem estar errados.
7. WHILE a Letra Alinhada está sem tempos, THE Ferramentas do v2 SHALL devolver em `ler_letra` as linhas só com o texto, sem seções, e dizer que não há tempos.
8. THE Ferramentas do v2 SHALL listar em `ler_letra` as Seções da Original pedidas que não têm letra.
9. IF `ler_letra` recebe um argumento fora do formato, como uma chave desconhecida, uma seção que não existe ou um tipo errado, THEN THE Ferramentas do v2 SHALL recusar a chamada com a mensagem do formato esperado, sem erro para o laço da sessão.
10. THE Ferramentas do v2 SHALL contar cada chamada de `ler_letra`, aceita ou recusada, como uma Execução de Ferramenta, sem gastar outro orçamento da sessão.
11. WHILE o bloqueio de leitura duplicada está ligado, THE Ferramentas do v2 SHALL tratar `ler_letra` como ferramenta de leitura.
12. WHEN uma chamada de `ler_letra` é aceita, THE Ferramentas do v2 SHALL anotar no registro de conteúdo carregado uma entrada do tipo letra com as seções pedidas.
13. WHILE o job tem Letra Alinhada, THE Servidor MCP Local SHALL listar `ler_letra` entre as ferramentas do Planejador Claude Code.
14. WHEN o Planejador Claude Code chama `ler_letra`, THE Servidor MCP Local SHALL devolver o mesmo texto que as Ferramentas do v2 devolvem ao Planejador Gemini v2 para os mesmos argumentos.

### Requirement 8: Letra no pedido e na instrução de sistema

**User Story:** Como planejador v2, quero ver um resumo da letra logo no pedido, para saber desde o começo onde estão o gancho e as frases fortes, sem gastar chamadas.

#### Acceptance Criteria

1. WHILE o job tem Letra Alinhada, THE Prompts do v2 SHALL incluir o Resumo da Letra no pedido de planejamento, logo depois do resumo da análise.
2. WHILE o job tem Letra Alinhada, THE Prompts do v2 SHALL incluir o Resumo da Letra no pedido de revisão, logo depois do resumo da análise.
3. THE Prompts do v2 SHALL montar o Resumo da Letra com a origem, o idioma, a confiança média ou a Fração Ancorada, a primeira linha e o número de linhas de cada seção com letra, as seções sem letra e até 3 Ganchos com o número de vezes e as seções de cada um.
4. THE Prompts do v2 SHALL limitar o Resumo da Letra a 1.500 caracteres, cortando numa quebra de linha e marcando o corte.
5. WHILE o job não tem Letra Alinhada, THE Prompts do v2 SHALL gerar os pedidos de planejamento e de revisão byte a byte iguais aos de hoje.
6. WHILE o job tem Letra Alinhada, THE Construtor de Instruções SHALL listar `ler_letra` entre as ferramentas da instrução de sistema, com o que ela devolve e o aviso de que a transcrição erra palavras.
7. WHILE o job não tem Letra Alinhada, THE Construtor de Instruções SHALL gerar a instrução de sistema byte a byte igual à de hoje.
8. THE Construtor de Instruções SHALL gerar, para as mesmas entradas, os mesmos bytes que `Prompts.sistemaV2`.

### Requirement 9: Privacidade e ajustes

**User Story:** Como DJ, quero decidir se a letra vai ao planejador na nuvem e saber para onde ela vai, para controlar o que sai do meu Mac.

#### Acceptance Criteria

1. THE Ajustes da Qualidade SHALL ter a Chave da Letra, ligada por padrão.
2. WHEN um job é criado, THE Ajustes da Qualidade SHALL copiar a Chave da Letra nas opções do job.
3. IF os ajustes gravados não têm a Chave da Letra, THEN THE Ajustes da Qualidade SHALL abri-los com a Chave da Letra ligada.
4. WHILE a Chave da Letra está desligada, THE Pipeline SHALL pular a Etapa da Letra.
5. WHILE a Chave da Letra está desligada, THE Pipeline SHALL montar as Ferramentas do v2 sem Letra Alinhada, mesmo com Letra Colada no projeto.
6. THE Ajustes da Qualidade SHALL explicar, junto da Chave da Letra, que a letra vai ao Google com o Planejador Gemini v2 ou à Anthropic com o Planejador Claude Code, junto da análise.
7. THE Ajustes da Qualidade SHALL citar a letra no aviso da primeira sessão do Planejador Claude Code.
8. THE Pipeline SHALL entregar a Letra Alinhada só aos Planejadores v2.
9. THE Pipeline SHALL entregar ao Planejador Clássico e ao Planejador por Regras as mesmas entradas de hoje.

### Requirement 10: Etapa da letra no pipeline

**User Story:** Como DJ, quero que a letra apareça sozinha quando eu analiso a música ou planejo com o v2, para não ter um passo a mais.

#### Acceptance Criteria

1. WHEN um job planeja com um Planejador v2 e a Chave da Letra está ligada, THE Pipeline SHALL rodar a Etapa da Letra antes de abrir a sessão do planejador.
2. WHEN a ação "Só analisar" roda com a Chave da Letra ligada, THE Pipeline SHALL rodar a Etapa da Letra depois da análise.
3. WHEN o job planeja com o Planejador por Regras ou com o Planejador Clássico, THE Pipeline SHALL pular a Etapa da Letra.
4. WHEN o job só renderiza um plano existente, THE Pipeline SHALL pular a Etapa da Letra.
5. WHILE a Etapa da Letra roda, THE Pipeline SHALL mostrá-la no progresso do job com o texto da etapa.
6. WHEN a Etapa da Letra termina com Letra Alinhada, THE Pipeline SHALL registrar no log do job a origem, o idioma e como ele foi escolhido, o número de palavras, de linhas e de Ganchos e a confiança média ou a Fração Ancorada, sem o texto da letra.
7. THE Pipeline SHALL devolver a Letra Alinhada no resultado do job.
8. WHEN o Pipeline salva uma Versão do Plano de uma sessão do Planejador v2, THE Pipeline SHALL registrar na Versão do Plano a origem, o idioma, o transcritor, o número de palavras e o SHA-256 do texto da letra usada, ou que não houve letra.

### Requirement 11: Letra na Tela de Análise

**User Story:** Como DJ, quero ver a letra que o planejador recebe, por seção, para conferir a transcrição e corrigi-la colando a letra oficial.

#### Acceptance Criteria

1. WHILE o projeto tem Letra Alinhada com tempos, THE Tela de Análise SHALL mostrar a letra por Seção da Original, na ordem da análise, com a Posição na Grade de início de cada linha.
2. WHILE o projeto tem Letra Alinhada sem tempos, THE Tela de Análise SHALL mostrar as linhas na ordem do texto colado, sem seções.
3. THE Tela de Análise SHALL destacar os Ganchos e as palavras incertas.
4. THE Tela de Análise SHALL mostrar a origem da letra, o idioma e como ele foi escolhido.
5. THE Tela de Análise SHALL permitir escolher o idioma da letra do projeto entre o Idioma Automático e os idiomas que o `SpeechTranscriber` aceita.
6. WHEN o usuário abre um projeto, THE Tela de Análise SHALL mostrar a Letra Alinhada montada da Transcrição em cache, sem transcrever.
7. WHILE a Chave da Letra está desligada, THE Tela de Análise SHALL dizer que a letra está desligada em Ajustes ▸ Qualidade.
8. WHILE a Chave da Letra está ligada e o projeto não tem Letra Alinhada, THE Tela de Análise SHALL dizer como obtê-la: rodar "Só analisar" ou um Planejador v2, ou instalar o idioma em Ajustes ▸ Modelos.

### Requirement 12: Avaliação da transcrição

**User Story:** Como mantenedor, quero medir quanto o transcritor da Apple erra nas minhas músicas de referência, para decidir com números se ele basta ou se vale trazer outro motor.

#### Acceptance Criteria

1. WHERE a variável `REMIX_TESTE_FALA=1` está definida, THE Suíte de Avaliação da Letra SHALL transcrever, no processo de teste, uma fala sintetizada com frase conhecida e conferir que a WER fica em no máximo 0,5.
2. WHERE a variável `REMIX_TESTE_LETRA=1` está definida e uma referência local tem `letra.txt` ao lado de `vocals.wav`, THE Suíte de Avaliação da Letra SHALL calcular e imprimir, para essa música, a WER da transcrição, a Fração Ancorada do alinhamento com `letra.txt` e o tempo da transcrição.
3. THE Suíte de Avaliação da Letra SHALL calcular a WER sobre o texto depois da Normalização da Letra.
4. WHERE as variáveis `REMIX_TESTE_FALA` e `REMIX_TESTE_LETRA` não estão definidas, THE Suíte de Avaliação da Letra SHALL pular os testes que dependem delas.
