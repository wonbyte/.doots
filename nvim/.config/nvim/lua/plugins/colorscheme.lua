-- gruvbox-material colorscheme. There is NO setup(): the scheme is applied
-- by :colorscheme and configured with vim.g.gruvbox_material_* options,
-- which it reads at load time. So they must be set BEFORE
-- vim.cmd.colorscheme below. See :help gruvbox-material-configuration.
--
-- Options left at their defaults on purpose:
--   background = "medium", foreground = "material"   the standard look
--   spell_foreground = "none"   a misspelled word keeps its own color and
--     only gets an undercurl. 'spell' is on in code buffers (see
--     aucommands.lua), so colored spell text would make comments look like
--     broken syntax highlighting.

-- Floating windows (hover, signature help, diagnostics, completion) get
-- the same background as the editor. The rounded 'winborder' edge (see
-- settings.lua) is then the only thing that separates a float from the
-- buffer. The plugin's docs say to use "blend" only with a non-empty
-- 'winborder', which is the case here.
vim.g.gruvbox_material_float_style = "blend"

-- Extra highlight tweaks use the core mechanism every colorscheme
-- supports: a ColorScheme autocmd that re-applies them after the scheme
-- loads. Registered BEFORE vim.cmd.colorscheme so it fires on this
-- initial load, not just on later re-sourcing.
vim.api.nvim_create_autocmd("ColorScheme", {
  group = vim.api.nvim_create_augroup("ColorschemeOverrides", { clear = true }),
  pattern = "gruvbox-material",
  callback = function()
    -- gruvbox-material styles blink's labels and kind icons, but not its
    -- menu and documentation windows, so blink falls back to its own
    -- defaults for those. Link them to the float groups explicitly so the
    -- completion menu and docs match hover and diagnostics.
    vim.api.nvim_set_hl(0, "BlinkCmpMenu", { link = "NormalFloat" })
    vim.api.nvim_set_hl(0, "BlinkCmpMenuBorder", { link = "FloatBorder" })
    vim.api.nvim_set_hl(0, "BlinkCmpDoc", { link = "NormalFloat" })
    vim.api.nvim_set_hl(0, "BlinkCmpDocBorder", { link = "FloatBorder" })
  end,
})

vim.cmd.colorscheme("gruvbox-material")
