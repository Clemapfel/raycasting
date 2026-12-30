require "common.camera"

rt.settings.overworld.player_controlled_camera = {
    position_override_keys = {
        [rt.KeyboardKey.LEFT_CONTROL] = true,
        [rt.KeyboardKey.RIGHT_CONTROL] = true
    },

    mouse_scroll_speed = 0.25, -- % per mousewheel dy
    zoom_in_max = 1 / 8,
    zoom_out_max = 8,
    position_override_max_offset = 500
}

--- @class ow.PlayerControlledCamera
ow.PlayerControlledCamera = meta.class("PlayerControlledCamera")

--- @brief
function ow.PlayerControlledCamera:instantiate(stage)
    meta.typecheck(stage, ow.Stage)

    meta.install(self, {
        _stage = stage,
        _input = rt.InputSubscriber(),
        _zoom_in_motion = rt.SmoothedMotion1D(0),
        _zoom_out_motion = rt.SmoothedMotion1D(0),
        _position_motion = rt.SmoothedMotion2D(0, 0, 0.5)
    })

    local settings = rt.settings.overworld.player_controlled_camera
    local input = self._input

    local set_active = function(b)
        self._is_active = b
        rt.SceneManager:set_is_cursor_visible(b)
    end

    input:signal_connect(self, "keyboard_key_pressed", function(_, which)

    end)

    input:signal_connect(self, "keyboard_key_released", function(_, which)

    end)

    input:signal_connect(self, "mouse_wheel_moved", function(_, _, dy)
        local speed = settings.mouse_scroll_speed
        local inverted = bd.get_config().is_camera_zoom_inverted

        local a_motion, b_motion
        if bd.get_config().is_camera_zoom_inverted then
            a_motion, b_motion = self._zoom_in_motion, self._zoom_out_motion
        else
            a_motion, b_motion = self._zoom_out_motion, self._zoom_in_motion
        end

        if dy > 0 then
            -- scroll up: zoom in
            a_motion:set_target(math.clamp(a_motion:get_target() + dy * speed, 0, 1))
            b_motion:set_target(0)
        elseif dy < 0 then
            -- scroll down: zoom out
            b_motion:set_target(math.clamp(self._zoom_out_motion:get_target() - dy * speed, 0, 1))
            a_motion:set_target(0)
        else
            a_motion:set_target(0)
            b_motion:set_target(0)
        end
    end)

    self._last_mouse_move = love.timer.getTime()
    input:signal_connect(self, "mouse_moved", function(_, x, y)
        self._last_mouse_move = love.timer.getTime()
    end)

    input:signal_connect(self, "right_joystick_moved", function(_, x, y)
        self._position_motion:set_target(
            x * settings.position_override_max_offset,
            y * settings.position_override_max_offset
        )
    end)

    input:signal_connect(self, "left_trigger_moved", function(_, v, _)
        if bd.get_config().is_camera_zoom_inverted then
            self._zoom_out_motion:set_target(v)
        else
            self._zoom_in_motion:set_target(v)
        end
    end)

    input:signal_connect(self, "right_trigger_moved", function(_, v, _)
        if bd.get_config().is_camera_zoom_inverted then
            self._zoom_in_motion:set_target(v)
        else
            self._zoom_out_motion:set_target(v)
        end
    end)
end

function ow.PlayerControlledCamera:update(delta)
    if true then return end
    local camera = self._stage:get_camera()
    camera:remove_request_position(self)
    camera:remove_request_scale(self)
    camera:remove_request_allow_override(self)

    local player = self._stage:get_scene():get_player()
    if player:get_is_directional_control_active() and player:get_is_grounded() then
        self._zoom_out_motion:set_target(0)
        self._zoom_in_motion:set_target(0)
        self._position_motion:set_target(0, 0)
        return
    end

    self._position_motion:update(delta)
    self._zoom_in_motion:update(delta)
    self._zoom_out_motion:update(delta)

    local px, py = player:get_position()

    local cx, cy = self._position_motion:get()
    local zoom_in = self._zoom_in_motion:get()
    local zoom_out = self._zoom_out_motion:get()

    local settings = rt.settings.overworld.player_controlled_camera
    local scale = math.exp( -- combine multiplicitavely
        math.log(settings.zoom_in_max) * zoom_in +
            math.log(settings.zoom_out_max) * zoom_out
    )

    camera:request_position(self, px + cx, py + cy)
    camera:request_scale(self, scale)
    camera:request_allow_override(self, true)

    rt.SceneManager:set_is_cursor_visible(love.timer.getTime() - self._last_mouse_move < 2)
end

--- @brief
function ow.PlayerControlledCamera:reset()
    local camera = self._stage:get_camera()
    camera:remove_request_position(self)
    camera:remove_request_scale(self)
    camera:remove_request_allow_override(self)
    rt.Scenemanager:set_is_cursor_visible(false)
    self._is_active = false

    self._zoom_in_motion:set_target(0)
    self._zoom_out_motion:set_target(0)
end

