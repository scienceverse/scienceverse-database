"""Build the search index of the Scienceverse database from RO-Crates.

Finds every ro-crate-metadata.json under the given folders of pCloud (or of
a local copy of them), reads it, and writes the files the website reads:

  data/meta.json            when the index was built, and the totals
  data/crates.json          one row per crate: title, authors, source, counts
  data/vars.json            every variable, column by column, for the search
  data/crate/<slug>.json    one crate in full: its files, variables and study
  data/crate/<slug>.refs.json.zst  the works its paper cites
  data/refs.json.zst        every work the studies cite, with the studies
  data/scales/               every scale metacheck found in the data files
                            (metacheck 0.5.2.32 and later), with its study: a
                            database the site queries and that can be
                            downloaded (build_scales_db.py)
  data/tasks/                every experimental task metacheck found in the
                            trial-level data files (metacheck 0.6.1.2 and
                            later, repo_file_metadata(tasks = TRUE)), with its
                            study: a database the site queries
                            (build_tasks_db.py)
  data/osd/<slug>/<code>.osd  each scale's definition in the OpenScales
                            format, as the crate's openscales/<code>/<code>.osd
                            (metacheck 0.5.2.39 and later), without spacing

A crate is any ro-crate-metadata.json metacheck wrote, by repo_file_metadata()
or FAIR_repo(). Its folder's name is its key ("235xv_v1", "1009") and the
folder above that its source ("psyarxiv", "researchbox"). Of the crate's
people the site shows names, ORCIDs and affiliations, not their email
addresses; what comes from the shared files is shown as the crate has it.

Online (the GitHub Action), with the secrets PCLOUD_TOKEN and PCLOUD_HOST (as
psyarxiv-reproducibility uses them; the token's root is pCloud's folder
Applications/metacheck):
    python scripts/build_index.py --out _site/data --cache .crate_cache

Locally, from the folder pCloud's drive shows as Applications/metacheck:
    python scripts/build_index.py --out site/data --local "P:/Applications/metacheck"

Only a crate whose pCloud hash changed is downloaded again (the cache holds
the others, by hash).
"""
import argparse
import concurrent.futures
import datetime
import gzip
import http.client
import json
import os
import re
import sys
import time
import urllib.parse
import urllib.request

from code_features import features
import build_api_db
import build_code_db
import build_scales_db
import build_tasks_db

ROOTS = ["/metacheck_downloads", "/rocrates"]
CRATE = "ro-crate-metadata.json"
# the code of a study, beside its crate (scripts/extract_code.py)
CODE = "code.jsonl.gz"
# the folder beside the crate with each scale's OpenScales definition
# (openscales/<code>/<code>.osd, metacheck 0.5.2.39 and later)
OSD_DIR = "openscales"
# the most files of one task that a study's page lists (a task mostly has one
# file per participant; the page says how many there are)
TASK_FILES = 20
UA = "scienceverse-database-index/1.0"
SOURCES = {"psyarxiv": "PsyArXiv", "medrxiv": "medRxiv", "socarxiv": "SocArXiv", "edarxiv": "EdArXiv",
           "ecoevorxiv": "EcoEvoRxiv", "metaarxiv": "MetaArXiv", "sportrxiv": "SportRxiv",
           "researchbox": "ResearchBox", "glasgow_spn": "Glasgow SPN corpus",
           "psychsci": "Psychological Science", "joc": "Journal of Cognition",
           "openmind": "Open Mind", "collabra": "Collabra: Psychology", "animcog": "Animal Cognition"}
# a variable's level of measurement, type and role in vars.json (0: none)
# (app.js has the same lists, in the same order). "continuous" is DDI's name
# for interval or ratio; "unknown", "empty" and "constant" are metacheck's own
# (no level can be told; no values; one value). A crate written before
# metacheck 0.5.2 has only the first four levels and the first four roles.
LEVELS = {"nominal": 1, "ordinal": 2, "interval": 3, "ratio": 4, "continuous": 5,
          "unknown": 6, "empty": 7, "constant": 8}
TYPES = {"numeric": 1, "text": 2, "datetime": 3}
ROLES = {"measure": 1, "identifier": 2, "condition": 3, "timestamp": 4, "design": 5}
# the room each takes in vars.json's packed number "a" (app.js PACK): a level
# below 10, a type below 4, a role below 8, a unit below 5, a shape below 20
PACK = {"level": 10, "type": 4, "role": 8, "unit": 5, "shape": 20}
# the longest most frequent value kept in vars_stats.json
MODE_MAX = 40
# the kinds of file metacheck tells apart, in the order of crates.json's "kd"
KINDS = ["data", "code", "documentation", "materials", "output"]
# every file the build left out and why, reported together at its end
# (left_out_report): a crate missing from the site is otherwise one line deep
# in the log, and stays missing build after build without anyone seeing it
LEFT_OUT = []


def left_out(msg):
    print(msg, file=sys.stderr)
    LEFT_OUT.append(msg)


def left_out_report():
    """The files the build left out, at the end of its output and, on GitHub,
    in the run's summary and as a warning each (a crate pCloud serves damaged,
    while the copy on the computer that wrote it is whole, is repaired by
    writing the crate again: metacheck 0.6.0.2 and later write a new crate
    whenever it is written again, which pCloud then stores anew)."""
    if not LEFT_OUT:
        return
    files = f"{len(LEFT_OUT)} file{'' if len(LEFT_OUT) == 1 else 's'}"
    print(f"{files} left out:", flush=True)
    for msg in LEFT_OUT:
        print(f"  {msg}", flush=True)
    if os.environ.get("GITHUB_ACTIONS"):
        for msg in LEFT_OUT:
            # (a workflow command ends at a line break; % starts an escape)
            esc = msg.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")
            print(f"::warning title=Left out of the site::{esc}", flush=True)
    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary:
        with open(summary, "a", encoding="utf-8") as f:
            f.write(f"### {files} left out of the site\n\n")
            f.write("".join(f"- `{m.replace('`', chr(39))}`\n" for m in LEFT_OUT))


# ── pCloud ────────────────────────────────────────────────────────────────────

def pcloud_call(method, params, tries=4):
    # the key goes in the address, which is never printed
    url = (f"https://{os.environ['PCLOUD_HOST']}/{method}?"
           + urllib.parse.urlencode(dict(params, access_token=os.environ["PCLOUD_TOKEN"])))
    for k in range(tries):
        try:
            req = urllib.request.Request(url, headers={"User-Agent": UA})
            with urllib.request.urlopen(req, timeout=120) as r:
                res = json.load(r)
            if res.get("result") != 0:
                raise RuntimeError(f"{method}: pCloud answered {res.get('result')} {res.get('error')}")
            return res
        # (http.client's errors, such as an answer cut off part-way, are not OSErrors)
        except (OSError, ValueError, http.client.HTTPException) as e:
            if k == tries - 1:
                raise RuntimeError(f"{method}: {e}") from None
            time.sleep(2 ** k)


def pcloud_crates(root):
    """Every crate under `root` on pCloud: (path, fileid, hash, code, osd), where
    code is (fileid, hash) of the code.jsonl.gz beside it, or None, and osd
    lists (path from the crate's folder, fileid, hash) of each .osd file in the
    openscales folder beside it."""
    # A folder pCloud does not have (2005) has no crates. Any other failure
    # stops the build: going on would publish the site without that folder's
    # studies and empty their files from the cache.
    try:
        meta = pcloud_call("listfolder", {"path": root, "recursive": 1})["metadata"]
    except RuntimeError as e:
        if "answered 2005 " not in str(e):
            raise
        print(f"{root}: {e}", file=sys.stderr)
        return []
    out = []
    hash_of = lambda c: str(c.get("hash", c.get("modified", "")))

    def osd_files(item, rel):
        for c in item.get("contents") or []:
            if c.get("isfolder"):
                yield from osd_files(c, f"{rel}/{c['name']}")
            elif c["name"].endswith(".osd"):
                yield f"{rel}/{c['name']}", c["fileid"], hash_of(c)

    def walk(item, path):
        names = {c["name"]: c for c in item.get("contents") or [] if not c.get("isfolder")}
        if CRATE in names:
            c = names[CRATE]
            code = names.get(CODE)
            osd = [f for d in item.get("contents") or [] if d.get("isfolder") and d["name"] == OSD_DIR
                   for f in osd_files(d, OSD_DIR)]
            out.append((f"{path}/{CRATE}", c["fileid"], hash_of(c),
                        (code["fileid"], hash_of(code)) if code else None, osd))
        for c in item.get("contents") or []:
            if c.get("isfolder"):
                walk(c, f"{path}/{c['name']}")
    walk(meta, root.rstrip("/"))
    return out


def pcloud_read(fileid, tries=3):
    # a download cut off part-way (http.client.IncompleteRead, which is not an
    # OSError) is tried again, then raised as a RuntimeError, which the callers
    # catch, so that one file cannot stop the build
    for k in range(tries):
        try:
            link = pcloud_call("getfilelink", {"fileid": fileid})
            req = urllib.request.Request(f"https://{link['hosts'][0]}{link['path']}", headers={"User-Agent": UA})
            with urllib.request.urlopen(req, timeout=300) as r:
                return r.read()
        except (OSError, http.client.HTTPException) as e:
            if k == tries - 1:
                raise RuntimeError(f"download of {fileid}: {e!r}") from None
            time.sleep(2 ** k)


def remote_crates(roots, cache):
    """Each crate on pCloud as (path, local copy, local copy of its code.jsonl.gz
    or None, {path of an .osd file from the crate's folder: local copy}),
    downloaded into `cache` unless a file of the same pCloud hash is there
    already. The .osd files, small and many (one per scale), are downloaded
    first, 8 at a time."""
    os.makedirs(cache, exist_ok=True)
    found = [c for r in roots for c in pcloud_crates(r)]
    print(f"{len(found)} crates on pCloud, {sum(1 for c in found if c[3])} with their code, "
          f"{sum(len(c[4]) for c in found)} scale definitions (.osd)", flush=True)
    name = lambda h, ext: re.sub(r"[^A-Za-z0-9_-]", "_", h) + ext
    keep = ({name(c[2], ".json") for c in found} | {name(c[3][1], ".jsonl.gz") for c in found if c[3]}
            | {name(h, ".osd") for c in found for _, _, h in c[4]})
    # a file pCloud no longer has, or has changed, leaves the cache
    for old in os.listdir(cache):
        if old not in keep:
            os.remove(os.path.join(cache, old))
    fetched = 0

    def get(fileid, cached, check):
        nonlocal fetched
        if os.path.exists(cached):
            return cached
        data = pcloud_read(fileid)
        check(data)
        with open(cached + ".part", "wb") as f:
            f.write(data)
        os.replace(cached + ".part", cached)
        fetched += 1
        return cached

    # the .osd files not in the cache yet, 8 at a time (written whole or not at all)
    todo = {}
    for c in found:
        for rel, fileid, h in c[4]:
            cached = os.path.join(cache, name(h, ".osd"))
            if not os.path.exists(cached):
                todo[cached] = (f"{c[0]}: {rel}", fileid)

    def get_osd(cached, fileid):
        data = pcloud_read(fileid)
        json.loads(data)
        with open(cached + ".part", "wb") as f:
            f.write(data)
        os.replace(cached + ".part", cached)
    with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
        jobs = {pool.submit(get_osd, cached, fileid): what for cached, (what, fileid) in todo.items()}
        for job in concurrent.futures.as_completed(jobs):
            try:
                job.result()
                fetched += 1
            except (RuntimeError, OSError, ValueError) as e:
                left_out(f"{jobs[job]} not read ({e})")

    for path, fileid, h, code, osd in found:
        try:
            crate = get(fileid, os.path.join(cache, name(h, ".json")), json.loads)
        except (RuntimeError, OSError, ValueError) as e:
            left_out(f"{path}: not read ({e})")
            continue
        code_file = None
        if code:
            try:
                code_file = get(code[0], os.path.join(cache, name(code[1], ".jsonl.gz")), gzip.decompress)
            except (RuntimeError, OSError, ValueError, EOFError) as e:
                left_out(f"{path}: its code not read ({e})")
        osd_files = {rel: os.path.join(cache, name(h2, ".osd")) for rel, _, h2 in osd}
        yield path, crate, code_file, {r: f for r, f in osd_files.items() if os.path.exists(f)}
    print(f"{fetched} files downloaded, the others from the cache", flush=True)


def local_crates(base, roots):
    for r in roots:
        top = os.path.join(base, *r.strip("/").split("/"))
        for d, _, files in os.walk(top):
            if CRATE in files:
                rel = os.path.relpath(os.path.join(d, CRATE), base).replace(os.sep, "/")
                osd = {}
                for d2, _, files2 in os.walk(os.path.join(d, OSD_DIR)):
                    for f in files2:
                        if f.endswith(".osd"):
                            p = os.path.join(d2, f)
                            osd[os.path.relpath(p, d).replace(os.sep, "/")] = p
                yield ("/" + rel, os.path.join(d, CRATE), (os.path.join(d, CODE) if CODE in files else None),
                       osd)


# ── reading a crate ───────────────────────────────────────────────────────────

def types(e):
    t = e.get("@type", [])
    return t if isinstance(t, list) else [t]


def ref_ids(x):
    if x is None:
        return []
    x = x if isinstance(x, list) else [x]
    return [y["@id"] for y in x if isinstance(y, dict) and "@id" in y]


def decode(p):
    try:
        return urllib.parse.unquote(p)
    except Exception:
        return p


# the fields of the crate's own people that the site leaves out: an author's
# email address and contact point. What comes from the shared files (a
# variable's labels and example values) is shown exactly as the crate has it:
# the data are public as their authors shared them, and are never changed.
PRIVATE = {"email", "contactPoint"}


def scrub(x):
    """The same value without email fields or contact points."""
    if isinstance(x, dict):
        return {k: scrub(v) for k, v in x.items() if k not in PRIVATE}
    if isinstance(x, list):
        return [scrub(v) for v in x]
    return x


def num(x):
    try:
        v = float(x)
        return int(v) if v.is_integer() else round(v, 6)
    except (TypeError, ValueError):
        return None


def sig(x, digits=4):
    """A number with `digits` significant digits (smaller vars.json), or None."""
    if not isinstance(x, (int, float)) or isinstance(x, bool):
        return None
    if isinstance(x, int) or x == 0:
        return x
    v = float(f"{x:.{digits}g}")
    return int(v) if v.is_integer() and abs(v) < 1e15 else v


# ── the repositories a study's files came from ────────────────────────────────

# a repository by its web address, and by the DOI prefix it gives its records
REPO_HOSTS = {"github.com": "GitHub", "www.github.com": "GitHub", "raw.githubusercontent.com": "GitHub",
              "gitlab.com": "GitLab", "osf.io": "OSF", "files.osf.io": "OSF", "zenodo.org": "Zenodo",
              "figshare.com": "figshare", "datadryad.org": "Dryad", "data.mendeley.com": "Mendeley Data",
              "dataverse.harvard.edu": "Dataverse", "borealisdata.ca": "Dataverse",
              "www.psycharchives.org": "PsychArchives", "researchbox.org": "ResearchBox"}
REPO_DOIS = {"10.17605": "OSF", "10.5281": "Zenodo", "10.6084": "figshare", "10.5061": "Dryad",
             "10.17632": "Mendeley Data", "10.7910": "Dataverse", "10.5683": "Dataverse"}


def repository(where):
    """The repository of a web address or of a top folder of the files, which
    metacheck names after the address it downloaded ("github.com_owner_repo",
    "osf.io_abcde", "doi.org_10.5281_zenodo.123"), or "other". A few folders
    of PsyArXiv preprints are named after a temporary path before that
    ("file_localhost_opt_grobid_grobid-home_tmp_osf.io_abcde")."""
    where = re.sub(r"^file_localhost_.*?_tmp_", "", where)
    m = re.match(r"(?:https?://)?(?:doi\.org[_/])?(10\.\d{4,9})[_/]", where, re.I)
    if m:
        return REPO_DOIS.get(m.group(1), "other")
    m = re.match(r"(?:https?://)?([a-z0-9.-]+\.[a-z]{2,})(?:[_/:]|$)", where, re.I)
    return REPO_HOSTS.get(m.group(1).lower(), "other") if m else None


def repositories(files, src):
    """The repositories a study's files were downloaded from."""
    if src == "researchbox":
        return ["ResearchBox"]
    found = set()
    for f in files:
        # (the top folder, not a file at the top, whose name can have a dot)
        top = [f["p"].split("/")[0]] if "/" in f["p"] else []
        for w in top + [f.get(k) for k in ("u", "ru", "au")]:
            r = repository(w) if isinstance(w, str) and w else None
            if r:
                found.add(r)
    return sorted(found)


# ── a study's references ──────────────────────────────────────────────────────

# R packages that the tidyverse's citation covers: library(tidyverse) loads
# them, and citation("tidyverse") is the one its authors ask for
TIDYVERSE = {"ggplot2", "dplyr", "tidyr", "readr", "purrr", "tibble", "stringr", "forcats", "lubridate"}
TAG = re.compile(r"<[^>]{1,80}>")


def plain(text):
    """A title without its markup (Crossref's <i>, <b>, <sub> ...) and with
    single spaces, for searching and comparing; the site shows the title as
    Crossref gives it."""
    return re.sub(r"\s+", " ", TAG.sub("", text or "")).strip()


def references(by_id, paper_id):
    """The works the study's paper cites (the paper's `citation`, as
    metacheck's .rocrate_references() wrote them), in the order of its
    reference list:
      d   the DOI (lower case), for a work that has one
      ty  its type (ScholarlyArticle, Book, ...)    t  its title
      a   its authors                               y  its year
      j   the journal                               v, i, pg  volume, issue, pages
      u   its address, for a work without a DOI
      s   "c": described as Crossref gives it, "p": as read from the paper
      x   the reference as the paper prints it"""
    paper = by_id.get(paper_id) or {}
    out = []
    for rid in ref_ids(paper.get("citation")):
        e = by_id.get(rid)
        if not e:
            continue
        doi = rid[len("https://doi.org/"):].lower() if rid.startswith("https://doi.org/") else None
        journal = by_id.get((ref_ids(e.get("isPartOf")) or [None])[0], {}).get("name")
        authors = e.get("author") or []
        authors = [a for a in (authors if isinstance(authors, list) else [authors]) if isinstance(a, str)]
        src = e.get("metacheck:referenceSource")
        out.append({k: v for k, v in {
            "d": doi, "ty": (types(e) or [None])[0], "t": e.get("name"), "a": authors or None,
            "y": e.get("datePublished"), "j": journal, "v": e.get("metacheck:volume"),
            "i": e.get("metacheck:issue"), "pg": e.get("pagination"), "u": e.get("url"),
            "s": "c" if src == "Crossref" else "p" if src else None,
            "x": e.get("metacheck:referenceText"),
        }.items() if v not in (None, "")})
    return out


def unnamed_packages(packages, refs):
    """The R packages of `packages` that no reference names: the package's name
    as a word in a reference's title, printed text or address (case does not
    matter). A package of the tidyverse is named when the tidyverse is. A
    package with a name that is also a word ("car", "here", "scales") counts
    as named when a title has that word, so a few are missed."""
    text = " ".join(" ".join([plain(r.get("t")), r.get("x") or "", r.get("u") or ""]) for r in refs).lower()

    def named(p):
        return re.search(r"(?<![a-z0-9.])" + re.escape(p.lower()) + r"(?![a-z0-9])", text) is not None
    tidy = named("tidyverse")
    return [p for p in packages if not named(p) and not (tidy and p in TIDYVERSE)]


def scored_before(rec):
    """How a scale's items were made into a score ("mean", "sum" or "mean or
    sum"), from the record in which an earlier metacheck wrote it; None when
    it is not there or not known."""
    how = rec.get("scoring") if isinstance(rec, dict) else None
    return how if isinstance(how, str) and how != "unknown" else None


def read_crate(path, local_file, code_file=None):
    with open(local_file, encoding="utf-8") as f:
        crate = json.load(f)
    graph = [e for e in crate.get("@graph", []) if isinstance(e, dict)]
    graph = [e for e in graph if "ContactPoint" not in types(e)]
    by_id = {e.get("@id"): e for e in graph}
    root = by_id.get("./", {})
    parts = path.strip("/").split("/")
    key = parts[-2] if len(parts) >= 2 else "crate"
    src = parts[-3] if len(parts) >= 3 else "other"
    src_label = SOURCES.get(src, src)

    title = root.get("name")
    if not isinstance(title, str) or not title.strip() or title in ("box", key, "downloaded"):
        title = f"{src_label} {key}"
    people = []
    for i in ref_ids(root.get("author")):
        p = by_id.get(i, {})
        if "Person" in types(p):
            people.append({k: v for k, v in {
                "name": p.get("name"),
                "orcid": i if i.startswith("https://orcid.org/") else None,
                "affiliation": p.get("affiliation") if isinstance(p.get("affiliation"), str) else None,
            }.items() if v})
    doi = (ref_ids(root.get("citation")) or [None])[0]
    # the licence: a name ("cc-by-4.0"), a LICENSE file of the crate ({"@id":
    # path}), or, since metacheck 0.5.2.28, a list with the licence of each
    # repository; shown as one text, "unknown" when none is known
    def licence_text(v):
        if isinstance(v, dict):
            p = v.get("@id") or v.get("name") or ""
            if not p:
                return None
            name = p.rsplit("/", 1)[-1]
            folder = p.rsplit("/", 1)[0] if "/" in p else ""
            return f"{name} file" + (f" ({folder})" if folder else "")
        return v if isinstance(v, str) and v.strip() else None
    lic_list = root.get("license")
    lic_list = lic_list if isinstance(lic_list, list) else [lic_list]
    lic = [t for t in (licence_text(v) for v in lic_list) if t and t != "unknown"]
    # one licence that two platforms spell differently (GitHub's "MIT" and
    # Zenodo's "mit-license") is shown once, as it was found first; crates
    # written before metacheck 0.6.1.17 can name it twice. Names are compared
    # in small letters, without a last word "license" and without spaces,
    # dashes and underscores, as metacheck does
    def same(t):
        return re.sub(r"[ _-]", "", re.sub(r"[ _-]*licen[cs]e$", "", t.lower()))
    shown = {}
    for t in lic:
        shown.setdefault(same(t), t)
    lic = "; ".join(shown.values()) or "unknown"
    kw = root.get("keywords") or []
    kw = [k for k in (kw if isinstance(kw, list) else [kw]) if isinstance(k, str)]
    m = re.search(r"metacheck ([0-9][0-9.]*[0-9])", root.get("description") or "")

    files, file_at = [], {}
    for e in graph:
        if "File" not in types(e):
            continue
        # a scale's OpenScales definition, which metacheck wrote: not a file
        # of the study (the scale links to it, see copy_osd())
        if any("OpenScales" in i for i in ref_ids(e.get("conformsTo"))):
            continue
        file_at[e["@id"]] = len(files)
        files.append({k: v for k, v in {
            "p": decode(e["@id"]),
            "s": num(e.get("contentSize")),
            "f": e.get("encodingFormat"),
            "k": e.get("metacheck:dataType"),
            "h": e.get("sha256"),
            # where the file can be got: its own address, its repository's
            # and, for a file from a downloaded archive, the archive's
            "u": e.get("contentUrl"),
            "ru": e.get("url"),
            "au": e.get("metacheck:archiveUrl"),
            "st": e.get("metacheck:stored"),
            "r": e.get("metacheck:notStoredReason"),
            # a file the repository lists that was not downloaded (metacheck
            # 0.6.0.1): described from the list only, without a hash
            "dl": False if e.get("metacheck:downloaded") is False else None,
            "dr": e.get("metacheck:notDownloadedReason"),
            "n": num(e.get("caseQuantity")),
            "v": num(e.get("metacheck:variableCount")),
            # what a row of the table is (metacheck 0.5.2): the kind of table,
            # the variable that identifies the unit, its rows per unit and how
            # that was told; and the columns of a table without column names
            "tk": e.get("metacheck:tableKind"),
            "tu": e.get("metacheck:unitVariable"),
            "tr": num(e.get("metacheck:rowsPerUnit")),
            "te": e.get("metacheck:unitEvidence"),
            "cc": num(e.get("metacheck:columnCount")),
            "lang": (ref_ids(e.get("programmingLanguage")) or [None])[0],
            # the scales found in the table, and its rating columns in no
            # scale (metacheck 0.5.2.32)
            "nsc": len(ref_ids(e.get("metacheck:scales"))) or None,
            "nfr": len(ref_ids(e.get("metacheck:ratingColumnsNotInScale"))) or None,
        }.items() if v is not None})
    free_ids = {i for e in graph if "File" in types(e) for i in ref_ids(e.get("metacheck:ratingColumnsNotInScale"))}
    # the scales: a scale's place in the study's list, by its @id
    scale_at = {e["@id"]: k for k, e in enumerate(x for x in graph if "metacheck:Scale" in types(x))}

    variables = []
    for e in graph:
        if "PropertyValue" not in types(e) or not str(e.get("@id", "")).startswith("#variable"):
            continue
        src_file = (ref_ids(e.get("metacheck:sourceFile")) or [None])[0]
        stats = e.get("summaryStatistic") if isinstance(e.get("summaryStatistic"), dict) else {}
        codes = e.get("codeList") if isinstance(e.get("codeList"), list) else []
        # how often each value occurs (at most 20 distinct values), in the
        # order of the crate: since metacheck 0.5.2.28 the order of the scale
        # where the data show it ("Never" to "Always", numbers, codes), else
        # the most frequent first (the columns of a battery of items in one
        # order). A crate of an older metacheck is sorted here, most frequent
        # first, as before.
        freq = e.get("categoryStatistic") if isinstance(e.get("categoryStatistic"), dict) else {}
        freq = [[str(k), num(n)] for k, n in freq.items() if num(n) is not None]
        if not (e.get("metacheck:answerOrder") or e.get("metacheck:answerSet")):
            freq.sort(key=lambda x: -x[1])
        mode = stats.get("mode")
        in_scale = [scale_at[i] for i in ref_ids(e.get("metacheck:inScale")) if i in scale_at]
        variables.append({k: v for k, v in {
            "name": e.get("name"),
            "label": e.get("description"),
            "question": e.get("questionText"),
            "level": e.get("classificationLevel"),
            "evidence": e.get("metacheck:levelEvidence"),
            "shape": e.get("metacheck:shape"),
            "rep": e.get("metacheck:representation"),
            "role": e.get("metacheck:role"),
            "concept": e.get("concept"),
            "unit": e.get("unitText"),
            "sheet": e.get("metacheck:sheet"),
            "file": file_at.get(src_file),
            "stats": {k: num(v) for k, v in stats.items() if k != "mode" and num(v) is not None} or None,
            # the most frequent value: text, or a number as the crate wrote it
            "mode": str(mode) if mode is not None and str(mode) != "" else None,
            "freq": freq or None,
            "labels_from": e.get("metacheck:labelsFrom"),
            "score_of": e.get("metacheck:scoreOf"),
            "min": num(e.get("minValue")),
            "max": num(e.get("maxValue")),
            "codes": [[str(c.get("value")), str(c.get("name"))] for c in codes if isinstance(c, dict)] or None,
            "missing": e.get("missingValue"),
            "examples": e.get("metacheck:sampleValues") or e.get("valuePattern"),
            "label_from": e.get("metacheck:labelSource"),
            "quality": e.get("metacheck:quality"),
            # its scale (a place in the study's scales), or 1 when it is a
            # rating column in no scale
            "sc": in_scale[0] if in_scale else None,
            "fr": 1 if e.get("@id") in free_ids else None,
        }.items() if v is not None and v != ""})

    # the scales metacheck found in the data files (metacheck:Scale), in the
    # order of scale_at: name and where it came from, file, items, answer
    # options, reliability, reversed items, what the scripts and stored scores
    # say (with whether the items were summed or averaged) and the selection
    # rule's probability
    scales = []
    for e in graph:
        if "metacheck:Scale" not in types(e):
            continue
        ev = []
        for x in e.get("metacheck:evidence") or []:
            if isinstance(x, dict):
                x = {k: v for k, v in x.items() if k in ("source", "file", "line", "kind", "target", "column", "text")}
                if isinstance(x.get("text"), str) and len(x["text"]) > 400:
                    x["text"] = x["text"][:400] + " ..."
                ev.append(x)
        rel = e.get("metacheck:reliability") if isinstance(e.get("metacheck:reliability"), dict) else {}
        scales.append(scrub({k: v for k, v in {
            "name": e.get("name"),
            "code": e.get("metacheck:instrumentCode"),
            "abbr": e.get("metacheck:abbreviation"),
            "ns": e.get("metacheck:nameSource"),
            "conf": e.get("metacheck:nameConfidence"),
            "file": file_at.get((ref_ids(e.get("metacheck:sourceFile")) or [None])[0]),
            "items": [str(x) for x in e.get("metacheck:itemNames") or []],
            "k": num(e.get("metacheck:numberOfItems")),
            "refk": num(e.get("metacheck:referenceItemCount")),
            "resp": e.get("metacheck:responseOptions") if isinstance(e.get("metacheck:responseOptions"), dict) else None,
            "rel": {k: v for k, v in rel.items() if k != "itemRestCorrelation"} or None,
            "irr": rel.get("itemRestCorrelation") if isinstance(rel.get("itemRestCorrelation"), dict) else None,
            "rev": [str(x) for x in e.get("metacheck:reversedItems") or []] or None,
            "ev": ev or None,
            "p": num(e.get("metacheck:selectionProbability")),
            "by": e.get("metacheck:proposedBy"),
            # "mean", "sum" or "mean or sum"; a crate written by an earlier
            # metacheck has it as `scoring` in another record
            "sc": e.get("metacheck:scoredAs") or scored_before(e.get("metacheck:grim")),
            # its OpenScales definition, by its path in the crate (build() puts
            # the site's address of the file in its place)
            "osd": (ref_ids(e.get("subjectOf")) or [None])[0],
            # the occasion (W1, T0, pre) when the scale was answered more than
            # once; the occasions of one scale share its .osd file
            "oc": e.get("metacheck:occasion"),
        }.items() if v is not None}))

    # the experimental tasks metacheck found in the trial-level data files
    # (metacheck:Task): the name it gave the task and where that came from,
    # its name in metacheck's list of tasks, the software, its files (the
    # first TASK_FILES of them; "nf" is how many it has), participants and
    # trials, the response time, accuracy and condition columns, each
    # condition with its means over participants, and the reliability
    def task_stat(x):
        return {k.replace("metacheck:", ""): v for k, v in x.items()} if isinstance(x, dict) else None
    tasks = []
    for e in graph:
        if "metacheck:Task" not in types(e):
            continue
        rel = e.get("metacheck:reliability") if isinstance(e.get("metacheck:reliability"), dict) else {}
        diff = rel.get("metacheck:conditionDifference") if isinstance(rel.get("metacheck:conditionDifference"), dict) else {}
        own = [file_at[i] for i in ref_ids(e.get("metacheck:sourceFiles")) if i in file_at]
        same = e.get("sameAs")
        tasks.append(scrub({k: v for k, v in {
            "name": e.get("name") if isinstance(e.get("name"), str) else None,
            "ns": e.get("metacheck:nameSource"),
            "std": e.get("metacheck:standardName"),
            "conf": e.get("metacheck:nameConfidence"),
            # the name the paper gives the task, for a task whose files give none
            "pn": e.get("metacheck:nameInPaper") if isinstance(e.get("metacheck:nameInPaper"), str) else None,
            "url": same if isinstance(same, str) else (ref_ids(same) or [None])[0],
            "sw": e.get("metacheck:software"),
            "prog": decode((ref_ids(e.get("metacheck:program")) or [None])[0])
            if ref_ids(e.get("metacheck:program")) else None,
            "files": own[:TASK_FILES] or None,
            "nf": num(e.get("metacheck:numberOfFiles")),
            "nfr": num(e.get("metacheck:numberOfFilesRead")),
            "n": num(e.get("metacheck:numberOfParticipants")),
            "pv": e.get("metacheck:participantVariable"),
            "tr": e.get("metacheck:trialsPerParticipant"),
            "ptr": e.get("metacheck:practiceTrialsPerParticipant"),
            "blocks": e.get("metacheck:numberOfBlocks"),
            "stim": e.get("metacheck:numberOfStimuli"),
            "ro": e.get("metacheck:numberOfResponseOptions"),
            "rtv": e.get("metacheck:responseTimeVariable"),
            "accv": e.get("metacheck:accuracyVariable"),
            "condv": e.get("metacheck:conditionVariable"),
            "conds": [{k2: v2 for k2, v2 in {
                "name": c.get("name"), "tr": c.get("metacheck:trialsPerParticipant"),
                "rt": task_stat(c.get("metacheck:responseTime")),
                "acc": task_stat(c.get("metacheck:accuracy"))}.items() if v2 is not None}
                for c in e.get("metacheck:conditions") or [] if isinstance(c, dict)] or None,
            "rt": task_stat(e.get("metacheck:responseTime")),
            "acc": task_stat(e.get("metacheck:accuracy")),
            "rel": {k2: v2 for k2, v2 in {
                "method": rel.get("metacheck:method"),
                "rt": task_stat(rel.get("metacheck:responseTime")),
                "acc": task_stat(rel.get("metacheck:accuracy")),
                "diff": {k3: v3 for k3, v3 in {
                    "name": diff.get("name"), "coefficient": diff.get("coefficient"), "n": diff.get("n"),
                    "rt": task_stat(diff.get("metacheck:responseTime"))}.items() if v3 is not None} or None,
            }.items() if v2 is not None} or None,
            "nores": e.get("metacheck:trialsWithoutResponse"),
            "fast": e.get("metacheck:responsesFasterThan200ms"),
            # the columns of other tables that hold the participants' averages of the task
            "sums": len(e.get("metacheck:summaryColumns") or []) or None,
            # the phases of the task (learning, test), and how many other files
            # hold the same trials in another version (processed, a copy)
            "ph": [str(p) for p in (lambda v: v if isinstance(v, list) else [v])(e.get("metacheck:phases") or [])
                   if isinstance(p, (str, int, float))] or None,
            "nv": len(ref_ids(e.get("metacheck:versionFiles"))) or None,
        }.items() if v is not None}))

    # how the study was run, as the crate gives it (mostly "unknown")
    study = [scrub({k: v for k, v in e.items() if k != "@type"} | {"type": types(e)})
             for e in graph if set(types(e)) & {"ResearchProject", "CreateAction", "Grant"}]

    slug = re.sub(r"[^A-Za-z0-9_-]+", "-", f"{src}-{key}").strip("-")
    # what the study shares, for the studies' filters: the number of files of
    # each kind, the formats (extensions), the largest data table (rows), and
    # the share of its variables a codebook labels
    kinds = [sum(1 for x in files if x.get("k") == k) for k in KINDS]
    exts = sorted({os.path.splitext(x["p"])[1].lower().lstrip(".") for x in files} - {""})
    largest = max((x["n"] for x in files if isinstance(x.get("n"), (int, float))), default=None)
    coverage = round(100 * sum(1 for v in variables if v.get("label")) / len(variables)) if variables else None
    # a README, and a file named as a codebook (data dictionary, variable list)
    names = [x["p"].rsplit("/", 1)[-1].lower() for x in files]
    has_readme = any(n.startswith("readme") or n.startswith("read me") or n.startswith("read_me") for n in names)
    has_codebook = any(re.search(r"code ?book|data ?dictionary|variable[ _-]?(list|description)|meta ?data", n)
                       for n in names)
    # what the study's code does (scripts/code_features.py), and the data files
    # it reads that the study does not share (by file name)
    code = None
    if code_file:
        with gzip.open(code_file, "rt", encoding="utf-8") as f:
            recs = [json.loads(line) for line in f if line.strip()]
        code = features(recs)
        shared = {x["p"].rsplit("/", 1)[-1].lower() for x in files}
        code["missing"] = [r for r in code["reads"] if r.lower() not in shared]
        code["files"] = len(recs)
    # the works the paper cites, and the R packages its code loads that none
    # of them names (for a study with a reference list)
    refs = references(by_id, doi)
    if code and refs:
        code["unnamed"] = unnamed_packages(code.get("r_packages") or [], refs)
    summary = scrub({k: v for k, v in {
        "id": slug, "src": src, "key": key, "t": title,
        "a": [p["name"] for p in people if p.get("name")],
        "doi": doi, "kw": kw or None, "d": root.get("datePublished"), "lic": lic,
        "nf": len(files),
        "ns": sum(1 for x in files if x.get("st") is False),
        "nd": sum(1 for x in files if x.get("dl") is False) or None,
        "nt": sum(1 for x in files if x.get("v")),
        "nv": len(variables),
        "kd": kinds,
        "x": exts or None,
        "N": largest,
        "cov": coverage,
        "rm": 1 if has_readme else None,
        "cb": 1 if has_codebook else None,
        "lg": code["langs"] if code and code["langs"] else None,
        "pk": code["packages"] if code and code["packages"] else None,
        "mt": code["methods"] if code and code["methods"] else None,
        "rx": len(code["missing"]) if code and code["missing"] else None,
        # the number of references, and of R packages they do not name
        "nr": len(refs) or None,
        # the repositories its files were downloaded from
        "rp": repositories(files, src) or None,
        "pu": len(code["unnamed"]) if code and code.get("unnamed") else None,
        "ver": m.group(1) if m else None,
        # the scales found, those named, and the rating columns in no scale
        "sc": len(scales) or None,
        # (named: from the paper or metacheck's list, not from the words its
        # column names begin with, and not after a topic)
        "scn": sum(1 for x in scales if x.get("name") and x.get("ns") not in ("column_names", "topic")) or None,
        "fr": len(free_ids) or None,
        # the experimental tasks found, and those with a name of metacheck's list of tasks
        "tk": len(tasks) or None,
        "tkn": sum(1 for t in tasks if build_tasks_db.is_named(t)) or None,
    }.items() if v is not None})
    detail = scrub({
        "id": slug, "src": src, "src_label": src_label, "key": key, "title": title,
        "authors": people, "doi": doi, "url": root.get("url"), "keywords": kw,
        "licence": lic, "date": root.get("datePublished"), "description": root.get("description"),
        "metacheck": m.group(1) if m else None,
        "files": files, "variables": variables, "study": study, "code": code,
        "nrefs": len(refs) or None, "scales": scales or None, "tasks": tasks or None,
        # the tasks the paper names (metacheck:tasksNamedInPaper), also those
        # that no file could be tied to: name, sentences that have it, whether
        # it is in metacheck's list of tasks, and its page there
        "ptasks": [scrub({"name": x.get("name"), "n": x.get("metacheck:sentences"),
                          "in": 1 if x.get("metacheck:inTaskList") else None,
                          "url": x.get("sameAs") if isinstance(x.get("sameAs"), str) else None})
                   for x in root.get("metacheck:tasksNamedInPaper") or []
                   if isinstance(x, dict) and isinstance(x.get("name"), str)] or None,
    })
    return summary, detail, refs


# ── the index ─────────────────────────────────────────────────────────────────

# A study's page: data/crate/<id>.json.zst, its variables in parts of VPAGE
# (the first in that file, the others in <id>.<n>.json.zst), compressed with
# zstd. One preprint has 112,964 variables in 2,911 files (one per session):
# 139 MB as one JSON file, too much for a browser to read at once; the pages
# of all 1,710 studies took 504 MB uncompressed, of the 1 GB GitHub Pages holds.
VPAGE = 2000
ZST = None


def write_detail(out, sid, detail):
    global ZST
    if ZST is None:
        import zstandard
        ZST = zstandard.ZstdCompressor(level=12)
    vs = detail["variables"]
    parts = [vs[k:k + VPAGE] for k in range(0, len(vs), VPAGE)] or [[]]
    first = dict(detail, variables=parts[0], nvars=len(vs), vparts=len(parts))

    def put(name, obj):
        with open(os.path.join(out, "crate", name), "wb") as f:
            f.write(ZST.compress(json.dumps(obj, ensure_ascii=False, separators=(",", ":")).encode("utf-8")))
    put(f"{sid}.json.zst", first)
    for n, part in enumerate(parts[1:], 1):
        put(f"{sid}.{n}.json.zst", part)


def work_key(r):
    """The key of a cited work across studies: its DOI, else its title and
    year (lower case, letters and digits only), else the reference as printed."""
    if r.get("d"):
        return "d:" + r["d"]
    norm = lambda s: re.sub(r"[^0-9a-z]+", " ", plain(s).lower()).strip()
    if r.get("t") and norm(r["t"]):
        return f"t:{norm(r['t'])}|{r.get('y') or ''}"
    if r.get("x") and norm(r["x"]):
        return "x:" + norm(r["x"])
    return None


def write_references(out, with_refs):
    """data/refs.json.zst, the works the studies cite, column by column, the
    most cited first:
      d  the DOI ("" without one)     t  the title (as Crossref or the paper
      a  the authors (the first three, "et al." after them)     gives it)
      y  the year     j  the journal     c  the studies that cite it (places
      in crates.json)
    and data/crate/<id>.refs.json.zst, a study's references (references()),
    each with w, the work's place in refs.json, and n, the number of studies
    that cite it."""
    works, order = {}, []
    for i, sid, refs in with_refs:
        for r in refs:
            k = work_key(r)
            if k is None:
                continue
            w = works.get(k)
            if w is None:
                w = works[k] = {"r": r, "c": []}
                order.append(k)
            elif w["r"].get("s") != "c" and r.get("s") == "c":
                w["r"] = r   # a description from Crossref over one read from the paper
            if not w["c"] or w["c"][-1] != i:
                w["c"].append(i)
    order.sort(key=lambda k: -len(works[k]["c"]))
    cols = {k: [] for k in ["d", "t", "a", "y", "j", "c"]}
    for n, k in enumerate(order):
        w = works[k]
        w["at"] = n
        r = w["r"]
        a = r.get("a") or []
        cols["d"].append(r.get("d") or "")
        cols["t"].append(r.get("t") or r.get("x") or "")
        cols["a"].append("; ".join(a[:3]) + ("; et al." if len(a) > 3 else ""))
        cols["y"].append(str(r.get("y") or ""))
        cols["j"].append(r.get("j") or "")
        cols["c"].append(w["c"])
    import zstandard
    z = zstandard.ZstdCompressor(level=19)
    with open(os.path.join(out, "refs.json.zst"), "wb") as f:
        f.write(z.compress(json.dumps(cols, ensure_ascii=False, separators=(",", ":")).encode("utf-8")))
    for i, sid, refs in with_refs:
        for r in refs:
            k = work_key(r)
            if k is not None:
                r["w"], r["n"] = works[k]["at"], len(works[k]["c"])
        with open(os.path.join(out, "crate", f"{sid}.refs.json.zst"), "wb") as f:
            f.write(z.compress(json.dumps(refs, ensure_ascii=False, separators=(",", ":")).encode("utf-8")))
    return {"references": sum(len(r) for _, _, r in with_refs), "works": len(order)}


def copy_osd(out, sid, detail, osd):
    """Writes the OpenScales definition of each scale of study `sid` that has
    one in `osd` ({path in the crate: local file}) to data/osd/<sid>/<code>.osd,
    without spacing, and gives the scale the site's address of it ("osd"); a
    scale whose file is missing gets none. The labels of its answers ("ans",
    [[value, label], ...]) and the wording of its items ("wd", {item: text})
    go into the study's page. Returns the records read, by the scale's place
    in the study's scales."""
    recs = {}
    for k, s in enumerate(detail.get("scales") or []):
        rel = s.pop("osd", None)
        if not rel or rel not in osd:
            continue
        try:
            with open(osd[rel], encoding="utf-8") as f:
                rec = json.load(f)
        except (OSError, ValueError) as e:
            left_out(f"{sid}: {rel} not read ({e})")
            continue
        name = os.path.basename(rel)
        os.makedirs(os.path.join(out, "osd", sid), exist_ok=True)
        with open(os.path.join(out, "osd", sid, name), "w", encoding="utf-8") as f:
            json.dump(rec, f, ensure_ascii=False, separators=(",", ":"))
        s["osd"] = f"data/osd/{urllib.parse.quote(sid)}/{urllib.parse.quote(name)}"
        ans = build_scales_db.osd_answers(rec)
        if ans:
            s["ans"] = [[build_scales_db.number(v), t] for v, t in ans]
        wd = build_scales_db.osd_items(rec)
        if wd:
            s["wd"] = wd
        recs[k] = rec
    return recs


def build(crates, out, api_db=None):
    os.makedirs(os.path.join(out, "crate"), exist_ok=True)
    # the search API's database (build_api_db.py), when asked for: a fault in
    # it is reported and leaves it out, and never stops the site's build
    api = None
    if api_db:
        try:
            api = build_api_db.ApiDb(api_db)
        except Exception as e:   # (any fault: it must not stop the site's build)
            left_out(f"the API database {api_db}: not made ({e!r})")
    # vars.json, column by column, one entry per variable:
    #   c  the study (its place in crates.json and in I, the list of the
    #      studies' ids: the website reads vars.json from the EOSC container,
    #      where it can be a build older than the page's crates.json, and
    #      finds the study by its id)               n  the name
    #   l  the label, q the question (numbers into L)
    #   d  the value codes (into D)                 f  the file's name (into F)
    #   a  the level, type, role, unit, shape and concept in one number, each
    #      taking the room PACK gives it, in that order (the concept last, with
    #      no limit): the numbers of LEVELS, TYPES and ROLES (0: none), and the
    #      places of the unit in U, the shape in S and the concept in K
    # vars_stats.json, in the same order: N observed values, m mean, s SD,
    # lo minimum, hi maximum, and for a variable without a mean mo its most
    # frequent value and mn how often that occurs (null: none). The site loads
    # it after vars.json, as only the N and mean filters and the summary column
    # need it.
    # The lists L, K, U, S, D and F hold each distinct text once, entry 0 being
    # "" (labels, questions and code lists repeat: a survey platform's own
    # columns and a scale's response options are in many studies).
    tables = ["L", "K", "U", "S", "D", "F"]
    rows = []
    cols = {k: [] for k in ["c", "n", "l", "q", "d", "f", "a"]}
    cols.update({t: [""] for t in tables})
    stats = {k: [] for k in ["N", "m", "s", "lo", "hi", "mo", "mn"]}
    at = {t: {"": 0} for t in tables}

    def code(table, text):
        if text not in at[table]:
            at[table][text] = len(cols[table])
            cols[table].append(text)
        return at[table][text]
    seen = set()
    # (study, its detail, the scale's place, the scale, its OpenScales record
    # or None) for the scales' database (build_scales_db.py)
    scale_rows = []
    # (study, its detail, the task) for the tasks' database (build_tasks_db.py)
    task_rows = []
    with_code = []   # (study, id, code.jsonl.gz) for the code's full-text index
    with_refs = []   # (study, id, its references)
    n_osd = 0
    for path, local_file, code_file, osd in crates:
        try:
            summary, detail, refs = read_crate(path, local_file, code_file)
        except (OSError, ValueError, KeyError, TypeError, AttributeError) as e:
            left_out(f"{path}: skipped ({e})")
            continue
        if summary["id"] in seen:
            left_out(f"{path}: a crate with the id {summary['id']} is already in the index")
            continue
        seen.add(summary["id"])
        i = len(rows)
        rows.append(summary)
        if code_file:
            with_code.append((i, summary["id"], code_file))
        if refs:
            with_refs.append((i, summary["id"], refs))
        recs = copy_osd(out, summary["id"], detail, osd)
        n_osd += len({x["osd"] for x in detail.get("scales") or [] if x.get("osd")})
        write_detail(out, summary["id"], detail)
        if api:
            try:
                api.add(summary, detail)
            except Exception as e:
                left_out(f"the API database: not made ({summary['id']}: {e!r})")
                api = None
        for k, s in enumerate(detail.get("scales") or []):
            scale_rows.append((i, detail, k, s, recs.get(k)))
        for t in detail.get("tasks") or []:
            task_rows.append((i, detail, t))
        for v in detail["variables"]:
            st = v.get("stats") or {}
            codes = "; ".join(f"{a} = {b}" for a, b in v.get("codes") or [])
            fi = v.get("file")
            attrs, room = 0, 1
            for part, n in [("level", LEVELS.get(v.get("level"), 0)), ("type", TYPES.get(v.get("rep"), 0)),
                            ("role", ROLES.get(v.get("role"), 0)), ("unit", code("U", v.get("unit") or "")),
                            ("shape", code("S", v.get("shape") or ""))]:
                attrs += room * n
                room *= PACK[part]
            attrs += room * code("K", v.get("concept") or "")
            mode = v.get("mode") if st.get("mean") is None else None
            for k, val in [
                    ("c", i), ("n", v.get("name") or ""),
                    ("l", code("L", v.get("label") or "")), ("q", code("L", v.get("question") or "")),
                    ("d", code("D", codes)),
                    ("f", code("F", detail["files"][fi]["p"].rsplit("/", 1)[-1] if fi is not None else "")),
                    ("a", attrs)]:
                cols[k].append(val)
            for k, val in [("N", st.get("n")), ("m", sig(st.get("mean"))), ("s", sig(st.get("sd"))),
                           ("lo", sig(v.get("min"))), ("hi", sig(v.get("max"))),
                           ("mo", mode[:MODE_MAX] if mode else None),
                           ("mn", st.get("mode_n") if mode else None)]:
                stats[k].append(val)
    code_db = build_code_db.build(with_code, os.path.join(out, "code"))
    cited = write_references(out, with_refs)
    scales_db = build_scales_db.build(scale_rows, os.path.join(out, "scales"))
    tasks_db = build_tasks_db.build(task_rows, os.path.join(out, "tasks"))
    with open(os.path.join(out, "crates.json"), "w", encoding="utf-8") as f:
        json.dump(rows, f, ensure_ascii=False, separators=(",", ":"))
    for part, table in [("unit", "U"), ("shape", "S")]:
        if len(cols[table]) > PACK[part]:
            raise RuntimeError(f"{len(cols[table])} {part}s: vars.json's packed number 'a' holds at most {PACK[part]}")
    for part, table in [("level", LEVELS), ("type", TYPES), ("role", ROLES)]:
        if max(table.values()) >= PACK[part]:
            raise RuntimeError(f"vars.json's packed number 'a' has no room for every {part}")
    cols["I"] = [r["id"] for r in rows]
    with open(os.path.join(out, "vars.json"), "w", encoding="utf-8") as f:
        json.dump(cols, f, ensure_ascii=False, separators=(",", ":"))
    with open(os.path.join(out, "vars_stats.json"), "w", encoding="utf-8") as f:
        json.dump(stats, f, ensure_ascii=False, separators=(",", ":"))
    by_src = {}
    for r in rows:
        by_src[r["src"]] = by_src.get(r["src"], 0) + 1
    meta = {"built": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%d %H:%M UTC"),
            "crates": len(rows), "files": sum(r["nf"] for r in rows),
            "variables": len(cols["n"]), "sources": by_src,
            "labels": {s: SOURCES.get(s, s) for s in by_src}, "code_files": code_db["files"],
            "references": cited["references"], "works": cited["works"],
            "scales": scales_db["scales"], "tasks": tasks_db["tasks"]}
    with open(os.path.join(out, "meta.json"), "w", encoding="utf-8") as f:
        json.dump(meta, f, ensure_ascii=False)
    if api:
        try:
            api.finish(with_code, with_refs, meta)
        except Exception as e:
            left_out(f"the API database: not made ({e!r})")
    print(f"index: {meta['crates']} crates, {meta['files']} files, {meta['variables']} variables, "
          f"{meta['scales']} scales, {n_osd} scale definitions (.osd), {meta['tasks']} tasks", flush=True)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--out", required=True)
    ap.add_argument("--local", help="the local folder that is pCloud's Applications/metacheck")
    ap.add_argument("--roots", default=",".join(ROOTS))
    ap.add_argument("--cache", default=".crate_cache")
    ap.add_argument("--api-db", help="also write the search API's database (one SQLite file) here")
    a = ap.parse_args()
    roots = [r for r in a.roots.split(",") if r]
    if a.local:
        crates = list(local_crates(a.local, roots))
    else:
        if not (os.environ.get("PCLOUD_TOKEN") and os.environ.get("PCLOUD_HOST")):
            sys.exit("PCLOUD_TOKEN and PCLOUD_HOST are not set")
        crates = list(remote_crates(roots, a.cache))
    build(crates, a.out, a.api_db)
    left_out_report()


if __name__ == "__main__":
    main()
