import { Link } from 'react-router-dom'
import PlayerBadge from '../components/PlayerBadge'
import { loadLocalProfile } from '../lib/gameLogic'
import { getTitleOption } from '../lib/cosmetics'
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

const preloadTournament = () => {
    void import('./TournamentHub')
}

export default function Home() {
    const profile = loadLocalProfile()
    const title = getTitleOption(profile.titleId)

    return (
        <div className="min-h-[100dvh] flex flex-col justify-center items-center py-6 px-4 sm:p-6 md:p-8">
            <div className="max-w-5xl w-full mx-auto">
                {/* Profile Quick Pill */}
                <div className="flex justify-end mb-4">
                    <Link
                        to="/profile"
                        onClick={() => playClick()}
                        onMouseEnter={preloadProfile}
                        onFocus={preloadProfile}
                        className="inline-flex items-center gap-2.5 px-3 py-1.5 rounded-full bg-wood-dark/90 border border-gold/40 hover:border-gold transition-colors shadow-sm"
                    >
                        <PlayerBadge avatarId={profile.avatarId} frameId={profile.frameId} size="sm" />
                        <div className="text-left leading-tight pr-1">
                            <div className="text-xs font-serif font-bold text-gold-light">
                                {profile.displayName || 'Tavern Guest'}
                            </div>
                            <div className="text-[10px] font-serif text-parchment-muted uppercase tracking-wider">
                                {title.label} • Customize
                            </div>
                        </div>
                    </Link>
                </div>

                {/* Hero Section */}
                <div className="text-center mb-8 sm:mb-10 md:mb-12 animate-fade-in space-y-2.5 sm:space-y-3">
                    <div className="inline-block px-3 py-1 sm:px-4 sm:py-1.5 rounded-full bg-wood-dark border border-gold/40 text-gold text-[10px] sm:text-xs font-serif font-semibold tracking-widest uppercase mb-1 shadow-sm">
                        ⚔️ Tavern Quiz Hall ⚔️
                    </div>
                    <h1 className="text-3xl sm:text-5xl md:text-7xl lg:text-8xl font-serif font-bold tracking-wider text-gold-gradient drop-shadow-md break-words">
                        QUIZZATTACC
                    </h1>
                    <p className="text-base sm:text-xl md:text-2xl font-serif text-parchment-dark max-w-xl mx-auto italic px-2">
                        A Cozy 1v1 Trivia Duel Among Friends
                    </p>
                    <p className="text-xs sm:text-sm md:text-base text-parchment-muted/80 max-w-lg mx-auto font-body px-2">
                        Gather round the table. Test your intellect. Claim the brass trophy.
                    </p>
                </div>

                {/* Action Cards (3 Equal Columns: Host, Join, Tournament) */}
                <div className="grid grid-cols-1 md:grid-cols-3 gap-4 sm:gap-5 mb-8 sm:mb-10">
                    {/* Create Room Card */}
                    <Link
                        to="/create"
                        className="group"
                        onClick={() => playClick()}
                        onMouseEnter={preloadCreate}
                        onFocus={preloadCreate}
                    >
                        <div className="wood-panel hover:border-gold hover:shadow-gold-glow transition-all duration-300 h-full flex flex-col items-center text-center p-5 sm:p-6 md:p-7 relative overflow-hidden">
                            <div className="absolute top-0 right-0 w-24 h-24 bg-gold/5 rounded-full blur-2xl pointer-events-none"></div>
                            <div className="w-12 h-12 sm:w-14 sm:h-14 md:w-16 md:h-16 bg-gradient-to-br from-gold-light to-gold border-2 border-gold-dark rounded-2xl flex items-center justify-center mb-3 sm:mb-4 text-wood-darker group-hover:scale-110 transition-transform shadow-md flex-shrink-0">
                                <svg className="w-6 h-6 sm:w-7 sm:h-7 md:w-8 md:h-8" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                                    <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2.5} d="M12 4v16m8-8H4" />
                                </svg>
                            </div>
                            <h2 className="text-xl sm:text-2xl font-serif font-bold mb-1.5 sm:mb-2 text-gold-light tracking-wide">Host a Table</h2>
                            <p className="text-parchment-muted text-xs sm:text-sm font-body leading-relaxed">
                                Prepare a custom quiz battle and send your room code to an opponent
                            </p>
                        </div>
                    </Link>

                    {/* Join Room Card */}
                    <Link
                        to="/join"
                        className="group"
                        onClick={() => playClick()}
                        onMouseEnter={preloadJoin}
                        onFocus={preloadJoin}
                    >
                        <div className="wood-panel hover:border-gold hover:shadow-gold-glow transition-all duration-300 h-full flex flex-col items-center text-center p-5 sm:p-6 md:p-7 relative overflow-hidden">
                            <div className="absolute top-0 right-0 w-24 h-24 bg-gold/5 rounded-full blur-2xl pointer-events-none"></div>
                            <div className="w-12 h-12 sm:w-14 sm:h-14 md:w-16 md:h-16 bg-gradient-to-br from-wood-light to-wood-medium border-2 border-gold/60 rounded-2xl flex items-center justify-center mb-3 sm:mb-4 text-gold group-hover:scale-110 transition-transform shadow-md flex-shrink-0">
                                <svg className="w-6 h-6 sm:w-7 sm:h-7 md:w-8 md:h-8" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                                    <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2.5} d="M11 16l-4-4m0 0l4-4m-4 4h14m-5 4v1a3 3 0 01-3 3H6a3 3 0 01-3-3V7a3 3 0 013-3h7a3 3 0 013 3v1" />
                                </svg>
                            </div>
                            <h2 className="text-xl sm:text-2xl font-serif font-bold mb-1.5 sm:mb-2 text-gold tracking-wide">Join a Duel</h2>
                            <p className="text-parchment-muted text-xs sm:text-sm font-body leading-relaxed">
                                Enter a 6-character tavern room code to enter an active match
                            </p>
                        </div>
                    </Link>

                    {/* Tournament Bracket Card */}
                    <Link
                        to="/tournament"
                        className="group"
                        onClick={() => playClick()}
                        onMouseEnter={preloadTournament}
                        onFocus={preloadTournament}
                    >
                        <div className="wood-panel hover:border-gold hover:shadow-gold-glow transition-all duration-300 h-full flex flex-col items-center text-center p-5 sm:p-6 md:p-7 relative overflow-hidden">
                            <div className="absolute top-0 right-0 w-24 h-24 bg-burgundy/20 rounded-full blur-2xl pointer-events-none"></div>
                            <div className="w-12 h-12 sm:w-14 sm:h-14 md:w-16 md:h-16 bg-gradient-to-br from-burgundy-light to-burgundy border-2 border-gold/70 rounded-2xl flex items-center justify-center mb-3 sm:mb-4 text-gold-light group-hover:scale-110 transition-transform shadow-md flex-shrink-0">
                                <svg className="w-6 h-6 sm:w-7 sm:h-7 md:w-8 md:h-8" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                                    <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2.2} d="M8 21h8M12 17v4M7 4h10v4a5 5 0 01-10 0V4zM7 6H5a2 2 0 00-2 2v1a3 3 0 003 3h1M17 6h2a2 2 0 012 2v1a3 3 0 01-3 3h-1" />
                                </svg>
                            </div>
                            <h2 className="text-xl sm:text-2xl font-serif font-bold mb-1.5 sm:mb-2 text-gold-light tracking-wide">Tournament</h2>
                            <p className="text-parchment-muted text-xs sm:text-sm font-body leading-relaxed">
                                Host or join a 4 or 8-player elimination cup and climb the bracket
                            </p>
                        </div>
                    </Link>
                </div>

                {/* Footer */}
                <div className="text-center mt-6 sm:mt-8 text-parchment-muted/60 text-[10px] sm:text-xs font-serif">
                    <p>Crafted for Cozy Friends Trivia • Supabase • React • Tailwind CSS</p>
                </div>
            </div>
        </div>
    )
}
