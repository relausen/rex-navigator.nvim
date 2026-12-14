-- :checkhealth rex_navigator
local M = {}

function M.check()
  local health = vim.health
  health.start("rex_navigator")
  if vim.fn.has("nvim-0.10") ~= 1 then
    health.error("Neovim 0.10 or newer is required.")
    return
  end
  local version = vim.version()
  health.ok(("Neovim %d.%d.%d is supported."):format(version.major, version.minor, version.patch))

  local backend = require("rex_navigator.backend")
  local context, reason = backend.context()
  if context == nil then
    health.info("Rex handoff is inactive: " .. reason .. ".")
    return
  end
  health.ok("Neovim runs in a Rex terminal.")

  local options = require("rex_navigator").config()
  local command, err = backend.executable(options)
  if command == nil then
    health.error(err, { "Start Neovim in a Rex terminal, or pass the executable option to setup()." })
    return
  end
  health.ok("rex executable: " .. command)

  local focused, probe_err = backend.probe(options)
  if focused == nil then
    health.error(probe_err, {
      "Check that the Rex server runs and supports rex do, session.view and session.focus_direction.",
    })
  elseif focused then
    health.ok("The Rex server answers, and this pane has focus.")
  else
    health.warn("This pane does not have Rex focus, so Rex ignores handoffs from it.")
  end
end

return M
