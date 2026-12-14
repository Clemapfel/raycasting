require "common.path"
require "overworld.normal_map"
require "overworld.shadow_cast"

rt.settings.overworld.moving_hitbox = {
    default_velocity = 100, -- px per second
}

--- @class ow.MovableHitbox
--- @types Polygon, Rectangle
--- @field velocity Number?
--- @field target ow.MovableHitboxTarget! pointer to path
ow.MovableHitbox = meta.class("MovableHitbox", ow.SolidMovableObject)

--- @class ow.SlipperyMovableHitbox
--- @types Polygon, Rectangle, Ellipse
ow.SlipperyMovableHitbox = function(object, stage, scene)
    object.properties[b2.Tag.SLIPPERY] = true
    return ow.MovableHitbox(object, stage, scene)
end

local schema = meta.schema({
    slippery = mt.Optional(ow.Boolean),
    sticky = mt.Optional(ow.Boolean),
    unjumpable = mt.Optional(ow.Boolean),
    unwalkable = mt.Optional(ow.Boolean)
})

ow.MovableHitbox._slippery_hitboxes = {}
ow.MovableHitbox._sticky_hitboxes = {}

--- @brief
function ow.MovableHitbox:instantiate(object, stage, scene)
    object:validate_schema(schema, ow.ShapeType.NOT_A_POINT)

    self._scene = scene
    self._stage = stage
    self._world = self._stage:get_physics_world()

    self._body = object:create_physics_body(self._world)
    self._body:set_collision_group(bit.bor(
        rt.settings.overworld.hitbox.collision_group
    ))

    self._body:set_use_continuous_collision(true)
    self._start_x, self._start_y = self._body:get_position()
    self._elapsed = 0
    self._visible_segments = {}

    -- match tags from ow.Hitbox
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
    self._body:add_tag(b2.Tag.HITBOX, b2.Tag.STENCIL)
    self._body:add_tag(b2.Tag.USE_LIGHTING)

    free(self._mesh)
    local mesh, tris = object:create_mesh(true) -- translate to origin
    self._mesh = mesh
    self._tris = tris
    self._contour = object:create_contour(true):close()

    -- graphics
    self._normal_map = ow.NormalMap(
        object:get_id(), -- id for caching
        function() return self._tris end, -- get triangles
        function() self._mesh:draw() end -- draw mask
    )

    self._is_slippery = object:get_boolean(b2.Tag.SLIPPERY)
    if self._is_slippery == nil then self._is_slippery = false end

    self._is_slippery = object:get_boolean(b2.Tag.SLIPPERY)
    if self._is_slippery == nil then self._is_slippery = false end

    local hitboxes
    if self._is_slippery then
        hitboxes = ow.MovableHitbox._slippery_hitboxes
    else
        hitboxes = ow.MovableHitbox._sticky_hitboxes
    end

    table.insert(hitboxes, self)
end

local dt = math.eps * 10e2

--- @brief
function ow.MovableHitbox:draw(priority)
    if not self:get_is_visible() then return end

    local offset_x, offset_y = self._body:get_position()
    if self._normal_map:get_is_done() then
        self._normal_map:set_offset(offset_x, offset_y)
    end

    love.graphics.push()
    love.graphics.translate(offset_x, offset_y)

    if self._is_slippery then
        rt.Palette.SLIPPERY:bind()
    else
        rt.Palette.STICKY:bind()
    end
    self._mesh:draw()

    if self._is_slippery then
        rt.Palette.SLIPPERY_OUTLINE:bind()
        love.graphics.setLineWidth(rt.settings.overworld.hitbox.slippery_outline_width)
    else
        rt.Palette.STICKY_OUTLINE:bind()
        love.graphics.setLineWidth(rt.settings.overworld.hitbox.sticky_outline_width)
    end

    love.graphics.setLineJoin("bevel")
    self._contour:draw()

    love.graphics.pop()

    if self._normal_map:get_is_done() then
        local camera = self._scene:get_camera()
        self._normal_map:draw_shadow(camera)
        self._normal_map:draw_light(camera)
    end
end

--- @brief
function ow.MovableHitbox:draw_bloom()
    if not self:get_is_visible() then return end
end

--- @brief
function ow.MovableHitbox:get_contour_offset()
    local x, y = self._body:get_position()
    return x - self._start_x, y - self._start_y
end

--- @brief
function ow.MovableHitbox:get_contour_type()
    return ow.ContourType.KINEMATIC
end


--- @brief
function ow.MovableHitbox:get_contour_tags()
    if self._body:has_tag(b2.Tag.SLIPPERY) then
        return ow.ContourTag.PLAYER_COLLISION, ow.ContourTag.MIRROR, ow.ContourTag.CAST_SHADOW
    else
        return ow.ContourTag.PLAYER_COLLISION, ow.ContourTag.PAINT, ow.ContourTag.CAST_SHADOW
    end
end


--- @brief
function ow.MovableHitbox:get_is_visible()
    return self._stage:get_is_body_visible(self._body)
end

--- @brief
function ow.MovableHitbox:get_contour()
    local x, y = self._body:get_position()
    local res = table.deepcopy(self._contour:get_vertices())
    for i = 1, #res, 2 do
        res[i + 0] = res[i + 0] + x
        res[i + 1] = res[i + 1] + y
    end

    return rt.Polyline(res)
end

local function _resolve_filters(sticky, slippery)
    if sticky == nil then sticky = true end
    if slippery == nil then slippery = true end
    return sticky, slippery
end

local function _draw_hitboxes(hitboxes)
    for hitbox in values(hitboxes) do
        local x, y = hitbox._body:get_position()

        love.graphics.push()
        love.graphics.translate(x, y)
        hitbox._mesh:draw()
        love.graphics.pop()
    end
end

local function _append_offset_tris(destination, hitboxes)
    for hitbox in values(hitboxes) do
        local x, y = hitbox._body:get_position()

        for tri in values(hitbox._tris) do
            table.insert(destination, {
                tri[1] + x, tri[2] + y,
                tri[3] + x, tri[4] + y,
                tri[5] + x, tri[6] + y
            })
        end
    end
end

local function _append_offset_contours(destination, hitboxes)
    for hitbox in values(hitboxes) do
        local x, y = hitbox._body:get_position()
        local vertices = hitbox._contour:get_vertices()
        local contour = {}

        for i = 1, #vertices, 2 do
            contour[i] = vertices[i] + x
            contour[i + 1] = vertices[i + 1] + y
        end

        table.insert(destination, contour)
    end
end

--- @brief
function ow.MovableHitbox:draw_mask(sticky, slippery)
    sticky, slippery = _resolve_filters(sticky, slippery)

    love.graphics.setColor(1, 1, 1, 1)

    if slippery then
        _draw_hitboxes(ow.MovableHitbox._slippery_hitboxes)
    end

    if sticky then
        _draw_hitboxes(ow.MovableHitbox._sticky_hitboxes)
    end
end

--- @brief
function ow.MovableHitbox:get_mesh_tris(sticky, slippery)
    sticky, slippery = _resolve_filters(sticky, slippery)

    local tris = {}

    if sticky then
        _append_offset_tris(tris, ow.MovableHitbox._sticky_hitboxes)
    end

    if slippery then
        _append_offset_tris(tris, ow.MovableHitbox._slippery_hitboxes)
    end

    return tris
end

--- @brief
function ow.MovableHitbox:get_collision_tris(sticky, slippery)
    return self:get_mesh_tris(sticky, slippery)
end

--- @brief
function ow.MovableHitbox:get_contours(sticky, slippery)
    sticky, slippery = _resolve_filters(sticky, slippery)

    local contours = {}

    if sticky then
        _append_offset_contours(contours, ow.MovableHitbox._sticky_hitboxes)
    end

    if slippery then
        _append_offset_contours(contours, ow.MovableHitbox._slippery_hitboxes)
    end

    return contours
end

--- @brief
function ow.MovableHitbox:reinitialize()
    ow.MovableHitbox._slippery_hitboxes = {}
    ow.MovableHitbox._sticky_hitboxes = {}
end