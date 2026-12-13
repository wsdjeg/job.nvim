-- test/exit_spec.lua
-- on_exit semantics and the `timeout` option.
--
-- Platform note: the `timeout` implementation calls job.stop(id, 15) (SIGTERM).
-- libuv reports term_signal = 15 on POSIX, but on Windows a terminated process
-- is reported with exit code 1 and term_signal 15 as well. So tests assert
-- that the job was terminated (signal 15 + not running), and never pin the
-- exit-code of a killed child.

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

--- Start a child that would sleep for {sleep_ms}, with timeout {timeout_ms}.
--- @param sleep_ms integer
--- @param timeout_ms integer
--- @return integer id, table info { exit_code, exit_signal, elapsed }
local function start_with_timeout(sleep_ms, timeout_ms)
  local info = { exit_code = nil, exit_signal = nil }
  local t0 = (vim.uv or vim.loop).hrtime()

  local id = job.start(h.cmd({
    ('vim.uv.sleep(%d)'):format(sleep_ms),
  }), {
    timeout = timeout_ms,
    on_exit = function(_, code, sig)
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

  -- The exit *code* of a terminated child is platform dependent: libuv reports
  -- 0 with term_signal set on POSIX, and 1 on Windows. Assert that the job was
  -- killed (finished without timing out, SIGTERM reported, far below the 5s
  -- sleep) instead of pinning the numeric exit code.
  local status = job.wait(id, 15000)
  lu.assertNotEquals(status, -1, 'job should not have timed out waiting')
  lu.assertNotEquals(status, -3, 'job id should have been valid')

  h.wait_for(function()
    return info.exit_code ~= nil
  end)
  h.drain(100)

  lu.assertEquals(info.exit_signal, 15, 'timeout must send SIGTERM')
  lu.assertFalse(job.is_running(id))
  lu.assertTrue(
    info.elapsed() < 4000,
    ('timeout should fire early, took %.0fms'):format(info.elapsed())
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
  local id = job.start(h.cmd({ 'vim.uv.sleep(600)' }), {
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

