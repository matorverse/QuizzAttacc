// Web Audio API Synthesizer module for QuizzAttacc tavern sound cues
// Implements leak-free oscillator node cleanup, shared tone synthesis, and browser audio unlock

let audioCtx: AudioContext | null = null

function getAudioContext(): AudioContext | null {
    if (typeof window === 'undefined') return null
    try {
        if (!audioCtx) {
            const AudioContextClass =
                window.AudioContext || (window as unknown as { webkitAudioContext?: typeof AudioContext }).webkitAudioContext
            if (AudioContextClass) {
                audioCtx = new AudioContextClass()
            }
        }
        if (audioCtx && audioCtx.state === 'suspended') {
            audioCtx.resume().catch(() => {})
        }
        return audioCtx
    } catch {
        return null
    }
}

// User gesture unlock listener
if (typeof window !== 'undefined') {
    const unlockAudio = () => {
        if (audioCtx && audioCtx.state === 'suspended') {
            audioCtx.resume().catch(() => {})
        }
        window.removeEventListener('click', unlockAudio)
        window.removeEventListener('keydown', unlockAudio)
        window.removeEventListener('touchstart', unlockAudio)
    }
    window.addEventListener('click', unlockAudio, { passive: true })
    window.addEventListener('keydown', unlockAudio, { passive: true })
    window.addEventListener('touchstart', unlockAudio, { passive: true })
}

let muted = (() => {
    try {
        return typeof localStorage !== 'undefined' && localStorage.getItem('quizexe_muted') === 'true'
    } catch {
        return false
    }
})()

export const isAudioMuted = (): boolean => muted

export const toggleAudioMute = (): boolean => {
    muted = !muted
    try {
        if (typeof localStorage !== 'undefined') {
            localStorage.setItem('quizexe_muted', String(muted))
        }
    } catch {
        // Ignore storage errors
    }
    return muted
}

interface ToneStep {
    freq: number
    endFreq?: number
    delay?: number
    duration: number
    peakGain: number
    attack?: number
    type?: OscillatorType
}

function playNotes(steps: ToneStep[]): void {
    if (muted) return
    const ctx = getAudioContext()
    if (!ctx) return

    const schedule = () => {
        try {
            const now = ctx.currentTime
            for (const step of steps) {
                const startAt = now + (step.delay ?? 0)
                const stopAt = startAt + step.duration
                const osc = ctx.createOscillator()
                const gain = ctx.createGain()

                osc.type = step.type ?? 'sine'
                osc.frequency.setValueAtTime(step.freq, startAt)
                if (step.endFreq !== undefined) {
                    osc.frequency.exponentialRampToValueAtTime(Math.max(1, step.endFreq), stopAt)
                }

                if (step.attack && step.attack > 0) {
                    gain.gain.setValueAtTime(0.0001, startAt)
                    gain.gain.linearRampToValueAtTime(step.peakGain, startAt + step.attack)
                } else {
                    gain.gain.setValueAtTime(step.peakGain, startAt)
                }
                gain.gain.exponentialRampToValueAtTime(0.001, stopAt)

                osc.connect(gain)
                gain.connect(ctx.destination)

                osc.onended = () => {
                    try {
                        osc.disconnect()
                        gain.disconnect()
                    } catch {
                        // Already disconnected
                    }
                }

                osc.start(startAt)
                osc.stop(stopAt)
            }
        } catch {
            // Audio playback fallback
        }
    }

    if (ctx.state === 'suspended') {
        ctx.resume().then(schedule).catch(() => {})
    } else {
        schedule()
    }
}

export const playClick = (): void => {
    playNotes([{ freq: 320, endFreq: 120, duration: 0.05, peakGain: 0.15, type: 'triangle' }])
}

export const playCorrect = (): void => {
    playNotes(
        [523.25, 659.25, 783.99].map((freq, i) => ({
            freq,
            delay: i * 0.08,
            duration: 0.4,
            peakGain: 0.2,
            attack: 0.02,
            type: 'sine',
        }))
    )
}

export const playIncorrect = (): void => {
    playNotes([{ freq: 180, endFreq: 90, duration: 0.25, peakGain: 0.2, type: 'sawtooth' }])
}

export const playStreak = (): void => {
    playNotes(
        [440, 554.37, 659.25, 880].map((freq, i) => ({
            freq,
            delay: i * 0.06,
            duration: 0.5,
            peakGain: 0.25,
            attack: 0.02,
            type: 'triangle',
        }))
    )
}

export const playVictory = (): void => {
    playNotes(
        [523.25, 659.25, 783.99, 1046.5].map((freq, i) => ({
            freq,
            delay: i * 0.1,
            duration: 0.8,
            peakGain: 0.3,
            attack: 0.04,
            type: 'sine',
        }))
    )
}

export const playEmergencyTick = (): void => {
    playNotes([{ freq: 880, endFreq: 440, duration: 0.04, peakGain: 0.16, type: 'sine' }])
}

export const triggerHaptic = (pattern: number | number[] = 40): void => {
    if (typeof navigator !== 'undefined' && 'vibrate' in navigator) {
        try {
            navigator.vibrate(pattern)
        } catch {
            // Haptics fallback
        }
    }
}
