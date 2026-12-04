import { describe, it, expect, beforeEach } from 'vitest'
import {
    AVATAR_CRESTS,
    FRAME_STYLES,
    TAVERN_TITLES,
    TABLE_THEMES,
    normalizeAvatarId,
    getFrameOption,
    getTitleOption,
    getTableThemeOption,
    evaluateCareerTrophies,
} from '../lib/cosmetics'
import { loadLocalProfile, saveLocalProfile } from '../lib/gameLogic'

describe('cosmetics catalog & local profile preferences', () => {
    beforeEach(() => {
        localStorage.clear()
    })

    it('exposes complete catalog with safe fallbacks for unknown IDs', () => {
        expect(AVATAR_CRESTS).toHaveLength(10)
        expect(FRAME_STYLES).toHaveLength(6)
        expect(TAVERN_TITLES).toHaveLength(8)
        expect(TABLE_THEMES).toHaveLength(4)

        expect(normalizeAvatarId('unknown')).toBe('swords')
        expect(normalizeAvatarId('dragon')).toBe('dragon')
        expect(getFrameOption('unknown').id).toBe('brass')
        expect(getTitleOption('unknown').id).toBe('tavern_guest')
        expect(getTableThemeOption('unknown').id).toBe('mahogany')
    })

    it('evaluates career trophy milestones accurately', () => {
        const earned = evaluateCareerTrophies({
            matchesPlayed: 5,
            wins: 3,
            losses: 2,
            ties: 0,
            totalPoints: 2500,
            totalCorrect: 16,
            totalAnswered: 20,
            bestStreak: 5,
            fastestWinAvgMs: 2400,
            topicStats: {},
        })
        expect(earned.every((t) => t.earned)).toBe(true)

        const fresh = evaluateCareerTrophies({
            matchesPlayed: 0,
            wins: 0,
            losses: 0,
            ties: 0,
            totalPoints: 0,
            totalCorrect: 0,
            totalAnswered: 0,
            bestStreak: 0,
            fastestWinAvgMs: null,
            topicStats: {},
        })
        expect(fresh.every((t) => !t.earned)).toBe(true)
    })

    it('persists and loads local profile cosmetics cleanly', () => {
        saveLocalProfile({
            displayName: '  Sir Cedric  ',
            avatarId: 'owl',
            frameId: 'royal_gold',
            titleId: 'grand_maester',
            tableTheme: 'forest_felt',
        })

        expect(loadLocalProfile()).toEqual({
            displayName: 'Sir Cedric',
            avatarId: 'owl',
            frameId: 'royal_gold',
            titleId: 'grand_maester',
            tableTheme: 'forest_felt',
        })
    })
})
