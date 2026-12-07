# Writes ro-crate-metadata.json for each checked PsyArXiv preprint, next to
# its files.zip on pCloud (metacheck_downloads/psyarxiv/<id>/), where the
# psyarxiv-reproducibility site stores what its checks downloaded.
#
# The crate describes the folder downloaded/ of files.zip: the files of the
# repositories the preprint links, as they were downloaded (one folder per
# repository), not the folders its code ran in (run/). It is written by
# metacheck's repo_file_metadata(), with the preprint as the paper (title,
# DOI, keywords and authors, from psyarxiv_papers.py), so it is the RO-Crate
# FAIR_repo() also writes.
#
# A preprint whose crate this version of metacheck already wrote (see the
# log) is skipped, so a stopped run can be started again. Each preprint's
# result is a row of the log.
#
# Usage:
#   Rscript scripts/make_psyarxiv_crates.R <metacheck library> <papers.json> \
#     <psyarxiv folder> <log.csv> [<worker> <workers>]
# With <worker> and <workers> (say 1 3, 2 3, 3 3), the run does every third
# preprint, so several runs can share the work.

a <- commandArgs(TRUE)
lib <- a[1]; papers_json <- a[2]; root <- a[3]; log_path <- a[4]
worker <- if (length(a) >= 6) as.integer(a[5]) else 1L
workers <- if (length(a) >= 6) as.integer(a[6]) else 1L

suppressMessages(library(metacheck, lib.loc = lib))
options(metacheck.llm.use = FALSE)
version <- as.character(utils::packageVersion("metacheck", lib.loc = lib))
papers <- jsonlite::fromJSON(papers_json, simplifyVector = FALSE)

# the preprint as a paper object: what repo_file_metadata() reads of it
as_paper <- function(id, p) {
  paper <- test_paper(id)
  if (is.null(p)) return(paper)
  paper$info$title <- p$title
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
  paper
}

log_cols <- c("id", "status", "files", "variables", "seconds", "metacheck", "when", "error")
done <- if (file.exists(log_path)) utils::read.csv(log_path, colClasses = "character") else NULL
already <- if (is.data.frame(done)) done$id[done$status %in% c("written", "no repository files", "no files.zip") &
                                              done$metacheck == version] else character(0)
write_log <- function(row) {
  row <- as.data.frame(lapply(row[log_cols], function(x) if (is.null(x)) NA else x))
  utils::write.table(row, log_path, sep = ",", row.names = FALSE, qmethod = "double",
                     col.names = !file.exists(log_path), append = file.exists(log_path))
}

ids <- sort(list.dirs(root, full.names = FALSE, recursive = FALSE))
ids <- ids[(seq_along(ids) - 1L) %% workers == worker - 1L]
ids <- setdiff(ids, already)
cat(sprintf("metacheck %s: %d preprints to do (worker %d of %d)\n", version, length(ids), worker, workers))

for (id in ids) {
  t0 <- Sys.time()
  row <- list(id = id, metacheck = version, when = format(Sys.time(), "%Y-%m-%d %H:%M:%S"))
  zipf <- file.path(root, id, "files.zip")
  tmp <- tempfile("crate_"); dir.create(tmp)
  res <- tryCatch({
    if (!file.exists(zipf)) {
      list(status = "no files.zip")
    } else {
      lst <- zip::zip_list(zipf)
      members <- lst$filename[startsWith(lst$filename, "downloaded/") & !endsWith(lst$filename, "/")]
      if (!length(members)) {
        list(status = "no repository files")
      } else {
        zip::unzip(zipf, files = members, exdir = tmp)
        repo <- file.path(tmp, id)
        file.rename(file.path(tmp, "downloaded"), repo)
        out <- file.path(tmp, "out")
        # one preprint may not take more than an hour
        setTimeLimit(elapsed = 3600, transient = TRUE)
        on.exit(setTimeLimit(elapsed = Inf), add = TRUE)
        path <- repo_file_metadata(repo, out, paper = as_paper(id, papers[[id]]), quiet = TRUE)
        setTimeLimit(elapsed = Inf)
        g <- jsonlite::fromJSON(path, simplifyVector = FALSE)[["@graph"]]
        ty <- vapply(g, function(e) paste(unlist(e[["@type"]]), collapse = "+"), "")
        dest <- file.path(root, id, "ro-crate-metadata.json")
        if (!file.copy(path, dest, overwrite = TRUE)) stop("could not write ", dest)
        list(status = "written", files = sum(grepl("File", ty)), variables = sum(ty == "PropertyValue"))
      }
    }
  }, error = function(e) list(status = "error", error = gsub("[\r\n]+", " ", conditionMessage(e))))
  setTimeLimit(elapsed = Inf)
  unlink(tmp, recursive = TRUE)
  row <- c(row, res, list(seconds = round(as.numeric(Sys.time() - t0, units = "secs"), 1)))
  write_log(row)
  cat(sprintf("%s %s %s files, %s variables, %.0f s%s\n", id, row$status, row$files %||% "-",
              row$variables %||% "-", row$seconds, if (!is.null(row$error)) paste0(": ", row$error) else ""))
}
