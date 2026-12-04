import { describe, it, expect, beforeEach } from 'vitest'
import {
    decodeHtmlEntities,
    getTimerColor,
    loadGameState,
    saveGameState,
    getMatchCredentials,
    formatRoomCode,
    parseRoomCode,
    getPlayerAvatar,
} from '../lib/gameLogic'

describe('gameLogic utilities', () => {
    beforeEach(() => {
        localStorage.clear()
    })

    it('decodes named, decimal, and hex HTML entities completely', () => {
        expect(decodeHtmlEntities('L&ouml;ffel &amp; &Uuml;ber')).toBe('Löffel & Über')
        expect(decodeHtmlEntities('&Aring;ngstr&ouml;m &aring; &iacute; &oslash; &aelig;')).toBe('Ångström å í ø æ')
        expect(decodeHtmlEntities('10&nbsp;&micro;m &uacute;&euml;&iuml;')).toBe('10 µm úëï')
        expect(decodeHtmlEntities('Don&#039;t stop&#x27;s &#8364;5')).toBe("Don't stop's €5")
    })

    it('returns valid Tailwind timer color classes without burgundy-DEFAULT bug', () => {
        expect(getTimerColor(15, 20)).toBe('text-gold')
        expect(getTimerColor(8, 20)).toBe('text-amber-500')
        expect(getTimerColor(4, 20)).toBe('text-burgundy')
        expect(getTimerColor(0, 0)).toBe('text-burgundy')
    })

    it('safely returns null when localStorage contains corrupted JSON', () => {
        localStorage.setItem('quizexe_game_state', '{corrupt json')
        expect(loadGameState()).toBeNull()
    })

    it('isolates per-match player credentials across multiple matches', () => {
        saveGameState({
            matchId: 'match-a',
            playerId: 'p1-a',
            playerSecret: 'sec-a',
            opponentId: 'p2-a',
            currentQuestionOrder: 1,
            totalQuestions: 5,
            timePerQuestion: 15,
            topic: 'Science',
            difficulty: 'easy',
        })
        saveGameState({
            matchId: 'match-b',
            playerId: 'p1-b',
            playerSecret: 'sec-b',
            opponentId: 'p2-b',
            currentQuestionOrder: 1,
            totalQuestions: 5,
            timePerQuestion: 20,
            topic: 'History',
            difficulty: 'hard',
        })

        expect(getMatchCredentials('match-a')).toEqual({ playerId: 'p1-a', playerSecret: 'sec-a' })
        expect(getMatchCredentials('match-b')).toEqual({ playerId: 'p1-b', playerSecret: 'sec-b' })
    })

    it('formats and parses room codes accurately without 5-char hyphen false-positive', () => {
        expect(formatRoomCode('abcde')).toBe('ABC-DE')
        expect(parseRoomCode('ABC-DE')).toBe('ABCDE')
        expect(parseRoomCode('ABC-DE').length).toBe(5)
        expect(formatRoomCode('ab2cd9')).toBe('AB2-CD9')
        expect(parseRoomCode('AB2-CD9')).toBe('AB2CD9')
    })

    it('generates clean initials for avatars', () => {
        expect(getPlayerAvatar('  Arjun   Verma ')).toBe('AV')
        expect(getPlayerAvatar('Knight')).toBe('K')
        expect(getPlayerAvatar('   ')).toBe('??')
    })
})
