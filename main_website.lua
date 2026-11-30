require "include"
require "common.error_handler"

-- config
EXPORT_SDF = false

if _G.PROFILE then
    profiler = require "common.profiler"
end

if _G.DEBUG then
    debugger = require "common.debugger"
end

require "common.scene_manager"

DEBUG_INPUT:signal_connect("keyboard_key_pressed", function(_, which)
    if which == rt.KeyboardKey.K then
        local pf = rt.Profiler
        if pf:get_is_recording() == false then
            pf:set_is_recording(true)
        else
            println(pf:report())
            pf:set_is_recording(false)
        end
    elseif which == rt.KeyboardKey.L then
        if not bd.exists("recordings") then
            bd.create_directory("recordings")
        end

        if rt.SceneManager:get_is_screen_recording_active() == false then
            rt.SceneManager:start_screen_recording("recordings/" .. string.unique_timestamp())
        else
            rt.SceneManager:stop_screen_recording()
        end
    end
end)

love.load = function(args)
    if EXPORT_SDF then
        bd.load("website/export_sdf.lua", false)
    end

    require "website.title_banner_scene"
    rt.SceneManager:push(aux.TitleBannerScene)
end

love.update = function(delta)
    if rt.SceneManager ~= nil then
        rt.SceneManager:update(delta)
    end
end

love.draw = function()

    if rt.SceneManager ~= nil then
        rt.SceneManager:draw()
    end
end

love.resize = function(width, height)
    if rt.SceneManager ~= nil then
        rt.SceneManager:resize()
    end
end