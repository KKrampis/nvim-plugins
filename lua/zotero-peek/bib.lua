-- Minimal BibTeX/BibLaTeX reader, used to resolve keys Zotero does not know
-- directly and as a fallback when an entry is not in Zotero at all.
local util = require("zotero-peek.util")

local M = {}
local cache = {} -- path -> { stamp = ..., entries = ... }

local function matching(text, open_pos)
  local depth, i = 0, open_pos
  while true do
    local p = text:find("[{}]", i)
    if not p then
      return nil
    end
    if text:sub(p, p) == "{" then
      depth = depth + 1
    else
      depth = depth - 1
      if depth == 0 then
        return p
      end
    end
    i = p + 1
  end
end

local function clean(v)
  v = v:gsub("\\%a+%s*{", "{") -- \textit{x} -> {x}
  v = v:gsub("\\(.)", "%1"):gsub("[{}]", ""):gsub("%s+", " ")
  return vim.trim(v)
end

local function parse_fields(body)
  local fields, pos = {}, 1
  while pos <= #body do
    local s, e, name = body:find("^[%s,]*([%w_%-]+)%s*=%s*", pos)
    if not s then
      break
    end
    name = name:lower()
    pos = e + 1
    local c = body:sub(pos, pos)
    local value
    if c == "{" then
      local close = matching(body, pos) or #body
      value = body:sub(pos + 1, close - 1)
      pos = close + 1
    elseif c == '"' then
      local close = body:find('"', pos + 1, true) or #body
      value = body:sub(pos + 1, close - 1)
      pos = close + 1
    else
      local s2, e2 = body:find("^[^,]+", pos)
      value = s2 and body:sub(s2, e2) or ""
      pos = (e2 or pos) + 1
    end
    -- concatenation with # is rare in exported libraries; keep the first part
    fields[name] = clean(value)
  end
  return fields
end

function M.parse(text)
  local entries, pos = {}, 1
  while true do
    local s, e, typ = text:find("@(%a+)%s*{", pos)
    if not s then
      break
    end
    local close = matching(text, e)
    if not close then
      break
    end
    typ = typ:lower()
    if typ ~= "comment" and typ ~= "string" and typ ~= "preamble" then
      local body = text:sub(e + 1, close - 1)
      local key, rest = body:match("^%s*([^,%s]+)%s*,(.*)$")
      if key then
        local f = parse_fields(rest)
        f._type = typ
        f._key = key
        entries[key] = f
      end
    end
    pos = close + 1
  end
  return entries
end

function M.load(path)
  local m = util.mtime(path)
  if not m then
    return {}
  end
  local c = cache[path]
  if c and c.stamp == m then
    return c.entries
  end
  local entries = M.parse(util.read_file(path) or "")
  cache[path] = { stamp = m, entries = entries }
  return entries
end

--- .bib files for a buffer: config.bib_files + \bibliography{} + \addbibresource{}.
function M.files_for(buf)
  local cfg = require("zotero-peek.config").options
  local files = {}
  for _, f in ipairs(cfg.bib_files or {}) do
    table.insert(files, vim.fn.expand(f))
  end
  if buf and vim.api.nvim_buf_is_valid(buf) then
    local dir = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(buf), ":p:h")
    local lines = vim.api.nvim_buf_get_lines(buf, 0, math.min(vim.api.nvim_buf_line_count(buf), 2000), false)
    for _, l in ipairs(lines) do
      local args = {
        l:match("^[^%%]*\\bibliography%s*{([^}]*)}") or "",
        l:match("^[^%%]*\\addbibresource%s*%b[]%s*{([^}]*)}") or "",
        l:match("^[^%%]*\\addbibresource%s*{([^}]*)}") or "",
      }
      for _, arg in ipairs(args) do
        for name in arg:gmatch("[^,]+") do
          name = vim.trim(name)
          if not name:match("%.bib$") then
            name = name .. ".bib"
          end
          if not name:match("^/") and not name:match("^%a:") then
            name = dir .. "/" .. name
          end
          table.insert(files, name)
        end
      end
    end
  end
  return files
end

function M.lookup(key, buf)
  for _, f in ipairs(M.files_for(buf)) do
    local e = M.load(f)[key]
    if e then
      return e
    end
  end
end

return M
