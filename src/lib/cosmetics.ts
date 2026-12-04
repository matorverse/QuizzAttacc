// Tavern Cosmetics Catalog: 10 SVG Crests, 6 Metallic Frames, 8 Titles, 4 Table Felts, & Career Trophies

export type AvatarId =
    | 'swords'
    | 'owl'
    | 'quill'
    | 'chalice'
    | 'crown'
    | 'shield'
    | 'torch'
    | 'compass'
    | 'dragon'
    | 'rook'

export type FrameId = 'brass' | 'silver' | 'forest' | 'burgundy' | 'obsidian' | 'royal_gold'

export type TitleId =
    | 'tavern_guest'
    | 'ink_scholar'
    | 'quickdraw'
    | 'brass_duelist'
    | 'grand_maester'
    | 'night_owl'
    | 'shieldbearer'
    | 'dice_rogue'

export type TableThemeId = 'mahogany' | 'forest_felt' | 'midnight_slate' | 'royal_burgundy'

export interface CrestOption {
    id: AvatarId
    name: string
    tagline: string
}

export interface FrameOption {
    id: FrameId
    name: string
    ringClass: string
    bgClass: string
    iconClass: string
}

export interface TitleOption {
    id: TitleId
    label: string
    flavor: string
}

export interface TableThemeOption {
    id: TableThemeId
    name: string
    description: string
    swatchColor: string
    accentColor: string
    backdropStyle: string
    panelBorderClass: string
}

export interface PlayerCosmetics {
    avatarId: AvatarId
    frameId: FrameId
    titleId: TitleId
    tableTheme: TableThemeId
}

export interface PlayerStatsSummary {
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

export const DEFAULT_COSMETICS: PlayerCosmetics = {
    avatarId: 'swords',
    frameId: 'brass',
    titleId: 'tavern_guest',
    tableTheme: 'mahogany',
}

export const AVATAR_CRESTS: CrestOption[] = [
    { id: 'swords', name: 'Crossed Swords', tagline: 'Ready for a swift duel' },
    { id: 'owl', name: 'Scholar Owl', tagline: 'All-seeing trivia wisdom' },
    { id: 'quill', name: 'Ink & Quill', tagline: 'Master of written lore' },
    { id: 'chalice', name: 'Brass Chalice', tagline: 'Toast to worthy rivals' },
    { id: 'crown', name: 'Tavern Crown', tagline: 'Ruler of the trivia table' },
    { id: 'shield', name: 'Oak Shield', tagline: 'Steadfast under pressure' },
    { id: 'torch', name: 'Hearth Torch', tagline: 'Lighting the darkest scroll' },
    { id: 'compass', name: 'Wayfarer Compass', tagline: 'True north in any topic' },
    { id: 'dragon', name: 'Ember Wyrm', tagline: 'Fierce streak igniter' },
    { id: 'rook', name: 'Stone Rook', tagline: 'Unshakable endgame defense' },
]

export const FRAME_STYLES: FrameOption[] = [
    {
        id: 'brass',
        name: 'Warm Brass',
        ringClass: 'border-gold ring-2 ring-gold/30',
        bgClass: 'bg-gradient-to-br from-wood-medium to-wood-darker',
        iconClass: 'text-gold-light',
    },
    {
        id: 'silver',
        name: 'Moonlit Silver',
        ringClass: 'border-slate-300 ring-2 ring-slate-200/30',
        bgClass: 'bg-gradient-to-br from-slate-700 to-slate-900',
        iconClass: 'text-slate-100',
    },
    {
        id: 'forest',
        name: 'Verdant Oak',
        ringClass: 'border-emerald-400 ring-2 ring-emerald-500/30',
        bgClass: 'bg-gradient-to-br from-forest to-emerald-950',
        iconClass: 'text-emerald-200',
    },
    {
        id: 'burgundy',
        name: 'Crimson Wax',
        ringClass: 'border-rose-400 ring-2 ring-burgundy/40',
        bgClass: 'bg-gradient-to-br from-burgundy to-rose-950',
        iconClass: 'text-rose-100',
    },
    {
        id: 'obsidian',
        name: 'Iron Forge',
        ringClass: 'border-amber-500/70 ring-2 ring-stone-500/30',
        bgClass: 'bg-gradient-to-br from-stone-800 to-black',
        iconClass: 'text-amber-300',
    },
    {
        id: 'royal_gold',
        name: 'Gilded Champion',
        ringClass: 'border-gold-light ring-2 ring-gold/60 shadow-gold-glow',
        bgClass: 'bg-gradient-to-br from-amber-500 via-gold to-amber-800',
        iconClass: 'text-wood-darker',
    },
]

export const TAVERN_TITLES: TitleOption[] = [
    { id: 'tavern_guest', label: 'Tavern Guest', flavor: 'Fresh at the mahogany table' },
    { id: 'ink_scholar', label: 'Ink Scholar', flavor: 'Reads every scroll twice' },
    { id: 'quickdraw', label: 'Quickdraw Scribe', flavor: 'Fastest quill in the hall' },
    { id: 'brass_duelist', label: 'Brass Duelist', flavor: 'Lives for head-to-head stakes' },
    { id: 'grand_maester', label: 'Grand Maester', flavor: 'Keeper of arcane trivia' },
    { id: 'night_owl', label: 'Night Owl', flavor: 'Sharp after midnight' },
    { id: 'shieldbearer', label: 'Shieldbearer', flavor: 'Unbroken under timer ticks' },
    { id: 'dice_rogue', label: 'Tavern Rogue', flavor: 'Thrives on bold guesses' },
]

export const TABLE_THEMES: TableThemeOption[] = [
    {
        id: 'mahogany',
        name: 'Classic Mahogany',
        description: 'Warm timber hall with brass candlelight',
        swatchColor: '#1C120B',
        accentColor: '#D4AF37',
        backdropStyle:
            'radial-gradient(circle at 50% 0%, rgba(212, 175, 55, 0.12) 0%, transparent 58%), radial-gradient(circle at 50% 100%, rgba(42, 26, 16, 0.95) 0%, #1C120B 82%)',
        panelBorderClass: 'border-gold/40',
    },
    {
        id: 'forest_felt',
        name: 'Emerald Tavern Felt',
        description: 'Green card-table baize with gold trim',
        swatchColor: '#0E2417',
        accentColor: '#34D399',
        backdropStyle:
            'radial-gradient(circle at 50% 0%, rgba(52, 211, 153, 0.14) 0%, transparent 58%), radial-gradient(circle at 50% 100%, rgba(11, 35, 22, 0.96) 0%, #091910 82%)',
        panelBorderClass: 'border-emerald-400/40',
    },
    {
        id: 'midnight_slate',
        name: 'Midnight Slate',
        description: 'Moonlit stone chamber with silver inlay',
        swatchColor: '#111622',
        accentColor: '#94A3B8',
        backdropStyle:
            'radial-gradient(circle at 50% 0%, rgba(148, 163, 184, 0.14) 0%, transparent 58%), radial-gradient(circle at 50% 100%, rgba(15, 23, 42, 0.96) 0%, #0B0F19 82%)',
        panelBorderClass: 'border-slate-300/35',
    },
    {
        id: 'royal_burgundy',
        name: 'Crimson Velvet',
        description: 'Velvet parlor table with ruby warmth',
        swatchColor: '#240E12',
        accentColor: '#FB7185',
        backdropStyle:
            'radial-gradient(circle at 50% 0%, rgba(244, 63, 94, 0.14) 0%, transparent 58%), radial-gradient(circle at 50% 100%, rgba(56, 16, 23, 0.96) 0%, #19080B 82%)',
        panelBorderClass: 'border-rose-400/40',
    },
]

const FRAME_MAP = new Map(FRAME_STYLES.map((f) => [f.id, f]))
const TITLE_MAP = new Map(TAVERN_TITLES.map((t) => [t.id, t]))
const THEME_MAP = new Map(TABLE_THEMES.map((t) => [t.id, t]))
const AVATAR_SET = new Set<string>(AVATAR_CRESTS.map((a) => a.id))

export function normalizeAvatarId(id?: string | null): AvatarId {
    return id && AVATAR_SET.has(id) ? (id as AvatarId) : 'swords'
}

export function getFrameOption(id?: string | null): FrameOption {
    return (id && FRAME_MAP.get(id as FrameId)) || FRAME_STYLES[0]
}

export function getTitleOption(id?: string | null): TitleOption {
    return (id && TITLE_MAP.get(id as TitleId)) || TAVERN_TITLES[0]
}

export function getTableThemeOption(id?: string | null): TableThemeOption {
    return (id && THEME_MAP.get(id as TableThemeId)) || TABLE_THEMES[0]
}

export interface CareerTrophy {
    id: string
    name: string
    description: string
    icon: string
    earned: boolean
}

export function evaluateCareerTrophies(stats: PlayerStatsSummary): CareerTrophy[] {
    const accuracy = stats.totalAnswered > 0 ? (stats.totalCorrect / stats.totalAnswered) * 100 : 0
    return [
        {
            id: 'first_victory',
            name: 'First Victory',
            description: 'Win your first 1v1 tavern duel',
            icon: '🏆',
            earned: stats.wins >= 1,
        },
        {
            id: 'tavern_regular',
            name: 'Tavern Regular',
            description: 'Complete at least 5 duels',
            icon: '🍺',
            earned: stats.matchesPlayed >= 5,
        },
        {
            id: 'combo_alchemist',
            name: 'Combo Alchemist',
            description: 'Hit a 5-question answer streak',
            icon: '🪙',
            earned: stats.bestStreak >= 5,
        },
        {
            id: 'quickdraw_scribe',
            name: 'Quickdraw Scribe',
            description: 'Win a match averaging under 3.0s per answer',
            icon: '⚡',
            earned: stats.fastestWinAvgMs !== null && stats.fastestWinAvgMs <= 3000,
        },
        {
            id: 'sharp_scholar',
            name: 'Sharp Scholar',
            description: 'Maintain 75%+ lifetime accuracy (min 15 answers)',
            icon: '📜',
            earned: stats.totalAnswered >= 15 && accuracy >= 75,
        },
    ]
}
