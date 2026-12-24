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

#' Send every paper to the server once, slowly
#'
#' At most `places` of ours at a time, and only when the server runs fewer
#' than `busy` jobs and has none waiting, so the report sites and the
#' website's visitors go first.
#'
#' @param papers a paperlist (or a list of papers), or the paths of files
#' @param dir the queue's folder
#' @param modules the modules; NULL for the server's default without the
#'   language-model checks (SV_LLM_MODULES; run them with sv_llm_pass()), or
#'   with them when skip_llm = FALSE
#' @param skip_llm with modules = NULL: TRUE to leave out the language-model
#'   checks
#' @param places at most this many of our jobs on the server at a time
#' @param busy send only when the server runs fewer than this many jobs (see
#'   sv_free())
#' @param minutes after this many minutes, say that a job is still running
#'   (the queue keeps waiting for it)
#' @param stop_at stop sending at this time (POSIXct), and wait for the jobs
#'   still running; NULL to go on until every paper has been sent
#' @param rest seconds between two jobs of ours
#' @param retry_failed TRUE to send papers whose job failed again
#' @param ... more arguments for sv_send(), such as run_code = TRUE,
#'   rocrate = TRUE, use_my_keys = TRUE
#' @returns sv_queue_status(dir), invisibly
#' @export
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

#' Send a corpus of scienceverse/papers through the server
#'
#' Loads the corpus with metacheck's papers_load(name, repo, cache = TRUE),
#' then runs sv_queue().
#'
#' @param name the corpus's name
#' @param dir the queue's folder
#' @param repo the repository of the corpus (scienceverse/papers or
#'   scienceverse/papers_private)
#' @param ... more arguments for sv_queue()
#' @returns sv_queue_status(dir), invisibly
#' @export
sv_queue_corpus <- function(name, dir = file.path("corpus_runs", name),
                            repo = "scienceverse/papers", ...) {
  papers <- metacheck::papers_load(name, repo = repo, cache = TRUE)
  sv_queue(papers, dir, ...)
}

#' How far a queue is
#'
#' @param dir the queue's folder
#' @returns a list: the numbers done, failed and still on the server, and the
#'   last errors
#' @export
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

#' The results of a queue as one table
#'
#' @param dir the queue's folder
#' @param tables TRUE to add each module's table (a list column)
#' @returns a data frame, one row per paper and module, with its traffic light
#'   and summary
#' @export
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
