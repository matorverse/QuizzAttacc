import { useState, useEffect } from 'react'
import { useParams, useNavigate } from 'react-router-dom'
import {
    supabase,
    MatchSummary,
    Player,
    MatchResultsPayload,
    MatchResultsTournamentInfo,
} from '../lib/supabase'
import {
    getMatchCredentials,
    getPersistentPlayerId,
    saveRematchPreset,
    clearRematchPreset,
    getTournamentRoundLabel,
} from '../lib/gameLogic'
import { getTableThemeOption } from '../lib/cosmetics'
import { playVictory, playTie, playDefeat, playClick } from '../lib/audio'
import PlayerBadge from '../components/PlayerBadge'

export default function Results() {
    const { matchId } = useParams<{ matchId: string }>()
    const navigate = useNavigate()
    const [loading, setLoading] = useState(true)
    const [error, setError] = useState<string | null>(null)
    const [summary, setSummary] = useState<MatchSummary | null>(null)
    const [player1, setPlayer1] = useState<Player | null>(null)
    const [player2, setPlayer2] = useState<Player | null>(null)
    const [tableTheme, setTableTheme] = useState('mahogany')
    const [forfeitNote, setForfeitNote] = useState<string | null>(null)
    const [isWinner, setIsWinner] = useState(false)
    const [tournamentInfo, setTournamentInfo] = useState<MatchResultsTournamentInfo | null>(null)

    useEffect(() => {
        if (!matchId) {
            navigate('/')
            return
        }

        let cancelled = false

        const computeLocalSummary = async (): Promise<MatchResultsPayload | null> => {
            const { getLocalMatch } = await import('../lib/localDuel')
            const lMatch = getLocalMatch(matchId)
            if (!lMatch) return null

            let p1Score = 0
            let p2Score = 0
            let p1Correct = 0
            let p2Correct = 0
            let p1TimeSum = 0
            let p2TimeSum = 0

            Object.values(lMatch.p1_scores).forEach((s) => {
                p1Score += s.totalPoints || 0
            })
            Object.values(lMatch.p2_scores).forEach((s) => {
                p2Score += s.totalPoints || 0
            })
            Object.values(lMatch.p1_answers).forEach((a) => {
                if (a.isCorrect) p1Correct++
                p1TimeSum += a.timeTakenMs || 0
            })
            Object.values(lMatch.p2_answers).forEach((a) => {
                if (a.isCorrect) p2Correct++
                p2TimeSum += a.timeTakenMs || 0
            })

            const p1Total = Object.keys(lMatch.p1_answers).length
            const p2Total = Object.keys(lMatch.p2_answers).length
            const p1Avg = p1Total > 0 ? Math.round(p1TimeSum / p1Total) : 0
            const p2Avg = p2Total > 0 ? Math.round(p2TimeSum / p2Total) : 0
            const p1Acc = p1Total > 0 ? Math.round((p1Correct / p1Total) * 100) : 0
            const p2Acc = p2Total > 0 ? Math.round((p2Correct / p2Total) * 100) : 0

            let winnerId: string | undefined
            if (lMatch.forfeited_by) {
                winnerId = lMatch.forfeited_by === lMatch.player1_id ? lMatch.player2_id : lMatch.player1_id
            } else if (p1Score > p2Score) {
                winnerId = lMatch.player1_id
            } else if (p2Score > p1Score) {
                winnerId = lMatch.player2_id
            } else if (p1Total > 0 && p2Total > 0 && p1Avg < p2Avg) {
                winnerId = lMatch.player1_id
            } else if (p1Total > 0 && p2Total > 0 && p2Avg < p1Avg) {
                winnerId = lMatch.player2_id
            }

            const startTs = lMatch.started_at
                ? new Date(lMatch.started_at).getTime()
                : new Date(lMatch.created_at).getTime()
            const finishTs = lMatch.finished_at ? new Date(lMatch.finished_at).getTime() : Date.now()
            const duration = Math.max(1, Math.round((finishTs - startTs) / 1000))

            return {
                success: true,
                summary: {
                    id: `local-${matchId}`,
                    match_id: matchId,
                    winner_id: winnerId,
                    player1_id: lMatch.player1_id,
                    player2_id: lMatch.player2_id,
                    player1_score: p1Score,
                    player2_score: p2Score,
                    player1_accuracy: p1Acc,
                    player2_accuracy: p2Acc,
                    player1_avg_time_ms: p1Avg,
                    player2_avg_time_ms: p2Avg,
                    total_duration_seconds: duration,
                    created_at: lMatch.finished_at || new Date().toISOString(),
                },
                player1: {
                    id: lMatch.player1_id,
                    display_name: lMatch.player1_name,
                    avatar_id: lMatch.p1_avatar_id,
                    frame_id: lMatch.p1_frame_id,
                    title_id: lMatch.p1_title_id,
                },
                player2: lMatch.player2_id
                    ? {
                          id: lMatch.player2_id,
                          display_name: lMatch.player2_name || 'Guest',
                          avatar_id: lMatch.p2_avatar_id,
                          frame_id: lMatch.p2_frame_id,
                          title_id: lMatch.p2_title_id,
                      }
                    : null,
                roomSettings: {
                    topic: lMatch.topic || lMatch.questions[0]?.topic || 'General Knowledge',
                    difficulty: (lMatch.difficulty || lMatch.questions[0]?.difficulty || 'medium') as 'easy' | 'medium' | 'hard',
                    questionCount: lMatch.questions.length,
                    timePerQuestion: lMatch.time_per_question || 15,
                    tableTheme: lMatch.table_theme || 'mahogany',
                },
                forfeitedBy: lMatch.forfeited_by ?? null,
                matchStatus: lMatch.status,
            }
        }

        const loadResults = async () => {
            try {
                let payload: MatchResultsPayload | null = null

                if (matchId.startsWith('match-')) {
                    payload = await computeLocalSummary()
                } else {
                    const { data, error: rpcErr } = await supabase.rpc('get_match_results', {
                        p_match_id: matchId,
                    })
                    if (!rpcErr && data?.success) {
                        payload = data as MatchResultsPayload
                    } else if (data && !data.success) {
                        setError(data.error || 'Match ledger not found.')
                    } else if (rpcErr) {
                        setError(rpcErr.message || 'Unable to load match results.')
                    }
                }

                if (cancelled) return

                if (!payload || !payload.summary) {
                    setError((prev) => prev || 'Match ledger not found or has expired.')
                    return
                }

                if (payload.matchStatus === 'abandoned') {
                    setError('This duel was abandoned before completion.')
                    return
                }

                setSummary(payload.summary)
                setPlayer1(payload.player1 || null)
                setPlayer2(payload.player2 || null)
                setTournamentInfo(payload.tournament || null)

                if (payload.tournament?.tournamentId) {
                    void import('./TournamentBracket')
                }

                if (payload.roomSettings) {
                    if (payload.roomSettings.tableTheme) {
                        setTableTheme(payload.roomSettings.tableTheme)
                    }
                    saveRematchPreset(payload.roomSettings)
                }

                if (payload.forfeitedBy) {
                    const forfeiterName =
                        payload.forfeitedBy === payload.player1?.id
                            ? payload.player1?.display_name
                            : payload.player2?.display_name
                    setForfeitNote(
                        payload.forfeitReason === 'opponent_timeout'
                            ? `${forfeiterName || 'Opponent'} timed out after the grace period.`
                            : payload.forfeitReason === 'host_walkover'
                              ? `Bracket walkover awarded against ${forfeiterName || 'challenger'}.`
                              : `${forfeiterName || 'A challenger'} conceded the duel.`
                    )
                }

                const matchCreds = getMatchCredentials(matchId)
                const myId = matchCreds?.playerId || getPersistentPlayerId()
                const effectiveWinnerId = payload.tournament?.slotWinnerId ?? payload.summary.winner_id

                if (!effectiveWinnerId) {
                    playTie()
                } else if (myId) {
                    const won = effectiveWinnerId === myId
                    setIsWinner(won)
                    if (won) {
                        playVictory()
                    } else {
                        playDefeat()
                    }
                }
            } catch (err: any) {
                if (!cancelled) {
                    setError(err?.message || 'Error loading victory ledger.')
                }
            } finally {
                if (!cancelled) {
                    setLoading(false)
                }
            }
        }

        void loadResults()
        return () => {
            cancelled = true
        }
    }, [matchId, navigate])

    const activeTheme = getTableThemeOption(tableTheme)

    const handleInstantRematch = () => {
        playClick()
        navigate('/create')
    }

    const handleHostNewTable = () => {
        playClick()
        clearRematchPreset()
        navigate('/create')
    }

    if (loading) {
        return (
            <div
                className="min-h-[100dvh] flex items-center justify-center p-4"
                style={{ background: activeTheme.backdropStyle }}
            >
                <div className="text-center">
                    <div className="w-14 h-14 border-4 border-gold border-t-transparent rounded-full animate-spin mx-auto mb-4"></div>
                    <p className="font-serif text-parchment-muted">Calculating victory scrolls...</p>
                </div>
            </div>
        )
    }

    if (error || !summary) {
        return (
            <div
                className="min-h-[100dvh] flex items-center justify-center p-4"
                style={{ background: activeTheme.backdropStyle }}
            >
                <div className="card-parchment max-w-md w-full text-center space-y-5">
                    <div className="text-5xl">📜</div>
                    <h1 className="text-2xl font-serif font-bold text-burgundy">Ledger Unavailable</h1>
                    <p className="text-sm font-body text-parchment-muted">
                        {error || 'We could not find results for this duel.'}
                    </p>
                    <button
                        type="button"
                        onClick={() => navigate('/')}
                        className="btn-primary w-full"
                    >
                        Return to Tavern Hall
                    </button>
                </div>
            </div>
        )
    }

    const effectiveWinnerId = tournamentInfo?.slotWinnerId ?? summary.winner_id
    const isTie = !effectiveWinnerId
    const p1Name = player1?.display_name || 'Host'
    const p2Name = player2?.display_name || 'Waiting Guest'
    const p1Acc = Number(summary.player1_accuracy || 0)
    const p2Acc = Number(summary.player2_accuracy || 0)

    return (
        <div
            className="min-h-[100dvh] p-4 md:p-8"
            style={{ background: activeTheme.backdropStyle }}
        >
            <div className="max-w-4xl mx-auto">
                {/* Winner Announcement */}
                <div className="text-center mb-10 animate-scale-in">
                    {tournamentInfo && (
                        <div className="mb-3 inline-flex items-center gap-2 px-4 py-1.5 rounded-full bg-wood-dark/90 border border-gold/45 text-xs font-serif text-gold uppercase tracking-wider">
                            🏆 {tournamentInfo.title} • {getTournamentRoundLabel(tournamentInfo.roundNumber, tournamentInfo.totalRounds)}
                        </div>
                    )}
                    {isTie ? (
                        <>
                            <div className="text-6xl mb-3">🤝</div>
                            <h1 className="text-4xl md:text-6xl font-serif font-bold mb-2 text-gold-gradient">
                                Honorable Tie!
                            </h1>
                            <p className="text-lg font-serif text-parchment-dark">Both scholars fought to a perfect draw!</p>
                        </>
                    ) : isWinner ? (
                        <>
                            <div className="text-6xl mb-3">🏆</div>
                            <h1 className="text-4xl md:text-6xl font-serif font-bold mb-2 text-gold-gradient">
                                {tournamentInfo ? 'Bracket Victory!' : 'Victory is Yours!'}
                            </h1>
                            <p className="text-lg font-serif text-parchment-dark">
                                {tournamentInfo
                                    ? tournamentInfo.roundNumber >= tournamentInfo.totalRounds
                                        ? 'You claimed the Tournament Championship!'
                                        : 'You advance deeper into the tournament bracket!'
                                    : 'You have claimed top honor at the tavern table!'}
                            </p>
                        </>
                    ) : (
                        <>
                            <div className="text-6xl mb-3">🛡️</div>
                            <h1 className="text-4xl md:text-6xl font-serif font-bold mb-2 text-gold">
                                Valorous Effort!
                            </h1>
                            <p className="text-lg font-serif text-parchment-dark">
                                {tournamentInfo
                                    ? 'Eliminated from the bracket — cheer on the remaining finalists!'
                                    : 'A well-fought battle. Victory awaits next time!'}
                            </p>
                        </>
                    )}
                    {tournamentInfo?.tiebreakApplied && (
                        <div className="mt-3 inline-block px-4 py-1.5 rounded-full bg-wood-dark border border-gold/30 text-xs font-serif text-gold-light">
                            ⚖️ Bracket Tiebreak Applied: Higher accuracy / top seed advances
                        </div>
                    )}
                    {forfeitNote && (
                        <div className="mt-3 inline-block px-4 py-1.5 rounded-full bg-wood-dark border border-gold/30 text-xs font-serif text-gold-light">
                            ⚖️ {forfeitNote}
                        </div>
                    )}
                </div>

                {/* Score Comparison */}
                <div className="grid md:grid-cols-2 gap-6 mb-8">
                    {/* Player 1 */}
                    <div className={`card-parchment ${effectiveWinnerId === summary.player1_id ? 'border-2 border-gold ring-2 ring-gold/40' : ''}`}>
                        <div className="text-center">
                            <div className="flex justify-center mb-3">
                                <PlayerBadge
                                    avatarId={player1?.avatar_id}
                                    frameId={player1?.frame_id}
                                    titleId={player1?.title_id}
                                    size="lg"
                                    showTitle
                                />
                            </div>
                            <h3 className="text-xl font-serif font-bold mb-1 text-parchment-text">{p1Name}</h3>
                            <div className="text-4xl font-serif font-bold text-wood-dark mb-4">
                                {summary.player1_score.toLocaleString()}
                            </div>
                            <div className="space-y-1.5 text-xs font-serif text-parchment-muted border-t border-parchment-border pt-3">
                                <div>Accuracy: <span className="text-parchment-text font-bold">{p1Acc.toFixed(1)}%</span></div>
                                <div>Average Response: <span className="text-parchment-text font-bold">{(summary.player1_avg_time_ms / 1000).toFixed(1)}s</span></div>
                            </div>
                        </div>
                    </div>

                    {/* Player 2 */}
                    <div className={`card-parchment ${summary.player2_id && effectiveWinnerId === summary.player2_id ? 'border-2 border-gold ring-2 ring-gold/40' : ''}`}>
                        <div className="text-center">
                            <div className="flex justify-center mb-3">
                                <PlayerBadge
                                    avatarId={player2?.avatar_id}
                                    frameId={player2?.frame_id}
                                    titleId={player2?.title_id}
                                    size="lg"
                                    showTitle={Boolean(player2)}
                                />
                            </div>
                            <h3 className="text-xl font-serif font-bold mb-1 text-parchment-text">{p2Name}</h3>
                            <div className="text-4xl font-serif font-bold text-wood-dark mb-4">
                                {summary.player2_score.toLocaleString()}
                            </div>
                            <div className="space-y-1.5 text-xs font-serif text-parchment-muted border-t border-parchment-border pt-3">
                                <div>Accuracy: <span className="text-parchment-text font-bold">{p2Acc.toFixed(1)}%</span></div>
                                <div>Average Response: <span className="text-parchment-text font-bold">{(summary.player2_avg_time_ms / 1000).toFixed(1)}s</span></div>
                            </div>
                        </div>
                    </div>
                </div>

                {/* Match Stats Scroll */}
                <div className={`wood-panel border-2 ${activeTheme.panelBorderClass} mb-8`}>
                    <h3 className="text-base font-serif font-bold mb-4 text-center text-gold uppercase tracking-widest border-b border-gold/20 pb-2">
                        📜 Match Ledger 📜
                    </h3>
                    <div className="grid grid-cols-3 gap-4 text-center font-serif">
                        <div>
                            <div className="text-2xl md:text-3xl font-bold text-gold-light mb-1">
                                {Math.floor(summary.total_duration_seconds / 60)}:{(summary.total_duration_seconds % 60).toString().padStart(2, '0')}
                            </div>
                            <div className="text-xs text-parchment-muted">Duration</div>
                        </div>
                        <div>
                            <div className="text-2xl md:text-3xl font-bold text-gold mb-1">
                                {(summary.player1_score + summary.player2_score).toLocaleString()}
                            </div>
                            <div className="text-xs text-parchment-muted">Total Points</div>
                        </div>
                        <div>
                            <div className="text-2xl md:text-3xl font-bold text-gold-light mb-1">
                                {Math.abs(summary.player1_score - summary.player2_score).toLocaleString()}
                            </div>
                            <div className="text-xs text-parchment-muted">Point Differential</div>
                        </div>
                    </div>
                </div>

                {/* Actions */}
                <div className="flex flex-col sm:flex-row gap-4 justify-center">
                    {tournamentInfo ? (
                        <button
                            type="button"
                            id="back-to-bracket-btn"
                            onClick={() => {
                                playClick()
                                navigate(`/tournament/${tournamentInfo.tournamentId}`)
                            }}
                            className="btn-primary flex items-center justify-center gap-2"
                        >
                            🏆 Return to Tournament Bracket
                        </button>
                    ) : (
                        <>
                            <button
                                type="button"
                                id="instant-rematch-btn"
                                onClick={handleInstantRematch}
                                className="btn-primary flex items-center justify-center gap-2"
                            >
                                ⚡ Instant Rematch
                            </button>
                            <button
                                type="button"
                                onClick={handleHostNewTable}
                                className="btn-secondary flex items-center justify-center gap-2"
                            >
                                🔄 Host New Table
                            </button>
                        </>
                    )}
                    <button
                        type="button"
                        onClick={() => {
                            playClick()
                            navigate('/profile')
                        }}
                        className="btn-secondary flex items-center justify-center gap-2"
                    >
                        🪪 Profile
                    </button>
                    <button
                        type="button"
                        id="return-hall-btn"
                        onClick={() => {
                            playClick()
                            navigate('/')
                        }}
                        className="btn-secondary flex items-center justify-center gap-2"
                    >
                        🏠 Return to Hall
                    </button>
                </div>
            </div>
        </div>
    )
}
