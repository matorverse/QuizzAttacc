import React, { lazy, Suspense, useEffect } from 'react'
import ReactDOM from 'react-dom/client'
import { BrowserRouter, Routes, Route, useLocation } from 'react-router-dom'
import ErrorBoundary from './components/ErrorBoundary'
import AudioControl from './components/AudioControl'
import { setBgmScene } from './lib/audio'
import { hasSupabaseConfig } from './lib/supabase'
import './index.css'

// Lazy loaded page components for optimal bundle splitting
const Home = lazy(() => import('./pages/Home'))
const Profile = lazy(() => import('./pages/Profile'))
const CreateRoom = lazy(() => import('./pages/CreateRoom'))
const JoinRoom = lazy(() => import('./pages/JoinRoom'))
const GameArena = lazy(() => import('./pages/GameArena'))
const Results = lazy(() => import('./pages/Results'))
const TournamentHub = lazy(() => import('./pages/TournamentHub'))
const TournamentBracket = lazy(() => import('./pages/TournamentBracket'))

const PageLoader = () => (
    <div className="min-h-[100dvh] flex items-center justify-center bg-wood-darker">
        <div className="text-center">
            <div className="w-14 h-14 border-4 border-gold border-t-transparent rounded-full animate-spin mx-auto mb-4"></div>
            <p className="font-serif text-parchment-muted tracking-wide animate-pulse">Unrolling scroll...</p>
        </div>
    </div>
)

const AudioSceneRouter = () => {
    const location = useLocation()

    useEffect(() => {
        if (location.pathname.startsWith('/game/')) {
            setBgmScene('duel')
        } else if (location.pathname.startsWith('/results/')) {
            setBgmScene('results')
        } else if (location.pathname.startsWith('/tournament/')) {
            setBgmScene('waiting')
        } else {
            setBgmScene('hall')
        }
    }, [location.pathname])

    return <AudioControl variant="floating" />
}

const ConfigError = () => (
    <div className="min-h-[100dvh] bg-wood-darker text-parchment flex items-center justify-center p-4">
        <div className="card-parchment max-w-lg w-full text-center space-y-6">
            <h1 className="text-3xl font-serif font-bold text-burgundy">Missing Configuration</h1>
            <p className="font-body text-parchment-text">
                The application cannot start because the Supabase environment variables are missing or invalid.
            </p>
            <div className="wood-panel p-4 rounded-xl text-left font-mono text-xs text-gold border border-gold/30 space-y-1">
                <p># Create a .env file or add Vercel Environment Variables:</p>
                <p>VITE_SUPABASE_URL=https://your-project-ref.supabase.co</p>
                <p>VITE_SUPABASE_ANON_KEY=your-anon-publishable-key</p>
            </div>
        </div>
    </div>
)

ReactDOM.createRoot(document.getElementById('root')!).render(
    <React.StrictMode>
        {hasSupabaseConfig ? (
            <ErrorBoundary>
                <BrowserRouter>
                    <AudioSceneRouter />
                    <Suspense fallback={<PageLoader />}>
                        <Routes>
                            <Route path="/" element={<Home />} />
                            <Route path="/profile" element={<Profile />} />
                            <Route path="/create" element={<CreateRoom />} />
                            <Route path="/join" element={<JoinRoom />} />
                            <Route path="/tournament" element={<TournamentHub />} />
                            <Route path="/tournament/:tournamentId" element={<TournamentBracket />} />
                            <Route path="/game/:matchId" element={<GameArena />} />
                            <Route path="/results/:matchId" element={<Results />} />
                        </Routes>
                    </Suspense>
                </BrowserRouter>
            </ErrorBoundary>
        ) : (
            <ConfigError />
        )}
    </React.StrictMode>,
)
