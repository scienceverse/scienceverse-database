# Scienceverse Database

A website to search the files, variables, code and references of shared
research data: <https://www.scienceverse.org/scienceverse-database/> (GitHub Pages, on the scienceverse.org domain).

Each study is described by an RO-Crate (`ro-crate-metadata.json`) that
[metacheck](https://www.scienceverse.org/metacheck/) wrote from the files its
authors shared, with `repo_file_metadata()` (the same RO-Crate `FAIR_repo()`
writes). The studies come from two places:
- [ResearchBox](https://researchbox.org): every box;
- the repositories linked in the preprints that a Metacheck report site
  checked ([PsyArXiv](https://lakens.github.io/psyarxiv_metacheck/),
  [medRxiv](https://lakens.github.io/medrxiv_metacheck/)).

This README describes what the site offers, how the crates are made, how the
site is built from them every night, which keys it needs, and how to do all of
it on your own computer.

Contents:
1. [What the site offers](#what-the-site-offers)
2. [How it fits together](#how-it-fits-together)
3. [The folders on pCloud](#the-folders-on-pcloud)
4. [Making the crates](#making-the-crates)
5. [The index](#the-index)
6. [The website](#the-website)
7. [On the server: the nightly build](#on-the-server-the-nightly-build)
8. [Keys and access](#keys-and-access)
9. [Running it locally](#running-it-locally)
10. [The scripts](#the-scripts)
11. [What is shown, and what is not](#what-is-shown-and-what-is-not)
12. [Known problems](#known-problems)

## What the site offers

Four searches, each a tab:
- **Studies:** by title, author and keyword. Filters:
  - the repository the files were downloaded from (GitHub, OSF, Zenodo, ResearchBox, figshare, ...);
  - the kinds of file a study shares (data, code, documentation, materials);
  - a README, a codebook file, labelled variables;
  - analysis and experiment software, data formats, any file format (`.sav`, `.qsf`, `.psyexp`, ...);
  - the size of its largest data table, the share of its variables a codebook labels;
  - what its code does: the methods it uses (mixed models, SEM, meta-analysis, t-tests, ...), a package it loads, whether it reads a data file the study does not share, and whether it loads an R package its references do not name;
  - whether it has a reference list, and whether its licence is known.
- **Variables:** by name, label, question text, concept and value codes (so "strongly agree" finds every item with that response option). Filters: level of measurement, type, role, concept, unit, shape of the values, having value codes or a label, a minimum N, and a range for the mean.
- **Code:** full text, by word (`lmer`), prefix (`brm*`) or phrase (`"read csv"` finds `read.csv`), by language, with the study, file and a highlighted snippet, and the whole file on request.
- **References:** the works the preprints cite, by title, author, journal, year or DOI, the most cited first, each with the studies that cite it.

Above the tabs, **Every source** chooses where a study came from (ResearchBox,
PsyArXiv, medRxiv), and the green **Clear selection** button clears the
search, the source and the filters of every tab.

Each study has its own page (`#/s/<id>`):
- its files, each with where it can be downloaded;
- its variables, each with its statistics, codes and why it has its level of measurement;
- what its code does;
- the works its paper cites;
- how the study was run, as far as the crate tells.

## How it fits together

```
 report sites (psyarxiv_metacheck,         researchbox_archive
 medrxiv_metacheck), GitHub Actions        (its own repository, run by hand)
   │ download the files each preprint        │ a zip per box, a compact archive
   │ links, store files.zip on pCloud        │
   ▼                                         ▼
 scripts/preprint_papers.py               code/09_remake_crates.R
 scripts/make_preprint_crates.R           (metacheck repo_file_metadata())
 (metacheck repo_file_metadata())            │
   │                                         │
   ▼                                         ▼
 pCloud  Applications/metacheck/metacheck_downloads/<site>/<id>/ro-crate-metadata.json
         Applications/metacheck/rocrates/researchbox/<id>/ro-crate-metadata.json
         and beside each crate code.jsonl.gz      ◄── scripts/extract_code.py
   │
   ▼  every night, .github/workflows/site.yml (GitHub Actions)
 scripts/build_index.py  (with code_features.py and build_code_db.py)
   │
   ▼
 GitHub Pages: site/ with the index in data/
```

Three steps, by three kinds of program:
1. **The files are downloaded** by the report sites' update runs (preprints) or were archived once (ResearchBox).
2. **The crates and the code copies are written** by hand, on a computer with pCloud's drive and R with metacheck: `make_preprint_crates.R`, `09_remake_crates.R` and `extract_code.py`.
3. **The index and the site are built** every night on GitHub, from what pCloud holds then. Nothing of the index is committed.

## The folders on pCloud

Everything is in pCloud's folder `Applications/metacheck` (`P:/Applications/metacheck` with pCloud's drive at `P:`):

| Folder | What | Written by |
|---|---|---|
| `metacheck_downloads/<site>/<id>/files.zip` | the files a report site's checks downloaded for preprint `<id>` (`downloaded/`: one folder per repository; `run/`: where its code ran) | the report site's update run |
| `metacheck_downloads/<site>/<id>/ro-crate-metadata.json` | the preprint's crate, with its references | `scripts/make_preprint_crates.R` |
| `metacheck_downloads/<site>/<id>/code.jsonl.gz` | a copy of its code files, for the code search | `scripts/extract_code.py` |
| `rocrates/researchbox/<id>/ro-crate-metadata.json` | a ResearchBox box's crate | `code/09_remake_crates.R` in researchbox_archive |
| `rocrates/researchbox/<id>/code.jsonl.gz` | a copy of its code files | `scripts/extract_code.py` |

`<site>` is the report site's folder: `psyarxiv`, `medrxiv` (and `socarxiv`, ... when those sites store their files). A crate's folder name is its key, and the folder above it its source: the study `psyarxiv-235xv_v1` is `metacheck_downloads/psyarxiv/235xv_v1/`.

The ResearchBox zips themselves are outside this folder, in `P:/researchbox_archive` (`raw/zenodo/`, `raw/api/`, and the compact archive in `compact/`).

## Making the crates

The crates are written on a computer with pCloud's drive at `P:` and R with metacheck installed (the crate is the one that version writes: use a recent version from the `dev` branch). A crate that the same metacheck version already wrote is skipped, so a stopped run can be started again.

### The preprints of a report site

A report site keeps what its checks download on pCloud (its update runs need the secrets `PCLOUD_TOKEN` and `PCLOUD_HOST`, see [Keys and access](#keys-and-access)). For its preprints, here medRxiv:

```sh
# 1. The paper details of every checked preprint, one file per preprint:
#    title, DOI, keywords, authors (with ORCID, affiliation, CRediT roles), and
#    its references (as read from the paper, their Crossref matches, and each
#    as the paper prints it). Read from data/papers/ of the report site's
#    repository, as committed on origin/main (the clone's files are not changed).
python scripts/preprint_papers.py ../medrxiv_metacheck work/papers/medrxiv

# 2. One crate per preprint, from downloaded/ in its files.zip, with the paper
#    details and the list of files the site's repository check stored (so each
#    file has the address it can be downloaded from). With 3 workers, each in
#    its own terminal:
Rscript scripts/make_preprint_crates.R <metacheck library> work/papers/medrxiv \
  "P:/Applications/metacheck/metacheck_downloads/medrxiv" work/medrxiv_log_1.csv 1 3
Rscript scripts/make_preprint_crates.R <metacheck library> work/papers/medrxiv \
  "P:/Applications/metacheck/metacheck_downloads/medrxiv" work/medrxiv_log_2.csv 2 3
Rscript scripts/make_preprint_crates.R <metacheck library> work/papers/medrxiv \
  "P:/Applications/metacheck/metacheck_downloads/medrxiv" work/medrxiv_log_3.csv 3 3

# 3. The code of those preprints (a study whose code.jsonl.gz is newer than its
#    zip is skipped)
python scripts/extract_code.py medrxiv
```

- `<metacheck library>` is the R library folder metacheck is installed in.
- **The log decides what is skipped.** A preprint is skipped only when the log file you give lists it as written by this metacheck version. So to go on after an earlier run, give a log that holds the earlier rows: merge the earlier logs into one (say `work/medrxiv_log_all.csv`) and pass that.
- **Large preprints:** one preprint can have tens of thousands of variables. A worker can take hours on it; the others go on.

### The ResearchBox boxes

The boxes are archived and their crates written in the repository
[researchbox_archive](https://github.com/Lakens/researchbox_archive), not here:

```sh
# in researchbox_archive, from its root
Rscript code/09_remake_crates.R [--only 317,404] [--workers 2] [--minutes 60]
```

Per box, in its own R process:
1. **Unpack:** the box's zip is unpacked into `C:/researchbox_tmp/remake/<id>`.
2. **Describe:** `repo_file_metadata()` describes it, with the compact archive's list of contents, the box's title and its address on researchbox.org.
3. **Store:** the crate is written to `P:/researchbox_archive/compact/<id>` and copied to `P:/Applications/metacheck/rocrates/researchbox/<id>`.

Its log is `data/remake_crates_log.csv` there. `METACHECK_LIB` can name the R library to load metacheck from. Box 5014 (32 GB of tables) runs alone, after all others, and only with 40 GB free on `C:`.

The ResearchBox crates name no paper, so they have no references. Then the code of the boxes, from their zips in `P:/researchbox_archive/raw`:

```sh
python scripts/extract_code.py researchbox
```

### The code copies (`code.jsonl.gz`)

`scripts/extract_code.py` copies the code files of each study into `code.jsonl.gz`, next to its crate, one JSON line per file: its path as the crate gives it, language, SHA-256 of the original, size, encoding and text. It reads them from the zip the study's files came in.
- **Copied:** analysis and experiment languages (R, R Markdown, Quarto, Python, Jupyter, SPSS, Stata, SAS, MATLAB, Mplus, Stan, Julia, JavaScript, ...), up to 1 MB per file, and notebooks without their outputs.
- **Left out:** copies of libraries (jQuery, jsPsych, minified files, `node_modules`, `lib/`, `dist/`, ...), and files in a zip inside the zip when that inner zip is over 500 MB.
- **Not changed:** the originals. The text is a copy for searching, decoded as UTF-8, or as Windows-1252 when that fails.

`python scripts/extract_code.py psyarxiv --only 235xv_v1` does one study.

## The index

`scripts/build_index.py` reads every crate and writes the files the website reads:

| File | What |
|---|---|
| `data/meta.json` | when the index was built, and the totals |
| `data/crates.json` | one row per study, for the studies' search and filters |
| `data/vars.json`, `data/vars_stats.json` | every variable, column by column (its texts once each), and their statistics |
| `data/crate/<id>.json.zst` | one study in full: files, variables (in parts of 2,000: `<id>.1.json.zst`, ...), code, how it was run |
| `data/crate/<id>.refs.json.zst` | the works its paper cites |
| `data/refs.json.zst` | every work the studies cite, with the studies that cite it |
| `data/code/` | the code's full-text index (below) |

The `.zst` files are JSON compressed with zstd. The page unpacks them with [fzstd](https://github.com/101arrowz/fzstd) (MIT, in `site/vendor/`). One preprint has 112,964 variables, 139 MB as plain JSON, which is why a study's variables come in parts.

### What the code does

`scripts/code_features.py` finds, with patterns, not by running the code:
- the languages;
- the packages the code loads (R's `library()`, `require()`, `p_load()`, `pkg::`; Python's `import`), and of those the R packages apart;
- the kinds of analysis it runs (by the functions it calls);
- the data files it reads and writes.

A call in a comment counts too, and a file name built while the code runs is missed.

### The code search

`scripts/build_code_db.py` writes a full-text index of the code: an SQLite database (FTS5) in 10 MB chunks, which the page searches with [sql.js-httpvfs](https://github.com/phiresky/sql.js-httpvfs) (Apache-2.0, in `site/vendor/`), fetching only the parts a search needs.
- **The chunks are named `code.sqlite3.000.png`, ...,** though they are not images. GitHub Pages gzips the files it serves as `application/octet-stream` (as of December 2026, also for sql.js-httpvfs's own demo), and the browser cannot read a range of a gzipped file. Images it serves as they are. The one change to the vendored `sqlite.worker.js` is that it adds `urlSuffix` from `code.json` to each chunk's address.
- **The index holds no text.** The texts are kept apart, compressed with zstd per study and its other versions (`data/code/blocks/<n>.zst`). The page fetches only the blocks of the results it shows.
- **A text that appears in several places,** such as a script in every version of a preprint, is indexed once.
- **Size, measured on 16,569 distinct texts (197 MB of code):** with the texts inside it, the index was 257 MB. Without them it is 49 MB, plus 30 MB for the texts compressed per study, because code repeats a lot within a study and its versions. Compressed file by file, the texts were 49 MB.

### The references

The crate of a preprint holds the works its paper cites (`citation`), as metacheck matched its reference list in Crossref: a matched reference as Crossref describes it, the others as read from the paper, and each also as the paper prints it (`metacheck:referenceText`). A match can be wrong, so the study's page shows the printed reference next to each one. A work with a DOI has the same id in every crate, so the site counts the studies that cite it. A work without one is counted by its title and year. A title is shown with Crossref's formatting (italics, bold, sub- and superscripts, small capitals).

**R packages the references do not name:** the R packages a study's code loads (without R's base packages) whose name is not a word in any reference's title, printed text or address.
- **The tidyverse:** a package of the tidyverse (ggplot2, dplyr, ...) counts as named when the tidyverse is cited, as `citation("tidyverse")` asks.
- **Package names that are words:** a package whose name is also an ordinary word (car, here, scales) can count as named by a title that uses the word, so a few are missed.

### The repositories

A study's repositories are told by the top folders of its files, which metacheck names after the address it downloaded (`github.com_owner_repo`, `osf.io_abcde`, `doi.org_10.5281_zenodo.123`), and by the files' own addresses where the crate has them. A DOI tells its repository by its prefix (10.17605 OSF, 10.5281 Zenodo, 10.6084 figshare, 10.5061 Dryad, 10.17632 Mendeley Data, 10.7910 and 10.5683 Dataverse). Any other is "another repository". The lists are `REPO_HOSTS` and `REPO_DOIS` in `build_index.py`, and the filter's order is `REPOS` in `site/app.js`.

## The website

`site/` is a static site, without a build step:
- `index.html`: the page;
- `app.js`: everything it does (searches, filters, a study's page, routing by `#/s/<id>` and `#/cites/<DOI or title>`);
- `style.css`: in the look of the Metacheck report sites;
- `fonts/`: Cabin, served from the site itself (SIL Open Font License);
- `images/`;
- `vendor/`: sql.js-httpvfs and fzstd.

The site loads `meta.json` and `crates.json` when it opens. Everything else loads when it is needed: the variables when the Variables tab is opened, the code index at the first code search, the cited works when the References tab is opened, a study's page when it is opened.

GitHub Pages allows 1 GB per site. On 8 December 2026 the site held 2,301 studies (873 from ResearchBox, 865 from PsyArXiv and 563 from medRxiv) in about 366 MB, with 1.36 million variables and 57,570 code files.

## On the server: the nightly build

`.github/workflows/site.yml` runs on GitHub Actions:
- **When:** every night at 03:41 UTC, after each push to `main`, and by hand (Actions tab, "Build and publish the site", "Run workflow"; or `gh workflow run site.yml -R scienceverse/scienceverse-database`).
- **Steps:**
  1. restore the crates downloaded before from the Actions cache (`.crate_cache`, by pCloud hash);
  2. list every `ro-crate-metadata.json` and `code.jsonl.gz` under `/metacheck_downloads` and `/rocrates` through pCloud's API (`listfolder`), and download only the files that are new or changed (`getfilelink`);
  3. copy `site/` to `_site/` and build the index into `_site/data` with `build_index.py`;
  4. publish `_site` on GitHub Pages. GitHub's publishing step fails now and then on GitHub's side, so it is tried up to three times.
- **How long:** about 5 to 15 minutes. Runs wait for each other (`concurrency: pages`).
- **The log:** a crate that could not be read is named in the log of "Build the index" ("not read" or "skipped"); the run goes on without it.

The workflow needs the repository secrets `PCLOUD_TOKEN` and `PCLOUD_HOST`, and GitHub Pages set to "GitHub Actions" (Settings, Pages, Source).

## Keys and access

| What | Needed for | Where it is kept |
|---|---|---|
| pCloud access key `PCLOUD_TOKEN` and its region `PCLOUD_HOST` (`eapi.pcloud.com` for Europe, `api.pcloud.com` for the US) | the nightly build reads the crates; the report sites' update runs store their downloads | repository secrets of scienceverse-database, psyarxiv_metacheck and medrxiv_metacheck |
| pCloud's drive (pCloud Drive, mounted at `P:`), logged in to the account that owns `Applications/metacheck` | writing the crates and code copies, and building the index locally | your computer |
| GitHub, with write access to scienceverse/scienceverse-database | pushing, running the workflow, setting secrets (`gh` logged in) | your GitHub account |
| A ResearchBox API key `RESEARCHBOX_API_KEY` | only researchbox_archive, to download boxes, within ResearchBox's published limits | an environment variable on your computer, never in a file or the repository |

**The pCloud key.** The key is an OAuth access token of a pCloud app, made once by `scripts/pcloud_login.py` in [medrxiv_metacheck](https://github.com/Lakens/medrxiv_metacheck):
1. Register an app at <https://docs.pcloud.com/my_apps/> (any name). Its page shows a Client ID and a Client secret.
2. Run `python scripts/pcloud_login.py` there. It asks for both and opens pCloud's approval page; log in (with two-step verification if you have it) and approve. Then it asks for the code pCloud shows.
3. It saves the key and region as the secrets `PCLOUD_TOKEN` and `PCLOUD_HOST` of the two report repositories, and never prints the key.

The key's root is the folder `Applications/metacheck`, so it sees nothing else of the pCloud account. It stays valid until the app's access is removed in pCloud (Settings, Apps). For this repository, set the same two secrets:

```sh
gh secret set PCLOUD_TOKEN -R scienceverse/scienceverse-database
gh secret set PCLOUD_HOST -R scienceverse/scienceverse-database
```

(`gh secret set` asks for the value, so it is not in your shell history.) Never commit a key or paste it into an issue. To build locally from pCloud's API instead of the drive, set them as environment variables for that run only.

## Running it locally

Needs Python 3.9 or newer, and `pip install zstandard`. Writing crates also needs R with metacheck. All other Python modules come with Python.

**The index and the site, from pCloud's drive:**

```sh
python scripts/build_index.py --out site/data --local "P:/Applications/metacheck"
python scripts/serve.py 8000      # then open http://localhost:8000
```

**The same, from pCloud's API, as the server does:**

```sh
# PCLOUD_TOKEN and PCLOUD_HOST set in the environment
python scripts/build_index.py --out site/data --cache .crate_cache
```

- **Use `serve.py` to serve the site.** It answers HTTP range requests, as GitHub Pages does, which the code search needs. Python's own `http.server` does not answer them.
- **Reading from the drive is slow.** It reads every crate through pCloud's drive, which can take long. For a quick test, copy a few study folders (`ro-crate-metadata.json` and `code.jsonl.gz`) into a folder with the same layout (`<folder>/metacheck_downloads/psyarxiv/<id>/`, `<folder>/rocrates/researchbox/<id>/`) and pass that folder to `--local`.
- **Nothing here is committed.** `site/data/`, `_site/`, `.crate_cache/` and `work/` are in `.gitignore`.

## The scripts

| Script | What | Where it runs |
|---|---|---|
| `scripts/preprint_papers.py` | the paper details and references of each preprint of a report site | locally |
| `scripts/make_preprint_crates.R` | a crate per preprint, next to its `files.zip` | locally (R, metacheck, pCloud's drive) |
| `scripts/extract_code.py` | `code.jsonl.gz`, the code of each study | locally (pCloud's drive) |
| `scripts/build_index.py` | the index (`data/`), from pCloud's API or drive | the server, or locally |
| `scripts/code_features.py` | what a study's code does (used by `build_index.py`) | with `build_index.py` |
| `scripts/build_code_db.py` | the code's full-text index (used by `build_index.py`) | with `build_index.py` |
| `scripts/serve.py` | a local web server with range requests | locally |
| `code/09_remake_crates.R` in researchbox_archive | a crate per ResearchBox box | locally (R, metacheck, pCloud's drive) |
| `scripts/pcloud_login.py` in medrxiv_metacheck | the pCloud key, as GitHub secrets | once, locally |

## What is shown, and what is not

- **The people a crate names** (the paper's authors): the site shows their names, ORCIDs and affiliations, not their email addresses or contact points.
- **What comes from the shared files** (file names, variable names, labels, codes, example values): shown exactly as the crate has it. The data are public as their authors shared them, and are never changed.
- **The references:** shown as Crossref or the paper gives them, with Crossref's formatting.

The descriptions are automated: they miss things and get things wrong. The site says so, and asks people to report errors as [issues](https://github.com/scienceverse/scienceverse-database/issues).

## Known problems

- **A file pCloud's server has wrong.** A crate pCloud's server holds can differ from the copy on the drive. On 8 December 2026, `psyarxiv/57wtk_v2` had a wrong byte on the server ("not read ... can't decode byte 0x85"), while the drive's copy was valid. Writing the drive's copy again, byte for byte the same, makes pCloud upload it again.
- **GitHub Pages compresses files.** If the code search stops working, check how Pages serves the chunks: `curl -sI -H "Accept-Encoding: gzip" <site>/data/code/code.sqlite3.000.png` must show no `content-encoding: gzip`.
- **Browser extensions break the code search in tests.** In a headless browser on a computer with extensions, the code search's range requests can fail now and then. Test with `--disable-extensions`. The page itself runs a query again, up to twice, after a network error.
