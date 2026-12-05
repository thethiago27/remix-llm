import { STYLE_PRESETS } from '../data/presets'
import { useLanguage } from '../i18n/LanguageContext'
import type { StyleId } from '../i18n/types'

interface FeatureBentoProps {
  selectedStyle: StyleId
  bpm: number
}

const ORIGINAL_BARS = [
  36, 68, 46, 90, 74, 38, 94, 66, 50, 86, 78, 42, 92, 62, 54, 78, 44, 84, 64, 36, 88, 70, 56, 64,
]
const VOCAL_BARS = [
  14, 58, 44, 84, 68, 18, 86, 60, 26, 78, 70, 16, 88, 58, 22, 66, 16, 76, 52, 18, 82, 62, 24, 48,
]

export function FeatureBento({ selectedStyle, bpm }: FeatureBentoProps) {
  const { t } = useLanguage()
  const preset = STYLE_PRESETS[selectedStyle]
  const styleInfo = t.stylesSection.items[selectedStyle]

  return (
    <section
      id="destaques"
      className="scroll-mt-24 border-t-[3px] border-ink py-14 sm:py-20"
    >
      <div className="mx-auto max-w-6xl px-4 sm:px-8">
        <div className="max-w-2xl">
          <h2 className="font-display text-4xl leading-[0.95] font-black uppercase tracking-[-0.02em] text-ink sm:text-5xl">
            {t.highlights.title}
          </h2>
          <p className="mt-2.5 text-base leading-relaxed text-ink-muted sm:text-lg">
            {t.highlights.lead}
          </p>
        </div>

        <div className="mt-8 grid gap-6 lg:grid-cols-12">
          {/* 1. Clean vocals — clearly labeled illustrative schematic */}
          <article className="nb-frame flex flex-col justify-between bg-card p-6 sm:p-8 lg:col-span-7">
            <div>
              <h3 className="font-display text-3xl leading-[0.98] font-black uppercase tracking-[-0.015em] text-ink sm:text-4xl">
                {t.highlights.vocals.title}
              </h3>
              <p className="mt-3 max-w-[54ch] text-[0.9375rem] leading-relaxed text-ink-muted">
                {t.highlights.vocals.body}
              </p>
            </div>

            <div className="mt-7 border-t-[2.5px] border-ink pt-5">
              <div className="mb-4 flex flex-wrap items-baseline justify-between gap-2">
                <div className="flex flex-wrap items-baseline gap-x-2 gap-y-1">
                  <span className="border-2 border-ink bg-paper px-2 py-0.5 font-body text-xs font-bold uppercase text-ink">
                    {t.highlights.vocals.diagramLabel}
                  </span>
                  <span className="font-body text-xs font-bold uppercase text-ink">
                    {t.highlights.vocals.styleTag}{' '}
                    <span className="text-cobalt">{styleInfo.name}</span>
                  </span>
                </div>
                <span className="whitespace-nowrap font-mono text-xs font-bold text-ink font-tabular">
                  {bpm} BPM
                </span>
              </div>

              <p className="sr-only">{t.highlights.vocals.signalSummary}</p>

              <div aria-hidden="true" className="space-y-3.5">
                <div className="grid gap-1.5 sm:grid-cols-[148px_1fr] sm:items-center sm:gap-4">
                  <span className="font-body text-xs font-bold uppercase text-ink-muted">
                    {t.highlights.vocals.diagramOriginal}
                  </span>
                  <div className="flex h-7 items-end gap-[3px] border-b-2 border-ink/20 pb-0.5">
                    {ORIGINAL_BARS.map((height, i) => (
                      <span
                        key={`orig-${i}`}
                        className="flex-1 bg-ink/35"
                        style={{ height: `${height}%` }}
                      />
                    ))}
                  </div>
                </div>

                <div className="grid gap-1.5 sm:grid-cols-[148px_1fr] sm:items-center sm:gap-4">
                  <span className="font-body text-xs font-bold uppercase text-ink">
                    {t.highlights.vocals.diagramVocal}
                  </span>
                  <div className="flex h-7 items-end gap-[3px] border-b-2 border-ink pb-0.5">
                    {VOCAL_BARS.map((height, i) => (
                      <span
                        key={`vox-${i}`}
                        className="flex-1 bg-coral"
                        style={{ height: `${height}%` }}
                      />
                    ))}
                  </div>
                </div>

                <div className="grid gap-1.5 sm:grid-cols-[148px_1fr] sm:items-center sm:gap-4">
                  <span className="font-body text-xs font-bold uppercase text-cobalt">
                    {t.highlights.vocals.diagramArrangement}
                  </span>
                  <div className="flex h-7 items-end gap-[3px] border-b-2 border-cobalt pb-0.5">
                    {preset.arrangementBars.map((height, i) => (
                      <span
                        key={`arr-${i}`}
                        className="flex-1 bg-cobalt transition-all duration-200"
                        style={{ height: `${height}%` }}
                      />
                    ))}
                  </div>
                </div>
              </div>
            </div>
          </article>

          {/* 2. Built for macOS — true black high-contrast block with visible electric-cobalt offset shadow (no eyebrow pill) */}
          <article
            data-surface="ink"
            className="nb-frame-ink flex flex-col justify-between bg-ink p-6 text-white sm:p-8 lg:col-span-5"
          >
            <div>
              <h3 className="font-display text-3xl leading-[0.98] font-black uppercase tracking-[-0.015em] text-white sm:text-4xl">
                {t.highlights.macos.title}
              </h3>

              <p className="mt-3 text-base leading-relaxed font-semibold text-white">
                {t.highlights.macos.body}
              </p>
            </div>

            <div className="mt-7 border-t-2 border-white/20 pt-5">
              <p className="font-body text-xs font-extrabold uppercase tracking-[0.03em] text-marigold">
                {t.highlights.macos.detail}
              </p>
              <ul className="mt-3.5 space-y-2.5 text-sm leading-snug text-[#e4e4dc]">
                {t.highlights.macos.facts.map((fact) => (
                  <li key={fact} className="flex items-start gap-2.5">
                    <span
                      aria-hidden="true"
                      className="mt-1.5 h-2 w-2 shrink-0 bg-lime"
                    />
                    <span>{fact}</span>
                  </li>
                ))}
              </ul>
            </div>
          </article>

          {/* 3. Section control — marigold block with uniformly aligned mobile spec list */}
          <article className="nb-frame flex flex-col justify-between bg-marigold p-6 text-ink sm:p-8 lg:col-span-6">
            <div>
              <h3 className="font-display text-3xl leading-[0.98] font-black uppercase tracking-[-0.015em] text-ink">
                {t.highlights.control.title}
              </h3>
              <p className="mt-3 text-[0.9375rem] leading-relaxed font-medium text-ink">
                {t.highlights.control.body}
              </p>
            </div>

            <dl className="mt-7 divide-y-2 divide-ink border-t-2 border-ink">
              {t.highlights.control.specs.map((spec) => (
                <div
                  key={spec.label}
                  className="flex flex-col gap-0.5 py-3 sm:flex-row sm:items-baseline sm:justify-between sm:gap-4"
                >
                  <dt className="font-body text-xs font-extrabold uppercase tracking-[0.03em] text-ink">
                    {spec.label}
                  </dt>
                  <dd className="text-sm font-semibold text-ink sm:text-right">
                    {spec.value}
                  </dd>
                </div>
              ))}
            </dl>
          </article>

          {/* 4. Exports — WAV, Stems, MIDI */}
          <article className="nb-frame flex flex-col justify-between bg-card p-6 text-ink sm:p-8 lg:col-span-6">
            <div>
              <h3 className="font-display text-3xl leading-[0.98] font-black uppercase tracking-[-0.015em] text-ink">
                {t.highlights.exports.title}
              </h3>
              <p className="mt-3 text-[0.9375rem] leading-relaxed text-ink-muted">
                {t.highlights.exports.body}
              </p>
            </div>

            <dl className="mt-7 divide-y-2 divide-ink border-t-2 border-ink">
              {t.highlights.exports.formats.map((format) => (
                <div
                  key={format.code}
                  className="flex items-center justify-between gap-4 py-3.5"
                >
                  <dt className="border-2 border-ink bg-cobalt px-2.5 py-0.5 font-mono text-xs font-bold uppercase tracking-[0.05em] text-white">
                    {format.code}
                  </dt>
                  <dd className="text-right text-sm font-semibold text-ink">
                    {format.label}
                  </dd>
                </div>
              ))}
            </dl>
          </article>
        </div>
      </div>
    </section>
  )
}
