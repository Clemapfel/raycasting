require "common.matrix"
require "common.byte_data"

rt.settings.overworld.light_map = {
    start_n_point_lights = bd.get_config().dynamic_lighting_start_n_point_lights,
    max_n_point_lights = bd.get_config().dynamic_lighting_max_n_point_lights,

    start_n_segment_lights = bd.get_config().dynamic_lighting_start_n_segment_lights,
    max_n_segment_lights = bd.get_config().dynamic_lighting_max_n_segment_lights,

    start_n_point_lights_per_tile = bd.get_config().dynamic_lighting_start_n_point_lights_per_tile,
    max_n_point_lights_per_tile = bd.get_config().dynamic_lighting_max_n_point_lights_per_tile,

    start_n_segment_lights_per_tile = bd.get_config().dynamic_lighting_start_n_segment_lights_per_tile,
    max_n_segment_lights_per_tile = bd.get_config().dynamic_lighting_max_n_segment_lights_per_tile,

    work_group_size_x = 32,
    work_group_size_y = 32,
    light_range = 64, -- px
    light_range_threshold = 256,
    light_z_height = 512 + 128, -- px, smaller values = more dramatic normal falloff
    darkness_range = 128,
    darkness_range_threshold = 256 * 2,
    frame_interpolation_t = 15, -- unitless
    intensity = 1,
    intensity_texture_format = rt.TextureFormat.RGBA8,
    direction_texture_format = rt.TextureFormat.RG16F,
    mask_texture_format = rt.TextureFormat.R8,
    composite_texture_format = rt.TextureFormat.R16F,
    composite_mask_texture_format = rt.TextureFormat.R8,

    min_resize_interval_duration = 60 / 60,
}

local _use_byte_data = ffi == nil

--- @class ow.LightMap
ow.LightMap = meta.class("LightMap")

local _composite_shader = rt.Shader("overworld/light_map_composite.glsl")

DEBUG_INPUT:signal_connect("keyboard_key_pressed", function(_, which)
    if which == rt.KeyboardKey.Q then
        _composite_shader:recompile()
    end
end)

--- @brief
function ow.LightMap:instantiate(width, height)
    meta.typecheck(width, mt.Number, height, mt.Number)

    self._width, self._height = width, height
    self._tile_i_to_n_point_lights = self._tile_i_to_n_point_lights or {}
    self._tile_i_to_n_segment_lights = self._tile_i_to_n_segment_lights or {}

    local settings = rt.settings.overworld.light_map
    self._tile_size = 128

    free(
        self._light_intensity_texture,
        self._light_direction_texture,
        self._mask_texture,
        self._composite_texture,
        self._composite_mask,
        self._bloom_dummy_texture
    )

    self._light_intensity_texture = rt.RenderTexture(width, height, {
        msaa = 0,
        format = settings.intensity_texture_format,
        is_compute = true
    })

    self._light_direction_texture = rt.RenderTexture(width, height, {
        msaa = 0,
        format = settings.direction_texture_format,
        is_compute = true
    })

    self._mask_texture = rt.RenderTexture(width, height, {
        msaa = 0,
        format = settings.mask_texture_format,
        is_compute = true
    })

    self._composite_texture = rt.RenderTexture(width, height, {
        msaa = 0,
        format = settings.composite_texture_format,
        is_compute = true
    })

    self._composite_mask = rt.RenderTexture(width, height, {
        msaa = 0,
        format = settings.composite_mask_texture_format,
        is_compute = true
    })

    -- dummy texture for use if real bloom texture is not available
    require "common.bloom"
    self._bloom_dummy_texture = rt.RenderTexture(1, 1,  {
        msaa = 0,
        format = rt.settings.bloom.texture_format,
        is_compute = true
    })

    do
        love.graphics.push("all")
        self._bloom_dummy_texture:bind()
        love.graphics.clear(0, 0, 0, 0)
        self._bloom_dummy_texture:unbind()
    end

    self._work_group_size_x = settings.work_group_size_x
    self._work_group_size_y = settings.work_group_size_y

    self._dispatch_x = math.ceil(width / self._work_group_size_x)
    self._dispatch_y = math.ceil(height / self._work_group_size_y)

    self._should_compute_composite = true

    local to_glsl = rt.graphics.texture_format_to_glsl_identifier
    self._shader_defines = {
        LIGHT_INTENSITY_TEXTURE_FORMAT = to_glsl(settings.intensity_texture_format),
        LIGHT_DIRECTION_TEXTURE_FORMAT = to_glsl(settings.direction_texture_format),
        MASK_TEXTURE_FORMAT = to_glsl(settings.mask_texture_format),
        COMPOSITE_TEXTURE_FORMAT = to_glsl(settings.composite_texture_format),
        BLOOM_TEXTURE_FORMAT = to_glsl(rt.settings.bloom.texture_format),
        TILE_SIZE = self._tile_size,
        INTENSITY = settings.intensity,
        LIGHT_Z_HEIGHT = settings.light_z_height,
        N_POINT_LIGHTS_PER_TILE = nil, --settings.n_point_lights_per_tile,
        N_SEGMENT_LIGHTS_PER_TILE = nil, --settings.n_segment_lights_per_tile,
        MAX_N_POINT_LIGHTS = nil, --settings.max_n_point_lights,
        MAX_N_SEGMENT_LIGHTS = nil, --settings.max_n_segment_lights,
        WORK_GROUP_SIZE_X = self._work_group_size_x,
        WORK_GROUP_SIZE_Y = self._work_group_size_y,
        WORK_GROUP_SIZE_Z = 1
    }

    self:reset() -- initializes buffers and counters
end

--- @brief
function ow.LightMap:reset()
    local settings = rt.settings.overworld.light_map
    self._n_point_lights_per_tile = settings.start_n_point_lights_per_tile
    self._n_segment_lights_per_tile = settings.start_n_segment_lights_per_tile

    self._measured_n_point_lights = 0
    self._measured_n_segment_lights = 0
    self._measured_n_point_lights_per_tile = 0
    self._measured_n_segment_lights_per_tile = 0

    self._resize_to_timestamp = {}
    self:_reinitialize(
        settings.start_n_point_lights,
        settings.start_n_segment_lights,
        settings.start_n_point_lights_per_tile,
        settings.start_n_segment_lights_per_tile
    )
end

--- @brief
function ow.LightMap:_reinitialize(
    new_n_point_lights,
    new_n_segment_lights,
    new_n_point_lights_per_tile,
    new_n_segment_lights_per_tile
)
    meta.typecheck(
        new_n_point_lights, mt.Number,
        new_n_segment_lights, mt.Number,
        new_n_point_lights_per_tile, mt.Number,
        new_n_segment_lights_per_tile, mt.Number
    )

    local was_reinitialized = false

    local defines = self._shader_defines
    local should_recompile = defines.MAX_N_POINT_LIGHTS ~= new_n_point_lights
        or defines.MAX_N_SEGMENT_LIGHTS ~= new_n_segment_lights
        or defines.N_POINT_LIGHTS_PER_TILE ~= new_n_point_lights_per_tile
        or defines.N_SEGMENT_LIGHTS_PER_TILE ~= new_n_segment_lights_per_tile

    if self._shader == nil or should_recompile then
        defines.MAX_N_POINT_LIGHTS = new_n_point_lights
        defines.MAX_N_SEGMENT_LIGHTS = new_n_segment_lights
        defines.N_POINT_LIGHTS_PER_TILE = new_n_point_lights_per_tile
        defines.N_SEGMENT_LIGHTS_PER_TILE = new_n_segment_lights_per_tile
        self._shader = rt.ComputeShader("overworld/light_map_compute.glsl", defines)
        was_reinitialized = true
    end

    if self._point_light_buffer == nil
        or self._point_light_buffer:get_n_elements() ~= new_n_point_lights
    then
        free(self._point_light_buffer)
        self._point_light_buffer = rt.GraphicsBuffer(
            self._shader:get_buffer_format("point_light_source_buffer"),
            new_n_point_lights,
            rt.GraphicsBufferUsage.DYNAMIC
        )

        if _use_byte_data then
            self._point_light_buffer_data = self._point_light_buffer:get_byte_data():get_native()
        else
            self._point_light_buffer_data = ffi.cast("float*", self._point_light_buffer:get_byte_data():get_native():getFFIPointer())
        end

        was_reinitialized = true
    end

    if self._segment_light_buffer == nil
        or self._segment_light_buffer:get_n_elements() ~= new_n_segment_lights
    then
        free(self._segment_light_buffer)
        self._segment_light_buffer = rt.GraphicsBuffer(
            self._shader:get_buffer_format("segment_light_sources_buffer"),
            new_n_segment_lights,
            rt.GraphicsBufferUsage.DYNAMIC
        )

        if _use_byte_data then
            self._segment_light_buffer_data = self._segment_light_buffer:get_byte_data():get_native()
        else
            self._segment_light_buffer_data = ffi.cast("float*", self._segment_light_buffer:get_byte_data():get_native():getFFIPointer())
        end

        was_reinitialized = true
    end

    if self._tile_data_buffer == nil
        or self._n_point_lights_per_tile ~= new_n_point_lights_per_tile
        or self._n_segment_lights_per_tile ~= new_n_segment_lights_per_tile
    then
        self._n_point_lights_per_tile = new_n_point_lights_per_tile
        self._n_segment_lights_per_tile = new_n_segment_lights_per_tile

        local width, height = self._light_intensity_texture:get_size()
        self._n_tiles = math.ceil(width / self._tile_size) * math.ceil(height / self._tile_size)

        local buffer_n_elements = (1 + self._n_point_lights_per_tile + 1 + self._n_segment_lights_per_tile) * self._n_tiles

        free(self._tile_data_buffer)
        self._tile_data_buffer = rt.GraphicsBuffer(
            self._shader:get_buffer_format("tile_data_buffer"),
            buffer_n_elements,
            rt.GraphicsBufferUsage.STREAM
        )
        --- layout: inline [n_point_lights, N_POINT_LIGHTS_PER_TILE * int, n_segment_lights, N_SEGMENT_LIGHTS_PER_TILE * int]

        -- tile data is inline ints, use byte data so upload is cheaper
        if _use_byte_data then
            self._tile_data_buffer_data = self._tile_data_buffer:get_byte_data():get_native()
        else
            self._tile_data_buffer_data = ffi.cast("int32_t*", self._tile_data_buffer:get_byte_data():get_native():getFFIPointer())
        end

        was_reinitialized = true
    end

    if was_reinitialized then
        table.insert(self._resize_to_timestamp, 1, love.timer.getTime())
    end
end

--- @brief
function ow.LightMap:bind_mask()
    self._mask_texture:bind()
    love.graphics.clear(0, 0, 0, 0)
end

--- @brief
function ow.LightMap:unbind_mask()
    self._mask_texture:unbind()
end

--- @brief
function ow.LightMap:clear()
    self._mask_texture:bind()
    love.graphics.clear(0, 0, 0, 0)
    self._mask_texture:unbind()
end

local _light_map_guard = nil

do
    local max, min = math.max, math.min

    local function distance_between_square_and_point(x, y, square_size, px, py)
        local clamped_x = max(x, min(px, x + square_size))
        local clamped_y = max(y, min(py, y + square_size))
        return (px - clamped_x) * (px - clamped_x) + (py - clamped_y) * (py - clamped_y)
    end

    local function distance_between_point_and_segment(px, py, x1, y1, x2, y2)
        local dx, dy = x2 - x1, y2 - y1
        local segment_length_squared = dx * dx + dy * dy
        if segment_length_squared == 0 then
            return (px - x1) * (px - x1) + (py - y1) * (py - y1)
        end
        local t = max(0, min(1, ((px - x1) * dx + (py - y1) * dy) / segment_length_squared))
        local closest_x = x1 + t * dx
        local closest_y = y1 + t * dy
        return (px - closest_x) * (px - closest_x) + (py - closest_y) * (py - closest_y)
    end

    local function segments_intersect(ax1, ay1, ax2, ay2, bx1, by1, bx2, by2)
        local denom = (ax2 - ax1) * (by2 - by1) - (ay2 - ay1) * (bx2 - bx1)
        if denom == 0 then return false end
        local t = ((bx1 - ax1) * (by2 - by1) - (by1 - ay1) * (bx2 - bx1)) / denom
        local u = ((bx1 - ax1) * (ay2 - ay1) - (by1 - ay1) * (ax2 - ax1)) / denom
        return t >= 0 and t <= 1 and u >= 0 and u <= 1
    end

    local function distance_between_square_and_segment(x, y, square_size, x1, y1, x2, y2)
        if (x1 >= x and x1 <= x + square_size and y1 >= y and y1 <= y + square_size)
            or (x2 >= x and x2 <= x + square_size and y2 >= y and y2 <= y + square_size)
            or segments_intersect(x1, y1, x2, y2, x, y, x + square_size, y)
            or segments_intersect(x1, y1, x2, y2, x + square_size, y, x + square_size, y + square_size)
            or segments_intersect(x1, y1, x2, y2, x + square_size, y + square_size, x, y + square_size)
            or segments_intersect(x1, y1, x2, y2, x, y + square_size, x, y)
        then
            return 0
        end

        return math.min(
            distance_between_point_and_segment(x, y, x1, y1, x2, y2),
            distance_between_point_and_segment(x + square_size, y, x1, y1, x2, y2),
            distance_between_point_and_segment(x + square_size, y + square_size, x1, y1, x2, y2),
            distance_between_point_and_segment(x, y + square_size, x1, y1, x2, y2),
            distance_between_square_and_point(x, y, square_size, x1, y1),
            distance_between_square_and_point(x, y, square_size, x2, y2)
        )
    end

    local function xy_to_tile_index(width, tile_size, x, y)
        local tile_x = math.floor(x / tile_size)
        local tile_y = math.floor(y / tile_size)
        local n_tiles_per_row = math.ceil(width / tile_size)
        local tile_index = tile_y * n_tiles_per_row + tile_x
        return tile_index + 1
    end

    local set, get
    if _use_byte_data then
        set = function(data, i, value, _) -- 1-based
            data:setInt32((i - 1) * 4, value) -- 0-based
        end

        get = function(data, i, _)
            return data:getInt32((i - 1) * 4)
        end
    else
        set = function(data, i, value, data_n_elements) -- 1-based
            if not (i > 0 and i - 1 < data_n_elements) then
                rt.error("In LightMap.set: trying to write to out of bounds index `", i, "`, for buffer with `", data_n_elements, "` elements")
            end
            data[i - 1] = value -- 0-based
        end

        get = function(data, i, data_n_elements) -- 1-based
            if not (i > 0 and i - 1 < data_n_elements) then
                rt.error("In LightMap.set: trying to write to out of bounds index `", i, "`, for buffer with `", data_n_elements, "` elements")
            end
            return data[i - 1] -- 0-based
        end
    end

    local function tile_index_to_data_offset(tile_data_stride, tile_index)
        return (tile_index - 1) * tile_data_stride + 1
    end

    local function set_n_point_lights(tile_data, tile_data_stride, tile_data_n_elements, tile_index, count)
        local tile_offset = tile_index_to_data_offset(tile_data_stride, tile_index)
        set(tile_data, tile_offset + 0, count, tile_data_n_elements)
    end

    local function get_n_point_lights(tile_data, tile_data_stride, tile_data_n_elements, _, tile_index)
        -- unused arg for consistent signature with get_n_segment_lights
        local tile_offset = tile_index_to_data_offset(tile_data_stride, tile_index)
        return get(tile_data, tile_offset + 0, tile_data_n_elements)
    end

    local function set_n_segment_lights(tile_data, tile_data_stride, tile_data_n_elements, n_point_lights_per_tile, tile_index, count)
        local tile_offset = tile_index_to_data_offset(tile_data_stride, tile_index)

        set(tile_data, tile_offset + 1 + n_point_lights_per_tile, count, tile_data_n_elements)
    end

    local function get_n_segment_lights(tile_data, tile_data_stride, tile_data_n_elements, n_point_lights_per_tile, tile_index)
        local tile_offset = tile_index_to_data_offset(tile_data_stride, tile_index)

        return get(tile_data, tile_offset + 1 + n_point_lights_per_tile, tile_data_n_elements)
    end

    local function add_point_light_to_tile(tile_data, tile_data_stride, tile_data_n_elements, n_point_lights_per_tile, tile_index, light_source_index)
        local tile_offset = tile_index_to_data_offset(tile_data_stride, tile_index)

        local count = get(tile_data, tile_offset + 0, tile_data_n_elements)
        if get_n_point_lights(tile_data, tile_data_stride, tile_data_n_elements, n_point_lights_per_tile, tile_index) >= n_point_lights_per_tile then
            return
        end

        -- point light count
        set(tile_data, tile_offset + 0, count + 1, tile_data_n_elements)

        -- point light index
        set(tile_data, tile_offset + 1 + count, light_source_index - 1, tile_data_n_elements)
    end

    local function add_segment_light_to_tile(tile_data, tile_data_stride, tile_data_n_elements, n_point_lights_per_tile, n_segment_lights_per_tile, tile_index, light_source_index)
        local tile_offset = tile_index_to_data_offset(tile_data_stride, tile_index)
        local count = get(tile_data, tile_offset + 1 + n_point_lights_per_tile + 0, tile_data_n_elements)

        if get_n_segment_lights(tile_data, tile_data_stride, tile_data_n_elements, n_point_lights_per_tile, tile_index) >= n_segment_lights_per_tile then
            return count + 1
        end

        -- segment light count
        set(tile_data, tile_offset + 1 + n_point_lights_per_tile, count + 1, tile_data_n_elements)

        -- segment light index
        set(tile_data, tile_offset + 1 + n_point_lights_per_tile + 1 + count, light_source_index - 1, tile_data_n_elements)
    end

    local band, bxor = bit.band, bit.bxor

    local _hash_segment = function(x1, y1, x2, y2, color_r, color_g, color_b, color_a)
        x1 = math.floor(x1 + 0.5)
        y1 = math.floor(y1 + 0.5)
        x2 = math.floor(x2 + 0.5)
        y2 = math.floor(y2 + 0.5)

        if x1 > x2 or (x1 == x2 and y1 > y2) then
            x1, x2 = x2, x1
            y1, y2 = y2, y1
        end

        local h = 2166136261
        h = band(bxor(h, x1)      * 16777619, 0xFFFFFFFF)
        h = band(bxor(h, y1)      * 16777619, 0xFFFFFFFF)
        h = band(bxor(h, x2)      * 16777619, 0xFFFFFFFF)
        h = band(bxor(h, y2)      * 16777619, 0xFFFFFFFF)
        h = band(bxor(h, color_r) * 16777619, 0xFFFFFFFF)
        h = band(bxor(h, color_g) * 16777619, 0xFFFFFFFF)
        h = band(bxor(h, color_b) * 16777619, 0xFFFFFFFF)
        h = band(bxor(h, color_a) * 16777619, 0xFFFFFFFF)
        return h
    end

    local _hash_point = function(x, y, radius, color_r, color_g, color_b, color_a)
        x      = math.floor(x + 0.5)
        y      = math.floor(y + 0.5)
        radius = math.floor(radius + 0.5)

        local h = 2166136261
        h = band(bxor(h, x)       * 16777619, 0xFFFFFFFF)
        h = band(bxor(h, y)       * 16777619, 0xFFFFFFFF)
        h = band(bxor(h, radius)  * 16777619, 0xFFFFFFFF)
        h = band(bxor(h, color_r) * 16777619, 0xFFFFFFFF)
        h = band(bxor(h, color_g) * 16777619, 0xFFFFFFFF)
        h = band(bxor(h, color_b) * 16777619, 0xFFFFFFFF)
        h = band(bxor(h, color_a) * 16777619, 0xFFFFFFFF)
        return h
    end

    local _point_hashes = {}
    local _segment_hashes = {}

    local add_point_light, get_point_light, add_segment_light, get_segment_light
    local light_functions_initialized = false

    --- @brief
    function ow.LightMap:update(stage, delta)
        do return end -- TODO
        meta.typecheck(stage, ow.Stage, delta, ow.Number)
        if rt.GameState:get_is_dynamic_lighting_enabled() == false then return end

        if light_functions_initialized ~= true then -- delay init because we need buffer offsets
            if _use_byte_data == false then
                local float_size = 4

                do
                    local buffer = self._point_light_buffer
                    local n = ffi.sizeof("float")
                    local element_stride = buffer:get_element_stride()
                    local stride = element_stride / n
                    local x_offset = buffer:get_byte_offset("position", 1) / n
                    local y_offset = buffer:get_byte_offset("position", 2) / n
                    local radius_offset = buffer:get_byte_offset("radius") / n
                    local r_offset = buffer:get_byte_offset("color", 1) / n
                    local g_offset = buffer:get_byte_offset("color", 2) / n
                    local b_offset = buffer:get_byte_offset("color", 3) / n
                    local a_offset = buffer:get_byte_offset("color", 4) / n

                    add_point_light = function(point_light_data, n_point_lights, max_n_point_lights, point_light_i, n_elements, world_to_screen_transform, final_scale, x, y, radius, color_r, color_g, color_b, color_a)
                        if point_light_i > max_n_point_lights then
                            return point_light_i, n_point_lights + 1
                        end

                        radius = math.max(radius, 1) * final_scale
                        x, y = world_to_screen_transform:transform_point(x, y)

                        local offset = (point_light_i - 1) * stride

                        if DEBUG then
                            rt.assert(point_light_i <= n_elements, offset + a_offset < n_elements * (element_stride / float_size),
                                "In add_point_light: trying to write to out of bounds elements at `", point_light_i, "`"
                            )
                        end

                        point_light_data[offset + x_offset] = x
                        point_light_data[offset + y_offset] = y
                        point_light_data[offset + radius_offset] = radius
                        point_light_data[offset + r_offset] = color_r
                        point_light_data[offset + g_offset] = color_g
                        point_light_data[offset + b_offset] = color_b
                        point_light_data[offset + a_offset] = color_a

                        return point_light_i + 1, n_point_lights + 1
                    end

                    get_point_light = function(point_light_data, point_light_i, n_elements)
                        local offset = (point_light_i - 1) * stride

                        if DEBUG then
                            rt.assert(point_light_i <= n_elements, offset + a_offset < n_elements * (element_stride / float_size),
                                "In get_point_light: trying to access out of bounds elements at `", point_light_i, "`"
                            )
                        end

                        return point_light_data[offset + x_offset],
                        point_light_data[offset + y_offset],
                        point_light_data[offset + radius_offset],
                        point_light_data[offset + r_offset],
                        point_light_data[offset + g_offset],
                        point_light_data[offset + b_offset],
                        point_light_data[offset + a_offset]
                    end
                end

                do
                    local buffer = self._segment_light_buffer
                    local n = ffi.sizeof("float")
                    local element_stride = buffer:get_element_stride()
                    local stride = element_stride / n
                    local x1_offset = buffer:get_byte_offset("segment", 1) / n
                    local y1_offset = buffer:get_byte_offset("segment", 2) / n
                    local x2_offset = buffer:get_byte_offset("segment", 3) / n
                    local y2_offset = buffer:get_byte_offset("segment", 4) / n
                    local r_offset = buffer:get_byte_offset("color", 1) / n
                    local g_offset = buffer:get_byte_offset("color", 2) / n
                    local b_offset = buffer:get_byte_offset("color", 3) / n
                    local a_offset = buffer:get_byte_offset("color", 4) / n

                    add_segment_light = function(segment_light_data, n_segment_lights, max_n_segment_lights, segment_light_i, n_elements, world_to_screen_transform, x1, y1, x2, y2, color_r, color_g, color_b, color_a)
                        if segment_light_i > max_n_segment_lights then
                            return segment_light_i, n_segment_lights + 1
                        end

                        x1, y1 = world_to_screen_transform:transform_point(x1, y1)
                        x2, y2 = world_to_screen_transform:transform_point(x2, y2)

                        local offset = (segment_light_i - 1) * stride

                        if DEBUG then
                            rt.assert(segment_light_i <= n_elements, offset + a_offset < n_elements * (element_stride / float_size),
                                "In add_point_light: trying to write to out of bounds elements at `", segment_light_i, "`"
                            )
                        end

                        segment_light_data[offset + x1_offset] = x1
                        segment_light_data[offset + y1_offset] = y1
                        segment_light_data[offset + x2_offset] = x2
                        segment_light_data[offset + y2_offset] = y2
                        segment_light_data[offset + r_offset] = color_r
                        segment_light_data[offset + g_offset] = color_g
                        segment_light_data[offset + b_offset] = color_b
                        segment_light_data[offset + a_offset] = color_a

                        return segment_light_i + 1, n_segment_lights + 1
                    end

                    get_segment_light = function(segment_light_data, segment_light_i, n_elements)
                        local offset = (segment_light_i - 1) * stride

                        if DEBUG then
                            rt.assert(segment_light_i <= n_elements, offset + a_offset < n_elements * (element_stride / float_size),
                                "In get_point_light: trying to access out of bounds elements at `", segment_light_i, "`"
                            )
                        end

                        return segment_light_data[offset + x1_offset],
                        segment_light_data[offset + y1_offset],
                        segment_light_data[offset + x2_offset],
                        segment_light_data[offset + y2_offset],
                        segment_light_data[offset + r_offset],
                        segment_light_data[offset + g_offset],
                        segment_light_data[offset + b_offset],
                        segment_light_data[offset + a_offset]
                    end
                end
            else
                do
                    local buffer = self._point_light_buffer
                    local stride = buffer:get_element_stride()
                    local x_offset = buffer:get_byte_offset("position", 1)
                    local y_offset = buffer:get_byte_offset("position", 2)
                    local radius_offset = buffer:get_byte_offset("radius")
                    local r_offset = buffer:get_byte_offset("color", 1)
                    local g_offset = buffer:get_byte_offset("color", 2)
                    local b_offset = buffer:get_byte_offset("color", 3)
                    local a_offset = buffer:get_byte_offset("color", 4)

                    add_point_light = function(point_light_data, n_point_lights, max_n_point_lights, point_light_i, _, world_to_screen_transform, final_scale, x, y, radius, color_r, color_g, color_b, color_a)
                        if point_light_i > max_n_point_lights then
                            return point_light_i, n_point_lights + 1
                        end

                        radius = math.max(radius, 1) * final_scale
                        x, y = world_to_screen_transform:transform_point(x, y)

                        local offset = (point_light_i - 1) * stride
                        point_light_data:setFloat(offset + x_offset, x)
                        point_light_data:setFloat(offset + y_offset, y)
                        point_light_data:setFloat(offset + radius_offset, radius)
                        point_light_data:setFloat(offset + r_offset, color_r)
                        point_light_data:setFloat(offset + g_offset, color_g)
                        point_light_data:setFloat(offset + b_offset, color_b)
                        point_light_data:setFloat(offset + a_offset, color_a)

                        return point_light_i + 1, n_point_lights + 1
                    end

                    get_point_light = function(point_light_data, point_light_i, _)
                        local offset = (point_light_i - 1) * stride
                        return point_light_data:getFloat(offset + x_offset),
                        point_light_data:getFloat(offset + y_offset),
                        point_light_data:getFloat(offset + radius_offset),
                        point_light_data:getFloat(offset + r_offset),
                        point_light_data:getFloat(offset + g_offset),
                        point_light_data:getFloat(offset + b_offset),
                        point_light_data:getFloat(offset + a_offset)
                    end
                end

                do
                    local buffer = self._segment_light_buffer
                    local stride = buffer:get_element_stride()
                    local x1_offset = buffer:get_byte_offset("segment", 1)
                    local y1_offset = buffer:get_byte_offset("segment", 2)
                    local x2_offset = buffer:get_byte_offset("segment", 3)
                    local y2_offset = buffer:get_byte_offset("segment", 4)
                    local r_offset = buffer:get_byte_offset("color", 1)
                    local g_offset = buffer:get_byte_offset("color", 2)
                    local b_offset = buffer:get_byte_offset("color", 3)
                    local a_offset = buffer:get_byte_offset("color", 4)

                    add_segment_light = function(segment_light_data, n_segment_lights, max_n_segment_lights, segment_light_i, world_to_screen_transform, x1, y1, x2, y2, color_r, color_g, color_b, color_a)
                        if segment_light_i > max_n_segment_lights then
                            return segment_light_i, n_segment_lights + 1
                        end

                        x1, y1 = world_to_screen_transform:transform_point(x1, y1)
                        x2, y2 = world_to_screen_transform:transform_point(x2, y2)

                        local offset = (segment_light_i - 1) * stride
                        segment_light_data:setFloat(offset + x1_offset, x1)
                        segment_light_data:setFloat(offset + y1_offset, y1)
                        segment_light_data:setFloat(offset + x2_offset, x2)
                        segment_light_data:setFloat(offset + y2_offset, y2)
                        segment_light_data:setFloat(offset + r_offset, color_r)
                        segment_light_data:setFloat(offset + g_offset, color_g)
                        segment_light_data:setFloat(offset + b_offset, color_b)
                        segment_light_data:setFloat(offset + a_offset, color_a)

                        return segment_light_i + 1, n_segment_lights + 1
                    end

                    get_segment_light = function(segment_light_data, segment_light_i, _)
                        local offset = (segment_light_i - 1) * stride
                        return segment_light_data:getFloat(offset + x1_offset),
                        segment_light_data:getFloat(offset + y1_offset),
                        segment_light_data:getFloat(offset + x2_offset),
                        segment_light_data:getFloat(offset + y2_offset),
                        segment_light_data:getFloat(offset + r_offset),
                        segment_light_data:getFloat(offset + g_offset),
                        segment_light_data:getFloat(offset + b_offset),
                        segment_light_data:getFloat(offset + a_offset)
                    end
                end
            end

            light_functions_initialized = true
        end

        local settings = rt.settings.overworld.light_map
        local tile_size = self._tile_size
        local max_n_point_lights, max_n_segment_lights = self._point_light_buffer:get_n_elements(), self._segment_light_buffer:get_n_elements()
        local max_n_point_lights_per_tile, max_n_segment_lights_per_tile = self._n_point_lights_per_tile, self._n_segment_lights_per_tile

        local width, height = self._light_intensity_texture:get_size()
        local tile_data_stride = 1 + self._n_point_lights_per_tile + 1 + self._n_segment_lights_per_tile

        local tile_data_buffer_data = self._tile_data_buffer_data
        local point_light_buffer_data = self._point_light_buffer_data
        local segment_light_buffer_data = self._segment_light_buffer_data

        local camera = stage:get_scene():get_camera()
        local world_to_screen_transform = camera:get_transform()
        local final_scale = camera:get_final_scale()

        local point_light_i = 1
        local segment_light_i = 1

        -- actual number, may be above graphics buffer capacity
        local n_segment_lights = 0
        local n_point_lights = 0

        -- early broad-phase rejection
        local bounds_x, bounds_y, bounds_width, bounds_height = stage:get_scene():get_camera():get_world_bounds():unpack()

        local max_threshold = math.max(settings.darkness_range_threshold, settings.light_range_threshold)

        local padding = max_threshold * 2
        bounds_x = bounds_x - padding
        bounds_y = bounds_y - padding
        bounds_width = bounds_width + 2 * padding
        bounds_height = bounds_height + 2 * padding

        local contains_point = function(x, y, r)
            return x >= bounds_x - r
                and x <= bounds_x + bounds_width + r
                and y >= bounds_y - r
                and y <= bounds_y + bounds_height + r
        end

        local contains_segment = function(ax, ay, bx, by)
            return math.min(ax, bx) <= bounds_x + bounds_width
                and math.max(ax, bx) >= bounds_x
                and math.min(ay, by) <= bounds_y + bounds_height
                and math.max(ay, by) >= bounds_y
        end

        local point_light_buffer_n_elements = self._point_light_buffer:get_n_elements()
        local segment_light_buffer_n_elements = self._segment_light_buffer:get_n_elements()

        table.clear(_point_hashes)
        table.clear(_segment_hashes)

        stage:collect_point_lights(function(x, y, radius, color_r, color_g, color_b, color_a)
            if DEBUG then
                meta.typecheck(x, mt.Number, y, mt.Number, radius, mt.Number, color_r, mt.Number, color_g, mt.Number, color_b, mt.Number, color_a, mt.Number)
            end

            local hash = _hash_point(x, y, radius, color_r, color_g, color_b, color_a)
            if _point_hashes[hash] == true then return end
            _point_hashes[hash] = true

            if color_a > 0 and contains_point(x, y, radius) then
                point_light_i, n_point_lights = add_point_light(point_light_buffer_data, n_point_lights, max_n_point_lights, point_light_i, point_light_buffer_n_elements, world_to_screen_transform, final_scale, x, y, radius, color_r, color_g, color_b, color_a)
            end
        end)

        stage:collect_segment_lights(function(x1, y1, x2, y2, color_r, color_g, color_b, color_a)
            if DEBUG then
                meta.typecheck(x1, mt.Number, y1, mt.Number, x2, mt.Number, y2, mt.Number, color_r, mt.Number, color_g, mt.Number, color_b, mt.Number, color_a, mt.Number)
            end

            local hash = _hash_segment(x1, y1, x2, y2, color_r, color_g, color_b, color_a)
            if _segment_hashes[hash] == true then return end -- note: was incorrectly using _point_hashes here
            _segment_hashes[hash] = true

            if color_a > 0 and contains_segment(x1, y1, x2, y2) then
                segment_light_i, n_segment_lights = add_segment_light(segment_light_buffer_data, n_segment_lights, max_n_segment_lights, segment_light_i, segment_light_buffer_n_elements, world_to_screen_transform, x1, y1, x2, y2, color_r, color_g, color_b, color_a)
            end
        end)

        self._point_light_buffer:flush()
        self._segment_light_buffer:flush()

        local current_n_point_lights = point_light_i - 1
        local current_n_segment_lights = segment_light_i - 1

        local tile_data_n_elements = self._tile_data_buffer:get_n_elements()

        for tile_i = 1, self._n_tiles do
            -- reset tile counts
            set_n_point_lights(tile_data_buffer_data, tile_data_stride, tile_data_n_elements, tile_i, 0)
            set_n_segment_lights(tile_data_buffer_data, tile_data_stride, tile_data_n_elements, max_n_point_lights_per_tile, tile_i, 0)
        end

        local n_rows = math.ceil(width / tile_size)
        local n_columns = math.ceil(height / tile_size)

        local tile_i_to_n_point_lights = self._tile_i_to_n_point_lights
        local tile_i_to_n_segment_lights = self._tile_i_to_n_segment_lights
        table.clear(tile_i_to_n_point_lights)
        table.clear(tile_i_to_n_segment_lights)

        for point_i = 1, current_n_point_lights do
            local x, y, radius = get_point_light(point_light_buffer_data, point_i, point_light_buffer_n_elements)

            local effective_radius = max_threshold + radius
            local first_row = math.max(1, math.floor((x - effective_radius) / tile_size) + 1)
            local last_row = math.min(n_rows, math.floor((x + effective_radius) / tile_size) + 1)
            local first_column = math.max(1, math.floor((y - effective_radius) / tile_size) + 1)
            local last_column = math.min(n_columns, math.floor((y + effective_radius) / tile_size) + 1)

            for row_i = first_row, last_row do
                for column_i = first_column, last_column do
                    local tile_x = (row_i - 1) * tile_size
                    local tile_y = (column_i - 1) * tile_size

                    local distance = distance_between_square_and_point(tile_x, tile_y, tile_size, x, y)
                    if distance < effective_radius ^ 2 then
                        local tile_i = xy_to_tile_index(width, tile_size, tile_x, tile_y)
                        add_point_light_to_tile(tile_data_buffer_data, tile_data_stride, tile_data_n_elements, max_n_point_lights_per_tile, tile_i, point_i)

                        local n = tile_i_to_n_point_lights[tile_i]
                        if n == nil then
                            tile_i_to_n_point_lights[tile_i] = 1
                        else
                            tile_i_to_n_point_lights[tile_i] = n + 1
                        end
                    end
                end
            end
        end

        for segment_i = 1, current_n_segment_lights do
            local x1, y1, x2, y2 = get_segment_light(segment_light_buffer_data, segment_i, segment_light_buffer_n_elements)

            -- only check cells in aabb of segment
            local effective_radius = max_threshold
            local first_row = math.max(1, math.floor((math.min(x1, x2) - effective_radius) / tile_size) + 1)
            local last_row = math.min(n_rows, math.floor((math.max(x1, x2) + effective_radius) / tile_size) + 1)
            local first_column = math.max(1, math.floor((math.min(y1, y2) - effective_radius) / tile_size) + 1)
            local last_column = math.min(n_columns, math.floor((math.max(y1, y2) + effective_radius) / tile_size) + 1)

            for row_i = first_row, last_row do
                for column_i = first_column, last_column do
                    local tile_x = (row_i - 1) * tile_size
                    local tile_y = (column_i - 1) * tile_size

                    local distance = distance_between_square_and_segment(tile_x, tile_y, tile_size, x1, y1, x2, y2)
                    if distance < effective_radius ^ 2 then
                        local tile_i = xy_to_tile_index(width, tile_size, tile_x, tile_y)
                        add_segment_light_to_tile(tile_data_buffer_data, tile_data_stride, tile_data_n_elements, max_n_point_lights_per_tile, max_n_segment_lights_per_tile, tile_i, segment_i)

                        local n = tile_i_to_n_segment_lights[tile_i]
                        if n == nil then
                            tile_i_to_n_segment_lights[tile_i] = 1
                        else
                            tile_i_to_n_segment_lights[tile_i] = n + 1
                        end
                    end
                end
            end
        end

        self._tile_data_buffer:flush()

        local shader = self._shader
        shader:send("point_light_source_buffer", self._point_light_buffer)
        shader:send("segment_light_sources_buffer", self._segment_light_buffer)
        shader:send("tile_data_buffer", self._tile_data_buffer)
        shader:send("light_intensity_texture", self._light_intensity_texture)
        shader:send("light_direction_texture", self._light_direction_texture)
        shader:send("mask_texture", self._mask_texture)
        shader:send("composite_texture", self._composite_texture)
        shader:send("should_compute_composite", self._should_compute_composite)
        shader:send("light_range", settings.light_range * camera:get_final_scale())
        shader:send("darkness_range", settings.darkness_range * camera:get_final_scale())

        -- convert to frame-rate independent interpolation factor
        local t = 1 - math.exp(-settings.frame_interpolation_t * delta)
        shader:send("frame_interpolation_t", t)

        if self._should_compute_composite and rt.GameState:get_is_bloom_enabled() then
            local bloom = rt.SceneManager:get_bloom()
            bloom:flush() -- noop if already done
            shader:send("bloom_texture", bloom:get_texture())
        else
            shader:send("bloom_texture", self._bloom_dummy_texture)
        end

        shader:dispatch(self._dispatch_x, self._dispatch_y)

        -- resize logic
        do
            -- measure usage above buffer
            local n_segment_lights_per_tile = 0
            local n_point_lights_per_tile = 0

            for count in values(tile_i_to_n_point_lights) do
                n_point_lights_per_tile = math.max(n_point_lights_per_tile, count)
            end

            for count in values(tile_i_to_n_segment_lights) do
                n_segment_lights_per_tile = math.max(n_segment_lights_per_tile, count)
            end

            self._measured_n_point_lights = math.max(self._measured_n_point_lights, n_point_lights)
            self._measured_n_segment_lights = math.max(self._measured_n_segment_lights, n_segment_lights)
            self._measured_n_point_lights_per_tile = math.max(self._measured_n_point_lights_per_tile, n_point_lights_per_tile)
            self._measured_n_segment_lights_per_tile = math.max(self._measured_n_segment_lights_per_tile, n_segment_lights_per_tile)

            -- check if resize happened in the previous time, if yes, disallow to prevent lag spirals
            local allow_resize = true
            local now, min_time = love.timer.getTime(), rt.settings.overworld.light_map.min_resize_interval_duration
            for _, timestamp in ipairs(self._resize_to_timestamp) do
                if now - timestamp < min_time then
                    allow_resize = false
                    break
                end
            end

            if allow_resize then
                local grow = function(x, max)
                    local before = x
                    local after = math.min(max, math.ceil(x / 16) * 16)
                    return after
                end

                local new_n_point_lights = self._point_light_buffer:get_n_elements()
                local new_n_segment_lights = self._segment_light_buffer:get_n_elements()
                local new_n_point_lights_per_tile = self._n_point_lights_per_tile
                local new_n_segment_lights_per_tile = self._n_segment_lights_per_tile

                if self._measured_n_point_lights > point_light_buffer_n_elements then
                    new_n_point_lights = grow(
                        self._measured_n_point_lights,
                        settings.max_n_point_lights
                    )
                    self._measured_n_point_lights = point_light_buffer_n_elements
                end

                if self._measured_n_segment_lights > segment_light_buffer_n_elements then
                    new_n_segment_lights = grow(
                        self._measured_n_segment_lights,
                        settings.max_n_segment_lights
                    )
                    self._measured_n_segment_lights = segment_light_buffer_n_elements
                end

                if self._measured_n_point_lights_per_tile > self._n_point_lights_per_tile then
                    new_n_point_lights_per_tile = grow(
                        self._measured_n_point_lights_per_tile,
                        settings.max_n_point_lights_per_tile
                    )
                    self._measured_n_point_lights_per_tile = self._n_point_lights_per_tile
                end

                if self._measured_n_segment_lights_per_tile > self._n_segment_lights_per_tile then
                    new_n_segment_lights_per_tile = grow(
                        self._measured_n_segment_lights_per_tile,
                        settings.max_n_segment_lights_per_tile
                    )
                    self._measured_n_segment_lights_per_tile = self._n_segment_lights_per_tile
                end

                if new_n_point_lights ~= point_light_buffer_n_elements
                    or new_n_segment_lights ~= segment_light_buffer_n_elements
                    or new_n_point_lights_per_tile ~= self._n_point_lights_per_tile
                    or new_n_segment_lights_per_tile ~= self._n_segment_lights_per_tile
                then
                    local n_point_lights_before = self._point_light_buffer:get_n_elements()
                    local n_segment_lights_before = self._segment_light_buffer:get_n_elements()
                    local n_point_lights_per_tile_before = self._n_point_lights_per_tile
                    local n_segment_lights_per_tile_before = self._n_segment_lights_per_tile

                    self:_reinitialize(
                        new_n_point_lights,
                        new_n_segment_lights,
                        new_n_point_lights_per_tile,
                        new_n_segment_lights_per_tile
                    )

                    local n_point_lights_after = self._point_light_buffer:get_n_elements()
                    local n_segment_lights_after = self._segment_light_buffer:get_n_elements()
                    local n_point_lights_per_tile_after = self._n_point_lights_per_tile
                    local n_segment_lights_per_tile_after = self._n_segment_lights_per_tile

                    local parts = {}
                    if n_point_lights_before ~= n_point_lights_after then
                        table.insert(parts, "# point lights: " .. n_point_lights_before .. " -> " .. n_point_lights_after)
                    end

                    if n_segment_lights_before ~= n_segment_lights_after then
                        table.insert(parts, "# segment lights: " .. n_segment_lights_before .. " -> " .. n_segment_lights_after)
                    end

                    if n_point_lights_per_tile_before ~= n_point_lights_per_tile_after then
                        table.insert(parts, "# point lights per tile: " .. n_point_lights_per_tile_before .. " -> " .. n_point_lights_per_tile_after)
                    end

                    if n_segment_lights_per_tile_before ~= n_segment_lights_per_tile_after then
                        table.insert(parts, "# segment lights per tile " .. n_segment_lights_per_tile_before .. " -> " .. n_segment_lights_per_tile_after)
                    end

                    if not table.is_empty(parts) then
                        rt.warning("In ow.LightMap.update: resized graphics buffers " .. table.concat(parts, ", "))
                        -- force compute step to make this frame the lag frame

                        if _light_map_guard == nil then -- prevent stack overflow
                            _light_map_guard = true
                            pcall(self.update, self, stage)
                            _light_map_guard = nil
                        end
                    end
                end
            end
        end
    end
end

--- @brief
function ow.LightMap:bind_composite_mask()
    self._composite_mask:bind()
    love.graphics.clear(0, 0, 0, 0)
end

--- @brief
function ow.LightMap:unbind_composite_mask()
    self._composite_mask:unbind()
end

--- @brief
function ow.LightMap:composite(_)
    if not meta.is_nil(_) then
        rt.error("In ow.LightMap.composite: `composite` function does not take any arguments, to control strength of darkness, write to composite mask of `LightMap`")
    end
    meta.typecheck(_, mt.Nil)

    love.graphics.push("all")
    love.graphics.origin()

    rt.graphics.set_blend_mode(rt.BlendMode.MULTIPLY, rt.BlendMode.MULTIPLY)

    _composite_shader:bind()
    _composite_shader:send("composite_texture", self._composite_texture)
    _composite_shader:send("mask", self._composite_mask)
    _composite_shader:send("strength", 1.0) --strength)
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.rectangle("fill", 0, 0, rt.SceneManager:get_size())
    _composite_shader:unbind()

    love.graphics.pop()

    love.graphics.setColor(1, 1, 1, 1)
    if self._dbg ~= nil then
        for line in values(self._dbg) do
            love.graphics.line(line)
        end
    end
end

--- @brief
function ow.LightMap:get_light_intensity()
    return self._light_intensity_texture
end

--- @brief
function ow.LightMap:get_light_direction()
    return self._light_direction_texture
end

--- @brief
function ow.LightMap:get_mask()
    return self._mask_texture
end

--- @brief
function ow.LightMap:get_size()
    return self._light_intensity_texture:get_size()
end

--- @brief
function ow.LightMap:get_width()
    return self._light_intensity_texture:get_width()
end

--- @brief
function ow.LightMap:get_height()
    return self._light_intensity_texture:get_height()
end

--- @brief
function ow.LightMap:clear()
    self._light_intensity_texture:bind()
    love.graphics.clear(0, 0, 0, 0)
    self._light_intensity_texture:unbind()

    self._light_direction_texture:bind()
    love.graphics.clear(0, 0, 0, 0)
    self._light_direction_texture:unbind()
end