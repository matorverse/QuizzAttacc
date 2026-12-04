// Local Tavern Duel Manager using BroadcastChannel & localStorage
// Enables 1v1 duels across multiple browser tabs with zero server dependencies or offline fallback

import { getOfflineQuestions, OfflineQuestion } from './offlineQuestions'

export interface LocalPlayer {
    id: string
    display_name: string
}

export interface LocalRoom {
    id: string
    code: string
    host_id: string
    topic: string
    difficulty: string
    question_count: number
    time_per_question: number
    table_theme: string
    created_at: string
}

export interface LocalScoreEntry {
    basePoints: number
    timeBonus: number
    streakMultiplier: number
    totalPoints: number
    currentStreak: number
}

export interface LocalAnswerEntry {
    questionId: string
    selectedAnswerIndex: number
    isCorrect: boolean
    timeTakenMs: number
    submittedAt: string
}

export interface LocalMatch {
    id: string
    room_id: string
    room_code: string
    player1_id: string
    player2_id?: string
    player1_name: string
    player2_name?: string
    p1_avatar_id: string
    p1_frame_id: string
    p1_title_id: string
    p2_avatar_id?: string
    p2_frame_id?: string
    p2_title_id?: string
    topic: string
    difficulty: string
    time_per_question: number
    table_theme: string
    status: 'waiting' | 'active' | 'finished' | 'abandoned'
    questions: OfflineQuestion[]
    p1_scores: Record<string, LocalScoreEntry>
    p2_scores: Record<string, LocalScoreEntry>
    p1_answers: Record<string, LocalAnswerEntry>
    p2_answers: Record<string, LocalAnswerEntry>
    p1_streak: number
    p2_streak: number
    forfeited_by?: string
    created_at: string
    started_at?: string
    finished_at?: string
}

const DUEL_CHANNEL_NAME = 'quizzattacc_duel_sync'
const ROOM_CHARS = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'
const LOCAL_TTL_MS = 2 * 60 * 60 * 1000

let duelBroadcastChannel: BroadcastChannel | null = null

function generateId(prefix: string): string {
    if (typeof crypto !== 'undefined' && typeof crypto.randomUUID === 'function') {
        return `${prefix}-${crypto.randomUUID()}`
    }
    return `${prefix}-${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 10)}`
}

function generateRoomCode(): string {
    const bytes = new Uint8Array(6)
    if (typeof crypto !== 'undefined' && typeof crypto.getRandomValues === 'function') {
        crypto.getRandomValues(bytes)
    } else {
        for (let i = 0; i < 6; i++) {
            bytes[i] = Math.floor(Math.random() * 256)
        }
    }
    let code = ''
    for (let i = 0; i < 6; i++) {
        code += ROOM_CHARS.charAt(bytes[i] & 31)
    }
    return code
}

function pruneExpiredLocalDuels(): void {
    if (typeof localStorage === 'undefined') return
    try {
        const cutoff = Date.now() - LOCAL_TTL_MS
        const keysToRemove: string[] = []
        for (let i = 0; i < localStorage.length; i++) {
            const key = localStorage.key(i)
            if (!key) continue
            if (key.startsWith('quizzattacc_match_')) {
                const raw = localStorage.getItem(key)
                if (!raw) continue
                try {
                    const m = JSON.parse(raw) as Partial<LocalMatch>
                    const createdTs = m.created_at ? new Date(m.created_at).getTime() : 0
                    if (createdTs && createdTs < cutoff) {
                        keysToRemove.push(key)
                        if (m.room_code) {
                            keysToRemove.push(`quizzattacc_room_${m.room_code}`)
                            keysToRemove.push(`quizzattacc_room_to_match_${m.room_code}`)
                        }
                    }
                } catch {
                    keysToRemove.push(key)
                }
            }
        }
        keysToRemove.forEach((k) => localStorage.removeItem(k))
    } catch {
        // Ignore storage errors
    }
}

export function getDuelChannel(): BroadcastChannel | null {
    if (typeof window === 'undefined' || typeof BroadcastChannel === 'undefined') return null
    if (!duelBroadcastChannel) {
        duelBroadcastChannel = new BroadcastChannel(DUEL_CHANNEL_NAME)
    }
    return duelBroadcastChannel
}

export function broadcastDuelEvent(matchId: string, event: string, payload: unknown): void {
    const channel = getDuelChannel()
    if (channel) {
        channel.postMessage({ matchId, event, payload, timestamp: Date.now() })
    }
}

export function subscribeDuelEvents(
    matchId: string,
    callback: (event: string, payload: any) => void
): () => void {
    const channel = getDuelChannel()
    if (!channel) return () => {}

    const handler = (msgEvt: MessageEvent) => {
        const data = msgEvt.data
        if (data && data.matchId === matchId) {
            callback(data.event, data.payload)
        }
    }

    channel.addEventListener('message', handler)
    return () => {
        channel.removeEventListener('message', handler)
    }
}

// Local Room Creation
export function createLocalDuel(formData: {
    displayName: string
    topic: string
    difficulty: string
    questionCount: number
    timePerQuestion: number
    avatarId?: string
    frameId?: string
    titleId?: string
    tableTheme?: string
}) {
    pruneExpiredLocalDuels()

    const cleanName = formData.displayName.trim()
    if (cleanName.length < 2 || cleanName.length > 30) {
        throw new Error('Display name must be 2-30 characters')
    }

    const playerId = generateId('local-p1')
    const roomId = generateId('room')
    const matchId = generateId('match')

    let roomCode = generateRoomCode()
    let guard = 0
    while (localStorage.getItem(`quizzattacc_room_to_match_${roomCode}`) && guard < 10) {
        roomCode = generateRoomCode()
        guard++
    }

    const questions = getOfflineQuestions(formData.topic, formData.difficulty, formData.questionCount)
    const nowIso = new Date().toISOString()
    const tableTheme = formData.tableTheme || 'mahogany'

    const room: LocalRoom = {
        id: roomId,
        code: roomCode,
        host_id: playerId,
        topic: formData.topic,
        difficulty: formData.difficulty,
        question_count: formData.questionCount,
        time_per_question: formData.timePerQuestion,
        table_theme: tableTheme,
        created_at: nowIso,
    }

    const match: LocalMatch = {
        id: matchId,
        room_id: roomId,
        room_code: roomCode,
        player1_id: playerId,
        player1_name: cleanName,
        p1_avatar_id: formData.avatarId || 'swords',
        p1_frame_id: formData.frameId || 'brass',
        p1_title_id: formData.titleId || 'tavern_guest',
        topic: formData.topic,
        difficulty: formData.difficulty,
        time_per_question: formData.timePerQuestion,
        table_theme: tableTheme,
        status: 'waiting',
        questions,
        p1_scores: {},
        p2_scores: {},
        p1_answers: {},
        p2_answers: {},
        p1_streak: 0,
        p2_streak: 0,
        created_at: nowIso,
    }

    localStorage.setItem(`quizzattacc_room_${roomCode}`, JSON.stringify(room))
    localStorage.setItem(`quizzattacc_match_${matchId}`, JSON.stringify(match))
    localStorage.setItem(`quizzattacc_room_to_match_${roomCode}`, matchId)

    return {
        success: true,
        roomCode,
        matchId,
        playerId,
        roomSettings: {
            topic: formData.topic,
            difficulty: formData.difficulty,
            questionCount: formData.questionCount,
            timePerQuestion: formData.timePerQuestion,
            tableTheme,
        },
    }
}

export function cancelLocalWaitingRoom(matchId: string): void {
    const match = getLocalMatch(matchId)
    if (!match || match.status !== 'waiting') return
    match.status = 'abandoned'
    localStorage.setItem(`quizzattacc_match_${matchId}`, JSON.stringify(match))
    if (match.room_code) {
        localStorage.removeItem(`quizzattacc_room_to_match_${match.room_code}`)
    }
}

// Local Room Joining
export function joinLocalDuel(
    displayName: string,
    rawCode: string,
    cosmetics?: { avatarId?: string; frameId?: string; titleId?: string }
) {
    pruneExpiredLocalDuels()

    const cleanName = displayName.trim()
    if (cleanName.length < 2 || cleanName.length > 30) {
        throw new Error('Display name must be 2-30 characters')
    }

    const cleanCode = rawCode.replace(/[^A-Z0-9]/gi, '').toUpperCase()
    const matchId = localStorage.getItem(`quizzattacc_room_to_match_${cleanCode}`)

    if (!matchId) {
        throw new Error('Table not found in Tavern. Please check your room code.')
    }

    const matchStr = localStorage.getItem(`quizzattacc_match_${matchId}`)
    if (!matchStr) {
        throw new Error('Match instance not found.')
    }

    const roomStr = localStorage.getItem(`quizzattacc_room_${cleanCode}`)
    const room: LocalRoom | null = roomStr ? JSON.parse(roomStr) : null

    const match: LocalMatch = JSON.parse(matchStr)

    if (match.status !== 'waiting') {
        throw new Error(`Cannot join: match is already ${match.status}.`)
    }

    const playerId = generateId('local-p2')
    match.player2_id = playerId
    match.player2_name = cleanName
    match.p2_avatar_id = cosmetics?.avatarId || 'swords'
    match.p2_frame_id = cosmetics?.frameId || 'brass'
    match.p2_title_id = cosmetics?.titleId || 'tavern_guest'
    match.status = 'active'
    match.started_at = new Date().toISOString()

    localStorage.setItem(`quizzattacc_match_${matchId}`, JSON.stringify(match))

    broadcastDuelEvent(matchId, 'PLAYER_JOINED', {
        matchId,
        player2Id: playerId,
        player2Name: cleanName,
    })

    const timePerQuestion = match.time_per_question || room?.time_per_question || 15
    const tableTheme = match.table_theme || room?.table_theme || 'mahogany'

    return {
        success: true,
        matchId,
        playerId,
        opponent: {
            id: match.player1_id,
            displayName: match.player1_name,
            avatarId: match.p1_avatar_id || 'swords',
            frameId: match.p1_frame_id || 'brass',
            titleId: match.p1_title_id || 'tavern_guest',
        },
        roomSettings: {
            topic: match.topic || room?.topic || match.questions[0]?.topic || 'General Knowledge',
            difficulty: match.difficulty || room?.difficulty || match.questions[0]?.difficulty || 'medium',
            questionCount: match.questions.length,
            timePerQuestion,
            tableTheme,
        },
    }
}

export function getLocalPublicQuestions(matchId: string) {
    const match = getLocalMatch(matchId)
    if (!match) return []

    return match.questions.map((q, index) => ({
        question_order: index + 1,
        question_id: q.id,
        questions: {
            id: q.id,
            topic: q.topic,
            difficulty: q.difficulty,
            question_text: q.question_text,
            options: q.options,
        },
    }))
}

export function getLocalMatch(matchId: string): LocalMatch | null {
    try {
        const matchStr = localStorage.getItem(`quizzattacc_match_${matchId}`)
        return matchStr ? (JSON.parse(matchStr) as LocalMatch) : null
    } catch {
        return null
    }
}

// Restore complete local arena snapshot (fixes score/question reset on refresh & passes cosmetics)
export function getLocalArenaSnapshot(matchId: string, playerId: string) {
    const match = getLocalMatch(matchId)
    if (!match) return null

    const isPlayer1 = playerId === match.player1_id
    const myScores = isPlayer1 ? match.p1_scores : match.p2_scores
    const oppScores = isPlayer1 ? match.p2_scores : match.p1_scores
    const myAnswers = isPlayer1 ? match.p1_answers : match.p2_answers
    const oppAnswers = isPlayer1 ? match.p2_answers : match.p1_answers

    const myScore = Object.values(myScores).reduce((sum, s) => sum + (s.totalPoints || 0), 0)
    const opponentScore = Object.values(oppScores).reduce((sum, s) => sum + (s.totalPoints || 0), 0)
    const myAnsweredCount = Object.keys(myAnswers).length
    const oppAnsweredCount = Object.keys(oppAnswers).length

    return {
        status: match.status,
        myName: isPlayer1 ? match.player1_name : match.player2_name || 'Guest',
        myAvatarId: isPlayer1 ? match.p1_avatar_id || 'swords' : match.p2_avatar_id || 'swords',
        myFrameId: isPlayer1 ? match.p1_frame_id || 'brass' : match.p2_frame_id || 'brass',
        myTitleId: isPlayer1 ? match.p1_title_id || 'tavern_guest' : match.p2_title_id || 'tavern_guest',
        opponentName: isPlayer1 ? match.player2_name || 'Opponent' : match.player1_name,
        opponentAvatarId: isPlayer1 ? match.p2_avatar_id || 'swords' : match.p1_avatar_id || 'swords',
        opponentFrameId: isPlayer1 ? match.p2_frame_id || 'brass' : match.p1_frame_id || 'brass',
        opponentTitleId: isPlayer1 ? match.p2_title_id || 'tavern_guest' : match.p1_title_id || 'tavern_guest',
        tableTheme: match.table_theme || 'mahogany',
        topic: match.topic || match.questions[0]?.topic || 'General Knowledge',
        difficulty: match.difficulty || match.questions[0]?.difficulty || 'medium',
        h2h: { myWins: 0, opponentWins: 0, ties: 0 },
        myScore,
        opponentScore,
        myStreak: isPlayer1 ? (match.p1_streak ?? 0) : (match.p2_streak ?? 0),
        opponentStreak: isPlayer1 ? (match.p2_streak ?? 0) : (match.p1_streak ?? 0),
        nextOrder: myAnsweredCount + 1,
        opponentQuestionOrder: Math.min(oppAnsweredCount + 1, match.questions.length),
        totalQuestions: match.questions.length,
        timePerQuestion: match.time_per_question || 15,
        questions: getLocalPublicQuestions(matchId),
    }
}

// Local Answer Submission (Idempotent + uses configured time_per_question)
export function submitLocalAnswer(params: {
    matchId: string
    playerId: string
    questionId: string
    selectedAnswerIndex: number
    timeTakenMs: number
}) {
    const match = getLocalMatch(params.matchId)
    if (!match) throw new Error('Match not found')

    const isPlayer1 = params.playerId === match.player1_id
    const isPlayer2 = params.playerId === match.player2_id

    if (!isPlayer1 && !isPlayer2) {
        throw new Error('Player not in this match')
    }

    const question = match.questions.find((q) => q.id === params.questionId)
    if (!question) throw new Error('Question not found')

    const existingAnswers = isPlayer1 ? match.p1_answers : match.p2_answers
    const existingScores = isPlayer1 ? match.p1_scores : match.p2_scores

    if (existingAnswers[params.questionId]) {
        const prevAns = existingAnswers[params.questionId]
        const prevScore = existingScores[params.questionId]
        return {
            success: true,
            alreadySubmitted: true,
            isCorrect: prevAns.isCorrect,
            correctAnswerIndex: question.correct_answer_index,
            explanation: question.explanation,
            score: prevScore,
            matchComplete: match.status === 'finished',
        }
    }

    const isCorrect =
        params.selectedAnswerIndex >= 0 && params.selectedAnswerIndex === question.correct_answer_index

    let basePoints = 0
    let timeBonus = 0
    let streakMultiplier = 1.0
    let currentStreak = 0

    const timeLimitMs = Math.max(1, match.time_per_question || 15) * 1000

    if (isCorrect) {
        basePoints = 100
        const clampedTime = Math.max(0, Math.min(params.timeTakenMs, timeLimitMs))
        const timeBonusRatio = Math.max(0, (timeLimitMs - clampedTime) / timeLimitMs)
        timeBonus = Math.round(timeBonusRatio * 50)

        const prevStreak = isPlayer1 ? (match.p1_streak ?? 0) : (match.p2_streak ?? 0)
        currentStreak = prevStreak + 1

        if (currentStreak === 1) streakMultiplier = 1.0
        else if (currentStreak === 2) streakMultiplier = 1.1
        else streakMultiplier = 1.3
    } else {
        currentStreak = 0
    }

    const totalPoints = isCorrect ? Math.round((basePoints + timeBonus) * streakMultiplier) : 0

    const scoreEntry: LocalScoreEntry = {
        basePoints,
        timeBonus,
        streakMultiplier,
        totalPoints,
        currentStreak,
    }

    const answerEntry: LocalAnswerEntry = {
        questionId: params.questionId,
        selectedAnswerIndex: params.selectedAnswerIndex,
        isCorrect,
        timeTakenMs: Math.min(Math.max(0, params.timeTakenMs), timeLimitMs),
        submittedAt: new Date().toISOString(),
    }

    if (isPlayer1) {
        match.p1_scores[params.questionId] = scoreEntry
        match.p1_answers[params.questionId] = answerEntry
        match.p1_streak = currentStreak
    } else {
        match.p2_scores[params.questionId] = scoreEntry
        match.p2_answers[params.questionId] = answerEntry
        match.p2_streak = currentStreak
    }

    const qCount = match.questions.length
    const p1Done = Object.keys(match.p1_answers).length >= qCount
    const p2Done = Object.keys(match.p2_answers).length >= qCount
    let matchComplete = false

    if (p1Done && p2Done) {
        match.status = 'finished'
        match.finished_at = new Date().toISOString()
        matchComplete = true
    }

    localStorage.setItem(`quizzattacc_match_${params.matchId}`, JSON.stringify(match))

    const totalScore = Object.values(isPlayer1 ? match.p1_scores : match.p2_scores).reduce(
        (sum, s) => sum + (s.totalPoints || 0),
        0
    )

    broadcastDuelEvent(params.matchId, 'SCORE_UPDATED', {
        playerId: params.playerId,
        totalPoints,
        totalScore,
        currentStreak,
        questionId: params.questionId,
    })

    if (matchComplete) {
        broadcastDuelEvent(params.matchId, 'MATCH_FINISHED', { matchId: params.matchId })
    }

    return {
        success: true,
        isCorrect,
        correctAnswerIndex: question.correct_answer_index,
        explanation: question.explanation,
        score: scoreEntry,
        matchComplete,
    }
}

export function forfeitLocalMatch(matchId: string, playerId: string, voluntary: boolean = false) {
    const match = getLocalMatch(matchId)
    if (!match) return { success: false, error: 'Match not found' }
    if (match.status === 'finished') return { success: true, matchComplete: true }

    const isPlayer1 = playerId === match.player1_id
    const opponentId = isPlayer1 ? match.player2_id : match.player1_id

    match.status = 'finished'
    match.forfeited_by = voluntary ? playerId : opponentId
    match.finished_at = new Date().toISOString()
    localStorage.setItem(`quizzattacc_match_${matchId}`, JSON.stringify(match))

    broadcastDuelEvent(matchId, 'MATCH_FINISHED', { matchId, forfeitedBy: match.forfeited_by })
    return { success: true, matchComplete: true }
}
