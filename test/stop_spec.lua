-- test/stop_spec.lua
-- Process control: job.stop(), job.is_running() and job.pid().
--
-- Platform note: children are Neovim processes, and Neovim installs a SIGTERM
-- watcher in signal_init() at startup. On POSIX a delivered SIGTERM is caught
-- and turned into a graceful exit (exit code 1, term_signal 0), while Windows
-- has no POSIX signals: libuv calls TerminateProcess and reports term_signal
-- 15. Neither the exit code nor the signal number is portable, so the specs
-- assert only that the job really finished instead of pinning a number.
--
-- Children that must react to a signal use h.wait_cmd(), not vim.uv.sleep():
-- a blocking sleep parks the event loop, so a signal sitting in libuv's signal
-- self-pipe is only dispatched after the sleep is already over.

local lu = require('luaunit')
local job = require('job')
local h = require('helpers')

--- Start a child that stays alive for {ms} milliseconds.
--- @param ms integer
--- @param opts JobOpts|nil
--- @return integer id
local function start_sleeping(ms, opts)
  local id = job.start(h.wait_cmd(ms), opts)
  lu.assertTrue(id > 0, 'failed to start sleeping child')
  return id
end

--- Assert {status} means "the job really finished" (not a timeout/bad id).
--- @param status integer
local function assert_finished(status)
  lu.assertNotEquals(status, -1, 'job should not have timed out')
  lu.assertNotEquals(status, -3, 'job id should have been valid')
end

TestJobIsRunningState = {}

function TestJobIsRunningState:tearDown()
  h.cleanup()
end

function TestJobIsRunningState:test_true_immediately_after_start()
  local id = start_sleeping(400)
  lu.assertTrue(job.is_running(id))
  lu.assertEquals(job.wait(id, 15000), 0)
  h.drain(80)
end

function TestJobIsRunningState:test_false_after_exit()
  local id = start_sleeping(200)
  lu.assertEquals(job.wait(id, 15000), 0)
  h.drain(80)
  lu.assertFalse(job.is_running(id))
end

function TestJobIsRunningState:test_false_for_unknown_id()
  lu.assertFalse(job.is_running(999999))
end

function TestJobIsRunningState:test_false_for_invalid_start_ids()
  -- start() error codes are not job ids, so they must never look "running".
  lu.assertFalse(job.is_running(0))
  lu.assertFalse(job.is_running(-1))
  lu.assertFalse(job.is_running(-2))
end

TestJobPidInfo = {}

function TestJobPidInfo:tearDown()
  h.cleanup()
end

function TestJobPidInfo:test_returns_positive_pid_while_running()
  local id = start_sleeping(400)
  local pid = job.pid(id)
  lu.assertNotNil(pid)
  lu.assertIsNumber(tonumber(pid))
  lu.assertTrue(tonumber(pid) > 0)
  lu.assertEquals(job.wait(id, 15000), 0)
  h.drain(80)
end

function TestJobPidInfo:test_pid_is_stable_across_exit()
  local id = start_sleeping(200)
  local before = job.pid(id)
  lu.assertEquals(job.wait(id, 15000), 0)
  h.drain(80)
  -- The recorded pid is not cleared on exit.
  lu.assertEquals(job.pid(id), before)
end

function TestJobPidInfo:test_distinct_pids_for_distinct_jobs()
  local a = start_sleeping(400)
  local b = start_sleeping(400)
  lu.assertNotEquals(job.pid(a), job.pid(b))
  lu.assertEquals(job.wait(a, 15000), 0)
  lu.assertEquals(job.wait(b, 15000), 0)
  h.drain(80)
end

function TestJobPidInfo:test_nil_for_unknown_id()
  lu.assertNil(job.pid(999999))
end

TestJobStopControl = {}

function TestJobStopControl:tearDown()
  h.cleanup()
end

function TestJobStopControl:test_sigterm_ends_a_running_job()
  local code, signal, calls = nil, nil, 0
  local id = start_sleeping(5000, {
    on_exit = function(_, c, sig)
      calls = calls + 1
      code, signal = c, sig
    end,
  })

  job.stop(id, 15)

  assert_finished(job.wait(id, 15000))
  h.wait_for(function()
    return calls > 0
  end)
  h.drain(80)

  lu.assertEquals(calls, 1, 'on_exit must fire exactly once')
  lu.assertFalse(job.is_running(id))
  lu.assertNotNil(code, 'on_exit must report the exit code')
  -- Clean exit is code 0 with no signal; a SIGTERM-ed child must differ.
  lu.assertTrue(
    code ~= 0 or signal ~= 0,
    ('SIGTERM must not look like a clean exit, got code=%s signal=%s'):format(
      code,
      signal
    )
  )
end

function TestJobStopControl:test_sigkill_ends_a_running_job()
  local exited = false
  local id = start_sleeping(5000, {
    on_exit = function(_, _, _)
      exited = true
    end,
  })

  job.stop(id, 9)

  assert_finished(job.wait(id, 15000))
  h.wait_for(function()
    return exited
  end)
  h.drain(80)
  lu.assertTrue(exited)
  lu.assertFalse(job.is_running(id))
end

function TestJobStopControl:test_stop_before_exit_prevents_normal_completion()
  -- The child would exit 0 after 5s; stopping first must make it die sooner.
  local id = start_sleeping(5000)
  local t0 = (vim.uv or vim.loop).hrtime()

  job.stop(id, 15)
  assert_finished(job.wait(id, 15000))

  lu.assertTrue(
    h.elapsed_ms(t0) < 3000,
    'job should have been killed before its 5s sleep finished'
  )
  h.drain(80)
end

function TestJobStopControl:test_stop_after_exit_is_harmless()
  local id = start_sleeping(100)
  lu.assertEquals(job.wait(id, 15000), 0)
  h.drain(80)

  local ok = pcall(job.stop, id, 15)
  lu.assertTrue(ok, 'stopping an exited job must not raise')
  lu.assertFalse(job.is_running(id))
end

function TestJobStopControl:test_stop_unknown_id_is_harmless()
  lu.assertTrue(pcall(job.stop, 999999, 15))
end

function TestJobStopControl:test_stop_nil_id_is_harmless()
  lu.assertTrue(pcall(job.stop, nil, 15))
end

function TestJobStopControl:test_stopping_one_job_leaves_others_running()
  local victim = start_sleeping(5000)
  local survivor = start_sleeping(500)

  job.stop(victim, 9)
  assert_finished(job.wait(victim, 15000))
  h.drain(80)

  lu.assertTrue(job.is_running(survivor), 'other jobs must be unaffected')
  lu.assertEquals(job.wait(survivor, 15000), 0)
  h.drain(80)
end

return TestJobStopControl

