-- Find the citation key under the cursor.
local M = {}

local function keys_in(line, s, e)
  local keys = {}
  local seg = line:sub(s, e)
  for ks, k, ke in seg:gmatch("()([^,%s]+)()") do
    table.insert(keys, { key = k, s = s + ks - 1, e = s + ke - 2 })
  end
  return keys
end

--- LaTeX: \cite, \citep, \citet, \parencite, \textcite, \autocite, \footcite,
--- \cites{a}{b}, \nocite ... with optional [..] arguments.
---@param line string
---@param col integer 1-based byte column of the cursor
---@return string|nil key, string[]|nil all_keys
function M.tex_at(line, col)
  local init = 1
  while true do
    local s, e = line:find("\\%a*[Cc]ite%a*%*?", init)
    if not s then
      return nil
    end
    local pos = e + 1
    local groups = {}
    while pos <= #line do
      local ws = line:match("^%s*", pos)
      local p = pos + #ws
      local c = line:sub(p, p)
      if c == "[" or c == "(" then
        local close = c == "[" and "]" or ")"
        local ce = line:find(close, p + 1, true)
        if not ce then
          break
        end
        pos = ce + 1
      elseif c == "{" then
        local ce = line:find("}", p + 1, true) or (#line + 1)
        table.insert(groups, { p + 1, ce - 1 })
        pos = ce + 1
      else
        break
      end
    end
    local last = groups[#groups]
    local stop = last and (last[2] + 1) or e
    if #groups > 0 and col >= s and col <= stop then
      local all, hit = {}, nil
      for _, g in ipairs(groups) do
        for _, k in ipairs(keys_in(line, g[1], g[2])) do
          table.insert(all, k.key)
          if not hit and col >= k.s and col <= k.e then
            hit = k.key
          end
        end
      end
      if not hit and #all > 0 then
        -- On the command, a comma or a brace: take the nearest key to the right.
        for _, g in ipairs(groups) do
          for _, k in ipairs(keys_in(line, g[1], g[2])) do
            if not hit and k.s >= col then
              hit = k.key
            end
          end
        end
        hit = hit or all[#all]
      end
      return hit, all
    end
    init = math.max(stop, e) + 1
  end
end

--- Pandoc markdown: @key or [@key; @other, p. 3]
function M.pandoc_at(line, col)
  for s, key, e in line:gmatch("()@([%w_][%w_:%.#%$%%&%-+%?<>~/]*)()") do
    key = key:gsub("[%.:%-]+$", "")
    local prev = s > 1 and line:sub(s - 1, s - 1) or ""
    if not prev:match("[%w_]") and col >= s and col <= s + #key then
      return key, { key }
    end
    if s > col then
      break
    end
    local _ = e
  end
end

function M.at_cursor(win)
  win = win or 0
  local buf = vim.api.nvim_win_get_buf(win)
  local cursor = vim.api.nvim_win_get_cursor(win)
  local line = vim.api.nvim_buf_get_lines(buf, cursor[1] - 1, cursor[1], false)[1] or ""
  local col = cursor[2] + 1
  local cfg = require("zotero-peek.config").options
  local ft = vim.bo[buf].filetype
  if vim.tbl_contains(cfg.pandoc_filetypes, ft) then
    local k, all = M.pandoc_at(line, col)
    if k then
      return k, all
    end
  end
  return M.tex_at(line, col)
end

return M
