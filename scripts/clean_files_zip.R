# Cleans the files.zip of the studies already on pCloud (metacheck issue
# 911), once. Since 22 December 2026 the metacheck server writes files.zip
# with only what is needed to run the checks again (metacheck's
# repo_files_to_store(), and in run/ only the files the code made); the
# studies stored before then still hold run/ (copies of the downloaded files
# the reproducibility check ran on, and its outputs), whole copies of
# archives beside their unpacked files, media and documents no check reads,
# junk and installed software.
#
# For each study under /metacheck_downloads whose files.zip is older than
# --before (by default the server's change on 22 December 2026, 16:34 UTC):
#   1. files.zip is downloaded, and its folder downloaded/ unpacked;
#   2. run/ is left out whole: no study stores the reproducibility check's
#      list of the files the code made (it lives only in memory during a
#      job), and a new run makes the outputs again and fetches its files
#      again (Daniel's decision of 22 December 2026);
#   3. downloaded/ keeps the files repo_files_to_store() keeps;
#   4. the new zip is packed (zip -r -q -y, as the server packs it, with -9
#      and -n : so that zip files inside are compressed too, as many old zips
#      had them: without, a zip could grow) and tested: every file reads with
#      the right checksum, and it holds exactly the files kept;
#   5. code.jsonl.gz is written again from the new zip (extract_code.py), so
#      that it holds only code that is still in the zip;
#   6. on pCloud, files.zip is renamed files.orig.zip, the new zip is
#      uploaded as files.zip and its checksum compared with the local one,
#      and code.jsonl.gz is uploaded after it (scripts/pcloud_code.py writes
#      code.jsonl.gz again when it is older than files.zip).
# A study where nothing would be left out is logged as "unchanged", and one
# whose new zip would not be smaller as "no saving"; neither is touched. files.orig.zip stays until it is deleted by hand, after the new
# zips have been checked (also by scripts/check_downloads.py, which tests
# each changed files.zip at its next run).
#
# One row per study goes in the log (a csv); a study logged as "cleaned" or
# "unchanged" or "no saving" for the same files.zip (its pCloud hash) is not done again, so
# the script can be stopped and started again.
#
# Usage:
#   Rscript clean_files_zip.R <log csv> [--sources psyarxiv,medrxiv] [--ids <file>]
#     [--limit 20] [--minutes 600] [--before 2026-12-22T16:34:00Z]
#     [--extract-code <path of extract_code.py>] [--dry-run]
# --ids: a file with one <site>/<id> per line; only these are done.
# --dry-run: everything but the changes on pCloud (the log says what would be
#   left out, and the size of the new zip).
#
# Needs PCLOUD_TOKEN and PCLOUD_HOST (the key whose root is
# Applications/metacheck), metacheck with repo_files_to_store() (0.6.1.13 or
# later), zip, unzip and python3. On the metacheck server, run it as the
# user shiny, whose .Renviron has the key:
#   sudo -u shiny Rscript clean_files_zip.R ~/clean_files_zip.csv \
#     --extract-code /opt/metacheck-component/api/extract_code.py

`%||%` <- function(x, y) if (is.null(x) || length(x) == 0) y else x

# ── arguments ────────────────────────────────────────────────────────────────
a <- commandArgs(TRUE)
if (!length(a) || startsWith(a[1], "--")) stop("usage: Rscript clean_files_zip.R <log csv> [options]")
log_path <- a[1]
opt <- function(name, default = NULL) {
  i <- match(paste0("--", name), a)
  if (is.na(i)) default else if (i == length(a) || startsWith(a[i + 1], "--")) TRUE else a[i + 1]
}
sources <- opt("sources")
sources <- if (is.character(sources)) strsplit(sources, ",", fixed = TRUE)[[1]]
ids_file <- opt("ids")
limit <- as.integer(opt("limit", NA))
minutes <- as.numeric(opt("minutes", Inf))
before <- as.POSIXct(sub("Z$", "", sub("T", " ", opt("before", "2026-12-22T16:34:00Z"))), tz = "UTC")
if (is.na(before)) stop("--before is not a time")
extract_code <- opt("extract-code", file.path(dirname(sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1])),
                                              "extract_code.py"))
dry_run <- isTRUE(opt("dry-run", FALSE))
if (!nzchar(Sys.getenv("PCLOUD_TOKEN")) || !nzchar(Sys.getenv("PCLOUD_HOST"))) stop("PCLOUD_TOKEN and PCLOUD_HOST are needed")
if (!file.exists(extract_code)) stop("extract_code.py not found: ", extract_code)
for (tool in c("zip", "unzip", "python3")) if (!nzchar(Sys.which(tool))) stop(tool, " is not installed")
suppressMessages(library(metacheck))
version <- as.character(utils::packageVersion("metacheck"))
if (!exists("repo_files_to_store", envir = asNamespace("metacheck"))) stop("metacheck ", version, " has no repo_files_to_store()")

ROOT <- "/metacheck_downloads"
UPLOAD_SECONDS <- 1800
DOWNLOAD_SECONDS <- 1800
EXTRACT_CODE_SECONDS <- 600
ZIP_SECONDS <- 1800

# ── pCloud ───────────────────────────────────────────────────────────────────
# One call of pCloud's API (as the metacheck server's .pcloud_call()); the
# key goes in the address, which is never printed.
pcloud_call <- function(method, params = list(), file = NULL, name = NULL, timeout = 120) {
  token <- Sys.getenv("PCLOUD_TOKEN")
  hide <- function(x) gsub(token, "<token>", x, fixed = TRUE)
  req <- httr2::request(paste0("https://", Sys.getenv("PCLOUD_HOST"), "/", method)) |>
    httr2::req_url_query(!!!params, access_token = token) |>
    httr2::req_headers(`User-Agent` = "scienceverse-database clean_files_zip.R") |>
    httr2::req_timeout(timeout) |>
    httr2::req_error(is_error = function(resp) FALSE)
  if (!is.null(file)) {
    req <- httr2::req_body_multipart(req, file = curl::form_file(file, type = "application/octet-stream",
                                                                 name = name %||% basename(file)))
  }
  resp <- tryCatch(httr2::req_perform(req),
                   error = function(e) stop(method, ": ", hide(conditionMessage(e)), call. = FALSE))
  res <- tryCatch(httr2::resp_body_json(resp), error = function(e) NULL)
  if (is.null(res)) stop(method, ": pCloud answered HTTP ", httr2::resp_status(resp), call. = FALSE)
  if (!identical(as.integer(res$result %||% -1L), 0L)) {
    stop(method, ": pCloud answered ", res$result, " ", hide(res$error %||% ""), call. = FALSE)
  }
  res
}
# three tries, 30 seconds apart
pcloud_retry <- function(...) {
  for (k in 1:3) {
    res <- tryCatch(pcloud_call(...), error = function(e) e)
    if (!inherits(res, "error")) return(res)
    if (k == 3) stop(res)
    Sys.sleep(30)
  }
}
modified <- function(item) as.POSIXct(item$modified, format = "%a, %d %b %Y %H:%M:%S", tz = "UTC")

# The studies: one row per folder <site>/<id> with a files.zip.
list_studies <- function() {
  top <- pcloud_retry("listfolder", list(path = ROOT, recursive = 1), timeout = 600)$metadata
  rows <- list()
  for (site in top$contents) {
    if (!isTRUE(site$isfolder)) next
    for (st in site$contents) {
      if (!isTRUE(st$isfolder)) next
      files <- Filter(function(f) !isTRUE(f$isfolder), st$contents)
      names(files) <- vapply(files, function(f) f$name, "")
      z <- files[["files.zip"]]
      if (is.null(z)) next
      rows[[length(rows) + 1]] <- data.frame(
        study = paste0(site$name, "/", st$name), folder = paste0(ROOT, "/", site$name, "/", st$name),
        fileid = format(z$fileid, scientific = FALSE), hash = format(z$hash, scientific = FALSE),
        size = z$size, modified = modified(z), has_orig = !is.null(files[["files.orig.zip"]]))
    }
  }
  do.call(rbind, rows)
}

# ── the log ──────────────────────────────────────────────────────────────────
log_cols <- c("study", "status", "hash", "zip_before", "zip_after", "files_before", "files_after",
              "run_files", "left_out", "left_out_bytes", "code_lines", "seconds", "metacheck", "dry_run",
              "when", "error")
done <- if (file.exists(log_path)) utils::read.csv(log_path, colClasses = "character") else NULL
write_log <- function(row) {
  row <- as.data.frame(stats::setNames(lapply(log_cols, function(k) row[[k]] %||% NA), log_cols))
  utils::write.table(row, log_path, sep = ",", row.names = FALSE, qmethod = "double",
                     col.names = !file.exists(log_path), append = file.exists(log_path))
}

# ── one study ────────────────────────────────────────────────────────────────
run_tool <- function(cmd, args, wd = NULL, timeout = ZIP_SECONDS, ok = 0) {
  # (a UTF-8 language setting, so that zip and unzip keep names with accents)
  r <- processx::run(cmd, args, wd = wd, error_on_status = FALSE, timeout = timeout,
                     env = c("current", LC_ALL = "C.UTF-8"))
  if (!r$status %in% ok) stop(cmd, " failed (", r$status, "): ", utils::tail(c("", strsplit(trimws(paste(r$stderr, r$stdout)), "\n")[[1]]), 1))
  r
}
# the files (not folders) a zip holds, by unzip's own listing
zip_files <- function(path) {
  out <- run_tool("unzip", c("-Z1", path))$stdout
  x <- strsplit(out, "\n", fixed = TRUE)[[1]]
  x[nzchar(x) & !endsWith(x, "/")]
}

clean_one <- function(s, tmp) {
  zipf <- file.path(tmp, "old.zip")
  link <- pcloud_retry("getfilelink", list(fileid = s$fileid))
  httr2::request(paste0("https://", link$hosts[[1]], link$path)) |>
    httr2::req_timeout(DOWNLOAD_SECONDS) |>
    httr2::req_retry(max_tries = 3) |>
    httr2::req_perform(path = zipf)
  if (!isTRUE(file.size(zipf) == s$size)) stop("download incomplete: ", file.size(zipf), " of ", s$size, " bytes")
  before <- zip_files(zipf)
  run_n <- sum(startsWith(before, "run/"))
  dl <- before[startsWith(before, "downloaded/")]
  other <- setdiff(before, c(dl, before[startsWith(before, "run/")]))
  if (length(other)) stop("files outside downloaded/ and run/: ", paste(utils::head(other, 3), collapse = ", "))
  stage <- file.path(tmp, "stage")
  dir.create(stage)
  if (length(dl)) {
    # -o: no questions; unzip itself restores links; status 1 is a warning
    run_tool("unzip", c("-q", "-o", zipf, "downloaded/*", "-d", stage), ok = c(0, 1))
  }
  keep <- if (length(dl)) repo_files_to_store(file.path(stage, "downloaded")) else NULL
  drop <- if (is.null(keep)) character(0) else keep$path[!keep$store]
  drop_bytes <- if (is.null(keep)) 0 else sum(keep$size[!keep$store], na.rm = TRUE)
  row <- list(zip_before = s$size, files_before = length(before), run_files = run_n,
              left_out = run_n + length(drop),
              left_out_bytes = drop_bytes)
  if (run_n == 0 && !length(drop)) return(c(row, list(status = "unchanged", zip_after = s$size, files_after = length(before))))
  unlink(file.path(stage, "downloaded", drop))
  # the folders left empty
  if (dir.exists(file.path(stage, "downloaded"))) run_tool("find", c("downloaded", "-mindepth", "1", "-type", "d", "-empty", "-delete"), wd = stage)
  kept <- setdiff(dl, paste0("downloaded/", drop))
  newf <- file.path(tmp, "files.zip")
  if (length(kept)) {
    run_tool("zip", c("-r", "-q", "-y", "-9", "-n", ":", newf, "downloaded"), wd = stage, ok = c(0, 18))
    run_tool("unzip", c("-tq", newf))
    after <- zip_files(newf)
    if (!setequal(after, kept)) {
      stop("the new zip does not hold the files kept: ", length(setdiff(kept, after)), " missing, ",
           length(setdiff(after, kept)), " more")
    }
  } else {
    # nothing left to keep: an empty zip (zip makes none), as the readers expect a files.zip
    writeBin(c(charToRaw("PK"), as.raw(c(5, 6)), raw(18)), newf)
    run_tool("unzip", c("-tq", newf), ok = c(0, 1))
    after <- character(0)
  }
  code <- file.path(tmp, "code.jsonl.gz")
  if (file.exists(newf)) {
    run_tool("python3", c("-I", extract_code, "--zip", newf, "--out", code, "--prefix", "downloaded/"),
             timeout = EXTRACT_CODE_SECONDS)
  }
  code_lines <- if (file.exists(code)) length(readLines(gzfile(code), warn = FALSE)) else NA
  row <- c(row, list(zip_after = if (file.exists(newf)) file.size(newf) else 0, files_after = length(after),
                     code_lines = code_lines))
  if (row$zip_after >= s$size) return(c(row, list(status = "no saving")))
  if (dry_run) return(c(row, list(status = "would clean")))
  if (!file.exists(newf)) stop("no new zip was made")
  # files.zip must be the one downloaded (a job may have stored a new one since)
  now <- pcloud_retry("stat", list(fileid = s$fileid))$metadata
  if (!identical(format(now$hash, scientific = FALSE), s$hash) || !identical(now$name, "files.zip")) {
    return(c(row, list(status = "skipped", error = "files.zip changed during the cleanup")))
  }
  # (as.vector: openssl's text keeps attributes, and identical() would then never match)
  local_sha <- as.vector(as.character(openssl::sha256(file(newf))))
  pcloud_retry("renamefile", list(fileid = s$fileid, toname = "files.orig.zip"))
  up <- tryCatch({
    res <- pcloud_call("uploadfile", list(path = s$folder, nopartial = 1), file = newf, name = "files.zip",
                       timeout = UPLOAD_SECONDS)
    fid <- format(res$fileids[[1]], scientific = FALSE)
    sum <- pcloud_retry("checksumfile", list(fileid = fid))
    remote <- sum$sha256 %||% NA
    if (!isTRUE(tolower(remote) == local_sha)) {
      pcloud_retry("deletefile", list(fileid = fid))
      stop("the uploaded files.zip has another checksum (", remote, ", ", sum$metadata$size, " bytes; here ",
           local_sha, ", ", file.size(newf), " bytes)")
    }
    TRUE
  }, error = function(e) e)
  if (inherits(up, "error")) {
    # put the old zip back
    pcloud_retry("renamefile", list(fileid = s$fileid, toname = "files.zip"))
    stop("upload failed, files.zip put back: ", conditionMessage(up))
  }
  if (file.exists(code)) {
    pcloud_retry("uploadfile", list(path = s$folder, nopartial = 1), file = code, name = "code.jsonl.gz",
                 timeout = UPLOAD_SECONDS)
  }
  c(row, list(status = "cleaned"))
}

# ── all studies ──────────────────────────────────────────────────────────────
studies <- list_studies()
# a study whose files.zip was renamed but whose new zip did not arrive (a run
# cut off between the two): reported, to put back by hand
top <- pcloud_retry("listfolder", list(path = ROOT, recursive = 1), timeout = 600)$metadata
for (site in top$contents) for (st in site$contents) {
  n <- vapply(st$contents %||% list(), function(f) f$name, "")
  if ("files.orig.zip" %in% n && !"files.zip" %in% n) cat("files.orig.zip without files.zip:", site$name, "/", st$name, "\n")
}
todo <- studies[studies$modified < before & !studies$has_orig, ]
if (!is.null(sources)) todo <- todo[sub("/.*", "", todo$study) %in% sources, ]
if (!is.null(ids_file)) todo <- todo[todo$study %in% trimws(readLines(ids_file, warn = FALSE)), ]
if (is.data.frame(done)) {
  finished <- done$status %in% c("cleaned", "unchanged", "no saving") | (dry_run & done$status == "would clean")
  todo <- todo[!paste(todo$study, todo$hash) %in% paste(done$study, done$hash)[finished], ]
}
todo <- todo[order(todo$size), ]
if (!is.na(limit)) todo <- utils::head(todo, limit)
cat(sprintf("metacheck %s: %d of %d studies to do (%.1f GB)%s\n", version, nrow(todo), nrow(studies),
            sum(todo$size) / 1e9, if (dry_run) ", dry run" else ""))

t_start <- Sys.time()
for (i in seq_len(nrow(todo))) {
  if (as.numeric(Sys.time() - t_start, units = "mins") > minutes) {
    cat("time is up;", nrow(todo) - i + 1, "studies left\n")
    break
  }
  s <- todo[i, ]
  t0 <- Sys.time()
  tmp <- tempfile("clean_"); dir.create(tmp)
  res <- tryCatch(clean_one(s, tmp),
                  error = function(e) list(status = "error", error = gsub("[\r\n]+", " ", conditionMessage(e))))
  unlink(tmp, recursive = TRUE)
  row <- c(list(study = s$study, hash = s$hash, metacheck = version, dry_run = dry_run,
                when = format(Sys.time(), "%Y-%m-%d %H:%M:%S"),
                seconds = round(as.numeric(Sys.time() - t0, units = "secs"), 1)), res)
  write_log(row)
  cat(sprintf("%s %s %.1f -> %s MB, %s left out%s\n", s$study, row$status, s$size / 1e6,
              if (is.null(row$zip_after)) "-" else sprintf("%.1f", row$zip_after / 1e6), row$left_out %||% "-",
              if (!is.null(row$error)) paste0(": ", row$error) else ""))
}
