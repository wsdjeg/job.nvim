-- test/start_spec.lua
-- Validation of job.start() arguments, plus spawn options (cwd/env/shell/...).

local lu = require('luaunit')
local job = require('job')
local h = require('helpers')

TestJobStartValidate = {}

function TestJobStartValidate:tearDown()
  h.cleanup()
end

function TestJobStartValidate:test_rejects_wrong_cmd_type()
  lu.assertEquals(job.start(nil, {}), 0)
  lu.assertEquals(job.start(123, {}), 0)
  lu.assertEquals(job.start(true, {}), 0)
  lu.assertEquals(job.start(function() end, {}), 0)
end

function TestJobStartValidate:test_rejects_empty_cmd()
  lu.assertEquals(job.start('', {}), 0)
  lu.assertEquals(job.start({}, {}), 0)
end

function TestJobStartValidate:test_rejects_non_string_argv_element()
  lu.assertEquals(job.start({ 'nvim', 1 }, {}), 0)
  lu.assertEquals(job.start({ 'nvim', {} }, {}), 0)
end

function TestJobStartValidate:test_rejects_empty_program_name()
  lu.assertEquals(job.start({ '' }, {}), 0)
end

function TestJobStartValidate:test_returns_minus_one_for_missing_executable()
  lu.assertEquals(job.start({ 'job_nvim_no_such_binary_123' }, {}), -1)
end

function TestJobStartValidate:test_returns_minus_two_for_non_directory_cwd()
  lu.assertEquals(
    job.start(h.cmd({ 'io.write("x")' }), { cwd = '/no/such/dir/job.nvim' }),
    -2
  )
end

function TestJobStartValidate:test_returns_minus_two_when_cwd_is_a_file()
  local file = h.script({ 'return true' })
  lu.assertEquals(job.start(h.cmd({ 'io.write("x")' }), { cwd = file }), -2)
end

function TestJobStartValidate:test_successful_start_returns_positive_id()
  local cap = h.capture(h.cmd({ 'io.write("started")' }), {})
  lu.assertTrue(cap.id > 0)
  lu.assertEquals(cap.wait, 0)
  lu.assertEquals(cap.stdout, { 'started' })
end

function TestJobStartValidate:test_ids_increase_monotonically()
  local a = job.start(h.cmd({ 'io.write("a")' }), {})
  local b = job.start(h.cmd({ 'io.write("b")' }), {})
  lu.assertTrue(a > 0)
  lu.assertTrue(b > a, ('expected %d > %d'):format(b, a))
  lu.assertEquals(job.wait(a, 15000), 0)
  lu.assertEquals(job.wait(b, 15000), 0)
  h.drain(80)
end

function TestJobStartValidate:test_works_without_opts_table()
  -- opts is optional: start(cmd) must not throw
  local id = job.start(h.cmd({ 'io.write("no-opts")' }))
  lu.assertTrue(id > 0)
  lu.assertEquals(job.wait(id, 15000), 0)
end

function TestJobStartValidate:test_cwd_is_used_by_child()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, 'p')
  vim.fn.writefile({ 'marker' }, dir .. '/job_cwd_marker.txt')

  local cap = h.capture(h.cmd({
    'local f = io.open("job_cwd_marker.txt", "r")',
    'io.write(f and "found" or "missing")',
  }), { cwd = dir })

  vim.fn.delete(dir, 'rf')

  lu.assertEquals(cap.wait, 0)
  lu.assertEquals(cap.stdout, { 'found' })
end

function TestJobStartValidate:test_detached_job_runs()
  local cap = h.capture(h.cmd({ 'io.write("detached")' }), { detached = true })
  lu.assertEquals(cap.wait, 0)
  lu.assertEquals(cap.stdout, { 'detached' })
end

TestJobStartEnv = {}

function TestJobStartEnv:tearDown()
  vim.env.JOB_SPEC_INHERIT = nil
  h.cleanup()
end

function TestJobStartEnv:test_env_map_is_passed_to_child()
  local cap = h.capture(h.cmd({ 'io.write(vim.env.JOB_SPEC_ENV or "unset")' }), {
    env = { JOB_SPEC_ENV = 'hello' },
  })
  lu.assertEquals(cap.wait, 0)
  lu.assertEquals(cap.stdout, { 'hello' })
end

function TestJobStartEnv:test_env_number_value_is_stringified()
  local cap = h.capture(h.cmd({ 'io.write(vim.env.JOB_SPEC_NUM or "unset")' }), {
    env = { JOB_SPEC_NUM = 4242 },
  })
  lu.assertEquals(cap.wait, 0)
  lu.assertEquals(cap.stdout, { '4242' })
end

function TestJobStartEnv:test_parent_env_is_inherited_by_default()
  vim.env.JOB_SPEC_INHERIT = 'from-parent'
  local cap = h.capture(h.cmd({ 'io.write(vim.env.JOB_SPEC_INHERIT or "nil")' }), {})
  lu.assertEquals(cap.wait, 0)
  lu.assertEquals(cap.stdout, { 'from-parent' })
end

function TestJobStartEnv:test_env_map_overrides_parent_value()
  vim.env.JOB_SPEC_INHERIT = 'from-parent'
  local cap = h.capture(h.cmd({ 'io.write(vim.env.JOB_SPEC_INHERIT or "nil")' }), {
    env = { JOB_SPEC_INHERIT = 'from-child' },
  })
  lu.assertEquals(cap.wait, 0)
  lu.assertEquals(cap.stdout, { 'from-child' })
end

function TestJobStartEnv:test_clear_env_drops_inherited_variables()
  vim.env.JOB_SPEC_INHERIT = 'from-parent'
  local cap = h.capture(h.cmd({
    'io.write("only=" .. tostring(vim.env.JOB_SPEC_ONLY))',
    'io.write("|inherit=" .. tostring(vim.env.JOB_SPEC_INHERIT))',
  }), {
    clear_env = true,
    -- luv needs the "k=v" array form when the environment is replaced.
    env = { 'PATH=' .. (vim.env.PATH or ''), 'JOB_SPEC_ONLY=only' },
  })
  lu.assertEquals(cap.wait, 0)
  lu.assertEquals(cap.stdout, { 'only=only|inherit=nil' })
end

TestJobStartShell = {}

function TestJobStartShell:tearDown()
  h.cleanup()
end

function TestJobStartShell:test_string_cmd_runs_through_shell()
  local cap = h.capture('echo job_nvim_shell_ok', {})
  lu.assertEquals(cap.wait, 0)
  lu.assertEquals(table.concat(cap.stdout, '\n'), 'job_nvim_shell_ok')
end

function TestJobStartShell:test_string_cmd_exit_code_is_reported()
  local cap = h.capture('exit 4', {})
  lu.assertEquals(cap.wait, 4)
end

TestJobStartCallbacks = {}

function TestJobStartCallbacks:tearDown()
  h.cleanup()
end

function TestJobStartCallbacks:test_non_callable_callbacks_are_ignored()
  local id = job.start(h.cmd({ 'io.write("still-runs")' }), {
    on_stdout = 123,
    on_stderr = 'not-a-function',
    on_exit = false,
  })
  lu.assertTrue(id > 0)
  lu.assertEquals(job.wait(id, 15000), 0)
  h.drain(100)
end

function TestJobStartCallbacks:test_job_without_any_callback_completes()
  -- exercises the default (no on_stdout/on_stderr/on_exit) code paths
  local id = job.start(h.cmd({
    'io.write("out")',
    'io.stderr:write("err")',
  }), {})
  lu.assertTrue(id > 0)
  lu.assertEquals(job.wait(id, 15000), 0)
  h.drain(100)
end

return TestJobStartValidate

