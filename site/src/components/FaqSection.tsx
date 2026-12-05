import { Minus, Plus } from 'lucide-react'
import { useState } from 'react'
import { useLanguage } from '../i18n/LanguageContext'

export function FaqSection() {
  const { t } = useLanguage()
  const [openIndices, setOpenIndices] = useState<Set<number>>(() => new Set([0]))

  const toggleIndex = (idx: number) => {
    setOpenIndices((prev) => {
      const next = new Set(prev)
      if (next.has(idx)) {
        next.delete(idx)
      } else {
        next.add(idx)
      }
      return next
    })
  }

  return (
    <section
      id="duvidas"
      className="scroll-mt-24 border-t-[3px] border-ink py-14 sm:py-20"
    >
      <div className="mx-auto grid max-w-6xl gap-8 px-4 sm:px-8 lg:grid-cols-[320px_1fr] lg:gap-14">
        <div>
          <h2 className="font-display text-4xl leading-[0.95] font-black uppercase tracking-[-0.02em] text-ink sm:text-5xl">
            {t.faq.title}
          </h2>
          <p className="mt-3 text-base leading-relaxed text-ink-muted">
            {t.faq.lead}
          </p>
        </div>

        {/* Flush shared-border architectural accordion */}
        <div className="nb-frame divide-y-[2.5px] divide-ink bg-card">
          {t.faq.items.map((item, idx) => {
            const isOpen = openIndices.has(idx)
            const panelId = `faq-answer-${idx}`
            return (
              <div key={item.question}>
                <button
                  type="button"
                  aria-expanded={isOpen}
                  aria-controls={panelId}
                  onClick={() => toggleIndex(idx)}
                  className={`group flex min-h-14 w-full cursor-pointer items-center justify-between gap-4 px-5 py-4 text-left transition-colors ${
                    isOpen
                      ? 'nb-keyline-active bg-marigold'
                      : 'bg-card hover:bg-paper'
                  }`}
                >
                  <span className="font-display text-2xl font-extrabold uppercase leading-tight text-ink group-hover:text-cobalt">
                    {item.question}
                  </span>
                  <span
                    aria-hidden="true"
                    className="inline-flex h-9 w-9 shrink-0 items-center justify-center border-2 border-ink bg-card text-ink"
                  >
                    {isOpen ? (
                      <Minus className="h-4 w-4 stroke-[2.5]" />
                    ) : (
                      <Plus className="h-4 w-4 stroke-[2.5]" />
                    )}
                  </span>
                </button>

                {isOpen && (
                  <div id={panelId} className="border-t-2 border-ink bg-card px-5 py-5">
                    <p className="max-w-[64ch] text-[0.9375rem] leading-relaxed text-ink-muted">
                      {item.answer}
                    </p>
                  </div>
                )}
              </div>
            )
          })}
        </div>
      </div>
    </section>
  )
}
