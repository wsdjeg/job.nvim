-- test/send_spec.lua
-- job.send() and job.chanclose() behaviour.
--
-- The child is a child Neovim that reads every stdin line and echoes it back
-- wrapped in brackets, then writes "|done" once stdin reaches EOF. The final
-- "|done" marker is never newline-terminated, so it also proves the EOF flush
-- of a partial line.

local lu = require('luaunit')
local job = require('job')
local h = require('helpers')

--- Child script: "[line]" per input line, then "|done" at EOF.
--- @return string[] lines
local function reader_script()
  return {
    'for l in io.lines() do io.write("[" .. l .. "]") end',
    'io.write("|done")',
  }
end

--- @param script string[]|nil
--- @return integer id, string[] got
local function start_reader(script)
  local got = {}
  local id = job.start(h.cmd(script or reader_script()), {
    on_stdout = function(_, data)
      vim.list_extend(got, data)
    end,
  })
  lu.assertTrue(id > 0, 'failed to start reader child')
  return id, got
end

--- Close stdin (if still open) and wait for the child to finish.
--- @param id integer
--- @param got string[]
--- @param ms integer|nil
local function finish(id, got, ms)
  pcall(job.chanclose, id, 'stdin')
  lu.assertEquals(job.wait(id, ms or 15000), 0)
  h.wait_for(function()
    return #got > 0
  end)
  h.drain(60)
end

TestJobSendPayload = {}

function TestJobSendPayload:tearDown()
  h.cleanup()
end

function TestJobSendPayload:test_string_payload_gets_newline_appended()
  local id, got = start_reader()
  job.send(id, 'alpha')
  finish(id, got)
  lu.assertEquals(got, { '[alpha]|done' })
end

function TestJobSendPayload:test_embedded_newlines_create_separate_lines()
  local id, got = start_reader()
  job.send(id, 'one\ntwo')
  finish(id, got)
  lu.assertEquals(got, { '[one][two]|done' })
end

function TestJobSendPayload:test_table_payload_writes_each_element_as_a_line()
  local id, got = start_reader()
  job.send(id, { 'a', 'b', 'c' })
  finish(id, got)
  lu.assertEquals(got, { '[a][b][c]|done' })
end

function TestJobSendPayload:test_mixed_string_and_table_payloads()
  local id, got = start_reader()
  job.send(id, 'x\ny')
  job.send(id, { 'z' })
  job.send(id, 'w')
  finish(id, got)
  lu.assertEquals(got, { '[x][y][z][w]|done' })
end

function TestJobSendPayload:test_many_lines_are_all_delivered()
  local id, got = start_reader()
  local sent = {}
  for i = 1, 200 do
    sent[i] = tostring(i)
  end
  job.send(id, sent)
  finish(id, got, 30000)

  local expected = {}
  for i = 1, 200 do
    expected[i] = '[' .. i .. ']'
  end
  lu.assertEquals(got, { table.concat(expected) .. '|done' })
end

function TestJobSendPayload:test_payload_larger_than_pipe_buffer_is_flushed()
  -- Regression: chanclose(id, 'stdin') used to close() the pipe and drop the
  -- writes libuv had not flushed yet, truncating payloads above the pipe
  -- buffer (~64KB). shutdown() must flush everything before EOF.
  local id, got = start_reader()
  local sent, expected = {}, {}
  for i = 1, 500 do
    sent[i] = string.rep(tostring(i % 10), 200) .. '-' .. i
    expected[i] = '[' .. sent[i] .. ']'
  end
  job.send(id, sent)
  finish(id, got, 30000)
  lu.assertEquals(got, { table.concat(expected) .. '|done' })
end

function TestJobSendPayload:test_empty_table_writes_nothing_and_keeps_stdin_open()
  local id, got = start_reader()
  job.send(id, {})
  lu.assertTrue(job.is_running(id), 'child must still be waiting for input')
  job.send(id, 'after-empty')
  finish(id, got)
  lu.assertEquals(got, { '[after-empty]|done' })
end

function TestJobSendPayload:test_nil_payload_closes_stdin()
  local id, got = start_reader()
  job.send(id, 'only-line')
  job.send(id, nil)
  lu.assertEquals(job.wait(id, 15000), 0)
  h.wait_for(function()
    return #got > 0
  end)
  h.drain(60)
  lu.assertEquals(got, { '[only-line]|done' })
end

function TestJobSendPayload:test_non_string_non_table_payload_closes_stdin()
  -- Mirrors vim.fn.jobstart: an unsupported payload type ends the input.
  local id, got = start_reader()
  job.send(id, 'kept')
  job.send(id, 12345)
  lu.assertEquals(job.wait(id, 15000), 0)
  h.wait_for(function()
    return #got > 0
  end)
  h.drain(60)
  lu.assertEquals(got, { '[kept]|done' })
end

function TestJobSendPayload:test_unknown_job_id_raises()
  local ok, err = pcall(job.send, 999999, 'data')
  lu.assertFalse(ok)
  lu.assertStrContains(tostring(err), 'Unable to find job')
end

function TestJobSendPayload:test_send_after_stdin_closed_does_not_raise()
  local id, got = start_reader({
    'vim.uv.sleep(300)',
  })
  job.chanclose(id, 'stdin')
  local ok, err = pcall(job.send, id, 'too-late')
  lu.assertTrue(ok, 'sending to a closed stdin must not throw: ' .. tostring(err))
  lu.assertEquals(job.wait(id, 15000), 0)
  h.drain(80)
end

TestJobChancloseBehavior = {}

function TestJobChancloseBehavior:tearDown()
  h.cleanup()
end

function TestJobChancloseBehavior:test_stdin_close_lets_child_exit()
  local id, got = start_reader()
  job.send(id, 'payload')
  job.chanclose(id, 'stdin')
  lu.assertEquals(job.wait(id, 15000), 0)
  h.wait_for(function()
    return #got > 0
  end)
  h.drain(60)
  lu.assertEquals(got, { '[payload]|done' })
end

function TestJobChancloseBehavior:test_stdout_close_does_not_break_exit_detection()
  -- A closed stdout pipe must not stop the exit callback from firing.
  local exited = false
  local id = job.start(h.cmd({ 'vim.uv.sleep(500)' }), {
    on_exit = function(_, _, _)
      exited = true
    end,
  })
  lu.assertTrue(id > 0)
  h.drain(100)
  job.chanclose(id, 'stdout')

  lu.assertEquals(job.wait(id, 15000), 0)
  h.wait_for(function()
    return exited
  end)
  lu.assertTrue(exited)
  lu.assertFalse(job.is_running(id))
end

function TestJobChancloseBehavior:test_stderr_close_does_not_break_exit_detection()
  local exited = false
  local id = job.start(h.cmd({ 'vim.uv.sleep(500)' }), {
    on_exit = function(_, _, _)
      exited = true
    end,
  })
  lu.assertTrue(id > 0)
  h.drain(100)
  job.chanclose(id, 'stderr')

  lu.assertEquals(job.wait(id, 15000), 0)
  h.wait_for(function()
    return exited
  end)
  lu.assertTrue(exited)
end

function TestJobChancloseBehavior:test_double_close_is_safe()
  local id = job.start(h.cmd({ 'io.write("x")' }), {})
  lu.assertTrue(id > 0)
  h.drain(80)
  lu.assertTrue(pcall(job.chanclose, id, 'stdout'))
  lu.assertTrue(pcall(job.chanclose, id, 'stdout'))
  lu.assertEquals(job.wait(id, 15000), 0)
  h.drain(80)
end

function TestJobChancloseBehavior:test_close_all_three_channels()
  local id = job.start(h.cmd({ 'io.write("x")' }), {})
  lu.assertTrue(id > 0)
  for _, chan in ipairs({ 'stdin', 'stdout', 'stderr' }) do
    lu.assertTrue(pcall(job.chanclose, id, chan))
  end
  lu.assertEquals(job.wait(id, 15000), 0)
  h.drain(80)
end

function TestJobChancloseBehavior:test_invalid_channel_name_raises()
  local id = job.start(h.cmd({ 'io.write("x")' }), {})
  lu.assertTrue(id > 0)

  local ok, err = pcall(job.chanclose, id, 'invalid')
  lu.assertFalse(ok)
  lu.assertStrContains(tostring(err), 'stdout, stdin or stderr')

  lu.assertEquals(job.wait(id, 15000), 0)
  h.drain(80)
end

function TestJobChancloseBehavior:test_unknown_job_id_raises()
  local ok, err = pcall(job.chanclose, 999999, 'stdin')
  lu.assertFalse(ok)
  lu.assertStrContains(tostring(err), 'Unable to find job')
end

return TestJobSendPayload

