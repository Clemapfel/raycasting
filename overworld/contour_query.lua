require "common.bvh"

--- @class ow.ContourQuery
ow.ContourQuery = meta.class("ContourQuery")

--- @enum ow.ContourType
ow.ContourType = {
    -- contour may change, offset may change
    DYNAMIC = -1, --b2.BodyType.DYNAMIC,

    -- contour constant, offset may change
    KINEMATIC = b2.BodyType.KINEMATIC,

    -- contour constant, offset constant
    STATIC = b2.BodyType.STATIC
}
ow.ContourType = meta.enum("ContourType", ow.ContourType)

--- @enum ow.ContourTag
ow.ContourTag = {
    -- no paint no reflection no segment lights
    NOTHING = 2^0,

    -- reflection
    MIRROR = 2^1, -- (0x1 >> 1)

    -- paint
    PAINT = 2^2, -- (0x1 >> 2)

    -- player collision
    PLAYER_COLLISION = 2^4,

    -- shadow cast
    CAST_SHADOW = 2^5
}
ow.ContourTag = meta.enum("ContourTag", ow.ContourTag)

local _get_contour = "get_contour"
local _get_contour_type = "get_contour_type"
local _get_contour_offset = "get_contour_offset"
local _get_contour_is_active = "get_contour_is_active"
local _get_contour_tags = "get_contour_tags"

ow.ContourQuery.Interface = meta.schema({
    [_get_contour] = meta.Optional(meta.Function(meta.Array(rt.Polyline))),
    [_get_contour_type] = meta.Optional(meta.Function(ow.ContourType)),
    [_get_contour_offset] = meta.Optional(meta.Function(meta.Array(meta.Number))),
    [_get_contour_is_active] = meta.Optional(meta.Function(meta.Boolean)),
    [_get_contour_tags] = meta.Optional(meta.Function(meta.Array(ow.ContourTag)))
})

--- @brief
function ow.ContourQuery:instantiate(stage, ...)
    meta.typecheck(stage, ow.Stage)

    self._stage = stage
    self._bvh = nil -- rt.BVH
    self._entries = {}
    self._update_entries = {}
    self._hash_to_entry = {}

    if select("#", ...) > 0 then
        self:initialize(...)
    end
end

local _bit_bor = bit.bor
local _segment_cache_stride = 18
local _cache_ax_offset = 1
local _cache_ay_offset = 2
local _cache_bx_offset = 3
local _cache_by_offset = 4
local _cache_dx_offset = 5
local _cache_dy_offset = 6
local _cache_length_offset = 7
local _cache_length_squared_offset = 8
local _cache_tangent_x_offset = 9
local _cache_tangent_y_offset = 10
local _cache_normal_x_offset = 11
local _cache_normal_y_offset = 12
local _cache_min_x_offset = 13
local _cache_min_y_offset = 14
local _cache_max_x_offset = 15
local _cache_max_y_offset = 16
local _cache_midpoint_x_offset = 17
local _cache_midpoint_y_offset = 18

local function _write_segment_cache(self, hash, ax, ay, bx, by)
    local cache = self._segment_cache_data
    local base = (hash - 1) * _segment_cache_stride

    local dx, dy = bx - ax, by - ay
    local length_squared = dx * dx + dy * dy
    local length = math.sqrt(length_squared)
    local tangent_x, tangent_y, normal_x, normal_y = 0, 0, 0, 0

    if length > math.eps then
        tangent_x, tangent_y = dx / length, dy / length
        normal_x, normal_y = math.normalize(math.turn_right(dx, dy))

        local normal_tangent = normal_x * tangent_x + normal_y * tangent_y
        normal_x = normal_x - normal_tangent * tangent_x
        normal_y = normal_y - normal_tangent * tangent_y
        local normal_length = math.magnitude(normal_x, normal_y)
        if normal_length > math.eps then
            normal_x, normal_y = normal_x / normal_length, normal_y / normal_length
        else
            normal_x, normal_y = -tangent_y, tangent_x
        end
    end

    cache[base + _cache_ax_offset], cache[base + _cache_ay_offset] = ax, ay
    cache[base + _cache_bx_offset], cache[base + _cache_by_offset] = bx, by
    cache[base + _cache_dx_offset], cache[base + _cache_dy_offset] = dx, dy
    cache[base + _cache_length_offset] = length
    cache[base + _cache_length_squared_offset] = length_squared
    cache[base + _cache_tangent_x_offset], cache[base + _cache_tangent_y_offset] = tangent_x, tangent_y
    cache[base + _cache_normal_x_offset], cache[base + _cache_normal_y_offset] = normal_x, normal_y
    cache[base + _cache_min_x_offset], cache[base + _cache_min_y_offset] = math.min(ax, bx), math.min(ay, by)
    cache[base + _cache_max_x_offset], cache[base + _cache_max_y_offset] = math.max(ax, bx), math.max(ay, by)
    cache[base + _cache_midpoint_x_offset], cache[base + _cache_midpoint_y_offset] = 0.5 * (ax + bx), 0.5 * (ay + by)
end

--- @brief
function ow.ContourQuery:initialize(objects)
    meta.typecheck(objects, mt.Table)
    self._bvh = rt.BVH()
    self._entries = {}
    self._update_entries = {}

    -- bvh hash to object indirection for faster query times
    self._hash_to_entry = {}
    self._segment_cache_data = {}
    self._collision_hashes = {}
    self._paint_hashes = {}
    self._hash_to_contour = {}
    self._subsegment_query_cache = {}
    self._subsegment_query_cache_frame = nil
    self._visibility_scratch = nil
    self._hash_to_paint_entries = {}
    self._hash_to_paint_frame = {}

    -- property indirection
    for object in values(objects) do
        --ow.ContourQuery.Interface:validate(object)

        if meta.is_function(meta.get(object, _get_contour)) then
            local contours = { meta.call(object, _get_contour) }
            local mode = ow.ContourType.STATIC
            local query_mode = false

            if meta.is_function(meta.get(object, _get_contour_type)) then
                mode = meta.call(object, _get_contour_type)
                rt.assert(
                    meta.is_enum_value(mode, ow.ContourType),
                    "In ow.ContourQuery: object `",
                    meta.typeof(object),
                    ".get_contour_type` does not return an enum value of `ow.ContourType`, got `",
                    meta.typeof(mode),
                    "`"
                )
                query_mode = true
            end

            if contours[1] ~= nil or mode == ow.ContourType.DYNAMIC then
                for i, contour in ipairs(contours) do
                    rt.assert(
                        meta.isa(contour, rt.Polyline),
                        "In ow.ContourQuery: object `",
                        meta.typeof(object),
                        ".get_contour` does not return an object of type `rt.Polyline`, got `",
                        meta.typeof(contour),
                        "` for return value `",
                        i,
                        "`"
                    )
                end

                local offset_x, offset_y = 0, 0
                local query_offset = false

                if meta.is_function(meta.get(object, _get_contour_offset)) then
                    offset_x, offset_y = meta.call(object, _get_contour_offset)
                    rt.assert(
                        meta.is_number(offset_x) and meta.is_number(offset_y),
                        "In ow.ContourQuery: object `",
                        meta.typeof(object),
                        ".get_contour_offset` does not return `Number, Number`"
                    )
                    query_offset = true
                end

                local is_active = true
                local query_active = false

                if meta.is_function(meta.get(object, _get_contour_is_active)) then
                    is_active = meta.call(object, _get_contour_is_active)
                    rt.assert(
                        meta.is_boolean(is_active),
                        "In ow.ContourQuery: object `",
                        meta.typeof(object),
                        ".get_contour_is_active` does not return a `Boolean`"
                    )
                    query_active = true
                end

                local has_type = {}
                local query_type = false

                if meta.is_function(meta.get(object, _get_contour_tags)) then
                    local types = { meta.call(object, _get_contour_tags) }

                    for i, type in ipairs(types) do
                        rt.assert(
                            meta.is_enum_value(type, ow.ContourTag),
                            "In ow.ContourQuery: object `",
                            meta.typeof(object),
                            ".get_contour_tags` does not return one or more `ow.ContourTag`, got `",
                            meta.typeof(type),
                            "` for return value `",
                            i,
                            "`"
                        )
                        has_type[type] = true
                    end

                    query_type = true
                end

                local category_mask = 0
                for tag in pairs(has_type) do
                    category_mask = _bit_bor(category_mask, tag)
                end

                local entry = {
                    mode = mode,
                    is_active = is_active,
                    offset_x = offset_x,
                    offset_y = offset_y,

                    should_query_offset = query_offset,
                    should_query_is_active = query_active,

                    object = object,
                    hashes = {},
                    contours = contours,
                    category_mask = category_mask,
                    contour_hashes = {},
                    contour_edges = {}
                }

                for contour_i, contour in ipairs(contours) do
                    local contour_hashes = {}
                    local contour_edges = {}
                    entry.contour_hashes[contour_i] = contour_hashes
                    entry.contour_edges[contour_i] = contour_edges

                    contour:close()
                    for i = 1, contour:get_n_edges() do
                        local ax, ay, bx, by = contour:get_edge(i)
                        contour_edges[i] = { ax, ay, bx, by }

                        ax = ax + entry.offset_x
                        ay = ay + entry.offset_y
                        bx = bx + entry.offset_x
                        by = by + entry.offset_y

                        local hash = self._bvh:add_line_segment(ax, ay, bx, by, entry.category_mask)
                        table.insert(entry.hashes, hash)
                        contour_hashes[i] = hash

                        self._hash_to_entry[hash] = entry
                        self._hash_to_contour[hash] = contour
                        _write_segment_cache(self, hash, ax, ay, bx, by)

                        if is_active == false then
                            self._bvh:object_set_is_active(hash, false)
                        end

                    end
                end

                table.insert(self._entries, entry)

                if mode ~= ow.ContourType.STATIC then
                    table.insert(self._update_entries, entry)
                end
            end
        end
    end

    return self
end

function ow.ContourQuery:notify_update()
    local bvh = self._bvh
    local geometry_changed = false

    for entry in values(self._update_entries) do
        local object = entry.object
        ow.ContourQuery.Interface:validate(object)

        local offset_changed = false
        local offset_delta_x, offset_delta_y = 0, 0
        if entry.should_query_offset then
            local new_offset_x, new_offset_y = meta.call(object, _get_contour_offset)
            if math.distance(entry.offset_x, entry.offset_y, new_offset_x, new_offset_y) > 1 then
                offset_delta_x = new_offset_x - entry.offset_x
                offset_delta_y = new_offset_y - entry.offset_y
                entry.offset_x, entry.offset_y = new_offset_x, new_offset_y
                offset_changed = true
            end
        end

        if entry.mode == ow.ContourType.DYNAMIC then
            local new_contours = { meta.call(object, _get_contour) }
            local contour_count_changed = #entry.contours ~= #new_contours
            if contour_count_changed then
                local old_paint_entries = self._hash_to_paint_entries or {}
                local old_paint_frames = self._hash_to_paint_frame or {}

                self._bvh = rt.BVH()
                self._subsegment_query_cache = {}
                self._subsegment_query_cache_frame = nil
                self._visibility_scratch = nil
                self._hash_to_entry = {}
                self._segment_cache_data = {}
                self._collision_hashes = {}
                self._paint_hashes = {}
                self._hash_to_contour = {}
                self._hash_to_paint_entries = {}
                self._hash_to_paint_frame = {}

                for rebuild_entry in values(self._entries) do
                    local old_contour_hashes = rebuild_entry.contour_hashes
                    local old_contour_edges = rebuild_entry.contour_edges
                    if rebuild_entry == entry then
                        rebuild_entry.contours = new_contours
                    end

                    rebuild_entry.hashes = {}
                    rebuild_entry.contour_hashes = {}
                    rebuild_entry.contour_edges = {}

                    for contour_i, contour in ipairs(rebuild_entry.contours) do
                        local previous_hashes = old_contour_hashes[contour_i] or {}
                        local previous_edges = old_contour_edges[contour_i] or {}
                        local contour_hashes = {}
                        local contour_edges = {}
                        rebuild_entry.contour_hashes[contour_i] = contour_hashes
                        rebuild_entry.contour_edges[contour_i] = contour_edges

                        local n_edges = #previous_edges
                        if rebuild_entry == entry then
                            contour:close()
                            n_edges = contour:get_n_edges()
                        end

                        for edge_i = 1, n_edges do
                            local ax, ay, bx, by
                            if rebuild_entry == entry then
                                ax, ay, bx, by = contour:get_edge(edge_i)
                            else
                                local previous = previous_edges[edge_i]
                                ax, ay, bx, by = previous[1], previous[2], previous[3], previous[4]
                            end
                            contour_edges[edge_i] = { ax, ay, bx, by }

                            ax = ax + rebuild_entry.offset_x
                            ay = ay + rebuild_entry.offset_y
                            bx = bx + rebuild_entry.offset_x
                            by = by + rebuild_entry.offset_y

                            local hash = self._bvh:add_line_segment(ax, ay, bx, by, rebuild_entry.category_mask or 0)
                            rebuild_entry.hashes[#rebuild_entry.hashes + 1] = hash
                            contour_hashes[edge_i] = hash
                            self._hash_to_entry[hash] = rebuild_entry
                            self._hash_to_contour[hash] = contour
                            _write_segment_cache(self, hash, ax, ay, bx, by)

                            if rebuild_entry ~= entry then
                                local old_hash = previous_hashes[edge_i]
                                if old_hash ~= nil then
                                    local paint_entry = old_paint_entries[old_hash]
                                    local paint_frame = old_paint_frames[old_hash]
                                    if paint_entry ~= nil then
                                        self._hash_to_paint_entries[hash] = paint_entry
                                    end
                                    if paint_frame ~= nil then
                                        self._hash_to_paint_frame[hash] = paint_frame
                                    end
                                end
                            end

                            if rebuild_entry.is_active == false then
                                self._bvh:object_set_is_active(hash, false)
                            end
                        end
                    end
                end
                bvh = self._bvh
                geometry_changed = true
            else
                local contour_changed = false
                for contour_i, new_contour in ipairs(new_contours) do
                    rt.assert(
                        meta.isa(new_contour, rt.Polyline),
                        "In ow.ContourQuery: object `", meta.typeof(object),
                        ".get_contour` does not return an object of type `rt.Polyline`, got `",
                        meta.typeof(new_contour), "` for return value `", contour_i, "`"
                    )
                    local old_contour = entry.contours[contour_i]
                    if old_contour ~= new_contour then
                        geometry_changed = true
                    end
                    rt.assert(
                        old_contour:get_n_vertices() == new_contour:get_n_vertices(),
                        "In ow.ContourQuery: object `", meta.typeof(object),
                        "` has contour mode `DYNAMIC`, but its contour `", contour_i,
                        "` has a different number of vertices than on initialization"
                    )

                    local contour_edges = entry.contour_edges[contour_i]
                    local contour_hashes = entry.contour_hashes[contour_i]
                    for edge_i = 1, #contour_edges do
                        local ax, ay, bx, by = new_contour:get_edge(edge_i)
                        local previous = contour_edges[edge_i]
                        local edge_changed = previous[1] ~= ax or previous[2] ~= ay
                            or previous[3] ~= bx or previous[4] ~= by
                        if edge_changed then
                            previous[1], previous[2], previous[3], previous[4] = ax, ay, bx, by
                            contour_changed = true
                        end

                        local hash = contour_hashes[edge_i]
                        self._hash_to_contour[hash] = new_contour
                        if edge_changed or offset_changed then
                            local world_ax = ax + entry.offset_x
                            local world_ay = ay + entry.offset_y
                            local world_bx = bx + entry.offset_x
                            local world_by = by + entry.offset_y
                            bvh:update_line_segment(hash, world_ax, world_ay, world_bx, world_by)
                            _write_segment_cache(self, hash, world_ax, world_ay, world_bx, world_by)
                            geometry_changed = true
                        end
                    end
                    entry.contours[contour_i] = new_contour
                end

                if contour_changed then
                    local paint_entries = self._hash_to_paint_entries
                    local paint_frames = self._hash_to_paint_frame
                    for i = 1, #entry.hashes do
                        local hash = entry.hashes[i]
                        paint_entries[hash] = nil
                        paint_frames[hash] = nil
                    end
                end

                if offset_changed then
                    local paint_frames = self._hash_to_paint_frame
                    for i = 1, #entry.hashes do
                        local frame = paint_frames[entry.hashes[i]]
                        if frame ~= nil then
                            frame[1] = frame[1] + offset_delta_x
                            frame[2] = frame[2] + offset_delta_y
                        end
                    end
                end
            end
        elseif entry.mode == ow.ContourType.KINEMATIC and offset_changed then
            for contour_i, contour in ipairs(entry.contours) do
                local contour_hashes = entry.contour_hashes[contour_i]
                for edge_i = 1, #contour_hashes do
                    local hash = contour_hashes[edge_i]
                    local cache_data = self._segment_cache_data
                    local cache_base = (hash - 1) * _segment_cache_stride
                    local ax, ay, bx, by
                    if cache_data[cache_base + _cache_ax_offset] ~= nil then
                        ax = cache_data[cache_base + _cache_ax_offset] + offset_delta_x
                        ay = cache_data[cache_base + _cache_ay_offset] + offset_delta_y
                        bx = cache_data[cache_base + _cache_bx_offset] + offset_delta_x
                        by = cache_data[cache_base + _cache_by_offset] + offset_delta_y
                        cache_data[cache_base + _cache_ax_offset] = cache_data[cache_base + _cache_ax_offset] + offset_delta_x
                        cache_data[cache_base + _cache_ay_offset] = cache_data[cache_base + _cache_ay_offset] + offset_delta_y
                        cache_data[cache_base + _cache_bx_offset] = cache_data[cache_base + _cache_bx_offset] + offset_delta_x
                        cache_data[cache_base + _cache_by_offset] = cache_data[cache_base + _cache_by_offset] + offset_delta_y
                        cache_data[cache_base + _cache_min_x_offset] = cache_data[cache_base + _cache_min_x_offset] + offset_delta_x
                        cache_data[cache_base + _cache_min_y_offset] = cache_data[cache_base + _cache_min_y_offset] + offset_delta_y
                        cache_data[cache_base + _cache_max_x_offset] = cache_data[cache_base + _cache_max_x_offset] + offset_delta_x
                        cache_data[cache_base + _cache_max_y_offset] = cache_data[cache_base + _cache_max_y_offset] + offset_delta_y
                        cache_data[cache_base + _cache_midpoint_x_offset] = cache_data[cache_base + _cache_midpoint_x_offset] + offset_delta_x
                        cache_data[cache_base + _cache_midpoint_y_offset] = cache_data[cache_base + _cache_midpoint_y_offset] + offset_delta_y
                    else
                        ax, ay, bx, by = contour:get_edge(edge_i)
                        ax, ay = ax + entry.offset_x, ay + entry.offset_y
                        bx, by = bx + entry.offset_x, by + entry.offset_y
                        _write_segment_cache(self, hash, ax, ay, bx, by)
                    end
                    bvh:update_line_segment(hash, ax, ay, bx, by)
                    self._hash_to_contour[hash] = contour
                    geometry_changed = true
                end
            end

            local paint_frames = self._hash_to_paint_frame
            for i = 1, #entry.hashes do
                local frame = paint_frames[entry.hashes[i]]
                if frame ~= nil then
                    frame[1] = frame[1] + offset_delta_x
                    frame[2] = frame[2] + offset_delta_y
                end
            end
        end

        if entry.should_query_is_active then
            local new_active = meta.call(object, _get_contour_is_active)
            if new_active ~= entry.is_active then
                for i = 1, #entry.hashes do
                    bvh:object_set_is_active(entry.hashes[i], new_active)
                end
                entry.is_active = new_active
                geometry_changed = true
            end
        end
    end

    if geometry_changed then
        local cache = self._subsegment_query_cache
        if cache ~= nil then table.clear(cache) end
        self._subsegment_query_cache_frame = nil
    end
end

--[[
--- @brief
function ow.ContourQuery:debug_draw(scene)
    if self._dbg ~= nil then
        love.graphics.circle("fill", self._dbg[1], self._dbg[2], 2)
        love.graphics.rectangle("line", self._dbg[3]:unpack())

        for x in values(self._dbg[4]) do
            love.graphics.line(x)
        end
    end

    meta.typecheck(scene, ow.OverworldScene)
    local hashes = self._bvh:get_object_hashes_in_aabb(scene:get_camera():get_world_bounds():unpack())

    --love.graphics.clear(0, 0, 0, 1)

    love.graphics.setLineWidth(1)
    for _, hash in ipairs(hashes) do
        local aabb = self._bvh:object_get_aabb(hash)
        local segment = self._hash_to_contour[hash]:get_vertices()

        love.graphics.setColor(0, 1, 0, 1)
        --love.graphics.rectangle("line", aabb:unpack())

        love.graphics.setColor(1, 1, 1, 0.25)
        --love.graphics.line(segment)
    end

    local cursor_x, cursor_y = scene:get_camera():screen_xy_to_world_xy(love.mouse.getPosition())
    local bounds = scene:get_camera():get_world_bounds()

    local player = scene:get_player()
    local color = rt.RGBA(rt.lcha_to_rgba(rt.LCHA(0.8, 1, math.fract(1 / 8 * rt.SceneManager:get_elapsed()), 1):unpack()))
    color:bind()
    local player_r = 2 * player:get_radius()
    love.graphics.setLineWidth(2)
    love.graphics.circle("line", cursor_x, cursor_y, player_r)

    if DEBUG_INPUT:get_is_down(rt.InputAction.CONFIRM) then
        self:add_paint(cursor_x, cursor_y, player_r, color)
        love.graphics.circle("fill", cursor_x, cursor_y, player_r)
    end

    local paint_segments = self._paint_segments_buffer or {}
    local paint_colors = self._paint_colors_buffer or {}
    self._paint_segments_buffer = paint_segments
    self._paint_colors_buffer = paint_colors

    local _, _, n_segments = self:get_paint(bounds, paint_segments, paint_colors)
    for i = 0, n_segments - 1 do
        local segment_base = i * 4
        local color_base = i * 4

        love.graphics.setColor(
            paint_colors[color_base + 1],
            paint_colors[color_base + 2],
            paint_colors[color_base + 3],
            paint_colors[color_base + 4]
        )
        love.graphics.line(
            paint_segments[segment_base + 1],
            paint_segments[segment_base + 2],
            paint_segments[segment_base + 3],
            paint_segments[segment_base + 4]
        )
    end

    local shadow_segments, shadow_tris = self:get_shadow_cast(
        cursor_x, cursor_y,
        bounds
    )

    love.graphics.setColor(1, 1, 1, 0.5)
    for _, segment in ipairs(shadow_segments) do
        love.graphics.line(segment)
    end

    for _, tri in ipairs(shadow_tris) do
        love.graphics.polygon("fill", tri)
    end
end
]]

do
    local _line_segment_filter = { [rt.BVHObjectType.LINE_SEGMENT] = true }

    local _edge_hash_offset = 1
    local _edge_ax_offset = 2
    local _edge_ay_offset = 3
    local _edge_bx_offset = 4
    local _edge_by_offset = 5
    local _edge_dx_offset = 6
    local _edge_dy_offset = 7
    local _edge_length_offset = 8
    local _edge_min_x_offset = 9
    local _edge_min_y_offset = 10
    local _edge_max_x_offset = 11
    local _edge_max_y_offset = 12
    local _edge_angle_start_offset = 13
    local _edge_angle_end_offset = 14
    local _edge_angle_a_offset = 15
    local _edge_angle_b_offset = 16
    local _edge_endpoint_a_in_bounds_offset = 17
    local _edge_endpoint_b_in_bounds_offset = 18
    local _edge_is_bound_offset = 19
    local _edge_stride = 19

    local _edge_no_angle = math.huge

    local _abs = math.abs
    local _min = math.min
    local _max = math.max
    local _sqrt = math.sqrt
    local _floor = math.floor
    local _ceil = math.ceil
    local _cos = math.cos
    local _sin = math.sin

    local _min2 = math.min2
    local _max2 = math.max2
    local _turn_right = math.turn_right
    local _clamp = math.clamp
    local _angle = math.angle
    local _normalize_angle = math.normalize_angle
    local _mix = math.mix1
    local _mix2 = math.mix2
    local _cross = math.cross2
    local _dot = math.dot2
    local _magnitude = math.magnitude2
    local _normalize = math.normalize2
    local _squared_distance = math.squared_distance2
    local _ray_intersection = math.ray_intersection

    local tau = math.tau
    local number_eps = 64 * math.eps

    local function _append_edge(
        edges, edge_count,
        hash, ax, ay, bx, by, is_bound,
        x, y, clip_x, clip_y, clip_circle, radius_squared, radius_tolerance,
        bounds_min_x, bounds_min_y, bounds_max_x, bounds_max_y,
        segment_cache_data, segment_cache_base
    )
        local dx, dy, length
        local min_x, min_y, max_x, max_y
        if segment_cache_base ~= nil then
            dx = segment_cache_data[segment_cache_base + _cache_dx_offset]
            dy = segment_cache_data[segment_cache_base + _cache_dy_offset]
            length = segment_cache_data[segment_cache_base + _cache_length_offset]
            min_x = segment_cache_data[segment_cache_base + _cache_min_x_offset]
            min_y = segment_cache_data[segment_cache_base + _cache_min_y_offset]
            max_x = segment_cache_data[segment_cache_base + _cache_max_x_offset]
            max_y = segment_cache_data[segment_cache_base + _cache_max_y_offset]
        else
            dx, dy = bx - ax, by - ay
            length = _magnitude(dx, dy)
            min_x, min_y = _min2(ax, ay, bx, by)
            max_x, max_y = _max2(ax, ay, bx, by)
        end
        local endpoint_a_distance_squared = _squared_distance(x, y, ax, ay)
        local endpoint_b_distance_squared = _squared_distance(x, y, bx, by)

        local angle_a = _edge_no_angle
        local angle_b = _edge_no_angle
        if endpoint_a_distance_squared > 0 then
            angle_a = _normalize_angle(_angle(ax - x, ay - y))
        end
        if endpoint_b_distance_squared > 0 then
            angle_b = _normalize_angle(_angle(bx - x, by - y))
        end

        local interval_start, interval_end = 0, 0
        if angle_a ~= _edge_no_angle and angle_b ~= _edge_no_angle then
            local low, high = _min(angle_a, angle_b), _max(angle_a, angle_b)
            if high - low > math.pi then
                interval_start = high
                interval_end = low + tau
            else
                interval_start = low
                interval_end = high
            end
        elseif angle_a ~= _edge_no_angle then
            interval_start, interval_end = angle_a, angle_a
        elseif angle_b ~= _edge_no_angle then
            interval_start, interval_end = angle_b, angle_b
        end

        local endpoint_a_in_bounds = 0
        local endpoint_b_in_bounds = 0
        local is_bound_value = 0
        if is_bound then
            is_bound_value = 1
        elseif clip_circle then
            if _squared_distance(clip_x, clip_y, ax, ay) <= radius_squared + radius_tolerance then
                endpoint_a_in_bounds = 1
            end
            if _squared_distance(clip_x, clip_y, bx, by) <= radius_squared + radius_tolerance then
                endpoint_b_in_bounds = 1
            end
        else
            if ax >= bounds_min_x and ax <= bounds_max_x
                and ay >= bounds_min_y and ay <= bounds_max_y
            then
                endpoint_a_in_bounds = 1
            end
            if bx >= bounds_min_x and bx <= bounds_max_x
                and by >= bounds_min_y and by <= bounds_max_y
            then
                endpoint_b_in_bounds = 1
            end
        end

        local base = edge_count * _edge_stride
        edges[base + _edge_hash_offset] = hash
        edges[base + _edge_ax_offset] = ax
        edges[base + _edge_ay_offset] = ay
        edges[base + _edge_bx_offset] = bx
        edges[base + _edge_by_offset] = by
        edges[base + _edge_dx_offset] = dx
        edges[base + _edge_dy_offset] = dy
        edges[base + _edge_length_offset] = length
        edges[base + _edge_min_x_offset] = min_x
        edges[base + _edge_min_y_offset] = min_y
        edges[base + _edge_max_x_offset] = max_x
        edges[base + _edge_max_y_offset] = max_y
        edges[base + _edge_angle_start_offset] = interval_start
        edges[base + _edge_angle_end_offset] = interval_end
        edges[base + _edge_angle_a_offset] = angle_a
        edges[base + _edge_angle_b_offset] = angle_b
        edges[base + _edge_endpoint_a_in_bounds_offset] = endpoint_a_in_bounds
        edges[base + _edge_endpoint_b_in_bounds_offset] = endpoint_b_in_bounds
        edges[base + _edge_is_bound_offset] = is_bound_value
        return edge_count + 1
    end

    local function _add_angle(angles, angle_count, px, py, x, y)
        local dx, dy = px - x, py - y
        if _dot(dx, dy, dx, dy) > 0 then
            angle_count = angle_count + 1
            angles[angle_count] = _normalize_angle(_angle(dx, dy))
        end
        return angle_count
    end

    local function _ray_segment_intersection(
        edges, edge_i, dir_x, dir_y,
        x, y, geometry_eps
    )
        local base = (edge_i - 1) * _edge_stride
        local ax = edges[base + _edge_ax_offset]
        local ay = edges[base + _edge_ay_offset]
        local bx = edges[base + _edge_bx_offset]
        local by = edges[base + _edge_by_offset]
        local dx = edges[base + _edge_dx_offset]
        local dy = edges[base + _edge_dy_offset]
        local edge_length = edges[base + _edge_length_offset]
        local qx, qy = ax - x, ay - y
        local denominator = _cross(dir_x, dir_y, dx, dy)
        local determinant_epsilon = number_eps * edge_length

        if _abs(denominator) <= determinant_epsilon then
            if _abs(_cross(qx, qy, dir_x, dir_y)) > geometry_eps then
                return nil
            end

            local da = _dot(qx, qy, dir_x, dir_y)
            local dbx, dby = bx - x, by - y
            local db = _dot(dbx, dby, dir_x, dir_y)
            local segment_start = _min(da, db)
            local segment_end = _max(da, db)
            if segment_end >= -geometry_eps then
                local distance = _max(0, segment_start)
                local offset_x, offset_y = dir_x * distance, dir_y * distance
                local hit_x, hit_y = x + offset_x, y + offset_y
                return distance, hit_x, hit_y, segment_end
            end

            return nil
        end

        local distance = _cross(qx, qy, dx, dy) / denominator
        local u = _cross(qx, qy, dir_x, dir_y) / denominator
        if distance < -geometry_eps
            or u < -number_eps
            or u > 1 + number_eps
        then
            return nil
        end

        distance = _max(0, distance)
        local offset_x, offset_y = dir_x * distance, dir_y * distance
        local hit_x, hit_y = x + offset_x, y + offset_y

        return distance, hit_x, hit_y
    end

    local function _get_boundary_point(
        cos_cache, sin_cache, edges, edge_i, ray_angle,
        x, y, geometry_eps
    )
        local dir_x = cos_cache[ray_angle]
        local dir_y = sin_cache[ray_angle]
        if dir_x == nil then
            dir_x = _cos(ray_angle)
            dir_y = _sin(ray_angle)
            cos_cache[ray_angle] = dir_x
            sin_cache[ray_angle] = dir_y
        end

        local _, hit_x, hit_y = _ray_segment_intersection(
            edges, edge_i, dir_x, dir_y,
            x, y, geometry_eps
        )
        if hit_x ~= nil then return hit_x, hit_y end

        local base = (edge_i - 1) * _edge_stride
        local ax = edges[base + _edge_ax_offset]
        local ay = edges[base + _edge_ay_offset]
        local dx = edges[base + _edge_dx_offset]
        local dy = edges[base + _edge_dy_offset]
        local edge_length = edges[base + _edge_length_offset]

        local denominator = _cross(dir_x, dir_y, dx, dy)
        if _abs(denominator) <= number_eps * edge_length then return nil end

        local qx, qy = ax - x, ay - y
        local distance = _cross(qx, qy, dx, dy) / denominator
        if distance < -geometry_eps then
            return nil
        end

        distance = _max(0, distance)
        local offset_x, offset_y = dir_x * distance, dir_y * distance
        hit_x, hit_y = x + offset_x, y + offset_y

        return hit_x, hit_y
    end

    local function _get_aabb_ray_interval(
        x, y, dir_x, dir_y,
        bounds_min_x, bounds_min_y, bounds_max_x, bounds_max_y
    )
        local t_min = -math.huge
        local t_max = math.huge

        if _abs(dir_x) <= number_eps then
            if x < bounds_min_x or x > bounds_max_x then return nil end
        else
            local t1 = (bounds_min_x - x) / dir_x
            local t2 = (bounds_max_x - x) / dir_x
            if t1 > t2 then t1, t2 = t2, t1 end
            t_min = _max(t_min, t1)
            t_max = _min(t_max, t2)
        end

        if _abs(dir_y) <= number_eps then
            if y < bounds_min_y or y > bounds_max_y then return nil end
        else
            local t1 = (bounds_min_y - y) / dir_y
            local t2 = (bounds_max_y - y) / dir_y
            if t1 > t2 then t1, t2 = t2, t1 end
            t_min = _max(t_min, t1)
            t_max = _min(t_max, t2)
        end

        local t_enter = _max(0, t_min)
        local interval_epsilon = number_eps * _max(1, _abs(t_enter), _abs(t_max))
        if t_max < t_enter - interval_epsilon then return nil end
        if t_max < t_enter then t_enter = t_max end
        return t_enter, t_max
    end

    local function _push_current(
        result, edges, hash_to_entry, hash_to_contour,
        current_edge_i, ax, ay, bx, by,
        x, y, clip_x, clip_y, radius_squared, geometry_eps, clip_circle,
        bounds_min_x, bounds_min_y, bounds_max_x, bounds_max_y
    )
        if current_edge_i == nil then return nil end

        local edge_base = (current_edge_i - 1) * _edge_stride
        if edges[edge_base + _edge_is_bound_offset] ~= 0 then return nil end

        if clip_circle then
            local dx, dy = bx - ax, by - ay
            local fx, fy = ax - clip_x, ay - clip_y
            local a = _dot(dx, dy, dx, dy)
            local b = 2 * _dot(fx, fy, dx, dy)
            local c = _dot(fx, fy, fx, fy) - radius_squared
            local discriminant = b * b - 4 * a * c
            local discriminant_tolerance = number_eps * _max(_abs(b * b), _abs(4 * a * c))
            if discriminant < -discriminant_tolerance then
                return nil
            end

            local root = _sqrt(_max(0, discriminant))
            local denominator = 2 * a
            local t0 = (-b - root) / denominator
            local t1 = (-b + root) / denominator
            local t_start = _max(0, t0)
            local t_end = _min(1, t1)
            if t_start > t_end + number_eps then
                return nil
            end

            t_start = _clamp(t_start, 0, 1)
            t_end = _clamp(t_end, 0, 1)
            local original_ax, original_ay = ax, ay
            ax, ay = _mix2(original_ax, original_ay, bx, by, t_start)
            bx, by = _mix2(original_ax, original_ay, bx, by, t_end)
        else
            -- liang-barsky
            local dx, dy = bx - ax, by - ay
            local t_start, t_end = 0, 1
            local is_visible = true
            local p, q = -dx, ax - bounds_min_x
            if p == 0 then
                if q < 0 then is_visible = false end
            else
                local ratio = q / p
                if p < 0 then
                    if ratio > t_end then is_visible = false
                    elseif ratio > t_start then t_start = ratio end
                else
                    if ratio < t_start then is_visible = false
                    elseif ratio < t_end then t_end = ratio end
                end
            end
            if is_visible then
                p, q = dx, bounds_max_x - ax
                if p == 0 then
                    if q < 0 then is_visible = false end
                else
                    local ratio = q / p
                    if p < 0 then
                        if ratio > t_end then is_visible = false
                        elseif ratio > t_start then t_start = ratio end
                    else
                        if ratio < t_start then is_visible = false
                        elseif ratio < t_end then t_end = ratio end
                    end
                end
            end
            if is_visible then
                p, q = -dy, ay - bounds_min_y
                if p == 0 then
                    if q < 0 then is_visible = false end
                else
                    local ratio = q / p
                    if p < 0 then
                        if ratio > t_end then is_visible = false
                        elseif ratio > t_start then t_start = ratio end
                    else
                        if ratio < t_start then is_visible = false
                        elseif ratio < t_end then t_end = ratio end
                    end
                end
            end
            if is_visible then
                p, q = dy, bounds_max_y - ay
                if p == 0 then
                    if q < 0 then is_visible = false end
                else
                    local ratio = q / p
                    if p < 0 then
                        if ratio > t_end then is_visible = false
                        elseif ratio > t_start then t_start = ratio end
                    else
                        if ratio < t_start then is_visible = false
                        elseif ratio < t_end then t_end = ratio end
                    end
                end
            end

            if not is_visible or t_start > t_end then
                return nil
            end
            local original_ax, original_ay = ax, ay
            ax, ay = _mix2(original_ax, original_ay, bx, by, t_start)
            bx, by = _mix2(original_ax, original_ay, bx, by, t_end)
        end

        local dx, dy = bx - ax, by - ay
        local length = _magnitude(dx, dy)
        if length > geometry_eps then
            local normal_x, normal_y = _turn_right(dx, dy)
            normal_x, normal_y = _normalize(normal_x, normal_y)
            local midpoint_x, midpoint_y = _mix2(ax, ay, bx, by, 0.5)
            local to_query_x, to_query_y = x - midpoint_x, y - midpoint_y
            if _dot(normal_x, normal_y, to_query_x, to_query_y) < 0 then
                normal_x, normal_y = -normal_x, -normal_y
            end

            local hash = edges[edge_base + _edge_hash_offset]
            result[#result + 1] = {
                edge = hash,
                hash = hash,
                entry = hash_to_entry[hash],
                contour = hash_to_contour[hash],
                ax = ax,
                ay = ay,
                bx = bx,
                by = by,
                normal_x = normal_x,
                normal_y = normal_y
            }
        end

        return nil
    end


    function ow.ContourQuery:_query_visible_subsegments(
        x, y, clip_x, clip_y,
        bounds_min_x, bounds_min_y, bounds_max_x, bounds_max_y,
        clip_circle, radius, compute_polygon, category_mask
    )
        local frame_index = rt.SceneManager:get_frame_index()
        if self._subsegment_query_cache_frame ~= frame_index then
            table.clear(self._subsegment_query_cache or {})
            self._subsegment_query_cache_frame = frame_index
        end

        local function pixel(value)
            return math.floor(value + 0.5)
        end

        local cache_key = table.concat({
            pixel(x), pixel(y),
            pixel(clip_x), pixel(clip_y),
            pixel(bounds_min_x), pixel(bounds_min_y),
            pixel(bounds_max_x), pixel(bounds_max_y),
            clip_circle and 1 or 0,
            radius ~= nil and pixel(radius) or 0,
            compute_polygon and 1 or 0,
            tostring(category_mask or 0)
        }, ":")

        if self._subsegment_query_cache == nil then
            self._subsegment_query_cache = {}
        end
        local cached = self._subsegment_query_cache[cache_key]
        if cached ~= nil then
            return cached[1], cached[2]
        end

        local function cache_result(result, tris)
            self._subsegment_query_cache[cache_key] = { result, tris }
            return result, tris
        end

        local bounds_width = bounds_max_x - bounds_min_x
        local bounds_height = bounds_max_y - bounds_min_y
        local radius_squared = clip_circle and radius * radius or 0
        local radius_tolerance = 0
        local geometry_eps = 1e-7 * _max(1, clip_circle and radius or _max(bounds_width, bounds_height))
        local origin_inside_circle = false
        local clip_to_aabb = not clip_circle or compute_polygon

        if clip_circle then
            radius_tolerance = 2 * radius * geometry_eps + geometry_eps * geometry_eps
            origin_inside_circle = _squared_distance(clip_x, clip_y, x, y) <= radius_squared + radius_tolerance
        end

        local scratch = self._visibility_scratch
        if scratch == nil then
            scratch = {
                edges = table.new(1024, 0),
                query_hashes = {},
                angles = table.new(4096, 0),
                edge_order = {},
                unique_angles = table.new(4096, 0),
                sector_mid_angles = table.new(4096, 0),
                edge_start_events = {},
                edge_end_events = {},
                active_edges = {},
                active_positions = {},
                cos_cache = {},
                sin_cache = {}
            }
            self._visibility_scratch = scratch
        end

        local edges = scratch.edges
        table.clear(edges)
        local edge_count = 0

        local hashes = self._bvh:get_object_hashes_in_aabb_into(
            bounds_min_x, bounds_min_y,
            bounds_width, bounds_height,
            scratch.query_hashes,
            _line_segment_filter,
            category_mask
        )
        if #hashes == 0 and not compute_polygon and clip_circle then return cache_result({}) end

        local hash_to_entry = self._hash_to_entry
        local hash_to_contour = self._hash_to_contour
        local segment_cache_data = self._segment_cache_data

        for i = 1, #hashes do
            local hash = hashes[i]
            local segment_cache_base = (hash - 1) * _segment_cache_stride
            local entry = hash_to_entry[hash]

            if segment_cache_data[segment_cache_base + _cache_ax_offset] ~= nil
                and (entry == nil or entry.is_active ~= false)
            then
                local ax = segment_cache_data[segment_cache_base + _cache_ax_offset]
                local ay = segment_cache_data[segment_cache_base + _cache_ay_offset]
                local bx = segment_cache_data[segment_cache_base + _cache_bx_offset]
                local by = segment_cache_data[segment_cache_base + _cache_by_offset]
                local dx = segment_cache_data[segment_cache_base + _cache_dx_offset]
                local dy = segment_cache_data[segment_cache_base + _cache_dy_offset]
                local length_squared = segment_cache_data[segment_cache_base + _cache_length_squared_offset]

                if length_squared > 0 then
                    local query_to_a_x, query_to_a_y = x - ax, y - ay
                    local t = _clamp(_dot(query_to_a_x, query_to_a_y, dx, dy) / length_squared, 0, 1)
                    local closest_x, closest_y = _mix2(ax, ay, bx, by, t)
                    if not clip_circle or compute_polygon or not origin_inside_circle
                        or _squared_distance(clip_x, clip_y, closest_x, closest_y) <= radius_squared + radius_tolerance
                    then
                        edge_count = _append_edge(
                            edges, edge_count,
                            hash, ax, ay, bx, by, false,
                            x, y, clip_x, clip_y, clip_circle, radius_squared, radius_tolerance,
                            bounds_min_x, bounds_min_y, bounds_max_x, bounds_max_y,
                            segment_cache_data, segment_cache_base
                        )
                    end
                end
            end
        end

        if edge_count == 0 and not compute_polygon then return cache_result({}) end
        if compute_polygon or not clip_circle then
            edge_count = _append_edge(
                edges, edge_count,
                math.huge, bounds_min_x, bounds_min_y, bounds_max_x, bounds_min_y, true,
                x, y, clip_x, clip_y, clip_circle, radius_squared, radius_tolerance,
                bounds_min_x, bounds_min_y, bounds_max_x, bounds_max_y
            )

            edge_count = _append_edge(
                edges, edge_count,
                math.huge, bounds_max_x, bounds_min_y, bounds_max_x, bounds_max_y, true,
                x, y, clip_x, clip_y, clip_circle, radius_squared, radius_tolerance,
                bounds_min_x, bounds_min_y, bounds_max_x, bounds_max_y
            )

            edge_count = _append_edge(
                edges, edge_count,
                math.huge, bounds_max_x, bounds_max_y, bounds_min_x, bounds_max_y, true,
                x, y, clip_x, clip_y, clip_circle, radius_squared, radius_tolerance,
                bounds_min_x, bounds_min_y, bounds_max_x, bounds_max_y
            )

            edge_count = _append_edge(
                edges, edge_count,
                math.huge, bounds_min_x, bounds_max_y, bounds_min_x, bounds_min_y, true,
                x, y, clip_x, clip_y, clip_circle, radius_squared, radius_tolerance,
                bounds_min_x, bounds_min_y, bounds_max_x, bounds_max_y
            )
        end

        if edge_count == 0 then
            if compute_polygon then return cache_result({}, {}) else return cache_result({}) end
        end

        local angles = scratch.angles
        table.clear(angles)
        local angle_count = 0

        for edge_i = 1, edge_count do
            local base = (edge_i - 1) * _edge_stride
            local angle_a = edges[base + _edge_angle_a_offset]
            local angle_b = edges[base + _edge_angle_b_offset]
            local is_bound = edges[base + _edge_is_bound_offset] == 1

            if ((clip_circle and (compute_polygon or not origin_inside_circle)) or is_bound
                or edges[base + _edge_endpoint_a_in_bounds_offset] == 1)
                and angle_a ~= _edge_no_angle
            then
                angle_count = angle_count + 1
                angles[angle_count] = angle_a
            end

            if ((clip_circle and (compute_polygon or not origin_inside_circle)) or is_bound
                or edges[base + _edge_endpoint_b_in_bounds_offset] == 1)
                and angle_b ~= _edge_no_angle
            then
                angle_count = angle_count + 1
                angles[angle_count] = angle_b
            end

            if clip_circle then
                local ax = edges[base + _edge_ax_offset]
                local ay = edges[base + _edge_ay_offset]
                local dx = edges[base + _edge_dx_offset]
                local dy = edges[base + _edge_dy_offset]
                local fx, fy = ax - clip_x, ay - clip_y
                local a = _dot(dx, dy, dx, dy)
                local b = 2 * _dot(fx, fy, dx, dy)
                local c = _dot(fx, fy, fx, fy) - radius_squared
                local discriminant = b * b - 4 * a * c
                local discriminant_tolerance = number_eps * _max(_abs(b * b), _abs(4 * a * c))
                if discriminant >= -discriminant_tolerance then
                    local root = _sqrt(_max(0, discriminant))
                    local denominator = 2 * a
                    local t1 = (-b - root) / denominator
                    local t2 = (-b + root) / denominator
                    local bx = edges[base + _edge_bx_offset]
                    local by = edges[base + _edge_by_offset]

                    if t1 >= -number_eps and t1 <= 1 + number_eps then
                        local px, py = _mix2(ax, ay, bx, by, _clamp(t1, 0, 1))
                        angle_count = _add_angle(angles, angle_count, px, py, x, y)
                    end

                    if t2 >= -number_eps and t2 <= 1 + number_eps then
                        local px, py = _mix2(ax, ay, bx, by, _clamp(t2, 0, 1))
                        angle_count = _add_angle(angles, angle_count, px, py, x, y)
                    end
                end
            end
        end

        local edge_order = scratch.edge_order
        table.clear(edge_order)
        for i = 1, edge_count do
            edge_order[i] = i
        end

        table.sort(edge_order, function(a_i, b_i)
            local a_base = (a_i - 1) * _edge_stride
            local b_base = (b_i - 1) * _edge_stride
            local a_min_x = edges[a_base + _edge_min_x_offset]
            local b_min_x = edges[b_base + _edge_min_x_offset]
            if a_min_x == b_min_x then
                local a_min_y = edges[a_base + _edge_min_y_offset]
                local b_min_y = edges[b_base + _edge_min_y_offset]
                if a_min_y == b_min_y then
                    return edges[a_base + _edge_hash_offset] < edges[b_base + _edge_hash_offset]
                end
                return a_min_y < b_min_y
            end
            return a_min_x < b_min_x
        end)

        for order_i = 1, edge_count - 1 do
            local a_base = (edge_order[order_i] - 1) * _edge_stride
            local a_min_y = edges[a_base + _edge_min_y_offset]
            local a_max_x = edges[a_base + _edge_max_x_offset]
            local a_max_y = edges[a_base + _edge_max_y_offset]
            local a_ax = edges[a_base + _edge_ax_offset]
            local a_ay = edges[a_base + _edge_ay_offset]
            local a_dx = edges[a_base + _edge_dx_offset]
            local a_dy = edges[a_base + _edge_dy_offset]

            for order_j = order_i + 1, edge_count do
                local b_base = (edge_order[order_j] - 1) * _edge_stride
                local b_min_x = edges[b_base + _edge_min_x_offset]
                if b_min_x > a_max_x then break end

                local b_min_y = edges[b_base + _edge_min_y_offset]
                local b_max_y = edges[b_base + _edge_max_y_offset]
                if b_min_y <= a_max_y and a_min_y <= b_max_y then
                    local b_ax = edges[b_base + _edge_ax_offset]
                    local b_ay = edges[b_base + _edge_ay_offset]
                    local b_bx = edges[b_base + _edge_bx_offset]
                    local b_by = edges[b_base + _edge_by_offset]
                    local b_dx = edges[b_base + _edge_dx_offset]
                    local b_dy = edges[b_base + _edge_dy_offset]
                    local a_bx = edges[a_base + _edge_bx_offset]
                    local a_by = edges[a_base + _edge_by_offset]

                    local shares_endpoint =
                    (a_ax == b_ax and a_ay == b_ay)
                        or (a_ax == b_bx and a_ay == b_by)
                        or (a_bx == b_ax and a_by == b_ay)
                        or (a_bx == b_bx and a_by == b_by)

                    if not shares_endpoint then
                        local det = _cross(a_dx, a_dy, b_dx, b_dy)
                        if _abs(det) >= number_eps then
                            local delta_x, delta_y = b_ax - a_ax, b_ay - a_ay
                            local t = _cross(delta_x, delta_y, b_dx, b_dy) / det
                            local u = _cross(delta_x, delta_y, a_dx, a_dy) / det

                            if t >= -number_eps and t <= 1 + number_eps
                                and u >= -number_eps and u <= 1 + number_eps
                            then
                                t = _clamp(t, 0, 1)
                                local intersection_x = a_ax + a_dx * t
                                local intersection_y = a_ay + a_dy * t

                                if intersection_x >= bounds_min_x and intersection_x <= bounds_max_x
                                    and intersection_y >= bounds_min_y and intersection_y <= bounds_max_y
                                    and (not clip_circle or compute_polygon or not origin_inside_circle
                                    or _squared_distance(clip_x, clip_y, intersection_x, intersection_y) <= radius_squared + radius_tolerance)
                                then
                                    angle_count = _add_angle(angles, angle_count, intersection_x, intersection_y, x, y)
                                end
                            end
                        end
                    end
                end
            end
        end

        table.sort(angles)
        local unique_angles = scratch.unique_angles
        table.clear(unique_angles)
        local unique_angle_count = 0
        for i = 1, angle_count do
            local value = angles[i]
            local previous = unique_angles[unique_angle_count]
            if previous == nil or value > previous + number_eps then
                unique_angle_count = unique_angle_count + 1
                unique_angles[unique_angle_count] = value
            end
        end

        if unique_angle_count > 1
            and unique_angles[1] + tau - unique_angles[unique_angle_count] <= number_eps
        then
            unique_angles[unique_angle_count] = nil
            unique_angle_count = unique_angle_count - 1
        end

        if unique_angle_count < 2 then
            if compute_polygon then return cache_result({}, {}) else return cache_result({}) end
        end

        local sector_mid_angles = scratch.sector_mid_angles
        table.clear(sector_mid_angles)
        for i = 1, unique_angle_count do
            local angle1 = unique_angles[i]
            local angle2 = unique_angles[i % unique_angle_count + 1]

            if angle2 <= angle1 then angle2 = angle2 + tau end
            sector_mid_angles[i] = _mix(angle1, angle2, 0.5)
        end

        local edge_start_events = scratch.edge_start_events
        local edge_end_events = scratch.edge_end_events
        for _, bucket in pairs(edge_start_events) do table.clear(bucket) end
        for _, bucket in pairs(edge_end_events) do table.clear(bucket) end
        local sweep_start = sector_mid_angles[1]
        local sweep_end = sector_mid_angles[unique_angle_count]

        for edge_i = 1, edge_count do
            local base = (edge_i - 1) * _edge_stride
            local interval_start = edges[base + _edge_angle_start_offset]
            local interval_end = edges[base + _edge_angle_end_offset]
            local first_offset = _ceil((sweep_start - interval_end) / tau)
            local last_offset = _floor((sweep_end - interval_start) / tau)
            for offset = first_offset, last_offset do
                local start_angle = interval_start + offset * tau
                local end_angle = interval_end + offset * tau
                if start_angle < sweep_start then start_angle = sweep_start end
                if end_angle > sweep_end then end_angle = sweep_end end

                local low, high = 1, unique_angle_count + 1
                while low < high do
                    local middle = _floor((low + high) * 0.5)
                    if sector_mid_angles[middle] < start_angle then
                        low = middle + 1
                    else
                        high = middle
                    end
                end

                local first_sector = low

                low, high = 1, unique_angle_count + 1
                while low < high do
                    local middle = _floor((low + high) * 0.5)
                    if sector_mid_angles[middle] <= end_angle then
                        low = middle + 1
                    else
                        high = middle
                    end
                end

                local last_sector = low - 1

                if first_sector <= last_sector
                    and first_sector <= unique_angle_count
                    and last_sector >= 1
                then
                    local starts = edge_start_events[first_sector]
                    if starts == nil then
                        starts = {}
                        edge_start_events[first_sector] = starts
                    end
                    starts[#starts + 1] = edge_i

                    local ends = edge_end_events[last_sector]
                    if ends == nil then
                        ends = {}
                        edge_end_events[last_sector] = ends
                    end
                    ends[#ends + 1] = edge_i
                end
            end
        end

        local active_edges = scratch.active_edges
        local active_positions = scratch.active_positions
        local cos_cache, sin_cache = scratch.cos_cache, scratch.sin_cache
        table.clear(active_edges)
        table.clear(active_positions)
        table.clear(cos_cache)
        table.clear(sin_cache)

        local result = {}
        local tris = {}
        local current_edge_i = nil
        local current_ax, current_ay, current_bx, current_by

        for sector_i = 1, unique_angle_count do
            local starts = edge_start_events[sector_i]
            if starts ~= nil then
                for i = 1, #starts do
                    local edge_i = starts[i]
                    if active_positions[edge_i] == nil then
                        local index = #active_edges + 1
                        active_edges[index] = edge_i
                        active_positions[edge_i] = index
                    end
                end
            end

            local angle1 = unique_angles[sector_i]
            local angle2 = unique_angles[sector_i % unique_angle_count + 1]
            if angle2 <= angle1 then angle2 = angle2 + tau end
            local midpoint_angle = sector_mid_angles[sector_i]
            local dir_x, dir_y = _cos(midpoint_angle), _sin(midpoint_angle)

            local ray_enter, ray_exit
            if clip_to_aabb then
                ray_enter, ray_exit = _get_aabb_ray_interval(
                    x, y, dir_x, dir_y,
                    bounds_min_x, bounds_min_y, bounds_max_x, bounds_max_y
                )
            end

            local nearest_edge_i = nil
            local nearest_distance = math.huge
            if not clip_to_aabb or ray_enter ~= nil then
                for candidate_i = 1, #active_edges do
                    local edge_i = active_edges[candidate_i]
                    local edge_base = (edge_i - 1) * _edge_stride

                    if edges[edge_base + _edge_is_bound_offset] == 0 then
                        local distance, _, _, overlap_end = _ray_segment_intersection(
                            edges, edge_i, dir_x, dir_y,
                            x, y, geometry_eps
                        )

                        if distance ~= nil and clip_to_aabb then
                            if overlap_end ~= nil and distance < ray_enter
                                and overlap_end >= ray_enter - geometry_eps
                            then
                                distance = ray_enter
                            end
                            if distance < ray_enter - geometry_eps
                                or distance > ray_exit + geometry_eps
                            then
                                distance = nil
                            end
                        end

                        local edge_hash = edges[edge_base + _edge_hash_offset]
                        if distance ~= nil
                            and (distance < nearest_distance
                            or (distance == nearest_distance
                            and (nearest_edge_i == nil
                            or edge_hash < edges[(nearest_edge_i - 1) * _edge_stride + _edge_hash_offset])))
                        then
                            nearest_distance = distance
                            nearest_edge_i = edge_i
                        end
                    end
                end
            end

            if compute_polygon and clip_to_aabb and ray_enter ~= nil then
                local dir1_x, dir1_y = _cos(angle1), _sin(angle1)
                local dir2_x, dir2_y = _cos(angle2), _sin(angle2)
                local enter1, exit1 = _get_aabb_ray_interval(
                    x, y, dir1_x, dir1_y,
                    bounds_min_x, bounds_min_y, bounds_max_x, bounds_max_y
                )
                local enter2, exit2 = _get_aabb_ray_interval(
                    x, y, dir2_x, dir2_y,
                    bounds_min_x, bounds_min_y, bounds_max_x, bounds_max_y
                )

                if enter1 ~= nil and enter2 ~= nil then
                    local start1_x = x + dir1_x * enter1
                    local start1_y = y + dir1_y * enter1
                    local start2_x = x + dir2_x * enter2
                    local start2_y = y + dir2_y * enter2
                    local stop1 = exit1
                    local stop2 = exit2

                    if nearest_edge_i ~= nil then
                        local edge_point_x, edge_point_y = _get_boundary_point(
                            cos_cache, sin_cache, edges, nearest_edge_i, angle1,
                            x, y, geometry_eps
                        )
                        if edge_point_x ~= nil then
                            local edge_distance = _dot(
                                edge_point_x - x, edge_point_y - y,
                                dir1_x, dir1_y
                            )
                            stop1 = _clamp(edge_distance, enter1, exit1)
                        else
                            stop1 = exit1
                        end

                        edge_point_x, edge_point_y = _get_boundary_point(
                            cos_cache, sin_cache, edges, nearest_edge_i, angle2,
                            x, y, geometry_eps
                        )
                        if edge_point_x ~= nil then
                            local edge_distance = _dot(
                                edge_point_x - x, edge_point_y - y,
                                dir2_x, dir2_y
                            )
                            stop2 = _clamp(edge_distance, enter2, exit2)
                        else
                            stop2 = exit2
                        end
                    end

                    local stop1_x = x + dir1_x * stop1
                    local stop1_y = y + dir1_y * stop1
                    local stop2_x = x + dir2_x * stop2
                    local stop2_y = y + dir2_y * stop2

                    if _abs(_cross(
                        stop1_x - start1_x, stop1_y - start1_y,
                        stop2_x - start1_x, stop2_y - start1_y
                    )) > number_eps then
                        tris[#tris + 1] = {
                            start1_x, start1_y,
                            stop1_x, stop1_y,
                            stop2_x, stop2_y
                        }
                    end
                    if _abs(_cross(
                        stop2_x - start1_x, stop2_y - start1_y,
                        start2_x - start1_x, start2_y - start1_y
                    )) > number_eps then
                        tris[#tris + 1] = {
                            start1_x, start1_y,
                            stop2_x, stop2_y,
                            start2_x, start2_y
                        }
                    end
                end
            end

            if nearest_edge_i == nil then
                current_edge_i = _push_current(
                    result, edges, hash_to_entry, hash_to_contour,
                    current_edge_i, current_ax, current_ay, current_bx, current_by,
                    x, y, clip_x, clip_y, radius_squared, geometry_eps, clip_circle,
                    bounds_min_x, bounds_min_y, bounds_max_x, bounds_max_y
                )
            else
                local start_x, start_y = _get_boundary_point(
                    cos_cache, sin_cache, edges, nearest_edge_i, angle1,
                    x, y, geometry_eps
                )

                local end_x, end_y = _get_boundary_point(
                    cos_cache, sin_cache, edges, nearest_edge_i, angle2,
                    x, y, geometry_eps
                )

                if start_x == nil or end_x == nil then
                    current_edge_i = _push_current(
                        result, edges, hash_to_entry, hash_to_contour,
                        current_edge_i, current_ax, current_ay, current_bx, current_by,
                        x, y, clip_x, clip_y, radius_squared, geometry_eps, clip_circle,
                        bounds_min_x, bounds_min_y, bounds_max_x, bounds_max_y
                    )
                else
                    local nearest_edge_base = (nearest_edge_i - 1) * _edge_stride
                    if edges[nearest_edge_base + _edge_is_bound_offset] == 1 then
                        current_edge_i = _push_current(
                            result, edges, hash_to_entry, hash_to_contour,
                            current_edge_i, current_ax, current_ay, current_bx, current_by,
                            x, y, clip_x, clip_y, radius_squared, geometry_eps, clip_circle,
                            bounds_min_x, bounds_min_y, bounds_max_x, bounds_max_y
                        )
                    elseif current_edge_i ~= nearest_edge_i then
                        _push_current(
                            result, edges, hash_to_entry, hash_to_contour,
                            current_edge_i, current_ax, current_ay, current_bx, current_by,
                            x, y, clip_x, clip_y, radius_squared, geometry_eps, clip_circle,
                            bounds_min_x, bounds_min_y, bounds_max_x, bounds_max_y
                        )

                        current_edge_i = nearest_edge_i
                        current_ax, current_ay = start_x, start_y
                        current_bx, current_by = end_x, end_y
                    else
                        current_bx, current_by = end_x, end_y
                    end
                end
            end

            local ends = edge_end_events[sector_i]
            if ends ~= nil then
                for i = 1, #ends do
                    local edge_i = ends[i]
                    local index = active_positions[edge_i]
                    if index ~= nil then
                        local last_index = #active_edges
                        local last_edge_i = active_edges[last_index]
                        active_edges[index] = last_edge_i
                        active_positions[last_edge_i] = index
                        active_edges[last_index] = nil
                        active_positions[edge_i] = nil
                    end
                end
            end
        end

        current_edge_i = _push_current(
            result, edges, hash_to_entry, hash_to_contour,
            current_edge_i, current_ax, current_ay, current_bx, current_by,
            x, y, clip_x, clip_y, radius_squared, geometry_eps, clip_circle,
            bounds_min_x, bounds_min_y, bounds_max_x, bounds_max_y
        )

        if #result > 1 and result[1].hash == result[#result].hash then
            local first = table.remove(result, 1)
            local last = result[#result]
            last.bx = first.bx
            last.by = first.by
            local ax, ay = last.ax, last.ay
            local bx, by = last.bx, last.by
            local dx, dy = bx - ax, by - ay
            local length = _magnitude(dx, dy)
            if length > geometry_eps then
                local normal_x, normal_y = _normalize(_turn_right(dx, dy))

                local midpoint_x, midpoint_y = _mix2(ax, ay, bx, by, 0.5)
                local to_query_x, to_query_y = x - midpoint_x, y - midpoint_y

                if _dot(normal_x, normal_y, to_query_x, to_query_y) < 0 then
                    normal_x, normal_y = -normal_x, -normal_y
                end

                last.normal_x, last.normal_y = normal_x, normal_y
            end
        end

        if compute_polygon then
            return cache_result(result, tris)
        else
            return cache_result(result)
        end
    end
end

do

    --- @brief
    function ow.ContourQuery:get_mirror_images(px, py, aabb)
        meta.typecheck(px, mt.Number, py, mt.Number, aabb, rt.AABB)

        local aabb_x, aabb_y, aabb_w, aabb_height = aabb:unpack()
        if aabb_w <= 0 or aabb_height <= 0 then
            return {}
        end

        local subsegments = self:_query_visible_subsegments(
            px, py, -- origin xy
            aabb_x, aabb_y, -- circle center
            aabb_x, aabb_y, -- bounds min xy
            aabb_x + aabb_w, aabb_y + aabb_height, -- bounds max xy
            false, nil, -- no circle clipping
            false, -- no polygon
            ow.ContourTag.MIRROR
        )

        local best_by_source = {}
        for result in values(subsegments) do
            local ax, ay = result.ax, result.ay
            local bx, by = result.bx, result.by
            local dx, dy = bx - ax, by - ay
            local length_squared = dx * dx + dy * dy

            if length_squared > math.eps then
                local t = math.clamp(
                    math.dot(px - ax, py - ay, dx, dy) / length_squared,
                    0,
                    1
                )
                local closest_x = ax + t * dx
                local closest_y = ay + t * dy
                local distance_x, distance_y = px - closest_x, py - closest_y
                local distance_squared = distance_x * distance_x + distance_y * distance_y

                -- one reflection per source contour, not one per visible edge fragment
                local source = result.contour or result.entry or result.edge
                local previous = best_by_source[source]
                if previous == nil
                    or distance_squared < previous.distance_squared
                    or (distance_squared == previous.distance_squared
                    and length_squared > previous.length_squared)
                then
                    local inverse_length = 1 / math.sqrt(length_squared)
                    local ux, uy = dx * inverse_length, dy * inverse_length
                    local normal_x, normal_y = math.turn_left(ux, uy)
                    local projection = math.dot(px - ax, py - ay, normal_x, normal_y)
                    local rx = px - 2 * projection * normal_x
                    local ry = py - 2 * projection * normal_y

                    best_by_source[source] = {
                        distance_squared = distance_squared,
                        length_squared = length_squared,
                        image = {
                            segment = { ax, ay, bx, by },
                            x = rx,
                            y = ry,
                            angle = math.angle(dx, dy),
                            distance = math.sqrt(distance_squared)
                        }
                    }
                end
            end
        end

        local mirror_images = {}
        for _, candidate in pairs(best_by_source) do
            mirror_images[#mirror_images + 1] = candidate.image
        end

        table.sort(mirror_images, function(a, b)
            return a.distance < b.distance
        end)

        return mirror_images
    end
end

--- @brief
function ow.ContourQuery:get_shadow_cast(px, py, aabb)
    meta.typecheck(px, mt.Number, py, mt.Number, aabb, rt.AABB)

    local aabb_x, aabb_y, aabb_width, aabb_height = aabb:unpack()
    if aabb_width <= 0 or aabb_height <= 0 then
        return {}, {}, 0
    end

    local visible_subsegments, tris = self:_query_visible_subsegments(
        px, py, -- origin
        aabb_x, aabb_y, -- circle center
        aabb_x, aabb_y, -- bounds min xy
        aabb_x + aabb_width, aabb_y + aabb_height, -- bounds max xy
        false, nil, -- no circle clipping
        true, -- compute visibility polygon
        ow.ContourTag.CAST_SHADOW
    )

    local segments = {}
    for i = 1, #visible_subsegments do
        local subsegment = visible_subsegments[i]
        segments[i] = {
            subsegment.ax,
            subsegment.ay,
            subsegment.bx,
            subsegment.by
        }
    end

    return segments, tris, #segments
end

function ow.ContourQuery:get_colliding_segments_into(px, py, aabb, buffer)
    meta.typecheck(px, mt.Number, py, mt.Number, aabb, rt.AABB, buffer, mt.Table)

    local bounds_x, bounds_y, bounds_width, bounds_height = aabb:unpack()
    local collision_hashes = self._collision_hashes
    if collision_hashes == nil then
        collision_hashes = {}
        self._collision_hashes = collision_hashes
    end
    local hashes = self._bvh:get_object_hashes_in_aabb_into(
        bounds_x, bounds_y, bounds_width, bounds_height,
        collision_hashes,
        nil, ow.ContourTag.PLAYER_COLLISION
    )
    local segment_cache_data = self._segment_cache_data
    local hash_to_entry = self._hash_to_entry
    local count = 0

    for i = 1, #hashes do
        local hash = hashes[i]
        local cache_base = (hash - 1) * _segment_cache_stride
        local entry = hash_to_entry[hash]
        local length = segment_cache_data[cache_base + _cache_length_offset]
        if length ~= nil and (entry == nil or entry.is_active ~= false) and length > math.eps then
            local nx = segment_cache_data[cache_base + _cache_normal_x_offset]
            local ny = segment_cache_data[cache_base + _cache_normal_y_offset]
            local side = nx * (px - segment_cache_data[cache_base + _cache_midpoint_x_offset])
                + ny * (py - segment_cache_data[cache_base + _cache_midpoint_y_offset])
            if side < 0 then nx, ny = -nx, -ny end

            local base = count * 9 + 1
            buffer[base] = segment_cache_data[cache_base + _cache_ax_offset]
            buffer[base + 1] = segment_cache_data[cache_base + _cache_ay_offset]
            buffer[base + 2] = segment_cache_data[cache_base + _cache_bx_offset]
            buffer[base + 3] = segment_cache_data[cache_base + _cache_by_offset]
            buffer[base + 4] = nx
            buffer[base + 5] = ny
            buffer[base + 6] = length
            buffer[base + 7] = segment_cache_data[cache_base + _cache_tangent_x_offset]
            buffer[base + 8] = segment_cache_data[cache_base + _cache_tangent_y_offset]
            count = count + 1
        end
    end

    return count
end

function ow.ContourQuery:get_colliding_segments(px, py, aabb)
    meta.typecheck(px, mt.Number, py, mt.Number, aabb, rt.AABB)
    local buffer = {}
    local count = self:get_colliding_segments_into(px, py, aabb, buffer)
    local segments, normals = {}, {}
    for i = 1, count do
        local base = (i - 1) * 9 + 1
        segments[i] = { buffer[base], buffer[base + 1], buffer[base + 2], buffer[base + 3] }
        normals[i] = { buffer[base + 4], buffer[base + 5] }
    end
    return segments, normals, count
end

do -- paint
    -- flat paint record layout: t_min, t_max, r, g, b, a
    local _t_min_offset = 1
    local _t_max_offset = 2
    local _r_offset = 3
    local _g_offset = 4
    local _b_offset = 5
    local _a_offset = 6
    local _paint_record_stride = 6

    local paint_eps = 1e-6
    local paint_color_eps = 0.01
    local _abs = math.abs
    local _min = math.min
    local _max = math.max
    local _floor = math.floor
    local _magnitude = math.magnitude

    local function _project_to_frame(x, y, frame)
        return
        (x - frame[1]) * frame[3] +
            (y - frame[2]) * frame[4]
    end

    local function _append_paint_record(
        records, record_count,
        t_min, t_max, r, g, b, a
    )
        if record_count > 0 then
            local previous_base = (record_count - 1) * _paint_record_stride
            if _abs(t_min - records[previous_base + _t_max_offset]) <= paint_eps
                and _abs(r - records[previous_base + _r_offset]) <= paint_color_eps
                and _abs(g - records[previous_base + _g_offset]) <= paint_color_eps
                and _abs(b - records[previous_base + _b_offset]) <= paint_color_eps
                and _abs(a - records[previous_base + _a_offset]) <= paint_color_eps
            then
                records[previous_base + _t_max_offset] = t_max
                return record_count
            end
        end

        local base = record_count * _paint_record_stride
        records[base + _t_min_offset] = t_min
        records[base + _t_max_offset] = t_max
        records[base + _r_offset] = r
        records[base + _g_offset] = g
        records[base + _b_offset] = b
        records[base + _a_offset] = a
        return record_count + 1
    end

    --- @brief
    function ow.ContourQuery:add_paint(x, y, radius, color)
        meta.typecheck(x, mt.Number, y, mt.Number, radius, mt.Number, color, rt.RGBA)

        self._hash_to_paint_entries = self._hash_to_paint_entries or {}
        self._hash_to_paint_frame = self._hash_to_paint_frame or {}

        local frames = self._hash_to_paint_frame
        local entries = self._hash_to_paint_entries
        local scratch = self._paint_record_scratch
        local r, g, b, a = color:unpack()

        -- keep the visibility query; it already clips returned subsegments to the brush circle.

        for result in values(self:_query_visible_subsegments(
            x, y, -- origin
            x, y, -- circle center
            x - radius, y - radius, -- bounds min
            x + radius, y + radius, -- bounds max
            true, radius, -- circle clipping
            false, -- compute polygon
            ow.ContourTag.PAINT
        )) do
            local ax, ay = result.ax, result.ay
            local bx, by = result.bx, result.by
            local dx, dy = bx - ax, by - ay
            local length_squared = dx * dx + dy * dy

            -- the subsegment query has already performed the circle clipping.
            if length_squared > paint_eps * paint_eps then
                local hash = result.hash
                local frame = frames[hash]

                if frame == nil then
                    local length = math.sqrt(length_squared)
                    frame = {
                        ax,
                        ay,
                        dx / length,
                        dy / length
                    }
                    frames[hash] = frame
                end

                local ta = _project_to_frame(ax, ay, frame)
                local tb = _project_to_frame(bx, by, frame)
                local t_min, t_max

                if ta <= tb then
                    t_min, t_max = ta, tb
                else
                    t_min, t_max = tb, ta
                end

                if t_max - t_min > paint_eps then
                    local old_records = entries[hash]
                    local old_count = old_records ~= nil and (#old_records / _paint_record_stride) or 0

                    if scratch == nil then
                        scratch = {}
                    end
                    table.clear(scratch)

                    local record_count = 0
                    local inserted = false

                    for record_i = 1, old_count do
                        local old_base = (record_i - 1) * _paint_record_stride
                        local old_t_min = old_records[old_base + _t_min_offset]
                        local old_t_max = old_records[old_base + _t_max_offset]

                        if old_t_max > old_t_min then
                            local old_r = old_records[old_base + _r_offset]
                            local old_g = old_records[old_base + _g_offset]
                            local old_b = old_records[old_base + _b_offset]
                            local old_a = old_records[old_base + _a_offset]

                            if old_t_max <= t_min then
                                record_count = _append_paint_record(
                                    scratch, record_count,
                                    old_t_min, old_t_max,
                                    old_r, old_g, old_b, old_a
                                )
                            elseif old_t_min >= t_max then
                                if not inserted then
                                    record_count = _append_paint_record(
                                        scratch, record_count,
                                        t_min, t_max, r, g, b, a
                                    )
                                    inserted = true
                                end

                                record_count = _append_paint_record(
                                    scratch, record_count,
                                    old_t_min, old_t_max,
                                    old_r, old_g, old_b, old_a
                                )
                            else
                                if old_t_min < t_min then
                                    record_count = _append_paint_record(
                                        scratch, record_count,
                                        old_t_min, t_min,
                                        old_r, old_g, old_b, old_a
                                    )
                                end

                                if old_t_max > t_max then
                                    if not inserted then
                                        record_count = _append_paint_record(
                                            scratch, record_count,
                                            t_min, t_max, r, g, b, a
                                        )
                                        inserted = true
                                    end

                                    record_count = _append_paint_record(
                                        scratch, record_count,
                                        t_max, old_t_max,
                                        old_r, old_g, old_b, old_a
                                    )
                                end
                            end
                        end
                    end

                    if not inserted then
                        record_count = _append_paint_record(
                            scratch, record_count,
                            t_min, t_max, r, g, b, a
                        )
                    end

                    entries[hash] = scratch
                    scratch = old_records
                end
            end
        end

        self._paint_record_scratch = scratch
    end

    --- @brief
    function ow.ContourQuery:clear_paint()
        self._hash_to_paint_entries = {}
        self._hash_to_paint_frame = {}
    end

    --- @brief
    -- returns flat segment and color arrays, both with a stride of four numbers.
    function ow.ContourQuery:get_paint(bounds, segments, colors)
        meta.typecheck(bounds, rt.AABB)

        local bounds_min_x, bounds_min_y, bounds_width, bounds_height = bounds:unpack()
        local bounds_max_x = bounds_min_x + bounds_width
        local bounds_max_y = bounds_min_y + bounds_height
        local hashes = self._bvh:get_object_hashes_in_aabb_into(
            bounds_min_x, bounds_min_y, bounds_width, bounds_height,
            self._paint_hashes,
            nil, ow.ContourTag.PAINT
        )

        segments = segments or {}
        colors = colors or {}
        table.clear(segments)
        table.clear(colors)

        local entries = self._hash_to_paint_entries or {}
        local frames = self._hash_to_paint_frame or {}
        local n_segments = 0

        for i = 1, #hashes do
            local hash = hashes[i]
            local paint_entry = entries[hash]
            local frame = frames[hash]

            if paint_entry ~= nil and frame ~= nil then
                local frame_x, frame_y = frame[1], frame[2]
                local frame_dx, frame_dy = frame[3], frame[4]
                local view_t_min, view_t_max = -math.huge, math.huge
                local has_view_interval = true

                if frame_dx == 0 then
                    if frame_x < bounds_min_x or frame_x > bounds_max_x then
                        has_view_interval = false
                    end
                else
                    local t1 = (bounds_min_x - frame_x) / frame_dx
                    local t2 = (bounds_max_x - frame_x) / frame_dx
                    if t1 > t2 then t1, t2 = t2, t1 end
                    view_t_min = _max(view_t_min, t1)
                    view_t_max = _min(view_t_max, t2)
                end

                if frame_dy == 0 then
                    if frame_y < bounds_min_y or frame_y > bounds_max_y then
                        has_view_interval = false
                    end
                else
                    local t1 = (bounds_min_y - frame_y) / frame_dy
                    local t2 = (bounds_max_y - frame_y) / frame_dy
                    if t1 > t2 then t1, t2 = t2, t1 end
                    view_t_min = _max(view_t_min, t1)
                    view_t_max = _min(view_t_max, t2)
                end

                if view_t_min > view_t_max then has_view_interval = false end

                if has_view_interval then
                    local record_count = #paint_entry / _paint_record_stride
                    local low, high = 1, record_count

                    -- find the first interval whose end reaches the viewport.
                    while low <= high do
                        local middle = _floor((low + high) * 0.5)
                        local base = (middle - 1) * _paint_record_stride
                        if paint_entry[base + _t_max_offset] < view_t_min then
                            low = middle + 1
                        else
                            high = middle - 1
                        end
                    end

                    local record_i = low
                    while record_i <= record_count do
                        local base = (record_i - 1) * _paint_record_stride
                        local t_min = paint_entry[base + _t_min_offset]
                        if t_min > view_t_max then break end

                        local t_max = paint_entry[base + _t_max_offset]
                        local ax = frame[1] + frame[3] * t_min
                        local ay = frame[2] + frame[4] * t_min
                        local bx = frame[1] + frame[3] * t_max
                        local by = frame[2] + frame[4] * t_max

                        local segment_dx, segment_dy = bx - ax, by - ay
                        local t_min, t_max = 0, 1
                        local clip_visible = true

                        local p, q = -segment_dx, ax - bounds_min_x
                        if p == 0 then
                            if q < 0 then clip_visible = false end
                        else
                            local ratio = q / p
                            if p < 0 then
                                if ratio > t_max then clip_visible = false
                                elseif ratio > t_min then t_min = ratio end
                            else
                                if ratio < t_min then clip_visible = false
                                elseif ratio < t_max then t_max = ratio end
                            end
                        end

                        p, q = segment_dx, bounds_max_x - ax
                        if clip_visible then
                            if p == 0 then
                                if q < 0 then clip_visible = false end
                            else
                                local ratio = q / p
                                if p < 0 then
                                    if ratio > t_max then clip_visible = false
                                    elseif ratio > t_min then t_min = ratio end
                                else
                                    if ratio < t_min then clip_visible = false
                                    elseif ratio < t_max then t_max = ratio end
                                end
                            end
                        end

                        p, q = -segment_dy, ay - bounds_min_y
                        if clip_visible then
                            if p == 0 then
                                if q < 0 then clip_visible = false end
                            else
                                local ratio = q / p
                                if p < 0 then
                                    if ratio > t_max then clip_visible = false
                                    elseif ratio > t_min then t_min = ratio end
                                else
                                    if ratio < t_min then clip_visible = false
                                    elseif ratio < t_max then t_max = ratio end
                                end
                            end
                        end

                        p, q = segment_dy, bounds_max_y - ay
                        if clip_visible then
                            if p == 0 then
                                if q < 0 then clip_visible = false end
                            else
                                local ratio = q / p
                                if p < 0 then
                                    if ratio > t_max then clip_visible = false
                                    elseif ratio > t_min then t_min = ratio end
                                else
                                    if ratio < t_min then clip_visible = false
                                    elseif ratio < t_max then t_max = ratio end
                                end
                            end
                        end

                        local clipped_ax, clipped_ay, clipped_bx, clipped_by
                        if clip_visible and t_min <= t_max
                            and (t_max - t_min) * _magnitude(segment_dx, segment_dy) > paint_eps
                        then
                            clipped_ax = ax + segment_dx * t_min
                            clipped_ay = ay + segment_dy * t_min
                            clipped_bx = ax + segment_dx * t_max
                            clipped_by = ay + segment_dy * t_max
                        end

                        if clipped_ax ~= nil then
                            local segment_base = n_segments * 4
                            segments[segment_base + 1] = clipped_ax
                            segments[segment_base + 2] = clipped_ay
                            segments[segment_base + 3] = clipped_bx
                            segments[segment_base + 4] = clipped_by

                            colors[segment_base + 1] = paint_entry[base + _r_offset]
                            colors[segment_base + 2] = paint_entry[base + _g_offset]
                            colors[segment_base + 3] = paint_entry[base + _b_offset]
                            colors[segment_base + 4] = paint_entry[base + _a_offset]
                            n_segments = n_segments + 1
                        end

                        record_i = record_i + 1
                    end
                end
            end
        end

        return segments, colors, n_segments
    end
end
