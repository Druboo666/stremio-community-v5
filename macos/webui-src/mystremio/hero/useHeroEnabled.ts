import { useEffect, useReducer } from 'react';
import { notifyHeroLayoutChanged } from './titles';

const PLUGIN_REF = 'interface/hero-div.plugin.js';
const ENABLED_KEY = 'mystremio_dynamic_hero_enabled_v1';
const CHANGED_EVENT = 'stremio-custom-enabled-plugins-changed';

const isEnabled = () => {
    try {
        const saved = localStorage.getItem(ENABLED_KEY);
        return saved === null || saved === '1';
    } catch (_) {
        const helpers = (window as any).StremioCustom?.helpers;
        return Boolean(helpers?.isDynamicHeroEnabled?.() ?? helpers?.isPluginEnabled?.(PLUGIN_REF));
    }
};

/** Follows the banner's switch, which MyStremio keeps in local storage. */
const useHeroEnabled = () => {
    const [, refresh] = useReducer((count: number) => count + 1, 0);
    useEffect(() => {
        const onStorage = ({ key }: StorageEvent) => {
            if (key === null || key === 'enabledPlugins' || key === ENABLED_KEY) refresh();
        };
        window.addEventListener('storage', onStorage);
        document.addEventListener(CHANGED_EVENT, refresh);
        window.addEventListener('hashchange', refresh);
        window.addEventListener('focus', refresh);
        return () => {
            window.removeEventListener('storage', onStorage);
            document.removeEventListener(CHANGED_EVENT, refresh);
            window.removeEventListener('hashchange', refresh);
            window.removeEventListener('focus', refresh);
        };
    }, []);

    const enabled = isEnabled();
    useEffect(() => {
        if (!enabled) notifyHeroLayoutChanged();
    }, [enabled]);
    return enabled;
};

export default useHeroEnabled;
