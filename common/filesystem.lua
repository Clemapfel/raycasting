--- @enum bd.FileType
bd.FileType = meta.enum("FileType", {
    FILE = "file",
    DIRECTORY = "directory",
    SYMLINK = "symlink",
    OTHER = "other"
})

--- @enum bd.FileMode
bd.FileMode = meta.enum("FileMode", {
    READ = "r",
    WRITE = "w",
    APPEND = "a",
    CLOSED = "c"
})

--- @brief
function bd.get_source_directory()
    return bd.normalize_path(love.filesystem.getSource())
end

--- @brief
function bd.get_version()
    return _VERSION
end

--- @brief
function bd.get_save_directory()
    local path
    if love.filesystem.isFused() then
        path = bd.join_path(love.filesystem.getAppdataDirectory(), love.filesystem.getIdentity())
    else
        path = bd.join_path(love.filesystem.getAppdataDirectory(), "LOVE", love.filesystem.getIdentity())
    end

    return bd.normalize_path(path)
end

--- @brief
function bd.exists(path)
    meta.typecheck(path, mt.String)
    return love.filesystem.getInfo(path) ~= nil
end

--- @brief
function bd.get_file_type(path)
    meta.typecheck(path, mt.String)
    local info = love.filesystem.getInfo(path)
    if info == nil then return nil end
    return info.type
end

--- @brief
function bd.is_directory(path)
    meta.typecheck(path, mt.String)
    local info = love.filesystem.getInfo(path)
    if info == nil then return false end
    return info.type == bd.FileType.DIRECTORY
end

--- @brief
function bd.is_file(path)
    if path == nil then return false end
    meta.typecheck(path, mt.String)

    local info = love.filesystem.getInfo(path)
    if info == nil then return false end
    return info.type == bd.FileType.FILE
end

--- @brief
function bd.create_directory(path)
    meta.typecheck(path, mt.String)

    local success = love.filesystem.createDirectory(path)
    if not success then
        rt.error("In bd.create_directory: unable to create directory at `", path, "`")
    end
end

--- @enum bd.OperatingSystem
bd.OperatingSystem = {
    MAC = "OS X",
    WINDOWS = "Windows",
    LINUX = "Linux",
    ANDROID = "Android",
    IOS = "iOS"
}

bd.OperatingSystem = meta.enum("OperatingSystem", bd.OperatingSystem)

--- @brief
--- @return bd.OperatingSystem
function bd.get_operating_system()
    return love.system.getOS()
end

--- @brief
function bd.get_temp_directory_name()
    return "tmp"
end

--- @brief
function bd.get_temp_directory()
    return bd.join_path(bd.get_save_directory(), bd.get_temp_directory_name())
end

--- @brief
function bd.join_path(...)
    local n = select("#", ...)
    if n == 0 then return "" end

    local to_concatenate = {}
    local table_i = 1
    for i = 1, n do
        local part = select(i, ...)
        meta.typecheck_arg_i(part, mt.String, i)
        if part and part ~= "" then
            part = string.gsub(tostring(part), "[\\/]*$", "") -- remove trailing slashes
            to_concatenate[table_i] = part
            table_i = table_i + 1
        end
    end

    -- Return empty string if no valid parts
    if #to_concatenate == 0 then return "" end

    return table.concat(to_concatenate, "/")
end

--- @brief standardize a path to OS-independent
function bd.normalize_path(path)
    if path == nil or path == "" then return "" end

    -- starts with `/` or drive letter)
    local is_absolute = string.match(path, "^/") or string.match(path, "^%a:")

    -- replace \\
    path = string.gsub(path, "[\\/]+", "/")

    -- convert C:/ back to C:
    path = string.gsub(path, "^(%a):/?", "%1:/")

    -- remove trailing /
    if path ~= "/" and not string.match(path, "^%a:/$") then path = string.gsub(path, "/$", "") end

    -- catch `/`
    if path == "" and is_absolute then return "/" end

    return path
end


--- @brief
function bd.get_directory_prefix(file_path)
    meta.typecheck(file_path, mt.String)
    return string.match(file_path, "^(.*[\\/])[^\\/]*$")
end

--- @brief
function bd.get_parent_directory(path)
    meta.typecheck(path, mt.String)

    path = bd.normalize_path(path)

    if path == "" then
        return nil
    end

    -- root, or drive root like `C:/`, cannot go up any further
    if path == "/" or string.match(path, "^%a:/?$") then
        return nil
    end

    local is_absolute = string.match(path, "^/") ~= nil

    -- strip last component
    local parent = string.match(path, "^(.*)/[^/]+$")

    if parent == nil then
        -- single relative component, like `foo` or `C:`
        return nil
    end

    if parent == "" then
        -- direct child of unix root, like `/foo`
        return is_absolute and "/" or nil
    end

    -- direct child of drive root, like `C:/foo` -> `C:/`
    if string.match(parent, "^%a:$") then
        return parent .. "/"
    end

    return parent
end

--- @brief
--- @param file_path String
--- @param include_extension Boolean
function bd.get_file_name(file_path, include_extension)
    if include_extension == nil then include_extension = true end
    local filename = string.match(file_path, "([^/\\]+)$")
    if include_extension or filename == nil then
        return filename
    end

    return string.match(filename, "^(.+)%.[^%.]+$") or filename
end

--- @brief
--- @param file_path String
function bd.get_file_extension(file_path)
    meta.typecheck(file_path, mt.String)

    local filename = string.match(file_path, "([^/\\]+)$")
    if filename == nil then return "" end

    local ext = string.match(filename, "^.+%.([^%.]+)$")
    if ext == nil then return "" end

    return ext
end

do
    local function _path_exists_raw(path)
        if bd.get_operating_system() == bd.OperatingSystem.WINDOWS then
            return os.execute('if exist "' .. path .. '" exit 0') == 0
        else
            return os.execute('[ -e "' .. path .. '" ]') == 0
        end
    end

    local _mount_point_to_path = {}
    local _path_to_mount_point = {}

    --- @brief
    function bd.mount_path(path, mount_point)
        meta.typecheck(path, mt.String, mount_point, mt.String)
        path = bd.normalize_path(path)

        if not _path_exists_raw(path) then
            rt.error("In bd.mount_path: unable to mount path at `", path, "`: path does not exist on disk")
            return nil
        end

        if _mount_point_to_path[mount_point] ~= nil then
            rt.error("In bd.mount_path: unable to mount path `", path, "`: mount point `", mount_point, "` is already mounted")
            return nil
        end

        if _path_to_mount_point[path] ~= nil then
            rt.error("In bd.mount_path: unable to mount path `", path, "`: it is already mounted to mount point `", mount_point, "`")
            return nil
        end

        _mount_point_to_path[mount_point] = path
        _path_to_mount_point[path] = mount_point

        if not love.filesystem.mountFullPath(
            path,
            mount_point,
            "readwrite",
            false
        ) then
            rt.error("In bd.mount_path: unable to mount path at `", path, "`")
            return nil
        else
            return mount_point
        end
    end

    --- @brief
    function bd.unmount_path(path)
        meta.typecheck(path, mt.String)
        path = bd.normalize_path(path)

        local mount_point
        if _mount_point_to_path[path] ~= nil then
            -- if using moint point for unmounting
            mount_point = path
            path = _mount_point_to_path[path]
        else
            mount_point = _path_to_mount_point[path]
        end

        if not _path_exists_raw(path) then
            rt.error("In bd.unmount_path: unable to unmount path at `", path, "`: path does not exist on disk")
            return nil
        end

        if _path_to_mount_point[path] == nil then
            rt.error("In bd.mount_path: unable to mount path `", path, "`: it is not mounted")
            return nil
        end

        if not love.filesystem.unmountFullPath(path) then
            rt.error("In bd.unmount_path: unable to mount path at `", path, "`")
        end

        _path_to_mount_point[path] = nil
        _mount_point_to_path[mount_point] = nil
    end

    local function _join_system_path(base_path, relative_path)
        base_path = bd.normalize_path(base_path)
        relative_path = bd.normalize_path(relative_path)
        relative_path = string.gsub(relative_path, "^/+", "")

        if relative_path == "" then
            return base_path
        end

        if base_path == "/" then
            return "/" .. relative_path
        elseif string.match(base_path, "^%a:/$") then
            return base_path .. relative_path
        end

        return base_path .. "/" .. relative_path
    end

    --- @brief convert any filesystem path into an absolute system path
    --- @param path String
    --- @return String
    function bd.as_system_path(path)
        meta.typecheck(path, mt.String)

        path = bd.normalize_path(path)

        -- Already an absolute system path.
        if path == "" then
            return bd.get_save_directory()
        end

        if string.match(path, "^/")
            or string.match(path, "^%a:/")
        then
            return path
        end

        -- Check whether the path belongs to one of our mounted paths.
        -- Prefer the longest matching mount point to support nested mounts.
        local matching_mount_point = nil
        local matching_system_path = nil

        for mount_point, system_path in pairs(_mount_point_to_path) do
            mount_point = bd.normalize_path(mount_point)

            local matches = path == mount_point
                or string.sub(path, 1, #mount_point + 1) == mount_point .. "/"

            if mount_point ~= ""
                and matches
                and (
                matching_mount_point == nil
                    or #mount_point > #matching_mount_point
            )
            then
                matching_mount_point = mount_point
                matching_system_path = system_path
            end
        end

        if matching_mount_point ~= nil then
            local relative_path = string.sub(
                path,
                #matching_mount_point + 1
            )

            return _join_system_path(
                matching_system_path,
                relative_path
            )
        end

        -- Resolve paths inside the regular LÖVE filesystem.
        -- This handles paths in the save directory and game source.
        local real_directory = love.filesystem.getRealDirectory(path)

        if real_directory ~= nil and real_directory ~= "" then
            return _join_system_path(real_directory, path)
        end

        -- If the path does not exist yet, assume it belongs to the
        -- application's save directory.
        return _join_system_path(
            bd.get_save_directory(),
            path
        )
    end

    function bd.from_system_path(path)
        meta.typecheck(path, mt.String)

        path = bd.normalize_path(path)
        if path == "" then return "" end

        -- already a virtual (relative) path
        if not (string.match(path, "^/") or string.match(path, "^%a:/")) then
            return path
        end

        -- candidates: { system prefix, virtual prefix }
        local candidates = {}

        for mount_point, system_path in pairs(_mount_point_to_path) do
            table.insert(candidates, {
                bd.normalize_path(system_path),
                bd.normalize_path(mount_point)
            })
        end

        table.insert(candidates, { bd.get_save_directory(), "" })
        table.insert(candidates, { bd.get_source_directory(), "" })

        local is_windows = bd.get_operating_system() == bd.OperatingSystem.WINDOWS
        local compare_path = is_windows and string.lower(path) or path

        -- prefer the longest matching system prefix, to support nested mounts
        local best_relative = nil
        local best_virtual = nil
        local best_length = -1

        for candidate in values(candidates) do
            local system_prefix, virtual_prefix = candidate[1], candidate[2]
            if system_prefix ~= "" and #system_prefix > best_length then
                local compare_prefix = is_windows and string.lower(system_prefix) or system_prefix

                -- remainder of path after the prefix, without leading slash
                local relative = nil
                if compare_path == compare_prefix then
                    relative = ""
                elseif string.match(compare_prefix, "/$") then
                    -- prefix already ends in `/`, like `/` or `C:/`
                    if string.sub(compare_path, 1, #compare_prefix) == compare_prefix then
                        relative = string.sub(path, #system_prefix + 1)
                    end
                elseif string.sub(compare_path, 1, #compare_prefix + 1) == compare_prefix .. "/" then
                    relative = string.sub(path, #system_prefix + 2)
                end

                if relative ~= nil then
                    best_relative = relative
                    best_virtual = virtual_prefix
                    best_length = #system_prefix
                end
            end
        end

        if best_relative == nil then
            return nil
        end

        if best_virtual == "" then
            return best_relative
        elseif best_relative == "" then
            return best_virtual
        else
            return bd.join_path(best_virtual, best_relative)
        end
    end
end

--- @brief create a file from string
function bd.create_file(path, content, should_overwrite)
    if should_overwrite == nil then should_overwrite = true end
    meta.typecheck(path, mt.String, content, mt.String, should_overwrite, mt.Boolean)

    path = bd.normalize_path(path)

    if bd.exists(path) then
        if not should_overwrite then
            return -- noop
        end

        if not bd.is_file(path) then
            rt.error("In bd.create_file: object at `", path, "` is not a file")
        end
    end

    local directory = bd.get_directory_prefix(path)
    if directory ~= nil and directory ~= "" then
        directory = bd.normalize_path(directory)

        local current = ""
        local remaining = directory

        if string.match(directory, "^/") then
            current = "/"
            remaining = string.sub(directory, 2)
        elseif string.match(directory, "^%a:/") then
            current = string.match(directory, "^(%a:/)")
            remaining = string.sub(directory, #current + 1)
        end

        for part in string.gmatch(remaining, "[^/]+") do
            if current == "" then
                current = part
            elseif string.match(current, "/$") or string.match(current, ":$") then
                current = current .. part
            else
                current = current .. "/" .. part
            end

            if bd.exists(current) then
                if not bd.is_directory(current) then
                    rt.error("In bd.create_file: object at `", current, "` exists and is not a directory")
                end
            else
                bd.create_directory(current)
            end
        end
    end

    local file, error_maybe = love.filesystem.openFile(path, "w")

    if error_maybe ~= nil then
        rt.error("In bd.create_file: unable to create file at `", path, "`: ", error_maybe)
        return
    end

    local write_success, write_error_maybe = pcall(file.write, file, content)
    if write_success == false then
        rt.error("In bd.create_file: unable to write to newly created file at `", path, "`: ", write_error_maybe)
    end

    local close_success, close_error_maybe = pcall(file.close, file)
    if close_success == false then
        rt.error("In bd.create_file: unable to close newly created file at `", path, "`: ", close_error_maybe)
    end
end

--- @brief
function bd.read_file(path)
    meta.typecheck(path, mt.String)

    path = bd.normalize_path(path)

    if not bd.exists(path) then
        return nil
    end

    if not bd.is_file(path) then
        rt.error("In bd.read_file: object at `", path, "` is not a file")
    end

    local data, read_error_maybe = love.filesystem.read(path)
    if not data then
        rt.error("In bd.read_file: unable to read file at `", path, "`: ", read_error_maybe)
    end

    return data
end

--- @brief
function bd.open_file(path, mode, create_if_not_exist)
    meta.typecheck(path, mt.String, mode, bd.FileMode, create_if_not_exist, mt.Boolean)

    if mode == bd.FileMode.CLOSED then
        rt.error("In bd.open_file: cannot open file with CLOSED mode")
    end

    path = bd.normalize_path(path)

    if mode == bd.FileMode.READ then
        if not bd.exists(path) then
            rt.error("In bd.open_file: file at `", path, "` does not exist")
        end

        if not bd.is_file(path) then
            rt.error("In bd.open_file: object at `", path, "` is not a file")
        end
    elseif mode == bd.FileMode.WRITE or mode == bd.FileMode.APPEND then
        if bd.exists(path) and not bd.is_file(path) then
            rt.error("In bd.open_file: object at `", path, "` is not a file")
        end

        if not bd.exists(path) and create_if_not_exist == true then
            bd.create_file(path, "")
        end
    end

    local file, error_maybe = love.filesystem.openFile(path, mode)
    if error_maybe ~= nil or not file then
        rt.error("In bd.open_file: unable to open file at `", path, "` with mode `", mode, "`: ", error_maybe)
        return nil
    end

    return file
end

--- @brief
function bd.close_file(file)
    rt.assert(meta.is_love_type(file, "File"), "In bd.close_file: expected `love.File`, got `", meta.typeof(file), "`")

    local success, close_success, close_error = pcall(file.close, file)
    if not success or close_success == false then
        rt.error("In bd.close_file: unable to close file: ", close_error or "unknown error")
    end
end

--- @brief
function bd.iterate_lines(path)
    meta.typecheck(path, mt.String)
    path = bd.normalize_path(path)
    if not bd.exists(path) then
        return nil
    end

    if not bd.is_file(path) then
        rt.error("In bd.read_file: object at `", path, "` is not a file")
    end

    local success, iterator_or_error = pcall(love.filesystem.lines, path)
    if success == false then
        rt.error("In bd.iterate_lines: unable to read file at `", path, "`: ", iterator_or_error)
    end

    if iterator_or_error == nil then
        rt.error("In bd.iterate_lines: unable to read file at `", path, "`")
    end

    return iterator_or_error
end

--- @brief
function bd.write_file(path, content, overwrite_ok)
    meta.typecheck(path, mt.String, content, mt.String)

    path = bd.normalize_path(path)

    if bd.exists(path) then
        if overwrite_ok ~= true then
            rt.error("In bd.write_file: object at `", path, "` already exists")
        else
            bd.remove_file(path)
        end
    end

    if bd.is_directory(path) then
        rt.error("In bd.write_file: object at `", path, "` is a directory")
    end

    local write_success, write_error_maybe = love.filesystem.write(path, content)
    if not write_success then
        rt.error("In bd.overwrite_file: unable to write file to `", path, "`: ", write_error_maybe)
    end

    return write_success
end

--- @brief overwrite an existing file with string
function bd.overwrite_file(path, content)
    meta.typecheck(path, mt.String, content, mt.String)

    path = bd.normalize_path(path)

    if not bd.exists(path) then
        rt.error("In bd.overwrite_file: object at `", path, "` does not yet exist")
    end

    if bd.is_directory(path) then
        rt.error("In bd.overwrite_file: object at `", path, "` is a directory")
    end

    local write_success, write_error_maybe = love.filesystem.write(path, content)
    if not write_success then
        rt.error("In bd.overwrite_file: unable to write file to `", path, "`: ", write_error_maybe)
    end
end

--- @brief append string to an existing file
function bd.append_to_file(path, content)
    meta.typecheck(path, mt.String, content, mt.String)

    path = bd.normalize_path(path)

    if not bd.exists(path) then
        rt.error("In bd.append_to_file: file at `", path, "` does not exist")
    end

    if not bd.is_file(path) then
        rt.error("In bd.append_to_file: object at `", path, "` is not a file")
    end

    local file = love.filesystem.openFile(path, "a")
    if not file then
        rt.error("In bd.append_to_file: unable to open file at `", path, "` for appending")
    end

    local write_success, write_error_maybe = pcall(file.write, file, content)
    file:close()

    if not write_success or write_error_maybe == false then
        rt.error("In bd.append_to_file: unable to append to file at `", path, "`: ", write_error_maybe)
    end
end

function bd.copy_file(source_file_path, destination_file_path)
    meta.typecheck(source_file_path, mt.String, destination_file_path, mt.String)

    source_file_path = bd.normalize_path(source_file_path)
    destination_file_path = bd.normalize_path(destination_file_path)

    if not bd.exists(source_file_path) then
        rt.error("In bd.copy_file: file at `", source_file_path, "` does not exist")
    end

    if not bd.is_file(source_file_path) then
        rt.error("In bd.copy_file: object at `", source_file_path, "` is not a file")
    end

    if bd.exists(destination_file_path) and not bd.is_file(destination_file_path) then
        rt.error("In bd.copy_file: destination `", destination_file_path, "` exists and is not a file")
    end

    local destination_directory = bd.get_directory_prefix(destination_file_path)
    if destination_directory ~= nil and destination_directory ~= "" and not bd.exists(destination_directory) then
        bd.create_directory(destination_directory)
    end

    local file_data, read_error = love.filesystem.read(source_file_path)
    if not file_data then
        rt.error("In bd.copy_file: unable to read file at `", source_file_path, "`: ", read_error)
    end

    local write_success, write_error = love.filesystem.write(destination_file_path, file_data)
    if not write_success then
        rt.error("In bd.copy_file: unable to write file to `", destination_file_path, "`: ", write_error)
    end
end

--- @brief remove a single file
function bd.remove_file(file_path)
    meta.typecheck(file_path, mt.String)

    file_path = bd.normalize_path(file_path)

    if not bd.exists(file_path) then
        rt.error("In bd.remove_file: file at `", file_path, "` does not exist")
    end

    if not bd.is_file(file_path) then
        rt.error("In bd.remove_file: object at `", file_path, "` is not a file")
    end

    local remove_success = love.filesystem.remove(file_path)
    if not remove_success then
        rt.error("In bd.remove_file: unable to remove file at `", file_path, "`")
    end
end

--- @brief recursively copy a directory and all its contents
function bd.copy_directory(source_directory_path, destination_directory_path)
    meta.typecheck(source_directory_path, mt.String, destination_directory_path, mt.String)

    source_directory_path = bd.normalize_path(source_directory_path)
    destination_directory_path = bd.normalize_path(destination_directory_path)

    if not bd.exists(source_directory_path) then
        rt.error("In bd.copy_directory: directory at `", source_directory_path, "` does not exist")
    end

    if not bd.is_directory(source_directory_path) then
        rt.error("In bd.copy_directory: object at `", source_directory_path, "` is not a directory")
    end

    if not bd.exists(destination_directory_path) then
        bd.create_directory(destination_directory_path)
    end

    if bd.exists(destination_directory_path) and not bd.is_directory(destination_directory_path) then
        rt.error("In bd.copy_directory: destination `", destination_directory_path, "` exists and is not a directory")
    end

    local items = love.filesystem.getDirectoryItems(source_directory_path)
    for item in values(items) do
        local source_item = source_directory_path .. "/" .. item
        local destination_item = destination_directory_path .. "/" .. item

        if bd.is_file(source_item) then
            bd.copy_file(source_item, destination_item)
        elseif bd.is_directory(source_item) then
            bd.copy_directory(source_item, destination_item)
        end
    end
end

--- @brief recursively remove a directory and all its contents
function bd.remove_directory(directory_path)
    meta.typecheck(directory_path, mt.String)

    directory_path = bd.normalize_path(directory_path)

    if not bd.exists(directory_path) then
        rt.error("In bd.remove_directory: directory at `", directory_path, "` does not exist")
    end

    if not bd.is_directory(directory_path) then
        rt.error("In bd.remove_directory: object at `", directory_path, "` is not a directory")
    end

    local items = love.filesystem.getDirectoryItems(directory_path)
    for item in values(items) do
        local item_path = directory_path .. "/" .. item

        if bd.is_file(item_path) then
            bd.remove_file(item_path)
        elseif bd.is_directory(item_path) then
            bd.remove_directory(item_path)
        end
    end

    local remove_success = love.filesystem.remove(directory_path)
    if not remove_success then
        rt.warning("In bd.remove_directory: unable to remove directory at `", directory_path, "`")
    end
end

--- @brief
function bd.copy(source_path, destination_path)
    meta.typecheck(source_path, mt.String, destination_path, mt.String)
    if bd.is_directory(source_path) then
        bd.copy_directory(source_path, destination_path)
    elseif bd.is_file(source_path) then
        bd.copy_file(source_path, destination_path)
    else
        rt.error("In bd.copy: object at `", source_path, "` is not a file or directory")
    end
end

--- @brief
function bd.remove(source_path)
    meta.typecheck(source_path, mt.String)
    if bd.is_directory(source_path) then
        bd.remove_directory(source_path)
    elseif bd.is_file(source_path) then
        bd.remove_file(source_path)
    else
        rt.error("In bd.remove: object at `", source_path, "` is not a file or directory")
    end
end

--- @brief
function bd.move_directory(source_path, destination_path)
    meta.typecheck(source_path, mt.String, destination_path, mt.String)
    source_path = bd.normalize_path(source_path)
    destination_path = bd.normalize_path(destination_path)

    local success, error_maybe = pcall(bd.copy_directory, source_path, destination_path)
    if success then
        bd.remove_directory(source_path)
    else
        rt.error(error_maybe)
    end
end

--- @brief
function bd.move_file(source_path, destination_path)
    meta.typecheck(source_path, mt.String, destination_path, mt.String)
    source_path = bd.normalize_path(source_path)
    destination_path = bd.normalize_path(destination_path)

    local success, error_maybe = pcall(bd.copy_file, source_path, destination_path)
    if success then
        bd.remove_file(source_path)
        return true
    else
        rt.error(error_maybe)
        return false
    end
end

--- @brief
function bd.move(source_path, destination_path)
    meta.typecheck(source_path, mt.String, destination_path, mt.String)

    source_path = bd.normalize_path(source_path)
    destination_path = bd.normalize_path(destination_path)

    if not bd.exists(source_path) then
        rt.error("In bd.move: object at `", source_path, "` does not exist")
    end

    if bd.is_file(source_path) then
        bd.move_file(source_path, destination_path)
    elseif bd.is_directory(source_path) then
        bd.move_directory(source_path, destination_path)
    else
        rt.error("In bd.move: object at `", source_path, "` is neither a file nor a directory")
    end
end

--- @brief safely run a lua file as code
--- @param path String path to file
--- @param should_sandbox Boolean? whether the file should be sandbox, true by default
--- @param fenv Table? custom environment
function bd.load(path, should_sandbox, fenv)
    if should_sandbox == nil then should_sandbox = true end
    meta.typecheck(path, mt.String, should_sandbox, mt.Boolean)

    local load_success, chunk_or_error, love_error = pcall(love.filesystem.load, path)
    if not load_success then
        rt.error("In bd.load: error when parsing file at `", path, "`: ", chunk_or_error)
        return nil
    end

    if love_error ~= nil then
        rt.error("In bd.load: error when loading file at `", path, "`: ", love_error)
        return nil
    end

    local chunk = chunk_or_error

    local setfenv = debug.setfenv or setfenv or _G._setfenv
    if setfenv ~= nil then
        if should_sandbox then
            if fenv == nil then
                setfenv(chunk, {})
            else
                setfenv(chunk, fenv)
            end
        else
            setfenv(chunk, _G)
        end
    end

    local chunk_success, value_or_error = pcall(chunk)
    if not chunk_success then
        rt.error("In bd.load: error when running file at `", path, "`: ", value_or_error)
        return nil
    end

    return value_or_error
end

function bd.load_string(source, should_sandbox, fenv)
    if should_sandbox == nil then should_sandbox = true end
    meta.typecheck(source, mt.String, should_sandbox, mt.Boolean)

    local load_success, chunk_or_error = pcall(loadstring or load, source)
    if not load_success then
        rt.error("In bd.load_string: error when parsing source string: ", chunk_or_error)
        return nil
    end

    local chunk = chunk_or_error

    local setfenv = debug.setfenv or setfenv or _G._setfenv
    if setfenv ~= nil then
        if should_sandbox then
            if fenv == nil then
                setfenv(chunk, {})
            else
                setfenv(chunk, fenv)
            end
        else
            setfenv(chunk, _G)
        end
    end

    local chunk_success, config_or_error = pcall(chunk)
    if not chunk_success then
        rt.error("In bd.load_string: error when running source string: ", config_or_error)
        return nil
    end

    return config_or_error
end

do
    local function _apply(path, f, visited)
        local normalized_path = bd.normalize_path(path)

        -- prevent loop on symlinks
        if visited[normalized_path] then return false end
        visited[normalized_path] = true

        if not bd.exists(path) or not bd.is_directory(path) then
            return false
        end

        local items = love.filesystem.getDirectoryItems(path)
        for item in values(items) do
            local full_path = bd.join_path(path, item)
            local type = bd.get_file_type(full_path)
            if type == bd.FileType.DIRECTORY then
                if _apply(full_path, f, visited) == true then
                    return true
                end
            else
                if f(full_path, item, path) == true then
                    return true -- signal exit
                end
            end
        end

        return false
    end

    --- @brief apply function to full paths of all items recursively
    --- @param path String
    --- @param f Function (directory, filename) -> nil
    function bd.apply_recursively(path, f)
        meta.typecheck(path, mt.String, f, mt.Function)

        local type = bd.get_file_type(path)
        if type == bd.FileType.DIRECTORY then
            local visited = {}
            _apply(path, f, visited)
        else
            f(path, bd.get_file_name(path, true))
        end
    end
end

--- @brief apply function to full paths of all items in directory (non-recursive)
function bd.apply(path, f)
    meta.typecheck(path, mt.String, f, mt.Function)

    if not bd.exists(path) then
        return
    end

    local type = bd.get_file_type(path)
    if type == bd.FileType.DIRECTORY then
        local items = love.filesystem.getDirectoryItems(path)
        for item in values(items) do
            local full_path = bd.join_path(path, item)
            if f(full_path, item, path) == true then
                return -- exit early if callback returns true
            end
        end
    else
        f(path)
    end
end

--- @brief
function bd.is_sound_file(filename)
    meta.typecheck(filename, mt.String)
    local extension = bd.get_file_extension(filename)
    if extension ~= nil then
        extension = string.lower(extension)
        return extension == "mp3"
            or extension == "wav"
            or extension == "ogg"
            or extension == "oga"
            or extension == "ogv"
            or extension == "flac"
    end
    return false
end

--- @brief
function bd.is_image_file(filename)
    meta.typecheck(filename, mt.String)
    local extension = bd.get_file_extension(filename)
    if extension ~= nil then
        extension = string.lower(extension)
        if extension == "png"
            or extension == "jpg"
            or extension == "jpeg"
            or extension == "bmp"
            or extension == "tga"
            or extension == "hdr"
            or extension == "pic"
            or extension == "exr"
        then
            return true
        end
    end

    return false
end

do
    local _always = function() return true end

    --- @brief
    function bd.generate_resource_ids(prefix, file_extension_checker)
        if file_extension_checker == nil then file_extension_checker = _always end
        meta.typecheck(prefix, mt.String, file_extension_checker, mt.Function)

        local id_to_path = {}
        bd.apply_recursively(prefix, function(filepath, filename)
            if file_extension_checker(filename) then
                local id = string.replace(filepath, prefix, "")
                id = string.replace(id, "%." .. bd.get_file_extension(filename), "")
                id = string.replace(id, "/", ".")
                id_to_path[id] = filepath
            end
        end)

        return id_to_path
    end
end