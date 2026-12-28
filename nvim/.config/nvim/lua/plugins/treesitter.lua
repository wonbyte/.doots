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
--
-- They are set one time for each buffer in each window (w:ts_folds holds
-- the buffers that are done). After that the window keeps its own fold
-- state, so the folds you closed stay closed when you go to a different
-- buffer and come back. A new window from :split gets a copy of
-- w:ts_folds, the same as it gets a copy of the fold options. (A reload
-- with :e keeps 'foldlevel', so zM stays, but Neovim opens a fold that
-- was closed with zc.)
--
-- A diff window is left alone: it uses foldmethod=diff to hide the text
-- that did not change. The folds are set after diff mode goes off.
--
-- A buffer with more lines than this gets no folds. Neovim computes the
-- folds of the whole buffer when the file opens, and that blocks the
-- editor (0.4 seconds at 40 000 lines, 2.7 seconds at 400 000 lines).
local max_fold_lines = 10000
local ts_foldexpr = "v:lua.vim.treesitter.foldexpr()"

local function set_folds(win, buf)
  if vim.wo[win].diff then
    return
  end
  local done = vim.w[win].ts_folds or {}
  local key = tostring(buf)
  if done[key] then
    return
  end
  done[key] = true
  vim.w[win].ts_folds = done
  vim.wo[win][0].foldmethod = "expr"
  vim.wo[win][0].foldexpr = ts_foldexpr
  vim.wo[win][0].foldlevel = 99
end

-- The opposite, for a buffer that is now above the line limit (a file
-- that became larger on disk and was loaded again).
local function clear_folds(win, buf)
  local done = vim.w[win].ts_folds or {}
  done[tostring(buf)] = nil
  vim.w[win].ts_folds = done
  if vim.wo[win].foldexpr == ts_foldexpr and not vim.wo[win].diff then
    vim.wo[win][0].foldmethod = "manual"
  end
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
    local folds = lang
      and vim.treesitter.query.get(lang, "folds")
      and vim.api.nvim_buf_line_count(args.buf) <= max_fold_lines
    if folds then
      vim.b[args.buf].ts_folds = true
      for _, win in ipairs(vim.fn.win_findbuf(args.buf)) do
        set_folds(win, args.buf)
      end
    elseif vim.b[args.buf].ts_folds then
      vim.b[args.buf].ts_folds = nil
      for _, win in ipairs(vim.fn.win_findbuf(args.buf)) do
        clear_folds(win, args.buf)
      end
    end
  end,
})

vim.api.nvim_create_autocmd("BufWinEnter", {
  group = vim.api.nvim_create_augroup("TreesitterFolds", { clear = true }),
  callback = function(args)
    if vim.b[args.buf].ts_folds then
      set_folds(vim.api.nvim_get_current_win(), args.buf)
    end
  end,
})

local folds_group =
  vim.api.nvim_create_augroup("TreesitterFoldWindows", { clear = true })

-- :split copies the fold options and the fold state to the new window.
-- Copy w:ts_folds too, so the folds there are not set a second time.
vim.api.nvim_create_autocmd("WinNew", {
  group = folds_group,
  callback = function()
    local prev = vim.fn.win_getid(vim.fn.winnr("#"))
    if prev ~= 0 and prev ~= vim.api.nvim_get_current_win() then
      vim.w.ts_folds = vim.w[prev].ts_folds
    end
  end,
})

-- Diff mode goes off (:diffoff). A window that was in diff mode when its
-- buffer loaded has no folds yet. Neovim has no event for "diff mode is
-- off", so look at the windows of the tab page when the diff changes
-- (DiffUpdated, which :diffoff! sends) and when the cursor enters a
-- window. Scheduled: :diffoff puts the old fold options back after it
-- resets 'diff'. set_folds does nothing for a window that is done.
vim.api.nvim_create_autocmd({ "DiffUpdated", "WinEnter" }, {
  group = folds_group,
  callback = function()
    vim.schedule(function()
      for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
        local buf = vim.api.nvim_win_get_buf(win)
        if vim.b[buf].ts_folds then
          set_folds(win, buf)
        end
      end
    end)
  end,
})
