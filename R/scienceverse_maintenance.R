# scienceverse_maintenance.R -- the upkeep of the Scienceverse Database, from R
#
# Everything the website, the store on pCloud and the search API need, one
# function per step. The steps themselves live in the scripts of this
# repository (scripts/*.py and scripts/*.R), which the nightly GitHub runs
# also use; each function here starts one of them, with the right arguments
# and settings, so there is one copy of each step. MAINTENANCE.md walks
# through a full round in order; this file says, line by line, what each
# function does.
#
# One file of plain functions, not a package (as R/scienceverse_tools.R):
# load it from your clone of this repository,
#   source("R/scienceverse_maintenance.R")
# The scripts are then found in the clone's scripts/ folder. (Set
# SCIENCEVERSE_DB_DIR to the clone's folder when you source the file from
# somewhere else.)
#
#   Key           sv_pcloud_key(file)          the pCloud key, for this R session
#   The store     sv_store_list()              every study folder on pCloud
#                 sv_store_status(store)       what is missing or out of date
#   Code          sv_code_update(...)          code.jsonl.gz where it is missing or old
#   Zips          sv_zips_check(...)           download each files.zip and test it
#                 sv_zips_clean(...)           trim old files.zip (once, done 2026-12-23)
#   Crates        sv_preprint_papers(...)      the paper details of a report site's preprints
#                 sv_crates_rewrite(...)       write a report site's crates again
#                 sv_tasks_add(...)            add the tasks to journal crates
#   Corpus        sv_corpus_send(...)          a journal corpus through the SURF server
#   Website       sv_site_build(...)           the index, the website and the API database
#                 sv_site_view(...)            look at a locally built site
#   GitHub runs   sv_nightly_start(which)      start the nightly build or check now
#                 sv_nightly_runs(which)       the last runs and how they ended
#
# Every function that starts a script takes run = FALSE, which gives the
# command it would run instead of running it: a way to see, and to copy into
# a terminal, exactly what happens.
#
# Needs: R with the packages processx, httr2 and jsonlite; metacheck (branch
# dev) for the crate steps; Python 3 with the module zstandard for the
# website; the GitHub command gh for the nightly runs; and the pCloud key
# (PCLOUD_TOKEN and PCLOUD_HOST) for everything that reads or writes pCloud.
# Never put a key in this file.

# ── Where things are ──────────────────────────────────────────────────────────

# The folder of this file, remembered while source() reads it: source() keeps
# the path of the file it reads in `ofile` of its own frame. Read through any
# other route (copied into the console), it stays NA.
.svm_this_file <- tryCatch(normalizePath(sys.frame(1)$ofile, winslash = "/"),
                           error = function(e) NA_character_)

# The clone of scienceverse-database the scripts are run from.
.svm_repo <- function() {
  # 1. a folder named in the setting SCIENCEVERSE_DB_DIR, when it is set
  dir <- Sys.getenv("SCIENCEVERSE_DB_DIR")
  # 2. otherwise the folder above R/, where this file was sourced from
  if (!nzchar(dir) && !is.na(.svm_this_file)) dir <- dirname(dirname(.svm_this_file))
  # 3. otherwise the working folder, if it holds the scripts
  if (!nzchar(dir)) dir <- getwd()
  # the folder must hold scripts/build_index.py, or it is not the clone
  if (!file.exists(file.path(dir, "scripts", "build_index.py"))) {
    stop("No clone of scienceverse-database found at ", dir,
         ". Source this file from the clone, or set SCIENCEVERSE_DB_DIR.", call. = FALSE)
  }
  normalizePath(dir, winslash = "/")
}

# The full path of one script, which must exist.
.svm_script <- function(name) {
  path <- file.path(.svm_repo(), "scripts", name)
  if (!file.exists(path)) stop("The script ", name, " is not in ", dirname(path), call. = FALSE)
  path
}

# The Python program: SV_PYTHON when set; else "python" on Windows (where
# python3 is often a shortcut to the Microsoft Store) and "python3" elsewhere.
.svm_python <- function() {
  Sys.getenv("SV_PYTHON", if (.Platform$OS.type == "windows") "python" else "python3")
}

# (Python runs the scripts without -I: they load their helpers from their own
# folder, such as check_downloads.py's build_index, which -I would prevent.)

# Rscript of the R that is running now, so the R scripts run with the same R.
.svm_rscript <- function() {
  file.path(R.home("bin"), if (.Platform$OS.type == "windows") "Rscript.exe" else "Rscript")
}

# The R library metacheck is installed in, which the crate scripts take as
# their first argument (they load metacheck from exactly there).
.svm_lib <- function(lib = NULL) {
  # a library given by the caller wins
  if (!is.null(lib)) return(normalizePath(lib, winslash = "/"))
  # then the setting METACHECK_LIB
  if (nzchar(Sys.getenv("METACHECK_LIB"))) return(normalizePath(Sys.getenv("METACHECK_LIB"), winslash = "/"))
  # then the library this R session would load metacheck from
  pkg <- tryCatch(find.package("metacheck"), error = function(e) NULL)
  if (is.null(pkg)) stop("metacheck is not installed; install it from the branch dev, ",
                         "or give lib = the library it is in", call. = FALSE)
  normalizePath(dirname(pkg), winslash = "/")
}

# ── Running a script ──────────────────────────────────────────────────────────

# One command, run in the clone's folder, with its output shown as it comes.
#   cmd, args   the program and its arguments, each argument one string
#   env         settings for this command only, as c(NAME = "value")
#   run         FALSE: give the command as text and run nothing
# Returns, invisibly, the exit status (0 is success) and the output.
.svm_run <- function(cmd, args, env = NULL, run = TRUE) {
  # the command as one line of text, with quotation marks around arguments
  # that hold spaces, as a terminal needs them
  quote <- function(x) ifelse(grepl("[ ;&|<>]", x), shQuote(x, type = "cmd"), x)
  shown <- paste(c(if (length(env)) paste0(names(env), "=", quote(env)), quote(cmd), quote(args)),
                 collapse = " ")
  # run = FALSE: only show what would be run
  if (!run) {
    cat(shown, "\n")
    return(invisible(shown))
  }
  # the settings in env are added to those of this R session; the pCloud
  # key, when it is set, passes on with them, so it is never written out
  message("Running: ", shown)
  res <- processx::run(cmd, args, wd = .svm_repo(), env = c("current", env), echo = TRUE,
                       stderr_to_stdout = TRUE, error_on_status = FALSE)
  # a script that ended with an error is reported, not hidden
  if (res$status != 0) warning(basename(cmd), " ended with exit status ", res$status,
                               "; see the output above", call. = FALSE)
  invisible(list(status = res$status, output = res$stdout))
}

# Several copies of one R script side by side (the crate scripts split their
# work with <worker> <workers>). Each copy writes its output to its own file
# next to its log; the function waits until all have ended and says how many
# lines each has written.
.svm_run_workers <- function(args_of, workers, env = NULL, run = TRUE, out_of) {
  # run = FALSE: show the command of each copy
  if (!run) {
    for (i in seq_len(workers)) .svm_run(.svm_rscript(), args_of(i), env, run = FALSE)
    return(invisible(NULL))
  }
  # start every copy; processx keeps them running while R waits
  procs <- lapply(seq_len(workers), function(i) {
    message("Starting worker ", i, " of ", workers, "; its output goes to ", out_of(i))
    processx::process$new(.svm_rscript(), args_of(i), wd = .svm_repo(), env = c("current", env),
                          stdout = out_of(i), stderr = "2>&1")
  })
  # every 5 seconds: has every copy ended? Once a minute: how many lines
  # each copy has written so far
  tick <- 0
  while (any(vapply(procs, function(p) p$is_alive(), TRUE))) {
    Sys.sleep(5)
    tick <- tick + 1
    if (tick %% 12 != 0) next
    lines <- vapply(seq_len(workers), function(i) {
      if (file.exists(out_of(i))) length(readLines(out_of(i), warn = FALSE)) else 0L
    }, 1L)
    message(format(Sys.time(), "%H:%M"), "  lines written per worker: ", paste(lines, collapse = ", "))
  }
  # the exit status of each copy (0 is success)
  status <- vapply(procs, function(p) p$get_exit_status(), 1L)
  if (any(status != 0)) warning("worker(s) ", paste(which(status != 0), collapse = ", "),
                                " ended with an error; see their output files", call. = FALSE)
  invisible(status)
}

# Stop with a clear message when the pCloud key is not set.
.svm_need_key <- function() {
  if (!nzchar(Sys.getenv("PCLOUD_TOKEN")) || !nzchar(Sys.getenv("PCLOUD_HOST"))) {
    stop("The pCloud key is not set: run sv_pcloud_key() first, or set PCLOUD_TOKEN ",
         "and PCLOUD_HOST in your .Renviron", call. = FALSE)
  }
}

# ── The pCloud key ────────────────────────────────────────────────────────────

#' Set the pCloud key for this R session
#'
#' The key opens the folder Applications/metacheck of the pCloud account (its
#' "root"), and nothing else. It is kept in a text file: the key on line 1,
#' and on line 2 the address of pCloud's interface for the account's region
#' (eapi.pcloud.com for Europe). The scripts read it from the settings
#' PCLOUD_TOKEN and PCLOUD_HOST, which this function sets; nothing is
#' written out, and the key is not printed.
#'
#' @param file the text file with the key
sv_pcloud_key <- function(file = "P:/secrets/pcloud_token.txt") {
  # the two lines of the file, without spaces around them
  lines <- trimws(readLines(file, n = 2, warn = FALSE))
  if (length(lines) < 2 || !nzchar(lines[1]) || !nzchar(lines[2])) {
    stop(file, " must hold the key on line 1 and the address on line 2", call. = FALSE)
  }
  # the settings, for this R session and every script it starts
  Sys.setenv(PCLOUD_TOKEN = lines[1], PCLOUD_HOST = lines[2])
  # a call that shows the key works: the account's used and total space
  u <- .svm_pcloud("userinfo")
  message(sprintf("pCloud key set: %.0f GB of %.0f GB used", u$usedquota / 1e9, u$quota / 1e9))
  invisible(TRUE)
}

# One call of pCloud's interface; its answer as a list. The key goes in the
# address, as in the scripts, and is taken out of any error message.
.svm_pcloud <- function(method, params = list(), timeout = 600) {
  .svm_need_key()
  token <- Sys.getenv("PCLOUD_TOKEN")
  req <- httr2::request(paste0("https://", Sys.getenv("PCLOUD_HOST"), "/", method)) |>
    httr2::req_url_query(!!!params, access_token = token) |>
    httr2::req_user_agent("scienceverse_maintenance.R") |>
    httr2::req_timeout(timeout) |>
    httr2::req_error(is_error = function(resp) FALSE)
  res <- tryCatch(httr2::resp_body_json(httr2::req_perform(req)),
                  error = function(e) stop(method, ": ", gsub(token, "<key>", conditionMessage(e), fixed = TRUE),
                                           call. = FALSE))
  # pCloud answers result 0 when all went well, and a number with a message
  # otherwise (2005: the folder does not exist; 2094: the key is not valid)
  if (!identical(as.integer(res$result), 0L)) stop(method, ": pCloud answered ", res$result, " ", res$error, call. = FALSE)
  res
}

# pCloud's times ("Tue, 22 Dec 2026 20:58:18 +0000") as R times. Read by
# hand: R's own reading of day and month names follows the computer's
# language, and fails on a Dutch Windows.
.svm_time <- function(x) {
  months <- c(Jan = 1, Feb = 2, Mar = 3, Apr = 4, May = 5, Jun = 6, Jul = 7, Aug = 8, Sep = 9, Oct = 10, Nov = 11, Dec = 12)
  p <- regmatches(x, regexec("(\\d{1,2}) ([A-Z][a-z]{2}) (\\d{4}) (\\d{2}:\\d{2}:\\d{2})", x))
  vapply(p, function(m) {
    if (length(m) < 5) return(NA_real_)
    as.numeric(as.POSIXct(sprintf("%s-%02d-%02d %s", m[4], months[[m[3]]], as.integer(m[2]), m[5]), tz = "UTC"))
  }, 1) |> as.POSIXct(origin = "1970-01-01", tz = "UTC")
}

# ── The store on pCloud ───────────────────────────────────────────────────────

#' Every study folder on pCloud, with the files it holds
#'
#' The store has two parts, under Applications/metacheck/:
#'   metacheck_downloads/<source>/<id>/  the report sites' preprints, the
#'                                       journal corpora and the server's jobs
#'   rocrates/researchbox/<id>/          the ResearchBox boxes
#' A study folder can hold:
#'   ro-crate-metadata.json  the RO-Crate: what the study's files are, its
#'                           variables, scales and tasks; the website is built
#'                           from these (a folder without one is not shown)
#'   files.zip               the downloaded files the checks need (downloaded/)
#'   files.orig.zip          the files.zip before the cleanup of 2026-12-23
#'   code.jsonl.gz           the study's code, for the code search
#'   parts.rds               what the crate was written from (crates can be
#'                           written again from it without the files)
#'   results.json.gz, report.html  the server's result and report
#'   openscales/             the scales, one OpenScales file each
#' One call of pCloud's interface lists everything (about a minute).
#'
#' @param roots the parts of the store to list
#' @returns a data frame, one row per study folder: source, id, folder, and
#'   per file whether it is there (TRUE/FALSE), with the sizes (MB) and
#'   modification times (UTC) of files.zip, files.orig.zip and code.jsonl.gz
sv_store_list <- function(roots = c("/metacheck_downloads", "/rocrates")) {
  rows <- list()
  for (root in roots) {
    # the whole tree under the root, in one answer
    message("Listing ", root, " on pCloud ...")
    top <- .svm_pcloud("listfolder", list(path = root, recursive = 1))$metadata
    # level 1: the sources (psyarxiv, joc, researchbox, ...)
    for (src in top$contents) {
      if (!isTRUE(src$isfolder)) next
      # level 2: the study folders
      for (st in src$contents) {
        if (!isTRUE(st$isfolder)) next
        # the files (and the folder openscales/) in the study folder, by name
        items <- st$contents %||% list()
        names(items) <- vapply(items, function(f) f$name, "")
        size_mb <- function(n) if (is.null(items[[n]])) NA_real_ else round(items[[n]]$size / 1e6, 2)
        when <- function(n) if (is.null(items[[n]])) NA_character_ else items[[n]]$modified
        rows[[length(rows) + 1]] <- data.frame(
          source = src$name, id = st$name, folder = paste0(root, "/", src$name, "/", st$name),
          crate = "ro-crate-metadata.json" %in% names(items),
          files_zip = "files.zip" %in% names(items),
          files_zip_mb = size_mb("files.zip"), files_zip_modified = when("files.zip"),
          files_orig_mb = size_mb("files.orig.zip"),
          code = "code.jsonl.gz" %in% names(items), code_modified = when("code.jsonl.gz"),
          parts = "parts.rds" %in% names(items),
          results = "results.json.gz" %in% names(items),
          report = "report.html" %in% names(items),
          openscales = "openscales" %in% names(items))
      }
    }
  }
  store <- do.call(rbind, rows)
  # the times as R times, read once for all rows
  store$files_zip_modified <- .svm_time(store$files_zip_modified)
  store$code_modified <- .svm_time(store$code_modified)
  message(nrow(store), " study folders")
  store
}

#' What is missing or out of date in the store
#'
#' Per source: how many studies there are, how many have a crate (only those
#' are on the website), and what needs doing:
#'   no_files      a folder without files.zip: the paper links no repository
#'                 files (or none could be downloaded), so there is nothing to
#'                 describe and no crate; nothing to do (the ResearchBox boxes
#'                 count here too: their zips are kept in researchbox_archive)
#'   no_crate      a folder with files.zip but without a crate (a job that
#'                 failed part-way): it is not on the website
#'   code_to_do    a files.zip without code.jsonl.gz, or newer than it: the
#'                 nightly build writes these (sv_code_update() does it now)
#'   no_parts      a crate without parts.rds, which cannot be written again
#'                 without its files (the ResearchBox crates never have one)
#'   orig_zips     files.orig.zip left from the cleanup of 2026-12-23
#' and the size of the zips.
#'
#' @param store the result of sv_store_list() (listed now when not given)
#' @returns a list: `summary`, one row per source and a row of totals, and
#'   `to_do`, the study folders behind each count
sv_store_status <- function(store = sv_store_list()) {
  # each kind of thing to do, as TRUE/FALSE per study folder
  code_to_do <- store$files_zip & (!store$code | (!is.na(store$code_modified) &
                                                  store$code_modified < store$files_zip_modified))
  flags <- data.frame(no_files = !store$files_zip, no_crate = store$files_zip & !store$crate,
                      code_to_do = code_to_do,
                      no_parts = store$crate & !store$parts, orig_zips = !is.na(store$files_orig_mb))
  # counted per source
  per <- split(seq_len(nrow(store)), store$source)
  summary <- do.call(rbind, lapply(names(per), function(s) {
    i <- per[[s]]
    data.frame(source = s, studies = length(i), with_crate = sum(store$crate[i]),
               no_files = sum(flags$no_files[i]), no_crate = sum(flags$no_crate[i]), code_to_do = sum(flags$code_to_do[i]),
               no_parts = sum(flags$no_parts[i]), orig_zips = sum(flags$orig_zips[i]),
               zips_gb = round(sum(store$files_zip_mb[i], na.rm = TRUE) / 1000, 1),
               orig_gb = round(sum(store$files_orig_mb[i], na.rm = TRUE) / 1000, 1))
  }))
  # a row of totals under the sources
  total <- summary[1, ]
  total$source <- "TOTAL"
  for (k in names(summary)[-1]) total[[k]] <- sum(summary[[k]])
  summary <- rbind(summary, total)
  # the study folders behind each count, to look at or to pass on
  to_do <- lapply(flags, function(f) store$folder[f])
  print(summary, row.names = FALSE)
  invisible(list(summary = summary, to_do = to_do))
}

# ── Code ──────────────────────────────────────────────────────────────────────

#' Write code.jsonl.gz where it is missing or older than files.zip
#'
#' Starts scripts/pcloud_code.py, the first step of the nightly build. It
#' lists the store, takes each study whose code.jsonl.gz is missing or older
#' than its files.zip (the smallest zips first), downloads the zip, collects
#' every code file in downloaded/ (scripts/extract_code.py's functions:
#' R, Python, Stata, SPSS, ... by their endings) into code.jsonl.gz, one line
#' per file, and uploads it beside the zip. A study without code gets an empty
#' file, so it is not looked at again. It stops starting new studies after
#' `minutes`; the nightly build does the rest the next night.
#'
#' @param minutes start no new study after this many minutes
#' @param dry_run TRUE: only list the studies that need one
#' @param run FALSE: show the command and run nothing
sv_code_update <- function(minutes = 30, dry_run = FALSE, run = TRUE) {
  if (run) .svm_need_key()
  .svm_run(.svm_python(), c(.svm_script("pcloud_code.py"), "--minutes", minutes,
                            if (dry_run) "--dry-run"), run = run)
}

# ── Zips ──────────────────────────────────────────────────────────────────────

#' Download each files.zip (and parts.rds) and test it
#'
#' Starts scripts/check_downloads.py, which the GitHub run downloads.yml
#' starts every night at 01:17 UTC. pCloud can hand out a damaged copy while
#' the checksum it records is right, and only a download finds this. Each
#' files.zip is downloaded and every file in it read and compared with the
#' checksum (CRC-32) the zip stores; each parts.rds is unpacked whole. A
#' record (a JSON file) keeps the result by each file's pCloud hash, so a
#' file is tested once until it changes. Each run tests the files damaged at
#' their last test, the files new or changed since the record was started
#' (always, however long that takes), and then untested files, newest first,
#' until `minutes` have passed.
#'
#' Your own record is separate from the nightly run's (which is kept in the
#' GitHub cache): with a new record, only untested files are tested, newest
#' first, for `minutes`.
#'
#' @param record the record file, kept between runs
#' @param minutes time for the files never tested
#' @param local pCloud's drive folder Applications/metacheck (such as
#'   "P:/Applications/metacheck") to read the files from the drive instead of
#'   downloading them through pCloud's interface
#' @param run FALSE: show the command and run nothing
sv_zips_check <- function(record = "work/download_checks.json", minutes = 60, local = NULL, run = TRUE) {
  if (run && is.null(local)) .svm_need_key()
  .svm_run(.svm_python(), c(.svm_script("check_downloads.py"), "--record", record,
                            "--minutes", minutes, if (!is.null(local)) c("--local", local)), run = run)
}

#' Trim old files.zip to what the checks need (a one-time cleanup)
#'
#' Starts scripts/clean_files_zip.R, which did this for the preprints on
#' 2026-12-22/23 (1,909 studies, 137 GB to 58 GB) and is kept for studies
#' added from older runs. For each study whose files.zip is older than
#' `before`: download it, leave out run/ (copies of the downloaded files and
#' the outputs of the authors' code), keep in downloaded/ what metacheck's
#' repo_files_to_store() keeps, pack and test the new zip, write
#' code.jsonl.gz again, rename the old zip to files.orig.zip, upload the new
#' one and compare its checksum. Needs metacheck 0.6.1.13 or later and the
#' programs zip, unzip and python3: in practice, run it on the metacheck
#' server (the script's own header says how). By default this function makes
#' a dry run, which changes nothing on pCloud.
#'
#' @param log the log (csv); studies it has as done are skipped
#' @param sources only these sources, such as c("psyarxiv", "medrxiv")
#' @param ids a file with one <source>/<id> per line; only these
#' @param limit at most this many studies (the smallest first)
#' @param minutes start no new study after this many minutes
#' @param before only files.zip older than this time (default in the
#'   script: 2026-12-22T16:34:00Z, when the server began writing trimmed zips)
#' @param extract_code the path of extract_code.py (default: this clone's)
#' @param dry_run TRUE (the default): change nothing on pCloud
#' @param run FALSE: show the command and run nothing
sv_zips_clean <- function(log, sources = NULL, ids = NULL, limit = NULL, minutes = NULL, before = NULL,
                          extract_code = .svm_script("extract_code.py"), dry_run = TRUE, run = TRUE) {
  if (run) .svm_need_key()
  .svm_run(.svm_rscript(), c(.svm_script("clean_files_zip.R"), log,
                             if (!is.null(sources)) c("--sources", paste(sources, collapse = ",")),
                             if (!is.null(ids)) c("--ids", ids),
                             if (!is.null(limit)) c("--limit", limit),
                             if (!is.null(minutes)) c("--minutes", minutes),
                             if (!is.null(before)) c("--before", before),
                             "--extract-code", extract_code,
                             if (dry_run) "--dry-run"), run = run)
}

# ── Crates ────────────────────────────────────────────────────────────────────

#' The paper details of every preprint a report site checked
#'
#' Starts scripts/preprint_papers.py. A report site (psyarxiv_metacheck,
#' medrxiv_metacheck, ...) keeps each checked preprint's result in
#' data/papers/<id>.json.gz. The script reads these, as committed on the
#' site's branch origin/main (so the clone's own files are not changed; fetch
#' the clone first to have the newest), and writes one JSON file per preprint
#' into `out`: title, DOI, keywords, authors, references with their Crossref
#' matches, the repositories' licences, and with full_text = TRUE the paper's
#' text, which sv_crates_rewrite() needs.
#'
#' @param site_repo the folder of the report site's clone
#' @param out the folder to write the details to (such as work/papers/medrxiv)
#' @param full_text include the paper's text (needed for the crates)
#' @param run FALSE: show the command and run nothing
sv_preprint_papers <- function(site_repo, out, full_text = TRUE, run = TRUE) {
  .svm_run(.svm_python(), c(.svm_script("preprint_papers.py"), site_repo, out,
                            if (full_text) "--full-text"), run = run)
}

#' Write a report site's crates again
#'
#' Starts scripts/make_preprint_crates.R (with `workers` copies side by side,
#' each doing every n-th preprint). For each preprint with details (from
#' sv_preprint_papers()), on pCloud's drive (the folder of the site under
#' metacheck_downloads):
#'   - when its parts.rds is recent enough (made with metacheck
#'     `checks_since` or later), the crate is written again from the parts
#'     alone, in under a second, giving anew the licences and what `give`
#'     names;
#'   - when the parts are recent but hold no tasks, the tasks alone are found
#'     from its files.zip;
#'   - otherwise files.zip is unpacked and metacheck's repo_file_metadata()
#'     runs the checks again and writes crate and parts.
#' Each preprint is a row of the log; a preprint the log has as written by
#' this metacheck version is skipped, so a stopped run continues.
#'
#' Writes on pCloud's drive (P:), not through pCloud's interface: the drive
#' must be running. With `out`, the crates go to another folder instead (a
#' trial that changes nothing the website reads).
#'
#' @param papers the folder of paper details (sv_preprint_papers())
#' @param site_folder the site's folder on pCloud's drive, such as
#'   "P:/Applications/metacheck/metacheck_downloads/medrxiv"
#' @param log the log (csv); with several workers, <log>_1.csv, <log>_2.csv, ...
#' @param workers how many copies to run side by side
#' @param ids a file with one preprint id per line; only these
#' @param out another folder to write the crates to (a trial)
#' @param checks_since the last metacheck version (or day, or time) that
#'   changed what the checks find; checks made before it are run again
#'   (default: the metacheck version in use, so every preprint is checked again)
#' @param tasks_since a day or time; tasks found before it are found again
#' @param give what else to give anew when writing from the parts, such as
#'   c("licence", "paper", "listing") (default: "licence")
#' @param lib the R library with metacheck (default: where R finds it)
#' @param run FALSE: show the commands and run nothing
sv_crates_rewrite <- function(papers, site_folder, log, workers = 1, ids = NULL, out = NULL,
                              checks_since = NULL, tasks_since = NULL, give = NULL,
                              lib = NULL, run = TRUE) {
  # the script's settings, only those given (unset ones keep their default)
  env <- c(CRATE_IDS = ids, CRATE_OUT = out, CRATE_CHECKS_SINCE = checks_since,
           CRATE_TASKS_SINCE = tasks_since, CRATE_GIVE = if (!is.null(give)) paste(give, collapse = ","))
  lib <- .svm_lib(lib)
  # one worker: the log as given; several: one log per worker
  log_of <- function(i) if (workers == 1) log else sub("(\\.csv)?$", paste0("_", i, ".csv"), log)
  args_of <- function(i) c(.svm_script("make_preprint_crates.R"), lib, papers, site_folder, log_of(i),
                           if (workers > 1) c(i, workers))
  if (workers == 1) return(.svm_run(.svm_rscript(), args_of(1), env, run))
  .svm_run_workers(args_of, workers, env, run, out_of = function(i) sub("\\.csv$", ".out", log_of(i)))
}

#' Add the experimental tasks to crates that have their parts
#'
#' Starts scripts/add_tasks_to_crates.R, for the sources whose crates
#' sv_crates_rewrite() does not make (the Psychological Science articles and
#' the Glasgow corpus, made by runs on a local computer). For each study with
#' parts.rds and files.zip: unpack downloaded/, find the tasks in the
#' trial-level files (repo_file_metadata(checks = FALSE, tasks = TRUE)), and
#' write the crate again from its parts, so the rest stays as it was.
#'
#' @param source_folder the source's folder on pCloud's drive, such as
#'   "P:/Applications/metacheck/metacheck_downloads/psychsci"
#' @param log the log (csv); with several workers, <log>_1.csv, ...
#' @param workers how many copies to run side by side
#' @param ids a file with one id per line; only these
#' @param out another folder to write the crates to (a trial)
#' @param tasks_since a day or time; tasks found before it are found again
#' @param lib the R library with metacheck (default: where R finds it)
#' @param run FALSE: show the commands and run nothing
sv_tasks_add <- function(source_folder, log, workers = 1, ids = NULL, out = NULL, tasks_since = NULL,
                         lib = NULL, run = TRUE) {
  env <- c(CRATE_IDS = ids, CRATE_OUT = out, CRATE_TASKS_SINCE = tasks_since)
  lib <- .svm_lib(lib)
  log_of <- function(i) if (workers == 1) log else sub("(\\.csv)?$", paste0("_", i, ".csv"), log)
  args_of <- function(i) c(.svm_script("add_tasks_to_crates.R"), lib, source_folder, log_of(i),
                           if (workers > 1) c(i, workers))
  if (workers == 1) return(.svm_run(.svm_rscript(), args_of(1), env, run))
  .svm_run_workers(args_of, workers, env, run, out_of = function(i) sub("\\.csv$", ".out", log_of(i)))
}

# ── A journal corpus ──────────────────────────────────────────────────────────

#' Send a journal corpus through the SURF server
#'
#' Starts scripts/server_corpus.R. Every paper of a corpus of
#' scienceverse/papers (metacheck's papers_load(): the publisher's XML when
#' the corpus has it, else the version read from the PDF) goes to the server
#' as a check with database = true. The server downloads the paper's
#' repositories, runs the checks, writes the crate, and stores everything in
#' metacheck_downloads/<site>/<id>/ on pCloud itself; the next nightly build
#' puts it on the website. At most `places` papers are on the server at a
#' time, so the report sites keep room. Each paper's outcome is saved in
#' `state`, and a paper with an outcome is skipped when it is run again;
#' delete its file to send it again. The authors' code is not run.
#'
#' @param site the source's name on pCloud and the website, such as "joc"
#' @param corpus the corpus, such as "joc_xml_publisher"
#' @param fallback a second corpus for the papers the first lacks, such as "joc"
#' @param state the folder for the outcomes (default: server_runs/<site>)
#' @param places at most this many papers on the server at once
#' @param only send only the first n papers without an outcome (a test)
#' @param run FALSE: show the command and run nothing
sv_corpus_send <- function(site, corpus, fallback = NULL, state = NULL, places = 2, only = NULL, run = TRUE) {
  .svm_run(.svm_rscript(), c(.svm_script("server_corpus.R"), site, corpus, fallback,
                             if (!is.null(state)) c("--state", state), "--places", places,
                             if (!is.null(only)) c("--only", only)), run = run)
}

# ── The website ───────────────────────────────────────────────────────────────

#' Build the search index, the website's data and the search API's database
#'
#' Starts scripts/build_index.py, the main step of the nightly build. It
#' finds every ro-crate-metadata.json in the store, reads it (only crates
#' that changed are downloaded again; the others come from `cache`), and
#' writes the files the website reads into `out`: the list of studies, every
#' variable, each study in full, the references, and the databases of the
#' code, the scales and the tasks (scripts/build_code_db.py,
#' build_scales_db.py, build_tasks_db.py). With `api_db` it also writes the
#' search API's database (build_api_db.py), one SQLite file.
#'
#' Locally this builds a copy of the website to look at (sv_site_view());
#' the website online is built only by the nightly run (sv_nightly_start()),
#' which then also publishes it and puts the API database on its release.
#' A full build reads about 5,000 crates and takes an hour or more the first
#' time; `roots` can limit it to one source.
#'
#' @param out the folder for the website's data (site/data is the one
#'   sv_site_view() shows)
#' @param local pCloud's drive folder Applications/metacheck, to read the
#'   crates from the drive instead of through pCloud's interface
#' @param roots the parts of the store to read, such as
#'   "/metacheck_downloads/joc" (default: all of metacheck_downloads and rocrates)
#' @param cache the folder for downloaded crates, kept between builds
#' @param api_db also write the API database to this file
#' @param run FALSE: show the command and run nothing
sv_site_build <- function(out = "site/data", local = NULL, roots = NULL, cache = ".crate_cache",
                          api_db = NULL, run = TRUE) {
  if (run && is.null(local)) .svm_need_key()
  .svm_run(.svm_python(), c(.svm_script("build_index.py"), "--out", out,
                            if (!is.null(local)) c("--local", local),
                            if (!is.null(roots)) c("--roots", paste(roots, collapse = ",")),
                            "--cache", cache,
                            if (!is.null(api_db)) c("--api-db", api_db)), run = run)
}

#' Look at a locally built website
#'
#' Starts scripts/serve.py, a small web server that answers the requests for
#' parts of a file that the code search needs (Python's own web server does
#' not), and opens the site in the browser. The server keeps running in the
#' background until you stop it: keep the returned object and call its
#' $kill().
#'
#' @param site the folder of the website (its index.html and data/)
#' @param port the port to serve on (if the page shows something else, another
#'   program uses that port, as Thunderbird uses 8765: choose another)
#' @param open open the site in the browser
#' @returns the running server (a processx process)
sv_site_view <- function(site = "site", port = 8000, open = TRUE) {
  # the folder in full, since the server runs from the clone's folder
  site <- normalizePath(file.path(.svm_repo(), site), winslash = "/", mustWork = TRUE)
  p <- processx::process$new(.svm_python(), c(.svm_script("serve.py"), port, site),
                             wd = .svm_repo(), stdout = NULL, stderr = NULL)
  # a moment for the server to start, then the page
  Sys.sleep(2)
  url <- paste0("http://localhost:", port)
  message("The site is at ", url, "; stop the server with <result>$kill()")
  if (open) utils::browseURL(url)
  invisible(p)
}

# ── The nightly runs on GitHub ────────────────────────────────────────────────

# the two runs: the website (site.yml, 03:41 UTC and after every change to
# main) and the download check (downloads.yml, 01:17 UTC)
.svm_workflows <- c(site = "site.yml", downloads = "downloads.yml")

#' Start a nightly run on GitHub now
#'
#' The website online changes only through the run site.yml: it writes the
#' missing code.jsonl.gz (pcloud_code.py, at most 30 minutes), builds the
#' index from pCloud (build_index.py), publishes the website on GitHub Pages,
#' and puts the API database and the code search on their releases, from
#' which the SURF server and the EOSC computer take them. It runs every night
#' at 03:41 UTC and after every change to main; this starts it now (for
#' example after a large corpus run). Needs the GitHub command gh, signed in
#' with an account that may run the repository's workflows.
#'
#' @param which "site" or "downloads"
#' @param minutes for "downloads": time for the files never tested
#' @param run FALSE: show the command and run nothing
sv_nightly_start <- function(which = c("site", "downloads"), minutes = NULL, run = TRUE) {
  which <- match.arg(which)
  .svm_run("gh", c("workflow", "run", .svm_workflows[[which]], "--repo", "scienceverse/scienceverse-database",
                   if (which == "downloads" && !is.null(minutes)) c("-f", paste0("minutes=", minutes))),
           run = run)
}

#' The last nightly runs on GitHub and how they ended
#'
#' @param which "site" or "downloads"
#' @param n how many runs
#' @returns a data frame: when each run started, what started it, its state
#'   and outcome, and its address (open it to read the run's output)
sv_nightly_runs <- function(which = c("site", "downloads"), n = 5) {
  which <- match.arg(which)
  res <- processx::run("gh", c("run", "list", "--workflow", .svm_workflows[[which]], "--repo",
                               "scienceverse/scienceverse-database", "--limit", n, "--json",
                               "createdAt,event,status,conclusion,url"), error_on_status = FALSE)
  if (res$status != 0) stop("gh: ", res$stderr, call. = FALSE)
  runs <- jsonlite::fromJSON(res$stdout)
  if (!length(runs)) return(data.frame())
  runs[, c("createdAt", "event", "status", "conclusion", "url")]
}

# (as in R 4.4 and later, for older R)
if (!exists("%||%", baseenv())) `%||%` <- function(x, y) if (is.null(x)) y else x
