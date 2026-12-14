local M = {}

M.DEFAULT_TIMEOUT_MS = 1000
M.MAX_TIMEOUT_MS = 60000
M.WINCMD = { left = "h", down = "j", up = "k", right = "l" }
M.DEFAULT_KEYMAPS = { left = "<C-h>", down = "<C-j>", up = "<C-k>", right = "<C-l>" }

---@class RexNavigatorOptions
---@field executable? string Absolute path of the rex executable.
---@field timeout_ms? integer Time limit of one handoff in milliseconds (1..60000).
---@field keymaps? boolean|table<string, string|false> Keymaps installed by setup() in Rex.

local current = {
  executable = nil,
  timeout_ms = M.DEFAULT_TIMEOUT_MS,
}

---@return { executable?: string, timeout_ms: integer }
function M.get()
  return current
end

---@param value { executable?: string, timeout_ms: integer }
function M.set(value)
  current = value
end

---Validate setup() options and return normalized config + optional keymap table.
---@param opts any
---@return { executable?: string, timeout_ms: integer }? options
---@return table<string, string|false>? keymaps
---@return string? err
function M.validate(opts)
  if opts == nil then
    opts = {}
  elseif type(opts) ~= "table" then
    return nil, nil, "options must be a table"
  end

  local executable = opts.executable
  if executable ~= nil and (type(executable) ~= "string" or executable == "") then
    return nil, nil, "executable must be a non-empty string"
  end

  local timeout_ms = opts.timeout_ms == nil and M.DEFAULT_TIMEOUT_MS or opts.timeout_ms
  if
    type(timeout_ms) ~= "number"
    or timeout_ms ~= math.floor(timeout_ms)
    or timeout_ms < 1
    or timeout_ms > M.MAX_TIMEOUT_MS
  then
    return nil, nil, ("timeout_ms must be an integer from 1 to %d"):format(M.MAX_TIMEOUT_MS)
  end

  local keymaps = nil
  if opts.keymaps == true then
    keymaps = M.DEFAULT_KEYMAPS
  elseif type(opts.keymaps) == "table" then
    for dir, lhs in pairs(opts.keymaps) do
      if M.WINCMD[dir] == nil then
        return nil, nil, "unknown keymaps direction " .. vim.inspect(dir)
      end
      if lhs ~= false and (type(lhs) ~= "string" or lhs == "") then
        return nil, nil, "keymaps." .. dir .. " must be a non-empty string or false"
      end
    end
    keymaps = opts.keymaps
  elseif opts.keymaps ~= nil and opts.keymaps ~= false then
    return nil, nil, "keymaps must be a boolean or a table"
  end

  return { executable = executable, timeout_ms = timeout_ms }, keymaps, nil
end

return M
