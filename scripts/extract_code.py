"""Copy the code files of each study into a searchable corpus, code.jsonl.gz.

For every study with an RO-Crate, the code files are read from the zip the
study's files came in, and written, one JSON line per file, to code.jsonl.gz
next to the study's ro-crate-metadata.json:

    {"p": path, "lang": "R", "sha256": ..., "size": bytes, "enc": "utf-8", "text": ...}

`p` is the file's path as the crate gives it (before percent-encoding) and
`sha256` the hash of the original bytes, as in the crate, so each text is tied
to its file. The originals are not changed: the text is a copy for searching,
decoded as UTF-8 (or, when that fails, as Windows-1252, named in `enc`).

What is copied: files in the languages of LANGS, up to 1 MB each; of a Jupyter
notebook its cells without their outputs. Left out: copies of JavaScript
libraries (jQuery, jsPsych and the like, minified files, node_modules, files
over 200 KB, and the folders lib/, dist/, build/, static/, plugins/ ...), and
files inside a zip inside the zip when that inner zip is larger than 500 MB.

Sources:
  researchbox  P:/researchbox_archive/raw/{zenodo,api}/ResearchBox_<id>.zip
               -> P:/Applications/metacheck/rocrates/researchbox/<id>/code.jsonl.gz
  a report site (psyarxiv, medrxiv, socarxiv, ...)
               metacheck_downloads/<site>/<id>/files.zip on pCloud, its folder downloaded/
               -> next to it, <psyarxiv folder>/<id>/code.jsonl.gz

  one zip      --zip <files.zip> --out <code.jsonl.gz> [--prefix downloaded/]
               the code of one study, from any zip; the metacheck server
               (scienceverse/surf-research-cloud, a job with database=true) runs
               this on the files.zip of a job, whose paths start with downloaded/

A study whose code.jsonl.gz is newer than its zip is skipped (not with --zip).

Usage:
    python scripts/extract_code.py researchbox [--only 1009,435]
    python scripts/extract_code.py psyarxiv [--only 235xv_v1]   (or medrxiv, socarxiv, ...)
    python scripts/extract_code.py --zip files.zip --out code.jsonl.gz --prefix downloaded/
"""
import argparse
import glob
import gzip
import hashlib
import io
import json
import os
import re
import sys
import time
import zipfile

APP = "P:/Applications/metacheck"
RB_RAW = "P:/researchbox_archive/raw"
RB_OUT = f"{APP}/rocrates/researchbox"
DOWNLOADS = f"{APP}/metacheck_downloads"
MAX_FILE = 1_000_000
MAX_INNER_ZIP = 500_000_000

# the languages of analysis and experiment code, by extension
LANGS = {
    "r": "R", "rmd": "R Markdown", "qmd": "Quarto", "rnw": "R", "py": "Python", "ipynb": "Jupyter",
    "sps": "SPSS", "do": "Stata", "ado": "Stata", "sas": "SAS", "m": "MATLAB", "inp": "Mplus",
    "stan": "Stan", "jl": "Julia", "jags": "JAGS", "bug": "BUGS", "js": "JavaScript", "ts": "TypeScript",
    "iqx": "Inquisit", "iqjs": "Inquisit", "ebs2": "E-Basic", "osexp": "OpenSesame",
    "sh": "Shell", "bat": "Batch", "ps1": "PowerShell", "c": "C", "cpp": "C++", "h": "C",
    "java": "Java", "cs": "C#", "go": "Go", "rs": "Rust", "lua": "Lua", "pl": "Perl",
    "php": "PHP", "rb": "Ruby", "sql": "SQL", "tex": None,
}
LANGS = {k: v for k, v in LANGS.items() if v}
# copies of libraries, not the authors' code
VENDORED = re.compile(r"(^|/)(node_modules|bower_components|vendor|site-packages|\.venv|renv/library|packrat/lib)/"
                      r"|\.min\.js$|(^|/)(jquery|jspsych|plugin-|bootstrap|d3|lodash|react|angular|vue|"
                      r"three|p5|chart|popper|underscore|moment)[^/]*\.js$", re.I)


# JavaScript an experiment builds on rather than writes: bundles and the
# folders tools put libraries in (PsychoJS exports, jsPsych plugins, built sites)
JS_LIB_DIR = re.compile(r"(^|/)(lib|libs|dist|build|static|plugins?|assets|third[_-]?party|externals?)/", re.I)
JS_LIB_NAME = re.compile(r"^(psychojs|jspsych|lab|phaser|pixi|mathjax|tone|howler|sweetalert|survey|"
                         r"papaparse|crypto|polyfill|webgazer|fabric|konva|chart|highcharts)", re.I)
JS_MAX = 200_000


def is_library(path, lang, size):
    """Whether a file is a copy of a library, not the authors' own code."""
    if VENDORED.search(path):
        return True
    if lang in ("JavaScript", "TypeScript"):
        name = path.rsplit("/", 1)[-1]
        return size > JS_MAX or bool(JS_LIB_DIR.search(path) or JS_LIB_NAME.search(name))
    return False


def language(path):
    ext = path.rsplit(".", 1)[-1].lower() if "." in path.rsplit("/", 1)[-1] else ""
    return LANGS.get(ext)


def decode(b):
    try:
        return b.decode("utf-8"), "utf-8"
    except UnicodeDecodeError:
        return b.decode("cp1252", errors="replace"), "cp1252"


def notebook_text(b):
    """A notebook's cells, without their outputs, and its kernel's language."""
    nb = json.loads(b.decode("utf-8", errors="replace"))
    lang = (((nb.get("metadata") or {}).get("kernelspec") or {}).get("language")
            or ((nb.get("metadata") or {}).get("language_info") or {}).get("name") or "")
    parts = []
    for cell in nb.get("cells") or []:
        src = cell.get("source") or ""
        src = "".join(src) if isinstance(src, list) else str(src)
        if cell.get("cell_type") == "markdown":
            src = "\n".join("# " + line for line in src.splitlines())
        parts.append(src)
    return "\n\n".join(parts), lang


def records(zf, prefix_in, prefix_out, depth=0):
    """The code files of zip `zf` under `prefix_in`, with paths under `prefix_out`."""
    for info in zf.infolist():
        name = info.filename
        if info.is_dir() or not name.startswith(prefix_in):
            continue
        rel = name[len(prefix_in):]
        path = prefix_out + rel
        if name.lower().endswith(".zip") and depth == 0 and info.file_size <= MAX_INNER_ZIP:
            try:
                inner = zipfile.ZipFile(io.BytesIO(zf.read(info)))
                yield from records(inner, "", path + "/", depth + 1)
            except (zipfile.BadZipFile, OSError, RuntimeError, NotImplementedError):
                pass
            continue
        lang = language(rel)
        if not lang or info.file_size > MAX_FILE or is_library(rel, lang, info.file_size):
            continue
        try:
            b = zf.read(info)
        except (OSError, RuntimeError, NotImplementedError, zipfile.BadZipFile):
            continue
        rec = {"p": path, "lang": lang, "sha256": hashlib.sha256(b).hexdigest(), "size": len(b)}
        if lang == "Jupyter":
            try:
                text, kernel = notebook_text(b)
                rec.update(text=text, enc="utf-8", kernel=kernel or None)
            except (ValueError, AttributeError):
                continue
        else:
            text, enc = decode(b)
            rec.update(text=text, enc=enc)
        yield rec


def write(out_file, recs):
    tmp = out_file + ".part"
    n = size = 0
    with gzip.open(tmp, "wt", encoding="utf-8") as f:
        for r in recs:
            f.write(json.dumps(r, ensure_ascii=False) + "\n")
            n += 1
            size += r["size"]
    os.replace(tmp, out_file)
    return n, size


def fresh(out_file, src):
    return os.path.exists(out_file) and os.path.getmtime(out_file) >= os.path.getmtime(src)


def researchbox(only):
    zips = {}
    for z in glob.glob(f"{RB_RAW}/zenodo/*.zip") + glob.glob(f"{RB_RAW}/api/*.zip"):
        m = re.search(r"ResearchBox_(\d+)\.zip$", z)
        if m:
            zips[m.group(1)] = z
    ids = [i for i in sorted(os.listdir(RB_OUT), key=lambda x: int(x) if x.isdigit() else 0) if i in zips]
    for i in ids:
        if only and i not in only:
            continue
        yield i, zips[i], f"{RB_OUT}/{i}/code.jsonl.gz", ""


def preprints(site, only):
    """The preprints of a Metacheck report site with a files.zip and a crate."""
    root = f"{DOWNLOADS}/{site}"
    for i in sorted(os.listdir(root)):
        z = f"{root}/{i}/files.zip"
        if (only and i not in only) or not os.path.exists(z) or not os.path.exists(f"{root}/{i}/ro-crate-metadata.json"):
            continue
        yield i, z, f"{root}/{i}/code.jsonl.gz", "downloaded/"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("source", nargs="?", help="researchbox, or a report site's folder on pCloud: psyarxiv, medrxiv, ...")
    ap.add_argument("--only", default="")
    ap.add_argument("--zip", help="one zip: write the code of this zip alone (with --out)")
    ap.add_argument("--out", help="with --zip: the code.jsonl.gz to write")
    ap.add_argument("--prefix", default="", help="with --zip: the folder in the zip the study's files are in, such as downloaded/")
    a = ap.parse_args()
    if a.zip:
        if a.source or not a.out:
            ap.error("--zip takes --out and no source")
        # a zip that cannot be read ends the script with an error (exit status 1)
        n, size = write(a.out, records(zipfile.ZipFile(a.zip), a.prefix, ""))
        print(f"done: {n} code files, {size} bytes", flush=True)
        return
    if not a.source:
        ap.error("give a source, or --zip and --out")
    only = set(x for x in a.only.split(",") if x)
    studies = researchbox(only) if a.source == "researchbox" else preprints(a.source, only)
    done = files = total = 0
    t0 = time.time()
    for i, z, out_file, prefix in studies:
        if fresh(out_file, z):
            continue
        try:
            n, size = write(out_file, records(zipfile.ZipFile(z), prefix, ""))
        except (zipfile.BadZipFile, OSError) as e:
            print(f"{i}: {e}", file=sys.stderr, flush=True)
            continue
        done += 1
        files += n
        total += size
        if done % 50 == 0:
            print(f"{done} studies, {files} code files, {total / 1e6:.0f} MB, {time.time() - t0:.0f} s", flush=True)
    print(f"done: {done} studies, {files} code files, {total / 1e6:.0f} MB, {time.time() - t0:.0f} s", flush=True)


if __name__ == "__main__":
    main()
