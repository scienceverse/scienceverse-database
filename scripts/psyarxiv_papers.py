"""The paper details of every checked PsyArXiv preprint, for its RO-Crate.

Reads data/papers/<id>.json.gz of the psyarxiv-reproducibility repository
(as committed on its branch origin/main, so the clone's own files are not
changed) and writes one JSON file, keyed by the preprint's id ("235xv_v1"),
with its title, DOI, page, keywords and authors (given and family name,
affiliation, email, ORCID, whether corresponding, CRediT roles).
make_psyarxiv_crates.R reads it.

Usage:
    python scripts/psyarxiv_papers.py <psyarxiv-reproducibility folder> <out.json>
"""
import gzip
import json
import re
import subprocess
import sys


def git(repo, *args):
    return subprocess.run(["git", "-C", repo, *args], check=True, capture_output=True).stdout


def clean(s):
    # GROBID keeps the line breaks and tabs of the PDF's layout
    return re.sub(r"\s+", " ", s or "").strip() or None


def paper_of(d):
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
    return {
        "title": clean(pre.get("title")) or clean(info.get("title")),
        "doi": doi or None,
        "url": pre.get("url"),
        "keywords": [k for k in kw if isinstance(k, str) and k.strip()],
        "authors": authors,
    }


def main(repo, out):
    names = git(repo, "ls-tree", "--name-only", "origin/main", "data/papers/").decode().split()
    papers = {}
    for name in names:
        osf_id = name.rsplit("/", 1)[-1].removesuffix(".json.gz")
        try:
            d = json.loads(gzip.decompress(git(repo, "show", f"origin/main:{name}")))
            papers[osf_id] = paper_of(d)
        except Exception as e:  # one unreadable file does not stop the others
            print(f"{osf_id}: {e}", file=sys.stderr)
    with open(out, "w", encoding="utf-8") as f:
        json.dump(papers, f, ensure_ascii=False)
    print(f"{len(papers)} papers written to {out}")


if __name__ == "__main__":
    main(*sys.argv[1:3])
