import { useLanguage } from '../i18n/LanguageContext'
import { BrandMark } from './BrandMark'

export function Footer() {
  const { locale, setLocale, t } = useLanguage()

  return (
    <footer
      data-surface="ink"
      className="safe-footer border-t-[3px] border-ink bg-ink pt-10 text-white sm:pt-12"
    >
      <div className="mx-auto flex max-w-6xl flex-col gap-6 px-4 sm:flex-row sm:items-center sm:justify-between sm:px-8">
        <div>
          <BrandMark inverted />
          <p className="mt-2.5 text-sm text-[#e4e4dc]">{t.footer.tagline}</p>
        </div>

        <div className="flex flex-wrap items-center gap-4 text-xs text-[#e4e4dc]">
          <div
            role="group"
            aria-label={t.nav.languageLabel}
            className="inline-flex border-2 border-white/30 bg-ink"
          >
            {(['pt', 'en'] as const).map((code, idx) => {
              const active = locale === code
              return (
                <button
                  key={code}
                  type="button"
                  onClick={() => setLocale(code)}
                  aria-pressed={active}
                  className={`inline-flex min-h-11 min-w-11 cursor-pointer items-center justify-center px-2.5 font-body text-xs font-extrabold uppercase transition-colors sm:min-h-9 sm:min-w-10 ${
                    idx === 1 ? 'border-l-2 border-white/30' : ''
                  } ${
                    active
                      ? 'nb-keyline-active bg-marigold text-ink'
                      : 'bg-ink text-[#e4e4dc] hover:bg-white/10'
                  }`}
                >
                  {code.toUpperCase()}
                </button>
              )
            })}
          </div>

          <span className="whitespace-nowrap font-body text-xs font-medium">
            {t.footer.copyright}
          </span>
        </div>
      </div>
    </footer>
  )
}
