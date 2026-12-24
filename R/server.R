# The SURF server: send a paper, follow its job, and fetch what it made.
# The server is public and needs no key. Settings, with their defaults:
#   METACHECK_SERVER_URL   https://metacheckserve.metacheck.src.surf-hosted.nl/api
#   SCIENCEVERSE_API_URL   https://metacheckserve.metacheck.src.surf-hosted.nl/scienceverse-api

# ── Settings ──────────────────────────────────────────────────────────────────
.sv_server <- function() {
  sub("/+$", "", Sys.getenv("METACHECK_SERVER_URL",
                            "https://metacheckserve.metacheck.src.surf-hosted.nl/api"))
}

.sv_api <- function() {
  sub("/+$", "", Sys.getenv("SCIENCEVERSE_API_URL",
                            "https://metacheckserve.metacheck.src.surf-hosted.nl/scienceverse-api"))
}

.sv_req <- function(url, timeout = 60) {
  httr2::request(url) |>
    httr2::req_user_agent("scienceversedb") |>
    httr2::req_timeout(timeout) |>
    httr2::req_retry(max_tries = 4, retry_on_failure = TRUE, backoff = \(i) 15 * i,
                     is_transient = \(r) httr2::resp_status(r) %in% c(429, 502, 503, 504)) |>
    httr2::req_error(is_error = \(r) FALSE)
}

.sv_json <- function(resp, what) {
  txt <- httr2::resp_body_string(resp)
  if (httr2::resp_status(resp) %/% 100 != 2) {        # a new job is 202
    stop(what, ": HTTP ", httr2::resp_status(resp), " ", substr(txt, 1, 300), call. = FALSE)
  }
  jsonlite::fromJSON(txt, simplifyVector = FALSE)
}

.sv_get <- function(path, timeout = 60) {
  .sv_json(httr2::req_perform(.sv_req(paste0(.sv_server(), path), timeout)),
           paste("The server", path))
}

# ── Server ────────────────────────────────────────────────────────────────────
#' The server's state
#'
#' @returns a list: status, jobs_running, jobs_waiting, metacheck_version,
#'   run_code (whether it can run code), llm, key_problems, workers
#' @export
sv_health <- function() .sv_get("/health", timeout = 20)

#' The modules the server runs
#'
#' @returns a list: `allowed`, the modules the server allows, and `default`,
#'   those it runs when none are named
#' @export
sv_modules <- function() {
  m <- .sv_get("/modules")
  list(allowed = unlist(m$allowed), default = unlist(m$default))
}

#' Whether the server has room for a job of ours
#'
#' TRUE when the server answers, runs fewer than `busy` jobs, and has none
#' waiting: then a job of ours does not make anyone else wait (the report
#' sites send under the same rule, with busy = 3).
#'
#' @param busy the number of running jobs at which the server counts as busy
#' @returns TRUE or FALSE
#' @export
sv_free <- function(busy = 2) {
  h <- tryCatch(sv_health(), error = function(e) NULL)
  !is.null(h) && identical(h$status, "ok") && !isTRUE(h$draining) &&
    (h$jobs_running %||% 0) < busy && (h$jobs_waiting %||% 0) == 0
}

#' Send one paper to the server; returns the job's id
#'
#' @param x a metacheck paper object (sent as bibr JSON, as converted: the
#'   server does not convert it again), the path of a file (PDF, Word, XML,
#'   bibr JSON; for kind = "repocheck" a .zip), or NULL with `psyarxiv`,
#'   `paper_url` or `url`
#' @param kind "check" (the results as JSON), "report" (an HTML page),
#'   "convert" or "repocheck"
#' @param modules module names (see sv_modules()); NULL for the server's default
#' @param run_code TRUE to fetch the paper's repositories, run their code in
#'   the sandbox and compare it with the paper (the reproducibility check)
#' @param report,paper TRUE to add the HTML report, or the paper as converted,
#'   to a check's result
#' @param crossref TRUE to let bibr complete the references through Crossref
#'   (for a PDF)
#' @param keep_files,rocrate TRUE (with run_code) to keep what the checks
#'   downloaded as a .zip (sv_files()), or to describe it as an RO-Crate
#'   (sv_rocrate()); the server keeps both one hour
#' @param downloaded the files.zip of an earlier job with keep_files, whose
#'   files the server uses instead of fetching them again
#' @param use_my_keys TRUE to send your OSF_PAT and GITHUB_PAT (from your
#'   .Renviron) for this job only
#' @param ... more fields of POST /jobs, such as psyarxiv = "egra2_v3",
#'   paper_url = "https://...", url = (a repository, for repocheck),
#'   rocrate_name, report_type = "checklist"
#' @export
sv_send <- function(x = NULL, kind = "check", modules = NULL, run_code = FALSE,
                    report = FALSE, paper = FALSE, crossref = FALSE,
                    keep_files = FALSE, rocrate = FALSE, downloaded = NULL,
                    use_my_keys = FALSE, ...) {
  tf <- function(v) if (isTRUE(v)) "true" else "false"
  fields <- list(kind = kind, run_code = tf(run_code), report = tf(report),
                 paper = tf(paper), crossref = tf(crossref))
  if (length(modules)) fields$modules <- paste(modules, collapse = ",")
  if (isTRUE(keep_files)) fields$keep_files <- "true"
  if (isTRUE(rocrate)) fields$rocrate <- "true"
  fields <- c(fields, lapply(list(...), as.character))
  if (isTRUE(use_my_keys)) {
    keys <- c(key_osf = "OSF_PAT", key_github = "GITHUB_PAT")
    for (k in names(keys)) if (nzchar(Sys.getenv(keys[[k]]))) fields[[k]] <- Sys.getenv(keys[[k]])
  }
  if (inherits(x, "scivrs_paper")) {
    path <- tempfile(fileext = ".json")
    on.exit(unlink(path), add = TRUE)
    metacheck::write_bibr_jsonl(x, path, compress = FALSE)
    fields$file <- curl::form_file(path, type = "application/json")
  } else if (is.character(x) && length(x) == 1) {
    if (!file.exists(x)) stop("No file ", x, call. = FALSE)
    fields$file <- curl::form_file(x)
  } else if (!is.null(x)) {
    stop("x must be one paper or one file; for many, use sv_queue()", call. = FALSE)
  }
  if (!is.null(downloaded)) fields$downloaded <- curl::form_file(downloaded, type = "application/zip")
  req <- .sv_req(paste0(.sv_server(), "/jobs"), timeout = 300) |>
    httr2::req_retry(max_tries = 1)            # never send the same job twice
  req <- do.call(httr2::req_body_multipart, c(list(req), fields))
  job <- .sv_json(httr2::req_perform(req), "The server refused the job")
  job$id
}

#' A job's state
#'
#' @param id the job's id (from sv_send())
#' @returns a list: status ("queued", "running", "done", "failed"), error,
#'   and what the job kept (files, rocrate)
#' @export
sv_status <- function(id) .sv_get(paste0("/jobs/", id))

#' A finished job's result
#'
#' @param id the job's id (from sv_send())
#' @param as_text TRUE to give the JSON itself, to save as it is
#' @returns the result as a list (from the JSON), or the JSON as text
#' @export
sv_result <- function(id, as_text = FALSE) {
  resp <- httr2::req_perform(.sv_req(paste0(.sv_server(), "/jobs/", id, "/result"), 300))
  if (as_text) {
    if (httr2::resp_status(resp) != 200) stop("No result for job ", id, call. = FALSE)
    return(httr2::resp_body_string(resp))
  }
  .sv_json(resp, paste("The result of job", id))
}

#' Wait until a job is done or failed
#'
#' @param id the job's id (from sv_send())
#' @param minutes stop waiting after this many minutes
#' @param every seconds between two looks at the job
#' @returns the job's last status (see sv_status())
#' @export
sv_wait <- function(id, minutes = 90, every = 15) {
  end <- Sys.time() + minutes * 60
  repeat {
    st <- sv_status(id)
    if (st$status %in% c("done", "failed") || Sys.time() > end) return(st)
    Sys.sleep(every)
  }
}

.sv_download <- function(id, what, path) {
  resp <- httr2::req_perform(.sv_req(paste0(.sv_server(), "/jobs/", id, "/", what), 900),
                             path = path)
  if (httr2::resp_status(resp) != 200) {
    unlink(path)
    stop("No ", what, " for job ", id, " (HTTP ", httr2::resp_status(resp), ")", call. = FALSE)
  }
  invisible(path)
}

#' Download the files a job kept
#'
#' The .zip of what a job with keep_files downloaded, and the folders its code
#' ran in.
#'
#' @param id the job's id (from sv_send())
#' @param path the file to save the .zip as
#' @returns `path`, invisibly
#' @export
sv_files <- function(id, path = paste0(id, "_files.zip")) .sv_download(id, "files", path)

#' Download a job's RO-Crate
#'
#' The .zip of a job with rocrate: ro-crate-metadata.json, the scales and
#' parts.rds.
#'
#' @param id the job's id (from sv_send())
#' @param path the file to save the .zip as
#' @returns `path`, invisibly
#' @export
sv_rocrate <- function(id, path = paste0(id, "_rocrate.zip")) .sv_download(id, "rocrate", path)

#' Send one paper, wait, and give the result
#'
#' Stops with the server's error when the job fails.
#'
#' @param x a paper object or the path of a file (see sv_send())
#' @param ... more arguments for sv_send(), such as modules or run_code
#' @param minutes stop waiting after this many minutes
#' @returns the result as a list (see sv_result())
#' @export
sv_check <- function(x = NULL, ..., minutes = 90) {
  id <- sv_send(x, ...)
  message("Job ", id)
  st <- sv_wait(id, minutes)
  if (identical(st$status, "failed")) stop("The job failed: ", st$error %||% "no reason given", call. = FALSE)
  if (!identical(st$status, "done")) stop("Job ", id, " is still ", st$status, call. = FALSE)
  sv_result(id)
}
