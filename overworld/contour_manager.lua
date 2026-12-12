require "common.bvh"

--- @class ow.ContourManager
ow.ContourManager = meta.class("ContourManager")

--- @enum ow.ContourMode
ow.ContourMode = {
    -- contour may change, offset may change
    DYNAMIC = nil, --b2.BodyType.DYNAMIC,

    -- contour constant, offset may change
    KINEMATIC = true, --b2.BodyType.KINEMATIC,

    -- contour constant, offset constant
    STATIC = false --b2.BodyType.STATIC
}
ow.ContourMode = meta.enum("ContourMode", ow.ContourMode)

-- interface
local _get_contour = "get_contour"
local _get_contour_offset = "get_contour_offset"
local _get_contour_mode = "get_contour_mode"
local _get_contour_is_active = "get_contour_is_active"

--- @brief
function ow.ContourManager:instantiate(...)
    self._bvh = nil -- rt.BVH
    self._entries = {}
    self._hash_to_entry = {}

    if select("#", ...) > 0 then
        self:initialize(...)
    end
end

local _call = function(object, name, ...)
    return object[name](object, ...)
end

--- @brief
function ow.ContourManager:initialize(objects)
    self._bvh = rt.BVH()
    self._entries = {}

    -- bvh hash to object indirection for faster query times
    self._hash_to_entry = {}
    self._hash_to_segment = {}
    self._hash_to_contour = {}

    for object in values(objects) do
        -- verify interface
        if meta.is_function(object[_get_contour]) then
            local contour = _call(object, _get_contour)
            if contour ~= nil then
                rt.assert(meta.isa(contour, rt.Polyline), "In ow.ContourManager: object `", meta.typeof(object), ".get_contour` does not return an object of type  `rt.Polyline`, got `", meta.typeof(contour), "`")

                local mode = ow.ContourMode.STATIC
                local query_mode = false
                if meta.is_function(object[_get_contour_mode]) then
                    mode = _call(object, _get_contour_mode)
                    rt.assert(meta.is_enum_value(mode), "In ow.ContourManager: object `", meta.typeof(object), ".get_contour_mode` does not return an enum value of `ow.ContourMode`, got `", meta.typeof(mode), "`")
                    query_mode = true
                end

                local offset_x, offset_y = 0, 0
                local query_offset = false
                if meta.is_function(object[_get_contour_offset]) then
                    offset_x, offset_y = _call(object, _get_contour_offset)
                    rt.assert(meta.is_number(offset_x) and meta.is_number(offset_y), "In ow.ContourManager: object `", meta.typeof(object), ".get_contour_offset` does not return `Number, Number`")
                    query_offset = true
                end

                local is_active = true
                local query_active = false
                if meta.is_function(object[_get_contour_is_active]) then
                    is_active = _call(object, _get_contour_is_active)
                    rt.assert(meta.is_boolean(is_active), "In ow.ContourManager: object `", meta.typeof(object), ".get_contour_is_active` does not return a `Boolean`")
                    query_active = true
                end

                local entry = {
                    contour = contour,
                    mode = mode,
                    is_active = is_active,
                    offset_x = offset_x,
                    offset_y = offset_y,

                    should_query_mode = query_mode,
                    should_query_offset = query_offset,
                    should_query_is_active = query_active,

                    object = object,
                    hashes = {}
                }

                contour:close()
                for i = 1, contour:get_n_edges() do
                    local ax, ay, bx, by = contour:get_edge(i)
                    ax = ax + entry.offset_x
                    ay = ay + entry.offset_y
                    bx = bx + entry.offset_x
                    by = by + entry.offset_y

                    local hash = self._bvh:add_line_segment(ax, ay, bx, by)
                    table.insert(entry.hashes, hash)
                    self._hash_to_entry[hash] = entry
                    self._hash_to_contour[hash] = contour
                    self._hash_to_segment[hash] = { ax, ay, bx, by }
                end
            end
        end
    end

    return self
end

do
    local _min, _max = math.min, math.max

    function ow.ContourManager:update(_)
        local bvh = self._bvh

        for entry in values(self._entries) do
            local object = entry.object

            -- possibly update mode
            if entry.should_query_mode then
                entry.mode = _call(object, _get_contour_mode)
            end

            local needs_update = false

            local mode = entry.mode
            if mode ~= ow.ContourMode.STATIC then
                if entry.mode ~= ow.ContourMode.STATIC and entry.should_query_offset then
                    local new_offset_x, new_offset_y = _call(object, _get_contour_offset)
                    if entry.offset_x ~= new_offset_x or entry.offset_y ~= new_offset_y then
                        entry.offset_x, entry.offset_y = new_offset_x, new_offset_y
                        needs_update = true
                    end
                end
            end

            if mode == ow.ContourMode.DYNAMIC then
                local new_contour = _call(object, _get_contour)
                rt.assert(entry.contour:get_n_nodes() == new_contour:get_n_nodes(), "In ow.ContourManager: object `", meta.typeof(object), "` has contour mode `DYNAMIC`, but it's changed contour has a different number of vertices than on initialization")
                entry.contour = new_contour
                needs_update = true
            end

            if needs_update and entry.is_active then
                local contour = entry.contour
                for hash_i = 1, #entry.hashes do
                    local ax, ay, bx, by = contour:get_edge(hash_i)
                    ax = ax + entry.offset_x
                    ay = ay + entry.offset_y
                    bx = bx + entry.offset_x
                    by = by + entry.offset_y

                    local hash = entry.hashes[hash_i]
                    self._bvh:update_line_segment(
                        hash,
                        ax, ay, bx, by
                    )

                    self._hash_to_entry[hash] = entry
                    self._hash_to_contour[hash] = contour
                    if self._hash_to_segment[hash] ~= nil then
                        local value = self._hash_to_segment[hash]
                        value[1], value[2], value[3], value[4] = ax, ay, bx, by
                    end
                end
            end

            if entry.should_query_is_active then
                local new_active = _call(object, _get_contour_is_active)
                if new_active ~= entry.is_active then

                end
                entry.is_active = new_active
            end
        end
    end

    local _get_and_dedupe = function(hash_to_object, hashes)

    end

    --- @brief
    function ow.ContourManager:get_contours_in_aabb(x, y, width, height)
        local hashes = self._bvh:query_aabb(x, y, width, height)
        local hash_to_contour = self._hash_to_contour

        table.sort(hashes)
        local result = table.new(#hashes, 0)
        local seen = table.new(0, #hashes)

        for hash_i = 1, #hashes do
            local hash = hashes[hash_i]
            local contour = hash_to_contour[hash]

            if contour ~= nil and seen[contour] == nil then
                table.insert(result, contour)
                seen[contour] = true
            end
        end

        return result
    end

    --- @brief
    --- @return Table<Number, Number, Number, Number>
    function ow.ContourManager:get_segments_in_aabb(x, y, width, height)
        return self._bvh:get_object_properties_in_aabb(x, y, width, height)
    end

    --- @brief
    function ow.ContourManager:debug_draw(scene)
        meta.typecheck(scene, ow.OverworldScene)
        local hashes = self._bvh:query_aabb(scene:get_camera():get_world_bounds():unpack())

        love.graphics.setLineWidth(1)
        for _, hash in ipairs(hashes) do
            local aabb = self._bvh:object_get_aabb(hash)
            local segment = self._hash_to_segment[hash]

            love.graphics.setColor(0, 1, 0, 1)
            love.graphics.rectangle("line", aabb:unpack())

            love.graphics.setColor(1, 0, 0, 1)
            love.graphics.line(segment)
        end

        local player = scene:get_player()
        local px, py = player:get_position()
        local pr = player:get_radius() * 2
        hashes = self._bvh:query_aabb(
            px - pr, py - pr,
            2 * pr, 2 * pr
        )

        love.graphics.setColor(1, 0, 1, 1)
        love.graphics.rectangle("line",  px - pr, py - pr,
            2 * pr, 2 * pr)

        love.graphics.setLineWidth(2)
        for _, hash in ipairs(hashes) do
            local aabb = self._bvh:object_get_aabb(hash)
            local segment = self._hash_to_segment[hash]

            love.graphics.rectangle("line", aabb:unpack())
            love.graphics.line(segment)
        end
    end
end