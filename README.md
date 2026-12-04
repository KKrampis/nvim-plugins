# zotero-peek.nvim

Preview the paper behind a citation while you write. Rest the cursor on
`\cite{key}` in a LaTeX file and a side window (or a window below, or a float)
shows the reference from your local **Zotero** library: title, authors,
venue, abstract, your Zotero notes and the **full text** of the attached PDF or
web snapshot, converted to Markdown and rendered.

```
┌ paper.tex ─────────────────────────────┬ zotero-peek://preview ─────────────────┐
│ Transformers \parencite{vaswani2017at█ │ # Attention Is All You Need            │
│ have replaced recurrent networks in    │ **Ashish Vaswani, Noam Shazeer, …**    │
│ most sequence tasks \citep{goodfel…}.  │ *NeurIPS* · vol. 30 · 2017             │
│                                        │ ## Abstract                            │
│                                        │ The dominant sequence transduction …   │
│                                        │ ## Full text                           │
│                                        │ ### 1 Introduction                     │
│                                        │ Recurrent neural networks, long …      │
└────────────────────────────────────────┴────────────────────────────────────────┘
```

## Features

- Reads `zotero.sqlite` **read-only** (SQLite immutable mode, so it works while
  Zotero is open and never touches your library; falls back to a private copy).
- Citation keys from **Better BibTeX**, Zotero's native citation key field,
  `Citation Key: …` lines in *Extra*, raw Zotero item keys, and your `.bib`
  files (`\addbibresource{}` / `\bibliography{}`), matched to Zotero items by DOI or title.
- Understands `\cite`, `\citep`, `\citet`, `\parencite`, `\textcite`,
  `\autocite`, `\footcite`, `\cites{a}{b}`, starred forms and optional
  `[pre][post]` arguments, with several keys per command. Pandoc `@key` in
  Markdown/Quarto too.
- Full text, converted to Markdown:
  - **PDF** via `pdftotext` (or Zotero's own `.zotero-ft-cache` index when
    `pdftotext` is missing): section headings detected (`1 Introduction`,
    `2.3 Results`, `ABSTRACT`, `References`, …), hyphenation and ligatures
    fixed, running headers/footers and page numbers removed, bullets and
    reference entries kept apart.
  - **HTML snapshots** and **Zotero notes** via `pandoc` (or a built-in converter).
  - EPUB and other attachments through Zotero's full-text index.
- Rendered as a `markdown` buffer: treesitter highlighting, and
  [render-markdown.nvim](https://github.com/MeanderingProgrammer/render-markdown.nvim)
  or markview.nvim pick it up automatically.
- **PDF page view**: press `p` to swap the text for the actual pages, either with
  the bundled `pdfview` (pdftoppm → ImageMagick dark recolor → timg page flipper) or
  with [tdf](https://github.com/itsjunetime/tdf), inside Neovim or in a tmux /
  WezTerm / kitty pane. See [PDF page view](#pdf-page-view).
- Layout `right`, `left`, `below`, `above` or `float`; switch with `:ZoteroPeekLayout`.
- Extraction runs in the background and is cached, so the editor never blocks.

## Requirements

| | Needed for | Install |
|---|---|---|
| Neovim ≥ 0.9 | | |
| `sqlite3` CLI ≥ 3.33 | reading the Zotero database (**required**) | `sudo apt install sqlite3` · `brew install sqlite` · `winget install SQLite.SQLite` |
| `pdftotext` (poppler) | PDF full text (recommended) | `sudo apt install poppler-utils` · `brew install poppler` |
| `pandoc` | best HTML/notes → Markdown (optional) | `sudo apt install pandoc` · `brew install pandoc` |
| Zotero + [Better BibTeX](https://retorque.re/zotero-better-bibtex/) | citekeys that match your `.bib` (recommended) | Zotero → Tools → Plugins |
| `timg`, ImageMagick (`magick`), `pdfinfo` | PDF page view with `pdfview` (optional) | `brew install timg imagemagick poppler` |
| `tdf` | PDF page view with tdf (optional) | `brew install tdf` |
| treesitter `markdown`, `markdown_inline` parsers | highlighting (optional) | `:TSInstall markdown markdown_inline` |
| render-markdown.nvim | pretty rendering (optional) | see below |

Without `pdftotext` the plugin uses the text Zotero already indexed. Without
Better BibTeX it can still resolve keys through your `.bib` file (by DOI/title)
or a `Citation Key: …` line in an item's *Extra* field.

## Installation

The repository is [`KKrampis/nvim-plugins`](https://github.com/KKrampis/nvim-plugins) on GitHub. The Lua module is `zotero-peek`.

### lazy.nvim

```lua
{
  "KKrampis/nvim-plugins",
  name = "zotero-peek.nvim",
  main = "zotero-peek",
  ft = { "tex", "plaintex", "markdown", "quarto" },
  dependencies = {
    -- optional, for nicer rendering of the preview
    { "MeanderingProgrammer/render-markdown.nvim", dependencies = { "nvim-treesitter/nvim-treesitter" } },
  },
  opts = {
    -- zotero_dir = "~/Zotero",          -- auto-detected
    window = { layout = "right" },      -- "right" | "left" | "below" | "above" | "float"
  },
  keys = {
    { "<leader>zp", "<cmd>ZoteroPeekToggle<cr>", desc = "Zotero preview" },
    { "<leader>zo", "<cmd>ZoteroPeekOpen<cr>", desc = "Open PDF" },
  },
}
```

### mini.deps (MiniMax)

In MiniMax, put this in one of the files under `~/.config/nvim/plugin/`
(for example `40_plugins.lua`):

```lua
local add, later = MiniDeps.add, MiniDeps.later

later(function()
  add({
    source = "KKrampis/nvim-plugins",
    name = "zotero-peek.nvim",
    depends = { "MeanderingProgrammer/render-markdown.nvim" }, -- optional
  })
  require("zotero-peek").setup({
    window = { layout = "right" },
    pdf = { viewer = "pdfview" },   -- or "tdf"; opens in an iTerm2 split when in iTerm2
  })
  vim.keymap.set("n", "<leader>zp", "<cmd>ZoteroPeekToggle<cr>", { desc = "Zotero preview" })
  vim.keymap.set("n", "<leader>zP", "<cmd>ZoteroPeekView<cr>", { desc = "Zotero text/PDF" })
end)
```

Update with `:DepsUpdate`.

### packer.nvim

```lua
use {
  "KKrampis/nvim-plugins",
  as = "zotero-peek.nvim",
  requires = { "MeanderingProgrammer/render-markdown.nvim" }, -- optional
  config = function()
    require("zotero-peek").setup({ window = { layout = "below" } })
  end,
}
```

### vim-plug

```vim
Plug 'KKrampis/nvim-plugins'
" after plug#end():
lua require("zotero-peek").setup()
```

### Manual install with git (no plugin manager)

Neovim loads everything under `pack/*/start/` in its data directory at startup.

```sh
# Linux / macOS
git clone https://github.com/KKrampis/nvim-plugins \
  ~/.local/share/nvim/site/pack/plugins/start/zotero-peek.nvim

# Windows (PowerShell)
git clone https://github.com/KKrampis/nvim-plugins `
  "$env:LOCALAPPDATA\nvim-data\site\pack\plugins\start\zotero-peek.nvim"
```

Then add to your `init.lua` (`~/.config/nvim/init.lua`):

```lua
require("zotero-peek").setup()
```

Update later with `git -C ~/.local/share/nvim/site/pack/plugins/start/zotero-peek.nvim pull`.

### Check it works

Restart Neovim and run `:checkhealth zotero-peek`. It reports the Zotero folder
it found, how many items and citekeys it indexed, and which optional tools are
available. Open a `.tex` file, put the cursor on a key inside `\cite{…}` and wait
a moment.

## Usage

| Command | |
|---|---|
| `:ZoteroPeek [key]` | Show the citation under the cursor (or `key`, with completion) |
| `:ZoteroPeekToggle` | Open / close the preview |
| `:ZoteroPeekClose` | Close the preview |
| `:ZoteroPeekAuto [on\|off]` | Toggle following the cursor |
| `:ZoteroPeekLayout {right\|left\|below\|above\|float}` | Move the preview |
| `:ZoteroPeekView [text\|pdf]` | Switch between extracted text and PDF pages (no argument: toggle) |
| `:ZoteroPeekPdf` | Show the PDF pages |
| `:ZoteroPeekOpen` | Open the PDF/attachment in your system viewer |
| `:ZoteroPeekRefresh` | Re-read the database and re-extract the full text |

Inside the preview window: `p` toggle text / PDF pages, `q` close, `o` open the
attachment, `z` select the item in Zotero, `gx` open the DOI/URL, `R` refresh.

## PDF page view

Press `p` in the preview (or run `:ZoteroPeekView`) to replace the Markdown text
with the pages of the paper's PDF. Press `p` again, or quit the viewer with `q`,
to get the text back. While the PDF view is on, moving to another citation
shows that paper's PDF.

Two viewers are built in:

- **`pdfview`** (default) is the page flipper from your shell setup, shipped as
  `bin/zotero-peek-pdfview`: `pdftoppm -r 300` renders a page, `magick -negate
  +level-colors '#1d2021','#d5c4a1'` turns it gruvbox-dark, and `timg` draws it.
  Keys: `Space`/`Enter`/`→`/`j` next, `b`/`←`/`k` back, `g`/`G` first/last,
  a number then `Enter` jumps to that page, `q` quits. Unlike the shell version,
  it renders the page you are looking at first and the rest in the background,
  and caches the PNGs in `~/.cache/nvim/zotero-peek/pages/`, so a paper opens
  instantly the second time. You can also run it by hand:
  `zotero-peek-pdfview paper.pdf`.
- **`tdf`**: runs `tdf -w 1d2021 -b d5c4a1 file.pdf` (same as your `tdfdark` alias).

When the viewer runs inside the preview window, it takes the keyboard. Use
`Ctrl-\ Ctrl-n` to leave terminal mode and `Ctrl-w h` to go back to your text.

### Where it runs, and the image limitation

Neovim's built-in terminal does **not** support the kitty, iTerm2 or sixel image
protocols. Inside Neovim (`where = "preview"`, `"float"` or `"tab"`), `pdfview`
therefore asks timg for Unicode quarter blocks (`-pq`). That gives a readable
page layout but text is not sharp. tdf needs an image protocol and may not draw
anything there.

For full-resolution pages, run the viewer in a pane of your real terminal
instead. The preview keeps showing the text and the PDF opens next to Neovim.

**iTerm2 (automatic):** when Neovim runs in iTerm2 (`TERM_PROGRAM=iTerm.app`, or
`LC_TERMINAL=iTerm2` through tmux/ssh), the default `where = "auto"` opens the
viewer in a new **iTerm2 split pane** to the right of Neovim, using AppleScript
(`bin/iterm2-split.applescript`). timg draws with iTerm2's inline image protocol
(`-pi`), so pages are sharp. Pressing `p` again for another paper replaces that
pane instead of stacking new ones, and quitting the viewer with `q` closes it.
Switch panes with `Cmd-]` / `Cmd-[`. The first time, macOS asks to allow
Neovim's terminal to control iTerm2 (System Settings → Privacy & Security →
Automation). Set `pdf.split = "below"` for a pane underneath.

Other terminals:

```lua
pdf = { where = "iterm2" }    -- force the iTerm2 pane
pdf = { where = "preview" }   -- force the in-Neovim (block character) view
pdf = { where = "tmux" }      -- tmux split-window (tmux ≥ 3.4 with sixel, or allow-passthrough)
pdf = { where = "wezterm" }   -- wezterm cli split-pane (WezTerm draws iTerm2/kitty images)
pdf = { where = "kitty" }     -- kitty @ launch (needs allow_remote_control in kitty.conf)
pdf = { where = { "ghostty", "-e" } }  -- any "terminal -e" style launcher
```

In a pane, timg picks the best protocol itself. To force one as in your
`pdfview` function, set `pdf.timg_args = "-pi -W -U"` (iTerm2) or `"-pk -W -U"` (kitty).

### Options

```lua
pdf = {
  view = "text",          -- what the preview shows first: "text" | "pdf"
  viewer = "pdfview",     -- "pdfview" | "tdf" | { "zathura", "{file}" } | function(file, where) -> argv
  where = "auto",         -- "auto" (iTerm2 pane in iTerm2, else preview) | "iterm2" | "preview"
                          -- | "float" | "tab" | "tmux" | "wezterm" | "kitty" | { launcher... }
  split = "right",        -- iTerm2 / tmux / wezterm pane direction: "right" | "below"
  dark = true,            -- recolor (pdfview) / -w -b colors (tdf)
  bg = "#1d2021", fg = "#d5c4a1",
  dpi = 300,
  timg_args = nil,        -- nil: "-pi -W -U" in iTerm2, "-pq -W -U" inside Neovim, "-W -U" otherwise
  tdf_args = {},
  focus = false,          -- "preview": jump into the viewer when it opens on hover
  float = { width = 0.9, height = 0.9 },
},
```

## Configuration

Defaults (pass only what you want to change to `setup()` / `opts`):

```lua
require("zotero-peek").setup({
  zotero_dir = nil,            -- nil: $ZOTERO_DIR, Zotero's prefs.js, then ~/Zotero
  attachments_base_dir = nil,  -- for "linked file" attachments; nil: read from prefs.js
  copy_db = false,             -- true: always read from a copy in cache_dir
  cache_dir = vim.fn.stdpath("cache") .. "/zotero-peek",
  sqlite3 = "sqlite3",
  bib_files = {},              -- extra .bib files for key lookup

  filetypes = { "tex", "plaintex", "latex" },
  pandoc_filetypes = { "markdown", "quarto", "rmd", "pandoc" },  -- @key citations

  auto = true,                 -- follow the cursor
  debounce_ms = 350,           -- how long the cursor must rest on a citation
  insert_mode = false,
  close_on_leave = nil,        -- nil: close only the float when leaving a citation

  window = {
    layout = "right",          -- "right" | "left" | "below" | "above" | "float"
    size = 0.42,               -- width (side) or height (below/above); < 1 = fraction
    focus = false,             -- jump into the preview when it opens
    float = { width = 0.45, height = 0.85, anchor = "right", border = "rounded" },
    wo = { wrap = true, linebreak = true, conceallevel = 2, number = false },
  },

  sections = { "metadata", "abstract", "notes", "fulltext" },  -- order; remove to hide

  fulltext = {
    enabled = true,
    sources = { "pdf", "html", "any" },
    all_attachments = false,   -- show every attachment, not just the first with text
    pdftotext = "pdftotext",
    max_pages = nil,           -- e.g. 30 to limit long books
    strip_headers = true,
    page_markers = false,
  },

  pandoc = "auto",             -- "auto" | false | "/path/to/pandoc"
  treesitter = true,
  render_markdown = true,

  pdf = { view = "text", viewer = "pdfview", where = "auto" },  -- see "PDF page view"

  keymaps = { close = "q", open_attachment = "o", open_in_zotero = "z", open_doi = "gx",
              refresh = "R", toggle_pdf = "p" },
})
```

Examples:

```lua
-- preview below the text, 15 lines high
opts = { window = { layout = "below", size = 15 } }

-- floating window, opened only on demand with <leader>zp (no auto-follow)
opts = { auto = false, window = { layout = "float" } },
keys = { { "<leader>zp", "<cmd>ZoteroPeekToggle<cr>", ft = "tex" } },
```

## How keys are resolved

1. Better BibTeX's database (`better-bibtex.sqlite`, both the current and the older format).
2. Zotero's native *Citation Key* field and `Citation Key: …` / `bibtex: …` lines in *Extra*.
3. The 8-character Zotero item key (e.g. `\cite{ABCD2345}`).
4. The entry in your `.bib` file, matched to a Zotero item by DOI, then by title.
   If it is not in Zotero at all, the preview still shows the `.bib` metadata.

## Tests

```sh
python3 tests/make_fixture.py /tmp/zp-fixture
nvim --headless -u NONE -c "set rtp+=." -c "luafile tests/run.lua" /tmp/zp-fixture/paper.tex
```

`tests/make_fixture.py` builds a small fake Zotero library (database, Better
BibTeX keys, a PDF, a web snapshot, a full-text cache, a `.bib` and a `.tex`
file). Set `ZP_BUILTIN=1` to test the fallbacks (no pdftotext, no pandoc) and
`ZP_COPY=1` to test the copy mode.

## Notes

- The plugin never writes to your Zotero data directory.
- Scanned PDFs without a text layer have no full text; run OCR on them first.
- PDF → Markdown is heuristic. Two-column layouts, tables and equations come
  through as text in reading order, not as Markdown tables or LaTeX.
- Group libraries work; "open in Zotero" uses the personal-library link.

## License

MIT
