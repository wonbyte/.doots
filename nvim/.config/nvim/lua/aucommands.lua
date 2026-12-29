local augroup = vim.api.nvim_create_augroup
local autocmd = vim.api.nvim_create_autocmd

-- Remove trailing whitespace on save (preserve cursor/view)
autocmd("BufWritePre", {
  group = augroup("RemoveWhitespace", { clear = true }),
  pattern = "*",
  desc = "Remove trailing whitespace when conform won't format this buffer",
  callback = function(args)
    if not vim.bo[args.buf].modifiable or vim.bo[args.buf].binary then
      return
    end

    -- A file with no newline at its end gets one on save ('fixeol'), but
    -- 'eol' stays off. conform then sees a file without that newline, keeps
    -- the one from the formatter as text, and the save adds a second one.
    if vim.bo[args.buf].fixeol then
      vim.bo[args.buf].eol = true
    end

    -- Ask conform what it would actually do for THIS buffer, right now,
    -- instead of maintaining a hard-coded filetype list that mirrors
    -- formatters_by_ft in conform.lua.
    --
    -- list_formatters_to_run(bufnr) returns two values:
    --   1. the exact formatter list conform would run for this buffer
    --   2. a boolean: whether the LSP formatter would be used as fallback
    -- If either is truthy, a formatter owns this buffer and will normalize
    -- whitespace itself, so the regex trim below is redundant. This also
    -- handles the case where a formatter binary is missing from PATH:
    -- conform reports nothing to run, and the trim takes over as fallback.
    -- (A formatter that runs and fails, on broken syntax for example,
    -- leaves the whitespace until the next save that works.)
    local ok, conform = pcall(require, "conform")
    if ok then
      local formatters, will_use_lsp = conform.list_formatters_to_run(args.buf)
      if #formatters > 0 or will_use_lsp then
        return
      end
    end

    -- Markdown: trailing double-space is a hard line break, so trimming
    -- would silently change rendered output.
    -- Diff: trailing whitespace on a line is part of the patch. Without it
    -- the patch does not apply (a .patch file, or the hunk editor of
    -- `git add -p`). "gitsendemail" is a patch from `git format-patch`,
    -- "dep3patch" is one in debian/patches/.
    -- TSV: a tab at the end of a line is an empty last field.
    local keep = { "markdown", "diff", "gitsendemail", "dep3patch", "tsv" }
    if vim.list_contains(keep, vim.bo[args.buf].filetype) then
      return
    end

    -- The project says no (.editorconfig: trim_trailing_whitespace = false).
    local editorconfig = vim.b[args.buf].editorconfig or {}
    if editorconfig.trim_trailing_whitespace == "false" then
      return
    end

    -- keeppatterns: do not overwrite the last search pattern, so `n` after
    -- a save still repeats what you were actually searching for.
    -- keepjumps: do not add a jumplist entry for the substitution.
    vim.api.nvim_buf_call(args.buf, function()
      local view = vim.fn.winsaveview()
      vim.cmd([[keeppatterns keepjumps %s/\s\+$//e]])
      vim.fn.winrestview(view)
    end)
  end,
})

-- Remove auto comment
autocmd("FileType", {
  group = augroup("NoAutoComment", { clear = true }),
  pattern = "*",
  desc = "Disable auto-commenting on Enter and o/O",
  callback = function()
    -- r: continue comment on Enter in insert mode
    -- o: continue comment on o/O in normal mode
    -- Removing both leaves indentation alone (autoindent is on globally).
    vim.opt_local.formatoptions:remove({ "r", "o" })
  end,
})

-- Web/Config indentation
autocmd("FileType", {
  group = augroup("WebIndent", { clear = true }),
  pattern = {
    "css",
    "html",
    "javascript",
    "javascriptreact",
    "json",
    "jsonc",
    "lua",
    "typescript",
    "typescriptreact",
    "yaml",
  },
  desc = "2-space indentation for web/config filetypes",
  callback = function()
    vim.opt_local.tabstop = 2
    vim.opt_local.shiftwidth = 2
    vim.opt_local.softtabstop = 2
  end,
})

-- Odin code is indented with tabs (odinfmt, which the language server uses
-- to format, writes tabs). Neovim's own Odin filetype plugin does not set
-- this, unlike its Go one.
autocmd("FileType", {
  group = augroup("OdinIndent", { clear = true }),
  pattern = "odin",
  desc = "Tabs for Odin",
  callback = function()
    vim.opt_local.expandtab = false
  end,
})

-- Spell-check comments and strings in code. With Treesitter highlighting
-- active, Neovim only checks @spell captures, so identifiers and keywords
-- are never flagged.
--
-- 'spell' is a window-local option, and :split copies it without copying w:
-- variables. Track explicit local :setlocal spell / nospell overrides per
-- (win, buf) via OptionSet so CodeSpell never clobbers a user's manual
-- setting and always cleans up inherited 'spell' across buffer switches,
-- splits, and filetype changes.
local code_spell_fts = {
  blood = true,
  go = true,
  javascript = true,
  javascriptreact = true,
  lua = true,
  odin = true,
  rust = true,
  typescript = true,
  typescriptreact = true,
}

local syncing_spell = false
local spell_manual = {}

local function sync_code_spell(win, buf)
  if vim.fn.win_gettype(win) == "autocmd" or vim.go.spell then
    return
  end
  local manual = spell_manual[win] and spell_manual[win][buf]
  local want
  if manual ~= nil then
    want = manual
  else
    want = vim.b[buf].code_spell == true
  end
  if vim.wo[win].spell ~= want then
    syncing_spell = true
    local ok, err = pcall(function()
      vim.wo[win][0].spell = want
    end)
    syncing_spell = false
    if not ok then
      error(err)
    end
  end
end

local code_spell = augroup("CodeSpell", { clear = true })
autocmd("FileType", {
  group = code_spell,
  pattern = "*",
  desc = "Enable spell checking for code comments and strings",
  callback = function(args)
    if code_spell_fts[vim.bo[args.buf].filetype] then
      vim.bo[args.buf].spelllang = "en_us"
      vim.b[args.buf].code_spell = true
    else
      vim.b[args.buf].code_spell = nil
    end
    for _, win in ipairs(vim.fn.win_findbuf(args.buf)) do
      sync_code_spell(win, args.buf)
    end
  end,
})
autocmd("BufWinEnter", {
  group = code_spell,
  desc = "Sync code spell checking when a buffer enters a window",
  callback = function(args)
    sync_code_spell(vim.api.nvim_get_current_win(), args.buf)
  end,
})
autocmd("OptionSet", {
  group = code_spell,
  pattern = "spell",
  desc = "Remember manual :setlocal spell overrides per window and buffer",
  callback = function()
    local win = vim.api.nvim_get_current_win()
    if
      syncing_spell
      or vim.v.option_type ~= "local"
      or vim.fn.win_gettype(win) == "autocmd"
    then
      return
    end
    local buf = vim.api.nvim_get_current_buf()
    spell_manual[win] = spell_manual[win] or {}
    spell_manual[win][buf] = vim.wo[win].spell
  end,
})
autocmd("WinClosed", {
  group = code_spell,
  desc = "Clean up manual spell tracking for closed windows",
  callback = function(args)
    spell_manual[tonumber(args.match)] = nil
  end,
})
autocmd("BufWipeout", {
  group = code_spell,
  desc = "Clean up manual spell tracking for wiped buffers",
  callback = function(args)
    for _, bufs in pairs(spell_manual) do
      bufs[args.buf] = nil
    end
  end,
})

-- Briefly highlight yanked text.
autocmd("TextYankPost", {
  group = augroup("YankHighlight", { clear = true }),
  desc = "Highlight yanked text briefly",
  callback = function()
    -- vim.hl.hl_op replaced vim.hl.on_yank in Neovim 0.13; keep 0.12 working.
    local hl_yank = vim.hl.hl_op or vim.hl.on_yank
    hl_yank({ higroup = "IncSearch", timeout = 100 })
  end,
})
