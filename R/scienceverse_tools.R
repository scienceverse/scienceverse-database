# scienceverse_tools.R -- send papers to metacheck's SURF server, slowly work
# through a corpus, run the language-model checks in a second pass on the GPU,
# and search the Scienceverse Database, from R
#
# One file of plain functions, not a package: load it with
#   source("https://raw.githubusercontent.com/scienceverse/scienceverse-database/main/R/scienceverse_tools.R")
# or from your clone of this repository. They do what the report sites
# (psyarxiv_metacheck and the others, scripts/update.py and scripts/rerun.py)
# do, in a form you can use for any set of papers.
#
#   Server        sv_health(), sv_modules(), sv_free()
#                 sv_send(x, ...) -> a job id; sv_status(id), sv_wait(id),
#                 sv_result(id), sv_files(id, path), sv_rocrate(id, path)
#                 sv_check(x, ...)           send, wait, and give the result
#   Queue         sv_queue(papers, dir, ...)  every paper once, a few at a time,
#                                             only when the server has room;
#                                             start it again to continue
#                 sv_queue_corpus(name, ...)  the same for a corpus of
#                                             scienceverse/papers (papers_load())
#                 sv_queue_status(dir), sv_results(dir)
#   Second pass   sv_llm_pass(papers, dir, ...)  power and ethics_check on this
#                                                computer, with the GPU's model
#   GPU           sv_gpu()   loads bus_factor's surf_gpu.R: gpu_status(),
#                            gpu_start(), gpu_connect(), gpu_stop()
#   Search        sv_sql(sql), sv_search(q, what), sv_study(id),
#                 sv_studies_using(package), sv_studies_measuring(words),
#                 sv_studies_citing(doi)
#
# The server and the search API are public and need no key. Your own keys
# stay in your .Renviron: they are only sent when you ask (use_my_keys =
# TRUE: OSF_PAT and GITHUB_PAT, for that job only, so the job's requests
# count against your account and not the server's). Never put a key in this
# file. Settings, with their defaults:
#   METACHECK_SERVER_URL   https://metacheckserve.metacheck.src.surf-hosted.nl/api
#   SCIENCEVERSE_API_URL   https://metacheckserve.metacheck.src.surf-hosted.nl/scienceverse-api
#   SURF_GPU_R             bus_factor's surf_gpu.R (see sv_gpu())
#
# Needs the R packages httr2 and jsonlite (both come with metacheck), and
# metacheck itself to send paper objects (it writes them as bibr JSON) and
# for the second pass.

# ── Settings ──────────────────────────────────────────────────────────────────
.sv_server <- function() {
  sub("/+$", "", Sys.getenv("METACHECK_SERVER_URL",
                            "https://metacheckserve.metacheck.src.surf-hosted.nl/api"))
}

.sv_api <- function() {
  sub("/+$", "", Sys.getenv("SCIENCEVERSE_API_URL",
                            "https://metacheckserve.metacheck.src.surf-hosted.nl/scienceverse-api"))
}

# the checks that ask a language model: on the server they use its small
# model, so sv_queue() leaves them out by default and sv_llm_pass() runs them
# here with the GPU's model
SV_LLM_MODULES <- c("power", "ethics_check")

.sv_req <- function(url, timeout = 60) {
  httr2::request(url) |>
    httr2::req_user_agent("scienceverse_tools.R") |>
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
#' The server's state: jobs_running, jobs_waiting, metacheck_version,
#' run_code (whether it can run code), llm, key_problems, workers
sv_health <- function() .sv_get("/health", timeout = 20)

#' The modules the server allows (`allowed`) and runs when none are named
#' (`default`)
sv_modules <- function() {
  m <- .sv_get("/modules")
  list(allowed = unlist(m$allowed), default = unlist(m$default))
}

#' TRUE when the server answers, runs fewer than `busy` jobs, and has none
#' waiting: then a job of ours does not make anyone else wait (the report
#' sites send under the same rule, with busy = 3)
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

#' A job's state: status ("queued", "running", "done", "failed"), error,
#' and what it kept (files, rocrate)
sv_status <- function(id) .sv_get(paste0("/jobs/", id))

#' A finished job's result (a list, from the JSON); with as_text = TRUE the
#' JSON itself, to save as it is
sv_result <- function(id, as_text = FALSE) {
  resp <- httr2::req_perform(.sv_req(paste0(.sv_server(), "/jobs/", id, "/result"), 300))
  if (as_text) {
    if (httr2::resp_status(resp) != 200) stop("No result for job ", id, call. = FALSE)
    return(httr2::resp_body_string(resp))
  }
  .sv_json(resp, paste("The result of job", id))
}

#' Wait until a job is done or failed (or `minutes` have passed); returns
#' its last status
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

#' The .zip of what a job with keep_files downloaded, and the folders its code
#' ran in
sv_files <- function(id, path = paste0(id, "_files.zip")) .sv_download(id, "files", path)

#' The .zip of a job with rocrate: ro-crate-metadata.json, the scales, parts.rds
sv_rocrate <- function(id, path = paste0(id, "_rocrate.zip")) .sv_download(id, "rocrate", path)

#' Send one paper, wait, and give the result (a list), or stop with the
#' server's error
sv_check <- function(x = NULL, ..., minutes = 90) {
  id <- sv_send(x, ...)
  message("Job ", id)
  st <- sv_wait(id, minutes)
  if (identical(st$status, "failed")) stop("The job failed: ", st$error %||% "no reason given", call. = FALSE)
  if (!identical(st$status, "done")) stop("Job ", id, " is still ", st$status, call. = FALSE)
  sv_result(id)
}

# ── Queue ─────────────────────────────────────────────────────────────────────
# A queue is a folder: results/<id>.json (the server's result, as it is),
# log.csv (one line per job: id, job, status, sent, ended, error,
# metacheck_version) and running.csv (the jobs still on the server). A paper
# with a result, or that failed (unless retry_failed), is not sent again, so
# a stopped queue continues where it was when you start it again, and a job
# that was still running is picked up again (the server keeps a result one
# hour).

.sv_ids <- function(papers) {
  ids <- if (is.character(papers)) tools::file_path_sans_ext(basename(papers))
         else names(papers) %||% vapply(papers, function(p) p$id %||% NA_character_, "")
  if (anyNA(ids) || any(!nzchar(ids))) stop("Every paper needs a name or id", call. = FALSE)
  ids <- gsub("[^A-Za-z0-9._-]+", "_", ids)
  if (anyDuplicated(ids)) stop("Two papers have the same id: ", ids[duplicated(ids)][1], call. = FALSE)
  ids
}

.sv_log_read <- function(dir) {
  f <- file.path(dir, "log.csv")
  if (!file.exists(f)) {
    return(data.frame(id = character(), job = character(), status = character(),
                      sent = character(), ended = character(), error = character(),
                      metacheck_version = character()))
  }
  utils::read.csv(f, colClasses = "character")
}

.sv_log_add <- function(dir, row) {
  f <- file.path(dir, "log.csv")
  utils::write.table(as.data.frame(row), f, sep = ",", row.names = FALSE,
                     col.names = !file.exists(f), append = file.exists(f), qmethod = "double")
}

.sv_running_save <- function(dir, running) {
  f <- file.path(dir, "running.csv")
  if (!length(running)) return(invisible(unlink(f)))
  utils::write.csv(data.frame(id = names(running), job = unlist(running)), f, row.names = FALSE)
}

#' Send every paper to the server once, slowly: at most `places` of ours at a
#' time, and only when the server runs fewer than `busy` jobs and has none
#' waiting, so the report sites and the website's visitors go first
#'
#' @param papers a paperlist (or a list of papers), or the paths of files
#' @param dir the queue's folder
#' @param modules the modules; NULL for the server's default without the
#'   language-model checks (SV_LLM_MODULES; run them with sv_llm_pass()), or
#'   with them when skip_llm = FALSE
#' @param stop_at stop sending at this time (POSIXct), and wait for the jobs
#'   still running; NULL to go on until every paper has been sent
#' @param rest seconds between two jobs of ours
#' @param retry_failed TRUE to send papers whose job failed again
#' @param ... more arguments for sv_send(), such as run_code = TRUE,
#'   rocrate = TRUE, use_my_keys = TRUE
#' @returns sv_queue_status(dir), invisibly
sv_queue <- function(papers, dir, modules = NULL, skip_llm = TRUE, places = 1,
                     busy = 2, rest = 60, stop_at = NULL, minutes = 120,
                     retry_failed = FALSE, ...) {
  dir.create(file.path(dir, "results"), recursive = TRUE, showWarnings = FALSE)
  if (is.null(modules)) {
    modules <- sv_modules()$default
    if (skip_llm) modules <- setdiff(modules, SV_LLM_MODULES)
  }
  ids <- .sv_ids(papers)
  names(ids) <- ids
  log <- .sv_log_read(dir)
  done <- sub("\\.json$", "", list.files(file.path(dir, "results"), pattern = "\\.json$"))
  failed <- if (retry_failed) character() else log$id[log$status == "failed"]
  running <- list()
  rf <- file.path(dir, "running.csv")
  if (file.exists(rf)) {
    r <- utils::read.csv(rf, colClasses = "character")
    running <- stats::setNames(as.list(r$job), r$id)
  }
  todo <- setdiff(ids, c(done, failed, names(running)))
  sent_at <- list()
  last_sent <- Sys.time() - rest
  message(length(todo), " to send, ", length(running), " still on the server, ",
          length(done), " done, ", length(failed), " failed before")
  on.exit(.sv_running_save(dir, running), add = TRUE)

  while (length(todo) || length(running)) {
    # the jobs on the server
    for (id in names(running)) {
      st <- tryCatch(sv_status(running[[id]]), error = function(e) list(status = "unknown", error = conditionMessage(e)))
      gone <- identical(st$status, "unknown") && grepl("HTTP 404", st$error %||% "")
      if (st$status %in% c("done", "failed") || gone) {
        res <- if (identical(st$status, "done")) tryCatch(sv_result(running[[id]], as_text = TRUE), error = function(e) NULL)
        if (!is.null(res)) writeLines(res, file.path(dir, "results", paste0(id, ".json")), useBytes = TRUE)
        status <- if (!is.null(res)) "done" else "failed"
        err <- if (gone) "the server no longer has the job (over an hour old)"
               else if (is.null(res)) st$error %||% "no result" else ""
        version <- if (!is.null(res)) tryCatch(jsonlite::fromJSON(res)$metacheck_version, error = function(e) "") else ""
        .sv_log_add(dir, list(id = id, job = running[[id]], status = status,
                              sent = format(sent_at[[id]] %||% NA), ended = format(Sys.time()),
                              error = substr(gsub("[\r\n]+", " ", err), 1, 500),
                              metacheck_version = version %||% ""))
        message(format(Sys.time(), "%H:%M"), " ", id, ": ", status, if (nzchar(err)) paste0(" (", substr(err, 1, 120), ")"))
        running[[id]] <- NULL
        .sv_running_save(dir, running)
      } else if (!is.null(sent_at[[id]]) && difftime(Sys.time(), sent_at[[id]], units = "mins") > minutes) {
        message(id, ": still ", st$status, " after ", minutes, " minutes; waiting for it")
        sent_at[[id]] <- Sys.time()
      }
    }
    # one more, when there is room
    may_send <- length(todo) && length(running) < places &&
      (is.null(stop_at) || Sys.time() < stop_at) &&
      difftime(Sys.time(), last_sent, units = "secs") >= rest && sv_free(busy)
    if (may_send) {
      id <- todo[1]
      x <- papers[[match(id, ids)]]
      job <- tryCatch(sv_send(x, modules = modules, ...), error = function(e) e)
      todo <- todo[-1]
      if (inherits(job, "error")) {
        .sv_log_add(dir, list(id = id, job = "", status = "failed", sent = format(Sys.time()),
                              ended = format(Sys.time()), error = substr(conditionMessage(job), 1, 500),
                              metacheck_version = ""))
        message(id, ": not sent (", substr(conditionMessage(job), 1, 120), ")")
      } else {
        running[[id]] <- job
        sent_at[[id]] <- last_sent <- Sys.time()
        .sv_running_save(dir, running)
        message(format(Sys.time(), "%H:%M"), " ", id, ": sent (job ", job, "), ", length(todo), " to go")
      }
    }
    if (!length(running) && length(todo) && !is.null(stop_at) && Sys.time() >= stop_at) break
    if (length(todo) || length(running)) Sys.sleep(15)
  }
  invisible(sv_queue_status(dir))
}

#' Send a corpus of scienceverse/papers (or papers_private) through the
#' server: papers_load(name, repo, cache = TRUE), then sv_queue(); the queue's
#' folder is corpus_runs/<name> unless you give one
sv_queue_corpus <- function(name, dir = file.path("corpus_runs", name),
                            repo = "scienceverse/papers", ...) {
  papers <- metacheck::papers_load(name, repo = repo, cache = TRUE)
  sv_queue(papers, dir, ...)
}

#' How far a queue is: the numbers done, failed and still on the server, and
#' the last errors
sv_queue_status <- function(dir) {
  log <- .sv_log_read(dir)
  last <- log[!duplicated(log$id, fromLast = TRUE), , drop = FALSE]
  rf <- file.path(dir, "running.csv")
  out <- list(done = length(list.files(file.path(dir, "results"), pattern = "\\.json$")),
              failed = sum(last$status == "failed" &
                             !file.exists(file.path(dir, "results", paste0(last$id, ".json")))),
              on_server = if (file.exists(rf)) nrow(utils::read.csv(rf)) else 0L,
              last_errors = utils::tail(last[last$status == "failed", c("id", "error")], 5))
  out
}

#' The results of a queue as one table: one row per paper and module, with
#' its traffic light and summary; `tables = TRUE` adds each module's table
#' (a list column)
sv_results <- function(dir, tables = FALSE) {
  files <- list.files(file.path(dir, "results"), pattern = "\\.json$", full.names = TRUE)
  rows <- lapply(files, function(f) {
    r <- jsonlite::fromJSON(f, simplifyVector = FALSE)
    if (!length(r$modules)) return(NULL)
    d <- data.frame(
      id = sub("\\.json$", "", basename(f)),
      module = vapply(r$modules, function(m) m$module %||% NA_character_, ""),
      traffic_light = vapply(r$modules, function(m) as.character(m$traffic_light %||% NA), ""),
      summary_text = vapply(r$modules, function(m) paste(unlist(m$summary_text), collapse = " "), ""),
      metacheck_version = r$metacheck_version %||% NA_character_)
    if (tables) d$table <- lapply(r$modules, function(m) m$table)
    d
  })
  do.call(rbind, rows)
}

# ── Second pass: the language-model checks on the GPU ────────────────────────
#' Run the checks that ask a language model on this computer, with the model
#' on the SURF GPU, for papers whose other checks the server ran
#'
#' Start the GPU first: sv_gpu(); gpu_start(); gpu_connect() (that sets
#' OLLAMA_BASE_URL and metacheck's model), and gpu_stop() when done: the GPU
#' costs 24 GPU-hours a day while it runs. Results are saved as
#' <dir>/llm/<id>.json, and a paper that has one is skipped.
#'
#' @param papers a paperlist (or list of papers)
#' @param dir a folder, usually the queue's
#' @param modules the checks
#' @param model the model, as metacheck's llm_model() names it
sv_llm_pass <- function(papers, dir, modules = SV_LLM_MODULES,
                        model = Sys.getenv("SV_LLM_MODEL", "ollama/gpt-oss:120b-capped")) {
  if (!nzchar(Sys.getenv("OLLAMA_BASE_URL"))) {
    stop("No language model server: run sv_gpu(); gpu_start(); gpu_connect() first", call. = FALSE)
  }
  out <- file.path(dir, "llm")
  dir.create(out, recursive = TRUE, showWarnings = FALSE)
  ids <- .sv_ids(papers)
  metacheck::llm_model(model)
  metacheck::llm_max_calls(5000L)
  on.exit(metacheck::llm_use(FALSE), add = TRUE)
  for (i in seq_along(ids)) {
    f <- file.path(out, paste0(ids[i], ".json"))
    if (file.exists(f)) next
    started <- Sys.time()
    res <- lapply(modules, function(m) {
      metacheck::llm_use(TRUE)
      r <- tryCatch(metacheck::module_run(papers[[i]], m), error = function(e) e)
      if (inherits(r, "error")) {
        return(list(module = m, traffic_light = "fail", summary_text = conditionMessage(r)))
      }
      list(module = m, title = r$title, traffic_light = r$traffic_light,
           summary_text = r$summary_text, table = r$table, summary_table = r$summary_table)
    })
    writeLines(jsonlite::toJSON(list(model = model, modules = res,
                                     metacheck_version = as.character(utils::packageVersion("metacheck"))),
                                auto_unbox = TRUE, null = "null", na = "null", digits = NA),
               f, useBytes = TRUE)
    message(format(Sys.time(), "%H:%M"), " ", ids[i], " (", i, "/", length(ids), ", ",
            round(as.numeric(difftime(Sys.time(), started, units = "secs"))), " s)")
  }
  invisible(out)
}

# ── GPU ───────────────────────────────────────────────────────────────────────
#' Load bus_factor's surf_gpu.R, which starts and pauses the SURF GPU
#' workspace and opens the tunnel to its Ollama: gpu_status(), gpu_start(),
#' gpu_connect(), gpu_stop(). It needs SRC_API_KEY in your .Renviron and an
#' SSH key in your SRAM profile (see gpu.md in scienceverse/bus_factor).
sv_gpu <- function(path = Sys.getenv("SURF_GPU_R", file.path(
  Sys.getenv("USERPROFILE", "~"), "OneDrive - TU Eindhoven", "git_repos", "bus_factor", "surf_gpu.R"))) {
  if (!file.exists(path)) {
    stop("No surf_gpu.R at ", path, ": clone scienceverse/bus_factor and set SURF_GPU_R ",
         "to its surf_gpu.R", call. = FALSE)
  }
  sys.source(path, envir = globalenv())
  message("Loaded gpu_status(), gpu_start(), gpu_connect(), gpu_stop()")
}

# ── Search the Scienceverse Database ─────────────────────────────────────────
# The database's tables are described in scripts/build_api_db.py; metacheck
# (0.6.0.11 and later) has the same searches as scienceverse_search(),
# scienceverse_table() and scienceverse_sql(). These work with any metacheck,
# and add a few questions we often ask.

#' Any read-only SQL query; `params` fills :name in the query. At most 1000
#' rows, and the server stops a query after 5 seconds.
sv_sql <- function(sql, params = list()) {
  req <- .sv_req(paste0(.sv_api(), "/scienceverse/-/query.json"), 120)
  req <- do.call(httr2::req_url_query, c(list(req, sql = sql, `_shape` = "objects"), params))
  body <- .sv_json(httr2::req_perform(req), "The search API")
  if (isFALSE(body$ok)) stop("The search API: ", body$error, call. = FALSE)
  if (isTRUE(body$truncated)) warning("Only the first ", length(body$rows), " rows", call. = FALSE)
  .sv_df(body$rows)
}

.sv_df <- function(rows) {
  if (!length(rows)) return(data.frame())
  cols <- unique(unlist(lapply(rows, names)))
  as.data.frame(stats::setNames(lapply(cols, function(k) {
    v <- lapply(rows, function(r) r[[k]] %||% NA)
    if (all(vapply(v, function(x) is.numeric(x) || (length(x) == 1 && is.na(x)), TRUE))) unlist(v)
    else vapply(v, function(x) paste(as.character(x), collapse = "; "), "")
  }), cols), check.names = FALSE)
}

#' The search the website does: "variables", "scales", "studies", "code" or
#' "references"; `q` is words, a prefix (anx*) or a phrase ("strongly agree").
#' At most 1000 results, best first.
sv_search <- function(q, what = c("variables", "scales", "studies", "code", "references")) {
  what <- match.arg(what)
  req <- .sv_req(paste0(.sv_api(), "/scienceverse/search_", what, ".json"), 120) |>
    httr2::req_url_query(q = q, `_shape` = "objects")
  body <- .sv_json(httr2::req_perform(req), "The search API")
  .sv_df(body$rows)
}

#' Everything about one study, as a list of tables: study, authors, files,
#' variables, scales, code_files, references. `id` as on the site, such as
#' "psyarxiv-egra2_v3"
sv_study <- function(id) {
  q <- function(table, cols = "*") {
    sv_sql(paste0("select ", cols, " from ", table, " where study_id = :id"), list(id = id))
  }
  list(study = q("studies"), authors = q("authors"), files = q("files"),
       variables = q("variables"), scales = q("scales"), code_files = q("code_files"),
       references = q("study_references"))
}

#' The studies whose code loads an R or Python package
sv_studies_using <- function(package) {
  d <- sv_sql("select study_id, title, doi, packages from studies where packages like :p order by study_id",
              list(p = paste0("%", package, "%")))
  if (!nrow(d)) return(d)
  # the whole name, not part of another (lme4 is not lme4breeze)
  keep <- vapply(strsplit(d$packages, "[^A-Za-z0-9._]+"), function(p) package %in% p, TRUE)
  d[keep, , drop = FALSE]
}

#' The studies with a variable whose name, label or question matches `words`
#' (full-text search; prefix* and "phrases" work), with the number of such
#' variables
sv_studies_measuring <- function(words) {
  sv_sql(paste("select v.study_id, s.title, count(*) as n_variables,",
               "group_concat(distinct v.name) as variables",
               "from variables v join studies s on s.study_id = v.study_id",
               "where v.variable_id in (select rowid from variables_fts where variables_fts match :q)",
               "group by v.study_id order by n_variables desc"),
         list(q = words))
}

#' The studies whose paper cites a work, by its DOI
sv_studies_citing <- function(doi) {
  doi <- tolower(sub("^https?://(dx\\.)?doi\\.org/", "", doi))
  sv_sql(paste("select r.study_id, s.title, s.doi from study_references r",
               "join studies s on s.study_id = r.study_id",
               "where lower(r.doi) = :doi order by r.study_id"),
         list(doi = doi))
}

`%||%` <- function(a, b) if (is.null(a)) b else a
