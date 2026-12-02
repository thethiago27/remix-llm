# Remix Studio — Especificação da Home Page (Pré-lançamento)

**Data:** 2026-12-02
**Escopo:** Home page bilíngue (PT-BR / EN) de pré-lançamento e lista de espera para o software **Remix Studio** (macOS), em `site/`.

---

## 1. Objetivo e Posicionamento

Criar uma home page moderna, autoral e de alta conversão para apresentar o **Remix Studio** e captar cadastros de acesso antecipado para o lançamento em macOS.

### Regras invioláveis de comunicação
1. **Zero linguagem técnica na interface pública:** nenhum texto visível ao visitante pode mencionar C++, JSON, LLM, IA generativa de modelo específico, htdemucs, pipelines internos, esquemas ou detalhes de implementação. Todo texto fala exclusivamente a língua de **música, estúdio, ritmo, arranjo e pista**.
2. **Sem Teste A/B:** o recurso de Teste A/B é exclusivamente interno de desenvolvimento e não aparece em nenhuma seção do site.
3. **Mensagem principal de macOS (exata):**
   - **PT-BR:** *"Feito para macOS. Use todo o desempenho da máquina para resultados de tirar o fôlego."*
   - **EN:** *"Built for macOS. Harness the full performance of your machine for breathtaking results."*
4. **Bilíngue (PT-BR padrão / EN instantâneo):** toda a página, rótulos dos controles musicais, formulários, validação, FAQ e rodapé mudam imediatamente via chave `PT | EN` no cabeçalho e no rodapé, com preferência salva em `localStorage` (`remix-studio-locale`).

---

## 2. Identidade Visual — Hardware Tátil Claro

Inspiração: **Teenage Engineering, Dieter Rams (Braun) e Apple Pro Audio** — um instrumento físico de alumínio fosco claro, silencioso, preciso e memorável, evitando estéticas genéricas de landing pages escuras de IA ou creme editorial com serifa.

### Paleta de Tokens (8 tokens nomeados)
| Token | Hex | Função |
|---|---|---|
| `--chassis` | `#F1F2F4` | Fundo principal (alumínio fosco claro) |
| `--surface` | `#FFFFFF` | Painéis elevados, módulos de estúdio e cartões ativos |
| `--recess` | `#E6E8EC` | Sulcos de hardware, trilhos de pads inativos e chaves |
| `--border` | `#D4D8DF` | Bordas anodizadas de 1px entre módulos |
| `--ink` | `#121417` | Tipografia principal, teclas de alto contraste |
| `--ink-muted` | `#5C6370` | Textos de apoio e serigrafia de painéis |
| `--signal` | `#FF4F00` | Acento único de ação principal, LED ativo, playhead e pads acesos |
| `--led-ready` | `#14B86A` | LED discreto de status ativo/pronto (usado apenas em pontos de sinalização) |

### Linguagem de Superfícies Táteis
- **Painéis principais:** `border-radius: 20px`, fundo `--surface`, borda `1px solid --border`, destaque superior `inset 0 1px 0 rgba(255,255,255,0.95)` e sombra suave curta (`0 8px 24px -12px rgba(18,20,23,0.10)`).
- **Teclas / pads físicos:** `border-radius: 10px`, feedback visual de pressão (`translateY(1px)` em `:active`), contorno nítido de foco (`2px solid #FF4F00` com `outline-offset: 2px`).
- **Sinalizadores de hardware:** micro-pontos de `6px` com halo contido (`0 0 0 3px rgba(255,79,0,0.16)` quando tocando ou `rgba(20,184,106,0.16)` quando pronto).

### Tipografia (Google Fonts)
- **Display (`--font-display`):** `Space Grotesk` (pesos 500, 600, 700), tracking apertado (`-0.03em` em H1/H2) para presença arquitetônica de equipamento de estúdio.
- **Corpo (`--font-body`):** `Plus Jakarta Sans` (pesos 400, 500, 600, 700), legibilidade confortável em PT-BR e EN.
- **Mostradores musicais (`--font-mono`):** `JetBrains Mono` (pesos 400, 500, 600), `font-variant-numeric: tabular-nums`, usado exclusivamente para marcações musicais (`124 BPM`, `DROP · 16 COMPASSOS`, `VOZ`, `WAV · STEMS · MIDI`).

### Movimento e Acessibilidade
- Animações discretas e físicas (transições de 160–240ms com curvas naturais, cursor do sequenciador sincronizado exatamente ao relógio musical, medidores de faixa respondendo suavemente quando tocando).
- Suporte completo a `prefers-reduced-motion: reduce` (desativa animações decorativas mantendo feedback claro de estado ativo).
- Contraste WCAG AA mínimo em todos os textos e controles; navegação completa por teclado em abas, pads, acordeão de FAQ e formulários.

---

## 3. Elemento Assinatura — Mesa Interativa do Remix Studio

Um console tátil de estúdio incorporado logo na seção Hero que permite ao visitante **ouvir e manipular grooves reais no navegador** (via Web Audio API, acionado somente após clique explícito no botão de reprodução).

### Controles e Comportamento
1. **Barra superior do equipamento:**
   - Indicador de faixa demo (ex.: *"Faixa de demonstração · Voz preservada"*) com LED de status e mostrador de BPM vinculado ao estilo atual e ajustável via botões táteis `−` / `+` (passos de 2 BPM, entre 96 e 148 BPM).
   - Botão físico laranja **`▶ Ouvir groove` / `■ Parar`** (EN: `▶ Play groove` / `■ Stop`).
2. **Seletor de 6 estilos nativos** (botões táteis em linha/wrap):
   - `Brazilian Bass` (124 BPM)
   - `Funk` (120 BPM)
   - `Piano House` (124 BPM)
   - `Big Room` (128 BPM)
   - `House` (124 BPM)
   - `UK Garage` (130 BPM)
3. **Seletor de momento do arranjo:** `Intro` · `Verso` · `Build` · `Drop`
   - Ao trocar de seção, os padrões ativos, a energia visual da curva do arranjo e o comportamento da voz (`Sem voz`, `Voz inteira`, `Voz picotada`, `Vocal chops`) atualizam juntos em tempo real.
4. **4 Medidores de Faixa (Stems visuais):** `Voz`, `Bateria`, `Baixo`, `Teclados` — mostram o equilíbrio ativo da seção atual e pulsam organicamente com o áudio quando o groove está tocando.
5. **Grade Tátil de 16 Passos (clicável):**
   - 4 linhas musicais: **Bumbo**, **Palma / Caixa**, **Chimbal**, **Baixo / Perc** (em inglês: `Kick`, `Clap`, `Hi-Hat`, `Bass`).
   - 16 pads agrupados visualmente em 4 tempos (4×4) com cursor luminoso laranja acompanhando o passo atual.
   - O visitante pode clicar em qualquer pad para ativar/desativar batidas ao vivo e clicar em **`Restaurar padrão`** para voltar à receita original do estilo.
   - Em telas estreitas (mobile), a grade mantém alvos táteis confortáveis com rolagem horizontal limpa ou agrupamento em 2 linhas de 8 passos sem esmagar os pads.

---

## 4. Estrutura das Seções da Home Page

### 1. Cabeçalho (`Header`)
- Fixo no topo com fundo translúcido (`backdrop-filter: blur(12px)` sobre `#F1F2F4/85`) e borda inferior anodizada.
- Esquerda: marca **Remix Studio** (emblema geométrico de botão/onda sonora + wordmark).
- Centro (desktop): links suaves `Como funciona` (`#como-funciona`), `Estilos` (`#estilos`), `Destaques` (`#destaques`), `Dúvidas` (`#duvidas`).
- Direita: chave tátil **`PT | EN`** + botão compacto **`Lista de espera`** (rola suavemente até `#lista-de-espera` e foca o campo de e-mail).

### 2. Abertura (`Hero`) + Mesa Interativa (`StudioDeck`)
- Badge discreto estilo painel: LED verde + `EM BREVE PARA MACOS`.
- **H1:** *"Transforme qualquer música em um remix com som de estúdio."*
- **Subtítulo:** *"Arraste a faixa original, escolha o estilo e ouça um novo arranjo nascer — com a voz preservada no tempo e no tom. Feito para macOS. Use todo o desempenho da máquina para resultados de tirar o fôlego."*
- **Formulário compacto da lista de espera** logo abaixo do subtítulo (campo de e-mail + botão laranja tátil `Garantir acesso antecipado`) com linha curta de confiança: *"Convites enviados em lotes no lançamento para macOS. Sem spam."*
- Logo abaixo do bloco editorial, a **Mesa Interativa (`StudioDeck`)** em largura generosa (`max-w-5xl`) ancorando toda a primeira dobra/transição.

### 3. Como Funciona (`HowItWorks`)
- Título: *"Da música original à pista em três passos."*
- 3 módulos físicos conectados por um trilho discreto:
  1. **01 · Arraste sua música** — Traga MP3, WAV ou AIFF do seu Mac. A voz é isolada com clareza enquanto andamento, tom e partes da faixa são identificados automaticamente.
  2. **02 · Escolha a direção** — Selecione um dos 6 estilos prontos ou descreva o clima que você imagina — da batida de baile ao piano house com swing.
  3. **03 · Refine e exporte** — Ouça na hora, ajuste andamento e seções (ou confira só o drop antes de gerar a música inteira) e exporte em alta definição.

### 4. Estilos Nativos (`StylesShowcase`)
- Título: *"Seis assinaturas sonoras prontas para começar."*
- Grade de 6 cartões táteis estilo cartucho/preset com nome, faixa de BPM, clima musical e elementos característicos (ex.: *Brazilian Bass: baixo estalado no contratempo, vocal chops e impacto no drop*; *Funk: tamborzão seco, grave 808 encorpado e breques de baile*).
- Cada cartão tem ação direta **`Testar na mesa ↑`** que seleciona aquele estilo na `StudioDeck`, rola suavemente até a mesa e inicia a reprodução (se ainda não estiver tocando).

### 5. Por Que Soa Como Estúdio (`FeatureBento`)
- Título: *"Qualidade de estúdio em cada detalhe."*
- Grade assimétrica limpa com **4 blocos** (sem Teste A/B):
  1. **Voz intacta, no tempo e no tom** *(bloco principal amplo)* — Em vez de distorcer a música inteira, o Remix Studio preserva a voz original com clareza e constrói bateria, baixo, teclados e viradas sob medida ao redor dela.
  2. **Feito para macOS** *(bloco de destaque)* — Use todo o desempenho da máquina para resultados de tirar o fôlego, com interface nativa limpa, rápida e pronta para acompanhar o ritmo da sua criação.
  3. **Controle real sobre cada parte** — Escolha o que entra na intro, no verso, no build e no drop. Ative vocal chops, ajuste o BPM e faça preview de apenas uma seção antes de exportar a faixa completa.
  4. **Pronto para tocar ou abrir na DAW** — Exporte o remix pronto em WAV de alta definição, leve as faixas separadas (voz, bateria, baixo e sintes) ou baixe o MIDI para continuar editando no seu programa favorito.

### 6. Perguntas Frequentes (`FaqSection`)
- 4 perguntas em acordeão tátil com abertura/fechamento acessível (`aria-expanded`, teclado):
  1. **Em qual sistema o Remix Studio funciona?** — Feito para macOS, desenvolvido para usar todo o desempenho da máquina e entregar resultados de tirar o fôlego.
  2. **Preciso saber produzir música para usar?** — Não. Você pode criar um remix completo escolhendo um estilo pronto em poucos cliques — e, se já produz, pode ajustar cada seção e exportar faixas separadas e MIDI.
  3. **Quais arquivos de música posso usar?** — Você pode arrastar arquivos MP3, WAV ou AIFF direto do seu Mac.
  4. **Como funciona o acesso antecipado?** — Estamos liberando convites em lotes por ordem de inscrição na lista de espera. Quem entrar agora recebe prioridade no lançamento.

### 7. Painel Final da Lista de Espera (`WaitlistPanel`) + Rodapé (`Footer`)
- Painel elevado em destaque com LED ativo, título *"Entre na primeira turma do Remix Studio para macOS."*, seletor opcional de perfil em 1 clique (`DJ` · `Produtor(a)` · `Criador(a)`) e formulário de e-mail sincronizado com o formulário do Hero (se o visitante já se cadastrou no Hero, ambos exibem o estado de confirmação).
- Rodapé minimalista com marca `Remix Studio`, seletor de idioma `PT | EN`, assinatura *"Feito para macOS"* e ano `© 2026 Remix Studio`.

---

## 5. Arquitetura de Código em `site/`

```
site/
├── index.html                    # Meta tags, título, fontes Google Fonts (Space Grotesk, Plus Jakarta Sans, JetBrains Mono)
├── package.json                  # React 19, Vite, TypeScript, Tailwind CSS v4, Lucide icons, Vitest + Testing Library
├── vite.config.ts
├── tsconfig.json
├── public/
│   └── favicon.svg               # Emblema minimalista hardware + sinal laranja
└── src/
    ├── main.tsx
    ├── App.tsx                   # Composição das seções + estado compartilhado (estilo selecionado na mesa + waitlist)
    ├── index.css                 # Tokens de cor/tipografia, utilitários táteis e regras prefers-reduced-motion
    ├── i18n/
    │   ├── types.ts              # Contrato tipado garantindo paridade 100% entre PT-BR e EN
    │   ├── pt.ts                 # Cópia completa em português (zero jargão técnico)
    │   ├── en.ts                 # Cópia completa em inglês (zero jargão técnico)
    │   └── LanguageContext.tsx   # Provider + hook useLanguage com persistência em localStorage
    ├── data/
    │   └── presets.ts            # 6 estilos musicais com BPM, kits sonoros e padrões reais por seção (intro/verso/build/drop)
    ├── audio/
    │   └── grooveEngine.ts       # Motor Web Audio API leve e determinístico (kick, clap, hat, bass/808/slap, chord pulse)
    ├── state/
    │   └── waitlist.ts           # Validação de e-mail, persistência local e envio opcional para VITE_WAITLIST_ENDPOINT
    └── components/
        ├── BrandMark.tsx         # Logotipo minimalista SVG do Remix Studio
        ├── Header.tsx            # Navegação fixa + chave física PT/EN + CTA
        ├── Hero.tsx              # Manchete, subtítulo, formulário rápido e container da mesa
        ├── StudioDeck.tsx        # Mesa tátil interativa de 16 passos sincronizada ao grooveEngine
        ├── HowItWorks.tsx        # Fluxo musical em 3 passos
        ├── StylesShowcase.tsx    # Grade interativa dos 6 estilos nativos
        ├── FeatureBento.tsx      # 4 pilares de estúdio (sem Teste A/B)
        ├── FaqSection.tsx        # Acordeão acessível com 4 dúvidas rápidas
        ├── WaitlistForm.tsx      # Componente reutilizável de captura de e-mail (variantes hero e painel)
        ├── WaitlistPanel.tsx     # Bloco final de conversão com perfil opcional
        └── Footer.tsx            # Rodapé minimalista com seletor de idioma
```

### Contratos e Tratamento de Erros
- **Web Audio (`grooveEngine.ts`):** nunca cria `AudioContext` no carregamento da página; inicializa/retoma apenas no clique do usuário. Se o navegador bloquear áudio ou não suportar Web Audio, degrada de forma silenciosa mantendo a animação visual do sequenciador sem quebrar a interface. Limpa `setInterval`/agendador e desconecta nós no `stop()` e no `unmount`.
- **Lista de Espera (`waitlist.ts`):**
  - Valida formato de e-mail antes do envio e exibe mensagem objetiva inline (sem alertas nativos).
  - Quando `import.meta.env.VITE_WAITLIST_ENDPOINT` está configurado, faz `POST` JSON (`{ email, role, locale, submittedAt }`) com tratamento de erro de rede e opção de tentar novamente.
  - Sem endpoint configurado (ambiente local / prévia), grava em `localStorage` (`remix-studio-waitlist`) e retorna sucesso imediato, preservando o estado de inscrito ao recarregar a página.

### Estratégia de Testes e Verificação
1. **Testes unitários e de componente (Vitest + React Testing Library):**
   - Paridade e ausência de termos técnicos proibidos (`C++`, `JSON`, `LLM`, `htdemucs`, `Teste A/B`) nos dicionários `pt.ts` e `en.ts`.
   - Validade estrutural dos 6 presets (16 passos em todas as pistas e seções).
   - Fluxo de troca de idioma (`PT` ↔ `EN`) atualizando textos visíveis e atributo `lang` do documento.
   - Validação e envio do formulário de lista de espera (e-mail inválido, envio válido, persistência e envio com endpoint mockado).
2. **Build de produção:** `npm run build` sem erros de TypeScript ou Vite.
3. **Verificação visual real no navegador:** subir servidor local de desenvolvimento e inspecionar desktop e mobile, interações da mesa, troca de idioma e formulário.
