-- profile_mode.lua: picks the anime / movie / tv profile from mpv.conf for each video.
-- macOS port of MyStremio's script. Messages: toggle-mode, set <auto|anime|movie|tv>
-- Publishes user-data/profile-mode/* for tech_panel and audio_unified.

local mp = require 'mp'
local mode = 'auto'

local function gp(name, fallback)
  local v = mp.get_property(name)
  if v == nil or v == '' then return fallback end
  return v
end

local function content_is_hdr()
  local vp = mp.get_property_native('video-params') or {}
  local trc = tostring(vp.gamma or ''):lower()
  local prim = tostring(vp.primaries or ''):lower()

  -- common HDR transfers
  local hdr_trc = (trc == 'pq' or trc == 'smpte2084' or trc == 'st2084' or trc == 'hlg')
  local wide = (prim == 'bt.2020' or prim == 'rec2020' or prim == 'bt2020')

  -- max-luma heuristic as extra signal (works even when metadata is incomplete)
  local max_luma = vp['max-luma']
  local max_ok = (type(max_luma) == 'number' and max_luma > 203)

  return (hdr_trc and wide) or max_ok
end

local function content_peak_maxcll()
  local vp = mp.get_property_native('video-params') or {}
  -- mpv >= 0.38 exposes HDR metadata under video-params/hdr-metadata
  local hm = vp['hdr-metadata']
  if type(hm) == 'table' then
    local v = hm['max-cll'] or hm['max_cll'] or hm['maxCLL']
    v = tonumber(v)
    if v and v > 0 then return v end
  end
  -- older builds may expose it directly (rare)
  local direct = tonumber(vp['max-cll'] or vp['max_cll'] or mp.get_property_number('video-params/max-cll', 0))
  if direct and direct > 0 then return direct end
  return nil
end

local function detect_anime_auto()
  local title = tostring(gp('media-title', '')):lower()
  local path = tostring(gp('path', '')):lower()
  local filename = tostring(gp('filename', '')):lower()
  local blob = (title .. ' ' .. path .. ' ' .. filename)
    :gsub('%%(%x%x)', function(h) return string.char(tonumber(h, 16)) end):lower()

  -- High confidence anime distribution & release group tags
  local anime_tags = {
    'subsplease', 'erai%-raws', 'horriblesubs', 'crunchyroll', 'funimation',
    'anime', 'ani%-cli', 'tokyotosho', 'nyaa', 'animestudio', 'coalgirls'
  }
  for _, tag in ipairs(anime_tags) do
    if blob:match('%f[%w]' .. tag .. '%f[%W]') then return true end
  end
  -- These names are also found in ordinary titles ("Judas", "The Passenger"), so only [name] counts.
  local groups = {
    'judas', 'commie', 'asw', 'chyu', 'kamy', 'scy', 'pas', 'doki',
    'golumpa', 'hatsuyuki', 'mezashite', 'reinforce'
  }
  for _, tag in ipairs(groups) do
    if blob:find('[' .. tag .. ']', 1, true) then return true end
  end

  -- Check track and chapter properties
  local tracks = mp.get_property_native('track-list') or {}
  local primary_audio_japanese = false
  local has_anime_sub_keyword = false
  local has_ass = false

  local function has_kw(s)
    s = tostring(s or ''):lower()
    if s:find('signs',1,true) or s:find('songs',1,true) or s:find('kara',1,true) or s:find('romaji',1,true) or s:find('typeset',1,true) then return true end
    if s:match('%f[%a]op%f[%A]') or s:match('%f[%a]ed%f[%A]') or s:find('opening',1,true) or s:find('ending',1,true) then return true end
    return false
  end

  for _, t in ipairs(tracks) do
    if type(t) == 'table' then
      if t['type'] == 'audio' and (t['selected'] == true or t['main-selection'] == true or t['default'] == true) then
        local lang = tostring(t['lang'] or ''):lower()
        if lang == 'ja' or lang == 'jpn' or lang == 'jp' then
          primary_audio_japanese = true
        end
      end
      if t['type'] == 'sub' then
        local codec = tostring(t['codec'] or ''):lower()
        local t_title = t['title']
        local ext = tostring(t['external-filename'] or ''):lower()
        if codec == 'ass' or codec == 'ssa' or ext:match('%.ass$') or ext:match('%.ssa$') then
          has_ass = true
        end
        if has_kw(t_title) then
          has_anime_sub_keyword = true
        end
      end
    end
  end

  local chapters = mp.get_property_native('chapter-list') or {}
  for _, c in ipairs(chapters) do
    if type(c) == 'table' and has_kw(c['title']) then
      has_anime_sub_keyword = true
    end
  end

  -- Japanese audio with anime-length duration (<= 45 mins)
  local dur = mp.get_property_number('duration', 0) or 0
  if primary_audio_japanese and dur > 0 and dur <= 45*60 then
    return true
  end

  -- ASS subtitle combined with anime-specific sub/chapter cues (OP/ED/Karaoke/Signs/Songs)
  if has_ass and has_anime_sub_keyword then
    return true
  end

  -- Primary Japanese audio with styled ASS subtitles
  if primary_audio_japanese and has_ass then
    return true
  end

  return false
end

local function detect_tv_auto()
  local title = tostring(gp('media-title', '')):lower()
  local path = tostring(gp('path', '')):lower()
  local filename = tostring(gp('filename', '')):lower()
  local blob = title .. ' ' .. path .. ' ' .. filename

  -- Common TV episode patterns (S01E02, 1x02, Season 1 Episode 2, Ep 12)
  if blob:match('%f[%w]s%d%d?e%d%d?%d?') then return true end
  if blob:match('%f[%a]season%s*%d+') and blob:match('%f[%a]episode%s*%d+') then return true end
  if blob:match('%f[%a]episode%s*%d+') or blob:match('%f[%a]ep%s*%d+') then return true end
  if blob:match('%f[%w]%d%d?x%d%d%f[%W]') then return true end  -- not 1920x1080

  -- Stremio / web stream hints
  if blob:find('stremio://', 1, true) and (blob:find('/series', 1, true) or blob:find('series', 1, true)) then
    return true
  end

  -- Duration heuristic for TV episodes (<= 75 mins)
  local dur = mp.get_property_number('duration', 0) or 0
  if dur > 0 and dur <= 75*60 then return true end

  return false
end

local function kind()
  if mode ~= 'auto' then return mode end
  if detect_anime_auto() then return 'anime' end
  if detect_tv_auto() then return 'tv' end
  return 'movie'
end

local applied
local changed = {}  -- what the profiles of this video replaced: name -> { before, after }

-- Without this, an HDR video's settings would stay on for the SDR video after it.
local function restore()
  for name, v in pairs(changed) do
    if mp.get_property(name) == v[2] then mp.set_property(name, v[1]) end  -- otherwise changed since then
  end
  changed = {}
end

local function apply_profile(name)
  local before = {}
  for _, p in ipairs(mp.get_property_native('profile-list') or {}) do
    if p.name == name then
      for _, o in ipairs(p.options or {}) do before[o.key] = mp.get_property(o.key) end
    end
  end
  mp.commandv('apply-profile', name)
  for key, value in pairs(before) do
    changed[key] = { changed[key] and changed[key][1] or value, mp.get_property(key) }
  end
end

local function evaluate()
  local tracks = mp.get_property_native('track-list') or {}
  local vp = mp.get_property_native('video-params')
  if #tracks == 0 or type(vp) ~= 'table' then return end

  local k, hdr = kind(), content_is_hdr()
  local names
  if k == 'anime' then
    local old = (vp.h or 0) > 0 and vp.h <= 576 and gp('file-format', ''):lower():find('mpeg', 1, true)
    names = { old and 'anime-old' or hdr and 'anime-hdr' or 'anime-sdr' }
  else
    names = hdr and { k, 'hdr' } or { 'sdr', k }
  end

  local peak = tonumber(vp['max-luma']) or 0
  mp.set_property('user-data/profile-mode/content-kind', k)
  mp.set_property('user-data/profile-mode/content-hdr', hdr and 'HDR' or 'SDR')
  mp.set_property('user-data/profile-mode/current-peak', tostring(math.floor(peak + 0.5)))
  mp.set_property('user-data/profile-mode/max-cll', tostring(content_peak_maxcll() or 0))
  mp.set_property('user-data/active-profile', k .. '/' .. (hdr and 'HDR' or 'SDR') .. ' (' .. mode .. ')')

  local key = table.concat(names, '+')
  if key ~= applied then
    applied = key
    restore()
    for _, n in ipairs(names) do apply_profile(n) end
  end
end

local function set_mode(new)
  new = tostring(new or ''):lower()
  if new ~= 'anime' and new ~= 'movie' and new ~= 'tv' and new ~= 'auto' then return end
  mode = new
  evaluate()
  if mp.get_property('path') then mp.osd_message('Profile mode: ' .. mode, 1.5) end
end

local following = { auto = 'anime', anime = 'movie', movie = 'tv', tv = 'auto' }
mp.register_script_message('set', set_mode)
mp.register_script_message('toggle-mode', function() set_mode(following[mode]) end)

mp.register_event('start-file', function() applied = nil end)
mp.observe_property('video-params', 'native', evaluate)
mp.observe_property('track-list/count', 'number', evaluate)
