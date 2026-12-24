# ── The nightly runs on GitHub ────────────────────────────────────────────────

# the two runs: the website (site.yml, 03:41 UTC and after every change to
# main) and the download check (downloads.yml, 01:17 UTC)
.svm_workflows <- c(site = "site.yml", downloads = "downloads.yml")

#' Start a nightly run on GitHub now
#'
#' The website online changes only through the run site.yml: it writes the
#' missing code.jsonl.gz (pcloud_code.py, at most 30 minutes), builds the
#' index from pCloud (build_index.py), publishes the website on GitHub Pages,
#' and puts the API database and the code search on their releases, from
#' which the SURF server and the EOSC computer take them. It runs every night
#' at 03:41 UTC and after every change to main; this starts it now (for
#' example after a large corpus run). Needs the GitHub command gh, signed in
#' with an account that may run the repository's workflows.
#'
#' @param which "site" or "downloads"
#' @param minutes for "downloads": time for the files never tested
#' @param run FALSE: show the command and run nothing
#' @export
sv_nightly_start <- function(which = c("site", "downloads"), minutes = NULL, run = TRUE) {
  which <- match.arg(which)
  .svm_run("gh", c("workflow", "run", .svm_workflows[[which]], "--repo", "scienceverse/scienceverse-database",
                   if (which == "downloads" && !is.null(minutes)) c("-f", paste0("minutes=", minutes))),
           run = run)
}

#' The last nightly runs on GitHub and how they ended
#'
#' @param which "site" or "downloads"
#' @param n how many runs
#' @returns a data frame: when each run started, what started it, its state
#'   and outcome, and its address (open it to read the run's output)
#' @export
sv_nightly_runs <- function(which = c("site", "downloads"), n = 5) {
  which <- match.arg(which)
  res <- processx::run("gh", c("run", "list", "--workflow", .svm_workflows[[which]], "--repo",
                               "scienceverse/scienceverse-database", "--limit", n, "--json",
                               "createdAt,event,status,conclusion,url"), error_on_status = FALSE)
  if (res$status != 0) stop("gh: ", res$stderr, call. = FALSE)
  runs <- jsonlite::fromJSON(res$stdout)
  if (!length(runs)) return(data.frame())
  runs[, c("createdAt", "event", "status", "conclusion", "url")]
}
