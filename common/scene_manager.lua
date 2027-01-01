require "common.scene"
require "common.input_subscriber"
require "common.game_state"
require "common.debug_information_manager"
require "common.fade"
require "common.palette"
require "common.cursor"
require "common.thread_manager"
require "common.bloom"
require "common.hdr"
require "common.screen_recorder"
require "common.music_manager"
require "common.sound_manager"
require "common.input_manager"

rt.settings.scene_manager = {
    fade_duration = 0.2,
    fps_limit = 420
}

--- @class SceneManager
rt.SceneManager = meta.class("SceneManager")

--- @brief
function rt.SceneManager:instantiate(state)
    rt.assert(state == rt.GameState, "In rt.SceneManager: argument #1: expected `rt.GameState`, got `", meta.typeof(state), "`")

    self._width, self._height = rt.GameState:get_internal_resolution()

    meta.install(self, {
        _state = state,

        _scene_type_to_scene = {},
        _scene_stack = {},
        _scene_stack_queue = {},

        _use_fixed_timestep = false,
        _last_update_timestamp = love.timer.getTime(),

        _start_time = love.timer.getTime(),
        _elapsed = 0,

        _bloom = nil, -- initialized on first use
        _hdr = nil, -- ^
        _input = rt.InputSubscriber(),

        _is_cursor_visible = false,
        _cursor = rt.Cursor(),

        _composition_overlay_visible = false,

        _frame_i = 0,
        _frame_timestamp = love.timer.getTime(),

        _update_use_fixed_timestep = true,
        _update_fixed_fps = 120,
        _update_accumulator = 0,

        _draw_use_fixed_timestep = false,
        _draw_fixed_fps = 60,
        _draw_accumulator = 0,
        _draw_interpolation_time = 0,

        _screen_recording_active = false,

        _screenshot_texture = nil,
        _screenshot_jobs = {},
        _fade_is_visible = true
    })

    self:set_use_fixed_fps(self._draw_use_fixed_timestep)

    self._fade = rt.Fade()
    self._fade:set_duration(rt.settings.scene_manager.fade_duration)
    self._lag_frame_active = true -- prevent lag frames influencing fade duration

    -- register push / pop / set_scene actions to be ran through when fade completes
    self._fade:signal_connect(self, "hidden", function()
        if #self._scene_stack_queue > 0 then
            self:_reset() -- reset light map / bloom because scene changed

            for _, entry in ipairs(self._scene_stack_queue) do
                local f = entry[1]
                local vararg = entry[2]
                if vararg ~= nil then
                    f(table.unpack(vararg))
                else
                    f()
                end
            end

            self._scene_stack_queue = {}
            self._lag_frame_active = true
        end
    end)

end

--- @brief
function rt.SceneManager:_reformat_scene(scene)
    -- resize first time or if necessary
    local current_w, current_h = scene._scene_manager_current_width, scene._scene_manager_current_height
    if current_w == nil or current_w ~= self._width or current_h == nil or current_h ~= self._height then
        scene:reformat(0, 0, self._width, self._height)
        scene._scene_manager_current_width = self._width
        scene._scene_manager_current_height = self._height
        scene:signal_emit("reformat", 0, 0, self._width, self._height)
    end
end

--- @brief
function rt.SceneManager:preallocate(scene_type)
    meta.typecheck(scene_type, meta.Type)
    local scene = self._scene_type_to_scene[scene_type]
    if scene == nil then
        scene = scene_type(rt.GameState)

        -- store stashed scene instance, one per type
        self._scene_type_to_scene[scene_type] = scene

        scene:realize()
        self:_reformat_scene(scene)
    end
end

--- @brief
function rt.SceneManager:_get_instance(scene_type)
    local instance = self._scene_type_to_scene[scene_type]
    if instance == nil then
        self:preallocate(scene_type)
        instance = self._scene_type_to_scene[scene_type] -- create by preallocate
    end

    instance:realize()
    self:_reformat_scene(instance)
    return instance
end

--- @brief
function rt.SceneManager:_exit_scene(scene)
    scene:update(0)
    scene:exit()
    scene:signal_emit("exit")
end

--- @brief
function rt.SceneManager:_enter_scene(add_to_stack, scene, scene_type, ...)
    meta.typecheck(add_to_stack, mt.Boolean)

    scene:enter(...)
    scene:signal_emit("enter")

    -- delay push to after enter, so `get_is_active` returns correct value
    if add_to_stack == true then
        table.insert(self._scene_stack, 1, {
            scene = scene,
            type = scene_type,
            vararg = { ... }
        })
    end

    scene:update(0)
end

--- @brief
function rt.SceneManager:_reset()
    for object in range(
        self:get_bloom(),
        self:get_light_map()
    ) do
        if meta.is_function(object.reset) then
            object:reset()
        end
    end

    rt.InputManager:flush() -- prevent input from this frame leaking into new scene
    rt.SoundManager:flush()
end

--- @brief
function rt.SceneManager:_queue_set_scene(scene_type, draw_fade, method_name, ...)
    rt.assert(meta.isa(scene_type, meta.Type)
        and meta.is_subtype(scene_type, rt.Scene),
        "In rt.SceneManager.", method_name, ": object `", scene_type, "` is not a meta.Type or does not inherit from rt.Scene"
    )

    table.insert(self._scene_stack_queue, { function(...)
        -- replace the top node
        local current_node = self._scene_stack[1]
        if current_node ~= nil then
            self:_exit_scene(current_node.scene)
            table.remove(self._scene_stack, 1)
        end

        local instance = self:_get_instance(scene_type)
        self:_enter_scene(true, instance, scene_type, ...)
    end, { ... }})

    self._fade_is_visible = draw_fade
    self._fade:start()
end

--- @brief
function rt.SceneManager:set_scene(scene_type, ...)
    self:_queue_set_scene(scene_type, true, "set_scene", ...)
end

--- @brief
function rt.SceneManager:set_scene_no_fade(scene_type, ...)
    self:_queue_set_scene(scene_type, false, "set_scene_no_fade", ...)
end

--- @brief
function rt.SceneManager:_queue_push_scene(scene_type, draw_fade, method_name, ...)
    rt.assert(meta.isa(scene_type, meta.Type)
        and meta.is_subtype(scene_type, rt.Scene),
        "In rt.SceneManager.", method_name, ": object `", scene_type, "` is not a meta.Type or does not inherit from rt.Scene"
    )

    table.insert(self._scene_stack_queue, { function(...)
        -- keep top node, but exit
        local current_node = self._scene_stack[1]
        if current_node ~= nil then
            self:_exit_scene(current_node.scene)
        end

        -- add new top node
        local instance = self:_get_instance(scene_type)
        self:_enter_scene(true, instance, scene_type, ...)
    end, { ... }})

    self._fade_is_visible = draw_fade
    self._fade:start()
end

--- @brief
function rt.SceneManager:push(scene_type, ...)
    self:_queue_push_scene(scene_type, true, "push", ...)
end

--- @brief
function rt.SceneManager:push_scene_no_fade(scene_type, ...)
    self:_queue_push_scene(scene_type, false, "push_scene_no_fade", ...)
end

--- @brief
function rt.SceneManager:pop()
    if #self._scene_stack == 0 then return end

    table.insert(self._scene_stack_queue, { function(...)
        local current_node = self._scene_stack[1]
        if current_node ~= nil then
            self:_exit_scene(current_node.scene)
            table.remove(self._scene_stack, 1)
        end

        local next_node = self._scene_stack[1]
        if next_node ~= nil then
            self:_enter_scene(false,
                next_node.scene,
                next_node.type,
                table.unpack(next_node.vararg)
            )
        end
    end, {}})

    self._fade_is_visible = true
    self._fade:start()
end

do
    local _last_frame_time = love.timer.getTime()

    --- @brief
    function rt.SceneManager:update(delta)
        -- check if resize is necessary
        local width, height = rt.GameState:get_internal_resolution()
        if self._width ~= width or self._height ~= height then
            self:resize()
        end

        if rt.GameState:get_pause_on_focus_lost() == true and not love.window.hasFocus() then return end

        local current_scene = self:get_current_scene()
        if current_scene ~= nil then
            current_scene:update(delta)
        end

        self._elapsed = self._elapsed + delta

        rt.RoutineManager:step()
        rt.GameState:update(delta)
        rt.InputManager:update(delta)

        do -- use stable fps to avoid lag frames skipping fade animation
            local now = love.timer.getTime()
            self._fade:update(now - _last_frame_time)
            _last_frame_time = now
        end

        local to_remove = {}
        for i, routine in ipairs(self._screenshot_jobs) do
            if routine:get_is_done() then
                table.insert(to_remove, 1, i)
            else
                routine:resume()
            end
        end

        for i, _ in ipairs(to_remove) do
            table.remove(self._screenshot_jobs, i)
        end
    end
end

--- @brief
function rt.SceneManager:draw(...)
    local use_upscaler = rt.GameState:get_is_hdr_enabled()
        or rt.GameState:get_internal_resolution_scaling() ~= rt.InternalResolutionScaling.NONE

    love.graphics.clear(true, true, true)

    if use_upscaler then
        if self._hdr == nil then
            rt.error("In rt.SceneManager.draw: trying to draw before `resize` was called at least once")
        end
        self._hdr:bind()
        love.graphics.clear(0, 0, 0, 1)
    end


    local current_scene = self:get_current_scene()
    if current_scene ~= nil then
        current_scene:draw(...)
    end

    if self._fade_is_visible then
        self._fade:draw()
    end

    if self._composition_overlay_visible then
        local width = love.graphics.getWidth()
        local height = love.graphics.getHeight()
        local m = 2 * rt.SceneManager:get_margin_unit()

        -- thirds
        love.graphics.setColor(1, 1, 1, 0.75)
        for i = 1, 2 do
            local x = width * (i / 3)
            love.graphics.line(x, 0, x, height)

            local y = height * (i / 3)
            love.graphics.line(0, y, width, y)
        end

        -- halves
        love.graphics.setColor(1, 1, 1, 0.5)
        love.graphics.line(0.5 * width, 0, 0.5 * width, height)
        love.graphics.line(0, 0.5 * height, width, 0.5 * height)

        -- margin
        love.graphics.setColor(1, 1, 1, 0.25)
        love.graphics.line(m, 0, m, height)
        love.graphics.line(width - m, 0, width - m, height)
        love.graphics.line(0, m, width, m)
        love.graphics.line(0, height - m, width, height - m)
    end

    rt.graphics._stencil_value = 1 -- reset running stencil value

    if self._lag_frame_active == true then
        love.graphics.clear(true, false, false)
    end

    if use_upscaler then
        self._hdr:unbind()
        self._hdr:draw()
    end

    if self._is_cursor_visible then
        self._cursor:draw()
    end
end

--- @brief
function rt.SceneManager:resize(_)
    meta.typecheck(_, mt.Nil)

    self._width, self._height = rt.GameState:get_internal_resolution()

    if self._bloom == nil
        or self._bloom:get_width() ~= self._width
        or self._bloom:get_height() ~= self._height
    then
        require "overworld.stage"
        self._bloom = rt.Bloom(
            self._width,
            self._height,
            rt.settings.overworld.stage.visible_area_padding
        )
    end

    if self._light_map == nil
        or self._light_map:get_width() ~= self._width
        or self._light_map:get_height() ~= self._height
    then
        require "overworld.light_map"
        self._light_map = ow.LightMap(
            self._width,
            self._height
        )
    end

    if self._hdr == nil
        or self._hdr:get_width() ~= self._width
        or self._hdr:get_height() ~= self._height
        or self._hdr:get_msaa() ~= rt.GameState:get_msaa()
    then
        if self._hdr == nil then
            self._hdr = rt.HDR(self._width, self._height)
        else
            self._hdr:reinitialize(self._width, self._height)
        end
    end

    rt.ScreenRecorder:notify_resize(self._width, self._height)

    local current_scene = self:get_current_scene()
    if current_scene ~= nil then
        self:_reformat_scene(current_scene)
    end
end

--- @brief
function rt.SceneManager:get_previous_scene()
    local entry = self._scene_stack[2]
    if entry ~= nil then
        return entry.scene
    end
end

--- @brief
function rt.SceneManager:get_current_scene()
    local node = self._scene_stack[1]
    if node == nil then return nil end
    return node.scene
end

--- @brief
function rt.SceneManager:get_frame_index()
    return self._frame_i
end

--- @brief
function rt.SceneManager:get_elapsed()
    return self._elapsed --math.fmod(love.timer.getTime() - self._start_time, 12 * 3600) -- 12h
end

--- @brief
function rt.SceneManager:set_use_fixed_fps(b, target)
    self._draw_use_fixed_timestep = b
    if target ~= nil then self._draw_fixed_fps = target end
end

--- @brief
function rt.SceneManager:get_use_fixed_fps()
    return self._draw_use_fixed_timestep
end

--- @brief
function rt.SceneManager:get_draw_fps()
    return self._draw_fixed_fps
end

--- @brief
function rt.SceneManager:get_width()
    return self._width
end

--- @brief
function rt.SceneManager:get_height()
    return self._height
end

--- @brief
function rt.SceneManager:get_size()
    return self._width, self._height
end

--- @brief
function rt.SceneManager:get_pixel_scale()
    return love.graphics.getHeight() / rt.settings.native_height
end

--- @brief
function rt.SceneManager:get_margin_unit()
    return 10  / self:get_downscaling_factor()
end

--- @brief
function rt.SceneManager:get_downscaling_factor()
    return love.graphics.getHeight() / self._height
end

--- @brief
function rt.SceneManager:get_bloom()
    if rt.GameState:get_is_bloom_enabled() then
        if self._bloom == nil then
            require "overworld.stage"
            self._bloom = rt.Bloom(
                self._width,
                self._height,
                rt.settings.overworld.stage.visible_area_padding
            )
        end
        return self._bloom
    else
        return nil
    end
end

--- @brief
function rt.SceneManager:get_light_map()
    if self._light_map == nil then
        require "overworld.light_map"
        self._light_map = ow.LightMap(
            self._width,
            self._height
        )
    end
    return self._light_map
end

--- @brief
function rt.SceneManager:get_hdr()
    if self._hdr == nil then
        self._hdr = rt.HDR(self._width, self._height)
    end
    return self._hdr
end

--- @brief
function rt.SceneManager:start_screen_recording(path, filename)
    meta.typecheck(path, mt.String, filename, mt.Optional(mt.String))

    if rt.ScreenRecorder:get_is_active() then
        rt.critical("In rt.SceneManager:start_screen_recording: cannot create screen recording at `", path, "`: a recording is already active")
        return
    end

    local w, h, mode = love.window.getMode()
    mode.vsync = 0 -- temporarily no vsync
    love.window.setMode(w, h, mode)
    self:set_use_fixed_fps(true)
    self:set_use_fixed_timestep(true)

    -- enable hdr alpha
    if self._hdr ~= nil then
        self._hdr:set_has_alpha(true)
    end

    self._screen_recording_active = true
    rt.ScreenRecorder:start(path, filename)
end

--- @brief
function rt.SceneManager:stop_screen_recording()
    self:set_use_fixed_fps(false)
    if self._hdr ~= nil then
        self._hdr:set_has_alpha(false)
    end

    rt.ScreenRecorder:stop()
end

--- @brief
function rt.SceneManager:get_is_screen_recording_active()
    return rt.ScreenRecorder:get_is_active()
end

--- @brief
function rt.SceneManager:set_is_cursor_visible(b)
    self._is_cursor_visible = b
end

--- @brief
function rt.SceneManager:get_is_cursor_visible()
    return self._is_cursor_visible
end

--- @brief
function rt.SceneManager:set_cursor_type(type)
    self._cursor:set_type(type)
end

--- @brief
function rt.SceneManager:get_cursor_type()
    return self._cursor:get_type()
end

--- @brief
function rt.SceneManager:notify_end_of_frame()
    self._frame_i = self._frame_i + 1
    self._lag_frame_active = false
end

-- TODO
--- @brief
function rt.SceneManager:set_use_fixed_timestep(b, target)

end

--- @brief
function rt.SceneManager:get_use_fixed_timestep()
    return false
end

--- @brief
function rt.SceneManager:get_timestep()
    return 1 / 60
end

--- @brief
function rt.SceneManager:get_frame_interpolation()
    return 1
end

-- TODO


--- @brief check whether scene is on scene stack
function rt.SceneManager:scene_get_is_active(scene)
    meta.typecheck(scene, rt.Scene)
    for _, entry in ipairs(self._scene_stack) do
        if entry.scene == scene then
            return true
        end
    end

    return false
end

--- @brief
function rt.SceneManager:screenshot(path, encoding_format)
    require "common.image"
    meta.typecheck(path, mt.String, encoding_format, mt.Optional(rt.ImageEncodingFormat))

    local texture = self._screenshot_texture
    if texture == nil or texture:get_width() ~= self._width or texture:get_height() ~= self._height then
        free(texture)
        texture = rt.RenderTexture(self._width, self._height, {
            format = rt.TextureFormat.RGBA8
        })
        self._screenshot_texture = texture
    end

    love.graphics.push("all")
    texture:bind()
    love.graphics.clear(0, 0, 0, 0)
    love.draw()
    texture:unbind()
    love.graphics.pop()

    local future = love.graphics.readbackTextureAsync(texture:get_native())
    table.insert(self._screenshot_jobs, rt.Routine(function(self)
        while true do
            if future:isComplete() == true then
                rt.Image(future:getImageData()):save_to_file(path, encoding_format)
                rt.log("wrote screenshot to ", path, "")
                return
            else
                self:yield()
            end
        end
    end))
end

love.quit = function()
    local temp = bd.get_temp_directory_name()
    if bd.is_directory(temp) then
        -- make sure temp is in appdata, not mounted
        pcall(bd.unmount_path, temp)

        -- try delete
        local success, error = pcall(bd.remove_directory, temp)

        local path = bd.get_temp_directory()
        if success then
            rt.log("In love.quit: succesfully deleted folder at `", path, "`")
        else
            rt.critical("In love.quit: unable to delete folder at `", path, "`: ", error)
        end
    end

    rt.ThreadManager:request_shutdown()
end


love.run = function()
    love.mouse.setVisible(false)
    love.mouse.setGrabbed(false)

    if love.load then love.load(love.arg.parseGameArguments(arg), arg) end
    arg = nil

    if love.timer then love.timer.step() end

    local _was_active = love.graphics.isActive() and love.window.hasFocus()
    local _should_draw = true

    return function()
        local state = rt.SceneManager

        -- get events
        love.event.pump()
        for name, a, b, c, d, e, f in love.event.poll() do
            if name == "quit" then
                if love.quit then love.quit() end
                return a or 0 -- for restart
            end
            love.handlers[name](a, b, c, d, e, f)
        end

        local delta = love.timer.step()
        local is_active = love.graphics.isActive() and love.window.hasFocus()

        -- ### UPDATE ###

        rt.Profiler:notify_start_frame()

        local skip_update = false
        if not (_was_active == false and is_active == true) then -- skip on windows gaining focus to prevent lag spike
            local before = love.timer.getTime()
            if love.update then love.update(delta) end

            rt.DebugInformationManager:notify_update_duration(love.timer.getTime() - before)
            rt.InputManager:notify_end_of_frame()
            _should_draw = true
        end

        -- ### SOUND ###

        rt.SoundManager:update(delta)
        rt.MusicManager:update(delta)

        _was_active = is_active

        -- ### DRAW ###

        state._draw_accumulator = state._draw_accumulator + delta

        local drawn = false
        local draw = function()
            local before = love.timer.getTime()
            if love.draw ~= nil then love.draw() end
            rt.DebugInformationManager:notify_draw_duration(love.timer.getTime() - before)
        end

        if rt.SceneManager:get_use_fixed_fps() then
            local step = 1 / state._draw_fixed_fps
            while state._draw_accumulator >= step do
                rt.ScreenRecorder:bind()
                love.graphics.clear(true, true, true)
                draw()
                drawn = true
                rt.ScreenRecorder:unbind()
                rt.ScreenRecorder:notify_end_of_frame()

                state._draw_accumulator = state._draw_accumulator - step
            end

            if drawn then
                rt.ScreenRecorder:draw() -- update main framebuffer
            end
        elseif _should_draw then
            draw()
            drawn = true
        end

        rt.ScreenRecorder:notify_end_of_frame()

        rt.DebugInformationManager:draw(state)

        if drawn then
            love.graphics.present()
            _should_draw = false

            rt.Profiler:notify_end_of_frame()
            rt.SceneManager:notify_end_of_frame()
        end

        -- safeguard when vsync is off to avoid burning 100% CPU
        love.timer.sleep(1 / rt.settings.scene_manager.fps_limit)
    end
end

rt.SceneManager = meta.as_singleton(rt.SceneManager, rt.GameState)
