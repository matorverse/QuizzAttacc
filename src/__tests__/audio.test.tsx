import { describe, it, expect, beforeEach, vi } from 'vitest'
import { render, screen, fireEvent } from '@testing-library/react'
import { MemoryRouter } from 'react-router-dom'
import AudioControl from '../components/AudioControl'
import * as audio from '../lib/audio'

describe('audio mixer, SFX safety, and AudioControl UI', () => {
    beforeEach(() => {
        localStorage.clear()
        audio.setBgmMuted(false)
        audio.setSfxMuted(false)
        audio.setBgmVolume(0.35)
        audio.setSfxVolume(0.75)
        audio.setBgmMood('cozy')
    })

    it('persists independent BGM/SFX mutes, volumes, and mood presets cleanly', () => {
        const listener = vi.fn()
        const unsub = audio.subscribeAudioSettings(listener)

        audio.setBgmMood('arcane')
        expect(localStorage.getItem('quizexe_bgm_mood')).toBe('arcane')
        expect(audio.getAudioSettings().mood).toBe('arcane')

        audio.setBgmVolume(1.5)
        expect(audio.getAudioSettings().bgmVolume).toBe(1)

        audio.setBgmVolume(0)
        expect(audio.getAudioSettings().bgmMuted).toBe(true)

        audio.setSfxVolume(0.6)
        expect(audio.getAudioSettings().sfxMuted).toBe(false)
        expect(audio.getAudioSettings().sfxVolume).toBe(0.6)

        audio.toggleAudioMute()
        expect(audio.isAudioMuted()).toBe(true)
        audio.toggleAudioMute()
        expect(audio.isAudioMuted()).toBe(false)

        expect(listener).toHaveBeenCalled()
        unsub()
    })

    it('invokes all action SFX cues safely even without Web Audio API support', () => {
        expect(() => {
            audio.playClick()
            audio.playOptionTick()
            audio.playEquip()
            audio.playSaveChime()
            audio.playCopyCode()
            audio.playRoomCreated()
            audio.playOpponentJoined()
            audio.playVsIntro()
            audio.playCountdownTick(3)
            audio.playDuelStart()
            audio.playScrollTurn()
            audio.playAnswerLock()
            audio.playOpponentLockedIn()
            audio.playCorrect()
            audio.playStreak(3)
            audio.playIncorrect()
            audio.playTimeOut()
            audio.playEmergencyTick(2)
            audio.playVictory()
            audio.playTie()
            audio.playDefeat()
            audio.setBgmScene('duel')
            audio.setBgmUrgent(true)
        }).not.toThrow()
    })

    it('renders AudioControl floating mixer outside arena and header control inside /game/*', () => {
        const { unmount } = render(
            <MemoryRouter initialEntries={['/']}>
                <AudioControl variant="floating" />
            </MemoryRouter>
        )

        fireEvent.click(screen.getByLabelText('Open music and sound mixer'))
        expect(screen.getByRole('dialog', { name: 'Audio Mixer' })).toBeTruthy()

        fireEvent.click(screen.getByText('Minimal Chill'))
        expect(audio.getAudioSettings().mood).toBe('chill')

        unmount()

        const { unmount: unmountHidden } = render(
            <MemoryRouter initialEntries={['/game/some-match-id']}>
                <AudioControl variant="floating" />
            </MemoryRouter>
        )
        expect(screen.queryByLabelText('Open music and sound mixer')).toBeNull()
        unmountHidden()

        render(
            <MemoryRouter initialEntries={['/game/some-match-id']}>
                <AudioControl variant="header" />
            </MemoryRouter>
        )
        expect(screen.getByLabelText('Open music and sound mixer')).toBeTruthy()
    })
})
