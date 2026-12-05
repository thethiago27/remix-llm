import type { RefObject } from 'react'
import type { VoiceTriggerMap } from '../audio/grooveEngine'
import { useLanguage } from '../i18n/LanguageContext'
import type { SectionId, StyleId, WaitlistRole } from '../i18n/types'
import type { WaitlistEntry } from '../state/waitlist'
import { StudioDeck } from './StudioDeck'
import { WaitlistForm } from './WaitlistForm'

interface HeroProps {
  selectedStyle: StyleId
  section: SectionId
  bpm: number
  isPlaying: boolean
  activeStep: number
  voiceTriggers: VoiceTriggerMap
  audioBlocked: boolean
  bpmJustReset: boolean
  onSelectStyle: (style: StyleId) => void
  onSelectSection: (section: SectionId) => void
  onAdjustBpm: (delta: number) => void
  onResetBpm: () => void
  onTogglePlay: () => void
  onToggleStylePlay: (style: StyleId) => void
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
  heroInputRef: RefObject<HTMLInputElement | null>
}

export function Hero({
  selectedStyle,
  section,
  bpm,
  isPlaying,
  activeStep,
  voiceTriggers,
  audioBlocked,
  bpmJustReset,
  onSelectStyle,
  onSelectSection,
  onAdjustBpm,
  onResetBpm,
  onTogglePlay,
  onToggleStylePlay,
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
  heroInputRef,
}: HeroProps) {
  const { t } = useLanguage()

  return (
    <section
      id="top"
      className="scroll-mt-20 mx-auto max-w-6xl px-4 pt-3 pb-3 sm:px-8 sm:pt-4 sm:pb-4"
    >
      <div className="grid gap-5 lg:grid-cols-[1.15fr_0.85fr] lg:items-stretch">
        {/* Marigold poster hero block */}
        <div className="nb-frame-lg flex flex-col justify-between bg-marigold p-4 sm:p-6">
          <div>
            <h1 className="font-display text-[2.65rem] leading-[0.88] font-black uppercase tracking-[-0.02em] text-ink sm:text-[3.85rem] lg:text-[4.35rem]">
              <span className="block">{t.hero.titleLine1}</span>
              <span className="block">{t.hero.titleLine2}</span>
            </h1>

            <p className="mt-2.5 max-w-[52ch] text-[0.9375rem] leading-snug font-medium text-ink sm:text-base">
              {t.hero.subtitle}
            </p>

            <p className="mt-3 border-[2.5px] border-ink bg-paper px-3.5 py-2 text-[0.8125rem] font-bold leading-snug text-ink sm:text-sm">
              {t.hero.macosLine}
            </p>
          </div>

          <div className="mt-3.5 border-t-[2.5px] border-ink pt-3">
            <WaitlistForm
              variant="hero"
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
              inputRef={heroInputRef}
            />
            <p className="mt-2 font-body text-xs font-semibold text-ink">
              {t.hero.reassurance}
            </p>
          </div>
        </div>

        {/* Electric cobalt sound-system preview rack */}
        <StudioDeck
          selectedStyle={selectedStyle}
          section={section}
          bpm={bpm}
          isPlaying={isPlaying}
          activeStep={activeStep}
          voiceTriggers={voiceTriggers}
          audioBlocked={audioBlocked}
          bpmJustReset={bpmJustReset}
          onSelectStyle={onSelectStyle}
          onSelectSection={onSelectSection}
          onAdjustBpm={onAdjustBpm}
          onResetBpm={onResetBpm}
          onTogglePlay={onTogglePlay}
          onToggleStylePlay={onToggleStylePlay}
        />
      </div>
    </section>
  )
}
