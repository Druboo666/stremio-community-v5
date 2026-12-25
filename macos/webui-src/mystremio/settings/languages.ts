// Favourite and active languages, shared with MyStremio's player scripts.

import { languageNames } from 'stremio/common';

const KEYS = {
    favAudio: 'stremio-custom-fav-audio',
    activeAudio: 'stremio-custom-active-audio',
    favSubs: 'stremio-custom-fav-subs',
    activeSubs: 'stremio-custom-active-subs',
};
const NONE = 'none';
const MAX_FAVORITES = 6;
const TWO_LETTER: Record<string, string> = {
    de: 'ger', en: 'eng', ja: 'jpn', fr: 'fre', es: 'spa', it: 'ita', pt: 'por',
    ru: 'rus', ko: 'kor', zh: 'zho', ar: 'ara', nl: 'nld', pl: 'pol', tr: 'tur',
};

const names = (): Record<string, string> => {
    const provided = (window as any).__stremioLanguageNames;
    return provided && Object.keys(provided).length ? provided : languageNames as Record<string, string>;
};

const label = (code: string) => code === NONE ? 'None' : names()[code] || code;

const normalize = (value: unknown) => {
    if (typeof value !== 'string') return null;
    const code = TWO_LETTER[value.trim().toLowerCase()] || value.trim().toLowerCase();
    return code === NONE || code in names() ? code : null;
};

const readFavorites = (key: string, allowNone: boolean): string[] => {
    try {
        const saved = JSON.parse(localStorage.getItem(key) || '[]');
        const codes = (Array.isArray(saved) ? saved : []).map(normalize).filter((code) => code !== null && (allowNone || code !== NONE));
        return Array.from(new Set(codes as string[])).slice(0, MAX_FAVORITES);
    } catch (_) {
        return [];
    }
};

export { KEYS, NONE, label, normalize, readFavorites };
