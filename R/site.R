# ── The website ───────────────────────────────────────────────────────────────

#' Build the search index, the website's data and the search API's database
#'
#' Starts scripts/build_index.py, the main step of the nightly build. It
#' finds every ro-crate-metadata.json in the store, reads it (only crates
#' that changed are downloaded again; the others come from `cache`), and
#' writes the files the website reads into `out`: the list of studies, every
#' variable, each study in full, the references, and the databases of the
#' code, the scales and the tasks (scripts/build_code_db.py,
#' build_scales_db.py, build_tasks_db.py). With `api_db` it also writes the
#' search API's database (build_api_db.py), one SQLite file.
#'
#' Locally this builds a copy of the website to look at (sv_site_view());
#' the website online is built only by the nightly run (sv_nightly_start()),
#' which then also publishes it and puts the API database on its release.
#' A full build reads about 5,000 crates and takes an hour or more the first
#' time; `roots` can limit it to one source.
#'
#' @param out the folder for the website's data (site/data is the one
#'   sv_site_view() shows)
#' @param local pCloud's drive folder Applications/metacheck, to read the
#'   crates from the drive instead of through pCloud's interface
#' @param roots the parts of the store to read, such as
#'   "/metacheck_downloads/joc" (default: all of metacheck_downloads and rocrates)
#' @param cache the folder for downloaded crates, kept between builds
#' @param api_db also write the API database to this file
#' @param run FALSE: show the command and run nothing
#' @export
sv_site_build <- function(out = "site/data", local = NULL, roots = NULL, cache = ".crate_cache",
                          api_db = NULL, run = TRUE) {
  if (run && is.null(local)) .svm_need_key()
  .svm_run(.svm_python(), c(.svm_script("build_index.py"), "--out", out,
                            if (!is.null(local)) c("--local", local),
                            if (!is.null(roots)) c("--roots", paste(roots, collapse = ",")),
                            "--cache", cache,
                            if (!is.null(api_db)) c("--api-db", api_db)), run = run)
}

#' Look at a locally built website
#'
#' Starts scripts/serve.py, a small web server that answers the requests for
#' parts of a file that the code search needs (Python's own web server does
#' not), and opens the site in the browser. The server keeps running in the
#' background until you stop it: keep the returned object and call its
#' $kill().
#'
#' @param site the folder of the website (its index.html and data/)
#' @param port the port to serve on (if the page shows something else, another
#'   program uses that port, as Thunderbird uses 8765: choose another)
#' @param open open the site in the browser
#' @returns the running server (a processx process)
#' @export
sv_site_view <- function(site = "site", port = 8000, open = TRUE) {
  # the folder in full, since the server runs from the clone's folder
  site <- normalizePath(file.path(.svm_repo(), site), winslash = "/", mustWork = TRUE)
  p <- processx::process$new(.svm_python(), c(.svm_script("serve.py"), port, site),
                             wd = .svm_repo(), stdout = NULL, stderr = NULL)
  # a moment for the server to start, then the page
  Sys.sleep(2)
  url <- paste0("http://localhost:", port)
  message("The site is at ", url, "; stop the server with <result>$kill()")
  if (open) utils::browseURL(url)
  invisible(p)
}
