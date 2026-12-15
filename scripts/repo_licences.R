# Looks up the licence each repository of the report sites' preprints states,
# with metacheck's functions for each platform, and keeps it in a table that
# make_preprint_crates.R passes to repo_file_metadata(licence = ).
#
# The checks on a downloaded folder ask no platform anything, and until
# 2026-12-15 the report sites did not keep the licences repo_check finds
# online (and for OSF it did not ask, before metacheck 0.6.0.8), so without
# this every crate's licence was "unknown". Since then the SURF server keeps
# repo_check's repo_metadata, preprint_papers.py copies its licences, and
# this table is needed only for preprints checked before. A GitHub or GitLab repository is not asked: its LICENSE file is
# in the downloaded files, and metacheck finds it there. A ResearchBox box is
# not asked either: its licence is that of its Zenodo record, which
# researchbox_archive/data/zenodo_records.csv holds.
#
# One request at a time, with a pause after each, and every answer (also
# "none" and errors) is a row of the table, so a repository is asked once: a
# stopped run can be started again, and only errors are asked again.
#
# Usage:
#   Rscript scripts/repo_licences.R <metacheck library> <licences.csv> <papers folder>... [--max N]

a <- commandArgs(TRUE)
max_n <- if ("--max" %in% a) as.integer(a[match("--max", a) + 1]) else Inf
a <- a[!(seq_along(a) %in% c(match("--max", a), match("--max", a) + 1))]
lib <- a[1]; out <- a[2]; papers_dirs <- a[-(1:2)]
suppressMessages(library(metacheck, lib.loc = lib))
`%||%` <- function(x, y) if (is.null(x) || !length(x)) y else x

# every repository the preprints' files came from
repos <- unique(unlist(lapply(papers_dirs, function(d) {
  unlist(lapply(list.files(d, "[.]json$", full.names = TRUE), function(f) {
    p <- jsonlite::fromJSON(f, simplifyVector = FALSE)
    vapply(p$files %||% list(), function(x) x$repo_url %||% NA_character_, "")
  }))
})))
repos <- sort(repos[!is.na(repos) & nzchar(repos)])

platform <- function(u) {
  u <- tolower(u)
  if (grepl("zenodo[.]org|10[.]5281/", u)) "zenodo"
  else if (grepl("osf[.]io|10[.]17605/", u)) "osf"
  else if (grepl("figshare|10[.]6084/", u)) "figshare"
  else if (grepl("dataverse|10[.]7910/|10[.]5683/", u)) "dataverse"
  else if (grepl("data[.]mendeley[.]com|10[.]17632/", u)) "mendeley"
  else if (grepl("datadryad[.]org|10[.]5061/", u)) "dryad"
  else if (grepl("psycharchives|10[.]23668/", u)) "psycharchives"
  else if (grepl("github[.]com|gitlab[.]com", u)) "LICENSE file"
  else if (grepl("researchbox[.]org", u)) "ResearchBox"
  else "not asked"
}

# an OSF project's or registration's licence, as metacheck's .osf_license()
# asks it, but with the answer's status: .osf_node_record() gives NULL for a
# refused request (429) as for a project without a licence, which would be
# stored as "none". A refusal or another failure is an error here.
osf_licence <- function(id, url) {
  # a view-only link's key opens a project that is not public (the API takes
  # it as ?view_only=); without it the OSF answers 401
  key <- regmatches(url, regexec("view_only=([0-9a-fA-F]+)", url))[[1]]
  vo <- if (length(key) == 2) paste0("&view_only=", key[2]) else ""
  for (kind in c("nodes", "registrations")) {
    resp <- metacheck:::.mc_request(sprintf("%s/%s/%s/?embed=license%s", getOption("metacheck.osf.api"), kind, id, vo)) |>
      metacheck:::.osf_headers() |>
      httr2::req_error(is_error = function(r) FALSE) |>
      httr2::req_perform()
    status <- httr2::resp_status(resp)
    if (status == 200) {
      lic <- httr2::resp_body_json(resp)$data$embeds$license$data$attributes$name
      return(if (is.null(lic) || !length(lic)) NA_character_ else as.character(lic))
    }
    if (status == 429) stop("429 too many requests")
    # a private project (or a view-only key that no longer works): no licence
    # can be read, and asking again will not change that
    if (status %in% c(401, 403)) return(structure(NA_character_, private = TRUE))
    if (status == 410) return(structure(NA_character_, private = TRUE))
    if (status != 404) stop("the OSF answered ", status)
  }
  stop("the OSF answered 404 for the node and the registration")
}

# the licence a platform states for one repository: NA when none is set
ask <- function(u, p) {
  first <- function(tbl, col = "license") {
    if (!is.data.frame(tbl) || !nrow(tbl)) stop("no record")
    if (!is.null(tbl$error) && !is.na(tbl$error[1]) && nzchar(tbl$error[1])) stop(tbl$error[1])
    v <- tbl[[col]]
    if (is.null(v)) NA_character_ else as.character(v[1])
  }
  switch(p,
    zenodo = first(zenodo_info(u)),
    osf = {
      id <- osf_check_id(u)[[1]]
      if (is.na(id)) stop("no OSF id in the address")
      osf_licence(id, u)
    },
    figshare = first(figshare_info(u)),
    dataverse = first(dataverse_info(u)),
    mendeley = first(mendeley_info(u)),
    dryad = first(dryad_info(u)),
    psycharchives = first(psycharchives_info(u), "PA_license"))
}

cols <- c("repo_url", "platform", "licence", "status", "error", "when")
done <- if (file.exists(out)) utils::read.csv(out, colClasses = "character") else NULL
asked <- if (is.data.frame(done)) done$repo_url[done$status %in% c("ok", "none", "not asked", "private")] else character(0)
todo <- setdiff(repos, asked)
todo <- utils::head(todo, max_n)
cat(sprintf("%d repositories, %d to look up\n", length(repos), length(todo)))

write_row <- function(row) {
  row <- as.data.frame(stats::setNames(lapply(cols, function(k) row[[k]] %||% NA), cols))
  utils::write.table(row, out, sep = ",", row.names = FALSE, qmethod = "double",
                     col.names = !file.exists(out), append = file.exists(out))
}

for (u in todo) {
  p <- platform(u)
  row <- list(repo_url = u, platform = p, when = format(Sys.time(), "%Y-%m-%d %H:%M:%S"))
  if (!p %in% c("zenodo", "osf", "figshare", "dataverse", "mendeley", "dryad", "psycharchives")) {
    write_row(c(row, list(status = "not asked")))
    next
  }
  lic <- tryCatch(suppressMessages(ask(u, p)), error = function(e) structure(conditionMessage(e), class = "failed"))
  if (inherits(lic, "failed")) {
    row <- c(row, list(status = "error", error = gsub("[\r\n]+", " ", unclass(lic))))
  } else if (isTRUE(attr(lic, "private"))) {
    row <- c(row, list(status = "private"))
  } else if (is.na(lic) || !nzchar(lic)) {
    row <- c(row, list(status = "none"))
  } else {
    row <- c(row, list(status = "ok", licence = lic))
  }
  write_row(row)
  cat(sprintf("%s %s %s %s\n", p, row$status, row$licence %||% "", u))
  # the OSF's limit: without a key (OSF_PAT) 100 requests an hour, with one
  # 10,000 a day; a registration takes two requests (.osf_node_record()).
  # So at most 90 an hour without a key, and the run stops at the first
  # answer that the limit is reached, rather than asking again
  if (p == "osf" && grepl("429|too many requests|limit", row$error %||% "", ignore.case = TRUE)) {
    cat("The OSF says too many requests: stopped. Start again in an hour.\n")
    break
  }
  Sys.sleep(if (p == "osf") (if (nzchar(Sys.getenv("OSF_PAT"))) 10 else 40) else 1)
}
