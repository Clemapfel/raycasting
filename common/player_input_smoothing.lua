require "common.soft_body"

do
    local radius = 40
    rt.settings.player_input_smoothing = {
        time_to_accelerate = 9 / 60,
        time_to_decelerate = 1 / 60,

        joystick_time_to_accelerate = 3 / 60,
        joystick_time_to_decelerate = 1 / 60,

        small_radius = radius / 4,
        radius = radius,
        line_width = radius / 12,

        n_sub_steps = 2,
        n_particles = 16,
        distance_compliance = 0.0,
        collision_compliance = 0.0,
        bending_compliance = 0.01,
        home_compliance = 0.004,

        small_distance_compliance = 0.005,
        small_home_compliance = 0.002
    }
end

--- @class rt.PlayerInputSmoothing
rt.PlayerInputSmoothing = meta.class("PlayerInputSmoothing")

local _x_offset = 0
local _y_offset = 1
local _previous_x_offset = 2
local _previous_y_offset = 3
local _velocity_x_offset = 4
local _velocity_y_offset = 5
local _mass_offset = 6
local _inverse_mass_offset = 7
local _home_x_offset = 8
local _home_y_offset = 9
local _distance_lambda_offset = 10
local _bending_lambda_offset = 11
local _home_lambda_offset = 12
local _collision_lambda_offset = 13
local _bending_rest_angle_cos_offset = 14
local _bending_rest_angle_sin_offset = 15

local _stride = _bending_rest_angle_sin_offset + 1
local _particle_i_to_data_offset = function(particle_i)
    return (particle_i - 1) * _stride + 1
end

--- @brief
function rt.PlayerInputSmoothing:instantiate()
    self._input = rt.InputSubscriber()

    self._sprint_down, self._jump_down = false, false

    local signal_handler = self

    self._joystick_x, self._joystick_y = 0, 0
    self._input:signal_connect(signal_handler, "left_joystick_moved", function(_, x, y)
        self._joystick_x, self._joystick_y = x, y
    end)

    self._dpad_x, self._dpad_y = 0, 0
    self._input:signal_connect(signal_handler, "controller_button_pressed", function(_, which)
        if which == rt.ControllerButton.DPAD_LEFT then
            self._dpad_x = self._dpad_x - 1
        elseif which == rt.ControllerButton.DPAD_RIGHT then
            self._dpad_x = self._dpad_x + 1
        elseif which == rt.ControllerButton.DPAD_UP then
            self._dpad_y = self._dpad_y - 1
        elseif which == rt.ControllerButton.DPAD_DOWN then
            self._dpad_y = self._dpad_y + 1
        end
    end)

    self._input:signal_connect(signal_handler, "controller_button_released", function(_, which)
        if which == rt.ControllerButton.DPAD_LEFT then
            self._dpad_x = self._dpad_x + 1
        elseif which == rt.ControllerButton.DPAD_RIGHT then
            self._dpad_x = self._dpad_x - 1
        elseif which == rt.ControllerButton.DPAD_UP then
            self._dpad_y = self._dpad_y + 1
        elseif which == rt.ControllerButton.DPAD_DOWN then
            self._dpad_y = self._dpad_y - 1
        end
    end)

    self._digital_x, self._digital_y = 0, 0
    self._input:signal_connect(signal_handler, "pressed", function(_, which)
        if which == rt.InputAction.LEFT then
            self._digital_x = self._digital_x - 1
        elseif which == rt.InputAction.RIGHT then
            self._digital_x = self._digital_x + 1
        elseif which == rt.InputAction.UP then
            self._digital_y = self._digital_y - 1
        elseif which == rt.InputAction.DOWN then
            self._digital_y = self._digital_y + 1
        elseif which == rt.InputAction.SPRINT then
            self._sprint_down = true
        elseif which == rt.InputAction.JUMP then
            self._jump_down = true
        end
    end)

    self._input:signal_connect(signal_handler, "released", function(_, which)
        if which == rt.InputAction.LEFT then
            self._digital_x = self._digital_x + 1
        elseif which == rt.InputAction.RIGHT then
            self._digital_x = self._digital_x - 1
        elseif which == rt.InputAction.UP then
            self._digital_y = self._digital_y + 1
        elseif which == rt.InputAction.DOWN then
            self._digital_y = self._digital_y - 1
        elseif which == rt.InputAction.SPRINT then
            self._sprint_down = false
        elseif which == rt.InputAction.JUMP then
            self._jump_down = false
        end
    end)

    self._body_x, self._body_y = 0, 0
    self._body_velocity_x, self._body_velocity_y = 0, 0
    self._body_radius = rt.settings.player_input_smoothing.small_radius

    local new_band = function(radius, n_particles, distance_compliance, bending_compliance, home_compliance, collision_compliance)
        local data, draw_data = {}, {}
        local segment_length = 2 * radius * math.sin(math.pi / n_particles)
        local rest_angle = math.tau / n_particles
        local rest_angle_cos = math.cos(rest_angle)
        local rest_angle_sin = math.sin(rest_angle)

        for particle_i = 1, n_particles do
            local i = _particle_i_to_data_offset(particle_i)
            local angle = (particle_i - 1) / n_particles * math.tau
            local x = radius * math.cos(angle)
            local y = radius * math.sin(angle)

            data[i + _x_offset] = x
            data[i + _y_offset] = y
            data[i + _previous_x_offset] = x
            data[i + _previous_y_offset] = y
            data[i + _velocity_x_offset] = 0
            data[i + _velocity_y_offset] = 0
            data[i + _mass_offset] = 1
            data[i + _inverse_mass_offset] = 1
            data[i + _home_x_offset] = x
            data[i + _home_y_offset] = y
            data[i + _distance_lambda_offset] = 0
            data[i + _bending_lambda_offset] = 0
            data[i + _home_lambda_offset] = 0
            data[i + _collision_lambda_offset] = 0
            data[i + _bending_rest_angle_cos_offset] = rest_angle_cos
            data[i + _bending_rest_angle_sin_offset] = rest_angle_sin

            draw_data[2 * particle_i - 1] = x
            draw_data[2 * particle_i] = y
        end

        draw_data[2 * n_particles + 1] = draw_data[1]
        draw_data[2 * n_particles + 2] = draw_data[2]

        return {
            n_particles = n_particles,
            radius = radius,
            segment_length = segment_length,
            data = data,
            draw_data = draw_data,
            distance_compliance = distance_compliance or 0,
            apply_distance = distance_compliance ~= nil,
            bending_compliance = bending_compliance or 0,
            apply_bending = bending_compliance ~= nil,
            home_compliance = home_compliance or 0,
            apply_home = home_compliance ~= nil,
            collision_compliance = collision_compliance or 0,
            apply_collision = collision_compliance ~= nil
        }
    end

    local settings = rt.settings.player_input_smoothing

    self._control_band = new_band(
        settings.radius,
        settings.n_particles,
        settings.distance_compliance,
        settings.bending_compliance,
        settings.home_compliance,
        settings.collision_compliance
    )

    self._jump_band = new_band(
        settings.small_radius,
        settings.n_particles,
        settings.small_distance_compliance,
        settings.bending_compliance,
        settings.small_home_compliance,
        nil
    )

    self._sprint_band = new_band(
        settings.small_radius,
        settings.n_particles,
        settings.small_distance_compliance,
        settings.bending_compliance,
        settings.small_home_compliance,
        nil
    )
end

--- @brief
function rt.PlayerInputSmoothing:update(delta)
    local target_x, target_y

    local joystick_used = false
    if rt.InputManager:get_input_method() == rt.InputMethod.CONTROLLER then
        if math.magnitude(self._dpad_x, self._dpad_y) > math.eps then
            target_x, target_y = self._dpad_x, self._dpad_y
        else
            target_x, target_y = self._joystick_x, self._joystick_y
            joystick_used = true
        end
    else
        target_x, target_y = self._digital_x, self._digital_y
    end

    local target_magnitude = math.magnitude(target_x, target_y)
    if target_magnitude > 1 then
        target_x, target_y = math.normalize(target_x, target_y)
    end

    local settings = rt.settings.player_input_smoothing
    local is_moving_toward_origin = math.magnitude(target_x, target_y) < math.magnitude(self._body_x, self._body_y)

    local time_parameter
    if not joystick_used then
        time_parameter = ternary(is_moving_toward_origin,
            settings.time_to_decelerate,
            settings.time_to_accelerate
        )
    else
        time_parameter = ternary(is_moving_toward_origin,
            settings.joystick_time_to_decelerate,
            settings.joystick_time_to_accelerate
        )
    end

    time_parameter = math.max(time_parameter, math.eps)
    local omega = 4 / time_parameter
    local spring_constant = omega * omega
    local damping_coefficient = 2 * omega

    local acceleration_x = spring_constant * (target_x - self._body_x) - damping_coefficient * self._body_velocity_x
    local acceleration_y = spring_constant * (target_y - self._body_y) - damping_coefficient * self._body_velocity_y

    self._body_velocity_x = self._body_velocity_x + acceleration_x * delta
    self._body_velocity_y = self._body_velocity_y + acceleration_y * delta

    local next_body_x = self._body_x + self._body_velocity_x * delta
    local next_body_y = self._body_y + self._body_velocity_y * delta

    local crosses_target_x = (self._body_x - target_x) * (next_body_x - target_x) < 0
    local crosses_target_y = (self._body_y - target_y) * (next_body_y - target_y) < 0

    if crosses_target_x then
        next_body_x = target_x
        self._body_velocity_x = 0
    end
    if crosses_target_y then
        next_body_y = target_y
        self._body_velocity_y = 0
    end

    self._body_x = next_body_x
    self._body_y = next_body_y

    if math.abs(self._body_x) > 1 then
        self._body_x = math.sign(self._body_x)
    end

    if math.abs(self._body_y) > 1 then
        self._body_y = math.sign(self._body_y)
    end

    self:_update_band(self._control_band, delta, true)
    --self:_update_band(self._jump_band, delta, false)
    --self:_update_band(self._sprint_band, delta, false)
end

function rt.PlayerInputSmoothing:_update_band(band, delta, enforce_collision)
    if delta <= 0 then return end

    local smoothing_settings = rt.settings.player_input_smoothing
    local body_config = rt.settings.player_body.body_non_bubble_config or {}
    local soft_body_defaults = rt.settings.soft_body.default

    local damping = body_config.damping
    if damping == nil then damping = soft_body_defaults.damping end

    local n_sub_steps = smoothing_settings.n_sub_steps
    if n_sub_steps == nil then n_sub_steps = body_config.n_sub_steps end
    if n_sub_steps == nil then n_sub_steps = soft_body_defaults.n_sub_steps end

    local n_constraint_iterations = smoothing_settings.n_constraint_iterations
    if n_constraint_iterations == nil then n_constraint_iterations = body_config.n_constraint_iterations end
    if n_constraint_iterations == nil then n_constraint_iterations = soft_body_defaults.n_constraint_iterations end

    n_sub_steps = math.max(math.floor(n_sub_steps or 1), 1)
    n_constraint_iterations = math.max(math.floor(n_constraint_iterations or 1), 1)

    local sub_delta = delta / n_sub_steps
    local sub_delta_squared = sub_delta * sub_delta

    local distance_alpha = band.distance_compliance / sub_delta_squared
    local bending_alpha = band.bending_compliance / sub_delta_squared
    local home_alpha = band.home_compliance / sub_delta_squared
    local collision_alpha = band.collision_compliance / sub_delta_squared

    local collider_x = self._body_x * smoothing_settings.radius
    local collider_y = self._body_y * smoothing_settings.radius
    local collider_radius = smoothing_settings.small_radius
    local node_radius = smoothing_settings.line_width
    local minimum_collision_distance = collider_radius + node_radius

    local data = band.data
    local n_particles = band.n_particles
    local segment_length = band.segment_length

    local pre_solve = rt.SoftBody._pre_solve
    local post_solve = rt.SoftBody._post_solve
    local enforce_exact_distance = rt.SoftBody._enforce_exact_distance
    local enforce_bending = rt.SoftBody._enforce_bending

    for _ = 1, n_sub_steps do
        for particle_i = 1, n_particles do
            local i = _particle_i_to_data_offset(particle_i)
            local new_x, new_y, new_velocity_x, new_velocity_y, previous_x, previous_y = pre_solve(
                data[i + _x_offset],
                data[i + _y_offset],
                data[i + _velocity_x_offset],
                data[i + _velocity_y_offset],
                data[i + _inverse_mass_offset],
                0, 0,
                sub_delta
            )

            data[i + _x_offset] = new_x
            data[i + _y_offset] = new_y
            data[i + _velocity_x_offset] = new_velocity_x
            data[i + _velocity_y_offset] = new_velocity_y
            data[i + _previous_x_offset] = previous_x
            data[i + _previous_y_offset] = previous_y

            data[i + _distance_lambda_offset] = 0
            data[i + _bending_lambda_offset] = 0
            data[i + _home_lambda_offset] = 0
            data[i + _collision_lambda_offset] = 0
        end

        for _ = 1, n_constraint_iterations do
            if band.apply_bending then
                for particle_i = 1, n_particles do
                    local previous_i = (particle_i - 2) % n_particles + 1
                    local next_i = particle_i % n_particles + 1
                    local previous = _particle_i_to_data_offset(previous_i)
                    local current = _particle_i_to_data_offset(particle_i)
                    local next = _particle_i_to_data_offset(next_i)

                    local ax, ay = data[previous + _x_offset], data[previous + _y_offset]
                    local bx, by = data[current + _x_offset], data[current + _y_offset]
                    local cx, cy = data[next + _x_offset], data[next + _y_offset]

                    local correction_ax, correction_ay,
                    correction_bx, correction_by,
                    correction_cx, correction_cy,
                    lambda_new = enforce_bending(
                        ax, ay,
                        bx, by,
                        cx, cy,
                        data[previous + _inverse_mass_offset],
                        data[current + _inverse_mass_offset],
                        data[next + _inverse_mass_offset],
                        data[current + _bending_rest_angle_cos_offset],
                        data[current + _bending_rest_angle_sin_offset],
                        bending_alpha,
                        data[current + _bending_lambda_offset]
                    )

                    data[previous + _x_offset] = data[previous + _x_offset] + correction_ax
                    data[previous + _y_offset] = data[previous + _y_offset] + correction_ay
                    data[current + _x_offset] = data[current + _x_offset] + correction_bx
                    data[current + _y_offset] = data[current + _y_offset] + correction_by
                    data[next + _x_offset] = data[next + _x_offset] + correction_cx
                    data[next + _y_offset] = data[next + _y_offset] + correction_cy
                    data[current + _bending_lambda_offset] = lambda_new
                end
            end

            if band.apply_distance then
                for particle_i = 1, n_particles do
                    local next_i = particle_i % n_particles + 1
                    local a = _particle_i_to_data_offset(particle_i)
                    local b = _particle_i_to_data_offset(next_i)

                    local ax, ay = data[a + _x_offset], data[a + _y_offset]
                    local bx, by = data[b + _x_offset], data[b + _y_offset]
                    local correction_ax, correction_ay,
                    correction_bx, correction_by,
                    lambda_new = enforce_exact_distance(
                        ax, ay, bx, by,
                        data[a + _inverse_mass_offset],
                        data[b + _inverse_mass_offset],
                        segment_length,
                        distance_alpha,
                        data[a + _distance_lambda_offset]
                    )

                    data[a + _x_offset] = ax + correction_ax
                    data[a + _y_offset] = ay + correction_ay
                    data[b + _x_offset] = bx + correction_bx
                    data[b + _y_offset] = by + correction_by
                    data[a + _distance_lambda_offset] = lambda_new
                end
            end

            if band.apply_home then
                for particle_i = 1, n_particles do
                    local i = _particle_i_to_data_offset(particle_i)
                    local home_x = data[i + _home_x_offset]
                    local home_y = data[i + _home_y_offset]
                    local position_x = data[i + _x_offset]
                    local position_y = data[i + _y_offset]

                    local _, _, correction_x, correction_y, lambda_new = enforce_exact_distance(
                        home_x, home_y,
                        position_x, position_y,
                        0,
                        data[i + _inverse_mass_offset],
                        0,
                        home_alpha,
                        data[i + _home_lambda_offset]
                    )

                    data[i + _x_offset] = position_x + correction_x
                    data[i + _y_offset] = position_y + correction_y
                    data[i + _home_lambda_offset] = lambda_new
                end
            end

            if enforce_collision and band.apply_collision then
                for particle_i = 1, n_particles do
                    local i = _particle_i_to_data_offset(particle_i)
                    local position_x = data[i + _x_offset]
                    local position_y = data[i + _y_offset]
                    local dx = position_x - collider_x
                    local dy = position_y - collider_y
                    local distance = math.magnitude(dx, dy)

                    if distance < minimum_collision_distance then
                        local anchor_x, anchor_y = collider_x, collider_y
                        if distance < math.eps then
                            local normal_x = data[i + _home_x_offset] - collider_x
                            local normal_y = data[i + _home_y_offset] - collider_y
                            local normal_length = math.magnitude(normal_x, normal_y)

                            if normal_length < math.eps then
                                local angle = (particle_i - 1) / n_particles * math.tau
                                normal_x, normal_y = math.cos(angle), math.sin(angle)
                            else
                                normal_x, normal_y = normal_x / normal_length, normal_y / normal_length
                            end

                            anchor_x = collider_x - normal_x * (2 * math.eps)
                            anchor_y = collider_y - normal_y * (2 * math.eps)
                        end

                        local _, _, correction_x, correction_y, lambda_new = enforce_exact_distance(
                            anchor_x, anchor_y,
                            position_x, position_y,
                            0,
                            data[i + _inverse_mass_offset],
                            minimum_collision_distance,
                            collision_alpha,
                            data[i + _collision_lambda_offset]
                        )

                        data[i + _x_offset] = position_x + correction_x
                        data[i + _y_offset] = position_y + correction_y
                        data[i + _collision_lambda_offset] = lambda_new
                    else
                        data[i + _collision_lambda_offset] = 0
                    end
                end
            end
        end

        for particle_i = 1, n_particles do
            local i = _particle_i_to_data_offset(particle_i)
            data[i + _velocity_x_offset], data[i + _velocity_y_offset] = post_solve(
                data[i + _x_offset],
                data[i + _y_offset],
                data[i + _previous_x_offset],
                data[i + _previous_y_offset],
                damping,
                sub_delta
            )
        end
    end

    local draw_i = 1
    for particle_i = 1, n_particles do
        local i = _particle_i_to_data_offset(particle_i)
        band.draw_data[draw_i] = data[i + _x_offset]
        band.draw_data[draw_i + 1] = data[i + _y_offset]
        draw_i = draw_i + 2
    end

    band.draw_data[draw_i] = band.draw_data[1]
    band.draw_data[draw_i + 1] = band.draw_data[2]
end

--- @brief
function rt.PlayerInputSmoothing:_stretch_band(band)
    local data = band.data
    local stretch_amount = 5

    for particle_i = 1, band.n_particles do
        local i = _particle_i_to_data_offset(particle_i)
        local nx, ny = math.normalize(data[i + _home_x_offset], data[i + _home_y_offset])
        local new_x = nx * (band.radius + stretch_amount)
        local new_y = ny * (band.radius + stretch_amount)

        data[i + _x_offset] = new_x
        data[i + _y_offset] = new_y
        data[i + _previous_x_offset] = new_x
        data[i + _previous_y_offset] = new_y
        data[i + _velocity_x_offset] = -nx * data[i + _velocity_x_offset]
        data[i + _velocity_y_offset] = -ny * data[i + _velocity_y_offset]
        data[i + _distance_lambda_offset] = 0
        data[i + _bending_lambda_offset] = 0
        data[i + _collision_lambda_offset] = 0
        data[i + _home_lambda_offset] = 0
    end
end

--- @brief
function rt.PlayerInputSmoothing:get_magnitude()
    return self._body_x, self._body_y
end

function rt.PlayerInputSmoothing:draw(center_x, center_y)
    local radius = rt.settings.player_input_smoothing.radius
    local small_radius = rt.settings.player_input_smoothing.small_radius
    local line_width = rt.settings.player_input_smoothing.line_width

    love.graphics.push("all")
    local margin = math.max((small_radius + line_width) / 2, 2 * rt.SceneManager:get_margin_unit())

    love.graphics.setLineWidth(line_width)
    love.graphics.setLineStyle("rough")
    love.graphics.setLineJoin("bevel")
    love.graphics.setColor(1, 1, 1, 0.25 * select(4, love.graphics.getColor()))

    if self._small_outline == nil or self._small_outline_radius ~= small_radius then
        local vertices = {}
        local n_vertices = 32
        for i = 1, n_vertices + 1 do
            local angle = (i - 1) / n_vertices * math.tau
            table.insert(vertices, math.cos(angle) * small_radius)
            table.insert(vertices, math.sin(angle) * small_radius)
        end
        self._small_outline = vertices
        self._small_outline_radius = small_radius
    end

    local body_screen_x = center_x + self._body_x * radius
    local body_screen_y = center_y + self._body_y * radius

    local target_x, target_y
    if rt.InputManager:get_input_method() == rt.InputMethod.CONTROLLER then
        if math.magnitude(self._dpad_x, self._dpad_y) > math.eps then
            target_x, target_y = self._dpad_x, self._dpad_y
        else
            target_x, target_y = self._joystick_x, self._joystick_y
        end
    else
        target_x, target_y = self._digital_x, self._digital_y
    end

    target_x, target_y = math.normalize(target_x, target_y)

    local has_target = math.magnitude(target_x, target_y) > math.eps
    local target_screen_x, target_screen_y

    if has_target then
        target_screen_x = center_x + target_x * radius
        target_screen_y = center_y + target_y * radius
    else
        target_screen_x = center_x
        target_screen_y = center_y
    end

    love.graphics.push()
    love.graphics.translate(center_x, center_y)
    love.graphics.line(self._control_band.draw_data)
    love.graphics.pop()

    love.graphics.circle("fill", body_screen_x, body_screen_y, small_radius)

    love.graphics.push()
    love.graphics.translate(body_screen_x, body_screen_y)
    love.graphics.line(self._small_outline)
    love.graphics.pop()

    local offset_x = radius + small_radius
    local offset_y = radius - small_radius

    love.graphics.push()
    love.graphics.translate(center_x + offset_x, center_y + offset_y)
    if self._sprint_down then
        love.graphics.circle("fill", 0, 0, small_radius)
    end
    love.graphics.line(self._sprint_band.draw_data)
    love.graphics.pop()

    love.graphics.push()
    love.graphics.translate(
        center_x + offset_x + 2 * small_radius + 2 * line_width,
        center_y + offset_y
    )
    if self._jump_down then
        love.graphics.circle("fill", 0, 0, small_radius)
    end
    love.graphics.line(self._jump_band.draw_data)
    love.graphics.pop()

    love.graphics.pop()
end
