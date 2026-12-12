--- @class ow.NOOP
ow.NOOP = meta.class("NOOP", ow.MovableObject)

local schema = meta.schema {
    is_visible = mt.Optional(ow.Boolean)
}

--- @brief
function ow.NOOP:instantiate(object, stage, scene)
    object:validate_schema(schema, ow.ShapeType.ANY)

    self._is_visible = object:get_boolean(false)
    if self._is_visible == nil then self._is_visible = true end
    if  self._is_visible then
        if object:get_type() == ow.ObjectType.POINT then
            local x, y = object:get_centroid()

            self._contour = {}
            local n_vertices = 8
            local radius = 2
            for i = 1, n_vertices do
                local angle = (i - 1) / n_vertices * math.tau
                table.insert(self._contour, x + math.cos(angle) * radius)
                table.insert(self._contour, y + math.sin(angle) * radius)
            end

            self._contour = rt.Polyline(self._contour)
            self._fill = rt.MeshCircle(x, y, radius)
        else
            self._contour = object:create_contour():close()
            self._fill = object:create_mesh()
        end
    end
end

--- @brief
function ow.NOOP:draw()
    if self._is_visible == false then return end
    local r, g, b, a = rt.Palette.TRUE_MAGENTA:unpack()

    love.graphics.setColor(r, g, b, a)
    if self._contour ~= nil then self._contour:draw() end

    love.graphics.setColor(r, g, b, 0.5 * a)
    if self._fill ~= nil then self._fill:draw() end
end