-- treesitter.lua
--
-- nvim-treesitter (main branch) is a parser and query manager. Highlighting,
-- indentation, and folding are built into Neovim itself; this file only
-- installs parsers and turns those features on per buffer.
--
-- install() copies both the parser and its query files into install_dir,
-- which defaults to stdpath("data") .. "/site". That directory is already on
-- runtimepath, so Neovim finds queries/<lang>/*.scm there with no extra rtp
-- manipulation.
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
-- language, so it is wrapped in pcall. indentexpr is only set when Tree-sitter
-- actually started, leaving the filetype's default indent in place otherwise.
--
-- It is also only set when the language has an "indents" query. Some
-- parsers ship none (dockerfile, vim, ...); for those the Tree-sitter
-- indentexpr gives no indent at all, so keep the filetype's own indent
-- (for example Neovim's indent/vim.vim).
--
-- Folds are window options, so they are set in each window that shows the
-- buffer, now and when the buffer enters a window later. foldlevel 99: all
-- folds are open until you close one (zc, zM).
local function set_folds(win)
  vim.wo[win][0].foldmethod = "expr"
  vim.wo[win][0].foldexpr = "v:lua.vim.treesitter.foldexpr()"
  vim.wo[win][0].foldlevel = 99
end

vim.api.nvim_create_autocmd("FileType", {
  group = vim.api.nvim_create_augroup("TreesitterStart", { clear = true }),
  callback = function(args)
    if not pcall(vim.treesitter.start, args.buf) then
      return
    end
    local lang = vim.treesitter.language.get_lang(vim.bo[args.buf].filetype)
    if lang and vim.treesitter.query.get(lang, "indents") then
      vim.bo[args.buf].indentexpr =
        "v:lua.require'nvim-treesitter'.indentexpr()"
    end
    if lang and vim.treesitter.query.get(lang, "folds") then
      vim.b[args.buf].ts_folds = true
      for _, win in ipairs(vim.fn.win_findbuf(args.buf)) do
        set_folds(win)
      end
    end
  end,
})

vim.api.nvim_create_autocmd("BufWinEnter", {
  group = vim.api.nvim_create_augroup("TreesitterFolds", { clear = true }),
  callback = function(args)
    if vim.b[args.buf].ts_folds then
      set_folds(vim.api.nvim_get_current_win())
    end
  end,
})

-- 2) Install missing parsers.
--
-- Check against get_installed("parsers") first so normal startups skip
-- install(), which would otherwise reload the full parser registry and
-- re-fire TSUpdate. "parsers" only: a language that has queries but no
-- compiled parser is not installed.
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
  -- Used by :InspectTree / :EditQuery and the queries in after/queries/.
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
  ts.install(missing)
end
