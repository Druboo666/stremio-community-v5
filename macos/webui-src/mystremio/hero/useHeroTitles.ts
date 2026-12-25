import { useCallback, useEffect, useRef, useState } from 'react';
import { collectHeroTitles, HeroTitle, loadCachedTitles, notifyHeroLayoutChanged, preloadHeroImages, saveCachedTitles, shouldRefreshCachedTitles } from './titles';

const ROTATE_MS = 8000;
const FADE_MS = 350;

const wait = (ms: number) => new Promise((resolve) => window.setTimeout(resolve, ms));

const useHeroTitles = () => {
    const [titles, setTitles] = useState<HeroTitle[]>(loadCachedTitles);
    const [index, setIndex] = useState(0);
    const [ready, setReady] = useState(false);
    const [rotating, setRotating] = useState(true);
    const [fading, setFading] = useState(false);
    const state = useRef({ titles, index, busy: false, mounted: true });
    state.current.titles = titles;
    state.current.index = index;

    useEffect(() => {
        const { current } = state;
        current.mounted = true;
        const load = async () => {
            const cached = loadCachedTitles();
            await preloadHeroImages(cached[0]);
            if (!current.mounted) return;
            setReady(true);
            if (cached.length && !shouldRefreshCachedTitles()) return;

            const fresh = await collectHeroTitles();
            if (!fresh.length || !current.mounted) return;
            saveCachedTitles(fresh);
            const shown = current.titles[current.index]?.id;
            setTitles(fresh);
            setIndex(Math.max(0, fresh.findIndex(({ id }) => id === shown)));
        };
        load();
        return () => {
            current.mounted = false;
        };
    }, []);

    useEffect(() => {
        titles.forEach(preloadHeroImages);
    }, [titles]);

    useEffect(() => {
        notifyHeroLayoutChanged();
    }, [ready, titles.length]);

    const show = useCallback(async (next: number) => {
        const { current } = state;
        const title = current.titles[next];
        if (!title || next === current.index || current.busy) return;
        current.busy = true;
        setFading(true);
        try {
            await wait(FADE_MS);
            await preloadHeroImages(title);
            if (current.mounted) setIndex(next);
            await wait(16);
        } finally {
            current.busy = false;
            setFading(false);
        }
    }, []);

    const step = useCallback((by: number) => {
        const { titles, index } = state.current;
        if (titles.length) show((index + by + titles.length) % titles.length);
    }, [show]);

    // Restarts after every change, so a picked title gets its full time.
    useEffect(() => {
        if (!ready || !rotating || titles.length <= 1) return;
        const timer = window.setInterval(() => step(1), ROTATE_MS);
        return () => window.clearInterval(timer);
    }, [ready, rotating, titles.length, index, step]);

    return {
        titles, index, ready, rotating, fading, show, step,
        title: titles[index] ?? titles[0] ?? null,
        toggleRotating: useCallback(() => setRotating((value) => !value), []),
    };
};

export default useHeroTitles;
