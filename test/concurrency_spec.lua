-- test/concurrency_spec.lua
-- Several jobs in flight at once: id uniqueness, output isolation, per-job
-- callback identity, independent exits and independent termination.
--
-- Child processes are `nvim -l <script>` so the same assertions hold on
-- Linux, macOS and Windows.
--
-- NOTE: never write `local id = job.start(cmd, { on_stdout = function()
-- ... id ... end })`. A local is not in scope inside its own initializer,
-- so the closure would capture a nil global. Assign on a second line, or
-- look the id up through a table index captured beforehand.

local lu = require('luaunit')
local job = require('job')
local h = require('helpers')

--- Number of jobs used by the fan-out tests. Kept modest so that spawning
--- many child Neovims stays fast on slow CI runners.
local N = 8

--- Total number of lines captured across all jobs.
--- @param output table<integer, string[]>
--- @return integer
local function total_lines(output)
  local total = 0
  for _, lines in pairs(output) do
    total = total + #lines
  end
  return total
end

TestJobConcurrency = {}

function TestJobConcurrency:tearDown()
  h.cleanup()
end

function TestJobConcurrency:test_many_jobs_all_complete_successfully()
  local ids = {}
  for i = 1, N do
    local id = job.start(h.cmd({
      ('io.write("job-%d" .. string.char(10))'):format(i),
    }), {})
    lu.assertTrue(id > 0, 'failed to start child ' .. i)
    ids[i] = id
  end

  for i, id in ipairs(ids) do
    lu.assertEquals(job.wait(id, 30000), 0, 'child ' .. i .. ' failed')
  end
  h.drain(200)

  for _, id in ipairs(ids) do
    lu.assertFalse(job.is_running(id))
  end
end

function TestJobConcurrency:test_output_is_isolated_per_job()
  local output = {} --- @type table<integer, string[]>
  local ids = {}

  for i = 1, N do
    local idx = i
    output[idx] = {}

    local id = job.start(h.cmd({
      ('io.write("job-%d" .. string.char(10))'):format(i),
    }), {
      on_stdout = function(_, data)
        -- `idx` is captured before the initializer runs, so it is stable.
        vim.list_extend(output[idx], data)
      end,
    })
    lu.assertTrue(id > 0, 'failed to start child ' .. i)
    ids[i] = id
  end

  for _, id in ipairs(ids) do
    lu.assertEquals(job.wait(id, 30000), 0)
  end
  h.wait_for(function()
    return total_lines(output) >= N
  end)
  h.drain(200)

  -- Every job saw exactly its own marker and nothing else.
  for i = 1, N do
    local expected = 'job-' .. i
    lu.assertEquals(#output[i], 1, 'job ' .. i .. ' line count')
    lu.assertEquals(output[i][1], expected, 'job ' .. i .. ' payload')
  end
end

function TestJobConcurrency:test_callbacks_receive_their_own_job_id()
  local problems = {}
  local ids = {} --- @type integer[]
  local payloads = {} --- @type table<integer, string[]>

  for i = 1, N do
    local idx = i
    payloads[idx] = {}

    local id = job.start(h.cmd({
      ('io.write("c-%d" .. string.char(10))'):format(i),
    }), {
      on_stdout = function(cb_id, data)
        vim.list_extend(payloads[idx], data)
        -- `ids[idx]` is looked up when the callback fires, so the id that
        -- start() returned is available here.
        if cb_id ~= ids[idx] then
          problems[#problems + 1] =
            ('stdout id %s ~= %s'):format(tostring(cb_id), tostring(ids[idx]))
        end
      end,
      on_exit = function(cb_id, _, _)
        if cb_id ~= ids[idx] then
          problems[#problems + 1] =
            ('exit id %s ~= %s'):format(tostring(cb_id), tostring(ids[idx]))
        end
      end,
    })
    lu.assertTrue(id > 0, 'failed to start child ' .. i)
    ids[i] = id
  end

  for _, id in ipairs(ids) do
    lu.assertEquals(job.wait(id, 30000), 0)
  end
  h.wait_for(function()
    return total_lines(payloads) >= N
  end)
  h.drain(200)

  lu.assertEquals(problems, {})

  for i = 1, N do
    lu.assertEquals(payloads[i], { 'c-' .. i }, 'job ' .. i .. ' payload')
  end
end

function TestJobConcurrency:test_job_ids_are_unique_under_load()
  local ids = {}
  local seen = {}

  for i = 1, N do
    local id = job.start(h.cmd({ 'io.write("u")' }), {})
    lu.assertTrue(id > 0)
    lu.assertNil(seen[id], 'duplicate job id: ' .. tostring(id))
    seen[id] = true
    ids[i] = id
  end

  for _, id in ipairs(ids) do
    lu.assertEquals(job.wait(id, 30000), 0)
  end
  h.drain(200)
end

function TestJobConcurrency:test_pids_are_unique_under_load()
  local ids = {}
  local pids = {}

  for i = 1, N do
    local id = job.start(h.cmd({ 'vim.uv.sleep(400)' }), {})
    lu.assertTrue(id > 0)
    ids[i] = id
    pids[#pids + 1] = job.pid(id)
  end

  for _, pid in ipairs(pids) do
    lu.assertNotNil(pid)
  end
  lu.assertEquals(#pids, N)

  local unique = {}
  for _, pid in ipairs(pids) do
    unique[tostring(pid)] = true
  end
  lu.assertEquals(vim.tbl_count(unique), N, 'pids must be distinct')

  for _, id in ipairs(ids) do
    lu.assertEquals(job.wait(id, 30000), 0)
  end
  h.drain(200)
end

function TestJobConcurrency:test_interleaved_sends_do_not_cross_talk()
  local output = {} --- @type table<integer, string[]>
  local ids = {}

  for i = 1, 3 do
    local idx = i
    output[idx] = {}

    local id = job.start(h.cmd({
      'for l in io.lines() do io.write("[" .. l .. "]") end',
      'io.write("|done")',
    }), {
      on_stdout = function(_, data)
        vim.list_extend(output[idx], data)
      end,
    })
    lu.assertTrue(id > 0, 'failed to start reader ' .. i)
    ids[i] = id
  end

  -- Alternate writes across all three jobs, then close each stdin.
  for round = 1, 3 do
    for i, id in ipairs(ids) do
      job.send(id, ('r%dj%d'):format(round, i))
    end
  end
  for _, id in ipairs(ids) do
    job.chanclose(id, 'stdin')
  end

  for i, id in ipairs(ids) do
    lu.assertEquals(job.wait(id, 30000), 0, 'reader ' .. i .. ' failed')
  end
  h.wait_for(function()
    return total_lines(output) >= 3
  end)
  h.drain(200)

  -- Each reader only ever saw lines addressed to itself.
  for i = 1, 3 do
    local joined = table.concat(output[i])
    lu.assertEquals(
      joined,
      ('[r1j%d][r2j%d][r3j%d]|done'):format(i, i, i),
      'reader ' .. i .. ' output'
    )
    for other = 1, 3 do
      if other ~= i then
        lu.assertNotStrContains(
          joined,
          'j' .. other .. ']',
          ('reader %d must not see job %d output'):format(i, other)
        )
      end
    end
  end
end

function TestJobConcurrency:test_jobs_exit_independently()
  local order = {}

  local fast = job.start(h.cmd({ 'io.write("f")' }), {
    on_exit = function(_, _, _)
      order[#order + 1] = 'fast'
    end,
  })
  local slow = job.start(h.cmd({ 'vim.uv.sleep(600)' }), {
    on_exit = function(_, _, _)
      order[#order + 1] = 'slow'
    end,
  })
  lu.assertTrue(fast > 0)
  lu.assertTrue(slow > 0)

  -- The fast job finishes while the slow one is still alive.
  lu.assertEquals(job.wait(fast, 30000), 0)
  lu.assertTrue(job.is_running(slow), 'slow job must still be running')
  lu.assertEquals(job.wait(slow, 30000), 0)

  h.wait_for(function()
    return #order >= 2
  end)
  h.drain(100)

  lu.assertEquals(order, { 'fast', 'slow' })
end

function TestJobConcurrency:test_stopping_one_job_leaves_the_rest_running()
  local sleepers = {}
  for i = 1, 4 do
    local id = job.start(h.cmd({ 'vim.uv.sleep(500)' }), {})
    lu.assertTrue(id > 0, 'failed to start sleeper ' .. i)
    sleepers[i] = id
  end

  local victim = sleepers[2]
  job.stop(victim, 9)
  lu.assertNotEquals(job.wait(victim, 30000), -3)
  h.drain(100)

  for i, id in ipairs(sleepers) do
    if i ~= 2 then
      lu.assertTrue(job.is_running(id), 'job ' .. i .. ' must still run')
    end
  end

  for i, id in ipairs(sleepers) do
    if i ~= 2 then
      lu.assertEquals(job.wait(id, 30000), 0, 'job ' .. i .. ' should exit 0')
    end
  end
  h.drain(200)
end

function TestJobConcurrency:test_mixed_payload_sizes_stay_intact()
  local output = {}

  -- job 1 writes a large single line; job 2 writes many small lines.
  output[1] = {}
  local big = job.start(h.cmd({
    'io.write(string.rep("x", 100000))',
  }), {
    on_stdout = function(_, data)
      vim.list_extend(output[1], data)
    end,
  })
  output[2] = {}
  local many = job.start(h.cmd({
    'for i = 1, 100 do io.write("n" .. i .. string.char(10)) end',
  }), {
    on_stdout = function(_, data)
      vim.list_extend(output[2], data)
    end,
  })
  lu.assertTrue(big > 0)
  lu.assertTrue(many > 0)

  lu.assertEquals(job.wait(big, 30000), 0)
  lu.assertEquals(job.wait(many, 30000), 0)
  h.wait_for(function()
    return #output[1] > 0 and #output[2] >= 100
  end)
  h.drain(200)

  lu.assertEquals(#output[1], 1)
  lu.assertEquals(#output[1][1], 100000, 'large line must not be truncated')
  lu.assertEquals(#output[2], 100)
  lu.assertEquals(output[2][1], 'n1')
  lu.assertEquals(output[2][100], 'n100')
end

return TestJobConcurrency

