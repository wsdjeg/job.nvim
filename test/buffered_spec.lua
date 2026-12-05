-- test/buffered_spec.lua
-- Regression tests for the internal line buffering (buffered_data).
--
-- Bug: when a chunk contained no '\n' (e.g. a single-line JSON response body
-- larger than the pipe read chunk, ~64KB), the pending buffer was overwritten
-- instead of appended, so only the LAST chunk survived.

local lu = require('luaunit')
local job = require('job')

local buffered_data = job._buffered_data

---Feed raw chunks through buffered_data, mimicking the uv.read_start loop
---(including the final flush of the pending partial line at EOF).
---@param chunks string[]
---@return string reassembled
local function feed(chunks)
  local eof = ''
  local out = {}
  for _, chunk in ipairs(chunks) do
    local lines
    eof, lines = buffered_data(eof, chunk)
    vim.list_extend(out, lines)
  end
  if eof ~= '' then
    out[#out + 1] = eof
  end
  return table.concat(out, '\n')
end

---Assert two (possibly huge) strings are equal without dumping them on failure.
---@param actual string
---@param expected string
---@param label string
local function assertSameString(actual, expected, label)
  lu.assertEquals(#actual, #expected, label .. ': length mismatch')
  lu.assertEquals(actual:sub(1, 80), expected:sub(1, 80), label .. ': head mismatch')
  lu.assertEquals(
    actual:sub(-80),
    expected:sub(-80),
    label .. ': tail mismatch'
  )
end

TestBufferedData = {}

function TestBufferedData:test_single_line_with_newline()
  local eof, lines = buffered_data('', 'hello\n')
  lu.assertEquals(eof, '')
  lu.assertEquals(lines, { 'hello' })
end

function TestBufferedData:test_single_line_without_newline_keeps_data()
  local eof, lines = buffered_data('', 'hello')
  lu.assertEquals(eof, 'hello')
  lu.assertEquals(lines, {})
end

function TestBufferedData:test_partial_line_is_appended()
  -- the actual fix: no newline in either chunk -> must concatenate
  local eof, lines = buffered_data('', '{"items":[')
  lu.assertEquals(eof, '{"items":[')
  lu.assertEquals(lines, {})

  eof, lines = buffered_data(eof, '1,2,3]}')
  lu.assertEquals(eof, '{"items":[1,2,3]}')
  lu.assertEquals(lines, {})
end

function TestBufferedData:test_incomplete_line_is_completed()
  local eof, lines = buffered_data('', 'hel')
  lu.assertEquals(eof, 'hel')
  lu.assertEquals(lines, {})

  eof, lines = buffered_data(eof, 'lo world\n')
  lu.assertEquals(eof, '')
  lu.assertEquals(lines, { 'hello world' })
end

function TestBufferedData:test_eof_flush()
  local eof, lines = buffered_data('tail', '')
  lu.assertEquals(eof, '')
  lu.assertEquals(lines, { 'tail' })
end

function TestBufferedData:test_empty_chunk_with_empty_buffer()
  local eof, lines = buffered_data('', '')
  lu.assertEquals(eof, '')
  lu.assertEquals(lines, {})
end

function TestBufferedData:test_multiline_chunk_keeps_trailing_partial()
  local eof, lines = buffered_data('', 'a\nb\ncc')
  lu.assertEquals(eof, 'cc')
  lu.assertEquals(lines, { 'a', 'b' })
end

function TestBufferedData:test_multiline_spanning_chunks()
  local eof, lines = buffered_data('', 'a\nb')
  lu.assertEquals(#lines, 1)
  lu.assertEquals(lines, { 'a' })
  lu.assertEquals(eof, 'b')

  eof, lines = buffered_data(eof, 'c\nd\n')
  lu.assertEquals(lines, { 'bc', 'd' })
  lu.assertEquals(eof, '')

  lu.assertEquals(feed({ 'a\nb', 'c\nd\n' }), 'a\nbc\nd')
end

function TestBufferedData:test_crlf_normalized()
  lu.assertEquals(feed({ 'a\r\nb\r\n' }), 'a\nb')
end

function TestBufferedData:test_crlf_split_across_chunks()
  -- chunk boundary splits "\r\n": no stray '\r' may survive
  local got = feed({ 'a\r', '\nb\r', '\n' })
  lu.assertEquals(got, 'a\nb')
  lu.assertNotStrContains(got, '\r')
end

function TestBufferedData:test_reassemble_100k_single_line_json()
  local body = '{"items":["' .. string.rep('x', 100000) .. '"]}'
  local chunk_size = 65536
  local chunks = {}
  for i = 1, #body, chunk_size do
    chunks[#chunks + 1] = body:sub(i, i + chunk_size - 1)
  end
  lu.assertNotEquals(#chunks, 1, 'test body must span several chunks')
  assertSameString(feed(chunks), body, 'single-line JSON')
end

function TestBufferedData:test_reassemble_many_small_chunks()
  local body = string.rep('0123456789', 5000) -- 50k, no newline
  local chunks = {}
  for i = 1, #body, 1024 do
    chunks[#chunks + 1] = body:sub(i, i + 1023)
  end
  assertSameString(feed(chunks), body, 'many chunks')
end

-- End-to-end: a real process writing a >64KB single line must arrive intact.
TestJobBufferedPipe = {}

function TestJobBufferedPipe:test_large_single_line_from_process()
  local n = 200000
  local expected = string.rep('x', n)
  local lines = {}

  local id = job.start({
    vim.v.progpath,
    '--headless',
    '-u',
    'NONE',
    '-c',
    ('lua io.write(string.rep("x", %d))'):format(n),
    '-c',
    'qa!',
  }, {
    on_stdout = function(_, data)
      vim.list_extend(lines, data)
    end,
  })

  lu.assertTrue(id > 0, 'failed to start child nvim')
  lu.assertEquals(job.wait(id, 30000), 0)

  -- drain scheduled callbacks (final eof flush is vim.schedule'd)
  vim.wait(50, function()
    return false
  end)

  assertSameString(table.concat(lines, '\n'), expected, 'pipe output')
end

return TestBufferedData

