-- Read-only access to the local Zotero database (and Better BibTeX keys).
local config = require("zotero-peek.config")
local util = require("zotero-peek.util")

local M = {}

local state = {
  dir = nil, -- resolved Zotero data dir
  base_dir = nil, -- resolved base dir for linked attachments
  db = nil, -- what sqlite3 opens: an immutable URI or a private copy
  bbt = nil, -- same for better-bibtex.sqlite
  db_stamp = nil, -- mtime/size of the originals when last read
  copy_mode = false,
  index = nil,
  items = {}, -- itemID -> item details cache
  last_check = 0,
}

-- ---------------------------------------------------------------- discovery

local function profile_prefs()
  local home = vim.fn.expand("~")
  local globs = {
    home .. "/.zotero/zotero/*/prefs.js",
    home .. "/.var/app/org.zotero.Zotero/.zotero/zotero/*/prefs.js", -- flatpak
    home .. "/Library/Application Support/Zotero/Profiles/*/prefs.js", -- macOS
  }
  if vim.env.APPDATA then
    table.insert(globs, (vim.env.APPDATA:gsub("\\", "/")) .. "/Zotero/Zotero/Profiles/*/prefs.js")
  end
  local found = {}
  for _, g in ipairs(globs) do
    for _, f in ipairs(vim.fn.glob(g, true, true)) do
      table.insert(found, f)
    end
  end
  return found
end

local function read_pref(name)
  for _, f in ipairs(profile_prefs()) do
    local text = util.read_file(f) or ""
    local v = text:match('user_pref%("' .. vim.pesc(name) .. '",%s*"(.-)"%);')
    if v and v ~= "" then
      return (v:gsub("\\\\", "\\"))
    end
  end
end

function M.data_dir()
  if state.dir then
    return state.dir
  end
  local cands = {}
  if config.options.zotero_dir then
    table.insert(cands, vim.fn.expand(config.options.zotero_dir))
  end
  if vim.env.ZOTERO_DIR then
    table.insert(cands, vim.fn.expand(vim.env.ZOTERO_DIR))
  end
  local pref = read_pref("extensions.zotero.dataDir")
  if pref then
    table.insert(cands, pref)
  end
  table.insert(cands, vim.fn.expand("~/Zotero"))
  table.insert(cands, vim.fn.expand("~/zotero"))
  for _, d in ipairs(cands) do
    if util.exists(d .. "/zotero.sqlite") then
      state.dir = d
      return d
    end
  end
  return nil, "zotero.sqlite not found (tried: " .. table.concat(cands, ", ") .. "). Set `zotero_dir`."
end

function M.base_dir()
  if state.base_dir == nil then
    local b = config.options.attachments_base_dir
    b = b and vim.fn.expand(b) or read_pref("extensions.zotero.baseAttachmentPath")
    state.base_dir = b or false
  end
  return state.base_dir or nil
end

-- ---------------------------------------------------------------- sqlite

local function stamp_of(path)
  local m, size = util.mtime(path)
  return m and (m .. ":" .. size) or nil
end

local function copy_file(src, dst)
  vim.fn.mkdir(vim.fn.fnamemodify(dst, ":h"), "p")
  local tmp = dst .. ".tmp"
  if not util.uv.fs_copyfile(src, tmp) then
    return false
  end
  util.uv.fs_rename(tmp, dst)
  return true
end

--- SQLite URI that reads a database without taking any lock. Zotero holds an
--- exclusive lock on zotero.sqlite while it runs; immutable=1 skips locking.
local function immutable_uri(path)
  path = path:gsub("\\", "/")
  local enc = path:gsub("%%", "%%25"):gsub("%?", "%%3f"):gsub("#", "%%23"):gsub(" ", "%%20")
  if enc:match("^%a:") then
    enc = "/" .. enc
  end
  return "file:" .. enc .. "?immutable=1"
end

--- Paths (or URIs) the queries run against, refreshed when Zotero writes.
--- Returns true if the database changed since the last call.
local function sync_db()
  local dir, err = M.data_dir()
  if not dir then
    return nil, err
  end
  local now = util.uv.now()
  if state.db and now - state.last_check < 1000 then
    return false
  end
  state.last_check = now
  local src, bbt = dir .. "/zotero.sqlite", dir .. "/better-bibtex.sqlite"
  local stamp = (stamp_of(src) or "") .. "|" .. (stamp_of(bbt) or "")
  local changed = stamp ~= state.db_stamp
  if not changed and state.db then
    return false
  end
  state.db_stamp = stamp
  state.index = nil
  state.items = {}
  if state.copy_mode or config.options.copy_db then
    -- fallback: private copies in the cache dir
    local cache = config.options.cache_dir
    copy_file(src, cache .. "/zotero.sqlite")
    state.db = cache .. "/zotero.sqlite"
    state.bbt = nil
    if util.exists(bbt) and copy_file(bbt, cache .. "/better-bibtex.sqlite") then
      state.bbt = cache .. "/better-bibtex.sqlite"
    end
  else
    state.db = immutable_uri(src)
    state.bbt = util.exists(bbt) and immutable_uri(bbt) or nil
  end
  return true
end

local function query(db, sql)
  local ok, out = util.run_sync({ config.options.sqlite3, "-readonly", "-json", db, sql })
  if not ok then
    return nil, vim.trim(out)
  end
  if out:match("^%s*$") then
    return {}
  end
  local dok, rows = pcall(vim.json.decode, out)
  if not dok then
    return nil, "could not parse sqlite3 output (sqlite3 >= 3.33 with -json is required)"
  end
  return rows
end
M.query = query

local function zq(sql)
  local _, err = sync_db()
  if err then
    return nil, err
  end
  local rows, qerr = query(state.db, sql)
  if not rows and not state.copy_mode and qerr and not qerr:match("no such") then
    -- e.g. Zotero was writing while we read: retry on a private copy
    state.copy_mode = true
    state.db = nil
    state.db_stamp = nil
    sync_db()
    rows, qerr = query(state.db, sql)
  end
  return rows, qerr
end

-- Zotero 5+ stores field names in fieldsCombined (base + custom fields).
local FIELDS_TABLE = "fieldsCombined"
local function zq_fields(sql)
  local rows, err = zq(sql:gsub("FIELDS", FIELDS_TABLE))
  if not rows and FIELDS_TABLE == "fieldsCombined" and err and err:match("no such table") then
    FIELDS_TABLE = "fields"
    rows, err = zq(sql:gsub("FIELDS", FIELDS_TABLE))
  end
  return rows, err
end

-- ---------------------------------------------------------------- index

local function norm_title(s)
  if not s then
    return nil
  end
  s = s:lower():gsub("<[^>]+>", ""):gsub("[^%w]", "")
  if #s < 8 then
    return nil
  end
  return s
end
M.norm_title = norm_title

local function norm_doi(s)
  if not s then
    return nil
  end
  s = vim.trim(s:lower()):gsub("^https?://[^/]*doi%.org/", ""):gsub("^doi:%s*", "")
  return s ~= "" and s or nil
end
M.norm_doi = norm_doi

local function load_bbt(index)
  local db = state.bbt
  if not db then
    return 0
  end
  local n = 0
  -- Better BibTeX >= 6.7: a plain `citationkey` table.
  local rows = query(db, "SELECT * FROM citationkey")
  if rows then
    for _, r in ipairs(rows) do
      local key = util.nn(r.citationKey) or util.nn(r.citekey)
      local id
      if util.nn(r.itemKey) then
        id = index.by_zkey[r.itemKey] -- nil for deleted items, notes, ...
      else
        id = util.nn(r.itemID)
      end
      if key and id then
        index.by_citekey[key] = id
        n = n + 1
      end
    end
    return n
  end
  -- Older Better BibTeX: a JSON blob in the "better-bibtex" table.
  rows = query(db, [[SELECT data FROM "better-bibtex" WHERE name = 'better-bibtex.citekey']])
  if rows and rows[1] then
    local ok, blob = pcall(vim.json.decode, rows[1].data)
    if ok and type(blob) == "table" then
      for _, r in ipairs(blob.data or {}) do
        local key, id = util.nn(r.citekey), util.nn(r.itemID)
        if key and id then
          index.by_citekey[key] = id
          n = n + 1
        end
      end
    end
  end
  return n
end

function M.index()
  local _, err = sync_db()
  if err then
    return nil, err
  end
  if state.index then
    return state.index
  end
  local rows, qerr = zq_fields([[
    SELECT i.itemID AS id, i.key AS zkey, f.fieldName AS field, v.value AS value
    FROM items i
    JOIN itemTypes t ON t.itemTypeID = i.itemTypeID
    LEFT JOIN itemData d ON d.itemID = i.itemID
    LEFT JOIN FIELDS f ON f.fieldID = d.fieldID
    LEFT JOIN itemDataValues v ON v.valueID = d.valueID
    WHERE t.typeName NOT IN ('attachment', 'note', 'annotation')
      AND i.itemID NOT IN (SELECT itemID FROM deletedItems)
      AND (f.fieldName IS NULL OR f.fieldName IN ('title', 'DOI', 'extra', 'citationKey'))
  ]])
  if not rows then
    return nil, qerr
  end
  local index = { by_citekey = {}, by_zkey = {}, by_doi = {}, by_title = {}, count = 0 }
  for _, r in ipairs(rows) do
    local id, field, value = r.id, util.nn(r.field), util.nn(r.value)
    if not index.by_zkey[r.zkey] then
      index.by_zkey[r.zkey] = id
      index.count = index.count + 1
    end
    if value then
      if field == "title" then
        local t = norm_title(value)
        if t then
          index.by_title[t] = id
        end
      elseif field == "DOI" then
        local d = norm_doi(value)
        if d then
          index.by_doi[d] = id
        end
      elseif field == "citationKey" then
        index.by_citekey[vim.trim(value)] = id
      elseif field == "extra" then
        for line in value:gmatch("[^\n]+") do
          local k = line:match("^%s*[Cc]itation [Kk]ey:%s*(%S+)") or line:match("^%s*bibtex:%s*(%S+)")
          if k then
            index.by_citekey[k] = id
          end
        end
      end
    end
  end
  index.bbt = load_bbt(index)
  state.index = index
  return index
end

--- Find the Zotero itemID for a citekey (Better BibTeX key, native citation
--- key, "Citation Key:" in Extra, or a raw 8-character Zotero item key).
function M.find(key)
  local index, err = M.index()
  if not index then
    return nil, err
  end
  return index.by_citekey[key] or index.by_zkey[key]
end

function M.find_by(doi, title)
  local index = M.index()
  if not index then
    return nil
  end
  local d = norm_doi(doi)
  if d and index.by_doi[d] then
    return index.by_doi[d]
  end
  local t = norm_title(title)
  return t and index.by_title[t] or nil
end

function M.citekeys()
  local index = M.index()
  return index and vim.tbl_keys(index.by_citekey) or {}
end

-- ---------------------------------------------------------------- items

local function resolve_path(att)
  local p = att.path
  local storage = M.data_dir() .. "/storage/" .. att.key
  if not p then
    return nil, storage
  end
  if p:sub(1, 8) == "storage:" then
    return storage .. "/" .. p:sub(9), storage
  end
  if p:sub(1, 12) == "attachments:" then
    local base = M.base_dir()
    if not base then
      return nil, storage
    end
    return base .. "/" .. p:sub(13), storage
  end
  return p, storage
end

function M.get_item(id)
  local _, err = sync_db()
  if err then
    return nil, err
  end
  if state.items[id] then
    return state.items[id]
  end
  id = math.floor(tonumber(id))

  local head = zq(([[
    SELECT i.key AS key, t.typeName AS type, i.libraryID AS libraryID
    FROM items i JOIN itemTypes t ON t.itemTypeID = i.itemTypeID WHERE i.itemID = %d
  ]]):format(id))
  if not head or not head[1] then
    return nil, "item " .. id .. " not found"
  end
  local item = {
    id = id,
    key = head[1].key,
    type = head[1].type,
    libraryID = head[1].libraryID,
    fields = {},
    creators = {},
    attachments = {},
    notes = {},
    tags = {},
  }

  for _, r in ipairs(zq_fields(([[
    SELECT f.fieldName AS field, v.value AS value FROM itemData d
    JOIN FIELDS f ON f.fieldID = d.fieldID
    JOIN itemDataValues v ON v.valueID = d.valueID
    WHERE d.itemID = %d
  ]]):format(id)) or {}) do
    item.fields[r.field] = util.nn(r.value)
  end

  for _, r in ipairs(zq(([[
    SELECT c.firstName AS first, c.lastName AS last, c.fieldMode AS mode, ct.creatorType AS role
    FROM itemCreators ic
    JOIN creators c ON c.creatorID = ic.creatorID
    JOIN creatorTypes ct ON ct.creatorTypeID = ic.creatorTypeID
    WHERE ic.itemID = %d ORDER BY ic.orderIndex
  ]]):format(id)) or {}) do
    table.insert(item.creators, {
      first = util.nn(r.first),
      last = util.nn(r.last),
      single = util.nn(r.mode) == 1,
      role = util.nn(r.role),
    })
  end

  for _, r in ipairs(zq_fields(([[
    SELECT i.itemID AS id, i.key AS key, a.contentType AS contentType, a.path AS path,
           a.linkMode AS linkMode,
           (SELECT v.value FROM itemData d JOIN FIELDS f ON f.fieldID = d.fieldID
              JOIN itemDataValues v ON v.valueID = d.valueID
              WHERE d.itemID = i.itemID AND f.fieldName = 'title') AS title,
           (SELECT v.value FROM itemData d JOIN FIELDS f ON f.fieldID = d.fieldID
              JOIN itemDataValues v ON v.valueID = d.valueID
              WHERE d.itemID = i.itemID AND f.fieldName = 'url') AS url
    FROM itemAttachments a JOIN items i ON i.itemID = a.itemID
    WHERE a.parentItemID = %d AND i.itemID NOT IN (SELECT itemID FROM deletedItems)
    ORDER BY i.dateAdded
  ]]):format(id)) or {}) do
    local att = {
      id = r.id,
      key = r.key,
      contentType = util.nn(r.contentType) or "",
      path = util.nn(r.path),
      linkMode = util.nn(r.linkMode),
      title = util.nn(r.title),
      url = util.nn(r.url),
    }
    att.file, att.storage = resolve_path(att)
    att.ft_cache = att.storage .. "/.zotero-ft-cache"
    table.insert(item.attachments, att)
  end

  for _, r in ipairs(zq(([[
    SELECT n.note AS note FROM itemNotes n JOIN items i ON i.itemID = n.itemID
    WHERE n.parentItemID = %d AND i.itemID NOT IN (SELECT itemID FROM deletedItems)
    ORDER BY i.dateAdded
  ]]):format(id)) or {}) do
    if util.nn(r.note) then
      table.insert(item.notes, r.note)
    end
  end

  for _, r in ipairs(zq(([[
    SELECT t.name AS name FROM itemTags it JOIN tags t ON t.tagID = it.tagID
    WHERE it.itemID = %d ORDER BY t.name
  ]]):format(id)) or {}) do
    table.insert(item.tags, r.name)
  end

  state.items[id] = item
  return item
end

function M.reset()
  state.dir = nil
  state.base_dir = nil
  state.index = nil
  state.items = {}
  state.db = nil
  state.bbt = nil
  state.db_stamp = nil
  state.copy_mode = false
  state.last_check = 0
  FIELDS_TABLE = "fieldsCombined"
end

M._state = state
return M
