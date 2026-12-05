import { useState, useEffect, useCallback, useMemo, useRef } from 'react'
import { useParams, useNavigate, useLocation } from 'react-router-dom'
import {
    supabase,
    PublicQuestion,
    MatchScore,
    MatchArenaState,
    SubmitAnswerResponse,
    HeadToHeadRecord,
} from '../lib/supabase'
import {
    loadGameState,
    getMatchCredentials,
    getPersistentIdentity,
    loadLocalProfile,
    getStreakText,
    decodeHtmlEntities,
    ConnectionState,
} from '../lib/gameLogic'
import { getTableThemeOption } from '../lib/cosmetics'
import {
    playAnswerLock,
    playCorrect,
    playIncorrect,
    playTimeOut,
    playStreak,
    playScrollTurn,
    playOpponentLockedIn,
    setBgmScene,
    preloadBgmTrack,
    triggerHaptic,
} from '../lib/audio'
import Timer from '../components/Timer'
import ScoreBoard from '../components/ScoreBoard'
import ConnectionStatus from '../components/ConnectionStatus'
import BattleProgressBar from '../components/BattleProgressBar'
import VsSplash from '../components/VsSplash'
import AudioControl from '../components/AudioControl'

interface ArenaPlayerCosmetics {
    avatarId?: string | null
    frameId?: string | null
    titleId?: string | null
}

interface ArenaLocationState {
    prefetchedState?: MatchArenaState
    prefetchedQuestions?: PublicQuestion[]
    roomSettings?: {
        topic: string
        difficulty: string
        questionCount: number
        timePerQuestion: number
        tableTheme?: string
    }
    myProfile?: ArenaPlayerCosmetics & { name?: string }
    opponentProfile?: ArenaPlayerCosmetics & { name?: string }
    opponentName?: string
    h2h?: HeadToHeadRecord
}

function normalizeQuestion(q: PublicQuestion): PublicQuestion {
    return {
        ...q,
        question_text: decodeHtmlEntities(q.question_text),
        options: q.options.map((opt) => decodeHtmlEntities(opt)),
        explanation: q.explanation ? decodeHtmlEntities(q.explanation) : undefined,
    }
}

function hasSeenVsSplash(matchId?: string): boolean {
    if (!matchId || typeof sessionStorage === 'undefined') return false
    try {
        return sessionStorage.getItem(`vs_seen_${matchId}`) === '1'
    } catch {
        return false
    }
}

function markVsSplashSeen(matchId?: string): void {
    if (!matchId || typeof sessionStorage === 'undefined') return
    try {
        sessionStorage.setItem(`vs_seen_${matchId}`, '1')
    } catch {
        // Ignore storage error
    }
}

export default function GameArena() {
    const { matchId } = useParams<{ matchId: string }>()
    const navigate = useNavigate()
    const location = useLocation()
    const routeStateRef = useRef<ArenaLocationState | null>((location.state as ArenaLocationState | null) ?? null)
    const routeState = routeStateRef.current

    const [loading, setLoading] = useState(true)
    const [showVsSplash, setShowVsSplash] = useState(false)
    const [arenaError, setArenaError] = useState<string | null>(null)
    const [matchAbandoned, setMatchAbandoned] = useState(false)
    const [submitError, setSubmitError] = useState<string | null>(null)
    const [pendingSubmission, setPendingSubmission] = useState<{
        answerIndex: number
        timeTakenMs: number
        question: PublicQuestion
    } | null>(null)

    const [currentQuestion, setCurrentQuestion] = useState<PublicQuestion | null>(null)
    const [questionOrder, setQuestionOrder] = useState(1)
    const [totalQuestions, setTotalQuestions] = useState(routeState?.roomSettings?.questionCount || 10)
    const [timePerQuestion, setTimePerQuestion] = useState(routeState?.roomSettings?.timePerQuestion || 15)
    const [topicName, setTopicName] = useState(routeState?.roomSettings?.topic || 'General Knowledge')
    const [difficultyLevel, setDifficultyLevel] = useState(routeState?.roomSettings?.difficulty || 'medium')
    const [tableTheme, setTableTheme] = useState(routeState?.roomSettings?.tableTheme || 'mahogany')

    const [selectedAnswer, setSelectedAnswer] = useState<number | null>(null)
    const [isCorrect, setIsCorrect] = useState<boolean | null>(null)
    const [correctAnswerIndex, setCorrectAnswerIndex] = useState<number | null>(null)
    const [submitting, setSubmitting] = useState(false)
    const [showFeedback, setShowFeedback] = useState(false)
    const [waitingForOpponent, setWaitingForOpponent] = useState(false)
    const [questionStartTime, setQuestionStartTime] = useState<number>(Date.now())
    const [forfeitCountdown, setForfeitCountdown] = useState<number>(30)
    const [forfeitError, setForfeitError] = useState<string | null>(null)

    const localDefaults = useMemo(() => loadLocalProfile(), [])
    const [myPlayerName, setMyPlayerName] = useState(routeState?.myProfile?.name || localDefaults.displayName || 'You')
    const [opponentPlayerName, setOpponentPlayerName] = useState(
        routeState?.opponentProfile?.name || routeState?.opponentName || 'Opponent'
    )
    const [myCosmetics, setMyCosmetics] = useState<ArenaPlayerCosmetics>({
        avatarId: routeState?.myProfile?.avatarId || localDefaults.avatarId,
        frameId: routeState?.myProfile?.frameId || localDefaults.frameId,
        titleId: routeState?.myProfile?.titleId || localDefaults.titleId,
    })
    const [opponentCosmetics, setOpponentCosmetics] = useState<ArenaPlayerCosmetics>({
        avatarId: routeState?.opponentProfile?.avatarId || 'swords',
        frameId: routeState?.opponentProfile?.frameId || 'brass',
        titleId: routeState?.opponentProfile?.titleId || 'tavern_guest',
    })
    const [h2h, setH2h] = useState<HeadToHeadRecord | null>(routeState?.h2h ?? null)

    const [myScore, setMyScore] = useState(0)
    const [opponentScore, setOpponentScore] = useState(0)
    const [myStreak, setMyStreak] = useState(0)
    const [opponentStreak, setOpponentStreak] = useState(0)
    const [opponentQuestionOrder, setOpponentQuestionOrder] = useState(1)
    const [opponentAnsweredCurrent, setOpponentAnsweredCurrent] = useState(false)
    const [floatingScoreText, setFloatingScoreText] = useState<string | null>(null)

    const [connectionState, setConnectionState] = useState<ConnectionState>('connected')

    const creds = useMemo(() => getMatchCredentials(matchId), [matchId])
    const savedGame = useMemo(() => loadGameState(), [])
    const persistent = useMemo(() => getPersistentIdentity(), [])
    const playerId = creds?.playerId || savedGame?.playerId || persistent?.playerId || ''
    const playerSecret = creds?.playerSecret || savedGame?.playerSecret || persistent?.playerSecret

    const prefetchedQuestionsRef = useRef<Record<number, PublicQuestion>>({})
    const processedScoreIdsRef = useRef<Set<string>>(new Set())
    const arenaChannelRef = useRef<ReturnType<typeof supabase.channel> | null>(null)
    const feedbackTimeoutRef = useRef<ReturnType<typeof setTimeout> | null>(null)
    const isMountedRef = useRef(true)

    const questionOrderRef = useRef(1)
    const totalQuestionsRef = useRef(10)
    const currentQuestionRef = useRef<PublicQuestion | null>(null)
    const selectedAnswerRef = useRef<number | null>(null)
    const submittingRef = useRef(false)
    const showFeedbackRef = useRef(false)
    const waitingRef = useRef(false)
    const questionStartTimeRef = useRef(Date.now())
    const myStreakRef = useRef(0)
    const finishingRef = useRef(false)

    currentQuestionRef.current = currentQuestion
    selectedAnswerRef.current = selectedAnswer
    submittingRef.current = submitting
    showFeedbackRef.current = showFeedback
    waitingRef.current = waitingForOpponent
    myStreakRef.current = myStreak

    const cacheQuestions = useCallback((questions: PublicQuestion[]) => {
        questions.forEach((q, idx) => {
            const order = q.question_order ?? idx + 1
            prefetchedQuestionsRef.current[order] = normalizeQuestion(q)
        })
    }, [])

    const displayQuestion = useCallback((order: number, elapsedMs: number = 0) => {
        const q = prefetchedQuestionsRef.current[order]
        if (!q) {
            setArenaError('Question data is unavailable for this scroll.')
            setLoading(false)
            return false
        }

        const anchoredStart = Date.now() - Math.max(0, elapsedMs)
        questionOrderRef.current = order
        questionStartTimeRef.current = anchoredStart

        setCurrentQuestion(q)
        setQuestionOrder(order)
        setQuestionStartTime(anchoredStart)
        setSelectedAnswer(null)
        setIsCorrect(null)
        setCorrectAnswerIndex(null)
        setShowFeedback(false)
        setSubmitting(false)
        setSubmitError(null)
        setPendingSubmission(null)
        setOpponentAnsweredCurrent(false)
        setFloatingScoreText(null)
        setLoading(false)
        playScrollTurn()

        if (order >= totalQuestionsRef.current) {
            void import('./Results')
            preloadBgmTrack('victory-fanfare')
        }
        return true
    }, [])

    const applyRemoteArenaState = useCallback(
        (state: MatchArenaState, hydrateQuestion: boolean) => {
            if (!isMountedRef.current || !state.success || !state.match) return

            if (state.match.status === 'finished') {
                if (!finishingRef.current) {
                    navigate(`/results/${matchId}`, { replace: true })
                }
                return
            }

            if (state.match.status === 'abandoned') {
                setMatchAbandoned(true)
                setLoading(false)
                return
            }

            if (state.roomSettings) {
                setTotalQuestions(state.roomSettings.questionCount)
                totalQuestionsRef.current = state.roomSettings.questionCount
                setTimePerQuestion(state.roomSettings.timePerQuestion)
                setTopicName(state.roomSettings.topic)
                setDifficultyLevel(state.roomSettings.difficulty)
                if (state.roomSettings.tableTheme) {
                    setTableTheme(state.roomSettings.tableTheme)
                }
            }

            if (state.players) {
                setMyPlayerName(state.players.myName)
                setOpponentPlayerName(state.players.opponentName)
                setMyCosmetics({
                    avatarId: state.players.myAvatarId || 'swords',
                    frameId: state.players.myFrameId || 'brass',
                    titleId: state.players.myTitleId || 'tavern_guest',
                })
                setOpponentCosmetics({
                    avatarId: state.players.opponentAvatarId || 'swords',
                    frameId: state.players.opponentFrameId || 'brass',
                    titleId: state.players.opponentTitleId || 'tavern_guest',
                })
            }

            if (state.h2h) {
                setH2h(state.h2h)
            }

            if (state.scores) {
                setMyScore((prev) => Math.max(prev, state.scores!.myScore))
                setOpponentScore((prev) => Math.max(prev, state.scores!.opponentScore))
                setMyStreak(state.scores.myStreak)
                setOpponentStreak(state.scores.opponentStreak)
            }

            if (state.questions && state.questions.length > 0) {
                cacheQuestions(state.questions)
            }

            if (state.progress) {
                setOpponentQuestionOrder((prev) => Math.max(prev, state.progress!.opponentQuestionOrder))
                if (state.progress.opponentAnsweredCount >= questionOrderRef.current) {
                    setOpponentAnsweredCurrent((prev) => {
                        if (!prev) playOpponentLockedIn()
                        return true
                    })
                }
                const total = state.roomSettings?.questionCount ?? totalQuestionsRef.current

                if (hydrateQuestion) {
                    const shouldShowSplash =
                        state.progress.nextOrder === 1 &&
                        !state.progress.hasStartedQ1 &&
                        !hasSeenVsSplash(matchId)

                    if (shouldShowSplash) {
                        setShowVsSplash(true)
                        setLoading(false)
                    } else if (state.progress.nextOrder > total) {
                        setWaitingForOpponent(true)
                        setLoading(false)
                        void import('./Results')
                    } else {
                        displayQuestion(state.progress.nextOrder, state.progress.questionElapsedMs || 0)
                    }
                }
            }
        },
        [cacheQuestions, displayQuestion, matchId, navigate]
    )

    const resyncRemoteState = useCallback(
        async (hydrateQuestion: boolean = false, beginQuestion: boolean = true) => {
            if (!matchId || !playerId || matchId.startsWith('match-')) return
            try {
                const { data, error } = await supabase.rpc('get_match_arena_state', {
                    p_match_id: matchId,
                    p_player_id: playerId,
                    p_player_secret: playerSecret ?? null,
                    p_begin_question: beginQuestion,
                })
                if (!error && data?.success) {
                    applyRemoteArenaState(data as MatchArenaState, hydrateQuestion)
                } else if (data && !data.success && hydrateQuestion) {
                    setArenaError(data.error || 'Unable to load match state.')
                    setLoading(false)
                }
            } catch {
                if (hydrateQuestion) {
                    setArenaError('Connection lost while loading arena.')
                    setLoading(false)
                }
            }
        },
        [applyRemoteArenaState, matchId, playerId, playerSecret]
    )

    const handleVsSplashComplete = useCallback(async () => {
        markVsSplashSeen(matchId)
        setShowVsSplash(false)

        if (!matchId || matchId.startsWith('match-')) {
            displayQuestion(1, 0)
            return
        }

        let elapsedMs = 0
        try {
            const { data } = await supabase.rpc('begin_arena_question', {
                p_match_id: matchId,
                p_player_id: playerId,
                p_player_secret: playerSecret ?? null,
            })
            if (data?.success && typeof data.questionElapsedMs === 'number') {
                elapsedMs = data.questionElapsedMs
            }
        } catch {
            // Fall back to 0ms start if network hiccups
        }

        if (isMountedRef.current) {
            displayQuestion(1, elapsedMs)
        }
    }, [displayQuestion, matchId, playerId, playerSecret])

    useEffect(() => {
        isMountedRef.current = true

        if (!matchId || !playerId) {
            navigate('/')
            return
        }

        setMyScore(0)
        setOpponentScore(0)
        setMyStreak(0)
        setOpponentStreak(0)
        setOpponentQuestionOrder(1)
        setWaitingForOpponent(false)
        setMatchAbandoned(false)
        processedScoreIdsRef.current.clear()
        finishingRef.current = false

        if (savedGame?.matchId === matchId) {
            if (savedGame.totalQuestions) {
                setTotalQuestions(savedGame.totalQuestions)
                totalQuestionsRef.current = savedGame.totalQuestions
            }
            if (savedGame.timePerQuestion) {
                setTimePerQuestion(savedGame.timePerQuestion)
            }
            if (savedGame.topic) setTopicName(savedGame.topic)
            if (savedGame.difficulty) setDifficultyLevel(savedGame.difficulty)
        }

        // Local Tavern Duel mode
        if (matchId.startsWith('match-')) {
            let localUnsub: (() => void) | null = null

            const initLocal = async () => {
                try {
                    const { getLocalArenaSnapshot, subscribeDuelEvents } = await import('../lib/localDuel')
                    const snap = getLocalArenaSnapshot(matchId, playerId)
                    if (!snap || !isMountedRef.current) {
                        navigate('/')
                        return
                    }

                    if (snap.status === 'finished') {
                        navigate(`/results/${matchId}`, { replace: true })
                        return
                    }
                    if (snap.status === 'abandoned') {
                        setMatchAbandoned(true)
                        setLoading(false)
                        return
                    }

                    setConnectionState('connected')
                    setMyPlayerName(snap.myName)
                    setOpponentPlayerName(snap.opponentName)
                    setMyCosmetics({
                        avatarId: snap.myAvatarId,
                        frameId: snap.myFrameId,
                        titleId: snap.myTitleId,
                    })
                    setOpponentCosmetics({
                        avatarId: snap.opponentAvatarId,
                        frameId: snap.opponentFrameId,
                        titleId: snap.opponentTitleId,
                    })
                    setTableTheme(snap.tableTheme || 'mahogany')
                    setTopicName(snap.topic || 'General Knowledge')
                    setDifficultyLevel(snap.difficulty || 'medium')
                    setH2h(snap.h2h || { myWins: 0, opponentWins: 0, ties: 0 })

                    setMyScore(snap.myScore)
                    setOpponentScore(snap.opponentScore)
                    setMyStreak(snap.myStreak)
                    setOpponentStreak(snap.opponentStreak)
                    setOpponentQuestionOrder(snap.opponentQuestionOrder)
                    setTotalQuestions(snap.totalQuestions)
                    totalQuestionsRef.current = snap.totalQuestions
                    setTimePerQuestion(snap.timePerQuestion)

                    cacheQuestions(
                        snap.questions.map((item) => ({
                            ...item.questions,
                            question_order: item.question_order,
                            difficulty: item.questions.difficulty as PublicQuestion['difficulty'],
                        }))
                    )

                    if (snap.nextOrder > snap.totalQuestions) {
                        setWaitingForOpponent(true)
                        setLoading(false)
                        void import('./Results')
                    } else if (snap.nextOrder === 1 && !hasSeenVsSplash(matchId)) {
                        setShowVsSplash(true)
                        setLoading(false)
                    } else {
                        displayQuestion(snap.nextOrder, 0)
                    }

                    localUnsub = subscribeDuelEvents(matchId, (event, payload) => {
                        if (!isMountedRef.current) return
                        if (event === 'PLAYER_ANSWERED' && payload.playerId !== playerId) {
                            setOpponentQuestionOrder(payload.questionOrder || 1)
                            if (payload.questionOrder === questionOrderRef.current) {
                                setOpponentAnsweredCurrent((prev) => {
                                    if (!prev) playOpponentLockedIn()
                                    return true
                                })
                            }
                        } else if (event === 'SCORE_UPDATED' && payload.playerId !== playerId) {
                            if (typeof payload.totalScore === 'number') {
                                setOpponentScore(payload.totalScore)
                            } else {
                                setOpponentScore((prev) => prev + (payload.totalPoints || 0))
                            }
                            setOpponentStreak(payload.currentStreak || 0)
                        } else if (event === 'MATCH_FINISHED') {
                            if (!finishingRef.current) {
                                navigate(`/results/${matchId}`, { replace: true })
                            }
                        }
                    })
                } catch {
                    setArenaError('Failed to initialize local duel.')
                    setLoading(false)
                }
            }

            void initLocal()

            return () => {
                isMountedRef.current = false
                if (feedbackTimeoutRef.current) clearTimeout(feedbackTimeoutRef.current)
                if (localUnsub) localUnsub()
            }
        }

        // Remote mode: hydrate immediately if prefetched from CreateRoom / JoinRoom
        if (routeState?.prefetchedState) {
            applyRemoteArenaState(routeState.prefetchedState, true)
        } else if (routeState?.prefetchedQuestions && routeState.prefetchedQuestions.length > 0) {
            if (routeState.roomSettings) {
                setTotalQuestions(routeState.roomSettings.questionCount)
                totalQuestionsRef.current = routeState.roomSettings.questionCount
                setTimePerQuestion(routeState.roomSettings.timePerQuestion)
                setTopicName(routeState.roomSettings.topic)
                setDifficultyLevel(routeState.roomSettings.difficulty)
                if (routeState.roomSettings.tableTheme) {
                    setTableTheme(routeState.roomSettings.tableTheme)
                }
            }
            cacheQuestions(routeState.prefetchedQuestions)

            if (!hasSeenVsSplash(matchId)) {
                setShowVsSplash(true)
                setLoading(false)
                void resyncRemoteState(false, false)
            } else {
                void resyncRemoteState(true, true)
            }
        } else {
            void resyncRemoteState(true, false)
        }

        // Single multiplexed Realtime channel (postgres_changes + broadcast)
        const arenaChannel = supabase
            .channel(`arena:${matchId}`)
            .on(
                'postgres_changes',
                {
                    event: 'INSERT',
                    schema: 'public',
                    table: 'match_scores',
                    filter: `match_id=eq.${matchId}`,
                },
                (payload) => {
                    const score = payload.new as Partial<MatchScore>
                    if (!score?.id || processedScoreIdsRef.current.has(score.id)) return
                    processedScoreIdsRef.current.add(score.id)
                    void resyncRemoteState(false, false)
                }
            )
            .on(
                'postgres_changes',
                {
                    event: 'UPDATE',
                    schema: 'public',
                    table: 'matches',
                    filter: `id=eq.${matchId}`,
                },
                (payload) => {
                    if (payload.new?.status === 'finished' && !finishingRef.current) {
                        navigate(`/results/${matchId}`, { replace: true })
                    } else if (payload.new?.status === 'abandoned') {
                        setMatchAbandoned(true)
                    }
                }
            )
            .on('broadcast', { event: 'PLAYER_ANSWERED' }, (payload) => {
                if (payload.payload?.playerId !== playerId) {
                    const oppOrder = payload.payload?.questionOrder || 1
                    setOpponentQuestionOrder((prev) => Math.max(prev, oppOrder))
                    if (oppOrder === questionOrderRef.current) {
                        setOpponentAnsweredCurrent((prev) => {
                            if (!prev) playOpponentLockedIn()
                            return true
                        })
                    }
                }
            })
            .on('broadcast', { event: 'SCORE_UPDATED' }, (payload) => {
                const p = payload.payload
                if (!p || p.playerId === playerId) return
                if (typeof p.totalScore === 'number') {
                    setOpponentScore((prev) => Math.max(prev, p.totalScore))
                }
                if (typeof p.currentStreak === 'number') {
                    setOpponentStreak(p.currentStreak)
                }
                if (typeof p.questionOrder === 'number') {
                    setOpponentQuestionOrder((prev) => Math.max(prev, p.questionOrder))
                }
            })
            .subscribe((status) => {
                if (!isMountedRef.current) return
                if (status === 'SUBSCRIBED') {
                    setConnectionState((prev) => {
                        if (prev !== 'connected') {
                            void resyncRemoteState(false, false)
                        }
                        return 'connected'
                    })
                } else if (status === 'TIMED_OUT' || status === 'CLOSED') {
                    setConnectionState('reconnecting')
                } else if (status === 'CHANNEL_ERROR') {
                    setConnectionState('disconnected')
                }
            })

        arenaChannelRef.current = arenaChannel

        const handleVisibilityChange = () => {
            if (document.visibilityState === 'visible') {
                void resyncRemoteState(false, false)
            }
        }
        document.addEventListener('visibilitychange', handleVisibilityChange)

        return () => {
            isMountedRef.current = false
            if (feedbackTimeoutRef.current) clearTimeout(feedbackTimeoutRef.current)
            arenaChannel.unsubscribe()
            arenaChannelRef.current = null
            document.removeEventListener('visibilitychange', handleVisibilityChange)
        }
    }, [
        applyRemoteArenaState,
        cacheQuestions,
        displayQuestion,
        matchId,
        navigate,
        playerId,
        resyncRemoteState,
        savedGame,
    ])

    // Waiting for opponent handler with forfeit countdown
    useEffect(() => {
        if (!waitingForOpponent || !matchId) return

        let active = true
        setBgmScene('waiting')
        void import('./Results')
        preloadBgmTrack('victory-fanfare')

        const checkStatus = async () => {
            if (!active) return
            if (matchId.startsWith('match-')) {
                const { getLocalMatch } = await import('../lib/localDuel')
                const lMatch = getLocalMatch(matchId)
                if (active && lMatch?.status === 'finished') {
                    navigate(`/results/${matchId}`, { replace: true })
                }
                return
            }
            await resyncRemoteState(false, false)
        }

        void checkStatus()
        const statusInterval = setInterval(() => {
            void checkStatus()
        }, 1500)

        const countdownInterval = setInterval(() => {
            setForfeitCountdown((prev) => {
                if (prev <= 1) {
                    clearInterval(countdownInterval)
                    return 0
                }
                return prev - 1
            })
        }, 1000)

        return () => {
            active = false
            clearInterval(statusInterval)
            clearInterval(countdownInterval)
        }
    }, [waitingForOpponent, matchId, navigate, resyncRemoteState])

    // Active resync polling keeps live scores & opponent progress synced even if Realtime drops an event
    useEffect(() => {
        if (!matchId || matchId.startsWith('match-') || showVsSplash || matchAbandoned || waitingForOpponent) {
            return
        }

        const pollMs = connectionState === 'connected' ? 4000 : 2500
        if (connectionState !== 'connected') {
            void resyncRemoteState(false, false)
        }
        const interval = setInterval(() => {
            void resyncRemoteState(false, false)
        }, pollMs)

        return () => clearInterval(interval)
    }, [matchId, connectionState, showVsSplash, matchAbandoned, waitingForOpponent, resyncRemoteState])

    const submitRemoteWithRetry = useCallback(
        async (
            question: PublicQuestion,
            answerIndex: number,
            timeTaken: number
        ): Promise<SubmitAnswerResponse> => {
            const delays = [0, 350, 900]
            let lastErr: Error | null = null

            for (const waitMs of delays) {
                if (waitMs > 0) {
                    await new Promise((r) => setTimeout(r, waitMs))
                }

                try {
                    const { data: rpcData, error: rpcErr } = await supabase.rpc('submit_player_answer', {
                        p_match_id: matchId,
                        p_player_id: playerId,
                        p_question_id: question.id,
                        p_selected_answer_index: answerIndex,
                        p_time_taken_ms: timeTaken,
                        p_player_secret: playerSecret ?? null,
                    })

                    if (!rpcErr && rpcData) {
                        if (rpcData.success) {
                            return rpcData as SubmitAnswerResponse
                        }
                        throw new Error(rpcData.error || 'Submission rejected by server')
                    }

                    const { data: funcData, error: funcErr } = await supabase.functions.invoke('submit-answer', {
                        body: {
                            matchId,
                            playerId,
                            playerSecret,
                            questionId: question.id,
                            selectedAnswerIndex: answerIndex,
                            timeTakenMs: timeTaken,
                        },
                    })

                    if (!funcErr && funcData?.success) {
                        return funcData as SubmitAnswerResponse
                    }
                    lastErr = new Error(funcData?.error || funcErr?.message || rpcErr?.message || 'Submission failed')
                } catch (err: any) {
                    lastErr = err instanceof Error ? err : new Error('Network error during submission')
                    if (lastErr.message.includes('not active') || lastErr.message.includes('does not belong')) {
                        throw lastErr
                    }
                }
            }

            throw lastErr || new Error('Unable to record your answer. Please retry.')
        },
        [matchId, playerId, playerSecret]
    )

    const processAnswerSubmission = useCallback(
        async (question: PublicQuestion, answerIndex: number, timeTakenMs: number) => {
            setSubmitError(null)
            let serverResult: SubmitAnswerResponse

            try {
                if (matchId?.startsWith('match-')) {
                    const { submitLocalAnswer, broadcastDuelEvent } = await import('../lib/localDuel')
                    broadcastDuelEvent(matchId, 'PLAYER_ANSWERED', {
                        playerId,
                        questionOrder: questionOrderRef.current,
                    })
                    serverResult = submitLocalAnswer({
                        matchId,
                        playerId,
                        questionId: question.id,
                        selectedAnswerIndex: answerIndex,
                        timeTakenMs,
                    }) as SubmitAnswerResponse
                } else {
                    serverResult = await submitRemoteWithRetry(question, answerIndex, timeTakenMs)
                }
            } catch (err: any) {
                setSubmitError(err?.message || 'Could not reach server. Tap retry to lock in your answer.')
                setPendingSubmission({ answerIndex, timeTakenMs, question })
                setSubmitting(false)
                return
            }

            if (!isMountedRef.current) return

            setPendingSubmission(null)
            const isAnsCorrect = Boolean(serverResult.isCorrect)
            const verifiedCorrectIndex = serverResult.correctAnswerIndex ?? 0
            const verifiedScore = serverResult.score
            const verifiedExplanation = serverResult.explanation
                ? decodeHtmlEntities(serverResult.explanation)
                : question.explanation

            if (serverResult.matchComplete) {
                finishingRef.current = true
            }

            setIsCorrect(isAnsCorrect)
            setCorrectAnswerIndex(verifiedCorrectIndex)
            setShowFeedback(true)

            if (matchId?.startsWith('match-')) {
                if (verifiedScore) {
                    setMyScore((prev) => prev + (verifiedScore.totalPoints || 0))
                    setMyStreak(verifiedScore.currentStreak || 0)
                }
            } else {
                if (serverResult.scoreId) {
                    processedScoreIdsRef.current.add(serverResult.scoreId)
                }
                if (typeof serverResult.myTotalScore === 'number') {
                    setMyScore((prev) => Math.max(prev, serverResult.myTotalScore!))
                } else if (verifiedScore) {
                    setMyScore((prev) => prev + (verifiedScore.totalPoints || 0))
                }
                if (typeof serverResult.opponentTotalScore === 'number') {
                    setOpponentScore((prev) => Math.max(prev, serverResult.opponentTotalScore!))
                }
                if (verifiedScore) {
                    setMyStreak(verifiedScore.currentStreak || 0)
                }

                if (arenaChannelRef.current) {
                    void arenaChannelRef.current.send({
                        type: 'broadcast',
                        event: 'SCORE_UPDATED',
                        payload: {
                            playerId,
                            totalScore: serverResult.myTotalScore,
                            currentStreak: verifiedScore?.currentStreak ?? 0,
                            questionOrder: questionOrderRef.current,
                        },
                    })
                }
            }

            if (isAnsCorrect) {
                triggerHaptic([40, 40])
                const streak = verifiedScore?.currentStreak ?? myStreakRef.current + 1
                if (streak >= 2) {
                    playStreak(streak)
                } else {
                    playCorrect()
                }

                const totalPts = verifiedScore?.totalPoints ?? 100
                const streakBonusText = streak >= 2 ? ` • ${getStreakText(streak)}` : ''
                setFloatingScoreText(`+${totalPts} PTS${streakBonusText}`)
            } else {
                triggerHaptic([100, 50, 100])
                const timedOut = answerIndex === -1 || Boolean(serverResult.timedOut)
                if (timedOut) {
                    playTimeOut()
                } else {
                    playIncorrect()
                }
                setFloatingScoreText(timedOut ? '⌛ TIME OUT' : '✗ INCORRECT')
            }

            if (verifiedExplanation) {
                setCurrentQuestion((prev) => (prev ? { ...prev, explanation: verifiedExplanation } : null))
            }

            if (feedbackTimeoutRef.current) {
                clearTimeout(feedbackTimeoutRef.current)
            }

            feedbackTimeoutRef.current = setTimeout(() => {
                if (!isMountedRef.current) return

                if (serverResult.matchComplete) {
                    navigate(`/results/${matchId}`, { replace: true })
                    return
                }

                const nextOrder = questionOrderRef.current + 1
                if (nextOrder <= totalQuestionsRef.current) {
                    displayQuestion(nextOrder, 0)
                } else {
                    setSubmitting(false)
                    setWaitingForOpponent(true)
                }
            }, 2200)
        },
        [displayQuestion, matchId, navigate, playerId, submitRemoteWithRetry]
    )

    const handleAnswerSelect = useCallback(
        (answerIndex: number) => {
            const q = currentQuestionRef.current
            if (submittingRef.current || selectedAnswerRef.current !== null || !q) return

            playAnswerLock()
            setSelectedAnswer(answerIndex)
            setSubmitting(true)
            submittingRef.current = true

            const timeTaken = Math.max(0, Date.now() - questionStartTimeRef.current)

            if (arenaChannelRef.current) {
                void arenaChannelRef.current.send({
                    type: 'broadcast',
                    event: 'PLAYER_ANSWERED',
                    payload: {
                        playerId,
                        questionOrder: questionOrderRef.current,
                    },
                })
            }

            void processAnswerSubmission(q, answerIndex, timeTaken)
        },
        [playerId, processAnswerSubmission]
    )

    const handleRetrySubmission = () => {
        if (!pendingSubmission || submitting) return
        setSubmitting(true)
        submittingRef.current = true
        void processAnswerSubmission(
            pendingSubmission.question,
            pendingSubmission.answerIndex,
            pendingSubmission.timeTakenMs
        )
    }

    const handleTimeout = useCallback(() => {
        if (selectedAnswerRef.current === null && !submittingRef.current && !waitingRef.current) {
            handleAnswerSelect(-1)
        }
    }, [handleAnswerSelect])

    useEffect(() => {
        const onKeyDown = (e: KeyboardEvent) => {
            if (e.metaKey || e.ctrlKey || e.altKey) return
            if (showVsSplash || submittingRef.current || showFeedbackRef.current || waitingRef.current) return
            if (!currentQuestionRef.current) return

            const key = e.key.toUpperCase()
            const map: Record<string, number> = {
                '1': 0, A: 0,
                '2': 1, B: 1,
                '3': 2, C: 2,
                '4': 3, D: 3,
            }
            if (key in map && map[key] < currentQuestionRef.current.options.length) {
                e.preventDefault()
                handleAnswerSelect(map[key])
            }
        }
        window.addEventListener('keydown', onKeyDown)
        return () => window.removeEventListener('keydown', onKeyDown)
    }, [handleAnswerSelect, showVsSplash])

    const handleClaimForfeit = async () => {
        if (forfeitCountdown > 0) return
        setForfeitError(null)
        try {
            if (matchId?.startsWith('match-')) {
                const { forfeitLocalMatch } = await import('../lib/localDuel')
                const res = forfeitLocalMatch(matchId, playerId, false)
                if (!res.success) {
                    setForfeitError(res.error || 'Cannot conclude duel yet.')
                    return
                }
                navigate(`/results/${matchId}`, { replace: true })
                return
            }

            const { data, error } = await supabase.rpc('forfeit_match', {
                p_match_id: matchId,
                p_player_id: playerId,
                p_player_secret: playerSecret ?? null,
                p_voluntary: false,
            })

            if (error || !data?.success) {
                setForfeitError(data?.error || error?.message || 'Unable to conclude duel yet.')
                return
            }
            navigate(`/results/${matchId}`, { replace: true })
        } catch {
            setForfeitError('Network error while concluding duel.')
        }
    }

    const activeTheme = getTableThemeOption(tableTheme)

    if (loading) {
        return (
            <div
                className="min-h-[100dvh] flex items-center justify-center p-4"
                style={{ background: activeTheme.backdropStyle }}
            >
                <div className="text-center">
                    <div className="w-14 h-14 border-4 border-gold border-t-transparent rounded-full animate-spin mx-auto mb-4"></div>
                    <p className="font-serif text-parchment-muted">Preparing question scroll...</p>
                </div>
            </div>
        )
    }

    if (matchAbandoned || arenaError) {
        return (
            <div
                className="min-h-[100dvh] flex items-center justify-center p-4"
                style={{ background: activeTheme.backdropStyle }}
            >
                <div className="card-parchment max-w-md w-full text-center space-y-5">
                    <div className="text-5xl">🕯️</div>
                    <h2 className="text-2xl font-serif font-bold text-burgundy">
                        {matchAbandoned ? 'Duel Closed' : 'Unable to Enter Arena'}
                    </h2>
                    <p className="text-sm font-body text-parchment-muted">
                        {arenaError || 'This match was abandoned or has already closed.'}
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

    if (showVsSplash) {
        return (
            <VsSplash
                me={{
                    name: myPlayerName,
                    avatarId: myCosmetics.avatarId,
                    frameId: myCosmetics.frameId,
                    titleId: myCosmetics.titleId,
                }}
                opponent={{
                    name: opponentPlayerName,
                    avatarId: opponentCosmetics.avatarId,
                    frameId: opponentCosmetics.frameId,
                    titleId: opponentCosmetics.titleId,
                }}
                topic={topicName}
                difficulty={difficultyLevel}
                questionCount={totalQuestions}
                timePerQuestion={timePerQuestion}
                tableTheme={tableTheme}
                h2h={h2h}
                onComplete={handleVsSplashComplete}
            />
        )
    }

    if (waitingForOpponent) {
        return (
            <div
                className="min-h-[100dvh] p-4 md:p-8 flex flex-col items-center justify-center"
                style={{ background: activeTheme.backdropStyle }}
            >
                <div className="max-w-xl w-full">
                    <div className="flex items-center justify-between mb-6">
                        <ConnectionStatus state={connectionState} />
                        <AudioControl variant="header" />
                    </div>

                    <ScoreBoard
                        player1Name={myPlayerName}
                        player2Name={opponentPlayerName}
                        player1Score={myScore}
                        player2Score={opponentScore}
                        player1Streak={myStreak}
                        player2Streak={opponentStreak}
                        player1AvatarId={myCosmetics.avatarId}
                        player1FrameId={myCosmetics.frameId}
                        player1TitleId={myCosmetics.titleId}
                        player2AvatarId={opponentCosmetics.avatarId}
                        player2FrameId={opponentCosmetics.frameId}
                        player2TitleId={opponentCosmetics.titleId}
                    />

                    <div className={`wood-panel border-2 ${activeTheme.panelBorderClass} text-center p-8 mt-6`}>
                        <div className="w-14 h-14 border-4 border-gold border-t-transparent rounded-full animate-spin mx-auto mb-6"></div>
                        <h2 className="text-3xl font-serif font-bold mb-3 text-gold-gradient">All Scrolls Answered!</h2>
                        <p className="text-parchment-muted font-body mb-4">
                            You've finished your questions. Waiting for{' '}
                            <span className="text-gold-light font-serif font-bold">{opponentPlayerName}</span> to conclude...
                        </p>

                        <div className="bg-wood-darker p-4 rounded-xl text-xs font-serif text-gold border border-gold/30 mb-6">
                            📜 Live scores update in real-time. Redirecting to victory results automatically!
                        </div>

                        <div className="pt-4 border-t border-gold/20 flex flex-col items-center gap-3">
                            <p className="text-xs font-serif text-parchment-muted">
                                {forfeitCountdown > 0
                                    ? `Opponent grace period: ${forfeitCountdown}s remaining`
                                    : 'Opponent grace period elapsed. You may conclude the match now.'}
                            </p>
                            {forfeitError && (
                                <p className="text-xs font-serif text-rose-300">{forfeitError}</p>
                            )}
                            <button
                                type="button"
                                onClick={handleClaimForfeit}
                                disabled={forfeitCountdown > 0}
                                className="btn-primary text-xs py-2.5 px-5 flex items-center gap-2"
                            >
                                {forfeitCountdown > 0
                                    ? `⏳ Conclude Available in ${forfeitCountdown}s`
                                    : '⚡ Conclude Duel & View Results'}
                            </button>
                        </div>
                    </div>
                </div>
            </div>
        )
    }

    if (!currentQuestion) return null

    return (
        <div
            className="min-h-[100dvh] p-4 md:p-8 relative transition-colors duration-300"
            style={{ background: activeTheme.backdropStyle }}
        >
            {/* Floating Connection Fluctuation Banner */}
            {connectionState !== 'connected' && (
                <div
                    role="status"
                    aria-live="polite"
                    className="fixed top-4 left-1/2 -translate-x-1/2 z-50 bg-amber-900/95 text-amber-100 border border-amber-500/60 px-4 py-2 rounded-full text-xs font-serif shadow-lg flex items-center gap-2"
                >
                    <span className="w-2 h-2 rounded-full bg-amber-400 animate-pulse"></span>
                    Network fluctuating — scores auto-syncing via backup link
                </div>
            )}

            <div className="max-w-4xl mx-auto">
                {/* Header */}
                <div className="flex items-center justify-between mb-3 font-serif">
                    <div className="text-xs md:text-sm text-parchment-muted tracking-wider uppercase flex items-center gap-2">
                        <span>Scroll {questionOrder} of {totalQuestions}</span>
                        {opponentAnsweredCurrent && (
                            <span className="px-2 py-0.5 rounded-full bg-gold/20 text-gold-light border border-gold/40 text-[10px] animate-pulse font-bold">
                                ⚡ Opponent Locked In!
                            </span>
                        )}
                    </div>
                    <div className="flex items-center gap-3">
                        <AudioControl variant="header" />
                        <ConnectionStatus state={connectionState} />
                    </div>
                </div>

                {/* Step Progress Pin Track */}
                <BattleProgressBar
                    totalQuestions={totalQuestions}
                    currentQuestionOrder={questionOrder}
                    opponentQuestionOrder={opponentQuestionOrder}
                    opponentAnsweredCurrent={opponentAnsweredCurrent}
                    player1AvatarId={myCosmetics.avatarId}
                    player1FrameId={myCosmetics.frameId}
                    player2AvatarId={opponentCosmetics.avatarId}
                    player2FrameId={opponentCosmetics.frameId}
                    player1Name={myPlayerName}
                    player2Name={opponentPlayerName}
                />

                {/* Scoreboard */}
                <ScoreBoard
                    player1Name={myPlayerName}
                    player2Name={opponentPlayerName}
                    player1Score={myScore}
                    player2Score={opponentScore}
                    player1Streak={myStreak}
                    player2Streak={opponentStreak}
                    player1AvatarId={myCosmetics.avatarId}
                    player1FrameId={myCosmetics.frameId}
                    player1TitleId={myCosmetics.titleId}
                    player2AvatarId={opponentCosmetics.avatarId}
                    player2FrameId={opponentCosmetics.frameId}
                    player2TitleId={opponentCosmetics.titleId}
                />

                {/* Timer */}
                <div className="flex justify-center mb-5">
                    <Timer
                        key={questionOrder}
                        duration={timePerQuestion}
                        startTime={questionStartTime}
                        onTimeout={handleTimeout}
                        paused={showFeedback || Boolean(submitError)}
                    />
                </div>

                {/* Question Scroll Card */}
                <div
                    className={`card-parchment mb-6 animate-scale-in transition-all duration-300 relative ${
                        showFeedback
                            ? isCorrect
                                ? 'border-forest/60 ring-2 ring-forest/30'
                                : 'border-burgundy/60 ring-2 ring-burgundy/30'
                            : ''
                    }`}
                >
                    {floatingScoreText && (
                        <div
                            aria-live="polite"
                            className={`absolute top-3 right-4 px-3 py-1 rounded-full text-xs font-serif font-bold shadow-lg z-20 ${
                                isCorrect
                                    ? 'bg-forest text-parchment border border-emerald-400'
                                    : 'bg-burgundy text-parchment border border-rose-400'
                            }`}
                        >
                            {floatingScoreText}
                        </div>
                    )}

                    <div className="inline-block px-3 py-1 bg-parchment-dark/70 text-parchment-muted rounded-full text-xs font-serif font-semibold tracking-wider uppercase mb-4 border border-parchment-border">
                        {currentQuestion.topic} • {currentQuestion.difficulty}
                    </div>
                    <h2 className="text-lg sm:text-2xl md:text-3xl font-serif font-bold mb-4 sm:mb-8 text-center text-parchment-text leading-snug">
                        {currentQuestion.question_text}
                    </h2>

                    {submitError && pendingSubmission && (
                        <div className="mb-4 p-3 rounded-xl bg-burgundy/10 border border-burgundy/40 text-burgundy text-xs font-serif flex items-center justify-between gap-3">
                            <span>{submitError}</span>
                            <button
                                type="button"
                                onClick={handleRetrySubmission}
                                className="btn-primary py-1.5 px-3 text-xs flex-shrink-0"
                            >
                                Retry Answer
                            </button>
                        </div>
                    )}

                    <div className="space-y-3">
                        {currentQuestion.options.map((option, index) => {
                            const isSelected = selectedAnswer === index
                            const isThisCorrect = showFeedback && correctAnswerIndex === index
                            const isThisWrong = showFeedback && isSelected && !isCorrect

                            let buttonClass = 'answer-btn'
                            if (showFeedback) {
                                if (isThisCorrect) {
                                    buttonClass += ' answer-btn-correct'
                                } else if (isThisWrong) {
                                    buttonClass += ' answer-btn-incorrect'
                                }
                            } else if (isSelected) {
                                buttonClass += ' answer-btn-selected'
                            }

                            return (
                                <button
                                    key={index}
                                    type="button"
                                    id={`arena-option-${index}`}
                                    onClick={() => handleAnswerSelect(index)}
                                    disabled={submitting || showFeedback || selectedAnswer !== null}
                                    className={buttonClass}
                                >
                                    <div className="flex items-center gap-3 w-full">
                                        <div className="w-8 h-8 rounded-lg bg-wood-medium border border-gold/40 text-gold flex items-center justify-center font-serif font-bold text-sm flex-shrink-0 shadow-sm">
                                            {String.fromCharCode(65 + index)}
                                        </div>
                                        <div className="flex-1 text-left font-body text-sm sm:text-base">
                                            {option}
                                        </div>
                                        {isThisCorrect && <span className="text-emerald-300 font-bold text-base">✓</span>}
                                        {isThisWrong && <span className="text-rose-300 font-bold text-base">✗</span>}
                                    </div>
                                </button>
                            )
                        })}
                    </div>

                    {showFeedback && (
                        <div className="mt-6 animate-slide-up" aria-live="polite">
                            <div
                                className={`p-4 rounded-xl border-2 ${
                                    isCorrect
                                        ? 'bg-forest/15 border-forest text-forest'
                                        : 'bg-burgundy/15 border-burgundy text-burgundy'
                                }`}
                            >
                                <div className="font-serif font-bold text-base mb-1">
                                    {isCorrect ? '✓ Excellent! Correct Answer.' : '✗ Incorrect Choice'}
                                </div>
                                {currentQuestion.explanation && (
                                    <div className="text-xs font-body text-parchment-text leading-relaxed">
                                        {currentQuestion.explanation}
                                    </div>
                                )}
                            </div>
                        </div>
                    )}
                </div>

                {myStreak > 0 && !showFeedback && (
                    <div className="text-center font-serif text-gold font-bold animate-pulse text-sm">
                        🪙 {getStreakText(myStreak)} Streak Multiplier Active!
                    </div>
                )}
            </div>
        </div>
    )
}
