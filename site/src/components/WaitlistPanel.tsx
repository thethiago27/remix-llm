import type { RefObject } from 'react'
import { useLanguage } from '../i18n/LanguageContext'
import type { WaitlistRole } from '../i18n/types'
import type { WaitlistEntry } from '../state/waitlist'
import { WaitlistForm } from './WaitlistForm'

interface WaitlistPanelProps {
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
  inputRef: RefObject<HTMLInputElement | null>
}

export function WaitlistPanel({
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
}: WaitlistPanelProps) {
  const { t } = useLanguage()

  return (
    <section
      id="lista-de-espera"
      className="scroll-mt-24 border-t-[3px] border-ink py-14 sm:py-18"
    >
      <div className="mx-auto max-w-6xl px-4 sm:px-8">
        <div
          data-surface="cobalt"
          className="nb-frame-lg grid gap-8 bg-cobalt p-6 text-white sm:p-10 lg:grid-cols-[1.05fr_1fr] lg:items-center lg:gap-12 lg:p-12"
        >
          <div>
            <h2 className="font-display text-4xl leading-[0.94] font-black uppercase tracking-[-0.02em] text-white sm:text-5xl">
              {t.waitlist.panelTitle}
            </h2>
            <p className="mt-4 max-w-[46ch] text-base leading-relaxed text-cobalt-tint sm:text-lg">
              {t.waitlist.panelLead}
            </p>
            <p className="mt-6 inline-block border-2 border-ink bg-marigold px-3 py-1 font-body text-xs font-extrabold uppercase tracking-[0.04em] text-ink">
              {t.waitlist.batchStatus}
            </p>
          </div>

          <div>
            <WaitlistForm
              variant="panel"
              draftEmail={draftEmail}
              onDraftEmailChange={onDraftEmailChange}
              selectedRole={selectedRole}
              onSelectRole={onSelectRole}
              confirmedEntry={confirmedEntry}
              isEditingConfirmed={isEditingConfirmed}
              onStartEditConfirmed={onStartEditConfirmed}
              onCancelEditConfirmed={onCancelEditConfirmed}
              onConfirmed={onConfirmed}
              onRemoveEntry={onRemoveEntry}
              inputRef={inputRef}
            />
            <p className="mt-3 font-body text-xs font-medium text-cobalt-tint">
              {t.hero.reassurance}
            </p>
          </div>
        </div>
      </div>
    </section>
  )
}
