local npairs = require("nvim-autopairs")

npairs.setup({
  -- Prevent conflicts
  disable_filetype = { "TelescopePrompt", "vim" },
  -- Enable treesitter integration for better pair handling
  check_ts = true,
})

-- Enter between two brackets puts the closing one on its own line. In a
-- code comment ("// it is {") that line would be code, so there Enter is
-- only Enter.
local in_comment = require("comment").in_comment
for _, bracket in ipairs({ "{", "[", "(" }) do
  for _, rule in ipairs(npairs.get_rules(bracket)) do
    rule:with_cr(function()
      return not in_comment()
    end)
  end
end
