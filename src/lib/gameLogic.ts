// Game state management and utility functions for QuizzAttacc

export interface GameState {
    matchId: string
    playerId: string
    playerSecret?: string
    opponentId: string
    currentQuestionOrder: number
    totalQuestions: number
    timePerQuestion: number
    topic: string
    difficulty: string
    isLocal?: boolean
}

export interface PlayerIdentity {
    playerId: string
    playerSecret?: string
}

const GAME_STATE_KEY = 'quizexe_game_state'
const PLAYER_ID_KEY = 'quizexe_persistent_player_id'
const PLAYER_SECRET_KEY = 'quizexe_persistent_player_secret'
const MATCH_CREDENTIALS_KEY = 'quizexe_match_credentials'
const DISPLAY_NAME_KEY = 'quizexe_display_name'
const REMATCH_PRESET_KEY = 'quizexe_rematch_preset'
const WAITING_ROOM_KEY = 'quizexe_waiting_room'
const ACTIVE_TOURNAMENT_KEY = 'quizexe_active_tournament'

export const TRIVIA_TOPICS = [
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
] as const

export const DIFFICULTIES = ['easy', 'medium', 'hard'] as const
export const QUESTION_COUNTS = [5, 10, 15] as const
export const TIME_OPTIONS = [10, 15, 20, 30] as const

export function withTimeout<T>(promise: Promise<T>, ms: number, label: string): Promise<T> {
    let timer: ReturnType<typeof setTimeout>
    return Promise.race([
        promise.finally(() => clearTimeout(timer)),
        new Promise<never>((_, reject) => {
            timer = setTimeout(() => reject(new Error(label)), ms)
        }),
    ])
}

export interface ActiveTournamentRef {
    tournamentId: string
    code?: string | null
    title?: string
}

export const saveActiveTournament = (ref: ActiveTournamentRef): void => {
    if (!ref.tournamentId) return
    const ls = typeof localStorage !== 'undefined' ? localStorage : undefined
    safeSetStorage(ls, ACTIVE_TOURNAMENT_KEY, JSON.stringify(ref))
}

export const loadActiveTournament = (): ActiveTournamentRef | null => {
    const ls = typeof localStorage !== 'undefined' ? localStorage : undefined
    const raw = safeGetStorage(ls, ACTIVE_TOURNAMENT_KEY)
    if (!raw) return null
    try {
        const parsed = JSON.parse(raw)
        return parsed?.tournamentId ? (parsed as ActiveTournamentRef) : null
    } catch {
        return null
    }
}

export const clearActiveTournament = (): void => {
    const ls = typeof localStorage !== 'undefined' ? localStorage : undefined
    safeRemoveStorage(ls, ACTIVE_TOURNAMENT_KEY)
}

export const getTournamentRoundLabel = (roundNumber: number, totalRounds: number): string => {
    const remaining = totalRounds - roundNumber
    if (remaining <= 0) return 'Grand Final'
    if (remaining === 1) return 'Semifinals'
    if (remaining === 2) return 'Quarterfinals'
    return `Round ${roundNumber}`
}

function safeGetStorage(storage: Storage | undefined, key: string): string | null {
    if (!storage) return null
    try {
        return storage.getItem(key)
    } catch {
        return null
    }
}

function safeSetStorage(storage: Storage | undefined, key: string, value: string): void {
    if (!storage) return
    try {
        storage.setItem(key, value)
    } catch {
        // Ignore storage quota or private-browsing exceptions
    }
}

function safeRemoveStorage(storage: Storage | undefined, key: string): void {
    if (!storage) return
    try {
        storage.removeItem(key)
    } catch {
        // Ignore storage errors
    }
}

export const saveGameState = (state: GameState): void => {
    const ls = typeof localStorage !== 'undefined' ? localStorage : undefined
    safeSetStorage(ls, GAME_STATE_KEY, JSON.stringify(state))
    if (state.playerId) {
        saveMatchCredentials(state.matchId, state.playerId, state.playerSecret)
        if (!state.isLocal && !state.matchId.startsWith('match-')) {
            safeSetStorage(ls, PLAYER_ID_KEY, state.playerId)
            if (state.playerSecret) {
                safeSetStorage(ls, PLAYER_SECRET_KEY, state.playerSecret)
            }
        }
    }
}

export const loadGameState = (): GameState | null => {
    const ls = typeof localStorage !== 'undefined' ? localStorage : undefined
    const saved = safeGetStorage(ls, GAME_STATE_KEY)
    if (!saved) return null
    try {
        const parsed = JSON.parse(saved)
        if (parsed && typeof parsed.matchId === 'string' && typeof parsed.playerId === 'string') {
            return parsed as GameState
        }
        return null
    } catch {
        return null
    }
}

export const saveMatchCredentials = (matchId: string, playerId: string, playerSecret?: string): void => {
    if (!matchId || !playerId) return
    const ls = typeof localStorage !== 'undefined' ? localStorage : undefined
    const raw = safeGetStorage(ls, MATCH_CREDENTIALS_KEY)
    let map: Record<string, PlayerIdentity> = {}
    if (raw) {
        try {
            const parsed = JSON.parse(raw)
            if (parsed && typeof parsed === 'object') map = parsed
        } catch {
            map = {}
        }
    }

    // Keep map bounded to recent 20 matches
    const keys = Object.keys(map)
    if (keys.length >= 20) {
        delete map[keys[0]]
    }

    map[matchId] = { playerId, playerSecret }
    safeSetStorage(ls, MATCH_CREDENTIALS_KEY, JSON.stringify(map))
}

export const getMatchCredentials = (matchId?: string | null): PlayerIdentity | null => {
    const ls = typeof localStorage !== 'undefined' ? localStorage : undefined
    if (matchId) {
        const raw = safeGetStorage(ls, MATCH_CREDENTIALS_KEY)
        if (raw) {
            try {
                const map = JSON.parse(raw)
                if (map?.[matchId]?.playerId) {
                    return map[matchId] as PlayerIdentity
                }
            } catch {
                // ignore malformed storage
            }
        }
    }
    const state = loadGameState()
    if (state && (!matchId || state.matchId === matchId)) {
        return { playerId: state.playerId, playerSecret: state.playerSecret }
    }
    return null
}

export interface LocalProfilePrefs {
    displayName: string
    avatarId: string
    frameId: string
    titleId: string
    tableTheme: string
}

const LOCAL_PROFILE_KEY = 'quizexe_local_profile'

export const savePersistentIdentity = (playerId: string, playerSecret?: string): void => {
    if (!playerId) return
    const ls = typeof localStorage !== 'undefined' ? localStorage : undefined
    safeSetStorage(ls, PLAYER_ID_KEY, playerId)
    if (playerSecret) {
        safeSetStorage(ls, PLAYER_SECRET_KEY, playerSecret)
    }
}

export const getPersistentIdentity = (): PlayerIdentity | null => {
    const ls = typeof localStorage !== 'undefined' ? localStorage : undefined
    const playerId = safeGetStorage(ls, PLAYER_ID_KEY)
    if (!playerId) return null
    const playerSecret = safeGetStorage(ls, PLAYER_SECRET_KEY) || undefined
    return { playerId, playerSecret }
}

export const getPersistentPlayerId = (): string | null => {
    return getPersistentIdentity()?.playerId ?? null
}

export const saveLocalProfile = (profile: Partial<LocalProfilePrefs>): void => {
    const current = loadLocalProfile()
    const merged: LocalProfilePrefs = {
        displayName: (profile.displayName ?? current.displayName).trim(),
        avatarId: profile.avatarId ?? current.avatarId,
        frameId: profile.frameId ?? current.frameId,
        titleId: profile.titleId ?? current.titleId,
        tableTheme: profile.tableTheme ?? current.tableTheme,
    }
    const ls = typeof localStorage !== 'undefined' ? localStorage : undefined
    safeSetStorage(ls, LOCAL_PROFILE_KEY, JSON.stringify(merged))
    if (merged.displayName) {
        safeSetStorage(ls, DISPLAY_NAME_KEY, merged.displayName)
    }
}

export const loadLocalProfile = (): LocalProfilePrefs => {
    const ls = typeof localStorage !== 'undefined' ? localStorage : undefined
    const raw = safeGetStorage(ls, LOCAL_PROFILE_KEY)
    const fallbackName = safeGetStorage(ls, DISPLAY_NAME_KEY) || ''
    const defaults: LocalProfilePrefs = {
        displayName: fallbackName,
        avatarId: 'swords',
        frameId: 'brass',
        titleId: 'tavern_guest',
        tableTheme: 'mahogany',
    }
    if (!raw) return defaults
    try {
        const parsed = JSON.parse(raw)
        return {
            displayName: typeof parsed.displayName === 'string' && parsed.displayName ? parsed.displayName : fallbackName,
            avatarId: parsed.avatarId || 'swords',
            frameId: parsed.frameId || 'brass',
            titleId: parsed.titleId || 'tavern_guest',
            tableTheme: parsed.tableTheme || 'mahogany',
        }
    } catch {
        return defaults
    }
}

export const saveDisplayName = (name: string): void => {
    const trimmed = name.trim()
    if (trimmed) {
        const ls = typeof localStorage !== 'undefined' ? localStorage : undefined
        safeSetStorage(ls, DISPLAY_NAME_KEY, trimmed)
    }
}

export const loadDisplayName = (): string => {
    const ls = typeof localStorage !== 'undefined' ? localStorage : undefined
    return safeGetStorage(ls, DISPLAY_NAME_KEY) || ''
}

export const saveRematchPreset = (preset: {
    topic: string
    difficulty: string
    questionCount: number
    timePerQuestion: number
}): void => {
    const ss = typeof sessionStorage !== 'undefined' ? sessionStorage : undefined
    safeSetStorage(ss, REMATCH_PRESET_KEY, JSON.stringify(preset))
}

export const consumeRematchPreset = () => {
    const ss = typeof sessionStorage !== 'undefined' ? sessionStorage : undefined
    const raw = safeGetStorage(ss, REMATCH_PRESET_KEY)
    if (!raw) return null
    safeRemoveStorage(ss, REMATCH_PRESET_KEY)
    try {
        return JSON.parse(raw)
    } catch {
        return null
    }
}

export const clearRematchPreset = (): void => {
    const ss = typeof sessionStorage !== 'undefined' ? sessionStorage : undefined
    safeRemoveStorage(ss, REMATCH_PRESET_KEY)
}

export interface WaitingRoomSession {
    roomCode: string
    matchId: string
    playerId: string
    playerSecret?: string
    isLocal: boolean
    topic: string
    difficulty: string
    questionCount: number
    timePerQuestion: number
}

export const saveWaitingRoom = (waiting: WaitingRoomSession): void => {
    const ss = typeof sessionStorage !== 'undefined' ? sessionStorage : undefined
    safeSetStorage(ss, WAITING_ROOM_KEY, JSON.stringify(waiting))
}

export const loadWaitingRoom = (): WaitingRoomSession | null => {
    const ss = typeof sessionStorage !== 'undefined' ? sessionStorage : undefined
    const raw = safeGetStorage(ss, WAITING_ROOM_KEY)
    if (!raw) return null
    try {
        const parsed = JSON.parse(raw)
        return parsed?.roomCode && parsed?.matchId ? parsed : null
    } catch {
        return null
    }
}

export const clearWaitingRoom = (): void => {
    const ss = typeof sessionStorage !== 'undefined' ? sessionStorage : undefined
    safeRemoveStorage(ss, WAITING_ROOM_KEY)
}

const NAMED_HTML_ENTITIES: Record<string, string> = {
    quot: '"', apos: "'", amp: '&', lt: '<', gt: '>', nbsp: ' ', deg: '°',
    eacute: 'é', Eacute: 'É', egrave: 'è', Egrave: 'È', ecirc: 'ê', euml: 'ë', Euml: 'Ë',
    aacute: 'á', Aacute: 'Á', agrave: 'à', acirc: 'â', auml: 'ä', Auml: 'Ä', aring: 'å', Aring: 'Å', aelig: 'æ', AElig: 'Æ',
    iacute: 'í', Iacute: 'Í', igrave: 'ì', icirc: 'î', iuml: 'ï', Iuml: 'Ï',
    oacute: 'ó', Oacute: 'Ó', ograve: 'ò', ocirc: 'ô', ouml: 'ö', Ouml: 'Ö', oslash: 'ø', Oslash: 'Ø',
    uacute: 'ú', Uacute: 'Ú', ugrave: 'ù', ucirc: 'û', uuml: 'ü', Uuml: 'Ü',
    ntilde: 'ñ', Ntilde: 'Ñ', ccedil: 'ç', Ccedil: 'Ç', szlig: 'ß', micro: 'µ',
    shy: '', hellip: '…', rsquo: "'", lsquo: "'", rdquo: '"', ldquo: '"', ndash: '–', mdash: '—',
    copy: '©', reg: '®', trade: '™', euro: '€', pound: '£', yen: '¥', cent: '¢', times: '×', divide: '÷',
}

const DEC_ENTITY_RE = /&#(\d+);/g
const HEX_ENTITY_RE = /&#x([0-9a-fA-F]+);/g
const NAMED_ENTITY_RE = /&([a-zA-Z]+);/g

// Robust HTML entity decoder for OpenTDB trivia questions
export const decodeHtmlEntities = (text: string): string => {
    if (!text || !text.includes('&')) return text || ''
    return text
        .replace(DEC_ENTITY_RE, (_, dec) => String.fromCodePoint(Number(dec)))
        .replace(HEX_ENTITY_RE, (_, hex) => String.fromCodePoint(parseInt(hex, 16)))
        .replace(NAMED_ENTITY_RE, (match, name) =>
            Object.prototype.hasOwnProperty.call(NAMED_HTML_ENTITIES, name)
                ? NAMED_HTML_ENTITIES[name]
                : match
        )
}

// Timer utilities
export const formatTime = (seconds: number): string => {
    return Math.max(0, seconds).toString().padStart(2, '0')
}

export const getTimerColor = (remainingSeconds: number, totalSeconds: number): string => {
    const safeTotal = Math.max(1, totalSeconds)
    const percentage = (remainingSeconds / safeTotal) * 100
    if (percentage > 50) return 'text-gold'
    if (percentage > 25) return 'text-amber-500'
    return 'text-burgundy'
}

// Score formatting
export const formatScore = (score: number): string => {
    return score.toLocaleString()
}

export const getStreakText = (streak: number): string => {
    if (streak === 0) return ''
    if (streak === 1) return '1x'
    if (streak === 2) return '1.1x 🪙'
    return '1.3x 🪙🪙'
}

// Connection state
export type ConnectionState = 'connected' | 'reconnecting' | 'disconnected'

export const getConnectionColor = (state: ConnectionState): string => {
    switch (state) {
        case 'connected':
            return 'bg-forest'
        case 'reconnecting':
            return 'bg-amber-500'
        case 'disconnected':
            return 'bg-burgundy'
    }
}

export const getConnectionText = (state: ConnectionState): string => {
    switch (state) {
        case 'connected':
            return 'Connected'
        case 'reconnecting':
            return 'Reconnecting...'
        case 'disconnected':
            return 'Disconnected'
    }
}

// Room code formatting
export const formatRoomCode = (code: string): string => {
    const cleaned = code.replace(/[^A-Z0-9]/gi, '').toUpperCase()
    if (cleaned.length <= 3) return cleaned
    return `${cleaned.slice(0, 3)}-${cleaned.slice(3, 6)}`
}

export const parseRoomCode = (formatted: string): string => {
    return formatted.replace(/[^A-Z0-9]/gi, '').toUpperCase().slice(0, 6)
}

// Generate player avatar from initials
export const getPlayerAvatar = (displayName: string): string => {
    const cleaned = displayName.trim()
    if (!cleaned) return '??'
    const words = cleaned.split(/\s+/).filter(Boolean)
    const initials = words.map((word) => word[0]).join('').toUpperCase().slice(0, 2)
    return initials || cleaned.slice(0, 2).toUpperCase()
}
