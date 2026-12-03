#!/usr/bin/env python3
"""Build a tiny fake Zotero data directory for the tests.

Usage: python3 tests/make_fixture.py OUT_DIR

Creates OUT_DIR/zotero.sqlite (the subset of Zotero's schema the plugin reads),
OUT_DIR/better-bibtex.sqlite, a text PDF, an HTML snapshot, a full-text cache
file, a .bib file and a .tex file.
"""
import os
import sqlite3
import sys

out = sys.argv[1]
os.makedirs(out, exist_ok=True)

SCHEMA = """
CREATE TABLE itemTypes (itemTypeID INTEGER PRIMARY KEY, typeName TEXT);
CREATE TABLE fields (fieldID INTEGER PRIMARY KEY, fieldName TEXT);
CREATE TABLE fieldsCombined (fieldID INT NOT NULL, fieldName TEXT NOT NULL, label TEXT,
  fieldFormatID INT, custom INT NOT NULL, PRIMARY KEY (fieldID));
CREATE TABLE creatorTypes (creatorTypeID INTEGER PRIMARY KEY, creatorType TEXT);
CREATE TABLE items (itemID INTEGER PRIMARY KEY, itemTypeID INT NOT NULL,
  dateAdded TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP, libraryID INT NOT NULL, key TEXT NOT NULL);
CREATE TABLE itemDataValues (valueID INTEGER PRIMARY KEY, value UNIQUE);
CREATE TABLE itemData (itemID INT, fieldID INT, valueID, PRIMARY KEY (itemID, fieldID));
CREATE TABLE itemNotes (itemID INTEGER PRIMARY KEY, parentItemID INT, note TEXT, title TEXT);
CREATE TABLE itemAttachments (itemID INTEGER PRIMARY KEY, parentItemID INT, linkMode INT,
  contentType TEXT, charsetID INT, path TEXT);
CREATE TABLE tags (tagID INTEGER PRIMARY KEY, name TEXT NOT NULL UNIQUE);
CREATE TABLE itemTags (itemID INT NOT NULL, tagID INT NOT NULL, type INT NOT NULL);
CREATE TABLE creators (creatorID INTEGER PRIMARY KEY, firstName TEXT, lastName TEXT, fieldMode INT);
CREATE TABLE itemCreators (itemID INT NOT NULL, creatorID INT NOT NULL,
  creatorTypeID INT NOT NULL DEFAULT 1, orderIndex INT NOT NULL DEFAULT 0);
CREATE TABLE deletedItems (itemID INTEGER PRIMARY KEY, dateDeleted DEFAULT CURRENT_TIMESTAMP NOT NULL);
"""

TYPES = {"journalArticle": 1, "attachment": 2, "note": 3, "webpage": 4, "book": 5}
FIELDS = ["title", "abstractNote", "publicationTitle", "volume", "issue", "pages",
          "date", "DOI", "url", "extra", "websiteTitle", "publisher"]

db_path = os.path.join(out, "zotero.sqlite")
if os.path.exists(db_path):
    os.remove(db_path)
db = sqlite3.connect(db_path)
db.executescript(SCHEMA)
for name, i in TYPES.items():
    db.execute("INSERT INTO itemTypes VALUES (?, ?)", (i, name))
for i, f in enumerate(FIELDS, 1):
    db.execute("INSERT INTO fields VALUES (?, ?)", (i, f))
    db.execute("INSERT INTO fieldsCombined VALUES (?, ?, NULL, NULL, 0)", (i, f))
db.execute("INSERT INTO creatorTypes VALUES (1, 'author'), (2, 'editor')")

values = {}


def val(v):
    if v not in values:
        cur = db.execute("INSERT INTO itemDataValues (value) VALUES (?)", (v,))
        values[v] = cur.lastrowid
    return values[v]


def item(item_id, typ, key, fields=None, creators=(), tags=()):
    db.execute("INSERT INTO items (itemID, itemTypeID, libraryID, key) VALUES (?, ?, 1, ?)",
               (item_id, TYPES[typ], key))
    for f, v in (fields or {}).items():
        db.execute("INSERT INTO itemData VALUES (?, ?, ?)", (item_id, FIELDS.index(f) + 1, val(v)))
    for n, (first, last) in enumerate(creators):
        cid = db.execute("INSERT INTO creators (firstName, lastName, fieldMode) VALUES (?, ?, 0)",
                         (first, last)).lastrowid
        db.execute("INSERT INTO itemCreators VALUES (?, ?, 1, ?)", (item_id, cid, n))
    for t in tags:
        db.execute("INSERT OR IGNORE INTO tags (name) VALUES (?)", (t,))
        tid = db.execute("SELECT tagID FROM tags WHERE name = ?", (t,)).fetchone()[0]
        db.execute("INSERT INTO itemTags VALUES (?, ?, 0)", (item_id, tid))


# 1: journal article with a PDF, a note and a Better BibTeX key
item(1, "journalArticle", "AAAA1111", {
    "title": "Attention Is All You Need",
    "abstractNote": "The dominant sequence transduction models are based on complex recurrent "
                    "or convolutional neural networks.\nWe propose a new simple network architecture, "
                    "the Transformer.",
    "publicationTitle": "Advances in Neural Information Processing Systems",
    "volume": "30", "pages": "5998-6008", "date": "2017-12-04", "DOI": "10.48550/arXiv.1706.03762",
}, [("Ashish", "Vaswani"), ("Noam", "Shazeer")], ["transformers", "nlp"])
item(2, "attachment", "PDF00001", {"title": "Full Text PDF"})
db.execute("INSERT INTO itemAttachments VALUES (2, 1, 0, 'application/pdf', NULL, 'storage:vaswani.pdf')")
item(3, "note", "NOTE0001")
db.execute("INSERT INTO itemNotes VALUES (3, 1, ?, 'My note')",
           ('<div data-schema-version="9"><h1>My reading note</h1><p>Key idea: <strong>self-attention</strong> '
            'replaces recurrence. See <a href="https://arxiv.org/abs/1706.03762">arXiv</a>.</p>'
            '<ul><li>multi-head</li><li>positional encoding &amp; masks</li></ul></div>',))

# 2: web page with an HTML snapshot, key only in Extra
item(4, "webpage", "BBBB2222", {
    "title": "The Illustrated Transformer", "websiteTitle": "Blog", "date": "2018",
    "url": "https://example.org/illustrated-transformer",
    "extra": "Citation Key: alammar2018illustrated\nother: x",
}, [("Jay", "Alammar")])
item(5, "attachment", "HTML0001", {"title": "Snapshot"})
db.execute("INSERT INTO itemAttachments VALUES (5, 4, 1, 'text/html', NULL, 'storage:snapshot.html')")

# 3: book with only a Zotero full-text cache (e.g. an EPUB), matched via the .bib file's DOI
item(6, "book", "CCCC3333", {"title": "Deep Learning", "publisher": "MIT Press", "date": "2016",
                              "DOI": "10.5555/deeplearningbook"},
     [("Ian", "Goodfellow"), ("Yoshua", "Bengio"), ("Aaron", "Courville")])
item(7, "attachment", "EPUB0001", {"title": "EPUB"})
db.execute("INSERT INTO itemAttachments VALUES (7, 6, 0, 'application/epub+zip', NULL, 'storage:book.epub')")

# 4: deleted item (must be ignored)
item(8, "journalArticle", "DDDD4444", {"title": "Deleted paper about nothing"})
db.execute("INSERT INTO deletedItems (itemID) VALUES (8)")
db.commit()
db.close()

# Better BibTeX
bbt = os.path.join(out, "better-bibtex.sqlite")
if os.path.exists(bbt):
    os.remove(bbt)
b = sqlite3.connect(bbt)
b.executescript("""
CREATE TABLE citationkey (itemID NOT NULL PRIMARY KEY, itemKey NOT NULL, libraryID NOT NULL,
  citationKey NOT NULL, pinned CHECK (pinned in (0, 1)));
INSERT INTO citationkey VALUES (1, 'AAAA1111', 1, 'vaswani2017attention', 0);
INSERT INTO citationkey VALUES (8, 'DDDD4444', 1, 'deleted2020', 0);
""")
b.commit()
b.close()


# A small, valid two-page PDF with real text (no external tools needed).
def make_pdf(path, pages):
    objs = []

    def add(s):
        objs.append(s)
        return len(objs)

    font = add("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")
    page_ids = []
    pages_id_placeholder = len(objs) + 1 + 2 * len(pages)
    for lines in pages:
        ops = ["BT", "/F1 11 Tf", "14 TL", "72 740 Td"]
        for ln in lines:
            esc = ln.replace("\\", "\\\\").replace("(", "\\(").replace(")", "\\)")
            ops.append(f"({esc}) Tj T*")
        ops.append("ET")
        stream = "\n".join(ops)
        content = add(f"<< /Length {len(stream)} >>\nstream\n{stream}\nendstream")
        page_ids.append(add(f"<< /Type /Page /Parent {pages_id_placeholder} 0 R /MediaBox [0 0 612 792] "
                            f"/Contents {content} 0 R /Resources << /Font << /F1 {font} 0 R >> >> >>"))
    pages_id = add("<< /Type /Pages /Kids [" + " ".join(f"{p} 0 R" for p in page_ids) +
                   f"] /Count {len(page_ids)} >>")
    assert pages_id == pages_id_placeholder
    catalog = add(f"<< /Type /Catalog /Pages {pages_id} 0 R >>")
    data = b"%PDF-1.4\n"
    offsets = []
    for i, o in enumerate(objs, 1):
        offsets.append(len(data))
        data += f"{i} 0 obj\n{o}\nendobj\n".encode("latin-1")
    xref = len(data)
    data += f"xref\n0 {len(objs) + 1}\n0000000000 65535 f \n".encode()
    for off in offsets:
        data += f"{off:010d} 00000 n \n".encode()
    data += f"trailer\n<< /Size {len(objs) + 1} /Root {catalog} 0 R >>\nstartxref\n{xref}\n%%EOF\n".encode()
    with open(path, "wb") as f:
        f.write(data)


storage = os.path.join(out, "storage")
os.makedirs(os.path.join(storage, "PDF00001"), exist_ok=True)
make_pdf(os.path.join(storage, "PDF00001", "vaswani.pdf"), [
    ["Attention Is All You Need", "", "Abstract", "",
     "The dominant sequence transduction models are based on com-",
     "plex recurrent or convolutional neural networks.", "",
     "1 Introduction", "",
     "Recurrent neural networks have been firmly established as state of",
     "the art approaches in sequence modeling.", "",
     "* Equal contribution.", "", "Preprint - Under review", "1"],
    ["2 Background", "",
     "The goal of reducing sequential computation also forms the foundation.", "",
     "3.1 Scaled Dot-Product Attention", "",
     "We call our particular attention Scaled Dot-Product Attention.", "",
     "Preprint - Under review", "2"],
])

# Zotero's own full-text index of the same PDF (used when pdftotext is missing)
with open(os.path.join(storage, "PDF00001", ".zotero-ft-cache"), "w") as f:
    f.write("Attention Is All You Need\nAbstract\nThe dominant sequence transduction models are based on com-\n"
            "plex recurrent or convolutional neural networks.\n1 Introduction\nRecurrent neural networks "
            "have been firmly established.\n\f2 Background\nThe goal of reducing sequential computation.\n"
            "3.1 Scaled Dot-Product Attention\nWe call our particular attention Scaled Dot-Product Attention.\n")

os.makedirs(os.path.join(storage, "HTML0001"), exist_ok=True)
with open(os.path.join(storage, "HTML0001", "snapshot.html"), "w") as f:
    f.write("""<!DOCTYPE html><html><head><title>x</title><style>p{color:red}</style>
<script>alert(1)</script></head><body><nav>menu</nav>
<H1>The Illustrated Transformer</H1>
<p>In this post we look at <em>The Transformer</em> &ndash; a model that uses
<b>attention</b> to boost training speed.</p>
<h2>A High-Level Look</h2>
<p>Let&#39;s begin by looking at the model as a single black box.</p>
<pre><code>def attention(q, k, v):
    return softmax(q @ k.T) @ v</code></pre>
<blockquote><p>Attention is all you need.</p></blockquote>
<ol><li>Encoder</li><li>Decoder</li></ol>
</body></html>""")

os.makedirs(os.path.join(storage, "EPUB0001"), exist_ok=True)
with open(os.path.join(storage, "EPUB0001", ".zotero-ft-cache"), "w") as f:
    f.write("Deep Learning\n\nCHAPTER 1\n\nINTRODUCTION\n\nInventors have long dreamed of creating "
            "machines that think.\nThis desire dates back to at least the time of ancient Greece.\n")

with open(os.path.join(out, "refs.bib"), "w") as f:
    f.write("""@comment{x}
@book{goodfellow2016,
  title = {Deep {Learning}},
  author = {Goodfellow, Ian and Bengio, Yoshua and Courville, Aaron},
  year = 2016,
  doi = {10.5555/DeepLearningBook},
}
@article{onlyinbib,
  title = "A paper that is only in the bib file",
  author = {Doe, Jane and Roe, Richard},
  journal = {Journal of Tests},
  year = {2021},
  abstract = {This abstract comes from the \\emph{bib} file.},
}
""")

with open(os.path.join(out, "paper.tex"), "w") as f:
    f.write(r"""\documentclass{article}
\addbibresource{refs.bib}
\begin{document}
Transformers \parencite[see][p.~3]{vaswani2017attention, alammar2018illustrated} are great.
Deep nets \citep{goodfellow2016} and \textcite{onlyinbib} and \cite{missingkey}.
Raw Zotero key \cite{AAAA1111}. Deleted \cite{deleted2020}.
\end{document}
""")
print(out)
