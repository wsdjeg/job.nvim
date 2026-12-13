-- test/exit_spec.lua
-- on_exit semantics and the `timeout` option.
--
-- Platform note: the `timeout` option is implemented as job.stop(id, 15)
-- (SIGTERM). The exit status of a terminated child is NOT portable:
--   * POSIX: the child is a Neovim process, and Neovim installs a SIGTERM
--     watcher in signal_init() at startup. The signal is therefore caught and
--     turned into a graceful exit: exit code 1, term_signal 0.
--   * Windows: there are no POSIX signals, so libuv calls TerminateProcess and
--     reports the requested signal number instead: term_signal 15.
--
-- Both the exit code and the signal number are thus platform dependent, so the
-- specs assert the observable contract of the feature instead: the child must
-- be stopped before it can finish its own wait, it must not exit cleanly, and
-- on_exit must fire exactly once.

local lu = require('luaunit')
local job = require('job')
local h = require('helpers')

TestJobOnExit = {}

function TestJobOnExit:tearDown()
  h.cleanup()
end

function TestJobOnExit:test_called_exactly_once_with_exit_code()
  local calls, code = 0, nil
  local id = job.start(h.cmd({ 'io.write("bye")', 'os.exit(6, true)' }), {
    on_exit = function(_, c, _)
      calls = calls + 1
      code = c
    end,
  })

  lu.assertEquals(job.wait(id, 15000), 6)
  h.wait_for(function()
    return calls > 0
  end)
  h.drain(100)

  lu.assertEquals(calls, 1)
  lu.assertEquals(code, 6)
end

function TestJobOnExit:test_called_for_successful_job()
  local calls = 0
  local id = job.start(h.cmd({ 'io.write("done")' }), {
    on_exit = function(_, _, _)
      calls = calls + 1
    end,
  })

  lu.assertEquals(job.wait(id, 15000), 0)
  h.wait_for(function()
    return calls > 0
  end)
  lu.assertEquals(calls, 1)
end

function TestJobOnExit:test_called_even_without_stdout_callback()
  -- The exit path must not depend on a read callback being installed.
  local called = false
  local id = job.start(h.cmd({ 'io.write("silent")' }), {
    on_exit = function(_, _, _)
      called = true
    end,
  })

  lu.assertEquals(job.wait(id, 15000), 0)
  h.wait_for(function()
    return called
  end)
  lu.assertTrue(called)
end

function TestJobOnExit:test_output_arrives_before_exit_callback()
  -- The scheduled stdout flush is queued before the exit callback, so by the
  -- time on_exit fires the captured output must already be complete.
  local order = {}
  local lines = {}
  local id = job.start(h.cmd({
    'io.write("last" .. string.char(10))',
  }), {
    on_stdout = function(_, data)
      vim.list_extend(lines, data)
      order[#order + 1] = 'stdout'
    end,
    on_exit = function(_, _, _)
      order[#order + 1] = 'exit'
    end,
  })

  lu.assertEquals(job.wait(id, 15000), 0)
  h.wait_for(function()
    return order[#order] == 'exit'
  end)
  h.drain(100)

  lu.assertEquals(lines, { 'last' })
  lu.assertEquals(order[#order], 'exit')
  lu.assertTrue(#order >= 2)
end

function TestJobOnExit:test_job_state_is_not_running_when_callback_runs()
  local running_at_exit = true
  local id = job.start(h.cmd({ 'io.write("x")' }), {
    on_exit = function(id_, _, _)
      running_at_exit = job.is_running(id_)
    end,
  })

  lu.assertEquals(job.wait(id, 15000), 0)
  h.wait_for(function()
    return running_at_exit == false
  end)
  lu.assertFalse(running_at_exit)
end

TestJobTimeout = {}

function TestJobTimeout:tearDown()
  h.cleanup()
end

--- Start a child that waits {sleep_ms} with the loop running, with timeout
--- {timeout_ms}. The loop must keep running so the child can act on the
--- SIGTERM it receives; a sleeping (blocking) child would only handle it once
--- the sleep is over.
---
--- @param sleep_ms integer
--- @param timeout_ms integer
--- @return integer id, table info { calls, exit_code, exit_signal, elapsed }
local function start_with_timeout(sleep_ms, timeout_ms)
  local info = { calls = 0, exit_code = nil, exit_signal = nil }
  local t0 = (vim.uv or vim.loop).hrtime()

  local id = job.start(h.wait_cmd(sleep_ms), {
    timeout = timeout_ms,
    on_exit = function(_, code, sig)
      info.calls = info.calls + 1
      info.exit_code, info.exit_signal = code, sig
    end,
  })
  lu.assertTrue(id > 0, 'failed to start time-limited child')

  info.elapsed = function()
    return h.elapsed_ms(t0)
  end
  return id, info
end

function TestJobTimeout:test_kills_long_running_job()
  local id, info = start_with_timeout(5000, 300)

  local status = job.wait(id, 15000)
  lu.assertNotEquals(status, -1, 'job should not have timed out waiting')
  lu.assertNotEquals(status, -3, 'job id should have been valid')

  h.wait_for(function()
    return info.exit_code ~= nil
  end)
  h.drain(100)

  lu.assertFalse(job.is_running(id))
  lu.assertEquals(info.calls, 1, 'on_exit must fire exactly once')
  lu.assertTrue(
    info.elapsed() < 4000,
    ('timeout should fire early, took %.0fms'):format(info.elapsed())
  )
  lu.assertNotNil(info.exit_code, 'on_exit must report the exit code')
  lu.assertTrue(
    info.exit_code ~= 0 or info.exit_signal ~= 0,
    ('timeout must prevent a clean exit, got code=%s signal=%s'):format(
      info.exit_code,
      info.exit_signal
    )
  )
end

function TestJobTimeout:test_does_not_affect_fast_job()
  local id, info = start_with_timeout(100, 2000)

  lu.assertEquals(job.wait(id, 15000), 0, 'fast child must exit normally')
  h.wait_for(function()
    return info.exit_code ~= nil
  end)
  h.drain(100)

  lu.assertEquals(info.exit_code, 0)
  lu.assertEquals(info.exit_signal, 0, 'no signal for a normal exit')
end

function TestJobTimeout:test_absent_timeout_does_not_kill_job()
  local exited = false
  local id = job.start(h.wait_cmd(600), {
    on_exit = function(_, _, _)
      exited = true
    end,
  })
  lu.assertTrue(id > 0)

  lu.assertEquals(job.wait(id, 15000), 0)
  h.wait_for(function()
    return exited
  end)

  lu.assertEquals(
    job.wait(id, 0),
    0,
    'without a timeout option the job must exit on its own'
  )
end

return TestJobOnExit

