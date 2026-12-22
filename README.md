# Scienceverse Database

The Scienceverse Database is a website, <https://www.scienceverse.org/scienceverse-database/>, on which anyone can search the files, variables, scales, code and references of the research data that scientists have shared with their studies, and the records of the large study registries. Every study in it is described by an RO-Crate that the R package metacheck wrote from the shared files themselves. This repository holds the programs that turn those RO-Crates into the website every night, the website itself, and a few programs that make or complete the RO-Crates.

## How all the parts hang together

The Scienceverse projects consist of several repositories, computers and storage places. The map below is the same in the README of each of the five main repositories (eosc-server, snapshots, snapshots-private, scienceverse-database and surf-research-cloud). The box with the thick orange border is the part that this repository holds.

```mermaid
flowchart LR
  REG[Study registries<br/>ClinicalTrials.gov, WHO ICTRP, OSF, PROSPERO]
  DBS[Other databases<br/>FLoRA, Retraction Watch, Wikidata]
  PRE[Preprint servers<br/>PsyArXiv, medRxiv and 5 more]
  JRN[Journal corpora<br/>scienceverse/papers]
  REPO[Data repositories<br/>OSF, GitHub, Zenodo ...]
  EOSC[EOSC computer eosc-small<br/>eosc-server]
  SNAP[snapshots<br/>GitHub + EOSC storage]
  PRIV[snapshots-private]
  MC[metacheck R package]
  SURF[SURF server metacheckserve<br/>surf-research-cloud]
  SITES[7 preprint report sites<br/>GitHub, every hour]
  CORPUS[Corpus runs<br/>server_corpus.R]
  PC[pCloud<br/>metacheck_downloads]
  SVDB[scienceverse-database<br/>nightly build + website]
  REG & DBS --> EOSC
  EOSC -->|public files| SNAP
  EOSC -->|contact details| PRIV
  SNAP --> MC --> SURF
  SNAP -->|registrations search| SVDB
  PRE --> SITES --> SURF
  JRN --> CORPUS --> SURF
  SURF -->|downloads| REPO
  SURF & SITES -->|crates, files, reports| PC
  PC --> SVDB
  SVDB -->|search API copy| SURF
  classDef here fill:#ffd54f,stroke:#e65100,stroke-width:3px
  class SVDB here
```

### The parts

- **Study registries**: public registers in which researchers record a study before or while they run it: ClinicalTrials.gov, the registries of the World Health Organization's International Clinical Trials Registry Platform (WHO ICTRP), the registrations on the OSF, the preregistrations on AsPredicted, and PROSPERO (for systematic reviews).
- **Other databases**: public lists that the checks consult: FLoRA (replications of published findings), Retraction Watch (retracted papers) and Wikidata (the names of journals).
- **Preprint servers**: PsyArXiv, medRxiv, SocArXiv, EdArXiv, MetaArXiv, EcoEvoRxiv and SportRxiv, where researchers publish papers before peer review.
- **Journal corpora**: collections of published journal articles in the repository scienceverse/papers, which metacheck reads with its function `papers_load()`.
- **Data repositories**: the places where authors share their data and code, such as the OSF, GitHub and Zenodo.
- **EOSC computer `eosc-small`**: a virtual computer of the EOSC EU Node (the European Open Science Cloud), reachable only over Tailscale (a private network between our own computers). It runs the scheduled updates of the snapshots (the other databases every day at 05:00 UTC; the WHO ICTRP on Monday at 03:00 UTC, the OSF on Thursday at 03:00 UTC and ClinicalTrials.gov on Saturday at 03:00 UTC, each once a week; the update script is `registries/eosc/update.sh` in the snapshots repository), and the Uptime Kuma dashboard, a web page that checks every few minutes whether each service answers. The private repository scienceverse/eosc-server holds its set-up and the dashboard's files.
- **snapshots** (scienceverse/snapshots, public): copies of the study registries and the other databases in the Parquet format (a compact file format for tables), split into small files by the first characters of each record's number. The data are on the repository's `data` branch and in the EOSC storage container `metacheck` (<https://s3.eu-1.iaas.open-science-cloud.ec.europa.eu/metacheck/>). The container also holds a search database of all registrations (folder `search/`, made by `registries/search_db.R`), which the Registrations tab of this website reads.
- **snapshots-private** (scienceverse/snapshots-private, private): the personal contact details left out of the public snapshots; a second copy is kept in a non-public folder of the EOSC storage.
- **metacheck** (the R package at <https://github.com/scienceverse/metacheck>, branch `dev`): the checks themselves. Its function `repo_file_metadata()` writes the RO-Crates, and it reads the snapshots instead of asking the registries.
- **SURF server `metacheckserve`** (set up by scienceverse/surf-research-cloud): a computer of SURF, the Dutch academic computing cooperative, that runs the metacheck app, a web interface through which programs send papers (`POST /api/jobs`), a closed-off area (a sandbox) in which the authors' code can run, GROBID (a program that reads the text of PDFs), a local language model, and a copy of this database's search API (Datasette at `/scienceverse-api/`, which checks this repository's release `api-database` every two hours and takes each night's new file).
- **7 preprint report sites** (Lakens/psyarxiv_metacheck, medrxiv_metacheck, socarxiv_metacheck, edarxiv_metacheck, metaarxiv_metacheck, ecoevorxiv_metacheck and sportrxiv_metacheck): every hour a GitHub Actions run sends one new preprint to the SURF server, publishes its report, and stores the preprint's files and RO-Crate on pCloud itself.
- **Corpus runs**: `scripts/server_corpus.R` in this repository sends every paper of a scienceverse/papers corpus to the SURF server with `database=true`; the server then stores `ro-crate-metadata.json`, `parts.rds`, `openscales/`, `files.zip`, `code.jsonl.gz`, `results.json.gz` and `report.html` in `metacheck_downloads/<site>/<id>/` on pCloud. It is currently running for the Journal of Cognition (site `joc`, 447 papers), with the outcome of each paper saved in a state folder.
- **pCloud** (the folder `Applications/metacheck/` of a pCloud storage account): `metacheck_downloads/<site>/<id>/` holds what the report sites, the corpus runs and the server's jobs store, and also the `glasgow_spn` and `psychsci` studies, which were made by runs on a local computer; `rocrates/` holds the RO-Crates of the ResearchBox boxes.
- **scienceverse-database** (this repository): a GitHub Actions run every night at 03:41 UTC, after every change to the branch `main`, and whenever someone starts it by hand, builds the search index from pCloud and publishes the website.

### Where this repository sits

This repository is at the end of the chain. It does not download any study files from the data repositories and it does not run metacheck's checks. Those are done by the SURF server, for the report sites and the corpus runs, and by people on their own computers. What it does is read what those programs left on pCloud, every night, and turn it into a website that people can search and into one database file for the search API. It writes back to pCloud in one case only: the file `code.jsonl.gz` (the searchable copy of a study's code) for each study that does not yet have an up-to-date one. It also reads one thing from the snapshots: the Registrations tab searches the registration database that the EOSC computer builds and stores in the EOSC container. The code search and the variables go the other way: the build puts them on the release `code-index`, the EOSC computer copies them into the EOSC container, and the Code and Variables tabs read them from there. And it gives one thing back to the SURF server: the database file on the release `api-database`, which the server's copy of the search API downloads. Finally, `scripts/server_corpus.R` in this repository is the program that sends whole journal corpora to the SURF server, and `scripts/extract_code.py` is downloaded by the SURF server, from the branch `main`, to write `code.jsonl.gz` for its own jobs.

## Contents

1. [Words used in this README](#words-used-in-this-readme)
2. [What is in this repository](#what-is-in-this-repository)
3. [The website](#the-website)
4. [Where the studies come from](#where-the-studies-come-from)
5. [Where the files are on pCloud](#where-the-files-are-on-pcloud)
6. [The nightly build](#the-nightly-build)
7. [The nightly check of the downloads](#the-nightly-check-of-the-downloads)
8. [The files of the index](#the-files-of-the-index)
9. [How the index is made](#how-the-index-is-made)
10. [The database for the search API](#the-database-for-the-search-api)
11. [The scripts, one by one](#the-scripts-one-by-one)
12. [Making and completing the RO-Crates](#making-and-completing-the-ro-crates)
13. [Keys and access](#keys-and-access)
14. [Running it on your own computer](#running-it-on-your-own-computer)
15. [Repairing common failures](#repairing-common-failures)
16. [What the site shows, and what it does not show](#what-the-site-shows-and-what-it-does-not-show)
17. [Known problems](#known-problems)

## Words used in this README

| Word | What it means here |
|---|---|
| RO-Crate | A standard way to describe a set of research files in one file, `ro-crate-metadata.json`, written in JSON (a plain-text format for structured data). metacheck's RO-Crate lists every file a study shared, every variable of every data table (name, label, statistics, value codes), the scales it found, the experimental tasks, the paper and the works the paper cites. The word "crate" in this README means such a file. |
| study | One RO-Crate: the shared files of one preprint version, one journal article, or one ResearchBox box. |
| source, key | The folder a crate is in is its *key* (such as `235xv_v1`), and the folder above it is its *source* (such as `psyarxiv`). Together they give the study's id on the site, `<source>-<key>` (such as `psyarxiv-235xv_v1`). |
| pCloud | A commercial storage service on the internet. Everything this database reads is in the pCloud folder `Applications/metacheck`. The program "pCloud Drive" shows the account as a drive on a computer (`P:` on Daniel Lakens's computer). |
| GitHub Actions | GitHub's service that runs programs on GitHub's computers when something happens in a repository (a change, a set time, a person pressing a button). A *workflow* is a file in `.github/workflows/` that says what to run and when; one execution of it is a *run*. |
| GitHub Pages | GitHub's service that publishes the files of a repository, or the files a workflow produces, as a website. It holds at most 1 GB per site. |
| repository secret | A value (here a key for pCloud) that is stored with a GitHub repository, that workflows can use, and that nobody can read back. |
| Actions cache | Files that a workflow stores at GitHub at the end of a run and gets back at the start of a later run, so that it need not make or download them again. |
| release | A named set of files that GitHub keeps with a repository for download. This repository has one release, `api-database`. |
| SQLite | A database that is one ordinary file. Any program can query it with SQL, the common language for questions to a database. |
| full-text index | A list of every word in a set of texts with the places where it occurs, so that a search for a word finds those texts at once, without reading them all. SQLite's version is called FTS5. |
| HTTP range request | A request from a browser for only part of a file (for example, bytes 4,096 to 8,191), instead of the whole file. The website uses these to read only the parts of a large database that a search needs. |
| sql.js-httpvfs | A program in JavaScript that runs SQLite inside the browser and reads the database file through range requests (<https://github.com/phiresky/sql.js-httpvfs>, Apache-2.0 licence). |
| zstd | A method to compress files (Zstandard). The `.zst` files of the index are JSON compressed with zstd. |
| Parquet | A compact file format for large tables, used by the snapshots. |
| OpenScales, `.osd` | A format for describing a questionnaire scale (its items, answers and scoring) in one JSON file (<https://github.com/stmueller/OpenScales>, OSD 1.1.0). metacheck writes one `.osd` file for each scale it finds. |
| parts | What an RO-Crate is written from: what each of metacheck's checks found, the list of files with their checksums, and what was given (the paper, the list of files, the licences). metacheck keeps them in `parts.rds` (an R data file) beside the crate, so that the crate can be written again without the files. |

## What is in this repository

```
.github/workflows/site.yml       the nightly build and publication of the website
.github/workflows/downloads.yml  the nightly test that the files.zip and parts.rds on pCloud can be opened
scripts/build_index.py           reads every crate and writes the website's data files
scripts/code_features.py         finds what a study's code does (used by build_index.py)
scripts/build_code_db.py         the full-text index of the code (used by build_index.py)
scripts/build_scales_db.py       the database of the scales (used by build_index.py)
scripts/build_tasks_db.py        the database of the experimental tasks (used by build_index.py)
scripts/build_api_db.py          the one-file database for the search API (used by build_index.py)
scripts/pcloud_code.py           writes the missing code.jsonl.gz files on pCloud (first step of the nightly build)
scripts/extract_code.py          writes code.jsonl.gz from a study's zip (on a local computer, by pcloud_code.py, and on the SURF server)
scripts/server_corpus.R          sends a whole journal corpus to the SURF server, which stores the results on pCloud
scripts/make_preprint_crates.R   writes or rewrites the crates of a report site's preprints, on a local computer
scripts/preprint_papers.py       collects the paper details that make_preprint_crates.R needs
scripts/repo_licences.R          looks up the licence of each repository, for make_preprint_crates.R
scripts/check_downloads.py       tests that each files.zip and parts.rds can be opened (used by downloads.yml)
scripts/clean_files_zip.R        once: trims the files.zip stored before 22 December 2026 to what the checks need (metacheck issue 911)
scripts/serve.py                 a small local web server that answers range requests, to look at the site
R/scienceverse_tools.R           R functions to send papers to the SURF server and to search the database
site/index.html                  the web page
site/app.js                      everything the page does: searches, filters, the page of a study
site/style.css                   the look of the page
site/fonts/                      the Cabin font (Cabin.ttf, Cabin-Italic.ttf) and its licence (OFL-Cabin.txt)
site/images/logo.png             the Metacheck logo, also the icon in the browser's tab
site/vendor/sql.js-httpvfs/      SQLite for the browser (index.js, sqlite.worker.js, sql-wasm.wasm, LICENSE)
site/vendor/fzstd/               a zstd decompressor in JavaScript (index.js, LICENSE; MIT licence)
.gitignore                       the folders the scripts make, which are never stored in the repository
README.md                        this file
```

Nothing the build makes is stored in the repository: `site/data/`, `_site/`, `.crate_cache/`, `api/`, `work/` and `__pycache__/` are listed in `.gitignore`. Each night's website is made anew from what pCloud holds at that moment.

## The website

The address is <https://www.scienceverse.org/scienceverse-database/>. GitHub Pages serves it; it is under `www.scienceverse.org` because the organisation's own Pages site (scienceverse/scienceverse.github.io) uses that domain. `site/` is a static website: plain files that the browser runs, with no program on a server and no step that has to translate the files first. `index.html` is the page, `app.js` does everything, and `style.css` gives it the look of the Metacheck report sites (the logo's green, `#2F6F1C`, on a light grey page). The font is Cabin (SIL Open Font License), served from `fonts/` so that a visitor's browser contacts no other site for it.

At the top, the page shows the number of studies and variables (from `meta.json`), and at the bottom the time the index was built.

### The seven tabs

| Tab | What it searches | Where its data come from |
|---|---|---|
| **Studies** | Titles, authors, keywords, keys and sources of all studies, with a column of filters ("facets") on the left. | `data/crates.json`, loaded when the page opens. |
| **Variables** | The names, labels, question texts, concepts and value codes of every variable of every data table. A search for "strongly agree" finds every item with that answer option. | `vars.json` (about 183 MB, 11 MB compressed) from the EOSC container, loaded when the tab is first opened, then `vars_stats.json` (142 MB, 19 MB compressed) for the statistics; the addresses are in `https://s3.eu-1.iaas.open-science-cloud.ec.europa.eu/metacheck/site-vars/vars.json` (`VARS_JSON` in `app.js`). See [Where the website reads the variables](#where-the-website-reads-the-variables). |
| **Scales** | Every scale metacheck found in the data files: names, items, item wording, answers, file names. | The scale database in `data/scales/`, read in pieces with sql.js-httpvfs. |
| **Tasks** | Every experimental task metacheck found in the trial-level data files: task names, software, the response time, accuracy and condition columns, the conditions. | The task database in `data/tasks/`, read in pieces with sql.js-httpvfs. |
| **Code** | The full text of all shared code files. | The code index in the EOSC container, `https://s3.eu-1.iaas.open-science-cloud.ec.europa.eu/metacheck/site-code/` (the address of its description is `CODE_JSON` in `app.js`), read in pieces with sql.js-httpvfs; the texts from `site-code/blocks-<tag>/`. See [The code search](#the-code-search). |
| **References** | The works that the studies' papers cite: title, authors, journal, year, DOI. | `data/refs.json.zst`, loaded when the tab is first opened. |
| **(Pre)Registrations** | The records of the study registries: the preregistrations (the OSF registrations and AsPredicted) and the other registrations (ClinicalTrials.gov, the registries of the WHO network). | The registration database of the snapshots, in the EOSC container, read in pieces with sql.js-httpvfs. It is not built here. |

Above the tabs is a menu to choose the source of the studies (hidden on the Code and (Pre)Registrations tabs). Its options are the sources in `meta.json`, each with its number of studies. A green **Clear selection** button empties the search, the source and the filters of every tab, and keeps the tab that is open; it exists because people forgot that a filter was still on.

#### Studies

The search box matches all its words (in any order, as parts of words) against the title, the authors, the keywords, the key and the source. The filters on the left are:

| Filter | What it tests (field of `crates.json`) |
|---|---|
| Repository | where the files were downloaded from: GitHub, OSF, Zenodo, ResearchBox, figshare, GitLab, Dataverse, Dryad, Mendeley Data, PsychArchives, or another repository (`rp`) |
| Shares | at least one file of a kind: data, code, documentation, materials, output (`kd`) |
| Documentation | a README, a file named as a codebook (codebook, data dictionary, variable list or description, metadata), labelled variables (`rm`, `cb`, `cov`) |
| Analysis software | R, Python, SPSS, Stata, SAS, MATLAB, JASP, jamovi, Mplus, Stan, Julia, told by file extensions (`x`) |
| Experiment software | Qualtrics (`.qsf`), PsychoPy (`.psyexp`), Inquisit, E-Prime, OpenSesame, by extension (`x`) |
| Data formats | CSV or TSV, Excel or ODS, SPSS, Stata, R data, JSON, SAS data, by extension (`x`) |
| Largest data table | fewer than 50 rows, 50 to 199, 200 to 999, 1,000 to 9,999, 10,000 or more (`N`) |
| Variables a codebook labels | none, fewer than half, half or more, 80% or more (`cov`) |
| Methods in the code | regression, correlation, t-tests, ANOVA, mixed models, chi-square tests, reliability, mediation and moderation, SEM and factor analysis, non-parametric tests, meta-analysis, Bayesian models, power analysis, equivalence tests, machine learning (`mt`) |
| Code | code we could read; reads a data file the study does not share; loads an R package its references do not name (`lg`, `rx`, `pu`) |
| Scales | a scale in the data; a named instrument; rating columns in no scale (`sc`, `scn`, `fr`) |
| References | a reference list (`nr`) |
| Licence | known, unknown (`lic`) |
| A package the code loads | a text field with suggestions (the packages loaded by at least two studies); matches the exact package name (`pk`) |
| Any other file format | a menu of every extension shared by at least three studies (`x`) |

Within one filter, a study matches when any of the chosen options holds; across filters, all must hold. The number beside each option is the number of studies it would give with the other filters as they are.

#### Variables

The search matches all its words against the variable's name, label, question, concept and value codes. The filters are: level of measurement, type (numeric, text, date and time), role (measure, identifier, condition, timestamp, design), concept, unit, shape of the values, has value codes, has a label, N at least a number, and the mean between two numbers. Each result links to the variable on its study's page (`#/s/<id>/<variable name>`).

#### Scales

The search uses the rules of the full-text index: a word is found whole (`panas`), a word followed by `*` is a prefix (`panas*`), and words in quotation marks are a phrase (`"strongly agree"`). Letters and digits make up a word, so an underscore separates two words: `panas` finds the item `panas_1`, and `panas_1` finds it as the two words next to each other. A menu chooses named instruments, scales named after a topic, or sets of items without a name. Results are grouped: all versions and subscales of one instrument form one group (for example "Big Five Inventory", "Big Five Inventory-2" and "Big Five Inventory 10" are one), all scales named after one topic form one group, and a set without a name is a group of its own. Each group lists its studies and data files with the number of items, the item names, the answer range, Cronbach's alpha (α), how the items were scored, and a link to the scale's `.osd` file. The scales cannot be downloaded in one file.

#### Tasks

A task is an entry of type `metacheck:Task` in a study's RO-Crate, which metacheck 0.6.1.2 and later writes when the crate is made with `tasks = TRUE`: a set of files with one row per trial (a Stroop task, a go/no-go task; the files that jsPsych, Inquisit, E-Prime, PsychoPy and Behaverse write), with its participants, trials, the response time, accuracy and condition columns, the means over participants overall and per condition, and the split-half reliability. The search follows the rules of the Scales tab (`stroop*` as a prefix, `"go nogo"` as a phrase). The tab shows the tasks that have a name of metacheck's list of tasks (the Cognitive Atlas with additions) together, one group per name with every study that has it. A task without such a name is shown as "No name" with its columns, and beside them what the study itself calls it (mostly from the names of its files), as a set of items without a name is shown on the Scales tab. From metacheck 0.6.1.4 on, a task whose files give no name can have one from the paper (`metacheck:nameInPaper`): the task of the paper that its files are named after, or else the one task the paper names most, which is then marked as such (confidence "low"). When that name is in the list of tasks, the task is shown under it; the paper's own words for a task ("heart rate discrimination task") are shown as "Named in the paper". The search also finds a study's tasks by every task its paper names (`metacheck:tasksNamedInPaper`). The Studies tab can be filtered on studies with a task.

#### Code

The search uses the same rules: a word whole (`lmer`), a prefix (`brm*`), or a phrase (`"read csv"`, which also finds `read.csv`, because the dot separates two words). Letters and digits make up a word, so `lmer` also finds `my_lmer`, and `my_lmer` finds it as the two words next to each other. `AND`, `OR` and `NOT` between two words work as in SQLite's FTS5; elsewhere they are searched as words. A menu limits the search to one language. Each result shows the study, the file's path, the lines around the first match with the matches marked, a button to show the whole file, and the other places where exactly the same file occurs.

#### References

The search matches all its words against the title, authors, journal, year and DOI of every cited work, the most cited first. Each work lists the studies that cite it. From a study's page, a link `#/cites/<DOI or title>` opens this tab with that work.

#### (Pre)Registrations

One search covers two groups of registries, and two buttons above the results give the number of matches in each and choose which group is listed (preregistrations first). The **preregistrations** are the OSF registrations and AsPredicted's: their answers are in the fields of metacheck's preregistration schema (research questions, design, variables, sample, analyses, exclusions), so the two can be searched together. The **registrations** are those of ClinicalTrials.gov and the registries of the WHO network. Choosing a registry, or a field that only preregistrations have, shows that registry's group.

The search uses the full-text rules. Menus choose the registry (grouped as preregistrations and registrations), the field to search (every field, titles, conditions, interventions, outcomes, sponsors, registration numbers, or for preregistrations the answers about research questions and hypotheses, design, variables, sample and data collection, analyses, exclusions, or the description and other comments), the kind of study (interventional, observational, other), whether the study was registered before or after its start, the years of registration, the sample size, and the order (newest first, oldest first, best match first). Each registration shows its number, registry, dates, whether it was registered before the start, kind, status, sample size, conditions, sponsor and countries; its interventions and outcomes are read only when the reader opens them. Each preregistration shows its number, registry, template, date, whether no data had been collected before it was registered (AsPredicted asks this; the OSF gives no such answer), status and sample size; its answers, under the schema's groups of questions, are read only when the reader opens them.

The database is about 4 GB, too large for GitHub Pages, so it is not built here. The EOSC computer that updates the snapshots builds it after each registry update (`registries/search_db.R` in scienceverse/snapshots) and stores it in the EOSC container, in the folder `search/`, in pieces of 10 MB. The tab reads its description from <https://s3.eu-1.iaas.open-science-cloud.ec.europa.eu/metacheck/search/registrations.json> (the address is `REGS` in `app.js`). Its tables are:

| Table | What it holds |
|---|---|
| `registries` | one row per registry: number (`reg`), short name, full name, number of records, date of its snapshot, group (`grp`: 1 preregistrations, 2 registrations) |
| `kinds` | the kinds of study and their labels |
| `r` | the records' common columns: number, registry, address, title, dates of registration and start, registered before the start, days between start and registration, sample size, kind, status, sponsor, conditions, countries |
| `x` | the long texts: interventions, primary and secondary outcomes |
| `f` | the values the filters use: registry, year, kind, registered before the start, sample size, group |
| `s` | the preregistrations only: the template's name, and the answers in the fields of metacheck's preregistration schema as one JSON object compressed with zlib, which the browser unpacks with `DecompressionStream("deflate")` |
| `t` | the full-text index of number, title, conditions, interventions, outcomes and sponsor, and of the preregistrations' answers in one column per group of questions (`questions`, `design`, `variables`, `sample`, `analyses`, `exclusions`, `other`), with a column `tags` that holds the filter values as words (`reg4`, `k1`, `p1`, `y2021`, `g1`), so that a filter is a search for those words |

A database built before the groups existed has no `grp`; the tab then lists all its records as registrations, without the two buttons.

A record's row number is its place in the order of registration, so the newest records come first without sorting.

### The page of a study

Every study has its own page, `#/s/<id>` (the part after `#` is read by `app.js`, not by the server). It shows the source and key, when and by which metacheck version the crate was written, the title, the authors (linked to their ORCID), the number of files, data tables and variables, the licence, the paper's DOI, a link to the study at its source (the report on the report site for a preprint, the box on researchbox.org for ResearchBox; other sources have no such link), and the keywords. Then come these sections:

- **Variables**: a table with a search field and filters by level and by scale. A click on a row opens the variable: its label, question, concept, unit, level and the reason for that level (in a sentence), the shape of the values, how it is stored, its role, the column its labels come from, the items it is the mean or sum of, its sheet and file, where its label came from, its quality, its scale, its statistics, how often each value occurs (for at most 20 distinct values), its value codes, missing-value codes and example values. A study with more than 2,000 variables gets them in parts of 2,000; a button loads the rest.
- **Scales**: each scale with the source of its name ("the paper", "metacheck's list of instruments", "its column names", "a language model", and so on) and how confident metacheck is, its file, the number of items (and the number in the published instrument), the item names and wording, the answers and their labels, α and ω (omega) with the number of complete answers, the reversed items, how it was scored, the evidence for that scoring in the scripts or the stored score columns, each item's correlation with the rest, the probability that it is a scale, and its `.osd` file. A scale measured more than once (W1, W2, ...) is one row. Below the table are the rating columns that are in no scale.
- **Files**: path, kind, size, rows, variables, what one row of the table is (one participant, several rows per participant, one combination of units, a table without column names), a link to get the file (the file itself, else the archive it was in, else its repository), and whether it was stored, not stored or not downloaded, with the reason.
- **Code**: the number of code files read, the languages, the methods, the packages, the data files the code reads, those the study does not share, and the R packages the references do not name.
- **References**: the works the paper cites, each as Crossref describes it or as read from the paper, with the reference as the paper prints it and the number of other studies on the site that cite it.
- **How the study was run**: the ResearchProject, CreateAction and Grant entities of the crate (mostly "unknown").

- **Tasks**, under the scales: every task the paper names, and each experimental task with its name and where that came from, its name in metacheck's list of tasks (and the paper's name for it, when the name came from the paper), the software, its files (at most 20 listed), participants, trials, the response time, accuracy and condition columns, and the means per condition.

### What the page loads, and when

When the site opens, it loads only `meta.json` and `crates.json`. Everything else is loaded when it is needed: the variables when the Variables tab is first opened, the statistics after them, the code index at the first code search, the scale database at the first scale search, the cited works when the References tab is first opened, the registration database at the first registration search, and a study's details when its page is opened. The JSON files are asked of the server each time (GitHub Pages lets a browser keep files for 10 minutes), so that all files come from one build of the site. The exceptions are the code search and the variables, which come from the EOSC container and can be up to 2 hours older than the rest; they name their studies by id for that reason.

The code, scale and registration databases have new file names at every build (see [The code search](#the-code-search)). If the site is rebuilt while a page is open, the page finds its old files gone and says "The site was updated while this page was open; reload the page to search again." (The code search in the EOSC container keeps the files of the index before the newest, so there this happens only after a second new index.) After a network error, the page tries a query again, up to twice, with a fresh copy of the database reader.

## Where the studies come from

Every study is one RO-Crate written by metacheck's `repo_file_metadata()`. The site does not care which program wrote it: the nightly build reads every `ro-crate-metadata.json` under the pCloud folders `metacheck_downloads` and `rocrates`. The sources, with the number of studies in the build of 20 December 2026, are:

| Source folder | Label on the site | Studies | How its crates are made |
|---|---|---|---|
| `psyarxiv`, `medrxiv`, `socarxiv`, `edarxiv`, `metaarxiv`, `ecoevorxiv`, `sportrxiv` | PsyArXiv, medRxiv, SocArXiv, EdArXiv, MetaArXiv, EcoEvoRxiv, SportRxiv | 1,125, 785, 65, 20, 75, 65, 35 | The report sites send each new preprint to the SURF server, which downloads the files of the repositories the preprint links and writes the crate; the report site stores `files.zip`, the crate, `parts.rds` and `openscales/` on pCloud. `scripts/make_preprint_crates.R` writes them again on a local computer when needed. |
| `researchbox` (under `rocrates/`) | ResearchBox | 872 | `code/09_remake_crates.R` in the repository researchbox_archive, on a local computer, from the archived zip of each box on researchbox.org. |
| `psychsci` | Psychological Science | 1,095 | Articles of the journal *Psychological Science*, run through metacheck on a local computer. |
| `glasgow_spn` | Glasgow SPN corpus | 553 | A corpus of papers collected in Glasgow (the Glasgow SPN corpus), run on a local computer. |
| `joc` | Journal of Cognition | 120 in the evening build of 20 December 2026, of 447 | Articles of the *Journal of Cognition*, sent by `scripts/server_corpus.R` to the SURF server with `database=true`. Only papers whose repositories had files get a crate. |
| `openmind`, `collabra`, `animcog` | Open Mind, Collabra: Psychology, Animal Cognition | from the build of 22 December 2026 | Articles of the journals *Open Mind* (293), *Collabra: Psychology* (749) and *Animal Cognition* (257, since 2024), run through metacheck on a local computer (repositories `Lakens/openmind_metacheck`, `Lakens/collabra_metacheck`, `Lakens/animcog_metacheck`; their `scripts/to_inventory.py` stores the files and crates); a few were checked on the SURF server. Only papers whose repositories had files get a crate. |

The labels come from `SOURCES` in `build_index.py`; a source folder that is not in that list is shown with its folder name. The introduction text in `index.html` names every source. The link to a study at its source (`sourceLink()` in `app.js`) goes to the Metacheck report for a preprint, to the box for ResearchBox, and to the article (through its DOI, `10.1177/<key>` and `10.5334/<key>`) for *Psychological Science*, the *Journal of Cognition*, *Collabra: Psychology*, *Animal Cognition* and *Open Mind* (`10.1525/<key>`, `10.1007/<key without animcog.>`, and `10.1162/opmi_a_NNNNN` or `opmi.a.N` from an Open Mind key); a Glasgow SPN study has no link, because its key does not give a DOI that can be trusted. Adding a source properly means adding it to `SOURCES`, to `sourceLink()` when it has a page of its own, and to the introduction.

## Where the files are on pCloud

Everything is in the pCloud folder `Applications/metacheck`. With pCloud Drive at `P:`, that is `P:/Applications/metacheck`. The pCloud key the workflows use has this folder as its root, so for the workflows the paths start at `/metacheck_downloads` and `/rocrates`.

| Path | What it holds | Written by |
|---|---|---|
| `metacheck_downloads/<site>/<id>/ro-crate-metadata.json` | the RO-Crate of the study | the SURF server (through a report site, or itself for a `database=true` job), or `make_preprint_crates.R` |
| `metacheck_downloads/<site>/<id>/files.zip` | the downloaded files: `downloaded/` has one folder per repository, named after the address it was downloaded from; `run/` holds the folders in which the code was run, when it was run | the report site's run, or the server for a `database=true` job |
| `metacheck_downloads/<site>/<id>/parts.rds` | the parts the crate was written from | with the crate |
| `metacheck_downloads/<site>/<id>/openscales/<code>/<code>.osd` | each scale metacheck found, in the OpenScales format; the crate lists these files and each scale points to its own | with the crate |
| `metacheck_downloads/<site>/<id>/code.jsonl.gz` | a copy of the study's code files, for the code search | `pcloud_code.py` (every night), `extract_code.py` (by hand), or the server for a `database=true` job |
| `metacheck_downloads/<site>/<id>/results.json.gz` | the full result of the server's job, as JSON, without the report page | the server, for a `database=true` job |
| `metacheck_downloads/<site>/<id>/report.html` | the report page of the server's job | the server, for a `database=true` job with a report |
| `rocrates/researchbox/<id>/ro-crate-metadata.json` | the RO-Crate of a ResearchBox box | `code/09_remake_crates.R` in researchbox_archive |
| `rocrates/researchbox/<id>/code.jsonl.gz` | a copy of its code files | `extract_code.py researchbox` |

`<site>` is the source folder (such as `psyarxiv` or `joc`) and `<id>` the study's key (`235xv_v1` for a preprint version, `joc.10` for a Journal of Cognition article, the box number for ResearchBox). A folder without `ro-crate-metadata.json` (for example a Journal of Cognition paper whose repositories had no files, which gets only `results.json.gz` and `report.html`) is not on the site. The ResearchBox zips themselves are not in this folder but in `P:/researchbox_archive` (`raw/zenodo/`, `raw/api/`, and the compact archive in `compact/`).

## The nightly build

The workflow `.github/workflows/site.yml` ("Build and publish the site") runs on GitHub's computers (Ubuntu) every night at 03:41 UTC, after every change to the branch `main`, and whenever someone starts it by hand: in the Actions tab, "Build and publish the site", "Run workflow", or with

```sh
gh workflow run site.yml -R scienceverse/scienceverse-database
```

GitHub starts scheduled runs when it has room, which can be hours after 03:41. Runs wait for each other (`concurrency: pages`, `cancel-in-progress: false`): a run in progress is never stopped, and of the runs waiting only the newest is kept, which is fine because it includes all earlier changes. A run may take at most 120 minutes (`timeout-minutes`). It needs the permissions `contents: write` (to replace the file on the release), `pages: write` and `id-token: write` (to publish on GitHub Pages).

The steps, in order:

1. **Restore the downloaded crates.** The Actions cache gives back the folder `.crate_cache`, the crates, code files and `.osd` files downloaded by earlier runs, each named after its pCloud hash. The cache is saved again at the end of the run under a new name (`crates-<run id>`); a run restores the most recent one (`crates-`).
2. **Write the missing code.jsonl.gz files on pCloud** (`python3 scripts/pcloud_code.py --minutes 30`). For each study under `/metacheck_downloads` that has a crate and a `files.zip` but no `code.jsonl.gz`, or an older one than its `files.zip`, it downloads the zip, writes `code.jsonl.gz` and uploads it beside the zip, smallest zips first. After 30 minutes it starts no new study; the rest are done the next night. This step is marked `continue-on-error`, so a fault in it never stops the site from being built.
3. **Build the index.** It installs the Python module `zstandard`, copies `site/` to `_site/`, and runs

   ```sh
   python3 scripts/build_index.py --out _site/data --cache .crate_cache --api-db api/scienceverse.sqlite
   ```

   `build_index.py` lists every `ro-crate-metadata.json`, `code.jsonl.gz` and `openscales/*/*.osd` under `/metacheck_downloads` and `/rocrates` with pCloud's `listfolder` request, downloads only the files whose pCloud hash is not in the cache (with `getfilelink`; the `.osd` files, small and many, 8 at a time), removes from the cache the files pCloud no longer has, and writes the index into `_site/data` and the search API's database into `api/scienceverse.sqlite`. At the end it prints the files it left out (see [Repairing common failures](#repairing-common-failures)). It then prints the size of `_site` (`du -sh`) and of `api/`.
4. **Pack the code search.** `data/code/` (the code index, its description `code.json` and the texts) is packed into `codepack/code-index.tar.gz`, its SHA-256 checksum written into `code-index.tar.gz.sha256`, and `data/code/` removed from `_site`, which keeps the site under the 1 GB of GitHub Pages. If packing fails (`continue-on-error`), `data/code/` stays in the site, where nothing reads it, and the code search on EOSC stays as it was.
5. **Pack the variables.** `data/vars.json` and `data/vars_stats.json` are compressed (`gzip -9 -n`: without the file's name and time, so the same variables give the same file) into `varspack/vars/vars.<tag>.json.gz` and `vars_stats.<tag>.json.gz`, where `<tag>` is the first 8 characters of the SHA-1 checksum of the two files together; the description `vars.json` names both. The folder is packed into `codepack/vars-index.tar` with its checksum `vars-index.tar.sha256`, and the two files are removed from `_site`. If packing fails (`continue-on-error`), they stay in the site, where nothing reads them, and the variables on EOSC stay as they were.
6. **Publish.** `actions/configure-pages`, then `actions/upload-pages-artifact` uploads `_site` once, and `actions/deploy-pages` publishes it. GitHub's publishing step fails now and then for reasons on GitHub's side ("No artifacts named github-pages were found"; actions/deploy-pages issues #418 and #451), so only the publishing is tried again: after 30 seconds, and then after 90 seconds, three tries in all. The upload is not repeated, because a second upload in the same run makes the publishing step fail to find the files.
7. **Put the API database on its release.** This runs even when publishing failed (`if: always()`), as long as `api/scienceverse.sqlite` exists, and a fault in it never marks the run as failed (`continue-on-error`). It compresses the file with gzip (`scienceverse.sqlite.gz`), computes its SHA-256 checksum into `scienceverse.sqlite.gz.sha256`, creates the release `api-database` if it does not exist (not marked as the latest release), and uploads the two files, replacing those of the night before. The checksum file goes up last: the SURF server compares the database with it and takes the database only when the two agree, so it never takes a half-uploaded file.
8. **Put the code search and the variables on their release.** Like step 7 (`if: always()`, `continue-on-error`), when step 4 or 5 made a checksum: it creates the release `code-index` if it does not exist (not marked as the latest release) and uploads `code-index.tar.gz`, then its checksum, and `vars-index.tar`, then its checksum. The EOSC computer reads the checksums every 2 hours and, when one is new, copies the code search or the variables into the EOSC container (`registries/eosc/site_code.sh` in scienceverse/snapshots; see [The code search](#the-code-search)). So a new code search or new variables reach the website up to 2 hours after the build.

With the present number of studies, a run takes about 20 to 35 minutes, plus up to 30 minutes for step 2; most of step 3 is the code index. In the build of 20 December 2026, step 3 read 4,694 crates (4,079 with code, 8,759 `.osd` files), downloaded 9 new files, and took 15 minutes.

The workflow needs the repository secrets `PCLOUD_TOKEN` and `PCLOUD_HOST` (see [Keys and access](#keys-and-access)), and GitHub Pages must be set to "GitHub Actions" (Settings, Pages, Source).

## The nightly check of the downloads

pCloud can serve a damaged copy of a file while the checksum it records for that file is right, and only a download finds this. The site's build downloads the crates, but nothing else ever downloads `files.zip` or `parts.rds`. The workflow `.github/workflows/downloads.yml` ("Check the downloads on pCloud") does: every night at 01:17 UTC, and whenever someone starts it by hand (where the time for files never tested can be set, 60 minutes by default), it runs

```sh
python3 scripts/check_downloads.py --record .download_checks/record.json --minutes "$MINUTES"
```

which downloads each `files.zip` and `parts.rds` under `/metacheck_downloads`, tests it, and deletes it again:

- a `files.zip` passes when every file in the archive can be read and matches the checksum (CRC-32) the archive stores for it;
- a `parts.rds` passes when it decompresses whole (gzip, bzip2 and xz check their own checksums as they go) and starts with the header of R's saved data (`X\n`, `A\n` or `B\n`).

The record of the tests is kept in the Actions cache (`.download_checks/record.json`), by each file's pCloud hash, so a file is tested once until it changes. The record is a JSON file with `started` (when the record began) and `files`, one entry per path with `hash`, `ok`, `tested` and, for a damaged file, `problem`. Each run tests, in this order: the files that were damaged at their last test, again; the files that are new or changed since the record began; and then, for the given minutes, the files never tested, newest first. The first two groups are always tested, whatever the time. A file whose downloaded size differs from the size pCloud lists counts as damaged. A file that could not be downloaded is tried again the next run and not reported as damaged; a zip with a compression Python cannot read is reported as "not tested".

A damaged file is shown as a warning and in the run's summary, and the script then ends with an error, so the run is marked as failed and GitHub sends an email. The record is saved even then (a separate step with `if: always()`). The workflow also runs, for 3 minutes, on a pull request that changes the script or the workflow. It is a separate workflow so that its hour of downloads never holds up the publication of the site. It uses the same secrets as the site.

## The files of the index

`build_index.py` writes these files into the site's `data/` folder. Field names are short to keep the files small; the tables below give each one's meaning.

| File | What it holds |
|---|---|
| `data/meta.json` | when the index was built, and the totals |
| `data/crates.json` | one row per study, for the Studies tab |
| `data/vars.json` | every variable, stored column by column, each distinct text once; packed onto the release `code-index` and removed from the site (the website reads the copy in the EOSC container) |
| `data/vars_stats.json` | the statistics of every variable, in the same order; the same |
| `data/crate/<id>.json.zst` | one study in full: files, the first 2,000 variables, scales, code, how the study was run |
| `data/crate/<id>.<n>.json.zst` | the further variables of a study, 2,000 per file |
| `data/crate/<id>.refs.json.zst` | the works the study's paper cites |
| `data/refs.json.zst` | every cited work, with the studies that cite it |
| `data/code/` | the full-text index of the code, its description `code.json`, and the texts in `blocks-<tag>/`; packed onto the release `code-index` and removed from the site (the website reads the copy in the EOSC container) |
| `data/scales/` | the scale database and its description `scales.json` |
| `data/tasks/` | the task database and its description `tasks.json` |
| `data/osd/<id>/<code>.osd` | each scale's OpenScales file, as the crate's `openscales/<code>/<code>.osd`, without spacing |

The `.zst` files are JSON compressed with zstd, which the page unpacks with fzstd (<https://github.com/101arrowz/fzstd>, MIT licence, in `site/vendor/fzstd/`). A study's variables are split into parts because some studies are very large: one preprint has 112,964 variables, 139 MB as plain JSON, too much for a browser to read at once.

The build of 20 December 2026 held 4,694 studies, 1,108,923 files, 3,975,183 variables, 128,820 code files (90,870 distinct texts), 202,626 references to 156,759 distinct works, and 12,265 scales in 826 studies. The website with its whole index (`_site`) took 1.2 GB (`du -sh`) in the last build of 20 December 2026, more than the 1 GB that GitHub Pages allows; without the code search, which is now in the EOSC container, 646 MB; and without the variables as well, also in the EOSC container, 325 MB. That is what is published on Pages.

### `meta.json`

| Field | Meaning |
|---|---|
| `built` | when the index was built (UTC) |
| `crates` | the number of studies |
| `files`, `variables` | the total numbers of files and variables |
| `sources` | the number of studies of each source folder |
| `labels` | the label shown for each source folder |
| `code_files` | the number of code files in the code index |
| `references`, `works` | the number of references, and of distinct cited works |
| `scales` | the number of scales (a scale counts once per data file) |

### `crates.json`

One object per study. A field without a value is left out.

| Field | Meaning |
|---|---|
| `id` | the study's id on the site, `<source>-<key>` with characters other than letters, digits, `_` and `-` replaced by `-` |
| `src`, `key` | the source folder and the study's folder |
| `t` | the title (from the crate; when it has none, or only "box", the key or "downloaded", the source's label and the key) |
| `a` | the authors' names |
| `doi` | the paper's address (the first `citation` of the crate's root) |
| `kw` | the keywords |
| `d` | the crate's `datePublished`, the day it was written |
| `lic` | the licence as one text: names, or "LICENSE file (folder)"; "unknown" when none is known |
| `nf` | the number of files |
| `ns` | the number of files not stored in the archive |
| `nd` | the number of files the repository lists that were not downloaded |
| `nt` | the number of data tables (files with variables) |
| `nv` | the number of variables |
| `kd` | the number of files of each kind, in the order data, code, documentation, materials, output |
| `x` | the file extensions, lower case |
| `N` | the number of rows of the largest data table |
| `cov` | the percentage of variables with a label |
| `rm`, `cb` | 1 when a README, or a file named as a codebook, is shared |
| `lg`, `pk`, `mt` | the languages, packages and methods of the code (from `code_features.py`) |
| `rx` | the number of data files the code reads that the study does not share |
| `nr` | the number of references |
| `rp` | the repositories the files came from |
| `pu` | the number of R packages the code loads that no reference names |
| `ver` | the metacheck version that wrote the crate (from the crate's description) |
| `sc`, `scn`, `fr` | the number of scales, of scales with an instrument's name (not one made from column names or a topic), and of rating columns in no scale |

### `vars.json` and `vars_stats.json`

`vars.json` holds one entry per variable in each of these lists, in the same order:

| Field | Meaning |
|---|---|
| `c` | the study: its place in `I` (and in this build's `crates.json`) |
| `I` | the list of the studies' ids, in the order of this build's `crates.json`; the page finds a variable's study by its id |
| `n` | the variable's name |
| `l`, `q` | the label and the question, each a number into `L` |
| `d` | the value codes as one text ("1 = Never; 5 = Always"), a number into `D` |
| `f` | the file's name, a number into `F` |
| `a` | the level, type, role, unit, shape and concept packed into one number |

and the lists of distinct texts `L` (labels and questions), `K` (concepts), `U` (units), `S` (shapes), `D` (value codes) and `F` (file names), each with `""` as entry 0. Texts repeat a great deal (the columns a survey platform adds, the answers of common scales), so each is stored once. The number `a` is made as level + 10 × (type + 4 × (role + 8 × (unit + 5 × (shape + 20 × concept)))), with these numbers: level 1 nominal, 2 ordinal, 3 interval, 4 ratio, 5 continuous (interval or ratio), 6 unknown, 7 empty, 8 constant; type 1 numeric, 2 text, 3 date and time; role 1 measure, 2 identifier, 3 condition, 4 timestamp, 5 design; unit, shape and concept as places in `U`, `S` and `K` (0 for none). `PACK` in `build_index.py` and in `app.js` must agree; the build stops with an error when there are more units (5) or shapes (20) than the packed number has room for.

`vars_stats.json` holds, in the same order: `N` the number of observed values, `m` the mean, `s` the standard deviation, `lo` the minimum, `hi` the maximum (each with 4 significant digits), and, for a variable without a mean, `mo` its most frequent value (at most 40 characters) and `mn` how often it occurs. `null` means none.

#### Where the website reads the variables

The two files took about 325 MB of the site, which together with the code search was more than the 1 GB that GitHub Pages allows, so they are not on Pages. The build packs them onto the release `code-index` (steps 5 and 8 of [The nightly build](#the-nightly-build)); every 2 hours the EOSC computer looks for a new one, checks it against its checksum, and copies the two files to the public EOSC container, folder `site-vars/` (`registries/eosc/site_code.sh` in scienceverse/snapshots). The container does not compress what it sends, as GitHub Pages does, so the files are stored compressed (about 11 and 19 MB) and sent with `Content-Encoding: gzip`, which makes the browser unpack them itself; `app.js` reads them with an ordinary request. The description `site-vars/vars.json` is written last, with the full addresses of the two files of one build, and sent with `Cache-Control: no-cache`; the page reads it once, so that the statistics are always those of the variables loaded. The files of the variables before the newest stay in the container, older ones are removed. The copy can be a build behind the page (up to 2 hours), which is why a variable names its study by the study's id (`I`) and not only by its place in `crates.json`; a study that is not (yet) in the page's list is shown by its id.

### `crate/<id>.json.zst`

The study as its page shows it: `id`, `src`, `src_label`, `key`, `title`, `authors` (each with `name`, `orcid`, `affiliation`), `doi`, `url` (the repository's address), `keywords`, `licence`, `date`, `description`, `metacheck` (the version), `nvars` (the number of variables) and `vparts` (the number of parts they are in), `nrefs`, and these lists:

**`files`**, one object per file:

| Field | Meaning |
|---|---|
| `p` | the path in the crate |
| `s`, `f`, `k`, `h` | size in bytes, format, kind (data, code, documentation, materials, output), SHA-256 checksum |
| `u`, `ru`, `au` | the file's own download address, its repository's address, and the address of the archive it was unpacked from |
| `st`, `r` | stored in the archive (true or false), and the reason it was not |
| `dl`, `dr` | false for a file the repository lists that was not downloaded (described from the list alone, without checksum), and the reason |
| `n`, `v`, `cc` | rows, variables, and columns of a table without column names |
| `tk`, `tu`, `tr`, `te` | what one row is (one row per unit, several rows per unit, one row per combination of units, few rows, no column names, unknown), the variable that identifies the unit, the rows per unit, and how that was told |
| `lang` | the programming language |
| `nsc`, `nfr` | the number of scales in the table, and of rating columns in no scale |

**`variables`**, one object per variable: `name`, `label`, `question`, `level`, `evidence` (why it has that level), `shape`, `rep` (how it is stored), `role`, `concept`, `unit`, `sheet`, `file` (place in `files`), `stats` (n, missing, distinct values, mean, sd, median, quartiles and more, as the crate gives them), `mode` and `freq` (how often each value occurs, at most 20 values, in the order of the answer scale where metacheck found one, else the most frequent first), `labels_from`, `score_of`, `min`, `max`, `codes` (value and label pairs), `missing` (missing-value codes), `examples`, `label_from`, `quality`, `sc` (place of its scale in `scales`) and `fr` (1 for a rating column in no scale).

**`scales`**, one object per scale: `name`, `code`, `abbr`, `ns` (where the name came from: `manuscript`, `matched`, `dictionary`, `task_matched`, `self_generated`, `column_names`, `topic`, `codebook`, `unnamed_block`), `conf` (confidence of the name), `file`, `items`, `k` (number of items), `refk` (number in the published instrument), `resp` (answer range), `rel` (reliability: alpha, omega and the number of complete answers), `irr` (each item's correlation with the rest), `rev` (reversed items), `ev` (evidence of scoring in scripts or stored score columns, each text cut at 400 characters), `p` (the probability that it is a scale), `by` (what proposed it), `sc` (scored as "mean", "sum" or "mean or sum"), `oc` (the occasion, such as W1, when it was answered more than once), `osd` (the site's address of its `.osd` file), `ans` (the labelled answers) and `wd` (each item's wording, from the `.osd` file).

**`code`**, from `code_features.py`: `langs`, `packages`, `r_packages`, `methods`, `reads`, `writes`, `missing` (data files read but not shared, compared by file name), `files` (the number of code files) and `unnamed` (R packages no reference names).

**`study`**: the crate's ResearchProject, CreateAction and Grant entities, without email addresses and contact points.

### `crate/<id>.refs.json.zst` and `refs.json.zst`

A study's references, in the order of its reference list, each with: `d` the DOI (lower case), `ty` the type (ScholarlyArticle, Book, ...), `t` the title, `a` the authors, `y` the year, `j` the journal, `v`, `i`, `pg` volume, issue and pages, `u` the address of a work without a DOI, `s` "c" when described as Crossref gives it or "p" when as read from the paper, `x` the reference as the paper prints it, `w` the work's place in `refs.json.zst`, and `n` the number of studies on the site that cite it.

`refs.json.zst` holds every cited work, column by column, the most cited first: `d` the DOI ("" without one), `t` the title, `a` the first three authors ("; et al." after them), `y` the year, `j` the journal, and `c` the studies that cite it (places in `crates.json`). A work with a DOI is the same work in every crate; works without a DOI are matched by title and year (lower case, letters and digits only), and failing that by the printed reference. When the same work is described from Crossref in one crate and from the paper in another, the Crossref description is kept.

### `code/code.json`, `scales/scales.json` and `tasks/tasks.json`

These tell sql.js-httpvfs how to open a database: `serverMode` "chunked" (the database is in several files), `requestChunkSize` (4,096 bytes, the size of one read), `databaseLengthBytes`, `serverChunkSize` (10 MB, the size of one file), `urlPrefix` (the start of the files' names), `suffixLength` (3, the digits of the number), `urlSuffix` (`.png`). `code.json` adds `blocks` (the folder of the texts), `files` and `texts`; `scales.json` adds `scales` and `studies`; `tasks.json` adds `tasks` and `studies`.

## How the index is made

### Reading a crate

`build_index.py` reads each crate's `@graph` (the list of everything the crate describes). It drops ContactPoint entities, and from all other entities the fields `email` and `contactPoint`. It takes the title, authors (Person entities: name, ORCID, affiliation), DOI, licence, keywords, the metacheck version (from the root's description), every File (except the `.osd` files of the scales, which metacheck wrote, not the authors), every variable (`PropertyValue` entities whose id starts with `#variable`), every `metacheck:Scale`, every experimental task (`metacheck:Task`, with its conditions), and the ResearchProject, CreateAction and Grant entities. A study with code gets what its code does from `code_features.py`; a study with references gets them from the paper's `citation` list. The id of the study comes from the path, so two crates with the same source and key cannot both be on the site; the second is left out with a message.

### What the code does

`scripts/code_features.py` finds, with patterns and without running the code: the languages; the packages the code loads (R's `library()`, `require()`, `requireNamespace()`, `p_load()` and `pkg::`, Python's `import` and `from ... import`, without R's base packages); the kinds of analysis it performs, told by the functions and commands it calls (the patterns per language family are in `METHODS`: R, R Markdown and Quarto; Python and Jupyter; SPSS; Stata; Mplus); the data files it reads; and the files it writes. A file the code writes itself is not counted as a file it reads. This will contain errors: a call in a comment counts too, and a file name made while the code runs is missed.

### The R packages the references do not name

This filter takes the R packages a study's code loads and checks whether the package's name occurs as a word (case does not matter) in the title, printed text or address of any reference. A package of the tidyverse (ggplot2, dplyr, tidyr, readr, purrr, tibble, stringr, forcats, lubridate) counts as named when the tidyverse is cited, as `citation("tidyverse")` asks. Some package names are also ordinary words (car, here, scales), and these count as named when a title happens to use the word, so a few unnamed packages are missed.

### The repositories

Where a study's files came from is told by the names of their top folders, which metacheck names after the address it downloaded from (`github.com_owner_repo`, `osf.io_abcde`, `doi.org_10.5281_zenodo.123`), and by the addresses of the files when the crate has them. For a DOI, its prefix tells the repository (10.17605 OSF, 10.5281 Zenodo, 10.6084 figshare, 10.5061 Dryad, 10.17632 Mendeley Data, 10.7910 and 10.5683 Dataverse). Any other address is "another repository". Every ResearchBox study is "ResearchBox". The lists are `REPO_HOSTS` and `REPO_DOIS` in `build_index.py`; the order in the filter is `REPOS` in `app.js`.

### The references

A preprint's crate contains the works its paper cites (`citation`), as metacheck matched the reference list with Crossref. A matched reference is described as Crossref describes it, an unmatched one as metacheck read it from the paper, and each also as the paper prints it (`metacheck:referenceText`). Matches can be wrong, so a study's page shows the printed reference beside each match. Titles keep the formatting Crossref gives them (italics, bold, sub- and superscripts, small capitals). The ResearchBox crates name no paper, so they have no references.

### The code search

`scripts/build_code_db.py` writes the full-text index of the code as an SQLite database and cuts it into files of 10 MB, `data/code/code.<tag>.sqlite3.000.png`, `.001.png`, and so on. The page searches it with sql.js-httpvfs, which fetches only the pieces a search needs.

The files end in `.png` although they are not pictures. GitHub Pages compresses files it serves as `application/octet-stream` with gzip, and a browser cannot ask for a range of bytes of a compressed file, while pictures are served as they are. `<tag>` is the first 8 characters of the database's SHA-1 checksum, so the files get new names whenever the database changes, and a page opened before a rebuild finds them gone instead of reading parts of two different databases.

The copy of `sqlite.worker.js` in `site/vendor/sql.js-httpvfs/` has two changes from the original. It adds `urlSuffix` from `code.json` to the address of each file. And it reads a range of bytes that runs past the end of one file in two requests, one per file; the original asked the first file for the whole range, got fewer bytes back, and stopped with "doXHR failed (bug)!".

The index holds no texts itself (FTS5 with `content=''`: it only tells which texts match). It has two tables: `files` (one row per code file: study, study id, path, language, size, SHA-256, the id of its text, and where the text is: block and part) and `code` (the index, one row per distinct text). A text that occurs in several places, such as the same script in every version of a preprint, is indexed once. The texts are stored apart, as JSON lists compressed with zstd, one block per study together with its other versions (`_v1`, `_v2`, ...), in `data/code/blocks-<tag>/<n>.zst`, and the page fetches only the blocks of the results it shows. Code repeats much within a study and its versions, which is why compressing per study works well: on 16,569 distinct texts (197 MB of code), an index with the texts inside was 257 MB, while the index alone was 49 MB plus 30 MB for the texts compressed per study (compressing each file on its own gave 49 MB). In the build of 20 December 2026, the index was 287 MB in 28 files and the texts 147 MB in 3,030 blocks. Copies of libraries (`extract_code.is_library()`) are left out here too, also from a `code.jsonl.gz` made before that rule.

**Where the website reads it.** The index and its texts were half of the site, and the site reached the 1 GB that GitHub Pages allows, so they are not on Pages. The build packs `data/code/` onto the release `code-index` (steps 4 and 8 of [The nightly build](#the-nightly-build)); every 2 hours the EOSC computer that updates the snapshots looks for a new one, checks it against its checksum, and copies its files to the public EOSC container, folder `site-code/` (`registries/eosc/site_code.sh` in scienceverse/snapshots). It writes `site-code/code.json` last, with the full addresses of the files, so that a page never finds a description whose files are not there yet, and the container sends it with `Cache-Control: no-cache`, so that browsers always ask for the newest. The container allows requests from any site and ranges of bytes, which sql.js-httpvfs needs. The files of the index before the newest stay in the container, so a page opened before one change goes on working; older ones are removed. The copy can be a build behind the page (up to 2 hours), so a code file names its study by the study's id (`sid`), which the page looks up in `crates.json`, not by the study's place in that list, which changes between builds; a study that is not (yet) in the page's list is shown by its id. Whether the last copy succeeded is in <https://s3.eu-1.iaas.open-science-cloud.ec.europa.eu/metacheck/status/sitecode_update.txt>, and an item of the EOSC computer's dashboard watches it.

### The scale search

`scripts/build_scales_db.py` makes the scales into a database in the same way as the code: `data/scales/scales.<tag>.sqlite3.000.png`, ..., described by `data/scales/scales.json`. Its tables:

| Table | One row per |
|---|---|
| `studies` | study with scales: place in `crates.json`, id, source, source label, title, DOI, address |
| `scales` | scale in a data file: name, code, where the name came from and its confidence, number of items, item names, labels, labelled answers, answer range and number of answer points, alpha, omega, complete answers, reversed items, scoring, the probability that it is a scale, the site's address of its `.osd` file, its group (`group_key`), its occasion, and `instrument`, the name shown for the instrument |
| `items` | item of a scale: position, name, wording (from the `.osd` file), reversed or not |
| `answer_options` | labelled answer of a scale: value and label |
| `scale_text` | the full-text index (without the texts) of name, instrument, code, item names, labels, wording, answers and the data file's name |

The versions of one instrument are joined by `bare_name()`: the name before a colon, without bracketed text, numbers, and the words for a version or kind (revised, short, form, version, brief, scale, questionnaire, inventory, index, test, measure, survey, checklist, schedule, extra, ultra), and without a plural s. The name shown for the group is the most common of its names before a colon, and of those the shortest. A scale measured at several occasions in one file counts once. The full OpenScales records are kept apart, in `data/osd/<id>/<code>.osd`, and fetched only when one is opened. In the build of 20 December 2026 the database was 27.4 MB in 3 files.

### The task search

`scripts/build_tasks_db.py` makes the tasks into a database in the same way as the scales: `data/tasks/tasks.<tag>.sqlite3.000.png`, ..., described by `data/tasks/tasks.json`. It is not offered for download in one file. Its tables:

| Table | One row per |
|---|---|
| `studies` | study with tasks: place in `crates.json`, id, source, source label, title, DOI, address |
| `tasks` | task: its first data file and number of files, the name metacheck gave it and where that came from, its standard name in metacheck's list of tasks with the list's page and the confidence ("high" or "medium" for a name in the names of its files, "low" for the one task the paper names, given to a task whose files name none), the name the paper gives it when the name came from the paper (`name_in_paper`), software and program, participants, trials (median, minimum, maximum, practice), blocks, stimuli, response options, the participant, response time, accuracy and condition columns, the conditions, the means and SDs of response time and accuracy over participants, the chance level, the split-half reliability, trials without a response or faster than 200 ms, its phases when a column names them (`phases`), how many other files hold the same trials in another version (`n_version_files`), and its group (`group_key`: one per standard name; without one, the tasks of a study that share the paper's name for them, or else their own name, are one group) |
| `task_conditions` | condition of a task, in order: trials per participant, and the means and SDs of response time and accuracy |
| `task_text` | the full-text index (without the texts) of the three names, every task the study's paper names, the software, the column names, the conditions and the data file's name |

## The database for the search API

With `--api-db <file>`, `build_index.py` also writes everything the site shows into one SQLite file (`scripts/build_api_db.py`), in the same pass over the crates and from the same records, so it shows what the site shows and leaves out what the site leaves out (the authors' email addresses). The site's own files are cut into forms a browser can read; this file holds the same in plain tables:

| Table | One row per |
|---|---|
| `studies` | study: id, source and its label, key, title, authors, DOI, address, the site's address of the study, keywords, licence, date, description, metacheck version, the counts of `crates.json`, languages, packages, methods, repositories |
| `authors` | author of a study, in order: name, ORCID, affiliation |
| `files` | file a study shares or its repository lists: path, name, size, format, kind, SHA-256, the three addresses, stored, downloaded, rows, variables, columns, what a row is, language, scales |
| `variables` | variable: its file, sheet, name, label, question, level and its evidence, how it is stored, role, concept, unit, shape, n, mean, sd, min, max, mode, value codes, value counts, missing codes, examples, label source, scale |
| `scales`, `scale_items` | scale in a data file (with instrument, code, abbreviation, answers, reliability, scoring, occasion, `.osd` address), and its items with their wording |
| `tasks`, `task_conditions` | experimental task in the trial-level data files, and its conditions with their means |
| `code_files`, `code_texts` | code file (path, language, size, SHA-256), and the text of each distinct file |
| `works`, `study_references` | work the studies cite (once, with the number of studies citing it), and the works each study's paper cites, in order |
| `meta` | `built`, `schema_version`, `site`, `source`, and `rows_<table>` for each table |

The full-text indexes are `studies_fts`, `variables_fts`, `scales_fts`, `tasks_fts`, `works_fts` and `code_texts_fts` (FTS5, with the rule that words are letters and digits, so that `_` separates two words: `stroop` finds `stroop_RT` and `naming_stroop`, and a whole name searched for, `stroop_RT`, is found as the two words next to each other). Each holds the rows of the table it is named after, so

```sql
SELECT * FROM variables WHERE variable_id IN
  (SELECT rowid FROM variables_fts WHERE variables_fts MATCH 'anxiety')
```

finds variables. In the build of 20 December 2026 the file was 3.6 GB, and 804 MB compressed. A fault in making it is listed with the files left out and never stops the site's build.

The nightly build puts it, compressed, on the release [api-database](https://github.com/scienceverse/scienceverse-database/releases/tag/api-database) as `scienceverse.sqlite.gz`, with its checksum in `scienceverse.sqlite.gz.sha256`. The search API serves it: Datasette (a program that publishes an SQLite file as web pages and JSON) at <https://metacheckserve.metacheck.src.surf-hosted.nl/scienceverse-api/> on the SURF server. A timer on the server looks at the release every two hours and puts a new file in place when the release has one whose checksum agrees (set up by scienceverse/surf-research-cloud, `tasks/scienceverse_api.yml`). Every table gives JSON with `.json`, searches with `?_search=` and filters by its columns; five prepared searches (`search_studies`, `search_variables`, `search_scales`, `search_code`, `search_references`, with `?q=`) give each result's study; read-only SQL goes to `/scienceverse/-/query.json?sql=` (stopped after 5 seconds, at most 1,000 rows). AI assistants connect through MCP (the Model Context Protocol, a standard way for them to use outside tools) at `/scienceverse-api/-/mcp`. In R, metacheck's `scienceverse_search()`, `scienceverse_table()` and `scienceverse_sql()` use it, as do the functions in `R/scienceverse_tools.R`.

The searches and the server's checks expect `schema_version` 1 in `meta`. A change to the tables that breaks them needs a new number here (`SCHEMA_VERSION` in `build_api_db.py`) and on the server (`scienceverse_api_schema`); otherwise the server keeps the last file of the old version.

## The scripts, one by one

Every script begins with a description of what it does and how to call it; that description is the most detailed reference.

### `scripts/build_index.py`

Builds the index and, when asked, the search API's database.

```sh
python scripts/build_index.py --out <folder> [--local <folder>] [--roots /metacheck_downloads,/rocrates] [--cache .crate_cache] [--api-db <file>]
```

| Argument | Meaning |
|---|---|
| `--out` | where to write the index (required): `_site/data` on GitHub, `site/data` locally |
| `--local` | read the crates from this folder (the folder pCloud Drive shows as `Applications/metacheck`) instead of pCloud's API |
| `--roots` | the folders to search, separated by commas (default `/metacheck_downloads,/rocrates`) |
| `--cache` | the folder of downloaded files when reading from pCloud's API (default `.crate_cache`) |
| `--api-db` | also write the search API's database to this file |

Without `--local` it needs `PCLOUD_TOKEN` and `PCLOUD_HOST` in the environment. If pCloud answers that a root folder does not exist (error 2005), that root has no crates; any other failure to list a root stops the build, because going on would publish the site without that folder's studies and empty them from the cache. A download that fails is tried again (three times), then the file is left out. It imports `code_features`, `build_code_db`, `build_scales_db` and `build_api_db` from the same folder, and needs the module `zstandard`.

### `scripts/code_features.py`, `scripts/build_code_db.py`, `scripts/build_scales_db.py`, `scripts/build_tasks_db.py`, `scripts/build_api_db.py`

Used by `build_index.py`, never run alone. See [How the index is made](#how-the-index-is-made) and [The database for the search API](#the-database-for-the-search-api).

### `scripts/pcloud_code.py`

Writes the missing `code.jsonl.gz` files on pCloud. It is the first step of the nightly build, so that code written tonight is in tonight's site.

```sh
python scripts/pcloud_code.py [--minutes 30] [--dry-run]
```

It lists `/metacheck_downloads` on pCloud and takes every folder that holds both `ro-crate-metadata.json` and `files.zip` and has no `code.jsonl.gz`, or one whose modification time is earlier than that of `files.zip`. Smallest zips first, it downloads the zip into a temporary folder, writes `code.jsonl.gz` from the zip's `downloaded/` folder with `extract_code.py`'s own functions (`records()` and `write()`), and uploads it beside the zip (pCloud's `uploadfile`). A study with no code files gets an empty `code.jsonl.gz`, so it is not looked at again. After `--minutes` it starts no new study; the rest are done the next run. A study that fails (a damaged zip, pCloud not answering) is reported (on GitHub as a warning) and tried again the next run. `--dry-run` only lists the studies that need a file and their zip sizes. It needs `PCLOUD_TOKEN` and `PCLOUD_HOST`, with a key that may write in `Applications/metacheck`, and no Python modules beyond the standard ones. It does not cover `/rocrates` (ResearchBox), whose zips are not on pCloud's API but in `P:/researchbox_archive`.

### `scripts/extract_code.py`

Copies the code files of a study into `code.jsonl.gz`. Each line is one file:

```json
{"p": "analysis/main.R", "lang": "R", "sha256": "...", "size": 1234, "enc": "utf-8", "text": "..."}
```

`p` is the path as the crate gives it (before percent-encoding), `lang` the language, `sha256` the checksum of the original bytes (as in the crate, so each text is tied to its file), `size` the size in bytes, `enc` the encoding the text was read with (UTF-8, or Windows-1252 when UTF-8 fails), and `text` the text; a Jupyter notebook also has `kernel`, the language of its kernel. The originals are never changed; the text is a copy for searching.

What is copied: files in the languages of `LANGS` (R, R Markdown, Quarto, Sweave, Python, Jupyter, SPSS, Stata, SAS, MATLAB, Mplus, Stan, Julia, JAGS, BUGS, JavaScript, TypeScript, Inquisit, E-Basic, OpenSesame, Shell, Batch, PowerShell, C, C++, Java, C#, Go, Rust, Lua, Perl, PHP, Ruby, SQL), up to 1 MB each; of a notebook only its cells, without their output, with text cells turned into comments. Files inside a zip inside the zip are read too, when that inner zip is at most 500 MB. Left out are copies of libraries: anything under `node_modules/`, `bower_components/`, `vendor/`, `site-packages/`, `.venv/`, `renv/library/` or `packrat/lib/`; minified JavaScript; JavaScript files named after common libraries (jQuery, jsPsych, bootstrap, d3, lodash, react, PsychoJS, Phaser, MathJax and more); JavaScript over 200 KB; and JavaScript in folders such as `lib/`, `dist/`, `build/`, `static/`, `plugins/`, `assets/`.

It has three ways of running:

```sh
# the ResearchBox boxes: from P:/researchbox_archive/raw/{zenodo,api}/ResearchBox_<id>.zip
# to P:/Applications/metacheck/rocrates/researchbox/<id>/code.jsonl.gz
python scripts/extract_code.py researchbox [--only 1009,435]

# a source folder on pCloud Drive: from metacheck_downloads/<site>/<id>/files.zip (its
# folder downloaded/) to code.jsonl.gz beside it, for each study that has a crate
python scripts/extract_code.py psyarxiv [--only 235xv_v1]

# one zip, anywhere
python scripts/extract_code.py --zip files.zip --out code.jsonl.gz --prefix downloaded/
```

In the first two, a study whose `code.jsonl.gz` is newer than its zip is skipped. The paths `P:/Applications/metacheck` and `P:/researchbox_archive/raw` are written in the script (`APP`, `RB_RAW`). The third is what the SURF server runs for a `database=true` job: its set-up (`metacheck.yml` in surf-research-cloud) downloads this file from the branch `main` of this repository and installs it beside the server's web interface. A change to `extract_code.py` on `main` therefore reaches the server the next time its set-up runs. With `--zip`, a zip that cannot be read ends the script with an error.

### `scripts/server_corpus.R`

Sends every paper of a scienceverse/papers corpus to the SURF server and lets the server store each paper's report, RO-Crate, files, code and result in this database's folder on pCloud.

```sh
Rscript scripts/server_corpus.R <site> <corpus> [<fallback corpus>] [--state DIR] [--places 2] [--only N]
Rscript scripts/server_corpus.R joc joc_xml_publisher joc --state E:/server_runs/joc
```

| Argument | Meaning |
|---|---|
| `<site>` | the source folder on pCloud and on the site (letters, digits and `_`, at most 50) |
| `<corpus>` ... | one or more corpus names for `metacheck::papers_load()`. A paper is taken from the first corpus that has it, so the publisher's XML version comes before the version read from the PDF. Papers without a DOI or without text are left out. |
| `--state` | the folder for the outcomes and the log (default `server_runs/<site>` in the working folder) |
| `--places` | how many papers may be on the server at once (default 2), so that the report sites and visitors keep room |
| `--only N` | send only the first N papers without a saved outcome (a test) |

The environment variable `METACHECK_SERVER` can name another server (default `https://metacheckserve.metacheck.src.surf-hosted.nl/api`).

A paper's id is its DOI without the prefix (`10.5334/joc.3` gives `joc.3`), with characters other than letters, digits, `.`, `_` and `-` replaced by `_`, at most 100 characters. Each paper is written as JSON in bibr's format (`metacheck::paper_write(..., schema_version = "12.0")`), so the server does not convert anything, and sent to `POST /api/jobs` with these fields:

| Field | Value |
|---|---|
| `file` | the paper's JSON |
| `kind` | `check` |
| `report`, `report_type` | `true`, `checklist`: the job also builds the checklist report |
| `modules` | power, marginal, prereg_check, ref_pubpeer, ref_retraction, ref_replication, stat_check, stat_p_exact, stat_p_nonsig, stat_effect_size, repo_check, code_check, data_check, codebook_check, scale_check, ethics_check (the modules of the preprint report sites) |
| `database`, `database_site`, `database_id` | `true`, `<site>`, the paper's id: the server stores the results in `metacheck_downloads/<site>/<id>/` |
| `rocrate_name` | the paper's id |

`run_code` is not sent, so the authors' code is not run. `database=true` makes the server keep the files and write the crate. When the job ends, the server stores `results.json.gz`, `report.html`, `files.zip`, `code.jsonl.gz`, `parts.rds`, `openscales/` and, last, `ro-crate-metadata.json` (a paper whose repositories gave no files gets only the first two). The next nightly build of this repository puts the study on the site.

The script checks each job every 30 seconds. When the server cannot take a paper (no connection, or an answer of 500 or higher, such as 503 when it is full), it waits 120 seconds and tries again; when the server refuses a paper (an answer from 400 to 499), the outcome "refused" is saved. When a job ends, its outcome is saved in `<state>/<id>.json` and a line goes to `<state>/log.txt`. The outcome is the server's last status of the job: `id` (the job), `status` (`done` or `failed`), `step`, `created`, `started`, `finished`, `files` (`kept` with its size, or `none`), `rocrate` (`kept` with the numbers of files, files listed, scales and tasks, or `none`), `database` (`stored` with the `folder` and the `files` stored, and `code_error` when `code.jsonl.gz` could not be written; or `failed` or `skipped`), `error` for a failed job, the addresses of the status and results, and, added by the script, `paper_id`, `corpus`, `sent` and `minutes`. A paper with a saved outcome is skipped when the script runs again; delete its file to send it again. At the end, the log gets the number of outcomes of each status. It needs R with metacheck, httr2, curl and jsonlite.

The run for the Journal of Cognition (447 papers) uses the state folder `E:/server_runs/joc` on Daniel Lakens's computer.

### `scripts/make_preprint_crates.R`

Writes `ro-crate-metadata.json` for each preprint of a report site, next to its `files.zip` on pCloud Drive. It is run by hand on a computer with pCloud Drive and R with metacheck, when the crates must be written again (for example after a change to metacheck), not for new preprints, whose crates the SURF server already writes.

```sh
Rscript scripts/make_preprint_crates.R <metacheck library> <papers folder> <site's folder on pCloud> <log.csv> [<worker> <workers>]
```

`<metacheck library>` is the R library folder metacheck is loaded from; `<papers folder>` holds the details files of `preprint_papers.py`; `<site's folder>` is such as `P:/Applications/metacheck/metacheck_downloads/medrxiv`; `<log.csv>` is the log, one row per preprint. With `<worker> <workers>` (1 3, 2 3, 3 3), each run does every third preprint, so several runs can share the work. Language models are switched off (`metacheck.llm.use = FALSE`).

For each preprint it does one of three things:

- **Checks it on its files.** It unpacks the `downloaded/` folder of `files.zip` (the repositories' files as downloaded, not the folders in which code ran) and calls `repo_file_metadata()` with the preprint as the paper (title, DOI, keywords, authors with ORCID, affiliation and CRediT roles, the full text, the references with their Crossref matches), the list of files the report site's `repo_check` stored (so each file gets its download address), the repositories' licences, `scales = TRUE`, `tasks = TRUE` (the experimental tasks in the trial-level files, with a metacheck that has this argument) and `parts`. One preprint may take at most an hour. Status "written".
- **Writes it again from its parts.** When the preprint has a `parts.rds` whose three checks (`repo_check`, `data_check`, `codebook_check`) were all made by a recent enough metacheck (see `CRATE_CHECKS_SINCE`) and none of them failed, the crate is written from the parts alone (`checks = FALSE`), in under a second and without `files.zip`. Status "written from parts".
- **Adds the tasks.** When, in the previous case, the parts hold no tasks (or tasks found before `CRATE_TASKS_SINCE`) and `files.zip` exists, the zip is unpacked and only the tasks are looked for (`checks = FALSE, tasks = TRUE`); the rest of the crate comes from the parts. Status "written from parts, tasks added".

The crate, the `openscales/` folder (replacing the old one) and `parts.rds` are copied to `<CRATE_OUT or site's folder>/<id>/`.

Other statuses: "no files.zip", "no repository files" (the zip has no `downloaded/` files), "no paper" (no details file), "no paper text" (the details hold no full text, unless the report site withholds the text because the preprint's licence does not allow sharing it), and "error" (with the error message). A preprint whose repository's licence is not looked up yet waits: it is not written and not logged, so a run after the lookup writes it (only when a licence table exists).

The log has the columns `id`, `status`, `files`, `variables`, `seconds`, `metacheck`, `when` and `error`. A preprint is skipped when the log lists it as written ("written", "written from parts", "written from parts, tasks added", "no repository files" or "no files.zip") by the same metacheck version, and, when `CRATE_CHECKS_SINCE` or `CRATE_TASKS_SINCE` is a time, written at or after that time. To continue an earlier run, merge the earlier logs into one file and pass that file. Some preprints have tens of thousands of variables, and a worker can spend up to an hour on one; the other workers continue.

Settings, as environment variables:

| Variable | Meaning |
|---|---|
| `CRATE_CHECKS_SINCE` | the last metacheck version that changed what the checks find (files, variables, scales), or a day or a time (`2026-12-14`, `2026-12-14 09:30`) for a change without a new version number. Parts made by that version or later (or at or after that time) are recent enough. Without it, it is the version in use, so every preprint is checked again after any change of version. |
| `CRATE_GIVE` | what is given anew to a crate written from its parts, separated by commas: `licence`, `paper`, `listing` (default `licence`). Whatever the parts lack is given in any case. |
| `CRATE_TASKS_SINCE` | a day or a time, for a change to how tasks are found: tasks found before it are looked for again, and a preprint logged before it is done again (its checks are not run again when they are recent enough). |
| `CRATE_IDS` | a file with one preprint id per line: only these are done |
| `CRATE_OUT` | a folder to write the crates to instead of the site's folder (`<CRATE_OUT>/<id>/`), to try a new version without changing the crates the site is built from; parts are read from here first |
| `REPO_LICENCES` | the licence table of `repo_licences.R` (default `work/repo_licences.csv`) |

The licences come from the details file (`licences`: what `repo_check` read during the report site's check), and, for a repository not named there, from the licence table. A GitHub repository's LICENSE file metacheck finds itself.

### `scripts/preprint_papers.py`

Collects, for each preprint a report site checked, what `make_preprint_crates.R` needs.

```sh
python scripts/preprint_papers.py <report site repository folder> <out folder> [--full-text]
```

It reads `data/papers/<id>.json.gz` of a clone of the report site's repository, as committed on `origin/main` (the clone's own files are not changed), and writes `<out folder>/<id>.json` per preprint with: `title`, `doi`, `url`, `keywords`, `authors` (given and family name, affiliation, email, ORCID, corresponding author or not, CRediT roles; the preprint server's list of names when the paper gives none), `bib` (the reference list as read), `bib_match` (its Crossref matches), `ref_text` (each reference as printed, by text id), `files` (the files `repo_check` listed, with their repository and download addresses), `licences` (the licence each repository states, when the check kept it; `null` for none), `text_withheld` (true when the report site keeps no text because of the preprint's licence), and with `--full-text` `full_text` (every text of the paper by text id), which `make_preprint_crates.R` requires. One file per preprint, because one file for all would be 170 MB, read whole by every worker.

### `scripts/repo_licences.R`

Looks up the licence each repository of the preprints states, with metacheck's functions for each platform, and keeps it in a table for `make_preprint_crates.R`. It is needed only for preprints whose check did not keep the licences.

```sh
Rscript scripts/repo_licences.R <metacheck library> <licences.csv> <papers folder>... [--max N]
```

The table has the columns `repo_url`, `platform`, `licence`, `status` (`ok`, `none`, `not asked`, `private`, `error`), `error` and `when`. It asks Zenodo, the OSF, figshare, Dataverse, Mendeley Data, Dryad and PsychArchives; GitHub and GitLab are not asked (metacheck finds their LICENSE file in the downloaded files), nor ResearchBox (its licence is that of its Zenodo record). One request at a time, with a pause of 1 second, or for the OSF 40 seconds (10 with `OSF_PAT` set); it stops when the OSF says there are too many requests. Every answer is a row, so a repository is asked once; only errors are asked again. `--max N` asks at most N.

### `scripts/check_downloads.py`

Used by `downloads.yml`; see [The nightly check of the downloads](#the-nightly-check-of-the-downloads). It can also run on pCloud Drive, reading the files from the drive instead of downloading them:

```sh
python scripts/check_downloads.py --record record.json --local "P:/Applications/metacheck" [--minutes 60]
```

It imports `pcloud_call` and `UA` from `build_index.py`, which needs `zstandard`.

### `scripts/serve.py`

A local web server that answers range requests, as GitHub Pages does. Python's own `http.server` does not, and then the scale and task searches fail. The code and registration searches read from the EOSC container, also when the site is served locally.

```sh
python scripts/serve.py [port] [folder]     # default: port 8000, the folder site/
```

### `R/scienceverse_tools.R`

One file of plain R functions (not a package) for work done by hand: send papers to the SURF server, work slowly through a whole corpus, run the checks that ask a language model again on the SURF GPU, and search this database. Load it with `source("R/scienceverse_tools.R")` from a clone, or from `https://raw.githubusercontent.com/scienceverse/scienceverse-database/main/R/scienceverse_tools.R`. The top of the file lists every function.

| Group | Functions |
|---|---|
| Server | `sv_health()` (jobs running and waiting, metacheck version, whether it can run code), `sv_modules()`, `sv_free(busy = 2)` (whether a job of ours would make anyone wait), `sv_send(x, kind, modules, run_code, report, paper, crossref, keep_files, rocrate, downloaded, use_my_keys, ...)` (returns a job id), `sv_status(id)`, `sv_wait(id)`, `sv_result(id)`, `sv_files(id, path)`, `sv_rocrate(id, path)`, `sv_check(x, ...)` (send, wait, and give the result) |
| Queue | `sv_queue(papers, dir, ...)` (every paper once, at most `places` (1) at a time, only when the server runs fewer than `busy` (2) jobs and has none waiting, `rest` (60) seconds apart), `sv_queue_corpus(name, ...)` (the same for a corpus of scienceverse/papers), `sv_queue_status(dir)`, `sv_results(dir)` |
| Second pass | `sv_llm_pass(papers, dir)`: power and ethics_check on this computer, with the model on the SURF GPU (default `ollama/gpt-oss:120b-capped`, or `SV_LLM_MODEL`); results in `<dir>/llm/<id>.json` |
| GPU | `sv_gpu()` loads `surf_gpu.R` of scienceverse/bus_factor: `gpu_status()`, `gpu_start()`, `gpu_connect()`, `gpu_stop()` (needs `SRC_API_KEY` and an SSH key in the SRAM profile) |
| Search | `sv_sql(sql, params)`, `sv_search(q, what)`, `sv_study(id)`, `sv_studies_using(package)`, `sv_studies_measuring(words)`, `sv_studies_citing(doi)` |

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

A queue is a folder: `results/<id>.json` (the server's result as it is), `log.csv` (one line per job: id, job, status, sent, ended, error, metacheck version) and `running.csv` (the jobs still on the server). A paper with a result, or that failed (unless `retry_failed = TRUE`), is not sent again. A queue sends a paper as metacheck read it (bibr JSON), so the server does not convert it again, and by default leaves out the checks that ask a language model, because the server uses a small model for them. The difference with `server_corpus.R` is that a queue brings the results back to your computer, while `server_corpus.R` has the server store everything on pCloud for this database. The server and the search API need no key; your own `OSF_PAT` and `GITHUB_PAT` are sent only with `use_my_keys = TRUE`, for that job only. Settings: `METACHECK_SERVER_URL`, `SCIENCEVERSE_API_URL`, `SURF_GPU_R`.

### Scripts in other repositories

| Script | What it does |
|---|---|
| `code/09_remake_crates.R` in [researchbox_archive](https://github.com/Lakens/researchbox_archive) | writes the crate of each ResearchBox box |
| `scripts/pcloud_login.py` in [medrxiv_metacheck](https://github.com/Lakens/medrxiv_metacheck) | makes the pCloud key and stores it as repository secrets |
| `registries/search_db.R` in [snapshots](https://github.com/scienceverse/snapshots) | builds the registration database the (Pre)Registrations tab reads |

## Making and completing the RO-Crates

What is in a crate depends on the metacheck version that wrote it, so use a recent version from the branch `dev`.

### Preprints of a report site

New preprints need nothing: the report site's hourly run has the SURF server write the crate, and stores it on pCloud with `files.zip`, `parts.rds` and `openscales/` (for this, its runs need the secrets `PCLOUD_TOKEN` and `PCLOUD_HOST`). The next nightly build writes its `code.jsonl.gz` and puts it on the site.

To write the crates of a report site again, for example the medRxiv preprints, on a computer with pCloud Drive at `P:`:

```sh
# 1. The details of every checked preprint, one file per preprint
python scripts/preprint_papers.py ../medrxiv_metacheck work/papers/medrxiv --full-text

# 2. One crate per preprint, here with 3 workers, each in its own terminal
Rscript scripts/make_preprint_crates.R <metacheck library> work/papers/medrxiv \
  "P:/Applications/metacheck/metacheck_downloads/medrxiv" work/medrxiv_log_1.csv 1 3
Rscript scripts/make_preprint_crates.R <metacheck library> work/papers/medrxiv \
  "P:/Applications/metacheck/metacheck_downloads/medrxiv" work/medrxiv_log_2.csv 2 3
Rscript scripts/make_preprint_crates.R <metacheck library> work/papers/medrxiv \
  "P:/Applications/metacheck/metacheck_downloads/medrxiv" work/medrxiv_log_3.csv 3 3

# 3. The code (optional: the nightly build writes what is missing; a study is
#    skipped when its code.jsonl.gz is newer than its zip)
python scripts/extract_code.py medrxiv
```

For preprints checked before the report sites kept the repositories' licences, run `scripts/repo_licences.R` first, so that their crates get a licence.

### Writing the crates again from their parts

A crate is written from parts: what each of metacheck's checks found (`repo_check`, `data_check`, `codebook_check`), the list of files with their checksums, the tasks, and what was given (the paper, the list of files, the licences). metacheck keeps them in `parts.rds` beside the crate. With them,

```r
repo_file_metadata(output_dir = out, parts = "parts.rds", checks = FALSE)
```

writes the crate again in under a second, without the files, for example after a change to how the crate is laid out or to the paper's references. Parts the call does not make are kept as they are. `make_preprint_crates.R` does this by itself for every preprint whose parts are recent enough (set `CRATE_CHECKS_SINCE` to the last metacheck version, day or time that changed what the checks find), and gives anew what `CRATE_GIVE` names. The report sites, the SURF server and `make_preprint_crates.R` all keep `parts.rds`. The ResearchBox crates have none, because `code/09_remake_crates.R` does not keep parts, so a change to a ResearchBox crate means remaking it from its zip.

### Adding the experimental tasks

metacheck (branch `dev`) can describe the experimental tasks in trial-by-trial files (a Stroop task, a go/no-go task; the files that jsPsych, Inquisit, E-Prime, PsychoPy and Behaverse write) as `metacheck:Task` entities: their files, participants, trials, response times, accuracy, conditions and split-half reliability, and the columns of other tables that hold the participants' averages. This is the argument `tasks = TRUE` of `repo_file_metadata()`. The SURF server asks for the tasks in the crates it writes, for the report sites and for the corpus runs.

The tasks can be added to an existing crate without running the checks again:

```r
repo_file_metadata(repo_dir, output_dir, parts = "parts.rds", checks = FALSE, tasks = TRUE)
```

This finds the tasks, stores them as a new part, and writes the crate again from the parts; what the checks found stays as it was. Unlike the rest of a crate written from its parts, the tasks need the files: `repo_dir` is the `downloaded/` folder of the study's `files.zip`, unpacked, and every trial-level file is read in full. The tasks are named from the paper given to the call, or else from the paper the parts hold, so a task keeps the name the paper uses ("Stroop task", with `metacheck:nameConfidence` "high").

`make_preprint_crates.R` does this by itself: a preprint whose checks are recent enough but whose parts hold no tasks gets the tasks alone, from its `files.zip`. After a change to how tasks are found, set `CRATE_TASKS_SINCE` to its day or time. The ResearchBox crates, which have no parts, get tasks only with a full remake that asks for them. The site and the search API's database do not yet read the tasks.

### ResearchBox

The boxes are archived, and their crates written, in the repository [researchbox_archive](https://github.com/Lakens/researchbox_archive):

```sh
# in researchbox_archive, from its root
Rscript code/09_remake_crates.R [--only 317,404] [--workers 2] [--minutes 60]
```

Every box is handled in its own R process. The box's zip is unpacked into `C:/researchbox_tmp/remake/<id>`, `repo_file_metadata()` describes it (with the list of contents of the compact archive, the box's title and its address on researchbox.org), and the crate is written to `P:/researchbox_archive/compact/<id>` and copied to `P:/Applications/metacheck/rocrates/researchbox/<id>`. The log is `data/remake_crates_log.csv` in that repository, and `METACHECK_LIB` can name the R library metacheck is loaded from. Box 5014 holds 32 GB of tables, so it runs alone, after all other boxes, and only when there is 40 GB free on `C:`. The ResearchBox crates name no paper, so they have no references. After the crates are made, copy the code of the boxes:

```sh
python scripts/extract_code.py researchbox
```

### A journal corpus through the SURF server

```sh
Rscript scripts/server_corpus.R joc joc_xml_publisher joc --state E:/server_runs/joc
```

See [`scripts/server_corpus.R`](#scriptsserver_corpusr). Nothing else is needed: the server stores everything on pCloud and the next nightly build puts the studies with a crate on the site. To try it first, add `--only 2`.

## Keys and access

| What | Needed for | Where it is kept |
|---|---|---|
| The pCloud key `PCLOUD_TOKEN` and its region `PCLOUD_HOST` (`eapi.pcloud.com` for Europe, `api.pcloud.com` for the United States) | the nightly build (reading crates, writing `code.jsonl.gz`), the download check, and the report sites storing their downloads | as repository secrets of scienceverse-database and of each report site (psyarxiv_metacheck, medrxiv_metacheck, socarxiv_metacheck, sportrxiv_metacheck and the others) |
| The SURF server's own pCloud key (`metacheck_pcloud_token`, `metacheck_pcloud_host`) | the server storing the results of `database=true` jobs | in surf-research-cloud's set-up, kept as the server's other keys are |
| pCloud Drive (mounted at `P:`), logged in to the account that owns `Applications/metacheck` | writing crates and code copies by hand, and building the index locally | on your computer |
| GitHub, with write access to scienceverse/scienceverse-database | changing the repository, starting the workflows, setting secrets (with `gh` logged in) | your GitHub account |
| A ResearchBox API key, `RESEARCHBOX_API_KEY` | only researchbox_archive, to download boxes, within the limits ResearchBox publishes | an environment variable on your computer, never in a file or a repository |

The pCloud key is an access token of a pCloud app (OAuth, the common way to give a program limited access to an account). It is made once with `scripts/pcloud_login.py` in [medrxiv_metacheck](https://github.com/Lakens/medrxiv_metacheck). First, register an app at <https://docs.pcloud.com/my_apps/> (the name does not matter); its page shows a Client ID and a Client secret. Then run `python scripts/pcloud_login.py` in that repository. It asks for both and opens pCloud's page, where you log in and approve the app. It then asks for the code pCloud shows you, and saves the key and the region as the secrets `PCLOUD_TOKEN` and `PCLOUD_HOST` of the report repositories, without ever printing the key.

The root of the key is the folder `Applications/metacheck`, so the key cannot see anything else in the pCloud account. It stays valid until the app's access is removed in pCloud (Settings, Apps). This repository needs the same two secrets:

```sh
gh secret set PCLOUD_TOKEN -R scienceverse/scienceverse-database
gh secret set PCLOUD_HOST -R scienceverse/scienceverse-database
```

`gh secret set` asks for the value, so it does not end up in your shell's history. Never put a key in a file of a repository or in an issue. To build locally from pCloud's API instead of the drive, set the two keys as environment variables for that run only.

## Running it on your own computer

You need Python 3.9 or newer and `pip install zstandard`; all other Python modules come with Python. To write crates you also need R with metacheck.

To build the index from pCloud Drive and look at the site:

```sh
python scripts/build_index.py --out site/data --local "P:/Applications/metacheck"
python scripts/serve.py 8000      # then open http://localhost:8000
```

To build it from pCloud's API, as GitHub does:

```sh
# with PCLOUD_TOKEN and PCLOUD_HOST set in the environment
python scripts/build_index.py --out site/data --cache .crate_cache [--api-db api/scienceverse.sqlite]
```

To see which studies lack a `code.jsonl.gz`, and to write them:

```sh
python scripts/pcloud_code.py --dry-run
python scripts/pcloud_code.py --minutes 120
```

Use `serve.py`, not Python's own `http.server`: the code, scale and registration searches need a server that answers range requests. Reading every crate through pCloud Drive takes a long time. For a quick test, copy a few study folders (`ro-crate-metadata.json`, `code.jsonl.gz` and `openscales/`) into a folder with the same layout (`<folder>/metacheck_downloads/psyarxiv/<id>/` and `<folder>/rocrates/researchbox/<id>/`), and pass that folder to `--local`. None of this is stored in the repository.

## Repairing common failures

**The run's summary lists files "left out of the site".** At the end of the step "Build the index", `build_index.py` lists every file it left out, as a warning each and in the run's summary, so that a missing study does not stay missing unnoticed. The messages are:

| Message | Cause and repair |
|---|---|
| `<path>: not read (...)` | The crate could not be downloaded, or is not valid JSON. Often pCloud serves a damaged copy while the copy on the computer that wrote it is whole ("can't decode byte ..."). Write the crate again: run `make_preprint_crates.R` for that preprint (with `CRATE_IDS`), or, for a corpus study, delete its outcome file in the state folder and run `server_corpus.R` again. metacheck writes a new file whenever a crate is written again, and pCloud then stores it anew. If that does not help, delete the file on pCloud and copy a whole version back. |
| `<path>: its code not read (...)` | `code.jsonl.gz` is damaged. Delete it on pCloud; the next night's `pcloud_code.py` writes it again. |
| `<path>: skipped (...)` | The crate was read but has a form the script does not expect. The message names the Python error; compare the crate with others of the same metacheck version. |
| `<path>: a crate with the id ... is already in the index` | Two folders give the same study id. Rename or remove one. |
| `<id>: openscales/... not read (...)` | A scale's `.osd` file is damaged; the scale is shown without it. Write the crate again. |
| `the API database ...: not made (...)` | Making the search API's database failed; the site was published without it, and the server keeps the previous file. |

**The build stops while listing pCloud.** `build_index.py` stops when pCloud does not answer the listing of a root folder (anything but "does not exist"), to avoid publishing a site without those studies. Start the workflow again later. Check that the secrets are still valid (a key stops working when the app's access is removed in pCloud).

**The download check fails.** The run's summary names the damaged `files.zip` or `parts.rds`. Write the file to pCloud again from a whole copy; for a corpus study, send the paper again with `server_corpus.R`. The next check tests it again.

**A study has no code on the site.** Run `python scripts/pcloud_code.py --dry-run` to see whether it is waiting for a `code.jsonl.gz`; the nightly step does at most 30 minutes, so after many new studies it takes a few nights. Run it locally with a longer `--minutes` to catch up.

**The code or scale search stops working.** Check how GitHub Pages serves the database files:

```sh
curl -sI -H "Accept-Encoding: gzip" https://www.scienceverse.org/scienceverse-database/data/code/code.<tag>.sqlite3.000.png
```

(the name is in `data/code/code.json`) must show `Content-Type: image/png` and no `content-encoding: gzip`. In a browser without a window on a computer with browser extensions, the range requests sometimes fail; test with `--disable-extensions`.

**The totals change a lot between two builds.** The numbers change when crates are written again with a newer metacheck. Compare `data/crates.json` of two builds to see which studies changed: each run's website can be downloaded with `gh run download <run id> -R scienceverse/scienceverse-database -n github-pages` (a `.tar` file).

**Publishing fails three times.** This is on GitHub's side; start the workflow again.

## What the site shows, and what it does not show

The site shows the names, ORCIDs and affiliations of the authors a crate names, but not their email addresses or other contact details (`PRIVATE` and `scrub()` in `build_index.py`). Everything that comes from the shared files (file names, variable names, labels, value codes, example values) is shown exactly as it is in the crate: these data are public, as their authors shared them, and are never changed. References are shown as Crossref or the paper gives them.

All descriptions are made automatically, and they miss things and get things wrong. The site says so, and asks people to report errors as [issues](https://github.com/scienceverse/scienceverse-database/issues).

## Known problems

- **The site on GitHub Pages grows with every corpus run.** The code search and the variables, most of the site, are read from the EOSC container (see [Where the website reads it](#the-code-search) and [Where the website reads the variables](#where-the-website-reads-the-variables)), so the site on Pages took 325 MB in the last build of 20 December 2026, of the 1 GB allowed. The build prints the size of `_site` (`du -sh`) after building the index and after each packing step, so the run's log shows how close the site is to the limit.
- **pCloud's copy of a file can differ from the copy on the drive.** A crate can be whole on the computer that wrote it and damaged on pCloud's servers. The left-out report and the download check find these; see [Repairing common failures](#repairing-common-failures).
- **Browser extensions can break the searches in tests.** In a browser without a window on a computer with extensions, the range requests sometimes fail. Test with `--disable-extensions`. The page itself tries a query again, up to twice, after a network error.
