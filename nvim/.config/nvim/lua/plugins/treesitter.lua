-- treesitter.lua
--
-- nvim-treesitter (main branch) is a parser and query manager. Highlighting,
-- indentation, and folding are built into Neovim itself; this file only
-- installs parsers and turns those features on per buffer.
--
-- install() puts the parser, and a link to its query files in the plugin,
-- into install_dir, which defaults to stdpath("data") .. "/site". That
-- directory is already on runtimepath, so Neovim finds queries/<lang>/*.scm
-- there with no extra rtp manipulation.
--
-- Re-syncing parsers when the plugin itself updates is handled by the
-- PackChanged hook in init.lua, not here.

local ts = require("nvim-treesitter")

-- Register custom parsers not bundled in nvim-treesitter's registry.
local function register_custom_parsers()
  require("nvim-treesitter.parsers").blood = {
    -- No "queries" entry: the queries in that repository are made for Zed
    -- (their indent captures give no indent in Neovim). The Neovim queries
    -- are in queries/blood/ in this config.
    install_info = {
      url = "https://github.com/anomalyco/tree-sitter-blood",
    },
  }
end

register_custom_parsers()

vim.api.nvim_create_autocmd("User", {
  group = vim.api.nvim_create_augroup(
    "TreesitterCustomParsers",
    { clear = true }
  ),
  pattern = "TSUpdate",
  callback = register_custom_parsers,
})

-- 1) Enable highlighting, indentation, and folding per buffer.
--
-- vim.treesitter.start() errors if no parser exists for the buffer's
-- language, so it is wrapped in pcall.
--
-- Indent: Neovim's own indent script for the language is used when there is
-- one (Go, Rust, TypeScript, shell, YAML, ...). While you type, the code is
-- not complete, and the Tree-sitter indent is then often wrong: the body of
-- a Go "case", of a fish "if", or the next key in YAML. The Tree-sitter
-- indent is only for a language that has an "indents" query and no script
-- (proto, toml, ...).
--
-- Folds are window options, so they are set in each window that shows the
-- buffer, now and when the buffer enters a window later. foldlevel 99: all
-- folds are open until you close one (zc, zM).
--
-- They are set one time for each buffer in each window: 'foldexpr' is then
-- the Tree-sitter one. After that the window keeps its own fold state, so
-- the folds you closed stay closed when you go to a different buffer and
-- come back, and in a new window from :split or :tab split. (A reload with
-- :e keeps 'foldlevel', so zM stays, but Neovim opens a fold that was
-- closed with zc.) A 'foldmethod' that you or a modeline set also stays.
--
-- A diff window is left alone: it uses foldmethod=diff to hide the text
-- that did not change. It is marked with w:ts_folds_pending, and the folds
-- are set after diff mode goes off.
--
-- A buffer with more lines than this gets no folds. Neovim computes the
-- folds of the whole buffer when the file opens, and that blocks the
-- editor (0.4 seconds at 40 000 lines, 2.7 seconds at 400 000 lines).
local max_fold_lines = 10000
local ts_foldexpr = "v:lua.vim.treesitter.foldexpr()"

-- force: set the folds also when 'foldexpr' is the Tree-sitter one already.
-- That is needed when the buffer loads: Neovim's own ftplugin for Lua sets
-- 'foldexpr', but not 'foldmethod'.
local function set_folds(win, force)
  if vim.wo[win].diff then
    vim.w[win].ts_folds_pending = true
    return
  end
  vim.w[win].ts_folds_pending = nil
  -- "manual" is Neovim's default: nobody chose a different method.
  if vim.wo[win].foldmethod ~= "manual" then
    return
  end
  if vim.wo[win].foldexpr == ts_foldexpr and not force then
    return
  end
  vim.wo[win][0].foldmethod = "expr"
  vim.wo[win][0].foldexpr = ts_foldexpr
  vim.wo[win][0].foldlevel = 99
end

-- The opposite, for a buffer that has no Tree-sitter folds (any more): it is
-- above the line limit, or it has a different filetype now.
local function clear_folds(win)
  vim.w[win].ts_folds_pending = nil
  if
    vim.wo[win].foldmethod == "expr" and vim.wo[win].foldexpr == ts_foldexpr
  then
    vim.wo[win][0].foldmethod = "manual"
    vim.wo[win][0].foldexpr = "0"
  end
end

vim.api.nvim_create_autocmd("FileType", {
  group = vim.api.nvim_create_augroup("TreesitterStart", { clear = true }),
  callback = function(args)
    if not pcall(vim.treesitter.start, args.buf) then
      vim.b[args.buf].ts_folds = nil
      for _, win in ipairs(vim.fn.win_findbuf(args.buf)) do
        clear_folds(win)
      end
      return
    end
    local lang = vim.treesitter.language.get_lang(vim.bo[args.buf].filetype)
    if
      vim.bo[args.buf].indentexpr == ""
      and lang
      and vim.treesitter.query.get(lang, "indents")
    then
      vim.bo[args.buf].indentexpr =
        "v:lua.require'nvim-treesitter'.indentexpr()"
      -- "e" in 'indentkeys' indents the line again when you type "else".
      -- These languages have no "else", and the Tree-sitter indent is slow
      -- in a large file, so that letter would only lag.
      vim.opt_local.indentkeys:remove("e")
    end
    local folds = lang
      and vim.treesitter.query.get(lang, "folds")
      and vim.api.nvim_buf_line_count(args.buf) <= max_fold_lines
    if folds then
      vim.b[args.buf].ts_folds = true
      for _, win in ipairs(vim.fn.win_findbuf(args.buf)) do
        set_folds(win, true)
      end
    else
      vim.b[args.buf].ts_folds = nil
      for _, win in ipairs(vim.fn.win_findbuf(args.buf)) do
        clear_folds(win)
      end
    end
  end,
})

vim.api.nvim_create_autocmd("BufWinEnter", {
  group = vim.api.nvim_create_augroup("TreesitterFolds", { clear = true }),
  callback = function(args)
    local win = vim.api.nvim_get_current_win()
    if vim.b[args.buf].ts_folds then
      set_folds(win)
    else
      clear_folds(win)
    end
  end,
})

-- Diff mode goes off (:diffoff, :diffoff!, or :setlocal nodiff). A window
-- that was in diff mode when its buffer loaded has no folds yet. OptionSet
-- for 'diff' fires on all of them; scheduled because :diffoff restores its
-- saved fold options right after resetting 'diff'.
vim.api.nvim_create_autocmd("OptionSet", {
  group = vim.api.nvim_create_augroup("TreesitterFoldsDiff", { clear = true }),
  pattern = "diff",
  callback = function()
    vim.schedule(function()
      for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
        if vim.api.nvim_win_is_valid(win) then
          local buf = vim.api.nvim_win_get_buf(win)
          if vim.w[win].ts_folds_pending and vim.b[buf].ts_folds then
            set_folds(win, true)
          end
        end
      end
    end)
  end,
})

-- 2) Install missing parsers.
--
-- Check against get_installed("parsers") first so normal startups skip
-- install(), which would otherwise reload the full parser registry and
-- re-fire TSUpdate. "parsers" only: a language that has queries but no
-- compiled parser is not installed. force = true for the same reason:
-- install() itself skips a language that has only queries.
local ensure_installed = {
  "bash",
  "blood",
  "css",
  "diff",
  "dockerfile",
  "fish",
  "gitcommit",
  "go",
  "gomod",
  "gosum",
  "gowork",
  "graphql",
  "html",
  "javascript",
  "jsdoc",
  "json",
  "lua",
  "luadoc",
  "markdown",
  -- Inline markdown (code spans, links, emphasis). Without it the markdown
  -- parser only highlights block-level structure.
  "markdown_inline",
  "odin",
  "proto",
  -- Used by :InspectTree / :EditQuery and the queries in queries/blood/.
  "query",
  -- Highlights regex literals embedded in other languages.
  "regex",
  "rust",
  "sql",
  "toml",
  "tsx",
  "typescript",
  "vim",
  "vimdoc",
  "yaml",
}

local installed = ts.get_installed("parsers")
local missing = vim.tbl_filter(function(lang)
  return not vim.list_contains(installed, lang)
end, ensure_installed)

if #missing > 0 then
  ts.install(missing, { force = true })
end
