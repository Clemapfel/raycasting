--- @class rt.AABB
rt.AABB = meta.class("AABB")

--- @return rt.AABB
function rt.AABB:instantiate(other_or_x, y, width, height)
    if meta.isa(other_or_x, rt.AABB) then
        local other = other_or_x
        meta.typecheck(other, rt.AABB, y, mt.Nil, width, mt.Nil, height, mt.Nil)
        self:reformat(other:unpack())
    else
        local x = other_or_x
        if x == nil then x = 0 end
        if y == nil then y = 0 end
        if width == nil then width = 1 end
        if height == nil then height = width end

        meta.typecheck(x, mt.Number, y, mt.Number, width, mt.Number, height, mt.Number)

        self.x = x
        self.y = y
        self.width = width
        self.height = height
    end
end

--- @brief
function rt.AABB:reformat(x, y, width, height)
    self.x, self.y, self.width, self.height = x, y, width, height
end

--- @brief
function rt.AABB:unpack()
    return self.x, self.y, self.width, self.height
end

--- @brief
function rt.AABB:clone()
    return rt.AABB(self.x, self.y, self.width, self.height)
end

--- @brief
function rt.AABB:contains(px, py)
    meta.typecheck(px, mt.Number, py, mt.Number)
    local x, y, w, h = self.x, self.y, self.width, self.height
    return px >= x and px <= x + w and py >= y and py <= y + h
end

--- @brief check if aabb overlaps another aabb
function rt.AABB:overlaps(x_or_aabb, y, width, height)
    local x
    if not meta.is_number(x_or_aabb) then
        x, y, width, height = x_or_aabb:unpack()
    else
        x = x_or_aabb
    end

    if self.x > x + width
        or x > self.x + self.width
        or self.y > y + height
        or y > self.y + self.height
    then
        return false
    end

    return true
end

rt.AABB.overlaps_aabb = rt.AABB.overlaps

--- @brief check if a circle overlaps this aabb
function rt.AABB:overlaps_circle(cx, cy, radius)
    meta.typecheck(cx, mt.Number, cy, mt.Number, radius, mt.Number)

    if radius < 0 then return false end

    local closest_x = math.max(self.x, math.min(cx, self.x + self.width))
    local closest_y = math.max(self.y, math.min(cy, self.y + self.height))

    local dx = cx - closest_x
    local dy = cy - closest_y

    return dx * dx + dy * dy <= radius * radius
end

--- @brief
function rt.AABB:equals(x_or_aabb, y, width, height)
    local x
    if not meta.is_number(x_or_aabb) then
        x, y, width, height = x_or_aabb:unpack()
    else
        x = x_or_aabb
    end

    return math.equals(self.x, x)
        and math.equals(self.y, y)
        and math.equals(self.width, width)
        and math.equals(self.height, height)
end