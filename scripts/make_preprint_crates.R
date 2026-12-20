# Writes ro-crate-metadata.json for each preprint a Metacheck report site
# checked, next to its files.zip on pCloud (metacheck_downloads/<site>/<id>/,
# as psyarxiv_metacheck and medrxiv_metacheck store what their checks
# downloaded).
#
# The crate describes the folder downloaded/ of files.zip: the files of the
# repositories the preprint links, as they were downloaded (one folder per
# repository), not the folders its code ran in (run/). It is written by
# metacheck's repo_file_metadata(), with the preprint as the paper (title,
# DOI, keywords, authors, and its references with their Crossref matches,
# from preprint_papers.py), so it is the RO-Crate FAIR_repo() also writes.
# Each file has the address it can be downloaded from and its repository's,
# from the list of files the report site's check stored.
#
# A preprint whose crate this version of metacheck already wrote (see the
# log) is skipped, so a stopped run can be started again. Each preprint's
# result is a row of the log.
#
# Usage:
#   Rscript scripts/make_preprint_crates.R <metacheck library> <papers folder> \
#     <site's folder on pCloud> <log.csv> [<worker> <workers>]
# With <worker> and <workers> (say 1 3, 2 3, 3 3), the run does every third
# preprint, so several runs can share the work.
#
# The licences the repositories state are given to
# repo_file_metadata(licence = ), with metacheck 0.5.2.28 or later: those
# repo_check read in the report site's check (the details' `licences`,
# preprint_papers.py; kept from 2026-12-15), and for a repository without
# one there, those of the table scripts/repo_licences.R writes
# (REPO_LICENCES, by default work/repo_licences.csv), for preprints checked
# before. A GitHub repository's LICENSE file metacheck finds itself.
#
# A preprint needs its details file with the paper's full text
# (preprint_papers.py --full-text): without it, it gets no crate and the log
# gives the status "no paper" or "no paper text". CRATE_IDS, when set, is a
# file with one preprint id per line, and only these are done.
#
# CRATE_OUT, when set, is the folder the crates are written to instead
# (<CRATE_OUT>/<id>/ro-crate-metadata.json), so a trial version can be made
# without changing the crates the site is built from. When a preprint's
# details hold the paper's full text (preprint_papers.py --full-text), the
# paper is given with it, so metacheck can, for one, name the scales in the
# data from it.
#
# The parts a crate is written from (what each of metacheck's checks found,
# the list of files with their hashes, and what was given: paper, list of
# files, licences) are kept next to it as parts.rds, with metacheck 0.6.0.1
# or later; the report sites' server writes the same file when it checks a
# preprint. A preprint that has one is not checked again when its checks were
# made with a metacheck that is new enough: its crate is written again from
# the parts alone, in under a second and without its files.zip. What is new
# enough is CRATE_CHECKS_SINCE, a metacheck version: set it to the last
# version that changed what the checks find (the files, the variables, the
# scales). Without it, it is the version in use, so every preprint is checked
# again after any change of version, as before. CRATE_CHECKS_SINCE can also
# be a day or a time ("2026-12-14", "2026-12-14 09:30"), for a change to the
# checks under an unchanged version number: the checks made at or after it
# are new enough (each part records when it was made), and a preprint the log
# has as written before it is done again. In a crate written again from
# its parts, the licences are given anew; CRATE_GIVE names what else is
# (say "licence,paper,listing"; by default "licence"), and whatever the parts
# lack is given in any case.
#
# The experimental tasks in the trial-level files (metacheck's
# repo_file_metadata(tasks = TRUE), in the version that has the argument)
# are described whenever a preprint's files are checked. A preprint whose
# checks are new enough but whose parts hold no tasks gets the tasks alone:
# its files.zip is unpacked and only the tasks are looked for (checks =
# FALSE, tasks = TRUE), the rest of the crate is written from the parts.
# Without a files.zip its crate is written from the parts as they are.
# CRATE_TASKS_SINCE, a day or a time, is for a change to how the tasks are
# found: tasks found before it are looked for again, and a preprint the log
# has as written before it is done again (its checks are not run again when
# they are new enough).

a <- commandArgs(TRUE)
lib <- a[1]; papers_dir <- a[2]; root <- a[3]; log_path <- a[4]
out_root <- Sys.getenv("CRATE_OUT", root)
worker <- if (length(a) >= 6) as.integer(a[5]) else 1L
workers <- if (length(a) >= 6) as.integer(a[6]) else 1L

suppressMessages(library(metacheck, lib.loc = lib))
options(metacheck.llm.use = FALSE)
version <- as.character(utils::packageVersion("metacheck", lib.loc = lib))

# the licence each repository states (repo_licences.R), by its address
lic_path <- Sys.getenv("REPO_LICENCES", "work/repo_licences.csv")
lic_table <- if (file.exists(lic_path)) utils::read.csv(lic_path, colClasses = "character") else NULL
stated <- if (is.data.frame(lic_table))
  with(lic_table[lic_table$status == "ok", ], stats::setNames(licence, repo_url)) else character(0)
takes_licence <- "licence" %in% names(formals(repo_file_metadata))
if (!takes_licence) message("metacheck ", version, " cannot take the licences (0.5.2.28 or later can)")
takes_parts <- "parts" %in% names(formals(repo_file_metadata))
# a metacheck version, or a day or a time (see above)
since <- Sys.getenv("CRATE_CHECKS_SINCE", version)
since_time <- if (grepl("^[0-9]{4}-[0-9]{2}-[0-9]{2}", since)) as.POSIXct(sub("T", " ", since)) else NULL
if (!is.null(since_time) && is.na(since_time)) stop("CRATE_CHECKS_SINCE is not a version, a day or a time: ", since)
takes_tasks <- "tasks" %in% names(formals(repo_file_metadata))
if (!takes_tasks) message("metacheck ", version, " cannot describe the tasks")
tasks_since <- Sys.getenv("CRATE_TASKS_SINCE", "")
tasks_since_time <- if (nzchar(tasks_since)) as.POSIXct(sub("T", " ", tasks_since))
if (nzchar(tasks_since) && is.na(tasks_since_time)) stop("CRATE_TASKS_SINCE is not a day or a time: ", tasks_since)
checks_since <- if (is.null(since_time)) package_version(since)
# when a part was made, as metacheck writes it ("2026-12-13T14:05:11+0100")
made_at <- function(x) as.POSIXct(as.character(x %||% NA), format = "%Y-%m-%dT%H:%M:%S%z")
give <- trimws(strsplit(Sys.getenv("CRATE_GIVE", "licence"), ",")[[1]])
# the parts a preprint's crate was written from: those of a trial version
# (CRATE_OUT) first; NULL without a file that can be read
read_parts <- function(id) {
  for (f in unique(file.path(c(out_root, root), id, "parts.rds"))) {
    p <- if (file.exists(f)) tryCatch(readRDS(f), error = function(e) NULL)
    if (is.list(p$parts)) return(list(path = f, parts = p$parts))
  }
  NULL
}
# whether the three checks' parts were all made with a metacheck that is new
# enough, and none of them failed (metacheck notes a failed check, from
# 0.6.0.1): a failed check is run again on the files
checks_current <- function(parts) {
  checks <- c("repo_check", "data_check", "codebook_check")
  v <- lapply(checks, function(k) parts[[k]]$metacheck)
  failed <- vapply(checks, function(k)
    any(vapply(parts[[k]]$value %||% list(), function(x) isTRUE(x$failed), logical(1))), logical(1))
  new_enough <- if (is.null(since_time)) {
    all(vapply(v, function(x) package_version(x) >= checks_since, logical(1)))
  } else {
    all(vapply(checks, function(k) isTRUE(made_at(parts[[k]]$made) >= since_time), logical(1)))
  }
  all(lengths(v) == 1) && new_enough && !any(failed)
}
# whether the parts hold the tasks (also when none were found), looked for
# at or after CRATE_TASKS_SINCE when that is set; TRUE with a metacheck that
# cannot describe tasks, as there is nothing to add then
tasks_current <- function(parts) {
  if (!takes_tasks) return(TRUE)
  made <- made_at(parts[["tasks"]]$made)
  !is.na(made) && (is.null(tasks_since_time) || made >= tasks_since_time)
}
# the files of the repositories in a preprint's files.zip (its folder
# downloaded/), unpacked as <tmp>/<id>; NULL when the zip holds none
unpack_files <- function(zipf, tmp, id) {
  lst <- zip_list_retry(zipf)
  members <- lst$filename[startsWith(lst$filename, "downloaded/") & !endsWith(lst$filename, "/")]
  if (!length(members)) return(NULL)
  zip::unzip(zipf, files = members, exdir = tmp)
  repo <- file.path(tmp, id)
  file.rename(file.path(tmp, "downloaded"), repo)
  repo
}
urls_of <- function(p) unique(vapply(p$files %||% list(), function(x) x$repo_url %||% NA_character_, ""))
# the licence of each repository the check read (the details' `licences`,
# null for none), else the table's
licences_of <- function(p) {
  urls <- urls_of(p)
  checked <- unlist(p$licences %||% list())
  checked <- checked[intersect(names(checked), urls)]
  from_table <- setdiff(intersect(urls, names(stated)), names(checked))
  c(checked, stated[from_table])
}
# A preprint with a repository whose licence neither its check read (the
# details' `licences` name it, also with null for none) nor repo_licences.R
# has looked up yet (a platform it asks, not in the table as answered) waits:
# it is not written now, nor logged, so a run after the lookup writes it with
# its licence. Since the report sites keep repo_check's licences
# (2026-12-15), only preprints checked before that can wait. Without the
# table nothing waits. A repository the platform no
# longer knows ("error": the OSF's 404 for a deleted project, Zenodo's
# "unfound") counts as looked up, with no licence: asking again does not
# change that, and its preprint would otherwise wait for ever.
looked_up <- if (is.data.frame(lic_table))
  lic_table$repo_url[lic_table$status %in% c("ok", "none", "not asked", "private", "error")] else NULL
asked_platform <- "zenodo[.]org|osf[.]io|figshare|dataverse|data[.]mendeley[.]com|datadryad[.]org|psycharchives|10[.](5281|17605|6084|7910|5683|17632|5061|23668)/"
licence_pending <- function(p) {
  if (is.null(looked_up)) return(FALSE)
  urls <- urls_of(p)
  urls <- urls[!is.na(urls) & grepl(asked_platform, tolower(urls))]
  any(!urls %in% c(looked_up, names(p$licences)))
}
# a preprint's details: <papers folder>/<id>.json (preprint_papers.py), NULL without one
paper_details <- function(id) {
  f <- file.path(papers_dir, paste0(id, ".json"))
  if (file.exists(f)) jsonlite::fromJSON(f, simplifyVector = FALSE)
}

# what is missing from a preprint's details for its crate: "no paper" without
# a details file, "no paper text" when it holds no full text (a details file
# made without --full-text, or a preprint whose text could not be read);
# NULL when nothing is missing. Without the text metacheck cannot name the
# scales from the paper, and without the details the crate has no title,
# authors or references, so such a preprint gets no crate (until 2026-12-14
# it got one with test_paper()'s title "Test Paper" and no text, unnoticed).
# A preprint whose text the report site withholds, as its licence does not
# allow sharing it (`text_withheld`), gets its crate without the text: the
# run's output says so.
paper_missing <- function(p) {
  if (is.null(p)) return("no paper")
  ft <- unlist(p$full_text)
  if ((!length(ft) || !any(nzchar(trimws(ft)))) && !isTRUE(p$text_withheld)) return("no paper text")
  NULL
}

# the preprint as a paper object: what repo_file_metadata() reads of it
# (test_paper() gives the table layout; its title "Test Paper" is replaced)
as_paper <- function(id, p) {
  if (is.null(p)) stop("no details for ", id)
  paper <- test_paper(id)
  paper$info$title <- p$title %||% NA_character_
  paper$info$doi <- p$doi
  # (info is a table of one row: the keywords are one cell)
  if (length(p$keywords)) paper$info$keywords <- list(unlist(p$keywords))
  au <- p$authors
  if (length(au)) {
    chr <- function(f) vapply(au, function(x) x[[f]] %||% NA_character_, character(1))
    df <- data.frame(given = chr("given"), family = chr("family"), email = chr("email"),
                     orcid = chr("orcid"), affiliation = chr("affiliation"),
                     corresponding = vapply(au, function(x) isTRUE(x$corresponding), logical(1)))
    df$credit_roles <- lapply(au, function(x) unlist(x$role) %||% character(0))
    paper$author <- df
  }
  # the references, as metacheck's paper object holds them: the list as read
  # (bib), its Crossref matches (bib_match, authors a table per reference),
  # and the references' texts in the paper's text table
  as_table <- function(x) if (length(x))
    jsonlite::fromJSON(jsonlite::toJSON(x, auto_unbox = TRUE, null = "null", na = "null"), simplifyVector = TRUE)
  # a text table with the columns test_paper() gives (paragraph_id,
  # section_id, formatted) and the paper's own text_id: metacheck's
  # text_search() stops without them, and the checks that search the paper's
  # sentences (codebook_check's scale sentences, for one) then find nothing
  # (until 2026-12-13 only text_id and text were given)
  text_table <- function(x) {
    tx <- vapply(x, function(t) t %||% NA_character_, character(1))
    tt <- test_paper(unname(tx))$text
    tt$text_id <- as.integer(names(x))
    tt
  }
  if (length(p$bib)) {
    paper$bib <- as_table(p$bib)
    if (length(p$bib_match)) paper$bib_match <- as_table(p$bib_match)
    rt <- p$ref_text
    if (length(rt)) paper$text <- text_table(rt)
  }
  # the full text, which holds the references' texts under the same text_id
  ft <- p$full_text
  if (length(ft)) paper$text <- text_table(ft)
  paper
}

# the list of files of the preprint's repositories (repo_check's, from
# preprint_papers.py) as a table, NULL without one: with it, each file of the
# crate gets the address it can be downloaded from
file_listing <- function(p) {
  if (!length(p$files)) return(NULL)
  fields <- unique(unlist(lapply(p$files, names)))
  as.data.frame(stats::setNames(lapply(fields, function(f)
    vapply(p$files, function(x) as.character(x[[f]] %||% NA_character_)[1], character(1))), fields))
}

# pCloud's drive cannot always open a file at once (on 8 December 2026,
# hundreds of zips gave "Cannot open zip file" within a few minutes, and
# opened fine later): try again after 30 and 120 seconds
zip_list_retry <- function(zipf, waits = c(30, 120)) {
  for (w in c(waits, NA)) {
    lst <- tryCatch(zip::zip_list(zipf), error = function(e) e)
    if (!inherits(lst, "error")) return(lst)
    if (is.na(w) || !grepl("Cannot open zip file", conditionMessage(lst))) stop(lst)
    Sys.sleep(w)
  }
}

log_cols <- c("id","status", "files", "variables", "seconds", "metacheck", "when", "error")
done <- if (file.exists(log_path)) utils::read.csv(log_path, colClasses = "character") else NULL
already <- if (is.data.frame(done)) done$id[done$status %in% c("written", "written from parts", "written from parts, tasks added", "no repository files", "no files.zip") &
                                              done$metacheck == version &
                                              (if (is.null(since_time)) TRUE else
                                                !is.na(as.POSIXct(done$when)) & as.POSIXct(done$when) >= since_time) &
                                              (if (is.null(tasks_since_time) || !takes_tasks) TRUE else
                                                !is.na(as.POSIXct(done$when)) & as.POSIXct(done$when) >= tasks_since_time)] else
  character(0)
write_log <- function(row) {
  # (by name: row[log_cols] named a field the row lacks NA, and the header,
  # written from the first row, then had columns "NA.", "NA..1", ...)
  row <- as.data.frame(stats::setNames(lapply(log_cols, function(k) row[[k]] %||% NA), log_cols))
  utils::write.table(row, log_path, sep = ",", row.names = FALSE, qmethod = "double",
                     col.names = !file.exists(log_path), append = file.exists(log_path))
}

ids <- sort(list.dirs(root, full.names = FALSE, recursive = FALSE))
# the preprints done already are left out first, so that a restart shares
# out what is left evenly
ids <- setdiff(ids, already)
# CRATE_IDS, when set, is a file with one preprint id per line: only these are done
ids_file <- Sys.getenv("CRATE_IDS")
if (nzchar(ids_file)) ids <- intersect(ids, trimws(readLines(ids_file, warn = FALSE)))
ids <- ids[(seq_along(ids) - 1L) %% workers == worker - 1L]
cat(sprintf("metacheck %s: %d preprints to do (worker %d of %d)\n", version, length(ids), worker, workers))

for (id in ids) {
  # (a details file that cannot be read is logged as the preprint's error below)
  if (tryCatch(licence_pending(paper_details(id)), error = function(e) FALSE)) {
    cat(sprintf("%s waits: the licence of a repository is not looked up yet\n", id))
    next
  }
  t0 <- Sys.time()
  row <- list(id = id, metacheck = version, when = format(Sys.time(), "%Y-%m-%d %H:%M:%S"))
  zipf <- file.path(root, id, "files.zip")
  # a preprint without its details or its text gets no crate; its status says
  # which, and a later run tries it again (see paper_missing())
  missing <- tryCatch(paper_missing(paper_details(id)), error = function(e) NULL)
  if (!is.null(missing) && file.exists(zipf)) {
    row <- c(row, list(status = missing, seconds = 0))
    write_log(row)
    cat(sprintf("%s %s\n", id, missing))
    next
  }
  tmp <- tempfile("crate_"); dir.create(tmp)
  # the crate metacheck wrote in `out`, put in the preprint's folder with its
  # scales' files and its parts; what it describes, for the log
  store <- function(path, out, status) {
    g <- jsonlite::fromJSON(path, simplifyVector = FALSE)[["@graph"]]
    ty <- vapply(g, function(e) paste(unlist(e[["@type"]]), collapse = "+"), "")
    dest <- file.path(out_root, id, "ro-crate-metadata.json")
    dir.create(dirname(dest), recursive = TRUE, showWarnings = FALSE)
    if (!file.copy(path, dest, overwrite = TRUE)) stop("could not write ", dest)
    # each scale's OpenScales definition (openscales/<code>/<code>.osd, from
    # metacheck 0.5.2.39), which the crate lists as its files; those of an
    # earlier run of this preprint go, as the crate no longer lists them
    osd_dest <- file.path(out_root, id, "openscales")
    unlink(osd_dest, recursive = TRUE)
    if (dir.exists(file.path(out, "openscales")) &&
        !all(file.copy(file.path(out, "openscales"), dirname(dest), recursive = TRUE, overwrite = TRUE)))
      stop("could not write ", osd_dest)
    if (file.exists(file.path(out, "parts.rds")) &&
        !file.copy(file.path(out, "parts.rds"), file.path(dirname(dest), "parts.rds"), overwrite = TRUE))
      stop("could not write the parts of ", id)
    id_of <- vapply(g, function(e) as.character(e[["@id"]] %||% ""), "")
    list(status = status, files = sum(grepl("File", ty) & !startsWith(id_of, "openscales/")),
         variables = sum(ty == "PropertyValue"), tasks = sum(grepl("metacheck:Task", ty, fixed = TRUE)))
  }
  res <- tryCatch({
    out <- file.path(tmp, "out")
    dir.create(out)
    had <- if (takes_parts) read_parts(id)
    # the parts go with the crate: metacheck keeps those it does not make itself
    if (!is.null(had) && !file.copy(had$path, file.path(out, "parts.rds"))) had <- NULL
    if (!is.null(had) && checks_current(had$parts)) {
      # the checks are new enough: the crate again from its parts, without the files
      details <- paper_details(id)
      lacks <- function(k) is.null(had$parts[[k]]$value)
      meta_args <- list(output_dir = out, parts = file.path(out, "parts.rds"), checks = FALSE, quiet = TRUE)
      if ("paper" %in% give || lacks("paper")) meta_args$paper <- as_paper(id, details)
      if ("listing" %in% give || lacks("listing")) meta_args$listing <- file_listing(details)
      if ("licence" %in% give || lacks("licence")) meta_args$licence <- licences_of(details)
      # the tasks alone, when the parts do not hold them and the files are there
      repo <- if (!tasks_current(had$parts) && file.exists(zipf)) unpack_files(zipf, tmp, id)
      if (!is.null(repo)) {
        # one preprint may not take more than an hour
        setTimeLimit(elapsed = 3600, transient = TRUE)
        on.exit(setTimeLimit(elapsed = Inf), add = TRUE)
        meta_args <- c(list(repo_dir = repo, tasks = TRUE), meta_args)
      }
      path <- do.call(repo_file_metadata, meta_args)
      setTimeLimit(elapsed = Inf)
      store(path, out, if (is.null(repo)) "written from parts" else "written from parts, tasks added")
    } else if (!file.exists(zipf)) {
      list(status = "no files.zip")
    } else {
      repo <- unpack_files(zipf, tmp, id)
      if (is.null(repo)) {
        list(status = "no repository files")
      } else {
        # one preprint may not take more than an hour
        setTimeLimit(elapsed = 3600, transient = TRUE)
        on.exit(setTimeLimit(elapsed = Inf), add = TRUE)
        details <- paper_details(id)
        meta_args <- list(repo, out, paper = as_paper(id, details),
                          listing = file_listing(details), quiet = TRUE)
        if (takes_licence) meta_args$licence <- licences_of(details)
        # (scale detection is off by default from metacheck 0.5.2.38; the crates
        # of this database describe the scales)
        if ("scales" %in% names(formals(repo_file_metadata))) meta_args$scales <- TRUE
        # the experimental tasks in the trial-level files
        if (takes_tasks) meta_args$tasks <- TRUE
        if (takes_parts) meta_args$parts <- file.path(out, "parts.rds")
        path <- do.call(repo_file_metadata, meta_args)
        setTimeLimit(elapsed = Inf)
        store(path, out, "written")
      }
    }
  }, error = function(e) list(status = "error", error = gsub("[\r\n]+", " ", conditionMessage(e))))
  setTimeLimit(elapsed = Inf)
  unlink(tmp, recursive = TRUE)
  row <- c(row, res, list(seconds = round(as.numeric(Sys.time() - t0, units = "secs"), 1)))
  write_log(row)
  withheld <- isTRUE(tryCatch(paper_details(id)$text_withheld, error = function(e) FALSE))
  cat(sprintf("%s %s %s files, %s variables, %s tasks, %.0f s%s%s\n", id, row$status, row$files %||% "-",
              row$variables %||% "-", row$tasks %||% "-", row$seconds, if (!is.null(row$error)) paste0(": ", row$error) else "",
              if (withheld) " (paper text withheld by its licence)" else ""))
}
