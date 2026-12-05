import { Play, Square } from 'lucide-react'
import { STYLE_ORDER, STYLE_PRESETS } from '../data/presets'
import { useLanguage } from '../i18n/LanguageContext'
import type { SectionId, StyleId } from '../i18n/types'

interface StylesShowcaseProps {
  selectedStyle: StyleId
  section: SectionId
  bpm: number
  isPlaying: boolean
  onToggleStyleInline: (style: StyleId) => void
}

export function StylesShowcase({
  selectedStyle,
  section,
  bpm,
  isPlaying,
  onToggleStyleInline,
}: StylesShowcaseProps) {
  const { t } = useLanguage()
  const playingInfo = t.stylesSection.items[selectedStyle]

  return (
    <section
      id="estilos"
      className="scroll-mt-24 border-t-[3px] border-ink py-14 sm:py-20"
    >
      <div className="mx-auto max-w-6xl px-4 sm:px-8">
        <div className="max-w-2xl">
          <h2 className="font-display text-4xl leading-[0.95] font-black uppercase tracking-[-0.02em] text-ink sm:text-5xl">
            {t.stylesSection.title}
          </h2>
          <p className="mt-2.5 text-base leading-relaxed text-ink-muted sm:text-lg">
            {t.stylesSection.lead}
          </p>
        </div>

        {/* Single flush shared-border architectural style catalog (zero repeated shadowed cards, zero non-sequential numbers) */}
        <div className="nb-frame-lg mt-8 bg-ink">
          <div className="flex flex-wrap items-center justify-between gap-2 border-b-[2.5px] border-ink bg-marigold px-4 py-3 text-ink sm:px-5">
            <p className="font-body text-xs font-bold leading-snug text-ink sm:text-[0.8125rem]">
              {t.stylesSection.synthNotice}
            </p>
            {isPlaying && (
              <span className="border-2 border-ink bg-ink px-2.5 py-0.5 font-mono text-xs font-bold uppercase text-lime font-tabular">
                {playingInfo.name} · {t.deck.sections[section]} · {bpm} BPM
              </span>
            )}
          </div>

          <ul className="grid grid-cols-1 gap-[2.5px] bg-ink md:grid-cols-2 lg:grid-cols-3">
            {STYLE_ORDER.map((id) => {
              const item = t.stylesSection.items[id]
              const active = selectedStyle === id
              const rowPlaying = active && isPlaying
              const liveBpm = active ? bpm : STYLE_PRESETS[id].bpm

              return (
                <li key={id} className="flex min-w-0">
                  <article
                    className={`flex w-full min-w-0 flex-col justify-between p-4 sm:p-5 ${
                      rowPlaying ? 'bg-lime' : active ? 'bg-marigold' : 'bg-card'
                    }`}
                  >
                    <div className="min-w-0">
                      <div className="flex items-baseline justify-between gap-2 border-b-2 border-ink pb-2.5">
                        <h3 className="font-display text-[1.75rem] font-black uppercase leading-none tracking-[-0.015em] text-ink">
                          {item.name}
                        </h3>
                        <span className="shrink-0 font-mono text-xs font-bold uppercase text-ink font-tabular">
                          {rowPlaying ? `${liveBpm} BPM` : item.bpmRange}
                        </span>
                      </div>

                      <p className="mt-2.5 text-sm leading-snug text-ink">
                        {item.signature}
                      </p>

                      {/* Foreground-tinted ink on all fills — never gray on marigold/lime */}
                      <ul className="mt-3 flex flex-wrap items-center gap-x-2 gap-y-1 font-body text-xs font-bold uppercase tracking-[0.02em] text-ink/80">
                        {item.elements.map((el, elIdx) => (
                          <li key={el} className="inline-flex items-center gap-2 whitespace-nowrap">
                            {elIdx > 0 && <span aria-hidden="true">·</span>}
                            <span>{el}</span>
                          </li>
                        ))}
                      </ul>
                    </div>

                    <div className="mt-4 border-t-2 border-ink pt-3">
                      <button
                        type="button"
                        aria-pressed={rowPlaying}
                        aria-label={`${rowPlaying ? t.stylesSection.stopRow : t.stylesSection.playRow}: ${item.name}`}
                        onClick={() => onToggleStyleInline(id)}
                        className={`inline-flex min-h-11 w-full cursor-pointer items-center justify-center gap-2 border-2 border-ink px-3 font-display text-base font-black uppercase tracking-[0.03em] transition-colors sm:min-h-10 ${
                          rowPlaying
                            ? 'nb-keyline-active bg-ink text-lime'
                            : 'bg-paper text-ink hover:bg-marigold'
                        }`}
                      >
                        {rowPlaying ? (
                          <>
                            <Square className="h-3.5 w-3.5 fill-current" aria-hidden="true" />
                            <span>{t.stylesSection.stopRow}</span>
                          </>
                        ) : (
                          <>
                            <Play className="h-3.5 w-3.5 fill-current" aria-hidden="true" />
                            <span>{t.stylesSection.playRow}</span>
                          </>
                        )}
                      </button>
                    </div>
                  </article>
                </li>
              )
            })}
          </ul>
        </div>
      </div>
    </section>
  )
}
