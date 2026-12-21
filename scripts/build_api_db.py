"""One SQLite database of everything the site shows, for the search API.

The site's own files are cut to what a browser can read (vars.json column by
column, a study's page compressed in parts, the code's and the scales'
indexes without their texts). This database holds the same in plain tables,
with a full-text index on each table people search, so that a server
(Datasette) can answer any read-only query. It is made in the same pass over
the crates as the site (build_index.build()), from the same records, so it
shows what the site shows and leaves out what the site leaves out (the
authors' email addresses).

    db = ApiDb(path)
    db.add(i, summary, detail, scale_ids)   per study, after copy_osd()
    db.finish(with_code, with_refs, meta)   after write_references()

Tables (every study_id is the study's id on the site, as in its address
https://www.scienceverse.org/scienceverse-database/#/s/<study_id>):
  meta(key, value)            when it was built, the totals, the schema version
  studies                     one row per study (crate): title, source, DOI,
                              licence, counts, what its code does
  authors                     the study's authors in order: name, ORCID,
                              affiliation
  files                       every file the study shares, or that its
                              repository lists: path, format, kind, size,
                              where it can be got, rows and variables
  variables                   every variable of every data file: name, label,
                              question, level, role, concept, statistics,
                              value codes, and its scale
  scales                      every scale metacheck found in a data file
  scale_items                 the items of each scale, with their wording
  tasks                       every experimental task metacheck found in the
                              trial-level data files: its names, software,
                              participants, trials, columns, means
  task_conditions             the conditions of each task, with their means
  code_files                  every code file: path, language, size, SHA-256
  code_texts                  the text of each distinct code file, by SHA-256
  works                       every work the studies cite, once, with the
                              number of studies that cite it
  study_references            the works each study's paper cites, in order
Full-text indexes (FTS5; words are letters and digits, so "_" separates two
words and stroop finds stroop_RT): studies_fts,
variables_fts, scales_fts, tasks_fts, works_fts, code_texts_fts, each with the rows of
the table it is named after (content=, so Datasette searches the table with
?_search=).
"""
import gzip
import json
import os
import sqlite3
import urllib.parse

import build_scales_db
import build_tasks_db
from extract_code import is_library

SITE = "https://www.scienceverse.org/scienceverse-database/"
SCHEMA_VERSION = "1"
# words are letters and digits: "_" separates words, so that a search for
# stroop finds stroop_RT and naming_stroop, and the whole name, searched for,
# is the phrase "stroop rt" (issue #7)
TOKENS = "unicode61"

TABLES = """
CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT);
CREATE TABLE studies (
  study_id TEXT PRIMARY KEY, source TEXT, source_label TEXT, key TEXT, title TEXT,
  authors TEXT, doi TEXT, url TEXT, site_url TEXT, keywords TEXT, licence TEXT,
  date_published TEXT, description TEXT, metacheck_version TEXT,
  n_files INTEGER, n_files_not_stored INTEGER, n_files_not_downloaded INTEGER,
  n_tables INTEGER, n_variables INTEGER, largest_table_rows INTEGER,
  label_coverage INTEGER, has_readme INTEGER, has_codebook INTEGER,
  languages TEXT, packages TEXT, methods TEXT, repositories TEXT,
  n_code_files INTEGER, n_references INTEGER, n_scales INTEGER,
  n_named_scales INTEGER, n_rating_columns_not_in_scale INTEGER);
CREATE TABLE authors (
  study_id TEXT, position INTEGER, name TEXT, orcid TEXT, affiliation TEXT);
CREATE TABLE files (
  file_id INTEGER PRIMARY KEY, study_id TEXT, path TEXT, name TEXT, size INTEGER,
  format TEXT, kind TEXT, sha256 TEXT, url TEXT, repository_url TEXT,
  archive_url TEXT, stored INTEGER, not_stored_reason TEXT, downloaded INTEGER,
  not_downloaded_reason TEXT, rows INTEGER, n_variables INTEGER, n_columns INTEGER,
  table_kind TEXT, unit_variable TEXT, rows_per_unit REAL, language TEXT,
  n_scales INTEGER, n_rating_columns_not_in_scale INTEGER);
CREATE TABLE variables (
  variable_id INTEGER PRIMARY KEY, study_id TEXT, file_id INTEGER, file_name TEXT,
  sheet TEXT, name TEXT, label TEXT, question TEXT, level TEXT, level_evidence TEXT,
  representation TEXT, role TEXT, concept TEXT, unit TEXT, shape TEXT,
  n INTEGER, mean REAL, sd REAL, min REAL, max REAL, mode TEXT,
  value_codes TEXT, value_counts TEXT, missing TEXT, examples TEXT,
  label_source TEXT, labels_from TEXT, score_of TEXT, quality TEXT,
  scale_id INTEGER, rating_not_in_scale INTEGER);
CREATE TABLE scales (
  scale_id INTEGER PRIMARY KEY, study_id TEXT, file_id INTEGER, data_file TEXT,
  name TEXT, instrument TEXT, code TEXT, abbreviation TEXT, name_source TEXT,
  name_confidence TEXT, n_items INTEGER, reference_item_count INTEGER, items TEXT,
  reversed_items TEXT, answers TEXT, response_min REAL, response_max REAL,
  response_points INTEGER, alpha REAL, omega_total REAL, n_complete INTEGER,
  scoring TEXT, occasion TEXT, selection_probability REAL, proposed_by TEXT,
  osd_url TEXT);
CREATE TABLE scale_items (
  scale_id INTEGER, position INTEGER, item TEXT, text TEXT, reversed INTEGER);
CREATE TABLE tasks (
  task_id INTEGER PRIMARY KEY, study_id TEXT, file_id INTEGER, data_file TEXT,
  n_files INTEGER, name TEXT, name_source TEXT, standard_name TEXT,
  name_confidence TEXT, name_in_paper TEXT, standard_url TEXT, software TEXT, program TEXT,
  n_participants INTEGER, trials_median REAL, trials_min REAL, trials_max REAL,
  practice_trials REAL, n_blocks REAL, n_stimuli REAL, n_response_options REAL,
  participant_variable TEXT, rt_variable TEXT, accuracy_variable TEXT,
  condition_variable TEXT, conditions TEXT, rt_mean REAL, rt_sd REAL, rt_unit TEXT,
  accuracy_mean REAL, accuracy_sd REAL, accuracy_chance REAL, reliability_rt REAL,
  reliability_accuracy REAL, no_response REAL, faster_than_200ms REAL,
  n_summary_columns INTEGER, phases TEXT, n_version_files INTEGER);
CREATE TABLE task_conditions (
  task_id INTEGER, position INTEGER, name TEXT, trials_per_participant REAL,
  rt_mean REAL, rt_sd REAL, accuracy_mean REAL, accuracy_sd REAL);
CREATE TABLE code_files (
  code_file_id INTEGER PRIMARY KEY, study_id TEXT, path TEXT, language TEXT,
  size INTEGER, sha256 TEXT);
CREATE TABLE code_texts (code_text_id INTEGER PRIMARY KEY, sha256 TEXT UNIQUE, text TEXT);
CREATE TABLE works (
  work_id INTEGER PRIMARY KEY, doi TEXT, title TEXT, authors TEXT, year TEXT,
  journal TEXT, n_studies INTEGER);
CREATE TABLE study_references (
  study_id TEXT, position INTEGER, work_id INTEGER, doi TEXT, type TEXT, title TEXT,
  authors TEXT, year TEXT, journal TEXT, volume TEXT, issue TEXT, pages TEXT,
  url TEXT, described_from TEXT, text TEXT);
"""

# (index, table, its key column, the columns searched)
FTS = [
    ("studies_fts", "studies", "rowid", ["title", "authors", "keywords", "description", "doi"]),
    ("variables_fts", "variables", "variable_id", ["name", "label", "question", "value_codes"]),
    ("scales_fts", "scales", "scale_id", ["name", "instrument", "code", "abbreviation", "items", "answers"]),
    ("tasks_fts", "tasks", "task_id", ["name", "standard_name", "name_in_paper", "software", "rt_variable", "accuracy_variable",
                                       "condition_variable", "conditions"]),
    ("works_fts", "works", "work_id", ["title", "authors", "journal", "doi"]),
    ("code_texts_fts", "code_texts", "code_text_id", ["text"]),
]


def text(x):
    """A list as one text ("; " between), a dict as JSON, else as it is."""
    if x is None:
        return None
    if isinstance(x, (list, tuple)):
        return "; ".join(str(v) for v in x if v is not None) or None
    if isinstance(x, dict):
        return json.dumps(x, ensure_ascii=False)
    return x


def row(*xs):
    """The values of a row, a whole number too large for SQLite's integers
    (some data hold identifiers of 20 digits) as a decimal number."""
    return tuple(float(x) if isinstance(x, int) and not isinstance(x, bool) and abs(x) >= 2 ** 63 else x
                 for x in xs)


def flag(x):
    return None if x is None else int(bool(x))


class ApiDb:
    def __init__(self, path):
        self.path = path
        if os.path.exists(path):
            os.remove(path)
        os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
        self.con = sqlite3.connect(path)
        self.con.execute("PRAGMA journal_mode = OFF")
        self.con.execute("PRAGMA synchronous = OFF")
        self.con.executescript(TABLES)
        self.next_file = 1
        self.next_scale = 1
        self.next_task = 1
        self.named = []   # (scale_id, scale_fields()) of each scale, for the instruments' names

    def add(self, summary, detail):
        """One study: its row, authors, files, scales with their items, and
        variables (linked to their file and scale)."""
        con, sid = self.con, summary["id"]
        code = detail.get("code") or {}
        con.execute("INSERT INTO studies VALUES (" + ", ".join("?" * 32) + ")", row(
            sid, summary.get("src"), detail.get("src_label"), summary.get("key"), detail.get("title"),
            text(summary.get("a")), detail.get("doi"),
            detail.get("url") if isinstance(detail.get("url"), str) else None,
            SITE + "#/s/" + urllib.parse.quote(sid), text(detail.get("keywords")), detail.get("licence"),
            detail.get("date") if isinstance(detail.get("date"), str) else None,
            detail.get("description") if isinstance(detail.get("description"), str) else None,
            detail.get("metacheck"), summary.get("nf"), summary.get("ns"), summary.get("nd"),
            summary.get("nt"), summary.get("nv"), summary.get("N"), summary.get("cov"),
            flag(summary.get("rm")), flag(summary.get("cb")), text(summary.get("lg")),
            text(summary.get("pk")), text(summary.get("mt")), text(summary.get("rp")),
            code.get("files"), summary.get("nr"), summary.get("sc"), summary.get("scn"),
            summary.get("fr")))
        con.executemany("INSERT INTO authors VALUES (?, ?, ?, ?, ?)",
                        [(sid, n, p.get("name"), p.get("orcid"), p.get("affiliation"))
                         for n, p in enumerate(detail.get("authors") or [], 1)])
        files = detail.get("files") or []
        file_ids = list(range(self.next_file, self.next_file + len(files)))
        self.next_file += len(files)
        con.executemany("INSERT INTO files VALUES (" + ", ".join("?" * 24) + ")", [row(
            fid, sid, f.get("p"), (f.get("p") or "").rsplit("/", 1)[-1], f.get("s"), f.get("f"), f.get("k"),
            f.get("h"), f.get("u"), f.get("ru"), f.get("au"), flag(f.get("st")), f.get("r"),
            0 if f.get("dl") is False else 1, f.get("dr"), f.get("n"), f.get("v"), f.get("cc"),
            f.get("tk"), f.get("tu"), f.get("tr"), f.get("lang"), f.get("nsc"), f.get("nfr"))
            for fid, f in zip(file_ids, files)])

        def file_of(k):
            return (file_ids[k], files[k].get("p")) if isinstance(k, int) and 0 <= k < len(files) else (None, None)

        scale_ids = []
        for s in detail.get("scales") or []:
            scale_id = self.next_scale
            self.next_scale += 1
            scale_ids.append(scale_id)
            x = build_scales_db.scale_fields(detail, s)
            fid, _ = file_of(s.get("file"))
            answers = s.get("ans") or []
            resp = s.get("resp") or {}
            con.execute("INSERT INTO scales VALUES (" + ", ".join("?" * 26) + ")", row(
                scale_id, sid, fid, x["data_file"], x["name"],
                None, x["code"], s.get("abbr"),
                x["name_source"], x["name_confidence"], x["n_items"], s.get("refk"),
                " ".join(x["items"]) or None, text(x["reversed_items"]),
                "; ".join(f"{v} = {t}" for v, t in answers) or None,
                x["response_min"], x["response_max"], x["response_points"], x["alpha"],
                x["omega_total"], x["n_complete"], x["scoring"], x["occasion"],
                x["selection_probability"], text(s.get("by")),
                SITE + s["osd"] if s.get("osd") else None))
            self.named.append((scale_id, x))
            rev = set(x["reversed_items"])
            wording = s.get("wd") or {}
            con.executemany("INSERT INTO scale_items VALUES (?, ?, ?, ?, ?)",
                            [(scale_id, n, it, wording.get(it), int(it in rev))
                             for n, it in enumerate(x["items"], 1)])

        # the experimental tasks, with the first of each task's files
        for t in detail.get("tasks") or []:
            task_id = self.next_task
            self.next_task += 1
            x = build_tasks_db.task_fields(detail, t)
            fid, _ = file_of((t.get("files") or [None])[0])
            con.execute("INSERT INTO tasks VALUES (" + ", ".join("?" * (3 + len(build_tasks_db.TASK_COLUMNS))) + ")",
                        row(task_id, sid, fid, *build_tasks_db.task_values(x)))
            con.executemany("INSERT INTO task_conditions VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                            [(task_id,) + c for c in x["condition_rows"]])

        rows = []
        for v in detail.get("variables") or []:
            st = v.get("stats") or {}
            fid, path = file_of(v.get("file"))
            sc = v.get("sc")
            rows.append(row(
                sid, fid, path.rsplit("/", 1)[-1] if path else None, v.get("sheet"), v.get("name"),
                v.get("label"), v.get("question"), v.get("level"), v.get("evidence"), v.get("rep"),
                v.get("role"), v.get("concept"), v.get("unit"), v.get("shape"), st.get("n"),
                st.get("mean"), st.get("sd"), v.get("min"), v.get("max"), v.get("mode"),
                "; ".join(f"{a} = {b}" for a, b in v.get("codes") or []) or None,
                json.dumps(v["freq"], ensure_ascii=False) if v.get("freq") else None,
                text(v.get("missing")), text(v.get("examples")), v.get("label_from"),
                text(v.get("labels_from")), text(v.get("score_of")), text(v.get("quality")),
                scale_ids[sc] if isinstance(sc, int) and 0 <= sc < len(scale_ids) else None,
                flag(v.get("fr"))))
        con.executemany("INSERT INTO variables (study_id, file_id, file_name, sheet, name, label, question, "
                        "level, level_evidence, representation, role, concept, unit, shape, n, mean, sd, min, "
                        "max, mode, value_codes, value_counts, missing, examples, label_source, labels_from, "
                        "score_of, quality, scale_id, rating_not_in_scale) VALUES ("
                        + ", ".join("?" * 30) + ")", rows)

    def finish(self, with_code, with_refs, meta):
        """The code files and their texts (each distinct text once, a copy of
        a library left out, as the site's code index does), the works cited
        and each study's references (after build_index.write_references(),
        which gives each reference its work's place `w` and the number of
        studies citing it `n`), the full-text indexes and the meta table."""
        con = self.con
        # an instrument's name, the same for all its versions, as the site's
        # Scales tab shows it (build_scales_db.instrument_names())
        shown = build_scales_db.instrument_names([x for _, x in self.named])
        con.executemany("UPDATE scales SET instrument = ? WHERE scale_id = ?", [
            (shown[build_scales_db.bare_name(x["name"])], i)
            for i, x in self.named if build_scales_db.is_instrument(x)])
        seen = set()
        for _, sid, code_file in with_code:
            with gzip.open(code_file, "rt", encoding="utf-8") as f:
                for line in f:
                    if not line.strip():
                        continue
                    r = json.loads(line)
                    if is_library(r["p"], r["lang"], r["size"]):
                        continue
                    if r["sha256"] not in seen:
                        seen.add(r["sha256"])
                        con.execute("INSERT INTO code_texts (sha256, text) VALUES (?, ?)",
                                    (r["sha256"], r.get("text") or ""))
                    con.execute("INSERT INTO code_files (study_id, path, language, size, sha256) "
                                "VALUES (?, ?, ?, ?, ?)", (sid, r["p"], r["lang"], r["size"], r["sha256"]))
        works = {}
        for _, sid, refs in with_refs:
            for n, r in enumerate(refs, 1):
                w = r.get("w")
                if w is not None and (w not in works or (works[w][0].get("s") != "c" and r.get("s") == "c")):
                    works[w] = (r, r.get("n"))
                con.execute("INSERT INTO study_references VALUES (" + ", ".join("?" * 15) + ")", (
                    sid, n, None if w is None else w + 1, r.get("d"), r.get("ty"), r.get("t"), text(r.get("a")),
                    text(r.get("y")), r.get("j"), text(r.get("v")), text(r.get("i")), text(r.get("pg")),
                    r.get("u"), {"c": "Crossref", "p": "paper"}.get(r.get("s")), r.get("x")))
        con.executemany("INSERT INTO works VALUES (?, ?, ?, ?, ?, ?, ?)", [
            (w + 1, r.get("d"), r.get("t") or r.get("x"), text(r.get("a")), text(r.get("y")), r.get("j"), n)
            for w, (r, n) in sorted(works.items())])

        for idx, sql in [
                ("authors_study", "authors (study_id)"), ("files_study", "files (study_id)"),
                ("variables_study", "variables (study_id)"), ("variables_file", "variables (file_id)"),
                ("variables_scale", "variables (scale_id)"), ("variables_name", "variables (name)"),
                ("scales_study", "scales (study_id)"), ("scales_instrument", "scales (instrument)"),
                ("scale_items_scale", "scale_items (scale_id)"), ("code_files_study", "code_files (study_id)"),
                ("tasks_study", "tasks (study_id)"), ("tasks_standard", "tasks (standard_name)"),
                ("task_conditions_task", "task_conditions (task_id)"),
                ("code_files_sha", "code_files (sha256)"), ("refs_study", "study_references (study_id)"),
                ("refs_work", "study_references (work_id)"), ("works_doi", "works (doi)"),
                ("studies_source", "studies (source)")]:
            con.execute(f"CREATE INDEX {idx} ON {sql}")
        for idx, table, key, cols in FTS:
            con.execute(f"CREATE VIRTUAL TABLE {idx} USING fts5({', '.join(cols)}, content=\"{table}\", "
                        f"content_rowid=\"{key}\", tokenize=\"{TOKENS}\")")
            con.execute(f"INSERT INTO {idx} ({idx}) VALUES ('rebuild')")
            con.execute(f"INSERT INTO {idx} ({idx}) VALUES ('optimize')")
        counts = {t: con.execute(f"SELECT count(*) FROM {t}").fetchone()[0]
                  for t in ["studies", "files", "variables", "scales", "tasks", "code_files", "code_texts",
                            "works", "study_references"]}
        con.executemany("INSERT INTO meta VALUES (?, ?)", [
            ("built", meta.get("built")), ("schema_version", SCHEMA_VERSION), ("site", SITE),
            ("source", "https://github.com/scienceverse/scienceverse-database")]
            + [(f"rows_{t}", str(n)) for t, n in counts.items()])
        con.commit()
        con.execute("VACUUM")
        con.close()
        print(f"API database: {os.path.getsize(self.path) / 1e6:.0f} MB; "
              + ", ".join(f"{n} {t}" for t, n in counts.items()), flush=True)
        return counts
