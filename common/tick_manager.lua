rt.settings.tick_manager = {
    max_n_steps_per_update = 4 -- per instance, remaining time is dropped to avoid spiral of death
}

--- @class rt.TickManager
rt.TickManager = meta.class("TickManager")

--- @enum rt.TickPriority
--- @brief lower value ticks first
rt.TickPriority = {
    HIGHEST = -3,
    HIGHER = -2,
    HIGH = -1,
    DEFAULT = 0,
    LOW = 1,
    LOWER = 2,
    LOWEST = 3
}
rt.TickPriority = meta.enum("TickPriority", rt.TickPriority)

--- @enum rt.TickStep
--- @brief ANY: tick once per manager update, with whatever delta the manager receives
rt.TickStep = {
    ANY = 0,
    STEP_30 = 1 / 30,
    STEP_60 = 1 / 60,
    STEP_120 = 1 / 120
}
rt.TickStep = meta.enum("TickStep", rt.TickStep)

--- @enum rt.TickGroup
--- @brief bitmask, instances tick if their group intersects the active groups
rt.TickGroup = {
    NONE = 0x0,
    ALL = bit.bnot(0x0),
    DEFAULT = 1,
    GROUP_01 = bit.lshift(1, 0),
    GROUP_02 = bit.lshift(1, 1),
    GROUP_03 = bit.lshift(1, 2),
    GROUP_04 = bit.lshift(1, 3),
    GROUP_05 = bit.lshift(1, 4),
    GROUP_06 = bit.lshift(1, 5),
    GROUP_07 = bit.lshift(1, 6),
    GROUP_08 = bit.lshift(1, 7),
    GROUP_09 = bit.lshift(1, 8),
    GROUP_10 = bit.lshift(1, 9),
    GROUP_11 = bit.lshift(1, 10),
    GROUP_12 = bit.lshift(1, 11),
    GROUP_13 = bit.lshift(1, 12),
    GROUP_14 = bit.lshift(1, 13),
    GROUP_15 = bit.lshift(1, 14),
    GROUP_16 = bit.lshift(1, 15),
}
rt.TickGroup = meta.enum("TickGroup", rt.TickGroup)

local _update = "update"
local _get_priority = "get_update_priority"
local _get_timestep = "get_update_timestep"
local _get_group = "get_update_group"

rt.TickManager.Interface = meta.schema({
    [_update] = meta.Function,
    [_get_priority] = meta.Optional(meta.Function(rt.TickPriority)),
    [_get_timestep] = meta.Optional(meta.Function(rt.TickStep)),
    [_get_group] = meta.Optional(meta.Function(rt.TickGroup))
})

--- @brief call optional getter, fall back to default if missing or invalid
local function _query(instance, getter, is_valid, expected, default)
    if not meta.is_function(meta.get(instance, getter)) then
        return default
    end

    local value = meta.call(instance, getter)
    if not is_valid(value) then
        rt.error(
            "In rt.TickManager: instance `",
            meta.typeof(instance),
            ".", getter, "`: expected `", expected, "`, got `",
            meta.typeof(value),
            "`"
        )
        return default
    end

    return value
end

--- @brief
function rt.TickManager:instantiate()
    meta.install(self, {
        _registry = {},              -- Table<Instance, Entry>, source of truth for what is registered
        _order = {},                 -- Array<Entry>, flat, sorted by priority then registration order, only read by update
        _order_needs_rebuild = false,           -- registry changed, _order needs to be rebuilt
        _registration_i = 0
    })
end

--- @brief
function rt.TickManager:register(instance)
    rt.TickManager.Interface:validate(instance)

    if self._registry[instance] ~= nil then
        rt.critical("In rt.TickManager.register: instance `", meta.typeof(instance), "` is already registered")
        return
    end

    local priority = _query(instance, _get_priority,
        function(x) return meta.is_enum_value(x, rt.TickPriority) end,
        "rt.TickPriority", rt.TickPriority.DEFAULT
    )

    local step = _query(instance, _get_timestep,
        function(x) return meta.is_enum_value(x, rt.TickStep) end,
        "rt.TickStep", rt.TickStep.ANY
    )

    local group = _query(instance, _get_group,
        function(x) return meta.is_enum_value(x, rt.TickGroup) end,
        "rt.TickGroup", rt.TickGroup.ALL
    )

    self._registration_i = self._registration_i + 1

    local entry = {
        instance = instance,
        priority = priority,
        step = step,
        group = group,
        order = self._registration_i,

        accumulator = 0,
        n_ticks = 0,
        is_removed = false,

        -- interpolation state, see interpolate_position
        x = nil,
        y = nil,
        previous_x = nil,
        previous_y = nil,
        sampled_n_ticks = 0
    }

    self._registry[instance] = entry
    self._is_dirty = true
end

--- @brief
function rt.TickManager:unregister(instance)
    local entry = self._registry[instance]
    if entry == nil then return end

    -- flag stays set so a removal from within update stops the entry for the rest of the loop
    entry.is_removed = true
    self._registry[instance] = nil
    self._is_dirty = true
end

--- @brief
function rt.TickManager:_rebuild()
    local order = {}
    for _, entry in pairs(self._registry) do
        table.insert(order, entry)
    end

    -- table.sort is not stable, tie break on registration order
    table.sort(order, function(a, b)
        if a.priority ~= b.priority then
            return a.priority < b.priority
        else
            return a.order < b.order
        end
    end)

    self._order = order
    self._is_dirty = false
end

--- @brief
--- @param delta Number time since last update
--- @param groups Number? bitmask, only instances in these groups tick. Time does not accumulate for skipped instances
function rt.TickManager:update(delta, groups)
    if groups == nil then groups = rt.TickGroup.ALL end
    if self._is_dirty then self:_rebuild() end

    local max_n_steps = rt.settings.tick_manager.max_n_steps_per_update

    -- instances registered during this update are not in _order yet, they first tick on the next
    local order = self._order
    for i = 1, #order do
        local entry = order[i]
        if not entry.is_removed and bit.band(entry.group, groups) ~= 0 then
            local instance = entry.instance
            if entry.step == rt.TickStep.ANY then
                instance:update(delta)
                entry.n_ticks = entry.n_ticks + 1
            else
                entry.accumulator = entry.accumulator + delta

                local n_steps = 0
                while entry.accumulator >= entry.step and not entry.is_removed do
                    instance:update(entry.step)
                    entry.accumulator = entry.accumulator - entry.step
                    entry.n_ticks = entry.n_ticks + 1

                    n_steps = n_steps + 1
                    if n_steps >= max_n_steps then
                        entry.accumulator = 0
                        break
                    end
                end
            end
        end
    end
end

--- @brief get position to draw an instance at, blended between its last two ticks.
---        Call once per frame from draw, with the instance's current simulation position
--- @return Number, Number
function rt.TickManager:interpolate_position(instance, x, y)
    local entry = self._registry[instance]
    if entry == nil or entry.step == rt.TickStep.ANY then
        return x, y
    end

    if entry.x == nil then
        -- first query, nothing to interpolate from
        entry.previous_x, entry.previous_y = x, y
        entry.sampled_n_ticks = entry.n_ticks
    elseif entry.sampled_n_ticks ~= entry.n_ticks then
        -- ticked since last query, last known position becomes the previous one
        entry.previous_x, entry.previous_y = entry.x, entry.y
        entry.sampled_n_ticks = entry.n_ticks
    end

    entry.x, entry.y = x, y

    local t = entry.accumulator / entry.step -- in [0, 1)
    return
        entry.previous_x + (x - entry.previous_x) * t,
        entry.previous_y + (y - entry.previous_y) * t
end