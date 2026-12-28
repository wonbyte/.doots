require("conform").setup({
  formatters_by_ft = {
    css = { "prettier" },
    -- goimports fixes imports AND formats in gofmt style, so a separate
    -- gofmt pass is redundant.
    go = { "goimports" },
    graphql = { "prettier" },
    html = { "prettier" },
    javascript = { "prettier" },
    javascriptreact = { "prettier" },
    json = { "prettier" },
    jsonc = { "prettier" },
    lua = { "stylua" },
    rust = { "rustfmt" },
    typescript = { "prettier" },
    typescriptreact = { "prettier" },
  },
  default_format_opts = {
    lsp_format = "fallback",
  },
  -- format_after_save instead of format_on_save: :w returns immediately and
  -- the formatter runs asynchronously afterwards. Chosen because Prettier and
  -- rustfmt under WSL2's filesystem overhead made the old synchronous hook
  -- block every save for up to its 1500ms timeout.
  --
  -- What actually happens (from conform's source, not guessed): on
  -- BufWritePost conform formats the buffer async, then re-saves it itself
  -- via vim.cmd.update(), guarded by b:conform_applying_formatting so the
  -- hook doesn't recurse. Net effect: disk ends up formatted, after a short
  -- window where the just-written file is unformatted. One exception: when
  -- you change the text while the formatter runs, conform drops the result,
  -- and the next save formats the file. If some external watcher (a test
  -- runner on save) reacts to that intermediate write, switch back to
  -- format_on_save -- that is the one real downside of this mode.
  --
  -- Returning a table turns the mode on for this save; the options come
  -- from default_format_opts above. timeout_ms does not limit the formatter
  -- here (it is async). It is the time that Neovim waits for the formatter
  -- when you quit (:wq). conform's default is 1 second, and a slower
  -- formatter would leave the file unformatted.
  --
  -- Returning nothing skips the format. That is done when the save did not
  -- go to the buffer's own file, for example `:w other.go`, or a buffer
  -- whose own path does not exist. conform's re-save writes the buffer to
  -- its OWN name, so in that case it would write a file you did not ask
  -- for, or fail with "E212: Can't open file for writing" and a long
  -- traceback. <afile> is the file that was just written; this function
  -- runs inside the BufWritePost autocmd, so it is set. Real paths are
  -- compared so that a symlink in one of the two names does not matter.
  --
  -- A binary file (nvim -b) is never formatted.
  format_after_save = function(bufnr)
    if vim.bo[bufnr].binary then
      return nil
    end
    local own = vim.api.nvim_buf_get_name(bufnr)
    local written = vim.fn.fnamemodify(vim.fn.expand("<afile>"), ":p")
    local real = vim.uv.fs_realpath
    if (real(written) or written) ~= (real(own) or own) then
      return nil
    end
    return { timeout_ms = 10000 }
  end,
})

-- Format buffer. <leader>cf sits in the same "code" namespace as <leader>ca
-- (code action) and does not prefix-collide with the telescope <leader>f maps.
vim.keymap.set("n", "<leader>cf", function()
  require("conform").format({ async = true })
end, { desc = "Format buffer" })
