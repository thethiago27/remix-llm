import { useLanguage } from '../i18n/LanguageContext'

const STEP_STYLES = [
  {
    surface: undefined as 'cobalt' | undefined,
    card: 'bg-coral text-ink',
    badge: 'bg-card text-ink',
    body: 'text-ink',
    detail: 'border-ink bg-paper text-ink font-mono',
  },
  {
    surface: 'cobalt' as const,
    card: 'bg-cobalt text-white',
    badge: 'bg-marigold text-ink',
    body: 'text-cobalt-tint',
    detail: 'border-ink bg-card text-ink font-body',
  },
  {
    surface: undefined as 'cobalt' | undefined,
    card: 'bg-lime text-ink',
    badge: 'bg-card text-ink',
    body: 'text-ink',
    detail: 'border-ink bg-paper text-ink font-mono',
  },
] as const

export function HowItWorks() {
  const { t } = useLanguage()

  return (
    <section
      id="como-funciona"
      className="scroll-mt-20 mx-auto max-w-6xl px-4 pt-1 pb-12 sm:px-8 sm:pt-1 sm:pb-16"
    >
      <div className="mb-2.5 flex flex-col gap-1 md:flex-row md:items-baseline md:justify-between">
        <h2 className="font-display text-2xl leading-none font-black uppercase tracking-[-0.015em] text-ink sm:text-[1.75rem]">
          {t.howItWorks.title}
        </h2>
        <p className="max-w-[56ch] text-sm leading-snug text-ink-muted">
          {t.howItWorks.lead}
        </p>
      </div>

      {/* Flush shared-border 3-column numbered strip anchoring the bottom of the desktop fold */}
      <ol className="nb-frame grid grid-cols-1 divide-y-[2.5px] divide-ink md:grid-cols-3 md:divide-x-[2.5px] md:divide-y-0">
        {t.howItWorks.steps.map((step, idx) => {
          const palette = STEP_STYLES[idx]
          return (
            <li
              key={step.number}
              data-surface={palette.surface}
              className={`flex items-start gap-3 p-3.5 sm:p-4 ${palette.card}`}
            >
              <span
                className={`inline-flex h-9 w-10 shrink-0 items-center justify-center border-[2.5px] border-ink font-mono text-sm font-bold font-tabular ${palette.badge}`}
              >
                {step.number}
              </span>

              <div className="min-w-0 flex-1">
                <h3 className="font-display text-[1.4rem] leading-[0.96] font-black uppercase tracking-[-0.01em]">
                  {step.title}
                </h3>
                <p className={`mt-1 text-[0.8125rem] leading-snug ${palette.body}`}>
                  {step.body}
                </p>
                <span
                  className={`mt-2 inline-block border-2 px-2 py-0.5 text-[0.7rem] font-bold uppercase ${palette.detail}`}
                >
                  {step.detail}
                </span>
              </div>
            </li>
          )
        })}
      </ol>
    </section>
  )
}
