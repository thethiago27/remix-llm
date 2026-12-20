---
version: 1
slug: "dio-views-shell-janelaprincipalview-swift-e78bf0c3"
primary_target: "macos/RemixStudio/Sources/RemixStudio/Views/Shell/JanelaPrincipalView.swift"
related_targets: ["macos/RemixStudio/Sources/RemixStudio"]
---

# Janela principal do Remix Studio (app macOS)

**Escopo:** a janela principal inteira do app nativo (lista lateral, área de trabalho do Remix, área de trabalho do Set/AutoMix, inspetor, transporte, barra de ferramentas e comandos). Ajustes, Teste A/B e Skills herdam o vocabulário sem mudar de estrutura.
**Modo:** Operate.

**Público e tarefa:** um DJ que prepara sets no Mac. Ele transforma uma faixa num remix (Remix) e encadeia várias faixas num set mixado (Set/AutoMix). O mesmo usuário também depura o motor (diagnóstico, plano JSON, flags).
**Restrições:** controles nativos do macOS, pt-BR, claro e escuro do sistema. Um motor só, então um job por vez no app inteiro. Os stores (`EstudioStore`, `AutoMixStore`) ficam com a lógica.
**Decisões do usuário (20/12/2026):** "macOS puro" (identidade), "Fluxo integrado" (unificação), "Inspetor recolhível" (painéis técnicos).

## Direction contract

THESIS: Remix e Set são dois tipos de projeto de um só estúdio, com um esqueleto: lista de fontes, barra de ferramentas que muda com o contexto, um transporte e um inspetor. O app recusa a pilha de cartões cinza com cápsulas coloridas e os dois apps colados com dois players.

OWN-WORLD: o padrão da Apple bem executado, sem identidade própria. Cores do sistema (acento só em seleção, ação primária e playhead; vermelho, laranja e verde só em estado). Tipo do sistema em estilos de texto, dígitos monoespaçados nos dados. GroupBox, Form agrupado, Table, inspector, toolbar unificada.

STORY: o DJ abre um projeto e vê a música primeiro (forma de onda, seções, transições). Escolhe a direção e gera. Ouve no transporte de baixo. No Set, uma faixa vira remix ali mesmo e volta para o set. O técnico fica no inspetor (⌥⌘I).

FIRST VIEWPORT: lista lateral à esquerda (Remixes e Sets). No centro, o título e o subtítulo do projeto na barra de ferramentas, a atividade no meio e a ação primária à direita (Gerar remix / Montar set). Abaixo, a área de trabalho em larga escala. A faixa de transporte com a forma de onda fica embaixo, de ponta a ponta. O inspetor fica fechado.

FORM: macOS canônico (régua: Logic Pro, Música, inspetor do Xcode). seed: none (pinned) "macOS puro: sem identidade própria: o padrão da Apple bem executado (como o Logic ou o Música), com as cores do sistema. Só arrumo a estrutura e a consistência."

FINISH: unreviewed and undocumented is unfinished; this build ends with the finish review, the verdict, DESIGN.md, and every shipping raster carrying its provenance
