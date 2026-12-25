require "common.path_1d"
require "overworld.firefly_particle"

rt.settings.overworld.fireflies = {
    radius = 10, -- px

    flow_duration = 2, -- seconds
    flow_per_second = 0.25, -- fraction
}

--- @class ow.Fireflies
ow.Fireflies = meta.class("Fireflies", ow.MovableObject)

local schema = meta.schema({
    count = mt.Optional(ow.Integer),
    should_move_in_place = mt.Optional(ow.Boolean),
})

function ow.Fireflies.reinitialize(scene, stage)
    require "overworld.firefly_manager"
    if stage.firefly_manager ~= nil then
        stage.firefly_manager:reset()
        stage.firefly_manager_step = 0
    end
    stage.firefly_manager = ow.FireflyManager(scene, stage)
    stage.firefly_manager_is_first = true
end

function ow.Fireflies.get_manager(stage)
    return stage.firefly_manager
end

--- @brief
function ow.Fireflies:instantiate(object, stage, scene)
    object:validate_schema(schema, ow.ShapeType.POINT)

    if stage.firefly_manager_is_first == true then
        -- first per stage is proxy instance
        self.update = function(self, delta)
            stage.firefly_manager:update(delta)
        end

        self.draw = function(self)
            stage.firefly_manager:draw()
        end

        self.draw_bloom = function(self)
            stage.firefly_manager:draw_bloom()
        end

        self.get_render_priority = function(self)
            return math.huge
        end

        stage.firefly_manager_is_first = false
    else
        self.update = nil
        self.draw = nil
        self.get_render_priority = nil
    end

    self._should_move_in_place = object:get_boolean("should_move_in_place", false)
    if self._should_move_in_place == nil then self._should_move_in_place = true end
    self._count = object:get_number("count") or rt.random.number(3, 5)

    self._id = stage.firefly_manager:register(
        object.x, object.y,
        self._count,
        self._should_move_in_place
    )

    self._stage = stage
    self._scene = scene
    self._world = stage:get_physics_world()

    self._flow_duration = object:get_number("flow_duration")
    if self._flow_duration == nil then self._flow_duration = rt.settings.overworld.fireflies.flow_duration end

    self._flow_per_second = object:get_number("flow_per_second")
    if self._flow_per_second == nil then self._flow_per_second = rt.settings.overworld.fireflies.flow_per_second end

    self._body = b2.Body(
        self._world,
        b2.BodyType.DYNAMIC,
        object.x, object.y,
        b2.Circle(0, 0, rt.settings.overworld.fireflies.radius + rt.settings.overworld.firefly_manager.max_hover_offset)
    )

    self._body:set_is_sensor(true)
    self._body:set_collides_with(rt.settings.player.bounce_collision_group)
    self._body:set_collision_group(rt.settings.player.bounce_collision_group)

    self._body:signal_connect(self, "collision_start", function(_, other_body)
        if other_body:has_tag(b2.Tag.PLAYER) then
            self._stage.firefly_manager:notify_collected_by_player(self._id)
            self._scene:get_player():add_flow_source(self,
                self._flow_duration,
                self._flow_per_second
            )
        end
    end)

    self._stage:signal_connect(self, "respawn", function(_)
        self._stage.firefly_manager:notify_reset(self._id)
        self._scene:get_player():remove_flow_source(self)
    end)
end

--- @brief
function ow.Fireflies:set_position(x, y)
    self._stage.firefly_manager:notify_set_position(self._id, x, y)
    self._body:set_position(x, y)
end

--- @brief
function ow.Fireflies:set_velocity(vx, vy)
    self._stage.firefly_manager:notify_set_velocity(self._id, vx, vy)
    self._body:set_velocity(vx, vy)
end

--- @brief
function ow.Fireflies:get_update_tick_speed()
    if self.update ~= nil then
        return rt.TickFrequency.HZ_60
    end
end
