local main_to_worker, worker_to_main, MessageType = ...

require "include"
require "common.filesystem"
require "love.data"
require "love.image"
require "love.filesystem"
require "love.timer"
require "love.system"

local ffi_available, ffi = pcall(require, "ffi")
local USE_FFMPEG_PIPE = true and ffi_available
local LOG_LEVEL = "error"

-- ffmpeg config
local VIDEO_FILTER = '"format=rgba,scale=out_color_matrix=bt709:out_range=tv,format=yuva420p,setsar=1"'
local COLOR_FLAGS = table.concat({
    "-pix_fmt yuva420p",
    "-colorspace bt709",
    "-color_primaries bt709",
    "-color_trc bt709",
    "-color_range tv"
}, " ")

local TEMP_NAME = "recording"

local STATE = {
    frame_pattern = "_%06d",
    frame_format = "qoi",
    ffmpeg_pipe = nil,
    active_directory = nil,
    recording_failed = false,
    frame_counter = 0
}

do
    -- verify ffmpeg is installed
    local function get_ffmpeg_version()
        local success, process = pcall(io.popen, "ffmpeg -version", "r")
        if success ~= true or process == nil then return nil end

        local output = process:read("*a")
        process:close()
        if output == nil then return nil end
        return string.match(output, "([^\r\n]+)")
    end

    if get_ffmpeg_version() == nil then
        rt.fatal("In rt.ScreenRecorder.instantiate: `ffmpeg` is not installed or could not be executed")
        return
    end
end

local _is_windows = love.system.getOS() == "Windows"

local function quote(path)
    if _is_windows then
        return '"' .. path .. '"'
    else
        return "'" .. path:gsub("'", "'\\''") .. "'"
    end
end

local function run_ffmpeg(command, output_path)
    command = command .. " 2>&1 && echo __EXIT__0 || echo __EXIT__1"

    local success, process = pcall(io.popen, command, "r")
    if not success or process == nil then
        return false, "failed to launch ffmpeg: " .. tostring(process)
    end

    local output = process:read("*a") or ""
    process:close()

    local log, status = string.match(output, "^(.*)__EXIT__(%d)%s*$")

    if status == "0" then
        return true, output_path
    end

    log = string.match(log or output, "^%s*(.-)%s*$")
    if log == "" then log = "(no output)" end

    return false, string.format(
        "ffmpeg failed to write `%s`:\n%s",
        output_path,
        log
    )
end

if ffi ~= nil then
    ffi.cdef[[
        void *popen(const char *command, const char *mode);
        int pclose(void *stream);
        void *_popen(const char *command, const char *mode);
        int _pclose(void *stream);
        size_t fwrite(const void *ptr, size_t size, size_t count, void *stream);
        int fflush(void *stream);
    ]]
end

local open_ffmpeg_pipe = function(path, width, height, fps)
    path = bd.as_system_path(bd.normalize_path(path))
    local is_windows = _is_windows
    local output_path = bd.join_path(path, TEMP_NAME .. ".mkv")

    if STATE.ffmpeg_pipe ~= nil then
        return false, "an ffmpeg pipe is already open"
    end

    STATE.ffmpeg_width = width
    STATE.ffmpeg_height = height
    STATE.ffmpeg_frame_bytes = width * height * 4

    local quoted_output = quote(output_path)
    local command = table.concat({
        "ffmpeg",
        "-y", -- overwrite
        "-nostdin",
        "-hide_banner",
        "-loglevel " .. LOG_LEVEL,
        "-f rawvideo", -- headerless pixeldata
        "-pixel_format rgba", -- 4 byte rgba8
        "-video_size " .. tostring(width) .. "x" .. tostring(height),
        "-framerate " .. tostring(fps),
        "-i -", -- read from stdin
        "-an", -- no audio stream
        "-vf", VIDEO_FILTER,
        "-c:v libvpx-vp9", -- encode video as VP9 with alpha
        "-deadline realtime", -- keep up in real time
        "-cpu-used 8", -- fastest libvpx mode
        "-crf 20", -- constant quality
        "-b:v 0", -- use constant-quality mode
        "-auto-alt-ref 0", -- required for VP9 alpha
        "-g", tostring(fps * 2), -- keyframe frequency
        COLOR_FLAGS,
        "-flush_packets 1",  -- write immediately
        "-f matroska",
        "-live 1",
        "-cluster_time_limit 1000", -- start new matroska cluster every 1000ms
        quoted_output
    }, " ")

    local success, pipe_or_error = pcall(function()
        if is_windows then
            return ffi.C._popen(command, "wb")
        else
            return ffi.C.popen(command, "w")
        end
    end)

    if not success or pipe_or_error == nil then
        STATE.ffmpeg_width = nil
        STATE.ffmpeg_height = nil
        STATE.ffmpeg_frame_bytes = nil
        return false, "failed to open ffmpeg stdin pipe: " .. tostring(pipe_or_error)
    end

    STATE.ffmpeg_pipe = pipe_or_error
    return true, nil
end

local close_ffmpeg_pipe = function()
    local pipe = STATE.ffmpeg_pipe
    if pipe == nil then
        return false, "ffmpeg pipe is not open"
    end

    STATE.ffmpeg_pipe = nil
    STATE.ffmpeg_frame_bytes = nil
    STATE.ffmpeg_width = nil
    STATE.ffmpeg_height = nil

    local success, status = pcall(function()
        if _is_windows then
            return ffi.C._pclose(pipe)
        else
            return ffi.C.pclose(pipe)
        end
    end)

    if not success then
        return false, "failed to close ffmpeg pipe: " .. tostring(status)
    end
    if status ~= 0 then
        return false, "ffmpeg exited with status " .. tostring(status)
    end

    return true, nil
end

local write_to_ffmpeg_pipe = function(cdata)
    local pipe = STATE.ffmpeg_pipe
    if pipe == nil then
        return false, "ffmpeg pipe is not open"
    end

    local frame_bytes = STATE.ffmpeg_frame_bytes
    if frame_bytes == nil then
        return false, "ffmpeg frame size is not initialized"
    end

    -- fwrite may write fewer bytes than requested, advance manually
    local pointer = ffi.cast("const unsigned char *", cdata)
    local written = 0
    while written < frame_bytes do
        local count = ffi.C.fwrite(pointer + written, 1, frame_bytes - written, pipe)
        if count == 0 then
            return false, "failed to write frame data to ffmpeg stdin"
        end
        written = written + tonumber(count)
    end

    if ffi.C.fflush(pipe) ~= 0 then
        return false, "failed to flush frame data to ffmpeg stdin"
    end

    return true, nil
end

local matroska_to_webm = function(path)
    local native_path = path
    path = bd.normalize_path(bd.as_system_path(path))
    local input_path = bd.join_path(path, TEMP_NAME .. ".mkv")
    local output_path = bd.join_path(path, TEMP_NAME .. ".webm")

    local command = table.concat({
        "ffmpeg",
        "-y",
        "-nostdin",
        "-hide_banner",
        "-loglevel " .. LOG_LEVEL,
        "-fflags +genpts", -- regenerate presentation timestamps, live mkv has imperfect ones
        "-i", quote(input_path),
        "-map 0:v:0", -- take only first video stream, drop others
        "-c:v copy", -- remux without re-encoding
        "-avoid_negative_ts make_zero", -- shift timestamps so the video starts at 0
        "-map_metadata -1", -- strip mkv-specific metadata (encoder tags, etc.)
        "-metadata:s:v:0 alpha_mode=1", -- preserve WebM transparency metadata
        "-f webm",
        quote(output_path)
    }, " ")

    local success, result = run_ffmpeg(command, output_path)
    if not success then
        return false, result
    end

    pcall(bd.remove_file, bd.join_path(native_path, TEMP_NAME .. ".mkv"))
    return true, nil
end

local qoi_to_webm = function(path, framerate)
    path = bd.normalize_path(bd.as_system_path(path))

    if STATE.frame_counter == 0 then
        return false, "no frames were recorded, nothing to encode"
    end

    local input_pattern = bd.join_path(path, STATE.frame_pattern .. ".qoi")
    local output_path = bd.join_path(path, TEMP_NAME .. ".webm")

    local command = table.concat({
        "ffmpeg",
        "-y",
        "-nostdin",
        "-hide_banner",
        "-loglevel " .. LOG_LEVEL,
        "-framerate", tostring(framerate),
        "-c:v qoi", -- input format: qoi
        "-i", quote(input_pattern),
        "-vf", VIDEO_FILTER,
        "-c:v libvpx-vp9", -- encode video as VP9 with alpha
        "-deadline best", -- encoding
        "-crf 20", -- constant quality
        "-b:v 0", -- use constant-quality mode
        "-auto-alt-ref 0", -- required for VP9 alpha
        COLOR_FLAGS,
        "-r", tostring(framerate),
        "-g", tostring(framerate * 2), -- keyframe frequency
        "-an", -- no audio stream
        "-f webm",
        quote(output_path)
    }, " ")

    local success, result = run_ffmpeg(command, output_path)
    if not success then
        return false, result
    else
        return true, nil
    end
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
            STATE.active_directory = message.path
            STATE.frame_counter = 0
            STATE.framerate = message.framerate
            STATE.frame_pattern = message.frame_name_pattern or STATE.frame_pattern
            STATE.recording_failed = false

            local directory_success, directory_error = pcall(function()
                if not bd.exists(STATE.active_directory) then
                    bd.create_directory(STATE.active_directory)
                end
            end)

            if not directory_success then
                STATE.recording_failed = true
                worker_to_main:push({
                    type = MessageType.ERROR,
                    error = "In rt.ScreenRecorder: failed to create directory: " .. tostring(directory_error),
                    traceback = debug.traceback(),
                    fatal = false
                })
            else
                if USE_FFMPEG_PIPE then
                    local success, result = open_ffmpeg_pipe(STATE.active_directory, message.width, message.height, message.framerate)
                    if not success then
                        STATE.recording_failed = true
                        worker_to_main:push({
                            type = MessageType.ERROR,
                            error = "In rt.ScreenRecorder: " .. result,
                            traceback = debug.traceback(),
                            fatal = false
                        })
                    end
                else
                    -- noop in qoi mode
                end
            end

            rt.log("In rt.ScreenRecorder: recording to `", STATE.active_directory, "`")
        elseif message.type == MessageType.RECORDING_END then
            local recording_path = STATE.active_directory
            local video_path = nil

            rt.log("In rt.ScreenRecorder: stopping recording to `", recording_path, "`")

            if USE_FFMPEG_PIPE and STATE.ffmpeg_pipe ~= nil then
                local closed, close_error = close_ffmpeg_pipe()

                if not closed and STATE.recording_failed ~= true then
                    STATE.recording_failed = true
                    worker_to_main:push({
                        type = MessageType.ERROR,
                        error = "In rt.ScreenRecorder: " .. tostring(close_error),
                        traceback = debug.traceback(),
                        fatal = false
                    })
                end
            end

            if STATE.recording_failed ~= true then
                local success, error_maybe

                if USE_FFMPEG_PIPE then
                    success, error_maybe = matroska_to_webm(recording_path)
                else
                    success, error_maybe = qoi_to_webm(
                        recording_path,
                        STATE.framerate
                    )

                    if success then
                        for i = 0, STATE.frame_counter - 1 do
                            pcall(bd.remove_file, bd.join_path(
                                recording_path,
                                string.format(STATE.frame_pattern, i) .. "." .. STATE.frame_format
                            ))
                        end
                    end
                end

                if not success then
                    STATE.recording_failed = true
                    worker_to_main:push({
                        type = MessageType.ERROR,
                        error = "In rt.ScreenRecorder: " .. tostring(error_maybe),
                        traceback = debug.traceback(),
                        fatal = false
                    })
                end
            end

            if STATE.recording_failed ~= true then
                local from = bd.join_path(recording_path, TEMP_NAME .. ".webm")
                local parent = bd.get_parent_directory(recording_path)

                local to
                if parent ~= nil then
                    to = bd.join_path(
                        parent,
                        bd.get_file_name(recording_path) .. ".webm"
                    )

                    local call_success, move_success =
                    pcall(bd.move_file, from, to)

                    if call_success and move_success == true then
                        video_path = to

                        local cleanup_success, cleanup_error =
                        pcall(bd.remove_directory, recording_path)

                        if not cleanup_success then
                            worker_to_main:push({
                                type = MessageType.ERROR,
                                error = "In rt.ScreenRecorder: failed to remove `" ..
                                    tostring(recording_path) .. "`: " ..
                                    tostring(cleanup_error),
                                traceback = debug.traceback(),
                                fatal = false
                            })
                        end
                    else
                        STATE.recording_failed = true
                        local reason = call_success
                            and "bd.move_file returned false"
                            or tostring(move_success)

                        worker_to_main:push({
                            type = MessageType.ERROR,
                            error = string.paste(
                                "In rt.ScreenRecorder: failed to move file from `",
                                from, "` to `", to, "`: ", reason
                            ),
                            traceback = debug.traceback(),
                            fatal = false
                        })
                    end
                else
                    STATE.recording_failed = true
                    worker_to_main:push({
                        type = MessageType.ERROR,
                        error = "In rt.ScreenRecorder: recording directory has no parent",
                        traceback = debug.traceback(),
                        fatal = false
                    })
                end
            end

            if STATE.recording_failed ~= true then
                rt.log("In rt.ScreenRecorder: exported video to `", bd.as_system_path(video_path), "`")
            end

            STATE.active_directory = nil
            STATE.recording_failed = false

            worker_to_main:push({
                type = MessageType.RECORDING_DONE,
                path = video_path
            })
        elseif message.type == MessageType.FRAME then
            if STATE.recording_failed ~= true then
                local success, result = pcall(function()
                    if USE_FFMPEG_PIPE then
                        local written, write_error = write_to_ffmpeg_pipe(message.data:getFFIPointer())
                        if not written then _G.error(write_error) end
                    else
                        message.data:encode(STATE.frame_format, bd.join_path(
                            STATE.active_directory,
                            string.format(STATE.frame_pattern, message.frame_index) .. "." .. STATE.frame_format
                        ))
                    end

                    if message.frame_index == 1 then
                        message.data:encode("png", "recordings/dbg.png")
                    end
                end)

                if success then
                    STATE.frame_counter = STATE.frame_counter + 1
                else
                    STATE.recording_failed = true
                    worker_to_main:push({
                        type = MessageType.ERROR,
                        error = "In rt.ScreenRecorder: " .. tostring(result),
                        traceback = debug.traceback(),
                        fatal = false
                    })
                end
            end

            message.data:release()
        elseif message.type == MessageType.SHUTDOWN then
            shutdown_active = true
        else
            worker_to_main:push({
                type = MessageType.ERROR,
                error = string.paste("Unhandled message type `", message.type, "`)"),
                traceback = debug.traceback(),
                fatal = true
            })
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