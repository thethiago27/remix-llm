import type { Dictionary } from './types'

export const pt: Dictionary = {
  meta: {
    title: 'Remix Studio — Remixes de estúdio no macOS. Zero DAW.',
    description:
      'Feito para DJs que querem remixes exclusivos em minutos, sem abrir programas de produção, com a voz original preservada no tempo e no tom. Exclusivo para macOS.',
  },
  nav: {
    howItWorks: 'Como funciona',
    styles: 'Estilos',
    highlights: 'Destaques',
    faq: 'Dúvidas',
    joinWaitlist: 'Entrar na lista',
    onWaitlist: 'Na lista',
    languageLabel: 'Idioma',
    primaryNavLabel: 'Navegação principal',
    mobileNavLabel: 'Menu móvel',
    menuOpen: 'Abrir menu',
    menuClose: 'Fechar menu',
    skipToContent: 'Pular para o conteúdo',
    playingLabel: 'Tocando',
    stopAudio: 'Parar som',
  },
  hero: {
    titleLine1: 'Remixes de estúdio.',
    titleLine2: 'Zero DAW.',
    subtitle:
      'Feito para DJs que querem versões exclusivas em minutos, sem abrir programas de produção. Arraste a música, escolha o estilo e mantenha a voz original limpa, no tempo e no tom.',
    macosLine:
      'Feito para macOS. Use todo o desempenho da máquina para resultados de tirar o fôlego.',
    reassurance: 'Aviso único quando o acesso antecipado para macOS abrir. Sem spam.',
  },
  deck: {
    unitLabel: 'Prévia rítmica de estilos',
    previewBadge: 'Prévia de bateria e baixo no navegador · sem voz',
    previewDisclaimer:
      'Som sintetizado no navegador para sentir o pulso de cada estilo. O áudio final de estúdio com voz preservada roda no app para macOS.',
    play: 'Ouvir prévia',
    stop: 'Parar',
    standby: 'Pronto',
    bpmLabel: 'BPM',
    decreaseBpm: 'Diminuir 1 BPM',
    increaseBpm: 'Aumentar 1 BPM',
    resetBpm: 'BPM padrão',
    bpmResetDone: 'BPM restaurado',
    styleGroupLabel: 'Estilo do remix',
    sectionGroupLabel: 'Momento da música',
    barsSuffix: 'compassos',
    metersTitle: 'Saída da prévia',
    beatLabel: 'Tempo',
    vocalPlanLabel: 'No app:',
    voices: {
      kick: 'Bumbo',
      clap: 'Palma',
      hat: 'Chimbal',
      bass: 'Baixo',
    },
    sections: {
      intro: 'Intro',
      verso: 'Verso',
      build: 'Build',
      drop: 'Drop',
    },
    vocalModes: {
      off: 'Pausa vocal',
      full: 'Voz inteira',
      stutter: 'Voz picotada',
      chops: 'Vocal chops',
    },
    audioBlocked:
      'O navegador bloqueou o som. Toque em Ouvir prévia novamente para liberar o áudio.',
    playingAnnouncement: 'Tocando prévia rítmica de {style}, {section}, a {bpm} BPM.',
    stoppedAnnouncement: 'Prévia pausada.',
    bpmAnnouncement: 'Andamento ajustado para {bpm} BPM.',
  },
  howItWorks: {
    title: 'Da faixa original ao pendrive em três passos.',
    lead: 'Um fluxo direto para montar versões exclusivas entre um set e outro — sem abrir projetos complexos.',
    steps: [
      {
        number: '01',
        title: 'Arraste sua música',
        body: 'Abra qualquer arquivo MP3, WAV ou AIFF direto do seu Mac. A voz é isolada com clareza enquanto andamento, tom e partes da faixa são mapeados automaticamente.',
        detail: 'MP3 · WAV · AIFF',
      },
      {
        number: '02',
        title: 'Escolha a direção',
        body: 'Comece por um dos seis estilos de pista ou descreva o clima que você imagina — do funk de baile seco ao piano house com swing.',
        detail: '6 estilos ou direção livre',
      },
      {
        number: '03',
        title: 'Refine e exporte pronto',
        body: 'Ajuste andamento e seções, confira só o build e o drop antes de gerar a faixa inteira e exporte em alta definição para a pista ou sua DAW.',
        detail: 'WAV · Stems · MIDI',
      },
    ],
  },
  stylesSection: {
    title: 'Seis assinaturas prontas para a pista.',
    lead: 'Cada estilo traz bateria, baixo, teclados e viradas pensados para pista.',
    synthNotice: 'Os botões abaixo tocam apenas a prévia rítmica de bateria e baixo no navegador (sem voz).',
    playRow: 'Ouvir prévia',
    stopRow: 'Parar',
    playingTag: 'Tocando',
    items: {
      brazilian_bass: {
        name: 'Brazilian Bass',
        bpmRange: '120–126 BPM',
        mood: 'Pressão de pista e grave estalado',
        signature:
          'Bumbo reto, baixo slap no contratempo, vocal chops marcantes e drops de impacto.',
        elements: ['Baixo slap', 'Vocal chops', 'Drop de impacto'],
      },
      funk: {
        name: 'Funk',
        bpmRange: '120 BPM',
        mood: 'Baile seco, direto e pesado',
        signature:
          'Tamborzão marcante, grave 808 encorpado, breques secos e viradas prontas para o baile.',
        elements: ['Tamborzão', 'Grave 808', 'Breques de baile'],
      },
      piano_house: {
        name: 'Piano House',
        bpmRange: '120–126 BPM',
        mood: 'Solar, melódico e dançante',
        signature:
          'Acordes de piano sincopados, órgão no contratempo, chimbal aberto e swing leve.',
        elements: ['Stabs de piano', 'Órgão house', 'Swing disco'],
      },
      big_room: {
        name: 'Big Room',
        bpmRange: '126–130 BPM',
        mood: 'Energia aberta de festival',
        signature:
          'Introdução grandiosa, caixa crescente no build, impacto forte e teclados largos na virada.',
        elements: ['Build crescente', 'Impacto de drop', 'Lead aberto'],
      },
      house: {
        name: 'House',
        bpmRange: '122–126 BPM',
        mood: 'Groove clássico e envolvente',
        signature:
          'Bateria com corpo, chimbal no contratempo e baixo quente para sustentar qualquer pista.',
        elements: ['Bumbo encorpado', 'Chimbal aberto', 'Grave quente'],
      },
      uk_garage: {
        name: 'UK Garage',
        bpmRange: '128–132 BPM',
        mood: 'Ritmo quebrado e ágil',
        signature:
          'Percussão sincopada com swing acentuado, caixa deslocada e subgrave limpo e firme.',
        elements: ['Batida quebrada', 'Swing ágil', 'Sub profundo'],
      },
    },
  },
  highlights: {
    title: 'Qualidade de estúdio em cada detalhe.',
    lead: 'Pensado para quem leva som a sério — do primeiro esboço ao arquivo final que vai para o pendrive ou para a mixagem.',
    vocals: {
      title: 'Voz intacta, sempre no tempo e no tom',
      body: 'Nada de música embaralhada ou voz robótica. O Remix Studio preserva a gravação vocal original com clareza e constrói bateria, baixo, teclados e viradas sob medida ao redor dela.',
      diagramLabel: 'Esquema ilustrativo',
      diagramOriginal: 'Faixa original',
      diagramVocal: 'Voz preservada',
      diagramArrangement: 'Novo arranjo',
      styleTag: 'Arranjo selecionado:',
      signalSummary: 'Separação limpa da faixa original em voz preservada mais novo arranjo no tempo.',
    },
    macos: {
      title: 'Feito para macOS',
      body: 'Use todo o desempenho da máquina para resultados de tirar o fôlego.',
      detail: 'Feito para a rotina real de quem prepara sets no Mac:',
      facts: [
        'Abre MP3, WAV e AIFF direto das suas pastas locais',
        'Prévia rápida de build e drop antes de gerar tudo',
        'Exporta pronto para o pendrive ou para sua DAW',
      ],
    },
    control: {
      title: 'Controle real sobre cada parte',
      body: 'Decida o que entra na intro, no verso, no build e no drop. Ative vocal chops, ajuste o BPM em passos de 1 e confira um trecho antes da faixa inteira.',
      specs: [
        { label: 'Estrutura', value: 'Intro · Verso · Build · Drop' },
        { label: 'Tratamento vocal', value: 'Voz inteira, picotada ou vocal chops' },
        { label: 'Andamento', value: 'Ajuste fino de 1 em 1 BPM' },
        { label: 'Prévia rápida', value: 'Confira um trecho antes da faixa inteira' },
      ],
    },
    exports: {
      title: 'Pronto para tocar ou abrir na DAW',
      body: 'Leve o remix pronto direto para o seu set ou abra cada camada separada no seu programa de produção favorito.',
      formats: [
        { code: 'WAV', label: 'Master em alta definição' },
        { code: 'STEMS', label: 'Voz, bateria, baixo e teclados' },
        { code: 'MIDI', label: 'Notas e ritmo para editar' },
      ],
    },
  },
  faq: {
    title: 'Perguntas rápidas.',
    lead: 'O essencial antes de reservar seu lugar na lista de acesso antecipado.',
    items: [
      {
        question: 'Para quais sistemas o Remix Studio estará disponível?',
        answer:
          'O lançamento inicial é exclusivo para macOS, desenvolvido para aproveitar o desempenho do seu Mac. Por enquanto, não há versão prevista para Windows, Linux ou navegador.',
      },
      {
        question: 'Preciso saber produzir música para conseguir usar?',
        answer:
          'Não. Você arrasta uma música e escolhe o estilo em poucos cliques, sem abrir uma DAW. E, se você já toca como DJ ou produz, também pode ajustar seções e exportar faixas separadas e MIDI.',
      },
      {
        question: 'Quais formatos de áudio posso carregar?',
        answer: 'Você pode abrir arquivos MP3, WAV ou AIFF direto das suas pastas no Mac.',
      },
      {
        question: 'Como funciona o acesso antecipado?',
        answer:
          'Os convites serão enviados por ordem de inscrição na lista de espera. Quem entra agora recebe o aviso em primeira mão quando o acesso para macOS abrir.',
      },
    ],
  },
  waitlist: {
    panelTitle: 'Entre na lista de acesso antecipado.',
    panelLead:
      'Reserve seu lugar na lista de espera para macOS e receba o aviso assim que abrirmos o acesso.',
    batchStatus: 'Lista aberta · macOS',
    emailPlaceholder: 'voce@estudio.com',
    emailLabel: 'Seu melhor e-mail',
    submitHero: 'Entrar na lista',
    submitPanel: 'Entrar na lista',
    submitting: 'Reservando…',
    rolePrompt: 'Como você pretende usar? (opcional)',
    roles: {
      dj: 'DJ',
      producer: 'Produtor(a)',
      creator: 'Criador(a)',
    },
    emptyEmail: 'Digite seu e-mail para entrar na lista de espera.',
    invalidEmail: 'Esse e-mail não parece válido. Confira o @ e o domínio e tente novamente.',
    networkError: 'Não foi possível enviar agora. Verifique sua conexão e tente novamente.',
    retry: 'Tentar novamente',
    successTitle: 'Inscrição registrada na lista.',
    successBody: 'Avisaremos em {email} assim que o acesso antecipado para macOS abrir.',
    localSuccessTitle: 'Prévia local salva neste navegador.',
    localSuccessBody:
      'E-mail {email} registrado apenas para teste local — nenhum envio externo foi feito nesta prévia.',
    changeEmail: 'Trocar e-mail',
    removeEntry: 'Remover',
    cancelEdit: 'Cancelar',
  },
  footer: {
    tagline: 'Remixes com som de estúdio feitos para DJs, produtores e quem ama pista.',
    copyright: '© 2026 Remix Studio',
  },
}
