import { useState, useEffect, useRef, memo } from 'react'
import { getTimerColor, formatTime } from '../lib/gameLogic'
import { playEmergencyTick, setBgmUrgent } from '../lib/audio'

interface TimerProps {
    duration: number
    onTimeout: () => void
    paused?: boolean
    startTime?: number
}

function Timer({ duration, onTimeout, paused = false, startTime }: TimerProps) {
    const safeDuration = Math.max(1, duration)
    const onTimeoutRef = useRef(onTimeout)
    onTimeoutRef.current = onTimeout

    const calcRemaining = () => {
        if (!startTime) return safeDuration
        const elapsedSeconds = (Date.now() - startTime) / 1000
        return Math.max(0, Math.ceil(safeDuration - elapsedSeconds))
    }

    const [remaining, setRemaining] = useState<number>(calcRemaining)
    const timedOutRef = useRef(false)
    const lastTickedSecondRef = useRef<number | null>(null)

    useEffect(() => {
        timedOutRef.current = false
        lastTickedSecondRef.current = null
        setRemaining(calcRemaining())
    }, [safeDuration, startTime])

    useEffect(() => {
        if (paused) {
            setBgmUrgent(false)
            return
        }

        const checkTick = () => {
            const currentRemaining = calcRemaining()
            setRemaining((prev) => (prev === currentRemaining ? prev : currentRemaining))
            setBgmUrgent(currentRemaining > 0 && currentRemaining <= 5)

            if (
                currentRemaining > 0 &&
                currentRemaining <= 5 &&
                lastTickedSecondRef.current !== currentRemaining
            ) {
                lastTickedSecondRef.current = currentRemaining
                playEmergencyTick(currentRemaining)
            }

            if (currentRemaining <= 0 && !timedOutRef.current) {
                timedOutRef.current = true
                setBgmUrgent(false)
                onTimeoutRef.current()
            }
        }

        checkTick()
        const interval = setInterval(checkTick, 250)

        return () => {
            clearInterval(interval)
            setBgmUrgent(false)
        }
    }, [paused, startTime, safeDuration])

    const percentage = (remaining / safeDuration) * 100
    const circumference = 2 * Math.PI * 54
    const strokeDashoffset = circumference - (percentage / 100) * circumference

    const colorClass = getTimerColor(remaining, safeDuration)

    return (
        <div className="relative w-28 h-28 sm:w-32 sm:h-32 flex items-center justify-center" aria-label={`${remaining} seconds remaining`}>
            <svg className="transform -rotate-90 w-full h-full drop-shadow-md" viewBox="0 0 128 128">
                <circle
                    cx="64"
                    cy="64"
                    r="54"
                    stroke="currentColor"
                    strokeWidth="8"
                    fill="none"
                    className="text-wood-dark/80"
                />
                <circle
                    cx="64"
                    cy="64"
                    r="54"
                    stroke="currentColor"
                    strokeWidth="8"
                    fill="none"
                    strokeDasharray={circumference}
                    strokeDashoffset={strokeDashoffset}
                    className={`${colorClass} transition-[stroke-dashoffset,color] duration-300 ease-linear`}
                    strokeLinecap="round"
                />
            </svg>
            <div className="absolute inset-0 flex items-center justify-center">
                <span className={`text-3xl sm:text-4xl font-serif font-bold tabular-nums ${colorClass} ${remaining <= 5 && remaining > 0 ? 'animate-pulse' : ''}`}>
                    {formatTime(remaining)}
                </span>
            </div>
        </div>
    )
}

export default memo(Timer)
