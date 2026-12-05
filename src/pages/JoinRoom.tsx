import { useState, useEffect } from 'react'
import { useNavigate, useSearchParams } from 'react-router-dom'
import { supabase, ensureAnonSession } from '../lib/supabase'
import {
    formatRoomCode,
    parseRoomCode,
    saveGameState,
    saveDisplayName,
    loadLocalProfile,
    saveLocalProfile,
    getPersistentIdentity,
    savePersistentIdentity,
    clearWaitingRoom,
} from '../lib/gameLogic'
import { playClick, playOpponentJoined } from '../lib/audio'

function withTimeout<T>(promise: Promise<T>, ms: number, label: string): Promise<T> {
    let timer: ReturnType<typeof setTimeout>
    return Promise.race([
        promise.finally(() => clearTimeout(timer)),
        new Promise<never>((_, reject) => {
            timer = setTimeout(() => reject(new Error(label)), ms)
        }),
    ])
}

export default function JoinRoom() {
    const navigate = useNavigate()
    const [searchParams] = useSearchParams()
    const [loading, setLoading] = useState(false)
    const [error, setError] = useState('')
    const [formData, setFormData] = useState(() => ({
        displayName: loadLocalProfile().displayName,
        roomCode: '',
    }))

    useEffect(() => {
        const paramCode = searchParams.get('code')
        if (paramCode) {
            setFormData((prev) => ({
                ...prev,
                roomCode: formatRoomCode(paramCode),
            }))
        }
    }, [searchParams])

    const handleRoomCodeChange = (e: React.ChangeEvent<HTMLInputElement>) => {
        const formatted = formatRoomCode(e.target.value)
        setFormData({ ...formData, roomCode: formatted })
    }

    const joinLocalRoom = async (cleanName: string, cleanCode: string) => {
        const prof = loadLocalProfile()
        const { joinLocalDuel, getLocalPublicQuestions } = await import('../lib/localDuel')
        const localResult = joinLocalDuel(cleanName, cleanCode, {
            avatarId: prof.avatarId,
            frameId: prof.frameId,
            titleId: prof.titleId,
        })
        const questions = getLocalPublicQuestions(localResult.matchId).map((item) => ({
            ...item.questions,
            question_order: item.question_order,
        }))

        clearWaitingRoom()
        playOpponentJoined()
        saveGameState({
            matchId: localResult.matchId,
            playerId: localResult.playerId,
            opponentId: localResult.opponent.id,
            currentQuestionOrder: 1,
            totalQuestions: localResult.roomSettings.questionCount,
            timePerQuestion: localResult.roomSettings.timePerQuestion,
            topic: localResult.roomSettings.topic,
            difficulty: localResult.roomSettings.difficulty,
            isLocal: true,
        })

        navigate(`/game/${localResult.matchId}`, {
            state: {
                prefetchedQuestions: questions,
                roomSettings: localResult.roomSettings,
                myProfile: {
                    name: cleanName,
                    avatarId: prof.avatarId,
                    frameId: prof.frameId,
                    titleId: prof.titleId,
                },
                opponentProfile: {
                    name: localResult.opponent.displayName,
                    avatarId: localResult.opponent.avatarId,
                    frameId: localResult.opponent.frameId,
                    titleId: localResult.opponent.titleId,
                },
            },
        })
    }

    const handleJoin = async (e: React.FormEvent) => {
        e.preventDefault()
        setError('')

        const cleanName = formData.displayName.trim()
        const cleanCode = parseRoomCode(formData.roomCode)

        if (cleanName.length < 2 || cleanName.length > 30) {
            setError('Display name must be between 2 and 30 characters')
            return
        }

        if (cleanCode.length !== 6) {
            setError('Please enter a full 6-character table code')
            return
        }

        saveDisplayName(cleanName)
        saveLocalProfile({ displayName: cleanName })
        void import('./GameArena')
        setLoading(true)

        try {
            let hasLocalTable = false
            try {
                hasLocalTable = Boolean(localStorage.getItem(`quizzattacc_room_to_match_${cleanCode}`))
            } catch {
                hasLocalTable = false
            }

            if (hasLocalTable || (typeof navigator !== 'undefined' && navigator.onLine === false)) {
                await joinLocalRoom(cleanName, cleanCode)
                return
            }

            await withTimeout(ensureAnonSession(), 3000, 'Auth setup timed out').catch(() => {})

            const persistent = getPersistentIdentity()
            const localProf = loadLocalProfile()
            let result: any = null

            const { data: rpcData, error: rpcError } = await withTimeout(
                Promise.resolve(
                    supabase.rpc('join_and_setup_match', {
                        p_room_code: cleanCode,
                        p_display_name: cleanName,
                        p_player_id: persistent?.playerId ?? null,
                        p_player_secret: persistent?.playerSecret ?? null,
                    })
                ),
                8000,
                'Server request timed out'
            )

            if (!rpcError && rpcData) {
                if (rpcData.success) {
                    result = rpcData
                } else if (rpcData.code === 'INSUFFICIENT_QUESTIONS') {
                    const { data: funcData, error: funcError } = await withTimeout(
                        supabase.functions.invoke('join-room', {
                            body: {
                                displayName: cleanName,
                                roomCode: cleanCode,
                                playerId: persistent?.playerId ?? null,
                                playerSecret: persistent?.playerSecret ?? null,
                            },
                        }),
                        10000,
                        'Edge function timed out'
                    )
                    if (funcError) throw new Error(funcError.message || 'Unable to join room')
                    if (!funcData?.success) throw new Error(funcData?.error || 'Failed to join room')
                    result = funcData
                } else {
                    throw new Error(rpcData.error || 'Failed to join room')
                }
            } else {
                const { data: funcData, error: funcError } = await withTimeout(
                    supabase.functions.invoke('join-room', {
                        body: {
                            displayName: cleanName,
                            roomCode: cleanCode,
                            playerId: persistent?.playerId ?? null,
                            playerSecret: persistent?.playerSecret ?? null,
                        },
                    }),
                    8000,
                    'Edge function timed out'
                )
                if (funcError) throw new Error(funcError.message || 'Unable to reach game server')
                if (!funcData?.success) throw new Error(funcData?.error || 'Failed to join room')
                result = funcData
            }

            // Ensure guest's local cosmetics are synced on server
            if (result.playerId) {
                savePersistentIdentity(result.playerId, result.playerSecret)
                void supabase.rpc('update_player_profile', {
                    p_player_id: result.playerId,
                    p_display_name: cleanName,
                    p_avatar_id: localProf.avatarId,
                    p_frame_id: localProf.frameId,
                    p_title_id: localProf.titleId,
                    p_table_theme: localProf.tableTheme,
                    p_player_secret: result.playerSecret ?? null,
                })
            }

            clearWaitingRoom()
            playOpponentJoined()
            saveGameState({
                matchId: result.matchId,
                playerId: result.playerId,
                playerSecret: result.playerSecret,
                opponentId: result.opponent.id,
                currentQuestionOrder: 1,
                totalQuestions: result.roomSettings.questionCount,
                timePerQuestion: result.roomSettings.timePerQuestion,
                topic: result.roomSettings.topic,
                difficulty: result.roomSettings.difficulty,
                isLocal: false,
            })

            navigate(`/game/${result.matchId}`, {
                state: {
                    prefetchedQuestions: result.questions,
                    roomSettings: result.roomSettings,
                    myProfile: {
                        name: cleanName,
                        avatarId: localProf.avatarId,
                        frameId: localProf.frameId,
                        titleId: localProf.titleId,
                    },
                    opponentProfile: {
                        name: result.opponent?.displayName,
                        avatarId: result.opponent?.avatarId,
                        frameId: result.opponent?.frameId,
                        titleId: result.opponent?.titleId,
                    },
                    h2h: result.h2h,
                },
            })
        } catch (err: any) {
            setError(err?.message || 'Failed to join room')
            setLoading(false)
        }
    }

    const cleanCodeLen = parseRoomCode(formData.roomCode).length
    const cleanNameLen = formData.displayName.trim().length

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
                        Join a Duel
                    </h2>

                    <form onSubmit={handleJoin} className="space-y-5">
                        <div>
                            <label htmlFor="join-display-name" className="block text-sm font-serif font-bold text-parchment-text mb-2">
                                Your Display Name
                            </label>
                            <input
                                id="join-display-name"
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
                            <label htmlFor="join-room-code" className="block text-sm font-serif font-bold text-parchment-text mb-2">
                                6-Character Table Code
                            </label>
                            <input
                                id="join-room-code"
                                type="text"
                                className="input text-center text-3xl font-serif font-bold tracking-widest text-wood-dark uppercase"
                                placeholder="XXX-XXX"
                                value={formData.roomCode}
                                onChange={handleRoomCodeChange}
                                maxLength={7}
                                autoComplete="off"
                                required
                            />
                            <p className="text-xs text-parchment-muted font-serif mt-1.5">
                                Enter the code provided by the table host
                            </p>
                        </div>

                        {error && (
                            <div className="bg-burgundy/10 border border-burgundy/40 text-burgundy p-3 rounded-xl text-xs font-serif">
                                {error}
                            </div>
                        )}

                        <button
                            id="join-duel-btn"
                            type="submit"
                            disabled={loading || cleanNameLen < 2 || cleanCodeLen < 6}
                            className="btn-primary w-full flex items-center justify-center gap-2 py-4"
                        >
                            {loading ? (
                                <>
                                    <div className="w-5 h-5 border-2 border-parchment border-t-transparent rounded-full animate-spin"></div>
                                    <span>Entering Table...</span>
                                </>
                            ) : (
                                <span>⚔️ Join Duel</span>
                            )}
                        </button>
                    </form>
                </div>
            </div>
        </div>
    )
}
