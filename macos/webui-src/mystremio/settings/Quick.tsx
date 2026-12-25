import React, { useCallback, useEffect, useState } from 'react';
import { useCore } from 'stremio/core';
import { Button, Toggle } from 'stremio/components';
import truncateLabels from '../truncateLabels';
import { KEYS, NONE, label, normalize, readFavorites } from './languages';
import { Foldout, Option, PanelRow, Section } from './parts';

const PREFS_CHANGED = 'stremio-custom-language-prefs-changed';

const AUTOSKIP = [
    { id: 'intro', label: 'Intros', key: 'stremio-custom-autoskip-intro' },
    { id: 'credits', label: 'Credits', key: 'stremio-custom-autoskip-credits' },
    { id: 'recap', label: 'Recaps', key: 'stremio-custom-autoskip-recap' },
    { id: 'preview', label: 'Previews', key: 'stremio-custom-autoskip-preview' },
];

const helpers = () => (window as any).StremioCustom?.helpers;

const readState = () => {
    const saved = helpers()?.getAutoskipPreferences?.() || {};
    const audio = normalize(localStorage.getItem(KEYS.activeAudio));
    return {
        audioFavorites: readFavorites(KEYS.favAudio, false),
        subsFavorites: readFavorites(KEYS.favSubs, true),
        audio: audio === NONE ? null : audio,
        subs: normalize(localStorage.getItem(KEYS.activeSubs)),
        autoskip: Object.fromEntries(AUTOSKIP.map(({ id, key }) => [
            id, typeof saved[id] === 'boolean' ? saved[id] : localStorage.getItem(key) === 'true',
        ])) as Record<string, boolean>,
    };
};

type PickerProps = { favorites: string[], active: string | null, empty: string, onPick: (code: string) => void };

const LanguagePicker = ({ favorites, active, empty, onPick }: PickerProps) => (
    <div className={'quick-row-dFba9'}>
        {favorites.length === 0 && <span className={'mystremio-hint'}>{empty}</span>}
        {favorites.map((code) => (
            <button
                key={code}
                type={'button'}
                className={code === active ? 'quick-btn-active-D8lyN' : 'quick-btn-LyqKX'}
                aria-pressed={code === active}
                onClick={() => onPick(code)}
            >
                {label(code)}
            </button>
        ))}
    </div>
);

const Quick = ({ profile }: { profile: Profile }) => {
    const core = useCore();
    const [state, setState] = useState(readState);
    const [autoskipOpen, setAutoskipOpen] = useState(false);
    const toggleAutoskipOpen = useCallback(() => setAutoskipOpen((open) => !open), []);

    useEffect(() => {
        const refresh = () => setState(readState());
        document.addEventListener(PREFS_CHANGED, refresh);
        return () => document.removeEventListener(PREFS_CHANGED, refresh);
    }, []);

    const pick = (key: string, active: string | null, setting: string) => (picked: string) => {
        const code = picked === active ? null : picked;
        if (code) localStorage.setItem(key, code);
        else localStorage.removeItem(key);
        core.transport.dispatch({
            action: 'Ctx',
            args: {
                action: 'UpdateSettings',
                args: { ...profile.settings, [setting]: code === NONE ? null : code },
            },
        });
        document.dispatchEvent(new CustomEvent(PREFS_CHANGED));
        helpers()?.persistUserPreferences?.();
    };

    const setAutoskip = (id: string, key: string, on: boolean) => {
        setState({ ...state, autoskip: { ...state.autoskip, [id]: on } });
        localStorage.setItem(key, String(on));
        helpers()?.setAutoskipEnabled?.(id, on);
    };

    const skipped = AUTOSKIP.filter(({ id }) => state.autoskip[id]).map(({ label }) => label);

    return (
        <Section id={'quick-settings-section'}>
            <Button className={'mystremio-reload'} title={'Reload MyStremio'} onClick={() => window.location.reload()}>Reload</Button>
            <Option label={'Quick select subtitles'}>
                <LanguagePicker
                    favorites={state.subsFavorites}
                    active={state.subs}
                    empty={'No favorite subtitle languages yet'}
                    onPick={pick(KEYS.activeSubs, state.subs, 'subtitlesLanguage')}
                />
            </Option>
            <Option label={'Quick select audio'}>
                <LanguagePicker
                    favorites={state.audioFavorites}
                    active={state.audio}
                    empty={'No favorite audio languages yet'}
                    onPick={pick(KEYS.activeAudio, state.audio, 'audioLanguage')}
                />
            </Option>
            <Option label={'Autoskip'}>
                <Foldout summary={truncateLabels(skipped) || 'Disabled'} open={autoskipOpen} onToggle={toggleAutoskipOpen}>
                    {AUTOSKIP.map(({ id, label, key }) => (
                        <PanelRow key={id} label={label}>
                            <Toggle aria-label={label} checked={state.autoskip[id]} onClick={() => setAutoskip(id, key, !state.autoskip[id])} />
                        </PanelRow>
                    ))}
                </Foldout>
            </Option>
        </Section>
    );
};

export default Quick;
