import { ArrowRight, Check, Loader2, RotateCcw } from 'lucide-react'
import { useId, useRef, useState, type FormEvent, type RefObject } from 'react'
import { useLanguage } from '../i18n/LanguageContext'
import type { WaitlistRole } from '../i18n/types'
import { submitWaitlist, type WaitlistEntry } from '../state/waitlist'

interface WaitlistFormProps {
  variant: 'hero' | 'panel'
  draftEmail: string
  onDraftEmailChange: (value: string) => void
  selectedRole: WaitlistRole
  onSelectRole: (role: WaitlistRole) => void
  confirmedEntry: WaitlistEntry | null
  isEditingConfirmed: boolean
  onStartEditConfirmed: () => void
  onCancelEditConfirmed: () => void
  onConfirmed: (entry: WaitlistEntry) => void
  onRemoveEntry: () => void
  inputRef?: RefObject<HTMLInputElement | null>
}

const ROLE_KEYS: Array<Exclude<WaitlistRole, ''>> = ['dj', 'producer', 'creator']

export function WaitlistForm({
  variant,
  draftEmail,
  onDraftEmailChange,
  selectedRole,
  onSelectRole,
  confirmedEntry,
  isEditingConfirmed,
  onStartEditConfirmed,
  onCancelEditConfirmed,
  onConfirmed,
  onRemoveEntry,
  inputRef,
}: WaitlistFormProps) {
  const { locale, t } = useLanguage()
  const inputId = useId()
  const errorId = useId()
  const roleGroupLabelId = useId()
  const localInputRef = useRef<HTMLInputElement | null>(null)
  const resolvedInputRef = inputRef ?? localInputRef

  const [status, setStatus] = useState<'idle' | 'submitting' | 'error'>('idle')
  const [errorReason, setErrorReason] = useState<
    'empty_email' | 'invalid_email' | 'network_error' | null
  >(null)

  const submitCurrent = async () => {
    setStatus('submitting')
    setErrorReason(null)

    const result = await submitWaitlist({
      email: draftEmail,
      role: selectedRole,
      locale,
    })

    if (result.ok) {
      setStatus('idle')
      onConfirmed(result.entry)
      return
    }

    setStatus('error')
    setErrorReason(result.reason)
  }

  const handleSubmit = async (event: FormEvent<HTMLFormElement>) => {
    event.preventDefault()
    await submitCurrent()
  }

  const handleEditClick = () => {
    setErrorReason(null)
    setStatus('idle')
    onStartEditConfirmed()
    window.setTimeout(() => {
      resolvedInputRef.current?.focus()
      resolvedInputRef.current?.select()
    }, 0)
  }

  const handleCancelClick = () => {
    setErrorReason(null)
    setStatus('idle')
    onCancelEditConfirmed()
  }

  const errorMessage =
    errorReason === 'empty_email'
      ? t.waitlist.emptyEmail
      : errorReason === 'invalid_email'
        ? t.waitlist.invalidEmail
        : errorReason === 'network_error'
          ? t.waitlist.networkError
          : null

  if (confirmedEntry && !isEditingConfirmed) {
    const isLocal = confirmedEntry.delivery === 'local'
    const title = isLocal ? t.waitlist.localSuccessTitle : t.waitlist.successTitle
    const body = (isLocal ? t.waitlist.localSuccessBody : t.waitlist.successBody).replace(
      '{email}',
      confirmedEntry.email,
    )

    return (
      <div
        role="status"
        aria-live="polite"
        className="border-[2.5px] border-ink bg-card p-3.5 text-ink"
      >
        <div className="flex items-start gap-3">
          <span
            aria-hidden="true"
            className="mt-0.5 inline-flex h-7 w-7 shrink-0 items-center justify-center border-2 border-ink bg-lime text-ink"
          >
            <Check className="h-4 w-4 stroke-[3]" />
          </span>
          <div className="min-w-0 flex-1">
            <p className="font-display text-xl font-black uppercase leading-tight text-ink">
              {title}
            </p>
            <p className="mt-1 text-sm leading-snug text-ink-muted [overflow-wrap:anywhere]">
              {body}
            </p>
            <div className="mt-2.5 flex flex-wrap items-center gap-3">
              <button
                type="button"
                onClick={handleEditClick}
                className="inline-flex min-h-11 cursor-pointer items-center font-body text-xs font-extrabold uppercase text-ink underline decoration-2 hover:text-cobalt sm:min-h-8"
              >
                {t.waitlist.changeEmail}
              </button>
              <button
                type="button"
                onClick={onRemoveEntry}
                className="inline-flex min-h-11 cursor-pointer items-center font-body text-xs font-bold uppercase text-ink-muted underline hover:text-error sm:min-h-8"
              >
                {t.waitlist.removeEntry}
              </button>
            </div>
          </div>
        </div>
      </div>
    )
  }

  const isOnCobalt = variant === 'panel'
  const isHero = variant === 'hero'

  return (
    <form onSubmit={handleSubmit} noValidate className="w-full">
      {/* Pre-submit optional role selection in both Hero (compact inline) and Panel — flush segmented bar with zero nested shadows */}
      <div
        className={
          isHero
            ? 'mb-2.5 flex flex-wrap items-center gap-x-3 gap-y-1.5'
            : 'mb-3'
        }
      >
        <p
          id={roleGroupLabelId}
          className={`font-body text-xs font-bold uppercase tracking-[0.03em] ${
            isHero ? '' : 'mb-2'
          } ${isOnCobalt ? 'text-cobalt-tint' : 'text-ink'}`}
        >
          {t.waitlist.rolePrompt}
        </p>
        <div
          role="group"
          aria-labelledby={roleGroupLabelId}
          className="inline-flex flex-wrap gap-[2.5px] border-[2.5px] border-ink bg-ink"
        >
          {ROLE_KEYS.map((key) => {
            const selected = selectedRole === key
            return (
              <button
                key={key}
                type="button"
                aria-pressed={selected}
                onClick={() => onSelectRole(selected ? '' : key)}
                className={`inline-flex min-h-11 cursor-pointer items-center px-3 font-body text-xs font-extrabold uppercase tracking-[0.02em] transition-colors sm:min-h-8 ${
                  selected
                    ? 'nb-keyline-active bg-lime text-ink'
                    : 'bg-card text-ink hover:bg-paper'
                }`}
              >
                {t.waitlist.roles[key]}
              </button>
            )
          })}
        </div>
      </div>

      <label
        htmlFor={inputId}
        className={`mb-1 block font-body text-xs font-bold uppercase tracking-[0.03em] ${
          isOnCobalt ? 'text-white' : 'text-ink'
        }`}
      >
        {t.waitlist.emailLabel}
      </label>

      <div className="flex flex-col gap-2 sm:flex-row">
        <input
          ref={resolvedInputRef}
          id={inputId}
          type="email"
          name="email"
          maxLength={254}
          autoComplete="email"
          inputMode="email"
          value={draftEmail}
          onChange={(e) => {
            onDraftEmailChange(e.target.value)
            if (errorReason) {
              setErrorReason(null)
              setStatus('idle')
            }
          }}
          placeholder={t.waitlist.emailPlaceholder}
          aria-invalid={errorMessage ? 'true' : 'false'}
          aria-describedby={errorMessage ? errorId : undefined}
          className={`nb-input h-11 w-full shrink-0 px-3.5 text-base text-ink placeholder:text-ink-muted/85 sm:h-12 sm:flex-1 sm:text-[0.9375rem] ${
            errorMessage ? 'border-error bg-error-bg' : 'bg-card'
          }`}
        />

        <div className="flex gap-2">
          <button
            type="submit"
            disabled={status === 'submitting'}
            aria-busy={status === 'submitting'}
            className="nb-btn inline-flex h-11 min-w-[178px] flex-1 shrink-0 cursor-pointer items-center justify-center gap-2 whitespace-nowrap bg-coral px-5 font-display text-[1.125rem] font-black uppercase tracking-[0.03em] text-ink disabled:cursor-not-allowed disabled:opacity-75 sm:h-12 sm:flex-none"
          >
            <span>
              {status === 'submitting'
                ? t.waitlist.submitting
                : variant === 'hero'
                  ? t.waitlist.submitHero
                  : t.waitlist.submitPanel}
            </span>
            {status === 'submitting' ? (
              <Loader2 className="h-4 w-4 animate-spin" aria-hidden="true" />
            ) : (
              <ArrowRight className="h-4 w-4 stroke-[2.5]" aria-hidden="true" />
            )}
          </button>

          {isEditingConfirmed && (
            <button
              type="button"
              onClick={handleCancelClick}
              className="nb-btn inline-flex h-11 shrink-0 cursor-pointer items-center justify-center bg-card px-4 font-display text-base font-extrabold uppercase tracking-[0.03em] text-ink sm:h-12"
            >
              {t.waitlist.cancelEdit}
            </button>
          )}
        </div>
      </div>

      {errorMessage && (
        <div
          id={errorId}
          role="alert"
          className="mt-2 flex flex-wrap items-center gap-x-3 gap-y-1 border-2 border-error bg-error-bg px-3 py-2 text-xs font-semibold text-error"
        >
          <span>{errorMessage}</span>
          {errorReason === 'network_error' && (
            <button
              type="button"
              onClick={() => void submitCurrent()}
              className="inline-flex min-h-11 cursor-pointer items-center gap-1 font-body text-xs font-extrabold uppercase text-error underline sm:min-h-8"
            >
              <RotateCcw className="h-3.5 w-3.5" aria-hidden="true" />
              <span>{t.waitlist.retry}</span>
            </button>
          )}
        </div>
      )}
    </form>
  )
}
