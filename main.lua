require "include"
require "common.error_handler"

if _G.PROFILE then
    profiler = require "common.profiler"
end

if _G.DEBUG then
    debugger = require "common.debugger"
end

require "common.scene_manager"
require "common.log"
require "common.profiler"
rt.Log.start_worker()

require "common.functional"

require "common.cellular_automata"
local automata, automata_sprite_batch
local particles = {}
local screen_bounds = rt.AABB(0, 0, 0, 0)

DEBUG_INPUT:signal_connect("keyboard_key_pressed", function(_, which)
    if which == rt.KeyboardKey.CIRCUMFLEX then
        automata:recompile()
        automata:clear()
    end

    if which == rt.KeyboardKey.K then
        local pf = rt.Profiler
        pf:set_lag_frames_only(false)
        if pf:get_is_recording() == false then
            pf:set_is_recording(true)
        else
            println(pf:report())
            pf:set_is_recording(false)
        end
    elseif which == rt.KeyboardKey.J then
        local pf = rt.Profiler
        pf:set_lag_frames_only(true)
        if pf:get_is_recording() == false then
            pf:set_is_recording(true)
        else
            println(pf:report())
            pf:set_is_recording(false)
        end
    elseif which == rt.KeyboardKey.L then
        if not bd.exists("recordings") then
            bd.create_directory("recordings")
        end

        if rt.SceneManager:get_is_screen_recording_active() == false then
            rt.SceneManager:start_screen_recording("recordings/" .. string.unique_timestamp())
        else
            rt.SceneManager:stop_screen_recording()
        end
    elseif which == rt.KeyboardKey.H then
        rt.SceneManager:screenshot("recordings/" .. string.unique_timestamp() .. ".png")
    elseif which == "p" then
        rerequire("common.player_body")
        rerequire("common.soft_body")
    end
end)

love.load = function(args)
    local before = love.timer.getTime()

    local result_screen = 1
    local overworld = 2
    local keybinding = 3
    local settings = 4
    local menu = 5

    for to_preallocate in range(
    --result_screen
    --, overworld
    --, keybinding
    --, settings
    --, menu
    ) do
        if to_preallocate == result_screen then
            require "overworld.result_screen_scene"
            rt.SceneManager:preallocate(ow.ResultScreenScene)
        elseif to_preallocate == overworld then
            require "overworld.overworld_scene"
            rt.SceneManager:preallocate(ow.OverworldScene)
        elseif to_preallocate == keybinding then
            require "menu.keybinding_scene"
            rt.SceneManager:preallocate(mn.KeybindingScene)
        elseif to_preallocate == settings then
            require "menu.settings_scene"
            rt.SceneManager:preallocate(mn.SettingsScene)
        elseif to_preallocate == menu then
            require "menu.menu_scene"
            rt.SceneManager:preallocate(mn.MenuScene)
        end
    end

    require "overworld.overworld_scene"
    --rt.SceneManager:push(ow.OverworldScene, "trailer", ow.StageEntryMode.INSTANT)

    require "menu.keybinding_scene"
    --rt.SceneManager:push(mn.KeybindingScene)

    require "menu.settings_scene"
    --rt.SceneManager:push(mn.SettingsScene)

    require "menu.menu_scene"
    --rt.SceneManager:push(mn.MenuScene, false)

    local w, h = love.graphics.getDimensions()
    local t = 2.0
    automata = rt.CellularAutomata(
        math.ceil(t * w),
        math.ceil(t * h),
        0, 0,
        w, h
    )

    dbg(t * w, t * h)
end

love.update = function(delta)
    if rt.SceneManager ~= nil then
        rt.SceneManager:update(delta)
    end

    if love.keyboard.isDown("space") then
        automata:update(delta)
    end

    local bounds_x, bounds_y, bounds_w, bounds_h = screen_bounds:unpack()

    local min_x = bounds_x
    local min_y = bounds_y
    local max_x = bounds_x + bounds_w
    local max_y = bounds_y + bounds_h

    for _, particle in ipairs(particles) do
        particle.x = particle.x + particle.dir_x * particle.speed * delta
        particle.y = particle.y + particle.dir_y * particle.speed * delta
        particle.angle = particle.angle + particle.rotation_speed * delta

        local particle_max_x = max_x - particle.width
        local particle_max_y = max_y - particle.height

        if particle.width >= bounds_w then
            particle.x = min_x + 0.5 * (bounds_w - particle.width)
            particle.dir_x = 0
        elseif particle.x < min_x then
            particle.x = min_x
            particle.dir_x, particle.dir_y = math.reflect(
                particle.dir_x, particle.dir_y,
                1, 0
            )
        elseif particle.x > particle_max_x then
            particle.x = particle_max_x
            particle.dir_x, particle.dir_y = math.reflect(
                particle.dir_x, particle.dir_y,
                -1, 0
            )
        end

        if particle.height >= bounds_h then
            particle.y = min_y + 0.5 * (bounds_h - particle.height)
            particle.dir_y = 0
        elseif particle.y < min_y then
            particle.y = min_y
            particle.dir_x, particle.dir_y = math.reflect(
                particle.dir_x, particle.dir_y,
                0, 1
            )
        elseif particle.y > particle_max_y then
            particle.y = particle_max_y
            particle.dir_x, particle.dir_y = math.reflect(
                particle.dir_x, particle.dir_y,
                0, -1
            )
        end

        local center_x = 0.5 * (bounds_x * 2 + bounds_w)
        local center_y = 0.5 * (bounds_y * 2 + bounds_h)

        local dx = center_x - (particle.x + 0.5 * particle.width)
        local dy = center_y - (particle.y + 0.5 * particle.height)

        local distance = math.magnitude(dx, dy)
        local dir_x, dir_y = dx / distance, dy / distance

        local tangent_x, tangent_y = math.turn_left(dir_x, dir_y)

        local mass = particle.width * particle.height
        local inertia = mass

        local radial_velocity = math.dot(
            particle.dir_x, particle.dir_y,
            dir_x, dir_y
        )

        local tangential_velocity = math.dot(
            particle.dir_x, particle.dir_y,
            tangent_x, tangent_y
        )

        local orbital_acceleration = 100000 / (distance * inertia)

        particle.dir_x = particle.dir_x + tangent_x * orbital_acceleration * delta
        particle.dir_y = particle.dir_y + tangent_y * orbital_acceleration * delta

        local magnitude = math.magnitude(particle.dir_x, particle.dir_y)
        particle.dir_x, particle.dir_y = math.normalize(particle.dir_x, particle.dir_y)

        automata_sprite_batch:set(
            particle.sprite_i,
            particle.x, particle.y,
            particle.width, particle.height,
            0, 0, 1, 1,
            particle.flip_horizontally,
            particle.flip_vertically,
            particle.angle
        )
    end
end

love.draw = function()
    automata:bind()
    love.graphics.clear()

    if rt.SceneManager ~= nil then
        rt.SceneManager:draw()
    end

    if automata_sprite_batch ~= nil then
        automata_sprite_batch:draw()
    end

    automata:unbind()
    love.graphics.clear()
    automata:draw()
end

love.resize = function(width, height)
    if rt.SceneManager ~= nil then
        rt.SceneManager:resize()
    end

    automata:reformat(0, 0, width, height)

    local sprite_texture = rt.Texture("assets/sprites/why.png")
    automata_sprite_batch = rt.SpriteBatch(sprite_texture)

    particles = {}

    local padding = 100
    screen_bounds = rt.AABB(-padding, -padding, width + 2 * padding, height + 2 * padding)

    local min_size, max_size = 0.5, 2.5
    local min_speed, max_speed = 10, 20
    local min_rotation_speed, max_rotation_speed = 0.02 * math.tau, 0.1 * math.tau
    local texture_w, texture_h = sprite_texture:get_size()

    -- base spacing on the smallest possible sprite size
    local cell_size = math.max(
        1,
        math.min(50, math.min(texture_w, texture_h) * min_size * 0.55)
    )

    local n_columns = math.ceil(width / cell_size)
    local n_rows = math.ceil(height / cell_size)

    local to_add = {}

    for row_i = 1, n_columns do
        for col_i = 1, n_rows do
            local center_x = (row_i - 0.5) * cell_size
            local center_y = (col_i - 0.5) * cell_size

            -- add a little randomness without creating large gaps
            center_x = center_x + rt.random.number(-0.1 * cell_size, 0.1 * cell_size)
            center_y = center_y + rt.random.number(-0.1 * cell_size, 0.1 * cell_size)

            local scale = rt.random.number(min_size, max_size)
            local speed = rt.random.number(min_speed, max_speed)
            local angle = rt.random.number(0, math.tau)
            local dir_x, dir_y = math.cos(angle), math.sin(angle)

            local sprite_w = texture_w * scale
            local sprite_h = texture_h * scale

            local x = center_x - 0.5 * sprite_w
            local y = center_y - 0.5 * sprite_h

            local flip_horizontally = rt.random.toss_coin()
            local flip_vertically = rt.random.toss_coin()

            table.insert(to_add, {
                x = x,
                y = y,
                width = sprite_w,
                height = sprite_h,

                scale = scale,
                angle = angle,
                rotation_speed = rt.random.number(min_rotation_speed, max_rotation_speed),

                dir_x = dir_x,
                dir_y = dir_y,
                speed = speed,

                flip_horizontally = flip_horizontally,
                flip_vertically = flip_vertically
            })
        end
    end

    table.sort(to_add, function(a, b)
        return rt.AABB(a.x, a.y, a.width, a.height):get_area()
            > rt.AABB(b.x, b.y, b.width, b.height):get_area()
    end)

    for _, particle in ipairs(to_add) do
        particle.sprite_i = automata_sprite_batch:add(
            particle.x, particle.y,
            particle.width, particle.height,
            0, 0, 1, 1,
            particle.flip_horizontally,
            particle.flip_vertically,
            particle.angle
        )

        table.insert(particles, particle)
    end

    dbg(#to_add)
end