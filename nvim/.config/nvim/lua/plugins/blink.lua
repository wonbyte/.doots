-- True when the cursor is in a code comment. Comments are plain text, so
-- the completion menu is only noise there.
--
-- Tree-sitter gives the answer, so this needs a parser for the language
-- (with no parser the answer is false). In insert mode the cursor is after
-- the character that was typed last, so the position that is checked is
-- one column to the left. The line is parsed first: the syntax tree is
-- not up to date yet right after a key press.
local function in_comment()
  local ok, parser = pcall(vim.treesitter.get_parser, 0, nil, { error = false })
  if not ok or not parser then
    return false
  end
  local row, col = unpack(vim.api.nvim_win_get_cursor(0))
  row, col = row - 1, math.max(col - 1, 0)
  parser:parse({ row, row + 1 })
  -- Look in the language of the file, and in a language that is inside it
  -- (for example JavaScript in HTML).
  for _, ignore_injections in ipairs({ true, false }) do
    local node = vim.treesitter.get_node({
      pos = { row, col },
      ignore_injections = ignore_injections,
    })
    while node do
      -- "comment", "line_comment", "block_comment", "doc_comment", ...
      if node:type():find("comment", 1, true) then
        return true
      end
      node = node:parent()
    end
  end
  return false
end

require("blink.cmp").setup({
  appearance = { nerd_font_variant = "mono" },
  sources = {
    default = { "lazydev", "lsp", "path", "snippets", "buffer" },
    providers = {
      lazydev = {
        name = "LazyDev",
        module = "lazydev.integrations.blink",
        score_offset = 100,
      },
    },
  },
  fuzzy = { implementation = "prefer_rust" },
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
    return vim.bo.buftype ~= "prompt"
      and vim.b.completion == true
      and not in_comment()
  end,
  -- Effect: every buffer starts with completion off, since
  -- vim.b.completion is nil until something sets it. <leader>ac in
  -- keymappings.lua flips vim.b.completion true/false per buffer, so the
  -- toggle works correctly on the FIRST press too. The buftype check is a
  -- defensive guard, not load-bearing.
  --
  -- in_comment(): no menu (and no blink keys) while the cursor is in a
  -- comment, also when completion is on for the buffer.
})
