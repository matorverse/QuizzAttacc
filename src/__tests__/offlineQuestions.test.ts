import { describe, it, expect } from 'vitest'
import { OFFLINE_QUESTIONS, getOfflineQuestions } from '../lib/offlineQuestions'

describe('offlineQuestions deck and selection', () => {
    it('contains 75 valid questions (15 per topic across all 3 difficulties)', () => {
        expect(OFFLINE_QUESTIONS).toHaveLength(75)

        const topics = ['General Knowledge', 'Science', 'History', 'Pop Culture', 'Sports']
        for (const topic of topics) {
            const byTopic = OFFLINE_QUESTIONS.filter((q) => q.topic === topic)
            expect(byTopic).toHaveLength(15)
            for (const diff of ['easy', 'medium', 'hard'] as const) {
                expect(byTopic.filter((q) => q.difficulty === diff)).toHaveLength(5)
            }
        }

        for (const q of OFFLINE_QUESTIONS) {
            expect(q.options).toHaveLength(4)
            expect(q.correct_answer_index).toBeGreaterThanOrEqual(0)
            expect(q.correct_answer_index).toBeLessThanOrEqual(3)
        }
    })

    it('strictly prioritizes exact topic and difficulty before cascading within topic', () => {
        const easySci = getOfflineQuestions('Science', 'easy', 5)
        expect(easySci).toHaveLength(5)
        expect(easySci.every((q) => q.topic === 'Science' && q.difficulty === 'easy')).toBe(true)

        const tenSports = getOfflineQuestions('Sports', 'hard', 10)
        expect(tenSports).toHaveLength(10)
        expect(tenSports.every((q) => q.topic === 'Sports')).toBe(true)
        expect(tenSports.filter((q) => q.difficulty === 'hard')).toHaveLength(5)
    })
})
