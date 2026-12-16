-- test/job_spec.lua
local lu = require('luaunit')
local job = require('job')
local h = require('helpers')

TestJob = {}

function TestJob:tearDown()
  h.cleanup()
end

function TestJob:testSimpleJob()
  local result = {}
  local jobid = job.start(h.cmd({ 'io.write("hello world!")' }), {
    on_stdout = function(id, data)
      for _, v in ipairs(data) do
        table.insert(result, v)
      end
    end,
  })
  lu.assertTrue(jobid > 0, 'failed to start child')

  job.wait(jobid, 2000)

  -- job.wait() only guarantees that the process exited: stdout is delivered
  -- through vim.schedule(), which can be dispatched *after* wait() returns
  -- (on macOS/kqueue the exit is observed before the pipe read), so wait for
  -- the data before asserting on it.
  h.wait_for(function()
    return #result > 0
  end)
  lu.assertStrContains(table.concat(result, '\n'), 'hello')
end

function TestJob:testTimeout()
  local jobid = job.start({ 'sleep', '10' }, {
    timeout = 2000,
    on_exit = function(id, code, signal)
      lu.assertEquals(signal, 15)
    end,
  })
  job.wait(jobid, 10000)
end

return TestJob

