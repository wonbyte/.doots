-- setup() prepends Mason's bin dir to PATH and sets $MASON, so servers in
-- plugins/lsp.lua can use plain executable names ("gopls", ...).
require("mason").setup()

-- Mason packages to keep installed. mason.nvim has no ensure_installed
-- option of its own, so this uses its registry API directly: refresh the
-- registry (async), then install anything missing. Installs run in the
-- background; a server whose package is still installing simply won't
-- attach until the next time its filetype is opened.
--
-- Mason package names differ from vim.lsp.config server names, so each line
-- notes the server in plugins/lsp.lua it backs. tsgo is deliberately absent:
-- its cmd resolves TypeScript 7+ from each project's own node_modules.
--
-- Formatters live here too: conform.lua calls them by name, and if one is
-- missing conform has nothing to run (it shows one warning for the
-- filetype), and the whitespace-trim fallback in aucommands.lua takes
-- over. rustfmt is the exception -- it comes from rustup so it always
-- matches the toolchain.
-- prettier is not here either: it is installed per project with npm, and
-- conform runs the copy in the project's node_modules.
local ensure_installed = {
  -- Language servers
  "gopls", -- gopls
  "json-lsp", -- jsonls (vscode-json-language-server)
  "lua-language-server", -- lua_ls
  "ols", -- ols (Odin; the package also has odinfmt)
  "rust-analyzer", -- rust_analyzer

  -- Formatters (see conform.lua)
  "goimports", -- go
  "stylua", -- lua
}

local pkg_root = vim.fs.joinpath(vim.fn.stdpath("data"), "mason", "packages")
local missing = vim.tbl_filter(function(name)
  return vim.uv.fs_stat(vim.fs.joinpath(pkg_root, name)) == nil
end, ensure_installed)

if #missing > 0 then
  local registry = require("mason-registry")
  registry.refresh(function(success)
    if not success then
      vim.schedule(function()
        vim.notify(
          "mason: registry refresh failed; skipping install",
          vim.log.levels.WARN
        )
      end)
      return
    end
    for _, name in ipairs(missing) do
      local ok, pkg = pcall(registry.get_package, name)
      if not ok then
        vim.schedule(function()
          vim.notify("mason: unknown package " .. name, vim.log.levels.WARN)
        end)
      elseif not pkg:is_installed() and not pkg:is_installing() then
        vim.schedule(function()
          vim.notify("mason: installing " .. name, vim.log.levels.INFO)
        end)
        pkg:install({}, function(installed)
          if not installed then
            vim.schedule(function()
              vim.notify(
                "mason: cannot install " .. name .. ". See :MasonLog",
                vim.log.levels.ERROR
              )
            end)
          end
        end)
      end
    end
  end)
end
