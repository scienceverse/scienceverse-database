# Run a corpus of scienceverse/papers through the metacheck SURF server, and
# store each paper's report, RO-Crate, files, code and result in the
# Scienceverse Database's folder on pCloud.
#
# Each paper is sent to the server's web interface (POST /api/jobs) as a check
# with the report (report=true, the checklist report), the modules the
# preprint report sites use, and database=true, so the server itself stores
# results.json.gz, report.html, files.zip, code.jsonl.gz, parts.rds,
# openscales/ and ro-crate-metadata.json in
# Applications/metacheck/metacheck_downloads/<site>/<id>/ on pCloud
# (scienceverse/surf-research-cloud, issue 63). The authors' code is not run.
# The database's nightly build then reads the crates from there.
#
# The papers come from metacheck::papers_load(): the publisher's XML version
# of the corpus when it has the paper, else the version read from the PDF.
# Each is sent as the paper's JSON (metacheck::paper_write(), bibr's format),
# so the server does not convert anything. <id> is the DOI without its
# prefix (10.5334/joc.3 gives joc.3).
#
# At most PLACES papers are on the server at a time, so the preprint sites
# and visitors keep places. Each paper's outcome is saved, as it ends, in
# <state>/<id>.json (the server's last status: done or failed, the crate, the
# files, what was stored, or the error), and a line goes to <state>/log.txt.
# A paper with a saved outcome is skipped when the script runs again; delete
# its file to send it again.
#
# Usage:
#   Rscript scripts/server_corpus.R <site> <corpus> [<fallback corpus>] [--state DIR] [--places 2] [--only N]
#   Rscript scripts/server_corpus.R joc joc_xml_publisher joc --state E:/server_runs/joc
# --only N sends only the first N papers that have no saved outcome (a test).

`%||%` <- function(a, b) if (is.null(a) || length(a) == 0) b else a

args <- commandArgs(trailingOnly = TRUE)
opt <- function(name, default) {
  i <- match(name, args)
  if (is.na(i)) default else args[[i + 1]]
}
flags <- which(startsWith(args, "--"))
plain <- args[setdiff(seq_along(args), c(flags, flags + 1))]
if (length(plain) < 2) stop("usage: server_corpus.R <site> <corpus> [<fallback corpus>] [--state DIR] [--places 2] [--only N]")
SITE <- plain[[1]]
CORPORA <- plain[-1]
STATE <- opt("--state", file.path("server_runs", SITE))
PLACES <- as.integer(opt("--places", "2"))
ONLY <- as.integer(opt("--only", NA))
if (!grepl("^[A-Za-z0-9_]{1,50}$", SITE)) stop("the site is letters, digits and _ only")

SERVER <- Sys.getenv("METACHECK_SERVER", "https://metacheckserve.metacheck.src.surf-hosted.nl/api")
UA <- "scienceverse-database server_corpus.R (scienceverse/scienceverse-database)"
MODULES <- paste0("power,marginal,prereg_check,ref_pubpeer,ref_retraction,",
                  "ref_replication,stat_check,stat_p_exact,stat_p_nonsig,stat_effect_size,",
                  "repo_check,code_check,data_check,codebook_check,scale_check,ethics_check")
POLL_SECONDS <- 30
BUSY_WAIT_SECONDS <- 120

dir.create(STATE, recursive = TRUE, showWarnings = FALSE)
log_line <- function(...) {
  line <- paste0(format(Sys.time(), "%Y-%m-%d %H:%M:%S"), "  ", paste0(...))
  cat(line, "\n", sep = "")
  cat(line, "\n", sep = "", file = file.path(STATE, "log.txt"), append = TRUE)
}

# ---- the papers --------------------------------------------------------------
doi_of <- function(p) as.character(p$info$doi %||% NA)[1]
id_of <- function(doi) {
  id <- gsub("[^A-Za-z0-9._-]", "_", sub("^10\\.[0-9]+/", "", doi))
  substr(id, 1, 100)
}
papers <- list()
for (corpus in CORPORA) {
  for (p in metacheck::papers_load(corpus)) {
    doi <- doi_of(p)
    if (is.na(doi) || !nzchar(doi)) next
    id <- id_of(doi)
    if (is.null(papers[[id]]) && nrow(p$text) > 0) papers[[id]] <- list(paper = p, corpus = corpus)
  }
}
outcome_file <- function(id) file.path(STATE, paste0(id, ".json"))
todo <- names(papers)[!file.exists(vapply(names(papers), outcome_file, ""))]
if (!is.na(ONLY)) todo <- utils::head(todo, ONLY)
log_line(SITE, ": ", length(papers), " papers (", paste(CORPORA, collapse = ", "), "), ",
         length(todo), " to send, ", PLACES, " at a time")

# ---- the server ----------------------------------------------------------------
submit <- function(id) {
  json <- file.path(tempdir(), paste0(id, ".json"))
  metacheck::paper_write(papers[[id]]$paper, id, tempdir(), schema_version = "12.0")
  req <- httr2::request(paste0(SERVER, "/jobs")) |>
    httr2::req_headers(`User-Agent` = UA) |>
    httr2::req_timeout(300) |>
    httr2::req_error(is_error = function(resp) FALSE) |>
    httr2::req_body_multipart(
      file = curl::form_file(json, type = "application/json"),
      kind = "check", report = "true", report_type = "checklist", modules = MODULES,
      database = "true", database_site = SITE, database_id = id, rocrate_name = id)
  resp <- tryCatch(httr2::req_perform(req), error = function(e) e)
  unlink(json)
  if (inherits(resp, "error")) return(list(retry = TRUE, error = conditionMessage(resp)))
  body <- tryCatch(httr2::resp_body_json(resp), error = function(e) list())
  code <- httr2::resp_status(resp)
  if (code == 503 || code >= 500) return(list(retry = TRUE, error = body$error %||% paste("HTTP", code)))
  if (code >= 400) return(list(retry = FALSE, error = body$error %||% paste("HTTP", code)))
  list(job = body$id)
}
status_of <- function(job) {
  resp <- tryCatch(httr2::request(paste0(SERVER, "/jobs/", job)) |>
                     httr2::req_headers(`User-Agent` = UA) |> httr2::req_timeout(60) |>
                     httr2::req_error(is_error = function(resp) FALSE) |> httr2::req_perform(),
                   error = function(e) NULL)
  if (is.null(resp)) return(NULL)
  if (httr2::resp_status(resp) == 404) return(list(status = "failed", error = "the server no longer knows this job"))
  tryCatch(httr2::resp_body_json(resp), error = function(e) NULL)
}
save_outcome <- function(id, st, started) {
  st$paper_id <- id
  st$corpus <- papers[[id]]$corpus
  st$sent <- format(started, "%Y-%m-%dT%H:%M:%S%z")
  st$minutes <- round(as.numeric(difftime(Sys.time(), started, units = "mins")), 1)
  jsonlite::write_json(st, outcome_file(id), auto_unbox = TRUE, pretty = TRUE, null = "null")
  log_line(id, ": ", st$status, " after ", st$minutes, " min",
           if (!is.null(st$database)) paste0("; database ", st$database$status) else "",
           if (!is.null(st$rocrate)) paste0("; crate ", st$rocrate$status, " (", st$rocrate$files %||% 0, " files, ",
                                            st$rocrate$scales %||% 0, " scales, ", st$rocrate$tasks %||% 0, " tasks)") else "",
           if (!is.null(st$error)) paste0("; ", st$error) else "")
}

# ---- the run -------------------------------------------------------------------
running <- list()          # id -> list(job, started)
while (length(todo) || length(running)) {
  while (length(running) < PLACES && length(todo)) {
    id <- todo[[1]]
    s <- submit(id)
    if (!is.null(s$job)) {
      running[[id]] <- list(job = s$job, started = Sys.time())
      todo <- todo[-1]
      log_line(id, ": sent (job ", s$job, ")")
    } else if (isTRUE(s$retry)) {
      log_line(id, ": not taken now (", s$error, "); trying again in ", BUSY_WAIT_SECONDS, " s")
      Sys.sleep(BUSY_WAIT_SECONDS)
      break
    } else {
      save_outcome(id, list(status = "refused", error = s$error), Sys.time())
      todo <- todo[-1]
    }
  }
  Sys.sleep(POLL_SECONDS)
  for (id in names(running)) {
    st <- status_of(running[[id]]$job)
    # an answer without one status (such as an error message of a busy
    # server) is asked again at the next round
    if (is.character(st$status) && length(st$status) == 1 && st$status %in% c("done", "failed")) {
      save_outcome(id, st, running[[id]]$started)
      running[[id]] <- NULL
    }
  }
}
n <- table(vapply(list.files(STATE, "\\.json$", full.names = TRUE),
                  function(f) jsonlite::read_json(f)$status %||% "?", ""))
log_line(SITE, ": run ended; ", paste(names(n), n, sep = " ", collapse = ", "))
