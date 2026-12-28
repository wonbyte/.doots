-- True when the cursor is in a code comment. Comments are plain text, so
-- the completion menu is only noise there.
--
-- Tree-sitter gives the answer, so this needs a parser for the language
-- (with no parser the answer is false). In insert mode the cursor is after
-- the character that was typed last, so the position that is checked is
-- one column to the left.
--
-- The syntax tree is used as it is. A parse here would run on each key
-- press and block the editor in a large file (80 ms for each key at
-- 200 000 lines). The highlighter parses after each change, so the tree
-- is at most one key press old, and Tree-sitter moves the end of a
-- comment along with the text that is typed at its end.
--
-- Node types of comments in the installed parsers: "comment",
-- "line_comment", "block_comment", "doc_comment", "html_comment", ... and
-- "marginalia" (SQL block comment). "keyword_comment" is not a comment:
-- it is the word COMMENT in the SQL statement COMMENT ON.
local function is_comment_node(node)
  local t = node:type()
  return t == "comment"
    or t == "marginalia"
    or (t ~= "keyword_comment" and t:sub(-8) == "_comment")
end

local function in_comment()
  local row, col = unpack(vim.api.nvim_win_get_cursor(0))
  row, col = row - 1, math.max(col - 1, 0)
  -- Look in the language of the file, and in a language that is inside it
  -- (for example JavaScript in HTML).
  for _, ignore_injections in ipairs({ true, false }) do
    local ok, node = pcall(vim.treesitter.get_node, {
      pos = { row, col },
      ignore_injections = ignore_injections,
    })
    while ok and node do
      if is_comment_node(node) then
        return true
      end
      node = node:parent()
    end
  end
  return false
end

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
    return vim.bo.buftype ~= "prompt" and vim.b.completion == true
  end,
  -- Effect: every buffer starts with completion off, since
  -- vim.b.completion is nil until something sets it. <leader>ac in
  -- keymappings.lua flips vim.b.completion true/false per buffer, so the
  -- toggle works correctly on the FIRST press too. The buftype check is a
  -- defensive guard, not load-bearing.
})
