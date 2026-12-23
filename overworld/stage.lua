require "common.player"
require "common.camera"
require "common.shader"
require "common.noise_texture"
require "overworld.background"
require "overworld.visibility_query"
require "overworld.contour_query"
require "overworld.stage_config"
require "overworld.object_wrapper"
require "overworld.pathfinding_graph"
require "overworld.paint_spatter"
require "overworld.mirror"
require "overworld.shadow_cast"
require "overworld.normal_map"
require "overworld.player_recorder"
require "physics.physics"

-- include all overworld classes
for file in values(love.filesystem.getDirectoryItems("overworld/objects")) do
    if love.filesystem.getInfo("overworld/objects/" .. file).type == "file" then
        local match = string.match(file, "^(.-)%.lua$")
        if match and (string.match(file, "^~") == nil) then
            require("overworld.objects." .. match)
        end
    end
end

rt.settings.overworld.stage = {
    visible_area_padding = 4 * rt.settings.player.radius, -- px

    position_override_keys = {
        [rt.KeyboardKey.LEFT_CONTROL] = true,
        [rt.KeyboardKey.RIGHT_CONTROL] = true
    },

    scale_override_mouse_scroll_speed = 0.25, -- % per mousewheel dy
    scale_override_min = 1 / 8,
    scale_override_max = 8,
    position_override_max_offset = 1000,
}

--- @class ow.Stage
--- @signal initialized (self) -> nil
--- @signal respawn (self, is_first_spawn) -> nil
--- @signal loading_done (self) -> nil
ow.Stage = meta.class("Stage", rt.Drawable)
meta.add_signals(ow.Stage,
    "initialized",
    "post_initialized",
    "respawn",
    "loading_done",
    "reset"
)

--- @brief
function ow.Stage:instantiate(scene, id)
    meta.typecheck(scene, ow.OverworldScene, id, mt.String)
    local config = rt.GameState:stage_get_config(id)

    self._id = id
    meta.install(self, {
        _scene = scene,
        _config = config,
        _camera = rt.Camera(),
        _camera_override_active = false,
        _camera_override_scale_motion = rt.SmoothedMotion1D(1),
        _camera_override_position_motion = rt.SmoothedMotion2D(0, 0, 0.5),
        _is_initialized = false,
        _is_first_spawn = true,

        _tick_manager = rt.TickManager(),
        _world = b2.World(),

        _wrapper_id_to_instance = {}, -- Table<Number, Any>
        _instance_to_wrapper = {}, -- Table<Any, Number>
        _wrapper_id_to_wrapper = {}, -- Table<Number, ow.ObjectWrapper>

        _background = ow.Background(self, rt.GameState:stage_get_background_id(id)),

        -- drawables
        _below_player = meta.make_weak({}),
        _above_player = meta.make_weak({}),
        _bloom_objects = meta.make_weak({}),

        -- updatables
        _tick_step_to_updatable = {},
        _to_reset = meta.make_weak({}),

        -- stage objects
        _coins = {}, -- cf. add_coin
        _checkpoints = meta.make_weak({}), -- Table<ow.Checkpoint, Number>

        _contour_query = nil, -- ow.ContourQuery
        _paint_spatter = nil, -- ow.PaintSpatter
        _shadow_cast = nil, -- ow.ShadowCast
        _mirror = nil, -- ow.Mirror,

        _light_mask_bodies = {},
        _darkness_mask_bodies = {},

        _flow_graph_nodes = {},
        _flow_graph = nil, -- ow.FlowGraph
        _flow_fraction = 0,

        _active_checkpoint = nil,
        _player_spawn_checkpoint = nil,

        _visible_bodies = {},
        _visible_area = rt.AABB(),

        _light_sources = {},
        _light_mask_needs_update = false
    })

    local settings = rt.settings.overworld.stage
    local is_down = false

    self._scene._input:signal_connect(self, "keyboard_key_pressed", function(_, which)
        if settings.position_override_keys[which] then
            self._camera_override_active = not self._camera_override_active
            self._camera_override_position_motion:set_target(0, 0)
            self._camera_override_scale_motion:set_target(1)
            is_down = true
        end
    end)

    self._scene._input:signal_connect(self, "keyboard_key_released", function(_, which)
        if settings.position_override_keys[which] then
            self._camera_override_active = not self._camera_override_active
            self._camera_override_position_motion:set_target(0, 0)
            self._camera_override_scale_motion:set_target(1)
            is_down = false
        end
    end)

    self._scene._input:signal_connect(self, "mouse_wheel_moved", function(_, _, dy)
        if self._camera_override_active then
            self._camera_override_scale_motion:set_target(math.clamp(
                self._camera_override_scale_motion:get_target() + dy * settings.scale_override_mouse_scroll_speed,
                settings.scale_override_min,
                settings.scale_override_max
            ))
        end
    end)

    self._scene._input:signal_connect(self, "mouse_moved", function(_, x, y)
        if self._camera_override_active and is_down then
            local cx, cy = 0.5 * love.graphics.getWidth(), 0.5 * love.graphics.getHeight()
            local offset = math.distance(x, y, cx, cy)
            offset = offset / love.graphics.getHeight()
            local dx, dy = math.normalize(math.subtract(x, y, cx, cy))
            self._camera_override_position_motion:set_target(
                dx * offset * settings.position_override_max_offset,
                dy * offset * settings.position_override_max_offset
            )
        end
    end)

    self._scene._input:signal_connect(self, "right_joystick_moved", function(_, x, y)
        if self._camera_override_active == false then
            self._camera_override_active = true
            self._camera_override_position_motion:set_target(0, 0)
            self._camera_override_scale_motion:set_target(1)
        end

        self._camera_override_position_motion:set_target(
            x * settings.position_override_max_offset,
            y * settings.position_override_max_offset
        )
    end)

    self._scene._input:signal_connect(self, "left_trigger_moved", function(_, v, _)
        local next = v > 0.5
        if self._camera_override_active ~= next then
            self._camera_override_active = next
            self._camera_override_position_motion:set_target(0, 0)
            self._camera_override_scale_motion:set_target(1)
        end
    end)

    self._scene._input:signal_connect(self, "right_trigger_moved", function(_, v, _)
        if self._camera_override_active then
            self._camera_override_scale_motion:set_target(math.clamp(
                math.mix(1, settings.scale_override_max, v),
                settings.scale_override_min,
                settings.scale_override_max
            ))
        end
    end)

    self._background:realize()
    self._background:reformat(self._scene:get_bounds())
    self._scene:signal_connect(self._background, rt.Scene.SIGNAL_REFORMAT, function(scene)
        self._background:reformat(scene:get_bounds())
    end)

    ow.Hitbox.reinitialize(self._scene, self)
    ow.Sprite.reinitialize(self._scene, self)
    ow.Fireflies.reinitialize(self._scene, self)
    ow.AirDashNode.reinitialize(self._scene, self)
    ow.BoostField.reinitialize(self._scene, self)

    local get_triangle_callback = function()
        return ow.Hitbox:get_mesh_tris(true, true)
    end

    local draw_mask_callback = function()
        ow.Hitbox:draw_mask(
            rt.settings.overworld.normal_map.mask_sticky,
            rt.settings.overworld.normal_map.mask_slippery
        )
    end

    self._normal_map = ow.NormalMap(
        self:get_id(),
        get_triangle_callback,
        draw_mask_callback
    )
    self._normal_map._debug_draw_enabled = true

    self._contour_bodies = {}

    self._contour_query = ow.ContourQuery(self)
    self._paint_spatter = ow.PaintSpatter(self)
    self._shadow_cast = ow.ShadowCast(self)
    self._mirror = ow.Mirror(self)

    -- misc

    self._world:set_use_fixed_timestep(false)

    self._signal_done_emitted = false
    self._normal_map_done = false

    if self._normal_map:get_is_done() then
        self._normal_map_done = true
    else
        self._normal_map:signal_connect(self, "done", function()
            self._normal_map_done = true
            return meta.DISCONNECT_SIGNAL
        end)
    end

    local render_priority_to_entry = {}
    self._below_player = {}
    self._above_player = {}
    self._above_bloom = {}

    -- add hitbox as renderable proxy
    local hitbox_render_priority = rt.settings.overworld.hitbox.render_priority
    render_priority_to_entry[hitbox_render_priority] = {
        priority = hitbox_render_priority,
        objects = { {
            draw = function()
                ow.Hitbox:draw_base()
                self._normal_map:draw_shadow(self._camera)
            end
        } }
    }

    -- checkpoint to checkpoint split
    self._checkpoints = meta.make_weak({})
    local n_goals = 0 -- number ow.Goal, for warning

    local coins = {}
    local n_time_attack_npcs = 0

    local all_objects = {}
    local to_update = {} -- sorted by Hz later

    -- parse layers
    for layer_i = 1, self._config:get_n_layers() do
        --local spritebatches = self._config:get_layer_sprite_batches(layer_i)
        -- init object instances
        local object_wrappers = self._config:get_layer_object_wrappers(layer_i)
        if table.sizeof(object_wrappers) > 0 then
            for wrapper in values(object_wrappers) do
                if wrapper.class == nil then
                    rt.critical("In ow.Stage.instantiate: object `", wrapper.id, "` of stage `", self._config:get_id(), "` has no class")
                    wrapper.class = meta.get_typename(ow.NOOP)
                end

                local Type = ow[wrapper.class]
                if Type == nil then
                    rt.critical("In ow.Stage.instantiate: object `", wrapper.id, "` of stage `", self._config:get_id(), "` has unhandled class name `", tostring(wrapper.class), "`")
                    wrapper.class = meta.get_typename(ow.NOOP)
                    Type = ow.NOOP
                end

                local instance = Type(wrapper, self, self._scene)

                local wrapper_id = wrapper.id
                self._wrapper_id_to_instance[wrapper_id] = instance
                self._instance_to_wrapper[instance] = wrapper

                -- catch objects relating to permanent state
                if meta.isa(instance, ow.Checkpoint) then
                    self:add_checkpoint(instance)
                elseif meta.isa(instance, ow.Coin) then
                    table.insert(coins, instance)
                elseif meta.isa(instance, ow.Goal) then
                    n_goals = n_goals + 1
                elseif meta.isa(instance, ow.TimeAttackTriggerNPC) then
                    n_time_attack_npcs = n_time_attack_npcs + 1
                end

                -- inject id
                instance.get_id = function(self) return wrapper.id end

                -- handle drawables
                if meta.is_function(instance.draw) then
                    local priorities = { 0 }
                    if meta.is_function(instance.get_render_priority) then
                        priorities = { instance:get_render_priority() }
                    end

                    -- render priority override
                    if wrapper:get_number("render_priority", false) ~= nil then
                        priorities[1] = wrapper:get_number("render_priority")
                    end

                    if #priorities >= 2 then
                        -- resolve duplicates
                        local set = {}
                        for priority in values(priorities) do
                            set[priority] = true
                        end

                        priorities = {}
                        for priority in keys(set) do
                            table.insert(priorities, priority)
                        end
                    end

                    for priority in values(priorities) do
                        if not meta.is_number(priority) then
                            rt.error("In ow.", wrapper.class, ".get_render_priority: does not return a number or tuple of numbers")
                        end

                        if priority == math.huge then
                            table.insert(self._above_bloom, instance)
                        else
                            local entry = render_priority_to_entry[priority]
                            if entry == nil then
                                entry = {
                                    priority = priority,
                                    objects = {}
                                }

                                render_priority_to_entry[priority] = entry
                            end

                            table.insert(entry.objects, instance)
                        end
                    end
                end

                if meta.is_function(instance.draw_bloom) then
                    table.insert(self._bloom_objects, instance)
                end

                if meta.is_function(instance.update) then
                    table.insert(to_update, instance)
                end

                if meta.is_function(instance.reset) then
                    table.insert(self._to_reset, instance)
                end

                if meta.is_function(instance.get_contour) then
                    table.insert(self._contour_bodies, instance)
                end

                table.insert(all_objects, instance)
            end
        end
    end

    -- distribute drawables
    for priority, entry in pairs(render_priority_to_entry) do
        if priority <= 0 then
            table.insert(self._below_player, entry)
        else
            table.insert(self._above_player, entry)
        end
    end

    -- add sprites, batched by priority
    for priority in values(ow.Sprite.list_all_priorites) do
        local entry = render_priority_to_entry[priority]
        if entry == nil then
            entry = {
                priority = priority,
                objects = {}
            }

            render_priority_to_entry[priority] = entry
            if priority <= 0 then
                table.insert(self._below_player, entry)
            else
                table.insert(self._above_player, entry)
            end
        end

        -- no insert, sprites invoked automatically
    end

    -- check for PlayerSpawn
    if self._active_checkpoint == nil then
        rt.warning("In ow.Stage.initialize: no `PlayerSpawn` present in stage `", self._id, "`")
    end

    if n_time_attack_npcs < 1 then
        rt.warning("In ow.Stage.initialize: no `TimeAttackTriggerNPC` present in stage `", self._id, "`")
    end

    local sort = function(t)
        -- sort entries by priority
        table.sort(t, function(a, b)
            return a.priority < b.priority
        end)

        -- group similar objects next to each other for better batching
        for entry in values(t) do
            table.sort(entry.objects, function(a, b)
                return tostring(meta.typeof(a)) < tostring(meta.typeof(b))
            end)
        end
    end

    sort(self._below_player)
    sort(self._above_player)

    -- create flow graph
    if table.sizeof(self._flow_graph_nodes) < 2 then
        self._flow_graph = nil
    else
        self._flow_graph = ow.FlowGraph(self._flow_graph_nodes)
    end
    self._flow_fraction = 0

    do -- setup coin indexing
        if self._flow_graph ~= nil then
            -- if flow graph present, order along it
            local coin_to_fraction = {}
            for coin in values(coins) do
                coin_to_fraction[coin] = self._flow_graph:get_fraction(coin:get_position())
            end

            table.sort(coins, function(a, b)
                return coin_to_fraction[a] < coin_to_fraction[b]
            end)
        else
            -- else order by x
            table.sort(coins, function(a, b)
                local ax, ay = a:get_position()
                local bx, by = b:get_position()
                if ax == bx then return ay > by else return ax < bx end
            end)
        end

        for i, coin in ipairs(coins) do
            coin:set_index(i)
            self._coins[i] = coin
        end
    end

    do  -- assert checkpoint multiplicity
        local n_spawns = 0
        for checkpoint in keys(self._checkpoints) do
            if checkpoint:get_type() == ow.CheckpointType.PLAYER_SPAWN then
                self._player_spawn_checkpoint = checkpoint
                n_spawns = n_spawns + 1
            end
        end

        if n_goals == 0 then
            rt.warning("In ow.Stage.initialize: no `Goal` object present in stage `", self._id, "`")
        else
            rt.warning("In ow.Stage.initialize: more than one `Goal` object present in stage `", self._id, "`")
        end

        if n_spawns == 0 then
            rt.warning("In ow.Stage.initialize: no `PlayerSpawn` object present in stage `", self._id, "`")
        else
            rt.warning("In ow.Stage.initialize: more than one `PlayerSpawn` object present in stage `", self._id, "`")
        end
    end

    -- register updates
    self._tick_step_to_updatable = {}
    for step in values(meta.get_enum_values(rt.TickFrequency)) do
        self._tick_step_to_updatable[step] = meta.make_weak({})
    end

    local name = "get_update_frequency"
    for x in values(to_update) do
        local speed
        if meta.is_function(x, name) then
            speed = meta.call(x, name)
            if not meta.is_enum_value(speed, rt.TickFrequency) then
                rt.error("In Stage.initialize: object `", meta.typeof(x), "` has an `update` function, but `", name, "` does not return a `rt.TickFrequency`. Got: `", meta.typeof(speed), "`")
            end
        end

        if speed == nil then speed = rt.TickFrequency.DEFAULT end
        self._tick_step_to_updatable[speed][x] = true
    end

    -- 60 hz globals
    for x in range(
        self._mirror,
        self._shadow_cast,
        self._background,
        self._camera
    ) do
        self._tick_step_to_updatable[rt.TickFrequency.DEFAULT][x] = true
    end

    -- 120 hz globals
    for x in range(
        self._scene:get_player(),
        self._scene:get_player_recorder(),
        self._world,
        self._paint_spatter
    ) do
        self._tick_step_to_updatable[rt.TickFrequency.HZ_120][x] = true
    end

    local tick = self._tick_manager
    tick:register(rt.TickFrequency.DEFAULT, function(delta)
        for x in keys(self._tick_step_to_updatable[rt.TickFrequency.DEFAULT]) do
            x:update(delta)
        end

        local intensity = self._scene:get_player():get_flow()
        self._mirror:set_intensity(intensity)
        self._shadow_cast:set_intensity(intensity)
        self:set_visible_area(self._camera:get_world_bounds())
        self._contour_query:notify_update()

        if self._normal_map_done then
            -- collect light sources and visible bodies
            local light_map = rt.SceneManager:get_light_map()
            love.graphics.push("all")
            love.graphics.reset()
            love.graphics.setColor(1, 1, 1, 1)

            local draw_masks = function(masks, tag, getter)
                for body in values(masks) do
                    local userdata = body:get_user_data()
                    if userdata ~= nil and meta.is_function(userdata[getter]) then
                        local strength = userdata[getter](userdata)
                        if not meta.is_number(strength) then
                            rt.error("In ow.Stage.draw: object of type `", meta.typeof(userdata), "` has `", tag, "` set, but `", getter, "` does not return a number, instead returning `", meta.typeof(strength), "`")
                        end
                        love.graphics.setColor(strength, strength, strength, strength)
                    else
                        love.graphics.setColor(1, 1, 1, 1)
                    end
                    body:draw(true) -- mask only
                end
            end

            light_map:bind_mask()
            self._camera:bind()
            love.graphics.clear(1, 1, 1, 1)
            draw_masks(self._light_mask_bodies, b2.Tag.USE_LIGHTING, "get_light_strength")
            self._camera:unbind()
            light_map:unbind_mask()

            love.graphics.pop()
        end
    end)

    self._player_tick_group = tick:register(rt.TickFrequency.HZ_120, function(delta)
        for x in keys(self._tick_step_to_updatable[rt.TickFrequency.HZ_120]) do
            x:update(delta)
        end

        self._camera:remove_request_position(self)
        self._camera:remove_request_scale(self)
        self._camera:remove_request_allow_override(self)

        self._camera_override_position_motion:update(delta)
        self._camera_override_scale_motion:update(delta)

        local rx, ry = self._scene:get_player():get_position()
        if self._camera_override_active then
            local cx, cy = self._camera_override_position_motion:get()
            self._camera:request_position(self, rx + cx, ry + cy)
            self._camera:request_scale(self, self._camera_override_scale_motion:get())
            self._camera:request_allow_override(self, true)
        elseif self._camera:get_position_request_count() == 0 then
            self._camera:request_position(self, rx, ry)
        end

        rt.SoundManager:set_player_position(self._camera:get_position())
        self._background:notify_camera_changed(self._camera)
    end)

    self._is_initialized = true

    self:signal_emit("initialized")
    self:signal_emit("post_initialized")

    -- wait for initialization in case objects construct contours during that signal handler

    self._contour_query:initialize(all_objects)
    self._scene:get_player():set_contour_query(self._contour_query)
    self._scene:get_player_recorder():set_contour_query(self._contour_query)

    self._is_first_spawn = true
    self:signal_connect(self, ow.Stage.SIGNAL_RESPAWN, function()
        self._is_first_spawn = false
    end)

    -- precompile shader
    rt.Shader:precompile_all()
end

--- @brief
function ow.Stage:draw_background()
    love.graphics.push()
    love.graphics.origin()
    love.graphics.clear(rt.Palette.BLACK:unpack())
    self._background:draw()
    love.graphics.pop()
end


--- @brief
function ow.Stage:draw_below_player()

    self._camera:bind()

    self._light_mask_needs_update = true
    for entry in values(self._below_player) do
        for object in values(entry.objects) do
            object:draw(entry.priority)
        end

        ow.Sprite.draw_all(entry.priority)
    end

    self._paint_spatter:draw()
    self._shadow_cast:draw()
    
    self._camera:unbind()
end

--- @brief
function ow.Stage:draw_above_player()
    self._normal_map:draw_light(self._camera)

    for entry in values(self._above_player) do
        for object in values(entry.objects) do
            object:draw(entry.priority)
        end

        ow.Sprite.draw_all(entry.priority)
    end

    self._mirror:draw()
end

--- @brief
function ow.Stage:draw_bloom()
    self._paint_spatter:draw_bloom()
    self._shadow_cast:draw_bloom()
    self._mirror:draw_bloom()

    for object in values(self._bloom_objects) do
        object:draw_bloom()
    end
end

--- @brief
function ow.Stage:draw_above_bloom()
    for object in values(self._above_bloom) do
        object:draw(math.huge) -- above bloom priority
    end
end

local _last_frame_i = 0

--- @brief
function ow.Stage:update(delta)
    self._tick_manager:update(delta)

    for step in values(meta.get_enum_values(rt.TickFrequency)) do
        local t = self._tick_manager:get_frame_interpolation(step)
        for x in keys(self._tick_step_to_updatable[step]) do
            if meta.is_function(x.set_frame_interpolation) then
                x:set_frame_interpolation(t)
            end
        end
    end

    if self._normal_map:get_is_done()
        and self._is_initialized
        and self._signal_done_emitted ~= true
    then
        self:signal_emit("loading_done")
        self._signal_done_emitted = true
    end
end

--- @brief
function ow.Stage:get_flow_fraction()
    return self._flow_fraction
end

--- @brief
function ow.Stage:get_physics_world()
    return self._world
end

--- @brief
function ow.Stage:get_id()
    return self._id
end

--- @brief
function ow.Stage:object_wrapper_to_instance(object)
    meta.typecheck(object, ow.ObjectWrapper)
    if not self._is_initialized then
        rt.error("In ow.Stage:object_wrapper_id_to_instance: stage is not yet fully initialized")
        return nil
    end

    return self._wrapper_id_to_instance[object:get_id()]
end

--- @brief
function ow.Stage:instance_to_object_wrapper(instance)
    if not self._is_initialized then
        rt.error("In ow.Stage:object_wrapper_id_to_instance: stage is not yet fully initialized")
        return nil
    end

    return self._instance_to_wrapper[instance]
end

local _no_timestamp = -1

--- @brief
function ow.Stage:add_checkpoint(checkpoint)
    meta.typecheck(checkpoint, ow.Checkpoint)
    self._checkpoints[checkpoint] = _no_timestamp

    local type = checkpoint:get_type()
    if type == ow.CheckpointType.PLAYER_SPAWN then
        self._active_checkpoint = checkpoint
    end
end

--- @brief
function ow.Stage:set_active_checkpoint(checkpoint)
    self._active_checkpoint = checkpoint or self._player_spawn_checkpoint
    if checkpoint == nil then
        self._is_first_spawn = true
    end
end

--- @brief
function ow.Stage:set_is_first_spawn(b)
    self._is_first_spawn = b
end

--- @brief
function ow.Stage:get_active_checkpoint()
    return self._active_checkpoint
end

--- @brief
function ow.Stage:set_checkpoint_split(checkpoint)
    local current = self._checkpoints[checkpoint]
    if current == nil then
        rt.error("In ow.Stage:set_checkpoint_split: checkpoint is not present in stage")
    end

    if current ~= _no_timestamp then
        rt.error("In ow.Stage:set_checkpoint_split: updating splits of checkpoint `", self._instance_to_wrapper[checkpoint], "`, but time was already updated")
    end

    self._checkpoints[checkpoint] = self._scene:get_timer()
end

--- @brief
function ow.Stage:get_checkpoint_splits()
    local times = {}

    local at_least_one_not_done = false
    for checkpoint, time in pairs(self._checkpoints) do
        if time ~= _no_timestamp then
            table.insert(times, time)
        else
            at_least_one_not_done = true
        end
    end

    table.sort(times)

    -- add current split time unless player already passed goal
    if at_least_one_not_done then
        table.insert(times, self._scene:get_timer())
    end

    return times
end

--- @brief
function ow.Stage:get_is_body_visible(body)
    meta.typecheck(body, b2.Body)
    return self._visible_bodies[body] == true
end

--- @brief
function ow.Stage:set_visible_area(bounds)
    meta.typecheck(bounds, rt.AABB)
    self._visible_area = bounds

    -- collect light sources and visible bodies
    local padding = rt.settings.overworld.light_map.light_range * 2

    self._visible_bodies = {}
    self._light_mask_bodies = {}
    self._darkness_mask_bodies = {}

    for body in values(self._world:query_aabb(
        bounds.x - padding, bounds.y - padding,
        bounds.width + 2 * padding, bounds.height + 2 * padding
    )) do
        self._visible_bodies[body] = true
        if body:has_tag(b2.Tag.USE_LIGHTING) then
            table.insert(self._light_mask_bodies, body)
        end

        if body:has_tag(b2.Tag.USE_DARKNESS) then
            table.insert(self._darkness_mask_bodies, body)
        end
    end
end

--- @brief
function ow.Stage:set_coin_is_collected(id, is_collected)
    local entry = self._coins[id]
    if entry == nil then
        rt.warning("In ow.Staget.set_coin_collected: no coin with id `", id, "`")
        return
    end

    entry.is_collected = is_collected
end

--- @brief
function ow.Stage:get_coin_is_collected(coin_i)
    local entry = self._coins[coin_i]
    if entry == nil then
        rt.warning("In ow.Staget.get_coin_is_collected: no coin with id `", coin_i, "`")
        return false
    end

    return entry.is_collected
end

--- @brief
function ow.Stage:get_n_coins()
    return table.sizeof(self._coins)
end

--- @brief
function ow.Stage:get_n_coins_collected()
    local n, n_collected = 0, 0
    for entry in values(self._coins) do
        n = n + 1
        if entry.is_collected then
            n_collected = n_collected + 1
        end
    end

    return n_collected, n
end

--- @brief
function ow.Stage:get_coins()
    local out = {}
    for entry in values(self._coins) do
        table.insert(out, entry.coin)
    end
    return out
end

--- @brief
function ow.Stage:get_paint_spatter()
    return self._paint_spatter
end

--- @brief
function ow.Stage:destroy()
    if self._world ~= nil then
        self._world:destroy()
    end

    for object in range(
        self._player_recorder,
        self._mirror,
        self._paint_spatter,
        self._shadow_cast
    ) do
        if meta.is_function(object.destroy) then object:destroy() end
    end
end

--- @brief
function ow.Stage:_notify_flow_graph_node_added(node)
    table.insert(self._flow_graph_nodes, node)
end

--- @brief
function ow.Stage:finish_stage()
    rt.warning("In ow.Stage.finish_stage: TODO")
end

--- @brief
function ow.Stage:get_camera()
    return self._camera
end

--- @brief
function ow.Stage:get_scene()
    return self._scene
end

--- @brief
function ow.Stage:get_is_first_spawn()
    return self._is_first_spawn
end

--- @brief
function ow.Stage:clear_cache()
end

--- @brief
function ow.Stage:get_is_initialized()
    return self._is_initialized
end

--- @brief
function ow.Stage:get_is_loading_done()
    return self._signal_done_emitted
end

--- @brief
function ow.Stage:reset()
    local body_to_is_enabled = {}
    for body in values(self._world:get_bodies()) do
        body_to_is_enabled[body] = body:get_is_enabled()
        body:set_is_enabled(false)
    end

    for instance in values(self._to_reset) do
        instance:reset()
    end

    for body in values(self._world:get_bodies()) do
        body:set_is_enabled(body_to_is_enabled[body] or true)
    end

    if rt.GameState:get_is_dynamic_lighting_enabled() then
        rt.SceneManager:get_light_map():clear()
    end

    if rt.GameState:get_bloom_quality() ~= rt.BloomQuality.OFF then
        rt.SceneManager:get_bloom():clear()
    end

    self._light_map_bodies = {}
    self._darkness_mask_bodies = {}
    self._contour_query:clear_paint()

    self:signal_emit("reset")
end

local _instance_sort_function = function(a, b)
    return meta.hash(a) < meta.hash(b)
end

--- @brief
function ow.Stage:collect_point_lights(callback)
    self._scene:get_player():collect_point_lights(callback)
    self._scene:get_player_recorder():collect_point_lights(callback)

    local instances = {}
    for body in keys(self._visible_bodies) do
        if body:has_tag(b2.Tag.POINT_LIGHT_SOURCE) then
            local instance = body:get_user_data()
            if instance == nil then
                rt.error("In ow.Stage.collect_point_lights: body `", meta.hash(body), "` is marked as point light source, but body userdata is not set")
            end

            table.insert(instances, instance)
        end
    end

    table.sort(instances, _instance_sort_function)

    for instance in values(instances) do
        if not meta.is_function(instance.collect_point_lights) then
            rt.error("In ow.Stage.collect_point_lights: instance of type `", meta.typeof(instance), "` is marked as point light source, but does not implement `collect_point_lights`")
        end
        instance:collect_point_lights(callback)
    end

    ow.Fireflies.get_manager(self):collect_point_lights(
        callback
    )
end

--- @brief
function ow.Stage:collect_segment_lights(callback)
    self._scene:get_player():collect_segment_lights(callback)
    self._scene:get_player_recorder():collect_segment_lights(callback)

    local instances = {}
    for body in keys(self._visible_bodies) do
        if body:has_tag(b2.Tag.SEGMENT_LIGHT_SOURCE) then
            local instance = body:get_user_data()
            if instance == nil then
                rt.error("In ow.Stage.collect_segment_lights: body `", meta.hash(body), "` is marked as segment light source, but body userdata is not set")
            end

            table.insert(instances, instance)
        end
    end

    table.sort(instances, _instance_sort_function)

    local instance_to_counts = {}
    for instance in values(instances) do
        if not meta.is_function(instance.collect_segment_lights) then
            rt.error("In ow.Stage.collect_segment_lights: instance of type `", meta.typeof(instance), "` is marked as segment light source, but does not implement `collect_segment_lights`")
        end

        local count = function(_)
            local type = meta.typeof(instance)
            local value = instance_to_counts[type] or 0
            instance_to_counts[type] = value + 1
        end
        instance:collect_segment_lights(callback)
        instance:collect_segment_lights(count)
    end

    self._paint_spatter:collect_segment_lights(callback)
    self._shadow_cast:collect_segment_lights(callback)
end

--- @brief
function ow.Stage:set_is_frozen(b)
    self._world:set_is_frozen(b)
end

--- @brief
function ow.Stage:get_is_frozen()
    return self._world:get_is_frozen()
end

--- @brief
function ow.Stage:get_config_hash()
    return self._config:get_hash()
end

--- @brief
function ow.Stage:get_spawn_location()
    return self._player_spawn_checkpoint:get_position()
end

--- @brief
function ow.Stage:get_should_draw_darkness()
    return #self._darkness_mask_bodies > 0
end

--- @brief
function ow.Stage:get_should_draw_light()
    return #self._light_mask_bodies > 0
end

--- @brief
function ow.Stage:restart()
    self._is_first_spawn = true
    self._player_spawn_checkpoint:spawn(
        true, false -- no kill, no animation
    )
end

--- @brief
function ow.Stage:get_contour_query()
    return self._contour_query
end

--- @brief
function ow.Stage:get_player_recorder()
    return self._player_recorder
end

--- @brief
function ow.Stage:get_background()
    return self._background
end