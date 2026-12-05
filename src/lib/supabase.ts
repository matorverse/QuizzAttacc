import { createClient } from '@supabase/supabase-js'

const DEFAULT_SUPABASE_URL = 'https://zssiwfkljhwyzjeawdix.supabase.co'
const DEFAULT_SUPABASE_PUBLISHABLE_KEY = 'sb_publishable_DHpnRTVaHb92Xnb9xquwTA_NfLOXCgG'

const envUrl = (import.meta.env.VITE_SUPABASE_URL || '').trim()
const envKey = (import.meta.env.VITE_SUPABASE_ANON_KEY || '').trim()

const rawUrl = envUrl || DEFAULT_SUPABASE_URL
const rawKey = envKey || DEFAULT_SUPABASE_PUBLISHABLE_KEY

export const hasSupabaseConfig = Boolean(
    rawUrl &&
    rawKey &&
    rawUrl.startsWith('http') &&
    !rawUrl.includes('your-project') &&
    rawUrl !== 'your_supabase_project_url' &&
    !rawKey.includes('your-anon') &&
    rawKey !== 'your_supabase_anon_key'
)

const supabaseUrl = hasSupabaseConfig ? rawUrl : 'https://placeholder.supabase.co'
const supabaseAnonKey = hasSupabaseConfig ? rawKey : 'placeholder-anon-key'

export const supabase = createClient(supabaseUrl, supabaseAnonKey, {
    auth: {
        autoRefreshToken: true,
        persistSession: true,
        detectSessionInUrl: false,
    },
    realtime: {
        params: {
            eventsPerSecond: 10,
        },
    },
})

let authPromise: Promise<void> | null = null

/**
 * Ensures a Supabase Anonymous Auth session exists if supported by the project.
 * Reuses cached local session without extra HTTP calls and deduplicates concurrent sign-ins.
 */
export async function ensureAnonSession(): Promise<void> {
    if (!hasSupabaseConfig) return
    if (authPromise) return authPromise

    authPromise = (async () => {
        try {
            const { data } = await supabase.auth.getSession()
            if (data?.session) return
            await supabase.auth.signInAnonymously()
        } catch {
            // Anonymous auth may be disabled on project; RPCs fall back to playerSecret verification.
        } finally {
            authPromise = null
        }
    })()

    return authPromise
}

// Core Domain & RPC Types
export type DifficultyLevel = 'easy' | 'medium' | 'hard'
export type MatchStatus = 'waiting' | 'active' | 'finished' | 'abandoned'

export interface Player {
    id: string
    display_name: string
    avatar_id?: string
    frame_id?: string
    title_id?: string
    created_at?: string
    updated_at?: string
}

export interface RoomSettings {
    topic: string
    difficulty: DifficultyLevel
    questionCount: number
    timePerQuestion: number
    tableTheme?: string
}

export interface HeadToHeadRecord {
    myWins: number
    opponentWins: number
    ties: number
}

export interface RecentMatchRecord {
    matchId: string
    topic: string
    difficulty: string
    myScore: number
    oppScore: number
    myAccuracy: number
    myAvgTimeMs: number
    opponentName: string
    opponentAvatarId: string
    opponentFrameId: string
    result: 'win' | 'loss' | 'tie'
    createdAt: string
}

export interface PlayerProfilePayload {
    success: boolean
    error?: string
    playerId?: string
    playerSecret?: string
    profile?: {
        id: string
        displayName: string
        avatarId: string
        frameId: string
        titleId: string
        tableTheme: string
    }
    stats?: {
        matchesPlayed: number
        wins: number
        losses: number
        ties: number
        totalPoints: number
        totalCorrect: number
        totalAnswered: number
        bestStreak: number
        fastestWinAvgMs: number | null
        topicStats: Record<string, { answered: number; correct: number }>
    }
    recentMatches?: RecentMatchRecord[]
}

export interface PublicQuestion {
    id: string
    question_order?: number
    topic: string
    difficulty: DifficultyLevel
    question_text: string
    options: string[]
    explanation?: string
}

export interface MatchScore {
    id: string
    match_id: string
    player_id: string
    question_id: string
    base_points: number
    time_bonus: number
    streak_multiplier: number
    total_points: number
    current_streak: number
    created_at: string
}

export interface MatchSummary {
    id: string
    match_id: string
    winner_id?: string | null
    player1_id: string
    player2_id?: string | null
    player1_score: number
    player2_score: number
    player1_accuracy: number
    player2_accuracy: number
    player1_avg_time_ms: number
    player2_avg_time_ms: number
    total_duration_seconds: number
    created_at: string
}

export interface MatchArenaState {
    success: boolean
    error?: string
    match?: {
        id: string
        status: MatchStatus
        player1Id: string
        player2Id?: string | null
        forfeitedBy?: string | null
    }
    roomSettings?: RoomSettings
    players?: {
        myName: string
        myAvatarId?: string
        myFrameId?: string
        myTitleId?: string
        opponentId?: string | null
        opponentName: string
        opponentAvatarId?: string
        opponentFrameId?: string
        opponentTitleId?: string
    }
    h2h?: HeadToHeadRecord
    scores?: {
        myScore: number
        opponentScore: number
        myStreak: number
        opponentStreak: number
    }
    progress?: {
        myAnsweredCount: number
        nextOrder: number
        opponentAnsweredCount: number
        opponentQuestionOrder: number
        questionElapsedMs: number
        hasStartedQ1?: boolean
    }
    questions?: PublicQuestion[]
}

export interface SubmitAnswerResponse {
    success: boolean
    alreadySubmitted?: boolean
    isCorrect: boolean
    timedOut?: boolean
    correctAnswerIndex: number
    explanation?: string
    scoreId?: string
    myTotalScore?: number
    opponentTotalScore?: number
    score: {
        basePoints: number
        timeBonus: number
        streakMultiplier: number
        totalPoints: number
        currentStreak: number
    }
    matchComplete: boolean
    error?: string
}

export interface MatchResultsTournamentInfo {
    tournamentId: string
    title: string
    status: 'lobby' | 'active' | 'finished' | 'cancelled'
    roundNumber: number
    totalRounds: number
    slotIndex: number
    slotWinnerId?: string | null
    tiebreakApplied?: boolean
    championId?: string | null
}

export interface MatchResultsPayload {
    success: boolean
    error?: string
    summary?: MatchSummary
    player1?: Player
    player2?: Player | null
    roomSettings?: RoomSettings
    forfeitedBy?: string | null
    forfeitReason?: string | null
    matchStatus?: MatchStatus
    tournament?: MatchResultsTournamentInfo | null
}

export type TournamentStatus = 'lobby' | 'active' | 'finished' | 'cancelled'
export type TournamentSlotStatus = 'pending' | 'ready' | 'active' | 'finished'
export type TournamentSeedingMode = 'random' | 'join_order'

export interface TournamentInfo {
    id: string
    code: string | null
    hostId: string
    title: string
    topic: string
    difficulty: DifficultyLevel
    questionCount: number
    timePerQuestion: number
    tableTheme: string
    maxPlayers: 4 | 8
    totalRounds: 2 | 3
    currentRound: number
    seedingMode: TournamentSeedingMode
    status: TournamentStatus
    championId?: string | null
    startedAt?: string | null
    finishedAt?: string | null
    createdAt: string
}

export interface TournamentParticipant {
    playerId: string
    displayName: string
    avatarId: string
    frameId: string
    titleId: string
    seed?: number | null
    eliminatedInRound?: number | null
    isHost: boolean
    joinedAt: string
}

export interface TournamentSlot {
    id: string
    roundNumber: number
    slotIndex: number
    matchId?: string | null
    player1Id?: string | null
    player2Id?: string | null
    player1Score: number
    player2Score: number
    winnerId?: string | null
    loserId?: string | null
    tiebreakApplied: boolean
    status: TournamentSlotStatus
    nextSlotId?: string | null
    nextSlotPosition?: 1 | 2 | null
    forfeitedBy?: string | null
    forfeitReason?: string | null
    startedAt?: string | null
}

export interface TournamentStatePayload {
    success: boolean
    error?: string
    tournament?: TournamentInfo
    participants?: TournamentParticipant[]
    slots?: TournamentSlot[]
    caller?: {
        playerId?: string | null
        isParticipant: boolean
        isHost: boolean
        myActiveSlotId?: string | null
        myActiveMatchId?: string | null
        eliminatedInRound?: number | null
    }
}
