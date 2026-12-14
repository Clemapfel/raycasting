require "common.shader"
require "common.mesh"

rt.settings.overworld.hitbox = {
    collision_group = b2.CollisionGroup.GROUP_10,
    sticky_outline_width = 1.5,
    slippery_outline_width = 1.5,
    render_priority = -1
}

--- @class ow.Hitbox
--- @types Polygon, Rectangle, Ellipse
ow.Hitbox = meta.class("Hitbox")

--- @class ow.SlipperyHitbox
--- @types Polygon, Rectangle, Ellipse
ow.SlipperyHitbox = function(object, stage, scene)
    object.properties[b2.Tag.SLIPPERY] = true
    return ow.Hitbox(object, stage, scene)
end

--- @class ow.SlipperyHitbox
--- @types Polygon, Rectangle, Ellipse
ow.StickyHitbox = function(object, stage, scene)
    object.properties[b2.Tag.SLIPPERY] = false
    return ow.Hitbox(object, stage, scene)
end

local schema = meta.schema({
    slippery = mt.Optional(ow.Boolean),
    sticky = mt.Optional(ow.Boolean),
    unjumpable = mt.Optional(ow.Boolean),
    unwalkable = mt.Optional(ow.Boolean),
    friction = mt.Optional(ow.Number),
    outline_color = mt.Optional(ow.Number),
    filter = mt.Optional(ow.String)
})
-- manually batched
ow.Hitbox._slippery_collision_tris = {}
ow.Hitbox._slipper_mesh_tris = {}
ow.Hitbox._slippery_mesh = nil
ow.Hitbox._slippery_contours = {}

ow.Hitbox._sticky_mesh_tris = {}
ow.Hitbox._sticky_collision_tris = {}
ow.Hitbox._sticky_mesh = nil
ow.Hitbox._sticky_contours = {}

ow.Hitbox._initialized = false

--- @brief
function ow.Hitbox:instantiate(object, stage, scene)
    object:validate_schema(schema, ow.ShapeType.NOT_A_POINT)

    self._body = object:create_physics_body(stage:get_physics_world())

    for property in range(
        b2.Tag.SLIPPERY,
        b2.Tag.STICKY,
        b2.Tag.UNJUMPABLE,
        b2.Tag.UNWALKABLE
    ) do
        if object:get_boolean(property) then
            self._body:add_tag(property)
        end
    end

    if self._body:has_tag(b2.Tag.SLIPPERY) then
        self._body:add_tag(b2.Tag.NO_BLOOD)
    end

    self._body:add_tag(b2.Tag.HITBOX, b2.Tag.BODY_STENCIL, b2.Tag.USE_LIGHTING)

    local friction = object:get_number("friction")

    if friction == nil then
        if self._body:has_tag(b2.Tag.SLIPPERY) then
            friction = 0
        else
            friction = 0
        end
    end
    self._body:set_friction(friction or -1)
    self._body:set_use_continuous_collision(true)
    self._body:set_user_data(self)

    local _, tris = object:create_mesh()

    self._contour = object:create_contour():close()
    self._stage = stage

    local contour = self._contour:get_vertices()
    if self._body:has_tag(b2.Tag.SLIPPERY) then
        for tri in values(tris) do
            table.insert(ow.Hitbox._slippery_mesh_tris, tri)
            table.insert(ow.Hitbox._slippery_collision_tris, tri)
        end

        table.insert(ow.Hitbox._slippery_contours, contour)
        self._color = rt.Palette.SLIPPERY_OUTLINE
        self._outline_width = rt.settings.overworld.hitbox.slippery_outline_width
        self._render_priority = -3
    else
        for tri in values(tris) do
            table.insert(ow.Hitbox._sticky_mesh_tris, tri)
            table.insert(ow.Hitbox._sticky_collision_tris, tri)
        end

        table.insert(ow.Hitbox._sticky_contours, contour)
        self._color = rt.Palette.STICKY_OUTLINE
        self._outline_width = rt.settings.overworld.hitbox.sticky_outline_width
        self._render_priority = -2
    end

    local brightness = object:get_number("outline_color")
    if brightness ~= nil then
        self._color = rt.RGBA(
            self._color.r * brightness,
            self._color.g * brightness,
            self._color.b * brightness,
            self._color.a
        )
    end

    local id_to_group = {
        [1] = b2.CollisionGroup.GROUP_01,
        [2] = b2.CollisionGroup.GROUP_02,
        [3] = b2.CollisionGroup.GROUP_03,
        [4] = b2.CollisionGroup.GROUP_04,
        [5] = b2.CollisionGroup.GROUP_05,
        [6] = b2.CollisionGroup.GROUP_06,
        [7] = b2.CollisionGroup.GROUP_07,
        [8] = b2.CollisionGroup.GROUP_08,
        [9] = b2.CollisionGroup.GROUP_09,
        [10] = b2.CollisionGroup.GROUP_10,
        [11] = b2.CollisionGroup.GROUP_11,
        [12] = b2.CollisionGroup.GROUP_12,
        [13] = b2.CollisionGroup.GROUP_13,
        [14] = b2.CollisionGroup.GROUP_14,
        [15] = b2.CollisionGroup.GROUP_15,
        [16] = b2.CollisionGroup.GROUP_16
    }

    local filter = object:get_number("filter")
    if filter ~= nil then
        local group = id_to_group[filter]
        if group == nil then
            rt.error("In ow.Hitbox.instantiate: object `" .. object:get_id(), "` in stage `", stage:get_id(), "` property `filter` expects number between 1 and 16")
        end
        self._body:set_collides_with(bit.bnot(group))
    end

    self._body:set_collision_group(rt.settings.overworld.hitbox.collision_group)
end

--- @brief
function ow.Hitbox:get_contour()
    return self._contour
end

--- @brief
function ow.Hitbox:get_contour_type()
    return ow.ContourType.STATIC
end

--- @brief
function ow.Hitbox:get_contour_tags()
    if self._body:has_tag(b2.Tag.SLIPPERY) then
        return ow.ContourTag.PLAYER_COLLISION, ow.ContourTag.MIRROR, ow.ContourTag.CAST_SHADOW
    else
        return ow.ContourTag.PLAYER_COLLISION, ow.ContourTag.PAINT, ow.ContourTag.CAST_SHADOW
    end
end

--- @brief
function ow.Hitbox:reinitialize()
    ow.Hitbox._slippery_mesh_tris = {}
    ow.Hitbox._slippery_collision_tris = {}

    if #ow.Hitbox._slippery_mesh_tris > 0 then
        ow.Hitbox._slippery_mesh:release()
    end
    ow.Hitbox._slippery_mesh = nil

    ow.Hitbox._sticky_mesh_tris = {}
    ow.Hitbox._sticky_collision_tris = {}

    if #ow.Hitbox._sticky_mesh_tris > 0 then
        ow.Hitbox._sticky_mesh:release()
    end
    ow.Hitbox._sticky_mesh = nil

    ow.Hitbox._initialized = false
end

local _initialize = function()
    if ow.Hitbox._initialized ~= true then
        local format = { {location = 0, name = rt.VertexAttribute.POSITION, format = "floatvec2"} }
        local mode, usage = rt.MeshDrawMode.TRIANGLES, rt.GraphicsBufferUsage.STATIC

        if #ow.Hitbox._sticky_mesh_tris > 0 then
            local sticky_data = {}
            for tri in values(ow.Hitbox._sticky_mesh_tris) do
                table.insert(sticky_data, { tri[1], tri[2] })
                table.insert(sticky_data, { tri[3], tri[4] })
                table.insert(sticky_data, { tri[5], tri[6] })
            end
            ow.Hitbox._sticky_mesh = love.graphics.newMesh(format, sticky_data, mode, usage)
        end

        if #ow.Hitbox._slippery_mesh_tris > 0 then
            local slippery_data = {}
            for tri in values(ow.Hitbox._slippery_mesh_tris) do
                table.insert(slippery_data, { tri[1], tri[2] })
                table.insert(slippery_data, { tri[3], tri[4] })
                table.insert(slippery_data, { tri[5], tri[6] })
            end
            ow.Hitbox._slippery_mesh = love.graphics.newMesh(format, slippery_data, mode, usage)
        end

        ow.Hitbox._initialized = #ow.Hitbox._sticky_mesh_tris > 0 or #ow.Hitbox._slippery_mesh_tris > 0
    end

    return ow.Hitbox._initialized
end

--- @brief
function ow.Hitbox:get_render_priority()
    return self._render_priority
end

--- @brief
function ow.Hitbox:draw()
    if not self._stage:get_is_body_visible(self._body) then return end

    love.graphics.setLineWidth(self._outline_width)
    love.graphics.setLineJoin("bevel")
    self._color:bind()
    self._contour:draw()
end

--- @brief
function ow.Hitbox:draw_stencil()
    self._body:draw()
end

--- @brief
function ow.Hitbox:draw_base()
    if not _initialize() then return end

    if #ow.Hitbox._slippery_mesh_tris > 0 then
        rt.Palette.SLIPPERY:bind()
        love.graphics.draw(ow.Hitbox._slippery_mesh)
    end

    if #ow.Hitbox._sticky_mesh_tris > 0 then
        rt.Palette.STICKY:bind()
        love.graphics.draw(ow.Hitbox._sticky_mesh)
    end
end

--- @brief
function ow.Hitbox:draw_outline()
    if not _initialize() then return end
    -- noop, handled in individual draw
end

--- @brief
function ow.Hitbox:draw_mask(sticky, slippery)
    if sticky == nil then sticky = true end
    if slippery == nil then slippery = true end

    if not _initialize() then return end

    love.graphics.setColor(1, 1, 1, 1)
    if slippery == true and #ow.Hitbox._slippery_mesh_tris > 0 then
        love.graphics.draw(ow.Hitbox._slippery_mesh)
    end

    if sticky == true and #ow.Hitbox._sticky_mesh_tris > 0 then
        love.graphics.draw(ow.Hitbox._sticky_mesh)
    end
end

--- @brief
function ow.Hitbox:get_mesh_tris(sticky, slippery)
    if sticky == nil then sticky = true end
    if slippery == nil then slippery = true end

    local tris = {}

    if sticky == true then
        for tri in values(ow.Hitbox._sticky_mesh_tris) do
            table.insert(tris, tri)
        end
    end

    if slippery == true then
        for tri in values(ow.Hitbox._slippery_mesh_tris) do
            table.insert(tris, tri)
        end
    end

    return tris
end

--- @brief
function ow.Hitbox:get_collision_tris(sticky, slippery)
    if sticky == nil then sticky = true end
    if slippery == nil then slippery = true end

    local tris = {}

    if sticky == true then
        for tri in values(ow.Hitbox._sticky_collision_tris) do
            table.insert(tris, tri)
        end
    end

    if slippery == true then
        for tri in values(ow.Hitbox._slippery_collision_tris) do
            table.insert(tris, tri)
        end
    end

    return tris
end

--- @brief
function ow.Hitbox:get_contours(sticky, slippery)
    if sticky == nil then sticky = true end
    if slippery == nil then slippery = true end

    local contours = {}

    if sticky == true then
        for contour in values(ow.Hitbox._sticky_contours) do
            table.insert(contours, contour)
        end
    end

    if slippery == true then
        for contour in values(ow.Hitbox._slippery_contours) do
            table.insert(contours, contour)
        end
    end

    return contours
end

--- @brief
function ow.Hitbox:get_is_visible()
    return self._stage:get_is_visible(self._body)
end
