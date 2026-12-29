-- Set blink.cmp capabilities for all LSP servers (deep-merged with each
-- server's own config).
--
-- No positionEncodings override: Neovim 0.12 already advertises
-- { "utf-8", "utf-16", "utf-32" } with utf-8 first (see
-- vim.lsp.protocol.make_client_capabilities).
vim.lsp.config("*", {
  capabilities = vim.tbl_deep_extend(
    "force",
    require("blink.cmp").get_lsp_capabilities(),
    {
      workspace = {
        -- Enable LSP file watching (workspace/didChangeWatchedFiles).
        -- Neovim disables this by default on Linux because its watcher
        -- backends scale poorly on very large directories. With this on,
        -- servers learn about file changes made outside Neovim (git
        -- checkout, codegen, deletes) without a buffer touch or restart.
        --
        -- Backend selection is automatic at startup: if `inotifywait`
        -- (inotify-tools) is on PATH Neovim uses the inotify backend;
        -- otherwise it falls back to libuv-watchdirs, which checkhealth
        -- flags for known performance issues. Keep inotify-tools installed.
        didChangeWatchedFiles = {
          dynamicRegistration = true,
        },
      },
    }
  ),
})

-- SchemaStore catalog, built once on first use (see jsonls below).
-- nil = not built yet; false = plugin missing.
local json_schemas

-- ols: the folder of the Odin compiler, which holds the standard library
-- (base, core, vendor). nil = not looked up yet; false = not found.
local odin_root

-- gopls: the folders of the Go standard library and of downloaded modules.
-- nil = not looked up yet.
local go_libs

-- tsgo: root dir -> the program to start, and the root dirs that already
-- had the "no TypeScript 7+" message (see tsgo below).
local tsgo_bin = {}
local tsgo_warned = {}

-- For a file in one of the library folders (opened with gd, for example):
-- the root dir of the server that is already running for your project.
-- Without this, a second server would start for the library folder. nil =
-- not a library file, or no server is running.
--
-- fs_realpath: resolve symlinks on both the library folder and the buffer
-- path (direct :e through a symlinked path such as ~/.rustup keeps the link
-- in nvim_buf_get_name).
local function running_root(server, fname, libs)
  local real_fname = vim.uv.fs_realpath(fname) or fname
  for _, lib in ipairs(libs) do
    if vim.fs.relpath(vim.uv.fs_realpath(lib) or lib, real_fname) then
      local clients = vim.lsp.get_clients({ name = server })
      return #clients > 0 and clients[#clients].root_dir or nil
    end
  end
end

-- Looks upward from a tsgo buffer for a native TypeScript. Returns the
-- program, or nil and the reason.
local function find_tsgo(bufnr)
  -- Resolve from the file, not from the root: in a monorepo the root can
  -- be the .git dir above the package, so an upward search from the root
  -- would miss the package's own node_modules.
  local start = vim.fs.dirname(vim.api.nvim_buf_get_name(bufnr))

  -- Returns the major version number (7, 5, ...) from a version string
  -- like "7.0.1" or "Version 7.0.1". Returns nil if no number is found.
  local function major(s)
    return tonumber((s or ""):match("(%d+)%."))
  end

  -- Returns the major version of the `typescript` package inside one
  -- node_modules dir, or nil if it is missing or unreadable.
  -- Why: `.bin/tsc` exists for BOTH old TypeScript (5.x, JavaScript) and
  -- TS 7+ (native Go). Only 7+ understands `--lsp`. Old tsc exits with
  -- code 1 and prints its error to stdout, which Neovim reads as LSP
  -- data and drops -- so lsp.log shows nothing. We must check first.
  local function ts_major(nm)
    local ok, lines = pcall(vim.fn.readfile, nm .. "/typescript/package.json")
    if not ok or #lines == 0 then
      return nil
    end
    local ok2, pkg = pcall(vim.json.decode, table.concat(lines, "\n"))
    if not ok2 or type(pkg) ~= "table" then
      return nil
    end
    return major(pkg.version)
  end

  -- Every node_modules going up from the file, nearest first.
  -- limit = math.huge covers monorepos where deps are hoisted higher up.
  -- follow: a node_modules that is a link to a directory counts too.
  local nm_dirs = vim.fs.find("node_modules", {
    upward = true,
    follow = true,
    type = "directory",
    path = start,
    limit = math.huge,
  })

  -- Remember if we skipped an old tsc, so the error message can say why.
  local skipped_old = nil

  local bin
  for _, nm in ipairs(nm_dirs) do
    -- 1. @typescript/native-preview ships `tsgo`. It is always native,
    --    so it wins with no version check.
    local tsgo = nm .. "/.bin/tsgo"
    if vim.uv.fs_stat(tsgo) then
      bin = tsgo
      break
    end

    -- 2. `tsc` only counts when the typescript package is 7 or newer.
    local tsc = nm .. "/.bin/tsc"
    if vim.uv.fs_stat(tsc) then
      local v = ts_major(nm)
      if v and v >= 7 then
        bin = tsc
        break
      end
      skipped_old = skipped_old
        or (tsc .. " (TypeScript " .. (v or "unknown version") .. ")")
    end
  end

  -- No usable local binary: fall back to a global one on PATH.
  if not bin then
    if vim.fn.executable("tsgo") == 1 then
      -- Global tsgo is always native.
      bin = "tsgo"
    elseif vim.fn.executable("tsc") == 1 then
      -- Global tsc may also be old 5.x. Read the version from its
      -- package.json first instead of running `tsc --version`, which would
      -- block the editor while Node starts. A global npm install links
      -- tsc to <node_modules>/typescript/bin/tsc. If that layout isn't
      -- present (standalone binary, Volta, Nix, Homebrew), fall back to
      -- `tsc --version`.
      local real = vim.uv.fs_realpath(vim.fn.exepath("tsc"))
      local v = real
        and ts_major(vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(real))))
      if not v then
        local res = vim
          .system({ "tsc", "--version" }, { text = true, timeout = 2000 })
          :wait()
        if res.code == 0 then
          v = major(res.stdout)
        end
      end
      if v and v >= 7 then
        bin = "tsc"
      else
        skipped_old = skipped_old
          or ("global tsc (TypeScript " .. (v or "unknown version") .. ")")
      end
    end
  end

  if bin then
    return bin
  end
  local msg = "tsgo: no TypeScript 7+ found upward from " .. start
  if skipped_old then
    msg = msg .. "; skipped old " .. skipped_old
  end
  return nil, msg .. ". Fix: npm install -D typescript@latest"
end

local servers = {
  -- Blood (built-in LSP shipped with the `blood` toolchain)
  blood = {
    cmd = { "blood", "lsp" },
    filetypes = { "blood" },
    -- workspace.blood before package.blood: a workspace member attaches at
    -- the workspace root, not at its own package folder.
    root_markers = { "workspace.blood", "package.blood", ".git" },
  },
  -- Go
  gopls = {
    cmd = { "gopls" },
    filetypes = { "go", "gomod", "gowork" },
    -- In a go.work project gopls asks Neovim to watch the "vendor" folder
    -- of the workspace also when there is none, and Neovim then shows an
    -- error: "Couldn't watch .../vendor". So a watch on a folder that does
    -- not exist is left out of the request.
    handlers = {
      ["client/registerCapability"] = function(err, params, ctx)
        for _, reg in ipairs((params and params.registrations) or {}) do
          local watchers = reg.method == "workspace/didChangeWatchedFiles"
            and vim.tbl_get(reg, "registerOptions", "watchers")
          if watchers then
            reg.registerOptions.watchers = vim.tbl_filter(function(watcher)
              local glob = watcher.globPattern
              local base = type(glob) == "table" and glob.baseUri
              -- baseUri is a URI, or a workspace folder ({ uri, name }).
              base = type(base) == "table" and base.uri or base
              -- vim.uri.to_fname replaced vim.uri_to_fname in Neovim 0.13.
              local uri_to_fname = vim.uri and vim.uri.to_fname
                or vim.uri_to_fname
              return not base or vim.fn.isdirectory(uri_to_fname(base)) == 1
            end, watchers)
          end
        end
        return vim.lsp.handlers["client/registerCapability"](err, params, ctx)
      end,
    },
    -- The same rules as nvim-lspconfig's gopls config: go.work before
    -- go.mod, so all modules of a workspace share one server.
    root_dir = function(bufnr, on_dir)
      if go_libs == nil then
        go_libs = {}
        if vim.fn.executable("go") == 1 then
          -- GOTOOLCHAIN=local: when the current directory has a go.mod
          -- that wants a newer Go, `go env` would download that Go first,
          -- and the editor would wait for it.
          local res = vim
            .system({ "go", "env", "GOROOT", "GOMODCACHE" }, {
              text = true,
              env = { GOTOOLCHAIN = "local" },
              timeout = 2000,
            })
            :wait()
          local dirs = vim.split(vim.trim(res.stdout or ""), "\n")
          if
            res.code == 0
            and #dirs == 2
            and dirs[1] ~= ""
            and dirs[2] ~= ""
          then
            go_libs = { vim.fs.joinpath(dirs[1], "src"), dirs[2] }
          end
        end
      end
      on_dir(
        running_root("gopls", vim.api.nvim_buf_get_name(bufnr), go_libs)
          or vim.fs.root(bufnr, "go.work")
          or vim.fs.root(bufnr, "go.mod")
          or vim.fs.root(bufnr, ".git")
      )
    end,
    settings = {
      gopls = {
        analyses = {
          unusedparams = true,
          shadow = true,
        },
        staticcheck = true,
        -- gopls v0.22+ stopped advertising semantic tokens by default.
        semanticTokens = true,
        -- gofumpt is a stricter superset of gofmt. Left false so gopls
        -- diagnostics match conform's goimports output (gofmt style).
        gofumpt = false,
        hints = {
          assignVariableTypes = true,
          compositeLiteralFields = true,
          compositeLiteralTypes = true,
          constantValues = true,
          functionTypeParameters = true,
          parameterNames = true,
          rangeVariableTypes = true,
        },
      },
    },
  },
  -- JSON (Mason package "json-lsp"; binary: vscode-json-language-server)
  jsonls = {
    cmd = { "vscode-json-language-server", "--stdio" },
    filetypes = { "json", "jsonc" },
    root_markers = { ".git" },
    -- The server only offers formatting when it is asked for at start.
    -- It is the fallback for projects with no Prettier (a Go or Odin
    -- project, for example): conform uses Prettier when the project has
    -- it, and the server's formatter when it does not. The two do not
    -- format the same way: the server puts each value of an object or
    -- array on its own line, and Prettier keeps short ones on one line.
    init_options = { provideFormatter = true },
    settings = {
      json = {
        validate = { enable = true },
      },
    },
    -- JSON schemas from SchemaStore.nvim's bundled catalog, so jsonls
    -- matches files by name (package.json, tsconfig.json, ...) and
    -- validates them. The catalog is large, so it is built once, when the
    -- first jsonls client starts, not at every Neovim startup, and then
    -- reused for every later client (one per project root). pcall-guarded:
    -- a missing plugin means "no catalog" (validation then only applies
    -- where a file declares "$schema"), not an error.
    before_init = function(_, config)
      if json_schemas == nil then
        local ok, schemastore = pcall(require, "schemastore")
        json_schemas = ok and schemastore.json.schemas() or false
      end
      if json_schemas then
        config.settings.json.schemas = json_schemas
      end
    end,
  },
  lua_ls = {
    cmd = { "lua-language-server" },
    filetypes = { "lua" },
    root_markers = {
      ".luarc.json",
      ".luarc.jsonc",
      ".stylua.toml",
      "stylua.toml",
      ".git",
    },
    settings = {
      Lua = {
        completion = {
          callSnippet = "Disable",
          keywordSnippet = "Disable",
        },
        format = {
          enable = false,
        },
      },
    },
  },
  -- Odin (Mason package "ols"). Needs the Odin compiler ("odin") on PATH:
  -- the server reads the standard library from the compiler's folder.
  -- Formatting: no formatter is set in conform for Odin, so
  -- lsp_format = "fallback" hands it to the server (which runs odinfmt).
  ols = {
    cmd = { "ols" },
    filetypes = { "odin" },
    -- The same rules as nvim-lspconfig's ols config, with native calls.
    root_dir = function(bufnr, on_dir)
      local fname = vim.api.nvim_buf_get_name(bufnr)

      -- Find the compiler's folder one time: $ODIN_ROOT, or `odin root`.
      if odin_root == nil then
        odin_root = false
        local dir = vim.env.ODIN_ROOT
        if (not dir or dir == "") and vim.fn.executable("odin") == 1 then
          local res = vim
            .system({ "odin", "root" }, { text = true, timeout = 2000 })
            :wait()
          dir = res.code == 0 and vim.trim(res.stdout or "") or nil
        end
        if dir and dir ~= "" then
          odin_root = vim.fs.normalize(dir)
        end
      end

      local libs = {}
      for _, lib in ipairs(odin_root and { "base", "core", "vendor" } or {}) do
        table.insert(libs, vim.fs.joinpath(odin_root, lib))
      end

      -- A project: the folder with ols.json or .git, else the file's own
      -- folder (an Odin package is one folder).
      on_dir(
        running_root("ols", fname, libs)
          or vim.fs.root(bufnr, { "ols.json", ".git" })
          or (fname ~= "" and vim.fs.dirname(fname) or nil)
      )
    end,
  },
  rust_analyzer = {
    cmd = { "rust-analyzer" },
    filetypes = { "rust" },
    root_dir = function(bufnr, on_dir)
      local fname = vim.api.nvim_buf_get_name(bufnr)
      local rustup = vim.env.RUSTUP_HOME or vim.fn.expand("~/.rustup")
      local cargo = vim.env.CARGO_HOME or vim.fn.expand("~/.cargo")
      local running = running_root("rust_analyzer", fname, {
        vim.fs.joinpath(rustup, "toolchains"),
        vim.fs.joinpath(cargo, "registry", "src"),
        vim.fs.joinpath(cargo, "git", "checkouts"),
      })
      if running then
        on_dir(running)
        return
      end

      local crate = vim.fs.root(bufnr, "Cargo.toml")
      if not crate or vim.fn.executable("cargo") == 0 then
        on_dir(crate or vim.fs.root(bufnr, { "rust-project.json", ".git" }))
        return
      end
      -- Ask cargo for the workspace of this crate, so that all crates of a
      -- workspace share one server. On an error (a broken Cargo.toml) use
      -- the crate itself. RUSTUP_AUTO_INSTALL=0 prevents rustup from
      -- downloading an uninstalled toolchain declared in rust-toolchain.toml.
      vim.system({
        "cargo",
        "locate-project",
        "--workspace",
        "--message-format=plain",
      }, {
        cwd = crate,
        text = true,
        env = { RUSTUP_AUTO_INSTALL = "0" },
      }, function(res)
        local manifest = res.code == 0 and vim.trim(res.stdout or "") or ""
        vim.schedule(function()
          if vim.api.nvim_buf_is_valid(bufnr) then
            on_dir(manifest ~= "" and vim.fs.dirname(manifest) or crate)
          end
        end)
      end)
    end,
    -- rust-analyzer reads essential startup settings (such as files.watcher
    -- and cargo.features) from initializationOptions during initialize,
    -- before workspace/configuration is requested.
    before_init = function(init_params, config)
      if config.settings and config.settings["rust-analyzer"] then
        init_params.initializationOptions = config.settings["rust-analyzer"]
      end
    end,
    settings = {
      ["rust-analyzer"] = {
        -- Pass --all-features to cargo. (The old key cargo.allFeatures
        -- still works, but only through a compatibility shim.)
        cargo = { features = "all" },
        -- The server watches files itself. With Neovim watching (the "*"
        -- config at the top), build churn in target/ now and then gave an
        -- "inotify: Couldn't watch new directory" error.
        files = { watcher = "server" },
        -- checkOnSave is on by default; run clippy instead of cargo check.
        check = { command = "clippy" },
        completion = { callable = { snippets = "add_parentheses" } },
      },
    },
  },
  -- TypeScript / JavaScript (TS 7 native Go-based LSP, invoked as `tsc --lsp`).
  tsgo = {
    -- cmd as a function: each project uses the TypeScript that it pins
    -- (root_dir below finds it). When cmd is a function it must start the
    -- RPC client itself via vim.lsp.rpc.start().
    cmd = function(dispatchers, config)
      local bin = config.root_dir and tsgo_bin[config.root_dir]
      if not bin then
        error("tsgo: no TypeScript 7+ binary resolved for root")
      end
      return vim.lsp.rpc.start({ bin, "--lsp", "--stdio" }, dispatchers)
    end,

    filetypes = {
      "javascript",
      "javascriptreact",
      "typescript",
      "typescriptreact",
    },

    -- typescript-go panics ("path \"tsconfig.json\" is not absolute") if it is
    -- started with NO workspace root (null rootUri) -- it has no usable
    -- single-file mode. root_dir as a function resolves an ABSOLUTE root from
    -- the buffer (vim.fs.root walks upward, returns an absolute dir or nil)
    -- and only activates when one is found. Passing bufnr, not a name string,
    -- avoids any relative-path issue. This replaces root_markers (omitted here
    -- so Neovim never falls back to root_markers if root_dir yields nothing).
    root_dir = function(bufnr, on_dir)
      local root = vim.fs.root(bufnr, {
        "tsconfig.json",
        "jsconfig.json",
        "package.json",
        ".git",
      })
      -- Only start when we have a real root. If nil, we don't call on_dir, so
      -- the server does not attach for this buffer instead of crashing.
      if not root then
        return
      end
      -- No usable TypeScript: do not start, and say why one time for each
      -- project, not for each file. The next file that you open looks again,
      -- so the server starts after an `npm install`.
      local cached = tsgo_bin[root]
      if
        cached
        and cached:find("/", 1, true)
        and not vim.uv.fs_stat(cached)
      then
        tsgo_bin[root] = nil
        cached = nil
      end
      if not cached then
        local bin, reason = find_tsgo(bufnr)
        if not bin then
          if not tsgo_warned[root] then
            tsgo_warned[root] = true
            vim.notify(reason, vim.log.levels.WARN)
          end
          return
        end
        tsgo_bin[root] = bin
        tsgo_warned[root] = nil
      end
      on_dir(root)
    end,

    -- Belt-and-suspenders: never let Neovim launch tsgo root-less even if the
    -- above ever yields nothing. Native equivalent of lspconfig's
    -- single_file_support = false.
    workspace_required = true,

    -- typescript-go reads unified settings from the "js/ts" section (highest
    -- precedence over legacy "typescript"/"javascript" sections), and each
    -- hint type takes an object rather than a flat boolean. These describe
    -- WHICH hints the server sends; rendering them in the buffer is still
    -- gated by vim.lsp.inlay_hint.enable, which starts off (<leader>h).
    settings = {
      ["js/ts"] = {
        inlayHints = {
          parameterNames = { enabled = "literals" },
          parameterTypes = { enabled = true },
          variableTypes = { enabled = true },
          propertyDeclarationTypes = { enabled = true },
          functionLikeReturnTypes = { enabled = true },
          enumMemberValues = { enabled = true },
        },
      },
    },
  },
}

vim.diagnostic.config({
  virtual_text = false,
  virtual_lines = false,
  underline = false,
  signs = true,
  severity_sort = true,
  float = {
    -- No `border` here: global 'winborder' already supplies the rounded
    -- border to every float, diagnostic floats included.
    source = "if_many",
  },
  -- Show the diagnostic float after every jump. This replaces the old
  -- vim.diagnostic.jump({ float = true }), which 0.12 deprecates in favor
  -- of an on_jump callback. Setting it here, as the jump
  -- default, means Neovim's built-in [d / ]d / [D / ]D all open the float --
  -- so no custom jump mappings are needed (see on_lsp_attach). The body
  -- mirrors exactly what 0.12 itself builds from the deprecated
  -- float = true: a non-focused float scoped to the cursor position.
  jump = {
    on_jump = function(_, bufnr)
      vim.diagnostic.open_float({
        bufnr = bufnr,
        scope = "cursor",
        focus = false,
      })
    end,
  },
})

-- LSP keymaps on attach
local function on_lsp_attach(args)
  local bufnr = args.buf
  local client = vim.lsp.get_client_by_id(args.data.client_id)

  if client then
    -- Disable tsgo's built-in formatting: for TypeScript and JavaScript,
    -- Prettier (via conform) should always win. conform's
    -- lsp_format = "fallback" already prefers Prettier, but this guarantees
    -- the server's own formatter never fires, even if Prettier is missing,
    -- so code is never reformatted with different rules.
    -- jsonls is NOT in this list: JSON files are also in projects that
    -- have no Prettier, and there the server's formatter is the fallback.
    if client.name == "tsgo" then
      client.server_capabilities.documentFormattingProvider = false
      client.server_capabilities.documentRangeFormattingProvider = false
    end

    -- Inlay hints are intentionally NOT auto-enabled here: they start off in
    -- every buffer. Toggle them on per buffer with <leader>h (see
    -- keymappings.lua). Servers still advertise support and send the hints;
    -- this only controls whether Neovim renders them.
  end

  -- NOTE: <leader>e (diagnostics float) is intentionally NOT here -- it is
  -- defined once globally in keymappings.lua so it works in every buffer.
  local keymaps = {
    { "n", "gd", vim.lsp.buf.definition, "[LSP] Go to definition" },
    { "n", "gD", vim.lsp.buf.declaration, "[LSP] Go to declaration" },
    {
      "n",
      "gr",
      vim.lsp.buf.references,
      "[LSP] References",
      -- nowait: Neovim 0.12 ships global gr* defaults (grn, grr, gra, gri,
      -- grt, grx). Our buffer-local "gr" is a prefix of all of them, so
      -- without nowait every press of gr would sit out 'timeoutlen' (300ms)
      -- waiting to see whether a longer mapping was being typed.
      --
      -- The flip side: once gr fires instantly, the gr* defaults become
      -- unreachable in LSP buffers. That is fine because every one of them
      -- has a local equivalent -- grn -> <leader>rn, grr -> gr, gra ->
      -- <leader>ca, gri -> gI, grt -> <leader>D, grx -> <leader>cl. If a new
      -- gr* default ever appears upstream, it needs a mapping here too.
      { nowait = true },
    },
    -- gI, not gi: gi is a useful Vim built-in (insert at the last insert
    -- position), so it stays untouched.
    { "n", "gI", vim.lsp.buf.implementation, "[LSP] Go to implementation" },
    {
      "n",
      "K",
      function()
        -- No `border` arg: global 'winborder' supplies the rounded border.
        vim.lsp.buf.hover({
          max_width = 100,
          max_height = 40,
        })
      end,
      "[LSP] Hover documentation",
    },
    {
      "n",
      "<C-k>",
      function()
        -- No `border` arg: global 'winborder' supplies the rounded border.
        vim.lsp.buf.signature_help()
      end,
      "[LSP] Signature help",
    },
    { "n", "<leader>D", vim.lsp.buf.type_definition, "[LSP] Type definition" },
    { "n", "<leader>rn", vim.lsp.buf.rename, "[LSP] Rename symbol" },
    -- Run the code lens on this line (replaces the grx default, which the
    -- nowait "gr" above makes unreachable). gopls offers lenses.
    { "n", "<leader>cl", vim.lsp.codelens.run, "[LSP] Run code lens" },
    {
      { "n", "x" },
      "<leader>ca",
      vim.lsp.buf.code_action,
      "[LSP] Code actions",
    },
    -- [d / ]d are no longer mapped here: Neovim's built-in defaults call
    -- vim.diagnostic.jump(), which picks up jump.on_jump from the
    -- vim.diagnostic.config() call above, so they already open the float.
  }

  for _, km in ipairs(keymaps) do
    local opts =
      vim.tbl_extend("force", { buffer = bufnr, desc = km[4] }, km[5] or {})
    vim.keymap.set(km[1], km[2], km[3], opts)
  end
end

vim.api.nvim_create_autocmd("LspAttach", {
  group = vim.api.nvim_create_augroup("UserLspConfig", { clear = true }),
  callback = on_lsp_attach,
})

-- Keep markdown marks hidden in LSP doc windows (hover, signature help).
-- These windows hide marks such as ``` and `, but Neovim sets
-- 'concealcursor' to "" there, so the line under the cursor shows them
-- again. That is visible after a second K, which moves the cursor into the
-- window. Neovim marks each such window with w:lsp_floating_bufnr (see
-- vim.lsp.util.open_floating_preview), and the cursor can only be in the
-- window after WinEnter, so the option is set then.
vim.api.nvim_create_autocmd("WinEnter", {
  group = vim.api.nvim_create_augroup("LspFloatConceal", { clear = true }),
  desc = "Keep markdown marks hidden on the cursor line of LSP doc windows",
  callback = function()
    local win = vim.api.nvim_get_current_win()
    if vim.w[win].lsp_floating_bufnr then
      vim.wo[win][0].concealcursor = "n"
    end
  end,
})

for server_name, server_config in pairs(servers) do
  vim.lsp.config(server_name, server_config)
  vim.lsp.enable(server_name)
end
