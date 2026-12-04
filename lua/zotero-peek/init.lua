-- zotero-peek.nvim: preview Zotero references (abstract + full text as
-- Markdown) for the \cite{key} under the cursor.
local config = require("zotero-peek.config")
local util = require("zotero-peek.util")

local M = {}

local state = {
  key = nil, -- key currently shown
  record = nil, -- normalised record currently shown
  hover_key = nil, -- key the cursor last rested on (auto mode)
  timer = nil,
  generation = 0,
  auto = true,
  view = "text", -- "text" | "pdf"
}

local function ui()
  return require("zotero-peek.ui")
end

--- Resolve a citekey to a normalised record (or nil).
function M.resolve(key, buf)
  local zotero = require("zotero-peek.zotero")
  local render = require("zotero-peek.render")
  local bib = require("zotero-peek.bib")

  local id, err = zotero.find(key)
  local entry
  if not id then
    entry = bib.lookup(key, buf)
    if entry then
      id = zotero.find_by(entry.doi, entry.title)
    end
  end
  if id then
    local item, ierr = zotero.get_item(id)
    if item then
      return render.from_zotero(item, key)
    end
    err = ierr
  end
  if entry then
    return render.from_bib(entry)
  end
  return nil, err
end

--- Show the preview for `key` (default: the citation under the cursor).
function M.show(key, opts)
  opts = opts or {}
  local buf = vim.api.nvim_get_current_buf()
  if not key or key == "" then
    key = require("zotero-peek.cite").at_cursor()
    if not key then
      if not opts.silent then
        util.notify("no citation under the cursor", vim.log.levels.WARN)
      end
      return
    end
  end
  if key == state.key and ui().is_open() and not opts.force then
    return
  end

  local render = require("zotero-peek.render")
  local record, err = M.resolve(key, buf)
  state.generation = state.generation + 1
  local gen = state.generation
  state.key, state.record = key, record

  ui().open()
  if not record then
    local lines = render.not_found(key)
    if err then
      vim.list_extend(lines, { "", "> " .. err:gsub("\n", " ") })
    end
    ui().set_lines(lines)
    return
  end
  local lines, jobs = render.build(record)
  ui().set_lines(lines)
  M._sync_pdf(opts)
  for marker, job in pairs(jobs) do
    job(function(result)
      if gen == state.generation then
        ui().replace_marker(marker, result)
      end
    end)
  end
end

function M.close()
  ui().close()
end

local function pdf()
  return require("zotero-peek.pdf")
end

local function in_nvim()
  local w = require("zotero-peek.pdf").where()
  return w == "preview" or w == "float" or w == "tab"
end

-- Keep the PDF view in step with the reference shown (pdf view, in-Neovim only).
function M._sync_pdf(opts)
  if state.view ~= "pdf" or not in_nvim() then
    if pdf().is_open() then
      pdf().close()
    end
    return
  end
  local file = pdf().pdf_of(state.record)
  if not file then
    if pdf().is_open() then
      pdf().close()
    end
    return
  end
  if pdf().is_open() and pdf().state.file == file then
    return
  end
  pdf().open(file, { focus = opts and opts.focus_pdf or false })
end

--- Switch the preview between extracted text and PDF pages.
---@param view? "text"|"pdf"
function M.set_view(view)
  if view == "text" then
    state.view = "text"
    if pdf().is_open() then
      pdf().close()
    end
    return
  end
  if not state.record then
    M.show(nil, { force = true })
  end
  local file = pdf().pdf_of(state.record)
  if not file then
    return util.notify("no PDF attachment for this reference", vim.log.levels.WARN)
  end
  if in_nvim() then
    state.view = "pdf"
    ui().open()
    pdf().open(file, { focus = true })
  else
    pdf().open(file) -- tmux / wezterm / kitty pane; the preview keeps the text
  end
end

function M.toggle_view()
  if pdf().is_open() then
    M.set_view("text")
  else
    M.set_view("pdf")
  end
end

function M.toggle()
  if ui().is_open() then
    M.close()
  else
    M.show(nil, { force = true })
  end
end

function M.toggle_auto(value)
  if value == nil then
    state.auto = not state.auto
  else
    state.auto = value
  end
  util.notify("auto preview " .. (state.auto and "on" or "off"))
end

function M.set_layout(layout)
  config.options.window.layout = layout
  if ui().is_open() and state.key then
    ui().close()
    M.show(state.key, { force = true })
  end
end

--- Reload the Zotero database and re-render.
function M.refresh(rerender)
  require("zotero-peek.zotero").reset()
  vim.fn.delete(config.options.cache_dir .. "/fulltext", "rf")
  if rerender and state.key then
    M.show(state.key, { force = true })
  else
    local index, err = require("zotero-peek.zotero").index()
    if index then
      util.notify(("indexed %d items, %d citekeys"):format(index.count, vim.tbl_count(index.by_citekey)))
    else
      util.notify(err or "failed", vim.log.levels.ERROR)
    end
  end
end

-- --------------------------------------------------------- item actions

local function current_record()
  if not state.record then
    util.notify("no reference shown", vim.log.levels.WARN)
  end
  return state.record
end

function M.open_attachment()
  local r = current_record()
  if not r or not r.item then
    return
  end
  local ft = require("zotero-peek.fulltext")
  for _, att in ipairs(ft.candidates(r.item)) do
    if att.file and util.exists(att.file) then
      return util.open_external(att.file)
    end
  end
  for _, att in ipairs(r.item.attachments) do
    if att.url then
      return util.open_external(att.url)
    end
  end
  util.notify("no attachment file found", vim.log.levels.WARN)
end

function M.open_in_zotero()
  local r = current_record()
  if r and r.zotero_key then
    util.open_external("zotero://select/library/items/" .. r.zotero_key)
  end
end

function M.open_doi()
  local r = current_record()
  if not r then
    return
  end
  if r.doi then
    util.open_external("https://doi.org/" .. r.doi)
  elseif r.url then
    util.open_external(r.url)
  end
end

-- --------------------------------------------------------- auto mode

local function on_move()
  if not state.auto or not config.options.auto then
    return
  end
  state.timer = state.timer or util.uv.new_timer()
  state.timer:stop()
  state.timer:start(
    config.options.debounce_ms,
    0,
    vim.schedule_wrap(function()
      local ok, key = pcall(require("zotero-peek.cite").at_cursor)
      if not ok then
        return
      end
      if key then
        if key ~= state.hover_key then
          state.hover_key = key
          M.show(key, { silent = true })
        end
      else
        state.hover_key = nil
        local close = config.options.close_on_leave
        if close == nil then
          close = config.options.window.layout == "float"
        end
        if close and ui().is_open() then
          M.close()
        end
      end
    end)
  )
end

local function attach(buf)
  if vim.b[buf].zotero_peek_attached then
    return
  end
  vim.b[buf].zotero_peek_attached = true
  local events = { "CursorMoved" }
  if config.options.insert_mode then
    table.insert(events, "CursorMovedI")
  end
  vim.api.nvim_create_autocmd(events, {
    group = "ZoteroPeek",
    buffer = buf,
    callback = on_move,
  })
end

function M.setup(opts)
  config.setup(opts)
  state.auto = config.options.auto
  state.view = config.options.pdf.view
  local group = vim.api.nvim_create_augroup("ZoteroPeek", { clear = true })
  local fts = vim.list_extend(vim.deepcopy(config.options.filetypes), config.options.pandoc_filetypes or {})
  vim.api.nvim_create_autocmd("FileType", {
    group = group,
    pattern = fts,
    callback = function(ev)
      attach(ev.buf)
    end,
  })
  -- buffers already open when setup() runs (lazy loading on ft)
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(b) and vim.tbl_contains(fts, vim.bo[b].filetype) then
      attach(b)
    end
  end
  vim.api.nvim_create_autocmd("WinClosed", {
    group = group,
    callback = function(ev)
      local s = ui().state
      if s.win and tonumber(ev.match) == s.win then
        s.win = nil
      end
    end,
  })
end

M._state = state
return M
