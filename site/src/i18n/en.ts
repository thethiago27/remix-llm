import type { Dictionary } from './types'

export const en: Dictionary = {
  meta: {
    title: 'Remix Studio — Studio remixes on macOS. Zero DAW.',
    description:
      'Made for DJs who want exclusive remixes in minutes without opening production software, keeping original vocals clean, in time, and in key. Exclusively for macOS.',
  },
  nav: {
    howItWorks: 'How it works',
    styles: 'Styles',
    highlights: 'Highlights',
    faq: 'FAQ',
    joinWaitlist: 'Join waitlist',
    onWaitlist: 'On the list',
    languageLabel: 'Language',
    primaryNavLabel: 'Primary navigation',
    mobileNavLabel: 'Mobile navigation',
    menuOpen: 'Open menu',
    menuClose: 'Close menu',
    skipToContent: 'Skip to main content',
    playingLabel: 'Playing',
    stopAudio: 'Stop audio',
  },
  hero: {
    titleLine1: 'Studio remixes.',
    titleLine2: 'Zero DAW.',
    subtitle:
      'Made for DJs who want exclusive edits in minutes without opening production software. Drop in a track, pick a style, and keep the original vocals clean, in time, and in key.',
    macosLine:
      'Built for macOS. Harness the full performance of your machine for breathtaking results.',
    reassurance: 'One email when macOS early access opens. No spam.',
  },
  deck: {
    unitLabel: 'Interactive rhythm preview',
    previewBadge: 'Browser drum & bass preview · no vocals',
    previewDisclaimer:
      'Synthesized live in your browser to preview each groove. Final studio audio with preserved vocals runs in the macOS app.',
    play: 'Play preview',
    stop: 'Stop',
    standby: 'Standby',
    bpmLabel: 'BPM',
    decreaseBpm: 'Decrease 1 BPM',
    increaseBpm: 'Increase 1 BPM',
    resetBpm: 'Reset BPM',
    bpmResetDone: 'BPM reset',
    styleGroupLabel: 'Remix style',
    sectionGroupLabel: 'Song section',
    barsSuffix: 'bars',
    metersTitle: 'Preview output',
    beatLabel: 'Beat',
    vocalPlanLabel: 'In the app:',
    voices: {
      kick: 'Kick',
      clap: 'Clap',
      hat: 'Hi-Hat',
      bass: 'Bass',
    },
    sections: {
      intro: 'Intro',
      verso: 'Verse',
      build: 'Build',
      drop: 'Drop',
    },
    vocalModes: {
      off: 'Vocals out',
      full: 'Full vocal',
      stutter: 'Stutter vocal',
      chops: 'Vocal chops',
    },
    audioBlocked:
      'Your browser blocked playback. Tap Play preview again to enable audio.',
    playingAnnouncement: 'Playing {style} rhythm preview, {section}, at {bpm} BPM.',
    stoppedAnnouncement: 'Preview stopped.',
    bpmAnnouncement: 'Tempo set to {bpm} BPM.',
  },
  howItWorks: {
    title: 'From original track to USB in three steps.',
    lead: 'A fast studio workflow for exclusive edits between sets — without heavy DAW setup.',
    steps: [
      {
        number: '01',
        title: 'Drop your track',
        body: 'Open any MP3, WAV, or AIFF file straight from your Mac. Vocals are isolated cleanly while tempo, key, and song sections are mapped automatically.',
        detail: 'MP3 · WAV · AIFF',
      },
      {
        number: '02',
        title: 'Set the direction',
        body: 'Start with one of six club-ready styles or describe the mood you want — from dry baile funk to sunlit piano house.',
        detail: '6 styles or custom mood',
      },
      {
        number: '03',
        title: 'Refine and export',
        body: 'Adjust tempo and sections, preview just the build and drop before generating the full track, and export in full fidelity for your set or DAW.',
        detail: 'WAV · Stems · MIDI',
      },
    ],
  },
  stylesSection: {
    title: 'Six signature styles ready for the floor.',
    lead: 'Each style brings club-tuned drums, basslines, keys, and transitions.',
    synthNotice: 'Buttons below audition the browser drum & bass rhythm preview only (no vocals).',
    playRow: 'Play preview',
    stopRow: 'Stop',
    playingTag: 'Playing',
    items: {
      brazilian_bass: {
        name: 'Brazilian Bass',
        bpmRange: '120–126 BPM',
        mood: 'Punchy floor weight and snappy low end',
        signature:
          'Four-on-the-floor kick, syncopated slap bass, hooked vocal chops, and high-impact drops.',
        elements: ['Slap bass', 'Vocal chops', 'Impact drops'],
      },
      funk: {
        name: 'Funk',
        bpmRange: '120 BPM',
        mood: 'Dry, raw, heavy baile bounce',
        signature:
          'Signature tamborzão percussion, tight 808 weight, crisp breaks, and club-ready fills.',
        elements: ['Tamborzão', '808 bass', 'Baile breaks'],
      },
      piano_house: {
        name: 'Piano House',
        bpmRange: '120–126 BPM',
        mood: 'Bright, melodic, and uplifting',
        signature:
          'Syncopated piano stabs, off-beat house organ, open disco hats, and a gentle groove swing.',
        elements: ['Piano stabs', 'House organ', 'Disco swing'],
      },
      big_room: {
        name: 'Big Room',
        bpmRange: '126–130 BPM',
        mood: 'Wide-open festival energy',
        signature:
          'Anthemic intros, rising snare rolls through the build, deep drop impact, and wide synth leads.',
        elements: ['Rising builds', 'Drop impact', 'Wide leads'],
      },
      house: {
        name: 'House',
        bpmRange: '122–126 BPM',
        mood: 'Timeless, warm club groove',
        signature:
          'Full-bodied drums, crisp off-beat hats, and warm basslines made to carry any dancefloor.',
        elements: ['Warm drums', 'Off-beat hats', 'Deep groove'],
      },
      uk_garage: {
        name: 'UK Garage',
        bpmRange: '128–132 BPM',
        mood: 'Skippy, nimble 2-step rhythm',
        signature:
          'Syncopated shuffled drums, swung snare placement, and clean sub-bass weight.',
        elements: ['2-step bounce', 'Tight swing', 'Clean sub'],
      },
    },
  },
  highlights: {
    title: 'Studio craft in every detail.',
    lead: 'Designed for people who care how their music hits — from first spark to the final master on your USB or timeline.',
    vocals: {
      title: 'Clean vocals, locked in time and key',
      body: 'No muddy artifacts or robotic voices. Remix Studio keeps the original vocal natural and clear while building fresh drums, bass, keys, and transitions around it.',
      diagramLabel: 'Illustrative diagram',
      diagramOriginal: 'Original song',
      diagramVocal: 'Preserved vocals',
      diagramArrangement: 'New arrangement',
      styleTag: 'Selected style:',
      signalSummary: 'Clean separation of the original track into preserved vocals plus a beat-locked new arrangement.',
    },
    macos: {
      title: 'Built for macOS',
      body: 'Harness the full performance of your machine for breathtaking results.',
      detail: 'Built around a real Mac DJ workflow:',
      facts: [
        'Opens MP3, WAV, and AIFF straight from your local folders',
        'Quick build and drop preview before full export',
        'Exports ready for your USB stick or favorite DAW',
      ],
    },
    control: {
      title: 'Real control over every section',
      body: 'Shape the intro, verse, build, and drop. Turn on vocal chops, dial tempo in 1-BPM steps, and preview a single section before generating the full song.',
      specs: [
        { label: 'Structure', value: 'Intro · Verse · Build · Drop' },
        { label: 'Vocal role', value: 'Full vocal, stutter, or vocal chops' },
        { label: 'Tempo', value: 'Fine 1-BPM control locked to your set' },
        { label: 'Quick preview', value: 'Audition a section before full export' },
      ],
    },
    exports: {
      title: 'Ready for the club or your DAW',
      body: 'Drop the finished WAV straight into your set, or take separate stems and MIDI into your favorite production suite.',
      formats: [
        { code: 'WAV', label: 'Full-fidelity master' },
        { code: 'STEMS', label: 'Vocals, drums, bass, and keys' },
        { code: 'MIDI', label: 'Editable notes and grooves' },
      ],
    },
  },
  faq: {
    title: 'Quick answers.',
    lead: 'What to know before joining the early-access list.',
    items: [
      {
        question: 'Which platforms will Remix Studio support?',
        answer:
          "The initial release is exclusively for macOS, built around your Mac's performance. There are no plans for Windows, Linux, or a web app right now.",
      },
      {
        question: 'Do I need music production experience to use it?',
        answer:
          'Not at all. Drop a song and pick a style in a few clicks without opening a DAW — and if you DJ or produce, you can shape every section and export stems and MIDI.',
      },
      {
        question: 'Which audio formats are supported?',
        answer: 'You can drag and drop MP3, WAV, or AIFF files straight from your Mac.',
      },
      {
        question: 'How does early access work?',
        answer:
          'Invites roll out in sign-up order. Joining the waitlist now puts you first in line when macOS early access opens.',
      },
    ],
  },
  waitlist: {
    panelTitle: 'Join the early-access waitlist.',
    panelLead:
      'Reserve your spot on the macOS waitlist and hear first as soon as early access opens.',
    batchStatus: 'Waitlist open · macOS',
    emailPlaceholder: 'you@studio.com',
    emailLabel: 'Your email address',
    submitHero: 'Join waitlist',
    submitPanel: 'Join waitlist',
    submitting: 'Saving…',
    rolePrompt: 'How do you plan to use it? (optional)',
    roles: {
      dj: 'DJ',
      producer: 'Producer',
      creator: 'Creator',
    },
    emptyEmail: 'Enter your email address to join the waitlist.',
    invalidEmail: "That email doesn't look valid. Check the @ symbol and domain, then try again.",
    networkError: 'Could not submit right now. Check your connection and try again.',
    retry: 'Try again',
    successTitle: "You're on the waitlist.",
    successBody: "We'll notify {email} as soon as macOS early access opens.",
    localSuccessTitle: 'Local preview saved in this browser.',
    localSuccessBody:
      '{email} was saved locally for testing only — no remote submission occurs in preview mode.',
    changeEmail: 'Change email',
    removeEntry: 'Remove',
    cancelEdit: 'Cancel',
  },
  footer: {
    tagline: 'Studio-grade remixes made for DJs, producers, and music lovers.',
    copyright: '© 2026 Remix Studio',
  },
}
