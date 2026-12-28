local telescope = require("telescope")
local builtin = require("telescope.builtin")
local actions = require("telescope.actions")

-- ripgrep flags shared by the default grep pickers and live_multigrep.
local rg_flags = {
  "--color=never",
  "--no-heading",
  "--with-filename",
  "--line-number",
  "--column",
  "--smart-case",
}

local opts = {
  defaults = {
    layout_config = {
      horizontal = {
        preview_width = 0.6,
      },
      vertical = {
        preview_height = 0.5,
      },
      prompt_position = "top",
    },
    vimgrep_arguments = vim.list_extend({ "rg" }, rg_flags),
    sorting_strategy = "ascending",
    prompt_prefix = "  ",
    selection_caret = " ",

    -- These are Lua patterns, not globs: "." matches any character, so it
    -- is escaped as "%." and directory names are anchored with "^" where
    -- they only ever appear at the root of a result path.
    file_ignore_patterns = {
      "^build/",
      "^%.cache/",
      "^dist/",
      "^%.git/",
      "node_modules/",
      "^target/",
    },
    path_display = { "smart" },

    mappings = {
      i = {
        ["<C-j>"] = actions.move_selection_next,
        ["<C-k>"] = actions.move_selection_previous,
        -- <C-q> (send to quickfix + open it) is a telescope default, so
        -- it no longer needs an explicit mapping here.
      },
    },
  },
}

-- Search dotfiles using Telescope and ripgrep
local function search_dotfiles()
  local dotfiles_dir = vim.env.DOTFILES or vim.fn.expand("~/.doots")

  builtin.find_files({
    prompt_title = "< Dotfiles >",
    cwd = dotfiles_dir,
    hidden = true,
    follow = true,
    -- --hidden also lists everything inside .git/ (most of the results in
    -- this repo), so skip .git in ripgrep itself instead of making telescope
    -- filter it out afterwards.
    find_command = { "rg", "--files", "--color", "never", "--glob", "!.git" },
  })
end

-- Multi-field live grep with pattern and glob
local function live_multigrep()
  local finders = require("telescope.finders")
  local pickers = require("telescope.pickers")
  local make_entry = require("telescope.make_entry")
  local sorters = require("telescope.sorters")
  local conf = require("telescope.config").values
  local picker_opts = {}

  local finder = finders.new_async_job({
    command_generator = function(prompt)
      if not prompt or prompt == "" then
        return nil
      end

      -- Split on a DOUBLE space, not one. Single spaces stay part of the
      -- ripgrep pattern, so the input is: <pattern><space><space><glob>.
      -- With only one space, pieces[2] stays nil and no glob is applied.
      local pieces = vim.split(prompt, "  ", { plain = true })
      -- No pattern yet (prompt starts with the separator): run nothing.
      if pieces[1] == "" then
        return nil
      end
      local args = { "rg", "-e", pieces[1] }

      for i = 2, #pieces do
        if pieces[i] ~= "" then
          table.insert(args, "--glob=" .. pieces[i])
        end
      end

      return vim.list_extend(args, rg_flags)
    end,
    cwd = vim.uv.cwd(),
    entry_maker = make_entry.gen_from_vimgrep(picker_opts),
  })

  pickers
    .new(picker_opts, {
      debounce = 100,
      prompt_title = "Multi Grep",
      finder = finder,
      previewer = conf.grep_previewer(picker_opts),
      -- Intentionally empty: ripgrep already did the matching, so telescope
      -- should display results as-is without re-sorting them. This one does
      -- NOT use fzf-native, and that is correct.
      sorter = sorters.empty(),
    })
    :find()
end

telescope.setup(opts)

-- fzf-native is optional (it needs a compiled lib), so a missing build
-- must not crash startup.
pcall(telescope.load_extension, "fzf")

-- ============================================================================
-- Key mappings
-- ============================================================================
local keymap = vim.keymap.set

-- File finding -- <leader>f prefix
keymap("n", "<leader>ff", builtin.find_files, { desc = "Find files" })
keymap("n", "<leader>fg", live_multigrep, { desc = "Live multi-grep" })
keymap("n", "<leader>fh", builtin.help_tags, { desc = "Help tags" })
keymap("n", "<leader>fd", search_dotfiles, { desc = "Search dotfiles" })
keymap("n", "<leader>fr", builtin.resume, { desc = "Resume last picker" })
keymap(
  "n",
  "<leader>fs",
  builtin.lsp_document_symbols,
  { desc = "LSP document symbols" }
)
keymap("n", "<leader>fx", builtin.diagnostics, { desc = "Diagnostics" })

-- Buffer operations -- <leader>b prefix
keymap("n", "<leader>bb", builtin.buffers, { desc = "List buffers" })
keymap(
  "n",
  "<leader>bs",
  builtin.current_buffer_fuzzy_find,
  { desc = "Buffer search" }
)

-- Git -- <leader>g prefix
keymap("n", "<leader>gb", builtin.git_branches, { desc = "Git branches" })
keymap("n", "<leader>gc", builtin.git_commits, { desc = "Git commits" })
keymap("n", "<leader>gs", function()
  -- Show each changed file, also one in build/ or dist/.
  builtin.git_status({ file_ignore_patterns = {} })
end, { desc = "Git status" })

-- Search -- <leader>s prefix (grep_string is a search operation, not git)
keymap(
  "n",
  "<leader>sw",
  builtin.grep_string,
  { desc = "Search word under cursor" }
)
