-- Headless tests. Run from the repository root:
--   python3 tests/make_fixture.py /tmp/zp-fixture
--   nvim --headless -u NONE -c "set rtp+=." -c "luafile tests/run.lua" /tmp/zp-fixture/paper.tex
local fixture = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(0), ":h")
local failures, passed = 0, 0

local function check(name, cond, detail)
  if vim.env.ZP_TRACE then io.stderr:write("check " .. name .. "\n") end
  if cond then
    passed = passed + 1
  else
    failures = failures + 1
    io.stderr:write("FAIL: " .. name .. (detail and ("\n  " .. vim.inspect(detail)) or "") .. "\n")
  end
end

local function wait(ms, pred)
  vim.wait(ms, pred, 20)
end

vim.cmd("runtime plugin/zotero-peek.lua")
local peek = require("zotero-peek")
peek.setup({
  zotero_dir = fixture,
  cache_dir = fixture .. "/.cache",
  debounce_ms = 10,
  -- ZP_BUILTIN=1 exercises the fallbacks: built-in HTML converter, no pdftotext
  copy_db = vim.env.ZP_COPY ~= nil,
  pandoc = not vim.env.ZP_BUILTIN and "auto",
  fulltext = vim.env.ZP_BUILTIN and { pdftotext = "no-such-pdftotext" } or nil,
})
vim.fn.delete(fixture .. "/.cache", "rf")
vim.bo.filetype = "tex"

-- ---------------------------------------------------------------- cite parsing
local cite = require("zotero-peek.cite")
local line = [[Transformers \parencite[see][p.~3]{vaswani2017attention, alammar2018illustrated} are great.]]
check("cite: on first key", cite.tex_at(line, line:find("vaswani") + 2) == "vaswani2017attention")
check("cite: on second key", cite.tex_at(line, line:find("alammar") + 2) == "alammar2018illustrated")
check("cite: on command", cite.tex_at(line, line:find("parencite")) == "vaswani2017attention")
check("cite: on optional arg", cite.tex_at(line, line:find("p.~3")) == "vaswani2017attention")
check("cite: outside", cite.tex_at(line, 2) == nil)
check("cite: after", cite.tex_at(line, #line - 2) == nil)
local multi = [[\cites{a1}{b2} and \citet*{c3}]]
check("cite: cites second group", cite.tex_at(multi, multi:find("b2")) == "b2")
check("cite: starred", cite.tex_at(multi, multi:find("c3")) == "c3")
check("pandoc: @key", cite.pandoc_at("as shown [@smith2020; @doe2021, p. 4].", 25) == "doe2021")
check("pandoc: email ignored", cite.pandoc_at("mail me@example.com", 10) == nil)

-- ---------------------------------------------------------------- bib
local bib = require("zotero-peek.bib")
local entries = bib.load(fixture .. "/refs.bib")
check("bib: parsed", entries.goodfellow2016 and entries.goodfellow2016.title == "Deep Learning", entries.goodfellow2016)
check("bib: quoted value", entries.onlyinbib.title == "A paper that is only in the bib file")
check("bib: files from buffer", vim.tbl_contains(bib.files_for(0), fixture .. "/refs.bib"), bib.files_for(0))

-- ---------------------------------------------------------------- zotero
local zotero = require("zotero-peek.zotero")
local index, err = zotero.index()
check("index built", index ~= nil, err)
check("index: count excludes deleted/attachments", index and index.count == 3, index and index.count)
check("bbt key", zotero.find("vaswani2017attention") == 1)
check("extra key", zotero.find("alammar2018illustrated") == 4)
check("zotero key", zotero.find("AAAA1111") == 1)
check("deleted ignored", zotero.find("deleted2020") == nil)
check("doi match", zotero.find_by("https://doi.org/10.5555/DeepLearningBook", nil) == 6)
local item = zotero.get_item(1)
check("item fields", item.fields.title == "Attention Is All You Need")
check("item creators", #item.creators == 2 and item.creators[1].last == "Vaswani")
check("item attachment path", item.attachments[1].file == fixture .. "/storage/PDF00001/vaswani.pdf", item.attachments[1])
check("item notes", #item.notes == 1)
check("item tags", #item.tags == 2)

-- ---------------------------------------------------------------- converters
local convert = require("zotero-peek.convert")
local md = convert.text_to_markdown(
  "Title\n\n1 Introduction\n\nSome text that is hy-\nphenated over lines.\n\n• bullet one\n\n2.1 Sub Section\n\nMore ﬁne text.\n",
  { base_level = 2 }
)
local joined = table.concat(md, "\n")
check("txt: numbered heading", joined:find("## 1 Introduction", 1, true), md)
check("txt: subsection", joined:find("### 2.1 Sub Section", 1, true), md)
check("txt: dehyphenate", joined:find("hyphenated over lines.", 1, true), md)
check("txt: ligature", joined:find("More fine text.", 1, true), md)
check("txt: bullet", joined:find("- bullet one", 1, true), md)

local html = convert.html_to_markdown(
  "<h1>T</h1><p>A <b>bold</b> &amp; <a href='http://x.y'>link</a></p><pre>x  =  1\ny</pre><ul><li>one</li></ul>",
  { base_level = 3 }
)
local hj = table.concat(html, "\n")
check("html: heading demoted", hj:find("### T", 1, true), html)
check("html: inline", hj:find("A **bold** & [link](http://x.y)", 1, true), html)
check("html: pre kept", hj:find("```\nx  =  1\ny\n```", 1, true), html)
check("html: list", hj:find("- one", 1, true), html)

-- ---------------------------------------------------------------- end to end
local function preview_text()
  local ui = require("zotero-peek.ui")
  return table.concat(vim.api.nvim_buf_get_lines(ui.buf(), 0, -1, false), "\n")
end
local function settle()
  wait(5000, function()
    local t = preview_text()
    return not t:find("Extracting full text", 1, true) and not t:find("Converting notes", 1, true)
  end)
end

-- hover: put the cursor on the first citation and let the debounce fire
vim.api.nvim_win_set_cursor(0, { 4, line:find("vaswani") + 1 })
vim.api.nvim_exec_autocmds("CursorMoved", { buffer = 0 })
wait(2000, function()
  return require("zotero-peek.ui").is_open()
end)
check("auto: window opened", require("zotero-peek.ui").is_open())
check("auto: focus stays in tex", vim.bo.filetype == "tex")
settle()
local t = preview_text()
check("e2e pdf: title", t:find("# Attention Is All You Need", 1, true), t)
check("e2e pdf: authors", t:find("**Ashish Vaswani, Noam Shazeer**", 1, true))
check("e2e pdf: abstract", t:find("## Abstract", 1, true))
check("e2e pdf: note converted", t:find("### My reading note", 1, true) and t:find("**self-attention**", 1, true), t)
check("e2e pdf: full text heading", t:find("### 1 Introduction", 1, true), t)
check("e2e pdf: subsection", t:find("#### 3.1 Scaled Dot-Product Attention", 1, true), t)
check("e2e pdf: dehyphenated across", t:find("complex recurrent", 1, true), t)
check("e2e pdf: running footer stripped", not t:find("Preprint - Under review", 1, true), t)
print("\n---------- preview: vaswani2017attention ----------\n" .. t)

peek.show("alammar2018illustrated", { force = true })
settle()
t = preview_text()
check("e2e html: title", t:find("# The Illustrated Transformer", 1, true), t)
check("e2e html: snapshot h2", t:find("A High-Level Look", 1, true), t)
check("e2e html: script removed", not t:find("alert", 1, true), t)
check("e2e html: code block", t:find("def attention", 1, true), t)
print("\n---------- preview: alammar2018illustrated ----------\n" .. t)

peek.show("goodfellow2016", { force = true })
settle()
t = preview_text()
check("e2e bib->doi: title from zotero", t:find("# Deep Learning", 1, true), t)
check("e2e ft-cache text", t:find("machines that think", 1, true), t)

peek.show("onlyinbib", { force = true })
t = preview_text()
check("e2e bib only", t:find("A paper that is only in the bib file", 1, true) and t:find("not found in Zotero", 1, true), t)
check("e2e bib authors", t:find("Jane Doe, Richard Roe", 1, true), t)

peek.show("missingkey", { force = true })
check("e2e missing", preview_text():find("Not found", 1, true))

-- PDF page view
local pdf = require("zotero-peek.pdf")
local popts = require("zotero-peek.config").options.pdf
local cmd_pv = pdf.command("/x/a.pdf", "preview")
check("pdf: pdfview cmd", cmd_pv[2]:match("bin/zotero%-peek%-pdfview$") and vim.tbl_contains(cmd_pv, "-pq -W -U"), cmd_pv)
check("pdf: pane cmd autodetects", vim.tbl_contains(pdf.command("/x/a.pdf", "tmux"), "-W -U"))
popts.viewer = "tdf"
local cmd_tdf = pdf.command("/x/a.pdf", "preview")
check("pdf: tdf cmd", table.concat(cmd_tdf, " ") == "tdf -w 1d2021 -b d5c4a1 /x/a.pdf", cmd_tdf)
popts.viewer = { "sh", "-c", "echo VIEWER $0; sleep 30", "{file}" }

local function term_text()
  return pdf.state.buf and table.concat(vim.api.nvim_buf_get_lines(pdf.state.buf, 0, -1, false), "\n") or ""
end
vim.cmd("wincmd t")
peek.show("vaswani2017attention", { force = true })
peek.set_view("pdf")
wait(3000, function()
  return term_text():find("VIEWER", 1, true) ~= nil
end)
local uiw = require("zotero-peek.ui").state.win
check("pdf: viewer runs in preview window", pdf.is_open() and vim.api.nvim_win_get_buf(uiw) == pdf.state.buf, term_text())
check("pdf: right file", term_text():find("vaswani.pdf", 1, true), term_text())
vim.cmd("stopinsert")
vim.cmd("wincmd t")
peek.show("alammar2018illustrated", { force = true })
check("pdf: no pdf -> text", not pdf.is_open() and vim.api.nvim_win_get_buf(uiw) == require("zotero-peek.ui").buf())
peek.show("vaswani2017attention", { force = true })
check("pdf: follows cursor in pdf view", pdf.is_open())
vim.cmd("wincmd t")
peek.toggle_view()
check("pdf: toggle back to text", not pdf.is_open() and vim.api.nvim_win_get_buf(uiw) == require("zotero-peek.ui").buf())

-- bundled viewer inside Neovim's terminal (timg stubbed when not installed)
if vim.fn.executable("timg") == 0 then
  local stub = fixture .. "/.stubbin"
  vim.fn.mkdir(stub, "p")
  vim.fn.writefile({ "#!/bin/sh", 'echo "TIMG $*"' }, stub .. "/timg")
  vim.fn.setfperm(stub .. "/timg", "rwxr-xr-x")
  vim.env.PATH = stub .. ":" .. vim.env.PATH
end
popts.viewer, popts.dpi = "pdfview", 40
peek.set_view("pdf")
wait(8000, function()
  return term_text():find("q quit", 1, true) ~= nil
end)
check("pdf: bundled pdfview shows page 1", term_text():find("page 1/2", 1, true), term_text())
check("pdf: block mode inside nvim", vim.env.PATH:find(".stubbin", 1, true) == nil or term_text():find("TIMG -pq", 1, true), term_text())
vim.api.nvim_chan_send(pdf.state.job, " ")
wait(5000, function()
  return term_text():find("page 2/2", 1, true) ~= nil and term_text():find("q quit", 1, true) ~= nil
end)
check("pdf: next page", term_text():find("page 2/2", 1, true), term_text())
vim.api.nvim_chan_send(pdf.state.job, "q")
wait(3000, function()
  return not pdf.is_open()
end)
check("pdf: q quits and returns to text", not pdf.is_open())
vim.cmd("stopinsert")
vim.cmd("wincmd t")

-- external pane launchers (stubbed)
local stub2 = fixture .. "/.stubbin2"
vim.fn.mkdir(stub2, "p")
for _, prog in ipairs({ "tmux", "wezterm" }) do
  vim.fn.writefile({ "#!/bin/sh", 'printf "%s\\n" "$0" "$@" > ' .. stub2 .. "/" .. prog .. ".log" }, stub2 .. "/" .. prog)
  vim.fn.setfperm(stub2 .. "/" .. prog, "rwxr-xr-x")
end
vim.env.PATH = stub2 .. ":" .. vim.env.PATH
for _, where in ipairs({ "tmux", "wezterm" }) do
  popts.where = where
  peek.set_view("pdf")
  wait(3000, function()
    return vim.fn.filereadable(stub2 .. "/" .. where .. ".log") == 1
  end)
  local log = table.concat(vim.fn.readfile(stub2 .. "/" .. where .. ".log"), " ")
  check("pdf pane: " .. where, log:find("pdfview", 1, true) and log:find("vaswani.pdf", 1, true) and not pdf.is_open(), log)
end
-- iTerm2: auto-detected, split pane via osascript, previous pane replaced
vim.fn.writefile({
  "#!/bin/sh",
  'n=$(cat ' .. stub2 .. '/n 2>/dev/null || echo 0); n=$((n+1)); echo $n > ' .. stub2 .. '/n',
  'printf "%s\\n" "$@" > ' .. stub2 .. '/osascript.$n.log',
  'echo PANE-$n',
}, stub2 .. "/osascript")
vim.fn.setfperm(stub2 .. "/osascript", "rwxr-xr-x")
vim.fn.delete(stub2 .. "/n")
vim.env.TERM_PROGRAM, vim.env.ITERM_SESSION_ID = "iTerm.app", "w0t0p0:NVIM-UUID"
popts.where = "auto"
check("iterm2: auto-detected", pdf.where() == "iterm2")
for n = 1, 2 do
  peek.set_view("pdf")
  wait(3000, function()
    return pdf.state.iterm_pane == "PANE-" .. n
  end)
end
local l1 = vim.fn.readfile(stub2 .. "/osascript.1.log")
local l2 = vim.fn.readfile(stub2 .. "/osascript.2.log")
check("iterm2: script + exec line", l1[1]:match("iterm2%-split%.applescript$") and l1[2]:find(" exec 'python3'", 1, true) and l1[2]:find("-pi -W -U", 1, true), l1)
check("iterm2: targets nvim session", l1[3] == "NVIM-UUID" and l1[4] == "vertically" and (l1[5] or "") == "", l1)
check("iterm2: replaces previous pane", l2[5] == "PANE-1", l2)
check("iterm2: text stays in preview", not pdf.is_open())
vim.env.TERM_PROGRAM, vim.env.ITERM_SESSION_ID = nil, nil
check("auto outside iTerm2 = preview", pdf.where() == "preview")
popts.where = "preview"

-- layouts
for _, layout in ipairs({ "below", "float", "left", "right" }) do
  peek.set_layout(layout)
  peek.show("vaswani2017attention", { force = true })
  check("layout " .. layout, require("zotero-peek.ui").is_open() and require("zotero-peek.ui").state.layout == layout)
end
peek.close()
check("closed", not require("zotero-peek.ui").is_open())

-- health check runs without errors
local ok_h, herr = pcall(vim.cmd, "checkhealth zotero-peek")
local health = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
check("health", ok_h and not health:find("ERROR", 1, true), { herr, health })
print("\n---------- checkhealth ----------\n" .. health)

print(("\n%d passed, %d failed"):format(passed, failures))
vim.cmd(failures == 0 and "qa!" or "cq")
