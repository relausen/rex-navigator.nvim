-- rex_navigator entry point: <Plug> mappings and :RexNavigate command.
if vim.g.loaded_rex_navigator == 1 or vim.fn.has("nvim-0.10") ~= 1 then
  return
end
vim.g.loaded_rex_navigator = 1

local directions = {
  { name = "left", plug = "<Plug>(RexNavigateLeft)" },
  { name = "down", plug = "<Plug>(RexNavigateDown)" },
  { name = "up", plug = "<Plug>(RexNavigateUp)" },
  { name = "right", plug = "<Plug>(RexNavigateRight)" },
}

local valid = { left = true, down = true, up = true, right = true }

for _, direction in ipairs(directions) do
  local name = direction.name
  vim.keymap.set("n", direction.plug, function()
    require("rex_navigator").navigate(name)
  end, { silent = true, desc = "Navigate " .. name .. " (Neovim/Rex)" })
end

vim.api.nvim_create_user_command("RexNavigate", function(command)
  if not valid[command.args] then
    vim.notify("RexNavigate: use left, down, up or right.", vim.log.levels.ERROR, { title = "Rex Navigator" })
    return
  end
  require("rex_navigator").navigate(command.args)
end, {
  nargs = 1,
  desc = "Move to the Neovim window or Rex pane in a direction",
  complete = function(lead)
    return vim.tbl_filter(function(name)
      return vim.startswith(name, lead)
    end, { "left", "down", "up", "right" })
  end,
})
