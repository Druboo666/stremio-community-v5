-- interpolation.lua: smooth motion (the SVP feature of MyStremio and Stremio-Kai).
-- The work is done by libinterpolation inside the app, see macos/interpolation.
--
-- Messages: set-mode off|2x|60|display, set-engine auto|svpflow|mvtools,
--           set-quality fast|balanced|high, toggle, cycle-engine, status

local mp = require 'mp'
local options = require 'mp.options'

local o = {
  mode = 'off',
  engine = 'auto',
  quality = 'balanced',
  max_source_fps = 40,  -- 50/60 fps video is smooth already
  max_megapixels = 9,   -- up to 4K
  work_width = 2560,    -- larger pictures are shrunk to fit this first, 4K is too slow at full size
  work_height = 1440,
  threads = 0,          -- 0 = all
  cache_mb = 1024,
}
options.read_options(o, 'interpolation')

local LABEL = 'SVP'
local names = { svpflow = 'SVPflow', mvtools = 'MVTools' }
local order = { 'svpflow', 'mvtools' }
local last_mode = o.mode ~= 'off' and o.mode or '2x'
local failed, active, quality = {}, nil, o.quality
local dropped_before, lag_before, slow_checks = 0, 0, 0
local too_heavy = false  -- stopped for this video
local announced, announce_timer = false, nil

local function osd(text) mp.osd_message(text, 2.5) end

-- Names the engine once per video, after it had time to fail. `again` repeats it when the user changed something.
local function announce(again, reason)
  if announce_timer then announce_timer:kill() end
  if announced and not again then return end
  announce_timer = mp.add_periodic_timer(1, function()
    if mp.get_property_native('core-idle') and not mp.get_property_native('pause') then return end  -- still loading
    announce_timer:kill()
    if reason then
      osd('Smooth motion is not used: ' .. reason)
    elseif active then
      osd(('Smooth motion: %s, %s fps'):format(names[active.engine], active.fps)
        .. (o.engine == 'auto' and failed.svpflow and ' (SVPflow could not start)' or ''))
    else
      return
    end
    announced = true
  end)
end

local function publish()
  local text = 'off'
  if active then
    text = ('%s, %s fps'):format(names[active.engine], active.fps) .. (active.engine == 'mvtools' and ', ' .. quality or '')
  elseif o.mode ~= 'off' then
    text = 'waiting'
  end
  mp.set_property('user-data/interpolation', text)
end

local function remove()
  local vf, kept = mp.get_property_native('vf') or {}, {}
  for _, f in ipairs(vf) do if f.label ~= LABEL then kept[#kept + 1] = f end end
  if #kept ~= #vf then mp.set_property_native('vf', kept) end
  active = nil
  publish()
end

-- 23.976 and its multiples are fractions of 1001.
local function as_fraction(fps)
  local whole = math.floor(fps + 0.5)
  if math.abs(fps - whole) > 0.005 and math.abs(fps * 1.001 - whole) < 0.02 then return whole * 1000, 1001 end
  return math.floor(fps * 1000 + 0.5), 1000
end

local function target(source)
  if o.mode == '2x' then
    return as_fraction(source * 2)
  elseif o.mode == 'display' then
    local display = mp.get_property_number('display-fps') or mp.get_property_number('estimated-display-fps') or 60
    return as_fraction(math.min(display, 120))
  end
  local _, den = as_fraction(source)
  if den == 1001 then return 60000, 1001 end
  return 60000, 1000
end

-- Returns nil when interpolation should run, otherwise the reason it should not.
local function blocked()
  local source = mp.get_property_number('container-fps') or 0
  local w, h = mp.get_property_number('video-params/w'), mp.get_property_number('video-params/h')
  local track = mp.get_property_native('current-tracks/video')
  if not w or not h or (track and (track.image or track.albumart)) then return 'no video' end
  if source <= 1 then return 'unknown frame rate' end
  if source > o.max_source_fps then return 'the video already has a high frame rate' end
  if w % 2 == 1 or h % 2 == 1 then return ('the video has an odd size (%dx%d)'):format(w, h) end
  if w * h > o.max_megapixels * 1e6 then return 'the picture is too large' end
end

-- The size to work at, or nil when the picture is small enough already. Both sides stay even.
local function work_size()
  local w, h = mp.get_property_number('video-params/w'), mp.get_property_number('video-params/h')
  local scale = math.min(o.work_width / w, o.work_height / h)
  if scale >= 1 or scale <= 0 then return end  -- 0 = always full size
  return math.floor(w * scale / 2 + 0.5) * 2, math.floor(h * scale / 2 + 0.5) * 2
end

local function pick()
  if o.engine ~= 'auto' then return not failed[o.engine] and o.engine or nil end
  for _, e in ipairs(order) do if not failed[e] then return e end end
end

local function apply(quiet)
  if too_heavy then return end
  local reason = o.mode ~= 'off' and blocked()
  if o.mode == 'off' or reason then
    remove()
    if reason and reason ~= 'no video' then announce(not quiet, reason) elseif announce_timer then announce_timer:kill() end
    return
  end
  local engine = pick()
  if not engine then
    remove()
    if not quiet then osd('Smooth motion is not available in this build') end
    return
  end
  local num, den = target(mp.get_property_number('container-fps'))
  local profile = mp.get_property_native('user-data/profile-mode/content-kind') == 'anime' and 'anime' or 'film'
  local data = ('engine=%s;num=%d;den=%d;profile=%s;quality=%s;threads=%d;cache=%d')
    :format(engine, num, den, profile, quality, o.threads, o.cache_mb)
  local w, h = work_size()
  if w then data = ('%s;width=%d;height=%d'):format(data, w, h) end
  if active and active.data == data then return end

  local vf = {}
  for _, f in ipairs(mp.get_property_native('vf') or {}) do if f.label ~= LABEL then vf[#vf + 1] = f end end
  vf[#vf + 1] = {
    name = 'vapoursynth', label = LABEL, enabled = true,
    params = { file = 'builtin', ['buffered-frames'] = '4', ['concurrent-frames'] = '8', ['user-data'] = data },
  }
  active = { engine = engine, data = data, fps = (('%.3f'):format(num / den):gsub('%.?0+$', '')) }
  if not mp.set_property_native('vf', vf) then
    active, failed[engine] = nil, true
    return apply(quiet)
  end
  dropped_before, lag_before, slow_checks = mp.get_property_number('frame-drop-count', 0), 0, 0
  publish()
  announce(not quiet)
end

-- A chain that could not start is reported only in the log. Try the other engine, then give up.
mp.enable_messages('error')
mp.register_event('log-message', function(e)
  if not active or not (e.text:find('Script evaluation failed', 1, true) or e.text:find('initialize VapourSynth', 1, true)
      or e.text:find('load VapourSynth', 1, true)) then return end
  mp.msg.warn(names[active.engine] .. ' could not start')
  failed[active.engine] = true
  mp.add_timeout(0, function() remove(); apply(false) end)
end)

-- Nothing to judge while paused, hidden, seeking or waiting for a slow stream.
local function idle()
  local p = mp.get_property_native
  return p('user-data/window-hidden') == 'yes' or p('pause') or p('paused-for-cache') or p('seeking')
    or mp.get_property_number('demuxer-cache-duration', 9) < 0.3
end

-- Too slow for this Mac: lower the quality first, then stop for this video.
mp.add_periodic_timer(3, function()
  local dropped = mp.get_property_number('frame-drop-count', 0)
  local lag = mp.get_property_number('avsync', 0)  -- above 0 = the picture is behind the sound
  -- After a start or a seek mpv drops frames until the picture has caught up. That is not being too slow.
  local catching_up = lag > 0.1 and lag < lag_before - 0.3
  local behind = not catching_up and (lag > 0.5 or active and (dropped - dropped_before) / 3 > tonumber(active.fps) * 0.25)
  dropped_before, lag_before = dropped, lag
  if not active or idle() then
    slow_checks = 0
    return
  end
  slow_checks = behind and slow_checks + 1 or 0
  if slow_checks < 3 then return end
  slow_checks = 0
  if quality ~= 'fast' and active.engine == 'mvtools' then
    quality = 'fast'
    apply(true)
    osd('Smooth motion: switched to fast quality')
  else
    too_heavy = true
    remove()
    osd('Smooth motion stopped: this video is too heavy')
  end
end)

local function set_mode(mode, quiet)
  if mode ~= 'off' and mode ~= '2x' and mode ~= '60' and mode ~= 'display' then return end
  o.mode, quality, too_heavy = mode, o.quality, false
  if mode ~= 'off' then last_mode = mode end
  local loaded = mp.get_property('path') ~= nil
  apply(quiet or not loaded)
  if mode == 'off' and loaded and not quiet then osd('Smooth motion: off') end
end

local function set_engine(engine)
  if engine ~= 'auto' and not names[engine] then return end
  o.engine, failed, too_heavy = engine, {}, false
  apply(mp.get_property('path') == nil)
end

local function status()
  local reason = o.mode ~= 'off' and not active and blocked()
  osd('Smooth motion: ' .. tostring(mp.get_property_native('user-data/interpolation')) .. (reason and ' (' .. reason .. ')' or ''))
end

mp.register_script_message('set-mode', set_mode)
mp.register_script_message('set-engine', set_engine)
mp.register_script_message('set-quality', function(q)
  if q ~= 'fast' and q ~= 'balanced' and q ~= 'high' then return end
  o.quality, quality, too_heavy = q, q, false
  apply(mp.get_property('path') == nil)
end)
mp.register_script_message('toggle', function() set_mode(o.mode == 'off' and last_mode or 'off') end)
mp.register_script_message('cycle-engine', function()
  set_engine((active and active.engine or o.engine) == 'mvtools' and 'svpflow' or 'mvtools')
  if not active then osd('Smooth motion engine: ' .. names[o.engine]) end
end)
mp.register_script_message('status', status)

mp.observe_property('user-data/profile-mode/content-kind', 'native', function() if active then apply(true) end end)
-- The Picture plugin and the audio/video resets replace the whole filter list.
mp.observe_property('vf', 'native', function(_, vf)
  if not active then return end
  for _, f in ipairs(vf or {}) do if f.label == LABEL then return end end
  active = nil
  apply(true)
end)
mp.register_event('video-reconfig', function() if not active and o.mode ~= 'off' then apply(true) end end)
-- Tear the chain down before the next video, as Stremio-Kai's svp_cleanup.lua does.
-- One video that an engine cannot handle must not rule it out for the next.
mp.add_hook('on_unload', 50, function()
  remove()
  quality, too_heavy, failed, announced = o.quality, false, {}, false
  if announce_timer then announce_timer:kill() end
end)
publish()
