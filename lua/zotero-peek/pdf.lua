-- Show the PDF pages of the current reference with a terminal viewer
-- (the bundled pdfview, tdf, or any command), inside Neovim or in a pane of
-- the outer terminal (tmux / WezTerm / kitty), where real images are possible.
local config = require("zotero-peek.config")
local util = require("zotero-peek.util")

local M = {}

local state = { buf = nil, job = nil, file = nil, float = nil }
M.state = state

local function script_path()
  local src = debug.getinfo(1, "S").source:sub(2)
  local root = vim.fn.fnamemodify(src, ":p:h:h:h")
  return root .. "/bin/zotero-peek-pdfview"
end

--- iTerm2 (also through tmux/ssh, which keep LC_TERMINAL) with osascript available.
function M.in_iterm2()
  return (vim.env.TERM_PROGRAM == "iTerm.app" or vim.env.LC_TERMINAL == "iTerm2")
    and vim.fn.executable("osascript") == 1
end

--- The effective `where`: nil means iTerm2 pane when running in iTerm2, else the preview window.
function M.where()
  local w = config.options.pdf.where
  if w == nil or w == "auto" then
    return M.in_iterm2() and "iterm2" or "preview"
  end
  return w
end

local function inside_nvim(where)
  return where == "preview" or where == "float" or where == "tab"
end

--- The argv that shows `file`.
function M.command(file, where)
  local p = config.options.pdf
  local viewer = p.viewer
  if type(viewer) == "function" then
    return viewer(file, where)
  end
  if type(viewer) == "table" then
    return vim.tbl_map(function(a)
      return (a:gsub("{file}", file))
    end, viewer)
  end
  local bg, fg = p.bg:gsub("^#", ""), p.fg:gsub("^#", "")
  if viewer == "tdf" then
    local cmd = { p.tdf or "tdf" }
    if p.dark then
      vim.list_extend(cmd, { "-w", bg, "-b", fg })
    end
    vim.list_extend(cmd, p.tdf_args or {})
    table.insert(cmd, file)
    return cmd
  end
  -- bundled page-flip viewer (pdftoppm + magick + timg)
  local timg_args = p.timg_args
  if not timg_args then
    -- Neovim's built-in terminal has no image protocol: use Unicode blocks there,
    -- and let timg detect kitty/iTerm2/sixel in a real terminal pane.
    if inside_nvim(where) then
      timg_args = "-pq -W -U"
    elseif where == "iterm2" then
      timg_args = "-pi -W -U" -- iTerm2 inline images, as in the pdfview shell function
    else
      timg_args = "-W -U"
    end
  end
  local cmd = { p.python or "python3", script_path(), file, "--dpi", tostring(p.dpi), "--timg-args", timg_args }
  vim.list_extend(cmd, { "--cache", config.options.cache_dir .. "/pages", "--bg", "#" .. bg, "--fg", "#" .. fg })
  if not p.dark then
    table.insert(cmd, "--light")
  end
  return cmd
end

--- First PDF attachment of a record that exists on disk.
function M.pdf_of(record)
  if not record or not record.item then
    return nil
  end
  local ft = require("zotero-peek.fulltext")
  for _, att in ipairs(record.item.attachments or {}) do
    if ft.kind(att) == "pdf" and att.file and util.exists(att.file) then
      return att.file
    end
  end
end

function M.is_open()
  return state.buf ~= nil and vim.api.nvim_buf_is_valid(state.buf)
end

local function back_to_text(buf)
  local ui = require("zotero-peek.ui")
  local s = ui.state
  if state.float and vim.api.nvim_win_is_valid(state.float) then
    pcall(vim.api.nvim_win_close, state.float, true)
  end
  state.float = nil
  if s.win and vim.api.nvim_win_is_valid(s.win) and buf and vim.api.nvim_win_get_buf(s.win) == buf then
    vim.api.nvim_win_set_buf(s.win, ui.buf())
  end
end

--- Stop the viewer and show the text again.
function M.close()
  local buf, job = state.buf, state.job
  state.buf, state.job, state.file = nil, nil, nil
  back_to_text(buf)
  if job then
    pcall(vim.fn.jobstop, job)
  end
  if buf and vim.api.nvim_buf_is_valid(buf) then
    pcall(vim.api.nvim_buf_delete, buf, { force = true })
  end
end

local function external(cmd, where)
  local p = config.options.pdf
  local launch
  if where == "iterm2" then
    local root = vim.fn.fnamemodify(script_path(), ":h")
    -- leading space: keep it out of shell history; exec: the pane closes when the viewer quits
    local line = " exec " .. table.concat(vim.tbl_map(vim.fn.shellescape, cmd), " ")
    local sid = (vim.env.ITERM_SESSION_ID or ""):match(":(.+)$") or ""
    local argv = {
      "osascript",
      root .. "/iterm2-split.applescript",
      line,
      sid,
      p.split == "below" and "horizontally" or "vertically",
      state.iterm_pane or "",
    }
    util.run(argv, nil, function(ok, out, err)
      if ok then
        state.iterm_pane = vim.trim(out)
      else
        util.notify("could not open an iTerm2 pane: " .. vim.trim(err), vim.log.levels.ERROR)
      end
    end)
    return
  end
  if where == "tmux" then
    launch = { "tmux", "split-window", p.split == "below" and "-v" or "-h", "-l", p.pane_size or "50%", "--" }
  elseif where == "wezterm" then
    launch = { "wezterm", "cli", "split-pane", p.split == "below" and "--bottom" or "--right", "--percent", "50", "--" }
  elseif where == "kitty" then
    launch = { "kitty", "@", "launch", "--type=window", "--" }
  elseif type(where) == "table" then
    launch = vim.deepcopy(where)
  else
    return util.notify("unknown pdf.where: " .. tostring(where), vim.log.levels.ERROR)
  end
  local argv
  if where == "tmux" then
    -- tmux runs a single shell command string
    argv = vim.list_slice(launch, 1, #launch - 1)
    table.insert(argv, table.concat(vim.tbl_map(vim.fn.shellescape, cmd), " "))
  else
    argv = vim.list_extend(launch, cmd)
  end
  util.run(argv, nil, function(ok, _, err)
    if not ok then
      util.notify(("could not open %s pane: %s"):format(tostring(where), vim.trim(err)), vim.log.levels.ERROR)
    end
  end)
end

--- Open the PDF viewer for `file`.
---@param opts? { focus?: boolean }
function M.open(file, opts)
  opts = opts or {}
  local p = config.options.pdf
  local where = M.where()
  local cmd = M.command(file, where)
  if not util.executable(cmd[1]) then
    return util.notify(cmd[1] .. " not found", vim.log.levels.ERROR)
  end
  if not inside_nvim(where) then
    return external(cmd, where)
  end

  local ui = require("zotero-peek.ui")
  M.close()
  local src = vim.api.nvim_get_current_win()
  local win
  if where == "preview" then
    win = ui.open()
  elseif where == "float" then
    local cols, rows = vim.o.columns, vim.o.lines - vim.o.cmdheight - 1
    local f = p.float or {}
    local w = f.width and (f.width < 1 and math.floor(cols * f.width) or f.width) or math.floor(cols * 0.9)
    local h = f.height and (f.height < 1 and math.floor(rows * f.height) or f.height) or math.floor(rows * 0.9)
    win = vim.api.nvim_open_win(ui.buf(), false, {
      relative = "editor",
      width = w,
      height = h,
      row = math.floor((rows - h) / 2),
      col = math.floor((cols - w) / 2),
      border = config.options.window.float.border,
      style = "minimal",
    })
    state.float = win
  else -- tab
    vim.cmd("tabnew")
    win = vim.api.nvim_get_current_win()
    state.float = nil
  end

  local buf = vim.api.nvim_create_buf(false, true)
  state.buf, state.file = buf, file
  vim.api.nvim_win_set_buf(win, buf)
  for k, v in pairs({ number = false, relativenumber = false, signcolumn = "no", wrap = false }) do
    pcall(vim.api.nvim_set_option_value, k, v, { win = win, scope = "local" })
  end
  local env = { ZOTERO_PEEK = "1" }
  if p.term then
    env.TERM = p.term
  end
  vim.api.nvim_buf_call(buf, function()
    local start = vim.fn.termopen
    local o = { env = env }
    if vim.fn.has("nvim-0.11") == 1 then
      start, o.term = vim.fn.jobstart, true
    end
    state.job = start(cmd, vim.tbl_extend("force", o, {
      on_exit = function()
        vim.schedule(function()
          if state.buf == buf then
            if where == "tab" and vim.api.nvim_win_is_valid(win) and #vim.api.nvim_list_tabpages() > 1 then
              pcall(vim.api.nvim_win_close, win, true)
            end
            M.close()
          end
        end)
      end,
    }))
  end)
  pcall(vim.api.nvim_buf_set_name, buf, "zotero-peek://pdf/" .. vim.fn.fnamemodify(file, ":t"))
  -- In terminal-normal mode, the text-view key switches back.
  local key = config.options.keymaps.toggle_pdf
  if key then
    vim.keymap.set("n", key, M.close, { buffer = buf, nowait = true, desc = "Back to text view" })
  end
  vim.keymap.set("n", config.options.keymaps.close or "q", M.close, { buffer = buf, nowait = true })

  if opts.focus ~= false and (opts.focus or p.focus or where ~= "preview") then
    vim.api.nvim_set_current_win(win)
    vim.cmd("startinsert")
  elseif vim.api.nvim_win_is_valid(src) and where ~= "tab" then
    vim.api.nvim_set_current_win(src)
  end
end

return M
