local M = {}

function M.check()
  local h = vim.health
  local start = h.start or h.report_start
  local ok = h.ok or h.report_ok
  local warn = h.warn or h.report_warn
  local err = h.error or h.report_error
  local info = h.info or h.report_info

  local config = require("zotero-peek.config").options
  local util = require("zotero-peek.util")
  local zotero = require("zotero-peek.zotero")

  start("zotero-peek: required tools")
  if vim.fn.has("nvim-0.9") == 1 then
    local v = vim.version()
    ok(("Neovim %d.%d.%d"):format(v.major, v.minor, v.patch))
  else
    err("Neovim 0.9 or newer is required")
  end
  if util.executable(config.sqlite3) then
    local _, v = util.run_sync({ config.sqlite3, "--version" })
    local major, minor = v:match("^(%d+)%.(%d+)")
    if major and (tonumber(major) > 3 or tonumber(minor) >= 33) then
      ok("sqlite3 " .. v:match("^%S+"))
    else
      err("sqlite3 >= 3.33 is required (found " .. vim.trim(v) .. ")")
    end
  else
    err("`" .. config.sqlite3 .. "` not found: install sqlite3")
  end

  start("zotero-peek: Zotero library")
  local dir, derr = zotero.data_dir()
  if not dir then
    err(derr)
    return
  end
  ok("data directory: " .. dir)
  if util.exists(dir .. "/better-bibtex.sqlite") then
    ok("Better BibTeX database found")
  else
    warn("better-bibtex.sqlite not found: citekeys come only from 'Citation Key:' in Extra or from .bib files")
  end
  local index, ierr = zotero.index()
  if index then
    ok(("%d items, %d citekeys (%d from Better BibTeX)"):format(index.count, vim.tbl_count(index.by_citekey), index.bbt or 0))
  else
    err("could not read the database: " .. tostring(ierr))
  end
  local base = zotero.base_dir()
  info("linked-file base directory: " .. (base or "(not set)"))

  start("zotero-peek: full text and rendering")
  if util.executable(config.fulltext.pdftotext) then
    ok("pdftotext found")
  else
    warn("pdftotext not found (poppler-utils): falling back to Zotero's .zotero-ft-cache index")
  end
  if config.pandoc ~= false and util.executable(config.pandoc == "auto" and "pandoc" or config.pandoc) then
    ok("pandoc found: HTML snapshots and notes are converted with pandoc")
  else
    info("pandoc not found: using the built-in HTML converter")
  end
  local has_md = pcall(vim.treesitter.language.inspect, "markdown")
  local has_inline = pcall(vim.treesitter.language.inspect, "markdown_inline")
  if has_md and has_inline then
    ok("treesitter parsers: markdown, markdown_inline")
  else
    warn("treesitter markdown / markdown_inline parsers missing (:TSInstall markdown markdown_inline)")
  end
  if pcall(require, "render-markdown") then
    ok("render-markdown.nvim found")
  elseif pcall(require, "markview") then
    ok("markview.nvim found")
  else
    info("optional: install render-markdown.nvim for rendered headings, lists and links")
  end
end

return M
