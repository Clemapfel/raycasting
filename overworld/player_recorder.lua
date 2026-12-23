require "common.player"
require "common.player_body"
require "common.player_trail"
require "common.input_manager"
require "common.path"
require "common.version"
require "common.byte_data"

rt.settings.overworld.player_recorder = {
    path_directory = "paths",
    color = rt.Palette.AQUAMARINE_1
}

--- @class ow.PlayerRecorder
ow.PlayerRecorder = meta.class("PlayerRecorder")

ow.PlayerRecorderState = {
    INACTIVE = "inactive",
    RECORDING = "recording",
    PLAYBACK = "playback"
}
ow.PlayerRecorderState = meta.enum("PlayerRecorderState", ow.PlayerRecorderState)

local TRUE = 1
local FALSE = 0

local _x_offset = 0
local _y_offset = 1
local _is_bubble_offset = 2
local _elapsed_offset = 3

local _up_squish = 4
local _up_squish_nx = 5
local _up_squish_ny = 6
local _up_squish_origin_x = 7
local _up_squish_origin_y = 8

local _right_squish = 9
local _right_squish_nx = 10
local _right_squish_ny = 11
local _right_squish_origin_x = 12
local _right_squish_origin_y = 13

local _down_squish = 14
local _down_squish_nx = 15
local _down_squish_ny = 16
local _down_squish_origin_x = 17
local _down_squish_origin_y = 18

local _left_squish = 19
local _left_squish_nx = 20
local _left_squish_ny = 21
local _left_squish_origin_x = 22
local _left_squish_origin_y = 23

local _stride = _left_squish_origin_y + 1

--- @brief
function ow.PlayerRecorder:instantiate(scene, x, y)
    meta.typecheck(scene, ow.OverworldScene, x, mt.Number, y, mt.Number)

    self._scene = scene
    self._body = rt.PlayerBody(x, y)
    self._trail = nil -- rt.PlayerTrail

    self._state = ow.PlayerRecorderState.INACTIVE

    self._data = {}
    self._path_elapsed = 0
    self._path_duration = 0
    self._should_loop = true

    self._position_path = nil -- rt.Path2D
    self._bubble_path = nil -- { is_bubble, is_bubble, ... }
    self._up_squish_path = nil -- { t, nx, ny, origin_x, origin_y, t, ... }
    self._right_squish_path = nil -- "
    self._down_squish_path = nil
    self._left_squish_path = nil

    self._color = nil -- rt.RGBA
    self:set_color(rt.settings.overworld.player_recorder.color)

    self._trail = rt.PlayerTrail(self)
end

local _at = function(data, base, property_offset)
    local n_nodes = math.floor(#data / _stride)
    if n_nodes == 0 then return nil end

    local node = math.clamp(math.floor(base + 0.5), 1, n_nodes)
    return data[(node - 1) * _stride + 1 + property_offset]
end

--- @brief
function ow.PlayerRecorder:set_state(state)
    meta.typecheck(state, ow.PlayerRecorderState)

    local before = self._state
    if before == state then return end

    if before == ow.PlayerRecorderState.RECORDING then
        self._path_duration = self._path_elapsed
    end

    if state == ow.PlayerRecorderState.PLAYBACK then
        local data = self._data
        local n_nodes = math.floor(#data / _stride)
        if n_nodes == 0 then
            self._state = ow.PlayerRecorderState.INACTIVE
            self._position_path = nil
            return
        end

        local positions = {}
        local is_bubble = {}

        local up_squish = {}
        local right_squish = {}
        local down_squish = {}
        local left_squish = {}

        local push = function(t, data, offset)
            local x = data[offset]
            rt.assert(x ~= nil, offset, #data) -- here
            table.insert(t, x)
        end

        for i = 1, #data, _stride do
            push(positions, data, i + _x_offset)
            push(positions, data, i + _y_offset)

            push(is_bubble, data, i + _is_bubble_offset)

            push(up_squish, data, i + _up_squish)
            push(up_squish, data, i + _up_squish_nx)
            push(up_squish, data, i + _up_squish_ny)
            push(up_squish, data, i + _up_squish_origin_x)
            push(up_squish, data, i + _up_squish_origin_y)

            push(right_squish, data, i + _right_squish)
            push(right_squish, data, i + _right_squish_nx)
            push(right_squish, data, i + _right_squish_ny)
            push(right_squish, data, i + _right_squish_origin_x)
            push(right_squish, data, i + _right_squish_origin_y)

            push(down_squish, data, i + _down_squish)
            push(down_squish, data, i + _down_squish_nx)
            push(down_squish, data, i + _down_squish_ny)
            push(down_squish, data, i + _down_squish_origin_x)
            push(down_squish, data, i + _down_squish_origin_y)

            push(left_squish, data, i + _left_squish)
            push(left_squish, data, i + _left_squish_nx)
            push(left_squish, data, i + _left_squish_ny)
            push(left_squish, data, i + _left_squish_origin_x)
            push(left_squish, data, i + _left_squish_origin_y)
        end

        self._position_path = nil
        self._dbg = positions
        if n_nodes >= 2 then
            self._position_path = rt.Path2D(positions)
        end

        self._bubble_path = is_bubble
        self._up_squish_path = up_squish
        self._right_squish_path = right_squish
        self._down_squish_path = down_squish
        self._left_squish_path = left_squish

        self._path_elapsed = 0

        -- playback starts somewhere new, don't blend into it
        self._body:reset_interpolation()
        self._is_visible = true

    elseif state == ow.PlayerRecorderState.RECORDING then
        table.clear(self._data)

        self._path_elapsed = 0
        self._path_duration = 0

        self._position_path = nil
        self._bubble_path = nil
        self._up_squish_path = nil
        self._right_squish_path = nil
        self._down_squish_path = nil
        self._left_squish_path = nil

    elseif state == ow.PlayerRecorderState.INACTIVE then
        -- noop
    end

    self._state = state
end

--- @brief
function ow.PlayerRecorder:update(delta)
    if self._state == ow.PlayerRecorderState.INACTIVE then
        -- noop

    elseif self._state == ow.PlayerRecorderState.PLAYBACK then
        local data = self._data
        local path_duration = self._path_duration

        self._path_elapsed = self._path_elapsed + delta

        if self._path_elapsed > path_duration then
            if self._should_loop then
                self._path_elapsed = math.fmod(self._path_elapsed, path_duration)
                self._queue_trail_reset = true -- next frame
                self._body:reset_interpolation() -- don't blend from end to start
            else
                math.min(self._path_elapsed, path_duration)
            end
        end

        local bounds = self._scene():get_stage():get_camera():get_world_bounds()
        local padding = bounds.height -- high padding in case trail is visible
        bounds.x = bounds.x - padding
        bounds.y = bounds.y - padding
        bounds.width = bounds.width + 2 * padding
        bounds.height = bounds.height + 2 * padding

        local x, y = self._body:get_position()
        local r = self._body:get_radius()
        local is_visible = bounds:overlaps_circle(x, y, r)
        self._is_visible = is_visible

        local t = 1
        if path_duration > 0 then
            t = math.clamp(self._path_elapsed / path_duration, 0, 1)
        end

        local x, y
        local i
        if self._position_path ~= nil then
            x, y = self._position_path:at(t)
            i = self._position_path:get_index(t)
        else
            x = _at(data, 1, _x_offset)
            y = _at(data, 1, _y_offset)
            i = 1
        end

        local is_bubble = _at(data, i, _is_bubble_offset)

        local up = _at(data, i, _up_squish)
        local up_nx = _at(data, i, _up_squish_nx)
        local up_ny = _at(data, i, _up_squish_ny)
        local up_ox = _at(data, i, _up_squish_origin_x)
        local up_oy = _at(data, i, _up_squish_origin_y)

        local right = _at(data, i, _right_squish)
        local right_nx = _at(data, i, _right_squish_nx)
        local right_ny = _at(data, i, _right_squish_ny)
        local right_ox = _at(data, i, _right_squish_origin_x)
        local right_oy = _at(data, i, _right_squish_origin_y)

        local down = _at(data, i, _down_squish)
        local down_nx = _at(data, i, _down_squish_nx)
        local down_ny = _at(data, i, _down_squish_ny)
        local down_ox = _at(data, i, _down_squish_origin_x)
        local down_oy = _at(data, i, _down_squish_origin_y)

        local left = _at(data, i, _left_squish)
        local left_nx = _at(data, i, _left_squish_nx)
        local left_ny = _at(data, i, _left_squish_ny)
        local left_ox = _at(data, i, _left_squish_origin_x)
        local left_oy = _at(data, i, _left_squish_origin_y)

        local body = self._body

        body:set_position(x, y)
        body:set_state(ternary(
            is_bubble == TRUE,
            rt.PlayerBodyState.BUBBLE,
            rt.PlayerBodyState.NON_BUBBLE
        ))

        body:set_squish_state(
            up, up_nx, up_ny, up_ox, up_oy,
            right, right_nx, right_ny, right_ox, right_oy,
            down, down_nx, down_ny, down_ox, down_oy,
            left, left_nx, left_ny, left_ox, left_oy
        )

        if is_visible then
            self._body:update(delta)
            self._trail:update(delta)
        end

    elseif self._state == ow.PlayerRecorderState.RECORDING then
        local player = self._scene:get_player()
        local x, y = player:get_position()
        local is_bubble = player:get_is_bubble()

        local up, up_nx, up_ny, up_ox, up_oy,
        right, right_nx, right_ny, right_ox, right_oy,
        down, down_nx, down_ny, down_ox, down_oy,
        left, left_nx, left_ny, left_ox, left_oy
        = player:get_squish_state()

        local data = self._data
        local i = #data + 1

        local set = function(data, i, offset, value)
            if value == nil then rt.error(i, offset) end
            data[i + offset] = value
        end

        set(data, i, _x_offset, x)
        set(data, i, _y_offset, y)
        set(data, i, _is_bubble_offset, ternary(is_bubble, TRUE, FALSE))
        set(data, i, _elapsed_offset, self._path_elapsed)

        set(data, i, _up_squish, up)
        set(data, i, _up_squish_nx, up_nx)
        set(data, i, _up_squish_ny, up_ny)
        set(data, i, _up_squish_origin_x, up_ox)
        set(data, i, _up_squish_origin_y, up_oy)

        set(data, i, _right_squish, right)
        set(data, i, _right_squish_nx, right_nx)
        set(data, i, _right_squish_ny, right_ny)
        set(data, i, _right_squish_origin_x, right_ox)
        set(data, i, _right_squish_origin_y, right_oy)

        set(data, i, _down_squish, down)
        set(data, i, _down_squish_nx, down_nx)
        set(data, i, _down_squish_ny, down_ny)
        set(data, i, _down_squish_origin_x, down_ox)
        set(data, i, _down_squish_origin_y, down_oy)

        set(data, i, _left_squish, left)
        set(data, i, _left_squish_nx, left_nx)
        set(data, i, _left_squish_ny, left_ny)
        set(data, i, _left_squish_origin_x, left_ox)
        set(data, i, _left_squish_origin_y, left_oy)

        self._path_elapsed = self._path_elapsed + delta
    end

    if self._queue_trail_reset == true and self._trail ~= nil then
        self._trail:clear()
        self._queue_trail_reset = nil
    end
end

--- @brief
function ow.PlayerRecorder:draw_body()
    if self._state == ow.PlayerRecorderState.PLAYBACK then
        self._trail:draw_below()
        self._body:draw_body()
        self._trail:draw_above()
    end
end

--- @brief
function ow.PlayerRecorder:draw_core()
    if self._state == ow.PlayerRecorderState.PLAYBACK then
        self._body:draw_core()
    end

    if self._dbg ~= nil and #self._dbg >= 4 then
        love.graphics.line(self._dbg)
    end
end

--- @brief
function ow.PlayerRecorder:draw_bloom()
    if self._state == ow.PlayerRecorderState.PLAYBACK
        or self._state == ow.PlayerRecorderState.INACTIVE
    then
        self._body:draw_bloom()
    end
end

--- @brief
function ow.PlayerRecorder:export(id)
    if #self._data == 0 then return end

    local path = rt.settings.overworld.player_recorder.path_directory

    if not bd.exists(path) then
        bd.create_directory(path)
    end

    if not bd.is_directory(path) then
        rt.error("In ow.PlayerRecorder.export: unable to create directory `", path, "`")
        return
    end

    path = bd.join_path(path, id)
    bd.write_file(path, self:encode())

    rt.log("In ow.PlayerRecorder.export: wrote recording to `", path, "`")
end

--- @brief
function ow.PlayerRecorder:import(id)
    local path = bd.join_path(
        rt.settings.overworld.player_recorder.path_directory,
        id
    )

    if not bd.exists(path) then
        rt.error("In ow.PlayerRecorder.import: recording at `", path, "` does not exist")
        return
    end

    if not bd.is_file(path) then
        rt.error("In ow.PlayerRecorder.import: recording at `", path, "` is not a file")
        return
    end

    local encoded = bd.read_file(path)
    if encoded == nil then
        rt.error("In ow.PlayerRecorder.import: unable to read recording at `", path, "`")
        return
    end

    local imported, duration = self:decode(encoded)
    if imported == nil then
        rt.error("In ow.PlayerRecorder.import: failed to import recording at `", path, "`")
        return
    end

    self._data = imported
    self._path_duration = duration
    self._path_elapsed = 0
end

do
    local generate_signature = function()
        local secret = rt.settings.overworld.player_recorder.signature

        if type(secret) ~= "string" or secret == "" then
            rt.error("In ow.PlayerRecorder: missing player recorder signature setting")
            return nil
        end

        local out = string.reverse(string.sha256(secret))
        local hex_chars = "0123456789abcdef"
        local chars = {}

        for i = 1, #out do
            local c = string.sub(out, i, i)
            local pos = string.find(hex_chars, c, 1, true)
            local new_pos = ((pos - 1 + i) % 16) + 1
            chars[i] = string.sub(hex_chars, new_pos, new_pos)
        end

        return table.concat(chars)
    end

    -- data formats
    local header_format, node_format = {}, {}

    local FLOAT64 = rt.ByteDataFormat.FLOAT64
    local FLOAT32 = rt.ByteDataFormat.FLOAT32
    local INT32 = rt.ByteDataFormat.INT32
    local UINT32 = rt.ByteDataFormat.UINT32
    local INT16 = rt.ByteDataFormat.INT16
    local UINT16 = rt.ByteDataFormat.UINT16
    local INT8 = rt.ByteDataFormat.INT8
    local UINT8 = rt.ByteDataFormat.UINT8
    local STRING = "STRING"

    local functions = rt.ByteData._format_to_getter_setter
    local formats = rt.ByteDataFormat

    local type_to_setter = {
        [FLOAT64] = functions[formats.FLOAT64].set,
        [FLOAT32] = functions[formats.FLOAT32].set,
        [INT32] = functions[formats.INT32].set,
        [UINT32] = functions[formats.UINT32].set,
        [INT16] = functions[formats.INT16].set,
        [UINT16] = functions[formats.UINT16].set,
        [INT8] = functions[formats.INT8].set,
        [UINT8] = functions[formats.UINT8].set,
        [STRING] = "setString"
    }

    local type_to_getter = {
        [FLOAT64] = functions[formats.FLOAT64].get,
        [FLOAT32] = functions[formats.FLOAT32].get,
        [INT32] = functions[formats.INT32].get,
        [UINT32] = functions[formats.UINT32].get,
        [INT16] = functions[formats.INT16].get,
        [UINT16] = functions[formats.UINT16].get,
        [INT8] = functions[formats.INT8].get,
        [UINT8] = functions[formats.UINT8].get,
        [STRING] = "getString"
    }

    local add = function(format, id, type, n_bytes)
        if format.size == nil then
            format.size = 0
        end

        format[id] = {
            offset = format.size,
            id = id,
            type = type,
            setter = type_to_setter[type],
            getter = type_to_getter[type],
            length = n_bytes or 0
        }

        n_bytes = n_bytes or rt.ByteData.format_to_n_bytes(type)
        format.size = format.size + n_bytes
    end

    local GAME_VERSION_MAJOR = "GAME_VERSION_MAJOR"
    local GAME_VERSION_MINOR = "GAME_VERSION_MINOR"
    local FPS = "FPS"
    local DURATION = "DURATION"
    local TIME = "TIME"
    local N_NODES = "N_NODES"
    local LEVEL_SHA256 = "LEVEL_SHA256"
    local LEVEL_ID = "LEVEL_NAME"
    local SIGNATURE = "SIGNATURE"

    local X_POSITION = "X_POSITION"
    local Y_POSITION = "Y_POSITION"
    local IS_BUBBLE = "IS_BUBBLE"
    local ELAPSED = "ELAPSED"

    local UP_SQUISH = "UP_SQUISH"
    local UP_SQUISH_NX = "UP_SQUISH_NX"
    local UP_SQUISH_NY = "UP_SQUISH_NY"
    local UP_SQUISH_ORIGIN_X = "UP_SQUISH_ORIGIN_X"
    local UP_SQUISH_ORIGIN_Y = "UP_SQUISH_ORIGIN_Y"

    local RIGHT_SQUISH = "RIGHT_SQUISH"
    local RIGHT_SQUISH_NX = "RIGHT_SQUISH_NX"
    local RIGHT_SQUISH_NY = "RIGHT_SQUISH_NY"
    local RIGHT_SQUISH_ORIGIN_X = "RIGHT_SQUISH_ORIGIN_X"
    local RIGHT_SQUISH_ORIGIN_Y = "RIGHT_SQUISH_ORIGIN_Y"

    local DOWN_SQUISH = "DOWN_SQUISH"
    local DOWN_SQUISH_NX = "DOWN_SQUISH_NX"
    local DOWN_SQUISH_NY = "DOWN_SQUISH_NY"
    local DOWN_SQUISH_ORIGIN_X = "DOWN_SQUISH_ORIGIN_X"
    local DOWN_SQUISH_ORIGIN_Y = "DOWN_SQUISH_ORIGIN_Y"

    local LEFT_SQUISH = "LEFT_SQUISH"
    local LEFT_SQUISH_NX = "LEFT_SQUISH_NX"
    local LEFT_SQUISH_NY = "LEFT_SQUISH_NY"
    local LEFT_SQUISH_ORIGIN_X = "LEFT_SQUISH_ORIGIN_X"
    local LEFT_SQUISH_ORIGIN_Y = "LEFT_SQUISH_ORIGIN_Y"

    -- header format
    add(header_format, GAME_VERSION_MAJOR, UINT16)
    add(header_format, GAME_VERSION_MINOR, UINT16)
    add(header_format, DURATION, FLOAT64)
    add(header_format, FPS, UINT32)
    add(header_format, TIME, UINT32)
    add(header_format, N_NODES, UINT32)
    add(header_format, LEVEL_ID, STRING, 64)
    add(header_format, LEVEL_SHA256, STRING, 64)
    add(header_format, SIGNATURE, STRING, 64)

    -- node format
    -- every recorded field is stored; only the bubble flag is not a float
    local node_fields = {
        { id = X_POSITION, offset = _x_offset, type = FLOAT64 },
        { id = Y_POSITION, offset = _y_offset, type = FLOAT64 },
        { id = IS_BUBBLE, offset = _is_bubble_offset, type = UINT8 },
        { id = ELAPSED, offset = _elapsed_offset, type = FLOAT64 },

        { id = UP_SQUISH, offset = _up_squish, type = FLOAT64 },
        { id = UP_SQUISH_NX, offset = _up_squish_nx, type = FLOAT64 },
        { id = UP_SQUISH_NY, offset = _up_squish_ny, type = FLOAT64 },
        { id = UP_SQUISH_ORIGIN_X, offset = _up_squish_origin_x, type = FLOAT64 },
        { id = UP_SQUISH_ORIGIN_Y, offset = _up_squish_origin_y, type = FLOAT64 },

        { id = RIGHT_SQUISH, offset = _right_squish, type = FLOAT64 },
        { id = RIGHT_SQUISH_NX, offset = _right_squish_nx, type = FLOAT64 },
        { id = RIGHT_SQUISH_NY, offset = _right_squish_ny, type = FLOAT64 },
        { id = RIGHT_SQUISH_ORIGIN_X, offset = _right_squish_origin_x, type = FLOAT64 },
        { id = RIGHT_SQUISH_ORIGIN_Y, offset = _right_squish_origin_y, type = FLOAT64 },

        { id = DOWN_SQUISH, offset = _down_squish, type = FLOAT64 },
        { id = DOWN_SQUISH_NX, offset = _down_squish_nx, type = FLOAT64 },
        { id = DOWN_SQUISH_NY, offset = _down_squish_ny, type = FLOAT64 },
        { id = DOWN_SQUISH_ORIGIN_X, offset = _down_squish_origin_x, type = FLOAT64 },
        { id = DOWN_SQUISH_ORIGIN_Y, offset = _down_squish_origin_y, type = FLOAT64 },

        { id = LEFT_SQUISH, offset = _left_squish, type = FLOAT64 },
        { id = LEFT_SQUISH_NX, offset = _left_squish_nx, type = FLOAT64 },
        { id = LEFT_SQUISH_NY, offset = _left_squish_ny, type = FLOAT64 },
        { id = LEFT_SQUISH_ORIGIN_X, offset = _left_squish_origin_x, type = FLOAT64 },
        { id = LEFT_SQUISH_ORIGIN_Y, offset = _left_squish_origin_y, type = FLOAT64 }
    }

    for _, field in ipairs(node_fields) do
        add(node_format, field.id, field.type)
    end

    --- @brief
    function ow.PlayerRecorder:encode()
        if #self._data % _stride ~= 0 then
            rt.error("In ow.PlayerRecorder.encode: recording contains an incomplete node")
            return nil
        end

        local n_nodes = math.floor(#self._data / _stride)
        local stage = self._scene:get_stage()

        local size = header_format.size + n_nodes * node_format.size
        local byte_data = love.data.newByteData(size)

        local set = function(format, id, value, offset)
            local entry = format[id]
            assert(entry ~= nil)

            if entry.type == STRING then
                byte_data[entry.setter](
                    byte_data,
                    value,
                    entry.offset + (offset or 0)
                )
            else
                byte_data[entry.setter](
                    byte_data,
                    entry.offset + (offset or 0),
                    value
                )
            end
        end

        -- write header
        local major, minor = rt.get_version()

        local duration = self._path_duration or 0
        if self._state == ow.PlayerRecorderState.RECORDING then
            duration = self._path_elapsed
        end

        local timestep = rt.SceneManager:get_timestep()

        set(header_format, GAME_VERSION_MAJOR, major)
        set(header_format, GAME_VERSION_MINOR, minor)
        set(header_format, DURATION, duration)
        set(header_format, FPS, math.floor(1 / timestep))
        set(header_format, TIME, os.time())
        set(header_format, N_NODES, n_nodes)

        local hash = stage:get_config_hash()

        set(header_format, LEVEL_SHA256, hash)
        set(header_format, LEVEL_ID, string.sha256(stage:get_id()))

        local signed = generate_signature()
        if signed == nil then return nil end
        set(header_format, SIGNATURE, signed)

        for node_index = 0, n_nodes - 1 do
            local byte_offset = header_format.size + node_index * node_format.size
            local data_offset = node_index * _stride

            for _, field in ipairs(node_fields) do
                local value = self._data[data_offset + field.offset + 1]

                if value == nil then
                    rt.error(
                        "In ow.PlayerRecorder.encode: missing value for field `",
                        field.id,
                        "` in node `",
                        node_index + 1,
                        "`"
                    )
                    return nil
                end

                if field.id == IS_BUBBLE then
                    value = (value == TRUE or value == true) and TRUE or FALSE
                elseif not meta.is_number(value) then
                    rt.error(
                        "In ow.PlayerRecorder.encode: expected numeric value for field `",
                        field.id,
                        "` in node `",
                        node_index + 1,
                        "`"
                    )
                    return nil
                end

                set(node_format, field.id, value, byte_offset)
            end
        end

        return byte_data:getString()
    end

    --- @brief
    function ow.PlayerRecorder:decode(encoded)
        if type(encoded) ~= "string" then
            rt.error("In ow.PlayerRecorder.decode: expected encoded data as a string")
            return nil, 0
        end

        if #encoded < header_format.size then
            rt.error("In ow.PlayerRecorder.decode: encoded recording has an incomplete header")
            return nil, 0
        end

        local byte_data = love.data.newByteData(encoded)

        local get = function(format, id, offset)
            local entry = format[id]
            assert(entry ~= nil)

            if entry.type == STRING then
                return byte_data[entry.getter](
                    byte_data,
                    entry.offset + (offset or 0),
                    entry.length
                )
            else
                return byte_data[entry.getter](
                    byte_data,
                    entry.offset + (offset or 0)
                )
            end
        end

        -- read and validate header
        local major, minor = rt.get_version()

        local encoded_major = get(header_format, GAME_VERSION_MAJOR)
        local encoded_minor = get(header_format, GAME_VERSION_MINOR)

        if encoded_major ~= major or encoded_minor ~= minor then
            rt.warning(
                "In ow.PlayerRecorder.decode: encoded path has version `", encoded_major, ".", encoded_minor, "`, but game is version `", major, ".", minor, "`"
            )
        end

        self._path_duration = get(header_format, DURATION)

        local fps = get(header_format, FPS)
        if fps == 0 then
            rt.error("In ow.PlayerRecorder.decode: encoded recording has an invalid FPS value")
            return nil, 0
        end

        local encoded_signature = get(header_format, SIGNATURE)
        if encoded_signature ~= generate_signature() then
            rt.fatal("In ow.PlayerRecorder.decode: encoded path has invalid signature")
            return nil, 0
        end

        local encoded_level_id = get(header_format, LEVEL_ID)
        if string.sha256(stage:get_id()) ~= encoded_level_id then
            rt.fatal("In ow.PlayerRecorder.decode: encoded path has a level ID that is different from the current ID")
            return nil, 0
        end

        local encoded_level_hash = get(header_format, LEVEL_SHA256)
        if stage:get_config_hash() ~= encoded_level_hash then
            rt.critical("In ow.PlayerRecorder.decode: encoded path uses a different version of the level than is currently active")
        end

        local n_nodes = get(header_format, N_NODES)

        local expected_size = header_format.size + n_nodes * node_format.size
        if #encoded < expected_size then
            rt.error("In ow.PlayerRecorder.decode: encoded recording is truncated")
            return nil, 0
        end

        if n_nodes <= 0 then
            self._path_elapsed = 0
            return {}, 0
        end

        local result = {}
        for node_index = 0, n_nodes - 1 do
            local byte_offset = header_format.size + node_index * node_format.size
            local data_offset = node_index * _stride

            for _, field in ipairs(node_fields) do
                result[data_offset + field.offset + 1] = get(
                    node_format,
                    field.id,
                    byte_offset
                )
            end
        end

        self._path_elapsed = 0
        return result, self._path_duration
    end
end


--- @brief
function ow.PlayerRecorder:reset()
    self._path_elapsed = 0
    self._body:relax()
    self._trail:clear()
end

--- @brief
function ow.PlayerRecorder:get_state()
    return self._state
end

--- @brief
function ow.PlayerRecorder:set_contour_query(query)
    meta.typecheck(query, ow.ContourQuery)
    self._body:set_contour_query(query)
end


--- @brief
function ow.PlayerRecorder:get_position()
    return self._body:get_position()
end

--- @brief
function ow.PlayerRecorder:set_frame_interpolation(t)
    self._body:set_frame_interpolation(t)
end

--- @brief position for drawing only, used by the trail
function ow.PlayerRecorder:get_render_position()
    -- off-screen the trail is not updated, so leave its head where it is
    if self._is_visible == false then
        local history = self._trail._position_history
        return history[#history - 1], history[#history]
    end

    return self._body:get_render_position()
end

--- @brief
function ow.PlayerRecorder:get_radius()
    return rt.settings.player.radius -- core
end

--- @brief
function ow.PlayerRecorder:get_velocity()
    if self._state == ow.PlayerRecorderState.PLAYBACK then
        return self._position_path:get_derivative_at(self._path_elapsed / self._path_duration)
    else
        return 0, 0
    end
end

--- @brief
function ow.PlayerRecorder:get_body()
    return self._body
end

--- @brief
function ow.PlayerRecorder:get_color()
    return self._color
end

--- @brief
function ow.PlayerRecorder:get_state()
    return self._state
end

--- @brief
function ow.PlayerRecorder:get_flow()
    return 1
end

--- @brief
function ow.PlayerRecorder:get_is_bubble()
    return self._body:get_state() == rt.PlayerBodyState.BUBBLE
end

--- @brief
function ow.PlayerRecorder:get_is_ghost()
    return false
end

--- @brief
function ow.PlayerRecorder:get_is_disabled()
    return false
end

--- @brief
function ow.PlayerRecorder:get_is_trail_enabled()
    return self._state == ow.PlayerRecorderState.PLAYBACK
end

--- @brief
function ow.PlayerRecorder:set_color(color)
    meta.typecheck(color, rt.RGBA)
    self._color = color
    self._body:set_color(color)
end

--- @brief
function ow.PlayerRecorder:set_should_loop(b)
    self._should_loop = b
end

--- @brief
function ow.PlayerRecorder:get_should_loop()
    return self._should_loop
end

--- @brief
function ow.PlayerRecorder:collect_segment_lights(callback)
    self._trail:collect_segment_lights(callback)
end

--- @brief
function ow.PlayerRecorder:collect_point_lights(callback)
    local x, y = self._body:get_render_position()
    local radius = self:get_radius()
    local r, g, b, a = self:get_color():unpack()
    callback(x, y, radius, r, g, b, a)
end

--- @brief
function ow.PlayerRecorder:reset()
    table.clear(self._data)
    self._state = ow.PlayerRecorderState.INACTIVE
end