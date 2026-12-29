local keymap = vim.keymap.set

-- ============================================================================
-- SEARCH & NAVIGATION
-- ============================================================================

-- Clear search highlighting on Escape.
keymap("n", "<Esc>", "<cmd>noh<CR>", { desc = "Clear search highlight" })

-- Toggle display of hidden characters
keymap(
  "n",
  "<leader>,",
  "<cmd>set invlist<CR>",
  { desc = "Toggle hidden characters" }
)

-- Open file explorer
keymap("n", "<leader>o", "<cmd>Ex<CR>", { desc = "Open file explorer" })

-- Keep default / and ? behavior; provide very-magic alternatives
keymap("n", "<leader>/", "/\\v", { desc = "Search forward (very magic)" })
keymap("n", "<leader>?", "?\\v", { desc = "Search backward (very magic)" })
keymap("n", "<leader>sr", [[:%s/\v]], { desc = "Substitute (very magic)" })

-- ============================================================================
-- EDITING
-- ============================================================================

-- Keep selection while indenting. "x", not "v": "v" is also Select mode,
-- where a snippet placeholder is selected and "<" must type a "<".
keymap("x", "<", "<gv", { desc = "Indent left and reselect" })
keymap("x", ">", ">gv", { desc = "Indent right and reselect" })

-- ============================================================================
-- DIFF
-- ============================================================================

-- Toggle whitespace-insensitive diffing per session. Diffs show
-- whitespace changes by default; this opts INTO ignoring them when a
-- noisy reindent-heavy diff calls for it.
keymap("n", "<leader>dw", function()
  -- The option is read as a plain string and changed with :set. The
  -- vim.opt interface is not used here: its get() gives a list in Neovim
  -- 0.12 and a map in 0.13, and its remove() left "iwhite" in place in
  -- 0.13.
  if vim.list_contains(vim.split(vim.o.diffopt, ","), "iwhite") then
    vim.cmd("set diffopt-=iwhite")
    vim.notify("Diff: showing whitespace changes", vim.log.levels.INFO)
  else
    vim.cmd("set diffopt+=iwhite")
    vim.notify("Diff: ignoring whitespace changes", vim.log.levels.INFO)
  end
end, { desc = "Toggle whitespace in diffs" })

-- ============================================================================
-- SPECIAL KEYS
-- ============================================================================

-- Disable F1
keymap({ "n", "i" }, "<F1>", "<Nop>", { desc = "Disable F1" })

-- ============================================================================
-- DEVELOPER TOOLS
-- ============================================================================

-- Source current file.
keymap("n", "<leader>so", "<cmd>source %<CR>", { desc = "Source current file" })

-- Test Files. Plenary draws its own border around the result window, so
-- 'winborder' (settings.lua) is off while that window opens.
keymap("n", "<leader>t", function()
  local border = vim.o.winborder
  vim.o.winborder = ""
  local ok, err = pcall(vim.cmd.PlenaryBustedFile, "%")
  vim.o.winborder = border
  if not ok then
    vim.notify(tostring(err), vim.log.levels.ERROR)
  end
end, { desc = "Run Plenary tests" })

-- Line diagnostics float.
keymap(
  "n",
  "<leader>e",
  vim.diagnostic.open_float,
  { desc = "Line diagnostics" }
)

-- Toggle diagnostics quickfix list.
-- Global rather than buffer-local (like <leader>e) because it must also
-- work from inside the quickfix window, which never has an LSP attached.
keymap("n", "<leader>q", function()
  -- getwininfo() lists every window; quickfix windows report quickfix == 1.
  -- Location list windows also set quickfix == 1, so loclist == 0 filters
  -- them out and we only ever close a real quickfix window.
  local tab = vim.fn.tabpagenr()
  for _, win in ipairs(vim.fn.getwininfo()) do
    if win.tabnr == tab and win.quickfix == 1 and win.loclist == 0 then
      vim.cmd.cclose()
      return
    end
  end
  -- Not open: refill from current diagnostics (so it is never stale) and
  -- open it. setqflist() does both in one call.
  vim.diagnostic.setqflist()
end, { desc = "Toggle diagnostics quickfix" })

-- Toggle Inlay Hints
keymap("n", "<leader>h", function()
  local enabled = vim.lsp.inlay_hint.is_enabled({ bufnr = 0 })
  vim.lsp.inlay_hint.enable(not enabled, { bufnr = 0 })
  vim.notify(
    "Inlay hints " .. (enabled and "disabled" or "enabled"),
    vim.log.levels.INFO
  )
end, { desc = "Toggle inlay hints" })

-- Toggle Autocomplete
keymap("n", "<leader>ac", function()
  vim.b.completion = not vim.b.completion
  vim.notify(
    "Autocomplete " .. (vim.b.completion and "enabled" or "disabled"),
    vim.log.levels.INFO
  )
end, { desc = "Toggle autocomplete" })
