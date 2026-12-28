require "common.mesh"
require "common.shader"
require "common.graphics_buffer"

rt.settings.sprite_batch = rt.settings.sprite_batch or {}
if rt.settings.sprite_batch.use_subpixel_filtering == nil then
    rt.settings.sprite_batch.use_subpixel_filtering = true
end
local _use_subpixel_filtering = rt.settings.sprite_batch.use_subpixel_filtering
local _has_ffi = ffi ~= nil

--- @class rt.SpriteBatch
rt.SpriteBatch = meta.class("SpriteBatch")

local _shader
do
    local defines = {}
    if _use_subpixel_filtering then
        defines.APPLY_ANTI_ALIAS_CORRECTION = 1
    end

    _shader = rt.Shader("common/sprite_batch.glsl", defines)
end

--- @brief
function rt.SpriteBatch:instantiate(texture)
    meta.typecheck(texture, rt.Texture)
    texture:set_wrap_mode(rt.TextureWrapMode.REPEAT)

    if _use_subpixel_filtering then
        texture:set_scale_mode(rt.TextureScaleMode.LINEAR)
    else
        texture:set_scale_mode(rt.TextureScaleMode.NEAREST)
    end

    meta.install(self, {
        _texture = texture,
        _mesh = rt.MeshRectangle(0, 0, 1, 1),
        _buffer = nil,
        _buffer_capacity = 0,
        _buffer_format = nil,
        _element_stride = nil,
        _needs_update = true,
        _first_index_that_needs_update = 1,
        _last_index_that_needs_update = 0,
        _data = {},
        _data_capacity = 0,
        _current_i = 0
    })
end

function rt.SpriteBatch._params_to_data(x, y, w, h, tx, ty, tw, th, flip_horizontally, flip_vertically, angle, r, g, b, a)
    local flip_v, flip_h
    if flip_horizontally == true then flip_h = 1 else flip_h = 0 end
    if flip_vertically == true then flip_v = 1 else flip_v = 0 end

    return {
        x + 0, y + 0, -- top_left
        x + w, y + 0, -- top_right
        x + w, y + h, -- bottom_right
        x + 0, y + h, -- bottom_left

        tx +  0, ty +  0, -- texture_top_left
        tx + tw, ty +  0, -- texture_top_right
        tx + tw, ty + th, -- texture_bottom_right
        tx +  0, ty + th, -- texture_bottom_left

        x + 0, y + h, -- origin (bottom left)
        flip_h, flip_v,
        angle,

        r, g, b, a -- color
    }
end

function rt.SpriteBatch:_ensure_buffer_capacity(required_capacity)
    if self._buffer_format == nil then
        self._buffer_format = _shader:get_buffer_format("SpriteBuffer")
    end

    if self._buffer == nil or self._buffer_capacity < required_capacity then
        if self._buffer ~= nil then
            free(self._buffer)
        end

        self._buffer_capacity = math.max(required_capacity, math.max(4, self._buffer_capacity * 2))
        self._buffer = rt.GraphicsBuffer(self._buffer_format, self._buffer_capacity, rt.GraphicsBufferUsage.DYNAMIC)
        self._element_stride = self._buffer:get_element_stride()
        self._mesh:set_texture(self._texture)

        -- a new buffer has no valid sprite data, so upload the full batch
        self._first_index_that_needs_update = 1
        self._last_index_that_needs_update = self._current_i
    end
end

function rt.SpriteBatch:_ensure_data_capacity(required_capacity)
    if not _has_ffi then
        return
    end

    self:_ensure_buffer_capacity(required_capacity)
    if self._data_capacity >= required_capacity then
        return
    end

    local new_capacity = math.max(required_capacity, math.max(4, self._data_capacity * 2))
    local new_data = rt.ByteData(rt.ByteDataFormat.UINT8, new_capacity * self._element_stride)

    if self._data ~= nil and self._data_capacity > 0 then
        ffi.copy(
            new_data:get_pointer(),
            self._data:get_pointer(),
            self._data_capacity * self._element_stride
        )
    end

    self._data = new_data
    self._data_capacity = new_capacity
end

function rt.SpriteBatch:_write_sprite_data(i, data)
    if not _has_ffi then
        self._data[i] = data
        return
    end

    local pointer = ffi.cast("float*", self._data:get_pointer())
    local element_offset = (i - 1) * self._element_stride / 4
    local data_i = 1

    for field_i, field in ipairs(self._buffer._field_i_to_format) do
        for component_i = 1, field.n_components do
            local byte_offset = self._buffer:get_byte_offset(field_i, component_i)
            rt.assert(byte_offset % 4 == 0,
                "In rt.SpriteBatch._write_sprite_data: expected 4-byte aligned float field offset, got `", byte_offset, "`"
            )
            pointer[element_offset + byte_offset / 4] = data[data_i]
            data_i = data_i + 1
        end
    end

    rt.assert(data_i == #data + 1,
        "In rt.SpriteBatch._write_sprite_data: graphics buffer format contains `", data_i - 1,
        "` components, but sprite data contains `", #data, "` values"
    )
end

--- @brief
--- @param angle Rotation in radians around the bottom-left corner
--- @return Integer
function rt.SpriteBatch:add(x, y, w, h, tx, ty, tw, th, flip_horizontally, flip_vertically, angle, r, g, b, a)
    if flip_horizontally == nil then flip_horizontally = false end
    if flip_vertically == nil then flip_vertically = false end
    if angle == nil then angle = 0 end
    if r == nil then r = 1 end
    if g == nil then g = 1 end
    if b == nil then b = 1 end
    if a == nil then a = 1 end

    meta.typecheck(
        x, mt.Number,
        y, mt.Number,
        w, mt.Number,
        h, mt.Number,
        tx, mt.Number,
        ty, mt.Number,
        tw, mt.Number,
        th, mt.Number,
        flip_horizontally, mt.Boolean,
        flip_vertically, mt.Boolean,
        angle, mt.Number,
        r, mt.Number,
        g, mt.Number,
        b, mt.Number,
        a, mt.Number
    )

    local data = self._params_to_data(
        x, y, w, h,
        tx, ty, tw, th,
        flip_horizontally, flip_vertically,
        angle,
        r, g, b, a
    )

    self._current_i = self._current_i + 1
    if _has_ffi then
        self:_ensure_data_capacity(self._current_i)
    end
    self:_write_sprite_data(self._current_i, data)
    self._needs_update = true
    self._first_index_that_needs_update = math.min(self._first_index_that_needs_update, self._current_i)
    self._last_index_that_needs_update = math.max(self._last_index_that_needs_update, self._current_i)
    return self._current_i
end

--- @brief
function rt.SpriteBatch:set(i, x, y, w, h, tx, ty, tw, th, flip_horizontally, flip_vertically, angle, r, g, b, a)
    meta.typecheck(i, mt.Number)

    if flip_horizontally == nil then flip_horizontally = false end
    if flip_vertically == nil then flip_vertically = false end
    if angle == nil then angle = 0 end
    if r == nil then r = 1 end
    if g == nil then g = 1 end
    if b == nil then b = 1 end
    if a == nil then a = 1 end

    meta.typecheck(
        x, mt.Number,
        y, mt.Number,
        w, mt.Number,
        h, mt.Number,
        tx, mt.Number,
        ty, mt.Number,
        tw, mt.Number,
        th, mt.Number,
        flip_horizontally, mt.Boolean,
        flip_vertically, mt.Boolean,
        angle, mt.Number,
        r, mt.Number,
        g, mt.Number,
        b, mt.Number,
        a, mt.Number
    )

    if i < 1 or i > self._current_i or i % 1 ~= 0 then
        rt.error("In rt.SpriteBatch.set: index `", i, "` is out of bounds for a batch with `", self._current_i, "` sprites")
        return
    end

    self:_write_sprite_data(i, self._params_to_data(
        x, y, w, h,
        tx, ty, tw, th,
        flip_horizontally, flip_vertically,
        angle,
        r, g, b, a
    ))

    self._needs_update = true
    self._first_index_that_needs_update = math.min(self._first_index_that_needs_update, i)
    self._last_index_that_needs_update = math.max(self._last_index_that_needs_update, i)
end

--- @brief
function rt.SpriteBatch:clear()
    if not _has_ffi then
        self._data = {}
    end
    self._current_i = 0
    self._needs_update = true
    self._first_index_that_needs_update = 1
    self._last_index_that_needs_update = 0
end

--- @brief
function rt.SpriteBatch:_upload()
    if self._current_i == 0 then
        return
    end

    self:_ensure_buffer_capacity(self._current_i)

    if self._first_index_that_needs_update == math.huge or self._last_index_that_needs_update == -math.huge then
        return
    end

    if _has_ffi then
        self._buffer:replace_data(self._data)
    else
        self._buffer:replace_data(self._data,
            self._first_index_that_needs_update, -- data offset
            self._first_index_that_needs_update, -- buffer offset
            self._last_index_that_needs_update - self._first_index_that_needs_update + 1 -- count
        )
    end

    self._first_index_that_needs_update = math.huge
    self._last_index_that_needs_update = -math.huge
end

--- @brief
function rt.SpriteBatch:draw()
    if self._current_i == 0 then
        return
    end

    if self._needs_update then
        self:_upload()
        self._needs_update = false
    end

    _shader:bind()
    _shader:send("SpriteBuffer", self._buffer)
    if _use_subpixel_filtering then
        _shader:send("texture_resolution", { self._texture:get_size() })
    end
    self._mesh:draw_instanced(self._current_i)
    _shader:unbind()
end
