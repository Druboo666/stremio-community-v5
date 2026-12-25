// Lets MyStremio's scripts ask the home page for more of a row.

import { useEffect, useReducer } from 'react';

const NAMES = ['__mystremioBoardRequestRender', '__mystremioBoardLoadNextPage', '__mystremioBoardLoadVisibleRange'];

const useBoardBridge = (loadRange: (range: { start: number, end: number }) => void, loadNextPage: (index: number) => void) => {
    const [, refresh] = useReducer((count: number) => count + 1, 0);
    useEffect(() => {
        const target = window as any;
        target.__mystremioBoardRequestRender = refresh;
        target.__mystremioBoardLoadNextPage = loadNextPage;
        target.__mystremioBoardLoadVisibleRange = (range?: { start: number, end: number }) => loadRange(range || { start: 0, end: 4 });
        return () => NAMES.forEach((name) => delete target[name]);
    }, [loadRange, loadNextPage]);
};

export default useBoardBridge;
