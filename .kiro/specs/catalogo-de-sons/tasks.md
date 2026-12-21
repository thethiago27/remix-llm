# Implementation Plan

## Overview

O plano implementa o Catálogo de Sons sobre o diff não commitado. Os comandos rodam em `macos/RemixStudio`: `swift build`, `swift test` (acrescentar `--disable-sandbox` quando preciso). Caminhos que começam por `Sources/` ou `Tests/` são relativos a essa pasta.

A ordem segue as dependências: primeiro os tipos puros e o ID, depois as fontes, o índice SQLite, o retrato, o perfil harmônico e o ranqueador (o núcleo do catálogo, com testes de propriedade ao lado de cada função pura); em seguida o plano, a ferramenta `buscar_sons`, a ficha, o resumo, o lint e a skill (o planejamento com sons); depois o motor ABI 9, o sampler, a Sessão de Sons do Job e a Trava; por fim a integração no Pipeline, o MCP, a interface e a suíte de avaliação.

As marcas `_Requirements:_`, `**Property N:**` e `**Validates:**` ficam em inglês porque o formato de spec exige, como nos documentos de `app-nativo-macos` e `letra-da-musica`.

## Tasks

- [ ] 1. Núcleo: Recurso de Som e ID (`Sources/RemixCore/Catalogo`)
  - [ ] 1.1 Tipos do catálogo (`Catalogo/RecursoDeSom.swift`)
    - `TipoDeRecurso`, `PapelDoLoop`, `FonteDeSons`, `RecursoDeSom` (`Sendable`/`Equatable`/`Codable`) com tipo, fonte, raiz, caminho relativo, nome, pacote, categoria/subcategoria/gênero, descritores, tempos, compassos, BPM, tônica/modo, papel padrão e permitidos, program/bank, slots de bateria e ganho de calibração
    - _Requirements: 1.1_
  - [ ] 1.2 Formador de ID (`Catalogo/FormadorDeID.swift`)
    - Função pura `id(tipo:fonte:caminhoRelativo:colisoes:)`: normaliza (minúsculas, `folding` sem acento, só `[a-z0-9-/]`, sem extensão), prefixa `<tipo>:<fonte>/`, trata colisão por extensão (1.5) e teto de 96 com sufixo `-<6 hex>` (1.6); prefixo da fonte do usuário `usuario-<slug>-<4 hex>`
    - _Requirements: 1.2, 1.3, 1.5, 1.6_
  - [ ] 1.3 Teste de propriedade do ID (`Tests/RemixCoreTests/CatalogoIDTests.swift`)
    - **Property 1: ID bem-formado e com teto**
    - **Validates: Requirements 1.2, 1.6**

- [ ] 2. Fontes de Sons e metadados (`Sources/RemixCore/Catalogo/FontesDeSons.swift`)
  - [ ] 2.1 Varredura das fontes e metadados por nome
    - Estender `IndiceAppleLoops.lerMetadadosCAF` para ler `descriptors`; reusar `IndiceLogicPro` (.exs/kits) e `BancoLivre` (GM/kits); `PastaDoUsuario` varre `.wav/.aif/.aiff/.caf` com subpastas, lê BPM/tom do nome (4.4, 4.5) e infere BPM pela duração (4.6, 4.7)
    - _Requirements: 2.1, 2.2, 2.3, 2.4, 2.8, 4.1, 4.3, 4.4, 4.5, 4.6, 4.7_
  - [ ] 2.2 Atribuição de papel e exclusões (`Catalogo/AtribuidorDePapel.swift`)
    - Função pura `papel(categoria:subcategoria:descritores:) -> (padrao, permitidos)`; regra de exclusão do retrato (Vocals, fora de 4/4, sem BPM, tempos fora de {4,8,16,32})
    - _Requirements: 4.8, 4.9_
  - [ ] 2.3 Teste de propriedade do BPM pelos tempos (`Tests/RemixCoreTests/CatalogoMetadadosTests.swift`)
    - **Property 3: BPM pelos tempos**
    - **Validates: Requirements 4.2**
  - [ ] 2.4 Teste de propriedade do BPM inferido
    - **Property 4: BPM inferido é o mais próximo de 120**
    - **Validates: Requirements 4.6, 4.7**
  - [ ] 2.5 Teste de propriedade do papel e das exclusões
    - **Property 5: Papel padrão nos permitidos e exclusões do retrato**
    - **Validates: Requirements 4.8, 4.9**

- [ ] 3. Índice persistido (`Sources/RemixCore/Catalogo/IndiceDoCatalogo.swift`)
  - [ ] 3.1 Índice SQLite incremental e transacional
    - Espelha `BancoVetorialSQLite`: tabelas `meta`, `arquivos`, `perfis`; `atualizar(fontes:cancelamento:)` relê só novos/alterados por tamanho+mtime (3.3), remove sumidos (3.4), pula ilegíveis contando (3.5), confirma em transação única (3.6), cancela sem confirmar (3.10); versão de formato diferente refaz tudo (3.2); só lê cabeçalho (3.7)
    - _Requirements: 3.1, 3.2, 3.3, 3.4, 3.5, 3.6, 3.7, 3.10_
  - [ ] 3.2 Teste de propriedade do índice incremental
    - **Property 2: ID estável e índice incremental equivalente**
    - **Validates: Requirements 1.4, 3.3**

- [ ] 4. Catálogo e Retrato (`Sources/RemixCore/Catalogo/CatalogoDeSons.swift`)
  - [ ] 4.1 Retrato, dedup, filtros e assinatura
    - `retrato(modo:fontesLigadas:)`: dedup de Apple Loop por prioridade de raiz (1.7), filtros de fonte desligada e de modo (2.5, 2.6, 2.7), assinatura SHA-256 de `id|tamanho|mtime` ordenado (5.3)
    - _Requirements: 1.7, 2.5, 2.6, 2.7, 5.3_
  - [ ] 4.2 Teste de propriedade da assinatura
    - **Property 6: Assinatura do Retrato sensível**
    - **Validates: Requirements 5.3**

- [ ] 5. Perfil Harmônico (`Sources/RemixCore/Catalogo/PerfilHarmonico.swift`)
  - [ ] 5.1 Croma por compasso com cache no índice
    - `cromaPorCompasso(audio:compassos:)` normalizado para somar 1; grava/reusa no índice por assinatura do arquivo + versão do algoritmo (6.1, 6.2)
    - _Requirements: 6.1, 6.2_
  - [ ] 5.2 Compatibilidade, alinhamento, transposição e Krumhansl
    - `compatibilidade(perfil:acordesPorCompasso:)` com alinhamento `k mod nLoop` (6.3, 6.4); `melhorTransposicao` argmax em [-4,4] com desempate (6.7); transposição 0 em percussão/bateria (6.8); acordes transpostos (6.5) e de Viterbi (6.6); sem acorde usa Pearson×Krumhansl (6.9); estimativa de tom (6.10); indisponível sem decodificar (6.11)
    - _Requirements: 6.3, 6.4, 6.5, 6.6, 6.7, 6.8, 6.9, 6.10, 6.11_
  - [ ] 5.3 Teste de propriedade do perfil ida e volta
    - **Property 7: Perfil Harmônico ida e volta**
    - **Validates: Requirements 6.2**
  - [ ] 5.4 Teste de propriedade da compatibilidade
    - **Property 8: Compatibilidade em faixa e alinhada**
    - **Validates: Requirements 6.3, 6.4**
  - [ ] 5.5 Teste de propriedade da transposição
    - **Property 9: Transposição é o argmax**
    - **Validates: Requirements 6.7**
  - [ ] 5.6 Teste de propriedade do Krumhansl sem acorde
    - **Property 10: Compatibilidade sem acorde em faixa**
    - **Validates: Requirements 6.9**

- [ ] 6. Ranqueador de Sons (`Sources/RemixCore/Catalogo/RanqueadorDeSons.swift`)
  - [ ] 6.1 Filtro, pontuação e ordenação
    - `buscar(_:no:)` e `candidatosDeTimbre(instrumento:no:)`: filtros (7.1), esticamento 0,8–1,25 (7.2), pontuação por compatibilidade+esticamento+termos+gênero×kit (7.3), ordenação por pontuação e ID (7.4), indisponível por último (7.5), fonte Logic antes de Banco Livre nos timbres (7.7)
    - _Requirements: 7.1, 7.2, 7.3, 7.4, 7.5, 7.7_
  - [ ] 6.2 Teste de propriedade dos filtros
    - **Property 11: Ranqueador filtra e limita o esticamento**
    - **Validates: Requirements 7.1, 7.2**
  - [ ] 6.3 Teste de propriedade da ordenação
    - **Property 12: Ranqueador ordena de forma estável**
    - **Validates: Requirements 7.4, 7.5, 7.7**
  - [ ] 6.4 Teste de propriedade do determinismo
    - **Property 13: Ranqueador determinístico**
    - **Validates: Requirements 7.6**
  - [ ] 6.5 Checkpoint: `swift build && swift test` do núcleo do catálogo
    - Confere o índice, o retrato, o perfil e o ranqueador antes de plugar no planejamento
    - _Requirements: 3.1, 4.1, 5.2, 6.1_

- [ ] 7. Plano e validação (`Sources/RemixCore`)
  - [ ] 7.1 Campos `loops` e `timbres` no plano (`Models/Plano.swift`)
    - `SecaoDoPlano.loops: [LoopDoPlano]` (id, volume, papel?), `Plano.timbres: TimbresDoPlano?` (sintes, baixo, bateria); registrar `loops` (seção) e `timbres` (raiz) em `CampoDoFormato2.catalogo` ligados à `F-SONS-DO-CATALOGO`; leitura e escrita no JSON
    - _Requirements: 10.1, 10.2_
  - [ ] 7.2 Validação com e sem a flag (`Planejamento/Validacao.swift`)
    - Com a flag: ID existe (retrato ou trava), tipo e papel aceitos, esticamento na faixa, sem repetição, com parecidos no erro (10.4–10.8); sem a flag só o formato (10.9)
    - _Requirements: 10.4, 10.5, 10.6, 10.7, 10.8, 10.9_
  - [ ] 7.3 Testes de validação (`Tests/RemixCoreTests/LoopsDoPlanoTests.swift`)
    - Exemplos e bordas de ID inexistente, tipo errado, esticamento fora, repetição, papel não permitido e caminho sem a flag
    - _Requirements: 10.1, 10.2, 10.4, 10.5, 10.6, 10.7, 10.8, 10.9_

- [ ] 8. Ferramenta `buscar_sons` (`Sources/RemixCore/Qualidade/Ferramentas/SonsDoCatalogo.swift`)
  - [ ] 8.1 Orçamento e contexto da sessão
    - `OrcamentoV2.buscasDeSons = 6` com decode tolerante; `ContextoDaSessaoV2` ganha `retrato` e os acordes transpostos por seção
    - _Requirements: 8.12, 8.13, 5.2_
  - [ ] 8.2 Declaração, execução e resposta
    - Declara `buscar_sons` só com flag + retrato cheio (8.1, 8.2); argumentos pelo `Argumentos.ler` (8.3); `bpm_alvo` padrão (8.5, 8.6); resposta conciso/detalhado (8.7, 8.8); `ids` na ordem (8.9); sugestões (8.10); diagnóstico de filtro vazio (8.11); conta e recusa por orçamento (8.12, 8.13); sem caminho/áudio/bytes (8.14)
    - _Requirements: 8.1, 8.2, 8.3, 8.5, 8.6, 8.7, 8.8, 8.9, 8.10, 8.11, 8.12, 8.13, 8.14_
  - [ ] 8.3 Teste de propriedade da presença da ferramenta
    - **Property 14: `buscar_sons` só com flag e retrato cheio**
    - **Validates: Requirements 8.1**
  - [ ] 8.4 Teste de propriedade dos argumentos
    - **Property 15: Argumentos de `buscar_sons`**
    - **Validates: Requirements 8.4**
  - [ ] 8.5 Teste de propriedade da privacidade da resposta
    - **Property 16: `buscar_sons` sem caminho, áudio ou bytes**
    - **Validates: Requirements 8.14, 19.1**

- [ ] 9. Ficha de Sons (`Qualidade/Ferramentas/SonsDoCatalogo.swift`)
  - [ ] 9.1 Ficha em `registrar_plano` e na revisão
    - `registrar_plano` com retrato devolve a ficha por seção e por instrumento (11.1, 11.2); a revisão recebe a ficha no pedido (11.3); troca de timbre reportada na resposta da ferramenta (11.4)
    - _Requirements: 11.1, 11.2, 11.3, 11.4_
  - [ ] 9.2 Teste de propriedade da ficha
    - **Property 17: Ficha de Sons determinística**
    - **Validates: Requirements 11.5**

- [ ] 10. Resumo e instruções (`Sources/RemixCore`)
  - [ ] 10.1 Resumo do Catálogo e schema (`Catalogo/ResumoDoCatalogo.swift`, `Qualidade/Ferramentas/Locais.swift`)
    - `ResumoDoCatalogo.texto(retrato:analise:)` com contagens por papel/fonte e timbre automático, cortado em 1.200 (9.2, 9.3); `obter_schema_plano` inclui `loops`/`timbres` com candidatos do ranqueador (10.3)
    - _Requirements: 9.2, 9.3, 10.3_
  - [ ] 10.2 Prompts e instrução com a flag (`Recursos/Prompts`, `Planejamento/ConstrutorDeInstrucoes.swift`)
    - `planejarV2`/`revisarV2` inserem o resumo só com flag + retrato (9.1); a instrução descreve `buscar_sons`, o orçamento e os campos (9.4)
    - _Requirements: 9.1, 9.4_
  - [ ] 10.3 Teste de propriedade do resumo limitado
    - **Property 18: Resumo do Catálogo limitado**
    - **Validates: Requirements 9.3**
  - [ ] 10.4 Teste de paridade de bytes sem a flag
    - **Property 19: Paridade de bytes sem a flag**
    - **Validates: Requirements 8.2, 9.5, 9.6**

- [ ] 11. Lint e skill (`Sources/RemixCore`)
  - [ ] 11.1 Regras do lint (`Qualidade/Lint/LintMusical.swift`)
    - `L-LOOP-CHOQUE` (forte), `L-LOOP-ESTICAMENTO` (aviso), `L-LOOP-HARMONIA-DUPLA` (aviso), `L-LOOP-BATERIA-DUPLA` (aviso), `L-LOOP-REPETIDO` (sugestão), `L-TIMBRE-INCOERENTE` (sugestão), cada uma com âncora da skill
    - _Requirements: 12.1, 12.2, 12.3, 12.4, 12.5, 12.6, 12.7_
  - [ ] 11.2 Skill `camadas-e-loops` (`Recursos/Skills/camadas-e-loops`)
    - Corpo da skill (quando usar loops, papéis, volume, esticamento, compatibilidade, timbres por gênero) e exemplos; registrar no `CatalogoDeSkills`
    - _Requirements: 12.8_
  - [ ] 11.3 Checkpoint: `swift build && swift test` do planejamento com sons
    - Confere `buscar_sons`, a ficha, o resumo, a validação e o lint numa sessão direta antes do motor
    - _Requirements: 8.1, 9.1, 10.3, 11.1_

- [ ] 12. Motor ABI 9 (`Sources/RemixMotor`)
  - [ ] 12.1 Tabela de loops na ABI (`include/remix_motor.h`, `ponte/motor.cpp`, `ponte/render.cpp`)
    - Trocar `loop_ritmico`/`loop_harmonico` por `RMLoopDoCatalogo *loops` + `num_loops`; `rm_versao_abi()` → 9; ler e validar a tabela em `conferirEntrada` (ID, selado, 44.100 Hz, compassos {1,2,4,8}, transposição -12..12, ganho > 0, sem repetição)
    - _Requirements: 14.1, 14.2, 14.10_
  - [ ] 12.2 Flag e campos (`render/flags/sons_do_catalogo.cpp`, `render/flags/catalogo.cpp`)
    - Registrar `F-SONS-DO-CATALOGO` com campo de seção `loops` e campo da raiz `timbres`; validar `secoes[].loops[].id` contra a tabela
    - _Requirements: 14.3, 14.9_
  - [ ] 12.3 Colocação no render (`render/renderizador.cpp`, `programacao_render.cpp`, `renderizador_interno.hpp`)
    - `EntradaDoRender.loops`; tocar cada loop só na seção que o cita, repetido a cada `compassos`, cortado no fim (14.4); esticar à grade e transpor (14.5); somar no bus do papel com HPF (14.6); ganho×volume (14.7); fade de 5 ms no início e no corte (14.8); sem a flag ignora com aviso (14.11)
    - _Requirements: 14.4, 14.5, 14.6, 14.7, 14.8, 14.11_
  - [ ] 12.4 Testes do motor (`Tests/RemixMotorTests/SonsDoCatalogoMotorTests.swift`)
    - Colocação por seção/papel, HPF por bus, fade, ganho×volume, ID fora da tabela e tabela inválida
    - _Requirements: 14.4, 14.6, 14.8, 14.9, 14.10, 14.11_
  - [ ] 12.5 Teste de propriedade dos bits
    - **Property 23: Bits idênticos sem a flag**
    - **Validates: Requirements 14.12, 14.13**

- [ ] 13. Renderizador de Sampler (`Sources/RemixCore/Timbres/RenderizadorSamplerOffline.swift`)
  - [ ] 13.1 Carregar por ID com fallback
    - Carregar cada `RecursoDeSom` de sampler por ID, uma vez por job (15.3); `"sintese"` devolve falso (15.4); falha de carga cai para o próximo candidato e anota na procedência (15.5); bateria por kit com precedência do projeto por slot (15.6)
    - _Requirements: 15.3, 15.4, 15.5, 15.6_
  - [ ] 13.2 Teste de propriedade da nota do sampler
    - **Property 22: Nota do sampler com duração, finita e calibrada**
    - **Validates: Requirements 15.7**

- [ ] 14. Sessão de Sons do Job e Trava (`Sources/RemixCore/Timbres/SessaoDeSonsDoJob.swift`)
  - [ ] 14.1 Resolver o plano em loops e timbres
    - Substituir `SessaoDeTimbresDoJob`; `aplicar(em:plano:analise:)` resolve `loops[]` por seção (retrato), decodifica e sela a 44.100 Hz estéreo, monta a tabela ABI 9 com papel; monta o mapa de timbres (plano ou primeiro candidato, 15.1, 15.2); entrega o callback de sampler; mescla kits com os samples do projeto; só os loops citados vão ao motor (16.1); sem a flag, só samples do projeto (16.2)
    - _Requirements: 14.1, 15.1, 15.2, 16.1, 16.2, 19.3_
  - [ ] 14.2 Montar a Trava de Sons (`Catalogo/TravaDeSons.swift`)
    - `TravaDeSons` (`Codable`) com id, fonte, raiz, caminho relativo, tamanho, SHA-256, BPM, esticamento, transposição, ganho e papel por item, mais a assinatura do retrato; montagem a partir do plano resolvido, sem caminho absoluto nem áudio (13.1, 19.2)
    - _Requirements: 13.1, 19.1, 19.2_
  - [ ] 14.3 Teste de propriedade da trava ida e volta
    - **Property 20: Trava de Sons ida e volta e sem caminho absoluto**
    - **Validates: Requirements 13.1, 19.2**

- [ ] 15. Persistência da Trava (`Sources/RemixCore`)
  - [ ] 15.1 Trava na versão e no render (`Models/Projeto.swift`, `Persistencia/RepositorioDeProjetos.swift`)
    - `VersaoDoPlano.trava` e `RenderDoProjeto.trava` opcionais, ausentes do JSON quando nulos; gravar com a versão (13.2) e no render (13.9)
    - _Requirements: 13.2, 13.9, 13.11_
  - [ ] 15.2 Teste de propriedade das versões sem trava
    - **Property 21: Versões sem Trava abrem como antes**
    - **Validates: Requirements 13.11**

- [ ] 16. Integração no Pipeline (`Sources/RemixCore/State`)
  - [ ] 16.1 Ponte da ABI 9 (`Motor/MotorNativo+Render.swift`)
    - Montar `RMLoopDoCatalogo[]` a partir dos loops resolvidos (no lugar dos dois `RMLoopExterno` do rascunho); manter o callback de sampler da ABI 8; expor a procedência dos sons no `ResultadoDoRender`
    - _Requirements: 14.1, 15.1_
  - [ ] 16.2 Retrato, resolução e trava no job (`State/Pipeline.swift`, `Pipeline+Contexto.swift`, `Pipeline+Render.swift`, `Pipeline+Planejamento.swift`)
    - Carregar o retrato no início do job com flag (5.1, 5.4, 5.5); indexar sob demanda com progresso (3.9); usar o mesmo retrato em todas as etapas (5.2); resolver pela trava no render de versão (13.4, 13.5), falhar se arquivo sumiu (13.6), seguir com log se SHA diferente (13.7), trocar timbre ausente (13.8); gravar a trava efetiva (13.3); recusar A/B inconsistente (13.10)
    - _Requirements: 3.9, 5.1, 5.2, 5.4, 5.5, 13.3, 13.4, 13.5, 13.6, 13.7, 13.8, 13.10_
  - [ ] 16.3 Planejador por Regras cita loops (`Planejamento/Regras.swift`)
    - Com a flag, citar o primeiro `percussao` nas seções com `kick` (16.4) e o primeiro `harmonico` só com compatibilidade ≥ 0,7 (16.5); sem a flag, planos idênticos (16.6)
    - _Requirements: 16.4, 16.5, 16.6_
  - [ ] 16.4 Reparo de choque com loop (`Qualidade/Verificador/Reparos.swift`)
    - `V-CHOQUE` numa seção com loop tonal tira o de menor compatibilidade e registra o reparo (17.1, 17.2); sem loop, o reparo antigo (17.3)
    - _Requirements: 17.1, 17.2, 17.3_
  - [ ] 16.5 Fim da injeção automática e migração (`Timbres`, `State/AjustesDaQualidade.swift`, `State/FilaDeJobs.swift`)
    - Remover a injeção automática dos dois Apple Loops; `PreferenciaDeTimbres` ignora `usar_apple_loops_*` ao decodificar ajustes antigos (16.3)
    - _Requirements: 16.1, 16.2, 16.3_
  - [ ] 16.6 Testes de integração do pipeline (`Tests/RemixCoreTests/SonsPipelineTests.swift`)
    - Ponta a ponta com e sem a flag: retrato carregado, trava gravada e relida, falhas da trava, regras citam loops, reparo de choque, sem a flag nada toca além dos samples do projeto
    - _Requirements: 5.1, 13.3, 13.6, 16.1, 16.2_
  - [ ] 16.7 Checkpoint: `swift build && swift test` ponta a ponta no motor
    - Confere a integração completa e que os testes de fidelidade do `RemixMotorTests` seguem verdes
    - _Requirements: 14.12, 14.13_

- [ ] 17. MCP (`Sources/RemixCore/Qualidade/Ferramentas/ServidorMCPLocal.swift`)
  - [ ] 17.1 `buscar_sons` no Servidor MCP
    - Expor `buscar_sons` ao Planejador Claude Code com a mesma declaração e a mesma resposta das outras sessões, e um teste de paridade
    - _Requirements: 8.15_

- [ ] 18. Interface (`Sources/RemixStudio`)
  - [ ] 18.1 Ajustes ▸ Timbres (`Views/Ajustes/Timbres.swift`)
    - Cada fonte com toggle, contagem e data da última indexação (18.1); adicionar/remover pastas do usuário (18.2); botão Reindexar (18.3); progresso e total de ignorados (18.4); aviso de que só vale com a flag (18.5)
    - _Requirements: 18.1, 18.2, 18.3, 18.4, 18.5_
  - [ ] 18.2 Indexação em segundo plano (`State/EstudioStore.swift`)
    - Atualizar o índice ao abrir o app sem bloquear a interface (3.8) e disparar a reindexação sob demanda a partir dos Ajustes
    - _Requirements: 3.8_
  - [ ] 18.3 Diagnóstico dos sons (`Views/Diagnostico/DiagnosticoView.swift`)
    - Listar, a partir da Trava do render aberto, os loops por seção (nome, papel, esticamento) e o timbre por instrumento com a fonte
    - _Requirements: 18.6_

- [ ] 19. Validação final
  - [ ] 19.1 Suíte de Avaliação dos Sons (`Tests/RemixCoreTests/SonsAvaliacaoTests.swift`)
    - Atrás de `REMIX_AVALIACAO_SONS` e chave de provedor (20.1); ≥ 8 tarefas de pedido com critério verificável no plano final (20.2); imprime por tarefa sucesso, chamadas, `buscar_sons`, IDs inválidos, recusas, tokens e choque máximo (20.3)
    - _Requirements: 20.1, 20.2, 20.3_
  - [ ] 19.2 Checkpoint final: `swift build --disable-sandbox && swift test --disable-sandbox`
    - App inteiro compilado e testado; teste manual de um remix com a flag ligada, comparando com a flag desligada
    - _Requirements: 14.12, 16.1, 18.6_

- [x] 20. Tags livres (`Catalogo/TagsDeSom.swift`, `Catalogo/RanqueadorDeSons.swift`, `Qualidade/Ferramentas/SonsDoCatalogo.swift`)
  - [x] 20.1 Tags e casamento (`Catalogo/TagsDeSom.swift`)
    - Tags do recurso (gênero, categoria, subcategoria, descritores, pacote), palavras sem maiúsculas, acentos e pontuação, plural com "s", tag exata 20 e por palavra 14, tradução curta do português, facetas com teto
    - _Requirements: 21.3, 21.4, 21.6_
  - [x] 20.2 Ranqueador: tags e consulta só pontuam (`Catalogo/RanqueadorDeSons.swift`)
    - `candidatos(_:no:)` com os filtros duros; `ConsultaDeSons.tags`; `ResultadoDeSom.casou`; palpite do kit só sem tags; família house no kit house
    - _Requirements: 7.1, 7.3, 21.2, 21.5, 21.7_
  - [x] 20.3 `buscar_sons` com tags (`Qualidade/Ferramentas/SonsDoCatalogo.swift`, `Planejamento/Prompts.swift`, `Ferramentas/Orcamento.swift`, `Views/Ajustes/AjustesView.swift`)
    - Argumento `tags`, `limite` até 12, `tags` e `casou` nos resultados, `candidatos`, `tags_disponiveis` e `nao_encontradas`; diagnóstico sem `consulta`; orçamento padrão de 12 com stepper em Ajustes ▸ Qualidade; a linha da instrução de sistema
    - _Requirements: 8.3, 8.7, 8.12, 21.1, 21.6, 21.8_
  - [x] 20.4 Testes (`Tests/RemixCoreTests/CatalogoTagsTests.swift`, `Tests/RemixCoreTests/SonsTagsFerramentaTests.swift`)
    - **Property 24: tags e consulta nunca tiram resultado**, **Property 25: casar uma tag pedida nunca piora a posição**, **Property 26: tags disponíveis contam os candidatos**; exemplos da resposta, da recusa, do orçamento e da declaração; vistos vermelhos antes do código e contra dois mutantes temporários (filtro escondido e `== "house"`)
    - **Validates: Requirements 7.1, 21.1–21.8**

## Notes

- Escopo: `RemixCore`, `RemixMotor`, `RemixStudio` e os testes. A ABI 8 (callback de síntese) do rascunho fica; a ABI 9 é redefinida como tabela `loops` (os dois `RMLoopExterno` do rascunho saem).
- Compatibilidade: sem a `F-SONS-DO-CATALOGO`, as declarações de ferramenta, os prompts, a instrução de sistema e os bits do render saem byte a byte iguais aos de hoje (Properties 19 e 23); projetos e ajustes antigos abrem sem migração (Property 21).
- Privacidade e licença: as fontes são lidas só para leitura; ao LLM vão só metadados; a Trava guarda raiz + caminho relativo (Properties 16 e 20).
- Testes: `swift test` em `macos/RemixStudio`. As Correctness Properties usam `swift-property-based`. As fontes reais (Logic/Apple Loops) e a Suíte de Avaliação dos Sons ficam atrás de variáveis de ambiente; o resto usa fontes de diretório temporário e CAF sintético, como `AppleLoopsTests`.
- As tarefas de Correctness Property ficam junto do código que verificam; o grafo abaixo dá a ordem de execução por ondas.

## Task Dependency Graph

```json
{
  "waves": [
    { "id": 0, "tasks": ["1.1"] },
    { "id": 1, "tasks": ["1.2", "2.1", "2.2", "7.1", "12.1"] },
    { "id": 2, "tasks": ["1.3", "2.3", "2.4", "2.5", "3.1", "12.2", "12.3", "16.1"] },
    { "id": 3, "tasks": ["3.2", "4.1", "12.4", "12.5", "18.2"] },
    { "id": 4, "tasks": ["4.2", "5.1", "7.2", "8.1", "18.1"] },
    { "id": 5, "tasks": ["5.2", "5.3", "7.3"] },
    { "id": 6, "tasks": ["5.4", "5.5", "5.6", "6.1"] },
    { "id": 7, "tasks": ["6.2", "6.3", "6.4", "8.2", "10.1", "11.1", "13.1", "16.3"] },
    { "id": 8, "tasks": ["6.5", "8.3", "8.4", "8.5", "9.1", "10.2", "10.3", "11.2", "13.2", "14.1", "16.4", "17.1"] },
    { "id": 9, "tasks": ["9.2", "10.4", "14.2", "16.5"] },
    { "id": 10, "tasks": ["11.3", "14.3", "15.1"] },
    { "id": 11, "tasks": ["15.2", "16.2", "18.3"] },
    { "id": 12, "tasks": ["16.6"] },
    { "id": 13, "tasks": ["16.7", "19.1"] },
    { "id": 14, "tasks": ["19.2"] }
  ]
}
```
