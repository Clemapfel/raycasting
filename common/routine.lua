rt.settings.routine = {
    should_resume_automatically = true
}

--- @class rt.Routine
rt.Routine = meta.class("Routine")

require "common.routine_manager"
require "common.routine_future"

_G._coroutine = _G.coroutine

function rt.Routine:instantiate(...)
    meta.typecheck(select(1, ...), mt.Function)
    meta.typecheck(select(2, ...), mt.Nil)
    
    self._callback = select(1, ...)
    self._should_resume_automatically = rt.settings.routine.should_resume_automatically

    if DEBUG then
        self._is_synchronous = true
        self._native = nil
        self._id = nil

        -- execute callback immediately for better errors
        self._callback(self)
        return
    else
        self._is_synchronous = false
        self._native = _G._coroutine.create(self._callback)
        self._id = rt.RoutineManager:_notify_routine_added(self)
    end
end

function rt.Routine:set_should_resume_automatically(b)
    if b == nil then b = true end
    meta.typecheck(b, mt.Boolean)

    if self._is_synchronous then return self end

    self._should_resume_automatically = b
    return self
end

function rt.Routine:get_should_resume_automatically()
    return self._should_resume_automatically
end

function rt.Routine:get_id()
    return self._id
end

function rt.Routine:yield()
    meta.typecheck(self, rt.Routine)

    if self._is_synchronous then return self end

    rt.RoutineManager:yield(self)
    return self
end

function rt.Routine:resume()
    meta.typecheck(self, rt.Routine)

    if self._is_synchronous then return self end

    rt.RoutineManager:resume(self)
    return self
end

rt.Routine.start = rt.Routine.resume

function rt.Routine:restart()
    if self._is_synchronous then return self end

    self:instantiate(self._callback)
    self:resume()
    return self
end

function rt.Routine:exit()
    if self._is_synchronous then return self end

    rt.RoutineManager:yield(self)
    rt.RoutineManager:_notify_routine_removed(self)
    return self
end

function rt.Routine:get_is_done()
    if self._is_synchronous then return true end

    return _G._coroutine.status(self._native) == "dead"
end

function rt.Routine:get_native()
    return self._native
end