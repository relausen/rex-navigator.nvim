# rex-navigator.nvim

Move seamlessly between Neovim windows and Rex terminal panes with the same keys.

A navigation key first moves to the adjacent Neovim window. At the edge of the Neovim layout, it hands off focus to the neighbouring Rex pane without wrapping at the outer edge of the tab.

Inspired by Chris Toomey's [vim-tmux-navigator](https://github.com/christoomey/vim-tmux-navigator).

## Requirements

- Neovim 0.10 or newer
- A Rex terminal (`REX_BLOCK` set by Rex)
- The `rex` executable belonging to the Rex server (`$REX_BIN_DIR/rex`, or configured via `executable`)
- A Rex server supporting `rex do`, `session.view`, and `session.focus_direction`

## Installation

Install with [lazy.nvim](https://github.com/folke/lazy.nvim):

```lua
{ "relausen/rex-navigator.nvim" }
```

## Configuration

Navigation keys must be configured in both Rex and Neovim. The examples below use `Ctrl+h/j/k/l`, but these keys are not fixed; any key combination (such as `Alt+h/j/k/l`) works as long as Rex and Neovim use the same bindings.

### Rex

Rex receives the navigation keys first (for example `Ctrl+h/j/k/l`). Configure `~/.config/rex/init.lua` so Rex forwards the key to the terminal when Neovim is the foreground program, and moves Rex focus otherwise:

```lua
-- Forward navigation keys to a foreground editor; otherwise move Rex focus.
local editors = { nvim = true, vim = true, vi = true }
local keys = { left = "ctrl+h", down = "ctrl+j", up = "ctrl+k", right = "ctrl+l" }

local function terminal(ctx, method, args)
  return rex.call("com.superlogical.terminal." .. method, {
    session_id = ctx.session_id,
    block_id = ctx.block_id,
    args = args,
  })
end

rex.action({
  name = "editor_focus",
  title = "Focus Pane (Editor-aware)",
  args = { direction = "string" },
  run = function(ctx, args)
    local processes = terminal(ctx, "process", {})
    local foreground = processes and processes.foreground
    if foreground and editors[foreground.name] then
      terminal(ctx, "input", { parts = { { key = keys[args.direction] } } })
    else
      rex.client.queue("pane.focus", {
        direction = args.direction,
        wrap = false,
      })
    end
  end,
})

for direction, key in pairs(keys) do
  rex.bind(key, "editor_focus", { direction = direction })
end
```

### Neovim

#### lazy.nvim (lazy-loaded on keys)

```lua
return {
  "relausen/rex-navigator.nvim",
  cond = function()
    return vim.env.REX_BLOCK ~= nil
      and vim.env.REX_BLOCK ~= ""
      and (vim.env.TMUX == nil or vim.env.TMUX == "")
  end,
  cmd = "RexNavigate",
  keys = {
    {
      "<C-h>",
      function()
        require("rex_navigator").navigate("left")
      end,
      desc = "Go to Left Window (Neovim/Rex)",
    },
    {
      "<C-j>",
      function()
        require("rex_navigator").navigate("down")
      end,
      desc = "Go to Lower Window (Neovim/Rex)",
    },
    {
      "<C-k>",
      function()
        require("rex_navigator").navigate("up")
      end,
      desc = "Go to Upper Window (Neovim/Rex)",
    },
    {
      "<C-l>",
      function()
        require("rex_navigator").navigate("right")
      end,
      desc = "Go to Right Window (Neovim/Rex)",
    },
  },
  opts = {},
}
```

#### Plugin-managed keymaps via `setup()`

```lua
require("rex_navigator").setup({
  timeout_ms = 1000,
  keymaps = true, -- maps <C-h>, <C-j>, <C-k>, <C-l> in Rex (outside tmux)
})
```

Or map specific directions:

```lua
require("rex_navigator").setup({
  keymaps = {
    left = "<M-h>",
    down = "<M-j>",
    up = "<M-k>",
    right = "<M-l>",
  },
})
```

#### Manual keymaps

`:RexNavigate` and `<Plug>` mappings are always available without calling `setup()`:

```lua
vim.keymap.set("n", "<C-h>", function() require("rex_navigator").navigate("left") end)
vim.keymap.set("n", "<C-j>", function() require("rex_navigator").navigate("down") end)
vim.keymap.set("n", "<C-k>", function() require("rex_navigator").navigate("up") end)
vim.keymap.set("n", "<C-l>", function() require("rex_navigator").navigate("right") end)
```

#### Options

| Option | Default | Description |
| --- | --- | --- |
| `executable` | `$REX_BIN_DIR/rex` | Absolute path to the `rex` executable. |
| `timeout_ms` | `1000` | Time limit of one handoff in milliseconds (`1` to `60000`). |
| `keymaps` | `false` | `false` for none, `true` for default `<C-h/j/k/l>`, or a table per direction. |

#### Local development with lazy.nvim

Configure `dev.path` in your `lazy.nvim` setup (for example `dev = { path = "~/development/neovim-plugins/" }`) and set `dev = true` in the plugin spec.

## Usage

Commands:

- `:RexNavigate left`
- `:RexNavigate down`
- `:RexNavigate up`
- `:RexNavigate right`

Help documentation:

- `:help rex-navigator`

## Health Check

Run `:checkhealth rex_navigator` to verify the Neovim version, Rex environment, `rex` executable, Rex server connection, and pane focus.

## Tests

The test suite runs in an isolated headless Neovim instance with synthetic Rex values and stubbed processes (no Rex server is contacted):

```sh
nvim --headless -u NONE -i NONE -n --noplugin \
  -l /absolute/path/to/rex-navigator.nvim/tests/rex_navigator/run.lua
```

After editing `doc/rex-navigator.txt`, regenerate `doc/tags` with `:helptags doc`.

## License

MIT. See [LICENSE](LICENSE).
