import type { SectionId, StyleId, TrackId, VocalMode } from '../i18n/types'

export type StepPattern = Record<TrackId, boolean[]>

export interface SectionPreset {
  bars: number
  vocalMode: VocalMode
  energy: number
  patterns: StepPattern
}

export interface StylePreset {
  id: StyleId
  bpm: number
  swing: number
  bassVoice: 'slap' | '808' | 'piano' | 'big' | 'house' | 'garage'
  bassNotes: number[]
  arrangementBars: number[]
  sections: Record<SectionId, SectionPreset>
}

function parseSteps(pattern: string): boolean[] {
  if (pattern.length !== 16) {
    throw new Error(`Expected 16-step pattern, received ${pattern.length}: "${pattern}"`)
  }
  return Array.from(pattern, (char) => char === 'x' || char === 'o')
}

export const STYLE_ORDER: StyleId[] = [
  'brazilian_bass',
  'funk',
  'piano_house',
  'big_room',
  'house',
  'uk_garage',
]

export const SECTION_ORDER: SectionId[] = ['intro', 'verso', 'build', 'drop']

export const TRACK_ORDER: TrackId[] = ['kick', 'clap', 'hat', 'bass']

export const STYLE_PRESETS: Record<StyleId, StylePreset> = {
  brazilian_bass: {
    id: 'brazilian_bass',
    bpm: 124,
    swing: 0.02,
    bassVoice: 'slap',
    bassNotes: [55, 55, 55, 55, 65.41, 65.41, 55, 55, 73.42, 73.42, 65.41, 65.41, 55, 55, 49, 55],
    arrangementBars: [84, 24, 62, 54, 86, 26, 70, 58, 88, 28, 66, 52, 86, 30, 74, 60, 84, 26, 64, 54, 90, 32, 70, 56],
    sections: {
      intro: {
        bars: 8,
        vocalMode: 'off',
        energy: 36,
        patterns: {
          kick: parseSteps('x...x...x...x...'),
          clap: parseSteps('................'),
          hat: parseSteps('..x...x...x...x.'),
          bass: parseSteps('..x.......x.....'),
        },
      },
      verso: {
        bars: 16,
        vocalMode: 'full',
        energy: 64,
        patterns: {
          kick: parseSteps('x...x...x...x...'),
          clap: parseSteps('....x.......x...'),
          hat: parseSteps('..x...x...x...x.'),
          bass: parseSteps('..x...x...x.x.x.'),
        },
      },
      build: {
        bars: 8,
        vocalMode: 'stutter',
        energy: 80,
        patterns: {
          kick: parseSteps('................'),
          clap: parseSteps('....x...x.x.xxxx'),
          hat: parseSteps('x.x.x.x.x.x.x.x.'),
          bass: parseSteps('x...x...x.......'),
        },
      },
      drop: {
        bars: 16,
        vocalMode: 'chops',
        energy: 98,
        patterns: {
          kick: parseSteps('x...x...x...x...'),
          clap: parseSteps('....x.......x...'),
          hat: parseSteps('..x...x...x.x.x.'),
          bass: parseSteps('..x.x.x...x.x.x.'),
        },
      },
    },
  },
  funk: {
    id: 'funk',
    bpm: 120,
    swing: 0.03,
    bassVoice: '808',
    bassNotes: [55, 55, 55, 55, 55, 55, 49, 49, 55, 55, 65.41, 65.41, 55, 55, 49, 49],
    arrangementBars: [92, 22, 26, 86, 24, 28, 82, 22, 34, 90, 26, 84, 24, 30, 88, 28, 92, 22, 28, 86, 26, 76, 84, 34],
    sections: {
      intro: {
        bars: 8,
        vocalMode: 'chops',
        energy: 44,
        patterns: {
          kick: parseSteps('x..x......x.....'),
          clap: parseSteps('................'),
          hat: parseSteps('x.x.x.x.x.x.x.x.'),
          bass: parseSteps('..x..x.x..x..x..'),
        },
      },
      verso: {
        bars: 16,
        vocalMode: 'full',
        energy: 72,
        patterns: {
          kick: parseSteps('x..x..x...x..x..'),
          clap: parseSteps('....x.......x...'),
          hat: parseSteps('x...x...x...x...'),
          bass: parseSteps('x..x..x...x..x..'),
        },
      },
      build: {
        bars: 4,
        vocalMode: 'stutter',
        energy: 82,
        patterns: {
          kick: parseSteps('................'),
          clap: parseSteps('....x.......x.x.'),
          hat: parseSteps('xxxxxxxxxxxxxxxx'),
          bass: parseSteps('x..x..x.x..x....'),
        },
      },
      drop: {
        bars: 16,
        vocalMode: 'full',
        energy: 98,
        patterns: {
          kick: parseSteps('x..x..x...x.x.x.'),
          clap: parseSteps('....x.......x..x'),
          hat: parseSteps('x.x.x.x.x.x.x.x.'),
          bass: parseSteps('x..x..x...x..x..'),
        },
      },
    },
  },
  piano_house: {
    id: 'piano_house',
    bpm: 124,
    swing: 0.08,
    bassVoice: 'piano',
    bassNotes: [65.41, 65.41, 65.41, 73.42, 73.42, 73.42, 82.41, 82.41, 73.42, 73.42, 65.41, 65.41, 55, 55, 65.41, 73.42],
    arrangementBars: [78, 44, 52, 76, 48, 40, 80, 46, 56, 74, 44, 78, 52, 42, 82, 50, 76, 44, 54, 78, 48, 60, 74, 48],
    sections: {
      intro: {
        bars: 8,
        vocalMode: 'off',
        energy: 42,
        patterns: {
          kick: parseSteps('x...x...x...x...'),
          clap: parseSteps('................'),
          hat: parseSteps('..x...x...x...x.'),
          bass: parseSteps('x..x..x...x.x...'),
        },
      },
      verso: {
        bars: 16,
        vocalMode: 'full',
        energy: 68,
        patterns: {
          kick: parseSteps('x...x...x...x...'),
          clap: parseSteps('....x.......x...'),
          hat: parseSteps('o.x.o.x.o.x.o.x.'),
          bass: parseSteps('x..x..x...x..x..'),
        },
      },
      build: {
        bars: 8,
        vocalMode: 'stutter',
        energy: 78,
        patterns: {
          kick: parseSteps('x...x...x.x.x...'),
          clap: parseSteps('....x...x...xxxx'),
          hat: parseSteps('..x...x...x...x.'),
          bass: parseSteps('x..x..x...x.....'),
        },
      },
      drop: {
        bars: 16,
        vocalMode: 'full',
        energy: 94,
        patterns: {
          kick: parseSteps('x...x...x...x...'),
          clap: parseSteps('....x.......x...'),
          hat: parseSteps('o.x.o.x.o.x.o.x.'),
          bass: parseSteps('x..x..x...x.x.x.'),
        },
      },
    },
  },
  big_room: {
    id: 'big_room',
    bpm: 128,
    swing: 0,
    bassVoice: 'big',
    bassNotes: [55, 55, 55, 55, 65.41, 65.41, 65.41, 65.41, 73.42, 73.42, 73.42, 73.42, 65.41, 65.41, 49, 49],
    arrangementBars: [96, 62, 74, 58, 96, 64, 78, 60, 96, 66, 76, 62, 96, 68, 80, 64, 96, 64, 76, 60, 96, 70, 82, 66],
    sections: {
      intro: {
        bars: 8,
        vocalMode: 'off',
        energy: 38,
        patterns: {
          kick: parseSteps('x...x...x...x...'),
          clap: parseSteps('................'),
          hat: parseSteps('....x.......x...'),
          bass: parseSteps('x.......x.......'),
        },
      },
      verso: {
        bars: 16,
        vocalMode: 'full',
        energy: 62,
        patterns: {
          kick: parseSteps('x...x...x...x...'),
          clap: parseSteps('....x.......x...'),
          hat: parseSteps('..x...x...x...x.'),
          bass: parseSteps('x...x...x...x...'),
        },
      },
      build: {
        bars: 8,
        vocalMode: 'stutter',
        energy: 86,
        patterns: {
          kick: parseSteps('x...x...x.x.xxxx'),
          clap: parseSteps('x.x.x.x.xxxxxxxx'),
          hat: parseSteps('..x...x...x...x.'),
          bass: parseSteps('x...x...x.......'),
        },
      },
      drop: {
        bars: 16,
        vocalMode: 'chops',
        energy: 100,
        patterns: {
          kick: parseSteps('x...x...x...x...'),
          clap: parseSteps('....x.......x...'),
          hat: parseSteps('..x...x...x...x.'),
          bass: parseSteps('x.x.x.x.x.x.x.x.'),
        },
      },
    },
  },
  house: {
    id: 'house',
    bpm: 124,
    swing: 0.04,
    bassVoice: 'house',
    bassNotes: [55, 55, 65.41, 65.41, 55, 55, 73.42, 73.42, 55, 55, 65.41, 65.41, 49, 49, 55, 55],
    arrangementBars: [80, 32, 58, 36, 82, 34, 62, 40, 80, 34, 60, 38, 84, 36, 64, 42, 80, 32, 58, 38, 82, 36, 62, 42],
    sections: {
      intro: {
        bars: 8,
        vocalMode: 'off',
        energy: 40,
        patterns: {
          kick: parseSteps('x...x...x...x...'),
          clap: parseSteps('................'),
          hat: parseSteps('..x...x...x...x.'),
          bass: parseSteps('..x.......x.....'),
        },
      },
      verso: {
        bars: 16,
        vocalMode: 'full',
        energy: 66,
        patterns: {
          kick: parseSteps('x...x...x...x...'),
          clap: parseSteps('....x.......x...'),
          hat: parseSteps('..x...x...x...x.'),
          bass: parseSteps('..x...x...x...x.'),
        },
      },
      build: {
        bars: 8,
        vocalMode: 'stutter',
        energy: 76,
        patterns: {
          kick: parseSteps('x...x...x.......'),
          clap: parseSteps('....x...x.x.x.x.'),
          hat: parseSteps('x.x.x.x.x.x.x.x.'),
          bass: parseSteps('..x...x.........'),
        },
      },
      drop: {
        bars: 16,
        vocalMode: 'full',
        energy: 92,
        patterns: {
          kick: parseSteps('x...x...x...x...'),
          clap: parseSteps('....x.......x...'),
          hat: parseSteps('x.x.x.x.x.x.x.x.'),
          bass: parseSteps('..x...x.x.x...x.'),
        },
      },
    },
  },
  uk_garage: {
    id: 'uk_garage',
    bpm: 130,
    swing: 0.12,
    bassVoice: 'garage',
    bassNotes: [55, 55, 55, 65.41, 65.41, 55, 55, 73.42, 73.42, 73.42, 65.41, 55, 49, 49, 55, 55],
    arrangementBars: [84, 24, 54, 46, 78, 30, 68, 28, 36, 82, 48, 58, 34, 72, 26, 62, 84, 28, 52, 44, 76, 36, 66, 54],
    sections: {
      intro: {
        bars: 8,
        vocalMode: 'chops',
        energy: 46,
        patterns: {
          kick: parseSteps('x.........x.....'),
          clap: parseSteps('....x.......x...'),
          hat: parseSteps('..x..x..x..x..x.'),
          bass: parseSteps('x.....x...x.....'),
        },
      },
      verso: {
        bars: 16,
        vocalMode: 'full',
        energy: 70,
        patterns: {
          kick: parseSteps('x.....x...x.....'),
          clap: parseSteps('....x.......x...'),
          hat: parseSteps('..x.x.x...x.x.x.'),
          bass: parseSteps('x.....x...x..x..'),
        },
      },
      build: {
        bars: 8,
        vocalMode: 'stutter',
        energy: 82,
        patterns: {
          kick: parseSteps('x.....x.........'),
          clap: parseSteps('....x...x..xx.xx'),
          hat: parseSteps('x.x.x.x.x.x.x.x.'),
          bass: parseSteps('x.....x.........'),
        },
      },
      drop: {
        bars: 16,
        vocalMode: 'chops',
        energy: 95,
        patterns: {
          kick: parseSteps('x.....x...x..x..'),
          clap: parseSteps('....x.......x..x'),
          hat: parseSteps('..x.x.x.o.x.x.x.'),
          bass: parseSteps('x..x..x...x..x..'),
        },
      },
    },
  },
}
