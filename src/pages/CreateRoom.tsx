import { useState, useEffect, useRef, useCallback } from 'react'
import { useNavigate } from 'react-router-dom'
import { supabase, ensureAnonSession, MatchArenaState } from '../lib/supabase'
import {
    saveGameState,
    saveDisplayName,
    loadLocalProfile,
    saveLocalProfile,
    consumeRematchPreset,
    saveWaitingRoom,
    loadWaitingRoom,
    clearWaitingRoom,
    getPersistentIdentity,
    savePersistentIdentity,
} from '../lib/gameLogic'
import { TABLE_THEMES, TableThemeId } from '../lib/cosmetics'
import {
    playClick,
    playOptionTick,
    playRoomCreated,
    playCopyCode,
    playOpponentJoined,
    setBgmScene,
    preloadBgmTrack,
} from '../lib/audio'

const TOPICS = [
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
]
const DIFFICULTIES = ['easy', 'medium', 'hard'] as const
const QUESTION_COUNTS = [5, 10, 15]
const TIME_OPTIONS = [10, 15, 20, 30]

function withTimeout<T>(promise: Promise<T>, ms: number, label: string): Promise<T> {
    let timer: ReturnType<typeof setTimeout>
    return Promise.race([
        promise.finally(() => clearTimeout(timer)),
        new Promise<never>((_, reject) => {
            timer = setTimeout(() => reject(new Error(label)), ms)
        }),
    ])
}

export default function CreateRoom() {
    const navigate = useNavigate()
    const [loading, setLoading] = useState(false)
    const [error, setError] = useState('')
    const [offerLocalFallback, setOfferLocalFallback] = useState(false)
    const [roomCode, setRoomCode] = useState('')
    const [activeMatchId, setActiveMatchId] = useState('')
    const [activePlayerId, setActivePlayerId] = useState('')
    const [activePlayerSecret, setActivePlayerSecret] = useState<string | undefined>(undefined)
    const [isLocalRoom, setIsLocalRoom] = useState(false)
    const [copiedType, setCopiedType] = useState<'code' | 'link' | null>(null)

    const channelRef = useRef<ReturnType<typeof supabase.channel> | null>(null)
    const pollIntervalRef = useRef<ReturnType<typeof setInterval> | null>(null)
    const localUnsubRef = useRef<(() => void) | null>(null)
    const navigatedRef = useRef(false)

    const [formData, setFormData] = useState(() => {
        const prof = loadLocalProfile()
        return {
            displayName: prof.displayName,
            topic: TOPICS[0],
            difficulty: 'medium' as (typeof DIFFICULTIES)[number],
            questionCount: 10,
            timePerQuestion: 15,
            tableTheme: (prof.tableTheme as TableThemeId) || 'mahogany',
        }
    })

    const cleanupListeners = useCallback(() => {
        if (channelRef.current) {
            channelRef.current.unsubscribe()
            channelRef.current = null
        }
        if (pollIntervalRef.current) {
            clearInterval(pollIntervalRef.current)
            pollIntervalRef.current = null
        }
        if (localUnsubRef.current) {
            localUnsubRef.current()
            localUnsubRef.current = null
        }
    }, [])

    const enterArena = useCallback(
        (matchId: string, arenaPrefetch?: MatchArenaState | null) => {
            if (navigatedRef.current) return
            navigatedRef.current = true
            playOpponentJoined()
            cleanupListeners()
            clearWaitingRoom()
            navigate(`/game/${matchId}`, {
                state: arenaPrefetch
                    ? {
                          prefetchedState: arenaPrefetch,
                      }
                    : undefined,
            })
        },
        [cleanupListeners, navigate]
    )

    const attachRemoteWaitListeners = useCallback(
        (matchId: string, playerId: string, playerSecret?: string) => {
            void import('./GameArena')

            const checkMatchActive = async () => {
                if (navigatedRef.current) return
                try {
                    const { data } = await supabase.rpc('get_match_arena_state', {
                        p_match_id: matchId,
                        p_player_id: playerId,
                        p_player_secret: playerSecret ?? null,
                        p_begin_question: false,
                    })
                    if (data?.success && data.match?.status === 'active') {
                        enterArena(matchId, data as MatchArenaState)
                    } else if (data?.success && data.match?.status === 'abandoned') {
                        cleanupListeners()
                        clearWaitingRoom()
                        setRoomCode('')
                        setError('Table expired or was closed.')
                    }
                } catch {
                    // Transient polling hiccup ignored; next interval retries
                }
            }

            void checkMatchActive()

            if (!pollIntervalRef.current) {
                pollIntervalRef.current = setInterval(() => {
                    void checkMatchActive()
                }, 1500)
            }

            const channel = supabase
                .channel(`match:${matchId}`)
                .on(
                    'postgres_changes',
                    {
                        event: 'UPDATE',
                        schema: 'public',
                        table: 'matches',
                        filter: `id=eq.${matchId}`,
                    },
                    (payload) => {
                        if (payload.new?.status === 'active') {
                            void checkMatchActive()
                        }
                    }
                )
                .on('broadcast', { event: 'PLAYER_JOINED' }, () => {
                    void checkMatchActive()
                })
                .subscribe()

            channelRef.current = channel
        },
        [cleanupListeners, enterArena]
    )

    const attachLocalWaitListeners = useCallback(
        async (matchId: string) => {
            void import('./GameArena')
            const { subscribeDuelEvents, getLocalMatch } = await import('../lib/localDuel')
            const existing = getLocalMatch(matchId)
            if (existing?.status === 'active') {
                enterArena(matchId)
                return
            }
            const unsub = subscribeDuelEvents(matchId, (event) => {
                if (event === 'PLAYER_JOINED') {
                    enterArena(matchId)
                }
            })
            localUnsubRef.current = unsub
        },
        [enterArena]
    )

    useEffect(() => {
        const preset = consumeRematchPreset()
        if (preset) {
            setFormData((prev) => ({
                ...prev,
                topic: preset.topic || prev.topic,
                difficulty: preset.difficulty || prev.difficulty,
                questionCount: preset.questionCount || prev.questionCount,
                timePerQuestion: preset.timePerQuestion || prev.timePerQuestion,
                tableTheme: (preset.tableTheme as TableThemeId) || prev.tableTheme,
            }))
        }

        const waiting = loadWaitingRoom()
        if (waiting) {
            setRoomCode(waiting.roomCode)
            setActiveMatchId(waiting.matchId)
            setActivePlayerId(waiting.playerId)
            setActivePlayerSecret(waiting.playerSecret)
            setIsLocalRoom(waiting.isLocal)
            if (waiting.isLocal) {
                void attachLocalWaitListeners(waiting.matchId)
            } else {
                attachRemoteWaitListeners(waiting.matchId, waiting.playerId, waiting.playerSecret)
            }
        }

        return () => {
            cleanupListeners()
        }
    }, [attachLocalWaitListeners, attachRemoteWaitListeners, cleanupListeners])

    const startLocalTable = async () => {
        setError('')
        setOfferLocalFallback(false)
        setLoading(true)
        try {
            const cleanName = formData.displayName.trim()
            const prof = loadLocalProfile()
            saveDisplayName(cleanName)
            saveLocalProfile({ displayName: cleanName, tableTheme: formData.tableTheme })

            const { createLocalDuel } = await import('../lib/localDuel')
            const localResult = createLocalDuel({
                ...formData,
                displayName: cleanName,
                avatarId: prof.avatarId,
                frameId: prof.frameId,
                titleId: prof.titleId,
                tableTheme: formData.tableTheme,
            })

            navigatedRef.current = false
            setRoomCode(localResult.roomCode)
            setActiveMatchId(localResult.matchId)
            setActivePlayerId(localResult.playerId)
            setActivePlayerSecret(undefined)
            setIsLocalRoom(true)

            saveGameState({
                matchId: localResult.matchId,
                playerId: localResult.playerId,
                opponentId: '',
                currentQuestionOrder: 1,
                totalQuestions: formData.questionCount,
                timePerQuestion: formData.timePerQuestion,
                topic: formData.topic,
                difficulty: formData.difficulty,
                isLocal: true,
            })

            saveWaitingRoom({
                roomCode: localResult.roomCode,
                matchId: localResult.matchId,
                playerId: localResult.playerId,
                isLocal: true,
                topic: formData.topic,
                difficulty: formData.difficulty,
                questionCount: formData.questionCount,
                timePerQuestion: formData.timePerQuestion,
            })

            await attachLocalWaitListeners(localResult.matchId)
            playRoomCreated()
            setBgmScene('waiting')
            preloadBgmTrack('arcane-duel')
        } catch (localErr: any) {
            setError(localErr?.message || 'Failed to create local duel')
        } finally {
            setLoading(false)
        }
    }

    const handleCreate = async (e: React.FormEvent) => {
        e.preventDefault()
        setError('')
        setOfferLocalFallback(false)

        const cleanName = formData.displayName.trim()
        if (cleanName.length < 2 || cleanName.length > 30) {
            setError('Display name must be between 2 and 30 characters')
            return
        }

        saveDisplayName(cleanName)
        saveLocalProfile({ displayName: cleanName, tableTheme: formData.tableTheme })

        if (typeof navigator !== 'undefined' && navigator.onLine === false) {
            await startLocalTable()
            return
        }

        setLoading(true)
        try {
            await withTimeout(ensureAnonSession(), 3000, 'Auth setup timed out').catch(() => {})

            const persistent = getPersistentIdentity()
            const localProf = loadLocalProfile()
            const payload = {
                displayName: cleanName,
                topic: formData.topic,
                difficulty: formData.difficulty,
                questionCount: formData.questionCount,
                timePerQuestion: formData.timePerQuestion,
                tableTheme: formData.tableTheme,
                playerId: persistent?.playerId ?? null,
                playerSecret: persistent?.playerSecret ?? null,
            }

            let result: any = null

            const { data: rpcData, error: rpcError } = await withTimeout(
                Promise.resolve(
                    supabase.rpc('create_room_and_match', {
                        p_display_name: payload.displayName,
                        p_topic: payload.topic,
                        p_difficulty: payload.difficulty,
                        p_question_count: payload.questionCount,
                        p_time_per_question: payload.timePerQuestion,
                        p_player_id: payload.playerId,
                        p_player_secret: payload.playerSecret,
                        p_table_theme: payload.tableTheme,
                    })
                ),
                8000,
                'Server request timed out'
            )

            if (!rpcError && rpcData) {
                if (!rpcData.success) {
                    throw new Error(rpcData.error || 'Failed to create table')
                }
                result = rpcData
            } else {
                const { data: funcData, error: funcError } = await withTimeout(
                    supabase.functions.invoke('create-room', { body: payload }),
                    8000,
                    'Edge function timed out'
                )
                if (funcError) throw new Error(funcError.message || 'Unable to reach game server')
                if (!funcData?.success) throw new Error(funcData?.error || 'Failed to create room')
                result = funcData
            }

            // Ensure player's saved crest/frame/title are synced on server if customized locally
            if (result.playerId) {
                savePersistentIdentity(result.playerId, result.playerSecret)
                void supabase.rpc('update_player_profile', {
                    p_player_id: result.playerId,
                    p_display_name: cleanName,
                    p_avatar_id: localProf.avatarId,
                    p_frame_id: localProf.frameId,
                    p_title_id: localProf.titleId,
                    p_table_theme: formData.tableTheme,
                    p_player_secret: result.playerSecret ?? null,
                })
            }

            navigatedRef.current = false
            setRoomCode(result.roomCode)
            setActiveMatchId(result.matchId)
            setActivePlayerId(result.playerId)
            setActivePlayerSecret(result.playerSecret)
            setIsLocalRoom(false)

            saveGameState({
                matchId: result.matchId,
                playerId: result.playerId,
                playerSecret: result.playerSecret,
                opponentId: '',
                currentQuestionOrder: 1,
                totalQuestions: formData.questionCount,
                timePerQuestion: formData.timePerQuestion,
                topic: formData.topic,
                difficulty: formData.difficulty,
                isLocal: false,
            })

            saveWaitingRoom({
                roomCode: result.roomCode,
                matchId: result.matchId,
                playerId: result.playerId,
                playerSecret: result.playerSecret,
                isLocal: false,
                topic: formData.topic,
                difficulty: formData.difficulty,
                questionCount: formData.questionCount,
                timePerQuestion: formData.timePerQuestion,
            })

            attachRemoteWaitListeners(result.matchId, result.playerId, result.playerSecret)
            playRoomCreated()
            setBgmScene('waiting')
            preloadBgmTrack('arcane-duel')
        } catch (err: any) {
            const msg = err?.message || 'Unable to reach remote tavern server.'
            setError(msg)
            const isLogicalValidation =
                msg.includes('Display name') ||
                msg.includes('Rate limit') ||
                msg.includes('Invalid')
            if (!isLogicalValidation) {
                setOfferLocalFallback(true)
            }
        } finally {
            setLoading(false)
        }
    }

    const handleCancelTable = async () => {
        playClick()
        setBgmScene('hall')
        cleanupListeners()
        clearWaitingRoom()
        if (activeMatchId && activePlayerId) {
            if (isLocalRoom) {
                const { cancelLocalWaitingRoom } = await import('../lib/localDuel')
                cancelLocalWaitingRoom(activeMatchId)
            } else {
                try {
                    await supabase.rpc('cancel_waiting_room', {
                        p_match_id: activeMatchId,
                        p_player_id: activePlayerId,
                        p_player_secret: activePlayerSecret ?? null,
                    })
                } catch {
                    // Best-effort cancellation
                }
            }
        }
        setRoomCode('')
        setActiveMatchId('')
        setIsLocalRoom(false)
    }

    const inviteUrl = roomCode ? `${window.location.origin}/join?code=${roomCode}` : ''

    const copyText = async (text: string, type: 'code' | 'link') => {
        try {
            await navigator.clipboard.writeText(text)
            playCopyCode()
            setCopiedType(type)
            setTimeout(() => setCopiedType((prev) => (prev === type ? null : prev)), 2000)
        } catch {
            // Clipboard permission denied fallback
        }
    }

    const shareRoom = async () => {
        if (typeof navigator.share === 'function') {
            try {
                await navigator.share({
                    title: 'Join my QuizzAttacc battle!',
                    text: `Join my QuizzAttacc duel! Table code: ${roomCode}`,
                    url: inviteUrl,
                })
                return
            } catch {
                // Fall back to copy
            }
        }
        await copyText(inviteUrl, 'link')
    }

    return (
        <div className="min-h-[100dvh] flex items-center justify-center p-4">
            <div className="max-w-md w-full">
                <button
                    type="button"
                    onClick={() => {
                        playClick()
                        navigate('/')
                    }}
                    className="mb-4 text-parchment-muted hover:text-gold transition-colors flex items-center gap-2 font-serif text-sm"
                >
                    ← Back to Hall
                </button>

                <div className="card-parchment">
                    <h2 className="text-3xl font-serif font-bold mb-6 text-parchment-text border-b border-parchment-border pb-3">
                        Host a Table
                    </h2>

                    {!roomCode ? (
                        <form onSubmit={handleCreate} className="space-y-5">
                            <div>
                                <label htmlFor="create-display-name" className="block text-sm font-serif font-bold text-parchment-text mb-2">
                                    Your Display Name
                                </label>
                                <input
                                    id="create-display-name"
                                    type="text"
                                    className="input"
                                    placeholder="Enter display name"
                                    value={formData.displayName}
                                    onChange={(e) => setFormData({ ...formData, displayName: e.target.value })}
                                    minLength={2}
                                    maxLength={30}
                                    required
                                />
                            </div>

                            <div>
                                <label htmlFor="create-topic" className="block text-sm font-serif font-bold text-parchment-text mb-2">
                                    Trivia Topic
                                </label>
                                <select
                                    id="create-topic"
                                    className="input"
                                    value={formData.topic}
                                    onChange={(e) => {
                                        playOptionTick()
                                        setFormData({ ...formData, topic: e.target.value })
                                    }}
                                >
                                    {TOPICS.map((topic) => (
                                        <option key={topic} value={topic}>
                                            {topic}
                                        </option>
                                    ))}
                                </select>
                            </div>

                            <div>
                                <label className="block text-sm font-serif font-bold text-parchment-text mb-2">Difficulty</label>
                                <div className="grid grid-cols-3 gap-2">
                                    {DIFFICULTIES.map((diff) => (
                                        <button
                                            key={diff}
                                            type="button"
                                            onClick={() => {
                                                playOptionTick()
                                                setFormData({ ...formData, difficulty: diff })
                                            }}
                                            className={`py-2 px-3 rounded-xl border text-xs font-serif font-bold capitalize transition-all ${formData.difficulty === diff
                                                ? 'bg-wood-medium text-gold border-gold shadow-sm'
                                                : 'bg-parchment-dark/40 text-parchment-text border-parchment-border hover:bg-parchment'
                                                }`}
                                        >
                                            {diff}
                                        </button>
                                    ))}
                                </div>
                            </div>

                            <div>
                                <label className="block text-sm font-serif font-bold text-parchment-text mb-2">Number of Questions</label>
                                <div className="grid grid-cols-3 gap-2">
                                    {QUESTION_COUNTS.map((count) => (
                                        <button
                                            key={count}
                                            type="button"
                                            onClick={() => {
                                                playOptionTick()
                                                setFormData({ ...formData, questionCount: count })
                                            }}
                                            className={`py-2 px-3 rounded-xl border text-xs font-serif font-bold transition-all ${formData.questionCount === count
                                                ? 'bg-wood-medium text-gold border-gold shadow-sm'
                                                : 'bg-parchment-dark/40 text-parchment-text border-parchment-border hover:bg-parchment'
                                                }`}
                                        >
                                            {count} Questions
                                        </button>
                                    ))}
                                </div>
                            </div>

                            <div>
                                <label className="block text-sm font-serif font-bold text-parchment-text mb-2">Time per Question</label>
                                <div className="grid grid-cols-4 gap-2">
                                    {TIME_OPTIONS.map((time) => (
                                        <button
                                            key={time}
                                            type="button"
                                            onClick={() => {
                                                playOptionTick()
                                                setFormData({ ...formData, timePerQuestion: time })
                                            }}
                                            className={`py-2 px-3 rounded-xl border text-xs font-serif font-bold transition-all ${formData.timePerQuestion === time
                                                ? 'bg-wood-medium text-gold border-gold shadow-sm'
                                                : 'bg-parchment-dark/40 text-parchment-text border-parchment-border hover:bg-parchment'
                                                }`}
                                        >
                                            {time}s
                                        </button>
                                    ))}
                                </div>
                            </div>

                            <div>
                                <label className="block text-sm font-serif font-bold text-parchment-text mb-2">
                                    Table Felt (Shared by Host)
                                </label>
                                <div className="grid grid-cols-2 gap-2">
                                    {TABLE_THEMES.map((theme) => (
                                        <button
                                            key={theme.id}
                                            type="button"
                                            onClick={() => {
                                                playOptionTick()
                                                setFormData({ ...formData, tableTheme: theme.id })
                                            }}
                                            className={`py-2 px-2.5 rounded-xl border text-xs font-serif font-bold flex items-center gap-2 transition-all ${
                                                formData.tableTheme === theme.id
                                                    ? 'bg-wood-medium text-gold border-gold shadow-sm'
                                                    : 'bg-parchment-dark/40 text-parchment-text border-parchment-border hover:bg-parchment'
                                            }`}
                                        >
                                            <span
                                                className="w-4 h-4 rounded-full border flex-shrink-0"
                                                style={{ backgroundColor: theme.swatchColor, borderColor: theme.accentColor }}
                                            />
                                            <span className="truncate">{theme.name}</span>
                                        </button>
                                    ))}
                                </div>
                            </div>

                            {error && (
                                <div className="bg-burgundy/10 border border-burgundy/40 text-burgundy p-3 rounded-xl text-xs font-serif space-y-2">
                                    <p>{error}</p>
                                    {offerLocalFallback && (
                                        <button
                                            type="button"
                                            onClick={startLocalTable}
                                            className="btn-secondary w-full py-2 text-xs"
                                        >
                                            🪵 Host Local Tab Duel Instead (Same Browser)
                                        </button>
                                    )}
                                </div>
                            )}

                            <button id="create-table-btn" type="submit" className="btn-primary w-full" disabled={loading}>
                                {loading ? 'Preparing Table...' : 'CREATE TABLE'}
                            </button>
                        </form>
                    ) : (
                        <div className="space-y-6 text-center animate-scale-in">
                            <div className="text-4xl mb-2">{isLocalRoom ? '🪵' : '📜'}</div>
                            <h3 className="text-xl font-serif font-bold text-parchment-text">
                                {isLocalRoom ? 'Local Tab Table Ready!' : 'Table Code Generated!'}
                            </h3>
                            <p className="text-sm font-serif text-parchment-muted">
                                {isLocalRoom
                                    ? 'Open another tab in this browser and join with this code:'
                                    : 'Share this code or invite link with your opponent to begin the duel:'}
                            </p>

                            <div className="wood-panel p-6 rounded-2xl border-2 border-gold/60 my-4 shadow-xl">
                                <div id="table-code-display" className="text-4xl font-serif font-bold tracking-widest text-gold-gradient select-all">
                                    {roomCode}
                                </div>
                            </div>

                            <div className="flex gap-3">
                                <button
                                    type="button"
                                    onClick={() => copyText(roomCode, 'code')}
                                    className="btn-secondary flex-1 text-sm"
                                >
                                    {copiedType === 'code' ? '✓ Copied!' : '📋 Copy Code'}
                                </button>
                                <button
                                    type="button"
                                    onClick={shareRoom}
                                    className="btn-primary flex-1 text-sm"
                                >
                                    {copiedType === 'link' ? '✓ Link Copied!' : '🔗 Share Invite'}
                                </button>
                            </div>

                            <div className="pt-4 border-t border-parchment-border flex items-center justify-center gap-3 text-xs font-serif text-parchment-muted">
                                <div className="w-2.5 h-2.5 rounded-full bg-gold animate-pulse"></div>
                                Waiting for opponent to join table...
                            </div>

                            <button
                                type="button"
                                onClick={handleCancelTable}
                                className="text-xs font-serif text-burgundy hover:underline"
                            >
                                Cancel Table & Adjust Rules
                            </button>
                        </div>
                    )}
                </div>
            </div>
        </div>
    )
}
