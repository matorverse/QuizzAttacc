import { describe, it, expect, beforeEach } from 'vitest'
import {
    createLocalDuel,
    joinLocalDuel,
    submitLocalAnswer,
    getLocalArenaSnapshot,
    getLocalMatch,
    forfeitLocalMatch,
} from '../lib/localDuel'

describe('localDuel engine', () => {
    beforeEach(() => {
        localStorage.clear()
    })

    it('preserves custom timePerQuestion and scores time bonuses proportionally', () => {
        const host = createLocalDuel({
            displayName: 'HostPlayer',
            topic: 'Science',
            difficulty: 'medium',
            questionCount: 5,
            timePerQuestion: 30,
        })

        const guest = joinLocalDuel('GuestPlayer', host.roomCode)
        expect(guest.roomSettings.timePerQuestion).toBe(30)
        expect(guest.roomSettings.questionCount).toBe(5)

        const match = getLocalMatch(host.matchId)!
        const q1 = match.questions[0]

        // Answer Q1 correctly in 15000ms out of 30000ms -> timeBonus = 25, total = 125
        const res1 = submitLocalAnswer({
            matchId: host.matchId,
            playerId: host.playerId,
            questionId: q1.id,
            selectedAnswerIndex: q1.correct_answer_index,
            timeTakenMs: 15000,
        })
        expect(res1.isCorrect).toBe(true)
        expect(res1.score.basePoints).toBe(100)
        expect(res1.score.timeBonus).toBe(25)
        expect(res1.score.totalPoints).toBe(125)
        expect(res1.score.currentStreak).toBe(1)

        // Duplicate submission must be idempotent
        const dup = submitLocalAnswer({
            matchId: host.matchId,
            playerId: host.playerId,
            questionId: q1.id,
            selectedAnswerIndex: q1.correct_answer_index,
            timeTakenMs: 1000,
        })
        expect(dup.alreadySubmitted).toBe(true)
        expect(dup.score.totalPoints).toBe(125)

        // Snapshot recovers full state on refresh
        const snap = getLocalArenaSnapshot(host.matchId, host.playerId)!
        expect(snap.myScore).toBe(125)
        expect(snap.myStreak).toBe(1)
        expect(snap.nextOrder).toBe(2)
        expect(snap.timePerQuestion).toBe(30)
    })

    it('records voluntary forfeit attribution accurately', () => {
        const host = createLocalDuel({
            displayName: 'Alpha',
            topic: 'History',
            difficulty: 'easy',
            questionCount: 5,
            timePerQuestion: 10,
        })
        const guest = joinLocalDuel('Beta', host.roomCode)

        const res = forfeitLocalMatch(host.matchId, guest.playerId, true)
        expect(res.success).toBe(true)

        const match = getLocalMatch(host.matchId)!
        expect(match.status).toBe('finished')
        expect(match.forfeited_by).toBe(guest.playerId)
    })
})
