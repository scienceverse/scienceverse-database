# Scienceverse Database

The Scienceverse Database is a website where you can search through the files, variables, code and references of research data that scientists have shared: <https://www.scienceverse.org/scienceverse-database/>.

Many researchers now share their data and code, which is great. But once the files are in a repository, it is surprisingly difficult to find them again. If you want to know which studies measured a specific variable, which studies used a specific R package, or which studies cite a specific paper and also shared their data, there is no easy way to find out. I built this site to make that possible. Every study in the database is described in an RO-Crate (a `ro-crate-metadata.json` file) that [metacheck](https://www.scienceverse.org/metacheck/) writes, with the function `repo_file_metadata()`, from the files the authors shared. At the moment, the studies come from two sources. The first is the repositories linked in preprints that one of the Metacheck report sites has checked ([PsyArXiv](https://lakens.github.io/psyarxiv_metacheck/), [medRxiv](https://lakens.github.io/medrxiv_metacheck/), [SocArXiv](https://lakens.github.io/socarxiv_metacheck/), [EdArXiv](https://lakens.github.io/edarxiv_metacheck/), [EcoEvoRxiv](https://lakens.github.io/ecoevorxiv_metacheck/), [MetaArXiv](https://lakens.github.io/metaarxiv_metacheck/) and [SportRxiv](https://lakens.github.io/sportrxiv_metacheck/)). The second is [ResearchBox](https://researchbox.org), where we describe every box.

This README explains what the site does, how the RO-Crates are made, how the site is rebuilt every night, which keys and access you need, and how you can do all of this on your own computer. I wrote it so that someone else can take over the work, or repeat it.

## What you can search

The site has four tabs. In **Studies** you can search by title, author and keyword, and then filter the results. For example, you can look for studies whose files were downloaded from GitHub or OSF, studies that share both data and code, studies with a README or a codebook, studies that use specific software or file formats (such as `.sav`, `.qsf` or `.psyexp`), or studies whose code fits a mixed model or a meta-analysis. You can also look for studies whose code reads a data file that the authors did not share, or that loads an R package that is not cited in the paper. In **Variables** you can search through the names, labels, question texts and value codes of every variable, so a search for "strongly agree" finds every item with that response option. In **Code** you can search the full text of all shared code, by word (`lmer`), by prefix (`brm*`), or by phrase (`"read csv"` also finds `read.csv`). In **References** you can search the works that the preprints cite, and see which studies in the database cite them.

Above the tabs you can choose the source of the studies (one of the seven preprint servers, or ResearchBox). People told me they often forgot that a filter was still on, so there is a green **Clear selection** button that clears the search, the source, and the filters of every tab.

Every study has its own page (`#/s/<id>`). It lists the files (with where each file can be downloaded), the variables (with their descriptive statistics, value codes, and the reason metacheck gave a variable its level of measurement), what the code does, the works the paper cites, and how the study was run, as far as the RO-Crate tells us.

## How it fits together

There are three steps, and each is done by a different program. First, the files are downloaded. For preprints, the report sites do this when they check new preprints every night. The ResearchBox boxes were archived once. Second, the RO-Crates and a copy of the code are written. I do this by hand, on a computer that has pCloud's drive and R with metacheck. Third, every night GitHub builds the index and the website from whatever is on pCloud at that moment. Note that nothing of the index is committed to this repository.

```
 report sites (psyarxiv_metacheck,         researchbox_archive
 medrxiv_metacheck, ...), GitHub Actions   (its own repository, run by hand)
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

## Where the files are on pCloud

Everything is stored in the pCloud folder `Applications/metacheck`. With pCloud's drive mounted at `P:`, that is `P:/Applications/metacheck`.

| Folder | What it holds | Written by |
|---|---|---|
| `metacheck_downloads/<site>/<id>/files.zip` | the files the checks of a report site downloaded for preprint `<id>` (`downloaded/` has one folder per repository, `run/` is where its code was run) | the report site's nightly run |
| `metacheck_downloads/<site>/<id>/ro-crate-metadata.json` | the RO-Crate of the preprint, with its references | the report site's nightly run (made by the SURF server, from metacheck 0.6.0.1), or `scripts/make_preprint_crates.R` |
| `metacheck_downloads/<site>/<id>/code.jsonl.gz` | a copy of its code files, for the code search | `scripts/extract_code.py` |
| `metacheck_downloads/<site>/<id>/openscales/<code>/<code>.osd` | each scale metacheck found in the data, in the [OpenScales](https://github.com/stmueller/OpenScales) format (OSD 1.1.0); the RO-Crate lists these files and each scale points to its own | with the RO-Crate (metacheck 0.5.2.39 and later) |
| `metacheck_downloads/<site>/<id>/parts.rds` | what the RO-Crate was written from, so that it can be written again without the files (metacheck 0.6.0.1 and later) | with the RO-Crate |
| `rocrates/researchbox/<id>/ro-crate-metadata.json` | the RO-Crate of a ResearchBox box | `code/09_remake_crates.R` in researchbox_archive |
| `rocrates/researchbox/<id>/code.jsonl.gz` | a copy of its code files | `scripts/extract_code.py` |

`<site>` is the folder of the report site, such as `psyarxiv` or `medrxiv`. The name of a study's folder is its key, and the folder above it is its source, so the study `psyarxiv-235xv_v1` is in `metacheck_downloads/psyarxiv/235xv_v1/`. The ResearchBox zips themselves are not in this folder, but in `P:/researchbox_archive` (in `raw/zenodo/`, `raw/api/`, and the compact archive in `compact/`).

## Making the RO-Crates

You make the RO-Crates on a computer with pCloud's drive at `P:` and R with metacheck installed. What is in an RO-Crate depends on the version of metacheck that wrote it, so use a recent version from the `dev` branch. If the same version of metacheck already wrote an RO-Crate, it is skipped, which means you can simply start a run again after it stopped.

### Preprints from a report site

A report site stores what its checks download on pCloud (for this, its nightly runs need the secrets `PCLOUD_TOKEN` and `PCLOUD_HOST`, see [Keys and access](#keys-and-access)). For the medRxiv preprints, you would run:

```sh
# 1. The details of every checked preprint, one file per preprint: title, DOI,
#    keywords, authors (with ORCID, affiliation and CRediT roles), and the
#    references (as metacheck read them from the paper, their Crossref match,
#    and as the paper prints them). These are read from data/papers/ of the
#    report site's repository as committed on origin/main; the files in your
#    clone are not changed.
python scripts/preprint_papers.py ../medrxiv_metacheck work/papers/medrxiv

# 2. One RO-Crate per preprint, from downloaded/ in its files.zip, with the
#    paper's details and the list of files the repository check stored (so we
#    know where each file can be downloaded). Here with 3 workers, each in its
#    own terminal:
Rscript scripts/make_preprint_crates.R <metacheck library> work/papers/medrxiv \
  "P:/Applications/metacheck/metacheck_downloads/medrxiv" work/medrxiv_log_1.csv 1 3
Rscript scripts/make_preprint_crates.R <metacheck library> work/papers/medrxiv \
  "P:/Applications/metacheck/metacheck_downloads/medrxiv" work/medrxiv_log_2.csv 2 3
Rscript scripts/make_preprint_crates.R <metacheck library> work/papers/medrxiv \
  "P:/Applications/metacheck/metacheck_downloads/medrxiv" work/medrxiv_log_3.csv 3 3
#    The experimental tasks in the trial-level files are described too, with
#    a metacheck that can (0.6.1.2 or later). A preprint whose checks are new
#    enough (CRATE_CHECKS_SINCE) but whose crate has no tasks yet gets the
#    tasks alone, from its files.zip, without the other checks. After a
#    change to how tasks are found, set CRATE_TASKS_SINCE to its day.

# 3. The code of these preprints (a study is skipped when its code.jsonl.gz is
#    newer than its zip)
python scripts/extract_code.py medrxiv
```

`<metacheck library>` is the R library folder in which metacheck is installed. It is worth knowing that the log decides what is skipped: a preprint is only skipped when the log file you give lists it as written by the same version of metacheck. If you want to continue an earlier run, merge the earlier logs into one file (say `work/medrxiv_log_all.csv`) and pass that file. Some preprints have tens of thousands of variables, and a worker can spend hours on a single one. The other workers simply continue.

### ResearchBox

The boxes are archived, and their RO-Crates written, in a different repository, [researchbox_archive](https://github.com/Lakens/researchbox_archive):

```sh
# in researchbox_archive, from its root
Rscript code/09_remake_crates.R [--only 317,404] [--workers 2] [--minutes 60]
```

Every box is handled in its own R process. The zip of the box is unpacked into `C:/researchbox_tmp/remake/<id>`, `repo_file_metadata()` describes it (with the list of contents of the compact archive, the title of the box, and its address on researchbox.org), and the RO-Crate is written to `P:/researchbox_archive/compact/<id>` and copied to `P:/Applications/metacheck/rocrates/researchbox/<id>`. The log is `data/remake_crates_log.csv` in that repository, and `METACHECK_LIB` can name the R library metacheck is loaded from. Box 5014 contains 32 GB of tables, so it runs alone, after all other boxes, and only when there is 40 GB free on `C:`. The ResearchBox RO-Crates do not name a paper, so they have no references. After the RO-Crates are made, copy the code of the boxes from their zips in `P:/researchbox_archive/raw`:

```sh
python scripts/extract_code.py researchbox
```

### The copies of the code

`scripts/extract_code.py` copies the code files of each study into `code.jsonl.gz`, next to its RO-Crate. Each line is one file: its path as the RO-Crate gives it, its language, the SHA-256 of the original, its size and encoding, and its text. The files are read from the zip in which the study's files were stored. We copy analysis and experiment code (R, R Markdown, Quarto, Python, Jupyter, SPSS, Stata, SAS, MATLAB, Mplus, Stan, Julia, JavaScript, and more), up to 1 MB per file, and notebooks without their output. We leave out copies of libraries that authors include in their repository (such as jQuery, jsPsych, minified files, `node_modules`, `lib/` and `dist/`), and files in a zip inside the zip when that inner zip is larger than 500 MB. The originals are never changed; the text is a copy for searching, read as UTF-8, or as Windows-1252 when that fails. You can do a single study with `python scripts/extract_code.py psyarxiv --only 235xv_v1`.

## The index

`scripts/build_index.py` reads every RO-Crate and writes the files the website reads:

| File | What it holds |
|---|---|
| `data/meta.json` | when the index was built, and the totals |
| `data/crates.json` | one row per study, for the search and the filters of the Studies tab |
| `data/vars.json`, `data/vars_stats.json` | every variable, stored column by column (each text only once), and their statistics |
| `data/crate/<id>.json.zst` | one study in full: files, variables (in parts of 2,000: `<id>.1.json.zst`, ...), code, and how the study was run |
| `data/crate/<id>.refs.json.zst` | the works its paper cites |
| `data/refs.json.zst` | every work the studies cite, with the studies that cite it |
| `data/code/` | the full-text index of the code (see below) |
| `data/scales/` | every scale metacheck found in the data files: a database the Scales tab searches (see below) |
| `data/tasks/` | every experimental task metacheck found in the trial-level data files: a database the Tasks tab searches (see below) |
| `data/osd/<id>/<code>.osd` | each scale's OpenScales file, as the RO-Crate's `openscales/<code>/<code>.osd`, without spacing; a study's page links to it |

The `.zst` files are JSON compressed with zstd, which the page unpacks with [fzstd](https://github.com/101arrowz/fzstd) (MIT license, in `site/vendor/`). The variables of a study are split into parts because some studies are very large. One preprint has 112,964 variables, which is 139 MB as plain JSON.

### The tasks

`scripts/build_tasks_db.py` makes the experimental tasks into a database in the same way as the scales (`data/tasks/`, read in the browser in chunks). A task is an entry of type `metacheck:Task` in a study's RO-Crate, which metacheck 0.6.1.2 and later writes when the crate is made with `tasks = TRUE` (`scripts/make_preprint_crates.R` asks for it): a set of files with one row per trial, with its participants, trials, the response time, accuracy and condition columns, the means over participants overall and per condition, and the split-half reliability. The Tasks tab shows the tasks that have a name of metacheck's list of tasks (the Cognitive Atlas with additions) together, one group per name with every study that has it. A task without such a name is shown as "No name" with its columns, and beside them what the study itself calls it (mostly from the names of its files), as a set of items without a name is shown on the Scales tab. A study's page lists its tasks under its scales, and the Studies tab can be filtered on studies with a task. From metacheck 0.6.1.4 on, a task whose files give no name can have one from the paper (`metacheck:nameInPaper`): the task of the paper that its files are named after, or else the one task the paper names most, which is then marked as such (confidence "low"). When that name is in the list of tasks the task is shown under it; the paper's own words for a task ("heart rate discrimination task") are shown as "Named in the paper". The study's page also lists every task its paper names (`metacheck:tasksNamedInPaper`), and the search of the Tasks tab finds a study's tasks by those names too.

### What the code does

`scripts/code_features.py` uses patterns to find out what the code does; it does not run the code. It finds the languages, the packages the code loads (R's `library()`, `require()`, `p_load()` and `pkg::`, and Python's `import`), the kinds of analysis it performs (based on the functions it calls), and the data files it reads and writes. This is a heuristic, so you should expect some errors. For example, a function call in a comment also counts, and a file name that is only created when the code runs is missed.

### The code search

`scripts/build_code_db.py` writes a full-text index of the code as an SQLite database (FTS5) in chunks of 10 MB. The page searches it with [sql.js-httpvfs](https://github.com/phiresky/sql.js-httpvfs) (Apache-2.0 license, in `site/vendor/`), which only fetches the parts of the database a search needs. You will notice that the chunks are called `code.<tag>.sqlite3.000.png` and so on, even though they are not images. The reason is that GitHub Pages compresses files it serves as `application/octet-stream` with gzip (in December 2026 it did so even for the demo of sql.js-httpvfs), and a browser cannot read a range of bytes from a gzipped file. Images are served as they are. The vendored `sqlite.worker.js` has two changes. It adds `urlSuffix` from `code.json` to the address of each chunk. And it reads a range of bytes that runs past the end of one chunk in two requests, one per chunk: the original asked the first chunk for the whole range, got fewer bytes back, and stopped with "doXHR failed (bug)!", so in December 2026 every code search and most scale searches failed. `<tag>` is the start of the database's SHA-1, so the chunks get new names whenever the database changes. A page opened before the site was rebuilt then finds its chunks gone and says the page must be reloaded, instead of reading pages of the new database mixed with those of the old. The code's text blocks are in a folder with the same tag (`data/code/blocks-<tag>/`).

The index itself holds no text. The texts are stored separately, compressed with zstd per study together with its other versions (`data/code/blocks-<tag>/<n>.zst`), and the page only fetches the blocks of the results it shows. A text that appears in several places, such as the same script in every version of a preprint, is indexed only once. This saves a lot of space. When I measured it on 16,569 distinct texts (197 MB of code), an index with the texts inside was 257 MB. Without the texts it is 49 MB, plus 30 MB for the texts compressed per study. Code repeats a lot within a study and its versions, which is why compressing per study works better than compressing each file separately (which gave 49 MB).

### The scale search

`scripts/build_scales_db.py` makes the scales into a database in the same way as the code: an SQLite database in chunks of 10 MB (`data/scales/scales.<tag>.sqlite3.000.png`, ...), which the Scales tab searches with sql.js-httpvfs and the same rules as the code (a word is found whole, `panas*` is a prefix, `"strongly agree"` a phrase). Its tables are `studies`, `scales` (one row per scale in a data file: name, code, where the name came from, items, labels, labelled answers, answer range, reliability, reversed items, scoring, the selection rule's probability), `items` (with their wording and whether they are reversed) and `answer_options`; `scale_text` is the full-text index of the names, items and answers. The full OpenScales records are kept apart, as `data/osd/<id>/<code>.osd`, and fetched only when one is opened, as the code's texts are kept in blocks. The scales are not offered for download in one file.

The Registrations tab searches the records of the study registries in the [registry snapshots](https://github.com/scienceverse/snapshots) (ClinicalTrials.gov, the registries of the WHO's network, the OSF). Their database is not built here: at about 2 GB it is too large for GitHub Pages, so the EOSC computer that updates the snapshots builds it after each registry update (`registries/search_db.R` in that repository) and puts it in the EOSC container `metacheck`, folder `search/`, in chunks of 10 MB as the code's; the tab reads `registrations.json` there. Its tables are `r` (the records' common columns), `x` (their interventions and outcomes, read when a record's details are opened), `f` (registry, year, kind of study, registered before the start, sample size) and `t`, the full-text index of the number, title, conditions, interventions, outcomes and sponsor, which also holds the filters' values as words (`reg4`, `y2021`, `k1`, `p1`), so that a filter is searched with the words. A record's rowid is its place in the order of registration, so the newest are listed first without sorting.

### The references

The RO-Crate of a preprint contains the works its paper cites (`citation`), as metacheck matched the reference list with Crossref. A matched reference is described as Crossref describes it, and a reference without a match as metacheck read it from the paper. Each reference is also stored as the paper prints it (`metacheck:referenceText`). Matches can be wrong, which is why a study's page shows the printed reference next to each match. A work with a DOI has the same id in every RO-Crate, so the site can count how many studies cite it. Works without a DOI are counted by their title and year. Titles are shown with the formatting Crossref gives them (italics, bold, sub- and superscripts, small capitals).

The filter for R packages that the references do not name looks at the R packages a study's code loads (except R's base packages), and checks whether the name of the package appears as a word in the title, the printed text, or the address of any reference. A package of the tidyverse (ggplot2, dplyr, and so on) counts as cited when the tidyverse is cited, as `citation("tidyverse")` asks you to do. Some package names are also ordinary words (car, here, scales), and these can count as cited when a title happens to use the word, so a few uncited packages are missed.

### The repositories

We know where the files of a study come from by the names of their top folders, which metacheck names after the address it downloaded from (`github.com_owner_repo`, `osf.io_abcde`, `doi.org_10.5281_zenodo.123`), and by the addresses of the files themselves when the RO-Crate has them. For a DOI, the prefix tells us the repository (10.17605 is OSF, 10.5281 Zenodo, 10.6084 figshare, 10.5061 Dryad, 10.17632 Mendeley Data, and 10.7910 and 10.5683 Dataverse). Anything else is shown as "another repository". The lists are `REPO_HOSTS` and `REPO_DOIS` in `build_index.py`, and the order in the filter is `REPOS` in `site/app.js`.

### The database for the search API

With `--api-db <file>`, `build_index.py` also writes everything the site shows into one SQLite file (`scripts/build_api_db.py`), in the same pass over the RO-Crates and from the same records, so that it shows what the site shows and leaves out what the site leaves out (the authors' email addresses). The site's own files are cut into forms a browser can read; this file holds the same in plain tables, with a full-text index on each table that people search:

| Table | One row per |
|---|---|
| `studies` | study (RO-Crate): title, source, authors, DOI, licence, its address on the site, counts, and what its code does |
| `authors` | author of a study, in order: name, ORCID, affiliation |
| `files` | file a study shares or its repository lists: path, format, kind, size, where it can be got, rows and variables |
| `variables` | variable of a data file: name, label, question, level, role, concept, statistics, value codes, its file and its scale |
| `scales`, `scale_items` | scale metacheck found in a data file, and its items with their wording |
| `tasks`, `task_conditions` | experimental task metacheck found in the trial-level data files, and its conditions with their means |
| `code_files`, `code_texts` | code file (path, language, size, SHA-256), and the text of each distinct file |
| `works`, `study_references` | work the studies cite (once, with the number of studies that cite it), and the works each study's paper cites, in order |
| `meta` | when it was built, the number of rows of each table, the schema version |

The full-text indexes are `studies_fts`, `variables_fts`, `scales_fts`, `tasks_fts`, `works_fts` and `code_texts_fts` (FTS5, with the code search's rule that words are letters, digits and `_`). Each holds the rows of the table it is named after, so `SELECT * FROM variables WHERE variable_id IN (SELECT rowid FROM variables_fts WHERE variables_fts MATCH 'anxiety')` finds variables, and Datasette searches a table with `?_search=`. The nightly build puts the file, compressed, on the release [api-database](https://github.com/scienceverse/scienceverse-database/releases/tag/api-database) (`scienceverse.sqlite.gz`, with its checksum in `scienceverse.sqlite.gz.sha256`, uploaded last), replacing the one of the night before. A fault in making it is listed with the files left out, and never stops the site's build.

The search API serves this file: Datasette at <https://metacheckserve.metacheck.src.surf-hosted.nl/scienceverse-api/> on metacheck's SURF server, which takes each new file from the release within two hours (set up by [scienceverse/surf-research-cloud](https://github.com/scienceverse/surf-research-cloud), `tasks/scienceverse_api.yml`). Every table gives JSON with `.json`, searches with `?_search=` and filters by its columns; five searches (`search_studies`, `search_variables`, `search_scales`, `search_code`, `search_references`, `?q=`) give each result's study; read-only SQL goes to `/scienceverse/-/query.json?sql=` (stopped after 5 seconds, at most 1000 rows). AI assistants connect to `/scienceverse-api/-/mcp` (MCP). In R, metacheck's `scienceverse_search()`, `scienceverse_table()` and `scienceverse_sql()` use it. The searches and the server's checks expect `schema_version` 1 in `meta`: a change to the tables that breaks them needs a new number here (`SCHEMA_VERSION` in `build_api_db.py`) and on the server (`scienceverse_api_schema`), or the server keeps the last file of the old version.

## The website

`site/` is a static website without a build step. `index.html` is the page, `app.js` does everything (the searches, the filters, the page of a study, and the routing by `#/s/<id>` and `#/cites/<DOI or title>`), and `style.css` gives it the look of the Metacheck report sites. The font is Cabin (SIL Open Font License), served from `fonts/`, and `vendor/` holds sql.js-httpvfs and fzstd.

When the site opens, it only loads `meta.json` and `crates.json`. Everything else is loaded when it is needed: the variables when you open the Variables tab, the code index at the first code search, the cited works when you open the References tab, and the details of a study when you open its page.

GitHub Pages allows 1 GB per site. The build of 8 December 2026 held 2,300 studies (873 from ResearchBox, 864 from PsyArXiv and 563 from medRxiv), with 525,661 files, 1.33 million variables, 57,565 code files, and 80,313 references to 65,409 distinct works.

## The nightly build on GitHub

The workflow `.github/workflows/site.yml` runs on GitHub Actions every night at 03:41 UTC, after every push to `main`, and whenever you start it by hand (in the Actions tab, "Build and publish the site", "Run workflow", or with `gh workflow run site.yml -R scienceverse/scienceverse-database`). It first restores the RO-Crates it downloaded before from the Actions cache (`.crate_cache`, by their pCloud hash). It then lists every `ro-crate-metadata.json`, `code.jsonl.gz` and scale file (`openscales/*/*.osd`) under `/metacheck_downloads` and `/rocrates` through pCloud's API (`listfolder`), and only downloads the files that are new or changed (`getfilelink`; the scale files, small and many, 8 at a time). It copies `site/` to `_site/`, builds the index into `_site/data` with `build_index.py`, and publishes `_site` on GitHub Pages. The publishing step of GitHub fails every now and then for reasons on GitHub's side, so it is tried up to three times.

A build takes between 5 and 15 minutes. Builds wait for each other (`concurrency: pages`), and when several are waiting, only the most recent one runs, which is fine, because it contains all earlier changes. If an RO-Crate cannot be read, the build continues without it, and the log of the step "Build the index" names it ("not read" or "skipped").

A second workflow, `.github/workflows/downloads.yml`, checks the files the site does not read. pCloud can serve a damaged copy of a file while the checksum it records for that file is right, and only a download finds this. Every night at 01:17 UTC, and whenever you start it by hand ("Check the downloads on pCloud", "Run workflow", where you can also set the time it may take), `scripts/check_downloads.py` downloads each `files.zip` and `parts.rds` under `/metacheck_downloads` and tests that it opens: every file in a zip archive is compared with the checksum the archive stores for it, and a `parts.rds` must decompress whole into R's saved data. A record of the results, kept in the Actions cache (`.download_checks`) by each file's pCloud hash, means that a file is tested once until it changes. Each run tests again the files that were damaged, then the files that are new or changed, and then, for an hour, the files that were never tested, newest first; the more than 100 GB already on pCloud are therefore tested over several nights. A damaged file is shown as a warning and in the run's summary, and marks the run as failed, so that GitHub sends an email. Write such a file to pCloud again from a whole copy. The workflow also runs, for 3 minutes, on a pull request that changes the script or the workflow. It is a workflow of its own so that its hour of downloads never holds up the publishing of the site.

The workflow needs the repository secrets `PCLOUD_TOKEN` and `PCLOUD_HOST`, and GitHub Pages needs to be set to "GitHub Actions" (Settings, Pages, Source).

## Keys and access

| What | Needed for | Where it is kept |
|---|---|---|
| The pCloud access key `PCLOUD_TOKEN`, and its region `PCLOUD_HOST` (`eapi.pcloud.com` for Europe, `api.pcloud.com` for the US) | the nightly build reads the RO-Crates, and the report sites store their downloads | as repository secrets of scienceverse-database, psyarxiv_metacheck and medrxiv_metacheck |
| pCloud's drive (pCloud Drive, mounted at `P:`), logged in to the account that owns `Applications/metacheck` | writing the RO-Crates and the copies of the code, and building the index locally | on your computer |
| GitHub, with write access to scienceverse/scienceverse-database | pushing, starting the workflow, and setting secrets (with `gh` logged in) | your GitHub account |
| A ResearchBox API key, `RESEARCHBOX_API_KEY` | only researchbox_archive, to download boxes, within the limits ResearchBox publishes | an environment variable on your computer, never in a file or a repository |

The pCloud key is an OAuth access token of a pCloud app. You make it once with `scripts/pcloud_login.py` in [medrxiv_metacheck](https://github.com/Lakens/medrxiv_metacheck). First, register an app at <https://docs.pcloud.com/my_apps/> (the name does not matter); its page shows a Client ID and a Client secret. Then run `python scripts/pcloud_login.py` in that repository. It asks for both, and opens pCloud's page where you log in and approve the app. Finally, it asks for the code pCloud shows you, and saves the key and the region as the secrets `PCLOUD_TOKEN` and `PCLOUD_HOST` of the two report repositories, without ever printing the key.

The root of the key is the folder `Applications/metacheck`, so the key cannot see anything else in the pCloud account. It remains valid until you remove the app's access in pCloud (Settings, Apps). This repository needs the same two secrets:

```sh
gh secret set PCLOUD_TOKEN -R scienceverse/scienceverse-database
gh secret set PCLOUD_HOST -R scienceverse/scienceverse-database
```

`gh secret set` asks you for the value, so it does not end up in your shell history. Never commit a key, or paste it in an issue. If you want to build locally from pCloud's API instead of the drive, set the two keys as environment variables for that run only.

## R functions for the server and the database

`R/scienceverse_tools.R` is one file of plain R functions (not a package) for what we do by hand: send papers to metacheck's SURF server, work slowly through a whole corpus, run the checks that ask a language model again on the SURF GPU, and search this database. Load it with `source("R/scienceverse_tools.R")` from a clone, or from its raw address on GitHub. The top of the file lists every function. In short:

```r
source("R/scienceverse_tools.R")
res <- sv_check(metacheck::demopaper(), modules = "stat_check")   # one paper, wait for the result

# a corpus of scienceverse/papers, a few papers at a time and only when the
# server has room; start it again and it continues where it stopped
sv_queue_corpus("collabra", run_code = TRUE)
sv_queue_status("corpus_runs/collabra"); sv_results("corpus_runs/collabra")

# power and ethics_check again, on this computer, with the GPU's model
sv_gpu(); gpu_start(); gpu_connect()
sv_llm_pass(metacheck::papers_load("collabra", cache = TRUE), "corpus_runs/collabra")
gpu_stop()

sv_studies_using("lme4"); sv_studies_measuring("anxiety"); sv_studies_citing("10.1177/2515245918770963")
```

A queue sends a paper as metacheck read it (as bibr JSON), so the server does not convert it again. By default it leaves out the checks that ask a language model, because the server uses a small model for them. The server and the search API need no key; your own keys are only sent when you ask (`use_my_keys = TRUE`).

## Running it on your own computer

You need Python 3.9 or newer, and `pip install zstandard`. All other Python modules come with Python. If you also want to write RO-Crates, you need R with metacheck.

To build the index from pCloud's drive and look at the site:

```sh
python scripts/build_index.py --out site/data --local "P:/Applications/metacheck"
python scripts/serve.py 8000      # then open http://localhost:8000
```

To build it from pCloud's API, as the server does:

```sh
# with PCLOUD_TOKEN and PCLOUD_HOST set in the environment
python scripts/build_index.py --out site/data --cache .crate_cache
```

Use `serve.py`, and not Python's own `http.server`, to serve the site. The code search needs a server that answers HTTP range requests, as GitHub Pages does, and `http.server` does not. Reading every RO-Crate through pCloud's drive can take a long time. For a quick test, copy a few study folders (`ro-crate-metadata.json` and `code.jsonl.gz`) into a folder with the same layout (`<folder>/metacheck_downloads/psyarxiv/<id>/` and `<folder>/rocrates/researchbox/<id>/`), and pass that folder to `--local`. None of this is committed: `site/data/`, `_site/`, `.crate_cache/` and `work/` are in `.gitignore`.

## The scripts

| Script | What it does | Where it runs |
|---|---|---|
| `scripts/preprint_papers.py` | collects the details and references of each preprint of a report site | locally |
| `scripts/make_preprint_crates.R` | writes an RO-Crate per preprint, next to its `files.zip` | locally (R, metacheck, pCloud's drive) |
| `scripts/extract_code.py` | writes `code.jsonl.gz`, the code of each study | locally (pCloud's drive) |
| `scripts/build_index.py` | builds the index (`data/`) from pCloud's API or drive | on GitHub, or locally |
| `scripts/code_features.py` | finds what the code of a study does (used by `build_index.py`) | with `build_index.py` |
| `scripts/build_code_db.py` | builds the full-text index of the code (used by `build_index.py`) | with `build_index.py` |
| `scripts/build_api_db.py` | writes the search API's database, one SQLite file (used by `build_index.py --api-db`) | with `build_index.py` |
| `scripts/check_downloads.py` | tests that each `files.zip` and `parts.rds` on pCloud opens | on GitHub, or locally (pCloud's drive) |
| `scripts/serve.py` | a local web server that answers range requests | locally |
| `code/09_remake_crates.R` in researchbox_archive | writes an RO-Crate per ResearchBox box | locally (R, metacheck, pCloud's drive) |
| `scripts/pcloud_login.py` in medrxiv_metacheck | makes the pCloud key and stores it as GitHub secrets | once, locally |

## What we show, and what we do not show

The site shows the names, ORCIDs and affiliations of the authors an RO-Crate names, but not their email addresses or other contact details. Everything that comes from the shared files (file names, variable names, labels, value codes, example values) is shown exactly as it is in the RO-Crate. These data are public, as their authors shared them, and we never change them. References are shown as Crossref or the paper gives them.

All descriptions are made automatically, and they will miss things and get things wrong. The site says so, and asks people to report errors as [issues](https://github.com/scienceverse/scienceverse-database/issues).

## Known problems

The numbers on the site change when RO-Crates are written again with a newer version of metacheck. For example, metacheck 0.5.2.25 stopped describing the columns of tables it thinks have no column names (a table of results in a spreadsheet with a title above it, say), because their names were made up (`...2`, `V7`). That is an improvement, but it also dropped the variables of PsychoPy files, which do have column names, because metacheck misread their header ([metacheck#805](https://github.com/scienceverse/metacheck/issues/805)). Between the builds of 8 December 2026 the number of variables fell from 1,357,203 to 1,333,036, almost entirely because of the PsychoPy files of one preprint (2p6yf_v1). If the total number of variables changes a lot, compare `data/crates.json` of two builds (each build's Pages artifact can be downloaded with `gh run download`) to see which studies changed.

The copy of a file on pCloud's server can differ from the copy on the drive. On 8 December 2026, the server's copy of `psyarxiv/57wtk_v2` had a wrong byte ("not read ... can't decode byte 0x85"), while the copy on the drive was fine. Writing the drive's copy again did not solve this the same day. If it keeps happening, delete the file on pCloud and copy the drive's version back.

GitHub Pages compresses files. If the code search stops working, check how Pages serves the chunks: `curl -sI -H "Accept-Encoding: gzip" <site>/data/code/code.<tag>.sqlite3.000.png` (the name is in `data/code/code.json`) should not show `content-encoding: gzip`.

Browser extensions can break the code search in tests. In a headless browser on a computer with extensions, the range requests of the code search sometimes fail. Test with `--disable-extensions`. The page itself tries a query again, up to twice, after a network error.
