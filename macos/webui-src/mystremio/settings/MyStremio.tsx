import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { Button, MultiselectMenu, Toggle } from 'stremio/components';
import { Category, Foldout, Option, PanelRow, Section } from './parts';

type Setting = {
    key: string,
    type: string,
    label?: string,
    defaultValue?: unknown,
    options?: { value: unknown, label?: string }[],
    inputType?: string,
    placeholder?: string,
};

type Plugin = {
    fileRef: string,
    baseName: string,
    category: string,
    label: string,
    version: string,
    author: string,
    schema: Setting[],
    config: Record<string, unknown>,
};

const PRELOAD_KEY = 'stremio-custom-preload-secs';
const PRELOAD_OPTIONS = [
    { value: '10', label: 'Standard (10s)' },
    { value: '60', label: 'Extended (60s)' },
    { value: '120', label: 'Extreme (120s)' },
    { value: '240', label: 'Ultimate (240s)' },
    { value: 'full', label: 'Full (entire stream)' },
];

const DISCORD = [
    { key: 'stremio-custom-discord-rp-enabled', label: 'Enable Discord Rich Presence', initial: false },
    { key: 'stremio-custom-discord-rp-show-paused', label: 'Show paused state', initial: true },
    { key: 'stremio-custom-discord-rp-show-menu', label: 'Show browsing state', initial: true },
];

const UI_SCALES = [75, 100, 125, 150, 175, 200].map((percent) => ({ value: String(percent), label: `${percent}%` }));

const CATEGORIES = ['player', 'interface', 'metadata', 'addons', 'utilities'];

const KEY_PAGES: Record<string, string> = {
    tmdbApiKey: 'https://www.themoviedb.org/settings/api',
    rpdbApiKey: 'https://ratingposterdb.com/api-key/',
    tidb_api_key: 'https://theintrodb.org/docs',
};

const global = window as any;
const helpers = () => global.StremioCustom?.helpers || {};
const pluginsApi = () => global.StremioCustom?.plugins || {};
const api = () => global.StremioCustomAPI;

const text = (value: unknown, fallback = '') => value === undefined || value === null ? fallback : String(value);
const slashes = (path: unknown) => text(path).replace(/\\/g, '/');
const fileName = (path: unknown) => slashes(path).split('/').pop() || '';
const samePlugin = (a: unknown, b: unknown) => fileName(a) === fileName(b);
const isSecret = ({ key }: Setting) => /api_?key|token$/i.test(key);

const parseFolders = (raw: unknown) => {
    try {
        const folders = typeof raw === 'string' ? JSON.parse(raw) : raw;
        return (Array.isArray(folders) ? folders : [])
            .map((folder: any) => ({
                id: text(folder?.id).trim(),
                name: text(folder?.name).trim(),
                items: (Array.isArray(folder?.items) ? folder.items : []).map((item: unknown) => text(item).trim()).filter(Boolean),
            }))
            .filter(({ id, name }) => id && name);
    } catch (_) {
        return [];
    }
};

const loadPlugins = async (): Promise<Plugin[]> => {
    const files: string[] = await api().listPlugins();
    return Promise.all(files.map(async (fileRef) => {
        const baseName = fileName(fileRef).replace(/\.plugin\.js$/i, '');
        const [meta, schema, config] = await Promise.all([
            api().getMetadata(fileRef),
            api().getRegisteredSettings(baseName),
            api().getPluginConfig(baseName),
        ]);
        return {
            fileRef,
            baseName,
            category: text(meta?.category || slashes(fileRef).split('/')[0] || 'utilities').toLowerCase(),
            label: text(meta?.name, fileRef),
            version: text(meta?.version),
            author: text(meta?.author),
            schema: Array.isArray(schema) ? schema : [],
            config: config || {},
        };
    }));
};

const exportLibrary = () => {
    const saved = helpers().getLibraryPreferences?.() || {};
    const folders = parseFolders(saved.foldersRaw);
    const backup = {
        type: 'mystremio-library-backup',
        version: 1,
        exportedAt: new Date().toISOString(),
        library: {
            foldersRaw: JSON.stringify(folders),
            activeFolderId: folders.some(({ id }) => id === saved.activeFolderId) ? saved.activeFolderId : '',
        },
    };
    const link = document.createElement('a');
    link.href = URL.createObjectURL(new Blob([JSON.stringify(backup, null, 2)], { type: 'application/json' }));
    link.download = `mystremio-library-${new Date().toISOString().slice(0, 19).replace(/[:T]/g, '-')}.json`;
    document.body.appendChild(link);
    link.click();
    link.remove();
    URL.revokeObjectURL(link.href);
};

const importLibrary = () => {
    const input = document.createElement('input');
    input.type = 'file';
    input.accept = '.json,application/json';
    input.addEventListener('change', async () => {
        const file = input.files?.[0];
        if (!file) return;
        try {
            const backup = JSON.parse(await file.text());
            const library = backup.library && typeof backup.library === 'object' ? backup.library : backup;
            const folders = parseFolders(library.foldersRaw ?? library.folders ?? library);
            if (!folders.length) return; // not a library file; keep what is there
            helpers().applyLibraryPreferences?.({
                foldersRaw: JSON.stringify(folders),
                activeFolderId: text(library.activeFolderId),
            });
            helpers().persistUserPreferences?.();
        } catch (e) {
            console.error('[MyStremio] library import failed', e);
        }
    });
    input.click();
};

type SettingRowProps = { plugin: Plugin, setting: Setting, onChange: (value: unknown, typing?: boolean) => void };

const SettingRow = ({ plugin, setting, onChange }: SettingRowProps) => {
    const value = plugin.config[setting.key] ?? setting.defaultValue;
    const label = <span className={'plugin-setting-label-Q1Uqf'}>{setting.label || setting.key}</span>;

    if (setting.type === 'toggle') {
        return (
            <div className={'plugin-setting-row-loW8G'}>
                {label}
                <Toggle aria-label={setting.label || setting.key} checked={Boolean(value)} onClick={() => onChange(!value)} />
            </div>
        );
    }

    if (setting.type === 'select' && setting.options?.length) {
        const options = setting.options.map((option) => ({ value: text(option.value), label: text(option.label || option.value) }));
        return (
            <div className={'plugin-setting-row-stacked-PN1AF'}>
                {label}
                <MultiselectMenu className={'multiselect'} options={options} value={text(value, options[0].value)} onSelect={onChange} />
            </div>
        );
    }

    const keyPage = setting.type === 'input' && isSecret(setting) ? KEY_PAGES[setting.key] : null;
    return (
        <div className={'plugin-setting-row-stacked-PN1AF'}>
            {
                keyPage ?
                    <span className={'plugin-setting-label-row-l5wOf'}>
                        {label}
                        <button type={'button'} className={'api-key-link-vAO15'} title={keyPage} onClick={() => api().openExternalUrl(keyPage)}>
                            Get API Key
                        </button>
                    </span>
                    :
                    label
            }
            <input
                className={'plugin-setting-input-b4k_e'}
                data-plugin-base={plugin.baseName}
                data-setting-key={setting.key}
                type={isSecret(setting) ? 'text' : setting.inputType || 'text'}
                value={text(value)}
                placeholder={setting.placeholder || ''}
                autoComplete={'off'}
                onChange={({ currentTarget }) => onChange(currentTarget.value, true)}
            />
        </div>
    );
};

const MyStremio = () => {
    const [plugins, setPlugins] = useState<Plugin[] | null>(null);
    const [error, setError] = useState<string | null>(null);
    const [enabled, setEnabled] = useState<string[]>([]);
    const [pluginsPath, setPluginsPath] = useState('');
    const [openPanel, setOpenPanel] = useState<string | null>(null);
    const [openSettings, setOpenSettings] = useState<Record<string, boolean>>({});
    const [preload, setPreload] = useState(() => localStorage.getItem(PRELOAD_KEY) || '10');
    const [discord, setDiscord] = useState(() => DISCORD.map(({ key, initial }) => {
        const saved = localStorage.getItem(key);
        return saved === null ? initial : saved === 'true';
    }));
    const [uiScale, setUiScale] = useState(() => localStorage.getItem('stremio-custom-ui-scale-percent') || '100');
    const busy = useRef(false);
    const timers = useRef<Record<string, number>>({});

    const load = useCallback(async () => {
        setError(null);
        try {
            if (!api() || !global.StremioCustom) throw new Error('MyStremio is not available yet.');
            const [paths, list] = await Promise.all([api().getPaths(), loadPlugins()]);
            setPluginsPath(text(paths?.pluginsPath));
            setEnabled(helpers().getEnabledPlugins?.() || []);
            setPlugins(list);
        } catch (e) {
            setError(e instanceof Error ? e.message : 'Failed to load MyStremio settings.');
        }
    }, []);

    useEffect(() => {
        load();
    }, [load]);

    useEffect(() => {
        const onScale = ({ detail }: Event & { detail?: { percent?: number } }) => setUiScale(text(detail?.percent, '100'));
        document.addEventListener('stremio-custom-ui-scale-changed', onScale);
        return () => document.removeEventListener('stremio-custom-ui-scale-changed', onScale);
    }, []);

    const groups = useMemo(() => {
        const ids = Array.from(new Set([...CATEGORIES, ...(plugins ?? []).map(({ category }) => category)]));
        return ids
            .map((id) => ({
                id,
                label: id.charAt(0).toUpperCase() + id.slice(1),
                plugins: (plugins ?? []).filter(({ category }) => category === id).sort((a, b) => a.label.localeCompare(b.label)),
            }))
            .filter(({ plugins }) => plugins.length > 0);
    }, [plugins]);

    const isOn = (fileRef: string) => enabled.some((ref) => samePlugin(ref, fileRef));

    const togglePlugin = async (fileRef: string, on: boolean) => {
        if (busy.current) return;
        busy.current = true;
        try {
            const resolved = await pluginsApi().resolvePluginRef?.(fileRef);
            if (!resolved) return;
            const ref = slashes(resolved);
            if (on) {
                if (!await pluginsApi().loadPlugin?.(ref)) return;
            } else {
                await pluginsApi().unloadPlugin?.(ref);
            }
            const others = (helpers().getEnabledPlugins?.() || []).map(slashes).filter((other: string) => !samePlugin(other, ref));
            const next = on ? [...others, ref] : others;
            helpers().setEnabledPlugins?.(next);
            setEnabled(next);
            document.dispatchEvent(new CustomEvent('stremio-custom-enabled-plugins-changed'));
            await pluginsApi().migrateEnabledPlugins?.();
        } catch (e) {
            console.error('[MyStremio] plugin toggle failed', e);
            setEnabled(helpers().getEnabledPlugins?.() || []);
        } finally {
            busy.current = false;
        }
    };

    const changeSetting = (baseName: string, key: string, value: unknown, typing?: boolean) => {
        setPlugins((list) => list && list.map((plugin) => {
            return plugin.baseName === baseName ? { ...plugin, config: { ...plugin.config, [key]: value } } : plugin;
        }));
        const id = `${baseName}:${key}`;
        window.clearTimeout(timers.current[id]);
        timers.current[id] = window.setTimeout(() => api().saveSetting(baseName, key, value), typing ? 300 : 0);
    };

    const changePreload = (value: string) => {
        setPreload(value);
        localStorage.setItem(PRELOAD_KEY, value);
        global.StremioCustomPlayback?.applyPreloadSettings?.();
        document.dispatchEvent(new CustomEvent('stremio-custom-preload-changed'));
        helpers().persistUserPreferences?.();
    };

    const toggleDiscord = (index: number) => {
        const on = !discord[index];
        setDiscord(discord.map((value, i) => i === index ? on : value));
        localStorage.setItem(DISCORD[index].key, String(on));
        helpers().persistUserPreferences?.();
        if (index === 0) global.StremioCustomDiscordPresence?.[on ? 'startPolling' : 'stopPolling']?.();
    };

    const panel = (id: string) => ({
        open: openPanel === id,
        onToggle: () => setOpenPanel((open) => open === id ? null : id),
    });

    if (error !== null || plugins === null) {
        return (
            <Section id={'mystremio-settings-section'}>
                <div className={'status-y4P9A'}>{error ?? 'Loading MyStremio settings…'}</div>
                {error !== null && <Button className={'button'} title={'Retry'} onClick={load}>Retry</Button>}
            </Section>
        );
    }

    return (
        <Section id={'mystremio-settings-section'}>
            <Category icon={'play'} label={'Plugins'}>
                {groups.map((group) => (
                    <div key={group.id} className={'plugin-group-JBMzB'}>
                        <Option label={group.label}>
                            <Foldout summary={`${group.plugins.filter(({ fileRef }) => isOn(fileRef)).length} / ${group.plugins.length}`} {...panel(group.id)}>
                                {group.plugins.map((plugin) => (
                                    <div key={plugin.fileRef} className={'plugin-block-UXFAc'}>
                                        <div className={'plugin-row-CHiO7'}>
                                            <div className={'plugin-title-uLAZ3'}>
                                                <div className={'plugin-name-xHeoF'}>{plugin.label}</div>
                                                {
                                                    (plugin.version || plugin.author) &&
                                                        <div className={'plugin-meta-YGk1V'}>
                                                            {[plugin.version && `v${plugin.version}`, plugin.author].filter(Boolean).join(' · ')}
                                                        </div>
                                                }
                                            </div>
                                            <div className={'plugin-actions-URaEv'}>
                                                {
                                                    plugin.schema.length > 0 &&
                                                        <button
                                                            type={'button'}
                                                            className={'gear-button-uaXUf'}
                                                            title={openSettings[plugin.baseName] ? 'Hide settings' : 'Settings'}
                                                            onClick={() => setOpenSettings({ ...openSettings, [plugin.baseName]: !openSettings[plugin.baseName] })}
                                                        >
                                                            ⚙
                                                        </button>
                                                }
                                                <Toggle
                                                    aria-label={plugin.label}
                                                    checked={isOn(plugin.fileRef)}
                                                    onClick={() => togglePlugin(plugin.fileRef, !isOn(plugin.fileRef))}
                                                />
                                            </div>
                                        </div>
                                        {
                                            openSettings[plugin.baseName] &&
                                                <div className={'plugin-settings-eGNiN'}>
                                                    {plugin.schema.map((setting) => (
                                                        <SettingRow
                                                            key={setting.key}
                                                            plugin={plugin}
                                                            setting={setting}
                                                            onChange={(value, typing) => changeSetting(plugin.baseName, setting.key, value, typing)}
                                                        />
                                                    ))}
                                                </div>
                                        }
                                    </div>
                                ))}
                            </Foldout>
                        </Option>
                    </div>
                ))}
                <Option label={'Plugins folder'}>
                    <Button className={'button'} title={'Open plugins folder'} onClick={() => api().openFolder(pluginsPath)}>Open plugins folder</Button>
                </Option>
            </Category>
            <Category icon={'grid'} label={'Interface'}>
                <Option label={'UI Scaling'}>
                    <MultiselectMenu
                        className={'multiselect'}
                        portal={true}
                        options={UI_SCALES}
                        value={uiScale}
                        onSelect={(percent: string) => {
                            setUiScale(percent);
                            global.StremioCustomUiScale?.applyUiScale?.(Number(percent));
                        }}
                    />
                </Option>
            </Category>
            <Category icon={'clock'} label={'Preload'}>
                <Option label={'Buffer ahead'}>
                    <MultiselectMenu className={'multiselect'} portal={true} options={PRELOAD_OPTIONS} value={preload} onSelect={changePreload} />
                </Option>
                <Option label={'Stream cache'}>
                    <Button className={'button'} title={'Clear stream cache'} onClick={() => global.StremioCustomStreamCache?.clearStreamCache?.()}>
                        Clear stream cache
                    </Button>
                </Option>
            </Category>
            <Category icon={'library'} label={'Library'}>
                <Option label={'Library backup'}>
                    <div className={'library-actions-joRT6'}>
                        <Button className={'button'} title={'Export library JSON'} onClick={exportLibrary}>Export library JSON</Button>
                        <Button className={'button'} title={'Import library JSON'} onClick={importLibrary}>Import library JSON</Button>
                    </div>
                </Option>
            </Category>
            <Category icon={'discord'} label={'Discord Rich Presence'}>
                <Option label={'Settings'}>
                    <Foldout summary={discord[0] ? 'Enabled' : 'Disabled'} {...panel('discord')}>
                        {DISCORD.map(({ key, label }, index) => (
                            <PanelRow key={key} label={label}>
                                <Toggle aria-label={label} checked={discord[index]} onClick={() => toggleDiscord(index)} />
                            </PanelRow>
                        ))}
                    </Foldout>
                </Option>
            </Category>
        </Section>
    );
};

export default MyStremio;
