// The player shortcuts of MyStremio's mpv scripts (portable_config/input.conf).

import React from 'react';
import Combos from 'stremio/components/ShortcutsGroup/Combos';
import { Group, Row } from 'stremio/routes/Settings/components';

const SHORTCUTS: [string, string[]][] = [
    ['Cycle Playback Profile Mode', ['Ctrl', '⌥', 'Shift', 'L']],
    ['Force Anime Profile', ['Ctrl', '⌥', 'Shift', '1']],
    ['Force Movie Profile', ['Ctrl', '⌥', 'Shift', '2']],
    ['Force TV Show Profile', ['Ctrl', '⌥', 'Shift', '3']],
    ['Force Auto Profile', ['Ctrl', '⌥', 'Shift', '4']],
    ['Toggle Custom OSD Overlay', ['Ctrl', '⌥', 'Shift', 'O']],
    ['Toggle Tech Info Panel', ['Ctrl', '⌥', 'Shift', 'T']],
    ['Next Shader Preset', ['Ctrl', '⌥', 'Shift', 'N']],
    ['Previous Shader Preset', ['Ctrl', '⌥', 'Shift', 'B']],
    ['Show Shader Status', ['Ctrl', '⌥', 'Shift', 'F11']],
    ['Clear GLSL Shaders', ['Ctrl', '⌥', 'Shift', '0']],
    ['Toggle Smooth Motion', ['Ctrl', '⌥', 'Shift', 'F10']],
    ['Switch Smooth Motion Engine', ['Ctrl', '⌥', 'Shift', 'F8']],
    ['Show Smooth Motion Status', ['Ctrl', '⌥', 'Shift', 'F9']],
    ['Bit-Perfect Audio Passthrough', ['Ctrl', '⌥', 'Shift', 'X']],
    ['Toggle Smart Intro Marker', ['Ctrl', '⌥', 'Shift', 'K']],
    ['Perform Smart Intro / Outro Skip', ['Tab']],
    ['Cycle Subtitle Filter Mode', ['Ctrl', 'Shift', 'G']],
    ['Toggle Cinema Audio Booster', ['Ctrl', '⌥', 'Shift', 'F1']],
];

const MyStremioShortcuts = () => (
    <Group title={'MyStremio & MPV'}>
        {SHORTCUTS.map(([label, keys]) => (
            <Row key={label} label={label} variant={'keys'}>
                <Combos combos={[keys]} />
            </Row>
        ))}
    </Group>
);

export default MyStremioShortcuts;
