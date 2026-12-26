rt.settings.cellular_automata = {
    bind_texture_format = rt.TextureFormat.RGBA8,
    swap_texture_format = rt.TextureFormat.RGBA16,
    n_sub_steps = 4
}

--- @class rt.CellularAutomata
rt.CellularAutomata = meta.class("CellularAutomata")

--- @brief
function rt.CellularAutomata:instantiate(...)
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
        self._swap_a_texture,
        self._swap_b_texture,
        self._draw_shader,
        self._step_shader,
        self._draw_mesh
    )

    local settings = rt.settings.cellular_automata
    self._bind_texture = rt.RenderTexture(width, height, {
        is_compute = true,
        format = settings.bind_texture_format
    })

    self._swap_a_texture = rt.RenderTexture(width, height, {
        is_compute = true,
        format = settings.swap_texture_format
    })

    self._swap_b_texture = rt.RenderTexture(width, height, {
        is_compute = true,
        format = settings.swap_texture_format
    })

    local group_size = 16
    local to_glsl = rt.graphics.texture_format_to_glsl_identifier

    self._draw_shader = rt.Shader("common/cellular_automata_draw.glsl")
    self._step_shader = rt.ComputeShader("common/cellular_automata_compute.glsl", {
        WORK_GROUP_SIZE_X = group_size,
        WORK_GROUP_SIZE_Y = group_size,
        WORK_GROUP_SIZE_Z = 1,
        BIND_TEXTURE_FORMAT = to_glsl(settings.bind_texture_format),
        SWAP_TEXTURE_FORMAT = to_glsl(settings.swap_texture_format)
    })

    self._draw_mesh = rt.MeshRectangle(0, 0, width, height)
    self._draw_mesh:set_texture(self._bind_texture)

    self._which_swap = true -- true: b -> a, false: a -> b
    self._dispatch_x = math.ceil(width / group_size)
    self._dispatch_y = math.ceil(height / group_size)
end

--- @brief
function rt.CellularAutomata:update(delta)
    local n_sub_steps = rt.settings.cellular_automata.n_sub_steps
    local sub_dt = delta / n_sub_steps

    local shader = self._step_shader
    for _ = 1, n_sub_steps do
        shader:send("delta", sub_dt)
        shader:send("bind_texture", self._bind_texture)

        if self._which_swap then
            shader:send("input_texture", self._swap_a_texture)
            shader:send("output_texture", self._swap_b_texture)
            self._which_swap = not self._which_swap
        end

        shader:dispatch(self._dispatch_x, self._dispatch_y, 1)
    end

end

--- @brief
function rt.CellularAutomata:draw()
    local shader = self._draw_shader
    shader:bind()
    shader:send("bind_texture", self._bind_texture)

    if self._which_swap == true then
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
    return self._swap_a_texture:get_width()
end

--- @brief
function rt.CellularAutomata:get_height()
    return self._swap_b_texture:get_height()
end

--- @brief
function rt.CellularAutomata:clear()
    for texture in range(
        self._swap_a_texture,
        self._swap_b_texture
    ) do
        texture:bind()
        love.graphics.clear(0, 0, 0, 0)
        texture:unbind()
    end
end