import { useState, useEffect, useCallback, useMemo, useRef } from 'react'
import { useParams, useNavigate } from 'react-router-dom'
import {
    supabase,
    ensureAnonSession,
    TournamentInfo,
    TournamentParticipant,
    TournamentSlot,
    TournamentStatePayload,
} from '../lib/supabase'
import {
    getPersistentIdentity,
    savePersistentIdentity,
    loadLocalProfile,
    saveDisplayName,
    saveLocalProfile,
    saveGameState,
    clearWaitingRoom,
    saveActiveTournament,
    clearActiveTournament,
    formatRoomCode,
    getTournamentRoundLabel,
    withTimeout,
    ConnectionState,
} from '../lib/gameLogic'
import { getTableThemeOption, getTitleOption } from '../lib/cosmetics'
import {
    playClick,
    playOptionTick,
    playCopyCode,
    playOpponentJoined,
    playVictory,
} from '../lib/audio'
import PlayerBadge from '../components/PlayerBadge'
import ConnectionStatus from '../components/ConnectionStatus'

export default function TournamentBracket() {
    const { tournamentId } = useParams<{ tournamentId: string }>()
    const navigate = useNavigate()

    const [loading, setLoading] = useState(true)
    const [busyAction, setBusyAction] = useState(false)
    const [error, setError] = useState<string | null>(null)
    const [actionError, setActionError] = useState<string | null>(null)
    const [copiedType, setCopiedType] = useState<'code' | 'link' | null>(null)
    const [connectionState, setConnectionState] = useState<ConnectionState>('connected')
    const [mobileRound, setMobileRound] = useState<number>(1)

    const [tournament, setTournament] = useState<TournamentInfo | null>(null)
    const [participants, setParticipants] = useState<TournamentParticipant[]>([])
    const [slots, setSlots] = useState<TournamentSlot[]>([])
    const [callerInfo, setCallerInfo] = useState<TournamentStatePayload['caller']>(undefined)

    const localProf = useMemo(() => loadLocalProfile(), [])
    const [claimName, setClaimName] = useState(localProf.displayName)
    const [walkoverSlot, setWalkoverSlot] = useState<TournamentSlot | null>(null)
    const [confirmCancel, setConfirmCancel] = useState(false)

    const isMountedRef = useRef(true)
    const hasLoadedRef = useRef(false)
    const refreshTimerRef = useRef<ReturnType<typeof setTimeout> | null>(null)
    const victoryChimedRef = useRef(false)

    const identity = useMemo(() => getPersistentIdentity(), [callerInfo?.playerId])

    const participantMap = useMemo(() => {
        const map = new Map<string, TournamentParticipant>()
        participants.forEach((p) => map.set(p.playerId, p))
        return map
    }, [participants])

    const slotsByRound = useMemo(() => {
        const grouped: Record<number, TournamentSlot[]> = {}
        slots.forEach((s) => {
            if (!grouped[s.roundNumber]) grouped[s.roundNumber] = []
            grouped[s.roundNumber].push(s)
        })
        Object.values(grouped).forEach((arr) => arr.sort((a, b) => a.slotIndex - b.slotIndex))
        return grouped
    }, [slots])

    const hasLiveMatches = useMemo(
        () => Boolean(tournament?.status === 'active' && slots.some((s) => s.status === 'ready' || s.status === 'active')),
        [tournament?.status, slots]
    )

    const refreshState = useCallback(async () => {
        if (!tournamentId || !isMountedRef.current) return
        try {
            const persistent = getPersistentIdentity()
            const { data, error: rpcErr } = await supabase.rpc('get_tournament_state', {
                p_tournament_id: tournamentId,
                p_player_id: persistent?.playerId ?? null,
                p_player_secret: persistent?.playerSecret ?? null,
            })

            if (!isMountedRef.current) return

            if (rpcErr || !data?.success) {
                setError(rpcErr?.message || data?.error || 'Tournament not found.')
                setLoading(false)
                return
            }

            const payload = data as TournamentStatePayload
            if (payload.tournament) {
                setTournament(payload.tournament)
                if (payload.tournament.status === 'finished' || payload.tournament.status === 'cancelled') {
                    clearActiveTournament()
                } else {
                    saveActiveTournament({
                        tournamentId: payload.tournament.id,
                        code: payload.tournament.code,
                        title: payload.tournament.title,
                    })
                }
            }

            setParticipants(payload.participants || [])
            setSlots(payload.slots || [])
            setCallerInfo(payload.caller)
            hasLoadedRef.current = true
            setError(null)
            setLoading(false)

            if (payload.caller?.myActiveMatchId) {
                void import('./GameArena')
            }

            if (
                payload.tournament?.status === 'finished' &&
                payload.tournament.championId &&
                payload.caller?.playerId === payload.tournament.championId &&
                !victoryChimedRef.current
            ) {
                victoryChimedRef.current = true
                playVictory()
            }
        } catch {
            if (isMountedRef.current && !hasLoadedRef.current) {
                setError('Unable to connect to the tournament hall.')
                setLoading(false)
            }
        }
    }, [tournamentId])

    const scheduleDebouncedRefresh = useCallback(() => {
        if (refreshTimerRef.current) clearTimeout(refreshTimerRef.current)
        refreshTimerRef.current = setTimeout(() => {
            void refreshState()
        }, 120)
    }, [refreshState])

    useEffect(() => {
        isMountedRef.current = true
        hasLoadedRef.current = false
        if (!tournamentId) {
            navigate('/tournament')
            return
        }

        void ensureAnonSession()
        void refreshState()

        // Single shared Realtime channel per tournament for lobbies, starts, live duel flips & completions
        const channel = supabase
            .channel(`tournament:${tournamentId}`)
            .on(
                'postgres_changes',
                {
                    event: '*',
                    schema: 'public',
                    table: 'tournaments',
                    filter: `id=eq.${tournamentId}`,
                },
                scheduleDebouncedRefresh
            )
            .on(
                'postgres_changes',
                {
                    event: '*',
                    schema: 'public',
                    table: 'tournament_participants',
                    filter: `tournament_id=eq.${tournamentId}`,
                },
                scheduleDebouncedRefresh
            )
            .on(
                'postgres_changes',
                {
                    event: '*',
                    schema: 'public',
                    table: 'tournament_slots',
                    filter: `tournament_id=eq.${tournamentId}`,
                },
                scheduleDebouncedRefresh
            )
            .subscribe((status) => {
                if (!isMountedRef.current) return
                if (status === 'SUBSCRIBED') {
                    setConnectionState((prev) => {
                        if (prev !== 'connected') void refreshState()
                        return 'connected'
                    })
                } else if (status === 'TIMED_OUT' || status === 'CLOSED') {
                    setConnectionState('reconnecting')
                } else if (status === 'CHANNEL_ERROR') {
                    setConnectionState('disconnected')
                }
            })

        const onVisible = () => {
            if (document.visibilityState === 'visible') {
                void refreshState()
            }
        }
        document.addEventListener('visibilitychange', onVisible)

        return () => {
            isMountedRef.current = false
            if (refreshTimerRef.current) clearTimeout(refreshTimerRef.current)
            channel.unsubscribe()
            document.removeEventListener('visibilitychange', onVisible)
        }
    }, [tournamentId, navigate, scheduleDebouncedRefresh])

    // Gentle low-load periodic score sync ONLY while matches are actively running and tab is visible
    useEffect(() => {
        if (!hasLiveMatches) return
        const interval = setInterval(() => {
            if (typeof document === 'undefined' || document.visibilityState === 'visible') {
                void refreshState()
            }
        }, 10000)
        return () => clearInterval(interval)
    }, [hasLiveMatches, refreshState])

    // Sync mobile active tab sensibly when round progresses
    useEffect(() => {
        if (!tournament || !slots.length) return
        if (callerInfo?.myActiveSlotId) {
            const mySlot = slots.find((s) => s.id === callerInfo.myActiveSlotId)
            if (mySlot) {
                setMobileRound(mySlot.roundNumber)
                return
            }
        }
        if (tournament.currentRound > 0) {
            setMobileRound(tournament.currentRound)
        }
    }, [tournament?.currentRound, callerInfo?.myActiveSlotId, slots.length])

    const handleLaunchMatch = (slot: TournamentSlot) => {
        if (!tournament || !slot.matchId || !callerInfo?.playerId) return
        const myId = callerInfo.playerId
        const oppId = slot.player1Id === myId ? slot.player2Id : slot.player1Id
        const me = participantMap.get(myId)
        const opp = oppId ? participantMap.get(oppId) : undefined

        clearWaitingRoom()
        saveGameState({
            matchId: slot.matchId,
            playerId: myId,
            playerSecret: identity?.playerSecret,
            opponentId: oppId || '',
            currentQuestionOrder: 1,
            totalQuestions: tournament.questionCount,
            timePerQuestion: tournament.timePerQuestion,
            topic: tournament.topic,
            difficulty: tournament.difficulty,
            isLocal: false,
        })

        playOpponentJoined()
        navigate(`/game/${slot.matchId}`, {
            state: {
                roomSettings: {
                    topic: tournament.topic,
                    difficulty: tournament.difficulty,
                    questionCount: tournament.questionCount,
                    timePerQuestion: tournament.timePerQuestion,
                    tableTheme: tournament.tableTheme,
                },
                myProfile: {
                    name: me?.displayName || localProf.displayName || 'You',
                    avatarId: me?.avatarId || localProf.avatarId,
                    frameId: me?.frameId || localProf.frameId,
                    titleId: me?.titleId || localProf.titleId,
                },
                opponentProfile: {
                    name: opp?.displayName || 'Challenger',
                    avatarId: opp?.avatarId || 'swords',
                    frameId: opp?.frameId || 'brass',
                    titleId: opp?.titleId || 'tavern_guest',
                },
            },
        })
    }

    const handleStartBracket = async () => {
        if (!tournament || !identity?.playerId) return
        setActionError(null)
        setBusyAction(true)
        playClick()

        try {
            const { data, error: rpcErr } = await withTimeout(
                Promise.resolve(
                    supabase.rpc('start_tournament_bracket', {
                        p_tournament_id: tournament.id,
                        p_player_id: identity.playerId,
                        p_player_secret: identity.playerSecret ?? null,
                    })
                ),
                10000,
                'Launch timed out'
            )
            if (rpcErr || !data?.success) {
                throw new Error(rpcErr?.message || data?.error || 'Could not launch bracket')
            }
            playOpponentJoined()
            await refreshState()
        } catch (err: any) {
            setActionError(err?.message || 'Unable to launch bracket.')
        } finally {
            setBusyAction(false)
        }
    }

    const handleClaimSeat = async (e: React.FormEvent) => {
        e.preventDefault()
        if (!tournament?.code) return
        const cleanName = claimName.trim()
        if (cleanName.length < 2 || cleanName.length > 30) {
            setActionError('Display name must be between 2 and 30 characters')
            return
        }

        setActionError(null)
        setBusyAction(true)
        saveDisplayName(cleanName)
        saveLocalProfile({ displayName: cleanName })

        try {
            await withTimeout(ensureAnonSession(), 3000, 'Auth setup timed out').catch(() => {})
            const persistent = getPersistentIdentity()
            const { data, error: rpcErr } = await supabase.rpc('join_tournament', {
                p_code: tournament.code,
                p_display_name: cleanName,
                p_player_id: persistent?.playerId ?? null,
                p_player_secret: persistent?.playerSecret ?? null,
            })
            if (rpcErr || !data?.success) {
                throw new Error(rpcErr?.message || data?.error || 'Failed to claim seat')
            }
            savePersistentIdentity(data.playerId, data.playerSecret)
            void supabase.rpc('update_player_profile', {
                p_player_id: data.playerId,
                p_display_name: cleanName,
                p_avatar_id: localProf.avatarId,
                p_frame_id: localProf.frameId,
                p_title_id: localProf.titleId,
                p_table_theme: localProf.tableTheme,
                p_player_secret: data.playerSecret ?? null,
            })
            playOpponentJoined()
            await refreshState()
        } catch (err: any) {
            setActionError(err?.message || 'Could not join tournament')
        } finally {
            setBusyAction(false)
        }
    }

    const handleLeaveLobby = async () => {
        if (!tournament || !identity?.playerId) return
        setActionError(null)
        setBusyAction(true)
        playClick()
        try {
            const { data, error: rpcErr } = await supabase.rpc('leave_tournament', {
                p_tournament_id: tournament.id,
                p_player_id: identity.playerId,
                p_player_secret: identity.playerSecret ?? null,
            })
            if (rpcErr || !data?.success) {
                throw new Error(rpcErr?.message || data?.error || 'Failed to leave tournament')
            }
            clearActiveTournament()
            navigate('/tournament')
        } catch (err: any) {
            setActionError(err?.message || 'Unable to leave lobby')
            setBusyAction(false)
        }
    }

    const handleCancelTournament = async () => {
        if (!tournament || !identity?.playerId) return
        setActionError(null)
        setBusyAction(true)
        playClick()
        try {
            const { data, error: rpcErr } = await supabase.rpc('cancel_tournament', {
                p_tournament_id: tournament.id,
                p_player_id: identity.playerId,
                p_player_secret: identity.playerSecret ?? null,
            })
            if (rpcErr || !data?.success) {
                throw new Error(rpcErr?.message || data?.error || 'Failed to cancel tournament')
            }
            clearActiveTournament()
            setConfirmCancel(false)
            await refreshState()
        } catch (err: any) {
            setActionError(err?.message || 'Unable to disband tournament')
        } finally {
            setBusyAction(false)
        }
    }

    const handleAwardWalkover = async (winnerId: string) => {
        if (!tournament || !walkoverSlot || !identity?.playerId) return
        setActionError(null)
        setBusyAction(true)
        playClick()
        try {
            const { data, error: rpcErr } = await supabase.rpc('conclude_stalled_tournament_slot', {
                p_tournament_id: tournament.id,
                p_slot_id: walkoverSlot.id,
                p_winner_id: winnerId,
                p_player_id: identity.playerId,
                p_player_secret: identity.playerSecret ?? null,
            })
            if (rpcErr || !data?.success) {
                throw new Error(rpcErr?.message || data?.error || 'Failed to resolve stalled match')
            }
            setWalkoverSlot(null)
            await refreshState()
        } catch (err: any) {
            setActionError(err?.message || 'Unable to conclude match')
        } finally {
            setBusyAction(false)
        }
    }

    const copyInvite = async (type: 'code' | 'link') => {
        if (!tournament?.code) return
        playCopyCode()
        const text =
            type === 'code'
                ? tournament.code
                : `${window.location.origin}/tournament?code=${tournament.code}`
        try {
            await navigator.clipboard.writeText(text)
            setCopiedType(type)
            setTimeout(() => setCopiedType(null), 2000)
        } catch {
            // Clipboard blocked; fallback silently
        }
    }

    const theme = getTableThemeOption(tournament?.tableTheme)

    if (loading) {
        return (
            <div className="min-h-[100dvh] flex items-center justify-center p-4" style={{ background: theme.backdropStyle }}>
                <div className="text-center">
                    <div className="w-14 h-14 border-4 border-gold border-t-transparent rounded-full animate-spin mx-auto mb-4"></div>
                    <p className="font-serif text-parchment-muted animate-pulse">Unrolling tournament bracket...</p>
                </div>
            </div>
        )
    }

    if (error || !tournament) {
        return (
            <div className="min-h-[100dvh] flex items-center justify-center p-4" style={{ background: theme.backdropStyle }}>
                <div className="card-parchment max-w-md w-full text-center space-y-5">
                    <div className="text-5xl">🏆</div>
                    <h1 className="text-2xl font-serif font-bold text-burgundy">Tournament Unavailable</h1>
                    <p className="text-sm font-body text-parchment-muted">{error || 'Could not load tournament bracket.'}</p>
                    <button
                        type="button"
                        onClick={() => {
                            clearActiveTournament()
                            navigate('/tournament')
                        }}
                        className="btn-primary w-full"
                    >
                        Back to Tournament Hall
                    </button>
                </div>
            </div>
        )
    }

    const myId = callerInfo?.playerId ?? null
    const isHost = Boolean(callerInfo?.isHost)
    const isParticipant = Boolean(callerInfo?.isParticipant)
    const myActiveSlot = callerInfo?.myActiveSlotId
        ? slots.find((s) => s.id === callerInfo.myActiveSlotId) || null
        : null
    const champion = tournament.championId ? participantMap.get(tournament.championId) || null : null
    const exactPlayersMet = participants.length === tournament.maxPlayers

    const renderSlotCard = (slot: TournamentSlot) => {
        const p1 = slot.player1Id ? participantMap.get(slot.player1Id) : undefined
        const p2 = slot.player2Id ? participantMap.get(slot.player2Id) : undefined
        const isMySlot = Boolean(myId && (slot.player1Id === myId || slot.player2Id === myId))
        const canPlayThisSlot = Boolean(
            isMySlot &&
                tournament.status === 'active' &&
                (slot.status === 'ready' || slot.status === 'active') &&
                slot.matchId
        )

        const roundShort =
            tournament.totalRounds - slot.roundNumber === 0
                ? 'Grand Final'
                : tournament.totalRounds - slot.roundNumber === 1
                  ? `SF ${slot.slotIndex}`
                  : `QF ${slot.slotIndex}`

        const statusBadge =
            slot.status === 'finished'
                ? { text: 'Complete', cls: 'bg-forest/20 text-emerald-300 border-emerald-500/40' }
                : slot.status === 'active'
                  ? { text: '⚔️ Live Duel', cls: 'bg-amber-500/20 text-gold-light border-gold/60 animate-pulse' }
                  : slot.status === 'ready'
                    ? { text: 'Ready to Play', cls: 'bg-gold/15 text-gold border-gold/50' }
                    : { text: 'Awaiting', cls: 'bg-wood-darker/70 text-parchment-muted border-gold/20' }

        const renderContenderRow = (
            player: TournamentParticipant | undefined,
            playerId: string | null | undefined,
            score: number
        ) => {
            const isSlotWinner = slot.status === 'finished' && slot.winnerId === playerId
            const isSlotLoser = slot.status === 'finished' && slot.loserId === playerId
            const isMeRow = Boolean(myId && playerId === myId)

            return (
                <div
                    className={`flex items-center justify-between gap-2 px-2.5 py-2 rounded-lg transition-colors ${
                        isSlotWinner
                            ? 'bg-forest/20 border border-emerald-500/40'
                            : isSlotLoser
                              ? 'bg-wood-darker/40 opacity-55'
                              : isMeRow
                                ? 'bg-gold/10 border border-gold/30'
                                : 'bg-wood-darker/60 border border-gold/10'
                    }`}
                >
                    <div className="flex items-center gap-2 min-w-0">
                        {player ? (
                            <>
                                <PlayerBadge avatarId={player.avatarId} frameId={player.frameId} size="pin" />
                                {player.seed && (
                                    <span className="text-[10px] font-mono text-gold/80 flex-shrink-0">#{player.seed}</span>
                                )}
                                <span
                                    className={`text-xs sm:text-sm font-serif truncate ${
                                        isSlotWinner
                                            ? 'font-bold text-gold-light'
                                            : isSlotLoser
                                              ? 'line-through text-parchment-muted'
                                              : 'text-parchment'
                                    }`}
                                >
                                    {player.displayName}
                                </span>
                            </>
                        ) : (
                            <span className="text-xs font-serif italic text-parchment-muted/70">TBD</span>
                        )}
                    </div>

                    <div className="flex items-center gap-1.5 flex-shrink-0">
                        {slot.status !== 'pending' && player && (
                            <span className="text-xs font-serif font-bold tabular-nums text-gold-light">
                                {score.toLocaleString()}
                            </span>
                        )}
                        {isSlotWinner && <span title="Match Winner">👑</span>}
                    </div>
                </div>
            )
        }

        return (
            <div
                key={slot.id}
                className={`wood-panel p-3 sm:p-3.5 transition-all ${
                    isMySlot && (slot.status === 'ready' || slot.status === 'active')
                        ? 'border-2 border-gold shadow-gold-glow'
                        : 'border border-gold/30'
                }`}
            >
                <div className="flex items-center justify-between gap-2 mb-2">
                    <span className="text-[10px] font-serif font-bold uppercase tracking-wider text-gold">
                        {roundShort}
                    </span>
                    <div className="flex items-center gap-1.5">
                        {slot.tiebreakApplied && (
                            <span
                                title="Resolved via Tournament Tiebreak (Accuracy / Top Seed)"
                                className="text-[10px] px-1.5 py-0.5 rounded bg-wood-darker border border-gold/30 text-gold"
                            >
                                ⚖️ TB
                            </span>
                        )}
                        <span className={`text-[10px] px-2 py-0.5 rounded-full border font-serif ${statusBadge.cls}`}>
                            {statusBadge.text}
                        </span>
                    </div>
                </div>

                <div className="space-y-1.5">
                    {renderContenderRow(p1, slot.player1Id, slot.player1Score)}
                    {renderContenderRow(p2, slot.player2Id, slot.player2Score)}
                </div>

                {(canPlayThisSlot || (isHost && (slot.status === 'ready' || slot.status === 'active'))) && (
                    <div className="mt-2.5 pt-2 border-t border-gold/15 flex items-center justify-between gap-2">
                        {canPlayThisSlot ? (
                            <button
                                type="button"
                                onClick={() => handleLaunchMatch(slot)}
                                className="btn-primary py-1.5 px-3 text-xs flex-1"
                            >
                                ⚔️ Play Match
                            </button>
                        ) : (
                            <span className="text-[10px] font-serif text-parchment-muted">In Progress</span>
                        )}

                        {isHost && (slot.status === 'ready' || slot.status === 'active') && p1 && p2 && (
                            <button
                                type="button"
                                title="Resolve Stalled Match (Walkover)"
                                onClick={() => {
                                    playOptionTick()
                                    setWalkoverSlot(slot)
                                }}
                                className="px-2 py-1 rounded-lg bg-wood-darker border border-gold/25 hover:border-gold text-[10px] font-serif text-parchment-muted hover:text-gold transition-colors"
                            >
                                ⚖️ Resolve
                            </button>
                        )}
                    </div>
                )}
            </div>
        )
    }

    const roundNumbers = Array.from({ length: tournament.totalRounds }, (_, idx) => idx + 1)

    return (
        <div className="min-h-[100dvh] p-4 sm:p-6 md:p-8" style={{ background: theme.backdropStyle }}>
            <div className="max-w-6xl mx-auto">
                {/* Top Navigation & Connection Bar */}
                <div className="flex flex-wrap items-center justify-between gap-3 mb-5">
                    <div className="flex items-center gap-3">
                        <button
                            type="button"
                            onClick={() => {
                                playClick()
                                navigate('/tournament')
                            }}
                            className="text-parchment-muted hover:text-gold transition-colors font-serif text-sm"
                        >
                            ← Tournament Hall
                        </button>
                    </div>
                    <div className="flex items-center gap-2">
                        <ConnectionStatus state={connectionState} />
                        <button
                            type="button"
                            title="Refresh Bracket State"
                            onClick={() => {
                                playOptionTick()
                                void refreshState()
                            }}
                            className="px-2.5 py-1 rounded-full bg-wood-dark border border-gold/30 hover:border-gold text-xs font-serif text-gold transition-colors"
                        >
                            ↻ Sync
                        </button>
                    </div>
                </div>

                {/* Cup Banner Header */}
                <div className={`wood-panel border-2 ${theme.panelBorderClass} p-5 sm:p-6 mb-6`}>
                    <div className="flex flex-col md:flex-row md:items-center md:justify-between gap-4">
                        <div>
                            <div className="inline-flex items-center gap-2 px-3 py-0.5 rounded-full bg-wood-darker border border-gold/35 text-[11px] font-serif text-gold uppercase tracking-wider mb-2">
                                🏆 {tournament.maxPlayers}-Player Single Elimination • {tournament.seedingMode === 'random' ? 'Random Seeding' : 'Join Order'}
                            </div>
                            <h1 className="text-2xl sm:text-3xl md:text-4xl font-serif font-bold text-gold-gradient">
                                {tournament.title}
                            </h1>
                            <p className="text-xs sm:text-sm font-serif text-parchment-dark mt-1">
                                {tournament.topic} • <span className="capitalize">{tournament.difficulty}</span> •{' '}
                                {tournament.questionCount} Qs/Match • {tournament.timePerQuestion}s Timer
                            </p>
                        </div>

                        {tournament.code && (
                            <div className="flex flex-wrap items-center gap-2">
                                <div className="px-4 py-2 rounded-xl bg-wood-darker border border-gold/40 text-center">
                                    <div className="text-[10px] font-serif uppercase tracking-wider text-parchment-muted">
                                        Cup Code
                                    </div>
                                    <div className="text-lg sm:text-xl font-serif font-bold tracking-widest text-gold-light select-all">
                                        {formatRoomCode(tournament.code)}
                                    </div>
                                </div>
                                {tournament.status === 'lobby' && (
                                    <button
                                        type="button"
                                        onClick={() => copyInvite('link')}
                                        className="btn-secondary py-2 px-3.5 text-xs"
                                    >
                                        {copiedType === 'link' ? '✓ Invite Copied' : '🔗 Share Invite'}
                                    </button>
                                )}
                            </div>
                        )}
                    </div>
                </div>

                {actionError && (
                    <div className="mb-5 p-3.5 rounded-xl bg-burgundy/90 border border-rose-400/50 text-parchment text-xs font-serif flex items-center justify-between gap-3">
                        <span>{actionError}</span>
                        <button
                            type="button"
                            onClick={() => setActionError(null)}
                            className="text-gold-light hover:underline flex-shrink-0"
                        >
                            Dismiss
                        </button>
                    </div>
                )}

                {/* Cancelled View */}
                {tournament.status === 'cancelled' && (
                    <div className="card-parchment max-w-lg mx-auto text-center space-y-5">
                        <div className="text-5xl">🪵</div>
                        <h2 className="text-2xl font-serif font-bold text-burgundy">Tournament Disbanded</h2>
                        <p className="text-sm font-body text-parchment-muted">
                            The host closed this tournament cup. Start or join another cup anytime!
                        </p>
                        <button
                            type="button"
                            onClick={() => {
                                clearActiveTournament()
                                navigate('/tournament')
                            }}
                            className="btn-primary w-full"
                        >
                            Return to Tournament Hall
                        </button>
                    </div>
                )}

                {/* Lobby Phase (Strict 4 or 8 Players) */}
                {tournament.status === 'lobby' && (
                    <div className="space-y-6">
                        {!isParticipant && participants.length < tournament.maxPlayers && (
                            <form onSubmit={handleClaimSeat} className="card-parchment max-w-lg mx-auto space-y-4">
                                <h2 className="text-xl font-serif font-bold text-parchment-text">
                                    Claim an Open Seat ({participants.length}/{tournament.maxPlayers})
                                </h2>
                                <div className="flex flex-col sm:flex-row gap-3">
                                    <input
                                        type="text"
                                        className="input flex-1"
                                        placeholder="Your display name"
                                        value={claimName}
                                        onChange={(e) => setClaimName(e.target.value)}
                                        minLength={2}
                                        maxLength={30}
                                        required
                                    />
                                    <button type="submit" className="btn-primary" disabled={busyAction}>
                                        {busyAction ? 'Joining...' : 'Take Seat'}
                                    </button>
                                </div>
                            </form>
                        )}

                        <div className="card-parchment space-y-5">
                            <div className="flex flex-col sm:flex-row sm:items-center sm:justify-between gap-3 border-b border-parchment-border pb-4">
                                <div>
                                    <h2 className="text-xl sm:text-2xl font-serif font-bold text-parchment-text">
                                        Challenger Roster ({participants.length} / {tournament.maxPlayers})
                                    </h2>
                                    <p className="text-xs font-serif text-parchment-muted">
                                        {exactPlayersMet
                                            ? 'All seats filled! Ready for the host to launch the bracket.'
                                            : `Exact power-of-2 rule: Waiting for ${tournament.maxPlayers - participants.length} more duelist(s).`}
                                    </p>
                                </div>
                                {tournament.code && (
                                    <button
                                        type="button"
                                        onClick={() => copyInvite('code')}
                                        className="btn-secondary py-2 px-4 text-xs self-start sm:self-auto"
                                    >
                                        {copiedType === 'code' ? '✓ Code Copied' : `📋 Copy ${formatRoomCode(tournament.code)}`}
                                    </button>
                                )}
                            </div>

                            {/* Seat Grid */}
                            <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-4 gap-3">
                                {Array.from({ length: tournament.maxPlayers }, (_, idx) => {
                                    const p = participants[idx]
                                    if (!p) {
                                        return (
                                            <div
                                                key={`empty-${idx}`}
                                                className="p-4 rounded-xl border-2 border-dashed border-parchment-border/80 bg-parchment-dark/25 flex items-center gap-3"
                                            >
                                                <div className="w-10 h-10 rounded-full border-2 border-dashed border-parchment-border flex items-center justify-center text-parchment-muted font-serif text-sm">
                                                    {idx + 1}
                                                </div>
                                                <div>
                                                    <div className="text-sm font-serif text-parchment-muted italic">
                                                        Open Seat #{idx + 1}
                                                    </div>
                                                    <div className="text-[11px] font-body text-parchment-muted/70">
                                                        Share invite code...
                                                    </div>
                                                </div>
                                            </div>
                                        )
                                    }

                                    const isMe = p.playerId === myId
                                    return (
                                        <div
                                            key={p.playerId}
                                            className={`p-3.5 rounded-xl border-2 flex items-center gap-3 ${
                                                isMe
                                                    ? 'bg-wood-medium text-parchment border-gold shadow-sm'
                                                    : 'bg-parchment-dark/45 text-parchment-text border-parchment-border'
                                            }`}
                                        >
                                            <PlayerBadge avatarId={p.avatarId} frameId={p.frameId} size="md" />
                                            <div className="min-w-0 flex-1">
                                                <div className="flex items-center gap-1.5">
                                                    <span className="font-serif font-bold text-sm truncate">
                                                        {p.displayName}
                                                    </span>
                                                    {p.isHost && (
                                                        <span className="text-[10px] px-1.5 py-0.5 rounded bg-gold/25 text-gold border border-gold/40 font-serif">
                                                            Host
                                                        </span>
                                                    )}
                                                </div>
                                                <div
                                                    className={`text-[11px] font-serif truncate ${
                                                        isMe ? 'text-gold-light/85' : 'text-parchment-muted'
                                                    }`}
                                                >
                                                    {getTitleOption(p.titleId).label}
                                                </div>
                                            </div>
                                        </div>
                                    )
                                })}
                            </div>

                            {/* Host / Participant Lobby Controls */}
                            <div className="pt-3 border-t border-parchment-border flex flex-col sm:flex-row items-center justify-between gap-3">
                                {isHost ? (
                                    <>
                                        <button
                                            id="start-tournament-btn"
                                            type="button"
                                            disabled={!exactPlayersMet || busyAction}
                                            onClick={handleStartBracket}
                                            className="btn-primary w-full sm:w-auto"
                                        >
                                            {busyAction
                                                ? 'Generating Seeds & Scrolls...'
                                                : exactPlayersMet
                                                  ? '⚔️ LAUNCH TOURNAMENT BRACKET'
                                                  : `Waiting for ${tournament.maxPlayers - participants.length} More Player(s)`}
                                        </button>

                                        {!confirmCancel ? (
                                            <button
                                                type="button"
                                                onClick={() => setConfirmCancel(true)}
                                                className="text-xs font-serif text-burgundy hover:underline"
                                            >
                                                Disband Tournament
                                            </button>
                                        ) : (
                                            <div className="flex items-center gap-2">
                                                <span className="text-xs font-serif text-burgundy">Disband cup?</span>
                                                <button
                                                    type="button"
                                                    disabled={busyAction}
                                                    onClick={handleCancelTournament}
                                                    className="px-3 py-1 rounded-lg bg-burgundy text-parchment text-xs font-serif"
                                                >
                                                    Confirm
                                                </button>
                                                <button
                                                    type="button"
                                                    onClick={() => setConfirmCancel(false)}
                                                    className="px-2.5 py-1 rounded-lg bg-parchment-dark text-xs font-serif"
                                                >
                                                    Keep
                                                </button>
                                            </div>
                                        )}
                                    </>
                                ) : isParticipant ? (
                                    <div className="w-full flex flex-col sm:flex-row items-center justify-between gap-3">
                                        <div className="flex items-center gap-2 text-xs font-serif text-parchment-muted">
                                            <div className="w-2.5 h-2.5 rounded-full bg-gold animate-pulse" />
                                            Waiting for the host to launch the bracket once all {tournament.maxPlayers} seats are filled...
                                        </div>
                                        <button
                                            type="button"
                                            disabled={busyAction}
                                            onClick={handleLeaveLobby}
                                            className="text-xs font-serif text-burgundy hover:underline"
                                        >
                                            Leave Tournament
                                        </button>
                                    </div>
                                ) : (
                                    <div className="text-xs font-serif text-parchment-muted">
                                        Spectating open lobby ({participants.length}/{tournament.maxPlayers} seated).
                                    </div>
                                )}
                            </div>
                        </div>
                    </div>
                )}

                {/* Active & Finished Bracket View */}
                {(tournament.status === 'active' || tournament.status === 'finished') && (
                    <div className="space-y-6">
                        {/* Champion Podium Banner */}
                        {tournament.status === 'finished' && champion && (
                            <div className="wood-panel border-2 border-gold shadow-gold-glow p-6 text-center animate-scale-in space-y-4">
                                <div className="text-xs font-serif uppercase tracking-widest text-gold">
                                    👑 Tournament Champion Crowned 👑
                                </div>
                                <div className="flex flex-col items-center gap-2.5">
                                    <PlayerBadge
                                        avatarId={champion.avatarId}
                                        frameId={champion.frameId}
                                        titleId={champion.titleId}
                                        size="xl"
                                        showTitle
                                    />
                                    <h2 className="text-3xl sm:text-4xl font-serif font-bold text-gold-gradient">
                                        {champion.displayName}
                                    </h2>
                                    <p className="text-sm font-serif text-parchment-dark">
                                        {champion.playerId === myId
                                            ? 'You conquered the entire bracket and claimed the Golden Tavern Trophy!'
                                            : `${champion.displayName} won ${tournament.title}!`}
                                    </p>
                                </div>
                                <div className="flex flex-wrap justify-center gap-3 pt-2">
                                    <button
                                        type="button"
                                        onClick={() => {
                                            playClick()
                                            navigate('/tournament')
                                        }}
                                        className="btn-primary text-sm"
                                    >
                                        🏆 Host or Join New Cup
                                    </button>
                                    <button
                                        type="button"
                                        onClick={() => {
                                            playClick()
                                            navigate('/')
                                        }}
                                        className="btn-secondary text-sm"
                                    >
                                        🏠 Return to Hall
                                    </button>
                                </div>
                            </div>
                        )}

                        {/* Personalized Next Action Banner */}
                        {tournament.status === 'active' && isParticipant && (
                            <div className="wood-panel border border-gold/50 p-4 sm:p-5 flex flex-col sm:flex-row sm:items-center sm:justify-between gap-4">
                                {myActiveSlot ? (
                                    <>
                                        {(() => {
                                            const oppId =
                                                myActiveSlot.player1Id === myId
                                                    ? myActiveSlot.player2Id
                                                    : myActiveSlot.player1Id
                                            const opp = oppId ? participantMap.get(oppId) : undefined
                                            return (
                                                <div className="flex items-center gap-3.5">
                                                    {opp && (
                                                        <PlayerBadge
                                                            avatarId={opp.avatarId}
                                                            frameId={opp.frameId}
                                                            size="md"
                                                        />
                                                    )}
                                                    <div>
                                                        <div className="text-[11px] font-serif uppercase tracking-wider text-gold">
                                                            ⚔️ Your {getTournamentRoundLabel(myActiveSlot.roundNumber, tournament.totalRounds)} Duel is Ready!
                                                        </div>
                                                        <div className="text-base sm:text-lg font-serif font-bold text-gold-light">
                                                            vs {opp?.displayName || 'Opponent'}
                                                        </div>
                                                    </div>
                                                </div>
                                            )
                                        })()}
                                        <button
                                            id="enter-tournament-match-btn"
                                            type="button"
                                            onClick={() => handleLaunchMatch(myActiveSlot)}
                                            className="btn-primary sm:px-7"
                                        >
                                            ⚔️ Enter Match Arena
                                        </button>
                                    </>
                                ) : callerInfo?.eliminatedInRound ? (
                                    <div className="text-sm font-serif text-parchment-dark">
                                        🛡️ Eliminated in{' '}
                                        <span className="text-gold font-bold">
                                            {getTournamentRoundLabel(callerInfo.eliminatedInRound, tournament.totalRounds)}
                                        </span>{' '}
                                        — watching live bracket progression below.
                                    </div>
                                ) : (
                                    <div className="flex items-center gap-2.5 text-sm font-serif text-parchment-dark">
                                        <div className="w-2.5 h-2.5 rounded-full bg-gold animate-pulse flex-shrink-0" />
                                        You advanced! Waiting for the adjacent duel in the bracket to finish so your next match spawns automatically.
                                    </div>
                                )}
                            </div>
                        )}

                        {/* Mobile Round Selector (< md) */}
                        <div className="md:hidden space-y-4">
                            <div className="flex gap-2 overflow-x-auto pb-1">
                                {roundNumbers.map((rn) => (
                                    <button
                                        key={rn}
                                        type="button"
                                        onClick={() => {
                                            playOptionTick()
                                            setMobileRound(rn)
                                        }}
                                        className={`px-3.5 py-2 rounded-xl font-serif text-xs font-bold whitespace-nowrap border transition-all ${
                                            mobileRound === rn
                                                ? 'bg-wood-medium text-gold border-gold'
                                                : 'bg-wood-dark/80 text-parchment-muted border-gold/25'
                                        }`}
                                    >
                                        {getTournamentRoundLabel(rn, tournament.totalRounds)}
                                    </button>
                                ))}
                            </div>
                            <div className="space-y-3">
                                {(slotsByRound[mobileRound] || []).map((slot) => renderSlotCard(slot))}
                            </div>
                        </div>

                        {/* Desktop Elimination Tree Grid (md+) */}
                        <div
                            className={`hidden md:grid gap-6 items-stretch ${
                                tournament.totalRounds === 2 ? 'grid-cols-2' : 'grid-cols-3'
                            }`}
                        >
                            {roundNumbers.map((rn) => {
                                const roundSlots = slotsByRound[rn] || []
                                return (
                                    <div key={rn} className="flex flex-col">
                                        <div className="text-center mb-3 pb-2 border-b border-gold/25">
                                            <span className="text-xs font-serif font-bold uppercase tracking-widest text-gold">
                                                {getTournamentRoundLabel(rn, tournament.totalRounds)}
                                            </span>
                                        </div>
                                        <div className="flex-1 flex flex-col justify-around gap-4">
                                            {roundSlots.map((slot) => (
                                                <div key={slot.id} className="relative flex items-center">
                                                    <div className="flex-1">{renderSlotCard(slot)}</div>
                                                    {rn < tournament.totalRounds && (
                                                        <div
                                                            aria-hidden="true"
                                                            className="w-4 border-t-2 border-gold/35 flex-shrink-0"
                                                        />
                                                    )}
                                                </div>
                                            ))}
                                        </div>
                                    </div>
                                )
                            })}
                        </div>
                    </div>
                )}

                {/* Host Walkover Confirmation Modal */}
                {walkoverSlot && (
                    <div className="fixed inset-0 z-50 bg-black/75 flex items-center justify-center p-4">
                        <div className="card-parchment max-w-md w-full space-y-4 animate-scale-in">
                            <h3 className="text-xl font-serif font-bold text-parchment-text">
                                ⚖️ Resolve Stalled Match
                            </h3>
                            <p className="text-xs sm:text-sm font-body text-parchment-muted">
                                If a player disconnected or went AFK before completing this bracket duel, select the
                                advancing contender to unstick the bracket:
                            </p>
                            <div className="space-y-2.5">
                                {[walkoverSlot.player1Id, walkoverSlot.player2Id].map((pid) => {
                                    if (!pid) return null
                                    const player = participantMap.get(pid)
                                    return (
                                        <button
                                            key={pid}
                                            type="button"
                                            disabled={busyAction}
                                            onClick={() => handleAwardWalkover(pid)}
                                            className="btn-secondary w-full flex items-center justify-between gap-3 py-3"
                                        >
                                            <span className="flex items-center gap-2.5">
                                                {player && (
                                                    <PlayerBadge
                                                        avatarId={player.avatarId}
                                                        frameId={player.frameId}
                                                        size="sm"
                                                    />
                                                )}
                                                <span className="font-serif font-bold">{player?.displayName || 'Player'}</span>
                                            </span>
                                            <span className="text-xs font-serif text-forest font-bold">
                                                Advance →
                                            </span>
                                        </button>
                                    )
                                })}
                            </div>
                            <button
                                type="button"
                                onClick={() => setWalkoverSlot(null)}
                                className="text-xs font-serif text-parchment-muted hover:text-burgundy block mx-auto pt-1"
                            >
                                Cancel
                            </button>
                        </div>
                    </div>
                )}
            </div>
        </div>
    )
}
