import { describe, it, expect, vi, afterEach } from 'vitest'
import { render, screen, fireEvent, act } from '@testing-library/react'
import { MemoryRouter } from 'react-router-dom'
import JoinRoom from '../pages/JoinRoom'
import CreateRoom from '../pages/CreateRoom'
import BattleProgressBar from '../components/BattleProgressBar'
import ErrorBoundary from '../components/ErrorBoundary'
import VsSplash from '../components/VsSplash'
import PlayerBadge from '../components/PlayerBadge'

describe('UI components & regression checks', () => {
    afterEach(() => {
        vi.useRealTimers()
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

    it('CreateRoom lists all 13 original and expanded trivia topics', () => {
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
        ])
    })
})
