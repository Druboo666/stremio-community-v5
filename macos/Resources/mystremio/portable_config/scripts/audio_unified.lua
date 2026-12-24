-- audio_unified.lua: loudness normalization and digital passthrough.
-- macOS port of MyStremio's script. Messages:
--   cinema-audio-toggle [on|off], cinema-audio-on, cinema-audio-off
--   toggle [on|off], audio-passthrough-toggle, audio-status

local mp = require 'mp'

local o = {
  passthrough_spdif = 'ac3,eac3,dts,dts-hd,truehd',
  cinema_filter = '@CINEMA:lavfi=[loudnorm=I=-16:TP=-1.5:LRA=20]',
  anime_filter = '@ANIME:lavfi=[loudnorm=I=-16:TP=-1.5:LRA=15]',
}
require('mp.options').read_options(o, 'audio_hub')

local cinema, passthrough = false, false

local function osd(text)
  if mp.get_property('path') then mp.osd_message(text) end
end

local function device()
  local name = mp.get_property('audio-device') or 'auto'
  for _, d in ipairs(mp.get_property_native('audio-device-list') or {}) do
    if d.name == name and name ~= 'auto' then return d.description or d.name end
  end
  return 'System default'
end

local function publish()
  local p = mp.get_property_native('audio-out-params') or mp.get_property_native('audio-params') or {}
  mp.set_property('user-data/audio-layout', tostring(p['hr-channels'] or p.channels or '?'))
  mp.set_property('user-data/audio-codec', mp.get_property('audio-codec-name') or 'none')
  mp.set_property('user-data/audio-device-name', device())
end

local function has_filter(label)
  for _, f in ipairs(mp.get_property_native('af') or {}) do
    if f.label == label then return true end
  end
  return false
end

local function apply()
  local want
  if cinema and not passthrough then
    want = mp.get_property_native('user-data/profile-mode/content-kind') == 'anime' and 'ANIME' or 'CINEMA'
  end
  for _, label in ipairs({ 'CINEMA', 'ANIME' }) do
    if label ~= want and has_filter(label) then mp.commandv('af', 'remove', '@' .. label) end
  end
  if want and not has_filter(want) then
    mp.commandv('af', 'add', want == 'ANIME' and o.anime_filter or o.cinema_filter)
  end
  mp.set_property('user-data/audio-profile', passthrough and 'PASSTHROUGH' or want or 'OFF')
end

local function wanted(value, current)
  if value == 'on' then return true end
  if value == 'off' then return false end
  return not current
end

local function set_cinema(value)
  cinema = wanted(value, cinema)
  apply()
  osd('Cinema audio: ' .. (cinema and 'on' or 'off'))
end

-- CoreAudio switches to exclusive mode by itself, and mpv falls back to PCM
-- when the output device cannot take the format.
local function set_passthrough(value)
  passthrough = wanted(value, passthrough)
  mp.set_property('audio-spdif', passthrough and o.passthrough_spdif or '')
  apply()
  osd('Audio passthrough: ' .. (passthrough and 'on' or 'off'))
end

mp.register_script_message('cinema-audio-toggle', set_cinema)
mp.register_script_message('cinema-audio-on', function() set_cinema('on') end)
mp.register_script_message('cinema-audio-off', function() set_cinema('off') end)
mp.register_script_message('toggle', set_passthrough)
mp.register_script_message('audio-passthrough-toggle', set_passthrough)
mp.register_script_message('audio-status', function()
  publish()
  osd(('Audio: %s | %s | %s'):format(mp.get_property_native('user-data/audio-codec', ''),
    mp.get_property_native('user-data/audio-layout', ''), device()))
end)

mp.observe_property('user-data/profile-mode/content-kind', 'string', apply)
mp.observe_property('audio-out-params', 'native', publish)
mp.observe_property('audio-device', 'string', publish)
