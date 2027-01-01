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
local _flow_offset = 4

local _up_squish = 5
local _up_squish_nx = 6
local _up_squish_ny = 7
local _up_squish_origin_x = 8
local _up_squish_origin_y = 9

local _right_squish = 10
local _right_squish_nx = 11
local _right_squish_ny = 12
local _right_squish_origin_x = 13
local _right_squish_origin_y = 14

local _down_squish = 15
local _down_squish_nx = 16
local _down_squish_ny = 17
local _down_squish_origin_x = 18
local _down_squish_origin_y = 19

local _left_squish = 20
local _left_squish_nx = 21
local _left_squish_ny = 22
local _left_squish_origin_x = 23
local _left_squish_origin_y = 24

local _squish_offsets = {
    _up_squish, _up_squish_nx, _up_squish_ny, _up_squish_origin_x, _up_squish_origin_y,
    _right_squish, _right_squish_nx, _right_squish_ny, _right_squish_origin_x, _right_squish_origin_y,
    _down_squish, _down_squish_nx, _down_squish_ny, _down_squish_origin_x, _down_squish_origin_y,
    _left_squish, _left_squish_nx, _left_squish_ny, _left_squish_origin_x, _left_squish_origin_y
}

local _stride = _left_squish_origin_y + 1

--- @brief
function ow.PlayerRecorder:instantiate(stage, x, y)
    if x == nil then x = 0 end
    if y == nil then y = 0 end
    meta.typecheck(stage, ow.Stage, x, mt.Number, y, mt.Number)

    self._stage = stage
    self._body = rt.PlayerBody(x, y)
    self._trail = nil -- rt.PlayerTrail

    self._state = ow.PlayerRecorderState.INACTIVE

    self._data = {}
    self._path_elapsed = 0
    self._path_duration = 0
    self._should_loop = true
    self._queue_trail_reset = nil
    self._is_visible = true

    self._position_path = nil -- rt.Path2D
    self._position_index_to_node_index = nil
    self._flow_path = nil -- rt.Path1D
    self._squish_paths = nil -- { [property_offset] = rt.Path1D, ... }

    self._flow = TRUE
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

function ow.PlayerRecorder:_clear()
    self._position_path = nil
    self._position_index_to_node_index = nil
    self._flow_path = nil
    self._squish_paths = nil
end

--- @brief
function ow.PlayerRecorder:set_state(state)
    meta.typecheck(state, ow.PlayerRecorderState)

    local before = self._state
    if before == state then return end

    if before == ow.PlayerRecorderState.RECORDING then
        self._path_duration = self._path_elapsed
        local n_nodes = math.floor(#self._data / _stride)
        if n_nodes > 0 then
            self._path_duration = math.max(
                self._path_duration,
                _at(self._data, n_nodes, _elapsed_offset) or 0
            )
        end
    end

    if state == ow.PlayerRecorderState.PLAYBACK then
        local data = self._data
        local n_nodes = math.floor(#data / _stride)
        if n_nodes == 0 then
            self._state = ow.PlayerRecorderState.INACTIVE
            self:_clear()
            self._path_elapsed = 0
            self._flow = TRUE
            return
        end

        local duration = self._path_duration
        local points = {}
        local sample_indices = {}
        local parameterization = {}
        local n_points = 0
        local last_elapsed = 0
        local last_sample_index = 1
        local first_elapsed = _at(data, 1, _elapsed_offset)
        local path_is_valid = true

        if not meta.is_number(duration) or math.is_inf(duration) or duration < 0 then
            rt.error("In ow.PlayerRecorder: invalid recording duration `", duration, "`")
            path_is_valid = false
        elseif not meta.is_number(first_elapsed) or math.is_inf(first_elapsed)
            or first_elapsed < 0 or first_elapsed > duration
        then
            rt.error("In ow.PlayerRecorder: invalid first recording timestamp `", first_elapsed, "`")
            path_is_valid = false
        end

        if path_is_valid then
            -- hold the first sample if the recording starts after time zero.
            n_points = n_points + 1
            points[1] = _at(data, 1, _x_offset)
            points[2] = _at(data, 1, _y_offset)
            sample_indices[n_points] = 1
            last_elapsed = 0
            if first_elapsed > 0 then
                n_points = n_points + 1
                local offset = (n_points - 1) * 2
                points[offset + 1] = _at(data, 1, _x_offset)
                points[offset + 2] = _at(data, 1, _y_offset)
                sample_indices[n_points] = 1
                parameterization[n_points - 1] = first_elapsed / duration
                last_elapsed = first_elapsed
            end

            -- append each timestamp directly; replace the previous point for duplicate timestamps.
            local previous_elapsed = first_elapsed
            for i = 2, n_nodes do
                local elapsed = _at(data, i, _elapsed_offset)
                if not meta.is_number(elapsed) or math.is_inf(elapsed)
                    or elapsed < previous_elapsed or elapsed > duration
                then
                    rt.error("In ow.PlayerRecorder: invalid recording timestamp at node `", i, "`")
                    path_is_valid = false
                    break
                end

                if elapsed == previous_elapsed then
                    local offset = (n_points - 1) * 2
                    points[offset + 1] = _at(data, i, _x_offset)
                    points[offset + 2] = _at(data, i, _y_offset)
                    sample_indices[n_points] = i
                else
                    n_points = n_points + 1
                    local offset = (n_points - 1) * 2
                    points[offset + 1] = _at(data, i, _x_offset)
                    points[offset + 2] = _at(data, i, _y_offset)
                    sample_indices[n_points] = i
                    local interval = elapsed - last_elapsed
                    rt.assert(interval > 0)
                    parameterization[n_points - 1] = interval / duration
                    last_elapsed = elapsed
                end

                last_sample_index = i
                previous_elapsed = elapsed
            end

            if path_is_valid and previous_elapsed < duration then
                n_points = n_points + 1
                local offset = (n_points - 1) * 2
                points[offset + 1] = _at(data, last_sample_index, _x_offset)
                points[offset + 2] = _at(data, last_sample_index, _y_offset)
                sample_indices[n_points] = last_sample_index
                local interval = duration - last_elapsed
                rt.assert(interval > 0)
                parameterization[n_points - 1] = interval / duration
            end
        end

        self._position_path = nil
        self._position_index_to_node_index = sample_indices
        if path_is_valid and duration > 0 and n_points >= 2 then
            local total = 0
            for i = 1, #parameterization - 1 do
                total = total + parameterization[i]
            end
            parameterization[#parameterization] = 1 - total

            self._position_path = rt.Path2D(points)
            self._position_path:override_parameterization(table.unpack(parameterization))
        end
        self._dbg = self._position_path ~= nil and self._position_path:get_points() or nil

        self._flow_path = nil
        self._squish_paths = nil
        if self._position_path ~= nil then
            local sample_indices = self._position_index_to_node_index
            local flow_points = {}
            for i = 1, #sample_indices do
                flow_points[i] = _at(data, sample_indices[i], _flow_offset)
            end
            self._flow_path = rt.Path1D(flow_points)
            self._flow_path:override_parameterization(table.unpack(parameterization))

            self._squish_paths = {}
            for i = 1, #_squish_offsets do
                local property_offset = _squish_offsets[i]
                local points = {}
                for j = 1, #sample_indices do
                    points[j] = _at(data, sample_indices[j], property_offset)
                end
                local path = rt.Path1D(points)
                path:override_parameterization(table.unpack(parameterization))
                self._squish_paths[property_offset] = path
            end
        end

        self._flow = self._flow_path ~= nil and self._flow_path:at(0)
            or _at(data, 1, _flow_offset)
            or TRUE

        self._path_elapsed = 0
        self._is_visible = true
        self._queue_trail_reset = nil
        self._trail:clear()

    elseif state == ow.PlayerRecorderState.RECORDING then
        table.clear(self._data)
        self._path_elapsed = 0
        self._path_duration = 0
        self:_clear()
        self._flow = TRUE
        self._is_visible = true
        self._queue_trail_reset = nil
        self._trail:clear()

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

        if path_duration > 0 then
            self._path_elapsed = self._path_elapsed + delta
            if self._path_elapsed >= path_duration then
                if self._should_loop then
                    self._path_elapsed = self._path_elapsed % path_duration
                    self._queue_trail_reset = true
                    self._body:reset_interpolation()
                else
                    self._path_elapsed = path_duration
                end
            end
        else
            self._path_elapsed = 0
        end

        local t = 0
        if path_duration > 0 then
            t = math.clamp(self._path_elapsed / path_duration, 0, 1)
        end

        local x, y
        local i
        if self._position_path ~= nil then
            x, y = self._position_path:at(t)
            local path_node_index = self._position_path:get_index(t) or 1
            i = self._position_index_to_node_index[path_node_index] or 1
        else
            i = self._position_index_to_node_index ~= nil and self._position_index_to_node_index[1] or 1
            x = _at(data, i, _x_offset)
            y = _at(data, i, _y_offset)
        end

        local is_bubble = _at(data, i, _is_bubble_offset)

        local flow = _at(data, i, _flow_offset)
        if self._flow_path ~= nil then
            flow = self._flow_path:at(t)
        end
        self._flow = flow

        local squish_paths = self._squish_paths
        local up = squish_paths ~= nil and squish_paths[_up_squish]:at(t) or _at(data, i, _up_squish)
        local up_nx = squish_paths ~= nil and squish_paths[_up_squish_nx]:at(t) or _at(data, i, _up_squish_nx)
        local up_ny = squish_paths ~= nil and squish_paths[_up_squish_ny]:at(t) or _at(data, i, _up_squish_ny)
        local up_ox = squish_paths ~= nil and squish_paths[_up_squish_origin_x]:at(t) or _at(data, i, _up_squish_origin_x)
        local up_oy = squish_paths ~= nil and squish_paths[_up_squish_origin_y]:at(t) or _at(data, i, _up_squish_origin_y)

        local right = squish_paths ~= nil and squish_paths[_right_squish]:at(t) or _at(data, i, _right_squish)
        local right_nx = squish_paths ~= nil and squish_paths[_right_squish_nx]:at(t) or _at(data, i, _right_squish_nx)
        local right_ny = squish_paths ~= nil and squish_paths[_right_squish_ny]:at(t) or _at(data, i, _right_squish_ny)
        local right_ox = squish_paths ~= nil and squish_paths[_right_squish_origin_x]:at(t) or _at(data, i, _right_squish_origin_x)
        local right_oy = squish_paths ~= nil and squish_paths[_right_squish_origin_y]:at(t) or _at(data, i, _right_squish_origin_y)

        local down = squish_paths ~= nil and squish_paths[_down_squish]:at(t) or _at(data, i, _down_squish)
        local down_nx = squish_paths ~= nil and squish_paths[_down_squish_nx]:at(t) or _at(data, i, _down_squish_nx)
        local down_ny = squish_paths ~= nil and squish_paths[_down_squish_ny]:at(t) or _at(data, i, _down_squish_ny)
        local down_ox = squish_paths ~= nil and squish_paths[_down_squish_origin_x]:at(t) or _at(data, i, _down_squish_origin_x)
        local down_oy = squish_paths ~= nil and squish_paths[_down_squish_origin_y]:at(t) or _at(data, i, _down_squish_origin_y)

        local left = squish_paths ~= nil and squish_paths[_left_squish]:at(t) or _at(data, i, _left_squish)
        local left_nx = squish_paths ~= nil and squish_paths[_left_squish_nx]:at(t) or _at(data, i, _left_squish_nx)
        local left_ny = squish_paths ~= nil and squish_paths[_left_squish_ny]:at(t) or _at(data, i, _left_squish_ny)
        local left_ox = squish_paths ~= nil and squish_paths[_left_squish_origin_x]:at(t) or _at(data, i, _left_squish_origin_x)
        local left_oy = squish_paths ~= nil and squish_paths[_left_squish_origin_y]:at(t) or _at(data, i, _left_squish_origin_y)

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

        local bounds = self._stage:get_camera():get_world_bounds()
        local padding = bounds.height
        bounds.x = bounds.x - padding
        bounds.y = bounds.y - padding
        bounds.width = bounds.width + 2 * padding
        bounds.height = bounds.height + 2 * padding

        local is_visible = bounds:overlaps_circle(x, y, body:get_radius())
        self._is_visible = is_visible
        if is_visible then
            body:update(delta)
            self._trail:update(delta)
        end

    elseif self._state == ow.PlayerRecorderState.RECORDING then
        local player = self._stage:get_scene():get_player()
        local x, y = player:get_position()
        local is_bubble = player:get_is_bubble()
        local flow = player:get_flow()

        local up, up_nx, up_ny, up_ox, up_oy,
        right, right_nx, right_ny, right_ox, right_oy,
        down, down_nx, down_ny, down_ox, down_oy,
        left, left_nx, left_ny, left_ox, left_oy
        = player:get_squish_state()

        local values = {
            x, y, ternary(is_bubble, TRUE, FALSE), self._path_elapsed, flow,
            up, up_nx, up_ny, up_ox, up_oy,
            right, right_nx, right_ny, right_ox, right_oy,
            down, down_nx, down_ny, down_ox, down_oy,
            left, left_nx, left_ny, left_ox, left_oy
        }

        for i = 1, _stride do
            local value = values[i]
            if value == nil then
                rt.error("In ow.PlayerRecorder.update: player state is missing field `", i, "`")
                return
            end

            if i - 1 == _is_bubble_offset then
                if value ~= TRUE and value ~= FALSE then
                    rt.error("In ow.PlayerRecorder.update: invalid bubble state `", value, "`")
                    return
                end
            elseif not meta.is_number(value) or math.is_inf(value) then
                rt.error("In ow.PlayerRecorder.update: player state contains a non-finite or non-numeric value at field `", i, "`")
                return
            elseif i - 1 == _flow_offset and (value < 0 or value > 1) then
                rt.error("In ow.PlayerRecorder.update: invalid flow value `", value, "`")
                return
            end
        end

        for i = 1, _stride do
            self._data[#self._data + 1] = values[i]
        end

        self._flow = flow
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
function ow.PlayerRecorder:export()
    if #self._data == 0 then return false end

    local success, encoded = pcall(self.encode, self)
    if not success then
        rt.error("In ow.PlayerRecorder.export: unable to encode recording: ", encoded)
        return false
    elseif not meta.is_string(encoded) then
        rt.error("In ow.PlayerRecorder.export: encoder returned no data")
        return false
    end

    local path = rt.settings.overworld.player_recorder.path_directory
    if not bd.exists(path) then
        bd.create_directory(path)
    end

    if not bd.is_directory(path) then
        rt.error("In ow.PlayerRecorder.export: unable to create directory `", path, "`")
        return false
    end

    path = bd.join_path(path, self._stage:get_id())
    local write_success, write_result = pcall(bd.write_file, path, encoded)
    if not write_success or write_result == false then
        rt.error("In ow.PlayerRecorder.export: unable to write recording to `", path, "`")
        return false
    end

    rt.log("In ow.PlayerRecorder.export: wrote recording to `", path, "`")
    return true
end

--- @brief
function ow.PlayerRecorder:import()
    local path = bd.join_path(
        rt.settings.overworld.player_recorder.path_directory,
        self._stage:get_id()
    )

    if not bd.exists(path) then
        rt.error("In ow.PlayerRecorder.import: recording at `", path, "` does not exist")
        return false
    end

    if not bd.is_file(path) then
        rt.error("In ow.PlayerRecorder.import: recording at `", path, "` is not a file")
        return false
    end

    local read_success, encoded = pcall(bd.read_file, path)
    if not read_success or not meta.is_string(encoded) then
        rt.error("In ow.PlayerRecorder.import: unable to read recording at `", path, "`")
        return false
    end

    local decode_success, imported, duration = pcall(self.decode, self, encoded)
    if not decode_success or imported == nil then
        rt.error("In ow.PlayerRecorder.import: failed to import recording at `", path, "`")
        return false
    end

    self._state = ow.PlayerRecorderState.INACTIVE
    self:_clear()
    self._data = imported
    self._flow = _at(imported, 1, _flow_offset) or TRUE
    self._path_duration = duration
    self._path_elapsed = 0
    self._queue_trail_reset = nil
    self._is_visible = true
    self._body:relax()
    self._trail:clear()
    return true
end

do
    local FLOAT64 = rt.ByteDataFormat.FLOAT64

    local _magic = "OWGHOST1"
    local _format_version = 2
    local _fixed_string_size = 64
    local _header_numeric_count = 7
    local _header_numeric_size = _header_numeric_count * rt.ByteData.format_to_n_bytes(FLOAT64)
    local _node_size = _stride * rt.ByteData.format_to_n_bytes(FLOAT64)
    local _header_size = #_magic + _header_numeric_size + 3 * _fixed_string_size
    local _max_n_nodes = 1000000

    local _fixed_string = function(value)
        if not meta.is_string(value) or #value > _fixed_string_size then
            return nil
        end

        return value .. string.rep("\0", _fixed_string_size - #value)
    end

    local _read_fixed_string = function(value)
        local nul = string.find(value, "\0", 1, true)
        if nul ~= nil then
            return string.sub(value, 1, nul - 1)
        end
        return value
    end

    local _hex_to_bytes = function(value)
        if not meta.is_string(value) or #value % 2 ~= 0 then return nil end

        local bytes = {}
        for i = 1, #value, 2 do
            local byte = tonumber(string.sub(value, i, i + 1), 16)
            if not meta.is_number(byte) then return nil end
            bytes[#bytes + 1] = string.char(byte)
        end
        return table.concat(bytes)
    end

    local _xor_string = function(value, mask)
        local bytes = {}
        for i = 1, #value do
            local byte = string.byte(value, i)
            local current_mask = mask
            local result = 0
            local bit_value = 1
            for _ = 1, 8 do
                if byte % 2 ~= current_mask % 2 then
                    result = result + bit_value
                end
                byte = math.floor(byte / 2)
                current_mask = math.floor(current_mask / 2)
                bit_value = bit_value * 2
            end
            bytes[i] = string.char(result)
        end
        return table.concat(bytes)
    end

    local _hmac_sha256 = function(secret, message)
        if not meta.is_string(secret) or secret == "" then
            rt.error("In ow.PlayerRecorder: missing player recorder signature setting")
            return nil
        end

        local key = secret
        if #key > 64 then
            key = _hex_to_bytes(string.sha256(key))
            if key == nil then return nil end
        end
        key = key .. string.rep("\0", 64 - #key)

        local inner_hash = string.sha256(_xor_string(key, 0x36) .. message)
        local inner_bytes = _hex_to_bytes(inner_hash)
        if inner_bytes == nil then return nil end

        return string.sha256(_xor_string(key, 0x5c) .. inner_bytes)
    end

    local _encode_float64 = function(values)
        return rt.ByteData(FLOAT64, values):get_native():getString()
    end

    local _decode_float64 = function(value)
        return rt.ByteData(FLOAT64, love.data.newByteData(value))
    end

    --- @brief
    function ow.PlayerRecorder:encode()
        if #self._data % _stride ~= 0 then
            rt.error("In ow.PlayerRecorder.encode: recording contains an incomplete node")
            return nil
        end

        local n_nodes = #self._data / _stride
        if n_nodes == 0 then
            rt.error("In ow.PlayerRecorder.encode: recording contains no nodes")
            return nil
        end
        if n_nodes > _max_n_nodes then
            rt.error("In ow.PlayerRecorder.encode: recording exceeds the maximum node count")
            return nil
        end

        local normalized_data = {}
        local previous_elapsed = -math.huge
        for i = 1, #self._data do
            local value = self._data[i]
            local property_offset = (i - 1) % _stride
            local node_index = math.floor((i - 1) / _stride) + 1

            if property_offset == _is_bubble_offset then
                if value == TRUE or value == true then
                    value = TRUE
                elseif value == FALSE or value == false then
                    value = FALSE
                else
                    rt.error("In ow.PlayerRecorder.encode: invalid bubble state in node `", node_index, "`")
                    return nil
                end
            elseif not meta.is_number(value) or math.is_inf(value) then
                rt.error("In ow.PlayerRecorder.encode: invalid numeric value in node `", node_index, "`, field `", property_offset, "`")
                return nil
            elseif property_offset == _flow_offset and (value < 0 or value > 1) then
                rt.error("In ow.PlayerRecorder.encode: invalid flow value in node `", node_index, "`")
                return nil
            end

            if property_offset == _elapsed_offset then
                if value < 0 or value < previous_elapsed then
                    rt.error("In ow.PlayerRecorder.encode: node timestamps are not monotonic")
                    return nil
                end
                previous_elapsed = value
            end

            normalized_data[i] = value
        end

        local duration = self._path_duration or 0
        if self._state == ow.PlayerRecorderState.RECORDING then
            duration = self._path_elapsed
        end
        if not meta.is_number(duration) or math.is_inf(duration) or duration < 0 then
            rt.error("In ow.PlayerRecorder.encode: invalid recording duration")
            return nil
        end
        duration = math.max(duration, previous_elapsed)

        local stage = self._stage
        local level_id = string.sha256(stage:get_id())
        local level_hash = stage:get_config_hash()
        local level_id_bytes = _fixed_string(level_id)
        local level_hash_bytes = _fixed_string(level_hash)
        if level_id_bytes == nil or level_hash_bytes == nil then
            rt.error("In ow.PlayerRecorder.encode: level hashes must fit in `", _fixed_string_size, "` bytes")
            return nil
        end

        local major, minor = rt.get_version()
        if not meta.is_integer(major) or not meta.is_integer(minor) or major < 0 or minor < 0 then
            rt.error("In ow.PlayerRecorder.encode: invalid game version")
            return nil
        end

        local timestep = rt.SceneManager:get_timestep()
        local fps = 60
        if meta.is_number(timestep) and not math.is_inf(timestep) and timestep > 0 then
            fps = math.max(1, math.floor(1 / timestep))
        end

        local header_bytes = _encode_float64({
            _format_version,
            major,
            minor,
            duration,
            fps,
            os.time(),
            n_nodes
        })
        local node_bytes = _encode_float64(normalized_data)
        local signed_content = _magic .. header_bytes .. level_id_bytes .. level_hash_bytes .. node_bytes
        local signature = _hmac_sha256(rt.settings.overworld.player_recorder.signature, signed_content)
        local signature_bytes = _fixed_string(signature)
        if signature_bytes == nil then
            rt.error("In ow.PlayerRecorder.encode: unable to generate recording signature")
            return nil
        end

        return _magic .. header_bytes .. level_id_bytes .. level_hash_bytes .. signature_bytes .. node_bytes
    end

    --- @brief
    function ow.PlayerRecorder:decode(encoded)
        if not meta.is_string(encoded) then
            rt.error("In ow.PlayerRecorder.decode: expected encoded data as a string")
            return nil, 0
        end

        if #encoded < _header_size or string.sub(encoded, 1, #_magic) ~= _magic then
            rt.error("In ow.PlayerRecorder.decode: encoded recording has an invalid or incomplete header")
            return nil, 0
        end

        local cursor = #_magic + 1
        local header_bytes = string.sub(encoded, cursor, cursor + _header_numeric_size - 1)
        cursor = cursor + _header_numeric_size

        local level_id_bytes = string.sub(encoded, cursor, cursor + _fixed_string_size - 1)
        cursor = cursor + _fixed_string_size
        local level_hash_bytes = string.sub(encoded, cursor, cursor + _fixed_string_size - 1)
        cursor = cursor + _fixed_string_size
        local signature_bytes = string.sub(encoded, cursor, cursor + _fixed_string_size - 1)
        cursor = cursor + _fixed_string_size

        local header = _decode_float64(header_bytes)
        local header_values = {}
        for i = 1, _header_numeric_count do
            local value = header:get(i)
            if not meta.is_number(value) or math.is_inf(value) then
                rt.error("In ow.PlayerRecorder.decode: header contains a non-finite value")
                return nil, 0
            end
            header_values[i] = value
        end

        local format_version = header_values[1]
        local encoded_major = header_values[2]
        local encoded_minor = header_values[3]
        local duration = header_values[4]
        local fps = header_values[5]
        local timestamp = header_values[6]
        local n_nodes = header_values[7]

        if format_version ~= _format_version then
            rt.error("In ow.PlayerRecorder.decode: unsupported recording format version `", format_version, "`")
            return nil, 0
        end

        if not meta.is_integer(encoded_major) or encoded_major < 0
            or not meta.is_integer(encoded_minor) or encoded_minor < 0
        then
            rt.error("In ow.PlayerRecorder.decode: invalid game version in header")
            return nil, 0
        end

        if duration < 0 then
            rt.error("In ow.PlayerRecorder.decode: recording has an invalid duration")
            return nil, 0
        end

        if not meta.is_integer(fps) or fps <= 0 then
            rt.error("In ow.PlayerRecorder.decode: recording has an invalid FPS value")
            return nil, 0
        end

        if not meta.is_integer(timestamp) or timestamp < 0 then
            rt.error("In ow.PlayerRecorder.decode: recording has an invalid timestamp")
            return nil, 0
        end

        if not meta.is_integer(n_nodes) or n_nodes < 0 or n_nodes > _max_n_nodes then
            rt.error("In ow.PlayerRecorder.decode: recording has an invalid node count")
            return nil, 0
        end

        local expected_size = cursor - 1 + n_nodes * _node_size
        if #encoded ~= expected_size then
            rt.error("In ow.PlayerRecorder.decode: encoded recording has an invalid size")
            return nil, 0
        end

        local node_bytes = string.sub(encoded, cursor)
        local level_id = _read_fixed_string(level_id_bytes)
        local level_hash = _read_fixed_string(level_hash_bytes)
        local encoded_signature = _read_fixed_string(signature_bytes)

        if #level_id ~= 64 or #level_hash ~= 64 or #encoded_signature ~= 64 then
            rt.error("In ow.PlayerRecorder.decode: recording contains an invalid header string")
            return nil, 0
        end

        local signed_content = _magic .. header_bytes .. level_id_bytes .. level_hash_bytes .. node_bytes
        local expected_signature = _hmac_sha256(
            rt.settings.overworld.player_recorder.signature,
            signed_content
        )
        if expected_signature == nil or #expected_signature ~= #encoded_signature then
            rt.error("In ow.PlayerRecorder.decode: encoded path has an invalid signature")
            return nil, 0
        end

        local signature_difference = 0
        for i = 1, #encoded_signature do
            signature_difference = signature_difference
                + math.abs(string.byte(encoded_signature, i) - string.byte(expected_signature, i))
        end
        if signature_difference ~= 0 then
            rt.error("In ow.PlayerRecorder.decode: encoded path has an invalid signature")
            return nil, 0
        end

        local major, minor = rt.get_version()
        if encoded_major ~= major or encoded_minor ~= minor then
            rt.warning(
                "In ow.PlayerRecorder.decode: encoded path has version `", encoded_major, ".", encoded_minor,
                "`, but game is version `", major, ".", minor, "`"
            )
        end

        if string.sha256(self._stage:get_id()) ~= level_id then
            rt.error("In ow.PlayerRecorder.decode: encoded path has a different level ID")
            return nil, 0
        end

        if self._stage:get_config_hash() ~= level_hash then
            rt.critical("In ow.PlayerRecorder.decode: encoded path uses a different version of the level than is currently active")
        end

        if n_nodes == 0 then
            if duration ~= 0 then
                rt.error("In ow.PlayerRecorder.decode: empty recording has a nonzero duration")
                return nil, 0
            end
            return {}, 0
        end

        local node_data = _decode_float64(node_bytes)
        local n_values = n_nodes * _stride
        if node_data:get_n_elements() ~= n_values then
            rt.error("In ow.PlayerRecorder.decode: recording contains an invalid node payload")
            return nil, 0
        end

        local result = {}
        local previous_elapsed = -math.huge
        for i = 1, n_values do
            local value = node_data:get(i)
            local property_offset = (i - 1) % _stride

            if not meta.is_number(value) or math.is_inf(value) then
                rt.error("In ow.PlayerRecorder.decode: node contains a non-finite or non-numeric value")
                return nil, 0
            end

            if property_offset == _is_bubble_offset then
                if value ~= TRUE and value ~= FALSE then
                    rt.error("In ow.PlayerRecorder.decode: node contains an invalid bubble state")
                    return nil, 0
                end
            elseif property_offset == _elapsed_offset then
                if value < 0 or value < previous_elapsed then
                    rt.error("In ow.PlayerRecorder.decode: node timestamps are not monotonic")
                    return nil, 0
                end
                previous_elapsed = value
            elseif property_offset == _flow_offset and (value < 0 or value > 1) then
                rt.error("In ow.PlayerRecorder.decode: node contains an invalid flow value")
                return nil, 0
            end

            result[i] = value
        end

        if previous_elapsed > duration then
            rt.error("In ow.PlayerRecorder.decode: recording duration is shorter than its final node timestamp")
            return nil, 0
        end

        return result, duration
    end
end

--- @brief
function ow.PlayerRecorder:reset()
    table.clear(self._data)
    self._state = ow.PlayerRecorderState.INACTIVE
    self._path_elapsed = 0
    self._path_duration = 0
    self._queue_trail_reset = nil
    self._is_visible = true
    self:_clear()
    self._body:relax()
    self._trail:clear()
    self._flow = TRUE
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
        if history ~= nil and #history >= 2 then
            return history[#history - 1], history[#history]
        end
    end

    return self._body:get_render_position()
end

--- @brief
function ow.PlayerRecorder:get_radius()
    return rt.settings.player.radius -- core
end

--- @brief
function ow.PlayerRecorder:get_velocity()
    if self._state ~= ow.PlayerRecorderState.PLAYBACK
        or self._position_path == nil
        or self._path_duration <= 0
        or (not self._should_loop and self._path_elapsed >= self._path_duration)
    then
        return 0, 0
    end

    local t = math.clamp(self._path_elapsed / self._path_duration, 0, 1)
    local vx, vy = self._position_path:get_derivative_at(t)
    return vx / self._path_duration, vy / self._path_duration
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
function ow.PlayerRecorder:get_flow()
    return self._flow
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
