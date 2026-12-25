--- @class ow.FlowSource
--- @types Rectangle
ow.FlowSource = meta.class("FlowSource")

local schema = meta.schema({
    duration = mt.Optional(ow.Number), -- defaults to infinity
    flow_per_second = ow.Number,
})

--- @brief
function ow.FlowSource:instantiate(object, stage, scene)
    self._scene = scene
    self._stage = stage

    object:validate_schema(schema, ow.ShapeType.NOT_A_POINT)

    self._duration = object:get_number("duration") or math.huge
    self._flow_per_second = object:get_number("flow_per_second")

    self._body = object:create_physics_body(stage:get_physics_world())
    self._body:set_is_sensor(true)
    self._body:set_collides_with(rt.settings.player.player_collision_group)

    self._was_active = self._body:test_point(self._scene:get_player():get_position())
    stage:signal_connect(self, ow.Stage.SIGNAL_RESPAWN, function(stage)
        self:reset()
    end)
end

--- @brief
function ow.FlowSource:update(delta)
    if self._body ~= nil and not self._stage:get_is_body_visible(self._body) then return end

    local player = self._scene:get_player()

    local was_active = self._was_active
    local is_active = self._body:test_point(player:get_position())

    if was_active == false and is_active == true then
        player:add_flow_source(self,
            self._duration,
            self._flow_per_second
        )
    elseif was_active == true and is_active == false then
        player:remove_flow_source(self)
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
function ow.FlowSource:reset()
    self._scene:get_player():remove_flow_source(self)
    self._was_active = false
    self:update(0) -- update is_active
end
