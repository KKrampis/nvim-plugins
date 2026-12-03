-- Extract the full text of an item's attachments and convert it to Markdown.
local config = require("zotero-peek.config")
local util = require("zotero-peek.util")
local convert = require("zotero-peek.convert")

local M = {}

local function kind(att)
  local ct = att.contentType or ""
  local f = (att.file or att.path or ""):lower()
  if ct == "application/pdf" or f:match("%.pdf$") then
    return "pdf"
  elseif ct:match("html") or f:match("%.x?html?$") then
    return "html"
  end
  return "any"
end
M.kind = kind

local function use_pandoc()
  local p = config.options.pandoc
  if p == false then
    return false
  end
  return util.executable(p == "auto" and "pandoc" or p) and (p == "auto" and "pandoc" or p) or false
end

--- HTML -> Markdown, asynchronously (pandoc when available).
---@param html string
---@param base_level integer level of the highest heading in the output
---@param cb fun(lines: string[])
function M.html(html, base_level, cb)
  local pandoc = use_pandoc()
  if not pandoc then
    cb(convert.html_to_markdown(html, { base_level = base_level }))
    return
  end
  util.run({ pandoc, "-f", "html", "-t", "gfm-raw_html", "--wrap=none" }, html, function(ok, out)
    if not ok or vim.trim(out) == "" then
      cb(convert.html_to_markdown(html, { base_level = base_level }))
      return
    end
    local lines = vim.split(out, "\n", { plain = true })
    -- find shallowest heading and shift it to base_level
    local min = 7
    for _, l in ipairs(lines) do
      local h = l:match("^(#+)%s")
      if h and #h < min then
        min = #h
      end
    end
    if min < 7 then
      convert.demote(lines, base_level - min)
    end
    while lines[#lines] == "" do
      table.remove(lines)
    end
    cb(lines)
  end)
end

local function cache_path(att, src)
  local m, size = util.mtime(src)
  if not m then
    return nil
  end
  local tag = ("%s_%s_%s"):format(att.key, m, size):gsub("[^%w_]", "")
  return config.options.cache_dir .. "/fulltext/" .. tag .. ".md"
end

local function cached(att, src)
  local p = cache_path(att, src)
  local data = p and util.read_file(p)
  if data then
    return vim.split(data, "\n", { plain = true })
  end
end

local function store(att, src, lines)
  local p = cache_path(att, src)
  if p then
    util.write_file(p, table.concat(lines, "\n"))
  end
end

local function text_opts(base_level)
  local ft = config.options.fulltext
  return { base_level = base_level, strip_headers = ft.strip_headers, page_markers = ft.page_markers }
end

--- Extract one attachment. cb(lines|nil, source_description)
function M.attachment(att, base_level, cb)
  local ft = config.options.fulltext
  local k = kind(att)
  local has_file = att.file and util.exists(att.file)
  local has_cache = util.exists(att.ft_cache)

  if k == "pdf" and has_file and util.executable(ft.pdftotext) then
    local hit = cached(att, att.file)
    if hit then
      return cb(hit, "pdftotext")
    end
    local cmd = { ft.pdftotext, "-enc", "UTF-8" }
    if ft.max_pages then
      vim.list_extend(cmd, { "-l", tostring(ft.max_pages) })
    end
    vim.list_extend(cmd, { att.file, "-" })
    util.run(cmd, nil, function(ok, out)
      if ok and vim.trim(out) ~= "" then
        local lines = convert.text_to_markdown(out, text_opts(base_level))
        store(att, att.file, lines)
        cb(lines, "pdftotext")
      elseif has_cache then
        cb(convert.text_to_markdown(util.read_file(att.ft_cache) or "", text_opts(base_level)), "Zotero full-text index")
      else
        cb(nil, "pdftotext failed (scanned PDF without OCR?)")
      end
    end)
    return
  end

  if k == "html" and has_file then
    local hit = cached(att, att.file)
    if hit then
      return cb(hit, "snapshot")
    end
    local html = util.read_file(att.file) or ""
    M.html(html, base_level, function(lines)
      store(att, att.file, lines)
      cb(lines, "snapshot")
    end)
    return
  end

  if has_cache then
    return cb(convert.text_to_markdown(util.read_file(att.ft_cache) or "", text_opts(base_level)), "Zotero full-text index")
  end

  if k == "pdf" and has_file then
    return cb(nil, "install pdftotext (poppler-utils) or let Zotero index this PDF")
  end
  cb(nil, has_file and "no text available" or "file not found")
end

--- Candidate attachments in the configured source order.
function M.candidates(item)
  local out, seen = {}, {}
  for _, src in ipairs(config.options.fulltext.sources) do
    for _, att in ipairs(item.attachments or {}) do
      local k = kind(att)
      if not seen[att] and att.linkMode ~= 3 and (k == src or src == "any") then
        seen[att] = true
        table.insert(out, att)
      end
    end
  end
  return out
end

--- Extract full text for an item. cb(lines) with headings starting at base_level.
function M.item(item, base_level, cb)
  local cands = M.candidates(item)
  if #cands == 0 then
    return cb({ "*No attachment with text in Zotero.*" })
  end
  local all = config.options.fulltext.all_attachments
  local result, notes = {}, {}
  local i = 0
  local function next_one()
    i = i + 1
    local att = cands[i]
    if not att then
      if #result == 0 then
        local msg = { "*No full text could be extracted.*" }
        for _, n in ipairs(notes) do
          table.insert(msg, "")
          table.insert(msg, "- " .. n)
        end
        return cb(msg)
      end
      return cb(result)
    end
    local level = all and base_level + 1 or base_level
    M.attachment(att, level, function(lines, source)
      local name = att.title or vim.fn.fnamemodify(att.file or att.key, ":t")
      if lines and #lines > 0 then
        if all then
          if #result > 0 then
            table.insert(result, "")
          end
          table.insert(result, string.rep("#", math.min(base_level, 6)) .. " " .. name)
          table.insert(result, "")
        end
        table.insert(result, ("*Source: %s · %s*"):format(name, source))
        table.insert(result, "")
        vim.list_extend(result, lines)
        if not all then
          return cb(result)
        end
      else
        table.insert(notes, ("%s: %s"):format(name, source or "no text"))
      end
      next_one()
    end)
  end
  next_one()
end

return M
