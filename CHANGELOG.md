# Changelog

Todas as mudanças relevantes deste projeto são registradas aqui.

O formato segue o [Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/), com as seções em português. O app ainda não publica
versões numeradas, então as entradas ficam em **Não publicado** até a primeira versão. O histórico anterior a este arquivo está no
`git log`.

## [Não publicado]

### Corrigido

- **Sessões de rede que ficavam vivas, trabalho bloqueante no pool cooperativo e a mensagem do arquivo local recusado**
  (`GerenciadorDePesos.swift`, `TransporteInteractions.swift`, `SessaoEfemera.swift`, `Pipeline.swift`, `EstudioStore.swift`).
  - **Uma `URLSession` por gerenciador e por transporte.** O `GerenciadorDePesos` e o `TransporteInteractions` criavam uma sessão
    efêmera nova sempre que eram construídos sem `sessao`, e nenhuma era invalidada. Ajustes ▸ Modelos e o `Pipeline` criam um
    gerenciador a cada conferência de modelo, e os planejadores e Ajustes criam um transporte por job ou por ação, então essas sessões
    se acumulavam até o fim do processo. Agora cada tipo tem uma `sessaoPadrao`, criada uma vez e nunca invalidada. As duas são efêmeras
    e não guardam cache, cookies nem credenciais, para que nenhuma requisição herde o estado de outra, como acontecia com uma sessão nova
    por chamada. Sem cache, "Testar chave" nunca recebe a resposta do `GET /v1beta/models` de uma chave anterior. Quem passa `sessao`
    (os testes) continua usando a própria.
  - **Um transporte só no `EstudioStore`.** "Testar chave" e a exclusão das interações guardadas usam o mesmo `TransporteInteractions`,
    em vez de um por chamada (e um por interação, no laço da exclusão). O `Pipeline` também deixou de criar um gerenciador só para ler a
    pasta padrão.
  - **A conferência dos pesos fora do pool cooperativo.** O `GerenciadorDePesos` passa a rodar na própria `DispatchSerialQueue`. A
    conferência lê o arquivo inteiro para o SHA-256 (até 185 MB), e a cópia do arquivo local e a extração pelo `ditto` também são
    síncronas: no pool cooperativo, cada uma prendia uma das poucas threads dele. Os métodos continuam síncronos, então nenhuma chamada
    entra no meio de outra. A espera pelo `ditto` usa o `terminationHandler` em vez do `waitUntilExit()`.
  - **A mensagem do arquivo local recusado.** `ErroDosPesos.arquivoLocalRecusado` agora leva o arquivo esperado. Para o htdemucs, o texto
    continua o mesmo, com o VENDOR.md. Para os outros, ele cita o arquivo: "O arquivo escolhido não é o <arquivo>: o tamanho ou o SHA-256 não
    confere." Antes, qualquer gerenciador mostrava o texto do htdemucs, e o `EstudioStore` trocava a mensagem por conta própria nos
    modelos opcionais.
  - Teste: `GerenciadorDePesosTests` (sessão compartilhada, fila própria, mensagem por modelo), `GerenciadorDeModelosCompiladosTests`
    (zip que o `ditto` não abre) e `TransporteGeminiTests` (sessão compartilhada).

- **Pipeline: quatro incoerências entre o planejamento do v2, a verificação, os re-renders e o Atmos** (`Pipeline.swift`).
  - **A grade neural no planejamento do v2.** Com a `F-GRADE-NEURAL`, o `gemini-v2` e o `claude-code` montavam as ferramentas do agente
    (`previa_secoes`, `verificar_plano`) com detalhes sem `grade_neural`, e o motor desligava a flag nas prévias. Só o render final a
    ligava, então o agente aprovava uma grade de tempos diferente da exportada. Agora a grade entra nos detalhes do v2 no preparo, como o
    pitch vocal da `F-CHOPS-PITCH-NEURAL`, e o render final usa esses mesmos detalhes sem calcular a grade de novo. A etapa de calcular a
    grade e a do contorno F0 vocal aparecem na faixa de progresso do planejamento, e não mais na do render.
  - **O verificador com os detalhes do render.** O verificador recebia só os detalhes do v2. No Gemini clássico, nas Regras e no plano
    editado, com "Verificar" e flags, os detalhes já calculados para o render ficavam de fora, e o portão `V-ATRASO-DA-GRADE` não rodava.
    Agora ele lê os mesmos detalhes do render e do MIDI.
  - **A harmonia nos re-renders do v2.** O stem da harmonia só era carregado com a revisão do Gemini clássico. Uma revisão do v2 que
    ligasse `harmonia_original` num plano que não a usava caía no erro do motor ("usa a harmonia original sem o stem") e era descartada.
    Agora, com o v2, a harmonia fica carregada. Os reparos do verificador não precisam dela, porque só desligam `harmonia_original`.
  - **O diretor espacial que não carrega.** Um erro ao carregar o modelo do diretor espacial derrubava o job depois de gravar o
    `remix.wav`. Agora o master Atmos cai no palco determinístico, com "Diretor espacial neural indisponível (…)" no log, como os outros
    modelos opcionais. O cancelamento continua cancelando o job.
  - Teste: `CoerenciaDoPipelineTests`.

- **Motor (render): as flags da voz com as flags de esticar.** Com a `F-ESTICAR-OPCOES` ou a `F-ESTICAR-CONTINUO` ligada, a
  `F-VOZ-POR-SECAO` e a `F-SWING-VOCAL` sumiam da voz que vai à saída. Isso valia para o bus `vocal`, o master e os sub-buses espaciais
  `vocal_seco` e `vocal_ambiencia` do Atmos, embora o `render.json` listasse as duas em `flags_efetivas`. A voz da segunda passada do
  esticamento recebia só o ganho único.
  - Agora ela recebe os ganhos por seção e o swing.
  - Os ganhos por seção saem da passada sem a flag, como o ganho único, e valem a partir dos começos dos trechos da própria voz esticada.
  - Os renders sem as flags de esticar, e os com elas mas sem as flags da voz, ficam bit a bit iguais aos de antes.
  - Teste: `FlagsDaVozComEsticarTests`.
