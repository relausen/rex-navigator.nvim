-- Isolated tests for the rex_navigator module and its plugin entry point.
-- Synthetic Rex values and stubbed processes: no Rex request is made, and no
-- user configuration or plugin is loaded.
--
--   nvim --headless -u NONE -i NONE -n --noplugin -l <root>/tests/rex_navigator/run.lua
local source = debug.getinfo(1, "S").source:sub(2)
local root = assert(source:match("^(.*)/tests/rex_navigator/run%.lua$"), "Run this file with an absolute path.")
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

local DIRECTIONS = { "left", "down", "up", "right" }
local ENVIRONMENT = { "TMUX", "REX_BLOCK", "REX_SERVER", "REX_BIN_DIR" }
local BIN_DIR = "/synthetic/Rex Server/bin"
local REX = BIN_DIR .. "/rex"
local SERVER = "unix:///synthetic/rex.sock"
local BLOCK = "block:synthetic"
local TMUX = "/synthetic/tmux,1,0"
local PLUGIN = root .. "/plugin/rex_navigator.lua"

vim.o.splitright = true
vim.o.splitbelow = true

local assertions, scenarios = 0, 0
local cleanups = {}

local function expect(condition, message)
  assertions = assertions + 1
  if not condition then
    error(message, 2)
  end
end

local function equal(actual, expected, message)
  expect(
    vim.deep_equal(actual, expected),
    ("%s\nexpected: %s\nactual: %s"):format(message, vim.inspect(expected), vim.inspect(actual))
  )
end

---Run cleanup when the scenario ends, also after a failure.
local function defer(cleanup)
  table.insert(cleanups, cleanup)
end

---Replace a field until the scenario ends.
local function patch(target, key, value)
  local previous = rawget(target, key)
  rawset(target, key, value)
  defer(function()
    rawset(target, key, previous)
  end)
end

---Set the Rex variables until the scenario ends. false unsets a variable.
local function rex_environment(overrides)
  local values = { REX_BLOCK = BLOCK, REX_SERVER = SERVER, REX_BIN_DIR = BIN_DIR }
  for name, value in pairs(overrides or {}) do
    values[name] = value or nil
  end
  for _, name in ipairs(ENVIRONMENT) do
    local previous = vim.env[name]
    vim.env[name] = values[name]
    defer(function()
      vim.env[name] = previous
    end)
  end
end

---Stub processes and notifications until the scenario ends.
local function stub(options)
  options = options or {}
  local calls = { commands = {}, probes = {}, notes = {}, once = {} }
  patch(vim.fn, "executable", function(path)
    table.insert(calls.probes, path)
    return options.missing and 0 or 1
  end)
  patch(vim, "system", function(argv, opts, on_exit)
    table.insert(calls.commands, { argv = argv, opts = opts })
    if options.spawn_error then
      error("synthetic spawn failure")
    end
    if on_exit == nil then
      return {
        wait = function()
          return { code = options.code or 0, stdout = options.stdout or '{"focused":true}' }
        end,
      }
    end
    local function finish(code)
      -- The module must never read output: any access fails the test.
      on_exit(setmetatable({ code = code }, {
        __index = function(_, field)
          error("command output was read: " .. tostring(field))
        end,
      }))
    end
    if options.deferred then
      calls.finish = finish
    else
      finish(options.code or 0)
    end
    return {}
  end)
  patch(vim, "notify", function(message, level)
    table.insert(calls.notes, { message = message, level = level })
  end)
  local shown = {}
  patch(vim, "notify_once", function(message, level)
    if not shown[message] then
      shown[message] = true
      table.insert(calls.once, { message = message, level = level })
    end
    return true
  end)
  return calls
end

local function flush()
  vim.wait(20, function()
    return false
  end, 1)
end

---Load the modules again, with new module state.
local function fresh()
  for name in pairs(package.loaded) do
    if name == "rex_navigator" or vim.startswith(name, "rex_navigator.") then
      package.loaded[name] = nil
    end
  end
  return require("rex_navigator"), require("rex_navigator.backend")
end

local function global(lhs)
  local id = vim.keycode(lhs)
  for _, mapping in ipairs(vim.api.nvim_get_keymap("n")) do
    if vim.keycode(mapping.lhs) == id then
      return mapping
    end
  end
  return nil
end

local function foreign(lhs)
  local callback = function() end
  vim.keymap.set("n", lhs, callback, { desc = "foreign" })
  return callback
end

local function remove_entry_point()
  pcall(vim.api.nvim_del_user_command, "RexNavigate")
  for _, name in ipairs({ "Left", "Down", "Up", "Right" }) do
    pcall(vim.keymap.del, "n", "<Plug>(RexNavigate" .. name .. ")")
  end
  vim.g.loaded_rex_navigator = nil
end

local function reset_editor()
  vim.cmd("silent! only")
  for _, lhs in ipairs({ "<C-h>", "<C-j>", "<C-k>", "<C-l>", "<M-h>" }) do
    pcall(vim.keymap.del, "n", lhs)
  end
  remove_entry_point()
end

local function scenario(name, run)
  scenarios = scenarios + 1
  reset_editor()
  local ok, err = xpcall(run, debug.traceback)
  for index = #cleanups, 1, -1 do
    cleanups[index]()
  end
  cleanups = {}
  if not ok then
    error(("scenario %q failed: %s"):format(name, err), 0)
  end
end

---Return the window to start from, and the window that the direction reaches.
local function split_for(direction)
  vim.cmd((direction == "left" or direction == "right") and "vsplit" or "split")
  local second = vim.api.nvim_get_current_win()
  vim.cmd("wincmd p")
  local first = vim.api.nvim_get_current_win()
  if direction == "left" or direction == "up" then
    first, second = second, first
  end
  vim.api.nvim_set_current_win(first)
  return first, second
end

local function check_request(call, backend, arguments, server)
  local expected = { REX }
  if server ~= false then
    vim.list_extend(expected, { "-S", SERVER })
  end
  vim.list_extend(expected, { "do", "-b", BLOCK, "-e", backend.script, "--args" })
  equal({ unpack(call.argv, 1, #call.argv - 1) }, expected, "Use argv, the server's CLI and the source pane.")
  equal(vim.json.decode(call.argv[#call.argv]), arguments, "Pass exactly these arguments.")
end

local function patch_old_neovim()
  local has = vim.fn.has
  patch(vim.fn, "has", function(feature)
    if feature == "nvim-0.10" then
      return 0
    end
    return has(feature)
  end)
end

-- Navigation -----------------------------------------------------------------

for _, direction in ipairs(DIRECTIONS) do
  scenario("local move " .. direction, function()
    rex_environment()
    local calls = stub()
    local navigator = fresh()
    local _, target = split_for(direction)
    expect(navigator.navigate(direction), "A move between Neovim windows must succeed.")
    equal(vim.api.nvim_get_current_win(), target, "The neighbouring Neovim window must get focus.")
    equal(calls.commands, {}, "A local move must not start rex.")
    equal(calls.probes, {}, "A local move must not look up the executable.")
  end)

  scenario("edge handoff " .. direction, function()
    rex_environment()
    local calls = stub()
    local navigator, backend = fresh()
    expect(navigator.navigate(direction), "An edge press must start a handoff.")
    equal(#calls.commands, 1, "One request per edge press.")
    check_request(calls.commands[1], backend, { direction = direction })
    equal(calls.commands[1].opts, { stdout = false, stderr = false, timeout = 1000 }, "No output pipes, and a time limit.")
    flush()
    equal(calls.notes, {}, "A successful handoff is silent.")
    equal(calls.once, {}, "A successful handoff is silent.")
  end)
end

scenario("no server hint, empty TMUX", function()
  rex_environment({ REX_SERVER = false, TMUX = "" })
  local calls = stub()
  local navigator, backend = fresh()
  expect(navigator.navigate("left"), "An empty TMUX is no tmux session.")
  check_request(calls.commands[1], backend, { direction = "left" }, false)
end)

for label, overrides in pairs({
  ["no block"] = { REX_BLOCK = false },
  ["empty block"] = { REX_BLOCK = "" },
  tmux = { TMUX = TMUX },
}) do
  scenario("inactive: " .. label, function()
    rex_environment(overrides)
    local calls = stub()
    local navigator = fresh()
    local callback = foreign("<C-h>")
    expect(not navigator.setup(), "setup() must install nothing here.")
    equal(global("<C-h>").callback, callback, "Existing mappings must stay.")
    expect(not navigator.is_available(), "Rex handoffs must be unavailable.")
    expect(not navigator.navigate("left"), "An edge press must not hand off.")
    equal(calls.commands, {}, "No rex process may start.")
    equal(calls.notes, {}, "Nothing to report.")
    equal(calls.once, {}, "Nothing to report.")
  end)
end

-- Failures -------------------------------------------------------------------

scenario("window command error", function()
  rex_environment()
  local calls = stub()
  local navigator = fresh()
  patch(vim.cmd, "wincmd", function()
    error("E11: Invalid in command-line window")
  end)
  expect(not navigator.navigate("left"), "A failed window command must not hand off.")
  equal(calls.commands, {}, "A failed window command must not move Rex focus.")
  equal(#calls.notes, 1, "The failure is reported.")
end)

scenario("missing executable is reported once", function()
  rex_environment()
  local calls = stub({ missing = true })
  local navigator = fresh()
  expect(navigator.setup({ keymaps = true }), "Mappings still install; local moves need no rex.")
  expect(not navigator.navigate("left"), "No handoff without rex.")
  expect(not navigator.navigate("down"), "No handoff without rex.")
  equal(calls.commands, {}, "No process may start.")
  equal(#calls.once, 1, "setup() and the edge presses share one message.")
end)

scenario("no PATH search without REX_BIN_DIR", function()
  rex_environment({ REX_BIN_DIR = false })
  local calls = stub()
  local navigator = fresh()
  expect(not navigator.navigate("left"), "No handoff without an executable.")
  expect(not navigator.navigate("left"), "No handoff without an executable.")
  equal(calls.probes, {}, "Another rex on PATH must not be used.")
  equal(#calls.once, 1, "Reported once.")
end)

scenario("spawn failure releases the handoff", function()
  rex_environment()
  local options = { spawn_error = true }
  local calls = stub(options)
  local navigator = fresh()
  expect(not navigator.navigate("left"), "A spawn failure is no handoff.")
  equal(#calls.once, 1, "The spawn failure is reported.")
  options.spawn_error = false
  expect(navigator.navigate("left"), "A new handoff must be possible after a spawn failure.")
  equal(#calls.commands, 2, "The second press starts a new request.")
end)

scenario("failed request reports only the exit code", function()
  rex_environment()
  local calls = stub({ code = 124 })
  local navigator = fresh()
  expect(navigator.navigate("left"), "The request starts.")
  flush()
  equal(#calls.notes, 1, "One failure notification.")
  expect(calls.notes[1].message:find("exit 124", 1, true) ~= nil, "The exit code is reported.")
  equal(#calls.commands, 1, "No automatic retry.")
end)

scenario("one handoff at a time", function()
  rex_environment()
  local calls = stub({ deferred = true })
  local navigator = fresh()
  expect(navigator.navigate("left"), "The first edge press starts a handoff.")
  expect(not navigator.navigate("left"), "A second edge press must wait for the first handoff.")
  equal(#calls.commands, 1, "Only one request at a time.")
  local _, target = split_for("right")
  expect(navigator.navigate("right"), "Moves between Neovim windows do not wait.")
  equal(vim.api.nvim_get_current_win(), target, "The local move happens.")
  equal(#calls.commands, 1, "A local move starts no request.")
  calls.finish(0)
  flush()
  expect(navigator.navigate("right"), "After completion, an edge press hands off again.")
  equal(#calls.commands, 2, "A new request starts.")
  calls.finish(0)
  flush()
end)

-- Options --------------------------------------------------------------------

scenario("invalid options", function()
  rex_environment()
  stub()
  local navigator = fresh()
  local callback = foreign("<C-h>")
  for _, opts in ipairs({
    false, "x", 42,
    { timeout_ms = 0 }, { timeout_ms = -1 }, { timeout_ms = 1.5 }, { timeout_ms = math.huge },
    { timeout_ms = 0 / 0 }, { timeout_ms = 60001 }, { timeout_ms = "1000" },
    { executable = "" }, { executable = 42 },
    { keymaps = "yes" }, { keymaps = 1 }, { keymaps = { diagonal = "<C-x>" } },
    { keymaps = { left = 1 } }, { keymaps = { left = "" } }, { keymaps = { left = true } },
  }) do
    local ok, err = pcall(function()
      navigator.setup(opts)
    end)
    expect(not ok, "Must be rejected: " .. vim.inspect(opts))
    expect(
      type(err) == "string" and err:find("run%.lua:%d+: rex_navigator%.setup: ") ~= nil,
      "The error must name the caller and the function: " .. tostring(err)
    )
  end
  equal(global("<C-h>").callback, callback, "Invalid options must not change mappings.")
end)

scenario("options are copied", function()
  rex_environment()
  local calls = stub()
  local navigator = fresh()
  local opts = { timeout_ms = 250, executable = "/synthetic/custom rex" }
  expect(not navigator.setup(opts), "Default keymaps = false installs nothing.")
  opts.timeout_ms, opts.executable = 9, "/changed"
  expect(navigator.navigate("left"), "Navigation works without mappings.")
  equal(calls.commands[1].argv[1], "/synthetic/custom rex", "The configured executable is used.")
  equal(calls.commands[1].opts.timeout, 250, "Later changes to the table must not matter.")
end)

-- Mappings -------------------------------------------------------------------

scenario("default setup installs no mappings", function()
  rex_environment()
  stub()
  local navigator = fresh()
  expect(not navigator.setup(), "Default setup() installs no mappings.")
  equal(global("<C-h>"), nil, "No mapping is installed by default.")
end)

scenario("keymaps = true installs default mappings", function()
  rex_environment()
  stub()
  local navigator = fresh()
  expect(navigator.setup({ keymaps = true }), "keymaps = true installs default mappings in Rex.")
  for _, lhs in ipairs({ "<C-h>", "<C-j>", "<C-k>", "<C-l>" }) do
    expect(global(lhs) ~= nil, lhs .. " must be mapped.")
  end
  equal(global("<C-h>").desc, "Navigate left (Neovim/Rex)", "Mappings have a description.")
end)

scenario("custom keymaps table maps listed directions only", function()
  rex_environment()
  stub()
  local navigator = fresh()
  expect(navigator.setup({ keymaps = { left = "<M-h>", down = false } }), "Custom mappings install.")
  expect(global("<M-h>") ~= nil, "The custom key is mapped.")
  equal(global("<C-h>"), nil, "Unlisted directions are not mapped.")
  equal(global("<C-j>"), nil, "Disabled directions are not mapped.")
end)

-- Neovim version -------------------------------------------------------------

scenario("old Neovim", function()
  rex_environment()
  local calls = stub()
  local navigator = fresh()
  patch_old_neovim()
  patch(vim.cmd, "wincmd", function()
    error("A window command must not run on an unsupported version.")
  end)
  expect(not navigator.setup(), "setup() does nothing.")
  expect(not navigator.navigate("left"), "navigate() does nothing.")
  equal(calls.commands, {}, "No process starts.")
  equal(#calls.once, 1, "One error for the unsupported version.")
  equal(calls.once[1].level, vim.log.levels.ERROR, "The version problem is an error.")
  dofile(PLUGIN)
  equal(vim.api.nvim_get_commands({}).RexNavigate, nil, "The entry point defines nothing.")
  equal(vim.g.loaded_rex_navigator, nil, "The entry point does not mark itself as loaded.")
end)

-- Entry point ----------------------------------------------------------------

scenario("entry point", function()
  rex_environment()
  local calls = stub()
  fresh()
  package.loaded["rex_navigator"] = nil
  package.loaded["rex_navigator.backend"] = nil
  dofile(PLUGIN)
  equal(package.loaded["rex_navigator"], nil, "The entry point must not load the module.")
  equal(package.loaded["rex_navigator.backend"], nil, "The entry point must not load the backend.")
  equal(vim.g.loaded_rex_navigator, 1, "The entry point marks itself as loaded.")
  local command = vim.api.nvim_get_commands({}).RexNavigate
  expect(command ~= nil and command.nargs == "1", ":RexNavigate takes one argument.")
  local completion = vim.fn.getcompletion("RexNavigate ", "cmdline")
  table.sort(completion)
  equal(completion, { "down", "left", "right", "up" }, "All directions complete.")
  equal(vim.fn.getcompletion("RexNavigate r", "cmdline"), { "right" }, "Completion filters by prefix.")

  local seen = {}
  package.loaded["rex_navigator"] = {
    navigate = function(direction)
      table.insert(seen, direction)
    end,
  }
  defer(function()
    package.loaded["rex_navigator"] = nil
  end)
  for _, name in ipairs({ "Left", "Down", "Up", "Right" }) do
    vim.fn.maparg("<Plug>(RexNavigate" .. name .. ")", "n", false, true).callback()
  end
  vim.cmd("RexNavigate up")
  vim.cmd("RexNavigate diagonal")
  equal(seen, { "left", "down", "up", "right", "up" }, "Mappings and the command call navigate().")
  equal(#calls.notes, 1, "An invalid direction is reported.")

  -- The documented user mapping reaches navigate() through <Plug>.
  vim.keymap.set("n", "<M-h>", "<Plug>(RexNavigateLeft)")
  vim.cmd.normal(vim.keycode("<M-h>"))
  equal(seen[#seen], "left", "A key mapped to <Plug>(RexNavigateLeft) navigates left.")
  equal(#seen, 6, "The user mapping navigates once.")

  dofile(PLUGIN)
  equal(#seen, 6, "Sourcing the entry point again changes nothing.")
end)

-- Health check ---------------------------------------------------------------

local function health_report()
  local report = {}
  for _, kind in ipairs({ "start", "ok", "info", "warn", "error" }) do
    patch(vim.health, kind, function(message)
      table.insert(report, { kind = kind, message = message })
    end)
  end
  return report
end

local function kinds(report)
  return vim.tbl_map(function(item)
    return item.kind
  end, report)
end

scenario("health: old Neovim", function()
  rex_environment()
  stub()
  fresh()
  patch_old_neovim()
  local report = health_report()
  require("rex_navigator.health").check()
  equal(kinds(report), { "start", "error" }, "Only the version error.")
end)

scenario("health: outside Rex", function()
  rex_environment({ TMUX = TMUX })
  local calls = stub()
  fresh()
  local report = health_report()
  require("rex_navigator.health").check()
  equal(kinds(report), { "start", "ok", "info" }, "Inactive outside Rex.")
  expect(report[3].message:find("tmux", 1, true) ~= nil, "The reason is given.")
  equal(calls.commands, {}, "No probe outside Rex.")
end)

scenario("health: missing executable", function()
  rex_environment()
  stub({ missing = true })
  fresh()
  local report = health_report()
  require("rex_navigator.health").check()
  equal(kinds(report), { "start", "ok", "ok", "error" }, "The missing executable is an error.")
end)

scenario("health: all checks pass", function()
  rex_environment()
  local calls = stub()
  local navigator, backend = fresh()
  navigator.setup()
  local report = health_report()
  require("rex_navigator.health").check()
  equal(kinds(report), { "start", "ok", "ok", "ok", "ok" }, "Every check passes.")
  equal(#calls.commands, 1, "One probe.")
  check_request(calls.commands[1], backend, { probe = true })
  equal(calls.commands[1].opts, { stderr = false, text = true, timeout = 1000 }, "The probe has a time limit.")
end)

for label, case in pairs({
  ["pane without focus"] = { options = { stdout = '{"focused":false}' }, kind = "warn" },
  ["probe failure"] = { options = { code = 1 }, kind = "error", text = "exit 1" },
  ["unexpected probe result"] = { options = { stdout = "[]" }, kind = "error" },
  ["probe output is no JSON"] = { options = { stdout = "not json" }, kind = "error" },
}) do
  scenario("health: " .. label, function()
    rex_environment()
    stub(case.options)
    local navigator = fresh()
    navigator.setup()
    local report = health_report()
    require("rex_navigator.health").check()
    equal(report[5].kind, case.kind, "The probe result is reported.")
    if case.text then
      expect(report[5].message:find(case.text, 1, true) ~= nil, "The exit code is reported.")
    end
  end)
end

-- Rex script -----------------------------------------------------------------

local function run_script(args, view, options)
  options = options or {}
  local backend = select(2, fresh())
  local calls = {}
  local rex = {
    args = args,
    block_id = (not options.no_block) and BLOCK or nil,
    session = {
      view = function(request)
        calls.view = request
        if view == false then
          return nil, "synthetic view failure"
        end
        return view
      end,
      focus_direction = function(request)
        calls.focus = request
        if options.focus_error then
          return nil, "synthetic focus failure"
        end
        return { revision = 2 }
      end,
    },
  }
  local chunk = assert(load(backend.script, "=rex_navigator.script", "t", setmetatable({ rex = rex }, { __index = _G })))
  local ok, result = pcall(chunk)
  return ok, result, calls
end

local function view(active, focused)
  return {
    active_window_id = active,
    windows = {
      { window_id = "window:a", focused_block_id = focused },
      { window_id = "window:b", focused_block_id = "block:other" },
    },
  }
end

scenario("script moves focus from the focused source pane", function()
  local ok, result, calls = run_script({ direction = "left" }, view("window:a", BLOCK))
  expect(ok, tostring(result))
  equal(result, { moved = true }, "The script reports the move.")
  equal(calls.view, {}, "session.view uses the script's session.")
  equal(calls.focus, { direction = "left", wrap = false }, "Focus moves without wrap.")
end)

for label, case in pairs({
  ["source pane in an inactive tab"] = view("window:b", BLOCK),
  ["other pane focused"] = view("window:a", "block:other"),
  ["no windows"] = { active_window_id = nil, windows = nil },
  ["windows of an unknown type"] = { active_window_id = "window:a", windows = "unexpected" },
}) do
  scenario("script ignores " .. label, function()
    local ok, result, calls = run_script({ direction = "left" }, case)
    expect(ok, tostring(result))
    equal(result, { moved = false }, "Nothing moves.")
    equal(calls.focus, nil, "Focus is not changed.")
  end)
end

for label, case in pairs({
  ["view failure"] = { args = { direction = "left" }, view = false, message = "synthetic view failure" },
  ["focus failure"] = { args = { direction = "left" }, view = view("window:a", BLOCK), options = { focus_error = true }, message = "synthetic focus failure", attempted = true },
  ["invalid direction"] = { args = { direction = "diagonal" }, view = view("window:a", BLOCK), message = "invalid direction" },
  ["missing arguments"] = { args = nil, view = view("window:a", BLOCK), message = "invalid direction" },
  ["unknown source pane"] = { args = { direction = "left" }, view = view("window:a", BLOCK), options = { no_block = true }, message = "source pane" },
}) do
  scenario("script fails on " .. label, function()
    local ok, result, calls = run_script(case.args, case.view, case.options)
    expect(not ok, "The script must fail.")
    expect(tostring(result):find(case.message, 1, true) ~= nil, "The failure is named: " .. tostring(result))
    if case.attempted then
      equal(calls.focus, { direction = "left", wrap = false }, "The failed request was the focus move.")
    else
      equal(calls.focus, nil, "Focus is not changed.")
    end
    if case.view ~= false and not case.attempted then
      equal(calls.view, nil, "Invalid input fails before any request.")
    end
  end)
end

scenario("script probe reports focus and moves nothing", function()
  local ok, result, calls = run_script({ probe = true }, view("window:a", BLOCK))
  expect(ok, tostring(result))
  equal(result, { focused = true }, "The probe reports focus.")
  equal(calls.focus, nil, "The probe moves nothing.")
  ok, result = run_script({ probe = true }, view("window:a", "block:other"))
  expect(ok, tostring(result))
  equal(result, { focused = false }, "The probe reports missing focus.")
end)

-- Help file ------------------------------------------------------------------

scenario("help tags are current and links resolve", function()
  local declared, links = {}, {}
  for _, line in ipairs(vim.fn.readfile(root .. "/doc/rex-navigator.txt")) do
    for tag in line:gmatch("%*([^%s%*|]+)%*") do
      declared[tag] = true
    end
    for link in line:gmatch("|([^%s|]+)|") do
      links[link] = true
    end
  end
  local listed = {}
  for _, line in ipairs(vim.fn.readfile(root .. "/doc/tags")) do
    local tag, file = line:match("^([^\t]+)\t([^\t]+)\t")
    if tag then
      listed[tag] = file
    end
  end
  for tag in pairs(declared) do
    equal(listed[tag], "rex-navigator.txt", "doc/tags lacks " .. tag .. "; run :helptags.")
  end
  for tag in pairs(listed) do
    expect(declared[tag], "doc/tags lists the removed tag " .. tag .. "; run :helptags.")
  end
  for link in pairs(links) do
    expect(declared[link], "The help link |" .. link .. "| has no target.")
  end
end)

print(("Passed %d scenarios and %d assertions; no Rex request was made."):format(scenarios, assertions))
