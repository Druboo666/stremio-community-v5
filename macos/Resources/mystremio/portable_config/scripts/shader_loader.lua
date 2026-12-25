-- shader_loader.lua: switches between shader presets.
-- macOS port of MyStremio's script. Messages: next-preset, prev-preset, show-preset, apply <key>
-- Presets that need compute shaders, HDR output or VapourSynth are left out:
-- macOS has no OpenGL compute shaders and the player draws in SDR.

local mp = require 'mp'
local utils = require 'mp.utils'

local PRESETS = {
  { key = 'off', name = 'Off' },
  { key = 'performance', name = 'Performance',
    opts = { ['scale'] = 'bilinear', ['dscale'] = 'bilinear', ['correct-downscaling'] = 'no', ['cscale'] = 'bilinear', ['deband'] = 'no' } },
  { key = 'quality', name = 'Quality',
    opts = { ['scale'] = 'ewa_lanczossharp', ['dscale'] = 'mitchell', ['cscale'] = 'spline36', ['deband'] = 'yes', ['deband-iterations'] = '2', ['deband-threshold'] = '48', ['deband-grain'] = '32' } },
  { key = 'anime', name = 'Anime',
    shaders = { 'denoise3.glsl', 'Anime4K_Clamp_Highlights.glsl', 'Anime4K_Restore_CNN_M.glsl', 'Anime4K_Upscale_CNN_x2_M.glsl', 'Anime4K_AutoDownscalePre_x2.glsl', 'Anime4K_AutoDownscalePre_x4.glsl', 'Anime4K_Thin_Fast.glsl', 'dither_anime_bayer_luma.glsl' },
    opts = { ['scale'] = 'ewa_lanczossharp', ['dscale'] = 'mitchell', ['cscale'] = 'spline36', ['deband'] = 'yes' } },
  { key = 'eye-candy-hq-denoise', name = 'Anime4K Eye Candy (HQ) + Denoise',
    shaders = { 'denoise3.glsl', 'Anime4K_Clamp_Highlights.glsl', 'Anime4K_Restore_CNN_VL.glsl', 'Anime4K_Upscale_CNN_x2_VL.glsl', 'Anime4K_Restore_CNN_M.glsl', 'Anime4K_AutoDownscalePre_x2.glsl', 'Anime4K_AutoDownscalePre_x4.glsl', 'Anime4K_Upscale_CNN_x2_M.glsl', 'Anime4K_Thin_Fast.glsl', 'Anime4K_Thin_HQ.glsl', 'Anime4K_Thin_VeryFast.glsl', 'dither_anime_bayer_luma.glsl' },
    opts = { ['scale'] = 'ewa_lanczossharp', ['dscale'] = 'mitchell', ['cscale'] = 'spline36', ['deband'] = 'yes', ['deband-iterations'] = '2', ['deband-threshold'] = '48', ['deband-grain'] = '32' } },
  { key = 'fsr-balanced', name = 'FSR (Balanced)',
    shaders = { 'FSR.glsl', 'FSR_rcas_med.glsl' },
    opts = { ['scale'] = 'bilinear', ['dscale'] = 'bilinear', ['correct-downscaling'] = 'no', ['cscale'] = 'bilinear', ['deband'] = 'no' } },
  { key = 'fsr-sharp', name = 'FSR (Sharp)',
    shaders = { 'FSR.glsl', 'FSR_rcas_hi.glsl' },
    opts = { ['scale'] = 'bilinear', ['dscale'] = 'bilinear', ['correct-downscaling'] = 'no', ['cscale'] = 'bilinear', ['deband'] = 'no' } },
  { key = 'fsrcnnx-x2', name = 'FSRCNNX (x2)',
    shaders = { 'FSRCNNX_x2_8-0-4-1.glsl' },
    opts = { ['deband'] = 'no' } },
  { key = 'ssim-superres', name = 'SSim SuperRes',
    shaders = { 'SSimSuperRes.glsl' },
    opts = { ['deband'] = 'no' } },
  { key = 'ssim-downscaler', name = 'SSim Downscaler',
    shaders = { 'SSimDownscaler.glsl' },
    opts = { ['deband'] = 'no' } },
  { key = 'fsrcnnx-adaptsharpen', name = 'FSRCNNX + AdaptiveSharpen',
    shaders = { 'FSRCNNX_x2_8-0-4-1.glsl', 'adaptive-sharpen.glsl' },
    opts = { ['scale'] = 'ewa_lanczossharp', ['dscale'] = 'mitchell', ['cscale'] = 'spline36', ['deband'] = 'no' } },
  { key = 'kai-anime-sdr', name = '[kai] anime-sdr',
    shaders = { 'denoise3.glsl', 'Anime4K_Clamp_Highlights.glsl', 'Anime4K_Restore_CNN_M.glsl', 'Anime4K_Upscale_CNN_x2_M.glsl', 'Anime4K_AutoDownscalePre_x2.glsl', 'Anime4K_AutoDownscalePre_x4.glsl', 'Anime4K_Thin_Fast.glsl', 'dither_anime_bayer_luma.glsl' },
    opts = { ['scale'] = 'ewa_lanczossharp', ['dscale'] = 'mitchell', ['cscale'] = 'spline36', ['deband'] = 'yes', ['deband-iterations'] = '2', ['deband-threshold'] = '45', ['deband-grain'] = '28' } },
  { key = 'kai-anime-hdr', name = '[kai] anime-hdr',
    shaders = { 'denoise3.glsl', 'Anime4K_Clamp_Highlights.glsl', 'Anime4K_Restore_CNN_VL.glsl', 'Anime4K_Upscale_CNN_x2_VL.glsl', 'Anime4K_AutoDownscalePre_x2.glsl', 'Anime4K_AutoDownscalePre_x4.glsl', 'Anime4K_Thin_Fast.glsl', 'dither_anime_bayer_luma.glsl' },
    opts = { ['scale'] = 'ewa_lanczossharp', ['dscale'] = 'mitchell', ['cscale'] = 'spline36', ['deband'] = 'yes' } },
  { key = 'kai-anime-old', name = '[kai] anime-old',
    shaders = { 'denoise3.glsl', 'Anime4K_Clamp_Highlights.glsl', 'Anime4K_Restore_CNN_M.glsl', 'Anime4K_Upscale_CNN_x2_M.glsl', 'Anime4K_Thin_Fast.glsl', 'dither_anime_bayer_luma.glsl' },
    opts = { ['deinterlace'] = 'yes', ['scale'] = 'ewa_lanczossharp', ['dscale'] = 'mitchell', ['cscale'] = 'spline36', ['deband'] = 'yes' } },
  { key = 'kai-sdr', name = '[kai] sdr',
    opts = { ['scale'] = 'ewa_lanczossharp', ['dscale'] = 'mitchell', ['cscale'] = 'spline36', ['deband'] = 'yes', ['deband-iterations'] = '2', ['deband-threshold'] = '35', ['deband-grain'] = '16' } },
  { key = 'kai-hdr', name = '[kai] hdr',
    opts = { ['deband'] = 'no' } },
  { key = 'prescale-ravu', name = '[Prescale] RAVU Lite r4 + AntiRing',
    shaders = { 'ravu-lite-ar-r4.hook', 'antiring.hook' } },
  { key = 'prescale-nnedi3', name = '[Prescale] NNEDI3 nns128 + AntiRing',
    shaders = { 'nnedi3-nns128-win8x6.hook', 'antiring.hook' } },
  { key = 'prescale-acme-half', name = '[Prescale] ACME 0.5x + AntiRing',
    shaders = { 'acme-0.5x.hook', 'antiring.hook' } },
  { key = 'anime4k_optimized', name = 'Anime4K: Optimized',
    shaders = { 'denoise3.glsl', 'Anime4K_Clamp_Highlights.glsl', 'Anime4K_Restore_CNN_M.glsl', 'Anime4K_Upscale_CNN_x2_M.glsl', 'Anime4K_Upscale_Denoise_CNN_x2_M.glsl', 'Anime4K_AutoDownscalePre_x2.glsl', 'Anime4K_Thin_Fast.glsl', 'Anime4K_Thin_VeryFast.glsl', 'dither_anime_bayer_luma.glsl' },
    opts = { ['scale'] = 'ewa_lanczossharp', ['dscale'] = 'mitchell', ['cscale'] = 'spline36', ['deband'] = 'yes' } },
  { key = 'anime4k_eye_candy_fast', name = 'Anime4K: Eye Candy (Fast)',
    shaders = { 'denoise3.glsl', 'Anime4K_Clamp_Highlights.glsl', 'Anime4K_Restore_CNN_M.glsl', 'Anime4K_Upscale_CNN_x2_M.glsl', 'Anime4K_Restore_CNN_S.glsl', 'Anime4K_AutoDownscalePre_x2.glsl', 'Anime4K_AutoDownscalePre_x4.glsl', 'Anime4K_Upscale_CNN_x2_S.glsl', 'Anime4K_Thin_Fast.glsl', 'Anime4K_Thin_HQ.glsl', 'Anime4K_Thin_VeryFast.glsl', 'dither_anime_bayer_luma.glsl' },
    opts = { ['scale'] = 'ewa_lanczossharp', ['dscale'] = 'mitchell', ['cscale'] = 'spline36', ['deband'] = 'yes' } },
  { key = 'anime4k_eye_candy_hq', name = 'Anime4K: Eye Candy (HQ)',
    shaders = { 'denoise3.glsl', 'Anime4K_Clamp_Highlights.glsl', 'Anime4K_Restore_CNN_VL.glsl', 'Anime4K_Upscale_CNN_x2_VL.glsl', 'Anime4K_Restore_CNN_M.glsl', 'Anime4K_AutoDownscalePre_x2.glsl', 'Anime4K_AutoDownscalePre_x4.glsl', 'Anime4K_Upscale_CNN_x2_M.glsl', 'Anime4K_Thin_Fast.glsl', 'Anime4K_Thin_HQ.glsl', 'Anime4K_Thin_VeryFast.glsl', 'dither_anime_bayer_luma.glsl' },
    opts = { ['scale'] = 'ewa_lanczossharp', ['dscale'] = 'mitchell', ['cscale'] = 'spline36', ['deband'] = 'yes' } },
  { key = 'anime4k_mode_a_a_hq', name = 'Anime4K: Mode A+A (HQ)',
    shaders = { 'Anime4K_Clamp_Highlights.glsl', 'Anime4K_Restore_CNN_VL.glsl', 'Anime4K_Upscale_CNN_x2_VL.glsl', 'Anime4K_Restore_CNN_M.glsl', 'Anime4K_AutoDownscalePre_x2.glsl', 'Anime4K_AutoDownscalePre_x4.glsl', 'Anime4K_Upscale_CNN_x2_M.glsl' },
    opts = { ['scale'] = 'ewa_lanczossharp', ['dscale'] = 'mitchell', ['cscale'] = 'spline36', ['deband'] = 'yes' } },
  { key = 'anime4k_mode_a_a_fast', name = 'Anime4K: Mode A+A (Fast)',
    shaders = { 'Anime4K_Clamp_Highlights.glsl', 'Anime4K_Restore_CNN_M.glsl', 'Anime4K_Upscale_CNN_x2_M.glsl', 'Anime4K_Restore_CNN_S.glsl', 'Anime4K_AutoDownscalePre_x2.glsl', 'Anime4K_AutoDownscalePre_x4.glsl', 'Anime4K_Upscale_CNN_x2_S.glsl' },
    opts = { ['scale'] = 'ewa_lanczossharp', ['dscale'] = 'mitchell', ['cscale'] = 'spline36', ['deband'] = 'yes' } },
  { key = 'anime4k_mode_b_b_hq', name = 'Anime4K: Mode B+B (HQ)',
    shaders = { 'Anime4K_Clamp_Highlights.glsl', 'Anime4K_Restore_CNN_Soft_VL.glsl', 'Anime4K_Upscale_CNN_x2_VL.glsl', 'Anime4K_AutoDownscalePre_x2.glsl', 'Anime4K_AutoDownscalePre_x4.glsl', 'Anime4K_Restore_CNN_Soft_M.glsl', 'Anime4K_Upscale_CNN_x2_M.glsl' },
    opts = { ['scale'] = 'ewa_lanczossharp', ['dscale'] = 'mitchell', ['cscale'] = 'spline36', ['deband'] = 'yes' } },
  { key = 'anime4k_mode_b_b_fast', name = 'Anime4K: Mode B+B (Fast)',
    shaders = { 'Anime4K_Clamp_Highlights.glsl', 'Anime4K_Restore_CNN_Soft_M.glsl', 'Anime4K_Upscale_CNN_x2_M.glsl', 'Anime4K_AutoDownscalePre_x2.glsl', 'Anime4K_AutoDownscalePre_x4.glsl', 'Anime4K_Restore_CNN_Soft_S.glsl', 'Anime4K_Upscale_CNN_x2_S.glsl' },
    opts = { ['scale'] = 'ewa_lanczossharp', ['dscale'] = 'mitchell', ['cscale'] = 'spline36', ['deband'] = 'yes' } },
  { key = 'anime4k_mode_c_a_hq', name = 'Anime4K: Mode C+A (HQ)',
    shaders = { 'Anime4K_Clamp_Highlights.glsl', 'Anime4K_Upscale_Denoise_CNN_x2_VL.glsl', 'Anime4K_AutoDownscalePre_x2.glsl', 'Anime4K_AutoDownscalePre_x4.glsl', 'Anime4K_Restore_CNN_M.glsl', 'Anime4K_Upscale_CNN_x2_M.glsl' },
    opts = { ['scale'] = 'ewa_lanczossharp', ['dscale'] = 'mitchell', ['cscale'] = 'spline36', ['deband'] = 'yes' } },
  { key = 'anime4k_mode_c_a_fast', name = 'Anime4K: Mode C+A (Fast)',
    shaders = { 'Anime4K_Clamp_Highlights.glsl', 'Anime4K_Upscale_Denoise_CNN_x2_M.glsl', 'Anime4K_AutoDownscalePre_x2.glsl', 'Anime4K_AutoDownscalePre_x4.glsl', 'Anime4K_Restore_CNN_S.glsl', 'Anime4K_Upscale_CNN_x2_S.glsl' },
    opts = { ['scale'] = 'ewa_lanczossharp', ['dscale'] = 'mitchell', ['cscale'] = 'spline36', ['deband'] = 'yes' } },
  { key = 'anime4k_thin_lines_aio', name = 'Anime4K: Thin Lines (AIO)',
    shaders = { 'Anime4K_Thin_Fast.glsl', 'Anime4K_Thin_HQ.glsl', 'Anime4K_Thin_VeryFast.glsl' },
    opts = { ['scale'] = 'ewa_lanczossharp', ['dscale'] = 'mitchell', ['cscale'] = 'spline36', ['deband'] = 'yes' } },
  { key = 'performance-quality', name = 'Performance+Quality',
    shaders = { 'denoise3.glsl', 'FSRCNNX_x2_8-0-4-1.glsl', 'adaptive-sharpen.glsl' },
    opts = { ['scale'] = 'ewa_lanczossharp', ['dscale'] = 'mitchell', ['cscale'] = 'spline36', ['deband'] = 'yes', ['deband-iterations'] = '2', ['deband-threshold'] = '48', ['deband-grain'] = '32' } },
  { key = 'prescaler-ultra', name = 'Prescaler Ultra',
    shaders = { 'ravu-lite-ar-r4.hook', 'FSRCNNX_x2_16-0-4-1.glsl', 'adaptive-sharpen.glsl', 'denoise3.glsl' },
    opts = { ['scale'] = 'ewa_lanczossharp', ['dscale'] = 'mitchell', ['cscale'] = 'spline36', ['deband'] = 'yes', ['deband-iterations'] = '2', ['deband-threshold'] = '40', ['deband-grain'] = '24' } },
  { key = 'allround-excellence', name = 'All-Round Excellence',
    shaders = { 'denoise3.glsl', 'FSRCNNX_x2_8-0-4-1.glsl', 'SSimSuperRes.glsl', 'adaptive-sharpen.glsl', 'dither_anime_bayer_luma.glsl' },
    opts = { ['scale'] = 'ewa_lanczossharp', ['dscale'] = 'mitchell', ['cscale'] = 'spline36', ['deband'] = 'yes', ['deband-iterations'] = '2', ['deband-threshold'] = '42', ['deband-grain'] = '28' } },
  { key = 'lightning-fast-ai', name = 'Lightning Fast AI',
    shaders = { 'denoise1.glsl', 'FSRCNNX_x2_8-0-4-1.glsl', 'adaptive-sharpen.glsl' },
    opts = { ['scale'] = 'bilinear', ['dscale'] = 'bilinear', ['correct-downscaling'] = 'no', ['cscale'] = 'bilinear', ['deband'] = 'yes', ['deband-iterations'] = '1', ['deband-threshold'] = '50', ['deband-grain'] = '35' } },
  { key = 'balanced-quality-bq', name = 'Balanced Quality (BQ)',
    shaders = { 'Anime4K_Restore_CNN_M.glsl', 'Anime4K_Upscale_CNN_x2_M.glsl', 'Anime4K_AutoDownscalePre_x2.glsl', 'FSR_rcas_med.glsl' },
    opts = { ['scale'] = 'ewa_lanczossharp', ['dscale'] = 'mitchell', ['cscale'] = 'spline36', ['deband'] = 'yes', ['deband-iterations'] = '2', ['deband-threshold'] = '48', ['deband-grain'] = '32' } },
  { key = 'fast-enhanced-fe', name = 'Fast Enhanced (FE)',
    shaders = { 'Anime4K_Upscale_Original_x2.glsl', 'adaptive-sharpen.glsl' },
    opts = { ['scale'] = 'bilinear', ['dscale'] = 'bilinear', ['correct-downscaling'] = 'no', ['cscale'] = 'bilinear', ['deband'] = 'yes', ['deband-iterations'] = '1', ['deband-threshold'] = '50', ['deband-grain'] = '35' } },
  { key = 'denoise-restore-dr', name = 'Denoise & Restore (DR)',
    shaders = { 'Anime4K_Denoise_Bilateral_Mean.glsl', 'Anime4K_Restore_CNN_Soft_L.glsl', 'Anime4K_Upscale_CNN_x2_L.glsl', 'FSR_rcas_lo.glsl' },
    opts = { ['scale'] = 'ewa_lanczossharp', ['dscale'] = 'mitchell', ['cscale'] = 'spline36', ['deband'] = 'yes', ['deband-iterations'] = '3', ['deband-threshold'] = '45', ['deband-grain'] = '28' } },
}

-- What mpv.conf had set, so that one preset's options do not leak into the next.
local defaults = {}
for _, p in ipairs(PRESETS) do
  for name in pairs(p.opts or {}) do defaults[name] = mp.get_property(name) end
end

local index = 1
for i, p in ipairs(PRESETS) do if p.key == 'quality' then index = i end end

-- mpv's deband grain goes wrong on frames that come straight from the hardware decoder: instead of fine
-- noise it shifts the colour of the whole picture a little, differently on every frame. Smoothing works,
-- so only the grain is left out there. Frames that went through a filter are fine.
local grain = mp.get_property('deband-grain')
local function set_grain()
  local direct = mp.get_property('video-out-params/pixelformat') == 'videotoolbox'
  mp.set_property('deband-grain', direct and '0' or grain)
end
mp.observe_property('video-out-params/pixelformat', 'string', set_grain)

local function apply(i, silent)
  index = (i - 1) % #PRESETS + 1
  local p, chain = PRESETS[index], {}
  for _, name in ipairs(p.shaders or {}) do
    local file = '~~/shaders/' .. name
    if utils.file_info(mp.command_native({ 'expand-path', file })) then
      chain[#chain + 1] = file
    else
      mp.msg.warn('Missing shader: ' .. name)
    end
  end
  for name, value in pairs(defaults) do mp.set_property(name, p.opts and p.opts[name] or value) end
  grain = p.opts and p.opts['deband-grain'] or defaults['deband-grain'] or grain
  set_grain()
  mp.set_property_native('glsl-shaders', chain)
  mp.set_property('user-data/preset-name', p.name)
  if not silent then mp.osd_message('Shader preset: ' .. p.name) end
end

mp.register_script_message('next-preset', function() apply(index + 1) end)
mp.register_script_message('prev-preset', function() apply(index - 1) end)
mp.register_script_message('show-preset', function() mp.osd_message('Shader preset: ' .. PRESETS[index].name) end)
mp.register_script_message('apply', function(key)
  for i, p in ipairs(PRESETS) do
    if p.key == key then return apply(i, not mp.get_property('path')) end
  end
  mp.osd_message('Unknown shader preset: ' .. tostring(key))
end)

apply(index, true)
