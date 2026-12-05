import { Minus, Play, Plus, RotateCcw, Square } from 'lucide-react'
import { useMemo } from 'react'
import type { VoiceTriggerMap } from '../audio/grooveEngine'
import {
  SECTION_ORDER,
  STYLE_ORDER,
  STYLE_PRESETS,
  TRACK_ORDER,
} from '../data/presets'
import { useLanguage } from '../i18n/LanguageContext'
import type { SectionId, StyleId, TrackId } from '../i18n/types'

export const MIN_BPM = 96
export const MAX_BPM = 148

interface StudioDeckProps {
  selectedStyle: StyleId
  section: SectionId
  bpm: number
  isPlaying: boolean
  activeStep: number
  voiceTriggers: VoiceTriggerMap
  audioBlocked: boolean
  bpmJustReset: boolean
  onSelectStyle: (style: StyleId) => void
  onSelectSection: (section: SectionId) => void
  onAdjustBpm: (delta: number) => void
  onResetBpm: () => void
  onTogglePlay: () => void
  onToggleStylePlay: (style: StyleId) => void
}

const BEATS = [0, 1, 2, 3]

export function StudioDeck({
  selectedStyle,
  section,
  bpm,
  isPlaying,
  activeStep,
  voiceTriggers,
  audioBlocked,
  bpmJustReset,
  onSelectSection,
  onAdjustBpm,
  onResetBpm,
  onTogglePlay,
  onToggleStylePlay,
}: StudioDeckProps) {
  const { t } = useLanguage()
  const preset = STYLE_PRESETS[selectedStyle]
  const sectionPreset = preset.sections[section]
  const isCustomBpm = bpm !== preset.bpm
  const activeBeat = isPlaying && activeStep >= 0 ? Math.floor(activeStep / 4) : -1

  // Resting bars stay flat at baseline; live bars trigger per actual synth hit.
  const voiceLevels = useMemo(() => {
    const computeLevel = (track: TrackId): number => {
      if (!isPlaying || activeStep < 0) return 10
      const hasHits = sectionPreset.patterns[track].some(Boolean)
      if (!hasHits) return 10
      if (voiceTriggers[track]) {
        return track === 'hat' ? 76 : 94
      }
      return 22
    }

    return TRACK_ORDER.map((track) => ({
      track,
      label: t.deck.voices[track],
      value: computeLevel(track),
      triggered: isPlaying && voiceTriggers[track],
    }))
  }, [activeStep, isPlaying, sectionPreset.patterns, t.deck.voices, voiceTriggers])

  return (
    <section
      id="mesa-interativa"
      data-surface="cobalt"
      aria-label={t.deck.unitLabel}
      className="nb-frame-lg flex flex-col justify-between bg-cobalt p-4 text-white sm:p-5"
    >
      <div>
        {/* Top bar: selected style display title + commanding Play/Stop CTA (no stacked eyebrow) */}
        <div className="flex flex-col gap-2.5 border-b-[2.5px] border-ink pb-3 sm:flex-row sm:items-center sm:justify-between">
          <p className="font-display text-[1.95rem] font-black uppercase leading-none tracking-[0.01em] text-white">
            {t.stylesSection.items[selectedStyle].name}
          </p>

          <button
            type="button"
            onClick={onTogglePlay}
            aria-pressed={isPlaying}
            data-sunk={isPlaying ? 'true' : undefined}
            className={`nb-btn inline-flex min-h-11 w-full shrink-0 cursor-pointer items-center justify-center gap-2 whitespace-nowrap px-4 font-display text-[1.0625rem] font-black uppercase tracking-[0.03em] sm:w-auto ${
              isPlaying ? 'bg-lime text-ink' : 'bg-marigold text-ink'
            }`}
          >
            {isPlaying ? (
              <>
                <Square className="h-3.5 w-3.5 fill-current" aria-hidden="true" />
                <span>{t.deck.stop}</span>
              </>
            ) : (
              <>
                <Play className="h-3.5 w-3.5 fill-current" aria-hidden="true" />
                <span>{t.deck.play}</span>
              </>
            )}
          </button>
        </div>

        {/* Fine ±1 BPM stepper + section bar-count readout (no nested offset shadows) */}
        <div className="mt-2.5 flex flex-wrap items-center justify-between gap-2">
          <div className="flex flex-wrap items-center gap-2">
            <div className="inline-flex items-center border-[2.5px] border-ink bg-card text-ink">
              <button
                type="button"
                onClick={() => onAdjustBpm(-1)}
                disabled={bpm <= MIN_BPM}
                aria-label={t.deck.decreaseBpm}
                className="inline-flex h-11 w-11 cursor-pointer items-center justify-center border-r-[2.5px] border-ink bg-paper text-ink hover:bg-marigold disabled:cursor-not-allowed disabled:opacity-40 sm:h-9 sm:w-9"
              >
                <Minus className="h-4 w-4 stroke-[2.5]" />
              </button>
              <span className="whitespace-nowrap px-3 font-mono text-xs font-bold text-ink font-tabular">
                {bpm} {t.deck.bpmLabel}
              </span>
              <button
                type="button"
                onClick={() => onAdjustBpm(1)}
                disabled={bpm >= MAX_BPM}
                aria-label={t.deck.increaseBpm}
                className="inline-flex h-11 w-11 cursor-pointer items-center justify-center border-l-[2.5px] border-ink bg-paper text-ink hover:bg-marigold disabled:cursor-not-allowed disabled:opacity-40 sm:h-9 sm:w-9"
              >
                <Plus className="h-4 w-4 stroke-[2.5]" />
              </button>
            </div>

            {isCustomBpm && (
              <button
                type="button"
                onClick={onResetBpm}
                className="inline-flex min-h-11 cursor-pointer items-center gap-1.5 border-[2.5px] border-ink bg-card px-2.5 font-body text-xs font-extrabold uppercase text-ink hover:bg-marigold sm:min-h-9"
              >
                <RotateCcw className="h-3.5 w-3.5" aria-hidden="true" />
                <span>{t.deck.resetBpm}</span>
              </button>
            )}

            {bpmJustReset && !isCustomBpm && (
              <span className="border-2 border-ink bg-lime px-2.5 py-1 font-body text-xs font-extrabold uppercase text-ink">
                {t.deck.bpmResetDone}
              </span>
            )}
          </div>

          <span className="whitespace-nowrap font-mono text-xs font-semibold uppercase text-cobalt-tint font-tabular">
            {t.deck.sections[section]} · {sectionPreset.bars} {t.deck.barsSuffix}
          </span>
        </div>

        {audioBlocked && (
          <p
            role="alert"
            className="mt-2.5 border-2 border-ink bg-marigold px-3 py-2 text-xs font-bold text-ink"
          >
            {t.deck.audioBlocked}
          </p>
        )}

        {/* Flush shared-border 6-style rack grid (no nested shadows, no non-sequential numbers) */}
        <ul
          aria-label={t.deck.styleGroupLabel}
          className="mt-2.5 grid grid-cols-1 gap-[2.5px] border-[2.5px] border-ink bg-ink sm:grid-cols-2"
        >
          {STYLE_ORDER.map((id) => {
            const active = selectedStyle === id
            const rowPlaying = active && isPlaying
            const info = t.stylesSection.items[id]
            return (
              <li key={id} className="min-w-0">
                <button
                  type="button"
                  aria-pressed={active}
                  onClick={() => onToggleStylePlay(id)}
                  className={`flex min-h-11 w-full cursor-pointer items-center justify-between gap-2 px-3 py-1.5 text-left transition-colors sm:min-h-10 ${
                    rowPlaying
                      ? 'nb-keyline-active bg-lime text-ink'
                      : active
                        ? 'nb-keyline-active bg-marigold text-ink'
                        : 'bg-card text-ink hover:bg-paper'
                  }`}
                >
                  <span className="truncate font-display text-[1.0625rem] font-extrabold uppercase leading-none">
                    {info.name}
                  </span>
                  <span className="inline-flex shrink-0 items-center gap-1 font-mono text-xs font-bold font-tabular">
                    {rowPlaying ? (
                      <Square className="h-3 w-3 fill-current" aria-hidden="true" />
                    ) : (
                      <Play className="h-3 w-3 fill-current" aria-hidden="true" />
                    )}
                    <span>{STYLE_PRESETS[id].bpm}</span>
                  </span>
                </button>
              </li>
            )
          })}
        </ul>

        {/* 4 arrangement moments with visible "No app:" vocal plan (flush bar, no nested shadows) */}
        <div className="mt-2.5">
          <div className="mb-1.5 flex flex-wrap items-center justify-between gap-2">
            <span className="font-body text-xs font-bold uppercase tracking-[0.03em] text-cobalt-tint">
              {t.deck.sectionGroupLabel}
            </span>
            <span className="font-body text-xs font-bold text-white">
              {t.deck.vocalPlanLabel} {t.deck.vocalModes[sectionPreset.vocalMode]}
            </span>
          </div>

          <div
            role="group"
            aria-label={t.deck.sectionGroupLabel}
            className="grid grid-cols-2 gap-[2.5px] border-[2.5px] border-ink bg-ink sm:grid-cols-4"
          >
            {SECTION_ORDER.map((secId) => {
              const active = section === secId
              return (
                <button
                  key={secId}
                  type="button"
                  aria-pressed={active}
                  onClick={() => onSelectSection(secId)}
                  className={`flex min-h-11 cursor-pointer items-center justify-center px-2 py-1.5 text-center transition-colors sm:min-h-9 ${
                    active
                      ? 'nb-keyline-active bg-marigold text-ink'
                      : 'bg-card text-ink hover:bg-paper'
                  }`}
                >
                  <span className="font-display text-lg font-black uppercase leading-none">
                    {t.deck.sections[secId]}
                  </span>
                </button>
              )
            })}
          </div>
        </div>
      </div>

      {/* Live 4-voice synth output strip (true black frame, flat at standby) */}
      <div
        data-surface="ink"
        className="mt-2.5 border-[2.5px] border-ink bg-ink p-2.5 text-white"
      >
        <div className="flex items-center justify-between gap-2">
          <span className="font-body text-xs font-bold uppercase tracking-[0.03em] text-paper">
            {t.deck.metersTitle} · {isPlaying ? t.nav.playingLabel : t.deck.standby}
          </span>
          <div className="flex items-center gap-1.5" aria-hidden="true">
            {BEATS.map((beatIdx) => (
              <span
                key={beatIdx}
                className={`h-2.5 w-4 border border-white/25 transition-colors ${
                  activeBeat === beatIdx ? 'border-lime bg-lime' : 'bg-white/10'
                }`}
              />
            ))}
          </div>
        </div>

        <div className="mt-2 grid grid-cols-4 gap-2">
          {voiceLevels.map((meter) => (
            <div key={meter.track} className="flex flex-col items-center gap-1">
              <div className="flex h-8 w-full items-end border border-white/20 bg-white/5 p-0.5">
                <div
                  className={`nb-meter-bar w-full ${
                    meter.triggered
                      ? 'bg-lime'
                      : isPlaying
                        ? 'bg-marigold'
                        : 'bg-white/25'
                  }`}
                  style={{ height: `${meter.value}%` }}
                />
              </div>
              <span className="font-body text-[0.7rem] font-semibold text-paper">
                {meter.label}
              </span>
            </div>
          ))}
        </div>
      </div>

      {/* Bottom honest browser-preview status bar (replaces stacked eyebrow) */}
      <div className="mt-2.5 border-t-2 border-white/25 pt-2">
        <p className="font-body text-xs font-bold text-white">{t.deck.previewBadge}</p>
        <p className="mt-0.5 font-body text-[0.75rem] leading-snug text-cobalt-tint">
          {t.deck.previewDisclaimer}
        </p>
      </div>
    </section>
  )
}
