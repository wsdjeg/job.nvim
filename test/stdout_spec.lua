-- test/stdout_spec.lua
-- Output streaming: line-buffered mode, raw mode, callback arity, encoding,
-- stdout/stderr separation and frame reconstruction.
--
-- Child processes are `nvim -l <script>` so the suite behaves the same on
-- Linux, macOS and Windows (no dependency on echo/sleep/cat).
--
-- Newlines inside the child scripts are built with string.char(10) on purpose:
-- it avoids escape-sequence noise in the generated script files.

local lu = require('luaunit')
local job = require('job')
local h = require('helpers')

--- Strip CR so assertions stay platform independent (on Windows the C runtime
--- turns "\n" written by the child into "\r\n").
--- @param s string
--- @return string
local function normalize(s)
  return (s:gsub('\r\n', '\n'))
end

TestJobStdoutLineBuffered = {}

function TestJobStdoutLineBuffered:tearDown()
  h.cleanup()
end

function TestJobStdoutLineBuffered:test_lines_are_split_without_trailing_empty()
  local cap = h.capture(h.cmd({
    'io.write("x" .. string.char(10) .. "y" .. string.char(10))',
  }), {})
  lu.assertEquals(cap.wait, 0)
  lu.assertEquals(cap.stdout, { 'x', 'y' })
end

function TestJobStdoutLineBuffered:test_trailing_partial_line_is_flushed_at_eof()
  local cap = h.capture(h.cmd({ 'io.write("tail-no-newline")' }), {})
  lu.assertEquals(cap.wait, 0)
  lu.assertEquals(cap.stdout, { 'tail-no-newline' })
end

function TestJobStdoutLineBuffered:test_incomplete_line_is_completed_at_eof()
  local cap = h.capture(h.cmd({
    'io.write("a" .. string.char(10) .. "b")',
  }), {})
  lu.assertEquals(cap.wait, 0)
  lu.assertEquals(cap.stdout, { 'a', 'b' })
end

function TestJobStdoutLineBuffered:test_many_lines_keep_order()
  local cap = h.capture(h.cmd({
    'for i = 1, 500 do',
    '  io.write("line" .. i .. string.char(10))',
    'end',
  }), {}, 30000)

  lu.assertEquals(cap.wait, 0)
  lu.assertEquals(#cap.stdout, 500)
  lu.assertEquals(cap.stdout[1], 'line1')
  lu.assertEquals(cap.stdout[500], 'line500')

  for i = 1, 500 do
    lu.assertEquals(cap.stdout[i], 'line' .. i)
  end
end

function TestJobStdoutLineBuffered:test_stdout_and_stderr_are_separate()
  local cap = h.capture(h.cmd({
    'io.write("on-stdout" .. string.char(10))',
    'io.stderr:write("on-stderr" .. string.char(10))',
  }), {})

  lu.assertEquals(cap.wait, 0)
  lu.assertEquals(cap.stdout, { 'on-stdout' })
  lu.assertEquals(cap.stderr, { 'on-stderr' })
end

function TestJobStdoutLineBuffered:test_two_arg_callback_gets_data_table()
  local got = {}
  local id = job.start(h.cmd({
    'io.write("two-args" .. string.char(10))',
  }), {
    on_stdout = function(_, data)
      lu.assertEquals(type(data), 'table')
      vim.list_extend(got, data)
    end,
  })

  lu.assertEquals(job.wait(id, 15000), 0)
  h.wait_for(function()
    return #got > 0
  end)
  h.drain(60)
  lu.assertEquals(got, { 'two-args' })
end

TestJobStdoutArityThree = {}

function TestJobStdoutArityThree:tearDown()
  h.cleanup()
end

function TestJobStdoutArityThree:test_three_arg_callbacks_receive_channel_name()
  local channels = {}
  local id = job.start(h.cmd({
    'io.write("o" .. string.char(10))',
    'io.stderr:write("e" .. string.char(10))',
  }), {
    on_stdout = function(_, data, chan)
      channels[#channels + 1] = chan
      lu.assertEquals(type(data), 'table')
    end,
    on_stderr = function(_, data, chan)
      channels[#channels + 1] = chan
    end,
  })

  lu.assertEquals(job.wait(id, 15000), 0)
  h.wait_for(function()
    return #channels >= 2
  end)
  h.drain(60)

  lu.assertEquals(channels, { 'stdout', 'stderr' })
end

TestJobStdoutRaw = {}

function TestJobStdoutRaw:tearDown()
  h.cleanup()
end

function TestJobStdoutRaw:test_raw_mode_passes_raw_chunks_with_newlines()
  local chunks = {}
  local id = job.start(h.cmd({
    'io.write("a" .. string.char(10) .. "b" .. string.char(10))',
  }), {
    raw = true,
    on_stdout = function(_, data)
      lu.assertEquals(type(data), 'table')
      chunks[#chunks + 1] = data[1]
    end,
  })

  lu.assertEquals(job.wait(id, 15000), 0)
  h.wait_for(function()
    return #chunks > 0
  end)
  h.drain(100)

  -- Raw mode does not split lines: the payload still carries the line breaks.
  lu.assertEquals(normalize(table.concat(chunks)), 'a\nb\n')
end

function TestJobStdoutRaw:test_line_buffered_mode_strips_newlines()
  local lines = {}
  local id = job.start(h.cmd({
    'io.write("a" .. string.char(10) .. "b" .. string.char(10))',
  }), {
    on_stdout = function(_, data)
      vim.list_extend(lines, data)
    end,
  })

  lu.assertEquals(job.wait(id, 15000), 0)
  h.wait_for(function()
    return #lines > 0
  end)
  h.drain(100)

  lu.assertEquals(lines, { 'a', 'b' })
  for _, line in ipairs(lines) do
    lu.assertNotStrContains(line, '\n')
  end
end

function TestJobStdoutRaw:test_raw_three_arg_callbacks_receive_channel_name()
  local channels = {}
  local id = job.start(h.cmd({
    'io.write("x")',
    'io.stderr:write("y")',
  }), {
    raw = true,
    on_stdout = function(_, _, chan)
      channels[#channels + 1] = chan
    end,
    on_stderr = function(_, _, chan)
      channels[#channels + 1] = chan
    end,
  })

  lu.assertEquals(job.wait(id, 15000), 0)
  h.wait_for(function()
    return #channels >= 2
  end)
  h.drain(100)

  table.sort(channels)
  lu.assertEquals(channels, { 'stderr', 'stdout' })
end

TestJobStdoutEncoding = {}

function TestJobStdoutEncoding:tearDown()
  h.cleanup()
end

function TestJobStdoutEncoding:test_output_is_unchanged_without_encoding()
  -- 0xE9 is 'é' in latin1; without an encoding option the bytes pass through.
  local raw = 'caf' .. string.char(233)
  local cap = h.capture(h.cmd({
    'io.write("caf" .. string.char(233))',
  }), {})
  lu.assertEquals(cap.wait, 0)
  lu.assertEquals(cap.stdout, { raw })
end

function TestJobStdoutEncoding:test_encoding_converts_latin1_to_utf8()
  local latin1 = 'caf' .. string.char(233)
  local expected = vim.fn.iconv(latin1, 'latin1', 'utf-8')
  if expected == '' then
    -- iconv is unavailable on this build: nothing to assert.
    return
  end
  lu.assertNotEquals(expected, latin1)

  local cap = h.capture(h.cmd({
    'io.write("caf" .. string.char(233))',
  }), { encoding = 'latin1' })

  lu.assertEquals(cap.wait, 0)
  lu.assertEquals(cap.stdout, { expected })
end

function TestJobStdoutEncoding:test_encoding_applies_to_stderr()
  local latin1 = 'err' .. string.char(233)
  local expected = vim.fn.iconv(latin1, 'latin1', 'utf-8')
  if expected == '' then
    return
  end

  local cap = h.capture(h.cmd({
    'io.stderr:write("err" .. string.char(233))',
  }), { encoding = 'latin1' })

  lu.assertEquals(cap.wait, 0)
  lu.assertEquals(cap.stderr, { expected })
end

return TestJobStdoutLineBuffered

