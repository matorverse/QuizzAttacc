// Web Audio API Dual-Bus Mixer & Action SFX Synthesizer for QuizzAttacc
// Implements compressor-limited BGM + SFX gain buses, auto-ducking, shared noise buffer,
// visibility lifecycle pausing, and lazy dynamic BGM loading with zero-leak node cleanup.

export type BgmMood = 'cozy' | 'arcane' | 'chill'
export type BgmScene = 'hall' | 'waiting' | 'duel' | 'results'

export interface AudioSettings {
    bgmMuted: boolean
    sfxMuted: boolean
    bgmVolume: number
    sfxVolume: number
    mood: BgmMood
}

export interface AudioBusNodes {
    ctx: AudioContext
    bgmInput: GainNode
    bgmFilter: BiquadFilterNode
    sfxInput: GainNode
}

const STORAGE_KEYS = {
    legacyMuted: 'quizexe_muted',
    bgmMuted: 'quizexe_bgm_muted',
    sfxMuted: 'quizexe_sfx_muted',
    bgmVol: 'quizexe_bgm_volume',
    sfxVol: 'quizexe_sfx_volume',
    mood: 'quizexe_bgm_mood',
}

function safeRead(key: string): string | null {
    if (typeof localStorage === 'undefined') return null
    try {
        return localStorage.getItem(key)
    } catch {
        return null
    }
}

function safeWrite(key: string, value: string): void {
    if (typeof localStorage === 'undefined') return
    try {
        localStorage.setItem(key, value)
    } catch {
        // Ignore storage errors (private browsing / restricted storage)
    }
}

function clamp01(n: number, fallback: number): number {
    if (!Number.isFinite(n)) return fallback
    return Math.min(1, Math.max(0, n))
}

function loadInitialSettings(): AudioSettings {
    const legacy = safeRead(STORAGE_KEYS.legacyMuted) === 'true'
    const bgmMutedRaw = safeRead(STORAGE_KEYS.bgmMuted)
    const sfxMutedRaw = safeRead(STORAGE_KEYS.sfxMuted)
    const bgmVolRaw = safeRead(STORAGE_KEYS.bgmVol)
    const sfxVolRaw = safeRead(STORAGE_KEYS.sfxVol)
    const moodRaw = safeRead(STORAGE_KEYS.mood)

    const mood: BgmMood = moodRaw === 'arcane' || moodRaw === 'chill' ? moodRaw : 'cozy'

    return {
        bgmMuted: bgmMutedRaw !== null ? bgmMutedRaw === 'true' : legacy,
        sfxMuted: sfxMutedRaw !== null ? sfxMutedRaw === 'true' : legacy,
        bgmVolume: bgmVolRaw !== null ? clamp01(parseFloat(bgmVolRaw), 0.35) : 0.35,
        sfxVolume: sfxVolRaw !== null ? clamp01(parseFloat(sfxVolRaw), 0.75) : 0.75,
        mood,
    }
}

let settings: AudioSettings = loadInitialSettings()
const settingsListeners = new Set<(next: AudioSettings) => void>()

let audioCtx: AudioContext | null = null
let masterGain: GainNode | null = null
let bgmMasterGain: GainNode | null = null
let bgmDuckGain: GainNode | null = null
let bgmFilter: BiquadFilterNode | null = null
let sfxMasterGain: GainNode | null = null
let noiseBuffer: AudioBuffer | null = null

let gestureUnlocked = false
let currentScene: BgmScene = 'hall'
let urgentMode = false
let duckTimer: ReturnType<typeof setTimeout> | null = null

type BgmEngineModule = typeof import('./bgmEngine')
let bgmModule: BgmEngineModule | null = null
let bgmImportPromise: Promise<BgmEngineModule | null> | null = null

function notifySettingsListeners(): void {
    const snap = { ...settings }
    safeWrite(STORAGE_KEYS.bgmMuted, String(settings.bgmMuted))
    safeWrite(STORAGE_KEYS.sfxMuted, String(settings.sfxMuted))
    safeWrite(STORAGE_KEYS.bgmVol, String(settings.bgmVolume))
    safeWrite(STORAGE_KEYS.sfxVol, String(settings.sfxVolume))
    safeWrite(STORAGE_KEYS.mood, settings.mood)
    safeWrite(STORAGE_KEYS.legacyMuted, String(settings.bgmMuted && settings.sfxMuted))

    settingsListeners.forEach((cb) => {
        try {
            cb(snap)
        } catch {
            // Listener isolation
        }
    })
}

function getEffectiveBgmGain(): number {
    return settings.bgmMuted ? 0 : settings.bgmVolume
}

function getEffectiveSfxGain(): number {
    return settings.sfxMuted ? 0 : settings.sfxVolume
}

function syncAudioBusGains(): void {
    if (!audioCtx) return
    const now = audioCtx.currentTime
    if (bgmMasterGain) {
        bgmMasterGain.gain.setTargetAtTime(getEffectiveBgmGain(), now, 0.04)
    }
    if (sfxMasterGain) {
        sfxMasterGain.gain.setTargetAtTime(getEffectiveSfxGain(), now, 0.02)
    }
}

function ensureAudioGraph(): AudioBusNodes | null {
    if (typeof window === 'undefined') return null
    try {
        if (!audioCtx) {
            const AudioContextClass =
                window.AudioContext || (window as unknown as { webkitAudioContext?: typeof AudioContext }).webkitAudioContext
            if (!AudioContextClass) return null
            audioCtx = new AudioContextClass()

            const compressor = audioCtx.createDynamicsCompressor()
            compressor.threshold.setValueAtTime(-14, audioCtx.currentTime)
            compressor.knee.setValueAtTime(12, audioCtx.currentTime)
            compressor.ratio.setValueAtTime(4, audioCtx.currentTime)
            compressor.attack.setValueAtTime(0.004, audioCtx.currentTime)
            compressor.release.setValueAtTime(0.16, audioCtx.currentTime)

            masterGain = audioCtx.createGain()
            masterGain.gain.setValueAtTime(1, audioCtx.currentTime)

            bgmMasterGain = audioCtx.createGain()
            bgmMasterGain.gain.setValueAtTime(getEffectiveBgmGain(), audioCtx.currentTime)

            bgmDuckGain = audioCtx.createGain()
            bgmDuckGain.gain.setValueAtTime(1, audioCtx.currentTime)

            bgmFilter = audioCtx.createBiquadFilter()
            bgmFilter.type = 'lowpass'
            bgmFilter.frequency.setValueAtTime(18000, audioCtx.currentTime)
            bgmFilter.Q.setValueAtTime(0.7, audioCtx.currentTime)

            sfxMasterGain = audioCtx.createGain()
            sfxMasterGain.gain.setValueAtTime(getEffectiveSfxGain(), audioCtx.currentTime)

            bgmFilter.connect(bgmDuckGain)
            bgmDuckGain.connect(bgmMasterGain)
            bgmMasterGain.connect(compressor)
            sfxMasterGain.connect(compressor)
            compressor.connect(masterGain)
            masterGain.connect(audioCtx.destination)
        }

        if (audioCtx.state === 'suspended') {
            audioCtx.resume().catch(() => {})
        }

        if (!bgmMasterGain || !bgmFilter || !sfxMasterGain) return null
        return {
            ctx: audioCtx,
            bgmInput: bgmFilter as unknown as GainNode, // BGM buffer sources connect into bgmFilter -> bgmDuckGain -> bgmMasterGain
            bgmFilter,
            sfxInput: sfxMasterGain,
        }
    } catch {
        return null
    }
}

function getSharedNoiseBuffer(ctx: AudioContext): AudioBuffer | null {
    if (noiseBuffer && noiseBuffer.sampleRate === ctx.sampleRate) return noiseBuffer
    try {
        const len = Math.floor(ctx.sampleRate * 1.0)
        const buf = ctx.createBuffer(1, len, ctx.sampleRate)
        const data = buf.getChannelData(0)
        // Soft pink-weighted noise to avoid harsh digital hiss
        let b0 = 0
        let b1 = 0
        let b2 = 0
        for (let i = 0; i < len; i++) {
            const white = Math.random() * 2 - 1
            b0 = 0.99765 * b0 + white * 0.099046
            b1 = 0.963 * b1 + white * 0.2965164
            b2 = 0.57 * b2 + white * 1.0526913
            data[i] = (b0 + b1 + b2 + white * 0.1848) * 0.16
        }
        noiseBuffer = buf
        return noiseBuffer
    } catch {
        return null
    }
}

async function ensureBgmSynced(): Promise<void> {
    if (!gestureUnlocked || settings.bgmMuted) return
    if (typeof window === 'undefined' || typeof fetch === 'undefined') return

    const bus = ensureAudioGraph()
    if (!bus) return

    if (!bgmModule && !bgmImportPromise) {
        bgmImportPromise = import('./bgmEngine')
            .then((mod) => {
                bgmModule = mod
                return mod
            })
            .catch(() => null)
    }

    const mod = bgmModule || (await bgmImportPromise)
    if (!mod) return

    mod.syncBgmPlayback(bus, {
        scene: currentScene,
        mood: settings.mood,
        muted: settings.bgmMuted,
        urgent: urgentMode,
    })
}

function handleFirstGestureUnlock(): void {
    gestureUnlocked = true
    ensureAudioGraph()
    void ensureBgmSynced()
}

if (typeof window !== 'undefined') {
    const onGesture = () => {
        handleFirstGestureUnlock()
        window.removeEventListener('click', onGesture)
        window.removeEventListener('keydown', onGesture)
        window.removeEventListener('touchstart', onGesture)
    }
    window.addEventListener('click', onGesture, { passive: true })
    window.addEventListener('keydown', onGesture, { passive: true })
    window.addEventListener('touchstart', onGesture, { passive: true })

    if (typeof document !== 'undefined') {
        document.addEventListener('visibilitychange', () => {
            if (!audioCtx || !masterGain) return
            const now = audioCtx.currentTime
            if (document.visibilityState === 'hidden') {
                masterGain.gain.setTargetAtTime(0.0001, now, 0.06)
            } else {
                if (audioCtx.state === 'suspended' && !(settings.bgmMuted && settings.sfxMuted)) {
                    audioCtx.resume().catch(() => {})
                }
                masterGain.gain.setTargetAtTime(1, now, 0.12)
            }
        })
    }
}

function duckBgm(holdMs: number = 320, duckLevel: number = 0.42): void {
    if (!audioCtx || !bgmDuckGain || settings.bgmMuted) return
    try {
        const now = audioCtx.currentTime
        bgmDuckGain.gain.cancelScheduledValues(now)
        bgmDuckGain.gain.setTargetAtTime(duckLevel, now, 0.03)
        if (duckTimer) clearTimeout(duckTimer)
        duckTimer = setTimeout(() => {
            if (!audioCtx || !bgmDuckGain) return
            bgmDuckGain.gain.setTargetAtTime(1, audioCtx.currentTime, 0.22)
        }, holdMs)
    } catch {
        // Ignore ducking error
    }
}

interface ToneStep {
    freq: number
    endFreq?: number
    delay?: number
    duration: number
    peakGain: number
    attack?: number
    type?: OscillatorType
    filterFreq?: number
}

function playNotes(steps: ToneStep[]): void {
    if (settings.sfxMuted) return
    const bus = ensureAudioGraph()
    if (!bus) return
    const { ctx, sfxInput } = bus

    const schedule = () => {
        try {
            const now = ctx.currentTime
            for (const step of steps) {
                const startAt = now + (step.delay ?? 0)
                const stopAt = startAt + step.duration
                const osc = ctx.createOscillator()
                const gain = ctx.createGain()
                let tailNode: AudioNode = gain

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
                gain.gain.exponentialRampToValueAtTime(0.0008, stopAt)

                let filterNode: BiquadFilterNode | null = null
                if (step.filterFreq) {
                    filterNode = ctx.createBiquadFilter()
                    filterNode.type = 'lowpass'
                    filterNode.frequency.setValueAtTime(step.filterFreq, startAt)
                    osc.connect(filterNode)
                    filterNode.connect(gain)
                } else {
                    osc.connect(gain)
                }

                tailNode.connect(sfxInput)

                osc.onended = () => {
                    try {
                        osc.disconnect()
                        filterNode?.disconnect()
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

function playFilteredNoise(duration: number, centerFreq: number, q: number, peakGain: number, delay: number = 0): void {
    if (settings.sfxMuted) return
    const bus = ensureAudioGraph()
    if (!bus) return
    const { ctx, sfxInput } = bus
    const buf = getSharedNoiseBuffer(ctx)
    if (!buf) return

    const schedule = () => {
        try {
            const now = ctx.currentTime + delay
            const src = ctx.createBufferSource()
            src.buffer = buf

            const filter = ctx.createBiquadFilter()
            filter.type = 'bandpass'
            filter.frequency.setValueAtTime(centerFreq, now)
            filter.Q.setValueAtTime(q, now)

            const gain = ctx.createGain()
            gain.gain.setValueAtTime(0.0001, now)
            gain.gain.linearRampToValueAtTime(peakGain, now + Math.min(0.015, duration * 0.25))
            gain.gain.exponentialRampToValueAtTime(0.0008, now + duration)

            src.connect(filter)
            filter.connect(gain)
            gain.connect(sfxInput)

            src.onended = () => {
                try {
                    src.disconnect()
                    filter.disconnect()
                    gain.disconnect()
                } catch {
                    // Ignore cleanup error
                }
            }

            src.start(now, Math.random() * Math.max(0.01, 0.8 - duration), duration)
        } catch {
            // Ignore noise burst fallback
        }
    }

    if (ctx.state === 'suspended') {
        ctx.resume().then(schedule).catch(() => {})
    } else {
        schedule()
    }
}

// ============================================================================
// Public Settings & Lifecycle API
// ============================================================================

export const getAudioSettings = (): AudioSettings => ({ ...settings })

export const subscribeAudioSettings = (listener: (next: AudioSettings) => void): (() => void) => {
    settingsListeners.add(listener)
    return () => {
        settingsListeners.delete(listener)
    }
}

export const isAudioMuted = (): boolean => settings.bgmMuted && settings.sfxMuted

export const toggleAudioMute = (): boolean => {
    const nextAllMuted = !(settings.bgmMuted && settings.sfxMuted)
    settings = {
        ...settings,
        bgmMuted: nextAllMuted,
        sfxMuted: nextAllMuted,
    }
    syncAudioBusGains()
    notifySettingsListeners()

    if (bgmModule && audioCtx && bgmFilter) {
        bgmModule.syncBgmPlayback(
            { ctx: audioCtx, bgmInput: bgmFilter as unknown as GainNode, bgmFilter, sfxInput: sfxMasterGain! },
            { scene: currentScene, mood: settings.mood, muted: settings.bgmMuted, urgent: urgentMode }
        )
    } else if (!settings.bgmMuted) {
        gestureUnlocked = true
        void ensureBgmSynced()
    }

    return isAudioMuted()
}

export const setBgmMuted = (muted: boolean): void => {
    if (settings.bgmMuted === muted) return
    settings = { ...settings, bgmMuted: muted }
    syncAudioBusGains()
    notifySettingsListeners()
    if (!muted) {
        gestureUnlocked = true
        void ensureBgmSynced()
    } else if (bgmModule && audioCtx && bgmFilter && sfxMasterGain) {
        bgmModule.syncBgmPlayback(
            { ctx: audioCtx, bgmInput: bgmFilter as unknown as GainNode, bgmFilter, sfxInput: sfxMasterGain },
            { scene: currentScene, mood: settings.mood, muted: true, urgent: urgentMode }
        )
    }
}

export const setSfxMuted = (muted: boolean): void => {
    if (settings.sfxMuted === muted) return
    settings = { ...settings, sfxMuted: muted }
    syncAudioBusGains()
    notifySettingsListeners()
}

export const setBgmVolume = (volume: number): void => {
    const next = clamp01(volume, settings.bgmVolume)
    settings = {
        ...settings,
        bgmVolume: next,
        bgmMuted: next === 0 ? true : settings.bgmMuted && next > 0 ? false : settings.bgmMuted,
    }
    syncAudioBusGains()
    notifySettingsListeners()
    if (!settings.bgmMuted) {
        gestureUnlocked = true
        void ensureBgmSynced()
    }
}

export const setSfxVolume = (volume: number): void => {
    const next = clamp01(volume, settings.sfxVolume)
    settings = {
        ...settings,
        sfxVolume: next,
        sfxMuted: next === 0 ? true : settings.sfxMuted && next > 0 ? false : settings.sfxMuted,
    }
    syncAudioBusGains()
    notifySettingsListeners()
}

export const setBgmMood = (mood: BgmMood): void => {
    if (settings.mood === mood) return
    settings = { ...settings, mood }
    notifySettingsListeners()
    gestureUnlocked = true
    void ensureBgmSynced()
}

export const setBgmScene = (scene: BgmScene): void => {
    if (currentScene === scene) return
    currentScene = scene
    if (scene !== 'duel') {
        urgentMode = false
    }
    void ensureBgmSynced()
}

export const setBgmUrgent = (urgent: boolean): void => {
    if (urgentMode === urgent) return
    urgentMode = urgent
    if (bgmModule && audioCtx && bgmFilter && sfxMasterGain) {
        bgmModule.syncBgmPlayback(
            { ctx: audioCtx, bgmInput: bgmFilter as unknown as GainNode, bgmFilter, sfxInput: sfxMasterGain },
            { scene: currentScene, mood: settings.mood, muted: settings.bgmMuted, urgent: urgentMode }
        )
    }
}

export const preloadBgmTrack = (track: 'tavern-hall' | 'arcane-duel' | 'minimal-chill' | 'victory-fanfare'): void => {
    if (!gestureUnlocked || settings.bgmMuted) return
    const bus = ensureAudioGraph()
    if (!bus || !bgmModule) return
    void bgmModule.preloadTrack(bus.ctx, track)
}

// ============================================================================
// Rich Tactile Sound Effects (Action-Mapped)
// ============================================================================

export const playClick = (): void => {
    playNotes([
        { freq: 340, endFreq: 135, duration: 0.048, peakGain: 0.14, type: 'triangle', filterFreq: 1600 },
        { freq: 920, endFreq: 480, duration: 0.025, peakGain: 0.05, type: 'sine' },
    ])
}

export const playOptionTick = (): void => {
    playNotes([{ freq: 520, endFreq: 260, duration: 0.032, peakGain: 0.09, type: 'triangle', filterFreq: 1800 }])
}

export const playEquip = (): void => {
    playNotes([
        { freq: 587.33, delay: 0, duration: 0.14, peakGain: 0.11, attack: 0.008, type: 'triangle' },
        { freq: 880.0, delay: 0.045, duration: 0.22, peakGain: 0.12, attack: 0.008, type: 'sine' },
    ])
}

export const playSaveChime = (): void => {
    playNotes([
        { freq: 130, endFreq: 72, delay: 0, duration: 0.09, peakGain: 0.16, type: 'sine' },
        { freq: 523.25, delay: 0.05, duration: 0.24, peakGain: 0.13, attack: 0.01, type: 'triangle' },
        { freq: 783.99, delay: 0.12, duration: 0.36, peakGain: 0.15, attack: 0.01, type: 'sine' },
    ])
}

export const playCopyCode = (): void => {
    playNotes([
        { freq: 783.99, delay: 0, duration: 0.12, peakGain: 0.11, attack: 0.005, type: 'sine' },
        { freq: 1174.66, delay: 0.055, duration: 0.2, peakGain: 0.12, attack: 0.005, type: 'sine' },
    ])
}

export const playRoomCreated = (): void => {
    playNotes([
        { freq: 293.66, delay: 0, duration: 0.22, peakGain: 0.13, attack: 0.012, type: 'triangle' },
        { freq: 369.99, delay: 0.07, duration: 0.26, peakGain: 0.13, attack: 0.012, type: 'triangle' },
        { freq: 440.0, delay: 0.14, duration: 0.42, peakGain: 0.16, attack: 0.015, type: 'sine' },
    ])
}

export const playOpponentJoined = (): void => {
    duckBgm(420, 0.45)
    playNotes([
        { freq: 146.83, delay: 0, duration: 0.16, peakGain: 0.18, attack: 0.008, type: 'triangle', filterFreq: 600 },
        { freq: 523.25, delay: 0.03, duration: 0.32, peakGain: 0.16, attack: 0.012, type: 'triangle' },
        { freq: 783.99, delay: 0.11, duration: 0.45, peakGain: 0.18, attack: 0.015, type: 'sine' },
        { freq: 1046.5, delay: 0.20, duration: 0.55, peakGain: 0.15, attack: 0.015, type: 'sine' },
    ])
}

export const playVsIntro = (): void => {
    duckBgm(520, 0.35)
    playFilteredNoise(0.28, 950, 1.4, 0.18, 0)
    playNotes([
        { freq: 110, endFreq: 55, delay: 0.04, duration: 0.42, peakGain: 0.24, attack: 0.015, type: 'triangle', filterFreq: 420 },
        { freq: 220, delay: 0.08, duration: 0.48, peakGain: 0.14, attack: 0.03, type: 'sawtooth', filterFreq: 900 },
        { freq: 440, delay: 0.14, duration: 0.45, peakGain: 0.12, attack: 0.02, type: 'triangle' },
    ])
}

export const playCountdownTick = (secondsLeft: number): void => {
    const pitchMap: Record<number, number> = { 3: 440, 2: 493.88, 1: 587.33 }
    const freq = pitchMap[secondsLeft] ?? 440
    playNotes([
        { freq, endFreq: freq * 0.72, delay: 0, duration: 0.075, peakGain: 0.15, attack: 0.004, type: 'triangle' },
    ])
}

export const playDuelStart = (): void => {
    duckBgm(450, 0.38)
    playFilteredNoise(0.18, 1600, 1.2, 0.12, 0)
    playNotes([
        { freq: 293.66, delay: 0, duration: 0.22, peakGain: 0.18, attack: 0.008, type: 'triangle' },
        { freq: 440.0, delay: 0.05, duration: 0.28, peakGain: 0.18, attack: 0.01, type: 'triangle' },
        { freq: 587.33, delay: 0.10, duration: 0.48, peakGain: 0.21, attack: 0.012, type: 'sine' },
    ])
}

export const playScrollTurn = (): void => {
    playFilteredNoise(0.11, 1850, 1.8, 0.14, 0)
    playNotes([{ freq: 240, endFreq: 140, delay: 0.02, duration: 0.05, peakGain: 0.06, type: 'sine' }])
}

export const playAnswerLock = (): void => {
    playNotes([
        { freq: 420, endFreq: 190, duration: 0.042, peakGain: 0.16, type: 'triangle', filterFreq: 1500 },
        { freq: 840, duration: 0.045, delay: 0.015, peakGain: 0.08, type: 'sine' },
    ])
}

export const playOpponentLockedIn = (): void => {
    playNotes([
        { freq: 260, endFreq: 165, duration: 0.045, peakGain: 0.07, type: 'sine' },
    ])
}

export const playCorrect = (): void => {
    duckBgm(340, 0.48)
    playNotes([
        { freq: 523.25, delay: 0, duration: 0.28, peakGain: 0.18, attack: 0.01, type: 'triangle' },
        { freq: 659.25, delay: 0.065, duration: 0.32, peakGain: 0.18, attack: 0.01, type: 'triangle' },
        { freq: 783.99, delay: 0.13, duration: 0.42, peakGain: 0.20, attack: 0.012, type: 'sine' },
        { freq: 1046.5, delay: 0.19, duration: 0.42, peakGain: 0.14, attack: 0.015, type: 'sine' },
    ])
}

export const playIncorrect = (): void => {
    duckBgm(280, 0.5)
    playNotes([
        { freq: 210, endFreq: 145, delay: 0, duration: 0.16, peakGain: 0.18, attack: 0.008, type: 'triangle', filterFreq: 750 },
        { freq: 155, endFreq: 98, delay: 0.09, duration: 0.24, peakGain: 0.17, attack: 0.008, type: 'triangle', filterFreq: 620 },
    ])
}

export const playTimeOut = (): void => {
    duckBgm(360, 0.45)
    playNotes([
        { freq: 392.0, delay: 0, duration: 0.16, peakGain: 0.16, attack: 0.008, type: 'triangle', filterFreq: 1100 },
        { freq: 293.66, delay: 0.11, duration: 0.20, peakGain: 0.16, attack: 0.008, type: 'triangle', filterFreq: 950 },
        { freq: 220.0, delay: 0.22, duration: 0.32, peakGain: 0.17, attack: 0.01, type: 'sine' },
    ])
}

export const playStreak = (streakLevel: number = 2): void => {
    duckBgm(380, 0.42)
    const notes =
        streakLevel >= 3
            ? [523.25, 659.25, 783.99, 1046.5, 1318.51]
            : [440, 554.37, 659.25, 880]
    playNotes(
        notes.map((freq, i) => ({
            freq,
            delay: i * 0.055,
            duration: 0.42,
            peakGain: 0.20,
            attack: 0.014,
            type: i === notes.length - 1 ? 'sine' : 'triangle',
        }))
    )
}

export const playVictory = (): void => {
    duckBgm(750, 0.32)
    playNotes([
        { freq: 261.63, delay: 0, duration: 0.4, peakGain: 0.16, attack: 0.02, type: 'triangle', filterFreq: 1400 },
        { freq: 523.25, delay: 0, duration: 0.38, peakGain: 0.20, attack: 0.015, type: 'triangle' },
        { freq: 659.25, delay: 0.10, duration: 0.38, peakGain: 0.20, attack: 0.015, type: 'triangle' },
        { freq: 783.99, delay: 0.20, duration: 0.45, peakGain: 0.22, attack: 0.015, type: 'sine' },
        { freq: 1046.5, delay: 0.30, duration: 0.85, peakGain: 0.26, attack: 0.025, type: 'sine' },
    ])
}

export const playTie = (): void => {
    duckBgm(520, 0.45)
    playNotes([
        { freq: 392.0, delay: 0, duration: 0.34, peakGain: 0.16, attack: 0.02, type: 'triangle' },
        { freq: 587.33, delay: 0.11, duration: 0.38, peakGain: 0.16, attack: 0.02, type: 'sine' },
        { freq: 783.99, delay: 0.22, duration: 0.55, peakGain: 0.16, attack: 0.02, type: 'sine' },
    ])
}

export const playDefeat = (): void => {
    duckBgm(520, 0.45)
    playNotes([
        { freq: 440.0, delay: 0, duration: 0.30, peakGain: 0.14, attack: 0.02, type: 'triangle', filterFreq: 1200 },
        { freq: 392.0, delay: 0.12, duration: 0.32, peakGain: 0.14, attack: 0.02, type: 'triangle', filterFreq: 1100 },
        { freq: 329.63, delay: 0.25, duration: 0.55, peakGain: 0.15, attack: 0.025, type: 'sine' },
    ])
}

export const playEmergencyTick = (remainingSeconds?: number): void => {
    const step = typeof remainingSeconds === 'number' ? Math.max(1, Math.min(5, remainingSeconds)) : 3
    const baseFreq = 1040 - (step - 1) * 70
    playNotes([{ freq: baseFreq, endFreq: baseFreq * 0.52, duration: 0.042, peakGain: 0.16, type: 'triangle', filterFreq: 2400 }])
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
