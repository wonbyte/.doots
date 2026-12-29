-- No menu in a code comment: a comment is plain text, so the menu is only
-- noise there.
local in_comment = require("comment").in_comment

local sources = { "lazydev", "lsp", "path", "snippets", "buffer" }

require("blink.cmp").setup({
  appearance = { nerd_font_variant = "mono" },
  sources = {
    -- No sources in a comment, so there is no menu there. This is not done
    -- in `enabled` below: blink reads `enabled` when insert mode starts to
    -- set its keys, and it does not close an open menu when `enabled`
    -- becomes false.
    default = function()
      return in_comment() and {} or sources
    end,
    providers = {
      lazydev = {
        name = "LazyDev",
        module = "lazydev.integrations.blink",
        score_offset = 100,
      },
    },
  },
  fuzzy = { implementation = "prefer_rust_with_warning" },
  -- Off by default, per buffer.
  --
  -- blink's built-in default for `enabled` is:
  --   vim.bo.buftype ~= "prompt" and vim.b.completion ~= false
  -- That's opt-out: an unset vim.b.completion (nil) counts as ON,
  -- because `nil ~= false` evaluates true.
  --
  -- We want the opposite: opt-in. So instead of checking "not
  -- explicitly false", we check "explicitly true":
  enabled = function()
    return vim.bo.buftype ~= "prompt" and vim.b.completion == true
  end,
  -- Effect: every buffer starts with completion off, since
  -- vim.b.completion is nil until something sets it. <leader>ac in
  -- keymappings.lua flips vim.b.completion true/false per buffer, so the
  -- toggle works correctly on the FIRST press too. The buftype check is a
  -- defensive guard, not load-bearing.
})
