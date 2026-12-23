require "common.widget"
require "common.tick_manager"

--- @class rt.Scene
rt.Scene = meta.abstract_class("Scene", rt.Widget)

meta.add_signals(rt.Scene,
    "update",
    "enter",
    "exit",
    "reformat"
)

--- @brief
function rt.Scene:instantiate()
    -- noop
end

--- @brief
function rt.Scene:enter()
    -- noop
end

--- @brief
function rt.Scene:exit()
    -- noop
end

--- @brief
function rt.Scene:get_is_active()
    return rt.SceneManager:scene_get_is_active(self)
end

--- @override
function rt.Scene:realize()
    -- noop
end

--- @brief
function rt.Scene:get_debug_information()
    return ""
end


