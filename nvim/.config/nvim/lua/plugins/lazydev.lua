-- Neovim 0.12+ ships its own vim.uv types in $VIMRUNTIME, and lazydev.nvim
-- skips the bundled LuaLS luv/library on 0.12+, so no extra library entry
-- is needed here.
require("lazydev").setup({
  -- cmp integration defaults to true; you use blink, so turn it off.
  -- Functionally a no-op (it pcall-guards on missing nvim-cmp), but it
  -- documents that blink is the intended completion source, not cmp.
  integrations = { cmp = false },
})
