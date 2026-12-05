import { useMemo } from 'react'
import { Link } from 'react-router-dom'
import PlayerBadge from '../components/PlayerBadge'
import { loadLocalProfile, loadWaitingRoom, TRIVIA_TOPICS } from '../lib/gameLogic'
import { getTitleOption, getTableThemeOption } from '../lib/cosmetics'
import { playClick } from '../lib/audio'

const preloadCreate = () => {
    void import('./CreateRoom')
}

const preloadJoin = () => {
    void import('./JoinRoom')
}

const preloadProfile = () => {
    void import('./Profile')
}

export default function Home() {
    const profile = useMemo(() => loadLocalProfile(), [])
    const waitingRoom = useMemo(() => loadWaitingRoom(), [])
    const title = getTitleOption(profile.titleId)
    const activeTheme = getTableThemeOption(profile.tableTheme)

    return (
        <div
            className="min-h-[100dvh] flex flex-col justify-between py-5 pb-20 sm:py-7 sm:pb-16 px-4 sm:px-6 relative overflow-hidden transition-colors duration-300"
            style={{ background: activeTheme.backdropStyle }}
        >
            {/* Subtle overhead tavern lantern glow */}
            <div
                aria-hidden="true"
                className="pointer-events-none absolute -top-24 left-1/2 -translate-x-1/2 w-[38rem] h-[22rem] rounded-full bg-gold/10 blur-3xl"
            />

            {/* Top Header Bar */}
            <header className="relative z-10 max-w-3xl w-full mx-auto flex items-center justify-between gap-3">
                <div className="inline-flex items-center gap-2 px-3 py-1.5 rounded-full bg-wood-dark/85 border border-gold/25 text-[11px] font-serif text-parchment-dark shadow-sm">
                    <span
                        className="w-2.5 h-2.5 rounded-full border flex-shrink-0"
                        style={{ backgroundColor: activeTheme.swatchColor, borderColor: activeTheme.accentColor }}
                    />
                    <span className="truncate">{TRIVIA_TOPICS.length} Realms • 1v1 Tavern</span>
                </div>

                <Link
                    to="/profile"
                    onClick={() => playClick()}
                    onMouseEnter={preloadProfile}
                    onFocus={preloadProfile}
                    className="inline-flex items-center gap-2.5 px-3 py-1.5 rounded-full bg-wood-dark/90 border border-gold/40 hover:border-gold transition-colors shadow-sm max-w-[65%]"
                >
                    <PlayerBadge avatarId={profile.avatarId} frameId={profile.frameId} size="sm" />
                    <div className="text-left leading-tight pr-1 min-w-0">
                        <div className="text-xs font-serif font-bold text-gold-light truncate">
                            {profile.displayName || 'Tavern Guest'}
                        </div>
                        <div className="text-[10px] font-serif text-parchment-muted uppercase tracking-wider truncate">
                            {title.label} • Profile →
                        </div>
                    </div>
                </Link>
            </header>

            {/* Center Tavern Hub */}
            <main className="relative z-10 max-w-3xl w-full mx-auto my-auto py-6 sm:py-8 space-y-6 sm:space-y-7">
                {/* Hero Crest & Single Atmospheric Tagline */}
                <div className="text-center space-y-2.5 animate-fade-in">
                    <div className="inline-flex items-center gap-2 px-3.5 py-1 rounded-full bg-wood-dark/90 border border-gold/40 text-gold text-[10px] sm:text-xs font-serif font-semibold tracking-[0.2em] uppercase shadow-sm">
                        <span>⚔️</span>
                        <span>Tavern Quiz Hall</span>
                        <span>⚔️</span>
                    </div>
                    <h1 className="text-4xl sm:text-6xl md:text-7xl font-serif font-bold tracking-wider text-gold-gradient drop-shadow-md break-words">
                        QUIZZATTACC
                    </h1>
                    <p className="text-sm sm:text-base md:text-lg font-body text-parchment-dark/90 max-w-lg mx-auto px-2 leading-relaxed">
                        Challenge friends in fast-paced trivia duels — faster wits and hotter streaks claim the crown.
                    </p>
                </div>

                {/* Conditional Active Waiting Table Resume Pill */}
                {waitingRoom && (
                    <div className="flex justify-center animate-slide-down">
                        <Link
                            to="/create"
                            onClick={() => playClick()}
                            className="inline-flex items-center gap-2.5 px-4 py-2 rounded-xl bg-wood-dark/95 border border-gold/60 hover:border-gold text-xs font-serif text-gold-light shadow-gold-glow transition-all"
                        >
                            <span className="w-2 h-2 rounded-full bg-gold animate-pulse flex-shrink-0" />
                            <span>
                                Active Table <strong className="tracking-widest text-gold">{waitingRoom.roomCode}</strong> ({waitingRoom.topic})
                            </span>
                            <span className="text-parchment-muted">• Resume →</span>
                        </Link>
                    </div>
                )}

                {/* Primary Host & Join Action Cards */}
                <div className="grid grid-cols-1 sm:grid-cols-2 gap-4 sm:gap-5">
                    {/* Host a Table (Mode Cue 3B) */}
                    <Link
                        to="/create"
                        className="group"
                        onClick={() => playClick()}
                        onMouseEnter={preloadCreate}
                        onFocus={preloadCreate}
                    >
                        <div className={`wood-panel border-2 ${activeTheme.panelBorderClass} hover:border-gold hover:shadow-gold-glow hover:-translate-y-0.5 transition-all duration-200 h-full flex flex-col justify-between p-5 sm:p-6 relative overflow-hidden`}>
                            <div className="absolute -top-6 -right-6 w-28 h-28 bg-gold/10 rounded-full blur-2xl pointer-events-none" />
                            <div className="flex items-start gap-4">
                                <div className="w-12 h-12 sm:w-14 sm:h-14 bg-gradient-to-br from-gold-light via-gold to-gold-dark border-2 border-gold-light/70 rounded-2xl flex items-center justify-center text-wood-darker group-hover:scale-105 transition-transform shadow-md flex-shrink-0">
                                    <svg className="w-6 h-6 sm:w-7 sm:h-7" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                                        <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2.2} d="M12 3l2.2 4.5L19 8.2l-3.5 3.4.8 4.8L12 14.1l-4.3 2.3.8-4.8L5 8.2l4.8-.7L12 3z" />
                                        <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2.2} d="M6 20h12" />
                                    </svg>
                                </div>
                                <div className="min-w-0 flex-1 text-left">
                                    <div className="text-[10px] font-serif uppercase tracking-widest text-gold/80 mb-0.5">
                                        Online or Local Duel
                                    </div>
                                    <h2 className="text-xl sm:text-2xl font-serif font-bold text-gold-light tracking-wide">
                                        Host a Table
                                    </h2>
                                    <p className="text-parchment-muted text-xs sm:text-sm font-body leading-relaxed mt-1.5">
                                        Online room code or same-browser local duel across 15 topics and 3 difficulty tiers.
                                    </p>
                                </div>
                            </div>
                            <div className="mt-4 pt-3 border-t border-gold/15 flex items-center justify-between text-xs font-serif font-bold text-gold">
                                <span>Set Rules & Felt</span>
                                <span className="group-hover:translate-x-1 transition-transform">Create Table →</span>
                            </div>
                        </div>
                    </Link>

                    {/* Join a Duel (Clean Card 1B) */}
                    <Link
                        to="/join"
                        className="group"
                        onClick={() => playClick()}
                        onMouseEnter={preloadJoin}
                        onFocus={preloadJoin}
                    >
                        <div className="wood-panel border-2 border-gold/35 hover:border-gold hover:shadow-gold-glow hover:-translate-y-0.5 transition-all duration-200 h-full flex flex-col justify-between p-5 sm:p-6 relative overflow-hidden">
                            <div className="absolute -top-6 -right-6 w-28 h-28 bg-amber-500/5 rounded-full blur-2xl pointer-events-none" />
                            <div className="flex items-start gap-4">
                                <div className="w-12 h-12 sm:w-14 sm:h-14 bg-gradient-to-br from-wood-light to-wood-medium border-2 border-gold/60 rounded-2xl flex items-center justify-center text-gold group-hover:scale-105 transition-transform shadow-md flex-shrink-0">
                                    <svg className="w-6 h-6 sm:w-7 sm:h-7" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                                        <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2.2} d="M15 7a3 3 0 11-6 0 3 3 0 016 0z" />
                                        <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2.2} d="M12 10v11m0-4h3m-3 3h2" />
                                    </svg>
                                </div>
                                <div className="min-w-0 flex-1 text-left">
                                    <div className="text-[10px] font-serif uppercase tracking-widest text-parchment-muted mb-0.5">
                                        Have a Table Code?
                                    </div>
                                    <h2 className="text-xl sm:text-2xl font-serif font-bold text-gold tracking-wide">
                                        Join a Duel
                                    </h2>
                                    <p className="text-parchment-muted text-xs sm:text-sm font-body leading-relaxed mt-1.5">
                                        Enter your rival&apos;s 6-character tavern code to sit down and begin the round.
                                    </p>
                                </div>
                            </div>
                            <div className="mt-4 pt-3 border-t border-gold/15 flex items-center justify-between text-xs font-serif font-bold text-parchment-dark group-hover:text-gold transition-colors">
                                <span>Live Sync &amp; Speed Bonus</span>
                                <span className="group-hover:translate-x-1 transition-transform">Enter Code →</span>
                            </div>
                        </div>
                    </Link>
                </div>

                {/* Non-Interactive 15-Topic Showcase (2A Display-Only) */}
                <section
                    aria-label="Available trivia topics"
                    className="bg-wood-dark/75 border border-gold/25 rounded-2xl p-4 sm:p-5 shadow-lg animate-slide-up"
                >
                    <div className="flex flex-wrap items-center justify-between gap-2 mb-3">
                        <span className="text-xs font-serif font-bold text-gold uppercase tracking-widest">
                            📜 Available Realms ({TRIVIA_TOPICS.length})
                        </span>
                        <span className="text-[10px] sm:text-[11px] font-serif text-parchment-muted tracking-wider uppercase">
                            Easy • Medium • Hard
                        </span>
                    </div>

                    <div className="flex flex-wrap gap-1.5 sm:gap-2">
                        {TRIVIA_TOPICS.map((topic) => (
                            <span
                                key={topic}
                                className="px-2.5 py-1 rounded-lg bg-wood-medium/75 border border-gold/25 text-[11px] sm:text-xs font-serif text-parchment-dark"
                            >
                                {topic}
                            </span>
                        ))}
                    </div>

                    <p className="mt-3 pt-2.5 border-t border-gold/15 text-[11px] font-body text-parchment-muted flex flex-wrap items-center justify-between gap-2">
                        <span>⚡ Up to +50 speed bonus per scroll</span>
                        <span>🪙 Up to 1.3× combo streak multiplier</span>
                    </p>
                </section>
            </main>

            <div aria-hidden="true" className="h-2" />
        </div>
    )
}
