import { useState, useEffect } from 'react'
import { useNavigate, useSearchParams } from 'react-router-dom'
import { supabase, ensureAnonSession, TournamentSeedingMode } from '../lib/supabase'
import {
    TRIVIA_TOPICS,
    DIFFICULTIES,
    QUESTION_COUNTS,
    TIME_OPTIONS,
    formatRoomCode,
    parseRoomCode,
    loadLocalProfile,
    saveLocalProfile,
    saveDisplayName,
    getPersistentIdentity,
    savePersistentIdentity,
    loadActiveTournament,
    saveActiveTournament,
    clearActiveTournament,
    withTimeout,
} from '../lib/gameLogic'
import { TABLE_THEMES, TableThemeId } from '../lib/cosmetics'
import {
    playClick,
    playOptionTick,
    playRoomCreated,
    playOpponentJoined,
} from '../lib/audio'

const BRACKET_SIZES: Array<{ size: 4 | 8; subtitle: string }> = [
    { size: 4, subtitle: 'Semis & Final (2 Rounds)' },
    { size: 8, subtitle: 'Quarters, Semis & Final (3 Rounds)' },
]

const SEEDING_OPTIONS: Array<{ id: TournamentSeedingMode; label: string; hint: string }> = [
    { id: 'random', label: 'Random Shuffle', hint: 'Fair blind draw on launch' },
    { id: 'join_order', label: 'Join Order', hint: '1st in = Top Seed #1' },
]

export default function TournamentHub() {
    const navigate = useNavigate()
    const [searchParams] = useSearchParams()
    const urlCode = searchParams.get('code')

    const [mode, setMode] = useState<'host' | 'join'>(() => (urlCode ? 'join' : 'host'))
    const [loading, setLoading] = useState(false)
    const [error, setError] = useState('')
    const [savedCup, setSavedCup] = useState(() => loadActiveTournament())

    const initialProf = loadLocalProfile()
    const [displayName, setDisplayName] = useState(initialProf.displayName)
    const [joinCode, setJoinCode] = useState(() => (urlCode ? formatRoomCode(urlCode) : ''))

    const [hostForm, setHostForm] = useState({
        title: 'Evening Tavern Cup',
        topic: TRIVIA_TOPICS[0] as string,
        difficulty: 'medium' as (typeof DIFFICULTIES)[number],
        questionCount: 10 as (typeof QUESTION_COUNTS)[number],
        timePerQuestion: 15 as (typeof TIME_OPTIONS)[number],
        maxPlayers: 4 as 4 | 8,
        seedingMode: 'random' as TournamentSeedingMode,
        tableTheme: (initialProf.tableTheme as TableThemeId) || 'mahogany',
    })

    useEffect(() => {
        void import('./TournamentBracket')
    }, [])

    useEffect(() => {
        if (urlCode) {
            setMode('join')
            setJoinCode(formatRoomCode(urlCode))
        }
    }, [urlCode])

    const syncPlayerCosmetics = (playerId: string, playerSecret: string | undefined, cleanName: string, theme: string) => {
        savePersistentIdentity(playerId, playerSecret)
        void supabase.rpc('update_player_profile', {
            p_player_id: playerId,
            p_display_name: cleanName,
            p_avatar_id: initialProf.avatarId,
            p_frame_id: initialProf.frameId,
            p_title_id: initialProf.titleId,
            p_table_theme: theme,
            p_player_secret: playerSecret ?? null,
        })
    }

    const handleHostSubmit = async (e: React.FormEvent) => {
        e.preventDefault()
        setError('')

        const cleanName = displayName.trim()
        const cleanTitle = hostForm.title.trim()

        if (cleanName.length < 2 || cleanName.length > 30) {
            setError('Display name must be between 2 and 30 characters')
            return
        }
        if (cleanTitle.length < 2 || cleanTitle.length > 50) {
            setError('Tournament title must be between 2 and 50 characters')
            return
        }

        saveDisplayName(cleanName)
        saveLocalProfile({ displayName: cleanName, tableTheme: hostForm.tableTheme })
        setLoading(true)

        try {
            await withTimeout(ensureAnonSession(), 3000, 'Auth setup timed out').catch(() => {})
            const persistent = getPersistentIdentity()

            const { data, error: rpcErr } = await withTimeout(
                Promise.resolve(
                    supabase.rpc('create_tournament', {
                        p_display_name: cleanName,
                        p_title: cleanTitle,
                        p_topic: hostForm.topic,
                        p_difficulty: hostForm.difficulty,
                        p_question_count: hostForm.questionCount,
                        p_time_per_question: hostForm.timePerQuestion,
                        p_max_players: hostForm.maxPlayers,
                        p_seeding_mode: hostForm.seedingMode,
                        p_player_id: persistent?.playerId ?? null,
                        p_player_secret: persistent?.playerSecret ?? null,
                        p_table_theme: hostForm.tableTheme,
                    })
                ),
                8000,
                'Server request timed out'
            )

            if (rpcErr || !data?.success) {
                throw new Error(rpcErr?.message || data?.error || 'Failed to create tournament')
            }

            syncPlayerCosmetics(data.playerId, data.playerSecret, cleanName, hostForm.tableTheme)
            saveActiveTournament({
                tournamentId: data.tournamentId,
                code: data.code,
                title: cleanTitle,
            })

            playRoomCreated()
            navigate(`/tournament/${data.tournamentId}`)
        } catch (err: any) {
            setError(err?.message || 'Unable to host tournament right now.')
            setLoading(false)
        }
    }

    const handleJoinSubmit = async (e: React.FormEvent) => {
        e.preventDefault()
        setError('')

        const cleanName = displayName.trim()
        const cleanCode = parseRoomCode(joinCode)

        if (cleanName.length < 2 || cleanName.length > 30) {
            setError('Display name must be between 2 and 30 characters')
            return
        }
        if (cleanCode.length !== 6) {
            setError('Please enter a full 6-character tournament code')
            return
        }

        saveDisplayName(cleanName)
        saveLocalProfile({ displayName: cleanName })
        setLoading(true)

        try {
            await withTimeout(ensureAnonSession(), 3000, 'Auth setup timed out').catch(() => {})
            const persistent = getPersistentIdentity()

            const { data, error: rpcErr } = await withTimeout(
                Promise.resolve(
                    supabase.rpc('join_tournament', {
                        p_code: cleanCode,
                        p_display_name: cleanName,
                        p_player_id: persistent?.playerId ?? null,
                        p_player_secret: persistent?.playerSecret ?? null,
                    })
                ),
                8000,
                'Server request timed out'
            )

            if (rpcErr || !data?.success) {
                throw new Error(rpcErr?.message || data?.error || 'Failed to join tournament')
            }

            syncPlayerCosmetics(data.playerId, data.playerSecret, cleanName, initialProf.tableTheme)
            saveActiveTournament({
                tournamentId: data.tournamentId,
                code: data.code,
            })

            playOpponentJoined()
            navigate(`/tournament/${data.tournamentId}`)
        } catch (err: any) {
            setError(err?.message || 'Unable to enter tournament.')
            setLoading(false)
        }
    }

    const cleanJoinLen = parseRoomCode(joinCode).length
    const cleanNameLen = displayName.trim().length

    return (
        <div className="min-h-[100dvh] flex items-center justify-center p-4 py-8">
            <div className="max-w-lg w-full">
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

                {savedCup && (
                    <div className="mb-4 wood-panel p-3.5 border border-gold/50 flex items-center justify-between gap-3 animate-fade-in">
                        <div className="min-w-0">
                            <div className="text-[10px] font-serif uppercase tracking-wider text-gold">
                                Active Cup Session
                            </div>
                            <div className="text-sm font-serif font-bold text-gold-light truncate">
                                {savedCup.title || 'Tournament Bracket'}{' '}
                                {savedCup.code ? `(${formatRoomCode(savedCup.code)})` : ''}
                            </div>
                        </div>
                        <div className="flex items-center gap-2 flex-shrink-0">
                            <button
                                type="button"
                                onClick={() => {
                                    playClick()
                                    navigate(`/tournament/${savedCup.tournamentId}`)
                                }}
                                className="btn-primary py-1.5 px-3 text-xs"
                            >
                                Resume
                            </button>
                            <button
                                type="button"
                                aria-label="Dismiss saved cup"
                                onClick={() => {
                                    playOptionTick()
                                    clearActiveTournament()
                                    setSavedCup(null)
                                }}
                                className="text-xs text-parchment-muted hover:text-gold px-1.5 py-1"
                            >
                                ✕
                            </button>
                        </div>
                    </div>
                )}

                <div className="card-parchment">
                    <div className="flex items-center justify-between gap-3 border-b border-parchment-border pb-4 mb-5">
                        <div>
                            <h1 className="text-2xl sm:text-3xl font-serif font-bold text-parchment-text">
                                🏆 Tournament Cup
                            </h1>
                            <p className="text-xs font-serif text-parchment-muted mt-0.5">
                                Single-elimination brackets with non-repeating trivia scrolls
                            </p>
                        </div>
                    </div>

                    {/* Host / Join Mode Toggle */}
                    <div className="grid grid-cols-2 gap-2 p-1 rounded-xl bg-parchment-dark/60 border border-parchment-border mb-5">
                        <button
                            type="button"
                            onClick={() => {
                                playOptionTick()
                                setError('')
                                setMode('host')
                            }}
                            className={`py-2 px-3 rounded-lg font-serif text-xs sm:text-sm font-bold transition-all ${
                                mode === 'host'
                                    ? 'bg-wood-medium text-gold shadow-sm'
                                    : 'text-parchment-muted hover:text-parchment-text'
                            }`}
                        >
                            Host Bracket
                        </button>
                        <button
                            type="button"
                            onClick={() => {
                                playOptionTick()
                                setError('')
                                setMode('join')
                            }}
                            className={`py-2 px-3 rounded-lg font-serif text-xs sm:text-sm font-bold transition-all ${
                                mode === 'join'
                                    ? 'bg-wood-medium text-gold shadow-sm'
                                    : 'text-parchment-muted hover:text-parchment-text'
                            }`}
                        >
                            Join by Code
                        </button>
                    </div>

                    {mode === 'host' ? (
                        <form onSubmit={handleHostSubmit} className="space-y-4">
                            <div className="grid grid-cols-1 sm:grid-cols-2 gap-3.5">
                                <div>
                                    <label htmlFor="t-host-name" className="block text-xs font-serif font-bold text-parchment-text mb-1.5">
                                        Your Display Name
                                    </label>
                                    <input
                                        id="t-host-name"
                                        type="text"
                                        className="input py-2.5 text-sm"
                                        placeholder="Enter display name"
                                        value={displayName}
                                        onChange={(e) => setDisplayName(e.target.value)}
                                        minLength={2}
                                        maxLength={30}
                                        required
                                    />
                                </div>
                                <div>
                                    <label htmlFor="t-cup-title" className="block text-xs font-serif font-bold text-parchment-text mb-1.5">
                                        Cup Title
                                    </label>
                                    <input
                                        id="t-cup-title"
                                        type="text"
                                        className="input py-2.5 text-sm"
                                        placeholder="Evening Tavern Cup"
                                        value={hostForm.title}
                                        onChange={(e) => setHostForm({ ...hostForm, title: e.target.value })}
                                        minLength={2}
                                        maxLength={50}
                                        required
                                    />
                                </div>
                            </div>

                            {/* Bracket Size (Strict 4 or 8 Power-of-2) */}
                            <div>
                                <label className="block text-xs font-serif font-bold text-parchment-text mb-1.5">
                                    Bracket Size (Exact Players Required)
                                </label>
                                <div className="grid grid-cols-2 gap-2.5">
                                    {BRACKET_SIZES.map((opt) => (
                                        <button
                                            key={opt.size}
                                            type="button"
                                            onClick={() => {
                                                playOptionTick()
                                                setHostForm({ ...hostForm, maxPlayers: opt.size })
                                            }}
                                            className={`p-3 rounded-xl border text-left transition-all ${
                                                hostForm.maxPlayers === opt.size
                                                    ? 'bg-wood-medium text-gold border-gold shadow-sm'
                                                    : 'bg-parchment-dark/40 text-parchment-text border-parchment-border hover:bg-parchment'
                                            }`}
                                        >
                                            <div className="font-serif font-bold text-sm">{opt.size} Players</div>
                                            <div className="text-[11px] opacity-80 font-body mt-0.5">{opt.subtitle}</div>
                                        </button>
                                    ))}
                                </div>
                            </div>

                            {/* Seeding Mode */}
                            <div>
                                <label className="block text-xs font-serif font-bold text-parchment-text mb-1.5">
                                    Seeding Strategy
                                </label>
                                <div className="grid grid-cols-2 gap-2.5">
                                    {SEEDING_OPTIONS.map((opt) => (
                                        <button
                                            key={opt.id}
                                            type="button"
                                            onClick={() => {
                                                playOptionTick()
                                                setHostForm({ ...hostForm, seedingMode: opt.id })
                                            }}
                                            className={`p-2.5 rounded-xl border text-left transition-all ${
                                                hostForm.seedingMode === opt.id
                                                    ? 'bg-wood-medium text-gold border-gold shadow-sm'
                                                    : 'bg-parchment-dark/40 text-parchment-text border-parchment-border hover:bg-parchment'
                                            }`}
                                        >
                                            <div className="font-serif font-bold text-xs">{opt.label}</div>
                                            <div className="text-[11px] opacity-80 font-body">{opt.hint}</div>
                                        </button>
                                    ))}
                                </div>
                            </div>

                            {/* Topic & Difficulty */}
                            <div className="grid grid-cols-1 sm:grid-cols-2 gap-3.5">
                                <div>
                                    <label htmlFor="t-topic" className="block text-xs font-serif font-bold text-parchment-text mb-1.5">
                                        Trivia Topic
                                    </label>
                                    <select
                                        id="t-topic"
                                        className="input py-2.5 text-sm"
                                        value={hostForm.topic}
                                        onChange={(e) => {
                                            playOptionTick()
                                            setHostForm({ ...hostForm, topic: e.target.value })
                                        }}
                                    >
                                        {TRIVIA_TOPICS.map((topic) => (
                                            <option key={topic} value={topic}>
                                                {topic}
                                            </option>
                                        ))}
                                    </select>
                                </div>
                                <div>
                                    <label className="block text-xs font-serif font-bold text-parchment-text mb-1.5">
                                        Difficulty
                                    </label>
                                    <div className="grid grid-cols-3 gap-1.5">
                                        {DIFFICULTIES.map((diff) => (
                                            <button
                                                key={diff}
                                                type="button"
                                                onClick={() => {
                                                    playOptionTick()
                                                    setHostForm({ ...hostForm, difficulty: diff })
                                                }}
                                                className={`py-2.5 px-2 rounded-xl border text-xs font-serif font-bold capitalize transition-all ${
                                                    hostForm.difficulty === diff
                                                        ? 'bg-wood-medium text-gold border-gold shadow-sm'
                                                        : 'bg-parchment-dark/40 text-parchment-text border-parchment-border hover:bg-parchment'
                                                }`}
                                            >
                                                {diff}
                                            </button>
                                        ))}
                                    </div>
                                </div>
                            </div>

                            {/* Questions & Timer */}
                            <div className="grid grid-cols-1 sm:grid-cols-2 gap-3.5">
                                <div>
                                    <label className="block text-xs font-serif font-bold text-parchment-text mb-1.5">
                                        Questions / Match
                                    </label>
                                    <div className="grid grid-cols-3 gap-1.5">
                                        {QUESTION_COUNTS.map((count) => (
                                            <button
                                                key={count}
                                                type="button"
                                                onClick={() => {
                                                    playOptionTick()
                                                    setHostForm({ ...hostForm, questionCount: count })
                                                }}
                                                className={`py-2 px-2 rounded-xl border text-xs font-serif font-bold transition-all ${
                                                    hostForm.questionCount === count
                                                        ? 'bg-wood-medium text-gold border-gold shadow-sm'
                                                        : 'bg-parchment-dark/40 text-parchment-text border-parchment-border hover:bg-parchment'
                                                }`}
                                            >
                                                {count} Qs
                                            </button>
                                        ))}
                                    </div>
                                </div>
                                <div>
                                    <label className="block text-xs font-serif font-bold text-parchment-text mb-1.5">
                                        Timer / Question
                                    </label>
                                    <div className="grid grid-cols-4 gap-1.5">
                                        {TIME_OPTIONS.map((t) => (
                                            <button
                                                key={t}
                                                type="button"
                                                onClick={() => {
                                                    playOptionTick()
                                                    setHostForm({ ...hostForm, timePerQuestion: t })
                                                }}
                                                className={`py-2 px-1.5 rounded-xl border text-xs font-serif font-bold transition-all ${
                                                    hostForm.timePerQuestion === t
                                                        ? 'bg-wood-medium text-gold border-gold shadow-sm'
                                                        : 'bg-parchment-dark/40 text-parchment-text border-parchment-border hover:bg-parchment'
                                                }`}
                                            >
                                                {t}s
                                            </button>
                                        ))}
                                    </div>
                                </div>
                            </div>

                            {/* Table Felt */}
                            <div>
                                <label className="block text-xs font-serif font-bold text-parchment-text mb-1.5">
                                    Tournament Arena Felt
                                </label>
                                <div className="grid grid-cols-2 gap-2">
                                    {TABLE_THEMES.map((theme) => (
                                        <button
                                            key={theme.id}
                                            type="button"
                                            onClick={() => {
                                                playOptionTick()
                                                setHostForm({ ...hostForm, tableTheme: theme.id })
                                            }}
                                            className={`py-2 px-2.5 rounded-xl border text-xs font-serif font-bold flex items-center gap-2 transition-all ${
                                                hostForm.tableTheme === theme.id
                                                    ? 'bg-wood-medium text-gold border-gold shadow-sm'
                                                    : 'bg-parchment-dark/40 text-parchment-text border-parchment-border hover:bg-parchment'
                                            }`}
                                        >
                                            <span
                                                className="w-3.5 h-3.5 rounded-full border flex-shrink-0"
                                                style={{ backgroundColor: theme.swatchColor, borderColor: theme.accentColor }}
                                            />
                                            <span className="truncate">{theme.name}</span>
                                        </button>
                                    ))}
                                </div>
                            </div>

                            {error && (
                                <div className="bg-burgundy/10 border border-burgundy/40 text-burgundy p-3 rounded-xl text-xs font-serif">
                                    {error}
                                </div>
                            )}

                            <button
                                id="create-tournament-btn"
                                type="submit"
                                className="btn-primary w-full"
                                disabled={loading}
                            >
                                {loading ? 'Preparing Tournament Hall...' : 'OPEN TOURNAMENT LOBBY'}
                            </button>
                        </form>
                    ) : (
                        <form onSubmit={handleJoinSubmit} className="space-y-5">
                            <div>
                                <label htmlFor="t-join-name" className="block text-sm font-serif font-bold text-parchment-text mb-2">
                                    Your Display Name
                                </label>
                                <input
                                    id="t-join-name"
                                    type="text"
                                    className="input"
                                    placeholder="Enter display name"
                                    value={displayName}
                                    onChange={(e) => setDisplayName(e.target.value)}
                                    minLength={2}
                                    maxLength={30}
                                    required
                                />
                            </div>

                            <div>
                                <label htmlFor="t-join-code" className="block text-sm font-serif font-bold text-parchment-text mb-2">
                                    Tournament Code
                                </label>
                                <input
                                    id="t-join-code"
                                    type="text"
                                    className="input text-center text-2xl font-serif font-bold tracking-widest uppercase"
                                    placeholder="XXX-XXX"
                                    value={joinCode}
                                    onChange={(e) => setJoinCode(formatRoomCode(e.target.value))}
                                    maxLength={7}
                                    required
                                />
                                <p className="text-xs font-serif text-parchment-muted mt-2 text-center">
                                    Enter the 6-character tournament invite code shared by your host
                                </p>
                            </div>

                            {error && (
                                <div className="bg-burgundy/10 border border-burgundy/40 text-burgundy p-3 rounded-xl text-xs font-serif">
                                    {error}
                                </div>
                            )}

                            <button
                                id="join-tournament-btn"
                                type="submit"
                                className="btn-primary w-full"
                                disabled={loading || cleanJoinLen !== 6 || cleanNameLen < 2}
                            >
                                {loading ? 'Taking Your Seat...' : 'ENTER TOURNAMENT'}
                            </button>
                        </form>
                    )}
                </div>
            </div>
        </div>
    )
}
