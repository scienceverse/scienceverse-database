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
#' @export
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
#' @export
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
#' @export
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
