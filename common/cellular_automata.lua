rt.settings.cellular_automata = {
    bind_texture_format = rt.TextureFormat.RGBA8,
    swap_texture_format = rt.TextureFormat.RGBA16F,
    state_texture_format = rt.TextureFormat.RGBA32F,
    steps_per_second = 5,
    max_steps_per_update = 4
}

--- @class rt.CellularAutomata
rt.CellularAutomata = meta.class("CellularAutomata")

--- @brief
function rt.CellularAutomata:instantiate(n_columns, n_rows, ...)
    meta.typecheck(n_columns, mt.Number, n_rows, mt.Number)
    assert(n_rows >= 1 and n_columns >= 1, "rt.CellularAutomata: cell count has to be at least 1x1")

    self._n_rows = math.floor(n_rows)
    self._n_columns = math.floor(n_columns)
    self._elapsed = 0

    self:reformat(...)
end

--- @brief
function rt.CellularAutomata:reformat(x_or_aabb, y, width, height)
    local x
    if meta.isa(x_or_aabb, rt.AABB) then
        meta.typecheck(x_or_aabb, rt.AABB, y, mt.Nil, width, mt.Nil, height, mt.Nil)
        x, y, width, height = x_or_aabb:unpack()
    else
        meta.typecheck(x_or_aabb, mt.Number, y, mt.Number, width, mt.Number, height, mt.Number)
        x, y, width, height = x_or_aabb, y, width, height
    end

    free(
        self._bind_texture,
        self._draw_shader,
        self._step_shader,
        self._draw_mesh
    )

    local settings = rt.settings.cellular_automata
    assert(settings.steps_per_second > 0, "rt.CellularAutomata: steps_per_second must be positive")
    assert(settings.max_steps_per_update >= 1, "rt.CellularAutomata: max_steps_per_update must be at least 1")

    self._bind_texture = rt.RenderTexture(width, height, {
        is_compute = true,
        format = settings.bind_texture_format
    })

    -- Keep this value in sync with the compute shader's local_size_x/y defines.
    local group_size = 16
    local to_glsl = rt.graphics.texture_format_to_glsl_identifier

    self._draw_shader = rt.Shader("common/cellular_automata_draw.glsl")
    self._step_shader = rt.ComputeShader("common/cellular_automata_compute.glsl", {
        WORK_GROUP_SIZE_X = group_size,
        WORK_GROUP_SIZE_Y = group_size,
        WORK_GROUP_SIZE_Z = 1,
        BIND_TEXTURE_FORMAT = to_glsl(settings.bind_texture_format),
        SWAP_TEXTURE_FORMAT = to_glsl(settings.swap_texture_format),
        STATE_TEXTURE_FORMAT = to_glsl(settings.state_texture_format)
    })

    self._draw_mesh = rt.MeshRectangle(0, 0, width, height)
    self._draw_mesh:set_texture(self._bind_texture)

    self._group_size = group_size
    self._dispatch_x = 0
    self._dispatch_y = 0
    self._which_swap = true -- true: a -> b, false: b -> a
    self._generation = 0

    self:_allocate_swap_textures()
end

--- @brief (re)create the simulation textures, resets the simulation
function rt.CellularAutomata:_allocate_swap_textures()
    local settings = rt.settings.cellular_automata
    local width, height = self._n_columns, self._n_rows

    assert(width >= 1 and height >= 1, "rt.CellularAutomata: simulation dimensions must be positive")

    free(
        self._swap_a_texture,
        self._swap_b_texture,
        self._state_a_texture,
        self._state_b_texture
    )

    self._swap_a_texture = rt.RenderTexture(width, height, {
        is_compute = true,
        format = settings.swap_texture_format
    })

    self._swap_b_texture = rt.RenderTexture(width, height, {
        is_compute = true,
        format = settings.swap_texture_format
    })

    self._state_a_texture = rt.RenderTexture(width, height, {
        is_compute = true,
        format = settings.state_texture_format
    })

    self._state_b_texture = rt.RenderTexture(width, height, {
        is_compute = true,
        format = settings.state_texture_format
    })

    -- Dispatch sizes are workgroup counts, not pixel counts.
    self._dispatch_x = math.ceil(width / self._group_size)
    self._dispatch_y = math.ceil(height / self._group_size)

    for texture in range(self._swap_a_texture, self._swap_b_texture, self._bind_texture) do
        texture:set_wrap_mode(rt.TextureWrapMode.REPEAT)
        texture:set_scale_mode(rt.TextureScaleMode.LINEAR)
    end

    self:clear()
end

--- @brief submit one compute pass and keep both ping-pong pairs in sync
function rt.CellularAutomata:_dispatch(advance_generation, initialize_visual, delta_time)
    local input, output = self._swap_a_texture, self._swap_b_texture
    local input_state, output_state = self._state_a_texture, self._state_b_texture

    if not self._which_swap then
        input, output = output, input
        input_state, output_state = output_state, input_state
    end

    local shader = self._step_shader
    shader:send("input_texture", input)
    shader:send("output_texture", output)
    shader:send("input_state_texture", input_state)
    shader:send("output_state_texture", output_state)
    shader:send("generation", self._generation)
    shader:send("advance_generation", advance_generation)
    shader:send("initialize_visual", initialize_visual)
    shader:send("delta_time", delta_time)
    shader:dispatch(self._dispatch_x, self._dispatch_y, 1)

    -- Swap after submitting the dispatch; the output becomes the next input.
    self._which_swap = not self._which_swap
    if advance_generation then
        self._generation = self._generation + 1
    end
    if initialize_visual then
        self._visual_initialized = true
    end
end

--- @brief advance the automaton at a fixed rate and interpolate once per frame
function rt.CellularAutomata:update(delta)
    local settings = rt.settings.cellular_automata
    local steps_per_second = settings.steps_per_second
    local max_steps_per_update = math.floor(settings.max_steps_per_update)

    self._elapsed = self._elapsed + delta

    assert(steps_per_second > 0, "rt.CellularAutomata: steps_per_second must be positive")
    assert(max_steps_per_update >= 1, "rt.CellularAutomata: max_steps_per_update must be at least 1")

    -- delta is frame time in seconds. simulation generations use a fixed interval.
    local frame_delta = math.max(delta, 0)
    local step_interval = 1 / steps_per_second
    self._step_accumulator = self._step_accumulator + frame_delta

    local available_steps = math.floor((self._step_accumulator + 1e-8) / step_interval)
    local n_steps = math.min(available_steps, max_steps_per_update)

    -- Retain unprocessed time instead of silently dropping generations on slow frames.
    self._step_accumulator = math.max(
        self._step_accumulator - n_steps * step_interval,
        0
    )

    -- Catch up the discrete automaton without advancing visual easing multiple times.
    for _ = 1, n_steps do
        self:_dispatch(true, not self._visual_initialized, 0.0)
    end

    -- Always dispatch once per rendered frame, even when no generation is due.
    -- This keeps visual interpolation moving and copies state through the ping-pong pair.
    self:_dispatch(false, not self._visual_initialized, frame_delta)
end

--- @brief set the size of the simulation grid, resets the simulation
function rt.CellularAutomata:set_cell_count(n_rows, n_columns)
    meta.typecheck(n_rows, mt.Number, n_columns, mt.Number)
    assert(n_rows >= 1 and n_columns >= 1, "rt.CellularAutomata: cell count has to be at least 1x1")

    self._n_rows = math.floor(n_rows)
    self._n_columns = math.floor(n_columns)
    self:_allocate_swap_textures()
end

--- @brief reset the visual and simulation state
function rt.CellularAutomata:clear()
    self._which_swap = true
    self._generation = 0
    self._step_accumulator = 0
    self._visual_initialized = false

    -- Generation zero reconstructs the initial state, so the state textures
    -- do not need to be cleared before the first dispatch.
    -- Swap textures hold visual channels; blue starts at one and alpha at zero.
    for texture in range(self._swap_a_texture, self._swap_b_texture) do
        texture:bind()
        love.graphics.clear(0, 0, 1, 0)
        texture:unbind()
    end

    self._elapsed = 0
end

--- @brief
function rt.CellularAutomata:draw()
    local shader = self._draw_shader
    shader:bind()
    shader:send("bind_texture", self._bind_texture)
    shader:send("elapsed", self._elapsed)
    shader:send("use_toast", love.keyboard.isDown(rt.KeyboardKey.Q))

    if self._which_swap then
        shader:send("swap_texture", self._swap_a_texture)
    else
        shader:send("swap_texture", self._swap_b_texture)
    end

    self._draw_mesh:draw()
    shader:unbind()
end

--- @brief
function rt.CellularAutomata:recompile()
    self._step_shader:recompile()
    self._draw_shader:recompile()
end

--- @brief
function rt.CellularAutomata:bind()
    self._bind_texture:bind()
end

--- @brief
function rt.CellularAutomata:unbind()
    self._bind_texture:unbind()
end

--- @brief
function rt.CellularAutomata:get_width()
    return self._bind_texture:get_width()
end

--- @brief
function rt.CellularAutomata:get_height()
    return self._bind_texture:get_height()
end

--- @brief size of the simulation grid, returns n_rows, n_columns
function rt.CellularAutomata:get_cell_count()
    return self._n_rows, self._n_columns
end
