import { useState, useEffect } from 'react'
import { useNavigate } from 'react-router-dom'
import { supabase, ensureAnonSession, PlayerProfilePayload, RecentMatchRecord } from '../lib/supabase'
import {
    getPersistentIdentity,
    savePersistentIdentity,
    loadLocalProfile,
    saveLocalProfile,
} from '../lib/gameLogic'
import {
    AVATAR_CRESTS,
    FRAME_STYLES,
    TAVERN_TITLES,
    TABLE_THEMES,
    AvatarId,
    FrameId,
    TitleId,
    TableThemeId,
    PlayerStatsSummary,
    getTableThemeOption,
    evaluateCareerTrophies,
    normalizeAvatarId,
} from '../lib/cosmetics'
import PlayerBadge from '../components/PlayerBadge'
import { playClick, playOptionTick, playEquip, playSaveChime } from '../lib/audio'

const EMPTY_STATS: PlayerStatsSummary = {
    matchesPlayed: 0,
    wins: 0,
    losses: 0,
    ties: 0,
    totalPoints: 0,
    totalCorrect: 0,
    totalAnswered: 0,
    bestStreak: 0,
    fastestWinAvgMs: null,
    topicStats: {},
}

export default function Profile() {
    const navigate = useNavigate()
    const [loading, setLoading] = useState(true)
    const [saving, setSaving] = useState(false)
    const [saveStatus, setSaveStatus] = useState<{ type: 'ok' | 'err'; msg: string } | null>(null)
    const [offlineMode, setOfflineMode] = useState(false)

    const [playerId, setPlayerId] = useState<string | null>(null)
    const [playerSecret, setPlayerSecret] = useState<string | undefined>(undefined)

    const [displayName, setDisplayName] = useState('')
    const [avatarId, setAvatarId] = useState<AvatarId>('swords')
    const [frameId, setFrameId] = useState<FrameId>('brass')
    const [titleId, setTitleId] = useState<TitleId>('tavern_guest')
    const [tableTheme, setTableTheme] = useState<TableThemeId>('mahogany')

    const [stats, setStats] = useState<PlayerStatsSummary>(EMPTY_STATS)
    const [recentMatches, setRecentMatches] = useState<RecentMatchRecord[]>([])
    const [activeTab, setActiveTab] = useState<'crests' | 'frames' | 'titles' | 'felts'>('crests')

    useEffect(() => {
        let cancelled = false

        const hydrateFromLocal = () => {
            const local = loadLocalProfile()
            setDisplayName(local.displayName || 'Tavern Guest')
            setAvatarId(normalizeAvatarId(local.avatarId))
            setFrameId((local.frameId as FrameId) || 'brass')
            setTitleId((local.titleId as TitleId) || 'tavern_guest')
            setTableTheme((local.tableTheme as TableThemeId) || 'mahogany')
        }

        const loadProfile = async () => {
            hydrateFromLocal()

            if (typeof navigator !== 'undefined' && navigator.onLine === false) {
                setOfflineMode(true)
                setLoading(false)
                return
            }

            try {
                await Promise.race([
                    ensureAnonSession(),
                    new Promise((resolve) => setTimeout(resolve, 3000)),
                ])

                const identity = getPersistentIdentity()
                const local = loadLocalProfile()

                const { data, error } = await supabase.rpc('ensure_and_get_player_profile', {
                    p_display_name: local.displayName || null,
                    p_player_id: identity?.playerId ?? null,
                    p_player_secret: identity?.playerSecret ?? null,
                })

                if (cancelled) return

                const payload = data as PlayerProfilePayload | null
                if (error || !payload?.success || !payload.profile) {
                    setOfflineMode(true)
                    return
                }

                if (payload.playerId) {
                    setPlayerId(payload.playerId)
                    setPlayerSecret(payload.playerSecret)
                    savePersistentIdentity(payload.playerId, payload.playerSecret)
                }

                const p = payload.profile
                setDisplayName(p.displayName)
                setAvatarId(normalizeAvatarId(p.avatarId))
                setFrameId(p.frameId as FrameId)
                setTitleId(p.titleId as TitleId)
                setTableTheme(p.tableTheme as TableThemeId)

                saveLocalProfile({
                    displayName: p.displayName,
                    avatarId: p.avatarId,
                    frameId: p.frameId,
                    titleId: p.titleId,
                    tableTheme: p.tableTheme,
                })

                if (payload.stats) setStats(payload.stats)
                if (payload.recentMatches) setRecentMatches(payload.recentMatches)
            } catch {
                if (!cancelled) setOfflineMode(true)
            } finally {
                if (!cancelled) setLoading(false)
            }
        }

        void loadProfile()
        return () => {
            cancelled = true
        }
    }, [])

    const handleSave = async (e: React.FormEvent) => {
        e.preventDefault()
        setSaveStatus(null)

        const cleanName = displayName.trim()
        if (cleanName.length < 2 || cleanName.length > 30) {
            setSaveStatus({ type: 'err', msg: 'Display name must be between 2 and 30 characters.' })
            return
        }

        setSaving(true)
        saveLocalProfile({
            displayName: cleanName,
            avatarId,
            frameId,
            titleId,
            tableTheme,
        })

        if (offlineMode || !playerId) {
            setSaving(false)
            playSaveChime()
            setSaveStatus({ type: 'ok', msg: 'Saved to local tavern ledger.' })
            return
        }

        try {
            const { data, error } = await supabase.rpc('update_player_profile', {
                p_player_id: playerId,
                p_display_name: cleanName,
                p_avatar_id: avatarId,
                p_frame_id: frameId,
                p_title_id: titleId,
                p_table_theme: tableTheme,
                p_player_secret: playerSecret ?? null,
            })

            if (error || !data?.success) {
                setSaveStatus({
                    type: 'err',
                    msg: data?.error || error?.message || 'Could not sync profile with server.',
                })
                return
            }

            setDisplayName(cleanName)
            playSaveChime()
            setSaveStatus({ type: 'ok', msg: 'Tavern profile saved!' })
        } catch {
            setSaveStatus({ type: 'err', msg: 'Network error — saved locally.' })
        } finally {
            setSaving(false)
        }
    }

    const previewTheme = getTableThemeOption(tableTheme)
    const trophies = evaluateCareerTrophies(stats)
    const winRate = stats.matchesPlayed > 0 ? Math.round((stats.wins / stats.matchesPlayed) * 100) : 0
    const accuracy = stats.totalAnswered > 0 ? Math.round((stats.totalCorrect / stats.totalAnswered) * 100) : 0

    let bestTopic: { topic: string; rate: number } | null = null
    for (const [topic, entry] of Object.entries(stats.topicStats || {})) {
        if (entry.answered >= 3) {
            const rate = Math.round((entry.correct / entry.answered) * 100)
            if (!bestTopic || rate > bestTopic.rate) {
                bestTopic = { topic, rate }
            }
        }
    }

    if (loading) {
        return (
            <div className="min-h-[100dvh] flex items-center justify-center p-4">
                <div className="text-center">
                    <div className="w-14 h-14 border-4 border-gold border-t-transparent rounded-full animate-spin mx-auto mb-4"></div>
                    <p className="font-serif text-parchment-muted">Opening tavern dossier...</p>
                </div>
            </div>
        )
    }

    return (
        <div
            className="min-h-[100dvh] p-4 sm:p-6 md:p-8 transition-colors duration-300"
            style={{ background: previewTheme.backdropStyle }}
        >
            <div className="max-w-5xl mx-auto space-y-6">
                <div className="flex items-center justify-between gap-3">
                    <button
                        type="button"
                        onClick={() => {
                            playClick()
                            navigate('/')
                        }}
                        className="text-parchment-muted hover:text-gold transition-colors flex items-center gap-2 font-serif text-sm"
                    >
                        ← Back to Hall
                    </button>
                    {offlineMode && (
                        <span className="px-3 py-1 rounded-full bg-wood-dark border border-gold/30 text-[11px] font-serif text-amber-200">
                            🪵 Local Profile Mode
                        </span>
                    )}
                </div>

                {/* Live Battle Preview Card */}
                <div className={`wood-panel border-2 ${previewTheme.panelBorderClass} flex flex-col sm:flex-row items-center justify-between gap-6`}>
                    <div className="flex flex-col sm:flex-row items-center gap-4 text-center sm:text-left">
                        <PlayerBadge
                            avatarId={avatarId}
                            frameId={frameId}
                            titleId={titleId}
                            size="xl"
                            showTitle
                        />
                        <div>
                            <div className="text-[11px] font-serif uppercase tracking-widest text-parchment-muted mb-1">
                                Live Duel Identity Preview
                            </div>
                            <h1 className="text-2xl sm:text-3xl font-serif font-bold text-gold-gradient break-words">
                                {displayName.trim() || 'Tavern Guest'}
                            </h1>
                            <p className="text-xs font-body text-parchment-muted mt-1">
                                Host Table Felt: <span className="text-parchment font-semibold">{previewTheme.name}</span>
                            </p>
                        </div>
                    </div>

                    <div className="flex gap-2">
                        <button
                            type="button"
                            onClick={() => {
                                playClick()
                                navigate('/create')
                            }}
                            className="btn-primary text-xs sm:text-sm py-2.5 px-4"
                        >
                            ⚔️ Host Duel
                        </button>
                    </div>
                </div>

                <div className="grid grid-cols-1 lg:grid-cols-12 gap-6">
                    {/* Left: Customization Form */}
                    <form onSubmit={handleSave} className="lg:col-span-7 card-parchment space-y-5">
                        <h2 className="text-2xl font-serif font-bold text-parchment-text border-b border-parchment-border pb-3">
                            Customize Your Dossier
                        </h2>

                        <div>
                            <label htmlFor="profile-display-name" className="block text-sm font-serif font-bold text-parchment-text mb-2">
                                Display Name
                            </label>
                            <input
                                id="profile-display-name"
                                type="text"
                                className="input"
                                value={displayName}
                                onChange={(e) => setDisplayName(e.target.value)}
                                minLength={2}
                                maxLength={30}
                                required
                            />
                        </div>

                        {/* Wardrobe Tabs */}
                        <div className="grid grid-cols-4 gap-1.5 bg-parchment-dark/70 p-1 rounded-xl border border-parchment-border">
                            {(
                                [
                                    { id: 'crests', label: 'Crest' },
                                    { id: 'frames', label: 'Frame' },
                                    { id: 'titles', label: 'Title' },
                                    { id: 'felts', label: 'Felt' },
                                ] as const
                            ).map((tab) => (
                                <button
                                    key={tab.id}
                                    type="button"
                                    onClick={() => {
                                        playOptionTick()
                                        setActiveTab(tab.id)
                                    }}
                                    className={`py-2 px-2 rounded-lg text-xs font-serif font-bold transition-all ${
                                        activeTab === tab.id
                                            ? 'bg-wood-medium text-gold shadow-sm'
                                            : 'text-parchment-text hover:bg-parchment'
                                    }`}
                                >
                                    {tab.label}
                                </button>
                            ))}
                        </div>

                        {activeTab === 'crests' && (
                            <div className="grid grid-cols-2 sm:grid-cols-5 gap-2.5">
                                {AVATAR_CRESTS.map((crest) => {
                                    const active = avatarId === crest.id
                                    return (
                                        <button
                                            key={crest.id}
                                            type="button"
                                            onClick={() => {
                                                playEquip()
                                                setAvatarId(crest.id)
                                            }}
                                            className={`p-3 rounded-xl border-2 flex flex-col items-center gap-2 text-center transition-all ${
                                                active
                                                    ? 'bg-wood-dark text-gold-light border-gold shadow-md'
                                                    : 'bg-parchment-dark/40 text-parchment-text border-parchment-border hover:bg-parchment'
                                            }`}
                                        >
                                            <PlayerBadge avatarId={crest.id} frameId={frameId} size="sm" />
                                            <span className="text-[11px] font-serif font-bold leading-tight">{crest.name}</span>
                                        </button>
                                    )
                                })}
                            </div>
                        )}

                        {activeTab === 'frames' && (
                            <div className="grid grid-cols-2 sm:grid-cols-3 gap-2.5">
                                {FRAME_STYLES.map((frame) => {
                                    const active = frameId === frame.id
                                    return (
                                        <button
                                            key={frame.id}
                                            type="button"
                                            onClick={() => {
                                                playEquip()
                                                setFrameId(frame.id)
                                            }}
                                            className={`p-3 rounded-xl border-2 flex items-center gap-3 text-left transition-all ${
                                                active
                                                    ? 'bg-wood-dark text-gold-light border-gold shadow-md'
                                                    : 'bg-parchment-dark/40 text-parchment-text border-parchment-border hover:bg-parchment'
                                            }`}
                                        >
                                            <PlayerBadge avatarId={avatarId} frameId={frame.id} size="sm" />
                                            <span className="text-xs font-serif font-bold">{frame.name}</span>
                                        </button>
                                    )
                                })}
                            </div>
                        )}

                        {activeTab === 'titles' && (
                            <div className="grid grid-cols-1 sm:grid-cols-2 gap-2.5">
                                {TAVERN_TITLES.map((title) => {
                                    const active = titleId === title.id
                                    return (
                                        <button
                                            key={title.id}
                                            type="button"
                                            onClick={() => {
                                                playEquip()
                                                setTitleId(title.id)
                                            }}
                                            className={`p-3 rounded-xl border-2 text-left transition-all ${
                                                active
                                                    ? 'bg-wood-dark text-gold-light border-gold shadow-md'
                                                    : 'bg-parchment-dark/40 text-parchment-text border-parchment-border hover:bg-parchment'
                                            }`}
                                        >
                                            <div className="text-xs font-serif font-bold">{title.label}</div>
                                            <div className={`text-[11px] font-body ${active ? 'text-parchment-dark' : 'text-parchment-muted'}`}>
                                                {title.flavor}
                                            </div>
                                        </button>
                                    )
                                })}
                            </div>
                        )}

                        {activeTab === 'felts' && (
                            <div className="space-y-3">
                                <p className="text-xs font-body text-parchment-muted">
                                    When you host a duel, your chosen Table Felt sets the arena atmosphere for both challengers.
                                </p>
                                <div className="grid grid-cols-1 sm:grid-cols-2 gap-2.5">
                                    {TABLE_THEMES.map((theme) => {
                                        const active = tableTheme === theme.id
                                        return (
                                            <button
                                                key={theme.id}
                                                type="button"
                                                onClick={() => {
                                                    playEquip()
                                                    setTableTheme(theme.id)
                                                }}
                                                className={`p-3 rounded-xl border-2 flex items-center gap-3 text-left transition-all ${
                                                    active
                                                        ? 'bg-wood-dark text-gold-light border-gold shadow-md'
                                                        : 'bg-parchment-dark/40 text-parchment-text border-parchment-border hover:bg-parchment'
                                                }`}
                                            >
                                                <span
                                                    className="w-8 h-8 rounded-lg border-2 flex-shrink-0"
                                                    style={{ backgroundColor: theme.swatchColor, borderColor: theme.accentColor }}
                                                />
                                                <div className="min-w-0">
                                                    <div className="text-xs font-serif font-bold truncate">{theme.name}</div>
                                                    <div className={`text-[11px] font-body truncate ${active ? 'text-parchment-dark' : 'text-parchment-muted'}`}>
                                                        {theme.description}
                                                    </div>
                                                </div>
                                            </button>
                                        )
                                    })}
                                </div>
                            </div>
                        )}

                        {saveStatus && (
                            <div
                                className={`p-3 rounded-xl border text-xs font-serif ${
                                    saveStatus.type === 'ok'
                                        ? 'bg-forest/15 border-forest text-forest'
                                        : 'bg-burgundy/10 border-burgundy/40 text-burgundy'
                                }`}
                            >
                                {saveStatus.msg}
                            </div>
                        )}

                        <button id="save-profile-btn" type="submit" disabled={saving} className="btn-primary w-full">
                            {saving ? 'Sealing Dossier...' : '💾 Save Tavern Profile'}
                        </button>
                    </form>

                    {/* Right: Stats & Trophies */}
                    <div className="lg:col-span-5 space-y-6">
                        <div className="wood-panel">
                            <h2 className="text-lg font-serif font-bold text-gold uppercase tracking-wider border-b border-gold/20 pb-2 mb-4">
                                📊 Career Ledger
                            </h2>
                            <div className="grid grid-cols-2 gap-3 text-center">
                                <div className="bg-wood-darker/80 p-3 rounded-xl border border-gold/20">
                                    <div className="text-2xl font-serif font-bold text-gold-light">
                                        {stats.wins}-{stats.losses}{stats.ties > 0 ? `-${stats.ties}` : ''}
                                    </div>
                                    <div className="text-[11px] font-serif text-parchment-muted uppercase">Record ({winRate}%)</div>
                                </div>
                                <div className="bg-wood-darker/80 p-3 rounded-xl border border-gold/20">
                                    <div className="text-2xl font-serif font-bold text-gold">{accuracy}%</div>
                                    <div className="text-[11px] font-serif text-parchment-muted uppercase">Accuracy</div>
                                </div>
                                <div className="bg-wood-darker/80 p-3 rounded-xl border border-gold/20">
                                    <div className="text-2xl font-serif font-bold text-gold-light">
                                        {stats.fastestWinAvgMs ? `${(stats.fastestWinAvgMs / 1000).toFixed(1)}s` : '—'}
                                    </div>
                                    <div className="text-[11px] font-serif text-parchment-muted uppercase">Fastest Win Avg</div>
                                </div>
                                <div className="bg-wood-darker/80 p-3 rounded-xl border border-gold/20">
                                    <div className="text-2xl font-serif font-bold text-gold">{stats.bestStreak}</div>
                                    <div className="text-[11px] font-serif text-parchment-muted uppercase">Best Streak</div>
                                </div>
                            </div>
                            {bestTopic && (
                                <div className="mt-3 text-center text-xs font-serif text-parchment-dark bg-wood-medium/50 py-2 px-3 rounded-lg border border-gold/20">
                                    ⭐ Strongest Lore: <span className="text-gold-light font-bold">{bestTopic.topic}</span> ({bestTopic.rate}%)
                                </div>
                            )}
                        </div>

                        <div className="card-parchment p-5">
                            <h3 className="text-base font-serif font-bold text-parchment-text uppercase tracking-wider border-b border-parchment-border pb-2 mb-3">
                                🏅 Tavern Milestones
                            </h3>
                            <div className="space-y-2">
                                {trophies.map((t) => (
                                    <div
                                        key={t.id}
                                        className={`flex items-center gap-3 p-2.5 rounded-xl border ${
                                            t.earned
                                                ? 'bg-forest/10 border-forest/40 text-parchment-text'
                                                : 'bg-parchment-dark/40 border-parchment-border text-parchment-muted opacity-65'
                                        }`}
                                    >
                                        <span className="text-xl flex-shrink-0">{t.earned ? t.icon : '🔒'}</span>
                                        <div className="min-w-0 flex-1">
                                            <div className="text-xs font-serif font-bold">{t.name}</div>
                                            <div className="text-[11px] font-body">{t.description}</div>
                                        </div>
                                        {t.earned && <span className="text-[10px] font-serif font-bold text-forest uppercase">Earned</span>}
                                    </div>
                                ))}
                            </div>
                        </div>
                    </div>
                </div>

                {/* Recent Match History */}
                {recentMatches.length > 0 && (
                    <div className="wood-panel">
                        <h3 className="text-base font-serif font-bold text-gold uppercase tracking-wider border-b border-gold/20 pb-2 mb-4">
                            📜 Recent Tavern Duels
                        </h3>
                        <div className="space-y-2">
                            {recentMatches.map((m) => (
                                <button
                                    key={m.matchId}
                                    type="button"
                                    onClick={() => navigate(`/results/${m.matchId}`)}
                                    className="w-full text-left flex items-center justify-between gap-3 p-3 rounded-xl bg-wood-darker/75 hover:bg-wood-medium/60 border border-gold/20 transition-colors"
                                >
                                    <div className="flex items-center gap-3 min-w-0">
                                        <PlayerBadge avatarId={m.opponentAvatarId} frameId={m.opponentFrameId} size="sm" />
                                        <div className="min-w-0">
                                            <div className="text-sm font-serif font-bold text-parchment truncate">
                                                vs {m.opponentName}
                                            </div>
                                            <div className="text-[11px] font-body text-parchment-muted">
                                                {m.topic} • {m.difficulty} • {Number(m.myAccuracy).toFixed(0)}% acc
                                            </div>
                                        </div>
                                    </div>

                                    <div className="text-right flex-shrink-0">
                                        <div
                                            className={`text-xs font-serif font-bold uppercase ${
                                                m.result === 'win'
                                                    ? 'text-emerald-400'
                                                    : m.result === 'loss'
                                                    ? 'text-rose-400'
                                                    : 'text-gold-light'
                                            }`}
                                        >
                                            {m.result === 'win' ? 'Victory' : m.result === 'loss' ? 'Defeat' : 'Tie'}
                                        </div>
                                        <div className="text-xs font-serif text-parchment-muted tabular-nums">
                                            {m.myScore.toLocaleString()} – {m.oppScore.toLocaleString()}
                                        </div>
                                    </div>
                                </button>
                            ))}
                        </div>
                    </div>
                )}
            </div>
        </div>
    )
}
