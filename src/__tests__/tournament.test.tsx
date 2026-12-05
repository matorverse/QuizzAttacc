import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { render, screen, fireEvent, waitFor, cleanup } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import Home from '../pages/Home'
import TournamentHub from '../pages/TournamentHub'
import TournamentBracket from '../pages/TournamentBracket'
import Results from '../pages/Results'
import { supabase } from '../lib/supabase'
import {
    savePersistentIdentity,
    saveActiveTournament,
    loadActiveTournament,
    clearActiveTournament,
    getTournamentRoundLabel,
    getMatchCredentials,
} from '../lib/gameLogic'

function mockRealtimeChannel() {
    const fakeChannel: any = {
        on: vi.fn().mockImplementation(() => fakeChannel),
        subscribe: vi.fn().mockImplementation((cb?: (status: string) => void) => {
            if (cb) cb('SUBSCRIBED')
            return fakeChannel
        }),
        unsubscribe: vi.fn().mockResolvedValue('ok'),
    }
    vi.spyOn(supabase, 'channel').mockReturnValue(fakeChannel)
    return fakeChannel
}

describe('Single-elimination tournament feature', () => {
    beforeEach(() => {
        vi.spyOn(supabase.auth, 'getSession').mockResolvedValue({
            data: { session: { user: { id: 'anon-test' } } as any },
            error: null,
        })
    })

    afterEach(() => {
        cleanup()
        vi.restoreAllMocks()
        localStorage.clear()
        sessionStorage.clear()
    })

    it('renders 3 equal Home action cards (Choice 3B) including separate Tournament button', () => {
        render(
            <MemoryRouter>
                <Home />
            </MemoryRouter>
        )

        const hostLink = screen.getByRole('link', { name: /Host a Table/i })
        const joinLink = screen.getByRole('link', { name: /Join a Duel/i })
        const tournamentLink = screen.getByRole('link', { name: /Tournament/i })

        expect(hostLink.getAttribute('href')).toBe('/create')
        expect(joinLink.getAttribute('href')).toBe('/join')
        expect(tournamentLink.getAttribute('href')).toBe('/tournament')
    })

    it('formats tournament round labels and persists active cup session cleanly', () => {
        expect(getTournamentRoundLabel(1, 2)).toBe('Semifinals')
        expect(getTournamentRoundLabel(2, 2)).toBe('Grand Final')
        expect(getTournamentRoundLabel(1, 3)).toBe('Quarterfinals')
        expect(getTournamentRoundLabel(2, 3)).toBe('Semifinals')
        expect(getTournamentRoundLabel(3, 3)).toBe('Grand Final')

        saveActiveTournament({ tournamentId: 'cup-1', code: 'CUP888', title: 'Grand Tavern Cup' })
        expect(loadActiveTournament()).toEqual({
            tournamentId: 'cup-1',
            code: 'CUP888',
            title: 'Grand Tavern Cup',
        })
        clearActiveTournament()
        expect(loadActiveTournament()).toBeNull()
    })

    it('TournamentHub prefills ?code= in Join tab, enforces 6-char code, and calls create_tournament with 8p/join_order', async () => {
        const rpcSpy = vi.spyOn(supabase, 'rpc').mockImplementation((fn: string) => {
            if (fn === 'create_tournament') {
                return Promise.resolve({
                    data: {
                        success: true,
                        tournamentId: 't-new-1',
                        code: 'TRN777',
                        playerId: 'host-p1',
                        playerSecret: 'host-sec-1',
                    },
                    error: null,
                }) as any
            }
            return Promise.resolve({ data: { success: true }, error: null }) as any
        })

        render(
            <MemoryRouter initialEntries={['/tournament?code=ab2cd9']}>
                <Routes>
                    <Route path="/tournament" element={<TournamentHub />} />
                    <Route path="/tournament/:tournamentId" element={<div>Bracket Destination</div>} />
                </Routes>
            </MemoryRouter>
        )

        const codeInput = screen.getByPlaceholderText('XXX-XXX') as HTMLInputElement
        expect(codeInput.value).toBe('AB2-CD9')

        const enterBtn = screen.getByRole('button', { name: /ENTER TOURNAMENT/i }) as HTMLButtonElement
        expect(enterBtn.disabled).toBe(true)

        // Switch to Host Bracket tab
        fireEvent.click(screen.getByRole('button', { name: /Host Bracket/i }))

        fireEvent.change(screen.getByLabelText(/Your Display Name/i), { target: { value: 'Arthur' } })
        fireEvent.change(screen.getByLabelText(/Cup Title/i), { target: { value: 'Camelot Cup' } })
        fireEvent.click(screen.getByRole('button', { name: /8 Players/i }))
        fireEvent.click(screen.getByRole('button', { name: /Join Order/i }))

        fireEvent.click(screen.getByRole('button', { name: /OPEN TOURNAMENT LOBBY/i }))

        await waitFor(() => {
            expect(rpcSpy).toHaveBeenCalledWith(
                'create_tournament',
                expect.objectContaining({
                    p_display_name: 'Arthur',
                    p_title: 'Camelot Cup',
                    p_max_players: 8,
                    p_seeding_mode: 'join_order',
                })
            )
            expect(screen.getByText('Bracket Destination')).toBeTruthy()
        })
    })

    it('TournamentBracket enforces exact power-of-2 seat requirement (1B) before enabling Launch', async () => {
        mockRealtimeChannel()
        savePersistentIdentity('p1', 'sec-1')

        const participants3 = [
            { playerId: 'p1', displayName: 'Alice', avatarId: 'crown', frameId: 'royal_gold', titleId: 'grand_maester', isHost: true, joinedAt: '2026-12-06T00:00:00Z' },
            { playerId: 'p2', displayName: 'Bob', avatarId: 'owl', frameId: 'brass', titleId: 'ink_scholar', isHost: false, joinedAt: '2026-12-06T00:01:00Z' },
            { playerId: 'p3', displayName: 'Cara', avatarId: 'dragon', frameId: 'burgundy', titleId: 'quickdraw', isHost: false, joinedAt: '2026-12-06T00:02:00Z' },
        ]

        let seatedCount = 3
        const rpcSpy = vi.spyOn(supabase, 'rpc').mockImplementation((fn: string) => {
            if (fn === 'get_tournament_state') {
                const list =
                    seatedCount === 3
                        ? participants3
                        : [
                              ...participants3,
                              { playerId: 'p4', displayName: 'Dan', avatarId: 'rook', frameId: 'silver', titleId: 'shieldbearer', isHost: false, joinedAt: '2026-12-06T00:03:00Z' },
                          ]
                return Promise.resolve({
                    data: {
                        success: true,
                        tournament: {
                            id: 't-strict-4',
                            code: 'QUAD44',
                            hostId: 'p1',
                            title: 'Strict 4 Cup',
                            topic: 'Comics',
                            difficulty: 'medium',
                            questionCount: 10,
                            timePerQuestion: 15,
                            tableTheme: 'mahogany',
                            maxPlayers: 4,
                            totalRounds: 2,
                            currentRound: 0,
                            seedingMode: 'random',
                            status: 'lobby',
                            createdAt: '2026-12-06T00:00:00Z',
                        },
                        participants: list,
                        slots: [],
                        caller: { playerId: 'p1', isParticipant: true, isHost: true },
                    },
                    error: null,
                }) as any
            }
            if (fn === 'start_tournament_bracket') {
                return Promise.resolve({ data: { success: true, status: 'active' }, error: null }) as any
            }
            return Promise.resolve({ data: { success: true }, error: null }) as any
        })

        render(
            <MemoryRouter initialEntries={['/tournament/t-strict-4']}>
                <Routes>
                    <Route path="/tournament/:tournamentId" element={<TournamentBracket />} />
                </Routes>
            </MemoryRouter>
        )

        const waitBtn = (await screen.findByRole('button', { name: /Waiting for 1 More Player/i })) as HTMLButtonElement
        expect(waitBtn.disabled).toBe(true)

        // Simulate 4th player joining and syncing
        seatedCount = 4
        fireEvent.click(screen.getByRole('button', { name: /Sync/i }))

        const launchBtn = (await screen.findByRole('button', { name: /LAUNCH TOURNAMENT BRACKET/i })) as HTMLButtonElement
        expect(launchBtn.disabled).toBe(false)

        fireEvent.click(launchBtn)
        await waitFor(() => {
            expect(rpcSpy).toHaveBeenCalledWith(
                'start_tournament_bracket',
                expect.objectContaining({ p_tournament_id: 't-strict-4', p_player_id: 'p1' })
            )
        })
    })

    it('TournamentBracket highlights ready async match and navigates into GameArena with match credentials', async () => {
        mockRealtimeChannel()
        savePersistentIdentity('p1', 'sec-1')

        vi.spyOn(supabase, 'rpc').mockResolvedValue({
            data: {
                success: true,
                tournament: {
                    id: 't-active-1',
                    code: 'PLAY88',
                    hostId: 'p1',
                    title: 'Marvel Masters',
                    topic: 'Marvel',
                    difficulty: 'hard',
                    questionCount: 5,
                    timePerQuestion: 20,
                    tableTheme: 'forest_felt',
                    maxPlayers: 4,
                    totalRounds: 2,
                    currentRound: 2,
                    seedingMode: 'join_order',
                    status: 'active',
                    createdAt: '2026-12-06T00:00:00Z',
                },
                participants: [
                    { playerId: 'p1', displayName: 'Tony', avatarId: 'crown', frameId: 'royal_gold', titleId: 'grand_maester', seed: 1, isHost: true, joinedAt: '2026-12-06T00:00:00Z' },
                    { playerId: 'p2', displayName: 'Bruce', avatarId: 'owl', frameId: 'forest', titleId: 'ink_scholar', seed: 2, eliminatedInRound: 1, isHost: false, joinedAt: '2026-12-06T00:01:00Z' },
                    { playerId: 'p3', displayName: 'Natasha', avatarId: 'swords', frameId: 'burgundy', titleId: 'quickdraw', seed: 3, isHost: false, joinedAt: '2026-12-06T00:02:00Z' },
                    { playerId: 'p4', displayName: 'Clint', avatarId: 'compass', frameId: 'silver', titleId: 'shieldbearer', seed: 4, eliminatedInRound: 1, isHost: false, joinedAt: '2026-12-06T00:03:00Z' },
                ],
                slots: [
                    { id: 's-1', roundNumber: 1, slotIndex: 1, matchId: 'm-sf1', player1Id: 'p1', player2Id: 'p4', player1Score: 520, player2Score: 310, winnerId: 'p1', loserId: 'p4', tiebreakApplied: false, status: 'finished' },
                    { id: 's-2', roundNumber: 1, slotIndex: 2, matchId: 'm-sf2', player1Id: 'p2', player2Id: 'p3', player1Score: 400, player2Score: 450, winnerId: 'p3', loserId: 'p2', tiebreakApplied: false, status: 'finished' },
                    { id: 's-3', roundNumber: 2, slotIndex: 1, matchId: 'm-final', player1Id: 'p1', player2Id: 'p3', player1Score: 0, player2Score: 0, winnerId: null, loserId: null, tiebreakApplied: false, status: 'ready' },
                ],
                caller: {
                    playerId: 'p1',
                    isParticipant: true,
                    isHost: true,
                    myActiveSlotId: 's-3',
                    myActiveMatchId: 'm-final',
                    eliminatedInRound: null,
                },
            },
            error: null,
        } as any)

        render(
            <MemoryRouter initialEntries={['/tournament/t-active-1']}>
                <Routes>
                    <Route path="/tournament/:tournamentId" element={<TournamentBracket />} />
                    <Route path="/game/:matchId" element={<div>Arena Match Screen</div>} />
                </Routes>
            </MemoryRouter>
        )

        const enterBtn = await screen.findByRole('button', { name: /Enter Match Arena/i })
        expect(screen.getByText(/vs Natasha/i)).toBeTruthy()

        fireEvent.click(enterBtn)
        await waitFor(() => {
            expect(screen.getByText('Arena Match Screen')).toBeTruthy()
        })
        expect(getMatchCredentials('m-final')).toEqual({ playerId: 'p1', playerSecret: 'sec-1' })
    })

    it('Results renders tournament tiebreak resolution and Return to Tournament Bracket CTA', async () => {
        savePersistentIdentity('p1', 'sec-1')

        vi.spyOn(supabase, 'rpc').mockResolvedValue({
            data: {
                success: true,
                summary: {
                    id: 'sum-1',
                    match_id: 'm-fin-tb',
                    winner_id: null,
                    player1_id: 'p1',
                    player2_id: 'p2',
                    player1_score: 500,
                    player2_score: 500,
                    player1_accuracy: 100,
                    player2_accuracy: 80,
                    player1_avg_time_ms: 2100,
                    player2_avg_time_ms: 2100,
                    total_duration_seconds: 45,
                    created_at: '2026-12-06T00:10:00Z',
                },
                player1: { id: 'p1', display_name: 'Alice' },
                player2: { id: 'p2', display_name: 'Bob' },
                roomSettings: { topic: 'Science', difficulty: 'medium', questionCount: 5, timePerQuestion: 15, tableTheme: 'mahogany' },
                tournament: {
                    tournamentId: 't-cup-tb',
                    title: 'Science Clash',
                    status: 'active',
                    roundNumber: 1,
                    totalRounds: 2,
                    slotIndex: 1,
                    slotWinnerId: 'p1',
                    tiebreakApplied: true,
                    championId: null,
                },
            },
            error: null,
        } as any)

        render(
            <MemoryRouter initialEntries={['/results/m-fin-tb']}>
                <Routes>
                    <Route path="/results/:matchId" element={<Results />} />
                    <Route path="/tournament/:tournamentId" element={<div>Bracket Screen</div>} />
                </Routes>
            </MemoryRouter>
        )

        expect(await screen.findByText(/Bracket Victory!/i)).toBeTruthy()
        expect(screen.getByText(/Bracket Tiebreak Applied/i)).toBeTruthy()
        expect(screen.queryByRole('button', { name: /Instant Rematch/i })).toBeNull()

        const backBtn = screen.getByRole('button', { name: /Return to Tournament Bracket/i })
        fireEvent.click(backBtn)

        await waitFor(() => {
            expect(screen.getByText('Bracket Screen')).toBeTruthy()
        })
    })
})
