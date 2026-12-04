import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { render, screen, act } from '@testing-library/react'
import Timer from '../components/Timer'
import * as audio from '../lib/audio'

describe('Timer component', () => {
    beforeEach(() => {
        vi.useFakeTimers()
    })

    afterEach(() => {
        vi.useRealTimers()
        vi.restoreAllMocks()
    })

    it('does not reset on callback re-renders, fires emergency ticks at <= 5s, and calls onTimeout once', () => {
        const tickSpy = vi.spyOn(audio, 'playEmergencyTick').mockImplementation(() => {})
        const onTimeout1 = vi.fn()
        const onTimeout2 = vi.fn()
        const start = Date.now()

        const { rerender } = render(
            <Timer duration={6} startTime={start} onTimeout={onTimeout1} paused={false} />
        )

        expect(screen.getByText('06')).toBeTruthy()

        // Re-render with a new callback reference mid-countdown (should NOT reset or skip)
        rerender(<Timer duration={6} startTime={start} onTimeout={onTimeout2} paused={false} />)

        act(() => {
            vi.advanceTimersByTime(1000)
        })
        // Remaining is now 5 -> first emergency tick
        expect(tickSpy).toHaveBeenCalledTimes(1)

        act(() => {
            vi.advanceTimersByTime(4000)
        })
        // Remaining reached 1 (ticks for 5, 4, 3, 2, 1)
        expect(tickSpy).toHaveBeenCalledTimes(5)
        expect(onTimeout2).not.toHaveBeenCalled()

        act(() => {
            vi.advanceTimersByTime(1100)
        })
        expect(onTimeout2).toHaveBeenCalledTimes(1)
        expect(onTimeout1).not.toHaveBeenCalled()
    })
})
