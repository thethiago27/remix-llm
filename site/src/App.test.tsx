import { render, screen, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import App from './App'
import { SECTION_ORDER, STYLE_ORDER, STYLE_PRESETS, TRACK_ORDER } from './data/presets'
import { en } from './i18n/en'
import { pt } from './i18n/pt'
import { isValidEmail, submitWaitlist } from './state/waitlist'

function collectStrings(value: unknown): string[] {
  if (typeof value === 'string') return [value]
  if (Array.isArray(value)) return value.flatMap(collectStrings)
  if (value && typeof value === 'object') {
    return Object.values(value).flatMap(collectStrings)
  }
  return []
}

describe('Copy & positioning guardrails', () => {
  const forbiddenPatterns = [
    /\bc\+\+/i,
    /\bjson\b/i,
    /\bllm\b/i,
    /\bhtdemucs\b/i,
    /\bgemini\b/i,
    /\bteste a\/b\b/i,
    /\ba\/b\b/i,
    /\babx\b/i,
    /\bpipeline\b/i,
    /\bschema\b/i,
    /\bapi\b/i,
    /\brenderizar\b/i,
    /\bdiscoteca\b/i,
    /\blote 01\b/i,
    /\bbatch 01\b/i,
  ]

  it('contains zero prohibited technical jargon, A/B mentions, or invented batches in PT and EN', () => {
    const allCopy = [...collectStrings(pt), ...collectStrings(en)]
    for (const text of allCopy) {
      for (const pattern of forbiddenPatterns) {
        expect(text, `Forbidden pattern ${pattern} matched in "${text}"`).not.toMatch(pattern)
      }
    }
  })

  it('preserves the binding macOS statement and keeps footer free of macOS badges', () => {
    expect(pt.hero.macosLine).toBe(
      'Feito para macOS. Use todo o desempenho da máquina para resultados de tirar o fôlego.',
    )
    expect(pt.highlights.macos.title).toBe('Feito para macOS')
    expect(pt.highlights.macos.body).toBe(
      'Use todo o desempenho da máquina para resultados de tirar o fôlego.',
    )
    expect(pt.footer.tagline).not.toMatch(/macOS/i)
    expect(en.footer.tagline).not.toMatch(/macOS/i)
  })
})

describe('Musical presets & strict validation', () => {
  it('defines valid 16-step patterns and 24-bar waveforms for every style and section', () => {
    expect(STYLE_ORDER).toHaveLength(6)
    for (const styleId of STYLE_ORDER) {
      const preset = STYLE_PRESETS[styleId]
      expect(preset.bpm).toBeGreaterThanOrEqual(96)
      expect(preset.bpm).toBeLessThanOrEqual(148)
      expect(preset.bassNotes).toHaveLength(16)
      expect(preset.arrangementBars).toHaveLength(24)

      for (const sectionId of SECTION_ORDER) {
        const sec = preset.sections[sectionId]
        expect(sec.bars).toBeGreaterThan(0)
        for (const trackId of TRACK_ORDER) {
          expect(sec.patterns[trackId]).toHaveLength(16)
        }
      }
    }
  })

  it('rejects malformed dot patterns and accepts valid emails', () => {
    expect(isValidEmail('dj@pista.com')).toBe(true)
    expect(isValidEmail('dj@.com')).toBe(false)
    expect(isValidEmail('dj@bad..domain.com')).toBe(false)
    expect(isValidEmail('.dj@pista.com')).toBe(false)
    expect(isValidEmail('   ')).toBe(false)
  })
})

describe('Home page interactions & regressions', () => {
  beforeEach(() => {
    window.localStorage.clear()
    window.sessionStorage.clear()
  })

  it('renders in Portuguese by default, localizes navigation ARIA labels, and switches cleanly to English', async () => {
    const user = userEvent.setup()
    render(<App />)

    expect(
      screen.getByRole('heading', {
        name: /Remixes de estúdio\. Zero DAW\./i,
      }),
    ).toBeInTheDocument()
    expect(screen.getByRole('navigation', { name: 'Navegação principal' })).toBeInTheDocument()
    expect(document.documentElement.lang).toBe('pt-BR')

    const enButtons = screen.getAllByRole('button', { name: 'EN' })
    await user.click(enButtons[0])

    expect(
      screen.getByRole('heading', {
        name: /Studio remixes\. Zero DAW\./i,
      }),
    ).toBeInTheDocument()
    expect(screen.getByRole('navigation', { name: 'Primary navigation' })).toBeInTheDocument()
    expect(document.documentElement.lang).toBe('en')
    expect(window.localStorage.getItem('remix-studio-locale')).toBe('en')
  })

  it('supports fine ±1 BPM control, preserves custom BPM across section changes, and shows honest browser preview framing', async () => {
    const user = userEvent.setup()
    render(<App />)

    const deck = screen.getByRole('region', { name: /Prévia rítmica de estilos/i })
    expect(within(deck).getByText(/Prévia de bateria e baixo no navegador/i)).toBeInTheDocument()

    // Select Funk (120 BPM)
    await user.click(within(deck).getByRole('button', { name: /^Funk/i }))
    expect(within(deck).getByText('120 BPM')).toBeInTheDocument()

    // Adjust BPM by +1 -> 121 (odd tempo supported!)
    await user.click(within(deck).getByRole('button', { name: /Aumentar 1 BPM/i }))
    expect(within(deck).getByText('121 BPM')).toBeInTheDocument()

    // Switch section to Build — custom 121 BPM stays preserved!
    await user.click(within(deck).getByRole('button', { name: /^Build$/i }))
    expect(within(deck).getByText('121 BPM')).toBeInTheDocument()

    // Reset returns to 120 BPM
    await user.click(within(deck).getByRole('button', { name: /BPM padrão/i }))
    expect(within(deck).getByText('120 BPM')).toBeInTheDocument()
  })

  it('uses semantic non-nested buttons in StylesShowcase and exposes persistent Stop controls', async () => {
    const user = userEvent.setup()
    render(<App />)

    const stylesEl = document.getElementById('estilos')!
    // Headings live outside buttons
    const heading = within(stylesEl).getByRole('heading', { name: 'Piano House' })
    expect(heading.closest('button')).toBeNull()

    const playBtn = within(stylesEl).getByRole('button', { name: /Ouvir prévia: Piano House/i })
    await user.click(playBtn)

    const stopButtons = screen.getAllByRole('button', { name: /Parar som: Piano House/i })
    expect(stopButtons.length).toBeGreaterThanOrEqual(1)

    await user.click(stopButtons[0])
    expect(screen.queryByRole('button', { name: /Parar som/i })).not.toBeInTheDocument()
  })

  it('validates empty vs invalid email, keeps honest local preview wording, and lets users cancel edit or remove entry', async () => {
    const user = userEvent.setup()
    render(<App />)

    const submitButtons = screen.getAllByRole('button', { name: /^Entrar na lista$/i })
    const heroSubmit = submitButtons[1]
    await user.click(heroSubmit)
    expect(screen.getByRole('alert')).toHaveTextContent(/Digite seu e-mail para entrar na lista/i)

    const emailInputs = screen.getAllByPlaceholderText('voce@estudio.com')
    await user.type(emailInputs[0], 'dj@.com')
    await user.click(heroSubmit)
    expect(screen.getByRole('alert')).toHaveTextContent(/Esse e-mail não parece válido/i)

    await user.clear(emailInputs[0])
    await user.type(emailInputs[0], 'dj@pista.com')
    await user.click(heroSubmit)

    // Honest local-preview confirmation (never contradicts itself)
    expect(await screen.findAllByText(/Prévia local salva neste navegador/i)).toHaveLength(2)
    expect(screen.getAllByText(/dj@pista\.com/i)).toHaveLength(2)

    // Edit & cancel preserves entry
    const changeButtons = screen.getAllByRole('button', { name: /Trocar e-mail/i })
    await user.click(changeButtons[0])
    const cancelButtons = screen.getAllByRole('button', { name: /Cancelar/i })
    await user.click(cancelButtons[0])
    expect(screen.getAllByText(/dj@pista\.com/i)).toHaveLength(2)

    // Remove clears entry cleanly
    const removeButtons = screen.getAllByRole('button', { name: /Remover/i })
    await user.click(removeButtons[0])
    expect(screen.queryByText(/Prévia local salva neste navegador/i)).not.toBeInTheDocument()
  })

  it('closes mobile drawer on Escape and restores focus to the menu button', async () => {
    const user = userEvent.setup()
    render(<App />)

    const toggle = screen.getByRole('button', { name: 'Abrir menu' })
    await user.click(toggle)
    expect(screen.getByRole('navigation', { name: 'Menu móvel' })).toBeInTheDocument()

    await user.keyboard('{Escape}')
    expect(screen.queryByRole('navigation', { name: 'Menu móvel' })).not.toBeInTheDocument()
    expect(document.activeElement).toBe(toggle)
  })

  it('submits to a configured endpoint and distinguishes empty, invalid, and network failures', async () => {
    expect(await submitWaitlist({ email: '   ', role: '', locale: 'pt' })).toEqual({
      ok: false,
      reason: 'empty_email',
    })

    const mockOkFetch = vi.fn().mockResolvedValue({ ok: true }) as unknown as typeof fetch
    const okRes = await submitWaitlist(
      { email: 'dj@club.com', role: 'dj', locale: 'pt' },
      { endpoint: 'https://example.test/waitlist', fetchImpl: mockOkFetch },
    )
    expect(okRes.ok).toBe(true)
    if (okRes.ok) {
      expect(okRes.entry.delivery).toBe('remote')
    }

    const mockFailFetch = vi
      .fn()
      .mockResolvedValue({ ok: false, status: 500 }) as unknown as typeof fetch
    const failRes = await submitWaitlist(
      { email: 'dj@club.com', role: 'dj', locale: 'pt' },
      { endpoint: 'https://example.test/waitlist', fetchImpl: mockFailFetch },
    )
    expect(failRes).toEqual({ ok: false, reason: 'network_error' })
  })
})
