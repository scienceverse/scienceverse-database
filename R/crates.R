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
#' @export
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
#' @export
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
#' @export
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
