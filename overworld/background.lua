require "common.filesystem"

-- scan for all .lua files in background dir
local _id_to_class = {}
bd.apply("overworld/backgrounds", function(raw_path, id)
    if bd.get_file_extension(raw_path) == "lua" then
        id = string.replace(id, ".lua", "")
        local require_path = "overworld.backgrounds." .. id
        local class = require(require_path)
        if not meta.isa(class, meta.Type) then
            rt.error("In ow.Background: when trying to include `", require_path, "`. File does not return a class objects")
        end
        _id_to_class[id] = class
    end
end)

--- @class ow.Background
ow.Background = meta.class("OverworldBackground", rt.Widget)

function ow.Background:instantiate(stage, id, ...)
    meta.typecheck(stage, ow.Stage)
    if _id_to_class[id] == nil then
        rt.error("In ow.Background: no background with id `", id, "`")
    end

    self._id = id
    self._instance = _id_to_class[id](stage)
end

--- @brief
function ow.Background:get_id()
    return self._id
end

--- @brief
function ow.Background:realize()
    self._instance:realize()
end

--- @brief
function ow.Background:size_allocate(x, y, width, height)
    self._instance:size_allocate(x, y, width, height)
end

--- @brief
function ow.Background:update(delta)
    self._instance:update(delta)
end

--- @brief
function ow.Background:draw()
    self._instance:draw()
end

--- @brief
function ow.Background:draw_bloom()
    self._instance:draw_bloom()
end

--- @brief
function ow.Background:notify_camera_changed(camera)
    self._instance:notify_camera_changed(camera)
end

