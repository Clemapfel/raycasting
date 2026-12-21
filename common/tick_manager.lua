require "common.stable_sort"

rt.settings.tick_manager = {
    max_n_steps_per_frame = 4
}

--- @class rt.TickManager
rt.TickManager = meta.class("TickManager")

--- @enum rt.TickPriority
rt.TickPriority = {
    HIGHEST = 1,
    HIGHER = 2,
    HIGH = 3,
    DEFAULT = 4,
    LOW = 5,
    LOWER = 6,
    LOWEST = 7
}
rt.TickPriority = meta.enum("TickPriority", rt.TickPriority)

--- @enum rt.TickStep
rt.TickStep = {
    ANY = 1,
    STEP_30 = 2,
    STEP_60 = 3,
    STEP_120 = 4,
    STEP_240 = 5
}
rt.TickStep = meta.enum("TickStep", rt.TickStep)

local update = "update"
local get_priority = "get_update_priority"
local get_timestep = "get_update_timestep"

rt.TickManager.Interface = meta.schema({
    [update] = meta.Function,
    [get_priority] = meta.Optional(meta.Function(rt.TickPriority)),
    [get_timestep] = meta.Optional(meta.Function(rt.TickStep))
})

local _last_step = "__tick_manager_last_step"
local _last_priority = "__tick_manager_last_priority"
local _is_registered = "__tick_manager_is_registered"
local _all_properties = {
    _last_step,
    _last_priority,
    _is_registered
}

--- @brief
function rt.TickManager:instantiate()
    self._tick_step_to_entry = {}
    self._tick_to_needs_update = {}

    for tick_step in values(meta.instance(rt.TickStep)) do
        self._tick_step_to_entry[tick_step] = {
            instances = {},
            elapsed = 0
        }

        self._tick_to_needs_update[tick_step] = false
    end

    self._pending_operations = {}
    self._update_depth = 0
end

local function _unregister_now(self, instance)
    if not meta.get(instance, _is_registered) then
        return
    end

    local tick_step = meta.get(instance, _last_step)
    local entry = self._tick_step_to_entry[tick_step]

    for i = #entry.instances, 1, -1 do
        if entry.instances[i] == instance then
            table.remove(entry.instances, i)
        end
    end

    for _, property in ipairs(_all_properties) do
        meta.set(instance, property, nil)
    end

    self._tick_to_needs_update[tick_step] = true
end

local function _register_now(self, instance, tick_priority, tick_step)
    _unregister_now(self, instance)

    local entry = self._tick_step_to_entry[tick_step]
    table.insert(entry.instances, instance)

    -- inject per-instance properties
    meta.set(instance, _last_step, tick_step)
    meta.set(instance, _last_priority, tick_priority)
    meta.set(instance, _is_registered, true)

    self._tick_to_needs_update[tick_step] = true
end

function rt.TickManager:register(instance)
    rt.TickManager.Interface:validate(instance)

    local tick_priority = rt.TickPriority.DEFAULT
    local tick_step = rt.TickStep.ANY

    if meta.is_function(meta.get(instance, get_priority)) then
        tick_priority = meta.call(instance, get_priority)

        if not meta.isa(tick_priority, rt.TickPriority) then
            rt.error(
                "In rt.TickManager: instance `",
                meta.typeof(instance), ".", get_priority,
                "`: Expected `rt.TickPriority`, got `",
                meta.typeof(tick_priority), "`"
            )

            tick_priority = rt.TickPriority.DEFAULT
        end
    end

    if meta.is_function(meta.get(instance, get_timestep)) then
        tick_step = meta.call(instance, get_timestep)

        if not meta.isa(tick_step, rt.TickStep) then
            rt.error(
                "In rt.TickManager: instance `",
                meta.typeof(instance), ".", get_timestep,
                "`: Expected `rt.TickStep`, got `",
                meta.typeof(tick_step), "`"
            )

            tick_step = rt.TickStep.ANY
        end
    end

    if self._update_depth > 0 then
        table.insert(self._pending_operations, {
            type = "register",
            instance = instance,
            tick_priority = tick_priority,
            tick_step = tick_step
        })
        return
    end

    _register_now(self, instance, tick_priority, tick_step)
end

function rt.TickManager:unregister(instance)
    if self._update_depth > 0 then
        table.insert(self._pending_operations, {
            type = "unregister",
            instance = instance
        })
        return
    end

    _unregister_now(self, instance)
end

local _order = function(a, b)
    local a_priority = meta.get(a, _last_priority) or rt.TickPriority.DEFAULT
    local b_priority = meta.get(b, _last_priority) or rt.TickPriority.DEFAULT
    return a_priority < b_priority
end

local _tick_step_to_timestep = {
    [rt.TickStep.STEP_30] = 1 / 30,
    [rt.TickStep.STEP_60] = 1 / 60,
    [rt.TickStep.STEP_120] = 1 / 120,
    [rt.TickStep.STEP_240] = 1 / 240
}

local _g_debug_traceback = debug.traceback

--- @brief
function rt.TickManager:update(delta)
    self._update_depth = self._update_depth + 1

    local success, error_maybe = xpcall(function()
        -- reorder dirty caches
        for tick_step, needs_update in pairs(self._tick_to_needs_update) do
            if needs_update then
                local entry = self._tick_step_to_entry[tick_step]
                table.stable_sort(entry.instances, function(a, b)
                    local a_priority = meta.get(a, _last_priority) or rt.TickPriority.DEFAULT
                    local b_priority = meta.get(b, _last_priority) or rt.TickPriority.DEFAULT
                    return a_priority < b_priority
                end)
                self._tick_to_needs_update[tick_step] = false
            end
        end

        -- update instances that run every frame
        local entries = self._tick_step_to_entry
        for _, instance in ipairs(entries[rt.TickStep.ANY].instances) do
            meta.call(instance, update, delta)
        end

        -- update fixed-timestep instances
        for tick_step, step in pairs(_tick_step_to_timestep) do
            local entry = entries[tick_step]
            entry.elapsed = entry.elapsed + delta

            local n_steps = 0
            local max_steps = rt.settings.tick_manager.max_n_steps_per_frame * ((1 / 60) / step)

            while entry.elapsed >= step do
                for _, instance in ipairs(entry.instances) do
                    meta.call(instance, update, step)
                end

                entry.elapsed = entry.elapsed - step
                n_steps = n_steps + 1
                if n_steps >= max_steps then
                    entry.elapsed = 0
                    break
                end
            end
        end
    end, _g_debug_traceback)

    self._update_depth = self._update_depth - 1

    -- flush pending operations
    if self._update_depth == 0 then
        local pending = self._pending_operations
        self._pending_operations = {}

        for _, operation in ipairs(pending) do
            if operation.type == "register" then
                _register_now(self, operation.instance, operation.tick_priority, operation.tick_step)
            else
                _unregister_now(self, operation.instance)
            end
        end
    end

    if not success then
        rt.error(error_maybe, 0)
    end
end

--- @brief
function rt.TickManager:interpolate_position(instance, previous_x, previous_y, x, y)
    if DEBUG then
        meta.typecheck_arg_i(previous_x, mt.Number)
        meta.typecheck_arg_i(previous_y, mt.Number)
        meta.typecheck_arg_i(x, mt.Number)
        meta.typecheck_arg_i(y, mt.Number)
    end

    local tick_step = meta.get(instance, _last_step)
    if tick_step == rt.TickStep.ANY then
        return x, y
    else
        local step = _tick_step_to_timestep[tick_step]
        local entry = self._tick_step_to_entry[tick_step]
        if entry == nil then
            rt.critical("In rt.TickManager.interpolate_position: instance `", meta.typeof(instance), "` was not registered")
            return x, y
        end

        local alpha = math.clamp(entry.elapsed / step, 0, 1)
        return
            previous_x + (x - previous_x) * alpha,
            previous_y + (y - previous_y) * alpha
    end
end

--- @brief
function rt.TickManager:clear()
    for tick_step, entry in pairs(self._tick_step_to_entry) do
        for _, instance in ipairs(entry.instances) do
            for _, property in ipairs(_all_properties) do
                meta.set(instance, property, nil)
            end
        end

        entry.instances = {}
        --entry.elapsed = 0
        self._tick_to_needs_update[tick_step] = false
    end
end