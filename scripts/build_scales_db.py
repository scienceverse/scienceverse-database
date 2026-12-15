"""The database of the scales metacheck found in the studies' data files,
which the website queries in the browser, as it queries the code
(build_code_db.py), and which can be downloaded whole.

build(rows, out_dir) writes, in out_dir:
  scales.<h>.sqlite3.000.png, ... the database, cut into chunks of CHUNK
                                bytes; sql.js-httpvfs reads only the pages a
                                search needs (.png and <h>, the content tag: see
                                build_code_db.py)
  scales.json                   how the website opens it
  openscales.sqlite.gz          the same database in one file, for download
  openscales.jsonl.gz           every scale in a data file, one line each: its
                                study, the data file, what metacheck found in
                                that file, and its OpenScales record
`rows` is a list of (study index in crates.json, the study's detail as
build_index.read_crate() gives it, the scale's place in the detail's scales,
the scale, its OpenScales record or None).

Database tables:
  studies(study, study_id, src, source, title, doi, url)
        one row per study with scales; `study` is its place in crates.json
  scales(scale_id, study, study_id, src, data_file, name, code, name_source,
         name_confidence, n_items, items, labels, answers, response_min,
         response_max, response_points, alpha, omega_total, n_complete,
         reversed_items, scoring, selection_probability,
         osd_file, group_key, occasion, instrument)
        one row per scale in a data file. `items` are the items' names
        (space between), `labels` their labels or questions (" | " between),
        `answers` the labelled answers ("1 = Never; 5 = Always"), `osd_file`
        the site's address of its OpenScales file (data/osd/...),
        `instrument` the name of the instrument it measures, for a name from
        the paper or from metacheck's list (not for a name made of the
        words its column names begin with: "Comm", "Agree", nor for a name
        of what is measured, name_source "topic": "artificial
        intelligence"), the same for every version of the instrument (see
        bare_name()), and `group_key` the same for every scale of one
        instrument, the same for every scale named after one topic, and of
        its own for a set without a name
  items(scale_id, position, item, text, reversed)
        the items, with their wording from the OpenScales record
  answer_options(scale_id, value, label)
        the labelled answers
  scale_text
        FTS5 without the texts themselves (content=''), rowid = scale_id: it
        finds which scales a search matches, with the code's rules (words are
        letters, digits and "_"; "panas*" a prefix, "strongly agree" a
        phrase). Its text is the name, the code, the items' names, labels and
        wording, the answers and the data file's name; a name with "_" is also
        given in its parts, so "panas" finds the item panas_1.

The full OpenScales records are kept apart, as data/osd/<study>/<code>.osd
(build_index.copy_osd()), and fetched only when one is opened, as the code's
texts are kept apart in blocks.
"""
import gzip
import json
import os
import re
import shutil
import sqlite3

from build_code_db import chunk_file, remove_chunks

CHUNK = 10 * 1024 * 1024
PAGE = 1024
# the chunks' extension: a type GitHub Pages does not compress (build_code_db.py)
SUFFIX = ".png"


# The words left out of an instrument's name to tell its versions apart:
# metacheck's .acronym_bare_name() (scale-names.R), with "extra" and "ultra".
# Apostrophes and a plural s are left out too, as metacheck's
# .scale_name_key() does ("Big Five Aspects Scale", "Big Five Aspect Scales").
BARE_DROP = re.compile(r"\b(revised|short|extra|ultra|form|version|brief|scale|scales|questionnaire"
                       r"|inventory|index|test|measure|survey|checklist|schedule|[0-9]+|[ivx]+)\b|[^a-z0-9 ]")


def bare_name(name):
    """What the versions and subscales of one instrument have in common: its
    name before a colon (the subscale), without bracketed text, version
    numbers and the words for its version and kind. "Big Five Inventory-2",
    "Big Five Inventory 10" and "Big Five Inventory-2 Extra-Short (PIAAC)"
    are "big five"; "Big Five Aspect Scales: Openness" and "Big Five Aspects
    Scale" are "big five aspect"."""
    x = re.sub(r"\([^)]*\)", " ", name.split(":")[0].lower())
    x = re.sub(r"['\u2019]", "", x)
    x = re.sub(r"\s+", " ", BARE_DROP.sub(" ", x)).strip()
    x = " ".join(w[:-1] if len(w) > 3 and w.endswith("s") and not w.endswith("ss") else w
                 for w in x.split())
    return x or name.lower()


def instrument_names(xs):
    """The name shown for each instrument (bare_name()): the most common of its
    names before a colon, and of those the shortest ("Big Five Inventory", not
    "Big Five Inventory-2"). `xs` are scale_fields() of every scale."""
    count = {}
    for x in xs:
        if is_instrument(x):
            n = x["name"].split(":")[0].strip()
            count.setdefault(bare_name(x["name"]), {}).setdefault(n, 0)
            count[bare_name(x["name"])][n] += 1
    return {k: min(c, key=lambda n: (-c[n], len(n), n)) for k, c in count.items()}


def is_instrument(x):
    """Whether a scale's name is an instrument's: from the paper or metacheck's
    list, not the words its column names begin with, and not a topic (what
    the paper says is measured, which metacheck says is no instrument's name)."""
    return bool(x["name"]) and x["name_source"] not in ("column_names", "topic")


def texts(xs):
    """A list of names or labels as text: a null left out, a number written
    as text (a crate or record written by hand may hold either)."""
    return [x if isinstance(x, str) else json.dumps(number(x)) for x in xs or [] if x is not None]


def osd_answers(rec):
    """The labelled answer options of an OpenScales record, as (value, label),
    lowest first: likert_options' labels are translation keys (null: a point
    shown by its number only; a key without a text in the record is left
    out)."""
    if not isinstance(rec, dict):
        return []
    lik = (rec.get("definition") or {}).get("likert_options") or {}
    text = ((rec.get("translations") or {}).get("default")) or {}
    lo = lik.get("min")
    if not isinstance(lo, (int, float)) or isinstance(lo, bool):
        return []
    return [(lo + n, text[key]) for n, key in enumerate(lik.get("labels") or [])
            if isinstance(key, str) and isinstance(text.get(key), str) and text[key]]


def osd_items(rec):
    """The wording of the items of an OpenScales record as {id: text}. An item
    whose text metacheck took from its column name, having no wording
    (_metacheck.item_text_from_column_name), is left out, as is a text that
    is the item's id."""
    if not isinstance(rec, dict):
        return {}
    text = ((rec.get("translations") or {}).get("default")) or {}
    named = (rec.get("_metacheck") or {}).get("item_text_from_column_name") or []
    named = set(named if isinstance(named, list) else [named])
    out = {}
    for it in (rec.get("definition") or {}).get("items") or []:
        if not isinstance(it, dict) or not isinstance(it.get("id"), str) or not isinstance(it.get("text_key"), str):
            continue
        t = text.get(it["text_key"])
        if isinstance(t, str) and t.strip() and t != it["id"] and it["id"] not in named:
            out[it["id"]] = t
    return out


def number(x):
    """A whole number as an int ("1", not "1.0"), else as it is."""
    return int(x) if isinstance(x, float) and x.is_integer() else x


def scale_fields(d, s):
    """What the database and the JSON lines say of scale `s` of the study
    whose detail is `d`."""
    files = d.get("files") or []
    fi = s.get("file")
    rel, resp = s.get("rel") or {}, s.get("resp") or {}
    one = lambda x: (texts([x]) or [None])[0]
    return {"data_file": files[fi].get("p") if isinstance(fi, int) and 0 <= fi < len(files) else None,
            "name": one(s.get("name")), "code": one(s.get("code")), "name_source": s.get("ns"),
            "name_confidence": s.get("conf"), "n_items": s.get("k"), "items": texts(s.get("items")),
            "response_min": resp.get("min"), "response_max": resp.get("max"),
            "response_points": resp.get("points"), "alpha": rel.get("alpha"),
            "omega_total": rel.get("omegaTotal"), "n_complete": rel.get("nComplete"),
            "reversed_items": texts(s.get("rev")), "scoring": s.get("sc"),
            "selection_probability": s.get("p"),
            "osd_file": s.get("osd"), "occasion": one(s.get("oc"))}


def scale_labels(d, k):
    """The labels (else questions) of the items of the study's k-th scale, from
    its variables."""
    return [(texts([v.get("label") or v.get("question")]) or [""])[0]
            for v in d.get("variables") or [] if v.get("sc") == k]


def build(rows, out_dir):
    os.makedirs(out_dir, exist_ok=True)
    remove_chunks(out_dir, "scales")
    for f in os.listdir(out_dir):
        if f.startswith("openscales."):
            os.remove(os.path.join(out_dir, f))
    db_path = os.path.join(out_dir, "scales.sqlite3")
    con = sqlite3.connect(db_path)
    con.execute(f"PRAGMA page_size = {PAGE}")
    con.execute("PRAGMA journal_mode = OFF")
    con.executescript("""
        CREATE TABLE studies (study INTEGER PRIMARY KEY, study_id TEXT, src TEXT, source TEXT,
          title TEXT, doi TEXT, url TEXT);
        CREATE TABLE scales (scale_id INTEGER PRIMARY KEY, study INTEGER, study_id TEXT, src TEXT,
          data_file TEXT, name TEXT, code TEXT, name_source TEXT, name_confidence TEXT,
          n_items INTEGER, items TEXT, labels TEXT, answers TEXT, response_min REAL,
          response_max REAL, response_points INTEGER, alpha REAL, omega_total REAL,
          n_complete INTEGER, reversed_items TEXT, scoring TEXT,
          selection_probability REAL, osd_file TEXT, group_key TEXT, occasion TEXT, instrument TEXT);
        CREATE TABLE items (scale_id INTEGER, position INTEGER, item TEXT, text TEXT, reversed INTEGER);
        CREATE TABLE answer_options (scale_id INTEGER, value REAL, label TEXT);
    """)
    con.execute("CREATE VIRTUAL TABLE scale_text USING fts5(text, content = '', "
                "tokenize = \"unicode61 tokenchars '_'\")")

    jsonl = gzip.open(os.path.join(out_dir, "openscales.jsonl.gz"), "wt", encoding="utf-8", compresslevel=9)
    seen = set()
    # a scale counts once per data file: its occasions in one file are one scale
    uses = set()
    fields = [scale_fields(d, s) for _, d, _, s, _ in rows]
    shown = instrument_names(fields)
    for scale_id, ((study, d, k, s, rec), x) in enumerate(zip(rows, fields), 1):
        if study not in seen:
            seen.add(study)
            con.execute("INSERT INTO studies VALUES (?, ?, ?, ?, ?, ?, ?)",
                        (study, d.get("id"), d.get("src"), d.get("src_label"), d.get("title"), d.get("doi"),
                         d.get("url") if isinstance(d.get("url"), str) else None))
        labels = scale_labels(d, k)
        answers = osd_answers(rec)
        wording = osd_items(rec)
        answers_text = "; ".join(f"{number(v)} = {t}" for v, t in answers)
        # an instrument is one group, all its versions together, and so is a
        # topic; a set without a name is one group in its study with its
        # occasions and its other files (one .osd file)
        x["instrument"] = shown[bare_name(x["name"])] if is_instrument(x) else None
        topic = bool(x["name"]) and x["name_source"] == "topic"
        group = ("n:" + bare_name(x["name"])) if x["instrument"] else \
            ("t:" + bare_name(x["name"])) if topic else \
            (f"o:{study}:{x['osd_file']}" if x["osd_file"] else f"u:{scale_id}")
        uses.add((study, x["data_file"], group))
        con.execute("INSERT INTO scales VALUES (" + ", ".join("?" * 26) + ")",
                    (scale_id, study, d.get("id"), d.get("src"), x["data_file"], x["name"], x["code"],
                     x["name_source"], x["name_confidence"], x["n_items"], " ".join(x["items"]),
                     " | ".join(t for t in labels if t)[:2000] or None, answers_text or None,
                     x["response_min"], x["response_max"], x["response_points"], x["alpha"],
                     x["omega_total"], x["n_complete"], "; ".join(x["reversed_items"]) or None,
                     x["scoring"], x["selection_probability"], x["osd_file"], group, x["occasion"],
                     x["instrument"]))
        rev = set(x["reversed_items"])
        con.executemany("INSERT INTO items VALUES (?, ?, ?, ?, ?)",
                        [(scale_id, n, it, wording.get(it), int(it in rev)) for n, it in enumerate(x["items"], 1)])
        con.executemany("INSERT INTO answer_options VALUES (?, ?, ?)", [(scale_id, v, t) for v, t in answers])
        names = [x["name"] or "", x["instrument"] or "", x["code"] or ""] + x["items"]
        text = " ".join(names + [n.replace("_", " ") for n in names if "_" in n] + labels
                        + [t for t in wording.values() if t] + [t for _, t in answers]
                        + [os.path.basename(x["data_file"] or "")])
        con.execute("INSERT INTO scale_text (rowid, text) VALUES (?, ?)", (scale_id, text))
        line = {"study_id": d.get("id"), "source": d.get("src_label"), "title": d.get("title"),
                "doi": d.get("doi"), "url": d.get("url"), **x, "osd": rec}
        jsonl.write(json.dumps(line, ensure_ascii=False, separators=(",", ":")) + "\n")
    jsonl.close()
    # what the Scales tab counts and groups by, and filters on (app.js
    # renderScales), in one index, so that its first view reads the index and
    # not every row with its long labels
    con.execute("CREATE INDEX scales_group ON scales (group_key, name, study, src)")
    con.execute("CREATE INDEX scales_study ON scales (study)")
    con.execute("CREATE INDEX items_scale ON items (scale_id)")
    con.execute("CREATE INDEX answers_scale ON answer_options (scale_id)")
    con.execute("INSERT INTO scale_text (scale_text) VALUES ('optimize')")
    con.commit()
    con.execute("VACUUM")
    con.close()

    size = os.path.getsize(db_path)
    with open(db_path, "rb") as src, gzip.open(os.path.join(out_dir, "openscales.sqlite.gz"), "wb", compresslevel=9) as dst:
        shutil.copyfileobj(src, dst)
    name, parts = chunk_file(db_path, "scales", out_dir)
    config = {"serverMode": "chunked", "requestChunkSize": PAGE * 4, "databaseLengthBytes": size,
              "serverChunkSize": CHUNK, "urlPrefix": f"data/scales/{name}", "suffixLength": 3,
              "urlSuffix": SUFFIX, "scales": len(uses), "studies": len(seen),
              "download": {"sqlite": "data/scales/openscales.sqlite.gz", "jsonl": "data/scales/openscales.jsonl.gz"}}
    with open(os.path.join(out_dir, "scales.json"), "w", encoding="utf-8") as f:
        json.dump(config, f)
    print(f"scales database: {len(uses)} scales ({len(rows)} with occasions apart) of {len(seen)} studies; {size / 1e6:.1f} MB in {parts} chunks",
          flush=True)
    return config
