import { useEffect, useRef, useState } from 'react'
import { GrooveEngine, type VoiceTriggerMap } from './audio/grooveEngine'
import { FaqSection } from './components/FaqSection'
import { FeatureBento } from './components/FeatureBento'
import { Footer } from './components/Footer'
import { Header } from './components/Header'
import { Hero } from './components/Hero'
import { HowItWorks } from './components/HowItWorks'
import { MAX_BPM, MIN_BPM } from './components/StudioDeck'
import { StylesShowcase } from './components/StylesShowcase'
import { WaitlistPanel } from './components/WaitlistPanel'
import { STYLE_PRESETS } from './data/presets'
import { LanguageProvider, useLanguage } from './i18n/LanguageContext'
import type { SectionId, StyleId, WaitlistRole } from './i18n/types'
import {
  clearSavedWaitlistEntry,
  loadDraftEmail,
  loadSavedWaitlistEntry,
  saveDraftEmail,
  type WaitlistEntry,
} from './state/waitlist'

const IDLE_TRIGGERS: VoiceTriggerMap = {
  kick: false,
  clap: false,
  hat: false,
  bass: false,
}

const OBSERVED_SECTIONS = ['como-funciona', 'estilos', 'destaques', 'duvidas']

function HomePageContent() {
  const { t } = useLanguage()

  const [selectedStyle, setSelectedStyle] = useState<StyleId>('brazilian_bass')
  const [section, setSection] = useState<SectionId>('drop')
  const [bpm, setBpm] = useState<number>(STYLE_PRESETS.brazilian_bass.bpm)
  const [bpmJustReset, setBpmJustReset] = useState(false)

  const [isPlaying, setIsPlaying] = useState(false)
  const [activeStep, setActiveStep] = useState(-1)
  const [voiceTriggers, setVoiceTriggers] = useState<VoiceTriggerMap>(IDLE_TRIGGERS)
  const [audioBlocked, setAudioBlocked] = useState(false)
  const [liveAnnouncement, setLiveAnnouncement] = useState('')
  const [activeSectionId, setActiveSectionId] = useState('')

  const [confirmedEntry, setConfirmedEntry] = useState<WaitlistEntry | null>(() =>
    loadSavedWaitlistEntry(),
  )
  const [isEditingConfirmed, setIsEditingConfirmed] = useState(false)
  const [draftEmail, setDraftEmail] = useState<string>(() => loadDraftEmail())
  const [selectedRole, setSelectedRole] = useState<WaitlistRole>(() =>
    loadSavedWaitlistEntry()?.role ?? '',
  )

  const heroInputRef = useRef<HTMLInputElement | null>(null)
  const panelInputRef = useRef<HTMLInputElement | null>(null)
  const engineRef = useRef<GrooveEngine | null>(null)

  const preset = STYLE_PRESETS[selectedStyle]
  const latestSnapshotRef = useRef({
    bpm,
    swing: preset.swing,
    bassVoice: preset.bassVoice,
    bassNotes: preset.bassNotes,
    patterns: preset.sections[section].patterns,
  })

  latestSnapshotRef.current = {
    bpm,
    swing: preset.swing,
    bassVoice: preset.bassVoice,
    bassNotes: preset.bassNotes,
    patterns: preset.sections[section].patterns,
  }

  useEffect(() => {
    const engine = new GrooveEngine(
      () => latestSnapshotRef.current,
      (step, triggers) => {
        setActiveStep(step)
        setVoiceTriggers(triggers)
      },
      (blocked) => {
        setAudioBlocked(blocked)
        if (blocked) {
          setIsPlaying(false)
          setActiveStep(-1)
          setVoiceTriggers(IDLE_TRIGGERS)
        }
      },
    )
    engineRef.current = engine
    return () => {
      engine.dispose()
      engineRef.current = null
    }
  }, [])

  // Active-section scroll spy for Header nav tabs
  useEffect(() => {
    if (typeof IntersectionObserver === 'undefined') return
    const elements = OBSERVED_SECTIONS.map((id) => document.getElementById(id)).filter(
      (el): el is HTMLElement => el !== null,
    )
    if (elements.length === 0) return

    const observer = new IntersectionObserver(
      (entries) => {
        const visible = entries
          .filter((entry) => entry.isIntersecting)
          .sort((a, b) => b.intersectionRatio - a.intersectionRatio)
        if (visible[0]) {
          setActiveSectionId(visible[0].target.id)
        }
      },
      { rootMargin: '-25% 0px -55% 0px', threshold: [0.1, 0.4] },
    )

    elements.forEach((el) => observer.observe(el))
    return () => observer.disconnect()
  }, [])

  const announcePlaying = (styleId: StyleId, secId: SectionId, tempo: number) => {
    const msg = t.deck.playingAnnouncement
      .replace('{style}', t.stylesSection.items[styleId].name)
      .replace('{section}', t.deck.sections[secId])
      .replace('{bpm}', String(tempo))
    setLiveAnnouncement(msg)
  }

  const handleDraftEmailChange = (value: string) => {
    setDraftEmail(value)
    saveDraftEmail(value)
  }

  const handleSelectStyle = (nextStyle: StyleId) => {
    const nextPreset = STYLE_PRESETS[nextStyle]
    setSelectedStyle(nextStyle)
    setBpm(nextPreset.bpm)
    setBpmJustReset(false)
    latestSnapshotRef.current = {
      bpm: nextPreset.bpm,
      swing: nextPreset.swing,
      bassVoice: nextPreset.bassVoice,
      bassNotes: nextPreset.bassNotes,
      patterns: nextPreset.sections[section].patterns,
    }
    if (isPlaying) {
      announcePlaying(nextStyle, section, nextPreset.bpm)
    }
  }

  const handleSelectSection = (nextSection: SectionId) => {
    setSection(nextSection)
    latestSnapshotRef.current = {
      ...latestSnapshotRef.current,
      patterns: preset.sections[nextSection].patterns,
    }
    if (isPlaying) {
      announcePlaying(selectedStyle, nextSection, bpm)
    }
  }

  const handleAdjustBpm = (delta: number) => {
    const nextBpm = Math.min(MAX_BPM, Math.max(MIN_BPM, bpm + delta))
    setBpm(nextBpm)
    setBpmJustReset(false)
    latestSnapshotRef.current = {
      ...latestSnapshotRef.current,
      bpm: nextBpm,
    }
    setLiveAnnouncement(t.deck.bpmAnnouncement.replace('{bpm}', String(nextBpm)))
  }

  const handleResetBpm = () => {
    const defaultBpm = preset.bpm
    setBpm(defaultBpm)
    setBpmJustReset(true)
    latestSnapshotRef.current = {
      ...latestSnapshotRef.current,
      bpm: defaultBpm,
    }
    setLiveAnnouncement(t.deck.bpmAnnouncement.replace('{bpm}', String(defaultBpm)))
    window.setTimeout(() => setBpmJustReset(false), 1800)
  }

  const handleStopAudio = () => {
    engineRef.current?.stop(false)
    setIsPlaying(false)
    setActiveStep(-1)
    setVoiceTriggers(IDLE_TRIGGERS)
    setAudioBlocked(false)
    setLiveAnnouncement(t.deck.stoppedAnnouncement)
  }

  const handleTogglePlay = () => {
    const engine = engineRef.current
    if (!engine) return
    if (isPlaying) {
      handleStopAudio()
    } else {
      setAudioBlocked(false)
      setIsPlaying(true)
      engine.start()
      announcePlaying(selectedStyle, section, bpm)
    }
  }

  const handleToggleStylePlay = (styleId: StyleId) => {
    const engine = engineRef.current
    if (!engine) return

    if (isPlaying && selectedStyle === styleId) {
      handleStopAudio()
      return
    }

    const nextPreset = STYLE_PRESETS[styleId]
    setSelectedStyle(styleId)
    setBpm(nextPreset.bpm)
    setBpmJustReset(false)
    latestSnapshotRef.current = {
      bpm: nextPreset.bpm,
      swing: nextPreset.swing,
      bassVoice: nextPreset.bassVoice,
      bassNotes: nextPreset.bassNotes,
      patterns: nextPreset.sections[section].patterns,
    }

    if (!isPlaying) {
      setAudioBlocked(false)
      setIsPlaying(true)
      engine.start()
    }
    announcePlaying(styleId, section, nextPreset.bpm)
  }

  const handleToggleStyleInline = (styleId: StyleId) => {
    const engine = engineRef.current
    if (!engine) return

    if (isPlaying && selectedStyle === styleId) {
      handleStopAudio()
      return
    }

    const nextPreset = STYLE_PRESETS[styleId]
    setSelectedStyle(styleId)
    setSection('drop')
    setBpm(nextPreset.bpm)
    setBpmJustReset(false)
    latestSnapshotRef.current = {
      bpm: nextPreset.bpm,
      swing: nextPreset.swing,
      bassVoice: nextPreset.bassVoice,
      bassNotes: nextPreset.bassNotes,
      patterns: nextPreset.sections.drop.patterns,
    }

    if (!isPlaying) {
      setAudioBlocked(false)
      setIsPlaying(true)
      engine.start()
    }
    announcePlaying(styleId, 'drop', nextPreset.bpm)
  }

  const handleStartEditConfirmed = () => {
    if (!confirmedEntry) return
    setDraftEmail(confirmedEntry.email)
    setSelectedRole(confirmedEntry.role)
    setIsEditingConfirmed(true)
  }

  const handleCancelEditConfirmed = () => {
    setIsEditingConfirmed(false)
    setDraftEmail('')
    saveDraftEmail('')
  }

  const handleConfirmed = (entry: WaitlistEntry) => {
    setConfirmedEntry(entry)
    setSelectedRole(entry.role)
    setIsEditingConfirmed(false)
    setDraftEmail('')
  }

  const handleRemoveEntry = () => {
    clearSavedWaitlistEntry()
    setConfirmedEntry(null)
    setIsEditingConfirmed(false)
    setDraftEmail('')
    saveDraftEmail('')
  }

  const handleJumpToWaitlist = () => {
    const heroEl = heroInputRef.current
    if (!confirmedEntry && heroEl) {
      const rect = heroEl.getBoundingClientRect()
      if (rect.top >= 72 && rect.bottom <= window.innerHeight) {
        heroEl.focus()
        return
      }
    }

    const target = document.getElementById('lista-de-espera')
    if (target) {
      target.scrollIntoView({ behavior: 'smooth', block: 'center' })
    }
    if (!confirmedEntry) {
      window.setTimeout(() => {
        panelInputRef.current?.focus({ preventScroll: true })
      }, 350)
    }
  }

  return (
    <div className="min-h-screen text-ink">
      <a
        href="#conteudo-principal"
        className="sr-only focus:not-sr-only focus:fixed focus:top-3 focus:left-3 focus:z-50 focus:border-[2.5px] focus:border-ink focus:bg-lime focus:px-4 focus:py-2.5 focus:font-body focus:text-sm focus:font-bold focus:uppercase focus:text-ink"
      >
        {t.nav.skipToContent}
      </a>

      <div aria-live="polite" aria-atomic="true" className="sr-only">
        {liveAnnouncement}
      </div>

      <Header
        activeSectionId={activeSectionId}
        onJumpToWaitlist={handleJumpToWaitlist}
        isConfirmed={Boolean(confirmedEntry)}
        isPlaying={isPlaying}
        playingStyle={selectedStyle}
        onStopAudio={handleStopAudio}
      />

      <main id="conteudo-principal">
        <Hero
          selectedStyle={selectedStyle}
          section={section}
          bpm={bpm}
          isPlaying={isPlaying}
          activeStep={activeStep}
          voiceTriggers={voiceTriggers}
          audioBlocked={audioBlocked}
          bpmJustReset={bpmJustReset}
          onSelectStyle={handleSelectStyle}
          onSelectSection={handleSelectSection}
          onAdjustBpm={handleAdjustBpm}
          onResetBpm={handleResetBpm}
          onTogglePlay={handleTogglePlay}
          onToggleStylePlay={handleToggleStylePlay}
          draftEmail={draftEmail}
          onDraftEmailChange={handleDraftEmailChange}
          selectedRole={selectedRole}
          onSelectRole={setSelectedRole}
          confirmedEntry={confirmedEntry}
          isEditingConfirmed={isEditingConfirmed}
          onStartEditConfirmed={handleStartEditConfirmed}
          onCancelEditConfirmed={handleCancelEditConfirmed}
          onConfirmed={handleConfirmed}
          onRemoveEntry={handleRemoveEntry}
          heroInputRef={heroInputRef}
        />
        <HowItWorks />
        <StylesShowcase
          selectedStyle={selectedStyle}
          section={section}
          bpm={bpm}
          isPlaying={isPlaying}
          onToggleStyleInline={handleToggleStyleInline}
        />
        <FeatureBento selectedStyle={selectedStyle} bpm={bpm} />
        <FaqSection />
        <WaitlistPanel
          draftEmail={draftEmail}
          onDraftEmailChange={handleDraftEmailChange}
          selectedRole={selectedRole}
          onSelectRole={setSelectedRole}
          confirmedEntry={confirmedEntry}
          isEditingConfirmed={isEditingConfirmed}
          onStartEditConfirmed={handleStartEditConfirmed}
          onCancelEditConfirmed={handleCancelEditConfirmed}
          onConfirmed={handleConfirmed}
          onRemoveEntry={handleRemoveEntry}
          inputRef={panelInputRef}
        />
      </main>
      <Footer />
    </div>
  )
}

export function App() {
  return (
    <LanguageProvider>
      <HomePageContent />
    </LanguageProvider>
  )
}

export default App
