-- subs_unified.lua: cycles subtitle modes (auto, preferred language, forced, off).
-- macOS port of MyStremio's script. Message: cycle-mode. Options: script-opts/smart_subs.conf
-- The interface picks the subtitles when a video opens, so nothing is changed until the shortcut is used.

local mp = require 'mp'

local o = {
  preferred_langs = 'eng,en',
  auto_prefer_forced = true,
  avoid = 'kara,romaji,lyric,song,opening,ending,signs only,ncop,nced,commentary,sdh,hearing impaired',
  prefer = 'full,dialog,english',
  signs = 'signs,songs',
  set_secondary_signs = true,
}
require('mp.options').read_options(o, 'smart_subs')

local modes = { 'auto', 'language', 'forced', 'off' }
local current = 1

local function has(list, text)
  for word in list:gmatch('[^,]+') do
    if text:find(word, 1, true) then return true end
  end
  return false
end

local function preferred(lang)
  for l in o.preferred_langs:gmatch('[^,%s]+') do
    if lang == l:lower() then return true end
  end
  return false
end

local function pick(mode)
  local best, best_score, signs
  for _, t in ipairs(mp.get_property_native('track-list') or {}) do
    if t.type == 'sub' then
      local title, lang = (t.title or ''):lower(), (t.lang or ''):lower()
      local score = 0
      if has(o.avoid, title) then score = score - 50 end
      if has(o.prefer, title) then score = score + 10 end
      if t.default then score = score + 5 end
      if preferred(lang) then score = score + 30 elseif mode == 'language' then score = score - 100 end
      if mode == 'forced' then
        score = score + (t.forced and 100 or -20)
      elseif t.forced and o.auto_prefer_forced then
        score = score + 40
      end
      if not best or score > best_score then best, best_score = t.id, score end
      if not signs and has(o.signs, title) then signs = t.id end
    end
  end
  return best, signs
end

local function apply(mode)
  if mode == 'off' then
    mp.set_property('sid', 'no')
    mp.set_property('secondary-sid', 'no')
    return mp.osd_message('Subtitles: off')
  end
  local sid, signs = pick(mode)
  if not sid then return mp.osd_message('Subtitles: none in this video') end
  mp.set_property('secondary-sid', 'no')
  mp.set_property_number('sid', sid)
  if o.set_secondary_signs and signs and signs ~= sid then mp.set_property_number('secondary-sid', signs) end
  mp.osd_message('Subtitles: ' .. mode)
end

mp.register_script_message('cycle-mode', function()
  current = current % #modes + 1
  apply(modes[current])
end)
mp.register_event('start-file', function() current = 1 end)
