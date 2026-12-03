-- Plain text (pdftotext / Zotero full-text cache) and HTML -> Markdown.
local M = {}

-- ------------------------------------------------------------------ helpers

local LIGATURES = {
  ["ﬀ"] = "ff",
  ["ﬁ"] = "fi",
  ["ﬂ"] = "fl",
  ["ﬃ"] = "ffi",
  ["ﬄ"] = "ffl",
  ["ﬅ"] = "ft",
  ["ﬆ"] = "st",
  ["\u{00AD}"] = "", -- soft hyphen
  ["\u{00A0}"] = " ",
}

local function fix_chars(s)
  for k, v in pairs(LIGATURES) do
    s = s:gsub(k, v)
  end
  return s
end

local ENTITIES = {
  amp = "&",
  lt = "<",
  gt = ">",
  quot = '"',
  apos = "'",
  nbsp = " ",
  ndash = "–",
  mdash = "—",
  hellip = "…",
  lsquo = "‘",
  rsquo = "’",
  ldquo = "“",
  rdquo = "”",
  laquo = "«",
  raquo = "»",
  copy = "©",
  reg = "®",
  deg = "°",
  times = "×",
  middot = "·",
  bull = "•",
  shy = "",
}

function M.decode_entities(s)
  s = s:gsub("&#[xX](%x+);", function(h)
    return vim.fn.nr2char(tonumber(h, 16))
  end)
  s = s:gsub("&#(%d+);", function(d)
    return vim.fn.nr2char(tonumber(d))
  end)
  s = s:gsub("&(%a+);", function(name)
    return ENTITIES[name] or ENTITIES[name:lower()] or ("&" .. name .. ";")
  end)
  return s
end

--- Shift Markdown ATX headings by `by` levels (outside code fences).
function M.demote(lines, by)
  if by == 0 then
    return lines
  end
  local fence = false
  for i, l in ipairs(lines) do
    if l:match("^%s*```") or l:match("^%s*~~~") then
      fence = not fence
    elseif not fence and l:match("^#+%s") then
      local hashes = l:match("^(#+)")
      local n = math.min(#hashes + by, 6)
      lines[i] = string.rep("#", n) .. l:sub(#hashes + 1)
    end
  end
  return lines
end

-- ---------------------------------------------------------- text -> markdown

local KNOWN_HEADINGS = {}
for _, h in ipairs({
  "abstract",
  "summary",
  "keywords",
  "key words",
  "introduction",
  "background",
  "related work",
  "related works",
  "preliminaries",
  "method",
  "methods",
  "methodology",
  "materials and methods",
  "material and methods",
  "methods and materials",
  "experimental",
  "experiments",
  "experimental setup",
  "results",
  "results and discussion",
  "evaluation",
  "discussion",
  "conclusion",
  "conclusions",
  "concluding remarks",
  "limitations",
  "future work",
  "acknowledgment",
  "acknowledgments",
  "acknowledgement",
  "acknowledgements",
  "funding",
  "author contributions",
  "competing interests",
  "conflict of interest",
  "conflicts of interest",
  "data availability",
  "code availability",
  "references",
  "bibliography",
  "literature cited",
  "appendix",
  "appendices",
  "supplementary material",
  "supplementary information",
  "supporting information",
}) do
  KNOWN_HEADINGS[h] = true
end

local function word_count(s)
  local n = 0
  for _ in s:gmatch("%S+") do
    n = n + 1
  end
  return n
end

--- Returns a heading level (2..4) if the line looks like a section heading.
function M.heading_level(line)
  local l = vim.trim(line)
  if #l < 3 or #l > 90 or word_count(l) > 14 then
    return nil
  end
  if l:match("[%.,;:]$") and not l:match("^%d+%.$") then
    return nil
  end
  local bare = l:lower():gsub("^[%dIVXivx%.]+%s+", ""):gsub("[^%a ]", ""):gsub("%s+", " ")
  bare = vim.trim(bare)
  if KNOWN_HEADINGS[bare] then
    return 2
  end
  -- 1 Introduction / 2.3 Results / 3.1.2 Ablations
  local num = l:match("^(%d+[%.%d]*)%.?%s+%u")
  if num and not l:match("^%d+%s+%d") then
    local depth = select(2, num:gsub("%.%d", ""))
    if tonumber(num:match("^%d+")) <= 30 then
      return math.min(2 + depth, 4)
    end
  end
  -- II. METHODS / A. Datasets
  if l:match("^[IVX]+%.%s+%u") then
    return 2
  end
  -- SHORT ALL CAPS LINES
  local letters = l:gsub("[^%a]", "")
  if #letters >= 4 and letters == letters:upper() and word_count(l) <= 8 and not l:match("%d%d%d") then
    return 2
  end
  return nil
end

local BULLETS = { "•", "◦", "▪", "‣", "●", "○", "■", "□", "–" }

local function bullet_rest(line)
  for _, b in ipairs(BULLETS) do
    if line:sub(1, #b) == b then
      local rest = line:sub(#b + 1)
      if rest:match("^%s") then
        return vim.trim(rest)
      end
    end
  end
  return nil
end

local function escape_md(line)
  line = line:gsub("^(#)", "\\%1")
  line = line:gsub("^([%+%-%*])(%s)", "\\%1%2")
  line = line:gsub("^(>)", "\\%1")
  line = line:gsub("^(%d+)%.(%s)", "%1\\.%2")
  line = line:gsub("<", "&lt;")
  return line
end

local function strip_running(pages)
  -- Running headers/footers: short lines that (ignoring digits) repeat on most
  -- pages. pdftotext puts them anywhere in a page's text, so look everywhere.
  if #pages < 2 then
    return pages
  end
  local counts, total = {}, {}
  local function sig(s)
    return (vim.trim(s):gsub("%d+", "#"))
  end
  local function candidate(s)
    return #s >= 4 and #s <= 120 and word_count(s) >= 2
  end
  for _, p in ipairs(pages) do
    local seen = {}
    for _, l in ipairs(p) do
      local s = sig(l)
      if candidate(s) then
        total[s] = (total[s] or 0) + 1
      end
      if candidate(s) and not seen[s] then
        seen[s] = true
        counts[s] = (counts[s] or 0) + 1
      end
    end
  end
  local threshold = #pages <= 3 and #pages or math.max(3, math.ceil(#pages * 0.6))
  local out = {}
  for _, p in ipairs(pages) do
    local np = {}
    for _, l in ipairs(p) do
      local s = sig(l)
      -- body text that merely repeats shows up several times per page
      local running = candidate(s) and (counts[s] or 0) >= threshold and total[s] <= #pages * 1.5
      if not running and not l:match("^%s*%d+%s*$") then
        table.insert(np, l)
      end
    end
    table.insert(out, np)
  end
  return out
end

--- Convert extracted PDF text into Markdown.
---@param text string
---@param opts? { base_level?: integer, strip_headers?: boolean, page_markers?: boolean }
---@return string[] lines
function M.text_to_markdown(text, opts)
  opts = opts or {}
  local base = (opts.base_level or 2) - 2
  text = fix_chars(text:gsub("\r\n?", "\n"))

  local pages = {}
  for _, p in ipairs(vim.split(text, "\f", { plain = true })) do
    table.insert(pages, vim.split(p, "\n", { plain = true }))
  end
  while #pages > 1 and vim.trim(table.concat(pages[#pages], "")) == "" do
    table.remove(pages)
  end
  if opts.strip_headers ~= false then
    pages = strip_running(pages)
  end

  local out = {}
  local para = nil -- current paragraph text
  local list_item = false

  local function flush()
    if para and vim.trim(para) ~= "" then
      if list_item then
        if #out > 0 and out[#out] ~= "" and not out[#out]:match("^%- ") then
          table.insert(out, "")
        end
        table.insert(out, "- " .. para)
      else
        if #out > 0 and out[#out] ~= "" then
          table.insert(out, "")
        end
        table.insert(out, escape_md(para))
        table.insert(out, "")
      end
    end
    para, list_item = nil, false
  end

  local function heading(level, l)
    flush()
    if #out > 0 and out[#out] ~= "" then
      table.insert(out, "")
    end
    table.insert(out, string.rep("#", math.min(level + base, 6)) .. " " .. vim.trim(l):gsub("%s+", " "))
    table.insert(out, "")
  end

  for pi, page in ipairs(pages) do
    if opts.page_markers and pi > 1 then
      flush()
      table.insert(out, "")
      table.insert(out, ("*— page %d —*"):format(pi))
      table.insert(out, "")
    end
    for li, raw in ipairs(page) do
      local l = raw:gsub("%s+$", "")
      local trimmed = vim.trim(l)
      if trimmed == "" then
        flush()
      else
        local prev = vim.trim(page[li - 1] or "")
        local nxt = vim.trim(page[li + 1] or "")
        local lvl = M.heading_level(trimmed)
        local is_heading = false
        if lvl then
          local known = KNOWN_HEADINGS[trimmed:lower():gsub("[^%a ]", ""):gsub("%s+", " ")]
          local starts_block = para == nil or prev == "" or prev:match("[%.%?!:]$") ~= nil
          local ends_block = nxt == "" or nxt:match("^[%u%d\"“(%[]") ~= nil
          if known then
            is_heading = starts_block or ends_block
          elseif para == nil or prev == "" then
            is_heading = ends_block
          else
            is_heading = starts_block and ends_block and word_count(trimmed) <= 8
          end
        end
        if is_heading then
          heading(lvl, trimmed)
        else
          local b = bullet_rest(trimmed)
          if b then
            flush()
            para, list_item = b, true
          elseif para == nil then
            para = trimmed
          elseif trimmed:match("^%[%d+%]") then
            -- numbered reference entries: one paragraph each
            flush()
            para = trimmed
          elseif para:match("%a%-$") and trimmed:match("^%l") then
            para = para:sub(1, -2) .. trimmed -- de-hyphenate
          else
            para = para .. " " .. trimmed
          end
        end
      end
    end
    -- Paragraphs that run across a page break are joined, unless the page
    -- ended a sentence.
    if para and para:match("[%.%?!:]$") then
      flush()
    end
  end
  flush()

  -- collapse blank runs
  local res, blank = {}, true
  for _, l in ipairs(out) do
    if l == "" then
      if not blank then
        table.insert(res, l)
      end
      blank = true
    else
      table.insert(res, l)
      blank = false
    end
  end
  while res[#res] == "" do
    table.remove(res)
  end
  return res
end

-- ---------------------------------------------------------- html -> markdown

local function strip_tags(s)
  return (s:gsub("<[^>]*>", ""))
end

local function inline(s)
  s = s:gsub("<br%s*/?>", "\n")
  s = s:gsub("<(strong)[^>]*>(.-)</strong>", "**%2**")
  s = s:gsub("<(b)>(.-)</b>", "**%2**")
  s = s:gsub("<b%s[^>]*>(.-)</b>", "**%1**")
  s = s:gsub("<em[^>]*>(.-)</em>", "*%1*")
  s = s:gsub("<i>(.-)</i>", "*%1*")
  s = s:gsub("<i%s[^>]*>(.-)</i>", "*%1*")
  s = s:gsub("<code[^>]*>(.-)</code>", "`%1`")
  s = s:gsub("<sup[^>]*>(.-)</sup>", "^%1^")
  s = s:gsub("<sub[^>]*>(.-)</sub>", "~%1~")
  s = s:gsub("<a%s[^>]-href%s*=%s*[\"']([^\"']*)[\"'][^>]*>(.-)</a>", function(href, text)
    text = vim.trim(strip_tags(text))
    if text == "" then
      return ""
    end
    if href == "" or href:match("^#") or href:match("^javascript:") then
      return text
    end
    return "[" .. text .. "](" .. href .. ")"
  end)
  s = s:gsub("<img%s[^>]-alt%s*=%s*[\"']([^\"']+)[\"'][^>]*>", "*[image: %1]*")
  return s
end

--- Built-in HTML -> Markdown converter (used when pandoc is not installed).
---@param html string
---@param opts? { base_level?: integer }
---@return string[] lines
function M.html_to_markdown(html, opts)
  opts = opts or {}
  local s = html:gsub("\r\n?", "\n")
  -- normalise tag-name case
  s = s:gsub("<(/?)(%a[%w]*)", function(slash, tag)
    return "<" .. slash .. tag:lower()
  end)
  s = s:gsub("<!%-%-.-%-%->", "")
  for _, tag in ipairs({ "script", "style", "head", "noscript", "svg", "nav", "footer", "button", "form", "math" }) do
    s = s:gsub("<" .. tag .. "[%s>].-</" .. tag .. ">", "")
  end

  -- protect <pre> blocks
  local pres = {}
  s = s:gsub("<pre[^>]*>(.-)</pre>", function(code)
    table.insert(pres, M.decode_entities(strip_tags(code)))
    return "\1PRE" .. #pres .. "\1"
  end)

  s = s:gsub("%s+", " ")
  s = s:gsub("\1PRE(%d+)\1", "\n\n\1PRE%1\1\n\n")
  s = inline(s)

  for n = 1, 6 do
    s = s:gsub("<h" .. n .. "[^>]*>(.-)</h" .. n .. ">", function(inner)
      local text = vim.trim(strip_tags(inner))
      if text == "" then
        return "\n\n"
      end
      return "\n\n" .. string.rep("#", n) .. " " .. text .. "\n\n"
    end)
  end
  s = s:gsub("<blockquote[^>]*>(.-)</blockquote>", function(inner)
    local text = vim.trim(strip_tags(inner:gsub("</?p[^>]*>", "\n")))
    return "\n\n> " .. text:gsub("\n+", "\n> ") .. "\n\n"
  end)
  s = s:gsub("<li[^>]*>", "\n- ")
  s = s:gsub("</li>", "")
  s = s:gsub("</?[ou]l[^>]*>", "\n\n")
  s = s:gsub("<hr[^>]*>", "\n\n---\n\n")
  s = s:gsub("<t[dh]>", " | ")
  s = s:gsub("<t[dh]%s[^>]*>", " | ")
  s = s:gsub("</?tr[^>]*>", "\n")
  for _, tag in ipairs({ "p", "div", "section", "article", "table", "thead", "tbody", "figure", "figcaption", "header", "main", "aside", "dl", "dt", "dd", "caption" }) do
    s = s:gsub("</?" .. tag .. "[^>]*>", "\n\n")
  end
  s = strip_tags(s)
  s = M.decode_entities(s)

  local lines = {}
  for _, l in ipairs(vim.split(s, "\n", { plain = true })) do
    l = vim.trim(l)
    local idx = l:match("^\1PRE(%d+)\1$")
    if idx then
      table.insert(lines, "")
      table.insert(lines, "```")
      vim.list_extend(lines, vim.split(pres[tonumber(idx)], "\n", { plain = true }))
      table.insert(lines, "```")
      table.insert(lines, "")
    elseif l ~= "|" then
      table.insert(lines, (l:gsub("%s+", " ")))
    end
  end

  local res, blank = {}, true
  for _, l in ipairs(lines) do
    if l == "" then
      if not blank then
        table.insert(res, "")
      end
      blank = true
    else
      table.insert(res, l)
      blank = false
    end
  end
  while res[#res] == "" do
    table.remove(res)
  end
  return M.demote(res, (opts.base_level or 1) - 1)
end

--- True if the string looks like HTML (Zotero notes, some abstracts).
function M.is_html(s)
  return s:match("<%a[^>]*>") ~= nil and (s:match("</%a+>") ~= nil or s:match("<br") ~= nil)
end

return M
