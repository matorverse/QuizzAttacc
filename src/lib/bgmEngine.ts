// Lazy-loaded Gapless AudioBuffer BGM Engine for QuizzAttacc
// Fetches compressed tracks on demand after user interaction, caches decoded AudioBuffers,
// supports equal-power crossfades across game scenes & moods, and trims MP3 edge padding.

import type { AudioBusNodes, BgmMood, BgmScene } from './audio'

export type BgmTrackId = 'tavern-hall' | 'arcane-duel' | 'minimal-chill' | 'victory-fanfare'

interface PlaybackRequest {
    scene: BgmScene
    mood: BgmMood
    muted: boolean
    urgent: boolean
}

interface ActiveTrack {
    id: BgmTrackId
    source: AudioBufferSourceNode
    gain: GainNode
}

interface CachedTrack {
    buffer: AudioBuffer
    isMp3: boolean
}

const CROSSFADE_SEC = 0.85

const bufferCache = new Map<BgmTrackId, CachedTrack>()
const inFlightLoads = new Map<BgmTrackId, Promise<CachedTrack | null>>()

let activeTrack: ActiveTrack | null = null
let latestSyncToken = 0
let preferredFormat: 'ogg' | 'mp3' | null = null

function detectPreferredFormat(): 'ogg' | 'mp3' {
    if (preferredFormat) return preferredFormat
    try {
        if (typeof Audio !== 'undefined') {
            const probe = new Audio()
            const canOgg = probe.canPlayType('audio/ogg; codecs="opus"')
            if (canOgg === 'probably' || canOgg === 'maybe') {
                preferredFormat = 'ogg'
                return preferredFormat
            }
        }
    } catch {
        // Fallback to universal MP3
    }
    preferredFormat = 'mp3'
    return preferredFormat
}

function resolveTrack(scene: BgmScene, mood: BgmMood): BgmTrackId {
    if (mood === 'chill') {
        return 'minimal-chill'
    }
    if (mood === 'arcane') {
        return scene === 'results' ? 'victory-fanfare' : 'arcane-duel'
    }
    switch (scene) {
        case 'duel':
            return 'arcane-duel'
        case 'results':
            return 'victory-fanfare'
        case 'hall':
        case 'waiting':
        default:
            return 'tavern-hall'
    }
}

function getTrimmedLoopBounds(buffer: AudioBuffer, wasMp3: boolean): { start: number; end: number } {
    if (!wasMp3 || buffer.length < 4096) {
        return { start: 0, end: buffer.duration }
    }
    try {
        const ch0 = buffer.getChannelData(0)
        const sr = buffer.sampleRate
        const scanMax = Math.min(4096, Math.floor(buffer.length / 4))
        const threshold = 0.00018

        let startSample = 0
        while (startSample < scanMax && Math.abs(ch0[startSample]) < threshold) {
            startSample++
        }

        let endSample = buffer.length
        const minEnd = buffer.length - scanMax
        while (endSample > minEnd && Math.abs(ch0[endSample - 1]) < threshold) {
            endSample--
        }

        if (endSample - startSample > sr * 2) {
            return {
                start: startSample / sr,
                end: endSample / sr,
            }
        }
    } catch {
        // Fallback to full duration
    }
    return { start: 0, end: buffer.duration }
}

async function fetchAndDecode(ctx: AudioContext, id: BgmTrackId, ext: 'ogg' | 'mp3'): Promise<{ buf: AudioBuffer; ext: 'ogg' | 'mp3' } | null> {
    try {
        const res = await fetch(`/audio/${id}.${ext}`)
        if (!res.ok) return null
        const arr = await res.arrayBuffer()
        const buf = await ctx.decodeAudioData(arr)
        return { buf, ext }
    } catch {
        return null
    }
}

export async function preloadTrack(ctx: AudioContext, id: BgmTrackId): Promise<CachedTrack | null> {
    const cached = bufferCache.get(id)
    if (cached) return cached

    const existing = inFlightLoads.get(id)
    if (existing) return existing

    const loader = (async (): Promise<CachedTrack | null> => {
        const primary = detectPreferredFormat()
        const secondary: 'ogg' | 'mp3' = primary === 'ogg' ? 'mp3' : 'ogg'

        let decoded = await fetchAndDecode(ctx, id, primary)
        if (!decoded) {
            decoded = await fetchAndDecode(ctx, id, secondary)
            if (decoded) {
                preferredFormat = secondary
            }
        }

        inFlightLoads.delete(id)
        if (!decoded) return null

        const entry: CachedTrack = { buffer: decoded.buf, isMp3: decoded.ext === 'mp3' }
        bufferCache.set(id, entry)
        return entry
    })()

    inFlightLoads.set(id, loader)
    return loader
}

function fadeOutAndStopCurrent(ctx: AudioContext, fadeSec: number): void {
    if (!activeTrack) return
    const fading = activeTrack
    activeTrack = null

    try {
        const now = ctx.currentTime
        fading.gain.gain.cancelScheduledValues(now)
        fading.gain.gain.setValueAtTime(Math.max(0.0001, fading.gain.gain.value), now)
        fading.gain.gain.linearRampToValueAtTime(0.0001, now + fadeSec)

        // Independent per-instance timer guarantees prior fading nodes never leak
        setTimeout(() => {
            try {
                fading.source.stop()
                fading.source.disconnect()
                fading.gain.disconnect()
            } catch {
                // Already stopped
            }
        }, Math.round((fadeSec + 0.08) * 1000))
    } catch {
        try {
            fading.source.stop()
        } catch {
            // Ignore cleanup failure
        }
    }
}

export function syncBgmPlayback(bus: AudioBusNodes, req: PlaybackRequest): void {
    const token = ++latestSyncToken
    const { ctx, bgmInput, bgmFilter } = bus

    // Scene/Urgency acoustic filter shaping (no new asset needed)
    try {
        const now = ctx.currentTime
        let targetCutoff = 18000
        if (req.scene === 'waiting' && req.mood === 'cozy') {
            targetCutoff = 2200
        } else if (req.scene === 'duel' && !req.urgent && req.mood === 'cozy') {
            targetCutoff = 14000
        } else if (req.urgent) {
            targetCutoff = 19000
        }
        bgmFilter.frequency.setTargetAtTime(targetCutoff, now, 0.25)
    } catch {
        // Ignore filter error
    }

    if (req.muted) {
        fadeOutAndStopCurrent(ctx, 0.25)
        return
    }

    const targetTrack = resolveTrack(req.scene, req.mood)
    if (activeTrack && activeTrack.id === targetTrack) {
        return
    }

    const startBufferLoop = (entry: CachedTrack) => {
        if (token !== latestSyncToken || req.muted) return
        if (activeTrack && activeTrack.id === targetTrack) return

        fadeOutAndStopCurrent(ctx, CROSSFADE_SEC)

        try {
            const source = ctx.createBufferSource()
            source.buffer = entry.buffer
            source.loop = true

            const bounds = getTrimmedLoopBounds(entry.buffer, entry.isMp3)
            source.loopStart = bounds.start
            source.loopEnd = bounds.end

            const trackGain = ctx.createGain()
            const now = ctx.currentTime
            trackGain.gain.setValueAtTime(0.0001, now)
            trackGain.gain.linearRampToValueAtTime(1.0, now + CROSSFADE_SEC)

            source.connect(trackGain)
            trackGain.connect(bgmInput)
            source.start(now, bounds.start)

            activeTrack = {
                id: targetTrack,
                source,
                gain: trackGain,
            }
        } catch {
            // Ignore playback scheduling fallback
        }
    }

    const cached = bufferCache.get(targetTrack)
    if (cached) {
        startBufferLoop(cached)
        return
    }

    void preloadTrack(ctx, targetTrack).then((entry) => {
        if (entry) {
            startBufferLoop(entry)
        }
    })
}
