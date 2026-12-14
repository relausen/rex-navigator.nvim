local backend = require("rex_navigator.backend")
local config = require("rex_navigator.config")

local M = {}

local TITLE = "Rex Navigator"
local UNSUPPORTED = "rex_navigator requires Neovim 0.10 or newer."

local function supported()
  return vim.fn.has("nvim-0.10") == 1
end

local function notify(message)
  vim.notify(message, vim.log.levels.WARN, { title = TITLE })
end

local function notify_once(message, level)
  vim.notify_once(message, level or vim.log.levels.WARN, { title = TITLE })
end

---Return the active configuration (read-only).
---@return { executable?: string, timeout_ms: integer }
function M.config()
  return config.get()
end

---Whether Rex handoffs are active (inside a Rex terminal and outside tmux).
---@return boolean
function M.is_available()
  return backend.context() ~= nil
end

---Move to the Neovim window in a direction, or hand off to the Rex pane there.
---@param direction "left"|"down"|"up"|"right"
---@return boolean moved_or_accepted
function M.navigate(direction)
  local wincmd_key = config.WINCMD[direction]
  if wincmd_key == nil then
    error("rex_navigator.navigate: unknown direction " .. vim.inspect(direction), 2)
  end
  if not supported() then
    notify_once(UNSUPPORTED, vim.log.levels.ERROR)
    return false
  end
  local before = vim.api.nvim_get_current_win()
  if not pcall(vim.cmd.wincmd, wincmd_key) then
    notify("Neovim cannot move to another window here.")
    return false
  end
  if vim.api.nvim_get_current_win() ~= before then
    return true
  end
  local accepted, err = backend.focus(direction, config.get(), function(code)
    notify(("Rex pane navigation failed (exit %d)."):format(code))
  end)
  if err ~= nil then
    notify_once(err)
  end
  return accepted
end

---Configure the plugin. Optional: :RexNavigate and <Plug> mappings work without it.
---@param opts? RexNavigatorOptions
---@return boolean installed Whether keymaps were installed.
function M.setup(opts)
  local validated, keymaps, err = config.validate(opts)
  if validated == nil then
    error("rex_navigator.setup: " .. err, 2)
  end
  if not supported() then
    notify_once(UNSUPPORTED, vim.log.levels.ERROR)
    return false
  end

  config.set(validated)

  if not M.is_available() then
    return false
  end

  local _, executable_err = backend.executable(validated)
  if executable_err ~= nil then
    notify_once(executable_err)
  end

  if keymaps == nil then
    return false
  end

  local installed = false
  for _, dir in ipairs({ "left", "down", "up", "right" }) do
    local lhs = keymaps[dir]
    if lhs then
      vim.keymap.set("n", lhs, function()
        M.navigate(dir)
      end, { silent = true, desc = "Navigate " .. dir .. " (Neovim/Rex)" })
      installed = true
    end
  end
  return installed
end

return M
