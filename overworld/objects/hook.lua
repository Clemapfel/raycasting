require "common.smoothed_motion"
require "overworld.movable_object"

rt.settings.overworld.hook = {
    radius_factor = 1.9,
    hook_animation_duration = 3,
    hook_sound_id = "hook",
    outline_width = 2,
    cooldown = 20 / 60,
    contraction_factor = 0.5
}

--- @class ow.Hook
--- @types Point
ow.Hook = meta.class("OverworldHook", ow.MovableObject)

local schema = meta.schema({
    hue = meta.Union(mt.Nil, ow.Number) -- "player" hue not supported
})

local _shader = rt.Shader("overworld/objects/hook.glsl")

-- global hue queue such that two elements don't have the same hue
local _hue_steps, _n_hue_steps = {}, 8
do
    for i = 0, _n_hue_steps - 1 do
        table.insert(_hue_steps, i / _n_hue_steps)
    end
    rt.random.shuffle(_hue_steps)
end

--- @brief
function ow.Hook:instantiate(object, stage, scene)
    object:validate_schema(schema, ow.ShapeType.CIRCLE, ow.ShapeType.POINT)

    self._cooldown_elapsed = math.huge

    self._scene = scene
    self._stage = stage

    if stage.hook_current_hue_step == nil then
        stage.hook_current_hue_step = 1
    end

    local x, y = object:get_centroid()
    if object:get_type() == ow.ObjectType.ELLIPSE then
        self._radius = math.max(object.x_radius, object.y_radius)
    else
        self._radius = rt.settings.player.radius * rt.settings.overworld.hook.radius_factor
    end

    self._motion = rt.SmoothedMotion1D(1, 1 / rt.settings.overworld.hook.hook_animation_duration)
    self._impulse = rt.ImpulseSubscriber()

    self._world = stage:get_physics_world()
    self._body = b2.Body(
        self._world,
        object:get_physics_body_type(),
        object.x, object.y,
        b2.Circle(0, 0, self._radius + 0.5 * rt.settings.player.radius)
    )

    self._body:add_tag(b2.Tag.POINT_LIGHT_SOURCE)
    self._body:set_user_data(self)

    if object:get_has_property("hue") then
        self._hue = object:get_number("hue", true)
    else
        self._hue = stage.hook_current_hue_step
        stage.hook_current_hue_step = (stage.hook_current_hue_step % _n_hue_steps) + 1
    end

    self._original_hue = self._hue
    self._color = rt.RGBA(rt.lcha_to_rgba(0.8, 1, self._hue, 1))

    self._stage:signal_connect(self, "respawn", function(_)
        -- revert hue changes from hooking player
        self._hue = self._original_hue
        self._color = rt.RGBA(rt.lcha_to_rgba(0.8, 1, self._hue, 1))
    end)

    -- collision
    self._is_hooked = false
    self._is_blocked = false -- prevent rehook until player left sensor
    self._jump_callback_id = nil

    self._body:set_is_sensor(true)
    self._body:set_collides_with(rt.settings.player.player_collision_group)
    self._body:add_tag(b2.Tag.SLIPPERY)

    self._body:signal_connect(self, "collision_start", function(_)
        self:_hook()
    end)

    self._body:signal_connect(self, "collision_end", function(_)
        if self._is_blocked == true then
            self._motion:set_target(1)
        end
        self._is_blocked = false
    end)

    self._input = rt.InputSubscriber()
    self._input:signal_connect(self, "pressed", function(_, which)
        if self._is_hooked == false then return end

        local player = self._scene:get_player()
        if player:get_is_bubble() == true then
            -- when bubble, any direction unhooks
            if which == rt.InputAction.UP or which == rt.InputAction.RIGHT or which == rt.InputAction.DOWN or which == rt.InputAction.LEFT then
                self:_unhook()
            end
        elseif player:get_is_bubble() == false then
            -- when not bubble, down unhooks, or jump unhooks (connect in _hook)
            if which == rt.InputAction.DOWN then
                self:_unhook()
            end
        end
    end)

    local r = self._radius
    self._outline = {}

    local n_vertices = rt.Mesh.radius_to_n_vertices(self._radius)
    for i = 1, n_vertices do
        local angle = (i - 1) / n_vertices * math.tau
        table.insert(self._outline, math.cos(angle) * r * 0.95)
        table.insert(self._outline, math.sin(angle) * r * 0.95)
    end

    self._outline = rt.Polyline(self._outline):close()
end

--- @brief
function ow.Hook:update(delta)
    self._cooldown_elapsed = self._cooldown_elapsed + delta

    if not self._is_hooked and not self._stage:get_is_body_visible(self._body) then return end
    self._motion:update(delta)
end

--- @brief
function ow.Hook:_hook()
    if self._is_hooked == true
        or self._is_blocked
        or self._cooldown_elapsed < rt.settings.overworld.hook.cooldown
    then
        return
    end

    local player = self._scene:get_player()
    self._hue = player:get_hue()

    local x, y = self._body:get_position()

    if player:get_is_bubble() and (
        self._input:get_is_down(rt.InputAction.UP) or
        self._input:get_is_down(rt.InputAction.RIGHT) or
        self._input:get_is_down(rt.InputAction.DOWN) or
        self._input:get_is_down(rt.InputAction.LEFT)
    ) then
        -- if bubble and direction is held, only teleport
        local bubble, non_bubble = player:get_physics_body(true), player:get_physics_body(false)
        bubble:set_position(x, y)
        non_bubble:set_position(x, y)
        self._is_blocked = true
    elseif player:get_is_bubble() == false and self._input:get_is_down(rt.InputAction.DOWN) then
        -- if holding down, teleport but keep momentum
        local before_vx, before_vy = player:get_velocity()
        local bubble, non_bubble = player:get_physics_body(true), player:get_physics_body(false)
        bubble:set_position(x, y)
        non_bubble:set_position(x, y)
        player:set_velocity(before_vx, before_vy)
        self._is_blocked = true
    elseif player:get_is_bubble() == false and self._input:get_is_down(rt.InputAction.JUMP) then
        -- if holding jump, jump again
        local bubble, non_bubble = player:get_physics_body(true), player:get_physics_body(false)
        bubble:set_position(x, y)
        non_bubble:set_position(x, y)
        player:request_is_jump_allowed_override(self, true)
        player:jump()
        player:request_is_jump_allowed_override(self, nil)
        self._is_blocked = true
    else
        -- hook properly
        self._world:signal_connect(self, "step", function(_) -- delay to after box2d update because world is locked
            local bubble, non_bubble = player:get_physics_body(true), player:get_physics_body(false)
            bubble:set_position(x, y)
            non_bubble:set_position(x, y)

            self._bubble_hook = love.physics.newDistanceJoint(
                self._body:get_native(),
                bubble:get_native(),
                x, y,
                x, y
            )

            self._non_bubble_hook = love.physics.newDistanceJoint(
                self._body:get_native(),
                non_bubble:get_native(),
                x, y,
                x, y
            )

            if player:get_is_bubble() == false then
                player:request_is_jump_allowed_override(self, true)
                self._jump_callback_id = player:signal_connect("jump", function()
                    self:_unhook()
                    self._jump_callback_id = nil
                    return meta.DISCONNECT_SIGNAL
                end)
            else
                -- handle swapping between bubble and non bubble
                local bubble_jump_callback_id = nil
                self._bubble_callback_id = player:signal_connect("bubble", function(_, is_bubble)
                    if is_bubble == false then
                        player:request_is_jump_allowed_override(self, true)
                        if bubble_jump_callback_id == nil then
                            player:signal_connect(self, "jump", function()
                                self:_unhook()
                                bubble_jump_callback_id = nil
                                return meta.DISCONNECT_SIGNAL
                            end)
                        end
                    else
                        player:request_is_jump_allowed_override(self, nil)
                        if bubble_jump_callback_id ~= nil then
                            player:signal_try_disconnect("jump", bubble_jump_callback_id)
                        end
                    end
                end)
            end

            self._is_hooked = true
            player:request_is_contracted(self, true)
            player:pulse(self._color)
            return meta.DISCONNECT_SIGNAL
        end)
    end

    self._color = rt.RGBA(rt.lcha_to_rgba(0.8, 1, self._hue, 1))
    self._motion:set_target(0)
    self._motion:set(0)
end

--- @brief
function ow.Hook:_unhook()
    if self._is_hooked == false then return end

    -- delay to after box2d collision step
    self._world:signal_connect(self, "step", function(_)
        if self._bubble_hook ~= nil then
            if not self._bubble_hook:isDestroyed() then
                self._bubble_hook:destroy()
            end
            self._bubble_hook = nil
        end

        if self._non_bubble_hook ~= nil then
            if not self._non_bubble_hook:isDestroyed() then
                self._non_bubble_hook:destroy()
            end
            self._non_bubble_hook = nil
        end

        self._is_hooked = false
        self._is_blocked = true

        local player = self._scene:get_player()

        if self._jump_callback_id ~= nil then
            player:signal_try_disconnect("jump", self._jump_callback_id)
            self._jump_callback_id = nil
        end

        if self._bubble_callback_id ~= nil then
            self._scene:get_player():signal_try_disconnect("bubble", self._bubble_callback_id)
            self._bubble_callback_id = nil
        end

        player:request_is_jump_allowed_override(self, nil)
        player:request_is_contracted(self, nil)

        return meta.DISCONNECT_SIGNAL
    end)

    self._motion:set_target(0)
    self._motion:set(0)
end

--- @brief
function ow.Hook:draw()
    if not self._stage:get_is_body_visible(self._body) then return end

    love.graphics.push()
    love.graphics.translate(self._body:get_position())

    local value = self._motion:get()
    local radius = self._radius
    local brightness_scale = math.mix(1, rt.settings.impulse_manager.max_brightness_factor, self._impulse:get_pulse())

    _shader:bind()
    _shader:send("elapsed", rt.SceneManager:get_elapsed() + ((meta.hash(self) % 16) / 16))
    _shader:send("fraction", rt.InterpolationFunctions.SIGMOID(1 - value))
    _shader:send("player_color", { self._color:unpack() })
    _shader:send("hue", self._hue)
    _shader:send("brightness_scale", brightness_scale)
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.rectangle("fill", -radius, -radius, 2 * radius, 2 * radius)
    _shader:unbind()

    love.graphics.setLineStyle("smooth")
    love.graphics.setLineJoin("bevel")

    rt.Palette.BLACK:bind()
    love.graphics.setLineWidth(brightness_scale * rt.settings.overworld.hook.outline_width + 2)
    self._outline:draw()

    local r, g, b, a = self._color:unpack()
    love.graphics.setColor(
        r * brightness_scale,
        g * brightness_scale,
        b * brightness_scale,
        a
    )
    love.graphics.setLineWidth(brightness_scale * rt.settings.overworld.hook.outline_width)
    self._outline:draw()

    love.graphics.pop()
end

--- @brief
function ow.Hook:draw_bloom()
    love.graphics.push()
    love.graphics.translate(self._body:get_position())

    self._color:bind()
    love.graphics.setLineWidth(rt.settings.overworld.hook.outline_width * 1.5)
    self._outline:draw()
    love.graphics.pop()
end

--- @brief
function ow.Hook:reset()
    self:_unhook()
end

--- @brief
function ow.Hook:collect_point_lights(callback)
    local x, y = self._body:get_position()
    callback(
        x, y,
        self._radius,
        self._color:unpack()
    )
end

--- @brief
function ow.Hook:get_contour()
    return self._outline
end

--- @brief
function ow.Hook:get_contour_offset()
    return self._body:get_position()
end

--- @brief
function ow.Hook:get_contour_type()
    return self._body:get_type()
end