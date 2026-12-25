// MyStremio's rotating banner on the home page.

import React, { useEffect } from 'react';
import classnames from 'classnames';
import { HeroTitle, navigateToTitle } from './titles';
import useHeroEnabled from './useHeroEnabled';
import useHeroTitles from './useHeroTitles';
import '../mystremio.less';

const details = ({ year, duration, seasons }: HeroTitle) => {
    return [year, duration, seasons].filter((text) => text && text !== 'Unknown');
};

const Hero = () => {
    const { titles, title, index, ready, rotating, fading, show, step, toggleRotating } = useHeroTitles();

    useEffect(() => {
        (window as any).__MYSTREMIO_REACT_HERO__ = true;
        return () => {
            delete (window as any).__MYSTREMIO_REACT_HERO__;
        };
    }, []);

    const shown = ready && title !== null;
    const open = (event: React.MouseEvent) => {
        event.stopPropagation();
        if (title) navigateToTitle(title);
    };

    return (
        <div className={'hero-row-MReGl'}>
            <div className={'mystremio-hero-slot hero-slot-szdy9'} data-state={shown ? 'ready' : 'loading'}>
                {
                    !shown &&
                        <div className={'mystremio-hero-slot-loader hero-slot-loader-defhU'} aria-hidden={true}>
                            <div className={'mystremio-hero-slot-spinner hero-slot-spinner-PmL7q'} />
                        </div>
                }
                {
                    title &&
                        <div className={'hero-container hero-container-fUAsb'}>
                            <div className={classnames('hero-image-stack-FF4jn', { 'hero-layer-fading-Zv0wf': fading })}>
                                <img
                                    className={classnames('hero-image', 'hero-image-Lgzo2', { 'hero-image-fading-CcMHc': fading })}
                                    src={title.background}
                                    alt={title.title}
                                    decoding={'async'}
                                />
                            </div>
                            <div className={classnames('hero-overlay', 'hero-overlay-eeXbe', { 'hero-layer-fading-Zv0wf': fading })}>
                                <div className={'hero-copy-WQBGB'}>
                                    <img className={'hero-overlay-image'} src={title.logo} alt={title.title} decoding={'async'} />
                                    <p className={'hero-overlay-description'}>{title.description}</p>
                                    <div className={'hero-overlay-info'}>
                                        {details(title).map((text) => <p key={text}>{text}</p>)}
                                        {
                                            title.rating && title.rating !== 'na' &&
                                                <p className={'rating-item-weUdE'}>
                                                    <span className={'rating-text-NjSjq'}>{`⭐ ${title.rating}/10`}</span>
                                                </p>
                                        }
                                    </div>
                                    <div className={'hero-overlay-actions hero-overlay-actions-lAN6S'}>
                                        <button type={'button'} className={'hero-overlay-button-watch'} onClick={open}>
                                            <span className={'play-icon'} aria-hidden={true}>▶</span>Watch Now
                                        </button>
                                        <button type={'button'} className={'hero-overlay-button'} onClick={open}>
                                            <span className={'info-icon'} aria-hidden={true}>ⓘ</span>More Info
                                        </button>
                                    </div>
                                </div>
                            </div>
                            <div className={'hero-controls'}>
                                <button type={'button'} className={'hero-control-btn'} onClick={toggleRotating}>{rotating ? 'Pause' : 'Play'}</button>
                                <button type={'button'} className={'hero-control-btn'} aria-label={'Previous title'} onClick={() => step(-1)}>◀</button>
                                <button type={'button'} className={'hero-control-btn'} aria-label={'Next title'} onClick={() => step(1)}>▶</button>
                            </div>
                            <div className={'hero-indicators'}>
                                {titles.map(({ id, title }, i) => (
                                    <button
                                        key={id}
                                        type={'button'}
                                        className={classnames('hero-indicator', { 'active': i === index })}
                                        aria-label={`Show ${title}`}
                                        onClick={() => show(i)}
                                    />
                                ))}
                            </div>
                        </div>
                }
            </div>
        </div>
    );
};

export { Hero, useHeroEnabled };
