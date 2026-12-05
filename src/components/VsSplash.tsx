import { useState, useEffect, useRef } from 'react'
import PlayerBadge from './PlayerBadge'
import { getTableThemeOption, getTitleOption } from '../lib/cosmetics'
import { playVsIntro, playCountdownTick, playDuelStart } from '../lib/audio'

export interface VsSplashPlayer {
    name: string
    avatarId?: string | null
    frameId?: string | null
    titleId?: string | null
}

interface VsSplashProps {
    me: VsSplashPlayer
    opponent: VsSplashPlayer
    topic: string
    difficulty: string
    questionCount: number
    timePerQuestion: number
    tableTheme?: string | null
    h2h?: {
        myWins: number
        opponentWins: number
        ties: number
    } | null
    onComplete: () => void
}

export default function VsSplash({
    me,
    opponent,
    topic,
    difficulty,
    questionCount,
    timePerQuestion,
    tableTheme,
    h2h,
    onComplete,
}: VsSplashProps) {
    const [secondsLeft, setSecondsLeft] = useState(3)
    const completedRef = useRef(false)
    const onCompleteRef = useRef(onComplete)
    onCompleteRef.current = onComplete

    const theme = getTableThemeOption(tableTheme)

    useEffect(() => {
        playVsIntro()
        playCountdownTick(3)
        let lastTicked = 3
        const start = Date.now()
        const interval = setInterval(() => {
            const elapsed = Date.now() - start
            const rem = Math.max(0, Math.ceil((3000 - elapsed) / 1000))
            setSecondsLeft((prev) => (prev === rem ? prev : rem))
            if (rem > 0 && rem < lastTicked) {
                lastTicked = rem
                playCountdownTick(rem)
            }
            if (elapsed >= 3150 && !completedRef.current) {
                completedRef.current = true
                clearInterval(interval)
                playDuelStart()
                onCompleteRef.current()
            }
        }, 150)

        return () => clearInterval(interval)
    }, [])

    const totalH2H = h2h ? h2h.myWins + h2h.opponentWins + h2h.ties : 0
    const h2hText =
        totalH2H > 0 && h2h
            ? `Series Record: ${h2h.myWins}W – ${h2h.opponentWins}L${h2h.ties > 0 ? ` – ${h2h.ties}T` : ''}`
            : 'First Tavern Encounter'

    return (
        <div
            className="min-h-[100dvh] flex flex-col items-center justify-center p-4 sm:p-6"
            style={{ background: theme.backdropStyle }}
        >
            <div className="max-w-2xl w-full text-center space-y-6 animate-scale-in">
                <div className="inline-block px-4 py-1 rounded-full bg-wood-dark/90 border border-gold/40 text-xs font-serif text-gold tracking-widest uppercase">
                    ⚔️ {topic} • {difficulty} • {questionCount} Scrolls ({timePerQuestion}s) ⚔️
                </div>

                {/* VS Face-off Panel */}
                <div className={`wood-panel border-2 ${theme.panelBorderClass} p-6 sm:p-8`}>
                    <div className="grid grid-cols-1 sm:grid-cols-3 items-center gap-6">
                        {/* Challenger 1 (You) */}
                        <div className="flex flex-col items-center space-y-2">
                            <PlayerBadge
                                avatarId={me.avatarId}
                                frameId={me.frameId}
                                size="xl"
                            />
                            <div className="font-serif font-bold text-lg sm:text-xl text-gold-light truncate max-w-[180px]">
                                {me.name}
                            </div>
                            <span className="px-2.5 py-0.5 rounded-full bg-wood-darker border border-gold/30 text-[10px] font-serif text-gold uppercase tracking-wider">
                                {getTitleOption(me.titleId).label}
                            </span>
                        </div>

                        {/* Center VS Crest */}
                        <div className="flex flex-col items-center justify-center space-y-2">
                            <div className="text-3xl sm:text-5xl font-serif font-bold text-gold-gradient tracking-widest">
                                VS
                            </div>
                            <div className="px-3 py-1 rounded-full bg-wood-darker/90 border border-gold/25 text-[11px] font-serif text-parchment-dark">
                                {h2hText}
                            </div>
                        </div>

                        {/* Challenger 2 (Opponent) */}
                        <div className="flex flex-col items-center space-y-2">
                            <PlayerBadge
                                avatarId={opponent.avatarId}
                                frameId={opponent.frameId}
                                size="xl"
                            />
                            <div className="font-serif font-bold text-lg sm:text-xl text-parchment truncate max-w-[180px]">
                                {opponent.name}
                            </div>
                            <span className="px-2.5 py-0.5 rounded-full bg-wood-darker border border-gold/30 text-[10px] font-serif text-parchment-muted uppercase tracking-wider">
                                {getTitleOption(opponent.titleId).label}
                            </span>
                        </div>
                    </div>
                </div>

                {/* Countdown */}
                <div className="space-y-1">
                    <div className="text-xs font-serif uppercase tracking-widest text-parchment-muted">
                        Duel Begins In
                    </div>
                    <div
                        data-testid="vs-countdown"
                        className="text-5xl sm:text-6xl font-serif font-bold text-gold-gradient tabular-nums"
                    >
                        {secondsLeft > 0 ? secondsLeft : 'GO!'}
                    </div>
                    <div className="text-[11px] font-serif text-parchment-muted/80">
                        Table Felt: {theme.name}
                    </div>
                </div>
            </div>
        </div>
    )
}
