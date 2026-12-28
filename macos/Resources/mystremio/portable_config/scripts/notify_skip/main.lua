-- notify_skip.lua
-- Simplified intro/outro skipping with chapter priority and silence detection fallback
-- Streamlined to two-mode system

-- Set up package path for button infrastructure
local script_dir = debug.getinfo(1, 'S').source:match('@(.*/)') or './'
package.path = script_dir .. '?.lua;' .. package.path

-- Initialize button infrastructure globals first
local mp = require 'mp'

-- Safety: lavfi blackdetect on HW-decoded (d3d11) frames has been seen to crash mpv on some streams.
-- We disable blackdetect when HWDEC is active or when VapourSynth (SVP) is in the vf chain.
local function _blackdetect_safe_to_enable()
    local hw = mp.get_property('hwdec-current', '')
    if hw and hw ~= '' and hw ~= 'no' then
        -- d3d11va-copy (and similar *copy modes) keep frames in system memory, lavfi is generally safe
        if tostring(hw):lower():find('copy', 1, true) then
            -- allow
        else
            return false, 'hwdec-active:'..hw
        end
    end
    local vf = mp.get_property('vf', '') or ''
    if vf:find('vapoursynth', 1, true) then
        return false, 'vapoursynth-active'
    end
    -- The filter needs every frame converted on the CPU. In 4K that takes two cores and playback stutters.
    local w, h = mp.get_property_number('video-params/w', 0), mp.get_property_number('video-params/h', 0)
    if w * h > 1920 * 1200 then
        return false, 'large-picture'
    end
    return true, ''
end

local opt = require 'mp.options'
local msg = require 'mp.msg'

local config = {
	opacity = {tooltip = 1, controls = 0},
	refine = {},
	font = mp.get_property('options/osd-font') or 'mpv-osd',
}
local options = {
	controls_size = 32,
	controls_margin = 8,
	text_border = 1.2,
	font_bold = false,
	flash_duration = 1000,
	animation_duration = 100,
}
local fg = 'FFFFFF'
local bg = '000000'
local display = {width = 1920, height = 1080, initialized = false}
display = {width = 1920, height = 1080, initialized = false}

-- Initialize button infrastructure state
button_state = {
	render_timer = nil,
	render_last_time = 0,
	render_delay = 1/60,
	platform = mp.get_property('platform') or 'darwin',
	scale = 1,
	radius = 4,
	hidpi_scale = 1,
	fullormaxed = false,
	fullscreen = false,
	maximized = false,
}

-- Set global state for button infrastructure compatibility
state = button_state

-- Export global variables for other modules
_G.state = state
_G.config = config
_G.options = options
_G.display = display
_G.button_state = button_state
_G.fg = fg
_G.bg = bg

-- Load button infrastructure
assdraw = require('mp.assdraw')
opt = require('mp.options')
utils = require('mp.utils')
msg = require('mp.msg')
osd = mp.create_osd_overlay('ass-events')
require('lib/std')
require('lib/ass')
require('lib/utils')
Elements = require('elements/Elements')
local mp = require 'mp'
local options = require 'mp.options'

local opts = {
    auto_skip = false,
    skip_categories = "opening;ending;preview;recap",
    blackdetect_notify_args = "d=0.1:pic_th=0.98",
    blackdetect_skip_args = "d=0.5:pic_th=0.90:pix_th=0.10",
    silencedetect_notify_args = "n=-45dB:d=0.7",
    silencedetect_skip_args = "n=-30dB:d=1.0",
    show_notification = true,
    notification_duration = 30,
    filters_notification_duration = 5,
    min_skip_duration = 10,
    intro_time_window = 200,
    outro_time_window = 300,
    opening_patterns = "^OP$|^OP[0-9]+$|^Opening|Opening$|^Intro|Intro$|^Introduction$|^Theme Song$|^Main Theme$|^Title Sequence$|^Cold Open$|^Teaser$",
    ending_patterns = "^ED$|^ED[0-9]+$|^Ending|Ending$|^Outro|Outro$|^End Credits$|^Credits$|^Closing|Closing$|^Epilogue$|^End Theme$|^Closing Theme$",
    preview_patterns = "Preview|Next Episode|^Next Time|^Coming Up|^Next Week|^Trailer$",
    recap_patterns = "^Recap$|^Previously|Previously$|^Last Time|Last Time$|^Summary$|^Story So Far$"
}
options.read_options(opts, "notify_skip")

-- Build blackdetect graph that works with hwdec (d3d11/cuda/vulkan) by forcing hwdownload to system memory.
local function blackdetect_graph(args)
    -- Only prepend hwdownload when the *video frames* are actually HW surfaces.
    -- hwdec modes ending with '-copy' already download to system memory and must NOT use hwdownload.
    local hw = tostring(mp.get_property('hwdec-current','no') or 'no'):lower()
    if hw == '' or hw == 'no' or hw == 'none' then
        return 'blackdetect=' .. args
    end
    if hw:find('copy', 1, true) then
        return 'blackdetect=' .. args
    end

    local hwpf = mp.get_property_native('video-params/hw-pixelformat')
    local has_hwpf = (type(hwpf) == 'string' and hwpf ~= '' and hwpf ~= 'none')
    if has_hwpf then
        return 'hwdownload,format=nv12,blackdetect=' .. args
    end

    -- Fallback: treat common hwdec backends as HW surfaces.
    if hw:find('d3d11', 1, true) or hw:find('cuda', 1, true) or hw:find('vulkan', 1, true)
        or hw:find('vaapi', 1, true) or hw:find('videotoolbox', 1, true) then
        return 'hwdownload,format=nv12,blackdetect=' .. args
    end

    return 'blackdetect=' .. args
end



-- Initialize the skip notification button
local SkipNotificationButton = require('elements/SkipNotificationButton')
local skip_button = SkipNotificationButton:new()

-- State management
local state = {
    mode = "none", -- "chapter" or "silence"
    silence_active = false,
    blackframe_skip_active = false,
    skip_start_time = 0,
    intro_skipped = false,
    
    detection = {
        notification_active = false,
        skipping_active = false
    },

    ui = {
        overlay = nil,
        overlay_timer = nil,
        skip_suppression_timer = nil
    },

    observers = {
        blackdetect_notify = nil,
        silencedetect_notify = nil,
        silencedetect_skip = nil,
        blackdetect_skip = nil
    },

    cache = {
        skippable_chapters = nil
    },
    last_black_start = nil,
    black_segment_detected = false,
    detected_skip_end = nil,
    last_processed_silence_start = nil,
    last_processed_black_start = nil,
    is_seeking = false,
    seek_timeout = nil
}

-- Constants
local max_speed = 100
local normal_speed = 1
local skip_suppression_duration = 5
local intro_threshold = 60

-- Utility functions
function set_time(time) mp.set_property_number('time-pos', time) end
function get_time() return mp.get_property_native('time-pos') or 0 end
function set_speed(speed) mp.set_property('speed', speed) end
function set_pause(state) mp.set_property_bool('pause', state) end
function set_mute(state) mp.set_property_bool('mute', state) end

-- Chapter detection functions
function matches_chapter_pattern(title, category)
    local pattern_string = opts[category .. '_patterns']
    if not title or not pattern_string then return false end
    for pattern in string.gmatch(pattern_string, "([^|]+)") do
        -- Short names like OP, ED and End must be whole words: "THE WEDDING" is not an ending.
        if #pattern <= 3 and pattern:match('^%a+$') then pattern = '%f[%a]' .. pattern .. '%f[%A]' end
        if string.match(title, pattern) then return true end
    end
    return false
end

function calculate_chapter_duration(chapters, index)
    if index < #chapters then
        return chapters[index + 1].time - chapters[index].time
    else
        local duration = mp.get_property_native("duration")
        if duration then return duration - chapters[index].time end
    end
    return 0
end

function find_skip_chapters()
    local chapters = mp.get_property_native("chapter-list")
    if not chapters or #chapters == 0 then return {} end

    local titled_skip_chapters = {}
    local positional_skip_chapters = {}
    local categories = {}
    for category in string.gmatch(opts.skip_categories, "([^;]+)") do
        categories[category:lower():gsub("%s+", "")] = true
    end

    for i = 1, #chapters do
        local chapter = chapters[i]
        local duration = calculate_chapter_duration(chapters, i)
        local has_titled_match = false

        -- Check duration limit and start time limit for intros
        if duration > 0 and duration <= opts.intro_time_window then
            
            -- Check for titled chapters first
            for category_name, _ in pairs(categories) do
                if matches_chapter_pattern(chapter.title, category_name) then
                    table.insert(titled_skip_chapters, {
                        index = i, time = chapter.time, title = chapter.title,
                        category = category_name, duration = duration,
                    })
                    has_titled_match = true
                    break
                end
            end

            -- Check for positional chapters if no title match
            if not has_titled_match then
                if i <= 2 or i >= #chapters - 1 then
                    local positional_category = ""
                    if i <= math.ceil(#chapters / 2) then
                        -- Check start time limit for intro chapters
                        if chapter.time < opts.intro_time_window then
                            if categories["opening"] then positional_category = "opening" end
                        end
                    else
                        if categories["ending"] then positional_category = "ending" end
                    end

                    if positional_category ~= "" then
                        table.insert(positional_skip_chapters, {
                            index = i, time = chapter.time, title = chapter.title or ("Chapter " .. i),
                            category = positional_category, duration = duration,
                        })
                    end
                end
            end
        end
    end

    -- Prioritize titled chapters over positional ones
    if #titled_skip_chapters > 0 then
        return titled_skip_chapters
    else
        return positional_skip_chapters
    end
end

-- Filter management functions
function init_filter(property, label, name, params)
    local filters = mp.get_property_native(property) or {}
    local exists = false
    for _, f in ipairs(filters) do
        if f.label == label then
            exists = true
            break
        end
    end
    if not exists then
        -- Added switched off ("!"); set_filter_state turns it on when it is needed.
        local filter_string = "@" .. label .. ":!" .. name
        if params and params.graph then
            filter_string = filter_string .. "=[" .. params.graph .. "]"
        end
        mp.commandv(property, "add", filter_string)
    end
end

function set_filter_state(property, label, is_enabled)
    if is_enabled and label:find('blackdetect', 1, true) and not _blackdetect_safe_to_enable() then return end
    local filters = mp.get_property_native(property) or {}
    for i = #filters, 1, -1 do
        if filters[i].label == label then
            if filters[i].enabled ~= is_enabled then
                filters[i].enabled = is_enabled
                mp.set_property_native(property, filters)
            end
            return
        end
    end
end


function init_notification_filters()
    local ok, why = _blackdetect_safe_to_enable()
    if ok then
        init_filter('vf', 'blackdetect_notify', 'lavfi', { graph = blackdetect_graph(opts.blackdetect_notify_args) })
        mp.msg.verbose("blackdetect_notify initialized")
    else
        mp.msg.warn("blackdetect_notify disabled ("..tostring(why)..")")
        -- Ensure any existing filter is disabled to avoid crashes
        set_filter_state('vf', 'blackdetect_notify', false)
    end
    init_filter('af', 'silencedetect_notify', 'lavfi', { graph = 'silencedetect=' .. opts.silencedetect_notify_args })
    mp.msg.verbose("silencedetect_notify initialized")
end



function init_skipping_filters()
    init_filter('af', 'silencedetect_skip', 'lavfi', { graph = 'silencedetect=' .. opts.silencedetect_skip_args })
    mp.msg.verbose("silencedetect_skip initialized")

    local ok, why = _blackdetect_safe_to_enable()
    if ok then
        init_filter('vf', 'blackdetect_skip', 'lavfi', { graph = blackdetect_graph(opts.blackdetect_skip_args) })
        mp.msg.verbose("blackdetect_skip initialized")
    else
        mp.msg.warn("blackdetect_skip disabled ("..tostring(why)..")")
        set_filter_state('vf', 'blackdetect_skip', false)
    end

    -- Disable skip filters by default
    set_filter_state('af', 'silencedetect_skip', false)
    set_filter_state('vf', 'blackdetect_skip', false)
end



-- Dynamically disable blackdetect when it becomes unsafe (e.g. SVP/vapoursynth attaches later)
local function _update_blackdetect_safety()
    local ok, why = _blackdetect_safe_to_enable()
    if not ok then
        set_filter_state('vf', 'blackdetect_notify', false)
        set_filter_state('vf', 'blackdetect_skip', false)
        mp.msg.warn("blackdetect disabled at runtime ("..tostring(why)..")")
    end
end

mp.observe_property('vf', 'string', function() _update_blackdetect_safety() end)
mp.observe_property('hwdec-current', 'string', function() _update_blackdetect_safety() end)
-- Notification detection functions
function notification_trigger(name, value, source)
    mp.msg.verbose("=== NOTIFICATION DEBUG ===")
    mp.msg.verbose("state.detection.notification_active: " .. tostring(state.detection.notification_active))
    mp.msg.verbose("state.ui.skip_suppression_timer: " .. tostring(state.ui.skip_suppression_timer ~= nil))
    mp.msg.verbose("state.intro_skipped: " .. tostring(state.intro_skipped))
    mp.msg.verbose("state.is_seeking: " .. tostring(state.is_seeking))
    mp.msg.verbose("source: " .. source)
    mp.msg.verbose("value: " .. (value or "nil"))

    -- BLOCK during seeks to prevent corrupted metadata
    if state.is_seeking then
        mp.msg.verbose("BLOCKED: currently seeking")
        return
    end

    if not state.detection.notification_active or not value or value == '{}' then
        mp.msg.verbose("BLOCKED: detection not active or no value")
        return
    end
    if not string.match(value, 'lavfi%.black_start') and not string.match(value, 'lavfi%.silence_start') then
        mp.msg.verbose("BLOCKED: not a relevant event")
        return
    end

    -- NEW: Check if suppression is active OR intro already skipped
    if state.ui.skip_suppression_timer or state.intro_skipped then
        mp.msg.verbose("BLOCKED: suppression or intro_skipped")
        return
    end

    -- Parse event data and check for duplicates
    local event_data = {}
    for key, val in string.gmatch(value, '"([^"]+)":"([^"]*)"') do
        event_data[key] = val
    end

    -- Prevent duplicate event processing
    local should_process = false
    if source == "blackdetect" then
        local black_start = event_data['lavfi.black_start']
        if black_start and black_start ~= state.last_processed_black_start then
            state.last_processed_black_start = black_start
            should_process = true
            mp.msg.verbose("NEW black event: " .. black_start)
        end
    elseif source == "silencedetect" then
        local silence_start = event_data['lavfi.silence_start']
        if silence_start and silence_start ~= state.last_processed_silence_start then
            state.last_processed_silence_start = silence_start
            should_process = true
            mp.msg.verbose("NEW silence event: " .. silence_start)
        end
    end

    if not should_process then
        mp.msg.verbose("BLOCKED: duplicate event")
        return
    end

    -- Additional validation: ensure this represents a true scene transition
    -- Check if silence/black duration meets minimum requirements for actual transitions
    if source == "silencedetect" then
        local silence_end = event_data['lavfi.silence_end']
        local silence_duration = event_data['lavfi.silence_duration']
        if silence_end and silence_duration then
            local duration = tonumber(silence_duration)
            if duration and duration < 0.5 then  -- Allow shorter silences that were working before
                mp.msg.verbose("BLOCKED: silence too short (" .. duration .. "s)")
                return
            end
        end
    elseif source == "blackdetect" then
        local black_end = event_data['lavfi.black_end']
        if black_end then
            local black_start = event_data['lavfi.black_start']
            if black_start and black_end then
                local duration = tonumber(black_end) - tonumber(black_start)
                if duration and duration < 0.08 then  -- Allow the 0.1s duration that was working
                    mp.msg.verbose("BLOCKED: black frame too short (" .. duration .. "s)")
                    return
                end
            end
        end
    end

    local current_time = get_time()
    local duration = mp.get_property_native("duration") or 0
    local message = ""

    -- Determine message based on time window
    if current_time <= opts.intro_time_window then
        message = "Skip Opening"
    elseif duration > 0 and current_time >= (duration - opts.outro_time_window) then
        message = "Skip Ending"
    end

    if message ~= "" then
        mp.msg.verbose("Notification trigger from '" .. source .. "' at " .. current_time .. "s")
        show_skip_overlay(message, opts.filters_notification_duration, true)
        start_skip_suppression() -- Activate suppression after notification
    end
end

-- Skip detection functions for silence mode
function skip_detection_trigger(name, value, source)
    if not state.detection.skipping_active or not value or value == '{}' then return end
    
    local current_time = get_time()
    local event_data = {}
    local skip_time = nil -- Explicitly declare skip_time
    
    -- Parse the damn events properly
    for key, val in string.gmatch(value, '"([^"]+)":"([^"]*)"') do
        event_data[key] = val
    end

    if source == "blackframe" then
        mp.msg.verbose("BLACKDETECT EVENT: " .. (value or "nil"))
    
        -- CRITICAL FIX: Check for black_end first and use a more reliable condition
        if event_data['lavfi.black_end'] then
            local black_end = tonumber(event_data['lavfi.black_end'])
            mp.msg.verbose("BLACK END DETECTED: " .. black_end)

            mp.msg.verbose("DEBUG: Condition check - black_end=" .. black_end .. ", skip_start_time=" .. state.skip_start_time)
    
            -- Check if this black_end is relevant to our current skip session.
            -- The key is that the end of the black scene should be after the skip started.
            if black_end > state.skip_start_time then
                skip_time = black_end
                mp.msg.verbose("Potential skip target: " .. skip_time)

                -- >>>>> Add your minimum duration check here <<<<<
                local potential_duration = skip_time - state.skip_start_time
                if potential_duration < opts.min_skip_duration then
                    mp.msg.verbose("Ignoring short " .. source .. " period of " .. potential_duration .. "s, continuing skip")
                    state.skip_start_time = skip_time -- Reset start to continue from this point
                    return -- Abort this skip, but continue the fast-forwarding
                end
                -- >>>>> End of the added block <<<<<

                mp.msg.verbose("SKIPPING TO BLACK END: " .. skip_time)
                state.detected_skip_end = skip_time
                stop_silence_skip()
                set_time(skip_time)
                return -- Exit immediately after acting
            end
        end
    
        -- Track black_start for debugging
        if event_data['lavfi.black_start'] then
            state.last_black_start = tonumber(event_data['lavfi.black_start'])
            mp.msg.verbose("Black start: " .. state.last_black_start)
        end
        
    elseif source == "silence" then
        mp.msg.verbose("SILENCEDETECT: " .. (value or "nil"))
        
        -- Only use silence if we haven't seen ANY black detection
        if not state.last_black_start then
            if event_data['lavfi.silence_start'] then
                local silence_start = tonumber(event_data['lavfi.silence_start'])
                if silence_start > current_time + 1 then
                    skip_time = silence_start
                    mp.msg.verbose("Potential silence fallback target: " .. skip_time)

                    -- >>>>> Add the SAME minimum duration check here <<<<<
                    local potential_duration = skip_time - state.skip_start_time
                    if potential_duration < opts.min_skip_duration then
                        mp.msg.verbose("Ignoring short " .. source .. " period of " .. potential_duration .. "s, continuing skip")
                        state.skip_start_time = skip_time
                        return
                    end
                    -- >>>>> End of the added block <<<<<

                    mp.msg.verbose("SILENCE FALLBACK: " .. silence_start)
                    state.detected_skip_end = silence_start
                    stop_silence_skip()
                    set_time(silence_start)
                    return
                end
            end
        else
            mp.msg.verbose("Ignoring silence - black detection was active")
        end
    end
end

function reset_black_detection()
    state.last_black_start = nil
    state.black_segment_detected = false
end

function start_silence_skip()
    if state.silence_active then return end

    reset_black_detection() -- Reset state before starting
    
    state.skip_start_time = get_time()
    state.speed_before = mp.get_property_number('speed', normal_speed)
    state.mute_before = mp.get_property_native('mute') or false
    state.silence_active = true
    state.blackframe_skip_active = true
    state.detection.skipping_active = true
    
    -- Activate skip detection filters
    set_filter_state('af', 'silencedetect_skip', true)
    set_filter_state('vf', 'blackdetect_skip', true)
    
    -- Set up observers for skip detection
    state.observers.silencedetect_skip = function(n, v) skip_detection_trigger(n, v, "silence") end
    state.observers.blackdetect_skip = function(n, v) skip_detection_trigger(n, v, "blackframe") end
    
    mp.observe_property('af-metadata/silencedetect_skip', 'string', state.observers.silencedetect_skip)
    mp.observe_property('vf-metadata/blackdetect_skip', 'string', state.observers.blackdetect_skip)
    
    set_pause(false)
    set_mute(true)
    set_speed(max_speed)
    show_skip_overlay("Fast Forward", 0, false)
    
    mp.msg.verbose("Silence skip started with dual detection")
end

function stop_silence_skip()
    if not state.silence_active and not state.blackframe_skip_active then return end
    
    -- NEW: Check if this was a substantial intro skip
    -- Use detected end time if available, otherwise fall back to current time
    local end_time = state.detected_skip_end or get_time()
    local skip_duration = end_time - state.skip_start_time
    
    mp.msg.verbose("DEBUG: skip_duration=" .. skip_duration .. "s, skip_start_time=" .. state.skip_start_time .. "s, end_time=" .. end_time .. "s")
    
    if skip_duration > intro_threshold and state.skip_start_time <= opts.intro_time_window then
        state.intro_skipped = true
        mp.msg.verbose("Substantial intro skip detected (" .. skip_duration .. "s), blocking future intro notifications")
    end
    
    state.silence_active = false
    state.blackframe_skip_active = false
    state.detection.skipping_active = false
    
    -- Deactivate skip detection filters
    set_filter_state('af', 'silencedetect_skip', false)
    set_filter_state('vf', 'blackdetect_skip', false)
    
    -- Remove observers
    if state.observers.silencedetect_skip then
        mp.unobserve_property(state.observers.silencedetect_skip)
        state.observers.silencedetect_skip = nil
    end
    if state.observers.blackdetect_skip then
        mp.unobserve_property(state.observers.blackdetect_skip)
        state.observers.blackdetect_skip = nil
    end
    
    set_mute(state.mute_before or false)
    set_speed(state.speed_before or normal_speed)
    hide_skip_overlay()
    
    mp.msg.verbose("Silence skip stopped")
end

-- Notification filter management
function start_notification_filters()
    if state.detection.notification_active then return end
    state.detection.notification_active = true
    
    set_filter_state('vf', 'blackdetect_notify', true)
    set_filter_state('af', 'silencedetect_notify', true)

    state.observers.blackdetect_notify = function(n, v) notification_trigger(n, v, "blackdetect") end
    state.observers.silencedetect_notify = function(n, v) notification_trigger(n, v, "silencedetect") end
    
    mp.observe_property('vf-metadata/blackdetect_notify', 'string', state.observers.blackdetect_notify)
    mp.observe_property('af-metadata/silencedetect_notify', 'string', state.observers.silencedetect_notify)
    
    mp.msg.verbose("Notification detection filters started")
end

function stop_notification_filters()
    if not state.detection.notification_active then return end
    state.detection.notification_active = false
    
    set_filter_state('vf', 'blackdetect_notify', false)
    set_filter_state('af', 'silencedetect_notify', false)

    if state.observers.blackdetect_notify then
        mp.unobserve_property(state.observers.blackdetect_notify)
        state.observers.blackdetect_notify = nil
    end
    if state.observers.silencedetect_notify then
        mp.unobserve_property(state.observers.silencedetect_notify)
        state.observers.silencedetect_notify = nil
    end

    mp.msg.verbose("Notification detection filters stopped")
end

function update_notification_filters_state()
    local should_be_active = false
    local current_time = get_time()
    local duration = mp.get_property_native("duration") or 0
    
    -- Simplified check for time windows
    local in_intro_window = (current_time <= opts.intro_time_window)
    local in_outro_window = (duration > 0 and current_time >= (duration - opts.outro_time_window))
    
    -- NEW: Reset intro_skipped when entering outro window
    if in_outro_window and state.intro_skipped then
        state.intro_skipped = false
        mp.msg.verbose("Entered outro window, reset intro_skipped to allow outro notifications")
    end
    
    if in_intro_window or in_outro_window then
        should_be_active = true
    end
    
    -- Apply the decision
    if should_be_active and not state.detection.notification_active then
        start_notification_filters()
    elseif not should_be_active and state.detection.notification_active then
        stop_notification_filters()
    end
end

-- Chapter skipping functions
function skip_to_chapter_end(chapter_index)
    local chapters = mp.get_property_native("chapter-list")
    if not chapters then return false end
    
    if chapter_index < #chapters then
        set_time(chapters[chapter_index + 1].time)
    else
        local duration = mp.get_property_native("duration")
        if duration then
            -- Prevent looping by stopping slightly before the end
            set_time(duration - 1)
        end
    end
    return true
end

-- UI/Notification functions
function hide_skip_overlay()
    if state.ui.overlay_timer then
        state.ui.overlay_timer:kill()
        state.ui.overlay_timer = nil
    end
    -- Hide the interactive button
    skip_button:hide()
end

function show_skip_overlay(message, duration, is_prompt)
    if not opts.show_notification then return end
    hide_skip_overlay()

    is_prompt = is_prompt or false
    local display_duration = duration or opts.notification_duration

    -- Show the interactive button instead of ASS overlay
    skip_button:set_message(message, is_prompt)

    if display_duration > 0 then
        state.ui.overlay_timer = mp.add_timeout(display_duration, hide_skip_overlay)
    end
end

function start_skip_suppression()
    if state.ui.skip_suppression_timer then
        state.ui.skip_suppression_timer:kill()
    end
    state.ui.skip_suppression_timer = mp.add_timeout(skip_suppression_duration, function()
        state.ui.skip_suppression_timer = nil
    end)
end

-- Chapter entry notification
function notify_on_chapter_entry()
    if not opts.show_notification or state.mode ~= "chapter" then return end
    if state.intro_skipped then return end

    mp.msg.verbose("Notification triggered on chapter entry.")

    local current_chapter_idx = mp.get_property_native("chapter")
    local skip_chapters = state.cache.skippable_chapters or {}
    
    for _, chapter in ipairs(skip_chapters) do
        if current_chapter_idx ~= nil and chapter.index == current_chapter_idx + 1 then
            local category_display = chapter.category:gsub("^%l", string.upper)
            local message = "Skip " .. category_display
            
            show_skip_overlay(message, nil, true)
            start_skip_suppression()
            return
        end
    end
end

function check_auto_skip()
    if not opts.auto_skip or state.mode ~= "chapter" then return end
    
    local current_chapter_idx = mp.get_property_native("chapter")
    local skip_chapters = state.cache.skippable_chapters or {}
    
    local categories = {}
    for category in string.gmatch(opts.skip_categories, "([^;]+)") do
        categories[category:lower():gsub("%s+", "")] = true
    end

    for _, chapter in ipairs(skip_chapters) do
        if current_chapter_idx ~= nil and chapter.index == current_chapter_idx + 1 then
            -- Check if this is a titled chapter (not positional)
            local is_titled = false
            for category_name, _ in pairs(categories) do
                if matches_chapter_pattern(chapter.title, category_name) then
                    is_titled = true
                    break
                end
            end
            
            if is_titled then
                mp.msg.verbose("Auto-skipping titled chapter: " .. chapter.title)
                skip_to_chapter_end(chapter.index)
                return
            end
        end
    end
end

-- Main skip function
function perform_skip()
    mp.msg.verbose("=== PERFORM_SKIP DEBUG ===")
    mp.msg.verbose("state.mode: " .. state.mode)
    mp.msg.verbose("state.intro_skipped before: " .. tostring(state.intro_skipped))

    start_skip_suppression() -- Start suppression immediately on key press
    hide_skip_overlay()
    
    local current_time = get_time()
    local duration = mp.get_property_native("duration") or 0
    
    if state.mode == "chapter" then
        mp.msg.verbose("In chapter mode skip logic")
        local skip_chapters = state.cache.skippable_chapters or {}
        local current_chapter_idx = mp.get_property_native("chapter")
        mp.msg.verbose("current_chapter_idx: " .. tostring(current_chapter_idx))
        mp.msg.verbose("skip_chapters count: " .. #skip_chapters)

        -- Try to skip current chapter
        if current_chapter_idx ~= nil then
            for _, chapter in ipairs(skip_chapters) do
                mp.msg.verbose("Checking chapter for current skip: " .. chapter.title .. " (index: " .. chapter.index .. ")")
                if chapter.index == current_chapter_idx + 1 then
                    mp.msg.verbose("MATCH - skipping current chapter: " .. chapter.title)
                    mp.msg.verbose("Chapter category: " .. chapter.category)
                    -- NEW: Check if this is an opening-category chapter
                    if chapter.category == "opening" then
                        state.intro_skipped = true
                        mp.msg.verbose("SETTING intro_skipped = TRUE")
                    else
                        mp.msg.verbose("NOT setting intro_skipped - chapter doesn't match opening pattern")
                    end
                    return skip_to_chapter_end(chapter.index)
                end
            end
        end
        
        -- Try to skip approaching chapter  
        for _, chapter in ipairs(skip_chapters) do
            mp.msg.verbose("Checking chapter for approaching skip: " .. chapter.title .. " (time: " .. chapter.time .. ")")
            -- Look for chapters starting soon (within next 10 seconds)
            if chapter.time > current_time and chapter.time <= current_time + opts.min_skip_duration then
                mp.msg.verbose("MATCH - skipping approaching chapter: " .. chapter.title)
                mp.msg.verbose("Chapter category: " .. chapter.category)
                -- NEW: Check if this is an opening-category chapter
                if chapter.category == "opening" then
                    state.intro_skipped = true
                    mp.msg.verbose("SETTING intro_skipped = TRUE")
                else
                    mp.msg.verbose("NOT setting intro_skipped - chapter doesn't match opening pattern")
                end
                set_time(chapter.time)
                return skip_to_chapter_end(chapter.index)
            end
        end
        
        show_skip_overlay("Nothing to skip", 2, false)
        return false
        
    elseif state.mode == "silence" then
        local in_intro = current_time <= opts.intro_time_window and not state.intro_skipped  -- NEW: Add intro_skipped check
        local in_ending = duration > 0 and current_time >= duration - opts.outro_time_window

        if not in_intro and not in_ending then
            show_skip_overlay("Nothing to skip", 2, false)
            return false
        end
        
        if state.silence_active or state.blackframe_skip_active then
            stop_silence_skip()
            set_time(state.skip_start_time)
            show_skip_overlay("Skip Cancelled", 2, false)
        else
        start_silence_skip()
        end
        return true
    end

    show_skip_overlay("Nothing to skip", 2, false)
    return false
end

-- Chapter-based notification check
function check_chapter_notifications()
    if not opts.show_notification or state.mode ~= "chapter" then return end
    if state.intro_skipped then return end  -- NEW: Add intro_skipped check

    local current_time = get_time()
    local skip_chapters = state.cache.skippable_chapters or {}
    
    for _, chapter in ipairs(skip_chapters) do
        local approaching = (chapter.time > current_time and chapter.time <= current_time)
        
        if approaching then
            local category_display = chapter.category:gsub("^%l", string.upper)
            local message = "Skip " .. category_display
            
            show_skip_overlay(message, nil, true)
            start_skip_suppression() -- Activate suppression after notification
            return
        end
    end
end

-- Main update function
function update_notifications_and_state()
    update_notification_filters_state()
    check_chapter_notifications()
end

-- Setup functions
local setup_timer

function finalize_setup()    
    -- A slow stream may not have a decoder yet, and the filters depend on which one it is.
    if mp.get_property_native('current-tracks/video') and mp.get_property('hwdec-current', '') == '' then
        setup_timer = mp.add_timeout(0.5, finalize_setup)
        return
    end
    local has_any_chapters = #mp.get_property_native("chapter-list", {}) > 0
    
    state.cache.skippable_chapters = find_skip_chapters()
    if #state.cache.skippable_chapters > 0 then
        state.mode = "chapter"
        mp.msg.verbose("Found " .. #state.cache.skippable_chapters .. " skippable chapters. Chapter-based skipping enabled.")

        -- NEW: Initial check for the current chapter after setup
        mp.msg.verbose("Performing initial chapter check...")
        check_auto_skip()  -- Check if first chapter needs to be auto skipped
        notify_on_chapter_entry()

        -- Initialize only notification filters for chapter mode
        init_notification_filters()  
    elseif not has_any_chapters then
        state.mode = "silence"
        mp.msg.verbose("No chapters found. Activating silence/black-frame fallback mode.")

        -- Initialize both notification and skipping filters for silence mode
        init_notification_filters()
        init_skipping_filters()
        return    
    end
end

function on_file_loaded()
    _update_blackdetect_safety()
    reset_script_state()
    -- Delay setup to ensure other scripts (like profile managers) run first
    if setup_timer then setup_timer:kill() end  -- still waiting for the previous video
    setup_timer = mp.add_timeout(3.5, finalize_setup)
end

function reset_script_state()
    hide_skip_overlay()
    stop_notification_filters()
    if state.silence_active or state.blackframe_skip_active then
        stop_silence_skip()
    end

    if state.ui.skip_suppression_timer then
        state.ui.skip_suppression_timer:kill()
        state.ui.skip_suppression_timer = nil
    end

    -- Clear seek timeout if active
    if state.seek_timeout then
        state.seek_timeout:kill()
        state.seek_timeout = nil
    end

    state.mode = "none"
    state.silence_active = false
    state.blackframe_skip_active = false
    state.skip_start_time = 0
    state.intro_skipped = false
    state.detection.notification_active = false
    state.detection.skipping_active = false
    state.cache.skippable_chapters = nil
    state.last_processed_silence_start = nil
    state.last_processed_black_start = nil
    state.is_seeking = false
end

-- Event handlers
function on_time_change()
    if state.mode ~= "none" then
        update_notifications_and_state()
    end
end

function on_chapter_change()
    if state.mode ~= "none" then
        check_auto_skip()
        notify_on_chapter_entry()
    end
end

function on_seek()
    hide_skip_overlay()
    start_skip_suppression() -- Activate suppression on any seek

    -- Set seeking flag to prevent corrupted filter metadata processing
    state.is_seeking = true

    -- Clear any pending seek timeout
    if state.seek_timeout then
        state.seek_timeout:kill()
    end

    -- Re-enable notifications after seek settles (500ms should be enough for filter graph to stabilize)
    state.seek_timeout = mp.add_timeout(0.5, function()
        state.is_seeking = false
        state.seek_timeout = nil
        mp.msg.verbose("Seek stabilization complete, re-enabling notifications")
    end)

    local seek_back = state.skip_start_time + intro_threshold

    -- NEW: Reset intro_skipped if seeking back before any substantial skip point
    if state.intro_skipped and get_time() < seek_back then
        state.intro_skipped = false
        mp.msg.verbose("Seeked back to beginning, re-enabling intro skip")
    end
end

function on_shutdown()
    hide_skip_overlay()
    stop_notification_filters()
    if state.silence_active or state.blackframe_skip_active then 
        stop_silence_skip() 
    end
end

-- Button infrastructure setup
function update_display_dimensions()
	local real_width, real_height = mp.get_osd_size()
	if real_width <= 0 then return end
	display.width, display.height = real_width, real_height
	display.initialized = true
	Elements:trigger('display')
	Elements:update_proximities()
	request_render()
end

function render()
	if not display.initialized then return end
	button_state.render_last_time = mp.get_time()

	local ass = assdraw.ass_new()

	-- Render elements
	for _, element in Elements:ipairs() do
		if element.enabled then
			local result = element:maybe('render')
			if result then
				ass:new_event()
				ass:merge(result)
			end
		end
	end

	if osd.res_x == display.width and osd.res_y == display.height and osd.data == ass.text then
		return
	end

	osd.res_x = display.width
	osd.res_y = display.height
	osd.data = ass.text
	osd.z = 2000
	osd:update()
end

function request_render()
	if button_state.render_timer and button_state.render_timer:is_enabled() then return end
	local timeout = math.max(0, button_state.render_delay - (mp.get_time() - button_state.render_last_time))
	button_state.render_timer.timeout = timeout
	button_state.render_timer:resume()
end



-- Register events and key bindings
mp.register_event("file-loaded", on_file_loaded)
mp.register_event("shutdown", on_shutdown)
mp.observe_property("time-pos", "number", on_time_change)
mp.observe_property("chapter", "number", on_chapter_change)
mp.register_event("seek", on_seek)
mp.observe_property('osd-dimensions', 'native', update_display_dimensions)
-- Hotkey is configurable via script-opts/notify_skip.conf (notify_skip_hotkey).
-- Leave empty to disable internal keybind and use input.conf script-message instead.
if opts.notify_skip_hotkey and opts.notify_skip_hotkey ~= '' then
    mp.add_key_binding(opts.notify_skip_hotkey, 'perform_skip', perform_skip)
end

-- Always allow external binding via input.conf:
--   Ctrl+Alt+Shift+K script-message-to notify_skip perform_skip
mp.register_script_message('perform_skip', perform_skip)


-- Start render loop
button_state.render_timer = mp.add_timeout(0, render)
