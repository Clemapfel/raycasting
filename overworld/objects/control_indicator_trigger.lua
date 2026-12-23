--- @class ow.ControlIndicatorTrigger
--- @types Polygon, Rectangle, Ellipse
--- @field type String!
--- @field should_emit_particles Boolean?
ow.ControlIndicatorTrigger = meta.class("ControlIndicatorTrigger")

local schema = meta.schema({
    type = ow.String,
    should_emit_particles = mt.Optional(ow.Boolean)
})

local _types

--- @brief
function ow.ControlIndicatorTrigger:instantiate(object, stage, scene)
    object:validate_schema(schema, ow.ShapeType.NOT_A_POINT)

    self._scene = scene
    self._stage = stage

    if _types == nil then
        require "overworld.overworld_scene"
        _types = {}
        for type in values(meta.get_enum_values(ow.ControlIndicatorType)) do
            table.insert(_types, "`" .. tostring(type) .. "`")
            table.insert(_types, ", ")
        end
        _types[#_types] = nil -- last comma
        _types = table.concat(_types, "")
    end

    self._type = string.upper(object:get_string("type", true))
    rt.assert(meta.is_enum_value(self._type, ow.ControlIndicatorType), "In ow.ControlIndicatorTrigger: property `type` of object `", object:get_id(), "` unrecognized. Should be one of ", _types)

    self._should_emit_particles = object:get_boolean("should_emit_particles", false)
    if self._should_emit_particles == nil then self._should_emit_particles = false end

    local body = object:create_physics_body(stage:get_physics_world(), b2.BodyType.STATIC)
    self._body = body

    body:set_is_sensor(true)
    body:set_collides_with(rt.settings.player.bounce_collision_group)
    body:set_collision_group(bit.bor(
        rt.settings.player.bounce_collision_group,
        rt.settings.player.exempt_collision_group
    ))
    
    body:signal_connect(self, "collision_start", function(_, other_body)
        if other_body:has_tag(b2.Tag.PLAYER) then
            self._scene:set_control_indicator_type(self._type, self._should_emit_particles)
        end
    end)

    body:signal_connect(self, "collision_end", function()
        self._scene:set_control_indicator_type(nil)
    end)

    self._stage:signal_connect(self, "respawn", function()
        self._scene:set_control_indicator_type(nil)
    end)
end
