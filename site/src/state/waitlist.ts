import type { Locale, WaitlistRole } from '../i18n/types'

export interface WaitlistEntry {
  email: string
  role: WaitlistRole
  locale: Locale
  submittedAt: string
  delivery: 'remote' | 'local'
}

export type WaitlistResult =
  | { ok: true; entry: WaitlistEntry }
  | { ok: false; reason: 'empty_email' | 'invalid_email' | 'network_error' }

const STORAGE_KEY = 'remix-studio-waitlist'
const DRAFT_KEY = 'remix-studio-waitlist-draft'
const MAX_EMAIL_LENGTH = 254

export function isValidEmail(raw: string): boolean {
  const email = raw.trim()
  if (email.length === 0 || email.length > MAX_EMAIL_LENGTH) return false
  if (email.includes('..') || /\s/.test(email)) return false
  const parts = email.split('@')
  if (parts.length !== 2) return false
  const [local, domain] = parts
  if (!local || !domain) return false
  if (local.startsWith('.') || local.endsWith('.')) return false
  if (domain.startsWith('.') || domain.endsWith('.') || !domain.includes('.')) return false
  const labels = domain.split('.')
  const tld = labels[labels.length - 1]
  if (!tld || tld.length < 2) return false
  return labels.every((label) => /^[a-z0-9](?:[a-z0-9-]*[a-z0-9])?$/i.test(label))
}

export function getWaitlistEndpoint(): string | undefined {
  const value =
    typeof import.meta !== 'undefined' ? import.meta.env?.VITE_WAITLIST_ENDPOINT : undefined
  return value && value.trim().length > 0 ? value.trim() : undefined
}

export function loadDraftEmail(): string {
  if (typeof window === 'undefined') return ''
  try {
    return window.sessionStorage.getItem(DRAFT_KEY) ?? ''
  } catch {
    return ''
  }
}

export function saveDraftEmail(value: string): void {
  if (typeof window === 'undefined') return
  try {
    if (value) {
      window.sessionStorage.setItem(DRAFT_KEY, value)
    } else {
      window.sessionStorage.removeItem(DRAFT_KEY)
    }
  } catch {
    // Ignore storage access errors.
  }
}

export function loadSavedWaitlistEntry(): WaitlistEntry | null {
  if (typeof window === 'undefined') return null
  try {
    const raw = window.localStorage.getItem(STORAGE_KEY)
    if (!raw) return null
    const parsed = JSON.parse(raw) as Partial<WaitlistEntry>
    if (typeof parsed.email === 'string' && isValidEmail(parsed.email)) {
      return {
        email: parsed.email,
        role: parsed.role ?? '',
        locale: parsed.locale === 'en' ? 'en' : 'pt',
        submittedAt: parsed.submittedAt ?? new Date().toISOString(),
        delivery: parsed.delivery === 'remote' ? 'remote' : 'local',
      }
    }
  } catch {
    // Ignore invalid storage entries.
  }
  return null
}

export function saveWaitlistEntry(entry: WaitlistEntry): void {
  if (typeof window === 'undefined') return
  try {
    window.localStorage.setItem(STORAGE_KEY, JSON.stringify(entry))
  } catch {
    // Ignore storage access errors.
  }
}

export function clearSavedWaitlistEntry(): void {
  if (typeof window === 'undefined') return
  try {
    window.localStorage.removeItem(STORAGE_KEY)
  } catch {
    // Ignore storage access errors.
  }
}

export async function submitWaitlist(
  payload: { email: string; role: WaitlistRole; locale: Locale },
  options?: { endpoint?: string; fetchImpl?: typeof fetch },
): Promise<WaitlistResult> {
  const email = payload.email.trim().toLowerCase()
  if (email.length === 0) {
    return { ok: false, reason: 'empty_email' }
  }
  if (!isValidEmail(email)) {
    return { ok: false, reason: 'invalid_email' }
  }

  const endpoint = options?.endpoint !== undefined ? options.endpoint.trim() : getWaitlistEndpoint()
  const isRemote = Boolean(endpoint && endpoint.length > 0)

  const entry: WaitlistEntry = {
    email,
    role: payload.role,
    locale: payload.locale,
    submittedAt: new Date().toISOString(),
    delivery: isRemote ? 'remote' : 'local',
  }

  if (isRemote && endpoint) {
    const fetchFn = options?.fetchImpl ?? fetch
    try {
      const response = await fetchFn(endpoint, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          Accept: 'application/json',
        },
        body: JSON.stringify(entry),
      })
      if (!response.ok) {
        return { ok: false, reason: 'network_error' }
      }
    } catch {
      return { ok: false, reason: 'network_error' }
    }
  }

  saveWaitlistEntry(entry)
  saveDraftEmail('')
  return { ok: true, entry }
}
