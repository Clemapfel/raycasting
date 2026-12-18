require "include"
require "common.error_handler"

if _G.PROFILE then
    profiler = require "common.profiler"
end

if _G.DEBUG then
    debugger = require "common.debugger"
end

require "common.scene_manager"
require "common.log"
require "common.profiler"
rt.Log.start_worker()

if true then
    require("common.functional"):install()
    print(Array(1, Array(1, 3), 3, 4):add(2):apply(function(x)
        println(x)
        return x
    end):typename())
    --exit(0)
end

DEBUG_INPUT:signal_connect("keyboard_key_pressed", function(_, which)
    if which == rt.KeyboardKey.K then
        local pf = rt.Profiler
        pf:set_lag_frames_only(false)
        if pf:get_is_recording() == false then
            pf:set_is_recording(true)
        else
            println(pf:report())
            pf:set_is_recording(false)
        end
    elseif which == rt.KeyboardKey.J then
        local pf = rt.Profiler
        pf:set_lag_frames_only(true)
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
    elseif which == "p" then
        rerequire("common.player_body")
        rerequire("common.soft_body")
    end
end)

love.load = function(args)
    getmetatable("").__index = function(_, key)
        _G.error("In string." .. key .. ": trying to call instance method on a string")
    end

    local before = love.timer.getTime()

    local result_screen = 1
    local overworld = 2
    local keybinding = 3
    local settings = 4
    local menu = 5

    for to_preallocate in range(
    --result_screen
    --, overworld
    --, keybinding
    --, settings
    --, menu
    ) do
        if to_preallocate == result_screen then
            require "overworld.result_screen_scene"
            rt.SceneManager:preallocate(ow.ResultScreenScene)
        elseif to_preallocate == overworld then
            require "overworld.overworld_scene"
            rt.SceneManager:preallocate(ow.OverworldScene)
        elseif to_preallocate == keybinding then
            require "menu.keybinding_scene"
            rt.SceneManager:preallocate(mn.KeybindingScene)
        elseif to_preallocate == settings then
            require "menu.settings_scene"
            rt.SceneManager:preallocate(mn.SettingsScene)
        elseif to_preallocate == menu then
            require "menu.menu_scene"
            rt.SceneManager:preallocate(mn.MenuScene)
        end
    end

    require "overworld.overworld_scene"
    rt.SceneManager:push(ow.OverworldScene, "trailer", ow.StageEntryMode.INSTANT)

    require "menu.keybinding_scene"
    --rt.SceneManager:push(mn.KeybindingScene)

    require "menu.settings_scene"
    --rt.SceneManager:push(mn.SettingsScene)

    require "menu.menu_scene"
    --rt.SceneManager:push(mn.MenuScene, false)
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