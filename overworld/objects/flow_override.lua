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
    self._use_flow_override = object:get_has_property("value")
    if self._use_flow_override then
        self._flow_target_value = object:get_number("value", true)
    end

    self._use_flow_speed = object:get_has_property("speed")
    if self._use_flow_speed then
        self._speed_target_value = object:get_number("speed", true)
        if self._speed_target_value <= 0 then
            rt.critical("In ow.FlowOverride: object `", object:get_id(), "` has a `speed` property of 0. It will be ignored")
            self._use_flow_speed = false
        end
    end

    if self._use_flow_override == false and self._use_flow_speed == false then
        return
    end

    self._body = object:create_physics_body(stage:get_physics_world())
    self._body:set_is_sensor(true)
    self._body:set_collides_with(rt.settings.player.player_collision_group)
end

--- @brief
function ow.FlowOverride:update(delta)
    if self._body ~= nil and not self._stage:get_is_body_visible(self._body) then return end

    local player = self._scene:get_player()
    local active = self._body:test_point(player:get_position())

    if self._use_flow_override then
        if active then
            player:request_flow_override(self, self._flow_target_value)
        else
            player:request_flow_override(self, nil)
        end
    end

    if self._use_flow_speed then
        if active then
            player:request_flow_speed(self, self._speed_target_value)
        else
            player:request_flow_speed(self, nil)
        end
    end
end

--- @brief
function ow.FlowOverride:reset()
    local player = self._scene:get_player()

    if self._use_flow_override then
        player:request_flow_override(self, nil)
    end

    if self._use_flow_speed then
        player:request_flow_speed(self, nil)
    end
end
