// The settings rows Stremio 5 had. MyStremio's scripts and themes find them by
// these exact class names, so they stay fixed here (styles in mystremio.less).

import React, { useEffect, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import classnames from 'classnames';
import Icon from '@stremio/stremio-icons/react';
import { Button } from 'stremio/components';
import '../mystremio.less';

export const Section = ({ id, children }: { id: string, children: React.ReactNode }) => (
    <div className={'sections-container-ZaZpD mystremio-settings'}>
        <div id={id}>
            <div className={'section-mystremio'}>
                {children}
            </div>
        </div>
    </div>
);

export const Category = ({ icon, label, children }: { icon: string, label: string, children: React.ReactNode }) => (
    <div className={'category-GP0hI'}>
        <div className={'heading-XePFl'}>
            <Icon className={'icon-oZoyV'} name={icon} />
            <div className={'label-N_O2v'}>{label}</div>
        </div>
        {children}
    </div>
);

export const Option = ({ className, label, children }: { className?: string, label: string, children: React.ReactNode }) => (
    <div className={classnames(className, 'option-vFOAS')}>
        <div className={'heading-dYMDt'}>
            <div className={'label-qI6Vh'}>{label}</div>
        </div>
        <div className={'content-P2T0i'}>{children}</div>
    </div>
);

type FoldoutProps = { summary: string, open: boolean, onToggle: () => void, children: React.ReactNode };

/** A button that opens a panel of rows under itself, above everything else on the page. */
export const Foldout = ({ summary, open, onToggle, children }: FoldoutProps) => {
    const rootRef = useRef<HTMLDivElement>(null);
    const panelRef = useRef<HTMLDivElement>(null);
    const [place, setPlace] = useState<{ top: number, left: number, width: number } | null>(null);

    useEffect(() => {
        if (!open) return;
        const onMouseDown = ({ target }: MouseEvent) => {
            if (!rootRef.current?.contains(target as Node) && !panelRef.current?.contains(target as Node)) onToggle();
        };
        const measure = () => {
            const rect = rootRef.current?.getBoundingClientRect();
            if (rect && rect.width > 0) {
                setPlace({ top: Math.round(rect.bottom + 2), left: Math.round(rect.left), width: Math.round(rect.width) });
            }
        };
        measure();
        document.addEventListener('mousedown', onMouseDown, true);
        window.addEventListener('resize', measure);
        window.addEventListener('scroll', measure, true);
        return () => {
            document.removeEventListener('mousedown', onMouseDown, true);
            window.removeEventListener('resize', measure);
            window.removeEventListener('scroll', measure, true);
        };
    }, [open, onToggle]);

    return (
        <div ref={rootRef} className={classnames('multiselect multiselect-menu-mystremio dropdown-wrap-u3iw_', { 'active': open })}>
            <Button className={'multiselect-button-mystremio'} tabIndex={0} aria-haspopup={true} aria-expanded={open} onClick={onToggle}>
                <div className={'label'}>{summary}</div>
                <Icon className={classnames('icon', { 'open': open })} name={'caret-down'} />
            </Button>
            {
                open && place && createPortal((
                    <div
                        ref={panelRef}
                        className={'custom-dropdown-panel-portal-lWlgi custom-dropdown-panel-fit-CLmUS'}
                        style={{ position: 'fixed', zIndex: 10000, ...place, maxHeight: `calc(100vh - ${place.top + 16}px)` }}
                    >
                        {children}
                    </div>
                ), document.body)
            }
        </div>
    );
};

export const PanelRow = ({ label, children }: { label: string, children: React.ReactNode }) => (
    <div className={'panel-toggle-row-br3pa'}>
        <span className={'panel-toggle-label-gZeuK'}>{label}</span>
        {children}
    </div>
);
