"""The paper details of every preprint a Metacheck report site checked, for
its RO-Crate.

Reads data/papers/<id>.json.gz of a report site's repository (psyarxiv_metacheck,
medrxiv_metacheck, ...; as committed on its branch origin/main, so the clone's
own files are not changed) and writes, into the folder <out>, one JSON file
per preprint, named by its id ("235xv_v1.json", "2025.12.05.25341709v4.json"),
with its title, DOI, page, keywords,
authors (given and family name, affiliation, email, ORCID, whether
corresponding, CRediT roles), and its references: the reference list as read
from the paper (`bib`), the matches found for it in Crossref (`bib_match`),
and each reference's text as the paper prints it (`ref_text`, by text_id).
With a check that kept repo_check's `repo_metadata` (the SURF server keeps it
from 2026-12-15), also the licence each linked repository states
(`licences`, by repository address; null for a repository without one).
make_preprint_crates.R reads it.

With --full-text, each file also holds every text of the paper by its
text_id (`full_text`), so that make_preprint_crates.R gives metacheck the
paper's text (to name the scales in the data, for one). `text_withheld` is
true when the report site keeps no text of the preprint, as its licence does
not allow sharing it.

Usage:
    python scripts/preprint_papers.py <report site repository folder> <out folder> [--full-text]
"""
import gzip
import json
import os
import re
import subprocess
import sys


def git(repo, *args):
    return subprocess.run(["git", "-C", repo, *args], check=True, capture_output=True).stdout


def clean(s):
    # GROBID keeps the line breaks and tabs of the PDF's layout
    return re.sub(r"\s+", " ", s or "").strip() or None


# what the crate needs of repo_check's list of files
FILE_FIELDS = ("repo_url", "file_name", "file_path", "file_url", "provider",
               "archive_url", "archive_member")


def paper_of(d, full_text=False):
    pre = d.get("preprint") or {}
    info = d.get("paper_info") or {}
    pinfo = ((d.get("paper") or {}).get("info") or [{}])
    pinfo = pinfo[0] if isinstance(pinfo, list) and pinfo else (pinfo if isinstance(pinfo, dict) else {})
    authors = []
    for a in info.get("authors") or []:
        authors.append({
            "given": clean(a.get("given")),
            "family": clean(a.get("family")),
            "affiliation": clean(a.get("affiliation")),
            "email": clean(a.get("email")),
            "orcid": clean(a.get("orcid")),
            "corresponding": bool(a.get("corresponding")),
            "role": [r for r in (a.get("role") or []) if isinstance(r, str)],
        })
    if not authors:
        # the preprint server's list of names, when the paper's own has none
        for name in pre.get("authors") or []:
            parts = name.rsplit(" ", 1)
            authors.append({"given": parts[0] if len(parts) > 1 else None, "family": parts[-1],
                            "affiliation": None, "email": None, "orcid": None,
                            "corresponding": False, "role": []})
    doi = pre.get("article_doi") or pre.get("doi") or ""
    doi = re.sub(r"^https?://(dx\.)?doi\.org/", "", doi)
    kw = pinfo.get("keywords") or []
    # the references: the list as read, its Crossref matches, and the texts
    paper = d.get("paper") or {}
    bib = [b for b in paper.get("bib") or [] if isinstance(b, dict)]
    wanted = {b.get("text_id") for b in bib}
    ref_text = {str(t["text_id"]): t.get("text") for t in paper.get("text") or []
                if isinstance(t, dict) and t.get("text_id") in wanted}
    # the files of the repositories the preprint links, as repo_check listed
    # them: where each file and its repository are, for the crate
    listed = ((d.get("modules") or {}).get("repo_check") or {}).get("table") or []
    files = [{k: r.get(k) for k in FILE_FIELDS} for r in listed if isinstance(r, dict)]
    # the licence each repository states, as repo_check read it; left out
    # for a check that did not keep repo_metadata, so that
    # make_preprint_crates.R then uses the table repo_licences.R writes
    meta = ((d.get("modules") or {}).get("repo_check") or {}).get("repo_metadata")
    licences = ({r["repo_url"]: (r.get("license") or None) for r in meta
                 if isinstance(r, dict) and r.get("repo_url")}
                if isinstance(meta, list) else None)
    return {
        "title": clean(pre.get("title")) or clean(info.get("title")),
        "doi": doi or None,
        "url": pre.get("url"),
        "keywords": [k for k in kw if isinstance(k, str) and k.strip()],
        "authors": authors,
        "bib": bib,
        "bib_match": [m for m in paper.get("bib_match") or [] if isinstance(m, dict)],
        "ref_text": ref_text,
        "files": files,
        **({"licences": licences} if licences is not None else {}),
        **({"full_text": {str(t["text_id"]): t.get("text") for t in paper.get("text") or []
                          if isinstance(t, dict) and t.get("text_id") is not None}}
           if full_text else {}),
        # the report site keeps no text of a preprint whose licence does not
        # allow sharing it (its update.py, withhold_text()): its full text is
        # then empty for that reason
        "text_withheld": bool(paper.get("text_withheld")),
    }


def main(repo, out, full_text=False):
    names = git(repo, "ls-tree", "--name-only", "origin/main", "data/papers/").decode().split()
    papers = {}
    for name in names:
        osf_id = name.rsplit("/", 1)[-1].removesuffix(".json.gz")
        try:
            d = json.loads(gzip.decompress(git(repo, "show", f"origin/main:{name}")))
            papers[osf_id] = paper_of(d, full_text)
        except Exception as e:  # one unreadable file does not stop the others
            print(f"{osf_id}: {e}", file=sys.stderr)
    # one file per preprint (with its references, a single file of all would
    # be 170 MB, read whole by every crate-making process)
    os.makedirs(out, exist_ok=True)
    for osf_id, p in papers.items():
        with open(os.path.join(out, f"{osf_id}.json"), "w", encoding="utf-8") as f:
            json.dump(p, f, ensure_ascii=False)
    print(f"{len(papers)} papers written to {out}/")


if __name__ == "__main__":
    main(*sys.argv[1:3], full_text="--full-text" in sys.argv[3:])
