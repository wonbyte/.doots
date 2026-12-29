local M = {}

-- in_comment(): true when the cursor is in a code comment. Used by
-- plugins/blink.lua and plugins/autopairs.lua.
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

local function is_closed_block_comment(node, row, col)
  local er, ec = node:end_()
  if er ~= row or ec ~= col then
    return false
  end
  local text = vim.treesitter.get_node_text(node, 0)
  if text:sub(1, 2) == "/*" then
    return #text >= 4 and text:sub(-2) == "*/"
  end
  if text:sub(1, 4) == "<!--" then
    return #text >= 7 and text:sub(-3) == "-->"
  end
  local eq = text:match("^%-%-%[(=*)%[")
  if eq then
    local close = "]" .. eq .. "]"
    return #text >= 2 * #eq + 6 and text:sub(-#close) == close
  end
  return false
end

function M.in_comment()
  local row, col = unpack(vim.api.nvim_win_get_cursor(0))
  row = row - 1
  local check_col = col > 0 and col - 1 or 0
  -- Look in the language of the file, and in a language that is inside it
  -- (for example JavaScript in HTML).
  for _, ignore_injections in ipairs({ true, false }) do
    local ok, node = pcall(vim.treesitter.get_node, {
      pos = { row, check_col },
      ignore_injections = ignore_injections,
    })
    while ok and node do
      if is_comment_node(node) then
        if col == 0 then
          -- At column 0, only count as inside a comment if it started on an
          -- earlier line (a multi-line block comment), not before `//`.
          return (node:start()) < row
        end
        if not is_closed_block_comment(node, row, col) then
          return true
        end
        break
      end
      node = node:parent()
    end
  end
  return false
end

return M
