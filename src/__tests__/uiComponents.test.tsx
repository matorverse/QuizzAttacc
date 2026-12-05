import { describe, it, expect, vi, afterEach } from 'vitest'
import { render, screen, fireEvent, act, waitFor, cleanup } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import JoinRoom from '../pages/JoinRoom'
import CreateRoom from '../pages/CreateRoom'
import GameArena from '../pages/GameArena'
import Home from '../pages/Home'
import { supabase } from '../lib/supabase'
import { saveGameState, saveWaitingRoom, saveLocalProfile, TRIVIA_TOPICS } from '../lib/gameLogic'
import BattleProgressBar from '../components/BattleProgressBar'
import ErrorBoundary from '../components/ErrorBoundary'
import VsSplash from '../components/VsSplash'
import PlayerBadge from '../components/PlayerBadge'

describe('UI components & regression checks', () => {
    afterEach(() => {
        cleanup()
        vi.useRealTimers()
        vi.restoreAllMocks()
        localStorage.clear()
        sessionStorage.clear()
    })

    it('JoinRoom prefills ?code= param and keeps Join disabled for 5 chars + hyphen (XXX-XX)', () => {
        render(
            <MemoryRouter initialEntries={['/join?code=ab2cd9']}>
                <JoinRoom />
            </MemoryRouter>
        )

        const nameInput = screen.getByPlaceholderText('Enter display name') as HTMLInputElement
        const codeInput = screen.getByPlaceholderText('XXX-XXX') as HTMLInputElement
        const submitBtn = screen.getByRole('button', { name: /Join Duel/i }) as HTMLButtonElement

        expect(codeInput.value).toBe('AB2-CD9')

        fireEvent.change(nameInput, { target: { value: 'Knight' } })
        expect(submitBtn.disabled).toBe(false)

        fireEvent.change(codeInput, { target: { value: 'ABCDE' } })
        expect(codeInput.value).toBe('ABC-DE')
        expect(submitBtn.disabled).toBe(true)

        fireEvent.change(codeInput, { target: { value: 'ABCDEF' } })
        fireEvent.change(nameInput, { target: { value: ' A ' } })
        expect(submitBtn.disabled).toBe(true)
    })

    it('BattleProgressBar renders all 15 questions and opponent lock-in indicator', () => {
        render(
            <BattleProgressBar
                totalQuestions={15}
                currentQuestionOrder={3}
                opponentQuestionOrder={5}
                opponentAnsweredCurrent={true}
                player1AvatarId="owl"
                player1FrameId="royal_gold"
                player2AvatarId="dragon"
                player2FrameId="burgundy"
                player1Name="Host"
                player2Name="Guest"
            />
        )

        expect(screen.getByText('Q1')).toBeTruthy()
        expect(screen.getByText('Q15')).toBeTruthy()
        expect(screen.getByTitle('Opponent Locked In!')).toBeTruthy()
    })

    it('PlayerBadge displays title ribbon when showTitle is enabled', () => {
        render(<PlayerBadge avatarId="crown" frameId="royal_gold" titleId="grand_maester" showTitle />)
        expect(screen.getByText('Grand Maester')).toBeTruthy()
    })

    it('VsSplash shows both challengers, H2H record, host table felt, and triggers onComplete after 3s', () => {
        vi.useFakeTimers()
        const onComplete = vi.fn()

        render(
            <VsSplash
                me={{ name: 'Alice', avatarId: 'owl', frameId: 'silver', titleId: 'ink_scholar' }}
                opponent={{ name: 'Bob', avatarId: 'dragon', frameId: 'burgundy', titleId: 'quickdraw' }}
                topic="Science"
                difficulty="hard"
                questionCount={10}
                timePerQuestion={15}
                tableTheme="forest_felt"
                h2h={{ myWins: 3, opponentWins: 1, ties: 0 }}
                onComplete={onComplete}
            />
        )

        expect(screen.getByText('Alice')).toBeTruthy()
        expect(screen.getByText('Bob')).toBeTruthy()
        expect(screen.getByText('Series Record: 3W – 1L')).toBeTruthy()
        expect(screen.getByText('Table Felt: Emerald Tavern Felt')).toBeTruthy()
        expect(screen.getByTestId('vs-countdown').textContent).toBe('3')

        act(() => {
            vi.advanceTimersByTime(3200)
        })
        expect(onComplete).toHaveBeenCalledTimes(1)
    })

    it('ErrorBoundary catches render failures and shows Return to Tavern Hall recovery UI', () => {
        const consoleSpy = vi.spyOn(console, 'error').mockImplementation(() => {})
        const Boom = () => {
            throw new Error('Test render fault')
        }

        render(
            <ErrorBoundary>
                <Boom />
            </ErrorBoundary>
        )

        expect(screen.getByText('Table Interrupted')).toBeTruthy()
        expect(screen.getByText('Test render fault')).toBeTruthy()
        expect(screen.getByRole('button', { name: /Return to Tavern Hall/i })).toBeTruthy()
        consoleSpy.mockRestore()
    })

    it('CreateRoom lists all 15 original and expanded trivia topics', () => {
        render(
            <MemoryRouter>
                <CreateRoom />
            </MemoryRouter>
        )

        const topicSelect = screen.getByLabelText(/Topic/i) as HTMLSelectElement
        const options = Array.from(topicSelect.options).map((o) => o.value)
        expect(options).toEqual([
            'General Knowledge',
            'Science',
            'History',
            'Pop Culture',
            'Sports',
            'Movies',
            'TV Shows',
            'Video Games',
            'Music',
            'Anime & Manga',
            'Mythology',
            'Geography',
            'Tech & Computing',
            'Comics',
            'Marvel',
        ])
    })

    it('GameArena updates remote myScore and opponentScore live after submitting an answer', async () => {
        const matchId = '11111111-1111-4111-8111-111111111111'
        const playerId = '22222222-2222-4222-8222-222222222222'
        const opponentId = '33333333-3333-4333-8333-333333333333'

        saveGameState({
            matchId,
            playerId,
            playerSecret: '44444444-4444-4444-8444-444444444444',
            opponentId,
            currentQuestionOrder: 1,
            totalQuestions: 5,
            timePerQuestion: 15,
            topic: 'Marvel',
            difficulty: 'medium',
        })

        const sendMock = vi.fn().mockResolvedValue('ok')
        const fakeChannel: any = {
            on: vi.fn().mockReturnThis(),
            subscribe: vi.fn((cb?: (st: string) => void) => {
                if (cb) cb('SUBSCRIBED')
                return fakeChannel
            }),
            send: sendMock,
            unsubscribe: vi.fn().mockResolvedValue('ok'),
        }
        vi.spyOn(supabase, 'channel').mockReturnValue(fakeChannel)

        const rpcSpy = vi.spyOn(supabase, 'rpc').mockImplementation((fn: string) => {
            if (fn === 'submit_player_answer') {
                return Promise.resolve({
                    data: {
                        success: true,
                        isCorrect: true,
                        correctAnswerIndex: 0,
                        explanation: 'Vibranium forms Captain America’s shield.',
                        scoreId: 'sc-row-1',
                        myTotalScore: 142,
                        opponentTotalScore: 118,
                        score: {
                            basePoints: 100,
                            timeBonus: 42,
                            streakMultiplier: 1,
                            totalPoints: 142,
                            currentStreak: 1,
                        },
                        matchComplete: false,
                    },
                    error: null,
                }) as any
            }
            return Promise.resolve({
                data: {
                    success: true,
                    match: { id: matchId, status: 'active', player1Id: playerId, player2Id: opponentId },
                    scores: { myScore: 0, opponentScore: 0, myStreak: 0, opponentStreak: 0 },
                    progress: {
                        myAnsweredCount: 0,
                        nextOrder: 1,
                        opponentAnsweredCount: 0,
                        opponentQuestionOrder: 1,
                        questionElapsedMs: 0,
                        hasStartedQ1: true,
                    },
                },
                error: null,
            }) as any
        })

        const prefetchedState = {
            success: true,
            match: { id: matchId, status: 'active', player1Id: playerId, player2Id: opponentId },
            roomSettings: { topic: 'Marvel', difficulty: 'medium', questionCount: 5, timePerQuestion: 15, tableTheme: 'mahogany' },
            players: { myName: 'Tony', opponentName: 'Steve' },
            scores: { myScore: 0, opponentScore: 0, myStreak: 0, opponentStreak: 0 },
            progress: {
                myAnsweredCount: 0,
                nextOrder: 1,
                opponentAnsweredCount: 0,
                opponentQuestionOrder: 1,
                questionElapsedMs: 0,
                hasStartedQ1: true,
            },
            questions: [
                {
                    id: 'q-1',
                    question_order: 1,
                    topic: 'Marvel',
                    difficulty: 'medium',
                    question_text: 'Which rare metal forms Captain America’s circular shield?',
                    options: ['Vibranium', 'Uru', 'Adamantium', 'Promethium'],
                },
            ],
        }

        render(
            <MemoryRouter initialEntries={[{ pathname: `/game/${matchId}`, state: { prefetchedState } }]}>
                <Routes>
                    <Route path="/game/:matchId" element={<GameArena />} />
                </Routes>
            </MemoryRouter>
        )

        expect(screen.getByText('🤝 TIED MATCH')).toBeTruthy()
        expect(screen.getAllByText('0').length).toBeGreaterThanOrEqual(2)

        fireEvent.click(screen.getByRole('button', { name: /Vibranium/i }))

        await waitFor(() => {
            expect(rpcSpy).toHaveBeenCalledWith('submit_player_answer', expect.objectContaining({ p_match_id: matchId }))
            expect(screen.getByText('142')).toBeTruthy()
            expect(screen.getByText('118')).toBeTruthy()
            expect(screen.getByText('👑 LEADING BY +24 PTS')).toBeTruthy()
        })

        expect(sendMock).toHaveBeenCalledWith(
            expect.objectContaining({
                type: 'broadcast',
                event: 'SCORE_UPDATED',
                payload: expect.objectContaining({
                    playerId,
                    totalScore: 142,
                    currentStreak: 1,
                }),
            })
        )
    })

    it('Home renders upgraded Host/Join cards, felt identity, non-clickable 15-topic showcase, and waiting room resume link', () => {
        saveLocalProfile({
            displayName: 'Arthur',
            titleId: 'grand_maester',
            tableTheme: 'forest_felt',
        })
        saveWaitingRoom({
            roomCode: 'XYZ789',
            matchId: 'match-wait-1',
            playerId: 'p1',
            isLocal: false,
            topic: 'Marvel',
            difficulty: 'medium',
            questionCount: 10,
            timePerQuestion: 15,
        })

        render(
            <MemoryRouter>
                <Home />
            </MemoryRouter>
        )

        expect(screen.getByText('Arthur')).toBeTruthy()
        expect(screen.getByText(/Grand Maester • Profile/i)).toBeTruthy()
        expect(screen.getByText('Online or Local Duel')).toBeTruthy()
        expect(screen.getByRole('link', { name: /Host a Table/i }).getAttribute('href')).toBe('/create')
        expect(screen.getByRole('link', { name: /Join a Duel/i }).getAttribute('href')).toBe('/join')
        expect(screen.getByRole('link', { name: /XYZ789/i }).getAttribute('href')).toBe('/create')
        expect(screen.queryByRole('textbox')).toBeNull()

        for (const topic of TRIVIA_TOPICS) {
            expect(screen.getByText(topic)).toBeTruthy()
            expect(screen.queryByRole('link', { name: topic })).toBeNull()
            expect(screen.queryByRole('button', { name: topic })).toBeNull()
        }
    })
})
