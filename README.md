# Scienceverse Database

A website to search the files and variables of shared research data. Each
study is described by an RO-Crate (`ro-crate-metadata.json`) that
[metacheck](https://www.scienceverse.org/metacheck/) wrote from the files its
authors shared, with `repo_file_metadata()` or `FAIR_repo()`.

The site has two kinds of pages:
- a search over **studies**, by title, author and keyword. Its filters:
  - the kinds of file a study shares (data, code, documentation, materials);
  - a file format (`.sav`, `.qsf`, `.psyexp`, ...);
  - the size of its largest data table;
  - the share of its variables a codebook labels;
  - whether its licence is known.
- a search over **variables**, by name, label, question text, concept and value codes (so "strongly agree" finds every item with that response option). Its filters: level of measurement, type, role, concept, unit, having value codes or a label, a minimum N, and a range for the mean.
- a search over the **code** of the studies: full text, by word (`lmer`), prefix (`brm*`) or phrase (`"read csv"` finds `read.csv`), by language, with the study, file and a highlighted snippet, and the whole file on request;
- a page per study, with its files, its variables, what its code does, and how the study was run.

Studies are also filtered by what their code does: the methods it uses (mixed models, SEM, meta-analysis, t-tests, ...), a package it loads, and whether it reads a data file the study does not share.

## The code

`scripts/extract_code.py` copies the code files of each study into `code.jsonl.gz`, next to its crate on pCloud. It reads them from the zip the study's files came in, and records each file's text, language and the SHA-256 of the original.
- **Copied:** analysis and experiment languages, up to 1 MB per file, and notebooks without their outputs.
- **Left out:** copies of libraries.
- **Not changed:** the originals.

The nightly build then:
- finds what the code does with `scripts/code_features.py`;
- writes a full-text index with `scripts/build_code_db.py`. This is an SQLite database in 10 MB chunks, which the page searches with [sql.js-httpvfs](https://github.com/phiresky/sql.js-httpvfs) (Apache-2.0, in `site/vendor/`), fetching only the parts a search needs.
  - **The index holds no text.** The texts are kept apart, compressed with zstd per study and its other versions. The page fetches only the blocks of the results it shows, and unpacks them with [fzstd](https://github.com/101arrowz/fzstd) (MIT, in `site/vendor/`).
  - **A text that appears in several places,** such as a script in every version of a preprint, is indexed once.
  - **Size, measured on 16,569 distinct texts (197 MB of code):** with the texts inside it, the index was 257 MB. Without them it is 49 MB, plus 30 MB for the texts compressed per study, because code repeats a lot within a study and its versions. Compressed file by file, the texts were 49 MB.

A study's page (`data/crate/<id>.json.zst`) is compressed with zstd as well. A study with many variables has them in parts of 2,000, loaded when they are needed: one preprint has 112,964 variables, 139 MB as plain JSON.

The site is published on GitHub Pages, which allows 1 GB per site. In December 2026 it held 1,731 studies in about 210 MB.

## How it works

The RO-Crates are on pCloud, in the folder `Applications/metacheck`:

| Folder | Crates | Written by |
|---|---|---|
| `metacheck_downloads/psyarxiv/<id>/` | one per checked PsyArXiv preprint, next to its `files.zip` | `scripts/make_psyarxiv_crates.R` (and later the psyarxiv_metacheck server) |
| `rocrates/researchbox/<id>/` | one per ResearchBox box in the compact archive | `repo_cache_archive()` in bes_validation |

Every night, `.github/workflows/site.yml`:
1. lists every `ro-crate-metadata.json` under those folders through pCloud's API;
2. downloads the crates that are new or changed (the others are in the Actions cache);
3. builds the search index with `scripts/build_index.py`;
4. publishes the site (`site/`) and the index on GitHub Pages.

The index is never committed. A crate's folder name is its key, and the folder above that is its source.

**What is shown:** of the people a crate names (the paper's authors), the site shows names, ORCIDs and affiliations, not their email addresses or contact points. Everything that comes from the shared files (file names, variable names, labels, codes, example values) is shown exactly as the crate has it. The data are public as their authors shared them, and are never changed.

## Setting up

The workflow needs two repository secrets:
- `PCLOUD_TOKEN`
- `PCLOUD_HOST`

These are the pCloud key that psyarxiv_metacheck also uses, made by `scripts/pcloud_login.py` in medrxiv_metacheck. Its root is the folder `Applications/metacheck`.

```sh
gh secret set PCLOUD_TOKEN -R scienceverse/scienceverse-database
gh secret set PCLOUD_HOST -R scienceverse/scienceverse-database
```

## Running it locally

With pCloud's drive at `P:`:

```sh
python scripts/extract_code.py researchbox   # and psyarxiv: the code of new studies
python scripts/build_index.py --out site/data --local "P:/Applications/metacheck"
python scripts/serve.py 8000   # then open http://localhost:8000 (a server that answers range requests, as the code search needs)
```

## Making the PsyArXiv crates

```sh
# the paper details of every checked preprint (title, DOI, keywords, authors)
python scripts/psyarxiv_papers.py ../psyarxiv-reproducibility work/psyarxiv_papers.json
# one crate per preprint, from downloaded/ in its files.zip; with 3 workers:
Rscript scripts/make_psyarxiv_crates.R <metacheck library> work/psyarxiv_papers.json \
  "P:/Applications/metacheck/metacheck_downloads/psyarxiv" work/psyarxiv_log_1.csv 1 3
```

A preprint whose crate this version of metacheck already wrote is skipped.
