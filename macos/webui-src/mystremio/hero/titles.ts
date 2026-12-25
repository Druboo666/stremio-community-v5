// Titles for the MyStremio home banner, from Stremio's own Cinemeta catalogs.

export type HeroTitle = {
    id: string,
    title: string,
    background: string,
    logo: string,
    description: string,
    year: string,
    duration: string,
    seasons: string,
    rating: string,
    numericRating: number,
    href: string | null,
    type: string,
    genres?: string[],
    cast?: string[],
    director?: string,
    awards?: string,
};

const CACHE_KEY = 'mystremio_hero_titles_v1';
const CACHE_TS_KEY = 'mystremio_hero_titles_ts_v1';
const CACHE_TTL_MS = 45 * 60 * 1000;

const cacheAge = () => {
    const saved = Number.parseInt(localStorage.getItem(CACHE_TS_KEY) || '', 10);
    return Number.isFinite(saved) ? Date.now() - saved : Infinity;
};

export const saveCachedTitles = (titles: HeroTitle[]) => {
    if (!titles.length) return;
    try {
        localStorage.setItem(CACHE_KEY, JSON.stringify(titles));
        localStorage.setItem(CACHE_TS_KEY, String(Date.now()));
    } catch (e) {
        console.warn('[DynamicHero] Could not cache hero titles:', e);
    }
};

export const loadCachedTitles = (): HeroTitle[] => {
    try {
        if (cacheAge() > CACHE_TTL_MS) return [];
        const titles = JSON.parse(localStorage.getItem(CACHE_KEY) || '[]');
        return Array.isArray(titles) ? titles : [];
    } catch (_) {
        return [];
    }
};

export const shouldRefreshCachedTitles = () => {
    try {
        return cacheAge() > CACHE_TTL_MS / 2;
    } catch (_) {
        return true;
    }
};

const fetchJson = async (url: string, timeout: number) => {
    const controller = new AbortController();
    const timer = window.setTimeout(() => controller.abort(), timeout);
    try {
        const response = await fetch(url, { signal: controller.signal });
        if (!response.ok) throw new Error(`HTTP ${response.status}`);
        return await response.json();
    } finally {
        window.clearTimeout(timer);
    }
};

const formatDuration = (value: unknown, type: string) => {
    if (!value) return 'Unknown';
    const text = String(value).trim().replace(/\s*min\s*min/gi, ' min').replace(/\s*\/\d+/g, '');
    const minutes = Number.parseInt(text, 10);
    if (type === 'movie' && minutes > 0) return `${minutes} min`;
    if (type === 'series' && minutes >= 0) return `${minutes} min per episode`;
    return text || 'Unknown';
};

const formatSeasons = (meta: any, type: string) => {
    if (type === 'movie') return 'Movie';
    const videos = Array.isArray(meta.videos) ? meta.videos : [];
    const seasons = new Set(videos.map((video: any) => video.season).filter((season: any) => season !== null && season !== undefined));
    if (seasons.size > 1) return `${seasons.size} seasons`;
    if (seasons.size === 1) return videos.length > 1 ? `${videos.length} episodes` : '1 episode';
    return 'Series';
};

const describe = (name: unknown) => `Discover ${name} and dive into an incredible viewing experience.`;

const fetchDetails = async (id: string, requestedType: string): Promise<Partial<HeroTitle> | null> => {
    try {
        const meta = (await fetchJson(`https://v3-cinemeta.strem.io/meta/${requestedType}/${id}.json`, 5000))?.meta;
        if (!meta) return null;
        const type = meta.type === 'movie' || meta.type === 'series' ? meta.type : meta.videos?.length > 0 ? 'series' : requestedType;
        return {
            year: meta.year ? String(meta.year) : '2024',
            duration: meta.runtime ? formatDuration(meta.runtime, type) : type === 'series' ? '45 min per episode' : 'Unknown',
            rating: meta.imdbRating || 'na',
            numericRating: Number.parseFloat(meta.imdbRating) || 0,
            seasons: formatSeasons(meta, type),
            description: meta.description || describe(meta.name),
            type,
            genres: meta.genre || meta.genres || [],
            cast: meta.cast || [],
            director: Array.isArray(meta.director) ? meta.director.join(', ') : meta.director || '',
            awards: meta.awards || '',
        };
    } catch (e) {
        console.error(`[DynamicHero] Failed to fetch detailed metadata for ${id}:`, e);
        return null;
    }
};

const fetchCatalog = async (type: string, limit: number): Promise<HeroTitle[]> => {
    try {
        const metas = (await fetchJson(`https://cinemeta-catalogs.strem.io/top/catalog/${type}/top.json`, 10000))?.metas;
        return (Array.isArray(metas) ? metas : []).slice(0, limit).map((meta: any) => ({
            id: String(meta.id || ''),
            title: String(meta.name || ''),
            background: `https://images.metahub.space/background/large/${meta.id}/img`,
            logo: `https://images.metahub.space/logo/medium/${meta.id}/img`,
            description: meta.description || describe(meta.name),
            year: meta.year ? String(meta.year) : '2024',
            duration: meta.runtime ? String(meta.runtime) : 'Unknown',
            seasons: type === 'movie' ? 'Movie' : 'Series',
            rating: meta.imdbRating || 'na',
            numericRating: Number.parseFloat(String(meta.imdbRating || '')) || 0,
            type,
            href: null,
        })).filter(({ id, title }) => id && title);
    } catch (e) {
        console.error(`[DynamicHero] Failed to fetch ${type} catalog:`, e);
        return [];
    }
};

/** Up to ten popular titles, movies and series in turn. */
export const collectHeroTitles = async (): Promise<HeroTitle[]> => {
    const [movies, series] = await Promise.all([fetchCatalog('movie', 8), fetchCatalog('series', 8)]);
    const mixed: HeroTitle[] = [];
    for (let i = 0; i < 8; i++) mixed.push(...[movies[i], series[i]].filter(Boolean));

    const titles: HeroTitle[] = [];
    for (const title of mixed.slice(0, 10)) {
        titles.push({ ...title, ...await fetchDetails(title.id, title.type) });
        await new Promise((resolve) => window.setTimeout(resolve, 50));
    }
    return titles;
};

export const notifyHeroLayoutChanged = () => {
    document.dispatchEvent(new CustomEvent('stremio-custom-hero-layout-changed'));
};

const preloadImage = (src: string) => new Promise<boolean>((resolve) => {
    if (!src) return resolve(false);
    const image = new Image();
    image.onload = () => resolve(true);
    image.onerror = () => resolve(false);
    image.src = src;
});

export const preloadHeroImages = (title?: HeroTitle | null) => {
    return title ? Promise.all([preloadImage(title.background), preloadImage(title.logo)]) : Promise.resolve([]);
};

export const navigateToTitle = ({ id, type }: HeroTitle) => {
    (window as any).StremioCustomScrollRestore?.captureScroll?.();
    try {
        sessionStorage.setItem('stremio-custom-streaming-warning-session-hidden', 'true');
    } catch (_) {
        // private mode
    }
    window.location.hash = `#/detail/${type}/${id}`;
};
