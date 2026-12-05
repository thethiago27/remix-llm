import type { StepPattern, StylePreset } from '../data/presets'
import type { TrackId } from '../i18n/types'

export interface GrooveStateSnapshot {
  bpm: number
  swing: number
  bassVoice: StylePreset['bassVoice']
  bassNotes: number[]
  patterns: StepPattern
}

export type VoiceTriggerMap = Record<TrackId, boolean>

type StepCallback = (step: number, triggers: VoiceTriggerMap) => void
type BlockedCallback = (blocked: boolean) => void

export class GrooveEngine {
  private ctx: AudioContext | null = null
  private masterGain: GainNode | null = null
  private noiseBuffer: AudioBuffer | null = null
  private timerId: number | null = null
  private pendingTimeouts = new Set<number>()
  private running = false
  private currentStep = 0
  private nextStepTime = 0
  private getState: () => GrooveStateSnapshot
  private onStep: StepCallback
  private onBlocked?: BlockedCallback

  constructor(
    getState: () => GrooveStateSnapshot,
    onStep: StepCallback,
    onBlocked?: BlockedCallback,
  ) {
    this.getState = getState
    this.onStep = onStep
    this.onBlocked = onBlocked
  }

  public start(): void {
    if (this.running) return
    this.running = true
    this.currentStep = 0
    this.onBlocked?.(false)

    const audioCtx = this.ensureAudioContext()
    if (audioCtx) {
      if (audioCtx.state === 'suspended') {
        void audioCtx
          .resume()
          .then(() => {
            if (this.running && audioCtx.state !== 'running') {
              this.stop(true)
            }
          })
          .catch(() => {
            if (this.running) {
              this.stop(true)
            }
          })
      }
      this.nextStepTime = audioCtx.currentTime + 0.03
      this.scheduleAudioSteps()
      this.timerId = window.setInterval(() => this.scheduleAudioSteps(), 25)
    } else {
      const state = this.getState()
      this.onStep(0, this.getTriggersForStep(0, state.patterns))
      const stepDurationMs = (60 / state.bpm / 4) * 1000
      this.timerId = window.setInterval(() => {
        if (!this.running) return
        this.currentStep = (this.currentStep + 1) % 16
        const latest = this.getState()
        this.onStep(this.currentStep, this.getTriggersForStep(this.currentStep, latest.patterns))
      }, stepDurationMs)
    }
  }

  public stop(blocked = false): void {
    this.running = false
    if (this.timerId !== null) {
      window.clearInterval(this.timerId)
      this.timerId = null
    }
    for (const id of this.pendingTimeouts) {
      window.clearTimeout(id)
    }
    this.pendingTimeouts.clear()
    this.currentStep = 0
    this.onBlocked?.(blocked)
  }

  public dispose(): void {
    this.stop(false)
    if (this.ctx) {
      void this.ctx.close().catch(() => {
        // Ignore close errors.
      })
      this.ctx = null
      this.masterGain = null
      this.noiseBuffer = null
    }
  }

  private getTriggersForStep(step: number, patterns: StepPattern): VoiceTriggerMap {
    return {
      kick: Boolean(patterns.kick[step]),
      clap: Boolean(patterns.clap[step]),
      hat: Boolean(patterns.hat[step]),
      bass: Boolean(patterns.bass[step]),
    }
  }

  private ensureAudioContext(): AudioContext | null {
    if (this.ctx) return this.ctx
    if (typeof window === 'undefined') return null

    const AudioCtxCtor =
      window.AudioContext ||
      (window as unknown as { webkitAudioContext?: typeof AudioContext }).webkitAudioContext
    if (!AudioCtxCtor) return null

    try {
      const ctx = new AudioCtxCtor()
      const compressor = ctx.createDynamicsCompressor()
      compressor.threshold.value = -14
      compressor.knee.value = 18
      compressor.ratio.value = 4
      compressor.attack.value = 0.004
      compressor.release.value = 0.14

      const gain = ctx.createGain()
      gain.gain.value = 0.58

      gain.connect(compressor)
      compressor.connect(ctx.destination)

      this.ctx = ctx
      this.masterGain = gain
      this.noiseBuffer = this.createNoiseBuffer(ctx)
      return ctx
    } catch {
      return null
    }
  }

  private createNoiseBuffer(ctx: AudioContext): AudioBuffer {
    const length = Math.floor(ctx.sampleRate * 0.25)
    const buffer = ctx.createBuffer(1, length, ctx.sampleRate)
    const data = buffer.getChannelData(0)
    for (let i = 0; i < length; i += 1) {
      data[i] = Math.random() * 2 - 1
    }
    return buffer
  }

  private scheduleAudioSteps(): void {
    if (!this.running || !this.ctx) return

    const lookaheadSec = 0.1
    while (this.nextStepTime < this.ctx.currentTime + lookaheadSec) {
      const stepIndex = this.currentStep
      const state = this.getState()
      const sixteenth = 60 / state.bpm / 4
      const swingOffset = stepIndex % 2 === 1 ? sixteenth * state.swing : 0
      const playTime = this.nextStepTime + swingOffset
      const triggers = this.getTriggersForStep(stepIndex, state.patterns)

      this.triggerStep(stepIndex, playTime, state, triggers)

      const delayMs = Math.max(0, (playTime - this.ctx.currentTime) * 1000)
      const timeoutId = window.setTimeout(() => {
        this.pendingTimeouts.delete(timeoutId)
        if (this.running) {
          this.onStep(stepIndex, triggers)
        }
      }, delayMs)
      this.pendingTimeouts.add(timeoutId)

      this.nextStepTime += sixteenth
      this.currentStep = (this.currentStep + 1) % 16
    }
  }

  private triggerStep(
    step: number,
    time: number,
    state: GrooveStateSnapshot,
    triggers: VoiceTriggerMap,
  ): void {
    if (!this.ctx || !this.masterGain) return

    if (triggers.kick) {
      this.playKick(time, state.bassVoice === '808' || state.bassVoice === 'garage')
    }
    if (triggers.clap) {
      this.playClap(time, state.bassVoice === '808')
    }
    if (triggers.hat) {
      const open = step % 4 === 2 && (state.bassVoice === 'house' || state.bassVoice === 'piano')
      this.playHat(time, open)
    }
    if (triggers.bass) {
      const freq = state.bassNotes[step] || 55
      this.playBass(time, freq, state.bassVoice)
    }
  }

  private playKick(time: number, tight: boolean): void {
    if (!this.ctx || !this.masterGain) return

    const osc = this.ctx.createOscillator()
    const gain = this.ctx.createGain()
    osc.type = 'sine'

    const startFreq = tight ? 168 : 148
    const endFreq = tight ? 48 : 42
    const decay = tight ? 0.16 : 0.24

    osc.frequency.setValueAtTime(startFreq, time)
    osc.frequency.exponentialRampToValueAtTime(endFreq, time + 0.055)
    osc.frequency.exponentialRampToValueAtTime(34, time + decay)

    gain.gain.setValueAtTime(0.92, time)
    gain.gain.exponentialRampToValueAtTime(0.001, time + decay)

    osc.connect(gain)
    gain.connect(this.masterGain)
    osc.start(time)
    osc.stop(time + decay + 0.02)
  }

  private playClap(time: number, dryFunk: boolean): void {
    if (!this.ctx || !this.masterGain || !this.noiseBuffer) return

    const src = this.ctx.createBufferSource()
    src.buffer = this.noiseBuffer

    const filter = this.ctx.createBiquadFilter()
    filter.type = 'bandpass'
    filter.frequency.setValueAtTime(dryFunk ? 1450 : 1180, time)
    filter.Q.setValueAtTime(dryFunk ? 1.4 : 0.9, time)

    const gain = this.ctx.createGain()
    const decay = dryFunk ? 0.11 : 0.15
    gain.gain.setValueAtTime(0.45, time)
    gain.gain.exponentialRampToValueAtTime(0.001, time + decay)

    src.connect(filter)
    filter.connect(gain)
    gain.connect(this.masterGain)
    src.start(time)
    src.stop(time + decay + 0.02)
  }

  private playHat(time: number, open: boolean): void {
    if (!this.ctx || !this.masterGain || !this.noiseBuffer) return

    const src = this.ctx.createBufferSource()
    src.buffer = this.noiseBuffer

    const filter = this.ctx.createBiquadFilter()
    filter.type = 'highpass'
    filter.frequency.setValueAtTime(7400, time)

    const gain = this.ctx.createGain()
    const decay = open ? 0.14 : 0.045
    gain.gain.setValueAtTime(open ? 0.22 : 0.15, time)
    gain.gain.exponentialRampToValueAtTime(0.001, time + decay)

    src.connect(filter)
    filter.connect(gain)
    gain.connect(this.masterGain)
    src.start(time)
    src.stop(time + decay + 0.015)
  }

  private playBass(time: number, freq: number, voice: StylePreset['bassVoice']): void {
    if (!this.ctx || !this.masterGain) return

    if (voice === 'piano') {
      const ratios = [1, 2, 2.5, 3]
      ratios.forEach((ratio, idx) => {
        if (!this.ctx || !this.masterGain) return
        const osc = this.ctx.createOscillator()
        const filter = this.ctx.createBiquadFilter()
        const gain = this.ctx.createGain()

        osc.type = idx === 0 ? 'triangle' : 'sawtooth'
        osc.frequency.setValueAtTime(freq * ratio, time)

        filter.type = 'lowpass'
        filter.frequency.setValueAtTime(idx === 0 ? 340 : 1850, time)
        filter.frequency.exponentialRampToValueAtTime(idx === 0 ? 140 : 520, time + 0.18)

        gain.gain.setValueAtTime(idx === 0 ? 0.26 : 0.09, time)
        gain.gain.exponentialRampToValueAtTime(0.001, time + 0.2)

        osc.connect(filter)
        filter.connect(gain)
        gain.connect(this.masterGain)
        osc.start(time)
        osc.stop(time + 0.22)
      })
      return
    }

    const osc = this.ctx.createOscillator()
    const filter = this.ctx.createBiquadFilter()
    const gain = this.ctx.createGain()

    if (voice === '808') {
      osc.type = 'sine'
      osc.frequency.setValueAtTime(freq * 1.35, time)
      osc.frequency.exponentialRampToValueAtTime(freq, time + 0.035)
      filter.type = 'lowpass'
      filter.frequency.setValueAtTime(240, time)
      gain.gain.setValueAtTime(0.55, time)
      gain.gain.exponentialRampToValueAtTime(0.001, time + 0.24)
    } else if (voice === 'slap') {
      osc.type = 'sawtooth'
      osc.frequency.setValueAtTime(freq, time)
      filter.type = 'lowpass'
      filter.Q.setValueAtTime(3.2, time)
      filter.frequency.setValueAtTime(1100, time)
      filter.frequency.exponentialRampToValueAtTime(145, time + 0.12)
      gain.gain.setValueAtTime(0.42, time)
      gain.gain.exponentialRampToValueAtTime(0.001, time + 0.18)
    } else if (voice === 'big') {
      osc.type = 'sawtooth'
      osc.frequency.setValueAtTime(freq * 2, time)
      filter.type = 'lowpass'
      filter.frequency.setValueAtTime(1400, time)
      filter.frequency.exponentialRampToValueAtTime(280, time + 0.19)
      gain.gain.setValueAtTime(0.28, time)
      gain.gain.exponentialRampToValueAtTime(0.001, time + 0.22)
    } else if (voice === 'garage') {
      osc.type = 'triangle'
      osc.frequency.setValueAtTime(freq, time)
      filter.type = 'lowpass'
      filter.frequency.setValueAtTime(320, time)
      gain.gain.setValueAtTime(0.52, time)
      gain.gain.exponentialRampToValueAtTime(0.001, time + 0.21)
    } else {
      osc.type = 'triangle'
      osc.frequency.setValueAtTime(freq, time)
      filter.type = 'lowpass'
      filter.frequency.setValueAtTime(480, time)
      filter.frequency.exponentialRampToValueAtTime(160, time + 0.16)
      gain.gain.setValueAtTime(0.44, time)
      gain.gain.exponentialRampToValueAtTime(0.001, time + 0.19)
    }

    osc.connect(filter)
    filter.connect(gain)
    gain.connect(this.masterGain)
    osc.start(time)
    osc.stop(time + 0.26)
  }
}
