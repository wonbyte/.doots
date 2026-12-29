-- Diagnostics have no inline display (virtual_text, virtual_lines and
-- underline are all off in lsp.lua), so the statusline carries the counts.
--
-- Server progress messages (for example, while a server loads a project)
-- are kept here from the LspProgress event at the end of this file.
-- vim.lsp.status() is not used: it consumes the messages it returns, so a
-- second call (the next statusline redraw) gives "" while the server still
-- works.
--
-- Key: "<client id>:<token>". Value: the client id and the text of a task
-- that has not ended.
local progress = {}
local progress_last -- key of the task with the newest message

local function lsp_status()
  -- A server that stops in the middle of a task sends no "end" message.
  for key, item in pairs(progress) do
    local client = vim.lsp.get_client_by_id(item.client_id)
    if not client or client:is_stopped() then
      progress[key] = nil
    end
  end
  local item = progress[progress_last] or select(2, next(progress))
  if not item then
    return ""
  end
  -- lualine puts the text in 'statusline' as it is, and "%" starts a
  -- statusline item there ("30%: Indexing" is error E539). "%%" is one
  -- literal percent sign.
  return (item.text:gsub("[\r\n]+", " "):gsub("%%", "%%%%"))
end

-- Arrow blocks, the same look as the tmux status bar. lualine can only
-- draw an arrow between two sections, so every arrow is made here: each
-- block is wrapped in its own highlights and arrow glyphs, and lualine's
-- own section separators are off. (lualine also clears each highlight
-- group that one of its separators has used when the colorscheme changes,
-- which would wipe the colors of these blocks.)
-- The colors come from the palette of the oldschool theme (Tsoding's
-- gruber-darker), so the bar uses only colors of that theme.
--
-- Both sides are one connected chain with no gaps. Each item is one shade
-- darker than its neighbor on the outside, so the solid arrow between two
-- items shows, and the chain fades from the outer block toward the bar:
--
--   left:   mode > file > branch >                (points right)
--   right:  < encoding < format < type < progress < location
local RIGHT_ARROW = "\u{E0B0}"
local LEFT_ARROW = "\u{E0B2}"

-- The chain on the right has at most this many items before the end block.
local CHAIN_MAX = 4
-- The chain on the left has at most this many items after the mode block.
local LEFT_MAX = 2

-- Mixes two "#RRGGBB" colors: t = 0 gives a, t = 1 gives b.
local function mix(a, b, t)
  local function channel(i)
    local x = tonumber(a:sub(i, i + 1), 16)
    local y = tonumber(b:sub(i, i + 1), 16)
    return math.floor(x + (y - x) * t + 0.5)
  end
  return ("#%02X%02X%02X"):format(channel(2), channel(4), channel(6))
end

-- The arrow that comes out of the mode block has the color of that block,
-- which changes with the mode. set_lead_hl() keeps its highlight group up
-- to date. lead_bg is the shade of the block it points into; lead_fg is
-- the mode color that was set last (nil = set it again).
local lead_bg, lead_fg

local function set_block_hl()
  local c = require("oldschool.palette")
  local hl = vim.api.nvim_set_hl
  -- bar: the status line itself, the same color as the Emacs mode line of
  -- the original. dark and last: the two ends of the fade.
  local bar, dark, last = c.bg_p1, c.bg_m1, c.bg_p4

  -- The shades. shade(1) is the darkest color (darker than the bar) and
  -- shade(CHAIN_MAX + 1) is the color of the end block, with even steps
  -- between them, so each arrow shows.
  local function shade(i)
    return mix(dark, last, (i - 1) / CHAIN_MAX)
  end

  -- Left side. Item k is the k-th block after the mode block. It uses the
  -- same shades as the right side, counted from the outside: item 1 has
  -- the lightest one.
  --   LualineLeft<k>       the text of item k
  --   LualineLeftArrow<k>  the arrow in front of item k (k >= 2): the
  --                        shade of item k - 1 on the shade of item k.
  --                        The arrow in front of item 1 is LualineLeftLead
  --                        (see set_lead_hl below).
  --   LualineLeftClose<k>  the arrow after the last item, when that is
  --                        item k: its shade on the bar
  for k = 1, LEFT_MAX do
    local i = CHAIN_MAX + 1 - k
    hl(0, "LualineLeft" .. k, {
      fg = k == 1 and c.white or c.fg,
      bg = shade(i),
      bold = k == 1,
    })
    hl(0, "LualineLeftArrow" .. k, { fg = shade(i + 1), bg = shade(i) })
    hl(0, "LualineLeftClose" .. k, { fg = shade(i), bg = bar })
  end
  lead_bg, lead_fg = shade(CHAIN_MAX), nil

  -- Right side. Item i is the i-th block from the left, so item 1 has the
  -- darkest shade.
  --   LualineChain<i>       the text of item i
  --   LualineChainArrow<i>  the arrow in front of item i: its shade on the
  --                         shade before it (on the bar for i = 1)
  --   LualineChainEnd<i>    the arrow into the end block when item i is
  --                         the last one (i = 0: no items at all)
  local before = bar
  hl(0, "LualineChainEnd0", { fg = last, bg = before })
  for i = 1, CHAIN_MAX do
    hl(0, "LualineChain" .. i, { fg = c.fg, bg = shade(i) })
    hl(0, "LualineChainArrow" .. i, { fg = shade(i), bg = before })
    hl(0, "LualineChainEnd" .. i, { fg = last, bg = shade(i) })
    before = shade(i)
  end
  hl(0, "LualineBlockEnd", { fg = c.white, bg = last, bold = true })
end
set_block_hl()

-- The bar color, to switch back to after a block.
local BAR = "%#lualine_c_normal#"

-- Gives LualineLeftLead the color of the current mode block. lualine names
-- that block's group lualine_a_<mode> (for example lualine_a_insert).
local function set_lead_hl()
  local mode_hl = "lualine_a" .. require("lualine.highlight").get_mode_suffix()
  local fg = vim.api.nvim_get_hl(0, { name = mode_hl, link = false }).bg
  if fg and fg ~= lead_fg then
    vim.api.nvim_set_hl(0, "LualineLeftLead", { fg = fg, bg = lead_bg })
    lead_fg = fg
  end
end

-- Some items can be empty (no git branch, or no encoding in a new
-- buffer), so the position in each chain is counted for each redraw: a
-- start function runs before the items and sets the count to zero again.

-- Left side. Used as a component's `fmt`: gets the component's text and
-- returns the block. An empty text gives no block.
local left_len = 0

local function left_start()
  left_len = 0
  set_lead_hl()
  return ""
end

local function left_item(text)
  if text == "" then
    return ""
  end
  left_len = math.min(left_len + 1, LEFT_MAX)
  local lead = left_len == 1 and "%#LualineLeftLead#"
    or ("%#LualineLeftArrow" .. left_len .. "#")
  return lead
    .. RIGHT_ARROW
    .. "%#LualineLeft"
    .. left_len
    .. "# "
    .. text
    .. " "
end

-- The arrow after the last item, into the bar.
local function left_close()
  if left_len == 0 then
    return ""
  end
  return "%#LualineLeftClose" .. left_len .. "#" .. RIGHT_ARROW .. BAR
end

-- Right side.
local chain_len = 0

local function chain_start()
  chain_len = 0
  return ""
end

local function chain_item(text)
  if text == "" then
    return ""
  end
  chain_len = math.min(chain_len + 1, CHAIN_MAX)
  return "%#LualineChainArrow"
    .. chain_len
    .. "#"
    .. LEFT_ARROW
    .. "%#LualineChain"
    .. chain_len
    .. "# "
    .. text
    .. " "
end

-- The last item: a solid arrow into the end block.
local function chain_end(text)
  return "%#LualineChainEnd"
    .. chain_len
    .. "#"
    .. LEFT_ARROW
    .. "%#LualineBlockEnd# "
    .. text
    .. " "
end

-- The lualine theme. The bar is the flat mode line of the original
-- (white on bg+1, quartz in a window that is not active). The mode block
-- is a filled block in a color of the palette; the first arrow of the
-- left chain follows it (see set_lead_hl).
local function bar_theme()
  local c = require("oldschool.palette")
  local bar = { fg = c.white, bg = c.bg_p1 }
  local dim = { fg = c.quartz, bg = c.bg_p1 }
  local function mode(color, text)
    return {
      a = { fg = text or c.black, bg = color, gui = "bold" },
      b = bar,
      c = bar,
    }
  end
  return {
    -- Normal mode: the same gray block with white text as the location
    -- block at the right end, so the two ends of the bar match. The other
    -- modes are a color of the palette, so a mode change is easy to see.
    normal = mode(c.bg_p4, c.white),
    insert = mode(c.yellow),
    visual = mode(c.niagara),
    replace = mode(c.red_p1),
    command = mode(c.brown),
    terminal = mode(c.wisteria),
    inactive = { a = dim, b = dim, c = dim },
  }
end

require("lualine").setup({
  options = {
    theme = bar_theme(),
    icons_enabled = false,
    component_separators = { left = "", right = "" },
    -- No separators from lualine: the blocks below draw every arrow
    -- themselves (see the top of this file). The arrows are the same two
    -- glyphs that the tmux status bar uses (U+E0B0 and U+E0B2). They need
    -- a Nerd Font or a Powerline font in the terminal.
    section_separators = { left = "", right = "" },
  },
  sections = {
    lualine_a = { { "mode" } },
    -- padding = 0: the blocks bring their own spaces, and they must touch
    -- so that the arrows connect. They are in section b, not c, because a
    -- narrow window cuts section c first.
    lualine_b = {
      { left_start, padding = 0 },
      { "filename", fmt = left_item, padding = 0 },
      { "branch", fmt = left_item, padding = 0 },
      { left_close, padding = 0 },
    },
    -- Empty on purpose: lualine's default here is "filename", which would
    -- show the name a second time.
    lualine_c = {},
    -- Setting lualine_x replaces its defaults, so encoding, fileformat and
    -- filetype are listed explicitly to keep them. Progress and location
    -- are here too (not in y and z), so that the whole chain is drawn by
    -- the functions above with no lualine separator in between.
    lualine_x = {
      "diagnostics",
      lsp_status,
      { chain_start, padding = 0 },
      { "encoding", fmt = chain_item, padding = 0 },
      { "fileformat", fmt = chain_item, padding = 0 },
      { "filetype", fmt = chain_item, padding = 0 },
      { "progress", fmt = chain_item, padding = 0 },
      { "location", fmt = chain_end, padding = 0 },
    },
    -- Empty on purpose: the defaults are "progress" and "location".
    lualine_y = {},
    lualine_z = {},
  },
  inactive_sections = {
    lualine_a = { "filename" },
    -- Empty for the same reason: the defaults are "filename" and "location".
    lualine_c = {},
    lualine_x = {},
    lualine_z = { "location" },
  },
  extensions = { "quickfix" },
})

-- :colorscheme clears custom groups, so set them again.
vim.api.nvim_create_autocmd("ColorScheme", {
  group = vim.api.nvim_create_augroup("LualineBlocks", { clear = true }),
  callback = set_block_hl,
})

-- lualine only redraws on its own timer and on cursor/mode events, so
-- progress messages would lag. Refresh when they arrive, but at most once
-- per 100ms: a server can send many progress messages per second while it
-- loads a project. The refresh reads the newest status when it runs, so
-- no message is shown late.
local progress_timer = assert(vim.uv.new_timer())
vim.api.nvim_create_autocmd("LspProgress", {
  group = vim.api.nvim_create_augroup("LualineLspProgress", { clear = true }),
  callback = function(ev)
    local value = ev.data.params.value
    if type(value) == "table" and value.kind then
      local key = ev.data.client_id .. ":" .. tostring(ev.data.params.token)
      if value.kind == "end" then
        progress[key] = nil
      else
        -- Neovim copies the title of the "begin" message to each "report".
        local text = value.title or ""
        if value.message and value.message ~= "" then
          text = text ~= "" and (text .. ": " .. value.message) or value.message
        end
        if type(value.percentage) == "number" then
          text = text ~= ""
              and string.format("%d%%: %s", value.percentage, text)
            or string.format("%d%%", value.percentage)
        end
        progress[key] = { client_id = ev.data.client_id, text = text }
        progress_last = key
      end
    end

    if progress_timer:is_active() then
      return
    end
    progress_timer:start(
      100,
      0,
      vim.schedule_wrap(function()
        require("lualine").refresh({ place = { "statusline" } })
      end)
    )
  end,
})
