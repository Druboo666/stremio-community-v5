import sys,re,os
root=sys.argv[1]
def edit(path,*pairs):
    p=f'{root}/{path}'; s=open(p).read()
    for a,b in pairs:
        assert s.count(a)==1,(path,s.count(a),a[:70]); s=s.replace(a,b)
    open(p,'w').write(s)
edit('src/routes/Board/Board.js',
 ("const styles = require('./styles');","const { Hero, useHeroEnabled } = require('stremio/mystremio/hero');\nconst { default: useBoardBridge } = require('stremio/mystremio/boardBridge');\nconst styles = require('./styles');"),
 ("const [board, loadBoardRows, loadNextPage] = useBoard();","const [board, loadBoardRows, loadNextPage] = useBoard();\n    useBoardBridge(loadBoardRows, loadNextPage);\n    const heroEnabled = useHeroEnabled();"),
 ("const spotlightItems = board.spotlight?.type","const spotlightItems = !heroEnabled && board.spotlight?.type"),
 ("spotlightItems.length > 0 || board.spotlight?.type === 'Loading';","spotlightItems.length > 0 || (!heroEnabled && board.spotlight?.type === 'Loading');"),
 ("        (spotlightVisible ? 1 : 0) +","        (spotlightVisible || heroEnabled ? 1 : 0) +"),
 ("onScroll={onScroll}>\n","onScroll={onScroll}>\n                    {heroEnabled ? <Hero /> : null}\n"))
edit('src/routes/Settings/constants.ts',("const PAGES = {\n","const PAGES = {\n    QUICK: 'quick',\n    MYSTREMIO: 'mystremio',\n"))
edit('src/routes/Settings/useSettingsPages.ts',("        return [\n            {\n                id: 'preferences',","""        return [
            {
                id: 'mystremio',
                label: 'MyStremio',
                pages: [
                    { id: PAGES.QUICK, icon: 'settings', label: 'Quick Settings', scope: null },
                    { id: PAGES.MYSTREMIO, icon: 'addons', label: 'MyStremio', scope: null },
                ],
            },
            {
                id: 'preferences',"""))
edit('src/routes/Settings/Settings.tsx',
 ("import styles from './Settings.less';","import Quick from 'stremio/mystremio/settings/Quick';\nimport MyStremio from 'stremio/mystremio/settings/MyStremio';\nimport styles from './Settings.less';"),
 ("                {page.id === PAGES.INTERFACE &&","                {page.id === PAGES.QUICK && <Quick profile={profile} />}\n                {page.id === PAGES.MYSTREMIO && <MyStremio />}\n                {page.id === PAGES.INTERFACE &&"))
edit('src/routes/Settings/Shortcuts/Shortcuts.tsx',
 ("import { Group, Row } from '../components';","import MyStremioShortcuts from 'stremio/mystremio/settings/Shortcuts';\nimport { Group, Row } from '../components';"),
 ("                ))\n            }\n        </React.Fragment>","                ))\n            }\n            <MyStremioShortcuts />\n        </React.Fragment>"))
edit('src/routes/Settings/useSettingsSearch.ts',("const PAGE_KEYS: Record<string, string> = {\n","""const PAGE_KEYS: Record<string, string> = {
    [PAGES.QUICK]: 'autoskip intro credits recap preview language audio subtitles reload',
    [PAGES.MYSTREMIO]: 'plugins api keys preload cache library backup discord scaling svp smooth motion shaders mpv',
"""))
edit('src/routes/Settings/Help/Help.tsx',("        ];\n    }, [t, streamingServer","""            ...['mpv', 'libmpv'].flatMap((name) => {
                const value = (window as any).__mystremioVersions?.[name];
                return value ? [{ id: name, label: `${name} version`, value, display: value }] : [];
            }),
        ];
    }, [t, streamingServer"""))

edit('src/routes/Player/Player.js',
 ("""                if (video.state.volume < 100) {
                    onVolumeChangeRequested(Math.min(video.state.volume + 5, 100));""","""                if (video.state.volume < 200) {
                    onVolumeChangeRequested(Math.min(video.state.volume + 5, 200));"""))
edit('src/components/MetaRow/MetaRow.js',("styles['meta-row-container'])}>","styles['meta-row-container'])} data-mystremio-catalog-index={catalogIndex}>"))
edit('src/components/Multiselect/Multiselect.js',
 ("const styles = require('./styles');","const { default: truncateLabels } = require('stremio/mystremio/truncateLabels');\nconst styles = require('./styles');"),
 ("                                        selected.map((value) => {","                                        truncateLabels(selected.map((value) => {"),
 ("                                        }).join(', ')","                                        }))"))
edit('src/App/UpdaterBanner/UpdaterBanner.tsx',("t('UPDATER_TITLE')","'A new version of MyStremio is available'"))
index=open(root+'/src/index.html').read()
index=re.sub(r'\n    <link rel="apple-touch-startup-image"[^\n]*','',index)
index=index.replace('</head>','    <script src="mystremio-preboot.js"></script>\n</head>',1) if 'preboot' not in index else index
open(root+'/src/index.html','w').write(index)

# Lets MyStremio's theme leave the colors of a chosen Stremio theme alone
edit('src/themes.ts',
 ("    root.toggleAttribute('data-seasonal', !!theme?.seasonal);","    root.toggleAttribute('data-seasonal', !!theme?.seasonal);\n    root.toggleAttribute('data-mystremio-default-theme', activeId === themes.default || !!theme?.seasonal);"))
# Names that MyStremio's scripts look for on the details page
edit('src/routes/Details/Details.tsx',
 ("<div ref={rootRef} className={styles['details']}>","<div ref={rootRef} className={`${styles['details']} metadetails-container meta-details-container`}>"))
edit('src/routes/Details/Hero/Hero.tsx',("className={classNames(className, styles['hero'],","className={classNames(className, styles['hero'], 'meta-info-container',"))
edit('src/components/MetaPreview/Facts.tsx',
 ("className={classNames(className, styles['facts'])}","className={classNames(className, styles['facts'], 'runtime-release-info-container')}"),
 ("className={styles['imdb']} title","className={classNames(styles['imdb'], 'imdb-button-container')} title"),
 ("className={styles['rating']}>{imdb","className={classNames(styles['rating'], 'imdb-label')}>{imdb"))
edit('src/components/Links/Links.tsx',
 ("""                    <React.Fragment key={category}>
                        <div className={styles['label']}>""","""                    <div key={category} className={'meta-links-container mystremio-link-group'}>
                        <div className={classNames(styles['label'], 'label-container')}>"""),
 ("""                        </div>
                    </React.Fragment>""","""                        </div>
                    </div>"""))
edit('src/routes/Details/Streams/Streams.tsx',
 ("className={styles['streams']} ariaLabel","className={classNames(styles['streams'], 'streams-list-container')} ariaLabel"),
 ("ref={groupsRef} className={styles['groups']}","ref={groupsRef} className={classNames(styles['groups'], 'streams-container-box')}"),
 ("""className={styles['group']} aria-label={name}>""","""className={classNames(styles['group'], 'mystremio-stream-section')} aria-label={name}>"""),
 ("""    const options = useMemo(() => {""","""    // MyStremio's grouped streams go back to their places before the list changes.
    const onSelectAddon = useCallback((value: string) => {
        document.dispatchEvent(new CustomEvent('stremio-streams-addon-filter-changed'));
        setSelectedAddon(value);
    }, []);

    const options = useMemo(() => {"""),
 ("""                            size={'large'}
                            onSelect={setSelectedAddon}""","""                            size={'large'}
                            onSelect={onSelectAddon}"""),
 ("""                            portal={true}
                            onSelect={setSelectedAddon}""","""                            portal={true}
                            onSelect={onSelectAddon}"""))
edit('src/routes/Details/Streams/Stream.tsx',
 ("className={classNames(labelClassName, styles['stream'],","className={classNames(labelClassName, styles['stream'], 'stream-container-row',"),
 ("<div className={styles['info']}>","<div className={classNames(styles['info'], 'info-container-row')}>"),
 ("<div className={styles['name']} title={name}>","<div className={classNames(styles['name'], 'addon-name-label')} title={name}>"),
 ("<div className={styles['description']} title","<div className={classNames(styles['description'], 'description-container-row')} title"))
edit('src/routes/Details/Videos/Videos.tsx',
 ("""        <Panel
            ariaLabel={t('VIDEOS')}
            header={""","""        <Panel
            className={'videos-list-container'}
            ariaLabel={t('VIDEOS')}
            header={"""))
# Watched button on every episode
edit('src/components/Video/Video.tsx',
 ("className={classNames(className, styles['video'],","className={classNames(className, styles['video'], 'video-container',"),
 ("<div className={styles['title']}>","<div className={classNames(styles['title'], 'title-container')}>"),
 ("""                            <span className={styles['upcoming']}>{t('UPCOMING')}</span>
                            :
                            null
                    }
""","""                            <span className={styles['upcoming']}>{t('UPCOMING')}</span>
                            :
                            null
                    }
                    {
                        deepLinks ?
                            <button
                                type={'button'}
                                tabIndex={-1}
                                className={classNames('mystremio-watched-pill', { 'active': watched })}
                                title={watched ? t('CTX_MARK_NON_WATCHED') : t('CTX_MARK_WATCHED')}
                                onClick={handleToggleWatched}
                            >
                                <Icon name={'eye'} />
                                {t('WATCHED')}
                            </button>
                            :
                            null
                    }
"""),
 ("releasedLabel, scheduled, minutesLeft, upcoming, t]);","releasedLabel, scheduled, minutesLeft, upcoming, deepLinks, handleToggleWatched, t]);"))
# Subtitle look: keep the user's own style on styled (ASS) subtitles, and send it again
# after each load and track change, because mpv or a script may have reset it meanwhile.
video='node_modules/@stremio/stremio-video/src/ShellVideo/ShellVideo.js'
p=os.path.realpath(f'{root}/{video}'); original=open(p).read(); os.unlink(p); open(p,'w').write(original) # leave pnpm's shared copy alone
send="ipc.send('mpv-set-prop', [stremioToMPVProps[propName], "
edit(video,
 ("var stremioToMPVProps = {","var lastSubtitleStyle = {};\n\nvar stremioToMPVProps = {"),
 ("assSubtitlesStylingEnabled ? 'no' : 'strip'","assSubtitlesStylingEnabled ? 'force' : 'strip'"),
 ("    function command(commandName, commandArgs) {","""    function sendSubtitleStyle(name, value) {
        lastSubtitleStyle[name] = value;
        if (props.assSubtitlesStylingActive && name === 'sub-scale') value = 1;
        if (props.assSubtitlesStylingActive && name === 'sub-pos') value = 100;
        ipc.send('mpv-set-prop', [name, value]);
    }
    function replaySubtitleStyle() {
        Object.keys(lastSubtitleStyle).forEach(function (name) {
            sendSubtitleStyle(name, lastSubtitleStyle[name]);
        });
    }
    function command(commandName, commandArgs) {"""),
 (send+"props.assSubtitlesStylingActive ? 1 : propValue * SUBS_SCALE_FACTOR]);","sendSubtitleStyle(stremioToMPVProps[propName], propValue * SUBS_SCALE_FACTOR);"),
 (send+"props.assSubtitlesStylingActive ? 100 : 100 - propValue]);","sendSubtitleStyle(stremioToMPVProps[propName], 100 - propValue);"),
 ("            case 'subtitlesDelay': {\n                "+send+"propValue]);","            case 'subtitlesDelay': {\n                sendSubtitleStyle(stremioToMPVProps[propName], propValue);"),
 (send+"argb]);","sendSubtitleStyle(stremioToMPVProps[propName], argb);"),
 ("                        ipc.send('mpv-set-prop', ['speed', props.speed]);\n","                        ipc.send('mpv-set-prop', ['speed', props.speed]);\n                        replaySubtitleStyle();\n"),
 ("""                        events.emit('subtitlesTrackLoaded', propValue);""","""                        replaySubtitleStyle();
                        events.emit('subtitlesTrackLoaded', propValue);"""))
