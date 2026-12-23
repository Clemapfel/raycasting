rt.RequestHandler = meta.class("RequestHandler")

rt.RequestReduceMode = {
    AT_LEAST_ONE_TRUE = 1,
    AT_LEAST_ONE_FALSE = 2,
    ALL_TRUE = 3,
    ALL_FALSE = 4,
    SUM = 5,
    MEAN = 6,
    MAX = 7,
    MIN = 8,
    ADD = 5,
    SUBTRACT = 9,
    MULTIPLY = 10,
    DIVIDE = 11,
    CUSTOM = 12,
    OLDEST = 13,
    NEWEST = 14,
    ENUMERATE = 15
}
rt.RequestReduceMode = meta.enum("RequestReduceMode", rt.RequestReduceMode)

local _id_t = mt.Any
local _unpack = unpack or table.unpack
local _max = math.max
local _min = math.min
local _deepcopy = table.deepcopy

local _record_size = 4
local _record_id = 1
local _record_timestamp = 2
local _record_value_offset = 3
local _record_value_count = 4

local function _compact_values(self)
    local requests = self._requests
    local old_values = self._values
    local new_values = {}

    local dst = 1

    for i = 1, self._request_count do
        local base = (i - 1) * _record_size
        local count = requests[base + _record_value_count]

        if count > 0 then
            local src = requests[base + _record_value_offset]

            requests[base + _record_value_offset] = dst

            for j = 0, count - 1 do
                new_values[dst + j] = old_values[src + j]
            end

            dst = dst + count
        else
            requests[base + _record_value_offset] = 0
        end
    end

    self._values = new_values
    self._values_count = dst - 1
    self._live_value_count = dst - 1
end

local function _maybe_compact_values(self)
    local dead_count = self._values_count - self._live_value_count

    if dead_count > self._live_value_count then
        _compact_values(self)
    end
end

local function _return_values(self, offset, count)
    local values = self._values
    local result = self._return_scratch

    for i = 1, count do
        result[i] = values[offset + i - 1]
    end

    for i = count + 1, self._return_scratch_count do
        result[i] = nil
    end

    self._return_scratch_count = count

    return _unpack(result, 1, count)
end

local function _clear_result_scratch(self)
    local result = self._result_scratch

    for i = 1, self._result_scratch_count do
        result[i] = nil
    end

    self._result_scratch_count = 0

    return result
end

function rt.RequestHandler:instantiate(...)
    self._default_value = { ... }
    self._default_value_count = select("#", ...)

    self._requests = {}
    self._id_to_index = {}
    self._request_count = 0

    self._values = {}
    self._values_count = 0
    self._live_value_count = 0

    self._next_timestamp = 0

    self._result_scratch = {}
    self._result_scratch_count = 0

    self._count_scratch = {}
    self._count_scratch_count = 0

    self._return_scratch = {}
    self._return_scratch_count = 0
end

function rt.RequestHandler:request(id, ...)
    meta.typecheck(id, _id_t)

    local n = select("#", ...)
    local should_remove = true
    local value_count = 0

    -- determine whether the request should be removed and its usable value count
    for i = 1, n do
        local value = select(i, ...)

        if value ~= nil then
            should_remove = false

            if value_count == i - 1 then
                value_count = i
            end
        end
    end

    if should_remove then
        self:remove(id)
        return id
    end

    local requests = self._requests
    local id_to_index = self._id_to_index

    local index = id_to_index[id]

    if index == nil then
        self._request_count = self._request_count + 1
        index = self._request_count

        id_to_index[id] = index
    end

    local base = (index - 1) * _record_size

    local old_value_count = requests[base + _record_value_count] or 0
    self._live_value_count = self._live_value_count - old_value_count

    local value_offset = 0

    if value_count > 0 then
        value_offset = self._values_count + 1

        local values = self._values

        for i = 1, value_count do
            values[value_offset + i - 1] = select(i, ...)
        end

        self._values_count = self._values_count + value_count
        self._live_value_count = self._live_value_count + value_count
    end

    requests[base + _record_id] = id
    requests[base + _record_timestamp] = self._next_timestamp
    requests[base + _record_value_offset] = value_offset
    requests[base + _record_value_count] = value_count

    self._next_timestamp = self._next_timestamp + 1

    _maybe_compact_values(self)

    return id
end

function rt.RequestHandler:remove(id)
    meta.typecheck(id, _id_t)

    local id_to_index = self._id_to_index
    local index = id_to_index[id]

    if index == nil then
        return
    end

    local requests = self._requests
    local base = (index - 1) * _record_size

    local removed_value_count = requests[base + _record_value_count]
    self._live_value_count = self._live_value_count - removed_value_count

    local last_index = self._request_count

    if index ~= last_index then
        local last_base = (last_index - 1) * _record_size
        local moved_id = requests[last_base + _record_id]

        requests[base + _record_id] = moved_id
        requests[base + _record_timestamp] = requests[last_base + _record_timestamp]
        requests[base + _record_value_offset] = requests[last_base + _record_value_offset]
        requests[base + _record_value_count] = requests[last_base + _record_value_count]

        id_to_index[moved_id] = index
    end

    local last_base = (last_index - 1) * _record_size

    requests[last_base + _record_id] = nil
    requests[last_base + _record_timestamp] = nil
    requests[last_base + _record_value_offset] = nil
    requests[last_base + _record_value_count] = nil

    id_to_index[id] = nil
    self._request_count = last_index - 1

    _maybe_compact_values(self)
end

function rt.RequestHandler:clear()
    self._requests = {}
    self._id_to_index = {}
    self._request_count = 0

    self._values = {}
    self._values_count = 0
    self._live_value_count = 0
end

function rt.RequestHandler:get_count()
    return self._request_count
end

local _reducers = {}

_reducers[rt.RequestReduceMode.AT_LEAST_ONE_TRUE] = function(self)
    local requests = self._requests
    local values = self._values

    for i = 1, self._request_count do
        local base = (i - 1) * _record_size
        local offset = requests[base + _record_value_offset]
        local count = requests[base + _record_value_count]

        for j = 0, count - 1 do
            if values[offset + j] == true then
                return true
            end
        end
    end

    return false
end

_reducers[rt.RequestReduceMode.AT_LEAST_ONE_FALSE] = function(self)
    local requests = self._requests
    local values = self._values

    for i = 1, self._request_count do
        local base = (i - 1) * _record_size
        local offset = requests[base + _record_value_offset]
        local count = requests[base + _record_value_count]

        for j = 0, count - 1 do
            if values[offset + j] == false then
                return true
            end
        end
    end

    return false
end

_reducers[rt.RequestReduceMode.ALL_TRUE] = function(self)
    local requests = self._requests
    local values = self._values

    for i = 1, self._request_count do
        local base = (i - 1) * _record_size
        local offset = requests[base + _record_value_offset]
        local count = requests[base + _record_value_count]

        for j = 0, count - 1 do
            if values[offset + j] ~= true then
                return false
            end
        end
    end

    return true
end

_reducers[rt.RequestReduceMode.ALL_FALSE] = function(self)
    local requests = self._requests
    local values = self._values

    for i = 1, self._request_count do
        local base = (i - 1) * _record_size
        local offset = requests[base + _record_value_offset]
        local count = requests[base + _record_value_count]

        for j = 0, count - 1 do
            if values[offset + j] ~= false then
                return false
            end
        end
    end

    return true
end

_reducers[rt.RequestReduceMode.SUM] = function(self, ...)
    local requests = self._requests
    local values = self._values
    local result = _clear_result_scratch(self)

    local result_count = select("#", ...)

    for i = 1, result_count do
        result[i] = select(i, ...)
    end

    for i = 1, self._request_count do
        local base = (i - 1) * _record_size
        local offset = requests[base + _record_value_offset]
        local count = requests[base + _record_value_count]

        for j = 1, count do
            result[j] = (result[j] or 0) + values[offset + j - 1]

            if j > result_count then
                result_count = j
            end
        end
    end

    self._result_scratch_count = result_count

    return _unpack(result, 1, result_count)
end

_reducers[rt.RequestReduceMode.SUBTRACT] = function(self, ...)
    local requests = self._requests
    local values = self._values
    local result = _clear_result_scratch(self)

    local result_count = select("#", ...)

    for i = 1, result_count do
        result[i] = select(i, ...)
    end

    for i = 1, self._request_count do
        local base = (i - 1) * _record_size
        local offset = requests[base + _record_value_offset]
        local count = requests[base + _record_value_count]

        for j = 1, count do
            result[j] = (result[j] or 0) - values[offset + j - 1]

            if j > result_count then
                result_count = j
            end
        end
    end

    self._result_scratch_count = result_count

    return _unpack(result, 1, result_count)
end

_reducers[rt.RequestReduceMode.MULTIPLY] = function(self, ...)
    local requests = self._requests
    local values = self._values
    local result = _clear_result_scratch(self)

    local result_count = select("#", ...)

    for i = 1, result_count do
        result[i] = select(i, ...)
    end

    for i = 1, self._request_count do
        local base = (i - 1) * _record_size
        local offset = requests[base + _record_value_offset]
        local count = requests[base + _record_value_count]

        for j = 1, count do
            result[j] = (result[j] or 1) * values[offset + j - 1]

            if j > result_count then
                result_count = j
            end
        end
    end

    self._result_scratch_count = result_count

    return _unpack(result, 1, result_count)
end

_reducers[rt.RequestReduceMode.DIVIDE] = function(self, ...)
    local requests = self._requests
    local values = self._values
    local result = _clear_result_scratch(self)

    local result_count = select("#", ...)

    for i = 1, result_count do
        result[i] = select(i, ...)
    end

    for i = 1, self._request_count do
        local base = (i - 1) * _record_size
        local offset = requests[base + _record_value_offset]
        local count = requests[base + _record_value_count]

        for j = 1, count do
            result[j] = (result[j] or 1) / values[offset + j - 1]

            if j > result_count then
                result_count = j
            end
        end
    end

    self._result_scratch_count = result_count

    return _unpack(result, 1, result_count)
end

_reducers[rt.RequestReduceMode.MEAN] = function(self)
    local requests = self._requests
    local values = self._values

    local sum = _clear_result_scratch(self)
    local ns = self._count_scratch

    for i = 1, self._count_scratch_count do
        ns[i] = nil
    end

    self._count_scratch_count = 0

    local result_count = 0

    for i = 1, self._request_count do
        local base = (i - 1) * _record_size
        local offset = requests[base + _record_value_offset]
        local count = requests[base + _record_value_count]

        for j = 1, count do
            local x = values[offset + j - 1]

            if ns[j] == nil then
                sum[j] = x
                ns[j] = 1
            else
                sum[j] = sum[j] + x
                ns[j] = ns[j] + 1
            end

            if j > result_count then
                result_count = j
            end
        end
    end

    for i = 1, result_count do
        sum[i] = sum[i] / ns[i]
    end

    self._result_scratch_count = result_count
    self._count_scratch_count = result_count

    return _unpack(sum, 1, result_count)
end

_reducers[rt.RequestReduceMode.MAX] = function(self)
    local requests = self._requests
    local values = self._values
    local result = _clear_result_scratch(self)

    local result_count = 0

    for i = 1, self._request_count do
        local base = (i - 1) * _record_size
        local offset = requests[base + _record_value_offset]
        local count = requests[base + _record_value_count]

        for j = 1, count do
            local x = values[offset + j - 1]
            local current = result[j]

            if current == nil then
                result[j] = x
            else
                result[j] = _max(current, x)
            end

            if j > result_count then
                result_count = j
            end
        end
    end

    self._result_scratch_count = result_count

    return _unpack(result, 1, result_count)
end

_reducers[rt.RequestReduceMode.MIN] = function(self)
    local requests = self._requests
    local values = self._values
    local result = _clear_result_scratch(self)

    local result_count = 0

    for i = 1, self._request_count do
        local base = (i - 1) * _record_size
        local offset = requests[base + _record_value_offset]
        local count = requests[base + _record_value_count]

        for j = 1, count do
            local x = values[offset + j - 1]
            local current = result[j]

            if current == nil then
                result[j] = x
            else
                result[j] = _min(current, x)
            end

            if j > result_count then
                result_count = j
            end
        end
    end

    self._result_scratch_count = result_count

    return _unpack(result, 1, result_count)
end

_reducers[rt.RequestReduceMode.NEWEST] = function(self)
    local requests = self._requests

    local selected_offset = 0
    local selected_count = 0
    local selected_timestamp = -math.huge

    for i = 1, self._request_count do
        local base = (i - 1) * _record_size
        local timestamp = requests[base + _record_timestamp]

        if timestamp >= selected_timestamp then
            selected_timestamp = timestamp
            selected_offset = requests[base + _record_value_offset]
            selected_count = requests[base + _record_value_count]
        end
    end

    return _return_values(self, selected_offset, selected_count)
end

_reducers[rt.RequestReduceMode.OLDEST] = function(self)
    local requests = self._requests

    local selected_offset = 0
    local selected_count = 0
    local selected_timestamp = math.huge

    for i = 1, self._request_count do
        local base = (i - 1) * _record_size
        local timestamp = requests[base + _record_timestamp]

        if timestamp <= selected_timestamp then
            selected_timestamp = timestamp
            selected_offset = requests[base + _record_value_offset]
            selected_count = requests[base + _record_value_count]
        end
    end

    return _return_values(self, selected_offset, selected_count)
end

_reducers[rt.RequestReduceMode.ENUMERATE] = function(self)
    local requests = self._requests
    local values = self._values
    local result = {}

    for i = 1, self._request_count do
        local base = (i - 1) * _record_size
        local offset = requests[base + _record_value_offset]
        local count = requests[base + _record_value_count]

        if count == 1 then
            result[i] = values[offset]
        else
            local tuple = {}

            for j = 1, count do
                tuple[j] = values[offset + j - 1]
            end

            result[i] = tuple
        end
    end

    return result
end

function rt.RequestHandler:reduce(mode, ...)
    if mode == nil then
        mode = self._reduce_mode
    end

    meta.typecheck(mode, rt.RequestReduceMode)

    if self._request_count == 0 then
        if mode == rt.RequestReduceMode.ENUMERATE then
            if self._default_value_count == 1 then
                return { _deepcopy(self._default_value[1]) }
            else
                return { _deepcopy(self._default_value) }
            end
        end

        return _unpack(self._default_value, 1, self._default_value_count)
    end

    return _reducers[mode](self, ...)
end