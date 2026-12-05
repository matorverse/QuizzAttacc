import { useState, useEffect, useRef } from 'react'
import { useLocation } from 'react-router-dom'
import {
    AudioSettings,
    BgmMood,
    getAudioSettings,
    subscribeAudioSettings,
    toggleAudioMute,
    setBgmMuted,
    setSfxMuted,
    setBgmVolume,
    setSfxVolume,
    setBgmMood,
    playOptionTick,
    isAudioMuted,
} from '../lib/audio'

interface AudioControlProps {
    variant?: 'floating' | 'header'
}

const MOOD_OPTIONS: { id: BgmMood; label: string; icon: string; desc: string }[] = [
    { id: 'cozy', label: 'Cozy Tavern', icon: '🎻', desc: 'Adaptive hall, duel & victory score' },
    { id: 'arcane', label: 'Arcane Duel', icon: '⚔️', desc: 'High-energy battle pulse throughout' },
    { id: 'chill', label: 'Minimal Chill', icon: '🕯️', desc: 'Warm ambient felt keys & drops' },
]

export default function AudioControl({ variant = 'floating' }: AudioControlProps) {
    const location = useLocation()
    const [open, setOpen] = useState(false)
    const [settings, setSettings] = useState<AudioSettings>(getAudioSettings)
    const containerRef = useRef<HTMLDivElement | null>(null)

    useEffect(() => {
        return subscribeAudioSettings(setSettings)
    }, [])

    useEffect(() => {
        if (!open) return
        const handleOutside = (e: PointerEvent) => {
            if (containerRef.current && !containerRef.current.contains(e.target as Node)) {
                setOpen(false)
            }
        }
        const handleEsc = (e: KeyboardEvent) => {
            if (e.key === 'Escape') setOpen(false)
        }
        document.addEventListener('pointerdown', handleOutside)
        document.addEventListener('keydown', handleEsc)
        return () => {
            document.removeEventListener('pointerdown', handleOutside)
            document.removeEventListener('keydown', handleEsc)
        }
    }, [open])

    // On active arena screens, GameArena renders the header audio mixer cleanly
    if (variant === 'floating' && location.pathname.startsWith('/game/')) {
        return null
    }

    const allMuted = settings.bgmMuted && settings.sfxMuted
    const statusIcon = allMuted ? '🔇' : settings.bgmMuted ? '🔊' : '🎵'
    const statusLabel = allMuted ? 'Muted' : settings.bgmMuted ? 'SFX Only' : 'Audio'

    const handleSliderSfx = (val: number) => {
        setSfxVolume(val)
    }

    return (
        <div
            ref={containerRef}
            className={
                variant === 'floating'
                    ? 'fixed bottom-3 left-3 sm:bottom-4 sm:left-4 z-40'
                    : 'relative z-40'
            }
        >
            <div className="inline-flex items-center rounded-xl bg-wood-dark/95 border border-gold/40 shadow-lg overflow-hidden">
                <button
                    type="button"
                    onClick={() => toggleAudioMute()}
                    aria-label={allMuted ? 'Unmute all audio' : 'Mute all audio'}
                    title={allMuted ? 'Unmute Sound' : 'Mute Sound'}
                    className={
                        variant === 'header'
                            ? 'px-2.5 py-1 text-gold hover:text-gold-light text-xs font-serif transition-colors flex items-center gap-1'
                            : 'px-2.5 py-1.5 text-gold hover:text-gold-light text-xs font-serif transition-colors flex items-center gap-1.5'
                    }
                >
                    <span>{statusIcon}</span>
                    <span className="font-bold">{statusLabel}</span>
                </button>
                <button
                    type="button"
                    onClick={() => {
                        playOptionTick()
                        setOpen((prev) => !prev)
                    }}
                    aria-expanded={open}
                    aria-label="Open music and sound mixer"
                    title="Music & Sound Settings"
                    className={
                        variant === 'header'
                            ? 'px-1.5 py-1 border-l border-gold/25 text-parchment-muted hover:text-gold text-[10px] font-serif transition-colors'
                            : 'px-2 py-1.5 border-l border-gold/25 text-parchment-muted hover:text-gold text-[11px] font-serif transition-colors'
                    }
                >
                    {open ? '✕' : '▾'}
                </button>
            </div>

            {open && (
                <div
                    role="dialog"
                    aria-label="Audio Mixer"
                    className={`absolute ${
                        variant === 'header' ? 'top-full right-0 mt-2' : 'bottom-full left-0 mb-2'
                    } w-64 bg-wood-darker/95 backdrop-blur-sm border-2 border-gold/50 rounded-2xl p-3.5 shadow-2xl text-parchment font-serif space-y-3 animate-scale-in`}
                >
                    <div className="flex items-center justify-between border-b border-gold/20 pb-2">
                        <span className="text-xs font-bold text-gold uppercase tracking-wider">
                            Tavern Soundboard
                        </span>
                        <button
                            type="button"
                            onClick={() => toggleAudioMute()}
                            className="text-[10px] px-2 py-0.5 rounded-md bg-wood-medium border border-gold/30 text-parchment-dark hover:text-gold transition-colors"
                        >
                            {isAudioMuted() ? 'Unmute All' : 'Mute All'}
                        </button>
                    </div>

                    {/* Music Slider */}
                    <div className="space-y-1">
                        <div className="flex items-center justify-between text-xs">
                            <button
                                type="button"
                                onClick={() => setBgmMuted(!settings.bgmMuted)}
                                className="flex items-center gap-1.5 hover:text-gold transition-colors"
                            >
                                <span>{settings.bgmMuted ? '🔇' : '🎵'}</span>
                                <span className={settings.bgmMuted ? 'text-parchment-muted line-through' : 'text-parchment'}>
                                    Music
                                </span>
                            </button>
                            <span className="text-[10px] text-parchment-muted tabular-nums">
                                {settings.bgmMuted ? 'Off' : `${Math.round(settings.bgmVolume * 100)}%`}
                            </span>
                        </div>
                        <input
                            type="range"
                            min={0}
                            max={100}
                            value={settings.bgmMuted ? 0 : Math.round(settings.bgmVolume * 100)}
                            aria-label="Music volume"
                            onChange={(e) => setBgmVolume(Number(e.target.value) / 100)}
                            className="w-full accent-amber-400 cursor-pointer h-1.5 bg-wood-medium rounded-lg"
                        />
                    </div>

                    {/* SFX Slider */}
                    <div className="space-y-1">
                        <div className="flex items-center justify-between text-xs">
                            <button
                                type="button"
                                onClick={() => setSfxMuted(!settings.sfxMuted)}
                                className="flex items-center gap-1.5 hover:text-gold transition-colors"
                            >
                                <span>{settings.sfxMuted ? '🔇' : '⚡'}</span>
                                <span className={settings.sfxMuted ? 'text-parchment-muted line-through' : 'text-parchment'}>
                                    Sound Effects
                                </span>
                            </button>
                            <span className="text-[10px] text-parchment-muted tabular-nums">
                                {settings.sfxMuted ? 'Off' : `${Math.round(settings.sfxVolume * 100)}%`}
                            </span>
                        </div>
                        <input
                            type="range"
                            min={0}
                            max={100}
                            value={settings.sfxMuted ? 0 : Math.round(settings.sfxVolume * 100)}
                            aria-label="Sound effects volume"
                            onChange={(e) => handleSliderSfx(Number(e.target.value) / 100)}
                            onMouseUp={() => playOptionTick()}
                            onTouchEnd={() => playOptionTick()}
                            className="w-full accent-amber-400 cursor-pointer h-1.5 bg-wood-medium rounded-lg"
                        />
                    </div>

                    {/* Mood Presets */}
                    <div className="space-y-1.5 pt-1 border-t border-gold/20">
                        <div className="text-[10px] text-parchment-muted uppercase tracking-wider">
                            BGM Mood
                        </div>
                        <div className="grid grid-cols-1 gap-1.5">
                            {MOOD_OPTIONS.map((m) => {
                                const active = settings.mood === m.id
                                return (
                                    <button
                                        key={m.id}
                                        type="button"
                                        onClick={() => {
                                            playOptionTick()
                                            setBgmMood(m.id)
                                        }}
                                        className={`px-2.5 py-1.5 rounded-lg border text-left transition-all flex items-center gap-2 ${
                                            active
                                                ? 'bg-wood-medium border-gold text-gold-light shadow-sm'
                                                : 'bg-wood-dark/60 border-wood-light/30 text-parchment-muted hover:text-parchment hover:border-gold/40'
                                        }`}
                                    >
                                        <span className="text-sm">{m.icon}</span>
                                        <div className="min-w-0">
                                            <div className="text-[11px] font-bold leading-tight">{m.label}</div>
                                            <div className="text-[9px] font-body opacity-80 truncate">{m.desc}</div>
                                        </div>
                                    </button>
                                )
                            })}
                        </div>
                    </div>
                </div>
            )}
        </div>
    )
}
