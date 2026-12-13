--=============================================================================
-- job.lua ---
-- Copyright (c) 2016-2022 Wang Shidong & Contributors
-- Author: Wang Shidong < wsdjeg@outlook.com >
-- URL: https://spacevim.org
-- License: GPLv3
--=============================================================================

--- @class JobObjState
--- @field exit_code? integer
--- @field exit_signal? integer
--- @field exited boolean
--- @field pid string|integer
--- @field stderr? uv.uv_pipe_t
--- @field stderr_eof string
--- @field stdin? uv.uv_pipe_t
--- @field stdin_closing? boolean  -- stdin shutdown in progress (flushing writes)
--- @field stdout? uv.uv_pipe_t
--- @field stdout_eof string

--- @class JobOpts
--- @field clear_env? boolean
--- @field cwd? string
--- @field detached? boolean
--- @field encoding? string
--- @field env? table<string, string|number>
--- @field on_exit? fun(id: integer, code: integer, signin: integer)
--- @field on_stderr? function
--- @field on_stdout? function
--- @field raw? boolean
--- @field timeout? integer

--- @class JobObj
--- @field handle uv.uv_process_t
--- @field id integer
--- @field opt JobOpts
--- @field state JobObjState

--- @class Job
local M = {}

local uv = vim.uv or vim.loop

local _jobs, _jobid = {}, 0 --- @type table<string, JobObj>, integer

local is_win = vim.fn.has('win32') == 1

--- Split a raw stdout/stderr chunk into complete lines, keeping the trailing
--- partial line in {eof} so the next chunk continues it.
---
--- @param eof string    -- pending partial line from the previous chunk
--- @param data string   -- raw chunk from the pipe
--- @return string eof   -- pending partial line for the next chunk
--- @return string[] std_data -- complete lines
local function buffered_data(eof, data)
  data = data:gsub('\r\n', '\n')
  local std_data = vim.split(data, '\n')
  if #std_data > 1 then
    std_data[1] = eof .. std_data[1]
    eof = std_data[#std_data] == '' and '' or std_data[#std_data]
    table.remove(std_data, #std_data)
  elseif #std_data == 1 then
    if std_data[1] == '' and eof ~= '' then
      std_data = { eof }
      eof = ''
    elseif std_data[1] == '' and eof == '' then
      std_data = {}
    elseif std_data[#std_data] ~= '' then
      -- No newline in this chunk: append to the pending partial line.
      -- Overwriting would drop everything buffered so far (e.g. a single-line
      -- JSON body larger than the pipe read chunk, ~64KB).
      eof, std_data = eof .. std_data[#std_data], {}
    end
  end
  -- A chunk boundary may split "\r\n" into a trailing "\r" here and the real
  -- "\n" in the next chunk; drop the orphan carriage return.
  return (eof:gsub('\r$', '')), std_data
end

--- Internal (exported for tests only, not part of the public API)
---
--- @type fun(eof: string, data: string): eof: string, std_data: string[]
M._buffered_data = buffered_data

--- Gracefully end the outgoing side of the stdin pipe.
---
--- `uv_shutdown()` waits for every queued write to complete before the stream
--- is torn down, whereas `close()` drops whatever libuv still had buffered.
--- Using close() here truncates any payload that `send()` has not flushed yet
--- (e.g. a few hundred lines written in one burst), so always shutdown first.
---
--- @param state JobObjState
--- @return nil
local function shutdown_stdin(state)
  local stdin = state.stdin
  if not stdin or stdin:is_closing() or state.stdin_closing then
    return
  end
  state.stdin_closing = true

  local closed = false
  --- @param err? string
  local function finish(err)
    closed = true
    state.stdin_closing = false
    -- `err` (EPIPE/EOF, peer already gone) is harmless: the channel is dead
    -- either way, and the exit callback reports the real outcome.
    if not stdin:is_closing() then
      stdin:close()
    end
  end

  local ok = pcall(function()
    stdin:shutdown(finish)
  end)
  if not ok and not closed then
    -- Shutdown is not supported on this handle (already half-closed); just
    -- close it and stop accepting further writes.
    state.stdin_closing = false
    if not stdin:is_closing() then
      stdin:close()
    end
  end
end

--- Internal (exported for tests only, not part of the public API)
---
--- @type fun(state: JobObjState): nil
M._shutdown_stdin = shutdown_stdin

--- @param id integer
--- @param handle uv.uv_process_t
--- @param opt JobOpts
--- @param state JobObjState
--- @return JobObj obj
local function new_job_obj(id, handle, opt, state)
  return { --- @type JobObj
    id = id,
    handle = handle,
    opt = opt,
    state = state,
  }
end

--- @return table<string, string> env
local function default_dev() -- {{{
  local env = vim.fn.environ() --[[@as table<string, string>]]
  env.NVIM = vim.v.servername
  env.NVIM_LISTEN_ADDRESS = nil
  env.NVIM_LOG_FILE = nil
  env.VIMRUNTIME = nil
  return env
end
-- }}}

--- @param env table<string, string|number>
--- @param clear_env boolean
--- @return string[]|table<string, string|number> renv
local function setup_env(env, clear_env) -- {{{
  if clear_env then
    return env
  end

  local renv = {} --- @type string[]
  for k, v in pairs(vim.tbl_extend('force', default_dev(), env or {})) do
    table.insert(renv, ('%s=%s'):format(k, tostring(v)))
  end
  return renv
end
-- }}}

--- Spawns {cmd} as a job.
--- {cmd} can be a string or a table of strings. If {cmd} is a string, it will be
--- executed through the shell. If {cmd} is a table, it will be executed directly.
--- {opts} is a table of job options (see JobOpts).
---
--- Returns an integer, which is the job id if job runs successfully:
--- 	job id: if job started successfully
--- 	0: if type of {cmd} is wrong
--- 	-1: if {cmd}[1] is not executable
--- 	-2: if {opts}.cwd is not a directory
---
--- @param cmd string[]|string
--- @param opts JobOpts
--- @return integer job_id
function M.start(cmd, opts)
  if opts and opts.cwd and vim.fn.isdirectory(opts.cwd) ~= 1 then
    return -2
  end
  if not vim.list_contains({ 'string', 'table' }, type(cmd)) then
    return 0
  end
  opts = opts or {}
  if type(cmd) == 'string' and cmd == '' then
    return 0
  end

  local command, argv = '', {} --- @type string, string[]
  if type(cmd) == 'table' and #cmd == 0 then
    return 0
  end
  if type(cmd) == 'string' then
    local shell = vim.fn.split(vim.o.shell)
    local shellcmdflag = vim.fn.split(vim.o.shellcmdflag)
    -- :call jobstart(split(&shell) + split(&shellcmdflag) + ['{cmd}'])
    command = shell[1]
    argv = vim.list_slice(shell, 2)
    for _, v in ipairs(shellcmdflag) do
      table.insert(argv, v)
    end
    table.insert(argv, cmd)
  else
    for _, v in ipairs(cmd) do
      if type(v) ~= 'string' then
        return 0
      end
    end
    command = cmd[1]
    if command == '' then
      return 0
    end
    if vim.fn.executable(command) == 0 then
      return -1
    end
    argv = vim.list_slice(cmd, 2)
  end
  if is_win then
    local cmd1 = vim.fn.exepath(command)
    if cmd1 ~= '' then
      command = cmd1
    end
  end

  local stdin = uv.new_pipe()
  local stdout = uv.new_pipe()
  local stderr = uv.new_pipe()

  --- @diagnostic disable-next-line:missing-fields
  local opt = { --- @type uv.spawn.options
    args = argv,
    cwd = opts.cwd,
    detached = opts.detached,
    env = setup_env(opts.env, opts.clear_env),
    hide = true,
    stdio = { stdin, stdout, stderr },
  }
  _jobid = _jobid + 1
  local current_id = _jobid
  local exit_cb
  -- https://github.com//neovim/neovim/blob/d9353bd44285a9a3abbe97410730fbf9a252aee3/runtime/lua/vim/_system.lua#L275
  -- #30846: Do not close stdout/stderr here, as they may still have data to
  -- read. They will be closed in uv.read_start on EOF.
  if opts.on_exit and vim.is_callable(opts.on_exit) then
    --- @param code integer
    --- @param signin integer
    exit_cb = function(code, signin)
      if stdin and not stdin:is_closing() then
        stdin:close()
      end
      local job = _jobs['jobid_' .. current_id]
      if job and job.state then
        job.state.exited = true
        job.state.exit_code = code
        job.state.exit_signal = signin
      end

      if job and job.handle and not job.handle:is_closing() then
        job.handle:close()
      end

      vim.schedule(function()
        opts.on_exit(current_id, code, signin)
      end)
    end
  else
    --- @param code integer
    --- @param signin integer
    exit_cb = function(code, signin)
      if stdin and not stdin:is_closing() then
        stdin:close()
      end
      local job = _jobs['jobid_' .. current_id]
      if job and job.state then
        job.state.exited = true
        job.state.exit_code = code
        job.state.exit_signal = signin
      end

      if job and job.handle and not job.handle:is_closing() then
        job.handle:close()
      end
    end
  end

  local handle, pid = uv.spawn(command, opt, exit_cb)

  -- if handle is nil, we need to close all std channel
  if not handle then
    if stdin and not stdin:is_closing() then
      stdin:close()
    end
    if stdout and not stdout:is_closing() then
      stdout:close()
    end
    if stderr and not stderr:is_closing() then
      stderr:close()
    end
    return -1
  end

  _jobs['jobid_' .. _jobid] = new_job_obj(_jobid, handle, opts, {
    exited = false,
    pid = pid,
    stderr = stderr,
    stderr_eof = '',
    stdin = stdin,
    stdin_closing = false,
    stdout = stdout,
    stdout_eof = '',
  })
  -- logger.debug(vim.inspect(_jobs['jobid_' .. _jobid]))
  if opts.on_stdout and vim.is_callable(opts.on_stdout) then
    local nparams = debug.getinfo(opts.on_stdout).nparams

    -- Raw mode: no buffering, pass raw data chunks directly
    if opts.raw then
      uv.read_start(stdout, function(_, data)
        if data then
          vim.schedule(function()
            if opts.encoding then
              data = vim.fn.iconv(data, opts.encoding, 'utf-8')
            end
            if nparams == 2 then
              opts.on_stdout(current_id, { data })
            else
              opts.on_stdout(current_id, { data }, 'stdout')
            end
          end)
        else
          -- EOF
          if stdout and not stdout:is_closing() then
            stdout:close()
          end
        end
      end)
    else
      -- Default: line-buffered mode
      if nparams == 2 then
        uv.read_start(stdout, function(_, data)
          if data then
            local stdout_data
            _jobs['jobid_' .. current_id].state.stdout_eof, stdout_data =
              buffered_data(
                _jobs['jobid_' .. current_id].state.stdout_eof,
                data
              )
            if #stdout_data > 0 then
              vim.schedule(function()
                if opts.encoding then
                  stdout_data = vim.tbl_map(function(t)
                    return vim.fn.iconv(t, opts.encoding, 'utf-8')
                  end, stdout_data)
                end
                opts.on_stdout(current_id, stdout_data)
              end)
            end
            return
          end

          if _jobs['jobid_' .. current_id].state.stdout_eof ~= '' then
            local stdout_data =
              { _jobs['jobid_' .. current_id].state.stdout_eof }
            _jobs['jobid_' .. current_id].state.stdout_eof = ''
            vim.schedule(function()
              if opts.encoding then
                stdout_data = vim.tbl_map(function(t)
                  return vim.fn.iconv(t, opts.encoding, 'utf-8')
                end, stdout_data)
              end
              opts.on_stdout(current_id, stdout_data)
            end)
          end
          if stdout and not stdout:is_closing() then
            stdout:close()
          end
        end)
      else
        uv.read_start(stdout, function(_, data)
          if data then
            local stdout_data
            _jobs['jobid_' .. current_id].state.stdout_eof, stdout_data =
              buffered_data(
                _jobs['jobid_' .. current_id].state.stdout_eof,
                data
              )
            if #stdout_data > 0 then
              vim.schedule(function()
                if opts.encoding then
                  stdout_data = vim.tbl_map(function(t)
                    return vim.fn.iconv(t, opts.encoding, 'utf-8')
                  end, stdout_data)
                end
                opts.on_stdout(current_id, stdout_data, 'stdout')
              end)
            end
            return
          end

          if _jobs['jobid_' .. current_id].state.stdout_eof ~= '' then
            local stdout_data =
              { _jobs['jobid_' .. current_id].state.stdout_eof }
            _jobs['jobid_' .. current_id].state.stdout_eof = ''
            vim.schedule(function()
              if opts.encoding then
                stdout_data = vim.tbl_map(function(t)
                  return vim.fn.iconv(t, opts.encoding, 'utf-8')
                end, stdout_data)
              end
              opts.on_stdout(current_id, stdout_data, 'stdout')
            end)
          end
          if stdout and not stdout:is_closing() then
            stdout:close()
          end
        end)
      end
    end
  else
    uv.read_start(stdout, function(_, data)
      if not data and stdout and not stdout:is_closing() then
        stdout:close()
      end
    end)
  end

  if opts.on_stderr and vim.is_callable(opts.on_stderr) then
    local nparams = debug.getinfo(opts.on_stderr).nparams

    -- Raw mode: no buffering, pass raw data chunks directly
    if opts.raw then
      uv.read_start(stderr, function(_, data)
        if data then
          vim.schedule(function()
            if opts.encoding then
              data = vim.fn.iconv(data, opts.encoding, 'utf-8')
            end
            if nparams == 2 then
              opts.on_stderr(current_id, { data })
            else
              opts.on_stderr(current_id, { data }, 'stderr')
            end
          end)
        elseif stderr and not stderr:is_closing() then
          -- EOF
          stderr:close()
        end
      end)
    else
      -- Default: line-buffered mode
      if nparams == 2 then
        uv.read_start(stderr, function(_, data)
          if data then
            local stderr_data
            _jobs['jobid_' .. current_id].state.stderr_eof, stderr_data =
              buffered_data(
                _jobs['jobid_' .. current_id].state.stderr_eof,
                data
              )
            if #stderr_data > 0 then
              vim.schedule(function()
                if opts.encoding then
                  stderr_data = vim.tbl_map(function(t)
                    return vim.fn.iconv(t, opts.encoding, 'utf-8')
                  end, stderr_data)
                end
                opts.on_stderr(current_id, stderr_data)
              end)
            end
            return
          end

          if _jobs['jobid_' .. current_id].state.stderr_eof ~= '' then
            local stderr_data =
              { _jobs['jobid_' .. current_id].state.stderr_eof }
            _jobs['jobid_' .. current_id].state.stderr_eof = ''
            vim.schedule(function()
              if opts.encoding then
                stderr_data = vim.tbl_map(function(t)
                  return vim.fn.iconv(t, opts.encoding, 'utf-8')
                end, stderr_data)
              end
              opts.on_stderr(current_id, stderr_data)
            end)
          end
          if stderr and not stderr:is_closing() then
            stderr:close()
          end
        end)
      else
        uv.read_start(stderr, function(_, data)
          if data then
            local stderr_data
            _jobs['jobid_' .. current_id].state.stderr_eof, stderr_data =
              buffered_data(
                _jobs['jobid_' .. current_id].state.stderr_eof,
                data
              )
            if #stderr_data > 0 then
              vim.schedule(function()
                if opts.encoding then
                  stderr_data = vim.tbl_map(function(t)
                    return vim.fn.iconv(t, opts.encoding, 'utf-8')
                  end, stderr_data)
                end
                opts.on_stderr(current_id, stderr_data, 'stderr')
              end)
            end
            return
          end

          if _jobs['jobid_' .. current_id].state.stderr_eof ~= '' then
            local stderr_data =
              { _jobs['jobid_' .. current_id].state.stderr_eof }
            _jobs['jobid_' .. current_id].state.stderr_eof = ''
            vim.schedule(function()
              if opts.encoding then
                stderr_data = vim.tbl_map(function(t)
                  return vim.fn.iconv(t, opts.encoding, 'utf-8')
                end, stderr_data)
              end
              opts.on_stderr(current_id, stderr_data, 'stderr')
            end)
          end
          if stderr and not stderr:is_closing() then
            stderr:close()
          end
        end)
      end
    end
  else
    uv.read_start(stderr, function(_, data)
      if not data and stderr and not stderr:is_closing() then
        stderr:close()
      end
    end)
  end

  if opts.timeout then
    local timer = uv.new_timer()
    if timer then
      timer:start(opts.timeout, 0, function()
        timer:stop()
        timer:close()
        M.stop(current_id, 15)
      end)
    end
  end

  return current_id
end

--- Writes {payload} to the stdin of {job} in a single libuv write request.
---
--- A single request keeps the ordering trivial and avoids one syscall-queue
--- entry per line; the data is flushed by shutdown_stdin() on EOF.
---
--- @param job JobObj
--- @param payload string
--- @return nil
local function write_stdin(job, payload)
  local stdin = job.state.stdin
  if not stdin or stdin:is_closing() or job.state.stdin_closing then
    return
  end
  -- The callback is required so a failed write (EPIPE, child already gone)
  -- does not surface as an unhandled error.
  stdin:write(payload, function() end)
end

--- Sends {data} to stdin of job {id}.
--- {id} is the Job ID returned by Job.start().
--- {data} may be a string or a table of strings; every element is written as
--- its own line (a trailing newline is appended when missing). If {data} is
--- nil, or not a string/table, stdin is closed.
---
--- Lines are queued asynchronously; call `chanclose(id, 'stdin')` (or send
--- nil) to flush them and signal EOF. Sending after stdin was closed is a
--- no-op, mirroring `vim.fn.chansend()`.
---
--- NOTE: If job {id} does not exist or has no stdin stream, an error is raised.
---
--- @param id integer
--- @param data? string[]|string
function M.send(id, data)
  local job = _jobs['jobid_' .. id]
  assert(job ~= nil, 'Unable to find job: ' .. id)

  local stdin = job.state.stdin
  assert(stdin ~= nil, 'no stdin stream for jobid:' .. id)

  if not (data and vim.list_contains({ 'table', 'string' }, type(data))) then
    -- nil (or an unsupported payload type) ends the input, as in jobstart().
    shutdown_stdin(job.state)
    return
  end

  local payload --- @type string
  if type(data) == 'table' then
    -- An empty table writes nothing and keeps stdin open.
    if #data == 0 then
      return
    end
    local lines = {} --- @type string[]
    for _, v in ipairs(data) do
      lines[#lines + 1] = (v == nil and '' or tostring(v)) .. '\n'
    end
    payload = table.concat(lines)
  else
    payload = data .. '\n'
  end

  write_stdin(job, payload)
end

--- Closes channel {t} of job {id}.
--- {id} is the Job ID returned by Job.start().
--- {t} can be 'stdin', 'stdout', or 'stderr'.
---
--- Closing 'stdin' shuts down the write side gracefully: pending sends are
--- flushed first and the child then sees EOF. Closing 'stdout'/'stderr'
--- simply stops reading that channel.
---
--- NOTE: If job {id} does not exist or {t} is invalid, an error is raised.
---
--- @param id integer
--- @param t 'stdin'|'stdout'|'stderr'
function M.chanclose(id, t)
  assert(_jobs['jobid_' .. id] ~= nil, 'Unable to find job: ' .. id)
  assert(
    vim.list_contains({ 'stdout', 'stderr', 'stdin' }, t),
    'type can only be: stdout, stdin or stderr'
  )

  local job = _jobs['jobid_' .. id]

  if t == 'stdin' then
    -- Safe to call repeatedly: shutdown_stdin() bails out when the pipe is
    -- already closing. Using close() directly here would drop data still queued
    -- by send() and truncate large payloads.
    shutdown_stdin(job.state)
    return
  end

  local stream = job.state[t] --[[@as uv.uv_pipe_t|nil]]
  if stream and not stream:is_closing() then
    stream:close()
  end
end

--- Stops job {id} by sending {signal}.
--- {id} is the Job ID returned by Job.start().
--- {signal} is the signal number to send (e.g., 9 for SIGKILL).
---
--- NOTE: If job {id} does not exist, this function does nothing.
---
--- @param id integer
--- @param signal integer
function M.stop(id, signal)
  if id and _jobs['jobid_' .. id] and _jobs['jobid_' .. id].handle then
    _jobs['jobid_' .. id].handle:kill(signal)
  end
end

--- @param id integer
--- @return boolean running
function M.is_running(id)
  local job = _jobs['jobid_' .. id]
  return job ~= nil and not job.state.exited
end

--- Waits for Job and it's on_exit handler to complete.
--- {id} is the Job ID of returned by Job.start() function.
--- {timeout} is the maximum waiting time in milliseconds. If
--- omitted or -1, wait forever.
---
--- Returns a integer, which is the status of specific job:
--- 	Exit-code, if the job exited
--- 	-1 if the timeout was exceeded
--- 	-2 if the wait function is cancelled by `<C-c>`
--- 	-3 if the job-id is invalid
---
--- NOTE: press Ctrl-c on Job.wait will not kill the Job.
---
--- @param id integer
--- @param timeout? integer  -- ms, -1 or nil means wait forever
--- @return integer status
function M.wait(id, timeout)
  local job = _jobs['jobid_' .. id]
  if not job then
    return -3 -- invalid job-id
  end

  timeout = (not timeout or timeout == -1) and 2 ^ 32 - 1 or timeout

  -- poll only
  if timeout == 0 then
    return (job.state.exited and job.state.exit_code) or -1
  end

  -- • If {callback} returns `true` during the {time}: `true, nil`
  -- • If {callback} never returns `true` during the {time}: `false, -1`
  -- • If {callback} is interrupted during the {time}: `false, -2`
  -- • If {callback} errors, the error is raised.
  local _, reason = vim.wait(timeout, function()
    return job.state.exited
  end)

  if not reason then
    return job.state.exit_code
  end

  -- interrupted (CTRL-C)
  if reason == -2 then
    return -2
  end
  return -1
end

--- @param id integer
--- @return string|integer|nil pid
function M.pid(id)
  if _jobs['jobid_' .. id] then
    return _jobs['jobid_' .. id].state.pid
  end
end

return M
-- vim: set ts=2 sts=2 sw=2 et ai si sta:

