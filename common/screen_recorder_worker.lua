local main_to_worker, worker_to_main, MessageType = ...

require "include"
require "common.filesystem"
require "love.data"
require "love.image"
require "love.filesystem"
require "love.timer"

local USE_FFMPEG = true

if USE_FFMPEG then
    local function get_ffmpeg_version()
        local success, process = pcall(io.popen, "ffmpeg -version", "r")
        if success ~= true or process == nil then return nil end

        local output = process:read("*a")
        process:close()
        if output == nil then return nil end
        return output:match("([^\r\n]+)")
    end

    if get_ffmpeg_version() == nil then
        rt.fatal("In rt.ScreenRecorder.instantiate: `ffmpeg` is not installed or could not be executed")
        return
    end
end

local ffi = require "ffi"

local push_error = function(is_fatal, ...)
    worker_to_main:push({
        type = MessageType.ERROR,
        error = string.paste(...),
        traceback = debug.traceback(),
        fatal = (is_fatal == true)
    })
end
st
local shell_quote = function(s)
    if is_windows then
        -- cmd.exe: backslashes (redirects choke on `/`), no embedded quotes possible
        local converted = s:gsub("/", "\\"):gsub('"', "")
        return '"' .. converted .. '"'
    else
        local escaped = s:gsub("'", "'\\''")
        return "'" .. escaped .. "'"
    end
end

local read_file = function(path)
    local file = io.open(path, "rb")
    if file == nil then return nil end
    local contents = file:read("*a")
    file:close()
    return contents
end

local ffmpeg_pipe = nil
local ffmpeg_log_path = nil
local ffmpeg_frame_size = 0
local ffmpeg_failed = false
local ffmpeg_frame_count = 0

-- Closes the pipe (if open), collects anything ffmpeg wrote to stderr and reports it.
-- Returns true if ffmpeg finished without errors.
local finish_ffmpeg = function(context)
    local pipe = ffmpeg_pipe
    local log_path = ffmpeg_log_path
    ffmpeg_pipe = nil
    ffmpeg_log_path = nil

    local ok, close_a, close_b, close_c = true, nil, nil, nil
    if pipe ~= nil then
        -- closing stdin makes ffmpeg flush & finalize the file; pclose waits for exit
        ok, close_a, close_b, close_c = pcall(pipe.close, pipe)
    end

    local log = log_path and read_file(log_path) or nil
    if log ~= nil then
        log = log:gsub("%s+$", "")
    end

    -- LuaJIT (without 5.2 compat) returns just `true`; with compat it returns
    -- (true|nil, "exit"|"signal", code). Handle both.
    local exit_failed = false
    if ok and close_a == nil and close_b == "exit" and close_c ~= 0 then
        exit_failed = true
    end
    if not ok then
        exit_failed = true
        log = (log and log ~= "" and (log .. "\n") or "") .. tostring(close_a)
    end

    local has_errors = (log ~= nil and log ~= "") or exit_failed
    if has_errors then
        push_error(false, "ffmpeg reported errors (", context, "):\n",
            (log ~= nil and log ~= "") and log or ("exit code " .. tostring(close_c)))
    end

    if log_path ~= nil and not has_errors then
        os.remove(log_path)
    end
    -- on error the log is kept next to the output for inspection

    return not has_errors
end

local open_ffmpeg_pipe = function(path, width, height, framerate)
    if ffmpeg_pipe ~= nil then
        push_error(false, "Recording started while another is active, finishing the previous one")
        finish_ffmpeg("implicit end of previous recording")
    end

    ffmpeg_failed = false
    ffmpeg_frame_count = 0
    ffmpeg_frame_size = width * height * 4

    ffmpeg_log_path = path .. ".ffmpeg.log"

    local command = string.format(
        "ffmpeg -y -loglevel error -f rawvideo -pix_fmt rgba -s %dx%d -r %g -i - "
            .. "-c:v libx264 -preset ultrafast -pix_fmt yuv420p -crf 16 -f matroska %s 2> %s",
        width, height, framerate,
        shell_quote(path .. "/recording"),
        shell_quote(ffmpeg_log_path)
    )

    local pipe, err = io.popen(command, is_windows and "wb" or "w")
    if pipe == nil then
        ffmpeg_failed = true
        ffmpeg_log_path = nil
        push_error(false, "Failed to start ffmpeg: ", tostring(err))
        return
    end

    ffmpeg_pipe = pipe
end

local close_ffmpeg_pipe = function()
    if ffmpeg_pipe == nil and not ffmpeg_failed then
        return -- nothing was recording
    end
    finish_ffmpeg("end of recording")
    ffmpeg_failed = false
end

local write_to_ffmpeg_pipe = function(pointer, size)
    if ffmpeg_failed then return end -- already reported, drop frames until recording ends
    if ffmpeg_pipe == nil then
        push_error(false, "Received frame but no recording is active")
        ffmpeg_failed = true
        return
    end

    if size ~= ffmpeg_frame_size then
        push_error(false, "Frame size mismatch: got ", size, " bytes, expected ",
            ffmpeg_frame_size, ", frame skipped")
        return
    end

    -- copy out of the ImageData, which stays alive for the duration of this call
    local ok, write_ok, write_err = pcall(ffmpeg_pipe.write, ffmpeg_pipe, ffi.string(pointer, size))
    if ok and write_ok then
        ffmpeg_frame_count = ffmpeg_frame_count + 1
        return
    end

    -- Broken pipe: ffmpeg most likely exited. Reap it and report why.
    ffmpeg_failed = true
    push_error(false, "Failed to write frame ", ffmpeg_frame_count, " to ffmpeg: ",
        tostring(ok and write_err or write_ok))
    finish_ffmpeg("write failure")
end

-- main
local success, error_maybe = xpcall(function()
    local shutdown_active = false
    while true do
        local message
        if shutdown_active then
            message = main_to_worker:pop()
            if message == nil then return end
        else
            message = main_to_worker:demand()
        end

        if message.type == MessageType.RECORDING_START then
            if USE_FFMPEG then
                open_ffmpeg_pipe(
                    bd.normalize_path(bd.as_system_path(message.path)),
                    message.width,
                    message.height,
                    message.framerate
                )
            else

                -- noop, dir already exists
            end
        elseif message.type == MessageType.RECORDING_END then
            close_ffmpeg_pipe()
        elseif message.type == MessageType.FRAME then
            write_to_ffmpeg_pipe(message.data:getFFIPointer(), message.data:getSize())
        elseif message.type == MessageType.SHUTDOWN then
            shutdown_active = true
        else
            push_error(false, "Unhandled message type `", message.type, "`")
        end

        if shutdown_active ~= true then
            -- throttle
            love.timer.sleep(0.25 * 1 / 60)
        end
    end
end, function(error)
    return {
        error = tostring(error),
        traceback = debug.traceback()
    }
end) -- xpcall

-- make sure ffmpeg is always finalized, even on shutdown mid-recording or after a crash
pcall(close_ffmpeg_pipe)

local error_value = nil
local traceback = nil
if success ~= true then
    error_value = error_maybe.error
    traceback = error_maybe.traceback
    worker_to_main:push({
        type = MessageType.ERROR,
        error = error_value,
        traceback = traceback,
        fatal = true
    })
end

worker_to_main:push({
    type = MessageType.SHUTDOWN_RESPONSE,
    success = success,
    error = error_value,
    traceback = traceback
})