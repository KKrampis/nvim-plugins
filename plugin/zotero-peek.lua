if vim.g.loaded_zotero_peek then
  return
end
vim.g.loaded_zotero_peek = true

local function peek()
  return require("zotero-peek")
end

local function complete_keys(arg)
  local ok, keys = pcall(function()
    return require("zotero-peek.zotero").citekeys()
  end)
  if not ok then
    return {}
  end
  table.sort(keys)
  return vim.tbl_filter(function(k)
    return k:find(arg, 1, true) == 1
  end, keys)
end

local cmd = vim.api.nvim_create_user_command

cmd("ZoteroPeek", function(o)
  peek().show(o.args ~= "" and o.args or nil, { force = true })
end, { nargs = "?", complete = complete_keys, desc = "Preview the Zotero reference under the cursor (or a citekey)" })

cmd("ZoteroPeekToggle", function()
  peek().toggle()
end, { desc = "Toggle the Zotero preview window" })

cmd("ZoteroPeekClose", function()
  peek().close()
end, { desc = "Close the Zotero preview window" })

cmd("ZoteroPeekAuto", function(o)
  local v = nil
  if o.args == "on" then
    v = true
  elseif o.args == "off" then
    v = false
  end
  peek().toggle_auto(v)
end, {
  nargs = "?",
  complete = function()
    return { "on", "off" }
  end,
  desc = "Toggle following the cursor",
})

cmd("ZoteroPeekLayout", function(o)
  peek().set_layout(o.args)
end, {
  nargs = 1,
  complete = function()
    return { "right", "left", "below", "above", "float" }
  end,
  desc = "Change where the preview opens",
})

cmd("ZoteroPeekRefresh", function()
  peek().refresh(true)
end, { desc = "Re-read the Zotero database" })

cmd("ZoteroPeekOpen", function()
  peek().open_attachment()
end, { desc = "Open the PDF / attachment of the shown reference" })

cmd("ZoteroPeekView", function(o)
  if o.args == "" then
    peek().toggle_view()
  else
    peek().set_view(o.args)
  end
end, {
  nargs = "?",
  complete = function()
    return { "text", "pdf" }
  end,
  desc = "Show the extracted text or the PDF pages",
})

cmd("ZoteroPeekPdf", function()
  peek().set_view("pdf")
end, { desc = "Show the PDF pages of the reference" })
