-- test/helpers.lua
-- Shared helpers for job.nvim specs (not a spec file itself).
--
-- Every child process used by the specs is a child Neovim running a Lua script
-- (`nvim -l <script>`). That keeps the suite identical on Linux, macOS and
-- Windows: it never depends on `echo`, `sleep` or `cat`, whose names and
-- semantics differ between cmd.exe, PowerShell and POSIX shells.

local job = require('job')

local uv = vim.uv or vim.loop

local M = {}

local scripts = {}

--- Write a Lua script to a temp file and keep it on disk until cleanup().
--- A `nvim -l` child re-reads the file, so it must outlive the job.
---
--- @param lines string[]
--- @return string path
function M.script(lines)
  local path = vim.fn.tempname() .. '.lua'
  vim.fn.writefile(lines, path)
  scripts[#scripts + 1] = path
  return path
end

--- Command table that runs {lines} in a child Neovim.
---
--- @param lines string[]
--- @return string[] cmd
function M.cmd(lines)
  return {
    vim.v.progpath,
    '--headless',
    '-u',
    'NONE',
    '-l',
    M.script(lines),
  }
end

--- Command table for a child Neovim that stays alive for {ms} milliseconds
--- while keeping its event loop running.
---
--- Use this instead of a `vim.uv.sleep()` child whenever the child is expected
--- to receive a signal: `vim.uv.sleep()` blocks the loop, so a signal written
--- into libuv's signal self-pipe is only dispatched after the sleep returns.
--- `vim.wait()` pumps the loop, so Neovim's own signal watcher runs promptly
--- (and a child with the default disposition dies immediately anyway).
---
--- @param ms integer
--- @return string[] cmd
function M.wait_cmd(ms)
  return M.cmd({ ('vim.wait(%d, function() return false end)'):format(ms) })
end

--- Delete every temp script created through M.script().
---
--- @return nil
function M.cleanup()
  for _, path in ipairs(scripts) do
    pcall(vim.fn.delete, path)
  end
  scripts = {}
end

--- Let the event loop run for {ms} milliseconds, flushing vim.schedule()d work.
---
--- @param ms integer|nil
function M.drain(ms)
  vim.wait(ms or 100, function()
    return false
  end)
end

--- Wait until {pred} is true, or {ms} elapses.
---
--- @param pred function|nil
--- @param ms integer|nil
--- @return boolean satisfied
function M.wait_for(pred, ms)
  return vim.wait(ms or 2000, function()
    return pred and pred() or false
  end, 5)
end

--- Start a job and record everything it emits.
---
--- The on_stdout/on_stderr wrappers take exactly two parameters, i.e. they
--- opt into the line-buffered, arity-2 code path (raw mode still receives
--- raw chunks). User callbacks passed in {opts} are chained after the
--- bookkeeping, so they observe the same data.
---
--- @param cmd string[]|string
--- @param opts JobOpts|nil
--- @param wait_ms integer|nil
--- @return table cap  { id, stdout, stderr, exit_code, exit_signal,
---                       on_exit_calls, wait }
function M.capture(cmd, opts, wait_ms)
  opts = vim.tbl_extend('force', {}, opts or {})

  local cap = {
    id = nil, --- @type integer|nil
    stdout = {}, --- @type string[]
    stderr = {}, --- @type string[]
    exit_code = nil, --- @type integer|nil
    exit_signal = nil, --- @type integer|nil
    on_exit_calls = 0, --- @type integer
    wait = nil, --- @type integer|nil
  }

  local user_stdout, user_stderr, user_exit =
    opts.on_stdout, opts.on_stderr, opts.on_exit

  opts.on_stdout = function(id, data)
    vim.list_extend(cap.stdout, data)
    if user_stdout then
      user_stdout(id, data)
    end
  end

  opts.on_stderr = function(id, data)
    vim.list_extend(cap.stderr, data)
    if user_stderr then
      user_stderr(id, data)
    end
  end

  opts.on_exit = function(id, code, signal)
    cap.on_exit_calls = cap.on_exit_calls + 1
    cap.exit_code, cap.exit_signal = code, signal
    if user_exit then
      user_exit(id, code, signal)
    end
  end

  cap.id = job.start(cmd, opts)
  if cap.id <= 0 then
    error(('job.start() failed with code %s'):format(cap.id), 2)
  end

  cap.wait = job.wait(cap.id, wait_ms or 15000)
  -- on_exit and the final EOF flush are delivered through vim.schedule().
  M.wait_for(function()
    return cap.on_exit_calls > 0
  end)
  M.drain(60)

  return cap
end

--- Milliseconds since {t0}, where {t0} came from uv.hrtime().
---
--- @param t0 integer
--- @return number ms
function M.elapsed_ms(t0)
  return (uv.hrtime() - t0) / 1e6
end

return M

