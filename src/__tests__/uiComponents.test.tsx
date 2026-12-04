import { describe, it, expect, vi } from 'vitest'
import { render, screen, fireEvent } from '@testing-library/react'
import { MemoryRouter } from 'react-router-dom'
import JoinRoom from '../pages/JoinRoom'
import BattleProgressBar from '../components/BattleProgressBar'
import ErrorBoundary from '../components/ErrorBoundary'

describe('UI components & regression checks', () => {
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

        // 5 code chars formatted as 'ABC-DE' (string length === 6) MUST keep button disabled
        fireEvent.change(codeInput, { target: { value: 'ABCDE' } })
        expect(codeInput.value).toBe('ABC-DE')
        expect(submitBtn.disabled).toBe(true)

        // Single-char display name with spaces must keep button disabled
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
                player1Avatar="P1"
                player2Avatar="P2"
                player1Name="Host"
                player2Name="Guest"
            />
        )

        expect(screen.getByText('Q1')).toBeTruthy()
        expect(screen.getByText('Q15')).toBeTruthy()
        expect(screen.getByTitle('Opponent Locked In!')).toBeTruthy()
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
})
