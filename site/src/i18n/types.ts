export type Locale = 'pt' | 'en'

export type StyleId =
  | 'brazilian_bass'
  | 'funk'
  | 'piano_house'
  | 'big_room'
  | 'house'
  | 'uk_garage'

export type SectionId = 'intro' | 'verso' | 'build' | 'drop'

export type VocalMode = 'off' | 'full' | 'stutter' | 'chops'

export type TrackId = 'kick' | 'clap' | 'hat' | 'bass'

export type WaitlistRole = '' | 'dj' | 'producer' | 'creator'

export interface StyleCopy {
  name: string
  bpmRange: string
  mood: string
  signature: string
  elements: [string, string, string]
}

export interface Dictionary {
  meta: {
    title: string
    description: string
  }
  nav: {
    howItWorks: string
    styles: string
    highlights: string
    faq: string
    joinWaitlist: string
    onWaitlist: string
    languageLabel: string
    primaryNavLabel: string
    mobileNavLabel: string
    menuOpen: string
    menuClose: string
    skipToContent: string
    playingLabel: string
    stopAudio: string
  }
  hero: {
    titleLine1: string
    titleLine2: string
    subtitle: string
    macosLine: string
    reassurance: string
  }
  deck: {
    unitLabel: string
    previewBadge: string
    previewDisclaimer: string
    play: string
    stop: string
    standby: string
    bpmLabel: string
    decreaseBpm: string
    increaseBpm: string
    resetBpm: string
    bpmResetDone: string
    styleGroupLabel: string
    sectionGroupLabel: string
    barsSuffix: string
    metersTitle: string
    beatLabel: string
    vocalPlanLabel: string
    voices: Record<TrackId, string>
    sections: Record<SectionId, string>
    vocalModes: Record<VocalMode, string>
    audioBlocked: string
    playingAnnouncement: string
    stoppedAnnouncement: string
    bpmAnnouncement: string
  }
  howItWorks: {
    title: string
    lead: string
    steps: [
      { number: string; title: string; body: string; detail: string },
      { number: string; title: string; body: string; detail: string },
      { number: string; title: string; body: string; detail: string },
    ]
  }
  stylesSection: {
    title: string
    lead: string
    synthNotice: string
    playRow: string
    stopRow: string
    playingTag: string
    items: Record<StyleId, StyleCopy>
  }
  highlights: {
    title: string
    lead: string
    vocals: {
      title: string
      body: string
      diagramLabel: string
      diagramOriginal: string
      diagramVocal: string
      diagramArrangement: string
      styleTag: string
      signalSummary: string
    }
    macos: {
      title: string
      body: string
      detail: string
      facts: [string, string, string]
    }
    control: {
      title: string
      body: string
      specs: [
        { label: string; value: string },
        { label: string; value: string },
        { label: string; value: string },
        { label: string; value: string },
      ]
    }
    exports: {
      title: string
      body: string
      formats: [
        { code: string; label: string },
        { code: string; label: string },
        { code: string; label: string },
      ]
    }
  }
  faq: {
    title: string
    lead: string
    items: Array<{ question: string; answer: string }>
  }
  waitlist: {
    panelTitle: string
    panelLead: string
    batchStatus: string
    emailPlaceholder: string
    emailLabel: string
    submitHero: string
    submitPanel: string
    submitting: string
    rolePrompt: string
    roles: {
      dj: string
      producer: string
      creator: string
    }
    emptyEmail: string
    invalidEmail: string
    networkError: string
    retry: string
    successTitle: string
    successBody: string
    localSuccessTitle: string
    localSuccessBody: string
    changeEmail: string
    removeEntry: string
    cancelEdit: string
  }
  footer: {
    tagline: string
    copyright: string
  }
}
