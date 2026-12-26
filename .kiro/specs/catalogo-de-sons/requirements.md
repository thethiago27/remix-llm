# Requirements Document

## Introduction

O diff não commitado do RemixStudio traz um Banco de Timbres Híbrido. O motor pede notas a um `AVAudioUnitSampler` carregado com instrumentos do Logic Pro ou de um banco General MIDI, os samples da bateria trocam por kits do Logic, e dois Apple Loops escolhidos por heurística (um rítmico e um harmônico) tocam no remix. Tudo isso acontece depois do planejamento, e o LLM não participa: ele não sabe que sons existem, não escolhe nenhum e não vê o que foi escolhido.

Os problemas que isso causa, vistos no código:

- O loop rítmico toca em toda seção com kick, clap ou hat, e o harmônico em toda seção com kick e sem `harmonia_original`, sempre com o mesmo ganho. O harmônico é transposto só pela tônica do tom, sem olhar os acordes de cada compasso.
- Quando a prévia ou o verificador mostram choque harmônico ou grave somado, o modelo não tem como achar a causa nem tirá-la: o loop não está no plano.
- O plano gravado não diz que loop nem que timbre tocou. O mesmo plano soa diferente quando a biblioteca muda, e a sessão A/B pode comparar sons diferentes sem saber.
- O mapeamento de instrumento para som está espalhado em três tabelas de palavras-chave (`IndiceLogicPro`, `BancoLivre`, `IndiceAppleLoops`), e a varredura dos Apple Loops relê os cabeçalhos a cada job, com o cache invalidado só pela data da pasta raiz.

Esta feature troca esse comportamento escondido por um Catálogo de Sons que o LLM consulta e cita. Cada som ganha um ID estável e legível. Uma ferramenta de busca devolve os candidatos já com o esticamento, a transposição e a compatibilidade harmônica com as seções. O plano cita os loops de cada seção e, se quiser, o timbre de cada instrumento. Uma trava gravada com a versão do plano diz exatamente que arquivos tocaram. O motor toca só o que o plano cita.

Escolhas confirmadas pelo usuário:

- Sons explícitos no plano. O render só toca os loops que o plano cita, e a injeção automática sai. O Planejador por Regras escolhe loops pelo mesmo ranking que o LLM vê.
- Compatibilidade harmônica por croma, seção a seção, e não só por tom e modo.
- O LLM pode escolher o timbre do sampler de cada instrumento, do baixo e da bateria (campo `timbres`). Sem escolha, a resolução fica automática e visível ao LLM.
- Pastas de loops do usuário (WAV, AIFF e CAF fora do Logic) entram no catálogo.

O que a arquitetura segue, da pesquisa feita para esta spec:

- Ferramentas para agentes ([Anthropic, Writing effective tools for agents](https://www.anthropic.com/research/writing-tools-for-agents)): poucas ferramentas consolidadas, busca no lugar de listagem, identificadores com significado no lugar de UUIDs, formato de resposta conciso ou detalhado, limites com padrão sensato e mensagens de erro que dizem como corrigir.
- Engenharia de contexto ([Anthropic, Effective context engineering for AI agents](https://www.anthropic.com/research/effective-context-engineering-for-ai-agents)): um mapa curto no contexto e o detalhe carregado sob demanda por identificadores leves.
- Loop Copilot ([Zhang et al., 2023](https://arxiv.org/abs/2310.12404)): uma tabela global com os atributos musicais, que todos os componentes leem, mantém a coerência entre as rodadas de edição.
- AutoMashUpper ([Davies et al., 2014](https://staff.aist.go.jp/m.goto/PAPER/IEEETASLP201412davies.pdf)): a compatibilidade harmônica entre trechos é medida pelo croma sincronizado com a batida, testando as transposições permitidas.
- Licença do conteúdo do Logic Pro ([Apple, conteúdo sem royalties](https://support.apple.com/en-lamr/101908)): os sons podem ser usados nas composições do usuário, mas loops e samples não podem ser distribuídos isoladamente nem reempacotados como biblioteca.

Convenções deste documento, as mesmas das specs `app-nativo-macos` e `letra-da-musica`:

- Prosa em pt-BR. Identificadores, chaves JSON, nomes de arquivos e as palavras-chave EARS (WHEN, WHILE, IF/THEN, WHERE, THE, SHALL) ficam como estão.
- Os números (0,8 a 1,25 de esticamento, 0,5 e 0,7 de compatibilidade, 12 buscas, 1.200 caracteres, 96 caracteres de ID, os pontos das tags) são valores iniciais, a calibrar com a Suíte de Avaliação dos Sons.
- A ABI 8 e a ABI 9 do motor só existem no diff não commitado. A ABI 9 é redefinida aqui, sem camada de compatibilidade com o rascunho.

## Glossary

- **Pipeline**: o orquestrador `Pipeline` de `RemixCore/State`, que roda separação, análise, planejamento, verificação e render de um job.
- **Motor**: a biblioteca C++20 `RemixMotor`, chamada pela ABI C de `remix_motor.h`.
- **Flag dos Sons**: a flag do Motor `F-SONS-DO-CATALOGO`, que liga o Catálogo de Sons no job e os campos `loops` e `timbres` do plano.
- **Fonte de Sons**: uma origem de arquivos de som, lida só para leitura: Fonte Apple Loops, Fonte Instrumentos do Logic, Fonte Banco Livre ou Fonte Pasta do Usuário.
- **Fonte Apple Loops**: os Apple Loops `.caf` de `~/Music/Logic Pro Library.bundle/Apple Loops`, de `/Library/Audio/Apple Loops` e da pasta Apple Loops da biblioteca customizada do Logic.
- **Fonte Instrumentos do Logic**: os instrumentos Sampler `.exs` e as pastas de kits de bateria da biblioteca do Logic Pro detectada.
- **Fonte Banco Livre**: os SoundBanks `.sf2` e `.dls` e os kits `.wav` livres da pasta `~/Library/Application Support/RemixStudio/Timbres`, de `~/Library/Audio/Sounds/Banks` e de `/Library/Audio/Sounds/Banks`, mais o `gs_instruments.dls` do macOS.
- **Fonte Pasta do Usuário**: os arquivos `.wav`, `.aif`, `.aiff` e `.caf` de uma pasta que o usuário adicionou em Ajustes de Timbres, com as subpastas.
- **Recurso de Som**: um item do Catálogo de Sons: um loop de áudio, um instrumento de sampler, um programa de SoundBank ou um kit de bateria, com tipo, Fonte de Sons, nome, caminho relativo à raiz da fonte e atributos musicais.
- **ID do Recurso**: o identificador de um Recurso de Som, no formato `<tipo>:<fonte>/<caminho>`, com tipo `loop`, `inst`, `gm` ou `kit`.
- **Catálogo de Sons**: o componente que reúne as Fontes de Sons, forma os IDs do Recurso, calcula os Perfis Harmônicos e entrega o Retrato do Catálogo.
- **Indexador do Catálogo**: a parte do Catálogo de Sons que varre as Fontes de Sons e grava o Índice do Catálogo.
- **Índice do Catálogo**: o banco SQLite com os Recursos de Som, a assinatura de cada arquivo, os Perfis Harmônicos e a versão do formato do índice.
- **Retrato do Catálogo**: a cópia em memória, imutável durante um job, dos Recursos de Som das fontes ligadas, com uma assinatura.
- **Sessão de Sons do Job**: o objeto de um job que guarda o Retrato do Catálogo, monta a Trava de Sons de cada plano e entrega ao Motor os loops e o sintetizador externo.
- **Papel do Loop**: a função de um loop no remix: `percussao`, `bateria`, `baixo`, `harmonico` ou `textura`.
- **Esticamento**: a razão entre o BPM do plano e o BPM original de um loop.
- **Tom Efetivo**: o tom do plano (ou o da análise, sem ele) transposto pelo `transpor_semitons` do plano.
- **Perfil Harmônico**: o croma de 12 classes de altura de cada compasso de um loop, normalizado para somar 1.
- **Compatibilidade Harmônica**: o número de 0 a 1 que diz o quanto o Perfil Harmônico de um loop cabe nos acordes de uma seção.
- **Ranqueador de Sons**: a função determinística que filtra e ordena os Recursos de Som para uma busca, para o Resumo do Catálogo, para o Planejador por Regras e para a resolução automática de timbres.
- **Ferramentas do v2**: as `FerramentasV2`, que declaram e executam as ferramentas dos planejadores v2.
- **Planejador v2**: o `PlanejadorGeminiV2`, o `PlanejadorMeta` ou o `PlanejadorClaudeCode`.
- **Servidor MCP Local**: o `ServidorMCPLocal`, que expõe as Ferramentas do v2 ao Claude Code.
- **Prompts do v2**: as funções `Prompts.planejarV2`, `Prompts.revisarV2` e `Prompts.sistemaV2` e os modelos de texto delas em `Recursos/Prompts`.
- **Construtor de Instruções**: o `ConstrutorDeInstrucoes`, que monta a instrução de sistema das sessões do Planejador v2.
- **Resumo do Catálogo**: o bloco de texto curto sobre o Retrato do Catálogo que entra no pedido de uma sessão do Planejador v2.
- **Ficha de Sons**: o resumo dos sons resolvidos de um plano, por seção e por instrumento, que `registrar_plano` devolve e a revisão recebe.
- **Trava de Sons**: o registro, gravado com a Versão do Plano e com o render, de cada arquivo de som usado, com caminho relativo, tamanho, SHA-256 e os parâmetros aplicados.
- **Validador do Plano**: a função `validarPlano` e os validadores dos campos do formato 2.
- **Lint Musical**: a função `lintMusical` e as regras dela, cada uma ligada a uma skill.
- **Catálogo de Skills**: o `CatalogoDeSkills`, com as skills de `Recursos/Skills`.
- **Reparos**: as funções de reparo do laço de verificação (`Reparos.swift`), que editam o plano a partir dos portões do Verificador.
- **Verificador**: o `Verificador`, que julga os portões a partir das métricas v2 de um render.
- **Renderizador de Sampler**: o `RenderizadorSamplerOffline`, que toca notas no `AVAudioUnitSampler` em modo offline.
- **Modo de Timbres**: a escolha de Ajustes de Timbres entre Automático, Banco Livre e Síntese Clássica.
- **Ajustes de Timbres**: a aba Ajustes ▸ Timbres do app e a `PreferenciaDeTimbres` gravada em `AjustesDaQualidade`.
- **Planejador por Regras**: o `PlanejadorPorRegras`.
- **Repositório de Projetos**: o `RepositorioDeProjetosEmDisco`.
- **Versão do Plano**: a `VersaoDoPlano`, o registro de cada plano salvo no projeto.
- **Sessão A/B**: a sessão de comparação cega de duas versões do plano (`SessaoAB` e `PreparoAB`).
- **Tela de Diagnóstico**: a aba Diagnóstico do app (`DiagnosticoView`).
- **Seção da Original**: uma seção da análise da música original, com id `S1`, `S2`...
- **Suíte de Avaliação dos Sons**: os testes do `RemixCoreTests` que rodam um Planejador v2 de verdade com as ferramentas de som e só rodam com uma variável de ambiente.

## Requirements

### Requirement 1: Catálogo de Sons e IDs estáveis

**User Story:** Como planejador LLM, quero que cada som disponível tenha um ID curto, legível e estável, para citá-lo no plano sem inventar caminhos e reencontrar o mesmo som em qualquer rodada.

#### Acceptance Criteria

1. THE Catálogo de Sons SHALL representar cada loop, instrumento de sampler, programa de SoundBank e kit de bateria das Fontes de Sons como um Recurso de Som com tipo, Fonte de Sons, nome, caminho relativo à raiz da fonte e atributos musicais.
2. THE Catálogo de Sons SHALL formar o ID do Recurso como `<tipo>:<fonte>/<caminho>`, com o caminho relativo sem extensão, tudo em minúsculas, sem acentos, só com letras, dígitos, hífen e barra.
3. THE Catálogo de Sons SHALL usar como fonte do ID `apple` para a Fonte Apple Loops, `logic` para a Fonte Instrumentos do Logic, `livre` para os arquivos da Fonte Banco Livre, `gm-macos` para o `gs_instruments.dls` e `usuario-<nome da pasta>-<4 dígitos hexadecimais do SHA-256 do caminho da pasta>` para cada pasta da Fonte Pasta do Usuário.
4. THE Catálogo de Sons SHALL dar o mesmo ID do Recurso ao mesmo arquivo em toda indexação, enquanto o caminho relativo dele e os nomes dos arquivos da mesma pasta não mudarem.
5. IF dois arquivos da mesma pasta produzem o mesmo ID do Recurso, THEN THE Catálogo de Sons SHALL acrescentar a extensão do arquivo ao fim do ID de cada um.
6. IF o ID do Recurso passaria de 96 caracteres, THEN THE Catálogo de Sons SHALL cortar o caminho e acrescentar um hífen e os 6 primeiros dígitos hexadecimais do SHA-256 do caminho relativo completo, sem passar de 96 caracteres.
7. IF o mesmo caminho relativo de Apple Loop existe em mais de uma raiz da Fonte Apple Loops, THEN THE Catálogo de Sons SHALL manter só o Recurso de Som da raiz de maior prioridade: a biblioteca customizada, depois `~/Music/Logic Pro Library.bundle`, depois `/Library/Audio/Apple Loops`.

### Requirement 2: Fontes de Sons

**User Story:** Como DJ, quero escolher de onde vêm os sons que o planejador pode usar, para controlar o que entra nos meus remixes.

#### Acceptance Criteria

1. THE Fonte Apple Loops SHALL indexar os arquivos `.caf` das raízes da Fonte Apple Loops, com as subpastas.
2. THE Fonte Instrumentos do Logic SHALL indexar os instrumentos `.exs` de `Plug-In Settings/Sampler` e as pastas de kits de bateria de `Samples` da biblioteca do Logic Pro detectada.
3. THE Fonte Banco Livre SHALL indexar cada programa General MIDI mapeado dos SoundBanks e cada kit `.wav` da pasta do Banco Livre.
4. THE Fonte Pasta do Usuário SHALL indexar os arquivos `.wav`, `.aif`, `.aiff` e `.caf` de cada pasta que o usuário adicionou em Ajustes de Timbres, com as subpastas.
5. WHERE uma Fonte de Sons está desligada em Ajustes de Timbres, THE Catálogo de Sons SHALL deixar os Recursos de Som dessa fonte fora do Retrato do Catálogo.
6. WHILE o Modo de Timbres é Banco Livre, THE Catálogo de Sons SHALL deixar fora do Retrato do Catálogo os instrumentos e os kits da Fonte Instrumentos do Logic.
7. WHILE o Modo de Timbres é Síntese Clássica, THE Catálogo de Sons SHALL deixar fora do Retrato do Catálogo todos os Recursos de Som dos tipos `inst`, `gm` e `kit`.
8. THE Catálogo de Sons SHALL abrir os arquivos das Fontes de Sons só para leitura, sem copiar, mover, alterar ou apagar nenhum deles.

### Requirement 3: Índice persistido e incremental

**User Story:** Como DJ com uma biblioteca grande, quero que o catálogo seja indexado uma vez e atualizado só no que mudou, para os jobs não esperarem pela varredura.

#### Acceptance Criteria

1. THE Indexador do Catálogo SHALL gravar os Recursos de Som no Índice do Catálogo, com a versão do formato do índice, na pasta `catalogo-de-sons` dos caches do app.
2. WHEN a versão do formato gravada no Índice do Catálogo difere da versão do Indexador do Catálogo, THE Indexador do Catálogo SHALL refazer o índice inteiro.
3. WHEN o Indexador do Catálogo varre uma Fonte de Sons, THE Indexador do Catálogo SHALL reler só os arquivos novos e os arquivos cujo tamanho ou data de modificação mudou desde a varredura anterior.
4. WHEN um arquivo indexado deixa de existir, THE Indexador do Catálogo SHALL remover do Índice do Catálogo o Recurso de Som dele.
5. IF um arquivo não pode ser lido ou tem cabeçalho inválido, THEN THE Indexador do Catálogo SHALL pular o arquivo, contá-lo como ignorado e seguir a varredura.
6. THE Indexador do Catálogo SHALL confirmar cada varredura numa única transação do Índice do Catálogo.
7. THE Indexador do Catálogo SHALL ler dos arquivos de som, durante a varredura, só os metadados do cabeçalho, sem decodificar o áudio.
8. WHEN o app abre, THE Indexador do Catálogo SHALL atualizar o Índice do Catálogo em segundo plano, sem bloquear a interface.
9. WHEN um job com a Flag dos Sons precisa do Retrato do Catálogo e o Índice do Catálogo ainda não existe, THE Pipeline SHALL indexar as fontes ligadas antes de seguir e mostrar a etapa no progresso do job.
10. WHEN o job é cancelado durante uma indexação, THE Indexador do Catálogo SHALL interromper a varredura sem confirmar a transação dela.

### Requirement 4: Metadados dos loops

**User Story:** Como planejador LLM, quero saber o BPM, o tom, o tamanho, a categoria e o caráter de cada loop, para escolher sons que cabem na música.

#### Acceptance Criteria

1. THE Fonte Apple Loops SHALL ler do chunk de metadados do Apple Loop a categoria, a subcategoria, o gênero, o número de tempos, a fórmula de compasso, a tônica, o modo e a lista de descritores.
2. THE Catálogo de Sons SHALL calcular o BPM original de um loop com número de tempos conhecido como o número de tempos vezes 60, dividido pela duração em segundos dos quadros válidos.
3. WHEN um arquivo da Fonte Pasta do Usuário tem o chunk de metadados do Apple Loop, THE Fonte Pasta do Usuário SHALL ler os metadados como a Fonte Apple Loops.
4. WHEN um arquivo da Fonte Pasta do Usuário sem metadados de Apple Loop tem no nome um número de 60 a 200 separado por espaço, hífen, sublinhado ou ponto, seguido ou não de "bpm", THE Fonte Pasta do Usuário SHALL usar esse número como BPM original se ele der 4, 8, 16 ou 32 tempos na duração do arquivo, com tolerância de 2%.
5. WHEN o nome de um arquivo da Fonte Pasta do Usuário traz um tom como `Am`, `C#min`, `F maj` ou `Ebm`, THE Fonte Pasta do Usuário SHALL usar a tônica e o modo do nome.
6. WHEN um arquivo da Fonte Pasta do Usuário não tem BPM nos metadados nem no nome, THE Fonte Pasta do Usuário SHALL inferir o BPM pela duração, escolhendo entre 4, 8, 16 e 32 tempos a contagem que dá BPM entre 70 e 180 mais perto de 120, e no empate a de menos tempos.
7. IF nenhuma contagem de 4, 8, 16 ou 32 tempos dá BPM entre 70 e 180, THEN THE Catálogo de Sons SHALL marcar o loop como sem BPM.
8. THE Catálogo de Sons SHALL atribuir a cada loop um Papel do Loop padrão e a lista de papéis permitidos, pela categoria, pela subcategoria e pelos descritores.
9. THE Catálogo de Sons SHALL deixar fora do Retrato do Catálogo os loops da categoria Vocals, os loops fora do compasso 4/4, os loops sem BPM e os loops cujo número de tempos não é 4, 8, 16 ou 32.

### Requirement 5: Retrato do Catálogo por job

**User Story:** Como planejador LLM, quero que o catálogo não mude no meio de uma sessão, para que o mesmo ID dê sempre a mesma resposta e o plano validado seja o renderizado.

#### Acceptance Criteria

1. WHEN um job com a Flag dos Sons começa a planejar ou a renderizar, THE Sessão de Sons do Job SHALL carregar o Retrato do Catálogo a partir do último estado confirmado do Índice do Catálogo.
2. WHILE um job roda, THE Sessão de Sons do Job SHALL usar o mesmo Retrato do Catálogo em `buscar_sons`, no Resumo do Catálogo, no Validador do Plano, no Lint Musical, nas prévias, nas verificações, nas revisões e no render final.
3. THE Catálogo de Sons SHALL dar ao Retrato do Catálogo uma assinatura: o SHA-256 da lista, ordenada por ID do Recurso, de cada ID com o tamanho e a data de modificação do arquivo.
4. WHEN o Retrato do Catálogo é carregado, THE Pipeline SHALL registrar no log do job a assinatura do Retrato e a contagem de Recursos de Som por Fonte de Sons e por tipo.
5. IF o Índice do Catálogo não pode ser lido, THEN THE Pipeline SHALL seguir o job com um Retrato do Catálogo vazio e registrar o motivo no log do job.

### Requirement 6: Perfil Harmônico e compatibilidade por seção

**User Story:** Como planejador LLM, quero saber o quanto um loop tonal combina com os acordes de cada seção, para não pôr um loop que briga com a harmonia da música.

#### Acceptance Criteria

1. WHEN o Ranqueador de Sons, o Lint Musical ou a Ficha de Sons precisam da Compatibilidade Harmônica de um loop de papel `baixo`, `harmonico` ou `textura`, THE Catálogo de Sons SHALL calcular o Perfil Harmônico do loop, se ele ainda não está no Índice do Catálogo.
2. THE Catálogo de Sons SHALL guardar o Perfil Harmônico no Índice do Catálogo com a assinatura do arquivo e a versão do algoritmo, e reaproveitá-lo enquanto as duas não mudam.
3. THE Catálogo de Sons SHALL calcular a Compatibilidade Harmônica de um loop numa seção como a média, nos compassos da seção que têm acorde, da fração do Perfil Harmônico nas notas do acorde menos a fração nas notas meio tom acima de uma nota do acorde que não estão no acorde, com cada compasso limitado a 0 a 1.
4. THE Catálogo de Sons SHALL alinhar o compasso k da seção ao compasso k módulo o número de compassos do loop.
5. THE Catálogo de Sons SHALL usar os acordes por compasso da análise da Seção da Original, transpostos pelo `transpor_semitons` do plano.
6. WHERE a flag F-HARMONIA-VITERBI está ligada e os detalhes da análise têm a harmonia de Viterbi, THE Catálogo de Sons SHALL usar os acordes de Viterbi no lugar dos acordes da análise.
7. THE Catálogo de Sons SHALL escolher, para um loop de papel `baixo`, `harmonico` ou `textura`, a transposição entre -4 e +4 semitons que dá a maior Compatibilidade Harmônica média nas seções consideradas, com desempate pela menor transposição em valor absoluto e, depois, pela negativa.
8. THE Catálogo de Sons SHALL usar transposição 0 nos loops de papel `percussao` e `bateria`.
9. IF a seção não tem compasso com acorde, THEN THE Catálogo de Sons SHALL usar como Compatibilidade Harmônica a correlação de Pearson entre o croma médio do loop e o perfil de Krumhansl do Tom Efetivo, levada a 0 a 1 por (r + 1) / 2.
10. WHEN um loop da Fonte Pasta do Usuário não tem tom nos metadados nem no nome, THE Catálogo de Sons SHALL estimar a tônica e o modo pelo perfil de Krumhansl de maior correlação com o croma médio do loop.
11. IF o loop não pode ser decodificado, THEN THE Catálogo de Sons SHALL marcar a Compatibilidade Harmônica do loop como indisponível.

### Requirement 7: Ranqueador de Sons

**User Story:** Como DJ, quero que o mesmo pedido de busca dê sempre a mesma lista, na mesma ordem, para que o LLM, o Planejador por Regras e a resolução automática escolham do mesmo jeito.

#### Acceptance Criteria

1. THE Ranqueador de Sons SHALL devolver só os Recursos de Som do Retrato do Catálogo que passam em todos os filtros pedidos de tipo, papel e instrumento. As tags e os termos da consulta não são filtros (Requisito 21).
2. THE Ranqueador de Sons SHALL devolver só loops com Esticamento de 0,8 a 1,25 para o BPM alvo.
3. THE Ranqueador de Sons SHALL pontuar cada loop pela Compatibilidade Harmônica média nas seções consideradas, pela distância do Esticamento até 1, pelas tags pedidas que casam com as tags do recurso, pelos termos da consulta encontrados no nome, no pacote, na categoria, na subcategoria, no gênero e nos descritores, e, quando a busca não pede tags, pela coincidência do gênero com o kit do plano.
4. THE Ranqueador de Sons SHALL ordenar os resultados pela pontuação decrescente e, no empate, pelo ID do Recurso em ordem crescente.
5. THE Ranqueador de Sons SHALL pôr os loops com Compatibilidade Harmônica indisponível depois dos que a têm, quando a busca considera seções.
6. THE Ranqueador de Sons SHALL produzir o mesmo resultado para o mesmo Retrato do Catálogo, a mesma análise e os mesmos argumentos.
7. THE Ranqueador de Sons SHALL ordenar os candidatos de timbre de um instrumento, de um timbre do baixo ou da bateria com os da Fonte Instrumentos do Logic antes dos da Fonte Banco Livre.

### Requirement 8: Ferramenta `buscar_sons`

**User Story:** Como planejador LLM, quero uma única ferramenta que busca sons com filtros e já diz o esticamento, a transposição e a compatibilidade com as seções, para decidir sem ler a biblioteca inteira.

#### Acceptance Criteria

1. WHERE a Flag dos Sons está ligada e o Retrato do Catálogo tem pelo menos um Recurso de Som, THE Ferramentas do v2 SHALL declarar a ferramenta `buscar_sons`.
2. WHERE a Flag dos Sons está desligada ou o Retrato do Catálogo está vazio, THE Ferramentas do v2 SHALL declarar as mesmas ferramentas, com os mesmos bytes, de antes desta feature.
3. THE Ferramentas do v2 SHALL aceitar em `buscar_sons` os argumentos `tipo` (`loop`, `instrumento` ou `kit`, padrão `loop`), `papel`, `instrumento`, `tags` (Requisito 21.1), `consulta` (até 120 caracteres), `secoes` (ids de Seções da Original), `bpm_alvo`, `ids` (até 8 IDs do Recurso), `limite` (1 a 12, padrão 5) e `formato` (`conciso` ou `detalhado`, padrão `conciso`).
4. IF um argumento de `buscar_sons` está fora do formato, THEN THE Ferramentas do v2 SHALL recusar a chamada com a mensagem do formato esperado, sem executar a busca.
5. WHEN `bpm_alvo` falta, THE Ferramentas do v2 SHALL usar o BPM do último plano registrado na sessão ou, sem plano registrado, o BPM da original.
6. THE Ferramentas do v2 SHALL dizer na resposta de `buscar_sons` o BPM alvo usado e de onde ele veio.
7. THE Ferramentas do v2 SHALL responder `buscar_sons` com o total de resultados e, para cada resultado, o ID do Recurso, o nome, o papel padrão, o BPM original, o Esticamento, os compassos, a transposição escolhida, a Compatibilidade Harmônica por seção pedida e as tags do recurso (Requisito 21.6).
8. WHERE `formato` é `detalhado`, THE Ferramentas do v2 SHALL acrescentar a cada resultado o pacote, a categoria, a subcategoria, o gênero, os descritores, o tom original, a Fonte de Sons e os papéis permitidos.
9. WHEN `ids` vem na chamada, THE Ferramentas do v2 SHALL devolver esses Recursos de Som no formato detalhado, na ordem pedida, sem aplicar os outros filtros.
10. IF um ID pedido em `ids` não está no Retrato do Catálogo, THEN THE Ferramentas do v2 SHALL dizer na resposta que o ID não existe e sugerir até 3 IDs do Recurso do mesmo tipo com o nome mais parecido.
11. IF a busca não acha nenhum resultado, THEN THE Ferramentas do v2 SHALL dizer na resposta qual filtro, tirado sozinho, devolveria mais resultados e quantos seriam.
12. THE Ferramentas do v2 SHALL contar cada chamada de `buscar_sons` no orçamento de buscas de sons da sessão, com padrão de 12 buscas.
13. IF o orçamento de buscas de sons da sessão acabou, THEN THE Ferramentas do v2 SHALL recusar a chamada de `buscar_sons` com o motivo.
14. THE Ferramentas do v2 SHALL responder `buscar_sons` sem caminho de arquivo, sem áudio e sem bytes de arquivo de som.
15. THE Servidor MCP Local SHALL expor `buscar_sons` ao Planejador Claude Code com a mesma declaração e a mesma resposta das outras sessões do Planejador v2.

### Requirement 9: Resumo do Catálogo e instruções

**User Story:** Como planejador LLM, quero um mapa curto do catálogo já no pedido, para saber se vale buscar e o que buscar.

#### Acceptance Criteria

1. WHERE a Flag dos Sons está ligada e o Retrato do Catálogo não está vazio, THE Prompts do v2 SHALL incluir o Resumo do Catálogo no pedido de planejamento e no pedido de revisão.
2. THE Resumo do Catálogo SHALL trazer a contagem de loops por Papel do Loop com Esticamento de 0,8 a 1,25 para o BPM da original, o timbre automático de cada instrumento, de cada timbre do baixo e da bateria, e a contagem de Recursos de Som de cada Fonte de Sons.
3. THE Resumo do Catálogo SHALL ter no máximo 1.200 caracteres.
4. WHERE a Flag dos Sons está ligada e o Retrato do Catálogo não está vazio, THE Construtor de Instruções SHALL descrever na instrução de sistema a ferramenta `buscar_sons`, o orçamento de buscas de sons e os campos `loops` e `timbres` do plano.
5. WHERE a Flag dos Sons está desligada, THE Prompts do v2 SHALL produzir os mesmos bytes de antes desta feature.
6. WHERE a Flag dos Sons está desligada, THE Construtor de Instruções SHALL produzir os mesmos bytes de antes desta feature.

### Requirement 10: Sons no plano

**User Story:** Como planejador LLM, quero citar no plano os loops de cada seção e, se quiser, o timbre de cada instrumento, para que o remix toque exatamente o que eu escolhi.

#### Acceptance Criteria

1. THE Validador do Plano SHALL aceitar no campo `secoes[].loops` uma lista de até 6 itens `{id, volume?, papel?, entra?, sai?}`, com `volume` de 0,2 a 1,5 (padrão 1,0), `papel` opcional (padrão: o papel padrão do loop) e `entra` e `sai`, o primeiro e o último compasso da seção em que o loop toca, a partir de 1 (padrão: a seção inteira). _(Até 2026-12-26 eram 3 itens, sem `entra` e `sai`; ver `editor-de-remix`, Requisito 18.)_
2. THE Validador do Plano SHALL aceitar no campo da raiz `timbres` as chaves opcionais `sintes` (instrumento para ID `inst` ou `gm`, ou `"sintese"`), `baixo` (timbre do baixo para ID `inst` ou `gm`, ou `"sintese"`) e `bateria` (ID `kit` ou `"sintese"`).
3. WHERE a Flag dos Sons está ligada, THE Ferramentas do v2 SHALL incluir `loops` e `timbres` no schema de `obter_schema_plano`, com a descrição de cada chave e, para cada chave de `timbres`, até 5 IDs candidatos do Ranqueador de Sons.
4. WHERE a Flag dos Sons está ligada, IF um ID citado em `loops` ou `timbres` não está no Retrato do Catálogo, THEN THE Validador do Plano SHALL devolver um erro com o caminho do campo, o ID e até 3 IDs do Recurso do mesmo tipo com o nome mais parecido.
5. WHERE a Flag dos Sons está ligada, IF um ID citado é de um tipo que o campo não aceita, THEN THE Validador do Plano SHALL devolver um erro com os tipos aceitos.
6. WHERE a Flag dos Sons está ligada, IF o Esticamento de um loop citado para o BPM do plano fica fora de 0,8 a 1,25, THEN THE Validador do Plano SHALL devolver um erro com a faixa de BPM do plano em que o loop cabe.
7. IF uma seção cita o mesmo ID do Recurso duas vezes em `loops` com intervalos de compassos que se cruzam, THEN THE Validador do Plano SHALL devolver um erro.
8. WHERE a Flag dos Sons está ligada, IF o `papel` de um item de `loops` não está entre os papéis permitidos do loop, THEN THE Validador do Plano SHALL devolver um erro com os papéis permitidos.
9. WHERE a Flag dos Sons está desligada, THE Validador do Plano SHALL conferir só o formato de `loops` e `timbres`, como faz com os outros campos do formato 2 sem a flag.

### Requirement 11: Ficha de Sons

**User Story:** Como planejador LLM, quero receber, a cada plano registrado, uma ficha com os sons resolvidos por seção, para manter a coerência entre as rodadas sem reler o catálogo.

#### Acceptance Criteria

1. WHEN `registrar_plano` aceita um plano numa sessão com a Flag dos Sons, THE Ferramentas do v2 SHALL devolver junto a Ficha de Sons do plano.
2. THE Ficha de Sons SHALL trazer, por seção, cada loop com ID do Recurso, nome, papel, volume, Esticamento, transposição e Compatibilidade Harmônica e, para cada instrumento, timbre do baixo e bateria que o plano usa, o ID do timbre resolvido e se ele veio do plano ou da resolução automática.
3. WHEN a revisão do Planejador v2 começa a partir do relatório do Verificador numa sessão com a Flag dos Sons, THE Prompts do v2 SHALL incluir no pedido de revisão a Ficha de Sons do plano atual.
4. WHEN uma prévia ou uma verificação usa um timbre diferente do que a Ficha de Sons resolveu, THE Ferramentas do v2 SHALL dizer na resposta da ferramenta qual Recurso de Som falhou e qual foi usado no lugar.
5. THE Ferramentas do v2 SHALL produzir a mesma Ficha de Sons para o mesmo plano, a mesma análise e o mesmo Retrato do Catálogo.

### Requirement 12: Lint dos sons

**User Story:** Como planejador LLM, quero que o lint aponte os problemas de uso dos loops com a skill que explica cada regra, para corrigir antes de gastar uma prévia.

#### Acceptance Criteria

1. WHERE a Flag dos Sons está ligada, THE Lint Musical SHALL apontar como forte um loop de papel `baixo`, `harmonico` ou `textura` com Compatibilidade Harmônica abaixo de 0,5 numa seção que o cita.
2. WHERE a Flag dos Sons está ligada, THE Lint Musical SHALL apontar como aviso um loop com Esticamento fora de 0,9 a 1,12.
3. WHERE a Flag dos Sons está ligada, THE Lint Musical SHALL apontar como aviso um loop de papel `harmonico` numa seção com `harmonia_original` verdadeiro.
4. WHERE a Flag dos Sons está ligada, THE Lint Musical SHALL apontar como aviso um loop de papel `bateria` numa seção que programa `kick`.
5. WHERE a Flag dos Sons está ligada, THE Lint Musical SHALL apontar como sugestão o mesmo loop citado em pelo menos 80% das seções do plano.
6. WHERE a Flag dos Sons está ligada, THE Lint Musical SHALL apontar como sugestão um timbre de `timbres.sintes` ou `timbres.baixo` cuja categoria não corresponde ao instrumento da chave.
7. THE Lint Musical SHALL ligar cada regra dos sons a uma âncora da skill `camadas-e-loops`.
8. THE Catálogo de Skills SHALL incluir a skill `camadas-e-loops`, com quando usar loops, os papéis, os volumes, o esticamento, a compatibilidade harmônica e a escolha de timbres por gênero.

### Requirement 13: Trava de Sons e reprodutibilidade

**User Story:** Como DJ, quero que cada versão do plano guarde exatamente que arquivos de som tocaram, para renderizar de novo com o mesmo som e saber quando a biblioteca mudou.

#### Acceptance Criteria

1. THE Sessão de Sons do Job SHALL montar a Trava de Sons de um plano com, para cada loop e timbre usado, o ID do Recurso, a Fonte de Sons, a raiz, o caminho relativo, o tamanho, o SHA-256 do arquivo, o BPM original, o Esticamento, a transposição e o ganho de calibração, mais a assinatura do Retrato do Catálogo.
2. WHEN o Pipeline grava uma Versão do Plano num job com a Flag dos Sons, THE Repositório de Projetos SHALL gravar a Trava de Sons com a Versão do Plano.
3. THE Sessão de Sons do Job SHALL entregar ao Motor os mesmos loops e o mesmo mapa de timbres numa prévia, numa verificação, numa revisão e no render final do mesmo plano.
4. WHEN o job renderiza uma Versão do Plano gravada com Trava de Sons, THE Sessão de Sons do Job SHALL resolver cada ID do Recurso pela Trava de Sons antes do Retrato do Catálogo.
5. WHEN o job renderiza uma Versão do Plano gravada com Trava de Sons, THE Validador do Plano SHALL aceitar os IDs da Trava de Sons mesmo fora do Retrato do Catálogo.
6. IF um loop da Trava de Sons não existe mais no caminho gravado, THEN THE Pipeline SHALL falhar o job antes do render com os IDs que faltam e a orientação de gerar um plano novo ou reinstalar o pacote.
7. IF o SHA-256 de um arquivo da Trava de Sons difere do gravado, THEN THE Pipeline SHALL seguir o render e registrar no log do job e no registro do render que o som mudou.
8. IF um timbre da Trava de Sons não existe mais, THEN THE Sessão de Sons do Job SHALL usar o próximo candidato do Ranqueador de Sons e registrar a troca no log do job.
9. WHEN o Pipeline grava um render num job com a Flag dos Sons, THE Repositório de Projetos SHALL gravar no registro do render a Trava de Sons efetiva do render.
10. IF uma Versão do Plano de uma Sessão A/B tem Trava de Sons com arquivo ausente ou SHA-256 diferente do gravado, THEN THE Sessão A/B SHALL recusar o preparo com o motivo.
11. THE Repositório de Projetos SHALL abrir as Versões do Plano e os registros de render sem Trava de Sons como antes desta feature.

### Requirement 14: Motor

**User Story:** Como desenvolvedor, quero que o motor toque cada loop só nas seções que o plano cita, no bus do papel, e que nada mude sem a flag, para manter os testes de fidelidade.

#### Acceptance Criteria

1. THE Motor SHALL declarar em `RMStemsDoRender` da ABI 9 a tabela `loops` com `num_loops`, cada item com o ID do Recurso, o áudio estéreo a 44.100 Hz selado, os compassos (1, 2, 4 ou 8), a transposição em semitons, o ganho de calibração e o papel padrão.
2. THE Motor SHALL devolver 9 em `rm_versao_abi()`.
3. THE Motor SHALL registrar a flag F-SONS-DO-CATALOGO com o campo de seção `loops` e o campo da raiz `timbres`.
4. WHILE a F-SONS-DO-CATALOGO está ligada, THE Motor SHALL tocar cada item de `secoes[].loops` só na seção que o cita, repetido a cada número de compassos do loop a partir do primeiro compasso da seção e cortado no fim dela.
5. WHILE a F-SONS-DO-CATALOGO está ligada, THE Motor SHALL esticar cada loop para a duração exata dos compassos dele na grade do remix e transpô-lo pela transposição da tabela.
6. WHILE a F-SONS-DO-CATALOGO está ligada, THE Motor SHALL somar cada loop ao bus do papel do item, com o filtro passa-altas do papel: `percussao` e `bateria` no bus da bateria, `baixo` no bus do baixo, `harmonico` e `textura` nas camadas de sinte.
7. WHILE a F-SONS-DO-CATALOGO está ligada, THE Motor SHALL multiplicar cada loop pelo ganho de calibração da tabela e pelo `volume` do item.
8. WHILE a F-SONS-DO-CATALOGO está ligada, THE Motor SHALL aplicar um fade de 5 ms só no começo do primeiro bloco do loop na seção e no corte do fim da seção.
9. IF o plano cita em `loops` um ID que não está na tabela `loops`, THEN THE Motor SHALL devolver `RM_ERRO_ENTRADA` com o caminho do campo e o ID.
10. IF a tabela `loops` tem ID repetido, áudio não selado, taxa diferente de 44.100 Hz, compassos fora de 1, 2, 4 e 8, transposição fora de -12 a 12 ou ganho não positivo, THEN THE Motor SHALL devolver `RM_ERRO_ENTRADA`.
11. WHILE a F-SONS-DO-CATALOGO está desligada, THE Motor SHALL ignorar `loops` e `timbres` com o aviso das flags.
12. WHILE a F-SONS-DO-CATALOGO está desligada, `num_loops` é 0 e `sintetizar_nota` é nulo, THE Motor SHALL produzir os mesmos bits de antes desta feature.
13. THE Motor SHALL produzir os mesmos bits para as mesmas entradas.

### Requirement 15: Timbres do sampler

**User Story:** Como planejador LLM, quero que o timbre que escolhi para cada instrumento seja o que toca, e que uma falha de carga caia para outro timbre sem derrubar o render.

#### Acceptance Criteria

1. WHILE a Flag dos Sons está ligada, THE Sessão de Sons do Job SHALL passar ao Motor o callback de síntese externa com o mapa de cada instrumento e timbre do baixo para o Recurso de Som do plano ou da resolução automática.
2. WHEN o plano não escolhe o timbre de um instrumento, de um timbre do baixo ou da bateria, THE Sessão de Sons do Job SHALL usar o primeiro candidato do Ranqueador de Sons para ele.
3. THE Renderizador de Sampler SHALL carregar cada Recurso de Som de sampler uma vez por job e reaproveitá-lo nas prévias, nas verificações, nas revisões e no render final.
4. WHEN o timbre de um instrumento é `"sintese"`, THE Renderizador de Sampler SHALL devolver falso ao Motor para as notas desse instrumento.
5. IF um Recurso de Som de sampler não carrega ou não passa na sonda de sanidade, THEN THE Renderizador de Sampler SHALL usar o próximo candidato do Ranqueador de Sons para o instrumento e anotar a troca na procedência do render.
6. THE Sessão de Sons do Job SHALL montar os samples da bateria pelo kit de `timbres.bateria` ou da resolução automática, slot a slot, com precedência em cada slot para os samples do projeto em `<projeto>/samples/{kick,clap,hat,perc}.wav`.
7. THE Renderizador de Sampler SHALL devolver cada nota com a duração pedida, sem NaN e sem infinito, multiplicada pelo ganho de calibração do recurso.

### Requirement 16: Fim da injeção automática e migração

**User Story:** Como DJ, quero que nada toque sem estar no plano e que meus ajustes antigos abram, para confiar que o que o planejador decidiu é o que ouço.

#### Acceptance Criteria

1. THE Sessão de Sons do Job SHALL entregar ao Motor só os loops citados no plano.
2. WHILE a Flag dos Sons está desligada, THE Sessão de Sons do Job SHALL entregar ao Motor só os samples do projeto, sem callback de síntese externa e sem loops.
3. THE Ajustes de Timbres SHALL ler os ajustes gravados antes desta feature, ignorando as chaves `usar_apple_loops_ritmicos` e `usar_apple_loops_melodicos`.
4. WHERE a Flag dos Sons está ligada e o Ranqueador de Sons acha loops de papel `percussao` para o BPM do plano, THE Planejador por Regras SHALL citar o primeiro deles nas seções do plano que programam `kick`.
5. WHERE a Flag dos Sons está ligada, THE Planejador por Regras SHALL citar o primeiro loop de papel `harmonico` do Ranqueador de Sons só nas seções em que a Compatibilidade Harmônica dele é de pelo menos 0,7.
6. WHERE a Flag dos Sons está desligada, THE Planejador por Regras SHALL produzir os mesmos planos de antes desta feature.

### Requirement 17: Reparo de choque com loops

**User Story:** Como DJ, quero que o laço de verificação corrija um choque harmônico causado por um loop, para não depender de outra rodada do LLM.

#### Acceptance Criteria

1. WHEN o portão V-CHOQUE reprova uma seção que cita loop de papel `baixo`, `harmonico` ou `textura`, THE Reparos SHALL tirar da seção o loop desses papéis com a menor Compatibilidade Harmônica.
2. WHEN os Reparos tiram um loop de uma seção, THE Reparos SHALL registrar o reparo com o portão e o caminho JSON da edição, como os outros reparos.
3. WHEN o portão V-CHOQUE reprova uma seção sem loop de papel `baixo`, `harmonico` ou `textura`, THE Reparos SHALL aplicar o reparo de antes desta feature.

### Requirement 18: Interface

**User Story:** Como DJ, quero ver e controlar as fontes do catálogo e saber que sons cada render usou.

#### Acceptance Criteria

1. THE Ajustes de Timbres SHALL mostrar cada Fonte de Sons com uma chave de ligar e desligar, a contagem de Recursos de Som e a data da última indexação.
2. THE Ajustes de Timbres SHALL permitir adicionar e remover pastas da Fonte Pasta do Usuário.
3. WHEN o usuário pede para reindexar em Ajustes de Timbres, THE Indexador do Catálogo SHALL varrer as Fontes de Sons ligadas.
4. WHILE o Indexador do Catálogo varre as fontes, THE Ajustes de Timbres SHALL mostrar o progresso e, no fim, o total de arquivos ignorados.
5. THE Ajustes de Timbres SHALL dizer que o Catálogo de Sons só vale nos jobs com a flag F-SONS-DO-CATALOGO ligada.
6. WHEN o render aberto tem Trava de Sons, THE Tela de Diagnóstico SHALL listar, por seção, os loops com nome, papel e Esticamento e, por instrumento, o timbre usado e a Fonte de Sons dele.

### Requirement 19: Privacidade e licença

**User Story:** Como DJ, quero que os sons da minha biblioteca fiquem no meu Mac, para respeitar a licença do Logic Pro e não mandar arquivos a terceiros.

#### Acceptance Criteria

1. THE Ferramentas do v2 SHALL enviar ao provedor do LLM só metadados dos Recursos de Som: ID do Recurso, nome, pacote, categoria, subcategoria, gênero, descritores, BPM, tom, compassos e os números calculados.
2. THE Repositório de Projetos SHALL gravar na Trava de Sons o identificador da raiz e o caminho relativo de cada arquivo, sem o caminho absoluto e sem áudio.
3. THE Pipeline SHALL gravar áudio de Recurso de Som na pasta do projeto ou numa exportação só misturado num bus do remix.

### Requirement 20: Suíte de Avaliação dos Sons

**User Story:** Como desenvolvedor, quero medir com tarefas reais se o LLM usa bem as ferramentas de som, para ajustar descrições e limites com números.

#### Acceptance Criteria

1. THE Suíte de Avaliação dos Sons SHALL rodar só com a variável de ambiente `REMIX_AVALIACAO_SONS` definida e uma chave de provedor configurada.
2. THE Suíte de Avaliação dos Sons SHALL ter pelo menos 8 tarefas de pedido realistas sobre a música de teste e um catálogo de teste, cada uma com um critério verificável no plano final.
3. WHEN a Suíte de Avaliação dos Sons termina, THE Suíte de Avaliação dos Sons SHALL imprimir, por tarefa, o sucesso, as chamadas de ferramenta, as chamadas de `buscar_sons`, os IDs inválidos citados, as recusas, os tokens e o choque máximo da verificação.

### Requirement 21: Tags livres

Emenda de 2026-12-20 (`docs/superpowers/specs/2026-12-20-tags-livres-nos-sons-design.md`). Nas sessões gravadas, 7 de 18 buscas voltaram vazias, todas com `consulta`, e os descritores da Apple não entravam na nota.

**User Story:** Como planejador LLM, quero navegar à vontade pelas tags dos sons (gênero, categoria, subcategoria, descritores e pacote), sem que uma tag ou uma palavra esvazie a busca, para achar o som do estilo pedido.

#### Acceptance Criteria

1. THE Ferramentas do v2 SHALL aceitar em `buscar_sons` o argumento `tags`, uma lista de até 8 textos de 1 a 40 caracteres, e recusar com a mensagem do formato uma lista fora disso.
2. THE Ranqueador de Sons SHALL usar as tags e os termos da consulta só para pontuar, sem tirar da resposta nenhum Recurso de Som que passa nos filtros de tipo, papel, instrumento e Esticamento.
3. THE Catálogo de Sons SHALL tratar como tags de um Recurso de Som o gênero, a categoria, a subcategoria, os descritores e o pacote, nessa ordem, sem vazios e sem repetir.
4. THE Ranqueador de Sons SHALL dar a uma tag pedida 20 pontos quando ela é igual a uma tag do recurso e 14 quando todas as palavras dela estão numa tag do recurso, comparando sem maiúsculas, acentos e pontuação, com uma palavra igual a outra com ou sem um "s" final, depois de traduzir as palavras comuns em português da tabela do Catálogo.
5. WHEN a busca pede tags, THE Ranqueador de Sons SHALL deixar de somar a coincidência do gênero com o kit do plano.
6. THE Ferramentas do v2 SHALL acrescentar à resposta de `buscar_sons`: as tags de cada resultado, em qualquer formato; as tags e palavras pedidas que casaram com cada resultado, quando a busca pede tags ou consulta; o número de candidatos que passam nos filtros; as tags e palavras pedidas que nenhum candidato tem; e as tags disponíveis, por faceta as mais comuns entre os candidatos, com a contagem, em ordem de contagem decrescente e de nome, até 12 por faceta e até 20 descritores.
7. THE Ranqueador de Sons SHALL dar a nota do kit house a todo gênero que tem a palavra "house".
8. THE app SHALL mostrar em Ajustes ▸ Qualidade o orçamento de buscas de sons da sessão, para o usuário mudar.
