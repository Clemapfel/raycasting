require "common.camera"

rt.settings.overworld.player_controlled_camera = {
    position_override_keys = {
        [rt.KeyboardKey.LEFT_CONTROL] = true,
        [rt.KeyboardKey.RIGHT_CONTROL] = true
    },

    scale_override_mouse_scroll_speed = 0.25, -- % per mousewheel dy
    scale_override_min = 1 / 8,
    scale_override_max = 8,
    position_override_max_offset = 1000
}

--- @class ow.PlayerControlledCamera
ow.PlayerControlledCamera = meta.class("PlayerControlledCamera")

--- @brief
function ow.PlayerControlledCamera:instantiate(stage)
    meta.typecheck(stage, ow.Stage)

    meta.install(self, {
        _stage = stage,
        _is_active = false,
        _input = rt.InputSubscriber(),
        _scale_motion = rt.SmoothedMotion1D(1),
        _position_motion = rt.SmoothedMotion2D(0, 0, 0.5)
    })

    local settings = rt.settings.overworld.player_controlled_camera
    local input = self._input

    local set_active = function(b)
        self._is_active = b
        rt.SceneManager:set_is_cursor_visible(b)
    end

    input:signal_connect(self, "keyboard_key_pressed", function(_, which)
        if settings.position_override_keys[which] then
            set_active(not self._is_active)
            self._position_motion:set_target(0, 0)
            self._scale_motion:set_target(1)
        end
    end)

    input:signal_connect(self, "keyboard_key_released", function(_, which)
        if settings.position_override_keys[which] then
            set_active(not self._is_active)
            self._position_motion:set_target(0, 0)
            self._scale_motion:set_target(1)
        end
    end)

    input:signal_connect(self, "mouse_wheel_moved", function(_, _, dy)
        if self._is_active then
            self._scale_motion:set_target(math.clamp(
                self._scale_motion:get_target() + dy * settings.scale_override_mouse_scroll_speed,
                settings.scale_override_min,
                settings.scale_override_max
            ))
        end
    end)

    input:signal_connect(self, "mouse_moved", function(_, x, y)
        if self._is_active then
            local cx, cy = 0.5 * love.graphics.getWidth(), 0.5 * love.graphics.getHeight()
            local offset = math.distance(x, y, cx, cy)
            offset = offset / love.graphics.getHeight()
            local dx, dy = math.normalize(math.subtract(x, y, cx, cy))
            self._position_motion:set_target(
                dx * offset * settings.position_override_max_offset,
                dy * offset * settings.position_override_max_offset
            )
        end
    end)

    input:signal_connect(self, "right_joystick_moved", function(_, x, y)
        if self._is_active == false then
            set_active(true)
            self._position_motion:set_target(0, 0)
            self._scale_motion:set_target(1)
        end

        self._position_motion:set_target(
            x * settings.position_override_max_offset,
            y * settings.position_override_max_offset
        )
    end)

    input:signal_connect(self, "left_trigger_moved", function(_, v, _)
        local next = v > 0.5
        if self._is_active ~= next then
            set_active(next)
            self._position_motion:set_target(0, 0)
            self._scale_motion:set_target(1)
        end
    end)

    input:signal_connect(self, "right_trigger_moved", function(_, v, _)
        if self._is_active then
            self._scale_motion:set_target(math.clamp(
                math.mix(1, settings.scale_override_max, v),
                settings.scale_override_min,
                settings.scale_override_max
            ))
        end
    end)
end

--- @brief
function ow.PlayerControlledCamera:update(delta, player_x, player_y)
    local camera = self._stage:get_camera()
    camera:remove_request_position(self)
    camera:remove_request_scale(self)
    camera:remove_request_allow_override(self)

    self._position_motion:update(delta)
    self._scale_motion:update(delta)

    if self._is_active then
        local cx, cy = self._position_motion:get()
        camera:request_position(self, player_x + cx, player_y + cy)
        camera:request_scale(self, self._scale_motion:get())
        camera:request_allow_override(self, true)
    end
end

--- @brief
function ow.PlayerControlledCamera:reset()
    local camera = self._stage:get_camera()
    camera:remove_request_position(self)
    camera:remove_request_scale(self)
    camera:remove_request_allow_override(self)
    rt.Scenemanager:set_is_cursor_visible(false)
    self._is_active = false
end
