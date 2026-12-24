# Maintaining the Scienceverse Database

This guide is for whoever looks after the Scienceverse Database: the website at <https://www.scienceverse.org/scienceverse-database/>, the store of study files on pCloud that it is built from, and the search API on the SURF server. It explains what happens by itself, what you sometimes have to do by hand, and how to do each of those things from R with the upkeep functions of the R package scienceversedb, which is this repository (see `?scienceversedb`).

Each of those functions starts one of the scripts in `scripts/`, the same scripts that the nightly runs on GitHub use. So there is only one copy of each step. The R file explains, nearly line by line, what each function does. This guide explains when to use which. The [README](README.md) describes the website and every script in full.

## The chain in one paragraph

Papers come in from two places. The seven preprint report sites (PsyArXiv, medRxiv and five more) each send one new preprint per hour to the SURF server. Journal corpora are sent by hand with `sv_corpus_send()`. The SURF server downloads the data and code the paper links, runs metacheck's checks, and writes an RO-Crate: a description of the study's files, variables, scales and tasks. It stores everything in one folder per study on pCloud (`Applications/metacheck/metacheck_downloads/<source>/<id>/`). Every night, a GitHub run in this repository reads all crates from pCloud, builds the website and a database for the search API, and publishes them. The SURF server then copies the search database. Nothing needs to happen by hand for this to keep going. The hand work is for when something new is added or something changes.

## What happens by itself

| What | When | Where it runs | What it does |
|---|---|---|---|
| Report sites | every hour | GitHub, in each site's repository | send one new preprint to the SURF server; the server stores its crate and files on pCloud |
| Code files | every night, 03:41 UTC, first step | GitHub, `site.yml` | `scripts/pcloud_code.py` writes `code.jsonl.gz` for each study whose `files.zip` is newer (at most 30 minutes) |
| Website | every night, 03:41 UTC, and after every change to `main` | GitHub, `site.yml` | `scripts/build_index.py` builds the site from every crate and publishes it; the search database and the code search go on their releases |
| Search API | every two hours | SURF server | takes the newest search database from the release `api-database` |
| Download check | every night, 01:17 UTC | GitHub, `downloads.yml` | `scripts/check_downloads.py` downloads stored zips and tests that every file in them is undamaged |

GitHub often starts scheduled runs an hour or more late. `sv_nightly_runs()` shows when the last runs ended and whether they succeeded.

## Before you start

1. **A clone of this repository, and the package.** The functions start the scripts of the clone, so they need one. Install the package and start R in the clone, or set `SCIENCEVERSE_DB_DIR` to the clone's folder:

   ```r
   remotes::install_github("scienceverse/scienceverse-database")
   library(scienceversedb)
   ```

2. **The pCloud key.** It opens only the folder `Applications/metacheck` of the pCloud account. It is kept in a text file: the key on line 1, and `eapi.pcloud.com` on line 2. Load it for this R session; this prints how much space is used and changes nothing:

   ```r
   sv_pcloud_key("P:/secrets/pcloud_token.txt")
   ```

3. **What the functions need.**
   - metacheck from its branch `dev` (for the crate steps);
   - Python 3 with the module `zstandard` (`python -m pip install zstandard`), for the website;
   - the GitHub command `gh`, signed in, for the nightly runs;
   - pCloud Drive running, with the store at `P:/Applications/metacheck`, for the crate steps, which write there.

4. **Try before you run.** Every function that starts a script takes `run = FALSE`. It then prints the exact command and runs nothing. Use it to see what will happen, or to copy the command into a terminal.

## A maintenance round

Do this when you want to know whether everything is in order, for example once a week.

**1. Did the nightly runs succeed?**

```r
sv_nightly_runs("site")       # the website
sv_nightly_runs("downloads")  # the download check
```

Each row is one run, with its outcome (`success`, `failure`, `cancelled`) and the address of its page on GitHub. A failure means you should open that page and read the step that failed.

**2. What is in the store, and what is missing?**

```r
store  <- sv_store_list()        # every study folder on pCloud (about 20 seconds)
status <- sv_store_status(store) # prints a table per source
```

The table counts, per source:

| Column | Meaning | What to do |
|---|---|---|
| `studies` | study folders | — |
| `with_crate` | folders with an RO-Crate; only these are on the website | — |
| `no_files` | the paper links no repository files, so there is nothing to describe (the ResearchBox boxes count here too: their zips are kept in researchbox_archive) | nothing |
| `no_crate` | files but no crate: the job stopped part-way | send the paper again (for a journal: delete its outcome file in the corpus's state folder and run `sv_corpus_send()` again) |
| `code_to_do` | `code.jsonl.gz` missing or older than `files.zip` | nothing: the next nightly run writes them; or `sv_code_update()` now |
| `no_parts` | a crate without `parts.rds`, which cannot be rewritten without its files | nothing for ResearchBox, which never has parts |
| `orig_zips` | old zips kept after the cleanup of 23 December 2026 | delete them once the download check has tested the new zips |

`status$to_do` holds the folders behind each count, for example `status$to_do$no_crate`.

**3. Are the stored zips undamaged?** The nightly check does this. To test some now, with your own record:

```r
sv_zips_check(record = "work/download_checks.json", minutes = 30)
```

**4. Does the website look right?** Open it in a browser. To build a copy on your own computer and look at it (for example before changing `site/`):

```r
sv_site_build(roots = "/metacheck_downloads/spps")  # one small source: about 3 minutes
viewer <- sv_site_view()                            # opens http://localhost:8000
viewer$kill()                                       # stops it again
```

## Tasks that come up now and then

### A new journal corpus

The corpus must be in scienceverse/papers, so that metacheck's `papers_load()` can read it. Try two papers first, then send the rest:

```r
sv_corpus_send("joc", "joc_xml_publisher", "joc", state = "E:/server_runs/joc", only = 2)
sv_corpus_send("joc", "joc_xml_publisher", "joc", state = "E:/server_runs/joc")
```

It sends at most two papers to the server at a time and saves each paper's outcome in the state folder. If it stops, start it again and it continues. The server stores everything on pCloud. The next nightly run puts the new studies on the website, or start that run now:

```r
sv_nightly_start("site")
```

### After a change in metacheck that changes the crates

When metacheck's checks or its crates change, the existing crates can be written again. For the preprints of a report site, for example medRxiv, the steps are:

```r
# 1. the details of every preprint the site checked (fetch the site's clone first)
sv_preprint_papers("../medrxiv_metacheck", "work/papers/medrxiv")

# 2. the crates, with three workers side by side
sv_crates_rewrite("work/papers/medrxiv",
                  "P:/Applications/metacheck/metacheck_downloads/medrxiv",
                  "work/medrxiv_log.csv", workers = 3,
                  checks_since = "0.6.1.10")
```

`checks_since` decides how much work this is. It is the last metacheck version that changed what the checks find. A preprint whose stored parts were made with that version or a later one gets its crate written again from the parts, in under a second. Any other preprint has its files unpacked and checked again, which takes minutes. Leave it out to check every preprint again.

The licences of the repositories come from the preprints' details: what metacheck's repository check read when the report site checked the preprint. (The preprints checked before 15 December 2026, whose details had no licences, were checked again on 23 December 2026.)

Try one preprint first, into a folder the website does not read:

```r
writeLines("2025.10.13.25337880v3", "work/one.txt")
sv_crates_rewrite("work/papers/medrxiv", "P:/Applications/metacheck/metacheck_downloads/medrxiv",
                  "work/trial_log.csv", ids = "work/one.txt", out = "work/trial_crates")
```

For the Psychological Science articles and the Glasgow corpus, `sv_tasks_add()` adds the experimental tasks to their crates.

The other journal crates (the corpora sent through the server, such as `joc`, `collabra`, `openmind`, `animcog` and `spps`) have no rewrite function yet. To bring one up to date, send it again with `sv_corpus_send()`, after deleting its outcome files in the state folder.

### The old zips after the cleanup

On 22 and 23 December 2026, `sv_zips_clean()` (`scripts/clean_files_zip.R`) trimmed the `files.zip` of 1,909 preprint studies, from 137 GB to 58 GB. It kept each old zip as `files.orig.zip`. Once the nightly download check has tested the new zips, the old ones can be deleted. The status table shows how many remain (`orig_zips`). No function deletes them yet. That needs a decision first.

The cleanup itself was a one-time job. The server has been writing trimmed zips since then. It should run on the metacheck server, because it needs the programs `zip` and `unzip`, and by default it changes nothing:

```r
sv_zips_clean("work/clean_log.csv", sources = "psyarxiv", limit = 5)  # a dry run
```

## Which function starts which script

| Function | Script | Changes pCloud? |
|---|---|---|
| `sv_pcloud_key()` | — | no |
| `sv_store_list()`, `sv_store_status()` | — (pCloud's interface) | no |
| `sv_code_update()` | `scripts/pcloud_code.py` | yes: writes `code.jsonl.gz` (not with `dry_run = TRUE`) |
| `sv_zips_check()` | `scripts/check_downloads.py` | no |
| `sv_zips_clean()` | `scripts/clean_files_zip.R` | yes, only with `dry_run = FALSE` |
| `sv_preprint_papers()` | `scripts/preprint_papers.py` | no |
| `sv_crates_rewrite()` | `scripts/make_preprint_crates.R` | yes: crates and parts, through pCloud Drive (not with `out`) |
| `sv_tasks_add()` | `scripts/add_tasks_to_crates.R` | yes: crates and parts, through pCloud Drive (not with `out`) |
| `sv_corpus_send()` | `scripts/server_corpus.R` | yes, through the SURF server |
| `sv_site_build()` | `scripts/build_index.py` | no (it builds a local copy) |
| `sv_site_view()` | `scripts/serve.py` | no |
| `sv_nightly_start()`, `sv_nightly_runs()` | GitHub's `gh` | the run itself publishes the website |

## What these functions do not cover

- **The report sites**: their hourly runs, in Lakens/psyarxiv_metacheck and the six others, are set up and repaired there.
- **The SURF server itself**: its set-up, its keys and its updates are in scienceverse/surf-research-cloud.
- **The registry snapshots and the EOSC computer** are in scienceverse/snapshots and scienceverse/eosc-server. The Registrations tab of the website reads their database.
- **The ResearchBox crates** are made in Lakens/researchbox_archive (`code/09_remake_crates.R`).

## When something goes wrong

The README section "Repairing common failures" lists what has gone wrong before and how it was repaired. For a failed nightly run, open its page (the address `sv_nightly_runs()` gives) and read the step that failed. Most failures are pCloud or GitHub not answering for a while, and the next night's run then succeeds by itself.
