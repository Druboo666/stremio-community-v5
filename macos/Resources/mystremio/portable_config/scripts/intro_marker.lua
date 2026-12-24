-- intro_marker.lua: remembers where a video's intro ends and skips to it next time.
-- macOS port of MyStremio's script. Messages: toggle-intro (mark or clear), toggle-intro on|off (whole feature)
-- Marks are stored in script-opts/intro_marks.json.

local mp = require 'mp'
local utils = require 'mp.utils'

local enabled = true
local file = mp.command_native({ 'expand-path', '~~/script-opts/intro_marks.json' })

local function load_marks()
  local f = io.open(file, 'r')
  if not f then return {} end
  local marks = utils.parse_json(f:read('*a') or '')
  f:close()
  return type(marks) == 'table' and marks or {}
end

local function save_marks(marks)
  local text = utils.format_json(marks)
  local f = text and io.open(file, 'w')
  if not f then return false end
  f:write(text, '\n')
  f:close()
  return true
end

-- Without the query, which can hold access tokens and changes between sessions.
local function key()
  local path = mp.get_property('path') or ''
  return (path:gsub('%?.*$', ''):gsub('^https?://127%.0%.0%.1:%d+/', 'stremio://'))
end

local function clock(t)
  t = math.floor(t)
  return string.format('%02d:%02d', math.floor(t / 60), t % 60)
end

mp.register_script_message('toggle-intro', function(value)
  if value == 'on' or value == 'off' then
    enabled = value == 'on'
    return
  end
  local k, t = key(), mp.get_property_number('time-pos', 0)
  if k == '' then return end
  local marks = load_marks()
  if marks[k] and marks[k].intro_end then
    marks[k] = nil
    mp.osd_message(save_marks(marks) and 'Intro mark cleared' or 'Could not save the intro mark')
  elseif t > 0 then
    marks[k] = { intro_end = t }
    mp.osd_message(save_marks(marks) and 'Intro ends at ' .. clock(t) or 'Could not save the intro mark')
  end
end)

mp.register_event('file-loaded', function()
  local mark = enabled and load_marks()[key()]
  local stop = type(mark) == 'table' and tonumber(mark.intro_end)
  -- Only from the start: resuming in the middle must not jump.
  if stop and mp.get_property_number('time-pos', 0) < 2 and stop < mp.get_property_number('duration', 0) then
    mp.commandv('seek', stop, 'absolute+exact')
    mp.osd_message('Intro skipped')
  end
end)
