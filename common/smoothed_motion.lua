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
    ramp = ramp or math.ln(1000) -- 1s
    for i = 1, #values do
        self:_add_dimensions(values[i], values[i], speed, ramp)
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
        use_angles = false,
        periodic_lower_bound = 0,
        periodic_upper_bound = 1
    })
end

local _get = function(dimensions, property, ...)
    local n = select("#", ...)
    if n == 0 then n = #self._dimensions end

    if n == 1 then
        local first = dimensions[select(1, ...) or 1]
        if first ~= nil then return first[property] end
    elseif n == 2 then
        local first = dimensions[select(1, ...) or 1]
        if first ~= nil then
            first = first[property]
        end

        local second = dimensions[select(2, ...) or 2]
        if second ~= nil then
            second = second[property]
        end

        return first, second
    elseif n == 3 then
        local first = dimensions[select(1, ...) or 1]
        if first ~= nil then first = first[property] end

        local second = dimensions[select(2, ...) or 2]
        if second ~= nil then second = second[property] end

        local third = dimensions[select(3, ...) or 3]
        if third ~= nil then third = third[property] end

        return first, second, third
    else
        local result = {}
        for i = 1, n do
            local dimension = dimensions[select(i, ...)]
            if dimension ~= nil then
                result[i] = dimension[property]
            end
        end

        return table.unpack(result, 1, n)
    end
end

local _get = function(dimensions, property, ...)
    local n = select("#", ...)

    -- No indices: return every dimension
    if n == 0 then
        local result = {}

        for i = 1, #dimensions do
            result[i] = dimensions[i][property]
        end

        return table.unpack(result, 1, #dimensions)
    end

    -- Explicit indices: return selected dimensions
    local result = {}

    for i = 1, n do
        local dimension = dimensions[select(i, ...)]

        if dimension ~= nil then
            result[i] = dimension[property]
        end
    end

    return table.unpack(result, 1, n)
end

local _set = function(dimensions, property, value, ...)
    local n = select("#", ...)

    if n == 0 then
        for i = 1, #dimensions do
            dimensions[i][property] = value
        end

        return
    end

    for i = 1, n do
        local dimension = dimensions[select(i, ...)]

        if dimension ~= nil then
            dimension[property] = value
        end
    end
end

function rt.SmoothedMotion:set(...)
    local dimensions = self._dimensions
    for i = 1, select("#", ...) do
        local value = select(i, ...)
        meta.typecheck(value, mt.Number)

        if dimensions[i] ~= nil then
            dimensions[i].current = value
        end
    end
end

function rt.SmoothedMotion:get(...)
    return _get(self._dimensions, "current", ...)
end

function rt.SmoothedMotion:get_target(...)
    return _get(self._dimensions, "target", ...)
end

function rt.SmoothedMotion:set_target(x, ...)
    _set(self._dimensions, "target", x, ...)
end

function rt.SmoothedMotion:set_speed(attack_speed, decay_speed, ...)
    if decay_speed == nil then decay_speed = attack_speed end

    _set(self._dimensions, "attack_speed", attack_speed, ...)
    _set(self._dimensions, "decay_speed", decay_speed, ...)
end

function rt.SmoothedMotion:set_attack_speed(speed, ...)
    _set(self._dimensions, "attack_speed", speed, ...)
end

function rt.SmoothedMotion:set_decay_speed(speed, ...)
    _set(self._dimensions, "decay_speed", speed, ...)
end

function rt.SmoothedMotion:update(delta, ...)
    local dimensions = self._dimensions

    for i = 1, #dimensions do
        local dimension = dimensions[i]

        local current = dimension.current
        local target = dimension.target
        local distance

        if dimension.use_angles then
            local diff = (target - current) % math.tau
            if diff > math.pi then
                distance = diff - math.tau
            else
                distance = diff
            end
        elseif dimension.is_periodic then
            local range = dimension.periodic_upper_bound - dimension.periodic_lower_bound
            local direct_distance = target - current
            distance = direct_distance - range * math.floor((direct_distance + range * 0.5) / range)
        else
            distance = target - current
        end

        local step
        if distance > 0 then
            step = dimension.ramp * distance * dimension.attack_speed * delta
        else
            step = dimension.ramp * distance * dimension.decay_speed * delta
        end

        current = current + step

        if dimension.use_angles then
            local diff = (target - current) % math.tau
            local final_distance = diff

            if final_distance > math.pi then
                final_distance = final_distance - math.tau
            end

            if math.abs(final_distance) < math.abs(step) then
                current = current + final_distance
            end
        elseif dimension.is_periodic then
            local lower = dimension.periodic_lower_bound
            local range = dimension.periodic_upper_bound - lower

            current = lower + ((current - lower) % range)

            local final_distance = target - current
            local wrapped_final_distance = final_distance - range * math.floor((final_distance + range * 0.5) / range)

            if math.abs(wrapped_final_distance) < math.abs(step) then
                current = target
            end
        else
            if (distance > 0 and current > target) or
                (distance < 0 and current < target)
            then
                current = target
            end
        end

        dimension.current = current
    end

    if select("#", ...) == 0 then
        local first = dimensions[1]
        if first ~= nil then return first.current end
        return nil
    end

    return _get(dimensions, "current", ...)
end

function rt.SmoothedMotion:set_value(x, ...)
    _set(self._dimensions, "current", x, ...)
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
    end

    _set(self._dimensions, "is_periodic", b, ...)

    if lower ~= nil then
        _set(self._dimensions, "periodic_lower_bound", lower, ...)
    end

    if upper ~= nil then
        _set(self._dimensions, "periodic_upper_bound", upper, ...)
    end
end

function rt.SmoothedMotion:set_use_angles(b, ...)
    _set(self._dimensions, "use_angles", b, ...)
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

rt.SmoothedMotion1D = function(x, speed, ramp)
    return rt.SmoothedMotion({ x }, speed, ramp)
end

rt.SmoothedMotion2D = function(x, y, speed, ramp)
    return rt.SmoothedMotion({ x, y }, speed, ramp)
end

rt.SmoothedMotion3D = function(x, y, z, speed, ramp)
    return rt.SmoothedMotion({ x, y, z }, speed, ramp)
end

