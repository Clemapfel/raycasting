if _G.VERSION == nil then _G.VERSION = "0.1.0d" end

--- @brief
rt.get_version = function()
    local major, minor = string.match(_G.VERSION, "^(%d+)%.(%d+)")
    return tonumber(major), tonumber(minor)
end