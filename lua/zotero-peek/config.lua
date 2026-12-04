local M = {}

---@class ZoteroPeekConfig
M.defaults = {
  -- Zotero data directory (the folder holding zotero.sqlite and storage/).
  -- nil = auto-detect from $ZOTERO_DIR, Zotero's prefs.js, then ~/Zotero.
  zotero_dir = nil,
  -- Base directory for "linked file" attachments stored relative to it
  -- (Zotero > Settings > Files and Folders > Base directory). nil = read from prefs.js.
  attachments_base_dir = nil,
  -- Zotero keeps an exclusive lock on zotero.sqlite while it runs. The plugin
  -- reads it strictly read-only through SQLite's immutable mode, which needs no
  -- lock, and falls back to a private copy in cache_dir if that read fails.
  -- Set copy_db = true to always read from a copy.
  copy_db = false,
  -- Cache for database copies and converted full texts.
  cache_dir = vim.fn.stdpath("cache") .. "/zotero-peek",
  sqlite3 = "sqlite3",

  -- Extra .bib files used to resolve citekeys that Zotero does not know
  -- directly (matched to Zotero items by DOI or title). Files referenced via
  -- \bibliography{} / \addbibresource{} in the current buffer are added automatically.
  bib_files = {},

  -- Filetypes in which the preview follows the cursor.
  filetypes = { "tex", "plaintex", "latex" },
  -- Also recognise pandoc-style @citekey in these filetypes.
  pandoc_filetypes = { "markdown", "quarto", "rmd", "pandoc" },

  -- Open the preview automatically when the cursor rests on a citation.
  auto = true,
  -- Delay (ms) the cursor must rest on a citation before the preview updates.
  debounce_ms = 350,
  -- Also follow the cursor in insert mode.
  insert_mode = false,
  -- Close the preview when the cursor leaves a citation.
  -- nil = only for the float layout.
  close_on_leave = nil,

  window = {
    -- "right" | "left" | "below" | "above" | "float"
    layout = "right",
    -- Width for left/right, height for below/above. < 1 is a fraction of the editor.
    size = 0.42,
    -- Move the cursor into the preview when it opens.
    focus = false,
    float = {
      width = 0.45,
      height = 0.85,
      -- "right" | "center" | "cursor"
      anchor = "right",
      border = "rounded",
    },
    wo = {
      wrap = true,
      linebreak = true,
      conceallevel = 2,
      concealcursor = "nc",
      number = false,
      relativenumber = false,
      signcolumn = "no",
      foldcolumn = "0",
      spell = false,
      cursorline = false,
    },
  },

  -- Order of the sections in the preview. Remove one to hide it.
  sections = { "metadata", "abstract", "notes", "fulltext" },

  fulltext = {
    enabled = true,
    -- Attachment kinds tried in order. "pdf" uses pdftotext when installed and
    -- falls back to Zotero's own .zotero-ft-cache index. "html" converts web
    -- snapshots. "any" uses the full-text cache of any other attachment (EPUB, ...).
    sources = { "pdf", "html", "any" },
    -- Show every attachment instead of only the first one that has text.
    all_attachments = false,
    pdftotext = "pdftotext",
    -- Only extract the first N pages (nil = all).
    max_pages = nil,
    -- Drop repeated running headers/footers and lone page numbers.
    strip_headers = true,
    -- Insert a thin "page N" marker between pages.
    page_markers = false,
  },

  -- Page view: the PDF itself instead of the extracted text.
  pdf = {
    -- What the preview shows first: "text" or "pdf". Toggle with keymaps.toggle_pdf
    -- or :ZoteroPeekView.
    view = "text",
    -- "pdfview": bundled page flipper (pdftoppm -> magick dark recolor -> timg).
    -- "tdf": the tdf TUI viewer. Or an argv list with "{file}", e.g.
    -- { "zathura", "{file}" }, or a function(file, where) returning an argv list.
    viewer = "pdfview",
    -- Where it runs. Inside Neovim: "preview" (in the preview window),
    -- "float" or "tab". Neovim's terminal cannot show real images, so pages
    -- are drawn with Unicode blocks there. For full-resolution images, use a
    -- pane of the outer terminal: "tmux", "wezterm" or "kitty" (or an argv
    -- prefix list such as { "ghostty", "-e" }).
    -- "auto" (default): an iTerm2 split pane when Neovim runs in iTerm2
    -- (sharp pages via iTerm2's image protocol), otherwise "preview". Also
    -- "iterm2" explicitly.
    where = "auto",
    split = "right", -- iTerm2 / tmux / wezterm pane direction: "right" | "below"
    dark = true, -- recolor pages (pdfview) / pass -w/-b (tdf)
    bg = "#1d2021",
    fg = "#d5c4a1",
    dpi = 300,
    timg_args = nil, -- nil: "-pq -W -U" inside Neovim, "-W -U" (autodetect) in a pane
    tdf_args = {},
    python = "python3",
    focus = false, -- "preview": move into the viewer when it opens
    float = { width = 0.9, height = 0.9 },
  },

  -- HTML (snapshots, notes, abstracts) -> Markdown. "auto" uses pandoc when it
  -- is installed and a built-in converter otherwise. false = always built-in.
  pandoc = "auto",

  -- Start treesitter highlighting on the preview buffer (needs the markdown
  -- and markdown_inline parsers).
  treesitter = true,
  -- Ask render-markdown.nvim (if installed) to render the preview buffer.
  render_markdown = true,

  -- Buffer-local keymaps inside the preview window. Set one to false to disable.
  keymaps = {
    close = "q",
    open_attachment = "o",
    open_in_zotero = "z",
    open_doi = "gx",
    refresh = "R",
    toggle_pdf = "p",
  },
}

M.options = vim.deepcopy(M.defaults)

function M.setup(opts)
  M.options = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), opts or {})
  -- Lists should replace, not merge by index.
  for _, k in ipairs({ "filetypes", "pandoc_filetypes", "sections", "bib_files" }) do
    if opts and opts[k] then
      M.options[k] = opts[k]
    end
  end
  if opts and opts.pdf then
    for _, k in ipairs({ "viewer", "where", "tdf_args" }) do
      if opts.pdf[k] ~= nil then
        M.options.pdf[k] = opts.pdf[k]
      end
    end
  end
  if opts and opts.fulltext and opts.fulltext.sources then
    M.options.fulltext.sources = opts.fulltext.sources
  end
  return M.options
end

return M
