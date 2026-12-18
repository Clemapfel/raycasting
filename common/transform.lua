local unpack = table.unpack or unpack

--- @class rt.Transform
--- @brief 4x4 matrix stored as a flat, 1-based, row-major lua array. Column vector convention (M * v),
---        so translation lives in elements 4, 8, 12 and all operations post-multiply (self = self * other).
---        The coordinate system is y-down, positive rotation angles are therefore clockwise on screen
rt.Transform = meta.class("Transform")

local _native = love.math.newTransform()
local _cos, _sin, _tan, _normalize, _dot, _cross = math.cos, math.sin, math.tan, math.normalize3, math.dot3, math.cross3

--- @brief copy 16 elements from one flat matrix to another
local function _copy(from, to)
    for i = 1, 16 do
        to[i] = from[i]
    end
end

--- @brief a = a * b, in place, safe if a == b
local function _multiply(a, b)
    local b11, b12, b13, b14 = b[1], b[2], b[3], b[4]
    local b21, b22, b23, b24 = b[5], b[6], b[7], b[8]
    local b31, b32, b33, b34 = b[9], b[10], b[11], b[12]
    local b41, b42, b43, b44 = b[13], b[14], b[15], b[16]

    for row = 0, 3 do
        local i = row * 4
        local a1, a2, a3, a4 = a[i + 1], a[i + 2], a[i + 3], a[i + 4]

        a[i + 1] = a1 * b11 + a2 * b21 + a3 * b31 + a4 * b41
        a[i + 2] = a1 * b12 + a2 * b22 + a3 * b32 + a4 * b42
        a[i + 3] = a1 * b13 + a2 * b23 + a3 * b33 + a4 * b43
        a[i + 4] = a1 * b14 + a2 * b24 + a3 * b34 + a4 * b44
    end
end

--- @brief get the up-to-date inverse, recomputing it if the matrix was mutated since
local function _get_inverse(self)
    local inverse = self._inverse
    if self._is_inverse_dirty then
        local m = self._matrix
        local m1, m2, m3, m4 = m[1], m[2], m[3], m[4]
        local m5, m6, m7, m8 = m[5], m[6], m[7], m[8]
        local m9, m10, m11, m12 = m[9], m[10], m[11], m[12]
        local m13, m14, m15, m16 = m[13], m[14], m[15], m[16]

        -- adjugate
        local i1 = m6*m11*m16 - m6*m12*m15 - m10*m7*m16 + m10*m8*m15 + m14*m7*m12 - m14*m8*m11
        local i5 = -m5*m11*m16 + m5*m12*m15 + m9*m7*m16 - m9*m8*m15 - m13*m7*m12 + m13*m8*m11
        local i9 = m5*m10*m16 - m5*m12*m14 - m9*m6*m16 + m9*m8*m14 + m13*m6*m12 - m13*m8*m10
        local i13 = -m5*m10*m15 + m5*m11*m14 + m9*m6*m15 - m9*m7*m14 - m13*m6*m11 + m13*m7*m10

        local i2 = -m2*m11*m16 + m2*m12*m15 + m10*m3*m16 - m10*m4*m15 - m14*m3*m12 + m14*m4*m11
        local i6 = m1*m11*m16 - m1*m12*m15 - m9*m3*m16 + m9*m4*m15 + m13*m3*m12 - m13*m4*m11
        local i10 = -m1*m10*m16 + m1*m12*m14 + m9*m2*m16 - m9*m4*m14 - m13*m2*m12 + m13*m4*m10
        local i14 = m1*m10*m15 - m1*m11*m14 - m9*m2*m15 + m9*m3*m14 + m13*m2*m11 - m13*m3*m10

        local i3 = m2*m7*m16 - m2*m8*m15 - m6*m3*m16 + m6*m4*m15 + m14*m3*m8 - m14*m4*m7
        local i7 = -m1*m7*m16 + m1*m8*m15 + m5*m3*m16 - m5*m4*m15 - m13*m3*m8 + m13*m4*m7
        local i11 = m1*m6*m16 - m1*m8*m14 - m5*m2*m16 + m5*m4*m14 + m13*m2*m8 - m13*m4*m6
        local i15 = -m1*m6*m15 + m1*m7*m14 + m5*m2*m15 - m5*m3*m14 - m13*m2*m7 + m13*m3*m6

        local i4 = -m2*m7*m12 + m2*m8*m11 + m6*m3*m12 - m6*m4*m11 - m10*m3*m8 + m10*m4*m7
        local i8 = m1*m7*m12 - m1*m8*m11 - m5*m3*m12 + m5*m4*m11 + m9*m3*m8 - m9*m4*m7
        local i12 = -m1*m6*m12 + m1*m8*m10 + m5*m2*m12 - m5*m4*m10 - m9*m2*m8 + m9*m4*m6
        local i16 = m1*m6*m11 - m1*m7*m10 - m5*m2*m11 + m5*m3*m10 + m9*m2*m7 - m9*m3*m6

        local determinant = m1 * i1 + m2 * i5 + m3 * i9 + m4 * i13

        if determinant == 0 then
            -- singular matrix: inverse is all zeros
            for i = 1, 16 do
                inverse[i] = 0
            end
        else
            local f = 1 / determinant

            inverse[1], inverse[2], inverse[3], inverse[4] = i1 * f, i2 * f, i3 * f, i4 * f
            inverse[5], inverse[6], inverse[7], inverse[8] = i5 * f, i6 * f, i7 * f, i8 * f
            inverse[9], inverse[10], inverse[11], inverse[12] = i9 * f, i10 * f, i11 * f, i12 * f
            inverse[13], inverse[14], inverse[15], inverse[16] = i13 * f, i14 * f, i15 * f, i16 * f
        end

        self._is_inverse_dirty = false
    end

    return inverse
end

--- @brief initialize as identity
function rt.Transform:instantiate(...)
    -- allocated once, only written to from here on
    self._matrix = {
        1, 0, 0, 0,
        0, 1, 0, 0,
        0, 0, 1, 0,
        0, 0, 0, 1
    }

    self._inverse = {
        1, 0, 0, 0,
        0, 1, 0, 0,
        0, 0, 1, 0,
        0, 0, 0, 1
    }

    self._is_inverse_dirty = false -- identity is its own inverse

    if select("#", ...) > 0 then
        rt.assert(select("#", ...) == 4 * 4, "In rt.Transform: expected 4x4 arguments, got `" .. select("#", ...) .. "`")

        local m = self._matrix
        m[1], m[2], m[3], m[4],
        m[5], m[6], m[7], m[8],
        m[9], m[10], m[11], m[12],
        m[13], m[14], m[15], m[16] = ...

        self._is_inverse_dirty = true
    end
end

--- @brief upload to love and apply to the current graphics state
function rt.Transform:bind()
    _native:setMatrix(unpack(self._matrix, 1, 16))
    love.graphics.applyTransform(_native)
end

--- @brief apply another transform to this one
function rt.Transform:apply(other)
    meta.typecheck(other, rt.Transform)
    _multiply(self._matrix, other._matrix)
    self._is_inverse_dirty = true
    return self
end

--- @brief get a copy of this transform
--- @param out rt.Transform (optional) transform to write into, avoids allocating a new one
function rt.Transform:clone(out)
    out = out or rt.Transform()

    _copy(self._matrix, out._matrix)

    if self._is_inverse_dirty then
        out._is_inverse_dirty = true
    else
        _copy(self._inverse, out._inverse)
        out._is_inverse_dirty = false
    end

    return out
end

--- @brief replace the matrix values directly
function rt.Transform:_update(
    x11, x12, x13, x14,
    x21, x22, x23, x24,
    x31, x32, x33, x34,
    x41, x42, x43, x44
)
    local m = self._matrix
    m[1], m[2], m[3], m[4] = x11, x12, x13, x14
    m[5], m[6], m[7], m[8] = x21, x22, x23, x24
    m[9], m[10], m[11], m[12] = x31, x32, x33, x34
    m[13], m[14], m[15], m[16] = x41, x42, x43, x44

    self._is_inverse_dirty = true
    return self
end

--- @brief self = self * translation, offset is in the local space of this transform
function rt.Transform:translate(...)
    meta.typecheck(
        select(1, ...), meta.Number,
        select(2, ...), meta.Number,
        select(3, ...), meta.Optional(meta.Number)
    )

    local x, y, z = select(1, ...), select(2, ...), select(3, ...)
    if z == nil then z = 0 end

    local m = self._matrix
    for row = 0, 3 do
        local i = row * 4
        m[i + 4] = m[i + 4] + m[i + 1] * x + m[i + 2] * y + m[i + 3] * z
    end

    self._is_inverse_dirty = true
    return self
end

--- @brief self = self * scale, scale(s) is uniform, scale(x, y) leaves z untouched
function rt.Transform:scale(...)
    local n = select("#", ...)
    local x = select(1, ...)
    local y = select(2, ...)
    local z = select(3, ...)

    if y == nil then y = x end
    if z == nil then
        if n == 2 then z = 1 else z = x end
    end

    local m = self._matrix
    for row = 0, 3 do
        local i = row * 4
        m[i + 1] = m[i + 1] * x
        m[i + 2] = m[i + 2] * y
        m[i + 3] = m[i + 3] * z
    end

    self._is_inverse_dirty = true
    return self
end

--- @brief inverse
--- @param out rt.Transform (optional) transform to write into, avoids allocating a new one
function rt.Transform:inverse(out)
    out = out or rt.Transform()

    local inverse = _get_inverse(self)
    _copy(inverse, out._matrix)
    _copy(self._matrix, out._inverse) -- inverse of the inverse
    out._is_inverse_dirty = false

    return out
end

--- @brief
function rt.Transform:as_inverse()
    local inverse = _get_inverse(self)

    -- swap tables instead of copying, both remain valid
    self._matrix, self._inverse = inverse, self._matrix
    self._is_inverse_dirty = false

    return self
end

--- @brief transpose
function rt.Transform:transpose()
    local m = self._matrix

    m[2], m[5] = m[5], m[2]
    m[3], m[9] = m[9], m[3]
    m[4], m[13] = m[13], m[4]
    m[7], m[10] = m[10], m[7]
    m[8], m[14] = m[14], m[8]
    m[12], m[15] = m[15], m[12]

    self._is_inverse_dirty = true
    return self
end

--- @brief self = self * rotation around the X axis
function rt.Transform:rotate_x(angle)
    local c = _cos(angle)
    local s = _sin(angle)

    -- R = { 1, 0, 0 / 0, c, -s / 0, s, c }
    local m = self._matrix
    for row = 0, 3 do
        local i = row * 4
        local a2, a3 = m[i + 2], m[i + 3]
        m[i + 2] = c * a2 + s * a3
        m[i + 3] = -s * a2 + c * a3
    end

    self._is_inverse_dirty = true
    return self
end

--- @brief self = self * rotation around the Y axis
function rt.Transform:rotate_y(angle)
    local c = _cos(angle)
    local s = _sin(angle)

    -- R = { c, 0, s / 0, 1, 0 / -s, 0, c }
    local m = self._matrix
    for row = 0, 3 do
        local i = row * 4
        local a1, a3 = m[i + 1], m[i + 3]
        m[i + 1] = c * a1 - s * a3
        m[i + 3] = s * a1 + c * a3
    end

    self._is_inverse_dirty = true
    return self
end

--- @brief self = self * rotation around the Z axis
function rt.Transform:rotate_z(angle)
    local c = _cos(angle)
    local s = _sin(angle)

    -- R = { c, -s, 0 / s, c, 0 / 0, 0, 1 }
    local m = self._matrix
    for row = 0, 3 do
        local i = row * 4
        local a1, a2 = m[i + 1], m[i + 2]
        m[i + 1] = c * a1 + s * a2
        m[i + 2] = -s * a1 + c * a2
    end

    self._is_inverse_dirty = true
    return self
end

--- @brief transform a point by this transform
function rt.Transform:transform_point(...)
    local m = self._matrix

    if select("#", ...) == 2 then
        local x, y = select(1, ...), select(2, ...)

        return
        x * m[1] + y * m[2] + m[4],
        x * m[5] + y * m[6] + m[8]
    else
        local x, y, z = select(1, ...), select(2, ...), select(3, ...)
        local w = 1

        local rx = x * m[1] + y * m[2] + z * m[3] + w * m[4]
        local ry = x * m[5] + y * m[6] + z * m[7] + w * m[8]
        local rz = x * m[9] + y * m[10] + z * m[11] + w * m[12]
        local rw = x * m[13] + y * m[14] + z * m[15] + w * m[16]

        return rx, ry, rz, rw
    end
end

--- @brief transform a point by the inverse of this transform
function rt.Transform:inverse_transform_point(...)
    local m = _get_inverse(self)

    if select("#", ...) == 2 then
        local x, y = select(1, ...), select(2, ...)

        return
        x * m[1] + y * m[2] + m[4],
        x * m[5] + y * m[6] + m[8]
    else
        local x, y, z = select(1, ...), select(2, ...), select(3, ...)
        local w = 1

        local rx = x * m[1] + y * m[2] + z * m[3] + w * m[4]
        local ry = x * m[5] + y * m[6] + z * m[7] + w * m[8]
        local rz = x * m[9] + y * m[10] + z * m[11] + w * m[12]
        local rw = x * m[13] + y * m[14] + z * m[15] + w * m[16]

        return rx, ry, rz, rw
    end
end

--[[
local projection = rt.Transform():as_perspective_projection(
    math.pi / 2,
    love.graphics.getWidth() / love.graphics.getHeight(),
    0.1, 1000
)
]]

--- @brief y-down perspective projection, camera looks down -z, clip z in [-1, 1]
function rt.Transform:as_perspective_projection(fov, aspect, near, far)
    local top = near * _tan(fov / 2)
    local bottom = -top
    local right = top * aspect
    local left = -right

    local m = self._matrix
    m[1], m[2], m[3], m[4] = 2 * near / (right - left), 0, 0, 0
    m[5], m[6], m[7], m[8] = 0, 2 * near / (bottom - top), 0, 0 -- negative: flips y
    m[9], m[10], m[11], m[12] = 0, 0, -1 * (far + near) / (far - near), -2 * far * near / (far - near)
    m[13], m[14], m[15], m[16] = 0, 0, -1, 0 -- w_clip = -z_eye

    self._is_inverse_dirty = true
    return self
end

--[[
local projection = rt.Transform():as_orthographic_projection(
    love.graphics.getWidth(),
    love.graphics.getHeight(),
    0.1, 1000
)
]]--

--- @brief y-down orthographic projection centered on the origin, clip z in [-1, 1]
function rt.Transform:as_orthographic_projection(width, height, near, far)
    local half_width = width / 2
    local half_height = -height / 2

    local top = half_height
    local bottom = -half_height
    local right = half_width
    local left = -half_width

    local m = self._matrix
    m[1], m[2], m[3], m[4] = 2 / (right - left), 0, 0, -((right + left) / (right - left))
    m[5], m[6], m[7], m[8] = 0, 2 / (top - bottom), 0, -((top + bottom) / (top - bottom))
    m[9], m[10], m[11], m[12] = 0, 0, -2 / (far - near), -((far + near) / (far - near))
    m[13], m[14], m[15], m[16] = 0, 0, 0, 1

    self._is_inverse_dirty = true
    return self
end

--- @brief world to view matrix, rows are right, down, backward
function rt.Transform:look_at(
    eye_x, eye_y, eye_z,
    target_x, target_y, target_z,
    up_x, up_y, up_z
)
    local z1, z2, z3 = _normalize(
        eye_x - target_x,
        eye_y - target_y,
        eye_z - target_z
    )

    local x1, x2, x3 = _normalize(
        _cross(up_x, up_y, up_z, z1, z2, z3)
    )

    local y1, y2, y3 = _cross(x1, x2, x3, z1, z2, z3)

    local m = self._matrix
    m[1], m[2], m[3], m[4] =
    x1, x2, x3, -_dot(x1, x2, x3, eye_x, eye_y, eye_z)

    m[5], m[6], m[7], m[8] =
    y1, y2, y3, -_dot(y1, y2, y3, eye_x, eye_y, eye_z)

    m[9], m[10], m[11], m[12] =
    z1, z2, z3, -_dot(z1, z2, z3, eye_x, eye_y, eye_z)

    m[13], m[14], m[15], m[16] = 0, 0, 0, 1

    self._is_inverse_dirty = true
    return self
end

--- @brief view to world matrix, columns are the camera basis, inverse of look_at
function rt.Transform:set_target_to(
    eye_x, eye_y, eye_z,
    target_x, target_y, target_z,
    up_x, up_y, up_z
)
    local z1, z2, z3 = _normalize(
        eye_x - target_x,
        eye_y - target_y,
        eye_z - target_z
    )

    local x1, x2, x3 = _normalize(
        _cross(up_x, up_y, up_z, z1, z2, z3)
    )

    local y1, y2, y3 = _cross(x1, x2, x3, z1, z2, z3)

    local m = self._matrix
    m[1], m[2], m[3], m[4] = x1, y1, z1, eye_x
    m[5], m[6], m[7], m[8] = x2, y2, z2, eye_y
    m[9], m[10], m[11], m[12] = x3, y3, z3, eye_z
    m[13], m[14], m[15], m[16] = 0, 0, 0, 1

    self._is_inverse_dirty = true
    return self
end

--- @brief
function rt.Transform:set_orientation(
    forward_x, forward_y, forward_z,
    right_x, right_y, right_z,
    up_x, up_y, up_z
)
    forward_x, forward_y, forward_z = _normalize(forward_x, forward_y, forward_z)
    right_x, right_y, right_z = _normalize(right_x, right_y, right_z)
    up_x, up_y, up_z = _normalize(up_x, up_y, up_z)

    -- translation and last row are kept
    local m = self._matrix
    m[1], m[2], m[3] = right_x, right_y, right_z
    m[5], m[6], m[7] = up_x, up_y, up_z
    m[9], m[10], m[11] = forward_x, forward_y, forward_z

    self._is_inverse_dirty = true
    return self
end

--- @brief
function rt.Transform:set_position(x, y, z)
    local m = self._matrix
    m[4], m[8], m[12] = x, y, z

    self._is_inverse_dirty = true
    return self
end

--- @brief
function rt.Transform:set_to_orientation_from_quaternion(i, j, k, w)
    local m = self._matrix
    m[1], m[2], m[3], m[4] = 1 - 2 * j * j - 2 * k * k, 2 * i * j + 2 * w * k, 2 * i * k - 2 * w * j, 0
    m[5], m[6], m[7], m[8] = 2 * i * j - 2 * w * k, 1 - 2 * i * i - 2 * k * k, 2 * j * k + 2 * w * i, 0
    m[9], m[10], m[11], m[12] = 2 * i * k + 2 * w * j, 2 * j * k - 2 * w * i, 1 - 2 * i * i - 2 * j * j, 0
    m[13], m[14], m[15], m[16] = 0, 0, 0, 1

    self._is_inverse_dirty = true
    return self
end

--- @brief
function rt.Transform:reset()
    local m = self._matrix
    m[1], m[2], m[3], m[4] = 1, 0, 0, 0
    m[5], m[6], m[7], m[8] = 0, 1, 0, 0
    m[9], m[10], m[11], m[12] = 0, 0, 1, 0
    m[13], m[14], m[15], m[16] = 0, 0, 0, 1

    -- identity is its own inverse
    local inverse = self._inverse
    inverse[1], inverse[2], inverse[3], inverse[4] = 1, 0, 0, 0
    inverse[5], inverse[6], inverse[7], inverse[8] = 0, 1, 0, 0
    inverse[9], inverse[10], inverse[11], inverse[12] = 0, 0, 1, 0
    inverse[13], inverse[14], inverse[15], inverse[16] = 0, 0, 0, 1
    self._is_inverse_dirty = false

    return self
end

--- @brief get a love transform with the current matrix
--- @note the returned object is shared by all rt.Transforms and overwritten on the next call or bind, do not store it
function rt.Transform:get_native()
    _native:setMatrix(unpack(self._matrix, 1, 16))
    return _native
end