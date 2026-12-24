-- osd_unified.lua: hides and shows mpv's on-screen messages.
-- macOS port of MyStremio's script. Messages: toggle-visible, show-osd-info

local mp = require 'mp'
local hidden = false

local function set_hidden(value)
  hidden = value
  mp.set_property('user-data/osd-hidden', value and '1' or '0')
end

mp.register_script_message('toggle-visible', function()
  if hidden then
    set_hidden(false)
    mp.set_property_number('osd-level', 1)
    mp.osd_message('On-screen messages: on', 1.5)
  else
    set_hidden(true)
    mp.osd_message('On-screen messages: off', 1.5)
    mp.add_timeout(1.5, function()
      if hidden then mp.set_property_number('osd-level', 0) end
    end)
  end
end)

mp.register_script_message('show-osd-info', function()
  mp.commandv('script-binding', 'tech_panel/tech-panel-toggle')
end)

mp.register_event('start-file', function()
  if hidden then
    set_hidden(false)
    mp.set_property_number('osd-level', 1)
  end
end)
