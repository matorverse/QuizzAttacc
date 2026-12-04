import { memo } from 'react'
import { AvatarId, FrameId, getFrameOption, getTitleOption, normalizeAvatarId } from '../lib/cosmetics'

interface PlayerBadgeProps {
    avatarId?: string | null
    frameId?: string | null
    titleId?: string | null
    size?: 'pin' | 'sm' | 'md' | 'lg' | 'xl'
    showTitle?: boolean
    className?: string
}

function CrestGlyph({ avatarId, className }: { avatarId: AvatarId; className: string }) {
    const props = {
        className,
        viewBox: '0 0 24 24',
        fill: 'none',
        stroke: 'currentColor',
        strokeWidth: 2,
        strokeLinecap: 'round' as const,
        strokeLinejoin: 'round' as const,
        'aria-hidden': true,
    }

    switch (avatarId) {
        case 'owl':
            return (
                <svg {...props}>
                    <path d="M5 9c0-3.5 3-5 7-5s7 1.5 7 5v5a7 7 0 0 1-14 0V9z" />
                    <circle cx="9.5" cy="10" r="1.5" />
                    <circle cx="14.5" cy="10" r="1.5" />
                    <path d="M12 12l-1 2h2l-1-2z" />
                    <path d="M6 5l2 2M18 5l-2 2" />
                </svg>
            )
        case 'quill':
            return (
                <svg {...props}>
                    <path d="M20 4c-5 0-11 4-13 11l-2 5 5-2c7-2 11-8 10-14z" />
                    <path d="M14 10l-7 7" />
                    <path d="M9 17h5" />
                </svg>
            )
        case 'chalice':
            return (
                <svg {...props}>
                    <path d="M6 4h12v4a6 6 0 0 1-12 0V4z" />
                    <path d="M12 14v5" />
                    <path d="M8 20h8" />
                    <path d="M6 6H4a2 2 0 0 0 2 2M18 6h2a2 2 0 0 1-2 2" />
                </svg>
            )
        case 'crown':
            return (
                <svg {...props}>
                    <path d="M3 17l2-9 5 4 2-6 2 6 5-4 2 9H3z" />
                    <path d="M5 20h14" />
                </svg>
            )
        case 'shield':
            return (
                <svg {...props}>
                    <path d="M12 3l7 3v6c0 4.5-3 7.8-7 9-4-1.2-7-4.5-7-9V6l7-3z" />
                    <path d="M12 7v10M8.5 11.5h7" />
                </svg>
            )
        case 'torch':
            return (
                <svg {...props}>
                    <path d="M12 3c2 2 3 3.5 3 5.2a3 3 0 1 1-6 0C9 6.5 10 5 12 3z" />
                    <path d="M9 12h6l-1.5 9h-3L9 12z" />
                </svg>
            )
        case 'compass':
            return (
                <svg {...props}>
                    <circle cx="12" cy="12" r="9" />
                    <polygon points="15.5 8.5 13.5 13.5 8.5 15.5 10.5 10.5 15.5 8.5" />
                </svg>
            )
        case 'dragon':
            return (
                <svg {...props}>
                    <path d="M5 17c1-5 4-9 9-10l3-3 1 4 3 1-3 3c0 4-3 7-7 8H5z" />
                    <circle cx="14.5" cy="9.5" r="0.8" fill="currentColor" />
                    <path d="M8 14c1.5-1 3-1 4.5 0" />
                </svg>
            )
        case 'rook':
            return (
                <svg {...props}>
                    <path d="M7 4h2v2h2V4h2v2h2V4h2v4l-2 2v7l2 3H7l2-3v-7L7 8V4z" />
                </svg>
            )
        case 'swords':
        default:
            return (
                <svg {...props}>
                    <path d="M5 19L19 5M15 5h4v4M19 19L5 5M9 5H5v4" />
                    <path d="M7 14l3 3M17 14l-3 3" />
                </svg>
            )
    }
}

const SIZE_CLASSES: Record<NonNullable<PlayerBadgeProps['size']>, { box: string; icon: string; border: string }> = {
    pin: { box: 'w-4 h-4', icon: 'w-2.5 h-2.5', border: 'border' },
    sm: { box: 'w-8 h-8', icon: 'w-4 h-4', border: 'border-2' },
    md: { box: 'w-10 h-10 sm:w-12 sm:h-12', icon: 'w-5 h-5 sm:w-6 sm:h-6', border: 'border-2' },
    lg: { box: 'w-16 h-16', icon: 'w-8 h-8', border: 'border-2' },
    xl: { box: 'w-20 h-20', icon: 'w-10 h-10', border: 'border-[3px]' },
}

function PlayerBadge({
    avatarId,
    frameId,
    titleId,
    size = 'md',
    showTitle = false,
    className = '',
}: PlayerBadgeProps) {
    const crest = normalizeAvatarId(avatarId)
    const frame = getFrameOption(frameId as FrameId)
    const dims = SIZE_CLASSES[size]

    return (
        <div className={`inline-flex flex-col items-center ${className}`}>
            <div
                className={`${dims.box} ${dims.border} ${frame.ringClass} ${frame.bgClass} rounded-full flex items-center justify-center flex-shrink-0 shadow-md`}
            >
                <CrestGlyph avatarId={crest} className={`${dims.icon} ${frame.iconClass}`} />
            </div>
            {showTitle && titleId && (
                <span className="mt-1 px-2 py-0.5 rounded-full bg-wood-darker/85 border border-gold/30 text-[10px] font-serif text-gold-light tracking-wider uppercase whitespace-nowrap">
                    {getTitleOption(titleId).label}
                </span>
            )}
        </div>
    )
}

export default memo(PlayerBadge)
