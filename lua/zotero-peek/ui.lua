-- The preview buffer and window.
local config = require("zotero-peek.config")

local M = {}

local state = { buf = nil, win = nil, layout = nil }
M.state = state

local function size(n, total)
  if n < 1 then
    return math.max(10, math.floor(total * n))
  end
  return math.floor(n)
end

function M.buf()
  if state.buf and vim.api.nvim_buf_is_valid(state.buf) then
    return state.buf
  end
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "hide"
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].swapfile = false
  vim.bo[buf].modifiable = false
  pcall(vim.api.nvim_buf_set_name, buf, "zotero-peek://preview")
  vim.bo[buf].filetype = "markdown"
  if config.options.treesitter then
    pcall(vim.treesitter.start, buf, "markdown")
  end
  state.buf = buf

  local km = config.options.keymaps
  local peek = require("zotero-peek")
  local function map(lhs, fn, desc)
    if lhs then
      vim.keymap.set("n", lhs, fn, { buffer = buf, nowait = true, silent = true, desc = desc })
    end
  end
  map(km.close, M.close, "Close Zotero preview")
  map(km.open_attachment, peek.open_attachment, "Open attachment")
  map(km.open_in_zotero, peek.open_in_zotero, "Select item in Zotero")
  map(km.open_doi, peek.open_doi, "Open DOI / URL")
  map(km.toggle_pdf, peek.toggle_view, "Toggle text / PDF pages")
  map(km.refresh, function()
    peek.refresh(true)
  end, "Reload Zotero database and preview")
  return buf
end

function M.is_open()
  return state.win ~= nil and vim.api.nvim_win_is_valid(state.win)
end

local function apply_wo(win)
  for k, v in pairs(config.options.window.wo or {}) do
    pcall(vim.api.nvim_set_option_value, k, v, { win = win, scope = "local" })
  end
  if state.layout == "right" or state.layout == "left" then
    vim.wo[win].winfixwidth = true
  elseif state.layout ~= "float" then
    vim.wo[win].winfixheight = true
  end
end

local function float_config()
  local f = config.options.window.float
  local cols, rows = vim.o.columns, vim.o.lines - vim.o.cmdheight - 1
  local w, h = size(f.width, cols), size(f.height, rows)
  local cfg = { relative = "editor", width = w, height = h, style = "minimal", border = f.border, zindex = 45 }
  if f.anchor == "center" then
    cfg.row, cfg.col = math.floor((rows - h) / 2), math.floor((cols - w) / 2)
  elseif f.anchor == "cursor" then
    cfg.relative, cfg.row, cfg.col = "cursor", 1, 0
  else
    cfg.row, cfg.col = math.floor((rows - h) / 2), cols - w - 2
  end
  if vim.fn.has("nvim-0.9") == 1 then
    cfg.title = " Zotero "
    cfg.title_pos = "center"
  end
  return cfg
end

function M.open()
  local buf = M.buf()
  local layout = config.options.window.layout
  if M.is_open() and state.layout == layout then
    return state.win
  end
  M.close()
  state.layout = layout
  local cur = vim.api.nvim_get_current_win()
  local win
  if layout == "float" then
    win = vim.api.nvim_open_win(buf, false, float_config())
  else
    local s = config.options.window.size
    local cmd = ({
      right = "botright vertical %dsplit",
      left = "topleft vertical %dsplit",
      below = "botright %dsplit",
      above = "topleft %dsplit",
    })[layout] or "botright vertical %dsplit"
    local total = (layout == "right" or layout == "left") and vim.o.columns or vim.o.lines
    vim.cmd(cmd:format(size(s, total)))
    win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(win, buf)
  end
  state.win = win
  apply_wo(win)
  if config.options.window.focus then
    vim.api.nvim_set_current_win(win)
  elseif vim.api.nvim_win_is_valid(cur) then
    vim.api.nvim_set_current_win(cur)
  end
  return win
end

function M.close()
  local pdf = package.loaded["zotero-peek.pdf"]
  if pdf and pdf.is_open() then
    pdf.close()
  end
  if M.is_open() then
    -- never close the last window
    if #vim.api.nvim_tabpage_list_wins(0) > 1 or state.layout == "float" then
      pcall(vim.api.nvim_win_close, state.win, true)
    end
  end
  state.win = nil
end

local function after_render(buf)
  if config.options.render_markdown and package.loaded["render-markdown"] then
    vim.api.nvim_buf_call(buf, function()
      pcall(vim.cmd, "silent! RenderMarkdown buf_enable")
    end)
  end
end

function M.set_lines(lines)
  local buf = M.buf()
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  if M.is_open() then
    pcall(vim.api.nvim_win_set_cursor, state.win, { 1, 0 })
  end
  after_render(buf)
end

--- Replace the line that equals `marker` with `lines`.
function M.replace_marker(marker, lines)
  local buf = M.buf()
  local cur = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  for i, l in ipairs(cur) do
    if l == marker then
      vim.bo[buf].modifiable = true
      vim.api.nvim_buf_set_lines(buf, i - 1, i, false, lines)
      vim.bo[buf].modifiable = false
      after_render(buf)
      return true
    end
  end
  return false
end

return M
