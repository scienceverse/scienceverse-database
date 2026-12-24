# ── The pCloud key ────────────────────────────────────────────────────────────

#' Set the pCloud key for this R session
#'
#' The key opens the folder Applications/metacheck of the pCloud account (its
#' "root"), and nothing else. It is kept in a text file: the key on line 1,
#' and on line 2 the address of pCloud's interface for the account's region
#' (eapi.pcloud.com for Europe). The scripts read it from the settings
#' PCLOUD_TOKEN and PCLOUD_HOST, which this function sets; nothing is
#' written out, and the key is not printed.
#'
#' @param file the text file with the key
#' @export
sv_pcloud_key <- function(file = "P:/secrets/pcloud_token.txt") {
  # the two lines of the file, without spaces around them
  lines <- trimws(readLines(file, n = 2, warn = FALSE))
  if (length(lines) < 2 || !nzchar(lines[1]) || !nzchar(lines[2])) {
    stop(file, " must hold the key on line 1 and the address on line 2", call. = FALSE)
  }
  # the settings, for this R session and every script it starts
  Sys.setenv(PCLOUD_TOKEN = lines[1], PCLOUD_HOST = lines[2])
  # a call that shows the key works: the account's used and total space
  u <- .svm_pcloud("userinfo")
  message(sprintf("pCloud key set: %.0f GB of %.0f GB used", u$usedquota / 1e9, u$quota / 1e9))
  invisible(TRUE)
}

# One call of pCloud's interface; its answer as a list. The key goes in the
# address, as in the scripts, and is taken out of any error message.
.svm_pcloud <- function(method, params = list(), timeout = 600) {
  .svm_need_key()
  token <- Sys.getenv("PCLOUD_TOKEN")
  req <- httr2::request(paste0("https://", Sys.getenv("PCLOUD_HOST"), "/", method)) |>
    httr2::req_url_query(!!!params, access_token = token) |>
    httr2::req_user_agent("scienceversedb") |>
    httr2::req_timeout(timeout) |>
    httr2::req_error(is_error = function(resp) FALSE)
  res <- tryCatch(httr2::resp_body_json(httr2::req_perform(req)),
                  error = function(e) stop(method, ": ", gsub(token, "<key>", conditionMessage(e), fixed = TRUE),
                                           call. = FALSE))
  # pCloud answers result 0 when all went well, and a number with a message
  # otherwise (2005: the folder does not exist; 2094: the key is not valid)
  if (!identical(as.integer(res$result), 0L)) stop(method, ": pCloud answered ", res$result, " ", res$error, call. = FALSE)
  res
}

# pCloud's times ("Tue, 22 Dec 2026 20:58:18 +0000") as R times. Read by
# hand: R's own reading of day and month names follows the computer's
# language, and fails on a Dutch Windows.
.svm_time <- function(x) {
  months <- c(Jan = 1, Feb = 2, Mar = 3, Apr = 4, May = 5, Jun = 6, Jul = 7, Aug = 8, Sep = 9, Oct = 10, Nov = 11, Dec = 12)
  p <- regmatches(x, regexec("(\\d{1,2}) ([A-Z][a-z]{2}) (\\d{4}) (\\d{2}:\\d{2}:\\d{2})", x))
  vapply(p, function(m) {
    if (length(m) < 5) return(NA_real_)
    as.numeric(as.POSIXct(sprintf("%s-%02d-%02d %s", m[4], months[[m[3]]], as.integer(m[2]), m[5]), tz = "UTC"))
  }, 1) |> as.POSIXct(origin = "1970-01-01", tz = "UTC")
}

# ── The store on pCloud ───────────────────────────────────────────────────────

#' Every study folder on pCloud, with the files it holds
#'
#' The store has two parts, under Applications/metacheck/:
#'   metacheck_downloads/<source>/<id>/  the report sites' preprints, the
#'                                       journal corpora and the server's jobs
#'   rocrates/researchbox/<id>/          the ResearchBox boxes
#' A study folder can hold:
#'   ro-crate-metadata.json  the RO-Crate: what the study's files are, its
#'                           variables, scales and tasks; the website is built
#'                           from these (a folder without one is not shown)
#'   files.zip               the downloaded files the checks need (downloaded/)
#'   files.orig.zip          the files.zip before the cleanup of 2026-12-23
#'   code.jsonl.gz           the study's code, for the code search
#'   parts.rds               what the crate was written from (crates can be
#'                           written again from it without the files)
#'   results.json.gz, report.html  the server's result and report
#'   openscales/             the scales, one OpenScales file each
#' One call of pCloud's interface lists everything (about a minute).
#'
#' @param roots the parts of the store to list
#' @returns a data frame, one row per study folder: source, id, folder, and
#'   per file whether it is there (TRUE/FALSE), with the sizes (MB) and
#'   modification times (UTC) of files.zip, files.orig.zip and code.jsonl.gz
#' @export
sv_store_list <- function(roots = c("/metacheck_downloads", "/rocrates")) {
  rows <- list()
  for (root in roots) {
    # the whole tree under the root, in one answer
    message("Listing ", root, " on pCloud ...")
    top <- .svm_pcloud("listfolder", list(path = root, recursive = 1))$metadata
    # level 1: the sources (psyarxiv, joc, researchbox, ...)
    for (src in top$contents) {
      if (!isTRUE(src$isfolder)) next
      # level 2: the study folders
      for (st in src$contents) {
        if (!isTRUE(st$isfolder)) next
        # the files (and the folder openscales/) in the study folder, by name
        items <- st$contents %||% list()
        names(items) <- vapply(items, function(f) f$name, "")
        size_mb <- function(n) if (is.null(items[[n]])) NA_real_ else round(items[[n]]$size / 1e6, 2)
        when <- function(n) if (is.null(items[[n]])) NA_character_ else items[[n]]$modified
        rows[[length(rows) + 1]] <- data.frame(
          source = src$name, id = st$name, folder = paste0(root, "/", src$name, "/", st$name),
          crate = "ro-crate-metadata.json" %in% names(items),
          files_zip = "files.zip" %in% names(items),
          files_zip_mb = size_mb("files.zip"), files_zip_modified = when("files.zip"),
          files_orig_mb = size_mb("files.orig.zip"),
          code = "code.jsonl.gz" %in% names(items), code_modified = when("code.jsonl.gz"),
          parts = "parts.rds" %in% names(items),
          results = "results.json.gz" %in% names(items),
          report = "report.html" %in% names(items),
          openscales = "openscales" %in% names(items))
      }
    }
  }
  store <- do.call(rbind, rows)
  # the times as R times, read once for all rows
  store$files_zip_modified <- .svm_time(store$files_zip_modified)
  store$code_modified <- .svm_time(store$code_modified)
  message(nrow(store), " study folders")
  store
}

#' What is missing or out of date in the store
#'
#' Per source: how many studies there are, how many have a crate (only those
#' are on the website), and what needs doing:
#'   no_files      a folder without files.zip: the paper links no repository
#'                 files (or none could be downloaded), so there is nothing to
#'                 describe and no crate; nothing to do (the ResearchBox boxes
#'                 count here too: their zips are kept in researchbox_archive)
#'   no_crate      a folder with files.zip but without a crate (a job that
#'                 failed part-way): it is not on the website
#'   code_to_do    a files.zip without code.jsonl.gz, or newer than it: the
#'                 nightly build writes these (sv_code_update() does it now)
#'   no_parts      a crate without parts.rds, which cannot be written again
#'                 without its files (the ResearchBox crates never have one)
#'   orig_zips     files.orig.zip left from the cleanup of 2026-12-23
#' and the size of the zips.
#'
#' @param store the result of sv_store_list() (listed now when not given)
#' @returns a list: `summary`, one row per source and a row of totals, and
#'   `to_do`, the study folders behind each count
#' @export
sv_store_status <- function(store = sv_store_list()) {
  # each kind of thing to do, as TRUE/FALSE per study folder
  code_to_do <- store$files_zip & (!store$code | (!is.na(store$code_modified) &
                                                  store$code_modified < store$files_zip_modified))
  flags <- data.frame(no_files = !store$files_zip, no_crate = store$files_zip & !store$crate,
                      code_to_do = code_to_do,
                      no_parts = store$crate & !store$parts, orig_zips = !is.na(store$files_orig_mb))
  # counted per source
  per <- split(seq_len(nrow(store)), store$source)
  summary <- do.call(rbind, lapply(names(per), function(s) {
    i <- per[[s]]
    data.frame(source = s, studies = length(i), with_crate = sum(store$crate[i]),
               no_files = sum(flags$no_files[i]), no_crate = sum(flags$no_crate[i]), code_to_do = sum(flags$code_to_do[i]),
               no_parts = sum(flags$no_parts[i]), orig_zips = sum(flags$orig_zips[i]),
               zips_gb = round(sum(store$files_zip_mb[i], na.rm = TRUE) / 1000, 1),
               orig_gb = round(sum(store$files_orig_mb[i], na.rm = TRUE) / 1000, 1))
  }))
  # a row of totals under the sources
  total <- summary[1, ]
  total$source <- "TOTAL"
  for (k in names(summary)[-1]) total[[k]] <- sum(summary[[k]])
  summary <- rbind(summary, total)
  # the study folders behind each count, to look at or to pass on
  to_do <- lapply(flags, function(f) store$folder[f])
  print(summary, row.names = FALSE)
  invisible(list(summary = summary, to_do = to_do))
}
