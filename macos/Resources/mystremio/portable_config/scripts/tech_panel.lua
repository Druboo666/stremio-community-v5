-- tech_panel.lua: shows what mpv is doing with the current video.
-- macOS port of MyStremio's script. Binding: tech_panel/tech-panel-toggle

local mp = require 'mp'
local assdraw = require 'mp.assdraw'

local overlay = mp.create_osd_overlay('ass-events')
local visible, refresh_timer, hide_timer = false, nil, nil

local function gp(name, fallback)
  -- mpv returns user-data strings in quotes unless read as native values.
  local v = name:find('^user%-data/') and mp.get_property_native(name) or mp.get_property(name)
  if v == nil or v == '' then return fallback or '?' end
  return v
end

local function fps(name)
  local v = mp.get_property_number(name)
  return v and v > 0 and string.format('%.3f', v) or '?'
end

local function escape(s)
  return (tostring(s):gsub('\\', '/'):gsub('{', '('):gsub('}', ')'):gsub('\n', ' '))
end

local function shaders()
  local list = mp.get_property_native('glsl-shaders') or {}
  if #list == 0 then return 'none' end
  local names = {}
  for i = 1, math.min(#list, 3) do names[i] = list[i]:gsub('^.*/', '') end
  return table.concat(names, ' + ') .. (#list > 3 and string.format(' (+%d)', #list - 3) or '')
end

local function lines()
  local hdr = gp('user-data/profile-mode/content-hdr', 'SDR')
  local peak = gp('user-data/profile-mode/current-peak', '0')
  local cll = gp('user-data/profile-mode/max-cll', '0')
  return {
    { 'Video', ('%s  %sx%s'):format(gp('video-codec'), gp('width'), gp('height')) },
    { 'Decoding', gp('hwdec-current', 'no') == 'no' and 'software' or gp('hwdec-current') },
    { 'Frame rate', ('%s in, %s out, %s dropped'):format(fps('container-fps'), fps('estimated-vf-fps'), gp('frame-drop-count', '0')) },
    { 'Smooth motion', gp('user-data/interpolation', 'off') },
    { 'Colors', ('%s, %s, %s'):format(gp('video-params/primaries'), gp('video-params/gamma'), gp('video-params/colormatrix')) },
    { 'Range', hdr .. (peak ~= '0' and ', peak ' .. peak .. ' nits' or '') .. (cll ~= '0' and ', MaxCLL ' .. cll or '') },
    { 'Profile', gp('user-data/active-profile', 'none') },
    { 'Shader preset', gp('user-data/preset-name', 'none') },
    { 'Shaders', shaders() },
    { 'Audio', ('%s, %s, %s'):format(gp('user-data/audio-codec', gp('audio-codec-name', 'none')), gp('user-data/audio-layout'), gp('user-data/audio-device-name')) },
    { 'Audio profile', gp('user-data/audio-profile', 'OFF') },
    { 'Cache', ('%ss, %s'):format(math.floor(mp.get_property_number('demuxer-cache-duration', 0)), mp.get_property_osd('cache-speed') or '?') },
  }
end

local function refresh()
  local w, h = mp.get_osd_size()
  if not w or w <= 0 then return end
  overlay.res_x, overlay.res_y = w, h
  local size, text = math.max(14, math.floor(h / 40)), {}
  for _, l in ipairs(lines()) do text[#text + 1] = ('{\\b1}%s:{\\b0} %s'):format(l[1], escape(l[2])) end
  local ass = assdraw.ass_new()
  ass:new_event()
  ass:append(('{\\an8\\q2\\pos(%d,%d)\\fs%d\\bord%d\\shad0}'):format(w / 2, math.floor(h * 0.08), size, math.max(1, math.floor(size / 14))))
  ass:append(table.concat(text, '\\N'))
  overlay.data = ass.text
  overlay:update()
end

local function hide()
  if refresh_timer then refresh_timer:kill() end
  if hide_timer then hide_timer:kill() end
  refresh_timer, hide_timer, visible = nil, nil, false
  overlay:remove()
end

mp.add_key_binding(nil, 'tech-panel-toggle', function()
  if visible then return hide() end
  if not mp.get_property('path') then return end
  visible = true
  refresh()
  refresh_timer = mp.add_periodic_timer(0.5, refresh)
  hide_timer = mp.add_timeout(10, hide)
end)
mp.register_event('end-file', function() if visible then hide() end end)
