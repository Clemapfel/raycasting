--- @class rt.SmoothedMotion
rt.SmoothedMotion = meta.class("SmoothedMotion")

function rt.SmoothedMotion:instantiate(values, speed, ramp)
    meta.typecheck(
        values, mt.Table(mt.Number),
        speed, mt.Optional(mt.Number),
        ramp, mt.Optional(mt.Number)
    )

    self._dimensions = {}
    self._elapsed = 0

    speed = speed or 1
    ramp = ramp or math.ln(1000)
    for i = 1, #values do
        self:_add_dimensions(values[i] or 0, values[i] or 0, speed, ramp)
    end
end

function rt.SmoothedMotion:_add_dimensions(current, target, speed, ramp)
    table.insert(self._dimensions, {
        attack_speed = speed,
        decay_speed = speed,
        ramp = ramp,
        current = current,
        target = target,
        is_periodic = false,
        periodic_lower_bound = 0,
        periodic_upper_bound = 1
    })
end

--- @vararg Integer indices
local _get = function(dimensions, property, ...)
    local n = select("#", ...)

    -- hard code common cases to avoid the table allocation
    if n == 1 then
        local a = dimensions[1]
        if a ~= nil then
            return a[property]
        else
            return nil
        end
    elseif n == 2 then
        local a, b = dimensions[1], dimensions[2]
        return a ~= nil and a[property], b ~= nil and b[property]
    else
        local result = {}
        if n == 0 then
            n = #dimensions
            for i = 1, n do
                local dimension = dimensions[i]
                if dimension ~= nil then
                    result[i] = dimension[property]
                end
            end
        else
            for i = 1, n do
                local index = select(i, ...) or i
                local dimension = dimensions[index]
                if dimension ~= nil then
                    result[i] = dimension[property]
                end
            end
        end

        return table.unpack(result, 1, n)
    end
end

local _set = function(dimensions, property, value, ...)
    local n = select("#", ...)

    if n == 0 then
        for i = 1, #dimensions do
            local dimension = dimensions[i]
            if dimension ~= nil then
                dimension[property] = value
            end
        end
    elseif n == 1 then
        local a = dimensions[select(1, ...)]
        if a ~= nil then a[property] = value end
    elseif n == 2 then
        local a, b = dimensions[select(1, ...)], dimensions[select(2, ...)]
        if a ~= nil then a[property] = value end
        if b ~= nil then b[property] = value end
    else
        for i = 1, n do
            local dimension = dimensions[select(i, ...)]
            if dimension ~= nil then
                dimension[property] = value
            end
        end
    end
end

function rt.SmoothedMotion:set(...)
    local dimensions = self._dimensions
    local n = select("#", ...)

    if DEBUG then
        for i = 1, n do
            meta.typecheck(select(i, ...), mt.Number)
            if math.is_nan(select(i, ...)) then
                rt.error("In rt.SmoothedMotion.set_target: argument is NaN")
                return
            end
        end
    end

    for i = 1, n do
        local dimension = dimensions[i]
        if dimension ~= nil then
            dimension.current = select(i, ...)
        end
    end
end

function rt.SmoothedMotion:get(...)
    return _get(self._dimensions, "current", ...)
end

function rt.SmoothedMotion:get_target(...)
    return _get(self._dimensions, "target", ...)
end

function rt.SmoothedMotion:set_target(...)
    local dimensions = self._dimensions
    local n = select("#", ...)

    if DEBUG then
        for i = 1, n do
            local value = select(i, ...)
            meta.typecheck(value, mt.Number)

            if math.is_nan(value) then
                rt.error("In rt.SmoothedMotion.set_target: argument is NaN")
                return
            end
        end
    end

    for i = 1, n do
        local dimension = dimensions[i]
        if dimension ~= nil then
            dimension.target = select(i, ...)
        end
    end
end

function rt.SmoothedMotion:set_speed(attack_speed, decay_speed, ...)
    meta.typecheck(attack_speed, mt.Number)
    if decay_speed == nil then decay_speed = attack_speed end
    meta.typecheck(decay_speed, mt.Number)

    _set(self._dimensions, "attack_speed", attack_speed, ...)
    _set(self._dimensions, "decay_speed", decay_speed, ...)
end

function rt.SmoothedMotion:set_attack_speed(speed, ...)
    meta.typecheck(speed, mt.Number)
    _set(self._dimensions, "attack_speed", speed, ...)
end

function rt.SmoothedMotion:set_decay_speed(speed, ...)
    meta.typecheck(speed, mt.Number)
    _set(self._dimensions, "decay_speed", speed, ...)
end

function rt.SmoothedMotion:set_lag_time(seconds, ...)
    meta.typecheck(seconds, mt.Number)

    local speed = 1 / seconds
    _set(self._dimensions, "attack_speed", speed, ...)
    _set(self._dimensions, "decay_speed", speed, ...)
end

local to = {}

--- @brief
function rt.SmoothedMotion:update(delta)
    meta.typecheck(delta, mt.Number)

    if rt.SceneManager ~= nil then
        local i = rt.SceneManager:get_frame_index()
        if self._dbg == nil then self._dbg = {} end
        if self._dbg[i] == nil then self._dbg[i] = 0 end
        self._dbg[i] = self._dbg[i] + 1

        if self._dbg[i] > 100 then dbg(debug.traceback()) end
    end

    local dimensions = self._dimensions
    local threshold = 0.001

    for i = 1, #dimensions do
        local dimension = dimensions[i]

        local current = dimension.current
        local target = dimension.target
        local distance

        if dimension.is_periodic then
            local diff = (target - current) % dimension.periodic_upper_bound
            if diff > 0.5 * dimension.periodic_upper_bound then
                distance = diff - dimension.periodic_lower_bound
            else
                distance = diff
            end
        else
            distance = target - current
        end

        local speed
        if distance > 0 then
            speed = dimension.attack_speed
        else
            speed = dimension.decay_speed
        end

        local alpha = 1 - math.exp(-dimension.ramp * speed * delta)
        local step = distance * alpha
        current = current + step

        if dimension.is_periodic then
            local lower = dimension.periodic_lower_bound
            local range = dimension.periodic_upper_bound - lower

            current = lower + ((current - lower) % range)

            local final_distance = target - current
            local wrapped_final_distance = final_distance -
                range * math.floor((final_distance + range * 0.5) / range)

            if math.abs(wrapped_final_distance) < threshold then
                current = target
            end
        else
            if math.abs(target - current) < threshold then
                current = target
            end
        end

        dimension.current = current
    end

    return _get(dimensions, "current")
end

function rt.SmoothedMotion:skip(...)
    local dimensions = self._dimensions
    local n = select("#", ...)

    if n == 0 then
        for i = 1, #dimensions do
            local dimension = dimensions[i]
            dimension.current = dimension.target
        end
    else
        for i = 1, n do
            local dimension = dimensions[select(i, ...)]
            if dimension ~= nil then
                dimension.current = dimension.target
            end
        end
    end
end

function rt.SmoothedMotion:set_is_periodic(b, lower, upper, ...)
    if b == true then
        meta.typecheck(b, mt.Boolean, lower, mt.Number, upper, mt.Number)
    else
        meta.typecheck(b, mt.Boolean)
    end

    _set(self._dimensions, "is_periodic", b, ...)

    if lower ~= nil then
        _set(self._dimensions, "periodic_lower_bound", lower, ...)
    end

    if upper ~= nil then
        _set(self._dimensions, "periodic_upper_bound", upper, ...)
    end
end

-- TODO: compat

rt.SmoothedMotion.set_value = rt.SmoothedMotion.set
rt.SmoothedMotion.get_value = rt.SmoothedMotion.get

rt.SmoothedMotion.set_position = rt.SmoothedMotion.set
rt.SmoothedMotion.get_position = rt.SmoothedMotion.get

rt.SmoothedMotion.set_target_value = rt.SmoothedMotion.set_target
rt.SmoothedMotion.get_target_value = rt.SmoothedMotion.get_target

rt.SmoothedMotion.set_target_position = rt.SmoothedMotion.set_target
rt.SmoothedMotion.get_target_position = rt.SmoothedMotion.get_target

--- @class rt.SmoothedMotion1D
rt.SmoothedMotion1D = function(x, speed, ramp)
    return rt.SmoothedMotion({ x }, speed, ramp)
end

--- @class rt.SmoothedMotion2D
rt.SmoothedMotion2D = function(x, y, speed, ramp)
    if x == nil then x = 0 end
    if y == nil then y = x end
    return rt.SmoothedMotion({ x, y }, speed, ramp)
end

--- @class rt.SmoothedMotion3D
rt.SmoothedMotion3D = function(x, y, z, speed, ramp)
    return rt.SmoothedMotion({ x, y, z }, speed, ramp)
end
