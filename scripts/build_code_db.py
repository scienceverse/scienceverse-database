"""The full-text index of the studies' code, which the website queries in the
browser.

build(studies, out_dir) writes, in out_dir:
  code.<h>.sqlite3.000.png, ... the index, an SQLite database cut into chunks
                                of CHUNK bytes; sql.js-httpvfs reads only the
                                pages a search needs. (The .png is not what they
                                are: GitHub Pages gzips files it serves as
                                application/octet-stream, and a range of a gzipped
                                file cannot be read, while it leaves images as they
                                are. site/vendor/sql.js-httpvfs reads the suffix
                                from urlSuffix in code.json.)
  blocks-<h>/<n>.zst            the texts, a JSON list per block, zstd-compressed
  code.json                     how the website opens them
`studies` is a list of (study index in crates.json, study id, path of its
code.jsonl.gz). <h> is the start of the database's SHA-1 (content_tag()), so
the chunks and blocks have new names whenever they change: a page opened
before the site was rebuilt then finds them gone, and says so (app.js
sqlDb()), instead of reading pages of the old database mixed with the new.

Database tables:
  files(rowid, study, sid, path, lang, size, sha256, text, block, part)
        one row per code file; `text` is the id of its text in `code`, and
        the text is item `part` of blocks/<block>.zst
  code  FTS5 without the texts themselves (content=''): it only finds which
        texts match. One row per distinct text (by SHA-256: a script in
        several versions of a preprint is indexed once). Words are letters,
        digits and "_", so "lmer", "lme*" and the phrase "read csv"
        (read.csv) are found.

Why the texts are apart and compressed per block: on 16,569 distinct texts
(197 MB), the index with the texts in it took 257 MB; the index alone takes
49 MB, and the texts, compressed with zstd per study and its other versions
(a preprint's _v1, _v2, ...), 30 MB: code repeats much between the files of
one study and its versions (compressed file by file it was 49 MB). A search
fetches only the blocks of the results it shows.

A copy of a library (extract_code.is_library) is left out, also from a
code.jsonl.gz made before that rule.
"""
import gzip
import hashlib
import json
import os
import re
import shutil
import sqlite3

import zstandard

from extract_code import is_library

CHUNK = 10 * 1024 * 1024
PAGE = 1024
LEVEL = 19
# the chunks' extension: a type GitHub Pages does not compress (see above)
SUFFIX = ".png"


def content_tag(path):
    """The first 8 hexadecimal digits of the file's SHA-1: a name for this
    version of a database."""
    h = hashlib.sha1()
    with open(path, "rb") as f:
        for b in iter(lambda: f.read(1 << 20), b""):
            h.update(b)
    return h.hexdigest()[:8]


def chunk_file(db_path, prefix, out_dir):
    """Cut the database into chunks of CHUNK bytes, named
    <prefix>.<content_tag>.sqlite3.000.png, ..., and remove it; returns the
    chunks' address prefix (without the number) and how many there are."""
    name = f"{prefix}.{content_tag(db_path)}.sqlite3."
    parts = 0
    with open(db_path, "rb") as f:
        while True:
            chunk = f.read(CHUNK)
            if not chunk:
                break
            with open(os.path.join(out_dir, f"{name}{parts:03d}{SUFFIX}"), "wb") as g:
                g.write(chunk)
            parts += 1
    os.remove(db_path)
    return name, parts


def remove_chunks(out_dir, prefix):
    """Remove the chunks of earlier builds (with or without a content tag)."""
    for f in os.listdir(out_dir):
        if re.match(re.escape(prefix) + r"(\.[0-9a-f]{8})?\.sqlite3", f):
            os.remove(os.path.join(out_dir, f))


def build(studies, out_dir):
    os.makedirs(out_dir, exist_ok=True)
    remove_chunks(out_dir, "code")
    for f in os.listdir(out_dir):
        if re.match(r"blocks(-[0-9a-f]{8})?$", f):
            shutil.rmtree(os.path.join(out_dir, f), ignore_errors=True)
    # the blocks are written to a temporary folder, renamed after the
    # database's content tag at the end
    blocks_dir = os.path.join(out_dir, "blocks")
    # (on Windows a removed folder can linger, empty, for a moment)
    os.makedirs(blocks_dir, exist_ok=True)
    if os.listdir(blocks_dir):
        raise RuntimeError(f"could not remove the old blocks in {blocks_dir}")
    db_path = os.path.join(out_dir, "code.sqlite3")
    con = sqlite3.connect(db_path)
    con.execute(f"PRAGMA page_size = {PAGE}")
    con.execute("PRAGMA journal_mode = OFF")
    con.execute("CREATE TABLE files (study INTEGER, sid TEXT, path TEXT, lang TEXT, size INTEGER, "
                "sha256 TEXT, text INTEGER, block INTEGER, part INTEGER)")
    con.execute("CREATE VIRTUAL TABLE code USING fts5(text, content = '', tokenize = \"unicode61\")")  # "_" separates words: lmer finds my_lmer

    # a block per study and its other versions, in the order met
    block_of_work, blocks = {}, []
    text_at = {}        # sha256 -> (text id, block, part)
    n = 0
    for study, sid, code_file in studies:
        work = re.sub(r"_v\d+$", "", sid)
        with gzip.open(code_file, "rt", encoding="utf-8") as f:
            for line in f:
                if not line.strip():
                    continue
                r = json.loads(line)
                if is_library(r["p"], r["lang"], r["size"]):
                    continue
                if r["sha256"] not in text_at:
                    if work not in block_of_work:
                        block_of_work[work] = len(blocks)
                        blocks.append([])
                    b = block_of_work[work]
                    text = r.get("text") or ""
                    cur = con.execute("INSERT INTO code (text) VALUES (?)", (text,))
                    text_at[r["sha256"]] = (cur.lastrowid, b, len(blocks[b]))
                    blocks[b].append(text)
                t, b, part = text_at[r["sha256"]]
                con.execute("INSERT INTO files (study, sid, path, lang, size, sha256, text, block, part) "
                            "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
                            (study, sid, r["p"], r["lang"], r["size"], r["sha256"], t, b, part))
                n += 1
    con.execute("CREATE INDEX files_text ON files (text)")
    con.execute("CREATE INDEX files_study ON files (study)")
    con.execute("INSERT INTO code (code) VALUES ('optimize')")
    con.commit()
    con.execute("VACUUM")
    con.close()

    zc = zstandard.ZstdCompressor(level=LEVEL)
    packed = 0
    for b, texts in enumerate(blocks):
        data = zc.compress(json.dumps(texts, ensure_ascii=False).encode("utf-8"))
        packed += len(data)
        with open(os.path.join(out_dir, "blocks", f"{b}.zst"), "wb") as f:
            f.write(data)

    size = os.path.getsize(db_path)
    name, parts = chunk_file(db_path, "code", out_dir)
    blocks_name = "blocks-" + name.split(".")[1]
    os.rename(blocks_dir, os.path.join(out_dir, blocks_name))
    config = {"serverMode": "chunked", "requestChunkSize": PAGE * 4, "databaseLengthBytes": size,
              "serverChunkSize": CHUNK, "urlPrefix": f"data/code/{name}", "suffixLength": 3, "urlSuffix": SUFFIX,
              "blocks": f"data/code/{blocks_name}/", "files": n, "texts": len(text_at)}
    with open(os.path.join(out_dir, "code.json"), "w", encoding="utf-8") as f:
        json.dump(config, f)
    print(f"code index: {n} files, {len(text_at)} distinct texts; index {size / 1e6:.0f} MB in {parts} chunks, "
          f"texts {packed / 1e6:.0f} MB in {len(blocks)} blocks", flush=True)
    return config
