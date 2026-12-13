-- test/wait_spec.lua
-- job.wait() semantics: exit-code reporting, polling, timeout and bad ids.

local lu = require('luaunit')
local job = require('job')
local h = require('helpers')

--- Start a child that writes {lines} then exits with {code}.
--- @param lines string[]
--- @param code integer|nil
--- @param opts JobOpts|nil
--- @return integer id
local function start_exiting(lines, code, opts)
  local script = vim.deepcopy(lines)
  if code then
    script[#script + 1] = ('os.exit(%d, true)'):format(code)
  end
  local id = job.start(h.cmd(script), opts)
  lu.assertTrue(id > 0, 'failed to start child')
  return id
end

TestJobWaitExitCode = {}

function TestJobWaitExitCode:tearDown()
  h.cleanup()
end

function TestJobWaitExitCode:test_returns_zero_for_success()
  lu.assertEquals(job.wait(start_exiting({ 'io.write("ok")' }), 15000), 0)
end

function TestJobWaitExitCode:test_returns_child_exit_code()
  lu.assertEquals(job.wait(start_exiting({}, 3), 15000), 3)
  lu.assertEquals(job.wait(start_exiting({}, 7), 15000), 7)
end

function TestJobWaitExitCode:test_returns_exit_code_when_on_exit_is_absent()
  -- Exit detection must not depend on an on_exit callback being provided.
  lu.assertEquals(job.wait(start_exiting({}, 5), 15000), 5)
end

function TestJobWaitExitCode:test_return_value_matches_on_exit_code()
  local reported
  local id = start_exiting({}, 9, {
    on_exit = function(_, code, _)
      reported = code
    end,
  })

  lu.assertEquals(job.wait(id, 15000), 9)
  h.wait_for(function()
    return reported ~= nil
  end)
  lu.assertEquals(reported, 9)
end

function TestJobWaitExitCode:test_wait_is_idempotent_after_exit()
  local id = start_exiting({}, 4)
  local first = job.wait(id, 15000)
  h.drain(80)
  lu.assertEquals(first, 4)
  lu.assertEquals(job.wait(id, 15000), 4)
  lu.assertEquals(job.wait(id, 0), 4)
end

function TestJobWaitExitCode:test_unknown_id_returns_minus_three()
  lu.assertEquals(job.wait(999999, 1000), -3)
  lu.assertEquals(job.wait(999999, 0), -3)
end

TestJobWaitPolling = {}

function TestJobWaitPolling:tearDown()
  h.cleanup()
end

function TestJobWaitPolling:test_poll_returns_minus_one_while_running()
  local id = job.start(h.cmd({ 'vim.uv.sleep(400)' }), {})
  lu.assertTrue(id > 0)

  lu.assertEquals(job.wait(id, 0), -1)
  lu.assertTrue(job.is_running(id))

  lu.assertEquals(job.wait(id, 15000), 0)
  h.drain(80)
  lu.assertEquals(job.wait(id, 0), 0)
end

function TestJobWaitPolling:test_timeout_returns_minus_one_and_job_keeps_running()
  local exited = false
  local id = job.start(h.cmd({ 'vim.uv.sleep(600)' }), {
    on_exit = function(_, _, _)
      exited = true
    end,
  })
  lu.assertTrue(id > 0)

  -- Shorter than the child's lifetime: must report the timeout, not the code.
  lu.assertEquals(job.wait(id, 100), -1)
  lu.assertTrue(job.is_running(id), 'timeout must not kill the job')

  lu.assertEquals(job.wait(id, 15000), 0)
  h.wait_for(function()
    return exited
  end)
  lu.assertTrue(exited)
end

function TestJobWaitPolling:test_minus_one_timeout_waits_indefinitely()
  -- nil/-1 means "wait forever"; the child finishes on its own.
  lu.assertEquals(job.wait(start_exiting({ 'io.write("x")' }), -1), 0)
end

function TestJobWaitPolling:test_nil_timeout_waits_indefinitely()
  lu.assertEquals(job.wait(start_exiting({}, 2), nil), 2)
end

function TestJobWaitPolling:test_zero_timeout_after_immediate_exit()
  -- The child is so short lived that it may already be gone by the poll.
  local id = job.start(h.cmd({ 'io.write("z")' }), {})
  lu.assertTrue(id > 0)
  job.wait(id, 15000)
  h.drain(80)
  lu.assertEquals(job.wait(id, 0), 0)
end

return TestJobWaitExitCode

