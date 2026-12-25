--- @class ow.FlowOverride
--- @types Rectangle
ow.FlowOverride = meta.class("FlowOverride")

local schema = meta.schema({
    value = mt.Optional(ow.Number),
    speed = mt.Optional(ow.Number)
})

--- @brief
function ow.FlowOverride:instantiate(object, stage, scene)
    self._scene = scene
    self._stage = stage
    
    object:validate_schema(schema, ow.ShapeType.NOT_A_POINT)
    local use_flow_override = object:get_has_property("value")
    if use_flow_override then
        self._flow_override_motion = rt.SmoothedMotion1D(0)
        self._flow_override_motion:set_target(object:get_number("value", true))
    end

    local use_flow_speed = object:get_has_property("speed")
    if use_flow_speed then
        self._flow_speed_motion = rt.SmoothedMotion(0, 0)
        self._flow_speed_motion:set_target(object:get_number("speed", true))
    end

    if use_flow_override == false and use_flow_speed == false then
        return
    end

    self._body = object:create_physics_body(stage:get_physics_world())
    self._body:set_is_sensor(true)
    self._body:set_collides_with(rt.settings.player.player_collision_group)

    self._was_active = self._body:test_point(self._scene:get_player():get_position())
end

--- @brief
function ow.FlowOverride:update(delta)
    if self._body ~= nil and not self._stage:get_is_body_visible(self._body) then return end

    local player = self._scene:get_player()

    local was_active = self._was_active
    local is_active = self._body:test_point(player:get_position())

    if self._flow_override_motion ~= nil then self._flow_override_motion:update(delta) end
    if self._flow_speed_motion ~= nil then self._flow_speed_motion:update(delta) end


    if was_active == true and is_active == false then
        -- player exit
        if self._flow_override_motion ~= nil then
            self._flow_override_motion:set(0)
        end

        if self._flow_speed_motion ~= nil then
            self._flow_speed_motion:set(0)
        end
    elseif was_active == false and is_active == true then
        -- player enter
        if self._flow_override_motion ~= nil then
            self._flow_override_motion:set(player:get_flow())
        end

        if self._flow_speed_motion ~= nil then
            self._flow_speed_motion:set(player:get_flow_speed())
        end
    end

    self._was_active = is_active

    if self._flow_override_motion ~= nil then
        if is_active then
            player:request_flow_override(self, self._flow_override_motion:get_value())
        else
            player:request_flow_override(self, nil)
        end
    end

    if self._flow_speed_motion ~= nil then
        if is_active then
            player:request_flow_speed(self, self._flow_speed_motion:get_value())
        else
            player:request_flow_speed(self, nil)
        end
    end
end

--- @brief
function ow.FlowOverride:reset()
    local player = self._scene:get_player()

    if self._flow_override_motion ~= nil then
        player:request_flow_override(self, nil)
        self._flow_override_motion:set(0)
    end

    if self._flow_speed_motion ~= nil then
        player:request_flow_speed(self, nil)
        self._flow_speed_motion:set(0)
    end
end
