# Adds the experimental tasks to crates that are already there, for the
# sources whose crates scripts/make_preprint_crates.R does not make (the
# articles of Psychological Science and the Glasgow corpus): a crate whose
# folder holds the parts it was written from (parts.rds) and its files
# (files.zip). The files are unpacked, only the tasks are looked for
# (metacheck's repo_file_metadata() with checks = FALSE and tasks = TRUE),
# and the crate is written again from its parts, so that everything else in
# it stays as it was. The paper, which names the tasks, is taken from the
# parts.
#
# Usage: Rscript add_tasks_to_crates.R <library with metacheck> <folder of the source> <log csv> [<worker> <workers>]
#
# CRATE_OUT: another folder to write the crates to (a trial; the source is
#   then only read). CRATE_TASKS_SINCE: a day or a time; tasks found before
#   it are looked for again. CRATE_IDS: a file with one id per line; only
#   these are done.
#
# A crate without files.zip is logged as "no files.zip" and left as it is.

a <- commandArgs(TRUE)
lib <- a[1]; root <- a[2]; log_path <- a[3]
worker <- if (length(a) >= 5) as.integer(a[4]) else 1L
workers <- if (length(a) >= 5) as.integer(a[5]) else 1L
out_root <- Sys.getenv("CRATE_OUT", root)

suppressMessages(library(metacheck, lib.loc = lib))
options(metacheck.llm.use = FALSE)
version <- as.character(utils::packageVersion("metacheck", lib.loc = lib))
`%||%` <- function(x, y) if (is.null(x)) y else x
if (!"tasks" %in% names(formals(repo_file_metadata))) stop("metacheck ", version, " cannot describe the tasks")

tasks_since <- Sys.getenv("CRATE_TASKS_SINCE", "")
tasks_since_time <- if (nzchar(tasks_since)) as.POSIXct(sub("T", " ", tasks_since))
if (nzchar(tasks_since) && is.na(tasks_since_time)) stop("CRATE_TASKS_SINCE is not a day or a time: ", tasks_since)
# when a part was made, as metacheck writes it ("2026-12-13T14:05:11+0100")
made_at <- function(x) as.POSIXct(as.character(x %||% NA), format = "%Y-%m-%dT%H:%M:%S%z")
# the parts a crate was written from: those of a trial (CRATE_OUT) first
read_parts <- function(id) {
  for (f in unique(file.path(c(out_root, root), id, "parts.rds"))) {
    p <- if (file.exists(f)) tryCatch(readRDS(f), error = function(e) NULL)
    if (is.list(p$parts)) return(list(path = f, parts = p$parts))
  }
  NULL
}
# whether the parts hold the tasks (also when none were found), looked for
# at or after CRATE_TASKS_SINCE when that is set
tasks_current <- function(parts) {
  made <- made_at(parts[["tasks"]]$made)
  !is.na(made) && (is.null(tasks_since_time) || made >= tasks_since_time)
}
# pCloud's drive cannot always open a file at once: try again after 30 and 120 seconds
zip_list_retry <- function(zipf, waits = c(30, 120)) {
  for (w in c(waits, NA)) {
    lst <- tryCatch(zip::zip_list(zipf), error = function(e) e)
    if (!inherits(lst, "error")) return(lst)
    if (is.na(w) || !grepl("Cannot open zip file", conditionMessage(lst))) stop(lst)
    Sys.sleep(w)
  }
}
# the files of the repositories in a crate's files.zip (its folder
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

log_cols <- c("id", "status", "files", "variables", "tasks", "seconds", "metacheck", "when", "error")
done <- if (file.exists(log_path)) utils::read.csv(log_path, colClasses = "character") else NULL
already <- if (is.data.frame(done)) done$id[done$status %in% c("tasks added", "no files.zip", "no repository files", "no parts") &
                                              done$metacheck == version &
                                              (if (is.null(tasks_since_time)) TRUE else
                                                !is.na(as.POSIXct(done$when)) & as.POSIXct(done$when) >= tasks_since_time)] else
  character(0)
write_log <- function(row) {
  row <- as.data.frame(stats::setNames(lapply(log_cols, function(k) row[[k]] %||% NA), log_cols))
  utils::write.table(row, log_path, sep = ",", row.names = FALSE, qmethod = "double",
                     col.names = !file.exists(log_path), append = file.exists(log_path))
}

ids <- setdiff(sort(list.dirs(root, full.names = FALSE, recursive = FALSE)), already)
ids_file <- Sys.getenv("CRATE_IDS")
if (nzchar(ids_file)) ids <- intersect(ids, trimws(readLines(ids_file, warn = FALSE)))
ids <- ids[(seq_along(ids) - 1L) %% workers == worker - 1L]
cat(sprintf("metacheck %s: %d crates to do (worker %d of %d)\n", version, length(ids), worker, workers))

for (id in ids) {
  t0 <- Sys.time()
  row <- list(id = id, metacheck = version, when = format(Sys.time(), "%Y-%m-%d %H:%M:%S"))
  zipf <- file.path(root, id, "files.zip")
  tmp <- tempfile("crate_"); dir.create(tmp)
  res <- tryCatch({
    had <- read_parts(id)
    if (is.null(had)) {
      list(status = "no parts")
    } else if (tasks_current(had$parts)) {
      list(status = "tasks added", note = "already")
    } else if (!file.exists(zipf)) {
      list(status = "no files.zip")
    } else {
      repo <- unpack_files(zipf, tmp, id)
      if (is.null(repo)) {
        list(status = "no repository files")
      } else {
        out <- file.path(tmp, "out")
        dir.create(out)
        if (!file.copy(had$path, file.path(out, "parts.rds"))) stop("could not copy the parts of ", id)
        # one crate may not take more than an hour
        setTimeLimit(elapsed = 3600, transient = TRUE)
        path <- repo_file_metadata(repo_dir = repo, output_dir = out, parts = file.path(out, "parts.rds"),
                                   checks = FALSE, tasks = TRUE, quiet = TRUE)
        setTimeLimit(elapsed = Inf)
        g <- jsonlite::fromJSON(path, simplifyVector = FALSE)[["@graph"]]
        ty <- vapply(g, function(e) paste(unlist(e[["@type"]]), collapse = "+"), "")
        dest <- file.path(out_root, id, "ro-crate-metadata.json")
        dir.create(dirname(dest), recursive = TRUE, showWarnings = FALSE)
        if (!file.copy(path, dest, overwrite = TRUE)) stop("could not write ", dest)
        # each scale's OpenScales definition, which the crate lists as its files
        if (dir.exists(file.path(out, "openscales"))) {
          unlink(file.path(dirname(dest), "openscales"), recursive = TRUE)
          if (!all(file.copy(file.path(out, "openscales"), dirname(dest), recursive = TRUE, overwrite = TRUE)))
            stop("could not write the scales of ", id)
        }
        if (!file.copy(file.path(out, "parts.rds"), file.path(dirname(dest), "parts.rds"), overwrite = TRUE))
          stop("could not write the parts of ", id)
        id_of <- vapply(g, function(e) as.character(e[["@id"]] %||% ""), "")
        list(status = "tasks added", files = sum(grepl("File", ty) & !startsWith(id_of, "openscales/")),
             variables = sum(ty == "PropertyValue"), tasks = sum(grepl("metacheck:Task", ty, fixed = TRUE)))
      }
    }
  }, error = function(e) list(status = "error", error = gsub("[\r\n]+", " ", conditionMessage(e))))
  setTimeLimit(elapsed = Inf)
  unlink(tmp, recursive = TRUE)
  row <- c(row, res, list(seconds = round(as.numeric(Sys.time() - t0, units = "secs"), 1)))
  if (!identical(res$note, "already")) write_log(row)
  cat(sprintf("%s %s %s files, %s variables, %s tasks, %.0f s%s\n", id, row$status, row$files %||% "-",
              row$variables %||% "-", row$tasks %||% "-", row$seconds,
              if (!is.null(row$error)) paste0(": ", row$error) else ""))
}
