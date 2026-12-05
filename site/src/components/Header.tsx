import { Check, Menu, Square, X } from 'lucide-react'
import { useEffect, useRef, useState } from 'react'
import { useLanguage } from '../i18n/LanguageContext'
import type { Locale, StyleId } from '../i18n/types'
import { BrandMark } from './BrandMark'

interface HeaderProps {
  activeSectionId: string
  onJumpToWaitlist: () => void
  isConfirmed: boolean
  isPlaying: boolean
  playingStyle: StyleId
  onStopAudio: () => void
}

function LanguageSwitch({
  locale,
  onChange,
  label,
}: {
  locale: Locale
  onChange: (next: Locale) => void
  label: string
}) {
  return (
    <div
      role="group"
      aria-label={label}
      className="inline-flex border-[2.5px] border-ink bg-card"
    >
      {(['pt', 'en'] as const).map((code, idx) => {
        const active = locale === code
        return (
          <button
            key={code}
            type="button"
            onClick={() => onChange(code)}
            aria-pressed={active}
            className={`inline-flex min-h-11 min-w-11 cursor-pointer items-center justify-center px-2.5 font-body text-xs font-extrabold uppercase tracking-[0.04em] transition-colors sm:min-h-9 sm:min-w-10 ${
              idx === 1 ? 'border-l-[2.5px] border-ink' : ''
            } ${
              active
                ? 'nb-keyline-active bg-marigold text-ink'
                : 'bg-card text-ink-muted hover:bg-paper hover:text-ink'
            }`}
          >
            {code.toUpperCase()}
          </button>
        )
      })}
    </div>
  )
}

export function Header({
  activeSectionId,
  onJumpToWaitlist,
  isConfirmed,
  isPlaying,
  playingStyle,
  onStopAudio,
}: HeaderProps) {
  const { locale, setLocale, t } = useLanguage()
  const [menuOpen, setMenuOpen] = useState(false)
  const headerRef = useRef<HTMLElement | null>(null)
  const menuButtonRef = useRef<HTMLButtonElement | null>(null)

  const navItems = [
    { id: 'como-funciona', href: '#como-funciona', label: t.nav.howItWorks },
    { id: 'estilos', href: '#estilos', label: t.nav.styles },
    { id: 'destaques', href: '#destaques', label: t.nav.highlights },
    { id: 'duvidas', href: '#duvidas', label: t.nav.faq },
  ]

  useEffect(() => {
    if (!menuOpen) return

    const handleKeyDown = (event: KeyboardEvent) => {
      if (event.key === 'Escape') {
        setMenuOpen(false)
        menuButtonRef.current?.focus()
      }
    }

    const handlePointerDown = (event: PointerEvent) => {
      if (headerRef.current && !headerRef.current.contains(event.target as Node)) {
        setMenuOpen(false)
      }
    }

    document.addEventListener('keydown', handleKeyDown)
    document.addEventListener('pointerdown', handlePointerDown)
    return () => {
      document.removeEventListener('keydown', handleKeyDown)
      document.removeEventListener('pointerdown', handlePointerDown)
    }
  }, [menuOpen])

  return (
    <header
      ref={headerRef}
      className="nb-paper-surface sticky top-0 z-40 border-b-[3px] border-ink"
    >
      <div className="mx-auto flex min-h-[60px] max-w-6xl items-center justify-between gap-3 px-4 py-1.5 sm:px-8">
        <a
          href="#top"
          className="inline-flex min-h-11 shrink-0 items-center whitespace-nowrap focus-visible:outline-offset-4"
        >
          <BrandMark />
        </a>

        {/* Joined brutalist nav bar with detached lime highlight on active section */}
        <nav
          aria-label={t.nav.primaryNavLabel}
          className="hidden border-[2.5px] border-ink bg-card shadow-[4px_4px_0_#0B0B0C] lg:flex"
        >
          {navItems.map((item, idx) => {
            const active = activeSectionId === item.id
            return (
              <a
                key={item.href}
                href={item.href}
                aria-current={active ? 'location' : undefined}
                className={`inline-flex h-10 items-center whitespace-nowrap px-4 font-display text-[1.0625rem] font-extrabold uppercase tracking-[0.03em] transition-colors ${
                  idx > 0 ? 'border-l-[2.5px] border-ink' : ''
                } ${
                  active
                    ? 'nb-keyline-active bg-lime text-ink'
                    : 'bg-card text-ink hover:bg-marigold'
                }`}
              >
                {item.label}
              </a>
            )
          })}
        </nav>

        <div className="flex shrink-0 items-center gap-2">
          {/* Desktop inline Stop pill when playing */}
          {isPlaying && (
            <button
              type="button"
              onClick={onStopAudio}
              aria-label={`${t.nav.stopAudio}: ${t.stylesSection.items[playingStyle].name}`}
              className="nb-btn hidden min-h-9 cursor-pointer items-center gap-2 bg-lime px-3 font-display text-base font-black uppercase tracking-[0.03em] text-ink sm:inline-flex"
            >
              <Square className="h-3 w-3 fill-current" aria-hidden="true" />
              <span className="whitespace-nowrap">{t.deck.stop}</span>
            </button>
          )}

          <LanguageSwitch
            locale={locale}
            onChange={setLocale}
            label={t.nav.languageLabel}
          />

          <button
            type="button"
            onClick={onJumpToWaitlist}
            className={`nb-btn hidden min-h-10 shrink-0 cursor-pointer items-center gap-1.5 whitespace-nowrap px-4 font-display text-[1.0625rem] font-black uppercase tracking-[0.03em] sm:inline-flex ${
              isConfirmed ? 'bg-lime text-ink' : 'bg-coral text-ink'
            }`}
          >
            {isConfirmed && <Check className="h-3.5 w-3.5 stroke-[3]" aria-hidden="true" />}
            <span>{isConfirmed ? t.nav.onWaitlist : t.nav.joinWaitlist}</span>
          </button>

          <button
            ref={menuButtonRef}
            type="button"
            onClick={() => setMenuOpen((prev) => !prev)}
            aria-expanded={menuOpen}
            aria-label={menuOpen ? t.nav.menuClose : t.nav.menuOpen}
            className="nb-btn inline-flex h-11 w-11 shrink-0 cursor-pointer items-center justify-center bg-card text-ink lg:hidden"
          >
            {menuOpen ? <X className="h-5 w-5" /> : <Menu className="h-5 w-5" />}
          </button>
        </div>
      </div>

      {/* Dedicated mobile audio transport ribbon — prevents header overflow at 320px–390px */}
      {isPlaying && (
        <div
          data-surface="ink"
          className="border-t-[2.5px] border-ink bg-ink text-white sm:hidden"
        >
          <div className="mx-auto flex max-w-6xl items-center justify-between gap-3 px-4 py-2">
            <span className="truncate font-body text-xs font-bold uppercase tracking-[0.03em] text-lime">
              {t.nav.playingLabel}: {t.stylesSection.items[playingStyle].name}
            </span>
            <button
              type="button"
              onClick={onStopAudio}
              aria-label={`${t.nav.stopAudio}: ${t.stylesSection.items[playingStyle].name}`}
              className="inline-flex min-h-11 shrink-0 cursor-pointer items-center gap-1.5 border-2 border-lime bg-lime px-3.5 font-display text-base font-black uppercase tracking-[0.03em] text-ink"
            >
              <Square className="h-3 w-3 fill-current" aria-hidden="true" />
              <span>{t.deck.stop}</span>
            </button>
          </div>
        </div>
      )}

      {menuOpen && (
        <div className="border-t-[2.5px] border-ink bg-card px-4 py-4 lg:hidden">
          <nav aria-label={t.nav.mobileNavLabel} className="flex flex-col gap-2">
            {navItems.map((item) => {
              const active = activeSectionId === item.id
              return (
                <a
                  key={item.href}
                  href={item.href}
                  aria-current={active ? 'location' : undefined}
                  onClick={() => setMenuOpen(false)}
                  className={`flex min-h-11 items-center border-2 border-ink px-3.5 font-display text-lg font-extrabold uppercase tracking-[0.03em] ${
                    active
                      ? 'nb-keyline-active bg-lime text-ink'
                      : 'bg-paper text-ink hover:bg-marigold'
                  }`}
                >
                  {item.label}
                </a>
              )
            })}
            <button
              type="button"
              onClick={() => {
                setMenuOpen(false)
                onJumpToWaitlist()
              }}
              className={`nb-btn mt-1 flex min-h-11 w-full cursor-pointer items-center justify-center gap-2 font-display text-lg font-black uppercase tracking-[0.03em] ${
                isConfirmed ? 'bg-lime text-ink' : 'bg-coral text-ink'
              }`}
            >
              {isConfirmed && <Check className="h-4 w-4 stroke-[3]" aria-hidden="true" />}
              <span>{isConfirmed ? t.nav.onWaitlist : t.nav.joinWaitlist}</span>
            </button>
          </nav>
        </div>
      )}
    </header>
  )
}
