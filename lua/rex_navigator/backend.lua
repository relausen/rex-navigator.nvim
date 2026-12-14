-- Rex side of the navigation: environment, executable and "rex do" requests.
local M = {}

-- Runs inside "rex do". It moves Rex focus only while the pane that runs
-- Neovim is the focused pane of the active tab. With probe = true it reports
-- that state and moves nothing.
M.script = [[
local args = rex.args or {}
if rex.block_id == nil then
  error("rex_navigator: the source pane is unknown", 0)
end
local directions = { left = true, down = true, up = true, right = true }
if args.probe ~= true and not directions[args.direction] then
  error("rex_navigator: invalid direction", 0)
end
local view, view_err = rex.session.view({})
if view == nil then
  error(view_err or "rex_navigator: session.view failed", 0)
end
local focused = nil
if type(view.windows) == "table" then
  for _, window in ipairs(view.windows) do
    if window.window_id == view.active_window_id then
      focused = window.focused_block_id
      break
    end
  end
end
if args.probe == true then
  return { focused = focused == rex.block_id }
end
if focused ~= rex.block_id then
  return { moved = false }
end
local _, focus_err = rex.session.focus_direction({ direction = args.direction, wrap = false })
if focus_err ~= nil then
  error(focus_err, 0)
end
return { moved = true }
]]

-- One handoff at a time, so a held key cannot queue stale focus moves.
local pending = false

local function present(value)
  return type(value) == "string" and value ~= ""
end

---@class RexNavigatorContext
---@field block string
---@field server? string

---@return RexNavigatorContext? context
---@return string? reason Why Rex navigation is inactive.
function M.context()
  -- Inside tmux, the tmux navigator owns these keys.
  if present(vim.env.TMUX) then
    return nil, "a tmux session is active"
  end
  if not present(vim.env.REX_BLOCK) then
    return nil, "Neovim does not run in a Rex terminal"
  end
  return {
    block = vim.env.REX_BLOCK,
    server = present(vim.env.REX_SERVER) and vim.env.REX_SERVER or nil,
  }
end

---@param options RexNavigatorConfig
---@return string? command
---@return string? error
function M.executable(options)
  local command = options.executable
  if command == nil then
    if not present(vim.env.REX_BIN_DIR) then
      return nil, "REX_BIN_DIR is not set; set the executable option."
    end
    -- Use the CLI that belongs to the Rex server, never another rex on PATH.
    command = vim.fs.joinpath(vim.env.REX_BIN_DIR, "rex")
  end
  if vim.fn.executable(command) ~= 1 then
    return nil, "The rex executable is not available. Run :checkhealth rex_navigator."
  end
  return command
end

---@param context RexNavigatorContext
---@param command string
---@param arguments table
---@return string[]
local function request(context, command, arguments)
  local argv = { command }
  if context.server ~= nil then
    vim.list_extend(argv, { "-S", context.server })
  end
  vim.list_extend(argv, {
    "do", "-b", context.block,
    "-e", M.script, "--args", vim.json.encode(arguments),
  })
  return argv
end

---Ask Rex to move focus from the Neovim pane. Does not wait for the result.
---@param direction RexNavigatorDirection
---@param options RexNavigatorConfig
---@param on_failure fun(code: integer) Receives the exit code of a failed request.
---@return boolean accepted
---@return string? error A problem that stopped the request before it started.
function M.focus(direction, options, on_failure)
  local context = M.context()
  if context == nil or pending then
    return false
  end
  local command, err = M.executable(options)
  if command == nil then
    return false, err
  end
  pending = true
  -- No output pipes: only the exit code matters, and output is never shown.
  local ok = pcall(vim.system, request(context, command, { direction = direction }), {
    stdout = false,
    stderr = false,
    timeout = options.timeout_ms,
  }, vim.schedule_wrap(function(result)
    pending = false
    if result.code ~= 0 then
      on_failure(result.code)
    end
  end))
  if not ok then
    pending = false
    return false, "Could not start the rex executable."
  end
  return true
end

---Check the Rex connection and the focus of this pane. Moves nothing; blocks.
---@param options RexNavigatorConfig
---@return boolean? focused Whether this pane has Rex focus; nil on failure.
---@return string? error
function M.probe(options)
  local context, reason = M.context()
  if context == nil then
    return nil, reason
  end
  local command, err = M.executable(options)
  if command == nil then
    return nil, err
  end
  local ok, process = pcall(vim.system, request(context, command, { probe = true }), {
    stderr = false,
    text = true,
    timeout = options.timeout_ms,
  })
  if not ok then
    return nil, "Could not start the rex executable."
  end
  local result = process:wait()
  if result.code ~= 0 then
    return nil, ("The Rex probe failed (exit %d)."):format(result.code)
  end
  local decoded, value = pcall(vim.json.decode, result.stdout or "")
  if not decoded or type(value) ~= "table" or type(value.focused) ~= "boolean" then
    return nil, "The Rex probe returned an unexpected result."
  end
  return value.focused
end

return M
