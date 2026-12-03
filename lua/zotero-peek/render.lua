-- Turn a Zotero item (or a .bib entry) into Markdown lines for the preview.
local config = require("zotero-peek.config")
local convert = require("zotero-peek.convert")

local M = {}

M.FULLTEXT_MARKER = "*Extracting full text…*"
M.NOTES_MARKER = "*Converting notes…*"

local CONTAINER_FIELDS = {
  "publicationTitle",
  "proceedingsTitle",
  "bookTitle",
  "websiteTitle",
  "blogTitle",
  "forumTitle",
  "programTitle",
  "encyclopediaTitle",
  "dictionaryTitle",
  "repository",
  "university",
  "institution",
  "publisher",
}

local function creator_name(c)
  if c.single or not c.first or c.first == "" then
    return c.last or ""
  end
  return c.first .. " " .. (c.last or "")
end

--- Normalise a Zotero item into a flat record.
function M.from_zotero(item, citekey)
  local f = item.fields
  local authors, editors = {}, {}
  for _, c in ipairs(item.creators) do
    if c.role == "editor" or c.role == "seriesEditor" then
      table.insert(editors, creator_name(c))
    else
      table.insert(authors, creator_name(c))
    end
  end
  local container
  for _, k in ipairs(CONTAINER_FIELDS) do
    if f[k] and f[k] ~= "" then
      container = f[k]
      break
    end
  end
  return {
    source = "zotero",
    citekey = citekey,
    type = item.type,
    title = f.title or f.caseName or f.nameOfAct or f.subject or "(untitled)",
    authors = authors,
    editors = editors,
    year = (f.date or ""):match("%d%d%d%d"),
    date = f.date,
    container = container,
    volume = f.volume,
    issue = f.issue,
    pages = f.pages,
    doi = f.DOI,
    url = f.url,
    abstract = f.abstractNote,
    tags = item.tags,
    notes = item.notes,
    zotero_key = item.key,
    item = item,
  }
end

--- Normalise a .bib entry (for keys that are not in Zotero).
function M.from_bib(e)
  local authors = {}
  for a in ((e.author or "") .. " and "):gmatch("(.-)%s+and%s+") do
    local last, first = a:match("^%s*(.-)%s*,%s*(.-)%s*$")
    table.insert(authors, last and (first .. " " .. last) or vim.trim(a))
  end
  return {
    source = "bib",
    citekey = e._key,
    type = e._type,
    title = e.title or "(untitled)",
    authors = authors,
    editors = {},
    year = e.year or (e.date or ""):match("%d%d%d%d"),
    container = e.journal or e.journaltitle or e.booktitle or e.publisher,
    volume = e.volume,
    issue = e.number,
    pages = e.pages,
    doi = e.doi,
    url = e.url,
    abstract = e.abstract,
    tags = {},
    notes = {},
  }
end

local function paragraphs(text)
  local out = {}
  if convert.is_html(text) then
    return convert.html_to_markdown(text, { base_level = 3 })
  end
  for _, l in ipairs(vim.split(text:gsub("\r", ""), "\n", { plain = true })) do
    table.insert(out, vim.trim(l))
  end
  return out
end

local function add(lines, ...)
  for _, l in ipairs({ ... }) do
    table.insert(lines, l)
  end
end

local function section_metadata(r, lines)
  local authors = r.authors
  if #authors > 12 then
    authors = vim.list_slice(authors, 1, 10)
    table.insert(authors, ("… (%d authors)"):format(#r.authors))
  end
  if #authors > 0 then
    add(lines, "**" .. table.concat(authors, ", ") .. "**", "")
  end
  local where = {}
  if r.container then
    table.insert(where, "*" .. r.container .. "*")
  end
  local vol = r.volume and ("vol. " .. r.volume .. (r.issue and ("(" .. r.issue .. ")") or "")) or nil
  if vol then
    table.insert(where, vol)
  end
  if r.pages then
    table.insert(where, "pp. " .. r.pages)
  end
  if r.year then
    table.insert(where, r.year)
  end
  if #where > 0 then
    add(lines, table.concat(where, " · "), "")
  end
  if #r.editors > 0 then
    add(lines, "Edited by " .. table.concat(r.editors, ", "), "")
  end
  local meta = {}
  table.insert(meta, "- **Key:** `" .. (r.citekey or "?") .. "`" .. (r.type and ("  ·  " .. r.type) or ""))
  if r.doi then
    table.insert(meta, "- **DOI:** [" .. r.doi .. "](https://doi.org/" .. r.doi .. ")")
  elseif r.url then
    table.insert(meta, "- **URL:** <" .. r.url .. ">")
  end
  if r.zotero_key then
    table.insert(meta, "- **Zotero:** [open](zotero://select/library/items/" .. r.zotero_key .. ")")
  elseif r.source == "bib" then
    table.insert(meta, "- **Source:** .bib file (not found in Zotero)")
  end
  if r.tags and #r.tags > 0 then
    table.insert(meta, "- **Tags:** " .. table.concat(r.tags, ", "))
  end
  vim.list_extend(lines, meta)
end

--- Build the preview. Returns lines and a table of async jobs keyed by marker.
function M.build(r)
  local lines = { "# " .. (r.title:gsub("%s+", " ")), "" }
  local jobs = {}
  for _, section in ipairs(config.options.sections) do
    if section == "metadata" then
      section_metadata(r, lines)
    elseif section == "abstract" then
      add(lines, "", "## Abstract", "")
      if r.abstract and vim.trim(r.abstract) ~= "" then
        vim.list_extend(lines, paragraphs(r.abstract))
      else
        add(lines, "*No abstract.*")
      end
    elseif section == "notes" and r.notes and #r.notes > 0 then
      add(lines, "", ("## Notes (%d)"):format(#r.notes), "", M.NOTES_MARKER)
      jobs[M.NOTES_MARKER] = function(cb)
        local html = table.concat(r.notes, "\n<hr/>\n")
        require("zotero-peek.fulltext").html(html, 3, cb)
      end
    elseif section == "fulltext" and config.options.fulltext.enabled then
      add(lines, "", "## Full text", "")
      if r.item then
        add(lines, M.FULLTEXT_MARKER)
        jobs[M.FULLTEXT_MARKER] = function(cb)
          require("zotero-peek.fulltext").item(r.item, 3, cb)
        end
      else
        add(lines, "*Not available: this entry is not in your Zotero library.*")
      end
    end
  end
  return lines, jobs
end

function M.not_found(key)
  return {
    "# Not found: `" .. key .. "`",
    "",
    "The key is not in your Zotero library or in any .bib file of this document.",
    "",
    "- Install **Better BibTeX** so Zotero knows your citekeys, or",
    "- put `Citation Key: " .. key .. "` in the item's *Extra* field, or",
    "- add the exported `.bib` file via `\\addbibresource{}` or the `bib_files` option.",
    "",
    "Run `:ZoteroPeekRefresh` after changing your library, and `:checkhealth zotero-peek` to debug.",
  }
end

return M
